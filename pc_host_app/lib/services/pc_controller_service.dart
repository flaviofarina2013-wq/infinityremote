import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../native/native_host_bridge.dart';
import '../native/pc_controller_bridge.dart';
import '../network/kcp_transport.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../protocol/rv_protocol.dart';
import 'diag_log.dart';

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
  InternetAddress? _peerDirectIp;
  int? _peerDirectPort;
  bool _useRelay = false;
  bool _sessionStarted = false;
  KcpSession? _kcp;

  int selectedCodec = RvProtocol.codecAuto;
  int targetBitrateKbps = 8000;
  int targetFps = 30;

  String? _ffmpegPath;
  String get ffmpegPath => _ffmpegPath ?? '';
  String get encoderLabel =>
      _ffmpegPath == null ? 'FFmpeg non trovato' : 'FFmpeg H.264/HEVC/VP9/AV1';

  /// Testo del badge di stato mostrato nella barra in alto della finestra
  /// video (stesse etichette della pagina del controller).
  String get stateBadgeLabel {
    switch (connectionState) {
      case PcControllerState.offline:
        return 'OFFLINE';
      case PcControllerState.registering:
        return 'REGISTRAZIONE...';
      case PcControllerState.readyOnline:
        return 'ONLINE · PRONTO';
      case PcControllerState.connecting:
        return 'CONNESSIONE...';
      case PcControllerState.punching:
        return 'APERTURA NAT...';
      case PcControllerState.connectedP2pLan:
        return 'P2P DIRETTO · LAN';
      case PcControllerState.connectedP2pWan:
        return 'P2P DIRETTO · WAN';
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
      codec: _codecLabel(_effectiveCodec()),
      level: stateBadgeLevel,
      fps: liveFps,
      rttMs: liveRttMs,
      bitrateMbps: liveBitrateMbps,
      latencyMs: liveLatencyMs,
      droppedFps: droppedFps,
      targetFps: targetFps,
      targetKbps: targetBitrateKbps,
    );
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
  int _lastDecodedSnapshot = 0;
  // Controllo del carico sul decoder (come RustDesk): se il decoder nativo
  // non decodifica tutti i frame ricevuti si chiede all'host un tetto FPS più
  // basso, poi si riprova a salire quando è stabile.
  int _decoderFpsRequested = 0;
  int _decoderFailedCap = 0;
  int _decoderStableSeconds = 0;
  int _slowDecodeSeconds = 0;
  DateTime _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const List<int> _decoderFpsSteps = [10, 12, 15, 20, 24, 30, 40, 45, 60];

  bool _waitingForKeyframe = true;
  DateTime _lastPliSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? hostConnectedAt;
  DateTime? _lastFrameAt;
  int _clockOffsetUs = 0;
  int _lastClockReplyMs = 0;
  String lastRemoteClipboard = '';
  String _lastClipboardText = '';

  final List<String> logs = [];
  bool _disposed = false;

  PcControllerService() {
    _loadOrCreateToken();
    _native.onInput = _onNativeInput;
    _native.onDisconnectRequested = _onNativeDisconnectRequested;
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

  void _loadOrCreateToken() {
    try {
      final appData =
          Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
      final dir = Directory('$appData\\RemoteControlHost');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      // Token separato dal PC Host: così lo stesso PC può essere host e
      // controller nello stesso momento (due finestre) senza avere lo stesso ID.
      final tokenFile = File('${dir.path}\\device_token_controller.hex');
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
    addLog('Build PC Controller v1.3.0 (2026-12-15)');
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
      final bundled = File('${File(Platform.resolvedExecutable).parent.path}\\ffmpeg.exe');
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
  Future<bool> registerWithServer({
    required String host,
    required int port,
  }) async {
    await _stopSocket();
    serverHost = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    serverPort = port;
    statusError = null;
    connectionState = PcControllerState.registering;
    notifyListeners();

    final InternetAddress resolved;
    try {
      final addrs = await InternetAddress.lookup(
        serverHost,
        type: InternetAddressType.IPv4,
      );
      if (addrs.isEmpty) {
        statusError = 'Impossibile risolvere il server $serverHost.';
        connectionState = PcControllerState.offline;
        addLog(statusError!);
        notifyListeners();
        return false;
      }
      resolved = addrs.first;
    } catch (e) {
      statusError = 'Errore DNS server ($serverHost): $e';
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
        ok = await completer.future.timeout(const Duration(milliseconds: 900));
        break;
      } on TimeoutException {
        addLog('Nessuna RegisterAck da $serverHost:$serverPort (tentativo $attempt)');
      }
    }
    _registerAckCompleter = null;
    if (!ok) {
      await _closeSocket();
      statusError =
          'Server Rendez-Vous non raggiungibile su $serverHost:$serverPort. '
          'Controlla che rendezvous_server sia avviato e il firewall UDP.';
      connectionState = PcControllerState.offline;
      addLog(statusError!);
      notifyListeners();
      return false;
    }
    _startSessionTimers();
    notifyListeners();
    return true;
  }

  void _startSessionTimers() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (_udpSocket == null || _resolvedServerIp == null) return;
      final stalePong =
          _lastPongAt == null ||
          DateTime.now().difference(_lastPongAt!).inSeconds > 45;
      if (myDeviceId != null) {
        // Keep-alive SEMPRE, anche se il pong tarda: prima si smetteva di
        // mandarlo e il server ci dava per offline a metà sessione.
        final ping = RvProtocol.encodeHeartbeatPing(
          deviceId: myDeviceId!,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        );
        _sendQueue?.send(ping, _resolvedServerIp!, serverPort);
        if (stalePong) unawaited(_sendRegisterReq());
      } else {
        unawaited(_sendRegisterReq());
      }
    });

    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final kcp = _kcp;
      liveRxFps = _framesRxInWindow.toDouble();
      droppedFps = _droppedInWindow.toDouble();
      liveBitrateMbps = (_bytesInWindow * 8.0) / 1000000.0;
      liveRttMs = kcp?.rttMs ?? 0;
      _framesRxInWindow = 0;
      _droppedInWindow = 0;
      _bytesInWindow = 0;
      if (isSessionConnected && _sessionStarted) {
        final stats = await _native.getStats();
        final delta = stats.decodedFrames - _lastDecodedSnapshot;
        _lastDecodedSnapshot = stats.decodedFrames;
        final decodedDelta = delta < 0 ? 0 : delta;
        liveFps = decodedDelta.toDouble();
        if (_native.isRunning && !stats.active && !_waitingForKeyframe) {
          // Decoder nativo fermo (ffmpeg uscito): aspetta un keyframe e
          // chiedilo all'host invece di restare su un frame fermo.
          _waitingForKeyframe = true;
          _throttledPli();
        }
        _updateDecoderCapRecovery(decodedDelta);
        _maybeRequestDecoderCap(decodedDelta);
        videoWidth = stats.width > 0 ? stats.width : videoWidth;
        videoHeight = stats.height > 0 ? stats.height : videoHeight;
        audioActive = stats.audio && !audioMuted;
        _checkHostAlive();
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
      notifyListeners();
    });
  }

  void _checkHostAlive() {
    if (activeConvId == null || hostConnectedAt == null) return;
    if (connectionState == PcControllerState.punching ||
        connectionState == PcControllerState.connecting) {
      return;
    }
    final elapsed = DateTime.now().difference(hostConnectedAt!);
    if (elapsed.inSeconds < 20) return;
    final idleFor = _lastFrameAt == null
        ? elapsed.inSeconds
        : DateTime.now().difference(_lastFrameAt!).inSeconds;
    if (idleFor < 12) return;
    // Il video è fermo (schermata statica o encoder in stallo): chiedi un
    // keyframe invece di chiudere subito la sessione.
    _throttledPli();
    // Il primo keyframe può arrivare in ritardo su reti lente o via relay.
    final limit = _waitingForKeyframe ? 45 : 30;
    if (idleFor < limit) return;
    addLog(
      'Nessun frame dal dispositivo remoto da ${idleFor}s: chiudo la sessione.',
    );
    disconnectFromHost(notifyRemote: false);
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

    if (_udpSocket == null || _resolvedServerIp == null || myDeviceId == null) {
      final ok = await registerWithServer(host: serverHost, port: serverPort);
      if (!ok) return;
      for (int i = 0; i < 12 && myDeviceId == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      if (myDeviceId == null) {
        statusError = 'Registrazione non completata.';
        addLog(statusError!);
        return;
      }
    }

    _closeSession(notifyRemote: false, keepLogs: true);
    targetHostId = hostId;
    statusError = null;
    connectionState = PcControllerState.connecting;
    _frameSeq = -1;
    notifyListeners();

    final req = RvProtocol.encodeConnectReq(
      sourceId: myDeviceId!,
      targetId: hostId,
      token16: _deviceToken16,
      passHash32: _hashPassword(password),
    );
    _sendQueue?.send(req, _resolvedServerIp!, serverPort);
    addLog('Invio ConnectReq verso ${RvProtocol.formatDeviceId(hostId)}...');

    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = Timer(const Duration(seconds: 8), () {
      if (connectionState == PcControllerState.connecting) {
        statusError = 'Nessuna risposta dal server per il dispositivo target.';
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
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _kcp?.dispose();
    _kcp = null;
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    _sessionStarted = false;
    _remoteOnSamePc = false;
  }

  void _handleDatagram(Datagram dg) {
    final data = dg.data;
    if (RvProtocol.isRvPacket(data)) {
      final parsed = RvProtocol.parse(data);
      if (parsed == null) return;
      switch (parsed) {
        case RegisterAckPacket ack:
          if (ack.status == 0) {
            myDeviceId = ack.assignedId;
            _lastPongAt = DateTime.now();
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
            statusError = 'Registrazione rifiutata (status=${ack.status}).';
            addLog(statusError!);
            if (!(_registerAckCompleter?.isCompleted ?? true)) {
              _registerAckCompleter?.complete(false);
            }
          }
          break;

        case HeartbeatPongPacket pong:
          _lastPongAt = DateTime.now();
          onlinePeersCount = pong.onlinePeers;
          notifyListeners();
          break;

        case ConnectErrPacket err:
          _connectTimeoutTimer?.cancel();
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
          _connectTimeoutTimer?.cancel();
          _onPunchInit(punch);
          break;

        case RelayOpenAckPacket relayAck:
          if (relayAck.status == 0 &&
              relayAck.sessionId != 0 &&
              relayAck.sessionId == _activeSessionId &&
              relayAck.peerId == targetHostId) {
            _useRelay = true;
            if (!isSessionConnected) {
              connectionState = PcControllerState.connectedRelay;
              _onSessionEstablished();
            } else if (connectionState != PcControllerState.connectedRelay) {
              connectionState = PcControllerState.connectedRelay;
              addLog('Canale KCP commutato su Relay.');
            }
            notifyListeners();
          }
          break;

        case RelayKcpDataPacket relayData:
          if (relayData.sessionId != 0 &&
              relayData.sessionId == _activeSessionId &&
              relayData.sourceId == targetHostId) {
            _useRelay = true;
            if (connectionState == PcControllerState.punching ||
                connectionState == PcControllerState.connecting) {
              connectionState = PcControllerState.connectedRelay;
              _onSessionEstablished();
              notifyListeners();
            }
            _kcp?.input(relayData.kcpFrame);
          }
          break;

        case DisconnectNotifyPacket disc:
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == targetHostId &&
              isSessionConnected) {
            addLog(
              'Il dispositivo ${RvProtocol.formatDeviceId(disc.sourceId)} ha chiuso la sessione.',
            );
            disconnectFromHost(notifyRemote: false);
          }
          // Se non siamo ancora collegati è un notify rimasto in volo da una
          // sessione precedente: ignorarlo, altrimenti si chiude a metà
          // dell'aggancio.
          break;

        case DiscoverAckPacket _:
          break;
      }
      return;
    }

    if (data.length >= KcpSession.headerSize && activeConvId != null) {
      final bd = ByteData.sublistView(data);
      final conv = bd.getUint32(0, Endian.little);
      if (conv == activeConvId) {
        // Dopo che il relay è attivo si resta sul relay: tornare al diretto
        // a ogni datagramma faceva rimbalzare i due lati tra i due canali.
        if (!_useRelay) {
          _peerDirectIp = dg.address;
          _peerDirectPort = dg.port;
          _remoteOnSamePc = _isLocalAddress(dg.address.address);
          final isLan = _isPrivateIp(dg.address.address);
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
        }
        _kcp?.input(data);
      }
    }
  }

  static String _describeConnectError(int code) {
    switch (code) {
      case 1:
        return 'Il dispositivo target risulta offline o non registrato.';
      case 2:
        return 'Password errata per questo dispositivo.';
      case 3:
        return 'Sessione non autorizzata: rieffettua la registrazione.';
      case 4:
        return 'Impossibile connettersi al proprio stesso ID.';
      case 5:
        return 'Dispositivo o app non aggiornati: aggiorna PC Host e controller all\'ultima versione.';
      default:
        return 'Errore di connessione (codice $code).';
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
    _relayTimer = Timer.periodic(const Duration(milliseconds: 300), (timer) {
      if (_udpSocket == null ||
          activeConvId != convId ||
          _activeSessionId != sessionId ||
          isSessionConnected) {
        timer.cancel();
        _relayTimer = null;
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
    });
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
    // PUNCH duplicato per la sessione già in corso: non azzerare KCP e stato,
    // altrimenti il video si apre e si chiude in continuazione.
    if (punch.convId == activeConvId &&
        punch.peerId == targetHostId &&
        punch.sessionId == _activeSessionId &&
        _kcp != null &&
        (connectionState == PcControllerState.punching ||
            isSessionConnected)) {
      return;
    }
    // Nuova sessione diversa da quella attiva: chiudere prima la precedente.
    if (_activeSessionId != null && _activeSessionId != punch.sessionId) {
      _closeSession(notifyRemote: false, keepLogs: true);
    }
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

    _kcp?.dispose();
    _kcp = KcpSession(
      convId: punch.convId,
      outputCallback: _sendKcpDatagram,
      onMessageReceived: _handleAppMessage,
      mtu: 1200,
      intervalMs: 5,
      fastResend: 2,
      noCwnd: true,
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
        (peerPublicIsPrivate && isRemoteNetwork && !isMeshVpnAddress(punch.peerPublicIp.address))
        ? 6
        : 10;
    if (peerPublicIsPrivate &&
        isRemoteNetwork &&
        !isMeshVpnAddress(punch.peerPublicIp.address)) {
      addLog('Target senza indirizzo pubblico raggiungibile: uso il relay.');
    }

    int attempts = 0;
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
        timer.cancel();
        _startRelayRetry(punch.convId, punch.sessionId);
      }
    });
    notifyListeners();
  }

  void _sendKcpDatagram(Uint8List datagram) {
    if (_udpSocket == null) return;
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
    _kcp?.send(RvProtocol.encodeStreamControl(action: action, value: value));
  }

  void _onSessionEstablished() {
    if (_sessionStarted) return;
    _sessionStarted = true;
    hostConnectedAt = DateTime.now();
    _lastFrameAt = DateTime.now();
    _frameSeq = -1;
    _waitingForKeyframe = true;
    _lastDecodedSnapshot = 0;
    _decoderFpsRequested = 0;
    _decoderFailedCap = 0;
    _decoderStableSeconds = 0;
    _slowDecodeSeconds = 0;
    _lastDecoderBusyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastPliSentAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastClockReplyMs = 0;

    final codec = _effectiveCodec();
    final action = switch (codec) {
      RvProtocol.codecAv1 => RvProtocol.ctrlSetCodecAv1,
      RvProtocol.codecH264 => RvProtocol.ctrlSetCodecH264,
      RvProtocol.codecH265 => RvProtocol.ctrlSetCodecH265,
      _ => RvProtocol.ctrlSetCodecVp9,
    };
    _sendStreamControl(action);
    _sendStreamControl(RvProtocol.ctrlSetTargetBitrateKbps, targetBitrateKbps);
    _sendStreamControl(RvProtocol.ctrlSetTargetFps, targetFps);
    // Questo controller sa ricostruire i pacchetti persi con la parità FEC.
    _sendStreamControl(RvProtocol.ctrlSetFecGroup, 8);
    requestKeyframePli();
    addLog('Sessione stabilita: codec ${_codecLabel(codec)} richiesto, video in arrivo');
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

  Future<void> _startNativeAndClipboard() async {
    _ffmpegPath ??= await _findFfmpeg();
    final ok = await _native.startSession(ffmpegPath: _ffmpegPath ?? '');
    if (!ok) {
      addLog('Finestra video nativa non avviata (FFmpeg mancante?).');
    } else {
      addLog('Finestra video avviata. Premi Ctrl+Alt+Q per chiudere la sessione.');
    }
    _lastClipboardText = await _clipboard.getClipboard();
    _clipboardTimer?.cancel();
    _clipboardTimer = Timer.periodic(const Duration(milliseconds: 900), (
      _,
    ) async {
      if (_kcp == null) return;
      final current = await _clipboard.getClipboard();
      if (current.isNotEmpty && current != _lastClipboardText) {
        _lastClipboardText = current;
        _kcp?.send(RvProtocol.encodeClipboardSync(current));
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
        DateTime.now().difference(connectedAt).inSeconds < 4) {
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
    final now = DateTime.now();
    if (now.difference(_lastDecoderBusyAt).inMilliseconds < 1500) return;
    final previous = _decoderFpsRequested;
    final userFps = targetFps > 0 ? targetFps : 30;
    int target;
    if (previous == 0) {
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

  /// Recupero cauto: dopo 10 s consecutivi senza cali né drop si sale di un
  /// gradino. Un livello che ha già causato overload non si ritenta.
  void _updateDecoderCapRecovery(int decodedDelta) {
    final cap = _decoderFpsRequested;
    if (cap <= 0 || _waitingForKeyframe) {
      _decoderStableSeconds = 0;
      return;
    }
    if (droppedFps > 0 || decodedDelta < (cap * 9) ~/ 10) {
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
    final userFps = targetFps > 0 ? targetFps : 30;
    if (next == 0 || next > userFps) next = userFps;
    if (next <= cap) return;
    if (_decoderFailedCap > 0 && next >= _decoderFailedCap) return;
    _decoderFpsRequested = next;
    _sendStreamControl(RvProtocol.ctrlDecoderBusy, next);
    addLog('Decoder stabile a 1080p: riprovo $next fps');
  }

  void _throttledPli() {
    final now = DateTime.now();
    if (now.difference(_lastPliSentAt).inMilliseconds >= 300) {
      _lastPliSentAt = now;
      requestKeyframePli();
    }
  }

  void _handleAppMessage(Uint8List msg) {
    if (msg.isEmpty) return;
    switch (msg[0]) {
      case RvProtocol.msgVideoFrame:
        final frame = RvProtocol.parseVideoFrame(msg);
        if (frame == null) return;
        _framesRxInWindow++;
        _bytesInWindow += msg.length;
        _lastFrameAt = DateTime.now();
        if (_frameSeq >= 0 && frame.frameSeq <= _frameSeq) return;
        if (_frameSeq >= 0 && frame.frameSeq > _frameSeq + 1) {
          final missing = frame.frameSeq - _frameSeq - 1;
          _droppedInWindow += missing;
          _waitingForKeyframe = true;
          if (!frame.isKeyframe) _throttledPli();
        }
        _frameSeq = frame.frameSeq;
        if (_waitingForKeyframe) {
          if (!frame.isKeyframe) {
            _droppedInWindow++;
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
        _native.pushVideoFrame(
          bytes: frame.payload,
          codec: frame.codec,
          keyframe: frame.isKeyframe,
          width: frame.width,
          height: frame.height,
          ptsUs: frame.ptsUs,
        );
        break;

      case RvProtocol.msgAudioFrame:
        final audio = RvProtocol.parseAudioFrame(msg);
        if (audio != null && !audioMuted) {
          _native.pushAudioFrame(audio.payload);
        }
        break;

      case RvProtocol.msgClockSync:
        final hostMs = RvProtocol.parseClockSync(msg);
        if (hostMs != null) {
          final pcMs = DateTime.now().millisecondsSinceEpoch;
          final offsetUs = (hostMs - pcMs + (_kcp?.rttMs ?? 0) ~/ 2) * 1000;
          _clockOffsetUs = _clockOffsetUs == 0
              ? offsetUs
              : (_clockOffsetUs * 0.8 + offsetUs * 0.2).round();
          // Risposta di clock sync all'host: fa anche da keep-alive KCP, così
          // l'host sa che il controller è vivo (e chiude in 8 s se sparisce).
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
          _lastClipboardText = text;
          unawaited(_clipboard.setClipboard(text));
          addLog('Appunti ricevuti dal dispositivo remoto (${text.length} caratteri)');
        }
        break;
    }
  }

  void _onNativeInput(
    int kind,
    int xNorm,
    int yNorm,
    int code,
    int modifiers,
    String text,
  ) {
    final kcp = _kcp;
    if (kcp == null) return;
    kcp.send(
      RvProtocol.encodeInputEvent(
        kind: kind,
        xNorm: xNorm,
        yNorm: yNorm,
        code: code,
        modifiers: modifiers,
        textUtf8: kind == RvProtocol.inputTextUtf8 ? text : null,
      ),
    );
  }

  void _onNativeDisconnectRequested() {
    if (isSessionConnected) {
      addLog('Ctrl+Alt+Q: chiusura sessione richiesta.');
      disconnectFromHost(notifyRemote: true);
    }
  }

  void disconnectFromHost({bool notifyRemote = true}) {
    _closeSession(notifyRemote: notifyRemote, keepLogs: false);
  }

  void _closeSession({required bool notifyRemote, bool keepLogs = false}) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession = targetHostId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == PcControllerState.connecting ||
        connectionState == PcControllerState.punching ||
        connectionState == PcControllerState.connectedP2pLan ||
        connectionState == PcControllerState.connectedP2pWan ||
        connectionState == PcControllerState.connectedRelay;
    if (!hadSession) return;
    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _clipboardTimer?.cancel();
    _clipboardTimer = null;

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
      _sendQueue?.send(disc, _resolvedServerIp!, serverPort);
    }

    unawaited(_native.stopSession());
    _kcp?.dispose();
    _kcp = null;
    if (activeConvId != null && !keepLogs) {
      addLog('Sessione terminata.');
    }
    targetHostId = null;
    activeConvId = null;
    _activeSessionId = null;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    _sessionStarted = false;
    _remoteOnSamePc = false;
    _waitingForKeyframe = true;
    _decoderFpsRequested = 0;
    _decoderFailedCap = 0;
    _decoderStableSeconds = 0;
    _slowDecodeSeconds = 0;
    hostConnectedAt = null;
    _lastFrameAt = null;
    liveFps = 0;
    liveRxFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;
    liveLatencyMs = 0;
    droppedFps = 0;
    audioActive = false;
    if (_udpSocket != null && myDeviceId != null) {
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

  @override
  void dispose() {
    _disposed = true;
    _connectTimeoutTimer?.cancel();
    _punchTimer?.cancel();
    _relayTimer?.cancel();
    _clipboardTimer?.cancel();
    _heartbeatTimer?.cancel();
    _statsTimer?.cancel();
    unawaited(_native.stopSession());
    _kcp?.dispose();
    _sendQueue?.clear();
    _udpSocket?.close();
    super.dispose();
  }
}
