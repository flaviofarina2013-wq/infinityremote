import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../file_transfer.dart';
import '../remote_tools.dart';
import '../saved_scripts.dart';
import '../session_link.dart';
import 'kit.dart';
import 'tool_views.dart';

/// Stato della protezione, con il codice da confrontare a voce quando nessuna
/// password può garantire che in mezzo non ci sia nessuno.
class SecurityNote extends StatelessWidget {
  const SecurityNote(this.link, {super.key});
  final SessionLink? link;

  @override
  Widget build(BuildContext context) {
    final current = link;
    if (current == null || !current.secure) {
      return UiNote(
        tr(
          'Connessione non cifrata: l\'altro dispositivo ha una versione vecchia. Aggiornalo per usare file, chat e strumenti.',
        ),
        icon: Icons.lock_open_rounded,
        color: Ui.warn,
      );
    }
    return UiNote(
      current.verified
          ? tr('Cifrata e verificata con la password.')
          : tr(
              'Cifrata. Codice di sicurezza {code}: deve essere uguale sui due schermi.',
              {'code': current.safetyCode},
            ),
      icon: Icons.lock_rounded,
      color: current.verified ? Ui.accent : Ui.info,
    );
  }
}

class ChatView extends StatefulWidget {
  const ChatView(this.tools, {super.key, this.autofocus = false});
  final RemoteTools tools;
  final bool autofocus;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    if (widget.tools.sendChat(_text.text)) _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tools,
    builder: (context, _) {
      final chat = widget.tools.chat;
      if (widget.tools.unread > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.tools.markRead();
        });
      }
      return Column(
        children: [
          Expanded(
            child: chat.isEmpty
                ? Center(
                    child: Text(
                      tr('Nessun messaggio.'),
                      style: const TextStyle(fontSize: 12.5, color: Ui.muted),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: chat.length,
                    itemBuilder: (_, i) => _bubble(chat[chat.length - 1 - i]),
                  ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  style: const TextStyle(fontSize: 13.5),
                  textInputAction: TextInputAction.send,
                  decoration: InputDecoration(
                    hintText: tr('Scrivi un messaggio'),
                  ),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: tr('Invia'),
                onPressed: _send,
                color: Ui.accent,
                icon: const Icon(Icons.send_rounded, size: 20),
              ),
            ],
          ),
        ],
      );
    },
  );

  Widget _bubble(ChatMessage m) {
    String two(int v) => v.toString().padLeft(2, '0');
    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.fromLTRB(m.mine ? 40 : 0, 3, m.mine ? 0 : 40, 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: m.mine ? Ui.accent.withValues(alpha: 0.14) : Ui.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(m.text, style: const TextStyle(fontSize: 13.5)),
            const SizedBox(height: 2),
            Text(
              '${two(m.at.hour)}:${two(m.at.minute)}',
              style: const TextStyle(fontSize: 10, color: Ui.muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Comandi al dispositivo controllato, secondo quello che ha concesso.
class CommandsView extends StatefulWidget {
  const CommandsView(this.tools, {super.key, this.onMessage});
  final RemoteTools tools;

  /// Dove mostrare l'esito, se non basta l'avviso in basso.
  final ValueChanged<String>? onMessage;

  @override
  State<CommandsView> createState() => _CommandsViewState();
}

class _CommandsViewState extends State<CommandsView> {
  bool _busy = false;

  void _say(String text) {
    if (!mounted) return;
    final show = widget.onMessage;
    show != null ? show(text) : toast(context, text);
  }

  Future<void> _run(
    String name, {
    Map<String, dynamic> args = const {},
    String? done,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await widget.tools.command(name, args);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      _say(errorText(error));
    } else if (done != null) {
      _say(done);
    }
  }

  Future<void> _runAfterConfirm(String name, String title, String text) async {
    final ok = await confirmAction(
      context,
      title: title,
      text: text,
      action: title,
    );
    if (ok && mounted) await _run(name, done: tr('Comando inviato'));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tools,
    builder: (context, _) {
      final info = widget.tools.remote;
      if (info == null) return const SizedBox();
      final p = info.permissions;
      final commands = p.commands && !_busy;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (info.monitors.length > 1) ...[
            UiLabel(tr('Schermi')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, m) in info.monitors.indexed)
                  ChoiceChip(
                    label: Text('${i + 1} · ${m.width}×${m.height}'),
                    selected: m.name == info.monitor,
                    showCheckmark: false,
                    selectedColor: Ui.accent,
                    backgroundColor: Ui.surfaceAlt,
                    side: const BorderSide(color: Ui.line),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: m.name == info.monitor ? Ui.onAccent : Ui.text,
                    ),
                    onSelected: _busy
                        ? null
                        : (_) => _run(
                            RemoteCommand.monitor,
                            args: {'name': m.name},
                          ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          if (info.os == 'Windows') ...[
            UiLabel(tr('Comandi')),
            const SizedBox(height: 4),
            if (!p.commands)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: UiNote(
                  tr('Il PC controllato ha spento i comandi.'),
                  color: Ui.warn,
                ),
              ),
            UiTile(
              icon: Icons.monitor_heart_outlined,
              title: tr('Gestione attività'),
              onTap: commands ? () => _run(RemoteCommand.taskManager) : null,
            ),
            UiTile(
              icon: Icons.lock_outline_rounded,
              title: tr('Blocca il PC'),
              onTap: commands
                  ? () => _runAfterConfirm(
                      RemoteCommand.lock,
                      tr('Blocca il PC'),
                      tr(
                        'La schermata di blocco non si può controllare da lontano: per rientrare serve qualcuno davanti al PC.',
                      ),
                    )
                  : null,
            ),
            UiTile(
              icon: Icons.restart_alt_rounded,
              title: tr('Riavvia'),
              onTap: commands
                  ? () => _runAfterConfirm(
                      RemoteCommand.restart,
                      tr('Riavvia'),
                      info.autostart
                          ? tr(
                              'Il PC si riavvia fra 10 secondi. Mi ricollego da solo appena qualcuno rientra in Windows.',
                            )
                          : tr(
                              'Il PC si riavvia fra 10 secondi e la sessione si chiude. Potrai ricollegarti solo se il programma parte da solo con Windows.',
                            ),
                    )
                  : null,
            ),
            if (info.caps.contains(RemoteCaps.sleep))
              UiTile(
                icon: Icons.bedtime_outlined,
                title: tr('Sospendi'),
                onTap: commands
                    ? () => _runAfterConfirm(
                        RemoteCommand.sleep,
                        tr('Sospendi'),
                        tr(
                          'La sessione si chiude. Per riaccenderlo da qui serve l\'accensione dalla rete.',
                        ),
                      )
                    : null,
              ),
            UiTile(
              icon: Icons.logout_rounded,
              title: tr('Disconnetti utente'),
              onTap: commands
                  ? () => _runAfterConfirm(
                      RemoteCommand.signOut,
                      tr('Disconnetti utente'),
                      tr(
                        'I programmi aperti si chiudono e il lavoro non salvato va perso. La sessione si chiude.',
                      ),
                    )
                  : null,
            ),
            UiTile(
              icon: Icons.power_settings_new_rounded,
              title: tr('Spegni'),
              color: Ui.danger,
              onTap: commands
                  ? () => _runAfterConfirm(
                      RemoteCommand.shutdown,
                      tr('Spegni'),
                      tr(
                        'Il PC si spegne fra 10 secondi e la sessione si chiude.',
                      ),
                    )
                  : null,
            ),
            UiTile(
              icon: Icons.cancel_outlined,
              title: tr('Annulla riavvio o spegnimento'),
              onTap: commands
                  ? () => _run(
                      RemoteCommand.cancelShutdown,
                      done: tr('Comando inviato'),
                    )
                  : null,
            ),
            const SizedBox(height: 10),
            UiLabel(tr('Privacy')),
            const SizedBox(height: 4),
            if (!p.privacy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: UiNote(
                  tr(
                    'Per usarla, attiva "Schermo privato" nei permessi del PC controllato.',
                  ),
                ),
              ),
            _privacyTile(
              info,
              icon: Icons.visibility_off_outlined,
              title: tr('Oscura lo schermo del PC'),
              value: info.screenHidden,
              hide: !info.screenHidden,
              block: info.inputBlocked,
            ),
            _privacyTile(
              info,
              icon: Icons.keyboard_hide_outlined,
              title: tr('Blocca mouse e tastiera del PC'),
              value: info.inputBlocked,
              hide: info.screenHidden,
              block: !info.inputBlocked,
            ),
          ],
        ],
      );
    },
  );

  Widget _privacyTile(
    RemoteInfo info, {
    required IconData icon,
    required String title,
    required bool value,
    required bool hide,
    required bool block,
  }) {
    final enabled = info.permissions.privacy && !_busy;
    void toggle() =>
        _run(RemoteCommand.privacy, args: {'hide': hide, 'block': block});
    return UiTile(
      icon: icon,
      title: title,
      color: info.permissions.privacy ? Ui.text : Ui.muted,
      onTap: enabled ? toggle : null,
      trailing: Switch(
        value: value,
        onChanged: enabled ? (_) => toggle() : null,
      ),
    );
  }
}

class TerminalView extends StatefulWidget {
  const TerminalView(this.terminal, {super.key, this.scripts});
  final RemoteTerminal terminal;

  /// Comandi pronti; null = niente pulsante.
  final SavedScripts? scripts;

  @override
  State<TerminalView> createState() => _TerminalViewState();
}

class _TerminalViewState extends State<TerminalView> {
  static final RegExp _escapes = RegExp(r'\x1B\[[0-9;?]*[A-Za-z]');
  final TextEditingController _line = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();
  final List<String> _history = [];
  int _at = 0;

  @override
  void initState() {
    super.initState();
    widget.terminal.addListener(_onOutput);
    _focus.onKeyEvent = _onKey;
    if (!widget.terminal.open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.terminal.start();
      });
    }
  }

  @override
  void dispose() {
    widget.terminal.removeListener(_onOutput);
    _line.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onOutput() {
    if (!mounted) return;
    final follow =
        !_scroll.hasClients ||
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;
    setState(() {});
    if (!follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _history.isEmpty) return KeyEventResult.ignored;
    final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!up && event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    _at = (_at + (up ? -1 : 1)).clamp(0, _history.length);
    final text = _at < _history.length ? _history[_at] : '';
    _line.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    return KeyEventResult.handled;
  }

  void _send([String? command]) {
    final text = command ?? _line.text;
    widget.terminal.send(text);
    if (text.trim().isNotEmpty && (_history.isEmpty || _history.last != text)) {
      _history.add(text);
    }
    _at = _history.length;
    _line.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final terminal = widget.terminal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Ui.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Ui.line),
            ),
            child: SingleChildScrollView(
              controller: _scroll,
              child: SelectableText(
                terminal.output.replaceAll(_escapes, ''),
                style: Ui.mono,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (!terminal.open)
          Row(
            children: [
              Expanded(
                child: UiNote(
                  terminal.error == 'refused'
                      ? tr(
                          'Attiva "Riga di comando" nei permessi del PC controllato, poi riprova.',
                        )
                      : tr('Riga di comando chiusa.'),
                  color: Ui.warn,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: terminal.start,
                style: Ui.outlined(),
                child: Text(tr('Riapri')),
              ),
            ],
          )
        else
          Row(
            children: [
              if (widget.scripts case final scripts?)
                ScriptsButton(
                  scripts: scripts,
                  typed: () => _line.text,
                  onRun: _send,
                ),
              Expanded(
                child: TextField(
                  controller: _line,
                  focusNode: _focus,
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: Ui.mono.copyWith(fontSize: 13),
                  textInputAction: TextInputAction.send,
                  decoration: InputDecoration(
                    hintText: tr('Comando PowerShell'),
                  ),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: tr('Invia'),
                onPressed: _send,
                color: Ui.accent,
                icon: const Icon(Icons.keyboard_return_rounded, size: 20),
              ),
            ],
          ),
      ],
    );
  }
}

/// Porte della rete remota aperte su questo PC.
class TunnelsView extends StatefulWidget {
  const TunnelsView(this.tools, {super.key});
  final RemoteTools tools;

  @override
  State<TunnelsView> createState() => _TunnelsViewState();
}

class _TunnelsViewState extends State<TunnelsView> {
  final TextEditingController _local = TextEditingController(text: '13389');
  final TextEditingController _host = TextEditingController(text: 'localhost');
  final TextEditingController _port = TextEditingController(text: '3389');
  String? _error;

  @override
  void dispose() {
    _local.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final local = int.tryParse(_local.text.trim());
    final port = int.tryParse(_port.text.trim());
    final host = _host.text.trim();
    bool valid(int? p) => p != null && p > 0 && p < 65536;
    if (!valid(local) || !valid(port) || host.isEmpty) {
      setState(() => _error = tr('Porta non valida.'));
      return;
    }
    String? error;
    try {
      await widget.tools.tunnels.openLocal(local!, host, port!);
    } catch (_) {
      error = tr('La porta {port} di questo PC è già occupata.', {
        'port': local!,
      });
    }
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tools,
    builder: (context, _) => ListView(
      children: [
        UiNote(
          tr(
            'Un programma di questo PC che apre la porta locale raggiunge il servizio nella rete del PC controllato, per esempio desktop remoto o una stampante.',
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _local,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('Porta locale')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _port,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('Porta remota')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _host,
          decoration: InputDecoration(labelText: tr('Indirizzo remoto')),
          onSubmitted: (_) => _open(),
        ),
        const SizedBox(height: 10),
        FilledButton(onPressed: _open, child: Text(tr('Apri porta'))),
        if (_error case final text?) ...[
          const SizedBox(height: 10),
          UiNote(text, color: Ui.warn),
        ],
        const SizedBox(height: 10),
        for (final t in widget.tools.tunnels.tunnels)
          UiTile(
            icon: Icons.swap_horiz_rounded,
            title: 'localhost:${t.localPort} → ${t.host}:${t.port}',
            subtitle: t.error == 'refused'
                ? tr(
                    'Attiva "Porte di rete" nei permessi del PC controllato, poi riprova.',
                  )
                : t.error != null
                ? errorText(t.error)
                : tr('Collegamenti aperti: {n}', {'n': t.connections}),
            trailing: IconButton(
              tooltip: tr('Chiudi'),
              onPressed: () => widget.tools.tunnels.close(t),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ),
      ],
    ),
  );
}

/// File in corso e finiti.
class TransfersView extends StatelessWidget {
  const TransfersView(this.transfers, {super.key, this.onOpen});
  final FileTransferService transfers;

  /// Apre un file ricevuto.
  final void Function(String savedPath)? onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transfers,
    builder: (context, _) {
      final jobs = transfers.jobs;
      if (jobs.isEmpty) return const SizedBox();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: UiLabel(tr('Trasferimenti'))),
              if (jobs.any((j) => j.finished))
                TextButton(
                  onPressed: transfers.clearFinished,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    tr('Togli i finiti'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
            ],
          ),
          for (final j in jobs.take(30)) _row(j),
        ],
      );
    },
  );

  Widget _row(TransferJob j) {
    final (text, color) = switch (j.state) {
      JobState.preparing => (tr('Preparazione...'), Ui.muted),
      JobState.running => (
        '${sizeText(j.bytesDone)} / ${sizeText(j.bytesTotal)} · '
            '${sizeText(j.bytesPerSecond)}/s',
        Ui.muted,
      ),
      JobState.done => (
        j.failures.isNotEmpty
            ? tr('{ok} copiati, {bad} non riusciti', {
                'ok': j.filesDone - j.failures.length,
                'bad': j.failures.length,
              })
            : j.savedPath ?? tr('Completato'),
        j.failures.isNotEmpty ? Ui.warn : Ui.accent,
      ),
      JobState.failed => (errorText(j.error), Ui.danger),
      JobState.cancelled => (tr('Annullato'), Ui.muted),
    };
    final saved = j.savedPath;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            j.upload ? Icons.upload_rounded : Icons.download_rounded,
            size: 17,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  j.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                if (!j.finished) ...[
                  LinearProgressIndicator(
                    value: j.state == JobState.running ? j.progress : null,
                    minHeight: 3,
                    color: Ui.accent,
                    backgroundColor: Ui.line,
                  ),
                  const SizedBox(height: 3),
                ],
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: color),
                ),
              ],
            ),
          ),
          if (!j.finished)
            IconButton(
              tooltip: tr('Annulla'),
              visualDensity: VisualDensity.compact,
              onPressed: () => transfers.cancel(j),
              icon: const Icon(Icons.close_rounded, size: 17),
            )
          else if (saved != null && onOpen != null)
            IconButton(
              tooltip: tr('Apri'),
              visualDensity: VisualDensity.compact,
              onPressed: () => onOpen!(saved),
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
            ),
        ],
      ),
    );
  }
}

/// Invio di file scelti a mano, quando l'altro dispositivo non si sfoglia.
class SendFilesView extends StatelessWidget {
  const SendFilesView(
    this.tools, {
    super.key,
    required this.onPick,
    this.onOpen,
  });
  final RemoteTools tools;

  /// Fa scegliere i file e li manda.
  final Future<void> Function() onPick;
  final void Function(String savedPath)? onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (tools.pendingOffer case final name?) ...[
        UiQuestion(
          title: tr('File in arrivo'),
          text: tr('L\'altro dispositivo vuole mandarti {name}.', {
            'name': name,
          }),
          onAnswer: tools.answerOffer,
        ),
        const SizedBox(height: 12),
      ],
      OutlinedButton.icon(
        onPressed: () => unawaited(onPick()),
        style: Ui.outlined(),
        icon: const Icon(Icons.upload_file_rounded, size: 17),
        label: Text(tr('Manda file')),
      ),
      const SizedBox(height: 10),
      TransfersView(tools.transfers, onOpen: onOpen),
    ],
  );
}
