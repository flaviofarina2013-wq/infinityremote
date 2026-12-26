#include "controller_bridge.h"

#include "system_tools.h"
#include "video_decoder_args.h"

#include <d3d11.h>
#include <dxgi.h>
#include <windowsx.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cwchar>

namespace {

const wchar_t kOverlayClass[] = L"InfinityRemoteControllerOverlay";

std::wstring Utf8ToWstring(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                      static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                      out.data(), len);
  return out;
}

int GetIntArg(const flutter::EncodableMap& args, const char* key, int def) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return def;
  if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<int>(*v64);
  }
  return def;
}

int64_t GetInt64Arg(const flutter::EncodableMap& args, const char* key,
                    int64_t def) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return def;
  if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) return *v64;
  return def;
}

std::string GetStringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  return {};
}

const std::vector<uint8_t>* GetBytesArg(const flutter::EncodableMap& args,
                                        const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return nullptr;
  return std::get_if<std::vector<uint8_t>>(&it->second);
}

double GetDoubleArg(const flutter::EncodableMap& args, const char* key,
                    double def) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return def;
  if (const auto* v = std::get_if<double>(&it->second)) return *v;
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) return *v32;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*v64);
  }
  return def;
}

// ---------------------------------------------------------------------------
// Disegno della barra in alto (GDI): stessa forma della barra dell'app
// telefono, ispirata alla toolbar delle sessioni remote di RustDesk.
// ---------------------------------------------------------------------------

struct BarFonts {
  HFONT chip = nullptr;
  HFONT stats = nullptr;
  HFONT icons = nullptr;
  HFONT btn = nullptr;
};

HFONT MakeUiFont(int height, int weight, const wchar_t* face) {
  return CreateFontW(height, 0, 0, 0, weight, FALSE, FALSE, FALSE,
                     DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                     CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, face);
}

BarFonts CreateBarFonts() {
  BarFonts f;
  f.chip = MakeUiFont(-13, FW_SEMIBOLD, L"Segoe UI");
  f.stats = MakeUiFont(-12, FW_NORMAL, L"Consolas");
  f.icons = MakeUiFont(-16, FW_NORMAL, L"Segoe MDL2 Assets");
  f.btn = MakeUiFont(-12, FW_SEMIBOLD, L"Segoe UI");
  return f;
}

void DeleteBarFonts(BarFonts& f) {
  if (f.chip) DeleteObject(f.chip);
  if (f.stats) DeleteObject(f.stats);
  if (f.icons) DeleteObject(f.icons);
  if (f.btn) DeleteObject(f.btn);
  f = BarFonts{};
}

COLORREF HudLevelColor(int level) {
  switch (level) {
    case 1:
      return RGB(74, 222, 128);  // ok / verde
    case 2:
      return RGB(250, 204, 21);  // attesa / giallo
    case 3:
      return RGB(248, 113, 113);  // errore / rosso
    default:
      return RGB(96, 165, 250);  // info / blu
  }
}

void FillRoundedRect(HDC hdc, const RECT& r, int radius, COLORREF fill,
                     COLORREF border) {
  HBRUSH br = CreateSolidBrush(fill);
  HPEN pen = CreatePen(PS_SOLID, 1, border);
  HGDIOBJ ob = SelectObject(hdc, br);
  HGDIOBJ op = SelectObject(hdc, pen);
  RoundRect(hdc, r.left, r.top, r.right, r.bottom, radius * 2, radius * 2);
  SelectObject(hdc, op);
  SelectObject(hdc, ob);
  DeleteObject(pen);
  DeleteObject(br);
}

void CloseProcessHandles(PROCESS_INFORMATION* proc) {
  if (proc->hProcess) {
    CloseHandle(proc->hProcess);
    proc->hProcess = nullptr;
  }
  if (proc->hThread) {
    CloseHandle(proc->hThread);
    proc->hThread = nullptr;
  }
  proc->dwProcessId = 0;
  proc->dwThreadId = 0;
}

bool SpawnFfmpeg(const std::string& ffmpeg_path, const std::wstring& args,
                 HANDLE* stdin_w, HANDLE* stdout_r, DWORD stdin_buffer,
                 DWORD stdout_buffer, PROCESS_INFORMATION* proc,
                 std::string* error) {
  if (ffmpeg_path.empty()) {
    if (error) *error = "ffmpeg non trovato";
    return false;
  }
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE in_r = nullptr;
  HANDLE out_w = nullptr;
  if (!CreatePipe(&in_r, stdin_w, &sa, stdin_buffer)) {
    if (error) *error = "CreatePipe(stdin)";
    return false;
  }
  SetHandleInformation(*stdin_w, HANDLE_FLAG_INHERIT, 0);
  if (!CreatePipe(stdout_r, &out_w, &sa, stdout_buffer)) {
    CloseHandle(in_r);
    CloseHandle(*stdin_w);
    *stdin_w = nullptr;
    if (error) *error = "CreatePipe(stdout)";
    return false;
  }
  SetHandleInformation(*stdout_r, HANDLE_FLAG_INHERIT, 0);

  HANDLE nul = CreateFileW(L"NUL", GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                           OPEN_EXISTING, 0, nullptr);
  const std::wstring full =
      L"\"" + Utf8ToWstring(ffmpeg_path) + L"\" " + args;
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = in_r;
  si.hStdOutput = out_w;
  si.hStdError = nul ? nul : GetStdHandle(STD_ERROR_HANDLE);

  std::wstring mutable_cmd = full;
  const BOOL ok = CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr,
                                 TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si,
                                 proc);
  CloseHandle(in_r);
  CloseHandle(out_w);
  if (nul) CloseHandle(nul);
  if (!ok) {
    CloseHandle(*stdin_w);
    *stdin_w = nullptr;
    CloseHandle(*stdout_r);
    *stdout_r = nullptr;
    if (error) *error = "CreateProcess(ffmpeg) fallita";
    return false;
  }
  return true;
}

// Vero se il PC ha una GPU vera (NVIDIA, Intel o AMD): il decoder FFmpeg può
// usare D3D11VA. Nelle VM senza GPU si resta sul decoder software.
bool DetectHardwareVideoAdapter() {
  ID3D11Device* device = nullptr;
  ID3D11DeviceContext* context = nullptr;
  D3D_FEATURE_LEVEL level{};
  const HRESULT hr = D3D11CreateDevice(
      nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
      D3D11_SDK_VERSION, &device, &level, &context);
  if (FAILED(hr) || !device) {
    if (context) context->Release();
    if (device) device->Release();
    return false;
  }
  bool ok = false;
  IDXGIDevice* dxgi_dev = nullptr;
  if (SUCCEEDED(device->QueryInterface(__uuidof(IDXGIDevice),
                                       reinterpret_cast<void**>(&dxgi_dev))) &&
      dxgi_dev) {
    IDXGIAdapter* adapter = nullptr;
    if (SUCCEEDED(dxgi_dev->GetParent(__uuidof(IDXGIAdapter),
                                      reinterpret_cast<void**>(&adapter))) &&
        adapter) {
      DXGI_ADAPTER_DESC desc{};
      if (SUCCEEDED(adapter->GetDesc(&desc))) {
        const std::wstring name = desc.Description;
        const bool virtual_gpu =
            name.find(L"VMware") != std::wstring::npos ||
            name.find(L"VirtualBox") != std::wstring::npos ||
            name.find(L"Basic Render") != std::wstring::npos ||
            name.find(L"Basic Display") != std::wstring::npos ||
            name.find(L"Hyper-V") != std::wstring::npos ||
            name.find(L"QXL") != std::wstring::npos ||
            name.find(L"Virtio") != std::wstring::npos ||
            name.find(L"Standard VGA") != std::wstring::npos ||
            name.find(L"Microsoft Basic") != std::wstring::npos;
        ok = !virtual_gpu &&
             (desc.VendorId == 0x10DE || desc.VendorId == 0x8086 ||
              desc.VendorId == 0x1002);
      }
      adapter->Release();
    }
    dxgi_dev->Release();
  }
  if (context) context->Release();
  device->Release();
  return ok;
}

// Creare un device D3D costa decine di ms: una volta per processo basta.
bool HasHardwareVideoAdapter() {
  static const bool value = DetectHardwareVideoAdapter();
  return value;
}

}  // namespace

ControllerBridge::ControllerBridge(flutter::BinaryMessenger* messenger,
                                   HWND parent)
    : parent_(parent) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.remotecontrol/controller_bridge",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        this->HandleMethodCall(call, std::move(result));
      });
}

ControllerBridge::~ControllerBridge() {
  StopSession();
  DestroyOverlay();
}

void ControllerBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "startSession") {
    const std::string ffmpeg = args ? GetStringArg(*args, "ffmpegPath") : "";
    if (args) SetLabels(*args);
    StartSession(ffmpeg);
    result->Success(flutter::EncodableValue(session_active_.load()));
    return;
  }

  if (method == "hasHevcDecoder") {
    result->Success(flutter::EncodableValue(HasHardwareVideoAdapter() &&
                                            HevcDecoderAvailable()));
    return;
  }

  if (method == "stopSession") {
    StopSession();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "updateHud") {
    if (args) SetHud(*args);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pushVideoFrame") {
    if (!args || !session_active_.load()) {
      result->Success(flutter::EncodableValue(std::string("decoderInactive")));
      return;
    }
    const auto* bytes = GetBytesArg(*args, "bytes");
    if (!bytes || bytes->empty()) {
      result->Success(flutter::EncodableValue(std::string("error")));
      return;
    }
    const int codec = GetIntArg(*args, "codec", 3);
    const int width = GetIntArg(*args, "width", 0);
    const int height = GetIntArg(*args, "height", 0);
    const int64_t pts_us = GetInt64Arg(*args, "ptsUs", 0);
    bool is_keyframe = true;
    {
      const auto kit = args->find(flutter::EncodableValue("keyframe"));
      if (kit != args->end()) {
        if (const auto* kb = std::get_if<bool>(&kit->second)) {
          is_keyframe = *kb;
        }
      }
    }
    if (width <= 0 || height <= 0) {
      result->Success(flutter::EncodableValue(std::string("error")));
      return;
    }

    std::lock_guard<std::mutex> vlock(video_mutex_);
    // Un codec senza decoder in Windows (estensione AV1/VP9/HEVC assente) non
    // toglie la GPU agli altri.
    if (gpu_view_ && gpu_view_->failed() && video_codec_ > 0 &&
        video_codec_ != 3) {
      fprintf(stderr, "[CTRL] codec %d: uso FFmpeg\n", video_codec_);
      gpu_failed_codecs_ |= 1u << video_codec_;
      gpu_view_.reset();
    }
    if (codec >= 1 && codec <= 4 && (gpu_failed_codecs_ & (1u << codec)) == 0) {
      if (GpuVideoView* view = EnsureGpuView()) {
        std::string outcome = "error";
        switch (view->Push(bytes->data(), bytes->size(),
                           static_cast<VideoCodec>(codec), is_keyframe, width,
                           height, pts_us)) {
          case GpuVideoView::PushResult::kAccepted:
            outcome = "accepted";
            break;
          case GpuVideoView::PushResult::kNeedKeyframe:
          case GpuVideoView::PushResult::kFailed:
            outcome = "needIdr";
            break;
          case GpuVideoView::PushResult::kQueueFull:
            outcome = "queueFull";
            break;
        }
        video_codec_ = codec;
        video_w_ = width;
        video_h_ = height;
        result->Success(flutter::EncodableValue(outcome));
        return;
      }
    } else if (gpu_view_) {
      gpu_view_.reset();
    }
    if (!video_running_ || codec != video_codec_ || width != video_w_ ||
        height != video_h_) {
      // Un decoder nuovo si avvia solo da un keyframe: con un P-frame FFmpeg
      // non trova i parametri del flusso, esce subito e verrebbe riavviato a
      // ogni frame (nero/sfarfallio e processi ffmpeg a raffica).
      if (!is_keyframe) {
        result->Success(flutter::EncodableValue(std::string("needIdr")));
        return;
      }
      if (!StartVideoDecoder(codec, width, height)) {
        result->Success(flutter::EncodableValue(std::string("error")));
        return;
      }
    }
    std::vector<uint8_t> job;
    const bool ivf = (codec == 1 || codec == 2);
    job.reserve(bytes->size() + (ivf ? 12 : 0));
    if (ivf) {
      video_queue::AppendIvfFrameHeader(
          job, static_cast<uint32_t>(bytes->size()),
          static_cast<uint64_t>(pts_us));
    }
    job.insert(job.end(), bytes->begin(), bytes->end());
    video_decoder::AppendFrameEnd(job, codec);
    {
      std::lock_guard<std::mutex> qlock(video_queue_mutex_);
      if (!video_queue_.Push(std::move(job), is_keyframe)) {
        // Encoder/decoder bloccato: non accumulare memoria. Dart chiede un
        // keyframe e il flusso riparte pulito.
        result->Success(flutter::EncodableValue(std::string("queueFull")));
        return;
      }
    }
    video_queue_cv_.notify_one();
    result->Success(flutter::EncodableValue(std::string("accepted")));
    return;
  }

  if (method == "restartDecoder") {
    std::lock_guard<std::mutex> vlock(video_mutex_);
    if (!session_active_.load() || video_codec_ <= 0 || video_w_ <= 0 ||
        video_h_ <= 0) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    if (gpu_view_ && !gpu_view_->failed()) {
      gpu_view_->ResetDecoder();
      result->Success(flutter::EncodableValue(true));
      return;
    }
    const bool ok = StartVideoDecoder(video_codec_, video_w_, video_h_);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "useSoftwareDecoder") {
    std::lock_guard<std::mutex> vlock(video_mutex_);
    if (!session_active_.load() || video_codec_ <= 0 || video_w_ <= 0 ||
        video_h_ <= 0) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    video_hw_disabled_ = true;
    gpu_view_disabled_ = true;
    gpu_view_.reset();
    const bool ok = StartVideoDecoder(video_codec_, video_w_, video_h_);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "pushAudioFrame") {
    if (!args || !session_active_.load() || !audio_running_.load()) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    const auto* bytes = GetBytesArg(*args, "bytes");
    if (!bytes || bytes->empty()) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    constexpr size_t kMaxAudioQueueBytes = 64 * 1024;
    {
      std::lock_guard<std::mutex> qlock(audio_queue_mutex_);
      if (audio_queue_bytes_ + bytes->size() > kMaxAudioQueueBytes) {
        result->Success(flutter::EncodableValue(false));
        return;
      }
      audio_queue_bytes_ += bytes->size();
      audio_queue_.emplace_back(bytes->begin(), bytes->end());
    }
    audio_queue_cv_.notify_one();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "getStats") {
    flutter::EncodableMap map;
    std::lock_guard<std::mutex> vlock(video_mutex_);
    const bool gpu = gpu_view_ && !gpu_view_->failed();
    map[flutter::EncodableValue("decoded")] =
        flutter::EncodableValue(static_cast<int64_t>(
            gpu ? gpu_view_->decoded() : decoded_frames_.load()));
    map[flutter::EncodableValue("presented")] =
        flutter::EncodableValue(static_cast<int64_t>(
            gpu ? gpu_view_->presented() : presented_frames_.load()));
    map[flutter::EncodableValue("width")] =
        flutter::EncodableValue(frame_w_.load());
    map[flutter::EncodableValue("height")] =
        flutter::EncodableValue(frame_h_.load());
    map[flutter::EncodableValue("audio")] =
        flutter::EncodableValue(audio_running_.load());
    // "active" = sessione E decoder video in funzione: se ffmpeg esce, Dart
    // se ne accorge e chiede un keyframe per riavviarlo.
    map[flutter::EncodableValue("active")] = flutter::EncodableValue(
        session_active_.load() && (gpu || video_running_.load()));
    result->Success(flutter::EncodableValue(std::move(map)));
    return;
  }

  if (method == "setPanel") {
    panel_width_ = args ? GetIntArg(*args, "width", 0) : 0;
    ReleaseKeysAndButtons();
    LayoutOverlay();
    if (panel_width_ == 0) {
      FocusOverlay();
    } else {
      FocusFlutter();
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "focusPanel") {
    if (panel_width_ != 0) FocusFlutter();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "snapshot") {
    std::vector<uint8_t> bgra;
    int width = 0;
    int height = 0;
    const std::wstring path =
        args ? Utf8ToWstring(GetStringArg(*args, "path")) : L"";
    if (path.empty() || !Snapshot(&bgra, &width, &height)) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    result->Success(flutter::EncodableValue(true));
    // La compressione PNG dura decine di millisecondi: fuori da questo thread.
    std::thread([path, bgra = std::move(bgra), width, height] {
      if (!SavePng(path, bgra, width, height)) {
        fprintf(stderr, "[CTRL] foto dello schermo non salvata\n");
      }
    }).detach();
    return;
  }

  if (method == "isActive") {
    result->Success(flutter::EncodableValue(session_active_.load()));
    return;
  }

  result->NotImplemented();
}

// ---------------------------------------------------------------------------
// Sessione
// ---------------------------------------------------------------------------

void ControllerBridge::StartSession(const std::string& ffmpeg_path) {
  // Riusa l'overlay se esiste già: distruggerlo e ricrearlo a ogni
  // riconnessione faceva lampeggiare la finestra ("si apre e si chiude").
  const bool reuse = overlay_ && IsWindow(overlay_);
  if (reuse) {
    ReleaseKeysAndButtons();
    {
      std::lock_guard<std::mutex> lock(audio_mutex_);
      StopAudioDecoder();
      StartAudioDecoder();
    }
    {
      std::lock_guard<std::mutex> lock(video_mutex_);
      StopVideoDecoder(false);
    }
  } else {
    StopSession();
    DestroyOverlay();
  }
  ffmpeg_path_ = ffmpeg_path;
  session_active_ = true;
  if (!timer_raised_) {
    // Con la risoluzione predefinita (15,6 ms) i timer di Dart confermano i
    // pacchetti in ritardo e l'host rallenta: qui servono ~1 ms.
    timeBeginPeriod(1);
    timer_raised_ = true;
  }
  decoded_frames_ = 0;
  presented_frames_ = 0;
  // Ogni nuova sessione riparte con la barra in alto visibile.
  bar_visible_ = true;
  settings_open_ = false;
  hud_expanded_ = false;
  bar_swallow_up_ = false;
  {
    std::lock_guard<std::mutex> lock(hud_mutex_);
    hud_badge_ = label_connecting_;
    hud_codec_.clear();
    hud_level_ = 2;
    hud_fps_ = 0;
    hud_rtt_ms_ = 0;
    hud_bitrate_mbps_ = 0;
    hud_latency_ms_ = 0;
    hud_drop_ = 0;
  }
  CreateOverlay();
  {
    // Device e decoder si aprono in un thread a parte mentre la connessione è
    // in corso: al primo keyframe è tutto pronto.
    std::lock_guard<std::mutex> lock(video_mutex_);
    if (gpu_view_ && gpu_view_->failed()) gpu_view_.reset();
    if (GpuVideoView* view = EnsureGpuView()) {
      view->ResetDecoder();
      view->ResetCounters();
    }
  }
  if (!reuse) {
    std::lock_guard<std::mutex> lock(audio_mutex_);
    StartAudioDecoder();
  }
  if (overlay_) {
    LayoutOverlay();
    SetFocus(overlay_);
    InvalidateRect(overlay_, nullptr, FALSE);
  }
}

