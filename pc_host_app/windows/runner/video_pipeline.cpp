#include "video_pipeline.h"

#include "monitors.h"

#include "adaptive_frame_rate.h"
#include "h264_low_latency.h"

#include <io.h>
#include <mmsystem.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>

namespace {

// La risoluzione di default del timer di Windows Ã¨ 15,6 ms: uno
// sleep_for(8ms) ne dorme in realtÃ  ~16, il che da solo limitava la pipeline
// a ~40 fps. timeBeginPeriod(1) la porta a ~1 ms.
class TimerResolutionScope {
 public:
  TimerResolutionScope() { timeBeginPeriod(1); }
  ~TimerResolutionScope() { timeEndPeriod(1); }
};

// Attesa precisa: dorme la parte grossa e fa spin sugli ultimi millisecondi.
void SleepUntil(std::chrono::steady_clock::time_point deadline) {
  while (true) {
    const auto now = std::chrono::steady_clock::now();
    if (now >= deadline) return;
    const auto remain = deadline - now;
    if (remain > std::chrono::milliseconds(2)) {
      std::this_thread::sleep_for(remain - std::chrono::milliseconds(1));
    } else {
      YieldProcessor();
    }
  }
}

constexpr int kIvfHeaderSize = 32;
constexpr int kIvfFrameHeader = 12;

std::wstring Utf8ToWstring(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                      static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                      out.data(), len);
  return out;
}

int64_t NowEpochMicros() {
  FILETIME ft;
  GetSystemTimePreciseAsFileTime(&ft);
  ULARGE_INTEGER ul;
  ul.LowPart = ft.dwLowDateTime;
  ul.HighPart = ft.dwHighDateTime;
  constexpr uint64_t kEpochDiff = 11644473600000000ULL;  // 1601 -> 1970 in Âµs*10
  return static_cast<int64_t>(ul.QuadPart / 10ULL - kEpochDiff);
}

// Encoder AV1 hardware già risultati assenti (un bit per HwEncoder).
std::atomic<uint32_t> g_av1_missing{0};

bool DetectKeyframe(const uint8_t* data, size_t len, int codec, bool first) {
  if (first || len == 0) return true;
  if (codec == 1) {  // VP9
    const uint8_t b0 = data[0];
    if (((b0 >> 6) & 0x03) == 2) {
      const bool show_existing = ((b0 >> 3) & 0x01) == 1;
      if (!show_existing) {
        return ((b0 >> 2) & 0x01) == 0;
      }
    }
    return false;
  }
  size_t idx = 0;
  while (idx < len && idx < 32) {
    const uint8_t header = data[idx];
    if (((header >> 3) & 0x0F) == 1) return true;  // sequence header OBU
    const bool has_ext = ((header >> 2) & 0x01) == 1;
    const bool has_size = ((header >> 1) & 0x01) == 1;
    idx += has_ext ? 2 : 1;
    if (!has_size || idx >= len) break;
    size_t size = 0;
    int shift = 0;
    while (idx < len) {
      const uint8_t byte = data[idx++];
      size |= static_cast<size_t>(byte & 0x7F) << shift;
      if ((byte & 0x80) == 0) break;
      shift += 7;
    }
    idx += size;
  }
  return false;
}

// Schermata protetta (UAC, blocco): nessuna cattura è possibile e passerà da
// sola. Cambiare metodo di cattura peggiorerebbe solo il resto della sessione.
bool IsSecureDesktop() {
  if (GetSystemMetrics(SM_REMOTESESSION) != 0) return false;
  HDESK desk = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
  if (!desk) return GetLastError() == ERROR_ACCESS_DENIED;
  wchar_t name[64]{};
  DWORD needed = 0;
  const bool ok = GetUserObjectInformationW(desk, UOI_NAME, name, sizeof(name),
                                            &needed) != 0;
  CloseDesktop(desk);
  return ok && _wcsicmp(name, L"Default") != 0;
}

void FitSize(int src_w, int src_h, int max_w, int max_h, int& dst_w,
             int& dst_h) {
  if (src_w <= 0 || src_h <= 0) {
    dst_w = 0;
    dst_h = 0;
    return;
  }
  double scale = 1.0;
  if (src_w > max_w || src_h > max_h) {
    const double sx = static_cast<double>(max_w) / src_w;
    const double sy = static_cast<double>(max_h) / src_h;
    scale = std::min(sx, sy);
  }
  dst_w = static_cast<int>(src_w * scale) & ~1;
  dst_h = static_cast<int>(src_h * scale) & ~1;
  if (dst_w < 320) dst_w = 320;
  if (dst_h < 180) dst_h = 180;
}

}  // namespace

VideoPipeline::VideoPipeline(FrameSink sink) : sink_(std::move(sink)) {}

VideoPipeline::~VideoPipeline() { Stop(); }

bool VideoPipeline::DuplicateDesktop() {
  Microsoft::WRL::ComPtr<IDXGIDevice> dxgi_device;
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  Microsoft::WRL::ComPtr<IDXGIOutput> output;
  Microsoft::WRL::ComPtr<IDXGIOutput1> output1;
  duplicate_error_ = S_OK;
  MonitorEntry wanted;
  FindMonitor(monitor_, &wanted);
  if (FAILED(d3d_device_->QueryInterface(IID_PPV_ARGS(&dxgi_device))) ||
      FAILED(dxgi_device->GetAdapter(&adapter)) ||
      FAILED(adapter->EnumOutputs(0, &output))) {
    return false;
  }
  for (UINT i = 0;; ++i) {
    Microsoft::WRL::ComPtr<IDXGIOutput> candidate;
    DXGI_OUTPUT_DESC desc{};
    if (FAILED(adapter->EnumOutputs(i, &candidate))) break;
    if (SUCCEEDED(candidate->GetDesc(&desc)) && wanted.name == desc.DeviceName) {
      output = candidate;
      break;
    }
  }
  if (FAILED(output.As(&output1))) return false;
  duplicate_error_ = output1->DuplicateOutput(d3d_device_, &dxgi_dupl_);
  return SUCCEEDED(duplicate_error_) && dxgi_dupl_ != nullptr;
}

Microsoft::WRL::ComPtr<IDXGIAdapter1> VideoPipeline::AdapterForMonitor() const {
  Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (monitor_.empty() || FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) {
    return nullptr;
  }
  for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, &adapter)); ++i) {
    Microsoft::WRL::ComPtr<IDXGIOutput> output;
    for (UINT o = 0; SUCCEEDED(adapter->EnumOutputs(o, &output)); ++o) {
      DXGI_OUTPUT_DESC desc{};
      if (SUCCEEDED(output->GetDesc(&desc)) && monitor_ == desc.DeviceName) {
        return adapter;
      }
      output.Reset();
    }
    adapter.Reset();
  }
  return nullptr;
}

bool VideoPipeline::InitDxgi(bool keep_output_size) {
  if (dxgi_dupl_ && d3d_device_ && d3d_context_ && staging_tex_) return true;
  // Persa solo la duplicazione (cambio di modalità, UAC, schermo bloccato): si
  // riapre sullo stesso device, così l'encoder GPU resta vivo e il video
  // riparte subito invece di fermarsi per tutta la reinizializzazione.
  if (!dxgi_dupl_ && d3d_device_ && d3d_context_ && staging_tex_ &&
      SUCCEEDED(d3d_device_->GetDeviceRemovedReason())) {
    if (DuplicateDesktop()) {
      DXGI_OUTDUPL_DESC same{};
      dxgi_dupl_->GetDesc(&same);
      if (static_cast<int>(same.ModeDesc.Width) == native_w_ &&
          static_cast<int>(same.ModeDesc.Height) == native_h_) {
        return true;
      }
    } else if (duplicate_error_ == E_ACCESSDENIED ||
               duplicate_error_ == DXGI_ERROR_NOT_CURRENTLY_AVAILABLE) {
      return false;
    }
  }
  ReleaseDxgi();

  D3D_FEATURE_LEVEL level;
  // VIDEO_SUPPORT serve all'encoder GPU; i driver che non lo offrono restano
  // utilizzabili per la sola cattura.
  HRESULT hr = E_FAIL;
  const auto monitor_adapter = AdapterForMonitor();
  for (const UINT flags : {static_cast<UINT>(D3D11_CREATE_DEVICE_VIDEO_SUPPORT |
                                             D3D11_CREATE_DEVICE_BGRA_SUPPORT),
                           0u}) {
    hr = D3D11CreateDevice(monitor_adapter.Get(),
                           monitor_adapter ? D3D_DRIVER_TYPE_UNKNOWN
                                           : D3D_DRIVER_TYPE_HARDWARE,
                           nullptr, flags, nullptr, 0, D3D11_SDK_VERSION,
                           &d3d_device_, &level, &d3d_context_);
    if (SUCCEEDED(hr)) break;
  }
  if (FAILED(hr) || !d3d_device_ || !d3d_context_) {
    ReleaseDxgi();
    return false;
  }

  IDXGIDevice* dxgi_device = nullptr;
  hr = d3d_device_->QueryInterface(__uuidof(IDXGIDevice),
                                   reinterpret_cast<void**>(&dxgi_device));
  if (FAILED(hr) || !dxgi_device) {
    ReleaseDxgi();
    return false;
  }
  // Con un gioco che occupa tutta la GPU la cattura finirebbe in fondo alla
  // coda e il video andrebbe a scatti: la si fa passare davanti.
  dxgi_device->SetGPUThreadPriority(7);
  IDXGIAdapter* adapter = nullptr;
  hr = dxgi_device->GetParent(__uuidof(IDXGIAdapter),
                              reinterpret_cast<void**>(&adapter));
  dxgi_device->Release();
  if (FAILED(hr) || !adapter) {
    ReleaseDxgi();
    return false;
  }
  // Nelle VM (VMware SVGA, VirtualBox) la duplicazione desktop DXGI dà frame
  // neri o alternati (l'immagine "si mette e si toglie"): si passa subito
  // alla cattura GDI BitBlt, stabile anche senza GPU.
  DXGI_ADAPTER_DESC adesc{};
  if (SUCCEEDED(adapter->GetDesc(&adesc))) {
    adapter_vendor_ = adesc.VendorId;
    const std::wstring name = adesc.Description;
    if (name.find(L"VMware") != std::wstring::npos ||
        name.find(L"VirtualBox") != std::wstring::npos ||
        name.find(L"Hyper-V") != std::wstring::npos ||
        name.find(L"QXL") != std::wstring::npos ||
        name.find(L"Virtio") != std::wstring::npos ||
        name.find(L"Standard VGA") != std::wstring::npos ||
        name.find(L"Microsoft Basic") != std::wstring::npos ||
        name.find(L"Basic Render") != std::wstring::npos ||
        name.find(L"Basic Display") != std::wstring::npos) {
      adapter->Release();
      ReleaseDxgi();
      return false;
    }
  }
  adapter->Release();
  if (!DuplicateDesktop()) {
    ReleaseDxgi();
    return false;
  }

  DXGI_OUTDUPL_DESC desc{};
  dxgi_dupl_->GetDesc(&desc);
  native_w_ = static_cast<int>(desc.ModeDesc.Width);
  native_h_ = static_cast<int>(desc.ModeDesc.Height);

  D3D11_TEXTURE2D_DESC tex{};
  tex.Width = desc.ModeDesc.Width;
  tex.Height = desc.ModeDesc.Height;
  tex.MipLevels = 1;
  tex.ArraySize = 1;
  tex.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  tex.SampleDesc.Count = 1;
  tex.Usage = D3D11_USAGE_STAGING;
  tex.BindFlags = 0;
  tex.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  hr = d3d_device_->CreateTexture2D(&tex, nullptr, &staging_tex_);
  if (FAILED(hr) || !staging_tex_) {
    ReleaseDxgi();
    return false;
  }

  // Dimensione del frame che verrà codificato (quella che vede il telefono).
  if (!keep_output_size) {
    FitSize(native_w_, native_h_, max_w_, max_h_, out_w_, out_h_);
    pipe_w_ = cur_w_ = out_w_;
    pipe_h_ = cur_h_ = out_h_;
  } else {
    // I pixel del desktop precedente non sono una cattura valida.
    clean_frame_.clear();
  }
  x_offsets_.clear();
  x_weight_.clear();
  // Il video processor serve solo se c'è da ridimensionare: a 1080p nativo
  // il desktop è già nella risoluzione giusta.
  if (out_w_ != native_w_ || out_h_ != native_h_) {
    InitVideoProcessor();
  }
  return true;
}

