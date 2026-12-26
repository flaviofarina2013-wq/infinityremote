import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';

import 'session_link.dart';

/// Cosa fare se a destinazione c'è già un file con lo stesso nome.
enum ConflictPolicy { rename, overwrite, skip }

enum FsKind { file, folder, drive }

class FsEntry {
  final String name;
  final FsKind kind;
  final int size;

  /// Millisecondi dall'epoca, 0 = sconosciuta.
  final int modified;

  /// Percorso completo, solo per le voci della pagina iniziale.
  final String? path;

  const FsEntry(
    this.name,
    this.kind, {
    this.size = 0,
    this.modified = 0,
    this.path,
  });

  bool get isFolder => kind != FsKind.file;

  List<Object?> toJson() => [name, kind.index, size, modified, path];

  static FsEntry? fromJson(Object? value) {
    if (value is! List || value.length < 4 || value[0] is! String) return null;
    final kind = value[1];
    if (kind is! int || kind < 0 || kind >= FsKind.values.length) return null;
    return FsEntry(
      value[0] as String,
      FsKind.values[kind],
      size: value[2] is int ? value[2] as int : 0,
      modified: value[3] is int ? value[3] as int : 0,
      path: value.length > 4 ? value[4] as String? : null,
    );
  }
}

class FsListing {
  final String path;
  final String? parent;
  final String separator;
  final List<FsEntry> entries;

  const FsListing(this.path, this.parent, this.separator, this.entries);

  String pathOf(FsEntry entry) =>
      entry.path ??
      (path.endsWith(separator)
          ? '$path${entry.name}'
          : '$path$separator${entry.name}');
}

/// Errore riportato all'utente con un codice breve, tradotto dall'interfaccia.
class TransferException implements Exception {
  final String code;
  const TransferException(this.code);
  @override
  String toString() => code;

  static String codeOf(Object error) => switch (error) {
    TransferException e => e.code,
    PathNotFoundException _ => 'notfound',
    PathAccessException _ => 'denied',
    PathExistsException _ => 'exists',
    FileSystemException e when e.osError?.errorCode == 5 => 'denied',
    FileSystemException e when e.osError?.errorCode == 32 => 'inuse',
    FileSystemException e
        when e.osError?.errorCode == 112 || e.osError?.errorCode == 28 =>
      'space',
    _ => 'io',
  };
}

/// Nomi arrivati dalla rete: niente risalite di cartella, percorsi assoluti,
/// flussi nascosti di Windows o nomi di dispositivo. Null = percorso rifiutato.
List<String>? safeRelativeParts(String path) {
  final parts = <String>[];
  for (final raw in path.split(RegExp(r'[/\\]'))) {
    if (raw.isEmpty || raw == '.') continue;
    if (raw == '..') return null;
    var part = raw.replaceAll(RegExp(r'[\x00-\x1F<>:"|?*]'), '_');
    part = part.replaceAll(RegExp(r'[. ]+$'), '');
    if (part.isEmpty) return null;
    if (RegExp(
      r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
      caseSensitive: false,
    ).hasMatch(part)) {
      part = '_$part';
    }
    parts.add(part.length > 240 ? part.substring(0, 240) : part);
  }
  return parts.isEmpty ? null : parts;
}

// --- Accesso al disco -------------------------------------------------------

/// Quello che un dispositivo mostra all'altro. Le letture girano in un isolate
/// separato: elencare una cartella enorme non deve fermare il video.
abstract class SharedFiles {
  const SharedFiles();

  /// Vero se l'altro dispositivo può sfogliare le cartelle.
  bool get browsable;

  /// Cartella usata quando chi manda non ne indica una.
  Future<String> inbox();
  Future<FsListing> list(String path);
  Future<List<TreeFile>> tree(String path);
  Future<void> delete(String path);

  /// Porta un file finito nel posto definitivo; restituisce dove è andato.
  Future<String> publish(File file, List<String> parts) async => file.path;
}

class TreeFile {
  final String path;
  final String relative;
  final int size;
  final int modified;
  const TreeFile(this.path, this.relative, this.size, this.modified);
}

class DiskFiles extends SharedFiles {
  const DiskFiles({this.trash});

  /// Sposta nel cestino. Senza, l'eliminazione da remoto non è permessa.
  final Future<bool> Function(String path)? trash;

  @override
  bool get browsable => true;

  static String get _home =>
      Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ??
      Directory.current.path;

  @override
  Future<String> inbox() async {
    final downloads = Directory('$_home${Platform.pathSeparator}Downloads');
    if (!await downloads.exists()) await downloads.create(recursive: true);
    return downloads.path;
  }

