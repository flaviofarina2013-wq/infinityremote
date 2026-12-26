#include <winsock2.h>
#include <ws2tcpip.h>

#include "system_info.h"

#include <iphlpapi.h>
#include <powrprof.h>
#include <psapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <tlhelp32.h>
#include <wrl/client.h>

#include <algorithm>
#include <map>

using Microsoft::WRL::ComPtr;

namespace {

std::wstring ReadString(HKEY root, const wchar_t* path, const wchar_t* name) {
  wchar_t text[256]{};
  DWORD size = sizeof(text);
  if (RegGetValueW(root, path, name, RRF_RT_REG_SZ, nullptr, text, &size) !=
      ERROR_SUCCESS) {
    return {};
  }
  std::wstring out = text;
  while (!out.empty() && out.back() == L' ') out.pop_back();
  return out;
}

// I PC assemblati lasciano nel BIOS frasi segnaposto: meglio niente.
std::wstring RealBrand(std::wstring text) {
  constexpr const wchar_t* kFillers[] = {
      L"Default string",      L"To Be Filled By O.E.M.",
      L"System manufacturer", L"System Product Name",
      L"Not Applicable",      L"O.E.M.",
  };
  for (const wchar_t* filler : kFillers) {
    if (_wcsicmp(text.c_str(), filler) == 0) return {};
  }
  return text;
}

uint64_t Ticks(const FILETIME& t) {
  return (static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime;
}

std::wstring WindowsName() {
  constexpr wchar_t kKey[] =
      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
  std::wstring name = ReadString(HKEY_LOCAL_MACHINE, kKey, L"ProductName");
  const std::wstring build =
      ReadString(HKEY_LOCAL_MACHINE, kKey, L"CurrentBuild");
  // Il registro di Windows 11 dice ancora "Windows 10".
  if (_wtoi(build.c_str()) >= 22000 && name.rfind(L"Windows 10", 0) == 0) {
    name.replace(0, 10, L"Windows 11");
  }
  const std::wstring version =
      ReadString(HKEY_LOCAL_MACHINE, kKey, L"DisplayVersion");
  if (!version.empty()) name += L" " + version;
  if (!build.empty()) name += L" (" + build + L")";
  return name;
}

std::vector<std::wstring> LocalAddresses() {
  std::vector<std::wstring> out;
  ULONG size = 32 * 1024;
  std::vector<uint8_t> buffer(size);
  auto* list = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  const ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
                      GAA_FLAG_SKIP_DNS_SERVER;
  ULONG err = GetAdaptersAddresses(AF_INET, flags, nullptr, list, &size);
  if (err == ERROR_BUFFER_OVERFLOW) {
    buffer.resize(size);
    list = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    err = GetAdaptersAddresses(AF_INET, flags, nullptr, list, &size);
  }
  if (err != NO_ERROR) return out;
  for (auto* a = list; a && out.size() < 6; a = a->Next) {
    if (a->OperStatus != IfOperStatusUp ||
        a->IfType == IF_TYPE_SOFTWARE_LOOPBACK) {
      continue;
    }
    for (auto* u = a->FirstUnicastAddress; u; u = u->Next) {
      wchar_t text[64]{};
      const auto* v4 = reinterpret_cast<sockaddr_in*>(u->Address.lpSockaddr);
      if (InetNtopW(AF_INET, &v4->sin_addr, text, 64)) out.push_back(text);
    }
  }
  return out;
}

struct Sample {
  uint64_t cpu = 0;
  uint64_t memory = 0;
  std::wstring name;
};

std::map<DWORD, Sample> SampleProcesses() {
  std::map<DWORD, Sample> out;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return out;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  for (BOOL more = Process32FirstW(snap, &entry); more;
       more = Process32NextW(snap, &entry)) {
    if (entry.th32ProcessID < 8) continue;
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                                 entry.th32ProcessID);
    if (!process) continue;
    Sample s;
    s.name = entry.szExeFile;
    FILETIME created{}, exited{}, kernel{}, user{};
    if (GetProcessTimes(process, &created, &exited, &kernel, &user)) {
      s.cpu = Ticks(kernel) + Ticks(user);
    }
    PROCESS_MEMORY_COUNTERS_EX memory{};
    if (GetProcessMemoryInfo(
            process, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory),
            sizeof(memory))) {
      s.memory = memory.PrivateUsage;
    }
    CloseHandle(process);
    out.emplace(entry.th32ProcessID, std::move(s));
  }
  CloseHandle(snap);
  return out;
}

}  // namespace

