// Il palco dello spot: un pavimento di migliaia di cubetti che si muovono, lo sciame di pixel
// che viaggia tra i dispositivi, il pulviscolo e la "cinepresa" (messa a fuoco, bagliori, grana).
import * as THREE from 'three';

export const H1 = 'float h1(vec2 p){vec3 q=fract(vec3(p.xyx)*.1031);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}';
const VQ = 'varying vec2 vU;void main(){vU=uv;gl_Position=vec4(position.xy,0.,1.);}';
const camQ = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);
export const quadro = (uniforms, fragmentShader, extra = {}) => {
  const s = new THREE.Scene(), m = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.ShaderMaterial({ uniforms, vertexShader: VQ, fragmentShader, depthTest: false, depthWrite: false, ...extra }));
  m.frustumCulled = false; s.add(m); return { s, U: uniforms, disegna(ren, rt) { ren.setRenderTarget(rt); ren.render(s, camQ); } };
};
const u = v => ({ value: v }), V2 = THREE.Vector2, V3 = THREE.Vector3, V4 = THREE.Vector4;
export const FX = 256, FZ = 128; // misura in cubetti del disegno in rilievo

/* ---------- Pavimento: prima si calcola altezza e luce di ogni cubetto, poi si disegnano ---------- */
const CAMPO = `precision highp float;precision highp sampler2D;${H1}
uniform vec2 uN,uOff;uniform float uC,uT,uMare,uSemi,uRilE,uEq,uTutto;uniform float uB[8];uniform vec4 uOnda[4],uRil,uVia[3],uViaP[3],uPiede[4],uMuro;uniform vec3 uOndaC[4],uRilC,uViaC[3],uSemiC,uTuttoC;uniform float uPiedeH[4],uPiazza,uScheda;uniform vec4 uCitta;uniform sampler2D tRA,tRB;
/* un'auto: fari bianchi davanti, luci rosse dietro */
vec3 auto1(float s,float c,float id){if(c!=1.&&c!=5.)return vec3(0.);float v=c<3.?1.:-1.,z=h1(vec2(id,c)),p=fract((s+v*uT*(13.+9.*z))/38.+z*3.)*38.;p=v>0.?p:38.-p;return vec3(1.,.86,.62)*2.2*smoothstep(0.,.8,p)*smoothstep(2.6,1.6,p)+vec3(1.,.07,.03)*2.*smoothstep(3.6,4.2,p)*smoothstep(6.,5.,p);}
void main(){
  vec2 id=gl_FragCoord.xy-.5,cel=id-(uN-1.)*.5+uOff,w=cel*uC;float r=h1(cel),r2=h1(cel.yx+17.3),h=0.;vec3 e=vec3(0.);
  float n=sin(w.x*.9+uT*.5+sin(w.y*.7-uT*.3)*1.3)*.5+sin(w.y*1.3-uT*.4+w.x*.35)*.5;h+=uMare*(n*.11+(r-.5)*.09+step(.965,r2)*.13);
  e+=uSemiC*step(.991,r2)*(.55+.45*sin(uT*2.+r*40.))*uSemi;
  vec2 ci=floor(cel);
  /* la città: isolati di 22 cubetti, strade di 7; i palazzi crescono dal pavimento uno per uno */
  if(uCitta.x>.001){float lib=smoothstep(uPiazza,uPiazza+1.1,length(w-uCitta.zw)),K=uCitta.x*lib;vec2 g=ci+3.,b=floor(g/22.),f=g-b*22.;float hb=h1(b*1.7+3.1);h*=1.-K;e*=1.-K;
    if(f.x>=7.&&f.y>=7.){vec2 l=f-7.;float due=step(.3,hb);vec2 s=due*step(7.5,l),q=l-s*8.;float la=due>.5?7.:15.,hh=h1(b*3.3+s*11.7+.7),bo=min(min(q.x,q.y),min(la-1.-q.x,la-1.-q.y)),k=smoothstep(hh*.5,hh*.5+.5,uCitta.x)*lib,H=(.32+3.1*hh*hh*hh+.75*hb)*uCitta.y;
      if(due>.5&&(l.x==7.||l.y==7.))H=.03;else{if(bo<1.&&hh>.5)H*=.74;if(bo<2.&&hh>.8)H*=.84;H+=step(.84,r)*step(1.,bo)*.1;if(hh>.66&&q==vec2(3.)){H+=.6*uCitta.y;e+=vec3(1.,.1,.04)*2.4*k*step(.45,fract(uT*.7+hh*9.));}if(hh>.44&&hh<.52&&bo<1.)e+=vec3(.55,.93,.08)*.75*k;if(hh<.12&&bo>=1.)e+=vec3(.5,.62,1.)*.22*k*step(.5,r2);}h+=H*k;}
    else{bool sx=f.x<7.,sz=f.y<7.;if(sx&&!sz&&f.x==3.&&mod(ci.y,6.)<3.||sz&&!sx&&f.y==3.&&mod(ci.x,6.)<3.)e+=vec3(.3,.36,.95)*.4*K;if(sx)e+=auto1(ci.y,f.x,b.x)*K;if(sz)e+=auto1(ci.x,f.y,b.y+40.)*K;
      if(sx&&!sz&&(f.x==0.||f.x==6.)&&f.y==14.||sz&&!sx&&(f.y==0.||f.y==6.)&&f.x==14.){h+=.4*min(1.,uCitta.y)*K;e+=vec3(1.,.47,.17)*.9*K;}}}
  /* la scheda madre: piste con gli impulsi, chip con i piedini, condensatori */
  if(uScheda>.001){float K=uScheda,R0=smoothstep(1.25,1.45,length(w));h*=1.-K;e*=1.-K;float s1=h1(vec2(floor(ci.x/26.),ci.y)),s2=h1(vec2(ci.x+99.,floor(ci.y/22.))),p1=step(mod(ci.y,4.),.5)*step(.4,s1),p2=step(mod(ci.x,4.),.5)*step(.58,s2);
    float f1=pow(fract(ci.x/52.*(s1>.7?1.:-1.)-uT*(.22+s1*.4)+s1*7.),16.),f2=pow(fract(ci.y/44.*(s2>.8?1.:-1.)-uT*(.22+s2*.4)+s2*7.),16.);vec3 pe=vec3(.05,.1,.95)*.42*max(p1,p2)+vec3(.55,.93,.08)*2.6*(p1*f1+p2*f2);float hs=.02+.035*max(p1,p2);
    vec2 b=floor(ci/30.),f=ci-b*30.;float hb=h1(b+7.);if(hb>.4){float m=5.+floor(fract(hb*7.)*5.);vec2 d=min(f-m,29.-m-f);float bo=min(d.x,d.y);if(bo>=0.){hs=.34;pe=vec3(0.);if(bo<1.){hs=.12;pe=vec3(1.,.5,.2)*.5*step(.5,mod(f.x+f.y,2.));}else if(d==vec2(2.))pe=vec3(.9,.95,1.)*.8;}}
    vec2 b2=floor(ci/9.),g2=mod(ci,9.);float hc=h1(b2*1.3+50.);if(hc>.84&&g2.x<3.&&g2.y<3.&&hs<.3){hs=.3+.35*fract(hc*13.);pe=g2==vec2(1.)?vec3(1.,.14,.06)*.9*step(.5,fract(uT*.8+hc*5.)):vec3(0.);}
    h+=hs*K*R0;e+=pe*K*R0;}
  for(int i=0;i<4;i++){if(uOnda[i].w<.001)continue;float d=length(w-uOnda[i].xy)-uOnda[i].z;float a=exp(-d*d*2.6),s=d<0.?exp(d*1.1):0.;h+=(a*.42+s*.05*sin(d*7.))*uOnda[i].w;e+=uOndaC[i]*(a*(.35+1.3*step(.45,r))+s*.5*step(.72,r2))*uOnda[i].w;}
  ivec2 px=ivec2(cel-uRil.xy+vec2(${FX / 2}.,${FZ / 2}.));if(px.x>=0&&px.x<${FX}&&px.y>=0&&px.y<${FZ}){vec2 a=texelFetch(tRA,px,0).rg,b=texelFetch(tRB,px,0).rg;float k=smoothstep(r*.5,r*.5+.5,uRil.z);vec2 v=mix(a,b,k);h+=v.r*uRil.w*(1.+.18*(r-.5));e+=mix(uRilC*v.r,vec3(.04,.1,1.),v.g)*uRilE*(.8+.3*r);}
  for(int i=0;i<3;i++){if(uViaP[i].z<.001)continue;vec2 a=uVia[i].xy,b=uVia[i].zw,ab=b-a;float L=length(ab);vec2 d=ab/L,q=w-a;float s=dot(q,d)/L,c=abs(dot(q,vec2(-d.y,d.x)));float in1=step(c,uViaP[i].z)*step(uViaP[i].x,s)*step(s,uViaP[i].y);
    float te=exp(-abs(s-uViaP[i].y)*L*2.2)*step(c,uViaP[i].z*2.2)*step(s,uViaP[i].y+.01)*step(uViaP[i].y,.999);float fl=pow(.5+.5*sin(s*L*3.4-uT*13.),8.);h+=in1*uViaP[i].w*(1.+.35*fl+.3*(r-.5));e+=uViaC[i]*(in1*(.32+1.25*fl*step(.25,r))+te*3.2);}
  if(uMuro.w>.001){float k=smoothstep(r*.5,r*.5+.5,uMuro.w);float m=step(abs(w.x-uMuro.x),.17)*step(abs(w.y-uMuro.y),uMuro.z);h+=m*k*(1.75+.5*(r2-.5));e+=vec3(1.,.13,.05)*m*k*(.35+.9*step(.6,r));}
  if(uEq>.001){int b=int(mod(floor(abs(w.x)/.62+.5),8.));float l=uB[b],zz=.5+.5*sin(w.y*1.7+float(b)*1.3-uT*5.);float mk=smoothstep(7.5,5.,abs(w.x))*smoothstep(4.6,3.2,abs(w.y));h+=uEq*mk*(.12+l*(1.05+.75*zz));e+=uEq*mk*mix(mix(vec3(.05,.1,1.),vec3(.55,.93,.08),smoothstep(.12,.42,l*zz+.1)),vec3(1.,.3,.12),smoothstep(.55,1.,l*zz+.1))*(.25+.75*l)*(.3+.8*step(.45,r));}
  for(int i=0;i<4;i++){if(uPiede[i].z<.01)continue;float k=smoothstep(1.12,.92,length((w-uPiede[i].xy)/uPiede[i].zw));h=mix(h,uPiedeH[i],k);e*=1.-k*.85;}
  e+=uTuttoC*uTutto*(.6+.5*r);gl_FragColor=vec4(h,e);}`;
