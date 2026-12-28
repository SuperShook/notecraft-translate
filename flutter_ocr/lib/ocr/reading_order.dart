// ocr/reading_order.dart
// XY-Cut 递归投影分割：把 OCR 检测框按「人类阅读顺序」重排。
//
// 要解决的问题：det 产出的框顺序 = 轮廓发现顺序 ≈ 光栅扫描（逐行、行内逐列）。
// 单栏页面恰好等于阅读顺序，双栏页面却变成
//   左1 右1 左2 右2 ...
// 用户复制出来的文字是交错的。
//
// 算法（XY-Cut 的变体，只做「先竖后横」的递归投影）：
//   1. 把节点内所有框投影到 x 轴，统计每个 x 上「有多少框覆盖」。
//   2. 把覆盖计数相同的极大区间当「台阶」，取计数 ≤ 容忍值、够宽、两侧都有内容的
//      台阶作为栏间空隙。
//      不允许任何框跨越是常见做法，但通栏标题 / 页眉 / 页脚恰好压在栏间空隙上，
//      严格为 0 的写法会把整页的分栏一起否掉，退化成「先 y 后 x」→ 左右栏逐行交错。
//      容忍少量跨栏块后，栏间空隙照样能辨认出来。
//   3. 按空隙把框分成 左栏 / 右栏 / 跨栏块，要求两侧都有实质内容且不贴页面边缘。
//      空隙宽度门槛 1.2% 内容宽；1.2%-2% 之间的窄空隙只在页面顶层成立，且必须
//      两侧都构成完整栏（行数 >= 2、墨迹竖直覆盖 >= 30% 本层高度），
//      以免把单栏的行尾参差当成栏间空隙。
//   3b.「宽正文 + 窄侧栏」（教材最常见的不对称版式）：侧栏只占页面上/下一段，
//      竖直覆盖率天然低于 30%，而正文在它下方回到通栏宽度，于是整页 x 投影里
//      根本没有一条全高的栏间空隙——旧实现两处都不认，整页退化成逐行交错。
//      现在窄空隙验不过时、以及「压住空隙的框超过容忍量」时，再按侧栏几何验一次：
//      一侧明显更短更窄、基本落在另一侧的范围里、另一侧还继续延伸一个侧栏的高度，
//      就把落在侧栏竖直范围之外的跨栏块归回长栏（它们是长栏正文的延续，不是通栏块）。
//   3c.「双栏区 + 通栏区」上下分段：两栏同高、下方接一段通栏正文时，跨栏块全部
//      落在两栏竖直重叠范围之外，这条空隙仍算真栏间空隙，按 4 的规则插回即可。
//   4. 「跨栏块」（标题、通栏大图、页眉页脚）按 y 插入到它所属的垂直区间：
//      它上方的内容先输出 → 它本身 → 它下方的内容。每条 y 带内按本次竖切认定的
//      左/右分组整组输出（不再重新找空隙：同一层里往往找不到同一条空隙）。
//   5. 每个分栏递归（支持三栏、嵌套），深度上限 [maxDepth]，防止退化。
//   6. 竖切、横切都找不到有效空隙 → 退回「y 主序、x 次序」的常规排序。
//
// 硬约束：**只改顺序，不动坐标、不动文本**。函数只读 bbox，返回值是原列表元素
// （同一批对象）重排后的新列表，输入列表本身不被修改。
library;

/// 判定「贴边」与浮点误差的容差（像素）。
const double _eps = 1e-6;

/// 栏间空隙至少要占内容宽度的这个比例，否则视为栅格抖动，不算栏间空隙。
///
/// 1.2% 是窄栏距排版的实测下限：大 16 开彩色书（现代主义烹调 第1卷）的栏间距
/// 只有 1.3-1.9% 内容宽（200 dpi 下 23-33 px ≈ 3-4.7 mm），旧的 2% 把整本书的
/// 双栏判据全部卡掉，退化成「y 主序 + x 次序」的光栅顺序 = 左右栏逐行交错。
const double _minGapFrac = 0.012;

/// 空隙窄于这个比例时，宽度本身不足以说明它是栏间空隙——单栏行尾参差不齐同样
/// 能在行尾留下 1-2% 的空白带。窄空隙额外要求「两侧各自构成完整栏」。
///
/// 门槛以上的空隙仍按原来的判据处理，布局行为与旧版逐页一致。
///
/// 公开给排序用的几何收紧（onnx_ocr.dart 的 orderSnapRect）：收紧只能把排序器
/// **本来就信任**的栏线变干净，不能把一条窄缝榨成空白（那样等于凭空制造一次切分）。
const double trustedGapFrac = 0.02;

/// 窄空隙下，两侧的墨迹竖直覆盖（y 投影并集）各至少要占本层内容高度的这个比例。
///
/// 真正的栏是一列连续的行：行高 30 px、行距 40 px 的正文覆盖约 75%；单栏行尾
/// 参差只会在空白带一侧留下零星几个长行，覆盖通常 < 20%。
const double _minSideHeightFrac = 0.30;

/// 空隙两侧都至少要占内容宽度的这个比例，否则空隙在页面边缘，不算栏间空隙。
///
/// 单栏页面的右边缘几乎总有「行尾参差不齐」留下的空白带，靠这一条把它排除。
const double _minSideFrac = 0.15;

