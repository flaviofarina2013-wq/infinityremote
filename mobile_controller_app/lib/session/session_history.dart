import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'address_book.dart';
import 'merge.dart';

/// Una sessione aperta da questo dispositivo.
class SessionRecord {
  SessionRecord({
    required this.id,
    required this.start,
    this.name = '',
    this.company = '',
    this.site = '',
    this.seconds = 0,
    this.note = '',
  });

  final int id;
  final DateTime start;
  String name;
  String company;
  String site;
  int seconds;
  String note;

  String get label => name.isNotEmpty ? name : BookEntry.formatId(id);

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': start.toIso8601String(),
    'name': name,
    'company': company,
    'site': site,
    's': seconds,
    if (note.isNotEmpty) 'note': note,
  };

  static SessionRecord? fromJson(Object? v) {
    if (v is! Map || v['id'] is! int) return null;
    final start = DateTime.tryParse('${v['at']}');
    if (start == null) return null;
    String text(String key) => v[key] is String ? v[key] as String : '';
    return SessionRecord(
      id: v['id'] as int,
      start: start,
      name: text('name'),
      company: text('company'),
      site: text('site'),
      seconds: v['s'] is int && v['s'] as int > 0 ? v['s'] as int : 0,
      note: text('note'),
    );
  }
}

/// Sessioni e tempo di un'azienda o di un periodo.
class SessionTotals {
  const SessionTotals(this.sessions, this.seconds);
  final int sessions;
  final int seconds;

  /// Quanto vale il tempo alla tariffa oraria data.
  double amount(double rate) => rate * seconds / 3600;
}

