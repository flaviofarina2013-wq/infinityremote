import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../protocol/rv_protocol.dart';

class EncodedVideoPacket {
  final int codec;
  final bool isKeyframe;
  final int width;
  final int height;
  final Uint8List payload;

  /// Timestamp di cattura (µs epoch), se fornito dalla pipeline nativa.
  final int? ptsUs;

  EncodedVideoPacket({
    required this.codec,
    required this.isKeyframe,
    required this.width,
    required this.height,
    required this.payload,
    this.ptsUs,
  });
}

/// Motore di codifica video real-time VP9 e AV1 tramite FFmpeg
/// con parsing diretto dei frame IVF (VP9 / AV1) a bassissima latenza.
class RealtimeVideoEncoder {
  String? _ffmpegPath;
  String _av1EncoderName = 'libaom-av1';
  bool _ffmpegChecked = false;

  Process? _proc;
  bool _pipeAlive = false;
  StreamSubscription<List<int>>? _stdoutSub;
  StreamSubscription<List<int>>? _stderrSub;

  int _activeCodec = RvProtocol.codecVp9;
  int _srcWidth = 0;
  int _srcHeight = 0;
  int _outWidth = 0;
  int _outHeight = 0;
  int _bitrateKbps = 2500;
  int _targetFps = 30;
  bool _ivfHeaderParsed = false;
  int _emittedFrames = 0;
  bool _writingFrame = false;

  final List<int> _rxBuffer = [];
  final void Function(EncodedVideoPacket packet) onEncodedPacket;
  final void Function(String message)? onLog;

  RealtimeVideoEncoder({required this.onEncodedPacket, this.onLog});

  String get activeEncoderLabel {
    if (_ffmpegPath == null) return 'Codec non disponibile (FFmpeg mancante)';
    return _activeCodec == RvProtocol.codecAv1
        ? 'AV1 ($_av1EncoderName)'
        : 'VP9 (libvpx-vp9)';
  }

  /// Percorso di ffmpeg.exe (usato anche dalla pipeline nativa).
  String? get ffmpegPath => _ffmpegPath;

  Future<void> initialize() async {
    if (_ffmpegChecked) return;
    _ffmpegChecked = true;
    _ffmpegPath = await _findFfmpeg();
    if (_ffmpegPath != null) {
      await _detectBestAv1Encoder(_ffmpegPath!);
      onLog?.call(
        'Encoder pronto: FFmpeg trovato ($_ffmpegPath), AV1=$_av1EncoderName',
      );
    } else {
      onLog?.call('ATTENZIONE: ffmpeg.exe non trovato nel PATH o in WinGet.');
    }
  }

