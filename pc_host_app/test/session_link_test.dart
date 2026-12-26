import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/session/file_transfer.dart';
import 'package:pc_host_app/session/session_link.dart';

import 'support/wire.dart' hide contains;
import 'support/wire.dart' as net show contains;

void main() {
  group('collegamento cifrato', () {
    test('si apre in un giro e nulla passa in chiaro', () async {
      const secret = [0x23, 9, 8, 7, 6, 5, 4, 3, 2, 1, 99, 98, 97];
      var leaked = false;
      final wire = Wire(
        loss: 0.1,
        tamper: (d, _) {
          if (net.contains(d, secret)) leaked = true;
          return d;
        },
      );
      wire.controller.link.start();
      wire.controller.send([0x22, 1, 0, 0, 0, 0]);
      await until(() => wire.host.received.length == 1);
      expect(wire.host.link.secure, isTrue);
      await until(() => wire.controller.link.secure);
      expect(wire.host.link.verified, isTrue);
      expect(wire.controller.link.verified, isTrue);
      expect(wire.host.link.safetyCode, wire.controller.link.safetyCode);
      for (var i = 0; i < 50; i++) {
        wire.controller.send([...secret, i]);
        wire.host.send([...secret, i]);
      }
      expect(wire.controller.link.sendJson({'k': 'chat', 't': 'ciao è 👋'}), isTrue);
      await until(
        () =>
            wire.host.received.length == 51 &&
            wire.controller.received.length == 50 &&
            wire.host.json.length == 1,
      );
      expect(wire.host.received.last, [...secret, 49]);
      expect(wire.host.json.single['t'], 'ciao è 👋');
      expect(leaked, isFalse);
      expect(wire.host.errors, isEmpty);
      await wire.close();
    });

    test('password diversa: nessun messaggio passa', () async {
      final wire = Wire(controllerPassword: 'sbagliata');
      wire.controller.link.start();
      await until(() => wire.controller.link.secure);
      wire.controller.send([0x21, 1]);
      await until(() => wire.host.errors.isNotEmpty);
      expect(wire.host.received, isEmpty);
      await wire.close();
    });

    test('host senza password: cifrato ma non verificato', () async {
      final wire = Wire(hostPassword: '', controllerPassword: 'vecchia');
      wire.controller.link.start();
      await until(() => wire.controller.link.secure);
      wire.controller.send([0x21, 1]);
      await until(() => wire.host.received.length == 1);
      expect(wire.controller.link.verified, isFalse);
      expect(wire.host.link.verified, isFalse);
      await wire.close();
    });

    test('versione vecchia: resta tutto come prima', () async {
      final wire = Wire();
      // Controller vecchio: nessuna presentazione.
      wire.controller.main.send(Uint8List.fromList([0x22, 1, 0, 0, 0, 0]));
      await until(() => wire.host.received.length == 1);
      expect(wire.host.link.state, LinkState.waiting);
      expect(wire.host.link.sendJson({'k': 'x'}), isFalse);
      // Host vecchio: arriva il video senza risposta alla presentazione.
      wire.host.main.send(Uint8List.fromList([0x20, 1, 2, 3]));
      await until(() => wire.controller.received.length == 1);
      expect(wire.controller.link.state, LinkState.legacy);
      await wire.close();
    });

    test('in chiaro dopo la cifratura: scartato; JSON in chiaro: mai', () async {
      final wire = Wire();
      wire.controller.main.send(SessionLink.encodeJson({'k': 'cmd'}));
      wire.controller.link.start();
      await until(() => wire.controller.link.secure);
      wire.controller.send([0x21, 1]);
      wire.controller.main.send(Uint8List.fromList([0x21, 66]));
      wire.controller.send([0x21, 2]);
      await until(() => wire.host.received.length >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(wire.host.received, [
        [0x21, 1],
        [0x21, 2],
      ]);
      expect(wire.host.json, isEmpty);
      await wire.close();
    });
  });

  group('file', () {
    late Directory temp, remote, local;
    late Wire wire;
    late FileTransferService host, client;
    var allowed = true;
    final offers = <String?>[];

    Future<void> open({double loss = 0, int delayMs = 2}) async {
      wire = Wire(loss: loss, delayMs: delayMs);
      wire.controller.link.start();
      await until(() => wire.controller.link.secure);
      Future<bool> ask({String? offer}) async {
        offers.add(offer);
        return allowed;
      }

      host = FileTransferService(
        link: wire.host.link,
        files: DiskFiles(
          trash: (p) async {
            await File(p).delete();
            return true;
          },
        ),
        authorize: ask,
        serve: true,
      );
      client = FileTransferService(
        link: wire.controller.link,
        files: const DiskFiles(),
        authorize: ask,
        serve: false,
      );
      wire.host.link.onBulk = host.handle;
      wire.controller.link.onBulk = client.handle;
    }

    setUp(() {
      allowed = true;
      offers.clear();
      temp = Directory.systemTemp.createTempSync('ir_files_');
      remote = Directory('${temp.path}\\remoto')..createSync();
      local = Directory('${temp.path}\\locale')..createSync();
    });
    tearDown(() async {
      host.dispose();
      client.dispose();
      await wire.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      temp.deleteSync(recursive: true);
    });

    Uint8List bytes(int n, int seed) {
      final rng = Random(seed);
      return Uint8List.fromList(List.generate(n, (_) => rng.nextInt(256)));
    }

    test('sfoglia, crea, rinomina, elimina', () async {
      await open();
      for (var i = 0; i < 900; i++) {
        File('${remote.path}\\f$i.txt').writeAsStringSync('$i');
      }
      Directory('${remote.path}\\cartella').createSync();
      final listing = await client.list(remote.path);
      expect(listing.entries.length, 901);
      expect(listing.entries.first.name, 'cartella');
      expect(listing.parent, temp.path);
      final roots = await client.list('');
      expect(roots.entries.any((e) => e.kind == FsKind.drive), isTrue);
      await client.makeFolder(remote.path, 'nuova');
      expect(Directory('${remote.path}\\nuova').existsSync(), isTrue);
      await client.rename('${remote.path}\\f1.txt', 'uno.txt');
      expect(File('${remote.path}\\uno.txt').readAsStringSync(), '1');
      await expectLater(
        client.rename('${remote.path}\\f2.txt', 'uno.txt'),
        throwsA(isA<TransferException>().having((e) => e.code, 'code', 'exists')),
      );
      await expectLater(
        client.rename('${remote.path}\\f2.txt', '..\\fuori.txt'),
        throwsA(isA<TransferException>().having((e) => e.code, 'code', 'name')),
      );
      await client.remove('${remote.path}\\f3.txt');
      expect(File('${remote.path}\\f3.txt').existsSync(), isFalse);
      await expectLater(
        client.list('${temp.path}\\manca'),
        throwsA(isA<TransferException>().having((e) => e.code, 'code', 'notfound')),
      );
    });

    test('scarica una cartella con perdite di rete, file identici', () async {
      await open(loss: 0.03, delayMs: 8);
      final src = Directory('${remote.path}\\foto\\sotto')..createSync(recursive: true);
      final big = bytes(3 * 1024 * 1024 + 17, 1);
      File('${remote.path}\\foto\\grande.bin').writeAsBytesSync(big);
      File('${src.path}\\vuoto.txt').createSync();
      for (var i = 0; i < 12; i++) {
        File('${src.path}\\p$i.bin').writeAsBytesSync(bytes(1000 * i + 1, i));
      }
      final job = client.download(['${remote.path}\\foto'], local.path);
      await until(() => job.finished, 60);
      expect(job.state, JobState.done, reason: '${job.error}');
      expect(job.filesDone, 14);
      expect(job.bytesDone, job.bytesTotal);
      expect(File('${local.path}\\foto\\grande.bin').readAsBytesSync(), big);
      expect(File('${local.path}\\foto\\sotto\\vuoto.txt').lengthSync(), 0);
      expect(
        File('${local.path}\\foto\\sotto\\p11.bin').readAsBytesSync(),
        bytes(11001, 11),
      );
      expect(
        File('${local.path}\\foto\\grande.bin').lastModifiedSync(),
        File('${remote.path}\\foto\\grande.bin').lastModifiedSync(),
      );
      expect(
        local.listSync(recursive: true).where((f) => f.path.endsWith('.irpart')),
        isEmpty,
      );
    });

    test('carica e gestisce i nomi gia presenti', () async {
      await open();
      final data = bytes(200000, 2);
      File('${local.path}\\doc.pdf').writeAsBytesSync(data);
      File('${remote.path}\\doc.pdf').writeAsStringSync('vecchio');
      Future<TransferJob> up(ConflictPolicy p) async {
        final job = client.uploadPaths(['${local.path}\\doc.pdf'], remote.path, policy: p);
        await until(() => job.finished);
        expect(job.state, JobState.done, reason: '${job.error}');
        return job;
      }

      await up(ConflictPolicy.rename);
      expect(File('${remote.path}\\doc.pdf').readAsStringSync(), 'vecchio');
      expect(File('${remote.path}\\doc (1).pdf').readAsBytesSync(), data);
      final skipped = await up(ConflictPolicy.skip);
      expect(skipped.skipped, 1);
      expect(File('${remote.path}\\doc.pdf').readAsStringSync(), 'vecchio');
      await up(ConflictPolicy.overwrite);
      expect(File('${remote.path}\\doc.pdf').readAsBytesSync(), data);
    });

    test('riprende da dove era rimasto', () async {
      await open();
      final data = bytes(6 * 1024 * 1024, 3);
      File('${remote.path}\\film.bin').writeAsBytesSync(data);
      var job = client.download(['${remote.path}\\film.bin'], local.path);
      await until(() => job.bytesDone > 1500000);
      host.dispose();
      client.dispose();
      expect(job.error, 'offline');
      await wire.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final part = local.listSync().single as File;
      final had = part.lengthSync();
      expect(had, greaterThan(1000000));
      await open();
      job = client.download(['${remote.path}\\film.bin'], local.path);
      var first = -1;
      client.addListener(() {
        if (first < 0 && job.bytesDone > 0) first = job.bytesDone;
      });
      await until(() => job.finished, 30);
      expect(job.state, JobState.done, reason: '${job.error}');
      expect(first, greaterThanOrEqualTo(had));
      expect(File('${local.path}\\film.bin').readAsBytesSync(), data);
    });

    test('annulla: si ferma e non lascia pezzi', () async {
      await open();
      File('${remote.path}\\x.bin').writeAsBytesSync(bytes(8 << 20, 4));
      final job = client.download(['${remote.path}\\x.bin'], local.path);
      await until(() => job.bytesDone > 300000);
      client.cancel(job);
      expect(job.state, JobState.cancelled);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(local.listSync(), isEmpty);
    });

    test('permesso negato e percorsi pericolosi', () async {
      await open();
      allowed = false;
      await expectLater(
        client.list(remote.path),
        throwsA(isA<TransferException>().having((e) => e.code, 'code', 'refused')),
      );
      File('${local.path}\\a.txt').writeAsStringSync('a');
      final job = client.uploadPaths(['${local.path}\\a.txt'], remote.path);
      await until(() => job.finished);
      expect(job.error, 'refused');
      expect(remote.listSync(), isEmpty);
      allowed = true;
      // Chi controlla non mostra mai il proprio disco.
      await expectLater(
        host.list(local.path),
        throwsA(isA<TransferException>().having((e) => e.code, 'code', 'unsupported')),
      );
      expect(safeRelativeParts('..\\..\\windows\\x'), isNull);
      expect(safeRelativeParts('a/../../b'), isNull);
      expect(safeRelativeParts('C:\\x.txt'), ['C_', 'x.txt']);
      expect(safeRelativeParts('/etc/passwd'), ['etc', 'passwd']);
      expect(safeRelativeParts('a.txt:nascosto'), ['a.txt_nascosto']);
      expect(safeRelativeParts('CON.txt'), ['_CON.txt']);
      expect(safeRelativeParts('  . '), isNull);
    });
  });

  test('il canale dei file cede il passo quando la rete fa coda', () {
    final pace = BulkPace();
    void step(int delay, {bool busy = true}) => pace.update(
      delayMs: delay,
      lossResends: 0,
      packetsSent: 0,
      busy: busy,
    );
    for (var i = 0; i < 40; i++) {
      step(2);
    }
    expect(pace.bitsPerSecond, BulkPace.maxBits);
    for (var i = 0; i < 10; i++) {
      step(60);
    }
    expect(pace.bitsPerSecond, lessThan(6000000));
    for (var i = 0; i < 100; i++) {
      step(200);
    }
    expect(pace.bitsPerSecond, BulkPace.minBits);
  });
}
