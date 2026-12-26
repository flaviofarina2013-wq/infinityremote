import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'kcp_fec.dart';

/// Motore KCP ARQ a bassa latenza (compatibile binariamente con standard ikcp).
///
/// Rispetto a un KCP "puro" aggiunge le tre cose che rendono stabile il frame
/// rate su reti con jitter (Wi-Fi, VPN mesh, relay), le stesse che fanno
/// Moonlight/Sunshine e il pacer di WebRTC:
///
/// 1. **Pacing** (RFC 8085 §3.1.6): un frame non esce come una raffica alla
///    velocità della linea. Le raffiche riempiono i buffer del kernel e, su
///    WireGuard/Tailscale, la coda interna del tunnel: da lì perdite a
///    raffica, ritrasmissioni e frame rate che oscilla.
/// 2. **Finestra adattiva**: la finestra era fissa a 48 segmenti (≈64 KB). La
///    banda utilizzabile non può superare finestra/RTT: sopra i ~40 ms di RTT
///    (VPN mesh, relay, WAN) 64 KB non bastano nemmeno per 8 Mbps e la coda
///    non si svuota mai. Ora la finestra è almeno il bandwidth-delay product.
/// 3. **Coda limitata**: quando la rete non tiene il passo i messaggi nuovi
///    vengono *rifiutati* invece di accodarsi (il chiamante scarta il frame),
///    così la latenza resta piatta invece di crescere fino al timeout.
/// Esito di [KcpSession.send]. Distingue la coda piena (congestione) dal
/// messaggio oltre il limite di frammenti (dimensione): il chiamante puo'
/// cosi' trattare i due casi in modo diverso.
enum KcpSendResult { accepted, empty, tooLarge, queueFull }

class KcpSession {
  static const int cmdPush = 81;
  static const int cmdAck = 82;
  static const int cmdWask = 83;
  static const int cmdWins = 84;
  /// Segmento di parità FEC: `sn` = primo SN coperto, `frg` = quanti
  /// segmenti copre, `una` = `frg` del primo segmento coperto (per ricostruire
  /// il numero di frammento di quello perso).
  static const int cmdFec = 85;
  static const int headerSize = 24;

  final int convId;
  final int mtu;
  final int intervalMs;
  final int fastResend;
  final bool noCwnd;
  final void Function(Uint8List datagram) outputCallback;
  final void Function(Uint8List message)? onMessageReceived;

  /// Finestra di invio iniziale (segmenti da ≈1326 B). Vale finché l'app non
  /// comunica il bitrate con [setSendBudget]: dopo, la finestra è calcolata
  /// dal bandwidth-delay product.
  static const int sndWndMax = 48;

  /// Limiti della finestra adattiva.
  static const int _minAdaptiveWnd = 24;
  static const int _lanMinWnd = 96;
  static const int _maxAdaptiveWnd = 256;

  /// Finestra di burst del pacer: quanti millisecondi di dati possono
  /// accumularsi come credito. A 60 fps un frame vale ~17 ms di flusso: con
  /// una finestra più corta il frame si fermava a metà e la parte restante
  /// usciva al tick successivo, quindi ogni frame arrivava al telefono con
  /// qualche ms di ritardo variabile (micro-scatti anche con la rete libera).
  static const int _pacerBurstMs = 20;

  /// Credito extra massimo concesso a un keyframe. Un IDR è 3-8 volte un
  /// P-frame: con il solo budget del pacer impiegava decine di ms a uscire e,
  /// siccome KCP consegna in ordine, il video si fermava per tutto quel tempo.
  /// Il burst però deve essere proporzionale alla banda: 48 KB fissi su un
  /// collegamento da 1 Mbps sono 0,4 s di dati buttati in rete in un colpo,
  /// cioè perdite e ritrasmissioni proprio sul keyframe.
  static const int _keyframeBurstMaxBytes = 48 * 1024;

  /// Finestra di ricezione annunciata al peer (in segmenti).
  /// Deve poter contenere un intero frame: con 1200 B per segmento 256
  /// segmenti coprono ~300 KB, cioè il massimo di un keyframe 1080p (limitato
  /// dall'encoder a 250 KB). Se la finestra è più piccola il ricevente non
  /// riesce a riassemblare il frame e la sessione si blocca.
  static const int rcvWndSize = 256;

  late final int mss;
  int _sndUna = 0;
  int _sndNxt = 0;
  int _rcvNxt = 0;
  int _rmtWnd = sndWndMax;
  final int _cwnd = 256;
  final int _rcvWnd = rcvWndSize;

  int _rxSrtt = 0;
  int _rxRttval = 0;
  int _rxRto = 250;
  // RTO minimo 250 ms: su Tailscale/WAN con RTT 80-130 ms e jitter, 100 ms
  // faceva partire ritrasmissioni inutili (tutte RTO, nessun fast-resend)
  // che riempivano la coda e alzavano la latenza. Il recupero rapido resta
  // affidato a FEC e fast-resend; l'RTO è l'ultima risorsa.
  final int _rxMinRto = 250;

  /// Segmento confermato più "recente": numero e istante di invio. Tutto ciò
  /// che è partito prima e non è ancora confermato è, dopo una tolleranza per
  /// i pacchetti fuori ordine, perso (RACK, RFC 8985).
  bool _anyAck = false;
  int _rackSn = 0;
  int _rackTs = 0;

