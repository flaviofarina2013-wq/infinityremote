#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <io.h>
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
  // _SH_DENYNO: il file resta leggibile (es. con Blocco note) mentre l'app è
  // aperta, così si può inviare il log senza chiuderla.
  FILE* f = _wfsopen(path.c_str(), L"a", _SH_DENYNO);
  if (f) {
    _dup2(_fileno(f), _fileno(stderr));
    fclose(f);
    setvbuf(stderr, nullptr, _IONBF, 0);
  }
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
