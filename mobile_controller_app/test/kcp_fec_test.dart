import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/network/kcp_fec.dart';
import 'package:mobile_controller_app/network/kcp_transport.dart';

void main() {
  test('la parità XOR ricostruisce il segmento mancante', () {
    final a = Uint8List.fromList([1, 2, 3, 4]);
    final b = Uint8List.fromList([10, 20, 30, 40]);
    final c = Uint8List.fromList([7, 7, 7, 7]);
    final parity = KcpFec.parity([a, b, c], 4);
    final recovered = KcpFec.recover(parity, [a, c]);
    expect(recovered, equals(b));
  });

  test('un segmento perso viene ricostruito dalla parità', () {
    const mss = 1200 - KcpSession.overhead;
    final data = Uint8List(mss * 20);
    for (int i = 0; i < data.length; i++) {
      data[i] = (i * 17 + 3) & 0xFF;
    }

    final wire = <Uint8List>[];
    final sender = KcpSession(conv: 9, onOutput: wire.add, mtu: 1200);
    final receiver = KcpSession(conv: 9, onOutput: (_) {}, mtu: 1200);

    expect(sender.send(data), 0);
    sender.update(1000);

    // Individua il datagramma che contiene il segmento SN=3 e simulane la
    // perdita: è il primo segmento del gruppo FEC 0..7.
    int droppedIndex = -1;
    for (int i = 0; i < wire.length; i++) {
      final bd = ByteData.sublistView(wire[i]);
      if (wire[i].length >= KcpSession.overhead &&
          bd.getUint8(4) == KcpSession.cmdPush &&
          bd.getUint32(12, Endian.little) == 3) {
        droppedIndex = i;
        break;
      }
    }
    expect(droppedIndex, isNot(-1));

    for (int i = 0; i < wire.length; i++) {
      if (i == droppedIndex) continue;
      receiver.input(wire[i]);
    }
    expect(receiver.recv(), isNull);

    // Parità del gruppo 0..7, come la invierebbe il PC.
    final parity = KcpFec.parity(
      [for (int i = 0; i < 8; i++) data.sublist(i * mss, (i + 1) * mss)],
      mss,
    );
    final packet = Uint8List(KcpSession.overhead + mss);
    final bd = ByteData.sublistView(packet);
    bd.setUint32(0, 9, Endian.little);
    bd.setUint8(4, KcpSession.cmdFec);
    bd.setUint8(5, 8); // segmenti coperti
    bd.setUint16(6, 256, Endian.little);
    bd.setUint32(8, 0, Endian.little);
    bd.setUint32(12, 0, Endian.little); // base SN
    bd.setUint32(16, 19, Endian.little); // frg del primo segmento
    bd.setUint32(20, mss, Endian.little);
    packet.setRange(KcpSession.overhead, packet.length, parity);
    receiver.input(packet);

    final message = receiver.recv();
    expect(message, isNotNull);
    expect(message, equals(data));
  });
}