  /// Tolleranza ai pacchetti fuori ordine (ms). Cresce quando una
  /// ritrasmissione si rivela inutile e cala piano: su reti ordinate il
  /// recupero è immediato, sulle altre non si spreca banda.
  double _reorderMs = 4;
  int _spuriousResends = 0;
  int _lastSendMs = 0;
  bool _probeSent = false;
  int _lastLossMs = -1;
  int _tailProbes = 0;
  bool _flushScheduled = false;

  /// Banda del flusso (byte/ms) da cui dipende il ritmo del pacer.
  double _targetBytesPerMs = 0;
  /// RTT minimo osservato (con risalita lenta): la differenza con l'RTT
  /// attuale è il ritardo in coda, il segnale che usa WebRTC per capire che
  /// la rete è satura prima che i pacchetti si perdano.
  int _rxSrttMin = 0;

  final Queue<_KcpSegment> _sndQueue = Queue();
  final List<_KcpSegment> _sndBuf = [];
  final List<_KcpSegment> _rcvBuf = [];
  final Queue<_KcpSegment> _rcvQueue = Queue();
  final List<int> _ackList = [];

  Timer? _tickTimer;
  int _packetsSent = 0;
  int _packetsRetransmitted = 0;
  int _rtoResends = 0;
  int _fastResends = 0;
  int _bytesSent = 0;

  // --- Pacing e finestra adattiva -----------------------------------------
  /// Byte/ms del flusso video (0 = pacing disattivo). Include già il margine
  /// per i keyframe: è la velocità con cui il pacer fa uscire i byte.
  double _bytesPerMs = 0;
  double _creditBytes = 0;
  int _lastCreditMs = 0;
  int _sndWnd = sndWndMax;

  /// Byte non ancora confermati (coda + in volo): è il segnale di congestione
  /// usato dal chiamante per scartare i frame.
  int _queuedBytes = 0;

  /// Se > 0, [send] rifiuta i messaggi nuovi quando i byte non confermati
  /// superano questo valore. Il chiamante deve scartare il frame: accodarlo
  /// aggiungerebbe solo ritardo.
  int maxQueuedBytes = 0;

  /// Esce esattamente al ritmo di [setSendBudget], senza le accelerazioni
  /// pensate per i frame video: lo usa il canale dei file.
  bool steadyPace = false;

  KcpSession({
    required this.convId,
    required this.outputCallback,
    this.onMessageReceived,
    this.mtu = 1200,
    this.intervalMs = 5,
    this.fastResend = 2,
    this.noCwnd = true,
  }) {
    mss = mtu - headerSize;
    _lastTickAt = _nowMs();
    _tickTimer = Timer.periodic(Duration(milliseconds: intervalMs), (_) {
      final now = _nowMs();
      if (now - _lastTickAt > intervalMs + _busyLagMs) _busyUntil = now + 5;
      _lastTickAt = now;
      flush();
    });
  }

  int get rttMs => _rxSrtt > 0 ? _rxSrtt : _rxRto;
  int get minRttMs => _rxSrttMin > 0 ? _rxSrttMin : rttMs;
  int get queueDelayMs {
    final min = minRttMs;
    return rttMs > min ? rttMs - min : 0;
  }

  // RTT minimo delle ultime 8-16 misure (almeno 60 ms) e degli ultimi 5-10 s.
  static const int _recentSamples = 8;
  int _recentMin = 0, _recentPrev = 0, _recentAt = 0;
  int _recentCount = 0, _lastDelayAt = 0;
  int _baseMin = 0, _basePrev = 0, _baseAt = 0;

  /// Ritardo che resta anche nei momenti migliori: una coda vera lo alza, le
  /// oscillazioni del Wi-Fi o di un telefono occupato no.
  int get standingDelayMs {
    // Con poche misure basta un attimo di fatica del telefono per falsarle.
    if (_recentPrev == 0 && _recentCount < _recentSamples) return 0;
    if (_nowMs() - _lastDelayAt > 500) return 0;
    final recent = _recentPrev > 0 && _recentPrev < _recentMin
        ? _recentPrev
        : _recentMin;
    final base = _basePrev > 0 && _basePrev < _baseMin ? _basePrev : _baseMin;
    return recent > base ? recent - base : 0;
  }

  /// Quanto oscilla il ritardo intorno al suo minimo recente.
  int get delayNoiseMs {
    if (_recentMin == 0) return 0;
    final recent = _recentPrev > 0 && _recentPrev < _recentMin
        ? _recentPrev
        : _recentMin;
    return rttMs > recent ? rttMs - recent : 0;
  }

  // Quando il dispositivo resta indietro (video pesante, grafica) i pacchetti
  // aspettano lui: quel ritardo non è della rete e non va contato.
  static const int _busyLagMs = 20;
  int _lastTickAt = 0, _busyUntil = 0;

  void _trackDelay(int rtt) {
    final now = _nowMs();
    final busy =
        now < _busyUntil || now - _lastTickAt > intervalMs + _busyLagMs;
    if (busy && now - _lastDelayAt < 400) return;
    // Zero vuol dire "nessuna misura".
    final value = rtt < 1 ? 1 : rtt;
    final stale = now - _lastDelayAt > 500;
    _lastDelayAt = now;
    if (stale || (now - _recentAt >= 60 && _recentCount >= _recentSamples)) {
      _recentPrev = stale ? 0 : _recentMin;
      _recentMin = value;
      _recentAt = now;
      _recentCount = 0;
    } else if (value < _recentMin) {
      _recentMin = value;
    }
    _recentCount++;
    if (_baseMin == 0 || now - _baseAt >= 5000) {
      _basePrev = _baseMin;
      _baseMin = value;
      _baseAt = now;
    } else if (value < _baseMin) {
      _baseMin = value;
    }
  }

