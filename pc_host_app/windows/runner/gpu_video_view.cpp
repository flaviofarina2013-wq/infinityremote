#include "gpu_video_view.h"

#include <algorithm>
#include <cstdio>

using Microsoft::WRL::ComPtr;

#ifndef CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
#define CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 0x00000002
#endif

GpuVideoView::GpuVideoView(HWND hwnd, std::function<void(int, int)> on_size)
    : hwnd_(hwnd), on_size_(std::move(on_size)) {
  thread_ = std::thread(&GpuVideoView::Run, this);
}

GpuVideoView::~GpuVideoView() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stop_ = true;
  }
  cv_.notify_all();
  if (thread_.joinable()) thread_.join();
}

int64_t GpuVideoView::NowUs() {
  LARGE_INTEGER now, freq;
  QueryPerformanceCounter(&now);
  QueryPerformanceFrequency(&freq);
  return now.QuadPart / freq.QuadPart * 1000000 +
         now.QuadPart % freq.QuadPart * 1000000 / freq.QuadPart;
}

GpuVideoView::PushResult GpuVideoView::Push(const uint8_t* data, size_t size,
                                            VideoCodec codec, bool keyframe,
                                            int width, int height,
                                            int64_t pts_us) {
  if (failed_.load()) return PushResult::kFailed;
  std::lock_guard<std::mutex> lock(mutex_);
  if (need_keyframe_ && !keyframe) return PushResult::kNeedKeyframe;
  if (queue_.size() >= kMaxQueuedFrames) {
    // Il decoder non tiene il passo: si riparte puliti dal prossimo keyframe.
    if (!keyframe) {
      need_keyframe_ = true;
      return PushResult::kQueueFull;
    }
    queue_.clear();
  }
  need_keyframe_ = false;
  Job job;
  job.data.assign(data, data + size);
  job.codec = codec;
  job.keyframe = keyframe;
  job.width = width;
  job.height = height;
  job.pts_us = pts_us;
  queue_.push_back(std::move(job));
  cv_.notify_all();
  return PushResult::kAccepted;
}

void GpuVideoView::ResetDecoder() {
  std::lock_guard<std::mutex> lock(mutex_);
  queue_.clear();
  need_keyframe_ = true;
  reset_decoder_ = true;
  cv_.notify_all();
}

void GpuVideoView::SetHud(Hud&& hud, int client_w, int client_h) {
  std::lock_guard<std::mutex> lock(mutex_);
  hud_ = std::move(hud);
  hud_changed_ = true;
  client_w_ = client_w;
  client_h_ = client_h;
  repaint_ = true;
  cv_.notify_all();
}

bool GpuVideoView::InitDevice() {
  ReleaseDevice();
  if (!CreateVideoDevice(nullptr, &device_)) return false;
  device_->GetImmediateContext(&context_);
  ComPtr<IDXGIDevice1> dxgi;
  ComPtr<IDXGIAdapter> adapter;
  ComPtr<IDXGIFactory> factory;
  if (FAILED(device_.As(&dxgi)) || FAILED(dxgi->GetAdapter(&adapter)) ||
      FAILED(adapter->GetParent(IID_PPV_ARGS(&factory)))) {
    return false;
  }
  // Schede virtuali e renderer software: il decoder ffmpeg su CPU va meglio.
  DXGI_ADAPTER_DESC adapter_desc{};
  adapter->GetDesc(&adapter_desc);
  for (const UINT vendor : {0x1414u, 0x15ADu, 0x80EEu, 0x1AF4u, 0x1B36u}) {
    if (adapter_desc.VendorId == vendor) return false;
  }
  dxgi->SetMaximumFrameLatency(1);
  RECT rc{};
  GetClientRect(hwnd_, &rc);
  DXGI_SWAP_CHAIN_DESC desc{};
  desc.BufferDesc.Width = static_cast<UINT>((std::max)(1L, rc.right));
  desc.BufferDesc.Height = static_cast<UINT>((std::max)(1L, rc.bottom));
  desc.BufferDesc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  desc.BufferCount = 1;
  desc.OutputWindow = hwnd_;
  desc.Windowed = TRUE;
  // Modello "blt": la stessa finestra resta disegnabile con GDI, che serve
  // quando si passa al decoder di riserva.
  desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
  if (FAILED(factory->CreateSwapChain(device_.Get(), &desc, &swapchain_))) {
    return false;
  }
  factory->MakeWindowAssociation(
      hwnd_, DXGI_MWA_NO_WINDOW_CHANGES | DXGI_MWA_NO_ALT_ENTER);
  swap_w_ = static_cast<int>(desc.BufferDesc.Width);
  swap_h_ = static_cast<int>(desc.BufferDesc.Height);
  return SUCCEEDED(swapchain_->GetBuffer(0, IID_PPV_ARGS(&back_buffer_)));
}

