#ifndef REMOTE_HOST_BRIDGE_H_
#define REMOTE_HOST_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <d3d11.h>
#include <dxgi1_2.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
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

  void InjectInput(int kind, int x_norm, int y_norm, int code, int modifiers,
                   const std::string& text);
  std::string GetClipboardUtf8();
  void SetClipboardUtf8(const std::string& text);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::mutex capture_mutex_;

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
