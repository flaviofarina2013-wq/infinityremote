import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/l10n.dart';
import 'protocol/rv_protocol.dart';
import 'screens/host_panels.dart';
import 'screens/pc_controller_screen.dart';
import 'services/host_session_controller.dart';
import 'services/host_ui_prefs.dart';
import 'session/totp.dart';
import 'session/ui/kit.dart';
import 'ui/host_theme.dart';
import 'ui/language_button.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  L10n.setPreference(HostUiPrefs.loadLanguage());
  runApp(PcHostRemoteApp(launch: PcLaunchOptions.parse(args)));
  // Partito nascosto con Windows: senza icona non si potrebbe più riaprire.
  unawaited(HostStartupPanel.restoreTray(force: args.contains('--tray')));
}

class PcHostRemoteApp extends StatelessWidget {
  final PcLaunchOptions launch;

  const PcHostRemoteApp({super.key, this.launch = const PcLaunchOptions()});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: L10n.current,
      builder: (_, language, _) => MaterialApp(
        title: 'InfinityRemote',
        debugShowCheckedModeBanner: false,
        theme: HostTheme.build(),
        locale: Locale(language),
        supportedLocales: L10n.languages.keys.map(Locale.new),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Anche menu e avvisi restano fuori dall'albero semantico: vedi
        // ExcludeSemantics nella dashboard.
        builder: (_, child) => ExcludeSemantics(child: child),
        home: PcModeShell(launch: launch),
      ),
    );
  }
}

/// Un solo programma PC con due modalità: fa controllare questo PC (host) o
/// controlla un altro PC / telefono (controller). Il passaggio di modalità
/// ferma il servizio della modalità precedente.
class PcModeShell extends StatefulWidget {
  final PcLaunchOptions launch;

  const PcModeShell({super.key, required this.launch});

  @override
  State<PcModeShell> createState() => _PcModeShellState();
}

class _PcModeShellState extends State<PcModeShell> {
  late bool _controllerMode;
  bool _autoConnectPending = false;

  @override
  void initState() {
    super.initState();
    _controllerMode = widget.launch.controlId != null;
    _autoConnectPending = _controllerMode;
  }

  @override
  Widget build(BuildContext context) {
    if (_controllerMode) {
      final launch = _autoConnectPending
          ? widget.launch
          : widget.launch.withoutControl();
      _autoConnectPending = false;
      // Stessa protezione della dashboard host: la schermata controller
      // aggiorna log e statistiche ogni secondo e l'AccessibilityBridge di
      // Flutter Windows 3.44 andava in crash nativo (APPCRASH) quando
      // ridisponeva i nodi semantici. Fuori dall'albero semantico non crashed.
      return ExcludeSemantics(
        child: PcControllerScreen(
          key: const ValueKey('pc-controller'),
          launch: launch,
          onSwitchToHost: () => setState(() => _controllerMode = false),
        ),
      );
    }
    return HostDashboardScreen(
      key: const ValueKey('pc-host'),
      launch: widget.launch,
      onSwitchToController: () => setState(() => _controllerMode = true),
    );
  }
}

class HostDashboardScreen extends StatefulWidget {
  final PcLaunchOptions launch;
  final VoidCallback? onSwitchToController;

  const HostDashboardScreen({
    super.key,
    this.launch = const PcLaunchOptions(),
    this.onSwitchToController,
  });

  @override
  State<HostDashboardScreen> createState() => _HostDashboardScreenState();
}

class _HostDashboardScreenState extends State<HostDashboardScreen> {
  late final HostSessionController _ctrl;
  late final TextEditingController _serverIpCtrl;
  late final TextEditingController _serverPortCtrl;
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  late bool _hasPassword;
  bool _topBarHidden = false;
  bool _passwordOnce = HostUiPrefs.read('password_once') == true;

  @override
  void initState() {
    super.initState();
    _topBarHidden = HostUiPrefs.loadTopBarHidden();
    final server = widget.launch.serverHost == null
        ? HostUiPrefs.loadServer()
        : null;
    _serverIpCtrl = TextEditingController(
      text: widget.launch.serverHost ?? server?.host ?? '127.0.0.1',
    );
    _serverPortCtrl = TextEditingController(
      text: '${widget.launch.serverPort ?? server?.port ?? 21116}',
    );
    _passwordCtrl.text = widget.launch.password ?? '';
    _hasPassword = _passwordCtrl.text.isNotEmpty;
    _ctrl = HostSessionController();
    _ctrl.addListener(_onStateChanged);
    _ctrl.onSessionEnded = () {
      if (mounted && _passwordOnce) _newPassword();
    };
    _start();
  }

