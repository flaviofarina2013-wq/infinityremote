import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/l10n/l10n.dart';
import 'package:pc_host_app/screens/controller_tools_panel.dart';
import 'package:pc_host_app/screens/host_panels.dart';
import 'package:pc_host_app/services/access_log.dart';
import 'package:pc_host_app/services/host_session_controller.dart';
import 'package:pc_host_app/services/pc_controller_service.dart';
import 'package:pc_host_app/session/address_book.dart';
import 'package:pc_host_app/session/file_transfer.dart';
import 'package:pc_host_app/session/presence.dart';
import 'package:pc_host_app/session/reconnect.dart';
import 'package:pc_host_app/session/remote_tools.dart';
import 'package:pc_host_app/session/saved_scripts.dart';
import 'package:pc_host_app/session/session_history.dart';
import 'package:pc_host_app/session/ui/companies_view.dart';
import 'package:pc_host_app/session/ui/file_manager.dart';
import 'package:pc_host_app/session/ui/history_view.dart';
import 'package:pc_host_app/session/ui/kit.dart';
import 'package:pc_host_app/session/ui/session_views.dart';
import 'package:pc_host_app/session/ui/tool_views.dart';
import 'package:pc_host_app/ui/host_theme.dart';

import 'support/wire.dart' hide contains;

/// Disco finto: le prove non sfogliano quello vero.
class FakeFiles extends DiskFiles {
  const FakeFiles();
  static final List<String> deleted = [];

  @override
  Future<FsListing> list(String path) async => path.isEmpty
      ? const FsListing('', null, r'\', [
          FsEntry('Documents', FsKind.folder, path: r'C:\Documenti'),
          FsEntry('C:', FsKind.drive, path: r'C:\'),
        ])
      : FsListing(path, '', r'\', [
          const FsEntry('zeta.txt', FsKind.file, size: 5),
          FsEntry(
            'Un nome di file davvero molto lungo che non ci sta mai.pdf',
            FsKind.file,
            size: 123456789,
            modified: DateTime(2026, 12, 1).millisecondsSinceEpoch,
          ),
          const FsEntry('Cartella', FsKind.folder),
        ]);

  @override
  Future<void> delete(String path) async => deleted.add(path);
}

