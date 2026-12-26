import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/services/session_recorder.dart';

bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0 &&
        Process.runSync('ffprobe', ['-version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('registra è'));
  tearDown(() => dir.delete(recursive: true));

  Future<void> ffmpeg(List<String> args) async {
    final r = await Process.run('ffmpeg', [
      '-v', 'error', '-y', ...args, //
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  /// Fotogrammi di un IVF.
  List<Uint8List> ivf(String path) {
    final data = File(path).readAsBytesSync();
    final view = ByteData.sublistView(data);
    final out = <Uint8List>[];
    for (var i = 32; i + 12 <= data.length;) {
      final size = view.getUint32(i, Endian.little);
      out.add(Uint8List.sublistView(data, i + 12, i + 12 + size));
      i += 12 + size;
    }
    return out;
  }

  List<Uint8List> adts(String path) {
    final data = File(path).readAsBytesSync();
    final out = <Uint8List>[];
    for (var i = 0; i + 7 <= data.length;) {
      final size =
          (data[i + 3] & 3) << 11 | data[i + 4] << 3 | data[i + 5] >> 5;
      out.add(Uint8List.sublistView(data, i, i + size));
      i += size;
    }
    return out;
  }

  Future<Map<String, dynamic>> probe(String path, {bool clean = true}) async {
    final r = await Process.run('ffprobe', [
      '-v', 'error', '-count_packets', '-show_streams', '-show_format', //
      '-of', 'json', path,
    ], stdoutEncoding: utf8);
    if (clean) expect('${r.stderr}'.trim(), isEmpty);
    return jsonDecode(r.stdout as String) as Map<String, dynamic>;
  }

  /// Fotogrammi di un flusso H.264/H.265 con separatori.
  List<Uint8List> units(String path, List<int> mark) {
    final data = File(path).readAsBytesSync();
    final starts = [
      for (var i = 0; i + mark.length <= data.length; i++)
        if ([for (var k = 0; k < mark.length; k++) k].every(
          (k) => data[i + k] == mark[k],
        ))
          i,
      data.length,
    ];
    return [
      for (var i = 0; i + 1 < starts.length; i++)
        Uint8List.sublistView(data, starts[i], starts[i + 1]),
    ];
  }

  VideoFramePacket frame(
    Uint8List data,
    int i, {
    int width = 320,
    int codec = RvProtocol.codecVp9,
  }) =>
      VideoFramePacket(
        codec: codec,
        width: width,
        height: 180,
        frameSeq: i,
        isKeyframe: i % 15 == 0,
        ptsUs: 5000000 + i * 33333,
        payload: data,
      );

  test('video e audio nello stesso file, con i tempi giusti', () async {
    await Future.wait([
      ffmpeg([
        '-f', 'lavfi', '-i', 'testsrc=size=320x180:rate=30:duration=2', //
        '-c:v', 'libvpx-vp9', '-g', '15', '-lag-in-frames', '0',
        '-deadline', 'realtime', '-auto-alt-ref', '0', '${dir.path}/v.ivf',
      ]),
      ffmpeg([
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2', //
        '-ar', '48000', '-c:a', 'aac', '-f', 'adts', '${dir.path}/a.aac',
      ]),
    ]);
    final video = ivf('${dir.path}/v.ivf');
    final audio = adts('${dir.path}/a.aac');
    expect(video.length, 60);

    final rec = SessionRecorder(
      ffmpegPath: 'ffmpeg',
      folder: Directory('${dir.path}/Vìdeo'),
    );
    // Prima di un'immagine completa non si registra niente.
    rec.addAudio(4900000, audio.first);
    rec.addVideo(frame(video[1], 1));
    for (var i = 0; i < video.length; i++) {
      rec.addVideo(frame(video[i], i));
    }
    for (var i = 0; i < audio.length; i++) {
      rec.addAudio(5200000 + i * 21333, audio[i]);
    }
    // Schermo cambiato: comincia un secondo file.
    rec.addVideo(frame(video[0], 60, width: 640));
    final files = await rec.stop();
    expect(files.length, 2);
    expect(files.every((f) => f.endsWith('.mkv')), isTrue);
    expect(rec.queued, 0);
    expect(Directory('${dir.path}/Vìdeo').listSync().length, 2);

    final info = await probe(files.first);
    final streams = (info['streams'] as List).cast<Map<String, dynamic>>();
    expect(streams.map((s) => s['codec_name']), ['vp9', 'aac']);
    expect(streams[0]['nb_read_packets'], '60');
    expect(streams[1]['nb_read_packets'], '${audio.length}');
    expect(double.parse(streams[1]['start_time'] as String), closeTo(0.2, 0.03));
    expect(
      double.parse((info['format'] as Map)['duration'] as String),
      closeTo(2.2, 0.15),
    );
  }, skip: !_hasFfmpeg());

  test('un fotogramma perso ferma la registrazione fino al prossimo intero', () async {
    final rec = SessionRecorder(ffmpegPath: 'niente', folder: dir);
    final data = Uint8List(100);
    for (var i = 0; i < 40; i++) {
      if (i == 5) continue;
      rec.addVideo(frame(data, i), hasGap: i == 6);
    }
    final files = await rec.stop();
    // Senza FFmpeg resta comunque un file MKV, con il solo video.
    expect(files.single, endsWith('.mkv'));
    expect(dir.listSync().length, 1);
    // 0-4 e 15-39: i fotogrammi 6-14 non si potrebbero decodificare.
    final info = await probe(files.single, clean: false);
    expect((info['streams'] as List).single['nb_read_packets'], '30');
  }, skip: !_hasFfmpeg());

  test('H.264 e H.265 si riaprono e si decodificano tutti', () async {
    const source = 'testsrc=size=320x180:rate=30:duration=1';
    await Future.wait([
      ffmpeg([
        '-f', 'lavfi', '-i', source, '-c:v', 'libx264', '-bf', '0', //
        '-x264-params', 'aud=1:keyint=15', '-f', 'h264', '${dir.path}/x.h264',
      ]),
      ffmpeg([
        '-f', 'lavfi', '-i', source, '-c:v', 'libx265', '-bf', '0', //
        '-x265-params', 'log-level=error:repeat-headers=1:aud=1:keyint=15',
        '-f', 'hevc', '${dir.path}/x.h265',
      ]),
    ]);
    for (final (codec, name, list) in [
      (RvProtocol.codecH264, 'h264', units('${dir.path}/x.h264', [0, 0, 0, 1, 9])),
      (RvProtocol.codecH265, 'hevc', units('${dir.path}/x.h265', [0, 0, 0, 1, 0x46])),
    ]) {
      expect(list.length, 30, reason: name);
      final rec = SessionRecorder(
        ffmpegPath: 'ffmpeg',
        folder: Directory('${dir.path}/$name'),
      );
      for (var i = 0; i < list.length; i++) {
        rec.addVideo(frame(list[i], i, codec: codec));
      }
      final file = (await rec.stop()).single;
      final r = await Process.run('ffprobe', [
        '-v', 'error', '-count_frames', '-show_entries', //
        'stream=codec_name,nb_read_frames', '-of', 'csv=p=0', file,
      ]);
      expect('${r.stdout}${r.stderr}'.trim(), '$name,30');
    }
  }, skip: !_hasFfmpeg());
}
