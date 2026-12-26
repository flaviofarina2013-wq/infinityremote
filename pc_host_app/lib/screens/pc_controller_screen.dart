import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../native/system_tools.dart';
import '../protocol/rv_protocol.dart';
import '../services/host_ui_prefs.dart';
import '../services/pc_controller_service.dart';
import '../session/address_book.dart';
import '../session/reconnect.dart';
import '../session/remote_tools.dart';
import '../session/saved_scripts.dart';
import '../session/session_history.dart';
import '../session/ui/companies_view.dart';
import '../session/ui/history_view.dart';
import '../session/ui/kit.dart';
import '../session/ui/tool_views.dart';
import '../ui/host_theme.dart';
import '../ui/language_button.dart';
import 'controller_tools_panel.dart';

/// Opzioni di avvio da riga di comando, per aprire l'app direttamente in
/// modalità controller: `pc_host_app.exe --control 123456789 [--server IP]
/// [--port 21116] [--password PW] [--codec h264|h265|vp9|av1]
/// [--view | --files]`. Senza `--password` vale quella della rubrica.
class PcLaunchOptions {
  final int? controlId;
  final String? serverHost;
  final int? serverPort;
  final String? password;
  final int? codec;
  final int? fps;
  final int? bitrateKbps;
  final bool noAudio;
  final OpenMode mode;

