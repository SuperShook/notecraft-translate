// 印刷页码 → PDF 物理页 的映射表。
//
// 目录页里给的是**书上印的页码**，书签要跳的是 **1-based PDF 物理页**，两者差
// 一个偏移（前面有多少页前置页）。有的书这个偏移还会分段变化（章首不印页码、
// 附录/索引重新起页），所以不能只存一个数，要存「段内偏移恒定」的区间表。
//
// 对应 Python 侧 toc_forge_page_map.py：
//   build_arabic_page_map -> buildPageMapFromSpans
//   map_arabic_page       -> mapPrintedToPdf
//   get_number_box_pages  -> _selectPairs 里的奇偶分组过滤
// 关键差别：那边是逐页渲染 + 裁剪页码区再 OCR（很贵，所以先算众数偏移、再抽样
// 验证、不行才全扫）。我们已经有全部页的 spans，找页码是免费的，所以直接一次
// 算到分段表，跳过 compute_page_offset 的众数快路径与 detect_segmented_offset。
//
// 三个容易写错的地方：
//   * 页码必须落在页面「下部/上部」窄带里，且**整块都是数字**；正文里的数字
//     （公式、图号、脚注）不算页码。例外是窄带里那种「页码与 running head 粘在
//     同一块、两侧带装饰符」的形态，见 _parseDecoratedFolio（源码没有这条）。
//   * 页码在奇偶页上左右镜像，一致性过滤必须按**页号奇偶分组**各取中位数；混成
//     一组时左右两簇会互相把对方当中离群点。
//   * 单页段是误读，直接丢；落在段间空隙的印刷页取**较近的段端**推算（书可能
//     跳号，例如章首页不印页码）。

import 'dart:math' as math;

import 'toc_sequence.dart';

/// 一个连续段：段内 pdf = pdfStart + (printed - printedStart)。
///
/// [pdfStart] 是 1-based 物理页，[printedStart] / [printedEnd] 是书上印的页码。
class PageSegment {
  /// 建一段。
  const PageSegment({
    required this.printedStart,
    required this.pdfStart,
    required this.printedEnd,
  });

  /// 段内第一个印刷页。
  final int printedStart;

  /// [printedStart] 对应的 1-based 物理页。
  final int pdfStart;

  /// 段内最后一个印刷页（含）。
  final int printedEnd;

  /// 段内印刷页数。
  int get length => printedEnd - printedStart + 1;

  /// 段内恒定偏移：pdf - printed。
  int get offset => pdfStart - printedStart;

  /// 印刷页落在本段内时返回物理页，否则 null。
  int? pdfFor(int printedPage) {
    if (printedPage < printedStart || printedPage > printedEnd) {
      return null;
    }
    return pdfStart + (printedPage - printedStart);
  }

  @override
  String toString() =>
      'PageSegment(printed ' +
      printedStart.toString() +
      '..' +
      printedEnd.toString() +
      ' -> pdf ' +
      pdfStart.toString() +
      '..' +
      (pdfStart + length - 1).toString() +
      ', offset ' +
      (offset >= 0 ? '+' : '') +
      offset.toString() +
      ')';

  @override
  bool operator ==(Object other) =>
      other is PageSegment &&
      other.printedStart == printedStart &&
      other.pdfStart == pdfStart &&
      other.printedEnd == printedEnd;

  @override
  int get hashCode => Object.hash(printedStart, pdfStart, printedEnd);
}

/// 页码候选所在的窄带：页面下部（y1 >= maxY * 0.93）。
const double _bottomBandFactor = 0.93;

/// 页码在页顶时的窄带：y1 <= 页面高度 * 0.15。
///
/// 页顶页码不贴在文字块的最上沿，而是在**页眉行**里（本书写在页面上 13% 处），
/// 而 [buildPageMapFromSpans] 用「spans 的最大 y1」当页高会把窄带压到 10% 以内，
/// 整行页眉（页码 + running head + 节号）都落不进带里 -> 顶页码全丢，只剩页脚的
/// 脚注/公式号噪声，段表全废。所以顶带改用**页面真实高度**（page dict 的
/// display.height_pt × dpi/72）；没有页面几何时回落到 maxY。0.15 覆盖页眉行
/// （实测 0.14）又不至于把正文首行（0.18）放进来。
const double _topBandFactor = 0.15;


/// 奇偶分组内 x 中心偏离中位数的容忍度（× 页宽）。
const double _centerXTolerance = 0.25;

/// 奇偶分组内 y 中心偏离中位数的容忍度（× 页高）。
///
/// 与 toc_forge 的 get_number_box_pages 一致：只为剔除极端离群点。
const double _centerYTolerance = 0.15;

/// [_densestXCenter] 的簇宽系数（× 页宽）。
///
/// 真页码在奇偶页上位置恒定，簇内散布只有几 px；噪声散在带中间。取 0.10
/// 既能圈住真页码那一簇，又会把散开的噪声切成多个小簇（实测英文教材：真
/// 页码簇 179 个、噪声簇最大 30 个）。
const double _clusterWidthFactor = 0.10;

/// [_dropOverlappedShortSegments] 的「相邻」门槛（页）。
///
/// 丢掉前置页那套编号时，长段（正文）必须紧跟在短段（前置页）之后 —— 两
/// 套编号印在相邻的几页上。书末索引/参考文献自己重新起印的编号也覆盖同一批
/// 印刷页，但它在几百页之后，不是前置页；那种情况下短段是正文（目录引用的
/// 就是它），绝不能丢。
const int _adjacencyPages = 25;

