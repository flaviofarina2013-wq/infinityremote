import testi from '../testi.mjs';
import { testata, contenuto, piede, LINGUE } from '../pagina.mjs';
import { creaCampo } from './campo.js';
import { creaNome } from './nome.js';
import { creaLaboratori } from './laboratori.js';
import { creaSuono } from './suono.js';

const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)], doc = document.documentElement;
const calmo = matchMedia('(prefers-reduced-motion:reduce)').matches; doc.classList.add('js'); if (calmo) doc.classList.add('calmo');
const nota = l => LINGUE.some(([i]) => i === l) ? l : null;
function linguaIniziale() { const p = nota(new URLSearchParams(location.search).get('lang')?.toLowerCase()); if (p) return p; try { const s = nota(localStorage.getItem('ir-lingua')); if (s) return s; } catch { /* memoria non disponibile */ } return nota((navigator.language || 'it').slice(0, 2).toLowerCase()) || 'it'; }

const livelli = new Float32Array(8); let ricordo = 0, lingua = 'it', t = testi.it, abo = null, lab = null, scena = null, su = 0;
const campo = creaCampo(calmo), nome = creaNome(calmo), suono = creaSuono(), parole = () => t.viaggio.tappe.map(v => v[0]);
let apertura = doc.classList.contains('apertura') && !calmo && scrollY < 60; if (!apertura) doc.classList.remove('apertura');
const apri = () => { if (!apertura) return; apertura = false; doc.classList.remove('apertura'); campo.allaga($('#inizio'), 'cobalto', innerWidth / 2, innerHeight / 2); campo.onda(innerWidth / 2, innerHeight / 2); suono.boato(); };