/* i cubetti si disegnano dal più vicino al più lontano e dal centro ai lati, secondo dove guarda la cinepresa:
   quelli nascosti non si calcolano e il pavimento costa un quinto */
const PAV_V = `uniform sampler2D tH;uniform vec2 uN,uOff,uVerso;uniform float uC;varying vec3 vP,vN;varying vec2 vL,vG;varying vec4 vE;varying float vY;
int lato(int k,int n){return n/2+((k&1)==1?-(k+1)/2:k/2);}
void main(){ivec2 n=ivec2(uN);int id=gl_InstanceID;vec2 g;if(uVerso.x<.5){int r=id/n.x;g=vec2(lato(id-r*n.x,n.x),uVerso.y>.5?n.y-1-r:r);}else{int r=id/n.y;g=vec2(uVerso.y>.5?n.x-1-r:r,lato(id-r*n.y,n.y));}
  vec4 h=textureLod(tH,(g+.5)/uN,0.);vec2 c=(g-(uN-1.)*.5+uOff)*uC;vec3 p=vec3(c.x+position.x*uC*.94,mix(min(h.r-3.,-.4),h.r,position.y),c.y+position.z*uC*.94);vP=p;vN=normal;vL=position.xz;vG=g;vE=h;vY=(h.r-p.y);gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);}`;
