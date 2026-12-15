import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'kcp_fec.dart';

/// Implementazione KCP (ARQ veloce a bassa latenza) in puro Dart,
/// compatibile al 100% con il formato wire standard KCP (24 byte header, Little Endian).
/// Identica a `pc_host_app/lib/network/kcp_transport.dart`.
class KcpSession {
  static const int overhead = 24;
  static const int cmdPush = 81;
  static const int cmdAck = 82;
  static const int cmdWask = 83;
  static const int cmdWins = 84;
  /// Parità FEC: `sn` = primo SN coperto, `frg` = quanti segmenti copre,
  /// `una` = `frg` del primo segmento coperto.
  static const int cmdFec = 85;

  static const int rtoNdl = 30;
  static const int rtoMin = 100;
  static const int rtoDef = 200;
  static const int rtoMax = 60000;

  static const int wndSnd = 48;

  /// Deve contenere un intero frame ricevuto (un keyframe può superare i 200
  /// segmenti): una finestra più piccola blocca il riassemblaggio.
  static const int wndRcv = 256;

  final int conv;
  final void Function(Uint8List datagram) onOutput;

  int mtu;
  late int mss;
  int sndUna = 0;
  int sndNxt = 0;
  int rcvNxt = 0;

  int rxSsthresh = 2;
  int rxRttval = 0;
  int rxSrtt = 0;
  int rxRto = rtoDef;
  int rxMinrto = rtoNdl;

  int sndWnd = wndSnd;
  int rcvWnd = wndRcv;
  int rmtWnd = wndRcv;
  int cwnd = 1;
  int incr = 0;

  int current = 0;
  int interval = 10;
  int tsFlush = 10;
  int fastResend = 2;
  int fastLimit = 5;
  bool noCwnd = true;
  bool streamMode = false;
  int xmit = 0;
  int deadLink = 20;
  bool isDead = false;

  final ListQueue<_KcpSegment> _sndQueue = ListQueue();
  final List<_KcpSegment> _sndBuf = [];
  final List<_KcpSegment> _rcvBuf = [];
  final ListQueue<_KcpSegment> _rcvQueue = ListQueue();
  final List<int> _ackList = []; // coppie [sn, ts]

  /// Parità FEC in attesa: base SN -> (numero segmenti, frg del primo,
  /// parità).
  final Map<int, _FecEntry> _fecPending = {};
  /// Ultimi segmenti pieni consegnati: servono per ricostruire un segmento
  /// perso quando gli altri del gruppo sono già stati consegnati.
  final ListQueue<_RecentSeg> _recent = ListQueue();
  static const int _recentMax = 512;

  late Uint8List _buffer;
  int _probe = 0;
  int _tsProbe = 0;
  int _probeWait = 0;
  bool _updated = false;

  KcpSession({
    required this.conv,
    required this.onOutput,
    this.mtu = 1200,
    this.interval = 10,
    this.fastResend = 2,
    this.noCwnd = true,
  }) {
    mss = mtu - overhead;
    _buffer = Uint8List((mtu + overhead) * 3);
    tsFlush = interval;
  }

  /// Invia una sonda UDP `cmdWask` (24B) utile durante lo hole punching P2P
  void sendWindowProbe() {
    final seg = _KcpSegment(
      conv: conv,
      cmd: cmdWask,
      wnd: _wndUnused(),
      una: rcvNxt,
    );
    final out = Uint8List(overhead);
    seg.encode(out, 0);
    onOutput(out);
  }

  /// Accoda un messaggio applicativo da inviare tramite KCP
  int send(Uint8List data) {
    if (data.isEmpty) return -1;
    int count = data.length <= mss ? 1 : ((data.length + mss - 1) ~/ mss);
    if (count >= wndRcv) return -2;

    int offset = 0;
    for (int i = 0; i < count; i++) {
      final size = min(mss, data.length - offset);
      final seg = _KcpSegment(
        conv: conv,
        cmd: cmdPush,
        frg: streamMode ? 0 : (count - i - 1),
        data: Uint8List.fromList(data.sublist(offset, offset + size)),
      );
      _sndQueue.addLast(seg);
      offset += size;
    }
    return 0;
  }

