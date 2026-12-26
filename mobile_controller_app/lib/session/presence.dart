import 'package:flutter/foundation.dart';

enum Presence { unknown, offline, online, busy }

/// Chi è acceso, secondo il server. Un server che non conosce la domanda non
/// risponde: allora lo stato resta sconosciuto e l'interfaccia non lo mostra.
class PresenceBoard extends ChangeNotifier {
  final Map<int, Presence> _states = {};
  DateTime? _heardAt;

  /// Vero se il server ha risposto almeno una volta.
  bool get supported => _heardAt != null;

  Presence of(int id) => _states[id] ?? Presence.unknown;

  int online(Iterable<int> ids) => ids
      .where((id) => of(id) == Presence.online || of(id) == Presence.busy)
      .length;

  /// Risposta del server: 0 spento, 1 acceso, 2 in una sessione.
  void apply(Map<int, int> states) {
    var changed = _heardAt == null;
    _heardAt = DateTime.now();
    states.forEach((id, code) {
      final next = switch (code) {
        1 => Presence.online,
        2 => Presence.busy,
        _ => Presence.offline,
      };
      if (_states[id] == next) return;
      _states[id] = next;
      changed = true;
    });
    if (changed) notifyListeners();
  }

  /// Server cambiato o irraggiungibile: quello che si sapeva non vale più.
  void clear() {
    if (_heardAt == null && _states.isEmpty) return;
    _heardAt = null;
    _states.clear();
    notifyListeners();
  }
}
