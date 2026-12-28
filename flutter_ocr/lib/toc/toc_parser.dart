// 目录页解析：编号抠取 / 行合并 / 条目解析 / 书签清洗。
//
// 对应 Python 侧：
//   _NUM_PATTERNS + _norm_num       -> _numPatterns + normNum
//   merge_line_spans                -> mergeLineSpans
//   parse_toc_page                  -> parseTocPage
//   find_toc_pages                  -> findTocPages
//   is_junk_title (+ _JUNK_TITLE)   -> isJunkTitle (+ _junkTitle)
//   clean_outline / dedupe_pages    -> cleanOutline / dedupePages
//
// 这里刻意保留 Python 里"看起来像 bug"的行为（例如中文数字用子串判定、
// 右边界取第 80 百分位），因为移植目标是逐条一致的输出，不是"更正确"。
import 'dart:math' as math;

import 'toc_types.dart';

// Python 侧 _NUM_PATTERNS；\d 在 Python 里是 Unicode Nd，这里用 \p{Nd} 对齐。
final List<RegExp> _numPatterns = <RegExp>[
  RegExp(r'^第\s*([0-9０-９一二三四五六七八九十]+)\s*章'),
  RegExp(r'^(\p{Nd}+\.\p{Nd}+(?:\.\p{Nd}+){0,2})', unicode: true),
  RegExp(r'^习题\s*(\p{Nd}+\.\p{Nd}+)', unicode: true),
  RegExp(r'^附录\s*([A-Z])'),
];

final RegExp _noise = RegExp(r'^[·.．、，,。\s\-—…]*$');

final RegExp _digitsOnly = RegExp(r'^\p{Nd}+$', unicode: true);

final RegExp _titlePattern = RegExp(
  r'^(第\s*[0-9０-９一二三四五六七八九十]+\s*章|\p{Nd}+\.\p{Nd}+(?:\.\p{Nd}+){0,2}'
  r'|习题\s*\p{Nd}+\.\p{Nd}+|附录\s*[A-Z])',
  unicode: true,
);

final RegExp _leadingDigits = RegExp(
  r'^\p{Nd}+\s*(?=[\u4e00-\u9fff])',
  unicode: true,
);

final RegExp _leadingChapterMark = RegExp(r'^章\s*');

const String _chapterDigits = '零一二三四五六七八九十';

/// Python 的 int(str)：ASCII 与全角数字。
///
/// 其他 Unicode Nd 区段（阿拉伯-印度数字等）不转换——OCR 的中文教材不会出现，
/// 这一点在移植说明里标注为已知偏差。
int? _numToInt(String text) {
  if (text.isEmpty) return null;
  var value = 0;
  for (final unit in text.codeUnits) {
    int digit;
    if (unit >= 0x30 && unit <= 0x39) {
      digit = unit - 0x30;
    } else if (unit >= 0xff10 && unit <= 0xff19) {
      digit = unit - 0xff10;
    } else {
      return null;
    }
    value = value * 10 + digit;
  }
  return value;
}

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  }
  throw ArgumentError('bbox 分量不是数值: ' + value.toString());
}

/// 从 span 文本里抠出编号。对应 Python 的 _norm_num。
String? normNum(String text) {
  final t = pyStrip(text).replaceAll(' ', '');
  for (var i = 0; i < _numPatterns.length; i++) {
    final m = _numPatterns[i].firstMatch(t);
    if (m == null) continue;
    final raw = m.group(1)!;
    if (i == 0) {
      // Python: if raw in cn: return str(cn.index(raw)) —— 注意是子串判定，
      // "十二" 也是 "零一二...十" 的子串（index 3），这里一比一保留。
      if (_chapterDigits.contains(raw)) {
        return _chapterDigits.indexOf(raw).toString();
      }
      // Python: raw.isdigit()；非 ASCII/全角数字的偏差见 _numToInt。
      if (_digitsOnly.hasMatch(raw)) return raw;
      return null;
    }
    return raw;
  }
  return null;
}

