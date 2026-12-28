/// 页外批注栏：把当前页的批注按"谁分多高"排进左右两侧的空白里。
///
/// 规格见 `docs/DESIGN-annotation-box.md`（用户 2026-11-14 原话）。
/// 这里只做**渲染**：高度分配与"哪一侧"全部来自
/// [allocateAnnotationHeights] / [sideFor] 那两个纯函数 —— 公式不在 Widget 里。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'annotation_layout.dart';
import '../../app/log.dart';

/// 批注栏的配色（只这几项，宿主从 Chrome 转过来）。
///
/// 为什么不直接用宿主的 `NotePalette`：那个类定义在 `hybrid_main.dart` 里，
/// 库文件反向 import 宿主会成环。这里只带需要的 5 个颜色，转换在一处做。
@immutable
class AnnotationRailPalette {
  const AnnotationRailPalette({
    required this.panel,
    required this.panel2,
    required this.line,
    required this.ink,
    required this.muted,
    required this.accent,
  });

  final Color panel;
  final Color panel2;
  final Color line;
  final Color ink;
  final Color muted;
  final Color accent;
}

/// 一条待显示的批注（由宿主从标记投影出来）。
@immutable
class AnnotationEntry {
  const AnnotationEntry({
    required this.uid,
    required this.text,
    this.quote = '',
    this.centerX = 0,
    this.color,
  });

  /// 标记的稳定 uid（选中态以它为键）。
  final String uid;

  /// 批注正文（纯文本这一版；富文本接上后仍是这一个字段）。
  final String text;

  /// 高亮原文（框顶部的小字提示）。
  final String quote;

  /// 高亮中心在**纸张坐标**下的 x（只用于判断靠哪边）。
  final double centerX;

  /// 这条笔记的高亮颜色（连接线要与它同色 —— 用户 2026-11-14）。
  final Color? color;
}

/// 一侧的批注栏。
class AnnotationRail extends StatelessWidget {
  const AnnotationRail({
    super.key,
    required this.side,
    required this.entries,
    required this.selectedUid,
    required this.onSelect,
    required this.onEdit,
    this.onBoxRect,
    required this.palette,
    required this.zoom,
    this.minHeight = 80,
    this.baseWidth = 160,
  });

  final AnnotationSide side;
  final List<AnnotationEntry> entries;
  final String? selectedUid;
  final ValueChanged<String?> onSelect;

  /// 框内直接改字（用户 2026-11-14：点框不弹窗，就地输入）。
  final void Function(String uid, String text) onEdit;

  /// 每个框布局完成后上报自己的**全局矩形**（宿主换算成画线用的坐标）。
  final void Function(String uid, Rect globalRect)? onBoxRect;
  final AnnotationRailPalette palette;

  /// 当前缩放（决定栏宽）。
  final double zoom;

  /// 未选中时的底限高度（设置里可调）。
  final double minHeight;

  /// 100% 缩放时的栏宽。
  final double baseWidth;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final double width =
        annotationRailWidth(baseWidth: baseWidth, zoom: zoom);
    final int selected = _selectedIndex();
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(
            left: side == AnnotationSide.right
                ? BorderSide(color: palette.line)
                : BorderSide.none,
            right: side == AnnotationSide.left
                ? BorderSide(color: palette.line)
                : BorderSide.none,
          ),
        ),
        child: LayoutBuilder(
          builder: (BuildContext _, BoxConstraints cons) {
            final AnnotationAllocation alloc = allocateAnnotationHeights(
              count: entries.length,
              available: cons.maxHeight - 8,
              minHeight: minHeight,
              selected: selected >= 0 ? selected : null,
            );
            final List<Widget> rows = <Widget>[];
            for (int i = 0; i < entries.length; i++) {
              final AnnotationEntry e = entries[i];
              rows.add(Padding(
                padding: EdgeInsets.only(
                  top: i == 0 ? 8 : 0,
                  bottom: 8,
                ),
                child: SizedBox(
                  height: alloc.heights[i],
                  child: _box(context, e, i == selected),
                ),
              ));
              if (i != entries.length - 1) {
                rows.add(SizedBox(height: 8));
              }
            }
            // 放不下时整列可滚（算法已保证每个框不小于底限，这里只是兜底）。
            return SingleChildScrollView(
              physics: alloc.needsScroll
                  ? const ClampingScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              ),
            );
          },
        ),
      ),
    );
  }

  int _selectedIndex() {
    if (selectedUid == null) return -1;
    for (int i = 0; i < entries.length; i++) {
      if (entries[i].uid == selectedUid) return i;
    }
    return -1;
  }

  Widget _box(BuildContext context, AnnotationEntry e, bool on) =>
      _AnnotationBox(
        entry: e,
        selected: on,
        palette: palette,
        onSelect: onSelect,
        onEdit: onEdit,
        onBoxRect: onBoxRect,
      );
}

