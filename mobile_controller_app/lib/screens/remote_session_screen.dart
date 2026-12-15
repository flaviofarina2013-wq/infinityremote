import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../input/coordinate_mapper.dart';
import '../protocol/rv_protocol.dart';
import '../services/controller_session_service.dart';
import '../ui/app_theme.dart';
import '../ui/pointer_painter.dart';

class RemoteSessionScreen extends StatefulWidget {
  final ControllerSessionService session;

  const RemoteSessionScreen({super.key, required this.session});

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
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionUpdated);
    _releaseLeftButton();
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
        return ('CONNESSIONE', AppColors.warn);
      case ControllerConnectionState.punching:
        return ('PUNCHING', AppColors.warn);
      case ControllerConnectionState.connectedP2pLan:
        return ('P2P LAN', AppColors.accent);
      case ControllerConnectionState.connectedP2pWan:
        return ('P2P WAN', AppColors.accent);
      case ControllerConnectionState.connectedRelay:
        return ('RELAY', AppColors.info);
      default:
        return ('OFFLINE', AppColors.danger);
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
    await widget.session.pushLocalClipboardToHost();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Appunti inviati al PC'),
        duration: Duration(seconds: 1),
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
        onToggleMouseBar: () =>
            setState(() => _mouseBarVisible = !_mouseBarVisible),
        onResetZoom: () => setState(() {
          _viewScale = 1.0;
          _viewOffset = Offset.zero;
        }),
        onDisconnect: () {
          widget.session.disconnectFromHost(notifyRemote: true);
          Navigator.of(context).maybePop();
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
                    _releaseLeftButton();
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

          if (widget.session.pointerMode ==
                  PointerControlMode.virtualTrackpad &&
              _mouseBarVisible &&
              !_keyboardBarVisible)
            Positioned(
              left: 0,
              right: 0,
              bottom: 14,
              child: SafeArea(
                top: false,
                child: Center(child: _buildMouseBar()),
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
    final stats = _hudExpanded
        ? '${widget.session.liveBitrateMbps.toStringAsFixed(1)} Mbps · '
              'RX ${widget.session.liveRxFps.toStringAsFixed(0)}/s · '
              'drop ${widget.session.liveDropFps.toStringAsFixed(0)}/s · '
              '${widget.session.liveLatencyMs.round()} ms'
        : '${widget.session.liveFps.toStringAsFixed(0)} fps · '
              '${widget.session.liveRttMs} ms';

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: AppColors.bg.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          InkWell(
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
                  Text(
                    '$badgeLabel · $codecName',
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: AppColors.text,
                    ),
                  ),
                ],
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
                  fontSize: 10.5,
                  color: AppColors.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _roundBarButton(
            icon: Icons.tune_rounded,
            tooltip: 'Impostazioni sessione',
            onTap: _openSessionSheet,
          ),
          const SizedBox(width: 4),
          _roundBarButton(
            icon: Icons.keyboard_arrow_up_rounded,
            tooltip: 'Nascondi la barra in alto',
            onTap: () => setState(() => _topBarVisible = false),
          ),
        ],
      ),
    );
  }

  /// Freccia che resta in alto a destra quando la barra è nascosta.
  Widget _buildShowBarButton() {
    return Tooltip(
      message: 'Mostra la barra in alto',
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
            label: 'SX',
            onTap: () {
              _markPointerSeen();
              _pulse();
              widget.session.sendMouseClick(button: RvProtocol.mouseLeft);
            },
          ),
          _mouseBarButton(
            icon: Icons.mouse_rounded,
            label: 'DX',
            onTap: () {
              _markPointerSeen();
              _pulse();
              widget.session.sendMouseClick(button: RvProtocol.mouseRight);
            },
          ),
          _mouseBarButton(
            icon: Icons.keyboard_arrow_up_rounded,
            label: 'SU',
            onTap: () => widget.session.sendMouseWheel(120),
          ),
          _mouseBarButton(
            icon: Icons.keyboard_arrow_down_rounded,
            label: 'GIÙ',
            onTap: () => widget.session.sendMouseWheel(-120),
          ),
          _mouseBarButton(
            icon: _dragLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
            label: 'DRAG',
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
          width: 52,
          height: 46,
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
                style: TextStyle(
                  fontSize: 7.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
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
              isPunching
                  ? 'Tunnel UDP con ${widget.session.formattedTargetId}...'
                  : 'In attesa del primo keyframe ${_codecLabel(widget.session.selectedCodec)}...',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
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
              label: const Text('Richiedi keyframe'),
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
                  'CANC',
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
                    hintText: 'Scrivi al PC...',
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
                tooltip: 'Invia testo',
                onPressed: _sendTypedText,
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
              IconButton(
                tooltip: 'Invio',
                onPressed: () =>
                    widget.session.sendVirtualKeyTap(RvProtocol.vkReturn),
                icon: const Icon(Icons.keyboard_return_rounded, size: 20),
              ),
              IconButton(
                tooltip: 'Backspace',
                onPressed: () =>
                    widget.session.sendVirtualKeyTap(RvProtocol.vkBack),
                icon: const Icon(Icons.backspace_outlined, size: 18),
              ),
              IconButton(
                tooltip: 'Chiudi',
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
  final VoidCallback onToggleMouseBar;
  final VoidCallback onResetZoom;
  final VoidCallback onDisconnect;

  const _SessionSheet({
    required this.session,
    required this.hasZoom,
    required this.mouseBarVisible,
    required this.onToggleKeyboard,
    required this.onSendClipboard,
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
                        const Text(
                          'Sessione',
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
              const SizedBox(height: 12),
              _sectionLabel('Puntatore'),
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
                          label: const Text('Touch diretto'),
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
                          label: const Text('Trackpad'),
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
                      'Dimensione',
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
                      'Sensibilità trackpad',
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
                    MicroLabel('Forma'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _styleChip('Freccia', 0),
                        const SizedBox(width: 6),
                        _styleChip('Punto', 1),
                      ],
                    ),
                    const SizedBox(height: 14),
                    MicroLabel('Colore'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (final value in AppColors.pointerPalette)
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: _colorSwatch(value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      value: session.hapticsEnabled,
                      onChanged: (v) {
                        session.setHapticsEnabled(v);
                        session.saveUiPreferences();
                      },
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      activeThumbColor: AppColors.accent,
                      title: const Text(
                        'Vibrazione al click',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _sectionLabel('Flusso'),
              const SizedBox(height: 8),
              AppPanel(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                color: AppColors.bg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                        500,
                        20000,
                      ),
                      min: 500,
                      max: 20000,
                      divisions: 39,
                      onChanged: (v) => session.sendStreamBitrate(v.round()),
                    ),
                    const SizedBox(height: 4),
                    _sliderLabel('FPS massimi', '${session.targetFps}'),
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
                        label: const Text(
                          'Forza keyframe',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _sectionLabel('Azioni'),
              const SizedBox(height: 6),
              _actionTile(
                context,
                icon: Icons.keyboard_rounded,
                title: 'Tastiera e scorciatoie',
                subtitle: 'Testo, CTRL+C/V, tasti funzione',
                onTap: onToggleKeyboard,
              ),
              _actionTile(
                context,
                icon: Icons.content_paste_go_rounded,
                title: 'Invia appunti al PC',
                subtitle: 'Copia il testo dal telefono al PC',
                onTap: onSendClipboard,
              ),
              _actionTile(
                context,
                icon: Icons.mouse_rounded,
                title: mouseBarVisible
                    ? 'Nascondi tasti mouse'
                    : 'Mostra tasti mouse',
                subtitle: 'Barra click, scroll e drag in basso',
                onTap: onToggleMouseBar,
              ),
              if (hasZoom)
                _actionTile(
                  context,
                  icon: Icons.zoom_out_map_rounded,
                  title: 'Reimposta zoom',
                  subtitle: 'Torna alla vista completa',
                  onTap: onResetZoom,
                ),
              _actionTile(
                context,
                icon: Icons.call_end_rounded,
                title: 'Disconnetti',
                subtitle: 'Chiudi la sessione con il PC',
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
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => session.sendStreamCodec(value),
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
