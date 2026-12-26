// Lo spot "Come funziona": un minuto calcolato fotogramma per fotogramma.
// disegna(t) dipende solo dal tempo: per questo si può fermare, scorrere e rivedere.
// Tagli, zoom e colpi cadono sui battiti della canzone: la griglia sta in battito.js.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { carica, MAT, RUOTA, vetroTelefono } from './modelli.js';
import { creaMondo } from './mondo.js';
import { creaPalco, creaLente, quadro, FX, FZ } from './palco.js';
import { creaPlastici } from './plastici.js';
import { tela, scrivania, finestre, appHost, telConnessione, telSessione, freccia, VISTA } from './disegni.js';
import { BT, DROP, FINALE, DURATA, CASSA, RULLANTE, CIFRE, PREME, calma, colpo } from './battito.js';

export { DURATA };
const { PI, sin, cos, min, max, abs, exp, log, sqrt, floor, hypot, tan, atan } = Math, V3 = THREE.Vector3;
const lim = (v, a = 0, b = 1) => min(b, max(a, v)), lerp = (a, b, k) => a + (b - a) * k, mix = (a, b, k) => a.map((v, i) => lerp(v, b[i], k));
const fra = (t, a, b) => lim((t - a) / (b - a)), sm = v => v * v * (3 - 2 * v), dolce = (t, a, b) => sm(fra(t, a, b));
const esce = v => v >= 1 ? 1 : 1 - Math.pow(2, -10 * v), entra = v => v * v * v, io = v => v < .5 ? 4 * v * v * v : 1 - Math.pow(-2 * v + 2, 3) / 2;
const molla = (x, d = 7, f = 13) => x <= 0 ? 0 : 1 - exp(-d * x) * cos(f * x);
const caso = n => { const s = sin(n * 127.1 + 311.7) * 43758.5453; return s - floor(s); }, rumore = t => { const i = floor(t), f = sm(t - i); return lerp(caso(i), caso(i + 1), f) * 2 - 1; };
const LIME = [.55, .93, .08], CORALLO = [1, .16, .06], COBALTO = [.05, .09, 1], ID = '847•••722';
/* quanto è fresco l'ultimo colpo di una lista: 1 sul colpo, poi scende */
const eco = (lista, q, k = 9) => { let u = -99; for (const h of lista) { if (h > q) break; u = h; } return exp(-(q - u) * BT * k); };
/* corsa con strappi e rallentamenti: integra una velocità e la riporta tra 0 e 1 */
const corsa = (a, b, v) => { const n = 240, s = [0]; for (let i = 1; i <= n; i++) s.push(s[i - 1] + v(a + (b - a) * (i - .5) / n)); return q => { const x = fra(q, a, b) * n, i = min(n - 1, floor(x)); return lerp(s[i], s[i + 1], x - i) / s[n]; }; };
const lento = (q, a, b, k = .12) => lerp(1, k, dolce(q, a - .12, a + .1) * (1 - dolce(q, b - .1, b + .06)));
const VOLO = corsa(17.5, 22, q => lento(q, 19, 20, .1) * (1 + .8 * eco([17.5, 20, 20.75, 21.5], q, 4))), TRATTO = corsa(26.4, 31.7, q => lento(q, 27, 28, .04)), CADUTA = corsa(32, 40, q => lento(q, 35, 36, .15));

/* ---------- Cifre 5x7 ---------- */
const F57 = { 0: '0E11131519110E', 1: '040C040404040E', 2: '0E11010204081F', 3: '1F02040201110E', 4: '02060A121F0202', 5: '1F101E0101110E', 6: '0608101E11110E', 7: '1F010204080808', 8: '0E11110E11110E', 9: '0E11110F01020C', '•': '00000E0E0E0000' };
const cifra = (g, c, x, y) => { const s = F57[c]; if (!s) return; for (let r = 0; r < 7; r++) { const b = parseInt(s.slice(r * 2, r * 2 + 2), 16); for (let i = 0; i < 5; i++) if (b >> (4 - i) & 1) g.fillRect(x + i, y + r, 1, 1); } };
/* lavagna: una freccia, un cerchio e una stella disegnati dalla matita. k va da 0 a 1; torna la punta */
const SEGNO = (() => { const p = []; for (let i = 0; i <= 60; i++) { const a = -PI / 2 + i / 60 * 2 * PI; p.push([-26 + 13 * cos(a), 13 * sin(a), 1]); } for (let i = 0; i <= 26; i++) p.push([-9 + i, -2 + 5 * sin(i / 26 * PI), i ? 1 : 0]); for (const [x, y] of [[11, -9], [17, -2], [10, 4]]) p.push([x, y, p.length && x === 11 ? 0 : 1]); for (let i = 0; i <= 5; i++) { const a = -PI / 2 + i * 4 * PI / 5; p.push([33 + 13 * cos(a), 1 + 13 * sin(a), i ? 1 : 0]); } return p; })();
const RILIEVI = {
  vuoto() {},
  lavagna(g, k) { const fin = k * (SEGNO.length - 1), n = floor(fin); g.strokeStyle = '#f00'; g.lineWidth = 2.6; g.lineCap = 'square'; g.beginPath(); for (let i = 0; i <= n; i++) { const [x, y, giu] = SEGNO[i]; giu ? g.lineTo(FX / 2 + x, FZ / 2 + y) : g.moveTo(FX / 2 + x, FZ / 2 + y); } if (n < SEGNO.length - 1 && SEGNO[n + 1][2]) g.lineTo(FX / 2 + lerp(SEGNO[n][0], SEGNO[n + 1][0], fin - n), FZ / 2 + lerp(SEGNO[n][1], SEGNO[n + 1][1], fin - n)); g.stroke(); },
};
const punta = k => { const fin = k * (SEGNO.length - 1), n = min(SEGNO.length - 2, floor(fin)); return mix(SEGNO[n], SEGNO[n + 1], fin - n); };
/* quante cifre dell'ID sono ferme sullo schermo del PC: si bloccano a gruppi di tre */
const BLOCCO = [20.5, 21.25, 22], fatte = b => 3 * BLOCCO.filter(x => b >= x).length;

/* ---------- Titoli: disposti su misura per ogni lingua ----------
   x, y e corpo sono misurati su un quadro 16:9 largo quanto lo schermo; py e pcorpo valgono in verticale */
const scaletta = x => [
  { da: calma(.6), a: calma(3.75), r: x.li, x: .5, y: .775, corpo: .07, all: 'c', py: .8 },
  { da: calma(4.7), a: calma(7.8), r: x.qui, x: .07, y: .5, corpo: .092, larg: .5, py: .2, pall: 'c' },
  { da: calma(8.1), a: calma(11.5), r: x.tre, x: .5, y: .775, corpo: .066, all: 'c', py: .82, modo: 'batte' },
  { da: calma(12.4), a: calma(14.9), r: x.p1, x: .07, y: .5, corpo: .066, n: '1', larg: .4, py: .76 },
  { da: calma(15.1), a: calma(17.8), r: x.p1b, x: .07, y: .5, corpo: .066, larg: .4, py: .78 },
  { da: calma(18.3), a: calma(20.35), r: x.p2, x: .07, y: .42, corpo: .06, n: '2', larg: .34, py: .2 },
  { da: calma(20.5), a: calma(22.9), r: x.p2b, x: .07, y: .42, corpo: .06, larg: .32, py: .16 },
  { da: calma(23.4), a: calma(29.7), r: x.p3, x: .07, y: .5, corpo: .06, n: '3', larg: .4, py: .13 },
  { da: colpo(8.02), a: colpo(10.9), r: x.diretto, x: .5, y: .785, corpo: .066, all: 'c', py: .8, modo: 'batte' },
  { da: colpo(13), a: colpo(15.6), r: x.cifrato, x: .5, y: .79, corpo: .08, all: 'c', py: .82, modo: 'batte' },
  { da: colpo(22.7), a: colpo(25.8), r: x.mano, x: .07, y: .5, corpo: .064, larg: .44, py: .86 },
  { da: colpo(26.1), a: colpo(28.85), r: x.tocchi, x: .56, y: .5, corpo: .078, larg: .4, py: .13, pall: 'c' },
  { da: colpo(29), a: colpo(31.85), r: x.succede, x: .07, y: .5, corpo: .07, larg: .36, py: .86, pall: 'c' },
  { da: colpo(32.2), a: colpo(35.75), r: x.chiusa, x: .5, y: .785, corpo: .066, all: 'c', py: .8, modo: 'batte' },
  { da: colpo(36.1), a: colpo(39.8), r: x.server, x: .5, y: .785, corpo: .066, all: 'c', py: .8, modo: 'batte' },
  ...[[x.video, .5, .79], [x.audio, .5, .79], [x.file, .5, .79], [x.chat, .5, .79], [x.lavagna, .5, .79], [x.gamepad, .5, .79], [x.sedi, .5, .79], [x.pcpc, .5, .79]].map(([r, a, y], i) => ({ da: colpo(40 + i), a: colpo(41 + i), r, x: a, y, corpo: i === 7 ? .08 : .12, all: 'c', modo: 'taglio', py: .82 })),
  { da: FINALE + 1.9, a: 99, r: 'InfinityRemote', x: .5, y: .74, corpo: .088, all: 'c', py: .6, lime: 1 },
  { da: FINALE + 2.9, a: 99, r: x.gratis, x: .5, y: .848, corpo: .028, all: 'c', py: .665, pcorpo: .055, sottile: 1 },
];

