import 'dart:async';

import 'package:flutter/material.dart';

import '../paged/paged_capture_layer.dart' show HoldRingPainter;

/// **弹出置顶窗**（用户 2026-11-11）：只有这张图、无边框、始终置顶。
///
/// 交互：整窗拖动 = 移窗；8 个把手 = 缩放（拖角锁原始比例、拖边单向）；
/// 长按不动走满倒数 = 关闭；双击 = 宿主开原看图窗。
///
/// **视觉完全照抄阅读器的蓝框模式**（`_PendingPainter`，用户 2026-11-11：
/// 「这视觉上哪里一样了」）：1.5px 边框 + 四角 r6 白芯圆点（2px 描边）+
/// 四边中点 3.4 半边长白芯小方块（2px 描边）。
class PinnedImageWin extends StatefulWidget {
  const PinnedImageWin({
    super.key,
    required this.image,
    required this.holdMs,
    required this.initial,
    required this.initialSize,
    required this.onClose,
    required this.onDoubleTap,
    required this.onGeom,
    required this.registerOutsideDown,
    required this.unregisterOutsideDown,
    this.accent = const Color(0xFF2F6FEB),
    this.aspect = 1.0,
    this.topBarH = 46,
    this.debugTag,
    this.onDebug,
  });

  final ImageProvider image;
  final int holdMs;
  final Offset initial;
  final Size initialSize;
  final VoidCallback onClose;
  final VoidCallback onDoubleTap;

  /// 位置/尺寸变化（宿主按图记住，会话内复用）。
  final void Function(Offset pos, Size size) onGeom;

  final void Function(void Function(Offset global)) registerOutsideDown;
  final void Function(void Function(Offset global)) unregisterOutsideDown;

  final Color accent;
  final double aspect;
  final double topBarH;
  final String? debugTag;
  final void Function(String msg)? onDebug;

  @override
  State<PinnedImageWin> createState() => PinnedImageWinState();
}

class PinnedImageWinState extends State<PinnedImageWin> {
  final ValueNotifier<double> progress = ValueNotifier<double>(0);
  final GlobalKey _boxKey = GlobalKey();
  Timer? _tick;
  late Offset pos = widget.initial;
  late Size size = widget.initialSize;
  Offset? _down;
  bool _moved = false;
  bool _handlesOn = false;

  static const double moveSlop = 8;
  static const double minW = 80;
  static const double minH = 60;

  void _log(String msg) {
    if (widget.debugTag == null) return;
    widget.onDebug?.call(msg);
  }

  void _bumpGeom() => widget.onGeom(pos, size);

  Offset _clamped(Offset p, Size screen) {
    final double maxX = screen.width - size.width - 4;
    final double maxY = screen.height - size.height - 4;
    final double minY = widget.topBarH;
    return Offset(
      p.dx.clamp(4.0, maxX < 4 ? 4.0 : maxX),
      p.dy.clamp(minY, maxY < minY ? minY : maxY),
    );
  }

