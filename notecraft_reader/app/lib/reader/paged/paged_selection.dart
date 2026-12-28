// Notecraft · 分页纸上的文字命中与选择
//
// 分页之后浏览器那套选区就没了：EPUB 走「BookSource + 每页固定纸张」，一页上
// 只有一份排版结果（LaidOutPage）。于是「点在哪、选了哪些字、涂在哪」这三件事
// 必须由排版数据自己算 —— 这个文件就是那三件事。它只算：不画、不认识主题、
// 不碰缩放、不碰 UI。
//
// 坐标口径（与 paintLaidOutPage / page_highlights.dart 完全一致）：
// **对外给出的矩形一律是纸张坐标**，原点在纸张左上角、单位 point，调用方乘上
// 显示倍率就能贴到屏幕。PageItem 的 x/y 是相对**正文区**的（见
// [LaidOutPage.contentOrigin] 的注释），所以每条矩形都要补上 contentOrigin ——
// 这里漏加一次不会报错，只会让整块选区往左上角偏一个页边距，看起来「差不多
// 对」；所以口径只在这一层加，出口只有这两个函数。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../legacy/epub_engine/epub_layout.dart';

/// 一个落点：第 [page] 页、第 [itemIndex] 个 item 里的第 [charOffset] 个字。
///
/// [itemIndex] 是 `page.items` 的下标 —— 图片、分隔线也在那个表里，所以它
/// 不等于「第几个文字块」，别拿它去索引文字表。
///
/// [charOffset] 的口径是 `item.painter.plainText` 的下标：0 是第一个字，
/// 等于文本长度表示落在行尾之后 —— 「行尾空白算该行末尾」就是靠这个值表达。
// ── 双击选词 / 三击选段 ─────────────────────────────────────────────────────

/// 词边界字符集。CJK 逐字断词，西文按空白与常见标点断。
///
/// pdfrx 的 selectWord 也是这个思路（PDF 那边由它自己实现）。我们不引分词库：
/// 中文没有空格，按「连续 CJK 单字算一个词」最贴近直觉 —— 双击一个汉字只选它
/// 自己，双击一串英文选整个单词。
bool _isCjk(int code) =>
    (code >= 0x4E00 && code <= 0x9FFF) || // CJK 统一表意文字
    (code >= 0x3400 && code <= 0x4DBF) || // 扩展 A
    (code >= 0x3040 && code <= 0x30FF) || // 日文假名
    (code >= 0xAC00 && code <= 0xD7AF); // 韩文

/// 这个字符算不算「词的一部分」（西文词字符）。
bool _isWordChar(int code) =>
    (code >= 0x30 && code <= 0x39) || // 0-9
    (code >= 0x41 && code <= 0x5A) || // A-Z
    (code >= 0x61 && code <= 0x7A) || // a-z
    code == 0x5F || // _
    code == 0x27; // '

/// 双击 [hit] 处的**一个词**：返回该词的字符区间 [start, end)。
///
/// 判据（与 pdfrx 的 selectWord 语义对齐）：
///   · 落在 CJK 字上 → 只选这一个字；
///   · 落在西文词字符上 → 向左向右扩到词边界；
///   · 落在标点/空白上 → 返回 null（不选，与 pdfrx 一致）。
({int start, int end})? pagedWordAt(String text, int offset) {
  if (text.isEmpty) return null;
  final int at = offset.clamp(0, text.length - 1);
  final int code = text.codeUnitAt(at);
  if (_isCjk(code)) return (start: at, end: at + 1);
  if (!_isWordChar(code)) return null;
  int start = at;
  while (start > 0 && _isWordChar(text.codeUnitAt(start - 1))) {
    start--;
  }
  int end = at + 1;
  while (end < text.length && _isWordChar(text.codeUnitAt(end))) {
    end++;
  }
  return (start: start, end: end);
}

/// 三击 [hit] 处的**一整段**：返回该段文字的字符区间 [start, end)。
///
/// 「段」= 同一个 item（排版时一个 block 就是一个 item），所以直接取全文范围。
/// 跨 item 的选段没有意义：一个 item 就是一个段落/标题/列表项。
({int start, int end}) pagedParagraphAt(String text) =>
    (start: 0, end: text.length);

class PagedTextHit {
  const PagedTextHit({
    required this.page,
    required this.itemIndex,
    required this.charOffset,
    this.blockIndex,
    this.chapterIndex,
    this.blockCharOffset,
  });

