/// 边注栏「气球」的渲染层：把 [layoutBalloons] 算出的矩形与引线画出来。
///
/// 设计原则（学 WordCraft）：**坐标全部来自纯函数**，这一层不做测量、不做避让，
/// 只负责"照单绘制"。上一版把避让写进 Widget 树，于是要靠 GlobalKey 回报矩形、
/// 还会因为布局顺序错位 —— 这里从根上避免。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/log.dart';
import 'annotation_rail.dart' show AnnotationRailPalette;
import 'balloon_layout.dart';
import 'paper_geometry.dart';
import '../shell/shell_chrome.dart';

/// 一条要画的气球。
@immutable
class BalloonItem {
  const BalloonItem({
    required this.id,
    required this.author,
    required this.text,
    required this.anchor,
    this.anchorRect,
    required this.height,
    required this.color,
    this.selected = false,
  });

  final String id;

  /// 是不是"当前选中"的那一条（用户 2026-11-16：选中的放大）。
  final bool selected;

  final String author;

  /// 批注正文（纯文本；富文本接上后仍是这一个字段）。
  final String text;

  /// 锚点（页面坐标系：段落的行脚）。[anchorRect] 为空时的退化点。
  final Offset anchor;

  /// **整条高亮的外接框**（页面坐标系）。
  ///
  /// 引线按 BookxNote 的口径连「高亮靠列那一侧的**顶角**」（它用
  /// `QRect::topRight`/`topLeft`，函数 0x3AB500），所以这里要整框而不只是一个点。
  final Rect? anchorRect;

  /// 期望高度（由调用方按字数估；WordCraft 是实测）。
  final double height;

  /// 这条笔记的高亮色：色条、描边、引线都用它。
  final Color color;
}

/// 按字数估一个卡片高度（无测量环境时的近似）。
///
/// 我不用 `TextPainter` 在这里实测，是因为**高度必须与布局在同一帧确定**；
/// 估高 + 卡片内滚动，比"先画再量再挪"稳（后者就是上一版错位的来源）。
double estimateBalloonHeight(String text, {double scale = 1}) {
  // 与渲染同一口径：卡片内容宽 185pt、正文 12pt、行高 1.35 ⟹ 每行约 16.2pt。
  // 中文按 1 字 12pt 宽、英文按 0.55 字宽折算，取偏保守（宁可高一点，
  // 因为卡片内部可滚动，估矮了会截断文字）。
  const double header = 9 * 1.35 + 2; // 作者名行 + 间距
  const double pad = 10; // 上下内边距（PAD*2）
  const double lineH = 12 * 1.35;
  const double innerW = 185;
  int units = 0;
  for (final int r in text.runes) {
    units += (r > 0x2E80) ? 12 : 7; // 中日韩全角 12pt，其余约 7pt
  }
  final int lines = units == 0 ? 1 : (units / innerW).ceil();
  return ((header + pad + lines * lineH) * scale).clamp(40 * scale, 100000);
}

/// 一页的边注栏（含引线）。
class BalloonLayer extends StatelessWidget {
  const BalloonLayer({
    super.key,
    required this.items,
    required this.geometry,
    required this.page,
    required this.pageHeight,
    required this.palette,
    required this.pageWidthLimit,
    this.rightSide = true,
    this.onTap,
    this.onEdit,
  });

  final List<BalloonItem> items;

  /// 纸几何（EPUB / PDF 各自实现；双书/拆分时每格每栏各一个实例）。
  final PaperGeometry geometry;

  /// 当前页号（量纸与高亮都要它）。
  final int page;

  final double pageHeight;

  /// 阅读区（舞台）的左右边界：边注区不许越出它。
  final double pageWidthLimit;

  final AnnotationRailPalette palette;
  final bool rightSide;

