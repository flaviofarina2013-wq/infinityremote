import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../input/coordinate_mapper.dart';
import '../l10n/l10n.dart';
import '../protocol/rv_protocol.dart';
import '../services/controller_session_service.dart';
import '../services/phone_tools.dart';
import '../session/file_transfer.dart';
import '../session/remote_tools.dart';
import '../session/ui/file_manager.dart';
import '../session/ui/kit.dart';
import '../session/ui/session_views.dart';
import '../session/ui/tool_views.dart';
import '../ui/app_theme.dart';
import '../ui/pointer_painter.dart';

class RemoteSessionScreen extends StatefulWidget {
  final ControllerSessionService session;

  /// Apre il gestore dei file appena il dispositivo remoto è pronto.
  final bool openFiles;

  const RemoteSessionScreen({
    super.key,
    required this.session,
    this.openFiles = false,
  });

  @override
  State<RemoteSessionScreen> createState() => _RemoteSessionScreenState();
}

class _RemoteSessionScreenState extends State<RemoteSessionScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _textInputCtrl = TextEditingController();
  final FocusNode _textFocusNode = FocusNode();

  late final AnimationController _pulseCtrl;

  bool _hudExpanded = false;
  bool _topBarVisible = true;
  bool _keyboardBarVisible = false;
  bool _mouseBarVisible = true;
  bool _pointerSeen = false;

  // Zoom del flusso: il contenuto viene scalato e spostato, gli input sono
  // riportati alle coordinate originali con _toContentPoint.
  double _viewScale = 1.0;
  Offset _viewOffset = Offset.zero;
  double _lastGestureScale = 1.0;
  bool _leftButtonDown = false;
  bool _dragLocked = false;
  bool _leaving = false;
  late bool _filesWhenReady = widget.openFiles;
  bool _toolOpen = false;
  int _seenUnread = 0;

  /// Il dito disegna sullo schermo remoto invece di comandarlo.
  bool _drawing = false;
  int? _penPointer;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    widget.session.addListener(_onSessionUpdated);
  }

  void _onSessionUpdated() {
    if (!mounted) return;
    if (widget.session.targetHostId == null &&
        widget.session.connectionState !=
            ControllerConnectionState.connecting &&
        widget.session.connectionState != ControllerConnectionState.punching) {
      // Chiude anche il pannello impostazioni, se è aperto.
      if (_leaving) return;
      _leaving = true;
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    final tools = widget.session.tools;
    if (_filesWhenReady && tools?.remote != null) {
      _filesWhenReady = false;
      unawaited(_openTool(SessionTool.files));
    }
    final unread = tools?.unread ?? 0;
    if (unread > _seenUnread && !_toolOpen) {
      final text = tools!.chat.lastWhere((m) => !m.mine).text;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
            action: SnackBarAction(
              label: tr('Apri'),
              onPressed: () => _openTool(SessionTool.chat),
            ),
          ),
        );
    }
    _seenUnread = unread;
    setState(() {});
  }

  void _stopDrawing() {
    widget.session.tools?.pen.clear();
    if (mounted) setState(() => _drawing = false);
  }

  Future<void> _openTool(SessionTool tool) async {
    if (_toolOpen || !mounted) return;
    _releaseLeftButton();
    if (tool == SessionTool.draw) {
      setState(() {
        _drawing = true;
        _keyboardBarVisible = false;
      });
      return;
    }
    _toolOpen = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ToolPage(session: widget.session, tool: tool),
      ),
    );
    _toolOpen = false;
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionUpdated);
    // Uscita dalla schermata (tasto Indietro, gesture, chiusura app): chiudi
    // davvero la sessione, altrimenti l'host continua a trasmettere e il
    // telefono non riesce a riconnettersi.
    _releaseLeftButton();
    if (widget.session.targetHostId != null) {
      widget.session.disconnectFromHost(notifyRemote: true);
    }
    _pulseCtrl.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _textInputCtrl.dispose();
    _textFocusNode.dispose();
    super.dispose();
  }

  void _markPointerSeen() => setState(() => _pointerSeen = true);

  void _pulse() {
    _pulseCtrl.forward(from: 0);
    if (widget.session.hapticsEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  void _releaseLeftButton() {
    if (!_leftButtonDown) return;
    _leftButtonDown = false;
    _dragLocked = false;
    widget.session.sendMouseButton(button: RvProtocol.mouseLeft, down: false);
  }

  void _toggleDragLock() {
    if (_dragLocked) {
      _releaseLeftButton();
    } else {
      widget.session.sendMouseButton(button: RvProtocol.mouseLeft, down: true);
      _leftButtonDown = true;
      _dragLocked = true;
      _pulse();
    }
    setState(() {});
  }

  /// Riporta un punto sullo schermo alle coordinate del contenuto video,
  /// prima dello zoom.
  Offset _toContentPoint(Offset viewportPoint) {
    if (_viewScale <= 0.0) return viewportPoint;
    return (viewportPoint - _viewOffset) / _viewScale;
  }

  /// Tiene il contenuto zoomato sempre a copertura del viewport.
  Offset _clampViewOffset(Offset offset, double scale, Size viewport) {
    if (scale <= 1.0001) return Offset.zero;
    final minX = viewport.width * (1.0 - scale);
    final minY = viewport.height * (1.0 - scale);
    return Offset(offset.dx.clamp(minX, 0.0), offset.dy.clamp(minY, 0.0));
  }

  String _codecLabel(int codec) => switch (codec) {
    RvProtocol.codecAv1 => 'AV1',
    RvProtocol.codecH264 => 'H.264',
    RvProtocol.codecH265 => 'H.265',
    _ => 'VP9',
  };

  (String, Color) _connectionBadge() {
    switch (widget.session.connectionState) {
      case ControllerConnectionState.connecting:
        return (tr('CONNESSIONE'), AppColors.warn);
      case ControllerConnectionState.punching:
        return (tr('TUNNEL'), AppColors.warn);
      case ControllerConnectionState.connectedP2pLan:
        return ('P2P LAN', AppColors.accent);
      case ControllerConnectionState.connectedP2pWan:
        return ('P2P WAN', AppColors.accent);
      case ControllerConnectionState.connectedRelay:
        return ('RELAY', AppColors.info);
      default:
        return (tr('OFFLINE'), AppColors.danger);
    }
  }

  void _sendTypedText() {
    final txt = _textInputCtrl.text;
    if (txt.isEmpty) return;
    widget.session.sendTextUtf8(txt);
    _textInputCtrl.clear();
  }

  void _toggleKeyboard() {
    setState(() {
      _keyboardBarVisible = !_keyboardBarVisible;
      if (_keyboardBarVisible) {
        _textFocusNode.requestFocus();
      }
    });
  }

  Future<void> _sendClipboard() async {
    final sent = await widget.session.pushLocalClipboardToHost();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent ? tr('Appunti inviati al PC') : tr('Gli appunti sono vuoti'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openSessionSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SessionSheet(
        session: widget.session,
        hasZoom: _viewScale > 1.01,
        mouseBarVisible: _mouseBarVisible,
        onToggleKeyboard: _toggleKeyboard,
        onSendClipboard: _sendClipboard,
        onTool: _openTool,
        onToggleMouseBar: () => setState(() {
          _mouseBarVisible = !_mouseBarVisible;
          // Senza barra non ci sarebbe modo di sbloccare il trascinamento.
          if (!_mouseBarVisible) _releaseLeftButton();
        }),
        onResetZoom: () => setState(() {
          _viewScale = 1.0;
          _viewOffset = Offset.zero;
        }),
        onDisconnect: () {
          // La schermata si chiude da sola in _onSessionUpdated.
          _releaseLeftButton();
          widget.session.disconnectFromHost(notifyRemote: true);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (badgeLabel, badgeColor) = _connectionBadge();
    final texId = widget.session.videoDecoder.textureId;
    final vidW = widget.session.videoDecoder.videoWidth > 0
        ? widget.session.videoDecoder.videoWidth
        : 1920;
    final vidH = widget.session.videoDecoder.videoHeight > 0
        ? widget.session.videoDecoder.videoHeight
        : 1080;

    return Scaffold(
      backgroundColor: Colors.black,
      // La barra dei tasti si alza da sola sopra la tastiera: ridimensionare
      // anche il corpo la spostava due volte e rimpiccioliva il video.
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewportSize = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                final videoRect = RemoteCoordinateMapper.computeVideoRect(
                  containerSize: viewportSize,
                  videoWidth: vidW,
                  videoHeight: vidH,
                );

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) {
                    _markPointerSeen();
                    if (widget.session.pointerMode ==
                        PointerControlMode.directTouch) {
                      final norm = RemoteCoordinateMapper.mapTouchToNormalized(
                        localPosition: _toContentPoint(details.localPosition),
                        containerSize: viewportSize,
                        videoWidth: vidW,
                        videoHeight: vidH,
                      );
                      widget.session.sendMouseMoveNorm(norm.xNorm, norm.yNorm);
                    }
                  },
                  onTap: () {
                    _markPointerSeen();
                    _pulse();
                    widget.session.sendMouseClick(button: RvProtocol.mouseLeft);
                  },
                  onDoubleTap: () {
                    _markPointerSeen();
                    _pulse();
                    widget.session.sendMouseClick(button: RvProtocol.mouseLeft);
                    widget.session.sendMouseClick(button: RvProtocol.mouseLeft);
                  },
                  onLongPressStart: (details) {
                    _markPointerSeen();
                    _pulse();
                    if (widget.session.pointerMode ==
                        PointerControlMode.directTouch) {
                      final norm = RemoteCoordinateMapper.mapTouchToNormalized(
                        localPosition: _toContentPoint(details.localPosition),
                        containerSize: viewportSize,
                        videoWidth: vidW,
                        videoHeight: vidH,
                      );
                      widget.session.sendMouseClick(
                        button: RvProtocol.mouseRight,
                        xNorm: norm.xNorm,
                        yNorm: norm.yNorm,
                      );
                    } else {
                      widget.session.sendMouseClick(
                        button: RvProtocol.mouseRight,
                      );
                    }
                  },
                  onScaleStart: (details) {
                    _lastGestureScale = 1.0;
                    if (details.pointerCount >= 2) {
                      _releaseLeftButton();
                      return;
                    }
                    _markPointerSeen();
                    // Il tasto sinistro si preme al primo movimento, non al
                    // tocco: un pinch per lo zoom non fa click sul PC.
                  },
                  onScaleUpdate: (details) {
                    if (details.pointerCount >= 2) {
                      _releaseLeftButton();
                      final focal = details.localFocalPoint;
                      final factor = details.scale / _lastGestureScale;
                      _lastGestureScale = details.scale;
                      final newScale = (_viewScale * factor).clamp(1.0, 4.0);
                      final contentPoint = (focal - _viewOffset) / _viewScale;
                      final newOffset = _clampViewOffset(
                        focal - contentPoint * newScale,
                        newScale,
                        viewportSize,
                      );
                      setState(() {
                        _viewScale = newScale;
                        _viewOffset = newOffset;
                      });
                      return;
                    }

                    _markPointerSeen();
                    if (widget.session.pointerMode ==
                        PointerControlMode.directTouch) {
                      final norm = RemoteCoordinateMapper.mapTouchToNormalized(
                        localPosition: _toContentPoint(details.localFocalPoint),
                        containerSize: viewportSize,
                        videoWidth: vidW,
                        videoHeight: vidH,
                      );
                      if (!_leftButtonDown) {
                        widget.session.sendMouseButton(
                          button: RvProtocol.mouseLeft,
                          down: true,
                          xNorm: norm.xNorm,
                          yNorm: norm.yNorm,
                        );
                        _leftButtonDown = true;
                      }
                      widget.session.sendMouseMoveNorm(norm.xNorm, norm.yNorm);
                    } else {
                      final next = RemoteCoordinateMapper.applyTrackpadDelta(
                        currentXNorm: widget.session.cursorXNorm,
                        currentYNorm: widget.session.cursorYNorm,
                        deltaPixels: details.focalPointDelta / _viewScale,
                        trackpadSize: viewportSize,
                        sensitivity: widget.session.trackpadSensitivity,
                      );
                      widget.session.sendMouseMoveNorm(next.xNorm, next.yNorm);
                      setState(() {});
                    }
                  },
                  onScaleEnd: (details) {
                    // Con il blocco attivo il tasto resta premuto finché non
                    // si tocca di nuovo TRASCINA.
                    if (!_dragLocked ||
                        widget.session.pointerMode ==
                            PointerControlMode.directTouch) {
                      _releaseLeftButton();
                    }
                    _lastGestureScale = 1.0;
                  },
                  child: Transform.translate(
                    offset: _viewOffset,
                    child: Transform.scale(
                      scale: _viewScale,
                      alignment: Alignment.topLeft,
                      child: Stack(
                        children: [
                          if (texId != null &&
                              widget.session.videoDecoder.decodedFrames > 0)
                            Positioned.fromRect(
                              rect: videoRect,
                              child: Texture(textureId: texId),
                            )
                          else
                            _buildWaitingStreamPlaceholder(),

                          if (_pointerSeen &&
                              videoRect.width > 0 &&
                              videoRect.height > 0)
                            _buildPointer(videoRect),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          if (_drawing && widget.session.tools != null)
            Positioned.fill(child: _buildDrawLayer(vidW, vidH)),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: _topBarVisible
                  ? Align(
                      alignment: Alignment.topCenter,
                      child: _buildTopBar(badgeLabel, badgeColor),
                    )
                  : Align(
                      alignment: Alignment.topRight,
                      child: _buildShowBarButton(),
                    ),
            ),
          ),

          if (widget.session.tools?.pendingOffer case final name?)
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 420),
                  margin: const EdgeInsets.fromLTRB(16, 60, 16, 0),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: UiQuestion(
                    title: tr('File in arrivo'),
                    text: tr('L\'altro dispositivo vuole mandarti {name}.', {
                      'name': name,
                    }),
                    onAnswer: (ok) {
                      widget.session.tools?.answerOffer(ok);
                      if (ok) unawaited(_openTool(SessionTool.files));
                    },
                  ),
                ),
              ),
            ),

          if (widget.session.tools case final tools? when tools.codeNeeded)
            Positioned.fill(
              child: SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    MediaQuery.viewInsetsOf(context).bottom + 12,
                  ),
                  child: Center(
                    child: SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CodePrompt(tools, key: ObjectKey(tools)),
                            TextButton(
                              onPressed: () => widget.session
                                  .disconnectFromHost(notifyRemote: true),
                              child: Text(tr('Annulla')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          if (_drawing && widget.session.tools != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 14,
              child: SafeArea(
                top: false,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: AppColors.bg.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: PenBar(
                      widget.session.tools!.pen,
                      onClose: _stopDrawing,
                    ),
                  ),
                ),
              ),
            ),

          if (!_drawing &&
              widget.session.pointerMode ==
                  PointerControlMode.virtualTrackpad &&
              _mouseBarVisible &&
              !_keyboardBarVisible)
            Positioned(
              left: 0,
              right: 0,
              bottom: 14,
              child: SafeArea(
                top: false,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _buildMouseBar(),
                  ),
                ),
              ),
            ),

          if (_keyboardBarVisible)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _buildVirtualKeyboardBar(),
            ),
        ],
      ),
    );
  }

  Widget _buildDrawLayer(int vidW, int vidH) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      ({int xNorm, int yNorm}) at(Offset p) =>
          RemoteCoordinateMapper.mapTouchToNormalized(
            localPosition: _toContentPoint(p),
            containerSize: size,
            videoWidth: vidW,
            videoHeight: vidH,
          );
      void end(PointerEvent e) {
        if (e.pointer != _penPointer) return;
        _penPointer = null;
        widget.session.tools?.pen.end();
      }

      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (_penPointer != null) return;
          _penPointer = e.pointer;
          final p = at(e.localPosition);
          widget.session.tools?.pen.begin(p.xNorm, p.yNorm);
        },
        onPointerMove: (e) {
          if (e.pointer != _penPointer) return;
          final p = at(e.localPosition);
          widget.session.tools?.pen.moveTo(p.xNorm, p.yNorm);
        },
        onPointerUp: end,
        onPointerCancel: end,
      );
    },
  );

  Widget _buildPointer(Rect videoRect) {
    final style = widget.session.pointerStyle == 1
        ? PointerStyle.dot
        : PointerStyle.arrow;
    final drawnSize =
        PointerPainter.baseSize(style) * widget.session.pointerScale;
    final color = Color(widget.session.pointerColorValue);
    final isDot = style == PointerStyle.dot;
    final anchor = isDot
        ? Offset(drawnSize.width / 2, drawnSize.height / 2) / _viewScale
        : Offset.zero;

    return Positioned(
      left:
          videoRect.left +
          (widget.session.cursorXNorm / 65535.0) * videoRect.width -
          anchor.dx,
      top:
          videoRect.top +
          (widget.session.cursorYNorm / 65535.0) * videoRect.height -
          anchor.dy,
      child: IgnorePointer(
        // Contro-scala: con lo zoom la freccia resta della stessa dimensione
        // sullo schermo.
        child: Transform.scale(
          scale: 1.0 / _viewScale,
          alignment: Alignment.topLeft,
          child: AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (_, _) => CustomPaint(
              size: drawnSize,
              painter: PointerPainter(
                color: color,
                style: style,
                pulse: _pulseCtrl.value,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(String badgeLabel, Color badgeColor) {
    final codecName = _codecLabel(widget.session.selectedCodec);
    final adaptTag = widget.session.lowBandwidthMode
        ? ' · ${tr('risparmio')}'
        : '';
    final padTag = widget.session.gamepadConnected ? ' · gamepad' : '';
    final stats = _hudExpanded
        ? '${widget.session.liveBitrateMbps.toStringAsFixed(1)} Mbps · '
              'RX ${widget.session.liveRxFps.toStringAsFixed(0)}/s · '
              'drop ${widget.session.liveDropFps.toStringAsFixed(0)}/s · '
              '${widget.session.liveLatencyMs.round()} ms$adaptTag$padTag'
        : '${widget.session.liveFps.toStringAsFixed(0)} fps · '
              '${widget.session.liveRttMs} ms$adaptTag$padTag';

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: AppColors.bg.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Flexible(
            child: InkWell(
              borderRadius: BorderRadius.circular(13),
              onTap: () => setState(() => _hudExpanded = !_hudExpanded),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(badgeColor, size: 6),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$badgeLabel · $codecName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                          color: AppColors.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _hudExpanded = !_hudExpanded),
              child: Text(
                stats,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.mono.copyWith(
                  fontSize: 11.5,
                  color: AppColors.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Badge(
            isLabelVisible: (widget.session.tools?.unread ?? 0) > 0,
            label: Text('${widget.session.tools?.unread ?? 0}'),
            child: _roundBarButton(
              icon: Icons.tune_rounded,
              tooltip: tr('Impostazioni sessione'),
              onTap: _openSessionSheet,
            ),
          ),
          const SizedBox(width: 4),
          _roundBarButton(
            icon: Icons.keyboard_arrow_up_rounded,
            tooltip: tr('Nascondi la barra in alto'),
            onTap: () => setState(() => _topBarVisible = false),
          ),
        ],
      ),
    );
  }

  /// Freccia che resta in alto a destra quando la barra è nascosta.
  Widget _buildShowBarButton() {
    return Tooltip(
      message: tr('Mostra la barra in alto'),
      child: Material(
        color: AppColors.bg.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => setState(() => _topBarVisible = true),
          child: Container(
            width: 42,
            height: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: AppColors.line),
            ),
            child: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: AppColors.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _roundBarButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color color = AppColors.text,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
        ),
      ),
    );
  }

  Widget _buildMouseBar() {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: AppColors.bg.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _mouseBarButton(
            icon: Icons.ads_click_rounded,
            label: tr('SX'),
            onTap: () {
              _markPointerSeen();
              _pulse();
              widget.session.sendMouseClick(button: RvProtocol.mouseLeft);
            },
          ),
          _mouseBarButton(
            icon: Icons.mouse_rounded,
            label: tr('DX'),
            onTap: () {
              _markPointerSeen();
              _pulse();
              widget.session.sendMouseClick(button: RvProtocol.mouseRight);
            },
          ),
          _mouseBarButton(
            icon: Icons.keyboard_arrow_up_rounded,
            label: tr('SU'),
            onTap: () => widget.session.sendMouseWheel(120),
          ),
          _mouseBarButton(
            icon: Icons.keyboard_arrow_down_rounded,
            label: tr('GIÙ'),
            onTap: () => widget.session.sendMouseWheel(-120),
          ),
          _mouseBarButton(
            icon: _dragLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
            label: tr('TRASCINA'),
            active: _dragLocked,
            onTap: _toggleDragLock,
          ),
        ],
      ),
    );
  }

  Widget _mouseBarButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return Material(
      color: active ? AppColors.accent : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          width: 62,
          height: 50,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: active ? AppColors.onAccent : AppColors.text,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0,
                  color: active ? AppColors.onAccent : AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWaitingStreamPlaceholder() {
    final isPunching =
        widget.session.connectionState ==
            ControllerConnectionState.connecting ||
        widget.session.connectionState == ControllerConnectionState.punching;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.session.tools?.waitingApproval == true
                  ? tr('In attesa che l\'altro dispositivo accetti...')
                  : isPunching
                  ? tr('Collegamento a {id}...', {
                      'id': widget.session.formattedTargetId,
                    })
                  : tr('In attesa del video ({codec})...', {
                      'codec': _codecLabel(widget.session.selectedCodec),
                    }),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            // Durante l'aggancio non c'è ancora un video da aggiornare.
            if (!isPunching)
              OutlinedButton.icon(
                onPressed: widget.session.requestKeyframePli,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.text,
                  side: const BorderSide(color: AppColors.line),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(tr('Aggiorna immagine')),
              ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () =>
                  widget.session.disconnectFromHost(notifyRemote: true),
              child: Text(tr('Annulla')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVirtualKeyboardBar() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      padding: EdgeInsets.only(
        left: 12,
        right: 12,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _shortcutChip(
                  'ESC',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkEscape),
                ),
                _shortcutChip(
                  'TAB',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkTab),
                ),
                _shortcutChip(
                  'WIN',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkLwin),
                ),
                _shortcutChip(
                  'ALT+TAB',
                  () => widget.session.sendKeyCombo([
                    RvProtocol.vkMenu,
                  ], RvProtocol.vkTab),
                ),
                _shortcutChip(
                  'CTRL+C',
                  () =>
                      widget.session.sendKeyCombo([RvProtocol.vkControl], 0x43),
                ),
                _shortcutChip(
                  'CTRL+V',
                  () =>
                      widget.session.sendKeyCombo([RvProtocol.vkControl], 0x56),
                ),
                _shortcutChip(
                  'F5',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkF5),
                ),
                _shortcutChip(
                  'F11',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkF11),
                ),
                _shortcutChip(
                  '←',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkLeft),
                ),
                _shortcutChip(
                  '↑',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkUp),
                ),
                _shortcutChip(
                  '↓',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkDown),
                ),
                _shortcutChip(
                  '→',
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkRight),
                ),
                _shortcutChip(
                  tr('CANC'),
                  () => widget.session.sendVirtualKeyTap(RvProtocol.vkDelete),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _textInputCtrl,
                  focusNode: _textFocusNode,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendTypedText(),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: tr('Scrivi al PC...'),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surfaceAlt,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: tr('Invia testo'),
                onPressed: _sendTypedText,
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
              IconButton(
                tooltip: tr('Invio'),
                onPressed: () =>
                    widget.session.sendVirtualKeyTap(RvProtocol.vkReturn),
                icon: const Icon(Icons.keyboard_return_rounded, size: 20),
              ),
              IconButton(
                tooltip: tr('Backspace'),
                onPressed: () =>
                    widget.session.sendVirtualKeyTap(RvProtocol.vkBack),
                icon: const Icon(Icons.backspace_outlined, size: 18),
              ),
              IconButton(
                tooltip: tr('Chiudi'),
                onPressed: () => setState(() => _keyboardBarVisible = false),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _shortcutChip(String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        label: Text(
          label,
          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
        ),
        onPressed: onTap,
        backgroundColor: AppColors.surfaceAlt,
        side: const BorderSide(color: AppColors.line),
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _SessionSheet extends StatelessWidget {
  final ControllerSessionService session;
  final bool hasZoom;
  final bool mouseBarVisible;
  final VoidCallback onToggleKeyboard;
  final VoidCallback onSendClipboard;
  final ValueChanged<SessionTool> onTool;
  final VoidCallback onToggleMouseBar;
  final VoidCallback onResetZoom;
  final VoidCallback onDisconnect;

  const _SessionSheet({
    required this.session,
    required this.hasZoom,
    required this.mouseBarVisible,
    required this.onToggleKeyboard,
    required this.onSendClipboard,
    required this.onTool,
    required this.onToggleMouseBar,
    required this.onResetZoom,
    required this.onDisconnect,
  });

  void _act(BuildContext context, VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.88;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: AnimatedBuilder(
        animation: session,
        builder: (_, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Sessione'),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${session.formattedTargetId} · '
                          '${_codecName(session.selectedCodec)}',
                          style: AppType.mono.copyWith(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (session.link != null) SecurityNote(session.link),
              const SizedBox(height: 6),
              if (session.tools case final tools?) ...[
                _actionTile(
                  context,
                  icon: Icons.folder_copy_outlined,
                  title: tr('Trasferisci file'),
                  subtitle: tools.remote?.canBrowse == true
                      ? tr('Sfoglia il PC, scarica e manda file')
                      : tr('Manda file all\'altro dispositivo'),
                  onTap: () => onTool(SessionTool.files),
                ),
                _actionTile(
                  context,
                  icon: Icons.chat_bubble_outline_rounded,
                  title: tools.unread > 0
                      ? '${tr('Chat')} (${tools.unread})'
                      : tr('Chat'),
                  subtitle: tr('Scrivi a chi è davanti al dispositivo'),
                  onTap: () => onTool(SessionTool.chat),
                ),
                if (tools.remote?.os == 'Windows') ...[
                  _actionTile(
                    context,
                    icon: Icons.settings_remote_outlined,
                    title: tr('Comandi e schermi'),
                    subtitle: tr('Blocca, riavvia, cambia schermo, privacy'),
                    onTap: () => onTool(SessionTool.commands),
                  ),
                  _actionTile(
                    context,
                    icon: Icons.terminal_rounded,
                    title: tr('Riga di comando'),
                    subtitle: tr('PowerShell del PC controllato'),
                    onTap: () => onTool(SessionTool.terminal),
                  ),
                  _actionTile(
                    context,
                    icon: Icons.keyboard_command_key_rounded,
                    title: tr('Tasti'),
                    subtitle: tr('Scorciatoie di Windows e testo da battere'),
                    onTap: () => onTool(SessionTool.keys),
                  ),
                ],
                if (tools.remote?.caps.contains(RemoteCaps.draw) == true)
                  _actionTile(
                    context,
                    icon: Icons.draw_outlined,
                    title: tr('Lavagna'),
                    subtitle: tr('Disegna sullo schermo remoto'),
                    onTap: () => onTool(SessionTool.draw),
                  ),
                if (tools.remote?.caps.contains(RemoteCaps.system) == true)
                  _actionTile(
                    context,
                    icon: Icons.monitor_heart_outlined,
                    title: tr('Stato del PC'),
                    subtitle: tr('Processore, memoria, dischi e programmi'),
                    onTap: () => onTool(SessionTool.system),
                  ),
              ],
              UiSwitch(
                tr('Solo guardare'),
                tr('Mouse, tastiera e appunti non partono'),
                session.viewOnly,
                session.setViewOnly,
              ),
              UiSwitch(
                tr('Audio del dispositivo remoto'),
                tr('Si sente su questo telefono'),
                session.audioEnabled,
                session.setAudioEnabled,
              ),
              const SizedBox(height: 14),
              _sectionLabel(tr('Puntatore')),
              const SizedBox(height: 8),
              AppPanel(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                color: AppColors.bg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildPointerPreview(),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(
                          label: Text(tr('Touch diretto')),
                          selected:
                              session.pointerMode ==
                              PointerControlMode.directTouch,
                          showCheckmark: false,
                          onSelected: (_) => session.setPointerMode(
                            PointerControlMode.directTouch,
                          ),
                          backgroundColor: AppColors.surfaceAlt,
                          selectedColor: AppColors.accent,
                          side: BorderSide(
                            color:
                                session.pointerMode ==
                                    PointerControlMode.directTouch
                                ? AppColors.accent
                                : AppColors.line,
                          ),
                          labelStyle: TextStyle(
                            fontSize: 11.5,
                            color:
                                session.pointerMode ==
                                    PointerControlMode.directTouch
                                ? AppColors.onAccent
                                : AppColors.text,
                          ),
                          shape: const StadiumBorder(),
                          visualDensity: VisualDensity.compact,
                        ),
                        ChoiceChip(
                          label: Text(tr('Trackpad')),
                          selected:
                              session.pointerMode ==
                              PointerControlMode.virtualTrackpad,
                          showCheckmark: false,
                          onSelected: (_) => session.setPointerMode(
                            PointerControlMode.virtualTrackpad,
                          ),
                          backgroundColor: AppColors.surfaceAlt,
                          selectedColor: AppColors.accent,
                          side: BorderSide(
                            color:
                                session.pointerMode ==
                                    PointerControlMode.virtualTrackpad
                                ? AppColors.accent
                                : AppColors.line,
                          ),
                          labelStyle: TextStyle(
                            fontSize: 11.5,
                            color:
                                session.pointerMode ==
                                    PointerControlMode.virtualTrackpad
                                ? AppColors.onAccent
                                : AppColors.text,
                          ),
                          shape: const StadiumBorder(),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _sliderLabel(
                      tr('Dimensione'),
                      '${(session.pointerScale * 100).round()}%',
                    ),
                    Slider(
                      value: session.pointerScale.clamp(0.8, 2.2),
                      min: 0.8,
                      max: 2.2,
                      divisions: 14,
                      onChanged: session.setPointerScale,
                      onChangeEnd: (_) => session.saveUiPreferences(),
                    ),
                    const SizedBox(height: 4),
                    _sliderLabel(
                      tr('Sensibilità trackpad'),
                      session.trackpadSensitivity.toStringAsFixed(1),
                    ),
                    Slider(
                      value: session.trackpadSensitivity.clamp(1.0, 3.0),
                      min: 1.0,
                      max: 3.0,
                      divisions: 10,
                      onChanged: session.setTrackpadSensitivity,
                      onChangeEnd: (_) => session.saveUiPreferences(),
                    ),
                    const SizedBox(height: 6),
                    MicroLabel(tr('Forma')),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _styleChip(tr('Freccia'), 0),
                        const SizedBox(width: 6),
                        _styleChip(tr('Punto'), 1),
                      ],
                    ),
                    const SizedBox(height: 14),
                    MicroLabel(tr('Colore')),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        for (final value in AppColors.pointerPalette)
                          _colorSwatch(value),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Material(
                      type: MaterialType.transparency,
                      child: SwitchListTile(
                        value: session.hapticsEnabled,
                        onChanged: (v) {
                          session.setHapticsEnabled(v);
                          session.saveUiPreferences();
                        },
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        activeThumbColor: AppColors.accent,
                        title: Text(
                          tr('Vibrazione al click'),
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _sectionLabel(tr('Flusso')),
              const SizedBox(height: 8),
              AppPanel(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                color: AppColors.bg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: session.videoQuality,
                      decoration: InputDecoration(
                        labelText: tr('Qualità video'),
                      ),
                      items: [
                        DropdownMenuItem(value: 0, child: Text(tr('Adattiva'))),
                        DropdownMenuItem(
                          value: 1080,
                          child: Text(tr('1080p fissa')),
                        ),
                        DropdownMenuItem(value: 720, child: Text('720p')),
                        DropdownMenuItem(value: 480, child: Text('480p')),
                        DropdownMenuItem(
                          value: 360,
                          child: Text(tr('360p · rete lenta, senza audio')),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) session.setVideoQuality(value);
                      },
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _codecChip('Auto', RvProtocol.codecAuto),
                        _codecChip('H.264', RvProtocol.codecH264),
                        _codecChip('H.265', RvProtocol.codecH265),
                        _codecChip('VP9', RvProtocol.codecVp9),
                        _codecChip('AV1', RvProtocol.codecAv1),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _sliderLabel(
                      'Bitrate',
                      '${(session.targetBitrateKbps / 1000).toStringAsFixed(1)} Mbps',
                    ),
                    Slider(
                      value: session.targetBitrateKbps.toDouble().clamp(
                        300,
                        20000,
                      ),
                      min: 300,
                      max: 20000,
                      divisions: 197,
                      onChanged: (v) => session.sendStreamBitrate(v.round()),
                    ),
                    const SizedBox(height: 4),
                    _sliderLabel(tr('FPS massimi'), '${session.targetFps}'),
                    Slider(
                      value: session.targetFps.toDouble().clamp(10, 60),
                      min: 10,
                      max: 60,
                      divisions: 10,
                      onChanged: (v) => session.sendStreamFps(v.round()),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: session.requestKeyframePli,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.text,
                          side: const BorderSide(color: AppColors.line),
                          minimumSize: const Size(0, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(
                          tr('Aggiorna immagine'),
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _sectionLabel(tr('Azioni')),
              const SizedBox(height: 6),
              _actionTile(
                context,
                icon: Icons.keyboard_rounded,
                title: tr('Tastiera e scorciatoie'),
                subtitle: tr('Testo, CTRL+C/V, tasti funzione'),
                onTap: onToggleKeyboard,
              ),
              _actionTile(
                context,
                icon: Icons.content_paste_go_rounded,
                title: tr('Invia appunti al PC'),
                subtitle: tr('Copia il testo dal telefono al PC'),
                onTap: onSendClipboard,
              ),
              _actionTile(
                context,
                icon: Icons.mouse_rounded,
                title: mouseBarVisible
                    ? tr('Nascondi tasti mouse')
                    : tr('Mostra tasti mouse'),
                subtitle: tr(
                  'Barra click, scroll e trascinamento (modalità trackpad)',
                ),
                onTap: onToggleMouseBar,
              ),
              if (hasZoom)
                _actionTile(
                  context,
                  icon: Icons.zoom_out_map_rounded,
                  title: tr('Reimposta zoom'),
                  subtitle: tr('Torna alla vista completa'),
                  onTap: onResetZoom,
                ),
              _actionTile(
                context,
                icon: Icons.call_end_rounded,
                title: tr('Disconnetti'),
                subtitle: tr('Chiudi la sessione con il PC'),
                color: AppColors.danger,
                onTap: onDisconnect,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPointerPreview() {
    final style = session.pointerStyle == 1
        ? PointerStyle.dot
        : PointerStyle.arrow;
    final size = PointerPainter.baseSize(style) * session.pointerScale;

    return Container(
      height: 96,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF101014),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.line),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: CustomPaint(painter: _PreviewGridPainter()),
          ),
          Center(
            child: CustomPaint(
              size: size,
              painter: PointerPainter(
                color: Color(session.pointerColorValue),
                style: style,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _styleChip(String label, int value) {
    final selected = session.pointerStyle == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) {
        session.setPointerStyle(value);
        session.saveUiPreferences();
      },
      backgroundColor: AppColors.surfaceAlt,
      selectedColor: AppColors.accent,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.line),
      labelStyle: TextStyle(
        fontSize: 11.5,
        color: selected ? AppColors.onAccent : AppColors.text,
      ),
      shape: const StadiumBorder(),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _colorSwatch(int value) {
    final color = Color(value);
    final selected = session.pointerColorValue == value;
    return GestureDetector(
      onTap: () {
        session.setPointerColor(value);
        session.saveUiPreferences();
      },
      child: Container(
        width: 34,
        height: 34,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? AppColors.accent : Colors.transparent,
            width: 2,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.line),
          ),
        ),
      ),
    );
  }

  Widget _codecChip(String label, int value) {
    final selected = session.selectedCodec == value;
    final supported = session.supportedCodecs.contains(value);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      tooltip: supported ? null : tr('Questo telefono non apre questo codec'),
      onSelected: supported ? (_) => session.sendStreamCodec(value) : null,
      backgroundColor: AppColors.surfaceAlt,
      selectedColor: AppColors.accent,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.line),
      labelStyle: TextStyle(
        fontSize: 11.5,
        color: selected ? AppColors.onAccent : AppColors.text,
      ),
      shape: const StadiumBorder(),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _sliderLabel(String label, String value) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const Spacer(),
        Text(
          value,
          style: AppType.mono.copyWith(fontSize: 11.5, color: AppColors.text),
        ),
      ],
    );
  }

  Widget _actionTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _act(context, onTap),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 19, color: color ?? AppColors.text),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: color ?? AppColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) => MicroLabel(text);

  static String _codecName(int codec) => switch (codec) {
    RvProtocol.codecAv1 => 'AV1',
    RvProtocol.codecH264 => 'H.264',
    RvProtocol.codecH265 => 'H.265',
    _ => 'VP9',
  };
}

class _PreviewGridPainter extends CustomPainter {
  const _PreviewGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.line.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    const step = 16.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewGridPainter oldDelegate) => false;
}

/// Strumento aperto a tutto schermo durante la sessione.
enum SessionTool { files, chat, commands, terminal, keys, draw, system }

class _ToolPage extends StatelessWidget {
  const _ToolPage({required this.session, required this.tool});
  final ControllerSessionService session;
  final SessionTool tool;

  Future<void> _pick(String dir, ConflictPolicy policy) async {
    final tools = session.tools;
    final sources = await PhoneTools.pickFiles();
    if (sources.isEmpty || tools == null || tools != session.tools) return;
    tools.transfers.uploadSources(sources, dir, policy: policy);
  }

  Future<void> _open(BuildContext context, String path) async {
    final ok = await PhoneTools.openReceived(path);
    if (!ok && context.mounted) {
      toast(
        context,
        tr('Nessuna app apre questo file. È in {path}', {'path': path}),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: AppColors.surface,
      title: Text(switch (tool) {
        SessionTool.files => tr('File'),
        SessionTool.chat => tr('Chat'),
        SessionTool.commands => tr('Comandi e schermi'),
        SessionTool.terminal => tr('Riga di comando'),
        SessionTool.keys => tr('Tasti'),
        SessionTool.draw => tr('Lavagna'),
        SessionTool.system => tr('Stato del PC'),
      }, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) {
            final tools = session.tools;
            if (tools == null) {
              return Center(child: Text(tr('Collegamento in corso...')));
            }
            // Dopo una riconnessione la pagina riparte sulla nuova sessione.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (tools.toolsWaiting) const ToolsWaitingNote(),
                Expanded(
                  child: KeyedSubtree(
                    key: ObjectKey(tools),
                    child: _body(context, tools),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _body(BuildContext context, RemoteTools tools) => switch (tool) {
    SessionTool.files => FileManagerView(
      tools,
      onPick: _pick,
      onOpen: (path) => unawaited(_open(context, path)),
    ),
    SessionTool.chat => ChatView(tools, autofocus: true),
    SessionTool.commands => SingleChildScrollView(child: CommandsView(tools)),
    SessionTool.terminal => TerminalView(
      tools.terminal,
      scripts: session.scripts,
    ),
    SessionTool.system => SystemView(tools),
    // La lavagna non è una pagina: si disegna sopra il video.
    SessionTool.draw => const SizedBox(),
    SessionTool.keys => KeysView(
      // Si torna al video per vedere cosa è successo.
      onKeys: (keys) {
        session.sendKeys(keys);
        Navigator.of(context).pop();
      },
      onText: (text) {
        unawaited(session.typeText(text));
        Navigator.of(context).pop();
      },
    ),
  };
}
