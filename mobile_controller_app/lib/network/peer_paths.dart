import 'dart:io';

/// Indirizzi da cui può arrivare il peer di una sessione.
///
/// Con più schede di rete (LAN + VPN) i due lati possono agganciarsi su
/// percorsi diversi: i pacchetti dall'altro indirizzo sono validi, scartarli
/// lasciava la sessione collegata ma senza video.
class PeerPaths {
  final Set<(String, int)> _announced = {};

  /// Indirizzi annunciati dal server per la sessione che si apre.
  void announce(String lanIp, int lanPort, String wanIp, int wanPort) {
    _announced
      ..clear()
      ..addAll([(lanIp, lanPort), (wanIp, wanPort)]);
  }

  /// Vero se [from] può essere il peer quando si parla già con [current].
  /// (L'id della conversazione, casuale, è già stato verificato.)
  bool accepts(Datagram from, InternetAddress? current, int? currentPort) {
    if (current == null || currentPort == null) return true;
    if (from.address == current && from.port == currentPort) return true;
    if (_announced.contains((from.address.address, from.port))) return true;
    // Un PC con più schede può rispondere da un indirizzo che non ha
    // annunciato: stessa porta, rete privata o VPN.
    return rank(from.address.address) < 2 &&
        _announced.any((a) => a.$2 != 0 && a.$2 == from.port);
  }

  /// Vero se conviene rispondere a [from] invece che a [current]: solo verso un
  /// percorso più diretto, mai avanti e indietro fra due equivalenti.
  static bool isBetter(InternetAddress from, InternetAddress? current) =>
      current == null || rank(from.address) < rank(current.address);

  /// 0 = rete locale, 1 = VPN (100.64.0.0/10), 2 = Internet.
  static int rank(String ip) {
    final p = ip.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    if (p.length != 4) return 2;
    if (p[0] == 10 || p[0] == 127) return 0;
    if (p[0] == 192 && p[1] == 168) return 0;
    if (p[0] == 172 && p[1] >= 16 && p[1] <= 31) return 0;
    if (p[0] == 100 && p[1] >= 64 && p[1] <= 127) return 1;
    return 2;
  }
}