// ---------------------------------------------------------------------------
// Ridimensionamento su GPU
// ---------------------------------------------------------------------------

bool VideoPipeline::InitVideoProcessor() {
  ReleaseVideoProcessor();
  if (!d3d_device_ || !d3d_context_) return false;
  if (out_w_ <= 0 || out_h_ <= 0 || native_w_ <= 0 || native_h_ <= 0) {
    return false;
  }

  if (FAILED(d3d_device_->QueryInterface(__uuidof(ID3D11VideoDevice),
                                         reinterpret_cast<void**>(
                                             &video_device_))) ||
      !video_device_) {
    return false;
  }
  if (FAILED(d3d_context_->QueryInterface(__uuidof(ID3D11VideoContext),
                                          reinterpret_cast<void**>(
                                              &video_context_))) ||
      !video_context_) {
    return false;
  }

  D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
  content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  content.InputWidth = static_cast<UINT>(native_w_);
  content.InputHeight = static_cast<UINT>(native_h_);
  content.OutputWidth = static_cast<UINT>(out_w_);
  content.OutputHeight = static_cast<UINT>(out_h_);
  content.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
  if (FAILED(video_device_->CreateVideoProcessorEnumerator(
          &content, &vp_enum_)) ||
      !vp_enum_) {
    ReleaseVideoProcessor();
    return false;
  }
  if (FAILED(video_device_->CreateVideoProcessor(vp_enum_, 0, &vp_)) ||
      !vp_) {
    ReleaseVideoProcessor();
    return false;
  }

  // Texture di input: la copia del desktop alla risoluzione nativa. Serve una
  // texture nostra perché quella di Desktop Duplication non è garantita come
  // input del video processor.
  D3D11_TEXTURE2D_DESC in_desc{};
  in_desc.Width = static_cast<UINT>(native_w_);
  in_desc.Height = static_cast<UINT>(native_h_);
  in_desc.MipLevels = 1;
  in_desc.ArraySize = 1;
  in_desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  in_desc.SampleDesc.Count = 1;
  in_desc.Usage = D3D11_USAGE_DEFAULT;
  in_desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  if (FAILED(d3d_device_->CreateTexture2D(&in_desc, nullptr, &vp_in_tex_)) ||
      !vp_in_tex_) {
    ReleaseVideoProcessor();
    return false;
  }

  D3D11_TEXTURE2D_DESC out_desc{};
  out_desc.Width = static_cast<UINT>(out_w_);
  out_desc.Height = static_cast<UINT>(out_h_);
  out_desc.MipLevels = 1;
  out_desc.ArraySize = 1;
  out_desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  out_desc.SampleDesc.Count = 1;
  out_desc.Usage = D3D11_USAGE_DEFAULT;
  out_desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  if (FAILED(d3d_device_->CreateTexture2D(&out_desc, nullptr, &vp_out_tex_)) ||
      !vp_out_tex_) {
    ReleaseVideoProcessor();
    return false;
  }

  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC ovd{};
  ovd.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  ovd.Texture2D.MipSlice = 0;
  if (FAILED(video_device_->CreateVideoProcessorOutputView(
          vp_out_tex_, vp_enum_, &ovd, &vp_out_view_)) ||
      !vp_out_view_) {
    ReleaseVideoProcessor();
    return false;
  }

  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC ivd{};
  ivd.FourCC = 0;
  ivd.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  ivd.Texture2D.MipSlice = 0;
  ivd.Texture2D.ArraySlice = 0;
  if (FAILED(video_device_->CreateVideoProcessorInputView(
          vp_in_tex_, vp_enum_, &ivd, &vp_in_view_)) ||
      !vp_in_view_) {
    ReleaseVideoProcessor();
    return false;
  }

  // Staging per riportare il frame scalato in memoria leggibile dalla CPU.
  D3D11_TEXTURE2D_DESC st_desc = out_desc;
  st_desc.Usage = D3D11_USAGE_STAGING;
  st_desc.BindFlags = 0;
  st_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  if (FAILED(d3d_device_->CreateTexture2D(&st_desc, nullptr,
                                          &vp_out_staging_)) ||
      !vp_out_staging_) {
    ReleaseVideoProcessor();
    return false;
  }

  video_proc_ok_ = true;
  return true;
}

void VideoPipeline::ReleaseVideoProcessor() {
  video_proc_ok_ = false;
  if (vp_out_view_) {
    vp_out_view_->Release();
    vp_out_view_ = nullptr;
  }
  if (vp_out_staging_) {
    vp_out_staging_->Release();
    vp_out_staging_ = nullptr;
  }
  if (vp_out_tex_) {
    vp_out_tex_->Release();
    vp_out_tex_ = nullptr;
  }
  if (vp_in_tex_) {
    vp_in_tex_->Release();
    vp_in_tex_ = nullptr;
  }
  if (vp_) {
    vp_->Release();
    vp_ = nullptr;
  }
  if (vp_enum_) {
    vp_enum_->Release();
    vp_enum_ = nullptr;
  }
  if (video_context_) {
    video_context_->Release();
    video_context_ = nullptr;
  }
  if (video_device_) {
    video_device_->Release();
    video_device_ = nullptr;
  }
}

bool VideoPipeline::ScaleWithGpu() {
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.InputFrameOrField = 0;
  stream.pInputSurface = vp_in_view_;

  RECT out_rect{0, 0, out_w_, out_h_};
  RECT src_rect{0, 0, native_w_, native_h_};
  video_context_->VideoProcessorSetOutputTargetRect(vp_, TRUE, &out_rect);
  video_context_->VideoProcessorSetStreamSourceRect(vp_, 0, TRUE, &src_rect);
  video_context_->VideoProcessorSetStreamDestRect(vp_, 0, TRUE, &out_rect);

  const HRESULT hr =
      video_context_->VideoProcessorBlt(vp_, vp_out_view_, 0, 1, &stream);
  if (FAILED(hr)) return false;

  d3d_context_->CopyResource(vp_out_staging_, vp_out_tex_);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (FAILED(d3d_context_->Map(vp_out_staging_, 0, D3D11_MAP_READ, 0,
                               &mapped))) {
    return false;
  }
  const size_t row = static_cast<size_t>(out_w_) * 4;
  clean_frame_.resize(row * static_cast<size_t>(out_h_));
  const uint8_t* s = static_cast<const uint8_t*>(mapped.pData);
  for (int y = 0; y < out_h_; ++y) {
    std::memcpy(clean_frame_.data() + static_cast<size_t>(y) * row,
                s + static_cast<size_t>(y) * mapped.RowPitch, row);
  }
  d3d_context_->Unmap(vp_out_staging_, 0);

  // Rete di sicurezza: un blt "riuscito" ma con contenuto vuoto darebbe uno
  // schermo nero. Se
  // succede anche una sola volta si abbandona il percorso GPU.
  if (!gpu_verified_) {
    bool any_pixel = false;
    // Campiona una riga ogni 16 e una colonna ogni 16: basta a distinguere
    // un frame nero da un desktop reale, al costo di microsecondi.
    for (int y = 0; y < out_h_ && !any_pixel; y += 16) {
      const uint32_t* r =
          reinterpret_cast<const uint32_t*>(clean_frame_.data() +
                                            static_cast<size_t>(y) * row);
      for (int x = 0; x < out_w_; x += 16) {
        if (r[x] != 0) {
          any_pixel = true;
          break;
        }
      }
    }
    if (!any_pixel) {
      fprintf(stderr,
              "[PIPE] scaler GPU inattivo (frame vuoto): uso lo scaler CPU\n");
      return false;
    }
    gpu_verified_ = true;
    fprintf(stderr, "[PIPE] scaler GPU attivo\n");
  }
  return true;
}

void VideoPipeline::ReleaseDxgi() {
  CloseNativeEncoder();
  ReleaseVideoProcessor();
  if (staging_tex_) {
    staging_tex_->Release();
    staging_tex_ = nullptr;
  }
  if (dxgi_dupl_) {
    dxgi_dupl_->Release();
    dxgi_dupl_ = nullptr;
  }
  if (d3d_context_) {
    d3d_context_->Release();
    d3d_context_ = nullptr;
  }
  if (d3d_device_) {
    d3d_device_->Release();
    d3d_device_ = nullptr;
  }
  native_w_ = 0;
  native_h_ = 0;
}

bool VideoPipeline::InitGdiCapture(bool keep_output_size) {
  if (gdi_mode_ && gdi_bits_) return true;
  ReleaseGdiCapture();
  MonitorEntry monitor;
  if (!FindMonitor(monitor_, &monitor)) return false;
  gdi_x_ = monitor.rect.left;
  gdi_y_ = monitor.rect.top;
  const int w = monitor.rect.right - monitor.rect.left;
  const int h = monitor.rect.bottom - monitor.rect.top;
  if (w <= 0 || h <= 0) return false;
  gdi_screen_dc_ = GetDC(nullptr);
  if (!gdi_screen_dc_) return false;
  gdi_mem_dc_ = CreateCompatibleDC(gdi_screen_dc_);
  if (!gdi_mem_dc_) {
    ReleaseGdiCapture();
    return false;
  }
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = w;
  bmi.bmiHeader.biHeight = -h;  // top-down
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  gdi_bmp_ = CreateDIBSection(gdi_screen_dc_, &bmi, DIB_RGB_COLORS, &bits,
                              nullptr, 0);
  if (!gdi_bmp_ || !bits) {
    ReleaseGdiCapture();
    return false;
  }
  gdi_old_bmp_ = SelectObject(gdi_mem_dc_, gdi_bmp_);
  gdi_bits_ = bits;
  native_w_ = w;
  native_h_ = h;
  if (!keep_output_size) {
    FitSize(native_w_, native_h_, max_w_, max_h_, out_w_, out_h_);
    pipe_w_ = cur_w_ = out_w_;
    pipe_h_ = cur_h_ = out_h_;
  }
  x_offsets_.clear();
  x_weight_.clear();
  video_proc_ok_ = false;
  // Cattura GDI: nessuna GPU utilizzabile per l'encoding hardware.
  adapter_vendor_ = 0;
  gdi_mode_ = true;
  fprintf(stderr, "[PIPE] cattura GDI: %dx%d -> %dx%d\n", native_w_, native_h_,
          out_w_, out_h_);
  return true;
}

void VideoPipeline::ReleaseGdiCapture() {
  if (gdi_mem_dc_) {
    if (gdi_old_bmp_) {
      SelectObject(gdi_mem_dc_, gdi_old_bmp_);
      gdi_old_bmp_ = nullptr;
    }
    DeleteDC(gdi_mem_dc_);
    gdi_mem_dc_ = nullptr;
  }
  if (gdi_bmp_) {
    DeleteObject(gdi_bmp_);
    gdi_bmp_ = nullptr;
  }
  if (gdi_screen_dc_) {
    ReleaseDC(nullptr, gdi_screen_dc_);
    gdi_screen_dc_ = nullptr;
  }
  gdi_bits_ = nullptr;
  gdi_mode_ = false;
  if (!dxgi_dupl_ && !d3d_device_) {
    native_w_ = 0;
    native_h_ = 0;
  }
}

