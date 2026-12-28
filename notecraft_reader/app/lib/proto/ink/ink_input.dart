import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'ink_capture.dart';
import 'ink_contract.dart';
import 'ink_painter.dart';

/// 输入层：把 [PointerEvent] 变成 [InkDraft] 里的点。
///
/// 为什么必须用 [Listener] 而不是 [GestureDetector]：`DragUpdateDetails` 上**没有**
/// pressure 字段。用 GestureDetector 的那一刻就注定拿不到压感 —— 这一层是不能绕的。
///
/// 另外两件在这一层做的事：
/// * 掌拒过滤：如果这一笔开头几毫秒内见过 stylus，就丢掉同一时段的 touch。
///   系统级掌拒（POINTER_FLAG_CONFIDENCE）只在 WM_POINTER 层有，Flutter 拿不到，
///   所以在 Dart 层补一道。
/// * 坐标换算：从屏幕坐标换成页框坐标（[InkPageFrame]），落盘的永远是后者。
class InkInputLayer extends StatefulWidget {
  const InkInputLayer({
    super.key,
    required this.brush,
    required this.frame,
    required this.painter,
    required this.onCommit,
    this.enabled = true,
    this.stylusGrace = const Duration(milliseconds: 220),
  });

  final Brush brush;
  final InkPageFrame frame;
  final InkPainter painter;

  /// 抬笔时回调。调用方负责把它加进页里并递增 revision。
  final void Function(InkStroke stroke) onCommit;

  final bool enabled;

  /// 见过 stylus 之后多久之内的 touch 算掌托。220ms 是「手掌落在笔之后、
  /// 但还没离开屏幕」的典型窗口；调大更保险但会吃掉真的两指点按。
  final Duration stylusGrace;

  @override
  State<InkInputLayer> createState() => _InkInputLayerState();
}

class _InkInputLayerState extends State<InkInputLayer> {
  InkDraft? _draft;
  int? _activePointer;
  int _serial = 0;

  /// 最近一次见到 stylus 的时刻。用来做掌托窗口判断。
  int _lastStylusAt = -100000;

  /// 屏幕坐标 -> 页框坐标。**必须钳制**：
  /// 指针拖出组件边界后仍在派发事件（Flutter 会把 pointer 捕获到 up 为止），
  /// 不钳制就会往库里写 x=440 / y=-30 这种页框外的坐标，
  /// 换设备后这些笔迹会跑到页外。越界不是错误输入，是正常操作。
  Offset? _toFrame(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) return null;
    final double x = local.dx / size.width * widget.frame.width;
    final double y = local.dy / size.height * widget.frame.height;
    return Offset(
      x.clamp(0.0, widget.frame.width),
      y.clamp(0.0, widget.frame.height),
    );
  }

  bool _isStylus(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.invertedStylus;

  /// 这一笔是否该被丢掉的掌托。判据只有一条：**刚见过笔的 touch**。
  /// 反过来（刚见过 touch 的 pen）不丢 —— 用户可能先用手指点了下屏幕再拿笔写。
  bool _isPalmRejected(PointerEvent event, int nowMs) {
    if (_isStylus(event.kind)) return false;
    if (event.kind == PointerDeviceKind.mouse) return false;
    return nowMs - _lastStylusAt < widget.stylusGrace.inMilliseconds;
  }


  void _down(PointerDownEvent e, Size size) {
    if (!widget.enabled) return;
    final int now = e.timeStamp.inMilliseconds;
    if (_isStylus(e.kind)) _lastStylusAt = now;
    if (_isPalmRejected(e, now)) return;

    // 已经有活动的指针就不接受第二个：一笔只由一个指针画完。
    if (_activePointer != null) return;

    final Offset? p = _toFrame(e.localPosition, size);
    if (p == null) return;

    _activePointer = e.pointer;
    final ({double? tilt, double? azimuth}) tilt = tiltFromPointer(e);
    final InkDraft d = InkDraft(
      pageId: widget.painter.page.pageId,
      brush: widget.brush,
      startedAt: now,
    );
    d.add(InkRawSample(
      x: p.dx,
      y: p.dy,
      pressure: e.pressure,
      t: now,
      isPen: _isStylus(e.kind),
      tilt: tilt.tilt,
      azimuth: tilt.azimuth,
    ));
    setState(() => _draft = d);
  }

  void _move(PointerMoveEvent e, Size size) {
    final InkDraft? d = _draft;
    if (d == null || _activePointer != e.pointer) return;
    final Offset? p = _toFrame(e.localPosition, size);
    if (p == null) return;

    final InkPoint? last = d.last;
    // 抽稀的第一道闸：太密的点连模拟压力都算不出东西，还白占内存。
    // 0.6px 是「手抖幅度」和「真实位移」的分界，低于它的移动在 420 宽的页框上看不出来。
    if (last != null) {
      final double dx = p.dx - last.x;
      final double dy = p.dy - last.y;
      if (dx * dx + dy * dy < 0.36) return;
    }

    final int now = e.timeStamp.inMilliseconds;
    final ({double? tilt, double? azimuth}) tilt = tiltFromPointer(e);
    d.add(InkRawSample(
      x: p.dx,
      y: p.dy,
      pressure: e.pressure,
      t: now,
      isPen: d.hasRealPressure,
      tilt: tilt.tilt,
      azimuth: tilt.azimuth,
    ));
    setState(() {});
  }

  void _up(PointerEvent e) {
    final InkDraft? d = _draft;
    if (d == null || _activePointer != e.pointer) return;
    _activePointer = null;

    if (d.isEmpty) {
      setState(() => _draft = null);
      return;
    }

    final int now = DateTime.now().millisecondsSinceEpoch;
    final InkStroke s = d.commit(
      id: 's${now.toRadixString(36)}-${_serial++}',
      createdAt: now,
    );
    setState(() => _draft = null);
    widget.onCommit(s);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final Size size = Size(c.maxWidth, c.maxHeight);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (PointerDownEvent e) => _down(e, size),
          onPointerMove: (PointerMoveEvent e) => _move(e, size),
          onPointerUp: _up,
          onPointerCancel: _up,
          // 必须把草稿喂给 painter，否则画的过程中屏幕上一笔都没有 ——
          // 只有抬笔后才突然出现。这是最容易漏的一处（painter 是外部传进来的，
          // 它自己不持有草稿）。
          child: CustomPaint(
            painter: repaintWithDraft(widget.painter, _draft),
            size: size,
          ),
        );
      },
    );
  }
}

