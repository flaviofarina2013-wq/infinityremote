#ifndef CONTROLLER_BRIDGE_H_
#define CONTROLLER_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <mmsystem.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "gpu_video_view.h"
#include "video_job_queue.h"

// Controller PC: una finestra figlia nativa sopra la UI Flutter mostra il video
// remoto (GPU per H.264/H.265, FFmpeg per il resto o di riserva) e riproduce l'audio AAC. Mouse e tastiera
// vengono catturati e mandati a Dart come eventi di input (0x21) da inviare
// al dispositivo controllato. La decodifica avviene in C++/ffmpeg: i frame
// compressi arrivano da Dart via method channel (~10-100 KB), non 8 MB BGRA.
class ControllerBridge {
 public:
  ControllerBridge(flutter::BinaryMessenger* messenger, HWND parent);
  ~ControllerBridge();

  void OnParentResized();
  // Vero se il video occupa la finestra e deve tenere il focus. Con il pannello
  // degli strumenti aperto il focus resta a chi l'utente ha cliccato.
  bool IsOverlayVisible() const {
    return overlay_ != nullptr && session_active_.load() && panel_width_ == 0;
  }
  void FocusOverlay();

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void StartSession(const std::string& ffmpeg_path);
  void StopSession();

  // ---- Barra in alto (stile toolbar RustDesk / app telefono) ---------------
  struct BarLayout {
    RECT bar{};
    RECT chip{};
    RECT stats{};
    RECT btn_tools{};
    RECT btn_settings{};
    RECT btn_hide{};
    RECT btn_close{};
    RECT show_btn{};
    RECT panel{};
    bool has_bar = false;
    bool show_button = false;
    bool panel_open = false;
  };
  void SetHud(const flutter::EncodableMap& args);
  void SetLabels(const flutter::EncodableMap& args);
  BarLayout ComputeBarLayout(HDC hdc, int cw, int ch) const;
  bool HandleBarClick(int x, int y);
  bool IsPointOverUi(int x, int y) const;
  void InvalidateOverlay();

  // ---- Video (decoder FFmpeg: frame compressi in ingresso, BGRA in uscita) --
  // Decoder e disegno su GPU; nullptr = non disponibile, si usa FFmpeg.
  GpuVideoView* EnsureGpuView();
  void PushHudToGpu();
  bool StartVideoDecoder(int codec, int width, int height);
  void StopVideoDecoder(bool clear_frame = false);
  void VideoWriterLoop();
  void VideoReaderLoop();

  // ---- Audio (decoder AAC FFmpeg -> PCM s16le -> waveOut) -------------------
  bool StartAudioDecoder();
  void StopAudioDecoder();
  void AudioWriterLoop();
  void AudioReaderLoop();
  void AudioPlayLoop();
  bool OpenWaveOut();
  void CloseWaveOut();

  // ---- Finestra di overlay e input -----------------------------------------
  bool CreateOverlay();
  void DestroyOverlay();
  void LayoutOverlay();
  void FocusFlutter();
  // Immagine mostrata adesso, per la foto dello schermo remoto.
  bool Snapshot(std::vector<uint8_t>* bgra, int* width, int* height);
  static LRESULT CALLBACK OverlayWndProc(HWND hwnd, UINT msg, WPARAM wp,
                                         LPARAM lp);
  LRESULT HandleOverlayMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void PaintOverlay(HDC hdc);
  void DrawHud(HDC hdc, int cw, int ch, bool drawn, int vw, int vh);
  void SendInputEvent(int kind, int x_norm, int y_norm, int code, int modifiers);
  void SendTextEvent(const std::wstring& text);
  void SendMouseButton(int kind, int button, int client_x, int client_y);
  void MapToNorm(int x, int y, int* nx, int* ny) const;
  void ReleaseKeysAndButtons();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND parent_ = nullptr;
  HWND overlay_ = nullptr;
  std::string ffmpeg_path_;
  std::atomic<bool> session_active_{false};