bool VideoPipeline::CaptureFrameGdi(bool& has_update, bool& idle) {
  has_update = false;
  idle = false;
  if (!gdi_bits_ || !gdi_mem_dc_ || !gdi_screen_dc_) return false;
  if (!BitBlt(gdi_mem_dc_, 0, 0, native_w_, native_h_, gdi_screen_dc_, gdi_x_, gdi_y_,
              SRCCOPY | CAPTUREBLT)) {
    if (gdi_fail_count_ == 0 || gdi_fail_count_ % 300 == 0) {
      fprintf(stderr, "[PIPE] BitBlt GDI fallito (errore %lu)\n",
              static_cast<unsigned long>(GetLastError()));
    }
    ++gdi_fail_count_;
    return false;
  }
  gdi_fail_count_ = 0;
  const uint8_t* src = static_cast<const uint8_t*>(gdi_bits_);
  const size_t pitch = static_cast<size_t>(native_w_) * 4;
  if (cur_w_ == native_w_ && cur_h_ == native_h_) {
    clean_frame_.resize(pitch * static_cast<size_t>(native_h_));
    std::memcpy(clean_frame_.data(), src, clean_frame_.size());
  } else {
    clean_frame_.resize(static_cast<size_t>(cur_w_) * cur_h_ * 4);
    for (int y = 0; y < cur_h_; ++y) {
      const int sy = static_cast<int>(
          static_cast<int64_t>(y) * native_h_ / cur_h_);
      const uint32_t* srow = reinterpret_cast<const uint32_t*>(
          src + static_cast<size_t>(sy) * pitch);
      uint32_t* drow = reinterpret_cast<uint32_t*>(
          clean_frame_.data() + static_cast<size_t>(y) * cur_w_ * 4);
      for (int x = 0; x < cur_w_; ++x) {
        const int sx = static_cast<int>(
            static_cast<int64_t>(x) * native_w_ / cur_w_);
        drow[x] = srow[sx] | 0xFF000000u;
      }
    }
  }
  return ComposeFrame(true, has_update);
}

bool VideoPipeline::CaptureFrame(bool& has_update, bool& idle,
                                 UINT acquire_timeout_ms) {
  has_update = false;
  idle = false;
  if (gdi_mode_) return CaptureFrameGdi(has_update, idle);
  // Dopo una perdita di DXGI il desktop può avere un'altra dimensione.
  // Si riscalano i pixel nel formato della pipe già aperta, senza cambiare
  // la dimensione dichiarata ai decoder mentre arrivano ancora vecchi frame.
  if (!InitDxgi(true)) return false;

  IDXGIResource* resource = nullptr;
  DXGI_OUTDUPL_FRAME_INFO info{};
  const HRESULT hr =
      dxgi_dupl_->AcquireNextFrame(acquire_timeout_ms, &info, &resource);
  if (hr == DXGI_ERROR_WAIT_TIMEOUT) {
    // Nessun frame presentato entro l'attesa: il desktop è fermo.
    idle = true;
    if (native_mode_.load()) return native_frame_valid_;
    if (clean_frame_.empty()) return false;
    return ComposeFrame(false, has_update);
  }
  if (FAILED(hr)) {
    dxgi_dupl_->Release();
    dxgi_dupl_ = nullptr;
    return false;
  }

  // Il compositor segnala anche i soli spostamenti del cursore: non c'è
  // nessun pixel nuovo da codificare, perché il puntatore non fa parte del
  // video. Si evita così una copia della texture e un confronto di 3,7 MB per
  // ogni movimento del mouse, lavoro che rubava tempo alla cattura.
  const bool have_frame =
      native_mode_.load() ? native_frame_valid_ : !clean_frame_.empty();
  if (info.AccumulatedFrames == 0 && info.LastPresentTime.QuadPart == 0 &&
      have_frame) {
    resource->Release();
    dxgi_dupl_->ReleaseFrame();
    idle = true;
    return true;
  }

  ID3D11Texture2D* desktop = nullptr;
  const HRESULT qi = resource->QueryInterface(
      __uuidof(ID3D11Texture2D), reinterpret_cast<void**>(&desktop));
  resource->Release();
  if (FAILED(qi) || !desktop) {
    dxgi_dupl_->ReleaseFrame();
    return false;
  }
  if (native_mode_.load() && native_frame_tex_) {
    // Tutto in memoria video: colore, scala e codifica li fa la GPU. Un frame
    // identico al precedente costa poche decine di byte, quindi non serve
    // leggerlo e confrontarlo con la CPU.
    d3d_context_->CopyResource(native_frame_tex_.Get(), desktop);
    desktop->Release();
    dxgi_dupl_->ReleaseFrame();
    native_frame_valid_ = true;
    has_update = true;
    return true;
  }
  d3d_context_->CopyResource(staging_tex_, desktop);

  // Percorso veloce: la GPU ridimensiona (se serve) e la CPU legge solo il frame di uscita (max 1080p).
  const bool gpu_scale = video_proc_ok_ && vp_in_tex_ != nullptr &&
                         (cur_w_ != native_w_ || cur_h_ != native_h_);
  bool scaled = false;
  if (gpu_scale) {
    d3d_context_->CopyResource(vp_in_tex_, desktop);
    scaled = ScaleWithGpu();
    if (!scaled) {
      // La GPU ha rifiutato il blt: si torna allo scaling in C++.
      ReleaseVideoProcessor();
    }
  }
  // Solo ora si può rilasciare il frame acquisito: DXGI invalida la texture
  // del desktop con ReleaseFrame, quindi va fatto dopo tutte le copie.
  desktop->Release();
  dxgi_dupl_->ReleaseFrame();

  if (!scaled) {
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(
            d3d_context_->Map(staging_tex_, 0, D3D11_MAP_READ, 0, &mapped))) {
      return false;
    }
    const uint8_t* src = static_cast<const uint8_t*>(mapped.pData);
    const int pitch = static_cast<int>(mapped.RowPitch);
    if (cur_w_ == native_w_ && cur_h_ == native_h_) {
      const size_t row = static_cast<size_t>(native_w_) * 4;
      clean_frame_.resize(row * static_cast<size_t>(native_h_));
      for (int y = 0; y < native_h_; ++y) {
        std::memcpy(clean_frame_.data() + static_cast<size_t>(y) * row,
                    src + static_cast<size_t>(y) * pitch, row);
      }
    } else {
      // Ridimensionamento in riduzione: media 2x2 dei quattro pixel più
      // vicini. Per un downscale è meglio del bilineare — fa da filtro
      // anti-alias, quindi il testo resta nitido senza scalini — e costa solo
      // somme e shift, senza moltiplicazioni per pixel.
      clean_frame_.resize(
          static_cast<size_t>(cur_w_) * static_cast<size_t>(cur_h_) * 4);
      if (x_offsets_.size() != static_cast<size_t>(cur_w_)) {
        x_offsets_.resize(static_cast<size_t>(cur_w_));
        for (int x = 0; x < cur_w_; ++x) {
          int x0 =
              static_cast<int>((static_cast<int64_t>(x) * native_w_) / cur_w_);
          const int max_x = native_w_ > 1 ? native_w_ - 2 : 0;
          if (x0 > max_x) x0 = max_x;
          if (x0 < 0) x0 = 0;
          x_offsets_[static_cast<size_t>(x)] = x0;
        }
      }
      const int64_t row_step = (static_cast<int64_t>(native_h_) << 16) / cur_h_;
      int64_t fy = row_step >> 1;
      const int max_y = native_h_ > 1 ? native_h_ - 2 : 0;
      for (int y = 0; y < cur_h_; ++y) {
        int y0 = static_cast<int>(fy >> 16);
        if (y0 > max_y) y0 = max_y;
        if (y0 < 0) y0 = 0;
        const int y1 = y0 + 1 < native_h_ ? y0 + 1 : y0;
        const uint32_t* srow0 = reinterpret_cast<const uint32_t*>(
            src + static_cast<size_t>(y0) * pitch);
        const uint32_t* srow1 = reinterpret_cast<const uint32_t*>(
            src + static_cast<size_t>(y1) * pitch);
        uint32_t* drow = reinterpret_cast<uint32_t*>(
            clean_frame_.data() + static_cast<size_t>(y) * cur_w_ * 4);
        for (int x = 0; x < cur_w_; ++x) {
          const int x0 = x_offsets_[static_cast<size_t>(x)];
          const int x1 = x0 + 1 < native_w_ ? x0 + 1 : x0;
          const uint32_t p00 = srow0[x0];
          const uint32_t p10 = srow0[x1];
          const uint32_t p01 = srow1[x0];
          const uint32_t p11 = srow1[x1];
          const uint32_t b =
              ((p00 & 0xFF) + (p10 & 0xFF) + (p01 & 0xFF) + (p11 & 0xFF)) >> 2;
          const uint32_t g = (((p00 >> 8) & 0xFF) + ((p10 >> 8) & 0xFF) +
                              ((p01 >> 8) & 0xFF) + ((p11 >> 8) & 0xFF)) >> 2;
          const uint32_t r = (((p00 >> 16) & 0xFF) + ((p10 >> 16) & 0xFF) +
                              ((p01 >> 16) & 0xFF) + ((p11 >> 16) & 0xFF)) >> 2;
          // L'alpha del desktop è sempre opaco: si imposta a 255.
          drow[x] = b | (g << 8) | (r << 16) | 0xFF000000u;
        }
        fy += row_step;
      }
    }
    d3d_context_->Unmap(staging_tex_, 0);
  }
  const bool desktop_changed = info.AccumulatedFrames > 0 ||
                               info.LastPresentTime.QuadPart != 0;
  return ComposeFrame(desktop_changed, has_update);
}

bool VideoPipeline::ComposeFrame(bool desktop_changed, bool& has_update) {
  has_update = desktop_changed;
  // Il puntatore non viene disegnato nel video: il telefono mostra una
  // freccia locale che segue il dito senza ritardo.
  // DXGI segnala un frame anche quando il compositor ridisegna pixel identici
  // (finestra che si ridisegna, cursore gestito dal sistema, animazione
  // ferma). Codificare quel frame costa banda senza cambiare un pixel: si
  // confronta con l'ultimo inviato. Con un desktop fermo il traffico scende
  // quasi a zero, come fa il VFR di Sunshine.
  //
  // frame_ è sempre l'ultimo frame inviato, clean_frame_ il nuovo: dopo il
  // confronto i due buffer si scambiano, senza copiare 8,3 MB per frame.
  if (!has_update || clean_frame_.empty()) return true;
  if (!frame_.empty() && frame_.size() == clean_frame_.size() &&
      std::memcmp(frame_.data(), clean_frame_.data(), clean_frame_.size()) ==
          0) {
    has_update = false;
    return true;
  }

  frame_.swap(clean_frame_);
  return true;
}

