import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'protocol/rv_protocol.dart';
import 'screens/phone_host_screen.dart';
import 'screens/remote_session_screen.dart';
import 'services/controller_session_service.dart';
import 'ui/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MobileControllerApp());
}

class MobileControllerApp extends StatelessWidget {
  final bool autoConnect;

  const MobileControllerApp({super.key, this.autoConnect = true});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'InfinityRemote',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      home: AppModeShell(autoConnect: autoConnect),
    );
  }
}

/// Un solo telefono con due modalità: controller (controlla un PC) oppure
/// host (si fa controllare da un PC). Il passaggio di modalità smonta il
/// servizio precedente e ferma sessione/cattura.
class AppModeShell extends StatefulWidget {
  final bool autoConnect;

  const AppModeShell({super.key, this.autoConnect = true});

  @override
  State<AppModeShell> createState() => _AppModeShellState();
}

class _AppModeShellState extends State<AppModeShell> {
  bool _hostMode = false;

  @override
  Widget build(BuildContext context) {
    if (_hostMode) {
      return PhoneHostScreen(
        key: const ValueKey('phone-host'),
        onSwitchToController: () => setState(() => _hostMode = false),
      );
    }
    return ControllerHomeScreen(
      key: const ValueKey('phone-controller'),
      autoConnect: widget.autoConnect,
      onSwitchToHost: () => setState(() => _hostMode = true),
    );
  }
}

class ControllerHomeScreen extends StatefulWidget {
  final bool autoConnect;
  final VoidCallback? onSwitchToHost;

  const ControllerHomeScreen({
    super.key,
    this.autoConnect = true,
    this.onSwitchToHost,
  });

  @override
  State<ControllerHomeScreen> createState() => _ControllerHomeScreenState();
}

class _ControllerHomeScreenState extends State<ControllerHomeScreen> {
  late final ControllerSessionService _session;
  final TextEditingController _serverIpCtrl = TextEditingController(
    text: '127.0.0.1',
  );
  final TextEditingController _serverPortCtrl = TextEditingController(
    text: '21116',
  );
  final TextEditingController _targetIdCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();

  int _preferredCodec = RvProtocol.codecAuto;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _session = ControllerSessionService();
    _session.addListener(_onStateChanged);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _session.initialize();
    if (!mounted) return;
    _serverIpCtrl.text = _session.serverHost;
    _serverPortCtrl.text = _session.serverPort.toString();
    if (widget.autoConnect) {
      await _registerServer();
    }
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _registerServer() async {
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    await _session.registerWithRendezVous(
      host: _serverIpCtrl.text.trim(),
      port: port,
    );
    if (!mounted) return;
    _serverIpCtrl.text = _session.serverHost;
    _serverPortCtrl.text = _session.serverPort.toString();
  }

