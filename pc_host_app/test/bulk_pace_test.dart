import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/network/kcp_transport.dart';
import 'package:pc_host_app/session/session_link.dart';

import 'support/fine_timers.dart';

/// Rete con una strozzatura: i pacchetti fanno la fila, quelli che non ci
/// stanno si perdono, e l'arrivo oscilla come sul Wi-Fi.
class _Bottleneck {
  _Bottleneck(this.mbps, this.jitterMs);
  final double mbps;
  final int jitterMs;
  final Random rng = Random(3);
  final Stopwatch clock = Stopwatch()..start();
  double _free = 0;
  double _lastArrival = 0;
  double queueMs = 0;
  int bytes = 0;

  void send(Uint8List d, void Function(Uint8List) to, {bool limited = true}) {
    final now = clock.elapsedMicroseconds / 1000;
    var out = now;
    if (limited) {
      queueMs = max(0, _free - now);
      if (queueMs > 250) return;
      _free = max(now, _free) + (d.length + 28) * 8 / (mbps * 1000);
      out = _free;
      bytes += d.length;
    }
    var arrival = out + 4 + (jitterMs == 0 ? 0 : rng.nextInt(jitterMs));
    if (limited) arrival = _lastArrival = max(arrival, _lastArrival);
    Timer(
      Duration(microseconds: ((arrival - now) * 1000).round()),
      () => to(d),
    );
  }
}

/// Riempie la strozzatura con un file e misura velocità e coda.
Future<(double mbps, double queueP90)> _run(double mbps, int jitter) async {
  final net = _Bottleneck(mbps, jitter);
  late final SessionLink host, controller;
  late final KcpSession hostMain, controllerMain;
  hostMain = KcpSession(
    convId: 9,
    outputCallback: (d) => net.send(d, controllerMain.input),
    onMessageReceived: (m) => host.open(m),
  );
  controllerMain = KcpSession(
    convId: 9,
    outputCallback: (d) => net.send(d, hostMain.input, limited: false),
    onMessageReceived: (m) => controller.open(m),
  );
  SessionLink link(bool isHost, KcpSession main) => SessionLink(
    isHost: isHost,
    convId: 9,
    sessionId: 1,
    password: 'x',
    sendMain: (m) => main.send(m) == KcpSendResult.accepted,
    sendDatagram: (d) => net.send(
      d,
      (d) => (isHost ? controller : host).handleDatagram(d),
      limited: isHost,
    ),
    onSecure: () {},
    onError: (_) {},
  );
  host = link(true, hostMain);
  controller = link(false, controllerMain);
  controller.start();
  while (!host.secure || !controller.secure) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  final chunk = Uint8List(8192);
  final queue = <double>[];
  final feeder = Timer.periodic(const Duration(milliseconds: 4), (_) {
    while (host.bulkPending <= host.bulkWindowBytes) {
      host.sendBulk(chunk);
    }
    queue.add(net.queueMs);
  });
  await Future<void>.delayed(const Duration(seconds: 2));
  final from = net.bytes;
  queue.clear();
  final sw = Stopwatch()..start();
  await Future<void>.delayed(const Duration(seconds: 4));
  final speed = (net.bytes - from) * 8 / sw.elapsedMicroseconds;
  feeder.cancel();
  for (final e in [host, controller]) {
    e.dispose();
  }
  hostMain.dispose();
  controllerMain.dispose();
  queue.sort();
  return (speed, queue[(queue.length * .9).floor()]);
}

void main() {
  setUpAll(useFineTimers);

  test('usa la rete quasi tutta senza riempirla, anche se oscilla', () async {
    const nets = [(40.0, 0), (40.0, 30), (6.0, 0), (6.0, 30)];
    final results = await Future.wait([for (final (m, j) in nets) _run(m, j)]);
    for (var i = 0; i < nets.length; i++) {
      final (mbps, jitter) = nets[i];
      final (speed, queue) = results[i];
      final label =
          '$mbps Mbps ±$jitter ms: ${speed.toStringAsFixed(1)} Mbps, '
          'coda ${queue.toStringAsFixed(0)} ms';
      printOnFailure(label);
      expect(speed, greaterThan(mbps * .5), reason: label);
      expect(queue, lessThan(45), reason: label);
    }
  });
}
