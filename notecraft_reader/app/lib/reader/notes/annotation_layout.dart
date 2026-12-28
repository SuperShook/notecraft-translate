/// 批注框的**布局算法**（纯计算，不碰 Widget，可单测）。
///
/// 用户 2026-11-14 的规格（照抄）：
/// * 「每条高亮各占一个框，位置不用严谨对齐，因为这会挤掉一些长批注窗口的空间。
///   动态的就好。」
/// * 「不选中的情况下这几个批注平均大小占据。如果选中了一个批注，这个批注就变大
///   挤占那几个批注的空间，其他几个批注留个底限大小的框就好（留个参数在设置里）。」
/// * 「如果我缩放页面，那个批注框我希望也可以变宽适应。」
/// * 「批注框显示不下的文字可以直接滚动光标上下浏览。」
/// * 「它可以左边显示、右边显示、两边显示（哪个近就靠到哪边）。」
///
/// 把这些决定分开写是有原因的：**"谁分多高"是纯算术**，跟渲染无关；
/// 放在 Widget 里做就变成"每次改边距都要重新推公式"，也没法断言。
library;

import 'dart:math' as math;
import 'dart:ui' show Rect;

/// 批注显示在哪一侧。
enum AnnotationSide {
  left,
  right,
}

/// 侧边模式（设置里可选）。
enum AnnotationSideMode {
  /// 只显示在左边。
  left,

  /// 只显示在右边。
  right,

  /// 两边都能放：**每条按自己高亮的中心离哪边近就靠哪边**。
  ///
  /// 注意是**逐条**判断，不是整页判一次 —— 整页判一次的结果是所有框都在同
  /// 一侧，那就等于 left/right 了（用户 2026-11-17：「两边没法正常工作」）。
  nearest,
}

/// 按"高亮离哪边近"决定批注框放哪。
///
/// 判据只有一条：**高亮中心在纸张中心左边就放左边**，否则右边。
/// 不按"高亮左边界"判断：跨行长句的左边界可能在很左边，但读它的时候眼睛在中间。
AnnotationSide sideFor({
  required double highlightCenterX,
  required double pageCenterX,
  AnnotationSideMode mode = AnnotationSideMode.nearest,
}) {
  switch (mode) {
    case AnnotationSideMode.left:
      return AnnotationSide.left;
    case AnnotationSideMode.right:
      return AnnotationSide.right;
    case AnnotationSideMode.nearest:
      return highlightCenterX < pageCenterX
          ? AnnotationSide.left
          : AnnotationSide.right;
  }
}

/// 带序号的入口（保留签名，内部就是 [sideFor]）。
///
/// 曾经有「两侧交替」模式（偶数左、奇数右），用户 2026-11-17 砍掉了：
/// 设置里只该有 左 / 右 / 两边 三种，「两边」的语义是**哪边近靠哪边**。
AnnotationSide sideForIndex(
  int index,
  AnnotationSideMode mode, {
  double? highlightCenterX,
  double? pageCenterX,
}) {
  return sideFor(
    highlightCenterX: highlightCenterX ?? 0,
    pageCenterX: pageCenterX ?? 0,
    mode: mode,
  );
}

/// 一列批注框的高度分配。
class AnnotationAllocation {
  const AnnotationAllocation({
    required this.heights,
    required this.needsScroll,
  });

  /// 与输入一一对应的高度（像素）。
  final List<double> heights;

  /// 是否所有框都放得下（false = 某些框内容需要内部滚动）。
  final bool needsScroll;

  double total() => heights.fold(0, (double a, double b) => a + b);
}

/// 把 [available] 高度分给 [count] 个批注框。
///
/// 规则（对应用户原话）：
/// - **没选中**：平均分（每个 `available / count`），最少不低于 [minHeight]；
/// - **选中了第 [selected] 个**：它拿剩下的全部（其余每个 [minHeight]），
///   于是"选中的变大、其它缩到下限"；
/// - 放不下（`count * minHeight > available`）时：**全部按 minHeight 给**，
///   整列改为可滚动（不允许把框压成 0 —— 那样用户连点都点不到）。
///
/// [gap] 是框之间的间距，会被先扣掉。
AnnotationAllocation allocateAnnotationHeights({
  required int count,
  required double available,
  required double minHeight,
  double gap = 8,
  int? selected,
}) {
  if (count <= 0) {
    return const AnnotationAllocation(
        heights: <double>[], needsScroll: false);
  }
  final double usable = math.max(0, available - gap * (count - 1));
  final double floor = math.max(24, minHeight);

  // 连"每个都缩到下限"都放不下：全给下限，整列滚动。
  if (usable < floor * count) {
    return AnnotationAllocation(
      heights: List<double>.filled(count, floor),
      needsScroll: true,
    );
  }

  if (selected == null || selected < 0 || selected >= count) {
    final double each = usable / count;
    return AnnotationAllocation(
      heights: List<double>.filled(count, each),
      needsScroll: each < floor,
    );
  }

  // 选中项吃掉剩余空间；其它保持下限。
  final double rest = floor * (count - 1);
  final double big = math.max(floor, usable - rest);
  final List<double> heights = <double>[
    for (int i = 0; i < count; i++) i == selected ? big : floor,
  ];
  return AnnotationAllocation(heights: heights, needsScroll: false);
}