/// 把同一行的 span 按 y 坐标合并成一个。
///
/// 目录页的 OCR 结果会把「1.1.2」和它的标题切成两个 span（中间有空隙），
/// 不合并就会解析出重复条目。右侧页码也是独立 span，需要一起并入。
/// [columns] = false 时退回「按行合并」，不给双栏分行——目录页判定
/// （[_isTocStylePage]）用这个档：它数的是「每行是否以页码收尾」，被折行的
/// 标题单独成行会把占比拉低（big_03 p14：0.691 < 门槛 0.70，整页判丢）。
List<MergedLine> mergeLineSpans(
  Map<String, Object?>? spanList, {
  double yTolRatio = 0.6,
  bool columns = true,
}) {
  final spans = spanList?['spans'];
  if (spans is! List || spans.isEmpty) return <MergedLine>[];

  final items = <SpanPart>[];
  for (final s in spans) {
    if (s is! Map) continue;
    final bx = s['bbox_px'];
    if (bx is! List || bx.length < 4) continue;
    final text = s['text'];
    items.add(
      SpanPart(
        text: text is String ? text : '',
        x0: _asDouble(bx[0]),
        y0: _asDouble(bx[1]),
        x1: _asDouble(bx[2]),
        y1: _asDouble(bx[3]),
        order: items.length,
      ),
    );
  }
  if (items.isEmpty) return <MergedLine>[];

  // 行分组：单栏页 = 原来的 y 扫描；双栏页 = 栏优先（见 groupTocSpanRows）。
  final boxes = items
      .map((it) => <double>[it.x0, it.y0, it.x1, it.y1])
      .toList();
  final texts = items.map((it) => it.text).toList();
  final rows = columns
      ? groupTocSpanRows(boxes, texts: texts, yTolRatio: yTolRatio)
      : _rowsByY(
          List<int>.generate(items.length, (i) => i),
          boxes,
          _medianHeight(boxes) * yTolRatio,
        );
  final lines = <List<SpanPart>>[];
  for (final row in rows) {
    lines.add(<SpanPart>[for (final i in row) items[i]]);
  }

  final out = <MergedLine>[];
  for (final line in lines) {
    // 行内按 x 排序；Python 的稳定排序等价于保持上一步的 (y0, x0) 顺序。
    line.sort((a, b) {
      final byX = a.x0.compareTo(b.x0);
      if (byX != 0) return byX;
      return a.order.compareTo(b.order);
    });
    final pieces = <String>[];
    for (final part in line) {
      final t = pyStrip(part.text);
      if (t.isNotEmpty) pieces.add(t);
    }
    final text = pieces.join(' ');
    if (text.isEmpty) continue;
    var minX = line.first.x0;
    var minY = line.first.y0;
    var maxX = line.first.x1;
    var maxY = line.first.y1;
    for (final part in line) {
      minX = math.min(minX, part.x0);
      minY = math.min(minY, part.y0);
      maxX = math.max(maxX, part.x1);
      maxY = math.max(maxY, part.y1);
    }
    out.add(MergedLine(text, <double>[minX, minY, maxX, maxY], line));
  }
  return out;
}

// --------------------------------------------------------------- 双栏目录版面

/// 纯数字页码 span（1-4 位）。用于识别「页码列」而不是「正文栏」。
final RegExp _pageNumSpan = RegExp(r'^\p{Nd}{1,4}$', unicode: true);

/// 双栏判定常量（比例，相对内容区宽度 / span 行高）。
const double _colMinGutterFrac = 0.045; // 栏缝 ≥ 内容宽 4.5%
const double _colMinSideFrac = 0.20; // 每栏 ≥ 内容宽 20%
// 跨栏块（居中的章标题）判定：越过栏缝两侧各 ≥ margin 才算「横跨」。
// 用绝对宽度而不是「占该侧宽度的比例」：实测左侧宽 556 时 10% = 56px 太宽，
// 居中标题「17 ／3D数字样机和仿真」只往左伸出 43px 就被判成了右栏。
const double _colSpanMarginFrac = 0.02;
const double _colSpanMarginMin = 3.0; // px
const int _colMinSideSpans = 3;
const int _colMinSideRows = 3;
const int _colMinSideText = 3; // 非纯数字 span 数
const double _colMaxDigitShare = 0.85; // 一侧几乎全是数字 -> 页码列
const double _colMinYOverlap = 0.5; // 两侧 y 范围至少重叠短边的 50%
const double _colCrossTolFrac = 0.08; // 允许横跨栏缝的 span 上限占比
const int _colCrossTolMin = 2;

