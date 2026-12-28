// ocr/span_split.dart
// 把「det 把同一 y 上被空白隔开的两段文字并成一个框」在识别阶段拆回两个框。
//
// 背景（实测，假书 F8 图文混排 4 页）：det（DB）的概率图会把「图片环绕的窄行」
// 与它右侧同 y 的「图注」连成一条连通域，于是 recognize() 只拿到 1 个框、rec 一次
// 把两段文字直接拼成一个字符串，文字层随后把它写成 1 个对象（提取时图注与正文粘连）。
//
// 判据（三关同时满足才切，宁可漏切不可误切）：
//   1. 形貌：框内存在一条**内部**竖直空白带（两侧都有墨迹），宽度 ≥ 0.15 个平均字宽；
//      空白带两侧的墨迹各占框宽 ≥ 25%（排除「行尾带页码/脚注号」这类尾随小块）。
//   2. 字号台阶：左半墨迹高 ≥ 1.08 × 右半墨迹高（同一行内的普通空格两侧字号相同，
//      实测假书普通行 21~25px 的行内空格两侧墨迹高差为 0）。
//   3. 版式证据（页级）：这条空白带必须落在**该页其它 det 框的列边缘族**里
//      （≥ 6 个框的左/右边缘落在空白带 ± 容差内），即切分点确实是一条栏边界，
//      而不是行内某处偶然的宽空隙。真书（book1/book3/book_rapid，50 988 个 span）
//      的误触发全部由这一关挡掉：真实行内空隙的切点不会与其它行的栏边缘重合。
//
// 本文件还负责**词间空格补全**（见 insertMissedSpaces）：rec 的 CTC 解码只在
// 空格是 argmax 的地方吐空格，漏掉的词边界复制出来就是 "politicalgeography"。
//
// 识别完之后还有一道**文本校验**（在 onnx_ocr.dart 里做）：两半各自 rec 出来的
// 文本必须都非空、字距（墨迹宽/字数）接近、右半以中文为主、两半字数之和与整框
// 字数相差不大，否则放弃切分，保持原框。
library;

import 'dart:typed_data';

import 'rgb_image.dart';

/// 页内列边缘索引：同一页所有 det 框（封顶空间）的左、右边缘。
class ColumnEdgeIndex {
  final Float64List lefts;
  final Float64List rights;

  ColumnEdgeIndex(this.lefts, this.rights);

  factory ColumnEdgeIndex.of(List<List<double>> bboxes) {
    final l = Float64List(bboxes.length);
    final r = Float64List(bboxes.length);
    for (var i = 0; i < bboxes.length; i++) {
      l[i] = bboxes[i][0];
      r[i] = bboxes[i][2];
    }
    return ColumnEdgeIndex(l, r);
  }

  /// 左/右边缘落在 [from - tol, to + tol] 的框数（[skip] 为候选框自身下标）。
  int countInBand(double from, double to, double tol, int skip) {
    final lo = from - tol;
    final hi = to + tol;
    var n = 0;
    for (var i = 0; i < lefts.length; i++) {
      if (i == skip) continue;
      final l = lefts[i];
      final r = rights[i];
      if ((l >= lo && l <= hi) || (r >= lo && r <= hi)) n++;
    }
    return n;
  }
}

/// 切分判据常量（集中在此，便于测试与调参）。
class SpanSplitRules {
  /// 少于这么多字的框不切（两侧都要能装下实质文字）。
  static const int minChars = 8;

  /// 空白带最小宽度（相对平均字宽）。
  static const double minGapFracOfChar = 0.15;

  /// 空白带最小宽度（像素，防止 1~2px 的字符间隙被当成空白带）。
  static const double minGapPx = 2.0;

  /// 空白带两侧墨迹各占框宽的最小比例。
  static const double minSideFrac = 0.25;

  /// 左半墨迹高 / 右半墨迹高 的下限。
  static const double minHeightRatio = 1.08;

  /// 列边缘族的最小框数。
  static const int minEdgeFamily = 6;

  /// 列边缘容差 = max(minEdgeTolPx, edgeTolFracOfHeight × 框高)。
  static const double minEdgeTolPx = 4.0;
  static const double edgeTolFracOfHeight = 0.35;

  /// 灰度阈值（Otsu）上限保护：全白或几乎全白的框直接放弃。
  static const int minInkColumns = 4;