  int get recvQueueDepth => _rcvQueue.length;
  int get recvBufDepth => _rcvBuf.length;
  int get pendingAcks => _ackList.length ~/ 2;
  int get peekSizeDebug => _peekSize();
  int get firstFrgDebug => _rcvQueue.isEmpty ? -1 : _rcvQueue.first.frg;

  /// Estrae il prossimo messaggio completo riassemblato dal buffer di ricezione
  Uint8List? recv() {
    if (_rcvQueue.isEmpty) return null;
    final peekSize = _peekSize();
    if (peekSize < 0) return null;

    final recover = _rcvQueue.length >= rcvWnd;
    final out = Uint8List(peekSize);
    int offset = 0;

    while (_rcvQueue.isNotEmpty) {
      final seg = _rcvQueue.removeFirst();
      out.setRange(offset, offset + seg.data.length, seg.data);
      offset += seg.data.length;
      if (seg.frg == 0) break;
    }

    while (_rcvBuf.isNotEmpty) {
      final seg = _rcvBuf.first;
      if (seg.sn == rcvNxt && _rcvQueue.length < rcvWnd) {
        _rcvBuf.removeAt(0);
        _rcvQueue.addLast(seg);
        rcvNxt++;
      } else {
        break;
      }
    }

    if (_rcvQueue.length < rcvWnd && recover) {
      _probe |= 2;
    }
    return out;
  }

  int _peekSize() {
    if (_rcvQueue.isEmpty) return -1;
    final first = _rcvQueue.first;
    if (first.frg == 0) return first.data.length;
    if (_rcvQueue.length < first.frg + 1) return -1;

    int length = 0;
    for (final seg in _rcvQueue) {
      length += seg.data.length;
      if (seg.frg == 0) break;
    }
    return length;
  }

  /// Alimenta KCP con un datagramma UDP grezzo ricevuto dal peer o dal relay
  int input(Uint8List data) {
    if (data.length < overhead) return -1;
    final bd = ByteData.sublistView(data);
    final prevUna = sndUna;
    int maxAck = 0;
    int latestTs = 0;
    bool flag = false;
    int offset = 0;

    while (data.length - offset >= overhead) {
      final segConv = bd.getUint32(offset, Endian.little);
      if (segConv != conv) return -1;

      final cmd = bd.getUint8(offset + 4);
      final frg = bd.getUint8(offset + 5);
      final wnd = bd.getUint16(offset + 6, Endian.little);
      final ts = bd.getUint32(offset + 8, Endian.little);
      final sn = bd.getUint32(offset + 12, Endian.little);
      final una = bd.getUint32(offset + 16, Endian.little);
      final len = bd.getUint32(offset + 20, Endian.little);
      offset += overhead;

      if (data.length - offset < len) return -2;
      if (cmd != cmdPush &&
          cmd != cmdAck &&
          cmd != cmdWask &&
          cmd != cmdWins &&
          cmd != cmdFec) {
        return -3;
      }

      rmtWnd = wnd;
      _parseUna(una);
      _shrinkBuf();

      if (cmd == cmdAck) {
        final diff = _timeDiff(current, ts);
        if (diff >= 0) {
          _updateAck(diff);
        }
        _parseAck(sn);
        _shrinkBuf();
        if (!flag) {
          flag = true;
          maxAck = sn;
          latestTs = ts;
        } else if (_timeDiff(sn, maxAck) > 0) {
          maxAck = sn;
          latestTs = ts;
        }
      } else if (cmd == cmdPush) {
        if (_timeDiff(sn, rcvNxt + rcvWnd) < 0) {
          _ackPush(sn, ts);
          if (_timeDiff(sn, rcvNxt) >= 0) {
            final payload = Uint8List.fromList(
              data.sublist(offset, offset + len),
            );
            final seg = _KcpSegment(
              conv: segConv,
              cmd: cmd,
              frg: frg,
              wnd: wnd,
              ts: ts,
              sn: sn,
              una: una,
              data: payload,
            );
            _parseData(seg);
          }
        }
      } else if (cmd == cmdFec) {
        _storeFec(sn, frg, una, data.sublist(offset, offset + len));
      } else if (cmd == cmdWask) {
        _probe |= 1;
      } else if (cmd == cmdWins) {
        // finestra remota aggiornata
      }

      offset += len;
    }

    if (flag) {
      _parseFastack(maxAck, latestTs);
    }
    _tryFecRecover();

    if (_timeDiff(sndUna, prevUna) > 0 && cwnd < rmtWnd) {
      if (cwnd < rxSsthresh) {
        cwnd++;
        incr += mss;
      } else {
        if (incr < mss) incr = mss;
        incr += (mss * mss) ~/ incr + (mss ~/ 16);
        if ((cwnd + 1) * mss <= incr) {
          cwnd = (incr + mss - 1) ~/ (mss > 0 ? mss : 1);
        }
      }
      if (cwnd > rmtWnd) {
        cwnd = rmtWnd;
        incr = rmtWnd * mss;
      }
    }

    return 0;
  }

