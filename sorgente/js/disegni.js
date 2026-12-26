// Le schermate disegnate su canvas: sfondo del desktop, app Host, app Telefono.
const T = "Anybody,'Arial Black',sans-serif", S = "'Instrument Sans',system-ui,sans-serif", M = "'Martian Mono',monospace";
export const tela = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };

// Paesaggio a gradini: è l'immagine che si scompone in pixel e viaggia lungo il nastro.
export function sfondo(g, w, h) {
  const u = w / 160, H = h / u;
  const q = (x, y, a, b, c) => { g.fillStyle = c; g.fillRect(Math.round(x * u), Math.round(y * u), Math.ceil(a * u), Math.ceil(b * u)); };
  const cielo = ['#ff7d5c', '#ff8d68', '#ff9e78', '#ffb08a', '#ffc29e', '#ffd3b4', '#ffe2ca'];
  for (let i = 0; i < 7; i++) q(0, i * H * .1, 160, H * .1 + 1, cielo[i]);
  for (let y = 0; y < H * .72; y++) for (let x = (y * 7) % 3; x < 160; x += 3) { const b = y / (H * .1); if (b % 1 > .72 && ((x + y) & 1)) q(x, y, 1, 1, cielo[Math.min(6, (b | 0) + 1)]); }
  const cx = 112, cy = H * .36, r = 17;
  for (let y = -r; y <= r; y++) { const l = Math.floor(Math.sqrt(r * r - y * y)); q(cx - l, cy + y, 2 * l, 1, y > 6 && y % 4 === 0 ? '#ffc29e' : '#fff6e6'); }
  const onda = (base, amp, f, p, c, c2) => { for (let x = 0; x < 160; x++) { const y = Math.round(H * base - amp * (Math.sin(x * f + p) + .5 * Math.sin(x * f * 2.3 + p * 2))); q(x, y, 1, H - y, c); q(x, y, 1, 2, c2); } };
  onda(.6, 5, .045, .4, '#ff5a7a', '#ff86a0');
  onda(.68, 6, .038, 2.4, '#8a2be0', '#b266ff');
  onda(.78, 5, .05, 4.1, '#2230ff', '#5c68ff');
  onda(.9, 3.4, .06, 1.2, '#c8f751', '#e6ffa0');
  for (let i = 0; i < 90; i++) { const x = (i * 53) % 160, y = H * .93 + ((i * 29) % 9); q(x, y, 1, 1, i % 3 ? '#9fd32c' : '#f0ffc0'); }
}
function barra(g, w, h) {
  const b = h * .072; g.fillStyle = 'rgba(11,14,51,.9)'; g.fillRect(0, h - b, w, b);
  ['#c8f751', '#ff6b52', '#f3f5ff', '#5c68ff', '#ffc29e'].forEach((c, i) => { g.fillStyle = c; const s = b * .46; g.fillRect(w / 2 - b * 1.9 + i * b * .8, h - b + (b - s) / 2, s, s); });
}
export function scrivania(g, w, h) { sfondo(g, w, h); finestre(g, w, h); }
// Solo finestra e barra, trasparenti: dietro si vede il mondo 3D dal vivo
export function finestre(g, w, h) {
  barra(g, w, h);
  const x = w * .07, y = h * .13, a = w * .36, b = h * .48;
  g.fillStyle = 'rgba(11,14,51,.35)'; g.fillRect(x + w * .012, y + w * .012, a, b);
  g.fillStyle = '#f3f5ff'; g.fillRect(x, y, a, b); g.fillStyle = '#0b0e33'; g.fillRect(x, y, a, h * .07);
  const col = ['#2230ff', '#ff6b52', '#0b0e33', '#8a2be0'];
  for (let i = 0; i < 8; i++) { let px = x + w * .02; const n = 2 + (i * 5) % 3; for (let k = 0; k < n; k++) { const l = w * (.03 + ((i * 7 + k * 5) % 6) * .012); if (px + l > x + a - w * .02) break; g.fillStyle = col[(i + k) % 4]; g.fillRect(px, y + h * (.105 + i * .045), l, h * .016); px += l + w * .012; } }
}
export function appHost(g, w, h, cifre, luce) {
  sfondo(g, w, h); g.fillStyle = 'rgba(11,14,51,.5)'; g.fillRect(0, 0, w, h); barra(g, w, h);
  const x = w * .1, y = h * .12, a = w * .8, b = h * .72;
  g.fillStyle = '#0a0a0b'; g.fillRect(x, y, a, b); g.fillStyle = '#1b1b20'; g.fillRect(x, y, a, h * .085);
  g.fillStyle = '#f4f2ed'; g.textBaseline = 'middle'; g.textAlign = 'left'; g.font = `600 ${h * .036}px ${S}`; g.fillText('InfinityRemote PC (Host)', x + w * .025, y + h * .045);
  g.fillStyle = '#9c9ca5'; g.font = `500 ${h * .042}px ${S}`; g.fillText('ID', x + w * .05, y + h * .19);
  g.fillStyle = luce ? '#c8f751' : '#f4f2ed'; g.font = `700 ${h * .165}px ${M}`; g.textAlign = 'left';
  const gr = [cifre.slice(0, 3), cifre.slice(3, 6), cifre.slice(6, 9)]; gr.forEach((s, i) => g.fillText(s, x + w * .05 + i * w * .255, y + h * .345, w * .225));
  g.fillStyle = luce ? '#c8f751' : '#ffc15c'; g.fillRect(x + w * .05, y + h * .525, h * .03, h * .03);
  g.fillStyle = '#f4f2ed'; g.font = `500 ${h * .042}px ${S}`; g.fillText('UDP 21116', x + w * .085, y + h * .542);
  g.fillStyle = '#2a2a31'; g.fillRect(x + w * .05, y + h * .6, a - w * .1, h * .012);
  g.fillStyle = '#c8f751'; g.fillRect(x + w * .05, y + h * .6, (a - w * .1) * (luce ? 1 : .35), h * .012);
}
function testaTel(g, w) { g.fillStyle = '#0a0a0b'; g.fillRect(0, 0, w, 2000); g.fillStyle = '#f4f2ed'; g.textBaseline = 'middle'; }
export function telConnessione(g, w, h, cifre, premuto, tasto = '', voce = 'CONNETTI AL PC') {
  testaTel(g, w); const m = w * .08; g.textAlign = 'left';
  g.fillStyle = '#c8f751'; g.fillRect(m, h * .075, w * .1, w * .1); g.fillStyle = '#0a0a0b'; g.beginPath(); const k = w * .1 / 32; [[11, 6], [11, 25], [15.2, 21.2], [18.2, 27.6], [20.8, 26.3], [17.8, 20], [23.5, 20]].forEach(([a, b], i) => g[i ? 'lineTo' : 'moveTo'](m + a * k, h * .075 + b * k)); g.fill();
  g.fillStyle = '#f4f2ed'; g.font = `800 ${w * .068}px ${T}`; g.fillText('InfinityRemote', m + w * .14, h * .075 + w * .053);
  g.fillStyle = '#9c9ca5'; g.font = `500 ${w * .05}px ${S}`; g.fillText('ID', m, h * .21);
  g.fillStyle = '#1b1b20'; g.fillRect(m, h * .235, w - 2 * m, h * .095); g.fillStyle = '#c8f751'; g.fillRect(m, h * .327, w - 2 * m, 4);
  g.fillStyle = '#f4f2ed'; g.font = `700 ${w * .108}px ${M}`; const s = cifre.replace(/(.{3})(?=.)/g, '$1 '); g.fillText(s, m + w * .03, h * .284, w - 2 * m - w * .06);
  g.fillStyle = premuto ? '#f4f2ed' : cifre.length === 9 ? '#c8f751' : '#2a2a31'; g.fillRect(m, h * .36, w - 2 * m, h * .078);
  g.fillStyle = cifre.length === 9 ? '#0a0a0b' : '#9c9ca5'; g.font = `700 ${w * .056}px ${S}`; g.textAlign = 'center'; g.fillText(voce, w / 2, h * .401, w * .78);
  const tast = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', '⌫'], cw = (w - 2 * m) / 3, ch = h * .098;
  tast.forEach((t, i) => { if (!t) return; const x = m + (i % 3) * cw, y = h * .52 + (i / 3 | 0) * ch; const giu = t === tasto; g.fillStyle = giu ? '#c8f751' : '#131316'; g.fillRect(x + 3, y + 3, cw - 6, ch - 6); g.fillStyle = giu ? '#0a0a0b' : '#f4f2ed'; g.font = `600 ${w * .085}px ${S}`; g.fillText(t, x + cw / 2, y + ch / 2 + 2); });
}
// Zona dello schermo del telefono dove compare il PC (in frazioni dell'altezza)
export const VISTA = { alto: .115, basso: .115 + (.406 * 9 / 16) / .878 };
export function telSessione(g, w, h, scr) {
  testaTel(g, w); g.textAlign = 'left'; g.font = `600 ${w * .056}px ${M}`; g.fillText('847 ••• 722', w * .06, h * .075, w * .56);
  g.fillStyle = '#c8f751'; g.fillRect(w * .73, h * .058, w * .21, h * .034); g.fillStyle = '#0a0a0b'; g.font = `700 ${w * .046}px ${S}`; g.textAlign = 'center'; g.fillText('P2P', w * .835, h * .076);
  const y0 = h * VISTA.alto, y1 = h * VISTA.basso; g.clearRect(0, y0, w, y1 - y0); g.drawImage(scr, 0, y0, w, y1 - y0);
  g.fillStyle = '#131316'; g.fillRect(0, y1 + h * .015, w, h * .46);
  g.fillStyle = '#3a45c9'; for (let y = y1 + h * .035; y < y1 + h * .46; y += h * .022) for (let x = w * .05; x < w * .97; x += h * .022) g.fillRect(x, y, 2.4, 2.4);
  const by = y1 + h * .49; [['#1b1b20', 0], ['#1b1b20', 1]].forEach(([c, i]) => { g.fillStyle = c; g.fillRect(w * .03 + i * w * .48, by, w * .46, h * .075); });
  ['#c8f751', '#f4f2ed', '#f4f2ed', '#f4f2ed'].forEach((c, i) => { g.fillStyle = c; g.fillRect(w * (.14 + i * .22), by + h * .105, w * .07, w * .07); });
}
// PC che guarda lo schermo del telefono (collegamento PC → telefono)
export function pcConTelefono(g, w, h) {
  sfondo(g, w, h); g.fillStyle = 'rgba(11,14,51,.62)'; g.fillRect(0, 0, w, h); barra(g, w, h);
  const a = h * .4, b = h * .84, x = (w - a) / 2, y = h * .04; const c = tela(320, 692), k = c.getContext('2d'); telHome(k, 320, 692);
  g.fillStyle = '#0a0a0b'; g.fillRect(x - 6, y - 6, a + 12, b + 12); g.drawImage(c, x, y, a, b);
}
export function telHome(g, w, h) {
  const c = tela(1024, 576); sfondo(c.getContext('2d'), 1024, 576); g.drawImage(c, 480, 0, 268, 576, 0, 0, w, h);
  g.fillStyle = '#0b0e33'; g.textAlign = 'center'; g.textBaseline = 'middle'; g.font = `800 ${w * .27}px ${T}`; g.fillText('21:44', w / 2, h * .2);
  const cc = ['#c8f751', '#2230ff', '#ff6b52', '#f3f5ff', '#8a2be0', '#0b0e33', '#f3f5ff', '#c8f751'];
  cc.forEach((q, i) => { g.fillStyle = q; g.fillRect(w * (.09 + (i % 4) * .22), h * (.66 + (i / 4 | 0) * .12), w * .15, w * .15); });
}
export function freccia(g, s) {
  const k = s / 24; g.lineJoin = 'miter'; g.beginPath(); [[3, 2], [3, 19], [7.4, 15.4], [10.4, 22], [13.6, 20.6], [10.7, 14.2], [16.4, 14.2]].forEach(([a, b], i) => g[i ? 'lineTo' : 'moveTo'](a * k, b * k)); g.closePath();
  g.lineWidth = 3.2 * k; g.strokeStyle = '#0b0e33'; g.stroke(); g.fillStyle = '#fff'; g.fill();
}

