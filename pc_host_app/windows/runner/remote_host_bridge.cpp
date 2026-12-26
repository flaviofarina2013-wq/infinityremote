#include "remote_host_bridge.h"

#include <algorithm>
#include <cstring>
#include <vector>

#include "monitors.h"

namespace {

constexpr int kMaxStreamWidth = 1920;
constexpr int kMaxStreamHeight = 1080;

// Dimensione di uscita del flusso: stesso desktop, ridotto per rientrare in
// 1920x1080 (fallback GDI, usato solo se la pipeline nativa non parte).
void FitStreamSize(int src_w, int src_h, int& dst_w, int& dst_h) {
  if (src_w <= 0 || src_h <= 0) {
    dst_w = 0;
    dst_h = 0;
    return;
  }
  double scale = 1.0;
  if (src_w > kMaxStreamWidth || src_h > kMaxStreamHeight) {
    const double sx = static_cast<double>(kMaxStreamWidth) / src_w;
    const double sy = static_cast<double>(kMaxStreamHeight) / src_h;
    scale = std::min(sx, sy);
  }
  dst_w = static_cast<int>(src_w * scale) & ~1;
  dst_h = static_cast<int>(src_h * scale) & ~1;
  if (dst_w < 320) dst_w = 320;
  if (dst_h < 180) dst_h = 180;
}

// Ridimensionamento nearest-neighbor BGRA: veloce e sufficiente per il flusso.
void ScaleBgraNearest(const uint8_t* src, int src_w, int src_h, int src_pitch,
                      int dst_w, int dst_h, std::vector<uint8_t>& out) {
  out.resize(static_cast<size_t>(dst_w) * static_cast<size_t>(dst_h) * 4);
  std::vector<int> xoff(static_cast<size_t>(dst_w));
  for (int x = 0; x < dst_w; ++x) {
    xoff[static_cast<size_t>(x)] =
        static_cast<int>((static_cast<int64_t>(x) * src_w) / dst_w);
  }
  for (int y = 0; y < dst_h; ++y) {
    const int sy = static_cast<int>((static_cast<int64_t>(y) * src_h) / dst_h);
    const uint32_t* srow =
        reinterpret_cast<const uint32_t*>(src + static_cast<size_t>(sy) * src_pitch);
    uint32_t* drow = reinterpret_cast<uint32_t*>(
        out.data() + static_cast<size_t>(y) * dst_w * 4);
    for (int x = 0; x < dst_w; ++x) {
      drow[x] = srow[xoff[static_cast<size_t>(x)]];
    }
  }
}

}  // namespace

RemoteHostBridge::RemoteHostBridge(flutter::BinaryMessenger* messenger) {
  // Rende il processo DPI-aware per cattura schermo e coordinate mouse 1:1
  SetProcessDPIAware();

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.remotecontrol/host_bridge",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        this->HandleMethodCall(call, std::move(result));
      });

  input_thread_ = std::thread(&RemoteHostBridge::InputLoop, this);
}

RemoteHostBridge::~RemoteHostBridge() {
  {
    std::lock_guard<std::mutex> lock(input_queue_mutex_);
    input_stop_ = true;
  }
  input_cv_.notify_all();
  if (input_thread_.joinable()) input_thread_.join();
  ReleaseAllInput();
  std::lock_guard<std::mutex> lock(capture_mutex_);
  ReleaseDxgi();
}

void RemoteHostBridge::ReleaseDxgi() {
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
  dxgi_width_ = 0;
  dxgi_height_ = 0;
  out_width_ = 0;
  out_height_ = 0;
}

