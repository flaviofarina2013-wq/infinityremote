// Tutti i testi del sito, nelle quattro lingue. [[testo]] diventa <code>.
export default {
  it: {
    meta: {
      title: 'InfinityRemote – Controllo remoto PC gratuito per Windows e Android',
      description: 'Controlla un PC Windows da telefono Android o da un altro PC. Video, audio, file, mouse e tastiera con collegamento cifrato, senza account. Download gratuito per Windows e Android.'
    },
    nav: {
      salta: 'Salta al contenuto',
      marchioAria: "InfinityRemote, torna all'inizio",
      principale: 'Principale',
      comeFunziona: 'Come funziona',
      funzioni: 'Funzioni',
      novita: 'Novità',
      limiti: 'Limiti',
      download: 'Download',
      domande: 'Domande',
      github: 'GitHub',
      lingua: 'Lingua',
      apri: 'Menu',
      chiudi: 'Chiudi',
      su: 'Torna su',
      musica: 'Musica'
    },
    hero: {
      occhielloBeta: 'Windows + Android',
      titolo: 'Controlla un PC Windows dal telefono o da un altro PC.',
      lead: 'InfinityRemote porta lo schermo del PC sul telefono o su un altro PC, con audio, mouse, tastiera e file. Il collegamento è cifrato. Il server che mette in contatto i dispositivi lo avvii tu, sul tuo PC, e non serve un account.',
      btnWin: 'Scarica per Windows',
      btnWinSub: 'Setup 2.4.0 · 38,8 MB · 64 bit',
      btnAnd: 'Scarica per Android',
      btnAndSub: 'APK 2.4.0 · 36,0 MB · Android 7.0+',
      nota: 'Hai già una versione precedente? Installa la 2.4.0 sopra, sia sul PC sia sul telefono.',
      linkVersioni: 'Tutte le versioni',
      linkCodice: 'Codice su GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRETTO · LAN',
      logCaption: "Estratto dal log di una prova reale tra due PC del 19 dicembre 2026, fatta con una versione di lavoro. Gli ID sono abbreviati, il resto è riportato com'è.",
      invito: 'Muovi il dito o il mouse sulla scena: il cursore sul PC ti segue.'
    },
    film: {
      titolo: 'Come funziona, in un minuto',
      intro: 'Uno spot che il tuo browser disegna fotogramma per fotogramma, a tempo di musica. Non c’è nessun video da scaricare.',
      connetti: 'CONNETTI AL PC',
      guarda: 'Guarda con l’audio',
      play: 'Riproduci',
      pausa: 'Metti in pausa',
      rivedi: 'Rivedi lo spot',
      audio: 'Audio dello spot',
      tempo: 'Posizione nello spot',
      pieno: 'Schermo intero',
      copione: 'Leggi il testo dello spot',
      capitoli: ['Il PC e tu', 'Tre passaggi', 'Il server', 'L’ID', 'Il telefono', 'Il collegamento', 'Tocchi e comandi', 'Strada chiusa', 'Che cosa passa', 'InfinityRemote'],
      spot: {
        li: 'Il tuo PC è lì.',
        qui: 'Tu sei qui.',
        tre: 'Tre passaggi.',
        p1: 'Avvia il server.',
        p1b: 'Gira sul tuo PC.',
        p2: 'Apri l’app sul PC.',
        p2b: 'Compare il suo ID.',
        p3: 'Scrivi l’ID sul telefono.',
        diretto: 'Collegamento diretto.',
        cifrato: 'Cifrato.',
        mano: 'Lo schermo del PC, in mano.',
        tocchi: 'Tocchi qui.',
        succede: 'Succede lì.',
        chiusa: 'Strada chiusa?',
        server: 'Passa dal server.',
        video: 'Video.',
        audio: 'Audio.',
        file: 'File.',
        chat: 'Chat.',
        lavagna: 'Lavagna.',
        gamepad: 'Gamepad.',
        sedi: 'Più sedi.',
        pcpc: 'Da PC a PC.',
        gratis: 'Gratis. Senza account.',
      },
    },
    come: {
      indice: 'Come funziona',
      titolo: 'Tre passaggi, sulla tua rete',
      intro: 'Il PC da controllare è un PC Windows. Il telefono e il PC devono essere sulla stessa rete Wi-Fi o cablata.',
      passi: [
        {
          titolo: 'Avvia il server',
          testo: "Dal menu Start apri Server Rendez-vous. È il programma che tiene l'elenco dei PC collegati e li mette in contatto.",
          dove: 'rendezvous_server.exe'
        },
        {
          titolo: "Apri l'app sul PC",
          testo: 'Apri InfinityRemote PC (Host). Il PC si registra e mostra un ID di 9 cifre. Se vuoi, imposta una password.',
          dove: 'ID a 9 cifre'
        },
        {
          titolo: "Inserisci l'ID sul telefono",
          testo: "Installa l'app Telefono, scrivi l'ID del PC e premi CONNETTI AL PC. Sullo schermo compare il desktop del PC.",
          dove: 'Android 7.0 o successivo'
        }
      ],
      dopo: 'Dopo il contatto, video, audio e comandi passano direttamente tra i due dispositivi. Se il collegamento diretto non riesce entro circa 0,8 secondi, il server fa da tramite.'
    },
    funzioni: {
      indice: 'Funzioni',
      titolo: 'Che cosa fa',
      intro: 'Queste sono le funzioni della versione 2.4.0.',
      voci: [
        {
          dt: 'Video',
          dd: '1920×1080 fino a 60 fps con H.264, H.265, VP9 e AV1. La codifica usa la scheda video (AMD, NVIDIA, Intel) e passa al software se non è disponibile. Se la rete è lenta calano qualità e fps, non la risoluzione.'
        },
        {
          dt: 'Audio',
          dd: "L'audio di sistema del PC arriva sul telefono in AAC, con circa 21 ms di latenza."
        },
        {
          dt: 'Mouse e tastiera',
          dd: 'Touch oppure trackpad, clic destro, scorrimento e tastiera. Zoom con due dita fino a 4×. Il puntatore si regola per forma, misura e colore.'
        },
        {
          dt: 'Rete',
          dd: 'Collegamento diretto tra i due dispositivi, su UDP. Se non riesce, il traffico passa dal server (relay KCP).'
        },
        { dt: 'Tre collegamenti', dd: 'Telefono → PC, PC → PC e PC → telefono.' },
        {
          dt: 'Accesso',
          dd: 'Ogni PC ha un ID di 9 cifre e può avere una password: il controller invia solo la sua impronta SHA-256. La sessione è cifrata e, con la password, anche verificata.'
        },
        {
          dt: 'Fuori casa',
          dd: "Con l'opzione [[--upnp]] il server apre la porta UDP 21116 sul router (UPnP o NAT-PMP) e controlla di essere raggiungibile da Internet."
        }
      ],
      altroTitolo: 'E poi',
      altro: [
        {
          dt: 'File e cartelle',
          dd: 'Copia nei due sensi. Un trasferimento interrotto riprende da dove era rimasto e non ferma il video.'
        },
        {
          dt: 'Aziende e sedi',
          dd: 'Una scheda per ogni cliente, con dispositivi accesi o spenti, tempo delle sessioni e rapporto con gli importi.'
        },
        { dt: 'Chat e lavagna', dd: 'Scrivi a chi sta davanti al PC e disegna sopra il suo schermo.' },
        {
          dt: 'Strumenti per il PC',
          dd: 'Stato e programmi aperti, comandi salvati, riga di comando, blocco, riavvio e accensione a distanza.'
        },
        {
          dt: 'Sicurezza',
          dd: 'Codice in due passaggi, conferma a ogni connessione, permessi, dispositivi bloccati e registro degli accessi.'
        },
        { dt: 'Da PC a PC', dd: 'Registrazione della sessione, schermate e porte di rete inoltrate.' },
        { dt: 'Riconnessione', dd: "Se cade la rete, la sessione riparte da sola. Dopo un riavvio riprende appena l'app si riapre sul PC." },
        { dt: 'Sette lingue', dd: 'Italiano, inglese, spagnolo, francese, tedesco, portoghese e rumeno.' }
      ]
    },
    novita: {
      titolo: 'Che cosa è cambiato',
      intro: 'La 2.4.0 raccoglie anche tre versioni di lavoro mai pubblicate. Se arrivi dalla 1.9.3, trovi tutto in un solo aggiornamento.',
      tutte: 'Elenco completo su GitHub',
      versioni: [
        {
          v: '2.4.0',
          data: '26 dicembre 2026',
          cose: [
            'Schede delle aziende con referente, tariffa, sedi, tempo delle sessioni e rapporto da esportare.',
            'Lavagna, stato del PC, chiusura dei programmi, tasti di Windows e comandi salvati.',
            'Codice in due passaggi, conferma a ogni connessione, dispositivi bloccati, password nuova dopo ogni sessione.',
            'Riconnessione automatica e pallini acceso/spento nella rubrica.',
            'Corretti i rallentamenti con la finestra ridotta a icona e i file lenti su Wi-Fi instabile.'
          ]
        },
        {
          v: '2.3.0',
          data: '25 dicembre 2026, versione di lavoro',
          cose: [
            'Sessioni cifrate.',
            'File e cartelle, chat, rubrica per sedi, sola visione, schermo privato, riga di comando.',
            'Registrazione, schermate e porte di rete dal PC.',
            'AV1 non resta più a 0 fps e i tasti volume del telefono funzionano.'
          ]
        },
        {
          v: '2.2.0',
          data: '25 dicembre 2026, versione di lavoro',
          cose: [
            'Collegamento in circa 35 ms in rete locale e 0,8 s passando dal server.',
            'Circa 59 fps a 1920×1080 con 4 Mbps, misurati tra due programmi sullo stesso PC.',
            'Sette lingue, interfaccia rivista e APK da 150 a 34 MB.'
          ]
        },
        {
          v: '2.1.1',
          data: '19 dicembre 2026, versione di lavoro',
          cose: [
            'Sessioni più solide: la chiusura arriva a tutti e due i lati e le richieste doppie non interrompono nulla.',
            'Cattura dello schermo anche con Desktop remoto attivo. Gamepad collegato al telefono.'
          ]
        },
        {
          v: '1.9.3',
          data: '17 dicembre 2026',
          cose: [ 'Correzioni al video, al decoder del telefono e al passaggio dal server.' ]
        },
        { v: '1.9.2', data: '15 dicembre 2026', cose: [ 'Codifica con le schede video NVIDIA, Intel e AMD.' ] }
      ]
    },
    limiti: {
      indice: 'Limiti',
      titolo: 'Che cosa non fa',
      intro: 'Rispetto a TeamViewer e AnyDesk manca un servizio gestito: il server lo avvii tu. Questi sono i limiti della 2.4.0.',
      voci: [
        {
          titolo: 'Non ha una firma ufficiale',
          testo: "L'APK usa la chiave di debug e i programmi per Windows non sono firmati. Al primo avvio Android e Windows chiedono una conferma in più."
        },
        {
          titolo: 'Solo Windows e Android',
          testo: 'Il PC da controllare è Windows. Il controller è Android o un altro PC Windows. Non ci sono versioni per macOS, iOS o Linux.'
        },
        {
          titolo: 'Fuori casa non sempre funziona',
          testo: 'Se il provider usa CGNAT la porta resta chiusa. Servono un IP pubblico, un server esterno oppure una VPN mesh.'
        },
        {
          titolo: 'Qualche funzione manca',
          testo: 'Niente chiamate vocali, stampa remota e Ctrl+Alt+Canc. La schermata di blocco di Windows non si può controllare.'
        },
        {
          titolo: 'Vanno aggiornati tutti e due',
          testo: 'Se da un lato resta una versione vecchia, la sessione non è cifrata e file, chat e strumenti non compaiono.'
        },
        {
          titolo: 'Le prove non coprono tutto',
          testo: 'Il telefono è stato provato su un emulatore. La cifratura usa algoritmi standard, ma nessun esperto esterno ha controllato il codice.'
        }
      ]
    },
    download: {
      indice: 'Download',
      titolo: 'Scarica la 2.4.0',
      intro: 'Pubblicata il 26 dicembre 2026. I file sono su GitHub Releases.',
      colFile: 'File',
      colDimensione: 'Dimensione',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-2.4.0.exe',
          desc: "Windows 64 bit. Installer con l'app PC e il server.",
          dim: '38,8 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-2.4.0.zip',
          desc: 'Windows 64 bit. Versione portatile, senza installazione e senza server.',
          dim: '50,8 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.apk',
          desc: 'Android 7.0 o successivo. Si installa sopra la versione precedente.',
          dim: '36,0 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.zip',
          desc: 'Lo stesso APK dentro uno ZIP, per mandarlo su WhatsApp, che non apre gli APK.',
          dim: '36,0 MB'
        },
        {
          nome: 'InfinityRemote-Server-2.4.0.exe',
          desc: 'Windows 64 bit. Solo il server, per metterlo su un altro PC.',
          dim: '0,5 MB'
        }
      ],
      dopo: 'Dopo il setup, avvia prima Server Rendez-vous e poi InfinityRemote PC (Host) dal menu Start. Windows chiede il permesso per il firewall: bastano le connessioni UDP in ingresso sulla rete privata.',
      impronteSummary: 'Controlla i file: impronte SHA-256',
      impronteCome: 'In PowerShell:',
      modelliTitolo: 'Modelli 3D in Blender',
      modelliIntro: 'I modelli della scena sono costruiti in Blender ed esportati in GLB, il formato che carica il sito. Puoi scaricarli e aprirli in Blender: il progetto contiene i quattro modelli, i materiali e le parti con un nome.',
      modelli: [
        { nome: 'host.glb', desc: 'PC Host: monitor, tastiera e mouse.', dim: '134 KB' },
        { nome: 'controller-pc.glb', desc: 'PC controller: portatile con coperchio a cerniera.', dim: '86 KB' },
        { nome: 'telefono.glb', desc: 'Telefono controller con supporto e base.', dim: '89 KB' },
        { nome: 'prisma.glb', desc: 'Server rendez-vous: prisma di vetro con bordi luminosi.', dim: '165 KB' },
        {
          nome: 'infinityremote-modelli.blend',
          desc: 'Progetto Blender con i quattro modelli e i materiali.',
          dim: '287 KB'
        }
      ],
      copia: 'Copia impronta',
      copiata: 'Copiata',
      trascina: 'Trascina per girarlo',
      nomi: [ 'PC Host', 'Portatile', 'Telefono', 'Server' ]
    },
    domande: {
      indice: 'Domande',
      titolo: 'Domande frequenti',
      voci: [
        {
          q: 'InfinityRemote è gratuito?',
          a: 'Sì. Non ci sono account, abbonamenti o acquisti. Le versioni per Windows e Android si scaricano da GitHub Releases.'
        },
        {
          q: 'Serve un account?',
          a: 'No. Il PC mostra un ID di 9 cifre e, se vuoi, una password. Il telefono si collega con quelli.'
        },
        {
          q: 'Il collegamento è cifrato?',
          a: 'Sì, dalla 2.3.0 in poi, se tutti e due i dispositivi sono aggiornati. Usa X25519 e ChaCha20-Poly1305, con chiavi nuove a ogni sessione. Senza password, i due schermi mostrano un codice di 6 cifre da confrontare.'
        },
        {
          q: 'Come aggiorno?',
          a: 'Scarica i file nuovi e installali sopra quelli che hai, sul PC e sul telefono. Non serve disinstallare. Aggiorna anche il server per vedere quali dispositivi sono accesi.'
        },
        {
          q: 'Si può usare da fuori casa?',
          a: "Sì, se la porta UDP 21116 del PC è raggiungibile da Internet. Con l'opzione [[--upnp]] il server la apre sul router. Se il provider usa CGNAT non funziona."
        },
        {
          q: "Come aiuto un'altra persona?",
          a: "Sul suo PC installi il setup, avvii il server e l'app Host e leggi l'ID di 9 cifre. Sull'altro dispositivo inserisci quell'ID e ti colleghi."
        }
      ]
    },
    pie: {
      testo: 'InfinityRemote è un progetto di {autore}. Il codice è su GitHub.',
      repository: 'Repository',
      release: 'Release',
      readme: 'README',
      problema: 'Segnala un problema',
      aggiornato: 'Sito aggiornato il 26 dicembre 2026.'
    },
    rete: {
      titolo: 'Prova a tagliare il collegamento',
      modi: 'Chi controlla che cosa',
      m: [ 'Telefono → PC', 'PC → PC', 'PC → telefono' ],
      taglia: 'Taglia il collegamento diretto',
      ripristina: 'Ripristina il collegamento',
      diretto: 'Collegamento diretto, su UDP',
      cerca: 'Il diretto non risponde: {s} s (al rallentatore)',
      relay: 'Il traffico passa dal server (relay KCP)',
      log: 'Il log di una prova vera'
    },
    lab: {
      video: {
        codec: 'Codec',
        nota: 'Ogni codec divide l’immagine in blocchi: piccoli dove c’è dettaglio, grandi dove è uniforme. Qui il calcolo è semplificato.',
        max: 'Blocco più grande',
        conta: 'Blocchi in questa immagine'
      },
      audio: {
        pc: 'PC',
        tel: 'Telefono',
        ascolta: 'Ascolta i 21 ms',
        nota: 'Due colpi: a sinistra il PC, a destra il telefono 21 millisecondi dopo. Si sente meglio con le cuffie.'
      },
      mouse: {
        pad: 'Trascina qui: sei sul trackpad',
        clic: 'Clic',
        destro: 'Clic destro',
        zoom: 'Zoom',
        forma: 'Puntatore',
        forme: [ 'Freccia', 'Cerchio', 'Mirino' ],
        misura: 'Misura',
        colore: 'Colore',
        colori: [ 'Bianco', 'Lime', 'Corallo', 'Blu' ],
        scrivi: 'Scrivi dalla tastiera del telefono',
        testo: 'Ciao dal telefono',
        appunti: 'Appunti',
        menu: [ 'Apri', 'Copia', 'Rinomina' ]
      },
      accesso: {
        campo: 'Scrivi una parola di prova',
        valore: 'infinito',
        viaggia: 'Sulla rete viaggia solo questa impronta',
        nota: 'La calcola adesso il tuo browser e non esce da questa pagina. Non usare una password vera.'
      },
      fuori: {
        upnp: 'Opzione --upnp',
        cgnat: 'Il provider usa CGNAT',
        internet: 'Internet',
        router: 'Router',
        pc: 'PC',
        chiusa: 'Porta UDP 21116 chiusa: da fuori non si entra.',
        aperta: 'Porta UDP 21116 aperta: il PC è raggiungibile da Internet.',
        bloccata: 'Con CGNAT la porta resta chiusa, anche con --upnp.'
      }
    },
    viaggio: {
      titolo: 'Dentro il collegamento',
      intro: 'Un fotogramma parte dal PC e attraversa la tua rete. Seguilo.',
      tappe: [
        [ 'VIDEO', 'Lo schermo viaggia in 1920×1080, con H.264, H.265, VP9 o AV1.' ],
        [ 'AUDIO', 'Il suono del PC arriva in AAC, con circa 21 ms di latenza.' ],
        [ 'COMANDI', 'Tocchi, mouse e tastiera fanno la strada inversa.' ]
      ],
      fine: [ 'Arrivato', 'Il desktop del PC è sul telefono.' ]
    }
  },
  en: {
    meta: {
      title: 'InfinityRemote – Free remote control for Windows and Android',
      description: 'Control a Windows PC from an Android phone or another PC. Video, audio, files, mouse and keyboard over an encrypted connection, no account. Free download for Windows and Android.'
    },
    nav: {
      salta: 'Skip to content',
      marchioAria: 'InfinityRemote, back to top',
      principale: 'Main',
      comeFunziona: 'How it works',
      funzioni: 'Features',
      novita: "What's new",
      limiti: 'Limits',
      download: 'Download',
      domande: 'FAQ',
      github: 'GitHub',
      lingua: 'Language',
      apri: 'Menu',
      chiudi: 'Close',
      su: 'Back to top',
      musica: 'Music'
    },
    hero: {
      occhielloBeta: 'Windows + Android',
      titolo: 'Control a Windows PC from your phone or from another PC.',
      lead: 'InfinityRemote brings the PC screen to your phone or to another PC, with audio, mouse, keyboard and files. The connection is encrypted. The server that puts the devices in touch runs on your own PC, and no account is needed.',
      btnWin: 'Download for Windows',
      btnWinSub: 'Setup 2.4.0 · 38.8 MB · 64-bit',
      btnAnd: 'Download for Android',
      btnAndSub: 'APK 2.4.0 · 36.0 MB · Android 7.0+',
      nota: 'Already have an earlier version? Install 2.4.0 over it, on both the PC and the phone.',
      linkVersioni: 'All versions',
      linkCodice: 'Code on GitHub',
      logFile: 'controller.log',
      logPill: 'DIRECT P2P · LAN',
      logCaption: 'Excerpt from the log of a real test between two PCs on 19 December 2026, run on a work build. IDs are shortened; the rest is shown as it is.',
      invito: 'Move your finger or mouse over the scene: the cursor on the PC follows you.'
    },
    film: {
      titolo: 'How it works, in one minute',
      intro: 'A commercial your browser draws frame by frame, on the beat. There is no video to download.',
      connetti: 'CONNECT TO PC',
      guarda: 'Watch with sound',
      play: 'Play',
      pausa: 'Pause',
      rivedi: 'Watch again',
      audio: 'Commercial sound',
      tempo: 'Position in the commercial',
      pieno: 'Full screen',
      copione: 'Read the script',
      capitoli: ['The PC and you', 'Three steps', 'The server', 'The ID', 'The phone', 'The connection', 'Touch and control', 'Road closed', 'What gets through', 'InfinityRemote'],
      spot: {
        li: 'Your PC is there.',
        qui: 'You are here.',
        tre: 'Three steps.',
        p1: 'Start the server.',
        p1b: 'It runs on your PC.',
        p2: 'Open the app on the PC.',
        p2b: 'Its ID appears.',
        p3: 'Type the ID on the phone.',
        diretto: 'Direct connection.',
        cifrato: 'Encrypted.',
        mano: 'Your PC screen, in your hand.',
        tocchi: 'You tap here.',
        succede: 'It happens there.',
        chiusa: 'Road closed?',
        server: 'The server steps in.',
        video: 'Video.',
        audio: 'Audio.',
        file: 'Files.',
        chat: 'Chat.',
        lavagna: 'Whiteboard.',
        gamepad: 'Gamepad.',
        sedi: 'Many sites.',
        pcpc: 'PC to PC.',
        gratis: 'Free. No account.',
      },
    },
    come: {
      indice: 'How it works',
      titolo: 'Three steps, on your network',
      intro: 'The PC to control runs Windows. The phone and the PC must be on the same Wi-Fi or wired network.',
      passi: [
        {
          titolo: 'Start the server',
          testo: 'From the Start menu open Server Rendez-vous. It keeps the list of connected PCs and puts them in touch.',
          dove: 'rendezvous_server.exe'
        },
        {
          titolo: 'Open the app on the PC',
          testo: 'Open InfinityRemote PC (Host). The PC registers and shows a 9-digit ID. If you like, set a password.',
          dove: '9-digit ID'
        },
        {
          titolo: 'Enter the ID on the phone',
          testo: 'Install the Phone app, type the PC ID and press CONNECT TO PC. The PC desktop appears on the screen.',
          dove: 'Android 7.0 or later'
        }
      ],
      dopo: 'After contact, video, audio and commands go directly between the two devices. If the direct connection does not succeed within about 0.8 seconds, the server relays the traffic.'
    },
    funzioni: {
      indice: 'Features',
      titolo: 'What it does',
      intro: 'These are the features of version 2.4.0.',
      voci: [
        {
          dt: 'Video',
          dd: '1920×1080 at up to 60 fps with H.264, H.265, VP9 and AV1. Encoding uses the graphics card (AMD, NVIDIA, Intel) and falls back to software if unavailable. On a slow network quality and fps drop, not the resolution.'
        },
        { dt: 'Audio', dd: 'The PC system audio reaches the phone in AAC, with about 21 ms latency.' },
        {
          dt: 'Mouse and keyboard',
          dd: 'Touch or trackpad, right click, scrolling and keyboard. Two-finger zoom up to 4×. The pointer can be changed in shape, size and colour.'
        },
        {
          dt: 'Network',
          dd: 'Direct connection between the two devices, over UDP. If it fails, traffic goes through the server (KCP relay).'
        },
        { dt: 'Three connections', dd: 'Phone → PC, PC → PC and PC → phone.' },
        {
          dt: 'Access',
          dd: 'Each PC has a 9-digit ID and can have a password: the controller sends only its SHA-256 fingerprint. The session is encrypted and, with a password, also verified.'
        },
        {
          dt: 'Away from home',
          dd: 'With the [[--upnp]] option the server opens UDP port 21116 on the router (UPnP or NAT-PMP) and checks that it is reachable from the Internet.'
        }
      ],
      altroTitolo: 'And also',
      altro: [
        {
          dt: 'Files and folders',
          dd: 'Copy both ways. An interrupted transfer picks up where it stopped and never holds up the video.'
        },
        {
          dt: 'Companies and sites',
          dd: 'A card for each client, with devices on or off, session time and a report with the amounts.'
        },
        { dt: 'Chat and whiteboard', dd: 'Write to the person at the PC and draw on top of their screen.' },
        {
          dt: 'Tools for the PC',
          dd: 'Status and open programs, saved commands, command line, lock, restart and remote power-on.'
        },
        {
          dt: 'Security',
          dd: 'Two-step code, confirmation at every connection, permissions, blocked devices and an access log.'
        },
        { dt: 'From PC to PC', dd: 'Session recording, screenshots and forwarded network ports.' },
        {
          dt: 'Reconnection',
          dd: 'If the network drops, the session resumes by itself. After a restart it picks up as soon as the app reopens on the PC.'
        },
        { dt: 'Seven languages', dd: 'Italian, English, Spanish, French, German, Portuguese and Romanian.' }
      ]
    },
    novita: {
      titolo: 'What has changed',
      intro: 'Version 2.4.0 also brings together three work builds that were never published. Coming from 1.9.3, you get everything in a single update.',
      tutte: 'Full list on GitHub (in Italian)',
      versioni: [
        {
          v: '2.4.0',
          data: '26 December 2026',
          cose: [
            'Company cards with contact, rate, sites, session time and a report to export.',
            'Whiteboard, PC status, closing programs, Windows keys and saved commands.',
            'Two-step code, confirmation at every connection, blocked devices, new password after each session.',
            'Automatic reconnection and on/off dots in the address book.',
            'Fixed the slowdown with the window minimised and slow files on unstable Wi-Fi.'
          ]
        },
        {
          v: '2.3.0',
          data: '25 December 2026, work build',
          cose: [
            'Encrypted sessions.',
            'Files and folders, chat, address book by site, view only, private screen, command line.',
            'Recording, screenshots and network ports from the PC.',
            'AV1 no longer stuck at 0 fps, and the phone volume keys work.'
          ]
        },
        {
          v: '2.2.0',
          data: '25 December 2026, work build',
          cose: [
            'Connects in about 35 ms on a local network and 0.8 s through the server.',
            'About 59 fps at 1920×1080 with 4 Mbps, measured between two programs on the same PC.',
            'Seven languages, a revised interface and the APK down from 150 to 34 MB.'
          ]
        },
        {
          v: '2.1.1',
          data: '19 December 2026, work build',
          cose: [
            'Sturdier sessions: closing reaches both sides, and duplicate requests interrupt nothing.',
            'Screen capture also while Remote Desktop is active. Gamepad connected to the phone.'
          ]
        },
        {
          v: '1.9.3',
          data: '17 December 2026',
          cose: [ 'Fixes to video, the phone decoder and the switch to the server.' ]
        },
        { v: '1.9.2', data: '15 December 2026', cose: [ 'Encoding on NVIDIA, Intel and AMD graphics cards.' ] }
      ]
    },
    limiti: {
      indice: 'Limits',
      titolo: 'What it does not do',
      intro: 'Unlike TeamViewer and AnyDesk there is no managed service: you start the server yourself. These are the limits of 2.4.0.',
      voci: [
        {
          titolo: 'It has no official signature',
          testo: 'The APK uses the debug key and the Windows programs are not signed. At first launch Android and Windows ask for one more confirmation.'
        },
        {
          titolo: 'Windows and Android only',
          testo: 'The PC to control is Windows. The controller is Android or another Windows PC. There are no versions for macOS, iOS or Linux.'
        },
        {
          titolo: 'From outside it does not always work',
          testo: 'If your provider uses CGNAT the port stays closed. You need a public IP, an external server or a mesh VPN.'
        },
        {
          titolo: 'Some features are missing',
          testo: 'No voice calls, remote printing or Ctrl+Alt+Del. The Windows lock screen cannot be controlled.'
        },
        {
          titolo: 'Both sides need updating',
          testo: 'If one side keeps an old version, the session is not encrypted and files, chat and tools do not appear.'
        },
        {
          titolo: 'Testing does not cover everything',
          testo: 'The phone was tested on an emulator. Encryption uses standard algorithms, but no outside expert has reviewed the code.'
        }
      ]
    },
    download: {
      indice: 'Download',
      titolo: 'Download 2.4.0',
      intro: 'Released on 26 December 2026. Files are on GitHub Releases.',
      colFile: 'File',
      colDimensione: 'Size',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-2.4.0.exe',
          desc: 'Windows 64-bit. Installer with the PC app and the server.',
          dim: '38.8 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-2.4.0.zip',
          desc: 'Windows 64-bit. Portable version, no installation and no server.',
          dim: '50.8 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.apk',
          desc: 'Android 7.0 or later. Installs over the previous version.',
          dim: '36.0 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.zip',
          desc: 'The same APK inside a ZIP, for sending over WhatsApp, which does not open APKs.',
          dim: '36.0 MB'
        },
        {
          nome: 'InfinityRemote-Server-2.4.0.exe',
          desc: 'Windows 64-bit. Just the server, to run it on another PC.',
          dim: '0.5 MB'
        }
      ],
      dopo: 'After setup, start Server Rendez-vous first, then InfinityRemote PC (Host) from the Start menu. Windows asks for firewall permission: allow inbound UDP connections on the private network.',
      impronteSummary: 'Check the files: SHA-256 fingerprints',
      impronteCome: 'In PowerShell:',
      modelliTitolo: '3D models in Blender',
      modelliIntro: 'The scene models are built in Blender and exported to GLB, the format the site loads. You can download them and open them in Blender: the project holds the four models, the materials and named parts.',
      modelli: [
        { nome: 'host.glb', desc: 'PC Host: monitor, keyboard and mouse.', dim: '134 KB' },
        { nome: 'controller-pc.glb', desc: 'Controller PC: laptop with hinged lid.', dim: '86 KB' },
        { nome: 'telefono.glb', desc: 'Controller phone with stand and base.', dim: '89 KB' },
        { nome: 'prisma.glb', desc: 'Rendezvous server: glass prism with glowing edges.', dim: '165 KB' },
        {
          nome: 'infinityremote-modelli.blend',
          desc: 'Blender project with the four models and materials.',
          dim: '287 KB'
        }
      ],
      copia: 'Copy fingerprint',
      copiata: 'Copied',
      trascina: 'Drag to turn it',
      nomi: [ 'Host PC', 'Laptop', 'Phone', 'Server' ]
    },
    domande: {
      indice: 'FAQ',
      titolo: 'Frequently asked questions',
      voci: [
        {
          q: 'Is InfinityRemote free?',
          a: 'Yes. There are no accounts, subscriptions or purchases. Windows and Android versions are downloaded from GitHub Releases.'
        },
        {
          q: 'Do I need an account?',
          a: 'No. The PC shows a 9-digit ID and, if you want, a password. The phone connects with those.'
        },
        {
          q: 'Is the connection encrypted?',
          a: 'Yes, from 2.3.0 onwards, if both devices are up to date. It uses X25519 and ChaCha20-Poly1305, with new keys for every session. Without a password, the two screens show a 6-digit code to compare.'
        },
        {
          q: 'How do I update?',
          a: 'Download the new files and install them over the ones you have, on the PC and on the phone. There is no need to uninstall. Update the server too, to see which devices are on.'
        },
        {
          q: 'Can I use it from outside my home?',
          a: 'Yes, if UDP port 21116 on the PC is reachable from the Internet. With the [[--upnp]] option the server opens it on the router. If your provider uses CGNAT it does not work.'
        },
        {
          q: 'How do I help another person?',
          a: 'On their PC install the setup, start the server and the Host app, and read the 9-digit ID. On the other device enter that ID and connect.'
        }
      ]
    },
    pie: {
      testo: 'InfinityRemote is a project by {autore}. The code is on GitHub.',
      repository: 'Repository',
      release: 'Release',
      readme: 'README',
      problema: 'Report an issue',
      aggiornato: 'Site updated on 26 December 2026.'
    },
    rete: {
      titolo: 'Try cutting the connection',
      modi: 'What controls what',
      m: [ 'Phone → PC', 'PC → PC', 'PC → phone' ],
      taglia: 'Cut the direct connection',
      ripristina: 'Restore the connection',
      diretto: 'Direct connection, over UDP',
      cerca: 'Direct link not responding: {s} s (slow motion)',
      relay: 'Traffic goes through the server (KCP relay)',
      log: 'The log of a real test'
    },
    lab: {
      video: {
        codec: 'Codec',
        nota: 'Every codec splits the picture into blocks: small where there is detail, large where it is flat. The calculation here is simplified.',
        max: 'Largest block',
        conta: 'Blocks in this picture'
      },
      audio: {
        pc: 'PC',
        tel: 'Phone',
        ascolta: 'Hear the 21 ms',
        nota: 'Two clicks: the PC on the left, the phone on the right 21 milliseconds later. Easier to hear with headphones.'
      },
      mouse: {
        pad: 'Drag here: this is the trackpad',
        clic: 'Click',
        destro: 'Right click',
        zoom: 'Zoom',
        forma: 'Pointer',
        forme: [ 'Arrow', 'Circle', 'Crosshair' ],
        misura: 'Size',
        colore: 'Colour',
        colori: [ 'White', 'Lime', 'Coral', 'Blue' ],
        scrivi: 'Type on the phone keyboard',
        testo: 'Hello from the phone',
        appunti: 'Notes',
        menu: [ 'Open', 'Copy', 'Rename' ]
      },
      accesso: {
        campo: 'Type a test word',
        valore: 'infinity',
        viaggia: 'Only this fingerprint travels over the network',
        nota: 'Your browser computes it now and it never leaves this page. Do not use a real password.'
      },
      fuori: {
        upnp: '--upnp option',
        cgnat: 'The provider uses CGNAT',
        internet: 'Internet',
        router: 'Router',
        pc: 'PC',
        chiusa: 'UDP port 21116 closed: nothing gets in from outside.',
        aperta: 'UDP port 21116 open: the PC is reachable from the Internet.',
        bloccata: 'With CGNAT the port stays closed, even with --upnp.'
      }
    },
    viaggio: {
      titolo: 'Inside the connection',
      intro: 'A frame leaves the PC and crosses your network. Follow it.',
      tappe: [
        [ 'VIDEO', 'The screen travels at 1920×1080, with H.264, H.265, VP9 or AV1.' ],
        [ 'AUDIO', 'The PC’s sound arrives in AAC, with about 21 ms of latency.' ],
        [ 'CONTROLS', 'Touches, mouse and keyboard travel the other way.' ]
      ],
      fine: [ 'Arrived', 'The PC desktop is on the phone.' ]
    }
  },
  es: {
    meta: {
      title: 'InfinityRemote – Control remoto de PC gratuito para Windows y Android',
      description: 'Controla un PC Windows desde un teléfono Android o desde otro PC. Vídeo, audio, archivos, ratón y teclado con conexión cifrada, sin cuenta. Descarga gratuita para Windows y Android.'
    },
    nav: {
      salta: 'Saltar al contenido',
      marchioAria: 'InfinityRemote, volver al inicio',
      principale: 'Principal',
      comeFunziona: 'Cómo funciona',
      funzioni: 'Funciones',
      novita: 'Novedades',
      limiti: 'Límites',
      download: 'Descarga',
      domande: 'Preguntas',
      github: 'GitHub',
      lingua: 'Idioma',
      apri: 'Menú',
      chiudi: 'Cerrar',
      su: 'Volver arriba',
      musica: 'Música'
    },
    hero: {
      occhielloBeta: 'Windows + Android',
      titolo: 'Controla un PC Windows desde el teléfono o desde otro PC.',
      lead: 'InfinityRemote lleva la pantalla del PC al teléfono o a otro PC, con audio, ratón, teclado y archivos. La conexión está cifrada. El servidor que pone en contacto los dispositivos lo inicias tú, en tu PC, y no hace falta una cuenta.',
      btnWin: 'Descargar para Windows',
      btnWinSub: 'Instalador 2.4.0 · 38,8 MB · 64 bits',
      btnAnd: 'Descargar para Android',
      btnAndSub: 'APK 2.4.0 · 36,0 MB · Android 7.0+',
      nota: '¿Ya tienes una versión anterior? Instala la 2.4.0 encima, tanto en el PC como en el teléfono.',
      linkVersioni: 'Todas las versiones',
      linkCodice: 'Código en GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRECTO · LAN',
      logCaption: 'Fragmento del registro de una prueba real entre dos PC del 19 de diciembre de 2026, hecha con una versión de trabajo. Los ID están abreviados; el resto se reproduce tal cual.',
      invito: 'Mueve el dedo o el ratón sobre la escena: el cursor del PC te sigue.'
    },
    film: {
      titolo: 'Cómo funciona, en un minuto',
      intro: 'Un anuncio que tu navegador dibuja fotograma a fotograma, al ritmo de la música. No hay ningún vídeo que descargar.',
      connetti: 'CONÉCTATE AL PC',
      guarda: 'Ver con sonido',
      play: 'Reproducir',
      pausa: 'Pausar',
      rivedi: 'Ver otra vez',
      audio: 'Sonido del anuncio',
      tempo: 'Posición en el anuncio',
      pieno: 'Pantalla completa',
      copione: 'Leer el texto del anuncio',
      capitoli: ['El PC y tú', 'Tres pasos', 'El servidor', 'El ID', 'El teléfono', 'La conexión', 'Toques y control', 'Camino cortado', 'Qué pasa por ahí', 'InfinityRemote'],
      spot: {
        li: 'Tu PC está ahí.',
        qui: 'Tú estás aquí.',
        tre: 'Tres pasos.',
        p1: 'Inicia el servidor.',
        p1b: 'Funciona en tu PC.',
        p2: 'Abre la app en el PC.',
        p2b: 'Aparece su ID.',
        p3: 'Escribe el ID en el teléfono.',
        diretto: 'Conexión directa.',
        cifrato: 'Cifrada.',
        mano: 'La pantalla del PC, en tu mano.',
        tocchi: 'Tocas aquí.',
        succede: 'Ocurre allí.',
        chiusa: '¿Camino cortado?',
        server: 'Pasa por el servidor.',
        video: 'Vídeo.',
        audio: 'Audio.',
        file: 'Archivos.',
        chat: 'Chat.',
        lavagna: 'Pizarra.',
        gamepad: 'Gamepad.',
        sedi: 'Varias sedes.',
        pcpc: 'De PC a PC.',
        gratis: 'Gratis. Sin cuenta.',
      },
    },
    come: {
      indice: 'Cómo funciona',
      titolo: 'Tres pasos, en tu red',
      intro: 'El PC que se controla es un PC Windows. El teléfono y el PC deben estar en la misma red Wi-Fi o por cable.',
      passi: [
        {
          titolo: 'Inicia el servidor',
          testo: 'Desde el menú Inicio abre Server Rendez-vous. Es el programa que guarda la lista de PC conectados y los pone en contacto.',
          dove: 'rendezvous_server.exe'
        },
        {
          titolo: 'Abre la aplicación en el PC',
          testo: 'Abre InfinityRemote PC (Host). El PC se registra y muestra un ID de 9 cifras. Si quieres, pon una contraseña.',
          dove: 'ID de 9 cifras'
        },
        {
          titolo: 'Escribe el ID en el teléfono',
          testo: 'Instala la app Teléfono, escribe el ID del PC y pulsa CONÉCTATE AL PC. En la pantalla aparece el escritorio del PC.',
          dove: 'Android 7.0 o posterior'
        }
      ],
      dopo: 'Tras el contacto, vídeo, audio y órdenes pasan directamente entre los dos dispositivos. Si la conexión directa no lo consigue en unos 0,8 segundos, el servidor hace de intermediario.'
    },
    funzioni: {
      indice: 'Funciones',
      titolo: 'Qué hace',
      intro: 'Estas son las funciones de la versión 2.4.0.',
      voci: [
        {
          dt: 'Vídeo',
          dd: '1920×1080 hasta 60 fps con H.264, H.265, VP9 y AV1. La codificación usa la tarjeta gráfica (AMD, NVIDIA, Intel) y pasa al software si no está disponible. Si la red es lenta bajan la calidad y los fps, no la resolución.'
        },
        {
          dt: 'Audio',
          dd: 'El audio del sistema del PC llega al teléfono en AAC, con unos 21 ms de latencia.'
        },
        {
          dt: 'Ratón y teclado',
          dd: 'Táctil o panel táctil, clic derecho, desplazamiento y teclado. Zoom con dos dedos hasta 4×. El puntero se ajusta en forma, tamaño y color.'
        },
        {
          dt: 'Red',
          dd: 'Conexión directa entre los dos dispositivos, por UDP. Si no funciona, el tráfico pasa por el servidor (retransmisión KCP).'
        },
        { dt: 'Tres conexiones', dd: 'Teléfono → PC, PC → PC y PC → teléfono.' },
        {
          dt: 'Acceso',
          dd: 'Cada PC tiene un ID de 9 cifras y puede tener contraseña: el controlador envía solo su huella SHA-256. La sesión está cifrada y, con contraseña, también verificada.'
        },
        {
          dt: 'Fuera de casa',
          dd: 'Con la opción [[--upnp]] el servidor abre el puerto UDP 21116 en el router (UPnP o NAT-PMP) y comprueba que es accesible desde Internet.'
        }
      ],
      altroTitolo: 'Y además',
      altro: [
        {
          dt: 'Archivos y carpetas',
          dd: 'Copia en los dos sentidos. Una transferencia interrumpida sigue desde donde se quedó y no detiene el vídeo.'
        },
        {
          dt: 'Empresas y sedes',
          dd: 'Una ficha para cada cliente, con dispositivos encendidos o apagados, tiempo de las sesiones e informe con los importes.'
        },
        { dt: 'Chat y pizarra', dd: 'Escribe a quien está delante del PC y dibuja sobre su pantalla.' },
        {
          dt: 'Herramientas para el PC',
          dd: 'Estado y programas abiertos, comandos guardados, línea de comandos, bloqueo, reinicio y encendido a distancia.'
        },
        {
          dt: 'Seguridad',
          dd: 'Código en dos pasos, confirmación en cada conexión, permisos, dispositivos bloqueados y registro de accesos.'
        },
        { dt: 'De PC a PC', dd: 'Grabación de la sesión, capturas de pantalla y puertos de red redirigidos.' },
        { dt: 'Reconexión', dd: 'Si se cae la red, la sesión se retoma sola. Tras un reinicio sigue en cuanto la app se abre de nuevo en el PC.' },
        { dt: 'Siete idiomas', dd: 'Italiano, inglés, español, francés, alemán, portugués y rumano.' }
      ]
    },
    novita: {
      titolo: 'Qué ha cambiado',
      intro: 'La 2.4.0 reúne también tres versiones de trabajo que nunca se publicaron. Si vienes de la 1.9.3, lo recibes todo en una sola actualización.',
      tutte: 'Lista completa en GitHub (en italiano)',
      versioni: [
        {
          v: '2.4.0',
          data: '26 de diciembre de 2026',
          cose: [
            'Fichas de empresa con contacto, tarifa, sedes, tiempo de las sesiones e informe para exportar.',
            'Pizarra, estado del PC, cierre de programas, teclas de Windows y comandos guardados.',
            'Código en dos pasos, confirmación en cada conexión, dispositivos bloqueados, contraseña nueva tras cada sesión.',
            'Reconexión automática e indicador de encendido o apagado en la agenda.',
            'Corregida la lentitud con la ventana minimizada y los archivos lentos con Wi-Fi inestable.'
          ]
        },
        {
          v: '2.3.0',
          data: '25 de diciembre de 2026, versión de trabajo',
          cose: [
            'Sesiones cifradas.',
            'Archivos y carpetas, chat, agenda por sedes, solo ver, pantalla privada, línea de comandos.',
            'Grabación, capturas y puertos de red desde el PC.',
            'AV1 ya no se queda a 0 fps y las teclas de volumen del teléfono funcionan.'
          ]
        },
        {
          v: '2.2.0',
          data: '25 de diciembre de 2026, versión de trabajo',
          cose: [
            'Conexión en unos 35 ms en red local y 0,8 s a través del servidor.',
            'Unos 59 fps a 1920×1080 con 4 Mbps, medidos entre dos programas en el mismo PC.',
            'Siete idiomas, interfaz renovada y APK de 150 a 34 MB.'
          ]
        },
        {
          v: '2.1.1',
          data: '19 de diciembre de 2026, versión de trabajo',
          cose: [
            'Sesiones más sólidas: el cierre llega a los dos lados y las peticiones dobles no interrumpen nada.',
            'Captura de pantalla también con Escritorio remoto activo. Mando conectado al teléfono.'
          ]
        },
        {
          v: '1.9.3',
          data: '17 de diciembre de 2026',
          cose: [ 'Correcciones en el vídeo, el decodificador del teléfono y el paso por el servidor.' ]
        },
        {
          v: '1.9.2',
          data: '15 de diciembre de 2026',
          cose: [ 'Codificación con tarjetas gráficas NVIDIA, Intel y AMD.' ]
        }
      ]
    },
    limiti: {
      indice: 'Límites',
      titolo: 'Qué no hace',
      intro: 'Frente a TeamViewer y AnyDesk falta un servicio gestionado: el servidor lo inicias tú. Estos son los límites de la 2.4.0.',
      voci: [
        {
          titolo: 'No tiene firma oficial',
          testo: 'El APK usa la clave de depuración y los programas para Windows no están firmados. En el primer inicio, Android y Windows piden una confirmación más.'
        },
        {
          titolo: 'Solo Windows y Android',
          testo: 'El PC que se controla es Windows. El controlador es Android u otro PC Windows. No hay versiones para macOS, iOS ni Linux.'
        },
        {
          titolo: 'Fuera de casa no siempre funciona',
          testo: 'Si el proveedor usa CGNAT, el puerto queda cerrado. Hacen falta una IP pública, un servidor externo o una VPN de malla.'
        },
        {
          titolo: 'Faltan algunas funciones',
          testo: 'No hay llamadas de voz, impresión remota ni Ctrl+Alt+Supr. La pantalla de bloqueo de Windows no se puede controlar.'
        },
        {
          titolo: 'Hay que actualizar los dos lados',
          testo: 'Si en un lado queda una versión antigua, la sesión no está cifrada y no aparecen archivos, chat ni herramientas.'
        },
        {
          titolo: 'Las pruebas no lo cubren todo',
          testo: 'El teléfono se ha probado en un emulador. El cifrado usa algoritmos estándar, pero ningún experto externo ha revisado el código.'
        }
      ]
    },
    download: {
      indice: 'Descarga',
      titolo: 'Descarga la 2.4.0',
      intro: 'Publicada el 26 de diciembre de 2026. Los archivos están en GitHub Releases.',
      colFile: 'Archivo',
      colDimensione: 'Tamaño',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-2.4.0.exe',
          desc: 'Windows 64 bits. Instalador con la app para PC y el servidor.',
          dim: '38,8 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-2.4.0.zip',
          desc: 'Windows 64 bits. Versión portátil, sin instalación y sin servidor.',
          dim: '50,8 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.apk',
          desc: 'Android 7.0 o posterior. Se instala sobre la versión anterior.',
          dim: '36,0 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.zip',
          desc: 'El mismo APK dentro de un ZIP, para enviarlo por WhatsApp, que no abre los APK.',
          dim: '36,0 MB'
        },
        {
          nome: 'InfinityRemote-Server-2.4.0.exe',
          desc: 'Windows 64 bits. Solo el servidor, para ponerlo en otro PC.',
          dim: '0,5 MB'
        }
      ],
      dopo: 'Tras la instalación, inicia primero Server Rendez-vous y luego InfinityRemote PC (Host) desde el menú Inicio. Windows pide permiso para el cortafuegos: basta con permitir las conexiones UDP entrantes en la red privada.',
      impronteSummary: 'Comprueba los archivos: huellas SHA-256',
      impronteCome: 'En PowerShell:',
      modelliTitolo: 'Modelos 3D en Blender',
      modelliIntro: 'Los modelos de la escena están hechos en Blender y exportados a GLB, el formato que carga el sitio. Puedes descargarlos y abrirlos en Blender: el proyecto contiene los cuatro modelos, los materiales y las piezas con nombre.',
      modelli: [
        { nome: 'host.glb', desc: 'PC Host: monitor, teclado y ratón.', dim: '134 KB' },
        { nome: 'controller-pc.glb', desc: 'PC controlador: portátil con tapa articulada.', dim: '86 KB' },
        { nome: 'telefono.glb', desc: 'Teléfono controlador con soporte y base.', dim: '89 KB' },
        {
          nome: 'prisma.glb',
          desc: 'Servidor rendez-vous: prisma de vidrio con bordes luminosos.',
          dim: '165 KB'
        },
        {
          nome: 'infinityremote-modelli.blend',
          desc: 'Proyecto de Blender con los cuatro modelos y los materiales.',
          dim: '287 KB'
        }
      ],
      copia: 'Copiar huella',
      copiata: 'Copiada',
      trascina: 'Arrastra para girarlo',
      nomi: [ 'PC Host', 'Portátil', 'Teléfono', 'Servidor' ]
    },
    domande: {
      indice: 'Preguntas',
      titolo: 'Preguntas frecuentes',
      voci: [
        {
          q: '¿InfinityRemote es gratuito?',
          a: 'Sí. No hay cuentas, suscripciones ni compras. Las versiones para Windows y Android se descargan de GitHub Releases.'
        },
        {
          q: '¿Hace falta una cuenta?',
          a: 'No. El PC muestra un ID de 9 cifras y, si quieres, una contraseña. El teléfono se conecta con ellos.'
        },
        {
          q: '¿La conexión está cifrada?',
          a: 'Sí, desde la 2.3.0, si los dos dispositivos están actualizados. Usa X25519 y ChaCha20-Poly1305, con claves nuevas en cada sesión. Sin contraseña, las dos pantallas muestran un código de 6 cifras para compararlo.'
        },
        {
          q: '¿Cómo actualizo?',
          a: 'Descarga los archivos nuevos e instálalos sobre los que tienes, en el PC y en el teléfono. No hace falta desinstalar. Actualiza también el servidor para ver qué dispositivos están encendidos.'
        },
        {
          q: '¿Se puede usar desde fuera de casa?',
          a: 'Sí, si el puerto UDP 21116 del PC es accesible desde Internet. Con la opción [[--upnp]] el servidor lo abre en el router. Si el proveedor usa CGNAT, no funciona.'
        },
        {
          q: '¿Cómo ayudo a otra persona?',
          a: 'En su PC instalas el instalador, inicias el servidor y la app Host y lees el ID de 9 cifras. En el otro dispositivo escribes ese ID y te conectas.'
        }
      ]
    },
    pie: {
      testo: 'InfinityRemote es un proyecto de {autore}. El código está en GitHub.',
      repository: 'Repository',
      release: 'Release',
      readme: 'README',
      problema: 'Informar de un problema',
      aggiornato: 'Sitio actualizado el 26 de diciembre de 2026.'
    },
    rete: {
      titolo: 'Prueba a cortar la conexión',
      modi: 'Quién controla qué',
      m: [ 'Teléfono → PC', 'PC → PC', 'PC → teléfono' ],
      taglia: 'Corta la conexión directa',
      ripristina: 'Restablece la conexión',
      diretto: 'Conexión directa, por UDP',
      cerca: 'La directa no responde: {s} s (a cámara lenta)',
      relay: 'El tráfico pasa por el servidor (relay KCP)',
      log: 'El registro de una prueba real'
    },
    lab: {
      video: {
        codec: 'Códec',
        nota: 'Cada códec divide la imagen en bloques: pequeños donde hay detalle, grandes donde es uniforme. Aquí el cálculo está simplificado.',
        max: 'Bloque más grande',
        conta: 'Bloques en esta imagen'
      },
      audio: {
        pc: 'PC',
        tel: 'Teléfono',
        ascolta: 'Escucha los 21 ms',
        nota: 'Dos golpes: a la izquierda el PC, a la derecha el teléfono 21 milisegundos después. Se oye mejor con auriculares.'
      },
      mouse: {
        pad: 'Arrastra aquí: es el trackpad',
        clic: 'Clic',
        destro: 'Clic derecho',
        zoom: 'Zoom',
        forma: 'Puntero',
        forme: [ 'Flecha', 'Círculo', 'Mira' ],
        misura: 'Tamaño',
        colore: 'Color',
        colori: [ 'Blanco', 'Lima', 'Coral', 'Azul' ],
        scrivi: 'Escribe con el teclado del teléfono',
        testo: 'Hola desde el teléfono',
        appunti: 'Notas',
        menu: [ 'Abrir', 'Copiar', 'Renombrar' ]
      },
      accesso: {
        campo: 'Escribe una palabra de prueba',
        valore: 'infinito',
        viaggia: 'Por la red solo viaja esta huella',
        nota: 'La calcula ahora tu navegador y no sale de esta página. No uses una contraseña real.'
      },
      fuori: {
        upnp: 'Opción --upnp',
        cgnat: 'El proveedor usa CGNAT',
        internet: 'Internet',
        router: 'Router',
        pc: 'PC',
        chiusa: 'Puerto UDP 21116 cerrado: desde fuera no se entra.',
        aperta: 'Puerto UDP 21116 abierto: el PC es accesible desde Internet.',
        bloccata: 'Con CGNAT el puerto sigue cerrado, incluso con --upnp.'
      }
    },
    viaggio: {
      titolo: 'Dentro de la conexión',
      intro: 'Un fotograma sale del PC y cruza tu red. Síguelo.',
      tappe: [
        [ 'VÍDEO', 'La pantalla viaja en 1920×1080, con H.264, H.265, VP9 o AV1.' ],
        [ 'AUDIO', 'El sonido del PC llega en AAC, con unos 21 ms de latencia.' ],
        [ 'CONTROL', 'Los toques, el ratón y el teclado hacen el camino inverso.' ]
      ],
      fine: [ 'Ha llegado', 'El escritorio del PC está en el teléfono.' ]
    }
  },
  fr: {
    meta: {
      title: 'InfinityRemote – Contrôle à distance de PC gratuit pour Windows et Android',
      description: 'Contrôlez un PC Windows depuis un téléphone Android ou un autre PC. Vidéo, audio, fichiers, souris et clavier avec une connexion chiffrée, sans compte. Téléchargement gratuit pour Windows et Android.'
    },
    nav: {
      salta: 'Aller au contenu',
      marchioAria: 'InfinityRemote, revenir au début',
      principale: 'Principale',
      comeFunziona: 'Fonctionnement',
      funzioni: 'Fonctions',
      novita: 'Nouveautés',
      limiti: 'Limites',
      download: 'Téléchargement',
      domande: 'Questions',
      github: 'GitHub',
      lingua: 'Langue',
      apri: 'Menu',
      chiudi: 'Fermer',
      su: 'Haut de page',
      musica: 'Musique'
    },
    hero: {
      occhielloBeta: 'Windows + Android',
      titolo: 'Contrôlez un PC Windows depuis le téléphone ou depuis un autre PC.',
      lead: "InfinityRemote affiche l'écran du PC sur le téléphone ou sur un autre PC, avec l'audio, la souris, le clavier et les fichiers. La connexion est chiffrée. Le serveur qui met les appareils en contact, c'est vous qui le lancez, sur votre PC, et aucun compte n'est nécessaire.",
      btnWin: 'Télécharger pour Windows',
      btnWinSub: 'Installation 2.4.0 · 38,8 Mo · 64 bits',
      btnAnd: 'Télécharger pour Android',
      btnAndSub: 'APK 2.4.0 · 36,0 Mo · Android 7.0+',
      nota: 'Vous avez déjà une version précédente ? Installez la 2.4.0 par-dessus, sur le PC et sur le téléphone.',
      linkVersioni: 'Toutes les versions',
      linkCodice: 'Code sur GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRECT · LAN',
      logCaption: "Extrait du journal d'un essai réel entre deux PC du 19 décembre 2026, réalisé avec une version de travail. Les ID sont abrégés, le reste est reproduit tel quel.",
      invito: 'Passez le doigt ou la souris sur la scène : le curseur du PC vous suit.'
    },
    film: {
      titolo: 'Comment ça marche, en une minute',
      intro: 'Un spot que votre navigateur dessine image par image, au rythme de la musique. Il n’y a aucune vidéo à télécharger.',
      connetti: 'CONNECTER AU PC',
      guarda: 'Regarder avec le son',
      play: 'Lire',
      pausa: 'Mettre en pause',
      rivedi: 'Revoir le spot',
      audio: 'Son du spot',
      tempo: 'Position dans le spot',
      pieno: 'Plein écran',
      copione: 'Lire le texte du spot',
      capitoli: ['Le PC et vous', 'Trois étapes', 'Le serveur', 'L’ID', 'Le téléphone', 'La connexion', 'Gestes et commandes', 'Route barrée', 'Ce qui passe', 'InfinityRemote'],
      spot: {
        li: 'Votre PC est là-bas.',
        qui: 'Vous êtes ici.',
        tre: 'Trois étapes.',
        p1: 'Démarrez le serveur.',
        p1b: 'Il tourne sur votre PC.',
        p2: 'Ouvrez l’app sur le PC.',
        p2b: 'Son ID apparaît.',
        p3: 'Saisissez l’ID sur le téléphone.',
        diretto: 'Connexion directe.',
        cifrato: 'Chiffrée.',
        mano: 'L’écran du PC, en main.',
        tocchi: 'Vous touchez ici.',
        succede: 'Ça se passe là-bas.',
        chiusa: 'Route barrée ?',
        server: 'Le serveur prend le relais.',
        video: 'Vidéo.',
        audio: 'Audio.',
        file: 'Fichiers.',
        chat: 'Chat.',
        lavagna: 'Tableau blanc.',
        gamepad: 'Manette.',
        sedi: 'Plusieurs sites.',
        pcpc: 'De PC à PC.',
        gratis: 'Gratuit. Sans compte.',
      },
    },
    come: {
      indice: 'Fonctionnement',
      titolo: 'Trois étapes, sur votre réseau',
      intro: 'Le PC à contrôler est un PC Windows. Le téléphone et le PC doivent être sur le même réseau Wi-Fi ou filaire.',
      passi: [
        {
          titolo: 'Démarrez le serveur',
          testo: "Dans le menu Démarrer, ouvrez Server Rendez-vous. C'est le programme qui tient la liste des PC connectés et les met en contact.",
          dove: 'rendezvous_server.exe'
        },
        {
          titolo: "Ouvrez l'application sur le PC",
          testo: "Ouvrez InfinityRemote PC (Host). Le PC s'enregistre et affiche un ID à 9 chiffres. Si vous voulez, définissez un mot de passe.",
          dove: 'ID à 9 chiffres'
        },
        {
          titolo: "Saisissez l'ID sur le téléphone",
          testo: "Installez l'application Téléphone, saisissez l'ID du PC et appuyez sur CONNECTER AU PC. Le bureau du PC s'affiche à l'écran.",
          dove: 'Android 7.0 ou version ultérieure'
        }
      ],
      dopo: "Après le contact, la vidéo, l'audio et les commandes passent directement entre les deux appareils. Si la connexion directe n'y arrive pas en 0,8 seconde environ, le serveur sert d'intermédiaire."
    },
    funzioni: {
      indice: 'Fonctions',
      titolo: "Ce qu'il fait",
      intro: 'Voici les fonctions de la version 2.4.0.',
      voci: [
        {
          dt: 'Vidéo',
          dd: "1920×1080 jusqu'à 60 fps avec H.264, H.265, VP9 et AV1. L'encodage utilise la carte graphique (AMD, NVIDIA, Intel) et passe au logiciel si elle n'est pas disponible. Si le réseau est lent, la qualité et les fps baissent, pas la résolution."
        },
        {
          dt: 'Audio',
          dd: "L'audio du système du PC arrive sur le téléphone en AAC, avec environ 21 ms de latence."
        },
        {
          dt: 'Souris et clavier',
          dd: 'Tactile ou pavé tactile, clic droit, défilement et clavier. Zoom à deux doigts jusqu’à 4×. Le pointeur se règle en forme, taille et couleur.'
        },
        {
          dt: 'Réseau',
          dd: 'Connexion directe entre les deux appareils, sur UDP. Si elle échoue, le trafic passe par le serveur (relais KCP).'
        },
        { dt: 'Trois connexions', dd: 'Téléphone → PC, PC → PC et PC → téléphone.' },
        {
          dt: 'Accès',
          dd: "Chaque PC a un ID à 9 chiffres et peut avoir un mot de passe : le contrôleur n'envoie que son empreinte SHA-256. La session est chiffrée et, avec le mot de passe, également vérifiée."
        },
        {
          dt: 'Hors de chez vous',
          dd: "Avec l'option [[--upnp]], le serveur ouvre le port UDP 21116 sur le routeur (UPnP ou NAT-PMP) et vérifie qu'il est joignable depuis Internet."
        }
      ],
      altroTitolo: 'Et aussi',
      altro: [
        {
          dt: 'Fichiers et dossiers',
          dd: "Copie dans les deux sens. Un transfert interrompu reprend là où il s'était arrêté et ne bloque pas la vidéo."
        },
        {
          dt: 'Entreprises et sites',
          dd: 'Une fiche par client, avec les appareils allumés ou éteints, le temps des sessions et un rapport avec les montants.'
        },
        { dt: 'Chat et tableau blanc', dd: 'Écrivez à la personne devant le PC et dessinez sur son écran.' },
        {
          dt: 'Outils pour le PC',
          dd: 'État et programmes ouverts, commandes enregistrées, ligne de commande, verrouillage, redémarrage et allumage à distance.'
        },
        {
          dt: 'Sécurité',
          dd: 'Code en deux étapes, confirmation à chaque connexion, autorisations, appareils bloqués et journal des accès.'
        },
        { dt: 'De PC à PC', dd: "Enregistrement de la session, captures d'écran et ports réseau redirigés." },
        {
          dt: 'Reconnexion',
          dd: "Si le réseau tombe, la session reprend toute seule. Après un redémarrage, elle repart dès que l'application se rouvre sur le PC."
        },
        { dt: 'Sept langues', dd: 'Italien, anglais, espagnol, français, allemand, portugais et roumain.' }
      ]
    },
    novita: {
      titolo: 'Ce qui a changé',
      intro: 'La 2.4.0 réunit aussi trois versions de travail jamais publiées. Si vous venez de la 1.9.3, vous recevez tout en une seule mise à jour.',
      tutte: 'Liste complète sur GitHub (en italien)',
      versioni: [
        {
          v: '2.4.0',
          data: '26 décembre 2026',
          cose: [
            "Fiches d'entreprise avec contact, tarif, sites, temps des sessions et rapport à exporter.",
            'Tableau blanc, état du PC, fermeture des programmes, touches Windows et commandes enregistrées.',
            'Code en deux étapes, confirmation à chaque connexion, appareils bloqués, nouveau mot de passe après chaque session.',
            "Reconnexion automatique et pastilles allumé/éteint dans le carnet d'adresses.",
            'Corrigés : les ralentissements avec la fenêtre réduite et les fichiers lents en Wi-Fi instable.'
          ]
        },
        {
          v: '2.3.0',
          data: '25 décembre 2026, version de travail',
          cose: [
            'Sessions chiffrées.',
            "Fichiers et dossiers, chat, carnet d'adresses par site, affichage seul, écran privé, ligne de commande.",
            'Enregistrement, captures et ports réseau depuis le PC.',
            'AV1 ne reste plus à 0 fps et les touches de volume du téléphone fonctionnent.'
          ]
        },
        {
          v: '2.2.0',
          data: '25 décembre 2026, version de travail',
          cose: [
            'Connexion en 35 ms environ sur le réseau local et 0,8 s en passant par le serveur.',
            'Environ 59 fps en 1920×1080 avec 4 Mbps, mesurés entre deux programmes sur le même PC.',
            'Sept langues, interface revue et APK de 150 à 34 Mo.'
          ]
        },
        {
          v: '2.1.1',
          data: '19 décembre 2026, version de travail',
          cose: [
            "Sessions plus solides : la fermeture arrive des deux côtés et les demandes en double n'interrompent rien.",
            "Capture de l'écran même avec le Bureau à distance actif. Manette reliée au téléphone."
          ]
        },
        {
          v: '1.9.3',
          data: '17 décembre 2026',
          cose: [ 'Corrections de la vidéo, du décodeur du téléphone et du passage par le serveur.' ]
        },
        {
          v: '1.9.2',
          data: '15 décembre 2026',
          cose: [ 'Encodage avec les cartes graphiques NVIDIA, Intel et AMD.' ]
        }
      ]
    },
    limiti: {
      indice: 'Limites',
      titolo: "Ce qu'il ne fait pas",
      intro: "Contrairement à TeamViewer et AnyDesk, il n'y a pas de service géré : le serveur, c'est vous qui le lancez. Voici les limites de la 2.4.0.",
      voci: [
        {
          titolo: "Il n'a pas de signature officielle",
          testo: "L'APK utilise la clé de débogage et les programmes Windows ne sont pas signés. Au premier lancement, Android et Windows demandent une confirmation de plus."
        },
        {
          titolo: 'Windows et Android uniquement',
          testo: "Le PC à contrôler est sous Windows. Le contrôleur est Android ou un autre PC Windows. Il n'y a pas de version pour macOS, iOS ou Linux."
        },
        {
          titolo: "De l'extérieur, cela ne marche pas toujours",
          testo: "Si le fournisseur d'accès utilise le CGNAT, le port reste fermé. Il faut une IP publique, un serveur externe ou un VPN maillé."
        },
        {
          titolo: 'Il manque quelques fonctions',
          testo: "Pas d'appels vocaux, d'impression à distance ni de Ctrl+Alt+Suppr. L'écran de verrouillage de Windows ne peut pas être contrôlé."
        },
        {
          titolo: 'Il faut mettre à jour les deux côtés',
          testo: "Si un côté garde une ancienne version, la session n'est pas chiffrée et les fichiers, le chat et les outils n'apparaissent pas."
        },
        {
          titolo: 'Les essais ne couvrent pas tout',
          testo: "Le téléphone a été testé sur un émulateur. Le chiffrement utilise des algorithmes standard, mais aucun expert externe n'a vérifié le code."
        }
      ]
    },
    download: {
      indice: 'Téléchargement',
      titolo: 'Téléchargez la 2.4.0',
      intro: 'Publiée le 26 décembre 2026. Les fichiers sont sur GitHub Releases.',
      colFile: 'Fichier',
      colDimensione: 'Taille',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-2.4.0.exe',
          desc: "Windows 64 bits. Programme d'installation avec l'application PC et le serveur.",
          dim: '38,8 Mo'
        },
        {
          nome: 'InfinityRemote-PC-Portable-2.4.0.zip',
          desc: 'Windows 64 bits. Version portable, sans installation et sans serveur.',
          dim: '50,8 Mo'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.apk',
          desc: "Android 7.0 ou version ultérieure. S'installe par-dessus la version précédente.",
          dim: '36,0 Mo'
        },
        {
          nome: 'InfinityRemote-Telefono-2.4.0.zip',
          desc: "Le même APK dans un ZIP, pour l'envoyer par WhatsApp, qui n'ouvre pas les APK.",
          dim: '36,0 Mo'
        },
        {
          nome: 'InfinityRemote-Server-2.4.0.exe',
          desc: 'Windows 64 bits. Le serveur seul, pour le mettre sur un autre PC.',
          dim: '0,5 Mo'
        }
      ],
      dopo: "Après l'installation, démarrez d'abord Server Rendez-vous, puis InfinityRemote PC (Host) depuis le menu Démarrer. Windows demande l'autorisation pour le pare-feu : autorisez les connexions UDP entrantes sur le réseau privé.",
      impronteSummary: 'Vérifiez les fichiers : empreintes SHA-256',
      impronteCome: 'Dans PowerShell :',
      modelliTitolo: 'Modèles 3D dans Blender',
      modelliIntro: 'Les modèles de la scène sont faits dans Blender et exportés en GLB, le format que charge le site. Vous pouvez les télécharger et les ouvrir dans Blender : le projet contient les quatre modèles, les matériaux et les pièces nommées.',
      modelli: [
        { nome: 'host.glb', desc: 'PC Host : moniteur, clavier et souris.', dim: '134 KB' },
        {
          nome: 'controller-pc.glb',
          desc: 'PC contrôleur : ordinateur portable avec capot articulé.',
          dim: '86 KB'
        },
        { nome: 'telefono.glb', desc: 'Téléphone contrôleur avec support et base.', dim: '89 KB' },
        {
          nome: 'prisma.glb',
          desc: 'Serveur rendez-vous : prisme de verre avec arêtes lumineuses.',
          dim: '165 KB'
        },
        {
          nome: 'infinityremote-modelli.blend',
          desc: 'Projet Blender avec les quatre modèles et les matériaux.',
          dim: '287 KB'
        }
      ],
      copia: 'Copier l’empreinte',
      copiata: 'Copiée',
      trascina: 'Faites-le glisser pour le tourner',
      nomi: [ 'PC Host', 'Portable', 'Téléphone', 'Serveur' ]
    },
    domande: {
      indice: 'Questions',
      titolo: 'Questions fréquentes',
      voci: [
        {
          q: 'InfinityRemote est-il gratuit ?',
          a: "Oui. Pas de compte, d'abonnement ni d'achat. Les versions pour Windows et Android se téléchargent sur GitHub Releases."
        },
        {
          q: 'Faut-il un compte ?',
          a: "Non. Le PC affiche un ID à 9 chiffres et, si vous voulez, un mot de passe. Le téléphone s'y connecte avec ceux-ci."
        },
        {
          q: 'La connexion est-elle chiffrée ?',
          a: 'Oui, à partir de la 2.3.0, si les deux appareils sont à jour. Elle utilise X25519 et ChaCha20-Poly1305, avec de nouvelles clés à chaque session. Sans mot de passe, les deux écrans affichent un code à 6 chiffres à comparer.'
        },
        {
          q: 'Comment mettre à jour ?',
          a: 'Téléchargez les nouveaux fichiers et installez-les par-dessus ceux que vous avez, sur le PC et sur le téléphone. Inutile de désinstaller. Mettez aussi à jour le serveur pour voir quels appareils sont allumés.'
        },
        {
          q: "Peut-on l'utiliser depuis l'extérieur ?",
          a: "Oui, si le port UDP 21116 du PC est joignable depuis Internet. Avec l'option [[--upnp]], le serveur l'ouvre sur le routeur. Si le fournisseur d'accès utilise le CGNAT, cela ne fonctionne pas."
        },
        {
          q: 'Comment aider une autre personne ?',
          a: "Sur son PC, installez le programme d'installation, démarrez le serveur et l'application Host, puis relevez l'ID à 9 chiffres. Sur l'autre appareil, saisissez cet ID et connectez-vous."
        }
      ]
    },
    pie: {
      testo: 'InfinityRemote est un projet de {autore}. Le code est sur GitHub.',
      repository: 'Dépôt',
      release: 'Version',
      readme: 'README',
      problema: 'Signaler un problème',
      aggiornato: 'Site mis à jour le 26 décembre 2026.'
    },
    rete: {
      titolo: 'Essayez de couper la connexion',
      modi: 'Qui contrôle quoi',
      m: [ 'Téléphone → PC', 'PC → PC', 'PC → téléphone' ],
      taglia: 'Couper la connexion directe',
      ripristina: 'Rétablir la connexion',
      diretto: 'Connexion directe, en UDP',
      cerca: 'La liaison directe ne répond pas : {s} s (au ralenti)',
      relay: 'Le trafic passe par le serveur (relais KCP)',
      log: 'Le journal d’un essai réel'
    },
    lab: {
      video: {
        codec: 'Codec',
        nota: 'Chaque codec découpe l’image en blocs : petits là où il y a du détail, grands là où elle est uniforme. Ici, le calcul est simplifié.',
        max: 'Plus grand bloc',
        conta: 'Blocs dans cette image'
      },
      audio: {
        pc: 'PC',
        tel: 'Téléphone',
        ascolta: 'Écouter les 21 ms',
        nota: 'Deux coups : à gauche le PC, à droite le téléphone 21 millisecondes plus tard. On l’entend mieux au casque.'
      },
      mouse: {
        pad: 'Glissez ici : c’est le trackpad',
        clic: 'Clic',
        destro: 'Clic droit',
        zoom: 'Zoom',
        forma: 'Pointeur',
        forme: [ 'Flèche', 'Cercle', 'Viseur' ],
        misura: 'Taille',
        colore: 'Couleur',
        colori: [ 'Blanc', 'Citron vert', 'Corail', 'Bleu' ],
        scrivi: 'Écrivez avec le clavier du téléphone',
        testo: 'Bonjour du téléphone',
        appunti: 'Notes',
        menu: [ 'Ouvrir', 'Copier', 'Renommer' ]
      },
      accesso: {
        campo: 'Écrivez un mot d’essai',
        valore: 'infini',
        viaggia: 'Seule cette empreinte circule sur le réseau',
        nota: 'Votre navigateur la calcule maintenant et elle ne quitte pas cette page. N’utilisez pas un vrai mot de passe.'
      },
      fuori: {
        upnp: 'Option --upnp',
        cgnat: 'Le fournisseur utilise le CGNAT',
        internet: 'Internet',
        router: 'Routeur',
        pc: 'PC',
        chiusa: 'Port UDP 21116 fermé : on n’entre pas de l’extérieur.',
        aperta: 'Port UDP 21116 ouvert : le PC est joignable depuis Internet.',
        bloccata: 'Avec le CGNAT, le port reste fermé, même avec --upnp.'
      }
    },
    viaggio: {
      titolo: 'Dans la connexion',
      intro: 'Une image part du PC et traverse votre réseau. Suivez-la.',
      tappe: [
        [ 'VIDÉO', 'L’écran voyage en 1920×1080, en H.264, H.265, VP9 ou AV1.' ],
        [ 'AUDIO', 'Le son du PC arrive en AAC, avec environ 21 ms de latence.' ],
        [ 'CONTRÔLE', 'Les gestes, la souris et le clavier font le chemin inverse.' ]
      ],
      fine: [ 'Arrivée', 'Le bureau du PC est sur le téléphone.' ]
    }
  }
};
