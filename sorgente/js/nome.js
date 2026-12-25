// Il nome gigante: ogni lettera cambia larghezza (asse wdth) ma la riga riempie sempre lo schermo.
export function creaNome(calmo) {
  const box = document.createElement('div'); box.id = 'nome'; box.setAttribute('aria-hidden', 'true');
  const righe = ['INFINITY', 'REMOTE'].map(p => { const d = document.createElement('div'); const l = [...p].map(c => { const s = document.createElement('span'); s.textContent = c; s.style.setProperty('--k', d.childElementCount); d.append(s); return { s, a: [], w: 100, v: 0 }; }); box.append(d); return { d, l, base: 100 }; });
  document.body.prepend(box);
  let W = 1, visibile = true, x = -1, y = -1, forza = 0;
  const met = {}; // larghezza di ogni lettera per em a wdth 50, 100, 150
  function misuraLettere() {
    const p = document.createElement('span'); p.style.cssText = 'position:absolute;visibility:hidden;font:900 200px/1 Anybody'; document.body.append(p);
    for (const c of new Set('INFINITYREMOTE')) { p.textContent = c; met[c] = [50, 100, 150].map(w => { p.style.fontVariationSettings = `'wdth' ${w}`; return p.getBoundingClientRect().width / 200; }); } p.remove();
  }
  const largo = (c, w) => { const m = met[c]; return w < 100 ? m[0] + (m[1] - m[0]) * (w - 50) / 50 : m[1] + (m[2] - m[1]) * (w - 100) / 50; };
  const ALT = .73;
  function misura() {
    if (!met.I) misuraLettere(); W = innerWidth; const vh = innerHeight, stretto = W < 901, lato = stretto ? 14 : Math.max(18, W * .022), spazio = stretto ? 8 : 14;
    const tot = Math.min(stretto ? vh * .27 : vh * .56, W * .62), su = stretto ? 74 : 78; let yy = su;
    for (const r of righe) {
      const utile = W - 2 * lato; let fs = (tot - spazio) / 2 / ALT; const som = w => r.l.reduce((a, l) => a + largo(l.s.textContent, w), 0);
      const min = stretto ? 68 : 56; if (som(min) * fs > utile * .97) fs = utile * .97 / som(min); let lo = 50, hi = 150; for (let i = 0; i < 18; i++) { const m = (lo + hi) / 2; som(m) * fs > utile * .97 ? hi = m : lo = m; }
      r.base = lo; r.fs = fs; r.utile = utile; r.d.style.cssText = `left:${lato}px;width:${utile}px;font-size:${fs}px;top:${yy - fs * (1 - ALT) / 2 - fs * .02}px`; r.y = yy; r.h = fs * ALT; r.l.forEach(l => { l.w = r.l.length > 6 ? l.w : l.w; }); yy += r.h + spazio;
    }
    box.style.height = yy + 60 + 'px'; box._h = yy; prima = true;
  }
  let prima = true, ultimo = 0;
  function passo(ora, su) {
    visibile = su < (box._h || 0) + 40; if (!met.I || !visibile || ora - ultimo < 15) return; const dt = Math.min(.05, (ora - ultimo) / 1000); ultimo = ora;
    if (calmo && !prima) return; const t = ora / 1000; forza *= .97;
    for (const r of righe) {
      const n = r.l.length, bers = r.l.map((l, i) => { const cx = (i + .5) / n * r.utile; let k = calmo ? 0 : (W < 901 ? 16 : 26) * Math.sin(t * .9 - i * .75 + (r === righe[1] ? 2 : 0)); if (x >= 0 && forza > .02) { const d = (cx - x) / (r.utile * .16); k += 95 * forza * Math.exp(-d * d) * Math.exp(-Math.pow((r.y + r.h / 2 - su - y) / (r.h * 1.1), 2)); } return r.base + k; });
      const tot = d => bers.reduce((a, b, i) => a + largo(r.l[i].s.textContent, Math.max(50, Math.min(150, b + d))), 0) * r.fs;
      let lo = -110, hi = 110; for (let i = 0; i < 12; i++) { const m = (lo + hi) / 2; tot(m) > r.utile * .97 ? hi = m : lo = m; }
      const e = prima ? 1 : 1 - Math.exp(-dt * 9);
      r.l.forEach((l, i) => { const b = Math.max(50, Math.min(150, bers[i] + lo)); l.w += (b - l.w) * e; if (Math.abs(l.w - l.v) > .25) { l.v = l.w; l.s.style.fontVariationSettings = `'wdth' ${l.w.toFixed(1)}`; } });
    }
    prima = false;
  }
  return { misura, passo, punta: (a, b) => { x = a; y = b; forza = Math.min(1, forza + .25); } };
}