  /// 框内直接改字（用户 2026-11-16：点框就地输入，不弹窗）。
  final void Function(String id, String text)? onEdit;
  final void Function(String id)? onTap;


  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    // **量不到纸就不画**（首帧/切书瞬间）：宁可这一帧没有，也不要画到错位置。
    final Rect? paper = geometry.paperOnStage(page);
    if (paper == null || paper.width <= 0 || paper.height <= 0) {
      return const SizedBox.shrink();
    }
    final double scale = geometry.scale <= 0 ? 1 : geometry.scale;
    // **唯一的适配点**：WordCraft 给页面加 216pt 边注区（纸会被缩窄）；
    // 我们不改纸，所以边注区取 `min(216*scale, 该侧真实空白)`。
    // 其余全部照抄（卡片宽 = 边注区 - 2*SIDE，SIDE/GAP/PAD/STRIPE/EDGE/MIN_CARD 不变）。
    // 该侧真实空白。左侧是「纸左缘到 0」，不是「纸左缘减页宽」——
    // 老公式在左边恒为负数，于是 markupArea 恒取 96*scale 那个地板值。
    final double room = rightSide ? (pageWidthLimit - paper.right) : paper.left;
    // **照抄 WordCraft 的上限，但不再兜底给最小宽度**（2026-11-17）。
    // 老代码 `max(96*scale, room)` 在空间不足时仍强行给 96pt，卡片因此
    // 画到纸外被裁掉 —— 用户看到的就是「框不在空白里」。
    // 现在：空间不够就是不够，直接不画（宁可没有，也不要画在错的位置）。
    final double markupArea = math.min(216 * scale, room);
    // 卡片内容区至少要放得下几个字，否则没有意义。
    // **为什么门槛这么低**：BookxNote 的 FixCommentWidth 是个开关，
    // 默认宽度自适应（CommentWidth 只是首选值），勾上才钉死。照这个口径：
    // 空间小就把卡片压窄，而不是干脆不画 —— 否则「纸撑满视口」这种最常见
    // 的情形下一个框都看不到（实测 room=116 / 门槛 120，差 4px 就全灭）。
    final double minUsable = 80 * scale;
    if (markupArea < minUsable) {
      Log.instance.info('anno',
          'NO-ROOM side=${rightSide ? "right" : "left"} '
          'room=${room.round()} need=${minUsable.round()} '
          'paper=${paper.left.round()}..${paper.right.round()} '
          'limit=${pageWidthLimit.round()}');
      return const SizedBox.shrink();
    }
    final BalloonSpec spec = BalloonSpec(
      markupArea: markupArea,
      // **贴死页面，不留缝**（用户 2026-11-17：「批注框应该贴着页面，
      // 不要留下空隙」）。原来是 9pt 的 SIDE 留白，框看着像浮在半空。
      side: 0,
      gap: 6 * scale,
      pad: 5 * scale,
      stripe: 3 * scale,
      edge: 12 * scale,
      minCard: 18 * scale,
    );
    final BalloonLayout layout = layoutBalloons(
      inputs: <BalloonInput>[
        for (final BalloonItem it in items)
          BalloonInput(
            id: it.id,
            anchorX: it.anchor.dx,
            anchorY: it.anchor.dy,
            height: it.height * scale,
            anchorRect: it.anchorRect,
          ),
      ],
      // 右侧：纸右缘；左侧：纸左缘（镜像）。
      pageWidth: rightSide ? paper.right : paper.left,
      pageHeight: pageHeight,
      rightSide: rightSide,
      spec: spec,
    );
    // 一次性几何日志：没有截图环境时用数字核对（AGENTS：探针打数值不打对象）。
    if (layout.placed.isNotEmpty) {
      final BalloonPlaced f = layout.placed.first;
      final BalloonLeader l = layout.leaders().first;
      Log.instance.info('anno', 'BALLOON-GEO paper=${paper.left.round()}..${paper.right.round()} '
          'cards=${layout.placed.length} dropped=${layout.dropped} '
          'card=${f.rect.left.round()},${f.rect.top.round()} '
          '${f.rect.width.round()}x${f.rect.height.round()} '
          'leader=${l.from.dx.round()},${l.from.dy.round()}->'
          '${l.elbow.dx.round()},${l.elbow.dy.round()}->'
          '${l.to.dx.round()},${l.to.dy.round()}');
    }
    final List<BalloonLeader> leaders = layout.leaders();
    final Map<String, BalloonItem> byId = <String, BalloonItem>{
      for (final BalloonItem it in items) it.id: it,
    };
    return Stack(
      children: <Widget>[
        // 引线先画（在卡片下面）
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _LeaderPainter(
                leaders: <(BalloonLeader, Color)>[
                  for (int i = 0;
                      i < layout.placed.length && i < leaders.length;
                      i++)
                    if (byId[layout.placed[i].id] case final BalloonItem it)
                      (leaders[i], it.color),
                ],
                dash: 3 * scale,
                gapDash: 2 * scale,
              ),
            ),
          ),
        ),
        for (final BalloonPlaced p in layout.placed)
          if (byId[p.id] case final BalloonItem it)
            Positioned(
              left: p.rect.left,
              top: p.rect.top,
              width: p.rect.width,
              height: p.rect.height,
              // **和浮窗同组**（kSelectionTapGroup）：点批注框不算「点了别处」，
              // 否则想输入文字的那一下会先清掉选中态、框当场消失。
              // 只包**卡片本身**，不能包整块阅读区 —— 那会让工具条的
              // onTapOutside 永不触发（审计 P0-1）。
              child: TapRegion(
                groupId: kSelectionTapGroup,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap == null ? null : () => onTap!(it.id),
                  child: _card(it, layout, scale),
                ),
              ),
            ),
      ],
    );
  }

  Widget _card(BalloonItem it, BalloonLayout layout, double scale) {
    final AnnotationRailPalette p = palette;
    return Container(
      decoration: BoxDecoration(
        color: p.panel,
        border: Border.all(
          color: it.selected ? it.color : it.color.withValues(alpha: 0.85),
          width: it.selected
              ? (1.6 * scale < 1 ? 1.4 : 1.6 * scale)
              : (0.5 * scale < 1 ? 1 : 0.5 * scale),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 作者色条（WordCraft 的 STRIPE=3pt）。
          //
          // **必须放在靠页面那一侧**（用户 2026-11-17）：右模式框在纸右边，
          // 靠近纸的是框的**左**缘；左模式反过来。老代码恒放左边，左模式下
          // 色条就跑到远离纸的那一头去了。
          if (rightSide)
            Container(width: 3 * scale < 2 ? 2 : 3 * scale, color: it.color),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(5 * scale < 4 ? 4 : 5 * scale),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // 作者名行**不画**（用户 2026-11-16：「把批注框里批注那俩字删了」）。
                  // WordCraft 的卡片本来也只有正文 + 左侧作者色条，没有标题行。
                  // 保留 author 字段供将来"多人批注"用，但空字符串就不占高度。
                  if (it.author.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(bottom: 2 * scale),
                      child: Text(
                        it.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9 * scale < 9 ? 9 : 9 * scale,
                          fontWeight: FontWeight.w600,
                          color: it.color,
                        ),
                      ),
                    ),
                  Expanded(
                    child: _BalloonEditor(
                      // **按 id 复用**（审计 P0-2）：没有 key 时焦点与输入框会
                      // 按位置串到另一条批注上。
                      key: ValueKey<String>(it.id),
                      id: it.id,
                      text: it.text,
                      scale: scale,
                      color: p.ink,
                      onEdit: onEdit,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 左模式：色条放到右端（靠页面那一头）。
          if (!rightSide)
            Container(width: 3 * scale < 2 ? 2 : 3 * scale, color: it.color),
        ],
      ),
    );
  }
}