void ControllerBridge::StopSession() {
  ReleaseKeysAndButtons();
  session_active_ = false;
  {
    std::lock_guard<std::mutex> lock(audio_mutex_);
    StopAudioDecoder();
  }
  {
    std::lock_guard<std::mutex> lock(video_mutex_);
    gpu_view_.reset();
    StopVideoDecoder(true);
  }
  if (timer_raised_) {
    timeEndPeriod(1);
    timer_raised_ = false;
  }
  // Nasconde l'overlay invece di distruggerlo: niente sfarfallio alla
  // riconnessione, e l'ultimo frame resta pronto dietro la UI.
  if (overlay_ && IsWindow(overlay_)) {
    ShowWindow(overlay_, SW_HIDE);
  }
  panel_width_ = 0;
  FocusFlutter();
}

void ControllerBridge::FocusFlutter() {
  if (!parent_) return;
  for (HWND child = GetWindow(parent_, GW_CHILD); child;
       child = GetWindow(child, GW_HWNDNEXT)) {
    if (child != overlay_ && IsWindowVisible(child)) {
      SetFocus(child);
      return;
    }
  }
}

bool ControllerBridge::Snapshot(std::vector<uint8_t>* bgra, int* width,
                                int* height) {
  {
    std::lock_guard<std::mutex> lock(video_mutex_);
    if (gpu_view_ && !gpu_view_->failed()) {
      return gpu_view_->Snapshot(bgra, width, height);
    }
  }
  std::lock_guard<std::mutex> lock(frame_mutex_);
  if (!has_frame_ || latest_frame_.empty()) return false;
  *bgra = latest_frame_;
  *width = frame_w_.load();
  *height = frame_h_.load();
  return true;
}

// ---------------------------------------------------------------------------
// Barra in alto
// ---------------------------------------------------------------------------

void ControllerBridge::SetLabels(const flutter::EncodableMap& args) {
  const auto it = args.find(flutter::EncodableValue("labels"));
  if (it == args.end()) return;
  const auto* labels = std::get_if<flutter::EncodableMap>(&it->second);
  if (!labels) return;
  const auto apply = [labels](const char* key, std::wstring& target) {
    const std::string text = GetStringArg(*labels, key);
    if (!text.empty()) target = Utf8ToWstring(text);
  };
  apply("connecting", label_connecting_);
  apply("close", label_close_);
  apply("latency", label_latency_);
  apply("tools", label_tools_);
  apply("closeSession", label_close_session_);
  apply("waiting", label_waiting_);
}

void ControllerBridge::SetHud(const flutter::EncodableMap& args) {
  {
    std::lock_guard<std::mutex> lock(hud_mutex_);
    const std::string badge = GetStringArg(args, "badge");
    const std::string codec = GetStringArg(args, "codec");
    if (!badge.empty()) hud_badge_ = Utf8ToWstring(badge);
    hud_codec_ = Utf8ToWstring(codec);
    hud_level_ = GetIntArg(args, "level", 0);
    hud_fps_ = GetDoubleArg(args, "fps", 0);
    hud_rtt_ms_ = GetDoubleArg(args, "rttMs", 0);
    hud_bitrate_mbps_ = GetDoubleArg(args, "bitrateMbps", 0);
    hud_latency_ms_ = GetDoubleArg(args, "latencyMs", 0);
    hud_drop_ = GetDoubleArg(args, "droppedFps", 0);
    hud_alert_ = GetIntArg(args, "alert", 0) != 0;
    hud_target_fps_ = GetIntArg(args, "targetFps", 60);
    hud_target_kbps_ = GetIntArg(args, "targetKbps", 8000);
  }
  if (overlay_ && IsWindow(overlay_)) {
    PostMessage(overlay_, kMsgRedraw, 0, 0);
  }
}

void ControllerBridge::InvalidateOverlay() {
  if (overlay_ && IsWindow(overlay_)) {
    InvalidateRect(overlay_, nullptr, FALSE);
  }
}

ControllerBridge::BarLayout ControllerBridge::ComputeBarLayout(HDC hdc, int cw,
                                                               int ch) const {
  (void)ch;
  BarLayout L;
  if (!session_active_.load()) return L;
  if (!bar_visible_) {
    L.show_button = true;
    L.show_btn = RECT{cw - 12 - 42, 10, cw - 12, 44};
    return L;
  }
  std::wstring badge;
  std::wstring codec;
  double fps = 0, rtt = 0, mbps = 0, drop = 0;
  {
    std::lock_guard<std::mutex> lock(hud_mutex_);
    badge = hud_badge_;
    codec = hud_codec_;
    fps = hud_fps_;
    rtt = hud_rtt_ms_;
    mbps = hud_bitrate_mbps_;
    drop = hud_drop_;
  }
  std::wstring badge_text = badge;
  if (!codec.empty()) badge_text += L" \u00B7 " + codec;
  wchar_t stats[160];
  if (hud_expanded_) {
    swprintf_s(stats, L"%.1f Mbps \u00B7 RX %.0f/s \u00B7 drop %.0f/s \u00B7 %.0f ms", mbps,
               fps, drop, rtt);
  } else {
    swprintf_s(stats, L"%.0f fps \u00B7 %.0f ms", fps, rtt);
  }
  const int top = 10;
  const int bar_h = 44;
  const int btn = 32;
  const int pad = 6;
  const int gap = 4;
  const int cy = top + bar_h / 2;
  BarFonts f = CreateBarFonts();
  SIZE chip_sz{}, stats_sz{}, close_sz{}, tools_sz{};
  HGDIOBJ old = SelectObject(hdc, f.chip);
  GetTextExtentPoint32W(hdc, badge_text.c_str(),
                        static_cast<int>(badge_text.size()), &chip_sz);
  SelectObject(hdc, f.stats);
  GetTextExtentPoint32W(hdc, stats, static_cast<int>(wcslen(stats)),
                        &stats_sz);
  SelectObject(hdc, f.btn);
  GetTextExtentPoint32W(hdc, label_close_.c_str(),
                        static_cast<int>(label_close_.size()), &close_sz);
  GetTextExtentPoint32W(hdc, label_tools_.c_str(),
                        static_cast<int>(label_tools_.size()), &tools_sz);
  SelectObject(hdc, old);
  DeleteBarFonts(f);

  const int chip_w = 10 + 8 + 6 + chip_sz.cx + 10;
  const int close_w = (std::max)(60, static_cast<int>(close_sz.cx) + 24);
  const int tools_w = (std::max)(60, static_cast<int>(tools_sz.cx) + 24);
  int total = pad + chip_w + 10 + stats_sz.cx + 8 + tools_w + gap + btn + gap +
              btn + gap + close_w + pad;
  const int max_total = (std::max)(240, cw - 20);
  if (total > max_total) total = max_total;
  const int left = (std::max)(10, (cw - total) / 2);
  const int right = (std::min)(cw - 10, left + total);
  L.has_bar = true;
  L.bar = RECT{left, top, right, top + bar_h};
  const int x = left + pad;
  L.chip = RECT{x, cy - 16, x + chip_w, cy + 16};
  L.btn_close = RECT{right - pad - close_w, cy - 16, right - pad, cy + 16};
  L.btn_hide =
      RECT{L.btn_close.left - gap - btn, cy - 16, L.btn_close.left - gap,
           cy + 16};
  L.btn_settings =
      RECT{L.btn_hide.left - gap - btn, cy - 16, L.btn_hide.left - gap,
           cy + 16};
  L.btn_tools = RECT{L.btn_settings.left - gap - tools_w, cy - 16,
                     L.btn_settings.left - gap, cy + 16};
  L.stats = RECT{L.chip.right + 10, top,
                 (std::max)(L.chip.right + 10, L.btn_tools.left - 8),
                 top + bar_h};
  if (settings_open_) {
    L.panel_open = true;
    const int pw = 300;
    const int ph = 132;
    const int pl = (std::max)(10, right - pw);
    L.panel = RECT{pl, L.bar.bottom + 6, pl + pw, L.bar.bottom + 6 + ph};
  }
  return L;
}

bool ControllerBridge::HandleBarClick(int x, int y) {
  if (!overlay_ || !session_active_.load()) return false;
  RECT rc{};
  GetClientRect(overlay_, &rc);
  const int cw = (std::max)(1L, rc.right - rc.left);
  const int ch = (std::max)(1L, rc.bottom - rc.top);
  HDC hdc = GetDC(overlay_);
  if (!hdc) return false;
  BarLayout L = ComputeBarLayout(hdc, cw, ch);
  ReleaseDC(overlay_, hdc);
  const POINT pt{x, y};
  if (L.show_button) {
    if (PtInRect(&L.show_btn, pt)) {
      bar_visible_ = true;
      settings_open_ = false;
      InvalidateOverlay();
      return true;
    }
    if (settings_open_) {
      settings_open_ = false;
      InvalidateOverlay();
      return true;
    }
    return false;
  }
  if (L.panel_open && PtInRect(&L.panel, pt)) return true;
  if (L.has_bar && PtInRect(&L.bar, pt)) {
    if (PtInRect(&L.btn_close, pt)) {
      ReleaseKeysAndButtons();
      if (channel_) channel_->InvokeMethod("onDisconnectRequested", nullptr);
      return true;
    }
    if (PtInRect(&L.btn_tools, pt)) {
      ReleaseKeysAndButtons();
      settings_open_ = false;
      InvalidateOverlay();
      if (channel_) channel_->InvokeMethod("onToolsRequested", nullptr);
      return true;
    }
    if (PtInRect(&L.btn_settings, pt)) {
      settings_open_ = !settings_open_;
    } else if (PtInRect(&L.btn_hide, pt)) {
      bar_visible_ = false;
      settings_open_ = false;
    } else {
      //Come sul telefono: toccando la barra si passa ai dati estesi.
      hud_expanded_ = !hud_expanded_;
    }
    InvalidateOverlay();
    return true;
  }
  if (settings_open_) {
    settings_open_ = false;
    InvalidateOverlay();
    return true;
  }
  return false;
}