/// 印刷页码最多几位数字。
const int _maxPageDigits = 4;

/// 一个偏移至少要有几页独立印证，才配进段表。
///
/// 三页以下撑不起「全书页码已校验」的说法：宁可交空表，让调用方退到单点推算并
/// 如实降级（[PageMapConfidence.singlePageOffset]），也不要把一页的巧合说成全书。
const int _minSegmentSupport = 4;

/// 段表支持度门槛里随页数增长的那部分（× 参与表决的页数）。
///
/// 页数越多，噪声偏移的绝对票数越多；2% 让 1000 页的书要求 20 页印证，而
/// 200 页的书只要 4 页 —— 真偏移在实测书上都有 150 页以上的印证，噪声最大 4 页。
const double _segmentSupportFraction = 0.02;

/// 从 OCR spans 建页码映射。
///
/// [spansByPage] 每页一个元素，形如
/// {'spans': [{'text': '18', 'bbox_px': [x0, y0, x1, y1]}, ...]}。
/// 返回按 [PageSegment.printedStart] 升序的段列表；数据不足返回空表。
List<PageSegment> buildPageMapFromSpans(List<Object?> spansByPage) {
  if (spansByPage.isEmpty) {
    return <PageSegment>[];
  }
  final candidates = <_PageNumberCandidate>[];
  for (var i = 0; i < spansByPage.length; i++) {
    final spans = _readSpans(spansByPage[i]);
    if (spans.isEmpty) {
      continue;
    }
    candidates.addAll(_pageNumberCandidates(
      i + 1,
      spans,
      _pageHeightPx(spansByPage[i]),
    ));
  }

  final anchor = _folioAnchor(candidates);
  final pairs = _selectPairs(candidates, anchorX: anchor?.x, anchorY: anchor?.y);
  if (pairs.length < 2) {
    return <PageSegment>[];
  }

  // 按「偏移 = pdf - printed」聚簇，而不是「相邻两页偏移相等就在同一段」。
  //
  // 旧做法逐页推进，一页读错（页脚脚注、插图里的数字、页码粘连）就切断一段，
  // 结果真段被切成一堆 2–3 页的碎片；碎片里挑出来的反而是噪声拼成的假段
  // （实测 C陷阱与缺陷：8 段全是垃圾，真偏移 +33 有 158 页印证却被切没了）。
  // 聚簇的支持度 = 「这本书有几页独立地印证同一个偏移」，与相邻关系无关，
  // 几百页的书里一个噪声偏移几乎不可能凑够支持度。
  final byOffset = <int, List<List<int>>>{};
  for (final pair in pairs) {
    byOffset.putIfAbsent(pair[0] - pair[1], () => <List<int>>[]).add(pair);
  }

  // 门槛随书的页数走（页数越多噪声读数越多），4 页是下限：三页以下撑不起
  // 「全书页码」的说法，这时宁可交空表让调用方退到单点推算并如实降级。
  final minSupport = math.max(
    _minSegmentSupport,
    (pairs.length * _segmentSupportFraction).round(),
  );

  final segments = <PageSegment>[];
  for (final cluster in byOffset.entries) {
    if (cluster.value.length < minSupport) {
      continue;
    }
    var minPdf = cluster.value.first[0];
    var maxPdf = minPdf;
    for (final pair in cluster.value) {
      if (pair[0] < minPdf) {
        minPdf = pair[0];
      }
      if (pair[0] > maxPdf) {
        maxPdf = pair[0];
      }
    }
    segments.add(
      PageSegment(
        printedStart: minPdf - cluster.key,
        pdfStart: minPdf,
        printedEnd: maxPdf - cluster.key,
      ),
    );
  }

  segments.sort((a, b) {
    final byPrinted = a.printedStart.compareTo(b.printedStart);
    return byPrinted != 0 ? byPrinted : a.pdfStart.compareTo(b.pdfStart);
  });
  return _dropOverlappedShortSegments(_dropNonMonotonic(segments));
}

/// 丢掉与前一版印刷页码顺序矛盾的段。
///
/// 印刷页递增，物理页必须跟着递增；反过来（印刷页更大、物理页更靠前）只可能是
/// 两个偏移撞在同一个印刷区间上的误读，留着会让 [mapPrintedToPdf] 取到更早的段。
List<PageSegment> _dropNonMonotonic(List<PageSegment> segments) {
  if (segments.length < 2) {
    return segments;
  }
  final kept = <PageSegment>[segments.first];
  for (final s in segments.skip(1)) {
    if (s.pdfStart < kept.last.pdfStart) {
      continue;
    }
    kept.add(s);
  }
  return kept;
}

