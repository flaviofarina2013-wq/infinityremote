import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../native/system_tools.dart';
import '../protocol/rv_protocol.dart';
import '../services/access_log.dart';
import '../services/host_session_controller.dart';
import '../services/host_ui_prefs.dart';
import '../session/totp.dart';
import '../session/ui/kit.dart';
import '../session/ui/session_views.dart';
import '../session/ui/tool_views.dart';
import '../ui/host_theme.dart';
import 'controller_tools_panel.dart' show showInFolder;

/// Domanda a chi è davanti al PC: connessione oppure file e comandi.
class HostApprovalCard extends StatelessWidget {
  const HostApprovalCard(this.controller, {super.key});
  final HostSessionController controller;

  @override
  Widget build(BuildContext context) {
    final request = controller.pendingApproval;
    if (request == null) return const SizedBox();
    final name = controller.tools?.remote?.name ?? '';
    final who = [
      if (name.isNotEmpty) name,
      RvProtocol.formatDeviceId(request.peerId),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: UiQuestion(
        title: request.wholeSession
            ? tr('Richiesta di connessione')
            : tr('Richiesta di accesso a file e strumenti'),
        text: request.wholeSession
            ? tr('{who} vuole vedere e controllare questo PC.', {'who': who})
            : tr(
                '{who} vuole usare file, comandi o strumenti di questo PC per questa sessione.',
                {'who': who},
              ),
        onAnswer: controller.answerApproval,
      ),
    );
  }
}

/// Chat, file e stato della sessione in corso.
class HostSessionPanel extends StatelessWidget {
  const HostSessionPanel(this.controller, {super.key});
  final HostSessionController controller;

  Future<void> _pick() async {
    final tools = controller.tools;
    final paths = await SystemTools.pick();
    if (paths.isEmpty || tools == null || tools != controller.tools) return;
    tools.transfers.uploadPaths(paths, '');
  }

  @override
  Widget build(BuildContext context) {
    final tools = controller.tools;
    final name = tools?.remote?.name ?? '';
    return HostPanel(
      title: name.isEmpty
          ? tr('Sessione attiva')
          : '${tr('Sessione attiva')} · $name',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SecurityNote(controller.link),
          if (controller.privacyActive) ...[
            const SizedBox(height: 8),
            UiNote(
              tr(
                'Schermo privato attivo. Ctrl+Alt+Q riprende il controllo di questo PC.',
              ),
              icon: Icons.visibility_off_rounded,
              color: HostColors.warn,
            ),
          ],
          if (tools != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              height: 200,
              child: ChatView(tools, key: ObjectKey(tools)),
            ),
            const SizedBox(height: 12),
            SendFilesView(tools, onPick: _pick, onOpen: showInFolder),
          ],
        ],
      ),
    );
  }
}

class HostPermissionsPanel extends StatelessWidget {
  const HostPermissionsPanel(this.controller, {super.key});
  final HostSessionController controller;

  @override
  Widget build(BuildContext context) {
    final p = controller.permissions;
    final set = controller.setPermissions;
    return HostPanel(
      title: tr('Permessi di chi si collega'),
      child: Column(
        children: [
          UiSwitch(
            tr('Trasferimento file'),
            tr('Sfogliare i dischi, copiare ed eliminare nel cestino'),
            p.files,
            (v) => set((p) => p.files = v),
          ),
          UiSwitch(
            tr('Comandi'),
            tr('Gestione attività, blocco, riavvio e spegnimento'),
            p.commands,
            (v) => set((p) => p.commands = v),
          ),
          UiSwitch(
            tr('Schermo privato'),
            tr('Oscurare questo schermo e bloccare mouse e tastiera'),
            p.privacy,
            (v) => set((p) => p.privacy = v),
          ),
          UiSwitch(
            tr('Riga di comando'),
            tr('PowerShell con i tuoi diritti: solo per persone fidate'),
            p.terminal,
            (v) => set((p) => p.terminal = v),
          ),
          UiSwitch(
            tr('Porte di rete'),
            tr('Raggiungere i servizi della tua rete locale'),
            p.tunnel,
            (v) => set((p) => p.tunnel = v),
          ),
        ],
      ),
    );
  }
}

/// Chi può entrare e cosa succede quando se ne va.
class HostSecurityPanel extends StatelessWidget {
  const HostSecurityPanel(this.controller, {super.key});
  final HostSessionController controller;

  static const List<int> _idleChoices = [0, 5, 15, 30, 60];

