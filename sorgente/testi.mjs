// Tutti i testi del sito, nelle quattro lingue. [[testo]] diventa <code>.
export default {
  it: {
    meta: {
      title: 'InfinityRemote – Controllo remoto PC gratuito per Windows e Android',
      description: 'Controlla un PC Windows da telefono Android o da un altro PC. Video, audio, mouse e tastiera sulla tua rete, senza account. Download gratuito per Windows e Android.'
    },
    nav: {
      salta: 'Salta al contenuto',
      marchioAria: "InfinityRemote, torna all'inizio",
      principale: 'Principale',
      comeFunziona: 'Come funziona',
      funzioni: 'Funzioni',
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
      occhielloBeta: 'beta · Windows + Android',
      titolo: 'Controlla un PC Windows dal telefono o da un altro PC.',
      lead: 'InfinityRemote porta lo schermo del PC sul telefono, con audio, mouse e tastiera. Il server che mette in contatto i due dispositivi lo avvii tu, sul tuo PC: il video viaggia sulla tua rete. Non serve un account.',
      btnWin: 'Scarica per Windows',
      btnWinSub: 'Setup 1.9.3 · 38,1 MB · 64 bit',
      btnAnd: 'Scarica per Android',
      btnAndSub: 'APK 1.9.3 · 150,5 MB · Android 7.0+',
      nota: "Versione beta. L'APK è firmato con la chiave di debug: va bene per provarlo, non per distribuirlo.",
      linkVersioni: 'Tutte le versioni',
      linkCodice: 'Codice su GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRETTO · LAN',
      logCaption: "Estratto dal log di una prova reale tra due PC del 19 dicembre 2026, fatta su una versione di lavoro più recente della 1.9.3 pubblicata. Gli ID sono abbreviati, il resto è riportato com'è.",
      invito: 'Muovi il dito o il mouse sulla scena: il cursore sul PC ti segue.'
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
      dopo: 'Dopo il contatto, video, audio e comandi passano direttamente tra i due dispositivi. Se il collegamento diretto non riesce entro circa 2,5 secondi, il server fa da tramite.'
    },
    funzioni: {
      indice: 'Funzioni',
      titolo: 'Che cosa fa',
      intro: 'Queste sono le funzioni della versione 1.9.3.',
      voci: [
        {
          dt: 'Video',
          dd: '1920×1080 con H.264, H.265, VP9 e AV1. La codifica usa la scheda video (AMD, NVIDIA, Intel) e passa al software se non è disponibile.'
        },
        { dt: 'Audio', dd: "L'audio di sistema del PC arriva sul telefono in AAC, con circa 21 ms di latenza." },
        {
          dt: 'Mouse e tastiera',
          dd: 'Touch oppure trackpad, clic destro, scorrimento e tastiera. Zoom con due dita fino a 4×. Il puntatore si regola per forma, misura e colore.'
        },
        {
          dt: 'Rete',
          dd: 'Collegamento diretto tra i due dispositivi, su UDP. Se non riesce, il traffico passa dal server (relay KCP).'
        },
        { dt: 'Tre collegamenti', dd: 'Telefono → PC, PC → PC e PC → telefono. Gli ultimi due sono in beta.' },
        {
          dt: 'Accesso',
          dd: "Ogni PC ha un ID di 9 cifre e può avere una password. Il controller invia solo l'impronta SHA-256 della password, non la password."
        },
        {
          dt: 'Fuori casa',
          dd: "Con l'opzione [[--upnp]] il server apre la porta UDP 21116 sul router (UPnP o NAT-PMP) e controlla di essere raggiungibile da Internet."
        }
      ]
    },
    limiti: {
      indice: 'Limiti',
      titolo: 'Che cosa non fa',
      intro: 'Rispetto a TeamViewer, AnyDesk e RustDesk ha meno funzioni e nessun servizio gestito: il server lo avvii tu. Ecco il resto.',
      voci: [
        {
          titolo: 'È una beta',
          testo: 'Le versioni pubblicate sono pre-release. Il collegamento telefono → PC è il più provato. PC → PC e PC → telefono sono ancora in prova.'
        },
        {
          titolo: "L'APK è firmato con la chiave di debug",
          testo: 'Va bene per le prove. Un APK con una chiave diversa non aggiorna quello già installato: Android chiede di disinstallare la versione precedente, che perde i dati.'
        },
        {
          titolo: 'Il traffico non è cifrato',
          testo: 'Video, audio e comandi viaggiano in chiaro. Usalo su reti di cui ti fidi. Per collegarti da fuori casa passa da una VPN.'
        },
        {
          titolo: 'Solo Windows e Android',
          testo: 'Il PC da controllare è Windows. Il controller è Android o un altro PC Windows. Non ci sono versioni per macOS, iOS o Linux.'
        },
        {
          titolo: 'Fuori casa non sempre funziona',
          testo: 'Se il provider usa CGNAT la porta resta chiusa. Servono un IP pubblico, un server esterno oppure una VPN mesh.'
        }
      ]
    },
    download: {
      indice: 'Download',
      titolo: 'Scarica la 1.9.3',
      intro: 'Beta pubblicata il 17 dicembre 2026. I file sono su GitHub Releases.',
      colFile: 'File',
      colDimensione: 'Dimensione',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-1.9.3.exe',
          desc: "Windows 64 bit. Installer con l'app PC Host e il server.",
          dim: '38,1 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-1.9.3.zip',
          desc: 'Windows 64 bit. Versione portatile, senza installazione e senza server.',
          dim: '50,0 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-1.9.3.apk',
          desc: 'Android 7.0 o successivo. Firmato con la chiave di debug.',
          dim: '150,5 MB'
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
        { nome: 'infinityremote-modelli.blend', desc: 'Progetto Blender con i quattro modelli e i materiali.', dim: '287 KB' }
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
      aggiornato: 'Sito aggiornato il 25 dicembre 2026.'
    },
    rete: {
      titolo: 'Prova a tagliare il collegamento',
      modi: 'Chi controlla che cosa',
      m: [ 'Telefono → PC', 'PC → PC', 'PC → telefono' ],
      beta: 'beta',
      taglia: 'Taglia il collegamento diretto',
      ripristina: 'Ripristina il collegamento',
      diretto: 'Collegamento diretto, su UDP',
      cerca: 'Il diretto non risponde: {s} s',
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
    },
    gioco: {
      titolo: 'Porta aperta',
      intro: 'Un minigioco. Sei il cursore: vola nel collegamento, passa dalle porte aperte e raccogli i pixel. Hai tre tentativi.',
      come: 'Sul telefono trascina il dito. Sul PC usa il mouse o le frecce.',
      gioca: 'Gioca',
      punti: 'Punti',
      record: 'Record',
      porte: 'Porte',
      vite: 'Tentativi',
      esci: 'Esci',
      suggerimento: 'Muoviti e passa dalle porte lime',
      fine: 'Porta chiusa',
      nuovo: 'Nuovo record!',
      ancora: 'Rigioca',
      torna: 'Torna al sito'
    }
  },
  en: {
    meta: {
      title: 'InfinityRemote – Free remote control for Windows and Android',
      description: 'Control a Windows PC from an Android phone or another PC. Video, audio, mouse and keyboard on your network, no account. Free download for Windows and Android.'
    },
    nav: {
      salta: 'Skip to content',
      marchioAria: 'InfinityRemote, back to top',
      principale: 'Main',
      comeFunziona: 'How it works',
      funzioni: 'Features',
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
      occhielloBeta: 'beta · Windows + Android',
      titolo: 'Control a Windows PC from your phone or from another PC.',
      lead: 'InfinityRemote brings the PC screen to your phone, with audio, mouse and keyboard. The server that connects the two devices runs on your own PC: video travels over your network. No account needed.',
      btnWin: 'Download for Windows',
      btnWinSub: 'Setup 1.9.3 · 38.1 MB · 64-bit',
      btnAnd: 'Download for Android',
      btnAndSub: 'APK 1.9.3 · 150.5 MB · Android 7.0+',
      nota: 'Beta version. The APK is signed with the debug key: fine for testing, not for distribution.',
      linkVersioni: 'All versions',
      linkCodice: 'Code on GitHub',
      logFile: 'controller.log',
      logPill: 'DIRECT P2P · LAN',
      logCaption: 'Excerpt from the log of a real test between two PCs on 19 December 2026, run on a work build newer than the published 1.9.3. IDs are shortened; the rest is shown as it is.',
      invito: 'Move your finger or mouse over the scene: the cursor on the PC follows you.'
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
      dopo: 'After contact, video, audio and commands go directly between the two devices. If the direct connection does not succeed within about 2.5 seconds, the server relays the traffic.'
    },
    funzioni: {
      indice: 'Features',
      titolo: 'What it does',
      intro: 'These are the features of version 1.9.3.',
      voci: [
        {
          dt: 'Video',
          dd: '1920×1080 with H.264, H.265, VP9 and AV1. Encoding uses the graphics card (AMD, NVIDIA, Intel) and falls back to software if unavailable.'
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
        { dt: 'Three connections', dd: 'Phone → PC, PC → PC and PC → phone. The last two are in beta.' },
        {
          dt: 'Access',
          dd: 'Each PC has a 9-digit ID and can have a password. The controller sends only the SHA-256 fingerprint of the password, not the password.'
        },
        {
          dt: 'Away from home',
          dd: 'With the [[--upnp]] option the server opens UDP port 21116 on the router (UPnP or NAT-PMP) and checks that it is reachable from the Internet.'
        }
      ]
    },
    limiti: {
      indice: 'Limits',
      titolo: 'What it does not do',
      intro: 'Compared with TeamViewer, AnyDesk and RustDesk it has fewer features and no managed service: you start the server yourself. Here is the rest.',
      voci: [
        {
          titolo: 'It is a beta',
          testo: 'Published versions are pre-release. Phone → PC is the most tested link. PC → PC and PC → phone are still being tested.'
        },
        {
          titolo: 'The APK is signed with the debug key',
          testo: 'It is fine for testing. An APK with a different key does not update the installed one: Android asks you to uninstall the previous version, which loses its data.'
        },
        {
          titolo: 'Traffic is not encrypted',
          testo: 'Video, audio and commands travel in clear text. Use it on networks you trust. To connect from outside, go through a VPN.'
        },
        {
          titolo: 'Windows and Android only',
          testo: 'The PC to control is Windows. The controller is Android or another Windows PC. There are no versions for macOS, iOS or Linux.'
        },
        {
          titolo: 'From outside it does not always work',
          testo: 'If your provider uses CGNAT the port stays closed. You need a public IP, an external server or a mesh VPN.'
        }
      ]
    },
    download: {
      indice: 'Download',
      titolo: 'Download 1.9.3',
      intro: 'Beta released on 17 December 2026. Files are on GitHub Releases.',
      colFile: 'File',
      colDimensione: 'Size',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-1.9.3.exe',
          desc: 'Windows 64-bit. Installer with the PC Host app and the server.',
          dim: '38.1 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-1.9.3.zip',
          desc: 'Windows 64-bit. Portable version, no installation and no server.',
          dim: '50.0 MB'
        },
        { nome: 'InfinityRemote-Telefono-1.9.3.apk', desc: 'Android 7.0 or later. Signed with the debug key.', dim: '150.5 MB' }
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
        { nome: 'infinityremote-modelli.blend', desc: 'Blender project with the four models and materials.', dim: '287 KB' }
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
      aggiornato: 'Site updated on 25 December 2026.'
    },
    rete: {
      titolo: 'Try cutting the connection',
      modi: 'What controls what',
      m: [ 'Phone → PC', 'PC → PC', 'PC → phone' ],
      beta: 'beta',
      taglia: 'Cut the direct connection',
      ripristina: 'Restore the connection',
      diretto: 'Direct connection, over UDP',
      cerca: 'Direct link not responding: {s} s',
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
    },
    gioco: {
      titolo: 'Open port',
      intro: 'A minigame. You are the cursor: fly along the connection, go through the open ports and collect the pixels. You have three tries.',
      come: 'On a phone, drag your finger. On a PC, use the mouse or the arrow keys.',
      gioca: 'Play',
      punti: 'Score',
      record: 'Best',
      porte: 'Ports',
      vite: 'Tries',
      esci: 'Exit',
      suggerimento: 'Move and go through the lime ports',
      fine: 'Port closed',
      nuovo: 'New best!',
      ancora: 'Play again',
      torna: 'Back to the site'
    }
  },
  es: {
    meta: {
      title: 'InfinityRemote – Control remoto de PC gratuito para Windows y Android',
      description: 'Controla un PC Windows desde un teléfono Android o desde otro PC. Vídeo, audio, ratón y teclado en tu red, sin cuenta. Descarga gratuita para Windows y Android.'
    },
    nav: {
      salta: 'Saltar al contenido',
      marchioAria: 'InfinityRemote, volver al inicio',
      principale: 'Principal',
      comeFunziona: 'Cómo funciona',
      funzioni: 'Funciones',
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
      occhielloBeta: 'beta · Windows + Android',
      titolo: 'Controla un PC Windows desde el teléfono o desde otro PC.',
      lead: 'InfinityRemote lleva la pantalla del PC al teléfono, con audio, ratón y teclado. El servidor que pone en contacto los dos dispositivos lo inicias tú, en tu PC: el vídeo viaja por tu red. No hace falta una cuenta.',
      btnWin: 'Descargar para Windows',
      btnWinSub: 'Instalador 1.9.3 · 38,1 MB · 64 bits',
      btnAnd: 'Descargar para Android',
      btnAndSub: 'APK 1.9.3 · 150,5 MB · Android 7.0+',
      nota: 'Versión beta. El APK está firmado con la clave de depuración: sirve para probarlo, no para distribuirlo.',
      linkVersioni: 'Todas las versiones',
      linkCodice: 'Código en GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRECTO · LAN',
      logCaption: 'Fragmento del registro de una prueba real entre dos PC del 19 de diciembre de 2026, hecha con una versión de trabajo más reciente que la 1.9.3 publicada. Los ID están abreviados; el resto se reproduce tal cual.',
      invito: 'Mueve el dedo o el ratón sobre la escena: el cursor del PC te sigue.'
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
      dopo: 'Tras el contacto, vídeo, audio y órdenes pasan directamente entre los dos dispositivos. Si la conexión directa no lo consigue en unos 2,5 segundos, el servidor hace de intermediario.'
    },
    funzioni: {
      indice: 'Funciones',
      titolo: 'Qué hace',
      intro: 'Estas son las funciones de la versión 1.9.3.',
      voci: [
        {
          dt: 'Vídeo',
          dd: '1920×1080 con H.264, H.265, VP9 y AV1. La codificación usa la tarjeta gráfica (AMD, NVIDIA, Intel) y pasa al software si no está disponible.'
        },
        { dt: 'Audio', dd: 'El audio del sistema del PC llega al teléfono en AAC, con unos 21 ms de latencia.' },
        {
          dt: 'Ratón y teclado',
          dd: 'Táctil o panel táctil, clic derecho, desplazamiento y teclado. Zoom con dos dedos hasta 4×. El puntero se ajusta en forma, tamaño y color.'
        },
        {
          dt: 'Red',
          dd: 'Conexión directa entre los dos dispositivos, por UDP. Si no funciona, el tráfico pasa por el servidor (retransmisión KCP).'
        },
        { dt: 'Tres conexiones', dd: 'Teléfono → PC, PC → PC y PC → teléfono. Las dos últimas están en beta.' },
        {
          dt: 'Acceso',
          dd: 'Cada PC tiene un ID de 9 cifras y puede tener contraseña. El controlador envía solo la huella SHA-256 de la contraseña, no la contraseña.'
        },
        {
          dt: 'Fuera de casa',
          dd: 'Con la opción [[--upnp]] el servidor abre el puerto UDP 21116 en el router (UPnP o NAT-PMP) y comprueba que es accesible desde Internet.'
        }
      ]
    },
    limiti: {
      indice: 'Límites',
      titolo: 'Qué no hace',
      intro: 'Frente a TeamViewer, AnyDesk y RustDesk tiene menos funciones y ningún servicio gestionado: el servidor lo inicias tú. Esto es lo demás.',
      voci: [
        {
          titolo: 'Es una beta',
          testo: 'Las versiones publicadas son preliminares. La conexión teléfono → PC es la más probada. PC → PC y PC → teléfono siguen en pruebas.'
        },
        {
          titolo: 'El APK está firmado con la clave de depuración',
          testo: 'Sirve para las pruebas. Un APK con una clave distinta no actualiza el instalado: Android pide desinstalar la versión anterior, que pierde los datos.'
        },
        {
          titolo: 'El tráfico no está cifrado',
          testo: 'Vídeo, audio y órdenes viajan en claro. Úsalo en redes de confianza. Para conectarte desde fuera, pasa por una VPN.'
        },
        {
          titolo: 'Solo Windows y Android',
          testo: 'El PC que se controla es Windows. El controlador es Android u otro PC Windows. No hay versiones para macOS, iOS ni Linux.'
        },
        {
          titolo: 'Fuera de casa no siempre funciona',
          testo: 'Si el proveedor usa CGNAT, el puerto queda cerrado. Hacen falta una IP pública, un servidor externo o una VPN de malla.'
        }
      ]
    },
    download: {
      indice: 'Descarga',
      titolo: 'Descarga la 1.9.3',
      intro: 'Beta publicada el 17 de diciembre de 2026. Los archivos están en GitHub Releases.',
      colFile: 'Archivo',
      colDimensione: 'Tamaño',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-1.9.3.exe',
          desc: 'Windows 64 bits. Instalador con la app PC Host y el servidor.',
          dim: '38,1 MB'
        },
        {
          nome: 'InfinityRemote-PC-Portable-1.9.3.zip',
          desc: 'Windows 64 bits. Versión portátil, sin instalación y sin servidor.',
          dim: '50,0 MB'
        },
        {
          nome: 'InfinityRemote-Telefono-1.9.3.apk',
          desc: 'Android 7.0 o posterior. Firmado con la clave de depuración.',
          dim: '150,5 MB'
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
        { nome: 'prisma.glb', desc: 'Servidor rendez-vous: prisma de vidrio con bordes luminosos.', dim: '165 KB' },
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
      aggiornato: 'Sitio actualizado el 25 de diciembre de 2026.'
    },
    rete: {
      titolo: 'Prueba a cortar la conexión',
      modi: 'Quién controla qué',
      m: [ 'Teléfono → PC', 'PC → PC', 'PC → teléfono' ],
      beta: 'beta',
      taglia: 'Corta la conexión directa',
      ripristina: 'Restablece la conexión',
      diretto: 'Conexión directa, por UDP',
      cerca: 'La directa no responde: {s} s',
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
    },
    gioco: {
      titolo: 'Puerto abierto',
      intro: 'Un minijuego. Eres el cursor: vuela por la conexión, pasa por los puertos abiertos y recoge los píxeles. Tienes tres intentos.',
      come: 'En el teléfono, arrastra el dedo. En el PC, usa el ratón o las flechas.',
      gioca: 'Jugar',
      punti: 'Puntos',
      record: 'Récord',
      porte: 'Puertos',
      vite: 'Intentos',
      esci: 'Salir',
      suggerimento: 'Muévete y pasa por los puertos lima',
      fine: 'Puerto cerrado',
      nuovo: '¡Nuevo récord!',
      ancora: 'Jugar otra vez',
      torna: 'Volver al sitio'
    }
  },
  fr: {
    meta: {
      title: 'InfinityRemote – Contrôle à distance de PC gratuit pour Windows et Android',
      description: 'Contrôlez un PC Windows depuis un téléphone Android ou un autre PC. Vidéo, audio, souris et clavier sur votre réseau, sans compte. Téléchargement gratuit pour Windows et Android.'
    },
    nav: {
      salta: 'Aller au contenu',
      marchioAria: 'InfinityRemote, revenir au début',
      principale: 'Principale',
      comeFunziona: 'Fonctionnement',
      funzioni: 'Fonctions',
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
      occhielloBeta: 'beta · Windows + Android',
      titolo: 'Contrôlez un PC Windows depuis le téléphone ou depuis un autre PC.',
      lead: "InfinityRemote affiche l'écran du PC sur le téléphone, avec l'audio, la souris et le clavier. Le serveur qui met les deux appareils en contact, c'est vous qui le lancez, sur votre PC : la vidéo passe par votre réseau. Aucun compte nécessaire.",
      btnWin: 'Télécharger pour Windows',
      btnWinSub: 'Installation 1.9.3 · 38,1 Mo · 64 bits',
      btnAnd: 'Télécharger pour Android',
      btnAndSub: 'APK 1.9.3 · 150,5 Mo · Android 7.0+',
      nota: "Version bêta. L'APK est signé avec la clé de débogage : convient pour les essais, pas pour la distribution.",
      linkVersioni: 'Toutes les versions',
      linkCodice: 'Code sur GitHub',
      logFile: 'controller.log',
      logPill: 'P2P DIRECT · LAN',
      logCaption: "Extrait du journal d'un essai réel entre deux PC du 19 décembre 2026, réalisé avec une version de travail plus récente que la 1.9.3 publiée. Les ID sont abrégés, le reste est reproduit tel quel.",
      invito: 'Passez le doigt ou la souris sur la scène : le curseur du PC vous suit.'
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
      dopo: "Après le contact, la vidéo, l'audio et les commandes passent directement entre les deux appareils. Si la connexion directe n'y arrive pas en 2,5 secondes environ, le serveur sert d'intermédiaire."
    },
    funzioni: {
      indice: 'Fonctions',
      titolo: "Ce qu'il fait",
      intro: 'Voici les fonctions de la version 1.9.3.',
      voci: [
        {
          dt: 'Vidéo',
          dd: "1920×1080 avec H.264, H.265, VP9 et AV1. L'encodage utilise la carte graphique (AMD, NVIDIA, Intel) et passe au logiciel si elle n'est pas disponible."
        },
        { dt: 'Audio', dd: "L'audio du système du PC arrive sur le téléphone en AAC, avec environ 21 ms de latence." },
        {
          dt: 'Souris et clavier',
          dd: 'Tactile ou pavé tactile, clic droit, défilement et clavier. Zoom à deux doigts jusqu’à 4×. Le pointeur se règle en forme, taille et couleur.'
        },
        {
          dt: 'Réseau',
          dd: 'Connexion directe entre les deux appareils, sur UDP. Si elle échoue, le trafic passe par le serveur (relais KCP).'
        },
        { dt: 'Trois connexions', dd: 'Téléphone → PC, PC → PC et PC → téléphone. Les deux dernières sont en bêta.' },
        {
          dt: 'Accès',
          dd: "Chaque PC a un ID à 9 chiffres et peut avoir un mot de passe. Le contrôleur envoie seulement l'empreinte SHA-256 du mot de passe, pas le mot de passe."
        },
        {
          dt: 'Hors de chez vous',
          dd: "Avec l'option [[--upnp]], le serveur ouvre le port UDP 21116 sur le routeur (UPnP ou NAT-PMP) et vérifie qu'il est joignable depuis Internet."
        }
      ]
    },
    limiti: {
      indice: 'Limites',
      titolo: "Ce qu'il ne fait pas",
      intro: "Par rapport à TeamViewer, AnyDesk et RustDesk, il a moins de fonctions et aucun service géré : le serveur, c'est vous qui le lancez. Voici le reste.",
      voci: [
        {
          titolo: "C'est une bêta",
          testo: 'Les versions publiées sont préliminaires. La liaison téléphone → PC est la plus testée. PC → PC et PC → téléphone sont encore à l’essai.'
        },
        {
          titolo: "L'APK est signé avec la clé de débogage",
          testo: 'Cela convient pour les essais. Un APK avec une autre clé ne met pas à jour celui déjà installé : Android demande de désinstaller la version précédente, qui perd ses données.'
        },
        {
          titolo: "Le trafic n'est pas chiffré",
          testo: "Vidéo, audio et commandes circulent en clair. Utilisez-le sur des réseaux de confiance. Pour vous connecter de l'extérieur, passez par un VPN."
        },
        {
          titolo: 'Windows et Android uniquement',
          testo: "Le PC à contrôler est sous Windows. Le contrôleur est Android ou un autre PC Windows. Il n'y a pas de version pour macOS, iOS ou Linux."
        },
        {
          titolo: "De l'extérieur, cela ne marche pas toujours",
          testo: "Si le fournisseur d'accès utilise le CGNAT, le port reste fermé. Il faut une IP publique, un serveur externe ou un VPN maillé."
        }
      ]
    },
    download: {
      indice: 'Téléchargement',
      titolo: 'Téléchargez la 1.9.3',
      intro: 'Bêta publiée le 17 décembre 2026. Les fichiers sont sur GitHub Releases.',
      colFile: 'Fichier',
      colDimensione: 'Taille',
      righe: [
        {
          nome: 'InfinityRemote-PC-Setup-1.9.3.exe',
          desc: "Windows 64 bits. Programme d'installation avec l'application PC Host et le serveur.",
          dim: '38,1 Mo'
        },
        {
          nome: 'InfinityRemote-PC-Portable-1.9.3.zip',
          desc: 'Windows 64 bits. Version portable, sans installation et sans serveur.',
          dim: '50,0 Mo'
        },
        {
          nome: 'InfinityRemote-Telefono-1.9.3.apk',
          desc: 'Android 7.0 ou version ultérieure. Signé avec la clé de débogage.',
          dim: '150,5 Mo'
        }
      ],
      dopo: "Après l'installation, démarrez d'abord Server Rendez-vous, puis InfinityRemote PC (Host) depuis le menu Démarrer. Windows demande l'autorisation pour le pare-feu : autorisez les connexions UDP entrantes sur le réseau privé.",
      impronteSummary: 'Vérifiez les fichiers : empreintes SHA-256',
      impronteCome: 'Dans PowerShell :',
      modelliTitolo: 'Modèles 3D dans Blender',
      modelliIntro: 'Les modèles de la scène sont faits dans Blender et exportés en GLB, le format que charge le site. Vous pouvez les télécharger et les ouvrir dans Blender : le projet contient les quatre modèles, les matériaux et les pièces nommées.',
      modelli: [
        { nome: 'host.glb', desc: 'PC Host : moniteur, clavier et souris.', dim: '134 KB' },
        { nome: 'controller-pc.glb', desc: 'PC contrôleur : ordinateur portable avec capot articulé.', dim: '86 KB' },
        { nome: 'telefono.glb', desc: 'Téléphone contrôleur avec support et base.', dim: '89 KB' },
        { nome: 'prisma.glb', desc: 'Serveur rendez-vous : prisme de verre avec arêtes lumineuses.', dim: '165 KB' },
        { nome: 'infinityremote-modelli.blend', desc: 'Projet Blender avec les quatre modèles et les matériaux.', dim: '287 KB' }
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
      aggiornato: 'Site mis à jour le 25 décembre 2026.'
    },
    rete: {
      titolo: 'Essayez de couper la connexion',
      modi: 'Qui contrôle quoi',
      m: [ 'Téléphone → PC', 'PC → PC', 'PC → téléphone' ],
      beta: 'bêta',
      taglia: 'Couper la connexion directe',
      ripristina: 'Rétablir la connexion',
      diretto: 'Connexion directe, en UDP',
      cerca: 'La liaison directe ne répond pas : {s} s',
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
    },
    gioco: {
      titolo: 'Port ouvert',
      intro: 'Un mini-jeu. Vous êtes le curseur : volez dans la connexion, passez par les ports ouverts et ramassez les pixels. Vous avez trois essais.',
      come: 'Sur téléphone, faites glisser le doigt. Sur PC, utilisez la souris ou les flèches.',
      gioca: 'Jouer',
      punti: 'Score',
      record: 'Record',
      porte: 'Ports',
      vite: 'Essais',
      esci: 'Quitter',
      suggerimento: 'Bougez et passez par les ports citron vert',
      fine: 'Port fermé',
      nuovo: 'Nouveau record !',
      ancora: 'Rejouer',
      torna: 'Retour au site'
    }
  }
};
