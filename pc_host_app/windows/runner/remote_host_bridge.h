#ifndef REMOTE_HOST_BRIDGE_H_
#define REMOTE_HOST_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <d3d11.h>
#include <dxgi1_2.h>
#include <windows.h>

#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class RemoteHostBridge {
 public:
  explicit RemoteHostBridge(flutter::BinaryMessenger* messenger);
  ~RemoteHostBridge();

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool InitDxgi();
  void ReleaseDxgi();
  bool CaptureDxgiFrame(std::vector<uint8_t>& out_bgra, int& width, int& height);
  bool CaptureGdiFrame(std::vector<uint8_t>& out_bgra, int& width, int& height);

  struct InputJob {
    int kind = 0;
    int x_norm = 0;
    int y_norm = 0;
    int code = 0;
    int modifiers = 0;
    std::string text;
  };

  void InputLoop();
  void InjectInput(int kind, int x_norm, int y_norm, int code, int modifiers,
                   const std::string& text);
  void ReleaseAllInput();
  void SendKeyEvent(WORD vk, bool key_up);
  void MapPointer(int x_norm, int y_norm, LONG* x, LONG* y);
  std::string GetClipboardUtf8();
  void SetClipboardUtf8(const std::string& text);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::mutex capture_mutex_;

  // L'input remoto gira fuori dal platform thread di Flutter: SendInput può
  // bloccarsi se il desktop non è pronto (UAC, blocco schermo) e fermerebbe
  // anche lo streaming. Il thread conserva i tasti premuti per rilasciarli
  // quando la sessione finisce o il controller sparisce.
  std::thread input_thread_;
  std::mutex input_queue_mutex_;
  std::condition_variable input_cv_;
  std::deque<InputJob> input_queue_;
  bool input_stop_ = false;
  std::mutex input_state_mutex_;
  std::vector<WORD> keys_down_;
  unsigned mouse_buttons_down_ = 0;
  // Schermo mostrato al controller (vuoto = principale), riletto due volte al
  // secondo: risoluzione e disposizione possono cambiare.
  std::wstring input_monitor_;
  RECT input_area_{};
  RECT input_desk_{};
  ULONGLONG input_area_ms_ = 0;

  ID3D11Device* d3d_device_ = nullptr;
  ID3D11DeviceContext* d3d_context_ = nullptr;
  IDXGIOutputDuplication* dxgi_dupl_ = nullptr;
  ID3D11Texture2D* staging_tex_ = nullptr;
  int dxgi_width_ = 0;
  int dxgi_height_ = 0;
  int out_width_ = 0;
  int out_height_ = 0;
  std::vector<uint8_t> frame_buffer_;
};

#endif  // REMOTE_HOST_BRIDGE_H_
