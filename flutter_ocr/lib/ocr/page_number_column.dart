// ocr/page_number_column.dart
//
// 把「右对齐的页码列」拉回它所属的那一行。
//
// 要解决的问题（实测，不是推断）：目录页排版是「标题 …… 页码」，XY-Cut 把页码列
// 当成独立的一栏，于是整列页码被排到所有标题之后。朗-戴尔药理学 p12 上，
// 「第10章胆碱能传递」在内容流里是第 230 个字，它这一行的页码「150」在第 654 个
// 字 —— 同一视觉行（y 只差 0.4pt）被拆开 424 个字。阅读器按「起止点最近的字符」
// 划选区，用户只想选一行，实际选中四百多字，看到的就是「一片蓝」。
//
// 判据只用两条，且都不依赖版面理解：
//   1. 短数字（1–4 位纯数字）；
//   2. **右对齐**：同一页上至少 3 个这样的短数字的右边缘聚在同一个 x 上（容差 6pt）。
// 第二条是关键：正文里以「1.」「2.」开头的行号是左对齐的，右边缘各不相同，凑不成
// 一列；而页码列天然右对齐。所以正文页一个都不会被动，只有目录/索引这类页会触发。
//
// 硬约束与 reading_order 相同：只改顺序，不动坐标、不动文本、不丢元素。
library;

/// 页码列的右边缘容差（pt/px 与输入同一口径）：出版社排版一般在 1pt 内对齐。
const double kPageNumberAlignTolerance = 6;

/// 一列至少要这么多条才算「页码列」，否则当噪声，不动。
const int kPageNumberMinColumn = 3;

/// 页码最多几位。目录页码超过 4 位的书不存在，放宽只会误吞正文里的数字。
const int kPageNumberMaxDigits = 4;

/// 「左邻」与页码之间的最大水平距离，占内容宽度的比例。
///
/// 这条是**跨栏护栏**，不是美观参数。目录页左右两栏的行处在同一水平线上，如果
/// 只要求「左邻在页码左边」，右栏的页码会去认左栏同一行的标题当 host（实测就是
/// 这个错：右栏第 29–31 章的页码 465/473/491 被拉到内容流第 70 个字的位置，于是
/// 从第 10 章拖到第 51 章时，第 29–31 章那几行「没有按顺序被选中」）。
/// 同一栏内「标题 …… 页码」的距离是 5–40pt（含点线），跨栏是 250pt 以上，0.30
/// 的内容宽（约 165pt）把它们分得很开。
const double kPageNumberMaxHostGapFrac = 0.30;

