import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Hmac, sha256;

/// Primitive usate dal canale cifrato tra i due dispositivi: X25519 (RFC 7748,
/// struttura di TweetNaCl), ChaCha20-Poly1305 (RFC 8439) e HKDF-SHA256 (RFC
/// 5869). Nessun algoritmo inventato: i test usano i vettori ufficiali.
///
/// Sono sincrone di proposito: ogni frame passa di qui e non deve aspettare un
/// turno dell'event loop.
class X25519 {
  static Uint8List _random(int n) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => rng.nextInt(256)));
  }

  static Uint8List newPrivateKey() => _random(32);

  static Uint8List publicKey(Uint8List privateKey) {
    final base = Uint8List(32)..[0] = 9;
    return _scalarMult(privateKey, base);
  }

  /// Segreto condiviso, null se la chiave dell'altro è degenere (risultato
  /// tutto zero: il segreto sarebbe prevedibile).
  static Uint8List? shared(Uint8List privateKey, Uint8List peerPublic) {
    if (peerPublic.length != 32) return null;
    final out = _scalarMult(privateKey, peerPublic);
    var acc = 0;
    for (final b in out) {
      acc |= b;
    }
    return acc == 0 ? null : out;
  }

  static final Int64List _k121665 = Int64List(16)
    ..[0] = 0xDB41
    ..[1] = 1;

  static void _carry(Int64List o) {
    for (var i = 0; i < 16; i++) {
      o[i] += 1 << 16;
      final c = o[i] >> 16;
      if (i < 15) {
        o[i + 1] += c - 1;
      } else {
        o[0] += 38 * (c - 1);
      }
      o[i] -= c << 16;
    }
  }

  static void _swap(Int64List p, Int64List q, int b) {
    final c = -b;
    for (var i = 0; i < 16; i++) {
      final t = c & (p[i] ^ q[i]);
      p[i] ^= t;
      q[i] ^= t;
    }
  }

  static Uint8List _pack(Int64List n) {
    final t = Int64List.fromList(n);
    final m = Int64List(16);
    _carry(t);
    _carry(t);
    _carry(t);
    for (var j = 0; j < 2; j++) {
      m[0] = t[0] - 0xFFED;
      for (var i = 1; i < 15; i++) {
        m[i] = t[i] - 0xFFFF - ((m[i - 1] >> 16) & 1);
        m[i - 1] &= 0xFFFF;
      }
      m[15] = t[15] - 0x7FFF - ((m[14] >> 16) & 1);
      final b = (m[15] >> 16) & 1;
      m[14] &= 0xFFFF;
      _swap(t, m, 1 - b);
    }
    final o = Uint8List(32);
    for (var i = 0; i < 16; i++) {
      o[2 * i] = t[i] & 0xFF;
      o[2 * i + 1] = (t[i] >> 8) & 0xFF;
    }
    return o;
  }

  static void _add(Int64List o, Int64List a, Int64List b) {
    for (var i = 0; i < 16; i++) {
      o[i] = a[i] + b[i];
    }
  }

  static void _sub(Int64List o, Int64List a, Int64List b) {
    for (var i = 0; i < 16; i++) {
      o[i] = a[i] - b[i];
    }
  }

  static final Int64List _t = Int64List(31);

  static void _mul(Int64List o, Int64List a, Int64List b) {
    final t = _t;
    t.fillRange(0, 31, 0);
    for (var i = 0; i < 16; i++) {
      final ai = a[i];
      for (var j = 0; j < 16; j++) {
        t[i + j] += ai * b[j];
      }
    }
    for (var i = 0; i < 15; i++) {
      t[i] += 38 * t[i + 16];
    }
    for (var i = 0; i < 16; i++) {
      o[i] = t[i];
    }
    _carry(o);
    _carry(o);
  }

  static Int64List _inverse(Int64List input) {
    final c = Int64List.fromList(input);
    for (var a = 253; a >= 0; a--) {
      _mul(c, c, c);
      if (a != 2 && a != 4) _mul(c, c, input);
    }
    return c;
  }

  static Uint8List _scalarMult(Uint8List n, Uint8List p) {
    final z = Uint8List.fromList(n);
    z[31] = (n[31] & 127) | 64;
    z[0] &= 248;
    final x = Int64List(16);
    for (var i = 0; i < 16; i++) {
      x[i] = p[2 * i] + (p[2 * i + 1] << 8);
    }
    x[15] &= 0x7FFF;
    final a = Int64List(16)..[0] = 1;
    final b = Int64List.fromList(x);
    final c = Int64List(16);
    final d = Int64List(16)..[0] = 1;
    final e = Int64List(16);
    final f = Int64List(16);
    for (var i = 254; i >= 0; i--) {
      final r = (z[i >> 3] >> (i & 7)) & 1;
      _swap(a, b, r);
      _swap(c, d, r);
      _add(e, a, c);
      _sub(a, a, c);
      _add(c, b, d);
      _sub(b, b, d);
      _mul(d, e, e);
      _mul(f, a, a);
      _mul(a, c, a);
      _mul(c, b, e);
      _add(e, a, c);
      _sub(a, a, c);
      _mul(b, a, a);
      _sub(c, d, f);
      _mul(a, c, _k121665);
      _add(a, a, d);
      _mul(c, c, a);
      _mul(a, d, f);
      _mul(d, b, x);
      _mul(b, e, e);
      _swap(a, b, r);
      _swap(c, d, r);
    }
    _mul(a, a, _inverse(c));
    return _pack(a);
  }
}