bool VideoPipeline::StartEncoder(std::string* error) {
  std::lock_guard<std::recursive_mutex> enc_lock(encoder_mutex_);
  StopEncoder();

  // Un solo valore per tutto il comando: -r, GOP e log devono usare lo stesso
  // frame rate anche se la cattura lo cambia in questo momento.
  const int enc_fps = fps_.load();
  const std::wstring ffmpeg = Utf8ToWstring(ffmpeg_path_);
  if (ffmpeg.empty()) {
    if (error) *error = "ffmpeg non trovato";
    return false;
  }

  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE in_r = nullptr;
  HANDLE in_w = nullptr;
  HANDLE out_r = nullptr;
  HANDLE out_w = nullptr;
  // Buffer grande sul pipe stdin: a 1080p un frame BGRA pesa 8,3 MB, quindi
  // con 4 MB la scrittura si fermava a metà frame. Con 12 MB il frame intero
  // entra nel buffer e la pipeline non perde tempo in scambi con ffmpeg.
  if (!CreatePipe(&in_r, &in_w, &sa, 12 << 20)) {
    if (error) *error = "CreatePipe(stdin)";
    return false;
  }
  SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0);
  if (!CreatePipe(&out_r, &out_w, &sa, 1 << 20)) {
    CloseHandle(in_r);
    CloseHandle(in_w);
    if (error) *error = "CreatePipe(stdout)";
    return false;
  }
  SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);

  std::wstring cmd = L"\"" + ffmpeg +
                     L"\" -hide_banner -loglevel error -f rawvideo -pix_fmt "
                     L"bgra -s " + std::to_wstring(pipe_w_) + L"x" +
                     std::to_wstring(pipe_h_) + L" -r " +
                     std::to_wstring(enc_fps) + L" -i pipe:0";

  const HwEncoder enc = CurrentEncoder();
  // Solo AMF accetta direttamente il frame BGRA e converte in NV12 da solo.
  // NVENC, QSV, x264/x265 e VP9/AV1 ricevono NV12 (conversione ffmpeg).
  const bool direct_bgra = enc == HwEncoder::kAmf;
  std::wstring vf;
  if (pipe_w_ != out_w_ || pipe_h_ != out_h_) {
    vf += L"scale=" + std::to_wstring(out_w_) + L":" +
          std::to_wstring(out_h_) + L":flags=bilinear+accurate_rnd";
  }
  if (!direct_bgra) {
    if (!vf.empty()) vf += L",";
    vf += L"format=nv12";
  }
  if (!vf.empty()) cmd += L" -vf " + vf;
  cmd += L" -c:v ";

  const int br = active_bitrate_kbps_.load() > 0
                     ? active_bitrate_kbps_.load()
                     : bitrate_kbps_;
  // VBV di 250 ms e CBR, con tetto a 2000 kbit: un frame non può superare
  // ~250 KB, cioè il massimo che un singolo messaggio KCP (255 frammenti da
  // ~1176 B) può trasportare. A 1080p un IDR troppo grande verrebbe rifiutato
  // dal trasporto e resterebbe fermo nella coda del pacer.
  const int vbv_kbits = std::min(std::max(256, br / 4), 2000);
  // GOP 8 s (era 2 s): il keyframe periodico è un picco di banda che su una
  // rete lenta produce uno scatto. Il recupero vero lo fa la PLI del telefono
  // (encoder riavviato in ~40 ms); il GOP resta solo come rete di sicurezza.
  const int gop = std::max(60, enc_fps * 8);

  auto rate_args = [&](int bufsize) {
    return L" -b:v " + std::to_wstring(br) + L"k -minrate " +
           std::to_wstring(br) + L"k -maxrate " + std::to_wstring(br) +
           L"k -bufsize " + std::to_wstring(bufsize) + L"k -g " +
           std::to_wstring(gop);
  };

  annexb_mode_ = false;
  std::wstring output_format = L"ivf";

  if (codec_ == kCodecH264 || codec_ == kCodecH265) {
    // H.264/H.265: encoder hardware della GPU presente (NVENC per NVIDIA, QSV
    // per Intel, AMF per AMD) e fallback software x264/x265. Stesse logiche di
    // RustDesk e Sunshine: bassa latenza, nessun B-frame. Contenitore AVI:
    // dichiara la lunghezza di ogni frame (vedi AviStreamParser).
    const bool hevc = codec_ == kCodecH265;
    annexb_mode_ = true;
    avi_.Reset();
    output_format = L"avi -flush_packets 1";
    if (enc == HwEncoder::kSoftware) {
      cmd += hevc ? L"libx265" : L"libx264";
      if (hevc) {
        cmd += L" -preset ultrafast -tune zerolatency -x265-params "
               L"log-level=error:aud=1:repeat-headers=1:bframes=0:scenecut=0";
      } else {
        // superfast costa ~1 ms in più di ultrafast ma a parità di qualità
        // usa molta meno banda (CABAC, deblocking, ricerca migliore).
        cmd += std::thread::hardware_concurrency() >= 8 ? L" -preset superfast"
                                                        : L" -preset ultrafast";
        cmd += L" -tune zerolatency -profile:v high -qmin 18 "
               L"-x264-params aud=1:repeat-headers=1:scenecut=0";
      }
      cmd += rate_args(vbv_kbits);
    } else if (enc == HwEncoder::kNvenc) {
      // NVIDIA NVENC: preset più veloce (p1), tuning low latency, CBR,
      // nessun ritardo di riordino, IDR forzati e AUD per il parser.
      cmd += hevc ? L"hevc_nvenc" : L"h264_nvenc";
      cmd += L" -preset p1 -tune ll -rc cbr -zerolatency 1 -delay 0 -bf 0";
      cmd += L" -rc-lookahead 0 -forced-idr 1 -aud 1";
      cmd += rate_args(vbv_kbits);
      if (hevc) {
        cmd += L" -profile:v main";
      } else {
        cmd += L" -profile:v high -level 4.2";
      }
    } else if (enc == HwEncoder::kQsv) {
      // Intel Quick Sync: preset veryfast, nessun look-ahead, profondità 1
      // (niente coda di frame), nessun B-frame, CBR senza ritardo.
      cmd += hevc ? L"hevc_qsv" : L"h264_qsv";
      cmd += L" -preset veryfast -async_depth 1 -bf 0 -aud 1";
      // -look_ahead esiste solo in h264_qsv: in hevc_qsv l'opzione veniva
      // ignorata (warning) e il look-ahead hardware restava attivo.
      if (!hevc) cmd += L" -look_ahead 0";
      cmd += L" -low_delay_brc 1 -forced_idr 1";
      cmd += rate_args(vbv_kbits);
      if (hevc) {
        cmd += L" -profile:v main";
      } else {
        cmd += L" -profile:v high";
      }
    } else {
      // AMD AMF (valori presi da Sunshine): VBAQ attivo, preanalysis spento,
      // nessun B-frame, 1 slice, CBR + HRD.
      cmd += hevc ? L"hevc_amf" : L"h264_amf";
      cmd += L" -usage lowlatency_high_quality -quality quality";
      cmd += L" -rc cbr -vbaq 1 -preencode 0 -enforce_hrd 1";
      // Tetto esplicito sulla singola access unit (2 Mbit = 250 KB): vale
      // anche per i keyframe 1080p e li mantiene dentro un messaggio KCP.
      cmd += L" -max_au_size 2000000";
      // async_depth 1: con il default (16) l'encoder tiene 16 frame in coda,
      // cioè ~270 ms di latenza nascosta che nessun altro accorgimento
      // recupera.
      cmd += L" -async_depth 1 -bf 0 -slices 1 -latency 1";
      cmd += L" -aud 1";
      // SPS/PPS (e VPS per HEVC) all'inizio di OGNI IDR, come repeat-headers
      // di x264 e come fa Sunshine: così ogni keyframe è autosufficiente e il
      // decoder del telefono/PC può configurarsi anche dopo un cambio codec o
      // una PLI (senza, MediaCodec restava senza csd -> nero/errore).
      // -header_insertion_mode esiste solo in hevc_amf: in h264_amf veniva
      // ignorata: EmitAnnexB antepone i
      // parameter_sets_ a ogni keyframe. -forced_idr 1 è obbligatorio in AMF
      // (default false): senza, la PLI non produce un IDR vero.
      if (hevc) cmd += L" -header_insertion_mode 2";
      cmd += L" -forced_idr 1";
      cmd += rate_args(vbv_kbits);
      if (hevc) {
        cmd += L" -profile:v main";
      } else {
        cmd += L" -profile:v high -level 4.2";
      }
    }
  } else if (codec_ == kCodecVp9) {
    cmd += L"libvpx-vp9 -deadline realtime -cpu-used 8 -row-mt 1 "
           L"-tile-columns 2 -frame-parallel 1 -lag-in-frames 0 "
           L"-error-resilient 1";
    cmd += rate_args(vbv_kbits);
  } else if (enc == HwEncoder::kNvenc) {
    cmd += L"av1_nvenc -preset p1 -tune ull -rc cbr -zerolatency 1 -delay 0 "
           L"-rc-lookahead 0 -forced-idr 1";
    cmd += rate_args(vbv_kbits);
  } else if (enc == HwEncoder::kQsv) {
    cmd += L"av1_qsv -preset veryfast -async_depth 1 -bf 0 -low_delay_brc 1 "
           L"-forced_idr 1";
    cmd += rate_args(vbv_kbits);
  } else if (enc == HwEncoder::kAmf) {
    cmd += L"av1_amf -usage ultralowlatency -quality speed -rc cbr "
           L"-enforce_hrd 1 -async_depth 1 -forced_idr 1";
    cmd += rate_args(vbv_kbits);
  } else {
    // -cpu-used accetta al massimo 8: con 10 ffmpeg usciva subito e AV1
    // restava a 0 fps. Le velocità in tempo reale oltre 8 si chiedono a libaom
    // con -aom-params.
    // tune-content=screen (copia di blocchi e tavolozze) su testo che scorre
    // usa ~7 volte meno banda, con un'immagine più fedele.
    const unsigned cpus = std::max(2u, std::thread::hardware_concurrency());
    cmd += L"libaom-av1 -usage realtime -cpu-used 8 -row-mt 1 "
           L"-lag-in-frames 0";
    if (software_failures_.load() == 0) {
      cmd += L" -tiles 4x2 -threads " + std::to_wstring(std::min(8u, cpus));
      cmd += cpus >= 12 ? L" -aom-params cpu-used=10:tune-content=screen"
                        : L" -aom-params cpu-used=11:tune-content=screen";
    }
    cmd += rate_args(vbv_kbits);
  }
  cmd += L" -f " + output_format + L" pipe:1";

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = in_r;
  si.hStdOutput = out_w;
  // Gli errori di ffmpeg finiscono nel log nativo: senza, un encoder che esce
  // appena avviato non lasciava traccia del motivo.
  HANDLE err_w = nullptr;
  const int err_fd = _fileno(stderr);
  if (err_fd >= 0) {
    const auto err_h = reinterpret_cast<HANDLE>(_get_osfhandle(err_fd));
    if (err_h != INVALID_HANDLE_VALUE && err_h != nullptr &&
        !DuplicateHandle(GetCurrentProcess(), err_h, GetCurrentProcess(),
                         &err_w, 0, TRUE, DUPLICATE_SAME_ACCESS)) {
      err_w = nullptr;
    }
  }
  si.hStdError = err_w;

  PROCESS_INFORMATION pi{};
  std::wstring mutable_cmd = cmd;
  const BOOL ok = CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr,
                                 TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si,
                                 &pi);
  CloseHandle(in_r);
  CloseHandle(out_w);
  if (err_w) CloseHandle(err_w);
  if (!ok) {
    CloseHandle(in_w);
    CloseHandle(out_r);
    if (error) *error = "CreateProcess(ffmpeg) fallita";
    return false;
  }

  proc_ = pi;
  auto pipe = std::make_shared<StdinPipe>();
  pipe->h = in_w;
  {
    std::lock_guard<std::mutex> slock(stdin_mutex_);
    stdin_pipe_ = pipe;
  }
  stdout_r_ = out_r;
  encoder_pipe_w_ = pipe_w_;
  encoder_pipe_h_ = pipe_h_;
  encoder_fps_ = enc_fps;
  encoder_output_seen_ = false;
  failure_handled_ = false;
  const int64_t now_ms = static_cast<int64_t>(GetTickCount64());
  encoder_start_ms_ = now_ms;
  last_input_ms_ = now_ms;
  last_output_ms_ = now_ms;
  encoder_alive_ = true;
  fprintf(stderr, "[PIPE] encoder %s avviato (%dx%d, %d kbps, %d fps)\n",
          EncoderName(enc), pipe_w_, pipe_h_, br, enc_fps);
  return true;
}

void VideoPipeline::StopEncoder() {
  std::lock_guard<std::recursive_mutex> enc_lock(encoder_mutex_);
  encoder_alive_ = false;
  // Terminare prima il processo: la pipe di ingresso si chiude e l'eventuale
  // WriteFile in corso nel thread di cattura fallisce subito. Solo dopo si
  // chiudono gli handle, così nessuno usa un handle già chiuso.
  if (proc_.hProcess) {
    TerminateProcess(proc_.hProcess, 0);
    WaitForSingleObject(proc_.hProcess, 500);
    CloseHandle(proc_.hProcess);
    proc_.hProcess = nullptr;
  }
  if (proc_.hThread) {
    CloseHandle(proc_.hThread);
    proc_.hThread = nullptr;
  }
  // Se la cattura è rimasta dentro WriteFile (encoder bloccato che non ha
  // ancora chiuso la pipe) la si sblocca: altrimenti join/stop resterebbero
  // appesi per sempre e la finestra dell'host si congelerebbe.
  if (capture_thread_.joinable()) {
    CancelSynchronousIo(capture_thread_.native_handle());
  }
  {
    // Il reset chiude l'handle solo se nessuna WriteFile lo sta usando; se
    // la cattura lo tiene ancora, lo chiuderà lei uscendo dal ciclo.
    std::lock_guard<std::mutex> slock(stdin_mutex_);
    stdin_pipe_.reset();
  }
  // Il read end della pipe stdout va chiuso a ogni riavvio dell'encoder:
  // prima restava aperto e StartEncoder lo sovrascriveva (handle perso).
  if (stdout_r_) {
    CloseHandle(stdout_r_);
    stdout_r_ = nullptr;
  }
}

