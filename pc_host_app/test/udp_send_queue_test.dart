import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/udp_send_queue.dart';

void main() {
  final address = InternetAddress.loopbackIPv4;

  test('i datagrammi rifiutati dal socket vengono ritentati e non persi', () async {
    // Simula il buffer del kernel pieno: ogni datagramma viene rifiutato
    // (send == 0) per le prime 3 volte, poi accettato.
    final delivered = <int>[];
    final attempts = <int, int>{};
    final queue = UdpSendQueue.withSender((data, address, port) {
      final id = ByteData.sublistView(data).getUint32(0, Endian.big);
      final tries = (attempts[id] ?? 0) + 1;
      attempts[id] = tries;
      if (tries < 4) return 0;
      delivered.add(id);
      return data.length;
    });

    for (int i = 0; i < 10; i++) {
      final payload = Uint8List(8);
      ByteData.sublistView(payload).setUint32(0, i, Endian.big);
      queue.send(payload, address, 1234);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(delivered, List<int>.generate(10, (i) => i));
    expect(queue.dropped, 0);
    expect(queue.queued, 0);
    expect(queue.retries, 30, reason: '3 rifiuti per ciascun datagramma');
  });

  test('una coda satura scarta i datagrammi invece di crescere senza limite', () async {
    // Socket sempre occupato: niente viene mai accettato.
    final queue = UdpSendQueue.withSender(
      (data, address, port) => 0,
      maxQueued: 4,
    );

    for (int i = 0; i < 10; i++) {
      queue.send(Uint8List(8), address, 1234);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(queue.dropped, greaterThan(0));
    expect(queue.queued, lessThanOrEqualTo(4));
  });
}
