// Prove deterministiche della logica video che non richiede GPU: regolarità
// dei frame, bitrate adattivo, framing AVI, SPS senza riordino.
#include <cstdint>
#include <cstdio>
#include <vector>

#include "adaptive_bitrate.h"
#include "avi_stream_parser.h"
#include "frame_pacer.h"
#include "h264_low_latency.h"

namespace {
int failures = 0;
void Check(bool ok, const char* what) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", what);
    ++failures;
  }
}

// Scarto massimo fra l'intervallo mostrato e quello reale (ms), dopo 1 s.
double WorstStep(const std::vector<int64_t>& jitter, bool paced,
                 double* mean_delay_ms) {
  FramePacer pacer;
  constexpr int64_t kFrame = 16667;
  constexpr int64_t kClock = 987654321;  // orologi diversi fra i due PC
  int64_t previous = 0;
  double worst = 0;
  double delay = 0;
  int counted = 0;
  for (int i = 0; i < 600; ++i) {
    const int64_t pts = 5000000 + i * kFrame;
    const int64_t arrival =
        pts + kClock + 20000 + jitter[static_cast<size_t>(i) % jitter.size()];
    const int64_t show = paced ? pacer.OnFrame(pts, arrival) : arrival;
    if (i > 60) {
      const double step = (show - previous - kFrame) / 1000.0;
      worst = std::max(worst, step < 0 ? -step : step);
      delay += (show - arrival) / 1000.0;
      ++counted;
    }
    previous = show;
  }
  if (mean_delay_ms) *mean_delay_ms = delay / counted;
  return worst;
}

void PacerTests() {
  double delay = 0;
  Check(WorstStep({0}, true, &delay) < 0.01 && delay < 0.01,
        "rete regolare: nessun ritardo aggiunto");
  const std::vector<int64_t> jitter = {0,    7000, 1000, 9000, 3000,
                                       8000, 500,  6000, 2000, 9500};
  const double raw = WorstStep(jitter, false, nullptr);
  const double smooth = WorstStep(jitter, true, &delay);
  std::printf("pacer: scarto massimo %.1f -> %.1f ms, ritardo medio %.1f ms\n",
              raw, smooth, delay);
  Check(smooth < raw / 3, "le oscillazioni della rete vengono assorbite");
  Check(delay < 8, "con poco ritardo");

  FramePacer p;
  int64_t t = 0;
  for (int i = 0; i < 120; ++i) {
    t = i * 16667;
    p.OnFrame(t, t + 1000000);
  }
  // Blocco di 80 ms: i frame arretrati escono subito, senza trascinarsi.
  Check(p.OnFrame(t + 16667, t + 1100000) == t + 1100000,
        "frame in ritardo mostrato subito");
  Check(p.OnFrame(t + 16667 * 7, t + 1000000 + 16667 * 7) <=
            t + 1000000 + 16667 * 7 + FramePacer::kMaxDelayUs,
        "il ritardo non supera mai il tetto");
  // Percorso cambiato (+60 ms fissi): dopo ~2 s ci si è riadattati.
  int64_t now = 0;
  int64_t show = 0;
  for (int i = 0; i < 200; ++i) {
    t += 16667;
    now = t + 1060000 + (i % 2) * 4000;
    show = p.OnFrame(t, now);
  }
  Check(show >= now && show - now <= FramePacer::kMaxDelayUs,
        "si adatta a un percorso più lento");
  Check(p.OnFrame(5, 6) == 6, "orologio azzerato: riparte");
}

void BitrateTests() {
  adaptive_bitrate::State s;
  int kbps = 8000;
  int64_t now = 10000;
  for (int i = 0; i < 20; ++i, now += 100)
    kbps = adaptive_bitrate::Next(kbps, 8000, 0.1, 5, now, s);
  Check(kbps == 8000, "rete libera: bitrate pieno");
  const int64_t congested = now;
  while (kbps > 4000 && now < congested + 5000) {
    now += 50;
    kbps = adaptive_bitrate::Next(kbps, 8000, 1.0, 100, now, s);
  }
  Check(now - congested <= 2000, "dimezza il bitrate entro 2 s");
  for (int i = 0; i < 400; ++i, now += 50)
    kbps = adaptive_bitrate::Next(kbps, 8000, 2.0, 300, now, s);
  Check(kbps == adaptive_bitrate::FloorKbps(8000), "si ferma al minimo");
  const int64_t free_since = now;
  while (kbps < 8000 && now < free_since + 60000) {
    now += 50;
    kbps = adaptive_bitrate::Next(kbps, 8000, 0.1, 5, now, s);
  }
  Check(kbps == 8000, "torna al bitrate pieno");
  Check(now - free_since > 5000, "risale con calma");
  Check(adaptive_bitrate::Next(9000, 5000, 0.1, 5, now, s) == 5000,
        "mai oltre il richiesto");
}

