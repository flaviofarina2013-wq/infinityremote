import 'dart:async';

import 'package:flutter/services.dart';

/// Riproduttore dell'audio del PC: i frame AAC/ADTS arrivano dal PC e
/// vengono decodificati e riprodotti in nativo (MediaCodec + AudioTrack).
class PcAudioPlayer {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/audio_player',
  );

  bool _started = false;
  bool get isStarted => _started;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      await _channel.invokeMethod('start');
    } on MissingPluginException {
      _started = false;
    } catch (_) {
      _started = false;
    }
  }

  void playFrame(Uint8List payload, int ptsUs) {
    if (!_started) return;
    // Fire-and-forget: non si blocca il loop di ricezione dei frame video.
    unawaited(
      _channel
          .invokeMethod('frame', {'payload': payload, 'ptsUs': ptsUs})
          .catchError((_) => null),
    );
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }
}
