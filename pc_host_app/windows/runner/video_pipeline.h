#ifndef VIDEO_PIPELINE_H_
#define VIDEO_PIPELINE_H_

#include <windows.h>

#include <d3d11.h>
#include <dxgi1_2.h>
#include <d3d11_1.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "adaptive_bitrate.h"
#include "avi_stream_parser.h"
#include "mf_video_encoder.h"

// Pipeline video nativa: cattura DXGI -> encoder -> frame codificati consegnati
// a Dart.
//
// L'encoder preferito è quello della GPU dentro il processo (MfVideoEncoder):
// l'immagine non lascia mai la memoria della scheda video. Se non c'è (VM,
// sessione RDP, driver vecchi, VP9/AV1) si usa ffmpeg come processo figlio.
//
// Tenere cattura ed encoding fuori dal thread Dart evita di trasferire 3-8 MB
// per frame sul method channel (era il limite principale, ~7 FPS).
class VideoPipeline {
 public:
  // (payload, keyframe, width, height, pts_us)
  using FrameSink = std::function<void(std::vector<uint8_t>&&, bool, int, int,
                                       int64_t)>;

  explicit VideoPipeline(FrameSink sink);
  ~VideoPipeline();

  bool Start(const std::string& ffmpeg_path, int codec, int bitrate_kbps,
             int fps, int max_width, int max_height, std::string* error);
  void Stop();
  bool running() const { return running_.load(); }
  // Disattiva l'encoder GPU interno (prove della riserva ffmpeg). Vale dal
  // prossimo Start.
  void SetGpuEncoderAllowed(bool allowed) { gpu_encoder_allowed_ = allowed; }
  // Segmenti KCP ancora da confermare: se troppi, rallentiamo la cattura
  // invece di accumulare ritardo sul telefono.
  void UpdateQueueDepth(int segments) {
    queue_segments_ = segments;
    queue_ts_ms_ = GetTickCount64();
  }
  // Latenza misurata (RTT KCP): usata dal controllo di congestione per
  // distinguere la coda fisiologica (banda x RTT) dalla congestione vera
  // (ritardo in più rispetto al minimo storico). È lo stesso segnale che usa
  // il delay-based congestion control di WebRTC.
  void UpdateRtt(int rtt_ms) {
    if (rtt_ms <= 0) return;
    rtt_ms_ = rtt_ms;
    const int min_rtt = rtt_min_ms_.load();
    if (min_rtt == 0 || rtt_ms < min_rtt) {
      rtt_min_ms_ = rtt_ms;
    } else if (rtt_ms > min_rtt) {
      // Risalita lenta (1 ms per aggiornamento, ~1 s): un cambio di percorso
      // non deve lasciare la soglia minima bloccata per sempre.
      rtt_min_ms_ = min_rtt + 1;
    }
  }

  // Schermo da mostrare (nome di Windows, vuoto = principale). Vale dal
  // prossimo Start.
  void SetMonitor(const std::wstring& name) { monitor_ = name; }

  // Chiamata da un thread interno quando nemmeno la codifica su CPU parte per
  // il codec in uso: chi ha avviato la pipeline deve sceglierne un altro,
  // altrimenti il video resta a 0 fps. Va impostata prima di Start.
  void SetCodecFailedHandler(std::function<void(int codec)> handler) {
    codec_failed_ = std::move(handler);
  }

  // Forza un keyframe. Con l'encoder GPU è un flag sul prossimo frame; con
  // ffmpeg si riavvia SOLO il processo encoder: cattura DXGI,
  // resize e thread di cattura restano vivi. Prima una PLI del telefono
  // rifaceva anche tutta l'inizializzazione DXGI, cioè 300-600 ms di schermo
  // fermo a ogni richiesta.
  void RequestKeyframe();

  // Nuovo bitrate richiesto dall'app o dal controllo di congestione: a caldo
  // con l'encoder GPU, con un riavvio dell'encoder se si usa ffmpeg.
  void SetBitrate(int kbps);

