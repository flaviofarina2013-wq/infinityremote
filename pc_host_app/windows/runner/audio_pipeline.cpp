#include "audio_pipeline.h"

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <mmreg.h>

#include <algorithm>
#include <chrono>
#include <cstring>

namespace {

std::wstring Utf8ToWstring(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                      static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                      out.data(), len);
  return out;
}

// Formato richiesto al mixer: il motore audio converte da solo qualunque
// formato di uscita (44.1/48 kHz, 16/24 bit, 5.1...) in questo.
WAVEFORMATEX LoopbackFormat() {
  WAVEFORMATEX fmt{};
  fmt.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
  fmt.nChannels = 2;
  fmt.nSamplesPerSec = 48000;
  fmt.wBitsPerSample = 32;
  fmt.nBlockAlign = static_cast<WORD>(fmt.nChannels * fmt.wBitsPerSample / 8);
  fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;
  fmt.cbSize = 0;
  return fmt;
}

// Apre il dispositivo di uscita predefinito in modalità loopback.
bool OpenLoopback(IAudioClient** out_client, IAudioCaptureClient** out_capture,
                  HANDLE* out_event) {
  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* client = nullptr;
  IAudioCaptureClient* capture = nullptr;
  HANDLE event = nullptr;
  bool ok = false;

  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              __uuidof(IMMDeviceEnumerator),
                              reinterpret_cast<void**>(&enumerator)))) {
    return false;
  }
  if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device))) {
    enumerator->Release();
    return false;
  }
  enumerator->Release();

  if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                              reinterpret_cast<void**>(&client)))) {
    device->Release();
    return false;
  }
  device->Release();

  WAVEFORMATEX fmt = LoopbackFormat();
  const DWORD flags = AUDCLNT_STREAMFLAGS_LOOPBACK |
                      AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                      AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                      AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
  if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &fmt,
                                nullptr))) {
    client->Release();
    return false;
  }

  event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!event || FAILED(client->SetEventHandle(event))) {
    if (event) CloseHandle(event);
    client->Release();
    return false;
  }
  if (FAILED(client->GetService(__uuidof(IAudioCaptureClient),
                                reinterpret_cast<void**>(&capture)))) {
    CloseHandle(event);
    client->Release();
    return false;
  }
  if (FAILED(client->Start())) {
    capture->Release();
    CloseHandle(event);
    client->Release();
    return false;
  }

  *out_client = client;
  *out_capture = capture;
  *out_event = event;
  ok = true;
  return ok;
}

void CloseLoopback(IAudioClient* client, IAudioCaptureClient* capture,
                   HANDLE event) {
  if (client) client->Stop();
  if (capture) capture->Release();
  if (client) client->Release();
  if (event) CloseHandle(event);
}

}  // namespace

AudioPipeline::AudioPipeline(FrameSink sink) : sink_(std::move(sink)) {}

AudioPipeline::~AudioPipeline() { Stop(); }

bool AudioPipeline::Start(const std::string& ffmpeg_path, int bitrate_kbps,
                          std::string* error) {
  if (running_.load()) Stop();
  if (ffmpeg_path.empty()) {
    if (error) *error = "ffmpeg non trovato";
    return false;
  }

  // Verifica subito che il dispositivo di uscita esista e accetti il loopback:
  // senza questo controllo un errore audio resterebbe invisibile.
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool com_owned = SUCCEEDED(com_hr);
  IAudioClient* probe_client = nullptr;
  IAudioCaptureClient* probe_capture = nullptr;
  HANDLE probe_event = nullptr;
  const bool loopback_ok =
      OpenLoopback(&probe_client, &probe_capture, &probe_event);
  CloseLoopback(probe_client, probe_capture, probe_event);
  if (com_owned) CoUninitialize();
  if (!loopback_ok) {
    if (error) *error = "audio loopback non disponibile";
    return false;
  }

  ffmpeg_path_ = ffmpeg_path;
  bitrate_kbps_ = std::clamp(bitrate_kbps, 48, 256);
  if (!StartEncoder(error)) return false;

  running_ = true;
  capture_thread_ = std::thread(&AudioPipeline::CaptureLoop, this);
  reader_thread_ = std::thread(&AudioPipeline::ReaderLoop, this);
  return true;
}

bool AudioPipeline::StartEncoder(std::string* error) {
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE in_r = nullptr;
  HANDLE out_w = nullptr;
  if (!CreatePipe(&in_r, &stdin_w_, &sa, 1 << 20)) {
    if (error) *error = "CreatePipe(audio stdin)";
    return false;
  }
  SetHandleInformation(stdin_w_, HANDLE_FLAG_INHERIT, 0);
  if (!CreatePipe(&stdout_r_, &out_w, &sa, 1 << 20)) {
    CloseHandle(in_r);
    CloseHandle(stdin_w_);
    stdin_w_ = nullptr;
    if (error) *error = "CreatePipe(audio stdout)";
    return false;
  }
  SetHandleInformation(stdout_r_, HANDLE_FLAG_INHERIT, 0);

  // -flush_packets 1: ogni frame ADTS arriva subito, senza buffer del muxer.
  std::wstring cmd =
      L"\"" + Utf8ToWstring(ffmpeg_path_) +
      L"\" -hide_banner -loglevel error -f f32le -ar 48000 -ac 2 -i pipe:0"
      L" -c:a aac -b:a " +
      std::to_wstring(bitrate_kbps_) +
      L"k -ar 48000 -ac 2 -f adts -flush_packets 1 pipe:1";

  // L'app è GUI (senza console): stderr verso NUL, altrimenti CreateProcess
  // può fallire con un handle non valido.
  HANDLE nul = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           &sa, OPEN_EXISTING, 0, nullptr);
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = in_r;
  si.hStdOutput = out_w;
  si.hStdError = nul ? nul : GetStdHandle(STD_ERROR_HANDLE);

  const BOOL ok = CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, TRUE,
                                 CREATE_NO_WINDOW, nullptr, nullptr, &si,
                                 &proc_);
  CloseHandle(in_r);
  CloseHandle(out_w);
  if (nul) CloseHandle(nul);
  if (!ok) {
    CloseHandle(stdin_w_);
    stdin_w_ = nullptr;
    CloseHandle(stdout_r_);
    stdout_r_ = nullptr;
    if (error) *error = "CreateProcess(ffmpeg audio) fallita";
    return false;
  }
  return true;
}

