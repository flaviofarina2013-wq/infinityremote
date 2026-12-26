# InfinityRemote — Rendez-Vous + KCP (H.264 / H.265 / VP9 / AV1)

Sistema di controllo remoto composto da tre parti:

| Componente | Percorso | Ruolo |
|---|---|---|
| Server Rendez-Vous | `rendezvous_server/` → `rendezvous_server.exe` | Segnalazione UDP (porta 21116), hole punching, relay KCP |
| App PC Host | `pc_host_app/` | Cattura schermo, codifica video H.264/H.265/VP9/AV1, cattura audio di sistema, iniezione mouse/tastiera |
| App Telefono | `mobile_controller_app/` | Decodifica video e audio, invio input, connessione al PC |

Il protocollo binario è descritto in [PROTOCOL.md](PROTOCOL.md).

**Sito ufficiale:** https://flaviofarina2013-wq.github.io/infinityremote/

**Parole chiave:** controllo remoto, controllo remoto PC, desktop remoto,
accesso remoto, assistenza remota, PC remoto da telefono, controllo remoto
Android, controllo remoto Windows, telefono controlla PC, PC controlla PC,
video H.264, H.265, VP9, AV1, audio AAC, mouse e tastiera da remoto, P2P,
relay KCP, LAN, alternativa gratuita TeamViewer, AnyDesk, RustDesk.

## Download (GitHub Releases)

Versione attuale: **2.4.0** (26 dicembre 2026). Novità di ogni versione in
[CHANGELOG.md](CHANGELOG.md).

