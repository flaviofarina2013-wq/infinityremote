import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'file_transfer.dart';
import 'session_link.dart';
import 'whiteboard.dart';

/// Quello che il proprietario del dispositivo controllato concede.
class HostPermissions {
  bool files;
  bool commands;
  bool privacy;
  bool terminal;
  bool tunnel;

  /// Chiede conferma a ogni connessione.
  bool askEveryTime;

  /// Rifiuta le versioni senza cifratura.
  bool encryptedOnly;

  /// Chiede il codice dell'app di autenticazione a ogni connessione.
  bool twoStep;

  /// Blocca il PC quando la sessione finisce.
  bool lockAtEnd;

  /// Minuti senza attività prima di chiudere la sessione, 0 = mai.
  int idleMinutes;

  HostPermissions({
    this.files = true,
    this.commands = true,
    this.privacy = false,
    this.terminal = false,
    this.tunnel = false,
    this.askEveryTime = false,
    this.encryptedOnly = false,
    this.twoStep = false,
    this.lockAtEnd = false,
    this.idleMinutes = 0,
  });

  Map<String, dynamic> toJson() => {
    'files': files,
    'commands': commands,
    'privacy': privacy,
    'terminal': terminal,
    'tunnel': tunnel,
    'ask': askEveryTime,
    'encrypted': encryptedOnly,
    'twostep': twoStep,
    'lockend': lockAtEnd,
    'idle': idleMinutes,
  };

  factory HostPermissions.fromJson(Object? value) {
    final m = value is Map ? value : const {};
    bool get(String key, bool fallback) =>
        m[key] is bool ? m[key] as bool : fallback;
    return HostPermissions(
      files: get('files', true),
      commands: get('commands', true),
      privacy: get('privacy', false),
      terminal: get('terminal', false),
      tunnel: get('tunnel', false),
      askEveryTime: get('ask', false),
      encryptedOnly: get('encrypted', false),
      twoStep: get('twostep', false),
      lockAtEnd: get('lockend', false),
      idleMinutes: m['idle'] is int ? (m['idle'] as int).clamp(0, 240) : 0,
    );
  }
}

class RemoteMonitor {
  final String name;
  final int width;
  final int height;
  final bool primary;
  const RemoteMonitor(this.name, this.width, this.height, this.primary);

  Map<String, dynamic> toJson() => {
    'name': name,
    'w': width,
    'h': height,
    'primary': primary,
  };

  static RemoteMonitor? fromJson(Object? v) => v is Map && v['name'] is String
      ? RemoteMonitor(
          v['name'] as String,
          v['w'] is int ? v['w'] as int : 0,
          v['h'] is int ? v['h'] as int : 0,
          v['primary'] == true,
        )
      : null;
}

/// Cosa si sa dell'altro dispositivo una volta collegati.
class RemoteInfo {
  final String name;
  final String os;
  final String version;
  final HostPermissions permissions;
  final List<String> macs;
  final List<RemoteMonitor> monitors;
  final String monitor;
  final bool canBrowse;

  /// Schermo privato e blocco dell'input locale attivi adesso.
  final bool screenHidden;
  final bool inputBlocked;

  /// Funzioni che questa versione conosce: vedi [RemoteCaps].
  final Set<String> caps;

  /// Il programma riparte da solo con Windows: dopo un riavvio ci si ricollega.
  final bool autostart;

  const RemoteInfo({
    this.name = '',
    this.os = '',
    this.version = '',
    required this.permissions,
    this.macs = const [],
    this.monitors = const [],
    this.monitor = '',
    this.canBrowse = false,
    this.screenHidden = false,
    this.inputBlocked = false,
    this.caps = const {},
    this.autostart = false,
  });

