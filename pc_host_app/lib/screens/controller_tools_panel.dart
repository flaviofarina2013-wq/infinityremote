import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../native/system_tools.dart';
import '../services/pc_controller_service.dart';
import '../session/file_transfer.dart';
import '../session/remote_tools.dart';
import '../session/saved_scripts.dart';
import '../session/ui/file_manager.dart';
import '../session/ui/kit.dart';
import '../session/ui/session_views.dart';
import '../session/ui/tool_views.dart';

enum ToolsTab { actions, chat, files, keys, draw, system, terminal, tunnels }

/// Apre la cartella di un file ricevuto, senza avviare il file.
void showInFolder(String path) => unawaited(
  Process.run('explorer.exe', ['/select,$path']).then((_) {}, onError: (_) {}),
);

/// Strumenti accanto al video. Ha un Navigator suo: menu e finestre di dialogo
/// restano nel pannello, perché il video nativo coprirebbe tutto il resto.
class ControllerToolsPanel extends StatefulWidget {
  const ControllerToolsPanel({
    super.key,
    required this.controller,
    required this.scripts,
    required this.initialTab,
    required this.onTab,
    required this.onClose,
  });

  final PcControllerService controller;
  final SavedScripts scripts;
  final ToolsTab initialTab;
  final ValueChanged<ToolsTab> onTab;
  final VoidCallback onClose;

  @override
  State<ControllerToolsPanel> createState() => _ControllerToolsPanelState();
}

