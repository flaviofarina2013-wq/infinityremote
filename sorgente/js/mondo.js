// Il mondo dentro lo schermo: un paesaggio di cubetti con un fiume di dati, pacchetti in volo
// e parole alte come colline. È la stessa scena che si vede nel monitor 3D e che si attraversa.
import * as THREE from 'three';
import { tela } from './disegni.js';
const V = c => { const k = new THREE.Color(); k.setStyle(c, THREE.LinearSRGBColorSpace); return new THREE.Vector3(k.r, k.g, k.b); };
const COMUNE = `uniform float uT,uV,uS,uAria,uPac;float h1(vec2 p){return fract(sin(dot(p,vec2(41.31,289.17)))*43758.5453);}
const vec3 LIME=vec3(.784,.969,.318),BLU=vec3(.133,.188,1.),VIOLA=vec3(.541,.169,.878),ROSA=vec3(1.,.353,.478),PESCA=vec3(1.,.69,.54),CREMA=vec3(1.,.965,.9);
vec3 banda(float t){return t<.17?LIME:t<.4?BLU:t<.63?VIOLA:t<.86?ROSA:PESCA;}
float curva(float d){return d*d*.0021;}`;
/* Colonne: griglia che scorre sotto la camera e si ricolora con la distanza */
const VT = `${COMUNE}
attribute vec2 g;varying vec3 vC;uniform vec2 uN;const float C=1.25;
float quota(float x,float r){float a=abs(x);float v=smoothstep(2.2,13.,a);float n=sin(x*.21+r*.083)*.5+sin(x*.11-r*.127+1.7)*.6+sin(r*.31+x*.43)*.18;float p=max(0.,n+.55);return floor((v*(1.1+p*6.4)+(.25+.35*h1(vec2(x,r)))*step(2.4,a))*2.)/2.;}
void main(){float av=uV/C,rf=floor(av),r=g.y+rf,z=-(g.y-5.)*C+fract(av)*C,x=(g.x-(uN.x-1.)*.5);float d=max(0.,-z);bool fiume=abs(x)<1.6;float q=fiume?-.9:quota(x,r);
  q*=smoothstep(uN.y*C,uN.y*C*.74,d);vec3 p=position;p.x=p.x*C*.985+x*C;p.z=p.z*C*.985+z;float alto=q+9.;p.y=p.y*alto-9.;p.y-=curva(d)+1.;
  float rn=h1(vec2(x*1.7,r*.9));float t=d/(uN.y*C)+(rn-.5)*.1;vec3 c=banda(t);float su=step(.5,normal.y),fr=step(.5,normal.z);
  c*=su>.5?1.06+.1*(rn-.5):fr>.5?.66+.1*rn:.8;c=mix(c,c*vec3(1.1,.95,.85)+vec3(.12,.05,.02),su*smoothstep(.1,.8,t));
  if(fiume){float f=h1(vec2(x*3.1,r-floor(uT*9.+x*3.)));float g2=h1(vec2(x*7.7,r+floor(uT*6.)));vec3 fl=mix(BLU*.55,CREMA,step(.62,f));fl=mix(fl,ROSA,step(.86,f));fl=mix(fl,LIME,step(.87,g2));c=su>.5?mix(fl,PESCA,smoothstep(.45,1.,t)):BLU*.4;}
  vC=mix(c,PESCA*1.04,smoothstep(.7,1.,t)*.75);gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);}`;