// Figure che lo sciame di pixel compone (il grigio resta più sottile)
export function segno(g, Q, che) {
  const r = (x, y, a, b) => g.fillRect(x, y, a, b);
  if (che === 'freccia') { r(17, 4, 12, 18); for (let i = 0; i < 9; i++) r(7 + i * 2 - (i ? 0 : 0), 20 + i * 1.6, 32 - i * 4, 2.6); r(5, 38, 36, 5); r(5, 32, 5, 8); r(36, 32, 5, 8); }
  if (che === 'monitor') { r(2, 6, 42, 27); r(20, 33, 6, 6); r(12, 39, 22, 4); g.globalCompositeOperation = 'source-atop'; g.fillStyle = '#888'; r(5, 9, 36, 21); g.globalCompositeOperation = 'source-over'; }
  if (che === 'telefono') { r(11, 1, 24, 44); g.globalCompositeOperation = 'source-atop'; g.fillStyle = '#888'; r(14, 6, 18, 32); g.clearRect(20, 40, 6, 2); g.globalCompositeOperation = 'source-over'; }
  if (che === 'domanda') { g.font = "900 58px Anybody,'Arial Black',sans-serif"; g.textAlign = 'center'; g.textBaseline = 'alphabetic'; g.fillText('?', Q / 2, 43); }
}
