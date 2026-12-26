import 'dart:convert';
import 'dart:typed_data';

import '../l10n/l10n.dart';

/// Protocollo binario RV v2 (Big-Endian) conforme al 100% a:
/// - `rendezvous_server/src/protocol.rs`
/// - `pc_host_app/lib/protocol/rv_protocol.dart`
/// v0x02 aggiunge session_id a PunchInit, RelayOpenReq, RelayOpenAck,
/// RelayKcpData e DisconnectNotify. Accetta in lettura anche v0x01.
class RvProtocol {
  static const int magic0 = 0x52; // 'R'
  static const int magic1 = 0x56; // 'V'
  static const int version = 0x02;
  static const int legacyVersion = 0x01;
  static const int headerSize = 4;

  // Opcode Rendez-Vous & P2P
  static const int opRegisterReq = 0x01;
  static const int opRegisterAck = 0x02;
  static const int opHeartbeatPing = 0x03;
  static const int opHeartbeatPong = 0x04;
  static const int opConnectReq = 0x05;
  static const int opPunchInit = 0x06;
  static const int opConnectErr = 0x07;
  static const int opRelayOpenReq = 0x08;
  static const int opRelayOpenAck = 0x09;
  static const int opRelayKcpData = 0x10;
  static const int opDisconnectNotify = 0x11;
  static const int opDiscoverReq = 0x12;
  static const int opDiscoverAck = 0x13;

  // Facoltativi: un server vecchio non li conosce e non risponde.
  static const int opPresenceReq = 0x14;
  static const int opPresenceAck = 0x15;
  static const int maxPresenceIds = 64;

  // Tipi dispositivo
  static const int devicePcHost = 0x01;
  static const int deviceMobileController = 0x02;
  static const int devicePcController = 0x03;
  static const int deviceHybridDesktop = 0x04;
  static const int devicePhoneHost = 0x05;

  // Ruoli PunchInit
  static const int roleHost = 0x01;
  static const int roleClient = 0x02;

  // Codici errore ConnectErr
  static const int errPeerOffline = 1;
  static const int errWrongPassword = 2;
  static const int errUnauthorized = 3;
  static const int errSelfConnect = 4;
  static const int errUpdateRequired = 5;
  static const int errBusy = 6;

  // Messaggi applicativi dentro KCP
  static const int msgVideoFrame = 0x20;
  static const int msgInputEvent = 0x21;
  static const int msgStreamControl = 0x22;
  static const int msgClipboardSync = 0x23;
  static const int msgClockSync = 0x24;
  static const int msgAudioFrame = 0x25;

  // Codec audio
  static const int audioCodecAacAdts = 0x01;

  // Codec video
  // 0 = automatico: si sceglie il codec più affidabile supportato.
  static const int codecAuto = 0x00;
  static const int codecVp9 = 0x01;
  static const int codecAv1 = 0x02;
  static const int codecH264 = 0x03;
  static const int codecH265 = 0x04;

  // Azioni StreamControl
  static const int ctrlRequestKeyframePli = 0x01;
  static const int ctrlSetCodecVp9 = 0x02;
  static const int ctrlSetCodecAv1 = 0x03;
  static const int ctrlSetCodecH264 = 0x06;

  /// Valore di [ctrlSetCodecH264] quando il codec è "Auto" e il controller sa
  /// decodificare bene anche H.265: l'host usa H.265 se ha l'encoder hardware
  /// (stessa qualità con circa un terzo di banda in meno). Gli host vecchi
  /// ignorano il valore e restano su H.264.
  static const int codecHintHevcOk = 1;
  static const int ctrlSetCodecH265 = 0x07;
  static const int ctrlSetTargetBitrateKbps = 0x04;
  static const int ctrlSetTargetFps = 0x05;
  /// Il controller dichiara di saper ricostruire i segmenti persi con la
  /// parità FEC. `value` = dimensione massima del gruppo (0 = non supportato).
  static const int ctrlSetFecGroup = 0x08;
  /// Il decoder del telefono non tiene il passo: `value` = FPS suggeriti.
  static const int ctrlDecoderBusy = 0x09;
  /// Risoluzione massima richiesta dal controller: `value` = altezza
  /// (1080, 720, 480 o 360). Il PC riavvia la pipeline a quella dimensione.
  static const int ctrlSetMaxResolution = 0x0A;
  static const int ctrlSetAudioEnabled = 0x0B; // 0 = spento, 1 = acceso.