  void update(int currentMs) {
    current = currentMs;
    if (!_updated) {
      _updated = true;
      tsFlush = current;
    }
    int slap = _timeDiff(current, tsFlush);
    if (slap >= 10000 || slap < -10000) {
      tsFlush = current;
      slap = 0;
    }
    if (slap >= 0) {
      tsFlush += interval;
      if (_timeDiff(current, tsFlush) >= 0) {
        tsFlush = current + interval;
      }
      flush();
    }
  }

  void flush() {
    if (!_updated) return;
    int offset = 0;

    void makeSpace(int space) {
      if (offset + space > mtu) {
        onOutput(Uint8List.fromList(_buffer.sublist(0, offset)));
        offset = 0;
      }
    }

    final seg = _KcpSegment(
      conv: conv,
      cmd: cmdAck,
      wnd: _wndUnused(),
      una: rcvNxt,
    );

    // 1. Invio ACK accumulati
    final ackCount = _ackList.length ~/ 2;
    for (int i = 0; i < ackCount; i++) {
      makeSpace(overhead);
      seg.sn = _ackList[i * 2];
      seg.ts = _ackList[i * 2 + 1];
      seg.encode(_buffer, offset);
      offset += overhead;
    }
    _ackList.clear();

    // 2. Probe finestra remota se 0
    if (rmtWnd == 0) {
      if (_probeWait == 0) {
        _probeWait = 7000;
        _tsProbe = current + _probeWait;
      } else if (_timeDiff(current, _tsProbe) >= 0) {
        if (_probeWait < 7000) _probeWait = 7000;
        _probeWait += _probeWait ~/ 2;
        if (_probeWait > 120000) _probeWait = 120000;
        _tsProbe = current + _probeWait;
        _probe |= 1;
      }
    } else {
      _tsProbe = 0;
      _probeWait = 0;
    }

    if ((_probe & 1) != 0) {
      makeSpace(overhead);
      seg.cmd = cmdWask;
      seg.encode(_buffer, offset);
      offset += overhead;
    }
    if ((_probe & 2) != 0) {
      makeSpace(overhead);
      seg.cmd = cmdWins;
      seg.encode(_buffer, offset);
      offset += overhead;
    }
    _probe = 0;

    // 3. Sposta segmenti da sndQueue a sndBuf entro la finestra
    int cwndEffective = min(sndWnd, rmtWnd);
    if (!noCwnd) {
      cwndEffective = min(cwnd, cwndEffective);
    }
    while (_timeDiff(sndNxt, sndUna + cwndEffective) < 0 &&
        _sndQueue.isNotEmpty) {
      final newSeg = _sndQueue.removeFirst();
      newSeg.conv = conv;
      newSeg.cmd = cmdPush;
      newSeg.wnd = seg.wnd;
      newSeg.ts = current;
      newSeg.sn = sndNxt++;
      newSeg.una = rcvNxt;
      newSeg.resendts = current;
      newSeg.rto = rxRto;
      newSeg.fastack = 0;
      newSeg.xmit = 0;
      _sndBuf.add(newSeg);
    }

    final resent = fastResend > 0 ? fastResend : 0x7FFFFFFF;
    final rtomin = rxRto >> 3;
    bool change = false;
    bool lost = false;

    // 4. Trasmissione e ritrasmissione rapida/timeout
    for (final s in _sndBuf) {
      bool needSend = false;
      if (s.xmit == 0) {
        needSend = true;
        s.xmit++;
        s.rto = rxRto;
        s.resendts = current + s.rto + rtomin;
      } else if (_timeDiff(current, s.resendts) >= 0) {
        needSend = true;
        s.xmit++;
        xmit++;
        s.rto += max(s.rto, rxRto);
        s.resendts = current + s.rto;
        lost = true;
      } else if (s.fastack >= resent &&
          (s.xmit <= fastLimit || fastLimit <= 0)) {
        needSend = true;
        s.xmit++;
        s.fastack = 0;
        s.resendts = current + s.rto;
        change = true;
      }

      if (needSend) {
        s.ts = current;
        s.wnd = seg.wnd;
        s.una = rcvNxt;
        final need = overhead + s.data.length;
        makeSpace(need);
        s.encode(_buffer, offset);
        offset += overhead;
        if (s.data.isNotEmpty) {
          _buffer.setRange(offset, offset + s.data.length, s.data);
          offset += s.data.length;
        }
        if (s.xmit >= deadLink) {
          isDead = true;
        }
      }
    }

    if (offset > 0) {
      onOutput(Uint8List.fromList(_buffer.sublist(0, offset)));
    }

    if (change) {
      final inflight = sndNxt - sndUna;
      rxSsthresh = max(2, inflight ~/ 2);
      cwnd = rxSsthresh + resent;
      incr = cwnd * mss;
    }
    if (lost) {
      rxSsthresh = max(2, cwndEffective ~/ 2);
      cwnd = 1;
      incr = mss;
    }
    if (cwnd < 1) {
      cwnd = 1;
      incr = mss;
    }
  }