export const LUCI = `
uniform vec3 uSC[2],uSX[2],uSY[2];uniform vec2 uSh[2];uniform float uSg[2];uniform sampler2D tS0,tS1;
vec3 l22(vec3 c){return c*c*(.3+.7*c);}
vec3 scherma(int i,vec3 P,vec3 n,vec3 V,vec3 alb,float ru,float fr){if(uSg[i]<.002)return vec3(0.);vec3 X=uSX[i],Y=uSY[i],N=cross(X,Y),L=uSC[i]-P;vec2 hs=uSh[i];float d2=dot(L,L);vec3 l=L/sqrt(d2);float A=4.*hs.x*hs.y;
  vec3 med=i==0?textureLod(tS0,vec2(.5),9.).rgb:textureLod(tS1,vec2(.5),9.).rgb;med=l22(med);
  vec3 o=alb*med*max(dot(n,l)*.85+.15,0.)*smoothstep(-.05,.5,dot(-l,N))*A/(d2+A*.35)*1.9;
  vec3 r=reflect(-V,n);float dn=dot(r,N);if(dn<-.001){float k=dot(L,N)/dn;if(k>0.){vec3 q=P+r*k-uSC[i];vec2 q2=vec2(dot(q,X),dot(q,Y))/hs;float b=.05+k*ru;vec2 w=smoothstep(vec2(1.+b),vec2(1.-b),abs(q2));vec2 t=clamp(q2*.5+.5,.01,.99);float lo=clamp(log2(1.+b*110.),0.,8.);vec3 c=i==0?textureLod(tS0,t,lo).rgb:textureLod(tS1,t,lo).rgb;o+=l22(c)*w.x*w.y*fr*1.5/(1.+b*.7);}}
  return o*uSg[i];}`;
