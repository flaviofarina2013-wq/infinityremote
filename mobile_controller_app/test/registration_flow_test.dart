import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/protocol/rv_protocol.dart';
import 'package:mobile_controller_app/services/controller_session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('il controller parte a 4 Mbps per non saturare la rete', () {
    final service = ControllerSessionService();
    try {
      expect(service.targetBitrateKbps, 4000);
    } finally {
      service.dispose();
    }
  });

  test(
    'la registrazione ritenta finché arriva RegisterAck',
    () async {
      final server = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final registerRequests = <int>[];

      server.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = server.receive()) != null) {
          final data = dg!.data;
          if (!RvProtocol.isRvPacket(data) ||
              data[3] != RvProtocol.opRegisterReq) {
            continue;
          }
          registerRequests.add(dg.port);
          // Ignora il primo invio: il client deve ritentare da solo.
          if (registerRequests.length == 1) continue;

          final ack = Uint8List(15);
          final bd = ByteData.sublistView(ack);
          ack[0] = 0x52;
          ack[1] = 0x56;
          ack[2] = 0x01;
          ack[3] = RvProtocol.opRegisterAck;
          bd.setUint32(4, 123456789, Endian.big);
          ack.setRange(8, 12, [127, 0, 0, 1]);
          bd.setUint16(12, 21116, Endian.big);
          ack[14] = 0;
          server.send(ack, dg.address, dg.port);
        }
      });

      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final hostIp = interfaces
          .expand((i) => i.addresses)
          .map((a) => a.address)
          .firstWhere((ip) => !ip.startsWith('169.254.'), orElse: () => '');

      if (hostIp.isEmpty) {
        server.close();
        return;
      }

      final service = ControllerSessionService();
      final ok = await service.registerWithRendezVous(
        host: hostIp,
        port: server.port,
      );

      expect(ok, isTrue);
      expect(registerRequests.length, greaterThanOrEqualTo(2));
      expect(service.myDeviceId, 123456789);
      expect(service.connectionState, ControllerConnectionState.readyOnline);

      service.dispose();
      server.close();
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
