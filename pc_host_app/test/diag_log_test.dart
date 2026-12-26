import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/services/diag_log.dart';

void main() {
  test('il log arriva tutto su disco, in ordine, senza bloccare chi scrive',
      () async {
    final dir = await Directory.systemTemp.createTemp('diaglog');
    final log = DiagLogWriter('prova', directory: dir.path);
    for (var i = 0; i < 500; i++) {
      log.add('riga $i');
    }
    // Nessuna attesa finora: il file può anche non esistere ancora.
    await log.flush();
    log.add('ultima');
    await log.flush();
    final lines = await File('${dir.path}\\prova.log').readAsLines();
    expect(lines.length, 501);
    for (var i = 0; i < 500; i++) {
      expect(lines[i], endsWith(' riga $i'));
    }
    expect(lines.last, endsWith(' ultima'));
    await dir.delete(recursive: true);
  });

  test('oltre 2 MB si riparte da un file nuovo e si tiene il precedente',
      () async {
    final dir = await Directory.systemTemp.createTemp('diaglog');
    await File('${dir.path}\\prova.log').writeAsString('x' * (2 << 20) + 'yz');
    final log = DiagLogWriter('prova', directory: dir.path)..add('nuova');
    await log.flush();
    expect(
      await File('${dir.path}\\prova.log').readAsString(),
      endsWith('nuova\n'),
    );
    expect(await File('${dir.path}\\prova.old.log').length(), (2 << 20) + 2);
    await dir.delete(recursive: true);
  });
}
