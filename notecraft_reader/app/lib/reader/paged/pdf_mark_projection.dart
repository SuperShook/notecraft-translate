// PDF 摘录的「当前排版投影」：用当前页 PdfPageText 的逐字 charRects 重算摘录矩形。
//
// 与 EPUB 的 projectMark 不同：PDF 没有章/块重排锚点，PDF 的锚点是
// **页内 PdfPageText.fullText 的字符区间**（PagedMarkSegment.from/to 的
// charOffset，to 为不含端点）。换嵌字字体/字号、extractVersion 升级或手动
// 编辑本页后，译文 PDF 的文字位置/换行会变；只要该页文字仍是同一段文本，
// 就能按「去空白文本匹配」在新 fullText 里找回原摘录并重算矩形。

import 'dart:ui' show Rect;

import 'package:pdfrx/pdfrx.dart';

import 'paged_selection.dart';
import 'paged_text_selection.dart';

/// 在 [pt] 当前 fullText 中按「去空白文本」找 [needle]。
/// 多次命中时取最靠近 [hintOffset] 的那处；找不到返回 null。
({int start, int end})? findPdfTextRange(
  PdfPageText pt,
  String needle,
  int hintOffset,
) {
  final RegExp ws = RegExp(r'\s');
  final String want = needle.replaceAll(ws, '');
  if (want.isEmpty) return null;
  final String full = pt.fullText;
  final StringBuffer sb = StringBuffer();
  final List<int> map = <int>[];
  for (int i = 0; i < full.length; i++) {
    final String ch = full[i];
    if (ws.hasMatch(ch)) continue;
    sb.write(ch);
    map.add(i);
  }
  final String hay = sb.toString();
  if (hay.isEmpty) return null;
  int hintNorm = 0;
  for (int i = 0; i < hintOffset && i < full.length; i++) {
    if (!ws.hasMatch(full[i])) hintNorm++;
  }
  int from = 0;
  int? best;
  int bestDist = 1 << 30;
  while (true) {
    final int idx = hay.indexOf(want, from);
    if (idx < 0) break;
    final int d = (idx - hintNorm).abs();
    if (d < bestDist) {
      bestDist = d;
      best = idx;
    }
    if (d == 0) break;
    from = idx + 1;
  }
  if (best == null) return null;
  return (start: map[best], end: map[best + want.length - 1] + 1);
}

/// 与 host 的 _pdfRectsFromPageText 同口径：按 pdfrx fragments 分组成行矩形，
/// 坐标从「左下原点、y 向上」翻到纸张坐标（左上原点、y 向下）。
List<Rect> pdfRectsForCharRange(
  PdfPageText pt,
  int a,
  int bInclusive,
  double pageHeight,
) {
  final int n = pt.charRects.length;
  if (n == 0) return const <Rect>[];
  final int lo = a.clamp(0, n - 1);
  final int hi = bInclusive.clamp(lo, n - 1);
  int fragmentOf(int i) {
    for (int k = 0; k < pt.fragments.length; k++) {
      final PdfPageTextFragment f = pt.fragments[k];
      if (i >= f.index && i < f.index + f.length) return k;
    }
    return 0;
  }

  final List<Rect> out = <Rect>[];
  int? curFrag;
  Rect? line;
  for (int i = lo; i <= hi; i++) {
    final PdfRect r = pt.charRects[i];
    if (r.isEmpty) continue;
    final Rect box = Rect.fromLTRB(
      r.left,
      pageHeight - r.top,
      r.right,
      pageHeight - r.bottom,
    );
    final int frag = fragmentOf(i);
    if (line == null || frag != curFrag) {
      if (line != null) out.add(line);
      line = box;
      curFrag = frag;
    } else {
      line = line.expandToInclude(box);
    }
  }
  if (line != null) out.add(line);
  return out;
}

/// 用 [pt]（当前该页的文字几何）重算一段 PDF 摘录：
///  - 有 recorded text：按去空白文本匹配找回区间（换行/空格变了也能找）；
///  - 找不到原文字：返回 null（调用方保留旧矩形，不把摘录指到别的文字上）；
///  - 找不到端点或文字/矩形没变：返回原 [seg]（identical 便于上层判断无变化）。
PagedMarkSegment? projectPdfMarkSegment(
  PagedMarkSegment seg,
  PdfPageText pt,
  double pageHeight,
) {
  final PagedTextHit? from = seg.from;
  final PagedTextHit? to = seg.to;
  if (from == null || to == null) return null;
  if (from.page != seg.page || to.page != seg.page) return null;
  final int oldA = from.charOffset;
  final int oldB = to.charOffset;
  if (oldA < 0 || oldB <= oldA) return null;
  final String full = pt.fullText;
  if (full.isEmpty || pt.charRects.isEmpty) return null;
  int a = oldA;
  int b = oldB;
  final String recorded = (seg.text ?? '').trim();
  if (recorded.isNotEmpty) {
    final ({int start, int end})? found = findPdfTextRange(pt, recorded, oldA);
    if (found == null) return null;
    a = found.start;
    b = found.end;
  } else if (b > full.length) {
    b = full.length;
  }
  if (a < 0 || b <= a || b > full.length) return null;
  final List<Rect> rects = pdfRectsForCharRange(pt, a, b - 1, pageHeight);
  if (rects.isEmpty) return null;
  bool sameRects = rects.length == seg.rects.length;
  if (sameRects) {
    for (int i = 0; i < rects.length; i++) {
      if (rects[i] != seg.rects[i]) {
        sameRects = false;
        break;
      }
    }
  }
  if (a == oldA && b == oldB && sameRects) return seg;
  return PagedMarkSegment(
    page: seg.page,
    rects: rects,
    text: seg.text,
    from: PagedTextHit(
      page: from.page,
      itemIndex: from.itemIndex,
      charOffset: a,
    ),
    to: PagedTextHit(page: to.page, itemIndex: to.itemIndex, charOffset: b),
  );
}
