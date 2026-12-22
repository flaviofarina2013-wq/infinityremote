// Scena 3D dell'apertura: due PC in 3D, uno controlla l'altro.
// Il monitor (PC controllato) e il portatile (PC che controlla) sono collegati da archi:
// i fotogrammi del video vanno dal monitor al portatile, i comandi tornano indietro.
// Sopra, la scritta "infinityremote" è un wordmark 3D: lettere con uno spessore sfalsato.
// three.js r170 è servito dalla cartella vendor del sito, senza dipendenze esterne.
import * as THREE from './vendor/three.module.min.js';

const C = {
  bg: 0x0a0a0b,
  linea: 0x2a2a31,
  finestra: 0x3a3a45,
  bordo: 0x666672,
  corpo: 0x131316,
  schermo: 0x0c0c0f,
  lime: 0xc8f751,
  testo: 0xf4f2ed,
  latoBianco: 0x3a3a45,
  latoLime: 0x6f8f24,
};

// Rettangoli che compongono il desktop finto: centro x, centro y, larghezza, altezza.
const FINESTRE = [
  [-1.6, 0.45, 2.3, 1.9],
  [1.15, 0.35, 2.7, 1.5],
  [1.55, -1.02, 2.2, 0.86],
];

const FLOOR_Y = -2.06;
const MON = { x: -3.0, y: 0.55, z: 0, ry: 0.36 };
const LAP = { x: 3.2, y: FLOOR_Y, z: 1.2, ry: -0.48 };
const WORD = { x: 0.6, y: 3.16, z: -2.3 };
// Spazio del mondo che la scena deve mostrare nella finestra riservata dall'impaginazione.
const VISTA_W = 14.0;
const VISTA_H = 6.5;
const VISTA_X = -0.3;
const VISTA_Y = 1.02;

const clamp01 = (v) => Math.min(Math.max(v, 0), 1);
const easeOutExpo = (p) => (p >= 1 ? 1 : 1 - Math.pow(2, -10 * p));
const easeOutCubic = (p) => 1 - Math.pow(1 - p, 3);
const easeOutBack = (p, c = 2.0) => 1 + (c + 1) * Math.pow(p - 1, 3) + c * Math.pow(p - 1, 2);
const impulso = (t, t0, a, k) => (t >= t0 ? a * Math.exp(-(t - t0) * k) : 0);
const pulso = (t, t0, dur) => {
  const p = (t - t0) / dur;
  return p > 0 && p < 1 ? Math.sin(Math.PI * p) : 0;
};

function texture(w, h, disegna) {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  disegna(c.getContext('2d'), w, h);
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = 4;
  return t;
}

function formaTonda(w, h, r) {
  const s = new THREE.Shape();
  const x = -w / 2;
  const y = -h / 2;
  s.moveTo(x + r, y);
  s.lineTo(x + w - r, y);
  s.quadraticCurveTo(x + w, y, x + w, y + r);
  s.lineTo(x + w, y + h - r);
  s.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
  s.lineTo(x + r, y + h);
  s.quadraticCurveTo(x, y + h, x, y + h - r);
  s.lineTo(x, y + r);
  s.quadraticCurveTo(x, y, x + r, y);
  return s;
}

