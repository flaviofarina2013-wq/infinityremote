// Prova la pipeline vera (cattura -> encoder -> frame) con ogni codec che
// l'app offre, e controlla che il decoder del controller PC apra i frame.
// Serve a non spedire più un codec che resta a 0 fps: gli argomenti di ffmpeg
// per AV1 erano rifiutati e nessuna prova se ne accorgeva.
// uso: codec_pipeline_test.exe <ffmpeg.exe>
#include <windows.h>

#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <mutex>
#include <string>
#include <vector>

#include "gpu_video_processor.h"
#include "mf_video_decoder.h"
#include "video_pipeline.h"

using Microsoft::WRL::ComPtr;

namespace {
int failures = 0;
void Check(bool ok, const std::string& what) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", what.c_str());
    ++failures;
  }
}
struct Packet {
  std::vector<uint8_t> data;
  bool key;
  int w, h;
  int64_t pts;
};

// Contenuto in movimento: la pipeline non codifica un desktop fermo.
void Animate(HWND hwnd, int step) {
  HDC dc = GetDC(hwnd);
  for (int y = 0; y < 300; y += 20) {
    for (int x = 0; x < 480; x += 12) {
      const RECT r{x, y, x + 12, y + 20};
      HBRUSH b = CreateSolidBrush(RGB((x * 7 + step * 5) & 255,
                                      (y * 9 + step * 3) & 255,
                                      ((x ^ y) + step) & 255));
      FillRect(dc, &r, b);
      DeleteObject(b);
    }
  }
  ReleaseDC(hwnd, dc);
  GdiFlush();
  MSG msg;
  while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
}

void RunCodec(HWND hwnd, const std::string& ffmpeg, VideoCodec codec,
              bool allow_gpu) {
  const std::string label = std::string(VideoCodecName(codec)) +
                            (allow_gpu ? "" : " (ffmpeg)");
  std::mutex m;
  std::vector<Packet> packets;
  int failed_codec = 0;
  VideoPipeline pipeline([&](std::vector<uint8_t>&& d, bool key, int w, int h,
                             int64_t pts) {
    std::lock_guard<std::mutex> lock(m);
    packets.push_back({std::move(d), key, w, h, pts});
  });
  pipeline.SetGpuEncoderAllowed(allow_gpu);
  pipeline.SetCodecFailedHandler([&](int c) {
    std::lock_guard<std::mutex> lock(m);
    failed_codec = c;
  });
  std::string error;
  const auto t0 = std::chrono::steady_clock::now();
  auto elapsed = [&] {
    return std::chrono::duration<double, std::milli>(
               std::chrono::steady_clock::now() - t0)
        .count();
  };
  if (!pipeline.Start(ffmpeg, static_cast<int>(codec), 4000, 60, 1920, 1080,
                      &error)) {
    std::printf("codec_pipeline_test: %s SALTATO (%s)\n", label.c_str(),
                error.c_str());
    return;
  }
  double first_ms = -1;
  size_t at_first = 0;
  double measure_from = 0;
  for (int step = 0; elapsed() < 6000; ++step) {
    Animate(hwnd, step);
    Sleep(6);
    std::lock_guard<std::mutex> lock(m);
    if (first_ms < 0 && !packets.empty()) {
      first_ms = elapsed();
    }
    if (first_ms >= 0 && measure_from == 0 && elapsed() > first_ms + 500) {
      measure_from = elapsed();
      at_first = packets.size();
    }
    if (measure_from > 0 && elapsed() > measure_from + 1500) break;
  }
  size_t total = 0;
  const double span = elapsed() - measure_from;
  {
    std::lock_guard<std::mutex> lock(m);
    total = packets.size();
  }
  pipeline.Stop();
  const double fps =
      measure_from > 0 ? (total - at_first) * 1000.0 / span : 0;
  size_t biggest = 0;
  for (const auto& p : packets) biggest = (std::max)(biggest, p.data.size());
  std::printf("%-15s primo frame %5.0f ms, %4.1f fps, frame max %zu KB\n",
              label.c_str(), first_ms, fps, biggest / 1024);
  Check(failed_codec == 0, label + ": codec dichiarato non utilizzabile");
  Check(!packets.empty(), label + ": nessun frame (0 fps)");
  if (packets.empty()) return;
  Check(packets[0].key, label + ": il primo frame deve essere un keyframe");
  Check(fps >= 20, label + ": troppo lento");
  Check(biggest <= 285 * 1024, label + ": frame troppo grande per la rete");

  ComPtr<ID3D11Device> device;
  MfVideoDecoder decoder;
  if (!CreateVideoDevice(nullptr, &device) ||
      !decoder.Open(device.Get(), codec, packets[0].w, packets[0].h)) {
    std::printf("%-15s decoder GPU SALTATO\n", label.c_str());
    return;
  }
  int decoded = 0, late = 0;
  bool ok = true;
  const auto d0 = std::chrono::steady_clock::now();
  for (const auto& p : packets) {
    int now = 0;
    ok = ok && decoder.Decode(p.data.data(), p.data.size(), p.pts,
                              [&](ID3D11Texture2D*, UINT) { ++now; });
    if (now == 0) ++late;
    decoded += now;
  }
  const double ms = std::chrono::duration<double, std::milli>(
                        std::chrono::steady_clock::now() - d0)
                        .count();
  std::printf("%-15s decoder GPU: %d su %zu frame, %.1f ms a frame, in "
              "ritardo %d\n",
              label.c_str(), decoded, packets.size(), ms / packets.size(),
              late);
  Check(ok && decoded == static_cast<int>(packets.size()),
        label + ": tutti i frame decodificati");
  Check(late == 0, label + ": ogni frame esce nella chiamata in cui entra");
}

