#ifndef RUNNER_SYSTEM_TOOLS_H_
#define RUNNER_SYSTEM_TOOLS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <shellapi.h>

#include <atomic>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "privacy_shield.h"
#include "whiteboard.h"

// Salva un'immagine BGRA (riga dall'alto) come PNG.
bool SavePng(const std::wstring& path, const std::vector<uint8_t>& bgra,
             int width, int height);

// Funzioni di Windows usate dagli strumenti di sessione: schermi, cestino,
// scelta dei file, schermo privato, icona vicino all'orologio, avvio
// automatico, protezione delle password salvate.
class SystemTools {
 public:
  SystemTools(flutter::BinaryMessenger* messenger, HWND window);
  ~SystemTools();

  // Vero se il messaggio era per gli strumenti (icona, lavori finiti).
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                     LRESULT* result);

 private:
  using Result = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  // Esegue [work] fuori dal thread dell'interfaccia e consegna la risposta.
  void RunAsync(Result result, std::function<flutter::EncodableValue()> work);
  void Post(std::function<void()> task);
  void SetTray(bool on);
  void ShowMainWindow();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
  PrivacyShield shield_;
  Whiteboard board_;
  bool tray_ = false;
  bool quitting_ = false;
  NOTIFYICONDATAW icon_{};
  UINT taskbar_created_ = 0;
  std::wstring label_open_ = L"Apri";
  std::wstring label_quit_ = L"Esci";
  std::shared_ptr<std::atomic<bool>> alive_ =
      std::make_shared<std::atomic<bool>>(true);

  static constexpr UINT kTaskMessage = WM_APP + 0x55;
  static constexpr UINT kTrayMessage = WM_APP + 0x56;
};

#endif  // RUNNER_SYSTEM_TOOLS_H_
