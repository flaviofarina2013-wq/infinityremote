#ifndef RUNNER_MF_VIDEO_DECODER_H_
#define RUNNER_MF_VIDEO_DECODER_H_

#include <d3d11_1.h>
#include <mfidl.h>
#include <mftransform.h>
#include <windows.h>
#include <wrl/client.h>

#include <cstdint>
#include <functional>

// Stessi valori del protocollo.
enum class VideoCodec { kVp9 = 1, kAv1 = 2, kH264 = 3, kH265 = 4 };

inline const char* VideoCodecName(VideoCodec codec) {
  switch (codec) {
    case VideoCodec::kVp9:
      return "VP9";
    case VideoCodec::kAv1:
      return "AV1";
    case VideoCodec::kH264:
      return "H.264";
    case VideoCodec::kH265:
      return "H.265";
  }
  return "?";
}

// Decoder video dentro il processo (Media Foundation + D3D11). H.264 c'è
// sempre; H.265, VP9 e AV1 dipendono dalle estensioni di Windows e dalla GPU
// (se mancano Open fallisce e si usa il decoder di riserva). Ogni
// frame esce nella stessa chiamata in cui entra e resta una texture GPU, senza
// passare per una pipe da 8 MB per immagine.
class MfVideoDecoder {
 public:
  // Texture NV12 (con indice nell'array) valida solo durante la chiamata.
  using Sink = std::function<void(ID3D11Texture2D*, UINT)>;

  MfVideoDecoder() = default;
  ~MfVideoDecoder() { Close(); }
  MfVideoDecoder(const MfVideoDecoder&) = delete;
  MfVideoDecoder& operator=(const MfVideoDecoder&) = delete;

  bool Open(ID3D11Device* device, VideoCodec codec, int width, int height);
  void Close();
  // false = errore del decoder (serve un keyframe o il decoder di riserva).
  bool Decode(const uint8_t* data, size_t size, int64_t pts_us,
              const Sink& sink);
  // Frame usciti solo dopo una breve attesa (prove).
  int late_outputs() const { return late_outputs_; }

 private:
  bool SelectOutputType();
  bool Drain(const Sink& sink);

  Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> manager_;
  Microsoft::WRL::ComPtr<IMFActivate> activate_;
  Microsoft::WRL::ComPtr<IMFTransform> transform_;
  VideoCodec codec_ = VideoCodec::kH264;
  bool provides_samples_ = false;
  int late_outputs_ = 0;
  bool mf_started_ = false;
};

#endif  // RUNNER_MF_VIDEO_DECODER_H_
