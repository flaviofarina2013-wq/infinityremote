// I plastici dello spot: stanza, treno, interno del PC, gatto, lucchetto e gli altri oggetti di scena.
// Ogni plastico è un elenco di scatole disegnate in un colpo solo. Si montano pezzo per pezzo (uForma),
// vanno in frantumi (uScop) e prendono luce dagli stessi schermi che illuminano il pavimento.
import * as THREE from 'three';
import { H1, LUCI } from './palco.js';
const { sin, cos, PI, floor, abs, sqrt, hypot, max } = Math;

const VERT = `attribute vec3 iP,iS;attribute vec4 iC,iG;attribute vec2 iR;uniform float uT,uForma,uScop,uBatt,uAlza,uVolo,uScala;uniform vec3 uOrig,uGruppi;uniform sampler2D tCif;varying vec3 vP,vN,vL,vS;varying vec4 vC;varying float vF;
mat3 ro(vec3 k,float an){float s=sin(an),c=cos(an);vec3 q=k*(1.-c);return mat3(q.x*k.x+c,q.x*k.y+s*k.z,q.x*k.z-s*k.y,q.y*k.x-s*k.z,q.y*k.y+c,q.y*k.z+s*k.x,q.z*k.x+s*k.y,q.z*k.y-s*k.x,q.z*k.z+c);}
void main(){vec3 c=iP,s=iS;vec4 col=iC;float q=iR.x,ty=iR.y,f=uForma;mat3 R=mat3(1.);vec3 z=fract(sin((q+.013)*vec3(127.1,311.7,74.7))*43758.5453);
  if(ty==1.||ty==2.){float a=ty==1.?uT*iG.w:iG.w*sin(uT*2.3+q*.4)+iG.w*.4*sin(uT*5.1);R=mat3(cos(a),sin(a),0.,-sin(a),cos(a),0.,0.,0.,1.);c=iG.xyz+R*(c-iG.xyz);}
  if(ty==3.){float k=fract(q*3.+uT*iG.w);c.y+=k*iG.y;c.x+=sin(uT*1.3+q*19.)*.07*k;s*=sin(k*3.1416);}
  if(ty==4.)c.z+=uBatt*iG.w;
  if(ty==5.)c.y+=uAlza*iG.w;
  if(ty==6.)col.a*=.12+step(.5,fract(uT*iG.w+q*7.));
  if(ty==7.){float k=clamp(uVolo*1.7-q*.7,0.,1.);c=mix(iG.xyz,c,k);c.y+=sin(k*3.14159)*iG.w;R=ro(normalize(z-.5),(1.-k)*(5.+q*6.));s*=smoothstep(0.,.08,k);}
  if(ty==9.)f=f*(iG.x<.5?uGruppi.x:iG.x<1.5?uGruppi.y:uGruppi.z);
  if(ty==10.){vec2 v=texelFetch(tCif,ivec2(iG.xy),0).rg;s*=v.r;col.a*=.25+.75*v.g;}
  if(ty==12.){float k=fract(q*5.+uT*iG.w);c.z=k*iG.z;c.xy*=.35+k*1.5;s*=pow(1.-k,.7);col.a*=1.-k*.7;}
  float k=smoothstep(q*.55,q*.55+.45,f),m=1.-pow(1.-k,3.);if(m<.999){c+=((z-.5)*vec3(2.6,0.,2.6)+vec3(0.,1.2+q*2.4,0.))*(1.-m)/uScala;s*=m;R=ro(normalize(z.yzx-.5),(1.-m)*5.)*R;}
  if(uScop>0.){vec3 d=c-uOrig;float g=exp(-dot(d,d)*.16);vec3 v=(normalize(d+vec3(.001,.12,.3))+(z-.5)*1.3+vec3(0.,.35,.8))*(1.2+z.x*4.6)*g;c+=v*uScop;c.y-=2.6*uScop*uScop*g;c.y=max(c.y,s.y*.5);R=ro(normalize(z.zxy-.5),uScop*(3.+z.y*9.)*g)*R;}
  vL=position;vS=s*uScala;vC=col;vF=ty;vec4 w=modelMatrix*vec4(c+R*(position*s),1.);vP=w.xyz;vN=normalize(mat3(modelMatrix)*(R*normal));gl_Position=projectionMatrix*viewMatrix*w;if(max(s.x,max(s.y,s.z))<.0004)gl_Position=vec4(2.,2.,2.,1.);}`;
const FRAG = `precision highp float;precision highp sampler2D;${H1}
varying vec3 vP,vN,vL,vS;varying vec4 vC;varying float vF;uniform vec3 uKey,uKeyC,uNebC,uPri,uPriC,uCielo;uniform float uT,uNeb,uTerra;${LUCI}
void main(){vec3 V=cameraPosition-vP;float D=length(V);V/=D;vec3 n=normalize(vN),m=step(vec3(.4995),abs(vL)),a=(.5-abs(vL))*vS+m*9.;float ed=min(a.x,min(a.y,a.z)),px=D*.0011,bo=smoothstep(.022+px,0.,ed)*step(.05,max(vS.x,max(vS.y,vS.z)));
  /* le facce grandi mostrano i cubetti di cui sono fatte */
  vec3 gr=abs(fract(vL*vS*10.+.5)-.5)*.1;gr+=m*9.;vec3 gd=step(vec3(.17),vS);float li=1.-smoothstep(.0,.006+px,min(gr.x+9.*(1.-gd.x),min(gr.y+9.*(1.-gd.y),gr.z+9.*(1.-gd.z))));li*=smoothstep(15.,5.,D);
  vec3 alb=vC.rgb*(1.-.45*li);vec2 ce=floor((vL.xy+vL.z)*vS.xy*10.);alb*=.9+.2*h1(ce+floor(vS.xy*31.));
  float nv=max(dot(n,V),0.),F=.04+.96*pow(1.-nv,5.);vec3 H=normalize(uKey+V);
  vec3 c=alb*uCielo*(1.1+.7*n.y)+alb*uKeyC*max(dot(n,uKey)*.9+.1,0.)*1.1+uKeyC*pow(max(dot(n,H),0.),44.)*F*2.6+uCielo*F*.4+uKeyC*bo*.05;
  vec3 lp=uPri-vP;float dp=dot(lp,lp);lp*=inversesqrt(dp);c+=uPriC*(alb*max(dot(n,lp)*.85+.15,0.)*2.4+pow(max(dot(n,normalize(lp+V)),0.),30.)*F*2.+bo*.02)/(1.+dp*.5);
  c+=scherma(0,vP,n,V,alb*1.5,.3,(F*.8+.03))+scherma(1,vP,n,V,alb*1.5,.3,(F*.8+.03));c*=mix(.4,1.,smoothstep(0.,.45,vP.y-uTerra));c*=1.+bo*.5;
  float e=vC.a;if(vF==20.){vec2 p=abs(n.x)>.5?vL.zy*vS.zy:vL.xy*vS.xy;if(abs(n.y)<.5){vec2 w=p/vec2(.17,.2),g=fract(w),i=floor(w);float z=h1(i+floor(vS.xz*17.)+abs(n.x)*9.);z=fract(z+step(.94,z)*floor(uT*1.3+z*9.)*.31);float on=step(.5,z)*step(.2,g.x)*step(g.x,.8)*step(.22,g.y)*step(g.y,.78);c+=(z>.95?vec3(.55,.93,.08):z>.85?vec3(.5,.66,1.):vec3(1.,.56,.24))*on*(.3+1.4*fract(z*37.));}e=0.;}
  c=mix(c,vC.rgb*e,min(1.,e*1.4)*.85)+vC.rgb*e*.35*(1.-bo*.5);c=mix(uNebC,c,exp(-pow(D*uNeb,2.)));gl_FragColor=vec4(c,1.);}`;