/// 目录页双栏检测：存在真栏缝时返回 [g0, g1]，单栏页返回 null。
///
/// 目录页的两栏不是「同一行左右两段」而是「两列各自成行」：左栏最后一条
/// 和右栏第一条同处一个 y 带，按行合并就会把两条标题粘成一行
/// （实测《机械设计实用机构与装置图册》p14 的「15.I 控制系统中差速卷简的
/// 应用…36 15.8 防止过载的限制器…443」）。这里只做检测，不改任何坐标。
///
/// 七条判定全部成立才算双栏，宁可漏判不可误判——漏判退回原来的按行合并，
/// 误判会把单栏宽行（「第一章 绪论 …… 12」）劈成两半，后者代价更大：
/// 1. 存在一条竖向空白带，横跨它的 span 数 ≤ max(2, n×8%)；
/// 2. 带宽 ≥ 内容宽 4.5%；
/// 3. 空白带必须跨过内容区中心 x——双栏版面的栏缝就在页心；
/// 4. 空白带两侧的宽度各 ≥ 内容宽 20%（右侧窄条是页码列，不是栏目）；
/// 5. 两侧各 ≥ 3 个 span、≥ 3 行、≥ 3 个非纯数字 span；
/// 6. 任一侧纯数字 span 占比 ≥ 85% 则视为页码列，拒绝；
/// 7. 两侧的 y 范围至少重叠较矮一侧高度的 50%（上下两段不是双栏）。
///
/// 失败模式见 docs/双栏目录-分行修复.md：三栏目录、栏缝不在页心的错版、
/// 一侧几乎只有数字的索引式目录都会退回单栏逻辑（不误伤，但也不修）。
List<double>? detectTocColumnGutter(
  List<List<double>> boxes,
  List<String> texts,
) {
  if (boxes.length < 6) return null;
  var x0 = double.infinity;
  var x1 = -double.infinity;
  for (final b in boxes) {
    x0 = math.min(x0, b[0]);
    x1 = math.max(x1, b[2]);
  }
  final w = x1 - x0;
  if (w <= 1) return null;

  final heights = boxes.map((b) => b[3] - b[1]).toList()..sort();
  final yTol = heights[heights.length ~/ 2] * 0.6;
  final crossTol = math.max(
    _colCrossTolMin,
    (boxes.length * _colCrossTolFrac).floor(),
  );

  // 扫描线：把 x 轴切成覆盖数恒定的若干段，覆盖数低的就是候选栏缝。
  final delta = <double, int>{};
  for (final b in boxes) {
    delta[b[0]] = (delta[b[0]] ?? 0) + 1;
    delta[b[2]] = (delta[b[2]] ?? 0) - 1;
  }
  final xs = delta.keys.toList()..sort();
  final bands = <List<double>>[];
  var cover = 0;
  for (var i = 0; i + 1 < xs.length; i++) {
    cover += delta[xs[i]]!;
    if (cover <= crossTol && xs[i + 1] - xs[i] >= _colMinGutterFrac * w) {
      bands.add(<double>[xs[i], xs[i + 1]]);
    }
  }
  if (bands.isEmpty) return null;

  final cx = (x0 + x1) / 2.0;
  bands.sort((a, b) {
    final da = ((a[0] + a[1]) / 2.0 - cx).abs();
    final db = ((b[0] + b[1]) / 2.0 - cx).abs();
    return da.compareTo(db);
  });

  for (final g in bands) {
    // 3. 栏缝必须跨过页心。
    if (g[0] > cx || g[1] < cx) continue;
    // 4. 两侧宽度。
    if (g[0] - x0 < _colMinSideFrac * w) continue;
    if (x1 - g[1] < _colMinSideFrac * w) continue;

    final left = <int>[];
    final right = <int>[];
    for (var i = 0; i < boxes.length; i++) {
      final s = _gutterSide(boxes[i], g, x0, x1);
      if (s == 2) continue;
      (s == 0 ? left : right).add(i);
    }
    // 5. 两侧规模。
    if (left.length < _colMinSideSpans || right.length < _colMinSideSpans) {
      continue;
    }
    if (_rowCount(left, boxes, yTol) < _colMinSideRows ||
        _rowCount(right, boxes, yTol) < _colMinSideRows) {
      continue;
    }
    final textL = _nonDigitCount(left, texts);
    final textR = _nonDigitCount(right, texts);
    // 6. 页码列（几乎全是数字）不是正文栏。
    if (textL < _colMinSideText || textR < _colMinSideText) continue;
    if (1 - textL / left.length >= _colMaxDigitShare) continue;
    if (1 - textR / right.length >= _colMaxDigitShare) continue;
    // 7. 两侧 y 范围要并排（不是上下两段）。
    final lSpan = _ySpan(left, boxes);
    final rSpan = _ySpan(right, boxes);
    final overlap = math.min(lSpan[1], rSpan[1]) - math.max(lSpan[0], rSpan[0]);
    final shorter = math.min(lSpan[1] - lSpan[0], rSpan[1] - rSpan[0]);
    if (shorter <= 0 || overlap < _colMinYOverlap * shorter) continue;
    return g;
  }
  return null;
}

/// 0=左栏，1=右栏，2=跨栏块（例如居中的章标题）。
///
/// 跨栏块 = 同时越过栏缝左右两侧各 ≥ margin：右伸 ≥ margin 保证它不是左栏条目
/// （左栏再长也到不了 gutter[1]），左伸 ≥ margin 保证它不是右栏条目。
int _gutterSide(List<double> b, List<double> gutter, double x0, double x1) {
  final margin = math.max(_colSpanMarginMin, (x1 - x0) * _colSpanMarginFrac);
  if (gutter[0] - b[0] >= margin && b[2] - gutter[1] >= margin) return 2;
  final lw = gutter[0] - x0;
  final rw = x1 - gutter[1];
  final fl = lw > 0 ? math.max(0.0, math.min(b[2], gutter[0]) - b[0]) / lw : 0.0;
  final fr = rw > 0 ? math.max(0.0, b[2] - math.max(b[0], gutter[1])) / rw : 0.0;
  return fl >= fr ? 0 : 1;
}

