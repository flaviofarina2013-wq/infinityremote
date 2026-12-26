import 'dart:async';

import 'package:flutter/foundation.dart';

enum ReconnectReason { dropped, restart }

/// Riprova da sola quando cade la rete o quando il PC controllato si riavvia.
class Reconnector extends ChangeNotifier {
  Reconnector({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  Timer? _timer;
  DateTime? _until;
  Future<void> Function()? _attempt;
  bool _trying = false;
  bool _disposed = false;

  int? deviceId;
  ReconnectReason reason = ReconnectReason.dropped;
  int attempts = 0;
  int _refusals = 0;

  bool get active => deviceId != null;

  void start({
    required int id,
    required ReconnectReason why,
    required Future<void> Function() attempt,
  }) {
    _timer?.cancel();
    deviceId = id;
    reason = why;
    attempts = 0;
    _refusals = 0;
    _attempt = attempt;
    final restart = why == ReconnectReason.restart;
    _until = _now().add(Duration(minutes: restart ? 10 : 3));
    // Un riavvio non dura mai meno di mezzo minuto.
    _schedule(Duration(seconds: restart ? 25 : 1));
    notifyListeners();
  }

  void _schedule(Duration wait) {
    _timer?.cancel();
    _timer = Timer(wait, _try);
  }

  Future<void> _try() async {
    final id = deviceId;
    final attempt = _attempt;
    if (id == null || attempt == null || _trying) return;
    if (_now().isAfter(_until!)) {
      stop();
      return;
    }
    _trying = true;
    attempts++;
    notifyListeners();
    try {
      await attempt();
    } catch (_) {}
    _trying = false;
    // Riuscita, annullata o ripartita per un altro dispositivo.
    if (_disposed || deviceId != id) return;
    _schedule(Duration(seconds: reason == ReconnectReason.restart ? 8 : 4));
  }

  /// Un tentativo si è aperto e richiuso senza una risposta del dispositivo.
  /// Se è ancora spento si riprova; se ci respinge, alla terza si smette.
  void unanswered(String? closeReason) {
    if (!active || closeReason == 'timeout') return;
    if (closeReason != 'assente' || ++_refusals >= 3) stop();
  }

  /// Collegati, o l'utente ha rinunciato.
  void stop() {
    if (!active) return;
    _timer?.cancel();
    _timer = null;
    deviceId = null;
    _attempt = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