/// 把右对齐页码列里的每个数字，移到它同一行那个标题的后面。
///
/// [bbox] 取元素的包围盒 `[minX, minY, maxX, maxY]`，[text] 取元素文本。
/// 返回新列表（元素是原对象）；没有触发条件时原样返回同一批元素。
List<T> coherePageNumberColumns<T>(
  List<T> items, {
  required List<double> Function(T) bbox,
  required String Function(T) text,
  double alignTolerance = kPageNumberAlignTolerance,
  int minColumn = kPageNumberMinColumn,
  int maxDigits = kPageNumberMaxDigits,
  double maxHostGapFrac = kPageNumberMaxHostGapFrac,
}) {
  if (items.length < minColumn + 1) return List<T>.of(items);
  final n = items.length;
  final x0 = List<double>.filled(n, 0);
  final x1 = List<double>.filled(n, 0);
  final y0 = List<double>.filled(n, 0);
  final y1 = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final b = bbox(items[i]);
    x0[i] = b[0] < b[2] ? b[0] : b[2];
    x1[i] = b[0] < b[2] ? b[2] : b[0];
    y0[i] = b[1] < b[3] ? b[1] : b[3];
    y1[i] = b[1] < b[3] ? b[3] : b[1];
  }

  bool isPageNumber(int i) {
    final t = text(items[i]).trim();
    if (t.isEmpty || t.length > maxDigits) return false;
    for (final r in t.runes) {
      if (r < 0x30 || r > 0x39) return false;
    }
    return true;
  }

  final candidates = <int>[
    for (var i = 0; i < n; i++)
      if (isPageNumber(i)) i,
  ];
  if (candidates.length < minColumn) return List<T>.of(items);

  // 按右边缘聚簇：只有聚成「一列」的短数字才算页码。
  final sorted = candidates.toList()..sort((a, b) => x1[a].compareTo(x1[b]));
  final clusters = <List<int>>[];
  var current = <int>[sorted.first];
  for (var k = 1; k < sorted.length; k++) {
    final i = sorted[k];
    if (x1[i] - x1[current.last] <= alignTolerance) {
      current.add(i);
    } else {
      clusters.add(current);
      current = <int>[i];
    }
  }
  clusters.add(current);
  final inColumn = <int>{};
  for (final c in clusters) {
    if (c.length >= minColumn) inColumn.addAll(c);
  }
  if (inColumn.isEmpty) return List<T>.of(items);

  // 每个页码找同一行里最靠右的那个「左邻」；找不到就不动它。
  // 左邻必须在 [maxHostGap] 之内，否则就是隔壁那一栏（见常量注释）。
  var leftMost = x0[0], rightMost = x1[0];
  for (var i = 1; i < n; i++) {
    if (x0[i] < leftMost) leftMost = x0[i];
    if (x1[i] > rightMost) rightMost = x1[i];
  }
  final maxHostGap = (rightMost - leftMost) * maxHostGapFrac;
  final hostOf = <int, int>{};
  final guestsOf = <int, List<int>>{};
  for (final s in inColumn) {
    var best = -1;
    for (var i = 0; i < n; i++) {
      if (i == s || inColumn.contains(i)) continue;
      if (x1[i] > x0[s] + 0.5) continue;
      if (x0[s] - x1[i] > maxHostGap) continue;
      final overlap = (y1[i] < y1[s] ? y1[i] : y1[s]) -
          (y0[i] > y0[s] ? y0[i] : y0[s]);
      final minH = (y1[i] - y0[i]) < (y1[s] - y0[s])
          ? (y1[i] - y0[i])
          : (y1[s] - y0[s]);
      if (minH <= 0 || overlap < 0.5 * minH) continue;
      if (best < 0 || x1[i] > x1[best]) best = i;
    }
    if (best < 0) continue;
    hostOf[s] = best;
    (guestsOf[best] ??= <int>[]).add(s);
  }
  if (hostOf.isEmpty) return List<T>.of(items);

  final order = <int>[];
  final placed = <int>{};
  void place(int i) {
    if (!placed.add(i)) return;
    order.add(i);
  }

  for (var i = 0; i < n; i++) {
    if (hostOf.containsKey(i)) continue; // 页码由它的 host 负责输出
    place(i);
    final guests = guestsOf[i];
    if (guests == null) continue;
    guests.sort((a, b) {
      final byY = y0[a].compareTo(y0[b]);
      return byY != 0 ? byY : x0[a].compareTo(x0[b]);
    });
    for (final g in guests) {
      place(g);
    }
  }
  // 兜底：理论上不会有漏网的元素，但「绝不丢」这条比好看重要。
  for (var i = 0; i < n; i++) {
    place(i);
  }
  return <T>[for (final i in order) items[i]];
}
/// 双栏目录页的整页排序：居中页眉先出，然后左栏自上而下，再右栏自上而下。
///
/// 为什么必须在写层之前改顺序（实测）：这一页的「目 录」横在页面中上方，x 范围
/// 251–339 与右栏（303–555）重叠，XY-Cut 于是把它和右栏顶部那几行归成一「栏」，
/// 排到左栏中间去了。结果内容流是
///   第1篇 / 第1章 / 第2章 / 第3章 / **目 录** / **第29章 465** / **第30章** /
///   **第31章** / **第4篇** / 第4章 …
/// 用户从「第1篇」拖到「第4章」，中间就把右上角那四行一起选中了 —— 他看到的就是
/// 「上半部分顺序错乱、附带被选中」。
///
/// 栏边界不是猜的：两列页码各自右对齐成一列（x1 分别聚在 265 与 535），左栏右边界
/// 就是左列页码的 x1，两栏等宽是常见排版，于是右栏左边界 = 页面最右 x − 栏宽。
/// 跨在边界上的条目（居中页眉）单独先出，两边都不算。
///
/// 只在**已经判定是页码列页**（≥3 个右对齐短数字）时调用，正文页一页都不会进这里。
List<T> orderTwoColumnTocPage<T>(
  List<T> items, {
  required List<double> Function(T) bbox,
  required String Function(T) text,
  double alignTolerance = kPageNumberAlignTolerance,
  int minColumn = kPageNumberMinColumn,
  int maxDigits = kPageNumberMaxDigits,
}) {
  if (items.length < 6) return List<T>.of(items);
  final n = items.length;
  final bx0 = List<double>.filled(n, 0);
  final bx1 = List<double>.filled(n, 0);
  final by0 = List<double>.filled(n, 0);
  final by1 = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final b = bbox(items[i]);
    bx0[i] = b[0] < b[2] ? b[0] : b[2];
    bx1[i] = b[0] < b[2] ? b[2] : b[0];
    by0[i] = b[1] < b[3] ? b[1] : b[3];
    by1[i] = b[1] < b[3] ? b[3] : b[1];
  }
  double cy(int i) => (by0[i] + by1[i]) / 2;
  double ch(int i) => by1[i] - by0[i];

  final nums = <int>[];
  for (var i = 0; i < n; i++) {
    final t = text(items[i]).trim();
    if (t.isEmpty || t.length > maxDigits) continue;
    var digits = true;
    for (final r in t.runes) {
      if (r < 0x30 || r > 0x39) {
        digits = false;
        break;
      }
    }
    if (digits) nums.add(i);
  }
  if (nums.length < minColumn * 2) return List<T>.of(items);
  final clusters = _clusterByRightEdge(nums, bx1, alignTolerance)
      .where((c) => c.length >= minColumn)
      .toList();
  if (clusters.length < 2) return List<T>.of(items);

  double minX = bx0[0], maxX = bx1[0], medH = 0;
  for (var i = 1; i < n; i++) {
    if (bx0[i] < minX) minX = bx0[i];
    if (bx1[i] > maxX) maxX = bx1[i];
  }
  final hs = <double>[for (var i = 0; i < n; i++) ch(i)]..sort();
  medH = hs[hs.length ~/ 2];
  clusters.sort((a, b) => bx1[a.first].compareTo(bx1[b.first]));
  final leftEdge = bx1[clusters.first.first];
  final colWidth = leftEdge - minX;
  if (colWidth <= 0) return List<T>.of(items);
  final rightEdge = maxX - colWidth;
  final boundary = (leftEdge + rightEdge) / 2;
  // 两栏必须各占一多半宽度：栏宽算出来接近整页宽时说明这条「边界」是假的
  // （单栏目录里页码右对齐在同一个位置，被聚成两簇的假象）。
  if (colWidth > 0.9 * (maxX - minX) || rightEdge >= maxX) {
    return List<T>.of(items);
  }

  final bandH = medH * 0.6 < 2 ? 2.0 : medH * 0.6;
  int band(int i) => (cy(i) / bandH).round();

  final header = <int>[];
  final left = <int>[];
  final right = <int>[];
  for (var i = 0; i < n; i++) {
    if (bx1[i] <= boundary) {
      left.add(i);
    } else if (bx0[i] >= boundary) {
      right.add(i);
    } else {
      header.add(i);
    }
  }
  // 注意坐标口径：这里的 bbox 来自检测框，**y 向下增长**（图像像素坐标，
  // 与 PDF 用户空间相反），所以「页面靠上」= band 更小。
  int cmp(int a, int b) {
    final byBand = band(a).compareTo(band(b));
    if (byBand != 0) return byBand;
    return bx0[a].compareTo(bx0[b]);
  }
  header.sort(cmp);
  left.sort(cmp);
  right.sort(cmp);
  return <T>[
    for (final i in header) items[i],
    for (final i in left) items[i],
    for (final i in right) items[i],
  ];
}