class Hkdf {
  static Uint8List derive({
    required List<int> secret,
    required List<int> salt,
    required String info,
    required int length,
  }) {
    final prk = Hmac(sha256, salt).convert(secret).bytes;
    final mac = Hmac(sha256, prk);
    final out = BytesBuilder(copy: false);
    var block = <int>[];
    for (var i = 1; out.length < length; i++) {
      block = mac.convert([...block, ...utf8.encode(info), i]).bytes;
      out.add(block);
    }
    return Uint8List.sublistView(out.takeBytes(), 0, length);
  }
}

/// Una direzione del canale: sigilla o apre i messaggi con un contatore
/// implicito. Il trasporto consegna in ordine e senza buchi, quindi il
/// contatore non viaggia: un messaggio ripetuto, saltato o alterato non si
/// apre.
class SealedStream {
  static const int tagSize = 16;

  SealedStream(Uint8List key) : _key = Uint32List(8) {
    assert(key.length == 32);
    final bd = ByteData.sublistView(key);
    for (var i = 0; i < 8; i++) {
      _key[i] = bd.getUint32(i * 4, Endian.little);
    }
  }

  final Uint32List _key;
  int _counter = 0;
  int get counter => _counter;

  final Uint32List _block = Uint32List(16);
  late final Uint8List _blockBytes = Uint8List.sublistView(_block);

  /// Passa al messaggio successivo. Da chiamare solo se il messaggio sigillato
  /// è davvero partito: uno rifiutato dalla coda non consuma il contatore e
  /// non lascia mai il processo, quindi il nonce non si ripete sulla rete.
  void advance() => _counter++;

  /// [prefix] byte liberi davanti al testo cifrato, per il tipo di messaggio.
  Uint8List seal(Uint8List plain, {int prefix = 1}) {
    // Il testo cifrato parte allineato a 4 byte: si lavora a parole intere.
    final lead = (prefix + 3) & ~3;
    final buffer = Uint8List(((lead + plain.length + 3) & ~3) + tagSize);
    buffer.setRange(lead, lead + plain.length, plain);
    _initBlock();
    _xor(buffer, lead, plain.length);
    _tag(buffer, lead, plain.length, buffer, lead + plain.length);
    return Uint8List.sublistView(
      buffer,
      lead - prefix,
      lead + plain.length + tagSize,
    );
  }

  /// Apre [message] saltando [prefix] byte; null se non è autentico.
  Uint8List? open(Uint8List message, {int prefix = 1}) {
    final len = message.length - prefix - tagSize;
    if (len < 0) return null;
    final buffer = Uint8List((len + 3) & ~3);
    buffer.setRange(0, len, message, prefix);
    _initBlock();
    final tag = Uint8List(tagSize);
    _tag(buffer, 0, len, tag, 0);
    var diff = 0;
    for (var i = 0; i < tagSize; i++) {
      diff |= tag[i] ^ message[prefix + len + i];
    }
    if (diff != 0) return null;
    _xor(buffer, 0, len);
    _counter++;
    return len == buffer.length
        ? buffer
        : Uint8List.sublistView(buffer, 0, len);
  }

