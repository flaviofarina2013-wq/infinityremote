#ifndef RUNNER_VIDEO_JOB_QUEUE_H_
#define RUNNER_VIDEO_JOB_QUEUE_H_

#include <cstddef>
#include <cstdint>
#include <deque>
#include <utility>
#include <vector>

namespace video_queue {

// Limite della coda video del controller (8 MiB).
constexpr size_t kMaxVideoQueueBytes = 8 * 1024 * 1024;

// Header IVF (32 byte) per i codec VP9/AV1: il protocollo trasporta i frame
// IVF senza intestazione, ffmpeg invece vuole un contenitore IVF su pipe.
inline std::vector<uint8_t> MakeIvfHeader(int codec, int width, int height) {
  std::vector<uint8_t> h(32, 0);
  h[0] = 'D';
  h[1] = 'K';
  h[2] = 'I';
  h[3] = 'F';
  h[6] = 32;  // header size = 32 (LE)
  if (codec == 1) {  // VP9
    h[8] = 'V';
    h[9] = 'P';
    h[10] = '9';
    h[11] = '0';
  } else {  // AV1
    h[8] = 'A';
    h[9] = 'V';
    h[10] = '0';
    h[11] = '1';
  }
  h[12] = static_cast<uint8_t>(width & 0xFF);
  h[13] = static_cast<uint8_t>((width >> 8) & 0xFF);
  h[14] = static_cast<uint8_t>(height & 0xFF);
  h[15] = static_cast<uint8_t>((height >> 8) & 0xFF);
  // timebase: 1 / 1.000.000 (timestamp in microsecondi)
  h[16] = 0x40;
  h[17] = 0x42;
  h[18] = 0x0F;
  h[19] = 0x00;
  h[20] = 0x01;
  return h;
}

inline void AppendIvfFrameHeader(std::vector<uint8_t>& out, uint32_t size,
                                 uint64_t pts_us) {
  out.push_back(static_cast<uint8_t>(size & 0xFF));
  out.push_back(static_cast<uint8_t>((size >> 8) & 0xFF));
  out.push_back(static_cast<uint8_t>((size >> 16) & 0xFF));
  out.push_back(static_cast<uint8_t>((size >> 24) & 0xFF));
  for (int i = 0; i < 8; ++i) {
    out.push_back(static_cast<uint8_t>((pts_us >> (i * 8)) & 0xFF));
  }
}

// Coda limitata e ordinata dei job del decoder video.
// Regola contabile unica: ogni job inserito (compresa l'intestazione IVF) e'
// sommato a bytes(); viene sottratto solo quando esce con Pop() o con un
// azzeramento esplicito. Il chiamante protegge la coda con il proprio mutex.
class VideoJobQueue {
 public:
  explicit VideoJobQueue(size_t max_bytes = kMaxVideoQueueBytes)
      : max_bytes_(max_bytes) {}

  // Azzera la coda e, per VP9/AV1, inserisce l'intestazione IVF contandola.
  void Reset(bool ivf, int codec, int width, int height) {
    queue_.clear();
    bytes_ = 0;
    has_ivf_header_ = ivf;
    if (ivf) {
      auto header = MakeIvfHeader(codec, width, height);
      bytes_ += header.size();
      queue_.push_back(std::move(header));
    }
  }

  // true = job accodato. Se la coda e' piena, un frame non chiave viene
  // rifiutato; un keyframe scarta l'arretrato ma conserva l'header IVF.
  // Restituisce false se il job non entra nemmeno dopo l'azzeramento.
  bool Push(std::vector<uint8_t>&& job, bool is_keyframe) {
    if (job.empty()) return false;
    if (bytes_ + job.size() > max_bytes_) {
      if (!is_keyframe) return false;
      ClearKeepingHeader();
      if (bytes_ + job.size() > max_bytes_) return false;
    }
    bytes_ += job.size();
    queue_.push_back(std::move(job));
    return true;
  }

  // Estrae il job piu' vecchio (vuoto se la coda e' vuota).
  std::vector<uint8_t> Pop() {
    if (queue_.empty()) return {};
    auto job = std::move(queue_.front());
    queue_.pop_front();
    bytes_ = job.size() <= bytes_ ? bytes_ - job.size() : 0;
    return job;
  }

  void Clear() {
    queue_.clear();
    bytes_ = 0;
    has_ivf_header_ = false;
  }

  bool empty() const { return queue_.empty(); }
  size_t size() const { return queue_.size(); }
  size_t bytes() const { return bytes_; }
  size_t max_bytes() const { return max_bytes_; }
  bool has_ivf_header() const { return has_ivf_header_; }

 private:
  void ClearKeepingHeader() {
    if (!has_ivf_header_ || queue_.empty()) {
      Clear();
      return;
    }
    auto header = std::move(queue_.front());
    queue_.clear();
    bytes_ = header.size();
    queue_.push_back(std::move(header));
  }

  std::deque<std::vector<uint8_t>> queue_;
  size_t bytes_ = 0;
  size_t max_bytes_;
  bool has_ivf_header_ = false;
};

}  // namespace video_queue

#endif  // RUNNER_VIDEO_JOB_QUEUE_H_