const char* VideoPipeline::EncoderName(HwEncoder enc) {
  switch (enc) {
    case HwEncoder::kNvenc:
      return "NVENC (NVIDIA)";
    case HwEncoder::kQsv:
      return "QSV (Intel)";
    case HwEncoder::kAmf:
      return "AMF (AMD)";
    case HwEncoder::kSoftware:
      return "software";
  }
  return "software";
}

std::vector<VideoPipeline::HwEncoder> VideoPipeline::BuildEncoderCandidates()
    const {
  // VP9 non ha encoder hardware utilizzabili qui.
  if (codec_ == kCodecVp9) return {HwEncoder::kSoftware};
  // Cattura GDI = VM o desktop senza GPU utilizzabile: niente encoder hardware.
  if (gdi_mode_) return {HwEncoder::kSoftware};
  // Ordine in base al produttore della GPU collegata (VendorId PCI), poi gli
  // altri encoder hardware presenti (es. iGPU Intel + scheda NVIDIA) e infine
  // il fallback software.
  std::vector<HwEncoder> order;
  switch (adapter_vendor_) {
    case 0x8086:  // Intel
      order = {HwEncoder::kQsv, HwEncoder::kNvenc, HwEncoder::kAmf};
      break;
    case 0x1002:  // AMD
    case 0x1022:
      order = {HwEncoder::kAmf, HwEncoder::kNvenc, HwEncoder::kQsv};
      break;
    default:
      order = {HwEncoder::kNvenc, HwEncoder::kQsv, HwEncoder::kAmf};
      break;
  }
  if (codec_ == kCodecAv1) {
    // Solo le GPU recenti codificano AV1: provare ffmpeg con ognuna costava
    // ~200 ms l'una, quindi si chiede prima a Windows e non si riprova con
    // quelle che hanno già detto di no.
    if (!Av1EncoderAvailable()) return {HwEncoder::kSoftware};
    order.erase(std::remove_if(order.begin(), order.end(),
                               [](HwEncoder e) {
                                 return (g_av1_missing.load() &
                                         (1u << static_cast<unsigned>(e))) != 0;
                               }),
                order.end());
  }
  order.push_back(HwEncoder::kSoftware);
  return order;
}

bool VideoPipeline::TryAdvanceEncoder() {
  std::lock_guard<std::recursive_mutex> enc_lock(encoder_mutex_);
  const size_t next = candidate_index_.load() + 1;
  if (next >= candidates_.size()) return false;
  if (codec_ == kCodecAv1 && !encoder_output_seen_.load()) {
    g_av1_missing |= 1u << static_cast<unsigned>(CurrentEncoder());
  }
  candidate_index_.store(next);
  const HwEncoder enc = CurrentEncoder();
  if (enc == HwEncoder::kSoftware) {
    const int capped = std::min(fps_.load(), SoftwareFpsLimit());
    fps_ = capped;
    if (feed_fps_.load() > capped) feed_fps_ = capped;
  }
  fprintf(stderr, "[PIPE] encoder non disponibile, provo: %s\n",
          EncoderName(enc));
  return true;
}

void VideoPipeline::OnEncoderFailed() {
  std::lock_guard<std::recursive_mutex> enc_lock(encoder_mutex_);
  // Cattura e lettore possono accorgersi entrambi della stessa uscita.
  if (failure_handled_) return;
  failure_handled_ = true;
  if (TryAdvanceEncoder()) return;
  if (encoder_output_seen_.load()) {
    // Ha funzionato fino a ora: basta riavviarlo.
    software_failures_ = 0;
    return;
  }
  // Il secondo tentativo usa gli argomenti minimi (vedi StartEncoder): se
  // fallisce anche quello, riavviare all'infinito non serve.
  if (++software_failures_ == 2) {
    fprintf(stderr, "[PIPE] codec %d non utilizzabile su questo PC\n", codec_);
    if (codec_failed_) codec_failed_(codec_);
  }
}

int VideoPipeline::SoftwareFpsLimit() const {
  // x264 superfast a 1080p60 occupa ~2 core: con 8 thread hardware c'è spazio.
  // VP9 e AV1 ne vogliono 12 (misurati ~12 ms a frame), x265 costa di più. Sui
  // PC piccoli e nelle VM 30 fps regolari sono meglio di 60 a singhiozzo.
  const unsigned cpus = std::thread::hardware_concurrency();
  if (codec_ == kCodecH264) return cpus >= 8 ? 60 : 30;
  if (codec_ == kCodecH265) return 30;
  return cpus >= 12 ? 60 : 30;
}

VideoPipeline::NativeState VideoPipeline::EnsureNativeEncoder() {
  if (native_encoder_ && !native_encoder_->failed()) return NativeState::kReady;
  if (native_encoder_) {
    // Guasto a video già avviato (driver riavviato, GPU rimossa): si ritenta
    // con un device nuovo. Se succede di continuo non è un caso isolato.
    const int64_t alive =
        static_cast<int64_t>(GetTickCount64()) - native_opened_ms_;
    native_open_failures_ = alive > 10000 ? 1 : native_open_failures_ + 1;
    ReleaseDxgi();
    if (native_open_failures_ >= 3) return NativeState::kUnavailable;
  }
  if (!InitDxgi(true)) return NativeState::kRetry;

  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = static_cast<UINT>(native_w_);
  desc.Height = static_cast<UINT>(native_h_);
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  native_frame_valid_ = false;
  if (FAILED(d3d_device_->CreateTexture2D(
          &desc, nullptr, native_frame_tex_.ReleaseAndGetAddressOf()))) {
    return NativeState::kUnavailable;
  }
  auto encoder = std::make_unique<MfVideoEncoder>();
  std::string error;
  const int fps = fps_.load();
  const int kbps = active_bitrate_kbps_.load();
  if (!encoder->Open(d3d_device_, codec_ == kCodecH265, native_w_, native_h_,
                     out_w_, out_h_, fps, kbps,
                     [this](std::vector<uint8_t>&& payload, bool key,
                            int64_t pts) {
                       OnNativeFrame(std::move(payload), key, pts);
                     },
                     &error)) {
    fprintf(stderr, "[PIPE] encoder GPU non disponibile: %s\n", error.c_str());
    native_frame_tex_.Reset();
    return NativeState::kUnavailable;
  }
  native_encoder_ = std::move(encoder);
  native_opened_ms_ = static_cast<int64_t>(GetTickCount64());
  encoder_start_ms_ = native_opened_ms_;
  encoder_fps_ = fps;
  encoder_pipe_w_ = pipe_w_;
  encoder_pipe_h_ = pipe_h_;
  force_keyframe_ = true;
  encoder_alive_ = true;
  fprintf(stderr, "[PIPE] encoder GPU %s avviato (%dx%d, %d kbps, %d fps)\n",
          native_encoder_->name().c_str(), out_w_, out_h_, kbps, fps);
  return NativeState::kReady;
}

void VideoPipeline::CloseNativeEncoder() {
  if (native_encoder_) {
    native_encoder_->Close();
    native_encoder_.reset();
  }
  native_frame_tex_.Reset();
  native_frame_valid_ = false;
}

void VideoPipeline::FallBackToFfmpeg(const char* reason) {
  fprintf(stderr, "[PIPE] passo a ffmpeg (%s)\n", reason);
  CloseNativeEncoder();
  encoder_alive_ = false;
  native_mode_ = false;
  if (IsSoftwareEncoder()) {
    fps_ = std::min(fps_.load(), SoftwareFpsLimit());
    feed_fps_ = std::min(feed_fps_.load(), fps_.load());
  }
  // La prima cattura deve riempire i buffer in memoria di sistema.
  frame_.clear();
  clean_frame_.clear();
  restart_requested_ = true;
}

void VideoPipeline::OnNativeFrame(std::vector<uint8_t>&& payload, bool keyframe,
                                  int64_t pts_us) {
  // Keyframe troppo grande per il trasporto: si rifà subito, più compresso.
  if (payload.size() > kMaxFrameBytes) {
    fprintf(stderr, "[PIPE] frame da %zu byte troppo grande: lo ricomprimo\n",
            payload.size());
    shrink_keyframe_ = true;
    force_keyframe_ = true;
    return;
  }
  if (sink_) sink_(std::move(payload), keyframe, out_w_, out_h_, pts_us);
}

bool VideoPipeline::Start(const std::string& ffmpeg_path, int codec,
                          int bitrate_kbps, int fps, int max_width,
                          int max_height, std::string* error) {
  if (running_.load()) return true;
  ffmpeg_path_ = ffmpeg_path;
  codec_ = codec;
  bitrate_kbps_ = std::max(300, std::min(bitrate_kbps, 40000));
  requested_bitrate_kbps_ = bitrate_kbps_;
  active_bitrate_kbps_ = bitrate_kbps_;
  last_bitrate_change_ms_ = GetTickCount64();
  encoder_start_ms_ = static_cast<int64_t>(GetTickCount64());
  stable_seconds_ = 0;
  parameter_sets_.clear();
  fps_ = std::max(5, std::min(fps, 120));
  fps_cap_ = 0;
  requested_fps_ = 0;
  // Stato per-sessione: senza reset, i timestamp o le statistiche della
  // sessione precedente potevano essere accoppiati ai primi frame nuovi.
  {
    std::lock_guard<std::mutex> lock(pts_mutex_);
    pts_queue_.clear();
  }
  capture_ts_us_ = 0;
  cap_frames_ = 0;
  cap_ms_sum_ = 0;
  wr_ms_sum_ = 0;
  stat_start_ = {};
  keyframe_segments_ = 0;
  keyframe_grace_until_ms_ = 0;
  last_keyframe_request_ms_ = 0;
  max_w_ = max_width > 0 ? max_width : 1920;
  max_h_ = max_height > 0 ? max_height : 1080;
  frame_.clear();
  clean_frame_.clear();
  x_offsets_.clear();

  // In sessione RDP il compositor non presenta frame a DXGI: la pipeline
  // parte, ma non esce nessun frame (0 fps). BitBlt GDI legge il desktop
  // anche fermo e in sessione remota.
  const bool remote_session = GetSystemMetrics(SM_REMOTESESSION) != 0;
  if (remote_session) {
    fprintf(stderr, "[PIPE] sessione RDP: uso cattura GDI\n");
  }
  if (remote_session || !InitDxgi()) {
    if (!InitGdiCapture()) {
      if (error) *error = "cattura DXGI/GDI non disponibile";
      return false;
    }
  }
  if (cur_w_ <= 0 || cur_h_ <= 0) {
    ReleaseDxgi();
    ReleaseGdiCapture();
    if (error) *error = "dimensioni schermo non valide";
    return false;
  }
  // Encoder hardware in ordine di preferenza per la GPU presente; in VM o
  // senza GPU si parte direttamente dal software.
  candidates_ = BuildEncoderCandidates();
  candidate_index_ = 0;
  software_failures_ = 0;
  encoder_pipe_w_ = 0;
  encoder_pipe_h_ = 0;
  encoder_output_seen_ = false;
  // Encoder GPU nel processo: lo apre il thread di cattura, così i ~150 ms di
  // apertura del driver non bloccano l'interfaccia e la connessione.
  native_mode_ = gpu_encoder_allowed_ && !gdi_mode_ &&
                 (codec_ == kCodecH264 || codec_ == kCodecH265);
  native_open_failures_ = 0;
  force_keyframe_ = false;
  shrink_keyframe_ = false;
  keyframe_shrink_ = 1;
  bitrate_state_ = {};
  if (IsSoftwareEncoder()) {
    fps_ = std::min(fps_.load(), SoftwareFpsLimit());
  }
  feed_fps_ = fps_.load();
  if (!native_mode_.load() && !StartEncoder(error)) {
    ReleaseDxgi();
    ReleaseGdiCapture();
    return false;
  }

  running_ = true;
  capture_thread_ = std::thread(&VideoPipeline::CaptureLoop, this);
  reader_thread_ = std::thread(&VideoPipeline::ReaderLoop, this);
  return true;
}

