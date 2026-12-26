// Il mondo dentro lo schermo: un paesaggio di cubetti con un fiume di dati, pacchetti in volo
// e parole alte come colline. È la stessa scena che si vede nel monitor 3D e che si attraversa.
import * as THREE from 'three';
import { tela } from './disegni.js';
const V = c => { const k = new THREE.Color(); k.setStyle(c, THREE.LinearSRGBColorSpace); return new THREE.Vector3(k.r, k.g, k.b); };
const COMUNE = `uniform float uT,uV,uS,uAria,uPac,uNotte,uAlba,uEq;uniform float uB[8];float h1(vec2 p){return fract(sin(dot(p,vec2(41.31,289.17)))*43758.5453);}
const vec3 LIME=vec3(.784,.969,.318),BLU=vec3(.133,.188,1.),VIOLA=vec3(.541,.169,.878),ROSA=vec3(1.,.353,.478),PESCA=vec3(1.,.69,.54),CREMA=vec3(1.,.965,.9);
vec3 banda(float t){return t<.17?LIME:t<.4?BLU:t<.63?VIOLA:t<.86?ROSA:PESCA;}
float curva(float d){return d*d*.0021;}
vec3 orizzonte(){return mix(mix(PESCA*1.04,vec3(.34,.12,.6),uNotte),vec3(1.,.8,.78),uAlba);}`;
/* Colonne: griglia che scorre sotto la camera. Ogni faccia parte dall'altezza del vicino, così si
   possono scurire gli angoli; quattro passi verso il sole danno le ombre lunghe. */
const VT = `${COMUNE}
#ifndef PASSI
#define PASSI 5
#endif
attribute vec2 g;varying vec3 vC;uniform vec2 uN;const float C=1.25;
float quota(float x,float r){if(abs(x)<1.6)return -.9;float a=abs(x);float v=smoothstep(2.2,13.,a);float n=sin(x*.21+r*.083)*.5+sin(x*.11-r*.127+1.7)*.6+sin(r*.31+x*.43)*.18;float p=max(0.,n+.55);float q=v*(1.1+p*6.4)+(.25+.35*h1(vec2(x,r)))*step(2.4,a);
  if(uEq>.01){int b=int(mod(floor(a*.5)+floor(r*.25)*3.,8.));float l=uB[b];q=mix(q,.2+l*(3.2+min(a,9.)*.42),uEq*step(1.6,a)*smoothstep(15.,9.,a));}return floor(q*2.)/2.;}
void main(){float av=uV/C,rf=floor(av),r=g.y+rf,z=-(g.y-5.)*C+fract(av)*C,x=(g.x-(uN.x-1.)*.5);float d=max(0.,-z);bool fiume=abs(x)<1.6;float q=quota(x,r),su=step(.5,normal.y),fr=step(.5,normal.z);
  float vic=su>.5?q:quota(x+(fr>.5?0.:sign(normal.x)),r-(fr>.5?1.:0.));float sorge=smoothstep(uN.y*C,uN.y*C*.74,d);float cima=q*sorge,fondo=min(cima,vic*sorge)-.35;
  vec3 p=position;p.x=p.x*C+x*C;p.z=p.z*C+z;float al=position.y;p.y=mix(fondo,cima,al);p.y-=curva(d)+1.;
  float ombra=0.;for(int i=1;i<PASSI;i++){float k=float(i);ombra=max(ombra,clamp((quota(x,r+k)-q-k*.42)*.9,0.,1.));}
  float giorno=1.-uNotte;float rn=h1(vec2(x*1.7,r*.9)),t=d/(uN.y*C)+(rn-.5)*.1;vec3 c=banda(t);
  float ao=mix(1.,mix(.42,1.,al),1.-su);vec3 lu=su>.5?mix(vec3(.5,.46,.82),vec3(1.12,1.06,.96)+.1*(rn-.5),1.-ombra*.85):fr>.5?vec3(.62,.58,.74)+.1*rn:vec3(.86,.78,.8);
  vec3 cg=c*lu*ao;cg+=su*(1.-ombra)*vec3(.16,.07,.02)*smoothstep(.05,.8,t);
  vec3 cn=mix(c,vec3(.25,.22,.9),.45)*vec3(.2,.19,.42)*(su>.5?1.25:.85)*ao;float luce=step(.935,h1(vec2(x*5.3,r*2.1)))*su*step(2.,abs(x));cn=mix(cn,h1(vec2(r,x))<.5?LIME:h1(vec2(x,r))<.5?PESCA:vec3(.45,.55,1.),luce*(.72+.28*sin(uT*2.+rn*40.)));cn+=su*vec3(.03,.05,.12);
  vec3 ca=c*(su>.5?mix(vec3(.62,.6,.9),vec3(1.1,1.04,1.04),1.-ombra):vec3(.72,.68,.84))*ao;c=mix(mix(cg,cn,uNotte),ca,uAlba);
  if(uEq>.01&&abs(x)>1.6&&abs(x)<15.){float l=(p.y+curva(d)+1.)/6.6;vec3 e=mix(LIME,mix(vec3(1.,.76,.3),ROSA,smoothstep(.45,.85,l)),smoothstep(.18,.55,l));c=mix(c,e*(su>.5?1.12:mix(.5,.86,al)),uEq*.95*smoothstep(15.,11.,abs(x)));}
  if(fiume){float f=h1(vec2(x*3.1,r-floor(uT*9.+x*3.)));float g2=h1(vec2(x*7.7,r+floor(uT*6.)));vec3 fl=mix(BLU*mix(.55,.35,uNotte),CREMA,step(.62,f));fl=mix(fl,ROSA,step(.86,f));fl=mix(fl,LIME,step(.87,g2));fl+=PESCA*.35*step(.8,h1(vec2(x*2.3,r+floor(uT*5.))))*giorno;c=su>.5?mix(fl,orizzonte(),smoothstep(.45,1.,t)):BLU*.4;}
  vC=mix(c,orizzonte(),smoothstep(.62,1.,t)*.85);gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);}`;