double _medianHeight(List<List<double>> boxes) {
  final heights = boxes.map((b) => b[3] - b[1]).toList()..sort();
  return heights[heights.length ~/ 2];
}

int _rowCount(List<int> idx, List<List<double>> boxes, double yTol) {
  final cys = <double>[];
  for (final i in idx) {
    cys.add((boxes[i][1] + boxes[i][3]) / 2.0);
  }
  cys.sort();
  var rows = 0;
  double? last;
  for (final cy in cys) {
    if (last == null || cy - last > yTol) rows++;
    last = cy;
  }
  return rows;
}

int _nonDigitCount(List<int> idx, List<String> texts) {
  var n = 0;
  for (final i in idx) {
    final t = i < texts.length ? pyStrip(texts[i]) : '';
    if (!_pageNumSpan.hasMatch(t)) n++;
  }
  return n;
}

List<double> _ySpan(List<int> idx, List<List<double>> boxes) {
  var top = double.infinity;
  var bottom = -double.infinity;
  for (final i in idx) {
    top = math.min(top, boxes[i][1]);
    bottom = math.max(bottom, boxes[i][3]);
  }
  return <double>[top, bottom];
}

/// 按 y 顺序贪心聚行：|cy - 当前行均值| ≤ yTol 归入同一行。
///
/// 与 mergeLineSpans 原来的扫描完全一致（先按 y0、再按 x0、再按原序号排），
/// 单栏页走这里时输出逐行相同。
List<List<int>> _rowsByY(
  List<int> idx,
  List<List<double>> boxes,
  double yTol,
) {
  final order = idx.toList()
    ..sort((a, b) {
      final byY = boxes[a][1].compareTo(boxes[b][1]);
      if (byY != 0) return byY;
      final byX = boxes[a][0].compareTo(boxes[b][0]);
      if (byX != 0) return byX;
      return a.compareTo(b);
    });
  final rows = <List<int>>[];
  var cur = <int>[];
  double? curY;
  for (final i in order) {
    final cy = (boxes[i][1] + boxes[i][3]) / 2.0;
    if (curY == null || (cy - curY).abs() <= yTol) {
      cur.add(i);
      curY = curY == null ? cy : (curY * (cur.length - 1) + cy) / cur.length;
    } else {
      rows.add(cur);
      cur = <int>[i];
      curY = cy;
    }
  }
  if (cur.isNotEmpty) rows.add(cur);
  return rows;
}

/// 栏内成行：左栏全部行，然后右栏全部行（栏优先，不是行优先）。
List<List<int>> _columnMajorRows(
  List<int> idx,
  List<List<double>> boxes,
  List<double> gutter,
  double x0,
  double x1,
  double yTol,
) {
  final left = <int>[];
  final right = <int>[];
  for (final i in idx) {
    final s = _gutterSide(boxes[i], gutter, x0, x1);
    (s == 1 ? right : left).add(i);
  }
  return <List<int>>[
    ..._rowsByY(left, boxes, yTol),
    ..._rowsByY(right, boxes, yTol),
  ];
}

/// 把一页（或一个 content box）的 span 分组成「行」，顺序即阅读顺序。
///
/// 单栏页：与 mergeLineSpans 原来的 y 扫描逐行一致。
/// 双栏页：先把整页按 y 聚行；含跨栏块（居中的章标题、页眉「目录」）的行是
/// 「整宽行」，自己单独成行并把这页切成若干段；每段内部先吐左栏的行、再吐
/// 右栏的行——整页「先左栏后右栏」会让第 15 章的左栏后面接第 16 章的左栏，
/// 章序全乱。整宽行整行吐出，所以被 OCR 切成两个 span 的居中标题
/// （「17」+「／3D数字样机和仿真」）仍然是一条，不会散落到两栏里去。
///
/// 返回值是 boxes 的下标分组；组内不排序，调用方按 x 排即可。
List<List<int>> groupTocSpanRows(
  List<List<double>> boxes, {
  required List<String> texts,
  double yTolRatio = 0.6,
}) {
  final n = boxes.length;
  if (n == 0) return <List<int>>[];
  final yTol = _medianHeight(boxes) * yTolRatio;
  final gutter = detectTocColumnGutter(boxes, texts);
  if (gutter == null) {
    return _rowsByY(List<int>.generate(n, (i) => i), boxes, yTol);
  }

  var x0 = double.infinity;
  var x1 = -double.infinity;
  for (final b in boxes) {
    x0 = math.min(x0, b[0]);
    x1 = math.max(x1, b[2]);
  }
  final out = <List<int>>[];
  var band = <int>[];
  void flushBand() {
    if (band.isEmpty) return;
    out.addAll(_columnMajorRows(band, boxes, gutter, x0, x1, yTol));
    band = <int>[];
  }

  for (final row in _rowsByY(List<int>.generate(n, (i) => i), boxes, yTol)) {
    final wide = row.any((i) => _gutterSide(boxes[i], gutter, x0, x1) == 2);
    if (wide) {
      flushBand();
      out.add(row);
    } else {
      band.addAll(row);
    }
  }
  flushBand();
  return out;
}

