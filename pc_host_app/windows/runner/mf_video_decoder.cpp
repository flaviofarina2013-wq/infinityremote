#include "mf_video_decoder.h"

#include <codecapi.h>
#include <mfapi.h>
#include <mferror.h>
#include <strmif.h>

#include <cstring>

#include "gpu_video_processor.h"

using Microsoft::WRL::ComPtr;

namespace {
GUID SubtypeOf(VideoCodec codec) {
  switch (codec) {
    case VideoCodec::kVp9:
      return MFVideoFormat_VP90;
    case VideoCodec::kAv1:
      return MFVideoFormat_AV1;
    case VideoCodec::kH265:
      return MFVideoFormat_HEVC;
    default:
      return MFVideoFormat_H264;
  }
}
}  // namespace

bool MfVideoDecoder::Open(ID3D11Device* device, VideoCodec codec, int width,
                          int height) {
  Close();
  if (!device || FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return false;
  mf_started_ = true;
  codec_ = codec;
  ProtectDevice(device);
  UINT token = 0;
  if (FAILED(MFCreateDXGIDeviceManager(&token, &manager_)) ||
      FAILED(manager_->ResetDevice(device, token))) {
    Close();
    return false;
  }

  const GUID subtype = SubtypeOf(codec);
  MFT_REGISTER_TYPE_INFO in_info{MFMediaType_Video, subtype};
  IMFActivate** list = nullptr;
  UINT32 count = 0;
  MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER,
            MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_SORTANDFILTER, &in_info,
            nullptr, &list, &count);
  for (UINT32 i = 0; i < count; ++i) {
    if (!transform_) {
      ComPtr<IMFTransform> candidate;
      ComPtr<IMFAttributes> attrs;
      UINT32 aware = 0;
      if (SUCCEEDED(list[i]->ActivateObject(IID_PPV_ARGS(&candidate))) &&
          SUCCEEDED(candidate->GetAttributes(&attrs)) &&
          SUCCEEDED(attrs->GetUINT32(MF_SA_D3D11_AWARE, &aware)) && aware) {
        attrs->SetUINT32(MF_LOW_LATENCY, TRUE);
        ComPtr<ICodecAPI> api;
        if (SUCCEEDED(candidate.As(&api))) {
          VARIANT v;
          VariantInit(&v);
          v.vt = VT_UI4;
          v.ulVal = 1;
          api->SetValue(&CODECAPI_AVLowLatencyMode, &v);
        }
        ComPtr<IMFMediaType> in;
        MFCreateMediaType(&in);
        in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        in->SetGUID(MF_MT_SUBTYPE, subtype);
        in->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        MFSetAttributeSize(in.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(width),
                           static_cast<UINT32>(height));
        if (SUCCEEDED(candidate->ProcessMessage(
                MFT_MESSAGE_SET_D3D_MANAGER,
                reinterpret_cast<ULONG_PTR>(manager_.Get()))) &&
            SUCCEEDED(candidate->SetInputType(0, in.Get(), 0))) {
          transform_ = candidate;
          activate_ = list[i];
          if (!SelectOutputType()) {
            transform_.Reset();
            activate_.Reset();
          }
        }
      }
    }
    list[i]->Release();
  }
  if (list) CoTaskMemFree(list);
  if (!transform_) {
    Close();
    return false;
  }
  transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  return true;
}

bool MfVideoDecoder::SelectOutputType() {
  for (DWORD i = 0;; ++i) {
    ComPtr<IMFMediaType> type;
    if (FAILED(transform_->GetOutputAvailableType(0, i, &type))) return false;
    GUID subtype{};
    type->GetGUID(MF_MT_SUBTYPE, &subtype);
    if (subtype != MFVideoFormat_NV12) continue;
    if (FAILED(transform_->SetOutputType(0, type.Get(), 0))) return false;
    MFT_OUTPUT_STREAM_INFO info{};
    if (FAILED(transform_->GetOutputStreamInfo(0, &info))) return false;
    provides_samples_ =
        (info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES |
                         MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES)) != 0;
    return provides_samples_;
  }
}

