import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/services/host_session_controller.dart';
import 'package:pc_host_app/session/file_transfer.dart';
import 'package:pc_host_app/session/remote_tools.dart';
import 'package:pc_host_app/session/totp.dart';

import 'support/wire.dart' hide contains;

/// Un controller vero (KCP, cifratura, strumenti) collegato all'host vero.
class HostWire extends Wire {
  HostWire(this.target, {super.controllerPassword});
  final HostSessionController target;
  int _read = 0;
  late final Timer _pump = Timer.periodic(const Duration(milliseconds: 3), (_) {
    if (closed) return;
    while (_read < target.debugSentCount) {
      final data = target.debugSentAt(_read++).data;
      if (data.length > 3 && data[0] == 0x52 && data[1] == 0x56) {
        opcodes.add(data[3]);
      } else if (!controller.link.handleDatagram(data)) {
        controller.main.input(data);
      }
    }
  });

  /// Pacchetti del server mandati dall'host (per esempio la chiusura).
  final List<int> opcodes = [];

  void open({int peer = 123456789}) {
    final b = ByteData(33)
      ..setUint16(0, 0x5256)
      ..setUint8(2, 2)
      ..setUint8(3, 6)
      ..setUint32(4, peer)
      ..setUint32(8, 0x7F000001)
      ..setUint16(12, 21116)
      ..setUint32(14, 0x7F000001)
      ..setUint16(18, 21116)
      ..setUint32(20, 0x1234567)
      ..setUint32(24, 77)
      ..setUint8(28, 1)
      ..setUint32(29, 1);
    target.debugHandleDatagram(_dg(b.buffer.asUint8List()));
    _pump.isActive;
  }

  static Datagram _dg(Uint8List data) =>
      Datagram(data, InternetAddress.loopbackIPv4, 21116);

  @override
  void deliver(Uint8List datagram, bool fromHost) {
    if (fromHost) return;
    final copy = Uint8List.fromList(datagram);
    Timer(const Duration(milliseconds: 2), () {
      if (!closed) target.debugHandleDatagram(_dg(copy));
    });
  }

  @override
  Future<void> close() {
    _pump.cancel();
    return super.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.remotecontrol/system_tools');
  const bridge = MethodChannel('com.remotecontrol/host_bridge');
  final calls = <String>[];

  setUp(() {
    calls.clear();
    // Nessuna cattura vera: qui conta chi può entrare.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'protect' || 'unprotect' => Uint8List.fromList([
              for (final b
                  in call.arguments['data'] as Uint8List? ?? Uint8List(0))
                b ^ 0x5A,
            ]),
            'system' => {'computer': 'PC-VERO', 'load': 3},
            'macs' || 'monitors' => <Object?>[],
            _ => true,
          };
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  late HostSessionController host;
  late HostWire wire;
  late RemoteTools tools;

  Future<void> connect({
    FutureOr<void> Function(HostSessionController h)? prepare,
    String hostPassword = 'segreta',
    String controllerPassword = 'segreta',
    int peer = 123456789,
  }) async {
    host = HostSessionController()
      ..myDeviceId = 987654321
      ..connectionState = HostConnectionState.readyOnline
      ..sessionPassword = hostPassword
      ..debugSetFakeTransport(true)
      ..debugSetServer(InternetAddress.loopbackIPv4);
    await prepare?.call(host);
    wire = HostWire(host, controllerPassword: controllerPassword);
    tools = RemoteTools(
      link: wire.controller.link,
      files: const DiskFiles(),
      permissions: () => HostPermissions(files: false, commands: false),
    );
    wire.open(peer: peer);
    wire.controller.link.start();
  }

  Future<void> finish() async {
    tools.dispose();
    await wire.close();
    host.dispose();
  }

