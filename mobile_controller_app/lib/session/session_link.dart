import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Hmac, sha256;

import '../network/kcp_transport.dart';
import 'crypto_box.dart';

/// Tipi di messaggio aggiunti al protocollo RV v2. Un'app che non li conosce
/// li ignora, quindi le versioni vecchie continuano a funzionare.
class LinkMsg {
  static const int hello = 0x26;
  static const int sealed = 0x27;
  static const int json = 0x28;
  static const int fileChunk = 0x29;
  static const int tunnelData = 0x2A;
}

enum LinkState {
  /// L'altro dispositivo non ha ancora risposto.
  waiting,

  /// L'altro dispositivo ha una versione senza cifratura.
  legacy,

  /// Canale cifrato da un capo all'altro.
  secure,
}

/// Collegamento cifrato sopra il trasporto esistente.
///
/// Il controller manda la sua chiave insieme ai primi messaggi e l'host
/// risponde con la propria prima di mandare il video: nessun giro di rete in
/// più. Le chiavi valgono per una sola sessione. Se è impostata una password
/// entra nel calcolo: chi sta in mezzo (compreso il server) senza conoscerla
/// non ottiene le stesse chiavi e la sessione non si apre.
///
/// Oltre al canale principale (video, input) c'è un canale "di sottofondo" con
/// la propria coda, per i file: un pacchetto perso lì non ferma il video.
class SessionLink {
  SessionLink({
    required this.isHost,
    required this.convId,
    required this.sessionId,
    required String password,
    required this.sendMain,
    required this.sendDatagram,
    required this.onSecure,
    required this.onError,
    this.onJson,
    this.onBulk,
  }) : _passwordKey = password.isEmpty
           ? null
           : Uint8List.fromList(
               Hmac(
                 sha256,
                 utf8.encode(password),
               ).convert(utf8.encode('infinityremote-e2e-v1')).bytes,
             );

  static const int version = 1;

  /// Byte aggiunti a ogni messaggio cifrato.
  static const int overhead = 1 + SealedStream.tagSize;
  static const int _flagPassword = 1;
  static const int _helloSize = 3 + 32 + 16;

  final bool isHost;
  final int convId;
  final int sessionId;
  final Uint8List? _passwordKey;

  /// Invio sul canale principale, vero se accettato dalla coda.
  final bool Function(Uint8List message) sendMain;

  /// Invio di un datagramma del canale di sottofondo.
  final void Function(Uint8List datagram) sendDatagram;
  final void Function() onSecure;
  final void Function(String reason) onError;
  void Function(Map<String, dynamic> message)? onJson;
  void Function(Uint8List message)? onBulk;

  LinkState _state = LinkState.waiting;
  LinkState get state => _state;
  bool get secure => _state == LinkState.secure;

  /// Vero se la password ha confermato che nessuno sta in mezzo.
  bool get verified => _verified;
  bool _verified = false;

  /// Codice uguale sui due schermi se nessuno sta in mezzo.
  String safetyCode = '';

  final Uint8List _private = X25519.newPrivateKey();
  late final Uint8List _public = X25519.publicKey(_private);
  late final Uint8List _nonce = Uint8List.sublistView(
    X25519.newPrivateKey(),
    0,
    16,
  );
  SealedStream? _tx, _rx, _bulkTx, _bulkRx;
  bool _peerSealed = false;
  bool _failed = false;
  bool _disposed = false;

  /// Il controller si presenta appena il canale è aperto.
  void start() {
    if (!isHost) sendMain(_hello());
  }

  Uint8List _hello() {
    final out = Uint8List(_helloSize);
    out[0] = LinkMsg.hello;
    out[1] = version;
    out[2] = _passwordKey == null ? 0 : _flagPassword;
    out.setRange(3, 35, _public);
    out.setRange(35, 51, _nonce);
    return out;
  }