  int _wndUnused() =>
      _rcvQueue.length < rcvWnd ? (rcvWnd - _rcvQueue.length) : 0;

  void _ackPush(int sn, int ts) {
    _ackList.add(sn);
    _ackList.add(ts);
  }

  void _updateAck(int rtt) {
    if (rxSrtt == 0) {
      rxSrtt = rtt;
      rxRttval = rtt ~/ 2;
    } else {
      int delta = (rtt - rxSrtt).abs();
      rxRttval = (3 * rxRttval + delta) ~/ 4;
      rxSrtt = (7 * rxSrtt + rtt) ~/ 8;
      if (rxSrtt < 1) rxSrtt = 1;
    }
    final rto = rxSrtt + max(interval, 4 * rxRttval);
    rxRto = rto.clamp(rxMinrto, rtoMax).toInt();
  }

  void _shrinkBuf() {
    sndUna = _sndBuf.isNotEmpty ? _sndBuf.first.sn : sndNxt;
  }

  void _parseAck(int sn) {
    if (_timeDiff(sn, sndUna) < 0 || _timeDiff(sn, sndNxt) >= 0) return;
    _sndBuf.removeWhere((seg) => seg.sn == sn);
  }

  void _parseUna(int una) {
    _sndBuf.removeWhere((seg) => _timeDiff(seg.sn, una) < 0);
  }

  void _parseFastack(int sn, int ts) {
    if (_timeDiff(sn, sndUna) < 0 || _timeDiff(sn, sndNxt) >= 0) return;
    for (final seg in _sndBuf) {
      if (_timeDiff(seg.sn, sn) < 0) {
        seg.fastack++;
      } else {
        break;
      }
    }
  }

