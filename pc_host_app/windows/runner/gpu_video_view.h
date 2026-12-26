#ifndef RUNNER_GPU_VIDEO_VIEW_H_
#define RUNNER_GPU_VIDEO_VIEW_H_

#include <d3d11_1.h>
#include <dxgi1_2.h>
#include <windows.h>
#include <wrl/client.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "frame_pacer.h"
#include "gpu_video_processor.h"
#include "mf_video_decoder.h"

// Video remoto nella finestra del controller PC, tutto sulla GPU: un thread
// decodifica e presenta subito il frame, senza passare per ffmpeg
// né per la memoria di sistema (8 MB per immagine).
//
// Il thread dell'interfaccia non aspetta mai questo thread: consegna frame,
// barra e dimensioni, e basta.
class GpuVideoView {
 public:
  enum class PushResult { kAccepted, kNeedKeyframe, kQueueFull, kFailed };

  // Barra e testi disegnati con GDI dal thread dell'interfaccia. Ogni pezzo è
  // un rettangolo pieno da copiare sopra il video.
  struct Hud {
    struct Piece {
      int src_x, src_y, dst_x, dst_y, w, h;
    };
    std::vector<uint32_t> pixels;
    int w = 0;
    int h = 0;
    std::vector<Piece> pieces;
  };

  // [on_size] arriva dal thread video quando cambia la dimensione del video
  // mostrato (anche al primo frame).
  GpuVideoView(HWND hwnd, std::function<void(int, int)> on_size);
  ~GpuVideoView();
  GpuVideoView(const GpuVideoView&) = delete;
  GpuVideoView& operator=(const GpuVideoView&) = delete;

  PushResult Push(const uint8_t* data, size_t size, VideoCodec codec,
                  bool keyframe, int width, int height, int64_t pts_us);
  // Riparte dal prossimo keyframe con un decoder nuovo.
  void ResetDecoder();
  void SetHud(Hud&& hud, int client_w, int client_h);

  // Copia l'immagine mostrata adesso, a piena risoluzione (BGRA). Aspetta il
  // thread video per al massimo mezzo secondo.
  bool Snapshot(std::vector<uint8_t>* bgra, int* width, int* height);

  // Vero se la GPU non ce la fa: il chiamante passa al decoder di riserva.
  bool failed() const { return failed_.load(); }
  uint64_t decoded() const { return decoded_.load(); }
  uint64_t presented() const { return presented_.load(); }
  void ResetCounters() {
    decoded_ = 0;
    presented_ = 0;
  }

 private:
  struct Job {
    std::vector<uint8_t> data;
    VideoCodec codec = VideoCodec::kH264;
    bool keyframe = false;
    int width = 0;
    int height = 0;
    int64_t pts_us = 0;
  };
  static constexpr size_t kMaxQueuedFrames = 90;

  void Run();
  bool InitDevice();
  void ReleaseDevice();
  bool EnsureDecoder(const Job& job);
  bool KeepFrame(ID3D11Texture2D* texture, UINT slice, int width, int height);
  void Render();
  bool ReadFrame(std::vector<uint8_t>* bgra);
  void WaitUntil(int64_t local_us);
  static int64_t NowUs();

  HWND hwnd_;
  std::function<void(int, int)> on_size_;
  std::thread thread_;
  std::mutex mutex_;
  std::condition_variable cv_;
  bool stop_ = false;
  std::deque<Job> queue_;
  bool need_keyframe_ = true;
  bool reset_decoder_ = false;
  bool repaint_ = false;
  struct SnapshotRequest {
    std::vector<uint8_t> bgra;
    int width = 0;
    int height = 0;
    bool done = false;
  };
  std::shared_ptr<SnapshotRequest> snapshot_;
  std::condition_variable snapshot_cv_;
  bool hud_changed_ = false;
  Hud hud_;
  int client_w_ = 0;
  int client_h_ = 0;
  std::atomic<bool> failed_{false};
  std::atomic<uint64_t> decoded_{0};
  std::atomic<uint64_t> presented_{0};

  // Solo thread video.
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<IDXGISwapChain> swapchain_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> back_buffer_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> hud_texture_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> frame_;
  std::vector<Hud::Piece> hud_pieces_;
  int swap_w_ = 0;
  int swap_h_ = 0;
  int frame_w_ = 0;
  int frame_h_ = 0;
  GpuVideoProcessor processor_;
  MfVideoDecoder decoder_;
  bool decoder_open_ = false;
  VideoCodec decoder_codec_ = VideoCodec::kH264;
  int decoder_w_ = 0;
  int decoder_h_ = 0;
  int decode_errors_ = 0;
  int device_losses_ = 0;
  FramePacer pacer_;
  HANDLE timer_ = nullptr;
};

#endif  // RUNNER_GPU_VIDEO_VIEW_H_
