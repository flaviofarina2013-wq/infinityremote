import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Codici a tempo di 6 cifre (RFC 6238), quelli di Google Authenticator,
/// Microsoft Authenticator, Aegis e simili.
class Totp {
  static const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  static const int periodSeconds = 30;

  /// Chiave nuova di 160 bit.
  static Uint8List newSecret() {
    final rng = Random.secure();
    return Uint8List.fromList([for (var i = 0; i < 20; i++) rng.nextInt(256)]);
  }

  static String base32(Uint8List bytes) {
    final out = StringBuffer();
    var buffer = 0, bits = 0;
    for (final b in bytes) {
      buffer = (buffer << 8) | b;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        out.write(_alphabet[(buffer >> bits) & 31]);
      }
      buffer &= (1 << bits) - 1;
    }
    if (bits > 0) out.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return '$out';
  }

  /// Indirizzo che le app leggono dal codice QR.
  static String uri(Uint8List secret, String account) =>
      'otpauth://totp/InfinityRemote:${Uri.encodeComponent(account)}'
      '?secret=${base32(secret)}&issuer=InfinityRemote';

  static String code(Uint8List secret, int step) {
    final message = ByteData(8)..setUint64(0, step);
    final hash = Hmac(sha1, secret).convert(message.buffer.asUint8List()).bytes;
    final at = hash.last & 15;
    final value =
        ((hash[at] & 127) << 24) |
        (hash[at + 1] << 16) |
        (hash[at + 2] << 8) |
        hash[at + 3];
    return (value % 1000000).toString().padLeft(6, '0');
  }

  static int stepAt(DateTime time) =>
      time.millisecondsSinceEpoch ~/ 1000 ~/ periodSeconds;
}

/// Controlla i codici: ognuno vale una volta sola e, dopo troppi errori, si
/// aspetta. Così provarli tutti non serve a niente.
class TotpGuard {
  TotpGuard({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  static const int maxErrors = 5;
  static const Duration pause = Duration(minutes: 5);

  final DateTime Function() _now;
  int _lastStep = -1;
  int _errors = 0;
  DateTime? _lockedUntil;

  bool get locked => _lockedUntil != null && _now().isBefore(_lockedUntil!);

  bool check(Uint8List secret, String typed) {
    if (locked) return false;
    final digits = typed.replaceAll(RegExp(r'\s'), '');
    if (digits.length == 6) {
      final step = Totp.stepAt(_now());
      // Un passo prima e uno dopo: gli orologi non sono mai identici.
      for (var s = step - 1; s <= step + 1; s++) {
        if (s <= _lastStep || !_same(Totp.code(secret, s), digits)) continue;
        _lastStep = s;
        _errors = 0;
        _lockedUntil = null;
        return true;
      }
    }
    if (++_errors >= maxErrors) {
      _errors = 0;
      _lockedUntil = _now().add(pause);
    }
    return false;
  }

  static bool _same(String a, String b) {
    final x = utf8.encode(a), y = utf8.encode(b);
    if (x.length != y.length) return false;
    var diff = 0;
    for (var i = 0; i < x.length; i++) {
      diff |= x[i] ^ y[i];
    }
    return diff == 0;
  }
}

/// Password facile da dettare: niente caratteri che si confondono.
String randomPassword([int length = 8]) {
  const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
  final rng = Random.secure();
  return [
    for (var i = 0; i < length; i++) chars[rng.nextInt(chars.length)],
  ].join();
}
