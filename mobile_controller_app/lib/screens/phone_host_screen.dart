import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../services/phone_host_service.dart';
import '../services/phone_tools.dart';
import '../session/ui/kit.dart';
import '../session/ui/session_views.dart';
import '../ui/app_theme.dart';
import '../ui/home_header.dart';

/// Schermata "telefono host": questo telefono si fa controllare da un PC
/// (controller PC o app controller). Condivide lo schermo via MediaProjection
/// ed esegue tocchi/testo via servizio di accessibilità.
class PhoneHostScreen extends StatefulWidget {
  final VoidCallback? onSwitchToController;

  const PhoneHostScreen({super.key, this.onSwitchToController});

  @override
  State<PhoneHostScreen> createState() => _PhoneHostScreenState();
}

class _PhoneHostScreenState extends State<PhoneHostScreen>
    with WidgetsBindingObserver {
  late final PhoneHostService _host;
  final TextEditingController _serverIpCtrl = TextEditingController(
    text: '127.0.0.1',
  );
  final TextEditingController _serverPortCtrl = TextEditingController(
    text: '21116',
  );
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  bool _starting = false;
  bool _captureBusy = false;
  bool _bootstrapped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _host = PhoneHostService();
    _host.addListener(_onHostChanged);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _host.initialize();
    if (!mounted) return;
    _serverIpCtrl.text = _host.serverHost;
    _serverPortCtrl.text = _host.serverPort.toString();
    _bootstrapped = true;
    await _host.refreshPermissions();
    if (mounted) setState(() {});
  }

  void _onHostChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _bootstrapped) {
      _host.refreshPermissions();
    }
  }

  Future<void> _toggleHost() async {
    if (_starting) return;
    if (_host.isRegistered ||
        _host.state == PhoneHostState.registering ||
        _host.state == PhoneHostState.punching) {
      await _host.stopHost();
      return;
    }
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    setState(() => _starting = true);
    await _host.startHost(
      host: _serverIpCtrl.text.trim(),
      port: port,
      password: _passwordCtrl.text,
    );
    if (mounted) {
      _serverIpCtrl.text = _host.serverHost;
      _serverPortCtrl.text = _host.serverPort.toString();
      setState(() => _starting = false);
    }
  }

  Future<void> _toggleCapture() async {
    if (_captureBusy) return;
    setState(() => _captureBusy = true);
    if (_host.capturing) {
      await _host.disableScreenCapture();
    } else {
      await _host.enableScreenCapture();
    }
    if (mounted) setState(() => _captureBusy = false);
  }

  Future<void> _openAccessibility() async {
    await _host.openAccessibilitySettings();
  }

  Future<void> _copyId() async {
    if (_host.myDeviceId == null) return;
    await Clipboard.setData(
      ClipboardData(text: RvProtocol.formatDeviceId(_host.myDeviceId!)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('ID copiato negli appunti.'))));
  }

  (String, Color) _statusInfo() {
    switch (_host.state) {
      case PhoneHostState.offline:
        return (tr('OFFLINE'), AppColors.danger);
      case PhoneHostState.registering:
        return (tr('REGISTRO'), AppColors.warn);
      case PhoneHostState.readyOnline:
        return (tr('ONLINE · PRONTO'), AppColors.accent);
      case PhoneHostState.punching:
        return (tr('CONNESSIONE'), AppColors.warn);
      case PhoneHostState.connectedP2pLan:
      case PhoneHostState.connectedP2pWan:
      case PhoneHostState.connectedRelay:
        return (tr('CONTROLLATO'), AppColors.info);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _host.removeListener(_onHostChanged);
    _host.dispose();
    _serverIpCtrl.dispose();
    _serverPortCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor) = _statusInfo();
    final hosting =
        _host.isRegistered ||
        _host.state == PhoneHostState.registering ||
        _host.state == PhoneHostState.punching;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            HomeHeader(
              statusLabel: statusLabel,
              statusColor: statusColor,
              hostMode: true,
              onSwitchMode: widget.onSwitchToController,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
                children: [
                  if (_host.pendingApproval case final wholeSession?) ...[
                    _buildApproval(wholeSession),
                    const SizedBox(height: 14),
                  ],
                  if (_host.isSessionConnected) ...[
                    _buildSessionPanel(),
                    const SizedBox(height: 14),
                  ],
                  _buildIdPanel(),
                  const SizedBox(height: 14),
                  _buildPermissionsPanel(),
                  const SizedBox(height: 14),
                  _buildHostPanel(hosting),
                  if (_host.statusError != null) ...[
                    const SizedBox(height: 12),
                    _buildErrorBanner(_host.statusError!),
                  ],
                  const SizedBox(height: 14),
                  _buildSafetyPanel(),
                  const SizedBox(height: 14),
                  _buildLogsPanel(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdPanel() {
    final hasId = _host.myDeviceId != null;
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: MicroLabel(tr('ID di questo telefono'))),
              if (hasId)
                IconButton(
                  tooltip: tr('Copia ID'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: _copyId,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _host.formattedMyId,
            style: AppType.mono.copyWith(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.4,
              color: hasId ? AppColors.info : AppColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            hasId
                ? tr(
                    'Sul PC apri "Controlla un dispositivo" e inserisci questo ID. Poi attiva qui sotto condivisione schermo e accessibilità.',
                  )
                : tr(
                    'Avvia l\'host per ottenere l\'ID da inserire nel PC controller.',
                  ),
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.muted,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(tr('Permessi necessari')),
          const SizedBox(height: 12),
          _permissionRow(
            icon: Icons.screen_share_rounded,
            title: tr('Condivisione schermo'),
            active: _host.capturing,
            activeLabel: tr('Attiva'),
            inactiveLabel: tr('Non attiva'),
            buttonLabel: _host.capturing ? tr('FERMA') : tr('ATTIVA'),
            onPressed: _captureBusy ? null : _toggleCapture,
            highlight: !_host.capturing,
          ),
          const SizedBox(height: 10),
          _permissionRow(
            icon: Icons.touch_app_rounded,
            title: tr('Tocchi e testo (accessibilità)'),
            active: _host.accessibilityEnabled,
            activeLabel: tr('Attiva'),
            inactiveLabel: tr('Non attiva'),
            buttonLabel: _host.accessibilityEnabled
                ? tr('IMPOSTAZIONI')
                : tr('ABILITA'),
            onPressed: _openAccessibility,
            highlight: !_host.accessibilityEnabled,
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              'Senza accessibilità il PC vede lo schermo ma non può toccare né scrivere. Attiva "InfinityRemote input" nelle impostazioni di accessibilità, poi torna qui.',
            ),
            style: TextStyle(
              fontSize: 11.5,
              color: AppColors.muted,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissionRow({
    required IconData icon,
    required String title,
    required bool active,
    required String activeLabel,
    required String inactiveLabel,
    required String buttonLabel,
    required VoidCallback? onPressed,
    required bool highlight,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active
              ? AppColors.accent.withValues(alpha: 0.45)
              : AppColors.line,
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 19,
            color: active ? AppColors.accent : AppColors.muted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    StatusDot(
                      active ? AppColors.accent : AppColors.warn,
                      size: 5,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        active ? activeLabel : inactiveLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: highlight ? AppColors.onAccent : AppColors.text,
              backgroundColor: highlight ? AppColors.accent : null,
              side: BorderSide(
                color: highlight ? AppColors.accent : AppColors.line,
              ),
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            child: Text(
              buttonLabel,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHostPanel(bool hosting) {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(tr('Server rendez-vous')),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _serverIpCtrl,
                  enabled: !hosting,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    labelText: tr('IP o dominio del server'),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 84,
                child: TextField(
                  controller: _serverPortCtrl,
                  enabled: !hosting,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    labelText: tr('Porta'),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordCtrl,
            enabled: !hosting,
            obscureText: _obscurePassword,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              labelText: tr('Password (opzionale)'),
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
              suffixIcon: IconButton(
                tooltip: _obscurePassword
                    ? tr('Mostra password')
                    : tr('Nascondi password'),
                iconSize: 18,
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _starting ? null : _toggleHost,
                  style: hosting
                      ? FilledButton.styleFrom(
                          backgroundColor: AppColors.danger.withValues(
                            alpha: 0.14,
                          ),
                          foregroundColor: AppColors.danger,
                          side: BorderSide(
                            color: AppColors.danger.withValues(alpha: 0.5),
                          ),
                        )
                      : null,
                  child: Text(
                    _starting
                        ? tr('REGISTRAZIONE...')
                        : hosting
                        ? tr('FERMA HOST')
                        : tr('AVVIA HOST'),
                  ),
                ),
              ),
            ],
          ),
          if (hosting && !_host.isSessionConnected) ...[
            const SizedBox(height: 12),
            _infoLine('LAN', _host.myLanIp),
            const SizedBox(height: 6),
            _infoLine(tr('Pubblico'), _host.myPublicEndpoint),
            const SizedBox(height: 10),
            Text(
              tr(
                'Host online: il PC può connettersi usando l\'ID qui sopra. Tieni attiva la condivisione schermo.',
              ),
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.muted,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoLine(String label, String value) {
    return Row(
      children: [
        SizedBox(
          width: 82,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
        ),
        Expanded(
          child: Text(value, style: AppType.mono.copyWith(fontSize: 11.5)),
        ),
      ],
    );
  }

  Widget _buildApproval(bool wholeSession) {
    final name = _host.tools?.remote?.name ?? '';
    final who = [
      if (name.isNotEmpty) name,
      _host.formattedPeerId,
    ].join(' · ');
    return UiQuestion(
      title: wholeSession
          ? tr('Richiesta di connessione')
          : tr('File in arrivo'),
      text: wholeSession
          ? tr('{who} vuole vedere e controllare questo telefono.', {
              'who': who,
            })
          : tr('{who} vuole mandare file a questo telefono.', {'who': who}),
      onAnswer: _host.answerApproval,
    );
  }

  Widget _buildSafetyPanel() {
    final p = _host.permissions;
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(tr('Sicurezza')),
          const SizedBox(height: 6),
          UiSwitch(
            tr('Ricevi file'),
            tr('Finiscono in Download/InfinityRemote'),
            p.files,
            (v) => _host.setPermissions((p) => p.files = v),
          ),
          UiSwitch(
            tr('Chiedi conferma a ogni connessione'),
            tr('Rispondi da questa schermata'),
            p.askEveryTime,
            (v) => _host.setPermissions((p) => p.askEveryTime = v),
          ),
          UiSwitch(
            tr('Solo connessioni cifrate'),
            tr('Rifiuta le versioni vecchie dell\'app'),
            p.encryptedOnly,
            (v) => _host.setPermissions((p) => p.encryptedOnly = v),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFiles() async {
    final tools = _host.tools;
    final sources = await PhoneTools.pickFiles();
    if (sources.isEmpty || tools == null || tools != _host.tools) return;
    tools.transfers.uploadSources(sources, '');
  }

  Widget _buildSessionPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: MicroLabel(tr('Sessione attiva'))),
              TextButton.icon(
                onPressed: _host.disconnectActiveController,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.call_end_rounded, size: 15),
                label: Text(tr('Chiudi'), style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 12,
            children: [
              _stat('Controller', _host.formattedPeerId),
              _stat(tr('FPS inviati'), _host.liveFps.toStringAsFixed(1)),
              _stat(
                'Bitrate',
                '${_host.liveBitrateMbps.toStringAsFixed(2)} Mbps',
              ),
              _stat('RTT', '${_host.liveRttMs} ms'),
              _stat(
                'Video',
                _host.capturing ? 'H.264' : tr('in attesa di condivisione'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SecurityNote(_host.link),
          if (_host.tools case final tools?) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 200,
              child: ChatView(tools, key: ObjectKey(tools)),
            ),
            const SizedBox(height: 12),
            SendFilesView(
              tools,
              onPick: _pickFiles,
              onOpen: (path) => unawaited(PhoneTools.openReceived(path)),
            ),
          ],
          if (!_host.capturing) ...[
            const SizedBox(height: 10),
            Text(
              tr(
                'Il controller è collegato ma non riceve video: attiva la condivisione schermo qui sopra.',
              ),
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.warn,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label.toUpperCase(), style: AppType.micro),
        const SizedBox(height: 4),
        Text(
          value,
          style: AppType.mono.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.danger,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 12.5, color: AppColors.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogsPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(tr('Log host telefono')),
          const SizedBox(height: 10),
          Container(
            height: 150,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _host.logs.isEmpty
                ? Center(
                    child: Text(
                      tr('Nessun evento.'),
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                  )
                : ListView.builder(
                    itemCount: _host.logs.length,
                    itemBuilder: (_, idx) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        _host.logs[idx],
                        style: AppType.mono.copyWith(
                          fontSize: 10,
                          color: AppColors.muted,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 10),
          Text(
            'Build $kPhoneHostBuildTag',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