  // Video
  std::mutex video_mutex_;
  std::thread video_writer_thread_;
  std::thread video_reader_thread_;
  std::atomic<bool> video_running_{false};
  int video_codec_ = 0;
  int video_w_ = 0;
  int video_h_ = 0;
  PROCESS_INFORMATION video_proc_{};
  HANDLE video_stdin_ = nullptr;
  HANDLE video_stdout_ = nullptr;
  std::mutex video_queue_mutex_;
  std::condition_variable video_queue_cv_;
  video_queue::VideoJobQueue video_queue_;
  std::vector<uint8_t> video_accum_;
  std::mutex frame_mutex_;
  std::vector<uint8_t> latest_frame_;
  bool has_frame_ = false;
  std::atomic<int> frame_w_{0};
  std::atomic<int> frame_h_{0};
  std::atomic<uint64_t> decoded_frames_{0};
  std::atomic<uint64_t> presented_frames_{0};
  uint64_t frame_serial_ = 0;
  uint64_t presented_serial_ = 0;
  std::unique_ptr<GpuVideoView> gpu_view_;
  bool gpu_view_disabled_ = false;
  // Un bit per codec che la GPU o Windows non sanno decodificare.
  unsigned gpu_failed_codecs_ = 0;
  bool timer_raised_ = false;
  // Decoder FFmpeg con accelerazione D3D11VA (NVIDIA/Intel/AMD) quando c'è
  // una GPU vera; dopo un fallimento si resta sul decoder software.
  bool video_hw_accel_ = false;
  bool video_hw_disabled_ = false;

  // Audio
  std::mutex audio_mutex_;
  std::thread audio_writer_thread_;
  std::thread audio_reader_thread_;
  std::thread audio_play_thread_;
  std::atomic<bool> audio_running_{false};
  PROCESS_INFORMATION audio_proc_{};
  HANDLE audio_stdin_ = nullptr;
  HANDLE audio_stdout_ = nullptr;
  std::mutex audio_queue_mutex_;
  std::condition_variable audio_queue_cv_;
  std::deque<std::vector<uint8_t>> audio_queue_;
  size_t audio_queue_bytes_ = 0;
  std::mutex pcm_mutex_;
  std::deque<uint8_t> pcm_ring_;
  HWAVEOUT wave_out_ = nullptr;
  static constexpr int kAudioBlocks = 6;
  static constexpr int kAudioBlockBytes = 3840;  // 20 ms, 48 kHz stereo s16
  WAVEHDR audio_hdr_[kAudioBlocks]{};
  std::vector<uint8_t> audio_blocks_[kAudioBlocks];
  bool audio_prepared_[kAudioBlocks]{};
  bool audio_in_use_[kAudioBlocks]{};

  // Backbuffer GDI per l'overlay (disegno senza sfarfallio).
  HDC back_dc_ = nullptr;
  HBITMAP back_bmp_ = nullptr;
  HGDIOBJ back_old_ = nullptr;
  int back_w_ = 0;
  int back_h_ = 0;
  void ReleaseBackBuffer();

  // Barra in alto: dati inviati da Dart (aggiornati una volta al secondo).
  mutable std::mutex hud_mutex_;
  std::wstring hud_badge_ = L"CONNESSIONE...";
  std::wstring hud_codec_;
  int hud_level_ = 2;
  double hud_fps_ = 0;
  double hud_rtt_ms_ = 0;
  double hud_bitrate_mbps_ = 0;
  double hud_latency_ms_ = 0;
  double hud_drop_ = 0;
  int hud_target_fps_ = 60;
  int hud_target_kbps_ = 8000;
  bool bar_visible_ = true;
  bool hud_expanded_ = false;
  bool settings_open_ = false;
  bool hud_alert_ = false;
  // Pixel lasciati a destra per il pannello Flutter, -1 = video nascosto.
  int panel_width_ = 0;
  bool bar_swallow_up_ = false;

  // Testi localizzati, letti e scritti solo dal thread dell'interfaccia.
  std::wstring label_connecting_ = L"CONNESSIONE...";
  std::wstring label_close_ = L"Chiudi";
  std::wstring label_tools_ = L"Strumenti";
  std::wstring label_latency_ = L"Latenza";
  std::wstring label_close_session_ = L"chiudi sessione";
  std::wstring label_waiting_ = L"In attesa del video dal dispositivo remoto...";

  // Input
  int last_norm_x_ = 32767;
  int last_norm_y_ = 32767;
  bool left_down_ = false;
  bool right_down_ = false;
  bool middle_down_ = false;
  std::vector<int> keys_down_;
  wchar_t pending_high_surrogate_ = 0;

  static constexpr UINT kMsgRedraw = WM_APP + 0x61;
};

#endif  // CONTROLLER_BRIDGE_H_
