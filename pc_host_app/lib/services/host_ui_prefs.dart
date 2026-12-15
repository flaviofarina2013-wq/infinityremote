import 'dart:convert';
import 'dart:io';

/// Preferenze della sola interfaccia del PC host, salvate accanto al token del
/// dispositivo in %LOCALAPPDATA%\RemoteControlHost. Nessuna dipendenza nuova:
/// un file JSON letto e scritto in modo sincrono all'avvio e al cambio.
class HostUiPrefs {
  static const _fileName = 'host_ui.json';
  static const _topBarKey = 'top_bar_hidden';

  static File? _file() {
    try {
      final appData =
          Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
      final dir = Directory('$appData\\RemoteControlHost');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}\\$_fileName');
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _read() {
    final file = _file();
    if (file == null || !file.existsSync()) return {};
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  static bool loadTopBarHidden() {
    final value = _read()[_topBarKey];
    return value is bool ? value : false;
  }

  static void saveTopBarHidden(bool hidden) {
    final file = _file();
    if (file == null) return;
    try {
      final data = _read();
      data[_topBarKey] = hidden;
      file.writeAsStringSync(jsonEncode(data));
    } catch (_) {
      // Una preferenza persa non deve mai bloccare l'host.
    }
  }
}