const PAV_F = `precision highp float;precision highp sampler2D;${H1}
varying vec3 vP,vN;varying vec2 vL,vG;varying vec4 vE;varying float vY;uniform sampler2D tH;uniform vec2 uN,uOff;uniform vec4 uCitta;uniform float uC,uT,uNeb,uLucido;uniform vec3 uAlb,uKey,uKeyC,uNebC,uPri,uPriC,uCielo;uniform vec4 uPiede[4];uniform float uOmbra[4];${LUCI}
float alt(vec2 d){return textureLod(tH,(vG+d+.5)/uN,0.).r;}
void main(){vec3 V=cameraPosition-vP;float D=length(V);V/=D;vec3 n=vN;float r=h1(floor(vG+.5)*1.37);vec2 lo=clamp(vL,-.5,.5),a=abs(lo);float giuY=max(vY,0.);float su=step(.5,n.y);
  /* spigoli smussati e un'inclinazione minima per cubetto, così i riflessi si spezzano */
  if(su>.5){vec2 s=sign(lo)*smoothstep(.36,.5,a);n=normalize(vec3(s.x*.8+(r-.5)*.045,1.,s.y*.8+(h1(vG.yx)-.5)*.045));}else{n=normalize(n+vec3(0.,smoothstep(.07*uC*10.,0.,giuY)*.9,0.));}
  float ao=1.;if(su>.5){float o=0.;o+=smoothstep(0.,.5,(alt(vec2(1.,0.))-vE.r))*max(0.,lo.x+.5);o+=smoothstep(0.,.5,(alt(vec2(-1.,0.))-vE.r))*max(0.,.5-lo.x);o+=smoothstep(0.,.5,(alt(vec2(0.,1.))-vE.r))*max(0.,lo.y+.5);o+=smoothstep(0.,.5,(alt(vec2(0.,-1.))-vE.r))*max(0.,.5-lo.y);ao=1.-.62*min(1.,o);}else{float hv=alt(vN.xz);ao=mix(.08,.85,smoothstep(-.3,.55,vP.y-hv));}
  for(int i=0;i<4;i++){if(uPiede[i].z<.01)continue;float d=length((vP.xz-uPiede[i].xy)/(uPiede[i].zw*1.5));ao*=1.-uOmbra[i]*smoothstep(1.05,.35,d);}
  float nv=max(dot(n,V),0.),F=.045+.955*pow(1.-nv,5.);vec3 H=normalize(uKey+V);
  vec3 c=uAlb*uCielo*(.55+.45*n.y);c+=uAlb*uKeyC*max(dot(n,uKey),0.)+uKeyC*pow(max(dot(n,H),0.),70.)*F*5.*uLucido;c+=uCielo*F*.55*uLucido;
  vec3 lp=uPri-vP;float dp=dot(lp,lp);lp*=inversesqrt(dp);c+=uPriC*(uAlb*max(dot(n,lp)*.8+.2,0.)*4.+pow(max(dot(n,normalize(lp+V)),0.),40.)*F*3.)/(1.+dp*.55);
  float fr=(F*.9+.045)*uLucido;c+=scherma(0,vP,n,V,uAlb*3.2,.16,fr*2.2);c+=scherma(1,vP,n,V,uAlb*3.2,.2,fr*2.2);
  vec2 gu=(vG+.5+lo)/uN;vec3 gi=textureLod(tH,gu,2.).gba*.5+textureLod(tH,gu,3.6).gba*.6;c+=gi*(uAlb*3.+.012)*(su>.5?1.:.75);
  c*=ao*(1.-.8*min(1.,max(vE.g,max(vE.b,vE.a))*1.3)*(su>.5?1.:exp(-giuY*2.6)));c+=vE.gba*(su>.5?1.-.35*smoothstep(.34,.5,max(a.x,a.y)):.75*exp(-giuY*2.6));
  if(uCitta.x>.01&&su<.5&&vE.r>.3){vec2 ci=floor(vG-(uN-1.)*.5+uOff);float s=abs(vN.x)>.5?lo.y:lo.x,y=vP.y/.135,fy=fract(y),z=h1(ci*vec2(1.3,2.7)+floor(y)*vec2(7.7,3.1)+abs(vN.x)*31.);z=fract(z+step(.93,z)*floor(uT*1.4+z*9.)*.37);
    float on=step(.57,z)*step(abs(s),.31)*step(.22,fy)*step(fy,.76)*step(vP.y,vE.r-.05)*step(.14,vP.y);vec3 k=z>.975?vec3(.55,.93,.08):z>.88?vec3(.5,.66,1.):z>.72?vec3(1.,.4,.13):vec3(1.,.62,.3);c+=k*on*(.2+1.3*fract(z*37.))*uCitta.x*smoothstep(.0,.3,uCitta.y);}
  c=mix(uNebC,c,exp(-pow(D*uNeb,2.)));gl_FragColor=vec4(c,1.);}`;

