import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../protocol/rv_protocol.dart';
import '../services/phone_host_service.dart';
import '../ui/app_theme.dart';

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
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('ID copiato negli appunti.')),
    );
  }

  (String, Color) _statusInfo() {
    switch (_host.state) {
      case PhoneHostState.offline:
        return ('OFFLINE', AppColors.danger);
      case PhoneHostState.registering:
        return ('REGISTRO', AppColors.warn);
      case PhoneHostState.readyOnline:
        return ('ONLINE · PRONTO', AppColors.accent);
      case PhoneHostState.punching:
        return ('CONNESSIONE', AppColors.warn);
      case PhoneHostState.connectedP2pLan:
      case PhoneHostState.connectedP2pWan:
      case PhoneHostState.connectedRelay:
        return ('CONTROLLATO', AppColors.info);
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
            _buildHeader(statusLabel, statusColor),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
                children: [
                  _buildIdPanel(),
                  const SizedBox(height: 14),
                  _buildPermissionsPanel(),
                  const SizedBox(height: 14),
                  _buildHostPanel(hosting),
                  if (_host.statusError != null) ...[
                    const SizedBox(height: 12),
                    _buildErrorBanner(_host.statusError!),
                  ],
                  if (_host.isSessionConnected) ...[
                    const SizedBox(height: 14),
                    _buildSessionPanel(),
                  ],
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

  Widget _buildHeader(String statusLabel, Color statusColor) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.info,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.phone_android_rounded,
              color: AppColors.onAccent,
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Telefono host',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 3),
                const MicroLabel('Fatti controllare da un PC'),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(statusColor, size: 6),
                const SizedBox(width: 5),
                Text(
                  statusLabel,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onSwitchToController != null)
            IconButton(
              tooltip: 'Controlla un PC',
              icon: const Icon(Icons.swap_horiz_rounded, size: 20),
              onPressed: widget.onSwitchToController,
            ),
        ],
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
              const MicroLabel('ID di questo telefono'),
              const Spacer(),
              if (hasId)
                IconButton(
                  tooltip: 'Copia ID',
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
                ? 'Sul PC apri "Controlla un dispositivo" e inserisci questo ID. '
                      'Poi attiva qui sotto condivisione schermo e accessibilità.'
                : 'Avvia l\'host per ottenere l\'ID da inserire nel PC controller.',
            style: const TextStyle(fontSize: 12, color: AppColors.muted, height: 1.35),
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
          const MicroLabel('Permessi necessari'),
          const SizedBox(height: 12),
          _permissionRow(
            icon: Icons.screen_share_rounded,
            title: 'Condivisione schermo',
            active: _host.capturing,
            activeLabel: 'Attiva',
            inactiveLabel: 'Non attiva',
            buttonLabel: _host.capturing ? 'FERMA' : 'ATTIVA',
            onPressed: _captureBusy ? null : _toggleCapture,
            highlight: !_host.capturing,
          ),
          const SizedBox(height: 10),
          _permissionRow(
            icon: Icons.touch_app_rounded,
            title: 'Tocchi e testo (accessibilità)',
            active: _host.accessibilityEnabled,
            activeLabel: 'Attiva',
            inactiveLabel: 'Non attiva',
            buttonLabel: _host.accessibilityEnabled ? 'IMPOSTAZIONI' : 'ABILITA',
            onPressed: _openAccessibility,
            highlight: !_host.accessibilityEnabled,
          ),
          const SizedBox(height: 10),
          const Text(
            'Senza accessibilità il PC vede lo schermo ma non può toccare né '
            'scrivere. Attiva "InfinityRemote input" nelle impostazioni di '
            'accessibilità, poi torna qui.',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.35),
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
          Icon(icon, size: 19, color: active ? AppColors.accent : AppColors.muted),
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
                    StatusDot(active ? AppColors.accent : AppColors.warn, size: 5),
                    const SizedBox(width: 6),
                    Text(
                      active ? activeLabel : inactiveLabel,
                      style: const TextStyle(fontSize: 11, color: AppColors.muted),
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
              side: BorderSide(color: highlight ? AppColors.accent : AppColors.line),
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
          const MicroLabel('Server rendez-vous'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _serverIpCtrl,
                  enabled: !hosting,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'IP o dominio del server',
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
                  decoration: const InputDecoration(
                    labelText: 'Porta',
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
              labelText: 'Password per il controller (opzionale)',
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
              suffixIcon: IconButton(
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
                          backgroundColor: AppColors.danger.withValues(alpha: 0.14),
                          foregroundColor: AppColors.danger,
                          side: BorderSide(
                            color: AppColors.danger.withValues(alpha: 0.5),
                          ),
                        )
                      : null,
                  child: Text(
                    _starting
                        ? 'REGISTRAZIONE...'
                        : hosting
                        ? 'FERMA HOST'
                        : 'AVVIA HOST',
                  ),
                ),
              ),
            ],
          ),
          if (hosting && !_host.isSessionConnected) ...[
            const SizedBox(height: 12),
            _infoLine('LAN', _host.myLanIp),
            const SizedBox(height: 6),
            _infoLine('Pubblico', _host.myPublicEndpoint),
            const SizedBox(height: 10),
            const Text(
              'Host online: il PC può connettersi usando l\'ID qui sopra. '
              'Tieni attiva la condivisione schermo.',
              style: TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.35),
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
          child: Text(
            value,
            style: AppType.mono.copyWith(fontSize: 11.5),
          ),
        ),
      ],
    );
  }

  Widget _buildSessionPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const MicroLabel('Sessione attiva'),
              const Spacer(),
              TextButton.icon(
                onPressed: _host.disconnectActiveController,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.call_end_rounded, size: 15),
                label: const Text('Chiudi', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 12,
            children: [
              _stat('Controller', _host.formattedPeerId),
              _stat('FPS inviati', _host.liveFps.toStringAsFixed(1)),
              _stat('Bitrate', '${_host.liveBitrateMbps.toStringAsFixed(2)} Mbps'),
              _stat('RTT', '${_host.liveRttMs} ms'),
              _stat(
                'Video',
                _host.capturing ? 'H.264' : 'in attesa di condivisione',
              ),
            ],
          ),
          if (!_host.capturing) ...[
            const SizedBox(height: 10),
            const Text(
              'Il controller è collegato ma non riceve video: attiva la '
              'condivisione schermo qui sopra.',
              style: TextStyle(fontSize: 11.5, color: AppColors.warn, height: 1.35),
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
        Text(
          label.toUpperCase(),
          style: AppType.micro.copyWith(fontSize: 9),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: AppType.mono.copyWith(fontSize: 13, fontWeight: FontWeight.w700),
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
          const MicroLabel('Log host telefono'),
          const SizedBox(height: 10),
          Container(
            height: 150,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _host.logs.isEmpty
                ? const Center(
                    child: Text(
                      'Nessun evento.',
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
            style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
