import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../key_combos.dart';
import '../qr_code.dart';
import '../reconnect.dart';
import '../remote_tools.dart';
import '../saved_scripts.dart';
import '../whiteboard.dart';
import 'kit.dart';

/// Stato del PC controllato e programmi in esecuzione, aggiornati da soli.
class SystemView extends StatefulWidget {
  const SystemView(this.tools, {super.key});
  final RemoteTools tools;

  @override
  State<SystemView> createState() => _SystemViewState();
}

class _SystemViewState extends State<SystemView> {
  final TextEditingController _query = TextEditingController();
  Timer? _timer;
  bool _processes = false;
  bool _byCpu = false;
  bool _asking = false;
  Map<String, dynamic>? _info;
  List<Map<String, dynamic>>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      // Dopo un no non si insiste: decide chi guarda, con «Riprova».
      if (_error != 'refused') unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_asking) return;
    _asking = true;
    final processes = _processes;
    final reply = await widget.tools.system(
      processes ? SystemQuery.processes : SystemQuery.overview,
    );
    _asking = false;
    if (!mounted) return;
    if (processes != _processes) {
      // Scheda cambiata mentre si aspettava: serve l'altra risposta.
      unawaited(_refresh());
      return;
    }
    setState(() {
      _error = reply['err'] is String ? reply['err'] as String : null;
      if (_error != null) return;
      if (processes) {
        _list = [
          if (reply['list'] is List)
            for (final p in reply['list'] as List)
              if (p is Map<String, dynamic> &&
                  p['pid'] is int &&
                  p['name'] is String)
                p,
        ];
      } else {
        _info = reply;
      }
    });
  }

  void _show(bool processes) {
    if (_processes == processes) return;
    setState(() {
      _processes = processes;
      _error = null;
    });
    unawaited(_refresh());
  }

  Future<void> _end(Map<String, dynamic> p) async {
    final ok = await confirmAction(
      context,
      title: tr('Chiudi {name}', {'name': '${p['name']}'}),
      text: tr(
        'Il programma si chiude subito: quello che non è salvato va perso.',
      ),
      action: tr('Chiudi programma'),
    );
    if (!ok) return;
    final error = await widget.tools.command(RemoteCommand.endTask, {
      'pid': p['pid'],
      'name': p['name'],
    });
    if (!mounted) return;
    if (error != null) {
      toast(context, errorText(error));
      return;
    }
    setState(() => _list?.remove(p));
    unawaited(_refresh());
  }

  static num _num(Object? v) => v is num ? v : 0;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: false, label: Text(tr('Stato'))),
          ButtonSegment(value: true, label: Text(tr('Programmi'))),
        ],
        selected: {_processes},
        onSelectionChanged: (s) => _show(s.first),
      ),
      const SizedBox(height: 12),
      if (_error case final code?) ...[
        UiNote(
          code == 'refused'
              ? tr('Il PC controllato ha spento i comandi.')
              : errorText(code),
          color: Ui.warn,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              setState(() => _error = null);
              unawaited(_refresh());
            },
            child: Text(tr('Riprova')),
          ),
        ),
        const SizedBox(height: 4),
      ],
      Expanded(child: _processes ? _programs() : _overview()),
    ],
  );

  Widget _waiting() => _error != null
      ? const SizedBox()
      : const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );

  Widget _overview() {
    final i = _info;
    if (i == null) return _waiting();
    final ram = _num(i['ram']);
    final used = ram - _num(i['ramFree']);
    final uptime = _num(i['uptime']).toInt();
    final days = uptime ~/ 86400;
    final battery = _num(i['battery']).toInt();
    String text(String key) => i[key] is String ? i[key] as String : '';
    final ips = i['ips'] is List ? (i['ips'] as List).join(', ') : '';
    return ListView(
      children: [
        _meter(
          tr('Processore'),
          _num(i['load']) / 100,
          '${_num(i['load']).round()}%',
        ),
        if (ram > 0)
          _meter(
            tr('Memoria'),
            used / ram,
            '${sizeText(used)} / ${sizeText(ram)}',
          ),
        if (i['disks'] is List)
          for (final d in i['disks'] as List)
            if (d is Map && _num(d['total']) > 0)
              _meter(
                tr('Disco {name}', {'name': '${d['name']}'}),
                1 - _num(d['free']) / _num(d['total']),
                tr('{size} liberi', {'size': sizeText(_num(d['free']))}),
              ),
        const SizedBox(height: 8),
        _line(tr('Nome del PC'), text('computer')),
        _line(tr('Utente'), text('user')),
        _line('Windows', text('os')),
        _line(tr('Modello'), text('model')),
        _line(tr('Processore'), text('cpu')),
        _line(
          tr('Acceso da'),
          days > 0
              ? tr('{n} giorni, {time}', {
                  'n': days,
                  'time': durationText(uptime % 86400),
                })
              : durationText(uptime),
        ),
        if (battery >= 0)
          _line(
            tr('Batteria'),
            i['charging'] == true
                ? tr('{n}%, in carica', {'n': battery})
                : '$battery%',
          ),
        _line(tr('Indirizzi IP'), ips),
      ],
    );
  }

  Widget _meter(String label, num share, String value) {
    final part = share.clamp(0, 1).toDouble();
    return Semantics(
      label: '$label, $value',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  value,
                  style: const TextStyle(fontSize: 12, color: Ui.muted),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: part,
                minHeight: 7,
                backgroundColor: Ui.surfaceAlt,
                color: part > 0.9 ? Ui.danger : Ui.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(String label, String value) => value.isEmpty
      ? const SizedBox()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 108,
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 12.5, color: Ui.muted),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SelectableText(
                  value,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
        );

  Widget _programs() {
    final list = _list;
    if (list == null) return _waiting();
    final query = _query.text.trim().toLowerCase();
    final shown =
        [
          for (final p in list)
            if ('${p['name']}'.toLowerCase().contains(query)) p,
        ]..sort((a, b) {
          final key = _byCpu ? 'cpu' : 'mem';
          return _num(b[key]).compareTo(_num(a[key]));
        });
    final can = widget.tools.remote?.permissions.commands ?? false;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: tr('Cerca un programma'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() => _byCpu = !_byCpu),
              child: Text(_byCpu ? tr('Per CPU') : tr('Per memoria')),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemExtent: 46,
            itemBuilder: (_, i) {
              final p = shown[i];
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${_num(p['cpu']).toStringAsFixed(1)}%',
                    style: const TextStyle(fontSize: 12, color: Ui.muted),
                  ),
                  SizedBox(
                    width: 74,
                    child: Text(
                      sizeText(_num(p['mem'])),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12, color: Ui.muted),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Chiudi programma'),
                    visualDensity: VisualDensity.compact,
                    onPressed: can ? () => unawaited(_end(p)) : null,
                    icon: const Icon(Icons.close_rounded, size: 17),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Scorciatoie di Windows e testo degli appunti scritto come tasti.
class KeysView extends StatelessWidget {
  const KeysView({super.key, required this.onKeys, required this.onText});
  final ValueChanged<List<int>> onKeys;
  final ValueChanged<String> onText;

  static const int maxText = 5000;

  Future<void> _type(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!context.mounted) return;
    if (text.isEmpty) {
      toast(context, tr('Negli appunti non c\'è testo.'));
      return;
    }
    if (text.length > maxText) {
      toast(
        context,
        tr('Testo troppo lungo: al massimo {n} caratteri.', {'n': maxText}),
      );
      return;
    }
    onText(text);
  }

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      UiLabel(tr('Tasti da mandare al PC')),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          for (final k in KeyCombo.all)
            OutlinedButton(
              onPressed: () => onKeys(k.keys),
              style: Ui.outlined().copyWith(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(k.label == 'Stamp' ? tr('Stamp') : k.label),
            ),
        ],
      ),
      const SizedBox(height: 18),
      UiTile(
        icon: Icons.keyboard_alt_outlined,
        title: tr('Scrivi il testo degli appunti'),
        subtitle: tr(
          'Lo batte un tasto alla volta: funziona anche dove incollare è vietato, come nelle finestre di accesso.',
        ),
        onTap: () => unawaited(_type(context)),
      ),
    ],
  );
}

