# Novità di InfinityRemote

Le versioni 2.1.1, 2.2.0 e 2.3.0 sono state versioni di lavoro e non sono mai
state pubblicate: chi passa dalla 1.9.3 alla 2.4.0 riceve tutto quello che
segue in un colpo solo. **Vanno aggiornati sia il PC sia il telefono.**

## 2.4.0 — 26 dicembre 2026

### Aziende e assistenza
- Scheda per ogni azienda: colore, referente, telefono, email, note, tariffa
  oraria, sedi e reparti.
- Dispositivi accesi, sessioni e tempo del mese sempre in vista; pallino
  acceso, spento o in sessione accanto a ogni dispositivo (serve il server 2.4.0).
- Nella home del telefono "Accesso rapido" ai dispositivi e ricerca per nome,
  sede, etichetta o ID.
- Registro delle sessioni: tempo per azienda, note e rapporto da esportare con
  gli importi.

### Durante la sessione
- Lavagna: si disegna sopra lo schermo remoto.
- Stato del PC (processore, memoria, dischi) e chiusura dei programmi.
- Tasti di Windows, scrittura del testo degli appunti e comandi salvati.
- Riconnessione automatica se cade la rete o se il PC si riavvia su richiesta.

### Sicurezza
- Codice in due passaggi (TOTP, compatibile con le app di autenticazione).
- Conferma sullo schermo a ogni connessione, dispositivi bloccati e password
  nuova dopo ogni sessione.
- File, comandi e strumenti restano chiusi finché manca la conferma o il codice.

### Correzioni
- Con la finestra del PC ridotta a icona Windows 11 rallentava il programma:
  video e file ne risentivano. Ora non succede più.
- File su Wi-Fi instabile: circa un invio su sei crollava a un quarto della
  velocità. Nelle prove simulate non succede più.
- PC senza password: chi controllava vedeva solo una rotella, ora legge che si
  aspetta una conferma sull'altro schermo.

## 2.3.0 — 25 dicembre 2026 (non pubblicata)

- **Sessioni cifrate.** Chiavi nuove a ogni sessione (X25519) e
  ChaCha20-Poly1305. Con una password la sessione è anche verificata; senza,
  i due schermi mostrano un codice di 6 cifre da confrontare.
- **File e cartelle** nei due sensi. Un trasferimento interrotto riprende da
  dove era rimasto e non ferma il video.
- **Rubrica** dei dispositivi divisi per azienda, sede o reparto, con preferiti,
  ricerca, password salvate e accensione a distanza (Wake-on-LAN).
- **In sessione:** chat, sola visione, scelta dello schermo, schermo privato,
  blocco, riavvio, spegnimento e riga di comando. Dal PC anche registrazione,
  schermate e porte di rete.
- Permessi per chi si collega e registro degli accessi. Riga di comando, porte
  di rete e schermo privato sono spenti finché non li attivi.
- Avvio con Windows e icona accanto all'orologio.
- Corretto AV1, che restava a 0 fps. Se un codec non parte si passa a H.264.
- I tasti volume del telefono regolano di nuovo il volume.

## 2.2.0 — 25 dicembre 2026 (non pubblicata)

- Collegamento più veloce: circa 35 ms in rete locale e circa 0,8 s passando dal
  server (prima almeno 1,5 s dal PC e 2,4 s dal telefono).
- 59 fps a 1920×1080 con circa 4 Mbps tra due programmi sullo stesso PC. Se la
  rete è lenta calano prima la qualità e poi gli fps, mai la risoluzione.
- Eliminati gli scatti all'avvio, i blocchi degli fps e il caso "collegato ma
  senza video" con rete di casa e VPN attive insieme.
- Interfaccia in 7 lingue: italiano, inglese, spagnolo, francese, tedesco,
  portoghese e rumeno.
- Nuova schermata iniziale sul telefono; prestazioni visibili anche nelle
  finestre strette del PC; avviso quando manca la password.
- APK da 150,5 a circa 34 MB.
- Corretti cambio di server, trascinamento, doppio tocco su Connetti, chiusura
  della sessione e motivo del rifiuto coperto da un altro messaggio.

## 2.1.1 — 19 dicembre 2026 (non pubblicata)

- Sessioni più solide: ogni collegamento ha un suo identificativo, i messaggi in
  ritardo vengono scartati e la chiusura arriva a tutti e due i lati.
- Il server non interrompe più una sessione attiva per una richiesta doppia.
- Cattura dello schermo anche con Desktop remoto attivo.
- I tasti e i clic non si perdono quando la rete è piena.
- Gamepad collegato al telefono.

## 1.9.3 — 17 dicembre 2026

- Telefono: chiusura delle vecchie sessioni e richiesta automatica di un'immagine
  completa quando l'app torna in primo piano.
- PC: cambio di fps senza problemi e passaggio al decoder software se quello
  della scheda video si blocca.
- Server: il collegamento continua se il router cambia porta.

## 1.9.2 — 15 dicembre 2026

- Codifica con la scheda video NVIDIA, Intel o AMD, scelta da sola, con riserva
  software.
- Decodifica sul PC con la scheda video.
- Più stabile con cambi di risoluzione e chiusura della sessione.