/// 只在有草稿时要每帧重画，所以把它和静止层分开，避免整棵树跟着重建。
/// 这里提供一个便捷构造函数，把 [InkPainter] 的 draft 参数换掉。
InkPainter repaintWithDraft(InkPainter base, InkDraft? draft) => InkPainter(
      page: base.page,
      draft: draft,
      revision: base.revision,
      frame: base.frame,
      inkColor: base.inkColor,
      highlightColor: base.highlightColor,
    );

/// 把屏幕上的手指/笔迹换算成页框坐标的倍率。
///
/// 存在的意义：界面要画「当前缩放比例」提示，并且**永远不要**把屏幕坐标落盘。
/// 硬约束（DECISIONS-ink-v1 §L2）：任何笔迹坐标不许存「裁剪后可见区归一化坐标」。
double inkScaleFor(Size view, InkPageFrame frame) {
  if (frame.width <= 0 || view.width <= 0) return 1;
  return view.width / frame.width;
}

/// 拖选时的方向归一化：把起点终点排成 (小, 大)。
/// 摘录和笔迹都靠它，免得每处各写一遍。
(Offset, Offset) orderPair(Offset a, Offset b) {
  final double da = a.dy * 10000 + a.dx;
  final double db = b.dy * 10000 + b.dx;
  return da <= db ? (a, b) : (b, a);
}

/// 两点距离。抓一点工具函数，避免各文件各写一遍 `sqrt(dx*dx+dy*dy)`。
double distanceBetween(Offset a, Offset b) {
  final double dx = a.dx - b.dx;
  final double dy = a.dy - b.dy;
  return math.sqrt(dx * dx + dy * dy);
}

/// 从指针事件里取「倾斜」与「方位角」。
///
/// Flutter 的 [PointerEvent] **一定**给 `tilt` / `orientation` 两个 double，
/// 但它说明不了「这台设备支不支持」：不支持的平台 / 嵌入器填的是 `0.0`，
/// 而那与「笔垂直立着」在数值上完全一样。
///
/// 所以只在 `tilt > 0` 时才认为它是一次真实测量，否则存 `null` = 「不知道」。
/// 把 0 当真值有两个后果，都不轻：
///   1. 将来做「越平越宽」的铅笔笔刷时，鼠标画出来的线会跟着变宽；
///   2. 「笔真的是垂直的」与「这台机器没有倾斜数据」从此再也分不开。
/// 方位角只在有倾斜时才有意义（笔立着时它指向哪边都不影响落点）。
({double? tilt, double? azimuth}) tiltFromPointer(PointerEvent e) =>
    e.tilt > 0 ? (tilt: e.tilt, azimuth: e.orientation) : (tilt: null, azimuth: null);