import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../protocol/rv_protocol.dart';
import '../services/pc_controller_service.dart';
import '../ui/host_theme.dart';

/// Opzioni di avvio da riga di comando, per aprire l'app direttamente in
/// modalità controller: `pc_host_app.exe --control 123456789 [--server IP]
/// [--port 21116] [--password PW] [--codec h264|h265|vp9|av1]`.
class PcLaunchOptions {
  final int? controlId;
  final String? serverHost;
  final int? serverPort;
  final String? password;
  final int? codec;
  final int? fps;
  final int? bitrateKbps;
  final bool noAudio;

  const PcLaunchOptions({
    this.controlId,
    this.serverHost,
    this.serverPort,
    this.password,
    this.codec,
    this.fps,
    this.bitrateKbps,
    this.noAudio = false,
  });

  /// Stesse opzioni (server, codec...) senza connessione automatica: usata
  /// quando si passa alla modalità controller dal pulsante dell'app.
  PcLaunchOptions withoutControl() => PcLaunchOptions(
    serverHost: serverHost,
    serverPort: serverPort,
    codec: codec,
    fps: fps,
    bitrateKbps: bitrateKbps,
    noAudio: noAudio,
  );

  factory PcLaunchOptions.parse(List<String> args) {
    int? controlId;
    String? serverHost;
    int? serverPort;
    String? password;
    int? codec;
    int? fps;
    int? bitrate;
    bool noAudio = false;
    String? valueOf(String arg, String name) {
      if (arg == name) return null;
      if (arg.startsWith('$name=')) return arg.substring(name.length + 1);
      return null;
    }

    for (int i = 0; i < args.length; i++) {
      final a = args[i];
      String? nextValue(String name) {
        if (a == name && i + 1 < args.length) return args[++i];
        final inline = valueOf(a, name);
        if (inline != null) return inline;
        return null;
      }

      final control = nextValue('--control');
      if (control != null) {
        final digits = control.replaceAll(RegExp(r'[^0-9]'), '');
        controlId = int.tryParse(digits);
      }
      final server = nextValue('--server');
      if (server != null) {
        if (server.contains(':')) {
          final parts = server.split(':');
          serverHost = parts.first;
          serverPort = int.tryParse(parts.last) ?? serverPort;
        } else {
          serverHost = server;
        }
      }
      final port = nextValue('--port');
      if (port != null) serverPort = int.tryParse(port);
      final pass = nextValue('--password');
      if (pass != null) password = pass;
      final c = nextValue('--codec');
      if (c != null) {
        switch (c.toLowerCase()) {
          case 'h264':
          case 'avc':
            codec = RvProtocol.codecH264;
            break;
          case 'h265':
          case 'hevc':
            codec = RvProtocol.codecH265;
            break;
          case 'vp9':
            codec = RvProtocol.codecVp9;
            break;
          case 'av1':
            codec = RvProtocol.codecAv1;
            break;
          default:
            codec = RvProtocol.codecAuto;
        }
      }
      final f = nextValue('--fps');
      if (f != null) fps = int.tryParse(f);
      final b = nextValue('--bitrate');
      if (b != null) bitrate = int.tryParse(b);
      if (a == '--no-audio' || a == '--mute') noAudio = true;
    }
    return PcLaunchOptions(
      controlId: controlId,
      serverHost: serverHost,
      serverPort: serverPort,
      password: password,
      codec: codec,
      fps: fps,
      bitrateKbps: bitrate,
      noAudio: noAudio,
    );
  }
}

class PcControllerScreen extends StatefulWidget {
  final PcLaunchOptions launch;
  final VoidCallback? onSwitchToHost;

  const PcControllerScreen({
    super.key,
    this.launch = const PcLaunchOptions(),
    this.onSwitchToHost,
  });

  @override
  State<PcControllerScreen> createState() => _PcControllerScreenState();
}

class _PcControllerScreenState extends State<PcControllerScreen> {
  late final PcControllerService _ctrl;
  final TextEditingController _serverIpCtrl = TextEditingController(
    text: '127.0.0.1',
  );
  final TextEditingController _serverPortCtrl = TextEditingController(
    text: '21116',
  );
  final TextEditingController _targetIdCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  int _codec = RvProtocol.codecAuto;
  bool _obscurePassword = true;
  bool _bootstrapped = false;