/// 允许的跨栏块比例上限（1/5）：跨栏块过多说明「栏间空隙」是假象。
const int _maxSpanDen = 5;

/// 一个框要在空隙某一侧占到该侧宽度这个比例，才算「伸到那一侧」。
///
/// 用来把「真通栏块」（两侧都伸到）和「栏内普通行」（只伸到一侧）分开：
/// 行尾参差不齐会让普通行略微越过空隙边界，靠比例而不是端点才不会误判。
const double _spanSideFrac = 0.1;

/// 「宽正文 + 窄侧栏」判据里长栏至少要是短栏高度的这个倍数：侧栏只占页面一段。
const double _sidebarExtentFrac = 2.0;

/// 侧栏的竖直范围至少要有这个比例落在长栏的范围里（页眉压在侧栏上方是常态）。
const double _sidebarInsideFrac = 0.85;

/// 「双栏区 + 通栏区」判据里，一侧最多允许有 1/5 的框落在栏区竖直范围之外。
const int _maxSideOutDen = 5;

/// 左栏与右栏的竖直范围至少要重叠到这个比例（相对较矮的那一组），
/// 否则说明是上下堆叠的东西被误当成并排两栏。
const double _minOverlapFrac = 0.5;

/// 容忍压住栏间空隙的框数量上限（框数 / 10，至少 1 个）。
///
/// 页眉 + 通栏标题 + 页脚 = 3 个通栏块，压住的空隙仍然是真的栏间空隙；
/// 但容忍量必须有上界，否则稀疏页面上任意两个 x 区间都会被当作空隙。
const int _spanTolDen = 10;

/// 行聚类判据：两个框竖直重叠 >= 较矮者高度的这个比例算同一行。
/// 只用于 [_gapIsCorridor] 的「行」切分，不影响排序本身。
const double _lineOverlapFrac = 0.5;

/// [_sideAligned] 的对齐容差：栏宽的 15%（至少 2pt）。
const double _sideAlignTolFrac = 0.15;

/// [_sideAligned] 要求至少 70%（十成里的 7 成）的框对齐。
const int _sideAlignFrac10 = 7;

/// [_byRow] 的「同一行」判据：竖直重叠 >= 较高者高度的这个比例。
/// 用「较高者」而不是「较矮者」：两个高度差很多、只有部分重叠的框（例如大
/// 图和它旁边的正文）不能被并成一行（重启 test '完全没有空隙' A/B/C 的期望）。
const double _sameRowOverlapFrac = 0.6;

/// 横切（分水平带）的最小空白：不足「本层框高中位数 × 这个倍数」就不切。
///
/// 逐行对齐的正文在每两行之间都会留下一条「零跨越空白带」（行距），按「只要有
/// 空白就切」的旧写法，整页会被切成几十条单行带——每一带只剩一两行，竖切再也
/// 没有机会，双栏页退化成逐行交错的栅格顺序。真实的版块分界（标题与正文之间、
/// 通栏图与正文之间）比行距宽得多，实测下限约为 0.3 倍行高：p60 的行间空白是
/// 7–11 px、行高约 30–40 px（0.2–0.35 倍），而版块分界空白 ≥ 15 px。
const double _yPitchFrac = 0.30;

/// 把 [items] 按阅读顺序重排，返回**新列表**（元素是原对象，不做任何拷贝/变换）。
///
/// [bbox] 取元素的包围盒，格式 `[minX, minY, maxX, maxY]`。
/// [maxDepth] 递归深度上限：每一层竖切/横切/跨栏合并都是「一层」。
///   层数用完就退回「y 主序、x 次序」，所以退化时也只是回到旧行为，不会乱序。
///   0 表示完全不做分割（等价于 y 主序排序），4 足以覆盖三栏 + 嵌套。
List<T> sortByReadingOrder<T>(
  List<T> items, {
  required List<double> Function(T) bbox,
  int maxDepth = 4,
}) {
  if (items.length < 2) return List<T>.of(items);

  final boxes = <_Box>[];
  for (var i = 0; i < items.length; i++) {
    final b = bbox(items[i]);
    var x0 = b[0], y0 = b[1], x1 = b[2], y1 = b[3];
    // 容错：外部给的 bbox 上下界颠倒（旋转框映射的边角情况）也照常工作。
    if (x1 < x0) {
      final t = x0;
      x0 = x1;
      x1 = t;
    }
    if (y1 < y0) {
      final t = y0;
      y0 = y1;
      y1 = t;
    }
    boxes.add(_Box(i, x0, y0, x1, y1));
  }

  final order = _XyCut(maxDepth).run(boxes);
  final out = <T>[];
  for (final i in order) {
    out.add(items[i]);
  }
  return out;
}

/// 带原始下标的最小矩形，避免向下传 index 数组。
class _Box {
  final int index;
  final double minX;
  final double minY;
  final double maxX;
  final double maxY;
  const _Box(this.index, this.minX, this.minY, this.maxX, this.maxY);
}

/// 一条竖直空白带 `[start, end]`。
class _Gap {
  final double start;
  final double end;
  const _Gap(this.start, this.end);
  double get width => end - start;
}

