import 'package:flutter/services.dart';
import '../protocol/rv_protocol.dart';

/// Bridge verso i decoder hardware nativi:
/// - Android: MediaCodec (VP9 / AV1) renderizzato su SurfaceProducer -> Flutter Texture
/// - iOS: VideoToolbox (VTDecompressionSession VP9 / AV1) -> CVPixelBuffer -> FlutterTexture
class NativeVideoDecoder {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/video_decoder',
  );

  int? _textureId;
  int _configuredCodec = 0;
  int _videoWidth = 0;
  int _videoHeight = 0;
  bool _awaitingKeyframe = true;
  int _decodedFrames = 0;
  int _droppedFrames = 0;
  String? _lastError;
  bool _nativeAvailable = true;

  int? get textureId => _textureId;
  int get configuredCodec => _configuredCodec;
  int get videoWidth => _videoWidth;
  int get videoHeight => _videoHeight;
  bool get awaitingKeyframe => _awaitingKeyframe;
  int get decodedFrames => _decodedFrames;
  int get droppedFrames => _droppedFrames;
  String? get lastError => _lastError;
  bool get isNativeAvailable => _nativeAvailable;

  /// Inizializza la Flutter Texture nativa e restituisce il textureId.
  Future<int?> initialize() async {
    try {
      final dynamic id = await _channel.invokeMethod('initialize');
      if (id is int && id >= 0) {
        _textureId = id;
        _nativeAvailable = true;
        _lastError = null;
        return id;
      }
      _nativeAvailable = false;
      return null;
    } on MissingPluginException {
      _nativeAvailable = false;
      return null;
    } catch (e) {
      _lastError = e.toString();
      return null;
    }
  }

  /// Sceglie il codec più affidabile supportato dal telefono.
  /// H.264 per primo: ha il decoder hardware su quasi tutti i telefoni ed è
  /// il più stabile a 60 fps. Gli altri solo se H.264 non è disponibile.
  Future<int> pickBestCodec() async {
    for (final codec in [
      RvProtocol.codecH264,
      RvProtocol.codecH265,
      RvProtocol.codecVp9,
      RvProtocol.codecAv1,
    ]) {
      if (await isCodecSupported(codec)) return codec;
    }
    return RvProtocol.codecH264;
  }

  /// Verifica se il dispositivo supporta il codec richiesto (1=VP9, 2=AV1,
  /// 3=H.264, 4=H.265).
  Future<bool> isCodecSupported(int codec) async {
    if (!_nativeAvailable) {
      // Senza decoder nativo resta solo il decode software VP9.
      return codec == RvProtocol.codecVp9;
    }
    try {
      final dynamic supported = await _channel.invokeMethod(
        'isCodecSupported',
        {'codec': codec},
      );
      return supported == true;
    } on MissingPluginException {
      _nativeAvailable = false;
      return codec == RvProtocol.codecVp9;
    } catch (_) {
      return codec == RvProtocol.codecVp9;
    }
  }

  /// Configura o riconfigura esplicitamente il decoder per codec e risoluzione.
  Future<bool> configure({
    required int codec,
    required int width,
    required int height,
  }) async {
    if (!_nativeAvailable) {
      _configuredCodec = codec;
      _videoWidth = width;
      _videoHeight = height;
      return true;
    }
    try {
      final dynamic ok = await _channel.invokeMethod('configure', {
        'codec': codec,
        'width': width,
        'height': height,
      });
      if (ok == true) {
        _configuredCodec = codec;
        _videoWidth = width;
        _videoHeight = height;
        _lastError = null;
        return true;
      }
      return false;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// Decodifica un VideoFramePacket ricevuto sul canale KCP.
  /// Se è in attesa di keyframe (es. inizio stream o dopo packet loss/cambio codec),
  /// scarta i P-frame fino al prossimo IDR/keyframe.
  Future<bool> decodeFrame(VideoFramePacket frame) async {
    if (frame.payload.isEmpty) return false;

    final resolutionChanged =
        frame.width > 0 &&
        frame.height > 0 &&
        (frame.width != _videoWidth || frame.height != _videoHeight);
    final codecChanged = frame.codec != _configuredCodec;

    if (codecChanged || resolutionChanged) {
      _awaitingKeyframe = true;
    }

    if (_awaitingKeyframe && !frame.isKeyframe) {
      _droppedFrames++;
      return false;
    }

    if (frame.isKeyframe) {
      _awaitingKeyframe = false;
    }

    if (frame.width > 0) _videoWidth = frame.width;
    if (frame.height > 0) _videoHeight = frame.height;
    _configuredCodec = frame.codec;

    if (!_nativeAvailable) {
      _decodedFrames++;
      return true;
    }

    try {
      final dynamic ok = await _channel.invokeMethod('decodeFrame', {
        'payload': frame.payload,
        'codec': frame.codec,
        'width': frame.width,
        'height': frame.height,
        'ptsUs': frame.ptsUs,
        'isKeyframe': frame.isKeyframe,
      });
      // La piattaforma restituisce il numero di frame renderizzate (0 = nessuna
      // ancora pronta, -1 = buffer di input pieno: frame non inviato). Le
      // vecchie implementazioni restituivano un bool.
      final rendered = ok is int ? ok : (ok == true ? 1 : 0);
      if (rendered < 0) {
        // Catena di riferimenti rotta: si riprende solo dal prossimo IDR.
        _awaitingKeyframe = true;
        return false;
      }
      if (rendered > 0) {
        _decodedFrames += rendered;
        _lastError = null;
        return true;
      }
      return false;
    } catch (e) {
      _lastError = e.toString();
      _awaitingKeyframe = true;
      return false;
    }
  }

  /// Forza l'attesa di un nuovo keyframe (es. dopo richiesta PLI).
  void requestSyncKeyframe() {
    _awaitingKeyframe = true;
  }

  Future<void> reset() async {
    _awaitingKeyframe = true;
    _configuredCodec = 0;
    if (!_nativeAvailable) return;
    try {
      await _channel.invokeMethod('reset');
    } catch (_) {}
  }

  Future<void> dispose() async {
    _awaitingKeyframe = true;
    _configuredCodec = 0;
    if (_nativeAvailable) {
      try {
        await _channel.invokeMethod('dispose');
      } catch (_) {}
    }
    _textureId = null;
  }
}
