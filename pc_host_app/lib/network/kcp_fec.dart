import 'dart:typed_data';

/// Parità XOR per il recupero dei pacchetti persi (FEC).
///
/// Un frame video è diviso in segmenti da ~1,2 KB. Per ogni gruppo di
/// [groupSize] segmenti pieni si invia un segmento di parità: se ne arriva uno
/// solo mancante, il ricevente lo ricostruisce senza aspettare la
/// ritrasmissione KCP (un RTT intero). È la stessa idea del FEC di
/// Moonlight/Sunshine e del "flexfec" di WebRTC, nella forma più semplice.
///
/// La parità copre solo segmenti di dimensione piena: così la lunghezza del
/// segmento ricostruito è nota e non serve trasmettere le lunghezze.
class KcpFec {
  /// XOR di [parts] su [length] byte (le parti più corte sono trattate come
  /// riempite con zeri).
  static Uint8List parity(List<Uint8List> parts, int length) {
    final out = Uint8List(length);
    for (final part in parts) {
      final n = part.length < length ? part.length : length;
      for (int i = 0; i < n; i++) {
        out[i] ^= part[i];
      }
    }
    return out;
  }

  /// Ricostruisce il segmento mancante: parità XOR con tutti quelli arrivati.
  static Uint8List recover(Uint8List parity, List<Uint8List> present) {
    final out = Uint8List.fromList(parity);
    for (final part in present) {
      final n = part.length < out.length ? part.length : out.length;
      for (int i = 0; i < n; i++) {
        out[i] ^= part[i];
      }
    }
    return out;
  }
}