  // Tipi InputEvent
  static const int inputMouseMoveNorm = 1;
  static const int inputMouseDown = 2;
  static const int inputMouseUp = 3;
  static const int inputMouseWheel = 4;
  static const int inputKeyDown = 5;
  static const int inputKeyUp = 6;
  static const int inputTextUtf8 = 7;

  // Bottoni mouse
  static const int mouseLeft = 1;
  static const int mouseRight = 2;
  static const int mouseMiddle = 3;

  // Virtual Key Codes Windows comuni
  static const int vkBack = 0x08;
  static const int vkTab = 0x09;
  static const int vkReturn = 0x0D;
  static const int vkShift = 0x10;
  static const int vkControl = 0x11;
  static const int vkMenu = 0x12; // Alt
  static const int vkEscape = 0x1B;
  static const int vkSpace = 0x20;
  static const int vkLeft = 0x25;
  static const int vkUp = 0x26;
  static const int vkRight = 0x27;
  static const int vkDown = 0x28;
  static const int vkDelete = 0x2E;
  static const int vkLwin = 0x5B;
  static const int vkF1 = 0x70;
  static const int vkF4 = 0x73;
  static const int vkF5 = 0x74;
  static const int vkF11 = 0x7A;

  static bool isRvPacket(Uint8List data) {
    return data.length >= headerSize &&
        data[0] == magic0 &&
        data[1] == magic1 &&
        (data[2] == version || data[2] == legacyVersion);
  }

  static String formatDeviceId(int id) {
    final s = id.toString().padLeft(9, '0');
    if (s.length == 9) {
      return '${s.substring(0, 3)} ${s.substring(3, 6)} ${s.substring(6, 9)}';
    }
    return s;
  }

  static int? parseDeviceId(String input) {
    final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;
    final val = int.tryParse(digits);
    if (val == null || val <= 0 || val > 999999999) return null;
    return val;
  }

  static String describeConnectError(int code) {
    switch (code) {
      case errPeerOffline:
        return tr('Il dispositivo remoto risulta offline o non registrato.');
      case errWrongPassword:
        return tr('Password errata per questo dispositivo.');
      case errUnauthorized:
        return tr('Sessione non autorizzata: ripeti la registrazione.');
      case errSelfConnect:
        return tr('Non puoi connetterti al tuo stesso ID.');
      case errUpdateRequired:
        return tr(
          'App non aggiornata: installa l\'ultima versione su entrambi i dispositivi.',
        );
      case errBusy:
        return tr(
          'Dispositivo occupato: una sessione è già attiva. Riprova quando sarà libero.',
        );
      default:
        return tr('Errore di connessione (codice {code}).', {'code': code});
    }
  }

  static Uint8List _buildHeader(int opcode, int payloadLen) {
    final out = Uint8List(headerSize + payloadLen);
    out[0] = magic0;
    out[1] = magic1;
    out[2] = version;
    out[3] = opcode;
    return out;
  }

  static void _writeIpv4(ByteData bd, int offset, String ip) {
    final parts = ip.split('.');
    if (parts.length == 4) {
      for (int i = 0; i < 4; i++) {
        bd.setUint8(offset + i, (int.tryParse(parts[i]) ?? 0) & 0xFF);
      }
    }
  }

  static String _readIpv4(ByteData bd, int offset) {
    return '${bd.getUint8(offset)}.${bd.getUint8(offset + 1)}.${bd.getUint8(offset + 2)}.${bd.getUint8(offset + 3)}';
  }

  /// 0x01 RegisterReq: [token:16][device_type:1][lan_ip:4][lan_port:2][pass_hash:32] (55B payload -> 59B tot)
  static Uint8List encodeRegisterReq({
    required Uint8List token16,
    required int deviceType,
    required String lanIp,
    required int lanPort,
    required Uint8List passHash32,
  }) {
    assert(token16.length == 16);
    assert(passHash32.length == 32);
    final pkt = _buildHeader(opRegisterReq, 55);
    final bd = ByteData.sublistView(pkt);
    pkt.setRange(4, 20, token16);
    bd.setUint8(20, deviceType);
    _writeIpv4(bd, 21, lanIp);
    bd.setUint16(25, lanPort, Endian.big);
    pkt.setRange(27, 59, passHash32);
    return pkt;
  }

