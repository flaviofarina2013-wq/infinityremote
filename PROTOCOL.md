# Protocollo Rendez-Vous & Trasporto KCP (H.264 / H.265 / VP9 / AV1)

Specifica condivisa tra:
1. **Rendez-Vous Server (`rendezvous_server.exe`)** — Porta UDP default `21116`
2. **App Flutter Telefono** (Controller Android/iOS)
3. **App Flutter PC** (Host Windows/Linux/macOS)

## 1. Intestazione Binaria RV v1 (4 Byte, Big-Endian)
Ogni pacchetto di segnalazione o relay inizia con:
- `[0..2]`: Magic `0x52 0x56` (`"RV"`)
- `[2]`: Versione `0x01`
- `[3]`: Opcode

I pacchetti KCP P2P diretti hanno nei primi 4 byte il `conv_id` negoziato (`ikcp` Little-Endian, con controllo anti-collisione garantito lato server affinché né i primi 2 byte LE né BE siano mai `0x52 0x56` `"RV"`).

## 2. Tabella Pacchetti Rendez-Vous (UDP)
| Opcode | Nome | Direzione | Payload |
|---|---|---|---|
| `0x01` | `RegisterReq` | Client -> Server | `token[16]` (non tutto zero), `device_type[1]`, `lan_ip[4]`, `lan_port[2]`, `pass_hash[32]` (55B) |
| `0x02` | `RegisterAck` | Server -> Client | `assigned_id[4]` (9 cifre), `pub_ip[4]`, `pub_port[2]`, `status[1]` (`0=OK, 1=InvalidToken`) (11B) |
| `0x03` | `HeartbeatPing` | Client -> Server | `device_id[4]`, `timestamp_ms[8]` (12B) |
| `0x04` | `HeartbeatPong` | Server -> Client | `timestamp_ms[8]`, `online_peers[4]` (12B) |
| `0x05` | `ConnectReq` | Client -> Server | `source_id[4]`, `target_id[4]`, `token[16]`, `pass_hash[32]` (56B) |
| `0x06` | `PunchInit` | Server -> Entrambi | `peer_id[4]`, `peer_pub[6]`, `peer_lan[6]`, `conv_id[4]`, `role[1]` (`1=Host, 2=Client`) (21B) |
| `0x07` | `ConnectErr` | Server -> Client | `target_id[4]`, `err_code[1]` (`1=Offline, 2=BadPass, 3=Unauth, 4=Self`) (5B; v2 aggiunge `attempt_id[4]` e i codici `5=UpdateRequired`, `6=Busy`, vedi §5) |
| `0x08` | `RelayOpenReq` | Client -> Server | `source_id[4]`, `target_id[4]`, `conv_id[4]` (12B) |
| `0x09` | `RelayOpenAck` | Server -> Entrambi | `peer_id[4]`, `conv_id[4]`, `status[1]` (9B) |
| `0x10` | `RelayKcpData` | Peer <-> Server | `source_id[4]`, `target_id[4]`, `kcp_frame[...]` |
| `0x11` | `DisconnectNotify` | Peer <-> Server | `source_id[4]`, `target_id[4]` (8B; v2 aggiunge `session_id[4]`, vedi §5) |
| `0x12` | `DiscoverReq` | Client -> Server | *(vuoto)* — inviato in broadcast UDP per trovare il server sulla LAN |
| `0x13` | `DiscoverAck` | Server -> Client | `server_port[2]` (2B) |
| `0x14` | `PresenceReq` | Client -> Server | `source_id[4]`, `token[16]`, `count[1]` (max 64), `device_id[4]` x `count` (dalla 2.4.0) |
| `0x15` | `PresenceAck` | Server -> Client | `count[1]`, poi `device_id[4]`, `state[1]` x `count` (`0=spento, 1=acceso, 2=in una sessione`) |