  @override
  Future<FsListing> list(String path) =>
      path.isEmpty ? _roots() : Isolate.run(() => _listSync(path));

  static Future<FsListing> _roots() async {
    final entries = <FsEntry>[];
    final home = _home;
    final sep = Platform.pathSeparator;
    final cloud = Platform.environment['OneDrive'];
    for (final name in [
      'Desktop',
      'Documents',
      'Downloads',
      'Pictures',
      'Videos',
      'Music',
    ]) {
      for (final base in [?cloud, home]) {
        final dir = '$base$sep$name';
        if (await Directory(dir).exists()) {
          entries.add(FsEntry(name, FsKind.folder, path: dir));
          break;
        }
      }
    }
    entries.add(FsEntry(home.split(sep).last, FsKind.folder, path: home));
    if (Platform.isWindows) {
      final drives = await Future.wait([
        for (var c = 0x43; c <= 0x5A; c++)
          () async {
            final root = '${String.fromCharCode(c)}:\\';
            // Un'unità di rete spenta può tenere occupati a lungo.
            final ok = await Directory(root).exists().timeout(
              const Duration(milliseconds: 1500),
              onTimeout: () => false,
            );
            return ok ? root : null;
          }(),
      ]);
      for (final root in drives.nonNulls) {
        entries.add(FsEntry(root.substring(0, 2), FsKind.drive, path: root));
      }
    } else {
      entries.add(const FsEntry('/', FsKind.drive, path: '/'));
    }
    return FsListing('', null, sep, entries);
  }

  static FsListing _listSync(String path) {
    final dir = Directory(path);
    final entries = <FsEntry>[];
    for (final entity in dir.listSync(followLinks: false)) {
      final name = entity.uri.pathSegments.lastWhere(
        (s) => s.isNotEmpty,
        orElse: () => entity.path,
      );
      try {
        final stat = entity.statSync();
        final folder = stat.type == FileSystemEntityType.directory;
        if (!folder && stat.type != FileSystemEntityType.file) continue;
        entries.add(
          FsEntry(
            name,
            folder ? FsKind.folder : FsKind.file,
            size: folder ? 0 : stat.size,
            modified: stat.modified.millisecondsSinceEpoch,
          ),
        );
      } catch (_) {
        // Voce non leggibile: non deve nascondere le altre.
      }
    }
    entries.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    final full = dir.absolute.path;
    final parent = dir.absolute.parent.path;
    return FsListing(
      full,
      parent == full ? '' : parent,
      Platform.pathSeparator,
      entries,
    );
  }

  @override
  Future<List<TreeFile>> tree(String path) =>
      Isolate.run(() => _treeSync(path));

  static List<TreeFile> _treeSync(String path) {
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) {
      throw const TransferException('notfound');
    }
    if (type == FileSystemEntityType.file) {
      final stat = FileStat.statSync(path);
      final name = path.split(RegExp(r'[/\\]')).last;
      return [
        TreeFile(path, name, stat.size, stat.modified.millisecondsSinceEpoch),
      ];
    }
    final root = Directory(path).absolute.path;
    final trimmed = root.replaceAll(RegExp(r'[/\\]+$'), '');
    final name = trimmed.split(RegExp(r'[/\\]')).last.replaceAll(':', '');
    final out = <TreeFile>[];
    void walk(Directory dir) {
      List<FileSystemEntity> children;
      try {
        // Senza seguire i collegamenti: una giunzione può creare un ciclo.
        children = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final child in children) {
        if (child is Directory) {
          walk(child);
        } else if (child is File) {
          final stat = child.statSync();
          final rel = child.path.substring(trimmed.length + 1);
          out.add(
            TreeFile(
              child.path,
              '$name/${rel.replaceAll('\\', '/')}',
              stat.size,
              stat.modified.millisecondsSinceEpoch,
            ),
          );
        }
        if (out.length > 200000) throw const TransferException('toomany');
      }
    }

    walk(Directory(root));
    return out;
  }

  @override
  Future<void> delete(String path) async {
    final move = trash;
    if (move == null || !await move(path)) {
      throw const TransferException('denied');
    }
  }
}

/// File da mandare: sul PC è un file su disco, sul telefono un documento
/// scelto dall'utente e letto tramite Android.
abstract class TransferSource {
  String get relative;
  int get size;
  int get modified;
  Future<void> open() async {}
  Future<Uint8List> read(int offset, int length);
  Future<void> close() async {}
}

class DiskSource extends TransferSource {
  DiskSource(this.path, this.relative, this.size, this.modified);
  final String path;
  @override
  final String relative;
  @override
  final int size;
  @override
  final int modified;
  RandomAccessFile? _file;
  Future<void>? _reading;

