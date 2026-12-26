#include "flutter_window.h"

#include <cstdio>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  host_bridge_ = std::make_unique<RemoteHostBridge>(
      flutter_controller_->engine()->messenger());
  controller_bridge_ = std::make_unique<ControllerBridge>(
      flutter_controller_->engine()->messenger(), GetHandle());

  auto* messenger = flutter_controller_->engine()->messenger();
  system_tools_ = std::make_unique<SystemTools>(messenger, GetHandle());
  video_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.remotecontrol/video_pipeline",
          &flutter::StandardMethodCodec::GetInstance());

  // Il sink viene chiamato dal thread lettore dell'encoder. I method channel
  // Flutter devono essere invocati sul platform thread: passiamo il frame alla
  // finestra con PostMessage e lo consegniamo da li'.
  video_pipeline_ = std::make_unique<VideoPipeline>(
      [this](std::vector<uint8_t>&& payload, bool keyframe, int width,
             int height, int64_t pts_us) {
        if (!video_frame_policy_.Accept(keyframe)) {
          video_frames_dropped_++;
          if (video_frame_policy_.ConsumeKeyframeRequest()) {
            PostMessage(GetHandle(), kVideoBacklogMessage, 0, 0);
          }
          return;
        }
        auto* pending = new PendingVideoFrame();
        pending->data = std::move(payload);
        pending->keyframe = keyframe;
        pending->width = width;
        pending->height = height;
        pending->pts_us = pts_us;
        pending->bitrate_kbps =
            video_pipeline_ ? video_pipeline_->ActiveBitrateKbps() : 0;
        pending->stream_id = video_stream_id_.load();
        if (!PostMessage(GetHandle(), kVideoFrameMessage, 0,
                         reinterpret_cast<LPARAM>(pending))) {
          fprintf(stderr, "[PIPE] PostMessage frame fallita (errore %lu)\n",
                  static_cast<unsigned long>(GetLastError()));
          delete pending;
        } else {
          video_frames_posted_++;
          video_frame_policy_.SetPending(video_frame_policy_.pending() + 1);
        }
      });

  video_pipeline_->SetCodecFailedHandler([this](int codec) {
    PostMessage(GetHandle(), kVideoCodecFailedMessage,
                static_cast<WPARAM>(codec), video_stream_id_.load());
  });

  video_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { this->HandleVideoCall(call, std::move(result)); });

  audio_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.remotecontrol/audio_pipeline",
          &flutter::StandardMethodCodec::GetInstance());
  audio_pipeline_ = std::make_unique<AudioPipeline>(
      [this](std::vector<uint8_t>&& payload, int64_t pts_us) {
        auto* pending = new PendingAudioFrame();
        pending->data = std::move(payload);
        pending->pts_us = pts_us;
        pending->stream_id = audio_stream_id_.load();
        if (!PostMessage(GetHandle(), kAudioFrameMessage, 0,
                         reinterpret_cast<LPARAM>(pending))) {
          delete pending;
        }
      });
  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { this->HandleAudioCall(call, std::move(result)); });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Avviata con Windows: parte nascosta, resta l'icona vicino all'orologio.
  const bool hidden = wcsstr(GetCommandLineW(), L" --tray") != nullptr;
  flutter_controller_->engine()->SetNextFrameCallback([this, hidden]() {
    if (!hidden) this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (video_pipeline_) {
    video_pipeline_->Stop();
    video_pipeline_.reset();
  }
  if (audio_pipeline_) {
    audio_pipeline_->Stop();
    audio_pipeline_.reset();
  }
  DrainPendingVideoFrames();
  DrainPendingAudioFrames();
  video_channel_.reset();
  audio_channel_.reset();
  system_tools_.reset();
  controller_bridge_.reset();
  host_bridge_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::HandleVideoCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (!video_pipeline_) {
    result->Error("NO_PIPELINE", "Pipeline video non inizializzata");
    return;
  }

  auto get_int = [&call](const char* key, int def_val) -> int {
    const auto* args =
        std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) return def_val;
    auto it = args->find(flutter::EncodableValue(key));
    if (it == args->end()) return def_val;
    if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
    if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
      return static_cast<int>(*v64);
    }
    return def_val;
  };

  if (method == "start") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    std::string ffmpeg;
    if (args) {
      auto it = args->find(flutter::EncodableValue("ffmpegPath"));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          ffmpeg = *s;
        }
      }
    }
    std::string error;
    std::wstring monitor;
    if (args) {
      auto it = args->find(flutter::EncodableValue("monitor"));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          monitor.assign(s->begin(), s->end());
        }
      }
    }
    video_pipeline_->SetMonitor(monitor);
    video_stream_id_.store(get_int("streamId", 0));
    video_frame_policy_.Reset();
    video_frames_posted_ = 0;
    video_frames_dispatched_ = 0;
    video_frames_dropped_ = 0;
    const bool ok = video_pipeline_->Start(
        ffmpeg, get_int("codec", 1), get_int("bitrateKbps", 8000),
        get_int("fps", 60), get_int("maxWidth", 1920),
        get_int("maxHeight", 1080), &error);
    if (ok) {
      result->Success(flutter::EncodableValue(true));
    } else {
      video_stream_id_.store(0);
      result->Error("START_FAILED", error.empty() ? "avvio fallito" : error);
    }
    return;
  }
  if (method == "stop") {
    video_pipeline_->Stop();
    video_stream_id_.store(0);
    DrainPendingVideoFrames();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "isRunning") {
    result->Success(flutter::EncodableValue(video_pipeline_->running()));
    return;
  }
  if (method == "hasHevcEncoder") {
    result->Success(flutter::EncodableValue(HevcEncoderAvailable()));
    return;
  }
  if (method == "updateQueue") {
    video_pipeline_->UpdateQueueDepth(get_int("segments", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "updateRtt") {
    video_pipeline_->UpdateRtt(get_int("rttMs", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "requestKeyframe") {
    // Solo encoder: la cattura resta attiva (era un riavvio completo DXGI).
    video_pipeline_->RequestKeyframe();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "updateBitrate") {
    video_pipeline_->SetBitrate(get_int("bitrateKbps", 8000));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setFpsCap") {
    video_pipeline_->SetFpsCap(get_int("fps", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setTargetFps") {
    video_pipeline_->SetTargetFps(get_int("fps", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "noteKeyframe") {
    video_pipeline_->NoteKeyframe(get_int("bytes", 0));
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "getStats") {
    flutter::EncodableMap map;
    map[flutter::EncodableValue("posted")] =
        flutter::EncodableValue(video_frames_posted_.load());
    map[flutter::EncodableValue("dispatched")] =
        flutter::EncodableValue(video_frames_dispatched_.load());
    map[flutter::EncodableValue("dropped")] =
        flutter::EncodableValue(video_frames_dropped_.load());
    map[flutter::EncodableValue("pending")] =
        flutter::EncodableValue(video_frame_policy_.pending());
    map[flutter::EncodableValue("gdi")] = flutter::EncodableValue(
        video_pipeline_ && video_pipeline_->IsGdiCapture() ? 1 : 0);
    result->Success(flutter::EncodableValue(map));
    return;
  }
  result->NotImplemented();
}

void FlutterWindow::HandleAudioCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (!audio_pipeline_) {
    result->Error("NO_AUDIO", "Pipeline audio non inizializzata");
    return;
  }

  auto get_int = [&call](const char* key, int def_val) -> int {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) return def_val;
    auto it = args->find(flutter::EncodableValue(key));
    if (it == args->end()) return def_val;
    if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
    if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
      return static_cast<int>(*v64);
    }
    return def_val;
  };

  if (method == "start") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    std::string ffmpeg;
    if (args) {
      auto it = args->find(flutter::EncodableValue("ffmpegPath"));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          ffmpeg = *s;
        }
      }
    }
    std::string error;
    audio_stream_id_.store(get_int("streamId", 0));
    const bool ok =
        audio_pipeline_->Start(ffmpeg, get_int("bitrateKbps", 128), &error);
    if (ok) {
      result->Success(flutter::EncodableValue(true));
    } else {
      audio_stream_id_.store(0);
      result->Error("START_FAILED", error.empty() ? "avvio fallito" : error);
    }
    return;
  }
  if (method == "stop") {
    audio_pipeline_->Stop();
    audio_stream_id_.store(0);
    DrainPendingAudioFrames();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "isRunning") {
    result->Success(flutter::EncodableValue(audio_pipeline_->running()));
    return;
  }
  result->NotImplemented();
}

void FlutterWindow::DispatchAudioFrame(const PendingAudioFrame& frame) {
  if (!audio_channel_) return;
  flutter::EncodableMap map;
  map[flutter::EncodableValue("bytes")] =
      flutter::EncodableValue(frame.data);
  map[flutter::EncodableValue("ptsUs")] =
      flutter::EncodableValue(frame.pts_us);
  map[flutter::EncodableValue("streamId")] =
      flutter::EncodableValue(frame.stream_id);
  audio_channel_->InvokeMethod(
      "onEncodedAudioFrame",
      std::make_unique<flutter::EncodableValue>(std::move(map)));
}

void FlutterWindow::DrainPendingAudioFrames() {
  MSG msg;
  while (PeekMessage(&msg, GetHandle(), kAudioFrameMessage, kAudioFrameMessage,
                     PM_REMOVE)) {
    auto* pending = reinterpret_cast<PendingAudioFrame*>(msg.lParam);
    delete pending;
  }
}

void FlutterWindow::DispatchVideoFrame(const PendingVideoFrame& frame) {
  if (!video_channel_) return;
  flutter::EncodableMap map;
  map[flutter::EncodableValue("bytes")] =
      flutter::EncodableValue(frame.data);
  map[flutter::EncodableValue("keyframe")] =
      flutter::EncodableValue(frame.keyframe);
  map[flutter::EncodableValue("width")] =
      flutter::EncodableValue(frame.width);
  map[flutter::EncodableValue("height")] =
      flutter::EncodableValue(frame.height);
  map[flutter::EncodableValue("ptsUs")] =
      flutter::EncodableValue(frame.pts_us);
  map[flutter::EncodableValue("bitrateKbps")] =
      flutter::EncodableValue(frame.bitrate_kbps);
  map[flutter::EncodableValue("streamId")] =
      flutter::EncodableValue(frame.stream_id);
  video_channel_->InvokeMethod(
      "onEncodedFrame",
      std::make_unique<flutter::EncodableValue>(std::move(map)));
}

void FlutterWindow::DrainPendingVideoFrames() {
  MSG msg;
  while (PeekMessage(&msg, GetHandle(), kVideoFrameMessage, kVideoFrameMessage,
                     PM_REMOVE)) {
    auto* pending = reinterpret_cast<PendingVideoFrame*>(msg.lParam);
    delete pending;
  }
  video_frame_policy_.Reset();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (system_tools_) {
    LRESULT handled = 0;
    if (system_tools_->HandleMessage(message, wparam, lparam, &handled)) {
      return handled;
    }
  }
  if (message == kVideoFrameMessage) {
    auto* pending = reinterpret_cast<PendingVideoFrame*>(lparam);
    if (pending) {
      video_frame_policy_.SetPending(video_frame_policy_.pending() - 1);
      video_frames_dispatched_++;
      DispatchVideoFrame(*pending);
      delete pending;
    }
    return 0;
  }
  if (message == kVideoBacklogMessage) {
    if (video_pipeline_) video_pipeline_->RequestKeyframe();
    return 0;
  }
  if (message == kVideoCodecFailedMessage) {
    if (video_channel_ && static_cast<int>(lparam) == video_stream_id_.load()) {
      flutter::EncodableMap args;
      args[flutter::EncodableValue("codec")] =
          flutter::EncodableValue(static_cast<int>(wparam));
      args[flutter::EncodableValue("streamId")] =
          flutter::EncodableValue(static_cast<int>(lparam));
      video_channel_->InvokeMethod(
          "onCodecFailed", std::make_unique<flutter::EncodableValue>(args));
    }
    return 0;
  }
  if (message == kAudioFrameMessage) {
    auto* pending = reinterpret_cast<PendingAudioFrame*>(lparam);
    if (pending) {
      DispatchAudioFrame(*pending);
      delete pending;
    }
    return 0;
  }

  // Con la sessione di controllo attiva la finestra nativa del video copre
  // tutta l'area client: il focus resta a lei anche quando si torna
  // sull'app, altrimenti i tasti andrebbero alla UI Flutter sottostante.
  if (controller_bridge_ && controller_bridge_->IsOverlayVisible()) {
    if (message == WM_ACTIVATE) {
      if (LOWORD(wparam) != WA_INACTIVE) {
        controller_bridge_->FocusOverlay();
      }
      return 0;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      if (message == WM_SIZE && controller_bridge_) {
        controller_bridge_->OnParentResized();
      }
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  const LRESULT result =
      Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  if (message == WM_SIZE && controller_bridge_) {
    controller_bridge_->OnParentResized();
  }
  return result;
}
