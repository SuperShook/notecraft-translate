// ocr/translate_block.dart
// P0：把「行级 span」合并成「块级 TranslateBlock」。
//
// 为什么需要这一层（见 docs/PDF翻译与星图-整链路实施指导.md §2）：
//   * 翻译要以「块」为单位（标题/正文段/图注/表格标题），行级太碎
//   * PaperDuet 的「双击先译这一段」「指向一段两边同时亮」靠的就是块级 ID 映射
//   * 行级 span 无法表达「这一段是标题」这类语义
//
// 硬约束：**不改 SpanList**（它经过大量 golden 对账）。本文件只消费它。
//
// 输入统一：原生 PDF 与扫描 PDF 都在 span 层汇合（bbox_px 同为位图像素），
// 所以这里不区分来源。
library;

import 'dart:math' as math;
import 'layout_detect.dart';
import 'graphic_row_order.dart';
import 'reading_order.dart';

/// 块的语义类型。取值对齐 PP-DocLayout 的标签子集，并补一个兜底 [text]。
enum BlockKind {
  title, // 章节标题（paragraph_title / doc_title）
  text, // 正文段
  caption, // 图注 / 表注（figure_title / table_title / chart_title）
  footnote, // 脚注 / 页脚
  header, // 页眉
  aside, // 旁注（aside_text）
  formula, // 公式
  table, // 表格（正文单元格，不做逐字翻译时整块保留）
  other;

  /// 这个类型是否要送去翻译/渲染（与 translate_plan._translatedKinds = PB TRANSLATED_KINDS 一致）。
  /// footnote 是页边小定义/脚注（p50 'Celts'），必须译+渲染；页脚页码用 'footer' 标签，
  /// 在 blockKindOfLabel/_layoutBoxKind 里归 other，不在此列。
  bool get translatable =>
      this == BlockKind.title ||
      this == BlockKind.text ||
      this == BlockKind.caption ||
      this == BlockKind.footnote ||
      this == BlockKind.aside;
}

/// PP-DocLayout 标签 -> BlockKind。未列出的标签回落 [BlockKind.other]。
/// 词汇表/Key Terms 条目行（"absolutism, p. 9"、"elites, p. 11" …）。
final RegExp _glossaryEntryRe = RegExp(r',\s*p\.\s*\d{1,3}\s*$');

BlockKind blockKindOfLabel(String label) {
  switch (label) {
    case 'doc_title':
    case 'paragraph_title':
      return BlockKind.title;
    case 'text':
    case 'content':
    case 'abstract':
    case 'number':
      return BlockKind.text;
    // PB layout：参考文献标 reference / translate=false，planPage 直接 keep（不送译）。
    case 'reference':
      return BlockKind.other;
    case 'figure_title':
    case 'table_title':
    case 'chart_title':
      return BlockKind.caption;
    case 'footnote':
      return BlockKind.footnote;
    // footer 标签在 PP-DocLayout 里既可能是页码/书名页脚，也可能是版面底部的
    // 小字边注（p50 "Celts / Pre-Roman inhabitants of Europe." 实测被标成 footer）。
    // 这里先归 footnote（可译），真正页面家具在 _isPageFurnitureText 里再降级 header。
    case 'footer':
      return BlockKind.footnote;
    case 'header':
      return BlockKind.header;
    case 'aside_text':
      return BlockKind.aside;
    case 'formula':
      return BlockKind.formula;
    case 'table':
      return BlockKind.table;
    default:
      return BlockKind.other;
  }
}

/// 一个可翻译的块。
class TranslateBlock {
  TranslateBlock({
    required this.id,
    required this.page,
    required this.kind,
    required this.bboxPx,
    required this.sourceText,
    required this.spanIds,
    this.bboxPt,
    this.linesPt,
    this.translatedText,
    this.defaultTranslatedText,
    this.defaultStyleInfo,
    this.fontSizePt,
    this.lineHeightRatio,
    this.fontFamily,
    this.styleRuns,
    this.styleInfo,
    this.textColor,
    this.rotation = 0,
    this.streamOrder = 0,
  });

  /// 稳定 ID：`p{page}_b{index}`。导出与「双击插队」都靠它反查。
  final String id;
  final int page;
  final BlockKind kind;

  /// 位图像素坐标 `[x0, y0, x1, y1]`，与 span 的 `bbox_px` 同口径。
  final List<double> bboxPx;

  /// 同一块的 pt 坐标。原生 PDF 源本来只有 pt，扫描源由 bboxPx 换算。
  /// 写入 PDF 用这个，避免下游各自再换算一次（口径 bug 高发区）。
  final List<double>? bboxPt;

  /// 原始逐行行盒（pt，每项 [x0,y0,x1,y1]，从上到下）：逐行灰条占位与按行槽排版用。
  final List<List<double>>? linesPt;

  /// 由若干相邻 span 按原顺序拼接，保留段内换行成空格。
  final String sourceText;

  /// 反查原 span 的 id（`s0`、`s1`…，按页内顺序）。
  final List<String> spanIds;

  String? translatedText;

  /// 用户手动编辑前的机器默认译文（原样，可能带 <sN> 标签）：首次手动保存时记下，
  /// 「还原默认翻译」用它恢复；强制重译/重新抽取后为 null（新的就是默认）。
  String? defaultTranslatedText;

  /// 机器默认译文对应的富文本样式表（与 defaultTranslatedText 配套）。
  List<int>? defaultStyleInfo;

  /// 原文的字符级样式段（来自 span 的 color/bold/italic）：每条 [start, end, packed]，
  /// 范围是 [sourceText] 的 UTF-16 下标；packed = 0xRRGGBB | bold<<24 | italic<<25。
  final List<List<int>>? styleRuns;

  /// 译文里 <sN> 样式标签的样式表（同 packed 编码）；buildJob 生成、随 block 持久化，
  /// 渲染时按标签下标取颜色/粗体/斜体。
  List<int>? styleInfo;

  /// 原文的主文字色（来自 span 级别的 FPDFText_GetFillColor，按字符数加权取众数）。
  /// 渲染兜底色：没有 <sN> 标签的译文（旧缓存 / 无样式块）用它，而不是靠 72dpi
  /// 光栅采样（实测会把 #231f20 的正文采成 #999999 灰字）。
  final int? textColor;

  /// 文字方向（度，逆时针）：0=横排；90=竖排自下向上读（y 轴标签 "Percent"，PDFium
  /// FPDFText_GetCharAngle≈4.71rad 实测）；-90=竖排自上向下读。旋转块单独成块、不参与
  /// 横排流合并/表格单元格切分；排版沿框高方向 fit，导出按矩阵旋转。
  final int rotation;

  /// 原 PDF 文字流顺序：本块最前字符的 FPDFText 字符索引（_CharItem.order）。
  /// 0 = 未知（旧/OCR 块）；选文顺序按它复刻原 PDF，而不是按分块后的阅读顺序。
  final int streamOrder;

  /// 原文字号（pt）的起点：原生取文字层字号，扫描取行框高中的中位数。
  /// 拟合器拿它当 preferredFontSize（不缩时的字号）。
  final double? fontSizePt;

  /// 原行高倍数（TextPainter.height 口径）。EPUB 的 TextItem 自带；没有则用默认。
  final double? lineHeightRatio;

  /// 原字体族（EPUB 的 TextItem 自带；视图必须用同一字体，否则要重拟合）。
  final String? fontFamily;

  TranslateBlock withTranslation(String? t) => TranslateBlock(
    id: id,
    page: page,
    kind: kind,
    bboxPx: bboxPx,
    bboxPt: bboxPt,
    linesPt: linesPt,
    sourceText: sourceText,
    spanIds: spanIds,
    fontSizePt: fontSizePt,
    lineHeightRatio: lineHeightRatio,
    fontFamily: fontFamily,
    translatedText: t,
    defaultTranslatedText: defaultTranslatedText,
    defaultStyleInfo: defaultStyleInfo,
    rotation: rotation,
    streamOrder: streamOrder,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'page': page,
    'kind': kind.name,
    'bbox_px': bboxPx,
    if (bboxPt != null) 'bbox_pt': bboxPt,
    if (linesPt != null) 'lines_pt': linesPt,
    'source_text': sourceText,
    'span_ids': spanIds,
    if (fontSizePt != null) 'font_size_pt': fontSizePt,
    if (lineHeightRatio != null) 'line_height_ratio': lineHeightRatio,
    if (fontFamily != null) 'font_family': fontFamily,
    if (translatedText != null) 'target_text': translatedText,
    if (defaultTranslatedText != null) 'default_text': defaultTranslatedText,
    if (defaultStyleInfo != null) 'default_style_info': defaultStyleInfo,
    if (styleRuns != null) 'style_runs': styleRuns,
    if (styleInfo != null) 'style_info': styleInfo,
    if (textColor != null) 'text_color': textColor,
    if (rotation != 0) 'rotation': rotation,
    if (streamOrder != 0) 'stream_order': streamOrder,
  };
}

/// 把行级 span 合并成块级 [TranslateBlock]。
///
/// [spans] 必须**已按阅读顺序排好**（`sortByReadingOrder` 的输出）。
/// [layoutBoxes] 可选：给了就用它给每个 span 定 [BlockKind]。
///
/// 合并原则（见实施指导 §2）：**同栏 + 同 kind + 纵向间距 < 1.5 倍行高**。
/// 宁可块小一点，也不要把图注并进正文。

bool _isCjkRune(int cp) =>
    (cp >= 0x4E00 && cp <= 0x9FFF) ||
    (cp >= 0x3400 && cp <= 0x4DBF) ||
    (cp >= 0x3040 && cp <= 0x30FF) ||
    (cp >= 0xAC00 && cp <= 0xD7AF) ||
    (cp >= 0x3000 && cp <= 0x303F) ||
    (cp >= 0xFF00 && cp <= 0xFFEF);

bool _isLetterRune(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xC0 && cp <= 0x24F) ||
    (cp >= 0x370 && cp <= 0x3FF) ||
    (cp >= 0x400 && cp <= 0x4FF) ||
    _isCjkRune(cp);

bool _isLowerRune(int cp) =>
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xE0 && cp <= 0xFE && cp != 0xF7) ||
    (cp >= 0x3B1 && cp <= 0x3C9) ||
    (cp >= 0x430 && cp <= 0x44F);

/// 拼一组 span 的文本（照 PaperBridge joinLineTexts）：行尾连字符断词并回，
/// 复合词保留连字符不插空格，CJK 与 CJK 之间不插空格，其余用空格连接。
String _joinSpanText(List<_SpanItem> g) {
  var out = '';
  for (final it in g) {
    final t = it.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) continue;
    if (out.isEmpty) {
      out = t;
      continue;
    }
    final outRunes = out.runes.toList();
    final tRunes = t.runes.toList();
    final bool hyphenJoin =
        outRunes.length >= 2 &&
        outRunes.last == 0x2D &&
        _isLetterRune(outRunes[outRunes.length - 2]) &&
        (_isLetterRune(tRunes.first) || _isDigitRune(tRunes.first));
    if (hyphenJoin) {
      final bool lower = _isLowerRune(tRunes.first);
      final String head = t.split(' ').first;
      var compound = false;
      final int hi = head.indexOf('-');
      if (hi > 0 && hi < head.length - 1) {
        final hr = head.runes.toList();
        compound = _isLetterRune(hr[hi - 1]) && _isLetterRune(hr[hi + 1]);
      }
      out = (lower && !compound ? out.substring(0, out.length - 1) : out) + t;
    } else {
      // PaperBridge joinLineTexts：非连字符处一律用空格连接（CJK 也一样）。
      out = out + ' ' + t;
    }
  }
  return out;
}

bool _isDigitRune(int cp) => cp >= 0x30 && cp <= 0x39;

bool _isBulletText(String t) {
  final s = t.trimLeft();
  if (s.isEmpty) return false;
  final cp = s.runes.first;
  return (cp >= 0x25A0 && cp <= 0x25FF) ||
      (cp >= 0x2190 && cp <= 0x21FF) ||
      cp == 0x2022 ||
      cp == 0x2023 ||
      cp == 0x2043 ||
      cp == 0x25AA ||
      cp == 0x25AB;
}

