import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/l10n.dart';
import 'protocol/rv_protocol.dart';
import 'screens/phone_host_screen.dart';
import 'screens/remote_session_screen.dart';
import 'services/controller_session_service.dart';
import 'services/host_storage_service.dart';
import 'services/phone_tools.dart';
import 'session/address_book.dart';
import 'session/reconnect.dart';
import 'session/ui/companies_view.dart';
import 'session/ui/history_view.dart';
import 'session/ui/kit.dart';
import 'session/ui/tool_views.dart';
import 'ui/app_theme.dart';
import 'ui/home_header.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  L10n.setPreference(await HostStorageService.loadLanguage());
  runApp(const MobileControllerApp());
}

class MobileControllerApp extends StatelessWidget {
  final bool autoConnect;

  const MobileControllerApp({super.key, this.autoConnect = true});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: L10n.current,
      builder: (_, language, _) => MaterialApp(
        title: 'InfinityRemote',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(),
        locale: Locale(language),
        supportedLocales: L10n.languages.keys.map(Locale.new),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AppModeShell(autoConnect: autoConnect),
      ),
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
  bool _connecting = false;
  final Reconnector _reconnector = Reconnector();
  late final BookContext _bookContext = BookContext(
    book: _session.book,
    history: _session.history,
    presence: _session.presence,
    onOpen: (entry, mode) => unawaited(_openEntry(entry, mode)),
    onContact: (kind, value) => unawaited(_contact(kind, value)),
  );
  bool _wasOpen = false;
  bool _wasConnected = false;
  bool _sessionOpen = false;