/* Pezzi liberi: nuvole (0), pacchetti (1), lettere (2) */
const VP = `${COMUNE}
attribute vec3 o,dm,cf,cl;attribute vec4 k;varying vec3 vC;mat2 ro(float a){float c=cos(a),s=sin(a);return mat2(c,-s,s,c);}
void main(){vec3 p=position,n=normal;vec3 c=abs(n.z)>.5?cf:cl;float d;vec3 w;
  if(k.x<.5){float L=170.;float z=-mod(o.z-uV*.55,L);d=-z;w=p*dm+vec3(o.x,o.y-curva(d)*.5,z);if(n.y<-.5)c*=vec3(1.,.74,.7);c=mix(mix(c,vec3(.3,.16,.55),uNotte*.86),vec3(1.,.93,.95),uAlba*.7);c=mix(c,orizzonte(),smoothstep(60.,150.,d)*.6);}
  else if(k.x<1.5){float L=120.;float z=-mod(o.z+uT*k.y-uV,L)+6.;d=-z;float f=smoothstep(110.,80.,d)*smoothstep(.5,9.,d)*max(uPac,step(6.8,abs(o.x)));w=p*dm*vec3(1.,1.,1.+uAria*1.6)*f+vec3(o.x+sin(uT*.6+k.z*9.)*.35,o.y-curva(d),z);c*=1.+uNotte*.25;}
  else{d=o.z-uS;float a=smoothstep(15.+k.z*3.,1.5,d),su=smoothstep(60.-k.z*9.,40.-k.z*9.,d);if(d<-3.||d>70.){gl_Position=vec4(2.,2.,2.,1.);return;}
    p.xz=ro(a*(k.z-.5)*5.)*p.xz;p.xy=ro(a*(k.w-.5)*4.)*p.xy;w=p*dm+vec3(o.x*(1.+a*.7)+sign(o.x)*a*(2.+k.w*5.),o.y+(k.z-.35)*a*7.-(1.-su)*(16.+k.w*8.)-curva(d),-d+a*k.w*3.);w.y+=.12*sin(uT*1.7+o.x*.5)+uEq*uB[int(mod(floor(abs(o.x)*.7),8.))]*.9;c=mix(c,orizzonte(),smoothstep(38.,60.,d)*.45);}
  vC=c*(n.y>.5?1.04:abs(n.x)>.5?.84:1.);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
/* Frecce: lo stormo di cursori che vola verso il PC */
const VF = `${COMUNE}
attribute vec3 o,cf;attribute vec4 k;uniform float uSt;varying vec3 vC;void main(){float L=130.;float z=-mod(o.z-uS-uT*(9.+k.x*14.),L)+4.;float d=-z;float f=uSt*smoothstep(120.,86.,d)*smoothstep(3.,22.,d)*.9;float a=sin(uT*1.4+k.y*20.)*.35,b=sin(uT*.9+k.z*20.)*.5;vec3 p=position*(.75+k.w*.6)*f;p.xy=mat2(cos(a),-sin(a),sin(a),cos(a))*p.xy;p.xz=mat2(cos(b),-sin(b),sin(b),cos(b))*p.xz;
  vec3 w=p+vec3(o.x+sin(uT*.7+k.y*12.)*1.1,o.y+sin(uT*1.1+k.z*12.)*.7-curva(d),z);vC=mix(cf*(abs(normal.z)>.5?1.08:.5),orizzonte(),smoothstep(60.,120.,d)*.6);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
/* Fotogrammi: pellicole di luce con l'immagine del desktop */
const VG = `${COMUNE}
attribute vec3 o;attribute vec4 k;varying vec2 vU;varying float vD;varying vec2 vK;void main(){float d=o.z-uS;vD=d;vU=uv;vK=k.xy;if(d<1.||d>78.){gl_Position=vec4(2.,2.,2.,1.);return;}float s=smoothstep(76.,56.,d)*(1.-.0*d);float a=-sign(o.x)*.62+sin(uT*.8+k.x*9.)*.08;vec3 p=position*vec3(k.z*1.7778,k.z,1.)*s;p.xz=mat2(cos(a),-sin(a),sin(a),cos(a))*p.xz;vec3 w=p+vec3(o.x,o.y+sin(uT*.9+k.y*12.)*.3-curva(d)-(1.-s)*9.,-d);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
const FG = `${COMUNE}
varying vec2 vU,vK;varying float vD;uniform sampler2D tI;void main(){vec2 u=vU;bool bordo=u.x<.07||u.x>.93||u.y<.06||u.y>.94;vec3 c;if(bordo){float f=fract(u.y*9.);bool foro=(u.x<.052||u.x>.948)&&u.x>.018&&u.x<.982&&f>.3&&f<.72;if(foro)discard;c=vec3(.06,.07,.3);}else{vec2 q=(u-vec2(.07,.06))/vec2(.86,.88);q=(floor(q*vec2(80.,45.))+.5)/vec2(80.,45.);c=texture2D(tI,q).rgb*1.05;float sc=fract(q.y-uT*.5-vK.x);c+=.16*smoothstep(.96,1.,sc);}gl_FragColor=vec4(mix(c,orizzonte(),smoothstep(40.,76.,vD)*.55),1.);}`;
const FC = 'varying vec3 vC;void main(){gl_FragColor=vec4(vC,1.);}';
/* Cielo: tramonto, notte con stelle, luna e aurora, poi alba */
const FCIELO = `${COMUNE}
varying vec2 vP;uniform vec2 uSole,uLuna;float bn(vec2 g){return fract(dot(g,vec2(.5,.25))+.13);}
void main(){vec2 g=floor(vP/1.7),c=g*1.7;float b=bn(g);float y=clamp((c.y+4.)/78.,0.,1.)*6.;float i=floor(y),f=y-i;if(f>.62&&b>.45)i+=1.;float h=clamp(i/6.,0.,1.);
  vec3 tr=mix(vec3(1.,.87,.76),vec3(1.,.46,.34),h);tr=mix(tr,vec3(.62,.2,.72),smoothstep(5.,6.4,y)*.55);vec3 no=mix(vec3(.5,.16,.62),vec3(.11,.07,.4),smoothstep(0.,.5,h));no=mix(no,vec3(.025,.03,.17),smoothstep(.45,1.,h));vec3 al=mix(vec3(1.,.84,.64),vec3(1.,.66,.72),smoothstep(0.,.45,h));al=mix(al,vec3(.42,.52,1.),smoothstep(.4,1.,h));
  vec3 col=mix(mix(tr,no,uNotte),al,uAlba);float buio=uNotte*(1.-uAlba);
  float st=h1(g+7.);if(st>.982)col+=buio*smoothstep(2.,26.,c.y)*(.45+.55*sin(uT*(1.+st*40.)+st*900.))*vec3(.9,.95,1.);
  float on=sin(c.x*.045+uT*.18)*7.+sin(c.x*.021-uT*.11+2.)*11.;float au=c.y-34.-on;float fa=smoothstep(-3.,2.,au)*smoothstep(30.,4.,au)*(.55+.45*sin(c.x*.19+uT*.6+sin(c.x*.05)*3.));fa=floor(fa*5.+b)/5.;col+=buio*fa*mix(vec3(.42,.85,.2),vec3(.5,.2,.95),smoothstep(0.,24.,au))*.75;
  vec2 q=c-uSole;float r=length(q),a=atan(q.y,q.x),gi=smoothstep(.98,.7,buio);float ra=step(.5,fract(a*3.8197+uT*.02));col+=ra*vec3(.1,.075,.05)*smoothstep(120.,16.,r)*gi;col=mix(col,vec3(1.,.93,.82),step(r,24.)*.35*gi*(1.-buio));if(r<17.5){float l=mod(c.y-uSole.y+40.,5.1);bool taglio=c.y<uSole.y-3.&&l<1.8*(1.+(uSole.y-c.y)*.05);vec3 so=mix(vec3(1.,.97,.9),vec3(1.,.36,.3),smoothstep(.12,.6,buio));col=mix(col,taglio?mix(vec3(1.,.72,.56),vec3(.72,.16,.5),smoothstep(.12,.6,buio)):so,gi);}
  vec2 m=c-uLuna;float rl=length(m);if(rl<9.&&length(m-vec2(4.,3.))>7.2)col=mix(col,vec3(1.,.97,.88),buio);else if(rl<15.)col+=buio*vec3(.1,.08,.2)*smoothstep(15.,8.,rl);gl_FragColor=vec4(col,1.);}`;

export function creaMondo({ mobile, parole, immagine }) {
  const s = new THREE.Scene(), U = { uT: { value: 0 }, uV: { value: 0 }, uS: { value: 0 }, uAria: { value: 0 }, uPac: { value: 1 }, uNotte: { value: 0 }, uAlba: { value: 0 }, uEq: { value: 0 }, uB: { value: new Float32Array(8) }, uSole: { value: new THREE.Vector2(0, 17) }, uLuna: { value: new THREE.Vector2(-13, 80) }, uSt: { value: 0 }, tI: { value: immagine }, uN: { value: new THREE.Vector2() } }, NX = mobile ? 45 : 71, NZ = mobile ? 66 : 84; U.uN.value.set(NX, NZ);
  /* scatola con le sole facce che si vedono */
  const scatola = (facce, base) => { const g = new THREE.BoxGeometry(1, 1, 1), p = [], n = [], ix = []; if (base) g.translate(0, .5, 0); const P = g.attributes.position, N = g.attributes.normal; for (let i = 0; i < 24; i += 4) { const nx = N.getX(i), ny = N.getY(i), nz = N.getZ(i); if (!facce(nx, ny, nz)) continue; const b = p.length / 3; for (let j = 0; j < 4; j++) { p.push(P.getX(i + j), P.getY(i + j), P.getZ(i + j)); n.push(nx, ny, nz); } ix.push(b, b + 2, b + 1, b + 2, b + 3, b + 1); } const o = new THREE.InstancedBufferGeometry(); o.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); o.setAttribute('normal', new THREE.Float32BufferAttribute(n, 3)); o.setIndex(ix); return o; };
  const gt = scatola((x, y, z) => y > -.5 && z > -.5, true), gg = new Float32Array(NX * NZ * 2); let i = 0; for (let z = 0; z < NZ; z++) for (let x = 0; x < NX; x++) { gg[i++] = x; gg[i++] = z; } gt.setAttribute('g', new THREE.InstancedBufferAttribute(gg, 2)); gt.instanceCount = NX * NZ;
  const terra = new THREE.Mesh(gt, new THREE.ShaderMaterial({ uniforms: U, defines: { PASSI: mobile ? 3 : 5 }, vertexShader: VT, fragmentShader: FC })); terra.frustumCulled = false; s.add(terra);
  const cielo = new THREE.Mesh(new THREE.PlaneGeometry(420, 200), new THREE.ShaderMaterial({ uniforms: U, vertexShader: 'varying vec2 vP;void main(){vP=position.xy;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}', fragmentShader: FCIELO, depthWrite: false })); cielo.position.set(0, 0, -150); cielo.renderOrder = -1; s.add(cielo);
  let pezzi = null; const matP = new THREE.ShaderMaterial({ uniforms: U, vertexShader: VP, fragmentShader: FC, side: THREE.DoubleSide });
  function scrivi(lista, stretto) {
    if (pezzi) { pezzi.geometry.dispose(); s.remove(pezzi); } let sd = 11; const rn = () => (sd = (sd * 16807) % 2147483647) / 2147483647, o = [], dm = [], cf = [], cl = [], k = []; const add = (a, b, c, d, e) => { o.push(...a); dm.push(...b); cf.push(c.x, c.y, c.z); cl.push(d.x, d.y, d.z); k.push(...e); };
    const cr = V('#fff6e6'), pe = V('#ffd3b4'), co = V('#ff6b52'), li = V('#c8f751'), ro = V('#ff5a7a'), bl = V('#2230ff');
    for (let j = 0; j < (mobile ? 26 : 44); j++) { const x = (rn() - .5) * 190, y = 21 + rn() * 26, z = rn() * 170, w = 6 + rn() * 12; for (let q = 0; q < 3; q++) add([x + (q - 1) * w * .42, y + (q === 1 ? 1.1 : 0), z], [w * (.5 + rn() * .4), 1.1 + (q === 1 ? .8 : 0), 3], cr, pe, [0, 0, rn(), rn()]); }
    for (let j = 0; j < (mobile ? 90 : 170); j++) { const via = j % 4 === 0, r = rn(), lato = rn() < .5 ? -1 : 1; add([lato * (1.3 + Math.pow(rn(), 1.5) * 9), .4 + rn() * 8, rn() * 120], [.17, .17, 1.2 + rn() * 3], via ? li : r < .5 ? cr : r < .8 ? co : ro, via ? li : r < .5 ? pe : r < .8 ? ro : bl, [1, via ? -(26 + rn() * 26) : 18 + rn() * 34, rn(), rn()]); }
    const COL = [[V('#1820cf'), li], [cr, co], [li, V('#1b2a9e')]]; lista.forEach(([testo, zs, dx = 0, largo = 9.8], ip) => { const c = tela(240, 40), g = c.getContext('2d', { willReadFrequently: true }); g.font = "900 17px Anybody,'Arial Black',sans-serif"; g.textBaseline = 'alphabetic'; g.fillStyle = '#fff'; let px = 4; for (const l of testo) { g.fillText(l, Math.round(px), 30); px += g.measureText(l).width + 1.6; } const d = g.getImageData(0, 0, 240, 40).data; let x0 = 240, x1 = 0, y0 = 40, y1 = 0; for (let y = 0; y < 40; y++) for (let x = 0; x < 240; x++) if (d[(y * 240 + x) * 4 + 3] > 120) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); } const u = (stretto ? largo : 25) / (x1 - x0 + 1); for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) if (d[(y * 240 + x) * 4 + 3] > 120) add([(x - (x0 + x1) / 2) * u + (stretto ? dx : 0), (stretto ? 6.2 : 5.6) + (y1 - y) * u, zs], [u * .97, u * .97, u * 3.2], ...COL[ip % 3], [2, 0, rn(), rn()]); });
    const g = scatola(() => true); for (const [n, a, t] of [['o', o, 3], ['dm', dm, 3], ['cf', cf, 3], ['cl', cl, 3], ['k', k, 4]]) g.setAttribute(n, new THREE.InstancedBufferAttribute(new Float32Array(a), t)); g.instanceCount = o.length / 3; pezzi = new THREE.Mesh(g, matP); pezzi.frustumCulled = false; s.add(pezzi);
  }
  scrivi(parole, innerWidth < innerHeight);
  /* stormo di cursori e fotogrammi */
  const extra = new THREE.Group(); { const f = new THREE.Shape([[3, 2], [3, 19], [7.4, 15.4], [10.4, 22], [13.6, 20.6], [10.7, 14.2], [16.4, 14.2]].map(([x, y]) => new THREE.Vector2((x - 9) / 11, (12 - y) / 11))), e = new THREE.ExtrudeGeometry(f, { depth: .34, bevelEnabled: false }), g = new THREE.InstancedBufferGeometry(); g.setAttribute('position', e.attributes.position); g.setAttribute('normal', e.attributes.normal); const N = mobile ? 34 : 80, o = [], cf = [], k = [], R = Math.random, cc = ['#c8f751', '#fff6e6', '#ff6b52', '#8f9bff'].map(V), st = innerWidth < innerHeight, lar = st ? 4 : 13; for (let j = 0; j < N; j++) { const l = R() < .5 ? -1 : 1; o.push(l * ((st ? 1.5 : 3.2) + R() * lar), 1.4 + R() * 9, R() * 130); const c = cc[j % 5 > 3 ? 1 : j % 5 > 2 ? 2 : j % 5 > 1 ? 3 : 0]; cf.push(c.x, c.y, c.z); k.push(R(), R(), R(), R()); } for (const [n, a, t] of [['o', o, 3], ['cf', cf, 3], ['k', k, 4]]) g.setAttribute(n, new THREE.InstancedBufferAttribute(new Float32Array(a), t)); g.instanceCount = N; const m = new THREE.Mesh(g, new THREE.ShaderMaterial({ uniforms: U, vertexShader: VF, fragmentShader: FC, side: THREE.DoubleSide })); m.frustumCulled = false; extra.add(m); extra.stormo = m; }
  { const b = new THREE.PlaneGeometry(1, 1), g = new THREE.InstancedBufferGeometry(); g.setAttribute('position', b.attributes.position); g.setAttribute('uv', b.attributes.uv); g.setIndex(b.index); const N = 14, o = [], k = [], st = innerWidth < innerHeight; for (let j = 0; j < N; j++) { const l = j % 2 ? 1 : -1; o.push(l * (st ? 4.4 + (j % 3) * .8 : 8.5 + (j % 3) * 2.4), (st ? 2.6 : 3.4) + (j * 5 % 4) * 1.5, 34 + j * 6.4); k.push(j * .37 % 1, j * .61 % 1, st ? 1.9 : 3.3, 0); } g.setAttribute('o', new THREE.InstancedBufferAttribute(new Float32Array(o), 3)); g.setAttribute('k', new THREE.InstancedBufferAttribute(new Float32Array(k), 4)); g.instanceCount = N; const m = new THREE.Mesh(g, new THREE.ShaderMaterial({ uniforms: U, vertexShader: VG, fragmentShader: FG, side: THREE.DoubleSide })); m.frustumCulled = false; extra.add(m); } extra.visible = false; s.add(extra);
  const gr = (a, b, v) => { v = Math.min(1, Math.max(0, (v - a) / (b - a))); return v * v * (3 - 2 * v); }, sole = new THREE.Vector3(0, 17, -150);
  /* ora del giorno: notte 0..1, alba 0..1 */
  function ora(n, al) { U.uNotte.value = n; U.uAlba.value = al; const y = 17 - 46 * n * (1 - al) + 4 * al; U.uSole.value.y = sole.y = al > .001 && n > .5 ? -29 + 50 * al : y; U.uLuna.value.y = 74 - 36 * n + 40 * al; }
  /* livelli del suono: dalla musica se c'è, altrimenti un'onda finta */
  function livelli(t, v) { const b = U.uB.value; for (let i = 0; i < 8; i++) { const f = .5 + .5 * Math.sin(t * (2.6 + i * .43) + i * 1.9) * Math.sin(t * 1.3 + i * .7), x = v ? Math.min(1, v[i]) : f; b[i] += (x - b[i]) * .35; } }
  const cam = new THREE.PerspectiveCamera(50, 16 / 9, .1, 420);
  /* q: avanzamento del volo 0..1, S: metri percorsi con lo scroll, t: tempo, mx/my: sguardo */
  function guarda(q, S, t, mx, my, volo, dentro) {
    extra.visible = !!dentro; ora(gr(70, 142, S), gr(203, 233, S)); U.uEq.value = dentro ? gr(108, 126, S) * (1 - gr(160, 172, S)) : 0; U.uSt.value = dentro ? gr(152, 172, S) * (1 - gr(214, 230, S)) : 0;
    U.uT.value = t; U.uPac.value = 1; U.uS.value = S; U.uV.value = S + t * 1.6; U.uAria.value += (volo - U.uAria.value) * .1; const on = Math.sin(S * .045), fin = Math.max(0, q - .86) / .14, su = Math.min(1, q / .06);
    cam.position.set(on * 1.5 * su + mx * .9, 3.6 + Math.sin(S * .07) * .7 * su + fin * fin * 7 - my * .4, 0); cam.rotation.set(-.02 + fin * .1 + my * .03, -mx * .05 - Math.cos(S * .045) * .035 * su, -Math.cos(S * .045) * .075 * su, 'YXZ');
  }
  return { s, U, cam, guarda, scrivi, ora, livelli, extra, sole };
}

/* Ultimo passaggio: mosaico, bagliore, raggi del sole, aberrazione, contrasto e vignetta */
export function creaPosa(mobile) {
  const VQ = 'varying vec2 vU;void main(){vU=uv;gl_Position=vec4(position.xy,0.,1.);}', cam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1), quad = f => { const s = new THREE.Scene(), q = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), f); q.frustumCulled = false; s.add(q); return s; }, base = { depthTest: false, depthWrite: false, vertexShader: VQ };
  const U = { tI: { value: null }, tB: { value: null }, uBag: { value: .8 }, uCel: { value: new THREE.Vector4(1, 1, 0, 0) }, uMos: { value: 0 }, uSole: { value: new THREE.Vector2() }, uRag: { value: 0 }, uVel: { value: 0 }, uAsp: { value: 1 }, uLampo: { value: 0 } }, UB = { tX: { value: null }, uD: { value: new THREE.Vector2() }, uLu: { value: 0 } }, rA = new THREE.WebGLRenderTarget(4, 4, { depthBuffer: false }), rB = new THREE.WebGLRenderTarget(4, 4, { depthBuffer: false });
  const sB = quad(new THREE.ShaderMaterial({ ...base, uniforms: UB, fragmentShader: `varying vec2 vU;uniform sampler2D tX;uniform vec2 uD;uniform float uLu;vec3 l(vec2 u){vec3 c=texture2D(tX,u).rgb;if(uLu<.5)return c;float m=max(c.r,max(c.g,c.b)),n=min(c.r,min(c.g,c.b));float k=smoothstep(.74,1.05,m*.72+(m-n)*.18+dot(c,vec3(.2,.35,.05))*.35);return c*k*k;}
    void main(){vec3 c=l(vU)*.2;for(int i=1;i<5;i++){float f=float(i),w=.2*exp(-f*f*.09);c+=(l(vU+uD*f*1.6)+l(vU-uD*f*1.6))*w*.78;}gl_FragColor=vec4(c,1.);}` }));
  const s = quad(new THREE.ShaderMaterial({ ...base, uniforms: U, fragmentShader: `
    varying vec2 vU;uniform sampler2D tI,tB;uniform vec4 uCel;uniform float uMos,uRag,uVel,uAsp,uLampo,uBag;uniform vec2 uSole;
    void main(){vec2 uv=vU;vec2 f=(uv*uCel.xy+uCel.zw);if(uMos>.001){float n=exp2(floor(uMos*4.+.999)-4.);vec2 g=vec2(192.,108.)/n;vec2 q=(floor(f*g)+.5)/g;uv=(q-uCel.zw)/uCel.xy;}
      vec2 d=uv-.5;vec3 c;float ab=uVel*dot(d,d)*.03;c.r=texture2D(tI,uv-d*ab).r;c.g=texture2D(tI,uv).g;c.b=texture2D(tI,uv+d*ab).b;
      vec2 st=(uSole-uv)/float(${mobile ? 9 : 16});vec2 p=uv;float l=0.,w=1.;for(int i=0;i<${mobile ? 9 : 16};i++){p+=st*.82;vec3 a=texture2D(tI,clamp(p,0.,1.)).rgb;l+=smoothstep(.8,1.,min(a.r,min(a.g,a.b*1.12)))*w;w*=.93;}
      c+=vec3(1.,.8,.55)*l*uRag/${mobile ? '9.' : '16.'};vec3 bl=texture2D(tB,uv).rgb*uBag;c=c+bl*(1.-c*.55);c=mix(c,c*c*(3.-2.*c),.22);c=mix(c,vec3(1.),uLampo);vec2 v=d*vec2(min(1.,uAsp),min(1.,1./uAsp));c*=1.-dot(v,v)*.62*(1.-uMos);gl_FragColor=vec4(c,1.);}` }));
  return { U, misura(w, h) { for (const r of [rA, rB]) r.setSize(Math.max(2, w >> 2), Math.max(2, h >> 2)); }, disegna(ren, rt) { UB.tX.value = rt.texture; UB.uLu.value = 1; UB.uD.value.set(1 / rA.width, 0); ren.setRenderTarget(rA); ren.render(sB, cam); UB.tX.value = rA.texture; UB.uLu.value = 0; UB.uD.value.set(0, 1 / rA.height); ren.setRenderTarget(rB); ren.render(sB, cam); U.tI.value = rt.texture; U.tB.value = rB.texture; ren.setRenderTarget(null); ren.render(s, cam); } };
}