  const PcLaunchOptions({
    this.controlId,
    this.serverHost,
    this.serverPort,
    this.password,
    this.codec,
    this.fps,
    this.bitrateKbps,
    this.noAudio = false,
    this.mode = OpenMode.control,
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
    var mode = OpenMode.control;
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
      if (a == '--view') mode = OpenMode.view;
      if (a == '--files') mode = OpenMode.files;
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
      mode: mode,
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

enum _Section { connect, companies, history }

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
  late final AddressBook _book = AddressBook(
    () async => HostUiPrefs.sibling('rubrica.json')!,
    protect: SystemTools.protect,
    unprotect: SystemTools.unprotect,
  );
  bool _rememberPassword = false;
  final SessionHistory _history = SessionHistory(
    () async => HostUiPrefs.sibling('registro.json')!,
  );
  final SavedScripts _scripts = SavedScripts(
    () async => HostUiPrefs.sibling('comandi.json')!,
  );
  final Reconnector _reconnector = Reconnector();
  late final AppLifecycleListener _focus;
  late final BookContext _bookContext = BookContext(
    book: _book,
    history: _history,
    presence: _ctrl.presence,
    onOpen: (entry, mode) => unawaited(_openEntry(entry, mode)),
    onNewWindow: (entry) => unawaited(_openWindow(entry)),
    onShortcut: (entry) => unawaited(_makeShortcut(entry)),
    onContact: (kind, value) => unawaited(_contact(kind, value)),
  );
  _Section _section = _Section.connect;
  bool _sectionChosen = false;

  /// Come rifare l'ultima connessione, se cade.
  Future<void> Function()? _again;

  /// Pannello aperto da solo per chiedere il codice di verifica.
  bool _panelForCode = false;

  /// Pannello degli strumenti aperto accanto al video, null = solo video.
  ToolsTab? _panel;
  static const double _panelWidth = 400;
  bool _wasOpen = false;
  bool _wasConnected = false;

  /// Si apre il gestore dei file appena gli strumenti sono pronti.
  bool _filesWhenReady = false;

  @override
  void initState() {
    super.initState();
    _ctrl = PcControllerService();
    _ctrl.addListener(_onStateChanged);
    _ctrl.onToolsRequested = () =>
        _showPanel(_panel == null ? _suggestedTab() : null);
    _ctrl.onRemoteInfo = _rememberInfo;
    _ctrl.onFilesDropped = _sendDropped;
    _ctrl.watchedIds = () => [
      for (final e in _book.entries)
        if (e.server.isEmpty || e.server == _serverIpCtrl.text.trim()) e.id,
    ];
    _book.onRenamed = _history.renameCompany;
    _reconnector.addListener(_onReconnect);
    // Un'altra finestra può avere cambiato rubrica e registro.
    _focus = AppLifecycleListener(
      onResume: () {
        unawaited(_book.refresh());
        unawaited(_history.refresh());
      },
    );
    final server = HostUiPrefs.loadServer();
    if (server != null) {
      _serverIpCtrl.text = server.host;
      _serverPortCtrl.text = '${server.port}';
    }
    final loading = _book.load().then((_) {
      if (!mounted || _sectionChosen || _book.entries.isEmpty) return;
      if (widget.launch.controlId == null) {
        setState(() => _section = _Section.companies);
      }
    });
    unawaited(_history.load());
    unawaited(_scripts.load());
    _bootstrap(loading);
  }

  Future<void> _bootstrap(Future<void> loading) async {
    await _ctrl.initialize();
    await loading;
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
      final entry = _book.find(launch.controlId!);
      if (entry != null && launch.password == null) {
        await _openEntry(entry, launch.mode);
      } else {
        _targetIdCtrl.text = RvProtocol.formatDeviceId(launch.controlId!);
        _passwordCtrl.text = launch.password ?? '';
        await _connect(mode: launch.mode);
      }
    }
    if (!mounted) return;
    if (launch.serverHost != null || HostUiPrefs.loadServer() != null) {
      _stayOnline();
    }
    setState(() {});
  }

  void _stayOnline() => _ctrl.stayOnline(
    _serverIpCtrl.text.trim(),
    int.tryParse(_serverPortCtrl.text.trim()) ?? 21116,
  );

  bool get _busy =>
      _ctrl.isSessionConnected ||
      _ctrl.isNegotiating ||
      _ctrl.connectionState == PcControllerState.registering;

  void _onReconnect() {
    if (mounted) setState(() {});
  }

  /// La sessione è finita: se nessuno l'ha chiusa si riprova da soli.
  void _onDropped() {
    _history.end();
    final id = RvProtocol.parseDeviceId(_targetIdCtrl.text);
    final again = _again;
    if (id == null || again == null) return;
    final reason = _ctrl.lastCloseReason;
    final restart =
        _ctrl.restartPending && (reason == 'remoto' || reason == 'timeout');
    if (!restart && reason != 'timeout') return;
    _reconnector.start(
      id: id,
      why: restart ? ReconnectReason.restart : ReconnectReason.dropped,
      attempt: () async {
        if (mounted && !_busy) await again();
      },
    );
  }

  void _stop() {
    _reconnector.stop();
    _ctrl.disconnectFromHost();
  }

  void _onStateChanged() {
    if (!mounted) return;
    final open = _ctrl.isSessionConnected;
    final connected = open && _ctrl.hostAnswered;
    if (connected && !_wasConnected) {
      _reconnector.stop();
      _rememberConnection();
    }
    if (!open && _wasOpen) {
      _panel = null;
      _panelForCode = false;
      _filesWhenReady = false;
      if (_wasConnected) {
        _onDropped();
      } else {
        _reconnector.unanswered(_ctrl.lastCloseReason);
      }
    }
    _wasOpen = open;
    _wasConnected = connected;
    // Password cambiata o versione vecchia: riprovare non serve.
    if (_reconnector.active &&
        const {2, 4, 5}.contains(_ctrl.lastErrorCode)) {
      _reconnector.stop();
    }
    // Il video copre tutto: il codice si chiede nel pannello accanto.
    final code = _ctrl.tools?.codeNeeded == true;
    if (code && _panel == null) {
      _panelForCode = true;
      _showPanel(ToolsTab.actions);
      unawaited(_ctrl.focusPanel());
    } else if (!code && _panelForCode) {
      _panelForCode = false;
      _showPanel(null);
    }
    if (_filesWhenReady && _ctrl.tools?.remote != null) {
      _filesWhenReady = false;
      _showPanel(ToolsTab.files);
    }
    setState(() {});
  }

  /// Il pannello si apre su quello che aspetta una risposta.
  ToolsTab _suggestedTab() {
    final tools = _ctrl.tools;
    if (tools?.pendingOffer != null) return ToolsTab.files;
    return (tools?.unread ?? 0) > 0 ? ToolsTab.chat : ToolsTab.actions;
  }

  void _showPanel(ToolsTab? tab) {
    if (!mounted) return;
    setState(() => _panel = tab);
    if (tab != null) _ctrl.clearToolsAlert();
    _ctrl.setDrawMode(tab == ToolsTab.draw);
    // File e riga di comando hanno bisogno di tutta la finestra.
    final width = switch (tab) {
      null => 0,
      ToolsTab.files || ToolsTab.terminal => -1,
      _ => (_panelWidth * MediaQuery.devicePixelRatioOf(context)).round(),
    };
    unawaited(_ctrl.setPanelWidth(width));
  }

  void _rememberConnection() {
    final id = _ctrl.targetHostId;
    if (id == null) return;
    final entry = _book.find(id) ?? BookEntry(id: id);
    entry
      ..lastConnected = DateTime.now()
      ..codec = _codec;
    if (_rememberPassword) entry.password = _passwordCtrl.text;
    _book.put(entry);
    _history.begin(entry);
  }

  void _rememberInfo(int id, RemoteInfo info) {
    final entry = _book.find(id);
    if (entry == null) return;
    if (entry.name.isEmpty) entry.name = info.name;
    entry.os = info.os;
    if (info.macs.isNotEmpty) entry.macs = info.macs;
    _book.put(entry);
    _history.update(entry);
  }

  void _sendDropped(List<String> paths) {
    final tools = _ctrl.tools;
    if (tools == null) return;
    tools.transfers.uploadPaths(paths, '');
    _showPanel(ToolsTab.actions);
  }

  /// Un'altra sessione accanto a questa, in una finestra sua.
  Future<void> _openWindow(
    BookEntry entry, [
    OpenMode mode = OpenMode.control,
  ]) async {
    // Prima si salva: la finestra nuova legge la password dalla rubrica.
    await _book.save();
    try {
      await Process.start(Platform.resolvedExecutable, [
        '--control',
        '${entry.id}',
        if (mode == OpenMode.view) '--view',
        if (mode == OpenMode.files) '--files',
      ], mode: ProcessStartMode.detached);
    } catch (_) {
      if (mounted) toast(context, tr('Finestra non aperta.'));
    }
  }

  Future<void> _makeShortcut(BookEntry entry) async {
    final path = await SystemTools.shortcut(
      '${entry.label} - InfinityRemote',
      '--control ${entry.id}',
    );
    if (!mounted) return;
    toast(
      context,
      path == null
          ? tr('Collegamento non creato.')
          : tr('Collegamento creato sul desktop.'),
    );
  }

  /// Telefono o posta: si apre il programma che Windows usa per quello.
  Future<void> _contact(String kind, String value) async {
    final clean = kind == 'tel'
        ? value.replaceAll(RegExp(r'[^0-9+]'), '')
        : value.trim();
    final ok = kind == 'tel'
        ? clean.length >= 3
        : RegExp(r'^[\w.+\-]+@[\w\-]+(\.[\w\-]+)+$').hasMatch(clean);
    if (ok) {
      try {
        await Process.run('rundll32.exe', [
          'url.dll,FileProtocolHandler',
          '$kind:$clean',
        ]);
        return;
      } catch (_) {}
    }
    if (mounted) toast(context, tr('Contatto non valido.'));
  }

  Future<void> _saveReport(String text, String name) async {
    String? path;
    try {
      final folder = PcControllerService.userFolder('Documents');
      await folder.create(recursive: true);
      final file = File('${folder.path}\\$name');
      await file.writeAsBytes(utf8.encode(text), flush: true);
      path = file.path;
    } catch (_) {}
    if (!mounted) return;
    if (path == null) {
      toast(context, tr('Rapporto non salvato. Se è aperto in Excel, chiudilo.'));
      return;
    }
    toast(context, tr('Salvata in {path}', {'path': path}));
    showInFolder(path);
  }

  Future<void> _openEntry(BookEntry entry, OpenMode mode) async {
    if (_ctrl.isSessionConnected) return _openWindow(entry, mode);
    if (_busy) return;
    _targetIdCtrl.text = BookEntry.formatId(entry.id);
    _passwordCtrl.text = entry.password;
    _rememberPassword = entry.password.isNotEmpty;
    if (entry.codec != RvProtocol.codecAuto) _codec = entry.codec;
    setState(() {});
    await _connect(mode: mode, entry: entry);
  }

  Future<void> _connect({
    OpenMode mode = OpenMode.control,
    BookEntry? entry,
  }) async {
    if (!_bootstrapped) return;
    final hostId = RvProtocol.parseDeviceId(_targetIdCtrl.text);
    if (hostId == null) {
      _ctrl.statusError = tr(
        'Inserisci un ID valido a 9 cifre (es. 123 456 789).',
      );
      _ctrl.addLog(_ctrl.statusError!);
      return;
    }
    var host = _serverIpCtrl.text.trim();
    var port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    if (entry != null && entry.server.isNotEmpty) {
      host = entry.server;
      port = entry.port > 0 ? entry.port : 21116;
    } else if (host.isNotEmpty) {
      HostUiPrefs.saveServer(host, port);
    }
    _reconnector.stop();
    _ctrl.setViewOnly(mode == OpenMode.view);
    _filesWhenReady = mode == OpenMode.files;
    final password = _passwordCtrl.text;
    final codec = _codec;
    Future<void> open() => _ctrl.connectToHost(
      hostId: hostId,
      password: password,
      preferredCodec: codec,
      serverOverride: host,
      portOverride: port,
    );
    _again = open;
    await open();
    if (mounted && entry?.server.isNotEmpty != true) _stayOnline();
  }

  @override
  void dispose() {
    _focus.dispose();
    _reconnector.dispose();
    _ctrl.removeListener(_onStateChanged);
    _history.dispose();
    _scripts.dispose();
    _ctrl.dispose();
    _book.dispose();
    _serverIpCtrl.dispose();
    _serverPortCtrl.dispose();
    _targetIdCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  (String, Color, IconData) _badgeInfo(PcControllerState state) {
    switch (state) {
      case PcControllerState.offline:
        return (tr('OFFLINE'), HostColors.danger, Icons.cloud_off_rounded);
      case PcControllerState.registering:
        return (tr('REGISTRAZIONE...'), HostColors.warn, Icons.sync_rounded);
      case PcControllerState.readyOnline:
        return (
          tr('ONLINE · PRONTO'),
          HostColors.ok,
          Icons.check_circle_rounded,
        );
      case PcControllerState.connecting:
        return (tr('CONNESSIONE...'), HostColors.warn, Icons.sync_rounded);
      case PcControllerState.punching:
        return (tr('APERTURA NAT...'), HostColors.warn, Icons.bolt_rounded);
      case PcControllerState.connectedP2pLan:
        return (tr('P2P DIRETTO · LAN'), HostColors.info, Icons.lan_rounded);
      case PcControllerState.connectedP2pWan:
        return (tr('P2P DIRETTO · WAN'), HostColors.info, Icons.public_rounded);
      case PcControllerState.connectedRelay:
        return ('RELAY KCP', HostColors.warn, Icons.swap_horiz_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = _badgeInfo(_ctrl.connectionState);
    final panel = _ctrl.isSessionConnected ? _panel : null;
    final wide = panel == ToolsTab.files || panel == ToolsTab.terminal;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                _buildTopBar(label, color, icon),
                _buildSections(),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
          if (panel != null)
            Positioned(
              key: const ValueKey('strumenti'),
              top: 0,
              right: 0,
              bottom: 0,
              width: wide ? MediaQuery.sizeOf(context).width : _panelWidth,
              child: ControllerToolsPanel(
                controller: _ctrl,
                scripts: _scripts,
                initialTab: panel,
                onTab: _showPanel,
                onClose: () => _showPanel(null),
              ),
            ),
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
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(label: label, color: color, icon: icon),
            ),
          ),
          const SizedBox(width: 12),
          if (_ctrl.isSessionConnected) ...[
            MicroLabel(tr('Remoto')),
            const SizedBox(width: 8),
            Text(
              _ctrl.formattedTargetId,
              style: HostType.mono.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: HostColors.info,
              ),
            ),
            const SizedBox(width: 12),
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
              label: Text(
                tr('Fai controllare questo PC'),
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(width: 6),
          const LanguageButton(),
        ],
      ),
    );
  }

