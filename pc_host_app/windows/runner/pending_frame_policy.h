#ifndef RUNNER_PENDING_FRAME_POLICY_H_
#define RUNNER_PENDING_FRAME_POLICY_H_

#include <atomic>

namespace pending_frames {

// Decide se un frame video codificato va consegnato al thread UI quando la
// coda dei messaggi Windows non viene smaltita abbastanza in fretta.
//
// Oltre il limite si scarta e si attende un keyframe: consegnare P-frame dopo
// un buco romperebbe la catena di riferimento del decoder. Il chiamante chiede
// un nuovo IDR all'encoder una sola volta per scarto.
class Policy {
 public:
  explicit Policy(int max_pending = 4)
      : max_pending_(max_pending > 0 ? max_pending : 1) {}

  // Chiamata dal thread dell'encoder. Ritorna true se il frame va consegnato.
  bool Accept(bool keyframe) {
    if (keyframe) {
      drop_until_keyframe_.store(false);
      return true;
    }
    if (drop_until_keyframe_.load()) return false;
    if (pending_.load() >= max_pending_) {
      if (!drop_until_keyframe_.exchange(true)) {
        keyframe_request_.store(true);
      }
      return false;
    }
    return true;
  }

  // Numero di frame postati e non ancora consumati dal thread UI.
  void SetPending(int n) { pending_.store(n < 0 ? 0 : n); }
  int pending() const { return pending_.load(); }
  int max_pending() const { return max_pending_; }
  bool drop_until_keyframe() const { return drop_until_keyframe_.load(); }

  // Ritorna true una sola volta quando serve chiedere un nuovo IDR.
  bool ConsumeKeyframeRequest() { return keyframe_request_.exchange(false); }

  // Stop o nuova sessione: azzera lo stato senza richieste pendenti.
  void Reset() {
    pending_.store(0);
    drop_until_keyframe_.store(false);
    keyframe_request_.store(false);
  }

 private:
  const int max_pending_;
  std::atomic<int> pending_{0};
  std::atomic<bool> drop_until_keyframe_{false};
  std::atomic<bool> keyframe_request_{false};
};

}  // namespace pending_frames

#endif  // RUNNER_PENDING_FRAME_POLICY_H_
