import 'dart:io';

/// Unisce due copie dello stesso archivio partite da [base]: quella di questa
/// finestra e quella che un'altra ha scritto su disco nel frattempo. Vince chi
/// ha cambiato qualcosa; se l'hanno fatto entrambe, questa finestra.
Map<K, String> mergeCopies<K>(
  Map<K, String> base,
  Map<K, String> mine,
  Map<K, String> theirs,
) {
  final out = <K, String>{};
  for (final key in {...mine.keys, ...theirs.keys}) {
    final here = mine[key];
    final value = here == base[key] ? theirs[key] : here;
    if (value != null) out[key] = value;
  }
  return out;
}

/// Esegue [body] mentre nessun'altra finestra legge o scrive [file]: senza,
/// due salvataggi nello stesso istante si cancellerebbero a vicenda.
Future<T> exclusively<T>(File file, Future<T> Function() body) async {
  RandomAccessFile? lock;
  try {
    await file.parent.create(recursive: true);
    lock = await File('${file.path}.lock').open(mode: FileMode.write);
    await lock.lock(FileLock.blockingExclusive);
  } catch (_) {
    // Disco senza blocchi: si va avanti lo stesso.
  }
  try {
    return await body();
  } finally {
    try {
      await lock?.close();
    } catch (_) {}
  }
}

/// Scrive in due passi: un'interruzione non svuota il file.
Future<void> replaceFile(File file, String text) async {
  await file.parent.create(recursive: true);
  final temp = File('${file.path}.$pid.tmp');
  await temp.writeAsString(text, flush: true);
  await temp.rename(file.path);
}
