import 'dart:io';

/// Aggiunge una riga a `%LOCALAPPDATA%\RemoteControlHost\<name>.log`.
///
/// Torna subito: il disco lo tocca solo codice asincrono. Con la scrittura
/// diretta (e lo svuotamento su disco a ogni riga) un disco occupato fermava
/// l'interfaccia, e con lei video e rete, anche per diversi secondi.
/// Non solleva mai eccezioni: serve solo a diagnosticare.
void appendDiagLog(String name, String line) {
  (_writers[name] ??= DiagLogWriter(name)).add(line);
}

final Map<String, DiagLogWriter> _writers = {};

class DiagLogWriter {
  DiagLogWriter(this.name, {String? directory})
    : _directory =
          directory ??
          '${Platform.environment['LOCALAPPDATA'] ?? Platform.environment['APPDATA'] ?? Directory.systemTemp.path}'
              '\\RemoteControlHost';

  static const int _maxFileBytes = 2 * 1024 * 1024;

  /// Se il disco resta fermo a lungo si tengono solo le righe più recenti.
  static const int _maxPendingLines = 2000;

  final String name;
  final String _directory;
  final List<String> _pending = [];
  Future<void>? _writing;

  void add(String line) {
    if (_pending.length >= _maxPendingLines) _pending.removeAt(0);
    _pending.add('${DateTime.now().toIso8601String()} $line\n');
    _writing ??= _drain().whenComplete(() => _writing = null);
  }

  /// Attende che le righe in coda siano nel file (prove).
  Future<void> flush() async {
    while (_writing != null) {
      await _writing;
    }
  }

  Future<void> _drain() async {
    try {
      await Directory(_directory).create(recursive: true);
      final file = File('$_directory\\$name.log');
      while (_pending.isNotEmpty) {
        final text = _pending.join();
        _pending.clear();
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file &&
            stat.size > _maxFileBytes) {
          final old = File('$_directory\\$name.old.log');
          try {
            if (await old.exists()) await old.delete();
            await file.rename(old.path);
          } catch (_) {}
        }
        await file.writeAsString(text, mode: FileMode.append);
      }
    } catch (_) {
      _pending.clear();
    }
  }
}