bool ControllerBridge::IsPointOverUi(int x, int y) const {
  if (!overlay_ || !session_active_.load()) return false;
  RECT rc{};
  GetClientRect(overlay_, &rc);
  const int cw = (std::max)(1L, rc.right - rc.left);
  const int ch = (std::max)(1L, rc.bottom - rc.top);
  HDC hdc = GetDC(overlay_);
  if (!hdc) return false;
  BarLayout L = ComputeBarLayout(hdc, cw, ch);
  ReleaseDC(overlay_, hdc);
  const POINT pt{x, y};
  if (L.show_button && PtInRect(&L.show_btn, pt)) return true;
  if (L.has_bar && PtInRect(&L.bar, pt)) return true;
  if (L.panel_open && PtInRect(&L.panel, pt)) return true;
  return false;
}

// ---------------------------------------------------------------------------
// Video
// ---------------------------------------------------------------------------

GpuVideoView* ControllerBridge::EnsureGpuView() {
  if (gpu_view_disabled_ || !overlay_) return nullptr;
  if (gpu_view_ && gpu_view_->failed()) {
    fprintf(stderr, "[CTRL] video su GPU disattivato: uso FFmpeg\n");
    gpu_view_disabled_ = true;
    gpu_view_.reset();
    return nullptr;
  }
  if (!gpu_view_) {
    StopVideoDecoder(true);
    const HWND hwnd = overlay_;
    gpu_view_ = std::make_unique<GpuVideoView>(hwnd, [this, hwnd](int w, int h) {
      frame_w_ = w;
      frame_h_ = h;
      PostMessage(hwnd, kMsgRedraw, 0, 0);
    });
    InvalidateRect(overlay_, nullptr, FALSE);
  }
  return gpu_view_.get();
}

void ControllerBridge::PushHudToGpu() {
  RECT rc{};
  GetClientRect(overlay_, &rc);
  const int cw = (std::max)(1L, rc.right - rc.left);
  const int ch = (std::max)(1L, rc.bottom - rc.top);
  // Solo le due fasce che contengono testo: barra con pannello in alto e
  // suggerimento in basso.
  constexpr int kTop = 200;
  constexpr int kBottom = 44;
  const bool split = ch > kTop + kBottom;
  const int h = split ? kTop + kBottom : ch;

  GpuVideoView::Hud hud;
  HDC dc = CreateCompatibleDC(nullptr);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = cw;
  bmi.bmiHeader.biHeight = -h;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP bmp =
      dc ? CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0)
         : nullptr;
  if (bmp && bits) {
    HGDIOBJ old = SelectObject(dc, bmp);
    constexpr uint32_t kKey = 0x00FF00FF;  // "qui si vede il video"
    auto* px = static_cast<uint32_t*>(bits);
    std::fill(px, px + static_cast<size_t>(cw) * h, kKey);
    SetBkMode(dc, TRANSPARENT);
    const int vw = frame_w_.load();
    const int vh = frame_h_.load();
    const bool drawn = vw > 0 && vh > 0;
    if (split) {
      HRGN top = CreateRectRgn(0, 0, cw, kTop);
      SelectClipRgn(dc, top);
      DeleteObject(top);
    }
    DrawHud(dc, cw, ch, drawn, vw, vh);
    if (split) {
      HRGN bottom = CreateRectRgn(0, kTop, cw, h);
      SelectClipRgn(dc, bottom);
      DeleteObject(bottom);
      SetViewportOrgEx(dc, 0, h - ch, nullptr);
      DrawHud(dc, cw, ch, drawn, vw, vh);
    }
    GdiFlush();
    // Ogni riga diventa tratti opachi; righe uguali si uniscono in un solo
    // rettangolo, così gli angoli arrotondati restano tali.
    std::vector<GpuVideoView::Hud::Piece> open;
    for (int y = 0; y < h; ++y) {
      const bool below = split && y >= kTop;
      const int dst_y = below ? y + (ch - h) : y;
      std::vector<GpuVideoView::Hud::Piece> row;
      uint32_t* line = px + static_cast<size_t>(y) * cw;
      for (int x = 0; x < cw;) {
        if ((line[x] & 0xFFFFFF) == kKey) {
          ++x;
          continue;
        }
        const int start = x;
        while (x < cw && (line[x] & 0xFFFFFF) != kKey) {
          line[x] |= 0xFF000000u;
          ++x;
        }
        row.push_back({start, y, start, dst_y, x - start, 1});
      }
      const bool same =
          y != kTop && row.size() == open.size() &&
          std::equal(row.begin(), row.end(), open.begin(),
                     [](const auto& a, const auto& b) {
                       return a.src_x == b.src_x && a.w == b.w;
                     });
      if (same) {
        for (auto& p : open) ++p.h;
      } else {
        hud.pieces.insert(hud.pieces.end(), open.begin(), open.end());
        open = std::move(row);
      }
    }
    hud.pieces.insert(hud.pieces.end(), open.begin(), open.end());
    hud.pixels.assign(px, px + static_cast<size_t>(cw) * h);
    hud.w = cw;
    hud.h = h;
    SelectObject(dc, old);
  }
  if (bmp) DeleteObject(bmp);
  if (dc) DeleteDC(dc);
  gpu_view_->SetHud(std::move(hud), cw, ch);
}

bool ControllerBridge::StartVideoDecoder(int codec, int width, int height) {
  // Non cancella l'ultimo frame: evitiamo lo schermo nero durante i riavvii
  // del decoder (cambio codec, keyframe, riconnessione).
  StopVideoDecoder(false);
  if (ffmpeg_path_.empty() || width <= 0 || height <= 0) return false;

  const bool ivf = (codec == 1 || codec == 2);
  // Niente -fflags nobuffer: con FFmpeg 8.x sul demuxer H.264 da pipe
  // causa 0 frame in uscita. -probesize 32 -analyzeduration 0 evitano che
  // l'analisi dell'input resti in attesa su stream lenti (telefono con
  // schermo quasi fermo); -flags low_delay tiene bassa la latenza.
  // Decodifica hardware (D3D11VA) su NVIDIA/Intel/AMD quando il PC ha una GPU
  // vera: la CPU resta libera. Se il decoder hardware non produce frame si
  // torna al software al keyframe successivo (video_hw_disabled_).
  video_hw_accel_ = !video_hw_disabled_ && (codec == 3 || codec == 4) &&
                    HasHardwareVideoAdapter();
  const std::wstring args =
      video_decoder::BuildArgs(codec, video_hw_accel_);

  std::string err;
  if (!SpawnFfmpeg(ffmpeg_path_, args, &video_stdin_, &video_stdout_,
                   1 << 20,
                   // Almeno un'immagine intera: con il buffer predefinito (4
                   // KB) 1080p non superava 17 fps.
                   static_cast<DWORD>(std::min<int64_t>(
                       static_cast<int64_t>(width) * height * 8, 64 << 20)),
                   &video_proc_, &err)) {
    return false;
  }

  video_codec_ = codec;
  video_w_ = width;
  video_h_ = height;
  {
    std::lock_guard<std::mutex> lock(video_queue_mutex_);
    video_queue_.Reset(ivf, codec, width, height);
  }
  video_accum_.clear();
  decoded_frames_ = 0;
  presented_frames_ = 0;
  {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    frame_serial_ = 0;
    presented_serial_ = 0;
  }
  video_running_ = true;
  video_writer_thread_ = std::thread(&ControllerBridge::VideoWriterLoop, this);
  video_reader_thread_ = std::thread(&ControllerBridge::VideoReaderLoop, this);
  if (overlay_) InvalidateRect(overlay_, nullptr, FALSE);
  return true;
}

void ControllerBridge::StopVideoDecoder(bool clear_frame) {
  video_running_ = false;
  video_queue_cv_.notify_all();
  if (video_proc_.hProcess) {
    TerminateProcess(video_proc_.hProcess, 0);
  }
  if (video_writer_thread_.joinable()) video_writer_thread_.join();
  if (video_reader_thread_.joinable()) video_reader_thread_.join();
  if (video_stdin_) {
    CloseHandle(video_stdin_);
    video_stdin_ = nullptr;
  }
  if (video_stdout_) {
    CloseHandle(video_stdout_);
    video_stdout_ = nullptr;
  }
  CloseProcessHandles(&video_proc_);
  {
    std::lock_guard<std::mutex> lock(video_queue_mutex_);
    video_queue_.Clear();
  }
  video_accum_.clear();
  if (clear_frame) {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    latest_frame_.clear();
    has_frame_ = false;
    frame_w_ = 0;
    frame_h_ = 0;
    frame_serial_ = 0;
    presented_serial_ = 0;
  }
}