/// 照 PaperBridge 的阅读顺序（layout.ts column()/findGutters 的局部化版本）：
/// 1) 按 y 重叠成行、行内按 x；
/// 2) 收集相邻 span 的大间隙（>=1.15×行高中位）并按「间隙右缘」（右栏起点）聚类；
///    同一 x 带在 >=3 个行高桶重复出现 → 一条**带 y 范围**的栏分隔（只在它出现的纵向区间生效，
///    能表达“只在页底的两栏”“只占右上角的边注栏”，不会影响别的区域）；
/// 3) 每行只在「跨过当前 y 生效的 sep」的间隙处切 cell（g0 < sep 且 g1 >= sep-1.2h）；
///    行内 ^\d+\.$ 题号且后接大写开头 prompt 时，在题号前切开（marker 与 prompt 保持同 cell）；
///    cell 内多 span 分居 sep 两侧（按中心）再切；单个 span 横跨 sep 的保持整块；
/// 4) cell 分栏：按「左缘之前生效的 sep 数」；跨 sep 的 cell 只有「宽 >=80% 文本宽」或
///    「上下 2.5×行高内两侧都有独立列行」才判通栏；
/// 5) 通栏行按 y 分节，节内列优先（左→右、列内按 y），通栏行放回自己的 y 位置；
///    每个 span 标注局部列号 col（通栏 = -1），供 _continues 同行合块要求同列。
List<_SpanItem> _orderSpans(List<_SpanItem> items, double medH) {
  if (items.length < 20) return items;
  final byY = <_SpanItem>[...items]
    ..sort((a, b) {
      final ca = (a.y0 + a.y1) / 2, cb = (b.y0 + b.y1) / 2;
      return ca != cb ? ca.compareTo(cb) : a.x0.compareTo(b.x0);
    });
  final rows = <List<_SpanItem>>[];
  for (final it in byY) {
    if (rows.isNotEmpty) {
      final row = rows.last;
      final ry0 = row.map((e) => e.y0).reduce(math.min);
      final ry1 = row.map((e) => e.y1).reduce(math.max);
      final ov = math.min(ry1, it.y1) - math.max(ry0, it.y0);
      final shorter = math.min(ry1 - ry0, it.y1 - it.y0);
      if (shorter > 0 && ov > shorter * 0.5) {
        row.add(it);
        continue;
      }
    }
    rows.add(<_SpanItem>[it]);
  }
  for (final r in rows) {
    r.sort((a, b) => a.x0.compareTo(b.x0));
  }

  // 大间隙 → 按右缘聚类 → 带 y 范围的栏分隔
  final gaps = <({double x0, double x1, double y})>[];
  for (final r in rows) {
    final ry =
        r.map((e) => (e.y0 + e.y1) / 2).reduce((a, b) => a + b) / r.length;
    for (var i = 1; i < r.length; i++) {
      final g = r[i].x0 - r[i - 1].x1;
      if (g >= medH * 1.15) {
        gaps.add((x0: r[i - 1].x1, x1: r[i].x0, y: ry));
      }
    }
  }
  gaps.sort((a, b) => a.x1.compareTo(b.x1));
  final seps = <({double x, double y0, double y1})>[];
  final used = List<bool>.filled(gaps.length, false);
  for (var i = 0; i < gaps.length; i++) {
    if (used[i]) continue;
    final edge = gaps[i].x1;
    final members = <int>[i];
    for (var j = i + 1; j < gaps.length; j++) {
      if (used[j]) continue;
      if ((gaps[j].x1 - edge).abs() <= medH * 0.9) members.add(j);
    }
    final ys = <int>{
      for (final k in members) (gaps[k].y / math.max(1.0, medH * 0.5)).round(),
    };
    if (members.length >= 3 && ys.length >= 3) {
      for (final k in members) used[k] = true;
      final edges = <double>[for (final k in members) gaps[k].x1]..sort();
      final yvals = <double>[for (final k in members) gaps[k].y]..sort();
      seps.add((
        x: edges[edges.length ~/ 2],
        y0: yvals.first - medH * 2.0,
        y1: yvals.last + medH * 2.0,
      ));
    }
  }
  if (seps.isEmpty) {
    return <_SpanItem>[for (final r in rows) ...r];
  }
  // 近邻 sep 合并（同一纵向区间、x 相差 <=3h 的并成最左那条）
  seps.sort((a, b) => a.x.compareTo(b.x));
  final merged = <({double x, double y0, double y1})>[];
  for (final s in seps) {
    if (merged.isEmpty) {
      merged.add(s);
      continue;
    }
    final last = merged.last;
    final overlapY = math.min(last.y1, s.y1) - math.max(last.y0, s.y0);
    if (s.x - last.x <= medH * 3.0 && overlapY > 0) {
      merged[merged.length - 1] = (
        x: last.x,
        y0: math.min(last.y0, s.y0),
        y1: math.max(last.y1, s.y1),
      );
    } else {
      merged.add(s);
    }
  }
  seps
    ..clear()
    ..addAll(merged);

  List<double> activeSeps(double y) => <double>[
    for (final s in seps)
      if (y >= s.y0 && y <= s.y1) s.x,
  ];

  var minX = double.infinity, maxX = -double.infinity;
  for (final it in items) {
    if (it.x0 < minX) minX = it.x0;
    if (it.x1 > maxX) maxX = it.x1;
  }
  final textW = math.max(1.0, maxX - minX);

  List<List<_SpanItem>> splitAcrossSeps(List<_SpanItem> p, List<double> aps) {
    var parts = <List<_SpanItem>>[p];
    for (final sp in aps) {
      final next = <List<_SpanItem>>[];
      for (final part in parts) {
        final spanCrosses = part.any(
          (it) => it.x0 < sp - medH * 0.3 && it.x1 > sp + medH * 0.3,
        );
        if (spanCrosses) {
          next.add(part);
          continue;
        }
        final left = <_SpanItem>[];
        final right = <_SpanItem>[];
        for (final it in part) {
          final c = (it.x0 + it.x1) / 2;
          if (c < sp) {
            left.add(it);
          } else {
            right.add(it);
          }
        }
        if (left.isNotEmpty && right.isNotEmpty) {
          next.add(left);
          next.add(right);
        } else {
          next.add(part);
        }
      }
      parts = next;
    }
    return parts;
  }

  List<List<_SpanItem>> splitAtMarkers(List<_SpanItem> p, List<double> aps) {
    final markerRe = RegExp(r'^\d{1,2}\.$');
    final capRe = RegExp(r'^[A-Z]');
    for (var k = 1; k < p.length; k++) {
      final it = p[k];
      if (!markerRe.hasMatch(it.text.trim())) continue;
      if (!aps.any((s) => (it.x0 - s).abs() <= medH * 1.5)) continue;
      final nxt = k + 1 < p.length ? p[k + 1].text.trim() : '';
      if (nxt.isEmpty || !capRe.hasMatch(nxt)) continue;
      return <List<_SpanItem>>[p.sublist(0, k), p.sublist(k)];
    }
    return <List<_SpanItem>>[p];
  }

  // 每行切 cell
  final cells = <({List<_SpanItem> spans, double y, bool crossing, int col})>[];
  for (final r in rows) {
    final ry =
        r.map((e) => (e.y0 + e.y1) / 2).reduce((a, b) => a + b) / r.length;
    final aps = activeSeps(ry);
    var start = 0;
    final pieces = <List<_SpanItem>>[];
    for (var i = 1; i < r.length; i++) {
      final g0 = r[i - 1].x1, g1 = r[i].x0;
      final matches =
          (g1 - g0) >= medH * 1.15 &&
          aps.any((s) => g0 < s && g1 >= s - medH * 1.2);
      if (matches) {
        pieces.add(r.sublist(start, i));
        start = i;
      }
    }
    pieces.add(r.sublist(start));
    final finePieces = <List<_SpanItem>>[];
    for (final p in pieces) {
      for (final q in splitAcrossSeps(p, aps)) {
        finePieces.addAll(splitAtMarkers(q, aps));
      }
    }
    for (final p in finePieces) {
      final double cx0 = p.map((e) => e.x0).reduce(math.min);
      final double cx1 = p.map((e) => e.x1).reduce(math.max);
      final int nLeft = aps.where((s) => s <= cx0 + medH * 0.9).length;
      final bool crosses = aps.any(
        (s) => s > cx0 + medH * 0.3 && s < cx1 - medH * 0.3,
      );
      cells.add((spans: p, y: ry, crossing: crosses, col: nLeft));
    }
  }

  final maxCols = seps.length + 1;
  final colRows =
      List<
        List<({List<_SpanItem> spans, double y, bool crossing, int col})>
      >.generate(
        maxCols,
        (_) => <({List<_SpanItem> spans, double y, bool crossing, int col})>[],
      );
  final wideRows =
      <({List<_SpanItem> spans, double y, bool crossing, int col})>[];
  for (final c in cells) {
    if (!c.crossing) colRows[c.col.clamp(0, maxCols - 1)].add(c);
  }
  for (final cr in colRows) {
    cr.sort((a, b) => a.y.compareTo(b.y));
  }
  bool near(double y, int col) =>
      colRows[col].any((c) => (c.y - y).abs() <= medH * 2.5);
  for (final c in cells) {
    if (!c.crossing) continue;
    final double w =
        c.spans.map((e) => e.x1).reduce(math.max) -
        c.spans.map((e) => e.x0).reduce(math.min);
    final bool bothSides =
        near(c.y, 0) &&
        (() {
          for (var k = 1; k < maxCols; k++) {
            if (near(c.y, k)) return true;
          }
          return false;
        }());
    if (w >= textW * 0.8 || bothSides) {
      wideRows.add(c);
    } else {
      colRows[c.col.clamp(0, maxCols - 1)].add(c);
    }
  }
  for (final cr in colRows) {
    cr.sort((a, b) => a.y.compareTo(b.y));
  }
  wideRows.sort((a, b) => a.y.compareTo(b.y));

  // 标注 span 局部列号
  for (var ci = 0; ci < colRows.length; ci++) {
    for (final c in colRows[ci]) {
      for (final sp in c.spans) {
        sp.col = ci;
      }
    }
  }
  for (final w in wideRows) {
    for (final sp in w.spans) {
      sp.col = -1;
    }
  }

  final out = <_SpanItem>[];
  var lower = -double.infinity;
  void emitBand(double lo, double hi) {
    for (final cr in colRows) {
      for (final c in cr) {
        if (c.y > lo && c.y <= hi) out.addAll(c.spans);
      }
    }
  }

  for (final w in wideRows) {
    emitBand(lower, w.y);
    out.addAll(w.spans);
    lower = w.y;
  }
  emitBand(lower, double.infinity);
  return out;
}

/// 目录页里的家具行（不送译）：页眉目录标题、Review Questions/Key Terms 数字行等。
bool _isTocFurnitureText(String t) {
  final s = t.trim().toLowerCase();
  if (RegExp(
    r'^(?:[ivxlcdm]+|\d+)?\s*(?:detailed\s+)?contents\b',
  ).hasMatch(s)) {
    return true;
  }
  if (RegExp(
    r'^(?:review questions|key terms|key concepts|further reading|references?|notes)\b',
  ).hasMatch(s)) {
    return true;
  }
  if (s.contains('•') && RegExp(r'\d').allMatches(s).length >= 2) return true;
  return false;
}

/// 样式打包：0xRRGGBB | bold<<24 | italic<<25；「默认样式」返回 0。
/// 近中性色（黑/深灰，如 #231f20）不算彩色，不单独标样式。
int _stylePacked(_SpanItem it) {
  final int c = it.color & 0xFFFFFF;
  final int r = (c >> 16) & 0xFF;
  final int g = (c >> 8) & 0xFF;
  final int b = c & 0xFF;
  final int spread = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
  final bool colored = c != 0 && spread > 24;
  if (!colored && !it.bold && !it.italic) return 0;
  return c | (it.bold ? (1 << 24) : 0) | (it.italic ? (1 << 25) : 0);
}

List<List<int>> _runsOfSpan(Object? raw) {
  if (raw is! List) return const <List<int>>[];
  final List<List<int>> out = <List<int>>[];
  for (final dynamic e in raw) {
    if (e is! List || e.length < 3) continue;
    final int a = (e[0] as num).toInt();
    final int b = (e[1] as num).toInt();
    final int p = (e[2] as num).toInt();
    if (b > a) out.add(<int>[a, b, p]);
  }
  return out;
}

/// 同 _joinSpanText，但同时统计字符级样式段（[start,end,packed]，sourceText 下标）。
/// 优先用 span 的字符级 runs（同 span 内多种颜色/粗体分别保留），没有时回退 span 单值样式。
({String text, List<List<int>> runs}) _joinStyleText(List<_SpanItem> g) {
  var out = '';
  final runs = <List<int>>[];
  for (final it in g) {
    final t = it.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) continue;
    // 只有原文未发生空白归一化（长度一致）时，span 内 runs 的下标才可信。
    final bool runsUsable = it.runs.isNotEmpty && t.length == it.text.length;
    List<List<int>> local = const <List<int>>[];
    int singlePacked = 0;
    if (runsUsable) {
      local = it.runs;
    } else {
      singlePacked = _stylePacked(it);
    }
    if (out.isEmpty) {
      out = t;
      if (runsUsable) {
        for (final r in local) {
          if (r[2] != 0) runs.add(<int>[r[0], r[1], r[2]]);
        }
      } else if (singlePacked != 0) {
        runs.add(<int>[0, out.length, singlePacked]);
      }
      continue;
    }
    final outRunes = out.runes.toList();
    final tRunes = t.runes.toList();
    final bool hyphenJoin =
        outRunes.length >= 2 &&
        outRunes.last == 0x2D &&
        _isLetterRune(outRunes[outRunes.length - 2]) &&
        (_isLetterRune(tRunes.first) || _isDigitRune(tRunes.first));
    int start;
    if (hyphenJoin) {
      final bool lower = _isLowerRune(tRunes.first);
      final String head = t.split(' ').first;
      var compound = false;
      final int hi = head.indexOf('-');
      if (hi > 0 && hi < head.length - 1) {
        final hr = head.runes.toList();
        compound = _isLetterRune(hr[hi - 1]) && _isLetterRune(hr[hi + 1]);
      }
      if (lower && !compound) {
        out = out.substring(0, out.length - 1);
        // 上一段末尾的连字符被吃掉了 → 所有越过新末尾的 run 终点跟着收缩。
        for (final r in runs) {
          if (r[1] > out.length) r[1] = out.length;
        }
        runs.removeWhere((r) => r[1] <= r[0]);
      }
      start = out.length;
      out = out + t;
    } else {
      out = out + ' ';
      start = out.length;
      out = out + t;
    }
    if (runsUsable) {
      for (final r in local) {
        if (r[2] == 0) continue;
        final int a2 = (start + r[0]).clamp(0, out.length);
        final int b2 = (start + r[1]).clamp(0, out.length);
        if (b2 > a2) runs.add(<int>[a2, b2, r[2]]);
      }
    } else if (singlePacked != 0) {
      runs.add(<int>[start, out.length, singlePacked]);
    }
  }
  runs.sort((x, y) => x[0].compareTo(y[0]));
  // 相邻同款式合并。
  final merged = <List<int>>[];
  for (final r in runs) {
    if (r[1] <= r[0]) continue;
    if (merged.isNotEmpty && merged.last[2] == r[2] && merged.last[1] == r[0]) {
      merged.last[1] = r[1];
    } else {
      merged.add(<int>[r[0], r[1], r[2]]);
    }
  }
  return (text: out, runs: merged);
}

