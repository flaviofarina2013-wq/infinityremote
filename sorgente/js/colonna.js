// La canzone dello spot: un estratto montato sulle stesse misure di battito.js
// (un battito di attacco, otto misure calme, dodici di esplosione, coda).
// Si scarica solo quando lo spot è in vista e si decodifica in memoria, così audio e immagine partono insieme.
export const BRANO = 'assets/spot-1.mp3';
export async function carica() {
  const r = await fetch(BRANO); if (!r.ok) throw new Error('brano ' + r.status); const dati = await r.arrayBuffer(), Off = window.OfflineAudioContext || window.webkitOfflineAudioContext;
  return new Promise((ok, no) => { const p = new Off(2, 1, 44100).decodeAudioData(dati, ok, no); p?.catch?.(no); });
}
