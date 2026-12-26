#include <cstdint>
#include <iostream>
#include <vector>

#include "adaptive_frame_rate.h"
#include "pending_frame_policy.h"
#include "video_job_queue.h"

namespace {

std::vector<uint8_t> Job(size_t bytes, uint8_t fill) {
  return std::vector<uint8_t>(bytes, fill);
}

}  // namespace

int main() {
  using video_queue::VideoJobQueue;
  int failures = 0;
  auto check = [&](bool condition, const char* message) {
    if (!condition) {
      std::cerr << "FAIL: " << message << "\n";
      failures++;
    }
  };

  // 1. Estrazione immediata e differita, ordine FIFO, contabilita' esatta.
  {
    VideoJobQueue q(1024);
    q.Reset(false, 3, 64, 48);
    check(q.empty() && q.bytes() == 0, "coda H264 vuota dopo reset");
    check(q.Push(Job(100, 1), true), "push keyframe");
    check(q.bytes() == 100, "bytes dopo push");
    check(q.Push(Job(60, 2), false), "push P");
    check(q.bytes() == 160, "bytes dopo secondo push");
    auto a = q.Pop();
    check(a.size() == 100 && a[0] == 1 && q.bytes() == 60,
          "pop FIFO keyframe e bytes");
    auto b = q.Pop();
    check(b.size() == 60 && b[0] == 2 && q.bytes() == 0 && q.empty(),
          "pop FIFO P e bytes zero");
    check(q.Pop().empty(), "pop su coda vuota");
    check(q.bytes() == 0, "bytes restano zero");
  }

  // 2. IVF: header contato, esce una volta, nessun underflow.
  {
    VideoJobQueue q(1024);
    q.Reset(true, 1, 640, 480);
    check(q.size() == 1 && q.bytes() == 32 && q.has_ivf_header(),
          "header IVF contato");
    auto h = q.Pop();
    check(h.size() == 32 && h[0] == 'D' && h[1] == 'K' && h[2] == 'I' &&
              h[3] == 'F',
          "header IVF corretto");
    check(q.bytes() == 0 && q.empty(), "bytes zero dopo header");
    std::vector<uint8_t> frame;
    video_queue::AppendIvfFrameHeader(frame, 4, 1234);
    frame.insert(frame.end(), {1, 2, 3, 4});
    check(q.Push(std::move(frame), true), "push frame IVF");
    check(q.bytes() == 16, "bytes frame IVF");
    auto f = q.Pop();
    check(f.size() == 16 && f[0] == 4 && f[12] == 1 && q.bytes() == 0,
          "frame IVF ordine e bytes");
  }

  // 3. Cap 8 MiB e keyframe conserva header IVF.
  {
    VideoJobQueue q(64);
    q.Reset(true, 2, 64, 48);  // header da 32 byte
    check(q.bytes() == 32, "header IVF in coda limitata");
    check(q.Push(Job(32, 7), false), "push al limite");
    check(q.bytes() == 64, "bytes al cap");
    check(!q.Push(Job(1, 8), false), "P rifiutato oltre cap");
    check(q.bytes() == 64 && q.size() == 2, "rifiuto non cambia coda");
    check(q.Push(Job(32, 9), true),
          "keyframe accettato dopo scarto arretrato");
    check(q.size() == 2 && q.bytes() == 64, "header + keyframe");
    auto h = q.Pop();
    check(h.size() == 32 && h[0] == 'D', "header preservato dopo scarto");
    auto k = q.Pop();
    check(k.size() == 32 && k[0] == 9, "keyframe presente");
    check(q.bytes() == 0 && q.empty(), "coda vuota fine");
  }

  // 4. Piu' riavvii: reset ripetuto non lascia residui o contatori errati.
  {
    VideoJobQueue q(128);
    for (int i = 0; i < 5; ++i) {
      q.Reset(true, 1, 64, 48);
      check(q.bytes() == 32 && q.size() == 1, "reset IVF ripetuto");
      check(q.Push(Job(40, static_cast<uint8_t>(i)), true),
            "push dopo reset");
      check(q.bytes() == 72, "bytes header+frame");
      q.Clear();
      check(q.empty() && q.bytes() == 0 && !q.has_ivf_header(),
            "clear completo");
    }
  }

  // 5. Reset H264 dopo coda IVF azzera anche l'header precedente.
  {
    VideoJobQueue q(128);
    q.Reset(true, 1, 64, 48);
    check(q.Push(Job(50, 1), true), "push IVF 1");
    q.Reset(false, 3, 64, 48);
    check(q.empty() && q.bytes() == 0 && !q.has_ivf_header(),
          "reset H264 azzera IVF");
  }

  // 6. Coda frame postati al thread UI: limite e attesa keyframe.
  {
    pending_frames::Policy p(4);
    check(p.Accept(false), "P accettato sotto limite");
    p.SetPending(4);
    check(!p.Accept(false), "P scartato a coda piena");
    check(p.drop_until_keyframe(), "attesa keyframe dopo scarto");
    check(p.ConsumeKeyframeRequest(), "richiesta IDR una volta");
    check(!p.ConsumeKeyframeRequest(), "richiesta IDR consumata");
    p.SetPending(1);
    check(!p.Accept(false), "P ancora scartato prima del keyframe");
    check(p.Accept(true), "keyframe accettato sempre");
    check(!p.drop_until_keyframe(), "keyframe riabilita i P");
    check(p.Accept(false), "P accettato dopo keyframe");
    p.Reset();
    check(p.pending() == 0 && !p.drop_until_keyframe(), "reset policy");
  }

  // 7. FPS adattivo: floor 20 a 60 fps, recupero con coda al 50%, jitter 70 ms
  //    sotto la soglia di taglio, discesa fino al floor con carico alto.
  {
    check(adaptive_frame_rate::FloorFps(60) == 20, "floor FPS 60 -> 20");
    check(adaptive_frame_rate::FloorFps(30) == 20, "floor FPS 30 -> 20");

    int64_t lower = 0, raise = 0;
    auto r0 = adaptive_frame_rate::Evaluate(24, 60, 80, 160, 10, 1000,
                                            lower, raise);
    check(!r0.lowered, "coda 50% non abbassa");
    auto r1 = adaptive_frame_rate::Evaluate(24, 60, 80, 160, 10, 1700,
                                            lower, raise);
    check(r1.raised && r1.feed_fps > 24,
          "recupero FPS con coda al 50% entro 700 ms");

    lower = 0;
    raise = 0;
    auto j0 = adaptive_frame_rate::Evaluate(60, 60, 20, 160, 70, 1000,
                                            lower, raise);
    auto j1 = adaptive_frame_rate::Evaluate(60, 60, 20, 160, 70, 1200,
                                            lower, raise);
    check(!j0.lowered && !j1.lowered && j1.feed_fps == 60,
          "jitter 70 ms non taglia gli FPS");

    lower = 0;
    raise = 0;
    int f = 60;
    int64_t t = 0;
    for (int i = 0; i < 20; ++i) {
      t += 200;
      auto d = adaptive_frame_rate::Evaluate(f, 60, 200, 160, 0, t, lower,
                                             raise);
      f = d.feed_fps;
    }
    check(f == 20, "taglio FPS fino al floor 20");

    lower = 0;
    raise = 0;
    auto h0 = adaptive_frame_rate::Evaluate(60, 60, 20, 160, 100, 1000,
                                            lower, raise);
    auto h1 = adaptive_frame_rate::Evaluate(60, 60, 20, 160, 100, 1200,
                                            lower, raise);
    check(h0.feed_fps == 60 && h1.lowered && h1.feed_fps < 60,
          "ritardo 100 ms abbassa gli FPS");
  }

  if (failures == 0) {
    std::cout << "video_queue_test: PASS\n";
    return 0;
  }
  std::cerr << "video_queue_test: " << failures << " failures\n";
  return 1;
}