  Map<String, dynamic> toJson() => {
    'k': 'info',
    'name': name,
    'os': os,
    'app': version,
    'perm': permissions.toJson(),
    'macs': macs,
    'monitors': [for (final m in monitors) m.toJson()],
    'monitor': monitor,
    'browse': canBrowse,
    'hidden': screenHidden,
    'blocked': inputBlocked,
    if (caps.isNotEmpty) 'caps': caps.toList(),
    'auto': autostart,
  };

  factory RemoteInfo.fromJson(Map<String, dynamic> m) => RemoteInfo(
    name: m['name'] is String ? m['name'] as String : '',
    os: m['os'] is String ? m['os'] as String : '',
    version: m['app'] is String ? m['app'] as String : '',
    permissions: HostPermissions.fromJson(m['perm']),
    macs: [
      if (m['macs'] is List)
        for (final v in m['macs'] as List)
          if (v is String) v,
    ],
    monitors: [
      if (m['monitors'] is List)
        for (final v in m['monitors'] as List) ?RemoteMonitor.fromJson(v),
    ],
    monitor: m['monitor'] is String ? m['monitor'] as String : '',
    canBrowse: m['browse'] == true,
    screenHidden: m['hidden'] == true,
    inputBlocked: m['blocked'] == true,
    caps: {
      if (m['caps'] is List)
        for (final v in m['caps'] as List)
          if (v is String) v,
    },
    autostart: m['auto'] == true,
  );
}

/// Funzioni nate dopo la 2.3.0: chi non le dichiara non le ha.
class RemoteCaps {
  static const system = 'sys';
  static const draw = 'draw';
  static const sleep = 'sleep';
}

/// Cosa si può chiedere sullo stato del PC controllato.
class SystemQuery {
  static const overview = 'info';
  static const processes = 'procs';
}

class ChatMessage {
  final String text;
  final bool mine;
  final DateTime at;
  const ChatMessage(this.text, this.mine, this.at);
}

/// Comandi che il controller può chiedere.
class RemoteCommand {
  static const lock = 'lock';
  static const taskManager = 'taskmgr';
  static const restart = 'restart';
  static const shutdown = 'shutdown';
  static const signOut = 'signout';
  static const cancelShutdown = 'abort';

  /// {'hide': bool, 'block': bool}
  static const privacy = 'privacy';

  /// {'name': nome dello schermo}
  static const monitor = 'monitor';
  static const sleep = 'sleep';

  /// {'pid': numero, 'name': nome del programma}
  static const endTask = 'endtask';
}

/// Strumenti di una sessione, comuni ai due lati: chat, comandi, file,
/// terminale e porte. Esiste solo su canale cifrato.
class RemoteTools extends ChangeNotifier {
  RemoteTools({
    required this.link,
    required SharedFiles files,
    required this.permissions,
    Future<bool> Function({String? offer})? authorizeFiles,
    this.onCommand,
    this.onUnread,
    this.onSystem,
    this.onDraw,
    this.onCode,
    bool Function()? trusted,
  }) {
    final isTrusted = trusted ?? () => true;
    transfers = FileTransferService(
      link: link,
      files: files,
      serve: link.isHost,
      authorize:
          authorizeFiles ??
          ({String? offer}) async => link.isHost
              ? permissions().files
              // Chi controlla non apre mai il suo disco: accetta solo i file
              // che l'altro gli manda, se dice di sì.
              : offer != null && await _askOffer(offer),
    );
    transfers.addListener(_forward);
    link.onJson = _onJson;
    link.onBulk = _onBulk;
    terminal = RemoteTerminal(
      link,
      () => permissions().terminal && isTrusted(),
    );
    tunnels = PortTunnels(link, () => permissions().tunnel && isTrusted());
    terminal.addListener(_forward);
    tunnels.addListener(_forward);
  }

  final SessionLink link;

  /// Permessi di questo dispositivo quando è lui a essere controllato.
  final HostPermissions Function() permissions;

  /// Esegue un comando ricevuto; restituisce null o un codice d'errore.
  final Future<String?> Function(String command, Map<String, dynamic> args)?
  onCommand;