  // Bitrate realmente in uso dall'encoder (dopo il controllo di congestione).
  // Il pacer KCP deve seguire questo valore, non il target scelto dall'utente:
  // altrimenti su una rete lenta continua a spingere a 1,5x il target e
  // riempie le code, causando perdite e scatti.
  int ActiveBitrateKbps() const { return active_bitrate_kbps_.load(); }

  // Tetto di FPS chiesto dal telefono quando il suo decoder non tiene il
  // passo (telefono lento o emulatore). 0 = nessun tetto.
  void SetFpsCap(int fps) { fps_cap_ = fps > 0 ? fps : 0; }

  // Vero quando la cattura usa BitBlt GDI (sessione RDP o fallback DXGI).
  bool IsGdiCapture() const { return gdi_mode_; }

  // Cambio del frame rate richiesto dall'app. Se differisce da quello con cui
  // è avviato l'encoder, il thread lettore lo riavvia: SPS, rate control e GOP
  // devono restare allineati ai frame reali (con -r vecchio non lo erano).
  void SetTargetFps(int fps) { requested_fps_ = fps > 0 ? fps : 0; }

  // Un keyframe 1080p è un burst noto e più grande dei P-frame: il controllo
  // di frame rate non deve scambiarlo per congestione e tagliare gli FPS.
  // La tolleranza dura poco e scade da sola.
  void NoteKeyframe(int bytes);

  // Codici degli encoder supportati (stessi valori del protocollo).
  static constexpr int kCodecVp9 = 1;
  static constexpr int kCodecAv1 = 2;
  static constexpr int kCodecH264 = 3;
  static constexpr int kCodecH265 = 4;

 private:
  void CaptureLoop();
  void ReaderLoop();
  bool StartEncoder(std::string* error);
  void StopEncoder();
  // Encoder hardware in ordine di preferenza per la GPU presente (NVENC per
  // NVIDIA, QSV per Intel, AMF per AMD), poi software (x264, x265, libaom).
  enum class HwEncoder { kNvenc, kQsv, kAmf, kSoftware };
  HwEncoder CurrentEncoder() const {
    return candidates_.empty() ? HwEncoder::kSoftware
                               : candidates_[candidate_index_.load()];
  }
  std::vector<HwEncoder> BuildEncoderCandidates() const;
  bool TryAdvanceEncoder();
  // L'encoder ffmpeg è morto o bloccato: passa al candidato successivo oppure,
  // se era l'ultimo, conta i fallimenti e avvisa chi ha avviato la pipeline.
  void OnEncoderFailed();
  static const char* EncoderName(HwEncoder enc);
  // Encoder su CPU: riserva per H.264/H.265/AV1, sempre per VP9.
  bool IsSoftwareEncoder() const {
    if (native_mode_.load()) return false;
    return codec_ == kCodecVp9 || CurrentEncoder() == HwEncoder::kSoftware;
  }
  // Frame al secondo sostenibili dalla CPU quando non c'è un encoder GPU.
  int SoftwareFpsLimit() const;
  // Encoder GPU: apre/riapre se serve. Usato solo dal thread di cattura.
  enum class NativeState { kReady, kRetry, kUnavailable };
  NativeState EnsureNativeEncoder();
  void CloseNativeEncoder();
  void FallBackToFfmpeg(const char* reason);
  void OnNativeFrame(std::vector<uint8_t>&& payload, bool keyframe,
                     int64_t pts_us);
  bool InitDxgi(bool keep_output_size = false);
  bool DuplicateDesktop();
  // Scheda video che pilota lo schermo scelto, nullptr = quella predefinita.
  Microsoft::WRL::ComPtr<IDXGIAdapter1> AdapterForMonitor() const;
  void ReleaseDxgi();
  // Cattura GDI (BitBlt): usata per le VM (VMware/VirtualBox) e per le GPU
  // senza duplicazione desktop DXGI, dove DXGI dà frame neri o alternati.
  bool InitGdiCapture(bool keep_output_size = false);
  void ReleaseGdiCapture();
  bool CaptureFrameGdi(bool& has_update, bool& idle);
  // [idle] è vero quando il desktop non ha presentato nulla (nessun pixel
  // nuovo): non è un errore, serve solo a non far aspettare la pipeline.
  bool CaptureFrame(bool& has_update, bool& idle, UINT acquire_timeout_ms);
  bool ComposeFrame(bool desktop_changed, bool& has_update);
  // Un access unit H.264/H.265 completo uscito da ffmpeg.
  void EmitAnnexB(std::vector<uint8_t>&& au, int& emitted);
  void EmitFrame(std::vector<uint8_t>&& payload, bool keyframe, int& emitted);
  void ApplyCongestionControl();
  // Frame rate adattivo: quando la rete non regge il bitrate richiesto si
  // abbassano gli FPS (mai la risoluzione), così l'encoder produce meno dati
  // senza rompere la catena dei P-frame e senza chiedere IDR a raffica.
  void UpdateAdaptiveFrameRate(int queue_segments, int budget_segments,
                               int rtt_ms);
  // Timestamp del frame catturato che ha prodotto il prossimo frame in uscita
  // dall'encoder. I due flussi sono in ordine, quindi una coda FIFO li accoppia
  // esattamente (con un solo timestamp condiviso tutti i frame sembravano
  // catturati nell'ultimo istante).
  int64_t NextPtsUs();

