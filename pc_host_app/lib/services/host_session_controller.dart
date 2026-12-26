import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../audio/native_audio_pipeline.dart';
import '../native/native_host_bridge.dart';
import '../native/system_tools.dart';
import '../network/kcp_transport.dart';
import '../network/peer_paths.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../session/file_transfer.dart';
import '../session/remote_tools.dart';
import '../session/session_link.dart';
import '../session/totp.dart';
import '../session/whiteboard.dart';
import '../video/native_video_pipeline.dart';
import '../video/video_encoder.dart';
import 'access_log.dart';
import 'device_rules.dart';
import 'diag_log.dart';
import 'host_ui_prefs.dart';
import 'session_lifecycle.dart';

enum HostConnectionState {
  offline,
  registering,
  readyOnline,
  punching,
  connectedP2pLan,
  connectedP2pWan,
  connectedRelay,
}

/// Domanda in attesa di risposta da chi è davanti a questo PC.
class HostApproval {
  HostApproval({required this.peerId, required this.wholeSession});

  final int peerId;

  /// Vero se riguarda la connessione, falso se riguarda file e comandi.
  final bool wholeSession;
  final Completer<bool> _answer = Completer<bool>();
}

class HostSessionController extends ChangeNotifier {
  final NativeHostBridge _bridge = NativeHostBridge();
  late final RealtimeVideoEncoder _encoder;
  late final NativeVideoPipeline _nativeVideo;
  late final NativeAudioPipeline _nativeAudio;

  RawDatagramSocket? _udpSocket;
  bool _fakeTransport = false;
  DateTime Function() _clock = DateTime.now;
  final List<({InternetAddress address, int port, Uint8List data})> _debugSent =
      [];
  int _debugRestarts = 0;
  String? _ffmpegPathOverride;
  Timer? _readyFallbackTimer;
  bool get _transportAvailable => _udpSocket != null || _fakeTransport;
  UdpSendQueue? _sendQueue;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _registerRetryTimer;
  Timer? _heartbeatTimer;
  Timer? _punchTimer;
  Timer? _relayTimer;
  Timer? _captureTimer;
  Timer? _clipboardTimer;
  Timer? _statsTimer;
  Timer? _queueReportTimer;
  Timer? _meshIpTimer;

  /// Ultimo pacchetto KCP ricevuto dal controller: se non arriva nulla per
  /// 8 s il controller è sparito (chiuso o rete caduta) e la sessione va
  /// chiusa, anche se un DisconnectNotify è andato perso.
  late DateTime _lastPeerKcpAt = _clock();
  int _zeroFpsSeconds = 0;

  late Uint8List _deviceToken16;
  String serverHost = '127.0.0.1';
  int serverPort = 21116;
  InternetAddress? _resolvedServerIp;

  int? myDeviceId;
  String myPublicEndpoint = '-';
  String myLanIp = '0.0.0.0';

  /// Indirizzo della VPN mesh (Tailscale) da usare da fuori casa, vuoto se
  /// non è attiva.
  String myRemoteIp = '';
  String sessionPassword = '';
  int onlinePeersCount = 0;
  DateTime? _lastPongAt;

  HostConnectionState connectionState = HostConnectionState.offline;
  int? remotePeerId;
  int? activeConvId;

  /// Identita' della sessione corrente (protocollo v0x02): distingue una
  /// sessione nuova dalla precedente sulla stessa coppia di dispositivi.
  int? _activeSessionId;
  int _activeAttemptId = 0;
  String? _lastCloseReason;
  Timer? _disconnectRetryTimer;
  int _disconnectRetryRemaining = 0;
  int _sessionGen = 0;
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
  bool _streaming = false;

  /// Canale cifrato della sessione, null finché non ce n'è una.
  SessionLink? _link;
  SessionLink? get link => _link;

  /// Chat, file e comandi; null con un controller che non li conosce.
  RemoteTools? tools;
  HostPermissions permissions = HostPermissions.fromJson(
    HostUiPrefs.read('permissions'),
  );
  final AccessLog accessLog = AccessLog(HostUiPrefs.sibling('accessi.json'));
  AccessEntry? _access;
  HostApproval? pendingApproval;

  /// Chi non può collegarsi, o chi è l'unico a poterlo fare.
  final DeviceRules rules = DeviceRules.load();

  /// Verifica in due passaggi: la chiave sta protetta nelle preferenze.
  final TotpGuard _codeGuard = TotpGuard();
  Completer<bool>? _codeWait;
  bool _askingSession = false;

  /// Toglie l'immagine dal desktop durante la sessione: meno banda.
  bool plainDesktop = HostUiPrefs.read('plain_desktop') == true;
  DateTime _lastActivityAt = DateTime.now();

  /// Una sessione vera è finita (per cambiare la password).
  VoidCallback? onSessionEnded;
  Timer? _endedTimer;
  Timer? _approvalTimer;

  /// Video e input permessi: falso mentre si aspetta la conferma.
  bool _sessionAllowed = true;

  /// File e comandi permessi anche se la password non ha confermato chi è.
  bool _toolsAllowed = false;
  DateTime? _toolsRefusedAt;

  /// Schermo mostrato, vuoto = principale.
  String _monitor = '';
  bool _screenHidden = false;
  bool _inputBlocked = false;

  bool get _transmitAllowed =>
      _sessionAllowed && (!_encryptedOnly || _link == null || _link!.secure);

  /// Il codice si può chiedere solo a una versione che cifra.
  bool get _encryptedOnly => permissions.encryptedOnly || permissions.twoStep;

  /// Generazione della sessione video: un avvio asincrono partito per una
  /// sessione vecchia non deve riattivare la pipeline in una sessione nuova
  /// (o dopo la chiusura).
  int _streamGen = 0;

  int selectedCodec = RvProtocol.codecH264;
  int targetBitrateKbps = 4000;

  /// Risoluzione massima del flusso (adattata dal controller o dalla rete).
  int streamMaxWidth = 1920;
  int streamMaxHeight = 1080;
  bool _streamAudio = true;

  /// Bitrate che il pacer deve usare: segue quello effettivo dell'encoder
  /// (che il controllo di congestione può abbassare), non il target utente.
  int _pacerBitrateKbps = 0;
  int targetFps = 60;
  bool allowRemoteInput = true;
  bool syncClipboard = true;

  int _frameSeq = 0;
  int _keyframeRequests = 0;
  int _framesEncodedInWindow = 0;
  int _bytesSentInWindow = 0;
  double liveFps = 0.0;
  double liveBitrateMbps = 0.0;
  int liveRttMs = 0;
  int droppedFps = 0;
  double _encodeLatencyMs = 0.0;
  double get encodeLatencyMs => _encodeLatencyMs;
  double captureMsAvg = 0.0;
  String captureBackend = 'DXGI';

  String _lastClipboardText = '';

  /// Ultima richiesta di IDR inviata all'encoder: le PLI possono arrivare più
  /// volte al secondo e ogni richiesta riavvia l'encoder.
  DateTime _lastIdrRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Vero dopo che un P-frame è stato scartato: finché non arriva un IDR i
  /// frame successivi non sono decodificabili (dipendono da quello perso) e
  /// vanno solo sprecati. Stessa politica di Moonlight: "Waiting for IDR
  /// frame".
  bool _dropUntilKeyframe = false;

  /// Il telefono sa ricostruire i pacchetti persi con la parità FEC.
  bool _peerSupportsFec = false;
  int _fecGroup = 0;

  /// Tetto FPS chiesto dal telefono quando il suo decoder è lento.
  int _decoderFpsCap = 0;
  int _lastRtxCount = 0;
  int _lastPktCount = 0;
  DateTime _lastLossAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Tolleranza per il keyframe appena accettato dal trasporto: a 1080p un
  /// IDR pesa più di 250 ms di video e non deve far scartare i P-frame.
  DateTime _keyframeBudgetUntil = DateTime.fromMillisecondsSinceEpoch(0);
  int _keyframeAllowanceBytes = 0;
  bool _captureRunning = false;
  int _captureGeneration = 0;
  bool _usingNativeVideo = false;

  /// Pipeline video avviata durante l'aggancio, non ancora in trasmissione.
  Future<bool>? _prewarm;
  (int codec, int width, int height)? _prewarmFormat;