/* colori, in luce lineare */
export const K = { notte: [.02, .025, .12], blu: [.05, .07, .42], blu2: [.1, .14, .7], viola: [.16, .1, .5], crema: [.78, .8, .95], pesca: [1, .44, .22], corallo: [1, .13, .06], lime: [.5, .9, .08], bosco: [.12, .36, .06], legno: [.3, .12, .09], legno2: [.42, .19, .12], grigio: [.18, .2, .42], nero: [.012, .014, .05], oro: [1, .5, .12], parete: [.09, .1, .36], parete2: [.065, .075, .29] };

function banco(seme = 7) {
  let sd = seme; const rn = () => (sd = (sd * 16807) % 2147483647) / 2147483647, P = [], S = [], C = [], G = [], R = [];
  const b = (x, y, z, w, h, d, col, e = 0, ty = 0, g = [0, 0, 0, 0], q = rn()) => { P.push(x, y, z); S.push(w, h, d); C.push(...col, e); G.push(...g); R.push(q, ty); };
  /* disegno a caratteri: una riga di testo per riga di cubetti, dall'alto in basso */
  const pix = (righe, x0, y0, z, k, prof, mappa, extra = {}) => righe.forEach((r, j) => [...r].forEach((c, i) => { const m = mappa[c]; if (m) b(x0 + (i - (r.length - 1) / 2) * k, y0 + (righe.length - 1 - j + .5) * k, z + (m[2] || 0), k * .97, k * .97, prof, m[0], m[1] || 0, extra.ty || 0, extra.g || [0, 0, 0, 0], extra.q ? extra.q(i, j) : rn()); }));
  return { b, pix, rn, fatto: () => ({ P, S, C, G, R }) };
}
const F57 = { 1: ['..#..', '.##..', '..#..', '..#..', '..#..', '..#..', '.###.'], 2: ['.###.', '#...#', '....#', '...#.', '..#..', '.#...', '#####'], 3: ['#####', '...#.', '..#..', '...#.', '....#', '#...#', '.###.'] };

