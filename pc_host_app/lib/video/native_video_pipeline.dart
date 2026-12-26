import 'dart:async';

import 'package:flutter/services.dart';

import '../protocol/rv_protocol.dart';
import 'video_encoder.dart';

/// Client della pipeline video nativa (Windows): cattura DXGI ed encoding
/// FFmpeg avvengono in C++, qui arrivano solo i frame già compressi.
///
/// Evita di trasferire 3-8 MB per frame sul method channel, che era il limite
/// di ~7 FPS della pipeline interamente in Dart.
class NativeVideoPipeline {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/video_pipeline',
  );

  NativeVideoPipeline({
    required this.onEncodedFrame,
    this.onLog,
    this.onBitrateChanged,
    this.onCodecFailed,
  });

  final void Function(EncodedVideoPacket packet) onEncodedFrame;
  final void Function(String message)? onLog;
  /// Bitrate effettivo dell'encoder: il pacer KCP deve seguirlo.
  final void Function(int kbps)? onBitrateChanged;
  /// Nessun encoder di questo PC riesce a usare il codec richiesto: senza un
  /// cambio di codec il video resterebbe a 0 fps.
  final void Function(int codec)? onCodecFailed;

  bool _running = false;
  bool _starting = false;
  bool get isRunning => _running;
  int _streamId = 0;

  static bool _handlerInstalled = false;
  static NativeVideoPipeline? _active;
  static int _nextStreamId = 0;

  /// Installa (una volta sola) il gestore dei frame provenienti da C++.
  void install() {
    if (_handlerInstalled) {
      _active = this;
      return;
    }
    _handlerInstalled = true;
    _active = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCodecFailed') {
        final active = _active;
        final args = call.arguments as Map<dynamic, dynamic>;
        if (active != null && args['streamId'] == active._streamId) {
          active.onCodecFailed?.call(args['codec'] as int? ?? 0);
        }
        return null;
      }
      if (call.method == 'onEncodedFrame') {
        final active = _active;
        if (active == null || !active._running) return null;
        final args = call.arguments as Map<dynamic, dynamic>;
        final streamId = args['streamId'] as int?;
        if (streamId == null || streamId != active._streamId) return null;
        final bytes = args['bytes'] as Uint8List?;
        if (bytes == null || bytes.isEmpty) return null;
        final kbps = args['bitrateKbps'] as int? ?? 0;
        if (kbps > 0) active.onBitrateChanged?.call(kbps);
        active.onEncodedFrame(
          EncodedVideoPacket(
            codec: _activeCodec,
            isKeyframe: args['keyframe'] as bool? ?? false,
            width: args['width'] as int? ?? 0,
            height: args['height'] as int? ?? 0,
            payload: bytes,
            ptsUs: args['ptsUs'] as int?,
          ),
        );
      }
      return null;
    });
  }

  /// Vero se la GPU di questo PC ha un encoder H.265.
  static Future<bool> hasHevcEncoder() async {
    try {
      return await _channel.invokeMethod<bool>('hasHevcEncoder') ?? false;
    } catch (_) {
      return false;
    }
  }

  static const int captureWidth = 1920;
  static const int captureHeight = 1080;
  static int _activeCodec = RvProtocol.codecVp9;

  /// Avvia la pipeline nativa. Restituisce false se non è disponibile
  /// (piattaforma diversa, ffmpeg mancante, DXGI non disponibile).
  Future<bool> start({
    required String ffmpegPath,
    required int codec,
    required int bitrateKbps,
    required int fps,
    int maxWidth = captureWidth,
    int maxHeight = captureHeight,
    String monitor = '',
  }) async {
    install();
    _activeCodec = codec;
    final streamId = ++_nextStreamId;
    _streamId = streamId;
    _starting = true;
    try {
      final ok = await _channel.invokeMethod<bool>('start', {
        'ffmpegPath': ffmpegPath,
        'codec': codec,
        'bitrateKbps': bitrateKbps,
        'fps': fps,
        'maxWidth': maxWidth,
        'maxHeight': maxHeight,
        'monitor': monitor,
        'streamId': streamId,
      });
      // Fermata (o riavviata) mentre partiva: lo 'stop' è già in coda dopo
      // questo 'start', la pipeline non è più di chi l'ha chiesta.
      if (_streamId != streamId) return false;
      _starting = false;
      if (ok != true) {
        _running = false;
        if (_streamId == streamId) _streamId = 0;
        return false;
      }
      _running = true;
      return true;
    } on MissingPluginException {
      if (_streamId != streamId) return false;
      _starting = false;
      _running = false;
      _streamId = 0;
      return false;
    } catch (e) {
      onLog?.call('Pipeline nativa non disponibile: $e');
      if (_streamId != streamId) return false;
      _starting = false;
      _running = false;
      if (_streamId == streamId) _streamId = 0;
      return false;
    }
  }

  Future<void> stop() async {
    if (!_running && !_starting) return;
    _running = false;
    _starting = false;
    _streamId = 0;
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }

  /// Chiede un keyframe (IDR) all'encoder nativo. Riavvia solo ffmpeg: la
  /// cattura DXGI resta attiva, quindi il video riparte in ~40 ms invece di
  /// rifare tutta l'inizializzazione della pipeline (300-600 ms).
  void requestKeyframe() {
    if (!_running) return;
    unawaited(
      _channel.invokeMethod('requestKeyframe').catchError((_) => null),
    );
  }

  /// Cambia il bitrate senza toccare la cattura: ffmpeg non accetta variazioni
  /// a caldo, quindi il nativo riavvia il solo encoder.
  void updateBitrate(int kbps) {
    if (!_running) return;
    unawaited(
      _channel
          .invokeMethod('updateBitrate', {'bitrateKbps': kbps})
          .catchError((_) => null),
    );
  }

  /// Cambia il frame rate senza riavviare l'encoder (nessun keyframe forzato).
  void setTargetFps(int fps) {
    if (!_running) return;
    unawaited(
      _channel
          .invokeMethod('setTargetFps', {'fps': fps})
          .catchError((_) => null),
    );
  }

  /// Segnala che un keyframe di [bytes] è stato accettato dal trasporto:
  /// il controllo di congestione nativo lo toglie dal conteggio per ~1,5 s.
  void noteKeyframe(int bytes) {
    if (!_running || bytes <= 0) return;
    unawaited(
      _channel
          .invokeMethod('noteKeyframe', {'bytes': bytes})
          .catchError((_) => null),
    );
  }

  /// Tetto di FPS per un decoder lento (0 = nessun tetto).
  void setFpsCap(int fps) {
    if (!_running) return;
    unawaited(
      _channel
          .invokeMethod('setFpsCap', {'fps': fps})
          .catchError((_) => null),
    );
  }

  /// Contatori della coda nativa dei frame postati al thread UI: postati,
  /// consegnati, scartati per arretrato, in attesa. Null se non disponibili.
  Future<Map<String, int>?> getFrameStats() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getStats',
      );
      if (raw == null) return null;
      return {
        'posted': (raw['posted'] as num?)?.toInt() ?? 0,
        'dispatched': (raw['dispatched'] as num?)?.toInt() ?? 0,
        'dropped': (raw['dropped'] as num?)?.toInt() ?? 0,
        'pending': (raw['pending'] as num?)?.toInt() ?? 0,
        'gdi': (raw['gdi'] as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return null;
    }
  }

  void updateQueueDepth(int segments) {
    if (!_running) return;
    // Fire-and-forget: non blocca il loop di invio.
    unawaited(
      _channel
          .invokeMethod('updateQueue', {'segments': segments})
          .catchError((_) => null),
    );
  }

  /// Comunica l'RTT misurato: il controllo di congestione in C++ lo usa per
  /// capire se la rete è satura oltre che dalla profondità della coda.
  void updateRtt(int rttMs) {
    if (!_running) return;
    unawaited(
      _channel
          .invokeMethod('updateRtt', {'rttMs': rttMs})
          .catchError((_) => null),
    );
  }
}
