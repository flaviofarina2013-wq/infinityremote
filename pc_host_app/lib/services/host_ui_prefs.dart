import 'dart:convert';
import 'dart:io';

/// Preferenze della sola interfaccia del PC host, salvate accanto al token del
/// dispositivo in %LOCALAPPDATA%\RemoteControlHost. Nessuna dipendenza nuova:
/// un file JSON letto e scritto in modo sincrono all'avvio e al cambio.
class HostUiPrefs {
  static const _fileName = 'host_ui.json';
  static const _topBarKey = 'top_bar_hidden';
  static const _languageKey = 'language';

  static File? _file() {
    try {
      // Le prove automatiche non toccano le preferenze vere.
      final appData = Platform.environment.containsKey('FLUTTER_TEST')
          ? '${Directory.systemTemp.path}\\infinityremote_test_$pid'
          : Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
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

  /// Lingua scelta dall'utente, null = lingua del sistema.
  static String? loadLanguage() {
    final value = _read()[_languageKey];
    return value is String ? value : null;
  }

  static void saveLanguage(String? code) => _write(_languageKey, code);

  static void saveTopBarHidden(bool hidden) => _write(_topBarKey, hidden);

  static Object? read(String key) => _read()[key];

  /// Ultimo server scritto dall'utente, uguale per le due modalità.
  static ({String host, int port})? loadServer() {
    final data = _read();
    final host = data['server'];
    final port = data['server_port'];
    return host is String && host.isNotEmpty && port is int
        ? (host: host, port: port)
        : null;
  }

  static void saveServer(String host, int port) {
    final data = _read();
    if (data['server'] == host && data['server_port'] == port) return;
    _write('server', host);
    _write('server_port', port);
  }

  static void write(String key, Object? value) => _write(key, value);

  /// Un file accanto alle preferenze.
  static File? sibling(String name) {
    final file = _file();
    return file == null ? null : File('${file.parent.path}\\$name');
  }

  static void _write(String key, Object? value) {
    final file = _file();
    if (file == null) return;
    try {
      final data = _read();
      data[key] = value;
      file.writeAsStringSync(jsonEncode(data));
    } catch (_) {
      // Una preferenza persa non deve mai bloccare l'host.
    }
  }
}
