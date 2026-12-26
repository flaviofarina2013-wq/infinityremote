import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/network/peer_paths.dart';
import 'package:mobile_controller_app/services/clock_offset.dart';

void main() {
  Datagram from(String ip, int port) =>
      Datagram(Uint8List(0), InternetAddress(ip), port);

  test('peer con LAN e VPN: valgono entrambi i percorsi, non gli estranei', () {
    final paths = PeerPaths()
      ..announce('100.64.10.20', 40000, '203.0.113.7', 51000);
    final vpn = InternetAddress('100.64.10.20');
    expect(paths.accepts(from('8.8.8.8', 1), null, null), true);
    expect(paths.accepts(from('100.64.10.20', 40000), vpn, 40000), true);
    expect(paths.accepts(from('203.0.113.7', 51000), vpn, 40000), true);
    // Scheda non annunciata dello stesso PC: stessa porta, rete privata.
    expect(paths.accepts(from('192.168.1.30', 40000), vpn, 40000), true);
    expect(paths.accepts(from('192.168.1.30', 9999), vpn, 40000), false);
    expect(paths.accepts(from('8.8.8.8', 40000), vpn, 40000), false);
  });

  test('si passa solo a un percorso più diretto, mai avanti e indietro', () {
    final lan = InternetAddress('192.168.1.30');
    final vpn = InternetAddress('100.64.10.20');
    final wan = InternetAddress('203.0.113.7');
    expect(PeerPaths.isBetter(wan, null), true);
    expect(PeerPaths.isBetter(vpn, wan), true);
    expect(PeerPaths.isBetter(lan, vpn), true);
    expect(PeerPaths.isBetter(vpn, lan), false);
    expect(PeerPaths.isBetter(InternetAddress('10.0.0.2'), lan), false);
  });

  test('un messaggio rimasto in coda non falsa la stima dell\'orologio', () {
    final clock = ClockOffset();
    expect(clock.known, false);
    // Peer avanti di 1000 ms, RTT 10 ms: il primo messaggio aspetta 300 ms.
    clock.add(peerMs: 5000, localMs: 4305, minRttMs: 10);
    clock.add(peerMs: 6000, localMs: 5005, minRttMs: 10);
    clock.add(peerMs: 7000, localMs: 6080, minRttMs: 10);
    expect(clock.known, true);
    expect(clock.us, 1000000);
    clock.reset();
    expect(clock.known, false);
  });
}
