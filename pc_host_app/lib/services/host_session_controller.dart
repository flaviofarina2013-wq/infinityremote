import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../audio/native_audio_pipeline.dart';
import '../native/native_host_bridge.dart';
import '../network/kcp_transport.dart';
import '../network/udp_send_queue.dart';
import '../network/udp_socket_tuning.dart';
import '../protocol/rv_protocol.dart';
import '../video/native_video_pipeline.dart';
import '../video/video_encoder.dart';
import 'diag_log.dart';

enum HostConnectionState {
  offline,
  registering,
  readyOnline,
  punching,
  connectedP2pLan,
  connectedP2pWan,
  connectedRelay,
}

class HostSessionController extends ChangeNotifier {
  final NativeHostBridge _bridge = NativeHostBridge();
  late final RealtimeVideoEncoder _encoder;
  late final NativeVideoPipeline _nativeVideo;
  late final NativeAudioPipeline _nativeAudio;

  RawDatagramSocket? _udpSocket;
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
  int? _lastAckUna;
  DateTime _lastAckAt = DateTime.now();
  /// Ultimo pacchetto KCP ricevuto dal controller: se non arriva nulla per
  /// 8 s il controller è sparito (chiuso o rete caduta) e la sessione va
  /// chiusa, anche se un DisconnectNotify è andato perso.
  DateTime _lastPeerKcpAt = DateTime.now();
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
  InternetAddress? _peerDirectIp;
  int? _peerDirectPort;
  bool _useRelay = false;
  KcpSession? _kcp;
  bool _streaming = false;
  /// Generazione della sessione video: un avvio asincrono partito per una
  /// sessione vecchia non deve riattivare la pipeline in una sessione nuova
  /// (o dopo la chiusura).
  int _streamGen = 0;

  int selectedCodec = RvProtocol.codecH264;
  int targetBitrateKbps = 8000;
  /// Bitrate che il pacer deve usare: segue quello effettivo dell'encoder
  /// (che il controllo di congestione può abbassare), non il target utente.
  int _pacerBitrateKbps = 0;
  int targetFps = 60;
  bool allowRemoteInput = true;
  bool syncClipboard = true;