void main() {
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

  Future<void> show(WidgetTester tester, Widget child, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: HostTheme.build(),
        home: Scaffold(
          body: Padding(padding: const EdgeInsets.all(14), child: child),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Fa passare tempo vero (rete finta, crittografia) e ridisegna.
  Future<void> settle(WidgetTester tester, [int ms = 60]) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  void noError(WidgetTester tester, String what) {
    final e = tester.takeException();
    expect(
      e,
      isNull,
      reason: '$what ${e is FlutterError ? e.toStringDeep() : e}',
    );
  }

  final permissions = HostPermissions(
    privacy: true,
    terminal: true,
    tunnel: true,
  );
  final info = RemoteInfo(
    name: 'UFFICIO-AMMINISTRAZIONE-03',
    os: 'Windows',
    permissions: permissions,
    macs: const ['AA:BB:CC:DD:EE:FF'],
    monitors: const [
      RemoteMonitor('A', 3840, 2160, true),
      RemoteMonitor('B', 1920, 1080, false),
      RemoteMonitor('C', 1920, 1080, false),
    ],
    monitor: 'A',
    canBrowse: true,
    caps: const {RemoteCaps.system, RemoteCaps.draw, RemoteCaps.sleep},
    autostart: true,
  );

  Future<(Wire, RemoteTools, RemoteTools, List<String>)> open(
    WidgetTester tester,
  ) async {
    final commands = <String>[];
    final result = await tester.runAsync(() async {
      final wire = Wire();
      final host = RemoteTools(
        link: wire.host.link,
        files: const FakeFiles(),
        permissions: () => permissions,
        onCommand: (name, args) async {
          commands.add(name);
          return null;
        },
        onSystem: (query) async => query == SystemQuery.processes
            ? {
                'list': [
                  {
                    'pid': 10,
                    'name': 'chrome.exe',
                    'mem': 900000000,
                    'cpu': 1.5,
                  },
                  {
                    'pid': 11,
                    'name': 'un-programma-dal-nome-lunghissimo.exe',
                    'mem': 5000000,
                    'cpu': 30,
                  },
                ],
              }
            : {
                'computer': 'UFFICIO-AMMINISTRAZIONE-03',
                'user': 'mario.rossi',
                'os': 'Windows 11 Pro 24H2',
                'model': 'Dell Inc. OptiPlex 7010 Small Form Factor',
                'cpu': '13th Gen Intel(R) Core(TM) i5-13500 (20 core)',
                'load': 97,
                'ram': 17179869184,
                'ramFree': 1073741824,
                'uptime': 1234567,
                'battery': 80,
                'charging': true,
                'ips': ['192.168.1.20', '100.64.0.7'],
                'disks': [
                  {'name': 'C:', 'total': 500000000000, 'free': 20000000000},
                ],
              },
      );
      final controller = RemoteTools(
        link: wire.controller.link,
        files: const FakeFiles(),
        permissions: () => HostPermissions(files: false),
      );
      wire.controller.link.start();
      await until(() => wire.controller.link.secure && wire.host.link.secure);
      host.sendInfo(info);
      await until(() => controller.remote != null);
      return (wire, host, controller, commands);
    });
    return result!;
  }

  var files = 0;
  Future<File> scratch() async =>
      File('${Directory.systemTemp.path}/prova_${pid}_${files++}.json');

  AddressBook sample() {
    final book = AddressBook(scratch);
    book.merge({
      'companies': [
        {
          'name': 'Rossi Costruzioni Generali e Impianti',
          'color': 0,
          'contact': 'Anna Rossi, amministrazione',
          'phone': '+39 06 1234567',
          'email': 'assistenza@rossi-costruzioni-generali.example',
          'notes': 'Chiamare prima di collegarsi alla cassa.',
          'rate': 45,
          'sites': [
            {'name': 'Milano', 'address': 'Via Torino 1'},
            {'name': 'Roma Centro'},
            {'name': 'Vuota'},
          ],
        },
        {'name': 'Verdi', 'color': 1},
      ],
      'entries': [
        {
          'id': 111222333,
          'name': 'Cassa principale del piano terra con nome lungo',
          'company': 'Rossi Costruzioni Generali e Impianti',
          'site': 'Roma Centro',
          'tags': ['cassa', 'POS', 'da-aggiornare'],
          'os': 'Windows',
          'macs': ['AA:BB:CC:DD:EE:FF'],
          'last': '2026-12-01T10:00:00',
        },
        {
          'id': 222333444,
          'name': 'Server',
          'company': 'Rossi Costruzioni Generali e Impianti',
          'site': 'Milano',
          'fav': true,
        },
        {'id': 444555666, 'company': 'Rossi Costruzioni Generali e Impianti'},
        {'id': 333444555, 'os': 'Android', 'company': ''},
        {'id': 555666777, 'name': 'Magazzino', 'company': ''},
      ],
    }, notify: false);
    return book;
  }

  BookContext bookContext(
    AddressBook book, {
    void Function(BookEntry, OpenMode)? onOpen,
    bool known = true,
    List<String>? contacts,
  }) {
    final history = SessionHistory(scratch);
    final now = DateTime.now();
    for (final (id, name, company, seconds) in [
      (111222333, 'Cassa', 'Rossi Costruzioni Generali e Impianti', 5400),
      (555666777, 'Magazzino', '', 61),
    ]) {
      history.records.add(
        SessionRecord(
          id: id,
          start: DateTime(now.year, now.month),
          name: name,
          company: company,
          seconds: seconds,
          note: id == 111222333 ? 'Cambiata la stampante degli scontrini' : '',
        ),
      );
    }
    history.lastEnded = history.records.first;
    final presence = PresenceBoard();
    if (known) presence.apply({111222333: 1, 222333444: 2, 333444555: 0});
    return BookContext(
      book: book,
      history: history,
      presence: presence,
      onOpen: onOpen ?? (_, _) {},
      onNewWindow: (_) {},
      onShortcut: (_) {},
      onContact: (kind, value) => contacts?.add('$kind:$value'),
    );
  }

  for (final code in L10n.languages.keys) {
    testWidgets('strumenti senza overflow in $code', (tester) async {
      L10n.current.value = code;
      final (wire, host, controller, _) = await open(tester);
      // 320 è il telefono più stretto, 400 il pannello accanto al video.
      for (final size in const [Size(320, 640), Size(400, 640)]) {
        final views = <String, Widget>{
          'aziende': SingleChildScrollView(
            child: CompaniesSection(bookContext(sample())),
          ),
          'aziende vuote': SingleChildScrollView(
            child: CompaniesSection(bookContext(AddressBook(scratch))),
          ),
          for (final f in [
            BookFilter.all,
            BookFilter.company(sample().companies.first.name),
            const BookFilter(BookScope.online),
          ])
            'elenco ${f.scope}': CompanyDetail(
              bookContext(sample()),
              filter: f,
              onFilter: (_) {},
              narrow: true,
            ),
          'registro': HistoryView(
            history: bookContext(sample()).history,
            book: sample(),
            onExport: (_, _) async {},
            padding: EdgeInsets.zero,
          ),
          'ultima sessione': LastSessionCard(bookContext(sample()).history),
          'stato del PC': SystemView(controller),
          'tasti': KeysView(onKeys: (_) {}, onText: (_) {}),
          'attesa': const Column(children: [ToolsWaitingNote()]),
          'penna': PenBar(controller.pen, onClose: () {}),
          'codice': SingleChildScrollView(
            child: CodePrompt(controller..codeWrong = true),
          ),
          'riconnessione': ReconnectBanner(
            Reconnector()..deviceId = 111222333,
            onStop: () {},
          ),
          'comandi': SingleChildScrollView(child: CommandsView(controller)),
          'chat': ChatView(controller),
          'terminale': TerminalView(controller.terminal),
          'porte': TunnelsView(controller),
          'file': FileManagerView(controller, onPick: (_, _) async {}),
          'protezione': SecurityNote(wire.controller.link),
          'vecchia versione': const SecurityNote(null),
        };
        for (final e in views.entries) {
          await show(tester, e.value, size);
          noError(tester, '${e.key} $size');
          if (e.key == 'stato del PC') {
            await settle(tester);
            noError(tester, '${e.key} $size');
            expect(find.text('UFFICIO-AMMINISTRAZIONE-03'), findsOneWidget);
            await tester.tap(find.text(tr('Programmi')));
            await settle(tester);
            expect(find.text('chrome.exe'), findsOneWidget);
            noError(tester, 'programmi $size');
          }
        }
      }
      await show(
        tester,
        FileManagerView(
          controller,
          local: const FakeFiles(),
          onPick: (_, _) async {},
        ),
        const Size(820, 600),
      );
      await settle(tester);
      noError(tester, 'due dischi');
      expect(find.text(tr('Documenti')), findsNWidgets(2));
      for (final size in const [Size(760, 560), Size(1180, 760)]) {
        await show(tester, CompaniesPane(bookContext(sample())), size);
        noError(tester, 'aziende a due colonne $size');
        await tester.tap(
          find.text('Rossi Costruzioni Generali e Impianti').first,
        );
        await tester.pump(const Duration(milliseconds: 300));
        noError(tester, 'azienda aperta $size');
        expect(find.textContaining('Anna Rossi'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }

      final hostCtrl = HostSessionController();
      hostCtrl.rules
        ..onlyAllowed = true
        ..block(222333444, true);
      hostCtrl.accessLog.entries.add(
        AccessEntry(
          at: DateTime(2026, 12, 25, 10),
          peerId: 123456789,
          name: 'PORTATILE-DI-UN-COLLEGA',
          seconds: 4000,
          encrypted: true,
        ),
      );
      await show(
        tester,
        SingleChildScrollView(
          child: Column(
            children: [
              HostPermissionsPanel(hostCtrl),
              HostSecurityPanel(hostCtrl),
              const HostStartupPanel(password: _noPassword),
              HostAccessPanel(hostCtrl, onChanged: () {}),
            ],
          ),
        ),
        const Size(440, 2400),
      );
      noError(tester, 'pannelli host');
      await tester.pumpWidget(const SizedBox());
      hostCtrl.dispose();
      await tester.runAsync(() async {
        host.dispose();
        controller.dispose();
        await wire.close();
      });
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('un comando pericoloso parte solo dopo la conferma', (
    tester,
  ) async {
    final (wire, host, controller, commands) = await open(tester);
    await show(
      tester,
      SingleChildScrollView(child: CommandsView(controller)),
      const Size(400, 1000),
    );
    await tester.tap(find.text('Spegni'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('si spegne fra 10 secondi'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await settle(tester);
    expect(commands, isEmpty);
    await tester.tap(find.text('Spegni'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(TextButton, 'Spegni'));
    await settle(tester);
    expect(commands, ['shutdown']);
    await tester.tap(find.text('2 · 1920×1080'));
    await settle(tester);
    expect(commands.last, 'monitor');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      host.dispose();
      controller.dispose();
      await wire.close();
    });
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('gestore file: naviga, ordina, seleziona ed elimina', (
    tester,
  ) async {
    FakeFiles.deleted.clear();
    final (wire, host, controller, _) = await open(tester);
    await show(
      tester,
      FileManagerView(controller, onPick: (_, _) async {}),
      const Size(400, 800),
    );
    await settle(tester);
    await tester.tap(find.text('Documenti'));
    await settle(tester);
    // Cartelle prima, poi per nome.
    final y = [
      for (final t in ['Cartella', 'zeta.txt'])
        tester.getTopLeft(find.text(t)).dy,
    ];
    expect(y[0], lessThan(y[1]));
    await tester.tap(find.text('zeta.txt'));
    await tester.pump();
    expect(find.text('Scarica (1)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('cestino'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Elimina'));
    await settle(tester);
    expect(FakeFiles.deleted, [r'C:\Documenti\zeta.txt']);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      host.dispose();
      controller.dispose();
      await wire.close();
    });
    await tester.pump(const Duration(seconds: 5));
  });

  Finder field(String label) => find.widgetWithText(TextField, label);

  /// Chiude una finestra di dialogo dopo i salvataggi veri su disco.
  Future<void> saved(WidgetTester tester) async {
    await tester.tap(find.text('Salva'));
    for (var i = 0; i < 40 && find.text('Salva').evaluate().isNotEmpty; i++) {
      await settle(tester, 20);
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('aziende sul PC: scegli, sposta trascinando, crea e modifica', (
    tester,
  ) async {
    final opened = <(int, OpenMode)>[];
    final contacts = <String>[];
    final book = sample();
    final data = bookContext(
      book,
      onOpen: (e, mode) => opened.add((e.id, mode)),
      contacts: contacts,
    );
    await show(tester, CompaniesPane(data), const Size(1180, 900));
    const rossi = 'Rossi Costruzioni Generali e Impianti';
    expect(find.text('Magazzino'), findsOneWidget);

    // Il dispositivo passa a Verdi trascinandolo sull'elenco a sinistra.
    final to = tester.getCenter(find.text('Verdi'));
    final drag = await tester.startGesture(
      tester.getCenter(find.text('Magazzino')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await drag.moveTo(to + const Offset(20, 5));
    await tester.pump();
    await drag.moveTo(to);
    await tester.pump();
    await drag.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(book.find(555666777)!.company, 'Verdi');

    await tester.tap(find.text(rossi).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Magazzino'), findsNothing);
    expect(find.text('67,50'), findsOneWidget, reason: '1,5 ore a 45');
    await tester.tap(find.text('+39 06 1234567'));
    expect(contacts, ['tel:+39 06 1234567']);
    await tester.tap(find.widgetWithText(FilledButton, 'Connetti').first);
    expect(opened.single, (222333444, OpenMode.control));

    // Una sede chiusa nasconde i suoi dispositivi.
    await tester.tap(find.text('Milano').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Server'), findsNothing);
    await tester.tap(find.text('Milano').last);
    await tester.pump(const Duration(milliseconds: 300));

    // Rinominare non perde dispositivi né tempo già registrato.
    book.onRenamed = data.history.renameCompany;
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Modifica azienda'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(field("Nome dell'azienda"), 'verdi');
    await tester.tap(find.text('Salva'));
    await tester.pump();
    expect(find.textContaining("C'è già un'azienda"), findsOneWidget);
    await tester.enterText(field("Nome dell'azienda"), 'Rossi');
    await saved(tester);
    expect(book.count('Rossi'), 3);
    expect(data.history.month('Rossi').seconds, 5400);
    expect(find.text('Rossi'), findsWidgets);

    await tester.tap(find.text('Nuova azienda'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(field("Nome dell'azienda"), 'Bianchi');
    await saved(tester);
    expect(find.text('Bianchi'), findsWidgets);
    await tester.tap(find.text('Nuova sede'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(field('Nome della sede o del reparto'), 'Officina');
    await saved(tester);
    expect(book.company('Bianchi')!.sites.single.name, 'Officina');
    expect(find.text('Nessun dispositivo in questa sede.'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Elimina azienda'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(TextButton, 'Elimina'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(book.company('Bianchi'), isNull);
    expect(find.text('Tutti i dispositivi'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('aziende sul telefono: apre, cerca e aggiunge', (tester) async {
    final opened = <(int, OpenMode)>[];
    final book = sample();
    await show(
      tester,
      SingleChildScrollView(
        child: CompaniesSection(
          bookContext(book, onOpen: (e, mode) => opened.add((e.id, mode))),
        ),
      ),
      const Size(420, 1400),
    );
    await tester.tap(find.text('Server'));
    expect(opened, [(222333444, OpenMode.control)]);
    await tester.enterText(find.byType(TextField), 'pos');
    await tester.pump();
    expect(find.text('Server'), findsNothing);
    await tester.tap(find.byIcon(Icons.more_vert_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Trasferisci file'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(opened.last, (111222333, OpenMode.files));
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();

    await tester.tap(find.text('Rossi Costruzioni Generali e Impianti'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CompanyScreen), findsOneWidget);
    await tester.tap(find.text('Aggiungi dispositivo'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(field('ID dispositivo'), '12 34');
    await tester.tap(find.text('Salva'));
    await tester.pump();
    expect(find.textContaining('ID valido a 9 cifre'), findsOneWidget);
    await tester.enterText(field('ID dispositivo'), '987 654 321');
    await tester.enterText(field('Nome'), 'Banco 2');
    await saved(tester);
    final added = book.find(987654321)!;
    expect(added.name, 'Banco 2');
    expect(added.company, 'Rossi Costruzioni Generali e Impianti');
    expect(find.text('Banco 2'), findsOneWidget);
    // Aprire un dispositivo chiude la pagina dell'azienda.
    await tester.tap(find.text('Banco 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened.last, (987654321, OpenMode.control));
    expect(find.byType(CompanyScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('registro: filtra per azienda, scrive una nota ed esporta', (
    tester,
  ) async {
    final book = sample();
    final history = bookContext(book).history;
    final exported = <(String, String)>[];
    await show(
      tester,
      HistoryView(
        history: history,
        book: book,
        onExport: (text, name) async => exported.add((text, name)),
      ),
      const Size(900, 900),
    );
    expect(find.text('Magazzino'), findsOneWidget);
    await tester.tap(find.text('Salva il rapporto (Excel)'));
    await tester.pump();
    final (text, name) = exported.single;
    expect(name, matches(r'^InfinityRemote \d{4}-\d{2}\.csv$'));
    expect(text, contains(';01:30:00;67,50;Cambiata la stampante'));
    expect(text.split('\r\n').length, 4);
    await tester.pumpWidget(const SizedBox());

    await show(tester, LastSessionCard(history), const Size(500, 300));
    await tester.tap(find.text('Modifica'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), 'Finito');
    await saved(tester);
    expect(history.records.first.note, 'Finito');
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(find.text('Finito'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('programmi del PC: si chiudono solo dopo la conferma', (
    tester,
  ) async {
    final (wire, host, controller, commands) = await open(tester);
    await show(tester, SystemView(controller), const Size(420, 800));
    await settle(tester);
    await tester.tap(find.text('Programmi'));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Chiudi chrome.exe'), findsOneWidget);
    expect(commands, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Chiudi programma'));
    await settle(tester);
    expect(commands, ['endtask']);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      host.dispose();
      controller.dispose();
      await wire.close();
    });
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('pannello accanto al video: schede e finestre al suo interno', (
    tester,
  ) async {
    final (wire, host, controller, _) = await open(tester);
    final service = PcControllerService()..tools = controller;
    final tabs = <ToolsTab>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: HostTheme.build(),
        home: Stack(
          children: [
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 400,
              child: ControllerToolsPanel(
                controller: service,
                scripts: SavedScripts(scratch),
                initialTab: ToolsTab.actions,
                onTab: tabs.add,
                onClose: () {},
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    noError(tester, 'pannello');
    await tester.scrollUntilVisible(
      find.text('Blocca il PC'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Blocca il PC'));
    await tester.pump(const Duration(milliseconds: 400));
    // La domanda sta nel pannello: più a sinistra la coprirebbe il video.
    expect(tester.getTopLeft(find.byType(AlertDialog)).dx, greaterThan(599));
    await tester.tap(find.text('Annulla'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
    await tester.pump();
    expect(tabs, [ToolsTab.chat]);
    await tester.enterText(find.byType(TextField), 'ciao');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await settle(tester);
    expect(host.chat.single.text, 'ciao');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      host.dispose();
      service.tools = null;
      controller.dispose();
      await wire.close();
    });
    service.dispose();
    await tester.pump(const Duration(seconds: 5));
  });
}

String _noPassword() => '';
