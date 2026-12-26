import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import '../protocol/rv_protocol.dart';

class SavedPcHost {
  final int hostId;
  final String label;
  final String lastPassword;
  final int preferredCodec;
  final DateTime lastConnected;

  const SavedPcHost({
    required this.hostId,
    required this.label,
    required this.lastPassword,
    required this.preferredCodec,
    required this.lastConnected,
  });

  Map<String, dynamic> toJson() => {
    'hostId': hostId,
    'label': label,
    'lastPassword': lastPassword,
    'preferredCodec': preferredCodec,
    'lastConnected': lastConnected.toIso8601String(),
  };

  factory SavedPcHost.fromJson(Map<String, dynamic> map) {
    return SavedPcHost(
      hostId: (map['hostId'] as num?)?.toInt() ?? 0,
      label: (map['label'] as String?) ?? '',
      lastPassword: (map['lastPassword'] as String?) ?? '',
      preferredCodec:
          (map['preferredCodec'] as num?)?.toInt() ?? RvProtocol.codecH264,
      lastConnected:
          DateTime.tryParse((map['lastConnected'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class ControllerPersistentConfig {
  final Uint8List deviceToken16;
  String serverHost;
  int serverPort;
  final List<SavedPcHost> savedHosts;

  // Preferenze dell'interfaccia di sessione.
  double pointerScale;
  int pointerColorValue;
  int pointerStyle;
  double trackpadSensitivity;
  bool hapticsEnabled;

  ControllerPersistentConfig({
    required this.deviceToken16,
    required this.serverHost,
    required this.serverPort,
    required this.savedHosts,
    this.pointerScale = 1.0,
    this.pointerColorValue = 0xFFFFFFFF,
    this.pointerStyle = 0,
    this.trackpadSensitivity = 1.6,
    this.hapticsEnabled = true,
  });
}

class HostStorageService {
  static Future<Directory> _getDir() async {
    try {
      final dir = await getApplicationSupportDirectory();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    } catch (_) {
      final fallback = Directory(
        '${Directory.systemTemp.path}/remote_controller_mobile',
      );
      if (!fallback.existsSync()) fallback.createSync(recursive: true);
      return fallback;
    }
  }

  /// Un file nella cartella privata dell'app.
  static Future<File> file(String name) async =>
      File('${(await _getDir()).path}/$name');

  static const _languageFile = 'ui_language.txt';

  /// Lingua scelta dall'utente, null = lingua del telefono.
  static Future<String?> loadLanguage() async {
    try {
      final file = File('${(await _getDir()).path}/$_languageFile');
      return file.existsSync() ? file.readAsStringSync().trim() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveLanguage(String? code) async {
    try {
      final file = File('${(await _getDir()).path}/$_languageFile');
      file.writeAsStringSync(code ?? '');
    } catch (_) {
      // Una preferenza persa non deve bloccare l'app.
    }
  }

  static Future<ControllerPersistentConfig> load() async {
    final dir = await _getDir();
    final tokenFile = File('${dir.path}/controller_token.hex');
    Uint8List? loadedToken;

    if (tokenFile.existsSync()) {
      final hex = tokenFile.readAsStringSync().trim();
      if (hex.length == 32) {
        final bytes = Uint8List(16);
        bool ok = true;
        for (int i = 0; i < 16; i++) {
          final parsed = int.tryParse(
            hex.substring(i * 2, i * 2 + 2),
            radix: 16,
          );
          if (parsed == null) {
            ok = false;
            break;
          }
          bytes[i] = parsed;
        }
        if (ok && bytes.any((b) => b != 0)) {
          loadedToken = bytes;
        }
      }
    }

    if (loadedToken == null) {
      final rng = Random.secure();
      final fresh = Uint8List(16);
      for (int i = 0; i < 16; i++) {
        fresh[i] = rng.nextInt(256);
      }
      if (fresh.every((b) => b == 0)) fresh[0] = 1;
      final hexOut = fresh
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      try {
        tokenFile.writeAsStringSync(hexOut);
      } catch (_) {}
      loadedToken = fresh;
    }

    String serverHost = '127.0.0.1';
    int serverPort = 21116;
    final savedHosts = <SavedPcHost>[];
    double pointerScale = 1.0;
    int pointerColorValue = 0xFFFFFFFF;
    int pointerStyle = 0;
    double trackpadSensitivity = 1.6;
    bool hapticsEnabled = true;

    final configFile = File('${dir.path}/controller_config.json');
    if (configFile.existsSync()) {
      try {
        final decoded =
            jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
        serverHost = (decoded['serverHost'] as String?) ?? serverHost;
        serverPort = (decoded['serverPort'] as num?)?.toInt() ?? serverPort;
        pointerScale =
            (decoded['pointerScale'] as num?)?.toDouble() ?? pointerScale;
        pointerColorValue =
            (decoded['pointerColor'] as num?)?.toInt() ?? pointerColorValue;
        pointerStyle =
            (decoded['pointerStyle'] as num?)?.toInt() ?? pointerStyle;
        trackpadSensitivity =
            (decoded['trackpadSensitivity'] as num?)?.toDouble() ??
            trackpadSensitivity;
        hapticsEnabled = (decoded['hapticsEnabled'] as bool?) ?? hapticsEnabled;
        final list = decoded['savedHosts'] as List<dynamic>?;
        if (list != null) {
          savedHosts.addAll(
            list
                .whereType()
                .map((e) => SavedPcHost.fromJson(Map<String, dynamic>.from(e)))
                .where((h) => h.hostId > 0),
          );
        }
      } catch (_) {}
    }

    return ControllerPersistentConfig(
      deviceToken16: loadedToken,
      serverHost: serverHost,
      serverPort: serverPort,
      savedHosts: savedHosts,
      pointerScale: pointerScale,
      pointerColorValue: pointerColorValue,
      pointerStyle: pointerStyle,
      trackpadSensitivity: trackpadSensitivity,
      hapticsEnabled: hapticsEnabled,
    );
  }

  static Future<void> save(ControllerPersistentConfig cfg) async {
    try {
      final dir = await _getDir();
      final configFile = File('${dir.path}/controller_config.json');
      final payload = jsonEncode({
        'serverHost': cfg.serverHost,
        'serverPort': cfg.serverPort,
        'savedHosts': cfg.savedHosts.map((h) => h.toJson()).toList(),
        'pointerScale': cfg.pointerScale,
        'pointerColor': cfg.pointerColorValue,
        'pointerStyle': cfg.pointerStyle,
        'trackpadSensitivity': cfg.trackpadSensitivity,
        'hapticsEnabled': cfg.hapticsEnabled,
      });
      configFile.writeAsStringSync(payload);
    } catch (_) {}
  }
}
