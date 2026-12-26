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
  bool _overloaded = false;
  int _measuredFps = 0;

  /// Cresce a ogni keyframe inviato: l'esito di un frame precedente, che
  /// arriva in ritardo, non deve far scartare la catena nuova.
  int _chain = 0;

  int? get textureId => _textureId;
  int get configuredCodec => _configuredCodec;
  int get videoWidth => _videoWidth;
  int get videoHeight => _videoHeight;
  bool get awaitingKeyframe => _awaitingKeyframe;
  int get decodedFrames => _decodedFrames;
  int get droppedFrames => _droppedFrames;
  String? get lastError => _lastError;
  bool get isNativeAvailable => _nativeAvailable;

  /// Vero (una volta sola) se il decoder ha scartato frame perché non teneva il
  /// passo: va ridotto il carico, non basta un keyframe.
  bool takeOverload() {
    final value = _overloaded;
    _overloaded = false;
    return value;
  }

  /// Frame al secondo che il decoder ha retto prima dell'ultimo sovraccarico
  /// (0 = non misurati).
  int get measuredFps => _measuredFps;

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
  /// Restituisce 0 se nessun codec è supportato (nessun codec promesso
  /// senza un decoder nativo disponibile).
  Future<int> pickBestCodec() async {
    for (final codec in [
      RvProtocol.codecH264,
      RvProtocol.codecH265,
      RvProtocol.codecVp9,
      RvProtocol.codecAv1,
    ]) {
      if (await isCodecSupported(codec)) return codec;
    }
    return 0;
  }

  /// Vero se il telefono decodifica [codec] in hardware (e non in software,
  /// che a 1080p60 non terrebbe il passo).
  Future<bool> isCodecAccelerated(int codec) async {
    if (!_nativeAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('isCodecAccelerated', {
            'codec': codec,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  /// Verifica se il dispositivo supporta il codec richiesto (1=VP9, 2=AV1,
  /// 3=H.264, 4=H.265).
  Future<bool> isCodecSupported(int codec) async {
    // Senza decoder nativo non si promette nessun codec: un successo
    // simulato nasconderebbe il malfunzionamento del decoder.
    if (!_nativeAvailable) return false;
    try {
      final dynamic supported = await _channel.invokeMethod(
        'isCodecSupported',
        {'codec': codec},
      );
      return supported == true;
    } on MissingPluginException {
      _nativeAvailable = false;
      _lastError = 'Decoder video nativo non disponibile';
      return false;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// Configura o riconfigura esplicitamente il decoder per codec e risoluzione.
  Future<bool> configure({
    required int codec,
    required int width,
    required int height,
  }) async {
    if (!_nativeAvailable) {
      _lastError = 'Decoder video nativo non disponibile';
      return false;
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
    if (!_nativeAvailable) {
      _lastError = 'Decoder video nativo non disponibile';
      _awaitingKeyframe = true;
      _droppedFrames++;
      return false;
    }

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

    final resync = _awaitingKeyframe && frame.isKeyframe;
    if (resync) {
      _awaitingKeyframe = false;
    }
    if (frame.isKeyframe) _chain++;
    final chain = _chain;

    if (frame.width > 0) _videoWidth = frame.width;
    if (frame.height > 0) _videoHeight = frame.height;
    _configuredCodec = frame.codec;

    try {
      final dynamic ok = await _channel.invokeMethod('decodeFrame', {
        'payload': frame.payload,
        'codec': frame.codec,
        'width': frame.width,
        'height': frame.height,
        'ptsUs': frame.ptsUs,
        'isKeyframe': frame.isKeyframe,
        'resync': resync,
      });
      // La piattaforma restituisce i frame andati a schermo dall'ultima
      // chiamata (0 = nessuno), -1 = serve un keyframe, -2 = decoder troppo
      // lento, -100-N = troppo lento e ha retto N fps. Su iOS un bool.
      final rendered = ok is int ? ok : (ok == true ? 1 : 0);
      if (rendered < 0) {
        // Catena di riferimenti rotta: si riprende solo dal prossimo IDR.
        if (chain == _chain) _awaitingKeyframe = true;
        if (rendered <= -2) {
          _overloaded = true;
          _measuredFps = rendered <= -100 ? -100 - rendered : 0;
        }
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