  /// Sigilla un messaggio per il canale principale. Va confermato con
  /// [sealedSent] solo quando la coda lo ha accettato.
  Uint8List seal(Uint8List message) {
    final out = _tx!.seal(message);
    out[0] = LinkMsg.sealed;
    return out;
  }

  void sealedSent() => _tx!.advance();

  bool _send(Uint8List message) {
    if (!secure) return false;
    if (!sendMain(seal(message))) return false;
    sealedSent();
    return true;
  }

  /// Messaggio di servizio sul canale principale (chat, comandi).
  bool sendJson(Map<String, dynamic> message) => _send(encodeJson(message));

  static Uint8List encodeJson(Map<String, dynamic> message) {
    final body = utf8.encode(jsonEncode(message));
    return Uint8List(body.length + 1)
      ..[0] = LinkMsg.json
      ..setRange(1, body.length + 1, body);
  }

  static Map<String, dynamic>? decodeJson(Uint8List message) {
    try {
      final value = jsonDecode(
        utf8.decode(Uint8List.sublistView(message, 1), allowMalformed: true),
      );
      return value is Map<String, dynamic> ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Filtra un messaggio arrivato dal canale principale. Restituisce quello da
  /// elaborare, null se era un messaggio del collegamento o va scartato.
  Uint8List? open(Uint8List message) {
    if (message.isEmpty || _failed || _disposed) return null;
    switch (message[0]) {
      case LinkMsg.hello:
        _onHello(message);
        return null;
      case LinkMsg.sealed:
        final rx = _rx;
        if (rx == null) return null;
        final plain = rx.open(message);
        if (plain == null) {
          _fail('messaggio non autentico');
          return null;
        }
        _peerSealed = true;
        if (plain.isEmpty) return null;
        if (plain[0] == LinkMsg.json) {
          final value = decodeJson(plain);
          if (value != null) onJson?.call(value);
          return null;
        }
        return plain;
      default:
        // Dopo il primo messaggio cifrato quelli in chiaro non sono suoi. Il
        // controller manda in chiaro solo le richieste iniziali (codec, banda)
        // partite insieme alla sua chiave; mouse e tastiera mai.
        if (_peerSealed || (!isHost && secure)) return null;
        if (secure && message[0] != 0x22 && message[0] != 0x24) return null;
        if (message[0] == LinkMsg.json) return null;
        // Il video arriva sempre dopo la risposta: se manca, l'altro
        // dispositivo ha una versione senza cifratura.
        if (!isHost && _state == LinkState.waiting && message[0] == 0x20) {
          _state = LinkState.legacy;
        }
        return message;
    }
  }

  void _fail(String reason) {
    if (_failed) return;
    _failed = true;
    onError(reason);
  }

  void _onHello(Uint8List message) {
    if (_state == LinkState.secure || message.length < _helloSize) return;
    if (message[1] < 1) return;
    final peerPublic = Uint8List.sublistView(message, 3, 35);
    final peerNonce = Uint8List.sublistView(message, 35, 51);
    final secret = X25519.shared(_private, peerPublic);
    if (secret == null) {
      _fail('chiave non valida');
      return;
    }
    // Decide l'host: se non ha una password quella scritta dal controller non
    // conta (il server lo ha già fatto entrare), ma nessuno è verificato.
    final hostHasPassword = isHost
        ? _passwordKey != null
        : message[2] & _flagPassword != 0;
    final passwordKey = _passwordKey;
    if (hostHasPassword && !isHost && passwordKey == null) {
      _fail('password mancante');
      return;
    }
    final mixed = hostHasPassword && passwordKey != null;

    final transcript = BytesBuilder();
    final ids = ByteData(9)
      ..setUint32(0, convId & 0xFFFFFFFF)
      ..setUint32(4, sessionId & 0xFFFFFFFF)
      ..setUint8(8, hostHasPassword ? 1 : 0);
    transcript.add(utf8.encode('infinityremote-link-1'));
    transcript.add(ids.buffer.asUint8List());
    transcript.add(isHost ? peerPublic : _public);
    transcript.add(isHost ? peerNonce : _nonce);
    transcript.add(isHost ? _public : peerPublic);
    transcript.add(isHost ? _nonce : peerNonce);
    final salt = sha256.convert(transcript.takeBytes()).bytes;
    final keys = Hkdf.derive(
      secret: [...secret, if (mixed) ...passwordKey],
      salt: salt,
      info: 'keys',
      length: 128 + 4,
    );
    SealedStream stream(int i) =>
        SealedStream(Uint8List.sublistView(keys, i * 32, i * 32 + 32));
    _tx = stream(isHost ? 1 : 0);
    _rx = stream(isHost ? 0 : 1);
    _bulkTx = stream(isHost ? 3 : 2);
    _bulkRx = stream(isHost ? 2 : 3);
    final code = ByteData.sublistView(keys, 128).getUint32(0) % 1000000;
    final digits = code.toString().padLeft(6, '0');
    safetyCode = '${digits.substring(0, 3)} ${digits.substring(3)}';
    _verified = mixed;
    // La risposta parte in chiaro (contiene solo la chiave pubblica), tutto
    // quello che segue è cifrato.
    if (isHost) sendMain(_hello());
    _state = LinkState.secure;
    onSecure();
  }

  // --- Canale di sottofondo -------------------------------------------------

  KcpSession? _bulk;
  final BulkPace _pace = BulkPace();

  /// Ritardo del canale principale: il canale di sottofondo rallenta quando
  /// cresce, perché vuol dire che sta riempiendo la rete.
  int Function()? mainQueueDelayMs;
  int _lastPaceMs = 0;

  static int bulkConv(int convId) => (convId ^ 0x80000000) & 0xFFFFFFFF;

  KcpSession _ensureBulk() {
    final existing = _bulk;
    if (existing != null) return existing;
    final session = KcpSession(
      convId: bulkConv(convId),
      outputCallback: (datagram) {
        if (!_disposed) sendDatagram(datagram);
      },
      onMessageReceived: (message) {
        if (_disposed || _failed) return;
        final plain = _bulkRx?.open(message);
        if (plain == null) {
          _fail('file: messaggio non autentico');
          return;
        }
        onBulk?.call(plain);
      },
      mtu: 1200,
      intervalMs: 5,
      fastResend: 2,
    );
    session.steadyPace = true;
    session.setSendBudget(_pace.bitsPerSecond);
    return _bulk = session;
  }

  /// Vero se il datagramma era del canale di sottofondo.
  bool handleDatagram(Uint8List data) {
    if (_disposed || data.length < KcpSession.headerSize) return false;
    final conv = ByteData.sublistView(data).getUint32(0, Endian.little);
    if (conv != bulkConv(convId)) return false;
    if (secure) _ensureBulk().input(data);
    return true;
  }

  /// Byte ancora da consegnare: chi manda un file si regola su questo.
  int get bulkPending => _bulk?.pendingSendBytes ?? 0;
  int get bulkBitsPerSecond => _pace.bitsPerSecond;

  /// Quanto conviene tenere in coda: 150 ms al ritmo attuale.
  int get bulkWindowBytes =>
      (_pace.bitsPerSecond ~/ 8 * 150 ~/ 1000).clamp(64 * 1024, 4 << 20);

  bool sendBulk(Uint8List message) {
    final tx = _bulkTx;
    if (_disposed || !secure || tx == null) return false;
    final bulk = _ensureBulk();
    bulk.send(tx.seal(message));
    tx.advance();
    _updatePace(bulk);
    return true;
  }

  bool sendBulkJson(Map<String, dynamic> message) =>
      sendBulk(encodeJson(message));

  void _updatePace(KcpSession bulk) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPaceMs < 100) return;
    _lastPaceMs = now;
    final mainDelay = mainQueueDelayMs?.call() ?? 0;
    final changed = _pace.update(
      delayMs: max(bulk.standingDelayMs, mainDelay),
      noiseMs: bulk.delayNoiseMs,
      lossResends: bulk.lossResends,
      packetsSent: bulk.packetsSent,
      busy: bulk.pendingSendBytes > 32 * 1024,
    );
    if (changed) bulk.setSendBudget(_pace.bitsPerSecond);
  }

