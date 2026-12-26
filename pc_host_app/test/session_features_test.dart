import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/protocol/rv_protocol.dart';
import 'package:pc_host_app/services/device_rules.dart';
import 'package:pc_host_app/session/address_book.dart';
import 'package:pc_host_app/session/file_transfer.dart';
import 'package:pc_host_app/session/merge.dart';
import 'package:pc_host_app/session/presence.dart';
import 'package:pc_host_app/session/qr_code.dart';
import 'package:pc_host_app/session/reconnect.dart';
import 'package:pc_host_app/session/remote_tools.dart';
import 'package:pc_host_app/session/saved_scripts.dart';
import 'package:pc_host_app/session/session_history.dart';
import 'package:pc_host_app/session/totp.dart';
import 'package:pc_host_app/session/whiteboard.dart';

import 'support/wire.dart';

const String qrReference =
    '9cbfd2722e1cc4ca48e276edb9a2a74a01b2ed20f2cd4e12a9b1b50dbb740d7d';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('funzioni'));
  tearDown(() => dir.delete(recursive: true));

  group('unione di due copie', () {
    test('vince chi ha cambiato, a pari merito questa finestra', () {
      final base = {'a': '1', 'b': '1', 'c': '1', 'd': '1'};
      final mine = {'a': '2', 'b': '1', 'd': '1', 'n': '9'};
      final theirs = {'a': '3', 'b': '5', 'c': '1', 'm': '7'};
      expect(mergeCopies(base, mine, theirs), {
        'a': '2', // cambiata da entrambi
        'b': '5', // cambiata solo dall'altra
        'm': '7', // nuova dell'altra
        'n': '9', // nuova di qui
        // c: tolta qui; d: tolta dall'altra
      });
    });
  });

  group('registro delle sessioni', () {
    late DateTime now;
    setUp(() => now = DateTime(2026, 12, 10, 9));
    SessionHistory open() => SessionHistory(
      () async => File('${dir.path}/registro.json'),
      clock: () => now,
    );
    final cassa = BookEntry(
      id: 111222333,
      name: 'Cassa',
      company: 'Rossi',
      site: 'Roma',
    );

    test('misura, annota, somma per azienda e si riapre uguale', () async {
      final h = open();
      await h.load();
      h.begin(cassa);
      expect(h.current!.label, 'Cassa');
      now = now.add(const Duration(minutes: 90));
      h.end();
      expect(h.lastEnded!.seconds, 5400);
      h.setNote(h.lastEnded!, '  Stampante; "fermo" ');
      h.begin(BookEntry(id: 999888777));
      now = now.add(const Duration(seconds: 30));
      h.end();
      expect(h.month('Rossi').seconds, 5400);
      expect(h.month('Rossi').amount(40), 60);
      expect((h.month().sessions, h.month('').seconds), (2, 30));
      expect(h.select(since: DateTime(2027)), isEmpty);
      h.renameCompany('Rossi', 'Rossi SRL');
      await h.flush();

      final again = open();
      await again.load();
      expect(again.records.map((r) => r.id), [999888777, 111222333]);
      expect(again.records.last.note, 'Stampante; "fermo"');
      expect(again.records.last.company, 'Rossi SRL');
      again.remove(again.records.first);
      await again.flush();
      expect(
        jsonDecode(await File('${dir.path}/registro.json').readAsString()),
        hasLength(1),
      );
      h.dispose();
      again.dispose();
      await h.flush();
      await again.flush();
    });

    test('il rapporto si apre in Excel e non esegue formule', () {
      final text = SessionHistory.csv(
        [
          SessionRecord(
            id: 111222333,
            start: DateTime(2026, 12, 3, 8, 5),
            name: '=HYPERLINK("x")',
            company: 'Rossi; Figli',
            seconds: 5400,
            note: 'riga 1\nriga 2',
          ),
        ],
        ['Data', 'Ora'],
        rate: (_) => 40.5,
      );
      expect(text.startsWith('\uFEFFData;Ora\r\n'), isTrue);
      expect(
        text.split('\r\n')[1],
        '2026-12-03;08:05;"Rossi; Figli";;"\'=HYPERLINK(""x"")";111 222 333;'
        '01:30:00;60,75;"riga 1\nriga 2"',
      );
    });

    test(
      'due finestre scrivono nello stesso registro senza perdere nulla',
      () async {
        final a = open(), b = open();
        await a.load();
        await b.load();
        a.begin(cassa);
        await a.flush();
        now = now.add(const Duration(seconds: 1));
        b.begin(BookEntry(id: 999888777, name: 'Server'));
        now = now.add(const Duration(minutes: 5));
        a.end();
        await a.flush();
        await b.flush();
        b.end();
        await b.flush();
        await a.refresh();
        expect(a.records.map((r) => (r.name, r.seconds)), [
          ('Server', 300),
          ('Cassa', 301),
        ]);
        expect(b.records.length, 2);
        a.dispose();
        b.dispose();
        await a.flush();
        await b.flush();
      },
    );

    test(
      'una sessione cominciata prima di leggere il file resta una sola',
      () async {
        final first = open();
        await first.load();
        first.begin(cassa);
        now = now.add(const Duration(minutes: 1));
        first.end();
        await first.flush();
        final h = open();
        h.begin(BookEntry(id: 999888777));
        await h.flush();
        await h.load();
        expect(h.records.length, 2);
        h.dispose();
        first.dispose();
        await h.flush();
        await first.flush();
      },
    );
  });

  group('codici a tempo', () {
    final secret = Uint8List.fromList(utf8.encode('12345678901234567890'));

    test('uguali a quelli dello standard RFC 6238', () {
      const expected = {
        59: '287082',
        1111111109: '081804',
        1111111111: '050471',
        1234567890: '005924',
        2000000000: '279037',
        20000000000: '353130',
      };
      expected.forEach((time, code) {
        final at = DateTime.fromMillisecondsSinceEpoch(time * 1000);
        expect(Totp.code(secret, Totp.stepAt(at)), code);
      });
      expect(Totp.base32(secret), 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
      expect(Totp.newSecret(), isNot(Totp.newSecret()));
    });

    test('un codice vale una volta, gli errori fermano i tentativi', () {
      var now = DateTime(2026, 12, 26, 10);
      final guard = TotpGuard(clock: () => now);
      String code([int shift = 0]) =>
          Totp.code(secret, Totp.stepAt(now) + shift);
      expect(guard.check(secret, code(-2)), isFalse);
      expect(guard.check(secret, code(-1)), isTrue);
      expect(guard.check(secret, code(-1)), isFalse, reason: 'già usato');
      final spaced = '${code().substring(0, 3)} ${code().substring(3)}';
      expect(guard.check(secret, spaced), isTrue);
      now = now.add(const Duration(minutes: 1));
      final wrong = code() == '000000' ? '000001' : '000000';
      for (var i = 0; i < TotpGuard.maxErrors; i++) {
        expect(guard.check(secret, wrong), isFalse);
      }
      expect(guard.locked, isTrue);
      expect(guard.check(secret, code()), isFalse, reason: 'in pausa');
      now = now.add(TotpGuard.pause);
      expect(guard.locked, isFalse);
      expect(guard.check(secret, code()), isTrue);
    });

    test('il codice QR è quello che produce un altro programma', () {
      // Confrontato modulo per modulo con qrcode-terminal su 21 testi, dalla
      // versione 1 alla 10; qui resta l'impronta di uno.
      final qr = QrCode.encode(Totp.uri(secret, 'UFFICIO'))!;
      expect(qr.size, 41);
      final bits = [
        for (var y = 0; y < qr.size; y++)
          for (var x = 0; x < qr.size; x++) qr.isDark(x, y) ? '1' : '0',
      ].join();
      expect('${sha256.convert(utf8.encode(bits))}', qrReference);
      expect(QrCode.encode('x' * 213)!.size, 57);
      expect(QrCode.encode('x' * 214), isNull);
    });

    test('password nuove: diverse e senza caratteri che si confondono', () {
      final made = {for (var i = 0; i < 200; i++) randomPassword()};
      expect(made.length, 200);
      expect(
        made.every((p) => RegExp(r'^[a-hjkmnp-z2-9]{8}$').hasMatch(p)),
        isTrue,
      );
    });
  });

  testWidgets(
    'riconnessione: insiste, si ferma se riesce e dopo il tempo massimo',
    (tester) async {
      final r = Reconnector(clock: tester.binding.clock.now);
      var tries = 0;
      Future<void> attempt() async => tries++;
      r.start(id: 111222333, why: ReconnectReason.dropped, attempt: attempt);
      await tester.pump(const Duration(milliseconds: 1100));
      expect((r.active, tries), (true, 1));
      await tester.pump(const Duration(seconds: 8));
      expect(tries, 3);
      r.stop();
      await tester.pump(const Duration(minutes: 1));
      expect((r.active, tries), (false, 3));

      tries = 0;
      r.start(id: 111222333, why: ReconnectReason.restart, attempt: attempt);
      await tester.pump(const Duration(seconds: 24));
      expect(tries, 0, reason: 'un riavvio dura almeno mezzo minuto');
      await tester.pump(const Duration(minutes: 9));
      expect(r.active, isTrue);
      await tester.pump(const Duration(minutes: 2));
      expect(r.active, isFalse);

      // Aperta verso un PC ancora spento: si insiste. Respinti: tre volte.
      r.start(id: 111222333, why: ReconnectReason.dropped, attempt: attempt);
      for (var i = 0; i < 5; i++) {
        r.unanswered('timeout');
      }
      r.unanswered('assente');
      r.unanswered('assente');
      expect(r.active, isTrue);
      r.unanswered('assente');
      expect(r.active, isFalse);
      r.start(id: 111222333, why: ReconnectReason.dropped, attempt: attempt);
      r.unanswered('assente');
      expect(r.active, isTrue, reason: 'il conto riparte');
      r.unanswered('locale');
      expect(r.active, isFalse, reason: "l'utente ha chiuso");
      r.dispose();
    },
  );

  group('chi è acceso', () {
    test('richiesta e risposta come le scrive il server', () {
      final token = Uint8List.fromList(List.generate(16, (i) => i));
      final req = RvProtocol.encodePresenceReq(
        sourceId: 123456789,
        token16: token,
        ids: [111222333, 444555666],
      );
      expect(req.length, 33);
      expect(req.sublist(0, 4), [0x52, 0x56, RvProtocol.version, 0x14]);
      expect(req.sublist(8, 24), token);
      expect(req[24], 2);
      expect(ByteData.sublistView(req).getUint32(29), 444555666);

      final ack = Uint8List(15)
        ..setAll(0, [0x52, 0x56, RvProtocol.version, 0x15, 2]);
      ByteData.sublistView(ack)
        ..setUint32(5, 111222333)
        ..setUint8(9, 1)
        ..setUint32(10, 444555666)
        ..setUint8(14, 2);
      final packet = RvProtocol.parse(ack);
      expect((packet! as PresenceAckPacket).states, {
        111222333: 1,
        444555666: 2,
      });
      expect(RvProtocol.parse(ack.sublist(0, 14)), isNull);
      expect(RvProtocol.parse(ack.sublist(0, 4)), isNull);
    });

    test('senza risposte non si mostra niente', () {
      final board = PresenceBoard();
      var changes = 0;
      board.addListener(() => changes++);
      expect((board.supported, board.of(1)), (false, Presence.unknown));
      board.apply({1: 1, 2: 0, 3: 2});
      board.apply({1: 1});
      expect(changes, 1, reason: 'niente ridisegni se nulla cambia');
      expect(board.online([1, 2, 3, 4]), 2);
      board.clear();
      expect((board.supported, board.of(1)), (false, Presence.unknown));
    });
  });

  test('regole sui dispositivi: bloccati e solo ammessi', () {
    final r = DeviceRules();
    expect(r.accepts(5), isTrue);
    r.block(5, true);
    expect(r.accepts(5), isFalse);
    r.allow(5, true);
    expect(r.accepts(5), isTrue);
    expect(r.blocked, isEmpty);
    r.onlyAllowed = true;
    expect((r.accepts(5), r.accepts(6)), (true, false));
    final again = DeviceRules.fromJson(jsonDecode(jsonEncode(r.toJson())));
    expect((again.accepts(5), again.accepts(6)), (true, false));
    expect(DeviceRules.fromJson('rotto').accepts(6), isTrue);
  });

  test(
    'due finestre che salvano nello stesso istante non perdono nulla',
    () async {
      Future<File> file(String name) async => File('${dir.path}/$name.json');
      final books = [for (var i = 0; i < 2; i++) AddressBook(() => file('r'))];
      final notes = [for (var i = 0; i < 2; i++) SavedScripts(() => file('c'))];
      final logs = [
        for (var i = 0; i < 2; i++) SessionHistory(() => file('s')),
      ];
      for (final b in books) {
        await b.load();
      }
      final base = DateTime(2026, 12, 1);
      for (var n = 0; n < 15; n++) {
        for (var w = 0; w < 2; w++) {
          books[w].merge({
            'entries': [
              {'id': 100000000 + n * 2 + w, 'name': 'PC $w $n'},
            ],
          });
          notes[w].put('Comando $w $n', 'dir');
          logs[w].records.insert(
            0,
            SessionRecord(
              id: 100000000 + w,
              start: base.add(Duration(minutes: n)),
            ),
          );
          logs[w].setNote(logs[w].records.first, 'nota $w $n');
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      for (var w = 0; w < 2; w++) {
        await books[w].save();
        await notes[w].flush();
        await logs[w].flush();
      }
      final book = AddressBook(() => file('r'));
      final scripts = SavedScripts(() => file('c'));
      final log = SessionHistory(() => file('s'));
      await book.load();
      await scripts.load();
      await log.load();
      expect(book.entries.length, 30);
      expect(scripts.items.length, 30);
      expect(log.records.length, 30);
      expect(log.records.every((r) => r.note.isNotEmpty), isTrue);
    },
  );

  test('comandi salvati: si aggiungono, si cambiano e restano', () async {
    Future<File> file() async => File('${dir.path}/comandi.json');
    final s = SavedScripts(file);
    s.put(' Spazio ', 'Get-PSDrive C');
    s.put('', 'niente');
    s.put('Rete', 'ipconfig');
    s.put('Rete', 'ipconfig /all', old: s.items.last);
    s.remove(s.items.first);
    await s.flush();
    final again = SavedScripts(file);
    await again.load();
    expect(
      (again.items.single.name, again.items.single.command),
      ('Rete', 'ipconfig /all'),
    );
  });

  group('lavagna', () {
    testWidgets(
      'i punti partono a gruppi e nessuno si perde se la coda è piena',
      (tester) async {
        final sent = <Map<String, dynamic>>[];
        var full = false;
        final pen = WhiteboardPen((m) {
          if (full) return false;
          sent.add(m);
          return true;
        });
        pen.moveTo(1, 1);
        expect(sent, isEmpty, reason: 'senza penna premuta non si disegna');
        pen.begin(10, 10);
        for (var i = 1; i <= 20; i++) {
          pen.moveTo(10 + i, 10);
        }
        pen.moveTo(30, 10);
        expect(sent.length, 1);
        await tester.pump(const Duration(milliseconds: 30));
        expect(sent.length, 2);
        full = true;
        pen.moveTo(40, 40);
        pen.end();
        await tester.pump(const Duration(milliseconds: 100));
        full = false;
        await tester.pump(const Duration(milliseconds: 100));
        final all = [for (final m in sent) ...m['p'] as List<int>];
        expect(all.length, 44);
        expect(all.sublist(42), [40, 40]);
        expect({for (final m in sent) m['s']}, {1});
        pen.begin(5, 5);
        expect(sent.last['s'], 2);
        pen.clear();
        expect(sent.last['clear'], isTrue);
        pen.dispose();
      },
    );

    test('un tratto rovinato si scarta, uno fuori misura si limita', () {
      WhiteboardStroke? parse(Object? p) =>
          WhiteboardStroke.parse({'k': 'draw', 's': 1, 'p': p, 'w': 900});
      expect(parse([1, 2, 3]), isNull);
      expect(parse(['a', 2]), isNull);
      expect(parse(List.filled(9000, 1)), isNull);
      expect(parse(null), isNull);
      final ok = parse([-5, 70000])!;
      expect(ok.points, [0, 65535]);
      expect(ok.width, 40);
    });
  });

  group('strumenti fra due dispositivi', () {
    late Wire wire;
    late HostPermissions permissions;
    late RemoteTools host, controller;
    final seen = <Object?>[];
    setUp(() async {
      seen.clear();
      wire = Wire();
      permissions = HostPermissions();
      host = RemoteTools(
        link: wire.host.link,
        files: const DiskFiles(),
        permissions: () => permissions,
        onCommand: (name, args) async {
          seen.add('$name ${args['pid'] ?? ''}'.trim());
          return null;
        },
        onSystem: (q) async =>
            q == 'info' ? {'load': 12, 'computer': 'PC'} : null,
        onDraw: (s) => seen.add(s?.points ?? 'pulito'),
        onCode: (c) => seen.add('codice $c'),
      );
      controller = RemoteTools(
        link: wire.controller.link,
        files: const DiskFiles(),
        permissions: () => HostPermissions(files: false, commands: false),
      );
      wire.controller.link.start();
      await until(() => wire.controller.link.secure);
    });
    tearDown(() async {
      host.dispose();
      controller.dispose();
      await wire.close();
    });

    test('stato del PC, solo se i comandi sono permessi', () async {
      expect((await controller.system('info'))['load'], 12);
      expect(await controller.system('altro'), {'err': 'refused'});
      permissions.commands = false;
      expect(await controller.system('info'), {'err': 'refused'});
      expect(
        await controller.command(RemoteCommand.endTask, {'pid': 5}),
        'refused',
      );
      permissions.commands = true;
      expect(
        await controller.command(RemoteCommand.endTask, {'pid': 5}),
        isNull,
      );
      expect(seen, ['endtask 5']);
    });

    test(
      'codice di verifica e lavagna arrivano solo a chi è controllato',
      () async {
        host.askCode(true);
        await until(() => controller.codeNeeded);
        controller.sendCode('123 456');
        await until(() => seen.isNotEmpty);
        expect(seen.single, 'codice 123456');
        host.askCode(true, wrong: true);
        await until(() => controller.codeWrong);
        host.askCode(false);
        await until(() => !controller.codeNeeded);
        expect(controller.codeWrong, isFalse);

        seen.clear();
        controller.pen
          ..begin(100, 200)
          ..end()
          ..clear();
        await until(() => seen.length == 2);
        expect(seen, [
          [100, 200],
          'pulito',
        ]);
        // Al contrario non succede niente.
        host.pen.begin(1, 1);
        host.sendCode('999999');
        controller.askCode(true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect((seen.length, host.codeNeeded), (2, false));
      },
    );

    test('un riavvio accettato si ricorda, se annullato no', () async {
      host.sendInfo(
        RemoteInfo(
          permissions: permissions,
          caps: const {RemoteCaps.system, RemoteCaps.draw},
          autostart: true,
        ),
      );
      await until(() => controller.remote != null);
      expect(controller.remote!.caps, {'sys', 'draw'});
      expect(controller.remote!.autostart, isTrue);
      expect(controller.restartAccepted, isFalse);
      await controller.command(RemoteCommand.restart);
      expect(controller.restartAccepted, isTrue);
      await controller.command(RemoteCommand.cancelShutdown);
      expect(controller.restartAccepted, isFalse);
    });
  });
}
