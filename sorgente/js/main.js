import testi from '../testi.mjs';
import { testata, contenuto, piede, LINGUE } from '../pagina.mjs';
import { creaCampo } from './campo.js';
import { creaNome } from './nome.js';
import { creaLaboratori } from './laboratori.js';

const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)], doc = document.documentElement;
const calmo = matchMedia('(prefers-reduced-motion:reduce)').matches; doc.classList.add('js'); if (calmo) doc.classList.add('calmo');
const nota = l => LINGUE.some(([i]) => i === l) ? l : null;
function linguaIniziale() { const p = nota(new URLSearchParams(location.search).get('lang')?.toLowerCase()); if (p) return p; try { const s = nota(localStorage.getItem('ir-lingua')); if (s) return s; } catch { /* memoria non disponibile */ } return nota((navigator.language || 'it').slice(0, 2).toLowerCase()) || 'it'; }

let lingua = 'it', t = testi.it, abo = null, lab = null, scena = null, su = 0;
const campo = creaCampo(calmo), nome = creaNome(calmo);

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
  if (!calmo) { const blocca = h => $$('.p', h).forEach(p => { p.style.width = p.offsetWidth + 'px'; }); const oc = new IntersectionObserver(v => v.forEach(x => { if (!x.isIntersecting) return; oc.unobserve(x.target); x.target.classList.remove('stretto'); setTimeout(() => $$('.p', x.target).forEach(p => { p.style.width = ''; }), 1800); }), { rootMargin: '0px 0px -14% 0px' }); seg.addEventListener('abort', () => oc.disconnect()); document.fonts.ready.then(() => { if (!seg.aborted) $$('h2,.lab h3').forEach(h => { if (h.getBoundingClientRect().top < innerHeight) return; blocca(h); h.classList.add('stretto'); oc.observe(h); }); });
    const lg = $('.log'); $$('.riga', lg).forEach((r, i) => r.style.setProperty('--i', i)); if (lg.getBoundingClientRect().top > innerHeight) { lg.classList.add('attesa'); const o2 = new IntersectionObserver(v => { if (v[0].isIntersecting) { lg.classList.remove('attesa'); o2.disconnect(); } }, { threshold: .25 }); o2.observe(lg); } }

  /* menu e lingua */
  const te = $('.testata'), bm = $('.apri-menu'); const menu = a => { te.classList.toggle('aperta', a); bm.setAttribute('aria-expanded', a); bm.textContent = a ? bm.dataset.chiudi : bm.dataset.apri; doc.style.overflow = a ? 'hidden' : ''; };
  on(bm, 'click', () => menu(!te.classList.contains('aperta'))); $$('#menu a').forEach(a => on(a, 'click', () => menu(false))); on(document, 'keydown', e => { if (e.key === 'Escape' && te.classList.contains('aperta')) { menu(false); bm.focus(); } });
  on($('#lingua'), 'change', e => { const v = e.target.value, y = scrollY; try { localStorage.setItem('ir-lingua', v); } catch { /* */ } try { const u = new URL(location.href); v === 'it' ? u.searchParams.delete('lang') : u.searchParams.set('lang', v); history.replaceState(null, '', u); } catch { /* anteprima */ } menu(false); monta(v); scrollTo({ top: y, behavior: 'instant' }); $('#lingua').focus({ preventScroll: true }); });

  /* rete: scegli, taglia, ripristina */
  const bt = $('#taglia'), sr = $('#stato-rete'), sez = $('#rete'); let fase = 'diretto', tim = 0, da = 0;
  const scrivi = () => { sr.dataset.s = fase; if (fase === 'cerca') { const s = Math.max(0, 2.5 - (performance.now() - da) / 1000); sr.textContent = t.rete.cerca.replace('{s}', s.toLocaleString(lingua, { minimumFractionDigits: 1, maximumFractionDigits: 1 })); } else sr.textContent = t.rete[fase]; };
  const torna = () => { clearInterval(tim); fase = 'diretto'; delete sez.dataset.buio; bt.textContent = bt.dataset.taglia; scena?.taglia(false); const r = bt.getBoundingClientRect(); campo.allaga(sez, 'cobalto', r.left + r.width / 2, r.top + r.height / 2); scrivi(); };
  on(bt, 'click', () => { if (fase !== 'diretto') return torna(); fase = 'cerca'; da = performance.now(); bt.textContent = bt.dataset.ripristina; const r = bt.getBoundingClientRect(); campo.allaga(sez, 'allarme', r.left + r.width / 2, r.top + r.height / 2); scena?.taglia(true); sr.setAttribute('aria-live', 'off'); scrivi(); tim = setInterval(() => { if (performance.now() - da >= 2500) { clearInterval(tim); fase = 'relay'; sr.setAttribute('aria-live', 'polite'); scena?.relay(); campo.allaga(sez, 'notte', innerWidth / 2, innerHeight * .4); sez.dataset.buio = ''; } scrivi(); }, 100); });
  seg.addEventListener('abort', () => clearInterval(tim)); campo.asciuga(); if (scena) { scena.taglia(false); scena.com.modo = 0; scena.com.modello = 0; }
  $$('input[name=modo]').forEach(i => on(i, 'change', () => { if (scena) scena.com.modo = +i.value; if (fase !== 'diretto') torna(); }));

  /* modelli: scegli e gira */
  $$('input[name=modello]').forEach(i => on(i, 'change', () => { if (scena) scena.com.modello = +i.value; })); const gz = $('#gira'); let gx = null;
  on(gz, 'pointerdown', e => { if (!scena) return; gx = [e.clientX, e.clientY]; scena.com.preso = true; gz.setPointerCapture(e.pointerId); }); on(gz, 'pointermove', e => { if (!gx) return; scena.com.giraY += (e.clientX - gx[0]) * .009; scena.com.giraX = Math.min(1.1, Math.max(-.25, scena.com.giraX + (e.clientY - gx[1]) * .006)); gx = [e.clientX, e.clientY]; }); ['pointerup', 'pointercancel'].forEach(k => on(gz, k, () => { gx = null; if (scena) scena.com.preso = false; }));

  /* copia impronte */
  $$('.copia').forEach(b => on(b, 'click', async () => { const v = b.dataset.copia, n = b.textContent; try { await navigator.clipboard.writeText(v); } catch { const r = document.createRange(); r.selectNodeContents(b.previousElementSibling); const s = getSelection(); s.removeAllRanges(); s.addRange(r); return; } b.textContent = b.dataset.fatto; setTimeout(() => { b.textContent = n; }, 1600); }));
  scena?.layout(); passi = -1;
}