void GpuVideoView::ReleaseDevice() {
  decoder_.Close();
  decoder_open_ = false;
  processor_.Close();
  frame_.Reset();
  hud_texture_.Reset();
  hud_pieces_.clear();
  back_buffer_.Reset();
  swapchain_.Reset();
  context_.Reset();
  device_.Reset();
  frame_w_ = frame_h_ = 0;
}

bool GpuVideoView::EnsureDecoder(const Job& job) {
  if (decoder_open_ && decoder_codec_ == job.codec &&
      decoder_w_ == job.width && decoder_h_ == job.height) {
    return true;
  }
  decoder_open_ =
      decoder_.Open(device_.Get(), job.codec, job.width, job.height);
  decoder_codec_ = job.codec;
  decoder_w_ = job.width;
  decoder_h_ = job.height;
  fprintf(stderr, "[CTRL] decoder GPU %s %dx%d: %s\n",
          VideoCodecName(job.codec), job.width, job.height,
          decoder_open_ ? "attivo" : "non disponibile");
  return decoder_open_;
}

bool GpuVideoView::KeepFrame(ID3D11Texture2D* texture, UINT slice, int width,
                             int height) {
  // Copia propria del frame: la texture del decoder viene riusata, mentre qui
  // serve anche per ridisegnare la finestra a video fermo.
  D3D11_TEXTURE2D_DESC src{};
  texture->GetDesc(&src);
  D3D11_TEXTURE2D_DESC have{};
  if (frame_) frame_->GetDesc(&have);
  if (!frame_ || have.Width != src.Width || have.Height != src.Height ||
      have.Format != src.Format) {
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = src.Width;
    desc.Height = src.Height;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = src.Format;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_DECODER;
    if (FAILED(device_->CreateTexture2D(
            &desc, nullptr, frame_.ReleaseAndGetAddressOf()))) {
      desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
      if (FAILED(device_->CreateTexture2D(
              &desc, nullptr, frame_.ReleaseAndGetAddressOf()))) {
        return false;
      }
    }
  }
  context_->CopySubresourceRegion(frame_.Get(), 0, 0, 0, 0, texture, slice,
                                  nullptr);
  const int w = (std::min)(width, static_cast<int>(src.Width));
  const int h = (std::min)(height, static_cast<int>(src.Height));
  if (w != frame_w_ || h != frame_h_) {
    frame_w_ = w;
    frame_h_ = h;
    if (on_size_) on_size_(w, h);
  }
  return true;
}

bool GpuVideoView::Snapshot(std::vector<uint8_t>* bgra, int* width,
                            int* height) {
  auto request = std::make_shared<SnapshotRequest>();
  std::unique_lock<std::mutex> lock(mutex_);
  if (stop_ || failed_.load()) return false;
  snapshot_ = request;
  cv_.notify_all();
  if (!snapshot_cv_.wait_for(lock, std::chrono::milliseconds(500),
                             [&] { return request->done; })) {
    return false;
  }
  *bgra = std::move(request->bgra);
  *width = request->width;
  *height = request->height;
  return !bgra->empty();
}

bool GpuVideoView::ReadFrame(std::vector<uint8_t>* bgra) {
  if (!frame_ || frame_w_ <= 0 || frame_h_ <= 0) return false;
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = static_cast<UINT>(frame_w_);
  desc.Height = static_cast<UINT>(frame_h_);
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET;
  ComPtr<ID3D11Texture2D> target;
  ComPtr<ID3D11Texture2D> staging;
  if (FAILED(device_->CreateTexture2D(&desc, nullptr, &target))) return false;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.BindFlags = 0;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  if (FAILED(device_->CreateTexture2D(&desc, nullptr, &staging))) return false;
  GpuVideoProcessor processor;
  const RECT all{0, 0, frame_w_, frame_h_};
  if (!processor.Open(device_.Get(), frame_w_, frame_h_, frame_w_, frame_h_) ||
      !processor.Blit(frame_.Get(), 0, all, true, target.Get(), all, false)) {
    return false;
  }
  context_->CopyResource(staging.Get(), target.Get());
  D3D11_MAPPED_SUBRESOURCE map{};
  if (FAILED(context_->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map))) {
    return false;
  }
  const size_t row = static_cast<size_t>(frame_w_) * 4;
  bgra->resize(row * frame_h_);
  for (int y = 0; y < frame_h_; ++y) {
    memcpy(bgra->data() + row * y,
           static_cast<const uint8_t*>(map.pData) +
               static_cast<size_t>(map.RowPitch) * y,
           row);
  }
  context_->Unmap(staging.Get(), 0);
  return true;
}

