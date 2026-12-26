#include "whiteboard.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

#include "monitors.h"

namespace {
constexpr wchar_t kBoardClass[] = L"InfinityRemoteWhiteboard";
constexpr UINT kInk = WM_APP + 2;
}  // namespace

LRESULT CALLBACK Whiteboard::WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                     LPARAM lp) {
  if (msg == WM_NCHITTEST) return HTTRANSPARENT;
  return DefWindowProcW(hwnd, msg, wp, lp);
}

RECT Whiteboard::Segment(std::vector<uint32_t>* pixels, int w, int h,
                         double x0, double y0, double x1, double y1,
                         double radius, COLORREF color) {
  const double reach = radius + 1;
  RECT box{};
  box.left = (std::max)(0L, static_cast<LONG>(std::floor((std::min)(x0, x1) - reach)));
  box.top = (std::max)(0L, static_cast<LONG>(std::floor((std::min)(y0, y1) - reach)));
  box.right = (std::min)(static_cast<LONG>(w), static_cast<LONG>(std::ceil((std::max)(x0, x1) + reach)) + 1);
  box.bottom = (std::min)(static_cast<LONG>(h), static_cast<LONG>(std::ceil((std::max)(y0, y1) + reach)) + 1);
  if (box.right <= box.left || box.bottom <= box.top) return RECT{};
  const double dx = x1 - x0, dy = y1 - y0;
  const double length2 = dx * dx + dy * dy;
  const uint32_t r = GetRValue(color), g = GetGValue(color), b = GetBValue(color);
  for (LONG y = box.top; y < box.bottom; ++y) {
    uint32_t* row = pixels->data() + static_cast<size_t>(y) * w;
    for (LONG x = box.left; x < box.right; ++x) {
      double t = length2 > 0 ? ((x - x0) * dx + (y - y0) * dy) / length2 : 0;
      t = (std::max)(0.0, (std::min)(1.0, t));
      const double distance = std::hypot(x - (x0 + t * dx), y - (y0 + t * dy));
      const double cover =
          (std::max)(0.0, (std::min)(1.0, radius + 0.5 - distance));
      const uint32_t a = static_cast<uint32_t>(cover * 255 + 0.5);
      // I pezzi vicini si sovrappongono: conta il più coprente, non la somma.
      if (a == 0 || a < (row[x] >> 24)) continue;
      row[x] = (a << 24) | ((r * a / 255) << 16) | ((g * a / 255) << 8) |
               (b * a / 255);
    }
  }
  return box;
}

void Whiteboard::Draw(const std::wstring& monitor, int stroke, COLORREF color,
                      int width, std::vector<int> points) {
  if (points.size() < 2) return;
  if (thread_.joinable() && monitor != monitor_) Clear();
  if (!thread_.joinable()) {
    RECT area = test_area_;
    if (area.right <= area.left) {
      MonitorEntry found;
      if (!FindMonitor(monitor, &found)) return;
      area = found.rect;
    }
    monitor_ = monitor;
    HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    thread_ = std::thread(&Whiteboard::Run, this, area, ready);
    WaitForSingleObject(ready, 5000);
    CloseHandle(ready);
  }
  auto* ink = new Ink{stroke, color, width, std::move(points)};
  if (!PostThreadMessageW(thread_id_.load(), kInk, 0,
                          reinterpret_cast<LPARAM>(ink))) {
    delete ink;
  }
}

void Whiteboard::Clear() {
  if (!thread_.joinable()) return;
  PostThreadMessageW(thread_id_.load(), WM_QUIT, 0, 0);
  thread_.join();
}

void Whiteboard::Run(RECT area, HANDLE ready) {
  thread_id_ = GetCurrentThreadId();
  MSG msg{};
  PeekMessageW(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
  WNDCLASSW wc{};
  wc.lpfnWndProc = WndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = kBoardClass;
  RegisterClassW(&wc);
  const int w = area.right - area.left;
  const int h = area.bottom - area.top;
  HWND hwnd = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED |
          WS_EX_TRANSPARENT,
      kBoardClass, L"", WS_POPUP, area.left, area.top, w, h, nullptr, nullptr,
      wc.hInstance, nullptr);

  HDC dc = CreateCompatibleDC(nullptr);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = w;
  info.bmiHeader.biHeight = -h;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  HBITMAP bitmap =
      dc ? CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0)
         : nullptr;
  HGDIOBJ old = bitmap ? SelectObject(dc, bitmap) : nullptr;
  std::vector<uint32_t> pixels(bits ? static_cast<size_t>(w) * h : 0, 0);
  SetEvent(ready);

  int last_stroke = 0;
  double last_x = 0, last_y = 0;
  bool has_last = false;
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    if (msg.message == kInk && msg.hwnd == nullptr) {
      std::unique_ptr<Ink> ink(reinterpret_cast<Ink*>(msg.lParam));
      if (!hwnd || !bits) continue;
      if (ink->stroke != last_stroke) has_last = false;
      last_stroke = ink->stroke;
      // Lo spessore segue la risoluzione: uguale su uno schermo 4K.
      const double radius = ink->width * (std::max)(1.0, h / 1080.0) / 2;
      RECT dirty{w, h, 0, 0};
      for (size_t i = 0; i + 1 < ink->points.size(); i += 2) {
        const double x = ink->points[i] * (w - 1) / 65535.0;
        const double y = ink->points[i + 1] * (h - 1) / 65535.0;
        const RECT box =
            Segment(&pixels, w, h, has_last ? last_x : x, has_last ? last_y : y,
                    x, y, radius, ink->color);
        if (box.right > box.left) {
          dirty.left = (std::min)(dirty.left, box.left);
          dirty.top = (std::min)(dirty.top, box.top);
          dirty.right = (std::max)(dirty.right, box.right);
          dirty.bottom = (std::max)(dirty.bottom, box.bottom);
        }
        last_x = x;
        last_y = y;
        has_last = true;
      }
      if (dirty.right <= dirty.left) continue;
      GdiFlush();
      for (LONG y = dirty.top; y < dirty.bottom; ++y) {
        const size_t at = static_cast<size_t>(y) * w + dirty.left;
        std::copy_n(pixels.data() + at, dirty.right - dirty.left,
                    static_cast<uint32_t*>(bits) + at);
      }
      const bool first = !visible_.load();
      POINT source{0, 0};
      POINT target{area.left, area.top};
      SIZE size{w, h};
      BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
      UPDATELAYEREDWINDOWINFO update{};
      update.cbSize = sizeof(update);
      update.pptDst = &target;
      update.psize = &size;
      update.hdcSrc = dc;
      update.pptSrc = &source;
      update.pblend = &blend;
      update.dwFlags = ULW_ALPHA;
      update.prcDirty = first ? nullptr : &dirty;
      if (!UpdateLayeredWindowIndirect(hwnd, &update)) {
        fprintf(stderr, "[LAV] segno non mostrato (errore %lu)\n",
                GetLastError());
        continue;
      }
      if (first) {
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        visible_ = true;
      }
      SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      continue;
    }
    DispatchMessageW(&msg);
  }
  // Segni arrivati mentre si chiudeva.
  while (PeekMessageW(&msg, nullptr, kInk, kInk, PM_REMOVE)) {
    delete reinterpret_cast<Ink*>(msg.lParam);
  }
  if (hwnd) DestroyWindow(hwnd);
  if (old) SelectObject(dc, old);
  if (bitmap) DeleteObject(bitmap);
  if (dc) DeleteDC(dc);
  visible_ = false;
}