  FrameSink sink_;
  std::function<void(int)> codec_failed_;
  // Avvii falliti di fila dell'encoder su CPU (nessun frame prodotto).
  std::atomic<int> software_failures_{0};
  // La fine del processo encoder attuale è già stata gestita (encoder_mutex_).
  bool failure_handled_ = false;
  std::thread capture_thread_;
  std::thread reader_thread_;
  std::atomic<bool> running_{false};
  std::atomic<bool> encoder_alive_{false};

  // Handle della pipe stdin condiviso con il thread di cattura: la chiusura
  // avviene solo quando nessuna WriteFile lo sta più usando. Così un encoder
  // bloccato non può più far restare la cattura dentro WriteFile mentre il
  // thread principale aspetta il lock (deadlock che congelava la finestra).
  struct StdinPipe {
    HANDLE h = nullptr;
    ~StdinPipe() {
      if (h) CloseHandle(h);
    }
  };
  PROCESS_INFORMATION proc_{};
  std::shared_ptr<StdinPipe> stdin_pipe_;
  HANDLE stdout_r_ = nullptr;
  std::string ffmpeg_path_;
  int codec_ = 1;
  // Atomico: il thread di cattura può cambiare il frame rate a caldo mentre
  // il thread lettore riavvia l'encoder.
  std::atomic<int> fps_{60};
  int bitrate_kbps_ = 8000;

  int max_w_ = 1920;
  int max_h_ = 1080;
  std::wstring monitor_;
  int gdi_x_ = 0;
  int gdi_y_ = 0;
  // Risoluzione inviata all'encoder (input della pipe).
  int pipe_w_ = 0;
  int pipe_h_ = 0;
  // Risoluzione del frame codificato (quella comunicata al telefono).
  int out_w_ = 0;
  int out_h_ = 0;
  int cur_w_ = 0;
  int cur_h_ = 0;

  ID3D11Device* d3d_device_ = nullptr;
  ID3D11DeviceContext* d3d_context_ = nullptr;
  IDXGIOutputDuplication* dxgi_dupl_ = nullptr;
  ID3D11Texture2D* staging_tex_ = nullptr;
  int native_w_ = 0;
  int native_h_ = 0;
  // Ultimo errore di DuplicateOutput: accesso negato = schermata protetta
  // (UAC, blocco), che passa da sola.
  HRESULT duplicate_error_ = S_OK;