/// 一次竖切的结果：左栏 / 右栏 / 跨栏块（压住空隙的框）。
class _Split {
  final List<_Box> left;
  final List<_Box> right;
  final List<_Box> spanning;

  /// 空隙是否属于「窄空隙」（低于旧门槛 2%）。
  ///
  /// 窄空隙只在页面顶层由 [_XyCut._looksLikeTwoColumns] 作保，所以跨栏块的插入
  /// 也要按这次竖切的分栏结果走，不能在下层重新找空隙——下层不允许窄空隙。
  final bool narrow;

  /// 这次竖切是「宽正文 + 窄侧栏」判出来的（见 [_XyCut._sidebarSplit]）。
  final bool sidebar;
  const _Split(this.left, this.right, this.spanning, this.narrow,
      {this.sidebar = false});
}

class _XyCut {
  final int maxDepth;
  const _XyCut(this.maxDepth);

  /// 返回按阅读顺序排好的原始下标序列。
  List<int> run(List<_Box> boxes) {
    final out = _order(boxes, 0);
    final idx = <int>[];
    for (final b in out) {
      idx.add(b.index);
    }
    return idx;
  }

  List<_Box> _order(List<_Box> boxes, int depth) {
    if (boxes.length < 2) return boxes;
    if (depth >= maxDepth) return _byRow(boxes);


    // 1) 竖切：在覆盖计数低的竖直台阶上分栏，容忍少量跨栏块。
    final split = _xSplit(boxes, depth);
    if (split != null) {
      if (split.spanning.isEmpty) {
        return <_Box>[
          ..._order(split.left, depth + 1),
          ..._order(split.right, depth + 1),
        ];
      }
      return _mergeSpans(split, depth);
    }

    // 2) 没有竖切机会：退一步做横切，分成上下若干水平带（标题与正文分开等）。
    final bands = _yBands(boxes);
    if (bands.length > 1) {
      final out = <_Box>[];
      for (final band in bands) {
        out.addAll(_order(band, depth + 1));
      }
      return out;
    }

    // 3) 两面都没空隙（或全是重叠框）：y 主序、x 次序。
    return _byRow(boxes);
  }

  /// 在 [boxes] 上找一条栏间空隙并分组，找不到返回 null。
  ///
  /// 投影统计「每个 x 上有多少框覆盖」（覆盖计数），把计数取相同值的极大区间
  /// 切成台阶，再把「计数 ≤ 容忍值」的台阶当作栏间空隙候选（宽的优先）。
  /// 要求覆盖计数严格为 0 就等于「有通栏标题的页面不许分栏」——通栏标题、
  /// 页眉、页脚必然压住栏间空隙，那正是「通栏标题 + 双栏」退化成逐行交错的原因。
  _Split? _xSplit(List<_Box> boxes, int depth) {
    final n = boxes.length;
    var contentMinX = double.infinity;
    var contentMaxX = -double.infinity;
    for (final b in boxes) {
      if (b.minX < contentMinX) contentMinX = b.minX;
      if (b.maxX > contentMaxX) contentMaxX = b.maxX;
    }
    final contentW = contentMaxX - contentMinX;
    if (contentW <= _eps) return null;

    final tol = n ~/ _spanTolDen < 1 ? 1 : n ~/ _spanTolDen;

    // 覆盖计数的台阶：段 [start, end) 内每个 x 上都恰好有 count 个框覆盖。
    final ev = <double, int>{};
    for (final b in boxes) {
      ev[b.minX] = (ev[b.minX] ?? 0) + 1;
      ev[b.maxX] = (ev[b.maxX] ?? 0) - 1;
    }
    final pos = ev.keys.toList()..sort();
    final segs = <_Gap>[];
    final counts = <int>[];
    var count = 0;
    for (var i = 0; i < pos.length; i++) {
      count += ev[pos[i]]!;
      if (i + 1 < pos.length && pos[i + 1] > pos[i]) {
        segs.add(_Gap(pos[i], pos[i + 1]));
        counts.add(count);
      }
    }

    // 先挑「覆盖最少」的台阶（真正的栏间空隙上通常只有通栏块压着），再挑宽的。
    final order = List<int>.generate(segs.length, (i) => i);
    order.sort((a, b) {
      final c = counts[a].compareTo(counts[b]);
      if (c != 0) return c;
      final w = segs[b].width.compareTo(segs[a].width);
      return w != 0 ? w : a.compareTo(b);
    });

    for (final i in order) {
      final split = _groupAt(
          boxes, segs[i], contentMinX, contentMaxX, contentW, depth, tol);
      if (split == null) continue;
      if (counts[i] > tol) {
        // 压住这条空隙的框超过容忍量：通常是「宽正文 + 窄侧栏」——侧栏只占页面
        // 上/下某一段，其余正文在它下方回到通栏宽度，整页的 x 投影里就没有一条
        // 全高的栏间空隙。这种版式不能按 y 插回，交给 [_sidebarSplit] 重新分组。
        if (split.sidebar) return split;
        final side =
            _sidebarSplit(split.left, split.right, split.spanning, tol);
        if (side != null) return side;
        // 不是侧栏，但跨栏块全部落在两侧栏区的竖直重叠范围之外：这是「双栏区 +
        // 通栏区」上下分段的版式（上半双栏、下半通栏），跨栏块按 y 插回即可。
        if (_spansClearOfColumns(split, tol)) return split;
        continue;
      }
      if (split.spanning.length > tol) continue;
      // 跨栏块太多说明这条「空隙」是假象（例如表格空隙、稀疏页面）。
      if (split.spanning.length * _maxSpanDen > n) continue;
      // 「行内参差」护栏：真栏间空隙在绝大多数行上都没有文字横跨过去；
      // 封面上的大字标题、页脚的城市名列表这类，每行的空格位置都不同，
      // x 投影上看起来像一条空隙，其实是行内词距（实测封面被劈成左右「两栏」，
      // 标题和页脚全交错）。超过 1/4 的行有框横跨 → 不算栏间空隙。
      if (!_gapIsCorridor(boxes, segs[i])) continue;
      return split;
    }
    return null;
  }