  // ---------- 跨栏路（英文双栏页：同一 y 上左栏行尾 + 右栏行首被并框）----------
  //
  // 这一路不要求字号台阶（两栏字号相同），改用「页级栏间空隙」+「框内空白带
  // 覆盖该空隙」+「两半墨迹高接近」三条。实战口径见 span_split.dart 顶部注释。

  /// 两半墨迹高之比必须落在这个区间（同字号）。
  static const double crossMinHeightRatio = 0.70;
  static const double crossMaxHeightRatio = 1.43;

  /// 栏间空隙边缘族的聚类容差（像素）：det 框边缘抖动实测 ≤ 5px。
  static const double gutterEdgeTolPx = 6.0;

  /// 栏间空隙两端各至少要多少个框的边缘支撑。
  static const int minGutterFamily = 3;

  /// 栏间空隙宽度的下限（像素）与上限（占内容宽比例）——超出范围的多半是
  /// 「页面左右页边距」而不是栏距。
  static const double minGutterWidthPx = 8.0;
  static const double maxGutterWidthFracOfContent = 0.12;

  /// 框内空白带「覆盖」栏间空隙的容差（像素）。
  static const double gutterCoverTolPx = 4.0;
}

/// 一次成功切分的描述（列号/行号都在 crop 像素坐标里）。
class SpanCut {
  /// 切分列（空白带中线）；左半为 [0, cut)，右半为 [cut, width)。
  final int cut;

  /// 空白带左右边界。
  final int gapStart;
  final int gapEnd;

  /// 两半各自的墨迹上下行（含端点）——两个 span 的 bbox 高度与基线因此不同，
  /// 文字层才会给出各自的字号（图注比正文小一号，实测 F8 差 5px = 1.8pt）。
  final int leftTop, leftBot, rightTop, rightBot;

  /// 整框墨迹的左右边缘——两个 span 的 bbox 用各自的墨迹范围，
  /// 两个文字对象之间于是留出真实的空白（否则文字层把整行拉到框宽，
  /// 两个对象首尾相接，部分阅读器提取时又并回一行）。
  final int inkLeft, inkRight;

  /// 是否由「跨栏路」切出（同字号双栏）。onnx_ocr 据此选文本校验口径。
  final bool crossColumn;

  const SpanCut(this.cut, this.gapStart, this.gapEnd, this.leftTop, this.leftBot,
      this.rightTop, this.rightBot, this.inkLeft, this.inkRight,
      {this.crossColumn = false});
}

/// 页级栏间空隙表：由该页所有 det 框的左右边缘族给出。
///
/// 一条栏间空隙 = 「一批框的右边缘都落在 x=starts[i]」+「另一批框的左边缘都落在
/// x=ends[i]」。这种双边缘族同时出现的结构只可能来自真实的栏线（或表格列线），
/// 单栏页面行尾参差只会在右边缘一侧形成族。
class PageGutters {
  /// 空隙左沿（左栏框的右边缘族位置，页内像素）。
  final Float64List starts;

  /// 空隙右沿（右栏框的左边缘族位置，页内像素）。
  final Float64List ends;

  /// 两端各自的支撑框数里较小的那个。
  final Int32List support;

  int get count => starts.length;

  PageGutters(this.starts, this.ends, this.support);

  /// 从该页所有 det 框的 bbox（[minX, minY, maxX, maxY]）里提出栏间空隙。
  ///
  /// [tol] 聚类容差；[minSupport] 两端各自至少需要的框数。空隙宽度限制在
  /// [SpanSplitRules.minGutterWidthPx] 到 「内容宽 × maxGutterWidthFracOfContent」。
  factory PageGutters.of(List<List<double>> bboxes,
      {double tol = SpanSplitRules.gutterEdgeTolPx,
      int minSupport = SpanSplitRules.minGutterFamily}) {
    if (bboxes.isEmpty) {
      return PageGutters(Float64List(0), Float64List(0), Int32List(0));
    }
    var contentMinX = double.infinity;
    var contentMaxX = -double.infinity;
    final lefts = Float64List(bboxes.length);
    final rights = Float64List(bboxes.length);
    for (var i = 0; i < bboxes.length; i++) {
      final b = bboxes[i];
      lefts[i] = b[0];
      rights[i] = b[2];
      if (b[0] < contentMinX) contentMinX = b[0];
      if (b[2] > contentMaxX) contentMaxX = b[2];
    }
    final contentW = contentMaxX - contentMinX;
    final maxGap = SpanSplitRules.maxGutterWidthFracOfContent * contentW;
    final rCl = _clusters(rights, tol);
    final lCl = _clusters(lefts, tol);
    final gs = <double>[];
    final ge = <double>[];
    final sp = <int>[];
    for (final rc in rCl) {
      if (rc.$2 < minSupport) continue;
      for (final lc in lCl) {
        if (lc.$2 < minSupport) continue;
        final gapW = lc.$1 - rc.$1;
        if (gapW < SpanSplitRules.minGutterWidthPx || gapW > maxGap) continue;
        gs.add(rc.$1);
        ge.add(lc.$1);
        sp.add(rc.$2 < lc.$2 ? rc.$2 : lc.$2);
      }
    }
    return PageGutters(Float64List.fromList(gs), Float64List.fromList(ge),
        Int32List.fromList(sp));
  }