  // Encoder GPU. L'oggetto è del solo thread di cattura (Stop lo chiude dopo
  // averlo atteso).
  std::unique_ptr<MfVideoEncoder> native_encoder_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> native_frame_tex_;
  bool native_frame_valid_ = false;
  std::atomic<bool> native_mode_{false};
  bool gpu_encoder_allowed_ = true;
  std::atomic<bool> force_keyframe_{false};
  // Keyframe troppo grande per un messaggio del trasporto: si ripete con
  // qualità più bassa.
  std::atomic<bool> shrink_keyframe_{false};
  int keyframe_shrink_ = 1;
  int native_open_failures_ = 0;
  int64_t native_opened_ms_ = 0;
  adaptive_bitrate::State bitrate_state_;

  // Cattura GDI di riserva (VM / driver senza DXGI Desktop Duplication).
  bool gdi_mode_ = false;
  int gdi_fail_count_ = 0;
  HDC gdi_screen_dc_ = nullptr;
  HDC gdi_mem_dc_ = nullptr;
  HBITMAP gdi_bmp_ = nullptr;
  HGDIOBJ gdi_old_bmp_ = nullptr;
  void* gdi_bits_ = nullptr;

  // Ridimensionamento su GPU (ID3D11VideoProcessor): se il desktop non è
  // 1920x1080 il frame viene scalato dalla GPU nella risoluzione di uscita,
  // quindi la CPU legge solo i byte del frame 1080p e non deve interpolare.
  // Se la GPU non supporta il video processor si ricade sullo scaling in C++.
  bool video_proc_ok_ = false;
  bool gpu_verified_ = false;
  ID3D11VideoDevice* video_device_ = nullptr;
  ID3D11VideoContext* video_context_ = nullptr;
  ID3D11VideoProcessorEnumerator* vp_enum_ = nullptr;
  ID3D11VideoProcessor* vp_ = nullptr;
  ID3D11Texture2D* vp_in_tex_ = nullptr;
  ID3D11Texture2D* vp_out_tex_ = nullptr;
  ID3D11Texture2D* vp_out_staging_ = nullptr;
  ID3D11VideoProcessorOutputView* vp_out_view_ = nullptr;
  ID3D11VideoProcessorInputView* vp_in_view_ = nullptr;
  bool InitVideoProcessor();
  void ReleaseVideoProcessor();
  bool ScaleWithGpu();

