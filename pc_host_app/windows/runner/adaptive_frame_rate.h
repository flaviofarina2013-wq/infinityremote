#ifndef RUNNER_ADAPTIVE_FRAME_RATE_H_
#define RUNNER_ADAPTIVE_FRAME_RATE_H_

#include <algorithm>
#include <cstdint>

// Politica del frame rate adattivo della pipeline video nativa.
//
// Se la coda KCP si riempie o il ritardo in coda cresce, si abbassano gli FPS
// (mai la risoluzione) per ridurre il carico senza rompere la catena dei
// P-frame. Quando la rete torna libera si risale lentamente fino al frame
// rate richiesto. Estratta qui per poter essere provata in modo deterministico
// senza avviare encoder o cattura.
namespace adaptive_frame_rate {

struct Decision {
  int feed_fps;
  bool lowered;
  bool raised;
};

inline int FloorFps(int target_fps) {
  // Mai sotto 20 fps (o il target, se il target e' piu' basso): a 10 fps un
  // video sembra rotto e l'encoder accumula comunque ritardo per frame.
  int floor = target_fps / 3;
  if (floor < 20) floor = 20;
  if (floor > target_fps) floor = target_fps;
  if (floor < 5) floor = 5;
  return floor;
}

inline Decision Evaluate(int feed_fps, int target_fps, int queue_segments,
                         int budget_segments, int queue_delay_ms,
                         int64_t now_ms, int64_t& lower_since_ms,
                         int64_t& raise_since_ms) {
  Decision out{feed_fps, false, false};
  if (feed_fps <= 0) return out;
  if (feed_fps > target_fps) {
    feed_fps = target_fps;
    out.feed_fps = target_fps;
  }
  const double load =
      budget_segments > 0
          ? static_cast<double>(queue_segments) / budget_segments
          : 0.0;

  // Il jitter di RTT su Tailscale/WAN arriva spesso a 60-80 ms: la vecchia
  // soglia di 60 ms tagliava gli FPS (e li bloccava a 24) anche con la coda
  // quasi vuota. Si scende solo con coda davvero piena o ritardo oltre 80 ms.
  if (load > 0.90 || queue_delay_ms > 80) {
    raise_since_ms = 0;
    if (lower_since_ms == 0) lower_since_ms = now_ms;
    if (now_ms - lower_since_ms >= 150) {
      const int step = std::max(2, feed_fps / 6);
      const int next = std::max(FloorFps(target_fps), feed_fps - step);
      if (next < feed_fps) {
        out.feed_fps = next;
        out.lowered = true;
      }
      lower_since_ms = now_ms;
    }
    return out;
  }
  lower_since_ms = 0;

  // Recupero piu' pronto: con coda sotto il 65% e ritardo sotto 40 ms per
  // mezzo secondo si torna su di un gradino.
  if (load < 0.65 && queue_delay_ms < 40) {
    if (raise_since_ms == 0) raise_since_ms = now_ms;
    if (now_ms - raise_since_ms >= 500) {
      const int step = std::max(1, feed_fps / 10);
      const int next = std::min(target_fps, feed_fps + step);
      if (next > feed_fps) {
        out.feed_fps = next;
        out.raised = true;
      }
      raise_since_ms = now_ms;
    }
  } else {
    raise_since_ms = 0;
  }
  return out;
}

}  // namespace adaptive_frame_rate

#endif  // RUNNER_ADAPTIVE_FRAME_RATE_H_