/* Pezzi liberi: nuvole (0), pacchetti (1), lettere (2) */
const VP = `${COMUNE}
attribute vec3 o,dm,cf,cl;attribute vec4 k;varying vec3 vC;mat2 ro(float a){float c=cos(a),s=sin(a);return mat2(c,-s,s,c);}
void main(){vec3 p=position,n=normal;vec3 c=abs(n.z)>.5?cf:cl;float d;vec3 w;
  if(k.x<.5){float L=170.;float z=-mod(o.z-uV*.55,L);d=-z;w=p*dm+vec3(o.x,o.y-curva(d)*.5,z);c=mix(c,PESCA,smoothstep(60.,150.,d)*.6);w.y+=(n.y>.5?0.:0.);}
  else if(k.x<1.5){float L=120.;float z=-mod(o.z+uT*k.y-uV*(1.-step(0.,-k.y)*0.),L)+6.;d=-z;float f=smoothstep(110.,80.,d)*smoothstep(.5,9.,d)*max(uPac,step(6.8,abs(o.x)));w=p*dm*vec3(1.,1.,1.+uAria*1.6)*f+vec3(o.x+sin(uT*.6+k.z*9.)*.35,o.y-curva(d),z);}
  else{d=o.z-uS;float a=smoothstep(15.+k.z*3.,1.5,d),su=smoothstep(60.-k.z*9.,40.-k.z*9.,d);if(d<-3.||d>70.){gl_Position=vec4(2.,2.,2.,1.);return;}
    p.xz=ro(a*(k.z-.5)*5.)*p.xz;p.xy=ro(a*(k.w-.5)*4.)*p.xy;w=p*dm+vec3(o.x*(1.+a*.7)+sign(o.x)*a*(2.+k.w*5.),o.y+(k.z-.35)*a*7.-(1.-su)*(16.+k.w*8.)-curva(d),-d+a*k.w*3.);w.y+=.12*sin(uT*1.7+o.x*.5);c=mix(c,vec3(.54,.17,.88),smoothstep(38.,60.,d)*.45);}
  vC=c*(n.y>.5?1.:abs(n.x)>.5?.86:1.);gl_Position=projectionMatrix*viewMatrix*vec4(w,1.);}`;
const FC = 'varying vec3 vC;void main(){gl_FragColor=vec4(vC,1.);}';
const FCIELO = `${COMUNE}
varying vec2 vP;void main(){vec2 c=floor(vP/1.7)*1.7;float b=fract(dot(floor(vP/1.7),vec2(.5,.25))+.13);vec2 so=vec2(0.,17.);float y=clamp((c.y+4.)/78.,0.,1.)*6.;float i=floor(y),f=y-i;if(f>.62&&b>.45)i+=1.;
  vec3 col=mix(vec3(1.,.87,.76),vec3(1.,.46,.34),clamp(i/6.,0.,1.));col=mix(col,vec3(.62,.2,.72),smoothstep(5.,6.4,y)*.55);vec2 q=c-so;float r=length(q),a=atan(q.y,q.x);float ra=step(.5,fract(a*3.8197+uT*.02));col+=ra*vec3(.1,.075,.05)*smoothstep(120.,16.,r);
  col=mix(col,vec3(1.,.93,.82),step(r,24.)*.35);if(r<17.5){float l=mod(c.y-so.y+40.,5.1);bool taglio=c.y<so.y-3.&&l<1.8*(1.+(so.y-c.y)*.05);col=taglio?vec3(1.,.72,.56):vec3(1.,.97,.9);}gl_FragColor=vec4(col,1.);}`;