  std::vector<uint8_t> frame_;
  // Copia del desktop senza cursore: il cursore viene ridisegnato sopra a ogni
  // frame, così può muoversi anche quando il desktop non cambia (DXGI non
  // include il puntatore e non presenta frame se cambia solo quello).
  std::vector<uint8_t> clean_frame_;
  std::vector<int> x_offsets_;
  std::vector<int> x_weight_;
  std::deque<int64_t> pts_queue_;
  std::mutex pts_mutex_;
  std::atomic<int> queue_segments_{0};
  std::atomic<uint64_t> queue_ts_ms_{0};
  std::atomic<int> keyframe_segments_{0};
  std::atomic<uint64_t> keyframe_grace_until_ms_{0};
  std::atomic<int64_t> capture_ts_us_{0};
  std::atomic<int> rtt_ms_{0};
  std::atomic<int> rtt_min_ms_{0};
  // Frame rate reale alimentato all'encoder (può essere < fps_ quando la rete
  // è lenta). Il thread di cattura è l'unico a calcolarlo.
  std::atomic<int> feed_fps_{0};
  std::atomic<int> fps_cap_{0};
  std::atomic<int> requested_fps_{0};
  int64_t rate_eval_ms_ = 0;
  int64_t fps_lower_since_ms_ = 0;
  int64_t fps_raise_since_ms_ = 0;
  // Bitrate effettivo: parte dal valore richiesto e si adatta alla banda
  // realmente disponibile (controllo di congestione AIMD).
  std::atomic<int> active_bitrate_kbps_{0};
  int requested_bitrate_kbps_ = 0;
  int64_t last_bitrate_change_ms_ = 0;
  int stable_seconds_ = 0;
  int high_samples_ = 0;
  // Tempo di permanenza sopra/sotto soglia: il controllo di congestione
  // agisce su secondi consecutivi, non su singoli campioni (prima 2 campioni
  // = ~32 ms, quindi un keyframe faceva oscillare il bitrate).
  int64_t high_since_ms_ = 0;
  int64_t low_since_ms_ = 0;
  std::atomic<int64_t> encoder_start_ms_{0};
  // Candidati encoder scelti in base alla GPU e indice di quello in uso.
  std::vector<HwEncoder> candidates_;
  std::atomic<size_t> candidate_index_{0};
  UINT adapter_vendor_ = 0;
  // Dimensioni con cui è stato avviato l'encoder in esecuzione: se lo schermo
  // cambia risoluzione la pipe va riavviata con le nuove dimensioni.
  std::atomic<int> encoder_pipe_w_{0};
  std::atomic<int> encoder_pipe_h_{0};
  // Frame rate passato a ffmpeg con -r all'avvio dell'encoder in esecuzione.
  std::atomic<int> encoder_fps_{0};
  // Protegge solo lo scambio del puntatore a stdin_pipe_ (nessuna attesa
  // bloccante sotto lock).
  std::mutex stdin_mutex_;
  // Vero appena l'encoder produce il primo byte: se resta falso per alcuni
  // secondi l'encoder è bloccato e si passa al candidato successivo.
  std::atomic<bool> encoder_output_seen_{false};
  // Ultimo frame scritto all'encoder e ultimo byte letto dalla sua uscita:
  // se la cattura scrive ma l'encoder non emette più nulla, si riavvia.
  std::atomic<int64_t> last_input_ms_{0};
  std::atomic<int64_t> last_output_ms_{0};
  // Il thread lettore è l'unico proprietario del ciclo di vita del processo
  // ffmpeg: il cambio di bitrate gli passa solo una richiesta. Chiudere i pipe
  // da un altro thread mentre il lettore è bloccato in ReadFile lo farebbe
  // uscire e il video si fermerebbe per sempre.
  std::atomic<bool> restart_requested_{false};
  std::atomic<bool> restarting_{false};
  // Protegge avvio/arresto del processo ffmpeg tra thread di cattura, lettore
  // e thread principale (chiusura sessione).
  std::recursive_mutex encoder_mutex_;
  // Una PLI può arrivare più volte al secondo (frame perso, decoder che si
  // riconfigura): un riavvio per ognuna terrebbe il video perennemente in
  // avvio. Si accettano al massimo una ogni kKeyframeMinIntervalMs.
  std::atomic<int64_t> last_keyframe_request_ms_{0};
  // Bitrate richiesto dall'app: lo applica il thread di cattura, che è
  // l'unico a scrivere i campi non atomici usati dall'encoder.
  std::atomic<int> bitrate_request_kbps_{0};
  static constexpr int64_t kKeyframeMinIntervalMs = 600;
  // Un messaggio del trasporto porta al massimo 255 frammenti (~300 KB): un
  // frame più grande verrebbe scartato e richiesto all'infinito.
  static constexpr size_t kMaxFrameBytes = 285u * 1024u;
  static constexpr int64_t kKeyframeGraceMs = 1500;
  // Uscita H.264/H.265 di ffmpeg: AVI con frame Annex-B (vedi AviStreamParser).
  bool annexb_mode_ = false;
  AviStreamParser avi_;
  std::vector<uint8_t> parameter_sets_;
  int cap_frames_ = 0;
  double cap_ms_sum_ = 0;
  double wr_ms_sum_ = 0;
  std::chrono::steady_clock::time_point stat_start_{};
};

#endif  // VIDEO_PIPELINE_H_