/* ---------- Sciame: i pixel dello schermo che viaggiano, si cifrano e disegnano l'infinito ---------- */
const SCI_V = `${H1}
attribute vec4 a,b;uniform float uT,uF,uQ,uRel,uBlk,uCif,uInf,uIA,uIW,uIR,uGr,uArco,uNasce;uniform vec3 uA,uAX,uAY,uBo,uBX,uBY,uVi,uIC;uniform sampler2D tI;varying vec3 vC,vN;
mat3 ro(vec3 k,float an){float s=sin(an),c=cos(an);vec3 q=k*(1.-c);return mat3(q.x*k.x+c,q.x*k.y+s*k.z,q.x*k.z-s*k.y,q.y*k.x-s*k.z,q.y*k.y+c,q.y*k.z+s*k.x,q.z*k.x+s*k.y,q.z*k.y-s*k.x,q.z*k.z+c);}
vec3 bez(vec3 p,vec3 c,vec3 q,float e){return mix(mix(p,c,e),mix(c,q,e),e);}
vec3 lem(float t){float d=1.+sin(t)*sin(t);return vec3(uIA*cos(t)/d,uIA*1.42*sin(t)*cos(t)/d,.9*sin(t));}
void main(){
  float e=fract(a.z+uF*(.75+a.x*.5)),e0=e;vec2 uv=vec2((floor(a.x*64.)+.5)/64.,(floor(a.y*36.)+.5)/36.);vec3 A=uA+uAX*(uv.x*2.-1.)+uAY*(uv.y*2.-1.),B=uBo+uBX*(uv.x*2.-1.)+uBY*(uv.y*2.-1.);
  float mu=.47-b.x*.05;float giu=0.;if(uBlk>0.&&e>mu){giu=(e-mu)*2.2;e=mu;}
  float k=smoothstep(.0,1.,e);vec3 md=(A+B)*.5+vec3(0.,uArco+(b.y-.5)*.9,(b.z-.5)*1.1);vec3 P=bez(A,md,B,k);
  vec3 V=uVi+(b.xyz-.5)*.18;vec3 rl=k<.5?bez(A,mix(A,V,.5)+vec3(0.,.8+b.y*.4,.3),V,k*2.):bez(V,mix(V,B,.5)+vec3(0.,.8+b.y*.4,.3),B,k*2.-1.);P=mix(P,rl,uRel);
  if(uBlk>0.){P.y=max(P.y-giu*giu*9.*uBlk,.04+b.y*.12);P.x-=giu*(1.2+b.x*2.6)*uBlk;P.z+=(b.z-.5)*giu*3.2*uBlk;}
  vec3 col=textureLod(tI,uv,1.).rgb;col=col*col*(.3+.7*col);float cf=uCif*smoothstep(.1,.2,e)*smoothstep(.9,.8,e);float z=h1(vec2(floor(uT*14.+b.w*30.),a.x*97.));vec3 cc=z<.5?vec3(.02,.05,1.):z<.78?vec3(.55,.93,.08):vec3(.9,.92,1.);col=mix(col,cc,cf);col=mix(col,vec3(1.,.12,.05),step(.001,giu)*.8*uBlk);
  float vis=step(b.w,uQ)*smoothstep(0.,.06,e0)*smoothstep(1.,.95,e0)*(1.-smoothstep(.85,1.25,giu)*uBlk);float g=(.026+.03*step(.8,b.x)*b.y)*uGr;
  /* infinito */
  float t=a.x*6.2831853+uT*.22;vec3 c0=lem(t),tg=normalize(lem(t+.01)-c0),nn=normalize(cross(vec3(0.,0.,1.),tg));float ph=t+.6;vec3 w=normalize(nn*cos(ph)+vec3(0.,0.,1.)*sin(ph));vec3 I=c0+w*(a.y-.5)*uIW+(b.xyz-.5)*.06+normalize(b.xyz-.5)*pow(b.w,16.)*1.1;I.xz=mat2(cos(uIR),-sin(uIR),sin(uIR),cos(uIR))*I.xz;I+=uIC;
  float mi=smoothstep(b.x*.55,b.x*.55+.45,uInf);float gi=fract(a.x*2.+uT*.03+b.y*.09);vec3 ci=mix(vec3(.55,.93,.08),vec3(1.,.42,.2),smoothstep(.34,.52,gi)*smoothstep(1.,.82,gi));ci=mix(ci,vec3(1.,.14,.07),smoothstep(.6,.68,gi)*smoothstep(.8,.72,gi));ci=mix(ci,vec3(.95,.97,1.),step(.93,b.z));ci*=.75+.45*b.x;
  P=mix(P,I,mi)+(b.yzx-.5)*sin(mi*3.14159)*2.2;col=mix(col,ci*1.25,mi);vis=mix(vis,step(b.w,uNasce),step(.001,mi));g=mix(g,(.03+.034*step(.86,b.z))*uGr,mi);
  mat3 R=ro(normalize(b.xyz-.5+.001),uT*(1.+b.w*2.)+b.x*20.);vN=R*normal;vC=col;vec3 p=R*position*g*vis;if(vis<.01){gl_Position=vec4(2.,2.,2.,1.);return;}gl_Position=projectionMatrix*viewMatrix*vec4(P+p,1.);}`;
const SCI_F = 'varying vec3 vC,vN;uniform float uLum;void main(){float d=.62+.38*dot(normalize(vN),normalize(vec3(-.4,.8,.5)));gl_FragColor=vec4(vC*d*uLum,1.);}';

/* ---------- Pulviscolo: puntini con il loro fuori fuoco ---------- */
const POL_V = 'attribute vec4 a;uniform float uT,uAp,uFo,uPx,uK;uniform vec3 uCe;varying float vA;void main(){vec3 p=uCe+(fract(a.xyz+vec3(sin(uT*.11+a.w*9.)*.02,uT*.012*(a.w-.3),uT*.008))-.5)*vec3(15.,6.5,13.);p.y=abs(p.y);vec4 m=viewMatrix*vec4(p,1.);gl_Position=projectionMatrix*m;float d=max(.2,-m.z),c=min(26.,uAp*abs(d-uFo)/d);float g=max(1.5,uPx*.011/d);gl_PointSize=min(64.,g+c*2.);vA=uK*min(1.,g*g/((g+c*1.6)*(g+c*1.6)))*smoothstep(.4,1.6,d)*smoothstep(16.,8.,d)*(.4+.6*a.w);if(vA<.002)gl_Position=vec4(2.,2.,2.,1.);}';
const POL_F = 'varying float vA;uniform vec3 uCol;void main(){float r=length(gl_PointCoord-.5)*2.;gl_FragColor=vec4(uCol*vA*smoothstep(1.,.75,r),0.);}';

