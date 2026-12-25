// Le prove interattive della sezione Funzioni.
import { sfondo, scrivania, tela } from './disegni.js';
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const lim = (v, a, b) => Math.min(b, Math.max(a, v));

export function creaLaboratori({ seg, calmo, lingua }) {
  const on = (e, t, f, o = {}) => e.addEventListener(t, f, { signal: seg, ...o });
  const vivi = []; // [elemento, funzione(ora)]
  const vede = new Set(), occhio = new IntersectionObserver(l => l.forEach(x => x.isIntersecting ? vede.add(x.target) : vede.delete(x.target)), { rootMargin: '80px' }); seg.addEventListener('abort', () => occhio.disconnect());
  const anima = (el, f) => { vivi.push([el, f]); occhio.observe(el); };
  const nf = n => n.toLocaleString(lingua);

  /* Mouse e tastiera: un trackpad vero che muove il puntatore del PC */
  {
    const sch = $('#schermo-pc'), mondo = $('.mondo', sch), cv = $('canvas', sch), cur = $('.cursore', sch), pad = $('#pad'), menu = $('.menu-destro', sch), zoom = $('#zoom'), zv = $('#zoom-v'), mis = $('#misura');
    sfondo(cv.getContext('2d'), 960, 540); let x = .62, y = .5, z = 1, ox = 0, oy = 0, scala = 1.2; const dita = new Map(); let pin = 0, mosso = 0, giu = 0;
    const metti = () => { const w = sch.clientWidth, h = sch.clientHeight; ox = lim(x * w * z - w / 2, 0, w * z - w); oy = lim(y * h * z - h / 2, 0, h * z - h); mondo.style.transform = `translate(${-ox}px,${-oy}px) scale(${z})`; cur.style.transform = `translate(${x * w}px,${y * h}px) scale(${scala * Math.max(.7, w / 900) / Math.sqrt(z)})`; zv.textContent = nf(Math.round(z * 10) / 10) + '×'; };
    const clic = () => { menu.hidden = true; const w = sch.clientWidth, h = sch.clientHeight; if (calmo) return; for (let i = 0; i < 14; i++) { const p = document.createElement('i'); p.className = 'scoppio'; const a = i / 14 * 6.283, r = 26 + (i % 3) * 14; p.style.cssText = `left:${x * w}px;top:${y * h}px;--x:${Math.cos(a) * r}px;--y:${Math.sin(a) * r}px`; mondo.append(p); setTimeout(() => p.remove(), 620); } };
    const destro = () => { menu.hidden = false; menu.style.left = Math.min(x, .78) * 100 + '%'; menu.style.top = Math.min(y, .62) * 100 + '%'; };
    const dist = () => { const [a, b] = [...dita.values()]; return Math.hypot(a.x - b.x, a.y - b.y); };
    on(pad, 'pointerdown', e => { pad.setPointerCapture(e.pointerId); dita.set(e.pointerId, { x: e.clientX, y: e.clientY }); mosso = 0; giu = performance.now(); if (dita.size === 2) pin = dist() / z; });
    on(pad, 'pointermove', e => { const d = dita.get(e.pointerId); if (!d) return; const dx = e.clientX - d.x, dy = e.clientY - d.y; d.x = e.clientX; d.y = e.clientY; mosso += Math.hypot(dx, dy); if (dita.size === 2) { z = lim(dist() / pin, 1, 4); zoom.value = z; } else { const w = sch.clientWidth, k = 1.9 * Math.max(1, w / 700) / Math.sqrt(z); x = lim(x + dx * k / w, 0, .985); y = lim(y + dy * k / sch.clientHeight, 0, .97); } metti(); });
    const su = e => { if (dita.delete(e.pointerId) && e.type === 'pointerup' && mosso < 6 && performance.now() - giu < 320 && !dita.size) clic(); }; on(pad, 'pointerup', su); on(pad, 'pointercancel', su);
    on(pad, 'contextmenu', e => { e.preventDefault(); destro(); });
    on(pad, 'keydown', e => { const m = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key]; if (m) { e.preventDefault(); x = lim(x + m[0] * .025, 0, .985); y = lim(y + m[1] * .04, 0, .97); metti(); } else if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); clic(); } });
    on($('#clic'), 'click', clic); on($('#destro'), 'click', destro); on(zoom, 'input', () => { z = +zoom.value; metti(); }); on(mis, 'input', () => { scala = +mis.value; metti(); });
    $$('input[name=forma]').forEach(i => on(i, 'change', () => { cur.dataset.forma = i.value; })); $$('input[name=tinta]').forEach(i => on(i, 'change', () => cur.style.setProperty('--c', ['#fff', '#c8f751', '#ff6b52', '#2230ff'][i.value])));
    on($('#scrivi'), 'input', e => { $('#eco').textContent = e.target.value; }); on(window, 'resize', metti); metti();
    /* finché nessuno tocca, il puntatore fa un giro da solo */
    let libero = !calmo; on(pad, 'pointerdown', () => { libero = false; }); on(pad, 'keydown', () => { libero = false; }); on(zoom, 'input', () => { libero = false; });
    anima(sch, t => { if (!libero) return; x = .6 + .22 * Math.sin(t / 1400); y = .5 + .24 * Math.sin(t / 900 + 1); metti(); });
  }

  /* Video: divisione in blocchi secondo il dettaglio dell'immagine */
  {
    const cv = $('#blocchi'), g = cv.getContext('2d'), src = tela(960, 540); scrivania(src.getContext('2d', { willReadFrequently: true }), 960, 540);
    const pic = tela(480, 270), pg = pic.getContext('2d', { willReadFrequently: true }); pg.drawImage(src, 0, 0, 480, 270); const d = pg.getImageData(0, 0, 480, 270).data, lum = new Float32Array(480 * 270); for (let i = 0; i < lum.length; i++) lum[i] = .3 * d[i * 4] + .59 * d[i * 4 + 1] + .11 * d[i * 4 + 2];
    const COD = [[16, 4], [64, 8], [64, 8], [128, 8]], fatti = []; let cod = 0, t0 = -1e9, ultimo = -1;
    const calcola = c => { if (fatti[c]) return fatti[c]; const [G, mi] = COD[c], out = []; const va = (x, y, s) => { const a = x >> 1, b = y >> 1, n = Math.max(1, s >> 1); let m0 = 1e9, m1 = -1e9; for (let j = b; j < Math.min(270, b + n); j++) for (let i = a; i < Math.min(480, a + n); i++) { const v = lum[j * 480 + i]; if (v < m0) m0 = v; if (v > m1) m1 = v; } return m1 - m0; }; const f = (x, y, s) => { if (x >= 960 || y >= 540) return; if (s > mi && va(x, y, s) > (c === 3 ? 34 : c === 2 ? 26 : 22)) { const h = s / 2; f(x, y, h); f(x + h, y, h); f(x, y + h, h); f(x + h, y + h, h); } else out.push([x, y, s]); }; for (let y = 0; y < 540; y += G) for (let x = 0; x < 960; x += G) f(x, y, G); return fatti[c] = out; };
    const disegna = k => { const bl = calcola(cod); g.drawImage(src, 0, 0); g.fillStyle = `rgba(10,14,70,${.34 * Math.min(1, k * 3)})`; g.fillRect(0, 0, 960, 540); g.lineWidth = 1.1; g.beginPath(); const fr = k * 1300; for (const [x, y, s] of bl) if (x + y * .6 < fr) g.rect(x + .5, y + .5, s - 1, s - 1); g.strokeStyle = '#c8f751'; g.stroke(); };
    const scrivi = () => { $('#blocco-max').textContent = `${COD[cod][0]} × ${COD[cod][0]} px`; $('#blocco-n').textContent = nf(calcola(cod).length); };
    $$('input[name=codec]').forEach(i => on(i, 'change', () => { cod = +i.value; t0 = performance.now(); scrivi(); })); scrivi(); disegna(1); let vista = false;
    anima(cv, t => { if (!vista) { vista = true; t0 = calmo ? -1e9 : t; } const k = calmo ? 1 : Math.min(1, (t - t0) / 1100); if (k === ultimo && k === 1 && cv._c === cod) return; ultimo = k; cv._c = cod; disegna(k); });
  }

  /* Audio: la stessa onda, 21 millisecondi dopo */
  {
    const cv = $('#onde'), g = cv.getContext('2d'); let colpo = -1e9; const onda = t => { const e = Math.pow(Math.max(0, Math.sin(t * .033)), 3) + .34 * Math.pow(Math.max(0, Math.sin(t * .021 + 2)), 2); return e * (.62 * Math.sin(t * .42) + .38 * Math.sin(t * .77 + 1)); };
    anima(cv, ora => {
      const w = cv.clientWidth, h = cv.clientHeight, r = Math.min(2, devicePixelRatio || 1); if (cv.width !== (w * r | 0) || cv.height !== (h * r | 0)) { cv.width = w * r; cv.height = h * r; cv._f = 0; } if (calmo && cv._f) return; cv._f = 1; g.setTransform(r, 0, 0, r, 0, 0); g.clearRect(0, 0, w, h);
      const F = 170, pas = w < 500 ? 5 : 7, n = Math.ceil(w / pas), ms = calmo ? 300 : ora * .05, rit = 21, a = h * .2; // finestra di 170 ms, rallentata 20 volte
      for (let k = 0; k < 2; k++) { const cy = h * (k ? .76 : .24); for (let i = 0; i < n; i++) { const t = ms - (1 - i / n) * F - (k ? rit : 0), v = Math.abs(onda(t)), q = Math.max(2, Math.round(v * a / 4) * 4); g.fillStyle = k ? '#c8f751' : '#f3f5ff'; g.fillRect(i * pas, cy - q, pas - 2, q * 2); } }
      const T = ms - F * .62, per = 2 * Math.PI / .033; const base = Math.floor(T / per) * per + per * .25; g.font = "700 15px 'Instrument Sans',sans-serif"; g.textAlign = 'center';
      for (let j = -1; j < 3; j++) { const pt = base + j * per, x1 = (pt - ms + F) / F * w, x2 = x1 + rit / F * w; if (x2 < -60 || x1 > w + 60) continue; g.strokeStyle = '#ff6b52'; g.lineWidth = 3; g.beginPath(); g.moveTo(x1, h * .24); g.lineTo(x1, h * .5); g.lineTo(x2, h * .5); g.lineTo(x2, h * .76); g.stroke(); g.fillStyle = '#0a0e46'; g.fillRect((x1 + x2) / 2 - 27, h * .5 - 13, 54, 26); g.fillStyle = '#fff'; g.fillText('21 ms', (x1 + x2) / 2, h * .5 + 5); }
      const kc = (ora - colpo) / 420; if (kc < 1) { g.globalAlpha = 1 - kc; g.fillStyle = '#f3f5ff'; g.fillRect(0, 0, w, h * .012); g.fillStyle = '#c8f751'; g.fillRect(0, h * .988, w, h * .012); g.globalAlpha = 1; }
    });
    let ac; on($('#ascolta'), 'click', () => { try { ac ??= new (window.AudioContext || window.webkitAudioContext)(); ac.resume(); for (let r = 0; r < 3; r++) [-1, 1].forEach((p, i) => { const t = ac.currentTime + .06 + r * .55 + i * .021, o = ac.createOscillator(), v = ac.createGain(), s = ac.createStereoPanner(); o.type = 'square'; o.frequency.setValueAtTime(i ? 1250 : 900, t); o.frequency.exponentialRampToValueAtTime(180, t + .03); v.gain.setValueAtTime(0, t); v.gain.linearRampToValueAtTime(.24, t + .001); v.gain.exponentialRampToValueAtTime(.0008, t + .05); s.pan.value = p; o.connect(v).connect(s).connect(ac.destination); o.start(t); o.stop(t + .07); }); [0, 550, 1100].forEach(d => setTimeout(() => { colpo = performance.now(); }, d + 60)); } catch { /* audio non disponibile */ } });
  }

  /* Accesso: impronta SHA-256 calcolata qui, come fa l'app (testo senza spazi ai lati) */
  {
    const inp = $('#parola'), out = $('#sha'), celle = $$('#griglia i'); celle.forEach((c, i) => c.style.setProperty('--i', i)); const col = v => { const a = ['#141a66', '#1d2590', '#2230ff', '#4a55ff', '#7b84ff', '#b6bcff', '#f3f5ff', '#ffd3b4', '#ffb08a', '#ff8d68', '#ff6b52', '#ff5a7a', '#8a2be0', '#5fae2a', '#9fd32c', '#c8f751']; return a[v]; };
    const fai = async () => { const p = inp.value.trim(); if (!crypto.subtle) return; const b = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(p))), hx = [...b].map(v => v.toString(16).padStart(2, '0')).join(''); if (inp.value.trim() !== p) return; out.textContent = hx.replace(/(.{8})(?=.)/g, '$1 '); celle.forEach((c, i) => c.style.setProperty('--c', col(parseInt(hx[i], 16)))); };
    on(inp, 'input', fai); fai();
  }

  /* Fuori casa: porta, UPnP e CGNAT */
  {
    const box = $('#porta'), cv = $('canvas', box), g = cv.getContext('2d'), up = $('#upnp'), cg = $('#cgnat'), st = $('#stato-porta'); let ap = 0, cn = 0; const pk = Array.from({ length: 26 }, (_, i) => ({ y: ((i * 37) % 23) / 23, v: .16 + ((i * 13) % 9) / 60, x: ((i * 29) % 26) / 26, c: ['#c8f751', '#f3f5ff', '#ff9e78', '#8f9bff'][i % 4], r: 0 }));
    const L = { it: 1 }; const testi = JSON.parse(box.dataset.testi || '{}');
    const agg = () => { const s = cg.checked ? (up.checked ? 'bloccata' : 'chiusa') : up.checked ? 'aperta' : 'chiusa'; box.dataset.stato = s; st.dataset.s = s; st.textContent = testi[s]; }; on(up, 'change', agg); on(cg, 'change', agg); agg(); let pr = 0;
    anima(box, ora => {
      const w = 180, h = Math.max(50, Math.round(180 * cv.clientHeight / Math.max(1, cv.clientWidth))); if (cv.width !== w || cv.height !== h) { cv.width = w; cv.height = h; } const dt = calmo ? .02 : Math.min(.05, (ora - pr) / 1000); pr = ora; ap += ((up.checked ? 1 : 0) - ap) * (calmo ? 1 : .12); cn += ((cg.checked ? 1 : 0) - cn) * (calmo ? 1 : .12);
      const R = Math.round, mx = R(w * .5), cx = R(w * .27), my = R(h * .5), va = R(ap * 7); g.clearRect(0, 0, w, h); const q = (x, y, a, b, c) => { g.fillStyle = c; g.fillRect(R(x), R(y), R(a), R(b)); };
      for (let i = 0; i < 5; i++) q(4 + i * 6, h * .2 + ((i * 17) % 7) * h * .08, 4, 4, '#2c3596'); // Internet
      if (cn > .02) { const hh = h * cn; for (let y = 0; y < hh; y += 6) { q(cx, y, 6, 5, y / 6 & 1 ? '#ff6b52' : '#d4351f'); q(cx + 6, y, 3, 5, '#8f1f10'); } }
      for (let y = 0; y < h; y += 6) if (Math.abs(y + 2.5 - my) > va) { q(mx - 4, y, 9, 5, y / 6 & 1 ? '#3a45c9' : '#2c3596'); }
      if (ap > .5) { q(mx - 4, my - va - 1, 9, 2, '#c8f751'); q(mx - 4, my + va, 9, 2, '#c8f751'); }
      const px = w - 34; q(px, my - 13, 30, 20, '#05072a'); q(px + 2, my - 11, 26, 16, up.checked && !cg.checked ? '#ff9e78' : '#141a66'); if (up.checked && !cg.checked) { q(px + 2, my, 26, 5, '#c8f751'); q(px + 17, my - 8, 5, 5, '#fff6e6'); } q(px + 12, my + 7, 6, 4, '#05072a'); q(px + 6, my + 11, 18, 2, '#05072a');
      for (const p of pk) { const dir = p.r > 0 ? -1 : 1; p.x += p.v * dt * dir * (p.r > 0 ? .8 : 1); if (p.r > 0) p.r -= dt; const mira = up.checked && !cg.checked, yy = mira || p.x > .5 ? .5 + (p.y - .5) * Math.max(.1, Math.abs(.5 - Math.min(p.x, .5)) * 2) : p.y; if (cg.checked && p.x > cx / w - .015 && p.x < cx / w + .06 && p.r <= 0) p.r = .5 + p.y * .5; if (p.x > .465 && p.x < .53 && !mira && p.r <= 0) p.r = .7 + p.y * .6; if (p.x > .83 || p.x < -.03) { p.x = -.02; p.r = 0; } q(p.x * w, yy * (h - 4), 3, 3, p.r > 0 ? '#ff6b52' : p.c); }
    });
  }
  return ora => { for (const [el, f] of vivi) if (vede.has(el)) f(ora); };
}
