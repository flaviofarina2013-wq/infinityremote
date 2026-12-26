import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/services/host_session_controller.dart';
import 'package:pc_host_app/services/pc_controller_service.dart';

const _video = MethodChannel('com.remotecontrol/video_pipeline');

Datagram _dg(Uint8List data) =>
    Datagram(data, InternetAddress('192.168.1.50'), 40000);

/// PunchInit v2 per l'host (stesso formato usato in lifecycle_test).
Datagram _punchInit() {
  final b = ByteData(33)
    ..setUint8(0, 0x52)
    ..setUint8(1, 0x56)
    ..setUint8(2, 2)
    ..setUint8(3, 6)
    ..setUint32(4, 123456789, Endian.big)
    ..setUint32(8, 0x7f000001)
    ..setUint16(12, 40000, Endian.big)
    ..setUint32(14, 0xC0A80132)
    ..setUint16(18, 40000, Endian.big)
    ..setUint32(20, 101, Endian.big)
    ..setUint32(24, 1, Endian.big)
    ..setUint8(28, 1)
    ..setUint32(29, 1, Endian.big);
  return _dg(b.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(_video, (call) async {
      calls.add(call);
      return true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_video, null));

  Iterable<MethodCall> named(String n) => calls.where((c) => c.method == n);

  Future<HostSessionController> punchedHost(WidgetTester tester) async {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    h.debugSetFfmpegPath('mock');
    h.debugHandleDatagram(_punchInit());
    await tester.pump();
    return h;
  }

  /// Messaggio del controller così come arriva sul filo.
  Datagram control(int action, int value) {
    late Uint8List wire;
    final k = KcpSession(convId: 101, outputCallback: (d) => wire = d);
    k.send(RvProtocol.encodeStreamControl(action: action, value: value));
    k.dispose();
    return _dg(wire);
  }

  testWidgets('la pipeline video parte durante l\'aggancio e viene riusata', (
    tester,
  ) async {
    final h = await punchedHost(tester);
    try {
      expect(h.connectionState, HostConnectionState.punching);
      expect(h.debugSentCount, greaterThan(0), reason: 'primo probe subito');
      expect(named('start').length, 1);
      expect((named('start').single.arguments as Map)['codec'],
          RvProtocol.codecH264);
      expect(h.debugStreaming, false);

      h.debugHandleDatagram(control(RvProtocol.ctrlSetCodecH264, 0));
      await tester.pump(const Duration(milliseconds: 20));
      expect(h.debugStreaming, true);
      expect(h.debugUsingNativeVideo, true);
      expect(named('start').length, 1, reason: 'nessun secondo avvio');
      expect(named('requestKeyframe').length, 1);
    } finally {
      h.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('codec diverso da quello previsto: riparte con quello giusto', (
    tester,
  ) async {
    final h = await punchedHost(tester);
    try {
      h.debugHandleDatagram(control(RvProtocol.ctrlSetCodecH265, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(named('stop').length, 1);
      expect(named('start').length, 2);
      expect((named('start').last.arguments as Map)['codec'],
          RvProtocol.codecH265);
    } finally {
      h.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('aggancio annullato: la pipeline anticipata viene fermata', (
    tester,
  ) async {
    final h = await punchedHost(tester);
    try {
      expect(named('start').length, 1);
      h.disconnectActiveClient();
      await tester.pump();
      expect(named('stop').length, 1);
      expect(h.debugStreaming, false);
    } finally {
      h.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('ConnectReq persa: si ritenta senza aspettare 8 secondi', (
    tester,
  ) async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.debugSentCount, 1);
      await tester.pump(const Duration(milliseconds: 450));
      expect(c.debugSentCount, 2);
      expect(c.debugAttemptId, 1, reason: 'stesso tentativo per il server');
    } finally {
      c.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  });

  test('peer con due schede di rete: i due percorsi valgono entrambi', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    try {
      h.debugHandleDatagram(_punchInit());
      Uint8List probe() {
        final b = ByteData(KcpSession.headerSize)
          ..setUint32(0, 101, Endian.little)
          ..setUint8(4, KcpSession.cmdWask)
          ..setUint16(6, 512, Endian.little);
        return b.buffer.asUint8List();
      }

      Datagram from(String ip, int port) =>
          Datagram(probe(), InternetAddress(ip), port);

      DateTime seen = DateTime(2026);
      h.debugSetClock(() => seen);
      bool accepted(Datagram d) {
        seen = seen.add(const Duration(seconds: 1));
        h.debugHandleDatagram(d);
        return h.debugLastPeerKcpAt == seen;
      }

      // Si aggancia sull'indirizzo VPN, poi i pacchetti arrivano dalla LAN.
      expect(accepted(from('100.64.10.20', 40000)), true);
      expect(accepted(from('192.168.1.50', 40000)), true);
      expect(accepted(from('192.168.1.77', 40000)), true);
      // Estranei: porta diversa o indirizzo pubblico mai annunciato.
      expect(accepted(from('192.168.1.50', 9999)), false);
      expect(accepted(from('8.8.8.8', 40000)), false);
    } finally {
      h.dispose();
    }
  });
}
