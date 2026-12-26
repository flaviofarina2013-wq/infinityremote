// Lo spot "Come funziona": 56 secondi calcolati fotogramma per fotogramma.
// disegna(t) dipende solo dal tempo: per questo si può fermare, scorrere e rivedere.
// Il tempo è a 120 battute al minuto: una misura dura 2 secondi e i tagli cadono sul battito.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { carica, MAT, RUOTA, vetroTelefono } from './modelli.js';
import { creaMondo } from './mondo.js';
import { creaPalco, creaLente, quadro, FX, FZ } from './palco.js';
import { tela, scrivania, finestre, appHost, telConnessione, telSessione, freccia, VISTA } from './disegni.js';

export const DURATA = 56;
const { PI, sin, cos, min, max, abs, exp, log, sqrt, floor, hypot, tan, atan } = Math, V3 = THREE.Vector3;
const lim = (v, a = 0, b = 1) => min(b, max(a, v)), lerp = (a, b, k) => a + (b - a) * k, mix = (a, b, k) => a.map((v, i) => lerp(v, b[i], k));
const fra = (t, a, b) => lim((t - a) / (b - a)), sm = v => v * v * (3 - 2 * v), dolce = (t, a, b) => sm(fra(t, a, b));
const esce = v => v >= 1 ? 1 : 1 - Math.pow(2, -10 * v), entra = v => v * v * v, io = v => v < .5 ? 4 * v * v * v : 1 - Math.pow(-2 * v + 2, 3) / 2;
const molla = (x, d = 7, f = 13) => x <= 0 ? 0 : 1 - exp(-d * x) * cos(f * x);
const caso = n => { const s = sin(n * 127.1 + 311.7) * 43758.5453; return s - floor(s); }, rumore = t => { const i = floor(t), f = sm(t - i); return lerp(caso(i), caso(i + 1), f) * 2 - 1; };
const LIME = [.55, .93, .08], CORALLO = [1, .16, .06], COBALTO = [.05, .09, 1], PESCA = [1, .5, .24], ID = '847•••722';

/* ---------- Cifre 5x7 per il rilievo ---------- */
const F57 = { 0: '0E11131519110E', 1: '040C040404040E', 2: '0E11010204081F', 3: '1F02040201110E', 4: '02060A121F0202', 5: '1F101E0101110E', 6: '0608101E11110E', 7: '1F010204080808', 8: '0E11110E11110E', 9: '0E11110F01020C', '•': '00000E0E0E0000' };
const cifra = (g, c, x, y, k, kz = k) => { const s = F57[c]; if (!s) return; for (let r = 0; r < 7; r++) { const b = parseInt(s.slice(r * 2, r * 2 + 2), 16); for (let i = 0; i < 5; i++) if (b >> (4 - i) & 1) g.fillRect(x + i * k, y + r * kz, k, kz); } };
const RILIEVI = {
  vuoto() {},
  passi(g, t, vt) { ['1', '2', '3'].forEach((c, i) => { const a = lim(molla(t - 8 - i * .5, 8, 15), 0, 1.3) * (i ? 1 - dolce(t, 9.4, 9.75) : 1); g.fillStyle = `rgb(${lim(a / 1.3) * 255 | 0},0,0)`; if (vt) cifra(g, c, FX / 2 - 10, FZ / 2 - 50 + i * 36, 4); else cifra(g, c, FX / 2 - 48 + i * 38, FZ / 2 - 14, 4); }); },
  /* sul pavimento, visto di sbieco, i numeri sono allungati come le scritte sull'asfalto */
  id(g, t, vt) { const f = fatte(t); for (let i = 0; i < 9; i++) { const ok = i < f, c = ok ? ID[i] : String((floor(t * 20) * 7 + i * 3) % 10); g.fillStyle = ok ? '#f00' : '#4c0000'; if (vt) cifra(g, c, FX / 2 - 17 + (i % 3) * 12, FZ / 2 - 30 + floor(i / 3) * 21, 2, 2); else cifra(g, c, FX / 2 - 35 + i * 7 + floor(i / 3) * 5, FZ / 2 - 10, 1, 3); } },
  file(g, t, vt) { const d = (x, y, a, b, v) => { g.fillStyle = `rgb(${v},0,0)`; g.fillRect(x, y, a, b); }; for (const [x, y, v] of vt ? [[-12, 0, 255]] : [[-42, 3, 150], [18, 3, 150], [-12, -3, 255]]) { const X = FX / 2 + x, Y = FZ / 2 - 16 + y; d(X, Y, 24, 31, v); g.clearRect(X + 17, Y, 7, 7); d(X + 17, Y + 7, 7, 1, v * .6); d(X + 16, Y, 1, 8, v * .6); for (let i = 0; i < 4; i++) { g.fillStyle = `rgb(${v * .55},255,0)`; g.fillRect(X + 4, Y + 11 + i * 4, i === 3 ? 9 : 16, 2); } } },
};
/* quante cifre dell'ID sono ferme: si bloccano a gruppi di tre sui battiti */
const fatte = t => t < 18 ? 0 : t < 19 ? 3 : t < 20 ? 6 : 9;
const battute = [22.75, 23, 23.25, 23.75, 24, 24.25, 24.75, 25, 25.25];

/* ---------- Titoli: compaiono lettera per lettera, disposti su misura per ogni lingua ----------
   x, y e corpo sono misurati su un quadro 16:9 largo quanto lo schermo; py e pcorpo valgono in verticale */
const scaletta = x => [
  { da: .95, a: 3.75, r: x.li, x: .5, y: .775, corpo: .07, all: 'c', py: .72 },
  { da: 5, a: 7.8, r: x.qui, x: .07, y: .5, corpo: .092, larg: .56, py: .2, pall: 'c' },
  { da: 8.05, a: 9.7, r: x.tre, x: .5, y: .78, corpo: .066, all: 'c', py: .86, modo: 'batte' },
  { da: 10.5, a: 13.3, r: x.p1, x: .07, y: .5, corpo: .066, n: '1', larg: .4, py: .74 },
  { da: 13.5, a: 15.8, r: x.p1b, x: .07, y: .5, corpo: .066, larg: .4, py: .76 },
  { da: 16.3, a: 18.3, r: x.p2, x: .07, y: .5, corpo: .062, n: '2', larg: .37, py: .74 },
  { da: 19, a: 21.8, r: x.p2b, x: .07, y: .39, corpo: .044, larg: .26, py: .085, pall: 'c' },
  { da: 22.3, a: 25.5, r: x.p3, x: .07, y: .5, corpo: .06, n: '3', larg: .44, py: .15 },
  { da: 28.02, a: 29.85, r: x.diretto, x: .5, y: .785, corpo: .066, all: 'c', py: .79, modo: 'batte' },
  { da: 30, a: 31.8, r: x.cifrato, x: .5, y: .785, corpo: .066, all: 'c', py: .79, modo: 'batte' },
  { da: 35.85, a: 37.2, r: x.mano, x: .07, y: .5, corpo: .064, larg: .46, py: .84 },
  { da: 37.5, a: 39.2, r: x.tocchi, x: .56, y: .5, corpo: .078, larg: .4, py: .15, pall: 'c' },
  { da: 39.35, a: 41.8, r: x.succede, x: .07, y: .5, corpo: .07, larg: .36, py: .84, pall: 'c' },
  { da: 42.2, a: 43.8, r: x.chiusa, x: .5, y: .785, corpo: .066, all: 'c', py: .79, modo: 'batte' },
  { da: 44, a: 45.85, r: x.server, x: .5, y: .785, corpo: .066, all: 'c', py: .79 },
  { da: 46, a: 46.96, r: x.video, x: .07, y: .5, corpo: .12, larg: .7, modo: 'taglio', py: .8 },
  { da: 47, a: 47.96, r: x.audio, x: .5, y: .255, corpo: .1, all: 'c', modo: 'taglio', py: .2 },
  { da: 48, a: 48.96, r: x.file, x: .5, y: .765, corpo: .1, all: 'c', modo: 'taglio', py: .8 },
  { da: 49, a: 49.96, r: x.pcpc, x: .5, y: .785, corpo: .066, all: 'c', modo: 'taglio', py: .82 },
  { da: 51.9, a: 99, r: 'InfinityRemote', x: .5, y: .74, corpo: .088, all: 'c', py: .6, lime: 1 },
  { da: 53, a: 99, r: x.gratis, x: .5, y: .848, corpo: .028, all: 'c', py: .665, pcorpo: .055, sottile: 1 },
];