class _ControllerToolsPanelState extends State<ControllerToolsPanel> {
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => unawaited(widget.controller.focusPanel()),
    child: ClipRect(
      child: Navigator(
        onGenerateRoute: (_) => PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => ScaffoldMessenger(
            child: Scaffold(
              backgroundColor: Ui.surface,
              body: _PanelBody(widget),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PanelBody extends StatefulWidget {
  const _PanelBody(this.panel);
  final ControllerToolsPanel panel;

  @override
  State<_PanelBody> createState() => _PanelBodyState();
}

class _PanelBodyState extends State<_PanelBody> {
  late ToolsTab _tab = widget.panel.initialTab;

  PcControllerService get _ctrl => widget.panel.controller;

  void _select(ToolsTab tab) {
    setState(() => _tab = tab);
    widget.panel.onTab(tab);
  }

  Future<void> _pick(String dir, ConflictPolicy policy) async {
    final tools = _ctrl.tools;
    final paths = await SystemTools.pick();
    if (paths.isEmpty || tools == null || tools != _ctrl.tools) return;
    tools.transfers.uploadPaths(paths, dir, policy: policy);
  }

  Future<void> _screenshot() async {
    final path = await _ctrl.takeScreenshot();
    if (!mounted) return;
    toast(
      context,
      path == null
          ? tr('Schermata non salvata.')
          : tr('Salvata in {path}', {'path': path}),
    );
  }

  Future<void> _record() async {
    if (!_ctrl.isRecording) {
      _ctrl.startRecording();
      return;
    }
    final files = await _ctrl.stopRecording();
    if (!mounted) return;
    toast(
      context,
      files.isEmpty
          ? tr('Registrazione non salvata.')
          : tr('Salvata in {path}', {'path': files.last}),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _ctrl,
    builder: (context, _) {
      final tools = _ctrl.tools;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(tools),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (tools?.codeNeeded == true) ...[
                    CodePrompt(tools!, key: ObjectKey(tools)),
                    const SizedBox(height: 14),
                  ],
                  if (tools?.pendingOffer != null &&
                      _tab != ToolsTab.files) ...[
                    UiQuestion(
                      title: tr('File in arrivo'),
                      text: tr('L\'altro dispositivo vuole mandarti {name}.', {
                        'name': tools!.pendingOffer!,
                      }),
                      onAnswer: (ok) {
                        tools.answerOffer(ok);
                        if (ok) _select(ToolsTab.files);
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (tools?.toolsWaiting == true) const ToolsWaitingNote(),
                  Expanded(child: _content(tools)),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _header(RemoteTools? tools) {
    final caps = tools?.remote?.caps ?? const <String>{};
    Widget tab(ToolsTab value, IconData icon, String tip, {int badge = 0}) {
      final selected = value == _tab;
      return IconButton(
        tooltip: tip,
        onPressed: () => _select(value),
        color: selected ? Ui.accent : Ui.muted,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          backgroundColor: selected ? Ui.accent.withValues(alpha: 0.12) : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        icon: Badge(
          isLabelVisible: badge > 0,
          label: Text('$badge'),
          child: Icon(icon, size: 19),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Ui.line)),
      ),
      child: Row(
        children: [
          tab(ToolsTab.actions, Icons.tune_rounded, tr('Azioni')),
          if (tools != null) ...[
            tab(
              ToolsTab.chat,
              Icons.chat_bubble_outline_rounded,
              tr('Chat'),
              badge: tools.unread,
            ),
            tab(ToolsTab.files, Icons.folder_copy_outlined, tr('File')),
            if (tools.remote?.os == 'Windows')
              tab(
                ToolsTab.keys,
                Icons.keyboard_command_key_rounded,
                tr('Tasti'),
              ),
            if (caps.contains(RemoteCaps.draw))
              tab(ToolsTab.draw, Icons.draw_outlined, tr('Lavagna')),
            if (caps.contains(RemoteCaps.system))
              tab(
                ToolsTab.system,
                Icons.monitor_heart_outlined,
                tr('Stato del PC'),
              ),
            if (tools.remote?.os == 'Windows') ...[
              tab(
                ToolsTab.terminal,
                Icons.terminal_rounded,
                tr('Riga di comando'),
              ),
              tab(ToolsTab.tunnels, Icons.lan_outlined, tr('Porte di rete')),
            ],
          ],
          const Spacer(),
          IconButton(
            tooltip: tr('Torna al video'),
            onPressed: widget.panel.onClose,
            icon: const Icon(Icons.close_rounded, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _content(RemoteTools? tools) {
    if (tools == null || _tab == ToolsTab.actions) return _actions(tools);
    // Una chiave per sessione: dopo una riconnessione si riparte da zero.
    final key = ObjectKey(tools);
    return switch (_tab) {
      ToolsTab.chat => ChatView(tools, key: key, autofocus: true),
      ToolsTab.files => FileManagerView(
        tools,
        key: key,
        local: const DiskFiles(trash: SystemTools.trash),
        onPick: _pick,
        onOpen: showInFolder,
      ),
      ToolsTab.keys => KeysView(
        key: key,
        onKeys: _ctrl.sendKeys,
        onText: (text) => unawaited(_ctrl.typeText(text)),
      ),
      ToolsTab.draw => _draw(tools),
      ToolsTab.system => SystemView(tools, key: key),
      ToolsTab.terminal => TerminalView(
        tools.terminal,
        key: key,
        scripts: widget.panel.scripts,
      ),
      ToolsTab.tunnels => TunnelsView(tools, key: key),
      ToolsTab.actions => _actions(tools),
    };
  }

  Widget _draw(RemoteTools tools) => ListView(
    children: [
      Text(
        tr('Disegna sullo schermo remoto'),
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Text(
        tr(
          'Tieni premuto il mouse sul video: chi è davanti all\'altro PC vede i segni. Finché questa scheda è aperta il mouse non comanda.',
        ),
        style: const TextStyle(fontSize: 12.5, height: 1.4, color: Ui.muted),
      ),
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerLeft,
        child: PenBar(tools.pen, key: ObjectKey(tools)),
      ),
    ],
  );

  Widget _actions(RemoteTools? tools) => ListView(
    children: [
      if (tools != null && tools.transfers.jobs.isNotEmpty) ...[
        TransfersView(tools.transfers, onOpen: showInFolder),
        const SizedBox(height: 14),
      ],
      if (tools?.remote?.name case final name? when name.isNotEmpty) ...[
        Text(
          name,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
      ],
      SecurityNote(_ctrl.link),
      const SizedBox(height: 14),
      UiTile(
        icon: Icons.visibility_outlined,
        title: tr('Solo guardare'),
        subtitle: tr('Mouse, tastiera e appunti non partono'),
        onTap: () => _ctrl.setViewOnly(!_ctrl.viewOnly),
        trailing: Switch(value: _ctrl.viewOnly, onChanged: _ctrl.setViewOnly),
      ),
      UiTile(
        icon: Icons.volume_up_outlined,
        title: tr('Audio del dispositivo remoto'),
        onTap: () => _ctrl.setAudioEnabled(!_ctrl.audioEnabled),
        trailing: Switch(
          value: _ctrl.audioEnabled,
          onChanged: _ctrl.setAudioEnabled,
        ),
      ),
      UiTile(
        icon: Icons.photo_camera_outlined,
        title: tr('Salva una schermata'),
        onTap: () => unawaited(_screenshot()),
      ),
      UiTile(
        icon: _ctrl.isRecording
            ? Icons.stop_circle_outlined
            : Icons.fiber_manual_record_outlined,
        title: _ctrl.isRecording
            ? tr('Ferma la registrazione')
            : tr('Registra la sessione'),
        color: _ctrl.isRecording ? Ui.danger : Ui.text,
        onTap: () => unawaited(_record()),
      ),
      const SizedBox(height: 10),
      if (tools != null) CommandsView(tools, key: ObjectKey(tools)),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        onPressed: _ctrl.disconnectFromHost,
        style: Ui.outlined(color: Ui.danger),
        icon: const Icon(Icons.call_end_rounded, size: 17),
        label: Text(tr('Disconnetti')),
      ),
    ],
  );
}
