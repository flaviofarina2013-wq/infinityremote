#ifndef RUNNER_WHITEBOARD_H_
#define RUNNER_WHITEBOARD_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>
#include <thread>
#include <vector>

// Lavagna: segni disegnati da chi controlla sopra lo schermo di questo PC.
//
// La finestra sta davanti a tutto ma è trasparente ai clic e non prende mai il
// focus. A differenza dello schermo privato viene catturata, così chi disegna
// vede i segni dove li vede chi è davanti al PC.
class Whiteboard {
 public:
  Whiteboard() = default;
  ~Whiteboard() { Clear(); }
  Whiteboard(const Whiteboard&) = delete;
  Whiteboard& operator=(const Whiteboard&) = delete;

  // [points] sono coppie x, y tra 0 e 65535 sullo schermo [monitor].
  void Draw(const std::wstring& monitor, int stroke, COLORREF color, int width,
            std::vector<int> points);
  // Toglie tutto e chiude la finestra.
  void Clear();
  bool visible() const { return visible_.load(); }

  // Tratto con i bordi sfumati in un'immagine BGRA premoltiplicata.
  static RECT Segment(std::vector<uint32_t>* pixels, int w, int h, double x0,
                      double y0, double x1, double y1, double radius,
                      COLORREF color);

  // Solo per le prove: un'area piccola invece di uno schermo.
  void SetTestArea(const RECT& area) { test_area_ = area; }

 private:
  struct Ink {
    int stroke;
    COLORREF color;
    int width;
    std::vector<int> points;
  };
  void Run(RECT area, HANDLE ready);
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  std::thread thread_;
  std::atomic<DWORD> thread_id_{0};
  std::atomic<bool> visible_{false};
  std::wstring monitor_;
  RECT test_area_{};
};

#endif  // RUNNER_WHITEBOARD_H_