const SET = {
  /* La stanza: scrivania, finestra sulla città, libri, luci, orologio, pianta. Il PC sta a y 1,3. */
  stanza() {
    const { b, pix, rn, fatto } = banco(11);
    b(0, 1.23, .3, 6.6, .14, 2.7, K.legno2); b(0, 1.12, 1.6, 6.4, .06, .06, K.legno); b(0, 1.14, -.95, 6, .05, .05, K.blu2, 2.2);
    for (const x of [-3.1, 3.1]) for (const z of [-.8, 1.4]) b(x, .58, z, .16, 1.16, .16, K.legno);
    b(2.35, .6, .35, 1.3, 1.1, 2.1, K.legno); for (const y of [.3, .65, .98]) { b(2.35, y, 1.42, 1.16, .28, .05, K.legno2); b(2.35, y, 1.47, .3, .05, .05, K.oro, .15); }
    /* il case del PC con le ventole */
    b(-2.4, .68, .1, .95, 1.28, 2, K.nero); b(-2.4, .68, 1.12, .86, 1.18, .04, K.grigio); for (const y of [.98, .46]) { for (let i = 0; i < 12; i++) { const a = i / 12 * 2 * PI; b(-2.4 + cos(a) * .22, y + sin(a) * .22, 1.16, .07, .07, .03, i % 3 ? K.blu2 : K.lime, 2.2); } for (let i = 0; i < 5; i++) { const a = i / 5 * 2 * PI; b(-2.4 + cos(a) * .1, y + sin(a) * .1, 1.16, .16, .05, .02, K.crema, 0, 1, [-2.4, y, 1.16, 7]); } } b(-2.02, 1.26, 1.15, .05, .05, .03, K.lime, 3, 6, [0, 0, 0, 2.3]);
    /* lampada */
    b(-2.75, 1.33, -.3, .5, .06, .5, K.corallo); for (let i = 0; i < 7; i++) b(-2.75 + i * .02, 1.42 + i * .15, -.3, .07, .15, .07, K.crema); for (let i = 0; i < 5; i++) b(-2.58 + i * .1, 2.42 + (i < 3 ? i * .05 : .12), -.24 + i * .03, .11, .07, .07, K.crema); b(-2.05, 2.42, -.12, .52, .12, .44, K.corallo); b(-2.05, 2.52, -.12, .3, .1, .26, K.corallo); b(-2.05, 2.345, -.12, .4, .04, .34, [1, .6, .3], 4);
    /* tazza che fuma */
    b(1.72, 1.44, 1.05, .26, .28, .26, K.corallo); b(1.72, 1.575, 1.05, .19, .02, .19, K.legno); b(1.9, 1.45, 1.05, .1, .16, .06, K.corallo); for (let i = 0; i < 6; i++) b(1.72 + (rn() - .5) * .1, 1.62, 1.05 + (rn() - .5) * .1, .055, .055, .055, K.crema, .12, 3, [0, .62, 0, .22], i / 6);
    /* libri, foglietti, matite */
    [[K.blu2, 1.1], [K.pesca, 1.02], [K.crema, .92], [K.viola, .8]].forEach(([c, w], i) => { b(-1.95 + i * .03, 1.345 + i * .095, 1.02, w * .78, .085, .5, c); b(-1.95 + i * .03, 1.345 + i * .095, 1.275, w * .72, .055, .01, K.crema); });
    for (const [x, z, c] of [[-.95, 1.35, K.lime], [-.66, 1.42, K.pesca]]) b(x, 1.306, z, .24, .012, .24, c, .12); b(2.18, 1.42, .62, .2, .24, .2, K.blu2); for (let i = 0; i < 4; i++) b(2.12 + (i % 2) * .11, 1.62 + rn() * .08, .57 + (i >> 1) * .1, .035, .3, .035, [K.lime, K.corallo, K.crema, K.pesca][i]);
    /* pianta */
    b(-3.02, 1.47, .75, .34, .34, .34, K.pesca); b(-3.02, 1.65, .75, .4, .06, .4, K.pesca); for (let i = 0; i < 46; i++) { const a = rn() * 2 * PI, r = .1 + rn() * .32, y = rn(); b(-3.02 + cos(a) * r * (1.1 - y * .6), 1.72 + y * .85, .75 + sin(a) * r * (1.1 - y * .6), .13, .13, .13, rn() > .75 ? K.lime : K.bosco); }
    /* parete con la finestra */
    const z = -1.45, x0 = -4.9, x1 = -2, y0 = 2.05, y1 = 4.7; b((-9 + x0) / 2, 3.2, z, x0 + 9, 6.4, .24, K.parete); b((x1 + 9) / 2, 3.2, z, 9 - x1, 6.4, .24, K.parete); b((x0 + x1) / 2, y0 / 2, z, x1 - x0, y0, .24, K.parete); b((x0 + x1) / 2, (y1 + 6.4) / 2, z, x1 - x0, 6.4 - y1, .24, K.parete); b(0, .16, z + .15, 18, .3, .08, K.parete2);
    for (const x of [x0, (x0 + x1) / 2, x1]) b(x, (y0 + y1) / 2, z + .04, .1, y1 - y0 + .1, .28, K.crema); for (const y of [y0, 3.6, y1]) b((x0 + x1) / 2, y, z + .04, x1 - x0 + .1, .1, .28, K.crema); b((x0 + x1) / 2, y0 - .06, z + .25, x1 - x0 + .5, .1, .4, K.crema);
    b(-4.3, y0 + .16, z + .28, .22, .22, .22, K.corallo); b(-4.3, y0 + .42, z + .28, .16, .34, .16, K.bosco); b(-4.17, y0 + .46, z + .28, .1, .1, .1, K.bosco); b(-4.3, y0 + .62, z + .28, .08, .08, .08, K.corallo, .3);
    for (const l of [-1, 1]) for (let i = 0; i < 6; i++) b((l < 0 ? x0 - .42 : x1 + .02) + i * .085, 3.3, z + .3 + (i % 2) * .05, .085, 3.5, .1, i % 2 ? K.viola : [.12, .07, .4]); b((x0 + x1) / 2, 5.08, z + .3, 3.9, .07, .07, K.oro);
    /* mensola con i libri */
    for (const [y, da, a] of [[3.95, 2.3, 5.4], [2.95, 2.9, 5.8]]) { b((da + a) / 2, y, z + .36, a - da, .08, .5, K.legno2); let x = da + .12; while (x < a - .2) { const w = .08 + rn() * .1, h = .42 + rn() * .3, c = [K.blu2, K.corallo, K.crema, K.pesca, K.viola, K.lime, K.blu, K.grigio][floor(rn() * 8)]; if (rn() > .16) { b(x + w / 2, y + .04 + h / 2, z + .34, w * .94, h, .34, c); if (rn() > .5) b(x + w / 2, y + .04 + h * .72, z + .515, w * .6, .05, .01, K.crema); } else x += .14; x += w; } }
    /* quadro con l'infinito, orologio, filo di luci */
    b(1.95, 4.95, z + .15, 1.7, .95, .06, K.nero); b(1.95, 4.95, z + .14, 1.8, 1.05, .04, K.crema); for (let i = 0; i < 40; i++) { const a = i / 40 * 2 * PI, d = 1 + sin(a) ** 2; b(1.95 + .62 * cos(a) / d, 4.95 + .72 * sin(a) * cos(a) / d, z + .2, .07, .07, .04, i % 9 ? K.lime : K.corallo, .9); }
    b(-.1, 5.1, z + .15, .7, .7, .05, K.crema); for (let i = 0; i < 12; i++) { const a = i / 12 * 2 * PI; b(-.1 + cos(a) * .27, 5.1 + sin(a) * .27, z + .19, .045, .045, .03, K.notte); } b(-.1, 5.18, z + .21, .045, .2, .02, K.notte, 0, 1, [-.1, 5.1, z + .21, -.12]); b(-.1, 5.2, z + .22, .025, .24, .02, K.corallo, .4, 1, [-.1, 5.1, z + .22, -1.05]);
    for (let i = 0; i < 34; i++) { const k = i / 33, y = 5.75 - .42 * abs(sin(k * PI * 3)); b(-6 + k * 12, y, z + .22, .03, .05, .03, K.notte); b(-6 + k * 12, y - .07, z + .22, .075, .09, .075, i % 4 === 1 ? K.lime : i % 4 === 3 ? K.corallo : [1, .55, .25], 2.4, i % 5 ? 0 : 6, [0, 0, 0, .35]); }
    for (const [x, y, c] of [[2.05, 2.62, K.lime], [2.32, 2.5, K.pesca], [2.1, 2.3, K.crema]]) b(x, y, z + .14, .2, .2, .02, c, .1);
    /* tappeto e sedia */
    for (let i = 0; i < 9; i++) b(0, .05, 1.9 + i * .3, 5.4 - (i === 0 || i === 8 ? .3 : 0), .06, .3, i % 3 === 1 ? K.pesca : i % 3 ? K.viola : K.corallo); b(1.9, .75, 3.35, 1.25, .16, 1.15, K.blu2); b(1.98, 1.5, 3.95, 1.2, 1.25, .16, K.blu2); b(1.98, 2.02, 3.86, .8, .2, .08, K.lime, .1); b(1.9, .4, 3.35, .12, .6, .12, K.grigio); for (const [x, y] of [[-.4, 0], [.4, 0], [0, -.4], [0, .4]]) b(1.9 + x, .12, 3.35 + y, x ? .5 : .1, .08, y ? .5 : .1, K.grigio);
    return fatto();
  },
  luna() { const { pix, fatto } = banco(5); pix(['.###.', '#####', '#####', '#####', '.###.'], -4.35, 4.0, -7.5, .13, .1, { '#': [[1, .82, .62], 2.4] }); return fatto(); },
  /* La casa vista da fuori: mattoni, finestre dei vicini, insegna, balcone, condizionatori, tetto */
  facciata() {
    const { b, pix, rn, fatto } = banco(91), z = -1.6;
    for (let j = 0; j < 26; j++) for (let i = 0; i < 38; i++) { const x = -9 + i * .48 + (j % 2) * .24, y = .15 + j * .25; if (rn() > .52 && !(x > -5.5 && x < -1.4 && y > 1.8 && y < 4.9)) b(x, y, z, .42, .19, .05 + rn() * .05, rn() > .86 ? K.pesca : rn() > .5 ? K.viola : [.13, .11, .42]); }
    const fin = (x, y, w, h, c, e, fatti) => { b(x, y, z - .02, w, h, .06, c, e); for (const l of [-1, 0, 1]) b(x + l * w / 2, y, z - .08, .09, h + .12, .14, K.crema); for (const l of [-1, 0, 1]) b(x, y + l * h / 2, z - .08, w + .12, .09, .14, K.crema); b(x, y - h / 2 - .1, z - .16, w + .4, .09, .32, K.crema); fatti?.(x, y, w, h); };
    const tenda = (x, y, w, h) => { for (const l of [-1, 1]) for (let i = 0; i < 3; i++) b(x + l * (w / 2 - .08 - i * .1), y, z - .055, .09, h, .03, i % 2 ? K.corallo : K.pesca); }, fiori = (x, y, w, h) => { b(x, y - h / 2 + .02, z - .34, w, .18, .22, K.legno2); for (let i = 0; i < 12; i++) b(x - w / 2 + .1 + i * (w - .2) / 11, y - h / 2 + .2 + rn() * .12, z - .34 + (rn() - .5) * .14, .13, .13, .13, [K.lime, K.bosco, K.corallo, K.crema][floor(rn() * 4)], .05); };
    const sagoma = (x, y, w, h) => pix(['..##..', '.####.', '.####.', '..##..', '.####.', '######', '######'], x - .3, y - h / 2, z - .06, .13, .03, { '#': [K.notte, 0] });
    fin(-7.4, 3.3, 1.7, 2.1, [1, .55, .24], 1.5, (...a) => { tenda(...a); fiori(...a); }); fin(.9, 3.3, 1.9, 2.1, [1, .62, .3], 1.7, (...a) => { sagoma(...a); fiori(...a); }); fin(4.3, 3.3, 1.7, 2.1, [.3, .45, 1], 1.5, tenda); fin(7.4, 3.3, 1.5, 2.1, [1, .5, .2], 1.2, fiori);
    fin(-7.4, .75, 1.7, 1.2, [.35, .5, 1], 1.1); fin(1.2, .75, 1.7, 1.2, [1, .6, .3], 1.4, tenda); fin(6.9, .75, 1.6, 1.2, [1, .45, .2], 1);
    /* portone, lampioncini, insegna */
    b(-3.45, .72, z - .05, 1.2, 1.44, .12, K.legno); b(-3.45, 1.5, z - .2, 1.7, .1, .6, K.corallo); for (let i = 0; i < 9; i++) b(-4.2 + i * .19, 1.42, z - .48, .12, .16, .05, i % 2 ? K.crema : K.corallo); b(-3.05, .7, z - .13, .07, .16, .05, K.oro, 1); for (const l of [-1, 1]) b(-3.45 + l * .95, 1.25, z - .16, .16, .24, .16, [1, .6, .3], 4);
    for (let i = 0; i < 44; i++) { const a = i / 44 * 2 * PI, d = 1 + sin(a) ** 2; b(-3.45 + 1.05 * cos(a) / d, 5.55 + 1.25 * sin(a) * cos(a) / d, z - .24, .12, .12, .1, i % 11 ? K.lime : K.corallo, 3.4, i % 13 ? 0 : 6, [0, 0, 0, .9]); } for (const l of [-1, 1]) b(-3.45 + l * .7, 5.55, z - .1, .06, .06, .3, K.grigio);
    /* condizionatori con la ventola, tubo, cavi, scala antincendio */
    for (const [x, y] of [[-5.75, 2.35], [2.6, 2.3], [5.85, 4.75]]) { b(x, y, z - .24, .8, .62, .44, K.crema); b(x - .06, y, z - .47, .54, .54, .02, K.notte); for (let i = 0; i < 4; i++) { const a = i / 4 * 2 * PI; b(x - .06 + cos(a) * .12, y + sin(a) * .12, z - .49, .2, .07, .02, K.grigio, 0, 1, [x - .06, y, z - .49, 11]); } b(x + .32, y + .22, z - .47, .05, .05, .02, K.lime, 3, 6, [0, 0, 0, 1.4]); }
    for (let i = 0; i < 26; i++) b(-6.15, .12 + i * .25, z - .1, .13, .22, .13, i % 6 ? K.grigio : K.oro); for (let i = 0; i < 40; i++) { const k = i / 39; b(-9 + k * 18, 5.15 - .5 * sin(k * PI * 4) ** 2, z - .4, .47, .025, .025, K.notte); }
    for (const y of [1.95, 4.55]) { b(8.7, y, z - .5, 2, .07, .9, K.grigio); for (let i = 0; i < 9; i++) b(7.8 + i * .22, y + .3, z - .92, .035, .6, .035, K.grigio); b(8.7, y + .6, z - .92, 2, .05, .05, K.corallo); } for (let i = 0; i < 12; i++) b(7.9 + i * .1, 2.05 + i * .21, z - .7, .3, .04, .3, K.grigio);
    /* panni stesi, gatto sul cornicione, tetto con camino, parabola e antenna */
    b(2.6, 1.9, z - .6, 3.4, .025, .025, K.crema); for (let i = 0; i < 6; i++) b(1.2 + i * .56, 1.62, z - .6, .4, .5, .04, [K.corallo, K.crema, K.lime, K.blu2, K.pesca, K.viola][i], .04, 2, [1.2 + i * .56, 1.9, z - .6, .06], .3);
    b(0, 6.48, z + .1, 18.4, .2, .8, K.crema); b(0, 6.32, z - .16, 18.2, .1, .3, K.viola); for (let i = 0; i < 46; i++) b(-9 + i * .4, 6.2, z - .1, .16, .14, .2, K.crema); b(-7.6, 6.95, -.6, .8, .9, .8, K.corallo); b(-7.6, 7.42, -.6, .95, .12, .95, K.crema); for (let i = 0; i < 9; i++) b(-7.6 + (rn() - .5) * .2, 7.55, -.6, .17, .17, .17, K.crema, .1, 3, [.35, 1.5, 0, .3], i / 9);
    b(-.4, 7.3, -.9, .07, 1.5, .07, K.grigio); for (let i = 0; i < 4; i++) b(-.4, 7.3 + i * .22, -.9, 1.2 - i * .22, .05, .05, K.grigio); b(-.4, 8.12, -.9, .12, .12, .12, [1, .1, .04], 4, 6, [0, 0, 0, 1]); pix(['.###.', '#####', '##W##', '#####', '.###.'], 2.2, 6.7, -1.2, .16, .1, { '#': [K.crema, 0], W: [K.corallo, 1, -.12] });
    pix(['#.#...', '###..#', '###..#', '#####.', '.###..', '.#.#..'], 5, 6.58, z - .1, .1, .1, { '#': [K.notte, 0] }); return fatto();
  },
  /* I vetri della finestra, che vanno in frantumi */
  vetri() { const { b, rn, fatto } = banco(3); for (let i = 0; i < 28; i++) for (let j = 0; j < 26; j++) b(-4.85 + i * .1 + .05, 2.1 + j * .1 + .05, -1.42, .096, .096, .035, rn() > .8 ? K.lime : rn() > .5 ? [.5, .6, 1] : K.crema, .16 + rn() * .5); return fatto(); },
  gatto() {
    const { b, pix, fatto } = banco(5), k = .1, P = [K.pesca], C = [K.crema], S = [[.62, .2, .08]], N = [K.nero], L = [K.lime, 2.4], R = [K.corallo, .3];
    pix(['P....P', 'PP..PP'], 0, 1.12, .12, k, .12, { P }); pix(['PPSSPP', 'PPPPPP', 'PLPPLP', 'CCRRCC', '.CCCC.'], 0, .62, .1, k, .42, { P, S, C, R: C, L: P }); pix(['L..L'], 0, .82, .32, k, .04, { L }); pix(['RR'], 0, .72, .33, k * .6, .05, { R });
    pix(['.PPPP.', 'PPCCPP', 'SPCCPS', 'PPCCPP', 'SPCCPS', 'PPPPPP'], 0, 0, 0, k * 1.05, .46, { P, C, S }); for (const x of [-.18, .18]) b(x, .06, .32, .16, .12, .2, K.crema);
    for (let i = 0; i < 9; i++) b(.34 + i * .075, .12 + (i > 4 ? (i - 4) * .085 : 0), -.12, .1, .1, .1, i > 6 ? K.crema : i % 2 ? K.pesca : S[0], 0, 2, [.3, .1, -.12, .16 + i * .012], .1); return fatto();
  },
  /* Il treno di notte: tu, lontano dal PC */
  treno() {
    const { b, rn, fatto } = banco(17), z = -1.7, X = 2.5, y0 = 1, y1 = 3.15; b(0, -.06, .6, 14, .12, 6, K.notte); b(0, y0 / 2, z, 14, y0, .3, K.blu); b(0, (y1 + 4.6) / 2, z, 14, 4.6 - y1, .3, K.blu); for (const l of [-1, 1]) { b(l * (X + .55), 2.05, z, 1.1, 2.3, .3, K.blu); for (const [i, j] of [[0, 0], [1, 0], [0, 1]]) for (const v of [y0 + .1 + j * .1, y1 - .1 - j * .1]) b(l * (X - .05 - i * .1), v, z, .1, .1, .3, K.blu); b(l * (X + 3.9), 2.05, z, 1.2, 2.3, .3, K.blu); }
    for (const y of [y0 - .04, y1 + .04]) b(0, y, z + .1, X * 2 + .1, .08, .26, K.crema); for (const l of [-1, 1]) b(l * (X + .04), (y0 + y1) / 2, z + .1, .08, y1 - y0, .26, K.crema); b(0, .86, z + .2, 14, .05, .06, K.lime, 1.6); b(0, y1 + .5, z + .2, 14, .08, .06, K.corallo, .5);
    /* tavolino, caffè, biglietto */
    b(0, .72, -.95, 2.1, .08, 1.15, K.legno2); b(0, .36, -1.4, .14, .7, .14, K.grigio); b(-.62, .9, -.85, .24, .28, .24, K.crema); b(-.62, .92, -.85, .25, .12, .25, K.corallo); b(-.62, 1.055, -.85, .28, .04, .28, K.notte); for (let i = 0; i < 6; i++) b(-.62, 1.1, -.85 + (rn() - .5) * .1, .05, .05, .05, K.crema, .14, 3, [0, .55, 0, .25], i / 6); b(.35, .77, -.7, .5, .015, .24, K.lime, .25); b(.35, .78, -.7, .3, .015, .04, K.notte);
    /* sedili */
    for (const l of [-1, 1]) { b(l * 2.75, .55, -.55, 1.5, .24, 1.6, K.viola); b(l * 3.45, 1.5, -.55, .34, 1.9, 1.6, K.viola); b(l * 3.25, 2.25, -.55, .2, .42, 1.2, K.crema); b(l * 3.42, 1.55, .3, .4, 1.6, .08, K.grigio); b(l * 2.75, .95, .24, 1.3, .09, .12, K.legno); for (let i = 0; i < 4; i++) b(l * 3.26, 1.1 + i * .25, -.55, .04, .05, 1.4, K.pesca, .15); }
    /* luci del soffitto, maniglie */
    for (let i = -3; i < 4; i++) { b(i * 2, 4.35, .1, 1.5, .06, .2, [.62, .7, 1], 2.4); } b(0, 3.95, -.3, 14, .06, .06, K.oro, .2); for (let i = -4; i < 5; i++) { b(i * 1.3 + .4, 3.72, -.3, .05, .42, .05, K.crema, 0, 2, [i * 1.3 + .4, 3.95, -.3, .05], .3); b(i * 1.3 + .4, 3.46, -.3, .24, .07, .07, K.lime, .3, 2, [i * 1.3 + .4, 3.95, -.3, .05], .3); } return fatto();
  },
  /* Dentro il PC: memorie, dissipatore, scheda video con le ventole, cavi */
  dentro() {
    const { b, rn, fatto } = banco(23); for (const [x, z, w, d] of [[0, 1.28, 2.9, .16], [0, -1.28, 2.9, .16], [1.37, 0, .16, 2.4], [-1.37, 0, .16, 2.4]]) b(x, .12, z, w, .24, d, K.grigio); for (let i = 0; i < 26; i++) for (const l of [-1, 1]) { b(-1.25 + i * .1, .27, l * 1.28, .05, .05, .07, K.oro, .5); b(l * 1.37, .27, -1.2 + i * .096, .07, .05, .05, K.oro, .5); }
    for (let r = 0; r < 4; r++) { const x = 2.5 + r * .52; b(x, .1, -.2, .3, .2, 4.5, K.nero); b(x, .85, -.2, .09, 1.3, 4.2, r % 2 ? K.blu2 : K.blu); b(x, 1.56, -.2, .15, .14, 4.2, K.crema); for (let i = 0; i < 14; i++) b(x, 1.66, -2.15 + i * .3, .13, .07, .26, i % 5 === r ? K.corallo : K.lime, 1.9, i % 5 === r ? 6 : 0, [0, 0, 0, 1.4]); for (let i = 0; i < 8; i++) b(x - .07, .8, -1.9 + i * .49, .05, .62, .34, K.nero); for (const z of [-2.42, 2.02]) b(x, .5, z, .26, .8, .2, K.crema); }
    /* dissipatore a lamelle con i tubi di rame */
    for (let i = 0; i < 20; i++) b(-3.6, .5 + i * .115, -.6, 1.7, .045, 2.6, K.grigio); for (let i = 0; i < 4; i++) { b(-4.1 + i * .33, 1.6, .75, .1, 2.6, .1, K.oro, .12); b(-4.1 + i * .33, 1.6, -1.95, .1, 2.6, .1, K.oro, .12); } b(-3.6, 2.9, -.6, 1.75, .1, 2.65, K.nero); for (let i = 0; i < 24; i++) { const a = i / 24 * 2 * PI, d = 1 + sin(a) ** 2; b(-3.6 + .5 * cos(a) / d, 2.97, -.6 + .7 * sin(a) * cos(a) / d, .08, .05, .08, K.lime, 1.6); }
    /* scheda video */
    b(.3, 1.5, -4.2, 6.6, 1.9, .5, K.nero); b(.3, 2.5, -4.1, 6.6, .08, .72, K.crema); b(.3, 2.4, -3.93, 6.2, .06, .05, K.lime, 2.2); b(.3, .55, -3.93, 6.2, .05, .05, K.corallo, 1.6);
    for (const x of [-1.8, .3, 2.4]) { for (let i = 0; i < 22; i++) { const a = i / 22 * 2 * PI; b(x + cos(a) * .82, 1.5 + sin(a) * .82, -3.9, .16, .16, .1, i % 11 ? K.grigio : K.lime, i % 11 ? 0 : 1.5); } for (let i = 0; i < 9; i++) { const a = i / 9 * 2 * PI; for (const r of [.26, .42, .58]) b(x + cos(a + r * .5) * r, 1.5 + sin(a + r * .5) * r, -3.88, .19, .13, .04, K.blu2, 0, 1, [x, 1.5, -3.88, 6]); } b(x, 1.5, -3.85, .3, .3, .08, K.nero); b(x, 1.5, -3.8, .12, .12, .04, K.lime, 1.4); }
    /* cavi e viti */
    const cavo = (p, c) => { for (let i = 0; i < 30; i++) { const k = i / 29, u = 1 - k, q = [0, 1, 2].map(j => u * u * u * p[0][j] + 3 * u * u * k * p[1][j] + 3 * u * k * k * p[2][j] + k * k * k * p[3][j]); b(...q, .13, .13, .19, i % 6 === 2 ? K.crema : c); } }; cavo([[5.4, .3, 3], [4.2, 3.4, 2.4], [-1, 2.6, 3.8], [-2, .3, 2.6]], K.corallo); cavo([[5.6, .3, 2.6], [4.6, 2.9, 1.8], [2, 2.2, 4.4], [.6, .25, 3.1]], K.blu2); cavo([[-6, 1, 2.8], [-4, 2.4, 3.4], [-3.4, 1.9, 2.6], [-2.6, .3, 1.9]], K.pesca);
    for (let i = 0; i < 30; i++) b(-7 + i * .5, 2.4, -6.2, .2, 5.4, .14, K.blu); b(0, 4.6, -6, 15, .1, .1, K.blu2, 2.2); for (let i = 0; i < 16; i++) b((rn() - .5) * 9, .14, 2.4 + rn() * 1.8, .16, .2, .16, rn() > .5 ? K.grigio : K.oro); return fatto();
  },
  /* La torre con il server in cima */
  torre() {
    const { b, fatto } = banco(29); let y = 0; for (const [w, h] of [[2.2, 1.6], [1.9, 1.5], [1.55, 1.4], [1.2, 1]]) { b(0, y + h / 2, 0, w, h, w, K.blu, 0, 20); y += h; b(0, y - .03, 0, w + .1, .06, w + .1, K.crema); for (let i = 0; i < 4; i++) b((i % 2 ? 1 : -1) * w / 2, y + .02, (i > 1 ? 1 : -1) * w / 2, .09, .12, .09, K.corallo, 2, 6, [0, 0, 0, .9]); } b(0, y + .06, 0, 1.7, .12, 1.7, K.grigio); for (let i = 0; i < 28; i++) { const k = i / 7 | 0, u = (i % 7) / 7 - .5, p = [[u, -.5], [.5, u], [-u, .5], [-.5, -u]][k]; b(p[0] * 1.66, y + .15, p[1] * 1.66, .1, .06, .1, K.lime, 2.2); } return fatto();
  },
  numeri() { const { b, fatto } = banco(31), k = .3; ['1', '2', '3'].forEach((n, g) => F57[n].forEach((r, j) => [...r].forEach((c, i) => { if (c === '#') b((g - 1) * 2.75 + (i - 2) * k, (6.5 - j) * k + .1, 0, k * .95, k * .95, k * 1.6, K.lime, .85, 9, [g, 0, 0, 0]); }))); return fatto(); },
  /* Le nove cifre dell'ID: quali cubetti sono accesi lo dice un piccolo disegno */
  cifre() { const { b, fatto } = banco(37); for (let i = 0; i < 58; i++) for (let j = 0; j < 7; j++) b(i - 28.5, 6.5 - j, 0, .92, .92, 1.5, K.lime, 1, 10, [i, j, 0, 0], .2 + .7 * abs(i / 58 - .5)); return fatto(); },
  lucchetto() {
    const { b, pix, fatto } = banco(41), k = .16, L = [K.lime, .3], S = [[.3, .62, .05], .15], N = [K.nero], W = [K.crema, .1]; const r = ['.LLLLLLLLLLLL.', 'LLLLLLLLLLLLLL', 'LSLLLLLLLLLLSL', 'LLLLLNNNNLLLLL', 'LLLLNNNNNNLLLL', 'LLLLNNNNNNLLLL', 'LLLLLNNNNLLLLL', 'LLLLLLNNLLLLLL', 'LLLLLLNNLLLLLL', 'LSLLLNNNNLLLSL', 'LLLLLLLLLLLLLL', '.SSSSSSSSSSSS.']; for (const z of [-1.5, -.5, .5, 1.5]) pix(r, 0, 0, z * k, k, k * .97, { L: abs(z) > 1 ? L : S, S, N: null });
    for (let i = 0; i < 40; i++) { const u = i / 39, s = u < .28 ? [-1, u / .28] : u > .72 ? [1, (1 - u) / .28] : null, a = PI - (u - .28) / .44 * PI, x = s ? s[0] * .72 : .72 * cos(a), y = s ? s[1] * .75 : .75 + .72 * sin(a); for (const [p, q] of [[-.5, -.5], [.5, -.5], [-.5, .5], [.5, .5]]) b(x + (s ? p * k : cos(a) * p * k), 12 * k - .1 + y + (s ? 0 : sin(a) * p * k), q * k, k * .97, k * .97, k * .97, ...W, 5, [0, 0, 0, 1], .5 + u * .4); } return fatto();
  },
  /* Due fumetti a pixel */
  fumetti() {
    const { b, pix, fatto } = banco(43), B = (x, y, w, h, c, e, coda, righe, g) => { const v = [g, 0, 0, 0]; b(x, y, 0, w, h - .3, .34, c, e, 9, v, .1); b(x, y, 0, w - .3, h, .34, c, e, 9, v, .15); b(x + coda * (w / 2 - .45), y - h / 2 - .12, 0, .3, .26, .34, c, e, 9, v, .2); b(x + coda * (w / 2 - .32), y - h / 2 - .32, 0, .16, .18, .34, c, e, 9, v, .25); righe.forEach(([l, col], i) => { let q = x - w / 2 + .3; for (const n of l) { b(q + n / 2, y + (righe.length - 1) * .19 - i * .38, .2, n, .17, .08, col, .3, 9, v, .3 + i * .12); q += n + .13; } }); };
    B(-1.15, 2.5, 3.1, 1.5, K.crema, .55, -1, [[[.7, .4, .9], K.blu2], [[.45, 1, .35], K.blu2], [[.8, .5], K.blu2]], 0); B(1.3, 1.02, 2.9, 1.2, K.lime, .55, 1, [[[.9, .35, .7], K.notte], [[.5, 1.1], K.notte]], 1);
    pix(['.##.##.', '#######', '#######', '.#####.', '..###..', '...#...'], 2.75, 1.75, .3, .11, .16, { '#': [K.corallo, 1] }, { ty: 9, g: [2, 0, 0, 0], q: () => .2 }); for (let i = 0; i < 3; i++) b(-2.3 + i * .3, 1.12, 0, .17, .17, .2, K.crema, 1.2, 6, [0, 0, 0, 1.5], i / 21); return fatto();
  },
  /* Un segnaposto e il filo di sedi */
  spillo() { const { pix, fatto } = banco(47), p = { L: [K.lime, 1], W: [K.crema, 1.6], S: [[.28, .6, .04], .5] }; for (const z of [-1, 0, 1]) pix(['.LLL.', 'LLLLL', 'LLWLL', 'LLLLL', '.LLL.', '.SLS.', '..L..', '..L..'], 0, 0, z * .1, .1, .097, abs(z) ? { ...p, W: z > 0 ? p.W : p.L } : p); return fatto(); },
  barriera() {
    const { b, fatto } = banco(53); for (const l of [-1, 1]) { b(l * .95, .5, 0, .12, 1, .12, K.grigio); b(l * .95, .05, 0, .16, .1, .8, K.grigio); b(l * .95, 1.12, 0, .2, .2, .2, K.corallo, 3.4, 6, [0, 0, 0, 2.97], l > 0 ? 0 : .0714); } for (const y of [.85, .48]) for (let i = 0; i < 12; i++) b(-1.1 + i * .2, y, .08, .2, .22, .08, i % 2 ? K.crema : K.corallo, i % 2 ? .25 : .35); return fatto();
  },
  /* Le casse: i coni si muovono a ogni colpo */
  casse() {
    const { b, fatto } = banco(59); for (const [y, h, r] of [[1.35, 2.7, .72], [3.3, 1.2, .36]]) { b(0, y, -.5, 2, h, 1, K.nero); b(0, y, .02, 1.86, h - .14, .04, K.notte); const q = h > 2 ? [[.9, .72], [2.1, .46]] : [[3.3, .4]]; for (const [cy, R] of q) for (let k = 0; k < 4; k++) { const n = 26 - k * 5, ra = R * (1 - k * .25); for (let i = 0; i < n; i++) { const a = i / n * 2 * PI; b(cos(a) * ra, cy + sin(a) * ra, .1 - k * .04, .15, .15, .12, k === 0 ? K.lime : k === 3 ? K.crema : k === 1 ? K.blu2 : K.grigio, k === 0 ? 1.8 : 0, 4, [0, 0, 0, k ? .1 + k * .13 : 0]); } } } for (const x of [-.9, .9]) for (const y of [.12, 2.58, 2.82, 3.78]) b(x, y, .05, .1, .1, .06, K.oro, .4); return fatto();
  },
  /* Cartella e fogli in volo */
  file() {
    const { b, rn, fatto } = banco(61); b(0, 1, -.42, 3.2, 2, .14, K.oro); b(-.95, 2.1, -.42, 1.1, .3, .14, K.oro); b(0, .82, .42, 3.3, 1.62, .12, [1, .62, .16], .12); b(0, .08, 0, 3.2, .14, .9, K.oro); b(0, .82, .5, .9, .16, .04, K.crema, .4);
    for (let i = 0; i < 15; i++) { const x = (i % 5 - 2) * .52, z = -.28 + (i / 5 | 0) * .22, a = rn() * PI, g = [-7 + rn() * 3 + (i % 3) * 5, 1 + rn() * 5, 3 + rn() * 3, 1 + rn() * 1.8], q = i / 15; b(x, 1.35 + (i % 3) * .12, z, .5, .72, .03, i % 4 === 1 ? K.lime : i % 4 === 3 ? K.pesca : K.crema, .42, 7, g, q); }
    return fatto();
  },
  matita() { const { b, fatto } = banco(67); const c = (y, w, h, col, e = 0) => b(0, y, 0, w, h, w, col, e, 0, [0, 0, 0, 0], .1); c(.08, .08, .16, K.notte); c(.2, .18, .14, K.pesca); c(.33, .28, .14, K.pesca); c(1.25, .36, 1.7, K.lime, .5); c(1.25, .12, 1.72, K.crema, .2); c(2.17, .38, .16, K.crema); c(2.4, .34, .32, K.corallo, .4); return fatto(); },
  gamepad() {
    const { b, pix, fatto } = banco(71), k = .17, B = [K.crema, .06], D = [K.blu2, .05]; for (const z of [-1, 0, 1]) pix(['...BBBB......BBBB...', '.BBBBBBBBBBBBBBBBBB.', 'BBBBBBBBBBBBBBBBBBBB', 'BBBBBBBBDDDDBBBBBBBB', 'BBBBBBBBDDDDBBBBBBBB', 'BBBBBBBBBBBBBBBBBBBB', 'BBBBBB........BBBBBB', 'BBBBB..........BBBBB', 'BBBB............BBBB', '.BB..............BB.'], 0, 0, z * k * .95, k, k * .95, { B: z ? B : [K.grigio], D });
    const Z = k * 1.55; for (const [x, y, c] of [[1.16, 1.18, K.lime], [1.42, .92, K.corallo], [.9, .92, K.blu2], [1.16, .68, K.pesca]]) b(x, y, Z, .22, .22, .16, c, 1.6, 4, [0, 0, 0, -.06]); for (const [x, y, w, h] of [[-1.16, .93, .62, .2], [-1.16, .93, .2, .62]]) b(x, y, Z, w, h, .14, K.notte); for (const x of [-.5, .5]) { b(x, .62, Z, .42, .42, .08, K.notte); b(x, .62, Z + .12, .1, .1, .2, K.grigio, 0, 2, [x, .4, 0, .25]); b(x, .62, Z + .24, .3, .3, .1, K.viola, 0, 2, [x, .4, 0, .25]); } b(0, 1.08, Z, .16, .16, .08, K.lime, 2.4, 6, [0, 0, 0, 1.49]); return fatto();
  },
  /* La testa del segnale, con la scia */
  cometa() { const { b, rn, fatto } = banco(73); b(0, 0, 0, .15, .15, .15, [.85, 1, .5], 5); for (let i = 0; i < 6; i++) b((rn() - .5) * .2, (rn() - .5) * .2, .1 + rn() * .1, .09, .09, .09, K.lime, 3); for (let i = 0; i < 150; i++) { const a = rn() * 2 * PI, r = .03 + rn() * rn() * .24; b(cos(a) * r, sin(a) * r, 0, .07 * (.4 + rn()), .07 * (.4 + rn()), .13, rn() > .85 ? K.corallo : rn() > .7 ? K.crema : K.lime, 2.2, 12, [0, 0, 3.4, 2.3], i / 150); } return fatto(); },
};