  /// 该框是否「压在」某条栏间空隙上（与空隙区间有交叠）。
  ///
  /// 只有这种框会遮住栏间空隙——墨迹收紧（排序用）只对它做，其他框的排序矩形
  /// 保持 det 原样，避免无谓地改动已调好的既有版式（地狱书 25 页实测：只对
  /// 压住空隙的框收紧时，coljump 31 → 31 不变）。
  bool overlapsAny(double x0, double x1) {
    for (var i = 0; i < count; i++) {
      final lo = starts[i] > x0 ? starts[i] : x0;
      final hi = ends[i] < x1 ? ends[i] : x1;
      if (hi - lo > 0) return true;
    }
    return false;
  }

  /// 把边缘坐标聚成族：相邻差值不大于 2×[tol] 的归为一族，位置取均值。
  static List<(double, int)> _clusters(Float64List values, double tol) {
    final v = Float64List.fromList(values)..sort();
    final out = <(double, int)>[];
    var i = 0;
    while (i < v.length) {
      var j = i;
      var sum = 0.0;
      while (j + 1 < v.length && v[j + 1] - v[i] <= 2 * tol) {
        sum += v[j];
        j++;
      }
      sum += v[j];
      out.add((sum / (j - i + 1), j - i + 1));
      i = j + 1;
    }
    return out;
  }
}

/// 一次探测的结果：框内墨迹的水平范围 + （可能的）切分方案。
///
/// [inkFirst]/[inkLast] 是 crop 列号（半开区间 [[inkFirst], [inkLast])）。det 框
/// 常带几像素到几十像素的空白边距；框跨住栏间空隙时这些边距会把真实空隙挤窄，
/// 让 XY-Cut 看不见它，所以排序阶段改用墨迹范围（见 onnx_ocr 的 orderBbox）。
class SpanSplitProbe {
  final int inkFirst;
  final int inkLast;
  final SpanCut? cut;
  const SpanSplitProbe(this.inkFirst, this.inkLast, this.cut);
}

/// 探测一个 det 框：算框内墨迹范围，并按两条路（字号台阶 / 跨栏）找切分方案。
///
/// 任何一关不过都返回 probe（cut 为 null），只有「整框近乎全白」才返回 null。
SpanSplitProbe? probeBox(
  RgbImage crop, {
  required int textLength,
  required double boxMinX,
  ColumnEdgeIndex? edges,
  int skipIndex = -1,
  PageGutters? gutters,
  bool latinText = true,
}) {
  final w = crop.width;
  final h = crop.height;
  if (w < 8 || h < 6) return null;

  final prof = _ColumnProfile.of(crop);
  if (prof == null) return null;
  final ink = prof.ink;

  var firstInk = -1;
  var lastInk = -1;
  for (var x = 0; x < w; x++) {
    if (ink[x] > 0) {
      if (firstInk < 0) firstInk = x;
      lastInk = x;
    }
  }
  if (firstInk < 0 || lastInk <= firstInk) return null;

  final gaps = _internalGaps(ink, firstInk, lastInk);
  if (lastInk - firstInk + 1 < SpanSplitRules.minInkColumns) {
    return SpanSplitProbe(firstInk, lastInk + 1, null);
  }
  final cut =
      _cutFromHeightStep(prof, gaps, w, h, textLength, boxMinX, edges, skipIndex) ??
          _cutFromGutter(prof, gaps, w, h, firstInk, lastInk, textLength,
              boxMinX, gutters, latinText);
  return SpanSplitProbe(firstInk, lastInk + 1, cut);
}