  /// La GPU sa codificare H.265 (per la scelta "Auto" del controller).
  bool _hevcEncoder = false;
  int _lastStreamCodec = 0;
  bool _disposed = false;
  int _perfCaptureMs = 0;
  int _perfFrames = 0;
  int _loopMs = 0;
  int _loopCount = 0;
  int _encodedSinceLog = 0;
  int _droppedForCongestion = 0;
  int _droppedForOversize = 0;
  int _largestFrameBytes = 0;
  int _videoFramesPosted = 0;
  int _videoFramesDispatched = 0;
  int _videoFramesDropped = 0;
  int? _videoGdiMode;
  DateTime _lastOversizeLogAt = DateTime.fromMillisecondsSinceEpoch(0);
  final List<String> logs = [];

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  HostSessionController() {
    _encoder = RealtimeVideoEncoder(
      onEncodedPacket: _onEncodedVideoPacket,
      onLog: addLog,
    );
    _nativeVideo = NativeVideoPipeline(
      onEncodedFrame: _onEncodedVideoPacket,
      onLog: addLog,
      onBitrateChanged: _onActiveBitrateChanged,
      onCodecFailed: _onCodecFailed,
    );
    _nativeAudio = NativeAudioPipeline(
      onEncodedFrame: _onEncodedAudioFrame,
      onLog: addLog,
    );
    _queueReportTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      final kcp = _kcp;
      if (_usingNativeVideo && kcp != null) {
        // Coda completa (pacer + in volo): quando il telefono è lento e la sua
        // finestra si chiude, i segmenti fermi nel pacer sono il vero backlog.
        // Contare solo quelli già partiti faceva continuare l'encoder mentre
        // la coda cresceva fino a far scartare i frame (e a chiedere IDR).
        _nativeVideo.updateQueueDepth(kcp.inFlightSegments);
      }
    });
    _loadOrCreatePersistentToken();
    SystemTools.install();
    SystemTools.onPrivacyReleased = () {
      if (_disposed) return;
      _screenHidden = _inputBlocked = false;
      addLog('Schermo privato tolto da questo PC.');
      unawaited(_sendInfo());
    };
    unawaited(accessLog.load().then((_) => notifyListeners()));
    // Se l'ultima volta il programma si è chiuso a metà sessione.
    if (HostUiPrefs.read('wallpaper_off') == true) unawaited(_restoreDesktop());
  }

  String get formattedDeviceId => myDeviceId != null
      ? RvProtocol.formatDeviceId(myDeviceId!)
      : '--- --- ---';

  bool get isServerOnline => myDeviceId != null;

  bool get isNegotiating => connectionState == HostConnectionState.punching;

  bool get isSessionActive =>
      connectionState == HostConnectionState.connectedP2pLan ||
      connectionState == HostConnectionState.connectedP2pWan ||
      connectionState == HostConnectionState.connectedRelay;

  String? get lastCloseReason => _lastCloseReason;

  String get sessionPhaseLabel {
    if (isSessionActive) return 'Attivo';
    if (isNegotiating) return 'Apertura';
    if (connectionState == HostConnectionState.registering) {
      return 'Registra';
    }
    if (connectionState == HostConnectionState.readyOnline) {
      return _lastCloseReason != null ? 'Chiuso' : 'Online';
    }
    return 'Offline';
  }

  /// Codec realmente richiesto alla pipeline; [_encoder] è solo il ripiego.
  String get encoderStatusLabel => _encoder.ffmpegPath == null
      ? tr('FFmpeg non trovato')
      : switch (selectedCodec) {
          RvProtocol.codecAv1 => 'AV1',
          RvProtocol.codecH265 => 'H.265',
          RvProtocol.codecVp9 => 'VP9',
          _ => 'H.264',
        };

  void addLog(String msg) {
    final now = _clock();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    debugPrint('[HOST $ts] $msg');
    appendDiagLog('host', '[$ts] $msg');
    logs.insert(0, '[$ts] $msg');
    if (logs.length > 80) {
      logs.removeLast();
    }
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void _loadOrCreatePersistentToken() {
    final appData =
        Platform.environment['LOCALAPPDATA'] ?? Directory.current.path;
    final dir = Directory('$appData\\RemoteControlHost');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final tokenFile = File('${dir.path}\\device_token.hex');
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

    final rng = Random.secure();
    final fresh = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      fresh[i] = rng.nextInt(256);
    }
    if (fresh.every((b) => b == 0)) fresh[0] = 1;
    final hexOut = fresh.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    tokenFile.writeAsStringSync(hexOut);
    _deviceToken16 = fresh;
  }

  Uint8List _computePasswordHash() {
    if (sessionPassword.trim().isEmpty) {
      return Uint8List(32);
    }
    final digest = sha256.convert(utf8.encode(sessionPassword.trim()));
    return Uint8List.fromList(digest.bytes);
  }

  /// Vero per gli indirizzi delle VPN mesh (Tailscale usa 100.64.0.0/10):
  /// sono raggiungibili dal telefono anche fuori casa, senza port forwarding.
  static bool isMeshVpnAddress(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]) ?? 0;
    final second = int.tryParse(parts[1]) ?? 0;
    return first == 100 && second >= 64 && second <= 127;
  }

  /// Indirizzo della VPN mesh, se attiva (null se non c'è).
  Future<InternetAddress?> _detectMeshVpnIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      InternetAddress? found;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!isMeshVpnAddress(addr.address)) continue;
          // L'adattatore Tailscale ha la precedenza sugli altri.
          if (iface.name.toLowerCase().contains('tailscale')) return addr;
          found ??= addr;
        }
      }
      return found;
    } catch (_) {
      return null;
    }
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

  /// Vero se [addr] è un indirizzo di questo PC (loopback o di una qualsiasi
  /// scheda di rete, comprese le schede virtuali come VMware).
  Future<bool> _isLocalAddress(InternetAddress addr) async {
    if (addr.isLoopback) return true;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: true,
      );
      for (final iface in interfaces) {
        for (final a in iface.addresses) {
          if (a.address == addr.address) return true;
        }
      }
    } catch (_) {}
    return false;
  }

  Future<void> startHost({
    required String host,
    required int port,
    required String password,
  }) async {
    await stopHost(silent: true);
    serverHost = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    serverPort = port;
    sessionPassword = password;
    connectionState = HostConnectionState.registering;
    notifyListeners();

    await _encoder.initialize();
    unawaited(
      NativeVideoPipeline.hasHevcEncoder().then((v) => _hevcEncoder = v),
    );

    try {
      final addrs = await InternetAddress.lookup(
        serverHost,
        type: InternetAddressType.IPv4,
      );
      if (addrs.isEmpty) {
        addLog('Impossibile risolvere server Rendez-Vous: $serverHost');
        connectionState = HostConnectionState.offline;
        notifyListeners();
        return;
      }
      _resolvedServerIp = addrs.first;
    } catch (e) {
      addLog('Errore DNS server ($serverHost): $e');
      connectionState = HostConnectionState.offline;
      notifyListeners();
      return;
    }

    final lanAddr = await _detectLocalLanIp();
    myLanIp = lanAddr.address;
    final meshAddr = await _detectMeshVpnIp();
    myRemoteIp = meshAddr?.address ?? '';
    if (myRemoteIp.isNotEmpty) {
      addLog('VPN mesh rilevata: $myRemoteIp (accesso da fuori casa)');
    }

    final resolved = _resolvedServerIp;
    if (resolved != null && await _isLocalAddress(resolved)) {
      // Il server è su questo PC: se l'utente ha scritto 127.0.0.1 o
      // l'indirizzo di una scheda virtuale (es. VMware 192.168.31.1) si usa
      // l'IP LAN vero, così gli altri PC della rete ci arrivano.
      if (lanAddr.address != '127.0.0.1' &&
          lanAddr.address != resolved.address) {
        _resolvedServerIp = lanAddr;
        addLog(
          'Server Rendez-Vous locale raggiunto via LAN: ${lanAddr.address}:$serverPort',
        );
      }
    }

    _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    tuneUdpSocket(_udpSocket!);
    _sendQueue = UdpSendQueue(_udpSocket!);
    final localPort = _udpSocket!.port;
    addLog('Socket UDP Host avviato su porta $localPort (LAN $myLanIp)');

    _socketSub = _udpSocket!.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg;
          while ((dg = _udpSocket?.receive()) != null) {
            _handleDatagram(dg!);
          }
        }
      },
      onError: (Object error) {
        addLog('Errore socket UDP: $error');
      },
    );

    _sendRegisterReq(lanAddr, localPort);
    _watchMeshVpnIp();
    // Se il server non risponde subito, riprova ogni 2 s (fino a ~12 s).
    var registerAttempts = 0;
    _registerRetryTimer?.cancel();
    _registerRetryTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (myDeviceId != null || !_transportAvailable) {
        timer.cancel();
        return;
      }
      registerAttempts++;
      if (registerAttempts > 6) {
        timer.cancel();
        addLog(
          'Server Rendez-Vous non raggiungibile su '
          '${_resolvedServerIp?.address ?? serverHost}:$serverPort '
          '(controlla che sia avviato e il firewall UDP).',
        );
        connectionState = HostConnectionState.offline;
        notifyListeners();
        return;
      }
      addLog(
        'Nessuna risposta dal server: nuovo tentativo di registrazione '
        '($registerAttempts)',
      );
      _sendRegisterReq(lanAddr, localPort);
    });
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 18), (_) {
      if (!_transportAvailable || _resolvedServerIp == null) return;
      final stalePong =
          _lastPongAt == null ||
          _clock().difference(_lastPongAt!).inSeconds > 45;
      if (myDeviceId != null) {
        // Il keep-alive va spedito SEMPRE: prima, se il pong tardava, si
        // smetteva di mandare il ping e il server ci dava per offline.
        final ping = RvProtocol.encodeHeartbeatPing(
          deviceId: myDeviceId!,
          timestampMs: _clock().millisecondsSinceEpoch,
        );
        _sendQueue?.send(ping, _resolvedServerIp!, serverPort);
        if (stalePong) {
          // Il server potrebbe essersi riavviato: rinnoviamo anche la
          // registrazione (idempotente se siamo ancora registrati).
          _sendRegisterReq(lanAddr, localPort);
        }
      } else {
        _sendRegisterReq(lanAddr, localPort);
      }
    });

    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _statsTick();
    });
  }

  void _statsTick() {
    _checkIdle();
    final kcpNow = _kcp;
    final pendingSegments = kcpNow?.pendingSendSegments ?? 0;
    liveFps = (kcpNow != null && _streaming)
        ? _framesEncodedInWindow.toDouble()
        : 0.0;
    liveBitrateMbps = (kcpNow != null && _streaming)
        ? (_bytesSentInWindow * 8.0) / 1000000.0
        : 0.0;
    liveRttMs = kcpNow?.rttMs ?? 0;
    captureMsAvg = _perfFrames > 0 ? _perfCaptureMs / _perfFrames : 0.0;
    droppedFps = _droppedForCongestion;
    _droppedForCongestion = 0;
    _perfFrames = 0;
    _perfCaptureMs = 0;
    _framesEncodedInWindow = 0;
    _bytesSentInWindow = 0;
    _nativeVideo.updateQueueDepth(kcpNow?.inFlightSegments ?? 0);
    _nativeVideo.updateRtt(kcpNow?.rttMs ?? 0);
    if (_usingNativeVideo && _kcp != null) {
      unawaited(_refreshVideoFrameStats());
    }
    _updateAdaptiveFec();
    _checkPeerAlive();
    _sendClockSync();
    // Watchdog: se la pipeline nativa è attiva ma non esce nessun frame
    // per 5 secondi (encoder bloccato), si riavvia da sola.
    if (_usingNativeVideo && kcpNow != null) {
      if (liveFps >= 0.5) {
        _zeroFpsSeconds = 0;
      } else if (pendingSegments > 0) {
        // Coda satura: l'encoder produce ma la rete non smaltisce. Non e' un
        // encoder fermo, quindi il watchdog non riavvia la pipeline.
        _zeroFpsSeconds = 0;
      } else {
        _zeroFpsSeconds++;
        if (_zeroFpsSeconds >= 5) {
          _zeroFpsSeconds = 0;
          addLog('Video fermo da 5s: riavvio della pipeline video.');
          unawaited(_restartVideoPipeline());
        }
      }
    } else {
      _zeroFpsSeconds = 0;
    }
    if (_usingNativeVideo && _kcp != null) {
      final q = _sendQueue;
      addLog(
        'NATIVE fps=$liveFps inflight=${_kcp!.inFlightSegments} '
        'pacer=${_kcp!.pacedSegments} maxf=$_largestFrameBytes '
        'over=$_droppedForOversize drops=${droppedFps.round()} '
        'pli=$_keyframeRequests '
        'vq=[post=$_videoFramesPosted disp=$_videoFramesDispatched '
        'drop=$_videoFramesDropped] '
        'cap=${_videoGdiMode == null ? "?" : (_videoGdiMode == 1 ? "GDI" : "DXGI")} '
        'rtt=$liveRttMs enc=${_encodeLatencyMs.round()}ms '
        'rtx=${_kcp!.packetsRetransmitted} '
        '(rto=${_kcp!.rtoResends} fast=${_kcp!.fastResends}) '
        'pkt=${_kcp!.packetsSent} '
        'una=${_kcp!.sendUna} nxt=${_kcp!.sendNxt} '
        'wnd=${_kcp!.remoteWindow} '
        'tx=[ok=${q?.sent ?? 0} retry=${q?.retries ?? 0} '
        'drop=${q?.dropped ?? 0} pend=${q?.queued ?? 0}]',
      );
      _largestFrameBytes = 0;
    }
    notifyListeners();
  }

  Future<void> _refreshVideoFrameStats() async {
    final s = await _nativeVideo.getFrameStats();
    if (s == null || _disposed) return;
    _videoFramesPosted = s['posted'] ?? _videoFramesPosted;
    _videoFramesDispatched = s['dispatched'] ?? _videoFramesDispatched;
    _videoFramesDropped = s['dropped'] ?? _videoFramesDropped;
    _videoGdiMode = s['gdi'] ?? _videoGdiMode;
  }

  /// Sincronizza l'orologio del telefono col nostro: senza questo la latenza
  /// mostrata è sbagliata (i due orologi non sono allineati).
  void _sendClockSync() {
    final kcp = _kcp;
    if (kcp == null) return;
    _sendApp(kcp, RvProtocol.encodeClockSync(_clock().millisecondsSinceEpoch));
  }

  /// La coda video ferma non dimostra che il controller sia sparito.
  void _checkPeerAlive() {
    if (_kcp == null) return;
    final silent = _clock().difference(_lastPeerKcpAt).inSeconds;
    final limit = connectionState == HostConnectionState.punching ? 10 : 20;
    if (silent >= limit) {
      addLog('Controller non risponde da ${silent}s: chiudo la sessione.');
      // Libera la coppia anche sul server, altrimenti il nuovo tentativo
      // resta occupato finché uno dei dispositivi non va offline.
      _closePeerSession(notifyRemote: true, reason: 'timeout');
    }
  }

  /// Tiene sotto controllo l'indirizzo della VPN mesh: se Tailscale viene
  /// attivata dopo l'avvio dell'app (o cambia indirizzo) ci si riregistra al
  /// server con il nuovo indirizzo, senza dover riavviare nulla.
  void _watchMeshVpnIp() {
    _meshIpTimer?.cancel();
    _meshIpTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!_transportAvailable) return;
      final detected = (await _detectMeshVpnIp())?.address ?? '';
      if (detected == myRemoteIp) return;
      myRemoteIp = detected;
      addLog(
        myRemoteIp.isEmpty
            ? 'VPN mesh non attiva: il telefono userà l\'indirizzo LAN.'
            : 'VPN mesh rilevata: $myRemoteIp (accessibile da fuori casa)',
      );
      if (!_transportAvailable) {
        notifyListeners();
        return;
      }
      final lan = await _detectLocalLanIp();
      myLanIp = lan.address;
      _sendRegisterReq(lan, _udpSocket!.port);
      notifyListeners();
    });
  }

  void _sendRegisterReq(InternetAddress lanIp, int lanPort) {
    if (!_transportAvailable || _resolvedServerIp == null) return;
    // Se c'è una VPN mesh (Tailscale) pubblichiamo quell'indirizzo: è l'unico
    // che il telefono può raggiungere quando è fuori casa. L'indirizzo LAN
    // resta comunque noto al server come indirizzo sorgente, quindi nulla
    // cambia per l'uso in casa.
    var publishIp = lanIp;
    if (myRemoteIp.isNotEmpty) {
      try {
        publishIp = InternetAddress(myRemoteIp);
      } catch (_) {
        publishIp = lanIp;
      }
    }
    final pkt = RvProtocol.encodeRegisterReq(
      token16: _deviceToken16,
      deviceType: RvProtocol.devicePcHost,
      lanIp: publishIp,
      lanPort: lanPort,
      passHash32: _computePasswordHash(),
    );
    _sendQueue?.send(pkt, _resolvedServerIp!, serverPort);
  }

  void updateSessionPassword(String newPassword) {
    sessionPassword = newPassword;
    if (_udpSocket != null) {
      _detectLocalLanIp().then((lan) {
        if (_udpSocket != null) {
          _sendRegisterReq(lan, _udpSocket!.port);
          addLog('Password di sessione aggiornata sul server Rendez-Vous.');
        }
      });
    }
    notifyListeners();
  }

  /// Il codec richiesto non parte su questo PC: si passa a H.264, che ogni
  /// controller sa aprire, invece di lasciare il video fermo.
  void _onCodecFailed(int codec) {
    if (codec == RvProtocol.codecH264 || codec != selectedCodec) return;
    addLog('Il codec richiesto non parte su questo PC: passo a H.264.');
    unawaited(updateStreamSettings(codec: RvProtocol.codecH264));
  }

  Future<void> updateStreamSettings({
    int? codec,
    int? bitrateKbps,
    int? fps,
    bool? remoteInput,
    bool? clipboard,
  }) async {
    final previousCodec = selectedCodec;
    if (codec != null) {
      // "Auto" sul PC usa H.264: decoder hardware presente su ogni telefono e
      // il più stabile a 60 fps.
      selectedCodec = codec == RvProtocol.codecAuto
          ? RvProtocol.codecH264
          : codec;
    }
    if (bitrateKbps != null) {
      targetBitrateKbps = bitrateKbps;
      _pacerBitrateKbps = bitrateKbps;
    }
    if (fps != null) {
      targetFps = fps;
      // Scelta esplicita dell'utente: si toglie il tetto del decoder lento.
      _decoderFpsCap = 0;
      _nativeVideo.setFpsCap(0);
    }
    if (remoteInput != null) allowRemoteInput = remoteInput;
    if (clipboard != null) syncClipboard = clipboard;

    _applySendBudget();
    if (_usingNativeVideo) {
      if (codec != null && selectedCodec != previousCodec) {
        // Il codec è un argomento di ffmpeg: serve un riavvio pieno.
        await _restartVideoPipeline();
      } else {
        // Frame rate: si cambia solo il ritmo di alimentazione, senza
        // riavviare l'encoder (prima ogni cambio fps costava un keyframe e
        // ~40 ms di video fermo).
        if (fps != null) _nativeVideo.setTargetFps(targetFps);
        // Solo il bitrate: riavvia il solo encoder, la cattura resta viva.
        if (bitrateKbps != null) {
          _nativeVideo.updateBitrate(targetBitrateKbps);
        }
      }
    } else {
      await _encoder.reconfigure(
        codec: selectedCodec,
        bitrateKbps: targetBitrateKbps,
        targetFps: targetFps,
      );
    }

    notifyListeners();
  }

  /// Il controller chiede una risoluzione massima diversa (rete molto lenta
  /// o decoder lento): si riavvia la sola pipeline video mantenendo audio e
  /// sessione, e il nuovo flusso parte da un keyframe.
  Future<void> _applyStreamResolution(int height) async {
    final int width = switch (height) {
      1080 => 1920,
      720 => 1280,
      480 => 854,
      360 => 640,
      _ => 1280,
    };
    if (width == streamMaxWidth && height == streamMaxHeight) return;
    streamMaxWidth = width;
    streamMaxHeight = height;
    addLog('Controller ha chiesto risoluzione ${width}x$height');
    if (_streaming) {
      await _restartVideoPipeline();
    }
    notifyListeners();
  }

  void _handleDatagram(Datagram dg) {
    final data = dg.data;
    if (RvProtocol.isRvPacket(data)) {
      final parsed = RvProtocol.parse(data);
      if (parsed == null) return;

      switch (parsed) {
        case RegisterAckPacket ack:
          if (ack.status == 0) {
            _registerRetryTimer?.cancel();
            _registerRetryTimer = null;
            myDeviceId = ack.assignedId;
            if (ack.instanceId != 0) {
              if (_serverInstanceId != null &&
                  _serverInstanceId != ack.instanceId) {
                _lifecycle.clear();
              }
              _serverInstanceId = ack.instanceId;
            }
            _lastPongAt = _clock();
            myPublicEndpoint = '${ack.publicIp.address}:${ack.publicPort}';
            if (connectionState == HostConnectionState.registering ||
                connectionState == HostConnectionState.offline) {
              connectionState = HostConnectionState.readyOnline;
            }
            addLog(
              'Registrato! ID PC: $formattedDeviceId | Pubblico: $myPublicEndpoint',
            );
            notifyListeners();
          } else {
            addLog('Registrazione rifiutata dal server (status=${ack.status})');
          }
          break;

        case HeartbeatPongPacket pong:
          _lastPongAt = _clock();
          onlinePeersCount = pong.onlinePeers;
          notifyListeners();
          break;

        case PunchInitPacket punch:
          _onPunchInit(punch);
          break;

        case RelayOpenAckPacket relayAck:
          // Un RelayOpenAck rimasto in volo da una sessione precedente non
          // deve spostare sul relay una sessione P2P già attiva.
          if (relayAck.status == 0 &&
              relayAck.sessionId != 0 &&
              relayAck.sessionId == _activeSessionId &&
              relayAck.peerId == remotePeerId &&
              relayAck.convId == activeConvId &&
              _kcp != null &&
              connectionState == HostConnectionState.punching) {
            _useRelay = true;
            connectionState = HostConnectionState.connectedRelay;
            addLog(
              'Canale KCP Relay attivato con ${RvProtocol.formatDeviceId(relayAck.peerId)}',
            );
            _notifyPeerChannelReady();
            notifyListeners();
          }
          break;

        case RelayKcpDataPacket relayData:
          if (_kcp != null &&
              relayData.sessionId != 0 &&
              relayData.sessionId == _activeSessionId &&
              relayData.sourceId == remotePeerId &&
              relayData.targetId == myDeviceId &&
              (isSessionActive ||
                  connectionState == HostConnectionState.punching)) {
            _lastPeerKcpAt = _clock();
            _useRelay = true;
            if (connectionState == HostConnectionState.punching) {
              connectionState = HostConnectionState.connectedRelay;
              _notifyPeerChannelReady();
              notifyListeners();
            } else if (connectionState != HostConnectionState.connectedRelay) {
              // Il peer e' passato al relay: anche l'host deve usare lo
              // stesso percorso e mostrarlo, altrimenti i suoi ACK vengono
              // scartati e il video resta a 0 fps con RTT fermo a 100 ms.
              connectionState = HostConnectionState.connectedRelay;
              addLog('Percorso KCP Relay attivato dal peer: uso il relay.');
              notifyListeners();
            }
            if (_link?.handleDatagram(relayData.kcpFrame) != true) {
              _kcp?.input(relayData.kcpFrame);
            }
          }
          break;

        case DisconnectNotifyPacket disc:
          // Il sessionId identifica già la sessione: un notify della sessione
          // precedente non corrisponde e viene ignorato. Se corrisponde va
          // chiuso subito anche durante il punching (l'utente ha annullato).
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == remotePeerId &&
              disc.targetId == myDeviceId &&
              _kcp != null) {
            addLog(
              'Il controller remoto (${RvProtocol.formatDeviceId(disc.sourceId)}) si e disconnesso.',
            );
            _closePeerSession(notifyRemote: false, reason: 'remoto');
          }
          break;

        case ConnectErrPacket err:
          if (err.errorCode == RvProtocol.errUpdateRequired) {
            addLog(
              'Dispositivo non aggiornato: aggiorna PC Host e controller all\'ultima versione.',
            );
          }
          break;
        case PresenceAckPacket _:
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
        // Se il relay è attivo non si torna al diretto: il cambio continuo
        // tra i due canali faceva perdere pacchetti e riavviava lo stream.
        if (_useRelay) return;
        // Solo il peer noto rinnova la vitalita' della sessione; una sorgente
        // estranea non deve spostare il tunnel ne' tenerlo vivo.
        if (!_acceptPeerAddress(dg)) return;
        _lastPeerKcpAt = _clock();

        final isLan = _isPrivateIp(_peerDirectIp!.address);
        final targetState = isLan
            ? HostConnectionState.connectedP2pLan
            : HostConnectionState.connectedP2pWan;
        if (connectionState != targetState) {
          connectionState = targetState;
          addLog(
            'Tunnel KCP P2P diretto (${isLan ? "LAN" : "WAN Hole-Punch"}) con ${dg.address.address}:${dg.port}',
          );
          _notifyPeerChannelReady();
          notifyListeners();
        }
        if (_link?.handleDatagram(data) != true) _kcp?.input(data);
      }
    }
  }

  bool _isPrivateIp(String ip) {
    // 100.64.0.0/10 è CGNAT e l'indirizzo delle VPN mesh (Tailscale): è un
    // percorso diretto, non un hole-punch su Internet.
    if (ip.startsWith('100.')) {
      final second = int.tryParse(ip.split('.').elementAt(1)) ?? 0;
      if (second >= 64 && second <= 127) return true;
    }
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        ip.startsWith('127.') ||
        ip.startsWith('172.');
  }

  void _startRelayRetry(int convId, int sessionId) {
    _relayTimer?.cancel();
    var attempts = 0;
    addLog('NAT simmetrico rilevato: passaggio automatico a KCP Relay...');
    void relayTick(Timer? timer) {
      if (!_transportAvailable ||
          activeConvId != convId ||
          _activeSessionId != sessionId ||
          connectionState == HostConnectionState.connectedP2pLan ||
          connectionState == HostConnectionState.connectedP2pWan ||
          connectionState == HostConnectionState.connectedRelay) {
        timer?.cancel();
        _relayTimer = null;
        return;
      }
      if (myDeviceId == null ||
          remotePeerId == null ||
          _resolvedServerIp == null ||
          _sendQueue == null) {
        return;
      }
      try {
        final req = RvProtocol.encodeRelayOpenReq(
          sourceId: myDeviceId!,
          targetId: remotePeerId!,
          convId: convId,
          sessionId: sessionId,
        );
        _sendQueue?.send(req, _resolvedServerIp!, serverPort);
      } catch (e) {
        addLog('Invio RelayOpenReq fallito: $e');
      }
      attempts++;
      if (attempts >= 24) {
        timer?.cancel();
        _relayTimer = null;
        if (activeConvId == convId && _activeSessionId == sessionId) {
          addLog('Relay non disponibile: sessione annullata.');
          _closePeerSession(notifyRemote: false);
        }
      }
    }

    relayTick(null);
    _relayTimer = Timer.periodic(const Duration(milliseconds: 250), relayTick);
  }

  void _onPunchInit(PunchInitPacket punch) {
    _cancelDisconnectRetries();
    _lastCloseReason = null;
    // Controller v0x01: nessuna identita' di sessione. Il server gli risponde
    // con UpdateRequired; qui non si apre nulla senza sessionId.
    if (punch.sessionId == 0) {
      addLog(
        'Controller non aggiornato (protocollo v0x01): aggiorna l\'app controller.',
      );
      return;
    }
    if (punch.role != RvProtocol.roleHost) {
      addLog('PunchInit ignorato: ruolo non valido.');
      return;
    }
    final owner = SessionOwner(
      role: SessionRole.host,
      generation: 0,
      peerId: punch.peerId,
      sessionId: punch.sessionId,
      convId: punch.convId,
      attemptId: punch.attemptId,
    );
    // PUNCH ripetuto per la stessa sessione (il controller ritenta finché non
    // riceve risposta): non chiudere e ricreare il tunnel, era la causa dello
    // sfarfallio.
    final sameOwner =
        punch.convId == activeConvId &&
        punch.peerId == remotePeerId &&
        punch.sessionId == _activeSessionId &&
        punch.attemptId == _activeAttemptId;
    if (sameOwner &&
        (_kcp != null || connectionState == HostConnectionState.punching)) {
      return;
    }
    final hasSession =
        remotePeerId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == HostConnectionState.punching ||
        connectionState == HostConnectionState.connectedP2pLan ||
        connectionState == HostConnectionState.connectedP2pWan ||
        connectionState == HostConnectionState.connectedRelay;
    if (hasSession) {
      addLog('Richiesta connessione ignorata: sessione gia in corso.');
      return;
    }
    if (_lifecycle.isClosed(owner)) {
      addLog('Richiesta connessione ignorata: sessione gia chiusa.');
      return;
    }
    if (!rules.accepts(punch.peerId)) {
      _refuseDevice(punch, owner);
      return;
    }
    remotePeerId = punch.peerId;
    activeConvId = punch.convId;
    _activeSessionId = punch.sessionId;
    _activeAttemptId = punch.attemptId;
    _sessionGen++;
    _lastActivityAt = _clock();
    _useRelay = false;
    connectionState = HostConnectionState.punching;
    // FEC e tetto FPS valgono per la sessione appena chiusa: si riparte da
    // zero e si aspetta che il nuovo controller li dichiari.
    _peerSupportsFec = false;
    _fecGroup = 0;
    _decoderFpsCap = 0;
    streamMaxWidth = 1920;
    streamMaxHeight = 1080;
    _streamAudio = true;

    addLog(
      'Richiesta connessione da ${RvProtocol.formatDeviceId(punch.peerId)} | ConvID=${punch.convId} | SessionId=${punch.sessionId}',
    );

    final callbackGeneration = _sessionGen;
    late final KcpSession kcpSession;
    kcpSession = KcpSession(
      convId: punch.convId,
      outputCallback: (datagram) {
        if (_disposed ||
            _kcp != kcpSession ||
            callbackGeneration != _sessionGen) {
          return;
        }
        _sendKcpDatagram(datagram);
      },
      onMessageReceived: (message) {
        if (_disposed ||
            _kcp != kcpSession ||
            callbackGeneration != _sessionGen) {
          return;
        }
        _onKcpAppMessage(message);
      },
      // MTU 1200: Tailscale/WireGuard (e IPsec, e molti router con PPPoE)
      // hanno una MTU di 1280. Con 1350 il datagramma KCP (1378 byte con
      // UDP+IP, 1386 col relay) veniva frammentato o scartato dal tunnel, con
      // perdite a raffica che nessuna ritrasmissione recupera in tempo.
      mtu: 1200,
      // Tick a 5 ms: il pacer spalma i byte dei frame invece di farli uscire
      // tutti in un colpo ogni 10 ms.
      intervalMs: 5,
      // Fast-resend attivo: recupera le perdite in un RTT invece di
      // attendere l'RTO (minimo 100 ms).
      fastResend: 2,
      noCwnd: true,
    );
    _kcp = kcpSession;
    _openLink(punch, callbackGeneration);
    _applySendBudget();
    _applyFec();
    _lastPeerKcpAt = _clock();
    _zeroFpsSeconds = 0;

    _peerPaths.announce(
      punch.peerLanIp.address,
      punch.peerLanPort,
      punch.peerPublicIp.address,
      punch.peerPublicPort,
    );
    int attempts = 0;
    _punchTimer?.cancel();
    _relayTimer?.cancel();
    _relayTimer = null;
    // Il primo pacchetto parte subito, i successivi ogni 50 ms: su una LAN
    // l'aggancio dura un RTT, attraverso un NAT basta che i due si incrocino.
    void punchTick(Timer? timer) {
      attempts++;
      if (!_transportAvailable ||
          activeConvId != punch.convId ||
          _activeSessionId != punch.sessionId) {
        timer?.cancel();
        return;
      }
      if (connectionState == HostConnectionState.connectedP2pLan ||
          connectionState == HostConnectionState.connectedP2pWan ||
          connectionState == HostConnectionState.connectedRelay) {
        timer?.cancel();
        return;
      }

      final probe = ByteData(KcpSession.headerSize);
      probe.setUint32(0, punch.convId, Endian.little);
      probe.setUint8(4, KcpSession.cmdWask);
      probe.setUint16(6, 512, Endian.little);
      final bytes = probe.buffer.asUint8List();

      if (punch.peerLanPort > 0 && punch.peerLanIp.address != '0.0.0.0') {
        _sendQueue?.send(bytes, punch.peerLanIp, punch.peerLanPort);
      }
      if (punch.peerPublicPort > 0 && punch.peerPublicIp.address != '0.0.0.0') {
        _sendQueue?.send(bytes, punch.peerPublicIp, punch.peerPublicPort);
      }

      if (attempts >= 16) {
        timer?.cancel();
        _startRelayRetry(punch.convId, punch.sessionId);
      }
    }

    punchTick(null);
    _punchTimer = Timer.periodic(const Duration(milliseconds: 50), punchTick);
    // Se serve la conferma dell'utente la cattura non parte prima.
    if (_sessionAllowed) _prewarmVideo();

    notifyListeners();
  }

  /// Pacing e finestra di invio seguono il bitrate del video: sono i due
  /// parametri che tengono stabile il frame rate quando la rete ha jitter
  /// (Wi-Fi, VPN mesh, relay).
  void _applyFec() {
    final kcp = _kcp;
    if (kcp == null) return;
    kcp.fecGroupSize = _peerSupportsFec ? _fecGroup : 0;
  }

  /// FEC adattiva: si attiva solo quando la rete perde davvero pacchetti e
  /// resta accesa per qualche secondo dopo l'ultima perdita. Su una LAN pulita
  /// non costa banda; su Wi-Fi debole evita l'attesa di un RTT intero per ogni
  /// pacchetto perso (era la causa dei micro-scatti).
  void _updateAdaptiveFec() {
    final kcp = _kcp;
    if (kcp == null || !_peerSupportsFec) return;
    final now = _clock();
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
      // Oltre il 4% di ritrasmissioni: gruppi più piccoli (più parità).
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
            : 'FEC attiva (gruppo $next): recupero dei pacchetti persi senza attesa',
      );
    }
  }

  void _onActiveBitrateChanged(int kbps) {
    if (kbps <= 0 || kbps == _pacerBitrateKbps) return;
    _pacerBitrateKbps = kbps;
    _applySendBudget();
  }

  void _applySendBudget() {
    final kcp = _kcp;
    if (kcp == null) return;
    final effective = _pacerBitrateKbps > 0
        ? _pacerBitrateKbps
        : targetBitrateKbps;
    final bps = effective * 1000;
    kcp.setSendBudget(bps);
    // Tetto duro di sicurezza (1 s di video): il QoS vero lo fa il budget per
    // frame qui sotto. Un tetto stretto su un link con RTT alto (relay, 4G)
    // bloccherebbe anche il traffico "sano" che deve stare in volo.
    kcp.maxQueuedBytes = (bps / 8 * 1.0).round();
  }

  /// Chiede un IDR all'encoder senza riavviare la cattura, con un limite di
  /// una richiesta ogni 350 ms (una PLI per frame terrebbe il video
  /// perennemente in avvio).
  void _requestEncoderKeyframe() {
    final now = _clock();
    if (now.difference(_lastIdrRequestAt).inMilliseconds < 350) return;
    _lastIdrRequestAt = now;
    _keyframeRequests++;
    if (_usingNativeVideo) {
      _nativeVideo.requestKeyframe();
    } else {
      unawaited(_encoder.forceKeyframe());
    }
  }

  void _sendKcpDatagram(Uint8List datagram, {bool video = true}) {
    if (!_transportAvailable) return;
    if (video) _bytesSentInWindow += datagram.length;

    if (!_useRelay && _peerDirectIp != null && _peerDirectPort != null) {
      _sendQueue?.send(datagram, _peerDirectIp!, _peerDirectPort!);
    } else if (_useRelay &&
        myDeviceId != null &&
        remotePeerId != null &&
        _activeSessionId != null &&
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

  /// Il controller si considera collegato quando riceve un datagramma KCP
  /// dall'host. Non avviamo ancora il video: aspettiamo il suo StreamControl
  /// (codec, bitrate, fps), così l'encoder parte una sola volta col codec
  /// giusto. Prima partiva col codec della sessione precedente e veniva
  /// riavviato 60 ms dopo (doppio "Pipeline video nativa attiva", sfarfallio
  /// a inizio sessione). Intanto mandiamo subito un clock sync; se dopo
  /// 1,5 s non arriva nessun messaggio si parte comunque.
  void _notifyPeerChannelReady() {
    final kcp = _kcp;
    if (kcp == null) return;
    _sendClockSync();
    final conv = activeConvId;
    final session = _activeSessionId;
    _readyFallbackTimer?.cancel();
    _readyFallbackTimer = Timer(const Duration(milliseconds: 1500), () {
      _readyFallbackTimer = null;
      if (_disposed ||
          _kcp == null ||
          activeConvId != conv ||
          _activeSessionId != session) {
        return;
      }
      _streamWhenAllowed();
    });
  }

  void _refuseDevice(PunchInitPacket punch, SessionOwner owner) {
    addLog(
      'Connessione rifiutata: ${RvProtocol.formatDeviceId(punch.peerId)} non è tra i dispositivi ammessi.',
    );
    _lifecycle.markClosed(owner);
    final entry = AccessEntry(at: _clock(), peerId: punch.peerId)
      ..outcome = 'refused';
    accessLog.add(entry);
    final me = myDeviceId;
    if (me != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: me,
        targetId: punch.peerId,
        sessionId: punch.sessionId,
      );
      _sendDisconnectPacket(disc);
      _startDisconnectRetries(disc);
    }
    notifyListeners();
  }

  void setRules(void Function(DeviceRules r) change) {
    change(rules);
    rules.save();
    final peer = remotePeerId;
    if (peer != null && !rules.accepts(peer)) disconnectActiveClient();
    notifyListeners();
  }

  /// Avvia il video se è permesso, altrimenti chiede a chi è davanti al PC.
  void _streamWhenAllowed() {
    if (_streaming || _kcp == null) return;
    if (!_sessionAllowed) {
      unawaited(_askForSession());
    } else if (_transmitAllowed) {
      unawaited(_startStreamingToPeer());
    }
  }

  // --- Canale cifrato, permessi e strumenti ---

  void _openLink(PunchInitPacket punch, int generation) {
    _sessionAllowed = !permissions.askEveryTime && !permissions.twoStep;
    _toolsAllowed = false;
    _toolsRefusedAt = null;
    bool current() => !_disposed && generation == _sessionGen && _kcp != null;
    late final SessionLink link;
    link = SessionLink(
      isHost: true,
      convId: punch.convId,
      sessionId: punch.sessionId,
      password: sessionPassword.trim(),
      sendMain: (message) =>
          current() && _kcp!.send(message) == KcpSendResult.accepted,
      sendDatagram: (datagram) {
        if (current()) _sendKcpDatagram(datagram, video: false);
      },
      onSecure: () {
        if (!current()) return;
        addLog(
          link.verified
              ? 'Canale cifrato e verificato con la password.'
              : 'Canale cifrato. Codice di sicurezza: ${link.safetyCode}',
        );
        _access?.encrypted = true;
        _openTools(link);
        if (_sessionAllowed) {
          unawaited(_sendInfo());
        } else if (_askingSession) {
          tools?.sendWaiting(true);
        } else if (connectionState != HostConnectionState.punching) {
          _streamWhenAllowed();
        }
        notifyListeners();
      },
      onError: (reason) {
        if (!current()) return;
        addLog('Sessione chiusa: verifica della cifratura fallita ($reason).');
        _closePeerSession(notifyRemote: true, reason: 'sicurezza');
      },
    )..mainQueueDelayMs = () => _kcp?.standingDelayMs ?? 0;
    _link = link;
    _access = AccessEntry(at: _clock(), peerId: punch.peerId);
  }

  void _openTools(SessionLink link) {
    final opened = tools = RemoteTools(
      link: link,
      files: const DiskFiles(trash: SystemTools.trash),
      permissions: () => permissions,
      trusted: () {
        if (!_sessionAllowed) return false;
        if (link.verified || _toolsAllowed) return true;
        // La prossima richiesta passerà, se l'utente accetta.
        unawaited(_trusted());
        return false;
      },
      authorizeFiles: ({String? offer}) async =>
          permissions.files && await _trusted(),
      onCommand: _runCommand,
      onUnread: (_) => unawaited(SystemTools.attention(show: true)),
      onSystem: (query) async {
        if (!_sessionAllowed || !await _trusted()) return null;
        _lastActivityAt = _clock();
        if (query == SystemQuery.processes) {
          final list = await SystemTools.processes();
          return list == null ? null : {'list': list};
        }
        return SystemTools.overview();
      },
      onDraw: _draw,
      onCode: (code) => unawaited(_checkCode(code)),
    );
    opened.addListener(() {
      if (tools == opened) {
        _access?.name = opened.remote?.name ?? '';
        notifyListeners();
      }
    });
  }

  /// Chi conosce la password è già verificato; altrimenti si chiede una volta
  /// per sessione.
  Future<bool> _trusted() async {
    // La password da sola non basta finché manca la conferma o il codice.
    if (!_sessionAllowed) return false;
    if (_link?.verified == true || _toolsAllowed) return true;
    // Appena detto di no: la stessa domanda non torna subito.
    final refused = _toolsRefusedAt;
    if (refused != null && _clock().difference(refused).inSeconds < 10) {
      return false;
    }
    final generation = _sessionGen;
    final first = pendingApproval == null;
    if (first) {
      addLog(
        '${RvProtocol.formatDeviceId(remotePeerId ?? 0)} chiede di usare file e strumenti.',
      );
      tools?.sendToolsWaiting(true);
    }
    final ok = await _ask(wholeSession: false);
    if (generation != _sessionGen || _kcp == null) return false;
    if (ok) _toolsAllowed = true;
    if (first) {
      if (!ok) _toolsRefusedAt = _clock();
      addLog('File e strumenti: ${ok ? 'consentiti' : 'non consentiti'}.');
      tools?.sendToolsWaiting(false);
    }
    return ok;
  }

  Future<bool> _ask({required bool wholeSession}) {
    final pending = pendingApproval;
    if (pending != null) return pending._answer.future;
    final request = pendingApproval = HostApproval(
      peerId: remotePeerId ?? 0,
      wholeSession: wholeSession,
    );
    _approvalTimer?.cancel();
    _approvalTimer = Timer(
      Duration(seconds: wholeSession ? 60 : 40),
      () => answerApproval(false),
    );
    unawaited(SystemTools.attention(show: true));
    notifyListeners();
    return request._answer.future;
  }

  void answerApproval(bool accepted) {
    final request = pendingApproval;
    pendingApproval = null;
    _approvalTimer?.cancel();
    _approvalTimer = null;
    if (request == null) return;
    request._answer.complete(accepted);
    notifyListeners();
  }

  Future<void> _askForSession() async {
    if (_askingSession) return;
    // Il codice viaggia solo sul canale cifrato, che si apre fra un attimo.
    if (permissions.twoStep && tools == null) return;
    final generation = _sessionGen;
    bool over() => _disposed || generation != _sessionGen || _kcp == null;
    _askingSession = true;
    tools?.sendWaiting(true);
    var ok = !permissions.twoStep || await _askForCode();
    if (over()) return;
    if (ok && permissions.askEveryTime) ok = await _ask(wholeSession: true);
    if (over()) return;
    _askingSession = false;
    if (!ok) {
      addLog('Connessione rifiutata da questo PC.');
      _access?.outcome = 'refused';
      _closePeerSession(notifyRemote: true, reason: 'rifiutata');
      return;
    }
    _sessionAllowed = true;
    _toolsAllowed = true;
    tools?.sendWaiting(false);
    unawaited(_sendInfo());
    _streamWhenAllowed();
  }

  // --- Verifica in due passaggi ---

  static const String _codeKey = 'totp';

  /// Accende la verifica con la chiave già provata dall'utente.
  Future<bool> enableTwoStep(Uint8List secret) async {
    final sealed = await SystemTools.protect(secret);
    if (sealed == null) return false;
    HostUiPrefs.write(_codeKey, base64Encode(sealed));
    setPermissions((p) => p.twoStep = true);
    return true;
  }

  void disableTwoStep() {
    HostUiPrefs.write(_codeKey, null);
    setPermissions((p) => p.twoStep = false);
  }

  Future<bool> _askForCode() async {
    final wait = _codeWait = Completer<bool>();
    tools?.askCode(true);
    addLog('Aspetto il codice di verifica da chi si collega.');
    final ok = await wait.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () => false,
    );
    if (_codeWait == wait) _codeWait = null;
    if (ok) tools?.askCode(false);
    return ok;
  }

  Future<void> _checkCode(String code) async {
    final wait = _codeWait;
    final current = tools;
    if (wait == null || wait.isCompleted || current == null) return;
    final sealed = HostUiPrefs.read(_codeKey);
    Uint8List? secret;
    try {
      if (sealed is String) {
        secret = await SystemTools.unprotect(base64Decode(sealed));
      }
    } catch (_) {}
    if (wait.isCompleted || current != tools) return;
    if (secret == null) {
      // Chiave illeggibile: mai aprire per questo.
      addLog('Chiave della verifica in due passaggi illeggibile: rifiuto.');
      wait.complete(false);
      return;
    }
    if (_codeGuard.check(secret, code)) {
      addLog('Codice di verifica corretto.');
      wait.complete(true);
    } else if (_codeGuard.locked) {
      addLog('Troppi codici sbagliati: verifica ferma per 5 minuti.');
      wait.complete(false);
    } else {
      current.askCode(true, wrong: true);
    }
  }

  // --- Lavagna e desktop ---

  void _draw(WhiteboardStroke? stroke) {
    if (stroke == null) {
      unawaited(SystemTools.clearDrawing());
      return;
    }
    if (!_sessionAllowed || !allowRemoteInput) return;
    _lastActivityAt = _clock();
    unawaited(SystemTools.draw(_monitor, stroke));
  }

  void setPlainDesktop(bool on) {
    plainDesktop = on;
    HostUiPrefs.write('plain_desktop', on);
    if (!on) {
      unawaited(_restoreDesktop());
    } else if (_streaming) {
      unawaited(_plainDesktop());
    }
    notifyListeners();
  }

  Future<void> _plainDesktop() async {
    if (!plainDesktop || !await SystemTools.wallpaper(false)) return;
    HostUiPrefs.write('wallpaper_off', true);
    // Sessione finita mentre lo si toglieva.
    if (!_streaming) await _restoreDesktop();
  }

  Future<void> _restoreDesktop() async {
    if (HostUiPrefs.read('wallpaper_off') != true) return;
    if (await SystemTools.wallpaper(true)) {
      HostUiPrefs.write('wallpaper_off', null);
    }
  }

  /// Chiude una sessione dimenticata aperta.
  void _checkIdle() {
    final minutes = permissions.idleMinutes;
    if (minutes <= 0 || _kcp == null || !_sessionWasOpen) return;
    if (tools?.transfers.busy == true) _lastActivityAt = _clock();
    if (_clock().difference(_lastActivityAt).inSeconds < minutes * 60) return;
    addLog('Nessuna attività da $minutes minuti: chiudo la sessione.');
    _closePeerSession(notifyRemote: true, reason: 'inattiva');
  }

  void setPermissions(void Function(HostPermissions p) change) {
    change(permissions);
    HostUiPrefs.write('permissions', permissions.toJson());
    if (!permissions.privacy && (_screenHidden || _inputBlocked)) {
      _screenHidden = _inputBlocked = false;
      unawaited(SystemTools.privacy(hide: false, block: false));
    }
    unawaited(_sendInfo());
    notifyListeners();
  }

  Future<void> _sendInfo() async {
    final current = tools;
    if (current == null || !_sessionAllowed) return;
    final monitors = await SystemTools.monitors();
    final macs = await SystemTools.macs();
    final autostart = await SystemTools.hasAutostart();
    if (_disposed || current != tools) return;
    current.sendInfo(
      RemoteInfo(
        name: Platform.localHostname,
        os: 'Windows',
        version: '2.4.0',
        permissions: permissions,
        macs: macs,
        monitors: monitors,
        monitor: _monitor.isNotEmpty || monitors.isEmpty
            ? _monitor
            : monitors.first.name,
        canBrowse: permissions.files,
        screenHidden: _screenHidden,
        inputBlocked: _inputBlocked,
        caps: const {RemoteCaps.system, RemoteCaps.draw, RemoteCaps.sleep},
        autostart: autostart,
      ),
    );
  }

  Future<String?> _runCommand(String name, Map<String, dynamic> args) async {
    if (!_sessionAllowed) return 'refused';
    if (name == RemoteCommand.monitor) {
      final wanted = args['name'];
      final monitors = await SystemTools.monitors();
      if (wanted is! String || !monitors.any((m) => m.name == wanted)) {
        return 'notfound';
      }
      await _showMonitor(wanted);
      return null;
    }
    if (!await _trusted()) return 'refused';
    addLog('Comando dal controller: $name');
    _lastActivityAt = _clock();
    switch (name) {
      case RemoteCommand.sleep:
        // La risposta deve partire prima che la rete si spenga.
        Timer(
          const Duration(milliseconds: 700),
          () => unawaited(SystemTools.suspend()),
        );
        return null;
      case RemoteCommand.endTask:
        final target = args['pid'];
        final program = args['name'];
        if (target is! int || program is! String) return 'notfound';
        return await SystemTools.endProcess(target, program) ? null : 'io';
      case RemoteCommand.lock:
        return await SystemTools.lock() ? null : 'io';
      case RemoteCommand.taskManager:
        return await SystemTools.run('taskmgr.exe') ? null : 'io';
      case RemoteCommand.restart:
        return _shutdown(['/r', '/t', '10']);
      case RemoteCommand.shutdown:
        return _shutdown(['/s', '/t', '10']);
      case RemoteCommand.signOut:
        return _shutdown(['/l']);
      case RemoteCommand.cancelShutdown:
        return _shutdown(['/a']);
      case RemoteCommand.privacy:
        final hide = args['hide'] == true;
        final block = args['block'] == true;
        final ok = await SystemTools.privacy(
          hide: hide,
          block: block,
          text: tr(
            'Assistenza in corso. Ctrl+Alt+Q per riprendere il controllo.',
          ),
        );
        // Sessione chiusa nel frattempo: niente deve restare attivo.
        if (_kcp == null) {
          unawaited(SystemTools.privacy(hide: false, block: false));
          return 'offline';
        }
        _screenHidden = ok && hide;
        _inputBlocked = ok && block;
        unawaited(_sendInfo());
        notifyListeners();
        return ok ? null : 'unsupported';
    }
    return 'unsupported';
  }

  static Future<String?> _shutdown(List<String> args) async {
    final result = await Process.run('shutdown.exe', args);
    return result.exitCode == 0 ? null : 'io';
  }

  Future<void> _showMonitor(String name) async {
    if (name == _monitor) return;
    _monitor = name;
    await _bridge.setMonitor(name);
    unawaited(_sendInfo());
    if (_streaming) await _restartVideoPipeline();
  }

  /// Vero quando chi controlla vede nero questo schermo o blocca l'input.
  bool get privacyActive => _screenHidden || _inputBlocked;

  void _closeTools(String reason) {
    answerApproval(false);
    final wait = _codeWait;
    _codeWait = null;
    if (wait != null && !wait.isCompleted) wait.complete(false);
    _askingSession = false;
    unawaited(SystemTools.clearDrawing());
    unawaited(_restoreDesktop());
    if (_sessionWasOpen && _sessionAllowed) {
      // Chi chiude da qui è davanti al PC: non va chiuso fuori.
      if (permissions.lockAtEnd && reason != 'locale') {
        unawaited(SystemTools.lock());
      }
      _endedTimer?.cancel();
      if (reason == 'timeout') {
        // Rete caduta: chi stava lavorando ha il tempo di ricollegarsi.
        _endedTimer = Timer(const Duration(minutes: 4), () {
          if (!_disposed && _kcp == null) onSessionEnded?.call();
        });
      } else {
        onSessionEnded?.call();
      }
    }
    final access = _access;
    if (access != null && _sessionWasOpen) {
      access.seconds = _clock().difference(access.at).inSeconds;
      if (access.outcome == 'open') access.outcome = 'closed';
      accessLog.add(access);
    }
    _access = null;
    _sessionWasOpen = false;
    tools?.dispose();
    tools = null;
    _link?.dispose();
    _link = null;
    _sessionAllowed = true;
    _toolsAllowed = false;
    _toolsRefusedAt = null;
    if (_screenHidden || _inputBlocked) {
      _screenHidden = _inputBlocked = false;
      unawaited(SystemTools.privacy(hide: false, block: false));
    }
    if (_monitor.isNotEmpty) {
      _monitor = '';
      unawaited(_bridge.setMonitor(''));
    }
  }

  /// La sessione ha davvero agganciato il controller (per il registro).
  bool _sessionWasOpen = false;

  /// Manda un messaggio dell'app, cifrato se il canale lo è.
  KcpSendResult _sendApp(
    KcpSession kcp,
    Uint8List message, {
    bool keyframe = false,
    bool fec = false,
  }) {
    final link = _link;
    if (link == null || !link.secure) {
      return kcp.send(message, keyframe: keyframe, fec: fec);
    }
    final result = kcp.send(link.seal(message), keyframe: keyframe, fec: fec);
    if (result == KcpSendResult.accepted) link.sealedSent();
    return result;
  }

  /// Apre cattura ed encoder mentre i due dispositivi si stanno agganciando
  /// (la password è già stata verificata dal server): sono ~200-300 ms che
  /// altrimenti si aspetterebbero a connessione fatta. Nessun frame parte
  /// finché [_startStreamingToPeer] non prende in carico la pipeline.
  void _prewarmVideo() {
    final ffmpeg = _ffmpegPathOverride ?? _encoder.ffmpegPath;
    if (ffmpeg == null || _streaming || _usingNativeVideo || _prewarm != null) {
      return;
    }
    // Il codec che il controller chiederà quasi certamente: quello dell'ultima
    // sessione o, la prima volta, quello di "Auto".
    final codec = _lastStreamCodec != 0
        ? _lastStreamCodec
        : _hevcEncoder
        ? RvProtocol.codecH265
        : RvProtocol.codecH264;
    _prewarmFormat = (codec, streamMaxWidth, streamMaxHeight);
    _prewarm = _nativeVideo.start(
      ffmpegPath: ffmpeg,
      codec: codec,
      bitrateKbps: targetBitrateKbps,
      fps: targetFps,
      maxWidth: streamMaxWidth,
      maxHeight: streamMaxHeight,
    );
  }

  /// Vero se la pipeline avviata in anticipo è utilizzabile così com'è.
  Future<bool> _adoptPrewarmedVideo(int gen) async {
    final prewarm = _prewarm;
    if (prewarm == null) return false;
    final ok = await prewarm;
    if (gen != _streamGen || _disposed) return false;
    _prewarm = null;
    if (!ok) return false;
    if (_prewarmFormat != (selectedCodec, streamMaxWidth, streamMaxHeight)) {
      await _nativeVideo.stop();
      return false;
    }
    _nativeVideo.updateBitrate(targetBitrateKbps);
    _nativeVideo.setTargetFps(targetFps);
    // Il controller può partire solo da un keyframe.
    _dropUntilKeyframe = true;
    _lastIdrRequestAt = _clock();
    _nativeVideo.requestKeyframe();
    return true;
  }

  Future<void> _startAudioToPeer(int gen) async {
    // Audio del PC (loopback WASAPI -> AAC). Parte con la sessione e resta
    // attivo anche quando l'encoder video si riavvia per un cambio codec.
    final ffmpeg = _ffmpegPathOverride ?? _encoder.ffmpegPath;
    if (ffmpeg == null || _nativeAudio.isRunning) return;
    final ok = await _nativeAudio.start(ffmpegPath: ffmpeg);
    if (_kcp == null || _disposed) {
      // Sessione chiusa mentre l'audio partiva: non lasciarlo acceso.
      if (ok) unawaited(_nativeAudio.stop());
      return;
    }
    addLog(
      ok
          ? 'Audio del PC attivo (AAC stereo 128 kbps)'
          : 'Audio del PC non disponibile',
    );
  }

  Future<void> _startStreamingToPeer() async {
    // Una sola pipeline per sessione: avviarla due volte (es. P2P + Relay)
    // creava due encoder e due loop di cattura in parallelo.
    if (_streaming || !_transmitAllowed) return;
    _streaming = true;
    unawaited(_plainDesktop());
    final gen = _streamGen;
    // NON azzerare _frameSeq: il telefono scarta i frame con numero minore o
    // uguale all'ultimo visto. Azzerarlo a ogni riavvio della pipeline (cambio
    // codec, fps, bitrate) faceva scartare tutti i frame nuovi per minuti:
    // era la causa degli "0 fps per un sacco di tempo" dopo il cambio codec.
    _dropUntilKeyframe = false;
    _decoderFpsCap = 0;
    _keyframeAllowanceBytes = 0;
    _keyframeBudgetUntil = DateTime.fromMillisecondsSinceEpoch(0);
    _startClipboardWatcher();

    // Percorso preferito: cattura + encoding nativi (zero copie dal Dart).
    final ffmpeg = _ffmpegPathOverride ?? _encoder.ffmpegPath;
    _lastStreamCodec = selectedCodec;
    if (ffmpeg != null) {
      final adopted = _adoptPrewarmedVideo(gen);
      // L'audio parte in parallelo: prima il video aspettava che fosse pronto.
      unawaited(adopted.then((_) => _startAudioToPeer(gen)));
      final ok =
          await adopted ||
          (gen == _streamGen &&
              !_disposed &&
              await _nativeVideo.start(
                ffmpegPath: ffmpeg,
                codec: selectedCodec,
                bitrateKbps: targetBitrateKbps,
                fps: targetFps,
                maxWidth: streamMaxWidth,
                maxHeight: streamMaxHeight,
                monitor: _monitor,
              ));
      if (gen != _streamGen || _disposed) {
        // Sessione chiusa o riaperta mentre la pipeline partiva: non lasciare
        // un encoder orfano acceso.
        if (ok) unawaited(_nativeVideo.stop());
        return;
      }
      if (ok) {
        _usingNativeVideo = true;
        if (_decoderFpsCap > 0) _nativeVideo.setFpsCap(_decoderFpsCap);
        addLog(
          'Pipeline video nativa attiva '
          '(${streamMaxWidth}x$streamMaxHeight, '
          '$targetFps fps, $targetBitrateKbps kbps)',
        );
        return;
      }
    }

    // Fallback: pipeline Dart (capture via method channel + encoder Dart).
    _usingNativeVideo = false;
    addLog('Pipeline video Dart (fallback)');
    await _encoder.forceKeyframe();
    _startCaptureLoop();
  }

  Future<void> _restartVideoPipeline() async {
    _debugRestarts++;
    _zeroFpsSeconds = 0;
    final gen = ++_streamGen;
    _stopCaptureLoop();
    if (_usingNativeVideo) {
      await _nativeVideo.stop();
      _usingNativeVideo = false;
    }
    await _encoder.stop();
    if (gen != _streamGen) return;
    _streaming = false;
    if (!_disposed && _kcp != null) {
      await _startStreamingToPeer();
      notifyListeners();
    }
  }

  /// Byte che possono stare in coda senza costruire ritardo percepibile:
  /// ~250 ms di video più mezzo bandwidth-delay product. Dopo un keyframe
  /// accettato si aggiunge la sua dimensione per ~1,2 s: a 1080p un IDR può
  /// valere 250 ms di banda e senza tolleranza farebbe scartare i P-frame
  /// subito dopo, innescando una tempesta di nuovi IDR.
  int get _inFlightBudgetBytes {
    final effective = _pacerBitrateKbps > 0
        ? _pacerBitrateKbps
        : targetBitrateKbps;
    final bytesPerSecond = (effective * 1000) / 8.0;
    final rttMs = (_kcp?.rttMs ?? 40).clamp(5, 400);
    final bdpBytes = bytesPerSecond * rttMs / 1000.0;
    var budget = bytesPerSecond * 0.25 + bdpBytes * 0.5;
    if (_clock().isBefore(_keyframeBudgetUntil)) {
      budget += _keyframeAllowanceBytes;
    }
    return budget.round().clamp(24000, 1600000);
  }

  void _startCaptureLoop() {
    if (_captureRunning) return;
    _captureRunning = true;
    _captureGeneration++;
    unawaited(_runCaptureLoop(_captureGeneration));
  }

  Future<void> _runCaptureLoop(int generation) async {
    while (_captureRunning &&
        generation == _captureGeneration &&
        !_disposed &&
        _kcp != null) {
      final target = 1000.0 / targetFps.clamp(5, 60);
      final sw = Stopwatch()..start();
      try {
        final kcp = _kcp;
        if (kcp != null) {
          // Controllo di congestione: se in volo c'è più di quanto la rete
          // riesca a smaltire, saltiamo la cattura. Meglio perdere un frame
          // adesso che accumulare ritardo crescente sul telefono.
          if (kcp.pendingSendBytes > _inFlightBudgetBytes) {
            _droppedForCongestion++;
            await Future<void>.delayed(const Duration(milliseconds: 2));
            continue;
          }
          final frame = await _bridge.captureFrame();
          final captureMs = sw.elapsedMilliseconds;
          if (frame != null) {
            captureBackend = frame.backend;
            await _encoder.encodeBgraFrame(
              bgraBytes: frame.bgraBytes,
              width: frame.width,
              height: frame.height,
            );
            _perfCaptureMs += captureMs;
            _perfFrames++;
          }
        }
      } catch (e) {
        addLog('Errore cattura schermo: $e');
      }
      final remaining = target - sw.elapsedMilliseconds;
      _loopMs += sw.elapsedMilliseconds;
      _loopCount++;
      if (_loopCount >= 30) {
        addLog(
          'PERF iter=${(_loopMs / _loopCount).round()}ms '
          'capture=${_perfFrames > 0 ? (_perfCaptureMs / _perfFrames).round() : 0}ms '
          'in=$_perfFrames out=$_encodedSinceLog '
          'drop=$_droppedForCongestion '
          'queue=${_kcp?.pendingSendSegments ?? 0}',
        );
        _loopMs = 0;
        _loopCount = 0;
        _perfCaptureMs = 0;
        _perfFrames = 0;
        _encodedSinceLog = 0;
      }
      if (remaining > 1) {
        await Future<void>.delayed(Duration(milliseconds: remaining.round()));
      } else {
        await Future<void>.delayed(Duration.zero);
      }
    }
    _captureRunning = false;
  }

  void _stopCaptureLoop() {
    _captureRunning = false;
    _captureGeneration++;
    _captureTimer?.cancel();
    _captureTimer = null;
  }

  void _onEncodedAudioFrame(Uint8List payload, int ptsUs) {
    final kcp = _kcp;
    if (kcp == null || !_streamAudio) return;
    // L'audio non si scarta mai per congestione: sono ~300 byte ogni 21 ms e
    // interromperlo produce un buco udibile. Se la coda è piena il frame viene
    // rifiutato dal trasporto e pazienza.
    _sendApp(kcp, RvProtocol.encodeAudioFrame(ptsUs: ptsUs, payload: payload));
  }

  void _onEncodedVideoPacket(EncodedVideoPacket pkt) {
    final kcp = _kcp;
    if (kcp == null || _prewarm != null) return;
    // Il numero di sequenza si consuma per OGNI frame prodotto dall'encoder,
    // anche se poi viene scartato. Se un frame viene saltato senza consumare
    // il numero, il telefono non vede il buco e decodifica i P-frame successivi
    // sopra riferimenti mancanti: da lì le sovrapposizioni.
    final int seq = _frameSeq++;

    final nowUs = _clock().microsecondsSinceEpoch;
    final pts = pkt.ptsUs ?? nowUs;
    if (pkt.ptsUs != null) {
      final lat = (nowUs - pts) / 1000.0;
      if (lat >= 0 && lat < 10000) {
        _encodeLatencyMs = _encodeLatencyMs == 0
            ? lat
            : _encodeLatencyMs * 0.8 + lat * 0.2;
      }
    }

    // QoS: se la rete non smaltisce quello che l'encoder produce, il frame non
    // va accodato (diventerebbe solo ritardo sul telefono). Un P-frame però
    // non è decodificabile senza i precedenti: appena uno viene scartato si
    // smette di inviare la catena rotta e si aspetta un IDR. Inviare i P-frame
    // successivi era la causa delle sovrapposizioni sul telefono (il decoder
    // li applicava sopra riferimenti mancanti). È la politica di Moonlight.
    if (_dropUntilKeyframe && !pkt.isKeyframe) {
      _droppedForCongestion++;
      _requestEncoderKeyframe();
      return;
    }

    final appMsg = RvProtocol.encodeVideoFrame(
      codec: pkt.codec,
      isKeyframe: pkt.isKeyframe,
      width: pkt.width,
      height: pkt.height,
      frameSeq: seq,
      ptsUs: pts,
      payload: pkt.payload,
    );
    if (appMsg.length > _largestFrameBytes) {
      _largestFrameBytes = appMsg.length;
    }

    // Limite del singolo messaggio KCP (255 frammenti): un frame oltre il
    // limite non è congestione. Si scarta e si chiede un nuovo IDR; il log
    // registra dimensione e codec per capire quale encoder sfora.
    final maxMsgBytes =
        kcp.maxMessageBytes -
        (_link?.secure == true ? SessionLink.overhead : 0);
    if (appMsg.length > maxMsgBytes) {
      _droppedForOversize++;
      _dropUntilKeyframe = true;
      final nowLog = _clock();
      if (nowLog.difference(_lastOversizeLogAt).inSeconds >= 1) {
        _lastOversizeLogAt = nowLog;
        addLog(
          'Frame video oltre il limite KCP: ${appMsg.length} byte '
          '(massimo $maxMsgBytes, codec=${pkt.codec}); chiesto nuovo IDR.',
        );
      }
      _requestEncoderKeyframe();
      return;
    }

    // Budget comprensivo del nuovo messaggio. Dopo un keyframe accettato la
    // sua tolleranza resta una riserva esplicita per gli IDR.
    if (!pkt.isKeyframe) {
      if (kcp.pendingSendBytes + appMsg.length > _inFlightBudgetBytes) {
        _droppedForCongestion++;
        _dropUntilKeyframe = true;
        _requestEncoderKeyframe();
        return;
      }
    } else if (kcp.maxQueuedBytes > 0 &&
        kcp.pendingSendBytes + appMsg.length > kcp.maxQueuedBytes) {
      // Riserva IDR: il keyframe passa solo se sta nel tetto duro del
      // trasporto; altrimenti si aspetta che la coda si svuoti.
      _droppedForCongestion++;
      _dropUntilKeyframe = true;
      _requestEncoderKeyframe();
      return;
    }

    // Un keyframe viaggia con un burst limitato: fermo nella coda del pacer
    // bloccherebbe tutta la catena per decine di ms (scatto ogni 2 s).
    final result = _sendApp(kcp, appMsg, keyframe: pkt.isKeyframe, fec: true);
    if (result == KcpSendResult.accepted) {
      if (pkt.isKeyframe) {
        // IDR inviato: la catena di riferimenti è di nuovo completa.
        _dropUntilKeyframe = false;
        // Tolleranza keyframe sia nel QoS Dart sia nel controllo FPS nativo.
        _keyframeAllowanceBytes = appMsg.length;
        _keyframeBudgetUntil = _clock().add(const Duration(milliseconds: 1200));
        _nativeVideo.noteKeyframe(appMsg.length);
      }
      _framesEncodedInWindow++;
      _encodedSinceLog++;
      // Comunica subito la coda all'encoder nativo: il controllo di
      // congestione deve reagire in millisecondi, non ogni secondo.
      _nativeVideo.updateQueueDepth(kcp.inFlightSegments);
    } else if (result == KcpSendResult.tooLarge) {
      _droppedForOversize++;
      _dropUntilKeyframe = true;
      _requestEncoderKeyframe();
    } else {
      // Rifiutato dal trasporto (coda piena): stesso trattamento del QoS.
      // Anche l'IDR rifiutato rompe la catena: non inviare P-frame finché
      // non passa un IDR.
      _droppedForCongestion++;
      _dropUntilKeyframe = true;
      _requestEncoderKeyframe();
    }
  }

  void _startClipboardWatcher() {
    _clipboardTimer?.cancel();
    _clipboardTimer = Timer.periodic(const Duration(milliseconds: 900), (
      _,
    ) async {
      if (!syncClipboard || _kcp == null) return;
      final current = await _bridge.getClipboard();
      if (current.isNotEmpty && current != _lastClipboardText) {
        _lastClipboardText = current;
        final kcp = _kcp;
        if (kcp != null) {
          _sendApp(kcp, RvProtocol.encodeClipboardSync(current));
        }
      }
    });
  }

  void _onKcpAppMessage(Uint8List raw) {
    if (raw.isEmpty) return;
    _lastPeerKcpAt = _clock();
    _sessionWasOpen = true;
    final link = _link;
    final msg = link == null ? raw : link.open(raw);
    if (msg == null || msg.isEmpty) return;
    if (link != null && !link.secure && _encryptedOnly) {
      // Chi conosce la cifratura si presenta prima di ogni altro messaggio.
      addLog(
        'Controller senza cifratura rifiutato (impostazione di sicurezza).',
      );
      _access?.outcome = 'refused';
      _closePeerSession(notifyRemote: true, reason: 'sicurezza');
      return;
    }
    final msgType = msg[0];
    final bd = ByteData.sublistView(msg);

    switch (msgType) {
      case RvProtocol.msgInputEvent:
        if (!allowRemoteInput || !_sessionAllowed || msg.length < 11) return;
        _lastActivityAt = _clock();
        final kind = bd.getUint8(1);
        final xNorm = bd.getUint16(2, Endian.big);
        final yNorm = bd.getUint16(4, Endian.big);
        final code = bd.getInt32(6, Endian.big);
        final modifiers = bd.getUint8(10);
        String text = '';
        if (kind == 7 && msg.length > 13) {
          final txtLen = bd.getUint16(11, Endian.big);
          if (13 + txtLen <= msg.length) {
            text = utf8.decode(
              msg.sublist(13, 13 + txtLen),
              allowMalformed: true,
            );
          }
        }
        _bridge.injectInput(
          kind: kind,
          xNorm: xNorm,
          yNorm: yNorm,
          code: code,
          modifiers: modifiers,
          text: text,
        );
        break;

      case RvProtocol.msgStreamControl:
        if (msg.length < 6) return;
        final action = bd.getUint8(1);
        final value = bd.getInt32(2, Endian.big);
        switch (action) {
          case RvProtocol.ctrlRequestKeyframePli:
            // Solo l'encoder: prima una PLI rifaceva anche l'init DXGI.
            _requestEncoderKeyframe();
            break;
          case RvProtocol.ctrlSetCodecVp9:
            addLog('Controller ha richiesto switch codec -> VP9');
            updateStreamSettings(codec: RvProtocol.codecVp9);
            break;
          case RvProtocol.ctrlSetCodecH264:
            final hevc = value == RvProtocol.codecHintHevcOk && _hevcEncoder;
            addLog(
              hevc
                  ? 'Codec automatico: H.265 (meno banda a pari qualità)'
                  : 'Controller ha richiesto switch codec -> H.264',
            );
            updateStreamSettings(
              codec: hevc ? RvProtocol.codecH265 : RvProtocol.codecH264,
            );
            break;
          case RvProtocol.ctrlSetCodecH265:
            addLog('Controller ha richiesto switch codec -> H.265');
            updateStreamSettings(codec: RvProtocol.codecH265);
            break;
          case RvProtocol.ctrlSetCodecAv1:
            addLog('Controller ha richiesto switch codec -> AV1');
            updateStreamSettings(codec: RvProtocol.codecAv1);
            break;
          case RvProtocol.ctrlSetTargetBitrateKbps:
            if (value >= 300 && value <= 20000) {
              updateStreamSettings(bitrateKbps: value);
            }
            break;
          case RvProtocol.ctrlSetTargetFps:
            if (value >= 5 && value <= 60) {
              updateStreamSettings(fps: value);
            }
            break;
          case RvProtocol.ctrlDecoderBusy:
            if (value >= 10 && value <= 60) {
              _decoderFpsCap = value;
              _nativeVideo.setFpsCap(value);
              addLog(
                'Il decoder del controller è lento: FPS limitati a $value '
                '(risoluzione corrente: ${streamMaxHeight}p)',
              );
            }
            break;
          case RvProtocol.ctrlSetMaxResolution:
            if (value == 1080 || value == 720 || value == 480 || value == 360) {
              unawaited(_applyStreamResolution(value));
            }
            break;
          case RvProtocol.ctrlSetAudioEnabled:
            if (value == 0 || value == 1) _streamAudio = value == 1;
            break;
          case RvProtocol.ctrlSetFecGroup:
            if (value >= 0 && value <= 16) {
              _peerSupportsFec = value >= 2;
              // Si parte spenta: la parità costa banda e serve solo quando la
              // rete perde davvero pacchetti.
              _fecGroup = 0;
              _applyFec();
              addLog(
                _peerSupportsFec
                    ? 'Il dispositivo remoto supporta il recupero FEC (gruppo $value)'
                    : 'Il dispositivo remoto non supporta il recupero FEC',
              );
            }
            break;
        }
        break;

      case RvProtocol.msgClipboardSync:
        if (!syncClipboard || !_sessionAllowed || msg.length < 3) return;
        final len = bd.getUint16(1, Endian.big);
        if (3 + len <= msg.length) {
          final text = utf8.decode(
            msg.sublist(3, 3 + len),
            allowMalformed: true,
          );
          if (text.isNotEmpty && text != _lastClipboardText) {
            _lastClipboardText = text;
            _bridge.setClipboard(text);
            addLog(
              'Appunti sincronizzati dal dispositivo remoto (${text.length} caratteri)',
            );
          }
        }
        break;
    }

    // Il controller ha parlato (StreamControl con codec/bitrate/fps): solo
    // ora si avvia la pipeline video, una volta sola e col codec giusto.
    if (!_streaming &&
        _kcp != null &&
        connectionState != HostConnectionState.punching &&
        connectionState != HostConnectionState.offline) {
      _streamWhenAllowed();
    }
  }

  void disconnectActiveClient() {
    _closePeerSession(notifyRemote: true, reason: 'locale');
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
    _disconnectRetryTimer = Timer.periodic(const Duration(milliseconds: 300), (
      timer,
    ) {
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
    });
  }

  void _cancelDisconnectRetries() {
    _disconnectRetryTimer?.cancel();
    _disconnectRetryTimer = null;
    _disconnectRetryRemaining = 0;
  }

  @visibleForTesting
  void debugHandleDatagram(Datagram dg) => _handleDatagram(dg);

  void _closePeerSession({
    required bool notifyRemote,
    String reason = 'locale',
  }) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession =
        remotePeerId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == HostConnectionState.punching ||
        connectionState == HostConnectionState.connectedP2pLan ||
        connectionState == HostConnectionState.connectedP2pWan ||
        connectionState == HostConnectionState.connectedRelay;
    if (!hadSession) return;
    _lastCloseReason = reason;
    if (_activeSessionId != null && remotePeerId != null) {
      _lifecycle.markClosed(
        SessionOwner(
          role: SessionRole.host,
          generation: _sessionGen,
          peerId: remotePeerId,
          sessionId: _activeSessionId,
          convId: activeConvId,
          attemptId: _activeAttemptId,
        ),
      );
    }
    _streamGen++;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _readyFallbackTimer?.cancel();
    _readyFallbackTimer = null;
    _streaming = false;
    _peerSupportsFec = false;
    _fecGroup = 0;
    _decoderFpsCap = 0;
    streamMaxWidth = 1920;
    streamMaxHeight = 1080;
    _streamAudio = true;
    // Rilascia i tasti/pulsanti ancora premuti sul PC controllato: se il
    // controller sparisce non riceverebbe mai i KeyUp.
    unawaited(_bridge.releaseInput());
    _stopCaptureLoop();
    if (_nativeAudio.isRunning) {
      unawaited(_nativeAudio.stop());
    }
    if (_usingNativeVideo || _prewarm != null) {
      _usingNativeVideo = false;
      _prewarm = null;
      unawaited(_nativeVideo.stop());
    }
    _clipboardTimer?.cancel();
    _clipboardTimer = null;
    _encoder.stop();

    if (notifyRemote &&
        myDeviceId != null &&
        remotePeerId != null &&
        _activeSessionId != null &&
        _activeSessionId != 0 &&
        _transportAvailable &&
        _resolvedServerIp != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: myDeviceId!,
        targetId: remotePeerId!,
        sessionId: _activeSessionId!,
      );
      _sendDisconnectPacket(disc);
      _startDisconnectRetries(disc);
    }

    _closeTools(reason);
    _kcp?.dispose();
    _kcp = null;
    _lastPeerKcpAt = _clock();
    _zeroFpsSeconds = 0;
    remotePeerId = null;
    activeConvId = null;
    _activeSessionId = null;
    _activeAttemptId = 0;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    liveFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;
    droppedFps = 0;
    captureMsAvg = 0.0;
    _lastClipboardText = '';

    if (_transportAvailable && myDeviceId != null) {
      connectionState = HostConnectionState.readyOnline;
    } else {
      connectionState = HostConnectionState.offline;
    }
    notifyListeners();
  }

  Future<void> stopHost({
    bool silent = false,
    bool notifyRemote = false,
  }) async {
    _closePeerSession(notifyRemote: notifyRemote, reason: 'locale');
    _cancelDisconnectRetries();
    _registerRetryTimer?.cancel();
    _registerRetryTimer = null;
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
    _meshIpTimer?.cancel();
    _meshIpTimer = null;
    connectionState = HostConnectionState.offline;
    if (!silent) {
      addLog('Servizio PC Host arrestato.');
      notifyListeners();
    }
  }

  @visibleForTesting
  void debugSetFakeTransport(bool enabled) {
    _fakeTransport = enabled;
    if (enabled) {
      _sendQueue?.clear();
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

  @visibleForTesting
  void debugClearSent() => _debugSent.clear();

  @visibleForTesting
  int get debugSentCount => _debugSent.length;

  @visibleForTesting
  ({InternetAddress address, int port, Uint8List data}) debugSentAt(int i) =>
      _debugSent[i];

  @visibleForTesting
  void debugSetClock(DateTime Function() clock) => _clock = clock;

  @visibleForTesting
  void debugSetServer(InternetAddress ip) => _resolvedServerIp = ip;

  @visibleForTesting
  void debugSetFfmpegPath(String? path) => _ffmpegPathOverride = path;

  @visibleForTesting
  void debugSetSession({
    int? myDeviceId,
    int? remotePeerId,
    int? activeConvId,
    int? activeSessionId,
    HostConnectionState? state,
    bool? useRelay,
    InternetAddress? peerDirectIp,
    int? peerDirectPort,
    KcpSession? kcp,
    bool? streaming,
    bool? usingNativeVideo,
    DateTime? lastPeerKcpAt,
  }) {
    if (myDeviceId != null) this.myDeviceId = myDeviceId;
    if (remotePeerId != null) this.remotePeerId = remotePeerId;
    if (activeConvId != null) this.activeConvId = activeConvId;
    if (activeSessionId != null) _activeSessionId = activeSessionId;
    if (state != null) connectionState = state;
    if (useRelay != null) _useRelay = useRelay;
    if (peerDirectIp != null) _peerDirectIp = peerDirectIp;
    if (peerDirectPort != null) _peerDirectPort = peerDirectPort;
    if (kcp != null) _kcp = kcp;
    if (streaming != null) _streaming = streaming;
    if (usingNativeVideo != null) _usingNativeVideo = usingNativeVideo;
    if (lastPeerKcpAt != null) _lastPeerKcpAt = lastPeerKcpAt;
  }

  @visibleForTesting
  KcpSession? get debugKcp => _kcp;

  @visibleForTesting
  int get debugRestartCount => _debugRestarts;

  @visibleForTesting
  bool get debugStreaming => _streaming;

  @visibleForTesting
  int? get debugActiveSessionId => _activeSessionId;

  @visibleForTesting
  bool get debugUseRelay => _useRelay;

  @visibleForTesting
  bool get debugReadyFallbackActive => _readyFallbackTimer?.isActive ?? false;

  @visibleForTesting
  DateTime get debugLastPeerKcpAt => _lastPeerKcpAt;

  @visibleForTesting
  bool get debugPunchTimerActive => _punchTimer?.isActive ?? false;

  @visibleForTesting
  bool get debugRelayTimerActive => _relayTimer?.isActive ?? false;

  @visibleForTesting
  bool get debugTimersCleared =>
      !(_readyFallbackTimer?.isActive ?? false) &&
      !(_relayTimer?.isActive ?? false) &&
      !(_punchTimer?.isActive ?? false);

  @visibleForTesting
  bool get debugUsingNativeVideo => _usingNativeVideo;

  @visibleForTesting
  int get debugZeroFpsSeconds => _zeroFpsSeconds;

  @visibleForTesting
  void debugSetZeroFpsSeconds(int value) => _zeroFpsSeconds = value;

  @visibleForTesting
  void debugStartRelayRetry(int convId, int sessionId) =>
      _startRelayRetry(convId, sessionId);

  @visibleForTesting
  void debugRunStatsTick() => _statsTick();

  @visibleForTesting
  void debugHandleEncodedVideo(EncodedVideoPacket pkt) =>
      _onEncodedVideoPacket(pkt);

  @visibleForTesting
  Future<void> debugStartStreaming() => _startStreamingToPeer();

  @override
  void dispose() {
    _disposed = true;
    _queueReportTimer?.cancel();
    _queueReportTimer = null;
    _meshIpTimer?.cancel();
    _meshIpTimer = null;
    stopHost(silent: true, notifyRemote: true);
    _endedTimer?.cancel();
    super.dispose();
  }
}
