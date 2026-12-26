import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../audio/audio_player.dart';
import '../input/coordinate_mapper.dart';
import '../input/gamepad_mapper.dart';
import '../network/kcp_transport.dart';
import '../network/peer_paths.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../session/address_book.dart';
import '../session/presence.dart';
import '../session/remote_tools.dart';
import '../session/saved_scripts.dart';
import '../session/session_history.dart';
import '../session/session_link.dart';
import '../video/video_decoder.dart';
import 'clock_offset.dart';
import 'host_storage_service.dart';
import 'phone_tools.dart';
import 'session_lifecycle.dart';

enum ControllerConnectionState {
  offline,
  registering,
  readyOnline,
  connecting,
  punching,
  connectedP2pLan,
  connectedP2pWan,
  connectedRelay,
}

enum PointerControlMode { directTouch, virtualTrackpad }

/// Tag della build, mostrato nei log: serve a verificare che sul telefono sia
/// installata davvero l'APK aggiornata e non una build precedente.
const String kAppVersion = '2.4.0';
const String kControllerBuildTag =
    'v$kAppVersion (2026-12-26) aziende, registro, lavagna e codici';

class ControllerSessionService extends ChangeNotifier {
  final NativeVideoDecoder videoDecoder = NativeVideoDecoder();
  final PcAudioPlayer audioPlayer = PcAudioPlayer();

  RawDatagramSocket? _udpSocket;
  UdpSendQueue? _sendQueue;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _heartbeatTimer;
  Timer? _punchTimer;
  Timer? _statsTimer;
  Timer? _connectTimeoutTimer;
  Timer? _connectRetryTimer;
  Timer? _relayTimer;
  Completer<bool>? _registerAckCompleter;

  ControllerPersistentConfig? _config;
  Uint8List _deviceToken16 = Uint8List(16);
  String serverHost = '127.0.0.1';
  int serverPort = 21116;
  InternetAddress? _resolvedServerIp;

  int? myDeviceId;
  String myPublicEndpoint = '-';
  String myLanIp = '0.0.0.0';
  int onlinePeersCount = 0;
  DateTime? _lastPongAt;

  ControllerConnectionState connectionState = ControllerConnectionState.offline;
  String? statusError;

  int? targetHostId;
  int? activeConvId;
  int? _activeSessionId;
  int _attemptId = 0;
  int _attemptCounter = 0;
  int _sessionGeneration = 0;
  int? _serverInstanceId;
  final SessionLifecycle _lifecycle = SessionLifecycle();
  InternetAddress? _peerDirectIp;
  int? _peerDirectPort;
  final PeerPaths _peerPaths = PeerPaths();

  /// Vero se il datagramma viene dal peer; aggiorna l'indirizzo a cui
  /// rispondere quando il nuovo è più diretto.
  bool _acceptPeerAddress(Datagram dg) {
    if (!_peerPaths.accepts(dg, _peerDirectIp, _peerDirectPort)) return false;
    if (_peerDirectPort == null ||
        PeerPaths.isBetter(dg.address, _peerDirectIp)) {
      _peerDirectIp = dg.address;
      _peerDirectPort = dg.port;
    }
    return true;
  }
  bool _useRelay = false;
  KcpSession? _kcp;
  /// Vero già dopo il primo _onSessionEstablished della sessione: impedisce
  /// di rifare codec/PLI/reset sequenza se un secondo evento (relay o diretto
  /// tardivo) arriva a sessione già avviata (era un altro motivo di sfarfallio).
  bool _sessionStarted = false;

  int selectedCodec = RvProtocol.codecH264;
  int targetBitrateKbps = 4000;
  int targetFps = 60;
  /// 0 = adattiva; altrimenti altezza del profilo fisso.
  int videoQuality = 1080;

  /// Codec "Auto" con decoder H.265 hardware: il PC può scegliere H.265.
  bool _hevcOk = false;
  int _adaptiveStep = 0;

  /// Gradini della qualità adattiva: cala prima la banda, poi gli fps. La
  /// risoluzione resta sempre quella piena.
  static const List<(int kbps, int fps)> _adaptiveSteps = [
    (20000, 60),
    (2500, 60),
    (1600, 60),
    (1000, 45),
    (600, 30),
    (350, 20),
  ];
  int streamMaxHeight = 1080;
  int get _startingHeight => videoQuality == 0 ? 1080 : videoQuality;
  /// Bitrate massimo scelto dall'utente (slider); l'adattamento automatico
  /// per connessioni lente scende sotto questo valore e poi ci torna.
  int userBitrateKbps = 4000;
  bool lowBandwidthMode = false;
  int _slowQualitySeconds = 0;
  int _stableQualitySeconds = 0;

  // Gamepad fisico collegato al telefono (Bluetooth/USB).
  bool gamepadConnected = false;
  String gamepadName = '';
  StreamSubscription<dynamic>? _gamepadSub;
  DateTime _lastPadMotionAt = DateTime.now();
  double _padWheelAccum = 0.0;
  final Set<int> _gamepadKeysDown = <int>{};
  final Set<int> _gamepadMouseDown = <int>{};
  int _padHatVkX = 0;
  int _padHatVkY = 0;
  bool av1Supported = false;
  bool av1Accelerated = false;

  /// Codec che questo telefono sa aprire (più "Auto", sempre valido).
  final Set<int> supportedCodecs = {
    RvProtocol.codecAuto,
    RvProtocol.codecH264,
    RvProtocol.codecH265,
    RvProtocol.codecVp9,
    RvProtocol.codecAv1,
  };

  /// Codec dei frame che arrivano davvero: il PC può averne scelto un altro.
  int streamCodec = RvProtocol.codecAuto;
  DateTime _codecRequestedAt = DateTime.fromMillisecondsSinceEpoch(0);

  PointerControlMode pointerMode = PointerControlMode.directTouch;
  int cursorXNorm = 32767;
  int cursorYNorm = 32767;

  // Preferenze del puntatore, salvate nel config del controller.
  double pointerScale = 1.0;
  int pointerColorValue = 0xFFFFFFFF;
  int pointerStyle = 0; // 0 = freccia, 1 = punto
  double trackpadSensitivity = 1.6;
  bool hapticsEnabled = true;

  int _framesRxInWindow = 0;
  int _droppedFrameCount = 0;
  int _bytesInWindow = 0;
  int _lastFrameSeq = -1;

  /// Vero quando la catena di riferimenti è rotta: si aspetta un IDR prima di
  /// tornare a decodificare (evita immagini sovrapposte).
  bool _waitingForKeyframe = false;
  DateTime _lastPliSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Pipe-line di decodifica: una frame alla volta, in ordine. A 1080p un
  // keyframe può arrivare a raffica e costa più tempo di un P-frame: 6 frame
  // di margine assorbono il picco senza rompere la catena. Normale funzionale
  // la coda resta quasi vuota; solo se il decoder è davvero in ritardo si
  // svuota e si aspetta un IDR.
  /// Ultimo tetto FPS chiesto al PC perché il decoder è in ritardo (0 = nessuno).
  int _decoderFpsRequested = 0;
  /// Quante volte ogni ritmo ha messo in difficoltà il decoder: dopo la
  /// seconda non si ritenta più (la prima può essere solo l'avvio).
  final Map<int, int> _decoderFailures = {};
  /// Secondi consecutivi in cui il decoder regge il tetto attuale.
  int _decoderStableSeconds = 0;
  static const List<int> _decoderFpsSteps = [10, 12, 15, 20, 24, 30, 40, 45, 60];
  int _lastDecodedSnapshot = 0;

  double liveFps = 0.0;
  double liveRxFps = 0.0;
  double liveDropFps = 0.0;
  double liveBitrateMbps = 0.0;
  int liveRttMs = 0;
  double liveLatencyMs = 0.0;
  int _lastDroppedSnapshot = 0;
  String lastRemoteClipboard = '';
  DateTime? hostConnectedAt;
  DateTime? _lastFrameAt;
  DateTime? _lastHostActivityAt;

  /// Il dispositivo ha risposto davvero in questa sessione: per un minuto il
  /// server può credere acceso anche un PC appena spento.
  bool hostAnswered = false;
  final ClockOffset _clockOffset = ClockOffset();
  int _lastClockReplyMs = 0;

  /// Dispositivi salvati, divisi per sede.
  final AddressBook book = AddressBook(
    () => HostStorageService.file('rubrica.json'),
    protect: PhoneTools.protect,
    unprotect: PhoneTools.unprotect,
  );

  /// Sessioni aperte da qui, con tempo e note.
  final SessionHistory history = SessionHistory(
    () => HostStorageService.file('registro.json'),
  );
  final SavedScripts scripts = SavedScripts(
    () => HostStorageService.file('comandi.json'),
  );

  /// Dispositivi accesi secondo il server.
  final PresenceBoard presence = PresenceBoard();
  Timer? _presenceTimer;

  /// Perché è finita l'ultima sessione: locale, remoto, timeout, sicurezza.
  String? lastCloseReason;

  /// La sessione è caduta dopo un riavvio chiesto da qui.
  bool restartPending = false;

  /// Ultimo rifiuto del server, 0 = nessuno.
  int lastErrorCode = 0;

  /// Canale cifrato della sessione.
  SessionLink? _link;
  SessionLink? get link => _link;

  /// Chat, file, comandi; null finché il canale non è cifrato.
  RemoteTools? tools;
  String _linkPassword = '';
  int _linkCodec = RvProtocol.codecAuto;

  /// Solo guardare: tocchi e tastiera non partono.
  bool viewOnly = false;
  bool audioEnabled = true;
  final List<String> logs = [];
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  String get formattedMyId => myDeviceId != null
      ? RvProtocol.formatDeviceId(myDeviceId!)
      : '--- --- ---';