void GpuVideoView::Render() {
  int want_w = 0;
  int want_h = 0;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    want_w = client_w_ > 0 ? client_w_ : swap_w_;
    want_h = client_h_ > 0 ? client_h_ : swap_h_;
    if (hud_changed_) {
      hud_changed_ = false;
      hud_pieces_ = hud_.pieces;
      hud_texture_.Reset();
      if (hud_.w > 0 && hud_.h > 0) {
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = static_cast<UINT>(hud_.w);
        desc.Height = static_cast<UINT>(hud_.h);
        desc.MipLevels = 1;
        desc.ArraySize = 1;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        D3D11_SUBRESOURCE_DATA init{};
        init.pSysMem = hud_.pixels.data();
        init.SysMemPitch = static_cast<UINT>(hud_.w) * 4;
        device_->CreateTexture2D(&desc, &init, &hud_texture_);
      }
    }
  }
  if (want_w != swap_w_ || want_h != swap_h_) {
    back_buffer_.Reset();
    processor_.Close();
    if (FAILED(swapchain_->ResizeBuffers(1, static_cast<UINT>(want_w),
                                         static_cast<UINT>(want_h),
                                         DXGI_FORMAT_B8G8R8A8_UNORM, 0)) ||
        FAILED(swapchain_->GetBuffer(0, IID_PPV_ARGS(&back_buffer_)))) {
      return;
    }
    swap_w_ = want_w;
    swap_h_ = want_h;
  }
  if (!back_buffer_) return;

  bool drawn = false;
  if (frame_ && frame_w_ > 0 && frame_h_ > 0) {
    const double scale =
        (std::min)(static_cast<double>(swap_w_) / frame_w_,
                   static_cast<double>(swap_h_) / frame_h_);
    const int dw = (std::max)(1, static_cast<int>(frame_w_ * scale));
    const int dh = (std::max)(1, static_cast<int>(frame_h_ * scale));
    const int dx = (swap_w_ - dw) / 2;
    const int dy = (swap_h_ - dh) / 2;
    if (!processor_.Matches(frame_w_, frame_h_, swap_w_, swap_h_)) {
      processor_.Open(device_.Get(), frame_w_, frame_h_, swap_w_, swap_h_);
    }
    drawn = processor_.Blit(frame_.Get(), 0, RECT{0, 0, frame_w_, frame_h_},
                            true, back_buffer_.Get(),
                            RECT{dx, dy, dx + dw, dy + dh}, false);
  }
  if (!drawn) {
    ComPtr<ID3D11RenderTargetView> rtv;
    if (SUCCEEDED(device_->CreateRenderTargetView(back_buffer_.Get(), nullptr,
                                                  &rtv))) {
      const float black[4] = {0, 0, 0, 1};
      context_->ClearRenderTargetView(rtv.Get(), black);
    }
  }
  if (hud_texture_) {
    for (const auto& p : hud_pieces_) {
      if (p.dst_x < 0 || p.dst_y < 0 || p.dst_x + p.w > swap_w_ ||
          p.dst_y + p.h > swap_h_) {
        continue;  // barra di una dimensione appena cambiata
      }
      const D3D11_BOX box{static_cast<UINT>(p.src_x),
                          static_cast<UINT>(p.src_y),
                          0,
                          static_cast<UINT>(p.src_x + p.w),
                          static_cast<UINT>(p.src_y + p.h),
                          1};
      context_->CopySubresourceRegion(
          back_buffer_.Get(), 0, static_cast<UINT>(p.dst_x),
          static_cast<UINT>(p.dst_y), 0, hud_texture_.Get(), 0, &box);
    }
  }
  swapchain_->Present(0, 0);
}