/// 目录页专用分段（照 PaperBridge 的目录条目粒度）：
/// 右对齐页码列 + 左文右号。以「行尾带页码 = 一条目录项结束」为主判据：
/// 无页码的下一行按悬挂缩进续到当前条目；页码单独成不可译块（kind=other）。
/// 非目录页返回 null。
List<TranslateBlock>? _tocBlocksOrNull(
  List<_SpanItem> items,
  int page,
  double scale,
  double medH,
) {
  // 表格页不走目录模式（PaperBridge：表格走 table 路径）。
  final int tableCount = items.where((e) => e.kind == BlockKind.table).length;
  if (tableCount > items.length * 0.15) return null;
  final numRe = RegExp(r'^\d{1,4}$');
  final nums = <_SpanItem>[
    for (final it in items)
      if (numRe.hasMatch(it.text.trim())) it,
  ];
  if (nums.length < 6) return null;
  var minX = items.first.x0, maxX = items.first.x1;
  for (final it in items) {
    if (it.x0 < minX) minX = it.x0;
    if (it.x1 > maxX) maxX = it.x1;
  }
  final tol = math.max(1.0, (maxX - minX) * 0.02);
  final clusters = <List<_SpanItem>>[];
  for (final n in nums) {
    var placed = false;
    for (final c in clusters) {
      if ((c.first.x1 - n.x1).abs() <= tol) {
        c.add(n);
        placed = true;
        break;
      }
    }
    if (!placed) clusters.add(<_SpanItem>[n]);
  }
  final numSet = <_SpanItem>{};
  for (final c in clusters) {
    if (c.length < 4) continue;
    final ys = <int>{};
    for (final n in c) {
      ys.add(((n.y0 + n.y1) / 2 / math.max(1.0, medH * 0.5)).round());
    }
    if (ys.length >= 4) numSet.addAll(c);
  }
  if (numSet.length < 6) return null;

  // 有些页 pdfium 把右对齐页码并进同一条目 span 的尾部（"… Impulse 447"）。
  // 拆成「文字 span（保留原 id）+ 合成页码 span（id 空）」；合成页码只用于按行配
  // hasNum（该行=条目结束），不建页码块、不留白（原页码原样留在页上）。
  final colX1s = <double>[
    for (final c in clusters)
      if (numSet.contains(c.first)) c.first.x1,
  ];
  bool nearNumCol(double x1) => colX1s.any((x) => (x - x1).abs() <= tol * 2);
  final suffixRe = RegExp(r'^(.*\S)\s+(\d{1,4})$');
  final allItems = <_SpanItem>[];
  for (final it in items) {
    if (numSet.contains(it) || !nearNumCol(it.x1)) {
      allItems.add(it);
      continue;
    }
    final m = suffixRe.firstMatch(it.text.trim());
    if (m == null) {
      allItems.add(it);
      continue;
    }
    final body = m.group(1)!.trim();
    final num = m.group(2)!;
    final hasLetter = body.runes.any(_isLetterRune);
    if (!hasLetter || body.length < 4) {
      allItems.add(it);
      continue;
    }
    final fsPx = it.y1 - it.y0;
    final estW = fsPx * 0.56 * num.length;
    final numX0 = math.max(it.x0 + 1.0, it.x1 - estW);
    allItems.add(
      _SpanItem(
        id: it.id,
        text: body,
        x0: it.x0,
        y0: it.y0,
        x1: math.max(it.x0 + 1.0, numX0 - fsPx * 0.35),
        y1: it.y1,
        kind: it.kind,
        sizeHintPt: it.sizeHintPt,
        // 样式必须一起带过来：之前重建丢 color/bold/italic/font → 文字 span 颜色变 0、
        // 不加粗；块里只剩前面的彩色 ■（色 0x72bc 等）有权重 → topColor 取到 ■ 的颜色 →
        // 整条译文被染成 ■ 色（截图「政治文化：哲学差距」整行变蓝/灰）。
        color: it.color,
        bold: it.bold,
        italic: it.italic,
        font: it.font,
        baselinePx: it.baselinePx,
        dropcap: it.dropcap,
        newSeg: it.newSeg,
        rotation: it.rotation,
        // 原字符流索引必须随 span 重建保留：否则目录条目块 streamOrder=0，
        // 译文页原生选区的文字顺序会被甩到页尾（按 streamOrder 排序）。
        streamOrder: it.streamOrder,
        // 片段化后的 body 是它 text 的前缀：runs 截到 body.length，颜色/粗体逐字符保留
        // （p15_b4 "■ Democracy: The Economy Connection 413" 之前重建丢 runs →
        //  橙色 ■ 被并成整行灰粗体，用户截图「颜色属性依旧会丢」）。
        runs: <List<int>>[
          for (final r in it.runs)
            if (r.length >= 3 && r[0] < body.length)
              <int>[r[0], r[1] > body.length ? body.length : r[1], r[2]],
        ],
      ),
    );
    final ns = _SpanItem(
      id: '',
      text: num,
      x0: numX0,
      y0: it.y0,
      x1: it.x1,
      y1: it.y1,
      kind: it.kind,
      sizeHintPt: it.sizeHintPt,
      color: it.color,
      bold: it.bold,
      italic: it.italic,
      font: it.font,
      rotation: it.rotation,
      streamOrder: it.streamOrder,
    );
    allItems.add(ns);
    numSet.add(ns);
  }

  // 同 y 行分组
  final sorted = <_SpanItem>[...allItems]
    ..sort((a, b) {
      final ca = (a.y0 + a.y1) / 2, cb = (b.y0 + b.y1) / 2;
      final c = ca.compareTo(cb);
      return c != 0 ? c : a.x0.compareTo(b.x0);
    });
  final rowGroups = <List<_SpanItem>>[];
  for (final it in sorted) {
    if (rowGroups.isNotEmpty) {
      final row = rowGroups.last;
      final ry0 = row.map((e) => e.y0).reduce(math.min);
      final ry1 = row.map((e) => e.y1).reduce(math.max);
      final ov = math.min(ry1, it.y1) - math.max(ry0, it.y0);
      final shorter = math.min(ry1 - ry0, it.y1 - it.y0);
      if (shorter > 0 && ov > shorter * 0.5) {
        row.add(it);
        continue;
      }
    }
    rowGroups.add(<_SpanItem>[it]);
  }

  void splitByGap(List<_SpanItem> spans, List<List<_SpanItem>> into) {
    spans.sort((a, b) => a.x0.compareTo(b.x0));
    var cur = <_SpanItem>[];
    var curRight = 0.0;
    for (final it in spans) {
      if (cur.isNotEmpty && it.x0 - curRight > medH * 2.5) {
        into.add(cur);
        cur = <_SpanItem>[];
        curRight = 0.0;
      }
      cur.add(it);
      if (it.x1 > curRight) curRight = it.x1;
    }
    if (cur.isNotEmpty) into.add(cur);
  }

  // 每行文字/数字各自按大间隙拆 cell（逐行，先不分栏）
  final rowTc = <List<List<_SpanItem>>>[];
  final rowNc = <List<List<_SpanItem>>>[];
  final rawCells = <List<_SpanItem>>[];
  final numCells = <List<_SpanItem>>[];
  for (final row in rowGroups) {
    final text = <_SpanItem>[];
    final ns = <_SpanItem>[];
    for (final it in row) {
      if (numSet.contains(it)) {
        ns.add(it);
      } else {
        text.add(it);
      }
    }
    final tc = <List<_SpanItem>>[];
    final nc = <List<_SpanItem>>[];
    if (text.isNotEmpty) splitByGap(text, tc);
    if (ns.isNotEmpty) splitByGap(ns, nc);
    rowTc.add(tc);
    rowNc.add(nc);
    rawCells.addAll(tc);
    numCells.addAll(nc);
  }
  if (rawCells.length < 6) return null;
  // 文字 cell 至少一半要像词（含 ≥2 个字母），否则更像数值表而非目录页。
  var wordyCells = 0;
  for (final c in rawCells) {
    final t = c.map((e) => e.text).join();
    var letters = 0;
    for (final r in t.runes) {
      if (_isLetterRune(r)) letters++;
    }
    if (letters >= 2) wordyCells++;
  }
  if (wordyCells < rawCells.length * 0.5) return null;

  // 分栏基准：cell 左缘排序，最大间隙处为右栏左界（单栏 = +inf）
  final cellX0s = <double>[for (final c in rawCells) c.first.x0]..sort();
  var rightColLeft = double.infinity;
  var bestXGap = 0.0;
  for (var i = 1; i < cellX0s.length; i++) {
    final g = cellX0s[i] - cellX0s[i - 1];
    if (g > bestXGap) {
      bestXGap = g;
      rightColLeft = cellX0s[i];
    }
  }
  if (bestXGap < (maxX - minX) * 0.12) rightColLeft = double.infinity;

  // cell = 一行里某栏的文字片段；hasNum = 同栏同一行右侧有页码（= 该条目结束）
  final cells = <({List<_SpanItem> spans, bool hasNum})>[];
  for (var ri = 0; ri < rowTc.length; ri++) {
    final tc = rowTc[ri];
    final nc = rowNc[ri];
    final ncLeft = <List<_SpanItem>>[];
    final ncRight = <List<_SpanItem>>[];
    for (final n in nc) {
      if (n.first.x0 < rightColLeft - medH) {
        ncLeft.add(n);
      } else {
        ncRight.add(n);
      }
    }
    for (final c in tc) {
      final double cx1 = c.map((e) => e.x1).reduce(math.max);
      final side = c.first.x0 >= rightColLeft - medH ? ncRight : ncLeft;
      final hasNum = side.any((n) {
        final g = n.first.x0 - cx1;
        return g >= -medH && n.first.x1 > cx1;
      });
      cells.add((spans: c, hasNum: hasNum));
    }
  }
  if (cells.length < 6) return null;

  double cellY(({List<_SpanItem> spans, bool hasNum}) c) =>
      c.spans.map((e) => (e.y0 + e.y1) / 2).reduce((a, b) => a + b) /
      c.spans.length;

  // 分栏：按 cell 左缘排序取最大间隙
  final byX = <({List<_SpanItem> spans, bool hasNum})>[...cells]
    ..sort((a, b) => a.spans.first.x0.compareTo(b.spans.first.x0));
  var splitAt = -1;
  var bestGap = 0.0;
  for (var i = 1; i < byX.length; i++) {
    final g = byX[i].spans.first.x0 - byX[i - 1].spans.first.x0;
    if (g > bestGap) {
      bestGap = g;
      splitAt = i;
    }
  }
  final columns = <List<({List<_SpanItem> spans, bool hasNum})>>[];
  if (splitAt > 0 && bestGap > (maxX - minX) * 0.12) {
    columns.add(byX.sublist(0, splitAt));
    columns.add(byX.sublist(splitAt));
  } else {
    columns.add(byX);
  }

  final out = <TranslateBlock>[];
  var gi = 0;
  String nextId() => 'p' + page.toString() + '_b' + (gi++).toString();
  TranslateBlock mk(List<List<_SpanItem>> rows, BlockKind kind) {
    var x0 = double.infinity, y0 = double.infinity, x1 = 0.0, y1 = 0.0;
    final all = <_SpanItem>[];
    final lines = <List<double>>[];
    for (final r in rows) {
      var rx0 = double.infinity, ry0 = double.infinity, rx1 = 0.0, ry1 = 0.0;
      for (final it in r) {
        all.add(it);
        if (it.x0 < rx0) rx0 = it.x0;
        if (it.y0 < ry0) ry0 = it.y0;
        if (it.x1 > rx1) rx1 = it.x1;
        if (it.y1 > ry1) ry1 = it.y1;
      }
      lines.add(<double>[rx0 * scale, ry0 * scale, rx1 * scale, ry1 * scale]);
      if (rx0 < x0) x0 = rx0;
      if (ry0 < y0) y0 = ry0;
      if (rx1 > x1) x1 = rx1;
      if (ry1 > y1) y1 = ry1;
    }
    final sizes = <double>[
      for (final it in all) it.sizeHintPt ?? (it.y1 - it.y0) * scale,
    ]..sort();
    final joined = _joinStyleText(all);
    // 主文字色：span 级颜色按字符数加权取众数（默认黑也要，不筛彩色）。
    final Map<int, int> colorWeight = <int, int>{};
    for (final it in all) {
      if (it.color == 0) continue;
      colorWeight[it.color] =
          (colorWeight[it.color] ?? 0) +
          (it.text.length < 1 ? 1 : it.text.length);
    }
    int? topColor;
    var topW = 0;
    colorWeight.forEach((k, w) {
      if (w > topW) {
        topW = w;
        topColor = k;
      }
    });
    // 主文字色必须由 ≥2 个字符支撑：单个彩色符号（如 ■ 1 字）不能代表整块文字色，
    // 否则文字色丢失时整条译文会被染成符号色（截图 ToC 整行变蓝）。
    if (topW < 2) topColor = null;
    return TranslateBlock(
      id: nextId(),
      page: page,
      kind: kind,
      bboxPx: <double>[x0, y0, x1, y1],
      bboxPt: <double>[x0 * scale, y0 * scale, x1 * scale, y1 * scale],
      linesPt: lines,
      sourceText: joined.text,
      spanIds: all.where((e) => e.id.isNotEmpty).map((e) => e.id).toList(),
      fontSizePt: sizes[sizes.length ~/ 2],
      styleRuns: joined.runs.isEmpty ? null : joined.runs,
      textColor: topColor,
      rotation: _segRotation(all),
      streamOrder: _segStreamOrder(all),
    );
  }

  for (final col in columns) {
    col.sort((a, b) => cellY(a).compareTo(cellY(b)));
    var cur = <List<_SpanItem>>[];
    List<_SpanItem>? firstSpans;
    var prevHadNum = false;
    void flush() {
      if (cur.isEmpty) return;
      final kind =
          _isTocFurnitureText(
            _joinSpanText(<_SpanItem>[for (final r in cur) ...r]),
          )
          ? BlockKind.other
          : BlockKind.text;
      out.add(mk(cur, kind));
      cur = <List<_SpanItem>>[];
      firstSpans = null;
      prevHadNum = false;
    }

    for (final c in col) {
      var cont = false;
      final fs0 = firstSpans;
      if (fs0 != null && cur.isNotEmpty && !prevHadNum) {
        // 上一行没有页码 → 本行可能是悬挂缩进的续行；
        // 带项目符号（■ 等）的行永远是新的目录条目（PaperBridge：BULLET 行不并入上一块）。
        if (!_isBulletText(c.spans.first.text)) {
          // 悬挂缩进续行：本行 x0 比条目首行缩进 0.45–2.6×行高（正文落在首行文字起点附近）。
          // 缩进为 0 的是同栏下一名条目；带页码的行（prevHadNum）已在上面排除。
          final double delta = c.spans.first.x0 - fs0.first.x0;
          final double prevBottom = cur.last.map((e) => e.y1).reduce(math.max);
          final double gapY = c.spans.first.y0 - prevBottom;
          // 允许续行与首行同左缘（Review Questions 这类整块折行），或悬挂缩进 2.6 行高内；
          // 纵向间距过大（如章标题前留白）不算续行。
          cont =
              delta >= -medH * 0.3 && delta <= medH * 2.6 && gapY <= medH * 2.2;
        }
      }
      if (!cont) {
        flush();
        firstSpans = c.spans;
      }
      cur.add(c.spans);
      prevHadNum = c.hasNum;
    }
    flush();
  }

  // 页码：不可译块保留原位
  for (final ns in numCells) {
    // 合成页码也建 kind=other 块（不可译、不涂白、不参与翻译）——作为障碍/keepBox
    // 保护页码区，避免邻块白涂外扩盖住页码首笔；spanIds 为空（原 span id 归正文块）。
    out.add(mk(<List<_SpanItem>>[ns], BlockKind.other));
  }
  return out;
}