/// 引线：锚点→页缘**虚线**，页缘→卡片**实线**（WordCraft 的两段）。
class _LeaderPainter extends CustomPainter {
  const _LeaderPainter({
    required this.leaders,
    required this.dash,
    required this.gapDash,
  });

  final List<(BalloonLeader, Color)> leaders;
  final double dash;
  final double gapDash;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (BalloonLeader l, Color color) in leaders) {
      // **整条实线**（用户 2026-11-17）。
      //
      // WordCraft 原版是「沿基线虚线 + 页缘到卡片实线」两段；放在我们的浅色纸
      // 主题上 0.7px 的虚线几乎看不见，而且左模式那段虚线会横穿卡片。
      // 用户给的参考图本身也是一条实线，所以两段合成一条，加粗到 1.1。
      final Paint p = Paint()
        ..color = color.withValues(alpha: 0.75)
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(l.from, l.elbow, p);
      canvas.drawLine(l.elbow, l.to, p);
      // 锚点小圆点（WordCraft 没有，用户要"线头指得准"）
      canvas.drawCircle(l.from, 1.8, Paint()..color = color);
    }
  }

  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint p) {
    final double total = (b - a).distance;
    if (total <= 0) return;
    final Offset dir = (b - a) / total;
    double t = 0;
    while (t < total) {
      final double end = (t + dash).clamp(0, total);
      canvas.drawLine(a + dir * t, a + dir * end, p);
      t = end + gapDash;
    }
  }

  @override
  bool shouldRepaint(covariant _LeaderPainter old) =>
      old.leaders != leaders || old.dash != dash;
}

