import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Costanti Protocollo RV v2 (Rendez-Vous + Trasporto KCP VP9/AV1)
/// v0x02 aggiunge session_id a PunchInit, RelayOpenReq, RelayOpenAck,
/// RelayKcpData e DisconnectNotify. Accetta in lettura anche v0x01.
class RvProtocol {
  static const int magic0 = 0x52; // 'R'
  static const int magic1 = 0x56; // 'V'
  static const int version = 0x02;
  static const int legacyVersion = 0x01;

  // Opcode Rendez-Vous (UDP Signaling & Relay)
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

  // Device Types
  static const int devicePcHost = 0x01;
  static const int deviceMobileController = 0x02;
  static const int devicePcController = 0x03;
  static const int deviceHybridDesktop = 0x04;
  static const int devicePhoneHost = 0x05;

  // Codici errore ConnectErr
  static const int errPeerOffline = 1;
  static const int errWrongPassword = 2;
  static const int errUnauthorized = 3;
  static const int errSelfConnect = 4;
  static const int errUpdateRequired = 5;
  static const int errBusy = 6;

  // Punch Roles
  static const int roleHost = 0x01;
  static const int roleClient = 0x02;

  // Application Messages inside KCP
  static const int msgVideoFrame = 0x20;
  /// Intestazione del messaggio VideoFrame (0x20): tipo, codec, keyframe,
  /// larghezza, altezza, frameSeq e ptsUs.
  static const int videoFrameHeaderSize = 19;
  static const int msgInputEvent = 0x21;
  static const int msgStreamControl = 0x22;
  static const int msgClipboardSync = 0x23;
  static const int msgClockSync = 0x24;
  static const int msgAudioFrame = 0x25;

  // Tipi InputEvent (stessi valori dell'app telefono).
  static const int inputMouseMoveNorm = 1;
  static const int inputMouseDown = 2;
  static const int inputMouseUp = 3;
  static const int inputMouseWheel = 4;
  static const int inputKeyDown = 5;
  static const int inputKeyUp = 6;
  static const int inputTextUtf8 = 7;

  static const int mouseLeft = 1;
  static const int mouseRight = 2;
  static const int mouseMiddle = 3;

  // Codec audio
  static const int audioCodecAacAdts = 0x01;

  // Video Codecs
  // 0 = automatico: il PC usa H.264, il decoder hardware più diffuso.
  static const int codecAuto = 0x00;
  static const int codecVp9 = 0x01;
  static const int codecAv1 = 0x02;
  static const int codecH264 = 0x03;
  static const int codecH265 = 0x04;

  // StreamControl Actions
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

  static bool isRvPacket(Uint8List data) {
    return data.length >= 4 &&
        data[0] == magic0 &&
        data[1] == magic1 &&
        (data[2] == version || data[2] == legacyVersion);
  }

  static String formatDeviceId(int id) {
    final s = id.toString().padLeft(9, '0');
    return '${s.substring(0, 3)} ${s.substring(3, 6)} ${s.substring(6, 9)}';
  }

  /// Accetta "123 456 789", "123456789" e simili; null se non valido.
  static int? parseDeviceId(String input) {
    final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;
    final val = int.tryParse(digits);
    if (val == null || val <= 0 || val > 999999999) return null;
    return val;
  }

  static Uint8List _ipv4ToBytes(InternetAddress addr) {
    final raw = addr.rawAddress;
    if (raw.length == 4) return Uint8List.fromList(raw);
    return Uint8List.fromList([0, 0, 0, 0]);
  }

  static InternetAddress _bytesToIpv4(Uint8List b, int offset) {
    return InternetAddress.fromRawAddress(
      Uint8List.fromList([
        b[offset],
        b[offset + 1],
        b[offset + 2],
        b[offset + 3],
      ]),
    );
  }

  static Uint8List encodeRegisterReq({
    required Uint8List token16,
    required int deviceType,
    required InternetAddress lanIp,
    required int lanPort,
    required Uint8List passHash32,
  }) {
    final bd = ByteData(4 + 16 + 1 + 4 + 2 + 32);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opRegisterReq);