void ControllerBridge::VideoWriterLoop() {
  while (video_running_.load()) {
    std::vector<uint8_t> job;
    {
      std::unique_lock<std::mutex> lock(video_queue_mutex_);
      video_queue_cv_.wait(lock, [this] {
        return !video_queue_.empty() || !video_running_.load();
      });
      if (!video_running_.load()) break;
      job = video_queue_.Pop();
    }
    if (!video_stdin_) {
      // Decoder morto: azzero il flag così il prossimo frame lo riavvia. Se lo
      // stop è stato chiesto da StopVideoDecoder (video_running_ già falso)
      // non è un guasto e non si disattiva l'hardware.
      if (video_hw_accel_ && video_running_.load()) {
        video_hw_disabled_ = true;
        fprintf(stderr, "[CTRL] decoder hardware non disponibile: uso software\n");
      }
      video_running_ = false;
      break;
    }
    size_t offset = 0;
    bool failed = false;
    while (offset < job.size()) {
      DWORD written = 0;
      const DWORD chunk =
          static_cast<DWORD>(std::min<size_t>(job.size() - offset, 1 << 20));
      if (!WriteFile(video_stdin_, job.data() + offset, chunk, &written,
                     nullptr) ||
          written == 0) {
        failed = true;
        break;
      }
      offset += written;
    }
    if (failed) {
      if (video_hw_accel_ && video_running_.load()) {
        video_hw_disabled_ = true;
        fprintf(stderr, "[CTRL] decoder hardware non disponibile: uso software\n");
      }
      video_running_ = false;
      break;
    }
  }
}

void ControllerBridge::VideoReaderLoop() {
  const int fw = video_w_;
  const int fh = video_h_;
  const size_t frame_bytes =
      static_cast<size_t>(fw) * static_cast<size_t>(fh) * 4;
  if (frame_bytes == 0) {
    video_running_ = false;
    return;
  }
  std::vector<uint8_t> chunk(1 << 18);
  bool decoder_died = false;
  while (video_running_.load()) {
    DWORD read = 0;
    if (!video_stdout_) {
      if (video_running_.load()) decoder_died = true;
      video_running_ = false;
      break;
    }
    if (!ReadFile(video_stdout_, chunk.data(), static_cast<DWORD>(chunk.size()),
                  &read, nullptr) ||
        read == 0) {
      // Se lo stop è stato chiesto da StopVideoDecoder (video_running_ già
      // falso) non è un guasto del decoder.
      if (video_running_.load()) decoder_died = true;
      video_running_ = false;
      break;
    }
    video_accum_.insert(video_accum_.end(), chunk.begin(), chunk.begin() + read);
    if (video_accum_.size() < frame_bytes) continue;

    // Se in un solo read sono arrivati più frame, teniamo solo l'ultimo
    // completo: gli altri sarebbero già vecchi (latenza minima).
    const size_t complete = video_accum_.size() / frame_bytes;
    const size_t last_offset = (complete - 1) * frame_bytes;
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      latest_frame_.assign(video_accum_.begin() + last_offset,
                           video_accum_.begin() + last_offset + frame_bytes);
      has_frame_ = true;
      frame_w_ = fw;
      frame_h_ = fh;
      frame_serial_++;
    }
    decoded_frames_++;
    video_accum_.erase(video_accum_.begin(),
                       video_accum_.begin() + complete * frame_bytes);
    if (overlay_ && IsWindow(overlay_)) {
      PostMessage(overlay_, kMsgRedraw, 0, 0);
    }
  }
  // Decoder hardware morto (anche dopo aver decodificato qualche frame): dal
  // prossimo keyframe (il controller lo richiede da solo) si usa il software.
  if (decoder_died && video_hw_accel_) {
    video_hw_disabled_ = true;
    fprintf(stderr, "[CTRL] decoder hardware non disponibile: uso software\n");
  }
}

// ---------------------------------------------------------------------------
// Audio
// ---------------------------------------------------------------------------

bool ControllerBridge::StartAudioDecoder() {
  StopAudioDecoder();
  if (ffmpeg_path_.empty()) return false;

  const std::wstring args =
      L"-hide_banner -loglevel error -f aac -i pipe:0 -vn -f s16le -ac 2 "
      L"-ar 48000 -flush_packets 1 pipe:1";
  std::string err;
  if (!SpawnFfmpeg(ffmpeg_path_, args, &audio_stdin_, &audio_stdout_, 1 << 18,
                   0, &audio_proc_, &err)) {
    return false;
  }
  {
    std::lock_guard<std::mutex> lock(audio_queue_mutex_);
    audio_queue_.clear();
    audio_queue_bytes_ = 0;
  }
  {
    std::lock_guard<std::mutex> lock(pcm_mutex_);
    pcm_ring_.clear();
  }
  if (!OpenWaveOut()) {
    TerminateProcess(audio_proc_.hProcess, 0);
    if (audio_stdin_) {
      CloseHandle(audio_stdin_);
      audio_stdin_ = nullptr;
    }
    if (audio_stdout_) {
      CloseHandle(audio_stdout_);
      audio_stdout_ = nullptr;
    }
    CloseProcessHandles(&audio_proc_);
    return false;
  }
  audio_running_ = true;
  audio_writer_thread_ = std::thread(&ControllerBridge::AudioWriterLoop, this);
  audio_reader_thread_ = std::thread(&ControllerBridge::AudioReaderLoop, this);
  audio_play_thread_ = std::thread(&ControllerBridge::AudioPlayLoop, this);
  return true;
}

void ControllerBridge::StopAudioDecoder() {
  audio_running_ = false;
  audio_queue_cv_.notify_all();
  if (audio_proc_.hProcess) {
    TerminateProcess(audio_proc_.hProcess, 0);
  }
  if (audio_writer_thread_.joinable()) audio_writer_thread_.join();
  if (audio_reader_thread_.joinable()) audio_reader_thread_.join();
  if (audio_play_thread_.joinable()) audio_play_thread_.join();
  CloseWaveOut();
  if (audio_stdin_) {
    CloseHandle(audio_stdin_);
    audio_stdin_ = nullptr;
  }
  if (audio_stdout_) {
    CloseHandle(audio_stdout_);
    audio_stdout_ = nullptr;
  }
  CloseProcessHandles(&audio_proc_);
  {
    std::lock_guard<std::mutex> lock(audio_queue_mutex_);
    audio_queue_.clear();
    audio_queue_bytes_ = 0;
  }
  {
    std::lock_guard<std::mutex> lock(pcm_mutex_);
    pcm_ring_.clear();
  }
}

void ControllerBridge::AudioWriterLoop() {
  while (audio_running_.load()) {
    std::vector<uint8_t> job;
    {
      std::unique_lock<std::mutex> lock(audio_queue_mutex_);
      audio_queue_cv_.wait(lock, [this] {
        return !audio_queue_.empty() || !audio_running_.load();
      });
      if (!audio_running_.load()) break;
      job = std::move(audio_queue_.front());
      audio_queue_bytes_ -= job.size();
      audio_queue_.pop_front();
    }
    if (!audio_stdin_) {
      audio_running_ = false;
      break;
    }
    DWORD written = 0;
    if (!WriteFile(audio_stdin_, job.data(), static_cast<DWORD>(job.size()),
                   &written, nullptr) ||
        written != job.size()) {
      // Segnala il decoder morto: pushAudioFrame smette di accodare e Dart
      // riavvia il decoder audio alla sessione successiva.
      audio_running_ = false;
      break;
    }
  }
}

void ControllerBridge::AudioReaderLoop() {
  uint8_t chunk[4096];
  constexpr size_t kMaxRingBytes = 48000 * 4;  // ~1 s di PCM 16-bit stereo
  while (audio_running_.load()) {
    DWORD read = 0;
    if (!audio_stdout_) break;
    if (!ReadFile(audio_stdout_, chunk, sizeof(chunk), &read, nullptr) ||
        read == 0) {
      break;
    }
    std::lock_guard<std::mutex> lock(pcm_mutex_);
    pcm_ring_.insert(pcm_ring_.end(), chunk, chunk + read);
    // Se la riproduzione è indietro si scartano i campioni più vecchi (a
    // blocchi interi, per non disallineare i frame da 4 byte) invece di
    // accumulare secondi di ritardo.
    while (pcm_ring_.size() > kMaxRingBytes) {
      for (int i = 0; i < kAudioBlockBytes && !pcm_ring_.empty(); ++i) {
        pcm_ring_.pop_front();
      }
    }
  }
}

bool ControllerBridge::OpenWaveOut() {
  WAVEFORMATEX wfx{};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = 2;
  wfx.nSamplesPerSec = 48000;
  wfx.wBitsPerSample = 16;
  wfx.nBlockAlign = static_cast<WORD>(wfx.nChannels * wfx.wBitsPerSample / 8);
  wfx.nAvgBytesPerSec = wfx.nSamplesPerSec * wfx.nBlockAlign;
  wfx.cbSize = 0;
  if (waveOutOpen(&wave_out_, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL) !=
      MMSYSERR_NOERROR) {
    wave_out_ = nullptr;
    return false;
  }
  for (int i = 0; i < kAudioBlocks; ++i) {
    audio_blocks_[i].assign(kAudioBlockBytes, 0);
    std::memset(&audio_hdr_[i], 0, sizeof(WAVEHDR));
    audio_hdr_[i].lpData = reinterpret_cast<LPSTR>(audio_blocks_[i].data());
    audio_hdr_[i].dwBufferLength = kAudioBlockBytes;
    if (waveOutPrepareHeader(wave_out_, &audio_hdr_[i], sizeof(WAVEHDR)) !=
        MMSYSERR_NOERROR) {
      audio_prepared_[i] = false;
    } else {
      audio_prepared_[i] = true;
    }
    audio_in_use_[i] = false;
  }
  return true;
}