  /// Un messaggio è arrivato.
  final void Function(ChatMessage message)? onUnread;

  /// Stato di questo PC per chi controlla; null se non si può dare.
  final Future<Map<String, dynamic>?> Function(String query)? onSystem;

  /// Segno da mostrare su questo schermo, null = cancellare tutto.
  final void Function(WhiteboardStroke? stroke)? onDraw;

  /// Codice dell'app di autenticazione scritto da chi controlla.
  final void Function(String code)? onCode;

  /// Penna di chi controlla.
  late final WhiteboardPen pen = WhiteboardPen(link.sendJson);

  /// L'altro dispositivo vuole mandare un file: serve una risposta.
  void Function(String name)? onOffer;

  late final FileTransferService transfers;
  late final RemoteTerminal terminal;
  late final PortTunnels tunnels;

  /// Null finché l'altro dispositivo non si è presentato.
  RemoteInfo? remote;

  /// Chi controlla sta aspettando che l'altro accetti.
  bool waitingApproval = false;

  /// La sessione è aperta, ma file e strumenti aspettano un sì dall'altra
  /// parte.
  bool toolsWaiting = false;

  /// L'altro dispositivo vuole il codice dell'app di autenticazione.
  bool codeNeeded = false;
  bool codeWrong = false;

  /// Un riavvio chiesto da qui è stato accettato: la sessione sta per cadere,
  /// ma non perché qualcuno l'abbia chiusa.
  bool restartAccepted = false;
  final List<ChatMessage> chat = [];
  int unread = 0;
  bool _disposed = false;
  int _nextCommand = 0;
  final Map<int, Completer<String?>> _commands = {};
  final Map<int, Completer<Map<String, dynamic>>> _queries = {};

  /// Nome del file che l'altro dispositivo vuole mandare, null se nessuno.
  String? pendingOffer;
  Completer<bool>? _offer;
  bool _offersAccepted = false;
  DateTime _offersRefusedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<bool> _askOffer(String name) {
    if (_offersAccepted) return Future.value(true);
    // Un no vale per tutti i file dello stesso invio.
    if (DateTime.now().difference(_offersRefusedAt).inSeconds < 10) {
      return Future.value(false);
    }
    final waiting = _offer;
    if (waiting != null) return waiting.future;
    final offer = _offer = Completer<bool>();
    pendingOffer = name;
    onOffer?.call(name);
    notifyListeners();
    return offer.future;
  }

  /// Un sì vale fino alla fine della sessione.
  void answerOffer(bool accept) {
    final offer = _offer;
    _offer = null;
    pendingOffer = null;
    if (accept) {
      _offersAccepted = true;
    } else {
      _offersRefusedAt = DateTime.now();
    }
    if (offer != null && !offer.isCompleted) offer.complete(accept);
    _forward();
  }

  void _forward() {
    if (!_disposed) notifyListeners();
  }

  void sendInfo(RemoteInfo info) => link.sendJson(info.toJson());

  void sendWaiting(bool waiting) => link.sendJson({'k': 'wait', 'on': waiting});

  void sendToolsWaiting(bool waiting) =>
      link.sendJson({'k': 'ask', 'on': waiting});

  /// Chiede il codice a chi controlla, o dice che quello scritto non va.
  void askCode(bool needed, {bool wrong = false}) =>
      link.sendJson({'k': 'otp', 'on': needed, 'bad': wrong});

  void sendCode(String code) {
    codeWrong = false;
    link.sendJson({'k': 'otp.c', 'c': code.replaceAll(RegExp(r'\D'), '')});
    notifyListeners();
  }

  /// Stato del PC controllato; se non arriva, `{'err': codice}`.
  Future<Map<String, dynamic>> system(String query) {
    final id = ++_nextCommand;
    final completer = _queries[id] = Completer<Map<String, dynamic>>();
    if (!link.sendBulkJson({'k': 'sys', 'id': id, 'q': query})) {
      _queries.remove(id);
      return Future.value({'err': 'offline'});
    }
    return completer.future.timeout(
      const Duration(seconds: 50),
      onTimeout: () {
        _queries.remove(id);
        return {'err': 'timeout'};
      },
    );
  }