  @override
  Future<void> open() async => _file = await File(path).open();

  @override
  Future<Uint8List> read(int offset, int length) {
    final file = _file;
    if (file == null) throw const TransferException('io');
    final result = file.setPosition(offset).then((f) => f.read(length));
    _reading = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<void> close() async {
    final file = _file;
    _file = null;
    // Chiudere durante una lettura fallisce e lascerebbe il file occupato.
    await _reading;
    await file?.close();
  }
}

/// File in arrivo. Si scrive in un file parziale accanto alla destinazione:
/// se la connessione cade, la volta dopo si riprende da lì.
class _Sink {
  _Sink(
    this.files,
    this.dir,
    this.parts,
    this.size,
    this.modified,
    this.policy,
  );

  final SharedFiles files;
  final String dir;
  final List<String> parts;
  final int size;
  final int modified;
  final ConflictPolicy policy;
  static final Set<String> _busy = {};

  late final File _part;
  RandomAccessFile? _file;
  Future<void> _queue = Future.value();
  Object? _error;
  int received = 0;
  int written = 0;

  String get _target => [dir, ...parts]
      .join(Platform.pathSeparator)
      .replaceAll(
        '${Platform.pathSeparator}${Platform.pathSeparator}',
        Platform.pathSeparator,
      );

  /// Restituisce da dove riprendere, null se il file va saltato.
  Future<int?> open() async {
    final target = File(_target);
    if (policy == ConflictPolicy.skip && await target.exists()) return null;
    await target.parent.create(recursive: true);
    final tag = sha256
        .convert(utf8.encode('${parts.join('/')}|$size|$modified'))
        .toString()
        .substring(0, 8);
    _part = File('${target.path}.$tag.irpart');
    if (!_busy.add(_part.path)) throw const TransferException('inuse');
    try {
      final existing = await _part.exists() ? await _part.length() : 0;
      final resume = existing <= size ? existing : 0;
      final file = _file = await _part.open(mode: FileMode.append);
      if (existing > size) await file.truncate(0);
      received = written = resume;
      return resume;
    } catch (_) {
      _busy.remove(_part.path);
      rethrow;
    }
  }

  void add(int offset, Uint8List data, void Function() onWritten) {
    if (offset != received || received + data.length > size) {
      _error ??= const TransferException('order');
      return;
    }
    received += data.length;
    _queue = _queue.then((_) async {
      final file = _file;
      if (_error != null || file == null) return;
      try {
        await file.writeFrom(data);
        written += data.length;
        onWritten();
      } catch (e) {
        _error = e;
      }
    });
  }

  Future<String> finish() async {
    await _queue;
    await _close();
    final error = _error;
    if (error != null) throw error;
    if (written != size) throw const TransferException('incomplete');
    var target = File(_target);
    if (await target.exists() && policy != ConflictPolicy.overwrite) {
      target = await _freeName(target);
    }
    if (modified > 0) {
      try {
        await _part.setLastModified(
          DateTime.fromMillisecondsSinceEpoch(modified),
        );
      } catch (_) {}
    }
    final done = await _part.rename(target.path);
    _busy.remove(_part.path);
    return files.publish(done, parts);
  }

  static Future<File> _freeName(File target) async {
    final path = target.path;
    final slash = path.lastIndexOf(Platform.pathSeparator);
    final dot = path.lastIndexOf('.');
    final cut = dot > slash + 1 ? dot : path.length;
    for (var i = 1; ; i++) {
      final next = File('${path.substring(0, cut)} ($i)${path.substring(cut)}');
      if (!await next.exists()) return next;
    }
  }

  Future<void> _close() async {
    final file = _file;
    _file = null;
    try {
      await file?.close();
    } catch (_) {}
  }

  /// [discard] elimina anche la parte già arrivata.
  Future<void> abort({required bool discard}) async {
    await _queue;
    if (_file == null) return;
    await _close();
    if (discard || written == 0) {
      try {
        await _part.delete();
      } catch (_) {}
    }
    _busy.remove(_part.path);
  }
}

// --- Trasferimenti ----------------------------------------------------------

enum JobState { preparing, running, done, failed, cancelled }

/// Un gruppo di file scelto dall'utente (o una cartella intera).
class TransferJob {
  TransferJob(this.title, {required this.upload});

  final String title;
  final bool upload;
  JobState state = JobState.preparing;
  int filesTotal = 0;
  int filesDone = 0;
  int bytesTotal = 0;
  int bytesDone = 0;
  int skipped = 0;
  String? error;