  final int page;
  final int itemIndex;
  final int charOffset;

  /// 章内块下标（[TextItem.blockIndex]）—— **能跨重排存活的坐标**。
  ///
  /// 为什么必须有它（2026-11-17 实测）：`itemIndex` 是「本页 items 数组的下标」。
  /// 换个字号后同一段文字在新排版里可能落在第 0 个也可能第 3 个 item 上，
  /// 于是 `resolveTextAnchor` 按 `(itemIndex, charOffset)` 回查时**必然指到
  /// 别的段落**——这就是用户报的「EPUB 重排后笔记全错乱」。
  /// 块下标只在章节内容变化时才变，重排不变。
  ///
  /// null = 旧存档 / 表格派生块 / 排版器没给，这时退回 itemIndex（旧行为）。
  final int? blockIndex;

  /// **章下标**（spine 序号）—— 与 [blockIndex] 合起来才是完整坐标。
  ///
  /// 为什么需要它：`blockIndex` 是「**章内**第几块」，每章从 0 重新数。
  /// 没有章，`(blockIndex, charOffset)` 在整本书里不唯一 —— 第 2 章的第 3 块
  /// 与第 5 章的第 3 块会撞在一起。
  ///
  /// 对应 epub.js / foliate 的 CFI 里那一段 spine 索引（`/6/4[chap01]`）。
  ///
  /// null = 旧存档 / PDF（PDF 不重排，不需要这个坐标）。
  final int? chapterIndex;

  /// **块内字符偏移**（从这一块的第 0 个字算起）—— 重排后唯一稳定的坐标。
  ///
  /// 为什么必须单独存一个（用户 2026-11-20：「都按照章节来算了那你为啥不直接
  /// 记下你是第几个字到第几个字呢？」）：
  ///
  /// · [charOffset] 是 **item 内**偏移（`getPositionForOffset` 返回的），
  ///   而 `itemIndex` 重排后会变 ⟹ 两者合起来**不稳定**；
  /// · `blockFragments.start` 是 **块内**偏移 ⟹ 拿 item 内偏移去比，单位不同，
  ///   必然找错片段（这就是「字号一变笔记就偏移/抽风」的根因）。
  ///
  /// 存块内偏移之后，重排只需：`blockFragments` 里找 `start <= blockCharOffset`
  /// 的那一片，再用 `blockCharOffset - start` 还原 item 内偏移。全程不碰
  /// `itemIndex`，也就不会因为重排而失效。
  ///
  /// null = 旧存档（那时没记），退回按 `charOffset` 猜。
  final int? blockCharOffset;

  @override
  bool operator ==(Object other) =>
      other is PagedTextHit &&
      other.page == page &&
      other.itemIndex == itemIndex &&
      other.charOffset == charOffset &&
      other.blockIndex == blockIndex &&
      other.chapterIndex == chapterIndex &&
      other.blockCharOffset == blockCharOffset;

  @override
  int get hashCode => Object.hash(
    page,
    itemIndex,
    charOffset,
    blockIndex,
    chapterIndex,
    blockCharOffset,
  );

  @override
  String toString() =>
      'PagedTextHit(page: $page, item: $itemIndex, '
      'offset: $charOffset, block: ${blockIndex ?? '-'})';
}

/// 一段选中的文字。
class PagedSelection {
  const PagedSelection({
    required this.hits,
    required this.text,
    required this.rects,
  });

  /// 起点在前、终点在后。用户从下往上拖时 [pagedSelect] 会把顺序翻正 ——
  /// 它回答的是「这段选区是什么」，方向是外壳的事。
  final List<PagedTextHit> hits;

  /// 选中的原文，与 [LaidOutPage.plainText] 的同一段切片逐字相同。
  ///
  /// 就是一段**字符切片**，不做任何清洗：软换行不占字符（它是排版的结果，
  /// plainText 里没有对应的换行符），硬换行（原文本里真有换行）照原样留着 ——
  /// 抹掉它，这里返回的文字就和整本书别处（高亮、摘录、检索）看到的对不上了。
  final String text;

  /// **每行一条**的行矩形，纸张坐标。
  ///
  /// 不按字符切（一页几百条，画起来一条条都是缝），也不合成一个外接框
  /// （跨行时那个框会圈住半页无关的字）。纵向用整条行分带，相邻行的矩形因此
  /// 能严丝合缝地接起来。
  final List<ui.Rect> rects;
}