  /// Come rifare l'ultima connessione, se cade.
  ({int id, String password, int codec, OpenMode mode})? _last;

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
    if (!mounted) return;
    final open = _session.isSessionConnected;
    final connected = open && _session.hostAnswered;
    if (connected && !_wasConnected) {
      final again = _reconnector.active;
      _reconnector.stop();
      if (again) unawaited(_showSession(_last?.mode ?? OpenMode.control));
    }
    if (!open && _wasOpen) {
      if (_wasConnected) {
        _onDropped();
      } else {
        _reconnector.unanswered(_session.lastCloseReason);
      }
    }
    _wasOpen = open;
    _wasConnected = connected;
    // Password cambiata o versione vecchia: riprovare non serve.
    if (_reconnector.active &&
        const {2, 4, 5}.contains(_session.lastErrorCode)) {
      _reconnector.stop();
    }
    setState(() {});
  }

  /// La sessione è finita: se nessuno l'ha chiusa si riprova da soli.
  void _onDropped() {
    final last = _last;
    if (last == null) return;
    final reason = _session.lastCloseReason;
    final restart =
        _session.restartPending && (reason == 'remoto' || reason == 'timeout');
    if (!restart && reason != 'timeout') return;
    _reconnector.start(
      id: last.id,
      why: restart ? ReconnectReason.restart : ReconnectReason.dropped,
      attempt: () async {
        final state = _session.connectionState;
        if (!mounted ||
            _connecting ||
            (state != ControllerConnectionState.readyOnline &&
                state != ControllerConnectionState.offline)) {
          return;
        }
        await _session.connectToHost(
          hostId: last.id,
          password: last.password,
          preferredCodec: last.codec,
        );
      },
    );
  }

  Future<void> _showSession(OpenMode mode) async {
    if (_sessionOpen) return;
    _sessionOpen = true;
    _session.setViewOnly(mode == OpenMode.view);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RemoteSessionScreen(
          session: _session,
          openFiles: mode == OpenMode.files,
        ),
      ),
    );
    _sessionOpen = false;
  }

  Future<void> _contact(String kind, String value) async {
    if (!await PhoneTools.contact(kind, value) && mounted) {
      toast(context, tr('Contatto non valido.'));
    }
  }

  void _openHistory() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: Ui.bg,
          appBar: AppBar(
            backgroundColor: Ui.bg,
            surfaceTintColor: Colors.transparent,
            title: Text(
              tr('Registro sessioni'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          body: SafeArea(
            top: false,
            child: HistoryView(
              history: _session.history,
              book: _session.book,
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
              onExport: (text, name) async {
                final path = await PhoneTools.saveText(text, name);
                if (!context.mounted) return;
                toast(
                  context,
                  path == null
                      ? tr('Rapporto non salvato.')
                      : tr('Salvata in {path}', {'path': path}),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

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
    OpenMode mode = OpenMode.control,
  }) async {
    // Un secondo tocco aprirebbe due registrazioni e due schermate.
    if (_connecting) return;
    _reconnector.stop();
    final parsedId =
        presetHostId ?? RvProtocol.parseDeviceId(_targetIdCtrl.text);
    if (parsedId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Inserisci un ID valido a 9 cifre (es. 123 456 789).'),
          ),
        ),
      );
      return;
    }

    final pass = presetPass ?? _passwordCtrl.text;
    final codec = presetCodec ?? _preferredCodec;
    final port = int.tryParse(_serverPortCtrl.text.trim()) ?? 21116;
    final typedHost = _serverIpCtrl.text.trim();
    final customHost =
        typedHost.isNotEmpty &&
        typedHost != '127.0.0.1' &&
        typedHost.toLowerCase() != 'localhost';
    final serverChanged =
        port != _session.serverPort ||
        (customHost && typedHost != _session.serverHost);

    setState(() => _connecting = true);
    try {
      // Server modificato a mano: la registrazione attuale vale per l'altro.
      final registered =
          !serverChanged ||
          await _session.registerWithRendezVous(host: typedHost, port: port);
      if (registered && mounted) {
        _last = (id: parsedId, password: pass, codec: codec, mode: mode);
        await _session.connectToHost(
          hostId: parsedId,
          password: pass,
          preferredCodec: codec,
        );
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }

    if (!mounted) return;
    _serverIpCtrl.text = _session.serverHost;
    _serverPortCtrl.text = _session.serverPort.toString();
    if (_session.statusError == null) await _showSession(mode);
  }

  @override
  void dispose() {
    _reconnector.dispose();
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
        return (tr('OFFLINE'), AppColors.danger);
      case ControllerConnectionState.registering:
        return (tr('REGISTRO'), AppColors.warn);
      case ControllerConnectionState.readyOnline:
        return (tr('ONLINE'), AppColors.accent);
      case ControllerConnectionState.connecting:
      case ControllerConnectionState.punching:
        return (tr('CONNESSIONE'), AppColors.warn);
      case ControllerConnectionState.connectedP2pLan:
      case ControllerConnectionState.connectedP2pWan:
      case ControllerConnectionState.connectedRelay:
        return (tr('SESSIONE'), AppColors.accent);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor) = _statusInfo();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            HomeHeader(
              statusLabel: statusLabel,
              statusColor: statusColor,
              hostMode: false,
              onSwitchMode: widget.onSwitchToHost,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
                children: [
                  ReconnectBanner(
                    _reconnector,
                    onStop: _session.disconnectFromHost,
                  ),
                  LastSessionCard(_session.history),
                  _buildConnectPanel(),
                  if (_session.statusError != null && !_reconnector.active) ...[
                    const SizedBox(height: 12),
                    _buildErrorBanner(_session.statusError!),
                  ],
                  const SizedBox(height: 14),
                  AppPanel(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    child: CompaniesSection(_bookContext),
                  ),
                  const SizedBox(height: 14),
                  AppPanel(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: UiTile(
                      icon: Icons.history_rounded,
                      title: tr('Registro sessioni'),
                      subtitle: tr('Tempo per azienda, note e rapporto'),
                      onTap: _openHistory,
                    ),
                  ),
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

  Widget _buildConnectPanel() {
    return AppPanel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(tr('Controlla un PC o un telefono')),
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
              inputFormatters: [DeviceIdFormatter()],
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
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 14,
              ),
            ),
          ),
          const SizedBox(height: 16),
          MicroLabel(tr('Codec video')),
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
              onPressed: _connecting ? null : () => _connectToTargetPc(),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _connecting ? tr('CONNESSIONE...') : tr('CONNETTI AL PC'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_connecting)
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.muted,
                      ),
                    )
                  else
                    const Icon(Icons.arrow_outward_rounded, size: 17),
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
    final supported = _session.supportedCodecs.contains(value);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      tooltip: supported ? null : tr('Questo telefono non apre questo codec'),
      onSelected: supported
          ? (_) => setState(() => _preferredCodec = value)
          : null,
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

  Future<void> _openEntry(BookEntry entry, OpenMode mode) async {
    _targetIdCtrl.text = BookEntry.formatId(entry.id);
    _passwordCtrl.text = entry.password;
    final home = (
      host: _serverIpCtrl.text.trim(),
      port: int.tryParse(_serverPortCtrl.text.trim()) ?? 21116,
    );
    final elsewhere = entry.server.isNotEmpty && entry.server != home.host;
    if (elsewhere) {
      _serverIpCtrl.text = entry.server;
      _serverPortCtrl.text = '${entry.port > 0 ? entry.port : 21116}';
    }
    await _connectToTargetPc(
      presetHostId: entry.id,
      presetPass: entry.password,
      // Con "Auto" vale il codec usato l'ultima volta.
      presetCodec: _preferredCodec == RvProtocol.codecAuto
          ? entry.codec
          : _preferredCodec,
      mode: mode,
    );
    if (!elsewhere || !mounted) return;
    // Un dispositivo su un altro server non cambia quello di sempre.
    _serverIpCtrl.text = home.host;
    _serverPortCtrl.text = '${home.port}';
    await _registerServer();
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
          // Sopra serve posto per le etichette dei campi.
          childrenPadding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
          iconColor: AppColors.accent,
          collapsedIconColor: AppColors.muted,
          shape: const Border(),
          collapsedShape: const Border(),
          title: MicroLabel(tr('Avanzate')),
          subtitle: Text(
            tr('Server, identità, log'),
            style: TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _serverIpCtrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      labelText: tr('Server'),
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
                  child: Text(tr('Registra'), style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _infoRow(tr('Questo telefono'), _session.formattedMyId),
            const SizedBox(height: 8),
            _infoRow('LAN', _session.myLanIp),
            const SizedBox(height: 8),
            _infoRow(tr('Pubblico'), _session.myPublicEndpoint),
            const SizedBox(height: 8),
            _infoRow(
              'Decoder AV1',
              _session.av1Accelerated
                  ? tr('Hardware')
                  : _session.av1Supported
                  ? tr('Software')
                  : tr('Non disponibile'),
            ),
            const SizedBox(height: 16),
            MicroLabel(tr('Log rete')),
            const SizedBox(height: 8),
            Container(
              height: 124,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: _session.logs.isEmpty
                  ? Center(
                      child: Text(
                        tr('Nessun evento.'),
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    )
                  : ListView.builder(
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
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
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