/// 在 [crop]（det 框的裁剪图）上找切分列；找不到返回 null。
///
/// [textLength] 是整框 rec 出来的字数（用于估平均字宽），[boxMinX] 是 crop 左边缘
/// 在封顶空间里的 x（把 crop 列号换算成页内坐标），[edges] 是页内其它框的列边缘，
/// [skipIndex] 是 [edges] 里本框自身的下标，[gutters] 给出页级栏间空隙（跨栏路）。
SpanCut? findSpanCut(
  RgbImage crop, {
  required int textLength,
  required double boxMinX,
  required ColumnEdgeIndex edges,
  int skipIndex = -1,
  PageGutters? gutters,
}) {
  if (textLength < SpanSplitRules.minChars) return null;
  return probeBox(crop,
          textLength: textLength,
          boxMinX: boxMinX,
          edges: edges,
          skipIndex: skipIndex,
          gutters: gutters)
      ?.cut;
}

/// 框内**内部**竖直空白带（两侧都有墨迹），按宽度从大到小。
List<List<int>> _internalGaps(Int32List ink, int firstInk, int lastInk) {
  final gaps = <List<int>>[];
  var i = firstInk;
  while (i <= lastInk) {
    if (ink[i] == 0) {
      var j = i;
      while (j <= lastInk && ink[j] == 0) {
        j++;
      }
      if (i > firstInk && j <= lastInk) gaps.add(<int>[i, j]);
      i = j;
    } else {
      i++;
    }
  }
  gaps.sort((a, b) => (b[1] - b[0]).compareTo(a[1] - a[0]));
  return gaps;
}

/// 路 1：字号台阶（图注比正文小一号）+ 页级列边缘族。判据见文件头第 1~3 关。
SpanCut? _cutFromHeightStep(
  _ColumnProfile prof,
  List<List<int>> gaps,
  int w,
  int h,
  int textLength,
  double boxMinX,
  ColumnEdgeIndex? edges,
  int skipIndex,
) {
  if (edges == null) return null;
  if (textLength < SpanSplitRules.minChars) return null;
  if (gaps.isEmpty) return null;
  final ink = prof.ink;
  var firstInk = -1;
  var lastInk = -1;
  for (var x = 0; x < w; x++) {
    if (ink[x] > 0) {
      if (firstInk < 0) firstInk = x;
      lastInk = x;
    }
  }
  final avgCharW = w / textLength;
  final minGap =
      SpanSplitRules.minGapPx < SpanSplitRules.minGapFracOfChar * avgCharW
          ? SpanSplitRules.minGapFracOfChar * avgCharW
          : SpanSplitRules.minGapPx;
  final minSide = SpanSplitRules.minSideFrac * w;
  final tol =
      SpanSplitRules.minEdgeTolPx > SpanSplitRules.edgeTolFracOfHeight * h
          ? SpanSplitRules.minEdgeTolPx
          : SpanSplitRules.edgeTolFracOfHeight * h;
  for (final g in gaps) {
    final gs = g[0];
    final ge = g[1];
    if ((ge - gs) < minGap) continue;
    if ((gs - firstInk) < minSide) continue;
    if ((lastInk - ge) < minSide) continue;
    final hLeft = prof.sideHeight(firstInk, gs);
    final hRight = prof.sideHeight(ge, lastInk + 1);
    if (hLeft <= 0 || hRight <= 0) continue;
    if (hLeft < SpanSplitRules.minHeightRatio * hRight) continue;
    final family = edges.countInBand(boxMinX + gs, boxMinX + ge, tol, skipIndex);
    if (family < SpanSplitRules.minEdgeFamily) continue;
    return SpanCut(gs + (ge - gs) ~/ 2, gs, ge, prof.sideTop(firstInk, gs),
        prof.sideBot(firstInk, gs), prof.sideTop(ge, lastInk + 1),
        prof.sideBot(ge, lastInk + 1), firstInk, lastInk + 1);
  }
  return null;
}