/// [paperPoint] 命中的那个字；没命中返回 null。
///
/// 「命中」的判据有三条，缺一不可：
///   1. 纵向落在某个文字块的高度内；
///   2. 纵向落在那一条**行**的分带内（不是「差不多在附近」）；
///   3. 横向不越过这一行第一个字的左沿 —— 行左边的空白（页边距、居中标题的
///      左半边）不是正文，点在那里不该选中任何东西。
/// 行尾之后（横向超过这一行最后一个字）**算命中**，落点取该行末尾：
/// 「行尾空白算该行末尾」，读者点在行末的空白里，本意就是把光标放到那句尾。
///
/// [pageIndex] 只用来填进返回的 [PagedTextHit.page]，命中判断完全靠 [page]
/// 自己的数据 —— 拿到的排版结果和页码对不上是调用方的事。
PagedTextHit? pagedHitTest(
  LaidOutPage page,
  ui.Offset paperPoint,
  int pageIndex,
) {
  // 纸张坐标 → 正文区坐标。之后所有比较都在正文区里做。
  final ui.Offset local = paperPoint - page.contentOrigin;

  for (var i = 0; i < page.items.length; i++) {
    final PageItem item = page.items[i];
    // 图、分隔线、矢量插图都不承载文字，跳过。
    if (item is! TextItem) continue;
    for (final TextPaintFragment piece in item.paintFragments) {
      final TextPainter painter = piece.painter;
      final String text = painter.plainText;
      if (text.isEmpty) continue;
      // 每个物理片段有自己的局部原点；逻辑偏移统一加上 piece.start，
      // 所以对上层始终只是同一个 TextItem 内的一段连续字符。
      final double originX = item.x + piece.dx;
      final double originY = item.y + piece.dy;

      final double dy = local.dy - originY;
      // 表格格子带上下 padding，整格高度才是命中带；普通段落按物理片段行带。
      final double hitH = item.isTableCell ? item.height : painter.height;
      if (dy < 0 || dy >= hitH) continue;

      final double dxRaw = local.dx - originX;
      final double rightLimit =
          item.availW + (item.isTableCell ? 1.0 : item.availW);
      if (dxRaw < 0 || dxRaw > rightLimit) continue;

      final List<_Line> lines = _linesOf(painter, logicalLength: piece.length);
      if (lines.isEmpty) continue;

      _Line line = lines.last;
      for (final _Line l in lines) {
        if (dy < l.bottom) {
          line = l;
          break;
        }
      }

      final double dx = local.dx - originX;
      if (dx < line.left) continue;

      if (dx > line.right) {
        final int tailEnd =
            line.end > line.start && text[line.end - 1] == "\n"
                ? line.end - 1
                : line.end;
        return PagedTextHit(
          page: pageIndex,
          itemIndex: i,
          charOffset: piece.start + tailEnd,
          blockIndex: item.blockIndex,
          blockCharOffset: item.blockCharOffset == null
              ? null
              : item.blockCharOffset! + piece.start + line.end,
        );
      }

      final double cursor = dy < line.bottom ? dy : line.bottom - 0.001;
      final int offset = painter
          .getPositionForOffset(ui.Offset(dx, cursor))
          .offset
          .clamp(line.start, line.end);
      final int logical = piece.start + offset;
      return PagedTextHit(
        page: pageIndex,
        itemIndex: i,
        charOffset: logical,
        blockIndex: item.blockIndex,
        blockCharOffset: item.blockCharOffset == null
            ? null
            : item.blockCharOffset! + logical,
      );
    }
  }
  return null;
}

/// 这个点是不是**压在某个字形上**（光标要不要变工字形）。
///
/// 与 [pagedHitTest] 的区别只在纵向：那个是「选文本」用的，行高包含行距留白，
/// 点在一行下方那一截空白里也算「离这行最近」，选文本时这是对的（不然要精确
/// 戳中字身才能选）。但光标不能那样 —— 用户的原话是「光标判定太大了，要和 pdf
/// 一样，只有落到文字上时才变」，所以这里要求点真的落在**字形盒**里。
bool pagedHitOnGlyph(
  LaidOutPage page,
  ui.Offset paperPoint,
  int pageIndex, {
  List<PagedLineBox>? lines,
}) {
  final PagedTextHit? hit = pagedHitTest(page, paperPoint, pageIndex);
  if (hit == null) return false;
  final PagedSelection? one = pagedSelect(page, pageIndex, hit, hit);
  // 空区间（点在一个字上）取不出矩形，这时退一步用「最近字」的字形盒判断。
  final ui.Rect? box = one == null || one.rects.isEmpty
      ? _glyphBoxAt(page, hit, lines)
      : one.rects.first;
  if (box == null) return false;
  // 纵向留 1px 容差：字形盒比行高低得多，不留容差会让 1 像素的抖动把光标
  // 在「工字形 / 箭头」之间来回切。
  return box.inflate(1).contains(paperPoint);
}