/// 丢掉「被更长的段大面积覆盖」的短段。
///
/// 源码（toc_forge_page_map.py 的 build_arabic_page_map）没有这一步，是我们针对
/// 真书追加的合理性检查：一本书里可能同时存在**两套阿拉伯页码体系** ——
/// 《叙事的虚构性》（465 页）的「序言」自己在 pdf 7–9 上印 1/2/3，正文又从 1
/// 重新起印（pdf 14 = 印刷 2）。两套都真的印在纸面上，切出来就是两段，其中
/// 「印刷 2..3 -> +6」只有 2 页：
///
///   实测（.tmp/e2e_book3）：段表 = [+6 (印刷 2..3), +12 (印刷 2..438)]
///   -> 印刷页 1 落到 pdf 7（应该是 13），跳转 20/21 = 95.2%
///
/// 目录页引用的永远只有**正文那一套**页码，所以段表里只该留覆盖最广的那套；
/// 判据从严，两条同时成立才丢：
///   1. 短段有一半以上的印刷页被长段覆盖（同一批印刷页被两段各解释一次）；
///   2. 短段不到长段的一半长（不是"分段偏移"，只是边角上的另一套编号）。
/// 分段偏移（附录/索引重新起页那种）区间不重叠，不会被误伤。
List<PageSegment> _dropOverlappedShortSegments(List<PageSegment> segments) {
  if (segments.length < 2) {
    return segments;
  }
  final kept = <PageSegment>[];
  for (var i = 0; i < segments.length; i++) {
    final s = segments[i];
    var covered = false;
    for (var j = 0; j < segments.length; j++) {
      if (i == j) continue;
      final o = segments[j];
      if (o.length <= s.length || s.length * 2 > o.length) continue;
      // 长段必须紧跟在短段之后（前置页那套编号就印在正文前面几页）。书末的
      // 索引/参考文献自己重新起印的编号也覆盖同一批印刷页，但它在几百页之后，
      // 不是「前置页」——那种情况下短段是正文（目录引用的就是它），不能丢。
      if (o.pdfStart > s.pdfStart + s.length - 1 + _adjacencyPages) continue;
      final lo = math.max(s.printedStart, o.printedStart);
      final hi = math.min(s.printedEnd, o.printedEnd);
      if (hi < lo) continue;
      if ((hi - lo + 1) * 2 >= s.length) {
        covered = true;
        break;
      }
    }
    if (!covered) kept.add(s);
  }
  return kept;
}

/// 印刷页 → 1-based 物理页；无法映射返回 null。
///
/// 段内线性；落在段间空隙的印刷页取**较近的段端**推算（并列时取前端）。
/// 推出的物理页 < 1 也返回 null（这样的印刷页码不在这本书里）。
int? mapPrintedToPdf(List<PageSegment> segments, int printedPage) {
  if (segments.isEmpty) {
    return null;
  }
  PageSegment? prev;
  PageSegment? next;
  for (final s in segments) {
    if (s.printedStart <= printedPage) {
      prev = s;
    } else if (next == null) {
      next = s;
    }
  }
  int? mapped;
  if (prev != null && printedPage <= prev.printedEnd) {
    mapped = prev.pdfStart + (printedPage - prev.printedStart);
  } else if (prev != null && next != null) {
    final dPrev = printedPage - prev.printedEnd;
    final dNext = next.printedStart - printedPage;
    mapped = dNext < dPrev
        ? next.pdfStart - (next.printedStart - printedPage)
        : prev.pdfStart + (printedPage - prev.printedStart);
  } else if (prev != null) {
    mapped = prev.pdfStart + (printedPage - prev.printedStart);
  } else if (next != null) {
    mapped = next.pdfStart - (next.printedStart - printedPage);
  }
  if (mapped == null || mapped < 1) {
    return null;
  }
  return mapped;
}

/// 从逐页 spans 里取出每页的**页码候选**（1-based 物理页 -> 候选印刷页码）。
///
/// 文字层书不必渲染、不必 OCR：页脚页码本来就在 spans 里。这里是锚点标定在
/// 文字层那一路的读数来源 —— 与页脚窄带共用同一份页码解析（[_pageNumberCandidates]），
/// 所以「文字层读出来的页码」和「窄带 OCR 读出来的页码」是同一个口径。
///
/// 与 [folioReadings] 的差别：那个每页只留最靠边的一个读数（多数表决用），
/// 这个把候选全留下 —— 锚点页由 [resolveAnchorRead] 收敛成一个，散点页交给投票。
Map<int, List<int>> folioCandidateReadings(
  List<Object?> spansByPage, {
  int? pageCount,
  Set<int>? excludePages,
}) {
  final limit =
      pageCount == null ? spansByPage.length : math.min(pageCount, spansByPage.length);
  final out = <int, List<int>>{};
  for (var i = 0; i < limit; i++) {
    if (excludePages != null && excludePages.contains(i)) continue;
    final spans = _readSpans(spansByPage[i]);
    if (spans.isEmpty) continue;
    final candidates = _pageNumberCandidates(
      i + 1,
      spans,
      _pageHeightPx(spansByPage[i]),
    );
    if (candidates.isEmpty) continue;
    out[i + 1] = <int>[for (final c in candidates) c.printed];
  }
  return out;
}

/// 逐页的页码读数（物理页 + 印刷页码），是 [folioMajorityOffset] 与分段漂移
/// 检测共用的原始证据。
///
/// 每页最多一条（[_pageNumberCandidates] 只留最靠边的那块），读不到页码的页
/// 不出现在结果里 —— 空白页、章首页、只有整版图没有文字层的页天然缺席。
List<({int pdfPage, int printed})> folioReadings(
  List<Object?> spansByPage, {
  List<int>? excludePages,
}) {
  final exclude = excludePages == null ? const <int>{} : excludePages.toSet();
  final readings = <({int pdfPage, int printed})>[];
  for (var i = 0; i < spansByPage.length; i++) {
    if (exclude.contains(i)) continue;
    final page = spansByPage[i];
    final spans = _readSpans(page);
    if (spans.isEmpty) continue;
    final candidates = _pageNumberCandidates(i + 1, spans, _pageHeightPx(page));
    if (candidates.isEmpty) continue;
    readings.add((pdfPage: i + 1, printed: candidates.first.printed));
  }
  return readings;
}