void ControllerBridge::CloseWaveOut() {
  if (!wave_out_) return;
  waveOutReset(wave_out_);
  for (int i = 0; i < kAudioBlocks; ++i) {
    if (audio_prepared_[i]) {
      waveOutUnprepareHeader(wave_out_, &audio_hdr_[i], sizeof(WAVEHDR));
      audio_prepared_[i] = false;
    }
    audio_in_use_[i] = false;
  }
  waveOutClose(wave_out_);
  wave_out_ = nullptr;
}

void ControllerBridge::AudioPlayLoop() {
  bool playing = false;
  while (audio_running_.load()) {
    bool wrote = false;
    if (wave_out_) {
      for (int i = 0; i < kAudioBlocks; ++i) {
        if (audio_in_use_[i] && (audio_hdr_[i].dwFlags & WHDR_DONE)) {
          if (audio_prepared_[i]) {
            waveOutUnprepareHeader(wave_out_, &audio_hdr_[i], sizeof(WAVEHDR));
            audio_prepared_[i] = false;
          }
          audio_in_use_[i] = false;
        }
      }
      for (int i = 0; i < kAudioBlocks; ++i) {
        if (audio_in_use_[i]) continue;
        std::vector<uint8_t> block;
        {
          std::lock_guard<std::mutex> lock(pcm_mutex_);
          const size_t need = kAudioBlockBytes;
          // Precarica 60 ms all'avvio, poi basta un blocco per continuare.
          const size_t threshold = playing ? need : need * 3;
          if (pcm_ring_.size() >= threshold) {
            block.resize(need);
            for (size_t k = 0; k < need; ++k) {
              block[k] = pcm_ring_.front();
              pcm_ring_.pop_front();
            }
          }
        }
        if (block.empty()) break;
        playing = true;
        audio_blocks_[i] = block;
        if (!audio_prepared_[i]) {
          std::memset(&audio_hdr_[i], 0, sizeof(WAVEHDR));
          audio_hdr_[i].lpData = reinterpret_cast<LPSTR>(audio_blocks_[i].data());
          audio_hdr_[i].dwBufferLength = kAudioBlockBytes;
          if (waveOutPrepareHeader(wave_out_, &audio_hdr_[i], sizeof(WAVEHDR)) !=
              MMSYSERR_NOERROR) {
            continue;
          }
          audio_prepared_[i] = true;
        }
        if (waveOutWrite(wave_out_, &audio_hdr_[i], sizeof(WAVEHDR)) ==
            MMSYSERR_NOERROR) {
          audio_in_use_[i] = true;
          wrote = true;
        }
      }
    }
    if (!wrote) Sleep(3);
  }
}

// ---------------------------------------------------------------------------
// Overlay e input
// ---------------------------------------------------------------------------

namespace {
// La vista Flutter è una finestra figlia della finestra principale e presenta
// i frame con uno swapchain DXGI flip-model. Senza WS_CLIPSIBLINGS la sua
// presentazione copre i fratelli sovrapposti (il nostro overlay video): il
// video sfarfalla a ogni ridisegno della UI (stesso accorgimento usato da
// Moonfin per i sibling delle view Flutter su Windows). Il padre deve avere
// WS_CLIPCHILDREN per non cancellare l'area dei figli.
void ApplyClipStyles(HWND parent, HWND overlay) {
  if (!parent) return;
  const LONG_PTR ps = GetWindowLongPtrW(parent, GWL_STYLE);
  if ((ps & WS_CLIPCHILDREN) == 0) {
    SetWindowLongPtrW(parent, GWL_STYLE, ps | WS_CLIPCHILDREN);
  }
  for (HWND child = GetWindow(parent, GW_CHILD); child;
       child = GetWindow(child, GW_HWNDNEXT)) {
    if (child == overlay) continue;
    const LONG_PTR cs = GetWindowLongPtrW(child, GWL_STYLE);
    if ((cs & WS_CLIPSIBLINGS) == 0) {
      SetWindowLongPtrW(child, GWL_STYLE, cs | WS_CLIPSIBLINGS);
    }
  }
}
}  // namespace

bool ControllerBridge::CreateOverlay() {
  if (overlay_) return true;
  if (!parent_) return false;
  static bool registered = false;
  if (!registered) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = &ControllerBridge::OverlayWndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    wc.lpszClassName = kOverlayClass;
    RegisterClassW(&wc);
    registered = true;
  }
  ApplyClipStyles(parent_, nullptr);
  overlay_ = CreateWindowExW(
      0, kOverlayClass, L"", WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN |
                                 WS_CLIPSIBLINGS | WS_TABSTOP,
      0, 0, 100, 100, parent_, nullptr, GetModuleHandleW(nullptr), this);
  if (!overlay_) return false;
  LayoutOverlay();
  SetFocus(overlay_);
  DragAcceptFiles(overlay_, TRUE);
  return true;
}

void ControllerBridge::ReleaseBackBuffer() {
  if (back_dc_) {
    if (back_old_) SelectObject(back_dc_, back_old_);
    DeleteDC(back_dc_);
  }
  if (back_bmp_) DeleteObject(back_bmp_);
  back_dc_ = nullptr;
  back_bmp_ = nullptr;
  back_old_ = nullptr;
  back_w_ = 0;
  back_h_ = 0;
}

void ControllerBridge::DestroyOverlay() {
  ReleaseBackBuffer();
  if (!overlay_) return;
  HWND hwnd = overlay_;
  overlay_ = nullptr;
  if (GetCapture() == hwnd) ReleaseCapture();
  DestroyWindow(hwnd);
  if (parent_) {
    // Ridà il focus alla UI Flutter quando la sessione finisce.
    HWND child = GetWindow(parent_, GW_CHILD);
    while (child) {
      if (child != hwnd && IsWindowVisible(child)) {
        SetFocus(child);
        break;
      }
      child = GetWindow(child, GW_HWNDNEXT);
    }
  }
}

void ControllerBridge::LayoutOverlay() {
  if (!overlay_ || !parent_) return;
  ApplyClipStyles(parent_, overlay_);
  RECT rc{};
  GetClientRect(parent_, &rc);
  if (panel_width_ < 0) {
    ShowWindow(overlay_, SW_HIDE);
    return;
  }
  // Il video resta visibile accanto al pannello, mai più stretto di un terzo.
  const int full = (std::max)(1L, rc.right - rc.left);
  const int w = (std::max)(full - panel_width_, (std::max)(1, full / 3));
  const int h = (std::max)(1L, rc.bottom - rc.top);
  SetWindowPos(overlay_, HWND_TOP, 0, 0, w, h,
               SWP_NOACTIVATE |
                   (session_active_.load() ? SWP_SHOWWINDOW : 0u));
  InvalidateRect(overlay_, nullptr, FALSE);
}

void ControllerBridge::OnParentResized() { LayoutOverlay(); }

void ControllerBridge::FocusOverlay() {
  if (overlay_) SetFocus(overlay_);
}

LRESULT CALLBACK ControllerBridge::OverlayWndProc(HWND hwnd, UINT msg,
                                                  WPARAM wp, LPARAM lp) {
  ControllerBridge* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = static_cast<ControllerBridge*>(cs->lpCreateParams);
    if (self) {
      SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(self));
      self->overlay_ = hwnd;
    }
  } else {
    self = reinterpret_cast<ControllerBridge*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (msg == WM_NCDESTROY && self) {
    if (self->overlay_ == hwnd) self->overlay_ = nullptr;
  }
  if (self) return self->HandleOverlayMessage(hwnd, msg, wp, lp);
  return DefWindowProcW(hwnd, msg, wp, lp);
}

void ControllerBridge::MapToNorm(int x, int y, int* nx, int* ny) const {
  int cw = 1;
  int ch = 1;
  if (overlay_) {
    RECT rc{};
    GetClientRect(overlay_, &rc);
    cw = (std::max)(1L, rc.right - rc.left);
    ch = (std::max)(1L, rc.bottom - rc.top);
  }
  const int vw = frame_w_.load();
  const int vh = frame_h_.load();
  int dx = 0;
  int dy = 0;
  int dw = cw;
  int dh = ch;
  if (vw > 0 && vh > 0) {
    const double scale = (std::min)(static_cast<double>(cw) / vw,
                                    static_cast<double>(ch) / vh);
    dw = static_cast<int>(vw * scale);
    dh = static_cast<int>(vh * scale);
    if (dw < 1) dw = 1;
    if (dh < 1) dh = 1;
    dx = (cw - dw) / 2;
    dy = (ch - dh) / 2;
  }
  double fx = static_cast<double>(x - dx) / static_cast<double>(dw);
  double fy = static_cast<double>(y - dy) / static_cast<double>(dh);
  fx = (std::max)(0.0, (std::min)(1.0, fx));
  fy = (std::max)(0.0, (std::min)(1.0, fy));
  *nx = static_cast<int>(fx * 65535.0 + 0.5);
  *ny = static_cast<int>(fy * 65535.0 + 0.5);
}

void ControllerBridge::SendInputEvent(int kind, int x_norm, int y_norm,
                                      int code, int modifiers) {
  if (!channel_) return;
  flutter::EncodableMap map;
  map[flutter::EncodableValue("kind")] = flutter::EncodableValue(kind);
  map[flutter::EncodableValue("x")] = flutter::EncodableValue(x_norm);
  map[flutter::EncodableValue("y")] = flutter::EncodableValue(y_norm);
  map[flutter::EncodableValue("code")] = flutter::EncodableValue(code);
  map[flutter::EncodableValue("modifiers")] =
      flutter::EncodableValue(modifiers);
  channel_->InvokeMethod(
      "onInput", std::make_unique<flutter::EncodableValue>(std::move(map)));
}

