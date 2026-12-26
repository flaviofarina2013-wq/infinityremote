#include "mf_video_encoder.h"

#include "h264_low_latency.h"

#include <mfapi.h>
#include <mferror.h>

#include <algorithm>
#include <cstdio>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace {

void SetU32(ICodecAPI* api, const GUID& key, UINT32 value) {
  VARIANT v;
  VariantInit(&v);
  v.vt = VT_UI4;
  v.ulVal = value;
  api->SetValue(&key, &v);
}

void SetBool(ICodecAPI* api, const GUID& key, bool value) {
  VARIANT v;
  VariantInit(&v);
  v.vt = VT_BOOL;
  v.boolVal = value ? VARIANT_TRUE : VARIANT_FALSE;
  api->SetValue(&key, &v);
}

std::string Narrow(const wchar_t* text) {
  if (!text) return {};
  const int len =
      WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) return {};
  std::string out(static_cast<size_t>(len - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), len, nullptr, nullptr);
  return out;
}

// Vero se nei primi NAL ci sono i parametri del flusso (SPS, o VPS per HEVC).
bool StartsWithParameterSets(const std::vector<uint8_t>& d, bool hevc) {
  for (size_t i = 0; i + 3 < d.size() && i < 256; ++i) {
    if (d[i] != 0 || d[i + 1] != 0 || d[i + 2] != 1) continue;
    const int type = hevc ? (d[i + 3] >> 1) & 0x3F : d[i + 3] & 0x1F;
    if (hevc ? type == 32 : type == 7) return true;
  }
  return false;
}

}  // namespace

bool MfVideoEncoder::Open(ID3D11Device* device, bool hevc, int in_w, int in_h,
                          int out_w, int out_h, int fps, int kbps, Sink sink,
                          std::string* error) {
  Close();
  auto fail = [&](const char* message) {
    if (error) *error = message;
    Close();
    return false;
  };
  if (!device) return fail("device D3D11 assente");
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
    return fail("Media Foundation non disponibile");
  }
  mf_started_ = true;
  device_ = device;
  ProtectDevice(device);
  hevc_ = hevc;
  in_w_ = in_w;
  in_h_ = in_h;
  out_w_ = out_w;
  out_h_ = out_h;
  sink_ = std::move(sink);
  frame_duration_ = 10000000LL / (std::max)(1, fps);
  last_time_ = 0;
  failed_ = false;
  in_flight_ = 0;
  need_input_ = 0;

  if (!converter_.Open(device, in_w, in_h, out_w, out_h)) {
    return fail("conversione NV12 su GPU non disponibile");
  }
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = static_cast<UINT>(out_w);
  desc.Height = static_cast<UINT>(out_h);
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_NV12;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_VIDEO_ENCODER;
  for (auto& tex : pool_) {
    HRESULT hr = device->CreateTexture2D(&desc, nullptr, &tex);
    if (FAILED(hr) && (desc.BindFlags & D3D11_BIND_VIDEO_ENCODER)) {
      desc.BindFlags = D3D11_BIND_RENDER_TARGET;
      hr = device->CreateTexture2D(&desc, nullptr, &tex);
    }
    if (FAILED(hr)) return fail("texture NV12 non disponibile");
  }

  UINT token = 0;
  if (FAILED(MFCreateDXGIDeviceManager(&token, &manager_)) ||
      FAILED(manager_->ResetDevice(device, token))) {
    return fail("gestore DXGI non disponibile");
  }

  MFT_REGISTER_TYPE_INFO out_type{
      MFMediaType_Video, hevc ? MFVideoFormat_HEVC : MFVideoFormat_H264};
  IMFActivate** list = nullptr;
  UINT32 count = 0;
  MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
            MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER, nullptr,
            &out_type, &list, &count);
  bool ok = false;
  for (UINT32 i = 0; i < count; ++i) {
    // Su PC con due GPU l'elenco contiene anche l'encoder dell'altra scheda,
    // che rifiuta il nostro device: si passa al successivo.
    if (!ok) ok = Configure(list[i], device, hevc, fps, kbps);
    list[i]->Release();
  }
  if (list) CoTaskMemFree(list);
  if (!ok) return fail("nessun encoder hardware compatibile");

  thread_ = std::thread(&MfVideoEncoder::EventLoop, this);
  transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  return true;
}