/// 一个落点所在那个字的字形盒（纸坐标）。取不到返回 null。
ui.Rect? _glyphBoxAt(
  LaidOutPage page,
  PagedTextHit hit, [
  List<PagedLineBox>? lines,
]) {
  if (hit.itemIndex < 0 || hit.itemIndex >= page.items.length) return null;
  final PageItem item = page.items[hit.itemIndex];
  if (item is! TextItem) return null;
  TextPaintFragment? found;
  for (final TextPaintFragment piece in item.paintFragments) {
    if (hit.charOffset >= piece.start && hit.charOffset < piece.end) {
      found = piece;
      break;
    }
  }
  if (found == null) return null;
  final TextPainter painter = found.painter;
  final int s = hit.charOffset - found.start;
  final int end = painter.plainText.length < s + 1
      ? painter.plainText.length
      : s + 1;
  if (s >= end) return null;
  final ui.Rect? ink = _inkBox(painter, s, end);
  if (ink == null) return null;
  return ink.shift(
    ui.Offset(item.x + found.dx, item.y + found.dy) + page.contentOrigin,
  );
}

/// 把 [a] 到 [b] 之间的一段文字取出来（含两端所指的字）。
///
/// 两个落点**在不同页**时返回 null —— 这个函数手里只有一页的排版结果，跨页的
/// 选择它无从算起；跨页由外壳按页拆成两条分别调用。
///
/// 落点落在图片/分隔线上、或下标越界时返回 null（取不出文字，硬凑一个空选区
/// 会让外壳以为「选上了但什么都没有」）。同一个字到同一个字（空区间）不算
/// 错误：返回空 text、空 rects 的选区。
PagedSelection? pagedSelect(
  LaidOutPage page,
  int pageIndex,
  PagedTextHit a,
  PagedTextHit b,
) {
  if (a.page != b.page) return null;

  // 正序化：用户多半是从下往上拖的，手往上走 a 就落在后面。
  final bool swapped =
      b.itemIndex < a.itemIndex ||
      (b.itemIndex == a.itemIndex && b.charOffset < a.charOffset);
  final PagedTextHit from = swapped ? b : a;
  final PagedTextHit to = swapped ? a : b;

  final int count = page.items.length;
  if (from.itemIndex < 0 ||
      to.itemIndex < 0 ||
      from.itemIndex >= count ||
      to.itemIndex >= count) {
    return null;
  }

  // item 下标 → 它在整页纯文本里的起点。口径必须与 LaidOutPage.plainText 逐字
  // 一致：只取 TextItem，item 之间插一个换行符（第一个之前不插）。算错了，选区
  // 的文字就会和检索/高亮看到的那份错开。
  final List<int> starts = List<int>.filled(count, -1);
  var offset = 0;
  for (var i = 0; i < count; i++) {
    final PageItem item = page.items[i];
    if (item is! TextItem) continue;
    if (offset > 0) offset += 1;
    starts[i] = offset;
    offset += item.text.length;
  }

  final int startBase = starts[from.itemIndex];
  final int endBase = starts[to.itemIndex];
  if (startBase < 0 || endBase < 0) return null; // 落在图片/分隔线上。

  final TextItem fromItem = page.items[from.itemIndex] as TextItem;
  final TextItem toItem = page.items[to.itemIndex] as TextItem;
  final int gFrom =
      startBase + from.charOffset.clamp(0, fromItem.text.length);
  final int gTo =
      endBase + to.charOffset.clamp(0, toItem.text.length);

  // text 直接切 page.plainText 的同一段：「按顺序拼接 item 文本」这件事全项目
  // 只允许有一处口径，重写一份就等于埋一处迟早要落后的重复。
  final List<ui.Rect> rects = <ui.Rect>[];
  if (gTo > gFrom) {
    for (var i = from.itemIndex; i <= to.itemIndex; i++) {
      final PageItem item = page.items[i];
      if (item is! TextItem) continue;
      final int len = item.text.length;
      final int s = i == from.itemIndex ? from.charOffset.clamp(0, len) : 0;
      final int e = i == to.itemIndex ? to.charOffset.clamp(0, len) : len;
      if (s >= e) continue;
      rects.addAll(_lineRects(item, page.contentOrigin, s, e));
    }
  }

  return PagedSelection(
    hits: <PagedTextHit>[from, to],
    text: page.plainText.substring(gFrom, gTo),
    rects: rects,
  );
}