export function creaMondo({ mobile, parole }) {
  const s = new THREE.Scene(), U = { uT: { value: 0 }, uV: { value: 0 }, uS: { value: 0 }, uAria: { value: 0 }, uPac: { value: 1 }, uN: { value: new THREE.Vector2() } }, NX = mobile ? 45 : 71, NZ = mobile ? 66 : 84; U.uN.value.set(NX, NZ);
  /* scatola con le sole facce che si vedono */
  const scatola = (facce, base) => { const g = new THREE.BoxGeometry(1, 1, 1), p = [], n = [], ix = []; if (base) g.translate(0, .5, 0); const P = g.attributes.position, N = g.attributes.normal; for (let i = 0; i < 24; i += 4) { const nx = N.getX(i), ny = N.getY(i), nz = N.getZ(i); if (!facce(nx, ny, nz)) continue; const b = p.length / 3; for (let j = 0; j < 4; j++) { p.push(P.getX(i + j), P.getY(i + j), P.getZ(i + j)); n.push(nx, ny, nz); } ix.push(b, b + 2, b + 1, b + 2, b + 3, b + 1); } const o = new THREE.InstancedBufferGeometry(); o.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); o.setAttribute('normal', new THREE.Float32BufferAttribute(n, 3)); o.setIndex(ix); return o; };
  const gt = scatola((x, y, z) => y > -.5 && z > -.5, true), gg = new Float32Array(NX * NZ * 2); let i = 0; for (let z = 0; z < NZ; z++) for (let x = 0; x < NX; x++) { gg[i++] = x; gg[i++] = z; } gt.setAttribute('g', new THREE.InstancedBufferAttribute(gg, 2)); gt.instanceCount = NX * NZ;
  const terra = new THREE.Mesh(gt, new THREE.ShaderMaterial({ uniforms: U, vertexShader: VT, fragmentShader: FC })); terra.frustumCulled = false; s.add(terra);
  const cielo = new THREE.Mesh(new THREE.PlaneGeometry(420, 200), new THREE.ShaderMaterial({ uniforms: U, vertexShader: 'varying vec2 vP;void main(){vP=position.xy;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}', fragmentShader: FCIELO, depthWrite: false })); cielo.position.set(0, 0, -150); cielo.renderOrder = -1; s.add(cielo);
  let pezzi = null; const matP = new THREE.ShaderMaterial({ uniforms: U, vertexShader: VP, fragmentShader: FC, side: THREE.DoubleSide });
  function scrivi(lista, stretto) {
    if (pezzi) { pezzi.geometry.dispose(); s.remove(pezzi); } let sd = 11; const rn = () => (sd = (sd * 16807) % 2147483647) / 2147483647, o = [], dm = [], cf = [], cl = [], k = []; const add = (a, b, c, d, e) => { o.push(...a); dm.push(...b); cf.push(c.x, c.y, c.z); cl.push(d.x, d.y, d.z); k.push(...e); };
    const cr = V('#fff6e6'), pe = V('#ffd3b4'), co = V('#ff6b52'), li = V('#c8f751'), ro = V('#ff5a7a'), bl = V('#2230ff');
    for (let j = 0; j < (mobile ? 26 : 44); j++) { const x = (rn() - .5) * 190, y = 21 + rn() * 26, z = rn() * 170, w = 6 + rn() * 12; for (let q = 0; q < 3; q++) add([x + (q - 1) * w * .42, y + (q === 1 ? 1.1 : 0), z], [w * (.5 + rn() * .4), 1.1 + (q === 1 ? .8 : 0), 3], cr, pe, [0, 0, rn(), rn()]); }
    for (let j = 0; j < (mobile ? 90 : 170); j++) { const via = j % 4 === 0, r = rn(), lato = rn() < .5 ? -1 : 1; add([lato * (1.3 + Math.pow(rn(), 1.5) * 9), .4 + rn() * 8, rn() * 120], [.17, .17, 1.2 + rn() * 3], via ? li : r < .5 ? cr : r < .8 ? co : ro, via ? li : r < .5 ? pe : r < .8 ? ro : bl, [1, via ? -(26 + rn() * 26) : 18 + rn() * 34, rn(), rn()]); }
    lista.forEach(([testo, zs]) => { const c = tela(240, 40), g = c.getContext('2d', { willReadFrequently: true }); g.font = "900 17px Anybody,'Arial Black',sans-serif"; g.textBaseline = 'alphabetic'; g.fillStyle = '#fff'; let px = 4; for (const l of testo) { g.fillText(l, Math.round(px), 30); px += g.measureText(l).width + 1.6; } const d = g.getImageData(0, 0, 240, 40).data; let x0 = 240, x1 = 0, y0 = 40, y1 = 0; for (let y = 0; y < 40; y++) for (let x = 0; x < 240; x++) if (d[(y * 240 + x) * 4 + 3] > 120) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); } const u = (stretto ? 9.8 : 25) / (x1 - x0 + 1); for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) if (d[(y * 240 + x) * 4 + 3] > 120) add([(x - (x0 + x1) / 2) * u, (stretto ? 6.2 : 5.6) + (y1 - y) * u, zs], [u * .97, u * .97, u * 3.2], V('#1820cf'), li, [2, 0, rn(), rn()]); });
    const g = scatola(() => true); for (const [n, a, t] of [['o', o, 3], ['dm', dm, 3], ['cf', cf, 3], ['cl', cl, 3], ['k', k, 4]]) g.setAttribute(n, new THREE.InstancedBufferAttribute(new Float32Array(a), t)); g.instanceCount = o.length / 3; pezzi = new THREE.Mesh(g, matP); pezzi.frustumCulled = false; s.add(pezzi);
  }
  scrivi(parole, innerWidth < innerHeight);
  const cam = new THREE.PerspectiveCamera(50, 16 / 9, .1, 420);
  /* q: avanzamento del volo 0..1, S: metri percorsi con lo scroll, t: tempo, mx/my: sguardo */
  function guarda(q, S, t, mx, my, volo) {
    U.uT.value = t; U.uPac.value = 1; U.uS.value = S; U.uV.value = S + t * 1.6; U.uAria.value += (volo - U.uAria.value) * .1; const on = Math.sin(S * .045), fin = Math.max(0, q - .86) / .14, su = Math.min(1, q / .06);
    cam.position.set(on * 1.5 * su + mx * .9, 3.6 + Math.sin(S * .07) * .7 * su + fin * fin * 7 - my * .4, 0); cam.rotation.set(-.02 + fin * .1 + my * .03, -mx * .05 - Math.cos(S * .045) * .035 * su, -Math.cos(S * .045) * .075 * su, 'YXZ');
  }
  return { s, U, cam, guarda, scrivi, sole: new THREE.Vector3(0, 17, -150) };
}