/// 版面框标签 → 块类型（Phase 1 主切分用；与旧 _kindOfBox 分开，避免动旧路径）。
BlockKind _layoutBoxKind(String label) {
  switch (label) {
    case 'doc_title':
    case 'paragraph_title':
      return BlockKind.title;
    case 'text':
    case 'abstract':
    case 'content':
      return BlockKind.text;
    case 'figure_title':
    case 'table_title':
    case 'chart_title':
      return BlockKind.caption;
    case 'footnote':
      return BlockKind.footnote;
    case 'footer':
      return BlockKind.footnote;
    case 'header':
      return BlockKind.header;
    case 'aside_text':
      return BlockKind.aside;
    case 'formula':
      return BlockKind.formula;
    default:
      // reference / number / formula_number / algorithm / image / chart / seal ...
      return BlockKind.other;
  }
}

TranslateBlock _blockWithKind(TranslateBlock b, BlockKind k) => TranslateBlock(
  id: b.id,
  page: b.page,
  kind: k,
  bboxPx: b.bboxPx,
  bboxPt: b.bboxPt,
  linesPt: b.linesPt,
  sourceText: b.sourceText,
  spanIds: b.spanIds,
  fontSizePt: b.fontSizePt,
  lineHeightRatio: b.lineHeightRatio,
  fontFamily: b.fontFamily,
  styleRuns: b.styleRuns,
  styleInfo: b.styleInfo,
  textColor: b.textColor,
  rotation: b.rotation,
  streamOrder: b.streamOrder,
);

class _ParaStream {
  /// 文字方向（0=横排；90/-90=竖排）：不同方向不并流。
  int rotation = 0;
  _ParaStream({
    required this.segs,
    required this.x0,
    required this.lastBot,
    required this.lastBaseline,
    required this.firstTop,
    required this.font,
    required this.size,
    required this.bold,
    required this.hanging,
  });
  final List<List<_SpanItem>> segs;
  double x0;
  double x1 = 0;
  double lastBot;
  double lastBaseline;
  final double firstTop;
  String font;
  final double size;
  bool bold;
  bool lastBold = false;
  String prevText = '';

  /// 上一行是否跨过全局栏缝（通栏行）。跨/不跨切换 = 栏形状变了 → 新段。
  bool prevCross = false;

  /// 已接受行的基线间距（用来算本流的中位行距 → 相对段落间隙判据）。
  final List<double> pitches = <double>[];
  final bool hanging;

  /// 流首段所属框的原始 kind：跨框合并时，类别不同（如标题框 vs 正文框）不合并。
  BlockKind kindRaw = BlockKind.text;
  bool prevShort = false;
  bool prevEndsSentence = false;
}

/// Step 2（通解）：原生几何定边界，版面模型框只当 kind 标签。
///  1) 全局按基线归行（整行，不依赖框）→ 行内按字体族变化 / gap>max(1.45×字号,10pt) /
///     邻行共享竖缝(>0.9×字号) 切成「段」——段是原子，只归一个框，不按字符切；
///  2) 每段归到「段框交叠面积占段面积最大的框」；没交叠时按续行规则归最近可译框
///     （横向重叠≥50%、离框边≤1.2×行高、字体族相同、字号差≤9%、不是编号/项目符号起头
///     的新条目）；仍归不上→loose（照常成块，不丢字）；
///  3) 框只给 kind；块框 = 块内所有段/行的 bbox 并集（tight），模型框裁掉末行也不会
///     变成孤行（行盒并集把末行包进来）；
///  4) 框内按段流分段：左缘对齐（悬挂缩进 ≤2×字号）+ 纵向相邻匹配已有流；断段规则：
///     编号/项目符号起新段、字体族变化、粗体↔常规不合并、字号差>7%、基线距>1.75×字号、
///     非悬挂流里「右缩进>0.7×字号 且 上一行短或句末标点」→ 新段；
///  5) 框级阅读顺序复用 sortByReadingOrder（为检测框设计）；table 框按行×列拆单元格；
///  6) 归属率 <70% 或没有 text/title 块 → 返回 null，整页回退旧文字层路径。
/// 页面家具（页码/罗马页号/章名/书名页脚）：footer 标签里不属于边注的那部分。
/// 判据保守：只认「纯数字/罗马数字」「罗马数字+短标题」「短行且以 1~4 位页码结尾」
/// 「短行含 Chapter N」；像 "Celts" / "Pre-Roman inhabitants of Europe." 这种边注
/// 不会被误杀（p50 截图：边注被 footer→header 一刀切后永久漏翻）。
bool _isPageFurnitureText(String text) {
  final String s = text.trim();
  if (s.isEmpty) return true;
  if (RegExp(r'^[\d\s\-–—]+$').hasMatch(s)) return true;
  if (RegExp(r'^[ivxlcdmIVXLCDM]{1,7}$').hasMatch(s)) return true;
  final int words = RegExp(r'[A-Za-z]+').allMatches(s).length;
  if (RegExp(r'^[ivxlcdmIVXLCDM]{1,7}\s').hasMatch(s) && words <= 7) {
    return true;
  }
  if (RegExp(r'\s[ivxlcdmIVXLCDM]{1,7}$').hasMatch(s) && words <= 7) {
    return true;
  }
  if (words <= 8 && RegExp(r'\d{1,4}\s*$').hasMatch(s)) return true;
  if (words <= 6 && RegExp(r'\bChapter\s+\d+\b').hasMatch(s)) return true;
  return false;
}

/// 段（span 列表）的文字方向：多数票（非 0 才认；横排=0）。
int _segStreamOrder(List<_SpanItem> seg) {
  var m = 1 << 30;
  for (final _SpanItem it in seg) {
    if (it.streamOrder > 0 && it.streamOrder < m) m = it.streamOrder;
  }
  return m == (1 << 30) ? 0 : m;
}

int _segRotation(List<_SpanItem> seg) {
  final Map<int, int> cnt = <int, int>{};
  for (final _SpanItem it in seg) {
    if (it.rotation != 0) cnt[it.rotation] = (cnt[it.rotation] ?? 0) + 1;
  }
  if (cnt.isEmpty) return 0;
  var best = 0;
  var bn = -1;
  cnt.forEach((int k, int v) {
    if (v > bn) {
      bn = v;
      best = k;
    }
  });
  return best;
}

