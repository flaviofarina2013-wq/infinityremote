import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../native/native_host_bridge.dart';
import '../native/pc_controller_bridge.dart';
import '../network/kcp_transport.dart';
import '../network/peer_paths.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../session/file_transfer.dart';
import '../session/presence.dart';
import '../session/remote_tools.dart';
import '../session/session_link.dart';
import 'clock_offset.dart';
import 'diag_log.dart';
import 'session_lifecycle.dart';
import 'session_recorder.dart';

enum PcControllerState {
  offline,
  registering,
  readyOnline,
  connecting,
  punching,
  connectedP2pLan,
  connectedP2pWan,
  connectedRelay,
}

/// Controller PC: stessa logica dell'app telefono (registrazione Rendez-Vous,
/// KCP P2P/relay, richiesta keyframe, FEC, sincronizzazione orologio/appunti)
/// ma il video viene decodificato in una finestra nativa Windows e mouse e
/// tastiera vengono catturati da lì.
class PcControllerService extends ChangeNotifier {
  final NativeHostBridge _clipboard = NativeHostBridge();
  final PcControllerBridge _native = PcControllerBridge();

  RawDatagramSocket? _udpSocket;
  UdpSendQueue? _sendQueue;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _heartbeatTimer;
  Timer? _statsTimer;
  Timer? _punchTimer;
  Timer? _relayTimer;
  Timer? _connectTimeoutTimer;
  Timer? _connectRetryTimer;
  Timer? _clipboardTimer;
  Completer<bool>? _registerAckCompleter;

  Uint8List _deviceToken16 = Uint8List(16);
  String serverHost = '127.0.0.1';
  int serverPort = 21116;
  InternetAddress? _resolvedServerIp;

  int? myDeviceId;
  String myPublicEndpoint = '-';
  String myLanIp = '0.0.0.0';
  int onlinePeersCount = 0;
  DateTime? _lastPongAt;

  PcControllerState connectionState = PcControllerState.offline;
  String? statusError;

  int? targetHostId;
  int? activeConvId;
  int? _activeSessionId;
  int _attemptId = 0;
  int _attemptCounter = 0;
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
  bool _sessionStarted = false;
  KcpSession? _kcp;

  /// Canale cifrato della sessione.
  SessionLink? _link;
  SessionLink? get link => _link;

  /// Chat, file, comandi; null finché il canale non è cifrato.
  RemoteTools? tools;
  String _linkPassword = '';

  /// Solo guardare: mouse e tastiera non partono.
  bool viewOnly = false;

  /// Il dispositivo remoto si è presentato (per la rubrica).
  void Function(int id, RemoteInfo info)? onRemoteInfo;

  /// Pulsante "Strumenti" premuto nella finestra del video.
  VoidCallback? onToolsRequested;

  /// File trascinati sul video.
  void Function(List<String> paths)? onFilesDropped;

  /// Chat o file da guardare mentre il pannello è chiuso.
  bool toolsAlert = false;

  /// Il mouse disegna sullo schermo remoto invece di comandarlo.
  bool drawMode = false;

  /// Chi è acceso, tra i dispositivi restituiti da [watchedIds].
  final PresenceBoard presence = PresenceBoard();
  Iterable<int> Function()? watchedIds;
  Timer? _presenceTimer;
  bool _goingOnline = false;

  /// La sessione è caduta dopo un riavvio chiesto da qui.
  bool restartPending = false;

  /// Ultimo rifiuto del server, 0 = nessuno.
  int lastErrorCode = 0;
  SessionRecorder? _recorder;
  bool get isRecording => _recorder != null;

  /// Input critici (pressioni, rilasci, ruota, tasti, testo) rimasti in
  /// attesa perche' KCP aveva la coda piena: non vanno persi o un tasto
  /// resterebbe premuto sull'host. Il movimento del mouse e' aggregabile.
  final List<Uint8List> _pendingInputs = [];
  static const int _pendingInputsMax = 32;
  Uint8List? _pendingMouseMove;

  bool _fakeTransport = false;
  DateTime Function() _clock = DateTime.now;
  final List<({InternetAddress address, int port, Uint8List data})> _debugSent =
      [];
  int _debugFramesAccepted = 0;
  int _debugFramesNeedIdr = 0;
  int _debugFramesQueueFull = 0;
  int _debugFramesDecoderInactive = 0;
  int _debugFramesError = 0;
  DateTime? _lastAcceptedAt;
  DateTime? _lastDecodedAt;
  DateTime? _lastPresentedAt;
  int _decodedFramesTotal = 0;
  int _presentedFramesTotal = 0;

  bool get _transportAvailable => _udpSocket != null || _fakeTransport;

  int selectedCodec = RvProtocol.codecAuto;
  int targetBitrateKbps = 4000;
  int videoQuality = 1080;
  bool _hevcDecoder = false;
  int _qualityStep = 0;
  int _qualityRun = 0;
  int targetFps = 60;

  /// Server su cui la registrazione attuale è valida: se l'utente ne scrive un
  /// altro prima di connettersi serve una registrazione nuova.
  String? _registeredHost;
  int? _registeredPort;

  String? _ffmpegPath;
  String get ffmpegPath => _ffmpegPath ?? '';
  String get encoderLabel =>
      _ffmpegPath == null ? tr('FFmpeg non trovato') : 'FFmpeg H.264/HEVC/VP9/AV1';

  /// Testo del badge di stato mostrato nella barra in alto della finestra
  /// video (stesse etichette della pagina del controller).
  String get stateBadgeLabel {
    if (tools?.waitingApproval == true) return tr('ATTENDI CONFERMA');
    switch (connectionState) {
      case PcControllerState.offline:
        return 'OFFLINE';
      case PcControllerState.registering:
        return tr('REGISTRAZIONE...');
      case PcControllerState.readyOnline:
        return tr('ONLINE · PRONTO');
      case PcControllerState.connecting:
        return tr('CONNESSIONE...');
      case PcControllerState.punching:
        return tr('APERTURA NAT...');
      case PcControllerState.connectedP2pLan:
        return tr('P2P DIRETTO · LAN');
      case PcControllerState.connectedP2pWan:
        return tr('P2P DIRETTO · WAN');
      case PcControllerState.connectedRelay:
        return 'RELAY KCP';
    }
  }

  /// 0 = blu (info), 1 = verde (ok), 2 = giallo (attesa), 3 = rosso (errore).
  int get stateBadgeLevel {
    switch (connectionState) {
      case PcControllerState.offline:
        return 3;
      case PcControllerState.readyOnline:
        return 1;
      case PcControllerState.connectedP2pLan:
      case PcControllerState.connectedP2pWan:
        return 0;
      case PcControllerState.registering:
      case PcControllerState.connecting:
      case PcControllerState.punching:
      case PcControllerState.connectedRelay:
        return 2;
    }
  }

  void _pushHudToNative() {
    _native.updateHud(
      badge: stateBadgeLabel,
      codec: _codecLabel(_lastCodec ?? _effectiveCodec()),
      level: stateBadgeLevel,
      fps: liveFps,
      rttMs: liveRttMs,
      bitrateMbps: liveBitrateMbps,
      latencyMs: liveLatencyMs,
      droppedFps: droppedFps,
      targetFps: targetFps,
      targetKbps: targetBitrateKbps,
      alert: toolsAlert,
    );
  }

  // --- Canale cifrato e strumenti ---

  void _openLink(PunchInitPacket punch, int generation) {
    bool current() =>
        !_disposed && generation == _sessionGeneration && _kcp != null;
    late final SessionLink link;
    link = SessionLink(
      isHost: false,
      convId: punch.convId,
      sessionId: punch.sessionId,
      password: _linkPassword,
      sendMain: (message) =>
          current() && _kcp!.send(message) == KcpSendResult.accepted,
      sendDatagram: (datagram) {
        if (current()) _sendKcpDatagram(datagram);
      },
      onSecure: () {
        if (!current()) return;
        addLog(
          link.verified
              ? 'Canale cifrato e verificato con la password.'
              : 'Canale cifrato. Codice di sicurezza: ${link.safetyCode}',
        );
        final opened = tools = RemoteTools(
          link: link,
          files: const DiskFiles(),
          permissions: () => HostPermissions(files: false, commands: false),
          onUnread: (_) {
            toolsAlert = true;
            _pushHudToNative();
          },
        );
        opened.onOffer = (_) {
          toolsAlert = true;
          _pushHudToNative();
        };
        RemoteInfo? known;
        opened.addListener(() {
          if (tools != opened) return;
          final info = opened.remote;
          if (info != null && info != known && targetHostId != null) {
            known = info;
            onRemoteInfo?.call(targetHostId!, info);
          }
          notifyListeners();
        });
        opened.sendInfo(
          RemoteInfo(
            name: Platform.localHostname,
            os: 'Windows',
            version: '2.4.0',
            permissions: HostPermissions(files: false, commands: false),
          ),
        );
        _flushPendingInputs();
        notifyListeners();
      },
      onError: (reason) {
        if (!current()) return;
        addLog('Sessione chiusa: verifica della cifratura fallita ($reason).');
        _closeSession(notifyRemote: true, reason: 'sicurezza');
        statusError = tr(
          'Connessione chiusa per sicurezza: la cifratura non corrisponde. Controlla la password e riprova.',
        );
        notifyListeners();
      },
    )..mainQueueDelayMs = () => _kcp?.standingDelayMs ?? 0;
    _link = link;
  }

  void _closeTools() {
    final closing = tools;
    if (closing != null) {
      restartPending =
          closing.restartAccepted && closing.remote?.autostart == true;
    }
    drawMode = false;
    tools?.dispose();
    tools = null;
    _link?.dispose();
    _link = null;
    toolsAlert = false;
    if (_recorder != null) unawaited(stopRecording());
  }

  /// Vero quando mouse, tastiera e appunti possono partire: con una versione
  /// che cifra, mai prima che il canale lo sia.
  bool get _inputReady =>
      _link?.state != LinkState.waiting && tools?.waitingApproval != true;

  /// Manda un messaggio dell'app, cifrato se il canale lo è.
  KcpSendResult _sendApp(KcpSession kcp, Uint8List message) {
    final link = _link;
    if (link == null || !link.secure) return kcp.send(message);
    final result = kcp.send(link.seal(message));
    if (result == KcpSendResult.accepted) link.sealedSent();
    return result;
  }

  void setViewOnly(bool on) {
    viewOnly = on;
    if (on) _clearPendingInputs();
    notifyListeners();
  }

