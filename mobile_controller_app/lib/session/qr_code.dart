import 'dart:convert';
import 'dart:typed_data';

/// Codice QR (testo in byte, correzione M, versioni 1-10): abbastanza per la
/// chiave di un'app di autenticazione, senza dipendenze.
class QrCode {
  QrCode._(this.size, this._dark);

  final int size;
  final Uint8List _dark;

  bool isDark(int x, int y) => _dark[y * size + x] != 0;

  // Per versione: byte di correzione per blocco, blocchi corti, dati per
  // blocco corto, blocchi lunghi (un byte di dati in più).
  static const List<(int ecc, int short, int data, int long)> _blocks = [
    (10, 1, 16, 0),
    (16, 1, 28, 0),
    (26, 1, 44, 0),
    (18, 2, 32, 0),
    (24, 2, 43, 0),
    (16, 4, 27, 0),
    (18, 4, 31, 0),
    (22, 2, 38, 2),
    (22, 3, 36, 2),
    (26, 4, 43, 1),
  ];
  static const List<List<int>> _alignment = [
    [],
    [6, 18],
    [6, 22],
    [6, 26],
    [6, 30],
    [6, 34],
    [6, 22, 38],
    [6, 24, 42],
    [6, 26, 46],
    [6, 28, 50],
  ];

  /// Null se il testo è troppo lungo (oltre 213 byte).
  static QrCode? encode(String text) {
    final bytes = utf8.encode(text);
    for (var v = 1; v <= 10; v++) {
      final (_, short, data, long) = _blocks[v - 1];
      final capacity = short * data + long * (data + 1);
      final header = v < 10 ? 2 : 3;
      if (bytes.length + header > capacity) continue;
      return _build(v, _withCorrection(v, _payload(v, bytes, capacity)));
    }
    return null;
  }

  static Uint8List _payload(int version, List<int> bytes, int capacity) {
    final bits = <int>[];
    void put(int value, int count) {
      for (var i = count - 1; i >= 0; i--) {
        bits.add((value >> i) & 1);
      }
    }

    put(4, 4);
    put(bytes.length, version < 10 ? 8 : 16);
    for (final b in bytes) {
      put(b, 8);
    }
    final free = capacity * 8 - bits.length;
    put(0, free < 4 ? free : 4);
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final out = Uint8List(capacity);
    for (var i = 0; i < bits.length; i++) {
      out[i >> 3] |= bits[i] << (7 - (i & 7));
    }
    for (var i = bits.length >> 3, pad = 0xEC; i < capacity; i++, pad ^= 0xFD) {
      out[i] = pad;
    }
    return out;
  }

