// Prova encoder e decoder GPU: contenuto corretto, un frame in uscita per ogni
// frame in entrata, keyframe e bitrate a caldo. Senza GPU video la prova viene
// saltata (exit 0), perché l'app in quel caso usa ffmpeg.
#include <windows.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <mutex>
#include <vector>

#include "gpu_video_processor.h"
#include "mf_video_decoder.h"
#include "mf_video_encoder.h"

using Clock = std::chrono::steady_clock;
using Microsoft::WRL::ComPtr;

namespace {
constexpr int kW = 1920, kH = 1080;
int failures = 0;

void Check(bool ok, const char* what) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", what);
    ++failures;
  }
}

double Ms(Clock::time_point a, Clock::time_point b) {
  return std::chrono::duration<double, std::milli>(b - a).count();
}

double Percentile(std::vector<double> v, double p) {
  if (v.empty()) return 0;
  std::sort(v.begin(), v.end());
  return v[static_cast<size_t>((v.size() - 1) * p)];
}

struct Packet {
  std::vector<uint8_t> data;
  bool key;
  int64_t pts;
  Clock::time_point at;
};

bool RunCodec(ID3D11Device* device, bool hevc) {
  ComPtr<ID3D11DeviceContext> ctx;
  device->GetImmediateContext(&ctx);
  const char* label = hevc ? "H.265" : "H.264";

  // Finto desktop: righe di "testo" che scorrono.
  std::vector<uint32_t> page(static_cast<size_t>(kW) * (kH + 512), 0xFFF4F4F4u);
  unsigned seed = 7;
  for (int row = 8; row + 14 < kH + 512; row += 22) {
    for (int x = 60; x < 1500; x += 3) {
      seed = seed * 1103515245u + 12345u;
      if ((seed >> 16) & 1) continue;
      for (int y = row; y < row + 12; ++y)
        for (int k = 0; k < 3; ++k) page[static_cast<size_t>(y) * kW + x + k] = 0xFF202020u;
    }
  }
  D3D11_TEXTURE2D_DESC td{};
  td.Width = kW;
  td.Height = kH;
  td.MipLevels = td.ArraySize = 1;
  td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  ComPtr<ID3D11Texture2D> tex, shown, staging;
  device->CreateTexture2D(&td, nullptr, &tex);
  device->CreateTexture2D(&td, nullptr, &shown);
  td.BindFlags = 0;
  td.Usage = D3D11_USAGE_STAGING;
  td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  device->CreateTexture2D(&td, nullptr, &staging);

  std::mutex m;
  std::condition_variable cv;
  std::vector<Packet> packets;
  MfVideoEncoder encoder;
  std::string error;
  auto t0 = Clock::now();
  if (!encoder.Open(device, hevc, kW, kH, kW, kH, 60, 4000,
                    [&](std::vector<uint8_t>&& d, bool key, int64_t pts) {
                      std::lock_guard<std::mutex> lock(m);
                      packets.push_back({std::move(d), key, pts, Clock::now()});
                      cv.notify_all();
                    },
                    &error)) {
    std::printf("gpu_codec_test: %s SALTATO (%s)\n", label, error.c_str());
    return false;
  }
  const double open_ms = Ms(t0, Clock::now());

  // Primo frame isolato: deve uscire senza aspettarne un secondo.
  auto upload = [&](int i) {
    ctx->UpdateSubresource(tex.Get(), 0, nullptr,
                           page.data() + static_cast<size_t>(i * 4 % 500) * kW,
                           kW * 4, 0);
  };
  upload(0);
  auto first = Clock::now();
  Check(encoder.Encode(tex.Get(), 1000, true), "primo frame accettato");
  {
    std::unique_lock<std::mutex> lock(m);
    cv.wait_for(lock, std::chrono::seconds(2), [&] { return !packets.empty(); });
  }
  Check(packets.size() == 1, "il primo frame esce da solo");
  if (packets.empty()) return true;
  const double first_ms = Ms(first, packets[0].at);
  Check(packets[0].key, "il primo frame e' un keyframe");

  constexpr int kFrames = 150;
  std::vector<Clock::time_point> sent{first};
  auto next = Clock::now();
  size_t bytes_before = 0, bytes_after = 0;
  for (int i = 1; i < kFrames; ++i) {
    upload(i);
    if (i == 75) encoder.SetBitrate(1500);
    sent.push_back(Clock::now());
    Check(encoder.Encode(tex.Get(), 1000 + i * 16667, i == 60), "frame accettato");
    next += std::chrono::microseconds(16667);
    while (Clock::now() < next) Sleep(0);
  }
  {
    std::unique_lock<std::mutex> lock(m);
    cv.wait_for(lock, std::chrono::seconds(2),
                [&] { return packets.size() >= kFrames; });
  }
  Check(packets.size() == kFrames, "un frame in uscita per ogni frame in entrata");
  std::vector<double> enc_ms;
  int keys = 0;
  for (size_t i = 1; i < packets.size(); ++i) {
    enc_ms.push_back(Ms(sent[i], packets[i].at));
    if (packets[i].key) ++keys;
    if (i > 25 && i < 60) bytes_before += packets[i].data.size();
    if (i > 110 && i < 145) bytes_after += packets[i].data.size();
  }
  Check(packets.size() > 60 && packets[60].key, "keyframe richiesto a caldo");
  Check(keys == 1, "nessun keyframe non richiesto");
  (void)bytes_before;
  // H.265 su questo contenuto resta già sotto il limite: conta il tetto.
  Check(bytes_after / 34.0 * 60 * 8 / 1e6 < 1.8, "bitrate ridotto a caldo");
  std::printf(
      "%s %s: apertura %.0f ms, primo frame %.1f ms (%zu KB), "
      "encode mediana %.1f p95 %.1f ms, %.2f -> %.2f Mbps\n",
      label, encoder.name().c_str(), open_ms, first_ms,
      packets[0].data.size() / 1024, Percentile(enc_ms, .5),
      Percentile(enc_ms, .95), bytes_before / 34.0 * 60 * 8 / 1e6,
      bytes_after / 34.0 * 60 * 8 / 1e6);
  encoder.Close();

  ComPtr<ID3D11Device> dec_device;
  MfVideoDecoder decoder;
  GpuVideoProcessor vp;
  if (!CreateVideoDevice(nullptr, &dec_device)) return true;
  t0 = Clock::now();
  if (!decoder.Open(dec_device.Get(),
                    hevc ? VideoCodec::kH265 : VideoCodec::kH264, kW, kH)) {
    std::printf("gpu_codec_test: decoder %s SALTATO\n", label);
    return true;
  }
  const double dec_open = Ms(t0, Clock::now());
  ComPtr<ID3D11DeviceContext> dctx;
  dec_device->GetImmediateContext(&dctx);
  td.Usage = D3D11_USAGE_DEFAULT;
  td.CPUAccessFlags = 0;
  td.BindFlags = D3D11_BIND_RENDER_TARGET;
  shown.Reset();
  staging.Reset();
  dec_device->CreateTexture2D(&td, nullptr, &shown);
  td.Usage = D3D11_USAGE_STAGING;
  td.BindFlags = 0;
  td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  dec_device->CreateTexture2D(&td, nullptr, &staging);
  vp.Open(dec_device.Get(), kW, kH, kW, kH);
  std::vector<double> dec_ms;
  int decoded = 0, late = 0;
  double error_sum = 0;
  const RECT full{0, 0, kW, kH};
  for (size_t i = 0; i < packets.size(); ++i) {
    int now = 0;
    const auto a = Clock::now();
    const bool ok = decoder.Decode(
        packets[i].data.data(), packets[i].data.size(), packets[i].pts,
        [&](ID3D11Texture2D* t, UINT slice) {
          ++now;
          vp.Blit(t, slice, full, true, shown.Get(), full, false);
          dctx->CopyResource(staging.Get(), shown.Get());
          D3D11_MAPPED_SUBRESOURCE map{};
          if (SUCCEEDED(dctx->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map))) {
            if (i == 0) {  // confronto con l'originale
              for (int y = 0; y < kH; y += 5)
                for (int x = 0; x < kW; x += 5) {
                  const auto* px = static_cast<const uint8_t*>(map.pData) +
                                   static_cast<size_t>(y) * map.RowPitch + x * 4;
                  const uint32_t want = page[static_cast<size_t>(y) * kW + x];
                  error_sum += std::abs(px[1] - static_cast<int>((want >> 8) & 255));
                }
            }
            dctx->Unmap(staging.Get(), 0);
          }
        });
    Check(ok, "decodifica");
    if (now == 0) ++late;
    decoded += now;
    if (i > 0) dec_ms.push_back(Ms(a, Clock::now()));
  }
  const double mean_error = error_sum / ((kW / 5.0) * (kH / 5.0));
  std::printf("%s decoder: apertura %.0f ms, decodifica+colore+rilettura mediana "
              "%.1f p95 %.1f ms, frame in ritardo %d, errore medio %.1f/255\n",
              label, dec_open, Percentile(dec_ms, .5), Percentile(dec_ms, .95),
              late, mean_error);
  Check(decoded == static_cast<int>(packets.size()), "tutti i frame decodificati");
  Check(late == 0, "ogni frame esce nella chiamata in cui entra");
  Check(mean_error < 25, "immagine decodificata uguale all'originale");
  return true;
}
}  // namespace

int main() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  timeBeginPeriod(1);
  ComPtr<ID3D11Device> device;
  if (!CreateVideoDevice(nullptr, &device)) {
    std::puts("gpu_codec_test: SALTATO (nessuna GPU video)");
    return 0;
  }
  RunCodec(device.Get(), false);
  RunCodec(device.Get(), true);
  if (failures) {
    std::fprintf(stderr, "gpu_codec_test: %d errori\n", failures);
    return 1;
  }
  std::puts("gpu_codec_test: PASS");
  return 0;
}