  /// Dimensione del gruppo FEC (0 = spento). Si attiva solo quando il peer
  /// dichiara di supportarlo e la rete perde pacchetti: su una LAN pulita non
  /// costa banda.
  int fecGroupSize = 0;
  int _msgIdSeq = 0;
  final Map<int, _FecPlan> _fecPlans = {};
  final List<Uint8List> _fecOut = [];
  // Ricezione FEC (usata dal controller PC e dai test): parità in attesa e
  // ultimi segmenti pieni consegnati per ricostruire il segmento mancante.
  final Map<int, _FecEntry> _fecPending = {};
  final ListQueue<_RecentSeg> _recent = ListQueue();
  static const int _recentMax = 512;
  int get packetsSent => _packetsSent;
  int get packetsRetransmitted => _packetsRetransmitted;
  int get rtoResends => _rtoResends;
  int get fastResends => _fastResends;
  int get tailProbes => _tailProbes;
  int get spuriousResends => _spuriousResends;

  /// Ritrasmissioni dovute a perdite vere (senza sonde e falsi allarmi).
  int get lossResends {
    final n = _fastResends + _rtoResends - _spuriousResends;
    return n > 0 ? n : 0;
  }
  int get bytesSent => _bytesSent;
  /// Segmenti non ancora confermati: pacer + dati in volo.
  int get pendingSendSegments => _sndQueue.length + _sndBuf.length;
  int get pendingSendBytes => _queuedBytes;
  int get sendUna => _sndUna;
  int get sendNxt => _sndNxt;
  /// Segmenti nel buffer di invio (finestra): include quelli fermi nel pacer.
  int get sendBufLen => _sndBuf.length;
  int get sendQueueLen => _sndQueue.length;
  /// Dati in volo: segmenti trasmessi almeno una volta e in attesa di ACK.
  int get inFlightSegments {
    var n = 0;
    for (final seg in _sndBuf) {
      if (seg.xmit > 0) n++;
    }
    return n;
  }
  /// Segmenti non ancora trasmessi per credito del pacer o finestra piena.
  int get pacedSegments => pendingSendSegments - inFlightSegments;
  /// Dimensione massima di un singolo messaggio applicativo (255 frammenti).
  int get maxMessageBytes => 255 * mss;
  int get remoteWindow => _rmtWnd;
  int get sendWindow => _sndWnd;

  /// Dimensione attuale di un segmento in byte (header compreso).
  int get segmentBytes => mss + headerSize;

  int _nowMs() => DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;

  /// Dimensiona pacing e finestra sul bitrate del flusso video.
  ///
  /// [bitsPerSecond] è il bitrate target del video. Il ritmo del pacer è un
  /// multiplo che dipende dallo stato della rete, vedi [_updatePace].
  void setSendBudget(int bitsPerSecond) {
    if (bitsPerSecond <= 0) {
      _bytesPerMs = 0;
      _targetBytesPerMs = 0;
      _creditBytes = 0;
      _lastCreditMs = 0;
      _sndWnd = sndWndMax;
      return;
    }
    _targetBytesPerMs = bitsPerSecond / 8000.0;
    _updatePace(_nowMs());
    // Il credito accumulato col bitrate vecchio non deve diventare un burst.
    final cap = _bytesPerMs * _pacerBurstMs + mss + headerSize;
    if (_creditBytes > cap) _creditBytes = cap;
    _recomputeWindow();
  }

  /// Finestra = bandwidth-delay product + 25% di margine, così la finestra non
  /// è mai il collo di bottiglia; il tetto di 256 segmenti evita di costruire
  /// secondi di ritardo su un link che ha rallentato all'improvviso.
  void _recomputeWindow() {
    if (_bytesPerMs <= 0) {
      _sndWnd = sndWndMax;
      return;
    }
    final srtt = (_rxSrtt > 0 ? _rxSrtt : 50).toDouble();
    final bdpBytes = _bytesPerMs * srtt * 1.25;
    final segments = (bdpBytes / (mss + headerSize)).ceil();
    // Su una rete locale l'RTT è di pochi ms e il solo BDP costringerebbe un
    // keyframe a fare molti giri: 100 ms di flusso possono sempre partire.
    final floor = (_targetBytesPerMs * 100 / (mss + headerSize)).ceil().clamp(
      _minAdaptiveWnd,
      _lanMinWnd,
    );
    _sndWnd = segments.clamp(floor, _maxAdaptiveWnd);
  }

  /// Ritmo di uscita dei pacchetti.
  ///
  /// Il tempo per spedire un frame è latenza pura: a 1,5x il bitrate un
  /// keyframe da 100 KB a 4 Mbps impiegava oltre 100 ms anche su una rete
  /// libera. Finché il ritardo in coda è basso si esce molto più in fretta; si
  /// torna prudenti appena la rete mostra di riempirsi.
  void _updatePace(int now) {
    if (_targetBytesPerMs <= 0) return;
    if (steadyPace) {
      _bytesPerMs = _targetBytesPerMs;
      return;
    }
    // Sotto 1 Mbps l'utente ha scelto un profilo per reti lente.
    final fast = _targetBytesPerMs >= 125;
    final congested = queueDelayMs > (minRttMs ~/ 3).clamp(15, 40);
    final recentLoss =
        _lastLossMs >= 0 && _timeDiff(now, _lastLossMs).abs() < 3000;
    double factor;
    double floor;
    if (_rxSrtt > 0 && congested) {
      factor = 1.5;
      floor = 0;
    } else if (_rxSrtt == 0 || recentLoss) {
      factor = 2.5;
      floor = 1500; // 12 Mbps
    } else {
      factor = 4;
      floor = 3750; // 30 Mbps
    }
    final paced = _targetBytesPerMs * factor;
    _bytesPerMs = fast && paced < floor ? floor : paced;
  }