  void dispose() {
    _disposed = true;
    _bulk?.dispose();
    _bulk = null;
  }
}

/// Velocità del canale dei file: sale finché la rete resta vuota, scende
/// appena i pacchetti cominciano a fare coda. Il video ha sempre la precedenza.
class BulkPace {
  static const int minBits = 400 * 1000;
  static const int maxBits = 160 * 1000 * 1000;

  int bitsPerSecond = 16 * 1000 * 1000;
  int _lastLoss = 0;
  int _lastSent = 0;

  /// Velocità a cui la rete ha cominciato a riempirsi: vicino a quel punto si
  /// sale piano, così il video non sente gli scossoni.
  int _ceiling = maxBits;

  /// Dopo un rallentamento si aspetta che la coda si svuoti.
  int _rest = 0;

  /// Ritardo che resta anche quando non acceleriamo: non è una coda fatta da
  /// noi (Wi-Fi ballerino, altri programmi) e rallentare ancora non serve. Il
  /// limite protegge il video.
  double _foreign = 0;
  static const double _maxForeign = 12;

  /// Quanto spesso, da 0 a 1, il ritardo supera la coda tollerata: la nostra
  /// si svuota dopo ogni rallentamento, quella degli altri no.
  double _held = 0;

  /// Velocità media recente.
  late double _usual = bitsPerSecond.toDouble();

