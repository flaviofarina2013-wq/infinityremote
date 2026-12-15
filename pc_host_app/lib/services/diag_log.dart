import 'dart:io';

/// Scrive una riga di log in `%LOCALAPPDATA%\RemoteControlHost\<name>.log`.
/// Non solleva mai eccezioni: serve solo a diagnosticare.
void appendDiagLog(String name, String line) {
  try {
    final base = Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['APPDATA'] ??
        Directory.systemTemp.path;
    final dir = Directory('$base\\RemoteControlHost');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}\\$name.log');
    if (file.existsSync() && file.lengthSync() > 2 * 1024 * 1024) {
      final old = File('${dir.path}\\$name.old.log');
      try {
        if (old.existsSync()) old.deleteSync();
        file.renameSync(old.path);
      } catch (_) {}
    }
    file.writeAsStringSync('${DateTime.now().toIso8601String()} $line\n',
        mode: FileMode.append, flush: true);
  } catch (_) {}
}
