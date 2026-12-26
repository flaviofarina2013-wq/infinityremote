import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/protocol/rv_protocol.dart';
import 'package:mobile_controller_app/video/video_decoder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.remotecontrol/video_decoder');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  VideoFramePacket frame({
    required int codec,
    required bool keyframe,
    required int seq,
    required List<int> payload,
  }) {
    return VideoFramePacket(
      codec: codec,
      isKeyframe: keyframe,
      width: 640,
      height: 480,
      frameSeq: seq,
      ptsUs: seq * 1000,
      payload: Uint8List.fromList(payload),
    );
  }

  test('senza decoder nativo nessun codec e nessun successo simulato', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'initialize') throw MissingPluginException();
          return null;
        });
    final d = NativeVideoDecoder();
    await d.initialize();
    expect(d.isNativeAvailable, false);
    for (final c in [
      RvProtocol.codecVp9,
      RvProtocol.codecAv1,
      RvProtocol.codecH264,
      RvProtocol.codecH265,
    ]) {
      expect(await d.isCodecSupported(c), false);
    }
    expect(await d.pickBestCodec(), 0);
    expect(
      await d.configure(codec: RvProtocol.codecH264, width: 640, height: 480),
      false,
    );
    expect(
      await d.decodeFrame(
        frame(codec: RvProtocol.codecH264, keyframe: true, seq: 1, payload: [1, 2, 3]),
      ),
      false,
    );
    expect(d.decodedFrames, 0);
    expect(d.lastError, isNotNull);
  });

  test('dopo una perdita il primo keyframe risincronizza il decoder nativo', () async {
    final calls = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'initialize') return 7;
          if (call.method != 'decodeFrame') return null;
          calls.add(Map<Object?, Object?>.from(call.arguments as Map));
          return calls.length == 2 ? -1 : 1;
        });
    final decoder = NativeVideoDecoder();
    await decoder.initialize();

    Future<bool> decode(int seq, {bool key = false}) => decoder.decodeFrame(
      frame(codec: RvProtocol.codecH264, keyframe: key, seq: seq, payload: [seq]),
    );

    expect(await decode(1, key: true), isTrue);
    expect(await decode(2), isFalse); // Il buffer nativo rifiuta il frame.
    expect(await decode(3), isFalse);
    expect(await decode(4, key: true), isTrue);
    expect(await decode(5, key: true), isTrue); // Keyframe periodico.
    decoder.requestSyncKeyframe(); // Il trasporto ha perso un frame.
    expect(await decode(6), isFalse);
    expect(await decode(7, key: true), isTrue);
    expect(calls.map((args) => args['ptsUs']), [1000, 2000, 4000, 5000, 7000]);
    expect(calls.map((args) => args['resync'] == true), [
      true,
      false,
      true,
      false,
      true,
    ]);
  });

  test('decoder nativo: due frame distinti passano al canale nativo', () async {
    var decodeCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'initialize') return 7;
          if (call.method == 'isCodecSupported') {
            return (call.arguments as Map)['codec'] == RvProtocol.codecH264;
          }
          if (call.method == 'decodeFrame') {
            decodeCalls++;
            return 1;
          }
          return true;
        });
    final d = NativeVideoDecoder();
    expect(await d.initialize(), 7);
    expect(await d.pickBestCodec(), RvProtocol.codecH264);
    expect(
      await d.decodeFrame(
        frame(codec: RvProtocol.codecH264, keyframe: true, seq: 1, payload: [1, 2, 3]),
      ),
      true,
    );
    expect(
      await d.decodeFrame(
        frame(codec: RvProtocol.codecH264, keyframe: false, seq: 2, payload: [4, 5, 6]),
      ),
      true,
    );
    expect(decodeCalls, 2);
    expect(d.decodedFrames, 2);
  });

  test('esito in ritardo e sovraccarico misurato', () async {
    var reply = 1;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'initialize') return 7;
          if (call.method != 'decodeFrame') return null;
          final key = (call.arguments as Map)['isKeyframe'] == true;
          return key ? 1 : reply;
        });
    final d = NativeVideoDecoder();
    await d.initialize();
    Future<bool> decode(int seq, {bool key = false}) => d.decodeFrame(
      frame(codec: RvProtocol.codecH264, keyframe: key, seq: seq, payload: [seq]),
    );
    expect(await decode(1, key: true), isTrue);

    // Il decoder ha retto 41 fps: serve un keyframe e meno carico.
    reply = -141;
    expect(await decode(2), isFalse);
    expect(d.awaitingKeyframe, isTrue);
    expect(d.takeOverload(), isTrue);
    expect(d.takeOverload(), isFalse);
    expect(d.measuredFps, 41);

    // Un rifiuto che arriva dopo l'invio di un nuovo keyframe riguarda la
    // catena vecchia: non se ne deve chiedere un altro.
    expect(await decode(3, key: true), isTrue);
    reply = -1;
    final late = decode(4);
    final next = decode(5, key: true);
    await late;
    await next;
    expect(d.awaitingKeyframe, isFalse);
  });
}