  /// Dove è finito l'ultimo file ricevuto.
  String? savedPath;
  double bytesPerSecond = 0;

  final Queue<_Item> _waiting = Queue();
  int _active = 0;
  int _speedBytes = 0;
  int _speedAt = 0;
  final List<String> failures = [];

  bool get finished => state != JobState.preparing && state != JobState.running;
  double get progress => bytesTotal > 0
      ? (bytesDone / bytesTotal).clamp(0.0, 1.0)
      : filesTotal > 0
      ? filesDone / filesTotal
      : 0;

  void _measure(int now) {
    if (_speedAt == 0) {
      _speedAt = now;
      _speedBytes = bytesDone;
      return;
    }
    final dt = now - _speedAt;
    if (dt < 500) return;
    final speed = (bytesDone - _speedBytes) * 1000 / dt;
    bytesPerSecond = bytesPerSecond == 0
        ? speed
        : bytesPerSecond * 0.6 + speed * 0.4;
    _speedAt = now;
    _speedBytes = bytesDone;
  }
}

class _Item {
  _Item(
    this.job, {
    this.source,
    this.remotePath,
    required this.relative,
    required this.size,
    required this.modified,
    required this.dir,
    required this.policy,
  });
  final TransferJob job;

  /// Impostata se si manda, null se si riceve.
  final TransferSource? source;
  final String? remotePath;
  final String relative;
  final int size;
  final int modified;

  /// Cartella di destinazione, sul dispositivo che riceve.
  final String dir;
  final ConflictPolicy policy;
  int counted = 0;
}

class _Outgoing {
  _Outgoing(this.source, {this.item});
  final TransferSource source;
  final _Item? item;
  int offset = 0;
  int acked = 0;
  bool stopped = false;
}

class _Incoming {
  _Incoming(this.sink, {this.item});
  final _Sink sink;
  final _Item? item;
  int lastAck = 0;
}

/// Motore dei file, uguale sui due lati: chi controlla sfoglia e sceglie, chi è
/// controllato risponde; entrambi possono mandare un file all'altro.
class FileTransferService extends ChangeNotifier {
  FileTransferService({
    required this.link,
    required this.files,
    required this.authorize,
    required this.serve,
  });

  final SessionLink link;
  final SharedFiles files;

  /// Vero solo su chi è controllato: chi controlla non mostra mai il proprio
  /// disco, neanche se l'altro lo chiede.
  final bool serve;
  bool get _browsable => serve && files.browsable;

  /// Chiede se l'altro dispositivo può usare i file di questo. [offer] è il
  /// nome del file quando ne sta solo mandando uno.
  final Future<bool> Function({String? offer}) authorize;

  static const int _chunk = 32 * 1024;
  static const int _readBlock = 256 * 1024;
  static const int _maxUnacked = 8 << 20;
  static const int _ackEvery = 256 * 1024;
  static const int _maxParallel = 4;

  final List<TransferJob> jobs = [];
  final Map<int, _Outgoing> _outgoing = {};
  final Map<int, _Incoming> _incoming = {};
  final Map<int, _Item> _items = {};
  final Map<int, Completer<Map<String, dynamic>>> _calls = {};
  final Map<int, List<Object?>> _pages = {};
  late int _nextId = link.isHost ? 1 : 2;
  bool _disposed = false;
  Timer? _notifyTimer;

  bool get busy => jobs.any((j) => !j.finished);

  int _newId() {
    final id = _nextId;
    _nextId += 2;
    return id;
  }

  void _changed({bool now = false}) {
    if (_disposed) return;
    if (now) {
      _notifyTimer?.cancel();
      _notifyTimer = null;
      notifyListeners();
      return;
    }
    // Al massimo 5 aggiornamenti al secondo: il resto è lavoro per niente.
    _notifyTimer ??= Timer(const Duration(milliseconds: 200), () {
      _notifyTimer = null;
      if (_disposed) return;
      final ms = DateTime.now().millisecondsSinceEpoch;
      for (final job in jobs) {
        if (!job.finished) job._measure(ms);
      }
      notifyListeners();
    });
  }

  // --- Richieste all'altro dispositivo ---

  Future<Map<String, dynamic>> _call(
    String kind,
    Map<String, dynamic> args,
  ) async {
    if (_disposed || !link.secure) throw const TransferException('offline');
    final id = _newId();
    final completer = _calls[id] = Completer();
    link.sendBulkJson({'k': kind, 'id': id, ...args});
    try {
      final reply = await completer.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => throw const TransferException('timeout'),
      );
      final error = reply['err'];
      if (error is String) throw TransferException(error);
      return reply;
    } finally {
      _calls.remove(id);
      _pages.remove(id);
    }
  }