  bool sendChat(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final cut = trimmed.length > 4000 ? trimmed.substring(0, 4000) : trimmed;
    if (!link.sendJson({'k': 'chat', 't': cut})) return false;
    chat.add(ChatMessage(cut, true, DateTime.now()));
    notifyListeners();
    return true;
  }

  void markRead() {
    if (unread == 0) return;
    unread = 0;
    notifyListeners();
  }

  /// Null se eseguito, altrimenti il codice dell'errore.
  Future<String?> command(
    String name, [
    Map<String, dynamic> args = const {},
  ]) async {
    final id = ++_nextCommand;
    final completer = _commands[id] = Completer<String?>();
    if (!link.sendJson({...args, 'k': 'cmd', 'id': id, 'c': name})) {
      _commands.remove(id);
      return 'offline';
    }
    final error = await completer.future.timeout(
      const Duration(seconds: 50),
      onTimeout: () {
        _commands.remove(id);
        return 'timeout';
      },
    );
    if (error == null) {
      if (name == RemoteCommand.restart) restartAccepted = true;
      if (name == RemoteCommand.cancelShutdown) restartAccepted = false;
    }
    return error;
  }

  void _onJson(Map<String, dynamic> m) {
    if (_disposed) return;
    switch (m['k']) {
      case 'info':
        remote = RemoteInfo.fromJson(m);
        notifyListeners();
      case 'wait':
        waitingApproval = m['on'] == true;
        notifyListeners();
      case 'ask':
        if (link.isHost) return;
        toolsWaiting = m['on'] == true;
        notifyListeners();
      case 'otp':
        if (link.isHost) return;
        codeNeeded = m['on'] == true;
        codeWrong = m['bad'] == true;
        notifyListeners();
      case 'otp.c':
        if (link.isHost && m['c'] is String) onCode?.call(m['c'] as String);
      case 'draw':
        if (!link.isHost) return;
        if (m['clear'] == true) {
          onDraw?.call(null);
        } else if (WhiteboardStroke.parse(m) case final stroke?) {
          onDraw?.call(stroke);
        }
      case 'chat':
        final text = m['t'];
        if (text is! String || text.isEmpty) return;
        final message = ChatMessage(
          text.length > 4000 ? text.substring(0, 4000) : text,
          false,
          DateTime.now(),
        );
        chat.add(message);
        if (chat.length > 500) chat.removeAt(0);
        unread++;
        onUnread?.call(message);
        notifyListeners();
      case 'cmd':
        unawaited(_runCommand(m));
      case 'cmd.r':
        final completer = _commands.remove(m['id']);
        if (completer != null && !completer.isCompleted) {
          completer.complete(m['err'] as String?);
        }
    }
  }

  Future<void> _runCommand(Map<String, dynamic> m) async {
    final id = m['id'];
    final name = m['c'];
    // Solo chi è controllato esegue comandi, mai il contrario.
    if (!link.isHost || id is! int || name is! String) return;
    String? error;
    final p = permissions();
    final allowed = switch (name) {
      RemoteCommand.monitor => true,
      RemoteCommand.privacy => p.privacy,
      _ => p.commands,
    };
    if (!allowed) {
      error = 'refused';
    } else {
      try {
        error = await (onCommand?.call(name, m) ?? Future.value('unsupported'));
      } catch (_) {
        error = 'io';
      }
    }
    if (!_disposed) {
      link.sendJson({'k': 'cmd.r', 'id': id, 'err': ?error});
    }
  }

