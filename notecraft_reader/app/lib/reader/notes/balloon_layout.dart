/// 边注栏「气球」布局：**逐常量照抄 WordCraft（Rust, MIT/Apache-2.0）的
/// `crates/layout/src/balloons.rs`**，只换成 Dart 与我们的坐标系。
///
/// 为什么照抄而不是继续自己发明：它的数值与规则是 Word 的实测口径
/// （每页右侧 216pt、卡片宽 198pt、卡片顶端 = 锚点上方 10pt、两遍避让、
/// 放不下就丢弃而不是画出纸外）。上一版我按自己脑补的坐标做，出来是错的。
///
/// **纯函数，不碰 Widget**：输入"锚点 + 卡片高度"，输出"卡片矩形 + 两段引线"。
/// 这样渲染层只负责照着画，坐标不会因为 Widget 测量顺序而错位。
///
/// 来源与许可：<https://github.com/storytold/wordcraft>（MIT / Apache-2.0 双协议）。
library;

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// WordCraft / Word 的实测常量（单位 pt，与页面坐标同一尺度）。
class BalloonSpec {
  const BalloonSpec({
    this.markupArea = 216,
    /// 页面与卡片之间的留白（`SIDE`）。
    ///
    /// 默认值**保持 WordCraft 的 9**（常量保真，测试钉着）。
    /// 运行时 `BalloonLayer` 显式传 0 —— 用户 2026-11-17：「批注框应该贴着
    /// 页面，不要留下空隙」。要贴边的调用方自己传 `side: 0`，
    /// 不要改默认值（那会让「常量照抄 WordCraft」那条测试失去意义）。
    this.side = 9,
    this.gap = 6,
    this.pad = 5,
    this.stripe = 3,
    this.edge = 12,
    this.minCard = 18,
  });

  /// 页面右侧为批注让出的宽度（WordCraft 的 `MARKUP_AREA`）。
  final double markupArea;

  /// 页面与卡片之间、卡片与页面外侧之间的留白（`SIDE`）。
  final double side;

  /// 卡片之间的间距（`GAP`）。
  final double gap;

  /// 卡片内边距（`PAD`）。
  final double pad;

  /// 卡片左侧作者色竖条的宽度（`STRIPE`）。
  final double stripe;

  /// 页顶/页底保留的空白（`EDGE`）。
  final double edge;

  /// 放不下时的最小卡片高度；比这个还小就**不再画**（`MIN_CARD`）。
  final double minCard;

  /// 卡片宽度：`MARKUP_AREA - 2*SIDE`（WordCraft：216 - 18 = 198）。
  double get cardWidth => markupArea - 2 * side;

  /// 卡片内容区宽度：去掉色条与两侧内边距（216-18-3-10 = 185）。
  double get innerWidth => cardWidth - stripe - 2 * pad;
}

/// 一条待排的批注气球（锚点 + 期望高度）。
class BalloonInput {
  const BalloonInput({
    required this.anchorX,
    required this.anchorY,
    required this.height,
    this.id = '',
    this.anchorRect,
  });

  /// 锚点：评论起点在**行脚**的位置（WordCraft 用 caret 的 `x` 与 `top + height`）。
  final double anchorX;
  final double anchorY;

  /// 卡片期望高度（由文字排版测出来；这里只管摆放）。
  final double height;

  /// 整条高亮的外接框（页面坐标系）。引线连它靠列那一侧的**顶角**。
  final Rect? anchorRect;

  /// 稳定 id（调用方用来把结果映射回批注）。
  final String id;
}

/// 摆放结果：卡片矩形 + 是否被裁切。
class BalloonPlaced {
  const BalloonPlaced({
    required this.id,
    required this.rect,
    required this.anchor,
    required this.clipped,
    required this.inputHeight,
    this.anchorRect,
  });

  final String id;

  /// 卡片在**页面坐标系**里的矩形（右侧时为 `x >= pageWidth`）。
  final Rect rect;

  /// 原锚点（画引线用）。
  final Offset anchor;