  int _r0 = 0, _r1 = 0, _r2 = 0, _r3 = 0, _r4 = 0;
  int _s0 = 0, _s1 = 0, _s2 = 0, _s3 = 0;

  /// Blocco 0: la chiave monouso di Poly1305.
  void _initBlock() {
    _chacha(0);
    final b = _block;
    final t0 = b[0], t1 = b[1], t2 = b[2], t3 = b[3];
    _r0 = t0 & 0x3FFFFFF;
    _r1 = ((t0 >> 26) | (t1 << 6)) & 0x3FFFF03;
    _r2 = ((t1 >> 20) | (t2 << 12)) & 0x3FFC0FF;
    _r3 = ((t2 >> 14) | (t3 << 18)) & 0x3F03FFF;
    _r4 = (t3 >> 8) & 0x00FFFFF;
    _s0 = b[4];
    _s1 = b[5];
    _s2 = b[6];
    _s3 = b[7];
  }

  void _xor(Uint8List data, int offset, int length) {
    final whole = length & ~63;
    final block = _block;
    var index = 1;
    if (whole > 0) {
      final words = data.buffer.asUint32List(
        data.offsetInBytes + offset,
        whole >> 2,
      );
      for (var w = 0; w < words.length; w += 16) {
        _chacha(index++);
        for (var i = 0; i < 16; i++) {
          words[w + i] ^= block[i];
        }
      }
    }
    if (whole < length) {
      _chacha(index);
      final stream = _blockBytes;
      for (var i = whole; i < length; i++) {
        data[offset + i] ^= stream[i - whole];
      }
    }
  }