bool RemoteHostBridge::InitDxgi() {
  if (dxgi_dupl_ && d3d_device_ && d3d_context_) {
    return true;
  }
  ReleaseDxgi();

  D3D_FEATURE_LEVEL feature_level;
  HRESULT hr = D3D11CreateDevice(
      nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
      D3D11_SDK_VERSION, &d3d_device_, &feature_level, &d3d_context_);
  if (FAILED(hr) || !d3d_device_) {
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

  IDXGIAdapter* dxgi_adapter = nullptr;
  hr = dxgi_device->GetParent(__uuidof(IDXGIAdapter),
                              reinterpret_cast<void**>(&dxgi_adapter));
  dxgi_device->Release();
  if (FAILED(hr) || !dxgi_adapter) {
    ReleaseDxgi();
    return false;
  }

  IDXGIOutput* dxgi_output = nullptr;
  hr = dxgi_adapter->EnumOutputs(0, &dxgi_output);
  dxgi_adapter->Release();
  if (FAILED(hr) || !dxgi_output) {
    ReleaseDxgi();
    return false;
  }

  IDXGIOutput1* dxgi_output1 = nullptr;
  hr = dxgi_output->QueryInterface(__uuidof(IDXGIOutput1),
                                   reinterpret_cast<void**>(&dxgi_output1));
  dxgi_output->Release();
  if (FAILED(hr) || !dxgi_output1) {
    ReleaseDxgi();
    return false;
  }

  hr = dxgi_output1->DuplicateOutput(d3d_device_, &dxgi_dupl_);
  dxgi_output1->Release();
  if (FAILED(hr) || !dxgi_dupl_) {
    ReleaseDxgi();
    return false;
  }

  DXGI_OUTDUPL_DESC dupl_desc{};
  dxgi_dupl_->GetDesc(&dupl_desc);
  dxgi_width_ = static_cast<int>(dupl_desc.ModeDesc.Width);
  dxgi_height_ = static_cast<int>(dupl_desc.ModeDesc.Height);

  D3D11_TEXTURE2D_DESC tex_desc{};
  tex_desc.Width = dupl_desc.ModeDesc.Width;
  tex_desc.Height = dupl_desc.ModeDesc.Height;
  tex_desc.MipLevels = 1;
  tex_desc.ArraySize = 1;
  tex_desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  tex_desc.SampleDesc.Count = 1;
  tex_desc.Usage = D3D11_USAGE_STAGING;
  tex_desc.BindFlags = 0;
  tex_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  tex_desc.MiscFlags = 0;

  hr = d3d_device_->CreateTexture2D(&tex_desc, nullptr, &staging_tex_);
  if (FAILED(hr) || !staging_tex_) {
    ReleaseDxgi();
    return false;
  }

  return true;
}

bool RemoteHostBridge::CaptureDxgiFrame(std::vector<uint8_t>& out_bgra,
                                        int& width, int& height) {
  if (!InitDxgi()) {
    return false;
  }

  IDXGIResource* desktop_resource = nullptr;
  DXGI_OUTDUPL_FRAME_INFO frame_info{};
  HRESULT hr = dxgi_dupl_->AcquireNextFrame(4, &frame_info, &desktop_resource);

  if (hr == DXGI_ERROR_WAIT_TIMEOUT) {
    // Nessun pixel cambiato: riutilizza l'ultimo frame valido in cache
    if (!out_bgra.empty() && out_width_ > 0 && out_height_ > 0) {
      width = out_width_;
      height = out_height_;
      return true;
    }
    return false;
  }

  if (FAILED(hr)) {
    ReleaseDxgi();
    return false;
  }

  ID3D11Texture2D* desktop_tex = nullptr;
  hr = desktop_resource->QueryInterface(__uuidof(ID3D11Texture2D),
                                        reinterpret_cast<void**>(&desktop_tex));
  desktop_resource->Release();
  if (FAILED(hr) || !desktop_tex) {
    dxgi_dupl_->ReleaseFrame();
    return false;
  }

  d3d_context_->CopyResource(staging_tex_, desktop_tex);
  desktop_tex->Release();
  dxgi_dupl_->ReleaseFrame();

  D3D11_MAPPED_SUBRESOURCE mapped{};
  hr = d3d_context_->Map(staging_tex_, 0, D3D11_MAP_READ, 0, &mapped);
  if (FAILED(hr)) {
    return false;
  }

  const int native_w = dxgi_width_;
  const int native_h = dxgi_height_;
  int dst_w = 0;
  int dst_h = 0;
  FitStreamSize(native_w, native_h, dst_w, dst_h);

  const uint8_t* src = static_cast<const uint8_t*>(mapped.pData);
  const int pitch = static_cast<int>(mapped.RowPitch);
  if (dst_w > 0 && dst_h > 0 && (dst_w != native_w || dst_h != native_h)) {
    ScaleBgraNearest(src, native_w, native_h, pitch, dst_w, dst_h, out_bgra);
    out_width_ = dst_w;
    out_height_ = dst_h;
  } else {
    const size_t row_bytes = static_cast<size_t>(native_w) * 4;
    out_bgra.resize(row_bytes * static_cast<size_t>(native_h));
    uint8_t* dst = out_bgra.data();
    for (int y = 0; y < native_h; ++y) {
      std::memcpy(dst + static_cast<size_t>(y) * row_bytes,
                  src + static_cast<size_t>(y) * pitch, row_bytes);
    }
    out_width_ = native_w;
    out_height_ = native_h;
  }

  d3d_context_->Unmap(staging_tex_, 0);

  width = out_width_;
  height = out_height_;
  return !out_bgra.empty();
}

bool RemoteHostBridge::CaptureGdiFrame(std::vector<uint8_t>& out_bgra,
                                       int& width, int& height) {
  int sx = GetSystemMetrics(SM_XVIRTUALSCREEN);
  int sy = GetSystemMetrics(SM_YVIRTUALSCREEN);
  width = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  height = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  if (width <= 0 || height <= 0) {
    width = GetSystemMetrics(SM_CXSCREEN);
    height = GetSystemMetrics(SM_CYSCREEN);
    sx = 0;
    sy = 0;
  }
  if (width <= 0 || height <= 0) {
    return false;
  }

  HDC screen_dc = GetDC(nullptr);
  if (!screen_dc) return false;
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  if (!mem_dc) {
    ReleaseDC(nullptr, screen_dc);
    return false;
  }

  HBITMAP bmp = CreateCompatibleBitmap(screen_dc, width, height);
  if (!bmp) {
    DeleteDC(mem_dc);
    ReleaseDC(nullptr, screen_dc);
    return false;
  }

  HGDIOBJ old_obj = SelectObject(mem_dc, bmp);
  BitBlt(mem_dc, 0, 0, width, height, screen_dc, sx, sy,
         SRCCOPY | CAPTUREBLT);

  BITMAPINFOHEADER bi{};
  bi.biSize = sizeof(BITMAPINFOHEADER);
  bi.biWidth = width;
  bi.biHeight = -height;  // top-down BGRA
  bi.biPlanes = 1;
  bi.biBitCount = 32;
  bi.biCompression = BI_RGB;

  out_bgra.resize(static_cast<size_t>(width) * static_cast<size_t>(height) * 4);
  GetDIBits(mem_dc, bmp, 0, static_cast<UINT>(height), out_bgra.data(),
            reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS);

  SelectObject(mem_dc, old_obj);
  DeleteObject(bmp);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
  return true;
}

void RemoteHostBridge::InputLoop() {
  for (;;) {
    InputJob job;
    {
      std::unique_lock<std::mutex> lock(input_queue_mutex_);
      input_cv_.wait(lock, [this] {
        return input_stop_ || !input_queue_.empty();
      });
      if (input_stop_ && input_queue_.empty()) return;
      job = std::move(input_queue_.front());
      input_queue_.pop_front();
    }
    if (job.kind == -1) {
      ReleaseAllInput();
      continue;
    }
    std::lock_guard<std::mutex> lock(input_state_mutex_);
    InjectInput(job.kind, job.x_norm, job.y_norm, job.code, job.modifiers,
                job.text);
  }
}

void RemoteHostBridge::SendKeyEvent(WORD vk, bool key_up) {
  if (vk == 0) return;
  INPUT in{};
  in.type = INPUT_KEYBOARD;
  in.ki.wVk = vk;
  in.ki.wScan = static_cast<WORD>(MapVirtualKeyW(vk, MAPVK_VK_TO_VSC));
  in.ki.dwFlags = key_up ? KEYEVENTF_KEYUP : 0;
  if (vk == VK_INSERT || vk == VK_DELETE || vk == VK_HOME || vk == VK_END ||
      vk == VK_PRIOR || vk == VK_NEXT || vk == VK_LEFT || vk == VK_RIGHT ||
      vk == VK_UP || vk == VK_DOWN || vk == VK_RCONTROL || vk == VK_RMENU ||
      vk == VK_LWIN || vk == VK_RWIN || vk == VK_DIVIDE) {
    in.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
  }
  SendInput(1, &in, sizeof(INPUT));
}

void RemoteHostBridge::ReleaseAllInput() {
  std::lock_guard<std::mutex> lock(input_state_mutex_);
  for (WORD vk : keys_down_) {
    SendKeyEvent(vk, true);
  }
  keys_down_.clear();
  INPUT ups[5]{};
  UINT count = 0;
  auto add_mouse_up = [&](DWORD flag, DWORD data) {
    INPUT in{};
    in.type = INPUT_MOUSE;
    in.mi.dwFlags = flag;
    in.mi.mouseData = data;
    ups[count++] = in;
  };
  if (mouse_buttons_down_ & 1) add_mouse_up(MOUSEEVENTF_LEFTUP, 0);
  if (mouse_buttons_down_ & 2) add_mouse_up(MOUSEEVENTF_RIGHTUP, 0);
  if (mouse_buttons_down_ & 4) add_mouse_up(MOUSEEVENTF_MIDDLEUP, 0);
  if (mouse_buttons_down_ & 8) add_mouse_up(MOUSEEVENTF_XUP, XBUTTON1);
  if (mouse_buttons_down_ & 16) add_mouse_up(MOUSEEVENTF_XUP, XBUTTON2);
  if (count > 0) SendInput(count, ups, sizeof(INPUT));
  mouse_buttons_down_ = 0;
}

void RemoteHostBridge::MapPointer(int x_norm, int y_norm, LONG* x, LONG* y) {
  const ULONGLONG now = GetTickCount64();
  if (input_area_ms_ == 0 || now - input_area_ms_ > 500) {
    input_area_ms_ = now;
    MonitorEntry monitor;
    if (FindMonitor(input_monitor_, &monitor)) input_area_ = monitor.rect;
    input_desk_.left = GetSystemMetrics(SM_XVIRTUALSCREEN);
    input_desk_.top = GetSystemMetrics(SM_YVIRTUALSCREEN);
    input_desk_.right = input_desk_.left + GetSystemMetrics(SM_CXVIRTUALSCREEN);
    input_desk_.bottom =
        input_desk_.top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
  }
  MapToVirtualDesk(input_area_, input_desk_, x_norm, y_norm, x, y);
}

void RemoteHostBridge::InjectInput(int kind, int x_norm, int y_norm, int code,
                                   int modifiers, const std::string& text) {
  (void)modifiers;
  LONG clamped_x = 0;
  LONG clamped_y = 0;
  if (kind >= 1 && kind <= 3) {
    MapPointer(std::max(0, std::min(65535, x_norm)),
               std::max(0, std::min(65535, y_norm)), &clamped_x, &clamped_y);
  }

  switch (kind) {
    case 1: {  // MouseMoveNorm
      INPUT in{};
      in.type = INPUT_MOUSE;
      in.mi.dx = clamped_x;
      in.mi.dy = clamped_y;
      in.mi.dwFlags =
          MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
      SendInput(1, &in, sizeof(INPUT));
      break;
    }
    case 2:    // MouseDown (code: 1=Left, 2=Right, 3=Middle, 4=X1, 5=X2)
    case 3: {  // MouseUp
      const bool down = (kind == 2);
      INPUT inputs[2]{};
      inputs[0].type = INPUT_MOUSE;
      inputs[0].mi.dx = clamped_x;
      inputs[0].mi.dy = clamped_y;
      inputs[0].mi.dwFlags =
          MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;

      inputs[1].type = INPUT_MOUSE;
      inputs[1].mi.dx = clamped_x;
      inputs[1].mi.dy = clamped_y;
      inputs[1].mi.dwFlags = MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
      switch (code) {
        case 2:
          inputs[1].mi.dwFlags |=
              down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP;
          break;
        case 3:
          inputs[1].mi.dwFlags |=
              down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP;
          break;
        case 4:
          inputs[1].mi.dwFlags |=
              down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP;
          inputs[1].mi.mouseData = XBUTTON1;
          break;
        case 5:
          inputs[1].mi.dwFlags |=
              down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP;
          inputs[1].mi.mouseData = XBUTTON2;
          break;
        default:
          inputs[1].mi.dwFlags |=
              down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
          break;
      }
      SendInput(2, inputs, sizeof(INPUT));
      unsigned bit = 0;
      switch (code) {
        case 2: bit = 2; break;
        case 3: bit = 4; break;
        case 4: bit = 8; break;
        case 5: bit = 16; break;
        default: bit = 1; break;
      }
      if (down) {
        mouse_buttons_down_ |= bit;
      } else {
        mouse_buttons_down_ &= ~bit;
      }
      break;
    }
    case 4: {  // MouseWheel (code = delta vertical, x_norm = delta horizontal se != 32768)
      INPUT in{};
      in.type = INPUT_MOUSE;
      in.mi.dwFlags = MOUSEEVENTF_WHEEL;
      in.mi.mouseData = static_cast<DWORD>(code);
      SendInput(1, &in, sizeof(INPUT));
      break;
    }
    case 5:    // KeyDown (code = Windows Virtual-Key VK_*)
    case 6: {  // KeyUp
      const bool key_up = (kind == 6);
      const WORD vk = static_cast<WORD>(code & 0xFFFF);
      if (!key_up &&
          std::find(keys_down_.begin(), keys_down_.end(), vk) ==
              keys_down_.end()) {
        keys_down_.push_back(vk);
      } else if (key_up) {
        keys_down_.erase(
            std::remove(keys_down_.begin(), keys_down_.end(), vk),
            keys_down_.end());
      }
      SendKeyEvent(vk, key_up);
      break;
    }
    case 7: {  // TextUtf8
      if (text.empty()) break;
      int wlen = MultiByteToWideChar(CP_UTF8, 0, text.c_str(),
                                     static_cast<int>(text.size()), nullptr, 0);
      if (wlen <= 0) break;
      std::wstring wstr(static_cast<size_t>(wlen), L'\0');
      MultiByteToWideChar(CP_UTF8, 0, text.c_str(),
                          static_cast<int>(text.size()), &wstr[0], wlen);
      std::vector<INPUT> seq;
      seq.reserve(wstr.size() * 2);
      for (wchar_t ch : wstr) {
        INPUT down{};
        down.type = INPUT_KEYBOARD;
        down.ki.wScan = static_cast<WORD>(ch);
        down.ki.dwFlags = KEYEVENTF_UNICODE;
        seq.push_back(down);

        INPUT up = down;
        up.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
        seq.push_back(up);
      }
      if (!seq.empty()) {
        SendInput(static_cast<UINT>(seq.size()), seq.data(), sizeof(INPUT));
      }
      break;
    }
    default:
      break;
  }
}

std::string RemoteHostBridge::GetClipboardUtf8() {
  if (!OpenClipboard(nullptr)) return {};
  std::string out;
  HANDLE h = GetClipboardData(CF_UNICODETEXT);
  if (h) {
    const wchar_t* wstr = static_cast<const wchar_t*>(GlobalLock(h));
    if (wstr) {
      int len = WideCharToMultiByte(CP_UTF8, 0, wstr, -1, nullptr, 0, nullptr,
                                    nullptr);
      if (len > 1) {
        out.resize(static_cast<size_t>(len - 1));
        WideCharToMultiByte(CP_UTF8, 0, wstr, -1, &out[0], len, nullptr,
                            nullptr);
      }
      GlobalUnlock(h);
    }
  }
  CloseClipboard();
  return out;
}

void RemoteHostBridge::SetClipboardUtf8(const std::string& text) {
  int wlen = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (wlen <= 0) return;
  HGLOBAL hmem = GlobalAlloc(GMEM_MOVEABLE, static_cast<size_t>(wlen) * sizeof(wchar_t));
  if (!hmem) return;
  wchar_t* dst = static_cast<wchar_t*>(GlobalLock(hmem));
  if (!dst) {
    GlobalFree(hmem);
    return;
  }
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, dst, wlen);
  GlobalUnlock(hmem);

  if (!OpenClipboard(nullptr)) {
    GlobalFree(hmem);
    return;
  }
  EmptyClipboard();
  if (!SetClipboardData(CF_UNICODETEXT, hmem)) {
    GlobalFree(hmem);
  }
  CloseClipboard();
}

void RemoteHostBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();

  if (method == "captureFrame") {
    std::lock_guard<std::mutex> lock(capture_mutex_);
    int width = 0;
    int height = 0;
    const char* backend = "DXGI";
    bool ok = CaptureDxgiFrame(frame_buffer_, width, height);
    if (!ok) {
      backend = "GDI";
      ok = CaptureGdiFrame(frame_buffer_, width, height);
    }
    if (!ok || frame_buffer_.empty()) {
      result->Error("CAPTURE_FAILED", "Impossibile catturare lo schermo Windows");
      return;
    }
    flutter::EncodableMap map;
    map[flutter::EncodableValue("width")] = flutter::EncodableValue(width);
    map[flutter::EncodableValue("height")] = flutter::EncodableValue(height);
    map[flutter::EncodableValue("backend")] =
        flutter::EncodableValue(std::string(backend));
    map[flutter::EncodableValue("bytes")] = flutter::EncodableValue(frame_buffer_);
    result->Success(flutter::EncodableValue(std::move(map)));
    return;
  }

  if (method == "injectInput") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) {
      result->Error("BAD_ARGS", "Mappa argomenti mancante");
      return;
    }
    auto get_int = [&](const char* key, int def_val) -> int {
      auto it = args->find(flutter::EncodableValue(key));
      if (it == args->end()) return def_val;
      if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
      if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
        return static_cast<int>(*v64);
      }
      return def_val;
    };
    std::string text;
    auto it_txt = args->find(flutter::EncodableValue("text"));
    if (it_txt != args->end()) {
      if (const auto* s = std::get_if<std::string>(&it_txt->second)) {
        text = *s;
      }
    }
    InputJob job;
    job.kind = get_int("kind", 0);
    job.x_norm = get_int("x", 0);
    job.y_norm = get_int("y", 0);
    job.code = get_int("code", 0);
    job.modifiers = get_int("modifiers", 0);
    job.text = std::move(text);
    {
      std::lock_guard<std::mutex> lock(input_queue_mutex_);
      if (input_queue_.size() >= 512) input_queue_.pop_front();
      input_queue_.push_back(std::move(job));
    }
    input_cv_.notify_one();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setMonitor") {
    std::wstring name;
    if (const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments())) {
      const auto it = args->find(flutter::EncodableValue("name"));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          name.assign(s->begin(), s->end());  // solo ASCII: \\.\DISPLAYn
        }
      }
    }
    std::lock_guard<std::mutex> lock(input_state_mutex_);
    input_monitor_ = name;
    input_area_ms_ = 0;
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "releaseInput") {
    InputJob job;
    job.kind = -1;
    {
      std::lock_guard<std::mutex> lock(input_queue_mutex_);
      input_queue_.clear();
      input_queue_.push_back(std::move(job));
    }
    input_cv_.notify_one();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "getClipboard") {
    result->Success(flutter::EncodableValue(GetClipboardUtf8()));
    return;
  }

  if (method == "setClipboard") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args) {
      auto it = args->find(flutter::EncodableValue("text"));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          SetClipboardUtf8(*s);
        }
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "getScreenInfo") {
    int w = GetSystemMetrics(SM_CXVIRTUALSCREEN);
    int h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (w <= 0 || h <= 0) {
      w = GetSystemMetrics(SM_CXSCREEN);
      h = GetSystemMetrics(SM_CYSCREEN);
    }
    flutter::EncodableMap map;
    map[flutter::EncodableValue("width")] = flutter::EncodableValue(w);
    map[flutter::EncodableValue("height")] = flutter::EncodableValue(h);
    result->Success(flutter::EncodableValue(std::move(map)));
    return;
  }

  result->NotImplemented();
}