  Future<FsListing> list(String path) async {
    final reply = await _call('fs.list', {'path': path});
    return FsListing(
      reply['path'] as String? ?? path,
      reply['parent'] as String?,
      reply['sep'] as String? ?? '/',
      [
        for (final e in reply['entries'] as List? ?? const [])
          ?FsEntry.fromJson(e),
      ],
    );
  }

  Future<void> makeFolder(String parent, String name) =>
      _call('fs.mkdir', {'path': parent, 'name': name});

  Future<void> rename(String path, String name) =>
      _call('fs.rename', {'path': path, 'name': name});

  Future<void> remove(String path) => _call('fs.delete', {'path': path});

  /// Scarica [paths] (file o cartelle) dentro [localDir].
  TransferJob download(
    List<String> paths,
    String localDir, {
    ConflictPolicy policy = ConflictPolicy.rename,
  }) {
    final job = _newJob(paths, upload: false);
    unawaited(() async {
      try {
        for (final path in paths) {
          final reply = await _call('fs.tree', {'path': path});
          for (final raw in reply['entries'] as List? ?? const []) {
            if (raw is! List || raw.length < 4) continue;
            _enqueue(
              _Item(
                job,
                remotePath: raw[0] as String,
                relative: raw[1] as String,
                size: raw[2] as int,
                modified: raw[3] as int,
                dir: localDir,
                policy: policy,
              ),
            );
          }
        }
        _start(job);
      } catch (e) {
        _finishJob(job, JobState.failed, TransferException.codeOf(e));
      }
    }());
    return job;
  }

  /// Manda file o cartelle di questo PC nella cartella [remoteDir].
  TransferJob uploadPaths(
    List<String> paths,
    String remoteDir, {
    ConflictPolicy policy = ConflictPolicy.rename,
  }) {
    final job = _newJob(paths, upload: true);
    unawaited(() async {
      try {
        for (final path in paths) {
          for (final f in await files.tree(path)) {
            _enqueue(
              _Item(
                job,
                source: DiskSource(f.path, f.relative, f.size, f.modified),
                relative: f.relative,
                size: f.size,
                modified: f.modified,
                dir: remoteDir,
                policy: policy,
              ),
            );
          }
        }
        _start(job);
      } catch (e) {
        _finishJob(job, JobState.failed, TransferException.codeOf(e));
      }
    }());
    return job;
  }

  TransferJob uploadSources(
    List<TransferSource> sources,
    String remoteDir, {
    ConflictPolicy policy = ConflictPolicy.rename,
  }) {
    final job = _newJob([for (final s in sources) s.relative], upload: true);
    for (final s in sources) {
      _enqueue(
        _Item(
          job,
          source: s,
          relative: s.relative,
          size: s.size,
          modified: s.modified,
          dir: remoteDir,
          policy: policy,
        ),
      );
    }
    _start(job);
    return job;
  }

  TransferJob _newJob(List<String> paths, {required bool upload}) {
    final names = [
      for (final p in paths)
        p
            .split(RegExp(r'[/\\]'))
            .lastWhere((s) => s.isNotEmpty, orElse: () => p),
    ];
    final job = TransferJob(
      names.length > 1 ? '${names.first} +${names.length - 1}' : names.first,
      upload: upload,
    );
    jobs.insert(0, job);
    _changed(now: true);
    return job;
  }

  void _enqueue(_Item item) {
    item.job
      ..filesTotal += 1
      ..bytesTotal += item.size
      .._waiting.add(item);
  }

  void _start(TransferJob job) {
    if (job.finished) return;
    job.state = JobState.running;
    _next(job);
    _changed(now: true);
  }

  void _next(TransferJob job) {
    while (!job.finished &&
        job._active < _maxParallel &&
        job._waiting.isNotEmpty) {
      job._active++;
      unawaited(_begin(job._waiting.removeFirst()));
    }
    if (!job.finished && job._active == 0 && job._waiting.isEmpty) {
      _finishJob(
        job,
        job.failures.isEmpty ? JobState.done : JobState.failed,
        job.failures.isEmpty ? null : job.failures.first,
      );
    }
  }

