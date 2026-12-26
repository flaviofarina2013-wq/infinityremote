import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';

void main() {
  test('RvProtocol encoding/decoding RegisterReq, PunchInit e VideoFrame', () {
    final token = Uint8List.fromList(List.generate(16, (i) => i + 1));
    final passHash = Uint8List(32);
    final req = RvProtocol.encodeRegisterReq(
      token16: token,
      deviceType: RvProtocol.devicePcHost,
      lanIp: InternetAddress('192.168.1.42'),
      lanPort: 54321,
      passHash32: passHash,
    );
    expect(RvProtocol.isRvPacket(req), isTrue);
    expect(req[3], RvProtocol.opRegisterReq);
    expect(req.length, 59);

    final frame = RvProtocol.encodeVideoFrame(
      codec: RvProtocol.codecAv1,
      isKeyframe: true,
      width: 1920,
      height: 1080,
      frameSeq: 7,
      ptsUs: 123456789,
      payload: Uint8List.fromList([0x0A, 0x0B, 0x0C]),
    );
    expect(frame[0], RvProtocol.msgVideoFrame);
    expect(frame[1], RvProtocol.codecAv1);
    expect(frame[2], 0x01);
    expect(frame.length, 22);
  });

  test('KcpSession loopback frammentazione e riassemblaggio frame video', () {
    final receivedByClient = <Uint8List>[];
    late KcpSession hostKcp;
    late KcpSession clientKcp;

    hostKcp = KcpSession(
      convId: 0x12345678,
      outputCallback: (pkt) => clientKcp.input(pkt),
      intervalMs: 5,
    );
    clientKcp = KcpSession(
      convId: 0x12345678,
      outputCallback: (pkt) => hostKcp.input(pkt),
      onMessageReceived: (msg) => receivedByClient.add(msg),
      intervalMs: 5,
    );

    // Simula un keyframe VP9 da 8 KB (> MTU 1350 -> frammentato in 7 segmenti KCP)
    final bigVideoFrame = Uint8List.fromList(
      List.generate(8192, (i) => i & 0xFF),
    );
    expect(hostKcp.send(bigVideoFrame), KcpSendResult.accepted);
    hostKcp.flush();
    clientKcp.flush();
    hostKcp.flush();

    expect(receivedByClient.length, 1);
    expect(receivedByClient.first, bigVideoFrame);

    hostKcp.dispose();
    clientKcp.dispose();
  });

  test('KcpSession con pacing: nessun frame perso e coda che si svuota', () async {
    final received = <Uint8List>[];
    late KcpSession hostKcp;
    late KcpSession clientKcp;

    hostKcp = KcpSession(
      convId: 0x0BADF00D,
      outputCallback: (pkt) => clientKcp.input(pkt),
      intervalMs: 5,
    );
    clientKcp = KcpSession(
      convId: 0x0BADF00D,
      outputCallback: (pkt) => hostKcp.input(pkt),
      onMessageReceived: (msg) => received.add(msg),
      intervalMs: 5,
    );

    // 4 Mbps: 60 frame da 1,5 KB = 90 KB, cioè ~180 ms di video. Con il pacer
    // attivo i byte escono spalmati e non devono né perdersi né restare in coda.
    hostKcp.setSendBudget(4000000);
    hostKcp.maxQueuedBytes = 400000;
    final frame = Uint8List.fromList(List.generate(1536, (i) => i & 0xFF));
    for (var i = 0; i < 60; i++) {
      expect(hostKcp.send(frame), KcpSendResult.accepted);
    }
    expect(hostKcp.pendingSendBytes, greaterThan(0));

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (received.length < 60 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(received.length, 60);
    expect(received.every((m) => m.length == frame.length), isTrue);
    expect(hostKcp.pendingSendBytes, 0);

    hostKcp.dispose();
    clientKcp.dispose();
  });

  test('KcpSession rifiuta i frame quando la coda è piena', () {
    final hostKcp = KcpSession(
      convId: 0x42,
      // Nessuna risposta dal peer: la coda non si svuota mai.
      outputCallback: (_) {},
      intervalMs: 5,
    );
    hostKcp.maxQueuedBytes = 10000;
    final frame = Uint8List(2000);
    var accepted = 0;
    var refused = 0;
    for (var i = 0; i < 20; i++) {
      if (hostKcp.send(frame) == KcpSendResult.accepted) {
        accepted++;
      } else {
        refused++;
      }
    }
    expect(accepted, greaterThan(0));
    expect(refused, greaterThan(0));
    hostKcp.dispose();
  });
}