  void _onBulk(Uint8List message) {
    if (_disposed || transfers.handle(message)) return;
    if (message[0] == LinkMsg.tunnelData) {
      tunnels.onData(message);
      return;
    }
    if (message[0] != LinkMsg.json) return;
    final m = SessionLink.decodeJson(message);
    final kind = m?['k'];
    if (m == null || kind is! String) return;
    if (kind == 'sys') unawaited(_answerSystem(m));
    if (kind == 'sys.r') {
      final data = m['d'];
      _queries
          .remove(m['id'])
          ?.complete(
            data is Map<String, dynamic> ? data : {'err': m['err'] ?? 'io'},
          );
    }
    if (kind.startsWith('term.')) unawaited(terminal.handle(kind, m));
    if (kind.startsWith('tun.')) unawaited(tunnels.handle(kind, m));
  }

  Future<void> _answerSystem(Map<String, dynamic> m) async {
    final id = m['id'];
    final query = m['q'];
    if (!link.isHost || id is! int || query is! String) return;
    Map<String, dynamic>? data;
    String? error;
    if (!permissions().commands) {
      error = 'refused';
    } else {
      try {
        data = await onSystem?.call(query);
        if (data == null) error = 'refused';
      } catch (_) {
        error = 'io';
      }
    }
    if (_disposed) return;
    link.sendBulkJson({'k': 'sys.r', 'id': id, 'd': ?data, 'err': ?error});
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    pen.dispose();
    answerOffer(false);
    for (final c in _commands.values) {
      if (!c.isCompleted) c.complete('offline');
    }
    _commands.clear();
    for (final q in _queries.values) {
      if (!q.isCompleted) q.complete({'err': 'offline'});
    }
    _queries.clear();
    transfers.removeListener(_forward);
    terminal.removeListener(_forward);
    tunnels.removeListener(_forward);
    transfers.dispose();
    terminal.dispose();
    tunnels.dispose();
    super.dispose();
  }
}

/// Riga di comando del PC controllato, senza finestre che si aprono sul suo
/// schermo. Il permesso è spento finché il proprietario non lo accende.
class RemoteTerminal extends ChangeNotifier {
  RemoteTerminal(this._link, this._allowed);

  final SessionLink _link;
  final bool Function() _allowed;
  static const int _maxChars = 200000;

  Process? _process;
  Future<void> _starting = Future.value();
  final StringBuffer _pending = StringBuffer();
  Timer? _flushTimer;
  bool _disposed = false;

  // Lato di chi controlla.
  String output = '';
  bool open = false;
  String? error;

  void start() {
    error = null;
    output = '';
    open = _link.sendBulkJson({'k': 'term.open'});
    notifyListeners();
  }

  void send(String line) {
    if (open) _link.sendBulkJson({'k': 'term.in', 'd': '$line\n'});
  }

  void stop() {
    if (!open) return;
    open = false;
    _link.sendBulkJson({'k': 'term.close'});
    notifyListeners();
  }

  Future<void> handle(String kind, Map<String, dynamic> m) async {
    if (_disposed) return;
    final data = m['d'];
    if (_link.isHost) {
      switch (kind) {
        case 'term.open':
          await (_starting = _startProcess());
        case 'term.in':
          // Quello che si scrive mentre la riga di comando si apre non si perde.
          await _starting;
          // Il permesso può essere tolto a sessione aperta.
          if (!_allowed()) {
            _kill();
          } else if (data is String) {
            try {
              _process?.stdin.add(utf8.encode(data));
              await _process?.stdin.flush();
            } catch (_) {}
          }
        case 'term.close':
          _kill();
      }
      return;
    }
    switch (kind) {
      case 'term.out':
        if (data is String) {
          output += data;
          if (output.length > _maxChars) {
            output = output.substring(output.length - _maxChars);
          }
        }
      case 'term.end':
        open = false;
        error = m['err'] as String?;
    }
    notifyListeners();
  }

