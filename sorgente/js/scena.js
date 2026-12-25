// La scena 3D: i modelli Blender, lo schermo del PC che si scompone in pixel e il nastro a ∞.
import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import { tela, scrivania, appHost, telConnessione, telSessione, pcConTelefono, telHome, freccia, VISTA } from './disegni.js';

const { PI, sin, cos, min, max, abs, exp, tan } = Math, FOV = 26, TF = tan(FOV * PI / 360);
const lim = (v, a = 0, b = 1) => min(b, max(a, v)), sm = v => { v = lim(v); return v * v * (3 - 2 * v); }, lerp = (a, b, k) => a + (b - a) * k;
const ID = '847•••722';

/* ---------- Stati: ogni tappa dello scroll è un insieme di numeri ---------- */
const BASE = { cw: 7, ch: 4, gy: 0, gx: 0, Mx: 0, My: 0, Mz: 0, Mr: 0, Mt: 0, Ms: 0, Me: 0, Mo: 1, Fx: 0, Fy: 0, Fz: 0, Fr: 0, Ft: 0, Fk: 0, Fs: 0, Fo: 1, Fb: 0, Lx: 0, Ly: 0, Lz: 0, Lr: 0, Ls: 0, Lo: 0, Sx: 0, Sy: 0, Sz: 0, Ss: 0, So: 1, nastro: 0, giro: 0, na: 3.1, nw: 1, ny: 0, flusso: 0, incl: 0, conn: 0, ds: 0 };
const STATI = {
  eroe(r) { const s = lim((1.75 - r) / .95), th = s * .78, L = lerp(2.15, 1.32, s), ax = -L * cos(th), ay = L * sin(th) * .82; return { cw: lerp(7.6, 4.75, s), ch: lerp(3.5, 4, s), gx: .05, Mx: ax, My: ay + .08, Mz: -.5, Mr: .42, Mt: .02, Ms: lerp(1, .92, s), Me: 1, Fx: -ax + .1, Fy: -ay - .1, Fz: 1, Fr: -.42, Ft: -.06, Fk: -.1, Fs: lerp(2.35, 2.1, s), nastro: 1, nw: .8, na: lerp(3.25, 2.7, s), incl: th * .9, ds: 1 }; },
  intro(r) { const s = lim((1.4 - r) / .7), L = lerp(1.7, 1.05, s); return { cw: lerp(6.4, 4.2, s), ch: 3.8, gx: .22, gy: -.25, Mx: -L, My: .3 + s * .5, Mz: -.6, Mr: .5, Ms: .85, Me: .35, Mo: .0, Fx: L, Fy: -.4 - s * .4, Fz: .7, Fr: -.5, Fs: 1.8, Fo: 0, nastro: .28, na: 2.9, nw: .7, incl: s * .5 }; },
  p1(r) { const s = lim((1.4 - r) / .7), L = lerp(2.3, 1.7, s); return { cw: lerp(4.8, 3.3, s), ch: 2.9, gx: .2, gy: .3, Mx: -L, My: .6, Mz: -2.6, Mr: .5, Ms: .8, Me: .2, Mo: 0, Fx: L, Fy: .4, Fz: -2.2, Fr: -.6, Fs: 1.6, Fo: 0, Sy: -1.15, Ss: 1.42, nastro: 1, giro: 1, na: 1.55, nw: .55 }; },
  p2(r) { const s = lim((1.4 - r) / .7); return { cw: lerp(4.2, 3, s), ch: 2.4, gx: .04, gy: -.12, My: .12, Mr: -.1, Ms: 1.16, Mo: 1, Fx: lerp(2.6, 1.7, s), Fy: -.2, Fz: -1.8, Fr: -.7, Fs: 1.5, Fo: 0, Sx: lerp(-2.3, -1.4, s), Sy: -.2, Sz: -2.2, Ss: .9, nastro: .6, giro: 1, na: 1.42, nw: .3, ny: -.95 }; },
  p3(r) { const s = lim((1.4 - r) / .7); return { cw: lerp(4, 2.8, s), ch: 2.75, gx: .03, gy: .16, Mx: lerp(-1.5, -.8, s), My: .45, Mz: -2.2, Mr: .35, Ms: 1, Fx: lerp(.5, .3, s), Fy: 0, Fz: .9, Fr: -.22, Ft: -.04, Fs: 2.75, Fo: 1, Sx: lerp(2, 1.2, s), Sy: .1, Sz: -2.6, Ss: .8, nastro: .45, giro: 1, na: 1.15, nw: .28, ny: -1.52 }; },
  p4(r) { const s = lim((1.4 - r) / .7), L = lerp(1.65, .9, s); return { cw: lerp(6.2, 3.6, s), ch: lerp(3.4, 3.6, s), gx: .06, gy: .1, Mx: -L, My: .2 + s * .72, Mz: -.3, Mr: .42, Ms: lerp(1, .9, s), Fx: L + .1, Fy: -.2 - s * .75, Fz: .9, Fr: -.36, Fs: lerp(2.3, 1.95, s), flusso: 1, conn: 1 }; },
  rete(r) { const s = lim((1.4 - r) / .7), L = lerp(1.75, 1.18, s); return { cw: lerp(6.6, 4.4, s), ch: lerp(4.3, 3.9, s), gx: .12, gy: .08, Mx: -L, My: -.62, Mz: 0, Mr: .4, Ms: lerp(.92, .74, s), Fx: L + .05, Fy: -.62, Fz: .5, Fr: -.36, Fs: lerp(1.95, 1.65, s), Lx: L - .05, Ly: -1.25, Lz: .3, Lr: -.5, Ls: 0, Lo: 1, Sy: .42, Sz: -.9, Ss: .92, So: .35, flusso: 1, conn: 1 }; },
  modelli() { return { cw: 3.1, ch: 2.7, gx: .2, conn: 1 }; },
  piede(r) { const s = lim((1.4 - r) / .7); return { cw: lerp(8.4, 5.4, s), ch: 3.6, gx: .1, gy: .12, nastro: 1, na: lerp(4, 2.8, s), nw: 1.25, conn: 1 }; },
};
const stato = (n, r) => ({ ...BASE, ...STATI[n](r) });

