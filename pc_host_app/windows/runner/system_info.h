#ifndef RUNNER_SYSTEM_INFO_H_
#define RUNNER_SYSTEM_INFO_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

// Stato di questo PC per chi lo assiste: solo lettura.
struct DiskInfo {
  std::wstring name;  // es. C:
  uint64_t total = 0;
  uint64_t free = 0;
};

struct SystemOverview {
  std::wstring computer;
  std::wstring user;
  std::wstring os;
  std::wstring model;
  std::wstring cpu;
  int cores = 0;
  int cpu_percent = 0;
  uint64_t ram_total = 0;
  uint64_t ram_free = 0;
  uint64_t uptime_seconds = 0;
  int battery = -1;  // percentuale, -1 = nessuna batteria
  bool charging = false;
  std::vector<DiskInfo> disks;
  std::vector<std::wstring> addresses;
};

struct ProcessInfo {
  DWORD pid = 0;
  std::wstring name;
  uint64_t memory = 0;
  double cpu = 0;  // percentuale di tutto il processore
};

SystemOverview ReadSystemOverview();

// Programmi in esecuzione, dal più pesante. Quelli protetti da Windows restano
// fuori: non si potrebbero comunque chiudere.
std::vector<ProcessInfo> ReadProcesses(size_t limit);

// Chiude il programma solo se il numero appartiene ancora a [name]: Windows
// riusa i numeri. Mai questa app.
bool EndProcessNamed(DWORD pid, const std::wstring& name);

// Sospende il PC; falso se Windows non lo permette.
bool SuspendPc();

// Sfondo del desktop: spento durante la sessione, poi riacceso com'era. Falso
// se non c'era nessuna immagine da togliere: allora non va riacceso.
bool SetWallpaperEnabled(bool on);

// Collegamento sul desktop che apre subito quel dispositivo.
bool CreateDesktopShortcut(const std::wstring& name, const std::wstring& args,
                           std::wstring* created);

#endif  // RUNNER_SYSTEM_INFO_H_