  /// 0x03 HeartbeatPing: [device_id:4][timestamp_ms:8] (12B payload -> 16B tot)
  static Uint8List encodeHeartbeatPing({
    required int deviceId,
    required int timestampMs,
  }) {
    final pkt = _buildHeader(opHeartbeatPing, 12);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, deviceId, Endian.big);
    bd.setUint64(8, timestampMs, Endian.big);
    return pkt;
  }

  /// 0x05 ConnectReq v2: [source_id:4][target_id:4][token:16][pass_hash:32]
  /// [attempt_id:4] (60B payload -> 64B tot)
  static Uint8List encodeConnectReq({
    required int sourceId,
    required int targetId,
    required Uint8List token16,
    required Uint8List passHash32,
    required int attemptId,
  }) {
    assert(token16.length == 16);
    assert(passHash32.length == 32);
    final pkt = _buildHeader(opConnectReq, 60);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    pkt.setRange(12, 28, token16);
    pkt.setRange(28, 60, passHash32);
    bd.setUint32(60, attemptId, Endian.big);
    return pkt;
  }

  /// 0x14 PresenceReq: [source_id:4][token:16][n:1][device_id:4]*n
  static Uint8List encodePresenceReq({
    required int sourceId,
    required Uint8List token16,
    required List<int> ids,
  }) {
    assert(ids.isNotEmpty && ids.length <= maxPresenceIds);
    final pkt = _buildHeader(opPresenceReq, 21 + ids.length * 4);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, sourceId, Endian.big);
    pkt.setRange(8, 24, token16);
    bd.setUint8(24, ids.length);
    for (final (i, id) in ids.indexed) {
      bd.setUint32(25 + i * 4, id, Endian.big);
    }
    return pkt;
  }

  /// 0x08 RelayOpenReq v2: [source_id:4][target_id:4][conv_id:4][session_id:4] (16B payload -> 20B tot)
  static Uint8List encodeRelayOpenReq({
    required int sourceId,
    required int targetId,
    required int convId,
    required int sessionId,
  }) {
    final pkt = _buildHeader(opRelayOpenReq, 16);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, convId, Endian.big);
    bd.setUint32(16, sessionId, Endian.big);
    return pkt;
  }

  /// 0x10 RelayKcpData v2: [source_id:4][target_id:4][session_id:4][kcp_frame...] (12+B payload)
  static Uint8List encodeRelayKcpData({
    required int sourceId,
    required int targetId,
    required int sessionId,
    required Uint8List kcpFrame,
  }) {
    final pkt = _buildHeader(opRelayKcpData, 12 + kcpFrame.length);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, sessionId, Endian.big);
    pkt.setRange(16, 16 + kcpFrame.length, kcpFrame);
    return pkt;
  }

  /// 0x11 DisconnectNotify v2: [source_id:4][target_id:4][session_id:4] (12B payload -> 16B tot)
  static Uint8List encodeDisconnectNotify({
    required int sourceId,
    required int targetId,
    required int sessionId,
  }) {
    final pkt = _buildHeader(opDisconnectNotify, 12);
    final bd = ByteData.sublistView(pkt);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, sessionId, Endian.big);
    return pkt;
  }

  /// 0x12 DiscoverReq: payload vuoto, inviato in broadcast per trovare il server.
  static Uint8List encodeDiscoverReq() => _buildHeader(opDiscoverReq, 0);

  /// 0x20 VideoFrame (utile anche per test e loopback)
  static Uint8List encodeVideoFrame({
    required int codec,
    required bool isKeyframe,
    required int width,
    required int height,
    required int frameSeq,
    required int ptsUs,
    required Uint8List payload,
  }) {
    final out = Uint8List(19 + payload.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgVideoFrame);
    bd.setUint8(1, codec);
    bd.setUint8(2, isKeyframe ? 1 : 0);
    bd.setUint16(3, width, Endian.big);
    bd.setUint16(5, height, Endian.big);
    bd.setUint32(7, frameSeq, Endian.big);
    bd.setUint64(11, ptsUs, Endian.big);
    out.setRange(19, 19 + payload.length, payload);
    return out;
  }

  /// 0x21 InputEvent:
  /// - kind 1..6: [0]=0x21, [1]=kind, [2..4]=x_norm(u16 BE), [4..6]=y_norm(u16 BE), [6..10]=code(i32 BE), [10]=modifiers
  /// - kind 7 (TextUtf8): header 11B + [11..13]=utf8_len(u16 BE) + utf8 bytes
  static Uint8List encodeInputEvent({
    required int kind,
    int xNorm = 0,
    int yNorm = 0,
    int code = 0,
    int modifiers = 0,
    String? textUtf8,
  }) {
    final clampedX = xNorm.clamp(0, 65535);
    final clampedY = yNorm.clamp(0, 65535);
    if (kind == inputTextUtf8) {
      final encoded = utf8.encode(textUtf8 ?? '');
      final maxLen = encoded.length > 60000 ? 60000 : encoded.length;
      final out = Uint8List(13 + maxLen);
      final bd = ByteData.sublistView(out);
      bd.setUint8(0, msgInputEvent);
      bd.setUint8(1, inputTextUtf8);
      bd.setUint16(2, clampedX, Endian.big);
      bd.setUint16(4, clampedY, Endian.big);
      bd.setInt32(6, code, Endian.big);
      bd.setUint8(10, modifiers);
      bd.setUint16(11, maxLen, Endian.big);
      out.setRange(13, 13 + maxLen, encoded.sublist(0, maxLen));
      return out;
    }

    final out = Uint8List(11);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgInputEvent);
    bd.setUint8(1, kind);
    bd.setUint16(2, clampedX, Endian.big);
    bd.setUint16(4, clampedY, Endian.big);
    bd.setInt32(6, code, Endian.big);
    bd.setUint8(10, modifiers);
    return out;
  }

  /// 0x22 StreamControl: [0]=0x22, [1]=action, [2..6]=value (i32 BE)
  static Uint8List encodeStreamControl({required int action, int value = 0}) {
    final out = Uint8List(6);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgStreamControl);
    bd.setUint8(1, action);
    bd.setInt32(2, value, Endian.big);
    return out;
  }

  /// 0x23 ClipboardSync: [0]=0x23, [1..3]=utf8_len(u16 BE), [3..]=utf8
  static Uint8List encodeClipboardSync(String text) {
    final encoded = utf8.encode(text);
    final maxLen = encoded.length > 60000 ? 60000 : encoded.length;
    final out = Uint8List(3 + maxLen);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgClipboardSync);
    bd.setUint16(1, maxLen, Endian.big);
    out.setRange(3, 3 + maxLen, encoded.sublist(0, maxLen));
    return out;
  }

  /// 0x24 ClockSync: [0]=0x24, [1..9]=epoch_ms host (u64 BE).
  /// Serve al telefono per correggere la differenza di orologio e mostrare una
  /// latenza reale invece di un valore negativo o gonfiato.
  static Uint8List encodeClockSync(int epochMs) {
    final out = Uint8List(9);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgClockSync);
    bd.setUint64(1, epochMs, Endian.big);
    return out;
  }

  static int? parseClockSync(Uint8List data) {
    if (data.length < 9 || data[0] != msgClockSync) return null;
    return ByteData.sublistView(data).getUint64(1, Endian.big);
  }

  /// Parsing pacchetti RV v2 (accetta anche v1) ricevuti dal server Rendez-Vous
  static RvPacket? parse(Uint8List data) {
    if (!isRvPacket(data)) return null;
    final legacy = data[2] == legacyVersion;
    final opcode = data[3];
    final bd = ByteData.sublistView(data);

    switch (opcode) {
      case opRegisterAck:
        if (data.length < 15) return null;
        return RegisterAckPacket(
          assignedId: bd.getUint32(4, Endian.big),
          publicIp: _readIpv4(bd, 8),
          publicPort: bd.getUint16(12, Endian.big),
          status: bd.getUint8(14),
          instanceId: data.length >= 23 ? bd.getUint64(15, Endian.big) : 0,
        );

      case opHeartbeatPong:
        if (data.length < 16) return null;
        return HeartbeatPongPacket(
          echoTimestampMs: bd.getUint64(4, Endian.big),
          onlinePeersCount: bd.getUint32(12, Endian.big),
        );

      case opPunchInit:
        // v1: [peer_id:4][peer_pub:6][peer_lan:6][conv_id:4][role:1]
        // v2: come v1 + [session_id:4] prima di role (25B payload, 29B tot)
        // v2 con attempt_id: + [attempt_id:4] in coda (29B payload, 33B tot)
        if (data.length < (legacy ? 25 : 29)) return null;
        return PunchInitPacket(
          peerId: bd.getUint32(4, Endian.big),
          peerPublicIp: _readIpv4(bd, 8),
          peerPublicPort: bd.getUint16(12, Endian.big),
          peerLanIp: _readIpv4(bd, 14),
          peerLanPort: bd.getUint16(18, Endian.big),
          convId: bd.getUint32(20, Endian.big),
          sessionId: legacy ? 0 : bd.getUint32(24, Endian.big),
          role: bd.getUint8(legacy ? 24 : 28),
          attemptId:
              (!legacy && data.length >= 33)
                  ? bd.getUint32(29, Endian.big)
                  : 0,
        );

      case opConnectErr:
        if (data.length < 9) return null;
        return ConnectErrPacket(
          targetId: bd.getUint32(4, Endian.big),
          errorCode: bd.getUint8(8),
        );

      case opRelayOpenAck:
        // v1: [peer_id:4][conv_id:4][status:1]
        // v2: [peer_id:4][conv_id:4][session_id:4][status:1]
        if (data.length < (legacy ? 13 : 17)) return null;
        return RelayOpenAckPacket(
          peerId: bd.getUint32(4, Endian.big),
          convId: bd.getUint32(8, Endian.big),
          sessionId: legacy ? 0 : bd.getUint32(12, Endian.big),
          status: bd.getUint8(legacy ? 12 : 16),
        );

      case opRelayKcpData:
        // v1: [source_id:4][target_id:4][kcp_frame...]
        // v2: [source_id:4][target_id:4][session_id:4][kcp_frame...]
        if (data.length < (legacy ? 13 : 17)) return null;
        return RelayKcpDataPacket(
          sourceId: bd.getUint32(4, Endian.big),
          targetId: bd.getUint32(8, Endian.big),
          sessionId: legacy ? 0 : bd.getUint32(12, Endian.big),
          kcpFrame: Uint8List.sublistView(data, legacy ? 12 : 16),
        );

      case opDisconnectNotify:
        // v1: [source_id:4][target_id:4]
        // v2: [source_id:4][target_id:4][session_id:4]
        if (data.length < (legacy ? 12 : 16)) return null;
        return DisconnectNotifyPacket(
          sourceId: bd.getUint32(4, Endian.big),
          targetId: bd.getUint32(8, Endian.big),
          sessionId: legacy ? 0 : bd.getUint32(12, Endian.big),
        );

      case opDiscoverAck:
        if (data.length < 6) return null;
        return DiscoverAckPacket(serverPort: bd.getUint16(4, Endian.big));

      case opPresenceAck:
        // [n:1] poi n volte [device_id:4][stato:1]
        if (data.length < 5 || data.length < 5 + data[4] * 5) return null;
        return PresenceAckPacket({
          for (var i = 0; i < data[4]; i++)
            bd.getUint32(5 + i * 5, Endian.big): data[9 + i * 5],
        });

      default:
        return null;
    }
  }

  /// Parsing messaggio applicativo 0x20 VideoFrame dentro KCP
  static VideoFramePacket? parseVideoFrame(Uint8List msg) {
    if (msg.length < 19 || msg[0] != msgVideoFrame) return null;
    final bd = ByteData.sublistView(msg);
    return VideoFramePacket(
      codec: bd.getUint8(1),
      isKeyframe: bd.getUint8(2) == 1,
      width: bd.getUint16(3, Endian.big),
      height: bd.getUint16(5, Endian.big),
      frameSeq: bd.getUint32(7, Endian.big),
      ptsUs: bd.getUint64(11, Endian.big),
      payload: Uint8List.sublistView(msg, 19),
    );
  }

  /// Parsing messaggio applicativo 0x25 AudioFrame dentro KCP.
  /// [0]=0x25, [1]=codec (1=AAC ADTS), [2..10]=pts_us (u64 BE), poi il frame.
  static AudioFramePacket? parseAudioFrame(Uint8List msg) {
    if (msg.length < 11 || msg[0] != msgAudioFrame) return null;
    final bd = ByteData.sublistView(msg);
    return AudioFramePacket(
      codec: bd.getUint8(1),
      ptsUs: bd.getUint64(2, Endian.big),
      payload: Uint8List.sublistView(msg, 10),
    );
  }

  /// Parsing messaggio applicativo 0x23 ClipboardSync dentro KCP
  static String? parseClipboardSync(Uint8List msg) {
    if (msg.length < 3 || msg[0] != msgClipboardSync) return null;
    final bd = ByteData.sublistView(msg);
    final len = bd.getUint16(1, Endian.big);
    if (msg.length < 3 + len) return null;
    return utf8.decode(msg.sublist(3, 3 + len), allowMalformed: true);
  }
}

