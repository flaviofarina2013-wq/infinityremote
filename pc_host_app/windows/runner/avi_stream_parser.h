#ifndef RUNNER_AVI_STREAM_PARSER_H_
#define RUNNER_AVI_STREAM_PARSER_H_

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

// Estrae i frame da un AVI scritto da ffmpeg su una pipe.
//
// Un flusso H.264/H.265 grezzo non dice dove finisce un frame: lo si scopre
// solo quando arriva il successivo, cioè con un frame di ritardo (e a schermo
// fermo quel "successivo" può non arrivare). L'AVI scrive la lunghezza davanti
// a ogni frame, quindi il frame si può spedire appena è completo.
class AviStreamParser {
 public:
  void Reset() {
    buffer_.clear();
    in_movi_ = false;
  }

  // Chiama on_frame(std::vector<uint8_t>&&) per ogni frame completo. Ritorna
  // false se il flusso non è valido.
  template <typename OnFrame>
  bool Feed(const uint8_t* data, size_t size, OnFrame&& on_frame) {
    buffer_.insert(buffer_.end(), data, data + size);
    size_t pos = 0;
    if (!in_movi_) {
      // "LIST" + dimensione + "movi": da qui in poi solo blocchi di dati.
      bool found = false;
      for (size_t i = 0; i + 12 <= buffer_.size(); ++i) {
        if (std::memcmp(buffer_.data() + i, "LIST", 4) == 0 &&
            std::memcmp(buffer_.data() + i + 8, "movi", 4) == 0) {
          pos = i + 12;
          found = true;
          break;
        }
      }
      if (!found) return buffer_.size() < kMaxHeader;
      in_movi_ = true;
    }
    bool ok = true;
    while (buffer_.size() - pos >= 8) {
      const uint8_t* chunk = buffer_.data() + pos;
      uint32_t length = 0;
      std::memcpy(&length, chunk + 4, 4);
      if (length > kMaxFrame) {
        ok = false;
        break;
      }
      const size_t padded = static_cast<size_t>(length) + (length & 1u);
      if (buffer_.size() - pos - 8 < padded) break;
      const bool video = chunk[2] == 'd' && (chunk[3] == 'c' || chunk[3] == 'b');
      if (video && length > 0) {
        on_frame(std::vector<uint8_t>(chunk + 8, chunk + 8 + length));
      }
      pos += 8 + padded;
    }
    if (!ok) {
      Reset();
      return false;
    }
    buffer_.erase(buffer_.begin(),
                  buffer_.begin() + static_cast<ptrdiff_t>(pos));
    return true;
  }

 private:
  static constexpr size_t kMaxHeader = 1u << 20;
  static constexpr uint32_t kMaxFrame = 8u << 20;
  std::vector<uint8_t> buffer_;
  bool in_movi_ = false;
};

#endif  // RUNNER_AVI_STREAM_PARSER_H_