  Future<void> _start() async {
    if (_passwordCtrl.text.isEmpty && HostStartupPanel.remembersPassword) {
      final saved = await HostStartupPanel.loadPassword();
      if (!mounted) return;
      if (saved != null) {
        _passwordCtrl.text = saved;
      } else {
        // Mai restare aperti a tutti credendo di avere una password.
        _ctrl.addLog('Password salvata illeggibile: accesso con conferma.');
        _ctrl.setPermissions((p) => p.askEveryTime = true);
      }
    }
    await _connectToServer();
  }

  /// Server scelto a mano: vale anche al prossimo avvio.
  Future<void> _changeServer() {
    final host = _serverIpCtrl.text.trim();
    if (host.isNotEmpty) {
      HostUiPrefs.saveServer(
        host,
        int.tryParse(_serverPortCtrl.text.trim()) ?? 21116,
      );
    }
    return _connectToServer();
  }

  void _applyPassword() {
    _ctrl.updateSessionPassword(_passwordCtrl.text);
    if (HostStartupPanel.remembersPassword) {
      unawaited(HostStartupPanel.savePassword(_passwordCtrl.text));
    }
    setState(() => _hasPassword = _passwordCtrl.text.isNotEmpty);
  }

  /// Password casuale, mostrata: va letta a chi si deve collegare.
  void _newPassword() {
    _passwordCtrl.text = randomPassword();
    _obscurePassword = false;
    _applyPassword();
  }

  void _setPasswordOnce(bool on) {
    HostUiPrefs.write('password_once', on);
    setState(() => _passwordOnce = on);
    if (on && _passwordCtrl.text.isEmpty) _newPassword();
  }