  /// Vero se la velocità è cambiata.
  bool update({
    required int delayMs,
    int noiseMs = 0,
    required int lossResends,
    required int packetsSent,
    required bool busy,
  }) {
    // Qualche pacchetto perso è normale sul Wi-Fi e non vuol dire che la rete
    // sia piena: si giudica su almeno 100 pacchetti e solo oltre il 10%.
    var lossy = false;
    final sent = packetsSent - _lastSent;
    if (sent >= 100) {
      lossy = (lossResends - _lastLoss) * 100 > sent * 10;
      _lastLoss = lossResends;
      _lastSent = packetsSent;
    }
    final before = bitsPerSecond;
    // Coda tollerata: 10 ms, qualcosa di più se la rete oscilla da sola.
    final plain = 10 + min(noiseMs, 20);
    _held += ((delayMs > 10 ? 1 : 0) - _held) * 0.12;
    if (_held > 0.75 && bitsPerSecond <= _usual * 1.05) {
      _foreign += (_maxForeign - _foreign) * 0.2;
    } else {
      _foreign *= 0.97;
    }
    final target = plain + _foreign;
    if (_rest > 0) _rest--;
    if (delayMs > target || lossy) {
      final cut = lossy
          ? 0.3
          : ((delayMs - target) / 50 + 0.08).clamp(0.0, 0.3);
      if (_rest == 0) _ceiling = bitsPerSecond;
      _rest = 3;
      bitsPerSecond = (bitsPerSecond * (1 - cut)).round();
    } else if (busy && _rest == 0) {
      final near = bitsPerSecond > _ceiling * 0.8 && bitsPerSecond < _ceiling;
      final room = (target - delayMs) / target;
      bitsPerSecond = (bitsPerSecond * (1 + (near ? 0.03 : 0.12) * room))
          .round();
    }
    bitsPerSecond = bitsPerSecond.clamp(minBits, maxBits);
    _usual += (bitsPerSecond - _usual) * 0.08;
    return bitsPerSecond != before;
  }
}