SystemOverview ReadSystemOverview() {
  SystemOverview out;
  wchar_t text[256]{};
  DWORD size = 256;
  if (GetComputerNameW(text, &size)) out.computer = text;
  size = 256;
  if (GetUserNameW(text, &size)) out.user = text;
  out.os = WindowsName();

  constexpr wchar_t kBios[] = L"HARDWARE\\DESCRIPTION\\System\\BIOS";
  const std::wstring maker =
      RealBrand(ReadString(HKEY_LOCAL_MACHINE, kBios, L"SystemManufacturer"));
  const std::wstring product =
      RealBrand(ReadString(HKEY_LOCAL_MACHINE, kBios, L"SystemProductName"));
  out.model = maker.empty() || product.empty() ? maker + product
                                               : maker + L" " + product;
  out.cpu = ReadString(HKEY_LOCAL_MACHINE,
                       L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
                       L"ProcessorNameString");
  out.cores = static_cast<int>(GetActiveProcessorCount(ALL_PROCESSOR_GROUPS));

  FILETIME idle0{}, kernel0{}, user0{}, idle1{}, kernel1{}, user1{};
  if (GetSystemTimes(&idle0, &kernel0, &user0)) {
    Sleep(300);
    if (GetSystemTimes(&idle1, &kernel1, &user1)) {
      const uint64_t total = (Ticks(kernel1) - Ticks(kernel0)) +
                             (Ticks(user1) - Ticks(user0));
      const uint64_t idle = Ticks(idle1) - Ticks(idle0);
      if (total > 0 && idle <= total) {
        out.cpu_percent = static_cast<int>((total - idle) * 100 / total);
      }
    }
  }
  MEMORYSTATUSEX memory{};
  memory.dwLength = sizeof(memory);
  if (GlobalMemoryStatusEx(&memory)) {
    out.ram_total = memory.ullTotalPhys;
    out.ram_free = memory.ullAvailPhys;
  }
  out.uptime_seconds = GetTickCount64() / 1000;
  SYSTEM_POWER_STATUS power{};
  if (GetSystemPowerStatus(&power) && !(power.BatteryFlag & 128) &&
      power.BatteryLifePercent <= 100) {
    out.battery = power.BatteryLifePercent;
    out.charging = power.ACLineStatus == 1;
  }
  const DWORD drives = GetLogicalDrives();
  for (int i = 0; i < 26; ++i) {
    if (!(drives & (1u << i))) continue;
    const wchar_t root[] = {static_cast<wchar_t>(L'A' + i), L':', L'\\', 0};
    // Solo i dischi fissi: uno di rete spento bloccherebbe la risposta.
    if (GetDriveTypeW(root) != DRIVE_FIXED) continue;
    ULARGE_INTEGER free{}, total{};
    if (!GetDiskFreeSpaceExW(root, &free, &total, nullptr)) continue;
    out.disks.push_back(
        {std::wstring(root, 2), total.QuadPart, free.QuadPart});
  }
  out.addresses = LocalAddresses();
  return out;
}

std::vector<ProcessInfo> ReadProcesses(size_t limit) {
  const auto before = SampleProcesses();
  const uint64_t start = GetTickCount64();
  Sleep(500);
  const auto after = SampleProcesses();
  const double elapsed =
      static_cast<double>((std::max)(1ull, GetTickCount64() - start)) *
      10000.0 *
      (std::max)(1ul, GetActiveProcessorCount(ALL_PROCESSOR_GROUPS));
  std::vector<ProcessInfo> out;
  for (const auto& [pid, s] : after) {
    ProcessInfo p;
    p.pid = pid;
    p.name = s.name;
    p.memory = s.memory;
    const auto old = before.find(pid);
    if (old != before.end() && s.cpu >= old->second.cpu) {
      p.cpu = (std::min)(
          100.0, static_cast<double>(s.cpu - old->second.cpu) * 100 / elapsed);
    }
    out.push_back(std::move(p));
  }
  std::sort(out.begin(), out.end(),
            [](const ProcessInfo& a, const ProcessInfo& b) {
              return a.memory > b.memory;
            });
  if (out.size() > limit) out.resize(limit);
  return out;
}