    final out = bd.buffer.asUint8List();
    out.setRange(4, 20, token16);
    bd.setUint8(20, deviceType);
    out.setRange(21, 25, _ipv4ToBytes(lanIp));
    bd.setUint16(25, lanPort, Endian.big);
    out.setRange(27, 59, passHash32);
    return out;
  }

  static Uint8List encodeHeartbeatPing({
    required int deviceId,
    required int timestampMs,
  }) {
    final bd = ByteData(16);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opHeartbeatPing);
    bd.setUint32(4, deviceId, Endian.big);
    bd.setUint64(8, timestampMs, Endian.big);
    return bd.buffer.asUint8List();
  }

  /// 0x08 v2: [source_id:4][target_id:4][conv_id:4][session_id:4] (16B payload)
  static Uint8List encodeRelayOpenReq({
    required int sourceId,
    required int targetId,
    required int convId,
    required int sessionId,
  }) {
    final bd = ByteData(20);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opRelayOpenReq);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, convId, Endian.big);
    bd.setUint32(16, sessionId, Endian.big);
    return bd.buffer.asUint8List();
  }

  /// 0x10 v2: [source_id:4][target_id:4][session_id:4][kcp_frame...]
  static Uint8List encodeRelayKcpData({
    required int sourceId,
    required int targetId,
    required int sessionId,
    required Uint8List kcpFrame,
  }) {
    final out = Uint8List(16 + kcpFrame.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opRelayKcpData);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, sessionId, Endian.big);
    out.setRange(16, out.length, kcpFrame);
    return out;
  }

  /// 0x11 v2: [source_id:4][target_id:4][session_id:4] (12B payload)
  static Uint8List encodeDisconnectNotify({
    required int sourceId,
    required int targetId,
    required int sessionId,
  }) {
    final bd = ByteData(16);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opDisconnectNotify);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    bd.setUint32(12, sessionId, Endian.big);
    return bd.buffer.asUint8List();
  }

  /// 0x05 ConnectReq v2: [source_id:4][target_id:4][token:16][pass_hash:32]
  /// [attempt_id:4] (60B payload -> 64B tot).
  static Uint8List encodeConnectReq({
    required int sourceId,
    required int targetId,
    required Uint8List token16,
    required Uint8List passHash32,
    required int attemptId,
  }) {
    final out = Uint8List(4 + 60);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opConnectReq);
    bd.setUint32(4, sourceId, Endian.big);
    bd.setUint32(8, targetId, Endian.big);
    out.setRange(12, 28, token16);
    out.setRange(28, 60, passHash32);
    bd.setUint32(60, attemptId, Endian.big);
    return out;
  }

  /// 0x14 PresenceReq: [source_id:4][token:16][n:1][device_id:4]*n
  static Uint8List encodePresenceReq({
    required int sourceId,
    required Uint8List token16,
    required List<int> ids,
  }) {
    assert(ids.isNotEmpty && ids.length <= maxPresenceIds);
    final out = Uint8List(25 + ids.length * 4);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opPresenceReq);
    bd.setUint32(4, sourceId, Endian.big);
    out.setRange(8, 24, token16);
    bd.setUint8(24, ids.length);
    for (final (i, id) in ids.indexed) {
      bd.setUint32(25 + i * 4, id, Endian.big);
    }
    return out;
  }

  /// 0x07 ConnectErr v2: magic+versione+op (4) + target_id BE@4 +
  /// codice@8 + attempt_id BE@9 (13 byte totali).
  static Uint8List encodeConnectErr({
    required int targetId,
    required int errorCode,
    required int attemptId,
  }) {
    final bd = ByteData(13);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opConnectErr);
    bd.setUint32(4, targetId, Endian.big);
    bd.setUint8(8, errorCode);
    bd.setUint32(9, attemptId, Endian.big);
    return bd.buffer.asUint8List();
  }

  /// 0x09 RelayOpenAck v2: peer BE@4, conv BE@8, session BE@12,
  /// status@16 (17 byte totali).
  static Uint8List encodeRelayOpenAck({
    required int peerId,
    required int convId,
    required int sessionId,
    required int status,
  }) {
    final bd = ByteData(17);
    bd.setUint8(0, magic0);
    bd.setUint8(1, magic1);
    bd.setUint8(2, version);
    bd.setUint8(3, opRelayOpenAck);
    bd.setUint32(4, peerId, Endian.big);
    bd.setUint32(8, convId, Endian.big);
    bd.setUint32(12, sessionId, Endian.big);
    bd.setUint8(16, status);
    return bd.buffer.asUint8List();
  }

  /// 0x21 InputEvent: [0]=0x21, [1]=kind, [2..4]=x_norm, [4..6]=y_norm,
  /// [6..10]=code (i32 BE), [10]=modifiers. Per TextUtf8 seguono
  /// [11..13]=len (u16 BE) e i byte UTF-8.
  static Uint8List encodeInputEvent({
    required int kind,
    int xNorm = 0,
    int yNorm = 0,
    int code = 0,
    int modifiers = 0,
    String? textUtf8,
  }) {
    final cx = xNorm.clamp(0, 65535);
    final cy = yNorm.clamp(0, 65535);
    if (kind == inputTextUtf8) {
      final raw = utf8.encode(textUtf8 ?? '');
      final len = raw.length > 60000 ? 60000 : raw.length;
      final out = Uint8List(13 + len);
      final bd = ByteData.sublistView(out);
      bd.setUint8(0, msgInputEvent);
      bd.setUint8(1, kind);
      bd.setUint16(2, cx, Endian.big);
      bd.setUint16(4, cy, Endian.big);
      bd.setInt32(6, code, Endian.big);
      bd.setUint8(10, modifiers);
      bd.setUint16(11, len, Endian.big);
      out.setRange(13, 13 + len, raw.sublist(0, len));
      return out;
    }
    final out = Uint8List(11);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgInputEvent);
    bd.setUint8(1, kind);
    bd.setUint16(2, cx, Endian.big);
    bd.setUint16(4, cy, Endian.big);
    bd.setInt32(6, code, Endian.big);
    bd.setUint8(10, modifiers);
    return out;
  }

  /// 0x22 StreamControl: [0]=0x22, [1]=action, [2..6]=value (i32 BE).
  static Uint8List encodeStreamControl({required int action, int value = 0}) {
    final out = Uint8List(6);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgStreamControl);
    bd.setUint8(1, action);
    bd.setInt32(2, value, Endian.big);
    return out;
  }

  /// Parsing messaggio 0x20 VideoFrame.
  static VideoFramePacket? parseVideoFrame(Uint8List msg) {
    if (msg.length < videoFrameHeaderSize || msg[0] != msgVideoFrame) {
      return null;
    }
    final bd = ByteData.sublistView(msg);
    return VideoFramePacket(
      codec: bd.getUint8(1),
      isKeyframe: bd.getUint8(2) == 1,
      width: bd.getUint16(3, Endian.big),
      height: bd.getUint16(5, Endian.big),
      frameSeq: bd.getUint32(7, Endian.big),
      ptsUs: bd.getUint64(11, Endian.big),
      payload: Uint8List.sublistView(msg, videoFrameHeaderSize),
    );
  }

  /// Parsing messaggio 0x25 AudioFrame (AAC ADTS).
  static AudioFramePacket? parseAudioFrame(Uint8List msg) {
    if (msg.length < 11 || msg[0] != msgAudioFrame) return null;
    final bd = ByteData.sublistView(msg);
    return AudioFramePacket(
      codec: bd.getUint8(1),
      ptsUs: bd.getUint64(2, Endian.big),
      payload: Uint8List.sublistView(msg, 10),
    );
  }

  /// Parsing messaggio 0x23 ClipboardSync.
  static String? parseClipboardSync(Uint8List msg) {
    if (msg.length < 3 || msg[0] != msgClipboardSync) return null;
    final bd = ByteData.sublistView(msg);
    final len = bd.getUint16(1, Endian.big);
    if (msg.length < 3 + len) return null;
    return utf8.decode(msg.sublist(3, 3 + len), allowMalformed: true);
  }

  /// Messaggio applicativo 0x20: VideoFrame (VP9 / AV1)
  static Uint8List encodeVideoFrame({
    required int codec,
    required bool isKeyframe,
    required int width,
    required int height,
    required int frameSeq,
    required int ptsUs,
    required Uint8List payload,
  }) {
    final out = Uint8List(videoFrameHeaderSize + payload.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgVideoFrame);
    bd.setUint8(1, codec);
    bd.setUint8(2, isKeyframe ? 0x01 : 0x00);
    bd.setUint16(3, width, Endian.big);
    bd.setUint16(5, height, Endian.big);
    bd.setUint32(7, frameSeq, Endian.big);
    bd.setUint64(11, ptsUs, Endian.big);
    out.setRange(videoFrameHeaderSize, out.length, payload);
    return out;
  }

  /// Messaggio applicativo 0x25: AudioFrame (AAC ADTS).
  /// [0]=0x25, [1]=codec (1=AAC ADTS), [2..10]=pts_us (u64 BE), poi il frame.
  /// ADTS è autosincronizzante: se un pacchetto si perde il decoder riparte
  /// dal sync 0xFFF del frame successivo, senza restare muto.
  static Uint8List encodeAudioFrame({
    required int ptsUs,
    required Uint8List payload,
  }) {
    final out = Uint8List(10 + payload.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgAudioFrame);
    bd.setUint8(1, audioCodecAacAdts);
    bd.setUint64(2, ptsUs, Endian.big);
    out.setRange(10, out.length, payload);
    return out;
  }

  /// Messaggio applicativo 0x23: ClipboardSync
  static Uint8List encodeClipboardSync(String text) {
    final utf8Bytes = utf8.encode(text);
    final clampedLen = utf8Bytes.length > 60000 ? 60000 : utf8Bytes.length;
    final out = Uint8List(3 + clampedLen);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, msgClipboardSync);
    bd.setUint16(1, clampedLen, Endian.big);
    out.setRange(3, out.length, utf8Bytes.sublist(0, clampedLen));
    return out;
  }

  /// Messaggio applicativo 0x24: ClockSync verso il telefono.
  /// [0]=0x24, [1..9]=epoch_ms (u64 BE): permette al controller di correggere
  /// la differenza di orologio e misurare la latenza reale.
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

  static RvParsedPacket? parse(Uint8List data) {
    if (!isRvPacket(data)) return null;
    final legacy = data[2] == legacyVersion;
    final opcode = data[3];
    final bd = ByteData.sublistView(data);

    switch (opcode) {
      case opRegisterAck:
        if (data.length < 15) return null;
        return RegisterAckPacket(
          assignedId: bd.getUint32(4, Endian.big),
          publicIp: _bytesToIpv4(data, 8),
          publicPort: bd.getUint16(12, Endian.big),
          status: bd.getUint8(14),
          instanceId: data.length >= 23 ? bd.getUint64(15, Endian.big) : 0,
        );

      case opHeartbeatPong:
        if (data.length < 16) return null;
        return HeartbeatPongPacket(
          timestampMs: bd.getUint64(4, Endian.big),
          onlinePeers: bd.getUint32(12, Endian.big),
        );

      case opPunchInit:
        // v1: [peer_id:4][peer_pub:6][peer_lan:6][conv_id:4][role:1]
        // v2: come v1 + [session_id:4] prima di role (25B payload, 29B tot)
        // v2 con attempt_id: + [attempt_id:4] in coda (29B payload, 33B tot)
        if (data.length < (legacy ? 25 : 29)) return null;
        return PunchInitPacket(
          peerId: bd.getUint32(4, Endian.big),
          peerPublicIp: _bytesToIpv4(data, 8),
          peerPublicPort: bd.getUint16(12, Endian.big),
          peerLanIp: _bytesToIpv4(data, 14),
          peerLanPort: bd.getUint16(18, Endian.big),
          convId: bd.getUint32(20, Endian.big),
          sessionId: legacy ? 0 : bd.getUint32(24, Endian.big),
          role: bd.getUint8(legacy ? 24 : 28),
          attemptId:
              (!legacy && data.length >= 33)
                  ? bd.getUint32(29, Endian.big)
                  : 0,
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

      case opConnectErr:
        if (data.length < 9) return null;
        return ConnectErrPacket(
          targetId: bd.getUint32(4, Endian.big),
          errorCode: bd.getUint8(8),
          attemptId:
              (!legacy && data.length >= 13)
                  ? bd.getUint32(9, Endian.big)
                  : 0,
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
}

sealed class RvParsedPacket {}

class RegisterAckPacket extends RvParsedPacket {
  final int assignedId;
  final InternetAddress publicIp;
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

class HeartbeatPongPacket extends RvParsedPacket {
  final int timestampMs;
  final int onlinePeers;

  HeartbeatPongPacket({required this.timestampMs, required this.onlinePeers});
}

class PunchInitPacket extends RvParsedPacket {
  final int peerId;
  final InternetAddress peerPublicIp;
  final int peerPublicPort;
  final InternetAddress peerLanIp;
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

class RelayOpenAckPacket extends RvParsedPacket {
  final int peerId;
  final int convId;
  final int sessionId;
  final int status;

  RelayOpenAckPacket({
    required this.peerId,
    required this.convId,
    required this.sessionId,
    required this.status,
  });
}

class RelayKcpDataPacket extends RvParsedPacket {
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

class DisconnectNotifyPacket extends RvParsedPacket {
  final int sourceId;
  final int targetId;
  final int sessionId;

  DisconnectNotifyPacket({
    required this.sourceId,
    required this.targetId,
    required this.sessionId,
  });
}

class ConnectErrPacket extends RvParsedPacket {
  final int targetId;
  final int errorCode;
  final int attemptId;

  ConnectErrPacket({
    required this.targetId,
    required this.errorCode,
    this.attemptId = 0,
  });
}

class DiscoverAckPacket extends RvParsedPacket {
  final int serverPort;

  DiscoverAckPacket({required this.serverPort});
}

/// Stato dei dispositivi chiesti: 0 spento, 1 acceso, 2 in una sessione.
class PresenceAckPacket extends RvParsedPacket {
  final Map<int, int> states;

  PresenceAckPacket(this.states);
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
