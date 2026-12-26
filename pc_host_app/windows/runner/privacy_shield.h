#ifndef RUNNER_PRIVACY_SHIELD_H_
#define RUNNER_PRIVACY_SHIELD_H_

#include <windows.h>

#include <atomic>
#include <functional>
#include <string>
#include <thread>
#include <vector>

// Schermo privato e blocco di mouse e tastiera locali durante una sessione.
//
// Le finestre nere stanno sopra a tutto ma sono escluse dalla cattura: chi è
// davanti al PC vede nero, chi controlla vede il desktop. Il blocco ignora solo
// l'input fisico, non quello inviato dal controller.
//
// Chi è davanti al PC può sempre riprendersi il controllo con Ctrl+Alt+Q (o con
// Ctrl+Alt+Canc, che Windows non lascia intercettare); se l'app si chiude tutto
// torna normale da solo.
class PrivacyShield {
 public:
  // [on_released] arriva dal thread interno quando l'utente locale lo toglie.
  explicit PrivacyShield(std::function<void()> on_released)
      : on_released_(std::move(on_released)) {}
  ~PrivacyShield() { Set(false, false, L""); }
  PrivacyShield(const PrivacyShield&) = delete;
  PrivacyShield& operator=(const PrivacyShield&) = delete;

  // Falso se Windows non permette di escludere le finestre dalla cattura (prima
  // di Windows 10 2004): lo schermo diventerebbe nero anche per chi controlla.
  bool Set(bool hide_screen, bool block_input, const std::wstring& message);
  bool hiding() const { return hiding_.load(); }
  bool blocking() const { return blocking_.load(); }

  // Solo per le prove: un'area piccola invece di tutti gli schermi.
  void SetTestArea(const RECT& area) { test_area_ = area; }

 private:
  void Run(bool hide, bool block, std::wstring message, HANDLE ready);
  static LRESULT CALLBACK KeyboardHook(int code, WPARAM wp, LPARAM lp);
  static LRESULT CALLBACK MouseHook(int code, WPARAM wp, LPARAM lp);
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  std::function<void()> on_released_;
  std::thread thread_;
  std::atomic<DWORD> thread_id_{0};
  std::atomic<bool> hiding_{false};
  std::atomic<bool> blocking_{false};
  RECT test_area_{};
  bool ctrl_ = false;
  bool alt_ = false;
  static PrivacyShield* active_;
};

#endif  // RUNNER_PRIVACY_SHIELD_H_