/// 逐页读一个页脚/页眉页码（最靠边的那个），做多数表决得到恒定偏移。
///
/// 这是 [buildPageMapFromSpans] 建不出可用段表时的兜底。段表里的垃圾读数
/// （正文段落末尾的数字、脚注号、图表编号）会把奇偶中位数带偏 —— 实测 A11
/// 因此切出 12 段、全是 -1600 上下的负偏移垃圾；而「每页只留最靠边的一个
/// 读数 + 多数表决」直接给出正确的主导偏移（A11 = +14，A08 = +18）。
///
/// [excludePages] 用来排除目录页自身（目录页的页脚页码属于前言那套编号，
/// 混进多数表决会把正文偏移带偏）。
///
/// 返回 null 表示读不到任何可用页码。
({int offset, int count, int pdfPage, int printed})? folioMajorityOffset(
  List<Object?> spansByPage, {
  List<int>? excludePages,
}) {
  final exclude = excludePages == null ? const <int>{} : excludePages.toSet();
  final readings = <({int pdfPage, int printed})>[];
  for (var i = 0; i < spansByPage.length; i++) {
    if (exclude.contains(i)) continue;
    final page = spansByPage[i];
    if (page is! Map) continue;
    final spans = _readSpans(page);
    if (spans.isEmpty) continue;
    // _pageNumberCandidates 现在每页最多返回一个（最靠边的）候选。
    final candidates = _pageNumberCandidates(
      i + 1,
      spans,
      _pageHeightPx(page),
    );
    if (candidates.isEmpty) continue;
    readings.add((pdfPage: i + 1, printed: candidates.first.printed));
  }
  if (readings.isEmpty) return null;
  final counts = <int, int>{};
  final sample = <int, ({int pdfPage, int printed})>{};
  for (final r in readings) {
    final off = r.pdfPage - r.printed;
    counts[off] = (counts[off] ?? 0) + 1;
    sample.putIfAbsent(off, () => r);
  }
  var best = 0;
  var bestCount = -1;
  for (final e in counts.entries) {
    if (e.value > bestCount) {
      bestCount = e.value;
      best = e.key;
    }
  }
  final p = sample[best]!;
  return (offset: best, count: bestCount, pdfPage: p.pdfPage, printed: p.printed);
}

/// 跨页页脚采样标定的结论。
enum FolioStripStatus {
  /// 至少 minSupport 个采样页互相印证，段表可用。
  ok,

  /// 采样太少（或全都读不到页码），没有可用结论 —— 调用方应保持原行为。
  insufficient,

  /// 采样分成互不相容的几组，且削不成单调的 2-3 段：页码映射不可信。
  conflict,
}

/// 跨页页脚采样标定的结果。
class FolioStripCalibration {
  const FolioStripCalibration({
    required this.status,
    required this.segments,
    required this.samples,
    required this.support,
    required this.note,
  });

  /// 结论。
  final FolioStripStatus status;

  /// 拟合出的段表（[FolioStripStatus.ok] 时非空，按 printedStart 升序）。
  final List<PageSegment> segments;

  /// 原始读数（物理页 + 印刷页码），按物理页升序。
  final List<({int pdfPage, int printed})> samples;

  /// 被段表印证（偏移在 ±1 页内、物理页落在段内）的采样页数 = 票数。
  final int support;

  /// 人话结论（日志与报告用）。
  final String note;

  /// 主段偏移（pdf - printed）；没有段时为 null。
  int? get offset => segments.isEmpty ? null : segments.first.offset;

  @override
  String toString() => 'FolioStripCalibration(' + status.name + ', ' + note + ')';
}

class _Span {
  const _Span(this.text, this.x0, this.y0, this.x1, this.y1);

  final String text;
  final double x0;
  final double y0;
  final double x1;
  final double y1;

  double get centerX => (x0 + x1) / 2;

  double get centerY => (y0 + y1) / 2;
}

/// 某页上找到的一个页码候选。
class _PageNumberCandidate {
  const _PageNumberCandidate({
    required this.pdfPage,
    required this.printed,
    required this.span,
    required this.pageWidth,
    required this.pageHeight,
  });

  /// 1-based 物理页。
  final int pdfPage;

  /// 解析出的印刷页码。
  final int printed;

  final _Span span;
  final double pageWidth;
  final double pageHeight;
}

/// 读出某页的 [_Span] 列表，容忍残缺/异物元素。
List<_Span> _readSpans(Object? pageJson) {
  if (pageJson is! Map) {
    return const <_Span>[];
  }
  final raw = pageJson['spans'];
  if (raw is! List) {
    return const <_Span>[];
  }
  final spans = <_Span>[];
  for (final item in raw) {
    if (item is! Map) {
      continue;
    }
    final text = item['text'];
    final bbox = item['bbox_px'];
    if (text is! String || bbox is! List || bbox.length < 4) {
      continue;
    }
    final x0 = _asDouble(bbox[0]);
    final y0 = _asDouble(bbox[1]);
    final x1 = _asDouble(bbox[2]);
    final y1 = _asDouble(bbox[3]);
    if (x0 == null || y0 == null || x1 == null || y1 == null) {
      continue;
    }
    if (x1 < x0 || y1 < y0) {
      continue;
    }
    spans.add(_Span(text, x0, y0, x1, y1));
  }
  return spans;
}

double? _asDouble(Object? v) {
  if (v is num) {
    final d = v.toDouble();
    return d.isFinite ? d : null;
  }
  return null;
}