/* ---------- La regia: ogni inquadratura è una funzione del tempo ---------- */
const vuoto = () => ({
  cam: [0, 2, 8], mira: [0, 1, 0], fov: 30, rollio: 0, quadro: [0, 0], fuoco: null, apre: 0, mano: 1,
  M: null, F: null, S: null, L: null, host: 0, ov: 1, conn: 0, onM: 1, onF: 1, gM: 1, gF: 1, disegno: -1, dito: null,
  key: [-.4, .7, -.6], keyC: [.1, .13, .5], env: .5, envR: 0, neb: [.006, .008, .05], nebK: .062, cielo: [.05, .07, .34], alb: [.03, .04, .15], lucido: 1.3, pri: 0, nucleo: 1, fascio: 0,
  mare: 1, semi: 0, onde: [], vie: [], ril: null, muro: null, eq: 0, piedi: [], bande: 1,
  sciame: null, polvere: .5, esp: 1, bag: .75, str: .45, nero: 0, lampo: 0, lampoC: [1, 1, 1], zoom: 0, velo: [0, 0], vig: 1, volo: null,
});
const PC = { p: [-3.3, 0, -.9], ry: .42, s: 1.25 }, TEL = { p: [3.3, 1.32, .9], ry: -.42, rx: -.05, s: 1.75 }, SRV = { p: [0, 0, -2.7], s: 1.25 };
const vetro = (o, w = [2.5, 1.406], loc = [0, .04, .05]) => { const c = cos(o.ry || 0), s = sin(o.ry || 0), y0 = (o.h ?? 1.42) * o.s; return { c: [o.p[0] + (loc[0] * c + loc[2] * s) * o.s, o.p[1] + y0 + loc[1] * o.s, o.p[2] + (loc[2] * c - loc[0] * s) * o.s], n: [s, 0, c], w: w[0] * o.s, h: w[1] * o.s }; };
const davanti = (v, d, su = 0) => [v.c[0] + v.n[0] * d, v.c[1] + su, v.c[2] + v.n[2] * d];

