import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/l10n/l10n.dart';
import 'package:pc_host_app/l10n/translations.dart';
import 'package:pc_host_app/main.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/screens/pc_controller_screen.dart';
import 'package:pc_host_app/services/pc_controller_service.dart';
import 'package:pc_host_app/ui/host_theme.dart';

void main() {
  // Il font finto dei test è largo il doppio di uno vero: per giudicare gli
  // overflow si usa Roboto, incluso in Flutter.
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT']!;
    final bytes = File(
      '$root/bin/cache/artifacts/material_fonts/roboto-bold.ttf',
    ).readAsBytesSync();
    for (final family in ['Roboto', 'monospace', 'Consolas']) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  tearDown(() => L10n.current.value = L10n.fallback);

  group('traduzioni', () {
    test('ogni voce ha tutte le lingue e gli stessi segnaposto', () {
      final args = RegExp(r'\{\w+\}');
      Set<String?> argsOf(String s) =>
          args.allMatches(s).map((m) => m.group(0)).toSet();
      translations.forEach((source, texts) {
        expect(texts.length, L10n.languages.length - 1, reason: source);
        for (final text in texts) {
          expect(text.trim(), isNotEmpty, reason: source);
          expect(argsOf(text), argsOf(source), reason: '$source -> $text');
        }
      });
    });

    test('ogni testo passato a tr() ha una traduzione', () {
      final call = RegExp(r"\btr\(\s*'((?:[^'\\]|\\.)*)'");
      var found = 0;
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        for (final m in call.allMatches(file.readAsStringSync())) {
          final key = m.group(1)!.replaceAll(r"\'", "'");
          found++;
          expect(translations, contains(key), reason: file.path);
        }
      }
      expect(found, greaterThan(40));
    });

    test('nessun testo traducibile è scritto senza tr()', () {
      final literal = RegExp(r"'((?:[^'\\]|\\.)*)'");
      final files = [
        File('lib/main.dart'),
        ...Directory('lib/screens').listSync().whereType<File>(),
      ];
      for (final file in files) {
        final source = file.readAsStringSync();
        for (final m in literal.allMatches(source)) {
          if (!translations.containsKey(m.group(1))) continue;
          expect(
            source.substring(0, m.start).trimRight(),
            endsWith('tr('),
            reason: '${file.path}: ${m.group(1)}',
          );
        }
      }
    });

    test('lingua di sistema, ripiego e segnaposto', () {
      expect(L10n.resolve(const [Locale('de', 'AT')]), 'de');
      expect(L10n.resolve(const [Locale('ja'), Locale('fr')]), 'fr');
      expect(L10n.resolve(const [Locale('ja')]), 'en');
      expect(
        L10n.translate('Errore di connessione (codice {code}).', 'en', {
          'code': 7,
        }),
        'Connection error (code 7).',
      );
      expect(L10n.translate('non tradotto', 'en'), 'non tradotto');
    });
  });

  test('ID formattato mentre si scrive, si incolla o si corregge', () {
    TextEditingValue apply(String text, int cursor) =>
        DeviceIdFormatter().formatEditUpdate(
          TextEditingValue.empty,
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: cursor),
          ),
        );
    expect(apply('123456789', 9).text, '123 456 789');
    expect(apply('123-456-7890', 12).text, '123 456 789');
    expect(apply('1234', 4).selection.end, 5);
    expect(apply('12 456 789', 2).text, '124 567 89');
    expect(apply('12 456 789', 2).selection.end, 2);
    expect(apply('', 0).text, '');
  });

  // 1024 è la finestra predefinita (1280) con lo schermo al 125%.
  for (final code in L10n.languages.keys) {
    testWidgets('schermate PC senza overflow in $code', (tester) async {
      L10n.current.value = code;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final size in const [
        Size(820, 640),
        Size(1024, 576),
        Size(1280, 720),
      ]) {
        tester.view.physicalSize = size;
        for (final screen in [
          HostDashboardScreen(onSwitchToController: () {}),
          PcControllerScreen(onSwitchToHost: () {}),
        ]) {
          await tester.pumpWidget(
            MaterialApp(theme: HostTheme.build(), home: screen),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$screen $size');
          expect(
            find.text(tr('Prestazioni live').toUpperCase()),
            findsOneWidget,
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  test('cambiare server prima di connettersi registra sul nuovo', () async {
    Future<(RawDatagramSocket, List<int>)> fakeServer() async {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final opcodes = <int>[];
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        opcodes.add(dg.data[3]);
        if (dg.data[3] != RvProtocol.opRegisterReq) return;
        final ack = Uint8List(15);
        ack.setAll(0, [
          0x52,
          0x56,
          RvProtocol.version,
          RvProtocol.opRegisterAck,
        ]);
        ByteData.sublistView(ack)
          ..setUint32(4, 987654321)
          ..setUint16(12, dg.port);
        ack.setAll(8, [127, 0, 0, 1]);
        socket.send(ack, dg.address, dg.port);
      });
      return (socket, opcodes);
    }

    final (a, seenA) = await fakeServer();
    final (b, seenB) = await fakeServer();
    final c = PcControllerService();
    try {
      expect(await c.registerWithServer(host: '127.0.0.1', port: a.port), true);
      await c.connectToHost(
        hostId: 123456789,
        password: '',
        serverOverride: '127.0.0.1',
        portOverride: b.port,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(seenB, [RvProtocol.opRegisterReq, RvProtocol.opConnectReq]);
      expect(seenA, isNot(contains(RvProtocol.opConnectReq)));
    } finally {
      c.dispose();
      a.close();
      b.close();
    }
  });
}