  Future<void> _begin(_Item item) async {
    final id = _newId();
    try {
      _items[id] = item;
      final source = item.source;
      if (source != null) {
        await source.open();
        if (item.job.finished) {
          await source.close();
          return;
        }
        _outgoing[id] = _Outgoing(source, item: item);
        link.sendBulkJson({
          'k': 'xf.put',
          'x': id,
          'dir': item.dir,
          'rel': item.relative,
          'size': item.size,
          'mtime': item.modified,
          'pol': item.policy.index,
        });
        return;
      }
      final parts = safeRelativeParts(item.relative);
      if (parts == null) throw const TransferException('name');
      final sink = _Sink(
        files,
        item.dir,
        parts,
        item.size,
        item.modified,
        item.policy,
      );
      final offset = await sink.open();
      if (offset == null) {
        item.job.skipped++;
        _settle(id);
        return;
      }
      if (item.job.finished) {
        await sink.abort(discard: true);
        return;
      }
      _incoming[id] = _Incoming(sink, item: item)..lastAck = offset;
      _count(item, offset);
      link.sendBulkJson({
        'k': 'xf.get',
        'x': id,
        'path': item.remotePath,
        'off': offset,
        'size': item.size,
        'mtime': item.modified,
      });
    } catch (e) {
      await _outgoing.remove(id)?.source.close();
      _settle(id, error: TransferException.codeOf(e));
    }
  }

  void _count(_Item item, int position) {
    final p = min(position, item.size);
    item.job.bytesDone += p - item.counted;
    item.counted = p;
    _changed();
  }

  void _settle(int id, {String? error}) {
    final item = _items.remove(id);
    if (item == null) return;
    final job = item.job;
    job._active--;
    if (error == null) {
      _count(item, item.size);
      job.filesDone++;
    } else {
      job.failures.add(error);
    }
    _next(job);
    _changed();
  }

  void _finishJob(TransferJob job, JobState state, [String? error]) {
    if (job.finished) return;
    job
      ..state = state
      ..error = error
      ..bytesPerSecond = 0
      .._waiting.clear();
    _changed(now: true);
  }

  void cancel(TransferJob job) {
    if (job.finished) return;
    _finishJob(job, JobState.cancelled);
    for (final id in [
      for (final e in _items.entries)
        if (e.value.job == job) e.key,
    ]) {
      _items.remove(id);
      link.sendBulkJson({'k': 'xf.stop', 'x': id});
      _drop(id, discard: true);
    }
  }

  void clearFinished() {
    jobs.removeWhere((j) => j.finished);
    _changed(now: true);
  }

  void _drop(int id, {required bool discard}) {
    final out = _outgoing.remove(id);
    if (out != null) {
      out.stopped = true;
      unawaited(out.source.close().catchError((_) {}));
    }
    final incoming = _incoming.remove(id);
    if (incoming != null) unawaited(incoming.sink.abort(discard: discard));
  }

  // --- Messaggi in arrivo ---

  /// Vero se il messaggio era del trasferimento file.
  bool handle(Uint8List message) {
    if (_disposed || message.isEmpty) return false;
    if (message[0] == LinkMsg.fileChunk) {
      _onChunk(message);
      return true;
    }
    if (message[0] != LinkMsg.json) return false;
    final m = SessionLink.decodeJson(message);
    final kind = m?['k'];
    if (m == null || kind is! String) return false;
    if (kind.startsWith('fs.')) {
      unawaited(_onFs(kind, m));
      return true;
    }
    if (!kind.startsWith('xf.')) return false;
    final id = m['x'];
    if (id is! int) return true;
    switch (kind) {
      case 'xf.put':
        unawaited(_onPut(id, m));
      case 'xf.get':
        unawaited(_onGet(id, m));
      case 'xf.go':
        final out = _outgoing[id];
        final offset = m['off'];
        if (out == null || offset is! int || offset > out.source.size) break;
        out.offset = out.acked = max(0, offset);
        if (out.item != null) _count(out.item!, offset);
        unawaited(_pump(id, out));
      case 'xf.skip':
        _items[id]?.job.skipped++;
        _drop(id, discard: false);
        _settle(id);
      case 'xf.ack':
        final out = _outgoing[id];
        final offset = m['off'];
        if (out == null || offset is! int) break;
        out.acked = offset;
        if (out.item != null) _count(out.item!, offset);
      case 'xf.end':
        unawaited(_onEnd(id));
      case 'xf.done':
        _drop(id, discard: false);
        _settle(id);
      case 'xf.err':
        _drop(id, discard: false);
        _settle(id, error: m['err'] as String? ?? 'io');
      case 'xf.stop':
        _drop(id, discard: true);
        _settle(id, error: 'cancelled');
    }
    return true;
  }

