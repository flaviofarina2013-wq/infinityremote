// Prova la finestra video GPU del controller: il video arriva davvero a
// schermo, con la barra sopra, e il decoder riparte dopo un errore. Senza GPU
// video la prova viene saltata (l'app usa ffmpeg).
#include <windows.h>

#include <algorithm>
#include <cstdio>
#include <mutex>
#include <vector>

#include "gpu_video_view.h"
#include "mf_video_encoder.h"

using Microsoft::WRL::ComPtr;

namespace {
int failures = 0;
void Check(bool ok, const char* what) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", what);
    ++failures;
  }
}
struct Packet {
  std::vector<uint8_t> data;
  bool key;
  int64_t pts;
};
bool Near(COLORREF c, int r, int g, int b) {
  return std::abs(GetRValue(c) - r) < 40 && std::abs(GetGValue(c) - g) < 40 &&
         std::abs(GetBValue(c) - b) < 40;
}
void Pump(int ms) {
  const DWORD until = GetTickCount() + ms;
  while (GetTickCount() < until) {
    MSG msg;
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
    Sleep(1);
  }
}
}  // namespace

int main() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  timeBeginPeriod(1);
  constexpr int kW = 1280, kH = 720;
  ComPtr<ID3D11Device> device;
  std::vector<Packet> packets;
  std::mutex mutex;
  MfVideoEncoder encoder;
  std::string error;
  if (!CreateVideoDevice(nullptr, &device) ||
      !encoder.Open(device.Get(), false, kW, kH, kW, kH, 60, 4000,
                    [&](std::vector<uint8_t>&& d, bool key, int64_t pts) {
                      std::lock_guard<std::mutex> lock(mutex);
                      packets.push_back({std::move(d), key, pts});
                    },
                    &error)) {
    std::puts("gpu_view_test: SALTATO (nessun encoder GPU)");
    return 0;
  }
  // Metà sinistra rossa, metà destra verde, con una striscia che si muove.
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = kW;
  desc.Height = kH;
  desc.MipLevels = desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  ComPtr<ID3D11Texture2D> texture;
  device->CreateTexture2D(&desc, nullptr, &texture);
  std::vector<uint32_t> image(kW * kH);
  constexpr int kFrames = 60;
  for (int f = 0; f < kFrames; ++f) {
    for (int y = 0; y < kH; ++y)
      for (int x = 0; x < kW; ++x)
        image[static_cast<size_t>(y) * kW + x] =
            y > 600 && (x + f * 8) % 160 < 20 ? 0xFFFFFFFFu
            : x < kW / 2                      ? 0xFFDC1414u
                                              : 0xFF14C814u;
    context->UpdateSubresource(texture.Get(), 0, nullptr, image.data(), kW * 4, 0);
    encoder.Encode(texture.Get(), 1000000 + f * 16667, f == 0 || f == 30);
    Sleep(12);
  }
  Sleep(100);
  encoder.Close();
  Check(packets.size() == kFrames, "campioni codificati");

  HWND hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                              L"STATIC", L"", WS_POPUP, 40, 40, 640, 400,
                              nullptr, nullptr, nullptr, nullptr);
  ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  std::atomic<int> size_w{0};
  {
    GpuVideoView view(hwnd, [&](int w, int) { size_w = w; });
    GpuVideoView::Hud hud;
    hud.w = 100;
    hud.h = 20;
    hud.pixels.assign(2000, 0xFF2020F0u);  // blu
    hud.pieces.push_back({0, 0, 50, 30, 100, 20});
    view.SetHud(std::move(hud), 640, 400);
    Check(view.Push(packets[1].data.data(), packets[1].data.size(),
                    VideoCodec::kH264, false, kW, kH, 0) == GpuVideoView::PushResult::kNeedKeyframe,
          "senza keyframe non si parte");
    Pump(600);  // apertura del driver
    if (view.failed()) {
      std::puts("gpu_view_test: SALTATO (nessun decoder GPU)");
      DestroyWindow(hwnd);
      return 0;
    }
    auto play = [&](size_t from, size_t to) {
      for (size_t i = from; i < to; ++i) {
        view.Push(packets[i].data.data(), packets[i].data.size(),
                  VideoCodec::kH264, packets[i].key, kW, kH, packets[i].pts);
        Pump(16);
      }
      Pump(60);
    };
    play(0, 30);
    std::printf("gpu_view_test: decodificati %llu, mostrati %llu su 30\n",
                static_cast<unsigned long long>(view.decoded()),
                static_cast<unsigned long long>(view.presented()));
    Check(view.decoded() == 30, "tutti i frame decodificati");
    Check(view.presented() >= 28, "tutti i frame mostrati");
    Check(size_w.load() == kW, "dimensione del video comunicata");
    HDC dc = GetDC(hwnd);
    const COLORREF left = GetPixel(dc, 160, 150);
    const COLORREF right = GetPixel(dc, 480, 150);
    const COLORREF bar = GetPixel(dc, 60, 40);
    const COLORREF letterbox = GetPixel(dc, 320, 8);
    ReleaseDC(hwnd, dc);
    std::printf("pixel: sinistra %06lx destra %06lx barra %06lx bordo %06lx (BGR)\n",
                left, right, bar, letterbox);
    Check(Near(left, 220, 20, 20) && Near(right, 20, 200, 20),
          "colori giusti a schermo");
    Check(Near(bar, 32, 32, 240), "barra sopra il video");
    Check(Near(letterbox, 0, 0, 0), "bande nere ai lati del video");

    // Un frame rovinato non deve bloccare il video per sempre.
    view.ResetDecoder();
    Check(view.Push(packets[29].data.data(), packets[29].data.size(),
                    VideoCodec::kH264, false, kW, kH, 0) == GpuVideoView::PushResult::kNeedKeyframe,
          "dopo il riavvio serve un keyframe");
    view.ResetCounters();
    play(30, 60);
    Check(view.decoded() == 30, "riparte dal keyframe successivo");
    SetWindowPos(hwnd, nullptr, 0, 0, 800, 450, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    GpuVideoView::Hud empty;
    view.SetHud(std::move(empty), 800, 450);
    Pump(80);
    dc = GetDC(hwnd);
    Check(Near(GetPixel(dc, 700, 200), 20, 200, 20),
          "finestra ridimensionata: ultimo frame ridisegnato");
    ReleaseDC(hwnd, dc);
  }
  DestroyWindow(hwnd);
  if (failures) return 1;
  std::puts("gpu_view_test: PASS");
  return 0;
}