  void _parseData(_KcpSegment newSeg) {
    final sn = newSeg.sn;
    if (_timeDiff(sn, rcvNxt + rcvWnd) >= 0 || _timeDiff(sn, rcvNxt) < 0) {
      return;
    }

    int insertIdx = _rcvBuf.length;
    bool repeat = false;
    for (int i = _rcvBuf.length - 1; i >= 0; i--) {
      final seg = _rcvBuf[i];
      if (seg.sn == sn) {
        repeat = true;
        break;
      }
      if (_timeDiff(sn, seg.sn) > 0) {
        insertIdx = i + 1;
        break;
      }
      insertIdx = i;
    }

    if (!repeat) {
      _rcvBuf.insert(insertIdx, newSeg);
      if (newSeg.data.length == mss) {
        _recent.addLast(_RecentSeg(newSeg.sn, newSeg.data));
        while (_recent.length > _recentMax) {
          _recent.removeFirst();
        }
      }
    }

    while (_rcvBuf.isNotEmpty) {
      final seg = _rcvBuf.first;
      if (seg.sn == rcvNxt && _rcvQueue.length < rcvWnd) {
        _rcvBuf.removeAt(0);
        _rcvQueue.addLast(seg);
        rcvNxt++;
      } else {
        break;
      }
    }
  }

  void _storeFec(int base, int count, int firstFrg, Uint8List parity) {
    if (count < 2 || count > 32 || parity.isEmpty) return;
    _fecPending[base] = _FecEntry(count, firstFrg, parity);
    // Limite di memoria: le parità vecchie non servono più.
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

  /// Ricostruisce un segmento perso se, per un gruppo FEC, manca esattamente
  /// un segmento. Il segmento ricostruito entra nel normale riassemblaggio
  /// KCP: il frame arriva subito, senza aspettare la ritrasmissione.
  void _tryFecRecover() {
    if (_fecPending.isEmpty) return;
    for (final base in _fecPending.keys.toList(growable: false)) {
      final entry = _fecPending[base];
      if (entry == null) continue;
      if (_timeDiff(base + entry.count, rcvNxt) <= 0) {
        _fecPending.remove(base);
        continue;
      }

      int missing = -1;
      bool unrecoverable = false;
      final present = <Uint8List>[];
      for (int i = 0; i < entry.count; i++) {
        final sn = base + i;
        if (_timeDiff(sn, rcvNxt) < 0) {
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
          conv: conv,
          cmd: cmdPush,
          frg: frg,
          wnd: rmtWnd,
          ts: 0,
          sn: missing,
          una: 0,
          data: data,
        ),
      );
      // Il frame può essere completo ora: si ritenta con le altre parità.
      _tryFecRecover();
      return;
    }
  }

  static int _timeDiff(int later, int earlier) =>
      (later - earlier).toSigned(32);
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

class _KcpSegment {
  int conv;
  int cmd;
  int frg;
  int wnd;
  int ts;
  int sn;
  int una;
  int resendts = 0;
  int rto = 0;
  int fastack = 0;
  int xmit = 0;
  Uint8List data;

  _KcpSegment({
    this.conv = 0,
    this.cmd = 0,
    this.frg = 0,
    this.wnd = 0,
    this.ts = 0,
    this.sn = 0,
    this.una = 0,
    Uint8List? data,
  }) : data = data ?? Uint8List(0);

  void encode(Uint8List dst, int offset) {
    final bd = ByteData.sublistView(dst);
    bd.setUint32(offset, conv, Endian.little);
    bd.setUint8(offset + 4, cmd);
    bd.setUint8(offset + 5, frg);
    bd.setUint16(offset + 6, wnd, Endian.little);
    bd.setUint32(offset + 8, ts, Endian.little);
    bd.setUint32(offset + 12, sn, Endian.little);
    bd.setUint32(offset + 16, una, Endian.little);
    bd.setUint32(offset + 20, data.length, Endian.little);
  }
}