  @override
  void initState() {
    super.initState();
    _ctrl = PcControllerService();
    _ctrl.addListener(_onStateChanged);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _ctrl.initialize();
    if (!mounted) return;
    final launch = widget.launch;
    if (launch.serverHost != null && launch.serverHost!.isNotEmpty) {
      _serverIpCtrl.text = launch.serverHost!;
    }
    if (launch.serverPort != null) {
      _serverPortCtrl.text = launch.serverPort.toString();
    }
    if (launch.codec != null) _codec = launch.codec!;
    if (launch.fps != null && launch.fps! >= 10 && launch.fps! <= 60) {
      _ctrl.targetFps = launch.fps!;
    }
    if (launch.bitrateKbps != null && launch.bitrateKbps! >= 500) {
      _ctrl.targetBitrateKbps = launch.bitrateKbps!;
    }
    _ctrl.audioEnabled = !launch.noAudio;
    _bootstrapped = true;
    if (launch.controlId != null) {
      _targetIdCtrl.text = RvProtocol.formatDeviceId(launch.controlId!);
      _passwordCtrl.text = launch.password ?? '';
      await _connect();
    }
    if (mounted) setState(() {});
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _connect() async {
    if (!_bootstrapped) return;
    final hostId = RvProtocol.parseDeviceId(_targetIdCtrl.text);
    if (hostId == null) {
      _ctrl.statusError =
          'Inserisci un ID valido a 9 cifre (es. 123 456 789 o 123 456 789).';
      _ctrl.addLog(_ctrl.statusError!);
      return;
    }
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    await _ctrl.connectToHost(
      hostId: hostId,
      password: _passwordCtrl.text,
      preferredCodec: _codec,
      serverOverride: _serverIpCtrl.text.trim(),
      portOverride: port,
    );
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onStateChanged);
    _ctrl.dispose();
    _serverIpCtrl.dispose();
    _serverPortCtrl.dispose();
    _targetIdCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  (String, Color, IconData) _badgeInfo(PcControllerState state) {
    switch (state) {
      case PcControllerState.offline:
        return ('OFFLINE', HostColors.danger, Icons.cloud_off_rounded);
      case PcControllerState.registering:
        return ('REGISTRAZIONE...', HostColors.warn, Icons.sync_rounded);
      case PcControllerState.readyOnline:
        return ('ONLINE · PRONTO', HostColors.ok, Icons.check_circle_rounded);
      case PcControllerState.connecting:
        return ('CONNESSIONE...', HostColors.warn, Icons.sync_rounded);
      case PcControllerState.punching:
        return ('APERTURA NAT...', HostColors.warn, Icons.bolt_rounded);
      case PcControllerState.connectedP2pLan:
        return ('P2P DIRETTO · LAN', HostColors.info, Icons.lan_rounded);
      case PcControllerState.connectedP2pWan:
        return ('P2P DIRETTO · WAN', HostColors.info, Icons.public_rounded);
      case PcControllerState.connectedRelay:
        return ('RELAY KCP', HostColors.warn, Icons.swap_horiz_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = _badgeInfo(_ctrl.connectionState);
    return Scaffold(
      body: Column(
        children: [
          _buildTopBar(label, color, icon),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildTopBar(String label, Color color, IconData icon) {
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
              color: HostColors.info.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.control_camera_rounded,
              size: 18,
              color: HostColors.info,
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
                'PC CONTROLLER  ·  ${_ctrl.encoderLabel}',
                style: HostType.micro.copyWith(fontSize: 9.5),
              ),
            ],
          ),
          const SizedBox(width: 18),
          StatusPill(label: label, color: color, icon: icon),
          const Spacer(),
          if (_ctrl.isSessionConnected) ...[
            const MicroLabel('Remoto'),
            const SizedBox(width: 8),
            Text(
              _ctrl.formattedTargetId,
              style: HostType.mono.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: HostColors.info,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: _ctrl.disconnectFromHost,
              style: FilledButton.styleFrom(
                backgroundColor: HostColors.danger.withValues(alpha: 0.14),
                foregroundColor: HostColors.danger,
                minimumSize: const Size(0, 34),
              ),
              icon: const Icon(Icons.call_end_rounded, size: 16),
              label: const Text('Chiudi'),
            ),
            const SizedBox(width: 8),
          ],
          if (widget.onSwitchToHost != null)
            OutlinedButton.icon(
              onPressed: widget.onSwitchToHost,
              style: OutlinedButton.styleFrom(
                foregroundColor: HostColors.text,
                side: const BorderSide(color: HostColors.line),
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.swap_horiz_rounded, size: 16),
              label: const Text(
                'Fai controllare questo PC',
                style: TextStyle(fontSize: 12),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildConnectPanel(),
        const SizedBox(height: 14),
        _buildServerPanel(),
      ],
    );
  }

  Widget _buildConnectPanel() {
    final connected = _ctrl.isSessionConnected;
    return HostPanel(
      title: 'Controlla un altro PC o un telefono',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _targetIdCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
              LengthLimitingTextInputFormatter(11),
            ],
            style: HostType.mono.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.5,
            ),
            decoration: const InputDecoration(
              labelText: 'ID dispositivo remoto (9 cifre)',
              hintText: '000 000 000',
              prefixIcon: Icon(Icons.tag_rounded, size: 18),
            ),
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePassword,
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
            ),
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 14),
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
                      ButtonSegment(value: RvProtocol.codecAuto, label: Text('Auto')),
                      ButtonSegment(value: RvProtocol.codecH264, label: Text('H.264')),
                      ButtonSegment(value: RvProtocol.codecH265, label: Text('H.265')),
                      ButtonSegment(value: RvProtocol.codecVp9, label: Text('VP9')),
                      ButtonSegment(value: RvProtocol.codecAv1, label: Text('AV1')),
                    ],
                    selected: {_codec},
                    onSelectionChanged: (sel) {
                      setState(() => _codec = sel.first);
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: connected ? _ctrl.disconnectFromHost : _connect,
                  style: connected
                      ? FilledButton.styleFrom(
                          backgroundColor: HostColors.danger.withValues(alpha: 0.14),
                          foregroundColor: HostColors.danger,
                          side: BorderSide(
                            color: HostColors.danger.withValues(alpha: 0.5),
                          ),
                        )
                      : null,
                  icon: Icon(
                    connected ? Icons.call_end_rounded : Icons.arrow_outward_rounded,
                    size: 17,
                  ),
                  label: Text(connected ? 'DISCONNETTI' : 'CONNETTI'),
                ),
              ),
            ],
          ),
          if (_ctrl.statusError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: HostColors.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: HostColors.danger.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 17,
                    color: HostColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _ctrl.statusError!,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (connected) ...[
            const SizedBox(height: 12),
            const Text(
              'Finestra video attiva. Premi Ctrl+Alt+Q per chiudere la sessione '
              'e tornare a questa schermata.',
              style: TextStyle(fontSize: 11.5, color: HostColors.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildServerPanel() {
    return HostPanel(
      title: 'Server rendez-vous e identità controller',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _serverIpCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IP o dominio del server',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 92,
                child: TextField(
                  controller: _serverPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Porta'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const SizedBox(width: 92, child: MicroLabel('ID controller')),
              Expanded(
                child: Text(
                  _ctrl.formattedMyId,
                  style: HostType.mono.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: HostColors.info,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 92, child: MicroLabel('LAN')),
              Expanded(
                child: Text(
                  _ctrl.myLanIp,
                  style: HostType.mono.copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 92, child: MicroLabel('Pubblico')),
              Expanded(
                child: Text(
                  _ctrl.myPublicEndpoint,
                  style: HostType.mono.copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Il PC usa lo stesso protocollo del telefono: H.264 hardware, KCP '
            'con FEC, relay automatico se il P2P non parte. Il controller si '
            'registra da solo quando premi CONNETTI.',
            style: TextStyle(fontSize: 11.5, color: HostColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryPanel() {
    return HostPanel(
      title: 'Prestazioni live',
      child: Wrap(
        spacing: 18,
        runSpacing: 16,
        children: [
          MetricTile(
            label: 'FPS decodificati',
            value: _ctrl.liveFps.toStringAsFixed(1),
            color: HostColors.accent,
          ),
          MetricTile(
            label: 'FPS ricevuti',
            value: _ctrl.liveRxFps.toStringAsFixed(1),
          ),
          MetricTile(
            label: 'Bitrate',
            value: '${_ctrl.liveBitrateMbps.toStringAsFixed(2)} Mbps',
          ),
          MetricTile(label: 'RTT', value: '${_ctrl.liveRttMs} ms'),
          MetricTile(
            label: 'Latenza',
            value: _ctrl.liveLatencyMs > 0
                ? '${_ctrl.liveLatencyMs.round()} ms'
                : '-',
          ),
          MetricTile(
            label: 'Frame persi',
            value: '${_ctrl.droppedFps.toStringAsFixed(0)}/s',
            color: _ctrl.droppedFps > 0 ? HostColors.warn : null,
          ),
          MetricTile(
            label: 'Video',
            value: _ctrl.videoWidth > 0
                ? '${_ctrl.videoWidth}×${_ctrl.videoHeight}'
                : '-',
          ),
          MetricTile(
            label: 'Audio',
            value: _ctrl.audioActive
                ? 'attivo'
                : _ctrl.remoteOnSamePc && _ctrl.isSessionConnected
                ? 'muto (stesso PC)'
                : _ctrl.audioEnabled
                ? '-'
                : 'muto',
          ),
        ],
      ),
    );
  }

  Widget _buildLogsPanel() {
    return HostPanel(
      title: 'Registro eventi',
      action: TextButton.icon(
        onPressed: _ctrl.logs.isEmpty ? null : _ctrl.clearLogs,
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: const Icon(Icons.delete_sweep_rounded, size: 15),
        label: const Text('Pulisci', style: TextStyle(fontSize: 12)),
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
              ? const Center(
                  child: Text(
                    'Nessun evento.',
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
                        line.contains('non ') ||
                        line.contains('ATTENZIONE');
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