  void setDrawMode(bool on) {
    if (drawMode == on) return;
    drawMode = on;
    // Un pulsante premuto prima non deve restare giù.
    if (on) {
      for (final button in const [
        RvProtocol.mouseLeft,
        RvProtocol.mouseRight,
        RvProtocol.mouseMiddle,
      ]) {
        _sendInput(RvProtocol.inputMouseUp, code: button);
      }
    } else {
      tools?.pen.clear();
    }
    notifyListeners();
  }

  void _sendInput(int kind, {int code = 0, String text = ''}) {
    final kcp = _kcp;
    if (kcp == null || viewOnly || tools?.waitingApproval == true) return;
    _queueRejectedInput(
      kind,
      RvProtocol.encodeInputEvent(
        kind: kind,
        xNorm: _lastMouseX,
        yNorm: _lastMouseY,
        code: code,
        textUtf8: kind == RvProtocol.inputTextUtf8 ? text : null,
      ),
    );
    _flushPendingInputs();
  }

  /// Preme insieme i tasti (codici di Windows) e li rilascia al contrario.
  void sendKeys(List<int> keys) {
    for (final k in keys) {
      _sendInput(RvProtocol.inputKeyDown, code: k);
    }
    for (final k in keys.reversed) {
      _sendInput(RvProtocol.inputKeyUp, code: k);
    }
  }

  /// Scrive il testo come se fosse battuto sulla tastiera del PC remoto.
  Future<void> typeText(String text) async {
    final generation = _sessionGeneration;
    // A capo diventa Invio: altri caratteri di controllo non servono.
    for (final (i, line) in text.split(RegExp(r'\r\n|\r|\n')).indexed) {
      if (i > 0) sendKeys(const [0x0D]);
      final runes = line.runes.toList();
      for (var at = 0; at < runes.length; at += 100) {
        // A pezzi: la coda dei comandi non si riempie e niente va perso.
        while (_pendingInputs.length > 8 && generation == _sessionGeneration) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        if (_disposed || generation != _sessionGeneration) return;
        final end = at + 100 < runes.length ? at + 100 : runes.length;
        _sendInput(
          RvProtocol.inputTextUtf8,
          text: String.fromCharCodes(runes.sublist(at, end)),
        );
      }
    }
  }

  void setAudioEnabled(bool on) {
    audioEnabled = on;
    _sendStreamControl(RvProtocol.ctrlSetAudioEnabled, on ? 1 : 0);
    notifyListeners();
  }

  void clearToolsAlert() {
    if (!toolsAlert) return;
    toolsAlert = false;
    _pushHudToNative();
  }

  /// Spazio lasciato al pannello accanto al video (-1 = video nascosto).
  Future<void> setPanelWidth(int width) => _native.setPanel(width);

  /// La tastiera torna al pannello dopo un clic sul video.
  Future<void> focusPanel() => _native.focusPanel();

  // --- Dispositivi accesi ---