function stato(t, P, asp) {
  const s = vuoto(), L = (a, b) => typeof a === 'number' ? lerp(a, b, P) : mix(a, b, P);
  /* gradi reali in verticale: in orizzontale conta la larghezza, così il quadro è lo stesso su ogni schermo */
  const gradi = f => 2 * atan(tan(f * PI / 360) * lerp(16 / 9 / min(asp, 2.39), 1, P)) * 180 / PI, copri = (v, f) => min(v.h, v.w / asp) / 2 / tan(gradi(f) * PI / 360);
  const base = o => s.piedi.push([o.p[0], o.p[2] + .4, 1.7 * o.s, 1.15 * o.s, 0, .5]), tondo = o => s.piedi.push([o.p[0], o.p[2], .72 * o.s, .72 * o.s, 0, .5]), punta = o => s.piedi.push([o.p[0], o.p[2], .5, .5, .22, .3]);
  /* due schermi in vista: la disposizione che torna per tutto il racconto */
  const insieme = () => { const k = L(1, .46); s.M = { ...PC, p: [PC.p[0] * k, 0, L(-.9, -2.6)], ry: L(.42, .2), s: L(1.25, 1) }; s.F = { ...TEL, p: [TEL.p[0] * k, L(1.32, 1.12), L(.9, 1.5)], ry: L(-.42, -.24), s: L(1.75, 1.5) }; s.S = { ...SRV, p: [L(0, 1.2), 0, L(-2.7, -3.4)] }; base(s.M); punta(s.F); tondo(s.S); return [s.M.p[0], s.M.p[2] + .5, s.F.p[0], s.F.p[2]]; };
  const strada = (x0, a, larg = .17, alt = .16, col = LIME) => s.vie.push([x0[0], x0[1], x0[2], x0[3], 0, a, larg, alt, col]);

  if (t < 8) { /* 1. Il tuo PC è lì. Tu sei qui. */
    const on = fra(t, .55, .95), v = dolce(t, 4, 5.1), k = t / 8; s.M = { p: [0, 0, -7], ry: 0, s: 1.25 }; s.onM = on; s.gM = on * (1 + 2.2 * exp(-(t - .6) * 5) * (t > .6 ? 1 : 0)) * 1.1;
    s.cam = [lerp(.7, -.1, sm(k)), lerp(.4, 1.02, v), lerp(5.4, 3, fra(t, 0, 4)) + v * L(1.9, 3.2)]; s.mira = [0, lerp(L(.84, 1.1), L(1.12, 1.3), v), -7]; s.fov = L(28, 40);
    s.env = .16 + v * .5; s.envR = 2.2 - v * 1.6 + t * .05; s.keyC = [.02, .03, .14]; s.cielo = [.012, .016, .09]; s.neb = [.0025, .003, .022]; s.nebK = .052; s.mare = .7; s.polvere = .3 + .5 * on; s.nero = 1 - fra(t, .1, .7); s.str = .8; s.lucido = 3.2;
    const fz = lerp(s.cam[2] + 7, L(2.35, 2.6), io(fra(t, 4.7, 5.5))); s.fuoco = fz; s.apre = L(34, 26);
    if (t > 3.9) { const e = esce(fra(t, 4, 5.6)); s.F = { p: [s.cam[0] + L(.6, 0), lerp(-.9, L(1, .8), e) + .012 * sin(t * 1.7), s.cam[2] - L(2.45, 2.7)], ry: lerp(-1.5, L(-.36, -.12), e), rx: -.06, rz: lerp(.3, .02, e), s: L(1.02, .98) }; s.onF = fra(t, 5.05, 5.4); s.gF = .75; }
    s.piedi.push([0, -6.5, 2.2, 1.5, 0, .55]);
  } else if (t < 10) { /* 2. Tre passaggi, in rilievo sul pavimento */
    const x = t - 8, g = entra(fra(t, 9.45, 10)); s.cam = mix([.5 - x * .25, L(11.9, 24), L(4.3, 7)], L([-3.6, 1.2, 2.4], [0, 1.4, -1.2]), g); s.mira = mix([0, 0, L(.42, .9)], L([-3.9, .4, 0], [0, .4, -3.4]), g); s.fov = L(33, 34); s.ril = { a: 'passi', k: 0, h: 1.15, e: .85, c: [0, 0], col: LIME }; s.mare = .55; s.keyC = [.25, .3, .95]; s.key = [-.55, .5, -.6]; s.cielo = [.03, .045, .26];
    for (let i = 0; i < 3; i++) if (x > i * .5) s.onde.push([L((-48 + i * 38 + 10) * .1, 0), L(0, (-36 + i * 36) * .1), x - i * .5, .5, LIME, 6.5]); s.zoom = g * .22; s.apre = 5; s.bag = .6; s.semi = .4; s.nebK = L(.062, .034);
  } else if (t < 16) { /* 3. Avvia il server */
    const x = t - 10, su = esce(fra(t, 10, 11.7)), acc = t > 12 ? 1 : 0, a = lerp(-1.05, .32, sm(x / 6)), R = L(lerp(6.7, 5.7, x / 6), 7.4); s.S = { p: [0, lerp(-2.3, 0, su), 0], s: 1.3 }; s.cam = [R * sin(a), lerp(.7, 1.9, sm(x / 6)), R * cos(a)]; s.mira = [0, L(.98, .9), 0]; s.fov = L(32, 34); s.quadro = [L(.17, 0), L(0, .1)];
    s.nucleo = .25 + acc * (1 + 2.6 * exp(-(t - 12) * 3)); s.pri = acc * (4.5 + 13 * exp(-(t - 12) * 2.6)); s.fascio = acc * (.24 + .9 * exp(-(t - 12) * 2.2)); s.env = .42 + acc * .2; s.envR = 1 + x * .22; s.keyC = [.05, .07, .3]; s.cielo = acc ? [.045, .07, .26] : [.018, .024, .13]; s.apre = L(17, 12); s.semi = acc * fra(t, 12, 13.5) * .8; s.polvere = .5 + acc * .5;
    s.onde.push([0, 0, x, .7 * (1 - fra(x, 1, 2.2)), [.08, .13, .5], 1.8]); if (acc) { s.onde.push([0, 0, t - 12, 1.1, LIME, 5.2]); s.onde.push([0, 0, t - 12.5, .6, LIME, 5.2]); s.onde.push([0, 0, t - 14, .45, LIME, 4.6]); } s.piedi.push([0, 0, .98, .98, 0, .6]);
    s.M = { p: [L(-3.1, -1), 0, L(-5.6, -5.4)], ry: L(.24, .1), s: 1.25 }; s.onM = fra(t, 13.9, 14.3); s.gM = .8; s.host = 1; base(s.M);
  } else if (t < 22) { /* 4. Apri l'app sul PC: compare l'ID */
    const x = t - 16, g = io(fra(t, 17.7, 20)); s.M = { p: [0, 0, -1.6], ry: 0, s: 1.25 }; s.host = 1; s.gM = 1.1;
    s.cam = mix(L([-2.9 + x * .3, .85 + x * .1, 5 - x * .22], [-1.3 + x * .1, 1.3, 7.6]), L([.8 - x * .1, 6.6, 9.9 - x * .05], [.4, 11, 10.6]), g); s.mira = mix(L([0, 1.4, -1.6], [0, 1.7, -1.6]), L([0, .8, .1], [0, .2, .9]), g); s.fov = L(34, 38); s.quadro = [L(.17, 0) * (1 - g), L(0, .1) * (1 - g)]; s.apre = lerp(16, 6, g);
    s.ril = { a: 'vuoto', b: 'id', k: fra(t, 17.6, 18.6), h: .24, e: 1.05, c: [0, L(17, 30)], col: LIME }; for (const b of [18, 19, 20]) if (t > b) s.onde.push([L(b === 18 ? -2.6 : b === 19 ? 0 : 2.6, 0), L(2, b === 18 ? .9 : b === 19 ? 3 : 5.1), t - b, b === 20 ? .4 : .2, [.06, .12, .7], 5.5]);
    s.keyC = [.1, .14, .55]; s.key = [.5, .55, -.65]; s.env = .55; s.envR = 2 + x * .12; s.mare = .55; s.semi = .2; s.lucido = 1.7; s.piedi.push([0, -1.1, 2.15, 1.45, 0, .55]); s.nebK = L(.055, .036);
  } else if (t < 26.5) { /* 5. Scrivi l'ID sul telefono */
    const x = t - 22, g = io(fra(t, 25.15, 25.95)); s.F = { p: [0, 1.35, 0], ry: lerp(-.5, -.16, sm(fra(t, 22, 25))) * (1 - g * .4), rx: -.1, rz: 0, s: 2 }; s.conn = 1; s.gF = 1;
    s.cam = mix(L([1.05 - x * .2, .96 + x * .08, 2.95 - x * .06], [.35 - x * .08, 1.2, 4.6]), L([.1, 1.42, 1.75], [.05, 1.4, 2.7]), g); s.mira = mix(L([0, 1.27, 0], [0, 1.24, 0]), [0, 1.52, 0], g); s.fov = L(33, 34); s.quadro = [L(.19, 0) * (1 - g), L(0, -.13) * (1 - g)]; s.apre = 15; s.env = .9; s.envR = .6 + x * .3; s.keyC = [.08, .1, .45]; s.semi = .3; s.polvere = .7;
    if (t > 26) s.onde.push([0, 0, t - 26, 1, LIME, 9]); for (const b of battute) if (t > b && t < b + 1.6 && s.onde.length < 4) s.onde.push([0, .2, t - b, .28, LIME, 3.4]); s.piedi.push([0, 0, .5, .5, .22, 0]); s.nero = t > 26 ? fra(t, 26.06, 26.2) : 0; s.lampo = t > 26 ? exp(-(t - 26) * 18) * .9 : 0; s.lampoC = [.784, .969, .318];
  } else if (t < 28) { /* 6. Il segnale corre: telefono, server, PC */
    const v = insieme(), S = s.S.p, a = [v[2], v[3]], b = [S[0], S[2]], c = [v[0], v[1]], k1 = sm(fra(t, 26.5, 27.25)), k2 = sm(fra(t, 27.25, 28)), due = t >= 27.25, da = due ? b : a, al = due ? c : b, k = due ? k2 : k1, te = [lerp(da[0], al[0], k), lerp(da[1], al[1], k)], dl = hypot(al[0] - da[0], al[1] - da[1]), d = [(al[0] - da[0]) / dl, (al[1] - da[1]) / dl];
    s.vie.push([a[0], a[1], b[0], b[1], 0, k1, .11, .1, LIME]); if (due) s.vie.push([b[0], b[1], c[0], c[1], 0, k2, .11, .1, LIME]);
    const lat = due ? lerp(1.7, .6, k2) : .55; s.cam = [te[0] - d[0] * 2 - d[1] * lat, L(.62, .85), te[1] - d[1] * 2 + d[0] * lat]; s.mira = [te[0] + d[0] * 1.8, .42, te[1] + d[1] * 1.8]; s.fov = L(48, 62); s.rollio = (due ? .5 : .55) * .12; s.zoom = .14; s.apre = 5; s.fuoco = 2.1; s.mano = 2.4; s.conn = 1; s.host = 1; s.keyC = [.05, .07, .32]; s.cielo = [.025, .034, .18]; s.pri = due ? 6 * exp(-(t - 27.25) * 2) + 1.5 : 1; s.nucleo = due ? 2.2 : .8; s.bag = 1; if (due) s.onde.push([b[0], b[1], t - 27.25, .8, LIME, 6]);
    s.lampo = due ? exp(-(t - 27.25) * 16) * .35 : exp(-(t - 26.5) * 14) * .3; s.lampoC = [.784, .969, .318];
  } else if (t < 32.35) { /* 7. Collegamento diretto, cifrato */
    const v = insieme(), x = t - 28, g = entra(fra(t, 31.5, 32.35)), BU = [.02, .04, .3]; s.host = 1 - fra(t, 28.05, 28.5); strada(v, 1, .2, .17); s.vie.push([v[2], v[3], s.S.p[0], s.S.p[2], 0, 1, .1, .07, BU], [s.S.p[0], s.S.p[2], v[0], v[1], 0, 1, .1, .07, BU]);
    const gr = vetro(s.M), e = 1 - g, dd = copri(gr, 30); s.cam = mix(L([1.1 - x * .4, 3.2 - x * .1, 11.7 - x * .3], [.2 - x * .1, 5, 16.2]), davanti(gr, dd + 1.1), g); s.mira = mix(L([0, .9, -.5], [-.28, .9, -.8]), gr.c, sm(fra(t, 31.4, 32.1))); s.fov = lerp(L(30, 34), 30, g); s.zoom = g * .2; s.apre = 6 * e;
    s.onde.push([(v[0] + v[2]) / 2, (v[1] + v[3]) / 2, x, 1, LIME, 7.5]); if (t > 30) s.onde.push([(v[0] + v[2]) / 2, (v[1] + v[3]) / 2, t - 30, .7, COBALTO, 7]); s.sciame = { q: fra(t, 28.05, 28.9), cif: dolce(t, 29.95, 30.35), arco: L(1.35, 1.6) }; s.keyC = [.12, .16, .7]; s.key = [.45, .5, -.72]; s.env = .7; s.envR = 1.4 + x * .1; s.pri = 1.2; s.nucleo = .8; s.semi = .5; s.cielo = [.045, .06, .32]; s.neb = [.008, .011, .075]; s.nebK = .054; s.lampo = exp(-x * 9) * .55; s.lampoC = [.9, 1, .75];
  } else if (t < 33) { /* 8. Dentro lo schermo */
    insieme(); const gr = vetro(s.M), q = fra(t, 32.35, 33), k = esce(q) * .5 + entra(q) * .5, d1 = copri(gr, 30); s.cam = davanti(gr, exp(lerp(log(d1 + 1.1), log(d1 * .995), k))); s.mira = gr.c; s.fov = 30; s.zoom = .2 * (1 - k); s.ov = 1 - fra(t, 32.4, 32.85); s.mano = 1 - k; s.vig = 1 - k * .6; s.keyC = [.1, .13, .6]; s.str = .1; s.bag = .4; s.bande = 1 - k;
  } else if (t < 35) { /* 9. In volo con i pixel */
    const x = (t - 33) / 2; s.volo = x; s.zoom = .025 + .1 * dolce(t, 33.8, 34.4); s.bag = .55; s.str = .15; s.vig = .7; s.mano = 0; s.bande = 0; s.ritmo = 1 - .88 * cos(4 * PI * x - 3.77); s.zoom = .015 + .055 * s.ritmo;
  } else if (t < 37.35) { /* 10. ...ed esci dal telefono */
    const x = t - 35, k = io(fra(t, 35, 36.6)); s.F = { p: [0, 1.4, 0], ry: lerp(0, -.3, k), rx: lerp(0, -.05, k), s: 2 }; const o = s.F, yv = .439 - .878 * (VISTA.alto + VISTA.basso) / 2, gr = vetro({ ...o, h: 0, ry: 0 }, [.406, .406 * 9 / 16], [0, yv, .0275]), d0 = copri(gr, 30) * .995;
    s.cam = mix([gr.c[0], gr.c[1], gr.c[2] + exp(lerp(log(d0), log(L(4.35, 6)), k))], [L(.65, .2), 1.3, gr.c[2] + L(4.25, 5.9)], sm(fra(t, 35.5, 37.35)) * .9); s.mira = mix(gr.c, [0, L(1.38, 1.4), 0], k); s.fov = 30; s.quadro = [L(.17, 0) * k, L(0, .06) * k]; s.ov = fra(t, 35.4, 35.8); s.mano = k; s.apre = 10 * k; s.env = .9; s.envR = 1.5 + x * .25; s.keyC = [.1, .13, .6]; s.semi = .5; s.vig = lerp(.7, 1, k); s.str = lerp(.15, .45, k); s.bag = lerp(.55, .75, k); s.zoom = .18 * (1 - k); s.piedi.push([0, 0, .5, .5, .22, .3]); if (x > .5) s.onde.push([0, 0, x - .5, .7, LIME, 4.5]); s.bande = sm(fra(t, 35.1, 36.2));
  } else if (t < 42) { /* 11. Tocchi qui. Succede lì. */
    const x = t - 37.35, r = io(fra(t, 38.95, 39.55)), dis = lim((t - 37.7) / 3.4); s.disegno = dis; s.dito = 1; s.M = { p: [L(1.7, .12), 0, -4.6], ry: L(-.12, 0), s: 1.45 }; s.F = { p: [L(-1.2, 0), L(1.16, .62), L(1.35, 1.2)], ry: L(.3, .1), rx: -.1, rz: L(-.03, 0), s: L(1.55, 1.55) };
    s.cam = L([lerp(-.75, .3, sm(x / 4.65)), 1.42 - x * .02, 5.15 - x * .1], [.1, lerp(1.7, 1.9, x / 4.65), 6.1]); s.mira = L([.1, 1.36, -1.6], [0, 1.5, -1]); s.fov = L(35, 40); const dF = hypot(s.cam[0] - s.F.p[0], s.cam[1] - s.F.p[1], s.cam[2] - s.F.p[2]), dM = hypot(s.cam[0] - s.M.p[0], s.cam[1] - 2, s.cam[2] - s.M.p[2]); s.fuoco = lerp(dF, dM, r); s.apre = L(22, 15);
    s.gM = 1.1; s.gF = .85; s.keyC = [.1, .14, .6]; s.key = [.6, .5, -.6]; s.env = .8; s.envR = 2.4 + x * .1; s.mare = .7; s.semi = .4; s.cielo = [.035, .048, .26]; s.vie.push([s.F.p[0], s.F.p[2] - .4, s.M.p[0], s.M.p[2] + 1.6, 0, 1, .15, .12, LIME]); s.piedi.push([s.M.p[0], s.M.p[2] + .45, 2.4, 1.6, 0, .5], [s.F.p[0], s.F.p[2], .45, .45, .2, .3]);
  } else if (t < 46) { /* 12. La strada è chiusa: passa dal server */
    const v = insieme(), x = t - 42, m = [(v[0] + v[2]) / 2, (v[1] + v[3]) / 2], mu = lim(molla(x - .02, 9, 14), 0, 1.1), okk = t > 43.75; s.S.p = [L(-1, 1.2), 0, L(-3.3, -3.4)]; s.piedi[2] = [s.S.p[0], s.S.p[2], .9, .9, 0, .5];
    s.cam = L([-4 + x * .3, 2.9 + x * .16, 10.1 - x * .2], [-1.5 + x * .25, 5.2, 15.8]); s.mira = L([-.3, .92, -.4], [-.15, .9, -1]); s.fov = L(31, 34); s.apre = 6; s.nebK = .054;
    strada(v, okk ? .44 : .44 + .56 * exp(-x * 9), .2, .17, okk ? [.12, .02, .03] : [1, .2, .06]); s.muro = [m[0], m[1], 1.05, mu * (okk ? .72 : 1)]; if (t > 43.2) { const k1 = sm(fra(t, 43.2, 43.5)), k2 = sm(fra(t, 43.5, 43.8)); s.vie.push([v[2], v[3], s.S.p[0], s.S.p[2], 0, 1, .17, .16 * k2, LIME.map(c => c * k2)], [v[0], v[1], s.S.p[0], s.S.p[2], 0, k1, .17, .16, LIME]); }
    s.sciame = okk ? { q: fra(t, 43.75, 44.2), cif: 1, rel: 1, arco: 1.2 } : { q: 1 - fra(t, 43, 43.5), cif: 1, blk: fra(x, 0, .12), arco: L(1.35, 1.6) }; s.nucleo = t > 43.2 ? 1.8 + 2.4 * exp(-(t - 43.6) * 2.5) * (t > 43.6 ? 1 : 0) : .6; s.pri = t > 43.5 ? 3.5 + 8 * exp(-(t - 43.5) * 2.4) : .7; s.fascio = okk ? .2 + .7 * exp(-(t - 43.75) * 2) : 0;
    s.keyC = okk ? [.12, .16, .7] : [.35, .06, .12]; s.key = [.45, .5, -.72]; s.env = okk ? .7 : .4; s.envR = 1.8; s.cielo = okk ? [.045, .06, .32] : [.05, .025, .12]; s.onde.push([m[0], m[1], x, .8, CORALLO, 7]); if (t > 43.5) s.onde.push([s.S.p[0], s.S.p[2], t - 43.5, 1, LIME, 6.5]); s.lampo = exp(-x * 12) * .4; s.lampoC = [1, .42, .32]; s.semi = okk ? .5 : .05; s.disegno = 1;
  } else if (t < 47) { /* 13. Video */
    const x = t - 46; s.M = { p: [L(1.1, 0), 0, 0], ry: L(-.32, -.1), s: 1.35 }; s.cam = L([-1.35 + x * .5, .85, 4 - x * .22], [-.2 + x * .1, 1.5, 11.5]); s.mira = L([.62, 1.6, 0], [0, 1.5, 0]); s.fov = L(38, 34); s.apre = 9; s.fuoco = L(4.4, 11.5); s.gM = 1.25; s.env = .8; s.envR = 1 + x; s.keyC = [.12, .15, .7]; s.zoom = .1 * exp(-x * 7); s.quadro = L([.12, 0], [0, .06]); base(s.M);
  } else if (t < 48) { /* 14. Audio */
    const x = t - 47; s.cam = L([lerp(-1.6, .4, x), 3.7, 7 - x * .5], [0, 6.4, 11]); s.mira = [0, .55, -.3]; s.fov = L(38, 42); s.eq = lim(molla(x + .02, 9, 12), 0, 1.2); s.mare = .3; s.keyC = [.14, .18, .8]; s.cielo = [.04, .055, .3]; s.apre = 7; s.bag = .9; s.zoom = .1 * exp(-x * 7);
  } else if (t < 49) { /* 15. File */
    const x = t - 48; s.cam = L([lerp(1.3, .2, x), 9.2, 6.2], [.2, 9.5, 6.6]); s.mira = [0, 0, L(.5, .2)]; s.fov = L(36, 40); s.ril = { a: 'vuoto', b: 'file', k: lim(.25 + x * 3), h: .5 + .1 * molla(x, 8, 14), e: 1.25, c: [0, 0], col: [.95, .96, 1.1] }; s.keyC = [.14, .18, .8]; s.key = [-.5, .5, -.6]; s.cielo = [.04, .055, .3]; s.apre = 6; s.onde.push([0, 0, x, .9, COBALTO, 8]); s.mare = .4; s.zoom = .1 * exp(-x * 7);
  } else if (t < 50) { /* 16. Anche da PC a PC */
    const x = t - 49; s.L = { p: [L(1.8, .5), 0, L(1, 1.6)], ry: L(-.5, -.35), s: L(1.7, 1.45) }; s.M = { p: [L(-1.75, -.4), 0, L(-1.2, -2.2)], ry: L(.35, .15), s: 1.1 }; s.cam = L([lerp(.9, .1, x), 2.3, 8.7 - x * .3], [.3, 3.2, 11]); s.mira = L([0, .86, 0], [0, 1.15, 0]); s.fov = L(34, 36); s.apre = 6; s.env = .8; s.envR = 2 + x * .4; s.keyC = [.12, .16, .7]; s.cielo = [.04, .055, .3]; s.semi = .4; s.sciame = { q: .8, cif: 1, arco: .8, portatile: 1 }; s.zoom = .1 * exp(-x * 7); base(s.M); s.piedi.push([s.L.p[0], s.L.p[2], 1.3, .95, 0, .5]);
  } else { /* 17. L'infinito: le bande si aprono e il quadro diventa pieno */
    const x = t - 50, n = esce(fra(t, 50, 51.8)), c = dolce(t, 50.2, 52.4), a = L(1.98, .93), cy = L(2.36, 3.3); s.finale = 1; s.bande = 1 - io(fra(t, 50, 51)); s.M = { p: [lerp(L(-4.6, -3), -a, n), cy - 1.42 * L(.84, .46) + .02 * sin(t * .9) - (1 - n) * 1.5, lerp(-3, -.6, n)], ry: lerp(1.6, .4, n) + .03 * sin(t * .5), s: L(.84, .46) }; s.F = { p: [lerp(L(5, 3), a + .02, n), cy + .03 * sin(t * .8 + 2) - (1 - n), lerp(3, .55, n)], ry: lerp(-2, -.4, n) + .04 * sin(t * .55 + 1), rx: -.05, rz: -.08 * n, s: L(1.72, .92) };
    s.cam = L([lerp(-2.6, 0, sm(fra(t, 50, 54))) + .25 * sin((t - 54) * .25) * fra(t, 54, 58), lerp(1.2, 2, n), lerp(7.6, 10.6, esce(fra(t, 50, 53)))], [0, 2.4, 11.8]); s.mira = L([0, 1.42, 0], [0, 2.1, 0]); s.fov = L(30, 34); s.apre = 3; s.fuoco = L(10.6, 11.8);
    s.sciame = { q: 0, inf: lim(.12 + x * .95), ia: L(2.95, 1.45), iw: L(.56, .27), c: [0, cy, 0], ir: .12 * sin(t * .3), gr: L(1.15, .85), lum: .92 }; s.neb = mix([.008, .011, .075], [.012, .026, .86], c); s.cielo = mix([.045, .06, .32], [.12, .17, 1.3], c); s.alb = mix([.03, .04, .15], [.03, .05, .75], c); s.nebK = lerp(.062, .075, c); s.keyC = mix([.12, .16, .7], [.3, .4, 1.3], c); s.key = [.3, .75, .4]; s.env = lerp(.7, 1.35, c); s.envR = 1.2 + x * .06; s.lucido = lerp(1.3, .45, c); s.vig = lerp(1, .35, c); s.semi = .5 * (1 - c); s.mare = 1.3;
    s.onde.push([0, 0, x, 1.1, LIME, 8]); s.lampo = exp(-x * 7) * .7; s.lampoC = [.9, 1, .75]; s.bag = lerp(1, .38, c); s.str = lerp(.5, .1, c); s.polvere = .4; s.disegno = 1;
  }
  s.gradi = gradi(s.fov); return s;
}
/* colpi di macchina: l'immagine vibra per un attimo */
const COLPI = [[8, .5], [8.5, .5], [9, .6], [12, 1.1], [18, .5], [19, .5], [20, .8], [28, 1.5], [30, .6], [42, 1.6], [43.55, .8], [46, .5], [47, .5], [48, .5], [49, .5], [50, 1.5]];