/* ---------- Tunnel cifrato: cubetti con 0 e 1 che scorrono intorno alla cinepresa ---------- */
const TUN_V = `${H1}
attribute vec4 a;uniform float uT,uZ,uAp;varying vec3 vL,vN,vC;varying float vZ,vI;void main(){float L=26.,an=a.x*6.2831853,z=-mod(a.y*L-uZ,L);float an2=(floor(a.x*30.)+.5)/30.*6.2831853+z*.05+uT*.1*(a.w>.5?1.:-1.),R=1.75+a.z*.55+uAp*4.;vec3 p=vec3(cos(an2)*R,sin(an2)*R,floor(z/.34)*.34);mat3 M=mat3(-sin(an2),cos(an2),0.,cos(an2),sin(an2),0.,0.,0.,1.);
  float k=h1(vec2(a.w*91.,floor(uT*(5.+a.z*9.)+a.x*50.)));vI=step(.5,k);vec3 c=k>.93?vec3(1.,1.,1.):k>.62?vec3(.55,.93,.08):k>.5?vec3(1.,.2,.08):vec3(.08,.14,1.);vC=c*(.5+1.4*a.w);vL=position;vN=normalize(M*normal);vZ=-z;gl_Position=projectionMatrix*viewMatrix*modelMatrix*vec4(p+M*(position*vec3(.3,.3,.3)*(.75+.3*a.w)),1.);}`;
