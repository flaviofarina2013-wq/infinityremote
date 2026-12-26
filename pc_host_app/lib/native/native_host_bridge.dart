import 'package:flutter/services.dart';

class CapturedDesktopFrame {
  final int width;
  final int height;
  final String backend;
  final Uint8List bgraBytes;

  CapturedDesktopFrame({
    required this.width,
    required this.height,
    required this.backend,
    required this.bgraBytes,
  });
}

class NativeHostBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/host_bridge',
  );

  /// Diagnostica: ultimo errore di cattura riportato dalla parte nativa.
  String? lastCaptureError;
  int nullCaptures = 0;

  Future<CapturedDesktopFrame?> captureFrame() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'captureFrame',
      );
      if (res == null) {
        nullCaptures++;
        lastCaptureError = 'risposta nulla';
        return null;
      }
      final width = res['width'] as int? ?? 0;
      final height = res['height'] as int? ?? 0;
      final backend = res['backend'] as String? ?? 'GDI';
      final bytes = res['bytes'] as Uint8List?;
      if (width <= 0 || height <= 0 || bytes == null || bytes.isEmpty) {
        nullCaptures++;
        lastCaptureError =
            'dati non validi (${width}x$height, ${bytes?.length ?? 0} byte)';
        return null;
      }
      lastCaptureError = null;
      return CapturedDesktopFrame(
        width: width,
        height: height,
        backend: backend,
        bgraBytes: bytes,
      );
    } on PlatformException catch (e) {
      nullCaptures++;
      lastCaptureError = '${e.code}: ${e.message}';
      return null;
    }
  }

  Future<void> injectInput({
    required int kind,
    required int xNorm,
    required int yNorm,
    required int code,
    required int modifiers,
    String text = '',
  }) async {
    try {
      await _channel.invokeMethod('injectInput', {
        'kind': kind,
        'x': xNorm,
        'y': yNorm,
        'code': code,
        'modifiers': modifiers,
        'text': text,
      });
    } on PlatformException {
      // Ignora errori transitori
    }
  }

  /// Rilascia tasti e pulsanti del mouse ancora premuti sul PC controllato.
  Future<void> releaseInput() async {
    try {
      await _channel.invokeMethod('releaseInput');
    } on PlatformException {
      // Ignora errori transitori
    } on MissingPluginException {
      // Piattaforma senza bridge nativo
    }
  }

  /// Schermo su cui portare il mouse remoto (vuoto = principale).
  Future<void> setMonitor(String name) async {
    try {
      await _channel.invokeMethod('setMonitor', {'name': name});
    } catch (_) {}
  }

  Future<String> getClipboard() async {
    try {
      return await _channel.invokeMethod<String>('getClipboard') ?? '';
    } on PlatformException {
      return '';
    }
  }

  Future<void> setClipboard(String text) async {
    try {
      await _channel.invokeMethod('setClipboard', {'text': text});
    } on PlatformException {
      // Ignora errori clipboard bloccata
    }
  }

  Future<(int, int)> getScreenInfo() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getScreenInfo',
      );
      return (res?['width'] as int? ?? 1920, res?['height'] as int? ?? 1080);
    } on PlatformException {
      return (1920, 1080);
    }
  }
}