bool MfVideoEncoder::Configure(IMFActivate* activate, ID3D11Device* device,
                               bool hevc, int fps, int kbps) {
  (void)device;
  ReleaseTransform();
  if (FAILED(activate->ActivateObject(IID_PPV_ARGS(&transform_)))) {
    return false;
  }
  activate_ = activate;
  auto reject = [this]() {
    ReleaseTransform();
    return false;
  };

  ComPtr<IMFAttributes> attrs;
  if (FAILED(transform_->GetAttributes(&attrs))) return reject();
  UINT32 async = 0;
  attrs->GetUINT32(MF_TRANSFORM_ASYNC, &async);
  if (!async) return reject();
  attrs->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
  attrs->SetUINT32(MF_LOW_LATENCY, TRUE);
  if (FAILED(transform_->ProcessMessage(
          MFT_MESSAGE_SET_D3D_MANAGER,
          reinterpret_cast<ULONG_PTR>(manager_.Get())))) {
    return reject();
  }

  transform_.As(&api_);
  if (api_) {
    SetBool(api_.Get(), CODECAPI_AVLowLatencyMode, true);
    // VBR a bassa latenza con tetto: su uno schermo quasi fermo l'encoder
    // spende solo ciò che serve, invece di riempire sempre il bitrate.
    SetU32(api_.Get(), CODECAPI_AVEncCommonRateControlMode,
           eAVEncCommonRateControlMode_LowDelayVBR);
    SetU32(api_.Get(), CODECAPI_AVEncCommonRealTime, 1);
    SetU32(api_.Get(), CODECAPI_AVEncMPVDefaultBPictureCount, 0);
    SetU32(api_.Get(), CODECAPI_AVEncMPVGOPSize,
           static_cast<UINT32>((std::max)(60, fps * 60)));
    SetU32(api_.Get(), CODECAPI_AVEncVideoMinQP, 18);
    ApplyBitrate(kbps);
  }

  ComPtr<IMFMediaType> out;
  MFCreateMediaType(&out);
  out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  out->SetGUID(MF_MT_SUBTYPE, hevc ? MFVideoFormat_HEVC : MFVideoFormat_H264);
  out->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(kbps) * 1000);
  out->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  out->SetUINT32(MF_MT_MPEG2_PROFILE,
                 hevc ? static_cast<UINT32>(eAVEncH265VProfile_Main_420_8)
                      : static_cast<UINT32>(eAVEncH264VProfile_High));
  out->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
  out->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
  out->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
  MFSetAttributeSize(out.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(out_w_),
                     static_cast<UINT32>(out_h_));
  MFSetAttributeRatio(out.Get(), MF_MT_FRAME_RATE, static_cast<UINT32>(fps), 1);
  MFSetAttributeRatio(out.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  if (FAILED(transform_->SetOutputType(0, out.Get(), 0))) return reject();

  ComPtr<IMFMediaType> in;
  MFCreateMediaType(&in);
  in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  in->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
  in->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  in->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
  in->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
  MFSetAttributeSize(in.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(out_w_),
                     static_cast<UINT32>(out_h_));
  MFSetAttributeRatio(in.Get(), MF_MT_FRAME_RATE, static_cast<UINT32>(fps), 1);
  MFSetAttributeRatio(in.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  if (FAILED(transform_->SetInputType(0, in.Get(), 0))) return reject();
  if (FAILED(transform_.As(&events_))) return reject();

  MFT_OUTPUT_STREAM_INFO info{};
  if (FAILED(transform_->GetOutputStreamInfo(0, &info))) return reject();
  provides_samples_ =
      (info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES |
                       MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES)) != 0;

  wchar_t* friendly = nullptr;
  UINT32 len = 0;
  if (SUCCEEDED(activate->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute,
                                             &friendly, &len))) {
    name_ = Narrow(friendly);
    CoTaskMemFree(friendly);
  }
  return true;
}

