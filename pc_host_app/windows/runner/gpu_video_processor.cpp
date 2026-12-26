#include "gpu_video_processor.h"

#include <d3d10.h>

using Microsoft::WRL::ComPtr;

void ProtectDevice(ID3D11Device* device) {
  ComPtr<ID3D10Multithread> mt;
  if (device && SUCCEEDED(device->QueryInterface(IID_PPV_ARGS(&mt)))) {
    mt->SetMultithreadProtected(TRUE);
  }
}

bool CreateVideoDevice(IDXGIAdapter* adapter, ComPtr<ID3D11Device>* device) {
  const HRESULT hr = D3D11CreateDevice(
      adapter, adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE,
      nullptr,
      D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
      nullptr, 0, D3D11_SDK_VERSION, device->ReleaseAndGetAddressOf(), nullptr,
      nullptr);
  if (FAILED(hr)) return false;
  ProtectDevice(device->Get());
  return true;
}

bool GpuVideoProcessor::Open(ID3D11Device* device, int in_w, int in_h,
                             int out_w, int out_h) {
  Close();
  if (!device || in_w <= 0 || in_h <= 0 || out_w <= 0 || out_h <= 0) {
    return false;
  }
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  if (FAILED(device->QueryInterface(IID_PPV_ARGS(&device_))) ||
      FAILED(context.As(&context_))) {
    Close();
    return false;
  }
  D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc{};
  desc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  desc.InputWidth = static_cast<UINT>(in_w);
  desc.InputHeight = static_cast<UINT>(in_h);
  desc.OutputWidth = static_cast<UINT>(out_w);
  desc.OutputHeight = static_cast<UINT>(out_h);
  desc.InputFrameRate = {60, 1};
  desc.OutputFrameRate = {60, 1};
  desc.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
  if (FAILED(device_->CreateVideoProcessorEnumerator(&desc, &enumerator_)) ||
      FAILED(device_->CreateVideoProcessor(enumerator_.Get(), 0,
                                           &processor_))) {
    Close();
    return false;
  }
  context_->VideoProcessorSetStreamFrameFormat(
      processor_.Get(), 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  // Senza questo i driver possono "migliorare" l'immagine (nitidezza,
  // riduzione rumore) alterando il testo.
  context_->VideoProcessorSetStreamAutoProcessingMode(processor_.Get(), 0,
                                                      FALSE);
  in_w_ = in_w;
  in_h_ = in_h;
  out_w_ = out_w;
  out_h_ = out_h;
  return true;
}

void GpuVideoProcessor::Close() {
  processor_.Reset();
  enumerator_.Reset();
  context_.Reset();
  device_.Reset();
  in_w_ = in_h_ = out_w_ = out_h_ = 0;
}

bool GpuVideoProcessor::Blit(ID3D11Texture2D* src, UINT src_slice,
                             const RECT& src_rect, bool src_yuv,
                             ID3D11Texture2D* dst, const RECT& dst_rect,
                             bool dst_yuv) {
  if (!processor_ || !src || !dst) return false;
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC ivd{};
  ivd.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  ivd.Texture2D.ArraySlice = src_slice;
  ComPtr<ID3D11VideoProcessorInputView> in_view;
  if (FAILED(device_->CreateVideoProcessorInputView(src, enumerator_.Get(),
                                                    &ivd, &in_view))) {
    return false;
  }
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC ovd{};
  ovd.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  ComPtr<ID3D11VideoProcessorOutputView> out_view;
  if (FAILED(device_->CreateVideoProcessorOutputView(dst, enumerator_.Get(),
                                                     &ovd, &out_view))) {
    return false;
  }

  auto space = [](bool yuv) {
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE cs{};
    cs.YCbCr_Matrix = 1;  // BT.709
    cs.RGB_Range = 0;     // 0-255
    cs.Nominal_Range = yuv ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235
                           : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
    return cs;
  };
  const D3D11_VIDEO_PROCESSOR_COLOR_SPACE in_cs = space(src_yuv);
  const D3D11_VIDEO_PROCESSOR_COLOR_SPACE out_cs = space(dst_yuv);
  context_->VideoProcessorSetStreamColorSpace(processor_.Get(), 0, &in_cs);
  context_->VideoProcessorSetOutputColorSpace(processor_.Get(), &out_cs);
  context_->VideoProcessorSetStreamSourceRect(processor_.Get(), 0, TRUE,
                                              &src_rect);
  context_->VideoProcessorSetStreamDestRect(processor_.Get(), 0, TRUE,
                                            &dst_rect);
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.pInputSurface = in_view.Get();
  return SUCCEEDED(context_->VideoProcessorBlt(processor_.Get(),
                                               out_view.Get(), 0, 1, &stream));
}