let passi = -1; const attivo = () => { const p = scena?.info.passo ?? 0; if (scena) $$('.tacche i').forEach((e, i) => e.style.setProperty('--v', Math.min(1, Math.max(0, p + scena.info.sub - i - 1)))); const q = Math.min(3, p); if (q === passi) return; passi = q; $$('.passo').forEach(e => { const n = +e.dataset.passo; e.classList.toggle('attivo', n === q); e.classList.toggle('passata', n < q); }); };
let vociNav = ''; const nav = () => { let id = ''; for (const s of $$('main>section[id]')) if (s.getBoundingClientRect().top < innerHeight * .4) id = s.id; if (id === vociNav) return; vociNav = id; $$('#menu a').forEach(a => a.getAttribute('href') === '#' + id ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current')); };

function ciclo(ora) { requestAnimationFrame(ciclo); su = scrollY; campo.disegna(ora, su); nome.passo(ora, su); lab?.(ora); if (scena) { scena.passo(ora); attivo(); } }
let largPrec = innerWidth, altPrec = innerHeight;
const rimisura = () => { campo.misura(); nome.misura(); scena?.layout(); };
addEventListener('resize', () => { if (innerWidth === largPrec && Math.abs(innerHeight - altPrec) < 140) return; largPrec = innerWidth; altPrec = innerHeight; rimisura(); });
new ResizeObserver(() => scena?.layout()).observe($('main'));
addEventListener('scroll', () => { campo.tocca(); nav(); }, { passive: true });
addEventListener('pointermove', e => { scena?.punta(e.clientX, e.clientY); nome.punta(e.clientX, e.clientY); }, { passive: true });
addEventListener('pointerdown', e => { campo.onda(e.clientX, e.clientY); scena?.punta(e.clientX, e.clientY); scena?.clic(); nome.punta(e.clientX, e.clientY); }, { passive: true });

const l0 = linguaIniziale(); monta(l0, l0 === 'it'); requestAnimationFrame(ciclo);
document.fonts.load("900 100px Anybody").catch(() => 0).then(() => nome.misura());
(async () => {
  try {
    const prova = document.createElement('canvas').getContext('webgl2'); if (!prova) throw new Error('WebGL assente'); prova.getExtension('WEBGL_lose_context')?.loseContext();
    const [{ creaScena }] = await Promise.all([import('./scena.js'), document.fonts.load("800 40px Anybody"), document.fonts.load("700 40px 'Martian Mono'"), document.fonts.load("600 40px 'Instrument Sans'")]);
    scena = await creaScena({ calmo }); if (location.hash) $(location.hash)?.scrollIntoView({ behavior: 'instant' }); if (new URLSearchParams(location.search).has('prova')) window.__scena = scena;
  } catch (e) { console.warn('3D non disponibile:', e); doc.classList.add('senza3d'); scena = null; $$('.passo').forEach(x => x.classList.add('attivo')); }
})();