/// Colori della penna e pulsante per cancellare i segni.
class PenBar extends StatefulWidget {
  const PenBar(this.pen, {super.key, this.onClose});
  final WhiteboardPen pen;
  final VoidCallback? onClose;

  @override
  State<PenBar> createState() => _PenBarState();
}

class _PenBarState extends State<PenBar> {
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, c) in WhiteboardPen.colors.indexed)
        Semantics(
          button: true,
          selected: widget.pen.color == c,
          label: tr('Colore {n}', {'n': i + 1}),
          child: InkResponse(
            radius: 20,
            onTap: () => setState(() => widget.pen.color = c),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Color(0xFF000000 | c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.pen.color == c ? Ui.text : Ui.line,
                    width: widget.pen.color == c ? 3 : 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      IconButton(
        tooltip: tr('Cancella i segni'),
        onPressed: widget.pen.clear,
        icon: const Icon(Icons.layers_clear_outlined, size: 20),
      ),
      if (widget.onClose != null)
        IconButton(
          tooltip: tr('Smetti di disegnare'),
          onPressed: widget.onClose,
          icon: const Icon(Icons.close_rounded, size: 20),
        ),
    ],
  );
}

/// Codice dell'app di autenticazione chiesto dal PC controllato.
class CodePrompt extends StatefulWidget {
  const CodePrompt(this.tools, {super.key});
  final RemoteTools tools;