/* ---------- La regia: ogni inquadratura è una funzione del tempo ---------- */
const vuoto = () => ({
  cam: [0, 2, 8], mira: [0, 1, 0], fov: 30, rollio: 0, quadro: [0, 0], fuoco: null, apre: 0, mano: 1,
  M: null, F: null, S: null, L: null, host: 0, ov: 1, conn: 0, onM: 1, onF: 1, gM: 1, gF: 1, gW: 1, disegno: -1, dito: null,
  key: [-.4, .7, -.6], keyC: [.1, .13, .5], env: .5, envR: 0, neb: [.006, .008, .05], nebK: .062, cielo: [.05, .07, .34], alb: [.03, .04, .15], lucido: 1.3, pri: 0, nucleo: 1, fascio: 0, luce: null,
  mare: 1, semi: 0, onde: [], vie: [], ril: null, muro: null, eq: 0, piedi: [], bande: 1, citta: null, piazza: 0, scheda: 0, terra: true, campo: 0, set: [], tubo: null, cifre: null,
  sciame: null, polvere: .5, esp: 1, bag: .75, str: .45, nero: 0, lampo: 0, lampoC: [1, 1, 1], zoom: 0, velo: [0, 0], vig: 1, volo: null, ritmo: 1, gl: 0, sp: 0, duo: 0, pompa: 1,
});
const PC = { p: [-3.3, 0, -.9], ry: .42, s: 1.25 }, TEL = { p: [3.3, 1.32, .9], ry: -.42, rx: -.05, s: 1.75 }, SRV = { p: [0, 0, -2.7], s: 1.25 };
const vetro = (o, w = [2.5, 1.406], loc = [0, .04, .05]) => { const c = cos(o.ry || 0), s = sin(o.ry || 0), y0 = (o.h ?? 1.42) * o.s; return { c: [o.p[0] + (loc[0] * c + loc[2] * s) * o.s, o.p[1] + y0 + loc[1] * o.s, o.p[2] + (loc[2] * c - loc[0] * s) * o.s], n: [s, 0, c], w: w[0] * o.s, h: w[1] * o.s }; };
const davanti = (v, d, su = 0) => [v.c[0] + v.n[0] * d, v.c[1] + su, v.c[2] + v.n[2] * d];
const VETRO = [-3.45, 3.3, -1.45], TRENO = 1.5; // centro della finestra; altezza del treno sulla città