/// 从一页目录的 SpanList 里提取条目。
///
/// 先按 y 合并同一行的 span（OCR 会把编号和标题切开），
/// 再从合并行里抠「编号 + 标题 + 右侧印刷页码」。
List<TocEntry> parseTocPage(Map<String, Object?>? spanList) {
  final lines = mergeLineSpans(spanList);
  if (lines.isEmpty) return <TocEntry>[];

  final xs = lines.map((ln) => ln.bboxPx[0]).toList();
  final sortedX = xs.toList()..sort();
  // Python: sorted_x[int(len * 0.8)] —— 第 80 百分位，不是中位数。
  final double? pageXMin = sortedX.length > 4
      ? sortedX[(sortedX.length * 0.8).floor()]
      : null;
  final maxX = xs.reduce(math.max);
  final double? rightZone = maxX != 0 ? maxX * 0.75 : null;

  final entries = <TocEntry>[];
  for (final ln in lines) {
    final text = pyStrip(ln.text);
    if (text.isEmpty || _noise.hasMatch(text)) continue;
    var compact = text.replaceAll(' ', '');
    final num = normNum(compact);
    if (num == null) continue;
    // 右侧页码：该行最末 part 若是纯数字，且 x 偏右。
    int? printPage;
    if (ln.parts.isNotEmpty) {
      final tail = ln.parts.last;
      final tt = pyStrip(tail.text);
      final inRight =
          (rightZone != null && tail.x0 >= rightZone) ||
          (pageXMin != null && tail.x0 >= pageXMin * 0.9);
      if (_digitsOnly.hasMatch(tt) && inRight) {
        printPage = _numToInt(tt);
        compact = compact.substring(
          0,
          math.max(0, compact.length - tt.length),
        );
      }
    }
    // 层级
    final head6 = compact.substring(0, math.min(6, compact.length));
    int level;
    if (compact.startsWith('第') && head6.contains('章')) {
      level = 1;
    } else if (compact.startsWith('习题')) {
      level = 2;
    } else if (compact.startsWith('附录')) {
      level = 1;
    } else {
      level = math.min('.'.allMatches(num).length + 1, 3);
    }
    // 标题：剥掉编号前缀
    final m = _titlePattern.firstMatch(compact);
    var title = m == null ? compact : compact.substring(m.end);
    // 剥掉章号被 OCR 拆开的前缀（如 "第 1 章 xxx" -> compact 变 "1xxx"）
    title = title.replaceFirst(_leadingDigits, '');
    title = title.replaceFirst(_leadingChapterMark, '');
    title = pyStripChars(title, ' ·.．、，,、');
    if (title.isEmpty) title = compact;
    // 章号显示：OCR 常把「第1章」拆成「1」，这里补回可读形式
    final String display;
    if (level == 1 && compact.startsWith('第') && head6.contains('章')) {
      display = '第' + num + '章';
    } else if (compact.startsWith('习题')) {
      display = '习题' + num;
    } else if (compact.startsWith('附录')) {
      display = '附录' + num;
    } else {
      display = num;
    }
    final fullTitle = title.isEmpty ? display : pyStrip(display + ' ' + title);
    entries.add(
      TocEntry(
        title: fullTitle,
        num: num,
        levelHint: level,
        printPage: printPage,
        // 合并行 bbox 一并带出：写目录页内链时直接用这一行的位置算点击区。
        bboxPx: ln.bboxPx,
      ),
    );
  }
  return entries;
}

/// 目录页关键字（强）：归一化（去掉**所有**空白 + 小写 + 去首尾标点）后按子串匹配。
///
/// 原来只认「目录」二字（旧实现 replaceAll(' ', '').contains('目录')），
/// 英/法文书的标准 Contents 页全部漏掉（实测 30 本里 14 本因此 0 条目）。
/// 这里补齐多语种；并把「去空白」从只去 ASCII 空格改成去所有 Unicode 空白
/// （全角 U+3000、不间断空格 U+00A0 都算），否则「目　录」匹配不上。
const List<String> _tocKeywordsStrong = <String>[
  '目录',
  '目次',
  '目錄',
  'tableofcontents',
];

