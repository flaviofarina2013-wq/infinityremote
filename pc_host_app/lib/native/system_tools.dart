import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../session/remote_tools.dart';
import '../session/whiteboard.dart';

/// Funzioni di Windows per gli strumenti di sessione. Fuori da Windows (o
/// nelle prove) ogni chiamata restituisce un valore neutro.
class SystemTools {
  static const MethodChannel _channel = MethodChannel(
    'com.remotecontrol/system_tools',
  );
  static bool _installed = false;

  /// Chi è davanti al PC ha tolto lo schermo privato con Ctrl+Alt+Q.
  static void Function()? onPrivacyReleased;

  static void install() {
    if (_installed) return;
    _installed = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPrivacyReleased') onPrivacyReleased?.call();
      return null;
    });
  }

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  static Future<List<RemoteMonitor>> monitors() async => [
    for (final m in await _call<List<dynamic>>('monitors') ?? const [])
      ?RemoteMonitor.fromJson(m),
  ];

  static Future<List<String>> macs() async => [
    for (final m in await _call<List<dynamic>>('macs') ?? const [])
      if (m is String) m,
  ];

  static Future<bool> trash(String path) async =>
      await _call<bool>('trash', {'path': path}) ?? false;

  static Future<List<String>> pick({bool folder = false}) async => [
    for (final p
        in await _call<List<dynamic>>('pick', {'folder': folder}) ?? const [])
      if (p is String) p,
  ];

  static Future<bool> lock() async => await _call<bool>('lock') ?? false;

  static Future<bool> run(String program) async =>
      await _call<bool>('run', {'file': program}) ?? false;

  static Future<bool> privacy({
    required bool hide,
    required bool block,
    String text = '',
  }) async =>
      await _call<bool>('privacy', {
        'hide': hide,
        'block': block,
        'text': text,
      }) ??
      false;

  static Future<Uint8List?> protect(Uint8List data) =>
      _call<Uint8List>('protect', {'data': data});

  static Future<Uint8List?> unprotect(Uint8List data) =>
      _call<Uint8List>('unprotect', {'data': data});

  static Future<bool> setAutostart(bool on) async =>
      await _call<bool>('setAutostart', {'on': on}) ?? false;

  static Future<bool> hasAutostart() async =>
      await _call<bool>('hasAutostart') ?? false;

  static Future<bool> setTray(
    bool on, {
    required String open,
    required String quit,
  }) async =>
      await _call<bool>('setTray', {'on': on, 'open': open, 'quit': quit}) ??
      false;

  static Future<void> attention({bool show = false}) =>
      _call<bool>('attention', {'show': show});

  /// Nome, processore, memoria, dischi, batteria... null fuori da Windows.
  static Future<Map<String, dynamic>?> overview() async {
    final data = await _call<Map<dynamic, dynamic>>('system');
    return data == null ? null : Map<String, dynamic>.from(data);
  }

  static Future<List<dynamic>?> processes() => _call<List<dynamic>>('processes');

  /// Chiude il programma solo se quel numero è ancora il suo.
  static Future<bool> endProcess(int pid, String name) async =>
      await _call<bool>('endProcess', {'pid': pid, 'name': name}) ?? false;

  static Future<bool> suspend() async => await _call<bool>('suspend') ?? false;

  /// Falso se non c'era nessuna immagine da togliere.
  static Future<bool> wallpaper(bool on) async =>
      await _call<bool>('wallpaper', {'on': on}) ?? false;

  /// Collegamento sul desktop che apre questo programma con [args].
  static Future<String?> shortcut(String name, String args) =>
      _call<String>('shortcut', {'name': name, 'args': args});

  static Future<void> draw(String monitor, WhiteboardStroke stroke) =>
      _call<bool>('draw', {
        'monitor': monitor,
        'stroke': stroke.id,
        'color': stroke.color,
        'width': stroke.width,
        'points': Int32List.fromList(stroke.points),
      });

  static Future<void> clearDrawing() => _call<bool>('clearDrawing');
}