## 3. Flusso di Connessione P2P KCP + Codec Video
0. Se l'app telefono non conosce l'indirizzo del server, invia `DiscoverReq` (`0x12`) in broadcast UDP sulla porta 21116 per ogni interfaccia IPv4 attiva. Il server risponde con `DiscoverAck` (`0x13`) contenente la propria porta; l'app usa l'indirizzo sorgente della risposta come server Rendez-Vous.
1. Ogni app genera localmente un `token` casuale da 16 byte salvato su disco e invia `RegisterReq` (`0x01`) all'avvio e ogni 20s (`HeartbeatPing` `0x03`). Il server assegna un **ID univoco persistente a 9 cifre** (`100 000 000` - `999 999 999`).
2. Il Telefono inserisce l'ID a 9 cifre del PC (e la password SHA-256 se impostata) e invia `ConnectReq` (`0x05`).
3. Il server invia simultaneamente `PunchInit` (`0x06`) a PC Host (`role=1`) e Telefono (`role=2`) con stesso `conv_id` e indirizzi sia **LAN** che **Pubblici**.
4. Entrambi aprono la sessione **KCP** (`conv = conv_id`, modalità turbo `nodelay=1, interval=5ms, resend=2, nc=1, **mtu=1200**`) sullo stesso socket UDP e inviano sonde verso `peer_lan` (se stessa sottorete) e `peer_public` (UDP Hole Punching).
   La MTU è 1200 (non 1350) perché Tailscale/WireGuard ha MTU 1280: un datagramma da 1350 byte diventa 1378 con UDP+IP (1386 passando dal relay) e il tunnel lo frammenta o lo scarta, con perdite a raffica. 1200+8+20 = 1228 sta comodamente sotto 1280. L'host usa fast-resend a 2 ACK e RTO minimo 100 ms; FEC e fast-resend coprono le perdite senza aspettare l'RTO.
5. Se il NAT simmetrico blocca il P2P diretto entro 2.5s, il client invia `RelayOpenReq` (`0x08`) e incapsula i datagrammi KCP in `RelayKcpData` (`0x10`).

## 4. Messaggi Applicativi dentro il Canale KCP
Ogni messaggio applicativo ricostruito da `ikcp_recv` inizia con `msg_type[1]`:
- **`0x20` VideoFrame** (`Host -> Controller`): `codec[1]` (`1=VP9, 2=AV1, 3=H.264, 4=H.265`), `flags[1]` (`bit0=keyframe`), `width[2]`, `height[2]`, `frame_seq[4]`, `pts_us[8]`, `payload[...]`.
  Il payload è un frame IVF (VP9/AV1) oppure un access unit Annex-B (H.264/H.265):
  in quest'ultimo caso i parametri di configurazione (SPS/PPS, o VPS+SPS+PPS per
  HEVC) sono anteposti a ogni keyframe, così il telefono può riconfigurare il
  decoder anche a metà sessione.
- **`0x21` InputEvent** (`Controller -> Host`): `kind[1]` (`1=MouseMoveNorm, 2=MouseDown, 3=MouseUp, 4=MouseWheel, 5=KeyDown, 6=KeyUp, 7=TextUtf8`), `x_u16[2]` (`0..65535`), `y_u16[2]` (`0..65535`), `code_i32[4]`, `modifiers[1]`.
- **`0x22` StreamControl** (`Controller <-> Host`): `action[1]` (`1=RequestKeyframePLI, 2=SetCodecVP9, 3=SetCodecAV1, 4=SetTargetBitrateKbps, 5=SetTargetFps, 6=SetCodecH264, 7=SetCodecH265, 8=SetFecGroup`), `value[4]`. `SetCodecH264` con `value=1` significa "Auto": il controller decodifica in hardware anche H.265 e l'host può usarlo se ha l'encoder hardware (gli host precedenti ignorano il valore e usano H.264). `SetFecGroup` dichiara che il controller sa ricostruire i segmenti persi con la parità FEC; `value` è la dimensione massima del gruppo (0 = non supportato). `9=DecoderBusy`: il decoder del telefono non tiene il passo, `value` = tetto FPS (10-60) chiesto al PC. `10=SetMaxResolution`: altezza massima (1080, 720, 480 o 360); il cambio riavvia il video, non la sessione. `11=SetAudioEnabled`: 0 sospende l'invio audio, 1 lo riprende. Il profilo da 360p può così riservare la banda al video e ai comandi.
- **Segmento di parità FEC** (dentro il canale KCP, `cmd=85`): `sn[4]` = primo SN coperto, `frg[1]` = quanti segmenti copre (2-32), `una[4]` = `frg` del primo segmento coperto, payload = XOR dei segmenti pieni del gruppo. Non ha ACK: è ridondanza, non un segmento ARQ. Il ricevente ricostruisce il segmento mancante e lo inserisce nel normale riassemblaggio, senza attendere la ritrasmissione. L'emittente genera la parità appena i segmenti di un gruppo sono nella finestra, non a fine frame: un keyframe 1080p da 200+ frammenti resta recuperabile subito.
- **`0x23` ClipboardSync** (`Controller <-> Host`): `utf8_len[2]`, `utf8_bytes[...]`.
- **`0x24` ClockSync** (`Host -> Controller`): `epoch_ms[8]` (millisecondi Unix dell'host). Inviato ogni secondo: il telefono ne ricava lo scostamento fra i due orologi (compensando metà dell'RTT KCP) e può quindi mostrare una latenza end-to-end reale. Senza questo messaggio la latenza calcolata da `pts_us` sarebbe sbagliata di tutto il disallineamento fra i due orologi.
## 5. Protocollo RV v2 (0x02) e compatibilità

