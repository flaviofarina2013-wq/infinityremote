import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/network/kcp_transport.dart';

/// Due sessioni collegate da una rete finta con ritardo fisso; [drop] decide
/// quali datagrammi di dati (numerati da 1) si perdono.
class _Link {
  _Link({required this.delayMs, required bool Function(int n) drop}) {
    receiver = KcpSession(
      convId: 7,
      outputCallback: (d) => _later(d, () => sender),
      onMessageReceived: (m) => received.add((clock.elapsedMilliseconds, m)),
    );
    sender = KcpSession(
      convId: 7,
      outputCallback: (d) {
        if (d[4] == KcpSession.cmdPush && drop(++sent)) return;
        _later(d, () => receiver);
      },
    );
  }

  final int delayMs;
  final clock = Stopwatch()..start();
  final received = <(int, Uint8List)>[];
  int sent = 0;
  late final KcpSession sender;
  late final KcpSession receiver;

  void _later(Uint8List d, KcpSession Function() to) {
    final copy = Uint8List.fromList(d);
    Timer(Duration(milliseconds: delayMs), () => to().input(copy));
  }

  void dispose() {
    sender.dispose();
    receiver.dispose();
  }
}

Future<void> _ms(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('coda di un frame persa: recupero ben prima dell\'RTO', () async {
    var losing = false;
    final l = _Link(
      delayMs: 5,
      drop: (_) {
        final d = losing;
        losing = false;
        return d;
      },
    );
    for (var i = 0; i < 12; i++) {
      l.sender.send(Uint8List(500));
      await _ms(20);
    }
    expect(l.received.length, 12);
    losing = true;
    final start = l.clock.elapsedMilliseconds;
    l.sender.send(Uint8List(500));
    await _ms(400);
    expect(l.received.length, 13);
    // Prima si aspettavano almeno 250 ms (RTO).
    expect(l.received.last.$1 - start, lessThan(200));
    expect(l.sender.tailProbes, greaterThan(0));
    l.dispose();
  });

  test('pacchetto perso in mezzo: basta che arrivi quello dopo', () async {
    final l = _Link(delayMs: 10, drop: (n) => n == 20);
    for (var i = 0; i < 30; i++) {
      l.sender.send(Uint8List(400));
      await _ms(10);
    }
    await _ms(200);
    expect(l.received.length, 30);
    expect(l.sender.rtoResends, 0);
    expect(l.sender.packetsRetransmitted, inInclusiveRange(1, 3));
    l.dispose();
  });

  test('rete regolare: nessuna ritrasmissione inutile', () async {
    final l = _Link(delayMs: 15, drop: (_) => false);
    l.sender.setSendBudget(4000000);
    for (var i = 0; i < 40; i++) {
      l.sender.send(Uint8List(8000));
      await _ms(16);
    }
    await _ms(150);
    expect(l.received.length, 40);
    expect(l.sender.packetsRetransmitted, lessThanOrEqualTo(3));
    l.dispose();
  });
}
