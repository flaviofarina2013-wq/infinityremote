#ifndef RUNNER_H264_LOW_LATENCY_H_
#define RUNNER_H264_LOW_LATENCY_H_

#include <cstddef>
#include <cstdint>
#include <vector>

// Dichiara nell'SPS H.264 che i frame non vanno riordinati
// (max_num_reorder_frames = 0).
//
// I nostri encoder non producono mai B-frame, ma quasi nessun driver lo
// scrive. Un decoder che non lo sa trattiene fino a 4 frame "per sicurezza":
// circa 67 ms di ritardo a 60 fps, su PC e su molti telefoni.
namespace h264 {

class BitReader {
 public:
  explicit BitReader(const std::vector<uint8_t>& d) : d_(d) {}
  uint32_t U(int n) {
    uint32_t v = 0;
    while (n-- > 0) {
      if (pos_ >= d_.size() * 8) {
        ok_ = false;
        return 0;
      }
      v = (v << 1) | ((d_[pos_ >> 3] >> (7 - (pos_ & 7))) & 1u);
      ++pos_;
    }
    return v;
  }
  uint32_t Ue() {
    int zeros = 0;
    while (ok_ && U(1) == 0) {
      if (++zeros > 31) {
        ok_ = false;
        return 0;
      }
    }
    return ok_ ? (1u << zeros) - 1 + U(zeros) : 0;
  }
  size_t pos() const { return pos_; }
  bool ok() const { return ok_; }

 private:
  const std::vector<uint8_t>& d_;
  size_t pos_ = 0;
  bool ok_ = true;
};

class BitWriter {
 public:
  void U(uint32_t v, int n) {
    for (int i = n - 1; i >= 0; --i) {
      if ((bits_ & 7) == 0) out.push_back(0);
      if ((v >> i) & 1u) {
        out.back() |= static_cast<uint8_t>(1u << (7 - (bits_ & 7)));
      }
      ++bits_;
    }
  }
  void Ue(uint32_t v) {
    int n = 0;
    while (((v + 1) >> (n + 1)) != 0) ++n;
    U(0, n);
    U(v + 1, n + 1);
  }
  std::vector<uint8_t> out;

