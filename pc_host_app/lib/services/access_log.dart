import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Una sessione aperta su questo PC.
class AccessEntry {
  AccessEntry({
    required this.at,
    required this.peerId,
    this.name = '',
    this.seconds = 0,
    this.encrypted = false,
    this.outcome = 'open',
  });

  final DateTime at;
  final int peerId;
  String name;
  int seconds;
  bool encrypted;

  /// open, closed, refused
  String outcome;

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'id': peerId,
    'name': name,
    's': seconds,
    'enc': encrypted,
    'out': outcome,
  };

  static AccessEntry? fromJson(Object? v) {
    if (v is! Map || v['id'] is! int) return null;
    final at = DateTime.tryParse('${v['at']}');
    if (at == null) return null;
    return AccessEntry(
      at: at,
      peerId: v['id'] as int,
      name: v['name'] is String ? v['name'] as String : '',
      seconds: v['s'] is int ? v['s'] as int : 0,
      encrypted: v['enc'] == true,
      outcome: v['out'] is String ? v['out'] as String : 'closed',
    );
  }
}

/// Registro di chi si è collegato: resta su questo PC, ultime 200 voci.
class AccessLog {
  AccessLog(this._file);

  final File? _file;
  final List<AccessEntry> entries = [];
  Future<void> _saving = Future.value();

  Future<void> load() async {
    try {
      final file = _file;
      if (file == null || !await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! List) return;
      for (final v in data) {
        final e = AccessEntry.fromJson(v);
        if (e == null) continue;
        if (e.outcome == 'open') e.outcome = 'closed';
        entries.add(e);
      }
    } catch (_) {}
  }

  void add(AccessEntry entry) {
    entries.insert(0, entry);
    if (entries.length > 200) entries.removeLast();
    unawaited(save());
  }

  void clear() {
    entries.clear();
    unawaited(save());
  }

  Future<void> save() => _saving = _saving.then((_) async {
    try {
      await _file?.writeAsString(
        jsonEncode([for (final e in entries) e.toJson()]),
      );
    } catch (_) {}
  });
}