  /// 空隙 [gap] 是不是一条「竖走廊」：按竖直重叠把框聚成行，检查每行的文字
  /// 是否干净地落在空隙的一边（或整个压在空隙里，像居中页眉/页脚）。
  ///
  /// 一行里只要有框**压住空隙**（一端伸进空隙、另一端在空隙外），这一行就不干净：
  /// 真栏间空隙上只有通栏标题/通栏图这种跨栏块会压住（允许 ≤ 1/4 行）；
  /// 参差文本行（封面大标题、页脚城市列表）每行的词距错开，会有一半以上行被压住，
  /// 那不是栏间空隙。
  bool _gapIsCorridor(List<_Box> boxes, _Gap gap) {
    final sorted = List<_Box>.of(boxes)
      ..sort((a, b) {
        final c = a.minY.compareTo(b.minY);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
    var rows = 0;
    var dirty = 0;
    var i = 0;
    while (i < sorted.length) {
      // 取一行：与当前行竖直范围重叠到「较矮者 50%」的框都归这行。
      var top = sorted[i].minY;
      var bot = sorted[i].maxY;
      var rowDirty = false;
      var j = i;
      while (j < sorted.length) {
        final b = sorted[j];
        if (j > i) {
          final overlap = (bot < b.maxY ? bot : b.maxY) -
              (top > b.minY ? top : b.minY);
          final minH =
              ((bot - top) < (b.maxY - b.minY) ? (bot - top) : (b.maxY - b.minY));
          final sameRow = minH > 0
              ? overlap >= _lineOverlapFrac * minH
              : (b.minY + b.maxY) / 2.0 >= top - 1.0 &&
                  (b.minY + b.maxY) / 2.0 <= bot + 1.0;
          if (!sameRow) break;
          if (b.minY < top) top = b.minY;
          if (b.maxY > bot) bot = b.maxY;
        }
        // 压住空隙：一端伸进空隙，另一端在空隙外；整个压在空隙里（居中页眉/页脚）不算。
        final touches =
            b.maxX > gap.start + _eps && b.minX < gap.end - _eps;
        final inside =
            b.minX >= gap.start - _eps && b.maxX <= gap.end + _eps;
        if (touches && !inside) rowDirty = true;
        j++;
      }
      rows++;
      if (rowDirty) dirty++;
      i = j;
    }
    if (rows <= 0) return true;
    // 允许最多 1/4 的行被跨栏块压住（full-width title/figure 正常存在）。
    return dirty * 4 <= rows;
  }

  /// 按空隙 [gap] 把框分成 左栏 / 右栏 / 跨栏块；不合格返回 null。
  ///
  /// 分组看「这一框在两侧区域里各占多少比例」，而不是看端点落在哪一侧：
  /// 栏内行尾参差不齐，很多左栏行的 maxX 会略微越过空隙左边界（几像素），
  /// 按端点判断会把这些普通行误当成通栏块再按 y 插回 → 分栏被拆散，
  /// 又回到「逐行交错」。真通栏块（标题、通栏图、页眉页脚）在两侧都占相当比例。
  _Split? _groupAt(
    List<_Box> boxes,
    _Gap gap,
    double contentMinX,
    double contentMaxX,
    double contentW,
    int depth,
    int tol,
  ) {
    var contentMinY = double.infinity;
    var contentMaxY = -double.infinity;
    for (final b in boxes) {
      if (b.minY < contentMinY) contentMinY = b.minY;
      if (b.maxY > contentMaxY) contentMaxY = b.maxY;
    }
    final contentH = contentMaxY - contentMinY;

    // 「不在页面边缘」：两侧都得有实质内容，且空隙本身够宽。
    if (gap.width < _minGapFrac * contentW) return null;
    final leftBand = gap.start - contentMinX;
    final rightBand = contentMaxX - gap.end;
    if (leftBand < _minSideFrac * contentW) return null;
    if (rightBand < _minSideFrac * contentW) return null;

    final left = <_Box>[];
    final right = <_Box>[];
    final spanning = <_Box>[];
    for (final b in boxes) {
      final fl = _overlapX(b, contentMinX, gap.start) / leftBand;
      final fr = _overlapX(b, gap.end, contentMaxX) / rightBand;
      final inGap = b.maxX > gap.start + _eps && b.minX < gap.end - _eps;
      if (fl >= _spanSideFrac && fr >= _spanSideFrac) {
        // 两侧都占相当比例：真通栏块。
        spanning.add(b);
      } else if (inGap && fl < _spanSideFrac && fr < _spanSideFrac) {
        // 整个压在空隙里：居中页眉、页码。
        spanning.add(b);
      } else if (fl > fr) {
        left.add(b);
      } else {
        right.add(b);
      }
    }
    if (left.isEmpty || right.isEmpty) return null;

    final narrow = gap.width < trustedGapFrac * contentW;

    // 窄空隙（低于旧门槛）只在页面顶层生效，并且要额外证明「两侧各是一栏」。
    //   顶层：页面的栏结构就在这里，窄栏距排版（1.3-1.9% 内容宽）必须在这里认出。
    //   更深层：已经在某个已认定的阅读块内部，1-2% 的空白更可能只是元素间距，
    //           保持原来的 2% 门槛（不动旧行为）。
    if (narrow) {
      if (depth > 0) return null;
      if (!_looksLikeTwoColumns(left, right, contentH)) {
        // 两侧没有都铺满 [_minSideHeightFrac] 的本层高度：教材里这几乎总是
        // 「宽正文 + 窄侧栏」——侧栏只占页面上（下）一段，还带着条目之间的
        // 不等空隙，竖直覆盖率天然低于对称双栏。窄空隙本来就是为了在页面顶层
        // 认出真实栏距，这里改按侧栏几何再验一次（见 [_sidebarSplit]）。
        return _sidebarSplit(left, right, spanning, tol);
      }
    }

    // 两栏必须是「并排」的：竖直范围重叠过小说明是上下堆叠被误切。
    if (!_sideBySide(left, right)) return null;

    return _Split(left, right, spanning, narrow);
  }

  /// 两组框的竖直范围是否重叠到足以算「并排两栏」。
  bool _sideBySide(List<_Box> left, List<_Box> right) {
    var lMin = double.infinity, lMax = -double.infinity;
    var rMin = double.infinity, rMax = -double.infinity;
    for (final b in left) {
      if (b.minY < lMin) lMin = b.minY;
      if (b.maxY > lMax) lMax = b.maxY;
    }
    for (final b in right) {
      if (b.minY < rMin) rMin = b.minY;
      if (b.maxY > rMax) rMax = b.maxY;
    }
    final overlap = (lMax < rMax ? lMax : rMax) - (lMin > rMin ? lMin : rMin);
    if (overlap <= _eps) return false;
    final minExtent = (lMax - lMin) < (rMax - rMin) ? (lMax - lMin) : (rMax - rMin);
    if (minExtent <= _eps) return true;
    return overlap >= _minOverlapFrac * minExtent;
  }

  /// 窄空隙的两侧是否各自构成「一栏」：行数够（不是孤立长行）且墨迹在竖直上
  /// 铺得开（覆盖本层内容高度 [_minSideHeightFrac] 以上）。
  ///
  /// 单栏页面的行尾参差只会在空白带一侧留下零星长行：行数少、竖直覆盖低。
  bool _looksLikeTwoColumns(List<_Box> left, List<_Box> right, double contentH) {
    if (left.length < 2 || right.length < 2) return false;
    if (contentH <= _eps) return false;
    if (_yCoverage(left) < _minSideHeightFrac * contentH) return false;
    if (_yCoverage(right) < _minSideHeightFrac * contentH) return false;
    return true;
  }

  /// 一组框的竖直覆盖长度（y 区间并集），近似「这一栏铺了多少墨迹」。
  double _yCoverage(List<_Box> boxes) {
    final iv = <List<double>>[];
    for (final b in boxes) {
      iv.add(<double>[b.minY, b.maxY]);
    }
    iv.sort((a, b) => a[0].compareTo(b[0]));
    var total = 0.0;
    var start = iv[0][0];
    var end = iv[0][1];
    for (var i = 1; i < iv.length; i++) {
      if (iv[i][0] <= end) {
        if (iv[i][1] > end) end = iv[i][1];
      } else {
        total += end - start;
        start = iv[i][0];
        end = iv[i][1];
      }
    }
    return total + (end - start);
  }

  /// 框 [b] 与竖直带 [lo, hi] 的 x 重叠长度。
  double _overlapX(_Box b, double lo, double hi) {
    final s = b.minX > lo ? b.minX : lo;
    final e = b.maxX < hi ? b.maxX : hi;
    return e > s ? e - s : 0.0;
  }

  /// 跨栏块按 y 插入到它所属的垂直区间：
  /// 逐个跨栏块，先输出「完全在它上方」的内容，再输出它自己；最后输出剩下的。
  List<_Box> _mergeSpans(_Split split, int depth) {
    final spans = <_Box>[...split.spanning]..sort((a, b) {
        final c = a.minY.compareTo(b.minY);
        return c != 0 ? c : a.index.compareTo(b.index);
      });

    var remaining = <_Box>[...split.left, ...split.right];
    final out = <_Box>[];
    for (final span in spans) {
      final above = <_Box>[];
      final rest = <_Box>[];
      for (final b in remaining) {
        if (b.maxY <= span.minY + _eps) {
          above.add(b);
        } else {
          rest.add(b);
        }
      }
      out.addAll(_orderBands(above, split, depth));
      out.add(span);
      remaining = rest;
    }
    out.addAll(_orderBands(remaining, split, depth));
    return out;
  }

  /// 跨栏块是否全部落在两侧栏区的竖直重叠范围之外。
  ///
  /// 通栏块压住栏间空隙本来就会让 x 投影计数涨上去；只要这些块都在「两栏并排」
  /// 的那一段之外（上半双栏、下半通栏），空隙依旧是真栏间空隙，跨栏块按 y 插回
  /// 就能得到正确顺序。反过来，跨栏块平均分布在栏区里，说明这条空隙是假象。
  bool _spansClearOfColumns(_Split split, int tol) {
    // 两侧都得是一栏（≥2 行），而且确实有跨栏块压着这条空隙——这两条同时成立
    // 才叫「跨栏块太多」，否则只是框太少的稀疏页，别在这里切。
    if (split.left.length < 2 || split.right.length < 2) return false;
    if (split.spanning.isEmpty) return false;
    final lMin = _minY(split.left);
    final lMax = _maxY(split.left);
    final rMin = _minY(split.right);
    final rMax = _maxY(split.right);
    final lo = lMin > rMin ? lMin : rMin;
    final hi = lMax < rMax ? lMax : rMax;
    if (hi - lo <= _eps) return false;
    // 两侧都必须基本落在这一段里：真的「双栏区 + 通栏区」里，两栏是并排的一对
    // 竖条；若某一侧大部分框都在这一段之外，那多半是行首编号、缩进列表之类被
    // 这一刀切成了「两栏」，不能认。（个别压在栏区上下的短行不算，它们本来
    // 就只占一侧。）
    var lOut = 0;
    for (final b in split.left) {
      if (b.maxY <= lo + _eps || b.minY >= hi - _eps) lOut++;
    }
    var rOut = 0;
    for (final b in split.right) {
      if (b.maxY <= lo + _eps || b.minY >= hi - _eps) rOut++;
    }
    if (lOut * _maxSideOutDen > split.left.length) return false;
    if (rOut * _maxSideOutDen > split.right.length) return false;
    // 两侧在窗口内必须是「柱状」的：同一栏的各行左端或右端对齐（两端对齐的正文
    // 行列宽也基本一致）。参差文本（封面页脚城市名列表被从中间竖切）每行的词
    // 位置都不同，左端/右端都对不齐，不能当成「双栏区」。
    if (!_sideAligned(split.left, lo, hi)) return false;
    if (!_sideAligned(split.right, lo, hi)) return false;
    var kept = 0;
    for (final b in split.spanning) {
      if (b.maxY > lo + _eps && b.minY < hi - _eps) {
        kept++;
        if (kept > tol) return false;
      }
    }
    return true;
  }

  /// [boxes] 按竖直重叠（较矮者 50%）聚成几行。
  int _rowCount(List<_Box> boxes) {
    final sorted = List<_Box>.of(boxes)
      ..sort((a, b) {
        final c = a.minY.compareTo(b.minY);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
    var rows = 0;
    var i = 0;
    while (i < sorted.length) {
      var top = sorted[i].minY;
      var bot = sorted[i].maxY;
      var j = i + 1;
      while (j < sorted.length) {
        final b = sorted[j];
        final overlap =
            (bot < b.maxY ? bot : b.maxY) - (top > b.minY ? top : b.minY);
        final minH =
            ((bot - top) < (b.maxY - b.minY) ? (bot - top) : (b.maxY - b.minY));
        final sameRow = minH > 0
            ? overlap >= _lineOverlapFrac * minH
            : (b.minY + b.maxY) / 2.0 >= top - 1.0 &&
                (b.minY + b.maxY) / 2.0 <= bot + 1.0;
        if (!sameRow) break;
        if (b.minY < top) top = b.minY;
        if (b.maxY > bot) bot = b.maxY;
        j++;
      }
      rows++;
      i = j;
    }
    return rows;
  }

  /// 一侧的框在窗口 [lo, hi] 内是否「柱状」对齐：取这些框 minX 与 maxX 的中位，
  /// 至少 [_sideAlignFrac] 的框左端对齐中位左端、或右端对齐中位右端。
  ///
  /// 容差取栏宽（中位右端 - 中位左端）的 [_sideAlignTolFrac]，至少 2pt。
  bool _sideAligned(List<_Box> boxes, double lo, double hi) {
    final inside = <_Box>[
      for (final b in boxes)
        if (b.maxY > lo + _eps && b.minY < hi - _eps) b,
    ];
    if (inside.isEmpty) return false;
    final loX = <double>[for (final b in inside) b.minX]..sort();
    final hiX = <double>[for (final b in inside) b.maxX]..sort();
    final mLo = loX[loX.length ~/ 2];
    final mHi = hiX[hiX.length ~/ 2];
    final tol = (mHi - mLo) * _sideAlignTolFrac < 2.0
        ? 2.0
        : (mHi - mLo) * _sideAlignTolFrac;
    var aligned = 0;
    for (final b in inside) {
      if ((b.minX - mLo).abs() <= tol || (b.maxX - mHi).abs() <= tol) aligned++;
    }
    return aligned * 10 >= inside.length * _sideAlignFrac10;
  }

  /// 「宽正文 + 窄侧栏」判据：一条明显更短、更窄的栏，完全落在另一条栏的竖直
  /// 范围里，那条长栏还在它下方（或上方）继续排——教材最常见的侧栏版式。
  ///
  /// 这种版式里压住栏间空隙的「跨栏块」并不是通栏块，而是长栏在侧栏下方继续排的
  /// 正文：它伸进了侧栏所在的 x 区间，按 [_spanSideFrac] 会被算成两侧都沾。
  /// 只要它整个落在侧栏的竖直范围之外，就说明它属于长栏，归回长栏即可。
  ///
  /// 判据（归位之后仍然成立才算数）：
  ///   1. 短栏的竖直范围 ⊆ 长栏的竖直范围；
  ///   2. 长栏的高度至少是短栏的 [_sidebarExtentFrac] 倍（侧栏只占一段）；
  ///   3. 短栏在 x 上不比长栏宽（侧栏比正文栏窄）；
  ///   4. 落在侧栏竖直范围内的跨栏块不超过容忍量。
  _Split? _sidebarSplit(
      List<_Box> left, List<_Box> right, List<_Box> spanning, int tol) {
    final leftTall = _extentY(left) >= _extentY(right);
    final tall = leftTall ? left : right;
    final short = leftTall ? right : left;
    // 短栏至少要 3 个框才认成「侧栏」。
    //
    // 实测（假书 F8b 图文混排）：span_split 把一行正文劈成两半后，右半片是
    // 2 个孤立碎片（y 相隔很远、x 相同），刚好满足 `short.length >= 2`，
    // 于是被判成侧栏 —— _orderBands 整组右栏后置，那半句正文被甩到整页最后
    // （几何位置正确，只有内容流顺序错，复制粘贴会跑到页尾）。
    //
    // 真侧栏（教材常见）是「连续的一段」，不会是 2 个孤立碎片：
    // test/ocr/reading_order_test.dart:363 那条用例的侧栏有 4 个框。
    if (tall.length < 2 || short.length < 3) return null;
    if (!_sideBySide(tall, short)) return null;

    // 侧栏必须是一条**竖着的**文字列（至少 2 行）。同一行里切出来的一段词
    // （实测 mixed_page 的「这一过程被称为 D N A d a m a g e」3 个框同高
    // 156..166）不是侧栏——它下面没有任何行。
    if (_rowCount(short) < 2) return null;

    final sMinY = _minY(short);
    final sMaxY = _maxY(short);
    final kept = <_Box>[];
    final extra = <_Box>[];
    for (final b in spanning) {
      if (b.maxY <= sMinY + _eps || b.minY >= sMaxY - _eps) {
        extra.add(b);
      } else {
        kept.add(b);
      }
    }
    if (kept.length > tol) return null;

    // 侧栏 x 区间里、侧栏 y 区间内，长栏不能有框伸进来：真侧栏与正文栏 x 不重叠
    // （长栏只会在侧栏上下方回到通栏宽度）。没有这条时，封面的页脚城市名会被
    // 从右侧切下一段（7 个词、3 行）当成「窄侧栏」，整页错位。
    var sxLo = double.infinity;
    var sxHi = -double.infinity;
    for (final b in short) {
      if (b.minX < sxLo) sxLo = b.minX;
      if (b.maxX > sxHi) sxHi = b.maxX;
    }
    // spanning 里留在窗口内的（kept）同样不能伸进侧栏的 x 区间：真侧栏和正文
    // 是两个互不重叠的矩形；伸进来说明那是同一行的另一个词（封面上
    // 「Montréal」在「Amsterdam」左边，同属页脚列表）。
    for (final b in <_Box>[...tall, ...kept]) {
      if (b.maxY <= sMinY + _eps || b.minY >= sMaxY - _eps) continue;
      if (b.maxX > sxLo + _eps && b.minX < sxHi - _eps) return null;
    }

    final tallAll = <_Box>[...tall, ...extra];
    final tMinY = _minY(tallAll);
    final tMaxY = _maxY(tallAll);
    final sExt = sMaxY - sMinY;
    if (sExt <= _eps) return null;
    // 侧栏基本落在长栏的竖直范围里（页眉/通栏标题压在它上沿是常态，允许小溢出）。
    final overlap = (tMaxY < sMaxY ? tMaxY : sMaxY) - (tMinY > sMinY ? tMinY : sMinY);
    if (overlap < _sidebarInsideFrac * sExt) return null;
    if ((tMaxY - tMinY) < _sidebarExtentFrac * sExt) return null;
    // 长栏必须在侧栏的某一侧继续延伸出至少一个侧栏的高度，否则只是「一长一短的
    // 两块」——那更可能是同一条正文流的上下两段，不该切成两栏。
    final below = tMaxY - sMaxY;
    final above = sMinY - tMinY;
    if ((below > above ? below : above) < sExt) return null;
    // 侧栏必须比正文栏窄（拿长栏本体比，不能拿归位后的整体比——整体已经被
    // 通栏块撑到页宽，什么都能过）。
    if (_extentX(short) > _extentX(tall)) return null;
    return leftTall
        ? _Split(tallAll, short, kept, false, sidebar: true)
        : _Split(short, tallAll, kept, false, sidebar: true);
  }

  double _minY(List<_Box> boxes) {
    var v = double.infinity;
    for (final b in boxes) {
      if (b.minY < v) v = b.minY;
    }
    return v;
  }

  double _maxY(List<_Box> boxes) {
    var v = -double.infinity;
    for (final b in boxes) {
      if (b.maxY > v) v = b.maxY;
    }
    return v;
  }

  double _extentY(List<_Box> boxes) => _maxY(boxes) - _minY(boxes);

  double _extentX(List<_Box> boxes) {
    var lo = double.infinity;
    var hi = -double.infinity;
    for (final b in boxes) {
      if (b.minX < lo) lo = b.minX;
      if (b.maxX > hi) hi = b.maxX;
    }
    return hi - lo;
  }

  /// 把一条 y 带里的框按「本次竖切已经认定的栏」排序。
  ///
  /// 跨栏块把页面切成若干 y 带后，每带里仍然只有「左栏那几行」和「右栏那几行」，
  /// 顺序就是左带整组在前、右带整组在后。窄空隙只在顶层成立，下层重新找空隙会
  /// 找不到同一条空隙（那正是「通栏标题 + 窄栏距双栏」退化成逐行交错的原因），
  /// 所以直接沿用这里的左/右分组。
  List<_Box> _orderBands(List<_Box> boxes, _Split split, int depth) {
    if (boxes.isEmpty) return boxes;
    final leftIdx = <int>{for (final b in split.left) b.index};
    final l = <_Box>[];
    final r = <_Box>[];
    for (final b in boxes) {
      if (leftIdx.contains(b.index)) {
        l.add(b);
      } else {
        r.add(b);
      }
    }
    return <_Box>[
      ..._order(l, depth + 1),
      ..._order(r, depth + 1),
    ];
  }

  /// 横切：按 y 投影切成上下一串水平带（相邻带之间的空白够宽才算分界）。
  ///
  /// 空白门槛是「本层框高中位数 × [_yPitchFrac]」：逐行对齐的正文在每两行之间都
  /// 留下窄空白，按「有空白就切」会切成一堆单行带，把分栏机会全毁掉；只有宽到
  /// 版块级的空白（标题/通栏图与正文之间）才真正分带。窄空白行既不切带，也不丢，
  /// 仍然留在当前带里（并推进带的下沿，避免后面越排越乱）。
  List<List<_Box>> _yBands(List<_Box> boxes) {
    final sorted = <_Box>[...boxes]..sort((a, b) {
        final c = a.minY.compareTo(b.minY);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
    final heights = <double>[for (final b in sorted) b.maxY - b.minY]..sort();
    final minBandGap = _yPitchFrac * heights[heights.length ~/ 2];
    final bands = <List<_Box>>[];
    var cur = <_Box>[sorted[0]];
    var curMax = sorted[0].maxY;
    for (var i = 1; i < sorted.length; i++) {
      final b = sorted[i];
      if (b.minY > curMax + _eps && b.minY - curMax >= minBandGap) {
        bands.add(cur);
        cur = <_Box>[b];
        curMax = b.maxY;
      } else {
        cur.add(b);
        if (b.maxY > curMax) curMax = b.maxY;
      }
    }
    bands.add(cur);
    return bands;
  }

  /// 退化排序：y 主序、x 次序（下标兜底，保证结果确定）。
  ///
  /// 「同一行」按竖直范围是否大体重合判断（重叠 >= 较高者的 [_sameRowOverlapFrac]），
  /// 不再用 minY 精确比较：文字层 span 的 minY 随字母上伸/重音符号差零点几 pt
  /// （实测封面城市行 San Francisco 与 Boston 差 0.4pt），精确比较会把同一行
  /// 里的词按 minY 打乱成「San Francisco, Columbus, Boston」。
  List<_Box> _byRow(List<_Box> boxes) {
    final sorted = <_Box>[...boxes]..sort((a, b) {
        final c = a.minY.compareTo(b.minY);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
    final out = <_Box>[];
    var i = 0;
    while (i < sorted.length) {
      final row = <_Box>[sorted[i]];
      var top = sorted[i].minY;
      var bot = sorted[i].maxY;
      var j = i + 1;
      while (j < sorted.length) {
        final b = sorted[j];
        final overlap =
            (bot < b.maxY ? bot : b.maxY) - (top > b.minY ? top : b.minY);
        final rowH = bot - top;
        final bh = b.maxY - b.minY;
        final taller = rowH > bh ? rowH : bh;
        // 小框整个落在这一行的竖直范围里（标点「，」高 2pt 在 10pt 行里）算同一行：
        // 它的高度太小，按「重叠 >= 较高者 60%」永远过不了，被当成下一行排到行尾。
        final contained = (bh < 0.5 * rowH || rowH < 0.5 * bh) &&
            b.minY >= top - _eps &&
            b.maxY <= bot + _eps;
        final sameRow = taller > 0
            ? (overlap >= _sameRowOverlapFrac * taller || contained)
            : true;
        if (!sameRow) break;
        row.add(b);
        if (b.minY < top) top = b.minY;
        if (b.maxY > bot) bot = b.maxY;
        j++;
      }
      row.sort((a, b) {
        final c = a.minX.compareTo(b.minX);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
      out.addAll(row);
      i = j;
    }
    return out;
  }
}