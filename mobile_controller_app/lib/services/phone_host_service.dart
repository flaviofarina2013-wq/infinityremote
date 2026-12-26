import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../network/host_kcp_transport.dart';
import '../network/peer_paths.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../session/remote_tools.dart';
import '../session/session_link.dart';
import 'host_storage_service.dart';
import 'phone_host_bridge.dart';
import 'phone_tools.dart';

enum PhoneHostState {
  offline,
  registering,
  readyOnline,
  punching,
  connectedP2pLan,
  connectedP2pWan,
  connectedRelay,
}

/// Tag build mostrato nei log dell'host telefono.
const String kPhoneHostBuildTag =
    'v2.4.0 (2026-12-26) host telefono H.264 cifrato';

/// Telefono come dispositivo controllato: registrazione Rendez-Vous come host
/// (devicePhoneHost), KCP con pacing/FEC, invio dei frame H.264 prodotti
/// dall'encoder nativo e inoltro di tocchi/swipe/testo al servizio di
/// accessibilità.
class PhoneHostService extends ChangeNotifier {
  final PhoneHostBridge _bridge = PhoneHostBridge();

  RawDatagramSocket? _udpSocket;
  UdpSendQueue? _sendQueue;
  StreamSubscription<RawSocketEvent>? _socketSub;
  StreamSubscription<PhoneHostEvent>? _eventSub;
  Timer? _heartbeatTimer;
  Timer? _statsTimer;
  Timer? _punchTimer;
  Completer<bool>? _registerAckCompleter;

  Uint8List _deviceToken16 = Uint8List(16);
  String serverHost = '127.0.0.1';
  int serverPort = 21116;
  InternetAddress? _resolvedServerIp;
  String _password = '';

  int? myDeviceId;
  String myPublicEndpoint = '-';
  String myLanIp = '0.0.0.0';
  int onlinePeersCount = 0;
  DateTime? _lastPongAt;
  DateTime? sessionConnectedAt;

  PhoneHostState state = PhoneHostState.offline;
  String? statusError;
  int? remotePeerId;
  int? activeConvId;
  int? _activeSessionId;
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
  HostKcpSession? _kcp;
  bool _sessionEstablished = false;

  /// Canale cifrato della sessione.
  SessionLink? _link;
  SessionLink? get link => _link;

  /// Chat e file; null con un controller che non li conosce.
  RemoteTools? tools;
  HostPermissions permissions = HostPermissions();

  /// Chiede conferma: vero = connessione, falso = invio di file, null = nulla.
  bool? pendingApproval;
  Completer<bool>? _approval;
  Timer? _approvalTimer;
  bool _sessionAllowed = true;
  bool _toolsAllowed = false;
  DateTime? _toolsRefusedAt;

  Future<void> _loadPermissions() async {
    try {
      final file = await HostStorageService.file('permessi_host.json');
      if (await file.exists()) {
        permissions = HostPermissions.fromJson(
          jsonDecode(await file.readAsString()),
        );
      }
    } catch (_) {}
  }

  Future<void> setPermissions(void Function(HostPermissions p) change) async {
    change(permissions);
    unawaited(_sendInfo());
    notifyListeners();
    try {
      final file = await HostStorageService.file('permessi_host.json');
      await file.writeAsString(jsonEncode(permissions.toJson()));
    } catch (_) {}
  }

