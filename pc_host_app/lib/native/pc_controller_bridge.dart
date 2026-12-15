import 'dart:async';

import 'package:flutter/services.dart';

class PcControllerNativeStats {
  final int decodedFrames;
  final int width;
  final int height;
  final bool audio;
  final bool active;

  const PcControllerNativeStats({
    required this.decodedFrames,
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

  static bool _handlerInstalled = false;
  static PcControllerBridge? _active;
  bool _running = false;
  bool get isRunning => _running;

  void install() {
    _active = this;
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onInput') {
        final args = call.arguments as Map<dynamic, dynamic>;
        _active?.onInput?.call(
          args['kind'] as int? ?? 0,
          args['x'] as int? ?? 0,
          args['y'] as int? ?? 0,
          args['code'] as int? ?? 0,
          args['modifiers'] as int? ?? 0,
          args['text'] as String? ?? '',
        );
      } else if (call.method == 'onDisconnectRequested') {
        _active?.onDisconnectRequested?.call();
      }
      return null;
    });
  }

  Future<bool> startSession({required String ffmpegPath}) async {
    install();
    try {
      final ok = await _channel.invokeMethod<bool>('startSession', {
        'ffmpegPath': ffmpegPath,
      });
      _running = ok == true;
      return _running;
    } on MissingPluginException {
      _running = false;
      return false;
    } catch (_) {
      _running = false;
      return false;
    }
  }

  Future<void> stopSession() async {
    _running = false;
    try {
      await _channel.invokeMethod('stopSession');
    } catch (_) {}
  }

  void pushVideoFrame({
    required Uint8List bytes,
    required int codec,
    required bool keyframe,
    required int width,
    required int height,
    required int ptsUs,
  }) {
    if (!_running || bytes.isEmpty) return;
    unawaited(
      _channel
          .invokeMethod('pushVideoFrame', {
            'bytes': bytes,
            'codec': codec,
            'keyframe': keyframe,
            'width': width,
            'height': height,
            'ptsUs': ptsUs,
          })
          .catchError((_) => null),
    );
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
          })
          .catchError((_) => null),
    );
  }

  Future<PcControllerNativeStats> getStats() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getStats');
      return PcControllerNativeStats(
        decodedFrames: res?['decoded'] as int? ?? 0,
        width: res?['width'] as int? ?? 0,
        height: res?['height'] as int? ?? 0,
        audio: res?['audio'] as bool? ?? false,
        active: res?['active'] as bool? ?? false,
      );
    } catch (_) {
      return const PcControllerNativeStats(
        decodedFrames: 0,
        width: 0,
        height: 0,
        audio: false,
        active: false,
      );
    }
  }
}
