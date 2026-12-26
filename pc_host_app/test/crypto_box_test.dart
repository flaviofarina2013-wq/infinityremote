import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/session/crypto_box.dart';

Uint8List hex(String s) {
  final clean = s.replaceAll(RegExp(r'\s'), '');
  return Uint8List.fromList([
    for (var i = 0; i < clean.length; i += 2)
      int.parse(clean.substring(i, i + 2), radix: 16),
  ]);
}

void main() {
  test('X25519: vettori RFC 7748', () {
    expect(
      X25519.shared(
        hex('a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4'),
        hex('e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c'),
      ),
      hex('c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552'),
    );
    // Coppia calcolata con OpenSSL.
    final a = hex(
      '77076d0a7318a57d3c16c17251b26645df4c2f92ebc0992ac177fba51db92c2a',
    );
    final b = hex(
      '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
    );
    final pubA = X25519.publicKey(a);
    final pubB = X25519.publicKey(b);
    expect(
      pubA,
      hex('f8a9535a2d2ff605e8e144d54f4ef5c62313a2055dbb21fddd3fd9c299eb015d'),
    );
    expect(
      pubB,
      hex('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f'),
    );
    expect(X25519.shared(a, pubB), X25519.shared(b, pubA));
    // Chiave degenere: segreto nullo, da rifiutare.
    expect(X25519.shared(a, Uint8List(32)), isNull);
  });

  test('HKDF-SHA256: valore calcolato con OpenSSL', () {
    expect(
      Hkdf.derive(
        secret: Uint8List(22)..fillRange(0, 22, 0x0b),
        salt: hex('000102030405060708090a0b0c'),
        info: 'infinityremote',
        length: 42,
      ),
      hex(hkdfVector),
    );
  });

  test('ChaCha20-Poly1305: vettori indipendenti di ogni lunghezza', () {
    for (final (counter, plain, sealed) in aeadVectors) {
      final s = SealedStream(hex(aeadKey));
      for (var i = 0; i < counter; i++) {
        s.advance();
      }
      final out = s.seal(hex(plain));
      expect(Uint8List.sublistView(out, 1), hex(sealed));
    }
  });

  test('apre solo messaggi integri, nell ordine giusto e una volta sola', () {
    final rng = Random(3);
    final key = X25519.newPrivateKey();
    final tx = SealedStream(key), rx = SealedStream(key);
    for (final len in [0, 1, 15, 16, 17, 63, 64, 65, 1175, 4096, 100001]) {
      final plain = Uint8List.fromList(
        List.generate(len, (_) => rng.nextInt(256)),
      );
      final sealed = tx.seal(plain);
      expect(sealed.length, len + 1 + SealedStream.tagSize);
      final bad = Uint8List.fromList(sealed)
        ..[1 + rng.nextInt(sealed.length - 1)] ^= 1 << rng.nextInt(8);
      expect(rx.open(bad), isNull);
      tx.advance();
      expect(rx.open(sealed), plain);
      expect(rx.open(sealed), isNull, reason: 'ripetizione');
    }
    expect(rx.open(Uint8List(5)), isNull);
  });

  test('velocita', () {
    final s = SealedStream(X25519.newPrivateKey());
    final frame = Uint8List(100000);
    for (var i = 0; i < 40; i++) {
      s.seal(frame);
    }
    final sw = Stopwatch()..start();
    for (var i = 0; i < 200; i++) {
      s.seal(frame);
    }
    final mbs = 20e6 / sw.elapsedMicroseconds;
    final sw2 = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      X25519.publicKey(X25519.newPrivateKey());
    }
    // ignore: avoid_print
    print(
      'sigillo ${mbs.toStringAsFixed(0)} MB/s, '
      'X25519 ${(sw2.elapsedMicroseconds / 20000).toStringAsFixed(2)} ms',
    );
    expect(mbs, greaterThan(5));
  });
}

// Vettori calcolati con OpenSSL (tramite Node), indipendenti da questo codice.
const aeadKey =
    '5e002465e8a3699102c8e23dd74f28d32494b7f998b21c63a8b29556f3ef6720';
const hkdfVector =
    '4ff573120afe2014bf7c0a79dc8d9abcf3c21068d08eea1b47b333ae9c8c2fb5609901b4a973cabc26e9';