  Future<String?> _findFfmpeg() async {
    // Prima l'FFmpeg incluso nell'app (ha NVENC, QSV, AMF e i codec software):
    // un ffmpeg qualsiasi trovato nel PATH potrebbe non avere gli encoder
    // hardware e far ricadere tutto sulla CPU.
    try {
      final bundled = File('${File(Platform.resolvedExecutable).parent.path}\\ffmpeg.exe');
      if (await bundled.exists()) return bundled.path;
    } catch (_) {}

    try {
      final res = await Process.run('where', ['ffmpeg']);
      if (res.exitCode == 0) {
        final lines = (res.stdout as String)
            .split(RegExp(r'\r?\n'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty);
        if (lines.isNotEmpty) return lines.first;
      }
    } catch (_) {}

    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData != null) {
      final wingetDir = Directory('$localAppData\\Microsoft\\WinGet\\Packages');
      if (await wingetDir.exists()) {
        await for (final entity in wingetDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File &&
              entity.path.toLowerCase().endsWith('\\bin\\ffmpeg.exe')) {
            return entity.path;
          }
        }
      }
    }
    return null;
  }

  Future<void> _detectBestAv1Encoder(String ffmpeg) async {
    try {
      final res = await Process.run(ffmpeg, ['-hide_banner', '-encoders']);
      final out = res.stdout.toString();
      for (final candidate in [
        'av1_nvenc',
        'av1_qsv',
        'av1_amf',
        'libaom-av1',
      ]) {
        if (out.contains(candidate)) {
          _av1EncoderName = candidate;
          return;
        }
      }
    } catch (_) {}
    _av1EncoderName = 'libaom-av1';
  }

  Future<void> reconfigure({
    required int codec,
    required int bitrateKbps,
    required int targetFps,
  }) async {
    final changed =
        (_activeCodec != codec) ||
        (_bitrateKbps != bitrateKbps) ||
        (_targetFps != targetFps);
    _activeCodec = codec;
    _bitrateKbps = bitrateKbps.clamp(300, 20000);
    _targetFps = targetFps.clamp(5, 60);
    if (changed && _proc != null) {
      await _restartPipeline(_srcWidth, _srcHeight);
    }
  }

  Future<void> forceKeyframe() async {
    if (_srcWidth > 0 && _srcHeight > 0) {
      await _restartPipeline(_srcWidth, _srcHeight);
    }
  }

  (int, int) _computeScaledDimensions(int w, int h) {
    const maxW = 1920;
    const maxH = 1080;
    double scale = 1.0;
    if (w > maxW || h > maxH) {
      final sx = maxW / w;
      final sy = maxH / h;
      scale = sx < sy ? sx : sy;
    }
    int outW = ((w * scale).round()) & ~1;
    int outH = ((h * scale).round()) & ~1;
    if (outW < 320) outW = 320;
    if (outH < 180) outH = 180;
    return (outW, outH);
  }

  Future<void> _restartPipeline(int srcW, int srcH) async {
    await stop();
    await initialize();
    if (_ffmpegPath == null || srcW <= 0 || srcH <= 0) return;

    _srcWidth = srcW;
    _srcHeight = srcH;
    final (ow, oh) = _computeScaledDimensions(srcW, srcH);
    _outWidth = ow;
    _outHeight = oh;
    _ivfHeaderParsed = false;
    _emittedFrames = 0;
    _rxBuffer.clear();

    final gop = (_targetFps * 2).clamp(15, 120);
    final args = <String>[
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'bgra',
      '-s',
      '${srcW}x$srcH',
      '-r',
      '$_targetFps',
      '-i',
      'pipe:0',
      '-vf',
      'scale=${ow}x$oh:flags=fast_bilinear,format=yuv420p',
    ];

    if (_activeCodec == RvProtocol.codecAv1) {
      if (_av1EncoderName == 'av1_nvenc') {
        args.addAll([
          '-c:v',
          'av1_nvenc',
          '-preset',
          'p1',
          '-tune',
          'ull',
          '-rc',
          'cbr',
          '-b:v',
          '${_bitrateKbps}k',
          '-g',
          '$gop',
        ]);
      } else if (_av1EncoderName == 'av1_qsv') {
        args.addAll([
          '-c:v',
          'av1_qsv',
          '-preset',
          'veryfast',
          '-b:v',
          '${_bitrateKbps}k',
          '-g',
          '$gop',
        ]);
      } else if (_av1EncoderName == 'av1_amf') {
        args.addAll([
          '-c:v',
          'av1_amf',
          '-usage',
          'ultralowlatency',
          '-b:v',
          '${_bitrateKbps}k',
          '-g',
          '$gop',
        ]);
      } else {
        args.addAll([
          '-c:v',
          'libaom-av1',
          '-usage',
          'realtime',
          '-cpu-used',
          '10',
          '-row-mt',
          '1',
          '-tiles',
          '2x2',
          '-lag-in-frames',
          '0',
          '-b:v',
          '${_bitrateKbps}k',
          '-g',
          '$gop',
        ]);
      }
    } else {
      args.addAll([
        '-c:v',
        'libvpx-vp9',
        '-deadline',
        'realtime',
        '-cpu-used',
        '8',
        '-row-mt',
        '1',
        '-tile-columns',
        '3',
        '-frame-parallel',
        '1',
        '-threads',
        '8',
        '-lag-in-frames',
        '0',
        '-error-resilient',
        '1',
        '-b:v',
        '${_bitrateKbps}k',
        '-maxrate',
        '${(_bitrateKbps * 1.2).round()}k',
        // Buffer piccolo = meno ritardo end-to-end.
        '-bufsize',
        '${(_bitrateKbps ~/ 2).clamp(200, 20000)}k',
        '-g',
        '$gop',
      ]);
    }

    args.addAll(['-f', 'ivf', 'pipe:1']);

    onLog?.call(
      'Pipeline ${_activeCodec == RvProtocol.codecAv1 ? "AV1" : "VP9"} '
      '${srcW}x$srcH -> ${ow}x$oh @ ${_bitrateKbps}kbps ${_targetFps}fps',
    );

    try {
      final proc = await Process.start(_ffmpegPath!, args);
      _proc = proc;
      _pipeAlive = true;
      _stdoutSub = proc.stdout.listen(_onIvfChunk);
      _stderrSub = proc.stderr.listen((errBytes) {
        final msg = String.fromCharCodes(errBytes).trim();
        if (msg.isNotEmpty) {
          onLog?.call('[FFmpeg] $msg');
        }
      });
      // Senza questi handler un errore di scrittura sulla pipe diventa
      // un'eccezione non gestita che rompe il loop di cattura.
      unawaited(
        proc.stdin.done.catchError((Object e) {
          _pipeAlive = false;
        }),
      );
      unawaited(
        proc.exitCode.then((code) {
          _pipeAlive = false;
          if (identical(_proc, proc)) {
            onLog?.call('FFmpeg terminato (codice $code): riavvio pipeline.');
          }
        }),
      );
    } catch (e) {
      onLog?.call('Errore avvio pipeline FFmpeg: $e');
      _proc = null;
      _pipeAlive = false;
    }
  }

  void _onIvfChunk(List<int> chunk) {
    rxBytes += chunk.length;
    _rxBuffer.addAll(chunk);

    if (!_ivfHeaderParsed) {
      if (_rxBuffer.length < 32) return;
      _rxBuffer.removeRange(0, 32);
      _ivfHeaderParsed = true;
    }

    while (_rxBuffer.length >= 12) {
      final hdr = Uint8List.fromList(_rxBuffer.sublist(0, 12));
      final bd = ByteData.sublistView(hdr);
      final frameSize = bd.getUint32(0, Endian.little);

      if (frameSize == 0 || frameSize > 2 * 1024 * 1024) {
        _rxBuffer.clear();
        break;
      }
      if (_rxBuffer.length < 12 + frameSize) {
        break;
      }

      final payload = Uint8List.fromList(_rxBuffer.sublist(12, 12 + frameSize));
      _rxBuffer.removeRange(0, 12 + frameSize);

      final isKey = _detectKeyframe(payload, _emittedFrames == 0);
      _emittedFrames++;
      emitted++;

      onEncodedPacket(
        EncodedVideoPacket(
          codec: _activeCodec,
          isKeyframe: isKey,
          width: _outWidth,
          height: _outHeight,
          payload: payload,
        ),
      );
    }
  }

  bool _detectKeyframe(Uint8List payload, bool isFirst) {
    if (isFirst || payload.isEmpty) return true;
    if (_activeCodec == RvProtocol.codecVp9) {
      final b0 = payload[0];
      final frameMarker = (b0 >> 6) & 0x03;
      if (frameMarker == 2) {
        final showExisting = ((b0 >> 3) & 0x01) == 1;
        if (!showExisting) {
          final frameType = (b0 >> 2) & 0x01;
          return frameType == 0;
        }
      }
      return false;
    } else {
      int idx = 0;
      while (idx < payload.length && idx < 32) {
        final header = payload[idx];
        final obuType = (header >> 3) & 0x0F;
        if (obuType == 1) return true;
        final hasExt = ((header >> 2) & 0x01) == 1;
        final hasSize = ((header >> 1) & 0x01) == 1;
        idx += hasExt ? 2 : 1;
        if (!hasSize || idx >= payload.length) break;
        int size = 0;
        int shift = 0;
        while (idx < payload.length) {
          final byte = payload[idx++];
          size |= (byte & 0x7F) << shift;
          if ((byte & 0x80) == 0) break;
          shift += 7;
        }
        idx += size;
      }
      return false;
    }
  }

  Future<void> encodeBgraFrame({
    required Uint8List bgraBytes,
    required int width,
    required int height,
  }) async {
    if (_writingFrame) {
      skippedBusy++;
      return;
    }
    if (_proc == null ||
        !_pipeAlive ||
        _srcWidth != width ||
        _srcHeight != height) {
      restarts++;
      await _restartPipeline(width, height);
    }
    final proc = _proc;
    if (proc == null || !_pipeAlive) {
      skippedNoProc++;
      return;
    }

    _writingFrame = true;
    final writeSw = Stopwatch()..start();
    try {
      proc.stdin.add(bgraBytes);
      // Attesa del flush: fornisce backpressure reale. Senza, le frame si
      // accumulano in memoria (GB) e il flusso arriva al telefono in ritardo.
      await proc.stdin.flush();
      writeMs += writeSw.elapsedMilliseconds;
      writes++;
    } catch (_) {
      _pipeAlive = false;
      await stop();
    } finally {
      _writingFrame = false;
    }
  }

  int writes = 0;
  int skippedBusy = 0;
  int skippedNoProc = 0;
  int restarts = 0;
  int emitted = 0;
  int rxBytes = 0;
  int writeMs = 0;

  Future<void> stop() async {
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    _pipeAlive = false;
    final p = _proc;
    _proc = null;
    if (p != null) {
      try {
        await p.stdin.close();
      } catch (_) {}
      p.kill();
    }
    _rxBuffer.clear();
  }
}
