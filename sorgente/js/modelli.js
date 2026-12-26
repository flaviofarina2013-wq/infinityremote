// I modelli fatti in Blender: materiali e caricamento, uguali per la scena della pagina e per lo spot.
import * as THREE from 'three';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
export const mat = (color, metalness, roughness, x = {}) => new THREE.MeshStandardMaterial({ color, metalness, roughness, ...x }), luce = c => new THREE.MeshBasicMaterial({ color: c, toneMapped: false });
export const MAT = { M_Metallo: mat(0x7f8bff, .82, .27), M_Base: mat(0x7f8bff, .82, .27), M_Telefono: mat(0x8f9aff, .85, .22), M_Grafite: mat(0x5a66e8, .78, .3), M_Chiaro: mat(0xaab4ff, .9, .24), M_Nero: mat(0x04051a, 0, .7), M_Scuro: mat(0x3a44c0, .72, .3), M_Tasto: mat(0xdfe3ff, .1, .42), M_TastoScuro: mat(0x1a2070, .4, .45), M_Lime: luce(0xc8f751), M_LED: luce(0xff6b52), M_Ciano: luce(0xc8f751), M_Bordo: luce(0xe8ecff), M_Nucleo: luce(0xc8f751), M_Vetro: new THREE.MeshStandardMaterial({ color: 0x8f9bff, metalness: .2, roughness: .08, transparent: true, opacity: .26, depthWrite: false, side: THREE.DoubleSide }), M_Schermo: mat(0x04051a, 0, .5) };
export const RUOTA = { host: n => /^(Pannello|Cornice|LED|BordoB|Ventola|TastoBordo)/.test(n) ? 'pannello' : /^(Base|Collo|Piede)/.test(n) ? 'piede' : /^(Tastiera|Tasto|Spazio|LuceT)/.test(n) ? 'tastiera' : /^(Mouse|Rotella)/.test(n) ? 'mouse' : null,
  portatile: (n, o) => { if (/^(SchermoPC|LogoPC)/.test(n)) return; let p = o; while (p) { if (p.name === 'Coperchio') return ['coperchio', 'Coperchio']; p = p.parent; } return 'base'; },
  telefono: (n, o) => { if (/^SchermoTel/.test(n)) return; let p = o; while (p) { if (p.name === 'Corpo') return ['corpo', 'Corpo']; p = p.parent; } return 'sostegno'; },
  prisma: (n, o) => /^Nucleo/.test(n) ? ['nucleo', 'Prisma'] : /^(Vetro|Bordo|Tappo)/.test(n) ? ['prisma', 'Prisma'] : 'base' };
export async function carica(ld, file, gruppo, relativo, mats = MAT) {
  const { scene } = await ld.loadAsync(`modelli/${file}.glb`); scene.updateMatrixWorld(true); const sec = {};
  scene.traverse(o => { if (!o.isMesh) return; const nome = o.name, r = gruppo(nome, o); if (!r) return; const [k, rif] = [].concat(r), geo = o.geometry.clone(); for (const a of Object.keys(geo.attributes)) if (a !== 'position' && a !== 'normal') geo.deleteAttribute(a); let mm = o.matrixWorld.clone(); const b = rif && scene.getObjectByName(rif); if (b) mm.premultiply(b.matrixWorld.clone().invert()); else if (relativo) mm.premultiply(new THREE.Matrix4().makeTranslation(...relativo)); geo.applyMatrix4(mm); (((sec[k] ??= {})[o.material.name]) ??= []).push(geo); });
  const out = {}; for (const [k, ms] of Object.entries(sec)) { const g = new THREE.Group(); for (const [m, gg] of Object.entries(ms)) g.add(new THREE.Mesh(mergeGeometries(gg), mats[m] || mats.M_Scuro)); out[k] = g; } return out;
}
/* il vetro del telefono, con gli angoli tondi e le coordinate dell'immagine da 0 a 1 */
export function vetroTelefono() {
  const forma = new THREE.Shape(), a = .203, b = .439, q = .03; forma.moveTo(-a + q, -b); forma.lineTo(a - q, -b); forma.quadraticCurveTo(a, -b, a, -b + q); forma.lineTo(a, b - q); forma.quadraticCurveTo(a, b, a - q, b); forma.lineTo(-a + q, b); forma.quadraticCurveTo(-a, b, -a, b - q); forma.lineTo(-a, -b + q); forma.quadraticCurveTo(-a, -b, -a + q, -b);
  const gF = new THREE.ShapeGeometry(forma, 6), uvF = gF.attributes.uv; for (let i = 0; i < uvF.count; i++) uvF.setXY(i, gF.attributes.position.getX(i) / (2 * a) + .5, gF.attributes.position.getY(i) / (2 * b) + .5);
  return gF;
}