function stato(t, P, asp) {
  const s = vuoto(), L = (a, b) => typeof a === 'number' ? lerp(a, b, P) : mix(a, b, P), b = (t - calma(0)) / BT, q = (t - DROP) / BT;
  /* gradi reali in verticale: in orizzontale conta la larghezza, così il quadro è lo stesso su ogni schermo */
  const gradi = f => 2 * atan(tan(f * PI / 360) * lerp(16 / 9 / min(asp, 2.39), 1, P)) * 180 / PI, copri = (v, f) => min(v.h, v.w / asp) / 2 / tan(gradi(f) * PI / 360);
  const base = o => s.piedi.push([o.p[0], o.p[2] + .4, 1.7 * o.s, 1.15 * o.s, 0, .5]), tondo = o => s.piedi.push([o.p[0], o.p[2], .72 * o.s, .72 * o.s, 0, .5]), puntaF = o => s.piedi.push([o.p[0], o.p[2], .5, .5, .22, .3]);
  /* due schermi giganti ai lati della città: la disposizione che torna per tutto il racconto */
  const insieme = () => { const k = L(1, .46); s.M = { ...PC, p: [PC.p[0] * k, 0, L(-.9, -2.6)], ry: L(.42, .2), s: L(1.25, 1) }; s.F = { ...TEL, p: [TEL.p[0] * k, L(1.32, 1.12), L(.9, 1.5)], ry: L(-.42, -.24), s: L(1.75, 1.5) }; base(s.M); puntaF(s.F); s.citta = [1, .27, 0, 0]; s.nebK = .05; s.campo = -1; return [s.M.p[0], s.M.p[2] + .5, s.F.p[0], s.F.p[2]]; };
  const strada = (x0, a, larg = .17, alt = .16, col = LIME) => s.vie.push([x0[0], x0[1], x0[2], x0[3], 0, a, larg, alt, col]);
  /* la stanza, con il PC sulla scrivania e il gatto accanto */
  const stanza = () => { s.set.push({ k: 'stanza' }, { k: 'gatto', p: [2.55, 1.3, .1], ry: -.45, s: .95 }, { k: 'luna' }); s.M = { p: [0, 1.3, -.35], ry: 0, s: 1.02 }; s.citta = [1, 1.25, 0, 7]; s.piazza = 9.6; s.campo = -4.5; s.mare = .15; s.nebK = .042; s.neb = [.012, .014, .085]; s.key = [-.62, .55, -.35]; s.keyC = [.13, .16, .62]; s.cielo = [.04, .05, .24]; s.env = .45; s.envR = .4; s.luce = { p: [-2.05, 2.2, .1], c: [1, .46, .18], i: 1.5 }; s.piedi.push([0, .3, 3.5, 1.5, 0, .55], [-3.4, .3, 1.4, 1.6, 0, .3], [3.4, .3, 1.4, 1.6, 0, .3]); };
  /* il treno, che corre sopra la città */
  const treno = () => { const x = t * 4.4; s.set.push({ k: 'treno', p: [x, TRENO, 0], terra: TRENO }); s.citta = [1, 1.55, x, 4.4]; s.piazza = 6; s.campo = -5; s.nebK = .045; s.neb = [.012, .014, .085]; s.key = [-.3, .75, .5]; s.keyC = [.12, .15, .5]; s.cielo = [.05, .06, .3]; s.env = .7; s.envR = 1 + t * .25; s.luce = { p: [x + 1.2, TRENO + 3.6, 1.2], c: [.55, .65, 1], i: 1.1 }; return x; };
  const cometa = (p, ry = 0, rx = 0, sc = 1) => { s.set.push({ k: 'cometa', p, ry, rx, s: sc }); s.luce = { p, c: [.6, 1, .12], i: 3 }; };
  const notturna = () => { s.neb = [.01, .012, .08]; s.keyC = [.13, .17, .72]; s.cielo = [.045, .06, .3]; s.nebK = .05; };

  if (b < 4) { /* 1. Il tuo PC è lì: la stanza di notte, il PC si accende */
    const on = fra(b, 0, .5), k = fra(t, 0, calma(4)); stanza(); s.onM = on; s.gM = on * (1 + 2 * exp(-max(0, b) * BT * 5)); s.host = 0;
    s.cam = L([lerp(3.3, 1.5, sm(k)), lerp(3.5, 3.15, k), lerp(8.6, 7, k)], [lerp(1.5, .5, sm(k)), 3.3, lerp(10.5, 9.2, k)]); s.mira = L([lerp(-.9, -.55, k), 2.72, -.6], [-.2, 2.7, -.6]); s.fov = L(37, 44); s.fuoco = null; s.apre = 5; s.nero = 1 - dolce(t, .1, 1.1); s.str = .7; s.polvere = .9;
  } else if (b < 8) { /* 2. Tu sei qui: sul treno, dall'altra parte della città */
    const x = treno(), e = esce(fra(b, 4, 6.2)), v = .012 * sin(t * 12) * cos(t * 7.3); s.F = { p: [x + L(.72, 0), TRENO + lerp(-.4, L(1.42, 1.12), e) + .012 * sin(t * 1.7), 1.35], ry: lerp(-1.6, L(-.3, -.1), e), rx: -.08, rz: lerp(.35, .03, e), s: L(1.5, 1.5) }; s.onF = fra(b, 5.1, 5.6); s.gF = .9;
    s.cam = [x + lerp(-.45, .05, fra(b, 4, 8)), TRENO + 1.72 + v, L(5, 6.2) - fra(b, 4, 8) * .35]; s.mira = [x + .05, TRENO + 1.78 + v, -1.7]; s.fov = L(34, 42); s.apre = L(15, 12); s.fuoco = s.cam[2] - 1.35; s.conn = 1; s.polvere = .8;
  } else if (b < 12) { /* 3. Tre passaggi: i numeri si montano sopra la città */
    const x = (b - 8) * BT, g = entra(fra(b, 11, 12)), sc = L(1, .43); notturna(); s.citta = [1, .8, 0, 99]; s.set.push({ k: 'numeri', p: [0, L(3, 3.4), 0], s: sc, gruppi: [0, 1, 2].map(i => fra(b, 8 + i, 8.9 + i)), ry: .08 * sin(t * .8) });
    s.cam = mix([lerp(-5.4, -2.4, sm(x / 2.7)), 7.4 - x * .55, L(11, 13.5) - x * .3], [L(-2.75, -1.18), L(4.15, 3.9), L(3.4, 2.6)], g); s.mira = mix([0, L(3.55, 3.7), 0], [L(-2.75, -1.18), L(4.1, 3.85), 0], g); s.fov = L(40, 42); s.zoom = g * .2; s.apre = 4; s.key = [-.4, .6, .55]; s.keyC = [.22, .27, .8]; s.luce = { p: [0, 5, 3], c: LIME, i: 1.2 }; s.campo = -2.5; s.nebK = .044;
    for (let i = 0; i < 3; i++) if (b > 8 + i) s.onde.push([(i - 1) * 2.75 * sc, 0, x - i * BT, .7, LIME, 5]);
  } else if (b < 18) { /* 4. Avvia il server: dentro il PC, tra memorie e ventole */
    const x = (b - 12) * BT, su = esce(fra(b, 12.2, 14)), acc = b > 14 ? 1 : 0, y = (b - 14) * BT, k = sm(fra(b, 12, 18)), a = lerp(-.95, .42, k), R = L(lerp(5.4, 6.6, k), 8.6); s.scheda = 1; s.mare = 0; s.set.push({ k: 'dentro' }); s.S = { p: [0, lerp(-2.3, .06, su), 0], s: 1.12 };
    s.cam = [R * sin(a), lerp(.75, 2.7, k), R * cos(a)]; s.mira = [0, L(lerp(.9, 1.25, k), 1.3), -.5]; s.fov = L(37, 40); s.quadro = [L(.16, 0), L(0, .1)]; s.nucleo = .25 + acc * (1 + 2.6 * exp(-y * 3)); s.pri = acc * (4 + 12 * exp(-y * 2.6)); s.fascio = acc * (.24 + .9 * exp(-y * 2.2)); s.env = .5 + acc * .25; s.envR = 1 + x * .22;
    s.key = [-.35, .65, .6]; s.keyC = [.13, .16, .6]; s.cielo = [.045, .06, .3]; s.apre = L(9, 7); s.neb = [.006, .008, .06]; s.nebK = .052; s.lucido = 1.1; s.polvere = .5 + acc * .5; if (acc) { s.onde.push([0, 0, y, 1, LIME, 5.2], [0, 0, y - BT, .6, LIME, 5.2], [0, 0, y - 2 * BT, .5, LIME, 4.6]); } s.lampo = acc * exp(-y * 9) * .22; s.lampoC = [.784, .969, .318];
  } else if (b < 23) { /* 5. Apri l'app sul PC: compare l'ID */
    const x = (b - 18) * BT, k = sm(x / (5 * BT)), g = io(fra(b, 19.3, 20.3)), n = fatte(b); stanza(); s.host = 1; s.gM = 1.1; s.cam = L([lerp(-1.6, .5, k), lerp(3.3, 2.95, k), lerp(5.6, 6.5, k)], [lerp(-.6, .2, k), 3.1, lerp(8.4, 9, k)]); s.mira = L([lerp(-.4, -.55, g), lerp(2.6, 2.4, g), 0], [0, 2.5, 0]); s.fov = L(37, 42); s.quadro = [L(.13, 0), 0]; s.apre = 7; s.fuoco = L(5.6, 8);
    s.cifre = { testo: 'id', b }; s.set.push({ k: 'cifre', p: [L(-.3, 0), L(1.8, 1.6), L(2.1, 2.2)], s: L(.049, .036), forma: fra(b, 19.1, 20.2) }); s.luce = { p: [0, 2, 2.9], c: mix([1, .46, .18], LIME, g), i: 1.5 + 2.6 * (n ? exp(-(b - BLOCCO[n / 3 - 1]) * BT * 5) : 0) };
  } else if (b < 32) { /* 6. Scrivi l'ID sul telefono, poi il vuoto, poi Connetti */
    const x = treno(), y0 = TRENO, g = io(fra(b, 28.3, 29.6)), h = io(fra(b, 29.8, 31)), v = b > 30 ? 0 : .008 * sin(t * 12), pr = b >= PREME ? (b - PREME) * BT : -1, n = CIFRE.filter(c => b >= c).length, z = .9; s.F = { p: [x, y0 + 1.35, z], ry: lerp(-.52, -.16, sm(fra(b, 23, 28))) * (1 - g * .5), rx: -.1, rz: 0, s: 2 }; s.conn = 1; s.gF = 1;
    const k = fra(b, 23, 28); s.cam = mix(mix(L([1.1 - k * .55, 1 + k * .2, 3 - k * .1], [.35 - k * .25, 1.2, 4.7]), L([.1, 1.44, 1.75], [.05, 1.42, 2.6]), g), L([.02, 1.55, .95], [0, 1.53, 1.85]), h).map((c, i) => c + [x, y0 + v, z][i]); s.mira = mix(mix(L([0, 1.27, 0], [0, 1.28, 0]), [0, 1.52, 0], g), [0, 1.545, 0], h).map((c, i) => c + [x, y0 + v, z][i]); s.fov = L(33, 34); s.quadro = [L(.19, 0) * (1 - g), L(0, -.09) * (1 - g)]; s.apre = lerp(13, 20, h); s.env = 1; s.polvere = .7;
    s.luce = { p: [x - .8, y0 + 2.2, z + 1.4], c: [.6, .7, 1], i: .9 + (n ? 2.2 * exp(-(b - CIFRE[n - 1]) * BT * 9) : 0) };
    const vu = fra(b, 29.9, 30.2) * (pr < 0 ? 1 : 0); s.esp = 1 - .62 * vu; s.vig = 1 + .5 * vu; s.zoom = vu * .03 * (1 + sin((b - 30) * PI * 4)); if (pr >= 0) { const c = fra(b, PREME, 32); s.lampo = exp(-pr * 16) * .35 + entra(c) * .55; s.lampoC = [.784, .969, .318]; s.gl = .15 + c * .8; s.sp = c * .03; s.zoom = c * c * .3; s.scossa = c * 1.4; s.nero = fra(b, 31.86, 31.9); s.esp = 1 + c; }
  } else if (q < 1.5) { /* 7. L'esplosione: il segnale parte tra i grattacieli */
    const x = q * BT, z = 16 - 24 * x - 8 * (1 - exp(-7 * x)); notturna(); s.citta = [1, 1.7, 0, 99]; s.campo = -3.4; cometa([.05, .5 + .06 * sin(t * 9), z - .35], 0, 0, .8); s.cam = [.05 + .12 * sin(x * 5), L(.66, .8) + x * .25, z + lerp(1.1, 2.3, esce(fra(x, 0, .5)))]; s.mira = [.05, .9 + x * .5, z - 4]; s.fov = L(66, 78); s.rollio = .16 * sin(x * 6.5); s.zoom = .05 + .2 * exp(-x * 7); s.lampo = exp(-x * 6) * .85; s.lampoC = [.92, 1, .75]; s.duo = x < .05 ? 1 : 0; s.bag = 1; s.mano = 2; s.gl = .5 * exp(-x * 9); s.sp = .02 * exp(-x * 5);
  } else if (q < 2.5) { /* 8. Una traversa, di faccia */
    const x = (q - 1.5) * BT, X = -14 + 22 * x; notturna(); s.citta = [1, 1.6, 0, 99]; cometa([X, .42, .05], -PI / 2, 0, .8); s.cam = [X + lerp(1.3, 3, x / BT), .3, .3 - x * .3]; s.mira = [X - 3, .85, .05]; s.fov = L(62, 74); s.rollio = -.14 + x * .3; s.zoom = .06; s.bag = 1; s.mano = 2; s.campo = 0; s.campoX = -4.6;
  } else if (q < 4) { /* 9. Su per la torre del server, e tutto si ferma */
    const x = (q - 2.5) * BT, st = q >= 3, y = (q - 3) * BT, c = 5.55, a = .5 + .5 * y, k = esce(fra(q, 2.5, 3.1)); notturna(); s.citta = [1, 1.1, 0, 0]; s.piazza = 1.9; s.set.push({ k: 'torre' }); s.S = { p: [0, c, 0], s: 1.15 }; s.nucleo = st ? 1.6 + 3 * exp(-y * 3) : .6; s.pri = st ? 5 + 14 * exp(-y * 2.5) : 1; s.fascio = st ? .4 + 1.2 * exp(-y * 2) : 0;
    if (!st) cometa([.95, lerp(.4, c + .9, entra(fra(q, 2.5, 3)) * .5 + fra(q, 2.5, 3) * .5), .95], 0, PI / 2); s.cam = mix([2.6, .7, 5.4], [L(4.6, 6.4) * sin(a), c + 2.1, L(4.6, 6.4) * cos(a)], st ? 1 : entra(k)); s.mira = mix([0, 2.6, 0], [0, c + .55, 0], k); s.fov = L(50, 56); s.rollio = .12 * (1 - k); s.zoom = st ? 0 : .08; s.onde.push([0, 0, y * .9, st ? 2.2 : 0, LIME, 7], [0, 0, y * .9 - .22, st ? 1.4 : 0, COBALTO, 7]); s.lampo = st ? exp(-y * 10) * .5 : 0; s.lampoC = [.784, .969, .318]; s.apre = 4; s.campo = -1.5; s.sp = st ? .02 * exp(-y * 6) : 0;
  } else if (q < 5) { /* 10. Giù verso casa, dritti alla finestra */
    const x = (q - 4) * BT, k = x / BT, z = lerp(-19, -2.9, k * .7 + k * k * .3); stanza(); s.onM = .0; s.citta = [1, .75, 0, 0]; s.piazza = 4.6; s.campo = 3.2; cometa([VETRO[0], lerp(1.9, VETRO[1] - .2, sm(k)), z + 3.1], PI, 0, .55); s.cam = [VETRO[0] + .25 * sin(k * 5), lerp(2.5, VETRO[1] + .1, k), z]; s.mira = [VETRO[0], VETRO[1] - .1, z + 5]; s.fov = L(62, 74); s.zoom = .06 + .08 * k * k; s.rollio = .14 * sin(k * 6); s.set[2] = { k: 'vetri' }; s.set.push({ k: 'facciata' }); s.key = [.3, .6, -.7]; s.keyC = [.3, .36, 1]; s.bag = 1; s.mano = 2; s.nebK = .05; s.cielo = [.07, .09, .4];
  } else if (q < 8) { /* 11. La finestra va in frantumi, il segnale entra nel PC */
    const x = (q - 5) * BT, k = io(fra(q, 5, 6.7)), arr = q >= 6.5, y = (q - 6.5) * BT, m = [0, 2.79, -.25]; stanza(); s.set.push({ k: 'vetri', scop: .16 + 1.5 * (1 - exp(-x * 1.5)), orig: [VETRO[0], VETRO[1], VETRO[2] - .4] }); s.onM = arr ? 1 : 0; s.host = arr ? 1 - fra(q, 6.9, 7.5) : 1; s.gM = arr ? 1 + 3.4 * exp(-y * 4) : 1;
    const pa = mix(mix([VETRO[0], VETRO[1] + .1, -1.9], [-2.6, 3.5, 2.6], k), mix([-2.6, 3.5, 2.6], L([.25, 2.95, 5], [.1, 2.95, 7]), k), k); s.cam = mix(pa, L([.1, 2.85, 3.5], [.05, 2.85, 5.6]), arr ? esce(fra(q, 6.5, 8)) * .8 : 0); s.mira = mix([VETRO[0] + 1.2, 2.9, 3.4], m, sm(fra(q, 5.05, 6.1))); s.fov = L(lerp(60, 44, k), 60); s.rollio = -.22 * sin(k * PI); s.zoom = .1 * (1 - k) + (arr ? .16 * exp(-y * 6) : 0); s.lampo = max(exp(-x * 9) * .55, arr ? exp(-y * 6) * .75 : 0); s.lampoC = arr ? [.9, 1, .7] : [.8, .88, 1]; s.bag = 1; s.sp = .02 * exp(-x * 5) + (arr ? .025 * exp(-y * 5) : 0); s.gl = arr ? .6 * exp(-y * 7) : 0;
    if (!arr) { const e = sm(fra(q, 5, 6.5)), c = mix(mix([VETRO[0], VETRO[1] - .2, .4], [-1.6, 3.4, 2.6], e), mix([-1.6, 3.4, 2.6], m, e), e); cometa(c, lerp(PI, 0, sm(fra(q, 5.2, 6.2))), 0, .5); } s.apre = 3;
  } else if (q < 12) { /* 12. Collegamento diretto: i pixel volano sopra la città */
    const v = insieme(), x = (q - 8) * BT, g = io(fra(q, 10.9, 12)); notturna(); strada(v, 1, .2, .17); s.piedi.push([0, 0, .1, .1, 0, 0]); s.cam = mix(L([2.6 - x * 1.1, 3.3 + x * .15, 11.2 - x * .35], [.7 - x * .35, 5, 16]), L([.5, 2.75, 3.1], [.15, 2.8, 3.6]), g); s.mira = mix(L([0, 1.05, -.4], [-.28, 1.1, -.8]), L([-.3, 2.35, 0], [0, 2.6, 0]), g); s.fov = lerp(L(31, 36), 46, g); s.apre = 6; s.zoom = .12 * exp(-x * 6);
    s.onde.push([(v[0] + v[2]) / 2, (v[1] + v[3]) / 2, x, 1.2, LIME, 7.5], [(v[0] + v[2]) / 2, (v[1] + v[3]) / 2, x - 1.5 * BT, .8, COBALTO, 7]); s.sciame = { q: fra(x, .02, .5), cif: dolce(q, 10.9, 11.4), arco: L(1.5, 1.75), f: t * .42 - .32 * dolce(q, 10.9, 11.3) * (q - 10.9) * BT }; s.key = [.45, .5, -.72]; s.keyC = [.14, .18, .75]; s.env = .7; s.envR = 1.4 + x * .2; s.lampo = exp(-x * 8) * .5; s.lampoC = [.9, 1, .75]; s.cielo = [.05, .066, .33];
  } else if (q < 16) { /* 13. Cifrato: un tunnel di zeri e uno, il lucchetto si chiude */
    const x = (q - 12) * BT, chi = (q - 15) * BT, k = 1 - Math.pow(1 - fra(q, 12.4, 15), 2.2), fine = entra(fra(q, 15.35, 16)), d = lerp(lerp(15, L(4.6, 7.2), k), -.4, fine); s.terra = false; s.mare = 0; s.tubo = { p: [0, 2, 1.5], z: x * 9 + 2.2 * CASSA.filter(h => h >= 12 && h <= q).reduce((a, h) => a + 1 - exp(-(q - h) * BT * 6), 0), lum: 1 + .7 * eco(CASSA, q, 8), ap: 0 };
    s.set.push({ k: 'lucchetto', p: [0, 2 - lerp(1.42, 1.08, fine), -d], s: .95, terra: -9, forma: fra(q, 12.7, 14.2), alza: .82 * (1 - entra(fra(q, 14.62, 15))), ry: .5 * (1 - sm(fra(q, 13, 14.9))) * cos(t * 2) }); s.cam = [.12 * sin(t * 1.3), 2 + .1 * cos(t * 1.7), 1.2]; s.mira = [0, 2, -6]; s.fov = L(58, 66); s.rollio = x * .35; s.neb = [.003, .004, .03]; s.nebK = .05; s.key = [.35, .6, .75]; s.keyC = [.4, .45, .8]; s.cielo = [.12, .14, .5]; s.luce = { p: [.9, 3.4, -d + 2.4], c: [.9, 1, .7], i: 2.4 + (chi > 0 ? 9 * exp(-chi * 6) : 0) }; s.lampo = chi > 0 ? exp(-chi * 9) * .55 : 0; s.lampoC = [.784, .969, .318]; s.zoom = .06 + .1 * eco(CASSA, q, 9) + fine * .3; s.bag = .9; s.polvere = 0; s.nero = fra(q, 15.8, 16) * .9; s.sp = chi > 0 ? .02 * exp(-chi * 7) : 0;
  } else if (q < 17.5) { /* 14. Dentro lo schermo */
    stanza(); const gr = vetro(s.M), u = fra(q, 16, 17.5), k = u * .25 + entra(u) * .75, d1 = copri(gr, 30), d = exp(lerp(log(6.2), log(d1 * .995), k)), g = sm(fra(q, 16, 17)); s.cam = [lerp(1.9, 0, g) * (d / 6.2), lerp(gr.c[1] + .8, gr.c[1], g), gr.c[2] + d]; s.mira = gr.c; s.fov = lerp(L(38, 40), 30, g); s.zoom = .12 + .1 * k * (1 - u); s.ov = 1 - fra(q, 16.9, 17.35); s.mano = 1 - k; s.vig = 1 - k * .6; s.str = .4 * (1 - k) + .1; s.bag = .7 - .3 * k; s.bande = 1 - k; s.apre = 3 * (1 - k); s.lampo = exp(-(q - 16) * BT * 9) * .4; s.duo = 0;
  } else if (q < 22) { /* 15. In volo con i pixel: di colpo lento, poi via */
    const v = lento(q, 19, 20, .1); s.volo = VOLO(q); s.ritmo = v * (1.1 + .7 * eco([17.5, 20, 20.75, 21.5], q, 4)); s.zoom = .012 + .05 * s.ritmo + .05 * exp(-abs(q - 20) * 5) * (q >= 20 ? 1 : 0); s.bag = .55; s.str = .15; s.vig = .7; s.mano = 0; s.bande = 0; s.sp = q >= 20 ? .02 * exp(-(q - 20) * BT * 6) : 0;
  } else if (q < 26) { /* 16. ...ed esci dal telefono */
    const x0 = treno(), x = (q - 22) * BT, k = io(fra(q, 22, 24.2)); s.F = { p: [0, 1.4, .9], ry: lerp(0, -.3, k), rx: lerp(0, -.05, k), s: 2 }; const o = s.F, yv = .439 - .878 * (VISTA.alto + VISTA.basso) / 2, gr = vetro({ ...o, h: 0, ry: 0 }, [.406, .406 * 9 / 16], [0, yv, .0275]), d0 = copri(gr, 30) * .995;
    s.cam = mix([gr.c[0], gr.c[1], gr.c[2] + exp(lerp(log(d0), log(L(4.2, 5.6)), k))], [L(.65, .2), 1.35, gr.c[2] + L(4.05, 5.5)], sm(fra(q, 22.8, 26)) * .9); s.mira = mix(gr.c, [0, L(1.4, 1.42), .9], k); for (const v of [s.cam, s.mira, s.F.p]) { v[0] += x0; v[1] += TRENO; } s.fov = 30; s.quadro = [L(.17, 0) * k, L(0, .05) * k]; s.ov = fra(q, 22.5, 23.1); s.mano = k; s.apre = 11 * k; s.env = 1; s.vig = lerp(.7, 1, k); s.str = lerp(.15, .5, k); s.bag = lerp(.55, .75, k); s.zoom = .18 * (1 - k); s.bande = sm(fra(q, 22.1, 23.6));
  } else if (q < 32) { /* 17. Tocchi qui. Succede lì. */
    const x = (q - 26) * BT, r = io(fra(q, 28.85, 29.45)), S = 1.42, Y = 1.3 * S; stanza(); const X = L(1.7, .12), Z = -4.6; s.set[0] = { k: 'stanza', p: [X, 0, Z + .35 * S], s: S }; s.set[1] = { k: 'gatto', p: [X + L(-2.5, 1.9), Y, Z + .75 * S], ry: L(.35, -.35), s: 1.35 }; s.set[2] = { ...s.set[0], k: 'luna' }; s.piedi = []; s.piazza = 15; s.campo = -4; s.luce = { p: [X - 2.9, Y + 1.3, Z + .7], c: [1, .46, .18], i: 1.7 };
    s.disegno = TRATTO(q); s.dito = 1; s.M = { p: [X, Y, Z], ry: L(-.1, 0), s: 1.45 }; s.F = { p: [L(-1.2, 0), Y + L(1.16, .62), L(1.35, 1.2)], ry: L(.3, .1), rx: -.1, rz: L(-.03, 0), s: 1.55 }; s.cam = L([lerp(-.75, .3, sm(x / 4)), Y + 1.42 - x * .02, 5.15 - x * .1], [.1, Y + 1.8, 6.1]); s.mira = L([.1, Y + 1.36, -1.6], [0, Y + 1.5, -1]); s.fov = L(35, 40);
    const dF = hypot(s.cam[0] - s.F.p[0], s.cam[1] - s.F.p[1], s.cam[2] - s.F.p[2]), dM = hypot(s.cam[0] - s.M.p[0], s.cam[1] - Y - 2, s.cam[2] - s.M.p[2]); s.fuoco = lerp(dF, dM, r); s.apre = L(20, 14); s.gM = 1.15; s.gF = .9; s.env = .8; s.envR = 2.4 + x * .1; s.key = [-.4, .6, .4]; s.keyC = [.12, .15, .55];
  } else if (q < 40) { /* 18. La strada è chiusa: passa dalla torre del server */
    const v = insieme(), x = (q - 32) * BT, okk = q >= 36, y = (q - 36) * BT, m = [(v[0] + v[2]) / 2, (v[1] + v[3]) / 2], mu = lim(molla(x - .02, 9, 14), 0, 1.1), ts = L(.34, .3), S = [L(-.35, .85), L(-4, -4.4)]; notturna(); s.piedi.push([m[0], m[1], .75, 1.5, 0, .4], [S[0], S[1], 1.1, 1.1, 0, .4]); s.set.push({ k: 'torre', p: [S[0], 0, S[1]], s: ts }); s.S = { p: [S[0], 5.55 * ts, S[1]], s: .72 };
    const a = CADUTA(q) * 2; s.cam = okk ? L([lerp(2.6, .6, sm(y / 2.7)), 3.5 - y * .1, 11.3 - y * .5], [.6, 5.4, 16.2]) : L([-3.9 + a * 1.6, 2.5 + a * .4, 9.4 - a * .7], [-1.4 + a, 5, 15.4]); s.mira = okk ? L([-.1, 1.2, -1], [0, 1.2, -1.2]) : L([-.2, 1, -.3], [-.1, 1, -1]); s.fov = L(okk ? 31 : 33, 36); s.apre = 5;
    strada(v, okk ? .44 : .44 + .56 * exp(-x * 9), .2, .17, okk ? [.12, .02, .03] : [1, .2, .06]); s.muro = [m[0], m[1], 1.15, mu * (okk ? .7 : 1)]; for (const [i, dx, dz, ry] of [[0, -1.05, 1, 1.35], [1, .95, .85, 1.75], [2, -1, -.95, 1.6]]) s.set.push({ k: 'barriera', p: [m[0] + dx, molla(x - .06 * i, 8, 12) < .02 ? -2 : (1 - lim(molla(x - .08 * i, 8, 12), 0, 1.2)) * 2.2, m[1] + dz], ry, s: L(.62, .5) });
    if (okk) { const k1 = sm(fra(q, 36, 36.7)), k2 = sm(fra(q, 36.5, 37.3)); s.vie.push([v[2], v[3], S[0], S[1], 0, k1, .14, .14, LIME], [S[0], S[1], v[0], v[1], 0, k2, .14, .14, LIME]); }
    s.sciame = okk ? { q: fra(q, 36.4, 37.4), cif: 1, rel: 1, arco: 1.2 } : { q: 1 - fra(q, 34.9, 35.9) * .85, cif: 1, blk: fra(x, 0, .12), arco: L(1.5, 1.75), f: a * 1.5 + 12.3 }; s.nucleo = okk ? 1.8 + 2.6 * exp(-y * 2.5) : .6; s.pri = okk ? 3.5 + 9 * exp(-y * 2.4) : .5; s.fascio = okk ? .3 + .9 * exp(-y * 2) : 0;
    s.keyC = okk ? [.14, .18, .75] : [.4, .07, .13]; s.key = [.45, .5, -.72]; s.env = okk ? .7 : .4; s.envR = 1.8; s.cielo = okk ? [.05, .066, .33] : [.06, .028, .13]; s.neb = okk ? [.01, .012, .08] : [.022, .008, .05]; s.onde.push([m[0], m[1], x, okk ? 0 : 1.1, CORALLO, 7]); if (okk) s.onde.push([S[0], S[1], y, 1.4, LIME, 6.5]); s.lampo = okk ? exp(-y * 9) * .35 : exp(-x * 11) * .5; s.lampoC = okk ? [.784, .969, .318] : [1, .42, .32]; s.duo = x < .05 ? 1 : 0; s.disegno = 1; s.gl = okk ? 0 : .5 * exp(-x * 7); s.sp = .02 * exp(-(okk ? y : x) * 6);
  } else if (q < 48) { /* 19-26. Un battito per funzione */
    const n = floor(q) - 40, x = (q - 40 - n) * BT, u = x / BT, k = esce(u); s.keyC = [.2, .24, .85]; s.key = [-.4, .55, .6]; s.cielo = [.05, .066, .34]; s.env = .8; s.envR = 1 + n + x; s.apre = 5; s.mare = .4; s.zoom = .13 * exp(-x * 8); s.sp = .022 * exp(-x * 9); s.gl = .35 * exp(-x * 16); s.rollio = (n % 2 ? -1 : 1) * .05 * exp(-x * 4); s.neb = [.01, .012, .09];
    const luce = (p, c = [1, 1, .8], i = 2.4) => { s.luce = { p, c, i }; };
    if (n === 0) { s.M = { p: [0, 0, 0], ry: lerp(-.5, -.18, k), s: L(1.35, .95) }; s.citta = [1, 1, 0, 4]; s.piazza = 8; s.cam = L([-1.1 + x * .6, 1.4, 6.3 - x * .8], [-.2 + x * .1, 1.7, 11.5]); s.mira = L([0, 1.62, 0], [0, 1.6, 0]); s.fov = L(38, 34); s.gM = 1.25; base(s.M); s.semi = .3; }
    else if (n === 1) { s.eq = lim(molla(x + .03, 9, 12), 0, 1.2); s.mare = .1; const c = max(eco(CASSA, q, 11), eco(RULLANTE, q, 13) * .8); for (const l of [-1, 1]) s.set.push({ k: 'casse', p: [l * L(3.25, 1.25), 0, L(-1.4, -2.4)], ry: -l * .32, batt: c, s: L(1, .62) }); s.cam = L([-.9 + x * 2.4, 1.9, 8.4 - x], [0, 3.2, 12]); s.mira = [0, 1.55, -1]; s.fov = L(40, 42); luce([0, 3.4, 2.5], LIME, 2 + 3 * c); s.bag = .9; }
    else if (n === 2) { s.set.push({ k: 'file', p: [0, .1, 0], volo: .12 + u * 1.05, s: L(1, .72), ry: .35 - x * .5 }); s.cam = L([1.6 - x * 1.4, 2.5, 7.4 - x * .8], [0, 3, 11]); s.mira = [0, L(1.1, 1.45), 0]; s.fov = L(38, 40); luce([2, 4, 3], [1, .85, .6], 3); s.onde.push([0, 0, x, 1, COBALTO, 8]); }
    else if (n === 3) { s.set.push({ k: 'fumetti', p: [0, .35, 0], gruppi: [fra(u, -.25, .2), fra(u, .2, .6), fra(u, .5, .85)], s: L(1, .5), ry: .12 - x * .3 }); s.cam = L([.5 - x, 2, 7.6 - x * .7], [0, 2.2, 11]); s.mira = [0, 1.95, 0]; s.fov = L(38, 40); luce([0, 4, 4], [1, .95, .8], 1.5); s.onde.push([-1.5, 0, x, .7, COBALTO, 7]); }
    else if (n === 4) { const w = lim(u * 1.08), z = punta(w); s.ril = { a: 'vuoto', b: 'lavagna', w, k: 1, h: .3, e: 1.3, c: [0, 0], col: LIME }; s.mare = .15; s.cam = L([1 - x, 7.6, 7.2 - x * .4], [-.75, 17, .02]); s.mira = [L(0, -.75), .2, L(.4, 0)]; s.fov = L(42, 46); s.rollio += P * PI / 2; s.set.push({ k: 'matita', p: [z[0] * .1, .35 + (z[2] < .5 ? .3 : 0), z[1] * .1], rz: -.5 + .08 * sin(t * 30), rx: .38, s: .95, terra: -3 }); luce([2, 5, 3], [1, 1, .85], 4); }
    else if (n === 5) { s.set.push({ k: 'gamepad', p: [0, L(1.05, 1.5), 0], s: L(1.15, .78), ry: lerp(-.95, .22, k) + .1 * x, rx: -.32, rz: .12 - .16 * k, batt: eco([40, 40.5, 45, 45.25, 45.5, 45.75], q, 16) }); s.cam = L([-.4 + x * .5, 2.2, 6.7 - x * .7], [0, 2.4, 10.6]); s.mira = [0, 1.95, 0]; s.fov = L(38, 40); luce([1.6, 4, 3.4], [1, .9, .8], 1.3); s.semi = .7; s.onde.push([0, 0, x, 1.1, LIME, 7.5]); }
    else if (n === 6) { notturna(); s.citta = [1, .62, 0, 99]; const pp = L([[-3.1, -1.6], [0, 0], [3, -2.2], [-1.9, 2], [2.4, 1.7]].map(v => v[0]), [-1.4, 0, 1.3, -.9, 1.1]).map((X, i) => [X, [-1.6, 0, -2.2, 2, 1.7][i]]); pp.forEach(([X, Z], i) => { const e = lim(molla(x - i * .06 + .06, 8, 15), 0, 1.25); s.set.push({ k: 'spillo', p: [X, 1.25 + (1 - e) * 4 + .05 * sin(t * 5 + i), Z], s: i === 1 ? 1.9 : 1.3, ry: t * 1.6 + i, terra: -5 }); if (i < 4) s.onde.push([X, Z, x - i * .06, .5, COBALTO, 4]); }); [0, 2, 4].forEach(i => s.vie.push([0, 0, pp[i][0], pp[i][1], 0, sm(fra(u, .1, .55)), .1, .5, LIME])); s.cam = L([-3 + x * 2, 6, 7.6], [0, 9, 9.5]); s.mira = [0, .5, L(.1, 0)]; s.fov = L(40, 42); luce([0, 4, 1], LIME, 2); }
    else { s.L = { p: [L(1.8, .5), 0, L(1, 1.6)], ry: L(-.5, -.35), s: L(1.7, 1.45) }; s.M = { p: [L(-1.75, -.3), 0, L(-1.2, -2.2)], ry: L(.35, .15), s: L(1.1, .92) }; s.cam = L([lerp(1.1, .1, u), 2.3, 8.7 - x * .5], [.3, 3.2, 11]); s.mira = L([0, .86, 0], [0, 1.15, 0]); s.fov = L(34, 36); s.citta = [1, .8, 0, 5]; s.piazza = 9; s.sciame = { q: .9, cif: 1, arco: .8, portatile: 1 }; s.zoom += .3 * entra(fra(u, .6, 1)); base(s.M); s.piedi.push([s.L.p[0], s.L.p[2], 1.3, .95, 0, .5]); s.nero = fra(q, 47.93, 47.97); }
  } else { /* 27. L'infinito: le bande si aprono e il quadro diventa pieno */
    const x = t - FINALE, n = esce(fra(x, 0, 1.8)), c = dolce(x, .5, 2.8), a = L(1.98, .93), cy = L(2.36, 3.3); s.finale = 1; s.bande = 1 - io(fra(x, 0, 1.1)); s.citta = [1 - c, .5, 0, 0]; s.piazza = 1.5; s.M = { p: [lerp(L(-4.6, -3), -a, n), cy - 1.42 * L(.84, .46) + .02 * sin(t * .9) - (1 - n) * 1.5, lerp(-3, -.6, n)], ry: lerp(1.6, .4, n) + .03 * sin(t * .5), s: L(.84, .46) }; s.F = { p: [lerp(L(5, 3), a + .02, n), cy + .03 * sin(t * .8 + 2) - (1 - n), lerp(3, .55, n)], ry: lerp(-2, -.4, n) + .04 * sin(t * .55 + 1), rx: -.05, rz: -.08 * n, s: L(1.72, .92) };
    s.cam = L([lerp(-2.6, 0, sm(fra(x, 0, 4))) + .25 * sin((x - 4) * .25) * fra(x, 4, 8), lerp(1.2, 2, n), lerp(7.6, 10.6, esce(fra(x, 0, 3)))], [0, 2.4, 11.8]); s.mira = L([0, 1.42, 0], [0, 2.1, 0]); s.fov = L(30, 34); s.apre = 3; s.fuoco = L(10.6, 11.8);
    s.sciame = { q: 0, inf: lim(.12 + x * .95), ia: L(2.95, 1.45), iw: L(.56, .27), c: [0, cy, 0], ir: .12 * sin(t * .3), gr: L(1.15, .85), lum: .92 }; s.neb = mix([.01, .013, .09], [.012, .026, .86], c); s.cielo = mix([.045, .06, .32], [.12, .17, 1.3], c); s.alb = mix([.03, .04, .15], [.03, .05, .75], c); s.nebK = lerp(.055, .075, c); s.keyC = mix([.12, .16, .7], [.3, .4, 1.3], c); s.key = [.3, .75, .4]; s.env = lerp(.7, 1.35, c); s.envR = 1.2 + x * .06; s.lucido = lerp(1.3, .45, c); s.vig = lerp(1, .35, c); s.mare = 1.3;
    s.onde.push([0, 0, x, 1.6, LIME, 8], [0, 0, x - .35, .9, CORALLO, 8]); s.lampo = exp(-x * 5) * .8; s.lampoC = [.9, 1, .75]; s.duo = x < .05 ? 1 : 0; s.bag = lerp(1, .38, c); s.str = lerp(.5, .1, c); s.polvere = .4; s.disegno = 1; s.pompa = 0;
  }
  s.gradi = gradi(s.fov); if (q >= 0 && s.pompa && s.volo === null) s.gradi *= 1 - .035 * eco(CASSA, q, 10) - .018 * eco(RULLANTE, q, 12); return s;
}
/* colpi di macchina: l'immagine vibra per un attimo */
const COLPI = [...[[8, .4], [9, .4], [10, .5], [14, .9], [20.5, .3], [21.25, .3], [22, .5], [PREME, .8]].map(([b, f]) => [calma(b), f]), ...CASSA.filter(h => h < 17 || h > 21).map(h => [colpo(h), .3]), ...RULLANTE.filter(h => h < 17 || h > 22).map(h => [colpo(h), .35]), ...[[0, 1.6], [3, .6], [5, 1.5], [6.5, 1.2], [8, 1.1], [15, 1.3], [32, 1.6], [36, .9], [40, .5], [44, .5], [48, 1.5]].map(([b, f]) => [colpo(b), f])].sort((a, b) => a[0] - b[0]);