bool EndProcessNamed(DWORD pid, const std::wstring& name) {
  if (pid < 8 || pid == GetCurrentProcessId() || name.empty()) return false;
  HANDLE process =
      OpenProcess(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                  pid);
  if (!process) return false;
  wchar_t path[MAX_PATH * 4]{};
  DWORD size = MAX_PATH * 4;
  bool ok = false;
  if (QueryFullProcessImageNameW(process, 0, path, &size)) {
    const wchar_t* file = wcsrchr(path, L'\\');
    file = file ? file + 1 : path;
    ok = _wcsicmp(file, name.c_str()) == 0 && TerminateProcess(process, 1);
  }
  CloseHandle(process);
  return ok;
}

bool SuspendPc() {
  HANDLE token = nullptr;
  if (OpenProcessToken(GetCurrentProcess(),
                       TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    TOKEN_PRIVILEGES privileges{};
    privileges.PrivilegeCount = 1;
    privileges.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    if (LookupPrivilegeValueW(nullptr, L"SeShutdownPrivilege",
                              &privileges.Privileges[0].Luid)) {
      AdjustTokenPrivileges(token, FALSE, &privileges, 0, nullptr, nullptr);
    }
    CloseHandle(token);
  }
  // Sospensione, non ibernazione, e il PC resta riaccendibile dalla rete.
  return SetSuspendState(FALSE, FALSE, FALSE) != FALSE;
}

bool SetWallpaperEnabled(bool on) {
  if (!on) {
    // Già a tinta unita: riaccenderlo dopo farebbe tornare una vecchia
    // immagine che l'utente aveva tolto.
    wchar_t path[MAX_PATH * 2]{};
    if (!SystemParametersInfoW(SPI_GETDESKWALLPAPER, MAX_PATH * 2, path, 0) ||
        path[0] == 0) {
      return false;
    }
  }
  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  HRESULT hr = E_FAIL;
  {
    ComPtr<IDesktopWallpaper> wallpaper;
    hr = CoCreateInstance(CLSID_DesktopWallpaper, nullptr, CLSCTX_ALL,
                          IID_PPV_ARGS(&wallpaper));
    if (SUCCEEDED(hr)) hr = wallpaper->Enable(on ? TRUE : FALSE);
  }
  if (SUCCEEDED(init)) CoUninitialize();
  return SUCCEEDED(hr);
}

bool CreateDesktopShortcut(const std::wstring& name, const std::wstring& args,
                           std::wstring* created) {
  std::wstring file;
  for (const wchar_t c : name) {
    file += (c < 32 || wcschr(L"<>:\"/\\|?*", c)) ? L' ' : c;
  }
  while (!file.empty() && (file.back() == L' ' || file.back() == L'.')) {
    file.pop_back();
  }
  if (file.empty()) return false;
  if (file.size() > 80) file.resize(80);
  PWSTR desktop = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Desktop, 0, nullptr, &desktop))) {
    return false;
  }
  const std::wstring path = std::wstring(desktop) + L"\\" + file + L".lnk";
  CoTaskMemFree(desktop);
  wchar_t exe[MAX_PATH * 2]{};
  GetModuleFileNameW(nullptr, exe, MAX_PATH * 2);

  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  HRESULT hr = E_FAIL;
  {
    ComPtr<IShellLinkW> link;
    ComPtr<IPersistFile> persist;
    if (SUCCEEDED(hr = CoCreateInstance(CLSID_ShellLink, nullptr,
                                        CLSCTX_INPROC_SERVER,
                                        IID_PPV_ARGS(&link))) &&
        SUCCEEDED(hr = link->SetPath(exe)) &&
        SUCCEEDED(hr = link->SetArguments(args.c_str())) &&
        SUCCEEDED(hr = link->SetDescription(L"InfinityRemote")) &&
        SUCCEEDED(hr = link.As(&persist))) {
      hr = persist->Save(path.c_str(), TRUE);
    }
  }
  if (SUCCEEDED(init)) CoUninitialize();
  if (SUCCEEDED(hr) && created) *created = path;
  return SUCCEEDED(hr);
}