  Widget _buildSections() {
    Widget tab(_Section value, IconData icon, String label) {
      final selected = value == _section;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: TextButton.icon(
          onPressed: () => setState(() {
            _section = value;
            _sectionChosen = true;
          }),
          style: TextButton.styleFrom(
            foregroundColor: selected ? Ui.accent : Ui.muted,
            backgroundColor: selected
                ? Ui.accent.withValues(alpha: 0.12)
                : Colors.transparent,
            minimumSize: const Size(0, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: Icon(icon, size: 17),
          label: Text(
            label,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            tab(_Section.connect, Icons.arrow_outward_rounded, tr('Connetti')),
            tab(_Section.companies, Icons.business_rounded, tr('Aziende')),
            tab(
              _Section.history,
              Icons.history_rounded,
              tr('Registro sessioni'),
            ),
          ],
        ),
      ),
    );
  }

  /// Quello che serve vedere da ogni sezione: tentativi, errori e nota
  /// dell'ultima sessione.
  Widget _buildNotices() {
    final target = _book.find(
      RvProtocol.parseDeviceId(_targetIdCtrl.text) ?? 0,
    );
    final connecting = _ctrl.isNegotiating && !_reconnector.active;
    final error = _reconnector.active ? null : _ctrl.statusError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ReconnectBanner(_reconnector, onStop: _ctrl.disconnectFromHost),
        LastSessionCard(_history),
        if (_section != _Section.connect && connecting)
          _notice(
            Ui.accent,
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            tr('Mi collego a {name}...', {
              'name': target?.label ?? _targetIdCtrl.text,
            }),
            TextButton(onPressed: _stop, child: Text(tr('Annulla'))),
          )
        else if (error != null)
          _notice(
            HostColors.danger,
            const Icon(
              Icons.error_outline_rounded,
              size: 17,
              color: HostColors.danger,
            ),
            error,
            null,
          ),
      ],
    );
  }

  Widget _notice(Color color, Widget leading, String text, Widget? action) =>
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
            ?action,
          ],
        ),
      );

  Widget _buildBody() => switch (_section) {
    _Section.connect => _buildConnect(),
    _Section.companies => LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 760
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildNotices(),
                  Expanded(child: CompaniesPane(_bookContext)),
                ],
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildNotices(),
                  HostPanel(child: CompaniesSection(_bookContext)),
                ],
              ),
            ),
    ),
    _Section.history => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildNotices(),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: HostColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: HostColors.line),
              ),
              child: HistoryView(
                history: _history,
                book: _book,
                onExport: _saveReport,
              ),
            ),
          ),
        ],
      ),
    ),
  };

  Widget _buildConnect() {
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildNotices(),
        _buildConnectPanel(),
        const SizedBox(height: 14),
        _buildServerPanel(),
      ],
    );
  }

  Widget _buildConnectPanel() {
    final connected = _ctrl.isSessionConnected;
    final negotiating = _ctrl.isNegotiating;
    final registering = _ctrl.connectionState == PcControllerState.registering;
    // Durante l'aggancio lo stesso tasto annulla il tentativo.
    final stopAction = connected || negotiating;
    return HostPanel(
      title: tr('Controlla un altro PC o un telefono'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _targetIdCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [DeviceIdFormatter()],
            style: HostType.mono.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.5,
            ),
            decoration: InputDecoration(
              labelText: tr('ID dispositivo remoto (9 cifre)'),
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
              labelText: tr('Password (opzionale)'),
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
              suffixIcon: IconButton(
                iconSize: 18,
                tooltip: _obscurePassword
                    ? tr('Mostra password')
                    : tr('Nascondi password'),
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
          const SizedBox(height: 4),
          Row(
            children: [
              Checkbox(
                value: _rememberPassword,
                visualDensity: VisualDensity.compact,
                onChanged: (v) =>
                    setState(() => _rememberPassword = v ?? false),
              ),
              Expanded(
                child: Text(
                  tr('Ricorda la password nella rubrica'),
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: HostColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
                    selected: {_codec},
                    onSelectionChanged: (sel) {
                      setState(() => _codec = sel.first);
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _ctrl.videoQuality,
            decoration: InputDecoration(labelText: tr('Qualità video')),
            items: [
              DropdownMenuItem(
                value: 0,
                child: Text(tr('Adattiva')),
              ),
              DropdownMenuItem(value: 1080, child: Text(tr('1080p fissa'))),
              DropdownMenuItem(value: 720, child: Text('720p')),
              DropdownMenuItem(value: 480, child: Text('480p')),
              DropdownMenuItem(
                value: 360,
                child: Text(tr('360p · rete lenta, senza audio')),
              ),
            ],
            onChanged: (value) {
              if (value != null) _ctrl.setVideoQuality(value);
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: registering
                      ? null
                      : stopAction
                      ? _stop
                      : _connect,
                  style: stopAction
                      ? FilledButton.styleFrom(
                          backgroundColor: HostColors.danger.withValues(
                            alpha: 0.14,
                          ),
                          foregroundColor: HostColors.danger,
                          side: BorderSide(
                            color: HostColors.danger.withValues(alpha: 0.5),
                          ),
                        )
                      : null,
                  icon: Icon(
                    connected
                        ? Icons.call_end_rounded
                        : negotiating
                        ? Icons.close_rounded
                        : Icons.arrow_outward_rounded,
                    size: 17,
                  ),
                  label: Text(
                    connected
                        ? tr('DISCONNETTI')
                        : negotiating
                        ? tr('ANNULLA')
                        : registering
                        ? tr('CONNESSIONE...')
                        : tr('CONNETTI'),
                  ),
                ),
              ),
            ],
          ),
          if (connected) ...[
            const SizedBox(height: 12),
            Text(
              tr(
                'Finestra video attiva. Premi Ctrl+Alt+Q per chiudere la sessione e tornare a questa schermata.',
              ),
              style: TextStyle(fontSize: 11.5, color: HostColors.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildServerPanel() {
    return HostPanel(
      title: tr('Server rendez-vous e identità'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _serverIpCtrl,
                  decoration: InputDecoration(
                    labelText: tr('IP o dominio del server'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 92,
                child: TextField(
                  controller: _serverPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Porta')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(width: 92, child: MicroLabel(tr('ID controller'))),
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
              SizedBox(width: 92, child: MicroLabel(tr('Pubblico'))),
              Expanded(
                child: Text(
                  _ctrl.myPublicEndpoint,
                  style: HostType.mono.copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              'Il collegamento è diretto quando possibile; altrimenti passa dal server.',
            ),
            style: TextStyle(fontSize: 11.5, color: HostColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryPanel() {
    return HostPanel(
      title: tr('Prestazioni live'),
      child: Wrap(
        spacing: 18,
        runSpacing: 16,
        children: [
          MetricTile(
            label: tr('FPS decodificati'),
            value: _ctrl.liveFps.toStringAsFixed(1),
            color: HostColors.accent,
          ),
          MetricTile(
            label: tr('FPS ricevuti'),
            value: _ctrl.liveRxFps.toStringAsFixed(1),
          ),
          MetricTile(
            label: 'Bitrate',
            value: '${_ctrl.liveBitrateMbps.toStringAsFixed(2)} Mbps',
          ),
          MetricTile(label: 'RTT', value: '${_ctrl.liveRttMs} ms'),
          MetricTile(
            label: tr('Latenza'),
            value: _ctrl.liveLatencyMs > 0
                ? '${_ctrl.liveLatencyMs.round()} ms'
                : '-',
          ),
          MetricTile(
            label: tr('Frame persi'),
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
                ? tr('attivo')
                : _ctrl.remoteOnSamePc && _ctrl.isSessionConnected
                ? tr('muto (stesso PC)')
                : _ctrl.audioEnabled
                ? '-'
                : tr('muto'),
          ),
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