  Future<void> _setTwoStep(BuildContext context, bool on) async {
    if (on) {
      await showDialog<void>(
        context: context,
        builder: (_) => _TwoStepDialog(controller),
      );
      return;
    }
    final sure = await confirmAction(
      context,
      title: tr('Verifica in due passaggi'),
      text: tr('Per collegarsi basterà di nuovo la password. La spengo?'),
      action: tr('Spegni'),
    );
    if (sure) controller.disableTwoStep();
  }

  Future<void> _addAllowed(BuildContext context) async {
    final text = await askText(context, title: tr('ID del dispositivo'));
    if (text == null || !context.mounted) return;
    final id = RvProtocol.parseDeviceId(text);
    if (id == null) {
      toast(context, tr('Inserisci un ID valido a 9 cifre (es. 123 456 789).'));
      return;
    }
    controller.setRules((r) => r.allow(id, true));
  }

  Widget _chips(Set<int> ids, IconData icon, void Function(int id) onRemove) =>
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final id in ids)
            InputChip(
              avatar: Icon(icon, size: 14, color: HostColors.muted),
              label: Text(
                RvProtocol.formatDeviceId(id),
                style: HostType.mono.copyWith(fontSize: 12),
              ),
              backgroundColor: HostColors.surfaceAlt,
              side: const BorderSide(color: HostColors.line),
              deleteButtonTooltipMessage: tr('Togli'),
              onDeleted: () => onRemove(id),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final p = controller.permissions;
    final set = controller.setPermissions;
    final rules = controller.rules;
    return HostPanel(
      title: tr('Sicurezza'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiSwitch(
            tr('Verifica in due passaggi'),
            tr('Oltre alla password serve il codice dell\'app sul tuo telefono'),
            p.twoStep,
            (v) => unawaited(_setTwoStep(context, v)),
          ),
          UiSwitch(
            tr('Chiedi conferma a ogni connessione'),
            tr('Serve qualcuno davanti a questo PC'),
            p.askEveryTime,
            (v) => set((p) => p.askEveryTime = v),
          ),
          UiSwitch(
            tr('Solo connessioni cifrate'),
            tr('Rifiuta le versioni vecchie dell\'app'),
            p.encryptedOnly || p.twoStep,
            (v) => set((p) => p.encryptedOnly = v),
          ),
          UiSwitch(
            tr('Solo dispositivi ammessi'),
            tr('Tutti gli altri vengono rifiutati, anche con la password giusta'),
            rules.onlyAllowed,
            (v) => controller.setRules((r) => r.onlyAllowed = v),
          ),
          if (rules.onlyAllowed) ...[
            const SizedBox(height: 6),
            if (rules.allowed.isEmpty)
              UiNote(
                tr('Nessun dispositivo ammesso: per ora non entra nessuno.'),
                icon: Icons.warning_amber_rounded,
                color: HostColors.warn,
              )
            else
              _chips(
                rules.allowed,
                Icons.verified_user_outlined,
                (id) => controller.setRules((r) => r.allow(id, false)),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => unawaited(_addAllowed(context)),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(tr('Ammetti un dispositivo')),
              ),
            ),
          ],
          if (rules.blocked.isNotEmpty) ...[
            const SizedBox(height: 10),
            UiLabel(tr('Dispositivi bloccati')),
            const SizedBox(height: 8),
            _chips(
              rules.blocked,
              Icons.block_rounded,
              (id) => controller.setRules((r) => r.block(id, false)),
            ),
          ],
          const Divider(height: 22, color: HostColors.line),
          UiSwitch(
            tr('Blocca il PC a fine sessione'),
            tr('Per rientrare serve la password di Windows'),
            p.lockAtEnd,
            (v) => set((p) => p.lockAtEnd = v),
          ),
          UiSwitch(
            tr('Togli lo sfondo del desktop durante la sessione'),
            tr('Usa meno banda. Alla fine torna com\'era'),
            controller.plainDesktop,
            controller.setPlainDesktop,
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Chiudi le sessioni dimenticate aperte'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 10),
              DropdownButton<int>(
                value: _idleChoices.contains(p.idleMinutes) ? p.idleMinutes : 0,
                underline: const SizedBox(),
                dropdownColor: HostColors.surfaceAlt,
                style: const TextStyle(fontSize: 13, color: HostColors.text),
                items: [
                  for (final n in _idleChoices)
                    DropdownMenuItem(
                      value: n,
                      child: Text(
                        n == 0 ? tr('Mai') : tr('Dopo {n} minuti', {'n': n}),
                      ),
                    ),
                ],
                onChanged: (v) => set((p) => p.idleMinutes = v ?? 0),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Collega l'app di autenticazione: si accende solo dopo un codice giusto,
/// così non ci si chiude fuori.
class _TwoStepDialog extends StatefulWidget {
  const _TwoStepDialog(this.controller);
  final HostSessionController controller;

  @override
  State<_TwoStepDialog> createState() => _TwoStepDialogState();
}

class _TwoStepDialogState extends State<_TwoStepDialog> {
  final Uint8List _secret = Totp.newSecret();
  final TotpGuard _guard = TotpGuard();
  final TextEditingController _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _enable() async {
    if (!_guard.check(_secret, _code.text)) {
      setState(
        () => _error = tr(
          'Codice sbagliato. Controlla che l\'ora del telefono e del PC sia giusta.',
        ),
      );
      return;
    }
    final ok = await widget.controller.enableTwoStep(_secret);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = tr('Impostazione non riuscita.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = Totp.base32(_secret);
    return AlertDialog(
      backgroundColor: HostColors.surface,
      scrollable: true,
      title: Text(
        tr('Verifica in due passaggi'),
        style: const TextStyle(fontSize: 17),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr(
                'Inquadra il codice con un\'app di autenticazione, come Google Authenticator, Microsoft Authenticator o Aegis.',
              ),
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 14),
            Center(child: QrView(Totp.uri(_secret, Platform.localHostname))),
            const SizedBox(height: 12),
            Text(
              tr('Oppure scrivi questa chiave nell\'app:'),
              style: const TextStyle(fontSize: 12, color: HostColors.muted),
            ),
            const SizedBox(height: 4),
            SelectableText(
              [
                for (var i = 0; i < key.length; i += 4)
                  key.substring(i, i + 4 < key.length ? i + 4 : key.length),
              ].join(' '),
              style: HostType.mono.copyWith(fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 7,
              style: HostType.mono.copyWith(fontSize: 20, letterSpacing: 4),
              decoration: InputDecoration(
                counterText: '',
                labelText: tr('Codice a 6 cifre mostrato dall\'app'),
                errorText: _error,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => unawaited(_enable()),
            ),
            const SizedBox(height: 10),
            UiNote(
              tr(
                'Se perdi il telefono, spegni la verifica da questo PC.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: HostColors.muted),
          child: Text(tr('Annulla')),
        ),
        FilledButton(
          onPressed: () => unawaited(_enable()),
          child: Text(tr('Attiva')),
        ),
      ],
    );
  }
}

/// Avvio con Windows, icona accanto all'orologio e password ricordata: quello
/// che serve per un PC senza nessuno davanti.
class HostStartupPanel extends StatefulWidget {
  const HostStartupPanel({super.key, required this.password});

  /// Password in uso, da salvare protetta se l'utente lo chiede.
  final String Function() password;

  static const String _trayKey = 'tray';
  static const String _passwordKey = 'password';

  /// Icona accesa se scelta, o se il programma è partito nascosto.
  static Future<void> restoreTray({bool force = false}) async {
    if (force || HostUiPrefs.read(_trayKey) == true) {
      await SystemTools.setTray(true, open: tr('Apri'), quit: tr('Esci'));
    }
  }

  static bool get remembersPassword => HostUiPrefs.read(_passwordKey) != null;

  static Future<String?> loadPassword() async {
    final value = HostUiPrefs.read(_passwordKey);
    if (value is! String) return null;
    try {
      final plain = await SystemTools.unprotect(base64Decode(value));
      return plain == null ? null : utf8.decode(plain);
    } catch (_) {
      return null;
    }
  }

  /// Protetta dall'account di Windows; falso se non si può.
  static Future<bool> savePassword(String? password) async {
    if (password == null || password.isEmpty) {
      HostUiPrefs.write(_passwordKey, null);
      return true;
    }
    final sealed = await SystemTools.protect(
      Uint8List.fromList(utf8.encode(password)),
    );
    if (sealed == null) return false;
    HostUiPrefs.write(_passwordKey, base64Encode(sealed));
    return true;
  }

  @override
  State<HostStartupPanel> createState() => _HostStartupPanelState();
}

class _HostStartupPanelState extends State<HostStartupPanel> {
  bool _autostart = false;
  bool _tray = HostUiPrefs.read(HostStartupPanel._trayKey) == true;
  bool _password = HostStartupPanel.remembersPassword;

  @override
  void initState() {
    super.initState();
    unawaited(
      SystemTools.hasAutostart().then((on) {
        if (mounted) setState(() => _autostart = on);
      }),
    );
  }

  Future<void> _setAutostart(bool on) async {
    final ok = await SystemTools.setAutostart(on);
    if (!mounted) return;
    if (!ok) {
      toast(context, tr('Impostazione non riuscita.'));
      return;
    }
    setState(() => _autostart = on);
  }

  Future<void> _setTray(bool on) async {
    HostUiPrefs.write(HostStartupPanel._trayKey, on);
    await SystemTools.setTray(on, open: tr('Apri'), quit: tr('Esci'));
    if (mounted) setState(() => _tray = on);
  }

  Future<void> _setPassword(bool on) async {
    final password = widget.password();
    if (on && password.isEmpty) {
      toast(context, tr('Prima scrivi una password di sessione.'));
      return;
    }
    final ok = await HostStartupPanel.savePassword(on ? password : null);
    if (!mounted) return;
    if (!ok) toast(context, tr('Impostazione non riuscita.'));
    setState(() => _password = HostStartupPanel.remembersPassword);
  }

  @override
  Widget build(BuildContext context) => HostPanel(
    title: tr('Accesso senza nessuno davanti'),
    child: Column(
      children: [
        UiSwitch(
          tr('Avvia con Windows'),
          tr('Parte nascosto quando accedi a questo account'),
          _autostart,
          (v) => unawaited(_setAutostart(v)),
        ),
        UiSwitch(
          tr('Resta attivo accanto all\'orologio'),
          tr('Chiudendo la finestra il PC resta raggiungibile'),
          _tray,
          (v) => unawaited(_setTray(v)),
        ),
        UiSwitch(
          tr('Ricorda la password di sessione'),
          tr('Salvata protetta: vale anche dopo un riavvio'),
          _password,
          (v) => unawaited(_setPassword(v)),
        ),
      ],
    ),
  );
}

/// Chi si è collegato a questo PC, dal più recente.
class HostAccessPanel extends StatelessWidget {
  const HostAccessPanel(this.controller, {super.key, required this.onChanged});
  final HostSessionController controller;
  final VoidCallback onChanged;

  static String _duration(int seconds) => seconds >= 3600
      ? '${seconds ~/ 3600} h ${seconds % 3600 ~/ 60} min'
      : seconds >= 60
      ? '${seconds ~/ 60} min'
      : '$seconds s';

  @override
  Widget build(BuildContext context) {
    final entries = controller.accessLog.entries;
    return HostPanel(
      title: tr('Accessi a questo PC'),
      action: entries.isEmpty
          ? null
          : TextButton(
              onPressed: () {
                controller.accessLog.clear();
                onChanged();
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              child: Text(tr('Pulisci'), style: const TextStyle(fontSize: 12)),
            ),
      child: entries.isEmpty
          ? Text(
              tr('Nessun accesso.'),
              style: const TextStyle(fontSize: 12.5, color: HostColors.muted),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 190),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: entries.length,
                itemBuilder: (_, i) => _row(entries[i]),
              ),
            ),
    );
  }

  Widget _row(AccessEntry e) {
    final refused = e.outcome == 'refused';
    final blocked = controller.rules.blocked.contains(e.peerId);
    final allowed = controller.rules.allowed.contains(e.peerId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            refused
                ? Icons.block_rounded
                : e.encrypted
                ? Icons.lock_rounded
                : Icons.lock_open_rounded,
            size: 14,
            color: refused
                ? HostColors.danger
                : e.encrypted
                ? HostColors.accent
                : HostColors.warn,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              e.name.isEmpty
                  ? RvProtocol.formatDeviceId(e.peerId)
                  : '${e.name} · ${RvProtocol.formatDeviceId(e.peerId)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${dateText(e.at)} · '
            '${refused ? tr('rifiutato') : _duration(e.seconds)}',
            style: const TextStyle(fontSize: 11.5, color: HostColors.muted),
          ),
          PopupMenuButton<String>(
            tooltip: tr('Altro'),
            color: HostColors.surfaceAlt,
            padding: EdgeInsets.zero,
            icon: const Icon(
              Icons.more_vert_rounded,
              size: 16,
              color: HostColors.muted,
            ),
            onSelected: (action) => controller.setRules(
              (r) => action == 'block'
                  ? r.block(e.peerId, !blocked)
                  : r.allow(e.peerId, !allowed),
            ),
            itemBuilder: (_) => [
              uiMenuItem(
                'allow',
                allowed
                    ? tr('Togli dai dispositivi ammessi')
                    : tr('Aggiungi ai dispositivi ammessi'),
                icon: Icons.verified_user_outlined,
              ),
              uiMenuItem(
                'block',
                blocked ? tr('Sblocca') : tr('Blocca questo dispositivo'),
                icon: Icons.block_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
