#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <fcntl.h>
#include <io.h>
#include <sys/stat.h>
#include <share.h>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// In release non c'è una console: i log nativi di encoder/decoder ("[PIPE]",
// "[CTRL]") vengono scritti in %LOCALAPPDATA%\RemoteControlHost\native.log
// accanto ai log dell'app, così si può capire quale encoder è attivo.
void RedirectStderrToLog() {
  wchar_t* app_data = nullptr;
  size_t len = 0;
  if (_wdupenv_s(&app_data, &len, L"LOCALAPPDATA") != 0 || !app_data) return;
  std::wstring dir = app_data;
  free(app_data);
  dir += L"\\RemoteControlHost";
  CreateDirectoryW(dir.c_str(), nullptr);
  const std::wstring path = dir + L"\\native.log";
  // In un processo GUI senza console stderr non ha un descrittore valido:
  // prima lo si aggancia a NUL (crea il descrittore del FILE), poi lo si
  // sostituisce con il file aperto in condivisione. Cosi' i log nativi
  // restano leggibili (es. con Blocco note) mentre l'app e' aperta.
  FILE* ignore = nullptr;
  if (_wfreopen_s(&ignore, L"NUL", L"a", stderr) != 0) return;
  const int target = _fileno(stderr);
  if (target < 0) return;
  int fd = -1;
  if (_wsopen_s(&fd, path.c_str(),
                _O_WRONLY | _O_CREAT | _O_APPEND | _O_TEXT, _SH_DENYNO,
                _S_IREAD | _S_IWRITE) != 0 || fd < 0) {
    return;
  }
  if (_dup2(fd, target) == 0) {
    setvbuf(stderr, nullptr, _IONBF, 0);
  }
  _close(fd);
}

// Windows 11 rallenta i programmi con la finestra coperta o ridotta a icona e
// ignora timeBeginPeriod(1): i timer passano da 1 a 15 ms. Un PC controllato
// sta quasi sempre così, e video e file partirebbero a scatti.
void StayResponsiveInBackground() {
  constexpr ULONG kExecutionSpeed = 0x1;
  constexpr ULONG kIgnoreTimerResolution = 0x4;
  PROCESS_POWER_THROTTLING_STATE state{};
  state.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
  state.ControlMask = kExecutionSpeed | kIgnoreTimerResolution;
  if (SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling,
                            &state, sizeof(state))) {
    return;
  }
  // Windows 10 non conosce la seconda opzione.
  state.ControlMask = kExecutionSpeed;
  SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state,
                        sizeof(state));
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  RedirectStderrToLog();
  StayResponsiveInBackground();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"InfinityRemote PC", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