  /// 因为可用高度不够而被裁切（WordCraft 的 `fit_box(items, avail - PAD)`）。
  final bool clipped;

  /// 裁切前的期望高度。
  final double inputHeight;

  /// 整条高亮的外接框（引线取它的顶角）。
  final Rect? anchorRect;

  double get top => rect.top;
  double get bottom => rect.bottom;
}

/// 引线的两段（WordCraft：沿基线虚线到页缘，再从页缘实线斜到卡片）。
class BalloonLeader {
  const BalloonLeader({
    required this.from,
    required this.elbow,
    required this.to,
  });

  /// 锚点。
  final Offset from;

  /// 页缘上的折点（虚线段终点、实线段起点）。
  final Offset elbow;

  /// 卡片一侧的落点（WordCraft 用 `top + 8`）。
  final Offset to;
}

/// 一次布局的完整结果。
class BalloonLayout {
  const BalloonLayout({
    required this.placed,
    required this.dropped,
    required this.markupRect,
    required this.cardWidth,
    required this.innerWidth,
    required this.pageEdgeX,
    required this.rightSide,
    this.scale = 1,
  });

  /// 真正画出来的卡片（已按锚点顺序）。
  final List<BalloonPlaced> placed;

  /// 因为页面放不下而没有画的条数（WordCraft：`break` 丢弃，不画到纸外）。
  final int dropped;

  /// 批注区矩形（页面右侧为 `x >= pageWidth`；左侧为 `x < 0`）。
  final Rect markupRect;

  final double cardWidth;
  final double innerWidth;

  /// 纸靠批注那一侧的边缘 x（右模式 = 纸右缘，左模式 = 纸左缘）。
  ///
  /// 引线的折点必须落在这里。老代码用 `markupRect.left`：左模式下那是
  /// 「纸左缘 - 批注区宽」，也就是画布最左缘 ⟹ 虚线横穿整个卡片溢出到框外。
  final double pageEdgeX;

  /// 卡片在哪一侧（引线终点取哪条边要用它）。
  final bool rightSide;

  /// 本次布局的缩放（`markupArea / 216`）。引线的 8pt 偏移要按它换算。
  final double scale;

  List<BalloonLeader> leaders() {
    final List<BalloonLeader> out = <BalloonLeader>[];
    for (final BalloonPlaced p in placed) {
      // 折点 = **纸缘**（不是批注区左缘）；终点 = **卡片靠纸那条边**。
      //
      // 老代码两处都写 `markupRect.left`：左模式下它是「纸左缘 - 批注区宽」，
      // 于是虚线从锚点一路画到画布最左边，横穿卡片（用户 2026-11-17：
      // 「线连到框上会溢出一块虚线」）。
      // **端点口径照 BookxNote（函数 0x3AB500）**：
      // 它用 `QRect::topRight` / `topLeft` 取「高亮与笔记列各自靠对方那一侧的
      // 顶角」，两点直接连一条线（drawLines x4），没有额外的折点。
      //
      // 之前我们用「纸缘折点 + 卡片顶端下方 8pt」，那是 WordCraft 的形状，
      // 与 BookxNote 不同源 —— 用户看到的「线的端点没连到高亮」就是这么来的：
      // 起点取的是高亮外接框的**右下角**，多行时落在最宽那行的右缘。
      final Rect? ar = p.anchorRect;
      final Offset from = ar == null
          ? p.anchor
          : (rightSide ? ar.topRight : ar.topLeft);
      final Offset to = Offset(
        rightSide ? p.rect.left : p.rect.right,
        p.rect.top,
      );
      out.add(BalloonLeader(from: from, elbow: to, to: to));
    }
    return out;
  }
}