sealed class RvPacket {}

class RegisterAckPacket extends RvPacket {
  final int assignedId;
  final String publicIp;
  final int publicPort;
  final int status;
  final int instanceId;
  RegisterAckPacket({
    required this.assignedId,
    required this.publicIp,
    required this.publicPort,
    required this.status,
    this.instanceId = 0,
  });
}

class HeartbeatPongPacket extends RvPacket {
  final int echoTimestampMs;
  final int onlinePeersCount;
  HeartbeatPongPacket({
    required this.echoTimestampMs,
    required this.onlinePeersCount,
  });
}

class PunchInitPacket extends RvPacket {
  final int peerId;
  final String peerPublicIp;
  final int peerPublicPort;
  final String peerLanIp;
  final int peerLanPort;
  final int convId;
  final int sessionId;
  final int role;
  final int attemptId;
  PunchInitPacket({
    required this.peerId,
    required this.peerPublicIp,
    required this.peerPublicPort,
    required this.peerLanIp,
    required this.peerLanPort,
    required this.convId,
    required this.sessionId,
    required this.role,
    this.attemptId = 0,
  });
}

class ConnectErrPacket extends RvPacket {
  final int targetId;
  final int errorCode;
  ConnectErrPacket({required this.targetId, required this.errorCode});
}