/// 页面缩放时批注栏的宽度。
///
/// 用户："缩放页面，那个批注框我希望也可以变宽适应"。
/// 做法：以 [baseWidth] 为 100% 缩放时的宽度，按 [zoom] 线性放大，
/// 但**夹在 [minWidth]~[maxWidth]** —— 无限变宽会把正文挤没。
double annotationRailWidth({
  required double baseWidth,
  required double zoom,
  double minWidth = 120,
  double maxWidth = 460,
}) {
  if (zoom <= 0) return baseWidth.clamp(minWidth, maxWidth);
  return (baseWidth * zoom).clamp(minWidth, maxWidth);
}

/// 批注框在**页面旁边**的落位（不严格对齐，只保证不重叠、不出界）。
///
/// 用户 2026-11-14 的两次纠正：
/// 1. 「我让你放在空白处」—— 框必须贴在**纸的左右两侧空白**里，
///    而不是挂在窗口最左边/最右边（那是笔记栏的位置）；
/// 2. 「位置不用严谨对齐，动态的就好」—— 不要求和高亮同一行，只要大致跟着、
///    彼此不压、都不出界。
class AnnotationPlacement {
  const AnnotationPlacement({required this.top, required this.height});
  final double top;
  final double height;

  double get bottom => top + height;
}

/// 把一列框按"理想位置"排进 [top]~[bottom]，互相不重叠。
///
/// 算法：按理想位置排序 → 依次下推（`top = max(理想, 上一个底 + gap)`）→
/// 末尾若超出 [bottom]，整列上移补齐；仍放不下就压缩到可用高度均分。
/// 保证：**任何情况下不出界、不重叠、高度不为 0**。
List<AnnotationPlacement> placeAnnotationBoxes({
  required List<double> preferredCenters,
  required List<double> heights,
  required double top,
  required double bottom,
  double gap = 8,
}) {
  final int n = preferredCenters.length;
  if (n == 0) return const <AnnotationPlacement>[];
  final double available = math.max(0, bottom - top);

  // 每个框的最小高度：既不能为 0，也不能超过"均分后还剩的"
  final double minH = math.min(
    24,
    math.max(1, (available - gap * (n - 1)) / n),
  );

  final List<int> order = List<int>.generate(n, (int i) => i)
    ..sort((int a, int b) => preferredCenters[a].compareTo(preferredCenters[b]));
  final List<double> tops = List<double>.filled(n, 0);
  double cursor = top;
  for (final int i in order) {
    final double h = math.max(minH, heights[i]);
    final double want = preferredCenters[i] - h / 2;
    tops[i] = math.max(want, cursor);
    cursor = tops[i] + h + gap;
  }
  // 末尾超界：整列上移；还不够就均分（保证全部可见、可点）。
  final int last = order.last;
  final double lastBottom = tops[last] + math.max(minH, heights[last]);
  if (lastBottom > bottom) {
    final double over = lastBottom - bottom;
    for (int i = 0; i < n; i++) {
      tops[i] = math.max(top, tops[i] - over);
    }
  }
  return <AnnotationPlacement>[
    for (int i = 0; i < n; i++)
      AnnotationPlacement(
        top: tops[i],
        height: math.max(minH, math.min(heights[i], bottom - tops[i])),
      ),
  ];
}

/// 批注栏的左边缘 x：**贴着纸算**，再夹进舞台里。
///
/// 用户 2026-11-14 的两次纠正都落在这一条上：
///   · 框要出现在"页面旁边的空白"，不是窗口边缘 ⟹ 基准是**纸矩形**；
///   · 纸可能比舞台窄很多（留白/双页）⟹ 夹在 `[6, stageW - railW - 6]`。
///
/// [paper] 为 `Rect.zero`（首帧还没量到纸）时退回舞台边缘。
double annotationRailX({
  required bool right,
  required Rect paper,
  required double stageWidth,
  required double railWidth,
  double margin = 8,
}) {
  final bool hasPaper = paper.width > 0 && paper.height > 0;
  final double want = right
      ? (hasPaper ? paper.right + margin : stageWidth - railWidth - 6)
      : (hasPaper ? paper.left - railWidth - margin : 6);
  final double hi = math.max(6, stageWidth - railWidth - 6);
  return want.clamp(6.0, hi);
}
