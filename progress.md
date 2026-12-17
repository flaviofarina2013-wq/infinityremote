# Progresso piano InfinityRemote

Piano: `Piano-InfinityRemote.md` (analisi 17-12-2026 su commit `bf83bae`).
Base di lavoro: `ad1d040` (main).
Regola di questo file: si annota solo cio che e stato eseguito o letto; le voci non eseguite restano marcate come tali.

## Stato fasi

| Fase | Stato | Note |
|---|---|---|
| 1. Ambiente ripetibile | fatto | vedi sotto |
| 2. Revoca relay | fatto nei test | vedi sotto; manca prova reale end-to-end |
| 3. Installazione, firma, versionamento | in corso | 3.1 fatto; 3.2 da fare |
| 4. Consenso e canale protetto | solo progetto | richiede accordo design e revisione indipendente |
| 5. Video, codec, diagnosi | da fare | |
| 6. Trasporto, audio, comandi | da fare | |
| 7. Duplicazioni e specifica | da fare | |
| 8. Collaudo finale | parziale | |
| `progress.md` | fatto | questo file |

## Vincoli noti

- Nessuno strumento per lanciare sotto-agenti disponibile in questa sessione: lavoro sequenziale. La divisione in domini indipendenti del piano resta valida come ordine.
- iOS non compilabile qui: serve macOS + Xcode + dispositivo reale.
- Firma Android di distribuzione: chiave esterna non disponibile.
- VM pulite, dispositivi fisici e reti reali non disponibili: le prove che li richiedono restano non verificate.
- Baseline: piano dichiara server 3/4 (`test_full_rendezvous_punch_relay_and_disconnect`), `cargo fmt --check` fallito, `flutter pub get --enforce-lockfile` fallito su Flutter 3.50.2.

## Fase 1 - Ambiente ripetibile

