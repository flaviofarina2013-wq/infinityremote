# Progresso piano InfinityRemote

Piano: `Piano-InfinityRemote.md` (analisi 17-12-2026 su commit `bf83bae`).
Base di lavoro: `ad1d040` (main).
Regola di questo file: si annota solo cio che e stato eseguito o letto; le voci non eseguite restano marcate come tali.

## Stato fasi

| Fase | Stato | Note |
|---|---|---|
| 1. Ambiente ripetibile | fatto | vedi sotto |
| 2. Revoca relay | in corso | vedi sotto |
| 3. Installazione, firma, versionamento | da fare | |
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
- (in corso)