/// 路 2：跨栏并框（同字号双栏）。判据见文件头第 1'~3' 关。
SpanCut? _cutFromGutter(
  _ColumnProfile prof,
  List<List<int>> gaps,
  int w,
  int h,
  int firstInk,
  int lastInk,
  int textLength,
  double boxMinX,
  PageGutters? gutters,
  bool latinText,
) {
  if (gutters == null || gutters.count == 0) return null;
  // 只在拉丁文本上用这一路：中文是等宽网格排版，全角标点（，。：）本身就带大片
  // 空白，与栏间空隙无法区分。中文双栏并框仍走「字号台阶」那一路（保守不切）。
  if (!latinText) return null;
  if (textLength < SpanSplitRules.minChars) return null;
  if (gaps.isEmpty) return null;
  final minSide = SpanSplitRules.minSideFrac * w;
  final coverTol = SpanSplitRules.gutterCoverTolPx;
  for (var gi = 0; gi < gutters.count; gi++) {
    if (gutters.support[gi] < SpanSplitRules.minGutterFamily) continue;
    final gStart = gutters.starts[gi];
    final gEnd = gutters.ends[gi];
    // 框必须真的跨过这条空隙：空隙两端都落在框内，且两侧各留出实质宽度。
    if (gStart < boxMinX + minSide) continue;
    if (gEnd > boxMinX + w - minSide) continue;
    // 从宽到窄试空白带：必须**覆盖**整条空隙（只重叠不够——词间空格常贴着空隙）。
    for (final g in gaps) {
      final gs = g[0];
      final ge = g[1];
      if (boxMinX + gs > gStart + coverTol) continue;
      if (boxMinX + ge < gEnd - coverTol) continue;
      if ((gs - firstInk) < minSide) continue;
      if ((lastInk - ge) < minSide) continue;
      final hLeft = prof.sideHeight(firstInk, gs);
      final hRight = prof.sideHeight(ge, lastInk + 1);
      if (hLeft <= 0 || hRight <= 0) continue;
      final ratio = hLeft / hRight;
      if (ratio < SpanSplitRules.crossMinHeightRatio) continue;
      if (ratio > SpanSplitRules.crossMaxHeightRatio) continue;
      return SpanCut(gs + (ge - gs) ~/ 2, gs, ge, prof.sideTop(firstInk, gs),
          prof.sideBot(firstInk, gs), prof.sideTop(ge, lastInk + 1),
          prof.sideBot(ge, lastInk + 1), firstInk, lastInk + 1,
          crossColumn: true);
    }
  }
  return null;
}

/// 逐列竖剖：墨迹像素数 + 每列墨迹的上下行（用于算某一侧的墨迹高）。
class _ColumnProfile {
  final Int32List ink;
  final Int32List top;
  final Int32List bot;

  _ColumnProfile(this.ink, this.top, this.bot);

  static _ColumnProfile? of(RgbImage crop) {
    final w = crop.width;
    final h = crop.height;
    final rgb = crop.rgb;
    final hist = Int32List(256);
    for (var i = 0, p = 0; i < w * h; i++, p += 3) {
      final v = (rgb[p] * 299 + rgb[p + 1] * 587 + rgb[p + 2] * 114) ~/ 1000;
      hist[v]++;
    }
    final t = _otsu(hist, w * h);
    if (t >= 250) return null; // 整框近乎全白
    final ink = Int32List(w);
    final top = Int32List(w)..fillRange(0, w, -1);
    final bot = Int32List(w);
    for (var y = 0; y < h; y++) {
      var p = y * w * 3;
      for (var x = 0; x < w; x++, p += 3) {
        final v = (rgb[p] * 299 + rgb[p + 1] * 587 + rgb[p + 2] * 114) ~/ 1000;
        if (v <= t) {
          ink[x]++;
          if (top[x] < 0) top[x] = y;
          bot[x] = y;
        }
      }
    }
    return _ColumnProfile(ink, top, bot);
  }

  /// [x0, x1) 这些列上墨迹的最上一行。无墨迹返回 -1。
  int sideTop(int x0, int x1) {
    var lo = -1;
    for (var x = x0; x < x1; x++) {
      if (ink[x] == 0) continue;
      if (lo < 0 || top[x] < lo) lo = top[x];
    }
    return lo;
  }

  /// [x0, x1) 这些列上墨迹的最下一行。无墨迹返回 -1。
  int sideBot(int x0, int x1) {
    var hi = -1;
    for (var x = x0; x < x1; x++) {
      if (ink[x] == 0) continue;
      if (bot[x] > hi) hi = bot[x];
    }
    return hi;
  }