  Future<void> _startProcess() async {
    if (!_allowed()) {
      _link.sendBulkJson({'k': 'term.end', 'err': 'refused'});
      return;
    }
    _kill();
    try {
      final process = Platform.isWindows
          ? await Process.start('powershell.exe', [
              '-NoLogo',
              '-NoExit',
              '-Command',
              // Accenti giusti in entrambi i versi.
              r'[Console]::InputEncoding=[Console]::OutputEncoding=$OutputEncoding=New-Object Text.UTF8Encoding $false; Set-Location ~',
            ])
          : await Process.start('/bin/sh', ['-i']);
      if (_disposed) {
        process.kill();
        return;
      }
      _process = process;
      const decoder = Utf8Decoder(allowMalformed: true);
      process.stdout.transform(decoder).listen(_queue);
      process.stderr.transform(decoder).listen(_queue);
      unawaited(
        process.exitCode.then((_) {
          if (_process != process || _disposed) return;
          _process = null;
          _flush();
          _link.sendBulkJson({'k': 'term.end'});
        }),
      );
    } catch (_) {
      _link.sendBulkJson({'k': 'term.end', 'err': 'io'});
    }
  }

  void _queue(String text) {
    _pending.write(text);
    // Un comando che stampa senza fine non deve riempire la memoria.
    if (_pending.length > _maxChars) {
      final all = _pending.toString();
      _pending
        ..clear()
        ..write(all.substring(all.length - _maxChars));
    }
    _flushTimer ??= Timer(const Duration(milliseconds: 40), _flush);
  }

  void _flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_disposed || _pending.isEmpty) return;
    if (_link.bulkPending > 512 * 1024) {
      _flushTimer = Timer(const Duration(milliseconds: 80), _flush);
      return;
    }
    final all = _pending.toString();
    _pending.clear();
    for (var i = 0; i < all.length; i += 16000) {
      final end = i + 16000 < all.length ? i + 16000 : all.length;
      _link.sendBulkJson({'k': 'term.out', 'd': all.substring(i, end)});
    }
  }

  void _kill() {
    final process = _process;
    _process = null;
    if (process == null) return;
    if (Platform.isWindows) {
      // Anche i programmi avviati dalla riga di comando.
      unawaited(
        Process.run('taskkill', [
          '/T',
          '/F',
          '/PID',
          '${process.pid}',
        ]).then((_) {}, onError: (_) => process.kill()),
      );
    } else {
      process.kill();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _kill();
    super.dispose();
  }
}

class PortTunnel {
  PortTunnel(this.localPort, this.host, this.port, this._server);
  final int localPort;
  final String host;
  final int port;
  final ServerSocket _server;
  int connections = 0;
  String? error;
}

class _TunnelSocket {
  _TunnelSocket(this.socket, this.tunnel);
  final Socket socket;
  final PortTunnel? tunnel;
  StreamSubscription<Uint8List>? subscription;
}

/// Porte: un programma su questo PC si collega a localhost e finisce su un
/// servizio della rete del PC controllato (es. stampante, desktop remoto).
class PortTunnels extends ChangeNotifier {
  PortTunnels(this._link, this._allowed);

  final SessionLink _link;
  final bool Function() _allowed;
  final List<PortTunnel> tunnels = [];
  final Map<int, _TunnelSocket> _sockets = {};
  int _nextId = 0;
  bool _disposed = false;

