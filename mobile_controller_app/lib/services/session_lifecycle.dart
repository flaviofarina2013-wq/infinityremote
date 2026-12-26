import 'dart:async';

/// Ruolo del lato locale nella sessione PC-PC.
enum SessionRole { host, controller }

/// Fase del ciclo di vita della sessione.
enum SessionPhase { idle, negotiating, active, closed }

/// Identita' logica di una sessione: il numero non si confronta per
/// freschezza, si confronta per uguaglianza insieme al ruolo e al peer.
class SessionOwner {
  const SessionOwner({
    required this.role,
    required this.generation,
    required this.peerId,
    required this.sessionId,
    required this.convId,
    this.attemptId = 0,
  });

  final SessionRole role;
  final int generation;
  final int? peerId;
  final int? sessionId;
  final int? convId;
  final int attemptId;

  String get key => '${role.name}|$peerId|$sessionId|$convId|$attemptId';

  bool sameSession(SessionOwner other) =>
      role == other.role &&
      peerId == other.peerId &&
      sessionId == other.sessionId &&
      convId == other.convId &&
      attemptId == other.attemptId;
}

/// Scheduler iniettabile per i timer del ciclo di vita.
abstract class LifecycleScheduler {
  Object schedule(Duration delay, void Function() callback, {bool periodic = false});
  void cancel(Object handle);
}

class TimerLifecycleScheduler implements LifecycleScheduler {
  @override
  Object schedule(
    Duration delay,
    void Function() callback, {
    bool periodic = false,
  }) {
    return periodic
        ? Timer.periodic(delay, (_) => callback())
        : Timer(delay, callback);
  }

  @override
  void cancel(Object handle) {
    if (handle is Timer) handle.cancel();
  }
}

/// Tombstone delle sessioni chiuse e regole comuni host/controller.
class SessionLifecycle {
  SessionLifecycle({
    DateTime Function()? clock,
    LifecycleScheduler? scheduler,
    this.tombstoneTtl = const Duration(minutes: 2),
    this.maxTombstones = 64,
  }) : _clock = clock ?? DateTime.now,
       scheduler = scheduler ?? TimerLifecycleScheduler();

  final DateTime Function() _clock;
  final LifecycleScheduler scheduler;
  final Duration tombstoneTtl;
  final int maxTombstones;

  final Map<String, DateTime> _tombstones = {};

  void _prune() {
    final now = _clock();
    _tombstones.removeWhere((_, at) => now.difference(at) > tombstoneTtl);
  }

  bool isClosed(SessionOwner owner) {
    _prune();
    return _tombstones.containsKey(owner.key);
  }

  void markClosed(SessionOwner owner) {
    _prune();
    _tombstones.remove(owner.key);
    _tombstones[owner.key] = _clock();
    while (_tombstones.length > maxTombstones) {
      _tombstones.remove(_tombstones.keys.first);
    }
  }

  void clear() => _tombstones.clear();
}