  void _chacha(int blockIndex) {
    final k = _key;
    final n1 = _counter & 0xFFFFFFFF;
    final n2 = (_counter >> 32) & 0xFFFFFFFF;
    const m = 0xFFFFFFFF;
    var x0 = 0x61707865, x1 = 0x3320646E, x2 = 0x79622D32, x3 = 0x6B206574;
    var x4 = k[0], x5 = k[1], x6 = k[2], x7 = k[3];
    var x8 = k[4], x9 = k[5], x10 = k[6], x11 = k[7];
    var x12 = blockIndex, x13 = 0, x14 = n1, x15 = n2;
    for (var i = 0; i < 10; i++) {
      x0 = (x0 + x4) & m;
      x12 ^= x0;
      x12 = ((x12 << 16) | (x12 >> 16)) & m;
      x8 = (x8 + x12) & m;
      x4 ^= x8;
      x4 = ((x4 << 12) | (x4 >> 20)) & m;
      x0 = (x0 + x4) & m;
      x12 ^= x0;
      x12 = ((x12 << 8) | (x12 >> 24)) & m;
      x8 = (x8 + x12) & m;
      x4 ^= x8;
      x4 = ((x4 << 7) | (x4 >> 25)) & m;

      x1 = (x1 + x5) & m;
      x13 ^= x1;
      x13 = ((x13 << 16) | (x13 >> 16)) & m;
      x9 = (x9 + x13) & m;
      x5 ^= x9;
      x5 = ((x5 << 12) | (x5 >> 20)) & m;
      x1 = (x1 + x5) & m;
      x13 ^= x1;
      x13 = ((x13 << 8) | (x13 >> 24)) & m;
      x9 = (x9 + x13) & m;
      x5 ^= x9;
      x5 = ((x5 << 7) | (x5 >> 25)) & m;

      x2 = (x2 + x6) & m;
      x14 ^= x2;
      x14 = ((x14 << 16) | (x14 >> 16)) & m;
      x10 = (x10 + x14) & m;
      x6 ^= x10;
      x6 = ((x6 << 12) | (x6 >> 20)) & m;
      x2 = (x2 + x6) & m;
      x14 ^= x2;
      x14 = ((x14 << 8) | (x14 >> 24)) & m;
      x10 = (x10 + x14) & m;
      x6 ^= x10;
      x6 = ((x6 << 7) | (x6 >> 25)) & m;

      x3 = (x3 + x7) & m;
      x15 ^= x3;
      x15 = ((x15 << 16) | (x15 >> 16)) & m;
      x11 = (x11 + x15) & m;
      x7 ^= x11;
      x7 = ((x7 << 12) | (x7 >> 20)) & m;
      x3 = (x3 + x7) & m;
      x15 ^= x3;
      x15 = ((x15 << 8) | (x15 >> 24)) & m;
      x11 = (x11 + x15) & m;
      x7 ^= x11;
      x7 = ((x7 << 7) | (x7 >> 25)) & m;

      x0 = (x0 + x5) & m;
      x15 ^= x0;
      x15 = ((x15 << 16) | (x15 >> 16)) & m;
      x10 = (x10 + x15) & m;
      x5 ^= x10;
      x5 = ((x5 << 12) | (x5 >> 20)) & m;
      x0 = (x0 + x5) & m;
      x15 ^= x0;
      x15 = ((x15 << 8) | (x15 >> 24)) & m;
      x10 = (x10 + x15) & m;
      x5 ^= x10;
      x5 = ((x5 << 7) | (x5 >> 25)) & m;

      x1 = (x1 + x6) & m;
      x12 ^= x1;
      x12 = ((x12 << 16) | (x12 >> 16)) & m;
      x11 = (x11 + x12) & m;
      x6 ^= x11;
      x6 = ((x6 << 12) | (x6 >> 20)) & m;
      x1 = (x1 + x6) & m;
      x12 ^= x1;
      x12 = ((x12 << 8) | (x12 >> 24)) & m;
      x11 = (x11 + x12) & m;
      x6 ^= x11;
      x6 = ((x6 << 7) | (x6 >> 25)) & m;

      x2 = (x2 + x7) & m;
      x13 ^= x2;
      x13 = ((x13 << 16) | (x13 >> 16)) & m;
      x8 = (x8 + x13) & m;
      x7 ^= x8;
      x7 = ((x7 << 12) | (x7 >> 20)) & m;
      x2 = (x2 + x7) & m;
      x13 ^= x2;
      x13 = ((x13 << 8) | (x13 >> 24)) & m;
      x8 = (x8 + x13) & m;
      x7 ^= x8;
      x7 = ((x7 << 7) | (x7 >> 25)) & m;

      x3 = (x3 + x4) & m;
      x14 ^= x3;
      x14 = ((x14 << 16) | (x14 >> 16)) & m;
      x9 = (x9 + x14) & m;
      x4 ^= x9;
      x4 = ((x4 << 12) | (x4 >> 20)) & m;
      x3 = (x3 + x4) & m;
      x14 ^= x3;
      x14 = ((x14 << 8) | (x14 >> 24)) & m;
      x9 = (x9 + x14) & m;
      x4 ^= x9;
      x4 = ((x4 << 7) | (x4 >> 25)) & m;
    }
    final b = _block;
    b[0] = x0 + 0x61707865;
    b[1] = x1 + 0x3320646E;
    b[2] = x2 + 0x79622D32;
    b[3] = x3 + 0x6B206574;
    b[4] = x4 + k[0];
    b[5] = x5 + k[1];
    b[6] = x6 + k[2];
    b[7] = x7 + k[3];
    b[8] = x8 + k[4];
    b[9] = x9 + k[5];
    b[10] = x10 + k[6];
    b[11] = x11 + k[7];
    b[12] = x12 + blockIndex;
    b[13] = x13;
    b[14] = x14 + n1;
    b[15] = x15 + n2;
  }

  final Uint8List _last = Uint8List(16);

