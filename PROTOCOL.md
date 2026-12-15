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
| `0x07` | `ConnectErr` | Server -> Client | `target_id[4]`, `err_code[1]` (`1=Offline, 2=BadPass, 3=Unauth, 4=Self`) (5B) |
| `0x08` | `RelayOpenReq` | Client -> Server | `source_id[4]`, `target_id[4]`, `conv_id[4]` (12B) |
| `0x09` | `RelayOpenAck` | Server -> Entrambi | `peer_id[4]`, `conv_id[4]`, `status[1]` (9B) |
| `0x10` | `RelayKcpData` | Peer <-> Server | `source_id[4]`, `target_id[4]`, `kcp_frame[...]` |
| `0x11` | `DisconnectNotify` | Peer <-> Server | `source_id[4]`, `target_id[4]` (8B) |
| `0x12` | `DiscoverReq` | Client -> Server | *(vuoto)* — inviato in broadcast UDP per trovare il server sulla LAN |
| `0x13` | `DiscoverAck` | Server -> Client | `server_port[2]` (2B) |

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
- **`0x22` StreamControl** (`Controller <-> Host`): `action[1]` (`1=RequestKeyframePLI, 2=SetCodecVP9, 3=SetCodecAV1, 4=SetTargetBitrateKbps, 5=SetTargetFps, 6=SetCodecH264, 7=SetCodecH265, 8=SetFecGroup`), `value[4]`. `SetFecGroup` dichiara che il controller sa ricostruire i segmenti persi con la parità FEC; `value` è la dimensione massima del gruppo (0 = non supportato). `9=DecoderBusy`: il decoder del telefono non tiene il passo, `value` = tetto FPS (10-60) chiesto al PC. Il telefono scende di un gradino per volta (prima 30, poi 24/20/15/12/10) e risale dopo un periodo stabile; la risoluzione non cambia mai.
- **Segmento di parità FEC** (dentro il canale KCP, `cmd=85`): `sn[4]` = primo SN coperto, `frg[1]` = quanti segmenti copre (2-32), `una[4]` = `frg` del primo segmento coperto, payload = XOR dei segmenti pieni del gruppo. Non ha ACK: è ridondanza, non un segmento ARQ. Il ricevente ricostruisce il segmento mancante e lo inserisce nel normale riassemblaggio, senza attendere la ritrasmissione. L'emittente genera la parità appena i segmenti di un gruppo sono nella finestra, non a fine frame: un keyframe 1080p da 200+ frammenti resta recuperabile subito.
- **`0x23` ClipboardSync** (`Controller <-> Host`): `utf8_len[2]`, `utf8_bytes[...]`.
- **`0x24` ClockSync** (`Host -> Controller`): `epoch_ms[8]` (millisecondi Unix dell'host). Inviato ogni secondo: il telefono ne ricava lo scostamento fra i due orologi (compensando metà dell'RTT KCP) e può quindi mostrare una latenza end-to-end reale. Senza questo messaggio la latenza calcolata da `pts_us` sarebbe sbagliata di tutto il disallineamento fra i due orologi.
