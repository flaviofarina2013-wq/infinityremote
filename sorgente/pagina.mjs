// Contenuto della pagina in una lingua. Lo usa sia build.mjs (HTML italiano già pronto
// per i motori di ricerca) sia il sito quando si cambia lingua.
import { CAPITOLI, DURATA } from './js/battito.js';
export const REPO = 'https://github.com/flaviofarina2013-wq/infinityremote';
export const RILASCI = REPO + '/releases';
export const VERSIONE = '2.4.0';
export const DL = RILASCI + `/download/v${VERSIONE}/`;
export const LINGUE = [['it', 'Italiano'], ['en', 'English'], ['es', 'Español'], ['fr', 'Français']];
export const IMPRONTE = [
  '17b01567c3747861a87bcf31a8de9c69181f5d0102fe5dd27e9a763d29d864bc',
  '2e637d4341e069ad4547b4aa7775e03ad309adf5a44e94826c8eac30a03e5a74',
  'feaf1db2422bfd40f264017bd3693c821af0447cdef7cb4873121a2e3bf36098',
  '596086dd188549f062225a1095fb09820b9f577ec46c2569f8970cbf6e2c99cd',
  '1baade73ff37fd4db14e1a058259fc3e4aff626405353332e08c2ba8ff2974d0',
];
const LOG = [
  ['21:44:30', 'Controller PC registrato! ID: <b>367 ••• 014</b>'],
  ['21:44:30', 'Invio ConnectReq verso <b>847 ••• 722</b>...'],
  ['21:44:30', 'PunchInit ricevuto da <b>847 ••• 722</b> (SessionId=6)'],
  ['21:44:30', '<em>Tunnel KCP P2P diretto (LAN)</em> con 192.168.1.60:61828'],
  ['21:44:30', 'Sessione stabilita: codec H.264 richiesto, video in arrivo'],
  ['21:44:30', 'Finestra video avviata. Premi Ctrl+Alt+Q per chiudere la sessione.'],
  ['21:45:04', 'Ctrl+Alt+Q: chiusura sessione richiesta.'],
  ['21:45:04', 'Sessione terminata.'],
];
const cod = s => s.replace(/\[\[(.+?)\]\]/g, '<code>$1</code>');
const tit = s => s.split(' ').map(p => `<span class="p"><span>${p}</span></span>`).join(' ');
const COPIONE = x => [[x.li, x.qui], [x.tre], [x.p1, x.p1b], [x.p2, x.p2b], [x.p3], [x.diretto, x.cifrato, x.mano], [x.tocchi, x.succede], [x.chiusa, x.server], [x.video, x.audio, x.file, x.chat, x.lavagna, x.gamepad, x.sedi, x.pcpc], [x.gratis]].map(v => v.join(' '));
export const copione = t => COPIONE(t.film.spot).map((r, i) => [t.film.capitoli[i], r]);
const giu = '<svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><path d="M7 1h2v8h2v2H9v2H7v-2H5V9h2zM3 7h2v2H3zm8 0h2v2h-2zM2 14h12v1.6H2z"/></svg>';

export function testata(t, lingua) {
  const voci = [['film', t.nav.comeFunziona], ['funzioni', t.nav.funzioni], ['novita', t.nav.novita], ['limiti', t.nav.limiti], ['download', t.nav.download], ['domande', t.nav.domande]];
  return `
<a class="salta" href="#contenuto">${t.nav.salta}</a>
<header class="testata">
  <a class="marchio" href="#inizio" aria-label="${t.nav.marchioAria}">
    <svg viewBox="0 0 32 32" aria-hidden="true"><path fill="var(--lime)" d="M0 4h4V0h24v4h4v24h-4v4H4v-4H0z"/><path fill="var(--inchiostro)" d="M11 6v19l4.2-3.8 3 6.4 2.6-1.3-3-6.3h5.7z"/></svg>
    <span>InfinityRemote</span>
  </a>
  <nav id="menu" aria-label="${t.nav.principale}">
    ${voci.map(([id, n]) => `<a href="#${id}">${n}</a>`).join('')}
    <a href="${REPO}">${t.nav.github}</a>
  </nav>
  <div class="lingue" id="lingue">
    <button type="button" id="lingua" aria-expanded="false" aria-controls="elenco-lingue" aria-label="${t.nav.lingua}: ${LINGUE.find(([i]) => i === lingua)[1]}"><b>${lingua.toUpperCase()}</b><svg viewBox="0 0 12 8" aria-hidden="true"><path d="M0 0h3v2h2v2h2V2h2V0h3v2h-2v2H8v2H7v2H5V6H4V4H2V2H0z"/></svg></button>
    <ul id="elenco-lingue">${LINGUE.map(([id, n]) => `<li><button type="button" lang="${id}" data-lingua="${id}"${id === lingua ? ' aria-current="true"' : ''}>${n}</button></li>`).join('')}</ul>
  </div>
  <button class="suono" id="suono" type="button" aria-pressed="false" aria-label="${t.nav.musica}" title="${t.nav.musica}"><i></i><i></i><i></i><i></i></button>
  <button class="apri-menu" type="button" aria-expanded="false" aria-controls="menu" data-apri="${t.nav.apri}" data-chiudi="${t.nav.chiudi}">${t.nav.apri}</button>
</header>`;
}