// Un codec che non parte deve essere segnalato, non riprovato all'infinito.
void RunBroken(HWND hwnd) {
  std::mutex m;
  int failed_codec = 0;
  VideoPipeline pipeline(
      [](std::vector<uint8_t>&&, bool, int, int, int64_t) {});
  pipeline.SetGpuEncoderAllowed(false);
  pipeline.SetCodecFailedHandler([&](int c) {
    std::lock_guard<std::mutex> lock(m);
    failed_codec = c;
  });
  std::string error;
  // Un programma che esce subito, come faceva ffmpeg con argomenti sbagliati.
  wchar_t dir[MAX_PATH]{};
  GetSystemDirectoryW(dir, MAX_PATH);
  char path[MAX_PATH * 2]{};
  WideCharToMultiByte(CP_UTF8, 0, (std::wstring(dir) + L"\\whoami.exe").c_str(),
                      -1, path, sizeof(path), nullptr, nullptr);
  if (!pipeline.Start(path, VideoPipeline::kCodecVp9, 4000, 60, 1920, 1080,
                      &error)) {
    std::printf("codec_pipeline_test: guasto SALTATO (%s)\n", error.c_str());
    return;
  }
  const ULONGLONG start = GetTickCount64();
  int step = 0;
  while (GetTickCount64() - start < 6000) {
    Animate(hwnd, ++step);
    Sleep(6);
    std::lock_guard<std::mutex> lock(m);
    if (failed_codec) break;
  }
  const ULONGLONG took = GetTickCount64() - start;
  pipeline.Stop();
  std::printf("encoder guasto segnalato dopo %llu ms\n", took);
  Check(failed_codec == VideoPipeline::kCodecVp9,
        "un encoder che non parte va segnalato");
}
}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) return 2;
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  timeBeginPeriod(1);
  HWND hwnd = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, L"STATIC", L"",
      WS_POPUP | WS_VISIBLE, 40, 40, 480, 300, nullptr, nullptr, nullptr,
      nullptr);
  RunCodec(hwnd, argv[1], VideoCodec::kH264, true);
  RunCodec(hwnd, argv[1], VideoCodec::kH265, true);
  RunCodec(hwnd, argv[1], VideoCodec::kH264, false);
  RunCodec(hwnd, argv[1], VideoCodec::kH265, false);
  RunCodec(hwnd, argv[1], VideoCodec::kVp9, true);
  RunCodec(hwnd, argv[1], VideoCodec::kAv1, true);
  RunBroken(hwnd);
  DestroyWindow(hwnd);
  if (failures) {
    std::fprintf(stderr, "codec_pipeline_test: %d errori\n", failures);
    return 1;
  }
  std::puts("codec_pipeline_test: PASS");
  return 0;
}