- Versione sul byte `[2]`: `0x01` legacy (senza `session_id`/`attempt_id`) e `0x02` corrente. Il server risponde a un `ConnectReq` v1 con `ConnectErr` `UpdateRequired` (5) e non crea sessioni. I client v2 leggono i campi v1 con `session_id` e `attempt_id` a 0.
- Ordine dei byte: i campi RV sono big-endian (`[4]` per gli ID, `[8]` per `instance_id` di `RegisterAck` v2, `[2]` per le porte). I segmenti KCP restano little-endian con intestazione di 24 byte.
- `sessionId`: distingue la sessione sulla coppia e i pacchetti tardivi; compare in `PunchInit` v2 (`role` a `[28]`, `attempt_id` a `[29..33]`), `RelayOpenReq`, `RelayOpenAck`, `RelayKcpData`, `DisconnectNotify` e `ConnectErr`.
- `ConnectErr` (`0x07`) v2: `target_id[4]`, `err_code[1]` (`1=Offline, 2=BadPass, 3=Unauth, 4=Self, 5=UpdateRequired, 6=Busy`), `attempt_id[4]`. `Busy` (6) indica che il server ha preservato la sessione gia' attiva: il richiedente riprova; dopo una chiusura confermata o la scadenza del peer non c'e' attesa. Una richiesta duplicata con lo stesso `attempt_id` e' idempotente e riceve la stessa sessione.
- `RegisterReq`: stesso socket e stesse credenziali = rinnovo di presenza, nessuna revoca. Cambio di indirizzo o di `pass_hash` = revoca delle sessioni del dispositivo e `DisconnectNotify` a entrambi i lati ancora online, anche se in P2P.
- `DisconnectNotify` (`0x11`) v2: `source_id[4]`, `target_id[4]`, `session_id[4]` (12 byte di payload).
- `AudioFrame` (`0x25`) applicativo: `msg_type[1]`, `codec[1]` (`1=AAC ADTS`), `pts_us[8]` big-endian, payload ADTS.
- `RelayKcpData` (`0x10`) v2: `source_id[4]`, `target_id[4]`, `session_id[4]`, poi il datagramma KCP. Sovraccarico totale prima del payload KCP: 16 byte (header RV 4 + ID 12) contro 12 byte di v1.
- MTU 1200: datagramma KCP 1200 + UDP 8 + IPv4 20 senza opzioni = 1228 byte in diretto; via relay v2 con sovraccarico 16 byte = 1244 byte prima di eventuali protezioni aggiuntive, sotto la MTU 1280 dei tunnel mesh.
- Vettori binari comuni: Rust `rendezvous_server/src/protocol.rs` (`test_v2_binary_vectors_shared_with_clients`) e Dart `pc_host_app/test/lifecycle_test.dart` (`R1 vettori binari v2 condivisi con il server`). `ConnectErr` Busy, target `0x11223344`, attempt 7 = `52 56 02 07 11 22 33 44 06 00 00 00 07`; `DisconnectNotify` source `0x11223344`, target `0x55667788`, session 5 = `52 56 02 11 11 22 33 44 55 66 77 88 00 00 00 05`.

## 6. Collegamento cifrato e strumenti (dalla 2.3.0)

Il server rendez-vous non cambia: inoltra i datagrammi KCP senza guardarli. Un'app che non conosce i tipi `0x26`-`0x2A` li ignora, quindi una sessione con una versione precedente funziona come prima, in chiaro e senza strumenti (a meno che l'host non chieda "Solo connessioni cifrate").