  int _frameSeq = 0;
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
  bool _disposed = false;
  int _perfCaptureMs = 0;
  int _perfFrames = 0;
  int _loopMs = 0;
  int _loopCount = 0;
  int _encodedSinceLog = 0;
  int _droppedForCongestion = 0;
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
        _nativeVideo.updateQueueDepth(kcp.pendingSendSegments);
      }
    });
    _loadOrCreatePersistentToken();
  }

  String get formattedDeviceId => myDeviceId != null
      ? RvProtocol.formatDeviceId(myDeviceId!)
      : '--- --- ---';

  String get encoderStatusLabel => _encoder.activeEncoderLabel;

  void addLog(String msg) {
    final now = DateTime.now();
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

  Future<InternetAddress> _detectLocalLanIp() async {    try {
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
      if (myDeviceId != null || _udpSocket == null) {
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
      if (_udpSocket == null || _resolvedServerIp == null) return;
      final stalePong =
          _lastPongAt == null ||
          DateTime.now().difference(_lastPongAt!).inSeconds > 45;
      if (myDeviceId != null) {
        // Il keep-alive va spedito SEMPRE: prima, se il pong tardava, si
        // smetteva di mandare il ping e il server ci dava per offline.
        final ping = RvProtocol.encodeHeartbeatPing(
          deviceId: myDeviceId!,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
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
      final kcpNow = _kcp;
      liveFps = kcpNow != null ? _framesEncodedInWindow.toDouble() : 0.0;
      liveBitrateMbps =
          kcpNow != null ? (_bytesSentInWindow * 8.0) / 1000000.0 : 0.0;
      liveRttMs = kcpNow?.rttMs ?? 0;
      captureMsAvg = _perfFrames > 0 ? _perfCaptureMs / _perfFrames : 0.0;
      droppedFps = _droppedForCongestion;
      _droppedForCongestion = 0;
      _perfFrames = 0;
      _perfCaptureMs = 0;
      _framesEncodedInWindow = 0;
      _bytesSentInWindow = 0;
      _nativeVideo.updateQueueDepth(kcpNow?.pendingSendSegments ?? 0);
      _nativeVideo.updateRtt(kcpNow?.rttMs ?? 0);
      _updateAdaptiveFec();
      _checkPeerAlive();
      _sendClockSync();
      // Watchdog: se la pipeline nativa è attiva ma non esce nessun frame
      // per 5 secondi (encoder bloccato), si riavvia da sola.
      if (_usingNativeVideo && kcpNow != null) {
        _zeroFpsSeconds = liveFps < 0.5 ? _zeroFpsSeconds + 1 : 0;
        if (_zeroFpsSeconds >= 5) {
          _zeroFpsSeconds = 0;
          addLog('Video fermo da 5s: riavvio della pipeline video.');
          unawaited(_restartVideoPipeline());
        }
      } else {
        _zeroFpsSeconds = 0;
      }
      if (_usingNativeVideo && _kcp != null) {
        final q = _sendQueue;
        addLog(
          'NATIVE fps=$liveFps queue=${_kcp!.pendingSendSegments} '
          'rtt=$liveRttMs enc=${_encodeLatencyMs.round()}ms '
          'rtx=${_kcp!.packetsRetransmitted} '
          '(rto=${_kcp!.rtoResends} fast=${_kcp!.fastResends}) '
          'pkt=${_kcp!.packetsSent} '
          'una=${_kcp!.sendUna} nxt=${_kcp!.sendNxt} '
          'sbuf=${_kcp!.sendBufLen} squ=${_kcp!.sendQueueLen} '
          'wnd=${_kcp!.remoteWindow} '
          'tx=[ok=${q?.sent ?? 0} retry=${q?.retries ?? 0} '
          'drop=${q?.dropped ?? 0} pend=${q?.queued ?? 0}]',
        );
      }
      notifyListeners();
    });
  }

  /// Sincronizza l'orologio del telefono col nostro: senza questo la latenza
  /// mostrata è sbagliata (i due orologi non sono allineati).
  void _sendClockSync() {
    final kcp = _kcp;
    if (kcp == null) return;
    kcp.send(
      RvProtocol.encodeClockSync(DateTime.now().millisecondsSinceEpoch),
    );
  }

  /// Se il telefono sparisce (app chiusa, Wi-Fi caduto) continuare a
  /// ritrasmettere non ha senso: dopo 4 s senza progressi di ACK chiudiamo.
  void _checkPeerAlive() {
    final kcp = _kcp;
    if (kcp == null) {
      _lastAckUna = null;
      return;
    }
    // Liveness vera: il controller risponde al clock sync ogni secondo. Se
    // non arriva più nulla l'host chiude la sessione invece di restare
    // "collegato" a encodificare nel vuoto (e mostrare fps finti).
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
    // Finestra remota a 0 = il telefono è vivo ma non ha spazio: sta
    // decodificando. Chiudere la sessione qui era un errore (su un telefono
    // lento il video si fermava per sempre).
    final peerBusy = kcp.remoteWindow == 0;
    // 25 s: con jitter (Wi-Fi, VPN mesh, relay) una pausa lunga non è una
    // sessione morta, e chiuderla per errore costa un hole-punch completo.
    if (stuck && !peerBusy && elapsed.inSeconds >= 25) {
      addLog('Peer non risponde da ${elapsed.inSeconds}s: chiudo la sessione.');
      _lastAckUna = null;
      _closePeerSession(notifyRemote: false);
    }
  }

  /// Tiene sotto controllo l'indirizzo della VPN mesh: se Tailscale viene
  /// attivata dopo l'avvio dell'app (o cambia indirizzo) ci si riregistra al
  /// server con il nuovo indirizzo, senza dover riavviare nulla.
  void _watchMeshVpnIp() {
    _meshIpTimer?.cancel();
    _meshIpTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (_udpSocket == null) return;
      final detected = (await _detectMeshVpnIp())?.address ?? '';
      if (detected == myRemoteIp) return;
      myRemoteIp = detected;
      addLog(
        myRemoteIp.isEmpty
            ? 'VPN mesh non attiva: il telefono userà l\'indirizzo LAN.'
            : 'VPN mesh rilevata: $myRemoteIp (accessibile da fuori casa)',
      );
      if (_udpSocket == null) {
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
    if (_udpSocket == null || _resolvedServerIp == null) return;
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
    _sendQueue!.send(pkt, _resolvedServerIp!, serverPort);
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
            _lastPongAt = DateTime.now();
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
          _lastPongAt = DateTime.now();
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
          if (relayData.sessionId != 0 &&
              relayData.sessionId == _activeSessionId &&
              relayData.sourceId == remotePeerId) {
            _lastPeerKcpAt = DateTime.now();
            _useRelay = true;
            if (connectionState == HostConnectionState.punching) {
              connectionState = HostConnectionState.connectedRelay;
              _notifyPeerChannelReady();
              notifyListeners();
            }
            _kcp?.input(relayData.kcpFrame);
          }
          break;

        case DisconnectNotifyPacket disc:
          if (disc.sessionId != 0 &&
              disc.sessionId == _activeSessionId &&
              disc.sourceId == remotePeerId &&
              _kcp != null &&
              connectionState != HostConnectionState.punching) {
            addLog(
              'Il controller remoto (${RvProtocol.formatDeviceId(disc.sourceId)}) si e disconnesso.',
            );
            _closePeerSession(notifyRemote: false);
          }
          // Durante il punching (o senza KCP) il notify è rimasto in volo da
          // una sessione precedente: ignorarlo, altrimenti si chiude e si
          // riapre in continuazione.
          break;

        case ConnectErrPacket err:
          if (err.errorCode == RvProtocol.errUpdateRequired) {
            addLog(
              'Dispositivo non aggiornato: aggiorna PC Host e controller all\'ultima versione.',
            );
          }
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
        _lastPeerKcpAt = DateTime.now();
        // Se il relay è attivo non si torna al diretto: il cambio continuo
        // tra i due canali faceva perdere pacchetti e riavviava lo stream.
        if (!_useRelay) {
          _peerDirectIp = dg.address;
          _peerDirectPort = dg.port;

          final isLan = _isPrivateIp(dg.address.address);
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
        }
        _kcp?.input(data);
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
    addLog('NAT simmetrico rilevato: passaggio automatico a KCP Relay...');
    _relayTimer = Timer.periodic(const Duration(milliseconds: 300), (timer) {
      if (_udpSocket == null ||
          activeConvId != convId ||
          _activeSessionId != sessionId ||
          connectionState == HostConnectionState.connectedP2pLan ||
          connectionState == HostConnectionState.connectedP2pWan ||
          connectionState == HostConnectionState.connectedRelay) {
        timer.cancel();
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
        _sendQueue!.send(req, _resolvedServerIp!, serverPort);
      } catch (e) {
        addLog('Invio RelayOpenReq fallito: $e');
      }
    });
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
    // PUNCH ripetuto per la stessa sessione (il controller ritenta finché non
    // riceve risposta): non chiudere e ricreare il tunnel, era la causa dello
    // sfarfallio. Basta rinnovare un probe al peer.
    if (punch.convId == activeConvId &&
        punch.peerId == remotePeerId &&
        punch.sessionId == _activeSessionId &&
        _kcp != null &&
        connectionState != HostConnectionState.offline) {
      return;
    }
    _closePeerSession(notifyRemote: false);
    remotePeerId = punch.peerId;
    activeConvId = punch.convId;
    _activeSessionId = punch.sessionId;
    _useRelay = false;
    connectionState = HostConnectionState.punching;
    // FEC e tetto FPS valgono per la sessione appena chiusa: si riparte da
    // zero e si aspetta che il nuovo controller li dichiari.
    _peerSupportsFec = false;
    _fecGroup = 0;
    _decoderFpsCap = 0;

    addLog(
      'Richiesta connessione da ${RvProtocol.formatDeviceId(punch.peerId)} | ConvID=${punch.convId} | SessionId=${punch.sessionId}',
    );

    _kcp = KcpSession(
      convId: punch.convId,
      outputCallback: _sendKcpDatagram,
      onMessageReceived: _onKcpAppMessage,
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
    _applySendBudget();
    _applyFec();
    _lastAckUna = null;
    _lastAckAt = DateTime.now();
    _lastPeerKcpAt = DateTime.now();
    _zeroFpsSeconds = 0;

    int attempts = 0;
    _punchTimer?.cancel();
    _relayTimer?.cancel();
    _relayTimer = null;
    _punchTimer = Timer.periodic(const Duration(milliseconds: 120), (timer) {
      attempts++;
      if (_udpSocket == null ||
          activeConvId != punch.convId ||
          _activeSessionId != punch.sessionId) {
        timer.cancel();
        return;
      }
      if (connectionState == HostConnectionState.connectedP2pLan ||
          connectionState == HostConnectionState.connectedP2pWan ||
          connectionState == HostConnectionState.connectedRelay) {
        timer.cancel();
        return;
      }

      final probe = ByteData(KcpSession.headerSize);
      probe.setUint32(0, punch.convId, Endian.little);
      probe.setUint8(4, KcpSession.cmdWask);
      probe.setUint16(6, 512, Endian.little);
      final bytes = probe.buffer.asUint8List();

      if (punch.peerLanPort > 0 && punch.peerLanIp.address != '0.0.0.0') {
        _sendQueue!.send(bytes, punch.peerLanIp, punch.peerLanPort);
      }
      if (punch.peerPublicPort > 0 && punch.peerPublicIp.address != '0.0.0.0') {
        _sendQueue!.send(bytes, punch.peerPublicIp, punch.peerPublicPort);
      }

      if (attempts >= 10) {
        timer.cancel();
        _startRelayRetry(punch.convId, punch.sessionId);
      }
    });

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
    final now = DateTime.now();
    final dPkt = kcp.packetsSent - _lastPktCount;
    final dRtx = kcp.packetsRetransmitted - _lastRtxCount;
    _lastPktCount = kcp.packetsSent;
    _lastRtxCount = kcp.packetsRetransmitted;
    if (dRtx > 0) _lastLossAt = now;

    var next = _fecGroup;
    if (dRtx > 0 && dPkt > 0) {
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
    final now = DateTime.now();
    if (now.difference(_lastIdrRequestAt).inMilliseconds < 350) return;
    _lastIdrRequestAt = now;
    if (_usingNativeVideo) {
      _nativeVideo.requestKeyframe();
    } else {
      unawaited(_encoder.forceKeyframe());
    }
  }

  void _sendKcpDatagram(Uint8List datagram) {
    if (_udpSocket == null) return;
    _bytesSentInWindow += datagram.length;

    if (!_useRelay && _peerDirectIp != null && _peerDirectPort != null) {
      _sendQueue!.send(datagram, _peerDirectIp!, _peerDirectPort!);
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
      _sendQueue!.send(wrapped, _resolvedServerIp!, serverPort);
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
    Timer(const Duration(milliseconds: 1500), () {
      if (_disposed ||
          _kcp == null ||
          activeConvId != conv ||
          _activeSessionId != session) {
        return;
      }
      if (!_streaming) unawaited(_startStreamingToPeer());
    });
  }

  Future<void> _startStreamingToPeer() async {
    // Una sola pipeline per sessione: avviarla due volte (es. P2P + Relay)
    // creava due encoder e due loop di cattura in parallelo.
    if (_streaming) return;
    _streaming = true;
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

    // Audio del PC (loopback WASAPI -> AAC). Parte con la sessione e resta
    // attivo anche quando l'encoder video si riavvia per un cambio codec.
    final audioFfmpeg = _encoder.ffmpegPath;
    if (audioFfmpeg != null && !_nativeAudio.isRunning) {
      final audioOk = await _nativeAudio.start(ffmpegPath: audioFfmpeg);
      if (gen != _streamGen || _disposed) {
        // Sessione chiusa mentre l'audio partiva: non lasciarlo acceso.
        if (audioOk) unawaited(_nativeAudio.stop());
        return;
      }
      addLog(
        audioOk
            ? 'Audio del PC attivo (AAC stereo 128 kbps)'
            : 'Audio del PC non disponibile',
      );
    }

    // Percorso preferito: cattura + encoding nativi (zero copie dal Dart).
    final ffmpeg = _encoder.ffmpegPath;
    if (ffmpeg != null) {
      final ok = await _nativeVideo.start(
        ffmpegPath: ffmpeg,
        codec: selectedCodec,
        bitrateKbps: targetBitrateKbps,
        fps: targetFps,
        maxWidth: NativeVideoPipeline.captureWidth,
        maxHeight: NativeVideoPipeline.captureHeight,
      );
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
          '(${NativeVideoPipeline.captureWidth}x${NativeVideoPipeline.captureHeight}, '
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
    if (DateTime.now().isBefore(_keyframeBudgetUntil)) {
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
    if (kcp == null) return;
    // L'audio non si scarta mai per congestione: sono ~300 byte ogni 21 ms e
    // interromperlo produce un buco udibile. Se la coda è piena il frame viene
    // rifiutato dal trasporto e pazienza.
    kcp.send(RvProtocol.encodeAudioFrame(ptsUs: ptsUs, payload: payload));
  }

  void _onEncodedVideoPacket(EncodedVideoPacket pkt) {
    final kcp = _kcp;
    if (kcp == null) return;
    // Il numero di sequenza si consuma per OGNI frame prodotto dall'encoder,
    // anche se poi viene scartato. Se un frame viene saltato senza consumare
    // il numero, il telefono non vede il buco e decodifica i P-frame successivi
    // sopra riferimenti mancanti: da lì le sovrapposizioni.
    final int seq = _frameSeq++;

    final nowUs = DateTime.now().microsecondsSinceEpoch;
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
    if (!pkt.isKeyframe && kcp.pendingSendBytes > _inFlightBudgetBytes) {
      _droppedForCongestion++;
      _dropUntilKeyframe = true;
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

    // Un keyframe viaggia con un burst limitato: fermo nella coda del pacer
    // bloccherebbe tutta la catena per decine di ms (scatto ogni 2 s).
    if (kcp.send(appMsg, keyframe: pkt.isKeyframe, fec: true)) {
      if (pkt.isKeyframe) {
        // IDR inviato: la catena di riferimenti è di nuovo completa.
        _dropUntilKeyframe = false;
        // Tolleranza keyframe sia nel QoS Dart sia nel controllo FPS nativo.
        _keyframeAllowanceBytes = appMsg.length;
        _keyframeBudgetUntil = DateTime.now().add(
          const Duration(milliseconds: 1200),
        );
        _nativeVideo.noteKeyframe(appMsg.length);
      }
      _framesEncodedInWindow++;
      _encodedSinceLog++;
      // Comunica subito la coda all'encoder nativo: il controllo di
      // congestione deve reagire in millisecondi, non ogni secondo.
      _nativeVideo.updateQueueDepth(kcp.sendBufLen);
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
        _kcp?.send(RvProtocol.encodeClipboardSync(current));
      }
    });
  }

  void _onKcpAppMessage(Uint8List msg) {
    if (msg.isEmpty) return;
    _lastPeerKcpAt = DateTime.now();
    final msgType = msg[0];
    final bd = ByteData.sublistView(msg);

    switch (msgType) {
      case RvProtocol.msgInputEvent:
        if (!allowRemoteInput || msg.length < 11) return;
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
            addLog('Controller ha richiesto switch codec -> H.264');
            updateStreamSettings(codec: RvProtocol.codecH264);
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
                '(la risoluzione resta 1920x1080)',
              );
            }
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
        if (!syncClipboard || msg.length < 3) return;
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
      unawaited(_startStreamingToPeer());
    }
  }

  void disconnectActiveClient() {
    _closePeerSession(notifyRemote: true);
  }

  void _closePeerSession({required bool notifyRemote}) {
    // Chiusura unica e idempotente: se non c'e' una sessione aperta non si
    // invia nulla, non si ferma nulla e non si tocca lo stato.
    final hadSession = remotePeerId != null ||
        activeConvId != null ||
        _activeSessionId != null ||
        _kcp != null ||
        connectionState == HostConnectionState.punching ||
        connectionState == HostConnectionState.connectedP2pLan ||
        connectionState == HostConnectionState.connectedP2pWan ||
        connectionState == HostConnectionState.connectedRelay;
    if (!hadSession) return;
    _streamGen++;
    _punchTimer?.cancel();
    _punchTimer = null;
    _relayTimer?.cancel();
    _relayTimer = null;
    _streaming = false;
    _peerSupportsFec = false;
    _fecGroup = 0;
    _decoderFpsCap = 0;
    _stopCaptureLoop();
    if (_nativeAudio.isRunning) {
      unawaited(_nativeAudio.stop());
    }
    if (_usingNativeVideo) {
      _usingNativeVideo = false;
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
        _udpSocket != null &&
        _resolvedServerIp != null) {
      final disc = RvProtocol.encodeDisconnectNotify(
        sourceId: myDeviceId!,
        targetId: remotePeerId!,
        sessionId: _activeSessionId!,
      );
      _sendQueue!.send(disc, _resolvedServerIp!, serverPort);
    }

    _kcp?.dispose();
    _kcp = null;
    _lastAckUna = null;
    _lastAckAt = DateTime.now();
    _lastPeerKcpAt = DateTime.now();
    _zeroFpsSeconds = 0;
    remotePeerId = null;
    activeConvId = null;
    _activeSessionId = null;
    _peerDirectIp = null;
    _peerDirectPort = null;
    _useRelay = false;
    liveFps = 0;
    liveBitrateMbps = 0;
    liveRttMs = 0;

    if (_udpSocket != null && myDeviceId != null) {
      connectionState = HostConnectionState.readyOnline;
    } else {
      connectionState = HostConnectionState.offline;
    }
    notifyListeners();
  }

  Future<void> stopHost({bool silent = false, bool notifyRemote = false}) async {
    _closePeerSession(notifyRemote: notifyRemote);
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

  @override
  void dispose() {
    _disposed = true;
    _queueReportTimer?.cancel();
    _queueReportTimer = null;
    _meshIpTimer?.cancel();
    _meshIpTimer = null;
    stopHost(silent: true);
    super.dispose();
  }
}