void GpuVideoView::WaitUntil(int64_t local_us) {
  const int64_t remain = local_us - NowUs();
  if (remain <= 300) return;
  if (timer_) {
    LARGE_INTEGER due;
    due.QuadPart = -remain * 10;
    if (SetWaitableTimer(timer_, &due, 0, nullptr, nullptr, FALSE)) {
      WaitForSingleObject(timer_, 50);
      return;
    }
  }
  Sleep(static_cast<DWORD>(remain / 1000));
}

void GpuVideoView::Run() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
  timer_ = CreateWaitableTimerExW(nullptr, nullptr,
                                  CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
                                  TIMER_ALL_ACCESS);
  if (!InitDevice()) {
    fprintf(stderr, "[CTRL] video su GPU non disponibile\n");
    failed_ = true;
  } else {
    // Il caso di gran lunga più comune, aperto mentre la connessione è ancora
    // in corso: il primo keyframe trova il decoder pronto.
    Job expected;
    expected.width = 1920;
    expected.height = 1080;
    EnsureDecoder(expected);
  }

  while (true) {
    Job job;
    bool have_job = false;
    size_t behind = 0;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      cv_.wait(lock, [this] {
        return stop_ || reset_decoder_ || repaint_ || snapshot_ ||
               !queue_.empty();
      });
      if (stop_) break;
      if (failed_.load()) {
        queue_.clear();
        repaint_ = false;
        reset_decoder_ = false;
        if (snapshot_) {
          snapshot_->done = true;
          snapshot_.reset();
          snapshot_cv_.notify_all();
        }
        continue;
      }
      if (snapshot_) {
        auto request = std::move(snapshot_);
        snapshot_.reset();
        lock.unlock();
        std::vector<uint8_t> pixels;
        ReadFrame(&pixels);
        lock.lock();
        request->bgra = std::move(pixels);
        request->width = frame_w_;
        request->height = frame_h_;
        request->done = true;
        snapshot_cv_.notify_all();
      }
      if (reset_decoder_) {
        reset_decoder_ = false;
        decoder_open_ = false;
        pacer_.Reset();
      }
      repaint_ = false;
      if (!queue_.empty()) {
        job = std::move(queue_.front());
        queue_.pop_front();
        have_job = true;
        behind = queue_.size();
      }
    }

    if (have_job) {
      const int64_t arrived = NowUs();
      int shown = 0;
      bool ok = EnsureDecoder(job);
      if (!ok) {
        failed_ = true;
        continue;
      }
      ok = decoder_.Decode(job.data.data(), job.data.size(), job.pts_us,
                           [&](ID3D11Texture2D* texture, UINT slice) {
                             if (KeepFrame(texture, slice, job.width,
                                           job.height)) {
                               ++shown;
                             }
                           });
      if (!ok) {
        ++decode_errors_;
        fprintf(stderr, "[CTRL] errore del decoder GPU (%d)\n", decode_errors_);
        decoder_open_ = false;
        if (decode_errors_ >= 5) {
          failed_ = true;
          continue;
        }
        std::lock_guard<std::mutex> lock(mutex_);
        queue_.clear();
        need_keyframe_ = true;
        continue;
      }
      if (shown == 0) continue;
      decoded_ += static_cast<uint64_t>(shown);
      const int64_t show_at = pacer_.OnFrame(job.pts_us, arrived);
      // Con altri frame già in coda si è in ritardo: si recupera decodificando
      // e si mostra solo il più recente.
      if (behind > 1) continue;
      if (behind == 0) WaitUntil(show_at);
      ++presented_;
    }
    Render();
    const HRESULT removed = device_->GetDeviceRemovedReason();
    if (FAILED(removed)) {
      // Driver aggiornato o GPU riavviata.
      fprintf(stderr, "[CTRL] GPU riavviata (0x%08lx)\n",
              static_cast<unsigned long>(removed));
      if (++device_losses_ > 3 || !InitDevice()) {
        failed_ = true;
        continue;
      }
      std::lock_guard<std::mutex> lock(mutex_);
      queue_.clear();
      need_keyframe_ = true;
      hud_changed_ = hud_.w > 0;
    } else if (have_job) {
      decode_errors_ = 0;
    }
  }
  ReleaseDevice();
  if (timer_) CloseHandle(timer_);
  CoUninitialize();
}