/// 这一页看起来是不是「带页码列的目录页」（≥1 列右对齐短数字，每列至少 3 个）。
///
/// 单独拆出来给调用方当**闸门**用：整页重排只对这类页生效，正文页连进都不进。
bool hasPageNumberColumns<T>(
  List<T> items, {
  required List<double> Function(T) bbox,
  required String Function(T) text,
  double alignTolerance = kPageNumberAlignTolerance,
  int minColumn = kPageNumberMinColumn,
  int maxDigits = kPageNumberMaxDigits,
}) {
  if (items.length < minColumn) return false;
  final idx = <int>[];
  final x1 = <double>[];
  for (var i = 0; i < items.length; i++) {
    final t = text(items[i]).trim();
    if (t.isEmpty || t.length > maxDigits) continue;
    var digits = true;
    for (final r in t.runes) {
      if (r < 0x30 || r > 0x39) {
        digits = false;
        break;
      }
    }
    if (!digits) continue;
    final b = bbox(items[i]);
    idx.add(i);
    x1.add(b[0] < b[2] ? b[2] : b[0]);
  }
  if (idx.length < minColumn) return false;
  final byIndex = <int>[for (var k = 0; k < idx.length; k++) k];
  return _clusterByRightEdge(byIndex, x1, alignTolerance)
      .any((c) => c.length >= minColumn);
}

List<List<int>> _clusterByRightEdge(
  List<int> idx,
  List<double> x1,
  double tolerance,
) {
  final sorted = idx.toList()..sort((a, b) => x1[a].compareTo(x1[b]));
  final out = <List<int>>[];
  var cur = <int>[sorted.first];
  for (var k = 1; k < sorted.length; k++) {
    final i = sorted[k];
    if (x1[i] - x1[cur.last] <= tolerance) {
      cur.add(i);
    } else {
      out.add(cur);
      cur = <int>[i];
    }
  }
  out.add(cur);
  return out;
}