- **`0x26` Hello** (`Controller -> Host`, poi risposta): `version[1]`, `flags[1]` (`bit0` = ho una password), `public_key[32]` (X25519, nuova a ogni sessione), `nonce[16]`. Le chiavi nascono con HKDF-SHA256 dal segreto X25519 e, se l'host ha una password, anche dalla password; il sale è l'hash di `convId`, `sessionId`, chiavi e nonce dei due lati. Con la password sbagliata o con qualcuno in mezzo il primo messaggio non si apre e la sessione si chiude. Senza password i due lati mostrano lo stesso codice di 6 cifre da confrontare a voce.
- **`0x27` Sealed**: contiene un qualsiasi altro messaggio applicativo, cifrato con ChaCha20-Poly1305. Quattro chiavi diverse: due direzioni per due canali. Il nonce è un contatore implicito: KCP consegna in ordine e senza buchi. Dopo il primo messaggio cifrato quelli in chiaro vengono scartati.
- **`0x28` Json** (solo dentro `0x27`): oggetto UTF-8 con il tipo in `k`. Canale principale: `info` (nome, sistema, versione, schermi, MAC, permessi), `wait` (in attesa di conferma), `chat`, `cmd`/`cmd.r`. Canale dei file: `fs.*`, `xf.*`, `term.*`, `tun.*`.
- **`0x29` FileChunk**: `transfer_id[4]`, `offset[8]`, dati (fino a 32 KB).
- **`0x2A` TunnelData**: byte di una connessione TCP inoltrata, preceduti dal suo identificativo.

**Secondo canale.** File, riga di comando e porte viaggiano in una conversazione KCP separata, `convId XOR 0x80000000`, sullo stesso percorso (diretto o relay): un file perso o in ritardo non ferma mai il video. La sua velocità sale finché il ritardo minimo recente resta vicino a quello di base e scende appena la rete comincia a fare coda.

**File.** Chi riceve scrive in un `.irpart` accanto alla destinazione e lo rinomina alla fine; se la connessione cade, l'invio successivo riparte da lì. I nomi vengono ripuliti: niente `..`, percorsi assoluti o nomi riservati di Windows. Le eliminazioni vanno nel Cestino.

**Permessi.** Li decide solo il dispositivo controllato e li verifica lui a ogni richiesta. File e comandi sono attivi, riga di comando, porte e schermo privato spenti. Se l'host non ha una password, la prima richiesta di file o comandi chiede conferma sul suo schermo.

## 7. Novità della 2.4.0

- **Presenza.** Il client chiede lo stato dei dispositivi della sua rubrica ogni 12 s con `0x14`; il server risponde solo a un dispositivo registrato con quel token e da quell'indirizzo. Un server precedente ignora la richiesta: tutto il resto funziona e le app non mostrano i pallini di stato.
- **Capacità.** `info` può contenere `caps` (elenco: `sys` stato e programmi, `draw` lavagna, `sleep` sospensione) e `auto` (l'app riparte da sola dopo un riavvio). Chi non le dichiara non le ha e l'altro lato nasconde i comandi relativi.
- **Verifica in due passaggi.** Dopo la password l'host manda `otp` (`on` = serve il codice, `bad` = codice sbagliato); il controller risponde con `otp.c` (`c` = 6 cifre, TOTP RFC 6238, SHA-1, 30 s). Un codice vale una volta sola. Finché il codice o la conferma locale mancano, video, comandi, file e riga di comando restano chiusi. Dopo troppi codici sbagliati la verifica si ferma per 5 minuti.
- **Lavagna.** `draw`, sul canale principale: `s` = numero del tratto, `c` = colore RGB, `w` = spessore (1-40), `p` = `x0, y0, x1, y1...` da 0 a 65535 rispetto allo schermo; i punti successivi con lo stesso `s` continuano il tratto. `clear: true` cancella tutto. Funziona anche in "Solo guardare".
- **Stato del PC e programmi.** `sys` (`id`, `q`) e risposta `sys.r` (`id`, `d` oppure `err`), sul canale dei file.
- **Conferma per file e strumenti.** Senza password verificata l'host chiede a chi è davanti allo schermo; intanto manda `ask` (`on: true`, poi `on: false`) e il controller mostra che si aspetta una conferma. Dopo un no la stessa domanda non torna per 10 s.
- **Riconnessione.** Il controller si ricollega da solo solo se la sessione è caduta per timeout o per un riavvio chiesto da lui; mai dopo una chiusura voluta, una password sbagliata o un rifiuto.