  void _openLink(PunchInitPacket punch) {
    _sessionAllowed = !permissions.askEveryTime;
    _toolsAllowed = false;
    _toolsRefusedAt = null;
    late final SessionLink link;
    bool current() => !_disposed && _link == link && _kcp != null;
    link = SessionLink(
      isHost: true,
      convId: punch.convId,
      sessionId: punch.sessionId,
      password: _password.trim(),
      sendMain: (message) => current() && _kcp!.send(message),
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
          files: const PhoneFiles(),
          permissions: () => permissions,
          authorizeFiles: ({String? offer}) async =>
              permissions.files && await _trusted(),
        );
        opened.addListener(() {
          if (tools == opened) notifyListeners();
        });
        if (_sessionAllowed) unawaited(_sendInfo());
        notifyListeners();
      },
      onError: (reason) {
        if (!current()) return;
        addLog('Sessione chiusa: verifica della cifratura fallita ($reason).');
        _closePeerSession(notifyRemote: true);
      },
    )..mainQueueDelayMs = () => _kcp?.standingDelayMs ?? 0;
    _link = link;
  }

  Future<void> _sendInfo() async {
    final current = tools;
    if (current == null || !_sessionAllowed) return;
    final name = await PhoneTools.deviceName();
    if (_disposed || current != tools) return;
    current.sendInfo(
      RemoteInfo(
        name: name,
        os: 'Android',
        version: '2.4.0',
        permissions: HostPermissions(files: permissions.files, commands: false),
      ),
    );
  }

  Future<bool> _trusted() async {
    // La password da sola non basta finché manca la conferma.
    if (!_sessionAllowed) return false;
    if (_link?.verified == true || _toolsAllowed) return true;
    // Appena detto di no: la stessa domanda non torna subito.
    final refused = _toolsRefusedAt;
    if (refused != null && DateTime.now().difference(refused).inSeconds < 10) {
      return false;
    }
    final session = _activeSessionId;
    final first = _approval == null;
    if (first) tools?.sendToolsWaiting(true);
    final ok = await _ask(wholeSession: false);
    if (session != _activeSessionId || _kcp == null) return false;
    if (ok) _toolsAllowed = true;
    if (first) {
      if (!ok) _toolsRefusedAt = DateTime.now();
      tools?.sendToolsWaiting(false);
    }
    return ok;
  }

  Future<bool> _ask({required bool wholeSession}) {
    final waiting = _approval;
    if (waiting != null) return waiting.future;
    final approval = _approval = Completer<bool>();
    pendingApproval = wholeSession;
    _approvalTimer = Timer(
      Duration(seconds: wholeSession ? 60 : 40),
      () => answerApproval(false),
    );
    notifyListeners();
    return approval.future;
  }

  void answerApproval(bool accepted) {
    final approval = _approval;
    _approval = null;
    pendingApproval = null;
    _approvalTimer?.cancel();
    _approvalTimer = null;
    approval?.complete(accepted);
    notifyListeners();
  }

  Future<void> _askForSession() async {
    if (_approval != null) return;
    final session = _activeSessionId;
    tools?.sendWaiting(true);
    final ok = await _ask(wholeSession: true);
    if (_disposed || session != _activeSessionId || _kcp == null) return;
    if (!ok) {
      addLog('Connessione rifiutata da questo telefono.');
      _closePeerSession(notifyRemote: true);
      return;
    }
    _sessionAllowed = true;
    _toolsAllowed = true;
    tools?.sendWaiting(false);
    unawaited(_sendInfo());
    _startStreaming();
  }

  void _closeTools() {
    if (_approval != null) answerApproval(false);
    tools?.dispose();
    tools = null;
    _link?.dispose();
    _link = null;
    _sessionAllowed = true;
    _toolsAllowed = false;
    _toolsRefusedAt = null;
  }

  /// Manda un messaggio dell'app, cifrato se il canale lo è.
  bool _sendApp(
    HostKcpSession kcp,
    Uint8List message, {
    bool keyframe = false,
    bool fec = false,
  }) {
    final link = _link;
    if (link == null || !link.secure) {
      return kcp.send(message, keyframe: keyframe, fec: fec);
    }
    final sent = kcp.send(link.seal(message), keyframe: keyframe, fec: fec);
    if (sent) link.sealedSent();
    return sent;
  }

  void _startStreaming() {
    if (!capturing || !_sessionEstablished || !_sessionAllowed) return;
    unawaited(_bridge.setBitrate(targetBitrateKbps));
    unawaited(_bridge.setStreaming(true));
    _requestKeyframe(force: true);
  }

  bool capturing = false;
  bool accessibilityEnabled = false;

  int targetBitrateKbps = 3000;
  int targetFps = 30;
  int selectedCodec = RvProtocol.codecH264;

  int _frameSeq = 0;
  int _framesSentInWindow = 0;
  int _bytesSentInWindow = 0;
  double liveFps = 0.0;
  double liveBitrateMbps = 0.0;
  int liveRttMs = 0;
  int _keyframeCount = 0;
  int _videoWidth = 0;
  int _videoHeight = 0;

  bool _peerSupportsFec = false;
  int _fecGroup = 0;
  int _lastPktCount = 0;
  int _lastRtxCount = 0;
  DateTime _lastLossAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastKeyframeRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _dropUntilKeyframe = false;
  int? _lastAckUna;
  DateTime _lastAckAt = DateTime.now();
  DateTime _lastPeerKcpAt = DateTime.now();
  DateTime _keyframeBudgetUntil = DateTime.fromMillisecondsSinceEpoch(0);
  int _keyframeAllowanceBytes = 0;
  DateTime _lastInputBlockedLogAt = DateTime.fromMillisecondsSinceEpoch(0);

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

  String get formattedPeerId => remotePeerId != null
      ? RvProtocol.formatDeviceId(remotePeerId!)
      : '--- --- ---';

  bool get isSessionConnected =>
      state == PhoneHostState.connectedP2pLan ||
      state == PhoneHostState.connectedP2pWan ||
      state == PhoneHostState.connectedRelay;

  bool get isRegistered => myDeviceId != null && _udpSocket != null;

  void addLog(String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    debugPrint('[HOST-PHONE $ts] $message');
    logs.insert(0, '[$ts] $message');
    if (logs.length > 80) logs.removeLast();
    notifyListeners();
  }

  Future<void> initialize() async {
    final cfg = await HostStorageService.load();
    _deviceToken16 = cfg.deviceToken16;
    serverHost = cfg.serverHost;
    serverPort = cfg.serverPort;
    await _loadPermissions();
    _eventSub ??= _bridge.events.listen(_onNativeEvent);
    addLog('Build $kPhoneHostBuildTag');
    capturing = await _bridge.isCapturing();
    accessibilityEnabled = await _bridge.isAccessibilityEnabled();
    notifyListeners();
  }

  Uint8List _hashPassword(String password) {
    if (password.trim().isEmpty) return Uint8List(32);
    final digest = sha256.convert(utf8.encode(password.trim()));
    return Uint8List.fromList(digest.bytes);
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

  // ---------------------------------------------------------------------------
  // Registrazione come host (telefono)
  // ---------------------------------------------------------------------------

  void _sendRegisterReq() {
    final socket = _udpSocket;
    final server = _resolvedServerIp;
    if (socket == null || server == null) return;
    final pkt = RvProtocol.encodeRegisterReq(
      token16: _deviceToken16,
      deviceType: RvProtocol.devicePhoneHost,
      lanIp: myLanIp,
      lanPort: socket.port,
      passHash32: _hashPassword(_password),
    );
    _sendQueue?.send(pkt, server, serverPort);
  }

  Future<bool> startHost({
    required String host,
    required int port,
    required String password,
  }) async {
    _closePeerSession(notifyRemote: false);
    await _closeNetwork(keepLogs: true);
    _password = password;
    serverHost = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    serverPort = port > 0 ? port : 21116;
    statusError = null;
    state = PhoneHostState.registering;
    notifyListeners();

    final InternetAddress resolved;
    try {
      final addrs = await InternetAddress.lookup(
        serverHost,
        type: InternetAddressType.IPv4,
      );
      if (addrs.isEmpty) throw Exception('nessun IPv4');
      resolved = addrs.first;
    } catch (e) {
      statusError = tr('Impossibile risolvere il server {server}.', {
        'server': serverHost,
      });
      state = PhoneHostState.offline;
      addLog(statusError!);
      notifyListeners();
      return false;
    }

    final lanAddr = await _detectLocalLanIp();
    myLanIp = lanAddr.address;
    _resolvedServerIp = resolved.isLoopback && lanAddr.address != '127.0.0.1'
        ? lanAddr
        : resolved;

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
      'Registrazione host telefono su ${_resolvedServerIp?.address ?? serverHost}:$serverPort '
      '(socket UDP ${socket.port}, LAN $myLanIp)',
    );

    final completer = Completer<bool>();
    _registerAckCompleter = completer;
    var ok = false;
    var attempt = 0;
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (DateTime.now().isBefore(deadline) && identical(_udpSocket, socket)) {
      attempt++;
      _sendRegisterReq();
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
    _registerAckCompleter = null;
    if (!ok) {
      await _closeNetwork(keepLogs: true);
      // Un rifiuto esplicito del server ha già il suo messaggio.
      statusError ??= tr(
        'Server Rendez-Vous non raggiungibile su {server}. Controlla che rendezvous_server sia avviato e il firewall UDP.',
        {'server': '$serverHost:$serverPort'},
      );
      state = PhoneHostState.offline;
      addLog(statusError!);
      notifyListeners();
      return false;
    }
    _startTimers();
    notifyListeners();
    return true;
  }

  void _startTimers() {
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
        _sendRegisterReq();
      }
    });

    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      liveFps = _framesSentInWindow.toDouble();
      liveBitrateMbps = (_bytesSentInWindow * 8.0) / 1000000.0;
      liveRttMs = _kcp?.rttMs ?? 0;
      _framesSentInWindow = 0;
      _bytesSentInWindow = 0;
      if (_kcp != null && _sessionEstablished) {
        _updateAdaptiveFec();
        _checkPeerAlive();
        _sendClockSync();
        debugPrint(
          '[HOST-PHONE STATS] fps=${liveFps.toStringAsFixed(0)} '
          'bitrate=${liveBitrateMbps.toStringAsFixed(2)}Mbps '
          'video=${_videoWidth}x$_videoHeight rtt=${liveRttMs}ms '
          'keys=$_keyframeCount q=${_kcp!.pendingSendSegments} '
          'rtx=${_kcp!.packetsRetransmitted}',
        );
      }
      notifyListeners();
    });
  }

  // ---------------------------------------------------------------------------
  // Rendez-Vous / KCP
  // ---------------------------------------------------------------------------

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
            myPublicEndpoint = '${ack.publicIp}:${ack.publicPort}';
            final resolved = _resolvedServerIp;
            if (resolved != null && dg.address.address != resolved.address) {
              _resolvedServerIp = dg.address;
              serverHost = dg.address.address;
            }
            if (state == PhoneHostState.registering ||
                state == PhoneHostState.offline) {
              state = PhoneHostState.readyOnline;
            }
            addLog(
              'Host telefono registrato! ID: $formattedMyId | Pubblico: $myPublicEndpoint',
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
            addLog(statusError!);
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

        case PunchInitPacket punch:
          _onPunchInit(punch);
          break;

        case RelayOpenAckPacket relayAck:
          // Solo durante l'aggancio: un ack tardivo non deve spostare sul
          // relay una sessione P2P già attiva.
          if (relayAck.status == 0 &&
              relayAck.sessionId != 0 &&
              relayAck.sessionId == _activeSessionId &&
              relayAck.peerId == remotePeerId &&
              state == PhoneHostState.punching) {
            _useRelay = true;
            state = PhoneHostState.connectedRelay;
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
              relayData.sourceId == remotePeerId) {
            _lastPeerKcpAt = DateTime.now();
            _useRelay = true;
            if (state == PhoneHostState.punching) {
              state = PhoneHostState.connectedRelay;
              _onSessionEstablished();
              notifyListeners();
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
              disc.sourceId == remotePeerId &&
              _kcp != null &&
              state != PhoneHostState.punching) {
            addLog(
              'Il controller ${RvProtocol.formatDeviceId(disc.sourceId)} ha chiuso la sessione.',
            );
            _closePeerSession(notifyRemote: false);
          }
          break;

        case ConnectErrPacket _:
        case PresenceAckPacket _:
        case DiscoverAckPacket _:
          break;
      }
      return;
    }

    if (data.length >= HostKcpSession.headerSize && activeConvId != null) {
      final bd = ByteData.sublistView(data);
      final conv = bd.getUint32(0, Endian.little);
      if (conv == activeConvId ||
          (_link != null && conv == SessionLink.bulkConv(activeConvId!))) {
        // Se il relay è attivo non si torna al diretto: il cambio continuo
        // tra i due canali faceva perdere pacchetti e riavviava lo stream.
        if (_useRelay) return;
        if (!_acceptPeerAddress(dg)) return;
        _lastPeerKcpAt = DateTime.now();
        final isLan = _isPrivateIp(_peerDirectIp!.address);
        final targetState = isLan
            ? PhoneHostState.connectedP2pLan
            : PhoneHostState.connectedP2pWan;
        if (state != targetState) {
          state = targetState;
          addLog(
            'Tunnel KCP P2P diretto (${isLan ? "LAN" : "WAN Hole-Punch"}) con ${dg.address.address}:${dg.port}',
          );
          _onSessionEstablished();
          notifyListeners();
        }
        if (_link?.handleDatagram(data) != true) _kcp?.input(data);
      }
    }
  }

  bool _isPrivateIp(String ip) {
    if (ip.startsWith('100.')) {
      final second = int.tryParse(ip.split('.').elementAt(1)) ?? 0;
      if (second >= 64 && second <= 127) return true;
    }
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('127.') ||
        ip.startsWith('172.');
  }

  void _onPunchInit(PunchInitPacket punch) {
    // Controller v0x01: nessuna identita' di sessione. Il server gli risponde
    // con UpdateRequired; qui non si apre nulla senza sessionId.
    if (punch.sessionId == 0) {
      addLog(
        'Controller non aggiornato (protocollo v0x01): aggiorna l\'app controller.',
      );
      return;
    }
    // PUNCH ripetuto per la stessa sessione: non chiudere e ricreare il
    // tunnel, altrimenti il video si apre e si chiude in continuazione.
    if (punch.convId == activeConvId &&
        punch.peerId == remotePeerId &&
        punch.sessionId == _activeSessionId &&
        _kcp != null &&
        state != PhoneHostState.offline) {
      return;
    }
    // Nuova sessione diversa da quella attiva: chiudere prima la precedente
    // senza inviare notifiche al controller.
    if (_activeSessionId != null && _activeSessionId != punch.sessionId) {
      _closePeerSession(notifyRemote: false);
    } else if (_kcp != null) {
      _closePeerSession(notifyRemote: false);
    }
    remotePeerId = punch.peerId;
    activeConvId = punch.convId;
    _activeSessionId = punch.sessionId;
    _useRelay = false;
    _sessionEstablished = false;
    _dropUntilKeyframe = false;
    _frameSeq = 0;
    _keyframeCount = 0;
    _peerSupportsFec = false;
    _fecGroup = 0;
    _lastPktCount = 0;
    _lastRtxCount = 0;
    state = PhoneHostState.punching;
    addLog(
      'Richiesta connessione da ${RvProtocol.formatDeviceId(punch.peerId)} | ConvID=${punch.convId} | SessionId=${punch.sessionId}',
    );

    _kcp = HostKcpSession(
      convId: punch.convId,
      outputCallback: _sendKcpDatagram,
      onMessageReceived: _handleAppMessage,
      mtu: 1200,
      intervalMs: 5,
      fastResend: 2,
      noCwnd: true,
    );
    _openLink(punch);
    _applySendBudget();
    _applyFec();
    _lastAckUna = null;
    _lastAckAt = DateTime.now();
    _lastPeerKcpAt = DateTime.now();
    _keyframeAllowanceBytes = 0;
    _keyframeBudgetUntil = DateTime.fromMillisecondsSinceEpoch(0);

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
    _punchTimer?.cancel();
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
      final probe = ByteData(HostKcpSession.headerSize);
      probe.setUint32(0, punch.convId, Endian.little);
      probe.setUint8(4, HostKcpSession.cmdWask);
      probe.setUint16(6, 512, Endian.little);
      final bytes = probe.buffer.asUint8List();
      if (peerLan != null) {
        _sendQueue?.send(bytes, peerLan, punch.peerLanPort);
      }
      if (peerWan != null) {
        _sendQueue?.send(bytes, peerWan, punch.peerPublicPort);
      }
      // Dopo 800 ms si chiede il relay, e di nuovo ogni 250 ms: un pacchetto
      // perso lasciava la connessione ferma per sempre.
      if (attempts >= 16 && (attempts - 16) % 5 == 0) {
        if (attempts > 136) {
          timer?.cancel();
          addLog('Relay non disponibile: sessione annullata.');
          _closePeerSession(notifyRemote: true);
          return;
        }
        if (myDeviceId != null &&
            remotePeerId != null &&
            _resolvedServerIp != null) {
          if (attempts == 16) {
            addLog('NAT simmetrico: passaggio automatico a KCP Relay...');
          }
          final req = RvProtocol.encodeRelayOpenReq(
            sourceId: myDeviceId!,
            targetId: remotePeerId!,
            convId: punch.convId,
            sessionId: punch.sessionId,
          );
          _sendQueue?.send(req, _resolvedServerIp!, serverPort);
        }
      }
    }

    punchTick(null);
    _punchTimer = Timer.periodic(const Duration(milliseconds: 50), punchTick);
    notifyListeners();
  }

  void _applySendBudget() {
    final kcp = _kcp;
    if (kcp == null) return;
    final bps = targetBitrateKbps * 1000;
    kcp.setSendBudget(bps);
    // Tetto duro di sicurezza (1 s di video), come l'host PC.
    kcp.maxQueuedBytes = (bps / 8 * 1.0).round();
  }

  /// Byte che possono stare in coda senza costruire ritardo percepibile:
  /// ~250 ms di video più mezzo bandwidth-delay product, più la tolleranza
  /// keyframe per ~1,2 s (stessa politica dell'host PC).
  int get _inFlightBudgetBytes {
    final bytesPerSecond = (targetBitrateKbps * 1000) / 8.0;
    final rttMs = (_kcp?.rttMs ?? 40).clamp(5, 400);
    final bdpBytes = bytesPerSecond * rttMs / 1000.0;
    var budget = bytesPerSecond * 0.25 + bdpBytes * 0.5;
    if (DateTime.now().isBefore(_keyframeBudgetUntil)) {
      budget += _keyframeAllowanceBytes;
    }
    return budget.round().clamp(24000, 1600000);
  }

  void _applyFec() {
    _kcp?.fecGroupSize = _peerSupportsFec ? _fecGroup : 0;
  }

  void _updateAdaptiveFec() {
    final kcp = _kcp;
    if (kcp == null || !_peerSupportsFec) return;
    final now = DateTime.now();
    final dPkt = kcp.packetsSent - _lastPktCount;
    final dRtx = kcp.lossResends - _lastRtxCount;
    _lastPktCount = kcp.packetsSent;
    _lastRtxCount = kcp.lossResends;
    // Con un RTT breve rispedire costa pochi ms: la parità, che occupa sempre
    // banda, serve solo se le perdite sono tante o la rete è lontana.
    final worthIt =
        dRtx > 0 && dPkt > 0 && (kcp.rttMs >= 25 || dRtx * 100 > dPkt * 4);
    if (worthIt) _lastLossAt = now;
    var next = _fecGroup;
    if (worthIt) {
      next = dRtx * 100 > dPkt * 4 ? 4 : 8;
    } else if (now.difference(_lastLossAt).inSeconds >= 12) {
      next = 0;
    }
    if (next != _fecGroup) {
      _fecGroup = next;
      _applyFec();
      addLog(
        next == 0
            ? 'FEC disattivata: rete stabile'
            : 'FEC attiva (gruppo $next)',
      );
    }
  }

  void _sendKcpDatagram(Uint8List datagram) {
    if (_udpSocket == null) return;
    if (!_useRelay && _peerDirectIp != null && _peerDirectPort != null) {
      _sendQueue?.send(datagram, _peerDirectIp!, _peerDirectPort!);
    } else if (_useRelay &&
        myDeviceId != null &&
        remotePeerId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _resolvedServerIp != null) {
      final wrapped = RvProtocol.encodeRelayKcpData(
        sourceId: myDeviceId!,
        targetId: remotePeerId!,
        sessionId: _activeSessionId!,
        kcpFrame: datagram,
      );
      _sendQueue?.send(wrapped, _resolvedServerIp!, serverPort);
    }
  }

  void _onSessionEstablished() {
    if (_sessionEstablished) return;
    _sessionEstablished = true;
    sessionConnectedAt = DateTime.now();
    _lastPeerKcpAt = DateTime.now();
    addLog(
      'Sessione stabilita con ${RvProtocol.formatDeviceId(remotePeerId ?? 0)}: avvio video H.264',
    );
    _sendClockSync();
    if (capturing) {
      _startStreaming();
    } else {
      addLog(
        'ATTENZIONE: condivisione schermo non attiva. Attiva "Condividi schermo" per inviare il video.',
      );
    }
    notifyListeners();
  }

  void _sendClockSync() {
    final kcp = _kcp;
    if (kcp == null) return;
    _sendApp(
      kcp,
      RvProtocol.encodeClockSync(DateTime.now().millisecondsSinceEpoch),
    );
  }

  void _checkPeerAlive() {
    final kcp = _kcp;
    if (kcp == null) {
      _lastAckUna = null;
      return;
    }
    // Liveness vera: il controller risponde al clock sync. Se non arriva più
    // nulla chiudiamo invece di restare "collegati" a inviare nel vuoto.
    final silent = DateTime.now().difference(_lastPeerKcpAt).inSeconds;
    if (silent >= 8) {
      addLog('Controller non risponde da ${silent}s: chiudo la sessione.');
      _lastAckUna = null;
      _closePeerSession(notifyRemote: false);
      return;
    }
    final una = kcp.sendUna;
    if (_lastAckUna != una) {
      _lastAckUna = una;
      _lastAckAt = DateTime.now();
      return;
    }
    final stuck = kcp.pendingSendSegments > 0;
    final elapsed = DateTime.now().difference(_lastAckAt);
    // Finestra remota a 0 = il controller sta decodificando: non è morto.
    final peerBusy = kcp.remoteWindow == 0;
    if (stuck && !peerBusy && elapsed.inSeconds >= 25) {
      addLog(
        'Controller non risponde da ${elapsed.inSeconds}s: chiudo la sessione.',
      );
      _lastAckUna = null;
      _closePeerSession(notifyRemote: false);
    }
  }

  void _requestKeyframe({bool force = false}) {
    if (_kcp == null) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastKeyframeRequestAt).inMilliseconds < 250) {
      return;
    }
    _lastKeyframeRequestAt = now;
    unawaited(_bridge.requestKeyframe());
  }

  // ---------------------------------------------------------------------------
  // Messaggi applicativi dal controller
  // ---------------------------------------------------------------------------

  void _handleAppMessage(Uint8List raw) {
    if (raw.isEmpty) return;
    _lastPeerKcpAt = DateTime.now();
    final link = _link;
    final msg = link == null ? raw : link.open(raw);
    if (msg == null || msg.isEmpty) return;
    if (link != null && !link.secure && permissions.encryptedOnly) {
      addLog(
        'Controller senza cifratura rifiutato (impostazione di sicurezza).',
      );
      _closePeerSession(notifyRemote: true);
      return;
    }
    if (!_sessionAllowed) unawaited(_askForSession());
    final bd = ByteData.sublistView(msg);
    switch (msg[0]) {
      case RvProtocol.msgInputEvent:
        if (msg.length < 11 || !_sessionAllowed) return;
        if (!accessibilityEnabled) {
          final now = DateTime.now();
          if (now.difference(_lastInputBlockedLogAt).inSeconds >= 5) {
            _lastInputBlockedLogAt = now;
            addLog(
              'Input dal controller ignorato: servizio di accessibilità non attivo.',
            );
          }
          return;
        }
        final kind = bd.getUint8(1);
        final xNorm = bd.getUint16(2, Endian.big);
        final yNorm = bd.getUint16(4, Endian.big);
        final code = bd.getInt32(6, Endian.big);
        final modifiers = bd.getUint8(10);
        var text = '';
        if (kind == RvProtocol.inputTextUtf8 && msg.length >= 13) {
          final len = bd.getUint16(11, Endian.big);
          if (13 + len <= msg.length) {
            text = utf8.decode(msg.sublist(13, 13 + len), allowMalformed: true);
          }
        }
        unawaited(
          _bridge.sendInput(
            kind: kind,
            xNorm: xNorm,
            yNorm: yNorm,
            code: code,
            modifiers: modifiers,
            text: text,
          ),
        );
        break;

      case RvProtocol.msgStreamControl:
        if (msg.length < 6) return;
        final action = bd.getUint8(1);
        final value = bd.getInt32(2, Endian.big);
        switch (action) {
          case RvProtocol.ctrlRequestKeyframePli:
            _requestKeyframe(force: true);
            break;
          case RvProtocol.ctrlSetCodecH264:
          case RvProtocol.ctrlSetTargetBitrateKbps:
            if (action == RvProtocol.ctrlSetTargetBitrateKbps) {
              if (value >= 300 && value <= 20000) {
                targetBitrateKbps = value.clamp(500, 6000);
                _applySendBudget();
                unawaited(_bridge.setBitrate(targetBitrateKbps));
                addLog('Bitrate video impostato a $targetBitrateKbps kbps');
              }
            } else {
              selectedCodec = RvProtocol.codecH264;
            }
            break;
          case RvProtocol.ctrlSetCodecVp9:
          case RvProtocol.ctrlSetCodecAv1:
          case RvProtocol.ctrlSetCodecH265:
            addLog(
              'Codec richiesto non supportato dal telefono host: resta H.264.',
            );
            break;
          case RvProtocol.ctrlSetTargetFps:
            if (value >= 5 && value <= 60) {
              targetFps = value.clamp(10, 60);
            }
            break;
          case RvProtocol.ctrlSetFecGroup:
            if (value >= 0 && value <= 16) {
              _peerSupportsFec = value >= 2;
              _fecGroup = 0;
              _applyFec();
              addLog(
                _peerSupportsFec
                    ? 'Il controller supporta il recupero FEC (gruppo $value)'
                    : 'Il controller non supporta il recupero FEC',
              );
            }
            break;
          case RvProtocol.ctrlDecoderBusy:
            break;
        }
        break;

      case RvProtocol.msgClipboardSync:
        final text = RvProtocol.parseClipboardSync(msg);
        if (text != null && text.isNotEmpty && _sessionAllowed) {
          unawaited(_bridge.setClipboard(text));
          addLog('Appunti ricevuti dal controller (${text.length} caratteri)');
        }
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Video dal telefono
  // ---------------------------------------------------------------------------

  void _onNativeEvent(PhoneHostEvent event) {
    switch (event.type) {
      case 'frame':
        final frame = event.frame;
        if (frame != null) _handleVideoFrame(frame);
        break;
      case 'state':
        final wasCapturing = capturing;
        capturing = event.capturing;
        if (capturing != wasCapturing) {
          addLog(
            capturing
                ? 'Condivisione schermo attiva.'
                : 'Condivisione schermo terminata.',
          );
        }
        _startStreaming();
        notifyListeners();
        break;
      case 'error':
        addLog('Cattura schermo: ${event.message ?? "errore"}');
        capturing = false;
        notifyListeners();
        break;
    }
  }

  void _handleVideoFrame(PhoneHostFrame frame) {
    final kcp = _kcp;
    if (kcp == null || !_sessionEstablished || !_sessionAllowed) return;
    _videoWidth = frame.width;
    _videoHeight = frame.height;
    final seq = _frameSeq++;
    if (_dropUntilKeyframe && !frame.keyframe) {
      _requestKeyframe();
      return;
    }
    if (!frame.keyframe && kcp.pendingSendBytes > _inFlightBudgetBytes) {
      _dropUntilKeyframe = true;
      _requestKeyframe();
      return;
    }
    final ptsUs = frame.ptsUs > 0
        ? frame.ptsUs
        : DateTime.now().microsecondsSinceEpoch;
    final appMsg = RvProtocol.encodeVideoFrame(
      codec: RvProtocol.codecH264,
      isKeyframe: frame.keyframe,
      width: frame.width,
      height: frame.height,
      frameSeq: seq,
      ptsUs: ptsUs,
      payload: frame.bytes,
    );
    if (_sendApp(kcp, appMsg, keyframe: frame.keyframe, fec: true)) {
      if (frame.keyframe) {
        _dropUntilKeyframe = false;
        // Tolleranza keyframe nel QoS: senza, i P-frame subito dopo l'IDR
        // verrebbero scartati e ripartirebbe una tempesta di nuovi IDR.
        _keyframeAllowanceBytes = appMsg.length;
        _keyframeBudgetUntil = DateTime.now().add(
          const Duration(milliseconds: 1200),
        );
        _keyframeCount++;
        debugPrint(
          '[HOST-PHONE] keyframe seq=$seq ${frame.width}x${frame.height} '
          '${(frame.bytes.length / 1024)}KB (${appMsg.length} B totali)',
        );
      }
      _framesSentInWindow++;
      _bytesSentInWindow += appMsg.length;
    } else {
      debugPrint(
        '[HOST-PHONE] invio rifiutato: seq=$seq key=${frame.keyframe} '
        'size=${appMsg.length} q=${kcp.pendingSendBytes}',
      );
      _dropUntilKeyframe = true;
      _requestKeyframe(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Cattura schermo / accessibilità / chiusura
  // ---------------------------------------------------------------------------

  Future<bool> enableScreenCapture() async {
    try {
      final ok = await _bridge.requestCapture();
      capturing = ok && await _waitCaptureStarted();
      if (capturing) {
        addLog('Condivisione schermo attiva.');
        _startStreaming();
      }
      notifyListeners();
      return capturing;
    } on PlatformException catch (e) {
      if (e.code == 'CONSENT_DENIED') {
        addLog('Permesso di condivisione schermo negato.');
      } else {
        addLog('Cattura schermo non avviata: ${e.message ?? e.code}');
      }
      capturing = false;
      notifyListeners();
      return false;
    } catch (e) {
      addLog('Cattura schermo non avviata: $e');
      return false;
    }
  }

  /// Il servizio di cattura parte poco dopo il consenso: controllando subito lo
  /// stato risultava spento anche quando stava per trasmettere.
  Future<bool> _waitCaptureStarted() async {
    for (var i = 0; i < 40; i++) {
      if (await _bridge.isCapturing()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return false;
  }

  Future<void> disableScreenCapture() async {
    await _bridge.stopCapture();
    capturing = false;
    unawaited(_bridge.setStreaming(false));
    notifyListeners();
  }

  Future<void> openAccessibilitySettings() async {
    await _bridge.openAccessibilitySettings();
  }

  Future<void> refreshPermissions() async {
    try {
      final cap = await _bridge.isCapturing();
      final acc = await _bridge.isAccessibilityEnabled();
      var changed = false;
      if (cap != capturing) {
        capturing = cap;
        changed = true;
        _startStreaming();
      }
      if (acc != accessibilityEnabled) {
        accessibilityEnabled = acc;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (_) {}
  }

  void disconnectActiveController() {
    _closePeerSession(notifyRemote: true);
  }

  void _closePeerSession({required bool notifyRemote}) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession =
        remotePeerId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        state == PhoneHostState.punching ||
        state == PhoneHostState.connectedP2pLan ||
        state == PhoneHostState.connectedP2pWan ||
        state == PhoneHostState.connectedRelay;
    if (!hadSession) return;
    _punchTimer?.cancel();
    _punchTimer = null;
    unawaited(_bridge.setStreaming(false));
    if (notifyRemote &&
        myDeviceId != null &&
        remotePeerId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _udpSocket != null &&
        _resolvedServerIp != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: myDeviceId!,
        targetId: remotePeerId!,
        sessionId: _activeSessionId!,
      );
      _sendQueue?.send(disc, _resolvedServerIp!, serverPort);
    }
    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    _lastAckUna = null;
    _lastAckAt = DateTime.now();
    _lastPeerKcpAt = DateTime.now();
    _keyframeAllowanceBytes = 0;
    _keyframeBudgetUntil = DateTime.fromMillisecondsSinceEpoch(0);
    remotePeerId = null;
    activeConvId = null;
    _activeSessionId = null;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    _sessionEstablished = false;
    _dropUntilKeyframe = false;
    _peerSupportsFec = false;
    _fecGroup = 0;
    liveFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;
    if (_udpSocket != null && myDeviceId != null) {
      state = PhoneHostState.readyOnline;
    } else if (_udpSocket == null) {
      state = PhoneHostState.offline;
    }
    notifyListeners();
  }

  Future<void> _closeNetwork({bool keepLogs = false}) async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _punchTimer?.cancel();
    _punchTimer = null;
    await _socketSub?.cancel();
    _socketSub = null;
    _sendQueue?.clear();
    _sendQueue = null;
    _udpSocket?.close();
    _udpSocket = null;
    _closeTools();
    _kcp?.dispose();
    _kcp = null;
    myDeviceId = null;
    myPublicEndpoint = '-';
    _lastPongAt = null;
    _resolvedServerIp = null;
    state = PhoneHostState.offline;
    if (!keepLogs) notifyListeners();
  }

  Future<void> stopHost({bool silent = false}) async {
    _closePeerSession(notifyRemote: true);
    await _closeNetwork(keepLogs: true);
    unawaited(_bridge.setStreaming(false));
    try {
      await _bridge.stopCapture();
    } catch (_) {}
    capturing = false;
    if (!silent) {
      addLog('Host telefono arrestato.');
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _closePeerSession(notifyRemote: true);
    unawaited(_closeNetwork());
    unawaited(_eventSub?.cancel());
    unawaited(_bridge.setStreaming(false));
    unawaited(_bridge.stopCapture());
    super.dispose();
  }
}