  Future<void> _onFs(String kind, Map<String, dynamic> m) async {
    final id = m['id'];
    if (id is! int) return;
    if (kind == 'fs.r') {
      final call = _calls[id];
      if (call == null || call.isCompleted) return;
      final entries = m['entries'];
      if (entries is List) {
        final all = _pages.putIfAbsent(id, () => [])..addAll(entries);
        if (m['more'] == true) return;
        m['entries'] = all;
      }
      call.complete(m);
      return;
    }
    void reply(Map<String, dynamic> body) =>
        link.sendBulkJson({'k': 'fs.r', 'id': id, ...body});
    try {
      if (!_browsable) throw const TransferException('unsupported');
      if (!await authorize()) throw const TransferException('refused');
      final path = m['path'] as String? ?? '';
      switch (kind) {
        case 'fs.list':
          final listing = await files.list(path);
          _sendPages(
            reply,
            [for (final e in listing.entries) e.toJson()],
            {
              'path': listing.path,
              'parent': listing.parent,
              'sep': listing.separator,
            },
          );
        case 'fs.tree':
          final tree = await files.tree(path);
          _sendPages(reply, [
            for (final f in tree) [f.path, f.relative, f.size, f.modified],
          ], const {});
        case 'fs.mkdir':
          final name = _singleName(m['name']);
          await Directory(_join(path, name)).create();
          reply(const {});
        case 'fs.rename':
          final target = _join(File(path).parent.path, _singleName(m['name']));
          if (await FileSystemEntity.type(target) !=
              FileSystemEntityType.notFound) {
            throw const TransferException('exists');
          }
          if (await FileSystemEntity.isDirectory(path)) {
            await Directory(path).rename(target);
          } else {
            await File(path).rename(target);
          }
          reply(const {});
        case 'fs.delete':
          await files.delete(path);
          reply(const {});
        default:
          throw const TransferException('unsupported');
      }
    } catch (e) {
      reply({'err': TransferException.codeOf(e)});
    }
  }

  static String _singleName(Object? value) {
    final parts = value is String ? safeRelativeParts(value) : null;
    if (parts == null || parts.length != 1) {
      throw const TransferException('name');
    }
    return parts.first;
  }

  static String _join(String dir, String name) =>
      dir.endsWith(Platform.pathSeparator)
      ? '$dir$name'
      : '$dir${Platform.pathSeparator}$name';

  void _sendPages(
    void Function(Map<String, dynamic>) reply,
    List<List<Object?>> entries,
    Map<String, dynamic> extra,
  ) {
    const page = 400;
    for (var i = 0; ; i += page) {
      final end = min(i + page, entries.length);
      final more = end < entries.length;
      reply({...extra, 'entries': entries.sublist(i, end), 'more': more});
      if (!more) return;
    }
  }

  Future<void> _onPut(int id, Map<String, dynamic> m) async {
    try {
      final relative = m['rel'];
      final size = m['size'];
      final parts = relative is String ? safeRelativeParts(relative) : null;
      if (parts == null || size is! int || size < 0) {
        throw const TransferException('name');
      }
      final dir = m['dir'] as String? ?? '';
      // Una cartella precisa la può indicare solo chi può sfogliare.
      final offered = dir.isEmpty || !_browsable;
      if (!await authorize(offer: offered ? parts.last : null)) {
        throw const TransferException('refused');
      }
      final policy = m['pol'];
      final sink = _Sink(
        files,
        offered ? await files.inbox() : dir,
        parts,
        size,
        m['mtime'] is int ? m['mtime'] as int : 0,
        policy is int && policy >= 0 && policy < ConflictPolicy.values.length
            ? ConflictPolicy.values[policy]
            : ConflictPolicy.rename,
      );
      final offset = await sink.open();
      if (offset == null) {
        link.sendBulkJson({'k': 'xf.skip', 'x': id});
        return;
      }
      if (_disposed) {
        await sink.abort(discard: false);
        return;
      }
      _incoming[id] = _Incoming(sink)..lastAck = offset;
      link.sendBulkJson({'k': 'xf.go', 'x': id, 'off': offset});
    } catch (e) {
      _sendError(id, e);
    }
  }

  Future<void> _onGet(int id, Map<String, dynamic> m) async {
    try {
      if (!_browsable) throw const TransferException('unsupported');
      if (!await authorize()) throw const TransferException('refused');
      final path = m['path'] as String? ?? '';
      final stat = await FileStat.stat(path);
      if (stat.type != FileSystemEntityType.file) {
        throw const TransferException('notfound');
      }
      final modified = stat.modified.millisecondsSinceEpoch;
      if (stat.size != m['size'] || modified != m['mtime']) {
        throw const TransferException('changed');
      }
      final source = DiskSource(path, '', stat.size, modified);
      await source.open();
      if (_disposed) {
        await source.close();
        return;
      }
      final offset = m['off'];
      final out = _outgoing[id] = _Outgoing(source);
      out.offset = out.acked = offset is int ? offset.clamp(0, stat.size) : 0;
      unawaited(_pump(id, out));
    } catch (e) {
      _sendError(id, e);
    }
  }

