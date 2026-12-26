// Prove degli strumenti di sessione: coordinate con più schermi e schermo
// privato (una finestra piccola, senza coprire il desktop di chi lavora).
#include <cstdio>
#include <cstdlib>

#include "monitors.h"
#include "privacy_shield.h"
#include "system_info.h"
#include "whiteboard.h"

namespace {
int failures = 0;
void Check(bool ok, const char* what) {
  printf("%s %s\n", ok ? "OK  " : "FAIL", what);
  if (!ok) ++failures;
}

// Pixel del desktop letto come fa la cattura GDI.
COLORREF ScreenPixel(int x, int y) {
  HDC screen = GetDC(nullptr);
  HDC mem = CreateCompatibleDC(screen);
  HBITMAP bmp = CreateCompatibleBitmap(screen, 1, 1);
  HGDIOBJ old = SelectObject(mem, bmp);
  BitBlt(mem, 0, 0, 1, 1, screen, x, y, SRCCOPY | CAPTUREBLT);
  const COLORREF c = GetPixel(mem, 0, 0);
  SelectObject(mem, old);
  DeleteObject(bmp);
  DeleteDC(mem);
  ReleaseDC(nullptr, screen);
  return c;
}

// Attende che un pixel diventi del colore voluto (al massimo un secondo).
bool WaitPixel(int x, int y, COLORREF wanted) {
  for (int i = 0; i < 50; ++i) {
    if (ScreenPixel(x, y) == wanted) return true;
    Sleep(20);
  }
  return false;
}

void TestSegment() {
  std::vector<uint32_t> px(100 * 100, 0);
  const RECT box = Whiteboard::Segment(&px, 100, 100, 20, 50, 80, 50, 4,
                                       RGB(255, 0, 0));
  Check(px[50 * 100 + 50] == 0xFFFF0000 && px[30 * 100 + 50] == 0 &&
            px[50 * 100 + 10] == 0,
        "tratto pieno al centro, niente fuori");
  Check(box.left <= 16 && box.right >= 84 && box.top <= 46 && box.bottom >= 54,
        "zona da aggiornare completa");
  bool valid = true, soft = false;
  for (const uint32_t p : px) {
    const uint32_t a = p >> 24;
    if (((p >> 16) & 255) > a) valid = false;
    if (a > 0 && a < 255) soft = true;
  }
  Check(valid && soft, "bordi sfumati e colori premoltiplicati");
  const auto once = px;
  Whiteboard::Segment(&px, 100, 100, 20, 50, 80, 50, 4, RGB(255, 0, 0));
  Check(px == once, "ripassare lo stesso tratto non lo scurisce");
  const RECT out = Whiteboard::Segment(&px, 100, 100, -50, -50, -40, -40, 4,
                                       RGB(255, 0, 0));
  Check(out.right <= out.left && px == once, "fuori dallo schermo: niente");
}

void TestSystem() {
  const SystemOverview o = ReadSystemOverview();
  Check(o.os.rfind(L"Windows", 0) == 0 && !o.computer.empty() && o.cores > 0,
        "nome del PC, Windows e processore");
  Check(o.model.find(L"Default string") == std::wstring::npos,
        "niente frasi segnaposto nel modello");
  Check(o.ram_total > o.ram_free && o.ram_free > 0 && !o.disks.empty() &&
            o.disks[0].total >= o.disks[0].free,
        "memoria e dischi");
  Check(o.cpu_percent >= 0 && o.cpu_percent <= 100 && o.uptime_seconds > 0,
        "uso del processore e tempo di accensione");

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION child{};
  wchar_t line[] = L"ping.exe -n 30 127.0.0.1";
  if (!CreateProcessW(nullptr, line, nullptr, nullptr, FALSE, CREATE_NO_WINDOW,
                      nullptr, nullptr, &si, &child)) {
    Check(false, "programma di prova avviato");
    return;
  }
  const auto list = ReadProcesses(100000);
  bool self = false, found = false, sorted = true;
  for (size_t i = 0; i < list.size(); ++i) {
    if (list[i].pid == GetCurrentProcessId()) self = true;
    if (list[i].pid == child.dwProcessId) {
      found = _wcsicmp(list[i].name.c_str(), L"ping.exe") == 0;
    }
    if (i > 0 && list[i].memory > list[i - 1].memory) sorted = false;
  }
  Check(self && found && sorted, "programmi elencati dal più pesante");
  Check(!EndProcessNamed(GetCurrentProcessId(), L"session_tools_test.exe"),
        "questa app non si chiude da sola");
  Check(!EndProcessNamed(child.dwProcessId, L"altro.exe") &&
            WaitForSingleObject(child.hProcess, 0) == WAIT_TIMEOUT,
        "numero giusto ma nome diverso: non si tocca");
  Check(EndProcessNamed(child.dwProcessId, L"PING.EXE") &&
            WaitForSingleObject(child.hProcess, 3000) == WAIT_OBJECT_0,
        "programma chiuso");
  TerminateProcess(child.hProcess, 1);
  CloseHandle(child.hThread);
  CloseHandle(child.hProcess);

  std::wstring path;
  const bool made = CreateDesktopShortcut(L"Prova: InfinityRemote/test",
                                          L"--control --open 123456789", &path);
  Check(made && GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES &&
            path.find(L"Prova  InfinityRemote test.lnk") != std::wstring::npos,
        "collegamento sul desktop");
  if (made) DeleteFileW(path.c_str());
}

// Posizione in pixel che Windows ricava da coordinate assolute.
int BackToPixel(LONG absolute, int origin, int total) {
  return origin + static_cast<int>((static_cast<int64_t>(absolute) * total) / 65536);
}
}  // namespace

