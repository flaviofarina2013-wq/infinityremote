#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "audio_pipeline.h"
#include "controller_bridge.h"
#include "remote_host_bridge.h"
#include "video_pipeline.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  struct PendingVideoFrame {
    std::vector<uint8_t> data;
    bool keyframe = false;
    int width = 0;
    int height = 0;
    int64_t pts_us = 0;
    int bitrate_kbps = 0;
  };

  struct PendingAudioFrame {
    std::vector<uint8_t> data;
    int64_t pts_us = 0;
  };

  void HandleAudioCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void DispatchAudioFrame(const PendingAudioFrame& frame);
  void DrainPendingAudioFrames();

  void HandleVideoCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void DispatchVideoFrame(const PendingVideoFrame& frame);
  void DrainPendingVideoFrames();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native DXGI/GDI capture + SendInput + Clipboard bridge.
  std::unique_ptr<RemoteHostBridge> host_bridge_;

  // Controller PC: finestra video remota + decoder/audio nativi + input.
  std::unique_ptr<ControllerBridge> controller_bridge_;

  // Cattura + encoding video nativo (frame codificati verso Dart).
  std::unique_ptr<VideoPipeline> video_pipeline_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      video_channel_;
  // Audio loopback del PC codificato in AAC (frame ADTS verso Dart).
  std::unique_ptr<AudioPipeline> audio_pipeline_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      audio_channel_;
  static constexpr UINT kVideoFrameMessage = WM_APP + 0x51;
  static constexpr UINT kAudioFrameMessage = WM_APP + 0x52;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
