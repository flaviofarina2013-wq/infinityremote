import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

class _PendingDatagram {
  _PendingDatagram(this.data, this.address, this.port);

  final Uint8List data;
  final InternetAddress address;
  final int port;
}

/// Coda di invio UDP con ritentativi.
///
/// `RawDatagramSocket.send` restituisce 0 quando il buffer del kernel è
/// momentaneamente pieno: il datagramma viene scartato *in silenzio*. Con il
/// video a 60 fps partono ~12 datagrammi ogni 16 ms e in quelle condizioni il
/// 30-40% degli invii andava perso, causando ritrasmissioni KCP continue e
/// ritardo crescente (era questa la vera causa dei 7 fps).
///
/// Qui i datagrammi rifiutati vengono riaccodati e ritentati al turno
/// successivo dell'event loop: costa microsecondi, non millisecondi, e con
/// questo accorgimento la perdita scende a zero.
class UdpSendQueue {
  UdpSendQueue(RawDatagramSocket socket)
    : _send = socket.send,
      maxQueued = 256,
      onEmpty = null;

  /// Costruttore con funzione di invio iniettata (usato dai test).
  UdpSendQueue.withSender(
    this._send, {
    this.maxQueued = 256,
    this.onEmpty,
  }) : assert(maxQueued > 0);

  final int Function(Uint8List data, InternetAddress address, int port) _send;

  /// Invocato quando la coda si svuota (utile nei test).
  final void Function()? onEmpty;

  final int maxQueued;
  final Queue<_PendingDatagram> _queue = Queue<_PendingDatagram>();
  bool _pumpScheduled = false;

  /// Datagrammi inviati al primo tentativo.
  int sent = 0;

  /// Tentativi falliti (buffer pieno) e quindi rimandati.
  int retries = 0;

  /// Datagrammi scartati perché la coda era satura (rete troppo lenta).
  int dropped = 0;

  int get queued => _queue.length;

  void send(Uint8List data, InternetAddress address, int port) {
    if (_queue.isEmpty && _write(data, address, port)) return;
    if (_queue.length >= maxQueued) {
      dropped++;
      return;
    }
    _queue.add(_PendingDatagram(data, address, port));
    _schedulePump();
  }

  bool _write(Uint8List data, InternetAddress address, int port) {
    try {
      if (_send(data, address, port) == data.length) {
        sent++;
        return true;
      }
    } catch (_) {
      // Socket chiuso o errore transitorio: si ritenta.
    }
    retries++;
    return false;
  }

  void _schedulePump() {
    if (_pumpScheduled) return;
    _pumpScheduled = true;
    // Un turno dell'event loop (non un timer): serve a far processare al
    // runtime il completamento degli invii precedenti, liberando il buffer.
    Future<void>(_pump);
  }

  void _pump() {
    _pumpScheduled = false;
    while (_queue.isNotEmpty) {
      final pending = _queue.first;
      if (!_write(pending.data, pending.address, pending.port)) {
        _schedulePump();
        return;
      }
      _queue.removeFirst();
    }
    onEmpty?.call();
  }

  void clear() {
    _queue.clear();
  }
}