List<TranslateBlock>? _layoutBoxPrimaryBlocks({
  required int page,
  required List<_SpanItem> items,
  required List<LayoutBox> layoutBoxes,
  required double medH,
  required double scale,
  required TranslateBlock Function(List<_SpanItem>, String) makeBlock,
}) {
  if (layoutBoxes.isEmpty || items.isEmpty) return null;
  final List<LayoutBox> boxes = layoutBoxes
      .where(
        (b) =>
            b.bbox.length == 4 &&
            b.bbox[2] > b.bbox[0] &&
            b.bbox[3] > b.bbox[1],
      )
      .toList();
  if (boxes.isEmpty) return null;

  double sizePx(_SpanItem it) {
    final double? sp = it.sizeHintPt;
    if (sp != null && sp > 0) return sp / scale;
    return math.max(1.0, it.y1 - it.y0);
  }

  String segFontOf(List<_SpanItem> seg) {
    final Map<String, int> w = <String, int>{};
    for (final it in seg) {
      if (it.font.isEmpty) continue;
      w[it.font] = (w[it.font] ?? 0) + 1;
    }
    if (w.isEmpty) return '';
    var best = '';
    var n = 0;
    w.forEach((k, v) {
      if (v > n) {
        n = v;
        best = k;
      }
    });
    return best;
  }

  double segSizeOf(List<_SpanItem> seg) {
    final List<double> sz = <double>[for (final it in seg) sizePx(it)]..sort();
    return sz[sz.length ~/ 2];
  }

  bool segBoldOf(List<_SpanItem> seg) {
    var nb = 0;
    for (final it in seg) {
      if (it.bold) nb++;
    }
    return nb * 2 > seg.length;
  }

  double segBaseOf(List<_SpanItem> seg) {
    final List<double> bs = <double>[
      for (final it in seg) it.baselinePx ?? ((it.y0 + it.y1) * 0.5),
    ]..sort();
    return bs[bs.length ~/ 2];
  }

  // 编号起段：单级 "1." / "1)"，以及分级编号 "7.1 " / "7.2 " / "1.2.3 "（p295 学习目标）。
  // 分级编号要求后接大写/引号开头，避免把行首小数（"3.5 million…"）当列表编号。
  final RegExp numbered = RegExp(
    r'^(?:\d{1,3}[.)]\s|\(?\d{1,3}\)\s|'
    r'\d{1,3}(?:\.\d{1,3})+[.)]?\s+[A-Z"\u201c]|'
    r'[A-Za-z][.)]\s)',
  );
  final RegExp bullet = RegExp(r'^[•◦▪▫■●○‣⁃∙➢►▶◆◇]\s*\S');
  final RegExp sentenceEnd = RegExp(r'[.!?:;。！？；：]$');

  // ── 1) 全局基线行（整行，不依赖框）─────────────────────────────────────
  final double rowTol = math.max(0.6, medH * 0.5);
  final List<_SpanItem> byBase = List<_SpanItem>.of(items)
    ..sort((a, b) {
      final double ba = a.baselinePx ?? a.y0;
      final double bb = b.baselinePx ?? b.y0;
      if (ba != bb) return ba.compareTo(bb);
      return a.x0.compareTo(b.x0);
    });
  final List<List<_SpanItem>> rows = <List<_SpanItem>>[];
  for (final _SpanItem it in byBase) {
    if (rows.isNotEmpty && _sameRowNative(rows.last, it, rowTol)) {
      rows.last.add(it);
    } else {
      rows.add(<_SpanItem>[it]);
    }
  }
  for (final List<_SpanItem> row in rows) {
    row.sort((a, b) => a.x0.compareTo(b.x0));
  }

  // ── 2) 行内切段（字体族变化 / 大空隙 / 邻行共享竖缝）────────────────────
  final List<
    List<
      ({
        int idx,
        double x0,
        double x1,
        double sz,
        bool fdiff,
        bool kdiff,
        bool hard,
      })
    >
  >
  rowGaps =
      <
        List<
          ({
            int idx,
            double x0,
            double x1,
            double sz,
            bool fdiff,
            bool kdiff,
            bool hard,
          })
        >
      >[];
  for (final List<_SpanItem> row in rows) {
    final gl =
        <
          ({
            int idx,
            double x0,
            double x1,
            double sz,
            bool fdiff,
            bool kdiff,
            bool hard,
          })
        >[];
    for (var k = 1; k < row.length; k++) {
      final _SpanItem prev = row[k - 1];
      final _SpanItem it = row[k];
      gl.add((
        idx: k,
        x0: prev.x1,
        x1: it.x0,
        sz: math.max(sizePx(prev), sizePx(it)),
        fdiff:
            prev.font.isNotEmpty && it.font.isNotEmpty && prev.font != it.font,
        kdiff: prev.kind != it.kind,
        hard: it.newSeg,
      ));
    }
    rowGaps.add(gl);
  }
  // ── 1c) 全局栏缝：x 投影覆盖率找「几乎没有行墨迹跨过」的竖带（PaperBridge findGutters 同法）──
  // 不再用「行内断口直方图」：断口区间 [prev.x1, it.x0] 遇到首行缩进时中心会漂移（p42
  // 左栏右缘 256 / 右栏首行 286 → 直方图把缝算到 269，正文行 268.2..466 被判成「跨缝」，
  // 缩进行不跨 → 流的 cross 状态翻转 → 段落被拦腰截断）。改为逐行墨迹覆盖计数：
  // 覆盖率 ≤15% 行、宽 ≥6pt、左右两侧都有正文覆盖的竖带才是栏缝，取带中点。
  final List<double> gutterXs = <double>[];
  if (rows.length >= 6) {
    var mnX = double.infinity;
    var mxX = -double.infinity;
    for (final List<_SpanItem> row in rows) {
      for (final _SpanItem it in row) {
        if (it.x0 < mnX) mnX = it.x0;
        if (it.x1 > mxX) mxX = it.x1;
      }
    }
    final int baseX = mnX.floor();
    final int w = mxX.ceil() - baseX + 1;
    if (w > 0 && w < 20000) {
      final List<int> cov = List<int>.filled(w, 0);
      final List<bool> hit = List<bool>.filled(w, false);
      for (final List<_SpanItem> row in rows) {
        hit.fillRange(0, w, false);
        for (final _SpanItem it in row) {
          final int a0 = (it.x0.floor() - baseX).clamp(0, w);
          final int b0 = (it.x1.ceil() - baseX).clamp(0, w);
          for (var i = a0; i < b0; i++) {
            hit[i] = true;
          }
        }
        for (var i = 0; i < w; i++) {
          if (hit[i]) cov[i]++;
        }
      }
      final int thr = math.max(1, (rows.length * 0.15).floor());
      final int needSide = math.max(3, (rows.length * 0.20).floor());
      final int minBand = (6.0 / scale).round().clamp(4, 100000);
      final int reach = (60.0 / scale).round().clamp(8, 100000);
      int? rs;
      for (var i = 0; i <= w; i++) {
        final bool low = i < w && cov[i] <= thr;
        if (low) {
          rs ??= i;
          continue;
        }
        if (rs == null) continue;
        final int a0 = rs;
        final int b0 = i;
        rs = null;
        if (b0 - a0 < minBand) continue;
        var leftMax = 0;
        var rightMax = 0;
        for (var k = math.max(0, a0 - reach); k < a0; k++) {
          if (cov[k] > leftMax) leftMax = cov[k];
        }
        for (var k = b0; k < math.min(w, b0 + reach); k++) {
          if (cov[k] > rightMax) rightMax = cov[k];
        }
        if (leftMax < needSide || rightMax < needSide) continue;
        gutterXs.add(baseX + (a0 + b0) / 2.0);
      }
    }
  }

  final List<List<List<_SpanItem>>> rowSegs = <List<List<_SpanItem>>>[];
  for (var ri = 0; ri < rows.length; ri++) {
    final List<_SpanItem> row = rows[ri];
    final List<List<_SpanItem>> segs = <List<_SpanItem>>[];
    var start = 0;
    for (final g in rowGaps[ri]) {
      final double gap = g.x1 - g.x0;
      // 只认两条（删掉此前自拟的「邻行共享竖缝 0.9em」——它会把两端对齐行/伪对齐
      // 词距切开）：字体族变化，或 gap > max(1.45×字号, 10pt)（PaperBridge buildLines 主切分）。
      // 栏缝跨行统计：这一行的 gap 跨过全局栏缝中心 → 左右两栏必切开（哪怕 gap 只有 12pt）。
      final bool crossGutter = gutterXs.any(
        (double gx) => g.x0 < gx && g.x1 > gx,
      );
      // 与 text_spans 同一口径（zmt mergeSpansToLines）：大空隙 > max(24pt, 2.5×字号)
      // 才切；两端对齐词距（p19 1.46em）不切；栏缝由 crossGutter 负责。
      // 抽取层已判定切段（hard=new_seg，center-gap/大空隙）或跨版面框（kdiff）→ 必切；
      // 其余沿用 1.45×字号 词距阈值（zmt 大空隙/中缝规则已在 text_spans 层把关，不重复改口径）。
      final bool cut =
          g.hard ||
          g.kdiff ||
          g.fdiff ||
          gap > math.max(g.sz * 1.45, 10.0 / scale) ||
          crossGutter;
      if (cut) {
        segs.add(row.sublist(start, g.idx));
        start = g.idx;
      }
    }
    segs.add(row.sublist(start));
    rowSegs.add(segs);
  }

  // ── 3) 整段归框（段是原子：取交叠面积占段面积最大的框）──────────────────
  final List<List<List<_SpanItem>>> boxSegs =
      List<List<List<_SpanItem>>>.generate(
        boxes.length,
        (_) => <List<_SpanItem>>[],
      );
  final List<Set<String>> boxFonts = List<Set<String>>.generate(
    boxes.length,
    (_) => <String>{},
  );
  final List<List<double>> boxSizes = List<List<double>>.generate(
    boxes.length,
    (_) => <double>[],
  );
  final List<List<_SpanItem>> loose = <List<_SpanItem>>[];
  var assignedCount = 0;
  for (var ri = 0; ri < rows.length; ri++) {
    for (final List<_SpanItem> seg in rowSegs[ri]) {
      if (seg.isEmpty) continue;
      var sx0 = double.infinity;
      var sy0 = double.infinity;
      var sx1 = -double.infinity;
      var sy1 = -double.infinity;
      for (final it in seg) {
        if (it.x0 < sx0) sx0 = it.x0;
        if (it.y0 < sy0) sy0 = it.y0;
        if (it.x1 > sx1) sx1 = it.x1;
        if (it.y1 > sy1) sy1 = it.y1;
      }
      final double segArea = math.max(1.0, (sx1 - sx0) * (sy1 - sy0));
      int best = -1;
      var bestRatio = 0.0;
      for (var bi = 0; bi < boxes.length; bi++) {
        final List<double> bb = boxes[bi].bbox;
        final double ix = math.min(sx1, bb[2]) - math.max(sx0, bb[0]);
        final double iy = math.min(sy1, bb[3]) - math.max(sy0, bb[1]);
        if (ix <= 0 || iy <= 0) continue;
        final double ratio = ix * iy / segArea;
        if (ratio > bestRatio) {
          bestRatio = ratio;
          best = bi;
        }
      }
      final String sFont = segFontOf(seg);
      final double sSize = segSizeOf(seg);
      if (best < 0) {
        // 没有交叠：只有「像某框的续行」才归回（否则 loose，不硬塞）。
        final String segText = seg.map((e) => e.text).join(' ').trim();
        final bool marked =
            numbered.hasMatch(segText) || bullet.hasMatch(segText);
        if (!marked) {
          var near = -1;
          var nearScore = double.infinity;
          for (var bi = 0; bi < boxes.length; bi++) {
            final LayoutBox b = boxes[bi];
            final BlockKind bk = _layoutBoxKind(b.label);
            if (!(bk == BlockKind.text ||
                bk == BlockKind.title ||
                bk == BlockKind.caption ||
                bk == BlockKind.aside ||
                bk == BlockKind.footnote)) {
              continue;
            }
            final List<double> bb = b.bbox;
            final double ox = math.min(sx1, bb[2]) - math.max(sx0, bb[0]);
            if (ox < (sx1 - sx0) * 0.5) continue;
            final double dy = sy0 > bb[3]
                ? sy0 - bb[3]
                : (sy1 < bb[1] ? bb[1] - sy1 : 0.0);
            if (dy > medH * 1.2) continue;
            if (sFont.isNotEmpty &&
                boxFonts[bi].isNotEmpty &&
                !boxFonts[bi].contains(sFont)) {
              continue;
            }
            if (boxSizes[bi].isNotEmpty) {
              final List<double> bs = List<double>.of(boxSizes[bi])..sort();
              final double bsMed = bs[bs.length ~/ 2];
              if (sSize > 0 &&
                  bsMed > 0 &&
                  (sSize / bsMed > 1.09 || bsMed / sSize > 1.09)) {
                continue;
              }
            }
            final double cx = (sx0 + sx1) * 0.5;
            if (cx < bb[0] - medH || cx > bb[2] + medH) continue;
            if (dy < nearScore) {
              nearScore = dy;
              near = bi;
            }
          }
          best = near;
        }
      }
      if (best >= 0) {
        boxSegs[best].add(seg);
        assignedCount += seg.length;
        if (sFont.isNotEmpty) boxFonts[best].add(sFont);
        if (sSize > 0) boxSizes[best].add(sSize);
      } else {
        loose.add(seg);
      }
    }
  }
  if (assignedCount * 100 < items.length * 70) return null;

  // ── 4) 框排序只用于输出顺序（rank）─────────────────────────────────────
  final List<Map<String, Object>> orderEntries = <Map<String, Object>>[];
  for (var bi = 0; bi < boxes.length; bi++) {
    if (boxSegs[bi].isEmpty) continue;
    final LayoutBox b = boxes[bi];
    orderEntries.add(<String, Object>{
      'bi': bi,
      'bbox': <double>[
        b.bbox[0].toDouble(),
        b.bbox[1].toDouble(),
        b.bbox[2].toDouble(),
        b.bbox[3].toDouble(),
      ],
    });
  }
  final List<Map<String, Object>> ordered =
      sortByReadingOrder<Map<String, Object>>(
        orderEntries,
        bbox: (Map<String, Object> e) => (e['bbox'] as List)
            .map((dynamic v) => (v as num).toDouble())
            .toList(),
      );
  final List<int> boxRank = List<int>.filled(boxes.length, 1 << 20);
  for (var r = 0; r < ordered.length; r++) {
    boxRank[ordered[r]['bi'] as int] = r;
  }
  // 每段属于哪个框（只用于 kind 投票与输出 rank）
  final Map<List<_SpanItem>, BlockKind> segKind =
      <List<_SpanItem>, BlockKind>{};
  final Map<List<_SpanItem>, int> segBox = <List<_SpanItem>, int>{};
  for (var bi = 0; bi < boxes.length; bi++) {
    final BlockKind bk = _layoutBoxKind(boxes[bi].label);
    for (final List<_SpanItem> sg in boxSegs[bi]) {
      segKind[sg] = bk;
      segBox[sg] = bi;
    }
  }
  for (final List<_SpanItem> sg in loose) {
    segKind[sg] = BlockKind.text;
    segBox[sg] = -1;
  }

  final List<({int rank, double top, double x0, TranslateBlock block})>
  outRanked = <({int rank, double top, double x0, TranslateBlock block})>[];
  var gi = 0;
  String nextId() => 'p' + page.toString() + '_b' + (gi++).toString();

  // 表框/图表框/插图框：按行×列拆单元格（输出位置按其框 rank）。
  // PP-DocLayout 会把「带底色的数据表」判成 chart 而不是 table（p34 Comparing: Some Basic
  // Figures 实测成 90 个 kind=other → 整张表不译）。chart/table 都是绘图类数据区，文本
  // 一律拆成可译单元格；image 框里若有文字层（矢量图/示意图的标签，p132 的党派图
  // Communists/Greens/… 可选可拷）也按图表单元格拆译——以前 image 回落 BlockKind.other
  // → 用户截图「字都是可以选中的，为啥没翻译」。纯位图无文字层自然没有 span。
  bool isCellBox(String label) =>
      label == 'table' || label == 'chart' || label == 'image';
  for (var bi = 0; bi < boxes.length; bi++) {
    if (!isCellBox(boxes[bi].label) || boxSegs[bi].isEmpty) continue;
    final List<_SpanItem> tbAll = <_SpanItem>[
      for (final List<_SpanItem> sg in boxSegs[bi]) ...sg,
    ];
    // 竖排文字（如图表 y 轴 "Percent"）先摘出来单独成块：不能进行×列单元格切分，
    // 否则会和刻度数字并成一格甚至被当表格内容切碎（用户截图竖排乱码）。
    for (final _SpanItem r in tbAll) {
      if (r.rotation == 0) continue;
      outRanked.add((
        rank: boxRank[bi],
        top: r.y0,
        x0: r.x0,
        block: _blockWithKind(
          makeBlock(<_SpanItem>[r], nextId()),
          BlockKind.text,
        ),
      ));
    }
    final List<_SpanItem> tb = <_SpanItem>[
      for (final _SpanItem it in tbAll)
        if (it.rotation == 0) it,
    ];
    if (tb.isEmpty) continue;
    final List<List<_SpanItem>> cells = _splitTableCells(tb, medH);
    final String tableId = nextId();
    if (cells.length <= 1) {
      outRanked.add((
        rank: boxRank[bi],
        top: boxes[bi].bbox[1],
        x0: boxes[bi].bbox[0],
        block: _blockWithKind(
          makeBlock(tb, tableId),
          boxes[bi].label == 'table' ? BlockKind.table : BlockKind.text,
        ),
      ));
    } else {
      for (var ci = 0; ci < cells.length; ci++) {
        outRanked.add((
          rank: boxRank[bi],
          top: boxes[bi].bbox[1],
          x0: boxes[bi].bbox[0],
          block: _blockWithKind(
            makeBlock(cells[ci], tableId + '_c' + ci.toString()),
            BlockKind.text,
          ),
        ));
      }
    }
  }

  // ── 5) 全局段流：段边界只看原生几何；跨框依左缘/行距/字体/粗体/缩进合并 ──
  //   （模型框在 p28 把一段拆成 5 个小框；按框分段会得到「尽管聚焦于」「取决于」
  //    这种碎片块，且大块与碎片框重叠→碰撞→SKIP「保留原文」。所以流必须跨框建。）
  final List<List<_SpanItem>> streamIn = <List<_SpanItem>>[
    for (var bi = 0; bi < boxes.length; bi++)
      if (!isCellBox(boxes[bi].label))
        for (final List<_SpanItem> sg in boxSegs[bi]) sg,
    ...loose,
  ];
  streamIn.sort((a, b) {
    final double ba = segBaseOf(a);
    final double bb = segBaseOf(b);
    if ((ba - bb).abs() > rowTol) return ba.compareTo(bb);
    return a.first.x0.compareTo(b.first.x0);
  });
  // 全页内容宽度（缩进阈值用）
  var pageMinX = double.infinity;
  var pageMaxX = -double.infinity;
  for (final List<_SpanItem> seg in streamIn) {
    for (final _SpanItem it in seg) {
      if (it.x0 < pageMinX) pageMinX = it.x0;
      if (it.x1 > pageMaxX) pageMaxX = it.x1;
    }
  }
  final double pageW = pageMaxX > pageMinX ? pageMaxX - pageMinX : 1.0;

  // 规则用到的判据（清泉 _can_merge_body 原文）：
  final RegExp terminalRe = RegExp(r'[。！？.!?;；:：]$');
  final RegExp weakTerminalRe = RegExp(r'[,，、]$');
  final RegExp allCapsRe = RegExp(r'^[A-Z][A-Z\s\-]{4,}$');
  // run-in 小标题：行首 1~3 个首字母大写的词 + . / : + 空格 + 后文（例 Accountability. Elected…）
  final RegExp runInHeadRe = RegExp(
    r'^(?:[A-Z][A-Za-z0-9'
    "'"
    r'’\-]*\s+){0,2}[A-Z][A-Za-z0-9'
    "'"
    r'’\-]*[.:]\s+[A-Z“"(\[]',
  );
  bool startsLikeContinuation(String t) {
    final String x = t.trim();
    if (x.isEmpty) return false;
    final int cp = x.runes.first;
    if (cp >= 0x61 && cp <= 0x7A) return true; // a-z 开头 = 续句
    return RegExp(r'^[,.;:、，）)\]]').hasMatch(x);
  }

  final List<_ParaStream> open = <_ParaStream>[];
  final List<_ParaStream> done = <_ParaStream>[];
  for (final List<_SpanItem> seg in streamIn) {
    var sx0 = double.infinity;
    var sy0 = double.infinity;
    var sx1 = -double.infinity;
    var sy1 = -double.infinity;
    for (final it in seg) {
      if (it.x0 < sx0) sx0 = it.x0;
      if (it.y0 < sy0) sy0 = it.y0;
      if (it.x1 > sx1) sx1 = it.x1;
      if (it.y1 > sy1) sy1 = it.y1;
    }
    // 这一行是不是通栏（跨过全局栏缝中心）——p35 的段落会在侧栏结束后从 334 宽变成 433 宽。
    final bool sCross = gutterXs.any((double gx) => sx0 < gx && sx1 > gx);
    final String text = seg.map((e) => e.text).join(' ').trim();
    final int sRot = _segRotation(seg);
    // 词汇表/Key Terms 列（"absolutism, p. 9" 一行一条）：每条单独成块，保留换行；
    // 否则整列并成一段、译文把条目间的换行吞掉（用户截图：Key Terms 挤成一大坨）。
    final bool glossaryEntry =
        text.length <= 80 && _glossaryEntryRe.hasMatch(text);
    final bool marked =
        numbered.hasMatch(text) || bullet.hasMatch(text) || glossaryEntry;
    final String sFont = segFontOf(seg);
    final double sSize = segSizeOf(seg);
    final bool sBold = segBoldOf(seg);
    final double sBase = segBaseOf(seg);

    _ParaStream? cand;
    var candScore = double.infinity;
    if (!marked) {
      for (final _ParaStream sp in open) {
        // 已结束的词汇表条目流不再收编后续行（即使下一行不以 p.NN 结尾）
        if (sp.prevText.length <= 80 &&
            _glossaryEntryRe.hasMatch(sp.prevText)) {
          continue;
        }
        // 竖排文字（旋转块）只与同方向流合并，绝不混进横排段落
        if (sp.rotation != sRot) continue;
        final double dLeft = sx0 - sp.x0;
        // 续行可以比「首行缩进的流起点」靠左（首行 x0=213.5，次行回到 163.3，差 ~2em）；
        // 左侧也放宽到 3em（栏间距 ~10em，不会串栏）。
        // 绕开侧栏/术语栏时正文列会突然右缩（p56 b16→b5：x70→x169，行尾 "the pres-"
        // 接 "ent royal family..."）：行尾连字符续词或下一行以小写继续且水平有重叠时，
        // 不算换栏/换段（否则词被切成 "ent（系）" 两个块）。
        final String prevT = sp.prevText.trimRight();
        final bool hyphenCont =
            prevT.endsWith('-') && RegExp(r'^[a-z]').hasMatch(text);
        final bool lowerCont =
            !sp.prevEndsSentence && RegExp(r'^[a-z]').hasMatch(text);
        final double ovx = math.min(sx1, sp.x1) - math.max(sx0, sp.x0);
        final double wMinCand = math.min(sx1 - sx0, sp.x1 - sp.x0);
        final bool flowCont =
            (hyphenCont || lowerCont) && wMinCand > 0 && ovx > 0.35 * wMinCand;
        if (!flowCont && (dLeft < -3.0 * sSize || dLeft > 3.0 * sSize))
          continue;
        final double baseGap = sBase - sp.lastBaseline;
        if (baseGap <= 0 || baseGap > 2.5 * math.max(sSize, sp.size)) continue;
        final double gapTop = sy0 - sp.lastBot;
        if (gapTop < -1.0 * sSize) continue;
        final double sc = dLeft.abs() + baseGap * 0.05;
        if (sc < candScore) {
          candScore = sc;
          cand = sp;
        }
      }
    }
    final _ParaStream? c = cand;
    var brk = marked || c == null;
    if (!brk) {
      final double maxSz = math.max(sSize, c.size);
      final double gapTop = sy0 - c.lastBot;
      final double baseGap = sBase - c.lastBaseline;
      final double dLeft = sx0 - c.x0;
      final double overlapPx = math.min(sx1, c.x1) - math.max(sx0, c.x0);
      final double minW = math.max(1.0, math.min(sx1 - sx0, c.x1 - c.x0));
      final double overlapRatio = overlapPx / minW;
      final String prevText = c.prevText.trim();
      final bool hyphenCont =
          prevText.endsWith('-') && RegExp(r'^[a-z]').hasMatch(text);
      final bool lowerCont =
          !c.prevEndsSentence && RegExp(r'^[a-z]').hasMatch(text);
      final double ovx = math.min(sx1, c.x1) - math.max(sx0, c.x0);
      final double wMinBrk = math.min(sx1 - sx0, c.x1 - c.x0);
      final bool flowCont =
          (hyphenCont || lowerCont) && wMinBrk > 0 && ovx > 0.35 * wMinBrk;
      // (1) 清泉：上一行以句末标点（. ? ! : ; 等，非逗号）结尾，本行又不以续句/标点开头
      //     → 除非「紧贴」（行隙≤0.9h、缩进差≤max(2.2h,3.5%页宽)、水平重叠≥0.45）否则新段。
      final bool prevTerminal = terminalRe.hasMatch(prevText);
      final bool prevWeak = weakTerminalRe.hasMatch(prevText);
      if (prevTerminal && !prevWeak && !startsLikeContinuation(text)) {
        final bool tight =
            gapTop <= medH * 0.90 &&
            (sx0 - c.x0).abs() <= math.max(medH * 2.2, pageW * 0.035) &&
            overlapRatio >= 0.45;
        if (!tight) brk = true;
      }
      // (2) run-in 小标题（行首 1~3 个首字母大写词 + . / : + 空格 + 大写/引号开头）
      //     例：Accountability. Elected… / Equality. One person…——每个条目新段。
      // 只在「上一行确实结束了句子或很短」时判定：否则跨行断词会被当成 run-in 开头
      // （p42 上一行结尾 "…in the South"，本行 "Sea. American firms…" 的 "Sea." 是
      //  "South China Sea." 的残余，不是小标题 → 段落被拦腰截断）。
      if (runInHeadRe.hasMatch(text) &&
          (prevTerminal || c.prevShort || c.prevEndsSentence)) {
        brk = true;
      }
      // (3) 清泉：全大写短行（≤40 字）不与上段合并。
      if (allCapsRe.hasMatch(text) && text.length <= 40) brk = true;
      // (4) 行距：PB 基线距 >1.75×max(字号)；清泉行盒间隙 > max(1.45×h, 18pt)。
      if (baseGap > 1.75 * maxSz) brk = true;
      if (gapTop > math.max(medH * 1.45, 18.0 / scale)) brk = true;
      // (5) PB：字体族变化 / 字号差>7% / 整行粗体↔常规 不合并。
      if (sRot != c.rotation) brk = true;
      //     （OCR 来源这些字段为空/未知 → 条件自然跳过。）
      if (c.font.isNotEmpty && sFont.isNotEmpty && c.font != sFont) brk = true;
      if (sSize > 0 &&
          c.size > 0 &&
          (sSize / c.size > 1.07 || c.size / sSize > 1.07)) {
        brk = true;
      }
      if (c.lastBold != sBold) brk = true;
      // (6) PB：水平重叠 <0.5×min(宽) → 不是同栏/同段。
      if (!flowCont && overlapRatio < 0.50) brk = true;
      // (7) 清泉：缩进差 > max(0.08×页宽, 4.6×h) → 不合并（绕排续行 flowCont 例外）。
      if (!flowCont && dLeft.abs() > math.max(pageW * 0.08, medH * 4.6)) {
        brk = true;
      }
      // (8) PB：左缩进 >0.7×字号 且（上一行短 或 句末）→ 新段；悬挂编号流例外。
      if (!flowCont &&
          dLeft > 0.7 * sSize &&
          !c.hanging &&
          (c.prevShort || prevTerminal)) {
        brk = true;
      }
      // (10) 栏形状变化：上一行不跨栏缝、本行跨（或反之）→ 新段。
      //      p35「Also important…」段落：L0–L5 在侧栏旁边（37..334），L6–L7 侧栏结束后
      //      通栏（37..433）。并成一块 → bbox 37..433 把侧栏释义框圈进来 → 碰撞
      //      → 字号缩到 6.2pt 只得 3 行（用户截图「字变小/碎」）。按栏分开后每块
      //      都在自己那栏里，不撞侧栏。
      // 只在「上一行不跨栏、本行跨栏」（窄栏 → 通栏）时断；反向（通栏 → 末行短，
      // 自然不跨栏）不断，否则通栏段落的最后一行会被拆成独立块（p29 Q4 的 L3+L1）。
      if (!flowCont && !c.prevCross && sCross) brk = true;
      // 只有「非正文类别」才因框 kind 不同而断流（标题/图注/脚注/边注 与 正文 之间）；
      // text ↔ text 的小框碎片一律按几何合并（p28 碎片来源）。
      final BlockKind sk = segKind[seg] ?? BlockKind.text;
      if (sk != c.kindRaw &&
          (sk != BlockKind.text || c.kindRaw != BlockKind.text)) {
        brk = true;
      }
      // (9) 相对行距：本流中位基线间距 + 0.2×字号（PB A 链 spacing+0.25×fs 的同款思路，
      //     这里 0.2 才够抓住 p28 右栏「12pt 行距 / 14pt 段距」这种 2pt 的段间隙）。
      if (c.pitches.length >= 2) {
        final List<double> ps = List<double>.of(c.pitches)..sort();
        final double medPitch = ps[ps.length ~/ 2];
        if (baseGap > medPitch + 0.2 * sSize) brk = true;
      }
    }
    if (brk || c == null) {
      if (c != null) {
        open.remove(c);
        done.add(c);
      }
      final _ParaStream sp = _ParaStream(
        segs: <List<_SpanItem>>[seg],
        x0: sx0,
        lastBot: sy1,
        lastBaseline: sBase,
        firstTop: sy0,
        font: sFont,
        size: sSize,
        bold: sBold,
        hanging: marked,
      );
      sp.x1 = sx1;
      sp.lastBold = sBold;
      sp.prevText = text;
      sp.prevCross = sCross;
      sp.kindRaw = segKind[seg] ?? BlockKind.text;
      sp.rotation = sRot;
      sp.prevShort = false;
      sp.prevEndsSentence = sentenceEnd.hasMatch(text);
      open.add(sp);
    } else {
      c.segs.add(seg);
      c.pitches.add(sBase - c.lastBaseline);
      c.lastBot = sy1;
      c.lastBaseline = sBase;
      c.lastBold = sBold;
      c.prevText = text;
      c.prevCross = sCross;
      c.font = sFont.isNotEmpty ? sFont : c.font;
      if (sx1 > c.x1) c.x1 = sx1;
      if (sx0 < c.x0) c.x0 = sx0;
      final double lineW = sx1 - sx0;
      final double streamW = c.x1 - c.x0;
      c.prevShort = streamW > 0 && lineW < 0.80 * streamW;
      c.prevEndsSentence = sentenceEnd.hasMatch(text);
    }
  }
  final List<_ParaStream> streams = <_ParaStream>[...done, ...open];
  for (final _ParaStream sp in streams) {
    final List<_SpanItem> flat = <_SpanItem>[
      for (final List<_SpanItem> sg in sp.segs) ...sg,
    ];
    if (flat.isEmpty) continue;
    // kind：按段所属框的 kind 投票（平票时非 text 胜出，如 title/caption）
    final Map<BlockKind, int> votes = <BlockKind, int>{};
    var rank = 1 << 20;
    for (final List<_SpanItem> sg in sp.segs) {
      final BlockKind bk = segKind[sg] ?? BlockKind.text;
      votes[bk] = (votes[bk] ?? 0) + 1;
      final int bi = segBox[sg] ?? -1;
      if (bi >= 0 && boxRank[bi] < rank) rank = boxRank[bi];
    }
    var kind = BlockKind.text;
    var bestN = 0;
    votes.forEach((k, v) {
      if (v > bestN) {
        bestN = v;
        kind = k;
      }
    });
    final TranslateBlock blk0 = makeBlock(flat, nextId());
    if (kind == BlockKind.footnote && _isPageFurnitureText(blk0.sourceText)) {
      kind = BlockKind.header; // 页码/书名等页面家具不译
    }
    outRanked.add((
      rank: rank,
      top: sp.firstTop,
      x0: sp.x0,
      block: _blockWithKind(blk0, kind),
    ));
  }
  outRanked.sort((a, b) {
    if (a.rank != b.rank) return a.rank.compareTo(b.rank);
    if (a.top != b.top) return a.top.compareTo(b.top);
    return a.x0.compareTo(b.x0);
  });
  final List<TranslateBlock> out = <TranslateBlock>[
    for (final e in outRanked) e.block,
  ];
  final bool hasText = out.any(
    (b) => b.kind == BlockKind.text || b.kind == BlockKind.title,
  );
  return hasText ? out : null;
}