export function contenuto(t) {
  const f = t.funzioni.voci, l = t.lab, m = l.mouse;
  const lab = (n, corpo, demo, cl = '') => `
  <article class="lab ${cl}">
    <div class="lab-testo"><h3>${tit(f[n].dt)}</h3><p>${cod(f[n].dd)}</p>${corpo}</div>
    <div class="lab-demo">${demo}</div>
  </article>`;
  return `
<section id="inizio" class="eroe" data-campo="cobalto">
  <div class="zona zona-eroe" data-zona="eroe" aria-hidden="true"></div>
  <div class="eroe-testo">
    <div>
      <h1>${t.hero.titolo}</h1>
      <p class="guida">${t.hero.lead}</p>
    </div>
    <div class="eroe-azioni">
      <a class="tasto pieno" href="${DL}InfinityRemote-PC-Setup-${VERSIONE}.exe">${giu}<span><b>${t.hero.btnWin}</b><small>${t.hero.btnWinSub}</small></span></a>
      <a class="tasto" href="${DL}InfinityRemote-Telefono-${VERSIONE}.apk">${giu}<span><b>${t.hero.btnAnd}</b><small>${t.hero.btnAndSub}</small></span></a>
      <p class="nota">${t.hero.nota}</p>
    </div>
  </div>
  <p class="invito">${t.hero.invito}</p>
</section>

<section id="film" class="film" data-campo="cobalto" aria-labelledby="t-film">
  <div class="f-corsa"><div class="f-fermo">
    <header class="f-testa"><h2 id="t-film">${tit(t.film.titolo)}</h2><p>${t.film.intro}</p></header>
    <div class="f-quadro" data-stato="play">
      <i class="f-attesa" aria-hidden="true"></i>
      <div class="f-comandi">
        <button type="button" class="f-play" aria-label="${t.film.play}" data-play="${t.film.play}" data-pausa="${t.film.pausa}" data-rivedi="${t.film.rivedi}"><svg viewBox="0 0 16 16" aria-hidden="true"><path class="i-play" d="M4 2h2v2h2v2h2v1h2v2h-2v1H8v2H6v2H4z"/><path class="i-pausa" d="M3 2h4v12H3zM9 2h4v12H9z"/></svg></button>
        <div class="f-linea"><input class="f-tempo" type="range" min="0" max="${DURATA.toFixed(1)}" step="0.1" value="0" aria-label="${t.film.tempo}"><ol class="f-capitoli" aria-hidden="true">${CAPITOLI.map((c, i) => `<li data-t="${c}" style="--t:${(c / DURATA).toFixed(4)}"><span class="nascosto">${t.film.capitoli[i]}</span></li>`).join('')}</ol></div>
        <button type="button" class="f-audio" aria-pressed="false" aria-label="${t.film.audio}"><svg viewBox="0 0 16 16" aria-hidden="true"><path d="M1 5h3l1-1h1V3h1V2h2v12H7v-1H6v-1H5l-1-1H1z"/><path class="i-onde" d="M11 5h1v1h1v4h-1v1h-1zM13 3h1v1h1v8h-1v1h-1v-2h1V5h-1z"/></svg></button>
        <button type="button" class="f-pieno" aria-pressed="false" aria-label="${t.film.pieno}"><svg viewBox="0 0 16 16" aria-hidden="true"><path d="M1 1h5v2H3v3H1zM10 1h5v5h-2V3h-3zM1 10h2v3h3v2H1zM13 10h2v5h-5v-2h3z"/></svg></button>
      </div>
      <button type="button" class="tasto pieno f-guarda"><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><path d="M1 5h3l1-1h1V3h1V2h2v12H7v-1H6v-1H5l-1-1H1zM11 5h1v1h1v4h-1v1h-1zM13 3h1v1h1v8h-1v1h-1v-2h1V5h-1z"/></svg><b>${t.film.guarda}</b></button>
      <div class="f-fine" inert>
        <a class="tasto pieno" href="${DL}InfinityRemote-PC-Setup-${VERSIONE}.exe">${giu}<b>${t.hero.btnWin}</b></a>
        <a class="tasto" href="${DL}InfinityRemote-Telefono-${VERSIONE}.apk">${giu}<b>${t.hero.btnAnd}</b></a>
        <button type="button" class="tasto f-rivedi"><b>${t.film.rivedi}</b></button>
      </div>
    </div>
  </div></div>
  <details class="f-copione"><summary>${t.film.copione}</summary><dl>${copione(t).map(([c, r]) => `<div><dt>${c}</dt><dd>${r}</dd></div>`).join('')}</dl></details>
</section>

<section id="come-funziona" class="palco" data-campo="cobalto" aria-labelledby="t-come">
  <div class="fermo">
    <div class="zona zona-passi" data-zona="passi" aria-hidden="true"></div>
    <div class="passi">
      <div class="passo attivo" data-passo="0"><h2 id="t-come">${tit(t.come.titolo)}</h2><p>${t.come.intro}</p></div>
      <ol>
        ${t.come.passi.map((p, i) => `<li class="passo" data-passo="${i + 1}"><b class="numero" aria-hidden="true">${i + 1}</b><h3>${p.titolo}</h3><p>${p.testo}</p><p class="dove">${p.dove}</p></li>`).join('')}
      </ol>
      <div class="tacche" aria-hidden="true"><i></i><i></i><i></i></div>
    </div>
  </div>
</section>

<section id="viaggio" class="viaggio" data-campo="cobalto" aria-labelledby="t-via">
  <div class="fermo">
    <div class="zona zona-viaggio" data-zona="viaggio" aria-hidden="true"></div>
    <div class="banda su" aria-hidden="true"></div>
    <div class="banda giu">
      <div class="scritta attiva"><h2 id="t-via">${t.viaggio.titolo}</h2><p>${t.viaggio.intro}</p></div>
      ${[...t.viaggio.tappe, t.viaggio.fine].map(([a, b]) => `<div class="scritta"><h3>${a[0] + a.slice(1).toLowerCase()}</h3><p>${b}</p></div>`).join('')}
    </div>
  </div>
</section>

<section id="rete" class="rete" data-campo="cobalto" aria-labelledby="t-rete">
  <div class="rete-in">
    <div class="rete-testo">
      <h2 id="t-rete">${tit(t.rete.titolo)}</h2>
      <p>${t.come.dopo}</p>
      <fieldset class="scelta" id="modi"><legend>${t.rete.modi}</legend>
        ${t.rete.m.map((n, i) => `<label><input type="radio" name="modo" value="${i}"${i ? '' : ' checked'}><span>${n}</span></label>`).join('')}
      </fieldset>
      <button class="tasto pieno" id="taglia" type="button" data-taglia="${t.rete.taglia}" data-ripristina="${t.rete.ripristina}">${t.rete.taglia}</button>
      <p class="stato" id="stato-rete" role="status">${t.rete.diretto}</p>
    </div>
    <div class="zona zona-rete" data-zona="rete" aria-hidden="true"></div>
  </div>
  <figure class="log">
    <figcaption><h3>${t.rete.log}</h3><p>${t.hero.logCaption}</p></figcaption>
    <pre tabindex="0" aria-label="${t.hero.logFile}"><code>${LOG.map(([o, r]) => `<span class="riga"><i>${o}</i> ${r}</span>`).join('\n')}</code></pre>
  </figure>
</section>

<section id="funzioni" class="funzioni" data-campo="notte" aria-labelledby="t-fun">
  <header class="capo"><h2 id="t-fun">${tit(t.funzioni.titolo)}</h2><p>${t.funzioni.intro}</p></header>
  ${lab(2, '', `
    <div class="remoto">
      <div class="schermo" id="schermo-pc"><div class="mondo">
        <canvas width="960" height="540" aria-hidden="true"></canvas>
        <div class="appunti"><b>${m.appunti}</b><p id="eco">${m.testo}</p></div>
        <ul class="menu-destro" hidden>${m.menu.map(x => `<li>${x}</li>`).join('')}</ul>
        <i class="cursore" data-forma="0"></i></div></div>
      <div class="telecomando">
        <div class="pad" id="pad" tabindex="0" role="application" aria-label="${m.pad}"><span>${m.pad}</span></div>
        <div class="tastini"><button type="button" id="clic">${m.clic}</button><button type="button" id="destro">${m.destro}</button></div>
        <label class="campo"><span>${m.scrivi}</span><input id="scrivi" type="text" maxlength="60" autocomplete="off" value="${m.testo}"></label>
      </div>
    </div>
    <div class="comandi">
      <label class="corsa"><span>${m.zoom} <output id="zoom-v">1×</output></span><input id="zoom" type="range" min="1" max="4" step="0.1" value="1"></label>
      <label class="corsa"><span>${m.misura}</span><input id="misura" type="range" min="0.7" max="2.4" step="0.1" value="1.2"></label>
      <fieldset class="scelta"><legend>${m.forma}</legend>${m.forme.map((n, i) => `<label><input type="radio" name="forma" value="${i}"${i ? '' : ' checked'}><span>${n}</span></label>`).join('')}</fieldset>
      <fieldset class="scelta tinte"><legend>${m.colore}</legend>${m.colori.map((n, i) => `<label><input type="radio" name="tinta" value="${i}"${i ? '' : ' checked'}><span><i></i><span class="nascosto">${n}</span></span></label>`).join('')}</fieldset>
    </div>`, 'largo')}
  ${lab(0, `
    <fieldset class="scelta" id="codec"><legend>${l.video.codec}</legend>${['H.264', 'H.265', 'VP9', 'AV1'].map((n, i) => `<label><input type="radio" name="codec" value="${i}"${i ? '' : ' checked'}><span>${n}</span></label>`).join('')}</fieldset>
    <dl class="cifre"><div><dt>${l.video.max}</dt><dd id="blocco-max">16 × 16 px</dd></div><div><dt>${l.video.conta}</dt><dd id="blocco-n">–</dd></div></dl>
    <p class="nota">${l.video.nota}</p>`, `<canvas id="blocchi" width="960" height="540" aria-hidden="true"></canvas>`)}
  ${lab(1, `<button class="tasto" id="ascolta" type="button">${l.audio.ascolta}</button><p class="nota">${l.audio.nota}</p>`,
    `<div class="onde"><span>${l.audio.pc}</span><canvas id="onde" aria-hidden="true"></canvas><span>${l.audio.tel}</span></div>`, 'giro')}
  ${lab(5, `<label class="campo"><span>${l.accesso.campo}</span><input id="parola" type="text" maxlength="40" autocomplete="off" autocapitalize="off" spellcheck="false" value="${l.accesso.valore}"></label><p class="nota">${l.accesso.nota}</p>`,
    `<div class="impronta"><p>${l.accesso.viaggia}</p><div id="griglia" aria-hidden="true">${'<i></i>'.repeat(64)}</div><output id="sha" for="parola"></output></div>`)}
  ${lab(6, `<div class="leve"><label><input type="checkbox" id="upnp"><span></span>${l.fuori.upnp}</label><label><input type="checkbox" id="cgnat"><span></span>${l.fuori.cgnat}</label></div>
    <p class="stato" id="stato-porta" role="status">${l.fuori.chiusa}</p>`,
    `<div class="porta" id="porta" data-stato="chiusa"><canvas aria-hidden="true"></canvas><span>${l.fuori.internet}</span><span>${l.fuori.router}<br>UDP 21116</span><span>${l.fuori.pc}</span></div>`, 'giro')}
  <div class="altro"><div class="altro-fermo"><h3>${tit(t.funzioni.altroTitolo)}</h3>
    <dl class="pellicola">${t.funzioni.altro.map((v, i) => `<div data-scena="${i}"><dt>${v.dt}</dt><dd>${v.dd}</dd></div>`).join('')}</dl></div></div>
</section>

<section id="novita" class="novita" data-campo="cobalto" aria-labelledby="t-nov">
  <header class="capo"><h2 id="t-nov">${tit(t.novita.titolo)}</h2><p>${t.novita.intro}</p></header>
  <div class="rullo" aria-hidden="true"></div>
  <ol>${t.novita.versioni.map(v => `<li><div><h3>${v.v}</h3><p>${v.data}</p></div><ul>${v.cose.map(c => `<li>${c}</li>`).join('')}</ul></li>`).join('')}</ol>
  <p><a href="${REPO}/blob/main/CHANGELOG.md">${t.novita.tutte}</a></p>
</section>

<section id="limiti" class="limiti" data-campo="lime" aria-labelledby="t-lim">
  <div class="duo"><header><h2 id="t-lim">${tit(t.limiti.titolo)}</h2><p>${t.limiti.intro}</p></header><div class="zona zona-limiti" data-zona="limiti" aria-hidden="true"></div></div>
  <ul>${t.limiti.voci.map(v => `<li><h3>${tit(v.titolo)}</h3><p>${v.testo}</p></li>`).join('')}</ul>
</section>

<section id="download" class="scarica" data-campo="cobalto" aria-labelledby="t-dl">
  <div class="duo"><header><h2 id="t-dl">${tit(t.download.titolo)}</h2><p>${t.download.intro}</p></header><div class="zona zona-scarica" data-zona="scarica" aria-hidden="true"></div></div>
  <ul class="file">${t.download.righe.map((r, i) => `<li>
    <a href="${DL}${r.nome}"><strong>${['Windows', 'Windows portable', 'Android', 'Android ZIP', 'Server'][i]}</strong><span class="nome">${r.nome}</span><span class="desc">${r.desc}</span><span class="dim">${r.dim}</span>${giu}</a></li>`).join('')}</ul>
  <div class="dopo"><p>${t.download.dopo}</p>
  <details><summary>${t.download.impronteSummary}</summary>
    <dl class="impronte">${t.download.righe.map((r, i) => `<div><dt>${r.nome}</dt><dd>${IMPRONTE[i]}</dd><button type="button" class="copia" data-copia="${IMPRONTE[i]}" data-fatto="${t.download.copiata}">${t.download.copia}</button></div>`).join('')}</dl>
    <p>${t.download.impronteCome} <code>Get-FileHash .\\InfinityRemote-PC-Setup-${VERSIONE}.exe -Algorithm SHA256</code></p>
  </details>
  <p><a href="${RILASCI}">${t.hero.linkVersioni}</a></p></div>
</section>

<section id="modelli" class="modelli" data-campo="notte" aria-labelledby="t-mod">
  <div class="modelli-in">
    <div class="zona zona-modelli" data-zona="modelli" id="gira"><p class="invito">${t.download.trascina}</p></div>
    <div class="modelli-testo">
      <h2 id="t-mod">${tit(t.download.modelliTitolo)}</h2>
      <p>${t.download.modelliIntro}</p>
      <fieldset class="scelta" id="scegli-modello"><legend class="nascosto">${t.download.modelliTitolo}</legend>${t.download.nomi.map((n, i) => `<label><input type="radio" name="modello" value="${i}"${i ? '' : ' checked'}><span>${n}</span></label>`).join('')}</fieldset>
      <ul class="elenco">${t.download.modelli.map(r => `<li><a href="modelli/${r.nome}" download>${r.nome}</a><span>${r.desc}</span><span class="dim">${r.dim}</span></li>`).join('')}</ul>
    </div>
  </div>
</section>

<section id="domande" class="domande" data-campo="notte" aria-labelledby="t-dom">
  <div class="dom-testa"><h2 id="t-dom">${tit(t.domande.titolo)}</h2><div class="zona zona-domande" data-zona="domande" aria-hidden="true"></div></div>
  <div>${t.domande.voci.map(v => `<details name="domande"><summary>${v.q}</summary><p>${cod(v.a)}</p></details>`).join('')}</div>
</section>`;
}

export function piede(t) {
  return `
<footer class="piede" data-campo="cobalto">
  <div class="zona zona-piede" data-zona="piede" aria-hidden="true"></div>
  <div class="piede-in">
    <p>${t.pie.testo.replace('{autore}', '<a href="https://github.com/flaviofarina2013-wq">flaviofarina2013-wq</a>')}<br>${t.pie.aggiornato}</p>
    <p class="link"><a href="${REPO}">${t.pie.repository}</a><a href="${RILASCI}">${t.pie.release}</a><a href="${REPO}#readme">${t.pie.readme}</a><a href="${REPO}/issues">${t.pie.problema}</a><a href="#inizio">${t.nav.su}</a></p>
  </div>
</footer>`;
}
