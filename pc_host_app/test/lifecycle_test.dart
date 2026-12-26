import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException, StandardMethodCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/audio/native_audio_pipeline.dart';
import 'package:pc_host_app/native/pc_controller_bridge.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/services/host_session_controller.dart';
import 'package:pc_host_app/services/pc_controller_service.dart';
import 'package:pc_host_app/video/native_video_pipeline.dart';
import 'package:pc_host_app/video/video_encoder.dart';

Datagram fixture(Uint8List data) =>
    Datagram(data, InternetAddress.loopbackIPv4, 21116);

// PunchInit v2 con attempt_id (33 byte).
Datagram opening(int sid, bool host, int attempt) {
  final b = ByteData(33)
    ..setUint16(0, 0x5256)
    ..setUint8(2, 2)
    ..setUint8(3, 6)
    ..setUint32(4, 123456789)
    ..setUint32(20, 100 + sid)
    ..setUint32(24, sid)
    ..setUint8(28, host ? 1 : 2)
    ..setUint32(29, attempt);
  return fixture(b.buffer.asUint8List());
}

// PunchInit v2 con peer, conversazione e ruolo espliciti.
Datagram punchInitRaw({
  required int peerId,
  required int convId,
  required int sessionId,
  required int role,
  required int attemptId,
}) {
  final b = ByteData(33)
    ..setUint16(0, 0x5256)
    ..setUint8(2, 2)
    ..setUint8(3, 6)
    ..setUint32(4, peerId)
    ..setUint32(20, convId)
    ..setUint32(24, sessionId)
    ..setUint8(28, role)
    ..setUint32(29, attemptId);
  return fixture(b.buffer.asUint8List());
}

// ConnectErr v2: magic+versione+op (4) + target BE@4 + codice@8 + attempt BE@9.
Datagram connectErrRaw(int target, int code, int attempt) {
  final b = ByteData(13)
    ..setUint8(0, 0x52)
    ..setUint8(1, 0x56)
    ..setUint8(2, 2)
    ..setUint8(3, 7)
    ..setUint32(4, target, Endian.big)
    ..setUint8(8, code)
    ..setUint32(9, attempt, Endian.big);
  return fixture(b.buffer.asUint8List());
}

// RelayOpenAck v2: peer BE@4, conv BE@8, session BE@12, status@16 (17 byte).
Datagram relayOpenAckRaw(int peerId, int convId, int sessionId, int status) {
  final b = ByteData(17)
    ..setUint8(0, 0x52)
    ..setUint8(1, 0x56)
    ..setUint8(2, 2)
    ..setUint8(3, 9)
    ..setUint32(4, peerId, Endian.big)
    ..setUint32(8, convId, Endian.big)
    ..setUint32(12, sessionId, Endian.big)
    ..setUint8(16, status);
  return fixture(b.buffer.asUint8List());
}

// Intestazione KCP di 24 byte (probe wask): non e' un pacchetto RV.
Uint8List kcpProbe(int convId) {
  final b = ByteData(KcpSession.headerSize)
    ..setUint32(0, convId, Endian.little)
    ..setUint8(4, KcpSession.cmdWask)
    ..setUint16(6, 512, Endian.little);
  return b.buffer.asUint8List();
}

Datagram relayDataRaw({
  required int sourceId,
  required int targetId,
  required int sessionId,
  required int convId,
}) {
  return fixture(
    RvProtocol.encodeRelayKcpData(
      sourceId: sourceId,
      targetId: targetId,
      sessionId: sessionId,
      kcpFrame: kcpProbe(convId),
    ),
  );
}

// RegisterAck v2: assigned BE@4, ip@8, porta BE@12, status@14,
// instance_id BE@15 (23 byte).
Datagram registerAckRaw(int assignedId, int instanceId) {
  final b = ByteData(23)
    ..setUint8(0, 0x52)
    ..setUint8(1, 0x56)
    ..setUint8(2, 2)
    ..setUint8(3, 2)
    ..setUint32(4, assignedId, Endian.big)
    ..setUint32(8, 0x7f000001)
    ..setUint16(12, 21116, Endian.big)
    ..setUint8(14, 0)
    ..setUint64(15, instanceId);
  return fixture(b.buffer.asUint8List());
}

Uint8List videoFrame({
  required int seq,
  bool keyframe = true,
  int codec = RvProtocol.codecH264,
}) {
  return RvProtocol.encodeVideoFrame(
    codec: codec,
    isKeyframe: keyframe,
    width: 640,
    height: 480,
    frameSeq: seq,
    ptsUs: seq * 1000,
    payload: Uint8List(16),
  );
}

void mockChannel(String name, Future<Object?> Function(MethodCall call) fn) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(MethodChannel(name), fn);
}

void clearChannel(String name) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(MethodChannel(name), null);
}

Future<void> platformCall(
  WidgetTester tester,
  String channel,
  String method,
  Object? args,
) async {
  final data = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, args),
  );
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channel, data, (_) {});
  await tester.pump();
}


