// "Porta aperta": il minigioco. Il cursore vola nel mondo di cubetti, passa dalle porte
// aperte nei muri e raccoglie pixel. In pagina gioca da solo dentro il monitor.
import * as THREE from 'three';
const { sin, cos, min, max, abs, exp, random, PI } = Math, ZP = -10, lim = (v, a, b) => min(b, max(a, v)), lerp = (a, b, k) => a + (b - a) * k, sm = v => { v = lim(v, 0, 1); return v * v * (3 - 2 * v); };
const LIME = [.784, .969, .318], CREMA = [1, .965, .9], CORALLO = [1, .42, .32], ROSA = [1, .353, .478], BLU = [.17, .25, 1], INK = [.043, .055, .2], TINTE = [CREMA, CORALLO, ROSA, [1, .69, .54]];
const TESTA = 'float curva(float d){return d*d*.0021;}float h1(vec2 p){return fract(sin(dot(p,vec2(41.31,289.17)))*43758.5453);}varying vec3 vC;';
const VM = `${TESTA}attribute vec2 g;uniform float uZ,uB,uT,uSe;uniform vec4 uF;
void main(){vec2 d2=abs(g-uF.xy)-uF.zw*.5;float e=max(d2.x,d2.y),h=h1(g+uSe),k=h1(g.yx*1.7+uSe);float a=smoothstep(104.-h*14.,78.-h*14.,-uZ),sc=smoothstep(-.5,.08,e)*a;float bordo=step(e,1.02);
  vec3 p=position*sc*max(0.,1.-uB*.75);float s=sin(uB*(k-.5)*9.),c=cos(uB*(k-.5)*9.);p.xz=mat2(c,-s,s,c)*p.xz;vec2 fuori=g-uF.xy;vec3 w=p+vec3(g+fuori*uB*(.5+k)*1.3,uZ+uB*(h*9.-2.));w.y+=(1.-a)*-9.+uB*(h-.3)*5.;w.y-=curva(-uZ);w*=1.;
  vec3 m=h<.34?vec3(.831,.208,.122):h<.7?vec3(1.,.42,.32):vec3(.72,.13,.3);float l=.84+.16*sin(uT*7.-e*3.);m=mix(m,vec3(.784,.969,.318)*l,bordo);
  float f=abs(normal.z)>.5?1.:normal.y>.5?1.12:.66;vC=mix(m*f,vec3(1.,.69,.54),smoothstep(60.,104.,-uZ)*.6);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
const VQ = `${TESTA}attribute vec3 o,co;attribute vec4 q;void main(){vec3 p=position*q.x;float s=sin(q.y),c=cos(q.y);p.xz=mat2(c,-s,s,c)*p.xz;s=sin(q.z);c=cos(q.z);p.xy=mat2(c,-s,s,c)*p.xy;vec3 w=p+o;w.y-=curva(max(0.,-o.z));vC=co*(abs(normal.z)>.5?1.:normal.y>.5?1.1:.8);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
const FC = 'varying vec3 vC;void main(){gl_FragColor=vec4(vC,1.);}', NQ = 460;

export function creaGioco({ mondo, calmo }) {
  const gr = new THREE.Group(); gr.visible = false; mondo.s.add(gr); const uT = { value: 0 }, cubo = new THREE.BoxGeometry(1, 1, 1);
  const inst = () => { const g = new THREE.InstancedBufferGeometry(); g.setAttribute('position', cubo.attributes.position); g.setAttribute('normal', cubo.attributes.normal); g.setIndex(cubo.index); return g; };
  /* muri */
  const NX = 17, NY = 9, gm = inst(), cel = new Float32Array(NX * NY * 2); for (let y = 0, i = 0; y < NY; y++) for (let x = 0; x < NX; x++) { cel[i++] = x - (NX - 1) / 2; cel[i++] = y - .4; } gm.setAttribute('g', new THREE.InstancedBufferAttribute(cel, 2)); gm.instanceCount = NX * NY;
  const pool = Array.from({ length: 6 }, () => { const m = new THREE.Mesh(gm, new THREE.ShaderMaterial({ uniforms: { uZ: { value: -200 }, uB: { value: 0 }, uT, uSe: { value: 0 }, uF: { value: new THREE.Vector4() } }, vertexShader: VM, fragmentShader: FC, side: THREE.DoubleSide })); m.frustumCulled = false; m.visible = false; gr.add(m); return m; });
  /* cubetti liberi: cursore, pixel da raccogliere, schegge */
  const gq = inst(), ao = new THREE.InstancedBufferAttribute(new Float32Array(NQ * 3), 3), ac = new THREE.InstancedBufferAttribute(new Float32Array(NQ * 3), 3), aq = new THREE.InstancedBufferAttribute(new Float32Array(NQ * 4), 4); for (const [n, a] of [['o', ao], ['co', ac], ['q', aq]]) { a.setUsage(THREE.DynamicDrawUsage); gq.setAttribute(n, a); } const mq = new THREE.Mesh(gq, new THREE.ShaderMaterial({ vertexShader: VQ, fragmentShader: FC })); mq.frustumCulled = false; gr.add(mq);
  let nq = 0; const metti = (x, y, z, s, c, a = 0, b = 0) => { if (nq >= NQ) return; ao.setXYZ(nq, x, y, z); ac.setXYZ(nq, ...c); aq.setXYZW(nq++, s, a, b, 0); };
  /* il cursore, a cubetti */
  const PO = [[3, 2], [3, 19], [7.4, 15.4], [10.4, 22], [13.6, 20.6], [10.7, 14.2], [16.4, 14.2]], dentro = (x, y) => { let r = false; for (let i = 0, j = 6; i < 7; j = i++) { const [a, b] = PO[i], [c, d] = PO[j]; if (b > y !== d > y && x < (c - a) * (y - b) / (d - b) + a) r = !r; } return r; }, FR = []; const PA = 1.75, U = .118; for (let y = 2.4; y < 23; y += PA) for (let x = 3.5; x < 18; x += PA) if (dentro(x, y)) FR.push([(x - 8.6) / PA * U, (12 - y) / PA * U]);

  const cam = new THREE.PerspectiveCamera(58, 1, .1, 420); let s = null, attivo = false, fx = 5, ev = {}, tasti = {}, ultimo = null;
  const nuovo = demo => ({ demo, t: 0, dist: 0, v: 17, x: 0, y: 3, tx: 0, ty: 3, vx: 0, vite: 3, punti: 0, porte: 0, combo: 1, inv: 1.2, scossa: 0, fine: 0, muri: [], pix: [], deb: [], lz: demo ? -30 : -52, lx: 0, ly: 3, nm: 0, mos: 1, lampo: 0 });
  function muro() {
    const n = s.nm++, passo = 31 + s.v * .24, z = s.lz - passo, w = max(2.3, 3.9 - n * .05), h = max(2.2, 3.5 - n * .045), sp = min(2.2 + n * .22, 6), hx = lim(s.lx + (random() * 2 - 1) * sp, -fx + .5, fx - .5), hy = lim(s.ly + (random() * 2 - 1) * sp * .8, 1.9, 5.1);
    const m = pool.find(p => !p.visible); if (!m) return false; m.visible = true; m.material.uniforms.uSe.value = random() * 50; m.material.uniforms.uB.value = 0; s.muri.push({ m, z, hx, hy, w, h, amp: n > 11 ? min(1.7, .5 + (n - 11) * .09) : 0, f: random() * 6, b: 0, ok: false });
    const premio = n > 0 && n % 7 === 6; for (let i = 0; i < 6; i++) { const k = .22 + i * .13, e = sm(k); s.pix.push({ x: lerp(s.lx, hx, e), y: lerp(s.ly, hy, e), z: lerp(s.lz, z, k), c: i % 2 ? CREMA : BLU, r: random() * 6 }); } if (premio) s.pix.push({ x: lim(hx + (random() < .5 ? -2.2 : 2.2), -fx, fx), y: lim(hy + .8, 1.8, 5.4), z: z + passo * .42, c: LIME, r: 0, vita: true });
    s.lz = z; s.lx = hx; s.ly = hy; return true;
  }
  const schegge = (x, y, z, n, f, cc) => { for (let i = 0; i < n; i++) s.deb.push({ x, y, z, vx: (random() - .5) * f, vy: (random() - .35) * f, vz: (random() - .2) * f, t: 0, d: .45 + random() * .6, c: cc[i % cc.length], s: .1 + random() * .16 }); if (s.deb.length > 230) s.deb.splice(0, s.deb.length - 230); };
  const di = (n, ...a) => { if (!s.demo) ev[n]?.(...a); };

  function agg(dt) {
    s.t += dt; s.mos = max(0, s.mos - dt / .9); s.inv = max(0, s.inv - dt); s.scossa *= exp(-dt * 6); s.lampo *= exp(-dt * 7); if (s.fine) { s.fine += dt; s.v *= exp(-dt * 2.2); } else s.v += (min(46, 17 + s.porte * .62) - s.v) * (1 - exp(-dt * 1.5)); if (s.demo) s.v = 19; const dz = s.v * dt; s.dist += dz; s.lz += dz;
    while (s.lz > -112) if (!muro()) break;
    /* guida */
    if (s.demo) { const m = s.muri.find(q => q.z < ZP + 1); if (m) { s.tx = m.cx ?? m.hx; s.ty = m.hy; } } else { const k = 11 * dt; s.tx += ((tasti.d ? 1 : 0) - (tasti.s ? 1 : 0)) * k; s.ty += ((tasti.su ? 1 : 0) - (tasti.giu ? 1 : 0)) * k; }
    s.tx = lim(s.tx, -fx, fx); s.ty = lim(s.ty, 1.1, 6); const ox = s.x, e = 1 - exp(-dt * (s.demo ? 3.2 : 15)); if (!s.fine) { s.x += (s.tx - s.x) * e; s.y += (s.ty - s.y) * e; } s.vx += ((s.x - ox) / max(dt, .001) - s.vx) * .2;
    /* muri */
    for (const q of s.muri) { const pz = q.z; q.z += dz; q.cx = q.hx + (q.amp ? q.amp * sin(s.t * 1.5 + q.f) : 0); q.cx = lim(q.cx, -fx + .3, fx - .3); if (pz < ZP && q.z >= ZP && !q.ok && !s.fine) { q.ok = true; const c = abs(s.x - q.cx) < q.w / 2 + .16 && abs(s.y - q.hy) < q.h / 2 + .16; if (!c && !s.demo && s.inv > 0) { /* appena colpito: si passa senza punti */ } else if (c || s.demo) { s.porte++; s.punti += 10 * s.combo; s.combo = min(8, s.combo + 1); di('porta', s); } else { s.vite--; s.combo = 1; s.inv = 1.5; s.scossa = calmo ? 0 : 1; s.lampo = calmo ? .2 : .6; q.b = .02; schegge(s.x, s.y, ZP, 46, 15, [LIME, CORALLO, CREMA, ROSA]); di('urto', s); if (s.vite <= 0) { s.fine = .001; di('fine', s); } } } if (q.b) q.b += dt * 2.3; }
    s.muri = s.muri.filter(q => { const via = q.z > 6 || q.b > 1.4; if (via) q.m.visible = false; return !via; });
    /* pixel */
    for (const p of s.pix) { p.z += dz; p.r += dt * 3; if (!p.preso && !s.fine && abs(p.z - ZP) < .6 + dz && abs(p.x - s.x) < (p.vita ? 1.15 : .95) && abs(p.y - s.y) < (p.vita ? 1.15 : 1)) { p.preso = true; if (p.vita) { if (s.vite < 3) s.vite++; else s.punti += 50; schegge(p.x, p.y, p.z, 22, 9, [LIME, CREMA]); di('vita', s); } else { s.punti += s.combo; schegge(p.x, p.y, p.z, 5, 6, [p.c]); di('preso', s); } } }
    s.pix = s.pix.filter(p => !p.preso && p.z < ZP + 2.5);
    if (!s.fine && random() < dt * 40) s.deb.push({ x: s.x + (random() - .5) * .5, y: s.y - .3 + random() * .6, z: ZP + .3, vx: 0, vy: 0, vz: s.v * .35, t: 0, d: .4, c: random() < .6 ? LIME : CREMA, s: .1 }); for (const d of s.deb) { d.t += dt; d.x += d.vx * dt; d.y += d.vy * dt; d.z += d.vz * dt + dz * .25; d.vy -= dt * 9 * (d.vx ? 1 : 0); } s.deb = s.deb.filter(d => d.t < d.d);
    disegna();
  }
  function disegna() {
    uT.value = s.t; for (const q of s.muri) { const u = q.m.material.uniforms; u.uZ.value = q.z; u.uB.value = q.b; u.uF.value.set(q.cx, q.hy, q.w, q.h); } nq = 0;
    if (!s.fine && !(s.inv > 0 && s.vite < 3 && !s.demo && (s.t * 12 | 0) % 2)) { const ry = lim(s.vx * .05, -.7, .7) + sin(s.t * 2) * .12, rz = lim(-s.vx * .035, -.5, .5), a = cos(rz), b = sin(rz), c = cos(ry), d = sin(ry); for (let l = 0; l < 2; l++) for (const [x, y] of FR) { const px = x * a - y * b, py = x * b + y * a, z = l ? -.13 : 0; metti(s.x + px * c + z * d, s.y + py, ZP - px * d + z * c, l ? U * 1.75 : U * 1.03, l ? INK : LIME, -ry, rz); } }
    for (const p of s.pix) { if (p.z < -100) continue; const k = sm((p.z + 100) / 30); if (p.vita) { for (let i = 0; i < 7; i++) { const w = i ? .3 : .42, a = p.r * .7; const [dx, dy, dz] = [[0, 0, 0], [1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]][i]; metti(p.x + (dx * cos(a) - dz * sin(a)) * .36, p.y + dy * .36, p.z + (dx * sin(a) + dz * cos(a)) * .36, w * k, i ? LIME : CREMA, a, 0); } } else metti(p.x, p.y + sin(p.r) * .1, p.z, (.44) * k, p.c, p.r, p.r * .4); }
    for (const d of s.deb) metti(d.x, d.y, d.z, d.s * (1 - d.t / d.d), d.c, d.t * 9, d.t * 7); gq.instanceCount = nq; ao.needsUpdate = ac.needsUpdate = aq.needsUpdate = true;
  }
  function inquadra(asp) {
    fx = asp < .8 ? 2.9 : asp < 1.2 ? 4 : 5.2; cam.aspect = asp; cam.fov = asp < .8 ? 66 : 54; const j = s.scossa, r = () => (random() - .5) * j; cam.position.set(s.x * .55 + r() * .9, 3.3 + (s.y - 3.3) * .42 + r() * .9, 0); cam.rotation.set(-.03 + (s.y - 3.3) * .012, -s.x * .012, lim(-s.vx * .006, -.09, .09) + r() * .06, 'YXZ'); cam.updateProjectionMatrix(); cam.updateMatrixWorld();
    const U2 = mondo.U; U2.uT.value = s.t; U2.uV.value = s.dist; U2.uS.value = -1000; U2.uPac.value = 0; U2.uAria.value = .4; U2.uEq.value = 0; mondo.extra.visible = false; const g = max(0, s.dist - 260) / 900; mondo.ora(s.demo ? 0 : .5 - .5 * cos(min(g, 8) * PI * 2), 0);
  }
  const pulisci = () => { pool.forEach(m => { m.visible = false; }); };
  return {
    gr, cam, get attivo() { return attivo; }, get s() { return s; },
    avvia(eventi, asp) { ev = eventi; pulisci(); s = nuovo(false); inquadra(asp); s.tx = s.x = 0; attivo = true; ultimo = null; tasti = {}; },
    ferma() { attivo = false; pulisci(); s = null; },
    /* dt a passi piccoli, così gli urti non saltano se il telefono rallenta */
    passo(ora, asp) { const dt = min(.1, (ora - (ultimo ?? ora - 16)) / 1000); ultimo = ora; const n = Math.ceil(dt / .02) || 1; for (let i = 0; i < n; i++) agg(dt / n); inquadra(asp); return s; },
    prova(dt) { if (!s || !s.demo) { pulisci(); s = nuovo(true); s.mos = 0; fx = 5.2; for (let i = 0; i < 40; i++) agg(.05); } const n = Math.ceil(dt / .03) || 1; for (let i = 0; i < n; i++) agg(dt / n); inquadra(16 / 9); },
    vai(x, y) { if (s) { s.tx = x * fx * 1.12; s.ty = 1.1 + lim(y, 0, 1) * 4.9; } }, sposta(dx, dy, h) { if (s) { const k = 2 * 10 * Math.tan(cam.fov * PI / 360) / h * 1.3; s.tx = lim(s.tx + dx * k, -fx, fx); s.ty = lim(s.ty - dy * k, 1.1, 6); } }, tasto(k, v) { tasti[k] = v; },
  };
}