List<TranslateBlock> blocksFromSpans({
  required int page,
  required List<Map<String, dynamic>> spans,
  List<LayoutBox> layoutBoxes = const <LayoutBox>[],

  /// 是否先用 [sortByReadingOrder] 重排 span（默认 true）。
  ///
  /// 必须开的理由：`spansFromTextLayer` 出的顺序是**光栅序**（按 y 再 x），
  /// 双栏书会被排成「左1 右1 左2 右2」。不重排就合并，左右两栏会粘进同一块
  /// —— 实测英文双栏书 336 块里混着两栏文字，译出来的段落毫无意义。
  /// 扫描源（`onnx_ocr`）本来就在内部排过，重复排一次是幂等的。
  bool sortReadingOrderFirst = true,
  double dpi = 200.0,
}) {
  if (spans.isEmpty) return const <TranslateBlock>[];
  var input = spans;
  if (sortReadingOrderFirst) {
    input = sortByReadingOrder<Map<String, dynamic>>(
      spans,
      bbox: (s) {
        final b = s['bbox_px'];
        if (b is List && b.length == 4) {
          return <double>[
            (b[0] as num).toDouble(),
            (b[1] as num).toDouble(),
            (b[2] as num).toDouble(),
            (b[3] as num).toDouble(),
          ];
        }
        return <double>[0, 0, 0, 0];
      },
    );
    // 图表框内按行重排（表格「列串」修复）。顺序与产品一致：先 XY-Cut，再框内。
    // 不给版面框就跳过 —— 没有框时任何重排都是猜。
    final graphic = <List<double>>[
      for (final lb in layoutBoxes)
        if (lb.isGraphic) lb.bbox,
    ];
    if (graphic.isNotEmpty) {
      input = reorderInsideGraphicBoxes<Map<String, dynamic>>(
        input,
        graphicBoxes: graphic,
        bbox: (s) {
          final b = s['bbox_px'];
          if (b is List && b.length == 4) {
            return <double>[
              (b[0] as num).toDouble(),
              (b[1] as num).toDouble(),
              (b[2] as num).toDouble(),
              (b[3] as num).toDouble(),
            ];
          }
          return <double>[0, 0, 0, 0];
        },
      );
    }
  }
  final scale = 72.0 / dpi;
  var items = <_SpanItem>[];
  for (var i = 0; i < input.length; i++) {
    final s = input[i];
    final bb = s['bbox_px'];
    final text = s['text'];
    if (bb is! List || bb.length != 4 || text is! String) continue;
    if (text.trim().isEmpty) continue;
    final x0 = (bb[0] as num).toDouble();
    final y0 = (bb[1] as num).toDouble();
    final x1 = (bb[2] as num).toDouble();
    final y1 = (bb[3] as num).toDouble();
    if (x1 <= x0 || y1 <= y0) continue;
    final rawSize = s['size_pt'] ?? s['font_size_pt'];
    items.add(
      _SpanItem(
        id: 's' + i.toString(),
        text: text,
        sizeHintPt: rawSize is num ? rawSize.toDouble() : null,
        x0: x0,
        y0: y0,
        x1: x1,
        y1: y1,
        kind: _kindOfBox(x0, y0, x1, y1, layoutBoxes),
        color: (s['color'] as num?)?.toInt() ?? 0,
        bold: s['bold'] == true,
        italic: s['italic'] == true,
        dropcap: s['dropcap'] == true,
        baselinePx: s['baseline_pt'] is num
            ? (s['baseline_pt'] as num).toDouble() / scale
            : null,
        font: (s['font'] as String?) ?? '',
        newSeg: s['new_seg'] == true,
        runs: _runsOfSpan(s['runs']),
        rotation: (s['rotation'] as num?)?.toInt() ?? 0,
        streamOrder: (s['order'] as num?)?.toInt() ?? 0,
      ),
    );
  }
  if (items.isEmpty) return const <TranslateBlock>[];

  final hs = items.map((e) => e.y1 - e.y0).toList()..sort();
  final medH = hs[hs.length ~/ 2];
  if (medH <= 0) return const <TranslateBlock>[];
  // 文本层 bbox 是字形框不是行距；跨段空白明显大于正常行 leading 时应断块，
  // 否则一个大白框会覆盖下方独立条目（版权页法务段 → 图书馆目录字段）。
  final maxGap = medH * 1.2;

  // 照 PaperBridge：先按行/栏 gutter 排好阅读顺序（行内按 x、栏从左到右），
  // 替代原先 XY-Cut 在这类页面上把同一行 span 排乱的顺序。
  items = _orderSpans(items, medH);

  // 目录页（右对齐页码列）：每条目录项一块、页码单独不可译块。
  final toc = _tocBlocksOrNull(items, page, scale, medH);
  if (toc != null) return toc;

  // 每个 span 属于哪个表格版面框（-1/缺省 = 不在表格里）。
  final tableBoxes = <int>[
    for (var i = 0; i < layoutBoxes.length; i++)
      if (blockKindOfLabel(layoutBoxes[i].label) == BlockKind.table) i,
  ];
  final tableBoxOf = <_SpanItem, int>{};
  if (tableBoxes.isNotEmpty) {
    for (final it in items) {
      if (it.kind != BlockKind.table) continue;
      final cx = (it.x0 + it.x1) / 2.0;
      final cy = (it.y0 + it.y1) / 2.0;
      var best = -1;
      var bestArea = double.infinity;
      for (final bi in tableBoxes) {
        final bb = layoutBoxes[bi].bbox;
        if (cx < bb[0] || cx > bb[2] || cy < bb[1] || cy > bb[3]) continue;
        final area = (bb[2] - bb[0]) * (bb[3] - bb[1]);
        if (area < bestArea) {
          bestArea = area;
          best = bi;
        }
      }
      if (best >= 0) tableBoxOf[it] = best;
    }
  }
  final tableSpans = <int, List<_SpanItem>>{};
  for (final e in tableBoxOf.entries) {
    (tableSpans[e.value] ??= <_SpanItem>[]).add(e.key);
  }

  TranslateBlock makeBlock(List<_SpanItem> g, String id) {
    var x0 = g.first.x0, y0 = g.first.y0;
    var x1 = g.first.x1, y1 = g.first.y1;
    for (final it in g) {
      if (it.x0 < x0) x0 = it.x0;
      if (it.y0 < y0) y0 = it.y0;
      if (it.x1 > x1) x1 = it.x1;
      if (it.y1 > y1) y1 = it.y1;
    }
    // 原字号起点：优先用 span 自带的 size_pt（原生文字层），
    // 没有就用行框高（扫描件，和我们写文字层的口径一致）；多行取中位数。
    final sizes = <double>[
      for (final it in g) it.sizeHintPt ?? (it.y1 - it.y0) * scale,
    ]..sort();
    // 原始行盒（pt）：按竖直重叠把组内 span 分行，每行取 x 并集。逐行灰条占位与
    // 行槽排版都靠它——没有它就只能整块填灰（"挖洞"）。
    final ordered = <_SpanItem>[...g]
      ..sort((a, b) {
        final double ba = a.baselinePx ?? a.y0;
        final double bb = b.baselinePx ?? b.y0;
        return ba != bb ? ba.compareTo(bb) : a.x0.compareTo(b.x0);
      });
    final rows = <List<_SpanItem>>[];
    final double rowTolM = math.max(0.6, medH * 0.5);
    for (final it in ordered) {
      if (rows.isNotEmpty && _sameRowNative(rows.last, it, rowTolM)) {
        rows.last.add(it);
        continue;
      }
      rows.add(<_SpanItem>[it]);
    }
    final linesPt = <List<double>>[
      for (final row in rows)
        <double>[
          row.map((e) => e.x0).reduce(math.min) * scale,
          row.map((e) => e.y0).reduce(math.min) * scale,
          row.map((e) => e.x1).reduce(math.max) * scale,
          row.map((e) => e.y1).reduce(math.max) * scale,
        ],
    ];
    // 字符级富文本（span 级 FPDFText_GetFillColor/GetFontInfo）：样式段 + 主文字色。
    // 之前只给目录专用 mk() 加了，正文走的 makeBlock 没加 → 全书的 <sN> 标签和
    // 主文字色都拿不到（译文发灰、粗体/颜色没保留）。这里补齐。
    final joined = _joinStyleText(g);
    final Map<int, int> colorWeight = <int, int>{};
    for (final it in g) {
      if (it.color == 0) continue;
      colorWeight[it.color] =
          (colorWeight[it.color] ?? 0) +
          (it.text.length < 1 ? 1 : it.text.length);
    }
    int? topColor;
    var topW = 0;
    colorWeight.forEach((k, w) {
      if (w > topW) {
        topW = w;
        topColor = k;
      }
    });
    // 主文字色必须由 ≥2 个字符支撑：单个彩色符号（如 ■ 1 字）不能代表整块文字色，
    // 否则文字色丢失时整条译文会被染成符号色（截图 ToC 整行变蓝）。
    if (topW < 2) topColor = null;
    return TranslateBlock(
      id: id,
      page: page,
      kind: g.first.kind,
      bboxPx: <double>[x0, y0, x1, y1],
      bboxPt: <double>[x0 * scale, y0 * scale, x1 * scale, y1 * scale],
      linesPt: linesPt,
      sourceText: joined.text,
      spanIds: g.map((e) => e.id).toList(),
      fontSizePt: sizes[sizes.length ~/ 2],
      styleRuns: joined.runs.isEmpty ? null : joined.runs,
      textColor: topColor,
      rotation: _segRotation(g),
      streamOrder: _segStreamOrder(g),
    );
  }

  bool addingWouldMaskNextColumn(
    List<_SpanItem> current,
    _SpanItem next,
    List<_SpanItem> all,
    int nextIndex,
  ) {
    var x0 = next.x0;
    var y0 = next.y0;
    var x1 = next.x1;
    var y1 = next.y1;
    for (final s in current) {
      x0 = math.min(x0, s.x0);
      y0 = math.min(y0, s.y0);
      x1 = math.max(x1, s.x1);
      y1 = math.max(y1, s.y1);
    }
    // 阅读顺序里同一行的后续词是连续的：把 next 之后连续的同排 peer 都算作本行（不看词距，
    // 两端对齐的行词距可能很大）；它们之后的同排 peer 属于另一栏/另一块，才检查 union 覆盖。
    var rowRight = next.x1;
    var j = nextIndex + 1;
    bool sameRowOf(_SpanItem a, _SpanItem b) {
      final double sh = math.min(a.y1 - a.y0, b.y1 - b.y0);
      return sh > 0 && math.min(a.y1, b.y1) - math.max(a.y0, b.y0) > sh * 0.5;
    }

    while (j < all.length && sameRowOf(next, all[j])) {
      if (all[j].x1 > rowRight) rowRight = all[j].x1;
      j++;
    }
    for (; j < all.length; j++) {
      final peer = all[j];
      if (!sameRowOf(next, peer)) continue;
      final intersectsUnion =
          math.min(x1, peer.x1) > math.max(x0, peer.x0) &&
          math.min(y1, peer.y1) > math.max(y0, peer.y0);
      if (intersectsUnion) return true;
    }
    return false;
  }

  List<List<_SpanItem>> groupRun(List<_SpanItem> run) {
    final groups = <List<_SpanItem>>[];
    if (run.isEmpty) return groups;
    var cur = <_SpanItem>[run.first];
    for (var i = 1; i < run.length; i++) {
      final prev = cur.last;
      final next = run[i];
      // 行间距判据已收进 _continues（同一行与不同行的规则不同）。
      // 首行缩进 → 新段（PaperBridge 段落切分同款判据）：新行起点比本块列左界
      // 右移超过 0.8×行高中位，判为新段开头，断开块。
      final double nh = next.y1 - next.y0;
      final double ph = prev.y1 - prev.y0;
      final double sh = math.min(nh, ph);
      final bool sameRowAsAny =
          sh > 0 &&
          cur.any(
            (g) => math.min(g.y1, next.y1) - math.max(g.y0, next.y0) > sh * 0.5,
          );
      // drop cap 的 x0 伸到页边距里（比正文左界靠左好几倍行高）：不能当栏左边界，
      // 否则下一行相对它「右缩进」→ 被误判成新段开头，整段被切成一行一块。
      final double colLeft =
          cur
              .where((e) => !e.dropcap)
              .map((e) => e.x0)
              .fold<double>(double.infinity, math.min)
              .isFinite
          ? cur.where((e) => !e.dropcap).map((e) => e.x0).reduce(math.min)
          : cur.map((e) => e.x0).reduce(math.min);
      // 题号条目（^\d+\.$ 开头）：题号后的题干续行自然右缩进，不算新段。
      final bool markerEntry = RegExp(
        r'^\d{1,2}\.$',
      ).hasMatch(cur.first.text.trim());
      final bool newParagraphIndent =
          !sameRowAsAny && !markerEntry && next.x0 - colLeft > medH * 0.8;
      // PaperBridge：带项目符号的新行不并入上一块；不同行字号差 >9% 也不并（标题/正文分开）。
      final bool nextBullet = !sameRowAsAny && _isBulletText(next.text);
      // 编号条目/问题（"1. How..." "2. What..."）：行首是数字+点+大写 → 新块。
      // 页面里问题列表是整宽排版（不靠栏隙分块），之前 3. 与 4. 被并成一段，
      // 译文连成一大坨。
      final bool nextNumbered =
          !sameRowAsAny &&
          RegExp(
            r'^(?:\d{1,2}[.)]|\(\d{1,2}\)|'
            r'\d{1,2}(?:\.\d{1,2})+[.)]?)\s+[A-Z"\u201c]',
          ).hasMatch(next.text.trim());
      final double prevSize = prev.sizeHintPt ?? ph * scale;
      final double nextSize = next.sizeHintPt ?? nh * scale;
      final bool sizeBreak =
          !sameRowAsAny &&
          (prevSize - nextSize).abs() > math.max(prevSize, nextSize) * 0.09;
      final bool nextGlossary =
          next.text.trim().length <= 80 &&
          _glossaryEntryRe.hasMatch(next.text.trim());
      final bool prevGlossary =
          prev.text.trim().length <= 80 &&
          _glossaryEntryRe.hasMatch(prev.text.trim());
      final ok =
          next.kind == prev.kind &&
          next.rotation == prev.rotation &&
          _continues(cur, next, medH, maxGap) &&
          !newParagraphIndent &&
          !nextBullet &&
          !nextNumbered &&
          !nextGlossary &&
          !prevGlossary &&
          !sizeBreak &&
          !addingWouldMaskNextColumn(cur, next, run, i);
      if (ok) {
        cur.add(next);
      } else {
        groups.add(cur);
        cur = <_SpanItem>[next];
      }
    }
    groups.add(cur);
    return groups;
  }

  // Phase 1：有版面框（且非表格页）时走框主切分，其余情况沿用下面的旧文字层路径。
  final List<TranslateBlock>? boxBlocks = _layoutBoxPrimaryBlocks(
    page: page,
    items: items,
    layoutBoxes: layoutBoxes,
    medH: medH,
    scale: scale,
    makeBlock: makeBlock,
  );
  if (boxBlocks != null) return boxBlocks;

  // 表格：框内 span 不再整块保留（kind=table 不可译），按 行×列 拆成可翻译
  // 的单元格块（kind=text）；只有一格时保持旧行为（table、不译）。
  // 表格线/底纹在 PDF 里是矢量图形，删字只删文字元素，线还在。
  final out = <TranslateBlock>[];
  var gi = 0;
  var run = <_SpanItem>[];
  void flushRun() {
    if (run.isEmpty) return;
    for (final g in groupRun(run)) {
      out.add(makeBlock(g, 'p' + page.toString() + '_b' + gi.toString()));
      gi += 1;
    }
    run = <_SpanItem>[];
  }

  final emittedTables = <int>{};
  for (final it in items) {
    final tb = tableBoxOf[it];
    if (tb == null) {
      run.add(it);
      continue;
    }
    if (!emittedTables.add(tb)) continue;
    flushRun();
    final spansInBox = tableSpans[tb] ?? const <_SpanItem>[];
    final cells = _splitTableCells(spansInBox, medH);
    final tableId = 'p' + page.toString() + '_b' + gi.toString();
    if (cells.length <= 1) {
      out.add(makeBlock(spansInBox, tableId));
    } else {
      for (var ci = 0; ci < cells.length; ci++) {
        final cell = makeBlock(cells[ci], tableId + '_c' + ci.toString());
        // 用 _blockWithKind 整份复制：之前手写 TranslateBlock(...) 漏了
        // streamOrder/rotation/styleInfo/fontFamily 等字段（拆格后文字顺序、
        // 旋转与样式信息丢失）。
        out.add(_blockWithKind(cell, BlockKind.text));
      }
    }
    gi += 1;
  }
  flushRun();
  return out;
}