/// 卡片里的**就地编辑器**：点进去直接打字，350ms 防抖后写回。
///
/// 用户 2026-11-16：「点框不弹窗，直接在那个框里输入」。所以它就是一个
/// 无边框多行 TextField —— 滚动交给外层，焦点归它自己。
class _BalloonEditor extends StatefulWidget {
  const _BalloonEditor({
    super.key,
    required this.id,
    required this.text,
    required this.scale,
    required this.color,
    this.onEdit,
  });

  final String id;
  final String text;
  final double scale;
  final Color color;
  final void Function(String id, String text)? onEdit;

  @override
  State<_BalloonEditor> createState() => _BalloonEditorState();
}

class _BalloonEditorState extends State<_BalloonEditor> {
  late final TextEditingController _ctl =
      TextEditingController(text: widget.text);
  final FocusNode _focus = FocusNode();
  Timer? _debounce;

  @override
  void didUpdateWidget(covariant _BalloonEditor old) {
    super.didUpdateWidget(old);
    // 外部改了内容、且用户没在输入时才覆盖（不冲掉正在打的字）。
    if (!_focus.hasFocus && widget.text != _ctl.text) {
      _ctl.text = widget.text;
    }
  }

  @override
  void dispose() {
    // **先 flush 再取消**（审计 P1-11）：写完最后一个字后 350ms 内卡片被
    // 重建（滚动/重排/切格）目前会静默丢字。
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      widget.onEdit?.call(widget.id, _ctl.text);
    }
    _focus.dispose();
    _ctl.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    // **捕获 id**（审计 P0-2）：卡片没有 key 时 Element 会按位置复用，
    // 350ms 后 widget.id 可能已经是另一条批注的了，字会写进别人身上。
    final String id = widget.id;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      widget.onEdit?.call(id, v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final double fs = widget.scale * 12 < 10 ? 10 : widget.scale * 12;
    return TextField(
      controller: _ctl,
      focusNode: _focus,
      minLines: 1,
      maxLines: null,
      onChanged: _changed,
      style: TextStyle(fontSize: fs, color: widget.color, height: 1.35),
      cursorColor: widget.color,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        contentPadding: EdgeInsets.zero,
        hintText: '写批注…',
        hintStyle:
            TextStyle(fontSize: fs, color: widget.color.withValues(alpha: 0.45)),
      ),
    );
  }
}
