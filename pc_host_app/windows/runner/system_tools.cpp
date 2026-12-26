#include <winsock2.h>
#include <ws2tcpip.h>

#include "system_tools.h"

#include <dpapi.h>
#include <iphlpapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstdio>
#include <thread>

#include "monitors.h"
#include "system_info.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunName[] = L"InfinityRemote";

std::wstring ToWide(const std::string& s) {
  if (s.empty()) return {};
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                    static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n);
  return out;
}

std::string ToUtf8(const std::wstring& s) {
  if (s.empty()) return {};
  const int n =
      WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                          nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n, nullptr, nullptr);
  return out;
}

template <typename T>
T Arg(const EncodableMap* args, const char* key, T fallback) {
  if (!args) return fallback;
  const auto it = args->find(EncodableValue(key));
  if (it == args->end()) return fallback;
  if (const auto* v = std::get_if<T>(&it->second)) return *v;
  return fallback;
}

bool MoveToTrash(const std::wstring& path) {
  // SHFileOperation vuole un doppio terminatore.
  std::wstring from = path;
  from.push_back(L'\0');
  SHFILEOPSTRUCTW op{};
  op.wFunc = FO_DELETE;
  op.pFrom = from.c_str();
  op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI |
              FOF_WANTNUKEWARNING;
  return SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted;
}

EncodableValue PickFiles(HWND owner, bool folder) {
  EncodableList out;
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  {
    ComPtr<IFileOpenDialog> dialog;
    if (SUCCEEDED(CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                   CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&dialog)))) {
      DWORD options = 0;
      dialog->GetOptions(&options);
      options |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR;
      options |= folder ? FOS_PICKFOLDERS : FOS_ALLOWMULTISELECT;
      dialog->SetOptions(options);
      ComPtr<IShellItemArray> items;
      if (SUCCEEDED(dialog->Show(owner)) &&
          SUCCEEDED(dialog->GetResults(&items))) {
        DWORD count = 0;
        items->GetCount(&count);
        for (DWORD i = 0; i < count; ++i) {
          ComPtr<IShellItem> item;
          PWSTR path = nullptr;
          if (SUCCEEDED(items->GetItemAt(i, &item)) &&
              SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
            out.push_back(EncodableValue(ToUtf8(path)));
            CoTaskMemFree(path);
          }
        }
      }
    }
  }
  CoUninitialize();
  return EncodableValue(out);
}

// Indirizzi fisici delle schede attive: servono per riaccendere il PC (WoL).
EncodableValue MacAddresses() {
  EncodableList out;
  ULONG size = 32 * 1024;
  std::vector<uint8_t> buffer(size);
  auto* list = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
  const ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
                      GAA_FLAG_SKIP_DNS_SERVER | GAA_FLAG_INCLUDE_GATEWAYS;
  ULONG err = GetAdaptersAddresses(AF_INET, flags, nullptr, list, &size);
  if (err == ERROR_BUFFER_OVERFLOW) {
    buffer.resize(size);
    list = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    err = GetAdaptersAddresses(AF_INET, flags, nullptr, list, &size);
  }
  if (err != NO_ERROR) return EncodableValue(out);
  for (auto* a = list; a; a = a->Next) {
    if (a->OperStatus != IfOperStatusUp || a->PhysicalAddressLength != 6 ||
        !a->FirstGatewayAddress ||
        (a->IfType != IF_TYPE_ETHERNET_CSMACD &&
         a->IfType != IF_TYPE_IEEE80211)) {
      continue;
    }
    char mac[18];
    snprintf(mac, sizeof(mac), "%02X:%02X:%02X:%02X:%02X:%02X",
             a->PhysicalAddress[0], a->PhysicalAddress[1],
             a->PhysicalAddress[2], a->PhysicalAddress[3],
             a->PhysicalAddress[4], a->PhysicalAddress[5]);
    out.push_back(EncodableValue(std::string(mac)));
  }
  return EncodableValue(out);
}

EncodableValue Text(const std::wstring& s) { return EncodableValue(ToUtf8(s)); }