  /// [x0, x1) 这些列上墨迹的竖直跨度（有墨迹的行数）。无墨迹返回 0。
  int sideHeight(int x0, int x1) {
    var lo = -1;
    var hi = -1;
    for (var x = x0; x < x1; x++) {
      if (ink[x] == 0) continue;
      final tp = top[x];
      final bt = bot[x];
      if (lo < 0 || tp < lo) lo = tp;
      if (bt > hi) hi = bt;
    }
    return lo < 0 ? 0 : hi - lo + 1;
  }
}

/// 最大类间方差阈值（Otsu）。扫描件正文常是浅灰（实测 book1 最暗 112），
/// 固定阈值 128 会把整行判成空白，所以必须自适应。
int _otsu(Int32List hist, int total) {
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0;
  var wB = 0;
  var best = 0;
  var bestVar = -1.0;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sum - sumB) / wF;
    final d = mB - mF;
    final v = wB * wF * d * d;
    if (v > bestVar) {
      bestVar = v;
      best = t;
    }
  }
  return best;
}

/// 词间空格补全的判据。
///
/// rec 的 CTC 解码只在**空格类别是 argmax** 的位置吐空格，而词边界的证据通常
/// 落在两个字的空白帧上（那里 argmax 是 blank，空格只是次优）。于是出现
/// "politicalgeography" 这种连写。这里用模型自己的空格概率补：两个相邻字之间的
/// 空白帧里只要有 p(space) ≥ [WordSpaceRules.thresh]，就补一个空格。
///
/// 判据值由英文教材 20 页对真值标定（见 .tmp/eng20 报告）：空格概率是模型已经
/// 学过的信号，比几何推断稳得多（几何按字宽变化，实测会把 "common" 切成 "com mon"）。
class WordSpaceRules {
  /// 空白帧里 p(space) 的下限。
  static const double thresh = 0.35;

  /// 拉丁字母/数字占这个比例以上的 span 才补空格。中文正文页必须逐位不变：
  /// 中英混排的行（中文占比高）一律不碰，只处理「本来就是拉丁文」的 span。
  static const double minLatinFrac = 0.6;
}

/// 用「空格类别概率」把 rec 漏掉的词边界空格补进 [text]。
///
/// [frames] 与 [text] 等长：[frames][k] 是第 k 个字符发射时所在的 CTC 帧号
/// （为 -1 表示无法定位）。[spaceProb] 是逐帧的 p(space)。
///
/// 安全边界：
///   * 只在「两个相邻的非空格字符」之间补，且只补一个；
///   * 模型已经吐了空格的位置不动（不重复、不删除）；
///   * 中文/日文没有词间空格：只在两端都是拉丁字母/数字时补
///     （中英混排时中文段永不被插入）。
String insertMissedSpaces(
  String text,
  List<int> frames,
  Float32List spaceProb, {
  double thresh = WordSpaceRules.thresh,
}) {
  final n = text.length;
  if (n < 2 || frames.length != n) return text;
  if (_latinFrac(text) < WordSpaceRules.minLatinFrac) return text;
  final sb = StringBuffer();
  var inserted = 0;
  for (var i = 0; i < n; i++) {
    sb.writeCharCode(text.codeUnitAt(i));
    if (i + 1 >= n) break;
    if (text.codeUnitAt(i) == 0x20 || text.codeUnitAt(i + 1) == 0x20) continue;
    if (!_isLatin(text.codeUnitAt(i)) || !_isLatin(text.codeUnitAt(i + 1))) {
      continue;
    }
    final a = frames[i];
    final b = frames[i + 1];
    if (a < 0 || b <= a + 1) continue;
    var mx = 0.0;
    for (var s = a + 1; s < b && s < spaceProb.length; s++) {
      final p = spaceProb[s];
      if (p > mx) mx = p;
    }
    if (mx < thresh) continue;
    sb.write(' ');
    inserted++;
  }
  return inserted == 0 ? text : sb.toString();
}

/// 拉丁字母/数字的占比。
double _latinFrac(String text) {
  if (text.isEmpty) return 0.0;
  var n = 0;
  for (final c in text.codeUnits) {
    if (_isLatin(c)) n++;
  }
  return n / text.length;
}

bool _isLatin(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39);