void ControllerBridge::SendTextEvent(const std::wstring& text) {
  if (!channel_ || text.empty()) return;
  const int len = WideCharToMultiByte(CP_UTF8, 0, text.data(),
                                      static_cast<int>(text.size()), nullptr, 0,
                                      nullptr, nullptr);
  if (len <= 0) return;
  std::string utf8(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      &utf8[0], len, nullptr, nullptr);
  flutter::EncodableMap map;
  map[flutter::EncodableValue("kind")] = flutter::EncodableValue(7);
  map[flutter::EncodableValue("x")] = flutter::EncodableValue(0);
  map[flutter::EncodableValue("y")] = flutter::EncodableValue(0);
  map[flutter::EncodableValue("code")] = flutter::EncodableValue(0);
  map[flutter::EncodableValue("modifiers")] = flutter::EncodableValue(0);
  map[flutter::EncodableValue("text")] = flutter::EncodableValue(utf8);
  channel_->InvokeMethod(
      "onInput", std::make_unique<flutter::EncodableValue>(std::move(map)));
}

void ControllerBridge::SendMouseButton(int kind, int button, int client_x,
                                       int client_y) {
  int nx = 0;
  int ny = 0;
  MapToNorm(client_x, client_y, &nx, &ny);
  if (kind == 1) {
    last_norm_x_ = nx;
    last_norm_y_ = ny;
  }
  SendInputEvent(kind, nx, ny, button, 0);
}

void ControllerBridge::ReleaseKeysAndButtons() {
  for (int vk : keys_down_) {
    SendInputEvent(6, 0, 0, vk, 0);
  }
  keys_down_.clear();
  if (left_down_) SendInputEvent(3, last_norm_x_, last_norm_y_, 1, 0);
  if (right_down_) SendInputEvent(3, last_norm_x_, last_norm_y_, 2, 0);
  if (middle_down_) SendInputEvent(3, last_norm_x_, last_norm_y_, 3, 0);
  left_down_ = false;
  right_down_ = false;
  middle_down_ = false;
  if (overlay_ && GetCapture() == overlay_) ReleaseCapture();
}