  void _copyInvite() {
    final id = _ctrl.formattedDeviceId;
    Clipboard.setData(
      ClipboardData(
        text:
            '${tr('Collegati al mio PC con InfinityRemote.')}\n'
            'ID: $id\n'
            'Server: ${_ctrl.serverHost}:${_ctrl.serverPort}\n'
            '${tr('La password te la dico a voce.')}',
      ),
    );
    _showMessage(tr('Invito copiato, senza password.'));
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _connectToServer() async {
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    _hasPassword = _passwordCtrl.text.isNotEmpty;
    await _ctrl.startHost(
      host: _serverIpCtrl.text.trim(),
      port: port,
      password: _passwordCtrl.text,
    );
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onStateChanged);
    _ctrl.dispose();
    _serverIpCtrl.dispose();
    _serverPortCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _toggleTopBar() {
    setState(() => _topBarHidden = !_topBarHidden);
    HostUiPrefs.saveTopBarHidden(_topBarHidden);
  }

  void _copy(String value, String what) {
    Clipboard.setData(ClipboardData(text: value));
    _ctrl.addLog('$what copiato negli appunti: $value');
    _showMessage(tr('Copiato negli appunti'));
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  (String, Color, IconData) _badgeInfo(HostConnectionState state) {
    switch (state) {
      case HostConnectionState.offline:
        return (tr('DISCONNESSO'), HostColors.danger, Icons.cloud_off_rounded);
      case HostConnectionState.registering:
        return (tr('REGISTRAZIONE...'), HostColors.warn, Icons.sync_rounded);
      case HostConnectionState.readyOnline:
        return (
          tr('PRONTO · ASPETTO UN DISPOSITIVO'),
          HostColors.ok,
          Icons.check_circle_rounded,
        );
      case HostConnectionState.punching:
        return (tr('APERTURA NAT...'), HostColors.warn, Icons.bolt_rounded);
      case HostConnectionState.connectedP2pLan:
        return (tr('P2P DIRETTO · LAN'), HostColors.info, Icons.lan_rounded);
      case HostConnectionState.connectedP2pWan:
        return (tr('P2P DIRETTO · WAN'), HostColors.info, Icons.public_rounded);
      case HostConnectionState.connectedRelay:
        return ('RELAY KCP', HostColors.warn, Icons.swap_horiz_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor, statusIcon) = _badgeInfo(
      _ctrl.connectionState,
    );
    final isSessionActive = _ctrl.isSessionActive;

    return ExcludeSemantics(
      // The Windows accessibility bridge crashes (native APPCRASH in
      // AccessibilityBridge::CreateRemoveReparentedNodesUpdate) when this
      // dashboard's rapidly changing semantics tree is reparented. Keeping the
      // UI out of the semantics tree keeps the host process stable.
      child: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.f10): _toggleTopBar,
          },
          child: Focus(
            autofocus: true,
            child: Column(
              children: [
                ClipRect(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _topBarHidden
                        ? _buildCompactBar(statusLabel, statusColor, statusIcon)
                        : _buildTopBar(
                            statusLabel,
                            statusColor,
                            statusIcon,
                            isSessionActive,
                          ),
                  ),
                ),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    String statusLabel,
    Color statusColor,
    IconData statusIcon,
    bool isSessionActive,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: HostColors.surface,
        border: Border(bottom: BorderSide(color: HostColors.line)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: HostColors.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.desktop_windows_rounded,
              size: 18,
              color: HostColors.accent,
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text(
                'INFINITYREMOTE',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6,
                  color: HostColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'PC HOST  ·  ${_ctrl.encoderStatusLabel}',
                style: HostType.micro.copyWith(fontSize: 9.5),
              ),
            ],
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: statusLabel,
                color: statusColor,
                icon: statusIcon,
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (isSessionActive) ...[
            Row(
              children: [
                MicroLabel(tr('Remoto')),
                const SizedBox(width: 8),
                Text(
                  RvProtocol.formatDeviceId(_ctrl.remotePeerId!),
                  style: HostType.mono.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: HostColors.info,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 8),
          ],
          if (widget.onSwitchToController != null) ...[
            OutlinedButton.icon(
              onPressed: widget.onSwitchToController,
              style: OutlinedButton.styleFrom(
                foregroundColor: HostColors.text,
                side: const BorderSide(color: HostColors.line),
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.swap_horiz_rounded, size: 16),
              label: Text(
                tr('Controlla un dispositivo'),
                style: TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(width: 6),
          ],
          const LanguageButton(),
          IconButton(
            tooltip: tr('Nascondi la barra superiore (F10)'),
            onPressed: _toggleTopBar,
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
        ],
      ),
    );
  }

  /// Versione ridotta della barra: resta solo lo stato e il tasto per
  /// riaprirla, così i pannelli hanno più spazio.
  Widget _buildCompactBar(
    String statusLabel,
    Color statusColor,
    IconData statusIcon,
  ) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: HostColors.surface,
        border: Border(bottom: BorderSide(color: HostColors.line)),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              statusLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: statusColor,
              ),
            ),
          ),
          if (widget.onSwitchToController != null)
            TextButton(
              onPressed: widget.onSwitchToController,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 26),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                tr('Controlla un dispositivo'),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          TextButton.icon(
            onPressed: _toggleTopBar,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 26),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
            label: Text(
              tr('Mostra barra (F10)'),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1080;
        if (!wide) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLeftColumn(),
                const SizedBox(height: 14),
                _buildTelemetryPanel(),
                const SizedBox(height: 14),
                SizedBox(height: 320, child: _buildLogsPanel()),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: SingleChildScrollView(child: _buildLeftColumn()),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTelemetryPanel(),
                    const SizedBox(height: 14),
                    Expanded(child: _buildLogsPanel()),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLeftColumn() {
    final isSessionActive = _ctrl.isSessionActive;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HostApprovalCard(_ctrl),
        _buildIdentityPanel(isSessionActive),
        const SizedBox(height: 14),
        if (isSessionActive) ...[
          HostSessionPanel(_ctrl),
          const SizedBox(height: 14),
        ],
        HostPermissionsPanel(_ctrl),
        const SizedBox(height: 14),
        HostSecurityPanel(_ctrl),
        const SizedBox(height: 14),
        HostStartupPanel(password: () => _passwordCtrl.text),
        const SizedBox(height: 14),
        _buildServerPanel(),
        const SizedBox(height: 14),
        _buildStreamPanel(),
        const SizedBox(height: 14),
        HostAccessPanel(_ctrl, onChanged: () => setState(() {})),
      ],
    );
  }

  Widget _buildIdentityPanel(bool isSessionActive) {
    return HostPanel(
      title: tr('Il tuo ID dispositivo'),
      action: TextButton.icon(
        onPressed: _ctrl.myDeviceId == null
            ? null
            : () => _copy(_ctrl.myDeviceId.toString(), 'ID PC'),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: const Icon(Icons.copy_rounded, size: 15),
        label: Text(tr('Copia ID'), style: TextStyle(fontSize: 12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              color: HostColors.bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: HostColors.accent.withValues(alpha: 0.4),
              ),
            ),
            child: SelectableText(
              _ctrl.formattedDeviceId,
              style: HostType.mono.copyWith(
                fontSize: 38,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
                color: HostColors.accent,
              ),
            ),
          ),
          const SizedBox(height: 14),
          CopyRow(
            label: tr('IP in casa'),
            value: _ctrl.myLanIp,
            hint: tr(
              'Indirizzo di questo PC per i dispositivi sulla stessa rete',
            ),
            onCopy: () => _copy(_ctrl.myLanIp, 'IP LAN'),
          ),
          if (_ctrl.myRemoteIp.isNotEmpty) ...[
            const SizedBox(height: 8),
            CopyRow(
              label: tr('IP da fuori'),
              value: _ctrl.myRemoteIp,
              hint: tr('Indirizzo della VPN, usalo fuori casa'),
              onCopy: () => _copy(_ctrl.myRemoteIp, 'IP VPN'),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _ctrl.myDeviceId == null ? null : _copyInvite,
              style: Ui.outlined(),
              icon: const Icon(Icons.person_add_alt_rounded, size: 16),
              label: Text(tr('Copia un invito')),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Server ${_ctrl.serverHost}:${_ctrl.serverPort}   ·   '
            '${tr('Endpoint pubblico')} ${_ctrl.myPublicEndpoint}   ·   '
            '${tr('Dispositivi online')} ${_ctrl.onlinePeersCount}',
            style: const TextStyle(fontSize: 11.5, color: HostColors.muted),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: tr('Password di sessione (opzionale)'),
                    hintText: tr('Vuota = accesso libero'),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? tr('Mostra password')
                          : tr('Nascondi password'),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 18,
                      ),
                      onPressed: () {
                        setState(() => _obscurePassword = !_obscurePassword);
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: tr('Crea una password'),
                onPressed: _newPassword,
                icon: const Icon(Icons.casino_outlined, size: 19),
              ),
              const SizedBox(width: 6),
              FilledButton.tonalIcon(
                onPressed: () {
                  _applyPassword();
                  _showMessage(tr('Password aggiornata'));
                },
                style: FilledButton.styleFrom(
                  backgroundColor: HostColors.surfaceAlt,
                  foregroundColor: HostColors.text,
                  side: const BorderSide(color: HostColors.line),
                ),
                icon: const Icon(Icons.lock_reset_rounded, size: 16),
                label: Text(tr('Applica')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          UiSwitch(
            tr('Password nuova dopo ogni sessione'),
            tr('Chi si è collegato non può tornare senza chiedertela'),
            _passwordOnce,
            _setPasswordOnce,
          ),
          if (!_hasPassword) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  Icons.lock_open_rounded,
                  size: 15,
                  color: HostColors.warn,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      tr(
                        'Senza password chiunque conosca l\'ID può collegarsi a questo PC.',
                      ),
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      color: HostColors.warn,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (isSessionActive) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: HostColors.danger.withValues(alpha: 0.14),
                  foregroundColor: HostColors.danger,
                  side: BorderSide(
                    color: HostColors.danger.withValues(alpha: 0.5),
                  ),
                ),
                onPressed: _ctrl.disconnectActiveClient,
                icon: const Icon(Icons.call_end_rounded, size: 18),
                label: Text(
                  tr('Disconnetti dispositivo ({id})', {
                    'id': RvProtocol.formatDeviceId(_ctrl.remotePeerId!),
                  }),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildServerPanel() {
    return HostPanel(
      title: tr('Server rendez-vous'),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: _serverIpCtrl,
              decoration: InputDecoration(
                labelText: tr('IP o dominio del server'),
              ),
              onSubmitted: (_) => _changeServer(),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 92,
            child: TextField(
              controller: _serverPortCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('Porta')),
              onSubmitted: (_) => _changeServer(),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: _changeServer,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(tr('Connetti')),
          ),
        ],
      ),
    );
  }

  Widget _buildStreamPanel() {
    return HostPanel(
      title: tr('Video e controlli'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const MicroLabel('Codec'),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: RvProtocol.codecAuto,
                        label: Text('Auto'),
                      ),
                      ButtonSegment(
                        value: RvProtocol.codecH264,
                        label: Text('H.264'),
                      ),
                      ButtonSegment(
                        value: RvProtocol.codecH265,
                        label: Text('H.265'),
                      ),
                      ButtonSegment(
                        value: RvProtocol.codecVp9,
                        label: Text('VP9'),
                      ),
                      ButtonSegment(
                        value: RvProtocol.codecAv1,
                        label: Text('AV1'),
                      ),
                    ],
                    selected: {_ctrl.selectedCodec},
                    onSelectionChanged: (sel) {
                      _ctrl.updateStreamSettings(codec: sel.first);
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _sliderRow(
            label: 'Bitrate',
            value: '${_ctrl.targetBitrateKbps} kbps',
            slider: Slider(
              // Il controller può chiedere fino a 300 kbps e 5 fps (rete lenta).
              value: _ctrl.targetBitrateKbps.clamp(300, 20000).toDouble(),
              min: 300,
              max: 20000,
              divisions: 197,
              onChanged: (v) {
                _ctrl.updateStreamSettings(bitrateKbps: v.round());
              },
            ),
          ),
          _sliderRow(
            label: 'FPS',
            value: '${_ctrl.targetFps}',
            slider: Slider(
              value: _ctrl.targetFps.clamp(5, 60).toDouble(),
              min: 5,
              max: 60,
              divisions: 11,
              onChanged: (v) {
                _ctrl.updateStreamSettings(fps: v.round());
              },
            ),
          ),
          const SizedBox(height: 4),
          _switchRow(
            tr('Consenti mouse e tastiera dal dispositivo remoto'),
            _ctrl.allowRemoteInput,
            (v) => _ctrl.updateStreamSettings(remoteInput: v),
          ),
          _switchRow(
            tr('Appunti sincronizzati in entrambe le direzioni'),
            _ctrl.syncClipboard,
            (v) => _ctrl.updateStreamSettings(clipboard: v),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String value,
    required Widget slider,
  }) {
    return Row(
      children: [
        SizedBox(width: 120, child: MicroLabel(label)),
        Expanded(child: slider),
        SizedBox(
          width: 84,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: HostType.mono.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: HostColors.text),
          ),
        ),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _buildTelemetryPanel() {
    final captureValue = _ctrl.captureMsAvg > 0
        ? '${_ctrl.captureBackend} ${_ctrl.captureMsAvg.round()}ms'
        : _ctrl.captureBackend;
    return HostPanel(
      title: tr('Prestazioni live'),
      child: Wrap(
        spacing: 18,
        runSpacing: 16,
        children: [
          MetricTile(label: tr('Sessione'), value: tr(_ctrl.sessionPhaseLabel)),
          MetricTile(
            label: tr('FPS accodati'),
            value: _ctrl.remotePeerId == null
                ? '—'
                : _ctrl.liveFps.toStringAsFixed(1),
            color: HostColors.accent,
          ),
          MetricTile(
            label: 'Bitrate',
            value: '${_ctrl.liveBitrateMbps.toStringAsFixed(2)} Mbps',
          ),
          MetricTile(label: 'RTT', value: '${_ctrl.liveRttMs} ms'),
          MetricTile(
            label: tr('Frame persi'),
            value: '${_ctrl.droppedFps}/s',
            color: _ctrl.droppedFps > 0 ? HostColors.warn : null,
          ),
          MetricTile(label: tr('Cattura'), value: captureValue),
        ],
      ),
    );
  }

  Widget _buildLogsPanel() {
    return HostPanel(
      title: tr('Registro eventi'),
      action: TextButton.icon(
        onPressed: _ctrl.logs.isEmpty ? null : _ctrl.clearLogs,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: const Icon(Icons.delete_sweep_rounded, size: 15),
        label: Text(tr('Pulisci'), style: TextStyle(fontSize: 12)),
      ),
      child: Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: HostColors.bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HostColors.line),
          ),
          child: _ctrl.logs.isEmpty
              ? Center(
                  child: Text(
                    tr('Nessun evento.'),
                    style: TextStyle(fontSize: 12, color: HostColors.muted),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: _ctrl.logs.length,
                  itemBuilder: (_, idx) {
                    final line = _ctrl.logs[idx];
                    final isAlert =
                        line.contains('Errore') ||
                        line.contains('errore') ||
                        line.contains('rifiutata') ||
                        line.contains('non ');
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      child: Text(
                        line,
                        style: HostType.mono.copyWith(
                          fontSize: 11.5,
                          height: 1.35,
                          color: isAlert ? HostColors.warn : HostColors.muted,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