/// Registro delle sessioni aperte da qui: tempo per azienda, note e rapporto.
/// Resta su questo dispositivo.
class SessionHistory extends ChangeNotifier {
  SessionHistory(this._file, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  static const int _maxRecords = 3000;

  final Future<File> Function() _file;
  final DateTime Function() _now;

  /// Dalla più recente.
  final List<SessionRecord> records = [];
  SessionRecord? _open;
  Timer? _tick;

  /// Ultimo testo letto o scritto da questa finestra.
  String? _disk;
  Future<void> _saving = Future.value();
  bool _disposed = false;

  /// Sessione appena finita, per scrivere subito la nota.
  SessionRecord? lastEnded;

  /// Sessione in corso.
  SessionRecord? get current => _open;

  Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final text = await file.readAsString();
      final data = jsonDecode(text);
      if (data is! List) return;
      // Una sessione può essere cominciata prima che il file fosse letto.
      final known = {for (final r in records) _key(r)};
      for (final v in data) {
        final r = SessionRecord.fromJson(v);
        if (r != null && known.add(_key(r))) records.add(r);
      }
      _disk = text;
      records.sort((a, b) => b.start.compareTo(a.start));
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  void begin(BookEntry entry) {
    end();
    final record = _open = SessionRecord(
      id: entry.id,
      start: _now(),
      name: entry.name,
      company: entry.company,
      site: entry.site,
    );
    lastEnded = null;
    records.insert(0, record);
    if (records.length > _maxRecords) records.removeLast();
    // Se l'app si chiude di colpo si perde al massimo un minuto.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => _measure());
    _changed();
  }

  /// Il dispositivo si è presentato, o è stato spostato a sessione aperta.
  void update(BookEntry entry) {
    final open = _open;
    if (open == null || open.id != entry.id) return;
    if (open.name == entry.name &&
        open.company == entry.company &&
        open.site == entry.site) {
      return;
    }
    open
      ..name = entry.name
      ..company = entry.company
      ..site = entry.site;
    _changed();
  }

  void end() {
    final open = _open;
    if (open == null) return;
    _tick?.cancel();
    _tick = null;
    _open = null;
    open.seconds = _elapsed(open);
    lastEnded = open;
    _changed();
  }

  int _elapsed(SessionRecord r) {
    final s = _now().difference(r.start).inSeconds;
    return s < 0 ? 0 : s;
  }

  void _measure() {
    final open = _open;
    if (open == null) return;
    open.seconds = _elapsed(open);
    _changed();
  }

  void setNote(SessionRecord record, String note) {
    final text = note.trim();
    record.note = text.length > 2000 ? text.substring(0, 2000) : text;
    _changed();
  }

  void dismissLast() {
    if (lastEnded == null) return;
    lastEnded = null;
    if (!_disposed) notifyListeners();
  }

  void remove(SessionRecord record) {
    if (record == _open) return;
    records.remove(record);
    if (lastEnded == record) lastEnded = null;
    _changed();
  }

  void renameCompany(String from, String to) {
    var changed = false;
    for (final r in records) {
      if (r.company != from) continue;
      r.company = to;
      changed = true;
    }
    if (changed) _changed();
  }

  /// [company] null = tutte, vuota = senza azienda; [until] escluso.
  List<SessionRecord> select({
    String? company,
    DateTime? since,
    DateTime? until,
  }) => [
    for (final r in records)
      if ((company == null || r.company == company) &&
          (since == null || !r.start.isBefore(since)) &&
          (until == null || r.start.isBefore(until)))
        r,
  ];

  static SessionTotals totals(Iterable<SessionRecord> records) {
    var n = 0, s = 0;
    for (final r in records) {
      n++;
      s += r.seconds;
    }
    return SessionTotals(n, s);
  }

  /// Questo mese; [company] null = tutte insieme.
  SessionTotals month([String? company]) {
    final now = _now();
    return totals(
      select(company: company, since: DateTime(now.year, now.month)),
    );
  }

  /// Rapporto apribile con Excel: separatore punto e virgola e date leggibili.
  /// [header] è già nella lingua dell'interfaccia.
  static String csv(
    Iterable<SessionRecord> records,
    List<String> header, {
    double Function(String company)? rate,
  }) {
    String cell(Object value) {
      var text = '$value';
      // Un nome che comincia come una formula non deve diventarlo in Excel.
      if (text.isNotEmpty && '=+-@\t\r'.contains(text[0])) text = "'$text";
      return RegExp(r'[";\r\n]').hasMatch(text)
          ? '"${text.replaceAll('"', '""')}"'
          : text;
    }

    String two(int v) => v.toString().padLeft(2, '0');
    final out = StringBuffer('\uFEFF${header.map(cell).join(';')}\r\n');
    for (final r in records) {
      final d = r.start;
      final hourly = rate?.call(r.company) ?? 0;
      out.write(
        [
          '${d.year}-${two(d.month)}-${two(d.day)}',
          '${two(d.hour)}:${two(d.minute)}',
          r.company,
          r.site,
          r.name,
          BookEntry.formatId(r.id),
          '${two(r.seconds ~/ 3600)}:${two(r.seconds % 3600 ~/ 60)}:${two(r.seconds % 60)}',
          if (hourly > 0)
            SessionTotals(
              1,
              r.seconds,
            ).amount(hourly).toStringAsFixed(2).replaceAll('.', ',')
          else
            '',
          r.note,
        ].map(cell).join(';'),
      );
      out.write('\r\n');
    }
    return '$out';
  }

  void _changed() {
    if (!_disposed) notifyListeners();
    unawaited(_save());
  }

  static String _key(SessionRecord r) => '${r.id} ${r.start.toIso8601String()}';

  static Map<String, String> _copyOf(String text) => {
    for (final v in jsonDecode(text) as List)
      if (SessionRecord.fromJson(v) case final r?)
        _key(r): jsonEncode(r.toJson()),
  };

  /// Prende le sessioni che un'altra finestra ha registrato nel frattempo.
  Future<void> _absorb() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final text = await file.readAsString();
      if (text == _disk) return;
      final mine = {for (final r in records) _key(r): jsonEncode(r.toJson())};
      final merged = mergeCopies(_copyOf(_disk ?? '[]'), mine, _copyOf(text));
      records.removeWhere((r) => r != _open && !merged.containsKey(_key(r)));
      merged.forEach((key, json) {
        if (json == mine[key]) return;
        final record = SessionRecord.fromJson(jsonDecode(json))!;
        final i = records.indexWhere((r) => _key(r) == key);
        if (i < 0) {
          records.add(record);
        } else if (records[i] != _open) {
          records[i] = record;
        }
      });
      records.sort((a, b) => b.start.compareTo(a.start));
      _disk = text;
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  /// Da chiamare quando si torna su questa finestra.
  Future<void> refresh() => _saving = _saving.then((_) async {
    try {
      await exclusively(await _file(), _absorb);
    } catch (_) {}
  });

  Future<void> _save() => _saving = _saving.then((_) async {
    try {
      final file = await _file();
      await exclusively(file, () async {
        await _absorb();
        final text = jsonEncode([for (final r in records) r.toJson()]);
        await replaceFile(file, text);
        _disk = text;
      });
    } catch (_) {}
  });

  /// Attende le scritture in corso.
  Future<void> flush() => _saving;

  @override
  void dispose() {
    end();
    _disposed = true;
    super.dispose();
  }
}