int main() {
  SetProcessDPIAware();
  TestSegment();
  TestSystem();
  LONG x = 0, y = 0;
  const RECT one{0, 0, 1920, 1080};
  MapToVirtualDesk(one, one, 12345, 54321, &x, &y);
  Check(x == 12345 && y == 54321, "un solo schermo: coordinate invariate");

  const RECT desk{-1280, 0, 1920, 1080};
  const RECT left{-1280, 0, 0, 1024};
  bool exact = true;
  for (const RECT& area : {one, left}) {
    const int w = area.right - area.left;
    const int h = area.bottom - area.top;
    for (int px = 0; px < w; px += 7) {
      const int norm = static_cast<int>((static_cast<int64_t>(px) * 65535 + (w - 1) / 2) / (w - 1));
      MapToVirtualDesk(area, desk, norm, 0, &x, &y);
      if (BackToPixel(x, desk.left, desk.right - desk.left) != area.left + px) exact = false;
    }
    MapToVirtualDesk(area, desk, 65535, 65535, &x, &y);
    if (BackToPixel(x, desk.left, desk.right - desk.left) != area.right - 1) exact = false;
    if (h != desk.bottom - desk.top &&
        BackToPixel(y, desk.top, desk.bottom - desk.top) != area.bottom - 1) exact = false;
  }
  Check(exact, "due schermi: ogni pixel finisce sullo schermo giusto");

  const auto monitors = ListMonitors();
  Check(!monitors.empty() && monitors.front().primary, "schermi elencati, il principale per primo");
  MonitorEntry found;
  Check(FindMonitor(L"\\\\.\\MANCA", &found) && found.primary, "schermo scollegato: si torna al principale");

  // Una finestra rossa con sopra lo schermo privato: chi cattura vede il rosso.
  const int px = 60, py = 60, size = 90;
  HWND red = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                             L"STATIC", L"", WS_POPUP, px, py, size, size, nullptr,
                             nullptr, GetModuleHandleW(nullptr), nullptr);
  ShowWindow(red, SW_SHOWNOACTIVATE);
  HDC dc = GetDC(red);
  RECT rc{0, 0, size, size};
  HBRUSH brush = CreateSolidBrush(RGB(220, 20, 30));
  FillRect(dc, &rc, brush);
  DeleteObject(brush);
  ReleaseDC(red, dc);
  GdiFlush();
  Sleep(150);
  const COLORREF before = ScreenPixel(px + size / 2, py + size / 2);
  if (before != RGB(220, 20, 30)) {
    printf("SALTA schermo privato: desktop non leggibile (0x%06lx)\n", before);
  } else {
    PrivacyShield shield([] {});
    shield.SetTestArea(RECT{px, py, px + size, py + size});
    const bool on = shield.Set(true, false, L"prova");
    Check(on && shield.hiding(), "schermo privato attivo");
    Sleep(150);
    HWND top = WindowFromPoint(POINT{px + size / 2, py + size / 2});
    wchar_t cls[64]{};
    GetClassNameW(top, cls, 64);
    Check(ScreenPixel(px + size / 2, py + size / 2) == before,
          "chi controlla continua a vedere il desktop");
    Check(top == red || wcscmp(cls, L"InfinityRemotePrivacy") != 0,
          "i clic passano alla finestra sotto");
    HWND shield_window = FindWindowW(L"InfinityRemotePrivacy", nullptr);
    Check(shield_window && IsWindowVisible(shield_window) &&
              GetWindow(red, GW_HWNDPREV) != nullptr,
          "la finestra nera sta davanti");
    shield.Set(false, false, L"");
    Check(!shield.hiding() && !FindWindowW(L"InfinityRemotePrivacy", nullptr),
          "schermo privato tolto");
  }
  if (before == RGB(220, 20, 30)) {
    Whiteboard board;
    board.SetTestArea(RECT{px, py, px + size, py + size});
    const int mid = 32768;
    board.Draw(L"", 1, RGB(0, 200, 0), 10, {6000, mid, mid, mid});
    // Il seguito dello stesso tratto riparte da dove era arrivato.
    board.Draw(L"", 1, RGB(0, 200, 0), 10, {60000, mid});
    Check(WaitPixel(px + size / 2, py + size / 2, RGB(0, 200, 0)) &&
              WaitPixel(px + size * 3 / 4, py + size / 2, RGB(0, 200, 0)),
          "i segni si vedono nella cattura");
    Check(ScreenPixel(px + size / 2, py + 10) == before,
          "fuori dai segni si vede il desktop");
    // Un controllo STATIC non riceve clic: basta che non li prenda la lavagna.
    wchar_t under[64]{};
    GetClassNameW(WindowFromPoint(POINT{px + size / 2, py + size / 2}), under, 64);
    Check(wcscmp(under, L"InfinityRemoteWhiteboard") != 0,
          "i clic attraversano la lavagna");
    board.Clear();
    Check(!board.visible() &&
              WaitPixel(px + size / 2, py + size / 2, before),
          "lavagna cancellata");
    board.Draw(L"", 2, RGB(0, 0, 220), 10, {mid, mid});
    Check(WaitPixel(px + size / 2, py + size / 2, RGB(0, 0, 220)),
          "si disegna di nuovo dopo aver cancellato");
  }
  DestroyWindow(red);
  printf(failures ? "%d prove fallite\n" : "Strumenti di sessione: prove superate\n", failures);
  return failures ? 1 : 0;
}
