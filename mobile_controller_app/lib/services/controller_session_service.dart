import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../audio/audio_player.dart';
import '../network/kcp_transport.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../protocol/rv_protocol.dart';
import '../video/video_decoder.dart';
import 'host_storage_service.dart';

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
const String kControllerBuildTag =
    'v2.0.0 (2026-12-15) telefono controller + host universale';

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
  InternetAddress? _peerDirectIp;
  int? _peerDirectPort;
  bool _useRelay = false;
  KcpSession? _kcp;
  /// Vero già dopo il primo _onSessionEstablished della sessione: impedisce
  /// di rifare codec/PLI/reset sequenza se un secondo evento (relay o diretto
  /// tardivo) arriva a sessione già avviata (era un altro motivo di sfarfallio).
  bool _sessionStarted = false;

  int selectedCodec = RvProtocol.codecH264;
  int targetBitrateKbps = 8000;
  int targetFps = 60;
  bool av1Supported = false;

  PointerControlMode pointerMode = PointerControlMode.directTouch;
  int cursorXNorm = 32767;
  int cursorYNorm = 32767;

  // Preferenze del puntatore, salvate nel config del controller.
  double pointerScale = 1.0;
  int pointerColorValue = 0xFFFFFFFF;
  int pointerStyle = 0; // 0 = freccia, 1 = punto
  double trackpadSensitivity = 1.6;
  bool hapticsEnabled = true;

  int _framesInWindow = 0;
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
  bool _decoding = false;
  final List<VideoFramePacket> _decodeQueue = [];
  static const int _maxDecodeQueue = 6;
  /// Ultimo tetto FPS chiesto al PC perché il decoder è in ritardo (0 = nessuno).
  int _decoderFpsRequested = 0;
  /// Livello che ha già causato un overload: non si ritenta nella sessione.
  int _decoderFailedCap = 0;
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
  int _clockOffsetUs = 0;
  int _lastClockReplyMs = 0;

  final List<SavedPcHost> savedHosts = [];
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
    savedHosts
      ..clear()
      ..addAll(cfg.savedHosts);
    pointerScale = cfg.pointerScale;
    pointerColorValue = cfg.pointerColorValue;
    pointerStyle = cfg.pointerStyle;
    trackpadSensitivity = cfg.trackpadSensitivity;
    hapticsEnabled = cfg.hapticsEnabled;

    await videoDecoder.initialize();
    av1Supported = await videoDecoder.isCodecSupported(RvProtocol.codecAv1);
    addLog('Build $kControllerBuildTag');
    addLog(
      'Decoder video inizializzato (textureId=${videoDecoder.textureId ?? "fallback"}, AV1=${av1Supported ? "SI" : "NO"})',
    );
    notifyListeners();
  }

  Future<void> _persistConfig() async {
    final cfg = _config;
    if (cfg == null) return;
    cfg.serverHost = serverHost;
    cfg.serverPort = serverPort;
    cfg.savedHosts
      ..clear()
      ..addAll(savedHosts);
    cfg.pointerScale = pointerScale;
    cfg.pointerColorValue = pointerColorValue;
    cfg.pointerStyle = pointerStyle;
    cfg.trackpadSensitivity = trackpadSensitivity;
    cfg.hapticsEnabled = hapticsEnabled;
    await HostStorageService.save(cfg);
  }

  Future<void> removeSavedHost(int hostId) async {
    savedHosts.removeWhere((h) => h.hostId == hostId);
    await _persistConfig();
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

    statusError =
        'Server Rendez-Vous non raggiungibile. Verifica che rendezvous_server '
        'sia avviato sul PC, che il firewall consenta UDP $port e che il '
        'telefono sia sulla stessa rete Wi-Fi. Poi inserisci l\'IP del PC '
        '(es. 192.168.1.50).';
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
        ok = await completer.future.timeout(const Duration(milliseconds: 900));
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

  /// Se il PC smette di inviare frame per 8 s la sessione è di fatto morta:
  /// meglio dirlo all'utente che mostrare un'immagine congelata.
  void _checkHostAlive() {
    if (activeConvId == null || hostConnectedAt == null) return;
    if (DateTime.now().difference(hostConnectedAt!).inSeconds < 12) return;
    final idle =
        _lastFrameAt == null ||
        DateTime.now().difference(_lastFrameAt!).inSeconds >= 8;
    if (idle) {
      addLog('Nessun frame dal PC da 8 s: chiudo la sessione.');
      disconnectFromHost(notifyRemote: false);
    }
  }

  void _startSessionTimers() {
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
      liveFps = _framesInWindow.toDouble();
      liveRxFps = _framesRxInWindow.toDouble();
      liveDropFps = (_droppedFrameCount - _lastDroppedSnapshot).toDouble();
      _lastDroppedSnapshot = _droppedFrameCount;
      liveBitrateMbps = (_bytesInWindow * 8.0) / 1000000.0;
      liveRttMs = _kcp?.rxSrtt ?? 0;
      final decodedNow = videoDecoder.decodedFrames;
      final decodedDelta = decodedNow - _lastDecodedSnapshot;
      _lastDecodedSnapshot = decodedNow;
      if (hostConnectedAt != null) {
        _updateDecoderCapRecovery(decodedDelta);
      }
      _framesInWindow = 0;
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
        statusError =
            'Registrazione non completata: il server Rendez-Vous '
            '($serverHost:$serverPort) non ha confermato l\'ID del telefono.';
        connectionState = ControllerConnectionState.offline;
        addLog(statusError!);
        notifyListeners();
        return;
      }
    }

    // "Auto": si sceglie il codec più affidabile che il telefono supporta.
    var codec = preferredCodec;
    if (codec == RvProtocol.codecAuto) {
      codec = await videoDecoder.pickBestCodec();
    }

    disconnectFromHost(notifyRemote: isSessionConnected);

    targetHostId = hostId;
    _sessionStarted = false;
    selectedCodec = codec;
    statusError = null;
    connectionState = ControllerConnectionState.connecting;
    _lastFrameSeq = -1;
    await videoDecoder.reset();
    notifyListeners();

    savedHosts.removeWhere((h) => h.hostId == hostId);
    savedHosts.insert(
      0,
      SavedPcHost(
        hostId: hostId,
        label: 'PC ${RvProtocol.formatDeviceId(hostId)}',
        lastPassword: password,
        preferredCodec: codec,
        lastConnected: DateTime.now(),
      ),
    );
    if (savedHosts.length > 8) {
      savedHosts.removeLast();
    }
    await _persistConfig();

    final req = RvProtocol.encodeConnectReq(
      sourceId: myDeviceId!,
      targetId: hostId,
      token16: _deviceToken16,
      passHash32: _hashPassword(password),
    );
    _sendQueue!.send(req, _resolvedServerIp!, serverPort);
    addLog('Invio ConnectReq verso PC ${RvProtocol.formatDeviceId(hostId)}...');

    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = Timer(const Duration(seconds: 8), () {
      if (connectionState == ControllerConnectionState.connecting) {
        statusError =
            'Nessuna risposta dal server Rendez-Vous per il PC target.';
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
    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _kcp?.dispose();
    _kcp = null;
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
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
            statusError =
                'Registrazione rifiutata dal server (status=${ack.status})';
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
          _connectTimeoutTimer?.cancel();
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
          _connectTimeoutTimer?.cancel();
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
              relayData.sourceId == targetHostId) {
            _useRelay = true;
            if (connectionState == ControllerConnectionState.punching ||
                connectionState == ControllerConnectionState.connecting) {
              connectionState = ControllerConnectionState.connectedRelay;
              _onSessionEstablished();
              notifyListeners();
            }
            _kcp?.input(relayData.kcpFrame);
          }
          break;

        case DisconnectNotifyPacket disc:
          // Un notify rimasto in volo da una sessione precedente non deve
          // chiudere l'aggancio in corso.
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == targetHostId &&
              isSessionConnected) {
            addLog(
              'Il PC Host (${RvProtocol.formatDeviceId(disc.sourceId)}) ha chiuso la sessione.',
            );
            disconnectFromHost(notifyRemote: false);
          }
          break;

        case DiscoverAckPacket _:
          break;
      }
      return;
    }

    if (data.length >= KcpSession.overhead && activeConvId != null) {
      final bd = ByteData.sublistView(data);
      final conv = bd.getUint32(0, Endian.little);
      if (conv == activeConvId) {
        // Una volta sul relay non si torna al diretto: il rimbalzo tra i due
        // canali azzerava la sessione e rifaceva codec/PLI (sfarfallio).
        if (!_useRelay) {
          _peerDirectIp = dg.address;
          _peerDirectPort = dg.port;

          final isLan = _isPrivateIp(dg.address.address);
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
        _kcp?.input(data);
      }
    }
  }

  bool _isPrivateIp(String ip) {
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('127.') ||
        ip.startsWith('172.');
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
    // PUNCH duplicato per la sessione già in corso: non ricreare KCP e stato,
    // altrimenti il video si apre e si chiude in continuazione.
    if (punch.convId == activeConvId &&
        punch.peerId == targetHostId &&
        punch.sessionId == _activeSessionId &&
        _kcp != null &&
        (connectionState == ControllerConnectionState.punching ||
            connectionState == ControllerConnectionState.connecting ||
            isSessionConnected)) {
      return;
    }
    // Nuova sessione diversa da quella attiva: chiudere prima la precedente
    // senza inviare notifiche al PC.
    if (_activeSessionId != null && _activeSessionId != punch.sessionId) {
      disconnectFromHost(notifyRemote: false);
    }
    // Nuova sessione (o riaggancio): si azzera lo stato video della vecchia.
    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = null;
    _kcp?.dispose();
    _kcp = null;
    _sessionStarted = false;
    _decodeQueue.clear();
    _lastFrameSeq = -1;
    _waitingForKeyframe = true;
    _lastDroppedSnapshot = _droppedFrameCount;
    hostConnectedAt = null;
    _lastFrameAt = null;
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
      intervalMs: 10,
      fastResend: 2,
      noCwnd: true,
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
        ? 8
        : 22;
    if (peerPublicIsPrivate && isRemoteNetwork) {
      addLog(
        'Il PC non ha un indirizzo pubblico raggiungibile: userò il relay '
        'attraverso il server.',
      );
    }
    _punchTimer?.cancel();
    _punchTimer = Timer.periodic(const Duration(milliseconds: 110), (timer) {
      attempts++;
      if (_udpSocket == null ||
          activeConvId != punch.convId ||
          _activeSessionId != punch.sessionId) {
        timer.cancel();
        return;
      }
      if (isSessionConnected) {
        timer.cancel();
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
        timer.cancel();
        if (myDeviceId != null &&
            targetHostId != null &&
            _resolvedServerIp != null) {
          addLog('NAT simmetrico: attivazione fallback KCP Relay...');
          final req = RvProtocol.encodeRelayOpenReq(
            sourceId: myDeviceId!,
            targetId: targetHostId!,
            convId: punch.convId,
            sessionId: punch.sessionId,
          );
          _sendQueue!.send(req, _resolvedServerIp!, serverPort);
        }
      }
    });

    notifyListeners();
  }

  void _onSessionEstablished() {
    if (_sessionStarted) return;
    _sessionStarted = true;
    hostConnectedAt = DateTime.now();
    _lastFrameAt = DateTime.now();
    _lastFrameSeq = -1;
    _waitingForKeyframe = true;
    _decoderFpsRequested = 0;
    _decoderFailedCap = 0;
    _decoderStableSeconds = 0;
    _lastDecodedSnapshot = videoDecoder.decodedFrames;
    sendStreamCodec(selectedCodec);
    sendStreamBitrate(targetBitrateKbps);
    sendStreamFps(targetFps);
    // Dichiara il supporto FEC: il PC attiva la parità solo quando la rete
    // perde pacchetti, così il video non si ferma per un RTT a ogni perdita.
    _kcp?.send(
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

  void _handleAppMessage(Uint8List msg) {
    if (msg.isEmpty) return;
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
                _clockOffsetUs -
                frame.ptsUs) /
            1000.0;
        if (_clockOffsetUs != 0 && latencyMs > -1000 && latencyMs < 60000) {
          liveLatencyMs = liveLatencyMs == 0
              ? latencyMs
              : liveLatencyMs * 0.85 + latencyMs * 0.15;
        }
        _queueFrameForDecode(frame);
        break;

      case RvProtocol.msgAudioFrame:
        final audio = RvProtocol.parseAudioFrame(msg);
        if (audio != null) {
          audioPlayer.playFrame(audio.payload, audio.ptsUs);
        }
        break;

      case RvProtocol.msgClockSync:
        final hostMs = RvProtocol.parseClockSync(msg);
        if (hostMs != null) {
          // Compensiamo metà RTT: il timestamp è stato preso a metà strada.
          final phoneMs = DateTime.now().millisecondsSinceEpoch;
          final offsetUs = (hostMs - phoneMs + (_kcp?.rxSrtt ?? 0) ~/ 2) * 1000;
          _clockOffsetUs = _clockOffsetUs == 0
              ? offsetUs
              : (_clockOffsetUs * 0.8 + offsetUs * 0.2).round();
          // Risposta di clock sync all'host: fa da keep-alive KCP. Senza,
          // l'host chiude la sessione dopo 8 s senza messaggi dal controller.
          final replyMs = DateTime.now().millisecondsSinceEpoch;
          if (replyMs - _lastClockReplyMs >= 400) {
            _lastClockReplyMs = replyMs;
            _kcp?.send(RvProtocol.encodeClockSync(replyMs));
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

  /// Decodifica in ordine, un frame alla volta, con una coda di 6 a 1080p.
  /// Non si scarta MAI un P-frame in mezzo alla catena: il decoder lo userebbe
  /// come riferimento e mostrerebbe pezzi del frame precedente
  /// (sovrapposizioni). Se la coda è piena il decoder è davvero in ritardo:
  /// si svuota, si aspetta un IDR e si abbassa il tetto FPS.
  void _queueFrameForDecode(VideoFramePacket frame) {
    if (_decodeQueue.length >= _maxDecodeQueue) {
      _decodeQueue.clear();
      _droppedFrameCount++;
      _waitingForKeyframe = true;
      videoDecoder.requestSyncKeyframe();
      // Il decoder non tiene il passo: si chiede al PC meno FPS (la
      // risoluzione non cambia). Senza questo, la coda si riempie di nuovo
      // subito e il video resta a 2-3 fps con IDR continui.
      _requestDecoderFpsForLoad();
      _throttledPli();
      if (!frame.isKeyframe) return;
      _waitingForKeyframe = false;
    }
    _decodeQueue.add(frame);
    if (!_decoding) unawaited(_drainDecodeQueue());
  }

  Future<void> _drainDecodeQueue() async {
    _decoding = true;
    try {
      while (_decodeQueue.isNotEmpty && !_disposed) {
        final frame = _decodeQueue.removeAt(0);
        try {
          final before = videoDecoder.decodedFrames;
          final ok = await videoDecoder.decodeFrame(frame);
          final delta = videoDecoder.decodedFrames - before;
          if (delta > 0) {
            _framesInWindow += delta;
          } else if (!ok && videoDecoder.awaitingKeyframe) {
            _throttledPli();
          }
        } catch (_) {
          // il decoder segnala l'errore e richiede un keyframe
        }
      }
    } finally {
      _decoding = false;
      if (_decodeQueue.isNotEmpty && !_disposed) {
        unawaited(_drainDecodeQueue());
      }
    }
  }

  DateTime _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Il decoder non tiene il passo: si chiede al PC un tetto di FPS più basso
  /// (la risoluzione resta 1920x1080). Si scende di UN solo gradino per
  /// overload: stimare il tetto dagli FPS del momento faceva saltare a 10 fps
  /// per un overflow passeggero all'avvio, e poi ci si restava per sempre.
  void _requestDecoderFpsForLoad() {
    final kcp = _kcp;
    if (kcp == null) return;
    final now = DateTime.now();
    if (now.difference(_lastDecoderBusyAt).inMilliseconds < 1500) return;

    final previous = _decoderFpsRequested;
    final userFps = targetFps > 0 ? targetFps : 60;
    int target;
    if (previous == 0) {
      // Primo overload: si parte da 30 fps (o dal gradino sotto la scelta
      // utente, se l'utente ha già chiesto 30 fps o meno).
      target = userFps > 30 ? 30 : _decoderStepDown(userFps);
      if (target >= userFps) return;
      _decoderFailedCap = userFps;
    } else {
      target = _decoderStepDown(previous);
      if (target >= previous) return;
      _decoderFailedCap = previous;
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

  /// Recupero cauto: dopo 10 s consecutivi senza cali né drop si sale di un
  /// gradino. Un livello che ha già causato overload non si ritenta, quindi
  /// il tetto si assesta sul massimo realmente sostenibile dal decoder.
  void _updateDecoderCapRecovery(int decodedDelta) {
    final cap = _decoderFpsRequested;
    if (cap <= 0 || _waitingForKeyframe) {
      _decoderStableSeconds = 0;
      return;
    }
    if (liveDropFps > 0 || decodedDelta < (cap * 9) ~/ 10) {
      _decoderStableSeconds = 0;
      return;
    }
    _decoderStableSeconds++;
    if (_decoderStableSeconds < 10) return;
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
    if (_decoderFailedCap > 0 && next >= _decoderFailedCap) return;
    _decoderFpsRequested = next;
    _kcp?.send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlDecoderBusy,
        value: next,
      ),
    );
    addLog('Decoder stabile a 1080p: riprovo $next fps');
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
    _kcp?.send(
      RvProtocol.encodeStreamControl(action: RvProtocol.ctrlRequestKeyframePli),
    );
  }

  Future<void> sendStreamCodec(int codec) async {
    if (codec == RvProtocol.codecAuto) {
      codec = await videoDecoder.pickBestCodec();
    }
    selectedCodec = codec;
    videoDecoder.requestSyncKeyframe();
    final action = switch (codec) {
      RvProtocol.codecAv1 => RvProtocol.ctrlSetCodecAv1,
      RvProtocol.codecH264 => RvProtocol.ctrlSetCodecH264,
      RvProtocol.codecH265 => RvProtocol.ctrlSetCodecH265,
      _ => RvProtocol.ctrlSetCodecVp9,
    };
    _kcp?.send(RvProtocol.encodeStreamControl(action: action));
    // Chiedi subito un IDR: se il PC usa già lo stesso codec non riavvia
    // l'encoder, e il telefono aspetterebbe fino al keyframe periodico (2 s).
    _throttledPli();
    notifyListeners();
  }

  void sendStreamBitrate(int kbps) {
    targetBitrateKbps = kbps;
    _kcp?.send(
      RvProtocol.encodeStreamControl(
        action: RvProtocol.ctrlSetTargetBitrateKbps,
        value: kbps,
      ),
    );
    notifyListeners();
  }

  void sendStreamFps(int fps) {
    targetFps = fps;
    // Scelta esplicita dell'utente: il PC toglie il tetto decoder, quindi si
    // riparte con la stima pulita.
    _decoderFpsRequested = 0;
    _decoderFailedCap = 0;
    _decoderStableSeconds = 0;
    _lastDecodedSnapshot = videoDecoder.decodedFrames;
    _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _kcp?.send(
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
    _kcp?.send(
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
    _kcp?.send(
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
    _kcp?.send(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputMouseWheel,
        xNorm: cursorXNorm,
        yNorm: cursorYNorm,
        code: deltaY,
      ),
    );
  }

  void sendVirtualKeyTap(int vkCode, {int modifiers = 0}) {
    _kcp?.send(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputKeyDown,
        code: vkCode,
        modifiers: modifiers,
      ),
    );
    _kcp?.send(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputKeyUp,
        code: vkCode,
        modifiers: modifiers,
      ),
    );
  }

  void sendKeyCombo(List<int> modifierVks, int keyVk) {
    for (final mod in modifierVks) {
      _kcp?.send(
        RvProtocol.encodeInputEvent(kind: RvProtocol.inputKeyDown, code: mod),
      );
    }
    sendVirtualKeyTap(keyVk);
    for (final mod in modifierVks.reversed) {
      _kcp?.send(
        RvProtocol.encodeInputEvent(kind: RvProtocol.inputKeyUp, code: mod),
      );
    }
  }

  void sendTextUtf8(String text) {
    if (text.isEmpty) return;
    _kcp?.send(
      RvProtocol.encodeInputEvent(
        kind: RvProtocol.inputTextUtf8,
        textUtf8: text,
      ),
    );
  }

  Future<void> pushLocalClipboardToHost() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text ?? '';
    if (text.isNotEmpty) {
      lastRemoteClipboard = text;
      _kcp?.send(RvProtocol.encodeClipboardSync(text));
      addLog('Appunti inviati al PC (${text.length} caratteri)');
    }
  }

  void disconnectFromHost({bool notifyRemote = true}) {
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
    unawaited(audioPlayer.stop());
    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;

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

    _kcp?.dispose();
    _kcp = null;
    _sessionStarted = false;
    _decodeQueue.clear();
    _waitingForKeyframe = true;
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    liveFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;

    if (_udpSocket != null && myDeviceId != null) {
      connectionState = ControllerConnectionState.readyOnline;
    } else {
      connectionState = ControllerConnectionState.offline;
    }
    notifyListeners();
  }

  Future<void> _stopSocket() async {
    disconnectFromHost(notifyRemote: false);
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
    _stopSocket();
    audioPlayer.stop();
    videoDecoder.dispose();
    super.dispose();
  }
}
