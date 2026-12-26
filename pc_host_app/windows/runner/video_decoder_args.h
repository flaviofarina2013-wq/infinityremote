#ifndef RUNNER_VIDEO_DECODER_ARGS_H_
#define RUNNER_VIDEO_DECODER_ARGS_H_

#include <cstdint>
#include <string>
#include <vector>

namespace video_decoder {

// Argomenti di ffmpeg per il decoder video del controller. Usati dal bridge
// e dalle prove native con campioni noti.
inline std::wstring BuildArgs(int codec, bool hw_accel) {
  const bool ivf = (codec == 1 || codec == 2);
  std::wstring fmt = L"h264";
  if (codec == 4) {
    fmt = L"hevc";
  } else if (ivf) {
    fmt = L"ivf";
  }
  const std::wstring hw_args =
      hw_accel ? L"-hwaccel d3d11va " : L"";
  return L"-hide_banner -loglevel error " + hw_args +
         L"-probesize 32 -analyzeduration 0 " + L"-flags low_delay -f " +
         fmt +
         L" -i pipe:0 -an -sn -dn -vf format=bgra -fps_mode passthrough " +
         L"-pix_fmt bgra -flush_packets 1 -f rawvideo pipe:1";
}

// ffmpeg riconosce la fine di un frame H.264/H.265 solo vedendo l'inizio del
// successivo. Un delimitatore in coda lo fa uscire subito, senza un frame di
// ritardo.
inline void AppendFrameEnd(std::vector<uint8_t>& frame, int codec) {
  static constexpr uint8_t kH264[] = {0, 0, 0, 1, 0x09, 0xF0};
  static constexpr uint8_t kH265[] = {0, 0, 0, 1, 0x46, 0x01, 0x50};
  if (codec == 3) frame.insert(frame.end(), kH264, kH264 + sizeof(kH264));
  if (codec == 4) frame.insert(frame.end(), kH265, kH265 + sizeof(kH265));
}

}  // namespace video_decoder

#endif  // RUNNER_VIDEO_DECODER_ARGS_H_