  String get formattedTargetId => targetHostId != null
      ? RvProtocol.formatDeviceId(targetHostId!)
      : '--- --- ---';

  bool get isSessionConnected =>
      connectionState == ControllerConnectionState.connectedP2pLan ||
      connectionState == ControllerConnectionState.connectedP2pWan ||
      connectionState == ControllerConnectionState.connectedRelay;

  void addLog(String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    // Visibile con `adb logcat -s flutter` anche sulle build release.
    debugPrint('[CTRL $ts] $message');
    logs.insert(0, '[$ts] $message');
    if (logs.length > 80) {
      logs.removeLast();
    }
    notifyListeners();
  }

  Future<void> initialize() async {
    final cfg = await HostStorageService.load();
    _config = cfg;
    _deviceToken16 = cfg.deviceToken16;
    serverHost = cfg.serverHost;
    serverPort = cfg.serverPort;
    await _loadBook(cfg);
    pointerScale = cfg.pointerScale;
    pointerColorValue = cfg.pointerColorValue;
    pointerStyle = cfg.pointerStyle;
    trackpadSensitivity = cfg.trackpadSensitivity;
    hapticsEnabled = cfg.hapticsEnabled;

    await videoDecoder.initialize();
    for (final codec in supportedCodecs.toList()) {
      if (codec != RvProtocol.codecAuto &&
          !await videoDecoder.isCodecSupported(codec)) {
        supportedCodecs.remove(codec);
      }
    }
    av1Supported = supportedCodecs.contains(RvProtocol.codecAv1);
    av1Accelerated =
        av1Supported &&
        await videoDecoder.isCodecAccelerated(RvProtocol.codecAv1);
    addLog('Build $kControllerBuildTag');
    addLog(
      'Decoder video inizializzato (textureId=${videoDecoder.textureId ?? "fallback"}, AV1=${av1Supported ? "SI" : "NO"})',
    );
    _startGamepadListener();
    notifyListeners();
  }

  void _startGamepadListener() {
    _gamepadSub?.cancel();
    try {
      _gamepadSub = const EventChannel('com.remotecontrol/gamepad')
          .receiveBroadcastStream()
          .listen(
            _handleGamepadEvent,
            onError: (_) {},
            cancelOnError: false,
          );
    } catch (_) {
      // Piattaforme senza canale gamepad (iOS/desktop): nessun problema.
    }
  }

  void _handleGamepadEvent(dynamic event) {
    if (event is! Map) return;
    final type = event['type']?.toString() ?? '';
    if (type == 'connection') {
      final connected = event['connected'] == true;
      final name = event['name']?.toString() ?? '';
      if (connected == gamepadConnected && name == gamepadName) return;
      gamepadConnected = connected;
      gamepadName = name;
      if (!connected) _releaseGamepadInputs();
      addLog(
        connected
            ? 'Controller gamepad connesso${name.isEmpty ? '' : ': $name'}'
            : 'Controller gamepad disconnesso',
      );
      notifyListeners();
      return;
    }
    if (!isSessionConnected) return;
    if (type == 'key') {
      final keyCode = (event['keyCode'] as num?)?.toInt() ?? 0;
      _handleGamepadKey(keyCode, event['action']?.toString() == 'down');
    } else if (type == 'motion') {
      _handleGamepadMotion(event);
    }
  }

  void _handleGamepadKey(int androidKeyCode, bool down) {
    final mouse = GamepadMapper.mouseButtonForButton(androidKeyCode);
    if (mouse != 0) {
      if (down) {
        if (!_gamepadMouseDown.add(mouse)) return;
      } else {
        if (!_gamepadMouseDown.remove(mouse)) return;
      }
      sendMouseButton(button: mouse, down: down);
      return;
    }
    final vk = GamepadMapper.virtualKeyForButton(androidKeyCode);
    if (vk == 0) return;
    if (down) {
      if (!_gamepadKeysDown.add(vk)) return;
    } else {
      if (!_gamepadKeysDown.remove(vk)) return;
    }
    sendVirtualKey(vk, down);
  }

  void _handleGamepadMotion(Map event) {
    final now = DateTime.now();
    var dt = now.difference(_lastPadMotionAt).inMilliseconds / 1000.0;
    _lastPadMotionAt = now;
    if (dt <= 0 || dt > 0.2) dt = 0.016;
    double axis(String key) => ((event[key] as num?) ?? 0).toDouble();

    final lx = GamepadMapper.applyDeadZone(axis('lx'));
    final ly = GamepadMapper.applyDeadZone(axis('ly'));
    if (lx != 0 || ly != 0) {
      final next = RemoteCoordinateMapper.applyTrackpadDelta(
        currentXNorm: cursorXNorm,
        currentYNorm: cursorYNorm,
        deltaPixels: Offset(lx * dt * 420, ly * dt * 420),
        trackpadSize: const Size(400, 225),
        sensitivity: 1.8,
      );
      sendMouseMoveNorm(next.xNorm, next.yNorm);
    }

    final ry = GamepadMapper.applyDeadZone(axis('ry'));
    if (ry != 0) {
      _padWheelAccum += -ry * dt * 960;
      final notches = _padWheelAccum.truncate();
      if (notches != 0) {
        _padWheelAccum -= notches;
        sendMouseWheel(notches * 120);
      }
    }

    final hx = axis('hatX').round().clamp(-1, 1);
    final hy = axis('hatY').round().clamp(-1, 1);
    final vkX = hx == 0 ? 0 : (hx < 0 ? RvProtocol.vkLeft : RvProtocol.vkRight);
    final vkY = hy == 0 ? 0 : (hy < 0 ? RvProtocol.vkUp : RvProtocol.vkDown);
    if (vkX != _padHatVkX) {
      if (_padHatVkX != 0) sendVirtualKey(_padHatVkX, false);
      _padHatVkX = vkX;
      if (vkX != 0) sendVirtualKey(vkX, true);
    }
    if (vkY != _padHatVkY) {
      if (_padHatVkY != 0) sendVirtualKey(_padHatVkY, false);
      _padHatVkY = vkY;
      if (vkY != 0) sendVirtualKey(vkY, true);
    }
  }

  void _releaseGamepadInputs() {
    for (final vk in _gamepadKeysDown.toList()) {
      sendVirtualKey(vk, false);
    }
    _gamepadKeysDown.clear();
    for (final button in _gamepadMouseDown.toList()) {
      sendMouseButton(button: button, down: false);
    }
    _gamepadMouseDown.clear();
    if (_padHatVkX != 0) {
      sendVirtualKey(_padHatVkX, false);
      _padHatVkX = 0;
    }
    if (_padHatVkY != 0) {
      sendVirtualKey(_padHatVkY, false);
      _padHatVkY = 0;
    }
    _padWheelAccum = 0.0;
  }

  Future<void> _persistConfig() async {
    final cfg = _config;
    if (cfg == null) return;
    cfg.serverHost = serverHost;
    cfg.serverPort = serverPort;
    cfg.pointerScale = pointerScale;
    cfg.pointerColorValue = pointerColorValue;
    cfg.pointerStyle = pointerStyle;
    cfg.trackpadSensitivity = trackpadSensitivity;
    cfg.hapticsEnabled = hapticsEnabled;
    await HostStorageService.save(cfg);
  }

  /// Carica la rubrica e vi porta i PC salvati dalle versioni precedenti, che
  /// tenevano le password in chiaro.
  Future<void> _loadBook(ControllerPersistentConfig cfg) async {
    await Future.wait([book.load(), history.load(), scripts.load()]);
    book.addListener(notifyListeners);
    book.onRenamed = history.renameCompany;
    if (cfg.savedHosts.isEmpty) return;
    for (final h in cfg.savedHosts) {
      if (book.find(h.hostId) != null) continue;
      book.entries.add(
        BookEntry(
          id: h.hostId,
          password: h.lastPassword,
          codec: h.preferredCodec,
          lastConnected: h.lastConnected,
        ),
      );
    }
    if (!await book.save()) return;
    cfg.savedHosts.clear();
    await HostStorageService.save(cfg);
  }

  // --- Canale cifrato e strumenti ---

  void _openLink(PunchInitPacket punch) {
    late final SessionLink link;
    bool current() => !_disposed && _link == link && _kcp != null;
    link = SessionLink(
      isHost: false,
      convId: punch.convId,
      sessionId: punch.sessionId,
      password: _linkPassword,
      sendMain: (message) => current() && _kcp!.send(message),
      sendDatagram: (datagram) {
        if (current()) _sendKcpDatagram(datagram);
      },
      onSecure: () {
        if (current()) _openTools(link);
      },
      onError: (reason) {
        if (!current()) return;
        addLog('Sessione chiusa: verifica della cifratura fallita ($reason).');
        disconnectFromHost(notifyRemote: true, reason: 'sicurezza');
        statusError = tr(
          'Connessione chiusa per sicurezza: la cifratura non corrisponde. Controlla la password e riprova.',
        );
        notifyListeners();
      },
    )..mainQueueDelayMs = () => _kcp?.standingDelayMs ?? 0;
    _link = link;
  }

  void _openTools(SessionLink link) {
    addLog(
      link.verified
          ? 'Canale cifrato e verificato con la password.'
          : 'Canale cifrato. Codice di sicurezza: ${link.safetyCode}',
    );
    final opened = tools = RemoteTools(
      link: link,
      files: const PhoneFiles(),
      permissions: () => HostPermissions(files: false, commands: false),
    );
    RemoteInfo? known;
    opened.addListener(() {
      if (tools != opened) return;
      final info = opened.remote;
      final id = targetHostId;
      if (info != null && info != known && id != null) {
        known = info;
        _rememberRemote(id, info);
      }
      notifyListeners();
    });
    unawaited(
      PhoneTools.deviceName().then((name) {
        if (tools != opened) return;
        opened.sendInfo(
          RemoteInfo(
            name: name,
            os: 'Android',
            version: kAppVersion,
            permissions: HostPermissions(files: false, commands: false),
          ),
        );
      }),
    );
    notifyListeners();
  }