/// 表格框内的 span 按「行×列」拆格：先按 y 中心分行（≤ 0.6×行高中位算同一行），
/// 行内再按 x 间隙分列（> 1.0×行高中位算换列）。
///
/// 没有 cell 级版面框时的最小拆法（合并单元格 / 多行单元格会被拆开）。
List<List<_SpanItem>> _splitTableCells(List<_SpanItem> spans, double medH) {
  if (spans.length <= 1) return <List<_SpanItem>>[spans];
  final sorted = <_SpanItem>[...spans]
    ..sort((a, b) {
      final ca = (a.y0 + a.y1) / 2.0;
      final cb = (b.y0 + b.y1) / 2.0;
      final c = ca.compareTo(cb);
      return c != 0 ? c : a.x0.compareTo(b.x0);
    });
  final rows = <List<_SpanItem>>[];
  var row = <_SpanItem>[sorted.first];
  double rowCy() =>
      row.map((e) => (e.y0 + e.y1) / 2.0).reduce((a, b) => a + b) / row.length;
  for (var i = 1; i < sorted.length; i++) {
    final it = sorted[i];
    final cy = (it.y0 + it.y1) / 2.0;
    if ((cy - rowCy()).abs() <= medH * 0.6) {
      row.add(it);
    } else {
      rows.add(row);
      row = <_SpanItem>[it];
    }
  }
  rows.add(row);

  final cells = <List<_SpanItem>>[];
  final gapLimit = medH * 1.0;
  for (final r in rows) {
    r.sort((a, b) => a.x0.compareTo(b.x0));
    var cell = <_SpanItem>[r.first];
    var right = r.first.x1;
    for (var i = 1; i < r.length; i++) {
      final it = r[i];
      if (it.x0 - right > gapLimit) {
        cells.add(cell);
        cell = <_SpanItem>[it];
        right = it.x1;
      } else {
        cell.add(it);
        if (it.x1 > right) right = it.x1;
      }
    }
    cells.add(cell);
  }
  return cells;
}

