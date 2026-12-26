#include <windows.h>

#include <cstdint>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

#include "video_decoder_args.h"

namespace {

struct ProcessResult {
  bool started = false;
  DWORD exit_code = 1;
  std::vector<uint8_t> out;
};

std::wstring Widen(const char* text) {
  if (!text) return {};
  const int len = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
  if (len <= 1) return {};
  std::wstring out(static_cast<size_t>(len - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text, -1, out.data(), len);
  return out;
}

ProcessResult RunProcess(const std::wstring& exe, const std::wstring& args,
                         const std::vector<uint8_t>& input) {
  ProcessResult result;
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;
  HANDLE in_r = nullptr, in_w = nullptr, out_r = nullptr, out_w = nullptr;
  if (!CreatePipe(&in_r, &in_w, &sa, 0)) return result;
  if (!CreatePipe(&out_r, &out_w, &sa, 0)) {
    CloseHandle(in_r);
    CloseHandle(in_w);
    return result;
  }
  SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = in_r;
  si.hStdOutput = out_w;
  si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  PROCESS_INFORMATION pi{};
  std::wstring cmd = L"\"" + exe + L"\" " + args;
  const BOOL ok = CreateProcessW(exe.c_str(), cmd.data(), nullptr, nullptr,
                                 TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si,
                                 &pi);
  CloseHandle(in_r);
  CloseHandle(out_w);
  if (!ok) {
    CloseHandle(in_w);
    CloseHandle(out_r);
    return result;
  }
  if (!input.empty()) {
    DWORD written = 0;
    WriteFile(in_w, input.data(), static_cast<DWORD>(input.size()), &written,
              nullptr);
  }
  CloseHandle(in_w);
  uint8_t buffer[16384];
  DWORD read = 0;
  while (ReadFile(out_r, buffer, sizeof(buffer), &read, nullptr) && read > 0) {
    result.out.insert(result.out.end(), buffer, buffer + read);
  }
  WaitForSingleObject(pi.hProcess, 15000);
  GetExitCodeProcess(pi.hProcess, &result.exit_code);
  CloseHandle(out_r);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  result.started = true;
  return result;
}

bool MakeSample(const std::wstring& ffmpeg, const wchar_t* color,
                std::vector<uint8_t>& out) {
  const std::wstring args =
      L"-hide_banner -loglevel error -f lavfi -i color=c=" +
      std::wstring(color) +
      L":s=64x48:d=1 -frames:v 1 -c:v libx264 -preset ultrafast -tune "
      L"zerolatency -profile:v baseline -pix_fmt yuv420p -f h264 pipe:1";
  auto r = RunProcess(ffmpeg, args, {});
  if (!r.started || r.exit_code != 0 || r.out.empty()) {
    std::cerr << "generazione campione fallita (exit " << r.exit_code
              << ", bytes " << r.out.size() << ")\n";
    return false;
  }
  out = std::move(r.out);
  return true;
}

bool IsRed(const uint8_t* bgra) {
  return bgra[2] > 150 && bgra[1] < 100 && bgra[0] < 100;
}

bool IsBlue(const uint8_t* bgra) {
  return bgra[0] > 150 && bgra[1] < 100 && bgra[2] < 100;
}

}  // namespace

int main(int argc, char** argv) {
  std::wstring ffmpeg = argc > 1 ? Widen(argv[1]) : L"ffmpeg";
  std::vector<uint8_t> red;
  std::vector<uint8_t> blue;
  if (!MakeSample(ffmpeg, L"red", red) ||
      !MakeSample(ffmpeg, L"blue", blue)) {
    std::cerr << "video_decoder_test: impossibile creare i campioni noti\n";
    return 2;
  }
  std::vector<uint8_t> stream;
  stream.reserve(red.size() + blue.size());
  stream.insert(stream.end(), red.begin(), red.end());
  stream.insert(stream.end(), blue.begin(), blue.end());

  auto r = RunProcess(ffmpeg, video_decoder::BuildArgs(3, false), stream);
  const size_t frame_bytes = 64u * 48u * 4u;
  int failures = 0;
  auto check = [&](bool condition, const char* message) {
    if (!condition) {
      std::cerr << "FAIL: " << message << "\n";
      failures++;
    }
  };
  check(r.started, "decoder avviato");
  check(r.exit_code == 0, "decoder uscito con codice 0");
  check(r.out.size() >= 2 * frame_bytes, "primi due frame decodificati");
  if (r.out.size() >= 2 * frame_bytes) {
    const size_t center = (24 * 64 + 32) * 4;
    const uint8_t* first = r.out.data() + center;
    const uint8_t* second = r.out.data() + frame_bytes + center;
    check(IsRed(first), "primo frame presentato = campione rosso");
    check(IsBlue(second), "secondo frame presentato = campione blu");
    check(std::memcmp(first, second, 4) != 0, "due frame diversi");
  }
  if (failures == 0) {
    std::cout << "video_decoder_test: PASS (2 frame noti, prima uscita rossa, "
                 "seconda blu)\n";
    return 0;
  }
  std::cerr << "video_decoder_test: " << failures << " failures\n";
  return 1;
}