List<Uint8List> kcpPushPayloads(List<Uint8List> packets) {
  final out = <Uint8List>[];
  for (final p in packets) {
    final bd = ByteData.sublistView(p);
    var off = 0;
    while (off + KcpSession.headerSize <= p.length) {
      final cmd = bd.getUint8(off + 4);
      final len = bd.getUint32(off + 20, Endian.little);
      final start = off + KcpSession.headerSize;
      if (start + len > p.length) break;
      if (cmd == KcpSession.cmdPush) {
        out.add(Uint8List.fromList(p.sublist(start, start + len)));
      }
      off = start + len;
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final accepted in [true, false]) {
    test('decoder accepts first keyframe=$accepted', () async {
      const channel = MethodChannel('com.remotecontrol/controller_bridge');
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var pushes = 0;
      m.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'pushVideoFrame') {
          pushes++;
          return accepted ? 'accepted' : 'error';
        }
        return true;
      });
      final c = PcControllerService();
      try {
        expect(await c.debugStartSession(), true);
        c.debugHandleAppMessage(
          RvProtocol.encodeVideoFrame(
            codec: 3,
            isKeyframe: true,
            width: 640,
            height: 480,
            frameSeq: 1,
            ptsUs: 1,
            payload: Uint8List(16),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(pushes, 1);
        expect(c.debugWaitingForKeyframe, !accepted);
      } finally {
        c.dispose();
        m.setMockMethodCallHandler(channel, null);
      }
    });
  }

  for (final host in [true, false]) {
    for (final scenario in ['duplicate', 'close', 'late', 'old']) {
      test('host=$host scenario=$scenario', () {
        final h = HostSessionController()
          ..myDeviceId = 987654321
          ..connectionState = HostConnectionState.readyOnline;
        final c = PcControllerService()
          ..myDeviceId = 987654321
          ..targetHostId = 123456789
          ..connectionState = PcControllerState.connecting;
        void emit(Datagram dg) {
          if (host) {
            h.debugHandleDatagram(dg);
          } else {
            c.debugHandleDatagram(dg);
          }
        }

        int? conv() => host ? h.activeConvId : c.activeConvId;
        try {
          if (!host) c.debugSetAttempt(1);
          emit(opening(1, host, 1));
          expect(conv(), 101);
          if (scenario == 'duplicate') {
            emit(opening(1, host, 1));
            expect(conv(), 101);
          } else if (scenario == 'close') {
            emit(
              fixture(
                RvProtocol.encodeDisconnectNotify(
                  sourceId: 123456789,
                  targetId: 987654321,
                  sessionId: 1,
                ),
              ),
            );
            expect(conv(), isNull);
          } else {
            if (host) {
              h.disconnectActiveClient();
            } else {
              c.disconnectFromHost();
            }
            expect(conv(), isNull);
            if (scenario == 'old') {
              if (host) {
                emit(opening(2, true, 2));
              } else {
                c.connectionState = PcControllerState.connecting;
                c.targetHostId = 123456789;
                c.debugSetAttempt(2);
                emit(opening(2, false, 2));
              }
              expect(conv(), 102);
            }
            emit(opening(1, host, 1));
            expect(conv(), scenario == 'old' ? 102 : null);
          }
        } finally {
          h.dispose();
          c.dispose();
        }
      });
    }
  }

  // ---------------------------------------------------------------------
  // S1 - correlazione di ConnectErr, eventi relay, KCP diretto e ruoli.
  // ---------------------------------------------------------------------

  test('S1 ConnectErr con tentativo vecchio o target errato ignorato', () async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.connectionState, PcControllerState.connecting);
      expect(c.debugAttemptId, 1);
      expect(c.debugConnectTimerActive, true);

      // Tentativo vecchio (attempt 0) e target diverso: non correlati.
      c.debugHandleDatagram(
        connectErrRaw(123456789, RvProtocol.errPeerOffline, 0),
      );
      expect(c.connectionState, PcControllerState.connecting);
      expect(c.debugAttemptId, 1);
      expect(c.debugConnectTimerActive, true);
      expect(c.statusError, isNull);

      c.debugHandleDatagram(
        connectErrRaw(111111111, RvProtocol.errPeerOffline, 1),
      );
      expect(c.connectionState, PcControllerState.connecting);
      expect(c.debugAttemptId, 1);
      expect(c.debugConnectTimerActive, true);
      expect(c.statusError, isNull);

      // Correlato: chiude il tentativo e torna disponibile.
      c.debugHandleDatagram(
        connectErrRaw(123456789, RvProtocol.errPeerOffline, 1),
      );
      expect(c.connectionState, PcControllerState.readyOnline);
      expect(c.statusError, isNotNull);
      expect(c.debugTimersCleared, true);
    } finally {
      c.dispose();
    }
  });

  testWidgets('S1 controller ignora RelayOpenAck senza KCP', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return call.method == 'startSession' ? false : null;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.punching,
    );
    try {
      c.debugHandleDatagram(relayOpenAckRaw(123456789, 101, 5, 0));
      await tester.pump();
      await tester.pump();
      expect(c.connectionState, PcControllerState.punching);
      expect(c.debugUseRelay, false);
      expect(c.debugHasKcp, false);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S1 controller ignora RelayKcpData senza KCP', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return call.method == 'startSession' ? false : null;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.punching,
    );
    try {
      c.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 987654321,
          sessionId: 5,
          convId: 101,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(c.connectionState, PcControllerState.punching);
      expect(c.debugUseRelay, false);
      expect(c.debugHasKcp, false);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  test('S1 controller ignora RelayKcpData con target errato', () {
    final c = PcControllerService();
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.connectedP2pLan,
      useRelay: false,
    );
    c.debugSetKcp(KcpSession(convId: 101, outputCallback: (_) {}));
    try {
      c.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 111111111,
          sessionId: 5,
          convId: 101,
        ),
      );
      expect(c.debugUseRelay, false);
      expect(c.activeConvId, 101);
      expect(c.connectionState, PcControllerState.connectedP2pLan);
    } finally {
      c.dispose();
    }
  });

  test('S1 controller ignora DisconnectNotify con target errato', () {
    final c = PcControllerService();
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.connectedP2pLan,
    );
    c.debugSetKcp(KcpSession(convId: 101, outputCallback: (_) {}));
    try {
      c.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 111111111,
            sessionId: 5,
          ),
        ),
      );
      expect(c.activeConvId, 101);
      expect(c.debugActiveSessionId, 5);
      expect(c.debugHasKcp, true);
    } finally {
      c.dispose();
    }
  });

  testWidgets('S1 controller ignora KCP diretto senza KCP', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return call.method == 'startSession' ? false : null;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.punching,
    );
    try {
      c.debugHandleDatagram(fixture(kcpProbe(101)));
      await tester.pump();
      await tester.pump();
      expect(c.connectionState, PcControllerState.punching);
      expect(c.debugPeerDirectIp, isNull);
      expect(c.debugPeerDirectPort, isNull);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  test('S1 host ignora RelayOpenAck senza KCP', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.punching;
    h.debugSetSession(
      remotePeerId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      useRelay: false,
    );
    try {
      h.debugHandleDatagram(relayOpenAckRaw(123456789, 101, 5, 0));
      expect(h.connectionState, HostConnectionState.punching);
      expect(h.debugUseRelay, false);
      expect(h.activeConvId, 101);
    } finally {
      h.dispose();
    }
  });

  test('S1 host ignora RelayKcpData senza KCP', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.punching;
    h.debugSetSession(
      remotePeerId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      useRelay: false,
    );
    try {
      h.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 987654321,
          sessionId: 5,
          convId: 101,
        ),
      );
      expect(h.connectionState, HostConnectionState.punching);
      expect(h.debugUseRelay, false);
      expect(h.activeConvId, 101);
    } finally {
      h.dispose();
    }
  });

  test('S1 host ignora RelayKcpData con target errato', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.connectedP2pLan;
    h.debugSetSession(
      remotePeerId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      useRelay: false,
      kcp: KcpSession(convId: 101, outputCallback: (_) {}),
    );
    try {
      h.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 111111111,
          sessionId: 5,
          convId: 101,
        ),
      );
      expect(h.debugUseRelay, false);
      expect(h.activeConvId, 101);
      expect(h.connectionState, HostConnectionState.connectedP2pLan);
    } finally {
      h.dispose();
    }
  });

  test('S1 host ignora DisconnectNotify con target errato', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.connectedP2pLan;
    h.debugSetSession(
      remotePeerId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      kcp: KcpSession(convId: 101, outputCallback: (_) {}),
    );
    try {
      h.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 111111111,
            sessionId: 5,
          ),
        ),
      );
      expect(h.activeConvId, 101);
      expect(h.debugActiveSessionId, 5);
    } finally {
      h.dispose();
    }
  });

  test('S1 host ignora KCP diretto senza KCP', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.punching;
    h.debugSetSession(
      remotePeerId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
    );
    try {
      h.debugHandleDatagram(fixture(kcpProbe(101)));
      expect(h.connectionState, HostConnectionState.punching);
      expect(h.activeConvId, 101);
    } finally {
      h.dispose();
    }
  });

  test('S1 controller ignora PunchInit con ruolo sbagliato', () {
    final c = PcControllerService();
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      state: PcControllerState.connecting,
      attemptId: 1,
    );
    try {
      // Al controller arriva role=Client (2); questo ha role=Host (1).
      c.debugHandleDatagram(opening(1, true, 1));
      expect(c.connectionState, PcControllerState.connecting);
      expect(c.activeConvId, isNull);
      expect(c.debugHasKcp, false);
    } finally {
      c.dispose();
    }
  });

  test('S1 host ignora PunchInit con ruolo sbagliato', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    try {
      // All'host arriva role=Host (1); questo ha role=Client (2).
      h.debugHandleDatagram(opening(1, false, 1));
      expect(h.activeConvId, isNull);
      expect(h.connectionState, HostConnectionState.readyOnline);
    } finally {
      h.dispose();
    }
  });

  testWidgets('S1 doppio clic Connetti non duplica il tentativo', (
    tester,
  ) async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.debugSentCount, 1);
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.debugSentCount, 1);
      expect(c.debugAttemptId, 1);
    } finally {
      c.dispose();
      await tester.pump();
    }
  });

  testWidgets('S1 annullamento senza risposta riporta a disponibile', (
    tester,
  ) async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.connectionState, PcControllerState.connecting);
      await tester.pump(const Duration(seconds: 9));
      expect(c.connectionState, PcControllerState.readyOnline);
      expect(c.statusError, isNotNull);
      expect(c.debugTimersCleared, true);
    } finally {
      c.dispose();
      await tester.pump();
    }
  });

  testWidgets('S1 scadenza complessiva dopo PunchInit controller', (
    tester,
  ) async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      c.debugHandleDatagram(opening(1, false, 1));
      expect(c.activeConvId, 101);
      expect(c.connectionState, PcControllerState.punching);
      await tester.pump(const Duration(seconds: 10));
      expect(c.connectionState, PcControllerState.readyOnline);
      expect(c.activeConvId, isNull);
      expect(c.debugHasKcp, false);
      expect(c.debugTimersCleared, true);
    } finally {
      c.dispose();
      await tester.pump();
    }
  });

  testWidgets('S1 scadenza complessiva dopo PunchInit host', (tester) async {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      expect(h.connectionState, HostConnectionState.punching);
      await tester.pump(const Duration(seconds: 10));
      expect(h.connectionState, HostConnectionState.readyOnline);
      expect(h.activeConvId, isNull);
      expect(h.debugTimersCleared, true);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  test('S1 richieste simultanee: host accetta solo la prima', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      h.debugHandleDatagram(
        punchInitRaw(
          peerId: 222222222,
          convId: 201,
          sessionId: 2,
          role: RvProtocol.roleHost,
          attemptId: 2,
        ),
      );
      expect(h.activeConvId, 101);
      expect(h.debugActiveSessionId, 1);
      expect(h.connectionState, HostConnectionState.punching);
    } finally {
      h.dispose();
    }
  });

  test('S1 richieste simultanee: controller tiene il primo PunchInit', () {
    final c = PcControllerService();
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      state: PcControllerState.connecting,
      attemptId: 1,
    );
    try {
      c.debugHandleDatagram(opening(1, false, 1));
      expect(c.activeConvId, 101);
      c.debugHandleDatagram(
        punchInitRaw(
          peerId: 123456789,
          convId: 201,
          sessionId: 2,
          role: RvProtocol.roleClient,
          attemptId: 2,
        ),
      );
      expect(c.activeConvId, 101);
      expect(c.debugActiveSessionId, 1);
      expect(c.connectionState, PcControllerState.punching);
    } finally {
      c.dispose();
    }
  });

  test('S1 riavvio server invalida le sessioni chiuse', () {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    try {
      h.debugHandleDatagram(registerAckRaw(987654321, 777));
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      h.disconnectActiveClient();
      expect(h.activeConvId, isNull);
      // Replica della sessione chiusa: ancora bloccata.
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, isNull);
      // Nuova istanza del server: la memoria delle sessioni chiuse si svuota.
      h.debugHandleDatagram(registerAckRaw(987654321, 888));
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      h.disconnectActiveClient();
    } finally {
      h.dispose();
    }
  });

  for (final host in [true, false]) {
    test('S1 eventi vecchi di A ignorati dopo B host=$host', () {
      final h = HostSessionController()
        ..myDeviceId = 987654321
        ..connectionState = HostConnectionState.readyOnline;
      final c = PcControllerService()
        ..myDeviceId = 987654321
        ..targetHostId = 123456789
        ..connectionState = PcControllerState.connecting;
      void emit(Datagram dg) {
        if (host) {
          h.debugHandleDatagram(dg);
        } else {
          c.debugHandleDatagram(dg);
        }
      }

      int? conv() => host ? h.activeConvId : c.activeConvId;
      int? sid() => host ? h.debugActiveSessionId : c.debugActiveSessionId;
      bool relay() => host ? h.debugUseRelay : c.debugUseRelay;
      try {
        if (!host) c.debugSetAttempt(1);
        emit(opening(1, host, 1));
        expect(conv(), 101);
        if (host) {
          h.disconnectActiveClient();
        } else {
          c.disconnectFromHost();
        }
        if (host) {
          emit(opening(2, true, 2));
        } else {
          c.connectionState = PcControllerState.connecting;
          c.targetHostId = 123456789;
          c.debugSetAttempt(2);
          emit(opening(2, false, 2));
        }
        expect(conv(), 102);
        expect(sid(), 2);

        // Eventi della sessione A (conv 101, session 1) dopo l'attivazione di B.
        emit(relayOpenAckRaw(123456789, 101, 1, 0));
        emit(
          relayDataRaw(
            sourceId: 123456789,
            targetId: 987654321,
            sessionId: 1,
            convId: 101,
          ),
        );
        emit(
          fixture(
            RvProtocol.encodeDisconnectNotify(
              sourceId: 123456789,
              targetId: 987654321,
              sessionId: 1,
            ),
          ),
        );
        expect(conv(), 102);
        expect(sid(), 2);
        expect(relay(), false);
        expect(
          host ? h.connectionState : c.connectionState,
          host
              ? HostConnectionState.punching
              : PcControllerState.punching,
        );
      } finally {
        h.dispose();
        c.dispose();
      }
    });
  }

  // ---------------------------------------------------------------------
  // V1 - esiti del decoder, conferma keyframe e watchdog host.
  // ---------------------------------------------------------------------

  testWidgets('V1 esiti del decoder distinti e contatori', (tester) async {
    final outcomes = [
      'accepted',
      'needIdr',
      'queueFull',
      'decoderInactive',
      'error',
    ];
    var push = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') return outcomes[push++];
      return true;
    });
    final c = PcControllerService();
    try {
      expect(await c.debugStartSession(), true);
      for (var seq = 1; seq <= 5; seq++) {
        c.debugHandleAppMessage(videoFrame(seq: seq));
        await tester.pump();
      }
      expect(push, 5);
      expect(c.debugFramesAccepted, 1);
      expect(c.debugFramesNeedIdr, 1);
      expect(c.debugFramesQueueFull, 1);
      expect(c.debugFramesDecoderInactive, 1);
      expect(c.debugFramesError, 1);
      expect(c.debugWaitingForKeyframe, true);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 errore del canale gestito come esito error', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') {
        throw PlatformException(code: 'decoder_fail');
      }
      return true;
    });
    final c = PcControllerService();
    try {
      expect(await c.debugStartSession(), true);
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugFramesError, 1);
      expect(c.debugWaitingForKeyframe, true);
      expect(
        c.debugLastPliAt!.isAfter(DateTime.fromMillisecondsSinceEpoch(0)),
        true,
      );
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 avvio lento non perde il primo IDR', (tester) async {
    var push = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') {
        return push++ == 0 ? 'decoderInactive' : 'accepted';
      }
      return true;
    });
    final c = PcControllerService();
    try {
      expect(await c.debugStartSession(), true);
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, true);
      expect(c.debugFramesDecoderInactive, 1);
      // Il decoder finisce l'avvio: il nuovo IDR viene accettato.
      c.debugHandleAppMessage(videoFrame(seq: 2));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, false);
      expect(c.debugFramesAccepted, 1);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 coda piena non conferma e chiede un nuovo IDR', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') return 'queueFull';
      return true;
    });
    final c = PcControllerService();
    try {
      expect(await c.debugStartSession(), true);
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugFramesQueueFull, 1);
      expect(c.debugFramesAccepted, 0);
      expect(c.debugWaitingForKeyframe, true);
      expect(
        c.debugLastPliAt!.isAfter(DateTime.fromMillisecondsSinceEpoch(0)),
        true,
      );
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 cambio codec scarta i dipendenti e attende un IDR', (
    tester,
  ) async {
    var pushes = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') {
        pushes++;
        return 'accepted';
      }
      return true;
    });
    final c = PcControllerService();
    try {
      expect(await c.debugStartSession(), true);
      c.debugHandleAppMessage(
        videoFrame(seq: 1, codec: RvProtocol.codecH264, keyframe: true),
      );
      await tester.pump();
      expect(pushes, 1);
      expect(c.debugWaitingForKeyframe, false);

      // Interframe del nuovo codec: riferimento mancante, va scartato.
      c.debugHandleAppMessage(
        videoFrame(seq: 2, codec: RvProtocol.codecVp9, keyframe: false),
      );
      await tester.pump();
      expect(pushes, 1);
      expect(c.debugWaitingForKeyframe, true);
      expect(
        c.debugLastPliAt!.isAfter(DateTime.fromMillisecondsSinceEpoch(0)),
        true,
      );

      // Il keyframe del nuovo codec riparte.
      c.debugHandleAppMessage(
        videoFrame(seq: 3, codec: RvProtocol.codecVp9, keyframe: true),
      );
      await tester.pump();
      expect(pushes, 2);
      expect(c.debugWaitingForKeyframe, false);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 esiti di vecchi decoder ignorati dopo la chiusura', (
    tester,
  ) async {
    final pending = <Completer<String>>[];
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') {
        final done = Completer<String>();
        pending.add(done);
        return done.future;
      }
      return true;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    try {
      expect(await c.debugStartSession(), true);
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: PcControllerState.connectedP2pLan,
        attemptId: 1,
      );
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(pending.length, 1);

      // Stop mentre il push e' ancora in corso.
      c.disconnectFromHost();
      pending[0].complete('accepted');
      await tester.pump();
      expect(c.debugFramesAccepted, 0);
      expect(c.debugWaitingForKeyframe, true);

      // Nuova sessione: l'errore del vecchio decoder non tocca i contatori.
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 6,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
      );
      expect(await c.debugStartSession(), true);
      c.debugHandleAppMessage(videoFrame(seq: 2));
      await tester.pump();
      expect(pending.length, 2);
      c.disconnectFromHost();
      pending[1].complete('error');
      await tester.pump();
      expect(c.debugFramesError, 0);
      expect(c.debugWaitingForKeyframe, true);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 push pendente durante dispose ignorato', (tester) async {
    final done = Completer<String>();
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') return done.future;
      return true;
    });
    final c = PcControllerService();
    await c.debugStartSession();
    c.debugHandleAppMessage(videoFrame(seq: 1));
    await tester.pump();
    c.dispose();
    done.complete('accepted');
    await tester.pump();
    expect(c.debugFramesAccepted, 0);
    expect(c.debugWaitingForKeyframe, true);
    clearChannel('com.remotecontrol/controller_bridge');
    await tester.pump();
  });

  testWidgets('V1 watchdog host non riavvia con coda satura', (tester) async {
    final now = DateTime(2026, 1, 1, 12);
    final h = HostSessionController();
    final kcp = KcpSession(convId: 101, outputCallback: (_) {});
    try {
      h.debugSetClock(() => now);
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: HostConnectionState.connectedP2pLan,
        kcp: kcp,
        streaming: true,
        usingNativeVideo: true,
        lastPeerKcpAt: now,
      );
      // Dati non ancora confermati: la coda non e' vuota.
      kcp.send(Uint8List(2000));
      expect(kcp.pendingSendSegments, greaterThan(0));
      h.debugSetZeroFpsSeconds(4);
      h.debugRunStatsTick();
      expect(h.debugRestartCount, 0);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  // ---------------------------------------------------------------------
  // S1 - correlazione delle callback e identita' della pipeline.
  // ---------------------------------------------------------------------

  testWidgets('S1 callback input nativa di sessione vecchia ignorata', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'getStats') {
        return {
          'decoded': 0,
          'presented': 0,
          'width': 640,
          'height': 480,
          'audio': false,
          'active': true,
        };
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService();
    c.debugSetFfmpegPath('mock');
    final sentA = <Uint8List>[];
    final sentB = <Uint8List>[];
    final kcpA = KcpSession(convId: 101, outputCallback: sentA.add);
    final kcpB = KcpSession(convId: 102, outputCallback: sentB.add);
    try {
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 101,
        activeSessionId: 1,
        state: PcControllerState.connectedP2pLan,
        attemptId: 1,
      );
      c.debugSetKcp(kcpA);
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      final oldInput = c.debugNativeInputHandler;
      expect(oldInput, isNotNull);
      sentA.clear();
      oldInput!(0, 100, 100, 0, 0, '');
      kcpA.flush();
      expect(sentA, isNotEmpty);

      c.disconnectFromHost();
      await tester.pump();
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 2,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
      );
      c.debugSetKcp(kcpB);
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      kcpB.flush();
      sentB.clear();

      oldInput(0, 200, 200, 0, 0, '');
      kcpB.flush();
      await tester.pump();
      expect(sentB, isEmpty);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S1 callback chiusura nativa di sessione vecchia ignorata', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService();
    c.debugSetFfmpegPath('mock');
    final kcpA = KcpSession(convId: 101, outputCallback: (_) {});
    final kcpB = KcpSession(convId: 102, outputCallback: (_) {});
    try {
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 101,
        activeSessionId: 1,
        state: PcControllerState.connectedP2pLan,
        attemptId: 1,
      );
      c.debugSetKcp(kcpA);
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      final oldDisconnect = c.debugNativeDisconnectHandler;
      expect(oldDisconnect, isNotNull);

      c.disconnectFromHost();
      await tester.pump();
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 2,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
      );
      c.debugSetKcp(kcpB);
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      expect(c.connectionState, PcControllerState.connectedP2pLan);

      oldDisconnect!();
      await tester.pump();
      expect(c.connectionState, PcControllerState.connectedP2pLan);
      expect(c.targetHostId, 123456789);
      expect(c.activeConvId, 102);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S1 callback KCP di sessione vecchia ignorata controller', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') return 'accepted';
      return true;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        state: PcControllerState.connecting,
        attemptId: 1,
      );
      c.debugHandleDatagram(opening(1, false, 1));
      expect(c.activeConvId, 101);
      final kcpA = c.debugKcp!;
      c.disconnectFromHost();
      expect(c.debugHasKcp, false);

      c.debugSetIdentity(
        state: PcControllerState.connecting,
        targetHostId: 123456789,
        attemptId: 2,
      );
      c.debugHandleDatagram(
        punchInitRaw(
          peerId: 123456789,
          convId: 202,
          sessionId: 2,
          role: RvProtocol.roleClient,
          attemptId: 2,
        ),
      );
      expect(c.activeConvId, 202);
      c.debugSetIdentity(useRelay: true);
      c.debugClearSent();

      kcpA.outputCallback(Uint8List(24));
      await tester.pump();
      expect(c.debugSentCount, 0);
      final beforeRx = c.debugFramesRx;
      kcpA.onMessageReceived?.call(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugFramesRx, beforeRx);
      expect(c.activeConvId, 202);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('S1 callback KCP di sessione vecchia ignorata host', (
    tester,
  ) async {
    var injected = 0;
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      if (call.method == 'injectInput') injected++;
      return true;
    });
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      final kcpA = h.debugKcp!;
      h.disconnectActiveClient();
      expect(h.activeConvId, isNull);

      h.debugHandleDatagram(
        punchInitRaw(
          peerId: 123456789,
          convId: 202,
          sessionId: 2,
          role: RvProtocol.roleHost,
          attemptId: 2,
        ),
      );
      expect(h.activeConvId, 202);
      h.debugSetSession(useRelay: true);
      h.debugClearSent();

      kcpA.outputCallback(Uint8List(24));
      await tester.pump();
      expect(h.debugSentCount, 0);
      kcpA.onMessageReceived?.call(
        RvProtocol.encodeInputEvent(
          kind: 0,
          xNorm: 10,
          yNorm: 10,
          code: 0,
          modifiers: 0,
        ),
      );
      await tester.pump();
      expect(injected, 0);
    } finally {
      h.dispose();
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S1 callback pipeline video di sessione vecchia ignorata', (
    tester,
  ) async {
    final startIds = <Object?>[];
    mockChannel('com.remotecontrol/video_pipeline', (call) async {
      if (call.method == 'start') {
        startIds.add((call.arguments as Map)['streamId']);
      }
      return true;
    });
    final received = <int>[];
    final p = NativeVideoPipeline(
      onEncodedFrame: (packet) => received.add(packet.payload.length),
    );
    try {
      final ok1 = await p.start(
        ffmpegPath: 'mock',
        codec: RvProtocol.codecH264,
        bitrateKbps: 8000,
        fps: 30,
      );
      await tester.pump();
      expect(ok1, true);
      expect(startIds.length, 1);
      expect(startIds[0], isA<int>());
      await platformCall(tester, 'com.remotecontrol/video_pipeline',
          'onEncodedFrame', {
        'bytes': Uint8List.fromList([1, 2, 3]),
        'keyframe': true,
        'width': 64,
        'height': 48,
        'ptsUs': 1,
        'bitrateKbps': 8000,
        'streamId': startIds[0],
      });
      expect(received.length, 1);

      await p.stop();
      await tester.pump();
      final ok2 = await p.start(
        ffmpegPath: 'mock',
        codec: RvProtocol.codecH264,
        bitrateKbps: 8000,
        fps: 30,
      );
      await tester.pump();
      expect(ok2, true);
      expect(startIds.length, 2);
      expect(startIds[1], isNot(equals(startIds[0])));
      received.clear();
      await platformCall(tester, 'com.remotecontrol/video_pipeline',
          'onEncodedFrame', {
        'bytes': Uint8List.fromList([4, 5, 6]),
        'keyframe': true,
        'width': 64,
        'height': 48,
        'ptsUs': 2,
        'bitrateKbps': 8000,
        'streamId': startIds[0],
      });
      expect(received, isEmpty);
      await platformCall(tester, 'com.remotecontrol/video_pipeline',
          'onEncodedFrame', {
        'bytes': Uint8List.fromList([7, 8, 9]),
        'keyframe': true,
        'width': 64,
        'height': 48,
        'ptsUs': 3,
        'bitrateKbps': 8000,
        'streamId': startIds[1],
      });
      expect(received.length, 1);
    } finally {
      await p.stop();
      clearChannel('com.remotecontrol/video_pipeline');
      await tester.pump();
    }
  });

  testWidgets('S1 callback pipeline audio di sessione vecchia ignorata', (
    tester,
  ) async {
    final startIds = <Object?>[];
    mockChannel('com.remotecontrol/audio_pipeline', (call) async {
      if (call.method == 'start') {
        startIds.add((call.arguments as Map)['streamId']);
      }
      return true;
    });
    final received = <int>[];
    final p = NativeAudioPipeline(
      onEncodedFrame: (bytes, ptsUs) => received.add(bytes.length),
    );
    try {
      final ok1 = await p.start(ffmpegPath: 'mock');
      await tester.pump();
      expect(ok1, true);
      expect(startIds.length, 1);
      expect(startIds[0], isA<int>());
      await platformCall(tester, 'com.remotecontrol/audio_pipeline',
          'onEncodedAudioFrame', {
        'bytes': Uint8List.fromList([1, 2]),
        'ptsUs': 1,
        'streamId': startIds[0],
      });
      expect(received.length, 1);

      await p.stop();
      await tester.pump();
      final ok2 = await p.start(ffmpegPath: 'mock');
      await tester.pump();
      expect(ok2, true);
      expect(startIds.length, 2);
      expect(startIds[1], isNot(equals(startIds[0])));
      received.clear();
      await platformCall(tester, 'com.remotecontrol/audio_pipeline',
          'onEncodedAudioFrame', {
        'bytes': Uint8List.fromList([3, 4]),
        'ptsUs': 2,
        'streamId': startIds[0],
      });
      expect(received, isEmpty);
      await platformCall(tester, 'com.remotecontrol/audio_pipeline',
          'onEncodedAudioFrame', {
        'bytes': Uint8List.fromList([5, 6]),
        'ptsUs': 3,
        'streamId': startIds[1],
      });
      expect(received.length, 1);
    } finally {
      await p.stop();
      clearChannel('com.remotecontrol/audio_pipeline');
      await tester.pump();
    }
  });

  // ---------------------------------------------------------------------
  // V1 - separazione frame, recupero decoder e coda IVF.
  // ---------------------------------------------------------------------

  testWidgets('V1 separazione ricevuto, accettato, decodificato e presentato', (
    tester,
  ) async {
    var rawDecoded = 0;
    var rawPresented = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'pushVideoFrame') return 'accepted';
      if (call.method == 'getStats') {
        return {
          'decoded': rawDecoded,
          'presented': rawPresented,
          'width': 640,
          'height': 480,
          'audio': false,
          'active': true,
        };
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    var now = DateTime(2026, 1, 1, 12);
    final c = PcControllerService();
    c.debugSetClock(() => now);
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    try {
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      final t0 = now;
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugLastReceivedAt, t0);
      expect(c.debugLastAcceptedAt, t0);
      expect(c.debugWaitingForKeyframe, false);

      now = now.add(const Duration(seconds: 1));
      rawDecoded = 2;
      rawPresented = 2;
      await c.debugRunStatsTick();
      await tester.pump();
      expect(c.liveFps, 2.0);
      expect(c.debugDecodedFrames, 2);
      expect(c.debugPresentedFrames, 2);
      expect(c.debugLastDecodedAt, now);
      expect(c.debugLastPresentedAt, now);

      // Nessun nuovo campione: i tempi restano quelli del frame precedente.
      final decodedAt = now;
      now = now.add(const Duration(seconds: 1));
      await c.debugRunStatsTick();
      expect(c.debugLastDecodedAt, decodedAt);
      expect(c.debugLastPresentedAt, decodedAt);
      expect(c.debugDecodedFrames, 2);
      expect(c.debugPresentedFrames, 2);

      // Riavvio decoder nativo: il contatore riparte da zero, totale invariato.
      now = now.add(const Duration(seconds: 1));
      rawDecoded = 0;
      rawPresented = 0;
      await c.debugRunStatsTick();
      expect(c.liveFps, 0.0);
      expect(c.debugDecodedFrames, 2);
      expect(c.debugPresentedFrames, 2);
      expect(c.debugLastDecodedAt, decodedAt);

      // Primo frame del nuovo decoder.
      now = now.add(const Duration(seconds: 1));
      rawDecoded = 1;
      rawPresented = 1;
      await c.debugRunStatsTick();
      expect(c.debugDecodedFrames, 3);
      expect(c.debugPresentedFrames, 3);
      expect(c.debugLastDecodedAt, now);
      expect(c.debugLastPresentedAt, now);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 campionamenti non sovrapposti e risposta vecchia ignorata', (
    tester,
  ) async {
    final pending = <Completer<Map<Object?, Object?>>>[];
    var getStatsCalls = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'getStats') {
        getStatsCalls++;
        final done = Completer<Map<Object?, Object?>>();
        pending.add(done);
        return done.future;
      }
      if (call.method == 'pushVideoFrame') return 'accepted';
      return true;
    });
    final c = PcControllerService();
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    try {
      expect(await c.debugStartSession(), true);
      c.debugSetSessionStarted(true);
      final first = c.debugRunStatsTick();
      await tester.pump();
      expect(getStatsCalls, 1);
      final second = c.debugRunStatsTick();
      await tester.pump();
      expect(getStatsCalls, 1);
      expect(pending.length, 1);
      pending.removeAt(0).complete({
        'decoded': 2,
        'presented': 2,
        'width': 640,
        'height': 480,
        'audio': false,
        'active': true,
      });
      await tester.pump();
      await first;
      await second;
      expect(c.debugDecodedFrames, 2);
      expect(c.debugPresentedFrames, 2);

      // Risposta arrivata dopo la chiusura e l'avvio di una nuova sessione.
      final stale = c.debugRunStatsTick();
      await tester.pump();
      expect(pending.length, 1);
      c.disconnectFromHost();
      await tester.pump();
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 2,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
      );
      c.debugSetSessionStarted(true);
      pending.removeAt(0).complete({
        'decoded': 9,
        'presented': 9,
        'width': 640,
        'height': 480,
        'audio': false,
        'active': true,
      });
      await tester.pump();
      await stale;
      expect(c.debugDecodedFrames, 0);
      expect(c.debugPresentedFrames, 0);
      expect(c.debugLastDecodedAt, isNull);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('V1 recupero decoder con tentativi limitati ed errore', (
    tester,
  ) async {
    final methods = <String>[];
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      methods.add(call.method);
      if (call.method == 'getStats') {
        return {
          'decoded': 0,
          'presented': 0,
          'width': 640,
          'height': 480,
          'audio': false,
          'active': true,
        };
      }
      if (call.method == 'pushVideoFrame') return 'accepted';
      if (call.method == 'restartDecoder' ||
          call.method == 'useSoftwareDecoder') {
        return true;
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    var now = DateTime(2026, 1, 1, 12);
    final c = PcControllerService();
    c.debugSetClock(() => now);
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    Future<void> stallSecond(int seq) async {
      now = now.add(const Duration(seconds: 1));
      c.debugHandleAppMessage(videoFrame(seq: seq, keyframe: false));
      await tester.pump();
      await c.debugRunStatsTick();
      await tester.pump();
    }

    int count(String method) => methods.where((m) => m == method).length;
    try {
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      c.debugHandleAppMessage(videoFrame(seq: 1));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, false);

      // 1. Due secondi di frame ricevuti senza uscita: risincronizzazione.
      await stallSecond(2);
      expect(c.debugWaitingForKeyframe, false);
      await stallSecond(3);
      expect(c.debugWaitingForKeyframe, true);
      final pli1 = c.debugLastPliAt;
      expect(pli1, isNotNull);
      expect(count('restartDecoder'), 0);
      expect(count('useSoftwareDecoder'), 0);

      // 2. Nuovo IDR accettato, ancora nessuna uscita: riavvio decoder.
      c.debugHandleAppMessage(videoFrame(seq: 4));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, false);
      await stallSecond(5);
      await stallSecond(6);
      expect(c.debugWaitingForKeyframe, true);
      expect(count('restartDecoder'), 1);
      expect(count('useSoftwareDecoder'), 0);
      final pli2 = c.debugLastPliAt;
      expect(pli2!.isAfter(pli1!), true);

      // 3. Ancora senza uscita: fallback software.
      c.debugHandleAppMessage(videoFrame(seq: 7));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, false);
      await stallSecond(8);
      await stallSecond(9);
      expect(c.debugWaitingForKeyframe, true);
      expect(count('restartDecoder'), 1);
      expect(count('useSoftwareDecoder'), 1);

      // 4. Tentativi esauriti: errore esplicito e nessun nuovo tentativo.
      c.debugHandleAppMessage(videoFrame(seq: 10));
      await tester.pump();
      expect(c.debugWaitingForKeyframe, false);
      await stallSecond(11);
      await stallSecond(12);
      expect(c.statusError, isNotNull);
      expect(c.statusError!.toLowerCase(), contains('decoder'));
      expect(count('restartDecoder'), 1);
      expect(count('useSoftwareDecoder'), 1);
      await stallSecond(13);
      expect(count('restartDecoder'), 1);
      expect(count('useSoftwareDecoder'), 1);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  // ---------------------------------------------------------------------
  // S2 - uscita affidabile, risorse e callback del bridge.
  // ---------------------------------------------------------------------

  testWidgets('S2 il bridge stacca solo il riferimento attivo uscente', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    var aCount = 0;
    var bCount = 0;
    final a = PcControllerBridge();
    final b = PcControllerBridge();
    a.onInput = (kind, x, y, code, modifiers, text) => aCount++;
    b.onInput = (kind, x, y, code, modifiers, text) => bCount++;
    try {
      expect(await a.startSession(ffmpegPath: 'mock'), true);
      expect(await b.startSession(ffmpegPath: 'mock'), true);
      await a.stopSession();
      await platformCall(tester, 'com.remotecontrol/controller_bridge', 'onInput', {
        'kind': 0,
        'x': 1,
        'y': 1,
        'code': 0,
        'modifiers': 0,
        'text': '',
      });
      expect(bCount, 1);
      expect(aCount, 0);
      await b.stopSession();
      await platformCall(tester, 'com.remotecontrol/controller_bridge', 'onInput', {
        'kind': 0,
        'x': 1,
        'y': 1,
        'code': 0,
        'modifiers': 0,
        'text': '',
      });
      expect(bCount, 1);
    } finally {
      await a.stopSession();
      await b.stopSession();
      clearChannel('com.remotecontrol/controller_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 avvio nativo tardivo dopo la chiusura non riattiva', (
    tester,
  ) async {
    final startCompleter = Completer<bool>();
    var stops = 0;
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'startSession') return startCompleter.future;
      if (call.method == 'stopSession') {
        stops++;
        return true;
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService();
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    try {
      c.debugEstablishSession();
      await tester.pump();
      expect(stops, 0);
      c.disconnectFromHost();
      await tester.pump();
      expect(stops, 1);
      startCompleter.complete(true);
      await tester.pump();
      await tester.pump();
      expect(c.debugNativeRunning, false);
      expect(c.debugClipboardTimerActive, false);
      expect(stops, greaterThanOrEqualTo(2));
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 uscita del controller invia DisconnectNotify', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugClearSent();
    try {
      c.dispose();
      await tester.pump();
      expect(c.debugSentCount, 1);
      final packet = RvProtocol.parse(c.debugSentAt(0).data);
      expect(packet, isA<DisconnectNotifyPacket>());
      expect((packet as DisconnectNotifyPacket).sessionId, 5);
    } finally {
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 uscita dell host invia DisconnectNotify', (tester) async {
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      expect(h.activeConvId, 101);
      h.debugClearSent();
      h.dispose();
      await tester.pump();
      expect(h.debugSentCount, 1);
      final packet = RvProtocol.parse(h.debugSentAt(0).data);
      expect(packet, isA<DisconnectNotifyPacket>());
      expect((packet as DisconnectNotifyPacket).sessionId, 1);
    } finally {
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 controller rileva host muto dopo 20 secondi', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'getStats') {
        return {
          'decoded': 0,
          'presented': 0,
          'width': 640,
          'height': 480,
          'audio': false,
          'active': true,
        };
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final now = DateTime(2026, 1, 1, 12);
    final c = PcControllerService();
    c.debugSetClock(() => now);
    c.debugSetFfmpegPath('mock');
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    try {
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      expect(c.activeConvId, 101);
      c.hostAnswered = true;
      c.debugSetClock(() => now.add(const Duration(seconds: 19)));
      await c.debugRunStatsTick();
      await tester.pump();
      expect(c.activeConvId, 101, reason: 'un blocco breve non chiude');
      c.debugSetClock(() => now.add(const Duration(seconds: 20)));
      await c.debugRunStatsTick();
      await tester.pump();
      expect(c.activeConvId, isNull);
      expect(c.connectionState, PcControllerState.readyOnline);

      // Mai una risposta: il PC era già spento, si aspetta meno.
      c.debugSetClock(() => now);
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 2,
        state: PcControllerState.connectedRelay,
        attemptId: 2,
      );
      c.debugEstablishSession();
      await tester.pump();
      expect(c.hostAnswered, isFalse);
      c.debugSetClock(() => now.add(const Duration(seconds: 9)));
      await c.debugRunStatsTick();
      expect(c.activeConvId, 102);
      c.debugSetClock(() => now.add(const Duration(seconds: 10)));
      await c.debugRunStatsTick();
      await tester.pump();
      expect((c.activeConvId, c.lastCloseReason), (null, 'timeout'));
      expect(c.statusError, isNotNull);

      // Tornato dopo un silenzio: la vecchia sessione non l'ha chiusa nessuno.
      c.debugSetClock(() => now);
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 103,
        activeSessionId: 3,
        state: PcControllerState.connectedP2pLan,
        attemptId: 3,
      );
      c.debugEstablishSession();
      await tester.pump();
      c.hostAnswered = true;
      c.debugSetClock(() => now.add(const Duration(seconds: 6)));
      c.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 987654321,
            sessionId: 3,
          ),
        ),
      );
      expect((c.activeConvId, c.lastCloseReason), (null, 'timeout'));
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 controller resta attivo con host vivo senza frame', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      if (call.method == 'getStats') {
        return {
          'decoded': 0,
          'presented': 0,
          'width': 640,
          'height': 480,
          'audio': false,
          'active': true,
        };
      }
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    var now = DateTime(2026, 1, 1, 12);
    final c = PcControllerService();
    c.debugSetClock(() => now);
    c.debugSetFfmpegPath('mock');
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    try {
      c.debugEstablishSession();
      await tester.pump();
      await tester.pump();
      for (var i = 0; i < 50; i++) {
        now = now.add(const Duration(seconds: 1));
        c.debugHandleAppMessage(
          RvProtocol.encodeClockSync(now.millisecondsSinceEpoch),
        );
        await tester.pump();
        await c.debugRunStatsTick();
        await tester.pump();
      }
      expect(c.activeConvId, 101);
      expect(c.connectionState, PcControllerState.connectedP2pLan);
      // Host sparito: nessun messaggio per 20 secondi -> chiusura.
      now = now.add(const Duration(seconds: 20));
      await c.debugRunStatsTick();
      await tester.pump();
      expect(c.activeConvId, isNull);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 host ignora KCP diretto da sorgente estranea', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetClock(() => now);
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      h.debugSetSession(
        state: HostConnectionState.connectedP2pLan,
        peerDirectIp: InternetAddress('10.0.0.5'),
        peerDirectPort: 5000,
        lastPeerKcpAt: now,
      );
      final sentinel = h.debugLastPeerKcpAt;
      now = now.add(const Duration(seconds: 1));
      h.debugHandleDatagram(
        Datagram(kcpProbe(101), InternetAddress('10.0.0.9'), 9999),
      );
      expect(h.debugLastPeerKcpAt, sentinel);
      expect(h.activeConvId, 101);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  test('S2 controller ignora KCP diretto da sorgente estranea', () {
    final c = PcControllerService();
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugSetKcp(KcpSession(convId: 101, outputCallback: (_) {}));
    try {
      c.debugHandleDatagram(
        Datagram(kcpProbe(101), InternetAddress.loopbackIPv4, 21116),
      );
      final established = c.debugPeerDirectIp;
      expect(established, InternetAddress.loopbackIPv4);
      c.debugHandleDatagram(
        Datagram(kcpProbe(101), InternetAddress('10.0.0.9'), 9999),
      );
      expect(c.debugPeerDirectIp, established);
    } finally {
      c.dispose();
    }
  });

  testWidgets('S2 ritrasmissione limitata DisconnectNotify controller', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugClearSent();
    try {
      c.disconnectFromHost();
      expect(c.debugSentCount, 1);
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.debugSentCount, 2);
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.debugSentCount, 3);
      await tester.pump(const Duration(seconds: 2));
      expect(c.debugSentCount, 3);
      c.disconnectFromHost();
      await tester.pump(const Duration(seconds: 2));
      expect(c.debugSentCount, 3);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 ritrasmissione limitata DisconnectNotify host', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return true;
    });
    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      h.debugHandleDatagram(opening(1, true, 1));
      h.debugClearSent();
      h.disconnectActiveClient();
      expect(h.debugSentCount, 1);
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.debugSentCount, 2);
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.debugSentCount, 3);
      await tester.pump(const Duration(seconds: 2));
      expect(h.debugSentCount, 3);
      h.disconnectActiveClient();
      await tester.pump(const Duration(seconds: 2));
      expect(h.debugSentCount, 3);
    } finally {
      h.dispose();
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('S2 la chiusura azzera lo stato residuo controller e host', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService();
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    c.debugSetIdentity(
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 5,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.videoWidth = 1920;
    c.videoHeight = 1080;
    c.lastRemoteClipboard = 'testo';
    c.audioActive = true;
    c.disconnectFromHost();
    await tester.pump();
    expect(c.videoWidth, 0);
    expect(c.videoHeight, 0);
    expect(c.lastRemoteClipboard, '');
    expect(c.audioActive, false);

    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    h.debugHandleDatagram(opening(1, true, 1));
    h.droppedFps = 7;
    h.captureMsAvg = 4.5;
    h.liveFps = 30;
    h.liveBitrateMbps = 5;
    h.liveRttMs = 20;
    h.disconnectActiveClient();
    await tester.pump();
    expect(h.droppedFps, 0);
    expect(h.captureMsAvg, 0.0);
    expect(h.liveFps, 0.0);
    expect(h.liveBitrateMbps, 0.0);
    expect(h.liveRttMs, 0);
    c.dispose();
    h.dispose();
    clearChannel('com.remotecontrol/controller_bridge');
    clearChannel('com.remotecontrol/host_bridge');
    await tester.pump();
  });

  testWidgets('S2 stati sessione separati e motivo chiusura', (tester) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async {
      return true;
    });
    mockChannel('com.remotecontrol/host_bridge', (call) async {
      return call.method == 'getClipboard' ? '' : null;
    });
    final c = PcControllerService()..myDeviceId = 987654321;
    c.connectionState = PcControllerState.readyOnline;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      expect(c.isServerOnline, true);
      expect(c.sessionPhaseLabel, 'Online');
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: PcControllerState.connecting,
        attemptId: 1,
      );
      expect(c.isNegotiating, true);
      expect(c.sessionPhaseLabel, 'Apertura');
      c.debugSetIdentity(state: PcControllerState.connectedP2pLan);
      expect(c.isSessionActive, true);
      expect(c.sessionPhaseLabel, 'Attivo');
      c.disconnectFromHost();
      expect(c.lastCloseReason, 'locale');
      expect(c.sessionPhaseLabel, 'Chiuso');

      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 102,
        activeSessionId: 6,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
      );
      c.hostAnswered = true;
      c.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 987654321,
            sessionId: 6,
          ),
        ),
      );
      expect(c.lastCloseReason, 'remoto');
      expect(c.statusError, isNull);
      expect(c.activeConvId, isNull);

      // Il server chiude una sessione aperta verso un PC già spento.
      c.debugSetIdentity(
        targetHostId: 123456789,
        activeConvId: 103,
        activeSessionId: 7,
        state: PcControllerState.connectedRelay,
        attemptId: 3,
      );
      c.hostAnswered = false;
      c.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 987654321,
            sessionId: 7,
          ),
        ),
      );
      expect(c.lastCloseReason, 'assente');
      expect(c.statusError, isNotNull);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }

    final h = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline;
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      expect(h.isServerOnline, true);
      expect(h.sessionPhaseLabel, 'Online');
      h.connectionState = HostConnectionState.punching;
      expect(h.isNegotiating, true);
      expect(h.sessionPhaseLabel, 'Apertura');
      h.connectionState = HostConnectionState.connectedP2pLan;
      expect(h.isSessionActive, true);
      expect(h.sessionPhaseLabel, 'Attivo');
      h.connectionState = HostConnectionState.readyOnline;
      h.debugHandleDatagram(opening(1, true, 1));
      h.disconnectActiveClient();
      expect(h.lastCloseReason, 'locale');
      expect(h.sessionPhaseLabel, 'Chiuso');
      h.debugHandleDatagram(opening(2, true, 2));
      h.debugHandleDatagram(
        fixture(
          RvProtocol.encodeDisconnectNotify(
            sourceId: 123456789,
            targetId: 987654321,
            sessionId: 2,
          ),
        ),
      );
      expect(h.lastCloseReason, 'remoto');
    } finally {
      h.dispose();
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });
  // ---------------------------------------------------------------------
  // V2 - contabilita' code native, limiti KCP e contatori.
  // ---------------------------------------------------------------------

  testWidgets('timeout tollera un blocco breve e libera la sessione sul server', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    final h = HostSessionController();
    h.debugSetClock(() => now);
    h.debugSetFakeTransport(true);
    h.debugSetServer(InternetAddress.loopbackIPv4);
    final kcp = KcpSession(convId: 101, outputCallback: (_) {});
    try {
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: HostConnectionState.connectedP2pLan,
        kcp: kcp,
        lastPeerKcpAt: now,
      );
      now = now.add(const Duration(seconds: 7));
      h.debugRunStatsTick();
      expect(h.activeConvId, 101, reason: 'un blocco breve non chiude la sessione');
      now = now.add(const Duration(seconds: 14));
      h.debugRunStatsTick();
      expect(h.activeConvId, isNull);
      expect(h.debugSentCount, 1);
      final notify = RvProtocol.parse(h.debugSentAt(0).data);
      expect(notify, isA<DisconnectNotifyPacket>());
      expect((notify as DisconnectNotifyPacket).sessionId, 5);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  testWidgets('V2 pipeline video predefinita a 1080p', (
    tester,
  ) async {
    final startArguments = <Map<Object?, Object?>>[];
    mockChannel('com.remotecontrol/video_pipeline', (call) async {
      if (call.method == 'start') {
        startArguments.add(
          (call.arguments as Map).cast<Object?, Object?>(),
        );
      }
      return true;
    });
    final p = NativeVideoPipeline(onEncodedFrame: (_) {});
    try {
      final ok = await p.start(
        ffmpegPath: 'mock',
        codec: RvProtocol.codecH264,
        bitrateKbps: 4000,
        fps: 60,
      );
      await tester.pump();
      expect(ok, true);
      expect(startArguments.length, 1);
      expect(startArguments.single['maxWidth'], 1920);
      expect(startArguments.single['maxHeight'], 1080);
    } finally {
      await p.stop();
      clearChannel('com.remotecontrol/video_pipeline');
      await tester.pump();
    }
  });

  test('V2 ACK ritardato di 180 ms non provoca ritrasmissioni RTO', () async {
    final received = <Uint8List>[];
    late KcpSession host;
    late KcpSession phone;
    phone = KcpSession(
      convId: 21,
      outputCallback: (pkt) {
        Future<void>.delayed(
          const Duration(milliseconds: 180),
          () => host.input(pkt),
        );
      },
      onMessageReceived: received.add,
      mtu: 1200,
      intervalMs: 5,
    );
    host = KcpSession(
      convId: 21,
      outputCallback: phone.input,
      mtu: 1200,
      intervalMs: 5,
    );
    try {
      host.setSendBudget(4000000);
      expect(host.send(Uint8List(1200)), KcpSendResult.accepted);
      // L'ACK arriva a ~185 ms: il vecchio RTO di 100 ms ritrasmetteva prima.
      await Future<void>.delayed(const Duration(milliseconds: 230));
      expect(received.length, 1);
      expect(host.rtoResends, 0);
      expect(host.packetsRetransmitted, 0);
    } finally {
      host.dispose();
      phone.dispose();
    }
  });

  test('V2 messaggio KCP al limite MTU 1200: 299880 accettato, 299881 no', () {
    final kcp = KcpSession(convId: 7, outputCallback: (_) {});
    try {
      expect(kcp.send(Uint8List(299880)), KcpSendResult.accepted);
      expect(kcp.send(Uint8List(299881)), KcpSendResult.tooLarge);
    } finally {
      kcp.dispose();
    }
  });

  test('V2 saturazione coda: budget comprensivo del messaggio e comandi', () {
    final a = KcpSession(convId: 7, outputCallback: (_) {});
    final b = KcpSession(convId: 8, outputCallback: (_) {});
    try {
      a.maxQueuedBytes = 10000;
      expect(a.send(Uint8List(4000)), KcpSendResult.accepted);
      expect(a.send(Uint8List(4000)), KcpSendResult.accepted);
      // 8000 + 4000 supera il budget: rifiutato prima di accodarsi.
      expect(a.send(Uint8List(4000)), KcpSendResult.queueFull);
      expect(a.pendingSendBytes, 8000);

      // Coda riempita esattamente al limite: audio e comandi rifiutati
      // senza alterare il saldo.
      b.maxQueuedBytes = 10000;
      expect(b.send(Uint8List(4000)), KcpSendResult.accepted);
      expect(b.send(Uint8List(4000)), KcpSendResult.accepted);
      expect(b.send(Uint8List(2000)), KcpSendResult.accepted);
      final full = b.pendingSendBytes;
      expect(full, 10000);
      expect(b.send(Uint8List(101)), KcpSendResult.queueFull);
      expect(b.send(RvProtocol.encodeClockSync(1234)), KcpSendResult.queueFull);
      expect(b.pendingSendBytes, full);
    } finally {
      a.dispose();
      b.dispose();
    }
  });

  testWidgets('V2 frame oltre il limite KCP distinto dalla congestione', (
    tester,
  ) async {
    final now = DateTime(2026, 1, 1, 12);
    final h = HostSessionController();
    final kcp = KcpSession(convId: 101, outputCallback: (_) {});
    try {
      h.debugSetClock(() => now);
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: HostConnectionState.connectedP2pLan,
        kcp: kcp,
        streaming: true,
        usingNativeVideo: true,
        lastPeerKcpAt: now,
      );
      const header = 19;
      const limit = 255 * (1200 - KcpSession.headerSize);
      h.debugHandleEncodedVideo(
        EncodedVideoPacket(
          codec: RvProtocol.codecH264,
          isKeyframe: true,
          width: 1920,
          height: 1080,
          payload: Uint8List(limit - header),
        ),
      );
      expect(kcp.pendingSendBytes, limit);
      expect(h.logs.any((l) => l.contains('oltre il limite')), false);

      final before = kcp.pendingSendBytes;
      h.debugHandleEncodedVideo(
        EncodedVideoPacket(
          codec: RvProtocol.codecVp9,
          isKeyframe: true,
          width: 1920,
          height: 1080,
          payload: Uint8List(limit - header + 1),
        ),
      );
      expect(kcp.pendingSendBytes, before);
      expect(
        h.logs.any(
          (l) =>
              l.contains('oltre il limite') &&
              l.contains('299881') &&
              l.contains('codec'),
        ),
        true,
      );
      h.debugRunStatsTick();
      expect(h.droppedFps, 0);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  testWidgets('V2 budget QoS comprende il nuovo messaggio video', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    final h = HostSessionController();
    final kcp = KcpSession(convId: 101, outputCallback: (_) {});
    try {
      h.debugSetClock(() => now);
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: HostConnectionState.connectedP2pLan,
        kcp: kcp,
        streaming: true,
        usingNativeVideo: true,
        lastPeerKcpAt: now,
      );
      h.debugHandleEncodedVideo(
        EncodedVideoPacket(
          codec: RvProtocol.codecH264,
          isKeyframe: true,
          width: 1920,
          height: 1080,
          payload: Uint8List(250000),
        ),
      );
      final afterKey = kcp.pendingSendBytes;
      expect(afterKey, 250019);
      // Scade la tolleranza del keyframe: budget 300.000 byte (8 Mbps, RTT 100).
      now = now.add(const Duration(seconds: 2));
      h.debugHandleEncodedVideo(
        EncodedVideoPacket(
          codec: RvProtocol.codecH264,
          isKeyframe: false,
          width: 1920,
          height: 1080,
          payload: Uint8List(59981),
        ),
      );
      expect(kcp.pendingSendBytes, afterKey);
    } finally {
      h.dispose();
      await tester.pump();
    }
  });

  testWidgets('V2 coda riportata al nativo solo segmenti in volo', (
    tester,
  ) async {
    final now = DateTime(2026, 1, 1, 12);
    final updates = <int>[];
    mockChannel('com.remotecontrol/video_pipeline', (call) async {
      if (call.method == 'updateQueue') {
        updates.add((call.arguments as Map)['segments'] as int);
      }
      if (call.method == 'getStats') {
        return {'posted': 2, 'dispatched': 1, 'dropped': 0, 'pending': 1};
      }
      return true;
    });
    mockChannel('com.remotecontrol/audio_pipeline', (call) async => true);
    mockChannel(
      'com.remotecontrol/host_bridge',
      (call) async => call.method == 'getClipboard' ? '' : true,
    );
    final h = HostSessionController();
    final kcp = KcpSession(convId: 101, outputCallback: (_) {});
    try {
      h.debugSetClock(() => now);
      h.debugSetFfmpegPath('mock');
      h.debugSetFakeTransport(true);
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 5,
        state: HostConnectionState.connectedP2pLan,
        kcp: kcp,
        lastPeerKcpAt: now,
      );
      await h.debugStartStreaming();
      await tester.pump();
      expect(h.debugUsingNativeVideo, true);

      expect(kcp.send(Uint8List(2400)), KcpSendResult.accepted);
      // Pacer rallentato: il nuovo messaggio resta fermo nel pacer.
      kcp.setSendBudget(1);
      expect(kcp.send(Uint8List(6000)), KcpSendResult.accepted);
      expect(kcp.pendingSendSegments, 9);
      expect(kcp.inFlightSegments, 3);
      expect(kcp.pacedSegments, 6);

      updates.clear();
      h.debugRunStatsTick();
      expect(updates, isNotEmpty);
      expect(updates.last, kcp.inFlightSegments);
      expect(updates.last, lessThan(kcp.pendingSendSegments));
      await tester.pump();
      h.debugRunStatsTick();
      await tester.pump();
      expect(
        h.logs.any((l) => l.contains('vq=[post=2 disp=1 drop=0]')),
        true,
      );
    } finally {
      h.dispose();
      clearChannel('com.remotecontrol/video_pipeline');
      clearChannel('com.remotecontrol/audio_pipeline');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });
  // ---------------------------------------------------------------------
  // I1 - input: coda critica, movimento aggregato, testo una sola volta.
  // ---------------------------------------------------------------------

  testWidgets('I1 input critici preservati con coda KCP piena', (
    tester,
  ) async {
    final packets = <Uint8List>[];
    final kcp = KcpSession(convId: 101, outputCallback: packets.add);
    mockChannel('com.remotecontrol/controller_bridge', (call) async => true);
    mockChannel(
      'com.remotecontrol/host_bridge',
      (call) async => call.method == 'getClipboard' ? '' : null,
    );
    final c = PcControllerService();
    c.debugSetClock(() => DateTime(2026, 1, 1, 12));
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugSetKcp(kcp);
    try {
      c.debugEstablishSession();
      await tester.pump();
      final input = c.debugNativeInputHandler!;
      final base = kcp.pendingSendBytes;
      kcp.maxQueuedBytes = base + 100;
      expect(kcp.send(Uint8List(100)), KcpSendResult.accepted);

      input(RvProtocol.inputMouseMoveNorm, 1000, 2000, 0, 0, '');
      input(RvProtocol.inputKeyDown, 0, 0, 0x41, 0, '');
      input(RvProtocol.inputMouseMoveNorm, 2000, 3000, 0, 0, '');
      input(RvProtocol.inputKeyUp, 0, 0, 0x41, 0, '');
      packets.clear();

      kcp.maxQueuedBytes = 1000000;
      await tester.pump(const Duration(milliseconds: 30));
      final inputs = kcpPushPayloads(
        packets,
      ).where((m) => m.isNotEmpty && m[0] == RvProtocol.msgInputEvent);
      final kinds = inputs.map((m) => m[1]).toList();
      // Solo l'ultimo movimento, poi pressione e rilascio in ordine.
      expect(kinds, [1, 5, 6]);
      final first = inputs.first;
      final bd = ByteData.sublistView(first);
      expect(bd.getUint16(2, Endian.big), 2000);
      expect(bd.getUint16(4, Endian.big), 3000);
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('I1 coda input piena non perde i rilasci di tasto', (
    tester,
  ) async {
    final packets = <Uint8List>[];
    final kcp = KcpSession(convId: 101, outputCallback: packets.add);
    mockChannel('com.remotecontrol/controller_bridge', (call) async => true);
    mockChannel(
      'com.remotecontrol/host_bridge',
      (call) async => call.method == 'getClipboard' ? '' : null,
    );
    final c = PcControllerService();
    c.debugSetClock(() => DateTime(2026, 1, 1, 12));
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugSetKcp(kcp);
    try {
      c.debugEstablishSession();
      await tester.pump();
      final input = c.debugNativeInputHandler!;
      final base = kcp.pendingSendBytes;
      kcp.maxQueuedBytes = base + 100;
      expect(kcp.send(Uint8List(100)), KcpSendResult.accepted);

      for (var i = 0; i < 40; i++) {
        input(RvProtocol.inputKeyDown, 0, 0, 0x41 + (i % 20), 0, '');
      }
      input(RvProtocol.inputKeyUp, 0, 0, 0x41, 0, '');
      packets.clear();

      kcp.maxQueuedBytes = 1000000;
      await tester.pump(const Duration(milliseconds: 30));
      final inputs = kcpPushPayloads(
        packets,
      ).where((m) => m.isNotEmpty && m[0] == RvProtocol.msgInputEvent).toList();
      expect(inputs.length, lessThanOrEqualTo(32));
      expect(inputs.length, greaterThan(0));
      expect(
        inputs.any((m) {
          final bd = ByteData.sublistView(m);
          return m[1] == RvProtocol.inputKeyUp &&
              bd.getInt32(6, Endian.big) == 0x41;
        }),
        true,
      );
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  testWidgets('I1 testo sintetico e tasto inviati una sola volta', (
    tester,
  ) async {
    final packets = <Uint8List>[];
    final kcp = KcpSession(convId: 101, outputCallback: packets.add);
    mockChannel('com.remotecontrol/controller_bridge', (call) async => true);
    mockChannel(
      'com.remotecontrol/host_bridge',
      (call) async => call.method == 'getClipboard' ? '' : null,
    );
    final c = PcControllerService();
    c.debugSetClock(() => DateTime(2026, 1, 1, 12));
    c.debugSetFfmpegPath('mock');
    c.debugSetIdentity(
      myDeviceId: 987654321,
      targetHostId: 123456789,
      activeConvId: 101,
      activeSessionId: 1,
      state: PcControllerState.connectedP2pLan,
      attemptId: 1,
    );
    c.debugSetKcp(kcp);
    try {
      c.debugEstablishSession();
      await tester.pump();
      final input = c.debugNativeInputHandler!;
      packets.clear();
      input(RvProtocol.inputKeyDown, 0, 0, 0x57, 0, '');
      input(RvProtocol.inputKeyUp, 0, 0, 0x57, 0, '');
      input(RvProtocol.inputTextUtf8, 0, 0, 0, 0, 'àè');
      final inputs = kcpPushPayloads(
        packets,
      ).where((m) => m.isNotEmpty && m[0] == RvProtocol.msgInputEvent).toList();
      expect(inputs.length, 3);
      expect(inputs.map((m) => m[1]).toList(), [5, 6, 7]);
      expect(ByteData.sublistView(inputs[0]).getInt32(6, Endian.big), 0x57);
      final textMsg = inputs[2];
      final len = ByteData.sublistView(textMsg).getUint16(11, Endian.big);
      expect(
        utf8.decode(textMsg.sublist(13, 13 + len)),
        'àè',
      );
    } finally {
      c.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });
  // ---------------------------------------------------------------------
  // R1 - coerenza server/app: transizioni relay simmetriche e host occupato.
  // ---------------------------------------------------------------------

  testWidgets('R1 dati relay del peer dopo P2P portano entrambi su RELAY', (
    tester,
  ) async {
    mockChannel('com.remotecontrol/controller_bridge', (call) async => true);
    mockChannel(
      'com.remotecontrol/host_bridge',
      (call) async => call.method == 'getClipboard' ? '' : null,
    );
    final now = DateTime(2026, 1, 1, 12);
    final ck = KcpSession(convId: 101, outputCallback: (_) {});
    final hk = KcpSession(convId: 101, outputCallback: (_) {});
    final c = PcControllerService();
    final h = HostSessionController();
    try {
      c.debugSetClock(() => now);
      c.debugSetFfmpegPath('mock');
      c.debugSetIdentity(
        myDeviceId: 987654321,
        targetHostId: 123456789,
        activeConvId: 101,
        activeSessionId: 7,
        state: PcControllerState.connectedP2pLan,
        attemptId: 2,
        useRelay: false,
      );
      c.debugSetKcp(ck);
      c.debugHandleDatagram(relayOpenAckRaw(123456789, 101, 7, 0));
      expect(c.connectionState, PcControllerState.connectedP2pLan);
      expect(c.debugUseRelay, false);
      c.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 987654321,
          sessionId: 7,
          convId: 101,
        ),
      );
      expect(c.connectionState, PcControllerState.connectedRelay);
      expect(c.debugUseRelay, true);

      h.debugSetClock(() => now);
      h.debugSetSession(
        myDeviceId: 987654321,
        remotePeerId: 123456789,
        activeConvId: 101,
        activeSessionId: 7,
        state: HostConnectionState.connectedP2pLan,
        kcp: hk,
        useRelay: false,
        lastPeerKcpAt: now,
      );
      h.debugHandleDatagram(relayOpenAckRaw(123456789, 101, 7, 0));
      expect(h.connectionState, HostConnectionState.connectedP2pLan);
      expect(h.debugUseRelay, false);
      h.debugHandleDatagram(
        relayDataRaw(
          sourceId: 123456789,
          targetId: 987654321,
          sessionId: 7,
          convId: 101,
        ),
      );
      expect(h.connectionState, HostConnectionState.connectedRelay);
      expect(h.debugUseRelay, true);
    } finally {
      c.dispose();
      h.dispose();
      clearChannel('com.remotecontrol/controller_bridge');
      clearChannel('com.remotecontrol/host_bridge');
      await tester.pump();
    }
  });

  test('R1 controller mostra errore esplicito per host occupato', () async {
    final c = PcControllerService()..myDeviceId = 987654321;
    c.debugSetFakeTransport(true);
    c.debugSetServer(InternetAddress.loopbackIPv4);
    try {
      await c.connectToHost(hostId: 123456789, password: 'x');
      expect(c.connectionState, PcControllerState.connecting);
      c.debugHandleDatagram(
        connectErrRaw(123456789, 6, c.debugAttemptId),
      );
      expect(c.connectionState, PcControllerState.readyOnline);
      expect(c.statusError, contains('occupato'));
    } finally {
      c.dispose();
    }
  });
  test('R1 vettori binari v2 condivisi con il server', () {
    final err = RvProtocol.encodeConnectErr(
      targetId: 0x11223344,
      errorCode: RvProtocol.errBusy,
      attemptId: 7,
    );
    expect(err, [
      0x52, 0x56, 0x02, 0x07,
      0x11, 0x22, 0x33, 0x44,
      0x06, 0x00, 0x00, 0x00, 0x07,
    ]);
    final disc = RvProtocol.encodeDisconnectNotify(
      sourceId: 0x11223344,
      targetId: 0x55667788,
      sessionId: 5,
    );
    expect(disc, [
      0x52, 0x56, 0x02, 0x11,
      0x11, 0x22, 0x33, 0x44,
      0x55, 0x66, 0x77, 0x88,
      0x00, 0x00, 0x00, 0x05,
    ]);
    final relay = RvProtocol.encodeRelayKcpData(
      sourceId: 1,
      targetId: 2,
      sessionId: 3,
      kcpFrame: Uint8List.fromList([0xAA]),
    );
    expect(relay, [
      0x52, 0x56, 0x02, 0x10,
      0x00, 0x00, 0x00, 0x01,
      0x00, 0x00, 0x00, 0x02,
      0x00, 0x00, 0x00, 0x03,
      0xAA,
    ]);
  });
}