// ---------------------------------------------------------------------------
// Controllo di congestione (AIMD)
// ---------------------------------------------------------------------------

// Se la coda KCP resta sopra questa frazione del budget per qualche secondo,
// la rete non tiene il bitrate richiesto: lo abbassiamo.
constexpr double kQueueHighRatio = 0.90;
// Sotto questa frazione la rete Ã¨ libera: possiamo provare a salire.
constexpr double kQueueLowRatio = 0.35;
// Intervallo minimo fra due cambi di bitrate.
constexpr int64_t kBitrateCooldownMs = 10000;
// Dopo un avvio o un riavvio dell'encoder il primo keyframe riempie la coda:
// non è congestione, va ignorato.
constexpr int64_t kEncoderWarmupMs = 3000;

void VideoPipeline::ApplyCongestionControl() {
  const int64_t now_ms = static_cast<int64_t>(GetTickCount64());
  if (now_ms - encoder_start_ms_.load() <
      (native_mode_.load() ? 500 : kEncoderWarmupMs)) {
    return;
  }

  const int current = active_bitrate_kbps_.load();
  const bool native = native_mode_.load();
  // Con lo schermo fermo Dart smette di riportare la coda: un valore vecchio
  // non descrive più la rete.
  const bool queue_fresh = GetTickCount64() - queue_ts_ms_.load() < 250;
  const int queue = native && !queue_fresh ? 0 : queue_segments_.load();
  const double bytes_per_s = static_cast<double>(current) * 1000.0 / 8.0;
  const int rtt_ms = std::min(400, std::max(5, rtt_ms_.load()));
  // In volo "fisiologico" = banda × RTT, più 30 ms di margine. Il confronto
  // con un budget fisso (~100 ms di bitrate) era sbagliato: su una rete con
  // RTT alto (Tailscale 60-120 ms) la coda a regime è già oltre la soglia,
  // quindi il bitrate veniva tagliato di continuo fino al minimo e il frame
  // rate oscillava.
  // La coda riportata ora contiene solo i segmenti già inviati e non ancora
  // confermati: il pacer non viene più scambiato per congestione. Il budget
  // include anche il pacer (mezzo BDP) per non reagire a un normale burst.
  const double budget_bytes =
      bytes_per_s * rtt_ms / 1000.0 * 1.5 + bytes_per_s * 0.050;
  const int budget = static_cast<int>(
      std::max(12.0, std::min(400.0, budget_bytes / 1200.0)));
  const int min_rtt = rtt_min_ms_.load();
  const int queue_delay_ms =
      min_rtt > 0 && rtt_ms > min_rtt ? rtt_ms - min_rtt : 0;
  if (native) {
    const double load =
        static_cast<double>(queue) /
        (budget + (static_cast<uint64_t>(now_ms) <
                           keyframe_grace_until_ms_.load()
                       ? keyframe_segments_.load()
                       : 0));
    const int next = adaptive_bitrate::Next(current, requested_bitrate_kbps_,
                                            load, queue_delay_ms, now_ms,
                                            bitrate_state_);
    if (next != current) {
      active_bitrate_kbps_ = next;
      bitrate_kbps_ = next;
      if (native_encoder_) native_encoder_->SetBitrate(next);
    }
    return;
  }
  // Il bitrate si tocca solo quando anche gli FPS sono al minimo: prima si
  // riduce il frame rate (nessun IDR, nessuna catena rotta), poi, se non
  // basta, si riduce il bitrate con un riavvio dell'encoder.
  const int cap_fps = fps_cap_.load();
  const int target_fps_cc =
      std::max(5, cap_fps > 0 ? std::min(fps_.load(), cap_fps) : fps_.load());
  const int floor_fps = adaptive_frame_rate::FloorFps(target_fps_cc);
  const bool fps_at_floor = feed_fps_.load() <= floor_fps + 1;

  if (queue > static_cast<int>(budget * kQueueHighRatio) ||
      queue_delay_ms > 80) {
    low_since_ms_ = 0;
    if (high_since_ms_ == 0) high_since_ms_ = now_ms;
    if (!fps_at_floor) return;
    // 1,5 s consecutivi: la rete è davvero satura, non è un keyframe.
    if (now_ms - high_since_ms_ < 1500) return;
    if (now_ms - last_bitrate_change_ms_ < 2000) return;
    high_since_ms_ = 0;
    const int next = std::max(600, static_cast<int>(current * 0.80));
    if (next < current) {
      fprintf(stderr,
              "[PIPE] congestione: bitrate %d -> %d kbps (queue=%d/%d)\n",
              current, next, queue, budget);
      active_bitrate_kbps_ = next;
      bitrate_kbps_ = next;
      last_bitrate_change_ms_ = now_ms;
      stable_seconds_ = 0;
      // ffmpeg non accetta cambi di bitrate a caldo: il thread lettore
      // riavvia l'encoder (e il nuovo flusso riparte con un keyframe, quindi
      // il telefono non perde nulla).
      restart_requested_ = true;
    }
    return;
  }
  high_since_ms_ = 0;

  if (queue <= static_cast<int>(budget * kQueueLowRatio) &&
      queue_delay_ms < 40 && feed_fps_.load() >= target_fps_cc - 1) {
    if (low_since_ms_ == 0) low_since_ms_ = now_ms;
    // 6 s di coda bassa (con gli FPS già al massimo) prima di salire.
    if (now_ms - low_since_ms_ < 6000) return;
    if (now_ms - last_bitrate_change_ms_ < kBitrateCooldownMs) return;
    if (current < requested_bitrate_kbps_) {
      const int next =
          std::min(requested_bitrate_kbps_, static_cast<int>(current * 1.15));
      if (next > current) {
        fprintf(stderr, "[PIPE] banda libera: bitrate %d -> %d kbps\n", current,
                next);
        active_bitrate_kbps_ = next;
        bitrate_kbps_ = next;
        last_bitrate_change_ms_ = now_ms;
        low_since_ms_ = 0;
        restart_requested_ = true;
      }
    }
  } else {
    low_since_ms_ = 0;
  }
}

void VideoPipeline::UpdateAdaptiveFrameRate(int queue_segments,
                                            int budget_segments,
                                            int rtt_ms) {
  const int64_t now_ms = static_cast<int64_t>(GetTickCount64());
  if (now_ms - rate_eval_ms_ < 100) return;
  rate_eval_ms_ = now_ms;

  if (feed_fps_.load() <= 0) {
    feed_fps_ = fps_.load();
    return;
  }

  const int cap = fps_cap_.load();
  const int base_fps = fps_.load();
  const int target_fps =
      std::max(5, cap > 0 ? std::min(base_fps, cap) : base_fps);
  if (feed_fps_.load() > target_fps) feed_fps_ = target_fps;
  const int min_rtt = rtt_min_ms_.load();
  const int queue_delay_ms =
      min_rtt > 0 && rtt_ms > min_rtt ? rtt_ms - min_rtt : 0;
  const int before = feed_fps_.load();
  // L'encoder GPU cambia bitrate a caldo: finché c'è margine si riduce quello
  // e il movimento resta fluido.
  if (native_mode_.load() &&
      active_bitrate_kbps_.load() >
          adaptive_bitrate::FloorKbps(requested_bitrate_kbps_)) {
    queue_segments = std::min(queue_segments, budget_segments / 2);
    if (queue_delay_ms > 80) {
      fps_lower_since_ms_ = 0;
      return;
    }
  }
  const auto decision = adaptive_frame_rate::Evaluate(
      before, target_fps, queue_segments, budget_segments, queue_delay_ms,
      now_ms, fps_lower_since_ms_, fps_raise_since_ms_);
  if (decision.feed_fps != before) {
    feed_fps_ = decision.feed_fps;
    if (decision.lowered) {
      fprintf(stderr, "[PIPE] rete lenta: fps -> %d (queue=%d/%d delay=%dms)\n",
              decision.feed_fps, queue_segments, budget_segments,
              queue_delay_ms);
    }
  }
}

void VideoPipeline::Stop() {
  const bool was_running = running_.exchange(false);
  // Il thread lettore è l'unico che usa stdout_r_ e proc_ mentre la pipeline
  // gira: va fermato PRIMA di chiudere i pipe. Prima StopEncoder girava sul
  // thread principale insieme al riavvio dell'encoder nel lettore: doppia
  // CloseHandle/StartEncoder e l'app poteva chiudersi con un crash.
  if (reader_thread_.joinable()) reader_thread_.join();
  StopEncoder();
  if (capture_thread_.joinable()) capture_thread_.join();
  CloseNativeEncoder();
  native_mode_ = false;
  ReleaseDxgi();
  ReleaseGdiCapture();
  frame_.clear();
  (void)was_running;
}

void VideoPipeline::RequestKeyframe() {
  if (!running_.load() || !encoder_alive_.load()) return;
  if (restarting_.load()) return;
  const int64_t now_ms = static_cast<int64_t>(GetTickCount64());
  if (native_mode_.load()) {
    // Nessun riavvio: il prossimo frame esce come keyframe, ~10 ms dopo.
    const int64_t previous = last_keyframe_request_ms_.load();
    if (previous != 0 && now_ms - previous < 150) return;
    last_keyframe_request_ms_ = now_ms;
    force_keyframe_ = true;
    return;
  }
  // Appena riavviato l'encoder ha già in uscita un IDR: una PLI arrivata in
  // questo momento provocherebbe un altro riavvio a vuoto (video a scatti).
  const int64_t started = encoder_start_ms_.load();
  if (started != 0 && now_ms - started < 400) return;
  const int64_t last = last_keyframe_request_ms_.load();
  if (last != 0 && now_ms - last < kKeyframeMinIntervalMs) return;
  last_keyframe_request_ms_ = now_ms;
  // Riavviare SOLO l'encoder costa ~40 ms e produce un IDR come primo frame:
  // la cattura DXGI, il resize e i thread restano vivi. Prima una PLI
  // rifaceva anche tutta l'inizializzazione DXGI (300-600 ms di video fermo),
  // e con una rete con perdite le PLI arrivano spesso: era una delle cause
  // principali del frame rate instabile.
  restart_requested_ = true;
}

void VideoPipeline::NoteKeyframe(int bytes) {
  if (bytes <= 0) return;
  int segments = (bytes + 1199) / 1200;
  if (segments < 1) segments = 1;
  if (segments > 255) segments = 255;
  keyframe_segments_ = segments;
  keyframe_grace_until_ms_ = GetTickCount64() + kKeyframeGraceMs;
}

void VideoPipeline::SetBitrate(int kbps) {
  const int clamped = std::max(300, std::min(kbps, 40000));
  if (clamped == requested_bitrate_kbps_) return;
  // Applicato dal thread di cattura, che è l'unico a scrivere i campi
  // dell'encoder: qui si passa solo la richiesta.
  bitrate_request_kbps_ = clamped;
}