  Future<void> pause([int ms = 300]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('con la password giusta si lavora subito', () async {
    await connect();
    await until(() => tools.remote != null);
    expect(wire.controller.link.verified, isTrue);
    expect((await tools.system(SystemQuery.overview))['computer'], 'PC-VERO');
    expect(await tools.transfers.list(dirOf()), isNotNull);
    await finish();
  });

  test(
    'chi chiede conferma: prima del sì non passa niente, neanche con la password',
    () async {
      await connect(prepare: (h) => h.permissions.askEveryTime = true);
      await until(() => tools.waitingApproval);
      await until(() => host.pendingApproval != null);
      expect(tools.remote, isNull);
      expect(await tools.system(SystemQuery.overview), {'err': 'refused'});
      expect(await tools.command(RemoteCommand.lock), 'refused');
      await expectLater(tools.transfers.list(dirOf()), throwsA(anything));
      tools.pen.begin(5, 5);
      await pause();
      expect(calls, isNot(contains('draw')));
      expect(calls, isNot(contains('lock')));

      host.answerApproval(true);
      await until(() => tools.remote != null);
      expect(tools.waitingApproval, isFalse);
      expect((await tools.system(SystemQuery.overview))['computer'], 'PC-VERO');
      await finish();
    },
  );

  test('PC senza password: gli strumenti chiedono una volta sola', () async {
    await connect(hostPassword: '', controllerPassword: '');
    await until(() => tools.remote != null);
    expect(host.pendingApproval, isNull, reason: 'per guardare non serve');
    final answer = tools.system(SystemQuery.overview);
    await until(() => host.pendingApproval != null);
    expect(host.pendingApproval!.wholeSession, isFalse);
    await until(() => tools.toolsWaiting);
    host.answerApproval(true);
    await until(() => !tools.toolsWaiting);
    expect((await answer)['computer'], 'PC-VERO');
    expect((await tools.system(SystemQuery.overview))['computer'], 'PC-VERO');
    expect(host.pendingApproval, isNull);
    await finish();
  });

  test('dopo un no la stessa domanda non torna subito', () async {
    var now = DateTime(2026, 12, 26, 10);
    await connect(
      hostPassword: '',
      controllerPassword: '',
      prepare: (h) => h.debugSetClock(() => now),
    );
    await until(() => tools.remote != null);
    final answer = tools.system(SystemQuery.overview);
    await until(() => host.pendingApproval != null);
    host.answerApproval(false);
    expect(await answer, {'err': 'refused'});
    expect(await tools.system(SystemQuery.overview), {'err': 'refused'});
    expect(host.pendingApproval, isNull);
    now = now.add(const Duration(seconds: 11));
    final again = tools.system(SystemQuery.overview);
    await until(() => host.pendingApproval != null);
    host.answerApproval(true);
    expect((await again)['computer'], 'PC-VERO');
    await finish();
  });

  test('verifica in due passaggi: entra solo chi ha il codice', () async {
    final secret = Uint8List.fromList(utf8.encode('12345678901234567890'));
    await connect(
      prepare: (h) async => expect(await h.enableTwoStep(secret), isTrue),
    );
    await until(() => tools.codeNeeded);
    expect(tools.remote, isNull);
    final right = Totp.code(secret, Totp.stepAt(DateTime.now()));
    tools.sendCode(right == '111111' ? '222222' : '111111');
    await until(() => tools.codeWrong);
    expect(await tools.system(SystemQuery.overview), {'err': 'refused'});
    tools.sendCode(Totp.code(secret, Totp.stepAt(DateTime.now())));
    await until(() => tools.remote != null);
    expect(tools.codeNeeded, isFalse);
    expect(host.pendingApproval, isNull);
    host.disableTwoStep();
    await finish();
  });

  test('troppi codici sbagliati chiudono la sessione', () async {
    final secret = Uint8List.fromList(utf8.encode('12345678901234567890'));
    await connect(
      prepare: (h) async => expect(await h.enableTwoStep(secret), isTrue),
    );
    await until(() => tools.codeNeeded);
    for (var i = 0; i < TotpGuard.maxErrors; i++) {
      tools.sendCode('12$i');
      await pause(60);
    }
    await until(() => host.activeConvId == null);
    expect(wire.opcodes, contains(RvProtocol.opDisconnectNotify));
    host.disableTwoStep();
    await finish();
  });

  test('un dispositivo bloccato non apre nessuna sessione', () async {
    await connect(prepare: (h) => h.rules.block(123456789, true));
    await until(() => wire.opcodes.contains(RvProtocol.opDisconnectNotify));
    expect(host.activeConvId, isNull);
    expect(host.accessLog.entries.first.outcome, 'refused');
    expect(tools.remote, isNull);
    await finish();
  });

  test('sessione dimenticata aperta: si chiude dopo i minuti scelti', () async {
    var now = DateTime(2026, 12, 26, 10);
    await connect(
      prepare: (h) {
        h.debugSetClock(() => now);
        h.permissions
          ..idleMinutes = 5
          ..lockAtEnd = true;
      },
    );
    await until(() => tools.remote != null);
    // Il controller è vivo (manda segni di vita) ma nessuno tocca niente.
    void pass(int minutes) {
      for (var i = 0; i < minutes * 12 && host.activeConvId != null; i++) {
        now = now.add(const Duration(seconds: 5));
        final alive = ByteData(KcpSession.headerSize)
          ..setUint32(0, 0x1234567, Endian.little)
          ..setUint8(4, KcpSession.cmdWask)
          ..setUint16(6, 512, Endian.little);
        host.debugHandleDatagram(HostWire._dg(alive.buffer.asUint8List()));
        host.debugRunStatsTick();
      }
    }

    pass(4);
    expect(host.activeConvId, isNotNull);
    pass(2);
    expect(host.activeConvId, isNull);
    await pause(50);
    expect(calls, contains('lock'), reason: 'il PC si blocca a fine sessione');
    await finish();
  });

  test('chiudere da questo PC non lo blocca', () async {
    await connect(prepare: (h) => h.permissions.lockAtEnd = true);
    await until(() => tools.remote != null);
    host.disconnectActiveClient();
    await pause(50);
    expect(calls, isNot(contains('lock')));
    await finish();
  });
}

String dirOf() => Directory.systemTemp.path;
