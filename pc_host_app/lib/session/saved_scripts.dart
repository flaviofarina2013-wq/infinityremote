import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'merge.dart';

class SavedScript {
  SavedScript(this.name, this.command);
  String name;
  String command;
}

/// Comandi PowerShell tenuti pronti: un tocco li esegue sul PC controllato.
class SavedScripts extends ChangeNotifier {
  SavedScripts(this._file);

  final Future<File> Function() _file;
  final List<SavedScript> items = [];
  Future<void> _saving = Future.value();

  /// Com'era il file l'ultima volta che questa finestra l'ha letto o scritto.
  Map<String, String> _disk = {};

  static String _encode(SavedScript s) =>
      jsonEncode({'n': s.name, 'c': s.command});

  static SavedScript? _decode(Object? v) =>
      v is Map && v['n'] is String && v['c'] is String
      ? SavedScript(v['n'] as String, v['c'] as String)
      : null;

  Future<void> load() => _saving = _saving.then((_) async {
    try {
      await exclusively(await _file(), _absorb);
    } catch (_) {}
  });

  /// Aggiunge e toglie quello che un'altra finestra ha cambiato nel frattempo.
  Future<void> _absorb() async {
    final file = await _file();
    if (!await file.exists()) return;
    final Object? data;
    try {
      data = jsonDecode(await file.readAsString());
    } on FormatException {
      return;
    }
    if (data is! List) return;
    final theirs = <String, String>{};
    for (final v in data) {
      final script = _decode(v);
      if (script != null) theirs[_encode(script)] = _encode(script);
    }
    final mine = {for (final s in items) _encode(s): _encode(s)};
    final merged = mergeCopies(_disk, mine, theirs);
    items.removeWhere((s) => !merged.containsKey(_encode(s)));
    for (final key in merged.keys) {
      if (!mine.containsKey(key)) items.add(_decode(jsonDecode(key))!);
    }
    _disk = theirs;
    if (!_disposed) notifyListeners();
  }

  void put(String name, String command, {SavedScript? old}) {
    final n = name.trim();
    final c = command.trim();
    if (n.isEmpty || c.isEmpty) return;
    if (old != null && items.contains(old)) {
      old
        ..name = n
        ..command = c;
    } else {
      items.add(SavedScript(n, c));
    }
    _changed();
  }

  void remove(SavedScript script) {
    items.remove(script);
    _changed();
  }

  void _changed() {
    notifyListeners();
    _saving = _saving.then((_) async {
      try {
        final file = await _file();
        await exclusively(file, () async {
          await _absorb();
          final keys = [for (final s in items) _encode(s)];
          await replaceFile(file, '[${keys.join(',')}]');
          _disk = {for (final k in keys) k: k};
        });
      } catch (_) {}
    });
    unawaited(_saving);
  }

  Future<void> flush() => _saving;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