  /// Si collega al server senza disturbare: serve a sapere chi è acceso e
  /// rende immediata la prima connessione.
  void stayOnline(String host, int port) {
    _presenceTimer?.cancel();
    Future<void> tick() async {
      if (_disposed) return;
      if (myDeviceId != null) {
        _askPresence();
        return;
      }
      presence.clear();
      if (_goingOnline ||
          _transportAvailable ||
          connectionState != PcControllerState.offline ||
          DateTime.now().difference(_userRegistrationAt).inSeconds < 10) {
        return;
      }
      _goingOnline = true;
      final ok = await registerWithServer(host: host, port: port, quiet: true);
      _goingOnline = false;
      if (_disposed || !ok) return;
      // Gli errori visti da scollegati riguardavano il server.
      statusError = null;
      _askPresence();
      notifyListeners();
    }

    _presenceTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => unawaited(tick()),
    );
    unawaited(tick());
  }

  void _askPresence() {
    final ids = watchedIds?.call().toSet().toList() ?? const <int>[];
    final server = _resolvedServerIp;
    final me = myDeviceId;
    if (ids.isEmpty || server == null || me == null) return;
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

  static Directory userFolder(String name) => Directory(
    '${Platform.environment['USERPROFILE'] ?? Directory.current.path}'
    '\\$name\\InfinityRemote',
  );

  /// Salva una foto dello schermo remoto; restituisce il file o null.
  Future<String?> takeScreenshot() async {
    final folder = userFolder('Pictures');
    try {
      await folder.create(recursive: true);
    } catch (_) {
      return null;
    }
    final path =
        '${folder.path}\\InfinityRemote ${SessionRecorder.stamp(DateTime.now())}.png';
    return await _native.snapshot(path) ? path : null;
  }

  void startRecording() {
    if (_recorder != null || !isSessionConnected) return;
    _recorder = SessionRecorder(
      ffmpegPath: ffmpegPath,
      folder: userFolder('Videos'),
    );
    // Il file può cominciare solo da un'immagine completa.
    requestKeyframePli();
    notifyListeners();
  }

  /// Percorsi dei file salvati.
  Future<List<String>> stopRecording() async {
    final recorder = _recorder;
    _recorder = null;
    if (recorder == null) return const [];
    notifyListeners();
    final files = await recorder.stop();
    for (final f in files) {
      addLog('Registrazione salvata: $f');
    }
    return files;
  }

  int _frameSeq = -1;
  int _framesRxInWindow = 0;
  int _bytesInWindow = 0;
  int _droppedInWindow = 0;
  double liveFps = 0.0;
  double liveRxFps = 0.0;
  double liveBitrateMbps = 0.0;
  int liveRttMs = 0;
  double liveLatencyMs = 0.0;
  double droppedFps = 0.0;
  int videoWidth = 0;
  int videoHeight = 0;
  bool audioActive = false;

  /// Muto manuale (--no-audio) o automatico quando l'host gira sullo stesso
  /// PC: l'audio riprodotto qui rientrerebbe nella cattura loopback dell'host
  /// creando un loop infinito.
  bool audioEnabled = true;
  bool _remoteOnSamePc = false;
  bool get remoteOnSamePc => _remoteOnSamePc;
  bool get audioMuted => !audioEnabled || _remoteOnSamePc;
  List<String> _localIpv4 = const [];
  int _diagTick = 0;
  int? _statsBusyGeneration;
  int _lastRawDecoded = 0;
  int _lastRawPresented = 0;
  // Controllo del carico sul decoder (come RustDesk): se il decoder nativo
  // non decodifica tutti i frame ricevuti si chiede all'host un tetto FPS più
  // basso, poi si riprova a salire quando è stabile.
  int _decoderFpsRequested = 0;

  /// Quante volte ogni ritmo ha messo in difficoltà il decoder: dopo la
  /// seconda non si ritenta più (la prima può essere solo l'avvio).
  final Map<int, int> _decoderFailures = {};
  int _decoderStableSeconds = 0;
  int _slowDecodeSeconds = 0;
  DateTime _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const List<int> _decoderFpsSteps = [
    10,
    12,
    15,
    20,
    24,
    30,
    40,
    45,
    60,
  ];

  bool _waitingForKeyframe = true;
  int _decoderStallSeconds = 0;
  int _decoderRecoveryAttempts = 0;
  String? _decoderRecoveryError;
  int _sessionGeneration = 0;
  DateTime _lastPliSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? hostConnectedAt;
  DateTime? _lastFrameAt;
  DateTime? _lastHostActivityAt;

  /// Il dispositivo ha risposto davvero in questa sessione: per un minuto il
  /// server può credere acceso anche un PC appena spento.
  bool hostAnswered = false;
  String? _lastCloseReason;
  Timer? _disconnectRetryTimer;
  Timer? _inputRetryTimer;
  int _disconnectRetryRemaining = 0;
  final ClockOffset _clockOffset = ClockOffset();
  int _lastClockReplyMs = 0;
  String lastRemoteClipboard = '';
  String _lastClipboardText = '';

  final List<String> logs = [];
  bool _disposed = false;

  PcControllerService() {
    _loadOrCreateToken();
  }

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
      connectionState == PcControllerState.connectedP2pLan ||
      connectionState == PcControllerState.connectedP2pWan ||
      connectionState == PcControllerState.connectedRelay;

  bool get isServerOnline => myDeviceId != null;

  bool get isNegotiating =>
      connectionState == PcControllerState.connecting ||
      connectionState == PcControllerState.punching;

  bool get isSessionActive => isSessionConnected;

  String? get lastCloseReason => _lastCloseReason;

  String get sessionPhaseLabel {
    if (isSessionConnected) return 'Attivo';
    if (isNegotiating) return 'Apertura';
    if (connectionState == PcControllerState.registering) return 'Registra';
    if (connectionState == PcControllerState.readyOnline) {
      return _lastCloseReason != null ? 'Chiuso' : 'Online';
    }
    return 'Offline';
  }

  void addLog(String msg) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    debugPrint('[CTRL-PC $ts] $msg');
    appendDiagLog('controller', '[$ts] $msg');
    logs.insert(0, '[$ts] $msg');
    if (logs.length > 100) logs.removeLast();
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  /// Ogni finestra ha la sua identità: con la stessa, il server sposterebbe
  /// la sessione della prima finestra sulla seconda.
  RandomAccessFile? _identityLock;

  File _identityFile(Directory dir) {
    final first = File('${dir.path}\\device_token_controller.hex');
    if (Platform.environment.containsKey('FLUTTER_TEST')) return first;
    for (var n = 1; n <= 16; n++) {
      RandomAccessFile? handle;
      try {
        handle = File('${dir.path}\\finestra_$n.lock').openSync(
          mode: FileMode.write,
        );
        handle.lockSync(FileLock.exclusive);
        _identityLock = handle;
        return n == 1
            ? first
            : File('${dir.path}\\device_token_controller_$n.hex');
      } catch (_) {
        try {
          handle?.closeSync();
        } catch (_) {}
      }
    }
    return first;
  }

  void _loadOrCreateToken() {
    try {
      final appData =
          Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
      final dir = Directory('$appData\\RemoteControlHost');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      // Token separato dal PC Host: così lo stesso PC può essere host e
      // controller nello stesso momento (due finestre) senza avere lo stesso ID.
      final tokenFile = _identityFile(dir);
      if (tokenFile.existsSync()) {
        final hex = tokenFile.readAsStringSync().trim();
        if (hex.length == 32) {
          final bytes = Uint8List(16);
          bool ok = true;
          for (int i = 0; i < 16; i++) {
            final parsed = int.tryParse(
              hex.substring(i * 2, i * 2 + 2),
              radix: 16,
            );
            if (parsed == null) {
              ok = false;
              break;
            }
            bytes[i] = parsed;
          }
          if (ok && bytes.any((b) => b != 0)) {
            _deviceToken16 = bytes;
            // Se il file del controller è una copia del token dell'host
            // (stesso ID), il server rifiuterebbe la connessione verso sé
            // stessi. In quel caso si genera un token controller distinto.
            final hostTokenFile = File('${dir.path}\\device_token.hex');
            if (hostTokenFile.existsSync()) {
              final hostHex = hostTokenFile.readAsStringSync().trim();
              if (hostHex.toLowerCase() == hex.toLowerCase()) {
                _deviceToken16 = _freshToken();
                tokenFile.writeAsStringSync(_hexOf(_deviceToken16));
              }
            }
            return;
          }
        }
      }
      _deviceToken16 = _freshToken();
      tokenFile.writeAsStringSync(_hexOf(_deviceToken16));
    } catch (_) {
      _deviceToken16 = _freshToken();
    }
  }

  static Uint8List _freshToken() {
    final rng = Random.secure();
    final fresh = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      fresh[i] = rng.nextInt(256);
    }
    if (fresh.every((b) => b == 0)) fresh[0] = 1;
    return fresh;
  }

  static String _hexOf(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  Uint8List _hashPassword(String password) {
    if (password.trim().isEmpty) return Uint8List(32);
    final digest = sha256.convert(utf8.encode(password.trim()));
    return Uint8List.fromList(digest.bytes);
  }

  Future<void> initialize() async {
    unawaited(_native.hasHevcDecoder().then((v) => _hevcDecoder = v));
    addLog('Build PC Controller v2.4.0 (2026-12-26)');
    _ffmpegPath = await _findFfmpeg();
    if (_ffmpegPath != null) {
      addLog('Decoder video pronto: FFmpeg ($_ffmpegPath)');
    } else {
      addLog('ATTENZIONE: ffmpeg.exe non trovato nel PATH o in WinGet.');
    }
    notifyListeners();
  }

  Future<String?> _findFfmpeg() async {
    try {
      final res = await Process.run('where', ['ffmpeg']);
      if (res.exitCode == 0) {
        final lines = (res.stdout as String)
            .split(RegExp(r'\r?\n'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty);
        if (lines.isNotEmpty) return lines.first;
      }
    } catch (_) {}
    try {
      final bundled = File(
        '${File(Platform.resolvedExecutable).parent.path}\\ffmpeg.exe',
      );
      if (await bundled.exists()) return bundled.path;
    } catch (_) {}
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData != null) {
      final wingetDir = Directory('$localAppData\\Microsoft\\WinGet\\Packages');
      if (await wingetDir.exists()) {
        await for (final entity in wingetDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File &&
              entity.path.toLowerCase().endsWith('\\bin\\ffmpeg.exe')) {
            return entity.path;
          }
        }
      }
    }
    return null;
  }

  static bool isMeshVpnAddress(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]) ?? 0;
    final second = int.tryParse(parts[1]) ?? 0;
    return first == 100 && second >= 64 && second <= 127;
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

  int _registration = 0;
  DateTime _userRegistrationAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _sendRegisterReq() async {
    final socket = _udpSocket;
    final server = _resolvedServerIp;
    if (socket == null || server == null) return;
    final pkt = RvProtocol.encodeRegisterReq(
      token16: _deviceToken16,
      deviceType: RvProtocol.devicePcController,
      lanIp: InternetAddress(myLanIp),
      lanPort: socket.port,
      passHash32: Uint8List(32),
    );
    _sendQueue?.send(pkt, server, serverPort);
  }

  /// Registra questo PC come controller sul server Rendez-Vous.
  ///
  /// [quiet]: in sottofondo, senza cambiare quello che si vede se non riesce.
  Future<bool> registerWithServer({
    required String host,
    required int port,
    bool quiet = false,
  }) async {
    if (!quiet) _userRegistrationAt = DateTime.now();
    await _stopSocket();
    final turn = ++_registration;
    serverHost = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    serverPort = port;
    if (!quiet) {
      statusError = null;
      connectionState = PcControllerState.registering;
      notifyListeners();
    }

    final InternetAddress resolved;
    try {
      final addrs = await InternetAddress.lookup(
        serverHost,
        type: InternetAddressType.IPv4,
      );
      if (turn != _registration) return false;
      if (addrs.isEmpty) {
        if (quiet) return false;
        statusError = tr('Impossibile risolvere il server {server}.', {
          'server': serverHost,
        });
        connectionState = PcControllerState.offline;
        addLog(statusError!);
        notifyListeners();
        return false;
      }
      resolved = addrs.first;
    } catch (e) {
      if (quiet || turn != _registration) return false;
      statusError = tr('Impossibile risolvere il server {server}.', {
        'server': serverHost,
      });
      addLog('Errore DNS: $e');
      connectionState = PcControllerState.offline;
      addLog(statusError!);
      notifyListeners();
      return false;
    }

    final lanAddr = await _detectLocalLanIp();
    myLanIp = lanAddr.address;
    final locals = <String>{'127.0.0.1', lanAddr.address};
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          locals.add(addr.address);
        }
      }
    } catch (_) {}
    if (turn != _registration) return false;
    _localIpv4 = locals.toList();
    _resolvedServerIp = resolved;
    // Se il server è su questo PC (127.0.0.1 oppure l'indirizzo di una scheda
    // virtuale come VMware 192.168.31.1) si usa l'IP LAN vero: così il server
    // vede l'endpoint LAN reale e gli altri PC possono raggiungerci.
    if (locals.contains(resolved.address) &&
        lanAddr.address != '127.0.0.1' &&
        lanAddr.address != resolved.address) {
      _resolvedServerIp = lanAddr;
    }

    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    // Un'altra registrazione è partita nel frattempo: questa non serve più.
    if (turn != _registration || _disposed) {
      socket.close();
      return false;
    }
    tuneUdpSocket(socket);
    _udpSocket = socket;
    _sendQueue = UdpSendQueue(socket);
    _socketSub = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg;
          while ((dg = socket.receive()) != null) {
            _handleDatagram(dg!);
          }
        }
      },
      onError: (Object e) {
        addLog('Errore socket UDP: $e');
      },
    );
    addLog(
      'Registrazione su ${_resolvedServerIp?.address ?? serverHost}:$serverPort '
      '(socket UDP ${socket.port}, LAN $myLanIp)',
    );

    final completer = Completer<bool>();
    _registerAckCompleter = completer;
    var ok = false;
    var attempt = 0;
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (DateTime.now().isBefore(deadline) && identical(_udpSocket, socket)) {
      attempt++;
      await _sendRegisterReq();
      try {
        ok = await completer.future.timeout(
          Duration(milliseconds: attempt == 1 ? 350 : 900),
        );
        break;
      } on TimeoutException {
        addLog(
          'Nessuna RegisterAck da $serverHost:$serverPort (tentativo $attempt)',
        );
      }
    }
    if (turn != _registration) return false;
    _registerAckCompleter = null;
    if (!ok) {
      await _closeSocket();
      if (quiet) return false;
      // Un rifiuto esplicito del server ha già il suo messaggio.
      statusError ??= tr(
        'Server Rendez-Vous non raggiungibile su {server}. Controlla che rendezvous_server sia avviato e il firewall UDP.',
        {'server': '$serverHost:$serverPort'},
      );
      connectionState = PcControllerState.offline;
      addLog(statusError!);
      notifyListeners();
      return false;
    }
    _registeredHost = serverHost;
    _registeredPort = serverPort;
    presence.clear();
    _startSessionTimers();
    notifyListeners();
    return true;
  }

  void _startSessionTimers() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (!_transportAvailable || _resolvedServerIp == null) return;
      final stalePong =
          _lastPongAt == null ||
          _clock().difference(_lastPongAt!).inSeconds > 45;
      if (myDeviceId != null) {
        // Keep-alive SEMPRE, anche se il pong tarda: prima si smetteva di
        // mandarlo e il server ci dava per offline a metà sessione.
        final ping = RvProtocol.encodeHeartbeatPing(
          deviceId: myDeviceId!,
          timestampMs: _clock().millisecondsSinceEpoch,
        );
        _sendQueue?.send(ping, _resolvedServerIp!, serverPort);
        if (stalePong) unawaited(_sendRegisterReq());
      } else {
        unawaited(_sendRegisterReq());
      }
    });

    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_statsTick());
    });
  }

  Future<void> _statsTick() async {
    final generation = _sessionGeneration;
    if (_statsBusyGeneration == generation) return;
    _statsBusyGeneration = generation;
    final kcp = _kcp;
    liveRxFps = _framesRxInWindow.toDouble();
    droppedFps = _droppedInWindow.toDouble();
    liveBitrateMbps = (_bytesInWindow * 8.0) / 1000000.0;
    liveRttMs = kcp?.rttMs ?? 0;
    _framesRxInWindow = 0;
    _droppedInWindow = 0;
    _bytesInWindow = 0;
    try {
      if (isSessionConnected && _sessionStarted) {
        final stats = await _native.getStats();
        if (_disposed ||
            generation != _sessionGeneration ||
            !isSessionConnected ||
            !_sessionStarted) {
          return;
        }
        final rawDecoded = stats.decodedFrames < 0 ? 0 : stats.decodedFrames;
        final rawPresented = stats.presentedFrames < 0
            ? 0
            : stats.presentedFrames;
        final decodedDelta = rawDecoded < _lastRawDecoded
            ? 0
            : rawDecoded - _lastRawDecoded;
        _lastRawDecoded = rawDecoded;
        final presentedDelta = rawPresented < _lastRawPresented
            ? 0
            : rawPresented - _lastRawPresented;
        _lastRawPresented = rawPresented;
        if (decodedDelta > 0) {
          _decodedFramesTotal += decodedDelta;
          _lastDecodedAt = _clock();
        }
        if (presentedDelta > 0) {
          _presentedFramesTotal += presentedDelta;
          _lastPresentedAt = _clock();
        }
        liveFps = decodedDelta.toDouble();
        if (_native.isRunning && !stats.active && !_waitingForKeyframe) {
          // Decoder nativo fermo (ffmpeg uscito): aspetta un keyframe e
          // chiedilo all'host invece di restare su un frame fermo.
          _waitingForKeyframe = true;
          _throttledPli();
        }
        _updateDecoderRecovery(decodedDelta, presentedDelta, stats);
        _updateDecoderCapRecovery(decodedDelta);
        _maybeRequestDecoderCap(decodedDelta);
        videoWidth = stats.width > 0 ? stats.width : videoWidth;
        videoHeight = stats.height > 0 ? stats.height : videoHeight;
        audioActive = stats.audio && !audioMuted;
        _checkHostAlive();
        _updateAdaptiveQuality();
        _pushHudToNative();
        _diagTick++;
        if (_diagTick % 3 == 0) {
          debugPrint(
            '[CTRL-PC STATS] rx=${liveRxFps.toStringAsFixed(0)}fps '
            'dec=$liveFps bitrate=${liveBitrateMbps.toStringAsFixed(2)}Mbps '
            'rtt=${liveRttMs}ms lost=${droppedFps.toStringAsFixed(0)}/s '
            'video=${videoWidth}x$videoHeight '
            'audio=${audioMuted ? "muto" : audioActive}',
          );
        }
      } else {
        liveFps = 0.0;
        audioActive = false;
      }
    } finally {
      if (_statsBusyGeneration == generation) {
        _statsBusyGeneration = null;
      }
    }
    notifyListeners();
  }

  void _updateDecoderRecovery(
    int decodedDelta,
    int presentedDelta,
    PcControllerNativeStats stats,
  ) {
    if (!isSessionConnected || !_sessionStarted) return;
    if (decodedDelta > 0 || presentedDelta > 0) {
      _decoderStallSeconds = 0;
      _decoderRecoveryAttempts = 0;
      final recoveryError = _decoderRecoveryError;
      if (recoveryError != null) {
        if (statusError == recoveryError) statusError = null;
        _decoderRecoveryError = null;
      }
      return;
    }
    if (liveRxFps <= 0 || _waitingForKeyframe || !stats.active) {
      _decoderStallSeconds = 0;
      return;
    }
    _decoderStallSeconds++;
    if (_decoderStallSeconds < 2) return;
    _decoderStallSeconds = 0;
    if (_decoderRecoveryAttempts >= 3) {
      if (_decoderRecoveryAttempts == 3) {
        _decoderRecoveryAttempts = 4;
        final message = tr(
          'Decoder video senza uscita: tentativi di recupero esauriti.',
        );
        _decoderRecoveryError = message;
        statusError = message;
        addLog(message);
      }
      return;
    }
    final attempt = _decoderRecoveryAttempts;
    _decoderRecoveryAttempts = attempt + 1;
    if (attempt == 0) {
      addLog('Decoder video senza uscita: risincronizzazione e nuovo IDR.');
    } else if (attempt == 1) {
      addLog('Decoder video senza uscita: riavvio del solo decoder.');
      unawaited(_native.restartDecoder());
    } else {
      addLog('Decoder video senza uscita: passaggio al decoder software.');
      unawaited(_native.useSoftwareDecoder());
    }
    _waitingForKeyframe = true;
    _throttledPli();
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
    if (activeConvId == null || hostConnectedAt == null) return;
    if (connectionState == PcControllerState.punching ||
        connectionState == PcControllerState.connecting) {
      return;
    }
    final lastActivity = _lastHostActivityAt ?? hostConnectedAt!;
    final silent = _clock().difference(lastActivity).inSeconds;
    if (silent >= (hostAnswered ? 20 : 10)) {
      addLog('Host non risponde da ${silent}s: chiudo la sessione.');
      _closeSession(notifyRemote: true, reason: 'timeout');
      _reportUnanswered();
      return;
    }
    final idleFor = _lastFrameAt == null
        ? silent
        : _clock().difference(_lastFrameAt!).inSeconds;
    if (idleFor < 12) return;
    // Host vivo ma video fermo (schermata statica o encoder in stallo):
    // chiedi un keyframe senza chiudere una sessione ancora valida.
    _throttledPli();
  }

  int _effectiveCodec([int? preferred]) {
    final c = preferred ?? selectedCodec;
    if (c == RvProtocol.codecAuto) return RvProtocol.codecH264;
    return c;
  }

  Future<void> connectToHost({
    required int hostId,
    required String password,
    int? preferredCodec,
    String? serverOverride,
    int? portOverride,
  }) async {
    if (serverOverride != null && serverOverride.trim().isNotEmpty) {
      serverHost = serverOverride.trim();
    }
    if (portOverride != null && portOverride > 0) serverPort = portOverride;
    if (preferredCodec != null) selectedCodec = preferredCodec;
    _linkPassword = password.trim();
    restartPending = false;
    lastErrorCode = 0;
    _cancelDisconnectRetries();

    // Un secondo clic su Connetti durante lo stesso tentativo non deve
    // duplicare ConnectReq ne' azzerare il tentativo in corso.
    if ((connectionState == PcControllerState.connecting ||
            connectionState == PcControllerState.punching) &&
        targetHostId == hostId) {
      addLog(
        'Connessione gia in corso verso ${RvProtocol.formatDeviceId(hostId)}.',
      );
      return;
    }

    final serverChanged =
        _registeredHost != null &&
        (_registeredHost != serverHost || _registeredPort != serverPort);
    if (!_transportAvailable ||
        _resolvedServerIp == null ||
        myDeviceId == null ||
        serverChanged) {
      final ok = await registerWithServer(host: serverHost, port: serverPort);
      if (!ok) return;
      for (int i = 0; i < 12 && myDeviceId == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      if (myDeviceId == null) {
        statusError = tr('Registrazione non completata.');
        addLog(statusError!);
        return;
      }
    }

    _closeSession(notifyRemote: false, keepLogs: true);
    targetHostId = hostId;
    statusError = null;
    connectionState = PcControllerState.connecting;
    _frameSeq = -1;
    _attemptCounter++;
    _attemptId = _attemptCounter;
    notifyListeners();

    final req = RvProtocol.encodeConnectReq(
      sourceId: myDeviceId!,
      targetId: hostId,
      token16: _deviceToken16,
      passHash32: _hashPassword(password),
      attemptId: _attemptId,
    );
    _sendQueue?.send(req, _resolvedServerIp!, serverPort);
    addLog('Invio ConnectReq verso ${RvProtocol.formatDeviceId(hostId)}...');
    // Un datagramma perso non deve costare 8 secondi: stesso attemptId, il
    // server risponde con la stessa sessione.
    _connectRetryTimer?.cancel();
    _connectRetryTimer = Timer.periodic(const Duration(milliseconds: 400), (
      timer,
    ) {
      if (connectionState != PcControllerState.connecting ||
          !_transportAvailable ||
          _resolvedServerIp == null) {
        timer.cancel();
        return;
      }
      _sendQueue?.send(req, _resolvedServerIp!, serverPort);
    });

    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = Timer(const Duration(seconds: 8), () {
      if (connectionState == PcControllerState.connecting) {
        statusError = tr(
          'Nessuna risposta dal server per il dispositivo remoto.',
        );
        _resetPendingSession();
        connectionState = myDeviceId != null
            ? PcControllerState.readyOnline
            : PcControllerState.offline;
        addLog(statusError!);
        notifyListeners();
      }
    });
  }

  void _resetPendingSession() {
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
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
    _sessionStarted = false;
    _remoteOnSamePc = false;
    _lastCodec = null;
    _sessionGeneration++;
  }

  void _handleDatagram(Datagram dg) {
    final data = dg.data;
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
            _lastPongAt = _clock();
            myPublicEndpoint = '${ack.publicIp.address}:${ack.publicPort}';
            final resolved = _resolvedServerIp;
            if (resolved != null && dg.address.address != resolved.address) {
              _resolvedServerIp = dg.address;
              serverHost = dg.address.address;
            }
            if (connectionState == PcControllerState.registering ||
                connectionState == PcControllerState.offline) {
              connectionState = PcControllerState.readyOnline;
            }
            addLog(
              'Controller PC registrato! ID: $formattedMyId | Pubblico: $myPublicEndpoint',
            );
            notifyListeners();
            if (!(_registerAckCompleter?.isCompleted ?? true)) {
              _registerAckCompleter?.complete(true);
            }
          } else {
            statusError = tr('Registrazione rifiutata dal server (codice {code}).', {
              'code': ack.status,
            });
            addLog(statusError!);
            if (!(_registerAckCompleter?.isCompleted ?? true)) {
              _registerAckCompleter?.complete(false);
            }
          }
          break;

        case HeartbeatPongPacket pong:
          _lastPongAt = _clock();
          onlinePeersCount = pong.onlinePeers;
          notifyListeners();
          break;

        case ConnectErrPacket err:
          // Solo l'errore del tentativo corrente verso l'host atteso chiude
          // la negoziazione; risposte tardive non toccano stato e timer.
          if (connectionState != PcControllerState.connecting ||
              targetHostId == null ||
              err.targetId != targetHostId ||
              err.attemptId != _attemptId) {
            break;
          }
          _connectTimeoutTimer?.cancel();
          _connectRetryTimer?.cancel();
          lastErrorCode = err.errorCode;
          statusError = _describeConnectError(err.errorCode);
          if (err.errorCode == RvProtocol.errUpdateRequired) {
            addLog(
              'Dispositivo non aggiornato: aggiorna PC Host e controller all\'ultima versione.',
            );
          }
          _resetPendingSession();
          connectionState = myDeviceId != null
              ? PcControllerState.readyOnline
              : PcControllerState.offline;
          addLog('Connessione rifiutata: $statusError');
          notifyListeners();
          break;

        case PunchInitPacket punch:
          _onPunchInit(punch);
          break;

        case RelayOpenAckPacket relayAck:
          // Transizione al relay solo in negoziazione: un ACK tardivo non
          // sposta un tunnel P2P gia' attivo (il percorso mostrato deve
          // coincidere con quello usato e il decoder non va riavviato).
          if (relayAck.status == 0 &&
              relayAck.sessionId != 0 &&
              relayAck.sessionId == _activeSessionId &&
              relayAck.peerId == targetHostId &&
              relayAck.convId == activeConvId &&
              _kcp != null &&
              (connectionState == PcControllerState.connecting ||
                  connectionState == PcControllerState.punching)) {
            _useRelay = true;
            connectionState = PcControllerState.connectedRelay;
            _onSessionEstablished();
            notifyListeners();
          }
          break;

        case RelayKcpDataPacket relayData:
          if (_kcp != null &&
              relayData.sessionId != 0 &&
              relayData.sessionId == _activeSessionId &&
              relayData.sourceId == targetHostId &&
              relayData.targetId == myDeviceId &&
              (isSessionConnected ||
                  connectionState == PcControllerState.punching ||
                  connectionState == PcControllerState.connecting)) {
            _lastHostActivityAt = _clock();
            _useRelay = true;
            if (connectionState == PcControllerState.punching ||
                connectionState == PcControllerState.connecting) {
              connectionState = PcControllerState.connectedRelay;
              _onSessionEstablished();
              notifyListeners();
            } else if (connectionState != PcControllerState.connectedRelay) {
              connectionState = PcControllerState.connectedRelay;
              addLog('Percorso KCP Relay attivato dal peer: uso il relay.');
              notifyListeners();
            }
            if (_link?.handleDatagram(relayData.kcpFrame) != true) {
              _kcp?.input(relayData.kcpFrame);
            }
          }
          break;

        case DisconnectNotifyPacket disc:
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == targetHostId &&
              disc.targetId == myDeviceId &&
              (isSessionConnected ||
                  connectionState == PcControllerState.connecting ||
                  connectionState == PcControllerState.punching)) {
            addLog(
              'Il dispositivo ${RvProtocol.formatDeviceId(disc.sourceId)} ha chiuso la sessione.',
            );
            _closeSession(
              notifyRemote: false,
              reason: _remoteCloseReason(_clock()),
            );
            _reportUnanswered();
          }
          // Se non siamo ancora collegati è un notify rimasto in volo da una
          // sessione precedente: ignorarlo, altrimenti si chiude a metà
          // dell'aggancio.
          break;

        case PresenceAckPacket ack:
          presence.apply(ack.states);
          break;

        case DiscoverAckPacket _:
          break;
      }
      return;
    }

    if (data.length >= KcpSession.headerSize &&
        activeConvId != null &&
        _kcp != null) {
      final bd = ByteData.sublistView(data);
      final conv = bd.getUint32(0, Endian.little);
      if (conv == activeConvId ||
          (_link != null && conv == SessionLink.bulkConv(activeConvId!))) {
        // Dopo che il relay è attivo si resta sul relay: tornare al diretto
        // a ogni datagramma faceva rimbalzare i due lati tra i due canali.
        if (_useRelay) return;
        // Un pacchetto da un indirizzo estraneo alla sessione non deve
        // rinnovare la vitalita' ne' spostare il tunnel.
        if (!_acceptPeerAddress(dg)) return;
        _lastHostActivityAt = _clock();
        _remoteOnSamePc = _isLocalAddress(_peerDirectIp!.address);
        final isLan = _isPrivateIp(_peerDirectIp!.address);
        final nextState = isLan
            ? PcControllerState.connectedP2pLan
            : PcControllerState.connectedP2pWan;
        if (connectionState != nextState) {
          connectionState = nextState;
          addLog(
            'Tunnel KCP P2P diretto (${isLan ? "LAN" : "WAN"}) con ${dg.address.address}:${dg.port}',
          );
          _onSessionEstablished();
          notifyListeners();
        }
        if (_link?.handleDatagram(data) != true) _kcp?.input(data);
      }
    }
  }

  static String _describeConnectError(int code) {
    switch (code) {
      case 1:
        return tr('Il dispositivo remoto risulta offline o non registrato.');
      case 2:
        return tr('Password errata per questo dispositivo.');
      case 3:
        return tr('Sessione non autorizzata: ripeti la registrazione.');
      case 4:
        return tr('Non puoi connetterti al tuo stesso ID.');
      case 5:
        return tr(
          'App non aggiornata: installa l\'ultima versione su entrambi i dispositivi.',
        );
      case 6:
        return tr(
          'Dispositivo occupato: una sessione è già attiva. Riprova quando sarà libero.',
        );
      default:
        return tr('Errore di connessione (codice {code}).', {'code': code});
    }
  }

  bool _isPrivateIp(String ip) {
    if (isMeshVpnAddress(ip)) return true;
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('127.') ||
        ip.startsWith('172.');
  }

  bool _isLocalAddress(String ip) {
    if (ip == myLanIp || _localIpv4.contains(ip)) return true;
    return ip.startsWith('127.');
  }

  bool _looksLikeLocalSubnet(String ip) {
    final mine = myLanIp.split('.');
    final other = ip.split('.');
    if (mine.length != 4 || other.length != 4) return false;
    return mine[0] == other[0] && mine[1] == other[1] && mine[2] == other[2];
  }

  void _startRelayRetry(int convId, int sessionId) {
    _relayTimer?.cancel();
    addLog('NAT simmetrico: attivazione fallback KCP Relay...');
    var attempts = 0;
    void relayTick(Timer? timer) {
      if (!_transportAvailable ||
          activeConvId != convId ||
          _activeSessionId != sessionId ||
          isSessionConnected) {
        timer?.cancel();
        _relayTimer = null;
        return;
      }
      attempts++;
      if (attempts > 24) {
        timer?.cancel();
        _relayTimer = null;
        if (activeConvId == convId && _activeSessionId == sessionId) {
          addLog('Relay non disponibile: sessione annullata.');
          _closeSession(notifyRemote: false);
        }
        return;
      }
      if (myDeviceId == null ||
          targetHostId == null ||
          _resolvedServerIp == null) {
        return;
      }
      try {
        final req = RvProtocol.encodeRelayOpenReq(
          sourceId: myDeviceId!,
          targetId: targetHostId!,
          convId: convId,
          sessionId: sessionId,
        );
        _sendQueue?.send(req, _resolvedServerIp!, serverPort);
      } catch (e) {
        addLog('Invio RelayOpenReq fallito: $e');
      }
    }

    relayTick(null);
    _relayTimer = Timer.periodic(const Duration(milliseconds: 250), relayTick);
  }

  void _onPunchInit(PunchInitPacket punch) {
    _cancelDisconnectRetries();
    _lastCloseReason = null;
    // PC Host v0x01: nessuna identita' di sessione. Il server gli risponde
    // con UpdateRequired; qui non si apre nulla senza sessionId.
    if (punch.sessionId == 0) {
      addLog(
        'PC Host non aggiornato (protocollo v0x01): aggiorna l\'app PC Host.',
      );
      return;
    }
    if (punch.role != RvProtocol.roleClient) {
      addLog('PunchInit ignorato: ruolo non valido.');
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
    // PUNCH duplicato per la sessione già in corso: non azzerare KCP e stato,
    // altrimenti il video si apre e si chiude in continuazione.
    if (punch.convId == activeConvId &&
        punch.peerId == targetHostId &&
        punch.sessionId == _activeSessionId &&
        punch.attemptId == _attemptId &&
        _kcp != null &&
        (connectionState == PcControllerState.punching || isSessionConnected)) {
      return;
    }
    // Accetta solo una risposta a una ConnectReq pendente e attesa.
    if (connectionState != PcControllerState.connecting ||
        targetHostId == null ||
        targetHostId != punch.peerId ||
        _attemptId == 0 ||
        punch.attemptId != _attemptId) {
      return;
    }
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    targetHostId = punch.peerId;
    activeConvId = punch.convId;
    _activeSessionId = punch.sessionId;
    _useRelay = false;
    _sessionStarted = false;
    connectionState = PcControllerState.punching;
    addLog(
      'PunchInit ricevuto da ${RvProtocol.formatDeviceId(punch.peerId)} (ConvID=${punch.convId} | SessionId=${punch.sessionId})',
    );

    _closeTools();
    _kcp?.dispose();
    final callbackGeneration = _sessionGeneration;
    late final KcpSession kcpSession;
    kcpSession = KcpSession(
      convId: punch.convId,
      outputCallback: (datagram) {
        if (_disposed ||
            _kcp != kcpSession ||
            callbackGeneration != _sessionGeneration) {
          return;
        }
        _sendKcpDatagram(datagram);
      },
      onMessageReceived: (message) {
        if (_disposed ||
            _kcp != kcpSession ||
            callbackGeneration != _sessionGeneration) {
          return;
        }
        _handleAppMessage(message);
      },
      mtu: 1200,
      intervalMs: 5,
      fastResend: 2,
      noCwnd: true,
    );
    _kcp = kcpSession;
    _openLink(punch, callbackGeneration);

    _peerPaths.announce(
      punch.peerLanIp.address,
      punch.peerLanPort,
      punch.peerPublicIp.address,
      punch.peerPublicPort,
    );
    InternetAddress? peerLan;
    InternetAddress? peerWan;
    try {
      if (punch.peerLanIp.address != '0.0.0.0' && punch.peerLanPort > 0) {
        peerLan = punch.peerLanIp;
      }
    } catch (_) {}
    try {
      if (punch.peerPublicIp.address != '0.0.0.0' && punch.peerPublicPort > 0) {
        peerWan = punch.peerPublicIp;
      }
    } catch (_) {}

    _remoteOnSamePc =
        _isLocalAddress(punch.peerLanIp.address) ||
        _isLocalAddress(punch.peerPublicIp.address);
    final peerPublicIsPrivate = _isPrivateIp(punch.peerPublicIp.address);
    final isRemoteNetwork = !_looksLikeLocalSubnet(punch.peerLanIp.address);
    final relayAfterAttempts =
        (peerPublicIsPrivate &&
            isRemoteNetwork &&
            !isMeshVpnAddress(punch.peerPublicIp.address))
        ? 6
        : 16;
    if (peerPublicIsPrivate &&
        isRemoteNetwork &&
        !isMeshVpnAddress(punch.peerPublicIp.address)) {
      addLog('Target senza indirizzo pubblico raggiungibile: uso il relay.');
    }

    int attempts = 0;
    void punchTick(Timer? timer) {
      attempts++;
      if (!_transportAvailable ||
          activeConvId != punch.convId ||
          _activeSessionId != punch.sessionId) {
        timer?.cancel();
        return;
      }
      if (isSessionConnected) {
        timer?.cancel();
        return;
      }
      final probe = ByteData(KcpSession.headerSize);
      probe.setUint32(0, punch.convId, Endian.little);
      probe.setUint8(4, KcpSession.cmdWask);
      probe.setUint16(6, 512, Endian.little);
      final bytes = probe.buffer.asUint8List();
      if (peerLan != null) {
        _sendQueue?.send(bytes, peerLan, punch.peerLanPort);
      }
      if (peerWan != null) {
        _sendQueue?.send(bytes, peerWan, punch.peerPublicPort);
      }
      if (attempts >= relayAfterAttempts) {
        timer?.cancel();
        _startRelayRetry(punch.convId, punch.sessionId);
      }
    }

    punchTick(null);
    _punchTimer = Timer.periodic(const Duration(milliseconds: 50), punchTick);
    notifyListeners();
  }

  void _sendKcpDatagram(Uint8List datagram) {
    if (!_transportAvailable) return;
    if (!_useRelay && _peerDirectIp != null && _peerDirectPort != null) {
      _sendQueue?.send(datagram, _peerDirectIp!, _peerDirectPort!);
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
      _sendQueue?.send(wrapped, _resolvedServerIp!, serverPort);
    }
  }

  void _sendStreamControl(int action, [int value = 0]) {
    final kcp = _kcp;
    if (kcp == null) return;
    _sendApp(kcp, RvProtocol.encodeStreamControl(action: action, value: value));
  }

  void setVideoQuality(int quality) {
    if (quality == videoQuality || ![0, 1080, 720, 480, 360].contains(quality)) return;
    videoQuality = quality;
    _qualityRun = 0;
    _applyVideoQuality(quality == 0 ? 1080 : quality);
    notifyListeners();
  }

  void _applyVideoQuality(int height) {
    _qualityStep = 0;
    final (kbps, fps) = switch (height) {
      720 => (2200, 60),
      480 => (950, 45),
      360 => (300, 20),
      _ => (4000, 60),
    };
    _applyRate(kbps, fps);
    _sendStreamControl(RvProtocol.ctrlSetMaxResolution, height);
    _sendStreamControl(RvProtocol.ctrlSetAudioEnabled, height == 360 ? 0 : 1);
  }

  /// Gradini della qualità adattiva: cala prima la banda, poi gli fps. La
  /// risoluzione resta sempre quella piena.
  static const List<(int kbps, int fps)> _adaptiveSteps = [
    (4000, 60),
    (2500, 60),
    (1600, 60),
    (1000, 45),
    (600, 30),
    (350, 20),
  ];

  void _applyRate(int kbps, int fps) {
    targetBitrateKbps = kbps;
    targetFps = fps;
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _sendStreamControl(RvProtocol.ctrlSetTargetBitrateKbps, kbps);
    _sendStreamControl(RvProtocol.ctrlSetTargetFps, fps);
  }

  void _updateAdaptiveQuality() {
    final kcp = _kcp;
    if (videoQuality != 0 || !isSessionConnected || kcp == null) return;
    final queue = kcp.queueDelayMs;
    final slow = queue > 80 || liveRttMs > 250 || liveLatencyMs > 350 ||
        (liveRxFps > 0 && liveFps < 5 && droppedFps > 3);
    final stable = liveRxFps > 0 && liveFps > 0 && queue < 40 &&
        liveRttMs < 150 && liveLatencyMs < 200 && droppedFps == 0;
    if (slow) {
      _qualityRun = _qualityRun < 0 ? _qualityRun - 1 : -1;
    } else if (stable) {
      _qualityRun = _qualityRun > 0 ? _qualityRun + 1 : 1;
    } else {
      _qualityRun = 0;
    }
    if (_qualityRun <= -2 || _qualityRun >= 10) {
      final next = (_qualityStep + (_qualityRun < 0 ? 1 : -1)).clamp(
        0,
        _adaptiveSteps.length - 1,
      );
      _qualityRun = 0;
      if (next == _qualityStep) return;
      _qualityStep = next;
      final (kbps, fps) = _adaptiveSteps[next];
      _applyRate(kbps, fps);
    }
  }

  void _onSessionEstablished() {
    if (_sessionStarted) return;
    _sessionStarted = true;
    hostAnswered = false;
    hostConnectedAt = _clock();
    _lastFrameAt = _clock();
    _lastHostActivityAt = _clock();
    _frameSeq = -1;
    _waitingForKeyframe = true;
    _lastCodec = null;
    _lastRawDecoded = 0;
    _lastRawPresented = 0;
    _lastAcceptedAt = null;
    _lastDecodedAt = null;
    _lastPresentedAt = null;
    _decodedFramesTotal = 0;
    _presentedFramesTotal = 0;
    _decoderStallSeconds = 0;
    _decoderRecoveryAttempts = 0;
    _decoderRecoveryError = null;
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _slowDecodeSeconds = 0;
    _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastPliSentAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastClockReplyMs = 0;
    _lastCloseReason = null;
    _bindNativeCallbacks();
    // La chiave parte insieme alle prime richieste: nessuna attesa in più.
    _link?.start();

    final codec = _effectiveCodec();
    final action = switch (codec) {
      RvProtocol.codecAv1 => RvProtocol.ctrlSetCodecAv1,
      RvProtocol.codecH264 => RvProtocol.ctrlSetCodecH264,
      RvProtocol.codecH265 => RvProtocol.ctrlSetCodecH265,
      _ => RvProtocol.ctrlSetCodecVp9,
    };
    _sendStreamControl(
      action,
      selectedCodec == RvProtocol.codecAuto && _hevcDecoder
          ? RvProtocol.codecHintHevcOk
          : 0,
    );
    _qualityRun = 0;
    if (videoQuality == 0) {
      _applyVideoQuality(1080);
    } else {
      _sendStreamControl(RvProtocol.ctrlSetTargetBitrateKbps, targetBitrateKbps);
      _sendStreamControl(RvProtocol.ctrlSetTargetFps, targetFps);
      _sendStreamControl(RvProtocol.ctrlSetMaxResolution, videoQuality);
      _sendStreamControl(
        RvProtocol.ctrlSetAudioEnabled,
        videoQuality == 360 || audioMuted ? 0 : 1,
      );
    }
    // Questo controller sa ricostruire i pacchetti persi con la parità FEC.
    _sendStreamControl(RvProtocol.ctrlSetFecGroup, 8);
    requestKeyframePli();
    addLog(
      'Sessione stabilita: codec ${_codecLabel(codec)} richiesto, video in arrivo',
    );
    if (_remoteOnSamePc) {
      addLog(
        'Host sullo stesso PC: audio remoto silenziato per evitare il loop '
        'del loopback audio.',
      );
    } else if (!audioEnabled) {
      addLog('Audio remoto disattivato (--no-audio).');
    }
    unawaited(_startNativeAndClipboard());
  }

  static String _codecLabel(int codec) => switch (codec) {
    RvProtocol.codecAv1 => 'AV1',
    RvProtocol.codecH264 => 'H.264',
    RvProtocol.codecH265 => 'H.265',
    _ => 'VP9',
  };

  void _bindNativeCallbacks() {
    final generation = _sessionGeneration;
    _native.onInput = (kind, x, y, code, modifiers, text) {
      if (_disposed ||
          generation != _sessionGeneration ||
          !isSessionConnected ||
          _kcp == null) {
        return;
      }
      _onNativeInput(kind, x, y, code, modifiers, text);
    };
    _native.onDisconnectRequested = () {
      if (_disposed ||
          generation != _sessionGeneration ||
          !isSessionConnected) {
        return;
      }
      _onNativeDisconnectRequested();
    };
    _native.onToolsRequested = () {
      if (!_disposed && generation == _sessionGeneration) {
        onToolsRequested?.call();
      }
    };
    _native.onFilesDropped = (paths) {
      if (!_disposed && generation == _sessionGeneration) {
        onFilesDropped?.call(paths);
      }
    };
  }

  void _unbindNativeCallbacks() {
    _native.onInput = null;
    _native.onDisconnectRequested = null;
    _native.onToolsRequested = null;
    _native.onFilesDropped = null;
  }

  bool _sessionStillCurrent(int generation) =>
      !_disposed &&
      generation == _sessionGeneration &&
      isSessionConnected &&
      _sessionStarted;

  Future<void> _startNativeAndClipboard() async {
    final generation = _sessionGeneration;
    _ffmpegPath ??= await _findFfmpeg();
    if (!_sessionStillCurrent(generation)) return;
    final ok = await _native.startSession(
      ffmpegPath: _ffmpegPath ?? '',
      labels: {
        'connecting': tr('CONNESSIONE...'),
        'close': tr('Chiudi'),
        'tools': tr('Strumenti'),
        'latency': tr('Latenza'),
        'closeSession': tr('chiudi sessione'),
        'waiting': tr('In attesa del video dal dispositivo remoto...'),
      },
    );
    if (!_sessionStillCurrent(generation)) {
      if (ok) unawaited(_native.stopSession());
      return;
    }
    if (!ok) {
      addLog('Finestra video nativa non avviata (FFmpeg mancante?).');
    } else {
      addLog(
        'Finestra video avviata. Premi Ctrl+Alt+Q per chiudere la sessione.',
      );
    }
    final clipboard = await _clipboard.getClipboard();
    if (!_sessionStillCurrent(generation)) return;
    _lastClipboardText = clipboard;
    _clipboardTimer?.cancel();
    _clipboardTimer = Timer.periodic(const Duration(milliseconds: 900), (
      _,
    ) async {
      if (!_sessionStillCurrent(generation) || _kcp == null) return;
      final current = await _clipboard.getClipboard();
      if (!_sessionStillCurrent(generation) || _kcp == null) return;
      if (!_inputReady || viewOnly) return;
      if (current.isNotEmpty && current != _lastClipboardText) {
        _lastClipboardText = current;
        _sendApp(_kcp!, RvProtocol.encodeClipboardSync(current));
      }
    });
    notifyListeners();
  }

  void requestKeyframePli() {
    _sendStreamControl(RvProtocol.ctrlRequestKeyframePli);
  }

  /// Frame ricevuti ma pochi decodificati: il decoder nativo non tiene il
  /// passo. Due secondi consecutivi sotto il 70% e si scende di un gradino.
  void _maybeRequestDecoderCap(int decodedDelta) {
    if (!isSessionConnected || !_sessionStarted) return;
    final connectedAt = hostConnectedAt;
    if (connectedAt == null ||
        _clock().difference(connectedAt).inSeconds < 4) {
      return;
    }
    if (_waitingForKeyframe) {
      _slowDecodeSeconds = 0;
      return;
    }
    final rx = liveRxFps;
    if (rx >= 8 && decodedDelta < (rx * 7) ~/ 10) {
      _slowDecodeSeconds++;
    } else {
      _slowDecodeSeconds = 0;
    }
    if (_slowDecodeSeconds < 2) return;
    _slowDecodeSeconds = 0;
    _requestDecoderFpsForLoad();
  }

  /// Il decoder non tiene il passo: si chiede all'host un tetto di FPS più
  /// basso (la risoluzione resta 1920x1080), un solo gradino per volta.
  void _requestDecoderFpsForLoad() {
    final now = _clock();
    if (now.difference(_lastDecoderBusyAt).inMilliseconds < 1500) return;
    final previous = _decoderFpsRequested;
    final userFps = targetFps > 0 ? targetFps : 30;
    final failed = previous == 0 ? userFps : previous;
    var target = _decoderStepDown(failed);
    if (target >= failed) return;
    _decoderFailures[failed] = (_decoderFailures[failed] ?? 0) + 1;
    _lastDecoderBusyAt = now;
    _decoderFpsRequested = target;
    _decoderStableSeconds = 0;
    _sendStreamControl(RvProtocol.ctrlDecoderBusy, target);
    addLog(
      'Decoder sotto carico a 1080p: chiedo al PC $target fps '
      '(risoluzione invariata)',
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
  /// sale di un gradino. Un ritmo che ha già fallito due volte non si ritenta.
  void _updateDecoderCapRecovery(int decodedDelta) {
    final cap = _decoderFpsRequested;
    if (cap <= 0 || _waitingForKeyframe) {
      _decoderStableSeconds = 0;
      return;
    }
    // Conta quanto arriva, non il tetto: con poco movimento l'host manda pochi
    // frame, e aspettando il ritmo pieno non si risaliva mai.
    if (droppedFps > 0 || decodedDelta < liveRxFps * 0.9 - 1) {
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
    final userFps = targetFps > 0 ? targetFps : 30;
    if (next == 0 || next > userFps) next = userFps;
    if (next <= cap) return;
    if ((_decoderFailures[next] ?? 0) >= 2) return;
    _decoderFpsRequested = next;
    _sendStreamControl(RvProtocol.ctrlDecoderBusy, next);
    addLog('Decoder stabile a 1080p: riprovo $next fps');
  }

  void _throttledPli() {
    final now = _clock();
    if (now.difference(_lastPliSentAt).inMilliseconds >= 300) {
      _lastPliSentAt = now;
      requestKeyframePli();
    }
  }

  void _handleAppMessage(Uint8List raw) {
    if (raw.isEmpty) return;
    _lastHostActivityAt = _clock();
    if (!hostAnswered) {
      hostAnswered = true;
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
        _bytesInWindow += msg.length;
        _lastFrameAt = _clock();
        if (_frameSeq >= 0 && frame.frameSeq <= _frameSeq) return;
        _recorder?.addVideo(
          frame,
          hasGap: _frameSeq >= 0 && frame.frameSeq > _frameSeq + 1,
        );
        if (_frameSeq >= 0 && frame.frameSeq > _frameSeq + 1) {
          final missing = frame.frameSeq - _frameSeq - 1;
          _droppedInWindow += missing;
          _waitingForKeyframe = true;
          if (!frame.isKeyframe) _throttledPli();
        }
        _frameSeq = frame.frameSeq;
        if (_lastCodec != null && _lastCodec != frame.codec) {
          // Cambio codec: i riferimenti del decoder precedente non valgono.
          _waitingForKeyframe = true;
          _throttledPli();
        }
        _lastCodec = frame.codec;
        final waitingKeyframe = _waitingForKeyframe;
        if (waitingKeyframe) {
          if (!frame.isKeyframe) {
            _droppedInWindow++;
            _throttledPli();
            return;
          }
        }
        final latencyMs =
            (_clock().microsecondsSinceEpoch +
                _clockOffset.us -
                frame.ptsUs) /
            1000.0;
        if (_clockOffset.known && latencyMs > -1000 && latencyMs < 60000) {
          liveLatencyMs = liveLatencyMs == 0
              ? latencyMs
              : liveLatencyMs * 0.85 + latencyMs * 0.15;
        }
        final generation = _sessionGeneration;
        final pushSeq = ++_framePushSeq;
        unawaited(
          _confirmVideoFramePush(
            generation,
            pushSeq,
            frame.isKeyframe,
            _native.pushVideoFrame(
              bytes: frame.payload,
              codec: frame.codec,
              keyframe: frame.isKeyframe,
              width: frame.width,
              height: frame.height,
              ptsUs: frame.ptsUs,
            ),
          ),
        );
        break;

      case RvProtocol.msgAudioFrame:
        final audio = RvProtocol.parseAudioFrame(msg);
        if (audio != null) _recorder?.addAudio(audio.ptsUs, audio.payload);
        if (audio != null && !audioMuted) {
          _native.pushAudioFrame(audio.payload);
        }
        break;

      case RvProtocol.msgClockSync:
        final hostMs = RvProtocol.parseClockSync(msg);
        if (hostMs != null) {
          final pcMs = _clock().millisecondsSinceEpoch;
          _clockOffset.add(
            peerMs: hostMs,
            localMs: pcMs,
            minRttMs: _kcp?.minRttMs ?? 0,
          );
          // Risposta di clock sync all'host: fa anche da keep-alive KCP, così
          // l'host sa che il controller è vivo (e chiude in 8 s se sparisce).
          final replyMs = _clock().millisecondsSinceEpoch;
          if (replyMs - _lastClockReplyMs >= 400) {
            _lastClockReplyMs = replyMs;
            final kcp = _kcp;
            if (kcp != null) {
              _sendApp(kcp, RvProtocol.encodeClockSync(replyMs));
            }
          }
        }
        break;

      case RvProtocol.msgClipboardSync:
        final text = RvProtocol.parseClipboardSync(msg);
        if (text != null && text.isNotEmpty && text != lastRemoteClipboard) {
          lastRemoteClipboard = text;
          _lastClipboardText = text;
          unawaited(_clipboard.setClipboard(text));
          addLog(
            'Appunti ricevuti dal dispositivo remoto (${text.length} caratteri)',
          );
        }
        break;
    }
  }

  int _framePushSeq = 0;
  int? _lastCodec;

  Future<void> _confirmVideoFramePush(
    int generation,
    int pushSeq,
    bool isKeyframe,
    Future<String> push,
  ) async {
    String outcome;
    try {
      outcome = await push;
    } catch (_) {
      outcome = 'error';
    }
    if (_disposed ||
        generation != _sessionGeneration ||
        pushSeq != _framePushSeq) {
      return;
    }
    if (outcome == 'accepted') {
      _debugFramesAccepted++;
      _lastAcceptedAt = _clock();
      if (isKeyframe) _waitingForKeyframe = false;
      return;
    } else if (outcome == 'needIdr') {
      _debugFramesNeedIdr++;
    } else if (outcome == 'queueFull') {
      _debugFramesQueueFull++;
    } else if (outcome == 'decoderInactive') {
      _debugFramesDecoderInactive++;
    } else {
      _debugFramesError++;
    }
    // Rifiuto: nessuna conferma; si scarta fino al prossimo keyframe.
    _waitingForKeyframe = true;
    _throttledPli();
  }

  int _lastMouseX = 32768;
  int _lastMouseY = 32768;

  void _onNativeInput(
    int kind,
    int xNorm,
    int yNorm,
    int code,
    int modifiers,
    String text,
  ) {
    final kcp = _kcp;
    if (kcp == null || tools?.waitingApproval == true) return;
    if (kind <= RvProtocol.inputMouseUp) {
      _lastMouseX = xNorm;
      _lastMouseY = yNorm;
    }
    if (drawMode && kind <= RvProtocol.inputMouseWheel) {
      final pen = tools?.pen;
      switch (kind) {
        case RvProtocol.inputMouseDown when code == RvProtocol.mouseLeft:
          pen?.begin(xNorm, yNorm);
        case RvProtocol.inputMouseMoveNorm:
          pen?.moveTo(xNorm, yNorm);
        case RvProtocol.inputMouseUp:
          pen?.end();
      }
      return;
    }
    if (viewOnly) return;
    // Prima svuota gli input in attesa: l'ordine degli eventi va preservato.
    if (_pendingInputs.isNotEmpty || _pendingMouseMove != null) {
      _flushPendingInputs();
    }
    final msg = RvProtocol.encodeInputEvent(
      kind: kind,
      xNorm: xNorm,
      yNorm: yNorm,
      code: code,
      modifiers: modifiers,
      textUtf8: kind == RvProtocol.inputTextUtf8 ? text : null,
    );
    if (_inputReady && _pendingInputs.isEmpty && _pendingMouseMove == null) {
      final result = _sendApp(kcp, msg);
      if (result == KcpSendResult.accepted) return;
      if (result == KcpSendResult.tooLarge ||
          result == KcpSendResult.empty) {
        return;
      }
    }
    _queueRejectedInput(kind, msg);
  }

  void _queueRejectedInput(int kind, Uint8List msg) {
    if (kind == RvProtocol.inputMouseMoveNorm) {
      // Movimento aggregabile: basta l'ultimo campione.
      _pendingMouseMove = msg;
    } else {
      if (_pendingInputs.length >= _pendingInputsMax) {
        // Coda piena: scarta il primo evento non di rilascio. I rilasci di
        // tasto e pulsante non si scartano mai (tasto bloccato sull'host).
        var dropIdx = -1;
        for (var i = 0; i < _pendingInputs.length; i++) {
          final k = _pendingInputs[i][1];
          if (k != RvProtocol.inputKeyUp && k != RvProtocol.inputMouseUp) {
            dropIdx = i;
            break;
          }
        }
        if (dropIdx < 0) return;
        _pendingInputs.removeAt(dropIdx);
      }
      _pendingInputs.add(msg);
    }
    _inputRetryTimer ??= Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => _flushPendingInputs(),
    );
  }

  void _flushPendingInputs() {
    final kcp = _kcp;
    if (kcp == null) {
      _clearPendingInputs();
      return;
    }
    if (!_inputReady) return;
    final move = _pendingMouseMove;
    if (move != null) {
      if (_sendApp(kcp, move) == KcpSendResult.accepted) {
        _pendingMouseMove = null;
      } else {
        return;
      }
    }
    while (_pendingInputs.isNotEmpty) {
      final result = _sendApp(kcp, _pendingInputs.first);
      if (result == KcpSendResult.accepted) {
        _pendingInputs.removeAt(0);
      } else if (result == KcpSendResult.queueFull) {
        break;
      } else {
        _pendingInputs.removeAt(0);
      }
    }
    if (_pendingInputs.isEmpty && _pendingMouseMove == null) {
      _inputRetryTimer?.cancel();
      _inputRetryTimer = null;
    }
  }

  void _clearPendingInputs() {
    _pendingInputs.clear();
    _pendingMouseMove = null;
    _inputRetryTimer?.cancel();
    _inputRetryTimer = null;
  }

  void _onNativeDisconnectRequested() {
    if (isSessionConnected) {
      addLog('Ctrl+Alt+Q: chiusura sessione richiesta.');
      disconnectFromHost(notifyRemote: true);
    }
  }

  void disconnectFromHost({bool notifyRemote = true}) {
    _closeSession(
      notifyRemote: notifyRemote,
      keepLogs: false,
      reason: 'locale',
    );
  }

  void _sendDisconnectPacket(Uint8List disc) {
    final serverIp = _resolvedServerIp;
    if (serverIp == null) return;
    final socket = _udpSocket;
    var sent = false;
    if (socket != null) {
      try {
        sent = socket.send(disc, serverIp, serverPort) == disc.length;
      } catch (_) {
        sent = false;
      }
    }
    if (!sent) _sendQueue?.send(disc, serverIp, serverPort);
  }

  void _startDisconnectRetries(Uint8List disc) {
    _disconnectRetryTimer?.cancel();
    _disconnectRetryRemaining = 2;
    _disconnectRetryTimer = Timer.periodic(
      const Duration(milliseconds: 300),
      (timer) {
        if (_disposed || _disconnectRetryRemaining <= 0) {
          timer.cancel();
          _disconnectRetryTimer = null;
          return;
        }
        _disconnectRetryRemaining--;
        _sendDisconnectPacket(disc);
        if (_disconnectRetryRemaining <= 0) {
          timer.cancel();
          _disconnectRetryTimer = null;
        }
      },
    );
  }

  void _cancelDisconnectRetries() {
    _disconnectRetryTimer?.cancel();
    _disconnectRetryTimer = null;
    _disconnectRetryRemaining = 0;
  }

  void _closeSession({
    required bool notifyRemote,
    bool keepLogs = false,
    String reason = 'locale',
  }) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession =
        targetHostId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == PcControllerState.connecting ||
        connectionState == PcControllerState.punching ||
        connectionState == PcControllerState.connectedP2pLan ||
        connectionState == PcControllerState.connectedP2pWan ||
        connectionState == PcControllerState.connectedRelay;
    if (!hadSession) return;
    _lastCloseReason = reason;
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
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _clipboardTimer?.cancel();
    _clipboardTimer = null;
    _clearPendingInputs();
    _unbindNativeCallbacks();

    if (notifyRemote &&
        myDeviceId != null &&
        targetHostId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _transportAvailable &&
        _resolvedServerIp != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: myDeviceId!,
        targetId: targetHostId!,
        sessionId: _activeSessionId!,
      );
      _sendDisconnectPacket(disc);
      _startDisconnectRetries(disc);
    }

    _sessionGeneration++;
    unawaited(_native.stopSession());
    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    if (activeConvId != null && !keepLogs) {
      addLog('Sessione terminata.');
    }
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _attemptId = 0;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    _sessionStarted = false;
    _remoteOnSamePc = false;
    _waitingForKeyframe = true;
    _lastCodec = null;
    _lastRawDecoded = 0;
    _lastRawPresented = 0;
    _lastAcceptedAt = null;
    _lastDecodedAt = null;
    _lastPresentedAt = null;
    _decodedFramesTotal = 0;
    _presentedFramesTotal = 0;
    videoWidth = 0;
    videoHeight = 0;
    lastRemoteClipboard = '';
    _lastClipboardText = '';
    _framesRxInWindow = 0;
    _bytesInWindow = 0;
    _droppedInWindow = 0;
    liveRxFps = 0;
    _decoderStallSeconds = 0;
    _decoderRecoveryAttempts = 0;
    if (_decoderRecoveryError != null && statusError == _decoderRecoveryError) {
      statusError = null;
    }
    _decoderRecoveryError = null;
    _decoderFpsRequested = 0;
    _decoderFailures.clear();
    _decoderStableSeconds = 0;
    _slowDecodeSeconds = 0;
    hostConnectedAt = null;
    _lastFrameAt = null;
    _lastHostActivityAt = null;
    liveFps = 0;
    liveRxFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;
    liveLatencyMs = 0;
    _clockOffset.reset();
    droppedFps = 0;
    audioActive = false;
    if (_transportAvailable && myDeviceId != null) {
      connectionState = PcControllerState.readyOnline;
    } else {
      connectionState = PcControllerState.offline;
    }
    notifyListeners();
  }

  Future<void> _closeSocket() async {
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

  Future<void> _stopSocket() async {
    _closeSession(notifyRemote: false, keepLogs: true);
    await _closeSocket();
    connectionState = PcControllerState.offline;
  }

  Future<void> stopController({bool silent = false}) async {
    await _stopSocket();
    if (!silent) {
      addLog('Controller PC arrestato.');
      notifyListeners();
    }
  }

  /// Hook di test: inietta un datagramma come se arrivasse dalla rete.
  @visibleForTesting
  void debugHandleDatagram(Datagram dg) => _handleDatagram(dg);

  /// Hook di test: avvia il decoder nativo (mockato nel test).
  @visibleForTesting
  Future<bool> debugStartSession() => _native.startSession(ffmpegPath: 'mock');

  /// Hook di test: inietta un messaggio applicativo KCP.
  @visibleForTesting
  void debugHandleAppMessage(Uint8List msg) => _handleAppMessage(msg);

  /// Hook di test: true se si attende il prossimo keyframe.
  @visibleForTesting
  bool get debugWaitingForKeyframe => _waitingForKeyframe;

  /// Hook di test: imposta l'attempt_id del prossimo ConnectReq.
  @visibleForTesting
  void debugSetAttempt(int attempt) => _attemptId = attempt;

  /// Hook di test: sostituisce il socket UDP con un trasporto finto in memoria.
  @visibleForTesting
  void debugSetFakeTransport(bool enabled) {
    _fakeTransport = enabled;
    if (enabled) {
      _sendQueue = UdpSendQueue.withSender((data, addr, port) {
        _debugSent.add((
          address: addr,
          port: port,
          data: Uint8List.fromList(data),
        ));
        return data.length;
      }, maxQueued: 32);
    } else {
      _sendQueue?.clear();
      _sendQueue = null;
    }
  }

  /// Hook di test: orologio iniettabile per scadenze e PLI.
  @visibleForTesting
  void debugSetClock(DateTime Function() clock) => _clock = clock;

  /// Hook di test: evita la ricerca di ffmpeg nel PATH.
  @visibleForTesting
  void debugSetFfmpegPath(String? path) => _ffmpegPath = path;

  /// Hook di test: imposta l'IP del server per gli invii finti.
  @visibleForTesting
  void debugSetServer(InternetAddress ip) => _resolvedServerIp = ip;

  /// Hook di test: imposta l'identita' della sessione senza rete.
  @visibleForTesting
  void debugSetIdentity({
    int? myDeviceId,
    int? targetHostId,
    int? activeConvId,
    int? activeSessionId,
    PcControllerState? state,
    int? attemptId,
    bool? useRelay,
  }) {
    if (myDeviceId != null) this.myDeviceId = myDeviceId;
    if (targetHostId != null) this.targetHostId = targetHostId;
    if (activeConvId != null) this.activeConvId = activeConvId;
    if (activeSessionId != null) _activeSessionId = activeSessionId;
    if (state != null) connectionState = state;
    if (attemptId != null) _attemptId = attemptId;
    if (useRelay != null) _useRelay = useRelay;
  }

  @visibleForTesting
  int? get debugActiveSessionId => _activeSessionId;

  @visibleForTesting
  bool get debugUseRelay => _useRelay;

  @visibleForTesting
  int get debugAttemptId => _attemptId;

  @visibleForTesting
  bool get debugHasKcp => _kcp != null;

  @visibleForTesting
  InternetAddress? get debugPeerDirectIp => _peerDirectIp;

  @visibleForTesting
  int? get debugPeerDirectPort => _peerDirectPort;

  @visibleForTesting
  int get debugSentCount => _debugSent.length;

  @visibleForTesting
  void debugClearSent() => _debugSent.clear();

  @visibleForTesting
  ({InternetAddress address, int port, Uint8List data}) debugSentAt(int i) =>
      _debugSent[i];

  @visibleForTesting
  void debugStartRelayRetry(int convId, int sessionId) =>
      _startRelayRetry(convId, sessionId);

  @visibleForTesting
  Future<void> debugRunStatsTick() => _statsTick();

  @visibleForTesting
  bool get debugConnectTimerActive => _connectTimeoutTimer?.isActive ?? false;

  @visibleForTesting
  bool get debugPunchTimerActive => _punchTimer?.isActive ?? false;

  @visibleForTesting
  bool get debugRelayTimerActive => _relayTimer?.isActive ?? false;

  @visibleForTesting
  bool get debugTimersCleared =>
      !debugConnectTimerActive &&
      !(_connectRetryTimer?.isActive ?? false) &&
      !debugPunchTimerActive &&
      !debugRelayTimerActive;

  @visibleForTesting
  void debugSetWaitingForKeyframe(bool value) => _waitingForKeyframe = value;

  @visibleForTesting
  void debugSetKcp(KcpSession? kcp) => _kcp = kcp;

  @visibleForTesting
  KcpSession? get debugKcp => _kcp;

  @visibleForTesting
  void Function(int, int, int, int, int, String)? get debugNativeInputHandler =>
      _native.onInput;

  @visibleForTesting
  VoidCallback? get debugNativeDisconnectHandler =>
      _native.onDisconnectRequested;

  @visibleForTesting
  void debugSetSessionStarted(bool value) => _sessionStarted = value;

  @visibleForTesting
  void debugEstablishSession() => _onSessionEstablished();

  @visibleForTesting
  DateTime? get debugLastReceivedAt => _lastFrameAt;

  @visibleForTesting
  DateTime? get debugLastAcceptedAt => _lastAcceptedAt;

  @visibleForTesting
  DateTime? get debugLastDecodedAt => _lastDecodedAt;

  @visibleForTesting
  DateTime? get debugLastPresentedAt => _lastPresentedAt;

  @visibleForTesting
  int get debugDecodedFrames => _decodedFramesTotal;

  @visibleForTesting
  int get debugPresentedFrames => _presentedFramesTotal;

  @visibleForTesting
  bool get debugNativeRunning => _native.isRunning;

  @visibleForTesting
  bool get debugClipboardTimerActive => _clipboardTimer?.isActive ?? false;

  @visibleForTesting
  DateTime? get debugLastPliAt => _lastPliSentAt;

  @visibleForTesting
  int get debugFramesAccepted => _debugFramesAccepted;

  @visibleForTesting
  int get debugFramesNeedIdr => _debugFramesNeedIdr;

  @visibleForTesting
  int get debugFramesQueueFull => _debugFramesQueueFull;

  @visibleForTesting
  int get debugFramesDecoderInactive => _debugFramesDecoderInactive;

  @visibleForTesting
  int get debugFramesError => _debugFramesError;

  @visibleForTesting
  int get debugFramesRx => _framesRxInWindow;

  @visibleForTesting
  int get debugFramesDropped => _droppedInWindow;

  @visibleForTesting
  int get debugFramesBytes => _bytesInWindow;

  @override
  void dispose() {
    if (!_disposed) {
      _closeSession(notifyRemote: true, keepLogs: true, reason: 'locale');
    }
    _disposed = true;
    _presenceTimer?.cancel();
    presence.dispose();
    try {
      _identityLock?.closeSync();
    } catch (_) {}
    _cancelDisconnectRetries();
    _connectTimeoutTimer?.cancel();
    _connectRetryTimer?.cancel();
    _punchTimer?.cancel();
    _relayTimer?.cancel();
    _clipboardTimer?.cancel();
    _heartbeatTimer?.cancel();
    _statsTimer?.cancel();
    _clearPendingInputs();
    _unbindNativeCallbacks();
    unawaited(_native.stopSession());
    _closeTools();
    _kcp?.dispose();
    _sendQueue?.clear();
    _udpSocket?.close();
    super.dispose();
  }
}