/// 一页上**所有**文字行切好之后的几何（纸张坐标）。
///
/// [pagedHitTest] 的判据是「必须落在行分带内、且不越过行首左沿」，严格是为了
/// 「选中了哪几个字」不许含糊；但读者指到行首左侧的空白、指到页边距里，本意仍是
/// 「离我最近的那一行」。那种宽松落点由外壳那层（paged_text_selection.dart 的
/// pagedHitAtNearest）算，**底色仍是这一份**分行结果 —— 分行口径只允许有一处，
/// 多写一份就等着和切页错开一行。
class PagedLineBox {
  const PagedLineBox({
    required this.itemIndex,
    required this.start,
    required this.end,
    required this.box,
    this.blockIndex,
    this.blockStart,
    this.blockEnd,
  });

  /// 这一行属于第几个 item（page.items 的下标）。
  final int itemIndex;

  /// 这一行所属的**章内块下标**（[TextItem.blockIndex]）。
  ///
  /// 与 [itemIndex] 并行存在：`itemIndex` 是页内相对量，重排后失效；
  /// 块下标只在章节内容变化时才变。锚点回查优先用它（见 text_anchor.dart）。
  final int? blockIndex;
  final int? blockStart;
  final int? blockEnd;

  /// 字符区间，[start, end)，与选区矩形同一口径。
  final int start;
  final int end;

  /// 行分带 + 这一行文字的横向范围，**纸张坐标**。一个字都量不出宽度的空行
  /// 宽度为 0，纵向仍然可用 —— 挑最近的行只看纵向，不看宽度。
  final ui.Rect box;
}

/// 把一页拆成「一行一条」的几何表，按 item 顺序、行序排好。纸张坐标。
List<PagedLineBox> pagedLines(LaidOutPage page) {
  final List<PagedLineBox> out = <PagedLineBox>[];
  for (var i = 0; i < page.items.length; i++) {
    final PageItem item = page.items[i];
    if (item is! TextItem) continue;
    for (final TextPaintFragment piece in item.paintFragments) {
      final TextPainter painter = piece.painter;
      if (painter.plainText.isEmpty) continue;
      final ui.Offset shift = ui.Offset(
        item.x + piece.dx + page.contentOrigin.dx,
        item.y + piece.dy + page.contentOrigin.dy,
      );
      for (final _Line line in _linesOf(painter, logicalLength: piece.length)) {
        final int start = piece.start + line.start;
        final int end = piece.start + line.end;
        out.add(
          PagedLineBox(
            itemIndex: i,
            blockIndex: item.blockIndex,
            start: start,
            end: end,
            blockStart: item.blockCharOffset == null
                ? null
                : item.blockCharOffset! + start,
            blockEnd: item.blockCharOffset == null
                ? null
                : item.blockCharOffset! + end,
            box: ui.Rect.fromLTRB(
              line.left + shift.dx,
              line.top + shift.dy,
              line.right + shift.dx,
              line.bottom + shift.dy,
            ),
          ),
        );
      }
    }
  }
  return out;
}

// ── 内部：一行怎么切、坐标怎么挪 ────────────────────────────────────────────

/// 一行在某个 item 里的位置。坐标是 **painter 局部**的（原点在块左上角），
/// 还没加 item.x/y、更没加 contentOrigin —— 偏移只在下游加一次。
class _Line {
  const _Line({
    required this.start,
    required this.end,
    required this.top,
    required this.bottom,
    required this.left,
    required this.right,
  });

  /// 字符区间，`[start, end)`。
  final int start;
  final int end;

  /// 这一行的纵向分带。
  final double top;
  final double bottom;

  /// 这一行文字的横向范围（第一个字左沿到最后一个字右沿）。空行记成 0。
  final double left;
  final double right;
}

