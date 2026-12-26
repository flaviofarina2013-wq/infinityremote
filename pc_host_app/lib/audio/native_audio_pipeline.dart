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
  int _streamId = 0;

  static bool _handlerInstalled = false;
  static NativeAudioPipeline? _active;
  static int _nextStreamId = 0;

  void install() {
    _active = this;
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onEncodedAudioFrame') {
        final active = _active;
        if (active == null || !active._running) return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        final streamId = args['streamId'] as int?;
        if (streamId == null || streamId != active._streamId) return null;
        final bytes = args['bytes'] as Uint8List?;
        if (bytes == null || bytes.isEmpty) return null;
        active.onEncodedFrame(bytes, args['ptsUs'] as int? ?? 0);
      }
      return null;
    });
  }

  Future<bool> start({
    required String ffmpegPath,
    int bitrateKbps = 128,
  }) async {
    install();
    final streamId = ++_nextStreamId;
    _streamId = streamId;
    try {
      final ok = await _channel.invokeMethod<bool>('start', {
        'ffmpegPath': ffmpegPath,
        'bitrateKbps': bitrateKbps,
        'streamId': streamId,
      });
      if (ok != true) {
        _running = false;
        if (_streamId == streamId) _streamId = 0;
        return false;
      }
      _running = true;
      return true;
    } on MissingPluginException {
      _running = false;
      if (_streamId == streamId) _streamId = 0;
      return false;
    } catch (e) {
      onLog?.call('Audio nativo non disponibile: $e');
      _running = false;
      if (_streamId == streamId) _streamId = 0;
      return false;
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _streamId = 0;
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }
}
