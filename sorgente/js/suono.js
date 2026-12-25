// Colonna sonora sintetizzata al momento: accordi, arpeggio e colpi legati a ciò che succede.
const { min } = Math;
export function creaSuono() {
  const alto = new Float32Array(8), basso = new Float32Array(8).fill(1); let ac = null, on = false, an = null, dati = null, bus, lp, riv, pad = [], passo = 0, prox = 0, tim = 0, forza = .5, taglio = false, accordo = 0;
  const AC = [[45, 52, 57, 60, 64], [41, 48, 57, 60, 65], [48, 52, 55, 60, 67], [43, 50, 55, 59, 62]], hz = m => 440 * Math.pow(2, (m - 69) / 12);
  function prepara() {
    ac = new (window.AudioContext || window.webkitAudioContext)(); bus = ac.createGain(); bus.gain.value = 0; const cp = ac.createDynamicsCompressor(); an = ac.createAnalyser(); an.fftSize = 256; an.smoothingTimeConstant = .72; dati = new Uint8Array(an.frequencyBinCount); bus.connect(cp).connect(an).connect(ac.destination); lp = ac.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = 700; lp.Q.value = .8; lp.connect(bus);
    const n = ac.sampleRate * 2.6 | 0, ir = ac.createBuffer(2, n, ac.sampleRate); for (let c = 0; c < 2; c++) { const d = ir.getChannelData(c); for (let i = 0; i < n; i++) d[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / n, 2.8); } riv = ac.createConvolver(); riv.buffer = ir; const g = ac.createGain(); g.gain.value = .42; riv.connect(g).connect(bus);
    for (let i = 0; i < 5; i++) { const o = ac.createOscillator(), o2 = ac.createOscillator(), v = ac.createGain(); o.type = o2.type = 'sawtooth'; o2.detune.value = 9; o.detune.value = -7; v.gain.value = i ? .032 : .07; o.connect(v); o2.connect(v); v.connect(lp); v.connect(riv); o.start(); o2.start(); pad.push([o, o2]); }
  }
  const nota = (f, t, d, tipo, vol, dest = bus) => { const o = ac.createOscillator(), v = ac.createGain(); o.type = tipo; o.frequency.value = f; v.gain.setValueAtTime(0, t); v.gain.linearRampToValueAtTime(vol, t + .004); v.gain.exponentialRampToValueAtTime(.0005, t + d); o.connect(v); v.connect(dest); v.connect(riv); o.start(t); o.stop(t + d + .02); return o; };
  const soffio = (t, d, vol, f0, f1) => { const n = ac.sampleRate * d | 0, b = ac.createBuffer(1, n, ac.sampleRate), x = b.getChannelData(0); for (let i = 0; i < n; i++) x[i] = Math.random() * 2 - 1; const s = ac.createBufferSource(), f = ac.createBiquadFilter(), v = ac.createGain(); s.buffer = b; f.type = 'bandpass'; f.Q.value = 1.1; f.frequency.setValueAtTime(f0, t); f.frequency.exponentialRampToValueAtTime(f1, t + d); v.gain.setValueAtTime(.0005, t); v.gain.exponentialRampToValueAtTime(vol, t + d * .45); v.gain.exponentialRampToValueAtTime(.0005, t + d); s.connect(f).connect(v); v.connect(bus); v.connect(riv); s.start(t); };
  function orologio() { if (!on) return; const S = 60 / 104 / 4; while (prox < ac.currentTime + .18) { const k = passo % 16, a = AC[accordo]; if (k === 0 && passo % 32 === 0) { accordo = (passo / 32 | 0) % 4; pad.forEach((p, i) => p.forEach(o => o.frequency.setTargetAtTime(hz(AC[accordo][i]), prox, .25))); }
      if (!taglio) { const arp = [2, 3, 4, 3, 1, 4, 3, 2]; if (k % 2 === 0 || forza > .7) nota(hz(a[arp[(passo >> (forza > .7 ? 0 : 1)) % 8]] + 12), prox, .34, 'triangle', .035 + forza * .045); if (forza > .45 && k % 4 === 0) { const o = nota(110, prox, .2, 'sine', .3 * forza); o.frequency.setValueAtTime(130, prox); o.frequency.exponentialRampToValueAtTime(42, prox + .12); } if (forza > .7 && k % 4 === 2) { nota(hz(a[0] - 12), prox, .17, 'square', .07); soffio(prox, .05, .035, 7000, 9000); } }
      prox += S; passo++; } }
  const ambiente = f => { if (!on || Math.abs(f - forza) < .02) return; forza = f; lp.frequency.setTargetAtTime(taglio ? 160 : 380 + f * f * 3600, ac.currentTime, .5); };
  document.addEventListener('visibilitychange', () => { if (ac && on) document.hidden ? ac.suspend() : ac.resume(); });
  return {
    get acceso() { return on; }, ambiente,
    /* otto bande da 0 a 1, per far ballare il paesaggio */
    bande(out) { if (!on || !an) return null; an.getByteFrequencyData(dati); const L = [1, 2, 3, 5, 8, 13, 21, 34, 56]; for (let i = 0; i < 8; i++) { let s = 0; for (let k = L[i]; k < L[i + 1]; k++) s += dati[k]; const v = s / (L[i + 1] - L[i]) / 255; alto[i] = Math.max(v, alto[i] - .006, .1); basso[i] = Math.min(v, basso[i] + .006); out[i] = Math.min(1, Math.max(0, (v - basso[i]) / Math.max(.05, alto[i] - basso[i]) * 1.5)); } return out; },
    alterna() { try { if (!ac) prepara(); ac.resume(); } catch { return false; } on = !on; bus.gain.cancelScheduledValues(ac.currentTime); bus.gain.setTargetAtTime(on ? .5 : 0, ac.currentTime, on ? .5 : .12); clearInterval(tim); if (on) { passo = 0; prox = ac.currentTime + .08; tim = setInterval(orologio, 50); } return on; },
    boato() { if (!on) return; const t = ac.currentTime, o = nota(90, t, 1.7, 'sine', .6); o.frequency.setValueAtTime(120, t); o.frequency.exponentialRampToValueAtTime(28, t + 1.2); soffio(t, 1.3, .2, 300, 5200); },
    taglia(v) { taglio = v; if (!on) return; const t = ac.currentTime; if (v) { const o = nota(420, t, .9, 'sawtooth', .16); o.frequency.exponentialRampToValueAtTime(38, t + .8); lp.frequency.setTargetAtTime(160, t, .08); } else { [57, 64, 69, 76].forEach((m, i) => nota(hz(m), t + i * .07, .7, 'triangle', .12)); lp.frequency.setTargetAtTime(380 + forza * forza * 3600, t, .3); } },
    preso(n) { if (on) nota(hz(AC[accordo][min(4, n % 5)] + 24 + (n > 4 ? 12 : 0)), ac.currentTime, .22, 'triangle', .09); },
    porta() { if (!on) return; const t = ac.currentTime; nota(hz(AC[accordo][2] + 12), t, .25, 'square', .05); nota(hz(AC[accordo][4] + 12), t + .06, .35, 'square', .05); },
    urto() { if (!on) return; const t = ac.currentTime, o = nota(150, t, .7, 'sawtooth', .3); o.frequency.exponentialRampToValueAtTime(30, t + .55); soffio(t, .5, .25, 2400, 200); },
    tocco() { if (on) nota(hz(AC[accordo][(Math.random() * 5) | 0] + 24), ac.currentTime, .3, 'triangle', .07); },
  };
}