EncodableValue Overview() {
  const SystemOverview o = ReadSystemOverview();
  EncodableList disks;
  for (const auto& d : o.disks) {
    disks.push_back(EncodableValue(EncodableMap{
        {EncodableValue("name"), Text(d.name)},
        {EncodableValue("total"),
         EncodableValue(static_cast<int64_t>(d.total))},
        {EncodableValue("free"), EncodableValue(static_cast<int64_t>(d.free))},
    }));
  }
  EncodableList addresses;
  for (const auto& a : o.addresses) addresses.push_back(Text(a));
  return EncodableValue(EncodableMap{
      {EncodableValue("computer"), Text(o.computer)},
      {EncodableValue("user"), Text(o.user)},
      {EncodableValue("os"), Text(o.os)},
      {EncodableValue("model"), Text(o.model)},
      {EncodableValue("cpu"), Text(o.cpu)},
      {EncodableValue("cores"), EncodableValue(o.cores)},
      {EncodableValue("load"), EncodableValue(o.cpu_percent)},
      {EncodableValue("ram"),
       EncodableValue(static_cast<int64_t>(o.ram_total))},
      {EncodableValue("ramFree"),
       EncodableValue(static_cast<int64_t>(o.ram_free))},
      {EncodableValue("uptime"),
       EncodableValue(static_cast<int64_t>(o.uptime_seconds))},
      {EncodableValue("battery"), EncodableValue(o.battery)},
      {EncodableValue("charging"), EncodableValue(o.charging)},
      {EncodableValue("disks"), EncodableValue(disks)},
      {EncodableValue("ips"), EncodableValue(addresses)},
  });
}

EncodableValue Processes() {
  EncodableList list;
  for (const auto& p : ReadProcesses(200)) {
    list.push_back(EncodableValue(EncodableMap{
        {EncodableValue("pid"), EncodableValue(static_cast<int>(p.pid))},
        {EncodableValue("name"), Text(p.name)},
        {EncodableValue("mem"), EncodableValue(static_cast<int64_t>(p.memory))},
        {EncodableValue("cpu"), EncodableValue(p.cpu)},
    }));
  }
  return EncodableValue(list);
}

bool SetAutostart(bool on) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr, 0, KEY_SET_VALUE,
                      nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  LSTATUS status = ERROR_SUCCESS;
  if (on) {
    wchar_t exe[MAX_PATH * 2]{};
    GetModuleFileNameW(nullptr, exe, MAX_PATH * 2);
    const std::wstring command = L"\"" + std::wstring(exe) + L"\" --tray";
    status = RegSetValueExW(
        key, kRunName, 0, REG_SZ,
        reinterpret_cast<const BYTE*>(command.c_str()),
        static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  } else {
    status = RegDeleteValueW(key, kRunName);
    if (status == ERROR_FILE_NOT_FOUND) status = ERROR_SUCCESS;
  }
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

bool HasAutostart() {
  return RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunName, RRF_RT_REG_SZ,
                      nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

// Le password salvate si leggono solo dallo stesso utente di questo PC.
EncodableValue Protect(const std::vector<uint8_t>& data, bool protect) {
  DATA_BLOB in{static_cast<DWORD>(data.size()),
               const_cast<BYTE*>(data.data())};
  DATA_BLOB out{};
  const BOOL ok =
      protect ? CryptProtectData(&in, L"InfinityRemote", nullptr, nullptr,
                                 nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)
              : CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr,
                                   CRYPTPROTECT_UI_FORBIDDEN, &out);
  if (!ok) return EncodableValue();
  std::vector<uint8_t> bytes(out.pbData, out.pbData + out.cbData);
  LocalFree(out.pbData);
  return EncodableValue(bytes);
}

}  // namespace

bool SavePng(const std::wstring& path, const std::vector<uint8_t>& bgra,
             int width, int height) {
  if (width <= 0 || height <= 0 ||
      bgra.size() < static_cast<size_t>(width) * height * 4) {
    return false;
  }
  const HRESULT init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT hr = E_FAIL;
  {
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGR;
    ComPtr<IWICBitmap> bitmap;
    const UINT stride = static_cast<UINT>(width) * 4;
    if (SUCCEEDED(hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                        CLSCTX_INPROC_SERVER,
                                        IID_PPV_ARGS(&factory))) &&
        SUCCEEDED(hr = factory->CreateBitmapFromMemory(
                      width, height, format, stride, stride * height,
                      const_cast<BYTE*>(bgra.data()), &bitmap)) &&
        SUCCEEDED(hr = factory->CreateStream(&stream)) &&
        SUCCEEDED(hr = stream->InitializeFromFilename(path.c_str(),
                                                      GENERIC_WRITE)) &&
        SUCCEEDED(hr = factory->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                              &encoder)) &&
        SUCCEEDED(hr = encoder->Initialize(stream.Get(),
                                           WICBitmapEncoderNoCache)) &&
        SUCCEEDED(hr = encoder->CreateNewFrame(&frame, nullptr)) &&
        SUCCEEDED(hr = frame->Initialize(nullptr)) &&
        SUCCEEDED(hr = frame->SetSize(width, height)) &&
        SUCCEEDED(hr = frame->WriteSource(bitmap.Get(), nullptr)) &&
        SUCCEEDED(hr = frame->Commit())) {
      hr = encoder->Commit();
    }
  }
  if (SUCCEEDED(init)) CoUninitialize();
  return SUCCEEDED(hr);
}

