# App PC Host — InfinityRemote

Host Windows/Linux/macOS: cattura lo schermo a 1920×1080, codifica
H.264/H.265/VP9/AV1 con FFmpeg e invia il video al telefono tramite KCP (P2P
o relay). Inietta mouse e tastiera ricevuti dal controller.

Vedi il [README principale](../README.md) per l'avvio completo dei tre componenti.

## Requisiti

- Flutter 3.44+ con toolchain desktop Windows (Visual Studio C++).
- `ffmpeg.exe` nel `PATH` (consigliato: `winget install Gyan.FFmpeg`).
  Senza FFmpeg l'app si avvia ma non può codificare il video.

## Avvio

```powershell
flutter run -d windows
# oppure build release
flutter build windows --release
.\build\windows\x64\runner\Release\pc_host_app.exe
```

All'avvio l'app si registra sul server Rendez-Vous (`127.0.0.1:21116` di
default) e mostra l'ID dispositivo a 9 cifre da comunicare al telefono.
Se il server è locale (`127.0.0.1`), l'app usa automaticamente l'indirizzo LAN
reale per farsi raggiungere dal telefono.

- **Password di sessione**: opzionale; se impostata, il telefono deve usarla.
- **Codec**: H.264 hardware AMF (default), H.265, VP9 o AV1; bitrate e FPS sono regolabili a runtime.
- **Input remoto / Appunti**: attivabili dai switch nella schermata.

## Interfaccia (v1.1.0)

Stessa veste grafica dell'app telefono: fondo grafite, un solo accento lime,
ID dispositivo in mono grande. I due pannelli si affiancano con la finestra
larga e si impilano sotto i 1080 px.

La barra superiore si può nascondere con il tasto in alto a destra o con
**F10**: al suo posto resta una striscia sottile con lo stato e il tasto
"Mostra barra". La scelta viene ricordata in
`%LOCALAPPDATA%\RemoteControlHost\host_ui.json`.

## Prestazioni (v1.9.2)

- **Cattura 1080p fissa**: 1920×1080, mai ridotta. Il frame BGRA va diretto
  a ffmpeg/AMF (nessuna conversione `swscale` CPU), pipe da 12 MB e scambio
  di buffer: cattura ~2,2 ms, scrittura ~1,2 ms.
- **Frame rate adattivo**: su rete lenta o decoder lento scende il frame rate
  (non la risoluzione), senza scartare frame codificati. Il controllo usa la
  coda KCP e il ritardo in più rispetto all'RTT minimo, come il delay-based
  congestion control di WebRTC.
- **FEC adattiva incrementale**: parità XOR ogni 8 (o ogni 4 sopra il 4% di
  perdite), emessa appena i gruppi entrano nella finestra, non a fine frame.
- **Keyframe dentro un messaggio KCP**: GOP 8 s nominali, VBV 250 ms con tetto
  2000 kbit, `-max_au_size 2000000` (250 KB), burst del pacer 8-48 KB.
- **Trasporto**: RTO minimo 100 ms (prima 40: causava raffiche di
  ritrasmissioni inutili con jitter Wi-Fi e keyframe 1080p), fast-resend a
  2 ACK, buffer UDP di trasmissione 512 KB.
- **Decoder lento**: il telefono chiede un tetto FPS a gradini (prima 30, poi
  24/20/15/12/10) e risale dopo 10 s stabili; la risoluzione resta 1920×1080.

## Note

- La cattura DXGI a 1080p passa a ffmpeg/AMF senza ridimensionamento in C++
  (`ID3D11VideoProcessor` solo se la sorgente non è 1080p) e senza copie in
  Dart: il percorso video resta nel processo nativo.
- La UI è esclusa dall'albero di semantica Windows (`ExcludeSemantics`): una
  regressione del motore Flutter 3.44 nell'`AccessibilityBridge` causava un
  crash nativo (`APPCRASH` in `flutter_windows.dll`) durante gli aggiornamenti
  frequenti della dashboard. L'esclusione mantiene stabile il processo host.
- La registrazione sul server viene ritentata ogni 2 s finché non arriva la
  conferma (utile se il server viene avviato dopo l'app).