const TUN_F = 'varying vec3 vL,vN,vC;varying float vZ,vI;uniform float uLum;void main(){vec3 a=abs(vL);vec2 p=a.x>.499?vL.zy:a.y>.499?vL.xz:vL.xy;vec2 q=abs(p);float ring=step(q.x,.27)*step(q.y,.36)-step(q.x,.13)*step(q.y,.21),uno=step(q.x,.08)*step(q.y,.36);float g=mix(ring,uno,vI),bo=smoothstep(.42,.5,max(q.x,q.y));vec3 c=vC*(g*1.5+bo*.28+.05)*uLum;c=mix(vec3(.004,.006,.05),c,exp(-pow(vZ*.075,2.)));gl_FragColor=vec4(c,1.);}';

export function creaPlastici({ scena, palco, mobile }) {
  const P = palco.pav, luci = Object.fromEntries(['uKey', 'uKeyC', 'uCielo', 'uNebC', 'uNeb', 'uPri', 'uPriC', 'uSC', 'uSX', 'uSY', 'uSh', 'uSg', 'tS0', 'tS1', 'uT'].map(k => [k, P[k]])), V3 = THREE.Vector3;
  const cubo = new THREE.BoxGeometry(1, 1, 1), base = () => { const g = new THREE.InstancedBufferGeometry(); g.setAttribute('position', cubo.attributes.position); g.setAttribute('normal', cubo.attributes.normal); g.setIndex(cubo.index); return g; };
  const nulla = new THREE.DataTexture(new Uint8Array(4), 1, 1), geo = {}, M = [];
  const geometria = k => geo[k] ??= (() => { const d = SET[k](), g = base(), a = (n, v, i) => g.setAttribute(n, new THREE.InstancedBufferAttribute(new Float32Array(v), i)); a('iP', d.P, 3); a('iS', d.S, 3); a('iC', d.C, 4); a('iG', d.G, 4); a('iR', d.R, 2); g.instanceCount = d.R.length / 2; return g; })();
  /* le copie si riusano: ogni fotogramma dice quali oggetti servono e dove */
  function copia(k) { let m = M.find(m => m.k === k && !m.uso); if (!m) { const U = { ...luci, uForma: { value: 1 }, uScop: { value: 0 }, uBatt: { value: 0 }, uAlza: { value: 0 }, uVolo: { value: 0 }, uScala: { value: 1 }, uTerra: { value: 0 }, uOrig: { value: new V3() }, uGruppi: { value: new V3(1, 1, 1) }, tCif: { value: nulla } }; const o = new THREE.Mesh(geometria(k), new THREE.ShaderMaterial({ uniforms: U, vertexShader: VERT, fragmentShader: FRAG })); o.frustumCulled = false; o.renderOrder = 0; scena.add(o); m = { k, o, U }; M.push(m); } m.uso = true; return m; }
  let sd = 9; const rn = () => (sd = (sd * 16807) % 2147483647) / 2147483647, NT = mobile ? 1500 : 3400, gt = base(), at = new Float32Array(NT * 4).map(rn); gt.setAttribute('a', new THREE.InstancedBufferAttribute(at, 4)); gt.instanceCount = NT; const UT = { uT: P.uT, uZ: { value: 0 }, uAp: { value: 0 }, uLum: { value: 1 } }, tun = new THREE.Mesh(gt, new THREE.ShaderMaterial({ uniforms: UT, vertexShader: TUN_V, fragmentShader: TUN_F })); tun.frustumCulled = false; tun.visible = false; scena.add(tun);
  return {
    nomi: Object.keys(SET), scalda() { for (const k in SET) copia(k); },
    metti(lista, tubo, tCif) {
      for (const m of M) { m.uso = false; m.o.visible = false; }
      for (const s of lista) { const { o, U } = copia(s.k), sc = s.s ?? 1; o.visible = true; o.position.set(...(s.p || [0, 0, 0])); o.rotation.set(s.rx || 0, s.ry || 0, s.rz || 0); o.scale.setScalar(sc); U.uScala.value = sc; U.uForma.value = s.forma ?? 1; U.uScop.value = s.scop || 0; U.uBatt.value = s.batt || 0; U.uAlza.value = s.alza || 0; U.uVolo.value = s.volo ?? 1; U.uTerra.value = s.terra ?? 0; U.uOrig.value.set(...(s.orig || [0, 0, 0])); U.uGruppi.value.set(...(s.gruppi || [1, 1, 1])); U.tCif.value = tCif; }
      tun.visible = !!tubo; if (tubo) { tun.position.set(...tubo.p); UT.uZ.value = tubo.z; UT.uAp.value = tubo.ap || 0; UT.uLum.value = tubo.lum ?? 1; }
    },
  };
}