bool MfVideoDecoder::Drain(const Sink& sink) {
  while (true) {
    MFT_OUTPUT_DATA_BUFFER out{};
    DWORD status = 0;
    const HRESULT hr = transform_->ProcessOutput(0, 1, &out, &status);
    ComPtr<IMFSample> sample;
    sample.Attach(out.pSample);
    if (out.pEvents) out.pEvents->Release();
    if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
    if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
      if (!SelectOutputType()) return false;
      continue;
    }
    if (FAILED(hr)) return false;
    if (!sample) continue;
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFDXGIBuffer> dxgi;
    ComPtr<ID3D11Texture2D> texture;
    UINT slice = 0;
    // Senza accelerazione hardware il decoder restituisce memoria normale:
    // in quel caso è meglio il decoder di riserva.
    if (FAILED(sample->GetBufferByIndex(0, &buffer)) ||
        FAILED(buffer.As(&dxgi)) ||
        FAILED(dxgi->GetResource(IID_PPV_ARGS(&texture))) ||
        FAILED(dxgi->GetSubresourceIndex(&slice))) {
      return false;
    }
    sink(texture.Get(), slice);
  }
}

bool MfVideoDecoder::Decode(const uint8_t* data, size_t size, int64_t pts_us,
                            const Sink& sink) {
  if (!transform_ || !data || size == 0) return false;
  ComPtr<IMFMediaBuffer> buffer;
  ComPtr<IMFSample> sample;
  BYTE* dst = nullptr;
  // Il decoder H.264 di Windows a volte aspetta l'inizio del frame seguente per
  // capire che quello corrente è finito (visto con slice che terminano in
  // certi modi): un delimitatore in coda glielo dice subito.
  static constexpr BYTE kDelimiter[] = {0, 0, 0, 1, 0x09, 0xF0};
  const size_t tail = codec_ == VideoCodec::kH264 ? sizeof(kDelimiter) : 0;
  const DWORD total = static_cast<DWORD>(size + tail);
  if (FAILED(MFCreateMemoryBuffer(total, &buffer)) ||
      FAILED(buffer->Lock(&dst, nullptr, nullptr))) {
    return false;
  }
  std::memcpy(dst, data, size);
  if (tail) std::memcpy(dst + size, kDelimiter, tail);
  buffer->Unlock();
  buffer->SetCurrentLength(total);
  if (FAILED(MFCreateSample(&sample))) return false;
  sample->AddBuffer(buffer.Get());
  sample->SetSampleTime(pts_us * 10);
  HRESULT hr = transform_->ProcessInput(0, sample.Get(), 0);
  if (hr == MF_E_NOTACCEPTING) {
    if (!Drain(sink)) return false;
    hr = transform_->ProcessInput(0, sample.Get(), 0);
  }
  if (FAILED(hr)) return false;
  int shown = 0;
  const Sink counted = [&](ID3D11Texture2D* texture, UINT slice) {
    ++shown;
    sink(texture, slice);
  };
  if (!Drain(counted)) return false;
  // Nelle prove un frame AV1 (uno solo su ~2000) è uscito alla chiamata dopo:
  // a schermo fermo l'ultima immagine non arriverebbe mai, quindi si aspetta
  // qualche ms prima di arrendersi.
  for (int i = 0; codec_ == VideoCodec::kAv1 && shown == 0 && i < 8; ++i) {
    Sleep(1);
    if (!Drain(counted)) return false;
    if (shown > 0) ++late_outputs_;
  }
  return true;
}

void MfVideoDecoder::Close() {
  if (transform_) {
    transform_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
  }
  transform_.Reset();
  if (activate_) activate_->ShutdownObject();
  activate_.Reset();
  manager_.Reset();
  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }
}

bool HevcDecoderAvailable() {
  static const bool available = [] {
    if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return false;
    MFT_REGISTER_TYPE_INFO type{MFMediaType_Video, MFVideoFormat_HEVC};
    IMFActivate** list = nullptr;
    UINT32 count = 0;
    MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER, MFT_ENUM_FLAG_SYNCMFT, &type,
              nullptr, &list, &count);
    for (UINT32 i = 0; i < count; ++i) list[i]->Release();
    if (list) CoTaskMemFree(list);
    MFShutdown();
    return count > 0;
  }();
  return available;
}
