import 'dart:async';

/// Lavagna: segni disegnati sopra lo schermo dell'altro dispositivo. I punti
/// partono a gruppi, così una linea veloce non riempie la coda dei comandi.
class WhiteboardPen {
  WhiteboardPen(this._send);

  /// Manda un messaggio; falso se la coda è piena.
  final bool Function(Map<String, dynamic> message) _send;

  static const List<int> colors = [
    0xFF3B30,
    0xFFCC00,
    0x34C759,
    0x32ADE6,
    0xFFFFFF,
  ];

  int color = colors.first;
  int width = 6;
  int _stroke = 0;
  bool _down = false;
  final List<int> _points = [];
  Timer? _timer;

  bool get drawing => _down;

  /// Coordinate 0..65535 sullo schermo mostrato.
  void begin(int x, int y) {
    end();
    _down = true;
    _stroke++;
    _points.addAll([x, y]);
    _flush();
  }

  void moveTo(int x, int y) {
    if (!_down) return;
    final n = _points.length;
    if (n >= 2 && _points[n - 2] == x && _points[n - 1] == y) return;
    _points.addAll([x, y]);
    _timer ??= Timer(const Duration(milliseconds: 25), _flush);
  }

  void end() {
    if (!_down) return;
    _down = false;
    _flush();
  }

  void clear() {
    _down = false;
    _points.clear();
    _timer?.cancel();
    _timer = null;
    _send({'k': 'draw', 'clear': true});
  }

  void _flush() {
    _timer?.cancel();
    _timer = null;
    if (_points.isEmpty) return;
    final sent = _send({
      'k': 'draw',
      's': _stroke,
      'c': color,
      'w': width,
      'p': List<int>.of(_points),
    });
    if (sent) {
      _points.clear();
    } else if (_points.length > 4000) {
      _points.clear();
    } else {
      _timer = Timer(const Duration(milliseconds: 40), _flush);
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Tratto ricevuto e controllato: solo numeri nei limiti.
class WhiteboardStroke {
  const WhiteboardStroke(this.id, this.color, this.width, this.points);
  final int id;
  final int color;
  final int width;

  /// x0, y0, x1, y1... tra 0 e 65535.
  final List<int> points;

  static WhiteboardStroke? parse(Map<String, dynamic> m) {
    final points = m['p'];
    if (m['s'] is! int || points is! List) return null;
    if (points.length < 2 || points.length > 8000 || points.length.isOdd) {
      return null;
    }
    final clean = <int>[];
    for (final p in points) {
      if (p is! int) return null;
      clean.add(p.clamp(0, 65535));
    }
    return WhiteboardStroke(
      m['s'] as int,
      m['c'] is int ? (m['c'] as int) & 0xFFFFFF : 0xFF3B30,
      m['w'] is int ? (m['w'] as int).clamp(1, 40) : 6,
      clean,
    );
  }
}
