#ifndef RUNNER_FRAME_PACER_H_
#define RUNNER_FRAME_PACER_H_

#include <algorithm>
#include <cstdint>

// Decide quando mostrare ogni frame perché il movimento sia regolare.
//
// La rete consegna i frame a intervalli irregolari: mostrandoli appena arrivano
// due finiscono nello stesso refresh dello schermo e il successivo resta senza,
// cioè uno scatto. Qui ogni frame viene mostrato all'istante in cui è stato
// catturato più un ritardo costante, appena sufficiente ad assorbire le
// oscillazioni misurate: vicino a zero su una rete regolare, mai oltre
// kMaxDelayUs. Un frame già in ritardo esce subito, quindi il ritardo non si
// accumula mai. Stessa logica in FramePacer.kt sul telefono.
class FramePacer {
 public:
  static constexpr int64_t kMaxDelayUs = 12000;

  void Reset() { *this = FramePacer(); }

  // [pts_us]: orologio di chi cattura (basta che avanzi regolare); [now_us]:
  // orologio locale. Ritorna l'istante locale in cui mostrare il frame.
  int64_t OnFrame(int64_t pts_us, int64_t now_us) {
    const int64_t delta = now_us - pts_us;
    if (!started_ || delta < base() - kResetUs || delta > base() + kResetUs ||
        now_us - last_us_ > kResetUs) {
      // Primo frame, orologio cambiato o schermo rimasto fermo a lungo.
      started_ = true;
      previous_min_ = current_min_ = delta;
      bucket_start_us_ = now_us;
      delay_us_ = 0;
      last_us_ = now_us;
      return now_us;
    }
    last_us_ = now_us;
    // Il minimo su una finestra di 1-2 s segue sia la deriva degli orologi sia
    // un cambio di percorso (P2P <-> relay).
    if (now_us - bucket_start_us_ > kBucketUs) {
      previous_min_ = current_min_;
      current_min_ = delta;
      bucket_start_us_ = now_us;
    } else {
      current_min_ = std::min(current_min_, delta);
    }
    const int64_t excess = delta - base();
    // Sale in fretta (qualche frame) e scende piano; un singolo picco enorme
    // conta al massimo quanto il tetto.
    const double target =
        static_cast<double>(std::min<int64_t>(excess, kMaxDelayUs));
    delay_us_ += (target - delay_us_) * (target > delay_us_ ? 0.25 : 0.01);
    return std::max(now_us, pts_us + base() + static_cast<int64_t>(delay_us_));
  }

  int64_t delay_us() const { return static_cast<int64_t>(delay_us_); }

 private:
  static constexpr int64_t kResetUs = 1000000;
  static constexpr int64_t kBucketUs = 1000000;
  int64_t base() const { return std::min(previous_min_, current_min_); }

  bool started_ = false;
  int64_t previous_min_ = 0;
  int64_t current_min_ = 0;
  int64_t bucket_start_us_ = 0;
  int64_t last_us_ = 0;
  double delay_us_ = 0;
};

#endif  // RUNNER_FRAME_PACER_H_
