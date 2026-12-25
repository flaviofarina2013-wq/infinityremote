// Il campo: una griglia di pixel giganti che colora lo sfondo. Ogni sezione dichiara il suo
// colore con data-campo; ai confini i pixel si mescolano con una matrice di Bayer.
const TINTE = { cobalto: ['#1a24dd', '#2230ff', '#2230ff', '#3644ff'], notte: ['#080b3a', '#0a0e46', '#0a0e46', '#10155a'], lime: ['#bdec45', '#c8f751', '#c8f751', '#d3fb6c'], allarme: ['#b52a18', '#d4351f', '#d4351f', '#dc4a33'] };
const B8 = (() => { let m = [[0]]; for (let k = 0; k < 3; k++) { const n = m.length, r = []; for (let y = 0; y < 2 * n; y++) { r[y] = []; for (let x = 0; x < 2 * n; x++) r[y][x] = 4 * m[y % n][x % n] + [[0, 2], [3, 1]][y / n | 0][x / n | 0]; } m = r; } return new Float32Array(m.flat().map(v => (v + .5) / 64)); })();
const num = h => { const n = parseInt(h.slice(1), 16); return 0xff000000 | (n & 255) << 16 | (n & 0xff00) | n >> 16; };
const PAL = Object.fromEntries(Object.entries(TINTE).map(([k, v]) => [k, v.map(num)]));

export function creaCampo(calmo) {
  const c = document.createElement('canvas'); c.id = 'campo'; c.setAttribute('aria-hidden', 'true'); document.body.prepend(c);
  const g = c.getContext('2d', { alpha: false }); let img, buf, nc, nr, cella = 12, vh = 1, ultimo = 0, sporco = true, sezioni = [];
  const onde = []; let caldo = new Float32Array(1), altro = caldo, scia = 0, ult = null; let piena = null; // {sez, tinta, x, y, t0, da}
  const misura = () => { const w = innerWidth, p = document.createElement('div'); p.style.cssText = 'position:fixed;height:100lvh;width:0'; document.body.append(p); vh = Math.max(p.offsetHeight, innerHeight); p.remove(); cella = w < 700 ? 10 : 14; nc = Math.ceil(w / cella); nr = Math.ceil(vh / cella); c.width = nc; c.height = nr; c.style.width = nc * cella + 'px'; c.style.height = nr * cella + 'px'; img = g.createImageData(nc, nr); buf = new Uint32Array(img.data.buffer); caldo = new Float32Array(nc * nr); altro = new Float32Array(nc * nr); sporco = true; };
  const raccogli = () => { sezioni = [...document.querySelectorAll('[data-campo]')]; sporco = true; };
  function disegna(ora, su) {
    if (!sporco && ora - ultimo < (onde.length || scia > .02 || piena?.viva ? 16 : calmo ? 1e9 : 70)) return; ultimo = ora; sporco = false;
    const t = calmo ? 3 : ora / 1000, zone = [];
    for (const s of sezioni) { const r = s.getBoundingClientRect(); if (r.bottom > -200 && r.top < vh + 200) zone.push([r.top, r.bottom, PAL[s.dataset.campo], s]); }
    if (!zone.length) return;
    for (let i = onde.length; i--;) if (ora - onde[i].t0 > 1500) onde.splice(i, 1);
    if (scia > .02) { scia *= .955; for (let y = 1; y < nr - 1; y++) for (let x = 1; x < nc - 1; x++) { const i = y * nc + x; altro[i] = (caldo[i] * 2 + caldo[i - 1] + caldo[i + 1] + caldo[i - nc] + caldo[i + nc]) * .1615; } [caldo, altro] = [altro, caldo]; }
    const banda = 110; let raggio = 0, pp = null, pd = null;
    if (piena) { raggio = (ora - piena.t0) * 1.9; pp = PAL[piena.tinta]; pd = PAL[piena.da]; piena.viva = raggio < 2600; }
    for (let y = 0; y < nr; y++) {
      const py = (y + .5) * cella; let z = zone.findIndex(q => py < q[1]); if (z < 0) z = zone.length - 1;
      const q = zone[z]; let altra = null, mix = 0;
      if (z + 1 < zone.length && q[1] - py < banda) { altra = zone[z + 1]; mix = .5 - (q[1] - py) / banda / 2; }
      else if (z > 0 && py - q[0] < banda) { altra = zone[z - 1]; mix = .5 - (py - q[0]) / banda / 2; }
      for (let x = 0; x < nc; x++) {
        const px = (x + .5) * cella, b = B8[(y & 7) * 8 + (x & 7)];
        let v = 1.5 + .85 * Math.sin(px * .0042 + t * .32 + Math.sin((py + su * .35) * .0031) * 1.6) + .75 * Math.sin((py + su * .35) * .0058 - t * .26 + px * .0016);
        for (const o of onde) { const d = Math.hypot(px - o.x, py - o.y) - (ora - o.t0) * .75; if (d < 60 && d > -90) v += (d > 0 ? 1 - d / 60 : 1 + d / 90) * 2.6 * (1 - (ora - o.t0) / 1500); }
        if (scia > .02) v += caldo[y * nc + x] * 2.4;
        const chi = altra && b < mix ? altra : q; let pal = chi[2];
        if (piena && chi[3] === piena.sez) { const d = Math.hypot(px - piena.x, py - piena.y); pal = d + b * 170 < raggio ? pp : pd; }
        let k = v | 0; if (v - k > b) k++; buf[y * nc + x] = pal[k < 0 ? 0 : k > 3 ? 3 : k];
      }
    }
    g.putImageData(img, 0, 0);
  }
  misura();
  return { disegna, misura, raccogli, tocca: () => { sporco = true; }, passa: (x, y) => { if (calmo) return; const p = ult || [x, y], n = Math.min(12, 1 + Math.hypot(x - p[0], y - p[1]) / cella | 0); for (let k = 1; k <= n; k++) { const cx = Math.floor((p[0] + (x - p[0]) * k / n) / cella), cy = Math.floor((p[1] + (y - p[1]) * k / n) / cella); for (let j = -1; j < 2; j++) for (let i = -1; i < 2; i++) { const q = (cy + j) * nc + cx + i; if (cx + i > 0 && cx + i < nc - 1 && cy + j > 0 && cy + j < nr - 1) caldo[q] = Math.min(1.4, caldo[q] + (i || j ? .3 : .6)); } } ult = [x, y]; scia = 1; }, lascia: () => { ult = null; }, onda: (x, y) => { if (!calmo) { onde.push({ x, y, t0: performance.now() }); if (onde.length > 4) onde.shift(); } },
    allaga: (sez, tinta, x, y, subito) => { const da = piena?.sez === sez ? piena.tinta : sez.dataset.campo; piena = { sez, tinta, da, x, y, t0: calmo || subito ? -1e6 : performance.now(), viva: true }; sporco = true; }, asciuga: () => { piena = null; sporco = true; } };
}