  static int _multiply(int a, int b) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >> 7) * 0x11D);
      z ^= ((b >> i) & 1) * a;
    }
    return z & 0xFF;
  }

  static Uint8List _divisor(int degree) {
    final out = Uint8List(degree);
    out[degree - 1] = 1;
    var root = 1;
    for (var i = 0; i < degree; i++) {
      for (var j = 0; j < degree; j++) {
        out[j] = _multiply(out[j], root);
        if (j + 1 < degree) out[j] ^= out[j + 1];
      }
      root = _multiply(root, 2);
    }
    return out;
  }

  static Uint8List _remainder(Uint8List data, Uint8List divisor) {
    final out = Uint8List(divisor.length);
    for (final b in data) {
      final factor = b ^ out[0];
      out.setRange(0, out.length - 1, out, 1);
      out[out.length - 1] = 0;
      for (var i = 0; i < out.length; i++) {
        out[i] ^= _multiply(divisor[i], factor);
      }
    }
    return out;
  }

  static Uint8List _withCorrection(int version, Uint8List payload) {
    final (ecc, short, data, long) = _blocks[version - 1];
    final divisor = _divisor(ecc);
    final blocks = <Uint8List>[];
    var at = 0;
    for (var i = 0; i < short + long; i++) {
      final n = data + (i < short ? 0 : 1);
      blocks.add(Uint8List.sublistView(payload, at, at += n));
    }
    final checks = [for (final b in blocks) _remainder(b, divisor)];
    return Uint8List.fromList([
      for (var i = 0; i <= data; i++)
        for (final b in blocks)
          if (i < b.length) b[i],
      for (var i = 0; i < ecc; i++)
        for (final c in checks) c[i],
    ]);
  }

  static QrCode _build(int version, Uint8List codewords) {
    final size = 17 + 4 * version;
    final dark = Uint8List(size * size);
    final fixed = Uint8List(size * size);
    void set(int x, int y, bool on) {
      dark[y * size + x] = on ? 1 : 0;
      fixed[y * size + x] = 1;
    }

    for (var i = 0; i < size; i++) {
      set(6, i, i.isEven);
      set(i, 6, i.isEven);
    }
    for (final (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)]) {
      for (var dy = -4; dy <= 4; dy++) {
        for (var dx = -4; dx <= 4; dx++) {
          final x = cx + dx, y = cy + dy;
          if (x < 0 || y < 0 || x >= size || y >= size) continue;
          final d = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
          set(x, y, d != 2 && d != 4);
        }
      }
    }
    final centers = _alignment[version - 1];
    for (final cy in centers) {
      for (final cx in centers) {
        final corner =
            (cx == 6 && cy == 6) ||
            (cx == 6 && cy == centers.last) ||
            (cx == centers.last && cy == 6);
        if (corner) continue;
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final d = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
            set(cx + dx, cy + dy, d != 1);
          }
        }
      }
    }
    void format(int mask) {
      // Correzione M = 00.
      var rem = mask;
      for (var i = 0; i < 10; i++) {
        rem = (rem << 1) ^ ((rem >> 9) * 0x537);
      }
      final bits = ((mask << 10) | rem) ^ 0x5412;
      bool bit(int i) => (bits >> i) & 1 != 0;
      for (var i = 0; i <= 5; i++) {
        set(8, i, bit(i));
      }
      set(8, 7, bit(6));
      set(8, 8, bit(7));
      set(7, 8, bit(8));
      for (var i = 9; i < 15; i++) {
        set(14 - i, 8, bit(i));
      }
      for (var i = 0; i < 8; i++) {
        set(size - 1 - i, 8, bit(i));
      }
      for (var i = 8; i < 15; i++) {
        set(8, size - 15 + i, bit(i));
      }
      set(8, size - 8, true);
    }

    format(0);
    if (version >= 7) {
      var rem = version;
      for (var i = 0; i < 12; i++) {
        rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
      }
      final bits = (version << 12) | rem;
      for (var i = 0; i < 18; i++) {
        final on = (bits >> i) & 1 != 0;
        final a = size - 11 + i % 3, b = i ~/ 3;
        set(a, b, on);
        set(b, a, on);
      }
    }

    var i = 0;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      final upward = (right + 1) & 2 == 0;
      for (var v = 0; v < size; v++) {
        final y = upward ? size - 1 - v : v;
        for (final x in [right, right - 1]) {
          final at = y * size + x;
          if (fixed[at] != 0 || i >= codewords.length * 8) continue;
          dark[at] = (codewords[i >> 3] >> (7 - (i & 7))) & 1;
          i++;
        }
      }
    }

    void apply(int mask) {
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final flip = switch (mask) {
            0 => (x + y) % 2 == 0,
            1 => y % 2 == 0,
            2 => x % 3 == 0,
            3 => (x + y) % 3 == 0,
            4 => (x ~/ 3 + y ~/ 2) % 2 == 0,
            5 => x * y % 2 + x * y % 3 == 0,
            6 => (x * y % 2 + x * y % 3) % 2 == 0,
            _ => ((x + y) % 2 + x * y % 3) % 2 == 0,
          };
          if (flip && fixed[y * size + x] == 0) dark[y * size + x] ^= 1;
        }
      }
    }

    var best = 0, lowest = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      apply(mask);
      format(mask);
      final score = _penalty(dark, size);
      if (score < lowest) {
        lowest = score;
        best = mask;
      }
      apply(mask);
    }
    apply(best);
    format(best);
    return QrCode._(size, dark);
  }

  /// Più è basso, più il codice si legge bene.
  static int _penalty(Uint8List dark, int size) {
    var score = 0, total = 0;
    for (var a = 0; a < size; a++) {
      for (final vertical in [false, true]) {
        int at(int b) => vertical ? dark[b * size + a] : dark[a * size + b];
        var run = 1;
        for (var b = 1; b <= size; b++) {
          if (b < size && at(b) == at(b - 1)) {
            run++;
            continue;
          }
          if (run >= 5) score += run - 2;
          run = 1;
        }
        var bits = 0;
        for (var b = 0; b < size; b++) {
          bits = ((bits << 1) | at(b)) & 0x7FF;
          if (b >= 10 && (bits == 0x05D || bits == 0x5D0)) score += 40;
        }
      }
      for (var x = 0; x < size; x++) {
        final v = dark[a * size + x];
        total += v;
        if (a + 1 < size &&
            x + 1 < size &&
            dark[a * size + x + 1] == v &&
            dark[(a + 1) * size + x] == v &&
            dark[(a + 1) * size + x + 1] == v) {
          score += 3;
        }
      }
    }
    final percent = total * 100 ~/ (size * size);
    return score + (percent - 50).abs() ~/ 5 * 10;
  }
}
