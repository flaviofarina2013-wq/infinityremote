import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/session/session_link.dart';

/// Due dispositivi collegati da una rete finta con ritardo e perdite.
class Wire {
  Wire({
    String hostPassword = 'segreta',
    String controllerPassword = 'segreta',
    this.loss = 0,
    this.delayMs = 5,
    this.tamper,
  }) {
    host = End(this, true, hostPassword);
    controller = End(this, false, controllerPassword);
  }

  final double loss;
  final int delayMs;
  final Random rng = Random(5);

  /// Simula chi sta in mezzo: può cambiare o togliere un datagramma.
  final Uint8List? Function(Uint8List datagram, bool fromHost)? tamper;
  late final End host, controller;
  bool closed = false;

  void deliver(Uint8List datagram, bool fromHost) {
    if (rng.nextDouble() < loss) return;
    final data = tamper == null ? datagram : tamper!(datagram, fromHost);
    if (data == null) return;
    Timer(Duration(milliseconds: delayMs), () {
      if (closed) return;
      final to = fromHost ? controller : host;
      if (!to.link.handleDatagram(data)) to.main.input(data);
    });
  }

  Future<void> close() async {
    closed = true;
    host.dispose();
    controller.dispose();
  }
}

class End {
  End(Wire wire, bool isHost, String password) {
    main = KcpSession(
      convId: 0x1234567,
      outputCallback: (d) => wire.deliver(d, isHost),
      onMessageReceived: (m) {
        final plain = link.open(m);
        if (plain != null) received.add(plain);
      },
    );
    link = SessionLink(
      isHost: isHost,
      convId: 0x1234567,
      sessionId: 77,
      password: password,
      sendMain: (m) => main.send(m) == KcpSendResult.accepted,
      sendDatagram: (d) => wire.deliver(d, isHost),
      onSecure: () => secured++,
      onError: errors.add,
      onJson: json.add,
    );
  }

  late final KcpSession main;
  late final SessionLink link;
  final List<Uint8List> received = [];
  final List<Map<String, dynamic>> json = [];
  final List<String> errors = [];
  int secured = 0;

  void send(List<int> message) {
    final m = Uint8List.fromList(message);
    if (!link.secure) {
      main.send(m);
    } else if (main.send(link.seal(m)) == KcpSendResult.accepted) {
      link.sealedSent();
    }
  }

  void dispose() {
    link.dispose();
    main.dispose();
  }
}

Future<void> until(bool Function() test, [int seconds = 10]) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!test()) {
    if (DateTime.now().isAfter(end)) fail('tempo scaduto');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

bool contains(Uint8List hay, List<int> needle) {
  for (var i = 0; i + needle.length <= hay.length; i++) {
    var ok = true;
    for (var j = 0; ok && j < needle.length; j++) {
      ok = hay[i + j] == needle[j];
    }
    if (ok) return true;
  }
  return false;
}
