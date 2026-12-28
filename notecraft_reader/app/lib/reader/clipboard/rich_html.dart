// 从排版结果生成 HTML 片段（复制给系统剪贴板用）。
//
// **为什么 runs 里是原文而不是上标字符**：`_substituteSupSub` 只改**显示**
// （在 `_buildPainter` 里换 span 文本），`TextRun.text` 一直是书里写的 `2`。
// 所以这里能生成真正的 `<sup>2</sup>` —— 粘到 Word / 浏览器就是真上标，
// 不是那个依赖字体有没有字形的 U+00B2 字符。
//
// 用户 2026-11-27：「我是想做到复制出来的文字要保留它的颜色大小等属性的，
// 你明白吗？就像在复制网页内容一样」。
import 'dart:ui' show Offset, Rect, TextBox;

import 'package:flutter/painting.dart' show TextPainter;
import 'package:flutter/widgets.dart' show TextSelection;

import '../../legacy/epub_engine/epub_document.dart';
import '../../legacy/epub_engine/epub_layout.dart';

/// `0xAARRGGBB` 转 CSS 颜色。透明度 < 255 时输出 rgba()。
String _cssColor(int argb) {
  final int a = (argb >> 24) & 0xFF;
  final int r = (argb >> 16) & 0xFF;
  final int g = (argb >> 8) & 0xFF;
  final int b = argb & 0xFF;
  if (a == 0xFF) {
    return '#' +
        r.toRadixString(16).padLeft(2, '0') +
        g.toRadixString(16).padLeft(2, '0') +
        b.toRadixString(16).padLeft(2, '0');
  }
  return 'rgba(' +
      r.toString() +
      ',' +
      g.toString() +
      ',' +
      b.toString() +
      ',' +
      (a / 255).toStringAsFixed(3) +
      ')';
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('\n', '<br>');

/// 把一个 TextItem 的 runs 转成 HTML 片段。
String htmlFromTextItem(TextItem item) {
  final StringBuffer out = StringBuffer();
  final List<TextRun> runs = item.runs;
  if (runs.isEmpty) return '';
  for (final TextRun r in runs) {
    if (r.imagePath != null) continue;
    if (r.text.isEmpty) continue;
    final List<String> css = <String>[];
    if (r.colorArgb != null) css.add('color:' + _cssColor(r.colorArgb!));
    if (r.bold) css.add('font-weight:bold');
    if (r.italic) css.add('font-style:italic');
    final List<String> deco = <String>[];
    if (r.underline) deco.add('underline');
    if (r.strike) deco.add('line-through');
    if (deco.isNotEmpty) css.add('text-decoration:' + deco.join(' '));
    if (r.code) css.add("font-family:Consolas,'Courier New',monospace");
    String t = _esc(r.text);
    if (r.sup) t = '<sup>' + t + '</sup>';
    if (r.sub) t = '<sub>' + t + '</sub>';
    if (css.isNotEmpty) {
      t = '<span style="' + css.join(';') + '">' + t + '</span>';
    }
    out.write(t);
  }
  if (out.isEmpty) return '';
  final String size = 'font-size:' + item.specSize.toStringAsFixed(2) + 'pt';
  return '<div style="' + size + '">' + out.toString() + '</div>';
}

/// 整页的 HTML 片段（按阅读顺序拼各段，段间一个 br）。
String htmlFromPageItems(List<PageItem> items) {
  final StringBuffer out = StringBuffer();
  for (final PageItem it in items) {
    if (it is! TextItem) continue;
    if (it.isTableCell) continue;
    final String h = htmlFromTextItem(it);
    if (h.isEmpty) continue;
    if (out.isNotEmpty) out.write('<br>');
    out.write(h);
  }
  return out.toString();
}

/// 把一串 `TextRun` 转成 HTML（不含外层字号 div）。
///
/// 表格单元格与选区复制都复用它 —— 与 `htmlFromTextItem` 同一套样式映射，
/// 不允许出现「正文复制有颜色、表格复制没颜色」这种两套规则。
String htmlFromRuns(List<TextRun> runs) {
  final StringBuffer out = StringBuffer();
  for (final TextRun r in runs) {
    if (r.imagePath != null) continue;
    if (r.text.isEmpty) continue;
    final List<String> css = <String>[];
    if (r.colorArgb != null) css.add('color:' + _cssColor(r.colorArgb!));
    if (r.bold) css.add('font-weight:bold');
    if (r.italic) css.add('font-style:italic');
    final List<String> deco = <String>[];
    if (r.underline) deco.add('underline');
    if (r.strike) deco.add('line-through');
    if (deco.isNotEmpty) css.add('text-decoration:' + deco.join(' '));
    if (r.code) css.add("font-family:Consolas,'Courier New',monospace");
    String t = _esc(r.text);
    if (r.sup) t = '<sup>' + t + '</sup>';
    if (r.sub) t = '<sub>' + t + '</sub>';
    if (css.isNotEmpty) {
      t = '<span style="' + css.join(';') + '">' + t + '</span>';
    }
    out.write(t);
  }
  return out.toString();
}

/// 把一张表转成 HTML `<table>`。
///
/// 用户 2026-11-27：「表格复制出来依旧是表格」。
///
/// 用 `border/cellspacing/cellpadding` 这三个老式属性而不是纯 CSS：
/// Word / WPS / Excel / 飞书 对这些属性的支持比 `style="border:1px"` 稳得多。
String htmlFromTableData(TableData table) {
  final StringBuffer out = StringBuffer();
  out.write('<table border="1" cellspacing="0" cellpadding="4" '
      'style="border-collapse:collapse">');
  for (final TableRow row in table.rows) {
    out.write('<tr>');
    for (final TableCell c in row.cells) {
      final String tag = c.isHeader ? 'th' : 'td';
      final List<String> attrs = <String>[];
      if (c.isHeader) attrs.add('style="font-weight:bold;text-align:center"');
      if (c.bgArgb != null) attrs.add('bgcolor="' + _cssColor(c.bgArgb!) + '"');
      if (c.colSpan > 1) attrs.add('colspan="' + c.colSpan.toString() + '"');
      if (c.rowSpan > 1) attrs.add('rowspan="' + c.rowSpan.toString() + '"');
      out.write('<' + tag + (attrs.isEmpty ? '' : ' ' + attrs.join(' ')) + '>');
      out.write(htmlFromRuns(c.runs));
      out.write('</' + tag + '>');
    }
    out.write('</tr>');
  }
  out.write('</table>');
  return out.toString();
}

/// 适用于纯文本剪贴板的表格数据（TSV）。
String plainTextFromTableData(TableData table) {
  final StringBuffer out = StringBuffer();
  for (final TableRow row in table.rows) {
    out.writeln(row.cells.map((TableCell c) => c.plainText).join('\t'));
  }
  return out.toString();
}

/// 整页里的所有表格（按 `tableId` 去重，跨页表只取第一段）。
String htmlFromTablesIn(List<PageItem> items) {
  final StringBuffer out = StringBuffer();
  final Set<int> seen = <int>{};
  for (final PageItem it in items) {
    if (it is! TableItem) continue;
    if (!seen.add(it.tableId)) continue;
    if (out.isNotEmpty) out.write('<br>');
    out.write(htmlFromTableData(it.table));
  }
  return out.toString();
}

/// 按字符范围切出 runs 的一部分（样式原样保留）。
///
/// 选区富文本的最后一公里：`start`/`end` 是**这个 TextItem 的字符下标**
///（与 `TextItem.text` 同一口径），切片后每个 run 的样式（颜色/粗斜/上下标）
/// 都还在，`htmlFromRuns` 直接就能生成带格式的 HTML。
List<TextRun> sliceRuns(List<TextRun> runs, int start, int end) {
  if (start >= end) return const <TextRun>[];
  final List<TextRun> out = <TextRun>[];
  int at = 0;
  for (final TextRun r in runs) {
    final int len = r.text.length;
    final int rs = at;
    final int re = at + len;
    at = re;
    if (re <= start) continue;
    if (rs >= end) break;
    final int s = start > rs ? start - rs : 0;
    final int e = end < re ? end - rs : len;
    if (e > s) out.add(r.copyWith(text: r.text.substring(s, e)));
  }
  return out;
}

/// 这一页上「被选区矩形覆盖」的文字，按 item 顺序生成 HTML。
///
/// 判据是**字符框与选区矩形相交**：用同一个 TextPainter 的
/// `getBoxesForSelection` 拿到每个字符的框，与 `paperRects` 求交。
/// 这样不依赖「选区是从哪条路径来的」（拖选 / 双击选词 / 跨行都一致）。
///
/// `paperRects` 是纸张坐标（含 `contentOrigin`），items 的 x/y 是内容坐标，
/// 所以比较时要各自加/减 origin —— 这一层错一点，复制出来的就是**上一行**。
String htmlFromSelectionOnPage(
  LaidOutPage page,
  List<Rect> paperRects,
) {
  if (paperRects.isEmpty) return '';
  final StringBuffer out = StringBuffer();
  for (final PageItem it in page.items) {
    if (it is! TextItem || it.isTableCell) continue;
    if (it.text.isEmpty) continue;
    final Rect itemBox = Rect.fromLTWH(
      it.x + page.contentOrigin.dx,
      it.y + page.contentOrigin.dy,
      it.availW,
      it.height,
    );
    bool touched = false;
    for (final Rect r in paperRects) {
      if (r.overlaps(itemBox)) {
        touched = true;
        break;
      }
    }
    if (!touched) continue;
    // 逐字符求交，取最小/最大命中下标。
    int lo = -1;
    int hi = -1;
    for (final TextPaintFragment piece in it.paintFragments) {
      final TextPainter painter = piece.painter;
      for (int local = 0; local < piece.length; local++) {
        final List<TextBox> boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: local, extentOffset: local + 1),
        );
        if (boxes.isEmpty) continue;
        // **字符框是 painter 的局部坐标**：加物理片段在 item 内的偏移，再加
        // item 自己的 x/y 与内容区原点，才与 paperRects 同一坐标系。
        final Rect b = boxes.first.toRect().shift(
              Offset(
                it.x + piece.dx + page.contentOrigin.dx,
                it.y + piece.dy + page.contentOrigin.dy,
              ),
            );
        for (final Rect r in paperRects) {
          if (r.overlaps(b)) {
            final int logical = piece.start + local;
            if (lo < 0 || logical < lo) lo = logical;
            if (hi < 0 || logical > hi) hi = logical;
            break;
          }
        }
      }
    }
    if (lo < 0) continue;
    final String html = htmlFromRuns(sliceRuns(it.runs, lo, hi + 1));
    if (html.isEmpty) continue;
    if (out.isNotEmpty) out.write('<br>');
    // **字号必须跟着走**（用户 2026-11-27：「有的地方复制没带上格式，比如大字
    // 小字」）。`htmlFromRuns` 只负责 run 级的颜色/粗斜/上下标，字号是**块级**
    // 的（作者的 `font-size` 落进 `spec.size`），所以每个 TextItem 各自包一层。
    out.write('<div style="font-size:' +
        it.specSize.toStringAsFixed(2) +
        'pt">' +
        html +
        '</div>');
  }
  return out.toString();
}