SystemTools::SystemTools(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), shield_([this] {
        Post([this] {
          channel_->InvokeMethod("onPrivacyReleased", nullptr);
        });
      }) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "com.remotecontrol/system_tools",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
}

SystemTools::~SystemTools() {
  *alive_ = false;
  SetTray(false);
}

void SystemTools::Post(std::function<void()> task) {
  auto* boxed = new std::function<void()>(std::move(task));
  if (!PostMessageW(window_, kTaskMessage, 0,
                    reinterpret_cast<LPARAM>(boxed))) {
    delete boxed;
  }
}

void SystemTools::RunAsync(Result result,
                           std::function<EncodableValue()> work) {
  std::thread([this, alive = alive_, result, work = std::move(work)] {
    EncodableValue value = work();
    if (!*alive) return;
    Post([alive, result, value = std::move(value)] {
      if (*alive) result->Success(value);
    });
  }).detach();
}

void SystemTools::SetTray(bool on) {
  if (on == tray_) return;
  if (on) {
    icon_ = {};
    icon_.cbSize = sizeof(icon_);
    icon_.hWnd = window_;
    icon_.uID = 1;
    icon_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    icon_.uCallbackMessage = kTrayMessage;
    icon_.hIcon = reinterpret_cast<HICON>(
        LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(101),
                   IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                   GetSystemMetrics(SM_CYSMICON), LR_SHARED));
    if (!icon_.hIcon) icon_.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
    wcscpy_s(icon_.szTip, L"InfinityRemote");
    tray_ = Shell_NotifyIconW(NIM_ADD, &icon_) != FALSE;
  } else {
    Shell_NotifyIconW(NIM_DELETE, &icon_);
    tray_ = false;
  }
}

void SystemTools::ShowMainWindow() {
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window_);
}

bool SystemTools::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                                LRESULT* result) {
  *result = 0;
  if (message == kTaskMessage) {
    std::unique_ptr<std::function<void()>> task(
        reinterpret_cast<std::function<void()>*>(lparam));
    if (task && *task) (*task)();
    return true;
  }
  if (message == taskbar_created_ && taskbar_created_ != 0 && tray_) {
    // Explorer riavviato: l'icona va rimessa.
    tray_ = false;
    SetTray(true);
    return false;
  }
  // L'installer degli aggiornamenti chiede di uscire: niente icona accanto
  // all'orologio, altrimenti i file resterebbero occupati.
  if ((message == WM_QUERYENDSESSION || message == WM_ENDSESSION) &&
      (lparam & ENDSESSION_CLOSEAPP)) {
    quitting_ = message == WM_QUERYENDSESSION || wparam != 0;
    if (message == WM_ENDSESSION && quitting_) {
      PostMessageW(window_, WM_CLOSE, 0, 0);
    }
    return false;
  }
  if (message == WM_CLOSE && tray_ && !quitting_) {
    ShowWindow(window_, SW_HIDE);
    return true;
  }
  if (message == kTrayMessage) {
    const UINT event = LOWORD(lparam);
    if (event == WM_LBUTTONUP || event == WM_LBUTTONDBLCLK) {
      ShowMainWindow();
    } else if (event == WM_RBUTTONUP) {
      HMENU menu = CreatePopupMenu();
      AppendMenuW(menu, MF_STRING, 1, label_open_.c_str());
      AppendMenuW(menu, MF_STRING, 2, label_quit_.c_str());
      POINT pt{};
      GetCursorPos(&pt);
      SetForegroundWindow(window_);
      const int choice =
          TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                         pt.x, pt.y, 0, window_, nullptr);
      DestroyMenu(menu);
      if (choice == 1) ShowMainWindow();
      if (choice == 2) {
        quitting_ = true;
        PostMessageW(window_, WM_CLOSE, 0, 0);
      }
    }
    return true;
  }
  return false;
}