  /// [keyframe] concede un burst limitato al messaggio: da usare per gli IDR,
  /// che altrimenti resterebbero fermi nella coda del pacer.
  KcpSendResult send(
    Uint8List data, {
    bool keyframe = false,
    bool fec = false,
  }) {
    if (data.isEmpty) return KcpSendResult.empty;
    final count = (data.length + mss - 1) ~/ mss;
    if (count > 255) {
      return KcpSendResult.tooLarge;
    }
    // Backpressure: il budget comprende il nuovo messaggio. Con la coda piena
    // un messaggio nuovo diventerebbe solo ritardo: il chiamante scarta il
    // frame e chiede un keyframe (politica Sunshine/Moonlight).
    if (maxQueuedBytes > 0 &&
        _queuedBytes + data.length > maxQueuedBytes) {
      return KcpSendResult.queueFull;
    }

    final msgId = ++_msgIdSeq;
    final List<_KcpSegment> msgSegments = [];
    int offset = 0;
    for (int i = 0; i < count; i++) {
      final size = (data.length - offset) > mss ? mss : (data.length - offset);
      final fragPayload = Uint8List.sublistView(data, offset, offset + size);
      final seg = _KcpSegment(
        conv: convId,
        cmd: cmdPush,
        frg: count - i - 1,
        data: Uint8List.fromList(fragPayload),
      );
      seg.msgId = msgId;
      _sndQueue.add(seg);
      msgSegments.add(seg);
      _queuedBytes += size;
      offset += size;
    }
    if (fec && fecGroupSize >= 2 && count >= 2) {
      // Solo i frammenti pieni partecipano alla parità: il ricevente sa che
      // il segmento ricostruito è lungo [mss]. I gruppi vengono emessi appena
      // i loro segmenti entrano nella finestra, non a fine frame: a 1080p un
      // keyframe può avere 200+ frammenti e la finestra può essere più piccola.
      _fecPlans[msgId] = _FecPlan(
        msgSegments
            .where((s) => s.data.length == mss)
            .toList(growable: false),
        count,
        fecGroupSize,
      );
    }
    _refillCredit(_nowMs());
    if (keyframe && _bytesPerMs > 0) {
      // Burst proporzionale alla banda: 16 ms di flusso, tra 8 e 48 KB.
      final double extra = (_bytesPerMs * 16)
          .clamp(8 * 1024, _keyframeBurstMaxBytes)
          .toDouble();
      final burstCap = _bytesPerMs * _pacerBurstMs + mss + extra;
      _creditBytes += extra;
      if (_creditBytes > burstCap) _creditBytes = burstCap;
    }
    flush();
    return KcpSendResult.accepted;
  }

  void input(Uint8List datagram) {
    if (datagram.length < headerSize) return;
    final bd = ByteData.sublistView(datagram);
    int offset = 0;
    final now = _nowMs();
    final before = _rcvNxt;
    bool hasAck = false;
    bool outOfOrder = false;
    int maxAckSn = 0;

    while (offset + headerSize <= datagram.length) {
      final conv = bd.getUint32(offset, Endian.little);
      if (conv != convId) return;

      final cmd = bd.getUint8(offset + 4);
      final frg = bd.getUint8(offset + 5);
      final wnd = bd.getUint16(offset + 6, Endian.little);
      final ts = bd.getUint32(offset + 8, Endian.little);
      final sn = bd.getUint32(offset + 12, Endian.little);
      final una = bd.getUint32(offset + 16, Endian.little);
      final len = bd.getUint32(offset + 20, Endian.little);
      offset += headerSize;

      if (offset + len > datagram.length) break;

      _rmtWnd = wnd;
      // In cmdFec il campo una contiene il primo frg del gruppo, non un ACK:
      // non va mai passato a _parseUna o scarterebbe segmenti in volo.
      if (cmd != cmdFec) {
        _parseUna(una);
        _shrinkBuf();
      }

      if (cmd == cmdAck) {
        final rtt = _timeDiff(now, ts);
        if (rtt >= 0 && rtt < 10000) {
          _updateRto(rtt);
        }
        if (!_anyAck || _timeDiff(ts, _rackTs) >= 0) {
          _anyAck = true;
          _rackTs = ts;
          _rackSn = sn;
        }
        _checkSpurious(sn, ts, now);
        _parseAck(sn);
        _shrinkBuf();
        if (!hasAck || _timeDiff(sn, maxAckSn) > 0) {
          hasAck = true;
          maxAckSn = sn;
        }
      } else if (cmd == cmdPush) {
        if (_timeDiff(sn, _rcvNxt + _rcvWnd) < 0) {
          _ackList.add(sn);
          _ackList.add(ts);
          if (sn != _rcvNxt) outOfOrder = true;
          if (_timeDiff(sn, _rcvNxt) >= 0) {
            final payload = Uint8List.fromList(
              Uint8List.sublistView(datagram, offset, offset + len),
            );
            _parseData(
              _KcpSegment(
                conv: conv,
                cmd: cmd,
                frg: frg,
                wnd: wnd,
                ts: ts,
                sn: sn,
                una: una,
                data: payload,
              ),
            );
          }
        }
      } else if (cmd == cmdFec) {
        _storeFec(
          sn,
          frg,
          una,
          Uint8List.fromList(Uint8List.sublistView(datagram, offset, offset + len)),
        );
      } else if (cmd == cmdWask) {
        _sendControlPacket(cmdWins, now);
      } else if (cmd == cmdWins) {
        // Finestra remota aggiornata
      }

      offset += len;
    }

    if (hasAck) {
      _parseFastAck(maxAckSn);
      _probeSent = false;
    }

    _tryFecRecover();
    final completed = _deliverReadyMessages();

    // Gli ACK partono subito quando contano (frame completo, buco, molti in
    // attesa) invece che al prossimo tick: il mittente misura l'RTT vero e
    // scopre prima cosa manca. Negli altri casi si raggruppano, per non
    // spedire un pacchetto di conferma ogni pacchetto di dati.
    final ackNow =
        _ackList.isNotEmpty &&
        (completed || outOfOrder || _rcvNxt == before || _ackList.length >= 16);
    // Una conferma libera spazio nella finestra: i dati fermi escono ora.
    if (ackNow || (hasAck && (_sndQueue.isNotEmpty || _sndBuf.isNotEmpty))) {
      _scheduleFlush();
    }
  }