/// 把一个文字块拆成一行行。
///
/// 两件事都刻意跟排版层对齐：
///   * **纵向分带按行高累加**（`LineMetrics.height` 逐个加），与切页时找断点
///     是同一个口径（epub_layout.dart 里那个 `_lineTop`）。不按 baseline 也
///     不按墨迹框：那两个受 leading 分配影响，平台之间能差几像素，累积起来分带
///     之间就会留缝，缝里的点谁也命不中。
///   * **行的字符区间**由「下一行的起点」界定，起点则用
///     `getPositionForOffset(0, 行中高度)` 问出来 —— 排版层问断点问的是同一个
///     问题，两边必须给出同一个答案，否则选区会和切页的位置错开一行。
List<_Line> _linesOf(TextPainter painter, {int? logicalLength}) {
  final String text = painter.plainText;
  final int length = (logicalLength ?? text.length).clamp(0, text.length);
  if (length <= 0) return const <_Line>[];
  final List<LineMetrics> metrics = painter.computeLineMetrics();
  if (metrics.isEmpty) return const <_Line>[];

  final List<double> tops = <double>[];
  var y = 0.0;
  for (final LineMetrics m in metrics) {
    tops.add(y);
    y += m.height;
  }

  final List<int> starts = <int>[];
  for (var i = 0; i < metrics.length; i++) {
    // 第 0 行永远是 0：它是整块的起点。
    if (i == 0) {
      starts.add(0);
      continue;
    }
    final double mid = tops[i] + metrics[i].height / 2;
    final int asked = painter.getPositionForOffset(ui.Offset(0, mid)).offset;
    // 单调兜底：问出来的值不该比上一行的起点还小，小了就是极端窄宽度下问糊了。
    starts.add(asked.clamp(starts[i - 1], length));
  }

  final List<_Line> out = <_Line>[];
  for (var i = 0; i < metrics.length; i++) {
    final int start = starts[i];
    final int end = i + 1 < starts.length ? starts[i + 1] : length;
    final ui.Rect? ink = _inkBox(painter, start, end);
    out.add(
      _Line(
        start: start,
        end: end,
        top: tops[i],
        bottom: tops[i] + metrics[i].height,
        left: ink?.left ?? 0,
        right: ink?.right ?? 0,
      ),
    );
  }
  return out;
}

/// item 内 `[s, e)` 这段文字按行切成矩形（每行一条，纸张坐标）。
List<ui.Rect> _lineRects(TextItem item, ui.Offset origin, int s, int e) {
  final List<ui.Rect> out = <ui.Rect>[];
  for (final TextPaintFragment piece in item.paintFragments) {
    final int ps = s > piece.start ? s : piece.start;
    final int pe = e < piece.end ? e : piece.end;
    if (ps >= pe) continue;
    final TextPainter painter = piece.painter;
    final int localS = ps - piece.start;
    final int localE = pe - piece.start;
    final ui.Offset shift = ui.Offset(
      item.x + piece.dx + origin.dx,
      item.y + piece.dy + origin.dy,
    );
    for (final _Line line in _linesOf(painter, logicalLength: piece.length)) {
      final int ls = localS > line.start ? localS : line.start;
      final int le = localE < line.end ? localE : line.end;
      if (ls >= le) continue;
      final ui.Rect? ink = _inkBox(painter, ls, le);
      final double left =
          ink?.left ??
          painter.getOffsetForCaret(TextPosition(offset: ls), ui.Rect.zero).dx;
      final double right = ink?.right ?? left;
      out.add(
        ui.Rect.fromLTRB(
          left + shift.dx,
          line.top + shift.dy,
          right + shift.dx,
          line.bottom + shift.dy,
        ),
      );
    }
  }
  return out;
}

/// `[s, e)` 这串字的字框并集（painter 局部坐标）；一个字框都拿不到时返回
/// null（比如区间里只有那个不占宽度的换行符）。
ui.Rect? _inkBox(TextPainter painter, int s, int e) {
  if (e <= s) return null;
  final boxes = painter.getBoxesForSelection(
    TextSelection(baseOffset: s, extentOffset: e),
  );
  if (boxes.isEmpty) return null;
  double left = double.infinity;
  double top = double.infinity;
  double right = double.negativeInfinity;
  double bottom = double.negativeInfinity;
  for (final box in boxes) {
    final ui.Rect r = box.toRect();
    if (r.left < left) left = r.left;
    if (r.top < top) top = r.top;
    if (r.right > right) right = r.right;
    if (r.bottom > bottom) bottom = r.bottom;
  }
  return ui.Rect.fromLTRB(left, top, right, bottom);
}
