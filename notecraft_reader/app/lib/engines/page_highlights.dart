// Notecraft · 文字 → 页面矩形
//
// 阅读器要「把这句话在页面上涂黄」，就需要知道那句话落在纸上的哪几个方块里。
// 这一层只做一件事：拿一页排好的内容，把一段文字翻译成矩形列表。
//
// 坐标约定：**页内坐标**（point，原点在页面左上角），与 paintLaidOutPage /
// VectorPage.draw 完全一致。PageItem 的 x/y 是相对正文区的，所以这里必须补上
// page.contentOrigin —— 少了这一步，高亮会整体往左上角偏移一个边距的距离。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../legacy/epub_engine/epub_layout.dart';

/// 在一页已排版内容里找出 [needle] 的所有矩形。
/// 返回页内坐标（point，原点页面左上角），与 VectorPage.draw 同一坐标系。
List<ui.Rect> rectsForText(LaidOutPage page, String needle) {
  if (needle.isEmpty) return const <ui.Rect>[];
  try {
    return _rects(page, needle);
  } catch (_) {
    // 字框查询失败不该把调用方（阅读器）带崩 —— 涂不出高亮比抛异常好。
    return const <ui.Rect>[];
  }
}

List<ui.Rect> _rects(LaidOutPage page, String needle) {
  // 必须与 LaidOutPage._composeText 逐字一致：遍历 items，只取 TextItem，
  // 每个 item 之间插一个 '\n'（第一个 item 之前不插），item 内部原样写入。
  // 偏移算错一个字，高亮就会涂到相邻的行上去。
  final spans = <(TextItem, int, int)>[];
  var offset = 0;
  for (final it in page.items) {
    if (it is! TextItem) continue;
    // _composeText 用的是 buf.isNotEmpty —— 而 buffer 非空等价于 offset > 0。
    if (offset > 0) offset += 1;
    final start = offset;
    final end = start + it.text.length;
    spans.add((it, start, end));
    offset = end;
  }
  if (spans.isEmpty) return const <ui.Rect>[];

  final plain = page.plainText;
  final out = <ui.Rect>[];
  var from = 0;
  while (from <= plain.length) {
    final at = plain.indexOf(needle, from);
    if (at < 0) break;
    final occEnd = at + needle.length;

    for (final (item, start, end) in spans) {
      final s = at > start ? at : start;
      final e = occEnd < end ? occEnd : end;
      if (s >= e) continue;
      final int logicalS = s - start;
      final int logicalE = e - start;
      for (final TextPaintFragment piece in item.paintFragments) {
        final int ps = logicalS > piece.start ? logicalS : piece.start;
        final int pe = logicalE < piece.end ? logicalE : piece.end;
        if (ps >= pe) continue;
        final boxes = piece.painter.getBoxesForSelection(
          TextSelection(
            baseOffset: ps - piece.start,
            extentOffset: pe - piece.start,
          ),
        );
        for (final b in boxes) {
          out.add(
            b.toRect().shift(
                  ui.Offset(
                    item.x + piece.dx + page.contentOrigin.dx,
                    item.y + piece.dy + page.contentOrigin.dy,
                  ),
                ),
          );
        }
      }
    }
    from = at + 1;
  }
  return out;
}
