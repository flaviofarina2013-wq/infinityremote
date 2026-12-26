import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_controller_app/l10n/l10n.dart';
import 'package:mobile_controller_app/l10n/translations.dart';
import 'package:mobile_controller_app/main.dart';
import 'package:mobile_controller_app/screens/remote_session_screen.dart';
import 'package:mobile_controller_app/services/controller_session_service.dart';
import 'package:mobile_controller_app/ui/home_header.dart';

/// Fallisce indicando il widget e la riga dell'overflow.
void expectNoLayoutError(WidgetTester tester) {
  final error = tester.takeException();
  expect(
    error,
    isNull,
    reason: error is FlutterError ? error.toStringDeep() : '$error',
  );
}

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

  void phoneSize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  for (final code in L10n.languages.keys) {
    testWidgets('schermate senza overflow in $code', (tester) async {
      L10n.current.value = code;
      phoneSize(tester, const Size(320, 640));
      await tester.pumpWidget(const MobileControllerApp(autoConnect: false));
      await tester.pump();
      expectNoLayoutError(tester);
      expect(find.text(tr('CONNETTI AL PC')), findsOneWidget);

      await tester.tap(find.text(tr('Fatti controllare')));
      await tester.pump();
      expectNoLayoutError(tester);
      // Su uno schermo piccolo il pulsante può stare sotto il bordo.
      await tester.dragUntilVisible(
        find.text(tr('AVVIA HOST')),
        find.byType(ListView).first,
        const Offset(0, -80),
      );
      expectNoLayoutError(tester);
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pump();
      expectNoLayoutError(tester);

      final session = ControllerSessionService()
        ..connectionState = ControllerConnectionState.connecting
        ..pointerMode = PointerControlMode.virtualTrackpad;
      await tester.pumpWidget(
        MaterialApp(home: RemoteSessionScreen(session: session)),
      );
      await tester.pump();
      expectNoLayoutError(tester);
      await tester.tap(find.byIcon(Icons.tune_rounded));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(tr('Sessione')), findsOneWidget);
      expectNoLayoutError(tester);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    });
  }

  testWidgets('il cambio lingua aggiorna subito la schermata', (tester) async {
    await tester.pumpWidget(const MobileControllerApp(autoConnect: false));
    expect(find.text('CONNETTI AL PC'), findsOneWidget);
    L10n.current.value = 'es';
    await tester.pumpAndSettle();
    expect(find.text('CONECTAR'), findsOneWidget);
    expect(find.text('CONNETTI AL PC'), findsNothing);
  });

  testWidgets('TRASCINA resta attivo dopo aver alzato il dito', (tester) async {
    phoneSize(tester, const Size(400, 800));
    final session = ControllerSessionService()
      ..connectionState = ControllerConnectionState.connecting
      ..pointerMode = PointerControlMode.virtualTrackpad;
    await tester.pumpWidget(
      MaterialApp(home: RemoteSessionScreen(session: session)),
    );
    await tester.tap(find.byIcon(Icons.lock_open_rounded));
    await tester.pump();
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    await tester.dragFrom(const Offset(200, 250), const Offset(60, 40));
    await tester.pump();
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.lock_rounded));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.lock_open_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('la barra dei tasti poggia sulla tastiera', (tester) async {
    phoneSize(tester, const Size(400, 800));
    final session = ControllerSessionService()
      ..connectionState = ControllerConnectionState.connecting;
    await tester.pumpWidget(
      MaterialApp(home: RemoteSessionScreen(session: session)),
    );
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final action = find.byIcon(Icons.keyboard_rounded);
    await tester.ensureVisible(action);
    await tester.pump();
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    final field = tester.getRect(find.byType(TextField));
    expect(field.bottom, inInclusiveRange(440, 500));
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('fine sessione chiude pannello e schermata insieme', (
    tester,
  ) async {
    phoneSize(tester, const Size(400, 800));
    final session = ControllerSessionService()
      ..connectionState = ControllerConnectionState.connecting;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RemoteSessionScreen(session: session),
              ),
            ),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sessione'), findsOneWidget);
    session.connectionState = ControllerConnectionState.readyOnline;
    session.addLog('sessione chiusa');
    await tester.pumpAndSettle();
    expect(find.byType(RemoteSessionScreen), findsNothing);
    expect(find.text('Sessione'), findsNothing);
    expect(find.text('apri'), findsOneWidget);
    session.dispose();
  });
}
