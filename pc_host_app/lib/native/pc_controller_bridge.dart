import 'dart:async';

import 'package:flutter/services.dart';

class PcControllerNativeStats {
  final int decodedFrames;
  final int presentedFrames;
  final int width;
  final int height;
  final bool audio;
  final bool active;

  const PcControllerNativeStats({
    required this.decodedFrames,
    this.presentedFrames = 0,
    required this.width,
    required this.height,
    required this.audio,
    required this.active,
  });
}

/// Client del bridge nativo Windows del controller PC: finestra video sopra la
/// UI Flutter (decodifica FFmpeg + audio AAC) e cattura di mouse/tastiera.
class PcControllerBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/controller_bridge',
  );

  /// Evento di input locale da inoltrare al dispositivo remoto.
  void Function(
    int kind,
    int xNorm,
    int yNorm,
    int code,
    int modifiers,
    String text,
  )?
  onInput;

  /// Ctrl+Alt+Q premuto nella finestra video: chiudere la sessione.
  VoidCallback? onDisconnectRequested;

  /// Pulsante "Strumenti" della barra in alto.
  VoidCallback? onToolsRequested;

  /// File trascinati sul video.
  void Function(List<String> paths)? onFilesDropped;

  static bool _handlerInstalled = false;
  static PcControllerBridge? _active;
  bool _running = false;
  bool get isRunning => _running;

  void install() {
    _active = this;
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      final active = _active;
      if (active == null || !active._running) return null;
      if (call.method == 'onInput') {
        final args = call.arguments as Map<dynamic, dynamic>;
        active.onInput?.call(
          args['kind'] as int? ?? 0,
          args['x'] as int? ?? 0,
          args['y'] as int? ?? 0,
          args['code'] as int? ?? 0,
          args['modifiers'] as int? ?? 0,
          args['text'] as String? ?? '',
        );
      } else if (call.method == 'onDisconnectRequested') {
        active.onDisconnectRequested?.call();
      } else if (call.method == 'onToolsRequested') {
        active.onToolsRequested?.call();
      } else if (call.method == 'onFilesDropped') {
        final paths = (call.arguments as List).whereType<String>().toList();
        if (paths.isNotEmpty) active.onFilesDropped?.call(paths);
      }
      return null;
    });
  }

  /// Vero se la GPU decodifica H.265 dentro l'app (senza FFmpeg).
  Future<bool> hasHevcDecoder() async {
    try {
      return await _channel.invokeMethod<bool>('hasHevcDecoder') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// [labels]: testi della finestra video nella lingua dell'interfaccia.
  Future<bool> startSession({
    required String ffmpegPath,
    Map<String, String> labels = const {},
  }) async {
    install();
    try {
      final ok = await _channel.invokeMethod<bool>('startSession', {
        'ffmpegPath': ffmpegPath,
        'labels': labels,
      });
      _running = ok == true;
      if (!_running && _active == this) _active = null;
      return _running;
    } on MissingPluginException {
      _running = false;
      if (_active == this) _active = null;
      return false;
    } catch (_) {
      _running = false;
      if (_active == this) _active = null;
      return false;
    }
  }

  Future<void> stopSession() async {
    _running = false;
    if (_active == this) _active = null;
    try {
      await _channel.invokeMethod('stopSession');
    } catch (_) {}
  }

  /// Lascia [width] pixel a destra per il pannello, 0 = video a tutta finestra,
  /// -1 = video nascosto.
  Future<void> setPanel(int width) async {
    try {
      await _channel.invokeMethod('setPanel', {'width': width});
    } catch (_) {}
  }

  /// Porta la tastiera dal video al pannello.
  Future<void> focusPanel() async {
    try {
      await _channel.invokeMethod('focusPanel');
    } catch (_) {}
  }

  /// Salva in PNG l'immagine mostrata adesso.
  Future<bool> snapshot(String path) async {
    if (!_running) return false;
    try {
      return await _channel.invokeMethod<bool>('snapshot', {'path': path}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<String> pushVideoFrame({
    required Uint8List bytes,
    required int codec,
    required bool keyframe,
    required int width,
    required int height,
    required int ptsUs,
  }) async {
    if (!_running) return 'decoderInactive';
    try {
      final outcome = await _channel.invokeMethod<dynamic>('pushVideoFrame', {
        'bytes': bytes,
        'codec': codec,
        'keyframe': keyframe,
        'width': width,
        'height': height,
        'ptsUs': ptsUs,
      });
      return outcome is String ? outcome : 'error';
    } on MissingPluginException {
      return 'error';
    } catch (_) {
      return 'error';
    }
  }

  /// Riavvia il solo decoder video (ffmpeg) senza toccare audio e finestra.
  Future<bool> restartDecoder() async {
    if (!_running) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('restartDecoder');
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Passa al decoder software e riavvia il decoder video.
  Future<bool> useSoftwareDecoder() async {
    if (!_running) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('useSoftwareDecoder');
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  void pushAudioFrame(Uint8List bytes) {
    if (!_running || bytes.isEmpty) return;
    unawaited(
      _channel
          .invokeMethod('pushAudioFrame', {'bytes': bytes})
          .catchError((_) => null),
    );
  }

  /// Aggiorna i dati mostrati nella barra in alto della finestra video.
  void updateHud({
    required String badge,
    required String codec,
    required int level,
    required double fps,
    required int rttMs,
    required double bitrateMbps,
    required double latencyMs,
    required double droppedFps,
    required int targetFps,
    required int targetKbps,
    bool alert = false,
  }) {
    if (!_running) return;
    unawaited(
      _channel
          .invokeMethod('updateHud', {
            'badge': badge,
            'codec': codec,
            'level': level,
            'fps': fps,
            'rttMs': rttMs,
            'bitrateMbps': bitrateMbps,
            'latencyMs': latencyMs,
            'droppedFps': droppedFps,
            'targetFps': targetFps,
            'targetKbps': targetKbps,
            'alert': alert ? 1 : 0,
          })
          .catchError((_) => null),
    );
  }

  Future<PcControllerNativeStats> getStats() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getStats');
      return PcControllerNativeStats(
        decodedFrames: res?['decoded'] as int? ?? 0,
        presentedFrames: res?['presented'] as int? ?? 0,
        width: res?['width'] as int? ?? 0,
        height: res?['height'] as int? ?? 0,
        audio: res?['audio'] as bool? ?? false,
        active: res?['active'] as bool? ?? false,
      );
    } catch (_) {
      return const PcControllerNativeStats(
        decodedFrames: 0,
        presentedFrames: 0,
        width: 0,
        height: 0,
        audio: false,
        active: false,
      );
    }
  }
}