/* ---------- Materiali e modelli ---------- */
const mat = (color, metalness, roughness, x = {}) => new THREE.MeshStandardMaterial({ color, metalness, roughness, ...x }), luce = c => new THREE.MeshBasicMaterial({ color: c, toneMapped: false });
const MAT = { M_Metallo: mat(0x7f8bff, .82, .27), M_Base: mat(0x7f8bff, .82, .27), M_Telefono: mat(0x8f9aff, .85, .22), M_Grafite: mat(0x5a66e8, .78, .3), M_Chiaro: mat(0xaab4ff, .9, .24), M_Nero: mat(0x04051a, 0, .7), M_Scuro: mat(0x3a44c0, .72, .3), M_Tasto: mat(0xdfe3ff, .1, .42), M_TastoScuro: mat(0x1a2070, .4, .45), M_Lime: luce(0xc8f751), M_LED: luce(0xff6b52), M_Ciano: luce(0xc8f751), M_Bordo: luce(0xe8ecff), M_Nucleo: luce(0xc8f751), M_Vetro: new THREE.MeshStandardMaterial({ color: 0x8f9bff, metalness: .2, roughness: .08, transparent: true, opacity: .26, depthWrite: false, side: THREE.DoubleSide }), M_Schermo: mat(0x04051a, 0, .5) };
const RUOTA = { host: n => /^(Pannello|Cornice|LED|BordoB|Ventola|TastoBordo)/.test(n) ? 'pannello' : /^(Base|Collo|Piede)/.test(n) ? 'piede' : /^(Tastiera|Tasto|Spazio|LuceT)/.test(n) ? 'tastiera' : /^(Mouse|Rotella)/.test(n) ? 'mouse' : null };
async function carica(ld, file, gruppo, relativo) {
  const { scene } = await ld.loadAsync(`modelli/${file}.glb`); scene.updateMatrixWorld(true); const sec = {};
  scene.traverse(o => { if (!o.isMesh) return; const nome = o.name, r = gruppo(nome, o); if (!r) return; const [k, rif] = [].concat(r), geo = o.geometry.clone(); for (const a of Object.keys(geo.attributes)) if (a !== 'position' && a !== 'normal') geo.deleteAttribute(a); let mm = o.matrixWorld.clone(); const b = rif && scene.getObjectByName(rif); if (b) mm.premultiply(b.matrixWorld.clone().invert()); else if (relativo) mm.premultiply(new THREE.Matrix4().makeTranslation(...relativo)); geo.applyMatrix4(mm); (((sec[k] ??= {})[o.material.name]) ??= []).push(geo); });
  const out = {}; for (const [k, ms] of Object.entries(sec)) { const g = new THREE.Group(); for (const [m, gg] of Object.entries(ms)) g.add(new THREE.Mesh(mergeGeometries(gg), MAT[m] || MAT.M_Scuro)); out[k] = g; } return out;
}
function ambiente(ren) {
  const s = new THREE.Scene(), p = new THREE.PMREMGenerator(ren), q = (c, i, x, y, z, a, b) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(a, b), new THREE.MeshBasicMaterial({ color: new THREE.Color(c).multiplyScalar(i), side: 2 })); m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m); };
  s.add(new THREE.Mesh(new THREE.SphereGeometry(20, 16, 12), new THREE.MeshBasicMaterial({ color: 0x1c27c8, side: 1 }))); q('#ffffff', 9, 0, 9, 3, 9, 4); q('#c8f751', 7, -10, 1, 3, 2, 9); q('#ff6b52', 7, 10, 0, 1, 2, 9); q('#ffffff', 5, 3, 2, 11, 5, 1.2); q('#8f9bff', 3, 0, -9, 0, 12, 5);
  const t = p.fromScene(s, .03).texture; p.dispose(); return t;
}
const VS = 'varying vec2 vUv;void main(){vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}';
function matSchermo(a, b, celle) {
  return new THREE.ShaderMaterial({ uniforms: { tA: { value: a }, tB: { value: b }, uMix: { value: 0 }, uOn: { value: 1 }, uC: { value: new THREE.Vector2(...celle) }, uT: { value: 0 }, uVia: { value: 0 } }, vertexShader: VS, fragmentShader: `
    varying vec2 vUv;uniform sampler2D tA,tB;uniform float uMix,uOn,uT,uVia;uniform vec2 uC;float h(vec2 p){return fract(sin(dot(p,vec2(41.3,289.1)))*43758.5453);}
    void main(){vec2 c=floor(vUv*uC);float r=h(c);vec2 uv=vUv;vec3 col=mix(texture2D(tA,uv).rgb,texture2D(tB,uv).rgb,step(r*.98+.01,uMix));
      float g=step(fract(r*7.3+uT*.35),uVia*.16);col=mix(col,vec3(.05,.06,.24),g);
      float o=step(r*.6+abs(vUv.y-.5)*.8,uOn*1.02);vec3 spento=vec3(.02,.025,.11);col=mix(spento,col,o);col+=.05*smoothstep(.55,.0,abs(vUv.x+vUv.y*.55-1.05))*vec3(1.);gl_FragColor=vec4(col,1.);}` });
}
const tex = c => { const t = new THREE.CanvasTexture(c); t.colorSpace = THREE.NoColorSpace; t.generateMipmaps = false; t.minFilter = THREE.LinearFilter; return t; };