const aeadVectors = [
  (
    0,
    '',
    'b897e6526a047bc5447d5d6d5f0c3635',
  ),
  (
    0,
    '51',
    'da9bdb2cef0a92052c2a73573c78272447',
  ),
  (
    1,
    '1a552ef33da4cc364bd11c1168ac7e76',
    'dddc11f03cea250e7f0b6d9f3b5b4112c8e94fe5384016d8a85d18b6e5c1a7a3',
  ),
  (
    2,
    'cf1f2588623983cca797dcefbd2b992d559c47ff44561c7fb493c6a87f42a4',
    '596f9996fbb2066570564aa4adaef3eab28e4cb64fdddc66a69290c85bcb8b4ad34abbf91f96800183d92b554b7d7b',
  ),
  (
    3,
    '3fa3c993d2a5ae88cc9fea54277e7259e1b6f44a6d0d814b75af4453f6b10e45ead4f31945bc0b2d9de8eb81c580d0ce14266c6e79a3c9d30fde817574693847',
    '8e3bc9e7da81dfabf52566b00dcf326b567901341fe64c163ab15ea2b8cd4b2542f6c66dd411306a3bbfcaab8f897dd0e3a75ed0bef28d31a46231dc11771fd636562c968134a20ad5e8ca03c3a3a91d',
  ),
  (
    5,
    'bc1f3aec18714f0dfa39bfff7ba158be3f1dab918d24eb18b48c37e7e374607dc87ed0aca0fa3e51386e88f15457291e481034e39a0f4588e171522aeef85b7ee9',
    '9bea8a54311342913edf99c84d24075d51a65875508f518bf978ad69f07bb9217007bf6a9069f2fbd4ddd1af3eea75cc54d44ac1e15e67aede476a0bec34d3e5519373104d87e2ee07358436821e379018',
  ),
  (
    7,
    'dba4da73e5d9a9d723b77e11276322be42ebe4241c2aa5da7bd2073af11e8aa722acc1207d2d89440fea98ff1fc9e9a4b86869b557f9041426ac3bd7d51a7cdcdf9d9b31e77f6a4cb284ac5e067524720291c288d612db95054c98a1926fae76b3f2d45c2933a639db514676ed1df4a533f1bcba036336ed76850d6ab8363833eaa8',
    'c9052633d9d83875b76cdc286c03a7383967a1ca63a5f9cdf98fa76d1b23763f360085489a520cc5be3b3d7a35905c64c08c7c192baa83723348a609f2bfe2ef024da44d05c1678c47cb33945a6122894c2b7382d5b747984c114c600c3083224dae8a309b44f5f990728c71ad856b91e7a578cf57c3bc47b3d1ebf6cd80c14c12287f2de9a45e897aafb663e8eb96ab76b2',
  ),
  (
    300,
    'ae7a70ec4b72c370b32928eb256f54e630116186c8963967a84b9acf6e12c3ba26d4dcc2cefc3cc1d4692ebeff5b97cd740a3c2a3cbdd1fd2fb630734c4342589fb6d35d0c9cc29d315807afb40c3bf84bb488ca5d326fcf2024bf8063e6b459bab7f32b77d19f6f92b28694d8bbdb39122eddc94271137dccda87f2d9784eadc5f8c369affffd7e26ecf462fa4aca5c4f1787524b3e8b9fada5c33f2126f58408ee37b11a3ed3144986c55d59d87030c505515ba24b2d63dd14bfd1cfc51f597e9b172ecf3e16a3',
    '47a5ff73d5443cc57cc143c5ccdf8f741f75b6149121f9716e3744889ee0ef517205dffde427a1d21933fc1cb6cecf442ef4275d95324e2b256d0db5c161b5b582275d98ae91ced27c89c5aff96055c4ac55d822a57dd8be73eb29c074519f525596b04673788f3a197ec843538d1a8538cb527c34631b94a1df4a0a3ca6c2cde332f4817fde5133095f85ce162a40bea8f87cc39ed3354d484cb6f98e0a068bdac34ebf48a9ee57f08430b8b82996d9ced18c195e43dc16a14b9d63e719b4395968753d7fb686e9bb4f756f96d0fbd60b16d0cddf2f7012',
  ),
];
