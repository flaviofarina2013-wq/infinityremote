import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_fec.dart';
import 'package:pc_host_app/network/kcp_transport.dart';

void main() {
  test('la parità XOR ricostruisce il segmento mancante', () {
    final a = Uint8List.fromList([1, 2, 3, 4]);
    final b = Uint8List.fromList([10, 20, 30, 40]);
    final c = Uint8List.fromList([7, 7, 7, 7]);
    final parity = KcpFec.parity([a, b, c], 4);
    final recovered = KcpFec.recover(parity, [a, c]);
    expect(recovered, equals(b));
  });

  test('il mittente invia parità FEC per i frame video', () {
    final packets = <Uint8List>[];
    final kcp = KcpSession(
      convId: 7,
      outputCallback: packets.add,
      mtu: 1200,
      intervalMs: 5,
    );
    kcp.setSendBudget(8000000);
    kcp.fecGroupSize = 8;

    const mss = 1200 - KcpSession.headerSize;
    final data = Uint8List(mss * 20);
    for (int i = 0; i < data.length; i++) {
      data[i] = (i * 31 + 7) & 0xFF;
    }
    expect(kcp.send(data, fec: true), KcpSendResult.accepted);
    kcp.flush();

    final pushes = <int, Uint8List>{};
    final fecs = <int, ({int count, int firstFrg, Uint8List parity})>{};
    for (final packet in packets) {
      final bd = ByteData.sublistView(packet);
      int offset = 0;
      while (offset + KcpSession.headerSize <= packet.length) {
        final cmd = bd.getUint8(offset + 4);
        final frg = bd.getUint8(offset + 5);
        final sn = bd.getUint32(offset + 12, Endian.little);
        final una = bd.getUint32(offset + 16, Endian.little);
        final len = bd.getUint32(offset + 20, Endian.little);
        final payload = packet.sublist(
          offset + KcpSession.headerSize,
          offset + KcpSession.headerSize + len,
        );
        if (cmd == KcpSession.cmdPush) pushes[sn] = payload;
        if (cmd == KcpSession.cmdFec) {
          fecs[sn] = (count: frg, firstFrg: una, parity: payload);
        }
        offset += KcpSession.headerSize + len;
      }
    }

    expect(fecs, isNotEmpty);
    final base = fecs.keys.first;
    final entry = fecs[base]!;
    expect(entry.count, 8);
    expect(entry.firstFrg, 19);

    final present = <Uint8List>[];
    for (int i = 0; i < entry.count; i++) {
      if (i == 3) continue;
      present.add(pushes[base + i]!);
    }
    final recovered = KcpFec.recover(entry.parity, present);
    expect(recovered, equals(pushes[base + 3]));

    kcp.dispose();
  });

  test('un keyframe 1080p da 240 KB viaggia intero con FEC incrementale', () async {
    const mss = 1200 - KcpSession.headerSize;
    final payload = Uint8List(240 * 1024);
    for (int i = 0; i < payload.length; i++) {
      payload[i] = (i * 13 + 5) & 0xFF;
    }
    final wire = <Uint8List>[];
    final received = <Uint8List>[];
    late KcpSession host;
    late KcpSession phone;
    phone = KcpSession(
      convId: 0x1080,
      outputCallback: (pkt) => host.input(pkt),
      onMessageReceived: received.add,
      mtu: 1200,
      intervalMs: 5,
    );
    host = KcpSession(
      convId: 0x1080,
      outputCallback: (pkt) {
        wire.add(pkt);
        phone.input(pkt);
      },
      mtu: 1200,
      intervalMs: 5,
    );
    host.setSendBudget(8000000);
    host.maxQueuedBytes = 1000000;
    host.fecGroupSize = 8;

    expect(payload.length ~/ mss, greaterThan(200));
    expect(host.send(payload, keyframe: true, fec: true), KcpSendResult.accepted);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (received.isEmpty && DateTime.now().isBefore(deadline)) {
      host.flush();
      phone.flush();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(received.length, 1);
    expect(received.first, equals(payload));
    // La parità deve partire insieme ai primi gruppi, non solo a fine frame.
    final fecCount = wire.where(
      (p) => p.length > 4 && p[4] == KcpSession.cmdFec,
    ).length;
    expect(fecCount, greaterThanOrEqualTo(25));
    host.dispose();
    phone.dispose();
  });

  test('senza FEC non ci sono pacchetti di parità', () {
    final packets = <Uint8List>[];
    final kcp = KcpSession(
      convId: 8,
      outputCallback: packets.add,
      mtu: 1200,
      intervalMs: 5,
    );
    kcp.setSendBudget(8000000);
    final data = Uint8List((1200 - KcpSession.headerSize) * 10);
    expect(kcp.send(data, fec: true), KcpSendResult.accepted);
    kcp.flush();
    final hasFec = packets.any(
      (p) => p.length > 4 && p[4] == KcpSession.cmdFec,
    );
    expect(hasFec, isFalse);
    kcp.dispose();
  });
}