/// 页面高度（px）：优先用 page dict 的 display.height_pt（pt）× dpi/72；没有
/// 页面几何时返回 0，由调用方回落到 spans 的最大 y1。
///
/// 为什么需要：页顶页码在**页眉行**里（本书写在页面上部 13% 处），而 spans 的
/// 最大 y1 只是文字块的下沿（约页面高的 88%），用它当页高会把顶带压到 10% 以内，
/// 整行页眉（页码 + running head + 节号）都落不进带里 -> 顶页码全丢。
double _pageHeightPx(Object? pageJson) {
  if (pageJson is! Map) return 0;
  double? heightPt;
  final disp = pageJson['display'];
  if (disp is Map) heightPt = _asDouble(disp['height_pt']);
  if (heightPt == null || heightPt <= 0) {
    final mb = pageJson['media_box'];
    if (mb is List && mb.length >= 4) heightPt = _asDouble(mb[3]);
  }
  if (heightPt == null || heightPt <= 0) return 0;
  double? dpi;
  final src = pageJson['source'];
  if (src is Map) dpi = _asDouble(src['dpi']);
  final scale = (dpi != null && dpi > 0) ? dpi / 72.0 : 200.0 / 72.0;
  return heightPt * scale;
}

/// 找某页上的页码候选：先看下部窄带，下部没有再看上部（页码在顶部的书）。
///
/// 页宽/页高用该页 spans 的最大 x/y 估计——spans 只覆盖有字的区域，所以这是
/// 一个偏小的下界：正文排到很低（或本来就是满版图）的页，页码可能落不进窄带而
/// 漏检。漏检无害（只是少一个样本），误检才会带偏段表。
///
/// [topHeight] 是页面真实高度（px，见 [_pageHeightPx]）；<= 0 时回落到 maxY。
/// 顶带必须用页面高度而不是 maxY：页顶页码在页眉行里，maxY 只到文字块下沿，
/// 会把整行页眉漏掉（见 [_topBandFactor] 的注释）。
List<_PageNumberCandidate> _pageNumberCandidates(
  int pdfPage,
  List<_Span> spans,
  double topHeight,
) {
  var pageWidth = 0.0;
  var pageHeight = 0.0;
  for (final s in spans) {
    if (s.x1 > pageWidth) {
      pageWidth = s.x1;
    }
    if (s.y1 > pageHeight) {
      pageHeight = s.y1;
    }
  }
  if (pageWidth <= 0 || pageHeight <= 0) {
    return const <_PageNumberCandidate>[];
  }
  final topRef = topHeight > 0 ? topHeight : pageHeight;

  final bottom = <_PageNumberCandidate>[];
  final top = <_PageNumberCandidate>[];
  for (final s in spans) {
    // 先看「整块都是数字」；不是的话，只有落在上下窄带里才尝试从
    // 「页码与页眉文字粘连」的块里提取（如 '88 第四章 叙事的虚构性'）。
    // 正文里的数字不会被这一步带进来，因为窄带已经把它们排除了。
    final inBand = s.y1 >= pageHeight * _bottomBandFactor ||
        s.y1 <= topRef * _topBandFactor;
    // 窄带里的粘连块先按「装饰符夹住的页码」抠，抠不到才回落到「外侧 1..4 位数字」。
    // 前者的锚点（两侧装饰符）比页码在哪一侧更具体，误检更少。
    final printed = _parsePrintedNumber(s.text) ??
        (inBand
            ? (_parseDecoratedFolio(s.text) ??
                _parseFolioFromMixedText(s.text, pdfPage))
            : null);
    if (printed == null) {
      continue;
    }
    final c = _PageNumberCandidate(
      pdfPage: pdfPage,
      printed: printed,
      span: s,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );
    if (s.y1 >= pageHeight * _bottomBandFactor) {
      bottom.add(c);
    } else if (s.y1 <= topRef * _topBandFactor) {
      top.add(c);
    }
  }
  // 每页只留**最靠边**的一个候选：页码永远贴在纸边（下部最底 / 上部最外）。
  //
  // 为什么必须这样：窄带里常混进正文段落末尾的数字、脚注号、图表编号（实测
  // A08 的窄带里近一半是这类垃圾读数），它们与真页码混在一起会把
  // [_selectPairs] 的奇偶一致性过滤带偏，整本段表建不出来（A08 就是这样 0 段）。
  // 只留最靠边的一个之后，真页码（永远贴边）胜出，垃圾读数（在带中间）被丢掉。
  //
  // 先页脚后页眉：中文书的页码印在页脚（[bottom] 是真页码），英文教材印在页眉
  // （[top] 是真页码、[bottom] 是脚注噪声）。两种书都可能同时在两个带里各有一个
  // 候选，所以「谁先谁赢」会选错 —— 但 [_selectPairs] 的奇偶一致性过滤会按
  // 「哪一套在全书里位置恒定」把另一套剔掉，见 [_densestXCenter]。
  // 用「线性扫描取最值」而不是 sort：Dart 的 List.sort 不保证稳定，y1/x 相同的
  // 候选会每次选出不同的那个（实测 book_rapid 的段尾在 331/335 之间跳）。
  // 并列时取先出现的（与遍历顺序一致，可复现）。
  if (bottom.isNotEmpty) {
    var best = bottom.first;
    for (final c in bottom) {
      if (c.span.y1 > best.span.y1) {
        best = c;
      }
    }
    return <_PageNumberCandidate>[best];
  }
  if (top.isNotEmpty) {
    // 页顶的页码与 running head / 节号同处一行（y0 相同），「最靠上」会稳定地
    // 取到**行首**那个块：偶数页是页码（在左），奇数页却是节号（'1.1' 也在左）。
    // 页码在奇偶页上左右镜像（偶左奇右），所以按**奇偶取极边**：偶数页取最左、
    // 奇数页取最右，节号（总在另一侧）自然被排除。
    var best = top.first;
    for (final c in top) {
      final better = pdfPage.isOdd
          ? c.span.x1 > best.span.x1 // 奇数页：页码在最右
          : c.span.x0 < best.span.x0; // 偶数页：页码在最左
      if (better) {
        best = c;
      }
    }
    return <_PageNumberCandidate>[best];
  }
  return const <_PageNumberCandidate>[];
}