- **PC Windows**: [InfinityRemote-PC-Setup-2.4.0.exe](https://github.com/flaviofarina2013-wq/infinityremote/releases/download/v2.4.0/InfinityRemote-PC-Setup-2.4.0.exe) — setup unico con App PC e Server Rendez-vous.
- **PC portatile**: [InfinityRemote-PC-Portable-2.4.0.zip](https://github.com/flaviofarina2013-wq/infinityremote/releases/download/v2.4.0/InfinityRemote-PC-Portable-2.4.0.zip) — senza installazione e senza server.
- **Telefono Android**: [InfinityRemote-Telefono-2.4.0.apk](https://github.com/flaviofarina2013-wq/infinityremote/releases/download/v2.4.0/InfinityRemote-Telefono-2.4.0.apk)
- **Telefono, dentro uno ZIP**: [InfinityRemote-Telefono-2.4.0.zip](https://github.com/flaviofarina2013-wq/infinityremote/releases/download/v2.4.0/InfinityRemote-Telefono-2.4.0.zip) — per mandarlo su WhatsApp, che non apre gli APK.
- **Solo il server**: [InfinityRemote-Server-2.4.0.exe](https://github.com/flaviofarina2013-wq/infinityremote/releases/download/v2.4.0/InfinityRemote-Server-2.4.0.exe)
- Tutte le release: https://github.com/flaviofarina2013-wq/infinityremote/releases

Dopo il setup, avvia prima **Server Rendez-vous** e poi **InfinityRemote PC (Host)** dal menu Start.
Aggiorna **sia il PC sia il telefono**: con una versione vecchia da un lato la
sessione non è cifrata e file, chat e strumenti non compaiono.

## Che cosa fa

- Schermo a 1920×1080 con H.264, H.265, VP9 e AV1, audio del PC, mouse, tastiera e gamepad.
- Telefono → PC, PC → PC e PC → telefono.
- Sessioni cifrate (X25519, ChaCha20-Poly1305), codice in due passaggi, conferma a
  ogni connessione, permessi, dispositivi bloccati e registro degli accessi.
- File e cartelle nei due sensi, con ripresa; chat e lavagna.
- Rubrica per aziende, sedi e reparti, con stato acceso/spento, tempo delle
  sessioni e rapporto da esportare.
- Per i PC Windows: stato e programmi, riga di comando, comandi salvati, blocco,
  riavvio, accensione a distanza. Dal PC anche registrazione, schermate e porte di rete.
- Interfaccia in italiano, inglese, spagnolo, francese, tedesco, portoghese e rumeno.

## Limiti attuali

- **Nessuna firma ufficiale.** L'APK è firmato con la chiave di debug e gli
  eseguibili Windows non sono firmati: Android e Windows chiedono una conferma in più.
- **Solo Windows e Android.** Niente macOS, iOS o Linux.
- **Nessun servizio gestito.** Il server lo avvii tu; con il CGNAT del provider
  serve un IP pubblico, un server esterno o una VPN mesh.
- **Mancano** chiamate vocali, stampa remota, Ctrl+Alt+Canc e il controllo della
  schermata di blocco di Windows.
- **Prove.** Il telefono è stato provato su un emulatore; la cifratura usa
  algoritmi standard ma nessun esperto esterno ha controllato il codice.

## Avvio rapido (PC e telefono sulla stessa rete Wi-Fi/LAN)

1. **Avvia il server** sul PC:
   ```powershell
   .\rendezvous_server.exe
   ```
   Accetta la richiesta del Firewall di Windows per `rendezvous_server.exe`
   (UDP 21116). Per un avvio con opzioni:
   ```powershell
   .\rendezvous_server.exe --bind 0.0.0.0 --port 21116 --stats 15
   ```

2. **Avvia l'app PC Host**:
   ```powershell
   .\pc_host_app\build\windows\x64\runner\Release\pc_host_app.exe
   ```
   L'app si registra da sola e mostra l'**ID a 9 cifre** (es. `123 456 789`).
   Se si imposta una password, il telefono dovrà usarla.

3. **Installa e avvia l'app Telefono**:
   ```powershell
   adb install -r InfinityRemote-Telefono-2.4.0.apk
   ```
   Alla prima registrazione l'app cerca il server in broadcast sulla LAN.
   Inserisci l'ID del PC (e la password) e premi **CONNETTI AL PC**.

Se il server non viene trovato automaticamente, inserisci manualmente
l'indirizzo IP LAN del PC (es. `192.168.1.50`) nel campo *IP / Dominio Server*.
L'app PC mostra la riga **"IP da inserire nel telefono"** con l'indirizzo
corretto (e un pulsante per copiarlo).

> Se l'installazione dell'APK fallisce con
> `INSTALL_FAILED_UPDATE_INCOMPATIBLE`, l'APK ha una chiave di firma
> diversa da quella installata. Per aggiornare serve un APK firmato con la
> stessa chiave, che conserva i dati dell'app. Se invece disinstalli la
> vecchia app (`adb uninstall com.controlloremoto.mobile_controller_app`) e
> installi l'APK nuovo, l'app perde i suoi dati locali
> (`controller_token.hex`, `controller_config.json` in `/data/data/<pkg>/files`)
> e ne crea di nuovi al primo avvio. Dopo il primo rilascio firmato con la
> chiave ufficiale, gli aggiornamenti successivi con la stessa chiave
> conservano i dati senza disinstallare.

## PC–PC, telefono host e PC–telefono

Tutti i dispositivi devono usare lo stesso Server Rendez-vous. Avvialo su
un PC (es. PC A) e consenti UDP 21116 nel Firewall di Windows. Su ogni
dispositivo diverso dal PC del server, nel campo server inserisci l'**IP LAN
del PC del server** (es. `192.168.1.50`), non `127.0.0.1`. Se server e app
girano sullo stesso PC, `127.0.0.1` va bene.

Dove si inserisce il server:

- App PC: pannello **Server rendez-vous e identita controller** (campi
  `IP o dominio del server` e `Porta`), oppure avvio da riga di comando con
  `--server IP[:porta]`.
- App Telefono (modalita host): schermata **Telefono host**, campi server
  (la porta predefinita e `21116`).

### PC controlla PC

1. **PC A (host)**: avvia Server Rendez-vous e l'app PC Host. Annota l'ID a
   9 cifre e la password, se impostata.
2. **PC B (controller)**: avvia l'app PC, premi **Controlla un dispositivo**,
   inserisci l'ID e la password di PC A. Nel pannello server metti l'IP LAN
   di PC A e la porta `21116`, poi premi **CONNETTI**.
3. **Sullo stesso PC**: puoi aprire una seconda istanza in modalita
   controller con:
   ```powershell
   .\pc_host_app.exe --control 123456789 --server 127.0.0.1:21116
   ```
   (lascia aperta la prima istanza come host).

### PC controlla un telefono host

1. **Telefono**: apri l'app e tocca l'icona telefono in alto a destra
   (**Fai controllare questo telefono**). Nella schermata **Telefono host**
   inserisci IP LAN del PC del server e porta, premi **AVVIA HOST**,
   concedi la condivisione dello schermo e abilita l'accessibilita
   `InfinityRemote input`. Annota l'ID a 9 cifre.
2. **PC**: apri l'app PC in modalita controller (**Controlla un dispositivo**),
   inserisci l'IP LAN del PC del server (o `127.0.0.1` se e lo stesso PC),
   l'ID del telefono e premi **CONNETTI**.

### Telefono controlla un PC

Segui l'**Avvio rapido** qui sopra, ma nell'app Telefono inserisci l'IP LAN
del PC del server se il server non e sul PC che vuoi controllare.

## Comandi sul telefono

- **Pinch con due dita**: zoom del video (da 1x a 4x). Il pulsante per
  reimpostare lo zoom compare nella barra in alto.
- **Un dito**: muove il puntatore e clicca. La freccia è disegnata sul
  telefono, non nel video del PC: segue il dito senza ritardo.
- **Trackpad**: un dito muove il cursore. La barra in basso ha Click SX,
  Click DX, Scorri Su, Scorri Giù e DRAG (blocca il tasto sinistro).
- **Puntatore**: il pulsante Impostazioni (in alto a destra) apre la scheda
  Puntatore: dimensione 80-220%, colore, forma freccia/punto, sensibilità
  trackpad e vibrazione. Le scelte restano salvate.

## Diagnostica rapida

L'app telefono stampa i suoi log anche su logcat, con il tag `CTRL`:

```powershell
adb logcat -s flutter
```

Esempio di sessione corretta:

```
[CTRL] Build v2.4.0 (2026-12-26)
[CTRL] Server Rendez-Vous trovato: 192.168.1.50:21116
[CTRL] Controller registrato! ID: 987 654 321 | Pubblico: ...
[CTRL] PunchInit ricevuto per PC 123 456 789 (ConvID=...)
[CTRL] Tunnel KCP P2P diretto (LAN) con 192.168.1.50:xxxxx
```

L'app PC stampa su console i log con il tag `HOST` (avviandola da terminale).
Se compare `Nessuna RegisterAck dal server`, i pacchetti UDP non arrivano:
controlla il firewall di Windows e che telefono e PC siano sulla stessa rete.

### Errori comuni

| Messaggio | Causa | Rimedio |
|---|---|---|
| `Server Rendez-Vous non raggiungibile` | server spento, firewall, o telefono su un'altra rete | avvia `rendezvous_server.exe`, consenti UDP 21116, inserisci l'IP LAN del PC |
| `Il PC Host risulta offline` | app PC chiusa o ID sbagliato | controlla l'ID a 9 cifre mostrato dall'app PC |
| `Password errata` | password impostata sul PC | usa la stessa password nel campo apposito |
| Video nero ma connesso | nessun frame decodificato | premi l'icona keyframe (PLI) nella schermata di sessione |

## Build da sorgente

Versioni richieste (fisse, come in CI):

- Flutter **3.44.7** (Dart 3.12.2).
- Rust **1.99.0** con `rustfmt` e `clippy` (fissato da
  `rendezvous_server/rust-toolchain.toml`).
- Visual Studio Build Tools 2022 con Desktop C++ e Windows 10 SDK.
- JDK 21 e Android SDK 36 per l'APK.

```powershell
# Server
cd rendezvous_server
cargo build --release --locked
copy target\release\rendezvous_server.exe ..

# App PC Host
cd pc_host_app
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub

# App Telefono (serve una chiave di firma release, vedi sotto)
cd mobile_controller_app
flutter pub get --enforce-lockfile
flutter build apk --release
```

Per l'APK release non usare `--no-pub`: senza `pub get` la build puo non
rigenerare `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
(serve ad esempio per `integration_test`).

La CI in `.github/workflows/ci.yml` esegue gli stessi controlli su ogni pull
request (Rust, app PC, app Telefono) e salva i log come artefatto se fallisce.
Il workflow `.github/workflows/release.yml` prepara gli artefatti della
release (vedi sotto).

## Firma Android e release

### Firma di release

La build release dell'APK richiede una chiave di firma. I task Gradle di
release (`assembleRelease`, `bundleRelease`, `build`, `assemble`) si fermano
con errore se la chiave manca; la build debug funziona senza chiave e usa la
firma debug.

Le credenziali si possono dare in due modi. Le variabili d'ambiente vincono
sul file.

Variabili d'ambiente:

- `ANDROID_KEYSTORE_FILE`: percorso del keystore (assoluto o relativo a
  `android/`).
- `ANDROID_KEYSTORE_PASSWORD`.
- `ANDROID_KEY_ALIAS`.
- `ANDROID_KEY_PASSWORD`.

File `mobile_controller_app/android/key.properties` (vedi
`android/key.properties.example`):

```properties
storeFile=keystore/infinityremote-release.jks
storePassword=cambia-questa-password
keyAlias=infinityremote
keyPassword=cambia-questa-password
```

Non committare `key.properties` ne il keystore.

```powershell
# esempio con variabili d'ambiente (PowerShell)
$env:ANDROID_KEYSTORE_FILE = "C:/percorso/infinityremote-release.jks"
$env:ANDROID_KEYSTORE_PASSWORD = "..."
$env:ANDROID_KEY_ALIAS = "infinityremote"
$env:ANDROID_KEY_PASSWORD = "..."
cd mobile_controller_app
flutter build apk --release
```

> Un APK firmato con una chiave diversa non aggiorna un'APK gia installato
> (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`). Disinstallare cancella i dati
> locali dell'app, come spiegato sopra.

### Manifest e verifica della release

- `RELEASE_MANIFEST.json`: schema 1, tag `v2.4.0`, elenco degli artefatti
  (APK, ZIP portatile, Setup, `vc_redist`), dimensioni e SHA-256, versione e
  compatibilita del protocollo, stato della firma
  (`android_signing.status`), certificato atteso
  (`expected_certificate_sha256`), percorso di aggiornamento supportato.
- `scripts/verify-release.py`: controlla il manifest e gli artefatti in
  `dist/`. Uso:
  ```powershell
  py -3 scripts/verify-release.py --manifest RELEASE_MANIFEST.json --dist dist
  py -3 scripts/verify-release.py --check-apk-signature dist/InfinityRemote-Telefono-2.4.0.apk
  ```
  Il gate di pubblicazione fallisce se `expected_certificate_sha256` e
  vuoto oppure se l'APK in `dist/` e firmato debug o non e pubblicabile.

Stato attuale: la chiave ufficiale non e disponibile, quindi
`expected_certificate_sha256` e `null` e `android_signing.status` e
`blocked`. L'APK distribuito nelle release di GitHub e firmato con la chiave
debug, la stessa di tutte le versioni pubblicate: si aggiorna sopra le
precedenti, ma lo script segnala il gate come non superato finche non viene
impostato il certificato ufficiale.

### Workflow di release

`.github/workflows/release.yml` si avvia con `workflow_dispatch` o con un tag
`v*`. Fa due job:

- `apk`: decodifica il keystore dal secret `ANDROID_KEYSTORE_BASE64` (con
  `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`)
  in `$RUNNER_TEMP/infinityremote-release.jks`, costruisce l'APK release,
  esegue `--check-apk-signature` come gate prima di caricare l'APK, poi
  carica gli altri artefatti.
- `windows`: costruisce l'app PC, prepara lo ZIP portatile con
  `Compress-Archive` e il Setup con Inno Setup (`ISCC.exe`, installato via
  Chocolatey se assente) e carica gli artefatti.

Se i segreti di firma non ci sono, il job `apk` viene saltato con un avviso e
non carica nessun APK. Non crea release GitHub automatiche; gli hash nel manifest vanno aggiornati dopo una build con la chiave
ufficiale, perche rebuild successivi non sono garantiti identici.

## Come viene scelta la rete

- L'app PC sceglie l'interfaccia LAN reale (preferisce Wi-Fi/Ethernet,
  esclude adattatori virtuali WSL/Hyper-V/VMware) e, se il server è
  `127.0.0.1`, si registra usando quell'IP: così il server comunica al
  telefono un endpoint raggiungibile per il P2P.
- L'app Telefono rileva il server con una `DiscoverReq` UDP in broadcast
  (`0x12`) su ogni interfaccia IPv4 e usa l'indirizzo del primo
  `DiscoverAck` (`0x13`).
- Se il P2P diretto non si stabilisce entro ~0,8 s, entrambe le app passano
  automaticamente al relay KCP attraverso il server.

## Uso del PC da fuori casa

### Modalità LAN (predefinita)

Di norma il server lavora solo sulla rete locale: **non contatta il router**,
non apre porte e non esegue la verifica STUN. Telefono e PC Host si
collegano quando sono sulla stessa rete Wi-Fi/Ethernet.

Per questo il server si avvia senza opzioni, e così fanno i collegamenti
creati dall'installer:

```powershell
.\rendezvous_server.exe
```

### Accesso da fuori casa: attivazione esplicita

Per collegarsi da fuori casa il telefono deve poter raggiungere il server
Rendez-Vous su Internet, quindi la porta UDP 21116 deve arrivare al PC.
Il server chiede l'apertura al router **solo** se lo avvii con `--upnp`:

```powershell
.\rendezvous_server.exe --upnp
```

Con `--upnp` il server apre la porta sul router senza toccare il pannello
di configurazione:

1. prova **UPnP-IGD** (discovery SSDP + `AddPortMapping` SOAP);
2. se il router non espone UPnP, prova **NAT-PMP/PCP** (RFC 6886) sul
   gateway ricavato da `GetBestRoute` (non si assume `x.y.z.1`: molti router,
   Fastweb Fastgate compreso, usano `x.y.z.254`);
3. chiede un mapping a **durata finita** (predefinita 3600 s = 1 ora, minima
   60 s; un valore 0 o minore di 60 viene rifiutato) e lo rinnova in
   background a metà durata, segnalando in console se il rinnovo fallisce.

Il mapping viene **rimosso all'uscita** (Ctrl+C) quando è stato aperto con
UPnP su Windows. Con NAT-PMP/PCP la rimozione avviene alla scadenza del
lease, perché il rinnovo controllato richiede un lease finito.

Subito dopo l'apertura il server **verifica davvero** se il PC è raggiungibile
dall'esterno con una richiesta STUN (RFC 5389): confronta la porta con cui
Internet lo vede (`XOR-MAPPED-ADDRESS`) con quella di ascolto.

```
  Port forwarding automatico
  Metodo      : UPnP
  Porta       : 21116 -> 21116
  Lease       : 3600 s (rinnovato a metà)
  Rimozione   : automatica all'uscita (Ctrl+C)
  Per non aprirla: avvia senza --upnp

  Raggiungibilità da Internet
  Visibile da Internet : 203.0.113.10:45678 (porta locale 21116)
  Accesso da fuori    : BLOCCATO dal provider (CGNAT)
```

In modalità LAN la sezione di raggiungibilità indica che la verifica non è
stata eseguita e suggerisce `--upnp`. Per disattivare l'apertura basta
riavviare il server senza `--upnp` (oppure con `--no-upnp`).

Opzioni utili:

| Opzione | Significato |
|---|---|
| `--upnp` | apre la porta sul router (modalità fuori casa); senza questa opzione resta in modalità LAN |
| `--no-upnp` | non aprire la porta sul router (annulla `--upnp` e `RENDEZVOUS_NO_UPNP`) |
| `--external-port <P>` | porta pubblica diversa da quella di ascolto |
| `--upnp-lease <SEC>` | durata del mapping in secondi (predefinita 3600, minima 60) |
| `--gateway <IP>` | gateway esplicito per NAT-PMP |

### Firewall di Windows

L'installer aggiunge due regole in ingresso, solo UDP e legate ai programmi:
`InfinityRemote PC Host` (`pc_host_app.exe`) e `InfinityRemote Server`
(`rendezvous_server.exe`), attive sui profili **Dominio** e **Privato**.
La vecchia regola generica sulla porta 21116 viene rimossa in aggiornamento.

L'accesso da reti che Windows classifica come **pubbliche** (per esempio una
VPN o una rete pubblica) è una scelta separata: nel setup va selezionata la
voce **Consenti accesso da reti pubbliche o VPN (profilo Pubblico)**, non
selezionata di default; in quel caso le regole includono anche il profilo
Pubblico.

Se una regola non viene creata l'installer registra nel log quale operazione
è fallita e mostra un messaggio recuperabile: l'installazione si completa e
la modalità LAN funziona lo stesso.

### Se il provider usa CGNAT

Molti operatori (tra cui Fastweb su molte linee) mettono un **secondo NAT**
davanti al router: il port forwarding sul router viene creato, ma la porta
non è raggiungibile perché è il NAT dell'operatore a riscrivere la porta
(il server lo rileva e lo segnala). In quel caso servono alternative:

1. **IP pubblico dal provider** — è la soluzione più semplice: con un IP
   pubblico il port forwarding automatico funziona e il server mostra
   `Accesso da fuori : ATTIVO` con l'indirizzo da digitare nel telefono.
2. **Server su un host pubblico** (VPS o PC con IP pubblico): basta eseguire
   lo stesso `rendezvous_server` là (nessuna modifica: ascolta su
   `0.0.0.0:21116`). Telefono e PC Host si collegano entrambi in **uscita**,
   quindi il CGNAT di casa non conta; se il P2P non riesce, il flusso passa
   dal relay del server. Nel telefono va inserito l'IP pubblico del server.
3. **VPN mesh** (Tailscale, ZeroTier…): installata su PC e telefono, il
   telefono digita l'IP `100.x` del PC al posto dell'IP del server. Il server
   stampa già gli indirizzi di questo tipo che trova.

Con l'IP pubblico il relay funziona sempre, anche quando il P2P non è
possibile (server e PC Host sulla stessa LAN non si scambiano l'endpoint
pubblico del PC): il video passa dal server, che è raggiungibile da fuori.
Le app passano al relay entro ~0,3 s quando si accorge che il PC non ha
un indirizzo pubblico raggiungibile, quindi non si perdono secondi in attesa.

L'IP pubblico residenziale cambia nel tempo: nel campo **Server Rendez-Vous**
del telefono si può scrivere un nome DNS (es. un DDNS gratuito tipo
`casarossa.duckdns.org`) invece dell'IP, così non va aggiornato a mano.

## Prestazioni della 2.4.0

Misure fatte con due programmi sullo stesso PC e con un telefono emulato.

| | Misura |
|---|---|
| Collegamento diretto | circa 35 ms |
| Prima immagine, PC–PC | 0,2–0,5 s |
| Collegamento tramite il server | circa 0,8 s |
| Fluidità PC–PC a 1920×1080 | 59 fps con circa 4 Mbps |
| Ritardo PC–PC, dalla cattura all'arrivo | 6–8 ms, più circa 6 ms di decodifica |

## Note tecniche sul flusso video (dalla 1.9.2)

Descrivono come è nata la pipeline. Alcuni valori sono cambiati nelle versioni
successive: fanno fede il codice e [CHANGELOG.md](CHANGELOG.md).

La cattura e l'encoding lavorano a **1920×1080**, senza ridurre la risoluzione.
L'encoder hardware AMF regge 60 fps a 1080p (benchmark sintetico: ~118 fps) e
la pipeline usa le stesse tattiche dei progetti open source (Sunshine/Moonlight,
WebRTC, KCP), con i valori di encoding derivati dal codice di Sunshine. Prova
su emulatore Android con decoder software: 50 s a 1920×1080, media 33,5 fps,
30 fps stabili e poi 33–40 fps, 0 frame persi dopo l'avvio, latenza HUD
75–98 ms.

**Tattiche open source usate**

- **Sunshine**: H.264/HEVC AMF `lowlatency_high_quality`, VBAQ attivo,
  preanalysis spento, nessun B-frame, 1 slice, `async_depth 1`, `enforce_hrd`
  e `max_au_size`; cattura audio WASAPI loopback.
- **Moonlight**: H.264 hardware come default, richiesta IDR/PLI e attesa del
  keyframe dopo una perdita, coda limitata, FEC, salto dei frame identici.
- **WebRTC / RFC 8085**: pacer a 1,5× il bitrate, controllo di congestione
  basato sul ritardo, FEC adattiva, frame rate adattivo prima del bitrate.
- **KCP turbo**: MTU 1200, finestra adattiva, fast-resend a 2 ACK, RTO minimo
  100 ms, FEC applicata sopra KCP.

**Codec**

| Codec | Implementazione | Note |
|---|---|---|
| **H.264** (default) | `h264_amf` hardware | qualità/bitrate migliore, latenza minima |
| **H.265** | `hevc_amf` hardware | ~10% di bitrate in meno a parità di qualità |
| VP9 | `libvpx-vp9` software (realtime) | compatibilità |
| AV1 | `libaom-av1` software | solo se la GPU non lo supporta in hardware |

Se l'encoder hardware non è disponibile si passa automaticamente a
`libx264`/`libx265` con `-tune zerolatency` (il flusso resta identico per il
telefono).

**Audio del PC (`windows/runner/audio_pipeline.*`)**

- Cattura **WASAPI loopback** del dispositivo di uscita predefinito: si sente
  quello che esce dalle casse/cuffie del PC (musica, video, giochi), non il
  microfono. È lo stesso metodo usato da Sunshine e OBS.
- Formato richiesto al mixer: 48 kHz stereo float, con `AUTOCONVERTPCM` il
  motore audio converte da solo qualunque formato del dispositivo.
- Encoder **AAC-LC 128 kbps** in un processo ffmpeg: PCM su stdin, frame ADTS
  su stdout (stessa idea di Moonlight, che usa Opus). Latenza dell'encoder
  ~21 ms (un frame AAC = 1024 campioni).
- I frame viaggiano su KCP con il messaggio `0x25 AudioFrame` e non vengono
  mai scartati per congestione: sono ~300 byte ogni 21 ms.
- Sul telefono `MediaCodec` decodifica l'AAC e `AudioTrack` lo riproduce in un
  thread dedicato, con buffer basso (~40 ms). L'audio parte con la sessione e
  si ferma alla disconnessione, anche se il video cambia codec.

**Cattura ed encoding (`windows/runner/video_pipeline.*`)**

- Cattura DXGI Desktop Duplication a **1920×1080**, mai ridotta: il frame BGRA
  passa direttamente a ffmpeg/AMF (niente `swscale` CPU; l'encoder converte in
  NV12 sulla GPU). `ID3D11VideoProcessor` entra in gioco solo se la sorgente
  non è già 1080p. Buffer pipe da 12 MB e scambio di buffer invece di copie:
  cattura ~2,2 ms, scrittura verso ffmpeg ~1,2 ms a 1080p.
- `timeBeginPeriod(1)`: la risoluzione di default del timer di Windows è
  15,6 ms, quindi ogni `sleep_for` corto dormiva ~16 ms e la pipeline si
  fermava a ~40 FPS.
- Pacing sul *prossimo slot*: nessuna deriva, frame rate costante.
- Il cursore non è disegnato nel video: il telefono mostra una freccia
  locale che segue il dito, quindi non c'è il ritardo del puntatore.
- `-async_depth 1`: con il default (16) l'encoder tiene 16 frame in coda, cioè
  ~270 ms di latenza nascosta.
- Rate control **CBR con VBV di 250 ms** (tetto 2000 kbit), `enforce_hrd=1` e
  `-max_au_size 2000000`: nessuna access unit supera 250 KB, quindi anche un
  keyframe 1080p resta dentro un singolo messaggio KCP (≤255 frammenti).
  Il VBR con VBV di 4 frame rendeva VP9/H.265 instabili e la qualità peggiore.
- **Frame identici non codificati**: DXGI segnala un frame anche quando il
  compositor ridisegna pixel uguali. Un `memcmp` con l'ultimo frame inviato
  salta l'encoding (stessa idea del VFR di Sunshine). Questo è il risparmio
  di rete sicuro: non cambia la qualità.
- GOP 8 s nominali (480 frame): se il primo keyframe va perso (VP9 impiega
  ~300 ms ad avviarsi) il video si riprende con la PLI del telefono; il GOP
  resta una rete di sicurezza. A 30 fps reali il keyframe periodico cade ogni
  16 s, non ogni 8 s.
- Controllo di congestione AIMD: guarda solo i segmenti **già inviati e non
  confermati** (la coda del pacer è normale e non è congestione). Soglia: 1,5×
  la banda per RTT + 50 ms; scende del 20% dopo 1,5 s di coda alta (solo con
  gli FPS al minimo) e risale del 15% dopo 6 s di coda bassa (cooldown 10 s).
  Il pacer segue il bitrate effettivo dell'encoder, non il target scelto. Dopo
  un keyframe accettato il budget di coda ha una tolleranza di 1,2 s (1,5 s
  nel controllo FPS nativo), così l'IDR 1080p non viene scambiato per
  congestione.
- **Il keyframe non riavvia più la pipeline.** Una `StreamControl` PLI del
  telefono riavviava *tutto* (cattura DXGI compresa): 300–600 ms di video
  fermo, e con una rete con perdite le PLI arrivano spesso. Ora si riavvia
  solo il processo encoder (~40 ms, la cattura resta viva) e al massimo una
  volta ogni 350 ms.
- **Griglia di cattura fissa**: quando un frame viene saltato per congestione
  lo slot temporale avanza lo stesso, saltando slot interi se si è in ritardo.
  Prima lo slot veniva riallineato a "adesso": dopo ogni salto partiva una
  raffica di frame, la coda si riempiva di nuovo e il frame rate pulsava.
- Cambio di frame rate **senza riavvio**: si alimenta l'encoder più lentamente
  (nessun keyframe forzato, nessun buco). Un cambio di bitrate riavvia solo
  l'encoder; un cambio di codec riavvia la pipeline. Cambiare appunti o input
  remoto non la riavvia.

**Trasporto (KCP su UDP)**

- `RawDatagramSocket.send` restituisce 0 quando il buffer del kernel è
  momentaneamente pieno e il datagramma viene perso *in silenzio*: a 60 FPS
  ciò significava il 30–40% di perdite, ritrasmissioni continue e ritardo
  crescente. `lib/network/udp_send_queue.dart` riaccoda e ritenta al turno
  successivo dell'event loop → perdite 0.
- Buffer UDP alzati a 4 MB (`lib/network/udp_socket_tuning.dart`).
- **MTU 1200** invece di 1350. Tailscale/WireGuard (e IPsec, e molti router
  con PPPoE) ha MTU 1280: un datagramma KCP da 1350 byte diventava 1378 con
  UDP+IP e il tunnel lo scartava o lo frammentava, con perdite a raffica che
  nessuna ritrasmissione recupera in tempo. Era la causa principale
  dell'instabilità con Tailscale attivo.
- **Pacing** dei datagrammi (`flush()` in `lib/network/kcp_transport.dart`):
  un frame non esce più come una raffica alla velocità della linea, ma
  spalmato sul tempo, a 1,5x il bitrate del video. È quello che fanno il pacer
  di WebRTC e i client Moonlight/Sunshine; le raffiche riempiono i buffer e
  fanno scartare i pacchetti a gruppi (`RFC 8085` §3.1.6).
- **RTO minimo 100 ms** (era 40): con RTT basso e jitter Wi-Fi, o durante il
  burst di un keyframe 1080p, 40 ms facevano partire decine o centinaia di
  ritrasmissioni inutili al secondo, che a loro volta riempivano la coda del
  telefono. FEC e fast-resend coprono le perdite reali; l'RTO è l'ultima
  risorsa. Nella prova 1080p: `rtx=0` per tutta la sessione.
- **Finestra adattiva**: non più 48 segmenti fissi (64 KB), ma almeno il
  bandwidth-delay product (bitrate × RTT misurato, +25%). Su un link con RTT
  60–120 ms la finestra fissa era *sotto* la banda per RTT: la coda non si
  svuotava mai, l'AGC tagliava il bitrate di continuo e il frame rate
  oscillava fra 20 e 60. Ora la finestra non è mai il collo di bottiglia e il
  tetto a 256 segmenti evita di costruire secondi di ritardo.
- **Coda limitata**: se la rete non tiene il passo, il frame nuovo viene
  *scartato* (non accodato) e si chiede subito un IDR all'encoder, così la
  latenza resta piatta. Dopo il primo scarto non si inviano più P-frame fino
  all'IDR: erano inutili (dipendevano dal frame perso) e producevano immagini
  sovrapposte sul telefono. Stessa politica di Moonlight (coda limitata +
  "Waiting for IDR frame").
- **Timestamp per frame**: una coda FIFO accoppia ogni frame in uscita
  dall'encoder al timestamp della cattura che lo ha prodotto. Prima tutti i
  frame portavano il timestamp dell'ultima cattura.
- Se il peer non conferma nulla per 6 s la sessione viene chiusa invece di
  ritrasmettere all'infinito.

**1080p, rete lenta e Wi-Fi debole (v1.9.2)**

- **Frame rate adattivo, risoluzione fissa.** La risoluzione resta 1920×1080:
  quando la rete non regge, la pipeline abbassa gli FPS alimentati all'encoder
  (da 60 fino a 10) invece di scartare frame già codificati. Scartare un
  P-frame rompe la catena dei riferimenti e obbliga a un IDR, cioè a uno
  scatto ancora più lungo. Il controllo guarda la coda KCP e il ritardo in più
  rispetto all'RTT minimo (lo stesso segnale del delay-based congestion
  control di WebRTC): scende in ~150 ms, risale con isteresi in ~700 ms.
  È la politica di Moonlight/Parsec: prima il frame rate, poi il bitrate.
- **FEC adattiva (parità XOR).** Quando la rete perde pacchetti, il PC
  aggiunge un segmento di parità ogni 8 (o ogni 4 se le perdite superano il
  4%). Il telefono ricostruisce il segmento perso senza aspettare la
  ritrasmissione KCP, che costava un RTT intero di video fermo. La parità
  viene emessa appena i segmenti di un gruppo entrano nella finestra, non a
  fine frame: anche un keyframe 1080p da 200+ frammenti si recupera subito. Su
  una LAN pulita la parità resta spenta: nessun costo di banda. Il telefono
  dichiara il supporto con `StreamControl 0x08`; un APK vecchio non lo dichiara
  e il PC non invia parità.
- **Keyframe meno costosi.** GOP 8 s nominali, VBV 250 ms con tetto a
  2000 kbit e `-max_au_size 2000000` (250 KB): un IDR non può più valere
  mezzo secondo di banda e sta in un solo messaggio KCP. Il burst del pacer
  per il keyframe è proporzionale al bitrate (8-48 KB) invece di 48 KB fissi,
  che su un link da 1 Mbps erano 0,4 s di dati in un colpo.
- **Coda del kernel più corta.** Il buffer UDP di trasmissione scende da 4 MB
  a 512 KB: dopo una pausa del Wi-Fi il kernel non consegna più secondi di
  video vecchio tutti insieme. La ricezione resta a 4 MB per assorbire i
  burst dei keyframe.
- **Bitrate adattivo più pronto.** Scende dell'20% dopo 1,5 s di coda piena
  (prima 4 s e -25%) e solo quando gli FPS sono già al minimo; risale del 15%
  dopo 6 s di coda bassa con gli FPS al massimo. Il pacer KCP segue il bitrate
  effettivo dell'encoder, non il target scelto: su un link lento non spinge
  più a 1,5x il target riempiendo le code.
- **Decoder lento adattivo.** Se il telefono non riesce a decodificare tutti i
  frame (coda decoder da 6 frame piena), chiede al PC prima 30 fps
  (`StreamControl 0x09`), poi un gradino in meno per volta (24, 20, 15, 12,
  10) al massimo ogni 1,5 s: mai un salto diretto al minimo. Dopo 10 s
  consecutivi stabili senza drop risale di un gradino; un livello che ha già
  causato overload non viene ritentato nella sessione. La risoluzione resta
  sempre 1920×1080 e il bitrate non cambia.
- **Cambio FPS senza riavvio.** Il frame rate si cambia alimentando l'encoder
  più lentamente, senza riavviare ffmpeg: niente keyframe forzato e niente
  buco di ~40 ms quando si sposta lo slider.

**Telefono**

- Decodifica in ordine con una coda di 6 frame a 1080p: assorbe il picco di
  un keyframe senza saltare nessun P-frame a metà catena. Se la coda è piena
  il decoder è davvero in ritardo: si svuota, si aspetta un IDR e si chiede
  al PC un tetto FPS più basso.
- **Un frame perso chiede subito un IDR.** Appena la sequenza ha un buco si
  smette di alimentare `MediaCodec` e parte una PLI (al massimo una ogni
  300 ms). La richiesta si ripete finché l'IDR non arriva, anche se la prima
  va persa durante l'avvio dell'encoder (caso VP9). Come Moonlight:
  "Waiting for IDR frame".
- Il decoder Android aspetta 2 ms per un buffer di input prima di scartare il
  frame: riduce gli scarti senza bloccare la UI.
- L'app PC riconosce `100.64.0.0/10` (VPN mesh): il tunnel Tailscale viene
  mostrato come collegamento diretto, non come hole-punch WAN.
- Per H.264/H.265 i parametri di configurazione (SPS/PPS) vengono estratti dal
  keyframe e passati a `MediaCodec` come `csd-0`/`csd-1`: senza, il decoder non
  parte o produce schermo verde.
- `0x24 ClockSync` allinea gli orologi: la latenza mostrata nel HUD è reale
  (senza sincronizzazione sarebbe sbagliata di secondi).
- Il contatore FPS conta le frame realmente renderizzate da `MediaCodec`, non i
  messaggi ricevuti.

## Test

```powershell
cd rendezvous_server      ; cargo fmt --check ; cargo clippy --locked --all-targets -- -D warnings ; cargo test --locked
cd pc_host_app            ; flutter pub get --enforce-lockfile ; flutter analyze --no-pub ; flutter test --no-pub -r expanded
cd mobile_controller_app  ; flutter pub get --enforce-lockfile ; flutter analyze --no-pub ; flutter test --no-pub -r expanded
```

Test end-to-end su dispositivo/emulatore Android (server e app PC già attivi):

```powershell
cd mobile_controller_app
flutter test integration_test/remote_session_test.dart -d emulator-5554 `
  --dart-define=SERVER_IP=10.0.2.2 --dart-define=HOST_ID=123456789
# con --dart-define=SERVER_IP=auto prova l'auto-discovery in broadcast
```

La prova H.264 1080p di 50 s su emulatore (decoder software, schermo animato)
ha dato 1920×1080, 33,5 fps medi, 30 fps stabili e poi 33–40 fps, 0 drop dopo
l'avvio e latenza HUD 75–98 ms.

## Diagnostica

- Server: log su console (`[REGISTER]`, `[PUNCH]`, `[RELAY_FALLBACK]`, `[STATS]`).
- App PC: pannello **Registro eventi & diagnostica rete** (anche su console,
  tag `HOST`, se avviata da terminale).
- App Telefono: pannello **Log diagnostica rete**, badge di stato e log su
  logcat (`adb logcat -s flutter`, tag `CTRL`).

Se il telefono non si connette:

1. Verifica che il server sia in ascolto e che il firewall consenta UDP 21116.
2. Verifica che telefono e PC siano sulla stessa sottorete (per il P2P LAN).
3. Inserisci manualmente l'IP LAN del PC nell'app telefono (lo mostra l'app PC).
4. Controlla che l'ID del PC sia quello mostrato dall'app host (9 cifre).

## Domande frequenti (FAQ)

### Che cos'è InfinityRemote?

InfinityRemote (Controllo Remoto) è un programma gratuito su GitHub per il
controllo remoto di un PC Windows da telefono Android o da un altro PC.
Comprende un server rendez-vous, un'app PC host e un'app telefono.

### InfinityRemote è gratuito?

Sì. Il download delle release per Windows e Android è gratuito su
[GitHub Releases](https://github.com/flaviofarina2013-wq/infinityremote/releases).

### Su quali sistemi funziona InfinityRemote?

Funziona su Windows per l'app PC host, il server rendez-vous e il controllo
PC–PC, e su Android per l'app telefono.

### Come si usa InfinityRemote in LAN?

Avvia il Server Rendez-vous e l'app PC Host sul PC Windows, poi installa
l'app Telefono su Android, inserisci l'ID del PC e la password e premi
CONNETTI AL PC. Il PC e il telefono devono essere sulla stessa rete Wi-Fi o
LAN.

### Si può usare InfinityRemote da fuori casa?

Sì. Con il port forwarding attivo, oppure con UPnP o NAT-PMP (opzione
`--upnp`), si usa anche fuori dalla rete locale.

## Link

- Sito ufficiale: https://flaviofarina2013-wq.github.io/infinityremote/
- Sitemap: https://flaviofarina2013-wq.github.io/infinityremote/sitemap.xml
- Guida per motori di ricerca e IA: https://flaviofarina2013-wq.github.io/infinityremote/llms.txt
- Release: https://github.com/flaviofarina2013-wq/infinityremote/releases