/// 目录页关键字（弱）：只认「独立成一块 span 的标题」。
///
/// contents / index / inhalt 这类词在正文里太常见（「the contents of…」「见索引」），
/// 用子串匹配会把正文页误判成目录页（实测《宏观经济学二十五讲》p26/p32 因此中招）。
/// 目录标题一定独立成块，所以要求**某一块 span 归一化后正好等于关键字**，
/// 而不是整页文本里出现这个词。
final Set<String> _weakTocKeywords = <String>{
  'contents',
  'index',
  'sommaire',
  'inhalt',
  'содержание',
  'índice',
};

/// 归一化：去掉所有 Unicode 空白、去首尾非字母数字、转小写。
String _normTocText(String text) {
  var t = text.replaceAll(RegExp(r'\s+', unicode: true), '');
  t = t.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
  t = t.replaceFirst(RegExp(r'[^\p{L}\p{N}]+$', unicode: true), '');
  return t.toLowerCase();
}

/// 这一页的正文里有没有目录页关键字（强 + 弱）。
bool _hasTocKeyword(Object? page) {
  if (page is! Map) return false;
  final spans = page['spans'];
  if (spans is! List) return false;
  final strong = StringBuffer();
  for (final s in spans) {
    if (s is! Map) continue;
    final t = s['text'];
    if (t is String) strong.write(_normTocText(t));
  }
  final norm = strong.toString();
  for (final k in _tocKeywordsStrong) {
    if (norm.contains(k)) return true;
  }
  // 弱关键字只认「独立成一块 span 的标题」：正文句子归一化后是整句，不会等于关键字。
  for (final s in spans) {
    if (s is! Map) continue;
    final t = s['text'];
    if (t is! String) continue;
    if (_weakTocKeywords.contains(_normTocText(t))) return true;
  }
  return false;
}

/// 在前 [maxScan] 页里找目录页。返回页序号列表。
///
/// **续页传播**（源码 find_toc_pages 没有，是我们补的）：目录常常跨页，而第二页
/// 起不再印「目录」二字 —— 《叙事的虚构性》（465 页）目录跨 pdf p11–p12，p12
/// 只有 6 条「443／译者后记」这样的条目，于是「第二十章~第二十三章 / 索引 /
/// 译者后记」6 条整体丢失（30 条 vs 24 条）。
///
/// 所以紧跟已确认目录页的下一页，只要版面确实像目录页（[_isTocStylePage]）也算
/// 目录页，并可继续往后传播 [maxContinuation] 页。
List<int> findTocPages(
  List<Object?> spansByPage, {
  int maxScan = 60,
  int maxContinuation = 5,
}) {
  final pages = <int>[];
  final n = spansByPage.length;
  final limit = math.min(maxScan, n);
  final quickLimit = math.min(20, limit);

  void scan(int from, int to, bool keywordAllowed) {
    for (var i = from; i < to; i++) {
      final sl = spansByPage[i];
      if (sl is! Map) continue;
      final keyword = keywordAllowed && _hasTocKeyword(sl);
      final style = _isTocStylePage(sl, strict: true);
      if (keyword || style) pages.add(i);
    }
  }

  // 第一阶段：前 20 页，关键字与几何都算。目录几乎都在书前部。
  scan(0, quickLimit, true);
  // 第二阶段：前 20 页没找到时才放宽到 maxScan；这一阶段只用几何特征 ——
  // 关键字在正文里太容易误伤（「商品目录」这种词组会让整页命中）。
  if (pages.isEmpty) scan(quickLimit, limit, false);

  if (pages.isEmpty || maxContinuation <= 0) return pages;

  // 续页传播：从每个已确认目录页往后走，版面像目录页就算目录页。
  final found = <int>{...pages};
  for (final confirmed in pages) {
    var cur = confirmed;
    for (var k = 0; k < maxContinuation; k++) {
      final next = cur + 1;
      if (next >= spansByPage.length) break;
      if (!found.contains(next)) {
        if (!_isTocStylePage(spansByPage[next])) break;
        found.add(next);
      }
      cur = next;
    }
  }
  final out = found.toList()..sort();
  return out;
}

/// 目录页版面的只读判据：给 toc_add 的「提前停止扫页」复用同一份启发式，
/// 免得早退条件和 findTocPages 的判断口径慢慢漂成两套。
///
/// [strict] 与 findTocPages 内部一致：strict 要求「≥8 行、≥8 行以页码收尾、
/// 命中占比 ≥0.7」，宽松档只要 3 行 / 0.6。早退**只认 strict** —— 宽松档连
/// 「正文里偶尔几行以数字收尾」都算，拿它决定「不用再往后扫了」会漏掉真目录。
bool looksLikeTocPage(Object? page, {bool strict = true}) =>
    page is Map && _isTocStylePage(page, strict: strict);

/// 「行首页码 + 分隔符」：本书目录是 `341／第二十章 …`（页码在左，／分隔）。
final RegExp _tocHeadSepNum = RegExp(r'^\p{Nd}{1,4}\s*[/／]', unicode: true);