  void _closeTools() {
    final closing = tools;
    if (closing != null) {
      restartPending =
          closing.restartAccepted && closing.remote?.autostart == true;
    }
    history.end();
    tools?.dispose();
    tools = null;
    _link?.dispose();
    _link = null;
    viewOnly = false;
  }

  /// Aggiorna la rubrica con quello che il PC dice di sé.
  void _rememberRemote(int id, RemoteInfo info) {
    final entry = book.find(id);
    if (entry == null) return;
    if (entry.name.isEmpty) entry.name = info.name;
    entry.os = info.os;
    if (info.macs.isNotEmpty) entry.macs = info.macs;
    book.put(entry);
    history.update(entry);
  }

  void _rememberConnection(int id) {
    final entry = book.find(id) ?? BookEntry(id: id);
    entry
      ..password = _linkPassword
      ..codec = _linkCodec
      ..lastConnected = DateTime.now();
    book.put(entry);
    history.begin(entry);
  }

  void _askPresence() {
    final server = _resolvedServerIp;
    final me = myDeviceId;
    if (server == null || me == null) return;
    final ids = [
      for (final e in book.entries)
        if (e.server.isEmpty || e.server == serverHost) e.id,
    ];
    for (var i = 0; i < ids.length; i += RvProtocol.maxPresenceIds) {
      final end = i + RvProtocol.maxPresenceIds;
      _sendQueue?.send(
        RvProtocol.encodePresenceReq(
          sourceId: me,
          token16: _deviceToken16,
          ids: ids.sublist(i, end < ids.length ? end : ids.length),
        ),
        server,
        serverPort,
      );
    }
  }

  /// Manda un messaggio dell'app, cifrato se il canale lo è.
  bool _send(Uint8List message) {
    final kcp = _kcp;
    if (kcp == null) return false;
    final link = _link;
    if (link == null || !link.secure) return kcp.send(message);
    final sent = kcp.send(link.seal(message));
    if (sent) link.sealedSent();
    return sent;
  }

  /// Tocchi, tasti e appunti: con una versione che cifra non partono mai prima
  /// che il canale lo sia.
  bool _sendInput(Uint8List message) {
    if (viewOnly ||
        _link?.state == LinkState.waiting ||
        tools?.waitingApproval == true) {
      return false;
    }
    return _send(message);
  }

  void setViewOnly(bool on) {
    if (on) _releaseGamepadInputs();
    viewOnly = on;
    notifyListeners();
  }

  void setAudioEnabled(bool on) {
    audioEnabled = on;
    _sendStreamAudio(on);
    notifyListeners();
  }

  Uint8List _hashPassword(String password) {
    if (password.trim().isEmpty) {
      return Uint8List(32);
    }
    final digest = sha256.convert(utf8.encode(password.trim()));
    return Uint8List.fromList(digest.bytes);
  }

  bool _isLoopbackHost(String host) {
    final h = host.trim().toLowerCase();
    return h == 'localhost' || h == '::1' || h.startsWith('127.');
  }