/* ---------- Pixel: stesso sciame per nastro, flusso e caduta ---------- */
const VP = `
attribute vec4 a;attribute vec4 s;uniform sampler2D tS;uniform mat4 mA,mB;uniform vec3 uVia,uPunt;uniform float uT,uF,uNastro,uGiro,uAmp,uLargo,uIncl,uFlusso,uRelay,uCade,uTaglio,uScala,uIntro,uUrto,uCom,uFette,uAlto;uniform vec4 uRB;varying vec3 vC;varying float vA;
const float TAU=6.2831853;
vec3 lem(float t){float d=1.+sin(t)*sin(t);return vec3(uAmp*cos(t)/d,uAmp*1.42*sin(t)*cos(t)/d,.95*sin(t));}
vec3 cer(float t){return vec3(uAmp*cos(t),.34*sin(t*2.+uT*.3)+.1,uAmp*sin(t));}
vec3 via(float t){return mix(lem(t),cer(t),uGiro);}
vec3 bez(vec3 p,vec3 c,vec3 q,float e){return mix(mix(p,c,e),mix(c,q,e),e);}
void main(){
  float t=a.x*TAU+uT*.17;vec3 c0=via(t),c1=via(t+.01);vec3 tg=normalize(c1-c0),z=vec3(0.,0.,1.),n=normalize(mix(cross(z,tg),vec3(0.,1.,0.),uGiro));float ph=t*1.+.6;vec3 w=normalize(n*cos(ph*(1.-uGiro))+mix(z,vec3(0.),uGiro)*sin(ph));
  vec3 pr=c0+w*(a.y-.5)*uLargo;pr+=(s.xyz-.5)*.05+normalize(s.xyz-.5)*pow(s.w,22.)*.9;
  float ci=cos(uIncl),si=sin(uIncl);pr.xy=mat2(ci,-si,si,ci)*pr.xy;pr.y+=uAlto;
  vec3 dp=pr-uPunt;dp.z*=.45;float dd=length(dp);pr+=normalize(dp+vec3(.0001))*.75*exp(-dd*dd*1.7);float ur=length(pr.xy-uPunt.xy)-uUrto*7.;pr+=normalize(pr)*.55*exp(-ur*ur*5.)*step(.001,uUrto)*(1.-uUrto);
  float ii=sm(uIntro,s.x);pr=mix(pr*1.6+vec3((s.x-.5)*3.,(s.y-.5)*3.,6.+s.z*8.),pr,ii);
  vec3 cr=texture2D(tS,vec2(fract(a.x*uFette),a.y*.86+.1)).rgb;float vr=step(s.y,uNastro)*ii;
  float com=step(s.w,uCom);float p=fract(s.z+uF*(.8+s.x*.45));float e=com>.5?1.-p:p;vec2 uv=vec2((floor(s.x*96.)+.5)/96.,(floor(s.y*54.)+.5)/54.);
  vec2 ub=mix(uRB.xy,uRB.zw,uv);vec3 A=(mA*vec4(uv-.5,.02,1.)).xyz,B=(mB*vec4(ub-.5,.03,1.)).xyz;float k=smoothstep(.1,.9,e);
  vec3 md=(A+B)*.5+vec3((s.z-.5)*.5,.35+(s.w-.5)*1.5,1.25+s.x*.6);vec3 dir=bez(A,md,B,k);
  vec3 V=uVia+(s.xyz-.5)*.16;vec3 r1=bez(A,mix(A,V,.55)+vec3(0.,.55+s.w*.3,.7),V,smoothstep(0.,.5,k)),r2=bez(V,mix(V,B,.45)+vec3(0.,.55+s.w*.3,.7),B,smoothstep(.5,1.,k));vec3 rel=k<.5?r1:r2;
  vec3 pf=mix(dir,rel,uRelay);float cade=uCade*uCade;pf+=vec3((s.x-.5)*uCade*1.6,-cade*(2.2+s.y*3.4)+uCade*s.z*.7,(s.w-.5)*uCade);
  float af=smoothstep(0.,.05,e)*smoothstep(1.,.94,e)*(1.-smoothstep(.55+s.x*.4,1.02,uCade));vec3 cf=com>.5?vec3(.784,.969,.318):texture2D(tS,uv).rgb;cf=mix(cf,vec3(1.,.42,.32),smoothstep(0.,.12,uTaglio));
  float m=smoothstep(s.x*.55,s.x*.55+.45,uFlusso);float ponte=sin(m*3.14159);
  vec3 P=mix(pr,pf,m)+(s.yzx-.5)*ponte*1.3;vC=mix(cr,cf,m);vA=mix(vr,af*step(s.y,.62),m);
  vec4 mv=viewMatrix*vec4(P,1.);gl_Position=projectionMatrix*mv;float g=mix(.034+.022*step(.82,s.z),com>.5?.05:.03+.02*step(.8,s.w),m);gl_PointSize=vA<.02?0.:clamp(g*uScala/-mv.z,1.5,34.);if(vA<.02)gl_Position=vec4(2.,2.,2.,1.);
}`.replace('void main', 'float sm(float i,float r){return smoothstep(r*.5,r*.5+.5,i);}\nvoid main');