void AviTests() {
  std::vector<uint8_t> avi;
  auto text = [&](const char* s) { avi.insert(avi.end(), s, s + 4); };
  auto u32 = [&](uint32_t v) {
    for (int i = 0; i < 4; ++i) avi.push_back(static_cast<uint8_t>(v >> (8 * i)));
  };
  text("RIFF"); u32(0); text("AVI ");
  text("LIST"); u32(8); text("hdrl"); u32(0);
  text("LIST"); u32(0); text("movi");
  auto chunk = [&](const char* id, std::vector<uint8_t> d) {
    text(id);
    u32(static_cast<uint32_t>(d.size()));
    const bool odd = d.size() & 1;
    avi.insert(avi.end(), d.begin(), d.end());
    if (odd) avi.push_back(0);
  };
  chunk("00dc", {1, 2, 3});
  chunk("JUNK", {9, 9});
  chunk("00dc", {});
  chunk("00dc", {4, 5, 6, 7});
  // Un byte alla volta: il frame deve uscire appena è completo.
  AviStreamParser parser;
  std::vector<std::vector<uint8_t>> frames;
  size_t first_at = 0;
  for (size_t i = 0; i < avi.size(); ++i) {
    Check(parser.Feed(&avi[i], 1, [&](std::vector<uint8_t>&& f) {
      if (frames.empty()) first_at = i;
      frames.push_back(std::move(f));
    }), "flusso AVI valido");
  }
  Check(frames.size() == 2 && frames[0].size() == 3 && frames[1][3] == 7,
        "AVI: due frame, byte esatti");
  Check(first_at < avi.size() - 20, "AVI: nessuna attesa del frame dopo");
  const uint8_t bad[] = {'0', '0', 'd', 'c', 255, 255, 255, 255};
  Check(!parser.Feed(bad, sizeof(bad), [](std::vector<uint8_t>&&) {}),
        "AVI: lunghezza assurda rifiutata");
}

void SpsTests() {
  // SPS High 1920x1080 senza VUI (nessuna indicazione sul riordino).
  h264::BitWriter w;
  w.U(100, 8); w.U(0, 8); w.U(42, 8);
  w.Ue(0); w.Ue(1); w.Ue(0); w.Ue(0); w.U(0, 1); w.U(0, 1);
  w.Ue(0); w.Ue(2); w.Ue(1); w.U(0, 1);
  w.Ue(119); w.Ue(67); w.U(1, 1); w.U(1, 1);
  w.U(1, 1); w.Ue(0); w.Ue(0); w.Ue(0); w.Ue(4);
  w.U(0, 1);  // VUI assente
  w.U(1, 1);
  std::vector<uint8_t> au = {0, 0, 0, 1, 0x67};
  au.insert(au.end(), w.out.begin(), w.out.end());
  const std::vector<uint8_t> rest = {0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0x80,
                                     0, 0, 1, 0x65, 0x88, 0x84};
  au.insert(au.end(), rest.begin(), rest.end());
  auto patched = au;
  h264::PatchAccessUnit(patched);
  Check(patched.size() > au.size(), "SPS: dichiarazione aggiunta");
  Check(std::equal(rest.begin(), rest.end(), patched.end() - rest.size()),
        "SPS: il resto del frame è intatto");
  auto twice = patched;
  h264::PatchAccessUnit(twice);
  Check(twice == patched, "SPS: applicarla due volte non cambia nulla");
  std::vector<uint8_t> broken = {0, 0, 0, 1, 0x67, 100, 0, 0, 1, 0x65, 1};
  const auto before = broken;
  h264::PatchAccessUnit(broken);
  Check(broken == before, "SPS illeggibile: lasciato com'è");
}
}  // namespace

int main() {
  PacerTests();
  BitrateTests();
  AviTests();
  SpsTests();
  if (failures) return 1;
  std::puts("stream_logic_test: PASS");
  return 0;
}