/// 装饰符夹住的页码：`·22·`、`- 20 •`、`…·283·`。
///
/// **源码 toc_forge 没有这条，是我们的改进。** 源码（以及本文件原来的实现）都
/// 假设页码是**一块独立的、整块是数字的**文本；《癌症的分子基础》（603 页）的
/// 页眉却把页码、装饰符和 running head 粘成一块：
///
///   `·22·癌症的分子基础（原书第三版）`
///   `Ⅲ分子病例和诊断·283·`   ← 283 是页码，Ⅲ 是部号（不许抓）
///   `- 20 • 癌症的分子基础`
///   `I 癌变和癌症遗传学 • 19・`
///
/// 「整块都是数字」对它们全部落空，[buildPageMapFromSpans] 于是返回 0 段 —— 63 条
/// 书签全落在印刷页上（跳转 9.5%）。用本正则取候选后建出 1 段 +18，跳转 98.4%。
///
/// 前后两个否断言保证抓到的是**完整的数字块**、不是点号数字的一半：前面不能紧邻
/// 数字或点号，后面不能再接数字（或「装饰符 + 数字」），所以 `·1.2·` 这种小节号
/// 不会被当成页码 1。
final RegExp _decoratedFolio = RegExp(
  r'(?<![\p{Nd}.．])[·•・．.\-—–_|]\s*(\p{Nd}{1,4})(?![\p{Nd}])\s*'
  r'[·•・．.\-—–_|](?![·•・．.\-—–_|]?\s*\p{Nd})',
  unicode: true,
);

/// 从上面那种粘连块里抠出页码；抠不到返回 null。
///
/// 取**第一个**匹配：装饰符页码在页眉里只出现一次，出现多个说明这一块不是页码区。
int? _parseDecoratedFolio(String text) {
  final t = _normalizeDigits(text);
  if (t.isEmpty) {
    return null;
  }
  for (final m in _decoratedFolio.allMatches(t)) {
    final value = int.tryParse(m.group(1)!);
    if (value != null && value > 0) {
      return value;
    }
  }
  return null;
}

/// 从「页码与页眉文字粘连」的块里提取页码。
///
/// 很多书的页眉是「第四章 叙事的虚构性 88」（recto/奇数页，页码在**右**）
/// 或「88 第四章 叙事的虚构性」（verso/偶数页，页码在**左**），
/// 整块不是纯数字，[parsePrintedNumber] 会直接拒绝，整本书因此算不出段表
/// （实测一本 465 页书就是这样：官方映射 0 段、跳转 0/21）。
///
/// 规则：按**奇偶**从**外侧**取 1～4 位数字。奇偶判断用 1-based 物理页号。
int? _parseFolioFromMixedText(String text, int pdfPage) {
  final t = _normalizeDigits(text).trim();
  if (t.isEmpty || t.length > 40) {
    return null;
  }
  final isOdd = pdfPage.isOdd;
  final m = isOdd
      ? RegExp(r'(\d{1,4})$').firstMatch(t) // 奇数页：页码在最右
      : RegExp(r'^(\d{1,4})').firstMatch(t); // 偶数页：页码在最左
  if (m == null) {
    return null;
  }
  final v = int.tryParse(m.group(1)!);
  if (v == null || v <= 0) {
    return null;
  }
  return v;
}

/// 整块都是数字才算页码：允许前后空白与全角数字，最多 4 位，值 > 0。
int? _parsePrintedNumber(String text) {
  final trimmed = _normalizeDigits(text).trim();
  if (trimmed.isEmpty || trimmed.length > _maxPageDigits) {
    return null;
  }
  for (final unit in trimmed.codeUnits) {
    if (unit < 0x30 || unit > 0x39) {
      return null;
    }
  }
  final value = int.tryParse(trimmed);
  if (value == null || value <= 0) {
    return null;
  }
  return value;
}

/// 全角数字转半角（中文 OCR 偶尔给 '１２'）。
String _normalizeDigits(String s) {
  final buf = StringBuffer();
  for (final rune in s.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      buf.writeCharCode(rune - 0xFF10 + 0x30);
    } else {
      buf.writeCharCode(rune);
    }
  }
  return buf.toString();
}

