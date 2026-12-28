import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ink_contract.dart';

/// 橡皮的输入层：收集一段拖动轨迹，抬笔时整段交给调用方。
///
/// 三个决定：
///
/// 1. **一次拖动 = 一步撤销。** 所以轨迹要攒到抬笔才提交，不能在拖动中逐点擦 ——
///    否则用户一次划拉会塞进几十步撤销，撤销键形同虚设。
///
/// 2. **要用 [Listener] 而不是 [GestureDetector]。** 理由和墨层一样：
///    橡皮的半径由界面控制，不需要压感；但需要 `kind` 来判断掌托与右键取消，
///    `DragUpdateDetails` 不提供这些。
///
/// 3. **轨迹要按最小间距抽稀。** 360Hz 下一秒钟能攒 360 个圆心，
///    而几何判据是「点到线段距离」，多一个点只是多一次除法 —— 没有收益。
class InkEraserLayer extends StatefulWidget {
  const InkEraserLayer({
    super.key,
    required this.frame,
    required this.diameter,
    required this.onErase,
    this.enabled = true,
    this.minStep = 2.0,
  });

  final InkPageFrame frame;

  /// 橡皮直径（页框坐标，不是屏幕像素）。
  final double diameter;

  /// 抬笔时回调，参数是页框坐标下的圆心序列。
  final void Function(List<Offset> trail) onErase;

  final bool enabled;

  /// 相邻圆心的最小间距。小于它的点不记录（判据是线段距离，密集点无意义）。
  final double minStep;

  @override
  State<InkEraserLayer> createState() => _InkEraserLayerState();
}

class _InkEraserLayerState extends State<InkEraserLayer> {
  final List<Offset> _trail = <Offset>[];
  Offset? _cursor;
  int? _active;

  Offset? _toFrame(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) return null;
    return Offset(
      (local.dx / size.width * widget.frame.width).clamp(0.0, widget.frame.width),
      (local.dy / size.height * widget.frame.height).clamp(0.0, widget.frame.height),
    );
  }


  void _push(Offset p) {
    if (_trail.isEmpty) {
      _trail.add(p);
      return;
    }
    if ((p - _trail.last).distance < widget.minStep) return;
    _trail.add(p);
  }

  void _end() {
    final List<Offset> trail = List<Offset>.of(_trail);
    _trail.clear();
    _active = null;
    if (mounted) setState(() {});
    if (trail.isNotEmpty) widget.onErase(trail);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final Size size = Size(c.maxWidth, c.maxHeight);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (PointerEvent e) {
            if (!widget.enabled || _active != null) return;
            final Offset? p = _toFrame(e.localPosition, size);
            if (p == null) return;
            _active = e.pointer;
            _trail.clear();
            _push(p);
            setState(() => _cursor = p);
          },
          onPointerMove: (PointerEvent e) {
            if (e.pointer != _active) return;
            final Offset? p = _toFrame(e.localPosition, size);
            if (p == null) return;
            _push(p);
            setState(() => _cursor = p);
          },
          onPointerUp: (PointerEvent e) {
            if (e.pointer != _active) return;
            _end();
            setState(() => _cursor = null);
          },
          onPointerCancel: (PointerEvent e) {
            if (e.pointer != _active) return;
            _trail.clear();
            _active = null;
            setState(() => _cursor = null);
          },
          child: CustomPaint(
            painter: _EraserCursorPainter(
              cursor: _cursor,
              diameter: widget.diameter,
              scale: size.width <= 0 ? 1 : size.width / widget.frame.width,
            ),
            size: Size.infinite,
          ),
        );
      },
    );
  }
}

/// 橡皮位置指示环。
///
/// 一定要画：橡皮没有环的话，用户不知道当前半径多大、也不知道有没有生效。
/// 环画在页框坐标换算回屏幕之后，所以缩放窗口时它跟着变大变小 —— 与实际擦除范围一致。
class _EraserCursorPainter extends CustomPainter {
  const _EraserCursorPainter({
    required this.cursor,
    required this.diameter,
    required this.scale,
  });

  final Offset? cursor;
  final double diameter;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset? c = cursor;
    if (c == null) return;
    final double r = math.max(2, diameter / 2 * scale);
    final Offset center = Offset(c.dx * scale, c.dy * scale);

    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.fill
        ..color = const Color(0x14FFFFFF),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xCCFFFFFF),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = const Color(0x33000000),
    );
  }

  @override
  bool shouldRepaint(_EraserCursorPainter old) =>
      old.cursor != cursor || old.diameter != diameter || old.scale != scale;
}