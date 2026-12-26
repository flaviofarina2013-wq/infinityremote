#ifndef RUNNER_GPU_VIDEO_PROCESSOR_H_
#define RUNNER_GPU_VIDEO_PROCESSOR_H_

#include <d3d11_1.h>
#include <windows.h>
#include <wrl/client.h>

// Conversione colore e ridimensionamento su GPU (ID3D11VideoProcessor), usati
// sia dall'encoder (BGRA -> NV12) sia dal decoder (NV12 -> BGRA a schermo).
// YUV sempre BT.709 a gamma limitata: è ciò che i decoder dei telefoni
// assumono per l'HD.
class GpuVideoProcessor {
 public:
  bool Open(ID3D11Device* device, int in_w, int in_h, int out_w, int out_h);
  void Close();
  bool Matches(int in_w, int in_h, int out_w, int out_h) const {
    return processor_ && in_w_ == in_w && in_h_ == in_h && out_w_ == out_w &&
           out_h_ == out_h;
  }

  // src e dst in pixel; dst_rect serve a centrare il video nella finestra.
  bool Blit(ID3D11Texture2D* src, UINT src_slice, const RECT& src_rect,
            bool src_yuv, ID3D11Texture2D* dst, const RECT& dst_rect,
            bool dst_yuv);

 private:
  Microsoft::WRL::ComPtr<ID3D11VideoDevice> device_;
  Microsoft::WRL::ComPtr<ID3D11VideoContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VideoProcessorEnumerator> enumerator_;
  Microsoft::WRL::ComPtr<ID3D11VideoProcessor> processor_;
  int in_w_ = 0;
  int in_h_ = 0;
  int out_w_ = 0;
  int out_h_ = 0;
};

// Device D3D11 adatto al video e usabile da più thread.
bool CreateVideoDevice(IDXGIAdapter* adapter,
                       Microsoft::WRL::ComPtr<ID3D11Device>* device);
// Rende il device sicuro fra thread (richiesto da Media Foundation).
void ProtectDevice(ID3D11Device* device);

// Encoder H.265 della GPU / decoder H.265 di Windows presenti su questo PC.
// La prima chiamata costa qualche ms, poi il risultato resta in memoria.
bool HevcEncoderAvailable();
bool Av1EncoderAvailable();
bool HevcDecoderAvailable();

#endif  // RUNNER_GPU_VIDEO_PROCESSOR_H_