/// 「行尾页码」的一块 span：纯数字，或点号/省略号/间隔号引导的数字
/// （`341`、`……341`、`·16`、`.··42`）。**只用来判这一行的末尾是不是页码**，
/// 不像 [parseTocPage] 那样要求 \p{Nd} 贴住行末。
final RegExp _tocTailNumSpan = RegExp(r'^[.．·…]*\p{Nd}{1,4}$', unicode: true);

/// 「行尾 `/页码`」：标题与页码**粘在同一个 span** 里，中间用斜线分隔
/// （`第七章英文翻译中的最后一步：定状的汉化/30`）。
///
/// **源码 toc_forge 没有这条，是我们的改进**（它连续页传播都没有）。
/// 原来的两条判据都要求页码自己占一块——「行首 页码／」或「行尾独立数字 span」，
/// 而 OCR 常把标题和页码并进同一个 span，于是判据一行都命中不了。
/// 实测《英文观止》（193 页）目录 p8 整页 23 行全是这种排版：命中数不够门槛，续页
/// 传播在 p8 断掉、整页丢，只解析出 19 条（应有 41 条），内链同样只有 19/41。
/// 补上这条后 p8 命中 22/23 = 95.7%（唯一的漏是页脚那块孤立的 `VI`），
/// tocPages 从 [7] 变 [7,8]，条目 19 -> 41。
final RegExp _tocTailSepNum = RegExp(r'[/／]\s*\p{Nd}{1,4}$', unicode: true);

/// 「像目录页」的行占比门槛。取 60% 而不是 50%，是因为正文页也常有几行以数字
/// 结尾（脚注号、公式号、图表编号）。
///
/// 这个值**不是**为某一本书调出来的（没有为了 p21 的 57.6% 去降门槛）：改成按行
/// 统计后 p21 自己就到了 92.9%，原门槛 60% 一个字都不用动。真书实测
/// 《宏观经济学二十五讲》：目录页 p17..p21 = 81.8 / 97.4 / 97.4 / 97.4 / 92.9%；
/// 全书非目录页里最高是 p270 = 60.5%，其余 490 页都不超过 57.9%。
/// 也就是说正文页与门槛之间只剩 0.5 个百分点的余量，靠的是「续页只从已确认目录页
/// 往后一格一格走」——p270 前面是正文页，走不到它。另外三本真书（465 / 348 / 348
/// 页）在新口径下的续页判定结果一字未变（p21 是唯一变化的一页），
/// 数据见 ocr_test/bin/toc_diag_regress.dart。
const double _tocStyleRatio = 0.6;

/// 独立判定目录页（不依赖关键字）时的占比门槛。比 [_tocStyleRatio] 更严：
/// 正文/索引页里也有高占比的（book_rapid p345/p346 = 0.71/0.72），只在
/// 「已确认目录页之后的续页」里才允许用宽松门槛。
const double _tocStyleRatioStrict = 0.7;