/// 选区命中表格时输出整张表，并跳过落在表格区域内的文字（否则表内容会重复一遍）。
///
/// 用户 2026-11-27：「我们为什么不能从正文里直接复制表格、代码块等格式呢？」
/// —— 正文选区跨到表格时，就该拿到一张真 `<table>`，而不是几行用制表符凑的文字。
///
/// 实现在 `htmlFromSelectionOnPage` 之外单独写出，是为了让那个函数保持
/// 「只处理文字」的单一职责；调用方按顺序拼：先表格、再非表格区域的文字。
List<Rect> tableBoxesHitBy(LaidOutPage page, List<Rect> paperRects) {
  final List<Rect> out = <Rect>[];
  for (final PageItem it in page.items) {
    if (it is! TableItem) continue;
    final Rect box = Rect.fromLTWH(
      it.x + page.contentOrigin.dx,
      it.y + page.contentOrigin.dy,
      it.width,
      it.height,
    );
    for (final Rect r in paperRects) {
      if (r.overlaps(box)) {
        out.add(box);
        break;
      }
    }
  }
  return out;
}

/// 这一页被选区命中的表格（HTML，已按 tableId 去重）。
String htmlFromTablesHit(
  LaidOutPage page,
  List<Rect> paperRects,
) {
  final StringBuffer out = StringBuffer();
  final Set<int> seen = <int>{};
  final List<Rect> boxes = tableBoxesHitBy(page, paperRects);
  for (final PageItem it in page.items) {
    if (it is! TableItem) continue;
    if (!seen.add(it.tableId)) continue;
    final Rect box = Rect.fromLTWH(
      it.x + page.contentOrigin.dx,
      it.y + page.contentOrigin.dy,
      it.width,
      it.height,
    );
    bool hit = false;
    for (final Rect b in boxes) {
      if (b == box) {
        hit = true;
        break;
      }
    }
    if (!hit) continue;
    if (out.isNotEmpty) out.write('<br>');
    out.write(htmlFromTableData(it.table));
  }
  return out.toString();
}