  /// Poly1305 su testo cifrato + lunghezze (nessun dato associato).
  void _tag(Uint8List data, int offset, int length, Uint8List out, int at) {
    final r0 = _r0, r1 = _r1, r2 = _r2, r3 = _r3, r4 = _r4;
    final s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
    var h0 = 0, h1 = 0, h2 = 0, h3 = 0, h4 = 0;

    void blocks(ByteData bd, int start, int count) {
      var a0 = h0, a1 = h1, a2 = h2, a3 = h3, a4 = h4;
      for (var p = start, end = start + count * 16; p < end; p += 16) {
        final t0 = bd.getUint32(p, Endian.little);
        final t1 = bd.getUint32(p + 4, Endian.little);
        final t2 = bd.getUint32(p + 8, Endian.little);
        final t3 = bd.getUint32(p + 12, Endian.little);
        a0 += t0 & 0x3FFFFFF;
        a1 += ((t0 >> 26) | (t1 << 6)) & 0x3FFFFFF;
        a2 += ((t1 >> 20) | (t2 << 12)) & 0x3FFFFFF;
        a3 += ((t2 >> 14) | (t3 << 18)) & 0x3FFFFFF;
        a4 += (t3 >> 8) | 0x1000000;
        final d0 = a0 * r0 + a1 * s4 + a2 * s3 + a3 * s2 + a4 * s1;
        var d1 = a0 * r1 + a1 * r0 + a2 * s4 + a3 * s3 + a4 * s2;
        var d2 = a0 * r2 + a1 * r1 + a2 * r0 + a3 * s4 + a4 * s3;
        var d3 = a0 * r3 + a1 * r2 + a2 * r1 + a3 * r0 + a4 * s4;
        var d4 = a0 * r4 + a1 * r3 + a2 * r2 + a3 * r1 + a4 * r0;
        d1 += d0 >> 26;
        d2 += d1 >> 26;
        d3 += d2 >> 26;
        d4 += d3 >> 26;
        a0 = (d0 & 0x3FFFFFF) + (d4 >> 26) * 5;
        a1 = (d1 & 0x3FFFFFF) + (a0 >> 26);
        a0 &= 0x3FFFFFF;
        a2 = d2 & 0x3FFFFFF;
        a3 = d3 & 0x3FFFFFF;
        a4 = d4 & 0x3FFFFFF;
      }
      h0 = a0;
      h1 = a1;
      h2 = a2;
      h3 = a3;
      h4 = a4;
    }

    final whole = length >> 4;
    if (whole > 0) blocks(ByteData.sublistView(data), offset, whole);
    final last = _last;
    final lastData = ByteData.sublistView(last);
    final rest = length & 15;
    if (rest > 0) {
      last.fillRange(0, 16, 0);
      last.setRange(0, rest, data, offset + length - rest);
      blocks(lastData, 0, 1);
    }
    lastData.setUint64(0, 0, Endian.little);
    lastData.setUint64(8, length, Endian.little);
    blocks(lastData, 0, 1);

    // Riduzione finale modulo 2^130 - 5.
    var c = h1 >> 26;
    h1 &= 0x3FFFFFF;
    h2 += c;
    c = h2 >> 26;
    h2 &= 0x3FFFFFF;
    h3 += c;
    c = h3 >> 26;
    h3 &= 0x3FFFFFF;
    h4 += c;
    c = h4 >> 26;
    h4 &= 0x3FFFFFF;
    h0 += c * 5;
    c = h0 >> 26;
    h0 &= 0x3FFFFFF;
    h1 += c;
    var g0 = h0 + 5;
    var g1 = h1 + (g0 >> 26);
    g0 &= 0x3FFFFFF;
    var g2 = h2 + (g1 >> 26);
    g1 &= 0x3FFFFFF;
    var g3 = h3 + (g2 >> 26);
    g2 &= 0x3FFFFFF;
    final g4 = h4 + (g3 >> 26) - (1 << 26);
    g3 &= 0x3FFFFFF;
    final keep = g4 >> 63; // -1 se h < p, 0 altrimenti
    h0 = (h0 & keep) | (g0 & ~keep);
    h1 = (h1 & keep) | (g1 & ~keep);
    h2 = (h2 & keep) | (g2 & ~keep);
    h3 = (h3 & keep) | (g3 & ~keep);
    h4 = (h4 & keep) | (g4 & ~keep & 0x3FFFFFF);

    var f = ((h0 | (h1 << 26)) & 0xFFFFFFFF) + _s0;
    final o0 = f & 0xFFFFFFFF;
    f = (((h1 >> 6) | (h2 << 20)) & 0xFFFFFFFF) + _s1 + (f >> 32);
    final o1 = f & 0xFFFFFFFF;
    f = (((h2 >> 12) | (h3 << 14)) & 0xFFFFFFFF) + _s2 + (f >> 32);
    final o2 = f & 0xFFFFFFFF;
    f = (((h3 >> 18) | (h4 << 8)) & 0xFFFFFFFF) + _s3 + (f >> 32);
    final result = ByteData.sublistView(out, at, at + 16);
    result.setUint32(0, o0, Endian.little);
    result.setUint32(4, o1, Endian.little);
    result.setUint32(8, o2, Endian.little);
    result.setUint32(12, f & 0xFFFFFFFF, Endian.little);
  }
}
