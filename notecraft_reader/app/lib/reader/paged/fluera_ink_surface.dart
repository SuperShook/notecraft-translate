// 新墨迹面（重建中）：直接用 vendored 的 fluera_canvas 接管画/擦/笔刷。
//
// 只做三件事，其余全交给轮子：
//   1. 相机锁死（cameraLocked），缩放由阅读器驱动；
//   2. 已有笔迹从**我们的存档**灌进去（pushStrokes）；
//   3. 新笔迹经由 onStrokeCommitted 收回我们的模型。
// 不画自绘光标、不用它自带历史、不开原生实时笔迹、不接管工具切换。
import 'dart:ui' as ui;

import 'package:fluera_canvas/fluera_canvas.dart'
    show CanvasBackground, CanvasStroke, CanvasTool, FlueraCanvas,
        FlueraCanvasState, InfiniteCanvasController;
import 'package:flutter/material.dart';

import '../ink/ink_layer.dart';
import 'paged_ink_layer.dart'
    show PagedEraserSettings, PagedPenSettings;
import '../tools/ink_model.dart';

class FlueraInkSurface extends StatefulWidget {
  const FlueraInkSurface({
    super.key,
    required this.controller,
    required this.pageIndex,
    required this.bookKey,
    required this.pane,
    required this.inkColor,
    required this.strokeWidth,
    required this.eraserRadius,
  });

  final InkController controller;
  final int pageIndex;
  final String bookKey;
  final int pane;
  final ui.Color inkColor;
  final double strokeWidth;
  final double eraserRadius;

  @override
  State<FlueraInkSurface> createState() => _FlueraInkSurfaceState();
}

class _FlueraInkSurfaceState extends State<FlueraInkSurface> {
  final GlobalKey<FlueraCanvasState> _canvas = GlobalKey<FlueraCanvasState>();
  final InfiniteCanvasController _camera = InfiniteCanvasController();
  final Map<CanvasStroke, Stroke> _origin = <CanvasStroke, Stroke>{};

  /// 已经灌进画布的笔迹（按对象身份）。撤销/重做后我们要据此重建画布。
  final Set<Stroke> _pushed = <Stroke>{};

  @override
  void initState() {
    super.initState();
    _camera.cameraLocked = true;
    widget.controller.addListener(_onInk);
    // 笔宽 / 橡皮半径是独立设置对象：面板一改就要重建，否则画布仍用旧值。
    PagedPenSettings.width.addListener(_onInk);
    PagedEraserSettings.radius.addListener(_onInk);
    WidgetsBinding.instance.addPostFrameCallback((_) => _seed());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onInk);
    PagedPenSettings.width.removeListener(_onInk);
    PagedEraserSettings.radius.removeListener(_onInk);
    _camera.dispose();
    super.dispose();
  }

  void _onInk() {
    if (!mounted) return;
    setState(() {});
    // **撤销/重做后画布必须跟着变**：轮子有自己的显示列表，我们只告诉它一笔一笔，
    // 它不知道我们的撤销栈。判据很简单：本页现在的笔迹集合，和我们上次灌进去的
    // 那批不一致 ⟹ 重建（清空 + 重灌），成本只有一次全量录制。
    final Set<Stroke> now = <Stroke>{
      for (final Stroke s in widget.controller.strokes)
        if (_belongs(s)) s,
    };
    if (now.length != _pushed.length || !_pushed.containsAll(now)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _seed());
    }
  }

  bool _belongs(Stroke s) {
    if (s.page != widget.pageIndex) return false;
    if (s.pane != widget.pane) return false;
    if (widget.bookKey.isNotEmpty && s.bookKey.isNotEmpty && s.bookKey != widget.bookKey) {
      return false;
    }
    return true;
  }

  List<double> _pressuresOf(Stroke s) {
    final List<double>? p = s.pressures;
    if (p != null && p.length == s.points.length) return p;
    return List<double>.filled(s.points.length, 1.0);
  }

  CanvasStroke _toCanvas(Stroke s) => CanvasStroke(
        points: s.points,
        pressures: _pressuresOf(s),
        color: s.color ?? widget.inkColor,
        baseWidth: s.width ?? widget.strokeWidth,
      );

  void _seed() {
    final FlueraCanvasState? st = _canvas.currentState;
    if (st == null) return;
    _origin.clear();
    _pushed.clear();
    final List<CanvasStroke> seeds = <CanvasStroke>[];
    for (final Stroke s in widget.controller.strokes) {
      if (s.page != widget.pageIndex) continue;
      if (s.pane != widget.pane) continue;
      if (widget.bookKey.isNotEmpty &&
          s.bookKey.isNotEmpty &&
          s.bookKey != widget.bookKey) {
        continue;
      }
      final CanvasStroke c = _toCanvas(s);
      _origin[c] = s;
      _pushed.add(s);
      seeds.add(c);
    }
    st.clear();
    if (seeds.isNotEmpty) st.pushStrokes(seeds);
  }

  void _onCommitted(CanvasStroke c) {
    final FreehandStroke s = FreehandStroke(
      tool: InkTool.pen,
      pane: widget.pane,
      page: widget.pageIndex,
      bookKey: widget.bookKey,
      points: c.points,
      pressures: c.pressures,
      width: c.baseWidth,
      color: c.color,
    );
    _origin[c] = s;
    _pushed.add(s);
    widget.controller.commit(s);
  }

  void _onErased(List<CanvasStroke> gone) {
    for (final CanvasStroke c in gone) {
      final Stroke? ours = _origin.remove(c);
      if (ours == null) continue;
      widget.controller.eraseAlong(
        EraserSweep(
          pane: widget.pane,
          page: widget.pageIndex,
          bookKey: widget.bookKey,
          points: ours.points,
        ),
        tolerance: 0.5,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool eraser = widget.controller.tool == InkTool.eraser;
    // 橡皮：用**轮子自带的橡皮预览圈**（showEraserPreview），并隐藏系统光标，
    // 避免"箭头 + 圆圈"两个光标同时出现；其它工具保持系统光标。
    return MouseRegion(
      cursor: eraser ? SystemMouseCursors.none : MouseCursor.defer,
      child: FlueraCanvas(
      key: _canvas,
      controller: _camera,
      cameraLocked: true,
      enableNativeLiveStroke: false,
      showEraserPreview: true,
      historyCapacity: 0,
      enableKeyboardShortcuts: false,
      background: const CanvasBackground.solid(Color(0x00000000)),
      tool: eraser ? CanvasTool.erase : CanvasTool.draw,
      strokeColor: widget.inkColor,
      strokeWidth: widget.strokeWidth,
      eraserRadius: widget.eraserRadius,
      onStrokeCommitted: _onCommitted,
      onStrokesErased: _onErased,
      ),
    );
  }
}