const scatola = base => { const g = new THREE.BoxGeometry(1, 1, 1); if (base) g.translate(0, .5, 0); const o = new THREE.InstancedBufferGeometry(); if (!base) { o.setAttribute('position', g.attributes.position); o.setAttribute('normal', g.attributes.normal); o.setIndex(g.index); return o; }
  const P = g.attributes.position, N = g.attributes.normal, p = [], n = [], ix = []; for (let i = 0; i < 24; i += 4) { if (N.getY(i) < -.5) continue; const b = p.length / 3; for (let j = 0; j < 4; j++) { p.push(P.getX(i + j), P.getY(i + j), P.getZ(i + j)); n.push(N.getX(i), N.getY(i), N.getZ(i)); } ix.push(b, b + 2, b + 1, b + 2, b + 3, b + 1); } o.setAttribute('position', new THREE.Float32BufferAttribute(p, 3)); o.setAttribute('normal', new THREE.Float32BufferAttribute(n, 3)); o.setIndex(ix); return o; };

export function creaPalco({ mobile, scena }) {
  const HF = THREE.HalfFloatType, NX = mobile ? 132 : 212, NZ = mobile ? 124 : 150, C = .1, N = new V2(NX, NZ), quattro = f => Array.from({ length: 4 }, f), tre = f => Array.from({ length: 3 }, f);
  const rtH = new THREE.WebGLRenderTarget(NX, NZ, { type: HF, depthBuffer: false, minFilter: THREE.LinearMipmapLinearFilter, magFilter: THREE.LinearFilter, generateMipmaps: true });
  const com = { uT: u(0), uOff: u(new V2()), uN: u(N), uC: u(C), uPiede: u(quattro(() => new V4())), uCitta: u(new V4()) };
  const campo = quadro({ ...com, uMare: u(1), uSemi: u(0), uSemiC: u(new V3(.5, .9, .15)), uRil: u(new V4(0, 0, 0, 0)), uRilE: u(0), uRilC: u(new V3(.55, .93, .08)), uEq: u(0), uB: u(new Float32Array(8)), uTutto: u(0), uTuttoC: u(new V3(0, 0, 0)), uOnda: u(quattro(() => new V4())), uOndaC: u(quattro(() => new V3())), uVia: u(tre(() => new V4())), uViaP: u(tre(() => new V4())), uViaC: u(tre(() => new V3())), uMuro: u(new V4()), uPiazza: u(0), uScheda: u(0), uPiedeH: u(new Float32Array(4)), tRA: u(null), tRB: u(null) }, CAMPO);
  const luci = { uSC: u([new V3(), new V3()]), uSX: u([new V3(), new V3()]), uSY: u([new V3(), new V3()]), uSh: u([new V2(), new V2()]), uSg: u(new Float32Array(2)), tS0: u(null), tS1: u(null) };
  const P = { ...com, ...luci, tH: u(rtH.texture), uVerso: u(new V2(0, 1)), uNeb: u(.06), uLucido: u(1), uAlb: u(new V3(.03, .04, .15)), uKey: u(new V3(0, 1, 0)), uKeyC: u(new V3()), uNebC: u(new V3()), uPri: u(new V3()), uPriC: u(new V3()), uCielo: u(new V3()), uOmbra: u(new Float32Array(4)) };
  const g = scatola(true); g.instanceCount = NX * NZ;
  const pav = new THREE.Mesh(g, new THREE.ShaderMaterial({ uniforms: P, vertexShader: PAV_V, fragmentShader: PAV_F })); pav.frustumCulled = false; pav.renderOrder = 1; scena.add(pav);

  let sd = 5; const rn = () => (sd = (sd * 16807) % 2147483647) / 2147483647, caso = (n, k) => { const a = new Float32Array(n * k); for (let i = 0; i < a.length; i++) a[i] = rn(); return a; };
  const NS = mobile ? 3600 : 9000, gs = scatola(false); gs.setAttribute('a', new THREE.InstancedBufferAttribute(caso(NS, 4), 4)); gs.setAttribute('b', new THREE.InstancedBufferAttribute(caso(NS, 4), 4)); gs.instanceCount = NS;
  const S = { uT: com.uT, uF: u(0), uQ: u(0), uRel: u(0), uBlk: u(0), uCif: u(0), uInf: u(0), uIA: u(3), uIW: u(.8), uIR: u(0), uGr: u(1), uArco: u(1.2), uNasce: u(1), uLum: u(1), uA: u(new V3()), uAX: u(new V3()), uAY: u(new V3()), uBo: u(new V3()), uBX: u(new V3()), uBY: u(new V3()), uVi: u(new V3()), uIC: u(new V3()), tI: u(null) };
  const sciame = new THREE.Mesh(gs, new THREE.ShaderMaterial({ uniforms: S, vertexShader: SCI_V, fragmentShader: SCI_F })); sciame.frustumCulled = false; sciame.renderOrder = -1; scena.add(sciame);

  const np = mobile ? 160 : 420, gp = new THREE.BufferGeometry(); gp.setAttribute('position', new THREE.BufferAttribute(new Float32Array(np * 3), 3)); gp.setAttribute('a', new THREE.BufferAttribute(caso(np, 4), 4));
  const D = { uT: com.uT, uAp: u(0), uFo: u(8), uPx: u(900), uK: u(0), uCe: u(new V3()), uCol: u(new V3(1, .8, .6)) };
  const pol = new THREE.Points(gp, new THREE.ShaderMaterial({ uniforms: D, vertexShader: POL_V, fragmentShader: POL_F, transparent: true, depthWrite: false, blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor })); pol.frustumCulled = false; pol.renderOrder = 5; scena.add(pol);
  return { campo: campo.U, pav: P, sciame: S, polvere: D, mesh: { pav, sciame, pol }, C, calcola: ren => campo.disegna(ren, rtH) };
}