void VideoPipeline::CaptureLoop() {
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
  const TimerResolutionScope timer_resolution;
  int64_t last_send = 0;
  // La cattura non gira più a orologio su una griglia fissa: aspetta il
  // compositor con AcquireNextFrame per un frame interval e codifica appena
  // il desktop presenta. Una griglia a 60 Hz e un monitor a 60 Hz hanno
  // frequenze leggermente diverse, quindi la fase scorreva e ogni tanto un
  // frame veniva perso o duplicato: era il judder che restava anche con
  // l'fps a 60. Ora il frame rate del video è esattamente quello del desktop.
  auto next_allowed = std::chrono::steady_clock::now();
  // Frame consecutivi senza cambi in modalità GDI (VM): si riduce il
  // ritmo di cattura per non bruciare CPU con BitBlt+copia+confronto.
  int gdi_static_frames = 0;
  uint64_t capture_failure_since = 0;
  if (feed_fps_.load() <= 0) feed_fps_ = fps_.load();
  fprintf(stderr, "[PIPE] loop di cattura avviato (gdi=%d, %s, %dx%d -> %dx%d)\n",
          gdi_mode_ ? 1 : 0, EncoderName(CurrentEncoder()), native_w_,
          native_h_, out_w_, out_h_);

  while (running_.load()) {
    if (native_mode_.load()) {
      const NativeState state = EnsureNativeEncoder();
      if (state == NativeState::kUnavailable) {
        FallBackToFfmpeg("encoder GPU non disponibile");
        continue;
      }
      if (state == NativeState::kRetry) {
        const uint64_t now_ms = GetTickCount64();
        if (capture_failure_since == 0) capture_failure_since = now_ms;
        if (now_ms - capture_failure_since >= 1500 && !IsSecureDesktop()) {
          capture_failure_since = 0;
          ReleaseDxgi();
          if (InitGdiCapture(true)) FallBackToFfmpeg("cattura GDI");
        }
        Sleep(5);
        continue;
      }
    } else if (!encoder_alive_.load()) {
      Sleep(5);
      continue;
    }

    // Nuovo frame rate richiesto dall'app: si aggiorna il ritmo di
    // alimentazione. Se è diverso da quello dell'encoder in esecuzione, il
    // thread lettore lo riavvia con il nuovo -r: altrimenti SPS, rate
    // control e GOP restano tarati sul vecchio frame rate.
    const int requested_fps = requested_fps_.exchange(0);
    if (requested_fps > 0) {
      int capped_fps = std::max(5, std::min(requested_fps, 120));
      if (IsSoftwareEncoder()) {
        capped_fps = std::min(capped_fps, SoftwareFpsLimit());
      }
      fps_ = capped_fps;
      if (feed_fps_.load() > fps_.load()) feed_fps_ = fps_.load();
      next_allowed = std::chrono::steady_clock::now();
      if (native_mode_.load()) {
        if (encoder_fps_.load() != capped_fps) {
          CloseNativeEncoder();
          continue;
        }
      } else if (encoder_fps_.load() != capped_fps &&
                 !restart_requested_.load()) {
        restart_requested_ = true;
      }
    }

    // Un nuovo bitrate chiesto dall'app (o dallo slider) arriva da un altro
    // thread: si applica qui, dove i campi dell'encoder sono di casa.
    const int requested_kbps = bitrate_request_kbps_.exchange(0);
    if (requested_kbps > 0 && requested_kbps != requested_bitrate_kbps_) {
      requested_bitrate_kbps_ = requested_kbps;
      active_bitrate_kbps_ = requested_kbps;
      bitrate_kbps_ = requested_kbps;
      stable_seconds_ = 0;
      high_samples_ = 0;
      last_bitrate_change_ms_ = static_cast<int64_t>(GetTickCount64());
      bitrate_state_ = {};
      if (native_mode_.load()) {
        if (native_encoder_) native_encoder_->SetBitrate(requested_kbps);
      } else {
        restart_requested_ = true;
      }
    }

    // Il controllo di congestione va valutato a OGNI slot, non solo quando la
    // coda Ã¨ piena: la parte che alza il bitrate (dopo 8 s di coda bassa)
    // stava dentro il ramo "coda piena" e non veniva mai eseguita, quindi il
    // bitrate poteva solo scendere e la qualitÃ  non tornava piÃ¹.
    ApplyCongestionControl();

    // Controllo di congestione: al massimo ~2 frame in coda (~32 segmenti).
    // La coda Ã¨ riportata da Dart; se il valore Ã¨ vecchio (nessun frame
    // inviato di recente) lo consideriamo vuoto per non bloccarci.
    const bool queue_fresh =
        GetTickCount64() - queue_ts_ms_.load() < 250;
    const int queue_now = queue_fresh ? queue_segments_.load() : 0;
    // Quanto può stare "in volo" senza costruire ritardo: banda × RTT
    // misurato, più 30 ms. Con un tetto fisso (32 segmenti = 38 KB) su una
    // rete con RTT alto la coda a regime supera sempre la soglia e la
    // pipeline salta ogni frame: 0 fps.
    const double bytes_per_s = static_cast<double>(bitrate_kbps_) * 1000.0 / 8.0;
    const int rtt_ms = std::min(400, std::max(5, rtt_ms_.load()));
    const double budget_bytes =
        bytes_per_s * rtt_ms / 1000.0 * 1.5 + bytes_per_s * 0.050;
    int budget_segments = static_cast<int>(
        std::max(12.0, std::min(400.0, budget_bytes / 1200.0)));
    // Tolleranza keyframe: finché l'IDR appena inviato è in coda, il suo peso
    // fa parte del budget. Senza, ogni keyframe 1080p veniva letto come
    // congestione e gli FPS crollavano fino a 10 per poi risalire lentamente.
    if (GetTickCount64() < keyframe_grace_until_ms_.load()) {
      budget_segments += keyframe_segments_.load();
    }
    // (budget_bytes sopra: BDP x 1,5 + 50 ms; i segmenti non confermati non
    // superano la finestra di invio, quindi questa soglia non scatta su un
    // link sano.)
    // Frame rate adattivo: prima di catturare si aggiorna il ritmo di
    // produzione (60 -> 10 fps) in base alla coda reale.
    UpdateAdaptiveFrameRate(queue_now, budget_segments, rtt_ms);
    const int slot_fps = std::max(10, feed_fps_.load());
    const auto frame_interval =
        std::chrono::microseconds(1000000 / std::max(1, slot_fps));
    const UINT acquire_timeout_ms = static_cast<UINT>(
        std::max<int64_t>(1, 1000 / std::max(1, slot_fps)));
    // Se il frame rate è appena cambiato, la vecchia scadenza può essere
    // troppo lontana: si riaggancia al nuovo intervallo.
    if (next_allowed > std::chrono::steady_clock::now() + frame_interval) {
      next_allowed = std::chrono::steady_clock::now();
    }

    if (queue_now > budget_segments + budget_segments / 2) {
      // Coda davvero troppo profonda (l'adattamento non ha ancora reagito):
      // inutile catturare adesso, il frame resterebbe in attesa.
      Sleep(2);
      continue;
    }

    // Tetto massimo di frame al secondo richiesto dall'app.
    if (std::chrono::steady_clock::now() < next_allowed) {
      SleepUntil(next_allowed);
    }

    const auto t_capture0 = std::chrono::steady_clock::now();
    bool has_update = false;
    bool idle = false;
    if (!CaptureFrame(has_update, idle, acquire_timeout_ms)) {
      const uint64_t now_ms = GetTickCount64();
      if (capture_failure_since == 0) capture_failure_since = now_ms;
      if (!gdi_mode_ && now_ms - capture_failure_since >= 1500 &&
          !IsSecureDesktop()) {
        capture_failure_since = now_ms;
        ReleaseDxgi();
        if (InitGdiCapture(true)) {
          fprintf(stderr, "[PIPE] DXGI non disponibile: passo a GDI senza cambiare formato\n");
          if (native_mode_.load()) FallBackToFfmpeg("cattura GDI");
        }
      }
      Sleep(5);
      next_allowed = std::chrono::steady_clock::now();
      continue;
    }
    capture_failure_since = 0;
    const auto t_capture1 = std::chrono::steady_clock::now();
    // Dopo un desktop fermo si riparte subito; altrimenti il prossimo frame
    // può partire un frame interval dopo l'inizio di questa cattura, così la
    // fase resta agganciata al compositor invece di inseguirlo.
    if (idle && !gdi_mode_) {
      gdi_static_frames = 0;
      next_allowed = std::chrono::steady_clock::now();
    } else if (gdi_mode_ && !has_update) {
      // Desktop fermo in VM: si interroga a 20 Hz invece che al frame rate
      // pieno. Al primo pixel cambiato si torna subito al ritmo normale.
      if (gdi_static_frames < 60) ++gdi_static_frames;
      const int poll_fps = gdi_static_frames > 6 ? 20 : slot_fps;
      next_allowed = t_capture0 +
          std::chrono::microseconds(1000000 / std::max(1, poll_fps));
    } else {
      if (gdi_mode_) gdi_static_frames = 0;
      next_allowed = t_capture0 + frame_interval;
    }
    // Se lo schermo ha cambiato risoluzione (es. ingrandito o modalità
    // diversa) l'encoder in esecuzione ha una pipe di un'altra dimensione:
    // va riavviato con le nuove dimensioni prima di scrivere altri frame.
    if (!native_mode_.load() && (pipe_w_ != encoder_pipe_w_.load() ||
                                 pipe_h_ != encoder_pipe_h_.load())) {
      if (!restart_requested_.load()) {
        fprintf(stderr,
                "[PIPE] risoluzione cambiata: %dx%d -> %dx%d, riavvio "
                "encoder\n",
                encoder_pipe_w_.load(), encoder_pipe_h_.load(), pipe_w_,
                pipe_h_);
        restart_requested_ = true;
      }
      Sleep(5);
      continue;
    }
    const int64_t now = NowEpochMicros();
    const bool keepalive = now - last_send > 250000;
    const bool native = native_mode_.load();
    if (!has_update && !keepalive && !(native && force_keyframe_.load())) {
      continue;
    }
    // Appena avviati può non esserci ancora nessuna immagine: accodare qui il
    // suo orario sfasava di un frame quelli di tutta la sessione.
    if (!native && frame_.empty()) {
      Sleep(1);
      continue;
    }

    // Scrittura bloccante: se l'encoder Ã¨ indietro questa attesa fa da
    // backpressure, quindi niente code enormi e latenza stabile.
    // Timestamp della cattura accodato PRIMA della scrittura: il thread
    // lettore lo consuma quando il frame esce dall'encoder, nell'ordine giusto.
    if (!native) {
      std::lock_guard<std::mutex> lock(pts_mutex_);
      if (pts_queue_.size() >= 120) pts_queue_.pop_front();
      pts_queue_.push_back(now);
    }
    capture_ts_us_ = now;
    bool failed = false;
    if (native) {
      if (!native_encoder_ || !native_frame_valid_) continue;
      const bool key = force_keyframe_.exchange(false);
      if (shrink_keyframe_.exchange(false)) {
        keyframe_shrink_ = std::min(keyframe_shrink_ * 3, 81);
        native_encoder_->SetBitrate(
            std::max(300, active_bitrate_kbps_.load() / keyframe_shrink_));
      } else if (keyframe_shrink_ > 1 && !key) {
        native_encoder_->SetBitrate(active_bitrate_kbps_.load());
        keyframe_shrink_ = 1;
      }
      if (!native_encoder_->Encode(native_frame_tex_.Get(), now, key)) {
        // EnsureNativeEncoder riapre o passa a ffmpeg al prossimo giro.
        fprintf(stderr, "[PIPE] encoder GPU: frame rifiutato\n");
        native_encoder_->MarkFailed();
        continue;
      }
    } else {
      // Copia locale dell'handle: il lock serve solo a prenderlo, non resta
      // occupato durante WriteFile (che può bloccarsi se l'encoder è fermo).
      std::shared_ptr<StdinPipe> pipe;
      {
        std::lock_guard<std::mutex> slock(stdin_mutex_);
        pipe = stdin_pipe_;
      }
      HANDLE stdin_h = pipe ? pipe->h : nullptr;
      const uint8_t* data = frame_.data();
      size_t remaining = frame_.size();
      if (!stdin_h) failed = true;
      while (!failed && remaining > 0) {
        const DWORD chunk =
            static_cast<DWORD>(remaining > (1u << 20) ? (1u << 20) : remaining);
        DWORD written = 0;
        if (!WriteFile(stdin_h, data, chunk, &written, nullptr) ||
            written == 0) {
          failed = true;
          break;
        }
        data += written;
        remaining -= written;
      }
    }
    if (failed) {
      encoder_alive_ = false;
      {
        // Il frame non è entrato nell'encoder: il timestamp non va consumato.
        std::lock_guard<std::mutex> lock(pts_mutex_);
        if (!pts_queue_.empty()) pts_queue_.pop_front();
      }
      // Un riavvio per cambio bitrate o per una PLI chiude l'encoder: non è
      // un guasto, e non deve far scattare il fallback.
      if (restarting_.load() || restart_requested_.load()) {
        Sleep(1);
        continue;
      }
      // Encoder morto durante la scrittura: si prova il candidato successivo
      // (NVENC -> QSV -> AMF -> software) o si riavvia il software.
      OnEncoderFailed();
      restart_requested_ = true;
      Sleep(20);
      continue;
    }
    last_input_ms_ = static_cast<int64_t>(GetTickCount64());
    const auto t_write1 = std::chrono::steady_clock::now();
    last_send = now;

    // Statistiche della pipeline (visibili nel log dell'app).
    cap_ms_sum_ +=
        std::chrono::duration<double, std::milli>(t_capture1 - t_capture0)
            .count();
    wr_ms_sum_ +=
        std::chrono::duration<double, std::milli>(t_write1 - t_capture1)
            .count();
    if (stat_start_.time_since_epoch().count() == 0) {
      stat_start_ = t_capture0;
    }
    if (++cap_frames_ >= 120) {
      const double wall_ms =
          std::chrono::duration<double, std::milli>(t_write1 - stat_start_)
              .count();
      fprintf(stderr,
              "[PIPE] fps=%.1f capture=%.1fms write=%.1fms size=%dx%d\n",
              cap_frames_ * 1000.0 / std::max(1.0, wall_ms),
              cap_ms_sum_ / cap_frames_, wr_ms_sum_ / cap_frames_, out_w_,
              out_h_);
      cap_frames_ = 0;
      cap_ms_sum_ = 0;
      wr_ms_sum_ = 0;
      stat_start_ = t_write1;
    }
  }
}

