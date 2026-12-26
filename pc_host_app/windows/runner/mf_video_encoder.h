#ifndef RUNNER_MF_VIDEO_ENCODER_H_
#define RUNNER_MF_VIDEO_ENCODER_H_

#include <codecapi.h>
#include <d3d11_1.h>
#include <mfidl.h>
#include <mftransform.h>
#include <windows.h>
#include <strmif.h>
#include <wrl/client.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "gpu_video_processor.h"

// Encoder H.264/H.265 della GPU (NVIDIA, Intel, AMD) dentro il processo,
// tramite Media Foundation.
//
// Rispetto a un ffmpeg esterno: l'immagine resta nella memoria della GPU
// (niente 8 MB per frame attraverso una pipe), il frame esce appena pronto, e
// bitrate e keyframe cambiano a caldo senza riavviare nulla.
class MfVideoEncoder {
 public:
  // (dati Annex-B, keyframe, pts_us), dal thread interno dell'encoder.
  using Sink = std::function<void(std::vector<uint8_t>&&, bool, int64_t)>;

  MfVideoEncoder() = default;
  ~MfVideoEncoder() { Close(); }
  MfVideoEncoder(const MfVideoEncoder&) = delete;
  MfVideoEncoder& operator=(const MfVideoEncoder&) = delete;

  bool Open(ID3D11Device* device, bool hevc, int in_w, int in_h, int out_w,
            int out_h, int fps, int kbps, Sink sink, std::string* error);
  void Close();

  // [bgra] deve stare sul device passato a Open. Ritorna false se l'encoder
  // non accetta il frame entro 500 ms o è guasto.
  bool Encode(ID3D11Texture2D* bgra, int64_t pts_us, bool force_keyframe);
  void SetBitrate(int kbps);

  // Segna l'encoder come guasto: va chiuso e riaperto.
  void MarkFailed() { failed_ = true; }
  bool failed() const { return failed_.load(); }
  // Frame consegnati all'encoder e non ancora usciti.
  int in_flight() const { return in_flight_.load(); }
  const std::string& name() const { return name_; }

 private:
  static constexpr int kPoolSize = 6;
  static constexpr int kMaxInFlight = 2;

  bool Configure(IMFActivate* activate, ID3D11Device* device, bool hevc,
                 int fps, int kbps);
  void ApplyBitrate(int kbps);
  void EventLoop();
  bool DrainOne();
  void ReleaseTransform();

  Sink sink_;
  std::string name_;
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> manager_;
  Microsoft::WRL::ComPtr<IMFActivate> activate_;
  Microsoft::WRL::ComPtr<IMFTransform> transform_;
  Microsoft::WRL::ComPtr<IMFMediaEventGenerator> events_;
  Microsoft::WRL::ComPtr<ICodecAPI> api_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> pool_[kPoolSize];
  GpuVideoProcessor converter_;
  std::vector<uint8_t> sequence_header_;
  bool hevc_ = false;
  bool provides_samples_ = false;
  int in_w_ = 0, in_h_ = 0, out_w_ = 0, out_h_ = 0;
  int pool_index_ = 0;
  LONGLONG frame_duration_ = 166667;
  LONGLONG last_time_ = 0;

  std::thread thread_;
  std::mutex mutex_;
  std::condition_variable cv_;
  int need_input_ = 0;
  std::atomic<int> in_flight_{0};
  std::atomic<bool> failed_{false};
  bool mf_started_ = false;
};

#endif  // RUNNER_MF_VIDEO_ENCODER_H_