/* ---------- La cinepresa: sfocato, bagliore, scia, grana, bande e titoli ---------- */
const NEUTRO = 'vec3 neutro(vec3 c){const float S=.76,D=.15;float x=min(c.r,min(c.g,c.b)),o=x<.08?x-6.25*x*x:.04;c-=o;float p=max(c.r,max(c.g,c.b));if(p<S)return c;float d=1.-S,n=1.-d*d/(p+d-S);c*=n/p;return mix(c,vec3(n),1.-1./(D*(p-n)+1.));}';
export function creaLente({ mobile }) {
  const HF = THREE.HalfFloatType, rt = (o = {}) => new THREE.WebGLRenderTarget(4, 4, { type: HF, depthBuffer: false, ...o });
  const depth = new THREE.DepthTexture(4, 4); const scena = rt({ depthBuffer: true, samples: mobile ? 2 : 4, depthTexture: depth }), sfo = rt(), LIV = mobile ? 4 : 5, giu = Array.from({ length: LIV }, () => rt()), su = Array.from({ length: LIV - 1 }, () => rt());
  const GIRI = mobile ? 26 : 44;
  const lin = 'uniform vec2 uNF;float lin(float z){return uNF.x*uNF.y/(uNF.y-z*(uNF.y-uNF.x));}';
  const S = quadro({ tI: u(scena.texture), tZ: u(depth), uNF: u(new V2(.1, 60)), uPx: u(new V2()), uFo: u(8), uAp: u(0), uMax: u(14) }, `precision highp float;varying vec2 vU;uniform sampler2D tI,tZ;uniform vec2 uPx;uniform float uFo,uAp,uMax;${lin}
    float coc(float d){return min(uMax,uAp*abs(d-uFo)/d);}
    void main(){float cd=lin(texture2D(tZ,vU).r),cs=coc(cd);vec3 c=min(texture2D(tI,vU).rgb,vec3(9.));float tot=1.,vic=0.;for(int i=1;i<=${GIRI};i++){float f=float(i),r=sqrt(f/${GIRI}.)*uMax,an=f*2.39996323;vec2 t=vU+vec2(cos(an),sin(an))*uPx*r;vec3 sc=min(texture2D(tI,t).rgb,vec3(9.));float sd=lin(texture2D(tZ,t).r),ss=coc(sd);if(sd>cd)ss=min(ss,cs*2.);float m=smoothstep(r-1.2,r+1.2,ss);if(sd<cd-.05)vic+=m*smoothstep(.5,3.,ss);c+=mix(c/tot,sc,m);tot+=1.;}
      gl_FragColor=vec4(c/tot,max(smoothstep(.45,1.8,cs),min(1.,vic/${GIRI}.*2.6)));}`);
  const G = quadro({ tI: u(null), uPx: u(new V2()), uPrima: u(0) }, `varying vec2 vU;uniform sampler2D tI;uniform vec2 uPx;uniform float uPrima;void main(){vec3 c=texture2D(tI,vU).rgb*4.;c+=texture2D(tI,vU+uPx).rgb+texture2D(tI,vU-uPx).rgb+texture2D(tI,vU+vec2(uPx.x,-uPx.y)).rgb+texture2D(tI,vU+vec2(-uPx.x,uPx.y)).rgb;c/=8.;if(uPrima>.5){c=min(c,vec3(12.));float m=max(c.r,max(c.g,c.b));c*=smoothstep(.55,1.7,m);}gl_FragColor=vec4(c,1.);}`);
  const R = quadro({ tI: u(null), tG: u(null), uPx: u(new V2()) }, `varying vec2 vU;uniform sampler2D tI,tG;uniform vec2 uPx;void main(){vec3 c=texture2D(tI,vU+vec2(uPx.x*2.,0.)).rgb+texture2D(tI,vU-vec2(uPx.x*2.,0.)).rgb+texture2D(tI,vU+vec2(0.,uPx.y*2.)).rgb+texture2D(tI,vU-vec2(0.,uPx.y*2.)).rgb+2.*(texture2D(tI,vU+uPx).rgb+texture2D(tI,vU-uPx).rgb+texture2D(tI,vU+vec2(uPx.x,-uPx.y)).rgb+texture2D(tI,vU+vec2(-uPx.x,uPx.y)).rgb);gl_FragColor=vec4(c/12.*.85+texture2D(tG,vU).rgb,1.);}`);
  const F = quadro({ tI: u(scena.texture), tD: u(sfo.texture), tB: u(su[0].texture), tL: u(giu[2].texture), tZ: u(depth), tX: u(null), uNF: S.U.uNF, uRis: u(new V2()), uT: u(0), uAp: S.U.uAp, uBag: u(.75), uStr: u(.4), uAb: u(.6), uZoom: u(0), uVelo: u(new V2()), uEsp: u(1), uNero: u(0), uLampo: u(0), uLampoC: u(new V3(1, 1, 1)), uBanda: u(0), uTz: u(0), uTa: u(1), uGrana: u(.042), uVig: u(1), uGl: u(0), uSp: u(0), uDuo: u(0) }, `precision highp float;varying vec2 vU;uniform sampler2D tI,tD,tB,tL,tZ,tX;uniform vec2 uRis,uVelo;uniform float uT,uAp,uBag,uStr,uAb,uZoom,uEsp,uNero,uLampo,uBanda,uTz,uTa,uGrana,uVig,uGl,uSp,uDuo;uniform vec3 uLampoC;${lin}${NEUTRO}${H1}
    vec3 im(vec2 p){vec4 d=texture2D(tD,p);return mix(texture2D(tI,p).rgb,d.rgb,uAp>.01?d.a:0.);}
    void main(){vec2 d=vU-.5;float q=dot(d,d);vec3 c;vec2 ve=uVelo+d*uZoom,pp=vU;if(uGl>.001){float k=floor(uT*30.),z=h1(vec2(floor(vU.y*(9.+26.*h1(vec2(k,3.)))),k));pp.x+=(z-.5)*.22*uGl*step(.5,z);}
      if(dot(ve,ve)>1e-6){c=vec3(0.);float j=h1(gl_FragCoord.xy+uT)*.1;for(int i=0;i<10;i++){float f=float(i)*.1+j;c+=im(pp-ve*(f-.5)+vec2(uSp*(f-.5),0.))*mix(vec3(1.),vec3(2.-2.*f,1.,2.*f),.85);}c*=.1;}
      else{vec2 a=d*q*.02*uAb+vec2(uSp*.5,0.);c=vec3(im(pp+a).r,im(pp).g,im(pp-a).b);}
      vec3 b=texture2D(tB,vU).rgb,l=vec3(0.);for(int i=-6;i<=6;i++){float f=float(i);l+=texture2D(tL,vU+vec2(f*.022,0.)).rgb*exp(-f*f*.07);}
      c+=b*uBag*.24+l*uStr*vec3(.05,.07,.13);c*=uEsp;c*=1.-uVig*smoothstep(.12,.62,q*1.25)*.72;c=neutro(c);c=pow(max(c,0.),vec3(1./2.2));c=mix(c,c*c*(3.-2.*c),.18);
      if(uDuo>.001)c=mix(c,mix(vec3(.02,.03,.2),vec3(.784,.969,.318),smoothstep(.16,.42,dot(c,vec3(.35,.5,.15)))),uDuo);c=mix(min(c*(1.+uLampo),1.),uLampoC,uLampo*.42);c*=1.-uNero;
      if(uTa>.001){vec4 x=texture2D(tX,vec2(vU.x,1.-vU.y));if(uTz>0.){float z=lin(texture2D(tZ,vU).r);x*=smoothstep(uTz-.06,uTz+.06,z);}c=c*(1.-x.a*uTa)+x.rgb*uTa;}
      float g=h1(gl_FragCoord.xy*.731+fract(uT*7.13)*91.)-.5;c+=g*uGrana*(1.-.55*dot(c,vec3(.33)));
      float bd=step(abs(vU.y-.5),.5-uBanda);c*=bd;gl_FragColor=vec4(c,1.);}`);
  let W = 4, H = 4;
  return {
    scena, U: F.U, sfoca: S.U,
    misura(w, h, q = 1) { W = w = Math.max(2, Math.round(w * q)); H = h = Math.max(2, Math.round(h * q)); scena.setSize(w, h); const k = mobile ? .42 : .5; sfo.setSize(Math.ceil(w * k), Math.ceil(h * k)); let a = w, b = h; giu.forEach((r, i) => { a = Math.max(2, a >> 1); b = Math.max(2, b >> 1); r.setSize(a, b); if (i < LIV - 1) su[i].setSize(a, b); }); S.U.uPx.value.set(1 / sfo.width, 1 / sfo.height); F.U.uRis.value.set(w, h); },
    /* l'apertura si misura in pixel su un'altezza di 900: così lo sfocato è uguale a ogni risoluzione */
    disegna(ren, apre) {
      S.U.uAp.value = apre * sfo.height / 450; S.U.uMax.value = Math.min(20, 15 * sfo.height / 450); if (apre > .01) S.disegna(ren, sfo);
      G.U.uPrima.value = 1; let x = apre > .01 ? sfo.texture : scena.texture; giu.forEach((r, i) => { G.U.tI.value = x; G.U.uPx.value.set(.5 / r.width, .5 / r.height); G.disegna(ren, r); G.U.uPrima.value = 0; x = r.texture; });
      for (let i = LIV - 2; i >= 0; i--) { R.U.tI.value = i === LIV - 2 ? giu[LIV - 1].texture : su[i + 1].texture; R.U.tG.value = giu[i].texture; const q = i === LIV - 2 ? giu[LIV - 1] : su[i + 1]; R.U.uPx.value.set(.5 / q.width, .5 / q.height); R.disegna(ren, su[i]); }
      F.disegna(ren, null);
    },
  };
}
