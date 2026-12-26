import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/session/address_book.dart';
import 'package:pc_host_app/session/file_transfer.dart';
import 'package:pc_host_app/session/remote_tools.dart';

import 'support/wire.dart';

class Pair {
  Pair({HostPermissions? permissions, bool Function()? trusted})
    : permissions = permissions ?? HostPermissions() {
    host = RemoteTools(
      link: wire.host.link,
      files: const DiskFiles(),
      permissions: () => this.permissions,
      trusted: trusted,
      onCommand: (name, args) async {
        commands.add('$name ${args['name'] ?? ''}'.trim());
        return name == 'guasto' ? 'io' : null;
      },
    );
    controller = RemoteTools(
      link: wire.controller.link,
      files: const DiskFiles(),
      permissions: () => HostPermissions(files: false, commands: false),
    );
    wire.controller.link.start();
  }

  final Wire wire = Wire();
  final HostPermissions permissions;
  final List<String> commands = [];
  late final RemoteTools host, controller;

  Future<void> ready() => until(() => wire.controller.link.secure);

  Future<void> close() async {
    host.dispose();
    controller.dispose();
    await wire.close();
  }
}

void main() {
  test('chat, informazioni e messaggi non letti', () async {
    final p = Pair();
    await p.ready();
    expect(p.controller.sendChat('  Buongiorno, è tutto pronto? 👋 '), isTrue);
    expect(p.host.sendChat('Sì'), isTrue);
    p.host.sendInfo(
      RemoteInfo(
        name: 'UFFICIO-3',
        os: 'Windows',
        permissions: HostPermissions(terminal: true),
        macs: const ['AA:BB:CC:DD:EE:FF'],
        monitors: const [RemoteMonitor(r'\\.\DISPLAY1', 1920, 1080, true)],
        inputBlocked: true,
      ),
    );
    await until(() => p.controller.remote != null && p.host.chat.length == 2);
    expect(p.host.chat.any((m) => !m.mine && m.text == 'Buongiorno, è tutto pronto? 👋'), isTrue);
    expect(p.host.unread, 1);
    p.host.markRead();
    expect(p.host.unread, 0);
    final info = p.controller.remote!;
    expect(info.name, 'UFFICIO-3');
    expect(info.permissions.terminal, isTrue);
    expect(info.permissions.tunnel, isFalse);
    expect(info.monitors.single.width, 1920);
    expect(info.inputBlocked, isTrue);
    await p.close();
  });

  test('comandi: solo verso chi è controllato e solo se permessi', () async {
    final p = Pair();
    await p.ready();
    expect(await p.controller.command('lock'), isNull);
    expect(await p.controller.command('guasto'), 'io');
    // Lo schermo privato è spento finché il proprietario non lo permette.
    expect(await p.controller.command('privacy', {'hide': true}), 'refused');
    p.permissions.commands = false;
    expect(await p.controller.command('restart'), 'refused');
    expect(await p.controller.command('monitor', {'name': 'x'}), isNull);
    expect(p.commands, ['lock', 'guasto', 'monitor x']);
    // Al contrario non succede nulla.
    p.host.link.sendJson({'k': 'cmd', 'id': 9, 'c': 'shutdown'});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(p.commands.length, 3);
    await p.close();
  });

  test('terminale: rifiutato se spento, funziona se acceso', () async {
    final p = Pair();
    await p.ready();
    p.controller.terminal.start();
    await until(() => !p.controller.terminal.open);
    expect(p.controller.terminal.error, 'refused');

    p.permissions.terminal = true;
    p.controller.terminal.start();
    p.controller.terminal.send(r'"somma " + (20+22) + " perché"');
    await until(
      () => p.controller.terminal.output.contains('somma 42 perché'),
      30,
    );
    // Tolto il permesso, la riga di comando si chiude da sola.
    p.permissions.terminal = false;
    p.controller.terminal.send('echo ancora');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(p.controller.terminal.output.contains('ancora'), isFalse);
    await p.close();
  }, skip: !Platform.isWindows);

  test('terminale e porte chiusi finché chi si collega non è fidato', () async {
    var trusted = false;
    final p = Pair(
      permissions: HostPermissions(terminal: true, tunnel: true),
      trusted: () => trusted,
    );
    await p.ready();
    p.controller.terminal.start();
    await until(() => !p.controller.terminal.open);
    expect(p.controller.terminal.error, 'refused');
    trusted = true;
    p.controller.terminal.start();
    await until(() => p.controller.terminal.output.isNotEmpty, 30);
    p.controller.terminal.stop();
    await p.close();
  }, skip: !Platform.isWindows);

  test('porte: dati identici nei due versi, solo se permesse', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    // Un servizio che rimanda indietro tutto.
    server.listen((s) => s.listen(s.add, onDone: s.close, onError: (_) {}));
    final p = Pair();
    await p.ready();
    final tunnel = await p.controller.tunnels.openLocal(0, '127.0.0.1', server.port);

    final refused = await Socket.connect('127.0.0.1', tunnel.localPort);
    await refused.drain<void>().catchError((_) {});
    await until(() => tunnel.error == 'refused');
    refused.destroy();

    p.permissions.tunnel = true;
    final data = Uint8List.fromList([
      for (var i = 0; i < 700000; i++) (i * 31 + i ~/ 256) & 0xFF,
    ]);
    final socket = await Socket.connect('127.0.0.1', tunnel.localPort);
    final back = BytesBuilder();
    final done = socket.listen(back.add).asFuture<void>();
    socket.add(data);
    await until(() => back.length == data.length, 20);
    expect(back.takeBytes(), data);
    await socket.close();
    await done;
    await until(() => tunnel.connections == 0);
    p.controller.tunnels.close(tunnel);
    await p.close();
    await server.close();
  });

  test('chi controlla riceve un file solo se accetta', () async {
    final dir = await Directory.systemTemp.createTemp('offerta');
    final file = await File('${dir.path}/preventivo.txt').writeAsString('ok');
    final p = Pair();
    await p.ready();
    final job = p.host.transfers.uploadPaths([file.path], '');
    await until(() => p.controller.pendingOffer != null);
    expect(p.controller.pendingOffer, 'preventivo.txt');
    p.controller.answerOffer(false);
    await until(() => job.finished);
    expect(job.state, JobState.failed);
    expect(job.error, 'refused');
    // E non può mai essere sfogliato.
    await expectLater(
      p.host.transfers.list(''),
      throwsA(
        isA<TransferException>().having((e) => e.code, 'code', 'unsupported'),
      ),
    );
    await p.close();
    await dir.delete(recursive: true);
  });

  group('rubrica', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('rubrica'));
    tearDown(() => dir.delete(recursive: true));

    // Protezione finta ma verificabile.
    Future<Uint8List?> flip(Uint8List d) async =>
        Uint8List.fromList([for (final b in d) b ^ 0x5A]);

    AddressBook open({bool canProtect = true}) => AddressBook(
      () async => File('${dir.path}/rubrica.json'),
      protect: canProtect ? flip : (_) async => null,
      unprotect: canProtect ? flip : (_) async => null,
    );

    test('aziende, sedi, ricerca, ordine e password mai in chiaro', () async {
      final book = open();
      await book.load();
      expect(book.putCompany(Company('Verdi')), isTrue);
      expect(book.putCompany(Company(' verdi ')), isFalse);
      expect(book.putCompany(Company(' ')), isFalse);
      book.put(
        BookEntry(
          id: 111222333,
          name: 'Cassa',
          company: 'Rossi',
          site: 'Roma',
          tags: const ['cassa'],
          password: 'segretissima',
        ),
      );
      book.put(
        BookEntry(
          id: 444555666,
          name: 'Server',
          company: 'ROSSI',
          site: 'roma',
          notes: 'sala macchine',
          lastConnected: DateTime(2026, 12, 1),
        ),
      );
      book.put(BookEntry(id: 777888999, favorite: true));
      expect(book.companies.map((c) => c.name), ['Rossi', 'Verdi']);
      expect(book.companies.map((c) => c.color).toSet().length, 2);
      expect(book.company('rossi')!.sites.single.name, 'Roma');
      expect(book.find(444555666)!.company, 'Rossi', reason: 'stessa azienda');
      expect(book.search('').map((e) => e.id), [777888999, 444555666, 111222333]);
      expect(book.search('sala roma').single.name, 'Server');
      expect(book.search('111 222').single.name, 'Cassa');
      expect(book.search('', company: 'Rossi').length, 2);
      expect(book.search('', company: '').single.id, 777888999);
      expect(book.search('', favorites: true).single.id, 777888999);
      expect(book.search('', tag: 'cassa').single.name, 'Cassa');

      final renamed = <String>[];
      book.onRenamed = (from, to) => renamed.add('$from>$to');
      final sites = book.company('Rossi')!.sites;
      expect(book.putCompany(Company('Verdi', sites: sites), old: 'Rossi'), isFalse);
      expect(
        book.putCompany(Company('Rossi SRL', rate: 40, sites: sites), old: 'Rossi'),
        isTrue,
      );
      expect(renamed, ['Rossi>Rossi SRL']);
      expect(
        book.putSite('Rossi SRL', CompanySite('Roma Centro', address: 'Via 1'), old: 'Roma'),
        isTrue,
      );
      book.move(book.find(777888999)!, 'Verdi', 'Milano');
      expect(await book.save(), isTrue);
      final raw = await File('${dir.path}/rubrica.json').readAsString();
      expect(raw.contains('segretissima'), isFalse);

      final again = open();
      await again.load();
      final cassa = again.find(111222333)!;
      expect(cassa.password, 'segretissima');
      expect((cassa.company, cassa.site), ('Rossi SRL', 'Roma Centro'));
      expect(cassa.tags, ['cassa']);
      expect(again.company('Rossi SRL')!.rate, 40);
      expect(again.company('Rossi SRL')!.sites.single.address, 'Via 1');
      expect(again.company('Verdi')!.sites.single.name, 'Milano');
      again.removeSite('Rossi SRL', 'Roma Centro');
      expect((cassa.company, cassa.site), ('Rossi SRL', ''));
      again.removeCompany('Rossi SRL');
      expect(again.search('', company: '').length, 2);
      expect(again.companies.single.name, 'Verdi');
      await again.save();
    });

    test('la rubrica della versione 2.3.0 diventa aziende', () async {
      await File('${dir.path}/rubrica.json').writeAsString(
        jsonEncode({
          'v': 1,
          'sites': ['Milano', 'Vuota'],
          'entries': [
            {'id': 111222333, 'name': 'Cassa', 'site': 'Milano'},
            {'id': 444555666, 'site': ''},
          ],
          'secrets': {
            '111222333': base64Encode((await flip(utf8.encode('vecchia')))!),
          },
        }),
      );
      final book = open();
      await book.load();
      expect(book.companies.map((c) => c.name), ['Milano', 'Vuota']);
      final e = book.find(111222333)!;
      expect((e.company, e.site, e.password), ('Milano', '', 'vecchia'));
      expect(book.find(444555666)!.company, '');
    });

    test('due finestre aperte insieme non si cancellano le modifiche', () async {
      final a = open(), b = open();
      await a.load();
      a.put(BookEntry(id: 111222333, name: 'Cassa', company: 'Rossi', password: 'uno'));
      a.put(BookEntry(id: 444555666, name: 'Server'));
      await a.save();
      await b.load();
      // Ognuna cambia una cosa diversa, senza sapere dell'altra.
      a.put(BookEntry(id: 777888999, name: 'Nuovo', company: 'Bianchi', password: 'tre'));
      a.remove(444555666);
      await a.save();
      b.find(111222333)!.password = 'due';
      b.put(b.find(111222333)!..notes = 'nota');
      await b.save();
      await a.refresh();
      for (final book in [a, b]) {
        expect(book.entries.map((e) => e.name).toSet(), {'Cassa', 'Nuovo'});
        expect(book.find(777888999)!.password, 'tre');
        final cassa = book.find(111222333)!;
        expect((cassa.password, cassa.notes), ('due', 'nota'));
        expect(book.companies.map((c) => c.name), ['Bianchi', 'Rossi']);
      }
      final again = open();
      await again.load();
      expect(again.find(111222333)!.password, 'due');
      expect(again.entries.length, 2);
      expect(
        dir.listSync().where((f) => f.path.endsWith('.tmp')),
        isEmpty,
      );
    });

    test('etichette scritte a mano', () {
      expect(BookEntry.parseTags(' #Cassa, cassa ; POS,, ${'x' * 30}'), ['Cassa', 'POS']);
      expect(BookEntry.parseTags(List.generate(12, (i) => 't$i').join(',')).length, 8);
      expect(Company('Studio Legale Bianchi').initials, 'SL');
      expect(Company('àncora').initials, 'À');
    });

    test('senza protezione la password non si salva e lo si sa', () async {
      final book = open(canProtect: false);
      await book.load();
      book.put(BookEntry(id: 111222333, password: 'segretissima'));
      expect(await book.save(), isFalse);
      final raw = await File('${dir.path}/rubrica.json').readAsString();
      expect(raw.contains('segretissima'), isFalse);
    });

    test('esporta e importa senza password e senza perdere le note', () async {
      final book = open();
      await book.load();
      book.put(BookEntry(id: 111222333, name: 'Cassa', company: 'Rossi', site: 'Roma', password: 'x1y2z3'));
      book.put(BookEntry(id: 444555666, company: 'Verdi'));
      final one = jsonDecode(book.export(company: 'Verdi')) as Map;
      expect((one['entries'] as List).single['id'], 444555666);
      expect((one['companies'] as List).single['name'], 'Verdi');
      final text = book.export();
      expect(text.contains('x1y2z3'), isFalse);
      final other = AddressBook(() async => File('${dir.path}/altra.json'));
      await other.load();
      other.put(BookEntry(id: 111222333, notes: 'mie note'));
      expect(other.import('niente'), isNull);
      expect(other.import('{"entries":[{"id":5},{"id":"x"},{"id":999888777}]}'), 1);
      expect(other.import(text), 1);
      expect(other.find(111222333)!.company, 'Rossi');
      expect(other.company('Rossi')!.sites.single.name, 'Roma');
      expect(other.find(111222333)!.name, 'Cassa');
      expect(other.find(111222333)!.notes, 'mie note');
      await other.save();
    });

    test('file rovinato: se ne tiene una copia e si riparte', () async {
      await File('${dir.path}/rubrica.json').writeAsString('{rotto');
      final book = open();
      await book.load();
      expect(book.entries, isEmpty);
      expect(await File('${dir.path}/rubrica.json.rotta').readAsString(), '{rotto');
    });

    test('pacchetto per accendere un PC', () {
      final mac = parseMac('aa-bb-cc-dd-ee-0f')!;
      final packet = wakePacket(mac);
      expect(packet.length, 102);
      expect(packet.take(6), everyElement(0xFF));
      expect(packet.sublist(96), mac);
      expect(parseMac('aa:bb'), isNull);
      expect(jsonEncode(mac), '[170,187,204,221,238,15]');
    });
  });
}