void MfVideoEncoder::ApplyBitrate(int kbps) {
  const UINT32 bps = static_cast<UINT32>(kbps) * 1000;
  SetU32(api_.Get(), CODECAPI_AVEncCommonMeanBitRate, bps);
  SetU32(api_.Get(), CODECAPI_AVEncCommonMaxBitRate, bps);
  // Buffer di 250 ms, al massimo 2 Mbit: un frame più grande non entrerebbe
  // in un messaggio del trasporto (255 frammenti).
  SetU32(api_.Get(), CODECAPI_AVEncCommonBufferSize,
         (std::min)(bps / 4, 2000000u));
}

void MfVideoEncoder::SetBitrate(int kbps) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (api_) ApplyBitrate(kbps);
}

bool MfVideoEncoder::Encode(ID3D11Texture2D* bgra, int64_t pts_us,
                            bool force_keyframe) {
  if (!transform_ || failed_.load()) return false;
  {
    std::unique_lock<std::mutex> lock(mutex_);
    // Al massimo due frame dentro l'encoder: di più sarebbe solo ritardo.
    const bool ready = cv_.wait_for(lock, std::chrono::milliseconds(500), [&] {
      return failed_.load() ||
             (need_input_ > 0 && in_flight_.load() < kMaxInFlight);
    });
    if (!ready || failed_.load()) return false;
    --need_input_;
  }
  ID3D11Texture2D* nv12 = pool_[pool_index_].Get();
  pool_index_ = (pool_index_ + 1) % kPoolSize;
  const RECT src{0, 0, in_w_, in_h_};
  const RECT dst{0, 0, out_w_, out_h_};
  ComPtr<IMFMediaBuffer> buffer;
  ComPtr<IMFSample> sample;
  ComPtr<IMF2DBuffer> buffer2d;
  if (!converter_.Blit(bgra, 0, src, false, nv12, dst, true) ||
      FAILED(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D), nv12, 0,
                                       FALSE, &buffer)) ||
      FAILED(MFCreateSample(&sample))) {
    failed_ = true;
    return false;
  }
  if (SUCCEEDED(buffer.As(&buffer2d))) {
    DWORD length = 0;
    if (SUCCEEDED(buffer2d->GetContiguousLength(&length))) {
      buffer->SetCurrentLength(length);
    }
  }
  sample->AddBuffer(buffer.Get());
  // I tempi devono crescere sempre, anche se l'orologio di sistema torna
  // indietro (sincronizzazione NTP).
  LONGLONG time = pts_us * 10;
  if (time <= last_time_) time = last_time_ + 10;
  last_time_ = time;
  sample->SetSampleTime(time);
  sample->SetSampleDuration(frame_duration_);

  std::lock_guard<std::mutex> lock(mutex_);
  if (force_keyframe && api_) {
    SetU32(api_.Get(), CODECAPI_AVEncVideoForceKeyFrame, 1);
  }
  ++in_flight_;
  if (FAILED(transform_->ProcessInput(0, sample.Get(), 0))) {
    --in_flight_;
    failed_ = true;
    return false;
  }
  return true;
}