export async function creaFilm({ cv, testi, connetti, mobile }) {
  const ren = new THREE.WebGLRenderer({ canvas: cv, antialias: false, alpha: false, depth: false, stencil: false, powerPreference: 'high-performance' }); ren.autoClear = false; ren.toneMapping = THREE.NoToneMapping; ren.outputColorSpace = THREE.LinearSRGBColorSpace; ren.debug.checkShaderErrors = !!globalThis.__provaFilm;
  const scena = new THREE.Scene(), cam = new THREE.PerspectiveCamera(30, 1.78, .1, 60), palco = creaPalco({ mobile, scena }), lente = creaLente({ mobile });

  /* studio: poche luci lunghe, che scorrono sui bordi dei dispositivi */
  { const s = new THREE.Scene(), pm = new THREE.PMREMGenerator(ren), q = (c, i, x, y, z, a, b) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(a, b), new THREE.MeshBasicMaterial({ color: new THREE.Color(c).multiplyScalar(i), side: 2 })); m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m); };
    s.add(new THREE.Mesh(new THREE.SphereGeometry(20, 24, 16), new THREE.MeshBasicMaterial({ color: 0x070a3c, side: 1 }))); q('#ffffff', 14, 3, 8, 4, 10, 1.1); q('#9fb0ff', 9, -9, 2, 3, 1, 9); q('#c8f751', 9, 8, 1, -5, .8, 8); q('#ff6b52', 8, -7, 1, -7, .9, 8); q('#ffffff', 6, 9, 5, 5, .7, 7); q('#3a4cff', 4, 0, 3, -10, 14, 2.5); scena.environment = pm.fromScene(s, .02).texture; pm.dispose(); }
  const sole = new THREE.DirectionalLight(0xffffff, 1), lPri = new THREE.PointLight(0xb6ff3a, 0, 14, 1.7), lSch = new THREE.PointLight(0xffa078, 0, 6, 1.7); scena.add(sole, sole.target, lPri, lSch);
  /* fondale: una sfumatura verso l'orizzonte */
  const FO = { uB: { value: new V3() }, uA: { value: new V3() }, uM: { value: new THREE.Matrix4() } }, fondo = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.ShaderMaterial({ uniforms: FO, depthTest: false, depthWrite: false, vertexShader: 'varying vec3 vD;uniform mat4 uM;void main(){vec4 a=uM*vec4(position.xy,1.,1.);vD=a.xyz/a.w-cameraPosition;gl_Position=vec4(position.xy,1.,1.);}', fragmentShader: 'varying vec3 vD;uniform vec3 uA,uB;void main(){float y=normalize(vD).y;gl_FragColor=vec4(mix(uB+uA*.16*exp(-abs(y)*9.),uB*.35,smoothstep(0.,.55,y)),1.);}' })); fondo.frustumCulled = false; fondo.renderOrder = -10; scena.add(fondo);

  /* schermate */
  const G = (w, h, f) => { const c = tela(w, h); f(c.getContext('2d'), w, h); return c; }, tex = (c, x = {}) => Object.assign(new THREE.CanvasTexture(c), { colorSpace: THREE.NoColorSpace, generateMipmaps: false, minFilter: THREE.LinearFilter, premultiplyAlpha: true, ...x });
  const cFin = G(1024, 576, finestre), cDesk = G(1024, 576, scrivania), cHost = G(1024, 576, (g, w, h) => appHost(g, w, h, '000000000', 0)), cConn = G(464, 1003, (g, w, h) => telConnessione(g, w, h, '', 0, '', connetti)), cSess = tela(464, 1003), cDis = tela(1024, 576), cSess0 = G(464, 1003, (g, w, h) => telSessione(g, w, h, tela(16, 9)));
  const tx = { fin: tex(cFin), desk: tex(cDesk), host: tex(cHost), conn: tex(cConn), sess: tex(cSess), dis: tex(cDis) }, cur = G(64, 64, (g, w) => freccia(g, w));
  const mondo = creaMondo({ mobile, parole: [['60 FPS', 60]], immagine: tx.desk });
  const mRT = (w, h, x = {}) => new THREE.WebGLRenderTarget(w, h, { depthBuffer: false, generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, ...x }), kM = mobile ? .55 : 1, rtW = new THREE.WebGLRenderTarget(1280 * kM | 0, 720 * kM | 0, { depthBuffer: true, samples: mobile ? 0 : 2 }), rtM = mRT(1280 * kM | 0, 720 * kM | 0), rtF = mRT(464, 1003), rtV = new THREE.WebGLRenderTarget(4, 4, { depthBuffer: true, samples: mobile ? 0 : 4 }); rtM.texture.anisotropy = rtF.texture.anisotropy = 8;
  const qM = quadro({ tA: { value: tx.host }, tW: { value: rtW.texture }, tO: { value: tx.fin }, uMix: { value: 1 }, uOv: { value: 1 }, uOn: { value: 1 } }, 'varying vec2 vU;uniform sampler2D tA,tW,tO;uniform float uMix,uOv,uOn;float h(vec2 p){return fract(sin(dot(p,vec2(41.3,289.1)))*43758.5453);}void main(){float r=h(floor(vU*vec2(64.,36.)));vec4 o=texture2D(tO,vU)*uOv;vec3 d=texture2D(tW,vU).rgb*(1.-o.a)+o.rgb,c=mix(texture2D(tA,vU).rgb,d,step(r*.98+.01,uMix));c=mix(vec3(.012,.014,.05),c,step(r*.5+abs(vU.y-.5)*.95,uOn*1.02));gl_FragColor=vec4(c,1.);}');
  const qF = quadro({ tA: { value: tx.conn }, tO: { value: tx.sess }, tM: { value: rtM.texture }, uMix: { value: 0 }, uOv: { value: 1 }, uOn: { value: 1 } }, `varying vec2 vU;uniform sampler2D tA,tO,tM;uniform float uMix,uOv,uOn;float h(vec2 p){return fract(sin(dot(p,vec2(41.3,289.1)))*43758.5453);}void main(){float r=h(floor(vU*vec2(26.,56.)));vec4 o=texture2D(tO,vU);vec2 w=vec2(vU.x,(vU.y-${(1 - VISTA.basso).toFixed(5)})/${(VISTA.basso - VISTA.alto).toFixed(5)});vec3 d=(w.y>0.&&w.y<1.?texture2D(tM,w).rgb:vec3(.04))*(1.-o.a)+o.rgb,c=mix(texture2D(tA,vU).rgb,d,step(r*.98+.01,uMix));c=mix(vec3(.012,.014,.05),c,step(r*.5+abs(vU.y-.5)*.95,uOn*1.02));gl_FragColor=vec4(c,1.);}`);
  const mSch = t => new THREE.ShaderMaterial({ uniforms: { tI: { value: t }, uG: { value: 1 }, uR: { value: 0 } }, vertexShader: 'varying vec2 vU;varying vec3 vN,vV;void main(){vU=uv;vec4 w=modelMatrix*vec4(position,1.);vN=mat3(modelMatrix)*normal;vV=cameraPosition-w.xyz;gl_Position=projectionMatrix*viewMatrix*w;}', fragmentShader: 'varying vec2 vU;varying vec3 vN,vV;uniform sampler2D tI;uniform float uG,uR;void main(){vec3 c=texture2D(tI,vU).rgb;c=c*c*(.3+.7*c)*uG*1.35;vec3 n=normalize(vN),v=normalize(vV);float f=pow(1.-max(dot(n,v),0.),4.);float s=vU.x+vU.y*.45-uR;c+=vec3(.35,.42,.9)*(f*.5+.035*smoothstep(.22,.0,abs(s))+.02*smoothstep(.05,.0,abs(s-.36)));gl_FragColor=vec4(c,1.);}' });
  const sM = mSch(rtM.texture), sF = mSch(rtF.texture), sL = mSch(rtM.texture);

  /* dispositivi */
  const MIE = Object.fromEntries(Object.entries(MAT).map(([k, m]) => [k, m.clone()])); for (const k of ['M_Lime', 'M_Ciano', 'M_LED']) MIE[k].color.multiplyScalar(1.7);
  const ld = new GLTFLoader(), [hst, lap, tel, pri] = await Promise.all([carica(ld, 'host', RUOTA.host, [0, -1.42, 0], MIE), carica(ld, 'controller-pc', RUOTA.portatile, null, MIE), carica(ld, 'telefono', RUOTA.telefono, null, MIE), carica(ld, 'prisma', RUOTA.prisma, null, MIE)]);
  const M = new THREE.Group(), F = new THREE.Group(), L = new THREE.Group(), S = new THREE.Group(); scena.add(M, F, L, S); M.add(...Object.values(hst)); const pM = new THREE.Mesh(new THREE.PlaneGeometry(2.5, 1.406), sM); pM.position.set(0, .04, .05); M.add(pM);
  const pF = new THREE.Mesh(vetroTelefono(), sF); pF.position.z = .0275; F.add(tel.corpo, pF); const cop = new THREE.Group(); cop.position.set(0, .062, -.45); cop.rotation.x = -.28; cop.add(lap.coperchio); const pL = new THREE.Mesh(new THREE.PlaneGeometry(1.2, .676), sL); pL.position.set(0, .44, .027); cop.add(pL); L.add(lap.base, cop); S.add(pri.base, pri.prisma, pri.nucleo); pri.prisma.position.y = pri.nucleo.position.y = .8;
  /* il fascio di luce che sale dal server */
  const FA = { uK: { value: 0 }, uT: { value: 0 } }, fas = new THREE.Mesh(new THREE.CylinderGeometry(.62, .34, 7, 40, 1, true), new THREE.ShaderMaterial({ uniforms: FA, transparent: true, depthWrite: false, side: THREE.DoubleSide, blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, vertexShader: 'varying vec2 vU;varying vec3 vN,vV;void main(){vU=uv;vec4 w=modelMatrix*vec4(position,1.);vN=mat3(modelMatrix)*normal;vV=cameraPosition-w.xyz;gl_Position=projectionMatrix*viewMatrix*w;}', fragmentShader: 'varying vec2 vU;varying vec3 vN,vV;uniform float uK,uT;void main(){float f=abs(dot(normalize(vN.xz),normalize(vV.xz)));float r=.75+.25*sin(vU.x*75.4+uT*.7)*sin(vU.x*31.4-uT*.4);float a=pow(f,3.)*pow(1.-vU.y,1.6)*smoothstep(0.,.06,vU.y)*uK*r*.5;gl_FragColor=vec4(vec3(.42,.8,.08)*a,0.);}' })); fas.position.y = 4.3; fas.renderOrder = 4; S.add(fas);

  /* rilievi: due disegni che si danno il cambio */
  const cR = [tela(FX, FZ), tela(FX, FZ)], tR = cR.map(c => tex(c, { flipY: false, premultiplyAlpha: false, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter })), firmaR = ['', '']; palco.campo.tRA.value = tR[0]; palco.campo.tRB.value = tR[1];
  const rilievo = (i, nome, t) => { const vt = vista.P > .5, f = nome + vt + (nome === 'passi' ? t.toFixed(3) : nome === 'id' ? (t < 20 ? floor(t * 20) : 'fine') : ''); if (f === firmaR[i]) return; firmaR[i] = f; const g = cR[i].getContext('2d'); g.clearRect(0, 0, FX, FZ); RILIEVI[nome](g, t, vt); tR[i].needsUpdate = true; };

  /* disegno condiviso tra telefono e PC: un infinito tracciato a pixel */
  const lem = a => { const d = 1 + sin(a) * sin(a); return [cos(a) / d, 1.42 * sin(a) * cos(a) / d]; };
  function traccia(g, k, cx, cy, r, p) { const n = 260, fin = floor(n * k); g.fillStyle = '#c8f751'; for (let i = 0; i <= fin; i++) { const [x, y] = lem(PI / 2 + i / n * PI * 2); g.fillRect(Math.round((cx + x * r) / p) * p - p, Math.round((cy + y * r) / p) * p - p, p * 2, p * 2); } const [x, y] = lem(PI / 2 + k * PI * 2); return [cx + x * r, cy + y * r]; }
  let firmaD = '', firmaS = '', firmaH = '', firmaC = '';
  function schermate(t, s) {
    const h = fatte(t), sh = t < 17 ? '000000000' : [...ID].map((c, i) => i < h ? c : String((floor(t * 20) * 7 + i * 3) % 10)).join(''), f1 = s.host > 0 ? (t < 17 ? 'spento' : t >= 20 ? 'fine' : sh) : firmaH; if (f1 !== firmaH) { firmaH = f1; appHost(cHost.getContext('2d'), 1024, 576, t < 17 ? '---------' : sh, h === 9); tx.host.needsUpdate = true; }
    if (s.F && (s.conn || t < 8)) { const n = t < 22 ? 0 : battute.filter(b => t >= b).length, giu = n && t - battute[n - 1] < .11 ? (ID[n - 1] === '•' ? '456'[n - 4] : ID[n - 1]) : '', pr = t >= 26 ? 1 : 0, f = n + giu + pr; if (f !== firmaC) { firmaC = f; telConnessione(cConn.getContext('2d'), 464, 1003, ID.slice(0, n), pr, giu, connetti); tx.conn.needsUpdate = true; } }
    if (s.disegno >= 0) { const f = s.disegno.toFixed(3); if (f !== firmaD) { firmaD = f; const g = cDis.getContext('2d'); g.clearRect(0, 0, 1024, 576); g.drawImage(cFin, 0, 0); g.clearRect(0, 60, 460, 330); g.fillStyle = 'rgba(11,14,51,.4)'; g.fillRect(142, 68, 764, 420); g.fillStyle = '#0b0e33'; g.fillRect(130, 56, 764, 420); g.fillStyle = '#1b2470'; g.fillRect(130, 56, 764, 34); ['#ff6b52', '#ffc29e', '#c8f751'].forEach((c, i) => { g.fillStyle = c; g.fillRect(146 + i * 22, 67, 12, 12); }); const [x, y] = traccia(g, s.disegno, 512, 283, 300, 8); g.drawImage(cur, x - 8, y - 5, 84, 84); tx.dis.needsUpdate = true; } }
    const fs = s.dito ? s.disegno.toFixed(3) : 'fermo'; if (fs !== firmaS) { firmaS = fs; const g = cSess.getContext('2d'); g.clearRect(0, 0, 464, 1003); g.drawImage(cSess0, 0, 0); if (s.dito) { const y1 = 1003 * VISTA.basso + 15, [x, y] = traccia(g, s.disegno, 232, y1 + 230, 165, 5); g.strokeStyle = 'rgba(243,245,255,.95)'; g.lineWidth = 6; g.beginPath(); g.arc(x, y, 34, 0, 7); g.stroke(); g.fillStyle = 'rgba(200,247,81,.45)'; g.beginPath(); g.arc(x, y, 24, 0, 7); g.fill(); } tx.sess.needsUpdate = true; }
    qM.U.uMix.value = 1 - s.host; qM.U.uOv.value = s.ov; qM.U.uOn.value = s.onM; qM.U.tO.value = s.disegno >= 0 ? tx.dis : tx.fin; qF.U.uMix.value = s.conn || t < 8 ? 0 : t < 32 ? fra(t, 28.05, 28.5) : 1; qF.U.uOn.value = s.onF;
  }

  /* titoli */
  const cT = tela(4, 4), gT = cT.getContext('2d'), tT = tex(cT, { flipY: false }); lente.U.tX.value = tT; let W = 4, H = 4, H3 = 4, banda = 0, voci = scaletta(testi), firmaT = null;
  const carattere = (px, sottile) => { gT.font = sottile ? `600 ${px}px 'Instrument Sans',system-ui,sans-serif` : `900 ${px}px Anybody,'Arial Black',sans-serif`; try { gT.fontStretch = sottile ? 'normal' : 'semi-expanded'; } catch { /* larghezza normale */ } };
  function impagina(v, P) {
    const w = cT.width, vt = P > .5, larg = (vt ? .88 : v.larg ?? .86) * w; let px = (vt ? (v.pcorpo ?? min(.125, v.corpo * 1.55)) : v.corpo) * w; const par = !vt && v.all === 'c' ? [v.r] : v.r.split(' ');
    /* tra tutti i modi di andare a capo vince il corpo più grande, con meno righe e il più pari possibile */
    let best = null; const mis = r => gT.measureText(r).width, spezza = n => { let m = null; const prova = (da, righe) => { if (righe.length === n - 1) { const t = [...righe, par.slice(da).join(' ')], l = t.map(mis), w = max(...l), q = w + .2 * (w - min(...l)); if (!m || q < m.q) m = { w, q, t }; return; } for (let k = da + 1; k <= par.length - (n - righe.length - 1); k++) prova(k, [...righe, par.slice(da, k).join(' ')]); }; prova(0, []); return m; };
    carattere(px, v.sottile); for (let n = 1; n <= min(3, par.length); n++) { const m = spezza(n), k = min(1, larg / m.w), voto = k - .16 * (n - 1); if (!best || voto > best.voto) best = { voto, k, t: m.t }; } return { px: px * best.k, righe: best.t, vt };
  }
  function titoli(t, P) {
    const vivi = voci.filter(v => t >= v.da && t < v.a); const f = vivi.map(v => v.da + ':' + (t - v.da < 1.1 || v.a - t < .32 ? t.toFixed(3) : 'fermo')).join('|') + W + 'x' + H; if (f === firmaT) return; firmaT = f; const w = cT.width, h = cT.height; gT.setTransform(1, 0, 0, 1, 0, 0); gT.clearRect(0, 0, w, h); gT.textBaseline = 'alphabetic';
    for (const v of vivi) {
      const k = v._k === W + 'x' + H ? v._m : (v._k = W + 'x' + H, v._m = impagina(v, P)), { px, righe, vt } = k, al = vt ? v.pall ?? (v.n ? 's' : 'c') : v.all, il = px * (v.sottile ? 1.2 : .94), x0 = (vt ? (al === 'c' ? .5 : .06) : v.x) * w, yc = vt ? v.py * h : h / 2 + (v.y - .5) * w / (16 / 9), tot = righe.length * il, su = fra(t, v.a - .3, v.a), x = t - v.da; carattere(px, v.sottile); let q = 0; const alto = v.n ? px * 2.5 : 0, y0 = yc - (tot + alto) / 2 + alto;
      if (v.n) { carattere(px * 2.9); const e = lim(molla(x, 8, 12), 0, 1.15) * (1 - entra(su)); gT.save(); gT.beginPath(); gT.rect(0, y0 - alto - px, w, alto + px * .84); gT.clip(); gT.fillStyle = '#c8f751'; gT.fillText(v.n, x0 - px * .12, y0 - px * .16 + (1 - e) * px * 2.6); gT.restore(); carattere(px); }
      righe.forEach((r, j) => {
        const lr = gT.measureText(r).width, xr = al === 'c' ? x0 - lr / 2 : x0, yb = y0 + (j + .79) * il; gT.save(); gT.fillStyle = v.lime ? '#c8f751' : '#f7f8ff';
        if (v.modo === 'batte' || v.modo === 'taglio') { const b = v.modo === 'taglio' ? 1 + .16 * exp(-x * 13) : 1 + .32 * exp(-x * 11), a = v.modo === 'taglio' ? 1 : lim(x * 14); gT.globalAlpha = a * (1 - (v.modo === 'taglio' ? 0 : entra(su))); gT.shadowColor = 'rgba(5,7,42,.6)'; gT.shadowBlur = px * .3; gT.translate(xr + lr / 2, yb - px * .35); gT.scale(b, b); gT.fillText(r, -lr / 2, px * .35); gT.restore(); return; }
        gT.beginPath(); gT.rect(0, yb - il * .9, w, il * 1.14); gT.clip(); for (let i = 0; i < r.length; i++) { const l = r[i]; if (l !== ' ') { const e = esce(fra(x, .1 * j + q * .022, .1 * j + q * .022 + .75)), o = entra(fra(t, v.a - .32 + q * .004, v.a - .06 + q * .004)); if (e > .001) gT.fillText(l, xr + gT.measureText(r.slice(0, i + 1)).width - gT.measureText(l).width, yb + (1 - e) * il * 1.2 - o * il * 1.25); } q++; } gT.restore();
      });
    }
    tT.needsUpdate = true;
  }

  /* ---------- Un fotogramma ---------- */
  const a3 = new V3(), b3 = new V3(), m4 = new THREE.Matrix4(), POSA = (g, o, h = 0) => { g.visible = !!o; if (!o) return; g.position.set(o.p[0], o.p[1] + h * o.s, o.p[2]); g.rotation.set(o.rx || 0, o.ry || 0, o.rz || 0); g.scale.setScalar(o.s); };
  const lastra = (m, i, w, h, g) => { const e = m.matrixWorld.elements, U = palco.pav; U.uSC.value[i].set(e[12], e[13], e[14]); const sc = hypot(e[0], e[1], e[2]); U.uSX.value[i].set(e[0], e[1], e[2]).divideScalar(sc); U.uSY.value[i].set(e[4], e[5], e[6]).divideScalar(sc); U.uSh.value[i].set(w * sc / 2, h * sc / 2); U.uSg.value[i] = g; };
  const vista = { P: 0, asp: 1.78 };
  function mondoA(q, S, t, volo) { mondo.guarda(q, S, t, 0, 0, 0, false); mondo.U.uAria.value = volo; mondo.U.uPac.value = 1; mondo.extra.visible = false; mondo.livelli(t, null); }
  function disegna(t, coda = 0) {
    const vero = t; t = lim(t, 0, DURATA) + coda; const s = stato(t, vista.P, vista.asp), C = palco.campo, U = lente.U; schermate(t, s); titoli(t, vista.P);

    /* il paesaggio che si vede negli schermi */
    const S0 = t < 33 ? 0 : t < 35 ? 104 * ((t - 33) / 2 - .07 * sin(2 * PI * (t - 33) - 3.77) + .0412) : t < 37.35 ? 104 + (t - 35) * 3 : 0; mondoA(t < 33 || t >= 37.35 ? 0 : .06, S0, 40 + t, s.volo !== null ? .3 + 1.1 * s.ritmo : 0);
    U.uT.value = t; U.uBag.value = s.bag; U.uStr.value = s.str; U.uZoom.value = s.zoom; U.uVelo.value.set(...s.velo); U.uNero.value = s.nero; U.uLampo.value = lim(s.lampo); U.uLampoC.value.set(...s.lampoC); U.uVig.value = s.vig; U.uEsp.value = s.esp; U.uBanda.value = banda * s.bande;
    if (s.volo !== null) { /* volo a tutto schermo: la stessa immagine del monitor, più grande */
      const sw = max(W, H * 16 / 9), sh = sw * 9 / 16; mondo.cam.aspect = 16 / 9; mondo.cam.setViewOffset(sw, sh, (sw - W) / 2, (sh - H) / 2, W, H); ren.setRenderTarget(rtV); ren.setClearColor(0, 1); ren.clear(); ren.render(mondo.s, mondo.cam); trasporta.U.tI.value = rtV.texture; ren.setRenderTarget(lente.scena); ren.clear(); trasporta.disegna(ren, lente.scena); lente.disegna(ren, 0); return;
    }
    if (s.M || s.F || s.L || s.sciame) { mondo.cam.aspect = 16 / 9; mondo.cam.clearViewOffset(); mondo.cam.updateProjectionMatrix(); ren.setRenderTarget(rtW); ren.setClearColor(0, 1); ren.clear(); ren.render(mondo.s, mondo.cam); qM.disegna(ren, rtM); qF.disegna(ren, rtF); }

    /* oggetti */
    POSA(M, s.M, 1.42); POSA(F, s.F); POSA(L, s.L); POSA(S, s.S); if (s.finale) { hst.tastiera.visible = hst.mouse.visible = false; hst.piede.visible = false; } else hst.tastiera.visible = hst.mouse.visible = hst.piede.visible = true;
    pri.prisma.rotation.y = t * .5; pri.nucleo.rotation.set(t * .9, t * 1.3, 0); pri.nucleo.scale.setScalar(.8 + .25 * s.nucleo * (.85 + .15 * sin(t * 9))); MIE.M_Nucleo.color.setRGB(.55 * s.nucleo * 1.6, .93 * s.nucleo * 1.6, .08 * s.nucleo * 1.6); FA.uK.value = s.fascio; FA.uT.value = t; fas.visible = s.fascio > .01;
    scena.environmentIntensity = s.env; scena.environmentRotation.y = s.envR; sole.position.set(...s.key).multiplyScalar(10); sole.color.setRGB(...s.keyC); sole.intensity = 2.6;
    sM.uniforms.uG.value = s.gM * lim(s.onM * 1.5); sF.uniforms.uG.value = s.gF; sL.uniforms.uG.value = 1; for (const m of [sM, sF, sL]) m.uniforms.uR.value = .3 + ((t * .16) % 1.6);
    if (s.M) { const v = vetro(s.M); lSch.position.set(...davanti(v, .9, -.35)); lSch.intensity = 5 * s.gM * lim(s.onM * 1.5); } else if (s.F) { lSch.position.set(s.F.p[0] + sin(s.F.ry) * .7, s.F.p[1], s.F.p[2] + .7); lSch.intensity = .7 * s.onF; } else lSch.intensity = 0; lSch.color.setRGB(...(s.host > .5 && s.M || s.conn && !s.M ? [.5, .6, 1] : [1, .55, .34]));
    if (s.S) { lPri.position.set(s.S.p[0], s.S.p[1] + 1.05, s.S.p[2]); lPri.intensity = s.pri * 1.4; } else lPri.intensity = 0; scena.updateMatrixWorld();

    /* cinepresa: mano, colpi, messa a fuoco */
    let sc = 0; for (const [q, f] of COLPI) if (t >= q && t < q + 1) sc += f * exp(-(t - q) * 7); const mn = s.mano * .006, hx = rumore(t * .7) * mn + rumore(t * 21) * sc * .035, hy = rumore(t * .6 + 40) * mn + rumore(t * 23 + 9) * sc * .035;
    cam.position.set(...s.cam); a3.set(...s.mira); const dist = cam.position.distanceTo(a3); cam.up.set(sin(s.rollio), cos(s.rollio), 0); cam.fov = s.gradi; cam.aspect = W / H; cam.lookAt(a3); cam.rotateY(hx); cam.rotateX(hy); cam.rotateZ(rumore(t * 19 + 70) * sc * .01); if (s.quadro[0] || s.quadro[1]) cam.setViewOffset(W, H, -s.quadro[0] * W, s.quadro[1] * H, W, H); else cam.clearViewOffset(); cam.updateProjectionMatrix(); cam.updateMatrixWorld();
    const fu = s.fuoco ?? dist, apre = s.apre; lente.sfoca.uFo.value = fu; lente.sfoca.uNF.value.set(cam.near, cam.far); FO.uM.value.copy(cam.matrixWorld).multiply(m4.copy(cam.projectionMatrix).invert()); FO.uB.value.set(...s.neb); FO.uA.value.set(...s.cielo).multiplyScalar(2.2);

    /* pavimento */
    const c0 = palco.C, ox = Math.round((s.cam[0] * .45 + s.mira[0] * .55) / c0), oz = Math.round((s.cam[2] * .45 + s.mira[2] * .55) / c0 - (mobile ? 6 : 12)); C.uOff.value.set(ox, oz); C.uT.value = t; C.uMare.value = s.mare; C.uSemi.value = s.semi; C.uEq.value = s.eq; if (s.eq) for (let i = 0; i < 8; i++) C.uB.value[i] = lim(.35 + .65 * abs(sin(t * (5.1 + i * .77) + i * 2.1)) * (.6 + .4 * exp(-((t * 2) % 1) * 3)));
    for (let i = 0; i < 4; i++) { const o = s.onde[i], w = C.uOnda.value[i]; if (o && o[2] > 0 && o[3] > 0) { w.set(o[0], o[1], o[2] * o[5], o[3] * exp(-o[2] * .8)); C.uOndaC.value[i].set(...o[4]); } else w.set(0, 0, 0, 0); const p = s.piedi[i], q = C.uPiede.value[i]; if (p) { q.set(p[0], p[1], p[2], p[3]); C.uPiedeH.value[i] = p[4]; palco.pav.uOmbra.value[i] = p[5]; } else q.set(0, 0, 0, 0); }
    for (let i = 0; i < 3; i++) { const v = s.vie[i]; if (v) { C.uVia.value[i].set(v[0], v[1], v[2], v[3]); C.uViaP.value[i].set(v[4], v[5], v[6], v[7]); C.uViaC.value[i].set(...v[8]); } else C.uViaP.value[i].set(0, 0, 0, 0); }
    if (s.ril) { rilievo(0, s.ril.a, t); rilievo(1, s.ril.b || 'vuoto', t); C.uRil.value.set(...s.ril.c, s.ril.k, s.ril.h); C.uRilE.value = s.ril.e; C.uRilC.value.set(...s.ril.col); } else C.uRil.value.w = C.uRilE.value = 0; if (s.muro) C.uMuro.value.set(...s.muro); else C.uMuro.value.w = 0; palco.calcola(ren);
    const Q = palco.pav, vx = s.mira[0] - s.cam[0], vz = s.mira[2] - s.cam[2], lat = abs(vx) > abs(vz); Q.uVerso.value.set(+lat, +((lat ? vx : vz) < 0)); Q.uAlb.value.set(...s.alb); Q.uKey.value.set(...s.key).normalize(); Q.uKeyC.value.set(...s.keyC).multiplyScalar(2.4); Q.uNebC.value.set(...s.neb); Q.uNeb.value = s.nebK; Q.uCielo.value.set(...s.cielo); Q.uLucido.value = s.lucido; if (s.S) Q.uPri.value.copy(lPri.position); Q.uPriC.value.set(.5, .92, .1).multiplyScalar(s.S ? s.pri * .5 : 0); Q.tS0.value = rtM.texture; Q.tS1.value = s.L ? rtM.texture : rtF.texture;
    if (s.M) lastra(pM, 0, 2.5, 1.406, s.gM * lim(s.onM * 1.5) * (s.finale ? .3 : 1)); else Q.uSg.value[0] = 0; if (s.L) lastra(pL, 1, 1.2, .676, 1); else if (s.F) lastra(pF, 1, .406, .878, s.gF * s.onF * (s.finale ? .3 : 1)); else Q.uSg.value[1] = 0;

    /* sciame */
    const n = s.sciame, K = palco.sciame; palco.mesh.sciame.visible = !!n; if (n) { K.tI.value = rtM.texture; K.uF.value = t * .42; K.uQ.value = n.q * .62; K.uRel.value = n.rel || 0; K.uBlk.value = n.blk || 0; K.uCif.value = n.cif || 0; K.uArco.value = n.arco ?? 1.2; K.uInf.value = n.inf || 0; K.uGr.value = n.gr || 1; K.uLum.value = n.lum || 1.5; K.uNasce.value = n.nasce ?? 1; if (n.inf) { K.uIA.value = n.ia; K.uIW.value = n.iw; K.uIR.value = n.ir; K.uIC.value.set(...n.c); }
      const st = (m, w, h, A, X, Y, dy = 0, hh = h) => { const e = m.matrixWorld.elements; X.value.set(e[0], e[1], e[2]).multiplyScalar(w / 2); Y.value.set(e[4], e[5], e[6]).multiplyScalar(hh / 2); A.value.set(e[12], e[13], e[14]).addScaledVector(b3.set(e[4], e[5], e[6]), dy); }; if (s.M) st(pM, 2.5, 1.406, K.uA, K.uAX, K.uAY); if (n.portatile) st(pL, 1.2, .676, K.uBo, K.uBX, K.uBY); else if (s.F) st(pF, .406, .878, K.uBo, K.uBX, K.uBY, .439 - .878 * (VISTA.alto + VISTA.basso) / 2, .878 * (VISTA.basso - VISTA.alto)); if (s.S) K.uVi.value.set(s.S.p[0], s.S.p[1] + .8 * s.S.s, s.S.p[2]); }
    const D = palco.polvere; D.uAp.value = apre * H3 / 900; D.uFo.value = fu; D.uPx.value = H3 / 2 / tan(s.gradi * PI / 360); D.uK.value = s.polvere * .5; D.uCe.value.set(s.mira[0] * .5 + s.cam[0] * .5, 1.6, s.mira[2] * .5 + s.cam[2] * .5); D.uCol.value.set(...(s.S && s.pri > 2 ? [.6, .9, .25] : [.7, .62, .75]));
    ren.setRenderTarget(lente.scena); ren.setClearColor(0, 1); ren.clear(); ren.render(scena, cam); lente.disegna(ren, apre); return vero;
  }
  const trasporta = quadro({ tI: { value: null } }, 'varying vec2 vU;uniform sampler2D tI;void main(){vec3 c=texture2D(tI,vU).rgb;gl_FragColor=vec4(c*c*(.3+.7*c)*1.35,1.);}');

  await Promise.all(["900 80px Anybody", "600 40px 'Instrument Sans'", "700 40px 'Martian Mono'"].map(f => document.fonts.load(f)));
  return {
    ren, disegna, stato, vista, parti: { lente, palco, scena, rtW, mondo, sole },
    /* q riduce solo la scena: titoli, grana e bande restano a piena risoluzione */
    misura(w, h, dpr = 1, q = 1) {
      W = max(2, Math.round(w * dpr)); H = max(2, Math.round(h * dpr)); ren.setPixelRatio(1); ren.setSize(W, H, false); lente.misura(W, H, q); H3 = lente.scena.height; rtV.setSize(lente.scena.width, H3); vista.asp = W / H; vista.P = sm(fra(1.25 - W / H, 0, .55)); banda = (1 - vista.P) * max(0, .5 - vista.asp / max(vista.asp, lerp(1.7, 2.39, fra(vista.asp, 1.25, 1.65))) / 2);
      const k = min(1, (mobile ? 1100 : 1920) / max(W, H)); cT.width = Math.round(W * k); cT.height = Math.round(H * k); tT.dispose(); firmaT = null;
    },
    lingua(x, c) { voci = scaletta(x); connetti = c; firmaT = null; firmaC = ''; },
    prepara: () => Promise.all([ren.compileAsync(scena, cam), ren.compileAsync(mondo.s, mondo.cam)]),
  };
}