export async function creaScena({ calmo, pronta }) {
  const cv = document.createElement('canvas'); cv.id = 'scena'; cv.setAttribute('aria-hidden', 'true');
  const ren = new THREE.WebGLRenderer({ canvas: cv, alpha: true, antialias: true, powerPreference: 'high-performance' }); ren.setClearColor(0, 0); ren.toneMapping = THREE.NeutralToneMapping; ren.toneMappingExposure = 1.15;
  const scena = new THREE.Scene(), cam = new THREE.PerspectiveCamera(FOV, 1, .5, 80); scena.environment = ambiente(ren); scena.environmentIntensity = 1.25; const sole = new THREE.DirectionalLight(0xffffff, 1.6); sole.position.set(-3, 6, 5); scena.add(sole);
  const mobile = matchMedia('(pointer:coarse)').matches || innerWidth < 800; let dpr = min(devicePixelRatio || 1, mobile ? 1.75 : 2);

  /* schermate */
  const G = (w, h, f) => { const c = tela(w, h); f(c.getContext('2d'), w, h); return c; };
  const cDesk = G(1024, 576, scrivania), cHost = G(1024, 576, (g, w, h) => appHost(g, w, h, '000000000', 0)), cSpec = G(1024, 576, pcConTelefono), cConn = G(464, 1003, (g, w, h) => telConnessione(g, w, h, '', 0)), cSess = G(464, 1003, (g, w, h) => telSessione(g, w, h, cDesk)), cHome = G(464, 1003, telHome);
  const t = { desk: tex(cDesk), host: tex(cHost), spec: tex(cSpec), conn: tex(cConn), sess: tex(cSess), home: tex(cHome) };
  const sM = matSchermo(t.host, t.desk, [64, 36]), sF = matSchermo(t.conn, t.sess, [26, 56]), sL = matSchermo(t.desk, t.desk, [64, 36]);

  /* modelli */
  const ld = new GLTFLoader(), [hst, lap, tel, pri] = await Promise.all([
    carica(ld, 'host', RUOTA.host, [0, -1.42, 0]),
    carica(ld, 'controller-pc', (n, o) => { if (/^(SchermoPC|LogoPC)/.test(n)) return; let p = o; while (p) { if (p.name === 'Coperchio') return ['coperchio', 'Coperchio']; p = p.parent; } return 'base'; }),
    carica(ld, 'telefono', (n, o) => { if (/^SchermoTel/.test(n)) return; let p = o; while (p) { if (p.name === 'Corpo') return ['corpo', 'Corpo']; p = p.parent; } return 'sostegno'; }),
    carica(ld, 'prisma', (n, o) => /^Nucleo/.test(n) ? ['nucleo', 'Prisma'] : /^(Vetro|Bordo|Tappo)/.test(n) ? ['prisma', 'Prisma'] : 'base')]);
  const M = new THREE.Group(), F = new THREE.Group(), L = new THREE.Group(), S = new THREE.Group(); scena.add(M, F, L, S);
  M.add(...Object.values(hst)); const pM = new THREE.Mesh(new THREE.PlaneGeometry(2.5, 1.406), sM); pM.position.set(0, .04, .05); M.add(pM);
  const coper = new THREE.Group(); coper.position.set(0, .062, -.45); coper.add(lap.coperchio); const pL = new THREE.Mesh(new THREE.PlaneGeometry(1.2, .676), sL); pL.position.set(0, .44, .027); coper.add(pL); L.add(lap.base, coper);
  const forma = new THREE.Shape(), a = .203, b = .439, q = .03; forma.moveTo(-a + q, -b); forma.lineTo(a - q, -b); forma.quadraticCurveTo(a, -b, a, -b + q); forma.lineTo(a, b - q); forma.quadraticCurveTo(a, b, a - q, b); forma.lineTo(-a + q, b); forma.quadraticCurveTo(-a, b, -a, b - q); forma.lineTo(-a, -b + q); forma.quadraticCurveTo(-a, -b, -a + q, -b);
  const gF = new THREE.ShapeGeometry(forma, 6), uvF = gF.attributes.uv; for (let i = 0; i < uvF.count; i++) uvF.setXY(i, gF.attributes.position.getX(i) / (2 * a) + .5, gF.attributes.position.getY(i) / (2 * b) + .5);
  const pF = new THREE.Mesh(gF, sF); pF.position.z = .0275; F.add(tel.corpo, pF, tel.sostegno); tel.sostegno.position.y = -.5; S.add(pri.base, pri.prisma, pri.nucleo); pri.prisma.position.y = pri.nucleo.position.y = .8;

  /* cursori */
  const tC = tex(G(64, 64, (g, w) => freccia(g, w))), mC = new THREE.MeshBasicMaterial({ map: tC, transparent: true, toneMapped: false, depthWrite: false }); tC.colorSpace = THREE.SRGBColorSpace;
  const cur = (w) => { const g = new THREE.PlaneGeometry(w, w); g.translate(w * .38, -w * .42, 0); return new THREE.Mesh(g, mC); }, c1 = cur(.17), c2 = cur(.05), c3 = cur(.08); pM.add(c1); pF.add(c2); pL.add(c3); c1.position.z = c2.position.z = c3.position.z = .012;
  const mAn = new THREE.MeshBasicMaterial({ color: 0xc8f751, transparent: true, toneMapped: false, depthWrite: false }), an = new THREE.Mesh(new THREE.RingGeometry(.7, 1, 4, 1, PI / 4), mAn); an.position.z = .01; pM.add(an);

  /* pixel */
  const N = mobile ? 9600 : 21000, RI = mobile ? 14 : 22, COL = N / RI | 0, n = COL * RI, pa = new Float32Array(n * 4), ps = new Float32Array(n * 4); let sd = 7; const rnd = () => (sd = (sd * 16807) % 2147483647) / 2147483647;
  const ord = Uint32Array.from({ length: n }, (_, i) => i); for (let i = n - 1; i > 0; i--) { const j = rnd() * (i + 1) | 0; [ord[i], ord[j]] = [ord[j], ord[i]]; }
  for (let i = 0; i < n; i++) { const q = ord[i]; pa[i * 4] = ((q / RI | 0) + .5) / COL; pa[i * 4 + 1] = (q % RI + .5) / RI; for (let k = 0; k < 4; k++) ps[i * 4 + k] = rnd(); }
  const gp = new THREE.BufferGeometry(); gp.setAttribute('position', new THREE.BufferAttribute(new Float32Array(n * 3), 3)); gp.setAttribute('a', new THREE.BufferAttribute(pa, 4)); gp.setAttribute('s', new THREE.BufferAttribute(ps, 4));
  const U = {}; for (const [k, v] of Object.entries({ tS: t.desk, mA: new THREE.Matrix4(), mB: new THREE.Matrix4(), uVia: new THREE.Vector3(), uPunt: new THREE.Vector3(99, 99, 0), uRB: new THREE.Vector4(0, 0, 1, 1), uT: 0, uF: 0, uNastro: 0, uGiro: 0, uAmp: 3, uLargo: 1, uIncl: 0, uFlusso: 0, uRelay: 0, uCade: 0, uTaglio: 0, uScala: 1, uIntro: calmo ? 1 : 0, uUrto: 0, uCom: .1, uFette: 3, uAlto: 0 })) U[k] = { value: v };
  const pix = new THREE.Points(gp, new THREE.ShaderMaterial({ uniforms: U, vertexShader: VP, fragmentShader: 'varying vec3 vC;varying float vA;void main(){gl_FragColor=vec4(vC,vA);}', transparent: true, depthWrite: false })); pix.frustumCulled = false; scena.add(pix);

  /* tappe dello scroll */
  let W = 1, H = 1, HH = 1, tappe = [], zone = {}, S0 = null, attuale = '';
  function layout() {
    W = innerWidth; H = innerHeight; HH = max(H, cv.clientHeight || H); ren.setPixelRatio(dpr); ren.setSize(W, HH, false); zone = {}; document.querySelectorAll('[data-zona]').forEach(z => { zone[z.dataset.zona] = z; });
    const y = e => e.getBoundingClientRect().top + scrollY, alt = e => e.offsetHeight; tappe = []; const T = (yy, s, z, salto) => tappe.push({ y: yy, s, z, salto });
    T(0, 'eroe', 'eroe'); T(H * .22, 'eroe', 'eroe'); const pal = document.querySelector('.palco'), py = y(pal), P = alt(pal) - H;
    ['intro', 'p1', 'p2', 'p3', 'p4'].forEach((s, i) => { T(py + P * (i ? i / 5 + .035 : 0), s, 'passi'); T(py + P * ((i + 1) / 5 - .045), s, 'passi'); }); tappe.at(-1).y = py + P;
    const rt = document.querySelector('.rete'), ry = y(rt); T(ry - H * .05, 'rete', 'rete'); T(ry + H * 2, 'rete', 'rete');
    const mz = y(zone.modelli); T(max(ry + H * 2.01, mz - H * 1.1), 'modelli', 'modelli', 1); const pz = y(zone.piede), fine = max(mz + alt(zone.modelli) + 30, pz - H * 1.1); T(fine - 1, 'modelli', 'modelli'); T(fine, 'piede', 'piede', 1); T(pz + H * 2, 'piede', 'piede');
    info.palco = [py, P];
  }
  const info = { palco: [0, 1], passo: 0, sub: 0 };

  /* comandi dall'esterno */
  const com = { modo: 0, cambio: 0, modoV: 0, taglio: 0, relay: 0, cade: 0, modello: 0, modV: [1, 0, 0, 0], giraY: .5, giraX: .08, vel: .25, preso: false };
  const punt = { x: 0, y: 0, u: .4, v: .4, tempo: -1e9, tx: 0, ty: 0 }, clic = { t: -1e9 }; let idTxt = '', telTxt = '', forzaDisegno = true;
  function appHostAgg(k, ora) { const fatti = Math.floor(lim(k) * 9.99); let s = ''; for (let i = 0; i < 9; i++) s += i < fatti ? ID[i] : ((ora / 60 | 0) * 7 + i * 3) % 10; if (s === idTxt) return; idTxt = s; appHost(cHost.getContext('2d'), 1024, 576, s, fatti >= 9); t.host.needsUpdate = true; }
  function telAgg(k) { const m = ID.slice(0, Math.floor(lim(k / .8) * 9.99)), p = k > .9, s = m + p; if (s === telTxt) return; telTxt = s; telConnessione(cConn.getContext('2d'), 464, 1003, m, p); t.conn.needsUpdate = true; }

  const v3 = new THREE.Vector3(), mT = new THREE.Matrix4(), mS = new THREE.Matrix4(); let tAnim = 0, tF = 0, lento = 0, nFr = 0, prec = 0, spento = false, inizio = 0;
  const pl = (m, g, w, h, out) => { mS.makeScale(w, h, 1); out.multiplyMatrices(m.matrixWorld, mS); };
  function passo(ora) {
    const sy = scrollY; let i = 0; while (i < tappe.length - 1 && tappe[i + 1].y <= sy) i++; const A = tappe[i], B = tappe[min(i + 1, tappe.length - 1)]; let k = A === B || B.y <= A.y ? 0 : lim((sy - A.y) / (B.y - A.y));
    const salto = B.salto && A.z !== B.z, ra = zone[A.z].getBoundingClientRect(), rb = zone[B.z].getBoundingClientRect(); if (salto) k = rb.top < H * 1.05 ? 1 : 0; const ks = salto ? k : sm(k);
    const R = { l: lerp(ra.left, rb.left, ks), t: lerp(ra.top, rb.top, ks), w: lerp(ra.width, rb.width, ks), h: lerp(ra.height, rb.height, ks) };
    const via = R.t > H * 1.02 || R.t + R.h < -H * .12; if (via) { if (!spento) { cv.style.visibility = 'hidden'; spento = true; } prec = ora; return; } if (spento) { cv.style.visibility = ''; spento = false; }
    const dt = min(.05, (ora - prec) / 1000 || .016); prec = ora; const Tg = stato(A.s, ra.width / ra.height), Tb = stato(B.s, rb.width / rb.height); for (const c in Tg) Tg[c] = lerp(Tg[c], Tb[c], ks); const nome = ks > .5 ? B.s : A.s;
    /* sottoprogresso dei passaggi */
    const [py, P] = info.palco, pp = lim((sy - py) / P, 0, .9999) * 5; info.passo = pp | 0; info.sub = pp % 1; if (sy >= py - H && sy < py + P + H) { appHostAgg(pp < 2 ? 0 : lim((pp - 2.12) / .5), ora); telAgg(pp < 3 ? 0 : lim((pp - 3.08) / .62)); }
    const primo = !S0; if (primo) S0 = Tg; const e = primo || calmo || attuale !== nome && salto ? 1 : 1 - exp(-dt * 8); if (salto && attuale !== nome) { S0 = { ...Tg }; if (nome === 'piede' && !calmo) { S0.nastro = 0; S0.na = .4; S0.nw = 3; } } attuale = nome; for (const c in Tg) S0[c] += (Tg[c] - S0[c]) * e; const s = S0;

    if (!calmo) { tAnim += dt; } if (!inizio) inizio = ora; U.uIntro.value = calmo ? 1 : lim((ora - inizio) / 1900) * 1.02;
    /* rete: modo, taglio, relay */
    const inRete = nome === 'rete'; com.modoV += ((com.modo === 1 ? 1 : 0) - com.modoV) * (calmo ? 1 : 1 - exp(-dt * 6)); if (inRete) { s.Fs = Tg.Fs * (1 - com.modoV); s.Ls = 1.32 * com.modoV * (Tg.Ms / .92); }
    if (com.taglio) { com.cade = calmo ? 1.05 : min(1.05, com.cade + dt * 1.15); if (com.cade < .04) tF += 0; } else com.cade = 0;
    U.uCade.value = com.taglio ? com.cade : 0; U.uTaglio.value = com.taglio ? 1 : 0; U.uRelay.value += ((com.relay ? 1 : 0) - U.uRelay.value) * (com.taglio || calmo ? 1 : 1 - exp(-dt * 5)); if (!com.taglio) tF += calmo ? 0 : dt * .19; const inv = inRete && com.modo === 2;
    U.uF.value = inv ? 900 - tF : tF;

    /* camera: porta il centro della scena al centro della zona */
    const ppu = min(R.w / s.cw, R.h / s.ch), D = HH / (ppu * 2 * TF), px = calmo ? 0 : punt.tx, pyy = calmo ? 0 : punt.ty; punt.tx += ((punt.x) - punt.tx) * .06; punt.ty += ((punt.y) - punt.ty) * .06;
    const gy = s.gy + px * .13, gx = s.gx + pyy * .07; cam.position.set(D * sin(gy) * cos(gx), D * sin(gx), D * cos(gy) * cos(gx)); cam.lookAt(0, 0, 0); cam.aspect = W / HH; cam.near = max(.1, D - 9); cam.far = D + 14; cam.setViewOffset(W, HH, W / 2 - (R.l + R.w / 2), HH / 2 - (R.t + R.h / 2), W, HH); cam.updateMatrixWorld(); U.uScala.value = HH * dpr / (2 * TF);

    /* oggetti */
    const o = (g, x, y, z, ry, rx, rz, sc, f) => { g.visible = sc > .01; const fl = calmo ? 0 : 1; g.position.set(x, y + fl * .055 * sin(tAnim * .9 + f), z); g.rotation.set(rx + fl * .018 * sin(tAnim * .7 + f * 2), ry + fl * .03 * sin(tAnim * .55 + f), rz); g.scale.setScalar(max(sc, .001)); };
    let Ms = s.Ms, Fs = s.Fs, Ls = s.Ls, Ss = s.Ss, Mr = s.Mr, Lr = s.Lr, Fr = s.Fr, sost = 0, Sy = s.Sy, Ly = s.Ly;
    const mod = nome === 'modelli'; if (mod) { if (!com.preso && !calmo) com.giraY += dt * com.vel; com.modV.forEach((v, j) => { com.modV[j] += ((com.modello === j ? 1 : 0) - v) * (calmo ? 1 : 1 - exp(-dt * 7)); }); const z = com.modV, u = com.giraY; Ms = .96 * z[0]; Ls = 1.75 * z[1]; Fs = 2.2 * z[2]; Ss = 1.35 * z[3]; Mr = u - .5; Lr = u - .5; Fr = u - .5; sost = 1; Sy = -.95; Ly = -.75; cam.position.set(D * sin(0) * cos(com.giraX), D * sin(com.giraX), D * cos(com.giraX)); cam.lookAt(0, 0, 0); cam.updateMatrixWorld(); }
    const ent = calmo ? 1 : 1 - Math.pow(1 - lim((ora - inizio) / 1500), 4), ev = sy < H ? 1 - ent : 0;
    o(M, s.Mx - ev * 3, s.My + (mod ? .3 : 0), s.Mz - ev * 4, Mr + ev * 1.6, s.Mt, 0, Ms, 0); o(F, s.Fx + ev * 2.5, s.Fy + (mod ? .05 : 0), s.Fz + ev * 3, Fr - ev * 2.2, s.Ft, s.Fk, Fs, 2); o(L, s.Lx, Ly, s.Lz, Lr, 0, 0, Ls, 4); o(S, s.Sx, Sy, s.Sz, mod ? com.giraY : tAnim * .22, 0, 0, Ss, 6);
    if (mod) { M.position.x = F.position.x = L.position.x = S.position.x = 0; M.position.z = F.position.z = L.position.z = S.position.z = 0; }
    const es = mod ? 0 : s.Me; hst.tastiera.position.set(0, es * -.02 + (1 - es) * 0, es * .12); hst.tastiera.rotation.x = es * .16; hst.mouse.position.set(es * .12, es * .12, es * .1); hst.piede.position.y = -es * .1; tel.sostegno.visible = !!sost; tel.corpo.rotation.x = pF.rotation.x = sost ? -.14 : 0; if (sost) { pF.position.set(0, .0275 * .14, .0275); } else pF.position.set(0, 0, .0275);
    coper.rotation.x = lerp(1.5, -.28, sm(mod ? com.modV[1] : com.modoV)); pri.prisma.rotation.y = tAnim * .5; pri.nucleo.rotation.set(tAnim * .9, tAnim * 1.3, 0); const vivo = nome === 'rete' && com.relay ? 1 : 0; pri.nucleo.scale.setScalar(1 + (calmo ? 0 : (.12 + vivo * .5) * abs(sin(tAnim * (3 + vivo * 6)))));

    /* schermi */
    const p4 = nome === 'p4' || s.conn > .5, spec = inRete && com.modo === 2; sM.uniforms.tA.value = spec ? t.spec : t.host; sM.uniforms.uMix.value = spec ? 0 : nome === 'eroe' ? 1 : (nome === 'p2' || nome === 'p1' || nome === 'intro') ? 0 : max(s.conn, s.ds, lim((pp - 2.95) / .12)); sM.uniforms.uOn.value = s.Mo;
    const cn = max(s.conn, s.ds); sF.uniforms.tA.value = spec ? t.home : t.conn; sF.uniforms.uMix.value = spec ? 0 : com.taglio && inRete ? 0 : nome === 'p4' ? sm(lim((pp - 4.12) / .3)) : cn; sF.uniforms.uOn.value = s.Fo; sL.uniforms.uOn.value = com.taglio && inRete ? 0 : 1; if (com.taglio && inRete && !spec) sF.uniforms.uOn.value = 0;
    if (spec) sM.uniforms.uOn.value = com.taglio ? .0 : 1; for (const m of [sM, sF, sL]) m.uniforms.uT.value = tAnim; sM.uniforms.uVia.value = !spec && s.flusso > .6 && !com.taglio ? 1 : 0; sF.uniforms.uVia.value = spec && !com.taglio ? 1 : 0;

    /* cursore: segue chi guarda, altrimenti gira da solo */
    let u = punt.u, v = punt.v; if (ora - punt.tempo > 2200 || calmo) { u = .5 + .3 * sin(tAnim * .5 + 1) * cos(tAnim * .23); v = .5 + .27 * sin(tAnim * .71); } cu.u += (u - cu.u) * (calmo ? 1 : .2); cu.v += (v - cu.v) * (calmo ? 1 : .2); const vedi = s.Mo > .5 && sM.uniforms.uMix.value > .5;
    c1.visible = vedi && !spec; c1.position.x = (cu.u - .5) * 2.5; c1.position.y = (cu.v - .5) * 1.406; c3.visible = !com.taglio; c3.position.x = (cu.u - .5) * 1.2; c3.position.y = (cu.v - .5) * .676; c2.visible = sF.uniforms.uMix.value > .5 && !spec && sF.uniforms.uOn.value > .5; c2.position.x = (cu.u - .5) * .406; c2.position.y = .439 - .878 * lerp(VISTA.basso, VISTA.alto, cu.v);
    const kc = (ora - clic.t) / 500; an.visible = kc < 1 && vedi; if (an.visible) { an.position.x = c1.position.x; an.position.y = c1.position.y; an.scale.setScalar(.05 + kc * .3); mAn.opacity = 1 - kc; }

    /* pixel */
    U.uT.value = tAnim; U.uNastro.value = s.nastro; U.uGiro.value = s.giro; U.uAmp.value = s.na; U.uLargo.value = s.nw * .92; U.uIncl.value = s.incl; U.uAlto.value = s.ny; U.uFlusso.value = s.flusso; scena.updateMatrixWorld(); spec ? pl(pM, 0, .56, 1.18, U.mA.value) : pl(pM, 0, 2.5, 1.406, U.mA.value); if (com.modoV > .5 && inRete) { pl(pL, 0, 1.2, .676, U.mB.value); U.uRB.value.set(0, 0, 1, 1); } else { pl(pF, 0, .406, .878, U.mB.value); spec ? U.uRB.value.set(0, 0, 1, 1) : U.uRB.value.set(0, 1 - VISTA.basso, 1, 1 - VISTA.alto); }
    pri.prisma.getWorldPosition(U.uVia.value); U.uCom.value = .1; U.uUrto.value = calmo ? 0 : lim((ora - clic.t) / 1100) % 1;
    v3.set(punt.cx - (R.l + R.w / 2), -(punt.cy - (R.t + R.h / 2)), 0).divideScalar(ppu); if (ora - punt.tempo < 2600 && !calmo && nome !== 'p4' && nome !== 'rete') U.uPunt.value.lerp(v3, .18); else U.uPunt.value.lerp(v3.set(U.uPunt.value.x, 9, 0), .02);
    ren.render(scena, cam);
    /* se il dispositivo fatica, meno risoluzione e meno pixel */
    if (dt > .004 && !document.hidden) { nFr++; lento += dt; if (nFr === 50) { const m = lento / nFr; nFr = lento = 0; if (m > .027 && dpr > .8) { dpr = max(.75, dpr * .82); ren.setPixelRatio(dpr); ren.setSize(W, HH, false); gp.setDrawRange(0, max(n * .45, (gp.drawRange.count === Infinity ? n : gp.drawRange.count) * .8) | 0); } } }
  }
  const cu = { u: .5, v: .5 };
  document.querySelector('#nome')?.after(cv); layout(); ren.compile(scena, cam); pronta?.();
  return {
    passo, layout, info, com, cv,
    punta(x, y) { punt.x = x / W * 2 - 1; punt.y = -(y / H * 2 - 1); punt.cx = x; punt.cy = y; punt.tempo = performance.now(); const z = zone[attuale === 'eroe' ? 'eroe' : 'passi'] || zone.eroe, r = z.getBoundingClientRect(); punt.u = lim((x - r.left) / r.width, .02, .97); punt.v = lim(1 - (y - r.top) / r.height, .04, .97); },
    clic() { clic.t = performance.now(); }, taglia(v) { com.taglio = v ? 1 : 0; com.cade = 0; if (!v) com.relay = 0; }, relay() { com.taglio = 0; com.cade = 0; com.relay = 1; U.uRelay.value = 1; },
  };
}