  Future<PortTunnel> openLocal(int localPort, String host, int port) async {
    // Solo da questo PC: la porta non è visibile alla rete.
    final server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      localPort,
    );
    final tunnel = PortTunnel(server.port, host, port, server);
    tunnels.add(tunnel);
    server.listen((socket) {
      final id = ++_nextId;
      _sockets[id] = _TunnelSocket(socket, tunnel);
      tunnel.connections++;
      _link.sendBulkJson({'k': 'tun.open', 'id': id, 'h': host, 'p': port});
      notifyListeners();
    }, onError: (_) {});
    notifyListeners();
    return tunnel;
  }

  void close(PortTunnel tunnel) {
    unawaited(tunnel._server.close().then((_) {}, onError: (_) {}));
    tunnels.remove(tunnel);
    for (final id in [
      for (final e in _sockets.entries)
        if (e.value.tunnel == tunnel) e.key,
    ]) {
      _close(id, notifyPeer: true);
    }
    notifyListeners();
  }

  Future<void> handle(String kind, Map<String, dynamic> m) async {
    final id = m['id'];
    if (_disposed || id is! int) return;
    switch (kind) {
      case 'tun.open':
        if (!_link.isHost) return;
        final host = m['h'];
        final port = m['p'];
        if (!_allowed() || _sockets.length > 200) {
          _link.sendBulkJson({'k': 'tun.end', 'id': id, 'err': 'refused'});
          return;
        }
        if (host is! String || port is! int || _sockets.containsKey(id)) return;
        try {
          final socket = await Socket.connect(
            host,
            port,
            timeout: const Duration(seconds: 8),
          );
          if (_disposed) {
            socket.destroy();
            return;
          }
          _sockets[id] = _TunnelSocket(socket, null);
          _link.sendBulkJson({'k': 'tun.ok', 'id': id});
          _pipe(id);
        } catch (_) {
          _link.sendBulkJson({'k': 'tun.end', 'id': id, 'err': 'connect'});
        }
      case 'tun.ok':
        _pipe(id);
      case 'tun.end':
        _sockets[id]?.tunnel?.error = m['err'] as String?;
        _close(id, notifyPeer: false);
        notifyListeners();
    }
  }

  void _pipe(int id) {
    final entry = _sockets[id];
    if (entry == null || entry.subscription != null) return;
    entry.socket.setOption(SocketOption.tcpNoDelay, true);
    late final StreamSubscription<Uint8List> sub;
    sub = entry.socket.listen(
      (data) {
        for (var i = 0; i < data.length; i += 32000) {
          final end = i + 32000 < data.length ? i + 32000 : data.length;
          final message = Uint8List(5 + end - i);
          ByteData.sublistView(message)
            ..setUint8(0, LinkMsg.tunnelData)
            ..setUint32(1, id);
          message.setRange(5, message.length, data, i);
          _link.sendBulk(message);
        }
        if (_link.bulkPending > 1 << 20) {
          sub.pause();
          _resumeWhenIdle(id, sub);
        }
      },
      onDone: () => _close(id, notifyPeer: true),
      onError: (_) => _close(id, notifyPeer: true),
    );
    entry.subscription = sub;
  }

  void _resumeWhenIdle(int id, StreamSubscription<Uint8List> sub) {
    Timer(const Duration(milliseconds: 10), () {
      if (_disposed || !_sockets.containsKey(id)) return;
      if (_link.bulkPending > 512 * 1024) {
        _resumeWhenIdle(id, sub);
      } else {
        sub.resume();
      }
    });
  }

  void onData(Uint8List message) {
    if (message.length < 5) return;
    final id = ByteData.sublistView(message).getUint32(1);
    try {
      _sockets[id]?.socket.add(Uint8List.sublistView(message, 5));
    } catch (_) {
      _close(id, notifyPeer: true);
    }
  }

  void _close(int id, {required bool notifyPeer}) {
    final entry = _sockets.remove(id);
    if (entry == null) return;
    entry.tunnel?.connections--;
    unawaited(entry.subscription?.cancel());
    // Prima si consegna quello che è già arrivato.
    unawaited(
      entry.socket
          .flush()
          .then((_) => entry.socket.close())
          .then(
            (_) => entry.socket.destroy(),
            onError: (_) => entry.socket.destroy(),
          ),
    );
    if (notifyPeer && !_disposed) {
      _link.sendBulkJson({'k': 'tun.end', 'id': id});
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in tunnels) {
      unawaited(t._server.close().then((_) {}, onError: (_) {}));
    }
    tunnels.clear();
    for (final id in _sockets.keys.toList()) {
      _close(id, notifyPeer: false);
    }
    super.dispose();
  }
}
