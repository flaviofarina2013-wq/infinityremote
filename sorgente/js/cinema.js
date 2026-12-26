// Il lettore dello spot: parte da solo senza audio quando entra in vista, si ferma quando esce,
// e abbassa la risoluzione da solo se la scheda grafica non tiene il passo.
import { creaFilm, DURATA } from './film.js';
import { carica } from './colonna.js';
import { CARTA } from './battito.js';

const $ = (s, r = document) => r.querySelector(s), min = Math.min, max = Math.max;
export async function creaCinema({ calmo, testi, connetti, musica }) {
  const mobile = matchMedia('(pointer:coarse)').matches || innerWidth < 760, cv = document.createElement('canvas'); cv.setAttribute('aria-hidden', 'true');
  const film = await creaFilm({ cv, testi, connetti, mobile });
  let sez, quadro, abo = null, t = 0, gira = false, finito = false, voluta = null, vista = false, prec = 0, coda = 0, mis = '', q = mobile ? .8 : 1, disegnato = -1, W = 2, H = 2;
  let ac = null, vol = null, src = null, nastro = null, incide = null, suona = false, t0 = 0, sveglio = 0, trascina = false, fissa = calmo;
  const colonna = () => incide ??= carica().then(b => { nastro = b; if (gira && suona) avviaAudio(); return b; }).catch(e => { console.warn('Audio dello spot non disponibile:', e); });
  function fermaAudio() { if (!src) return; const s = src; src = null; vol.gain.cancelScheduledValues(ac.currentTime); vol.gain.setTargetAtTime(0, ac.currentTime, .025); s.stop(ac.currentTime + .15); }
  function avviaAudio() { if (!suona || !nastro) return; if (src) { src.stop(); src = null; } src = ac.createBufferSource(); src.buffer = nastro; const via = ac.currentTime + .08; vol = ac.createGain(); vol.gain.setValueAtTime(0, via); vol.gain.linearRampToValueAtTime(.95, via + .02); src.connect(vol).connect(ac.destination); src.start(via, min(t, nastro.duration - .01)); t0 = via - t; }
  function audio(v) { if (v) { try { ac ??= new (window.AudioContext || window.webkitAudioContext)(); ac.resume(); } catch { return; } } suona = v; musica(!!(v && gira)); if (!v) fermaAudio(); else { colonna(); if (gira) avviaAudio(); } stato(); }

  /* il film segue l'orologio dell'audio, compreso il ritardo di casse e cuffie; gli scattini dell'orologio si smussano. Alla partenza l'immagine aspetta il suono, che è fissato 80 ms più avanti */
  function insegui(dt) { const vero = ac.currentTime - t0 - (ac.outputLatency || ac.baseLatency || 0), e = vero - t - dt; if (e < -.05 && e > -.6) return; t = max(0, Math.abs(e) > .08 ? vero : t + dt + e * .1); }
  function vai(da) { t = da; finito = t >= DURATA; coda = 0; if (gira) { if (finito) fermaAudio(); else avviaAudio(); } stato(); }
  function play(v, scelta) { if (scelta) voluta = v; if (v && finito) { t = 0; finito = false; coda = 0; } if (v === gira) return stato(); gira = v; prec = 0; if (suona) { musica(v); v ? avviaAudio() : fermaAudio(); } stato(); }
  function stato() {
    if (!sez) return; const b = $('.f-play', sez), x = finito ? 'rivedi' : gira ? 'pausa' : 'play'; quadro.dataset.stato = x; b.setAttribute('aria-label', b.dataset[x]); const a = $('.f-audio', sez); a.setAttribute('aria-pressed', suona); $('.f-guarda', sez).hidden = suona || finito; const f = t >= CARTA, dentro = $('.f-comandi', sez).contains(document.activeElement); $('.f-fine', sez).inert = !f; quadro.classList.toggle('fine', f); if (f && dentro) $('.f-rivedi', sez).focus({ preventScroll: true });
  }
  const tempo = () => { const r = $('.f-tempo', sez); if (document.activeElement !== r || gira) r.value = t.toFixed(1); r.style.setProperty('--v', t / DURATA); const c = [...sez.querySelectorAll('.f-capitoli li')]; let k = 0; c.forEach((e, i) => { if (t >= +e.dataset.t) k = i; }); r.setAttribute('aria-valuetext', `${Math.floor(t)} s, ${c[k]?.textContent}`); };

  /* quadro: misure e qualità */
  function misura() { const r = quadro.getBoundingClientRect(), w = quadro.offsetWidth, h = quadro.offsetHeight; if (!w || !r) return; W = w; H = h; const d = min(devicePixelRatio || 1, mobile ? 1.6 : 1.5), tetto = min(1, Math.sqrt((mobile ? 1.15e6 : 2.6e6) / (w * h * d * d))), k = [w, h, d, q].join(); if (k === mis) return; mis = k; film.misura(w, h, d * tetto, q); disegnato = -1; }
  /* se tre riduzioni non cambiano nulla il limite è del browser, non della scheda grafica: si torna nitidi */
  const tempi = []; let livello = 0, m0 = 0, q0 = 1; function vigila(ms) { if (ms > 120 || ms < 3) return; tempi.push(ms); if (tempi.length < 40) return; const o = [...tempi].sort((a, b) => a - b), m = o[20]; tempi.length = 0; if (livello === 3 && m > m0 * .9) { livello = 5; q = q0; mis = ''; misura(); return; } if (m > 21 && livello < 5) { if (!livello) { m0 = m; q0 = q; } livello++; q = max(.42, q * max(.72, min(.9, Math.sqrt(17 / m)))); mis = ''; misura(); } }

  function passo(ora) {
    if (!sez) return; const r = quadro.getBoundingClientRect(), alt = innerHeight, visibile = min(r.bottom, alt) - max(r.top, 0); vista = visibile > alt * .02;
    /* l'inquadratura cresce da riquadro a schermo intero mentre si scorre */
    if (!fissa) { const p = sez.getBoundingClientRect(), a = max(0, min(1, (alt * .45 - p.top) / (alt * .75))), e = a * a * (3 - 2 * a); if (sez._a !== e) { sez._a = e; sez.style.setProperty('--a', e.toFixed(4)); quadro.classList.toggle('pieno', e > .97); quadro.classList.toggle('largo', e > .55); } }
    const dentro = visibile > min(alt, r.height) * (gira ? .3 : .55) && (fissa || sez._a > .3 || gira); if (dentro && !gira && !trascina && voluta !== false && !calmo && !document.hidden) { if (finito) gira = true; else play(true); } else if (!dentro && gira) play(false);
    if (!vista || document.hidden) { prec = 0; return; } if (!incide && !navigator.connection?.saveData) colonna(); misura();
    const dt = prec ? min(.1, (ora - prec) / 1000) : 0; if (prec && gira && (fissa || quadro.classList.contains('pieno'))) vigila(ora - prec); prec = ora;
    if (gira && !finito) { if (src) insegui(dt); else t += dt; if (t >= DURATA) { t = DURATA; finito = true; gira = true; stato(); } }
    if (finito && gira && !calmo) coda += dt;
    if (gira || disegnato !== t) { film.disegna(fissa && !gira && !t ? 3.2 : t, coda); disegnato = t; tempo(); if ((t >= CARTA) !== quadro.classList.contains('fine')) stato(); if (!quadro.classList.contains('pronto')) quadro.classList.add('pronto'); }
    if (gira && ora - sveglio > 2600) quadro.classList.add('quiete'); else quadro.classList.remove('quiete');
  }
  document.addEventListener('visibilitychange', () => { if (document.hidden && gira) { play(false); } });

  /* aggancia il lettore alla sezione (si ripete a ogni cambio di lingua) */
  function monta(x, conn) {
    abo?.abort(); abo = new AbortController(); const on = (e, k, f, o = {}) => e?.addEventListener(k, f, { signal: abo.signal, ...o }); sez = $('#film'); quadro = $('.f-quadro', sez); quadro.prepend(cv); film.lingua(x, conn); mis = ''; const desta = () => { sveglio = performance.now(); quadro.classList.remove('quiete'); };
    on(quadro, 'pointermove', desta); on(quadro, 'focusin', desta); on(cv, 'click', () => { desta(); if (!finito) play(!gira, true); }); on($('.f-play', sez), 'click', () => { if (finito) { finito = false; t = 0; coda = 0; gira = false; } play(!gira, true); });
    on($('.f-audio', sez), 'click', () => audio(!suona)); on($('.f-guarda', sez), 'click', async () => { const qui = abo; play(false); trascina = true; audio(true); if (!nastro) { quadro.classList.add('incide'); await Promise.race([colonna(), new Promise(r => setTimeout(r, 9000))]); quadro.classList.remove('incide'); } trascina = false; if (qui !== abo) return; finito = false; vai(0); play(true, true); $('.f-play', sez).focus({ preventScroll: true }); }); on($('.f-rivedi', sez), 'click', () => { finito = false; gira = false; t = 0; play(true, true); $('.f-play', sez).focus({ preventScroll: true }); });
    const r = $('.f-tempo', sez); r.max = DURATA; let ripr = false; on(r, 'pointerdown', () => { ripr = gira; trascina = true; if (gira) play(false); }); on(r, 'input', () => { vai(+r.value); disegnato = -1; }); const lascia = () => { trascina = false; if (ripr) { ripr = false; if (!finito) play(true); } }; on(r, 'change', lascia); on(r, 'pointerup', lascia); on(r, 'pointercancel', lascia);
    on(r, 'keydown', e => { const d = { ArrowRight: 2, ArrowUp: 2, ArrowLeft: -2, ArrowDown: -2 }[e.key]; if (!d) return; e.preventDefault(); vai(max(0, min(DURATA, t + d))); disegnato = -1; desta(); });
    const pi = $('.f-pieno', sez); if (!(document.fullscreenEnabled && quadro.requestFullscreen)) pi.hidden = true; else { on(pi, 'click', () => document.fullscreenElement ? document.exitFullscreen() : quadro.requestFullscreen().catch(() => {})); on(document, 'fullscreenchange', () => { const f = document.fullscreenElement === quadro; pi.setAttribute('aria-pressed', f); mis = ''; }); }
    quadro.classList.toggle('largo', fissa); sez.classList.add('attiva'); stato(); tempo();
  }
  /* scalda la scheda grafica a pezzi, così il primo minuto non ha scatti */
  await film.prepara(); film.misura(96, 54); for (const k of [2, 5, 8, 12, 15, 19, 22.4, 24.4, 25, 26, 28.5, 31.5, 34, 36, 38, 42, 45, 47.5, 49.4, 50.1, 50.8, 51.5, 52.1, 52.8, 53.5, 54.2, 57]) { film.disegna(k); await new Promise(r => setTimeout(r, 12)); }
  return {
    passo, monta, film, colonna, vai, play, audio, get copre() { return !!sez && !fissa && sez._a > .985 && quadro.getBoundingClientRect().top <= 0 && quadro.getBoundingClientRect().bottom >= innerHeight; }, get gira() { return gira; }, get suona() { return suona && gira; }, get tempo() { return t; }, get stima() { return { q, W, H, livello, cv: [cv.width, cv.height] }; },
  };
}