  /// L'ACK riporta l'istante di invio della copia arrivata: se non è quello
  /// dell'ultima spedizione, l'originale era solo in ritardo.
  void _checkSpurious(int sn, int ts, int now) {
    for (final seg in _sndBuf) {
      if (seg.sn != sn) continue;
      if (seg.xmit > 1 && _timeDiff(seg.ts, ts) > 0) {
        _spuriousResends++;
        final needed = _timeDiff(now, ts) - _rxSrtt + 2;
        if (needed > _reorderMs) _reorderMs = needed.toDouble();
        if (_reorderMs > 60) _reorderMs = 60;
      }
      return;
    }
  }

  /// Un solo flush per turno dell'event loop, anche se arrivano molti
  /// datagrammi insieme.
  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    scheduleMicrotask(() {
      _flushScheduled = false;
      if (_tickTimer != null) flush();
    });
  }

  /// Ritorna vero se ha consegnato almeno un messaggio.
  bool _deliverReadyMessages() {
    var delivered = false;
    while (true) {
      // Promuove i segmenti in ordine arrivati fuori sequenza: dopo aver
      // svuotato la coda di consegna la finestra si libera, e senza questa
      // promozione i segmenti gia' in _rcvBuf resterebbero fermi finche' non
      // arriva un nuovo push (con il mittente che li considera gia' ACKati).
      while (_rcvBuf.isNotEmpty &&
          _rcvBuf.first.sn == _rcvNxt &&
          _rcvQueue.length < _rcvWnd) {
        _rcvQueue.add(_rcvBuf.removeAt(0));
        _rcvNxt++;
      }
      if (_rcvQueue.isEmpty) return delivered;
      final first = _rcvQueue.first;
      if (first.frg == 0) {
        _rcvQueue.removeFirst();
        delivered = true;
        onMessageReceived?.call(first.data);
        continue;
      }

      final needed = first.frg + 1;
      if (_rcvQueue.length < needed) return delivered;

      // Controlla che i frammenti siano esattamente needed-1..0: un ultimo
      // pezzo con frg diverso significa messaggio corrotto/incompleto.
      bool complete = true;
      int totalLen = 0;
      int i = 0;
      for (final seg in _rcvQueue) {
        if (i >= needed) break;
        if (seg.frg != needed - 1 - i) {
          complete = false;
          break;
        }
        totalLen += seg.data.length;
        i++;
      }
      if (!complete) {
        // Scarta il primo frammento inutile per non restare bloccati.
        _rcvQueue.removeFirst();
        continue;
      }

      final assembled = Uint8List(totalLen);
      int pos = 0;
      for (int j = 0; j < needed; j++) {
        final seg = _rcvQueue.removeFirst();
        assembled.setRange(pos, pos + seg.data.length, seg.data);
        pos += seg.data.length;
      }
      delivered = true;
      onMessageReceived?.call(assembled);
    }
  }

  /// Accumula il credito del pacer. Il tetto (_pacerBurstMs di dati + un
  /// segmento) fa sì che dopo una pausa non parta una raffica enorme, ma
  /// lascia sempre passare almeno un segmento anche ai bitrate bassi.
  void _refillCredit(int now) {
    if (_bytesPerMs <= 0) return;
    _updatePace(now);
    if (_lastCreditMs == 0) {
      _lastCreditMs = now;
      _creditBytes = _bytesPerMs * _pacerBurstMs;
      return;
    }
    // now e _lastCreditMs sono a 32 bit: la differenza va letta senza segno
    // per non congelare il pacing al wrap (49,7 giorni) o con l'orologio
    // indietro (NTP).
    final dt = (now - _lastCreditMs) & 0xFFFFFFFF;
    if (dt == 0) return;
    // I file recuperano anche le pause più lunghe di un dispositivo occupato.
    final burstMs = steadyPace ? 50 : _pacerBurstMs;
    final cap = _bytesPerMs * burstMs + mss + headerSize;
    if (dt > 0x80000000) {
      _lastCreditMs = now;
      _creditBytes = cap;
      return;
    }
    _lastCreditMs = now;
    _creditBytes += dt * _bytesPerMs;
    if (_creditBytes > cap) _creditBytes = cap;
  }

  void flush() {
    final now = _nowMs();
    _refillCredit(now);
    final out = BytesBuilder(copy: false);

    void flushOut() {
      if (out.isNotEmpty) {
        final pkt = out.takeBytes();
        _packetsSent++;
        _bytesSent += pkt.length;
        outputCallback(pkt);
      }
    }

    final wnd = _wndUnused();

    // Gli ACK escono subito e senza pacing: ritardarli rallenta il peer.
    for (int i = 0; i + 1 < _ackList.length; i += 2) {
      if (out.length + headerSize > mtu) {
        flushOut();
      }
      out.add(
        _encodeHeader(
          cmd: cmdAck,
          frg: 0,
          wnd: wnd,
          ts: _ackList[i + 1],
          sn: _ackList[i],
          una: _rcvNxt,
          len: 0,
        ),
      );
    }
    _ackList.clear();

    final cwndLimit = noCwnd ? _rmtWnd : (_rmtWnd < _cwnd ? _rmtWnd : _cwnd);
    final effectiveWnd = cwndLimit.clamp(1, _sndWnd);
    while (_timeDiff(_sndNxt, _sndUna + effectiveWnd) < 0 &&
        _sndQueue.isNotEmpty) {
      final seg = _sndQueue.removeFirst();
      seg.conv = convId;
      seg.cmd = cmdPush;
      seg.wnd = wnd;
      seg.ts = now;
      seg.sn = _sndNxt++;
      seg.una = _rcvNxt;
      seg.resendTs = now;
      seg.rto = _rxRto;
      seg.fastAck = 0;
      seg.xmit = 0;
      _sndBuf.add(seg);
      final plan = _fecPlans[seg.msgId];
      if (plan != null) plan.pending--;
    }

    _buildFecParity();

    // Coda di un frame persa: nessun pacchetto successivo può rivelarlo e si
    // aspetterebbe l'RTO (250 ms, cioè uno scatto). Dopo due RTT di silenzio
    // si rispedisce l'ultimo segmento: la sua conferma dice cosa manca.
    _KcpSegment? probe;
    if (_rxSrtt > 0 && !_probeSent && _lastSendMs != 0 && _sndBuf.isNotEmpty) {
      final last = _sndBuf.last;
      final wait = 2 * _rxSrtt + (4 * _rxRttval).clamp(10, 100);
      if (last.xmit > 0 &&
          wait < _rxRto &&
          _timeDiff(now, _lastSendMs) >= wait) {
        probe = last;
      }
    }
    final reorderMs = _reorderMs + (_rxRttval >> 1).clamp(0, 20);

    for (final seg in _sndBuf) {
      // Prima si decide *se* il segmento va inviato, poi si consuma il
      // credito del pacer: se il credito è finito non si tocca lo stato del
      // segmento (altrimenti risulterebbe inviato e aspetterebbe un RTO).
      bool needSend = false;
      bool isFastResend = false;
      bool isRtoResend = false;
      if (seg.xmit == 0) {
        needSend = true;
      } else if (_timeDiff(now, seg.resendTs) >= 0) {
        needSend = true;
        isRtoResend = true;
      } else if (fastResend > 0 &&
          _anyAck &&
          _timeDiff(seg.sn, _rackSn) < 0 &&
          _timeDiff(_rackTs, seg.ts) >= 0 &&
          _timeDiff(now, seg.ts) >= _rxSrtt + reorderMs) {
        needSend = true;
        isFastResend = true;
      } else if (identical(seg, probe)) {
        needSend = true;
      }
      if (!needSend) continue;

      final needBytes = headerSize + seg.data.length;
      if (_bytesPerMs > 0 && needBytes > _creditBytes) {
        // Credito esaurito: il resto parte al prossimo tick (5 ms).
        break;
      }
      _creditBytes -= needBytes;

      if (seg.xmit == 0) {
        seg.xmit = 1;
        seg.rto = _rxRto;
        // rtomin evita ritrasmissioni inutili quando l'ACK arriva al limite.
        seg.resendTs = now + seg.rto + (_rxRto >> 3);
      } else {
        seg.xmit++;
        _packetsRetransmitted++;
        if (isFastResend || isRtoResend) {
          _lastLossMs = now;
          _reorderMs = _reorderMs > 4.05 ? _reorderMs - 0.05 : 4;
        } else {
          _probeSent = true;
          _tailProbes++;
        }
        if (isFastResend) {
          _fastResends++;
          seg.fastAck = 0;
          seg.resendTs = now + seg.rto;
        } else if (isRtoResend) {
          _rtoResends++;
          seg.rto += (_rxRto >> 1).clamp(5, 100);
          seg.resendTs = now + seg.rto;
        }
      }

      _lastSendMs = now;
      seg.ts = now;
      seg.wnd = wnd;
      seg.una = _rcvNxt;
      if (out.length + needBytes > mtu) {
        flushOut();
      }
      out.add(
        _encodeHeader(
          cmd: seg.cmd,
          frg: seg.frg,
          wnd: seg.wnd,
          ts: seg.ts,
          sn: seg.sn,
          una: seg.una,
          len: seg.data.length,
        ),
      );
      if (seg.data.isNotEmpty) {
        out.add(seg.data);
      }
    }

    flushOut();

    // I segmenti di parità escono dopo i dati del frame: sono ridondanza,
    // non devono mai ritardare il frame stesso.
    for (final pkt in _fecOut) {
      _packetsSent++;
      _bytesSent += pkt.length;
      outputCallback(pkt);
    }
    _fecOut.clear();
  }

  /// Costruisce i segmenti di parità per i gruppi i cui segmenti sono già
  /// entrati nella finestra di invio (hanno quindi un SN). I gruppi partono
  /// appena pronti, così anche un keyframe 1080p da 200+ frammenti ha la
  /// parità accanto ai primi segmenti invece che solo alla fine del frame.
  void _buildFecParity() {
    if (_fecPlans.isEmpty) return;
    final done = <int>[];
    for (final entry in _fecPlans.entries) {
      final plan = entry.value;
      final full = plan.fullSegments;
      final moved = plan.totalSegments - plan.pending;
      final readyFull = moved < full.length ? moved : full.length;
      while (plan.nextFull + plan.groupSize <= readyFull) {
        _emitFecGroup(full, plan.nextFull, plan.nextFull + plan.groupSize);
        plan.nextFull += plan.groupSize;
      }
      if (plan.pending == 0) {
        // Gruppo finale più corto (es. 20 frammenti con gruppo 8 -> 8+8+4).
        if (full.length - plan.nextFull >= 2) {
          _emitFecGroup(full, plan.nextFull, full.length);
        }
        done.add(entry.key);
      }
    }
    for (final id in done) {
      _fecPlans.remove(id);
    }
  }

  void _emitFecGroup(List<_KcpSegment> full, int start, int end) {
    final group = full.sublist(start, end);
    final parity = KcpFec.parity(
      group.map((s) => s.data).toList(growable: false),
      mss,
    );
    _fecOut.add(
      _encodeFecPacket(
        baseSn: group.first.sn,
        count: group.length,
        firstFrg: group.first.frg,
        parity: parity,
      ),
    );
  }

  Uint8List _encodeFecPacket({
    required int baseSn,
    required int count,
    required int firstFrg,
    required Uint8List parity,
  }) {
    final out = Uint8List(headerSize + parity.length);
    out.setRange(
      0,
      headerSize,
      _encodeHeader(
        cmd: cmdFec,
        frg: count,
        wnd: _wndUnused(),
        ts: _nowMs(),
        sn: baseSn,
        una: firstFrg,
        len: parity.length,
      ),
    );
    out.setRange(headerSize, out.length, parity);
    return out;
  }

  void _sendControlPacket(int cmd, int now) {
    final hdr = _encodeHeader(
      cmd: cmd,
      frg: 0,
      wnd: _wndUnused(),
      ts: now,
      sn: 0,
      una: _rcvNxt,
      len: 0,
    );
    _packetsSent++;
    _bytesSent += hdr.length;
    outputCallback(hdr);
  }

  int _wndUnused() {
    if (_rcvQueue.length < _rcvWnd) {
      return _rcvWnd - _rcvQueue.length;
    }
    return 0;
  }

  void _parseUna(int una) {
    // Solo un una avanti rispetto a _sndUna e non oltre _sndNxt e' valido.
    if (_timeDiff(una, _sndUna) <= 0 || _timeDiff(una, _sndNxt) > 0) return;
    _dropSegments((seg) => _timeDiff(una, seg.sn) > 0);
  }

  void _parseAck(int sn) {
    if (_timeDiff(sn, _sndUna) < 0 || _timeDiff(sn, _sndNxt) >= 0) return;
    _dropSegments((seg) => seg.sn == sn);
  }

  void _dropSegments(bool Function(_KcpSegment seg) test) {
    if (_sndBuf.isEmpty) return;
    _sndBuf.removeWhere((seg) {
      final drop = test(seg);
      if (drop) {
        _queuedBytes -= seg.data.length;
        if (_queuedBytes < 0) _queuedBytes = 0;
      }
      return drop;
    });
  }

  void _parseFastAck(int sn) {
    if (_timeDiff(sn, _sndUna) < 0 || _timeDiff(sn, _sndNxt) >= 0) return;
    for (final seg in _sndBuf) {
      if (_timeDiff(sn, seg.sn) > 0) {
        seg.fastAck++;
      } else {
        break;
      }
    }
  }

  void _shrinkBuf() {
    if (_sndBuf.isNotEmpty) {
      _sndUna = _sndBuf.first.sn;
    } else {
      _sndUna = _sndNxt;
    }
  }

  void _parseData(_KcpSegment newSeg) {
    final sn = newSeg.sn;
    if (_timeDiff(sn, _rcvNxt + _rcvWnd) >= 0 || _timeDiff(sn, _rcvNxt) < 0) {
      return;
    }

    int insertIdx = _rcvBuf.length;
    for (int i = _rcvBuf.length - 1; i >= 0; i--) {
      final cur = _rcvBuf[i];
      if (cur.sn == sn) {
        return;
      }
      if (_timeDiff(sn, cur.sn) > 0) {
        insertIdx = i + 1;
        break;
      }
      insertIdx = i;
    }
    _rcvBuf.insert(insertIdx, newSeg);

    if (newSeg.data.length == mss &&
        !_recent.any((r) => r.sn == newSeg.sn)) {
      _recent.addLast(_RecentSeg(newSeg.sn, newSeg.data));
      while (_recent.length > _recentMax) {
        _recent.removeFirst();
      }
    }

    while (_rcvBuf.isNotEmpty) {
      final head = _rcvBuf.first;
      if (head.sn == _rcvNxt && _rcvQueue.length < _rcvWnd) {
        _rcvBuf.removeAt(0);
        _rcvQueue.add(head);
        _rcvNxt++;
      } else {
        break;
      }
    }
  }

  void _storeFec(int base, int count, int firstFrg, Uint8List parity) {
    if (count < 2 || count > 32 || parity.isEmpty) return;
    _fecPending[base] = _FecEntry(count, firstFrg, parity);
    while (_fecPending.length > 32) {
      _fecPending.remove(_fecPending.keys.first);
    }
  }

  Uint8List? _recentData(int sn) {
    for (final r in _recent) {
      if (r.sn == sn) return r.data;
    }
    return null;
  }

  _KcpSegment? _bufferedSegment(int sn) {
    for (final s in _rcvBuf) {
      if (s.sn == sn) return s;
    }
    return null;
  }

  /// Ricostruisce un segmento perso se in un gruppo FEC ne manca esattamente
  /// uno. Il segmento ricostruito entra nel normale riassemblaggio KCP.
  void _tryFecRecover() {
    if (_fecPending.isEmpty) return;
    for (final base in _fecPending.keys.toList(growable: false)) {
      final entry = _fecPending[base];
      if (entry == null) continue;
      if (_timeDiff(base + entry.count, _rcvNxt) <= 0) {
        _fecPending.remove(base);
        continue;
      }
      int missing = -1;
      bool unrecoverable = false;
      final present = <Uint8List>[];
      for (int i = 0; i < entry.count; i++) {
        final sn = base + i;
        if (_timeDiff(sn, _rcvNxt) < 0) {
          final data = _recentData(sn);
          if (data == null) {
            unrecoverable = true;
            break;
          }
          present.add(data);
        } else {
          final seg = _bufferedSegment(sn);
          if (seg != null) {
            present.add(seg.data);
          } else if (missing < 0) {
            missing = sn;
          } else {
            unrecoverable = true;
            break;
          }
        }
      }
      if (unrecoverable || missing < 0) continue;

      final data = KcpFec.recover(entry.parity, present);
      final frg = entry.firstFrg - (missing - base);
      _fecPending.remove(base);
      if (frg < 0 || frg > 255) continue;
      _parseData(
        _KcpSegment(
          conv: convId,
          cmd: cmdPush,
          frg: frg,
          sn: missing,
          data: data,
        ),
      );
      _tryFecRecover();
      return;
    }
  }

  void _updateRto(int rtt) {
    _trackDelay(rtt);
    if (_rxSrtt == 0) {
      _rxSrtt = rtt;
      _rxRttval = rtt >> 1;
    } else {
      int delta = rtt - _rxSrtt;
      if (delta < 0) delta = -delta;
      _rxRttval = (3 * _rxRttval + delta) >> 2;
      // Il primo campione cade spesso mentre l'altro lato apre il video ed è
      // molto alto: con la media lenta la stima restava sbagliata per secondi.
      _rxSrtt = rtt * 2 < _rxSrtt
          ? (_rxSrtt + rtt) >> 1
          : (7 * _rxSrtt + rtt) >> 3;
      if (_rxSrtt < 1) _rxSrtt = 1;
    }
    final rto = _rxSrtt + (_rxRttval << 2);
    _rxRto = rto.clamp(_rxMinRto, 500);
    if (_rxSrttMin == 0 || rtt < _rxSrttMin) {
      _rxSrttMin = rtt;
    } else if (rtt > _rxSrttMin) {
      // Risalita lenta: un cambio di percorso non deve bloccare la soglia.
      _rxSrttMin++;
    }
    // L'RTT è appena cambiato: la finestra deve seguirlo, altrimenti su un
    // link che rallenta (o su una VPN mesh appena attivata) resta piccola e
    // diventa lei il limite di banda.
    _recomputeWindow();
  }

  int _timeDiff(int later, int earlier) {
    return (later - earlier).toSigned(32);
  }

  Uint8List _encodeHeader({
    required int cmd,
    required int frg,
    required int wnd,
    required int ts,
    required int sn,
    required int una,
    required int len,
  }) {
    final bd = ByteData(headerSize);
    bd.setUint32(0, convId, Endian.little);
    bd.setUint8(4, cmd);
    bd.setUint8(5, frg);
    bd.setUint16(6, wnd, Endian.little);
    bd.setUint32(8, ts, Endian.little);
    bd.setUint32(12, sn, Endian.little);
    bd.setUint32(16, una, Endian.little);
    bd.setUint32(20, len, Endian.little);
    return bd.buffer.asUint8List();
  }

  void dispose() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _sndQueue.clear();
    _sndBuf.clear();
    _rcvBuf.clear();
    _rcvQueue.clear();
    _fecPlans.clear();
    _fecOut.clear();
    _fecPending.clear();
    _recent.clear();
    _queuedBytes = 0;
  }
}

class _FecEntry {
  _FecEntry(this.count, this.firstFrg, this.parity);

  final int count;
  final int firstFrg;
  final Uint8List parity;
}

class _RecentSeg {
  _RecentSeg(this.sn, this.data);

  final int sn;
  final Uint8List data;
}

class _FecPlan {
  _FecPlan(this.fullSegments, this.totalSegments, this.groupSize)
    : pending = totalSegments;

  final List<_KcpSegment> fullSegments;
  final int totalSegments;
  final int groupSize;
  int pending;
  int nextFull = 0;
}

class _KcpSegment {
  int conv;
  int cmd;
  int frg;
  int wnd;
  int ts;
  int sn;
  int una;
  int resendTs = 0;
  int rto = 0;
  int fastAck = 0;
  int xmit = 0;
  int msgId = 0;
  Uint8List data;

  _KcpSegment({
    required this.conv,
    required this.cmd,
    required this.frg,
    this.wnd = 0,
    this.ts = 0,
    this.sn = 0,
    this.una = 0,
    required this.data,
  });
}