/// 两片字符是否同一行：有原生基线时按 |baseline − 行中位| ≤ band；否则退回
/// bbox 竖直重叠 ≥ 较矮者 50%（OCR/无 origin 的兜底）。
bool _sameRowNative(List<_SpanItem> row, _SpanItem it, double band) {
  final double? b = it.baselinePx;
  if (b != null) {
    final List<double> bs = <double>[
      for (final m in row)
        if (m.baselinePx != null) m.baselinePx!,
    ]..sort();
    if (bs.isNotEmpty) return (b - bs[bs.length ~/ 2]).abs() <= band;
  }
  final double ry0 = row.map((x) => x.y0).reduce(math.min);
  final double ry1 = row.map((x) => x.y1).reduce(math.max);
  final double ov = math.min(ry1, it.y1) - math.max(ry0, it.y0);
  final double sh = math.min(ry1 - ry0, it.y1 - it.y0);
  return sh > 0 && ov > sh * 0.5;
}

class _SpanItem {
  _SpanItem({
    required this.id,
    required this.text,
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    required this.kind,
    this.sizeHintPt,
    this.color = 0,
    this.bold = false,
    this.italic = false,
    this.dropcap = false,
    this.baselinePx,
    this.font = '',
    this.newSeg = false,
    this.runs = const <List<int>>[],
    this.rotation = 0,
    this.streamOrder = 0,
  });
  final double? sizeHintPt;

  /// 文字方向（同 TranslateBlock.rotation）：0 横排，90 竖排向上，-90 竖排向下。
  final int rotation;
  final int streamOrder;

  /// 原生基线 y（px，与 bbox 同口径；来自 span 的 baseline_pt）。
  /// 有它时归行用 |baseline−行中位|≤0.5×行高，不再用 bbox 重叠（紧行距小字会交错）。
  final double? baselinePx;

  /// 字体族（小写，来自 span 的 font）：同一行里字体族变了就是不同版面元素
  /// （正文 vs 小定义 sidebar），即使 gap 不够大也必须切开。PaperBridge 实跑：
  /// 9.5pt 正文 + 7.5/8pt Caecilia sidebar（gap 8.1–9.4pt）没到 13.775pt 阈值 → 被并进正文行。
  final String font;

  /// 字符级样式（来自 span 的 color/bold/italic）。
  final int color;
  final bool bold;
  final bool italic;

  /// 该 span 以超大字形（drop cap）开头：它的 x0 不算栏左边界（防误断段）。
  final bool dropcap;
  final String id;
  final String text;
  final double x0;
  final double y0;
  final double x1;
  final double y1;
  final BlockKind kind;

  /// _orderSpans 标注的局部列号（null = 未分栏/小页面；-1 = 通栏行）。
  int? col;

  /// 由 text_spans 标出的「新栏段起点」：抽取层已在该 gap 处切段（center-gap / 大空隙），
  /// 块级行内切分必须尊重（不再靠另一个阈值重新猜）。
  final bool newSeg;

  /// 字符级样式段 [start,end,packed]（颜色/粗体/斜体逐字符，来自文字层 ShowOp 同款信息）。
  /// 空 = 该 span 只有统一颜色（回退 color/bold/italic 单值）。
  final List<List<int>> runs;
}

/// span 中心落在哪个版面框里就用那个框的 kind；取面积最小的框（越具体越准）。
BlockKind _kindOfBox(
  double x0,
  double y0,
  double x1,
  double y1,
  List<LayoutBox> boxes,
) {
  if (boxes.isEmpty) return BlockKind.text;
  final cx = (x0 + x1) / 2.0;
  final cy = (y0 + y1) / 2.0;
  var bestArea = -1.0;
  var bestKind = BlockKind.text;
  for (final b in boxes) {
    final bb = b.bbox;
    if (cx < bb[0] || cx > bb[2] || cy < bb[1] || cy > bb[3]) continue;
    final area = (bb[2] - bb[0]) * (bb[3] - bb[1]);
    if (bestArea < 0 || area < bestArea) {
      bestArea = area;
      bestKind = blockKindOfLabel(b.label);
      // 图表/插图框里的文字层（矢量示意图形标签，p132 党派图/图表 y 轴）在非主路径
      // （版面框覆盖率不足 70% 回退旧分段）时也按可译正文处理；以前回落 other 不译。
      if (bestKind == BlockKind.other &&
          (b.label == 'image' || b.label == 'chart')) {
        bestKind = BlockKind.text;
      }
    }
  }
  return bestKind;
}

/// 新 span 是否接在当前组后面。两种情况都算接：
///
///   1. **同一行且 x 相邻** —— 行被切成了多个 span（行内空隙 > 0.6em）。
///      不合并的话翻译器只能逐词翻（实测会把一句拆成「DNA」「damage」「response」）。
///   2. **上下相邻且同栏** —— 段落内的连续行。
///
/// x 相邻用 2 倍行高封顶：真正的分栏空隙远大于它，不会被误并。
bool _continues(
  List<_SpanItem> group,
  _SpanItem next,
  double medH,
  double maxGap,
) {
  // 只把 next 接到「本组最后一行」上：阅读顺序排好后，两栏页的下一栏顶行
  // 与本组第一行同高、只隔栏间距；若拿它去和组内第一行比（同行的 x 间隙
  // 判据），栏间距会被当成词距，两栏正文并成一个跨栏大块（实测 Roskin 前言
  // 整页 122 个 span 被并成 1 个块，涂白框横跨两栏）。
  final last = group.last;
  final lastH = last.y1 - last.y0;
  final tail = <_SpanItem>[
    for (final g in group)
      if (identical(g, last) ||
          (math.min(g.y1, last.y1) - math.max(g.y0, last.y0)) >
              math.min(g.y1 - g.y0, lastH) * 0.5)
        g,
  ];
  // 本块当前横向范围（逐词 span 的第一行首词可能与其他行首词错开，不能拿单个词
  // 的 50% 重叠判同栏——那样每段第二行起就会被切出去，实测 8 段被切成 40 块）。
  var gx0 = group.first.x0;
  var gx1 = group.first.x1;
  for (final g in group) {
    if (g.x0 < gx0) gx0 = g.x0;
    if (g.x1 > gx1) gx1 = g.x1;
  }
  // 首行缩进的段落：第二行起回到左边界（比首行 x0 靠左），放宽到 3×行高。
  final bool nextInColumn = next.x0 >= gx0 - medH * 3 && next.x0 <= gx1 + medH;
  for (final g in tail) {
    final shorter = math.min(g.y1 - g.y0, next.y1 - next.y0);
    final yOverlap = math.min(g.y1, next.y1) - math.max(g.y0, next.y0);
    if (shorter > 0 && yOverlap > shorter * 0.5) {
      // 同一行：必须同局部列（_orderSpans 已按局部栏切开；group 不查列边界会把
      // 相邻栏/边注又并回来），再看 x 相邻。
      if (g.col != null && next.col != null && g.col != next.col) continue;
      final gapX = math.max(next.x0 - g.x1, g.x0 - next.x1);
      if (gapX <= medH * 2) return true;
      continue;
    }
    if (!nextInColumn) continue;
    // 不同行：next 在 g 下方且纵向间距在段落范围内（x 同栏已由 nextInColumn 判）。
    final gapY = next.y0 - g.y1;
    if (gapY < -0.5 * shorter) continue;
    if (gapY > maxGap) continue;
    return true;
  }
  return false;
}