void SystemTools::HandleMethodCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<EncodableMap>(call.arguments());

  if (method == "monitors") {
    EncodableList list;
    for (const auto& m : ListMonitors()) {
      list.push_back(EncodableValue(EncodableMap{
          {EncodableValue("name"), EncodableValue(ToUtf8(m.name))},
          {EncodableValue("w"),
           EncodableValue(static_cast<int>(m.rect.right - m.rect.left))},
          {EncodableValue("h"),
           EncodableValue(static_cast<int>(m.rect.bottom - m.rect.top))},
          {EncodableValue("primary"), EncodableValue(m.primary)},
      }));
    }
    result->Success(EncodableValue(list));
  } else if (method == "macs") {
    RunAsync(std::move(result), MacAddresses);
  } else if (method == "trash") {
    RunAsync(std::move(result),
             [path = ToWide(Arg<std::string>(args, "path", ""))] {
               return EncodableValue(!path.empty() && MoveToTrash(path));
             });
  } else if (method == "pick") {
    RunAsync(std::move(result),
             [owner = window_, folder = Arg<bool>(args, "folder", false)] {
               return PickFiles(owner, folder);
             });
  } else if (method == "lock") {
    result->Success(EncodableValue(LockWorkStation() != FALSE));
  } else if (method == "run") {
    // Solo programmi di Windows scelti dall'app, mai testo dalla rete.
    const std::wstring file = ToWide(Arg<std::string>(args, "file", ""));
    RunAsync(std::move(result), [file] {
      const auto code = reinterpret_cast<INT_PTR>(ShellExecuteW(
          nullptr, L"open", file.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
      return EncodableValue(code > 32);
    });
  } else if (method == "privacy") {
    const bool ok =
        shield_.Set(Arg<bool>(args, "hide", false),
                    Arg<bool>(args, "block", false),
                    ToWide(Arg<std::string>(args, "text", "")));
    result->Success(EncodableValue(ok));
  } else if (method == "system") {
    RunAsync(std::move(result), Overview);
  } else if (method == "processes") {
    RunAsync(std::move(result), Processes);
  } else if (method == "endProcess") {
    RunAsync(std::move(result), [pid = Arg<int>(args, "pid", 0),
                                 name = ToWide(Arg<std::string>(args, "name",
                                                                ""))] {
      return EncodableValue(EndProcessNamed(static_cast<DWORD>(pid), name));
    });
  } else if (method == "suspend") {
    RunAsync(std::move(result), [] { return EncodableValue(SuspendPc()); });
  } else if (method == "wallpaper") {
    RunAsync(std::move(result), [on = Arg<bool>(args, "on", true)] {
      return EncodableValue(SetWallpaperEnabled(on));
    });
  } else if (method == "shortcut") {
    RunAsync(std::move(result),
             [name = ToWide(Arg<std::string>(args, "name", "")),
              line = ToWide(Arg<std::string>(args, "args", ""))] {
               std::wstring path;
               return CreateDesktopShortcut(name, line, &path)
                          ? Text(path)
                          : EncodableValue();
             });
  } else if (method == "draw") {
    const int rgb = Arg<int>(args, "color", 0xFF3B30);
    const auto points = Arg<std::vector<int32_t>>(args, "points", {});
    board_.Draw(ToWide(Arg<std::string>(args, "monitor", "")),
                Arg<int>(args, "stroke", 0),
                RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255),
                Arg<int>(args, "width", 6),
                std::vector<int>(points.begin(), points.end()));
    result->Success(EncodableValue(true));
  } else if (method == "clearDrawing") {
    board_.Clear();
    result->Success(EncodableValue(true));
  } else if (method == "protect" || method == "unprotect") {
    result->Success(
        Protect(Arg<std::vector<uint8_t>>(args, "data", {}),
                method == "protect"));
  } else if (method == "setAutostart") {
    result->Success(EncodableValue(SetAutostart(Arg<bool>(args, "on", false))));
  } else if (method == "hasAutostart") {
    result->Success(EncodableValue(HasAutostart()));
  } else if (method == "setTray") {
    label_open_ = ToWide(Arg<std::string>(args, "open", "Apri"));
    label_quit_ = ToWide(Arg<std::string>(args, "quit", "Esci"));
    SetTray(Arg<bool>(args, "on", false));
    result->Success(EncodableValue(tray_));
  } else if (method == "attention") {
    // Richiama lo sguardo senza rubare il focus a chi sta scrivendo.
    if (Arg<bool>(args, "show", false) && !IsWindowVisible(window_)) {
      ShowWindow(window_, SW_SHOWNOACTIVATE);
    }
    FLASHWINFO flash{sizeof(flash), window_, FLASHW_ALL | FLASHW_TIMERNOFG, 4,
                     0};
    FlashWindowEx(&flash);
    result->Success(EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}
