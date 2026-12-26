import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../file_transfer.dart';
import '../remote_tools.dart';
import 'kit.dart';
import 'session_views.dart';

/// Un disco da sfogliare: quello di questo PC o quello remoto.
abstract class FileSide {
  Future<FsListing> list(String path);
  Future<void> makeFolder(String parent, String name);
  Future<void> rename(String path, String name);
  Future<void> remove(String path);
}

class RemoteSide extends FileSide {
  RemoteSide(this._transfers);
  final FileTransferService _transfers;
  @override
  Future<FsListing> list(String path) => _transfers.list(path);
  @override
  Future<void> makeFolder(String parent, String name) =>
      _transfers.makeFolder(parent, name);
  @override
  Future<void> rename(String path, String name) =>
      _transfers.rename(path, name);
  @override
  Future<void> remove(String path) => _transfers.remove(path);
}

class LocalSide extends FileSide {
  LocalSide(this._files);
  final DiskFiles _files;

  static String _checked(String name) {
    final parts = safeRelativeParts(name);
    if (parts == null || parts.length != 1 || parts.single != name) {
      throw const TransferException('name');
    }
    return name;
  }

  @override
  Future<FsListing> list(String path) => _files.list(path);

  @override
  Future<void> makeFolder(String parent, String name) async {
    final dir = Directory('$parent${Platform.pathSeparator}${_checked(name)}');
    if (await dir.exists()) throw const TransferException('exists');
    await dir.create();
  }

  @override
  Future<void> rename(String path, String name) async {
    final target =
        '${File(path).parent.path}${Platform.pathSeparator}${_checked(name)}';
    // Cambiare solo maiuscole e minuscole è permesso.
    if (target.toLowerCase() != path.toLowerCase() &&
        await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw const TransferException('exists');
    }
    await FileSystemEntity.isDirectory(path)
        ? await Directory(path).rename(target)
        : await File(path).rename(target);
  }

  @override
  Future<void> remove(String path) => _files.delete(path);
}

enum _Order { name, size, date }

/// Contenuto di una cartella con selezione e comandi.
class FilePane extends StatefulWidget {
  const FilePane({
    super.key,
    required this.title,
    required this.side,
    required this.sendLabel,
    required this.sendIcon,
    required this.onSend,
    this.onPath,
    this.trash = false,
  });

  final String title;
  final FileSide side;
  final String sendLabel;
  final IconData sendIcon;
  final void Function(List<String> paths) onSend;
  final ValueChanged<String>? onPath;

  /// L'eliminazione passa dal cestino.
  final bool trash;

  @override
  State<FilePane> createState() => FilePaneState();
}