export function avvia() {
  const palco = document.getElementById('palco');
  const spazio = document.querySelector('.spazio');
  const colonna = document.querySelector('.colonna-destra');
  if (!palco || !spazio || !colonna) return;
  const canvas = palco.querySelector('canvas');

  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true });
  } catch (errore) {
    document.documentElement.classList.add('senza-scena');
    return;
  }
  renderer.setClearColor(0x000000, 0);
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));

  const ridotto = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  const scena = new THREE.Scene();
  scena.fog = new THREE.Fog(C.bg, 20, 60);
  const camera = new THREE.PerspectiveCamera(26, 1, 0.1, 300);
  const mondo = new THREE.Group();
  scena.add(mondo);

  const mLime = new THREE.MeshBasicMaterial({ color: C.lime });
  const mBordo = new THREE.LineBasicMaterial({ color: C.bordo });
  const mLinea = new THREE.LineBasicMaterial({ color: C.linea });
  const mFinestra = new THREE.LineBasicMaterial({ color: C.finestra });
  const mSchermo = new THREE.MeshBasicMaterial({ color: C.schermo });

  const texAlone = texture(256, 256, (g, w, h) => {
    const r = g.createRadialGradient(w / 2, h / 2, 0, w / 2, h / 2, w / 2);
    r.addColorStop(0, 'rgba(255,255,255,1)');
    r.addColorStop(0.22, 'rgba(255,255,255,.42)');
    r.addColorStop(1, 'rgba(255,255,255,0)');
    g.fillStyle = r;
    g.fillRect(0, 0, w, h);
  });
  const texBagliore = texture(256, 256, (g, w, h) => {
    const r = g.createRadialGradient(w / 2, h / 2, 0, w / 2, h / 2, w / 2);
    r.addColorStop(0, 'rgba(200,247,81,.16)');
    r.addColorStop(0.55, 'rgba(200,247,81,.05)');
    r.addColorStop(1, 'rgba(200,247,81,0)');
    g.fillStyle = r;
    g.fillRect(0, 0, w, h);
  });
  const texCornice = texture(128, 76, (g, w, h) => {
    g.fillStyle = 'rgba(200,247,81,.14)';
    g.strokeStyle = '#c8f751';
    g.lineWidth = 5;
    g.beginPath();
    if (g.roundRect) g.roundRect(4, 4, w - 8, h - 8, 10);
    else g.rect(4, 4, w - 8, h - 8);
    g.fill();
    g.stroke();
  });

  // --- Mattoni ---
  function lastra(w, h, r, spessore) {
    const geo = new THREE.ExtrudeGeometry(formaTonda(w, h, r), { depth: spessore, bevelEnabled: false, curveSegments: 8 });
    const gruppo = new THREE.Group();
    gruppo.add(new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ color: C.corpo })));
    gruppo.add(new THREE.LineSegments(new THREE.EdgesGeometry(geo, 40), mBordo));
    return gruppo;
  }

  function scatola(w, h, d) {
    const geo = new THREE.BoxGeometry(w, h, d);
    const gruppo = new THREE.Group();
    gruppo.add(new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ color: C.corpo })));
    gruppo.add(new THREE.LineSegments(new THREE.EdgesGeometry(geo), mBordo));
    return gruppo;
  }

  function contorno(w, h, materiale) {
    return new THREE.LineSegments(new THREE.EdgesGeometry(new THREE.PlaneGeometry(w, h)), materiale);
  }

  function segmento(x1, y1, x2, y2, materiale) {
    return new THREE.Line(
      new THREE.BufferGeometry().setFromPoints([new THREE.Vector3(x1, y1, 0), new THREE.Vector3(x2, y2, 0)]),
      materiale
    );
  }

  function cursore() {
    const s = new THREE.Shape();
    s.moveTo(0, 0);
    s.lineTo(0, -0.3);
    s.lineTo(0.075, -0.225);
    s.lineTo(0.13, -0.345);
    s.lineTo(0.175, -0.325);
    s.lineTo(0.12, -0.205);
    s.lineTo(0.215, -0.205);
    s.closePath();
    return new THREE.Mesh(new THREE.ShapeGeometry(s), mLime);
  }

  // Il desktop disegnato sullo schermo: finestre, barra e puntatore.
  function desktop() {
    const g = new THREE.Group();
    let seme = 7;
    const aCaso = () => {
      seme = (seme * 16807) % 2147483647;
      return seme / 2147483647;
    };
    for (const [cx, cy, w, h] of FINESTRE) {
      const f = contorno(w, h, mFinestra);
      f.position.set(cx, cy, 0);
      g.add(f);
      // Barra del titolo: tre pallini (il primo lime) e la riga di separazione.
      const t = segmento(-w / 2 + 0.56, h / 2 - 0.17, w / 2 - 0.04, h / 2 - 0.17, mLinea);
      t.position.set(cx, cy, 0);
      g.add(t);
      for (let d = 0; d < 3; d++) {
        const pallino = new THREE.Mesh(new THREE.PlaneGeometry(0.07, 0.07), d === 0 ? mLime : mFinestra);
        pallino.position.set(cx - w / 2 + 0.16 + d * 0.13, cy + h / 2 - 0.17, 0.001);
        g.add(pallino);
      }
      // Righe di testo dentro la finestra, di lunghezza variabile.
      for (let y = h / 2 - 0.45; y > -h / 2 + 0.22; y -= 0.2) {
        const len = (w - 0.46) * (0.35 + aCaso() * 0.55);
        const riga = segmento(-w / 2 + 0.22, y, -w / 2 + 0.22 + len, y, mLinea);
        riga.position.set(cx, cy, 0);
        g.add(riga);
      }
    }
    // Barra delle applicazioni: pulsante di avvio, riga e iconcine a destra.
    g.add(segmento(-3.05, -1.64, 3.05, -1.64, mLinea));
    const avvio = new THREE.Mesh(new THREE.PlaneGeometry(0.1, 0.1), mLime);
    avvio.position.set(-2.93, -1.57, 0.001);
    g.add(avvio);
    for (let d = 0; d < 3; d++) {
      const icona = new THREE.Mesh(new THREE.PlaneGeometry(0.065, 0.065), mFinestra);
      icona.position.set(2.76 + d * 0.12, -1.57, 0.001);
      g.add(icona);
    }
    const p = cursore();
    p.scale.setScalar(1.3);
    g.add(p);
    return { gruppo: g, puntatore: p };
  }

  // --- Monitor: il PC controllato ---
  const monitor = new THREE.Group();
  monitor.add(lastra(5.8, 3.45, 0.12, 0.16));
  const schermoM = new THREE.Mesh(new THREE.PlaneGeometry(5.5, 3.15), mSchermo);
  schermoM.position.z = 0.165;
  const luceM = new THREE.Mesh(
    new THREE.PlaneGeometry(8.8, 6.0),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, depthWrite: false })
  );
  luceM.position.z = 0.166;
  const corniceM = contorno(5.5, 3.15, mLinea);
  corniceM.position.z = 0.17;
  const scrivania = desktop();
  scrivania.gruppo.scale.setScalar(0.9);
  scrivania.gruppo.position.z = 0.172;
  const scansione = new THREE.Mesh(
    new THREE.PlaneGeometry(5.5, 0.05),
    new THREE.MeshBasicMaterial({ color: C.lime, transparent: true, opacity: 0, depthWrite: false })
  );
  scansione.position.z = 0.175;
  const collo = scatola(0.4, 0.8, 0.12);
  collo.position.set(0, -2.13, 0.02);
  const piede = scatola(2.5, 0.08, 1.0);
  piede.position.set(0, -2.57, 0.1);
  // Firma sul bordo inferiore, LED di accensione e lampo quando lo schermo parte.
  const texFirma = texture(512, 64, (g, w, h) => {
    g.fillStyle = '#9c9ca5';
    g.font = '700 30px "Cascadia Mono", Consolas, monospace';
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText('I N F I N I T Y R E M O T E', w / 2, h / 2 + 2);
  });
  const firma = new THREE.Mesh(
    new THREE.PlaneGeometry(1.45, 0.18),
    new THREE.MeshBasicMaterial({ map: texFirma, transparent: true, opacity: 0.7, depthWrite: false })
  );
  firma.position.set(0, -1.66, 0.163);
  const led = new THREE.Mesh(new THREE.PlaneGeometry(0.045, 0.045), new THREE.MeshBasicMaterial({ color: C.lime }));
  led.position.set(2.6, -1.66, 0.163);
  const accendiM = new THREE.Mesh(
    new THREE.PlaneGeometry(8.4, 5.8),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending })
  );
  accendiM.position.z = 0.178;
  monitor.add(schermoM, luceM, corniceM, scrivania.gruppo, scansione, collo, piede, firma, led, accendiM);
  monitor.position.set(MON.x, MON.y, MON.z);
  monitor.rotation.y = MON.ry;
  mondo.add(monitor);

  // --- Portatile: il PC che controlla ---
  const texTastiera = texture(512, 330, (g, w, h) => {
    g.fillStyle = '#131316';
    g.fillRect(0, 0, w, h);
    g.strokeStyle = '#2a2a31';
    g.lineWidth = 2;
    g.fillStyle = '#1b1b20';
    const x0 = 26;
    const y0 = 20;
    const kw = 29;
    const kh = 27;
    const gx = 4.4;
    const gy = 5;
    for (let r = 0; r < 5; r++) {
      for (let c = 0; c < 14; c++) {
        if (r === 4 && c >= 3 && c <= 9) continue;
        const x = x0 + c * (kw + gx);
        const y = y0 + r * (kh + gy);
        g.beginPath();
        if (g.roundRect) g.roundRect(x, y, kw, kh, 5);
        else g.rect(x, y, kw, kh);
        g.fill();
        g.stroke();
      }
    }
    g.beginPath();
    const sx = x0 + 3 * (kw + gx);
    const sy = y0 + 4 * (kh + gy);
    const sw = 7 * kw + 6 * gx;
    if (g.roundRect) g.roundRect(sx, sy, sw, kh, 5);
    else g.rect(sx, sy, sw, kh);
    g.fill();
    g.stroke();
    g.strokeStyle = '#3a3a45';
    g.lineWidth = 3;
    g.beginPath();
    if (g.roundRect) g.roundRect((w - 150) / 2, h - 86, 150, 68, 8);
    else g.rect((w - 150) / 2, h - 86, 150, 68);
    g.stroke();
  });

  const portatile = new THREE.Group();
  const base = lastra(4.6, 3.0, 0.16, 0.1);
  base.rotation.x = -Math.PI / 2;
  base.position.set(0, 0, 0.55);
  const piano = new THREE.Mesh(new THREE.PlaneGeometry(4.4, 2.85), new THREE.MeshBasicMaterial({ map: texTastiera }));
  piano.rotation.x = -Math.PI / 2;
  piano.position.set(0, 0.103, 0.55);
  // Luce della tastiera e pozza di luce sul piano d'appoggio.
  const luceTastiera = new THREE.Mesh(
    new THREE.PlaneGeometry(4.5, 2.9),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0.55, depthWrite: false, blending: THREE.AdditiveBlending })
  );
  luceTastiera.rotation.x = -Math.PI / 2;
  luceTastiera.position.set(0, 0.107, 0.55);
  portatile.add(base, piano, luceTastiera);
  const baglioreL = new THREE.Mesh(
    new THREE.PlaneGeometry(6.8, 4.8),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0.9, depthWrite: false })
  );
  baglioreL.rotation.x = -Math.PI / 2;
  baglioreL.position.set(LAP.x + 0.2, FLOOR_Y + 0.015, LAP.z + 1.1);
  scena.add(baglioreL);

  const cerniera = new THREE.Group();
  cerniera.position.set(0, 0.1, -0.95);
  cerniera.rotation.x = -0.3;
  const lastraLid = lastra(4.3, 2.75, 0.16, 0.08);
  lastraLid.position.set(0, 1.375, 0);
  const schermoL = new THREE.Mesh(new THREE.PlaneGeometry(3.95, 2.35), mSchermo);
  schermoL.position.set(0, 1.42, 0.086);
  const aloneL = new THREE.Mesh(
    new THREE.PlaneGeometry(6.2, 4.2),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, depthWrite: false })
  );
  aloneL.position.set(0, 1.42, 0.084);
  const corniceL = contorno(3.95, 2.35, mLinea);
  corniceL.position.set(0, 1.42, 0.09);
  const mini = desktop();
  mini.gruppo.scale.setScalar(0.64);
  mini.gruppo.position.set(0, 1.42, 0.092);
  mini.puntatore.scale.setScalar(1.83);
  const accendiL = new THREE.Mesh(
    new THREE.PlaneGeometry(6.0, 3.9),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending })
  );
  accendiL.position.set(0, 1.42, 0.095);
  cerniera.add(lastraLid, schermoL, aloneL, corniceL, mini.gruppo, accendiL);
  portatile.add(cerniera);
  portatile.position.set(LAP.x, LAP.y, LAP.z);
  portatile.rotation.y = LAP.ry;
  mondo.add(portatile);

  // --- Scritta "infinityremote" in 3D: ogni lettera ha un fronte e uno spessore sfalsato ---
  const TESTO = 'infinityremote';
  const TAGLIO = 8; // "infinity" chiara, "remote" lime
  const CELL = 300;
  const FONT = '800 212px "Arial Black", "Segoe UI", Arial, sans-serif';
  const misuratore = document.createElement('canvas').getContext('2d');
  misuratore.font = FONT;
  const passi = [...TESTO].map((ch) => misuratore.measureText(ch).width * 0.95);
  const somma = passi.reduce((a, b) => a + b, 0);
  const scala = 9.3 / somma;
  const PAD = 14;

  const parola = new THREE.Group();
  parola.position.set(WORD.x, WORD.y, WORD.z);
  const lettere = [];
  let xCursore = -9.3 / 2;
  for (let i = 0; i < TESTO.length; i++) {
    const ch = TESTO[i];
    const adv = passi[i];
    const cw = Math.ceil(adv) + PAD * 2;
    const crea = (colore) => {
      const c = document.createElement('canvas');
      c.width = cw;
      c.height = CELL;
      const g = c.getContext('2d');
      g.font = FONT;
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillStyle = colore;
      g.fillText(ch, cw / 2, CELL / 2 + 8);
      const t = new THREE.CanvasTexture(c);
      t.colorSpace = THREE.SRGBColorSpace;
      t.anisotropy = 4;
      return t;
    };
    const eLime = i >= TAGLIO;
    const gruppo = new THREE.Group();
    const geo = new THREE.PlaneGeometry(cw * scala, CELL * scala);
    const mFronte = new THREE.MeshBasicMaterial({ map: crea(eLime ? '#c8f751' : '#f4f2ed'), transparent: true, alphaTest: 0.08, depthWrite: true, fog: false });
    const mLato = new THREE.MeshBasicMaterial({ map: crea(eLime ? '#7a9c29' : '#34343d'), alphaTest: 0.5, fog: false });
    const dir = xCursore + adv * scala / 2 >= 0 ? 1 : -1;
    for (let k = 5; k >= 1; k--) {
      const lato = new THREE.Mesh(geo, mLato);
      lato.position.set(dir * 0.034 * k, -0.026 * k, -0.03 * k);
      gruppo.add(lato);
    }
    const fronte = new THREE.Mesh(geo, mFronte);
    fronte.renderOrder = 2;
    gruppo.add(fronte);
    const bx = xCursore + adv * scala / 2;
    gruppo.position.set(bx, 0, 0);
    gruppo.userData = { bx, rot: Math.sin(i * 12.9898 + 1.3) * 0.7 };
    lettere.push(gruppo);
    parola.add(gruppo);
    xCursore += adv * scala;
  }
  const lineaParola = new THREE.Mesh(new THREE.PlaneGeometry(1, 0.045), new THREE.MeshBasicMaterial({ color: C.lime, fog: false }));
  lineaParola.position.set(0, -0.96, 0);
  parola.add(lineaParola);
  const aloneParola = new THREE.Mesh(
    new THREE.PlaneGeometry(17, 5.4),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending, fog: false })
  );
  aloneParola.position.set(0, 0.1, -0.6);
  parola.add(aloneParola);
  mondo.add(parola);

  // --- Archi tra i due PC: il video va dal monitor al portatile, i comandi tornano indietro ---
  mondo.updateMatrixWorld(true);
  const nelMondo = (ogg, x, y, z) => ogg.localToWorld(new THREE.Vector3(x, y, z));
  const PUNTI_ARCO = 64;
  const archi = [];
  const fili = [];
  for (let i = 0; i < 4; i++) {
    const a = nelMondo(monitor, 2.6, -0.75 + i * 0.6, 0.2);
    const b = cerniera.localToWorld(new THREE.Vector3(-1.75, 0.55 + i * 0.42, 0.1));
    const c1 = a.clone().add(new THREE.Vector3(1.7, 0.9 + i * 0.22, 2.0));
    const c2 = b.clone().add(new THREE.Vector3(-1.4, 1.5 - i * 0.18, 1.7));
    const curva = new THREE.CubicBezierCurve3(a, c1, c2, b);
    archi.push(curva);
    const filo = new THREE.Line(
      new THREE.BufferGeometry().setFromPoints(curva.getPoints(PUNTI_ARCO)),
      new THREE.LineBasicMaterial({ color: C.finestra, transparent: true, opacity: 0.75 })
    );
    filo.geometry.setDrawRange(0, 0);
    fili.push(filo);
    mondo.add(filo);
  }
  const archiComando = [];
  const filiComando = [];
  for (let i = 0; i < 2; i++) {
    const a = cerniera.localToWorld(new THREE.Vector3(1.55, 0.55 + i * 0.45, 0.1));
    const b = nelMondo(monitor, 2.3, -1.2 + i * 0.3, 0.2);
    const c1 = a.clone().add(new THREE.Vector3(-0.4, -0.9 - i * 0.2, 1.6));
    const c2 = b.clone().add(new THREE.Vector3(1.2, -1.0 + i * 0.2, 1.6));
    const curva = new THREE.CubicBezierCurve3(a, c1, c2, b);
    archiComando.push(curva);
    const filo = new THREE.Line(
      new THREE.BufferGeometry().setFromPoints(curva.getPoints(PUNTI_ARCO)),
      new THREE.LineBasicMaterial({ color: C.lime, transparent: true, opacity: 0.3 })
    );
    filo.geometry.setDrawRange(0, 0);
    filiComando.push(filo);
    mondo.add(filo);
  }

  // --- Fotogrammi che scorrono dal monitor al portatile ---
  const PER_ARCO = 7;
  const N = archi.length * PER_ARCO;
  const cornici = new THREE.InstancedMesh(
    new THREE.PlaneGeometry(0.6, 0.355),
    new THREE.MeshBasicMaterial({ map: texCornice, transparent: true, depthWrite: false, side: THREE.DoubleSide }),
    N
  );
  cornici.frustumCulled = false;
  const posizioni = new Float32Array(N * 3);
  const geoBagliori = new THREE.BufferGeometry();
  geoBagliori.setAttribute('position', new THREE.BufferAttribute(posizioni, 3));
  const bagliori = new THREE.Points(
    geoBagliori,
    new THREE.PointsMaterial({
      map: texAlone, color: C.lime, size: 1.7, transparent: true, opacity: 0.3, depthWrite: false, blending: THREE.AdditiveBlending,
    })
  );
  bagliori.frustumCulled = false;
  mondo.add(cornici, bagliori);

  // --- Comandi: puntini lime che tornano dal portatile al monitor ---
  const PER_COMANDO = 10;
  const NC = archiComando.length * PER_COMANDO;
  const posComandi = new Float32Array(NC * 3);
  const geoComandi = new THREE.BufferGeometry();
  geoComandi.setAttribute('position', new THREE.BufferAttribute(posComandi, 3));
  const comandi = new THREE.Points(
    geoComandi,
    new THREE.PointsMaterial({
      map: texAlone, color: C.lime, size: 0.62, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending,
    })
  );
  comandi.frustumCulled = false;
  mondo.add(comandi);

  // --- Pavimento, pozza di luce e pulviscolo ---
  const pavimento = new THREE.GridHelper(120, 120, C.linea, C.linea);
  pavimento.position.y = FLOOR_Y;
  pavimento.material.transparent = true;
  pavimento.material.opacity = 0.85;
  scena.add(pavimento);

  const pozza = new THREE.Mesh(
    new THREE.PlaneGeometry(12, 7.5),
    new THREE.MeshBasicMaterial({ map: texBagliore, transparent: true, opacity: 0.9, depthWrite: false })
  );
  pozza.rotation.x = -Math.PI / 2;
  pozza.position.set(-1.2, FLOOR_Y + 0.01, 0.8);
  scena.add(pozza);

  const ND = 220;
  const polverePos = new Float32Array(ND * 3);
  for (let i = 0; i < ND; i++) {
    polverePos[i * 3] = (Math.random() - 0.5) * 24;
    polverePos[i * 3 + 1] = (Math.random() - 0.3) * 9;
    polverePos[i * 3 + 2] = (Math.random() - 0.5) * 14 - 3;
  }
  const geoPolvere = new THREE.BufferGeometry();
  geoPolvere.setAttribute('position', new THREE.BufferAttribute(polverePos, 3));
  const polvere = new THREE.Points(
    geoPolvere,
    new THREE.PointsMaterial({ map: texAlone, color: 0x9c9ca5, size: 0.1, transparent: true, opacity: 0.5, depthWrite: false })
  );
  scena.add(polvere);

  // --- Effetti dell'entrata: onde d'urto, lampo e scintille ---
  const ONDE = [
    { x: 0.6, z: 0.4, t0: 0.02, dur: 1.15, max: 13, op: 0.8 },
    { x: MON.x, z: 0.5, t0: 0.9, dur: 0.9, max: 7.5, op: 0.65 },
    { x: LAP.x, z: LAP.z, t0: 1.14, dur: 0.8, max: 5, op: 0.65 },
  ];
  const onde = ONDE.map((o) => {
    const m = new THREE.Mesh(
      new THREE.RingGeometry(0.94, 0.975, 96),
      new THREE.MeshBasicMaterial({ color: C.lime, transparent: true, opacity: 0, side: THREE.DoubleSide, depthWrite: false })
    );
    m.rotation.x = -Math.PI / 2;
    m.position.set(o.x, FLOOR_Y + 0.02, o.z);
    m.visible = false;
    scena.add(m);
    return m;
  });

  const lampo = new THREE.Sprite(
    new THREE.SpriteMaterial({ map: texAlone, color: C.lime, transparent: true, opacity: 0, depthWrite: false, depthTest: false, blending: THREE.AdditiveBlending })
  );
  lampo.position.set(0.4, 2.0, 2.0);
  lampo.renderOrder = 5;
  lampo.visible = false;
  mondo.add(lampo);

  const NS = 110;
  const baseScoppio = new Float32Array(NS * 3);
  const velScoppio = new Float32Array(NS * 3);
  for (let i = 0; i < NS; i++) {
    baseScoppio[i * 3] = 0.4;
    baseScoppio[i * 3 + 1] = 1.9;
    baseScoppio[i * 3 + 2] = 1.2;
    const a = Math.random() * Math.PI * 2;
    const v = 2.5 + Math.random() * 9;
    velScoppio[i * 3] = Math.cos(a) * v * 1.25;
    velScoppio[i * 3 + 1] = Math.sin(a) * v * 0.75 + 1.2;
    velScoppio[i * 3 + 2] = (Math.random() - 0.5) * 4;
  }
  const geoScoppio = new THREE.BufferGeometry();
  geoScoppio.setAttribute('position', new THREE.BufferAttribute(new Float32Array(baseScoppio), 3));
  const scoppio = new THREE.Points(
    geoScoppio,
    new THREE.PointsMaterial({ map: texAlone, color: C.lime, size: 0.28, transparent: true, opacity: 0, depthWrite: false, blending: THREE.AdditiveBlending })
  );
  scoppio.frustumCulled = false;
  scoppio.visible = false;
  mondo.add(scoppio);

  // --- Misure ---
  let W = 0;
  let H = 0;
  let dist = 14;

  function ridimensiona() {
    W = palco.clientWidth;
    H = palco.clientHeight;
    if (!W || !H) return;
    renderer.setSize(W, H, false);

    let cx;
    let cy;
    let rw;
    let rh;
    const b = palco.getBoundingClientRect();
    if (window.getComputedStyle(spazio).display !== 'none') {
      // Schermo largo: la scena sta nello spazio libero sopra il log, fino al bordo della finestra.
      const s = spazio.getBoundingClientRect();
      const c = colonna.getBoundingClientRect();
      const margine = 14;
      rw = b.right - c.left - margine;
      rh = s.height + 44;
      cx = c.left - b.left + margine + rw / 2;
      cy = s.top - b.top + s.height / 2;
    } else {
      rw = W * 0.96;
      rh = H * 0.94;
      cx = W / 2;
      cy = H / 2;
    }

    const k = Math.min(rw / VISTA_W, rh / VISTA_H);
    const semi = THREE.MathUtils.degToRad(camera.fov / 2);
    dist = H / k / (2 * Math.tan(semi));
    camera.aspect = W / H;
    camera.position.set(VISTA_X, 2.35, dist);
    camera.lookAt(VISTA_X, VISTA_Y, 0);
    camera.setViewOffset(W, H, W / 2 - cx, H / 2 - cy, W, H);
    camera.updateProjectionMatrix();
    scena.fog.near = dist + 2;
    scena.fog.far = dist + 30;
    if (ridotto) disegna(14);
  }

  // --- Animazione ---
  const finto = new THREE.Object3D();
  const p = new THREE.Vector3();
  const qInv = new THREE.Quaternion();

  function aggiornaCornici(t, vis) {
    qInv.copy(mondo.quaternion).invert();
    let n = 0;
    for (let c = 0; c < archi.length; c++) {
      for (let k = 0; k < PER_ARCO; k++, n++) {
        const u = (t * 0.075 + k / PER_ARCO + c * 0.137) % 1;
        archi[c].getPoint(u, p);
        // Il fotogramma nasce grande sul monitor, si rimpicciolisce e sparisce sul portatile.
        const s = Math.max(0.0001, Math.pow(Math.sin(Math.PI * u), 0.45) * (1.2 - 0.78 * u) * vis);
        finto.position.copy(p);
        finto.quaternion.copy(camera.quaternion).premultiply(qInv);
        finto.rotateZ((c - 1.5) * 0.05 + (u - 0.5) * 0.45);
        finto.scale.setScalar(s);
        finto.updateMatrix();
        cornici.setMatrixAt(n, finto.matrix);
        posizioni[n * 3] = p.x;
        posizioni[n * 3 + 1] = p.y;
        posizioni[n * 3 + 2] = p.z;
      }
    }
    cornici.instanceMatrix.needsUpdate = true;
    geoBagliori.attributes.position.needsUpdate = true;
  }

  const topo = { x: 0, y: 0 };
  let px = 0;
  let py = 0;

  function disegna(t) {
    // --- Regia: la camera arriva da destra, dall'alto, inclinata, e si assesta ---
    const eC = easeOutExpo(clamp01(t / 1.5));
    const fuori = 1 - eC;
    camera.position.set(
      VISTA_X + 2.6 * fuori + Math.sin(t * 0.11) * 0.4 * eC,
      2.35 + 2.5 * fuori + Math.sin(t * 0.083 + 1) * 0.14 * eC,
      dist * (1 + 0.45 * fuori)
    );
    camera.lookAt(VISTA_X + 0.5 * fuori, VISTA_Y + 0.35 * fuori, 0);
    camera.rotateZ(0.1 * fuori);

    // La scritta esplode dal centro: le lettere partono vicine, volano al loro posto e rimbalzano.
    for (let i = 0; i < lettere.length; i++) {
      const L = lettere[i];
      const pb = clamp01((t - 0.06 - i * 0.042) / 0.5);
      L.visible = pb > 0;
      if (!L.visible) continue;
      const u = easeOutExpo(pb);
      const b = L.userData;
      const k = 0.1 + 0.9 * u;
      const s = Math.max(0.001, easeOutBack(pb, 1.9));
      const ondeggio = Math.sin(t * 1.3 + i * 0.5) * 0.026 * clamp01((t - 1.3) / 0.6);
      L.position.set(b.bx * k, b.bx * 0.18 * (1 - u) + ondeggio, 0);
      L.scale.setScalar(s);
      L.rotation.z = b.rot * (1 - u);
      L.rotation.x = b.rot * 0.5 * (1 - u);
    }
    const pL0 = clamp01((t - 0.5) / 0.55);
    lineaParola.visible = pL0 > 0;
    lineaParola.scale.x = Math.max(0.001, easeOutBack(pL0, 1.4) * 9.3);
    parola.position.y = WORD.y + Math.sin(t * 0.55) * 0.05;
    aloneParola.material.opacity = 0.2 * clamp01((t - 0.6) / 0.6) + 0.6 * pulso(t, 0.36, 0.7) + 0.04 * Math.sin(t * 0.9) * eC;

    // Il monitor arriva da sinistra, il portatile da destra.
    const pM = clamp01((t - 0.48) / 0.62);
    monitor.visible = pM > 0;
    if (monitor.visible) {
      const e = easeOutExpo(pM);
      monitor.position.set(MON.x - 16 * (1 - e), MON.y + 5 * (1 - e), MON.z - 5 * (1 - e));
      monitor.rotation.set(0, MON.ry + 1.15 * (1 - e), -0.35 * (1 - e) * (1 - pM));
      monitor.scale.setScalar(0.4 + 0.6 * easeOutBack(pM, 1.6));
    }
    const pP = clamp01((t - 0.66) / 0.64);
    portatile.visible = pP > 0;
    if (portatile.visible) {
      const e = easeOutExpo(pP);
      portatile.position.set(LAP.x + 16 * (1 - e), LAP.y - 0.5 * (1 - e), LAP.z + 6 * (1 - e));
      portatile.rotation.set(0, LAP.ry - 1.1 * (1 - e), -0.5 * (1 - e) * (1 - pP));
      portatile.scale.setScalar(0.4 + 0.6 * easeOutBack(pP, 1.6));
    }

    // Il coperchio del portatile si apre dopo l'atterraggio, con un rimbalzo.
    const pCoperchio = clamp01((t - 0.92) / 0.52);
    cerniera.rotation.x = 1.35 + (-0.3 - 1.35) * easeOutBack(pCoperchio, 1.3);

    // Schermi che si accendono con un lampo quando i due PC atterrano.
    accendiM.material.opacity = pulso(t, 0.88, 0.45);
    accendiL.material.opacity = pulso(t, 1.05, 0.45);

    // Onde d'urto sul pavimento, lampo e scintille all'avvio.
    for (let i = 0; i < onde.length; i++) {
      const o = ONDE[i];
      const pO = clamp01((t - o.t0) / o.dur);
      const m = onde[i];
      m.visible = pO > 0 && pO < 1;
      if (!m.visible) continue;
      m.scale.setScalar(1 + o.max * easeOutCubic(pO));
      m.material.opacity = o.op * Math.pow(1 - pO, 3);
    }
    const pF = clamp01(t / 0.6);
    lampo.visible = pF < 1;
    if (lampo.visible) {
      lampo.material.opacity = 0.85 * Math.pow(1 - pF, 2);
      lampo.scale.setScalar(5 + 11 * pF);
    }
    const pS = clamp01(t / 1.7);
    scoppio.visible = pS < 1;
    if (scoppio.visible) {
      const pos = geoScoppio.attributes.position.array;
      const dt = 1 - Math.exp(-2.6 * t);
      for (let i = 0; i < NS; i++) {
        pos[i * 3] = baseScoppio[i * 3] + velScoppio[i * 3] * dt;
        pos[i * 3 + 1] = baseScoppio[i * 3 + 1] + velScoppio[i * 3 + 1] * dt;
        pos[i * 3 + 2] = baseScoppio[i * 3 + 2] + velScoppio[i * 3 + 2] * dt;
      }
      geoScoppio.attributes.position.needsUpdate = true;
      scoppio.material.opacity = 0.9 * Math.pow(1 - pS, 1.5);
    }

    // Gli archi si disegnano dopo che i due PC sono entrati e il portatile è aperto.
    for (let i = 0; i < fili.length; i++) {
      const pa = clamp01((t - 1.2 - i * 0.05) / 0.55);
      fili[i].geometry.setDrawRange(0, Math.floor((PUNTI_ARCO + 1) * easeOutCubic(pa)));
    }
    for (let i = 0; i < filiComando.length; i++) {
      const pa = clamp01((t - 1.45 - i * 0.08) / 0.55);
      filiComando[i].geometry.setDrawRange(0, Math.floor((PUNTI_ARCO + 1) * easeOutCubic(pa)));
    }

    // --- Scena viva ---
    const pCornici = clamp01((t - 1.45) / 0.5);
    cornici.visible = bagliori.visible = pCornici > 0;
    if (pCornici > 0) aggiornaCornici(t, pCornici);

    const pCom = clamp01((t - 1.6) / 0.5);
    comandi.visible = pCom > 0;
    if (pCom > 0) {
      let n = 0;
      for (let c = 0; c < archiComando.length; c++) {
        for (let k = 0; k < PER_COMANDO; k++, n++) {
          const u = (t * 0.13 + k / PER_COMANDO + c * 0.31) % 1;
          archiComando[c].getPoint(u, p);
          posComandi[n * 3] = p.x;
          posComandi[n * 3 + 1] = p.y;
          posComandi[n * 3 + 2] = p.z;
        }
      }
      geoComandi.attributes.position.needsUpdate = true;
      comandi.material.opacity = 0.85 * pCom;
    }

    // Il puntatore si muove insieme sui due schermi: il portatile pilota il monitor.
    const cx = 0.35 + 2.25 * Math.sin(t * 0.31);
    const cy = 0.05 + 1.05 * Math.sin(t * 0.47 + 1.2);
    scrivania.puntatore.position.set(cx, cy, 0.004);
    mini.puntatore.position.set(cx, cy, 0.004);

    // Riga di scansione sul monitor e LED di accensione che pulsa.
    led.scale.setScalar(1 + 0.3 * Math.sin(t * 2.4));
    const sf = (t % 4) / 2.2;
    if (sf < 1 && t > 1.5) {
      scansione.position.y = 1.58 - 3.15 * sf;
      scansione.material.opacity = Math.sin(Math.PI * sf) * 0.55;
    } else {
      scansione.material.opacity = 0;
    }

    polvere.rotation.y = t * 0.008;

    // Parallasse col mouse e con lo scorrimento; scossa breve quando entrano i pezzi.
    const amp = impulso(t, 0.44, 0.1, 8) + impulso(t, 0.98, 0.075, 8);
    mondo.position.set(Math.sin(t * 61) * amp, Math.sin(t * 53 + 1.3) * amp * 0.6, 0);
    px += (topo.x - px) * 0.05;
    py += (topo.y - py) * 0.05;
    const sc = Math.min(window.scrollY / window.innerHeight, 1);
    mondo.rotation.y = -0.55 * (1 - eC) + px * 0.2 + Math.sin(t * 0.23) * 0.07 + sc * 0.22 * eC;
    mondo.rotation.x = 0.16 * (1 - eC) + py * 0.07 + Math.sin(t * 0.17) * 0.025 - sc * 0.06 * eC;

    renderer.render(scena, camera);
  }

  let raf = 0;
  let inizio = 0;
  let inVista = true;

  function ciclo(ora) {
    raf = requestAnimationFrame(ciclo);
    if (!inizio) inizio = ora;
    disegna((ora - inizio) / 1000);
  }

  function accendi() {
    if (ridotto || raf || !inVista || document.hidden) return;
    raf = requestAnimationFrame(ciclo);
  }

  function spegni() {
    cancelAnimationFrame(raf);
    raf = 0;
  }

  if (!ridotto) {
    window.addEventListener('pointermove', (e) => {
      topo.x = (e.clientX / window.innerWidth) * 2 - 1;
      topo.y = (e.clientY / window.innerHeight) * 2 - 1;
    }, { passive: true });
    document.addEventListener('visibilitychange', () => (document.hidden ? spegni() : accendi()));
    if ('IntersectionObserver' in window) {
      new IntersectionObserver((voci) => {
        inVista = voci[0].isIntersecting;
        if (inVista) accendi();
        else spegni();
      }, { threshold: 0 }).observe(palco);
    }
  }

  window.addEventListener('resize', ridimensiona);
  if ('ResizeObserver' in window) new ResizeObserver(ridimensiona).observe(palco);
  ridimensiona();
  accendi();
}