bool MfVideoEncoder::DrainOne() {
  MFT_OUTPUT_DATA_BUFFER out{};
  ComPtr<IMFSample> own;
  if (!provides_samples_) {
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(MFCreateSample(&own)) ||
        FAILED(MFCreateMemoryBuffer(4u << 20, &buffer))) {
      return false;
    }
    own->AddBuffer(buffer.Get());
    out.pSample = own.Get();
  }
  DWORD status = 0;
  const HRESULT hr = transform_->ProcessOutput(0, 1, &out, &status);
  ComPtr<IMFSample> sample;
  if (provides_samples_) {
    sample.Attach(out.pSample);
  } else {
    sample = own;
  }
  if (out.pEvents) out.pEvents->Release();
  if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
    ComPtr<IMFMediaType> type;
    if (FAILED(transform_->GetOutputAvailableType(0, 0, &type))) return false;
    return SUCCEEDED(transform_->SetOutputType(0, type.Get(), 0));
  }
  if (FAILED(hr) || !sample) return false;

  ComPtr<IMFMediaBuffer> buffer;
  BYTE* bytes = nullptr;
  DWORD length = 0;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) ||
      FAILED(buffer->Lock(&bytes, nullptr, &length))) {
    return false;
  }
  std::vector<uint8_t> data(bytes, bytes + length);
  buffer->Unlock();

  UINT32 key = 0;
  sample->GetUINT32(MFSampleExtension_CleanPoint, &key);
  LONGLONG time = 0;
  sample->GetSampleTime(&time);
  if (key && !StartsWithParameterSets(data, hevc_)) {
    // Ogni keyframe deve bastare a sé stesso: chi si collega dopo non ha mai
    // visto i parametri inviati all'inizio.
    if (sequence_header_.empty()) {
      ComPtr<IMFMediaType> type;
      UINT32 size = 0;
      if (SUCCEEDED(transform_->GetOutputCurrentType(0, &type)) &&
          SUCCEEDED(type->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &size)) &&
          size > 0) {
        sequence_header_.resize(size);
        type->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, sequence_header_.data(),
                      size, nullptr);
      }
    }
    data.insert(data.begin(), sequence_header_.begin(), sequence_header_.end());
  }
  if (key && !hevc_) h264::PatchAccessUnit(data);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (in_flight_.load() > 0) --in_flight_;
  }
  cv_.notify_all();
  if (sink_ && !data.empty()) sink_(std::move(data), key != 0, time / 10);
  return true;
}

void MfVideoEncoder::EventLoop() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
  while (true) {
    ComPtr<IMFMediaEvent> event;
    if (FAILED(events_->GetEvent(0, &event))) break;  // chiusura
    MediaEventType type = MEUnknown;
    HRESULT status = S_OK;
    event->GetType(&type);
    event->GetStatus(&status);
    if (type == METransformNeedInput) {
      {
        std::lock_guard<std::mutex> lock(mutex_);
        ++need_input_;
      }
      cv_.notify_all();
    } else if (type == METransformHaveOutput) {
      if (!DrainOne()) {
        failed_ = true;
        cv_.notify_all();
      }
    } else if (type == MEError || FAILED(status)) {
      failed_ = true;
      cv_.notify_all();
      break;
    }
  }
  CoUninitialize();
}

void MfVideoEncoder::ReleaseTransform() {
  api_.Reset();
  events_.Reset();
  transform_.Reset();
  if (activate_) activate_->ShutdownObject();
  activate_.Reset();
}

void MfVideoEncoder::Close() {
  failed_ = true;
  cv_.notify_all();
  if (transform_) {
    transform_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    ComPtr<IMFShutdown> shutdown;
    if (SUCCEEDED(transform_.As(&shutdown))) shutdown->Shutdown();
  }
  if (thread_.joinable()) thread_.join();
  ReleaseTransform();
  manager_.Reset();
  converter_.Close();
  for (auto& tex : pool_) tex.Reset();
  sequence_header_.clear();
  device_.Reset();
  sink_ = nullptr;
  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }
}

namespace {
bool HardwareEncoderPresent(const GUID& subtype) {
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return false;
  MFT_REGISTER_TYPE_INFO type{MFMediaType_Video, subtype};
  IMFActivate** list = nullptr;
  UINT32 count = 0;
  MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_HARDWARE, nullptr, &type,
            &list, &count);
  for (UINT32 i = 0; i < count; ++i) list[i]->Release();
  if (list) CoTaskMemFree(list);
  MFShutdown();
  return count > 0;
}
}  // namespace

bool HevcEncoderAvailable() {
  static const bool available = HardwareEncoderPresent(MFVideoFormat_HEVC);
  return available;
}

bool Av1EncoderAvailable() {
  static const bool available = HardwareEncoderPresent(MFVideoFormat_AV1);
  return available;
}