 private:
  size_t bits_ = 0;
};

inline void SkipScalingList(BitReader& r, int size) {
  int last = 8, next = 8;
  for (int j = 0; j < size && r.ok(); ++j) {
    if (next != 0) {
      const uint32_t k = r.Ue();
      const int delta = (k & 1) ? static_cast<int>((k + 1) / 2)
                                : -static_cast<int>(k / 2);
      next = (last + delta + 256) % 256;
    }
    if (next != 0) last = next;
  }
}

inline void SkipHrd(BitReader& r) {
  const uint32_t count = r.Ue();
  r.U(8);
  for (uint32_t i = 0; i <= count && i < 32 && r.ok(); ++i) {
    r.Ue();
    r.Ue();
    r.U(1);
  }
  r.U(20);
}

// [nal] = SPS completo di header, senza start code. Vuoto se non leggibile.
inline std::vector<uint8_t> PatchSps(const uint8_t* nal, size_t size) {
  std::vector<uint8_t> rbsp;
  for (size_t i = 1; i < size; ++i) {
    if (i >= 3 && nal[i] == 3 && nal[i - 1] == 0 && nal[i - 2] == 0) continue;
    rbsp.push_back(nal[i]);
  }
  BitReader r(rbsp);
  const uint32_t profile = r.U(8);
  r.U(16);
  r.Ue();
  if (profile == 100 || profile == 110 || profile == 122 || profile == 244 ||
      profile == 44 || profile == 83 || profile == 86 || profile == 118 ||
      profile == 128) {
    const uint32_t chroma = r.Ue();
    if (chroma == 3) r.U(1);
    r.Ue();
    r.Ue();
    r.U(1);
    if (r.U(1)) {
      for (int i = 0; i < (chroma == 3 ? 12 : 8); ++i) {
        if (r.U(1)) SkipScalingList(r, i < 6 ? 16 : 64);
      }
    }
  }
  r.Ue();
  const uint32_t poc = r.Ue();
  if (poc == 0) {
    r.Ue();
  } else if (poc == 1) {
    r.U(1);
    r.Ue();
    r.Ue();
    const uint32_t n = r.Ue();
    for (uint32_t i = 0; i < n && r.ok(); ++i) r.Ue();
  }
  const uint32_t ref_frames = r.Ue();
  r.U(1);
  r.Ue();
  r.Ue();
  if (!r.U(1)) r.U(1);
  r.U(1);
  if (r.U(1)) {
    for (int i = 0; i < 4; ++i) r.Ue();
  }
  const size_t vui_flag = r.pos();
  const bool vui = r.U(1) != 0;
  size_t copy_until = vui_flag;
  if (vui) {
    if (r.U(1) && r.U(8) == 255) r.U(32);
    if (r.U(1)) r.U(1);
    if (r.U(1)) {
      r.U(4);
      if (r.U(1)) r.U(24);
    }
    if (r.U(1)) {
      r.Ue();
      r.Ue();
    }
    if (r.U(1)) {
      r.U(32);
      r.U(32);
      r.U(1);
    }
    const bool nal_hrd = r.U(1) != 0;
    if (nal_hrd) SkipHrd(r);
    const bool vcl_hrd = r.U(1) != 0;
    if (vcl_hrd) SkipHrd(r);
    if (nal_hrd || vcl_hrd) r.U(1);
    r.U(1);
    copy_until = r.pos();  // qui inizia bitstream_restriction_flag
  }
  if (!r.ok()) return {};

  BitReader copy(rbsp);
  BitWriter w;
  for (size_t i = 0; i < copy_until; ++i) w.U(copy.U(1), 1);
  if (!vui) {
    w.U(1, 1);  // vui_parameters_present_flag
    w.U(0, 8);  // aspect, overscan, signal, chroma, timing, 2 HRD, pic_struct
  }
  w.U(1, 1);  // bitstream_restriction_flag
  w.U(1, 1);  // motion_vectors_over_pic_boundaries_flag
  w.Ue(0);    // max_bytes_per_pic_denom (0 = nessun limite)
  w.Ue(0);    // max_bits_per_mb_denom (0 = nessun limite)
  w.Ue(16);
  w.Ue(16);
  w.Ue(0);  // max_num_reorder_frames
  w.Ue(ref_frames < 1 ? 1 : ref_frames);  // max_dec_frame_buffering
  w.U(1, 1);                              // rbsp_stop_bit

  std::vector<uint8_t> out{nal[0]};
  int zeros = 0;
  for (const uint8_t b : w.out) {
    if (zeros >= 2 && b <= 3) {
      out.push_back(3);
      zeros = 0;
    }
    out.push_back(b);
    zeros = b == 0 ? zeros + 1 : 0;
  }
  return out;
}

// Applica PatchSps agli SPS di un access unit Annex-B. Cerca solo nei primi
// NAL: dopo la prima slice non ce ne sono più.
inline void PatchAccessUnit(std::vector<uint8_t>& au) {
  for (size_t i = 0; i + 3 < au.size(); ++i) {
    if (au[i] != 0 || au[i + 1] != 0 || au[i + 2] != 1) continue;
    const size_t begin = i + 3;
    const int type = au[begin] & 0x1F;
    if (type >= 1 && type <= 5) return;
    if (type != 7) continue;
    size_t end = begin;
    while (end < au.size() &&
           !(end + 2 < au.size() && au[end] == 0 && au[end + 1] == 0 &&
             au[end + 2] <= 1)) {
      ++end;
    }
    const auto patched = PatchSps(au.data() + begin, end - begin);
    if (patched.empty()) return;
    std::vector<uint8_t> out(au.begin(),
                             au.begin() + static_cast<ptrdiff_t>(begin));
    out.insert(out.end(), patched.begin(), patched.end());
    out.insert(out.end(), au.begin() + static_cast<ptrdiff_t>(end), au.end());
    au.swap(out);
    i = begin + patched.size() - 1;
  }
}

}  // namespace h264

#endif  // RUNNER_H264_LOW_LATENCY_H_