/// 奇偶分组一致性过滤 + 每页挑一个候选，返回按物理页升序的 [pdfPage, printed]。
///
/// 分组过滤照 get_number_box_pages：页码在奇偶页上左右镜像，组内取 x/y 中心
/// 中位数，偏离超过 0.25×页宽（或 0.15×页高）的候选丢掉。这一招能顺手剔掉
/// 「目录页底部那个数字其实是最后一条目录的页码」这类误检。
///
/// x 参考点用**最密的一簇**而不是整体中位数（[_densestXCenter]）：英文教材的
/// 页码在页眉、页脚还有一套脚注噪声，两组 x 中心分处两侧，整体中位数会落在
/// 两簇之间，两边都被 0.25×页宽的容差挡掉 -> 0 条通过。取最密簇的中位数后，
/// 真页码那一簇（位置恒定、簇内散布只有几 px）胜出，噪声簇被剔掉。
/// 页脚页码的「锚点」：真页码长在页面的哪个位置。
///
/// 先在全部候选里按偏移（pdf - printed）聚簇，取支持度最高那一簇当锚 —— 它同时
/// 说出两件事：哪个偏移是这本书的主偏移，以及主偏移的页码印在页面的哪一处。
/// 后面 [_selectPairs] 的位置过滤就以它为准，而不是以「全部候选的统计中心」为准：
/// 噪声读数散满整页，统计中心会被它们带到页中间去。
///
/// 每个奇偶页各算一份（页码在奇偶页上左右镜像）。某一奇偶的锚点票数太少时不给，
/// 让 [_selectPairs] 回落到本组统计。
({Map<int, double> x, Map<int, double> y})? _folioAnchor(
  List<_PageNumberCandidate> candidates,
) {
  final byOffset = <int, List<_PageNumberCandidate>>{};
  for (final c in candidates) {
    byOffset.putIfAbsent(c.pdfPage - c.printed, () => <_PageNumberCandidate>[])
        .add(c);
  }
  List<_PageNumberCandidate>? best;
  for (final group in byOffset.values) {
    if (best == null || group.length > best.length) {
      best = group;
    }
  }
  if (best == null || best.length < _minSegmentSupport) {
    return null;
  }
  final x = <int, double>{};
  final y = <int, double>{};
  for (final parity in const <int>[0, 1]) {
    final group = best.where((c) => c.pdfPage % 2 == parity).toList();
    if (group.length < 3) {
      continue;
    }
    x[parity] = _median(group.map((c) => c.span.centerX).toList());
    y[parity] = _median(group.map((c) => c.span.centerY).toList());
  }
  return x.isEmpty ? null : (x: x, y: y);
}

List<List<int>> _selectPairs(
  List<_PageNumberCandidate> candidates, {
  Map<int, double>? anchorX,
  Map<int, double>? anchorY,
}) {
  if (candidates.isEmpty) {
    return <List<int>>[];
  }
  final groups = <int, List<_PageNumberCandidate>>{};
  for (final c in candidates) {
    groups.putIfAbsent(c.pdfPage % 2, () => <_PageNumberCandidate>[]).add(c);
  }

  // 每页留下最靠近本组中心的候选（同一页可能有多个数字块）。
  //
  // 组中心默认由本组候选自己统计；调用方给了 [anchorX] / [anchorY] 时用锚点 ——
  // 锚点来自「支持度最高的那个偏移簇」，也就是真页码自己所在的位置。扫描书的
  // 页码位置会随扫描边框漂（实测一本 1114 页的扫描书 cx 从 136 散到 1957），
  // 用全组统计当中心等于让噪声投票决定真页码在哪，锚点才是稳的那个。
  final bestByPage = <int, ({_PageNumberCandidate candidate, double score})>{};
  for (final entry in groups.entries) {
    final items = entry.value;
    final refX = anchorX?[entry.key] ?? _densestXCenter(items);
    final medY = anchorY?[entry.key] ??
        _median(items.map((c) => c.span.centerY).toList());
    for (final c in items) {
      final dx = (c.span.centerX - refX).abs();
      final dy = (c.span.centerY - medY).abs();
      if (dx > c.pageWidth * _centerXTolerance ||
          dy > c.pageHeight * _centerYTolerance) {
        continue;
      }
      final score = dx + dy;
      final prev = bestByPage[c.pdfPage];
      if (prev == null || score < prev.score) {
        bestByPage[c.pdfPage] = (candidate: c, score: score);
      }
    }
  }

  final pages = bestByPage.keys.toList()..sort();
  return <List<int>>[
    for (final page in pages) <int>[page, bestByPage[page]!.candidate.printed],
  ];
}

/// 一组候选里「最密的 x 簇」的中心。
///
/// 页码在奇偶页上位置恒定，会在 x 轴上聚成一簇（簇内散布只有几 px）；页眉/页脚
/// 的噪声散在带中间，不会聚成同样大的簇。用滑动窗口找成员最多的一簇，取它的
/// 中点当一致性过滤的 x 参考点。窗口宽 = 页宽 × [_clusterWidthFactor]。
double _densestXCenter(List<_PageNumberCandidate> items) {
  final xs = items.map((c) => c.span.centerX).toList()..sort();
  final n = xs.length;
  if (n == 0) return 0;
  final pageW = _median(items.map((c) => c.pageWidth).toList());
  final width = pageW * _clusterWidthFactor;
  var bestStart = 0;
  var bestCount = 0;
  for (var i = 0; i < n; i++) {
    var count = 1;
    while (i + count < n && xs[i + count] - xs[i] <= width) {
      count++;
    }
    if (count > bestCount) {
      bestCount = count;
      bestStart = i;
    }
  }
  return (xs[bestStart] + xs[bestStart + bestCount - 1]) / 2;
}

/// 中位数（偶数个取中间两个的平均）。
double _median(List<double> values) {
  final sorted = values.toList()..sort();
  final n = sorted.length;
  if (n == 0) {
    return 0;
  }
  final mid = n ~/ 2;
  if (n.isOdd) {
    return sorted[mid];
  }
  return (sorted[mid - 1] + sorted[mid]) / 2;
}


