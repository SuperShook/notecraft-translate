/// 文字锚点：**唯一能跨重排存活的位置**。
///
/// 为什么要有它（用户 2026-11-16：点笔记/书签跳转"总差一页半页"）：
/// 我们存的位置是「第几页 + 纸上的矩形」。这两样都是**某一次排版的产物** ——
/// 换字号、换页边距、换窗口宽度、进退双书，排版一变页码就全变，矩形更是直接
/// 作废。于是跳转只能靠"按比例换算页码"（`page * newCount / oldCount`），
/// 那是个近似：一章从 10 页变 12 页时，第 5 页可能在新的第 6 页也可能在第 7 页
/// ⟹ 用户看到的「差一页半页」。
///
/// 成熟库都不存页码，存**文字锚点**：
///
/// | 库 | 锚点 | 跳转时怎么用 |
/// |---|---|---|
/// | epub.js | **CFI**（DOM 路径 + 字符偏移） | `cfiFromLocation` → `display(cfi)` |
/// | Readium | `Locator{href, progression, text{...}}` | `navigator.go(locator)` |
/// | foliate-js | CFI | `view.goTo(target)` |
/// | **我们** | **`(itemIndex, charOffset)`** | 本文件：在当前排版里重新定位 |
///
/// 我们的锚点形式是 `PagedTextHit`（`paged_selection.dart`），
/// `PagedMarkSegment.from/to` 已经是它、**而且已经落盘**了
/// （`paged_text_selection.dart` 的 `_hitToJson`）—— 缺的只是"用它跳"。
///
/// 这个文件只做**纯计算**：给定锚点 + 一个能取页的闭包，算出「现在在第几页、
/// 页内纸张 Y 是多少」。不依赖 Flutter widget，可单测。
library;

import 'paged_selection.dart' show PagedLineBox, PagedTextHit;

/// 解析结果：当前排版下的落点。
class TextAnchorHit {
  const TextAnchorHit({required this.page, required this.paperY});

  /// 当前排版下这一锚点所在的页（0 基）。
  final int page;

  /// 页内**正文区**纸张 Y（与 `jumpPaperY` 同一口径，不含页边距）。
  ///
  /// 取"包含该字符的那一行的上边缘"，不取字符本身的 box —— 让落点对齐行首，
  /// 视觉上比"对齐到某个字的基线上"稳定（同一段文字重排后行高可能变）。
  final double paperY;

  @override
  String toString() =>
      'TextAnchorHit(page=$page, paperY=${paperY.toStringAsFixed(1)})';
}

/// 把文字锚点解析成当前排版下的 `(page, paperY)`。
///
/// 参数：
/// - [anchor]：锚点（itemIndex 是这一页里第几个排版块，charOffset 是该块内的字符下标）；
/// - [pageCount]：当前排版的页数；
/// - [linesAt]：取某一页的**行表**（宿主传
///   `(p) { final laid = book.laidOutAt(p); return laid == null ? null : pagedLines(laid); }`）。
///   故意不直接收 `LaidOutPage`：那样这个函数就没法在纯测试里用了。
/// - [hintPage]：**从哪一页开始找**。传"旧页号"能显著减少扫描量：
///   重排通常只让位置漂几页，从旧页号向两边扩比从头扫快得多；
/// - [maxScan]：最多扫多少页（防止一本 5000 页的书把 UI 卡住）。找不到就返回 null，
///   调用方退回"按页号落位"。
///
/// 返回 null 的两种情况（都不算错，只是"这个锚点失效了"）：
/// 1. 扫了 [maxScan] 页还没找到 —— 书被改过/锚点太旧；
/// 2. 该 itemIndex 在新排版里不存在（章节被删）。
TextAnchorHit? resolveTextAnchor({
  required PagedTextHit anchor,
  required int pageCount,
  required List<PagedLineBox>? Function(int page) linesAt,
  int hintPage = 0,
  int maxScan = 60,
}) {
  if (pageCount <= 0 || maxScan <= 0) return null;
  final int hint = hintPage.clamp(0, pageCount - 1);

  // 从 hint 开始向两边扩：0, +1, -1, +2, -2, …（近处优先）
  for (int step = 0; step < maxScan; step++) {
    final List<int> candidates = <int>[
      if (step == 0) hint else ...<int>[
        if (hint + step < pageCount) hint + step,
        if (hint - step >= 0) hint - step,
      ],
    ];
    for (final int page in candidates) {
      final List<PagedLineBox>? lines = linesAt(page);
      if (lines == null) continue;
      final TextAnchorHit? hit = _hitInPage(lines, page, anchor);
      if (hit != null) return hit;
    }
  }
  return null;
}

/// 在**一页**里找锚点。找不到返回 null。
TextAnchorHit? _hitInPage(
    List<PagedLineBox> lines, int page, PagedTextHit anchor) {
  // ── ① 首选：按块下标匹配（能跨重排存活的真坐标）─────────────────
  //
  // 为什么它排在 itemIndex 前面（2026-11-17）：itemIndex 是「本页 items 数组
  // 的下标」，换个字号同一段文字可能落到第 0 个也可能第 3 个 item 上 ⟹ 按它
  // 回查必然指到别的段落（用户报的「EPUB 重排后笔记全错乱」）。
  // 块下标只在章节内容变化时才变，重排不变。
  final int? wantBlock = anchor.blockIndex;
  if (wantBlock != null) {
    final TextAnchorHit? byBlock =
        _hitByBlock(lines, page, wantBlock, anchor.charOffset);
    if (byBlock != null) return byBlock;
  }
  // ── ② 旧路：按 itemIndex 匹配（旧存档没有 blockIndex 时走这条）───────
  for (final PagedLineBox b in lines) {
    if (b.itemIndex != anchor.itemIndex) continue;
    // `[start, end)` 与 `charOffset` 同一口径（块内字符下标）。
    if (anchor.charOffset < b.start || anchor.charOffset >= b.end) {
      // 边界情况：锚点正好落在行尾（charOffset == end）时，仍算这一行 ——
      // 否则"最后一行的最后一个字"会找不到、退回按页号落位。
      if (anchor.charOffset != b.end) continue;
    }
    return TextAnchorHit(page: page, paperY: b.box.top);
  }
  return null;
}

/// 按**块下标**在一页里找锚点。找不到返回 null（交给 itemIndex 兜底）。
///
/// 匹配规则与 [ _hitInPage ] 的 ② 段同一口径：同一块内，`charOffset` 落在
/// 该行 `[start, end)` 里就命中；落在行尾（== end）也算，否则最后一行的
/// 最后一个字会找不到。
///
/// 一个块在一页里可能被切成多行、甚至跨页只剩一截 —— 行表里同 blockIndex
/// 的多行都在 [lines] 里，按顺序找第一个命中的即可（行序即排版顺序）。
TextAnchorHit? _hitByBlock(
    List<PagedLineBox> lines, int page, int blockIndex, int charOffset) {
  for (final PagedLineBox b in lines) {
    if (b.blockIndex != blockIndex) continue;
    if (charOffset < b.start || charOffset >= b.end) {
      if (charOffset != b.end) continue;
    }
    return TextAnchorHit(page: page, paperY: b.box.top);
  }
  return null;
}
