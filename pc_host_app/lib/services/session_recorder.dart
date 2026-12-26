import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/rv_protocol.dart';

/// Registra una sessione così come arriva, senza ricomprimere: nessun carico
/// in più sul PC e qualità identica. Alla fine FFmpeg unisce video e audio in
/// un file MKV.
class SessionRecorder {
  SessionRecorder({required this.ffmpegPath, required this.folder});

  final String ffmpegPath;
  final Directory folder;

  RandomAccessFile? _video;
  RandomAccessFile? _audio;
  Future<void> _writing = Future.value();
  String _base = '';
  int _codec = 0;
  int _width = 0;
  int _height = 0;
  int _firstVideoUs = 0;
  int? _firstAudioUs;
  int _part = 0;
  bool _stopped = false;
  int queued = 0;
  final DateTime startedAt = DateTime.now();

  /// File finiti.
  final List<String> saved = [];

  static String stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}.${two(t.minute)}.${two(t.second)}';
  }

  static const Map<int, String> _codecIds = {
    RvProtocol.codecVp9: 'V_VP9',
    RvProtocol.codecAv1: 'V_AV1',
    RvProtocol.codecH264: 'V_MPEG4/ISO/AVC',
    RvProtocol.codecH265: 'V_MPEGH/ISO/HEVC',
  };

  // Matroska ridotto all'osso, con i tempi veri di ogni fotogramma. FFmpeg lo
  // riscrive poi completo di indice, durata e audio. (IVF non basta: FFmpeg
  // non vi riconosce H.265.)
  static List<int> _element(int id, List<int> body) => [
    for (var shift = 24; shift >= 0; shift -= 8)
      if (id >> shift > 0) id >> shift & 0xFF,
    ..._size(body.length),
    ...body,
  ];

  static List<int> _size(int length) => [
    0x01,
    for (var shift = 48; shift >= 0; shift -= 8) length >> shift & 0xFF,
  ];

  static List<int> _number(int value) => [
    for (var shift = 32; shift > 0; shift -= 8)
      if (value >> shift > 0) value >> shift & 0xFF,
    value & 0xFF,
  ];

  static List<int> _header(int codec, int width, int height) => [
    ..._element(0x1A45DFA3, [
      ..._element(0x4286, _number(1)),
      ..._element(0x42F7, _number(1)),
      ..._element(0x42F2, _number(4)),
      ..._element(0x42F3, _number(8)),
      ..._element(0x4282, ascii.encode('matroska')),
      ..._element(0x4287, _number(4)),
      ..._element(0x4285, _number(2)),
    ]),
    // Segmento di lunghezza non ancora nota.
    0x18, 0x53, 0x80, 0x67, 0x01, for (var i = 0; i < 7; i++) 0xFF,
    ..._element(0x1549A966, [
      // Tempi in millisecondi.
      ..._element(0x2AD7B1, _number(1000000)),
      ..._element(0x4D80, ascii.encode('InfinityRemote')),
      ..._element(0x5741, ascii.encode('InfinityRemote')),
    ]),
    ..._element(
      0x1654AE6B,
      _element(0xAE, [
        ..._element(0xD7, _number(1)),
        ..._element(0x73C5, _number(1)),
        ..._element(0x83, _number(1)),
        ..._element(0x86, ascii.encode(_codecIds[codec] ?? 'V_MPEG4/ISO/AVC')),
        ..._element(0xE0, [
          ..._element(0xB0, _number(width)),
          ..._element(0xBA, _number(height)),
        ]),
      ]),
    ),
  ];

  /// Tutto quello che precede i dati di un fotogramma.
  static List<int> _frameHead(int ms, bool key, int length) {
    final time = _element(0xE7, _number(ms));
    return [
      0x1F, 0x43, 0xB6, 0x75, ..._size(time.length + 1 + 8 + 4 + length), //
      ...time,
      0xA3, ..._size(4 + length), 0x81, 0, 0, key ? 0x80 : 0,
    ];
  }

  /// [hasGap]: manca un frame prima di questo, si aspetta il prossimo keyframe.
  void addVideo(VideoFramePacket frame, {bool hasGap = false}) {
    if (_stopped) return;
    final changed =
        frame.codec != _codec ||
        frame.width != _width ||
        frame.height != _height;
    if (!_opened || changed) {
      if (!frame.isKeyframe) return;
      _codec = frame.codec;
      _width = frame.width;
      _height = frame.height;
      final start = _firstVideoUs = frame.ptsUs;
      _enqueue(
        0,
        () => _openPart(frame.codec, frame.width, frame.height, start),
      );
      _opened = true;
    } else if (hasGap && !frame.isKeyframe) {
      _waitKey = true;
    }
    if (frame.isKeyframe) _waitKey = false;
    if (_waitKey) return;
    // Disco che non sta dietro: si salta fino al prossimo keyframe.
    if (queued > 64 << 20) {
      _waitKey = true;
      return;
    }
    final payload = frame.payload;
    final ms = (frame.ptsUs - _firstVideoUs) ~/ 1000;
    final head = _frameHead(ms < 0 ? 0 : ms, frame.isKeyframe, payload.length);
    _enqueue(payload.length, () async {
      await _video?.writeFrom(head);
      await _video?.writeFrom(payload);
    });
  }

  bool _opened = false;
  bool _waitKey = false;

  void addAudio(int ptsUs, Uint8List payload) {
    if (_stopped || !_opened) return;
    _enqueue(payload.length, () async {
      _firstAudioUs ??= ptsUs;
      await _audio?.writeFrom(payload);
    });
  }

  void _enqueue(int bytes, Future<void> Function() work) {
    queued += bytes;
    _writing = _writing.then((_) => work()).then(
      (_) => queued -= bytes,
      onError: (_) => queued -= bytes,
    );
  }

  Future<void> _openPart(int codec, int width, int height, int startUs) async {
    await _finishPart();
    _firstAudioUs = null;
    await folder.create(recursive: true);
    _part++;
    _base =
        '${folder.path}${Platform.pathSeparator}InfinityRemote '
        '${stamp(startedAt)}${_part > 1 ? ' ($_part)' : ''}';
    _video = await File('$_base.tmp.mkv').open(mode: FileMode.write);
    _audio = await File('$_base.aac').open(mode: FileMode.write);
    await _video!.writeFrom(_header(codec, width, height));
    _partOffsetVideo = startUs;
  }

  int _partOffsetVideo = 0;

  Future<void> _finishPart() async {
    final video = _video;
    final audio = _audio;
    _video = null;
    _audio = null;
    if (video == null) return;
    await video.close();
    final audioBytes = await audio?.length() ?? 0;
    await audio?.close();
    final base = _base;
    final audioUs = _firstAudioUs;
    final withAudio = audioBytes > 0 && audioUs != null;
    final offset = withAudio ? (audioUs - _partOffsetVideo) / 1e6 : 0.0;
    try {
      final result = await Process.run(ffmpegPath, [
        '-hide_banner', '-loglevel', 'error', '-y',
        '-i', '$base.tmp.mkv',
        if (withAudio) ...[
          '-itsoffset', offset.toStringAsFixed(3), '-i', '$base.aac', //
        ],
        '-map', '0:v', if (withAudio) ...['-map', '1:a'],
        '-c', 'copy', '$base.mkv',
      ]);
      // FFmpeg può dire "tutto bene" anche lasciando un file vuoto.
      final whole = await File('$base.tmp.mkv').length();
      if (result.exitCode != 0 ||
          await File('$base.mkv').length() < whole ~/ 2) {
        throw StateError('${result.stderr}');
      }
      await File('$base.tmp.mkv').delete();
    } catch (_) {
      // Senza FFmpeg resta il solo video, che molti lettori aprono.
      try {
        await File('$base.tmp.mkv').rename('$base.mkv');
      } catch (_) {
        return;
      }
    }
    saved.add('$base.mkv');
    try {
      await File('$base.aac').delete();
    } catch (_) {}
  }

  Future<List<String>> stop() async {
    if (!_stopped) {
      _stopped = true;
      _enqueue(0, _finishPart);
    }
    await _writing;
    return saved;
  }
}