class FilePaneState extends State<FilePane> {
  FsListing? _listing;
  String? _error;
  bool _loading = false;
  int _request = 0;
  _Order _order = _Order.name;
  bool _descending = false;
  final Set<String> _selected = {};
  final TextEditingController _path = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(open(''));
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> open(String path) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final listing = await widget.side.list(path);
      if (!mounted || request != _request) return;
      final same = listing.path == _listing?.path;
      _listing = listing;
      _path.text = listing.path;
      if (same) {
        final names = {for (final e in listing.entries) listing.pathOf(e)};
        _selected.removeWhere((p) => !names.contains(p));
      } else {
        _selected.clear();
      }
      widget.onPath?.call(listing.path);
    } catch (e) {
      if (!mounted || request != _request) return;
      _error = errorText(TransferException.codeOf(e));
    }
    setState(() => _loading = false);
  }

  Future<void> refresh() => open(_listing?.path ?? '');

  Future<void> _do(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) toast(context, errorText(TransferException.codeOf(e)));
    }
    if (mounted) await refresh();
  }

  Future<void> _newFolder() async {
    final parent = _listing?.path ?? '';
    final name = await askText(context, title: tr('Nuova cartella'));
    if (name != null && mounted) {
      await _do(() => widget.side.makeFolder(parent, name));
    }
  }

  Future<void> _rename() async {
    final path = _selected.single;
    final old = path.split(RegExp(r'[/\\]')).last;
    final name = await askText(context, title: tr('Rinomina'), initial: old);
    if (name == null || name == old || !mounted) return;
    await _do(() => widget.side.rename(path, name));
  }

  Future<void> _delete() async {
    final paths = _selected.toList();
    final names = [for (final p in paths) p.split(RegExp(r'[/\\]')).last];
    final ok = await confirmAction(
      context,
      title: tr('Elimina'),
      text:
          '${names.take(5).join('\n')}'
          '${names.length > 5 ? '\n+${names.length - 5}' : ''}\n\n'
          '${widget.trash ? tr('Finiscono nel cestino di quel PC.') : tr('L\'eliminazione è definitiva.')}',
      action: tr('Elimina'),
    );
    if (!ok || !mounted) return;
    await _do(() async {
      for (final p in paths) {
        await widget.side.remove(p);
      }
    });
  }

  List<FsEntry> _sorted(FsListing listing) {
    final list = listing.entries.toList();
    // La pagina iniziale ha già il suo ordine.
    if (listing.path.isEmpty) return list;
    final sign = _descending ? -1 : 1;
    list.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      final by = switch (_order) {
        _Order.name => 0,
        _Order.size => a.size.compareTo(b.size),
        _Order.date => a.modified.compareTo(b.modified),
      };
      return sign *
          (by != 0 ? by : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    });
    return list;
  }

  static String folderName(String name) => switch (name) {
    'Desktop' => tr('Desktop'),
    'Documents' => tr('Documenti'),
    'Downloads' => tr('Download'),
    'Pictures' => tr('Immagini'),
    'Videos' => tr('Filmati'),
    'Music' => tr('Musica'),
    _ => name,
  };

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    final atHome = listing == null || listing.path.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: UiLabel(widget.title)),
            _tool(
              Icons.home_outlined,
              tr('Pagina iniziale'),
              atHome ? null : () => open(''),
            ),
            _tool(
              Icons.arrow_upward_rounded,
              tr('Cartella superiore'),
              atHome ? null : () => open(listing.parent ?? ''),
            ),
            _tool(
              Icons.create_new_folder_outlined,
              tr('Nuova cartella'),
              atHome ? null : _newFolder,
            ),
            _tool(Icons.refresh_rounded, tr('Aggiorna'), refresh),
            PopupMenuButton<_Order>(
              tooltip: tr('Ordina'),
              color: Ui.surfaceAlt,
              icon: const Icon(Icons.sort_rounded, size: 18),
              onSelected: (o) => setState(() {
                _descending = o == _order ? !_descending : o != _Order.name;
                _order = o;
              }),
              itemBuilder: (_) => [
                for (final (o, label) in [
                  (_Order.name, tr('Nome')),
                  (_Order.size, tr('Dimensione')),
                  (_Order.date, tr('Data')),
                ])
                  CheckedPopupMenuItem(
                    value: o,
                    checked: o == _order,
                    child: Text(label, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ],
        ),
        TextField(
          controller: _path,
          style: Ui.mono.copyWith(fontSize: 12),
          autocorrect: false,
          decoration: InputDecoration(hintText: tr('Percorso')),
          onSubmitted: (text) => open(text.trim()),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 2,
          child: _loading
              ? const LinearProgressIndicator(
                  color: Ui.accent,
                  backgroundColor: Ui.line,
                )
              : null,
        ),
        if (_error case final text?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: UiNote(text, color: Ui.warn),
          ),
        Expanded(
          child: listing == null
              ? const SizedBox()
              : listing.entries.isEmpty
              ? Center(
                  child: Text(
                    tr('Cartella vuota'),
                    style: const TextStyle(fontSize: 12.5, color: Ui.muted),
                  ),
                )
              : _list(listing),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _selected.isEmpty
                    ? null
                    : () {
                        widget.onSend(_selected.toList());
                        setState(_selected.clear);
                      },
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                icon: Icon(widget.sendIcon, size: 17),
                label: Text(
                  _selected.isEmpty
                      ? widget.sendLabel
                      : '${widget.sendLabel} (${_selected.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            _tool(
              Icons.drive_file_rename_outline_rounded,
              tr('Rinomina'),
              _selected.length == 1 && !atHome ? _rename : null,
            ),
            _tool(
              Icons.delete_outline_rounded,
              tr('Elimina'),
              _selected.isNotEmpty && !atHome ? _delete : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _tool(IconData icon, String tip, VoidCallback? onTap) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: onTap,
    icon: Icon(icon, size: 18),
  );

  Widget _list(FsListing listing) {
    final entries = _sorted(listing);
    return ListView.builder(
      itemCount: entries.length,
      itemExtent: 46,
      itemBuilder: (_, i) {
        final e = entries[i];
        final path = listing.pathOf(e);
        final selected = _selected.contains(path);
        void toggle() => setState(
          () => selected ? _selected.remove(path) : _selected.add(path),
        );
        final detail = [
          if (!e.isFolder) sizeText(e.size),
          if (e.modified > 0)
            dateText(DateTime.fromMillisecondsSinceEpoch(e.modified)),
        ].join(' · ');
        return Material(
          color: selected
              ? Ui.accent.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: e.isFolder ? () => open(path) : toggle,
            onLongPress: toggle,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Icon(
                  switch (e.kind) {
                    FsKind.drive => Icons.storage_rounded,
                    FsKind.folder => Icons.folder_rounded,
                    FsKind.file => Icons.insert_drive_file_outlined,
                  },
                  size: 18,
                  color: e.isFolder ? Ui.accent : Ui.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        listing.path.isEmpty ? folderName(e.name) : e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (detail.isNotEmpty)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Ui.muted),
                        ),
                    ],
                  ),
                ),
                if (e.kind != FsKind.drive)
                  Checkbox(
                    value: selected,
                    visualDensity: VisualDensity.compact,
                    onChanged: (_) => toggle(),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Gestore dei file: su PC i due dischi affiancati, su telefono solo quello
/// remoto più il tasto per mandare file scelti qui.
class FileManagerView extends StatefulWidget {
  const FileManagerView(
    this.tools, {
    super.key,
    this.local,
    required this.onPick,
    this.onOpen,
  });

  final RemoteTools tools;

  /// Disco di questo dispositivo, null se non si può sfogliare.
  final DiskFiles? local;

  /// Fa scegliere dei file da mandare nella cartella indicata.
  final Future<void> Function(String remoteDir, ConflictPolicy policy) onPick;
  final void Function(String savedPath)? onOpen;

  @override
  State<FileManagerView> createState() => _FileManagerViewState();
}

class _FileManagerViewState extends State<FileManagerView> {
  final GlobalKey<FilePaneState> _remotePane = GlobalKey();
  final GlobalKey<FilePaneState> _localPane = GlobalKey();
  late final RemoteSide _remote = RemoteSide(widget.tools.transfers);
  late final LocalSide? _local = widget.local == null
      ? null
      : LocalSide(widget.local!);
  String _remoteDir = '';
  String _localDir = '';
  ConflictPolicy _policy = ConflictPolicy.rename;
  final Set<TransferJob> _done = {};

  FileTransferService get _transfers => widget.tools.transfers;

  @override
  void initState() {
    super.initState();
    _done.addAll(_transfers.jobs.where((j) => j.finished));
    _transfers.addListener(_onTransfers);
  }

  @override
  void dispose() {
    _transfers.removeListener(_onTransfers);
    super.dispose();
  }

  /// Finito un invio, la cartella di arrivo mostra subito i file nuovi.
  void _onTransfers() {
    for (final j in _transfers.jobs) {
      if (!j.finished || !_done.add(j) || j.state != JobState.done) continue;
      (j.upload ? _remotePane : _localPane).currentState?.refresh();
    }
  }

  Future<void> _download(List<String> paths) async {
    final dir = _localDir.isNotEmpty
        ? _localDir
        : await _transfers.files.inbox();
    if (mounted) _transfers.download(paths, dir, policy: _policy);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tools,
    builder: (context, _) {
      final info = widget.tools.remote;
      if (info != null && !info.permissions.files) {
        return Center(
          child: UiNote(
            tr('L\'altro dispositivo non permette il trasferimento di file.'),
            color: Ui.warn,
          ),
        );
      }
      if (info == null || !info.canBrowse) {
        return SingleChildScrollView(
          child: SendFilesView(
            widget.tools,
            onPick: () => widget.onPick('', ConflictPolicy.rename),
            onOpen: widget.onOpen,
          ),
        );
      }
      final remote = FilePane(
        key: _remotePane,
        title: info.name.isEmpty ? tr('PC remoto') : info.name,
        side: _remote,
        sendLabel: tr('Scarica'),
        sendIcon: Icons.download_rounded,
        onSend: (paths) => unawaited(_download(paths)),
        onPath: (p) => _remoteDir = p,
        trash: true,
      );
      final local = _local;
      final busy = _transfers.jobs.isNotEmpty;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.tools.pendingOffer case final name?) ...[
            UiQuestion(
              title: tr('File in arrivo'),
              text: tr('L\'altro dispositivo vuole mandarti {name}.', {
                'name': name,
              }),
              onAnswer: widget.tools.answerOffer,
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: local == null
                ? remote
                : Row(
                    children: [
                      Expanded(
                        child: FilePane(
                          key: _localPane,
                          title: tr('Questo PC'),
                          side: local,
                          sendLabel: tr('Invia'),
                          sendIcon: Icons.arrow_forward_rounded,
                          onSend: (paths) => _transfers.uploadPaths(
                            paths,
                            _remoteDir,
                            policy: _policy,
                          ),
                          onPath: (p) => _localDir = p,
                          trash: true,
                        ),
                      ),
                      const VerticalDivider(width: 28, color: Ui.line),
                      Expanded(child: remote),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (local == null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        unawaited(widget.onPick(_remoteDir, _policy)),
                    style: Ui.outlined(),
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: Text(
                      tr('Manda file qui'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
              else
                Expanded(
                  child: Text(
                    tr('Se il file esiste già'),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12, color: Ui.muted),
                  ),
                ),
              const SizedBox(width: 10),
              DropdownButton<ConflictPolicy>(
                value: _policy,
                underline: const SizedBox(),
                dropdownColor: Ui.surfaceAlt,
                style: const TextStyle(fontSize: 12.5, color: Ui.text),
                onChanged: (v) => setState(() => _policy = v ?? _policy),
                items: [
                  for (final (p, label) in [
                    (ConflictPolicy.rename, tr('Tieni entrambi')),
                    (ConflictPolicy.overwrite, tr('Sovrascrivi')),
                    (ConflictPolicy.skip, tr('Salta')),
                  ])
                    DropdownMenuItem(value: p, child: Text(label)),
                ],
              ),
            ],
          ),
          if (busy)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 150),
              child: SingleChildScrollView(
                child: TransfersView(_transfers, onOpen: widget.onOpen),
              ),
            ),
        ],
      );
    },
  );
}
