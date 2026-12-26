#ifndef RUNNER_ADAPTIVE_BITRATE_H_
#define RUNNER_ADAPTIVE_BITRATE_H_

#include <algorithm>
#include <cstdint>

// Bitrate adattivo per l'encoder GPU, che lo cambia a caldo senza keyframe.
// Reagisce in decimi di secondo: con la rete satura è il ritardo che cresce a
// dare fastidio, quindi si taglia subito e si risale con calma. FPS e
// risoluzione non vengono toccati finché il bitrate non è al minimo.
namespace adaptive_bitrate {

struct State {
  int64_t high_since_ms = 0;
  int64_t low_since_ms = 0;
  int64_t last_change_ms = 0;
};

inline int FloorKbps(int requested_kbps) {
  return std::min(requested_kbps, std::max(600, requested_kbps / 6));
}

inline int Next(int current_kbps, int requested_kbps, double queue_load,
                int queue_delay_ms, int64_t now_ms, State& s) {
  if (queue_load > 0.90 || queue_delay_ms > 60) {
    s.low_since_ms = 0;
    if (s.high_since_ms == 0) s.high_since_ms = now_ms;
    if (now_ms - s.high_since_ms < 200 || now_ms - s.last_change_ms < 400) {
      return current_kbps;
    }
    const bool severe = queue_load > 1.4 || queue_delay_ms > 150;
    const int next =
        std::max(FloorKbps(requested_kbps),
                 static_cast<int>(current_kbps * (severe ? 0.65 : 0.82)));
    if (next < current_kbps) s.last_change_ms = now_ms;
    return std::min(next, current_kbps);
  }
  s.high_since_ms = 0;
  if (queue_load > 0.50 || queue_delay_ms > 30 ||
      current_kbps >= requested_kbps) {
    s.low_since_ms = 0;
    return std::min(current_kbps, requested_kbps);
  }
  if (s.low_since_ms == 0) s.low_since_ms = now_ms;
  if (now_ms - s.low_since_ms < 1500 || now_ms - s.last_change_ms < 1000) {
    return current_kbps;
  }
  s.last_change_ms = now_ms;
  return std::min(requested_kbps,
                  std::max(current_kbps + 100,
                           static_cast<int>(current_kbps * 1.12)));
}

}  // namespace adaptive_bitrate

#endif  // RUNNER_ADAPTIVE_BITRATE_H_
