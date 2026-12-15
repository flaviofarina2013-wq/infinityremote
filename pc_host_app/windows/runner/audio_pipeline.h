#ifndef AUDIO_PIPELINE_H_
#define AUDIO_PIPELINE_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <thread>
#include <vector>

// Audio del PC verso il telefono.
//
// Cattura il mix di uscita (WASAPI loopback, quello che senti dalle casse o
// dalle cuffie, non il microfono) e lo codifica in AAC con ffmpeg, come fanno
// i progetti di game streaming open source (Sunshine, Moonlight): loopback
// WASAPI + encoder del sistema + pacchetti pronti per la rete.
//
// ffmpeg resta un processo figlio: PCM float32 in stdin, ADTS AAC in stdout.
// Il formato 48 kHz stereo float viene richiesto al mixer con AUTOCONVERTPCM,
// così non dipendiamo dal formato del dispositivo di uscita.
class AudioPipeline {
 public:
  // (frame ADTS completo, pts_us)
  using FrameSink = std::function<void(std::vector<uint8_t>&&, int64_t)>;

  explicit AudioPipeline(FrameSink sink);
  ~AudioPipeline();

  bool Start(const std::string& ffmpeg_path, int bitrate_kbps, std::string* error);
  void Stop();
  bool running() const { return running_.load(); }

 private:
  void CaptureLoop();
  void ReaderLoop();
  bool StartEncoder(std::string* error);
  void ReleaseProcess();

  FrameSink sink_;
  std::thread capture_thread_;
  std::thread reader_thread_;
  std::atomic<bool> running_{false};

  PROCESS_INFORMATION proc_{};
  HANDLE stdin_w_ = nullptr;
  HANDLE stdout_r_ = nullptr;
  std::string ffmpeg_path_;
  int bitrate_kbps_ = 128;
};

#endif  // AUDIO_PIPELINE_H_