  Future<InternetAddress> _detectLocalLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      InternetAddress? best;
      var bestScore = -100;
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        final isVirtual =
            name.contains('vethernet') ||
            name.contains('vmware') ||
            name.contains('virtualbox') ||
            name.contains('vbox') ||
            name.contains('hyper-v') ||
            name.contains('wsl') ||
            name.contains('docker') ||
            name.contains('tailscale');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          var score = 10;
          if (ip.startsWith('192.168.')) {
            score = 40;
          } else if (ip.startsWith('10.')) {
            score = 30;
          } else if (ip.startsWith('172.')) {
            final second = int.tryParse(ip.split('.').elementAt(1)) ?? 0;
            score = second >= 16 && second <= 31 ? 20 : 5;
          }
          if (isVirtual) score -= 25;
          if (score > bestScore) {
            bestScore = score;
            best = addr;
          }
        }
      }
      if (best != null) return best;
    } catch (_) {}
    return InternetAddress.loopbackIPv4;
  }

  /// Cerca il server Rendez-Vous inviando una DiscoverReq in broadcast su ogni
  /// interfaccia IPv4 attiva. Ripete l'invio [attempts] volte (alcuni access
  /// point scartano i primi broadcast) e restituisce il primo indirizzo che
  /// risponde entro [timeout].
  Future<InternetAddress?> discoverRendezVousServer({
    required int port,
    Duration timeout = const Duration(seconds: 2),
    int attempts = 1,
  }) async {
    final sockets = <RawDatagramSocket>[];
    final found = Completer<InternetAddress?>();
    final totalAttempts = attempts < 1 ? 1 : attempts;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final request = RvProtocol.encodeDiscoverReq();
      final targetAddresses = <InternetAddress>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.address.startsWith('169.254.')) continue;
          try {
            final socket = await RawDatagramSocket.bind(addr, 0);
            socket.broadcastEnabled = true;
            sockets.add(socket);
            socket.listen((event) {
              if (event != RawSocketEvent.read) return;
              Datagram? datagram;
              while ((datagram = socket.receive()) != null) {
                final data = datagram!.data;
                if (data.length >= 4 &&
                    data[0] == RvProtocol.magic0 &&
                    data[1] == RvProtocol.magic1 &&
                    data[3] == RvProtocol.opDiscoverAck) {
                  if (!found.isCompleted) found.complete(datagram.address);
                  return;
                }
              }
            }, onError: (_) {});
          } catch (_) {}
          final parts = addr.address.split('.');
          final targets = <String>{
            '255.255.255.255',
            if (parts.length == 4) '${parts[0]}.${parts[1]}.${parts[2]}.255',
          };
          for (final target in targets) {
            try {
              targetAddresses.add(InternetAddress(target));
            } catch (_) {}
          }
        }
      }
      if (sockets.isEmpty) {
        final fallback = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          0,
        );
        fallback.broadcastEnabled = true;
        sockets.add(fallback);
        targetAddresses.add(InternetAddress('255.255.255.255'));
      }

      final deadline = DateTime.now().add(timeout);
      for (var attempt = 0; attempt < totalAttempts; attempt++) {
        for (final socket in sockets) {
          for (final target in targetAddresses) {
            try {
              socket.send(request, target, port);
            } catch (_) {}
          }
        }
        if (found.isCompleted) break;
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        final slice = remaining < const Duration(milliseconds: 700)
            ? remaining
            : const Duration(milliseconds: 700);
        try {
          return await found.future.timeout(slice);
        } on TimeoutException {
          continue;
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      for (final socket in sockets) {
        try {
          socket.close();
        } catch (_) {}
      }
    }
  }

  Future<bool> registerWithRendezVous({
    required String host,
    required int port,
  }) async {
    await _stopSocket();
    serverPort = port;
    statusError = null;
    connectionState = ControllerConnectionState.registering;
    notifyListeners();

    final preferred = host.trim();
    final explicitHost = (preferred.isNotEmpty && !_isLoopbackHost(preferred))
        ? preferred
        : null;

    Future<bool> succeed(String usedHost) async {
      serverHost = _resolvedServerIp?.address ?? usedHost;
      await _persistConfig();
      _startSessionTimers();
      return true;
    }

    // 1. Indirizzo inserito a mano: tentativo diretto, senza attese extra.
    if (explicitHost != null) {
      addLog('Registrazione diretta su $explicitHost:$port');
      if (await _tryRegister(explicitHost, port)) {
        return succeed(explicitHost);
      }
      addLog(
        'Nessuna risposta da $explicitHost: cerco il server in broadcast...',
      );
    } else {
      addLog('Ricerca automatica del server Rendez-Vous sulla LAN...');
    }

    // 2. Auto-discovery in broadcast (più tentativi: alcuni AP scartano il primo).
    final discovered = await discoverRendezVousServer(
      port: port,
      timeout: const Duration(seconds: 2),
      attempts: 3,
    );
    if (discovered != null) {
      final ip = discovered.address;
      if (ip != explicitHost) {
        addLog('Server Rendez-Vous trovato: $ip:$port');
        if (await _tryRegister(ip, port)) {
          return succeed(ip);
        }
      }
    } else {
      addLog('Nessun server trovato in broadcast sulla LAN.');
    }

    // 3. Ultimo tentativo: indirizzo salvato in una sessione precedente.
    final saved = _config?.serverHost.trim() ?? '';
    if (saved.isNotEmpty &&
        !_isLoopbackHost(saved) &&
        saved != explicitHost &&
        saved != discovered?.address) {
      addLog('Tentativo con l\'indirizzo salvato: $saved:$port');
      if (await _tryRegister(saved, port)) {
        return succeed(saved);
      }
    }

    statusError = tr(
      'Server Rendez-Vous non raggiungibile. Verifica che rendezvous_server sia avviato sul PC, che il firewall consenta UDP {port} e che il telefono sia sulla stessa rete Wi-Fi. Poi inserisci l\'IP del PC (es. 192.168.1.50).',
      {'port': port},
    );
    connectionState = myDeviceId != null
        ? ControllerConnectionState.readyOnline
        : ControllerConnectionState.offline;
    addLog(statusError!);
    notifyListeners();
    return false;
  }

  /// Apre un socket UDP, invia [RegisterReq] e attende [RegisterAck] con
  /// retry (fino a ~5 s). Restituisce true solo se il server ha confermato.
  Future<bool> _tryRegister(String host, int port) async {
    InternetAddress resolved;
    try {
      final addrs = await InternetAddress.lookup(
        host,
        type: InternetAddressType.IPv4,
      );
      if (addrs.isEmpty) {
        addLog('DNS: impossibile risolvere $host');
        return false;
      }
      resolved = addrs.first;
    } catch (e) {
      addLog('Errore DNS ($host): $e');
      return false;
    }

    _resolvedServerIp = resolved;
    final lanAddr = await _detectLocalLanIp();
    myLanIp = lanAddr.address;

    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    tuneUdpSocket(socket);
    _sendQueue = UdpSendQueue(socket);
    _udpSocket = socket;
    final localPort = socket.port;
    _socketSub = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg;
          while ((dg = socket.receive()) != null) {
            _handleDatagram(dg!);
          }
        }
      },
      onError: (Object error) {
        addLog('Errore socket UDP: $error');
      },
    );

    addLog(
      'Registrazione su $host:$port (socket UDP $localPort, LAN $myLanIp)',
    );

    final completer = Completer<bool>();
    _registerAckCompleter = completer;
    var ok = false;
    var attempt = 0;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline) && identical(_udpSocket, socket)) {
      attempt++;
      _sendRegisterReq(localPort);
      try {
        ok = await completer.future.timeout(
          Duration(milliseconds: attempt == 1 ? 350 : 900),
        );
        break;
      } on TimeoutException {
        addLog('Nessuna RegisterAck da $host:$port (tentativo $attempt)');
      }
    }
    _registerAckCompleter = null;

    if (!ok) {
      await _socketSub?.cancel();
      _socketSub = null;
      _sendQueue?.clear();
      _sendQueue = null;
      socket.close();
      if (identical(_udpSocket, socket)) _udpSocket = null;
      _resolvedServerIp = null;
    }
    return ok;
  }

  /// Perché l'altro lato risulta uscito. Quando un dispositivo spento di colpo
  /// torna, il server chiude la vecchia sessione: non l'ha chiusa nessuno.
  String _remoteCloseReason(DateTime now) {
    if (!hostAnswered) return 'assente';
    final last = _lastHostActivityAt;
    return last != null && now.difference(last).inSeconds >= 3
        ? 'timeout'
        : 'remoto';
  }

  void _reportUnanswered() {
    if (hostAnswered) return;
    statusError = tr(
      'Il dispositivo remoto non risponde o ha rifiutato la connessione.',
    );
    notifyListeners();
  }

  void _checkHostAlive() {
    final connectedAt = hostConnectedAt;
    if (activeConvId == null || connectedAt == null || !isSessionConnected) return;
    final now = DateTime.now();
    final silent = now.difference(_lastHostActivityAt ?? connectedAt).inSeconds;
    if (silent >= (hostAnswered ? 20 : 10)) {
      addLog('Il PC non risponde da ${silent}s: chiudo la sessione.');
      disconnectFromHost(notifyRemote: true, reason: 'timeout');
      _reportUnanswered();
    } else if (now.difference(_lastFrameAt ?? connectedAt).inSeconds >= 8) {
      // Il PC risponde: recupera il video senza chiudere il collegamento.
      _throttledPli();
    }
  }

  void _startSessionTimers() {
    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => _askPresence(),
    );
    _askPresence();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (_udpSocket == null || _resolvedServerIp == null) return;
      final stalePong =
          _lastPongAt == null ||
          DateTime.now().difference(_lastPongAt!).inSeconds > 45;
      if (myDeviceId != null && !stalePong) {
        final ping = RvProtocol.encodeHeartbeatPing(
          deviceId: myDeviceId!,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        );
        _sendQueue?.send(ping, _resolvedServerIp!, serverPort);
      } else {
        // Il server potrebbe essersi riavviato: rinnoviamo la registrazione.
        _sendRegisterReq(_udpSocket!.port);
      }
    });

    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final decodedNow = videoDecoder.decodedFrames;
      final decodedDelta = decodedNow - _lastDecodedSnapshot;
      _lastDecodedSnapshot = decodedNow;
      liveFps = decodedDelta.toDouble();
      liveRxFps = _framesRxInWindow.toDouble();
      liveDropFps = (_droppedFrameCount - _lastDroppedSnapshot).toDouble();
      _lastDroppedSnapshot = _droppedFrameCount;
      liveBitrateMbps = (_bytesInWindow * 8.0) / 1000000.0;
      liveRttMs = _kcp?.rxSrtt ?? 0;
      if (hostConnectedAt != null) {
        _updateDecoderCapRecovery(decodedDelta);
        _updateConnectionAdaptation();
      }
      _framesRxInWindow = 0;
      _bytesInWindow = 0;
      _checkHostAlive();
      notifyListeners();
    });
  }

  void _sendRegisterReq(int localPort) {
    if (_udpSocket == null || _resolvedServerIp == null) return;
    final pkt = RvProtocol.encodeRegisterReq(
      token16: _deviceToken16,
      deviceType: RvProtocol.deviceMobileController,
      lanIp: myLanIp,
      lanPort: localPort,
      passHash32: Uint8List(32),
    );
    _sendQueue!.send(pkt, _resolvedServerIp!, serverPort);
  }

  Future<void> connectToHost({
    required int hostId,
    required String password,
    required int preferredCodec,
  }) async {
    _linkPassword = password.trim();
    _linkCodec = preferredCodec;
    restartPending = false;
    lastErrorCode = 0;
    if (_udpSocket == null || _resolvedServerIp == null || myDeviceId == null) {
      final ok = await registerWithRendezVous(
        host: serverHost,
        port: serverPort,
      );
      if (!ok) return;
      for (int i = 0; i < 12; i++) {
        if (myDeviceId != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      if (myDeviceId == null) {
        statusError = tr('Registrazione non completata.');
        connectionState = ControllerConnectionState.offline;
        addLog(statusError!);
        notifyListeners();
        return;
      }
    }

    final codec = await _resolveCodec(preferredCodec);
    if (codec == 0) {
      statusError = tr('Nessun decoder video compatibile su questo dispositivo.');
      addLog(statusError!);
      notifyListeners();
      return;
    }

    disconnectFromHost(notifyRemote: isSessionConnected);

    targetHostId = hostId;
    _sessionStarted = false;
    selectedCodec = codec;
    targetBitrateKbps = userBitrateKbps;
    streamMaxHeight = _startingHeight;
    lowBandwidthMode = false;
    _slowQualitySeconds = 0;
    _stableQualitySeconds = 0;
    statusError = null;
    connectionState = ControllerConnectionState.connecting;
    _lastFrameSeq = -1;
    _attemptCounter++;
    _attemptId = _attemptCounter;

    // La richiesta parte per prima: decoder e salvataggio seguono in parallelo.
    final req = RvProtocol.encodeConnectReq(
      sourceId: myDeviceId!,
      targetId: hostId,
      token16: _deviceToken16,
      passHash32: _hashPassword(password),
      attemptId: _attemptId,
    );
    _sendQueue!.send(req, _resolvedServerIp!, serverPort);
    addLog('Invio ConnectReq verso PC ${RvProtocol.formatDeviceId(hostId)}...');
    // Un datagramma perso non deve costare 8 secondi: stesso attemptId, il
    // server risponde con la stessa sessione.
    _connectRetryTimer?.cancel();
    _connectRetryTimer = Timer.periodic(const Duration(milliseconds: 400), (
      timer,
    ) {
      if (connectionState != ControllerConnectionState.connecting ||
          _udpSocket == null ||
          _resolvedServerIp == null) {
        timer.cancel();
        return;
      }
      _sendQueue?.send(req, _resolvedServerIp!, serverPort);
    });
    unawaited(videoDecoder.reset());
    notifyListeners();

    unawaited(_persistConfig());

    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = Timer(const Duration(seconds: 8), () {
      if (connectionState == ControllerConnectionState.connecting) {
        statusError = tr(
          'Nessuna risposta dal server per il dispositivo remoto.',
        );
        _resetPendingSession();
        connectionState = myDeviceId != null
            ? ControllerConnectionState.readyOnline
            : ControllerConnectionState.offline;
        addLog(statusError!);
        notifyListeners();
      }
    });
  }

  void _resetPendingSession() {
    _relayTimer?.cancel();
    _relayTimer = null;
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _attemptId = 0;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
  }

  void _handleDatagram(Datagram dg) {
    final data = dg.data;
    _bytesInWindow += data.length;

    if (RvProtocol.isRvPacket(data)) {
      final parsed = RvProtocol.parse(data);
      if (parsed == null) return;

      switch (parsed) {
        case RegisterAckPacket ack:
          if (ack.status == 0) {
            if (ack.instanceId != 0) {
              if (_serverInstanceId != null &&
                  _serverInstanceId != ack.instanceId) {
                _lifecycle.clear();
              }
              _serverInstanceId = ack.instanceId;
            }
            myDeviceId = ack.assignedId;
            _lastPongAt = DateTime.now();
            myPublicEndpoint = '${ack.publicIp}:${ack.publicPort}';
            final resolved = _resolvedServerIp;
            if (resolved != null && dg.address.address != resolved.address) {
              // PC multi-homed: il server ha risposto da un'altra interfaccia
              // (es. 192.168.x.x invece di 127.0.0.1). Usiamo quella reale.
              _resolvedServerIp = dg.address;
              serverHost = dg.address.address;
              addLog(
                'Server Rendez-Vous confermato su ${dg.address.address}:${dg.port}',
              );
            }
            if (connectionState == ControllerConnectionState.registering ||
                connectionState == ControllerConnectionState.offline) {
              connectionState = ControllerConnectionState.readyOnline;
            }
            addLog(
              'Controller registrato! ID: $formattedMyId | Pubblico: $myPublicEndpoint',
            );
            notifyListeners();
            if (!(_registerAckCompleter?.isCompleted ?? true)) {
              _registerAckCompleter?.complete(true);
            }
          } else {
            statusError = tr(
              'Registrazione rifiutata dal server (codice {code}).',
              {'code': ack.status},
            );
            connectionState = ControllerConnectionState.offline;
            addLog(statusError!);
            notifyListeners();
            if (!(_registerAckCompleter?.isCompleted ?? true)) {
              _registerAckCompleter?.complete(false);
            }
          }
          break;

        case HeartbeatPongPacket pong:
          _lastPongAt = DateTime.now();
          onlinePeersCount = pong.onlinePeersCount;
          notifyListeners();
          break;

        case ConnectErrPacket err:
          if (connectionState != ControllerConnectionState.connecting) {
            break;
          }
          _connectTimeoutTimer?.cancel();
          _connectRetryTimer?.cancel();
          lastErrorCode = err.errorCode;
          statusError = RvProtocol.describeConnectError(err.errorCode);
          if (err.errorCode == RvProtocol.errUpdateRequired) {
            addLog(
              'Dispositivo non aggiornato: aggiorna PC Host e controller all\'ultima versione.',
            );
          }
          _resetPendingSession();
          connectionState = myDeviceId != null
              ? ControllerConnectionState.readyOnline
              : ControllerConnectionState.offline;
          addLog('Connessione rifiutata: $statusError');
          notifyListeners();
          break;

        case PunchInitPacket punch:
          _onPunchInit(punch);
          break;

        case RelayOpenAckPacket relayAck:
          // Solo durante l'aggancio: un ack tardivo non deve spostare sul
          // relay una sessione P2P già avviata.
          if (relayAck.status == 0 &&
              relayAck.sessionId != 0 &&
              relayAck.sessionId == _activeSessionId &&
              relayAck.peerId == targetHostId &&
              (connectionState == ControllerConnectionState.punching ||
                  connectionState == ControllerConnectionState.connecting)) {
            _useRelay = true;
            connectionState = ControllerConnectionState.connectedRelay;
            addLog(
              'Canale KCP Relay attivato con ${RvProtocol.formatDeviceId(relayAck.peerId)}',
            );
            _onSessionEstablished();
            notifyListeners();
          }
          break;

        case RelayKcpDataPacket relayData:
          if (relayData.sessionId != 0 &&
              relayData.sessionId == _activeSessionId &&
              relayData.sourceId == targetHostId &&
              relayData.targetId == myDeviceId && _kcp != null) {
            _lastHostActivityAt = DateTime.now();
            _useRelay = true;
            if (connectionState == ControllerConnectionState.punching ||
                connectionState == ControllerConnectionState.connecting) {
              connectionState = ControllerConnectionState.connectedRelay;
              _onSessionEstablished();
              notifyListeners();
            } else if (connectionState !=
                ControllerConnectionState.connectedRelay) {
              // Il PC e' passato al relay: anche il telefono usa lo stesso
              // percorso e lo mostra (senza riavviare il decoder).
              connectionState = ControllerConnectionState.connectedRelay;
              addLog('Percorso KCP Relay attivato dal PC: uso il relay.');
            }
            if (_link?.handleDatagram(relayData.kcpFrame) != true) {
              _kcp?.input(relayData.kcpFrame);
            }
          }
          break;

        case DisconnectNotifyPacket disc:
          // Un notify rimasto in volo da una sessione precedente non deve
          // chiudere l'aggancio in corso.
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == targetHostId &&
              (isSessionConnected ||
                  connectionState == ControllerConnectionState.connecting ||
                  connectionState == ControllerConnectionState.punching)) {
            addLog(
              'Il PC Host (${RvProtocol.formatDeviceId(disc.sourceId)}) ha chiuso la sessione.',
            );
            disconnectFromHost(
              notifyRemote: false,
              reason: _remoteCloseReason(DateTime.now()),
            );
            _reportUnanswered();
          }
          break;

        case PresenceAckPacket ack:
          presence.apply(ack.states);
          break;

        case DiscoverAckPacket _:
          break;
      }
      return;
    }

    if (data.length >= KcpSession.overhead && activeConvId != null) {
      final bd = ByteData.sublistView(data);
      final conv = bd.getUint32(0, Endian.little);
      if (conv == activeConvId ||
          (_link != null && conv == SessionLink.bulkConv(activeConvId!))) {
        // Una volta sul relay non si torna al diretto: il rimbalzo tra i due
        // canali azzerava la sessione e rifaceva codec/PLI (sfarfallio).
        if (!_useRelay && _kcp != null) {
          if (!_acceptPeerAddress(dg)) return;
          _lastHostActivityAt = DateTime.now();

          final isLan = _isPrivateIp(_peerDirectIp!.address);
          final nextState = isLan
              ? ControllerConnectionState.connectedP2pLan
              : ControllerConnectionState.connectedP2pWan;
          if (connectionState != nextState) {
            connectionState = nextState;
            addLog(
              'Tunnel KCP P2P diretto (${isLan ? "LAN" : "WAN"}) con ${dg.address.address}:${dg.port}',
            );
            _onSessionEstablished();
            notifyListeners();
          }
        }
        if (_link?.handleDatagram(data) != true) _kcp?.input(data);
      }
    }
  }

  bool _isPrivateIp(String ip) {
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('127.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
  }

  /// Vero se l'IP indicato è nella stessa /24 dell'indirizzo LAN del telefono
  /// (cioè il PC è raggiungibile direttamente, senza passare da Internet).
  bool _looksLikeLocalSubnet(String ip) {
    final mine = myLanIp.split('.');
    final other = ip.split('.');
    if (mine.length != 4 || other.length != 4) return false;
    return mine[0] == other[0] && mine[1] == other[1] && mine[2] == other[2];
  }

  void _onPunchInit(PunchInitPacket punch) {
    // PC Host v0x01: nessuna identita' di sessione. Il server gli risponde
    // con UpdateRequired; qui non si apre nulla senza sessionId.
    if (punch.sessionId == 0) {
      addLog(
        'PC Host non aggiornato (protocollo v0x01): aggiorna l\'app PC Host.',
      );
      return;
    }
    final owner = SessionOwner(
      role: SessionRole.controller,
      generation: _sessionGeneration,
      peerId: punch.peerId,
      sessionId: punch.sessionId,
      convId: punch.convId,
      attemptId: punch.attemptId,
    );
    if (_lifecycle.isClosed(owner)) {
      addLog('PunchInit ignorato: sessione gia chiusa.');
      return;
    }
    // PUNCH duplicato per la sessione già in corso: non ricreare KCP e stato,
    // altrimenti il video si apre e si chiude in continuazione.
    if (punch.convId == activeConvId &&
        punch.peerId == targetHostId &&
        punch.sessionId == _activeSessionId &&
        punch.attemptId == _attemptId &&
        _kcp != null &&
        (connectionState == ControllerConnectionState.punching ||
            connectionState == ControllerConnectionState.connectedP2pLan ||
            connectionState == ControllerConnectionState.connectedP2pWan ||
            connectionState == ControllerConnectionState.connectedRelay)) {
      return;
    }
    // Accetta solo la risposta alla ConnectReq pendente e attesa.
    if (connectionState != ControllerConnectionState.connecting ||
        targetHostId == null ||
        targetHostId != punch.peerId ||
        _attemptId == 0 ||
        punch.attemptId != _attemptId) {
      return;
    }
    // Nuova sessione (o riaggancio): si azzera lo stato video della vecchia.
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    _sessionStarted = false;
    _lastFrameSeq = -1;
    _waitingForKeyframe = true;
    _lastDroppedSnapshot = _droppedFrameCount;
    hostConnectedAt = null;
    _lastFrameAt = null;
    _lastHostActivityAt = null;
    unawaited(audioPlayer.stop());
    videoDecoder.requestSyncKeyframe();

    targetHostId = punch.peerId;
    activeConvId = punch.convId;
    _activeSessionId = punch.sessionId;
    _useRelay = false;
    connectionState = ControllerConnectionState.punching;
    addLog(
      'PunchInit ricevuto per PC ${RvProtocol.formatDeviceId(punch.peerId)} (ConvID=${punch.convId} | SessionId=${punch.sessionId})',
    );

    _kcp = KcpSession(
      convId: punch.convId,
      outputCallback: _sendKcpDatagram,
      onMessageReceived: _handleAppMessage,
      // MTU 1200: è sotto la MTU di Tailscale/WireGuard (1280), quindi i
      // datagrammi del PC non arrivano frammentati o scartati dal tunnel.
      mtu: 1200,
      intervalMs: 5,
      fastResend: 2,
      noCwnd: true,
    );
    _openLink(punch);

    _peerPaths.announce(
      punch.peerLanIp,
      punch.peerLanPort,
      punch.peerPublicIp,
      punch.peerPublicPort,
    );
    InternetAddress? peerLan;
    InternetAddress? peerWan;
    try {
      if (punch.peerLanIp != '0.0.0.0' && punch.peerLanPort > 0) {
        peerLan = InternetAddress(punch.peerLanIp);
      }
    } catch (_) {}
    try {
      if (punch.peerPublicIp != '0.0.0.0' && punch.peerPublicPort > 0) {
        peerWan = InternetAddress(punch.peerPublicIp);
      }
    } catch (_) {}

    int attempts = 0;
    // Se il PC annuncia come indirizzo "pubblico" un IP privato (192.168/10/
    // 172.16), il server e il PC sono sulla stessa LAN: da fuori casa quel
    // percorso non esiste e il P2P diretto non può funzionare, quindi inutile
    // insistere per 2,5 s. Si passa subito al relay attraverso il server.
    final peerPublicIsPrivate =
        punch.peerPublicIp != '0.0.0.0' && _isPrivateIp(punch.peerPublicIp);
    final isRemoteNetwork = !_looksLikeLocalSubnet(punch.peerLanIp);
    // Su LAN si insiste (il P2P diretto è la scelta migliore); da un'altra
    // rete, con indirizzo del PC privato, il P2P non può funzionare.
    final relayAfterAttempts = (peerPublicIsPrivate && isRemoteNetwork)
        ? 6
        : 16;
    if (peerPublicIsPrivate && isRemoteNetwork) {
      addLog(
        'Il PC non ha un indirizzo pubblico raggiungibile: userò il relay '
        'attraverso il server.',
      );
    }
    _punchTimer?.cancel();
    _relayTimer?.cancel();
    void punchTick(Timer? timer) {
      attempts++;
      if (_udpSocket == null ||
          activeConvId != punch.convId ||
          _activeSessionId != punch.sessionId) {
        timer?.cancel();
        return;
      }
      if (isSessionConnected) {
        timer?.cancel();
        return;
      }

      final probe = ByteData(KcpSession.overhead);
      probe.setUint32(0, punch.convId, Endian.little);
      probe.setUint8(4, KcpSession.cmdWask);
      probe.setUint16(6, 512, Endian.little);
      final probeBytes = probe.buffer.asUint8List();

      if (peerLan != null) {
        _sendQueue!.send(probeBytes, peerLan, punch.peerLanPort);
      }
      if (peerWan != null) {
        _sendQueue!.send(probeBytes, peerWan, punch.peerPublicPort);
      }

      if (attempts >= relayAfterAttempts) {
        timer?.cancel();
        _startRelayRetry(punch.convId, punch.sessionId);
      }
    }

    // Il primo pacchetto parte subito, i successivi ogni 50 ms.
    punchTick(null);
    _punchTimer = Timer.periodic(const Duration(milliseconds: 50), punchTick);

    notifyListeners();
  }

  /// Chiede il relay finché il server non risponde: con una sola richiesta, un
  /// pacchetto perso lasciava la connessione ferma per sempre.
  void _startRelayRetry(int convId, int sessionId) {
    addLog('NAT simmetrico: attivazione fallback KCP Relay...');
    var attempts = 0;
    void relayTick(Timer? timer) {
      if (_udpSocket == null ||
          activeConvId != convId ||
          _activeSessionId != sessionId ||
          isSessionConnected) {
        timer?.cancel();
        return;
      }
      attempts++;
      if (attempts > 24) {
        timer?.cancel();
        addLog('Relay non disponibile: sessione annullata.');
        disconnectFromHost(notifyRemote: true);
        statusError = tr(
          'Nessuna risposta dal server per il dispositivo remoto.',
        );
        notifyListeners();
        return;
      }
      if (myDeviceId == null ||
          targetHostId == null ||
          _resolvedServerIp == null) {
        return;
      }
      _sendQueue?.send(
        RvProtocol.encodeRelayOpenReq(
          sourceId: myDeviceId!,
          targetId: targetHostId!,
          convId: convId,
          sessionId: sessionId,
        ),
        _resolvedServerIp!,
        serverPort,
      );
    }

    _relayTimer?.cancel();
    relayTick(null);
    _relayTimer = Timer.periodic(const Duration(milliseconds: 250), relayTick);
  }

  void _onSessionEstablished() {
    if (_sessionStarted) return;
    _sessionStarted = true;
    hostAnswered = false;
    hostConnectedAt = DateTime.now();
    _lastFrameAt = hostConnectedAt;
    _lastHostActivityAt = hostConnectedAt;
    _lastFrameSeq = -1;
    _waitingForKeyframe = true;
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _lastDecodedSnapshot = videoDecoder.decodedFrames;
    // La chiave parte insieme alle prime richieste: nessuna attesa in più.
    _link?.start();
    _requestStreamCodec(selectedCodec);
    sendStreamBitrate(targetBitrateKbps);
    sendStreamFps(targetFps);
    streamMaxHeight = _startingHeight;
    _slowQualitySeconds = 0;
    _stableQualitySeconds = 0;
    _adaptiveStep = 0;
    _updateLowBandwidthFlag();
    _sendStreamResolution(streamMaxHeight);
    _sendStreamAudio(audioEnabled && streamMaxHeight != 360);
    // Dichiara il supporto FEC: il PC attiva la parità solo quando la rete
    // perde pacchetti, così il video non si ferma per un RTT a ogni perdita.
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetFecGroup,
        value: 8,
      ),
    );
    requestKeyframePli();
    // Audio del PC: decodifica e riproduzione in nativo.
    unawaited(audioPlayer.start());
  }

  void _sendKcpDatagram(Uint8List datagram) {
    if (_udpSocket == null) return;

    if (!_useRelay && _peerDirectIp != null && _peerDirectPort != null) {
      _sendQueue!.send(datagram, _peerDirectIp!, _peerDirectPort!);
    } else if (_useRelay &&
        myDeviceId != null &&
        targetHostId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _resolvedServerIp != null) {
      final wrapped = RvProtocol.encodeRelayKcpData(
        sourceId: myDeviceId!,
        targetId: targetHostId!,
        sessionId: _activeSessionId!,
        kcpFrame: datagram,
      );
      _sendQueue!.send(wrapped, _resolvedServerIp!, serverPort);
    }
  }

  void _handleAppMessage(Uint8List raw) {
    if (raw.isEmpty) return;
    if (!hostAnswered && targetHostId != null) {
      hostAnswered = true;
      _rememberConnection(targetHostId!);
      notifyListeners();
    }
    final link = _link;
    final msg = link == null ? raw : link.open(raw);
    if (msg == null || msg.isEmpty) return;
    switch (msg[0]) {
      case RvProtocol.msgVideoFrame:
        final frame = RvProtocol.parseVideoFrame(msg);
        if (frame == null) return;
        _framesRxInWindow++;
        _lastFrameAt = DateTime.now();
        if (_lastFrameSeq >= 0 && frame.frameSeq <= _lastFrameSeq) {
          // Duplicato o fuori ordine: già mostrato.
          return;
        }
        if (_lastFrameSeq >= 0 && frame.frameSeq > _lastFrameSeq + 1) {
          // Mancano uno o più frame: la catena di riferimenti è rotta. Un
          // P-frame successivo non è decodificabile e mostrerebbe immagini
          // sovrapposte/artefatti. Come Moonlight ("Waiting for IDR frame"):
          // si smette di alimentare il decoder e si chiede subito un IDR. La
          // richiesta si ripete a ogni gap, quindi il video non resta fermo.
          _droppedFrameCount += frame.frameSeq - _lastFrameSeq - 1;
          _waitingForKeyframe = true;
          videoDecoder.requestSyncKeyframe();
          // Se il frame che ha rivelato il buco è già un keyframe non serve
          // riavviare l'encoder: si decodifica subito e si evita un IDR in più.
          if (!frame.isKeyframe) _throttledPli();
        }
        _lastFrameSeq = frame.frameSeq;
        // Con "Auto" è il PC a scegliere, e se il codec richiesto non parte su
        // quel PC ne usa un altro: qui si mostra il codec vero.
        if (frame.isKeyframe) {
          streamCodec = frame.codec;
          if (_hevcOk ||
              DateTime.now().difference(_codecRequestedAt).inSeconds >= 3) {
            selectedCodec = frame.codec;
          }
        }
        if (_waitingForKeyframe) {
          if (!frame.isKeyframe) {
            // Inutile passarlo al decoder: dipende da un frame che non c'è.
            // La PLI va RIPETUTA: se la prima richiesta si perde (o arriva
            // mentre l'encoder si avvia, come VP9) il video resterebbe nero.
            _droppedFrameCount++;
            _throttledPli();
            return;
          }
          _waitingForKeyframe = false;
        }
        final latencyMs =
            (DateTime.now().microsecondsSinceEpoch +
                _clockOffset.us -
                frame.ptsUs) /
            1000.0;
        if (_clockOffset.known && latencyMs > -1000 && latencyMs < 60000) {
          liveLatencyMs = liveLatencyMs == 0
              ? latencyMs
              : liveLatencyMs * 0.85 + latencyMs * 0.15;
        }
        _queueFrameForDecode(frame);
        break;

      case RvProtocol.msgAudioFrame:
        final audio = RvProtocol.parseAudioFrame(msg);
        if (audio != null && audioEnabled) {
          audioPlayer.playFrame(audio.payload, audio.ptsUs);
        }
        break;

      case RvProtocol.msgClockSync:
        final hostMs = RvProtocol.parseClockSync(msg);
        if (hostMs != null) {
          final phoneMs = DateTime.now().millisecondsSinceEpoch;
          _clockOffset.add(
            peerMs: hostMs,
            localMs: phoneMs,
            minRttMs: _kcp?.minRttMs ?? 0,
          );
          // Risposta di clock sync all'host: fa da keep-alive KCP. Senza,
          // l'host chiude la sessione dopo 8 s senza messaggi dal controller.
          final replyMs = DateTime.now().millisecondsSinceEpoch;
          if (replyMs - _lastClockReplyMs >= 400) {
            _lastClockReplyMs = replyMs;
            _send(RvProtocol.encodeClockSync(replyMs));
          }
        }
        break;

      case RvProtocol.msgClipboardSync:
        final text = RvProtocol.parseClipboardSync(msg);
        if (text != null && text.isNotEmpty && text != lastRemoteClipboard) {
          lastRemoteClipboard = text;
          Clipboard.setData(ClipboardData(text: text));
          addLog('Appunti ricevuti dal PC (${text.length} caratteri)');
        }
        break;
    }
  }

  /// Passa subito il frame al decoder nativo, che ha la sua coda e il suo
  /// thread: aspettare qui la risposta di ogni frame faceva sembrare lento il
  /// decoder quando era solo occupata l'interfaccia. Il canale verso la
  /// piattaforma conserva l'ordine.
  void _queueFrameForDecode(VideoFramePacket frame) {
    unawaited(_decode(frame));
  }

  Future<void> _decode(VideoFramePacket frame) async {
    final ok = await videoDecoder.decodeFrame(frame);
    if (_disposed || ok || !videoDecoder.awaitingKeyframe) return;
    if (videoDecoder.takeOverload()) {
      // Decoder davvero in ritardo: si riparte da un IDR a un ritmo che regge.
      // La risoluzione non si tocca mai.
      _droppedFrameCount++;
      _requestDecoderFpsForLoad(videoDecoder.measuredFps);
    }
    _throttledPli();
  }

  DateTime _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);

  static int _widthForHeight(int height) {
    switch (height) {
      case 1080:
        return 1920;
      case 720:
        return 1280;
      case 480:
        return 854;
      default:
        return 640;
    }
  }

  void _sendStreamResolution(int height) {
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetMaxResolution,
        value: height,
      ),
    );
  }

  /// Se il decoder non tiene il passo si riduce solo il ritmo, un gradino per
  /// volta: la risoluzione resta quella scelta.
  ///
  /// [measuredFps] è la velocità misurata dal decoder (0 = ignota): con quella
  /// si va subito al ritmo sostenibile, senza un blocco a ogni gradino, ma mai
  /// sotto la metà in una volta sola.
  void _requestDecoderFpsForLoad([int measuredFps = 0]) {
    final kcp = _kcp;
    if (kcp == null) return;
    final now = DateTime.now();
    if (now.difference(_lastDecoderBusyAt).inMilliseconds < 1500) return;

    final previous = _decoderFpsRequested;
    final userFps = targetFps > 0 ? targetFps : 60;
    final failed = previous == 0 ? userFps : previous;
    var target = _decoderStepDown(failed);
    if (target >= failed) return;
    _decoderFailures[failed] = (_decoderFailures[failed] ?? 0) + 1;
    if (measuredFps > 0) {
      while (target > measuredFps * 0.9) {
        final lower = _decoderStepDown(target);
        if (lower >= target || lower * 2 < failed) break;
        target = lower;
      }
    }
    _lastDecoderBusyAt = now;
    _decoderFpsRequested = target;
    _decoderStableSeconds = 0;
    kcp.send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlDecoderBusy,
        value: target,
      ),
    );
    addLog(
      'Decoder sotto carico a ${streamMaxHeight}p: chiedo al PC $target fps',
    );
  }

  int _decoderStepDown(int cap) {
    var target = _decoderFpsSteps.first;
    for (final step in _decoderFpsSteps) {
      if (step < cap) {
        target = step;
      } else {
        break;
      }
    }
    return target;
  }

  /// Recupero: dopo 4 s senza drop, con tutti i frame ricevuti a schermo, si
  /// sale di un gradino. Un ritmo che ha già fallito due volte non si ritenta:
  /// il tetto si assesta sul massimo realmente sostenibile dal decoder.
  void _updateDecoderCapRecovery(int decodedDelta) {
    final cap = _decoderFpsRequested;
    if (cap <= 0 || _waitingForKeyframe) {
      _decoderStableSeconds = 0;
      return;
    }
    // Conta quanto arriva, non il tetto: con poco movimento il PC manda pochi
    // frame, e aspettando il ritmo pieno non si risaliva mai.
    if (liveDropFps > 0 || decodedDelta < liveRxFps * 0.9 - 1) {
      _decoderStableSeconds = 0;
      return;
    }
    _decoderStableSeconds++;
    // Si riprova presto: dopo un intoppo passeggero (l'avvio, un'altra app) il
    // video deve tornare fluido, non restare a metà ritmo.
    if (_decoderStableSeconds < 4) return;
    _decoderStableSeconds = 0;
    var next = 0;
    for (final step in _decoderFpsSteps) {
      if (step > cap) {
        next = step;
        break;
      }
    }
    final userFps = targetFps > 0 ? targetFps : 60;
    if (next == 0 || next > userFps) next = userFps;
    if (next <= cap) return;
    if ((_decoderFailures[next] ?? 0) >= 2) return;
    _decoderFpsRequested = next;
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlDecoderBusy,
        value: next,
      ),
    );
    addLog('Decoder stabile a ${streamMaxHeight}p: riprovo $next fps');
  }

  void _sendStreamAudio(bool wanted) {
    final enabled = wanted && audioEnabled;
    _send(RvProtocol.encodeStreamControl(
      action: RvProtocol.ctrlSetAudioEnabled,
      value: enabled ? 1 : 0,
    ));
  }

  void setVideoQuality(int quality) {
    if (quality == videoQuality || ![0, 1080, 720, 480, 360].contains(quality)) return;
    videoQuality = quality;
    final (kbps, fps) = switch (quality) {
      720 => (2200, 60),
      480 => (950, 45),
      360 => (300, 20),
      _ => (4000, 60),
    };
    sendStreamBitrate(kbps);
    sendStreamFps(fps);
    _setAutoResolution(_startingHeight);
    _updateLowBandwidthFlag();
    notifyListeners();
  }

  void _updateLowBandwidthFlag() {
    lowBandwidthMode =
        targetBitrateKbps < userBitrateKbps ||
        streamMaxHeight < _startingHeight;
  }

  void _applyAutoBitrate(int kbps) {
    final capped = kbps.clamp(300, userBitrateKbps).toInt();
    if (capped == targetBitrateKbps) return;
    targetBitrateKbps = capped;
    _updateLowBandwidthFlag();
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetTargetBitrateKbps,
        value: capped,
      ),
    );
    addLog('Qualità adattiva: bitrate a $capped kbps');
    notifyListeners();
  }

  void _setAutoResolution(int height) {
    if (height == streamMaxHeight) return;
    streamMaxHeight = height;
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _lastDecoderBusyAt = DateTime.now();
    _sendStreamResolution(height);
    _sendStreamAudio(height != 360);
    _updateLowBandwidthFlag();
    addLog(
      'Risoluzione richiesta al PC: '
      '${_widthForHeight(height)}x$height',
    );
    notifyListeners();
  }

  /// Adatta bitrate e FPS alla connessione reale. Con latenza alta o coda
  /// piena per 2 secondi si scende di un gradino; dopo 10 secondi stabili si
  /// risale verso la qualità scelta dall'utente.
  void _updateConnectionAdaptation() {
    final kcp = _kcp;
    if (videoQuality != 0 || kcp == null || !isSessionConnected || hostConnectedAt == null) {
      _slowQualitySeconds = 0;
      _stableQualitySeconds = 0;
      return;
    }
    if (DateTime.now().difference(hostConnectedAt!).inSeconds < 5) return;
    final queueDelay = kcp.queueDelayMs;
    final slow =
        liveLatencyMs > 350 ||
        liveRttMs > 250 ||
        queueDelay > 80 ||
        (liveDropFps > 3 && liveFps < 5);
    if (slow) {
      _stableQualitySeconds = 0;
      _slowQualitySeconds++;
      if (_slowQualitySeconds >= 2) {
        _slowQualitySeconds = 0;
        _moveAdaptiveStep(1);
      }
      return;
    }
    _slowQualitySeconds = 0;
    final stable =
        liveLatencyMs < 200 && liveRttMs < 150 && queueDelay < 40;
    if (stable) {
      _stableQualitySeconds++;
      if (_stableQualitySeconds >= 10) {
        _stableQualitySeconds = 0;
        _moveAdaptiveStep(-1);
      }
    } else {
      _stableQualitySeconds = 0;
    }
  }

  void _moveAdaptiveStep(int delta) {
    if (!isSessionConnected) return;
    var next = _adaptiveStep;
    // I gradini sopra il bitrate scelto dall'utente non cambierebbero nulla.
    do {
      next += delta;
      if (next < 0 || next >= _adaptiveSteps.length) return;
    } while (delta > 0 && _adaptiveSteps[next].$1 >= targetBitrateKbps);
    _adaptiveStep = next;
    final (kbps, stepFps) = _adaptiveSteps[next];
    _applyAutoBitrate(kbps);
    final userFps = targetFps > 0 ? targetFps : 60;
    final fps = stepFps < userFps ? stepFps : userFps;
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetTargetFps,
        value: fps,
      ),
    );
    // Cambiare gli FPS toglie il tetto del decoder lento: si ripete.
    if (_decoderFpsRequested > 0 && _decoderFpsRequested < fps) {
      _send(
        RvProtocol.encodeStreamControl(
          action: RvProtocol.ctrlDecoderBusy,
          value: _decoderFpsRequested,
        ),
      );
    }
    _updateLowBandwidthFlag();
  }

  void _throttledPli() {
    final now = DateTime.now();
    // 300 ms: l'encoder del PC riparte in ~40 ms, quindi un IDR ogni 300 ms
    // recupera subito senza tempeste di keyframe.
    if (now.difference(_lastPliSentAt).inMilliseconds >= 300) {
      _lastPliSentAt = now;
      requestKeyframePli();
    }
  }

  void requestKeyframePli() {
    _send(
      RvProtocol.encodeStreamControl(action: RvProtocol.ctrlRequestKeyframePli),
    );
  }

  /// Codec da chiedere davvero al PC. "Auto", o un codec che questo telefono
  /// non apre, diventa il più affidabile disponibile (0 = nessuno).
  Future<int> _resolveCodec(int wanted) async {
    if (!supportedCodecs.contains(wanted)) {
      addLog('Questo telefono non apre il codec scelto: uso Auto.');
      wanted = RvProtocol.codecAuto;
    }
    if (wanted != RvProtocol.codecAuto) {
      _hevcOk = false;
      return wanted;
    }
    final codec = await videoDecoder.pickBestCodec();
    _hevcOk =
        codec == RvProtocol.codecH264 &&
        await videoDecoder.isCodecAccelerated(RvProtocol.codecH265);
    return codec;
  }

  Future<void> sendStreamCodec(int codec) async {
    _requestStreamCodec(await _resolveCodec(codec));
  }

  void _requestStreamCodec(int codec) {
    if (codec == 0) {
      statusError = tr('Nessun decoder video compatibile su questo dispositivo.');
      notifyListeners();
      return;
    }
    selectedCodec = codec;
    _codecRequestedAt = DateTime.now();
    videoDecoder.requestSyncKeyframe();
    final action = switch (codec) {
      RvProtocol.codecAv1 => RvProtocol.ctrlSetCodecAv1,
      RvProtocol.codecH264 => RvProtocol.ctrlSetCodecH264,
      RvProtocol.codecH265 => RvProtocol.ctrlSetCodecH265,
      _ => RvProtocol.ctrlSetCodecVp9,
    };
    _send(
      RvProtocol.encodeStreamControl(
        action: action,
        value: _hevcOk ? RvProtocol.codecHintHevcOk : 0,
      ),
    );
    // Chiedi subito un IDR: se il PC usa già lo stesso codec non riavvia
    // l'encoder, e il telefono aspetterebbe fino al keyframe periodico (2 s).
    _throttledPli();
    notifyListeners();
  }

  void sendStreamBitrate(int kbps) {
    userBitrateKbps = kbps.clamp(300, 20000).toInt();
    _adaptiveStep = 0;
    targetBitrateKbps = userBitrateKbps;
    _slowQualitySeconds = 0;
    _stableQualitySeconds = 0;
    _updateLowBandwidthFlag();
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetTargetBitrateKbps,
        value: targetBitrateKbps,
      ),
    );
    notifyListeners();
  }

  void sendStreamFps(int fps) {
    targetFps = fps;
    // Scelta esplicita dell'utente: il PC toglie il tetto decoder, quindi si
    // riparte con la stima pulita.
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _lastDecodedSnapshot = videoDecoder.decodedFrames;
    _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetTargetFps,
        value: fps,
      ),
    );
    notifyListeners();
  }

  void setPointerMode(PointerControlMode mode) {
    pointerMode = mode;
    notifyListeners();
  }

  void setPointerScale(double value) {
    pointerScale = value.clamp(0.8, 2.2);
    notifyListeners();
  }

  void setPointerColor(int argb) {
    pointerColorValue = argb;
    notifyListeners();
  }

  void setPointerStyle(int style) {
    pointerStyle = style == 1 ? 1 : 0;
    notifyListeners();
  }

  void setTrackpadSensitivity(double value) {
    trackpadSensitivity = value.clamp(1.0, 3.0);
    notifyListeners();
  }

  void setHapticsEnabled(bool enabled) {
    hapticsEnabled = enabled;
    notifyListeners();
  }

  /// Salva le preferenze dell'interfaccia (chiamata a fine modifica slider).
  Future<void> saveUiPreferences() => _persistConfig();

  void sendMouseMoveNorm(int xNorm, int yNorm) {
    cursorXNorm = xNorm.clamp(0, 65535);
    cursorYNorm = yNorm.clamp(0, 65535);
    _sendInput(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputMouseMoveNorm,
        xNorm: cursorXNorm,
        yNorm: cursorYNorm,
      ),
    );
  }

  void sendMouseButton({
    required int button,
    required bool down,
    int? xNorm,
    int? yNorm,
  }) {
    if (xNorm != null) cursorXNorm = xNorm.clamp(0, 65535);
    if (yNorm != null) cursorYNorm = yNorm.clamp(0, 65535);
    _sendInput(
      RvProtocol.encodeInputEvent(
        kind: down ? RvProtocol.inputMouseDown : RvProtocol.inputMouseUp,
        xNorm: cursorXNorm,
        yNorm: cursorYNorm,
        code: button,
      ),
    );
  }

  void sendMouseClick({
    int button = RvProtocol.mouseLeft,
    int? xNorm,
    int? yNorm,
  }) {
    sendMouseButton(button: button, down: true, xNorm: xNorm, yNorm: yNorm);
    sendMouseButton(button: button, down: false, xNorm: xNorm, yNorm: yNorm);
  }

  void sendMouseWheel(int deltaY) {
    _sendInput(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputMouseWheel,
        xNorm: cursorXNorm,
        yNorm: cursorYNorm,
        code: deltaY,
      ),
    );
  }

  void sendVirtualKey(int vkCode, bool down, {int modifiers = 0}) {
    _sendInput(
      RvProtocol.encodeInputEvent(
        kind: down ? RvProtocol.inputKeyDown : RvProtocol.inputKeyUp,
        code: vkCode,
        modifiers: modifiers,
      ),
    );
  }

  void sendVirtualKeyTap(int vkCode, {int modifiers = 0}) {
    sendVirtualKey(vkCode, true, modifiers: modifiers);
    sendVirtualKey(vkCode, false, modifiers: modifiers);
  }

  void sendKeyCombo(List<int> modifierVks, int keyVk) {
    for (final mod in modifierVks) {
      _sendInput(
        RvProtocol.encodeInputEvent(kind: RvProtocol.inputKeyDown, code: mod),
      );
    }
    sendVirtualKeyTap(keyVk);
    for (final mod in modifierVks.reversed) {
      _sendInput(
        RvProtocol.encodeInputEvent(kind: RvProtocol.inputKeyUp, code: mod),
      );
    }
  }

  /// Preme insieme i tasti (codici di Windows) e li rilascia al contrario.
  void sendKeys(List<int> keys) {
    if (keys.isEmpty) return;
    sendKeyCombo(keys.sublist(0, keys.length - 1), keys.last);
  }

  /// Scrive il testo come se fosse battuto sulla tastiera del PC.
  Future<void> typeText(String text) async {
    final generation = _sessionGeneration;
    Future<bool> send(Uint8List message) async {
      while (!_disposed && generation == _sessionGeneration && !viewOnly) {
        if (_sendInput(message)) return true;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return false;
    }

    Uint8List key(bool down) => RvProtocol.encodeInputEvent(
      kind: down ? RvProtocol.inputKeyDown : RvProtocol.inputKeyUp,
      code: RvProtocol.vkReturn,
    );
    for (final (i, line) in text.split(RegExp(r'\r\n|\r|\n')).indexed) {
      if (i > 0 && !(await send(key(true)) && await send(key(false)))) return;
      final runes = line.runes.toList();
      for (var at = 0; at < runes.length; at += 100) {
        final end = at + 100 < runes.length ? at + 100 : runes.length;
        final ok = await send(
          RvProtocol.encodeInputEvent(
            kind: RvProtocol.inputTextUtf8,
            textUtf8: String.fromCharCodes(runes.sublist(at, end)),
          ),
        );
        if (!ok) return;
      }
    }
  }

  void sendTextUtf8(String text) {
    if (text.isEmpty) return;
    _sendInput(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputTextUtf8,
        textUtf8: text,
      ),
    );
  }

  /// Falso se gli appunti sono vuoti o la sessione non è attiva.
  Future<bool> pushLocalClipboardToHost() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text ?? '';
    if (text.isEmpty || !_sendInput(RvProtocol.encodeClipboardSync(text))) {
      return false;
    }
    lastRemoteClipboard = text;
    addLog('Appunti inviati al PC (${text.length} caratteri)');
    return true;
  }

  void disconnectFromHost({
    bool notifyRemote = true,
    String reason = 'locale',
  }) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession = targetHostId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == ControllerConnectionState.connecting ||
        connectionState == ControllerConnectionState.punching ||
        connectionState == ControllerConnectionState.connectedP2pLan ||
        connectionState == ControllerConnectionState.connectedP2pWan ||
        connectionState == ControllerConnectionState.connectedRelay;
    if (!hadSession) return;
    lastCloseReason = reason;
    if (_activeSessionId != null && targetHostId != null) {
      _lifecycle.markClosed(
        SessionOwner(
          role: SessionRole.controller,
          generation: _sessionGeneration,
          peerId: targetHostId!,
          sessionId: _activeSessionId!,
          convId: activeConvId,
          attemptId: _attemptId,
        ),
      );
    }
    _sessionGeneration++;
    _releaseGamepadInputs();
    unawaited(audioPlayer.stop());
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;

    if (notifyRemote &&
        myDeviceId != null &&
        targetHostId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _udpSocket != null &&
        _resolvedServerIp != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: myDeviceId!,
        targetId: targetHostId!,
        sessionId: _activeSessionId!,
      );
      _sendQueue!.send(disc, _resolvedServerIp!, serverPort);
    }

    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    _sessionStarted = false;
    _waitingForKeyframe = true;
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _attemptId = 0;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    liveFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;
    liveLatencyMs = 0;
    _clockOffset.reset();
    targetBitrateKbps = userBitrateKbps;
    streamMaxHeight = _startingHeight;
    lowBandwidthMode = false;
    _slowQualitySeconds = 0;
    _stableQualitySeconds = 0;

    if (_udpSocket != null && myDeviceId != null) {
      connectionState = ControllerConnectionState.readyOnline;
    } else {
      connectionState = ControllerConnectionState.offline;
    }
    notifyListeners();
  }

  Future<void> _stopSocket() async {
    disconnectFromHost(notifyRemote: false);
    _presenceTimer?.cancel();
    _presenceTimer = null;
    if (!_disposed) presence.clear();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    await _socketSub?.cancel();
    _socketSub = null;
    _sendQueue?.clear();
    _sendQueue = null;
    _udpSocket?.close();
    _udpSocket = null;
    myDeviceId = null;
    myPublicEndpoint = '-';
    _lastPongAt = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _gamepadSub?.cancel();
    _gamepadSub = null;
    _stopSocket();
    audioPlayer.stop();
    videoDecoder.dispose();
    history.dispose();
    scripts.dispose();
    presence.dispose();
    super.dispose();
  }
}