  void _startCountdown(Offset local) {
    _tick?.cancel();
    _down = local;
    _moved = false;
    progress.value = 0;
    final int ms = widget.holdMs <= 0 ? 500 : widget.holdMs;
    _log('hold start ms=$ms');
    _tick = Timer.periodic(const Duration(milliseconds: 30), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      progress.value = (progress.value + 30 / ms).clamp(0.0, 1.0);
      if (progress.value >= 1) {
        t.cancel();
        _tick = null;
        _log('hold complete -> close');
        widget.onClose();
      }
    });
  }

  void _cancelCountdown([String why = '']) {
    if (_tick == null) return;
    _tick!.cancel();
    _tick = null;
    progress.value = 0;
    _log('hold cancel why=$why');
  }

  void _onGlobalDown(Offset global) {
    final RenderBox? b =
        _boxKey.currentContext?.findRenderObject() as RenderBox?;
    if (b == null || !b.hasSize) return;
    final Rect r = b.localToGlobal(Offset.zero) & b.size;
    if (!r.inflate(10).contains(global)) _hideHandles();
  }

  void _showHandles() {
    if (_handlesOn) return;
    setState(() => _handlesOn = true);
  }

  void _hideHandles() {
    if (!_handlesOn) return;
    setState(() => _handlesOn = false);
  }

  @override
  void initState() {
    super.initState();
    widget.registerOutsideDown(_onGlobalDown);
  }

  @override
  void dispose() {
    widget.unregisterOutsideDown(_onGlobalDown);
    _tick?.cancel();
    progress.dispose();
    super.dispose();
  }

  void _resize(DragUpdateDetails d, Size screen,
      {required int sx, required int sy, required bool lockAspect}) {
    setState(() {
      double nw = size.width;
      double nh = size.height;
      if (sx != 0) nw = (size.width + d.delta.dx * sx).clamp(minW, screen.width);
      if (lockAspect && sx != 0 && sy != 0) {
        nh = (nw / widget.aspect).clamp(minH, screen.height);
        nw = nh * widget.aspect;
      } else if (sy != 0) {
        nh = (size.height + d.delta.dy * sy).clamp(minH, screen.height);
      }
      if (sx < 0) pos = Offset(pos.dx + (size.width - nw), pos.dy);
      if (sy < 0) pos = Offset(pos.dx, pos.dy + (size.height - nh));
      size = Size(nw, nh);
      pos = _clamped(pos, screen);
    });
    _bumpGeom();
  }

  /// 把手的**命中区**（视觉由 [_WinFramePainter] 画，两者位置同源）。
  Widget _hit(Size screen, int sx, int sy, {required bool corner}) {
    final double ax = sx == 0 ? 0.0 : sx.toDouble();
    final double ay = sy == 0 ? 0.0 : sy.toDouble();
    final double box = corner ? 22 : 18;
    return Align(
      alignment: Alignment(ax, ay),
      child: MouseRegion(
        cursor: corner
            ? (sx * sy < 0
                ? SystemMouseCursors.resizeUpRight
                : SystemMouseCursors.resizeUpLeft)
            : (sx == 0
                ? SystemMouseCursors.resizeUpDown
                : SystemMouseCursors.resizeLeftRight),
        child: GestureDetector(
          key: ValueKey<String>('pinned-win-handle-$sx-$sy'),
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) {
            _cancelCountdown('resize');
            _showHandles();
          },
          onPanUpdate: (DragUpdateDetails d) => _resize(d, screen,
              sx: sx, sy: sy, lockAspect: corner),
          child: SizedBox(width: box, height: box),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.of(context).size;
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      width: size.width,
      height: size.height,
      child: Material(
        color: Colors.transparent,
        child: Listener(
          onPointerDown: (PointerDownEvent e) {
            _showHandles();
            _startCountdown(e.localPosition);
          },
          onPointerMove: (PointerMoveEvent e) {
            final Offset? d = _down;
            if (d != null && (e.localPosition - d).distance > moveSlop) {
              _moved = true;
              _cancelCountdown('move');
            }
          },
          onPointerUp: (_) {
            if (!_moved) _cancelCountdown('up');
          },
          onPointerCancel: (_) => _cancelCountdown('cancel'),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey<String>('pinned-win-body'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) {
                    _cancelCountdown('drag');
                    _showHandles();
                  },
                  onPanUpdate: (DragUpdateDetails d) {
                    setState(() => pos = _clamped(pos + d.delta, screen));
                    _bumpGeom();
                  },
                  onDoubleTap: () {
                    _log('doubleTap');
                    widget.onDoubleTap();
                  },
                  child: ClipRect(
                    key: _boxKey,
                    child: Image(
                      image: widget.image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
              // 视觉：与蓝框模式逐像素对齐（边框 + 圆点 + 方块）。
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _WinFramePainter(
                      color: widget.accent,
                      showHandles: _handlesOn,
                    ),
                  ),
                ),
              ),
              if (_handlesOn) ...<Widget>[
                _hit(screen, -1, -1, corner: true),
                _hit(screen, 1, -1, corner: true),
                _hit(screen, -1, 1, corner: true),
                _hit(screen, 1, 1, corner: true),
                _hit(screen, 0, -1, corner: false),
                _hit(screen, 0, 1, corner: false),
                _hit(screen, -1, 0, corner: false),
                _hit(screen, 1, 0, corner: false),
              ],
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder<double>(
                    valueListenable: progress,
                    builder: (BuildContext _, double v, Widget? __) {
                      final Offset? d = _down;
                      if (v <= 0 || v >= 1 || d == null) {
                        return const SizedBox.shrink();
                      }
                      return CustomPaint(
                        painter: HoldRingPainter(
                            origin: d, value: v, color: widget.accent),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 与阅读器蓝框模式（`_PendingPainter`）**逐项相同**的画法：
/// 1.5px 边框；四角 r6 白芯圆点（2px 描边）；四边中点 3.4 半边长白芯小方块。
class _WinFramePainter extends CustomPainter {
  const _WinFramePainter({required this.color, required this.showHandles});

  final Color color;
  final bool showHandles;

  @override
  void paint(Canvas canvas, Size size) {
    // **描边不常显**（用户 2026-11-11：一直显示很扎眼）：只有把手出现时才画，
    // 与把手同生同灭。
    if (!showHandles) return;
    final Rect r = (Offset.zero & size).deflate(0.75);
    canvas.drawRect(
      r,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final Paint core = Paint()..color = const Color(0xF2FFFFFF);
    final Paint ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    for (final Offset c in <Offset>[
      r.topLeft,
      r.topRight,
      r.bottomLeft,
      r.bottomRight,
    ]) {
      canvas.drawCircle(c, 6.0, core);
      canvas.drawCircle(c, 6.0, ring);
    }
    const double hw = 3.4;
    for (final Offset m in <Offset>[
      Offset(r.center.dx, r.top),
      Offset(r.right, r.center.dy),
      Offset(r.center.dx, r.bottom),
      Offset(r.left, r.center.dy),
    ]) {
      final Rect box =
          Rect.fromCenter(center: m, width: hw * 2, height: hw * 2);
      canvas.drawRect(box, core);
      canvas.drawRect(box, ring);
    }
  }

  @override
  bool shouldRepaint(covariant _WinFramePainter old) =>
      old.color != color || old.showHandles != showHandles;
}
