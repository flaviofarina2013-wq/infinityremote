#include "privacy_shield.h"

#include <cstdio>

#include "monitors.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

PrivacyShield* PrivacyShield::active_ = nullptr;

namespace {
constexpr wchar_t kShieldClass[] = L"InfinityRemotePrivacy";
constexpr UINT kReleased = WM_APP + 1;
}  // namespace

LRESULT CALLBACK PrivacyShield::KeyboardHook(int code, WPARAM wp, LPARAM lp) {
  if (code == HC_ACTION && active_) {
    const auto* key = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lp);
    if ((key->flags & LLKHF_INJECTED) == 0) {
      const bool down = wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN;
      switch (key->vkCode) {
        case VK_CONTROL:
        case VK_LCONTROL:
        case VK_RCONTROL:
          active_->ctrl_ = down;
          break;
        case VK_MENU:
        case VK_LMENU:
        case VK_RMENU:
          active_->alt_ = down;
          break;
        case 'Q':
          if (down && active_->ctrl_ && active_->alt_) {
            PostThreadMessageW(GetCurrentThreadId(), kReleased, 0, 0);
          }
          break;
      }
      return 1;
    }
  }
  return CallNextHookEx(nullptr, code, wp, lp);
}

LRESULT CALLBACK PrivacyShield::MouseHook(int code, WPARAM wp, LPARAM lp) {
  if (code == HC_ACTION && active_ && active_->blocking_.load()) {
    const auto* mouse = reinterpret_cast<const MSLLHOOKSTRUCT*>(lp);
    if ((mouse->flags & LLMHF_INJECTED) == 0) return 1;
  }
  return CallNextHookEx(nullptr, code, wp, lp);
}

LRESULT CALLBACK PrivacyShield::WndProc(HWND hwnd, UINT msg, WPARAM wp,
                                        LPARAM lp) {
  if (msg == WM_PAINT) {
    PAINTSTRUCT ps{};
    HDC dc = BeginPaint(hwnd, &ps);
    RECT rc{};
    GetClientRect(hwnd, &rc);
    FillRect(dc, &rc, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
    wchar_t text[256]{};
    GetWindowTextW(hwnd, text, 256);
    HFONT font = CreateFontW(-20, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                             DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
    HGDIOBJ old = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(150, 150, 158));
    DrawTextW(dc, text, -1, &rc,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    SelectObject(dc, old);
    DeleteObject(font);
    EndPaint(hwnd, &ps);
    return 0;
  }
  if (msg == WM_ERASEBKGND) return 1;
  return DefWindowProcW(hwnd, msg, wp, lp);
}

bool PrivacyShield::Set(bool hide_screen, bool block_input,
                        const std::wstring& message) {
  if (thread_.joinable()) {
    PostThreadMessageW(thread_id_.load(), WM_QUIT, 0, 0);
    thread_.join();
  }
  if (!hide_screen && !block_input) return true;
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  thread_ = std::thread(&PrivacyShield::Run, this, hide_screen, block_input,
                        message, ready);
  WaitForSingleObject(ready, 5000);
  CloseHandle(ready);
  const bool ok = hiding_.load() == hide_screen && blocking_.load() == block_input;
  if (!ok) {
    PostThreadMessageW(thread_id_.load(), WM_QUIT, 0, 0);
    thread_.join();
  }
  return ok;
}

void PrivacyShield::Run(bool hide, bool block, std::wstring message,
                        HANDLE ready) {
  thread_id_ = GetCurrentThreadId();
  MSG msg{};
  PeekMessageW(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
  active_ = this;
  ctrl_ = alt_ = false;

  std::vector<HWND> windows;
  bool hidden = hide;
  if (hide) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = kShieldClass;
    RegisterClassW(&wc);
    std::vector<RECT> areas;
    if (test_area_.right > test_area_.left) {
      areas.push_back(test_area_);
    } else {
      for (const auto& m : ListMonitors()) areas.push_back(m.rect);
    }
    for (const RECT& r : areas) {
      // Trasparente ai clic: quelli del controller arrivano alle finestre sotto.
      HWND hwnd = CreateWindowExW(
          WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE |
              WS_EX_LAYERED | WS_EX_TRANSPARENT,
          kShieldClass, message.c_str(), WS_POPUP, r.left, r.top,
          r.right - r.left, r.bottom - r.top, nullptr, nullptr, wc.hInstance,
          nullptr);
      if (!hwnd) {
        hidden = false;
        break;
      }
      windows.push_back(hwnd);
      SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
      // Prima l'esclusione, poi si mostra: mai un frame nero a chi controlla.
      if (!SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)) {
        fprintf(stderr, "[PRIV] schermo privato non supportato (errore %lu)\n",
                GetLastError());
        hidden = false;
        break;
      }
      ShowWindow(hwnd, SW_SHOWNOACTIVATE);
      UpdateWindow(hwnd);
    }
  }
  HHOOK keyboard = nullptr;
  HHOOK mouse = nullptr;
  if (block) {
    keyboard = SetWindowsHookExW(WH_KEYBOARD_LL, KeyboardHook,
                                 GetModuleHandleW(nullptr), 0);
    mouse = SetWindowsHookExW(WH_MOUSE_LL, MouseHook,
                              GetModuleHandleW(nullptr), 0);
  }
  hiding_ = hide && hidden;
  blocking_ = block && keyboard && mouse;
  SetEvent(ready);

  UINT_PTR timer = SetTimer(nullptr, 0, 500, nullptr);
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    if (msg.message == kReleased && msg.hwnd == nullptr) {
      if (on_released_) on_released_();
      break;
    }
    if (msg.message == WM_TIMER && msg.hwnd == nullptr) {
      // Una finestra aperta dopo può mettersi davanti.
      for (HWND hwnd : windows) {
        SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      }
      continue;
    }
    DispatchMessageW(&msg);
  }
  KillTimer(nullptr, timer);
  if (keyboard) UnhookWindowsHookEx(keyboard);
  if (mouse) UnhookWindowsHookEx(mouse);
  for (HWND hwnd : windows) DestroyWindow(hwnd);
  hiding_ = false;
  blocking_ = false;
  active_ = nullptr;
}
