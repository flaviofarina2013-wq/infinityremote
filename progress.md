# Progresso piano InfinityRemote

Piano: `Piano-InfinityRemote.md` (analisi 17-12-2026 su commit `bf83bae`).
Base di lavoro: `ad1d040` (main).
Regola di questo file: si annota solo cio che e stato eseguito o letto; le voci non eseguite restano marcate come tali.

## Stato fasi

| Fase | Stato | Note |
|---|---|---|
| 1. Ambiente ripetibile | fatto | vedi sotto |
| 2. Revoca relay | fatto nei test | vedi sotto; manca prova reale end-to-end |
| 3. Installazione, firma, versionamento | in corso | 3.1 e 3.2 fatti; release ufficiale bloccata (chiave assente) |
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

## Fase 3.2 - Firma di release, manifest e workflow

### Modifiche applicate
- `mobile_controller_app/android/app/build.gradle.kts`: firma di release letta da variabili d'ambiente (`ANDROID_KEYSTORE_FILE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) oppure da `android/key.properties`; le variabili vincono sul file. I task `release`, `assemble` e `build` falliscono con `GradleException` se la firma manca o il keystore non esiste; la build debug senza chiave funziona.
- `mobile_controller_app/android/key.properties.example`: esempio dei campi (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`).
- `RELEASE_MANIFEST.json`: schema 1, tag `v1.9.3`, versione 1.9.3+13, 7 artifact in `dist/` con SHA-256 e dimensione, `android_signing.status: "blocked"`, `expected_certificate_sha256: null`, APK corrente in `dist/` dichiarato come debug (SHA-256 `68aed583...`, certificato debug `9c5e9950...`), `compatibility.supported_upgrade_paths`.
- `scripts/verify-release.py`: controlla manifest, file in `dist/`, hash, dimensione, versione e coerenza della firma; `--check-apk-signature <APK>` verifica che l'APK sia firmato con l'impronta ufficiale del manifest. Fallisce se l'APK corrente e debug/non pubblicabile o se l'impronta ufficiale e nulla.
- `.github/workflows/release.yml`: trigger `workflow_dispatch` e tag `v*`; job `apk` e `windows` su `windows-latest`; decodifica del secret `ANDROID_KEYSTORE_BASE64` in `$RUNNER_TEMP` e firma da secret; gate `--check-apk-signature` prima dell'upload dell'APK; ZIP portatile con `Compress-Archive`; Inno Setup con `ISCC.exe` (installato con Chocolatey se assente). Nessuna release GitHub automatica.
- `README.md`: nota su `INSTALL_FAILED_UPDATE_INCOMPATIBLE` e sui dati app; rimosso `--no-pub` dalla build APK con la nota su `GeneratedPluginRegistrant.java`; citato il workflow; nuova sezione "Firma Android e release" (firma da env o `key.properties`, manifest, `verify-release.py`, gate, stato bloccato, workflow, limiti).

### Causa radice e verifica build
- Causa radice del fallimento dei test `integration_test` in release: `flutter build apk --release --no-pub` non rigenera `GeneratedPluginRegistrant.java`, che restava senza i plugin correnti. Correzione: build release senza `--no-pub` (anche nel workflow). Verificato: dopo la build senza `--no-pub` il registrant e stato rigenerato e non contiene `integration_test`.
- Release senza chiave: exit 1, `GradleException` sui campi mancanti.
- Release con chiave temporanea da variabili d'ambiente: exit 0, certificato `CN=InfinityRemote Test Release, O=Test, C=IT`, SHA-256 `88e083bc4863116923da99ffc1b2cc7a3ce22ba0039e45bab3bfed2ec3b6664d`, versione 1.9.3 (13).
- Release con `android/key.properties` (stessa chiave temporanea, variabili d'ambiente non impostate): exit 0, stesso certificato. `key.properties` rimosso dopo il test.
- Debug senza chiave: exit 0, certificato `C=US, O=Android, CN=Android Debug`, SHA-256 `9c5e9950bd7e6bb2cfc96d6809f790d073945efe2ca16be2b1d4c38690f9bcfa`.

### Verifica su emulatore (`p2ptest`, Android)
- APK di prova firmato con chiave temporanea: 1.9.2+12 e 1.9.3+13; APK debug 1.9.3+13.
- Installazione 1.9.2+12 con chiave temporanea: token generato in `/data/data/com.controlloremoto.mobile_controller_app/files/controller_token.hex`.
- Aggiornamento con APK debug (chiave diversa): rifiutato con `INSTALL_FAILED_UPDATE_INCOMPATIBLE`, exit 1.
- Disinstallazione e reinstallazione: il token e cambiato (i dati app vengono cancellati).
- Aggiornamento 1.9.2+12 -> 1.9.3+13 con la stessa chiave: `Success`, token conservato, app avviata (pid presente), `versionName=1.9.3`, `versionCode=13`.
- Emulatore fermato dopo i test.

### Verifica di `verify-release.py`
- Test negativo sul manifest reale: exit 1 (bloccato / APK debug) come previsto.
- Test positivo con manifest temporaneo e impronta del certificato di test: 70 controlli, 0 falliti, esito VERIFICA SUPERATA, exit 0.
- `--check-apk-signature`: 4 casi con exit attesi (1, 0, 1, 1).

### Non verificato
- Workflow `.github/workflows/release.yml` non eseguito su GitHub (serve la chiave ufficiale e i secret).
- Chiave ufficiale di distribuzione assente: `expected_certificate_sha256` resta `null`, firma ufficiale e release restano bloccate; hash ufficiali da aggiornare dopo la prima build firmata con la chiave ufficiale.
- Disponibilita di Inno Setup su `windows-latest` non confermata.
- Prova su dispositivo Android fisico non eseguita.

## Pubblicazione beta su GitHub

### Modifiche applicate
- `README.md`: nota beta con APK debug e link a ZIP/Setup/APK; nuova sezione "Provare PC-PC, telefono host e PC-telefono (beta)" con IP LAN del server al posto di `127.0.0.1`, porta UDP 21116, passi PC-PC, seconda istanza `--control`, telefono host e telefono controller.

### Risultati
- `py -3 scripts/verify-release.py`: 66 controlli, 1 fallito (gate firma APK debug come previsto). Tutti gli altri controlli su manifest, hash, dimensioni, ZIP, Setup, APK e vc_redist passati.
- Release GitHub `v1.9.3` (ID 486523155): rinominata `InfinityRemote v1.9.3 (beta)` e impostata come pre-release; asset presenti: ZIP 50024006 byte, Setup 38113034 byte, APK 50754526 byte.

### Non verificato
- Installazione dell'APK beta su telefono fisico e prova reale PC-PC / PC-telefono dopo la pubblicazione.
- La release beta usa gli stessi binari 1.9.3 gia verificati, costruiti prima dei commit protocollo v0x02; il sorgente su `main` e piu recente dei binari.

## Ricostruzione beta da `main` (2026-12-17)

### Modifiche applicate
- `RELEASE_MANIFEST.json`: aggiornati dimensione e SHA-256 di ZIP portatile, Setup e APK 1.9.3; metadati e stato firma (`blocked`, APK debug non pubblicabile) invariati.
- `progress.md`: aggiunta questa sezione.

### Risultati
- Sorgente: `main` = `f6d14163950e6a19ae9f433382fff351e39962ae`.
- Server Rust: `cargo build --release --locked` riuscito; `rendezvous_server.exe` 448000 byte, copiato nella root.
- App PC: `flutter build windows --release --no-pub` riuscito.
- APK debug: `flutter pub get --enforce-lockfile` e `flutter build apk --debug` riusciti, 150532401 byte; package `com.controlloremoto.mobile_controller_app`, versionCode 13, versionName 1.9.3, minSdk 24, targetSdk 36, ABI `arm64-v8a`/`armeabi-v7a`/`x86_64`, certificato debug SHA-256 `9c5e9950bd7e6bb2cfc96d6809f790d073945efe2ca16be2b1d4c38690f9bcfa`.
- ZIP portatile `InfinityRemote-PC-Portable-1.9.3.zip`: 50025788 byte, 25 entry, SHA-256 `f658ba307b8c17c3a68e6b916fe641ce6053c60820ed70a40d68aed4f4192713`.
- Setup `InfinityRemote-PC-Setup-1.9.3.exe` (Inno Setup 6.7.1): 38121691 byte, SHA-256 `3f6383f3849a9253c947c4907e6786d50bfb9731e2ab3420881cb9fca503fa67`; ProductName `InfinityRemote PC`, ProductVersion `1.9.3`.
- APK `InfinityRemote-Telefono-1.9.3.apk`: 150532401 byte, SHA-256 `7a156911d7dd330a5dd229c5ee61b6d4d2651d36e419748b7789081a7af4f173`.
- `py -3 scripts/verify-release.py`: 66 controlli, 65 passati, 1 fallito (gate firma APK debug, come previsto).
- Release GitHub `v1.9.3` (ID 486523155, `InfinityRemote v1.9.3 (beta)`, pre-release): rimossi i tre asset precedenti (DELETE 204) e caricati i nuovi (POST 201).
- Verifica API GitHub: tag `v1.9.3`, prerelease true, draft false; dimensioni e digest SHA-256 dei tre asset corrispondono ai file locali.

### Non verificato
- Installazione del Setup e uso del pacchetto portatile su un altro PC.
- Installazione dell'APK su telefono fisico e prova reale PC-PC / PC-telefono con i nuovi binari.
- Firma ufficiale dell'APK: chiave assente, APK resta debug.