/// 这一页的版面像不像目录页（只用于续页传播）。
///
/// **这是我们的改进，源码 find_toc_pages 里没有续页传播，也就没有这个判据。**
///
/// 为什么要改判据：最初的版本按「span」统计——一个 span 自己以数字结尾才算
/// 页码行。但排版会把「标题」和「页码」切成**两个独立 span**（标题 span 不以
/// 数字结尾），于是同一行的两半只被算成 0 个命中，比例被腰斩。本书目录最后
/// 一页（p21）就是这样：按 span 算 19/33 = 57.6%（< 60%，整页丢掉，少 13 条
/// 目录条目：24.2 起直到出版后记），按行算 13/14 = 92.9%——同一页、同一份数据，
/// 只是统计单位不同。
///
/// 所以改成**按行**统计（行 = [mergeLineSpans] 合并后的合并行），一条行的判定：
///   1. 行首是「页码 + ／」这种页码在左的老式排版（[_tocHeadSepNum]，本书另一本
///      书《叙事的虚构性》就是 `341／第二十章`）；或
///   2. 行内**最后两个 span** 里只要有一个是「纯数字 / 点号+数字」
///      （[_tocTailNumSpan]）——留着「倒数第二个」是为了容忍 OCR 把页码后面的
///      小块（`·`、页边记号）单独切成一个尾部 span；或
///   3. 整行文本以「/页码」「／页码」收尾（[_tocTailSepNum]）——标题与页码粘在
///      同一个 span 里的排版（《英文观止》p8），页码不独立成块，前两条都看不到。
/// 命中行数 / 行数 >= [_tocStyleRatio] 且至少有 3 行才算目录页（行太少不足以下
/// 判断，正文页第一段往往只有两三行）。
bool _isTocStylePage(Object? page, {bool strict = false}) {
  if (page is! Map) return false;
  final rawSpans = page['spans'];
  if (rawSpans is! List) return false;
  // mergeLineSpans 收 Map<String, Object?>；把键拷成字符串，容忍测试里的
  // Map<dynamic, dynamic>（jsonDecode 出来的是 Map<String, dynamic>，本就要拷）。
  final pageMap = <String, Object?>{};
  page.forEach((k, v) {
    if (k is String) pageMap[k] = v;
  });
  final lines = mergeLineSpans(pageMap, columns: false);
  // strict = 独立判定目录页（不依赖已确认的关键字页）：要求行数、命中行数与
  // 占比都更高，避免正文里「几行以数字结尾」的小节或索引页被误判。门槛不是为
  // 某一本书调出来的：真书目录页实测 0.86–0.97（book_rapid p9–12、b1 p7–8、
  // b2 p17–18、book1 p17–21、book3 p11–12），正文页在书前 60 页里最高 0.61。
  final minLines = strict ? 8 : 3;
  final minHits = strict ? 8 : 0;
  final ratio = strict ? _tocStyleRatioStrict : _tocStyleRatio;
  if (lines.length < minLines) return false;
  var hit = 0;
  for (final line in lines) {
    final texts = <String>[
      for (final part in line.parts)
        if (pyStrip(part.text).isNotEmpty) pyStrip(part.text),
    ];
    if (texts.isEmpty) continue;
    if (_tocHeadSepNum.hasMatch(texts.first)) {
      hit++;
      continue;
    }
    if (_tocTailNumSpan.hasMatch(texts.last)) {
      hit++;
      continue;
    }
    // 整行文本以「/页码」收尾（页码与标题粘在同一个 span 里）。判据落在**整行**
    // 而不是尾块上，因为这种排版下页码根本不是独立的一块。
    if (_tocTailSepNum.hasMatch(texts.join())) {
      hit++;
      continue;
    }
    if (texts.length >= 2 && _tocTailNumSpan.hasMatch(texts[texts.length - 2])) {
      hit++;
      continue;
    }
    // 整行以数字收尾（页码与标题粘在同一块里，中间没有任何分隔符）。
    // 这条是为「碎片已合并成一整行」准备的：合并后 texts 只剩一块
    // 「第二章材料与方法15」，前三条判据全部落空，目录页会被判成正文页。
    // 误伤由 minLines/minHits/ratio 兜住（正文行很少整页 8 行都以数字收尾）。
    if (_tocTailBareDigits.hasMatch(texts.join())) {
      hit++;
    }
  }
  return hit >= minHits && hit / lines.length >= ratio;
}

/// 整行以 1-4 位数字收尾（无分隔符），用于标题与页码已合并成一个 span 的目录页。
final RegExp _tocTailBareDigits = RegExp(r'\p{Nd}{1,4}$', unicode: true);

final RegExp _junkTitle = RegExp(
  r'^([a-z]{3}\p{Nd}*\.pdg|!\p{Nd}+\.pdg|\p{Nd}+|page[_\-]?\p{Nd}*)$',
  unicode: true,
  caseSensitive: false,
);

/// 判断书签标题是否垃圾（扫描文件名、纯页码等）。
bool isJunkTitle(String? title) {
  final t = pyStrip(title ?? '');
  if (t.isEmpty) return true;
  if (_junkTitle.hasMatch(t)) return true;
  final low = t.toLowerCase();
  const suffixes = <String>[
    '.pdg',
    '.pdf',
    '.png',
    '.jpg',
    '.jpeg',
    '.tif',
    '.tiff',
  ];
  for (final s in suffixes) {
    if (low.endsWith(s)) return true;
  }
  return false;
}

/// 清洗扁平书签列表。
///
/// 1. 删除垃圾标题（.pdg 文件名、纯页码）
/// 2. 重新编号 level，避免删完出现 L1 -> L3 跳级
List<TocNode> cleanOutline(List<TocNode> nodes) {
  if (nodes.isEmpty) return <TocNode>[];
  final kept = nodes.where((n) => !isJunkTitle(n.title)).toList();
  if (kept.isEmpty) return <TocNode>[];
  final out = <TocNode>[];
  final stack = <int>[];
  for (final n in kept) {
    while (stack.isNotEmpty && stack.last >= n.level) {
      stack.removeLast();
    }
    final newLevel = stack.length + 1;
    stack.add(n.level);
    out.add(TocNode(n.title, math.min(newLevel, 6), page: n.page));
  }
  return out;
}

/// 删除跳转到同一页的冗余书签，只保留第一个。
List<TocNode> dedupePages(List<TocNode> nodes) {
  if (nodes.isEmpty) return <TocNode>[];
  final seen = <int>{};
  final out = <TocNode>[];
  for (final n in nodes) {
    final page = n.page;
    if (page == null) {
      out.add(n);
      continue;
    }
    if (seen.contains(page)) continue;
    seen.add(page);
    out.add(n);
  }
  return out;
}