function meta() {
  doc.lang = lingua; document.title = t.meta.title; const m = (s, v) => { const e = $(s); if (e) e.content = v; };
  m('meta[name=description]', t.meta.description); m('meta[property="og:title"]', t.meta.title); m('meta[property="og:description"]', t.meta.description); m('meta[property="og:locale"]', { it: 'it_IT', en: 'en_US', es: 'es_ES', fr: 'fr_FR' }[lingua]); m('meta[name="twitter:title"]', t.meta.title); m('meta[name="twitter:description"]', t.meta.description);
}
function monta(l, primo) {
  if (l !== lingua || !primo) { lingua = l; t = testi[l]; $('#testata').innerHTML = testata(t, l); $('main').innerHTML = contenuto(t); $('#piede').innerHTML = piede(t); } meta();
  abo?.abort(); abo = new AbortController(); const seg = abo.signal, on = (e, k, f, o = {}) => e?.addEventListener(k, f, { signal: seg, ...o });
  $('#porta').dataset.testi = JSON.stringify(t.lab.fuori); lab = creaLaboratori({ seg, calmo, lingua }); campo.raccogli();

  /* titoli che si allargano */
  $$('.p').forEach(p => p.style.setProperty('--i', [...p.parentNode.children].indexOf(p)));
  if (!calmo) { const blocca = h => $$('.p', h).forEach(p => { p.style.width = p.offsetWidth + 'px'; }); const oc = new IntersectionObserver(v => v.forEach(x => { if (!x.isIntersecting) return; oc.unobserve(x.target); x.target.classList.remove('stretto'); setTimeout(() => $$('.p', x.target).forEach(p => { p.style.width = ''; }), 1800); }), { rootMargin: '0px 0px -14% 0px' }); seg.addEventListener('abort', () => oc.disconnect()); document.fonts.ready.then(() => { if (!seg.aborted) $$('h2,.lab h3,.altro h3,.limiti li h3').forEach(h => { if (h.getBoundingClientRect().top < innerHeight) return; blocca(h); h.classList.add('stretto'); oc.observe(h); }); });
    const lg = $('.log'); $$('.riga', lg).forEach((r, i) => r.style.setProperty('--i', i)); if (lg.getBoundingClientRect().top > innerHeight) { lg.classList.add('attesa'); const o2 = new IntersectionObserver(v => { if (v[0].isIntersecting) { lg.classList.remove('attesa'); o2.disconnect(); } }, { threshold: .25 }); o2.observe(lg); } }

  if (!calmo) { $$('.lab').forEach(l => { const d = $('.lab-demo', l); if (l.getBoundingClientRect().top < innerHeight) return; d.classList.add('velo'); const o = new IntersectionObserver(v => { if (v[0].isIntersecting) { d.classList.remove('velo'); o.disconnect(); } }, { rootMargin: '0px 0px -12% 0px' }); const g = document.createElement('i'); g.style.cssText = 'position:absolute;width:1px;height:1px'; d.before(g); o.observe(g); seg.addEventListener('abort', () => o.disconnect()); }); }

  /* musica e figure dei download */
  const bs = $('#suono'); bs.setAttribute('aria-pressed', suono.acceso); on(bs, 'click', () => { const a = suono.alterna(); bs.setAttribute('aria-pressed', a); if (a) setTimeout(() => suono.boato(), 120); });
  $$('.file a').forEach((a, i) => { const f = v => () => { if (scena) scena.com.figura = v; }; on(a, 'pointerenter', f(i < 2 ? 1 : 2)); on(a, 'pointerleave', f(-1)); on(a, 'focus', f(i < 2 ? 1 : 2)); on(a, 'blur', f(-1)); });

  /* minigioco */
  const dl = $('#partita'), ar = $('.arena', dl), es = $('#g-esito'), leggi = () => { try { return +localStorage.getItem('ir-record') || 0; } catch { return ricordo; } }, segna = v => { ricordo = v; try { localStorage.setItem('ir-record', v); } catch { /* */ } }, nf = n => n.toLocaleString(lingua), mostra = () => { $('#record').textContent = nf(leggi()); }; mostra();
  const vite = n => { const v = $('#g-vite'); v.dataset.n = n; v.setAttribute('aria-label', `${v.dataset.nome}: ${n}`); }, punti = s => { $('#g-punti').textContent = nf(s.punti); $('#g-combo').textContent = s.combo > 1 ? '×' + s.combo : ''; }; let serie = 0, tCon = 0;
  const parti = () => { es.hidden = true; $('#g-punti').textContent = '0'; $('#g-combo').textContent = ''; vite(3); serie = 0; const c = $('#g-consiglio'); c.classList.remove('via'); clearTimeout(tCon); tCon = setTimeout(() => c.classList.add('via'), 3400); suono.boato(); ar.focus();
    scena.gioca({ preso: s => { punti(s); suono.preso(serie++); }, porta: s => { punti(s); suono.porta(); }, vita: s => { punti(s); vite(s.vite); suono.taglia(false); }, urto: s => { punti(s); vite(s.vite); serie = 0; suono.urto(); try { navigator.vibrate?.(60); } catch { /* */ } },
      fine: s => { const r = leggi(), n = s.punti > r; if (n) segna(s.punti); $('#e-punti').textContent = nf(s.punti); $('#e-porte').textContent = nf(s.porte); $('#e-record').textContent = nf(Math.max(r, s.punti)); $('#g-nuovo').hidden = !n; mostra(); setTimeout(() => { if (dl.open && scena?.gioco.s?.fine) { es.hidden = false; $('#g-ancora').focus(); } }, 900); } }); };
  on($('#gioca'), 'click', () => { if (!scena) return; doc.classList.add('in-gioco'); dl.showModal(); $('#g-suono').setAttribute('aria-pressed', suono.acceso); parti(); });
  on(dl, 'close', () => { clearTimeout(tCon); scena?.finito(); doc.classList.remove('in-gioco'); $('#suono').setAttribute('aria-pressed', suono.acceso); $('#gioca').focus({ preventScroll: true }); }); on($('#g-esci'), 'click', () => dl.close()); on($('#g-torna'), 'click', () => dl.close()); on($('#g-ancora'), 'click', parti);
  on($('#g-suono'), 'click', () => { $('#g-suono').setAttribute('aria-pressed', suono.alterna()); ar.focus(); });
  let dito = null; on(ar, 'pointerdown', e => { if (e.pointerType === 'mouse') return; dito = [e.clientX, e.clientY]; ar.setPointerCapture(e.pointerId); }); on(ar, 'pointermove', e => { const g = scena?.gioco; if (!g?.attivo) return; if (e.pointerType === 'mouse') g.vai(e.clientX / innerWidth * 2 - 1, 1.12 - e.clientY / innerHeight * 1.24); else if (dito) { g.sposta(e.clientX - dito[0], e.clientY - dito[1], innerHeight); dito = [e.clientX, e.clientY]; } }); for (const k of ['pointerup', 'pointercancel']) on(ar, k, () => { dito = null; });
  const TA = { ArrowLeft: 's', ArrowRight: 'd', ArrowUp: 'su', ArrowDown: 'giu', a: 's', d: 'd', w: 'su', s: 'giu' }; for (const [k, v] of [['keydown', true], ['keyup', false]]) on(dl, k, e => { const c = TA[e.key] || TA[e.key.toLowerCase()]; if (c && es.hidden) { e.preventDefault(); scena?.gioco.tasto(c, v); } });

  /* menu e lingua */
  const te = $('.testata'), bm = $('.apri-menu'); const menu = a => { te.classList.toggle('aperta', a); bm.setAttribute('aria-expanded', a); bm.textContent = a ? bm.dataset.chiudi : bm.dataset.apri; doc.style.overflow = a ? 'hidden' : ''; };
  on(bm, 'click', () => menu(!te.classList.contains('aperta'))); $$('#menu a').forEach(a => on(a, 'click', () => menu(false))); on(document, 'keydown', e => { if (e.key === 'Escape' && te.classList.contains('aperta')) { menu(false); bm.focus(); } });
  const lg0 = $('#lingue'), bl = $('#lingua'), apriL = a => { lg0.classList.toggle('aperte', a); bl.setAttribute('aria-expanded', a); }; on(bl, 'click', () => apriL(!lg0.classList.contains('aperte'))); on(document, 'pointerdown', e => { if (!lg0.contains(e.target)) apriL(false); }); on(lg0, 'keydown', e => { if (e.key === 'Escape') { apriL(false); bl.focus(); } });
  $$('[data-lingua]').forEach(b => on(b, 'click', () => { const v = b.dataset.lingua, y = scrollY, dalMenu = te.classList.contains('aperta'); try { localStorage.setItem('ir-lingua', v); } catch { /* */ } try { const u = new URL(location.href); v === 'it' ? u.searchParams.delete('lang') : u.searchParams.set('lang', v); history.replaceState(null, '', u); } catch { /* anteprima */ } menu(false); apriL(false); if (v !== lingua) monta(v); scrollTo({ top: y, behavior: 'instant' }); $(dalMenu ? '.apri-menu' : '#lingua').focus({ preventScroll: true }); }));

  /* rete: scegli, taglia, ripristina */
  const bt = $('#taglia'), sr = $('#stato-rete'), sez = $('#rete'); let fase = 'diretto', tim = 0, da = 0;
  const scrivi = () => { sr.dataset.s = fase; if (fase === 'cerca') { const s = Math.max(0, .8 * (1 - (performance.now() - da) / 2500)); sr.textContent = t.rete.cerca.replace('{s}', s.toLocaleString(lingua, { minimumFractionDigits: 1, maximumFractionDigits: 1 })); } else sr.textContent = t.rete[fase]; };
  const torna = () => { clearInterval(tim); if (fase !== 'diretto') suono.taglia(false); fase = 'diretto'; delete sez.dataset.buio; delete sez.dataset.allarme; colore(); bt.textContent = bt.dataset.taglia; scena?.taglia(false); const r = bt.getBoundingClientRect(); campo.allaga(sez, 'cobalto', r.left + r.width / 2, r.top + r.height / 2); scrivi(); };
  on(bt, 'click', () => { if (fase !== 'diretto') return torna(); fase = 'cerca'; sez.dataset.allarme = ''; colore(); suono.taglia(true); da = performance.now(); bt.textContent = bt.dataset.ripristina; const r = bt.getBoundingClientRect(); campo.allaga(sez, 'allarme', r.left + r.width / 2, r.top + r.height / 2); scena?.taglia(true); sr.setAttribute('aria-live', 'off'); scrivi(); tim = setInterval(() => { if (performance.now() - da >= 2500) { clearInterval(tim); fase = 'relay'; suono.taglia(false); sr.setAttribute('aria-live', 'polite'); scena?.relay(); campo.allaga(sez, 'notte', innerWidth / 2, innerHeight * .4); delete sez.dataset.allarme; sez.dataset.buio = ''; colore(); } scrivi(); }, 100); });
  seg.addEventListener('abort', () => clearInterval(tim)); campo.asciuga(); if (scena) { scena.taglia(false); scena.com.modo = 0; scena.com.modello = 0; }
  $$('input[name=modo]').forEach(i => on(i, 'change', () => { if (scena) scena.com.modo = +i.value; if (fase !== 'diretto') torna(); }));

  /* modelli: scegli e gira */
  $$('input[name=modello]').forEach(i => on(i, 'change', () => { if (scena) scena.com.modello = +i.value; })); const gz = $('#gira'); let gx = null;
  on(gz, 'pointerdown', e => { if (!scena) return; gx = [e.clientX, e.clientY]; scena.com.preso = true; gz.setPointerCapture(e.pointerId); }); on(gz, 'pointermove', e => { if (!gx) return; scena.com.giraY += (e.clientX - gx[0]) * .009; scena.com.giraX = Math.min(1.1, Math.max(-.25, scena.com.giraX + (e.clientY - gx[1]) * .006)); gx = [e.clientX, e.clientY]; }); ['pointerup', 'pointercancel'].forEach(k => on(gz, k, () => { gx = null; if (scena) scena.com.preso = false; }));

  /* copia impronte */
  $$('.copia').forEach(b => on(b, 'click', async () => { const v = b.dataset.copia, n = b.textContent; try { await navigator.clipboard.writeText(v); } catch { const r = document.createRange(); r.selectNodeContents(b.previousElementSibling); const s = getSelection(); s.removeAllRanges(); s.addRange(r); return; } b.textContent = b.dataset.fatto; setTimeout(() => { b.textContent = n; }, 1600); }));
  colore(); scena?.parole(parole()); $('.viaggio .fermo').classList.toggle('dentro', !!scena?.info.dentro); scena?.layout(); passi = -1; didas = -1;
}

