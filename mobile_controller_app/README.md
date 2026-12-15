# App Telefono — InfinityRemote

Controller Android/iOS: decodifica il video H.264/H.265/VP9/AV1 ricevuto dal
PC Host (cattura a 1920×1080) e invia eventi mouse/tastiera tramite KCP (P2P
o relay).

Vedi il [README principale](../README.md) per l'avvio completo dei tre componenti.

## Requisiti

- Flutter 3.44+.
- Android: permesso `INTERNET` (già dichiarato nel manifest).

## Build e installazione

```powershell
flutter build apk --release
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

In alternativa usa l'APK già pronta nella radice del progetto:
`InfinityRemote-Telefono-1.9.2.apk`.

## Uso

1. Avvia il server Rendez-Vous e l'app PC Host.
2. Apri l'app: se il campo server è `127.0.0.1` (o vuoto), l'app cerca il
   server in broadcast sulla LAN e aggiorna l'indirizzo da sola.
3. Inserisci l'**ID PC a 9 cifre** mostrato dall'host e la password (se
   impostata), quindi premi **CONNETTI AL PC**.
4. Se il server non viene trovato, inserisci manualmente l'IP LAN del PC
   (es. `192.168.1.50`) e premi **Registra**.

La sessione mostra FPS, bitrate, RTT e lo stato del canale (`P2P LAN`,
`P2P WAN`, `KCP RELAY`). Il video è adattato all'aspect ratio del PC con
letterbox.

La risoluzione resta 1920×1080. Se il decoder è in ritardo, l'app chiede al
PC un tetto FPS più basso (prima 30, poi un gradino per volta fra 24, 20, 15,
12 e 10) e lo rialza di un gradino dopo 10 s stabili, senza mai ritentare un
livello che ha causato scatti. La coda di decodifica è di 6 frame per
assorbire i keyframe 1080p.

## Diagnostica

I log sono visibili anche da PC:

```powershell
adb logcat -s flutter
```

Ogni riga inizia con `[CTRL]`. La riga `Build v...` indica la versione
installata: se non corrisponde, l'APK sul telefono è vecchia.

