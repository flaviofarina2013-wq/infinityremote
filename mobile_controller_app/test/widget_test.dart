import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/input/coordinate_mapper.dart';
import 'package:mobile_controller_app/input/gamepad_mapper.dart';
import 'package:mobile_controller_app/main.dart';
import 'package:mobile_controller_app/network/kcp_transport.dart';
import 'package:mobile_controller_app/protocol/rv_protocol.dart';

void main() {
  group('RvProtocol binary wire compatibility', () {
    test('RegisterReq & RegisterAck roundtrip', () {
      final token = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
      final passHash = Uint8List.fromList(
        List<int>.generate(32, (i) => i + 10),
      );
      final pkt = RvProtocol.encodeRegisterReq(
        token16: token,
        deviceType: RvProtocol.deviceMobileController,
        lanIp: '192.168.1.55',
        lanPort: 54321,
        passHash32: passHash,
      );
      expect(pkt.length, 59);
      expect(pkt[0], 0x52);
      expect(pkt[1], 0x56);
      expect(pkt[2], RvProtocol.version);
      expect(pkt[2], 0x02);
      expect(pkt[3], RvProtocol.opRegisterReq);
      expect(pkt[20], RvProtocol.deviceMobileController);
      expect(pkt.sublist(21, 25), [192, 168, 1, 55]);

      // Simula RegisterAck dal server Rust
      final ackBytes = Uint8List(15);
      final bd = ByteData.sublistView(ackBytes);
      ackBytes[0] = 0x52;
      ackBytes[1] = 0x56;
      ackBytes[2] = RvProtocol.version;
      ackBytes[3] = RvProtocol.opRegisterAck;
      bd.setUint32(4, 123456789, Endian.big);
      ackBytes.setRange(8, 12, [93, 44, 12, 8]);
      bd.setUint16(12, 41234, Endian.big);
      ackBytes[14] = 0;

      final parsed = RvProtocol.parse(ackBytes);
      expect(parsed, isA<RegisterAckPacket>());
      final ack = parsed! as RegisterAckPacket;
      expect(ack.assignedId, 123456789);
      expect(ack.publicIp, '93.44.12.8');
      expect(ack.publicPort, 41234);
      expect(ack.status, 0);
    });

    test('DiscoverReq & DiscoverAck (LAN auto-discovery)', () {
      final req = RvProtocol.encodeDiscoverReq();
      expect(req, [0x52, 0x56, RvProtocol.version, RvProtocol.opDiscoverReq]);

      final ackBytes = Uint8List(6);
      final bd = ByteData.sublistView(ackBytes);
      ackBytes[0] = 0x52;
      ackBytes[1] = 0x56;
      ackBytes[2] = RvProtocol.version;
      ackBytes[3] = RvProtocol.opDiscoverAck;
      bd.setUint16(4, 21116, Endian.big);

      final parsed = RvProtocol.parse(ackBytes);
      expect(parsed, isA<DiscoverAckPacket>());
      expect((parsed! as DiscoverAckPacket).serverPort, 21116);
    });

    test('VideoFrame & InputEvent encoding/parsing', () {
      final frameBytes = RvProtocol.encodeVideoFrame(
        codec: RvProtocol.codecAv1,
        isKeyframe: true,
        width: 1920,
        height: 1080,
        frameSeq: 42,
        ptsUs: 987654321,
        payload: Uint8List.fromList([0xAA, 0xBB, 0xCC]),
      );
      final vf = RvProtocol.parseVideoFrame(frameBytes);
      expect(vf, isNotNull);
      expect(vf!.codec, RvProtocol.codecAv1);
      expect(vf.isKeyframe, isTrue);
      expect(vf.width, 1920);
      expect(vf.height, 1080);
      expect(vf.frameSeq, 42);
      expect(vf.payload, [0xAA, 0xBB, 0xCC]);

      final textEvt = RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputTextUtf8,
        textUtf8: 'Ciao PC!',
      );
      expect(textEvt[0], RvProtocol.msgInputEvent);
      expect(textEvt[1], RvProtocol.inputTextUtf8);
    });
  });

  group('GamepadMapper', () {
    test('A/B sono click mouse, X/Y e Start sono tasti Windows', () {
      expect(GamepadMapper.mouseButtonForButton(96), 1);
      expect(GamepadMapper.mouseButtonForButton(97), 2);
      expect(GamepadMapper.mouseButtonForButton(100), 0);
      expect(GamepadMapper.virtualKeyForButton(99), 0x20);
      expect(GamepadMapper.virtualKeyForButton(100), 0x1B);
      expect(GamepadMapper.virtualKeyForButton(108), 0x0D);
      expect(GamepadMapper.virtualKeyForButton(19), 0x26);
      expect(GamepadMapper.virtualKeyForButton(999), 0);
    });

    test('zona morta della levetta', () {
      expect(GamepadMapper.applyDeadZone(0.10), 0.0);
      expect(GamepadMapper.applyDeadZone(-0.14), 0.0);
      expect(GamepadMapper.applyDeadZone(0.8), 0.8);
      expect(GamepadMapper.applyDeadZone(2.0), 1.0);
    });
  });

  group('KcpSession loopback reliability', () {
    test('Transfers fragmented multi-packet frame intact', () {
      final wireAtoB = <Uint8List>[];
      final wireBtoA = <Uint8List>[];
      final received = <Uint8List>[];

      final sender = KcpSession(
        convId: 777,
        outputCallback: wireAtoB.add,
        mtu: 1350,
        intervalMs: 5,
      );
      final receiver = KcpSession(
        convId: 777,
        outputCallback: wireBtoA.add,
        onMessageReceived: received.add,
        mtu: 1350,
        intervalMs: 5,
      );

      final largePayload = Uint8List.fromList(
        List<int>.generate(4500, (i) => i & 0xFF),
      );
      expect(sender.send(largePayload), isTrue);

      sender.flush();
      for (final pkt in wireAtoB) {
        receiver.input(pkt);
      }
      receiver.flush();
      for (final ack in wireBtoA) {
        sender.input(ack);
      }

      expect(received.length, 1);
      expect(received.first.length, 4500);
      expect(received.first, largePayload);
      sender.dispose();
      receiver.dispose();
    });
  });

  group('RemoteCoordinateMapper', () {
    test('Maps letterboxed touch accurately to 0..65535', () {
      // Schermo telefono 1000x1000, stream PC 16:9 (1920x1080 -> rect height 562.5, top 218.75)
      const container = Size(1000, 1000);
      final rect = RemoteCoordinateMapper.computeVideoRect(
        containerSize: container,
        videoWidth: 1920,
        videoHeight: 1080,
      );
      expect(rect.left, closeTo(0, 0.01));
      expect(rect.width, closeTo(1000, 0.01));
      expect(rect.top, closeTo(218.75, 0.01));

      final center = RemoteCoordinateMapper.mapTouchToNormalized(
        localPosition: const Offset(500, 500),
        containerSize: container,
        videoWidth: 1920,
        videoHeight: 1080,
      );
      expect(center.xNorm, 32768);
      expect(center.yNorm, 32768);
    });
  });

  testWidgets('MobileControllerApp renders home screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MobileControllerApp(autoConnect: false));
    await tester.pump();

    expect(find.text('InfinityRemote'), findsOneWidget);
    expect(find.text('CONTROLLA UN PC O UN TELEFONO'), findsOneWidget);
    expect(find.text('CONNETTI AL PC'), findsOneWidget);
  });
}