/// 按 WordCraft 的规则摆放一页上的批注气球。
///
/// 规则（逐条对应它的注释）：
/// 1. 每张卡片"尽量靠近自己的锚点"，但**不许压到上一张**；
/// 2. 卡片顶端取 `锚点 y - 10`（所以引线天生带一点斜度），且不小于上一张底 + GAP；
/// 3. 然后**从页底往上反扫**，把放不下的顶上去；
/// 4. 再正扫一次；剩余空间连 MIN_CARD 都没有时 → **丢弃剩下的**；
/// 5. 卡片比可用高度高 → 裁切到可用高度（`clipped`）。
BalloonLayout layoutBalloons({
  required List<BalloonInput> inputs,
  required double pageWidth,
  required double pageHeight,
  bool rightSide = true,
  BalloonSpec spec = const BalloonSpec(),
}) {
  final double topMin = spec.edge;
  final double bottom = math.max(pageHeight - spec.edge, spec.edge + spec.minCard);
  // 批注区：右侧从 pageWidth 往右 216；左侧从 -216 到 0。
  // 右侧：从纸右缘往右铺 markupArea；左侧：从纸左缘往左铺（**不是从 0 往左**，
  // 上一版写成 -markupArea 是错的 —— 纸不在 x=0 时卡片会跑到屏幕外）。
  final Rect markup = rightSide
      ? Rect.fromLTWH(pageWidth, 0, spec.markupArea, pageHeight)
      : Rect.fromLTWH(pageWidth - spec.markupArea, 0, spec.markupArea, pageHeight);
  // **保守移植**：卡片宽度固定 198pt（WordCraft 的 MARKUP_AREA-2*SIDE），
  // 不做"按剩余空白收窄"这种自创逻辑 —— 宽度是规格的一部分，不是自适应量。
  final double cardW = spec.cardWidth;
  final double cardX =
      rightSide ? pageWidth + spec.side : pageWidth - spec.side - cardW;

  final List<BalloonInput> list = List<BalloonInput>.of(inputs)
    ..sort((BalloonInput a, BalloonInput b) {
      final int byY = a.anchorY.compareTo(b.anchorY);
      return byY != 0 ? byY : a.anchorX.compareTo(b.anchorX);
    });

  // ① 正扫：尽量贴锚点（顶端 = 锚点上方 10）
  final List<double> tops = List<double>.filled(list.length, topMin);
  double next = topMin;
  for (int i = 0; i < list.length; i++) {
    final double t = math.max(list[i].anchorY - 10, next);
    tops[i] = t;
    next = t + list[i].height + spec.gap;
  }
  // ② 反扫：从页底往上顶
  double limit = bottom;
  for (int i = list.length - 1; i >= 0; i--) {
    if (tops[i] + list[i].height > limit) {
      tops[i] = limit - list[i].height;
    }
    limit = tops[i] - spec.gap;
  }

  // ③ 再正扫：落最终位置；放不下的丢弃
  final List<BalloonPlaced> placed = <BalloonPlaced>[];
  int dropped = 0;
  next = topMin;
  for (int i = 0; i < list.length; i++) {
    final double top = math.max(tops[i], next);
    if (top + spec.minCard > bottom + 0.5) {
      dropped = list.length - i;
      break;
    }
    final double avail = bottom - top;
    final bool clipped = list[i].height > avail;
    final double h = clipped ? avail : list[i].height;
    placed.add(BalloonPlaced(
      id: list[i].id,
      rect: Rect.fromLTWH(cardX, top, spec.cardWidth, h),
      anchor: Offset(list[i].anchorX, list[i].anchorY),
      clipped: clipped,
      inputHeight: list[i].height,
      anchorRect: list[i].anchorRect,
    ));
    next = top + h + spec.gap;
  }

  return BalloonLayout(
    placed: placed,
    dropped: dropped,
    markupRect: markup,
    cardWidth: cardW,
    innerWidth: spec.innerWidth,
    pageEdgeX: pageWidth,
    rightSide: rightSide,
    scale: spec.markupArea / 216.0,
  );
}

/// 边注栏支持的视图档。
///
/// 2026-11-15 起**全部支持**：气球层改成"每个可见 pane×col 一个实例"，
/// 每层只读自己那一格的纸与高亮（见 `_balloonLayerFor`），所以双书与拆分
/// 不再需要特判。这个函数保留是为了让测试能钉住"不许再退回单档位假设"。
bool annotationsSupported({required bool dualBook, required bool split}) => true;