LRESULT ControllerBridge::HandleOverlayMessage(HWND hwnd, UINT msg, WPARAM wp,
                                               LPARAM lp) {
  switch (msg) {
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC hdc = BeginPaint(hwnd, &ps);
      if (gpu_view_ && !gpu_view_->failed()) {
        PushHudToGpu();
      } else {
        PaintOverlay(hdc);
      }
      EndPaint(hwnd, &ps);
      return 0;
    }
    case kMsgRedraw:
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    case WM_MOUSEMOVE: {
      if (IsPointOverUi(GET_X_LPARAM(lp), GET_Y_LPARAM(lp))) return 0;
      int nx = 0;
      int ny = 0;
      MapToNorm(GET_X_LPARAM(lp), GET_Y_LPARAM(lp), &nx, &ny);
      if (nx != last_norm_x_ || ny != last_norm_y_ ||
          left_down_ || right_down_ || middle_down_) {
        last_norm_x_ = nx;
        last_norm_y_ = ny;
        SendInputEvent(1, nx, ny, 0, 0);
      }
      return 0;
    }
    case WM_LBUTTONDOWN:
      SetFocus(hwnd);
      if (HandleBarClick(GET_X_LPARAM(lp), GET_Y_LPARAM(lp))) {
        bar_swallow_up_ = true;
        return 0;
      }
      SetCapture(hwnd);
      left_down_ = true;
      SendMouseButton(2, 1, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      return 0;
    case WM_RBUTTONDOWN:
      SetFocus(hwnd);
      if (IsPointOverUi(GET_X_LPARAM(lp), GET_Y_LPARAM(lp))) return 0;
      SetCapture(hwnd);
      right_down_ = true;
      SendMouseButton(2, 2, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      return 0;
    case WM_MBUTTONDOWN:
      SetFocus(hwnd);
      if (IsPointOverUi(GET_X_LPARAM(lp), GET_Y_LPARAM(lp))) return 0;
      SetCapture(hwnd);
      middle_down_ = true;
      SendMouseButton(2, 3, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      return 0;
    case WM_LBUTTONUP:
      if (bar_swallow_up_) {
        bar_swallow_up_ = false;
        return 0;
      }
      left_down_ = false;
      SendMouseButton(3, 1, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      if (!right_down_ && !middle_down_ && GetCapture() == hwnd) {
        ReleaseCapture();
      }
      return 0;
    case WM_RBUTTONUP:
      if (bar_swallow_up_) {
        bar_swallow_up_ = false;
        return 0;
      }
      right_down_ = false;
      SendMouseButton(3, 2, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      if (!left_down_ && !middle_down_ && GetCapture() == hwnd) {
        ReleaseCapture();
      }
      return 0;
    case WM_MBUTTONUP:
      if (bar_swallow_up_) {
        bar_swallow_up_ = false;
        return 0;
      }
      middle_down_ = false;
      SendMouseButton(3, 3, GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      if (!left_down_ && !right_down_ && GetCapture() == hwnd) {
        ReleaseCapture();
      }
      return 0;
    case WM_MOUSEWHEEL: {
      POINT wp_pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      ScreenToClient(hwnd, &wp_pt);
      if (IsPointOverUi(wp_pt.x, wp_pt.y)) return 0;
      const int delta = GET_WHEEL_DELTA_WPARAM(wp);
      SendInputEvent(4, last_norm_x_, last_norm_y_, delta, 0);
      return 0;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN: {
      const int vk = static_cast<int>(wp & 0xFF);
      // Ctrl+Alt+Q chiude la sessione (e rilascia i tasti già inoltrati,
      // altrimenti sul PC remoto resterebbero premuti).
      if (vk == 'Q' && (GetKeyState(VK_CONTROL) & 0x8000) &&
          (GetKeyState(VK_MENU) & 0x8000)) {
        ReleaseKeysAndButtons();
        if (channel_) {
          channel_->InvokeMethod("onDisconnectRequested", nullptr);
        }
        return 0;
      }
      if (std::find(keys_down_.begin(), keys_down_.end(), vk) ==
          keys_down_.end()) {
        keys_down_.push_back(vk);
      }
      SendInputEvent(5, 0, 0, vk, 0);
      return 0;
    }
    case WM_CHAR: {
      // I tasti fisici sono già inoltrati come KeyDown/KeyUp con il codice
      // VK: inviare anche WM_CHAR come TextUtf8 duplicava ogni carattere
      // (es. "aa" per una sola pressione). Il testo Unicode resta riservato
      // al campo di testo del telefono (kind 7).
      return 0;
    }
    case WM_KEYUP:
    case WM_SYSKEYUP: {
      const int vk = static_cast<int>(wp & 0xFF);
      keys_down_.erase(
          std::remove(keys_down_.begin(), keys_down_.end(), vk),
          keys_down_.end());
      SendInputEvent(6, 0, 0, vk, 0);
      return 0;
    }
    case WM_DROPFILES: {
      // File trascinati sul video: Dart li manda all'altro dispositivo.
      const HDROP drop = reinterpret_cast<HDROP>(wp);
      flutter::EncodableList paths;
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; ++i) {
        std::wstring path(DragQueryFileW(drop, i, nullptr, 0), L'\0');
        DragQueryFileW(drop, i, path.data(),
                       static_cast<UINT>(path.size()) + 1);
        const int len = WideCharToMultiByte(
            CP_UTF8, 0, path.data(), static_cast<int>(path.size()), nullptr, 0,
            nullptr, nullptr);
        std::string utf8(static_cast<size_t>(len), '\0');
        WideCharToMultiByte(CP_UTF8, 0, path.data(),
                            static_cast<int>(path.size()), utf8.data(), len,
                            nullptr, nullptr);
        if (!utf8.empty()) paths.push_back(flutter::EncodableValue(utf8));
      }
      DragFinish(drop);
      if (channel_ && !paths.empty()) {
        channel_->InvokeMethod(
            "onFilesDropped",
            std::make_unique<flutter::EncodableValue>(std::move(paths)));
      }
      return 0;
    }
    case WM_KILLFOCUS:
      ReleaseKeysAndButtons();
      return 0;
    case WM_CAPTURECHANGED:
      if (left_down_ || right_down_ || middle_down_) {
        ReleaseKeysAndButtons();
      }
      return 0;
    case WM_SIZE:
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    default:
      return DefWindowProcW(hwnd, msg, wp, lp);
  }
}

void ControllerBridge::PaintOverlay(HDC hdc) {
  RECT rc{};
  GetClientRect(overlay_, &rc);
  const int cw = (std::max)(1L, rc.right - rc.left);
  const int ch = (std::max)(1L, rc.bottom - rc.top);
  // Doppio buffer: disegna tutto su un bitmap in memoria e copia sul
  // finestra in una sola BitBlt. Senza questo si vedeva lo sfarfallio
  // (prima il nero, poi il video, poi la barra).
  HDC target = hdc;
  if (cw > 0 && ch > 0) {
    if (!back_dc_ || !back_bmp_ || back_w_ != cw || back_h_ != ch) {
      ReleaseBackBuffer();
      back_dc_ = CreateCompatibleDC(hdc);
      if (back_dc_) {
        back_bmp_ = CreateCompatibleBitmap(hdc, cw, ch);
        if (back_bmp_) {
          back_old_ = SelectObject(back_dc_, back_bmp_);
          back_w_ = cw;
          back_h_ = ch;
        } else {
          DeleteDC(back_dc_);
          back_dc_ = nullptr;
        }
      }
    }
    if (back_dc_) hdc = back_dc_;
  }
  HBRUSH black = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  FillRect(hdc, &rc, black);

  int vw = 0;
  int vh = 0;
  bool drawn = false;
  bool new_presented = false;
  {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    vw = frame_w_.load();
    vh = frame_h_.load();
    if (has_frame_ && vw > 0 && vh > 0 &&
        latest_frame_.size() ==
            static_cast<size_t>(vw) * static_cast<size_t>(vh) * 4) {
      const double scale = (std::min)(static_cast<double>(cw) / vw,
                                      static_cast<double>(ch) / vh);
      int dw = static_cast<int>(vw * scale);
      int dh = static_cast<int>(vh * scale);
      if (dw < 1) dw = 1;
      if (dh < 1) dh = 1;
      const int dx = (cw - dw) / 2;
      const int dy = (ch - dh) / 2;
      BITMAPINFO bmi{};
      bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
      bmi.bmiHeader.biWidth = vw;
      bmi.bmiHeader.biHeight = -vh;  // top-down
      bmi.bmiHeader.biPlanes = 1;
      bmi.bmiHeader.biBitCount = 32;
      bmi.bmiHeader.biCompression = BI_RGB;
      SetStretchBltMode(hdc, COLORONCOLOR);
      StretchDIBits(hdc, dx, dy, dw, dh, 0, 0, vw, vh, latest_frame_.data(),
                    &bmi, DIB_RGB_COLORS, SRCCOPY);
      drawn = true;
      if (frame_serial_ != presented_serial_) {
        presented_serial_ = frame_serial_;
        new_presented = true;
      }
    }
  }
  if (new_presented) presented_frames_++;

  SetBkMode(hdc, TRANSPARENT);
  DrawHud(hdc, cw, ch, drawn, vw, vh);

  if (hdc != target) {
    BitBlt(target, 0, 0, cw, ch, hdc, 0, 0, SRCCOPY);
  }
}

void ControllerBridge::DrawHud(HDC hdc, int cw, int ch, bool drawn, int vw,
                               int vh) {

  // ---- Barra in alto: badge connessione + codec, statistiche, impostazioni,
  // nascondi e "Chiudi" (come la barra dell'app telefono). ----
  {
    BarLayout L = ComputeBarLayout(hdc, cw, ch);
    std::wstring badge;
    std::wstring codec;
    int level = 0;
    double fps = 0, rtt = 0, mbps = 0, lat = 0, drop = 0;
    int tfps = 60, tkbps = 8000;
    {
      std::lock_guard<std::mutex> lock(hud_mutex_);
      badge = hud_badge_;
      codec = hud_codec_;
      level = hud_level_;
      fps = hud_fps_;
      rtt = hud_rtt_ms_;
      mbps = hud_bitrate_mbps_;
      lat = hud_latency_ms_;
      drop = hud_drop_;
      tfps = hud_target_fps_;
      tkbps = hud_target_kbps_;
    }
    BarFonts f = CreateBarFonts();
    HGDIOBJ old_bar_font = SelectObject(hdc, f.chip);
    if (L.has_bar) {
      FillRoundedRect(hdc, L.bar, 16, RGB(18, 20, 26), RGB(52, 58, 68));
      // Chip badge con pallino di stato.
      FillRoundedRect(hdc, L.chip, 10, RGB(33, 37, 46), RGB(33, 37, 46));
      const int dot_cx = L.chip.left + 15;
      const int dot_cy = (L.chip.top + L.chip.bottom) / 2;
      HBRUSH dot = CreateSolidBrush(HudLevelColor(level));
      HGDIOBJ ob = SelectObject(hdc, dot);
      HGDIOBJ op = SelectObject(hdc, GetStockObject(NULL_PEN));
      Ellipse(hdc, dot_cx - 4, dot_cy - 4, dot_cx + 4, dot_cy + 4);
      SelectObject(hdc, ob);
      SelectObject(hdc, op);
      DeleteObject(dot);
      std::wstring badge_text = badge;
      if (!codec.empty()) badge_text += L" \u00B7 " + codec;
      RECT cr{L.chip.left + 25, L.chip.top, L.chip.right - 6,
              L.chip.bottom};
      SelectObject(hdc, f.chip);
      SetTextColor(hdc, RGB(235, 238, 242));
      DrawTextW(hdc, badge_text.c_str(), -1, &cr,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX |
                    DT_END_ELLIPSIS);
      // Statistiche.
      wchar_t stats[160];
      if (hud_expanded_) {
        swprintf_s(stats, L"%.1f Mbps \u00B7 RX %.0f/s \u00B7 drop %.0f/s \u00B7 %.0f ms",
                   mbps, fps, drop, rtt);
      } else {
        swprintf_s(stats, L"%.0f fps \u00B7 %.0f ms", fps, rtt);
      }
      RECT sr = L.stats;
      SelectObject(hdc, f.stats);
      SetTextColor(hdc, RGB(160, 168, 180));
      DrawTextW(hdc, stats, -1, &sr,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX |
                    DT_END_ELLIPSIS);
      // Pulsanti tondi: impostazioni (ingranaggio) e nascondi (freccia su).
      auto draw_icon_btn = [&](const RECT& r, wchar_t glyph) {
        FillRoundedRect(hdc, r, 10, RGB(28, 31, 39), RGB(52, 58, 68));
        RECT ir = r;
        SelectObject(hdc, f.icons);
        SetTextColor(hdc, RGB(230, 234, 240));
        const std::wstring g(1, glyph);
        DrawTextW(hdc, g.c_str(), -1, &ir,
                  DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      };
      FillRoundedRect(hdc, L.btn_tools, 10, RGB(38, 48, 20), RGB(92, 116, 40));
      RECT tlr = L.btn_tools;
      SelectObject(hdc, f.btn);
      SetTextColor(hdc, RGB(200, 247, 81));
      DrawTextW(hdc, label_tools_.c_str(), -1, &tlr,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      if (hud_alert_) {
        // Messaggio o file in attesa nel pannello.
        HBRUSH red = CreateSolidBrush(RGB(255, 95, 95));
        HGDIOBJ rb = SelectObject(hdc, red);
        HGDIOBJ rp = SelectObject(hdc, GetStockObject(NULL_PEN));
        Ellipse(hdc, tlr.right - 11, tlr.top + 3, tlr.right - 2, tlr.top + 12);
        SelectObject(hdc, rb);
        SelectObject(hdc, rp);
        DeleteObject(red);
      }
      draw_icon_btn(L.btn_settings, static_cast<wchar_t>(0xE713));
      draw_icon_btn(L.btn_hide, static_cast<wchar_t>(0xE70E));
      // Pulsante rosso "Chiudi" sessione.
      FillRoundedRect(hdc, L.btn_close, 10, RGB(64, 24, 28), RGB(128, 48, 56));
      RECT clr = L.btn_close;
      SelectObject(hdc, f.btn);
      SetTextColor(hdc, RGB(252, 165, 165));
      DrawTextW(hdc, label_close_.c_str(), -1, &clr,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      // Pannello impostazioni/sessione.
      if (L.panel_open) {
        FillRoundedRect(hdc, L.panel, 12, RGB(18, 20, 26), RGB(52, 58, 68));
        wchar_t lines[6][128];
        swprintf_s(lines[0], L"Codec       %s",
                   codec.empty() ? L"-" : codec.c_str());
        swprintf_s(lines[1], L"Bitrate     %.1f / %.1f Mbps", mbps,
                   tkbps / 1000.0);
        swprintf_s(lines[2], L"FPS         %.0f / %d", fps, tfps);
        swprintf_s(lines[3], L"RTT         %.0f ms", rtt);
        swprintf_s(lines[4], L"%-11.24s %.0f ms", label_latency_.c_str(), lat);
        swprintf_s(lines[5], L"Ctrl+Alt+Q  %.60s",
                   label_close_session_.c_str());
        SelectObject(hdc, f.stats);
        for (int i = 0; i < 6; ++i) {
          RECT lr{L.panel.left + 16, L.panel.top + 12 + i * 18,
                  L.panel.right - 12, L.panel.top + 12 + i * 18 + 18};
          SetTextColor(hdc, i == 5 ? RGB(130, 138, 150) : RGB(220, 225, 232));
          DrawTextW(hdc, lines[i], -1, &lr,
                    DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        }
      }
    } else if (L.show_button) {
      FillRoundedRect(hdc, L.show_btn, 12, RGB(18, 20, 26), RGB(52, 58, 68));
      RECT ir = L.show_btn;
      SelectObject(hdc, f.icons);
      SetTextColor(hdc, RGB(235, 238, 242));
      const std::wstring down(1, static_cast<wchar_t>(0xE70D));
      DrawTextW(hdc, down.c_str(), -1, &ir,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    }
    SelectObject(hdc, old_bar_font);
    DeleteBarFonts(f);
  }

  SetTextColor(hdc, RGB(230, 230, 230));
  HGDIOBJ old_font = SelectObject(hdc, GetStockObject(DEFAULT_GUI_FONT));
  std::wstring hint;
  if (drawn) {
    hint = L"Ctrl+Alt+Q: " + label_close_session_ + L"   ";
    hint += std::to_wstring(vw) + L"x" + std::to_wstring(vh);
  } else {
    hint = label_waiting_;
  }
  RECT tr{0, 0, cw, ch};
  tr.left += 14;
  tr.top = tr.bottom - 34;
  tr.bottom -= 10;
  RECT calc = tr;
  DrawTextW(hdc, hint.c_str(), -1, &calc,
            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_CALCRECT);
  RECT bg = calc;
  bg.left -= 8;
  bg.right += 8;
  bg.top -= 5;
  bg.bottom += 5;
  HBRUSH box = CreateSolidBrush(RGB(18, 18, 22));
  FillRect(hdc, &bg, box);
  DeleteObject(box);
  DrawTextW(hdc, hint.c_str(), -1, &tr,
            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  SelectObject(hdc, old_font);
}