  Future<void> _connectToTargetPc({
    int? presetHostId,
    String? presetPass,
    int? presetCodec,
  }) async {
    final parsedId =
        presetHostId ?? RvProtocol.parseDeviceId(_targetIdCtrl.text);
    if (parsedId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Inserisci un ID PC valido a 9 cifre (es. 123 456 789).',
          ),
        ),
      );
      return;
    }

    final pass = presetPass ?? _passwordCtrl.text;
    final codec = presetCodec ?? _preferredCodec;
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    final typedHost = _serverIpCtrl.text.trim();
    if (typedHost.isNotEmpty &&
        typedHost != '127.0.0.1' &&
        typedHost.toLowerCase() != 'localhost') {
      _session.serverHost = typedHost;
    }
    _session.serverPort = port;

    await _session.connectToHost(
      hostId: parsedId,
      password: pass,
      preferredCodec: codec,
    );

    if (!mounted) return;
    _serverIpCtrl.text = _session.serverHost;
    _serverPortCtrl.text = _session.serverPort.toString();
    if (_session.statusError == null) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RemoteSessionScreen(session: _session),
        ),
      );
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onStateChanged);
    _session.dispose();
    _serverIpCtrl.dispose();
    _serverPortCtrl.dispose();
    _targetIdCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  (String, Color) _statusInfo() {
    switch (_session.connectionState) {
      case ControllerConnectionState.offline:
        return ('OFFLINE', AppColors.danger);
      case ControllerConnectionState.registering:
        return ('REGISTRO', AppColors.warn);
      case ControllerConnectionState.readyOnline:
        return ('ONLINE', AppColors.accent);
      case ControllerConnectionState.connecting:
      case ControllerConnectionState.punching:
        return ('CONNESSIONE', AppColors.warn);
      case ControllerConnectionState.connectedP2pLan:
      case ControllerConnectionState.connectedP2pWan:
      case ControllerConnectionState.connectedRelay:
        return ('SESSIONE', AppColors.accent);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor) = _statusInfo();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(statusLabel, statusColor),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
                children: [
                  _buildConnectPanel(),
                  if (_session.statusError != null) ...[
                    const SizedBox(height: 12),
                    _buildErrorBanner(_session.statusError!),
                  ],
                  if (_session.savedHosts.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _buildRecentHosts(),
                  ],
                  const SizedBox(height: 14),
                  _buildAdvancedPanel(),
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
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.desktop_windows_rounded,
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
                  'InfinityRemote',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 3),
                MicroLabel('Streaming desktop'),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(statusColor, size: 6),
                const SizedBox(width: 6),
                Text(
                  statusLabel,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onSwitchToHost != null)
            IconButton(
              tooltip: 'Fai controllare questo telefono',
              icon: const Icon(Icons.phone_android_rounded, size: 20),
              onPressed: widget.onSwitchToHost,
            ),
        ],
      ),
    );
  }

  Widget _buildConnectPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MicroLabel('Controlla un PC o un telefono'),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.line),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: TextField(
              controller: _targetIdCtrl,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              cursorColor: AppColors.accent,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                LengthLimitingTextInputFormatter(11),
              ],
              style: AppType.mono.copyWith(
                fontSize: 27,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
              ),
              decoration: InputDecoration(
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: '000 000 000',
                hintStyle: AppType.mono.copyWith(
                  fontSize: 27,
                  letterSpacing: 3,
                  color: AppColors.line,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePassword,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Password (opzionale)',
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
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 14,
              ),
            ),
          ),
          const SizedBox(height: 16),
          const MicroLabel('Codec video'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _codecChip('Auto', RvProtocol.codecAuto),
              _codecChip('H.264', RvProtocol.codecH264),
              _codecChip('H.265', RvProtocol.codecH265),
              _codecChip('VP9', RvProtocol.codecVp9),
              _codecChip('AV1', RvProtocol.codecAv1),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => _connectToTargetPc(),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('CONNETTI AL PC'),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_outward_rounded, size: 17),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _codecChip(String label, int value) {
    final selected = _preferredCodec == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => setState(() => _preferredCodec = value),
      backgroundColor: AppColors.surfaceAlt,
      selectedColor: AppColors.accent,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.line),
      shape: const StadiumBorder(),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      labelStyle: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: selected ? AppColors.onAccent : AppColors.text,
      ),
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

  Widget _buildRecentHosts() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const MicroLabel('PC recenti'),
              const Spacer(),
              Text(
                '${_session.savedHosts.length}',
                style: AppType.mono.copyWith(
                  fontSize: 11,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ..._session.savedHosts.map((host) {
            final codecTag = switch (host.preferredCodec) {
              RvProtocol.codecAuto => 'Auto',
              RvProtocol.codecAv1 => 'AV1',
              RvProtocol.codecH264 => 'H.264',
              RvProtocol.codecH265 => 'H.265',
              _ => 'VP9',
            };
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                _targetIdCtrl.text = RvProtocol.formatDeviceId(host.hostId);
                _passwordCtrl.text = host.lastPassword;
                _connectToTargetPc(
                  presetHostId: host.hostId,
                  presetPass: host.lastPassword,
                  presetCodec: _preferredCodec,
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.computer_rounded,
                        size: 17,
                        color: AppColors.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            RvProtocol.formatDeviceId(host.hostId),
                            style: AppType.mono.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Codec $codecTag',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Rimuovi',
                      visualDensity: VisualDensity.compact,
                      iconSize: 17,
                      color: AppColors.muted,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => _session.removeSavedHost(host.hostId),
                    ),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: const Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: AppColors.text,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildAdvancedPanel() {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.line),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          iconColor: AppColors.accent,
          collapsedIconColor: AppColors.muted,
          shape: const Border(),
          collapsedShape: const Border(),
          title: const MicroLabel('Avanzate'),
          subtitle: const Text(
            'Server, identità, log',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _serverIpCtrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Server',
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
                  width: 86,
                  child: TextField(
                    controller: _serverPortCtrl,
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
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _registerServer,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    side: const BorderSide(color: AppColors.line),
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Registra', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _infoRow('Questo telefono', _session.formattedMyId),
            const SizedBox(height: 8),
            _infoRow('LAN', _session.myLanIp),
            const SizedBox(height: 8),
            _infoRow('Pubblico', _session.myPublicEndpoint),
            const SizedBox(height: 8),
            _infoRow('Decoder', _session.av1Supported ? 'AV1 hardware' : 'VP9'),
            const SizedBox(height: 16),
            const MicroLabel('Log rete'),
            const SizedBox(height: 8),
            Container(
              height: 124,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListView.builder(
                itemCount: _session.logs.length,
                itemBuilder: (_, idx) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    _session.logs[idx],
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
              'Build $kControllerBuildTag',
              style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: AppType.mono.copyWith(fontSize: 11.5),
          ),
        ),
      ],
    );
  }
}
