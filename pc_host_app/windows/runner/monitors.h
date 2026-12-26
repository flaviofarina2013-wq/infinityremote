#ifndef RUNNER_MONITORS_H_
#define RUNNER_MONITORS_H_

#include <windows.h>

#include <algorithm>
#include <string>
#include <vector>

// Schermi collegati a questo PC, in coordinate del desktop virtuale.
struct MonitorEntry {
  std::wstring name;  // es. \\.\DISPLAY1
  RECT rect{};
  bool primary = false;
};

inline std::vector<MonitorEntry> ListMonitors() {
  std::vector<MonitorEntry> out;
  EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR monitor, HDC, LPRECT, LPARAM param) -> BOOL {
        MONITORINFOEXW info{};
        info.cbSize = sizeof(info);
        if (GetMonitorInfoW(monitor, &info)) {
          reinterpret_cast<std::vector<MonitorEntry>*>(param)->push_back(
              {info.szDevice, info.rcMonitor,
               (info.dwFlags & MONITORINFOF_PRIMARY) != 0});
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&out));
  std::sort(out.begin(), out.end(),
            [](const MonitorEntry& a, const MonitorEntry& b) {
              if (a.primary != b.primary) return a.primary;
              if (a.rect.left != b.rect.left) return a.rect.left < b.rect.left;
              return a.rect.top < b.rect.top;
            });
  return out;
}

// Schermo con quel nome; se manca (scollegato, nome vuoto) il principale.
inline bool FindMonitor(const std::wstring& name, MonitorEntry* found) {
  const auto all = ListMonitors();
  if (all.empty()) return false;
  *found = all.front();
  if (name.empty()) return true;
  for (const auto& m : all) {
    if (m.name == name) {
      *found = m;
      break;
    }
  }
  return true;
}

// Da 0..65535 sullo schermo mostrato a 0..65535 sull'intero desktop virtuale,
// come vuole SendInput con MOUSEEVENTF_VIRTUALDESK. Senza, con due schermi il
// puntatore finiva nel posto sbagliato.
inline void MapToVirtualDesk(const RECT& area, const RECT& desk, int x, int y,
                             LONG* out_x, LONG* out_y) {
  const auto map = [](LONG from, LONG to, LONG desk_from, LONG desk_to,
                      int norm) -> LONG {
    const int64_t size = (std::max)(1L, to - from);
    const int64_t total = (std::max)(1L, desk_to - desk_from);
    if (size == total) return norm;
    // Il centro del pixel, così l'arrotondamento di Windows non lo sposta.
    const int64_t pixel = (from - desk_from) + (norm * (size - 1) + 32767) / 65535;
    return static_cast<LONG>((pixel * 65536 + 32768) / total);
  };
  *out_x = map(area.left, area.right, desk.left, desk.right, x);
  *out_y = map(area.top, area.bottom, desk.top, desk.bottom, y);
}

#endif  // RUNNER_MONITORS_H_