let passi = -1; const attivo = () => { const p = scena?.info.passo ?? 0; if (scena) $$('.tacche i').forEach((e, i) => e.style.setProperty('--v', Math.min(1, Math.max(0, p + scena.info.sub - i - 1)))); const q = Math.min(3, p); if (q === passi) return; passi = q; $$('.passo').forEach(e => { const n = +e.dataset.passo; e.classList.toggle('attivo', n === q); e.classList.toggle('passata', n < q); }); };
let didas = -1; const racconto = () => { if (!scena?.info.volo) return; const q = scena.info.q, i = q < .17 ? 0 : q < .42 ? 1 : q < .65 ? 2 : q < .9 ? 3 : 4; if (i === didas) return; didas = i; $$('.scritta').forEach((e, k) => e.classList.toggle('attiva', k === i)); if (scena.info.dentro) suono.tocco(); };
const umore = { eroe: .5, intro: .3, p1: .35, p2: .4, p3: .5, p4: .62, rete: .55, gioco: .7, limiti: .2, scarica: .6, modelli: .4, domande: .3, piede: .6 };
let vociNav = ''; const colore = () => { let c = 'cobalto'; for (const e of $$('[data-campo]')) { const r = e.getBoundingClientRect(); if (r.top < 40 && r.bottom > 40) { c = e.dataset.allarme !== undefined ? 'allarme' : e.dataset.buio !== undefined ? 'notte' : e.dataset.campo; break; } } if (scena?.info.dentro) c = 'volo'; if (doc.dataset.sotto !== c) doc.dataset.sotto = c; };
const nav = () => { colore(); let id = ''; for (const s of $$('main>section[id]')) if (s.getBoundingClientRect().top < innerHeight * .4) id = s.id; if (id === vociNav) return; vociNav = id; $$('#menu a').forEach(a => a.getAttribute('href') === '#' + id ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current')); };

function ciclo(ora) { requestAnimationFrame(ciclo); su = scrollY; const inG = scena?.gioco.attivo; if (!scena?.info.dentro && !inG) { campo.disegna(ora, su); nome.passo(ora, su); } if (!inG) lab?.(ora); if (scena) { scena.com.bande = suono.bande(livelli); scena.passo(ora); attivo(); racconto(); if (suono.acceso) suono.ambiente(inG ? 1 : scena.info.dentro ? .8 + scena.info.q * .2 : umore[scena.info.nome] ?? .34); } }
let largPrec = innerWidth, altPrec = innerHeight;
const rimisura = () => { campo.misura(); nome.misura(); scena?.layout(); };
addEventListener('resize', () => { if (innerWidth === largPrec && Math.abs(innerHeight - altPrec) < 140) return; largPrec = innerWidth; altPrec = innerHeight; rimisura(); });
new ResizeObserver(() => scena?.layout()).observe($('main'));
addEventListener('scroll', () => { campo.tocca(); nav(); }, { passive: true });
addEventListener('pointermove', e => { scena?.punta(e.clientX, e.clientY); nome.punta(e.clientX, e.clientY); campo.passa(e.clientX, e.clientY); }, { passive: true });
for (const k of ['pointerup', 'pointercancel']) addEventListener(k, e => { if (e.pointerType !== 'mouse') campo.lascia(); }, { passive: true });
addEventListener('pointerdown', e => {
  suono.tocco(); campo.onda(e.clientX, e.clientY); scena?.punta(e.clientX, e.clientY); scena?.clic(); nome.punta(e.clientX, e.clientY); }, { passive: true });

const l0 = linguaIniziale(); monta(l0, l0 === 'it'); if (apertura) { campo.allaga($('#inizio'), 'notte', 0, 0, true); setTimeout(apri, 5000); } requestAnimationFrame(ciclo);
document.fonts.load("900 100px Anybody").catch(() => 0).then(() => nome.misura());
(async () => {
  try {
    const prova = document.createElement('canvas').getContext('webgl2'); if (!prova) throw new Error('WebGL assente'); prova.getExtension('WEBGL_lose_context')?.loseContext();
    const [{ creaScena }] = await Promise.all([import('./scena.js'), document.fonts.load("800 40px Anybody"), document.fonts.load("700 40px 'Martian Mono'"), document.fonts.load("600 40px 'Instrument Sans'")]);
    const inizioFilm = apertura; scena = await creaScena({ calmo, parole: parole(), apertura: inizioFilm }); scena.info.alBang = apri; scena.info.alVarco = d => { $('.viaggio .fermo')?.classList.toggle('dentro', d); colore(); suono.boato(); }; if (scena.info.bang) apri(); if (location.hash) $(location.hash)?.scrollIntoView({ behavior: 'instant' }); if (new URLSearchParams(location.search).has('prova')) window.__scena = scena;
  } catch (e) { console.warn('3D non disponibile:', e); doc.classList.add('senza3d'); scena = null; apri(); $$('.passo').forEach(x => x.classList.add('attivo')); }
})();
