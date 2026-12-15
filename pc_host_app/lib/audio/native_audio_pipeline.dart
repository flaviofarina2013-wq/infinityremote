import 'dart:async';

import 'package:flutter/services.dart';

/// Client della pipeline audio nativa (Windows): cattura WASAPI loopback ed
/// encoding AAC avvengono in C++, qui arrivano solo i frame ADTS pronti.
class NativeAudioPipeline {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/audio_pipeline',
  );

  NativeAudioPipeline({required this.onEncodedFrame, this.onLog});

  /// Chiamata per ogni frame ADTS (AAC) prodotto da ffmpeg.
  final void Function(Uint8List payload, int ptsUs) onEncodedFrame;
  final void Function(String message)? onLog;

  bool _running = false;
  bool get isRunning => _running;

  static bool _handlerInstalled = false;
  static NativeAudioPipeline? _active;

  void install() {
    _active = this;
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onEncodedAudioFrame') {
        final args = call.arguments as Map<dynamic, dynamic>;
        final bytes = args['bytes'] as Uint8List?;
        if (bytes == null || bytes.isEmpty) return null;
        _active?.onEncodedFrame(bytes, args['ptsUs'] as int? ?? 0);
      }
      return null;
    });
  }

  Future<bool> start({
    required String ffmpegPath,
    int bitrateKbps = 128,
  }) async {
    install();
    try {
      final ok = await _channel.invokeMethod<bool>('start', {
        'ffmpegPath': ffmpegPath,
        'bitrateKbps': bitrateKbps,
      });
      _running = ok == true;
      return _running;
    } on MissingPluginException {
      _running = false;
      return false;
    } catch (e) {
      onLog?.call('Audio nativo non disponibile: $e');
      _running = false;
      return false;
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }
}
