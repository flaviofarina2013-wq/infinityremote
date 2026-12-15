import 'dart:async';
import 'package:flutter/services.dart';

/// Frame H.264 (Annex-B) prodotto dall'encoder nativo del telefono.
class PhoneHostFrame {
  final Uint8List bytes;
  final bool keyframe;
  final int ptsUs;
  final int width;
  final int height;

  const PhoneHostFrame({
    required this.bytes,
    required this.keyframe,
    required this.ptsUs,
    required this.width,
    required this.height,
  });
}

/// Evento nativo del telefono host: frame video, stato cattura o errore.
class PhoneHostEvent {
  final String type;
  final PhoneHostFrame? frame;
  final bool capturing;
  final String? message;

  const PhoneHostEvent({
    required this.type,
    this.frame,
    this.capturing = false,
    this.message,
  });
}

/// Canale verso MainActivity / ScreenShareService / AccessibilityService.
class PhoneHostBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/phone_host',
  );
  static const EventChannel _eventsChannel = EventChannel(
    'com.remotecontrol/phone_host_events',
  );

  Stream<PhoneHostEvent>? _events;

  Stream<PhoneHostEvent> get events =>
      _events ??= _eventsChannel
          .receiveBroadcastStream()
          .map(_parseEvent)
          .where((e) => e != null)
          .cast<PhoneHostEvent>();

  static PhoneHostEvent? _parseEvent(dynamic raw) {
    if (raw is! Map) return null;
    final type = raw['type'] as String? ?? '';
    if (type == 'frame') {
      final bytes = raw['bytes'];
      if (bytes is! Uint8List) return null;
      final width = (raw['width'] as num?)?.toInt() ?? 0;
      final height = (raw['height'] as num?)?.toInt() ?? 0;
      if (width <= 0 || height <= 0) return null;
      return PhoneHostEvent(
        type: 'frame',
        frame: PhoneHostFrame(
          bytes: bytes,
          keyframe: raw['keyframe'] == true,
          ptsUs: (raw['ptsUs'] as num?)?.toInt() ?? 0,
          width: width,
          height: height,
        ),
      );
    }
    if (type == 'state') {
      return PhoneHostEvent(
        type: 'state',
        capturing: raw['capturing'] == true,
      );
    }
    if (type == 'error') {
      return PhoneHostEvent(
        type: 'error',
        message: raw['message'] as String? ?? 'Errore cattura schermo',
      );
    }
    return null;
  }

  Future<bool> requestCapture() async {
    final ok = await _channel.invokeMethod<bool>('requestCapture');
    return ok == true;
  }

  Future<void> stopCapture() async {
    try {
      await _channel.invokeMethod('stopCapture');
    } catch (_) {}
  }

  Future<bool> isCapturing() async {
    try {
      return (await _channel.invokeMethod<bool>('isCapturing')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isAccessibilityEnabled() async {
    try {
      return (await _channel.invokeMethod<bool>('isAccessibilityEnabled')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  Future<void> setClipboard(String text) async {
    try {
      await _channel.invokeMethod('setClipboard', {'text': text});
    } catch (_) {}
  }

  Future<String> getClipboard() async {
    try {
      return (await _channel.invokeMethod<String>('getClipboard')) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> requestKeyframe() async {
    try {
      await _channel.invokeMethod('requestKeyframe');
    } catch (_) {}
  }

  Future<void> setStreaming(bool enabled) async {
    try {
      await _channel.invokeMethod('setStreaming', {'enabled': enabled});
    } catch (_) {}
  }

  Future<void> setBitrate(int kbps) async {
    try {
      await _channel.invokeMethod('setBitrate', {'kbps': kbps});
    } catch (_) {}
  }

  Future<void> sendInput({
    required int kind,
    required int xNorm,
    required int yNorm,
    required int code,
    required int modifiers,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod('sendInput', {
        'kind': kind,
        'xNorm': xNorm,
        'yNorm': yNorm,
        'code': code,
        'modifiers': modifiers,
        'text': text,
      });
    } catch (_) {}
  }
}