  void _sendError(int id, Object error) => link.sendBulkJson({
    'k': 'xf.err',
    'x': id,
    'err': TransferException.codeOf(error),
  });

  Future<void> _pump(int id, _Outgoing out) async {
    try {
      final size = out.source.size;
      // Il blocco successivo si legge mentre parte quello prima: su un
      // telefono occupato con il video ogni attesa costa qualche ms.
      Future<Uint8List> read(int at) =>
          out.source.read(at, min(_readBlock, size - at))..ignore();
      var block = Uint8List(0);
      var used = 0;
      Future<Uint8List>? ahead;
      final busy = Stopwatch()..start();
      while (out.offset < size) {
        if (out.stopped || _disposed) return;
        // Il file aspetta: in coda c'è al massimo un decimo di secondo di
        // dati e chi riceve deve aver scritto i precedenti.
        if (link.bulkPending > link.bulkWindowBytes ||
            out.offset - out.acked > _maxUnacked) {
          await Future<void>.delayed(const Duration(milliseconds: 4));
          continue;
        }
        if (used == block.length) {
          block = await (ahead ?? read(out.offset));
          used = 0;
          if (out.stopped || _disposed) return;
          if (block.isEmpty) throw const TransferException('changed');
          final after = out.offset + block.length;
          ahead = after < size ? read(after) : null;
          busy.reset();
        } else if (busy.elapsedMilliseconds >= 3) {
          // Lascia passare video e comandi.
          await Future<void>.delayed(Duration.zero);
          busy.reset();
          continue;
        }
        final end = min(used + _chunk, block.length);
        final data = Uint8List.sublistView(block, used, end);
        used = end;
        final message = Uint8List(13 + data.length);
        ByteData.sublistView(message)
          ..setUint8(0, LinkMsg.fileChunk)
          ..setUint32(1, id)
          ..setUint64(5, out.offset);
        message.setRange(13, message.length, data);
        link.sendBulk(message);
        out.offset += data.length;
      }
      link.sendBulkJson({'k': 'xf.end', 'x': id});
    } catch (e) {
      if (out.stopped || _disposed) return;
      _sendError(id, e);
      _drop(id, discard: false);
      _settle(id, error: TransferException.codeOf(e));
    }
  }

  void _onChunk(Uint8List message) {
    if (message.length < 13) return;
    final bd = ByteData.sublistView(message);
    final id = bd.getUint32(1);
    final incoming = _incoming[id];
    if (incoming == null) return;
    final sink = incoming.sink;
    sink.add(bd.getUint64(5), Uint8List.sublistView(message, 13), () {
      if (_disposed || _incoming[id] != incoming) return;
      if (incoming.item != null) _count(incoming.item!, sink.written);
      if (sink.written - incoming.lastAck >= _ackEvery) {
        incoming.lastAck = sink.written;
        link.sendBulkJson({'k': 'xf.ack', 'x': id, 'off': sink.written});
      }
    });
  }

  Future<void> _onEnd(int id) async {
    final incoming = _incoming[id];
    if (incoming == null) return;
    try {
      final path = await incoming.sink.finish();
      if (_incoming[id] == incoming) _incoming.remove(id);
      incoming.item?.job.savedPath = path;
      link.sendBulkJson({'k': 'xf.done', 'x': id});
      if (incoming.item == null) onReceived?.call(path);
      _settle(id);
    } catch (e) {
      _incoming.remove(id);
      await incoming.sink.abort(discard: false);
      _sendError(id, e);
      _settle(id, error: TransferException.codeOf(e));
    }
  }

  /// Un file mandato dall'altro dispositivo è arrivato.
  void Function(String path)? onReceived;

  /// Chiusura della sessione: i file a metà restano per riprendere dopo.
  @override
  void dispose() {
    for (final job in jobs) {
      if (!job.finished) {
        job
          ..state = JobState.failed
          ..error = 'offline';
      }
    }
    for (final id in {..._outgoing.keys, ..._incoming.keys}) {
      _drop(id, discard: false);
    }
    for (final call in _calls.values) {
      if (!call.isCompleted) {
        call.completeError(const TransferException('offline'));
      }
    }
    _calls.clear();
    _disposed = true;
    _notifyTimer?.cancel();
    super.dispose();
  }
}