/// 一个批注框：**内容就地可编辑**（点一下不是弹窗，而是直接在这里输入）。
class _AnnotationBox extends StatefulWidget {
  const _AnnotationBox({
    required this.entry,
    required this.selected,
    required this.palette,
    required this.onSelect,
    required this.onEdit,
    this.onBoxRect,
  });

  final AnnotationEntry entry;
  final bool selected;
  final AnnotationRailPalette palette;
  final ValueChanged<String?> onSelect;
  final void Function(String uid, String text) onEdit;
  final void Function(String uid, Rect globalRect)? onBoxRect;

  @override
  State<_AnnotationBox> createState() => _AnnotationBoxState();
}

class _AnnotationBoxState extends State<_AnnotationBox> {
  late final TextEditingController _ctl =
      TextEditingController(text: widget.entry.text);
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  final GlobalKey _boxKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 点进文本框也算"选中这个框"：TextField 会吃掉 tap，GestureDetector 收不到。
    _focus.addListener(() {
      if (_focus.hasFocus && !widget.selected) {
        widget.onSelect(widget.entry.uid);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportRect());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportRect());
  }

  /// 上报全局矩形（画连线用）。拿不到就跳过，**绝不因此抛异常**。
  void _reportRect() {
    final void Function(String, Rect)? cb = widget.onBoxRect;
    if (cb == null || !mounted) return;
    final RenderObject? ro = _boxKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize) return;
    final Offset o = ro.localToGlobal(Offset.zero);
    cb(widget.entry.uid, o & ro.size);
  }

  @override
  void didUpdateWidget(covariant _AnnotationBox old) {
    super.didUpdateWidget(old);
    // 外部（别处编辑 / 撤销）改了内容，且**用户没在输入**时才覆盖，
    // 否则会把正在打的字冲掉。
    if (!_focus.hasFocus && widget.entry.text != _ctl.text) {
      _ctl.text = widget.entry.text;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _ctl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    // 防抖：每敲一个字都写笔记树会让撤销栈长出一堆一步半字。
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      widget.onEdit(widget.entry.uid, v);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 位置上报**不放在 build 里**（2026-11-17 撤回）：build → postFrame →
    // 宿主 setState → 再 build 是个环，实测点一下界面就抖。连线功能默认关，
    // 位置上报回到 initState / didChangeDependencies 两处就够了。
    final AnnotationRailPalette p = widget.palette;
    final bool on = widget.selected;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Log.instance.info('anno', 'BOX-TAP-OUTER uid=${widget.entry.uid} on=$on');
        widget.onSelect(on ? null : widget.entry.uid);
        _focus.requestFocus();
      },
      child: Container(
        key: _boxKey,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          // 选中用强调色**淡底**而不是换一档灰：panel 与 panel2 差得太小，
          // 换灰等于没反馈（用户 2026-11-17：点了「一点反应没有」）。
          color: on ? p.accent.withValues(alpha: 0.16) : p.panel2,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: on ? p.accent : p.line, width: on ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.entry.quote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  widget.entry.quote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: p.muted),
                ),
              ),
            // 内容超出分配高度时**框内自己滚**（用户：可以直接滚动光标上下浏览）。
            Expanded(
              child: SingleChildScrollView(
                child: TextField(
                  controller: _ctl,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: null,
                  // **TextField 会吃掉点击**，外层 GestureDetector 的 onTap 收不到。
                  // 不在这里再选一次，用户点框就「一点反应都没有」（用户 2026-11-17）。
                  onTap: () {
                    Log.instance.info('anno', 'BOX-TAP uid=${widget.entry.uid}');
                    widget.onSelect(widget.entry.uid);
                  },
                  onChanged: _onChanged,
                  style: TextStyle(fontSize: 12, color: p.ink, height: 1.45),
                  cursorColor: p.accent,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: '写批注…',
                    hintStyle: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一条连线：高亮端 → 批注框端（两端都是**同一坐标系**下的点）。
@immutable
class AnnotationLink {
  const AnnotationLink({
    required this.from,
    required this.to,
    required this.toRight,
  });

  final Offset from;
  final Offset to;

  /// 框在右侧吗（决定拐弯方向）。
  final bool toRight;
}

/// 画"高亮 → 批注框"的连接线。
///
/// 用户 2026-11-14：「开启批注显示后会显示批注框和连接的线」。
/// 画法是**两段折线**（Word 那种感觉）：先从高亮水平出到中点，再斜到框，
/// 比直线更容易看清"哪条线连哪个框"，也不会横穿正文。
class AnnotationLinkPainter extends CustomPainter {
  const AnnotationLinkPainter({
    required this.links,
    required this.color,
  });

  final List<AnnotationLink> links;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (links.isEmpty) return;
    final Paint p = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (final AnnotationLink l in links) {
      final double midX = l.toRight
          ? l.from.dx + (l.to.dx - l.from.dx) * 0.45
          : l.from.dx - (l.from.dx - l.to.dx) * 0.45;
      final Path path = Path()
        ..moveTo(l.from.dx, l.from.dy)
        ..lineTo(midX, l.from.dy)
        ..lineTo(midX, l.to.dy)
        ..lineTo(l.to.dx, l.to.dy);
      canvas.drawPath(path, p);
      // 框那一端画个小圆点，指"连到这条批注"。
      canvas.drawCircle(l.to, 2.0, p);
    }
  }

  @override
  bool shouldRepaint(covariant AnnotationLinkPainter old) =>
      old.links != links || old.color != color;
}

/// 贴在**纸的左右空白**里的批注层（用户 2026-11-14 纠正：不是窗口边缘）。
///
/// 输入已经算好的落位（`placeAnnotationBoxes`），这里只负责摆。
class AnnotationLayer extends StatelessWidget {
  const AnnotationLayer({
    super.key,
    required this.entries,
    required this.places,
    required this.left,
    required this.width,
    required this.selectedUid,
    required this.onSelect,
    required this.onEdit,
    required this.palette,
    this.onBoxRect,
    this.links = const <(Offset, Offset, Color)>[],
  });

  /// (起点, 终点, 颜色) —— 高亮端到框端，都在这层的坐标系里。
  final List<(Offset, Offset, Color)> links;

  final List<AnnotationEntry> entries;
  final List<AnnotationPlacement> places;
  final double left;
  final double width;
  final String? selectedUid;
  final ValueChanged<String?> onSelect;
  final void Function(String uid, String text) onEdit;
  final AnnotationRailPalette palette;
  final void Function(String uid, Rect globalRect)? onBoxRect;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Stack(
      children: <Widget>[
        if (links.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: AnnotationLinksPainter(links)),
            ),
          ),
        for (int i = 0; i < entries.length && i < places.length; i++)
          Positioned(
            left: left,
            top: places[i].top,
            width: width,
            height: places[i].height,
            child: _AnnotationBox(
              entry: entries[i],
              selected: entries[i].uid == selectedUid,
              palette: palette,
              onSelect: onSelect,
              onEdit: onEdit,
              onBoxRect: onBoxRect,
            ),
          ),
      ],
    );
  }
}


/// 每条线一个颜色（与它那条笔记的高亮同色）。
class AnnotationLinksPainter extends CustomPainter {
  const AnnotationLinksPainter(this.links);
  final List<(Offset, Offset, Color)> links;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (Offset a, Offset b, Color color) in links) {
      final Paint p = Paint()
        ..color = color.withValues(alpha: 0.75)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      final double midX = a.dx + (b.dx - a.dx) * 0.45;
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..lineTo(midX, a.dy)
          ..lineTo(midX, b.dy)
          ..lineTo(b.dx, b.dy),
        p,
      );
      canvas.drawCircle(b, 2.0, p);
    }
  }

  @override
  bool shouldRepaint(covariant AnnotationLinksPainter old) =>
      old.links != links;
}