  @override
  State<CodePrompt> createState() => _CodePromptState();
}

class _CodePromptState extends State<CodePrompt> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _send() {
    if (_code.text.replaceAll(RegExp(r'\D'), '').length != 6) return;
    widget.tools.sendCode(_code.text);
    _code.clear();
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Ui.surfaceAlt,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Ui.accent.withValues(alpha: 0.5)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('Codice di verifica'),
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'Il PC chiede il codice a 6 cifre della sua app di autenticazione.',
          ),
          style: const TextStyle(fontSize: 12.5, height: 1.35),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 7,
                style: Ui.mono.copyWith(fontSize: 20, letterSpacing: 4),
                decoration: const InputDecoration(
                  counterText: '',
                  hintText: '000 000',
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(onPressed: _send, child: Text(tr('Verifica'))),
          ],
        ),
        if (widget.tools.codeWrong) ...[
          const SizedBox(height: 10),
          UiNote(
            tr('Codice sbagliato o già usato. Aspetta quello nuovo e riprova.'),
            color: Ui.danger,
          ),
        ],
      ],
    ),
  );
}

/// Si sta provando a ricollegarsi da soli.
class ReconnectBanner extends StatelessWidget {
  const ReconnectBanner(this.reconnector, {super.key, this.onStop});
  final Reconnector reconnector;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reconnector,
    builder: (context, _) {
      if (!reconnector.active) return const SizedBox();
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          decoration: BoxDecoration(
            color: Ui.warn.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Ui.warn.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Ui.warn,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  reconnector.reason == ReconnectReason.restart
                      ? tr(
                          'Il PC si sta riavviando: mi ricollego appena torna.',
                        )
                      : tr('Connessione caduta: provo a ricollegarmi.'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: () {
                  reconnector.stop();
                  onStop?.call();
                },
                style: TextButton.styleFrom(foregroundColor: Ui.warn),
                child: Text(tr('Annulla')),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Codice QR nero su bianco, come lo vogliono le fotocamere.
class QrView extends StatelessWidget {
  const QrView(this.text, {super.key, this.size = 200});
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final code = QrCode.encode(text);
    if (code == null) return const SizedBox();
    return Semantics(
      image: true,
      label: tr('Codice QR'),
      child: Container(
        width: size,
        height: size,
        color: const Color(0xFFFFFFFF),
        child: CustomPaint(painter: _QrPainter(code)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.code);
  final QrCode code;

  @override
  void paint(Canvas canvas, Size size) {
    // Quattro moduli bianchi attorno: senza, molte app non lo trovano.
    final step = (size.shortestSide / (code.size + 8)).floorToDouble();
    final from = (size.shortestSide - step * code.size) / 2;
    final paint = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var y = 0; y < code.size; y++) {
      for (var x = 0; x < code.size; x++) {
        if (!code.isDark(x, y)) continue;
        canvas.drawRect(
          Rect.fromLTWH(from + x * step, from + y * step, step, step),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.code != code;
}

/// Comandi pronti per la riga di comando.
class ScriptsButton extends StatelessWidget {
  const ScriptsButton({
    super.key,
    required this.scripts,
    required this.onRun,
    required this.typed,
  });
  final SavedScripts scripts;
  final ValueChanged<String> onRun;

  /// Quello che si sta scrivendo, da salvare.
  final String Function() typed;

  Future<void> _edit(BuildContext context, [SavedScript? old]) async {
    final result = await showDialog<(String, String)>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _ScriptDialog(
        name: old?.name ?? '',
        command: old?.command ?? typed(),
      ),
    );
    if (result != null) scripts.put(result.$1, result.$2, old: old);
  }

  Future<void> _open(BuildContext context) async {
    final action = await showDialog<Object>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: Ui.surface,
        scrollable: true,
        title: Text(
          tr('Comandi salvati'),
          style: const TextStyle(fontSize: 17),
        ),
        content: SizedBox(
          width: 400,
          child: ListenableBuilder(
            listenable: scripts,
            builder: (context, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (scripts.items.isEmpty)
                  Text(
                    tr(
                      'Salva qui i comandi che usi spesso, per eseguirli con un tocco.',
                    ),
                    style: const TextStyle(fontSize: 13, color: Ui.muted),
                  ),
                for (final s in scripts.items)
                  UiTile(
                    icon: Icons.play_arrow_rounded,
                    title: s.name,
                    subtitle: s.command.split('\n').first,
                    onTap: () => Navigator.of(context).pop(s.command),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: tr('Modifica'),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => unawaited(_edit(context, s)),
                          icon: const Icon(Icons.edit_outlined, size: 17),
                        ),
                        IconButton(
                          tooltip: tr('Elimina'),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => scripts.remove(s),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(_edit(context)),
            child: Text(tr('Nuovo comando')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: Ui.muted),
            child: Text(tr('Chiudi')),
          ),
        ],
      ),
    );
    if (action is String) onRun(action);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Comandi salvati'),
    onPressed: () => unawaited(_open(context)),
    icon: const Icon(Icons.bookmarks_outlined, size: 19),
  );
}

class _ScriptDialog extends StatefulWidget {
  const _ScriptDialog({required this.name, required this.command});
  final String name;
  final String command;

  @override
  State<_ScriptDialog> createState() => _ScriptDialogState();
}

class _ScriptDialogState extends State<_ScriptDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _command = TextEditingController(text: widget.command);

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Ui.surface,
    scrollable: true,
    title: Text(tr('Comando salvato'), style: const TextStyle(fontSize: 17)),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 4),
          TextField(
            controller: _name,
            autofocus: true,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(labelText: tr('Nome')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _command,
            minLines: 2,
            maxLines: 8,
            autocorrect: false,
            enableSuggestions: false,
            style: Ui.mono.copyWith(fontSize: 13),
            decoration: InputDecoration(labelText: tr('Comando PowerShell')),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: TextButton.styleFrom(foregroundColor: Ui.muted),
        child: Text(tr('Annulla')),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop((_name.text, _command.text)),
        child: Text(tr('Salva')),
      ),
    ],
  );
}