### Baseline misurata qui (17-12-2026)
- Flutter 3.44.7 stable, Dart 3.12.2, engine `69c8c61792`, framework `84fc5cbb22`.
- rustc/cargo 1.99.0 (installati con rustup; prima era presente un'altra toolchain non fissata).
- JDK 21.0.11 e 21.0.12.1 disponibili; Android SDK 36.0.0; build-tools 36.0.0.
- Visual Studio Build Tools 2022 17.14.41; Windows 10 SDK 10.0.26100.0.
- `ISCC.exe` presente in `C:/Users/utente/AppData/Local/Programs/Inno Setup 6/`.
- `flutter pub get --enforce-lockfile` riuscito in entrambe le app.
- `flutter analyze --no-pub`: 0 problemi in entrambe le app.
- `flutter test --no-pub`: 11/11 passati in entrambe le app.

### Modifiche applicate
- `rendezvous_server/rust-toolchain.toml`: channel 1.99.0, profile minimal, components rustfmt e clippy. `rustup show active-toolchain` conferma l'override nel progetto.
- `cargo fmt` eseguito su `rendezvous_server` (modifica di sola formattazione in `src/main.rs`, `src/protocol.rs`, `src/registry.rs`, `src/upnp.rs`). `cargo fmt --check` esce 0.
- `.github/workflows/ci.yml`: trigger `pull_request`, `push` su main, `workflow_dispatch`. Job `rust` su windows-latest (toolchain da `rust-toolchain.toml`), `cargo fmt --check`, `cargo clippy --locked --all-targets -- -D warnings`, `cargo test --locked`; job `flutter` matrice `pc_host_app`/`mobile_controller_app` con Flutter 3.44.7, `pub get --enforce-lockfile`, `analyze --no-pub`, `test --no-pub -r expanded`. Log caricati come artifact se il job fallisce. Il job `rust` resta rosso per il test relay fino alla Fase 2, come chiede il piano. CI non ancora eseguita su GitHub.
- `README.md`: aggiunta sezione "Build da sorgente" con versioni fisse e comandi `--locked`/`--enforce-lockfile`/`--no-pub`, nota sulla CI; aggiunta sezione "Test".

### Risultati dopo le modifiche
- `cargo fmt --check`: exit 0.
- `cargo clippy --locked --all-targets -- -D warnings`: exit 0 con toolchain 1.99.0.
- `cargo test --locked`: 3/4 passati; FALLISCE `tests::test_full_rendezvous_punch_relay_and_disconnect` a `rendezvous_server/src/main.rs:931` (`left: 0, right: 1` su `stats.dropped_packets` dopo `RelayKcpData` a sessione chiusa). Fallimento atteso e visibile, da correggere in Fase 2.
- Punto 5 del piano (secondo clone pulito, `git diff --exit-code`): non ancora eseguito.

## Fase 2 - Revoca relay

### Analisi (causa radice)
- `PeerRegistry::authorize_relay` (registry.rs ~236-283) ricrea il permesso con semantica "tollerante" quando manca. Viene chiamato sia da `RelayOpenReq` (~336) sia da `RelayKcpData` (~382) in main.rs. Dopo `disconnect_pair` il permesso viene quindi ricreato e il relay riaperto invece di scartare il pacchetto. Questa e la causa del test rosso a `main.rs:931`.
- Altri difetti letti nel codice:
  - `disconnect_pair` rimuove il permesso in entrambe le direzioni ma restituisce solo `target_sock`; non verifica chi richiede e non e idempotente per il chiamante.
  - `register_or_refresh` conserva `authorized_peers` alla ri-registrazione.
  - `evict_expired` rimuove il peer scaduto ma non i permessi degli altri peer che lo citano.
  - Il mittente viene verificato solo con `public_addr`.
  - Non esiste identita di sessione ne versione: `DisconnectNotify` v1 porta solo i due ID (8 byte).
  - `RelayOpenReq` rifiutato: log `[RELAY_REJECT]` e incremento `dropped_packets`, nessun `RelayOpenAck` d'errore.
  - `RelayKcpData` rifiutato: incremento `dropped_packets`.
  - `DisconnectNotify`: se `disconnect_pair` restituisce un socket, log `[DISCONNECT]` e inoltro al target; altrimenti niente.

### Richieste del piano (testo letto)
1. Conservare l'asserzione esistente; aggiungere verifica sul destinatario con timeout limitato e controllare che i contatori relay (pacchetti e byte) restino invariati dopo la chiusura.
2. Separare creazione del permesso (solo dopo connessione accettata, `initiate_connection`) da verifica (associazione valida in entrambe le direzioni, peer attivi, mittente coerente); scartare e contabilizzare una sola volta.
3. Chiusura centralizzata idempotente: verificare chi la richiede, revocare entrambi i lati, pulire su timeout e nuova registrazione, non rinnovare la durata della sessione con dati scartati.
4. Identita di sessione distinta dalla coppia, versionata in Rust e nei due `lib/protocol/rv_protocol.dart`; vincolare apertura, dati e chiusura alla sessione corrente; `conv_id` solo smistamento KCP; estendere e versionare `DisconnectNotify`.
5. Aggiornare insieme host PC, controller PC, controller mobile, host Android; ignorare eventi tardivi della sessione precedente; messaggio di aggiornamento esplicito per peer non aggiornati nei profili che richiedono la nuova versione.
6. Test deterministici del registro, separati da UDP loopback: chiusura duplicata, scadenza, due connessioni successive degli stessi peer, vecchia chiusura dopo riconnessione, passaggio P2P -> relay.

### Accettazione
Tutti i test Rust verdi. Dopo la revoca nessun dato della vecchia sessione raggiunge il destinatario. La nuova sessione funziona anche con notifiche fuori ordine.

### Lavoro svolto
- `rendezvous_server/src/protocol.rs`: versione 0x02 (`PROTOCOL_VERSION 0x02`, `LEGACY_PROTOCOL_VERSION 0x01`), `parse_packet_versioned`, `parse_packet` solo per test, `encode_packet` v2, `encode_packet_version`, `ConnectErrCode::UpdateRequired = 5`. Identita di sessione (`session_id` 4 byte) nei payload: `PunchInit` 25 byte (con `role` Host/Client), `RelayOpenReq` 16 byte, `RelayOpenAck` 13 byte, `RelayKcpData` 12 byte + dati, `DisconnectNotify` 12 byte. I layout v1 si leggono in legacy con `session_id = 0`.
- `rendezvous_server/src/registry.rs`: separata la creazione del permesso (`initiate_connection`, solo a connessione accettata) dalla verifica (`verify_relay_open`, `verify_relay_data`, `verify_relay`) che controlla associazione valida in entrambe le direzioni, peer attivi, mittente coerente e sessione corrente; `conv_id` non usato per autorizzare. Tombstone delle sessioni chiuse: `AlreadyClosed` se mai esistita o `session_id` 0, `Rejected` se chiusa o dati incoerenti, `Authorized` aggiorna solo `last_seen`. `close_session` centralizzata e idempotente: controlla richiedente e addr, revoca entrambi i lati, restituisce `Closed { target_sock }` con `None` se il peer e scaduto. `register_or_refresh` ed `evict_expired` revocano le sessioni. I dati rifiutati non rinnovano `last_seen`.
- `rendezvous_server/src/main.rs`: `ConnectReq` in v1 riceve `ConnectErr { UpdateRequired }`, log `[UPDATE_REQUIRED]`, `dropped_packets += 1`. `RelayOpenReq` autorizzato: `RelayOpenAck` 0 al richiedente (versione di ingresso) e al target (versione 0x02); rifiutato: ack 1 al richiedente, niente inoltro; `AlreadyClosed`: nessun invio. `RelayKcpData` autorizzato: inoltro e contatori aggiornati; rifiutato o chiuso: nessun inoltro. `DisconnectNotify`: inoltro v2 solo se `Closed { Some }`, nessun invio se `Closed { None }` o `AlreadyClosed`, drop se `Rejected`.
- `rendezvous_server/src/main.rs` test `test_full_rendezvous_punch_relay_and_disconnect`: asserzione esistente conservata (`dropped_packets + 1`); aggiunta verifica sul destinatario con timeout limitato (150 ms) piu controllo che `tx_packets`, `relayed_kcp_packets` e `relayed_kcp_bytes` restino invariati; disconnessione duplicata senza inoltro e senza drop; nuova connessione con `session_id` diverso; dati e `RelayOpenReq` della vecchia sessione scartati e contati (ack 1, nessun invio al target); nuovo `RelayKcpData` inoltrato con il nuovo `session_id`. Nuovo test `test_legacy_connect_requires_update`.
- Test registro in `registry.rs` (12, senza rete): chiusura duplicata/idempotente, peer scaduto senza target, richiedente o addr errati rifiutati, `session_id` 0, tombstone, seconda connessione che revoca la prima, riconnessione dopo chiusura con coppia invertita, `conv_id`/coppia/mittente errati, mittente o target non attivo, dati rifiutati che non rinnovano `last_seen`, nuova registrazione e scadenza che revocano le sessioni.
- `pc_host_app/lib/protocol/rv_protocol.dart` e `mobile_controller_app/lib/protocol/rv_protocol.dart`: `version = 0x02`, `legacyVersion = 0x01`, `errUpdateRequired = 5`, `roleHost`/`roleClient`, `sessionId` in `encodeRelayOpenReq`, `encodeRelayKcpData`, `encodeDisconnectNotify` e nella decodifica di `RelayOpenAck`, `RelayKcpData`, `DisconnectNotify`, `PunchInit`.
- `pc_host_app/lib/services/host_session_controller.dart`, `pc_host_app/lib/services/pc_controller_service.dart`, `mobile_controller_app/lib/services/controller_session_service.dart`, `mobile_controller_app/lib/services/phone_host_service.dart`: chiusura idempotente con guardia `hadSession`, `DisconnectNotify` inviato solo con sessione valida e con `sessionId`, eventi tardivi ignorati, `PunchInit` con `sessionId == 0` registrato come peer non aggiornato senza aprire sessione, deduplicazione che include `sessionId`, sessione diversa che chiude la precedente senza notifica remota (`notifyRemote: false`).
- `mobile_controller_app/test/widget_test.dart`: aspettative della versione aggiornate da 0x01 fisso a `RvProtocol.version` (0x02).

### Risultati
- `cargo test --locked`: 21/21 passati (protocol 4, registry 12, main 5).
- `cargo fmt --check` e `cargo clippy --locked --all-targets -- -D warnings`: puliti.
- `pc_host_app`: `flutter analyze --no-pub` 0 problemi; `flutter test --no-pub` 11/11 passati.
- `mobile_controller_app`: primo `flutter test --no-pub` 2 test falliti per header 0x01 fisso nel test; dopo l'aggiornamento a `RvProtocol.version`: `flutter analyze --no-pub` 0 problemi, `flutter test --no-pub` 11/11 passati.

### Non verificato
- Prova reale end-to-end con revoca e nuova sessione su rete o su dispositivi fisici.
- Compatibilita con client vecchi reali (testata solo con pacchetti v1 costruiti nei test).
- Notifiche fuori ordine provate solo nel registro e nei test loopback, non su rete reale.
- CI GitHub non eseguita.

## Fase 3.1 - Windows e router

### Configurazione letta
- `installer/infinityremote.iss` aggiungeva tre regole con `profile=any` e ignorava l'esito di `Exec`.
- `rendezvous_server/src/main.rs`: mappatura automatica attiva per impostazione iniziale (`RENDEZVOUS_NO_UPNP` assente), lease predefinito 0 (permanente), STUN sempre eseguito.
- `pc_host_app` e controller usano solo socket UDP: le regole per programma e protocollo UDP bastano.

### Modifiche applicate
- `rendezvous_server/src/main.rs`: modalita LAN predefinita (`auto_port_forward = false`), `--upnp` attiva, `--no-upnp` e `RENDEZVOUS_NO_UPNP` disattivano (la variabile vince su `--upnp`); `--upnp-lease` richiede una durata finita, predefinita 3600 s, minima 60 s, 0 rifiutato con errore; argomenti analizzati in `from_args_with` con errore leggibile e uscita 2; STUN/diagnosi solo se la mappatura e richiesta; modulo `wan_cleanup` (solo Windows) che rimuove il mapping UPnP su Ctrl+C/chiusura console e stampa l'esito; banner con stato del mapping e come disattivarlo. Test aggiunti: `test_config_default_is_lan_mode`, `test_config_upnp_flag_and_lease_limits`, `test_config_env_blocks_upnp`.
- `rendezvous_server/src/upnp.rs`: `close_udp_port` restituisce esito booleano; log del keeper aggiornati.
- `installer/infinityremote.iss`: `ExecNetsh` controlla avvio di `netsh.exe` e codice restituito, accumula gli errori con l'operazione fallita e li registra nel log del setup; `FirewallRuleExists` controlla con `show rule`; `AddFirewallRule` rimuove la vecchia regola con lo stesso nome, aggiunge e verifica; rimossa la regola generica legacy `InfinityRemote (UDP 21116)` anche in aggiornamento; regole per programma e solo UDP (`pc_host_app.exe`, `server\rendezvous_server.exe`), profili `domain,private` di default e `domain,private,public` solo con il task facoltativo `externalnet` (rete pubblica/VPN); a fine installazione `MsgBox` recuperabile se ci sono errori e il setup non e silenzioso; `[UninstallRun]` cancella le tre regole.
- `README.md`: sezione "Uso del PC da fuori casa" riscritta (modalita LAN predefinita, `--upnp`, lease finito 3600/min 60, rimozione all'uscita UPnP su Windows, esempio di banner, tabella opzioni con `--upnp`, `--no-upnp`, `--upnp-lease`, `--external-port`, `--gateway`; nuova sottosezione "Firewall di Windows" con task pubblico separato e gestione errori).

### Risultati
- `cargo fmt`: applicato.
- `cargo test --locked`: 24/24 passati.
- `cargo clippy --locked --all-targets -- -D warnings`: pulito.
- `ISCC.exe` su `installer/infinityremote.iss` con output in cartella temporanea: compilazione riuscita (Setup 1.9.3). Il pacchetto in `dist/` non e stato sovrascritto.

### Non verificato
- Installazione, aggiornamento, rifiuto delle modifiche, riavvio e disinstallazione su VM pulita.
- Esecuzione reale di `netsh` con admin, reti Windows classificate come pubbliche, VPN.
- Apertura reale via UPnP/NAT-PMP su router, rinnovo del lease e rimozione del mapping alla chiusura.