void AudioPipeline::CaptureLoop() {
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(com_hr)) return;

  IAudioClient* client = nullptr;
  IAudioCaptureClient* capture = nullptr;
  HANDLE event = nullptr;
  if (!OpenLoopback(&client, &capture, &event)) {
    CoUninitialize();
    return;
  }

  constexpr DWORD kSilence[1024] = {};
  while (running_.load()) {
    const DWORD wait = WaitForSingleObject(event, 100);
    if (!running_.load()) break;
    if (wait != WAIT_OBJECT_0) continue;

    UINT32 packet = 0;
    while (running_.load() &&
           SUCCEEDED(capture->GetNextPacketSize(&packet)) && packet > 0) {
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr,
                                    nullptr))) {
        break;
      }
      if (frames > 0) {
        const DWORD bytes = frames * 8;
        DWORD written = 0;
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) || !data) {
          DWORD left = bytes;
          while (left > 0 && running_.load()) {
            const DWORD chunk =
                (std::min)(left, static_cast<DWORD>(sizeof(kSilence)));
            if (!WriteFile(stdin_w_, kSilence, chunk, &written, nullptr)) {
              running_ = false;
              break;
            }
            left -= written;
          }
        } else {
          if (!WriteFile(stdin_w_, data, bytes, &written, nullptr) ||
              written != bytes) {
            running_ = false;
          }
        }
      }
      capture->ReleaseBuffer(frames);
    }
  }

  CloseLoopback(client, capture, event);
  CoUninitialize();
}

void AudioPipeline::ReaderLoop() {
  std::vector<uint8_t> pending;
  pending.reserve(64 * 1024);
  int64_t pts_us = 0;
  uint8_t chunk[8192];

  while (running_.load()) {
    DWORD read = 0;
    if (!ReadFile(stdout_r_, chunk, sizeof(chunk), &read, nullptr) ||
        read == 0) {
      break;
    }
    pending.insert(pending.end(), chunk, chunk + read);

    // ADTS: sync 0xFFF, frame length nei byte 3..5, header 7 o 9 byte.
    size_t pos = 0;
    while (pending.size() - pos >= 7) {
      const uint8_t* p = pending.data() + pos;
      if (p[0] != 0xFF || (p[1] & 0xF0) != 0xF0) {
        pos++;
        continue;
      }
      const int len = ((p[3] & 0x03) << 11) | (p[4] << 3) | ((p[5] & 0xE0) >> 5);
      const int header = (p[1] & 0x01) ? 7 : 9;
      if (len <= header || len > 8192) {
        pos++;
        continue;
      }
      if (pending.size() - pos < static_cast<size_t>(len)) break;
      std::vector<uint8_t> frame(p, p + len);
      sink_(std::move(frame), pts_us);
      pts_us += 1024LL * 1000000LL / 48000LL;  // un frame AAC = 1024 campioni
      pos += static_cast<size_t>(len);
    }
    if (pos > 0) pending.erase(pending.begin(), pending.begin() + pos);
  }
}

void AudioPipeline::ReleaseProcess() {
  if (proc_.hProcess) {
    CloseHandle(proc_.hProcess);
    proc_.hProcess = nullptr;
  }
  if (proc_.hThread) {
    CloseHandle(proc_.hThread);
    proc_.hThread = nullptr;
  }
  proc_.dwProcessId = 0;
  proc_.dwThreadId = 0;
}

void AudioPipeline::Stop() {
  if (!running_.load() && !capture_thread_.joinable() &&
      !proc_.hProcess) {
    if (stdin_w_) {
      CloseHandle(stdin_w_);
      stdin_w_ = nullptr;
    }
    if (stdout_r_) {
      CloseHandle(stdout_r_);
      stdout_r_ = nullptr;
    }
    return;
  }

  running_ = false;
  // Terminare ffmpeg chiude il lato lettura della pipe: la WriteFile del
  // thread di cattura esce con errore invece di restare bloccata.
  if (proc_.hProcess) TerminateProcess(proc_.hProcess, 0);
  // Sblocca subito le I/O in corso (pipe di un ffmpeg che non muore):
  // altrimenti la chiusura della sessione resterebbe appesa sul thread UI.
  if (capture_thread_.joinable()) {
    CancelSynchronousIo(capture_thread_.native_handle());
  }
  if (reader_thread_.joinable()) {
    CancelSynchronousIo(reader_thread_.native_handle());
  }
  if (capture_thread_.joinable()) capture_thread_.join();
  if (stdin_w_) {
    CloseHandle(stdin_w_);
    stdin_w_ = nullptr;
  }
  if (reader_thread_.joinable()) reader_thread_.join();
  if (stdout_r_) {
    CloseHandle(stdout_r_);
    stdout_r_ = nullptr;
  }
  ReleaseProcess();
}