class RelayOpenAckPacket extends RvPacket {
  final int convId;
  final int sessionId;
  final int status;
  final int peerId;
  RelayOpenAckPacket({
    required this.peerId,
    required this.convId,
    required this.sessionId,
    required this.status,
  });
}

class RelayKcpDataPacket extends RvPacket {
  final int sourceId;
  final int targetId;
  final int sessionId;
  final Uint8List kcpFrame;
  RelayKcpDataPacket({
    required this.sourceId,
    required this.targetId,
    required this.sessionId,
    required this.kcpFrame,
  });
}

class DisconnectNotifyPacket extends RvPacket {
  final int sourceId;
  final int targetId;
  final int sessionId;
  DisconnectNotifyPacket({
    required this.sourceId,
    required this.targetId,
    required this.sessionId,
  });
}

class DiscoverAckPacket extends RvPacket {
  final int serverPort;
  DiscoverAckPacket({required this.serverPort});
}

/// Stato dei dispositivi chiesti: 0 spento, 1 acceso, 2 in una sessione.
class PresenceAckPacket extends RvPacket {
  final Map<int, int> states;

  PresenceAckPacket(this.states);
}

class AudioFramePacket {
  final int codec;
  final int ptsUs;
  final Uint8List payload;
  AudioFramePacket({
    required this.codec,
    required this.ptsUs,
    required this.payload,
  });
}

class VideoFramePacket {
  final int codec;
  final bool isKeyframe;
  final int width;
  final int height;
  final int frameSeq;
  final int ptsUs;
  final Uint8List payload;
  VideoFramePacket({
    required this.codec,
    required this.isKeyframe,
    required this.width,
    required this.height,
    required this.frameSeq,
    required this.ptsUs,
    required this.payload,
  });
}