export async function creaFilm({ cv, testi, connetti, mobile }) {
  const ren = new THREE.WebGLRenderer({ canvas: cv, antialias: false, alpha: false, depth: false, stencil: false, powerPreference: 'high-performance' }); ren.autoClear = false; ren.toneMapping = THREE.NoToneMapping; ren.outputColorSpace = THREE.LinearSRGBColorSpace; ren.debug.checkShaderErrors = !!globalThis.__provaFilm;
  const scena = new THREE.Scene(), cam = new THREE.PerspectiveCamera(30, 1.78, .1, 60), palco = creaPalco({ mobile, scena }), plastici = creaPlastici({ scena, palco, mobile }), lente = creaLente({ mobile });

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
  const mondo = creaMondo({ mobile, parole: [['60 FPS', 60, .95, 7.4]], immagine: tx.desk });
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
  const rilievo = (i, nome, k = 0) => { const f = nome + k.toFixed(3); if (f === firmaR[i]) return; firmaR[i] = f; const g = cR[i].getContext('2d'); g.clearRect(0, 0, FX, FZ); RILIEVI[nome](g, k); tR[i].needsUpdate = true; };
  /* cifre in volo: rosso = cubetto presente, verde = acceso */
  const cC = tela(58, 7), tC = tex(cC, { flipY: false, premultiplyAlpha: false, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter }); let firmaN = '';
  const scorre = (b, i) => String((floor(b * 13) * 7 + i * 3) % 10), cifre = c => { if (!c) return; const h = c.testo === 'id' ? fatte(c.b) : c.n, v = [...ID].map((x, i) => i < h ? x : c.testo === 'id' ? scorre(c.b, i) : ''), f = v.join('') + h; if (f === firmaN) return; firmaN = f; const g = cC.getContext('2d'); g.clearRect(0, 0, 58, 7); v.forEach((x, i) => { g.fillStyle = i < h ? '#ff0' : '#f40'; cifra(g, x, i * 6 + floor(i / 3) * 2, 0); }); tC.needsUpdate = true; };

  /* disegno condiviso tra telefono e PC: un infinito tracciato a pixel */
  const lem = a => { const d = 1 + sin(a) * sin(a); return [cos(a) / d, 1.42 * sin(a) * cos(a) / d]; };
  function traccia(g, k, cx, cy, r, p) { const n = 260, fin = floor(n * k); g.fillStyle = '#c8f751'; for (let i = 0; i <= fin; i++) { const [x, y] = lem(PI / 2 + i / n * PI * 2); g.fillRect(Math.round((cx + x * r) / p) * p - p, Math.round((cy + y * r) / p) * p - p, p * 2, p * 2); } const [x, y] = lem(PI / 2 + k * PI * 2); return [cx + x * r, cy + y * r]; }
  let firmaD = '', firmaS = '', firmaH = '', firmaC = '';
  function schermate(t, s) {
    const b = (t - calma(0)) / BT, h = fatte(b), sh = [...ID].map((c, i) => i < h ? c : scorre(b, i)).join(''), f1 = s.host > 0 ? (b < 19.2 ? 'spento' : h === 9 ? 'fine' : sh) : firmaH; if (f1 !== firmaH) { firmaH = f1; appHost(cHost.getContext('2d'), 1024, 576, b < 19.2 ? '---------' : sh, h === 9); tx.host.needsUpdate = true; }
    if (s.F && s.conn) { const n = CIFRE.filter(c => b >= c).length, giu = n && b - CIFRE[n - 1] < .17 ? (ID[n - 1] === '•' ? '456'[n - 4] : ID[n - 1]) : '', pr = b >= PREME ? 1 : 0, f = n + giu + pr; if (f !== firmaC) { firmaC = f; telConnessione(cConn.getContext('2d'), 464, 1003, ID.slice(0, n), pr, giu, connetti); tx.conn.needsUpdate = true; } }
    if (s.disegno >= 0) { const f = s.disegno.toFixed(3); if (f !== firmaD) { firmaD = f; const g = cDis.getContext('2d'); g.clearRect(0, 0, 1024, 576); g.drawImage(cFin, 0, 0); g.clearRect(0, 60, 460, 330); g.fillStyle = 'rgba(11,14,51,.4)'; g.fillRect(142, 68, 764, 420); g.fillStyle = '#0b0e33'; g.fillRect(130, 56, 764, 420); g.fillStyle = '#1b2470'; g.fillRect(130, 56, 764, 34); ['#ff6b52', '#ffc29e', '#c8f751'].forEach((c, i) => { g.fillStyle = c; g.fillRect(146 + i * 22, 67, 12, 12); }); const [x, y] = traccia(g, s.disegno, 512, 283, 300, 8); g.drawImage(cur, x - 8, y - 5, 84, 84); tx.dis.needsUpdate = true; } }
    const fs = s.dito ? s.disegno.toFixed(3) : 'fermo'; if (fs !== firmaS) { firmaS = fs; const g = cSess.getContext('2d'); g.clearRect(0, 0, 464, 1003); g.drawImage(cSess0, 0, 0); if (s.dito) { const y1 = 1003 * VISTA.basso + 15, [x, y] = traccia(g, s.disegno, 232, y1 + 230, 165, 5); g.strokeStyle = 'rgba(243,245,255,.95)'; g.lineWidth = 6; g.beginPath(); g.arc(x, y, 34, 0, 7); g.stroke(); g.fillStyle = 'rgba(200,247,81,.45)'; g.beginPath(); g.arc(x, y, 24, 0, 7); g.fill(); } tx.sess.needsUpdate = true; }
    qM.U.uMix.value = 1 - s.host; qM.U.uOv.value = s.ov; qM.U.uOn.value = s.onM; qM.U.tO.value = s.disegno >= 0 ? tx.dis : tx.fin; qF.U.uMix.value = s.conn ? 0 : fra(t, colpo(8.05), colpo(8.7)); qF.U.uOn.value = s.onF;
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
        if (v.modo === 'batte' || v.modo === 'taglio') { const b = v.modo === 'taglio' ? 1 + .16 * exp(-x * 13) : 1 + .32 * exp(-x * 11), a = v.modo === 'taglio' ? 1 : lim(x * 14); gT.globalAlpha = a * (1 - (v.modo === 'taglio' ? 0 : entra(su))); gT.shadowColor = 'rgba(5,7,42,.6)'; gT.shadowBlur = px * .3; gT.translate(xr + lr / 2, yb - px * .35); gT.scale(b, b);
          if (v.modo === 'taglio') { gT.save(); gT.shadowBlur = 0; gT.lineWidth = max(1, px * .014); gT.strokeStyle = '#c8f751'; for (let n = 1; n < 5; n++) { gT.globalAlpha = .5 * exp(-n * .42) * exp(-x * 3.2) * lim(x * 30 - n * .6); gT.strokeText(r, -lr / 2, px * .35 - n * px * .86 * esce(lim(x * 5))); } gT.restore(); }
          const sp = px * .075 * exp(-x * 15); if (sp > .4) { gT.save(); gT.shadowBlur = 0; gT.fillStyle = '#ff4a2e'; gT.fillText(r, -lr / 2 - sp, px * .35); gT.fillStyle = '#3a4cff'; gT.fillText(r, -lr / 2 + sp, px * .35); gT.restore(); }
          gT.fillText(r, -lr / 2, px * .35); gT.restore(); return; }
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
    const S0 = s.volo !== null ? 104 * s.volo : t >= colpo(22) && t < colpo(26) ? 104 + (t - colpo(22)) * 3 : 0; mondoA(S0 || s.volo !== null ? .06 : 0, S0, 40 + t, s.volo !== null ? .3 + 1.1 * s.ritmo : 0);
    U.uT.value = t; U.uBag.value = s.bag; U.uStr.value = s.str; U.uZoom.value = s.zoom; U.uVelo.value.set(...s.velo); U.uNero.value = s.nero; U.uLampo.value = lim(s.lampo); U.uLampoC.value.set(...s.lampoC); U.uVig.value = s.vig; U.uEsp.value = s.esp; U.uBanda.value = banda * s.bande; U.uGl.value = s.gl; U.uSp.value = s.sp; U.uDuo.value = s.duo;
    if (s.volo !== null) { /* volo a tutto schermo: la stessa immagine del monitor, più grande */
      const sw = max(W, H * 16 / 9), sh = sw * 9 / 16; mondo.cam.aspect = 16 / 9; mondo.cam.setViewOffset(sw, sh, (sw - W) / 2, (sh - H) / 2, W, H); ren.setRenderTarget(rtV); ren.setClearColor(0, 1); ren.clear(); ren.render(mondo.s, mondo.cam); trasporta.U.tI.value = rtV.texture; ren.setRenderTarget(lente.scena); ren.clear(); trasporta.disegna(ren, lente.scena); lente.disegna(ren, 0); return;
    }
    if (s.M || s.F || s.L || s.sciame) { mondo.cam.aspect = 16 / 9; mondo.cam.clearViewOffset(); mondo.cam.updateProjectionMatrix(); ren.setRenderTarget(rtW); ren.setClearColor(0, 1); ren.clear(); ren.render(mondo.s, mondo.cam); qM.disegna(ren, rtM); qF.disegna(ren, rtF); }

    /* oggetti */
    cifre(s.cifre); plastici.metti(s.set, s.tubo, tC); palco.mesh.pav.visible = s.terra;
    POSA(M, s.M, 1.42); POSA(F, s.F); POSA(L, s.L); POSA(S, s.S); if (s.finale) { hst.tastiera.visible = hst.mouse.visible = false; hst.piede.visible = false; } else hst.tastiera.visible = hst.mouse.visible = hst.piede.visible = true;
    pri.prisma.rotation.y = t * .5; pri.nucleo.rotation.set(t * .9, t * 1.3, 0); pri.nucleo.scale.setScalar(.8 + .25 * s.nucleo * (.85 + .15 * sin(t * 9))); MIE.M_Nucleo.color.setRGB(.55 * s.nucleo * 1.6, .93 * s.nucleo * 1.6, .08 * s.nucleo * 1.6); FA.uK.value = s.fascio; FA.uT.value = t; fas.visible = s.fascio > .01;
    scena.environmentIntensity = s.env; scena.environmentRotation.y = s.envR; sole.position.set(...s.key).multiplyScalar(10); sole.color.setRGB(...s.keyC); sole.intensity = 2.6;
    sM.uniforms.uG.value = s.gM * lim(s.onM * 1.5); sF.uniforms.uG.value = s.gF; sL.uniforms.uG.value = 1; for (const m of [sM, sF, sL]) m.uniforms.uR.value = .3 + ((t * .16) % 1.6);
    if (s.M) { const v = vetro(s.M); lSch.position.set(...davanti(v, .9, -.35)); lSch.intensity = 5 * s.gM * lim(s.onM * 1.5); } else if (s.F) { lSch.position.set(s.F.p[0] + sin(s.F.ry) * .7, s.F.p[1], s.F.p[2] + .7); lSch.intensity = .7 * s.onF; } else lSch.intensity = 0; lSch.color.setRGB(...(s.host > .5 && s.M || s.conn && !s.M ? [.5, .6, 1] : [1, .55, .34]));
    if (s.S) { lPri.position.set(s.S.p[0], s.S.p[1] + 1.05, s.S.p[2]); lPri.intensity = s.pri * 1.4; } else lPri.intensity = 0; scena.updateMatrixWorld();

    /* cinepresa: mano, colpi, messa a fuoco */
    let sc = s.scossa || 0; for (const [q, f] of COLPI) if (t >= q && t < q + 1) sc += f * exp(-(t - q) * 8); const mn = s.mano * .006, hx = rumore(t * .7) * mn + rumore(t * 21) * sc * .035, hy = rumore(t * .6 + 40) * mn + rumore(t * 23 + 9) * sc * .035;
    cam.position.set(...s.cam); a3.set(...s.mira); const dist = cam.position.distanceTo(a3); cam.up.set(sin(s.rollio), cos(s.rollio), 0); cam.fov = s.gradi; cam.aspect = W / H; cam.lookAt(a3); cam.rotateY(hx); cam.rotateX(hy); cam.rotateZ(rumore(t * 19 + 70) * sc * .01); if (s.quadro[0] || s.quadro[1]) cam.setViewOffset(W, H, -s.quadro[0] * W, s.quadro[1] * H, W, H); else cam.clearViewOffset(); cam.updateProjectionMatrix(); cam.updateMatrixWorld();
    const fu = s.fuoco ?? dist, apre = s.apre; lente.sfoca.uFo.value = fu; lente.sfoca.uNF.value.set(cam.near, cam.far); FO.uM.value.copy(cam.matrixWorld).multiply(m4.copy(cam.projectionMatrix).invert()); FO.uB.value.set(...s.neb); FO.uA.value.set(...s.cielo).multiplyScalar(2.2);

    /* pavimento */
    const c0 = palco.C, ox = Math.round((s.cam[0] * .45 + s.mira[0] * .55 + (s.campoX || 0)) / c0), oz = Math.round((s.cam[2] * .45 + s.mira[2] * .55 + s.campo * (mobile ? .8 : 1)) / c0 - (mobile ? 6 : 12)); if (s.citta) C.uCitta.value.set(...s.citta); else C.uCitta.value.x = 0; C.uPiazza.value = s.piazza; C.uScheda.value = s.scheda; C.uOff.value.set(ox, oz); C.uT.value = t; C.uMare.value = s.mare; C.uSemi.value = s.semi; C.uEq.value = s.eq; if (s.eq) for (let i = 0; i < 8; i++) C.uB.value[i] = lim(.35 + .65 * abs(sin(t * (5.1 + i * .77) + i * 2.1)) * (.6 + .4 * exp(-((t * 2) % 1) * 3)));
    for (let i = 0; i < 4; i++) { const o = s.onde[i], w = C.uOnda.value[i]; if (o && o[2] > 0 && o[3] > 0) { w.set(o[0], o[1], o[2] * o[5], o[3] * exp(-o[2] * .8)); C.uOndaC.value[i].set(...o[4]); } else w.set(0, 0, 0, 0); const p = s.piedi[i], q = C.uPiede.value[i]; if (p) { q.set(p[0], p[1], p[2], p[3]); C.uPiedeH.value[i] = p[4]; palco.pav.uOmbra.value[i] = p[5]; } else q.set(0, 0, 0, 0); }
    for (let i = 0; i < 3; i++) { const v = s.vie[i]; if (v) { C.uVia.value[i].set(v[0], v[1], v[2], v[3]); C.uViaP.value[i].set(v[4], v[5], v[6], v[7]); C.uViaC.value[i].set(...v[8]); } else C.uViaP.value[i].set(0, 0, 0, 0); }
    if (s.ril) { rilievo(0, s.ril.a); rilievo(1, s.ril.b || 'vuoto', s.ril.w); C.uRil.value.set(...s.ril.c, s.ril.k, s.ril.h); C.uRilE.value = s.ril.e; C.uRilC.value.set(...s.ril.col); } else C.uRil.value.w = C.uRilE.value = 0; if (s.muro) C.uMuro.value.set(...s.muro); else C.uMuro.value.w = 0; if (s.terra) palco.calcola(ren);
    const Q = palco.pav, vx = s.mira[0] - s.cam[0], vz = s.mira[2] - s.cam[2], lat = abs(vx) > abs(vz); Q.uVerso.value.set(+lat, +((lat ? vx : vz) < 0)); Q.uAlb.value.set(...s.alb); Q.uKey.value.set(...s.key).normalize(); Q.uKeyC.value.set(...s.keyC).multiplyScalar(2.4); Q.uNebC.value.set(...s.neb); Q.uNeb.value = s.nebK; Q.uCielo.value.set(...s.cielo); Q.uLucido.value = s.lucido; if (s.S) Q.uPri.value.copy(lPri.position); Q.uPriC.value.set(.5, .92, .1).multiplyScalar(s.S ? s.pri * .5 : 0); if (s.luce && !(s.S && s.pri > 2)) { Q.uPri.value.set(...s.luce.p); Q.uPriC.value.set(...s.luce.c).multiplyScalar(s.luce.i); } Q.tS0.value = rtM.texture; Q.tS1.value = s.L ? rtM.texture : rtF.texture;
    if (s.M) lastra(pM, 0, 2.5, 1.406, s.gM * lim(s.onM * 1.5) * (s.finale ? .3 : 1)); else Q.uSg.value[0] = 0; if (s.L) lastra(pL, 1, 1.2, .676, 1); else if (s.F) lastra(pF, 1, .406, .878, s.gF * s.onF * (s.finale ? .3 : 1)); else Q.uSg.value[1] = 0;

    /* sciame */
    const n = s.sciame, K = palco.sciame; palco.mesh.sciame.visible = !!n; if (n) { K.tI.value = rtM.texture; K.uF.value = n.f ?? t * .42; K.uQ.value = n.q * .62; K.uRel.value = n.rel || 0; K.uBlk.value = n.blk || 0; K.uCif.value = n.cif || 0; K.uArco.value = n.arco ?? 1.2; K.uInf.value = n.inf || 0; K.uGr.value = n.gr || 1; K.uLum.value = n.lum || 1.5; K.uNasce.value = n.nasce ?? 1; if (n.inf) { K.uIA.value = n.ia; K.uIW.value = n.iw; K.uIR.value = n.ir; K.uIC.value.set(...n.c); }
      const st = (m, w, h, A, X, Y, dy = 0, hh = h) => { const e = m.matrixWorld.elements; X.value.set(e[0], e[1], e[2]).multiplyScalar(w / 2); Y.value.set(e[4], e[5], e[6]).multiplyScalar(hh / 2); A.value.set(e[12], e[13], e[14]).addScaledVector(b3.set(e[4], e[5], e[6]), dy); }; if (s.M) st(pM, 2.5, 1.406, K.uA, K.uAX, K.uAY); if (n.portatile) st(pL, 1.2, .676, K.uBo, K.uBX, K.uBY); else if (s.F) st(pF, .406, .878, K.uBo, K.uBX, K.uBY, .439 - .878 * (VISTA.alto + VISTA.basso) / 2, .878 * (VISTA.basso - VISTA.alto)); if (s.S) K.uVi.value.set(s.S.p[0], s.S.p[1] + .8 * s.S.s, s.S.p[2]); }
    const D = palco.polvere; D.uAp.value = apre * H3 / 900; D.uFo.value = fu; D.uPx.value = H3 / 2 / tan(s.gradi * PI / 360); D.uK.value = s.polvere * .5; D.uCe.value.set(s.mira[0] * .5 + s.cam[0] * .5, 1.6, s.mira[2] * .5 + s.cam[2] * .5); D.uCol.value.set(...(s.S && s.pri > 2 ? [.6, .9, .25] : [.7, .62, .75]));
    ren.setRenderTarget(lente.scena); ren.setClearColor(0, 1); ren.clear(); ren.render(scena, cam); lente.disegna(ren, apre); return vero;
  }
  const trasporta = quadro({ tI: { value: null } }, 'varying vec2 vU;uniform sampler2D tI;void main(){vec3 c=texture2D(tI,vU).rgb;gl_FragColor=vec4(c*c*(.3+.7*c)*1.35,1.);}');

  await Promise.all(["900 80px Anybody", "600 40px 'Instrument Sans'", "700 40px 'Martian Mono'"].map(f => document.fonts.load(f)));
  return {
    ren, disegna, stato, vista, parti: { lente, palco, scena, rtW, mondo, sole, plastici },
    /* q riduce solo la scena: titoli, grana e bande restano a piena risoluzione */
    misura(w, h, dpr = 1, q = 1) {
      W = max(2, Math.round(w * dpr)); H = max(2, Math.round(h * dpr)); ren.setPixelRatio(1); ren.setSize(W, H, false); lente.misura(W, H, q); H3 = lente.scena.height; rtV.setSize(lente.scena.width, H3); vista.asp = W / H; vista.P = sm(fra(1.25 - W / H, 0, .55)); banda = (1 - vista.P) * max(0, .5 - vista.asp / max(vista.asp, lerp(1.7, 2.39, fra(vista.asp, 1.25, 1.65))) / 2);
      const k = min(1, (mobile ? 1100 : 1920) / max(W, H)); cT.width = Math.round(W * k); cT.height = Math.round(H * k); tT.dispose(); firmaT = null;
    },
    lingua(x, c) { voci = scaletta(x); connetti = c; firmaT = null; firmaC = ''; },
    prepara: () => { plastici.scalda(); return Promise.all([ren.compileAsync(scena, cam), ren.compileAsync(mondo.s, mondo.cam)]); },
  };
}