void VideoPipeline::ReaderLoop() {
  std::vector<uint8_t> buffer;
  std::vector<uint8_t> chunk(64 * 1024);
  buffer.reserve(512 * 1024);
  bool header_parsed = false;
  int emitted = 0;

  while (running_.load()) {
    // Cambio di bitrate richiesto dal controllo di congestione: il riavvio
    // dell'encoder avviene qui, perché questo thread è l'unico che legge dal
    // suo stdout.
    if (native_mode_.load()) {
      Sleep(5);
      continue;
    }
    if (restart_requested_.exchange(false)) {
      std::lock_guard<std::recursive_mutex> enc_lock(encoder_mutex_);
      if (!running_.load()) break;
      restarting_ = true;
      // Se anche il software è morto appena partito, si evita un ciclo
      // infinito di riavvii a raffica.
      const int64_t alive_ms =
          static_cast<int64_t>(GetTickCount64()) - encoder_start_ms_.load();
      if (CurrentEncoder() == HwEncoder::kSoftware && alive_ms >= 0 &&
          alive_ms < 500) {
        Sleep(static_cast<DWORD>(500 - alive_ms));
      }
      StopEncoder();
      buffer.clear();
      header_parsed = false;
      parameter_sets_.clear();
      {
        std::lock_guard<std::mutex> lock(pts_mutex_);
        pts_queue_.clear();
      }
      std::string ignored;
      if (StartEncoder(&ignored)) {
        encoder_alive_ = true;
      }
      restarting_ = false;
      continue;
    }

    if (!stdout_r_) {
      if (!encoder_alive_.load()) {
        Sleep(5);
        continue;
      }
      Sleep(1);
      continue;
    }

    // Encoder avviato ma senza nessun output (driver bloccato, GPU occupata):
    // dopo 4 secondi si passa al candidato successivo o si riavvia.
    if (encoder_alive_.load() && !encoder_output_seen_.load()) {
      const int64_t started = encoder_start_ms_.load();
      if (started != 0 &&
          static_cast<int64_t>(GetTickCount64()) - started > 4000) {
        fprintf(stderr, "[PIPE] encoder senza output da 4s: riavvio\n");
        encoder_alive_ = false;
        OnEncoderFailed();
        restart_requested_ = true;
        Sleep(5);
        continue;
      }
    }
    // Encoder che ha già prodotto frame ma si è bloccato (NVENC/AMF/QSV che
    // smette di emettere mentre ffmpeg resta vivo): la cattura continua a
    // scrivergli frame ma da 4 s non esce nulla. Si passa al candidato
    // successivo (o si riavvia il software).
    if (encoder_alive_.load() && encoder_output_seen_.load()) {
      const int64_t now_ms = static_cast<int64_t>(GetTickCount64());
      const int64_t last_in = last_input_ms_.load();
      const int64_t last_out = last_output_ms_.load();
      if (last_in > last_out && now_ms - last_in > 1500 &&
          now_ms - last_out > 4000) {
        fprintf(stderr,
                "[PIPE] encoder bloccato (nessun output da %lld ms): riavvio\n",
                static_cast<long long>(now_ms - last_out));
        encoder_alive_ = false;
        OnEncoderFailed();
        restart_requested_ = true;
        Sleep(5);
        continue;
      }
    }
    // PeekNamedPipe invece di una ReadFile bloccante: così possiamo accorgerci
    // di una richiesta di riavvio anche quando l'encoder non ha ancora
    // prodotto output (schermo fermo).
    DWORD available = 0;
    if (!PeekNamedPipe(stdout_r_, nullptr, 0, nullptr, &available, nullptr)) {
      // Pipe chiuso (encoder terminato): aspetta un riavvio o l'arresto.
      if (!running_.load()) break;
      encoder_alive_ = false;
      // Se ffmpeg esce subito (encoder hardware non disponibile o guasto) il
      // thread di cattura non arriva mai a WriteFile: senza questo controllo
      // il video resterebbe a 0 fps. Si passa al candidato successivo
      // (NVENC -> QSV -> AMF -> software).
      if (!restarting_.load() && !restart_requested_.load()) {
        OnEncoderFailed();
        restart_requested_ = true;
      }
      Sleep(5);
      continue;
    }
    if (available == 0) {
      Sleep(1);
      continue;
    }
    last_output_ms_ = static_cast<int64_t>(GetTickCount64());

    DWORD read = 0;
    const DWORD want = available < chunk.size() ? available
                                                : static_cast<DWORD>(chunk.size());
    if (!ReadFile(stdout_r_, chunk.data(), want, &read, nullptr) || read == 0) {
      if (!running_.load()) break;
      Sleep(1);
      continue;
    }
    encoder_output_seen_ = true;
    last_output_ms_ = static_cast<int64_t>(GetTickCount64());

    if (annexb_mode_) {
      if (!avi_.Feed(chunk.data(), read, [&](std::vector<uint8_t>&& au) {
            EmitAnnexB(std::move(au), emitted);
          })) {
        fprintf(stderr, "[PIPE] uscita di ffmpeg non valida: riavvio\n");
        restart_requested_ = true;
      }
      continue;
    }

    buffer.insert(buffer.end(), chunk.data(), chunk.data() + read);

    if (!header_parsed) {
      if (buffer.size() < static_cast<size_t>(kIvfHeaderSize)) continue;
      buffer.erase(buffer.begin(), buffer.begin() + kIvfHeaderSize);
      header_parsed = true;
    }

    size_t offset = 0;
    while (buffer.size() - offset >=
           static_cast<size_t>(kIvfFrameHeader)) {
      uint32_t frame_size = 0;
      std::memcpy(&frame_size, buffer.data() + offset, sizeof(frame_size));
      if (frame_size == 0 || frame_size > 4u * 1024u * 1024u) {
        buffer.clear();
        offset = 0;
        break;
      }
      if (frame_size > kMaxFrameBytes) {
        const int lower = std::max(600, active_bitrate_kbps_.load() * 7 / 10);
        fprintf(stderr, "[PIPE] frame da %u byte troppo grande: %d kbps\n",
                frame_size, lower);
        active_bitrate_kbps_ = lower;
        bitrate_kbps_ = lower;
        last_bitrate_change_ms_ = GetTickCount64();
        buffer.clear();
        offset = 0;
        restart_requested_ = true;
        break;
      }
      if (buffer.size() - offset - kIvfFrameHeader < frame_size) break;

      std::vector<uint8_t> payload(
          buffer.begin() + static_cast<long>(offset + kIvfFrameHeader),
          buffer.begin() +
              static_cast<long>(offset + kIvfFrameHeader + frame_size));
      offset += kIvfFrameHeader + frame_size;

      const bool key =
          DetectKeyframe(payload.data(), payload.size(), codec_, emitted == 0);
      emitted++;
      if (sink_) {
        sink_(std::move(payload), key, out_w_, out_h_, NextPtsUs());
      }
    }
    if (offset > 0) {
      buffer.erase(buffer.begin(), buffer.begin() + static_cast<long>(offset));
    }
  }
  encoder_alive_ = false;
  if (stdout_r_) {
    CloseHandle(stdout_r_);
    stdout_r_ = nullptr;
  }
}

namespace {

constexpr int kNalH264Idr = 5;
constexpr int kNalH264Sps = 7;
constexpr int kNalH264Pps = 8;

constexpr int kNalH265Vps = 32;
constexpr int kNalH265Sps = 33;
constexpr int kNalH265Pps = 34;

bool IsH265Keyframe(int type) {
  // BLA_W_LP..CRA_NUT (16..21): tutti iniziano un access unit decodibile.
  return type >= 16 && type <= 21;
}

}  // namespace

// Un access unit completo: riconosce i keyframe e fa in modo che ognuno porti
// con sé SPS/PPS (e VPS), perché il decoder deve poter ripartire da lì.
void VideoPipeline::EmitAnnexB(std::vector<uint8_t>&& au, int& emitted) {
  const bool hevc = codec_ == kCodecH265;
  bool key = false;
  bool has_sps = false;
  std::vector<uint8_t> ps;
  size_t ps_begin = 0;
  bool in_ps = false;
  for (size_t i = 0; i + 3 < au.size(); ++i) {
    if (au[i] != 0 || au[i + 1] != 0 || au[i + 2] != 1) continue;
    const size_t begin = i > 0 && au[i - 1] == 0 ? i - 1 : i;
    const int type = hevc ? (au[i + 3] >> 1) & 0x3F : au[i + 3] & 0x1F;
    if (in_ps) {
      ps.insert(ps.end(), au.begin() + static_cast<ptrdiff_t>(ps_begin),
                au.begin() + static_cast<ptrdiff_t>(begin));
      in_ps = false;
    }
    const bool sps = hevc ? type == kNalH265Sps : type == kNalH264Sps;
    if (sps || (hevc ? type == kNalH265Vps || type == kNalH265Pps
                     : type == kNalH264Pps)) {
      if (sps) has_sps = true;
      ps_begin = begin;
      in_ps = true;
    }
    // Dopo la prima slice non ci sono altri parametri da cercare.
    if (hevc ? type < 32 : (type >= 1 && type <= 5)) {
      key = hevc ? IsH265Keyframe(type) : type == kNalH264Idr;
      break;
    }
    i += 3;
  }
  if (!ps.empty()) parameter_sets_ = ps;
  if (key && !has_sps && !parameter_sets_.empty()) {
    au.insert(au.begin(), parameter_sets_.begin(), parameter_sets_.end());
  }
  if (key && !hevc) h264::PatchAccessUnit(au);
  EmitFrame(std::move(au), key, emitted);
}

void VideoPipeline::EmitFrame(std::vector<uint8_t>&& payload, bool keyframe,
                              int& emitted) {
  if (payload.empty()) return;
  emitted++;
  if (emitted == 1 || (keyframe && emitted <= 3)) {
    fprintf(stderr, "[PIPE] frame %d dal encoder: %zu byte, key=%d, %dx%d\n",
            emitted, payload.size(), keyframe ? 1 : 0, out_w_, out_h_);
  }
  if (sink_) {
    sink_(std::move(payload), keyframe, out_w_, out_h_, NextPtsUs());
  }
}

int64_t VideoPipeline::NextPtsUs() {
  {
    std::lock_guard<std::mutex> lock(pts_mutex_);
    if (!pts_queue_.empty()) {
      const int64_t ts = pts_queue_.front();
      pts_queue_.pop_front();
      return ts;
    }
  }
  const int64_t ts = capture_ts_us_.load();
  return ts > 0 ? ts : NowEpochMicros();
}

