// File di solo testo per gli LLM, scritti dagli stessi testi del sito: così restano sempre allineati.
// llms.txt è l'indice (formato llmstxt.org), llms-full*.txt sono i contenuti completi in ogni lingua.
import fs from 'node:fs'; import path from 'node:path'; import testi from './testi.mjs'; import { REPO, RILASCI, DL, VERSIONE, IMPRONTE, LINGUE, copione } from './pagina.mjs';
const SITO = 'https://flaviofarina2013-wq.github.io/infinityremote/', cod = s => s.replace(/\[\[(.+?)\]\]/g, '`$1`').replace(/<[^>]+>/g, '');
const T = {
  it: { full: 'testo completo del sito', fonte: 'Sito', repo: 'Codice', rel: 'Versioni', leggi: 'Come leggere il sito', leggiT: 'Il sito è una pagina sola, pubblica, senza accesso, senza captcha e senza cookie banner. Il testo italiano è già nell’HTML e si legge anche senza JavaScript. La scena 3D, le animazioni e la musica sono decorativi: tutte le informazioni sono anche in questo file.', demo: 'Prove interattive nella pagina', altre: 'Altre lingue', imp: 'SHA-256' },
  en: { full: 'full text of the site', fonte: 'Site', repo: 'Code', rel: 'Releases', leggi: 'How to read the site', leggiT: 'The site is a single public page with no login, no captcha and no cookie banner. The Italian text is already in the HTML and can be read without JavaScript; the other languages need JavaScript in the page, so use these text files. The 3D scene, animations and music are decorative: all the information is also in this file.', demo: 'Interactive demos on the page', altre: 'Other languages', imp: 'SHA-256' },
  es: { full: 'texto completo del sitio', fonte: 'Sitio', repo: 'Código', rel: 'Versiones', leggi: 'Cómo leer el sitio', leggiT: 'El sitio es una sola página pública, sin inicio de sesión, sin captcha y sin aviso de cookies. El texto en italiano ya está en el HTML y se lee sin JavaScript; los demás idiomas necesitan JavaScript en la página, así que usa estos archivos de texto. La escena 3D, las animaciones y la música son decorativos: toda la información está también en este archivo.', demo: 'Pruebas interactivas en la página', altre: 'Otros idiomas', imp: 'SHA-256' },
  fr: { full: 'texte complet du site', fonte: 'Site', repo: 'Code', rel: 'Versions', leggi: 'Comment lire le site', leggiT: 'Le site est une seule page publique, sans connexion, sans captcha et sans bandeau de cookies. Le texte italien est déjà dans le HTML et se lit sans JavaScript ; les autres langues ont besoin de JavaScript dans la page, utilisez donc ces fichiers texte. La scène 3D, les animations et la musique sont décoratifs : toutes les informations sont aussi dans ce fichier.', demo: 'Essais interactifs dans la page', altre: 'Autres langues', imp: 'SHA-256' },
};
const nomeFile = l => l === 'it' ? 'llms-full.txt' : `llms-full.${l}.txt`;
/* Dettagli pratici presi dal README del progetto (solo in italiano) */
const TECNICA = `## Componenti
- Server Rendez-vous (\`rendezvous_server\`, Rust): segnalazione UDP sulla porta 21116, hole punching, relay KCP.
- App PC Host (\`pc_host_app\`, Flutter per Windows): cattura schermo, codifica video, cattura audio di sistema, comandi di mouse e tastiera. Può anche controllare altri dispositivi.
- App Telefono (\`mobile_controller_app\`, Flutter per Android): decodifica video e audio, invio dei comandi. In modalità "Telefono host" si fa controllare.
- Protocollo binario: descritto in ${REPO}/blob/main/PROTOCOL.md

## Se qualcosa non funziona
- "Server Rendez-Vous non raggiungibile": il server è spento, il firewall blocca UDP 21116 oppure il telefono è su un'altra rete. Avvia \`rendezvous_server.exe\`, consenti UDP 21116 e inserisci a mano l'IP LAN del PC.
- "Il PC Host risulta offline": l'app sul PC è chiusa o l'ID è sbagliato. Controlla l'ID di 9 cifre.
- "Password errata": usa la password impostata sul PC.
- Connesso ma video nero: premi l'icona keyframe nella schermata di sessione.
- L'APK non si installa (\`INSTALL_FAILED_UPDATE_INCOMPATIBLE\`): è firmato con una chiave diversa da quello già installato. Disinstallare la vecchia app cancella i suoi dati locali.

## Opzioni del server
- Senza opzioni: solo rete locale, non contatta il router.
- \`--upnp\`: apre la porta sul router (UPnP-IGD, poi NAT-PMP/PCP) e verifica con STUN se il PC è raggiungibile da Internet.
- \`--no-upnp\`: non apre la porta.
- \`--external-port <P>\`: porta pubblica diversa da quella di ascolto.
- \`--upnp-lease <SEC>\`: durata dell'apertura, predefinita 3600 secondi, minima 60.
- \`--gateway <IP>\`: gateway esplicito per NAT-PMP.
`;
function completo(l) {
  const t = testi[l], x = T[l], d = t.download, r = [];
  const p = (...a) => r.push(...a, '');
  p(`# InfinityRemote (Controllo Remoto): ${x.full}`, '', `> ${t.hero.titolo} ${t.hero.lead}`);
  p(`- ${x.fonte}: ${SITO}${l === 'it' ? '' : '?lang=' + l}`, `- ${x.repo}: ${REPO}`, `- ${x.rel}: ${RILASCI}`, `- ${t.pie.aggiornato}`, `- ${x.altre}: ${LINGUE.filter(([i]) => i !== l).map(([i, n]) => `[${n}](${SITO}${nomeFile(i)})`).join(', ')}`);
  p(t.hero.nota);
  p(`## ${t.nav.comeFunziona}`, '', `${t.come.titolo}. ${t.come.intro}`, '', ...t.come.passi.map((q, i) => `${i + 1}. ${q.titolo}: ${q.testo} (${q.dove})`), '', t.come.dopo);
  p(`## ${t.film.titolo}`, '', t.film.intro, '', ...copione(t).map(([c, r]) => `- ${c}: ${r}`));
  p(`## ${t.funzioni.titolo}`, '', t.funzioni.intro, '', ...[...t.funzioni.voci, ...t.funzioni.altro].map(v => `- ${v.dt}: ${cod(v.dd)}`));
  p(`## ${t.novita.titolo}`, '', t.novita.intro, '', ...t.novita.versioni.flatMap(v => [`### ${v.v} (${v.data})`, '', ...v.cose.map(c => `- ${c}`), '']).slice(0, -1));
  p(`## ${t.limiti.titolo}`, '', t.limiti.intro, '', ...t.limiti.voci.map(v => `- ${v.titolo}: ${cod(v.testo)}`));
  p(`## ${d.titolo}`, '', d.intro, '', ...d.righe.map((q, i) => `- [${q.nome}](${DL}${q.nome}) (${q.dim}): ${q.desc} ${x.imp}: \`${IMPRONTE[i]}\``), '', d.dopo);
  p(`## ${t.domande.titolo}`, '', ...t.domande.voci.flatMap(v => [`### ${v.q}`, '', cod(v.a), '']).slice(0, -1));
  if (l === 'it') r.push(TECNICA);
  p(`## ${x.leggi}`, '', x.leggiT);
  p(`## ${x.demo}`, '', `- ${t.rete.titolo}: ${t.rete.m.join('; ')}. ${t.rete.diretto} / ${t.rete.relay}.`, `- Video: ${t.lab.video.nota}`, `- Audio: ${t.lab.audio.nota}`, `- SHA-256: ${t.lab.accesso.viaggia}. ${t.lab.accesso.nota}`, `- ${t.viaggio.titolo}: ${t.viaggio.intro}`);
  p(`## ${d.modelliTitolo}`, '', d.modelliIntro, '', ...d.modelli.map(q => `- [${q.nome}](${SITO}modelli/${q.nome}) (${q.dim}): ${q.desc}`));
  return r.join('\n').replace(/\n{3,}/g, '\n\n').trimEnd() + '\n';
}
const indice = () => `# InfinityRemote (Controllo Remoto)

> InfinityRemote, chiamato anche Controllo Remoto, è un programma gratuito per controllare un PC Windows da un telefono Android o da un altro PC, con video, audio, file, mouse e tastiera. Il collegamento è cifrato. Funziona sulla rete locale e, aprendo la porta UDP 21116, anche da fuori casa. Il server lo avvia l'utente sul proprio PC e non serve un account.

- Ultima versione: ${VERSIONE}, pubblicata il 26 dicembre 2026
- Piattaforme: Windows 64 bit e Android 7.0 o successivo. Non ci sono versioni per macOS, iOS o Linux
- Prezzo: gratuito, senza account, abbonamenti o acquisti
- Video: 1920×1080 con H.264, H.265, VP9 e AV1. Audio del PC in AAC, circa 21 ms di latenza
- Rete: collegamento diretto su UDP; se non riesce, passa dal server (relay KCP)
- Collegamenti: telefono → PC, PC → PC e PC → telefono
- Sicurezza: sessioni cifrate (X25519, ChaCha20-Poly1305) se tutti e due i dispositivi hanno la 2.4.0; password, codice in due passaggi, conferma a ogni connessione
- Funzioni: file e cartelle, chat, lavagna, rubrica per aziende e sedi, stato del PC, riga di comando, registrazione dal PC
- Limiti: APK con chiave di debug e programmi Windows non firmati; niente chiamate vocali, stampa remota e Ctrl+Alt+Canc; nessun servizio gestito
- Lingue del sito: italiano, inglese, spagnolo e francese
- Accesso: i testi qui sotto sono pubblici, senza login né captcha
- Parole chiave: controllo remoto, desktop remoto, accesso remoto, assistenza remota, PC da telefono, Android, Windows, LAN, P2P, relay KCP, alternativa gratuita a TeamViewer, AnyDesk e RustDesk

## Contenuto completo
${LINGUE.map(([l, n]) => `- [${n}](${SITO}${nomeFile(l)}): ${T[l].full}`).join('\n')}

## Progetto
- [README](https://raw.githubusercontent.com/flaviofarina2013-wq/infinityremote/main/README.md): installazione, uso, diagnostica e compilazione
- [Novità](https://raw.githubusercontent.com/flaviofarina2013-wq/infinityremote/main/CHANGELOG.md): che cosa è cambiato in ogni versione
- [Protocollo](https://raw.githubusercontent.com/flaviofarina2013-wq/infinityremote/main/PROTOCOL.md): formato dei pacchetti
- [Repository](${REPO}): codice del server, dell'app PC e dell'app Telefono
- [Versioni](${RILASCI}): file da scaricare
- [Segnalazioni](${REPO}/issues): problemi e richieste

## Optional
- [Pagina del sito](${SITO}): versione con scena 3D, spot animato e prove interattive
- [Sorgenti del sito](${REPO}/tree/gh-pages/sorgente): testi, stile e codice della pagina
- [Progetto Blender](${SITO}modelli/infinityremote-modelli.blend): i quattro modelli 3D
`;
export function scriviLLM(fuori) { fs.writeFileSync(path.join(fuori, 'llms.txt'), indice()); for (const [l] of LINGUE) fs.writeFileSync(path.join(fuori, nomeFile(l)), completo(l)); }