/// 把界面里「27」或「27, -12」这样的输入解析成差值列表（逗号/中文逗号/空格分隔）。
/// 非整数段直接忽略；空输入返回空列表（= 不写页码）。
List<int> parsePageOffsetDeltas(String text) {
  final out = <int>[];
  for (final part in text.replaceAll('，', ',').split(',')) {
    final t = part.trim();
    if (t.isEmpty) continue;
    final v = int.tryParse(t);
    if (v != null) out.add(v);
  }
  return out;
}

/// 规则式「双页码/多页码体系」映射：按目录的**阅读顺序**给每条印刷页码配差值。
///
/// 规则只有一条：印刷页码在正常阅读里只增不减；一旦比前一条小，就认为页码体系
/// 重启（前言另起、多卷合订换卷、附录重新编号），切到用户给的下一个差值。差值
/// 用完后仍重启的条目继续用最后一个差值（clamp）。不探测、不投票、不训练。
///
/// [printedInOrder] 必须是「父先、深度优先」的目录顺序；书签树与内链展平共用同一
/// 条序列，两边算出来的目标页才必然一致。返回等长的 1-based PDF 物理页；null 表示
/// 这一条没有印刷页码。越界/丢弃由调用方处理。
///
/// 单差值时调用方走老路径（全书 printPage + delta），不进这里 —— 保证零回归。
List<int?> mapPrintedPagesByRuns(
  List<int?> printedInOrder,
  List<int> deltas,
) {
  if (deltas.isEmpty) {
    return List<int?>.filled(printedInOrder.length, null);
  }
  final mapped = <int?>[];
  var run = 0;
  int? prev;
  for (final pp in printedInOrder) {
    if (pp == null) {
      mapped.add(null);
      continue;
    }
    if (prev != null && pp < prev && run < deltas.length - 1) {
      run++;
    }
    mapped.add(pp + deltas[run]);
    prev = pp;
  }
  // 越界保护：若差值给错（比如符号反了），整段/整本书的页码都可能落到页书之外。
  // 宁可让调用方把越界条目丢掉，也不要写会跳错页的书签。
  final out = <int?>[];
  for (var i = 0; i < mapped.length; i++) {
    final int? v = mapped[i];
    if (v == null || v < 1) {
      out.add(null);
      continue;
    }
    out.add(v);
  }
  return out;
}

/// 多差值模式下把目录树按印刷页码排成可读顺序，然后再按「回落 = 换体系」分段。
///
/// 为什么非排不可：两栏目录按行主序读出来时左右栏天然交错（big_05 曾有 76 次
/// 回落），不排序会把这些交错全误判成页码体系重启。
///
/// 与单差值路径的 sortSiblingsByPage 有一处不同：那边从**最短**合法后缀试起，
/// 20 条「附录重新起编」只会在末尾留 3 条，其余被稳定排序揉进正文里；多差值
/// 必须把整段重启留在末尾，否则只有最后 3 条能拿到第二个差值。这里从最长后缀
/// 试起，判据同族（后缀非递减 + 首值明显小于前缀最大值 + 至少 3 条有页码）。
///
/// [copy] 由调用方提供：按同样的字段重建节点并返回新子树。返回值与输入等长、
/// 顺序可能不同、节点对象会被重建 —— 因此调用方必须用新的对象建映射表。
List<T> orderForMultiDelta<T>(
  List<T> items,
  int? Function(T) printPageOf,
  List<T> Function(T) childrenOf,
  T Function(T original, List<T> children) copy,
) {
  List<T> rebuild(List<T> src) {
    List<T> kidsOf(T it) => rebuild(childrenOf(it));
    if (src.length < 2) {
      return <T>[for (final T it in src) copy(it, kidsOf(it))];
    }
    final values = <int?>[for (final T it in src) printPageOf(it)];
    final numbered = <int>[
      for (var i = 0; i < values.length; i++)
        if (values[i] != null) i,
    ];
    // 尾部重启段在 numbered 里的起点；-1 = 没有合法重启段。
    var cut = -1;
    if (numbered.length >= 4) {
      for (var k = 1; k <= numbered.length - 3; k++) {
        var ok = true;
        for (var j = k + 1; j < numbered.length; j++) {
          if (values[numbered[j]]! < values[numbered[j - 1]]!) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
        var prefixMax = values[numbered[0]]!;
        for (var j = 1; j < k; j++) {
          final v = values[numbered[j]]!;
          if (v > prefixMax) prefixMax = v;
        }
        final margin = 10 < prefixMax ~/ 2 ? 10 : prefixMax ~/ 2;
        if (values[numbered[k]]! >= prefixMax - margin) continue;
        cut = k;
        break;
      }
    }
    final tailIdx = <int>{};
    if (cut >= 0) {
      for (var j = cut; j < numbered.length; j++) {
        tailIdx.add(numbered[j]);
      }
    }
    final head = <T>[
      for (var i = 0; i < src.length; i++)
        if (!tailIdx.contains(i)) src[i],
    ];
    final tail = <T>[
      for (var i = 0; i < src.length; i++)
        if (tailIdx.contains(i)) src[i],
    ];
    final sortedHead = sortSiblingsByPage<T>(head, printPageOf);
    return <T>[
      for (final T it in sortedHead) copy(it, kidsOf(it)),
      for (final T it in tail) copy(it, kidsOf(it)),
    ];
  }

  return rebuild(items);
}