/* Ultimo passaggio: mosaico, raggi del sole, aberrazione e vignetta */
export function creaPosa(mobile) {
  const s = new THREE.Scene(), cam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1), U = { tI: { value: null }, uCel: { value: new THREE.Vector4(1, 1, 0, 0) }, uMos: { value: 0 }, uSole: { value: new THREE.Vector2() }, uRag: { value: 0 }, uVel: { value: 0 }, uAsp: { value: 1 }, uLampo: { value: 0 } };
  const m = new THREE.ShaderMaterial({ uniforms: U, depthTest: false, depthWrite: false, vertexShader: 'varying vec2 vU;void main(){vU=uv;gl_Position=vec4(position.xy,0.,1.);}', fragmentShader: `
    varying vec2 vU;uniform sampler2D tI;uniform vec4 uCel;uniform float uMos,uRag,uVel,uAsp,uLampo;uniform vec2 uSole;
    void main(){vec2 uv=vU;vec2 f=(uv*uCel.xy+uCel.zw);if(uMos>.001){float n=exp2(floor(uMos*4.+.999)-4.);vec2 g=vec2(192.,108.)/n;vec2 q=(floor(f*g)+.5)/g;uv=(q-uCel.zw)/uCel.xy;}
      vec2 d=uv-.5;vec3 c;float ab=uVel*dot(d,d)*.03;c.r=texture2D(tI,uv-d*ab).r;c.g=texture2D(tI,uv).g;c.b=texture2D(tI,uv+d*ab).b;
      vec2 st=(uSole-uv)/float(${mobile ? 9 : 16});vec2 p=uv;float l=0.,w=1.;for(int i=0;i<${mobile ? 9 : 16};i++){p+=st*.82;vec3 a=texture2D(tI,clamp(p,0.,1.)).rgb;l+=smoothstep(.8,1.,min(a.r,min(a.g,a.b*1.12)))*w;w*=.93;}
      c+=vec3(1.,.8,.55)*l*uRag/${mobile ? '9.' : '16.'};c=mix(c,vec3(1.),uLampo);vec2 v=d*vec2(min(1.,uAsp),min(1.,1./uAsp));c*=1.-dot(v,v)*.62*(1.-uMos);gl_FragColor=vec4(c,1.);}` });
  const q = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), m); q.frustumCulled = false; s.add(q); return { s, cam, U };
}
