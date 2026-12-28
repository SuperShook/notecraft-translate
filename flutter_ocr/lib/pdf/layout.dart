import 'dart:math' as math;
// 纯 Dart 移植：src/ocrpdf/inject/_geom.py 与 _layout.py 的语义等价实现。
// 不依赖 Flutter / dart:ui，因此可以在纯 dart 或 flutter test 下逐值对账。

/// Python 常量 V_SIZE_RATIO：字号相对 bbox 高度的比例。
const double kVSizeRatio = 1.0;

/// Python 常量 _MIN_SIZE_PT。
const double kMinSizePt = 0.5;

/// Python 调用点 layout_span(..., max_stretch_ratio=3.0) 的默认值。
const double kMaxStretchRatio = 3.0;

/// 契约 3.1：scale = dpi / 72；pt = px / scale。
double pxToPt(double valuePx, double dpi) {
  if (dpi <= 0) {
    throw ArgumentError.value(dpi, 'dpi', 'dpi must be positive');
  }
  return valuePx * 72.0 / dpi;
}

/// 显示尺寸（pt）。
class DisplaySize {
  const DisplaySize(this.widthPt, this.heightPt);

  final double widthPt;
  final double heightPt;

  @override
  String toString() =>
      'DisplaySize(' + widthPt.toString() + ', ' + heightPt.toString() + ')';
}

/// rot=0/180 与 MediaBox 同向；rot=90/270 宽高互换。
DisplaySize expectedDisplaySize(int rotation, List<double> mediaBox) {
  final w = mediaBox[2] - mediaBox[0];
  final h = mediaBox[3] - mediaBox[1];
  final rot = rotation % 360;
  switch (rot) {
    case 0:
    case 180:
      return DisplaySize(w, h);
    case 90:
    case 270:
      return DisplaySize(h, w);
  }
  throw ArgumentError.value(
      rotation, 'rotation', 'unsupported /Rotate (expected 0/90/180/270)');
}

/// 契约 3.2 的嫁接矩阵 M = [a b c d e f]：
/// (x_bu, y_bu) -> (a*x_bu + c*y_bu + e, b*x_bu + d*y_bu + f)。
/// 末尾叠加 MediaBox 原点平移。
List<double> displayToUserMatrix(int rotation, List<double> mediaBox) {
  final w = mediaBox[2] - mediaBox[0];
  final h = mediaBox[3] - mediaBox[1];
  final rot = rotation % 360;
  final List<double> m;
  switch (rot) {
    case 0:
      m = <double>[1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
    case 90:
      m = <double>[0.0, 1.0, -1.0, 0.0, w, 0.0];
    case 180:
      m = <double>[-1.0, 0.0, 0.0, -1.0, w, h];
    case 270:
      m = <double>[0.0, -1.0, 1.0, 0.0, 0.0, h];
    default:
      throw ArgumentError.value(
          rotation, 'rotation', 'unsupported /Rotate (expected 0/90/180/270)');
  }
  m[4] += mediaBox[0];
  m[5] += mediaBox[1];
  return m;
}

// ---------------------------------------------------------------------------
// East Asian Width（EAW）表
//
// Dart 没有内置 EAW 属性（dart:core 与 dart:ui 都不提供），Python 侧用
// unicodedata.east_asian_width(ch) in ("W", "F") 判定。这里把该判定结果整表内联：
// 下面的区间由 Python 3.12 的 unicodedata（Unicode 15.0.0）逐码位枚举得到，
// 是该版本下全部 W 与 F 码位区间，共 121 段，用二分查找。
//
// 已知偏差：只与生成时的 Unicode 版本 15.0.0 对齐。日后 Unicode 新增或改判的码位
// （多为 emoji 与 CJK 扩展块）在本表中会与更新版本的 Python 不一致；对扫描中文文本
// （U+4E00-U+9FFF 等）无影响，因为契约硬编码区间已单独覆盖，EAW 只是补充项。
// ---------------------------------------------------------------------------
const List<List<int>> _eawWideRanges = <List<int>>[
  [0x1100, 0x115F], [0x231A, 0x231B], [0x2329, 0x232A], [0x23E9, 0x23EC],
  [0x23F0, 0x23F0], [0x23F3, 0x23F3], [0x25FD, 0x25FE], [0x2614, 0x2615],
  [0x2648, 0x2653], [0x267F, 0x267F], [0x2693, 0x2693], [0x26A1, 0x26A1],
  [0x26AA, 0x26AB], [0x26BD, 0x26BE], [0x26C4, 0x26C5], [0x26CE, 0x26CE],
  [0x26D4, 0x26D4], [0x26EA, 0x26EA], [0x26F2, 0x26F3], [0x26F5, 0x26F5],
  [0x26FA, 0x26FA], [0x26FD, 0x26FD], [0x2705, 0x2705], [0x270A, 0x270B],
  [0x2728, 0x2728], [0x274C, 0x274C], [0x274E, 0x274E], [0x2753, 0x2755],
  [0x2757, 0x2757], [0x2795, 0x2797], [0x27B0, 0x27B0], [0x27BF, 0x27BF],
  [0x2B1B, 0x2B1C], [0x2B50, 0x2B50], [0x2B55, 0x2B55], [0x2E80, 0x2E99],
  [0x2E9B, 0x2EF3], [0x2F00, 0x2FD5], [0x2FF0, 0x2FFB], [0x3000, 0x303E],
  [0x3041, 0x3096], [0x3099, 0x30FF], [0x3105, 0x312F], [0x3131, 0x318E],
  [0x3190, 0x31E3], [0x31F0, 0x321E], [0x3220, 0x3247], [0x3250, 0x4DBF],
  [0x4E00, 0xA48C], [0xA490, 0xA4C6], [0xA960, 0xA97C], [0xAC00, 0xD7A3],
  [0xF900, 0xFAFF], [0xFE10, 0xFE19], [0xFE30, 0xFE52], [0xFE54, 0xFE66],
  [0xFE68, 0xFE6B], [0xFF01, 0xFF60], [0xFFE0, 0xFFE6], [0x16FE0, 0x16FE4],
  [0x16FF0, 0x16FF1], [0x17000, 0x187F7], [0x18800, 0x18CD5], [0x18D00, 0x18D08],
  [0x1AFF0, 0x1AFF3], [0x1AFF5, 0x1AFFB], [0x1AFFD, 0x1AFFE], [0x1B000, 0x1B122],
  [0x1B132, 0x1B132], [0x1B150, 0x1B152], [0x1B155, 0x1B155], [0x1B164, 0x1B167],
  [0x1B170, 0x1B2FB], [0x1F004, 0x1F004], [0x1F0CF, 0x1F0CF], [0x1F18E, 0x1F18E],
  [0x1F191, 0x1F19A], [0x1F200, 0x1F202], [0x1F210, 0x1F23B], [0x1F240, 0x1F248],
  [0x1F250, 0x1F251], [0x1F260, 0x1F265], [0x1F300, 0x1F320], [0x1F32D, 0x1F335],
  [0x1F337, 0x1F37C], [0x1F37E, 0x1F393], [0x1F3A0, 0x1F3CA], [0x1F3CF, 0x1F3D3],
  [0x1F3E0, 0x1F3F0], [0x1F3F4, 0x1F3F4], [0x1F3F8, 0x1F43E], [0x1F440, 0x1F440],
  [0x1F442, 0x1F4FC], [0x1F4FF, 0x1F53D], [0x1F54B, 0x1F54E], [0x1F550, 0x1F567],
  [0x1F57A, 0x1F57A], [0x1F595, 0x1F596], [0x1F5A4, 0x1F5A4], [0x1F5FB, 0x1F64F],
  [0x1F680, 0x1F6C5], [0x1F6CC, 0x1F6CC], [0x1F6D0, 0x1F6D2], [0x1F6D5, 0x1F6D7],
  [0x1F6DC, 0x1F6DF], [0x1F6EB, 0x1F6EC], [0x1F6F4, 0x1F6FC], [0x1F7E0, 0x1F7EB],
  [0x1F7F0, 0x1F7F0], [0x1F90C, 0x1F93A], [0x1F93C, 0x1F945], [0x1F947, 0x1F9FF],
  [0x1FA70, 0x1FA7C], [0x1FA80, 0x1FA88], [0x1FA90, 0x1FABD], [0x1FABF, 0x1FAC5],
  [0x1FACE, 0x1FADB], [0x1FAE0, 0x1FAE8], [0x1FAF0, 0x1FAF8], [0x20000, 0x2FFFD],
  [0x30000, 0x3FFFD],
];

bool _inEawWide(int cp) {
  var lo = 0;
  var hi = _eawWideRanges.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final r = _eawWideRanges[mid];
    if (cp < r[0]) {
      hi = mid - 1;
    } else if (cp > r[1]) {
      lo = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}

/// Python 端 _is_cjk(ch)：契约硬编码区间 + EAW 为 W/F 的码位。
bool isCjkCodePoint(int cp) {
  return (cp >= 0x4E00 && cp <= 0x9FFF) ||
      (cp >= 0x3400 && cp <= 0x4DBF) ||
      (cp >= 0xF900 && cp <= 0xFAFF) ||
      (cp >= 0x3000 && cp <= 0x303F) ||
      (cp >= 0xFF00 && cp <= 0xFFEF) ||
      _inEawWide(cp);
}

/// Python 端 str.isspace() 的等价判定。
///
/// Dart 的 String.trim() 用的是另一套集合（不含 U+001C-U+001F、U+0085），所以这里
/// 按 CPython 的口径逐个列出，保证 clean_span_text 在控制字符上也与 Python 一致。
bool pyIsSpace(int cp) {
  if (cp >= 0x09 && cp <= 0x0D) return true; // TAB LR VT FF CR
  if (cp >= 0x1C && cp <= 0x1F) return true; // FS GS RS US
  return cp == 0x20 ||
      cp == 0x85 || // NEL
      cp == 0xA0 || // NBSP
      cp == 0x1680 || // OGHAM SPACE MARK
      (cp >= 0x2000 && cp <= 0x200A) ||
      cp == 0x2028 ||
      cp == 0x2029 ||
      cp == 0x202F ||
      cp == 0x205F ||
      cp == 0x3000; // IDEOGRAPHIC SPACE
}

const int _ideographicSpace = 0x3000;

/// 去掉**两个 CJK 字符之间**的空格（WinOCR 逐字带空格的系统性缺陷），
/// 其余空白串按 Python 的 " ".join(text.split()) 归一为单个半角空格。
String cleanSpanText(String text) {
  if (text.isEmpty) return '';
  final runes = text.runes.toList(growable: false);
  final out = <int>[];
  for (var i = 0; i < runes.length; i++) {
    final cp = runes[i];
    if (pyIsSpace(cp) || cp == _ideographicSpace) {
      var prev = 0;
      for (var j = i - 1; j >= 0; j--) {
        final c = runes[j];
        if (!pyIsSpace(c) && c != _ideographicSpace) {
          prev = c;
          break;
        }
      }
      var next = 0;
      for (var j = i + 1; j < runes.length; j++) {
        final c = runes[j];
        if (!pyIsSpace(c) && c != _ideographicSpace) {
          next = c;
          break;
        }
      }
      if (prev != 0 && next != 0 && isCjkCodePoint(prev) && isCjkCodePoint(next)) {
        continue;
      }
      out.add(0x20);
      continue;
    }
    out.add(cp);
  }

  final buf = StringBuffer();
  var pendingSpace = false;
  for (final cp in out) {
    if (pyIsSpace(cp)) {
      pendingSpace = buf.isNotEmpty;
      continue;
    }
    if (pendingSpace) {
      buf.write(' ');
      pendingSpace = false;
    }
    buf.writeCharCode(cp);
  }
  return buf.toString();
}

/// 一个字符在**显示空间、y 向上**里的绝对位置（Python 端 GlyphPlacement）。
class GlyphPlacement {
  const GlyphPlacement({
    required this.ch,
    required this.xBu,
    required this.yBu,
    required this.sizePt,
  });

  final String ch;
  final double xBu;
  final double yBu;
  final double sizePt;

  @override
  String toString() =>
      'GlyphPlacement(' + ch + ', x_bu=' + xBu.toString() + ', y_bu=' +
      yBu.toString() + ', size_pt=' + sizePt.toString() + ')';
}

/// Python 端 FontSubset 在排版时只用到两个能力：1/1000 em 宽度、1/1000 em 下伸。
abstract class GlyphMeter {
  /// 该字符的 1/1000 em 宽度（整数，与 Python 的 width1000 一致）。
  int width1000(String ch);

  /// 1/1000 em 的下伸值（通常为负），即 Python 的 subset.descent1000。
  int get descent1000;
}

/// Python 内置 round() 的语义：四舍六入，**恰好 .5 时向偶数取整**。
/// Dart 的 num.round() 是 .5 远离零取整，与 Python 不同；字体度量换算必须用这个。
int pyRound(double value) {
  if (value.isNaN || value.isInfinite) {
    throw ArgumentError.value(value, 'value', 'cannot round');
  }
  final floor = value.floorToDouble();
  final frac = value - floor;
  if (frac > 0.5) return floor.toInt() + 1;
  if (frac < 0.5) return floor.toInt();
  return floor.toInt().isEven ? floor.toInt() : floor.toInt() + 1;
}

double _asDouble(Object? v) => v is num ? v.toDouble() : 0.0;

List<double> _bboxOf(Map<String, dynamic> span, {bool useMeasured = false}) {
  // Optional raster-measured geometry affects only invisible text placement.
  // Older spans and all ineligible lines keep their original detection box.
  final measured = span['text_layer_bbox_px'];
  final validMeasured = useMeasured && measured is List && measured.length == 4 &&
      measured.every((v) => v is num && v.isFinite) &&
      measured[2] > measured[0] && measured[3] > measured[1];
  final raw = validMeasured ? measured : span['bbox_px'] ?? span['bboxPx'];
  if (raw is List && raw.length >= 4) {
    return <double>[
      _asDouble(raw[0]),
      _asDouble(raw[1]),
      _asDouble(raw[2]),
      _asDouble(raw[3]),
    ];
  }
  return const <double>[0.0, 0.0, 0.0, 0.0];
}

/// 把一个 span 展开成逐字绝对位置（显示空间、y 向上）。
///
/// 与 Python 端 layout_span 逐行等价：
///   size = max(box_h * 1.0, 0.5)
///   natural = sum(width1000(ch) * size / 1000)
///   k = box_w / natural；若 k > maxStretchRatio 则 k = 1.0（退回自然宽度 + 左对齐）
///   descent_frac = -descent1000 / 1000；baseline_td = y1 - descent_frac * size
///   y_bu = display_h_pt - baseline_td
///   x 从 x0 起，每字 x += w * k
List<GlyphPlacement> layoutSpan(
  Map<String, dynamic> span, {
  required double dpi,
  required double displayHeightPt,
  required GlyphMeter meter,
  double maxStretchRatio = kMaxStretchRatio,
}) {
  final rawText = span['text'];
  final text = cleanSpanText(rawText is String ? rawText : '');
  if (text.isEmpty) return const <GlyphPlacement>[];

  final useMeasured = span['text_layer_bbox_px'] != null &&
      text.runes.every((cp) => meter.width1000(String.fromCharCode(cp)) == 1000);
  final bbox = _bboxOf(span, useMeasured: useMeasured);
  var x0 = pxToPt(bbox[0], dpi);
  // 行首对正：det 框的左缘常比真实文字左缘多留一段空白（实测 6pt 量级），
  // 整行于是整体左移，每行第一个字最明显。OCR 层量出「首字墨迹相对框左缘的
  // 偏移」存进 text_layer_lead_px，这里把它加回去。只影响有该字段的行。
  final leadRaw = span['text_layer_lead_px'];
  if (leadRaw is num && leadRaw.isFinite && leadRaw > 0) {
    x0 += pxToPt(leadRaw.toDouble(), dpi);
  }


  var y0 = pxToPt(bbox[1], dpi);
  var x1 = pxToPt(bbox[2], dpi);
  var y1 = pxToPt(bbox[3], dpi);
  // 真实字高：用 span 里量好的「有墨迹的垂直范围」（像素）覆盖 bbox 的 y0/y1。
  //
  // 字号原来直接取 det 框高（unclipRatio 2.0 扩张过）。实测原生排版页：
  // 行距 14.40pt，而字号 14.57pt —— 字号比行距还大，相邻行的字形 bbox 垂直重叠，
  // PDFium 与阅读器无法可靠分行，表现就是「选中乱跑、闪烁」。
  // 换成墨迹范围后字号 ≈ 11.7pt（比 0.80），与 rapidocr 的 0.79 同档。
  // 真实字高：用 span 里量好的墨迹垂直范围覆盖 y0/y1（字号与基线一起用）。
  //
  // 实测四种方案后选定「覆盖 y0/y1」：它的位置精度最好（p90 2.70、英文 0.16、
  // 标点 0.46），因为基线贴合墨迹。而「只改字号、不动基线」会让基线留在 det 框上，
  // 精度反而降到 p90 4.04。
  //
  // det 框跨行的异常行由 _measureTextHeight 内部自适应处理（见那边的注释）。
  final vspanRaw = span['text_layer_vspan_px'];
  if (vspanRaw is List &&
      vspanRaw.length == 2 &&
      vspanRaw[0] is num &&
      vspanRaw[1] is num) {
    final vt = pxToPt((vspanRaw[0] as num).toDouble(), dpi);
    final vb = pxToPt((vspanRaw[1] as num).toDouble(), dpi);
    if (vb > vt) {
      y0 = vt;
      y1 = vb;
    }
  }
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

  var boxW = x1 - x0;
  var boxH = y1 - y0;
  if (boxH <= 0 || boxW <= 0) return const <GlyphPlacement>[];

  // 四边形（det 原始 4 点，顺序 tl,tr,br,bl，像素）：有就用两条边的长度。
  // 斜行取外接矩形会把高度放大 W·sinθ + H·cosθ（宽 400pt / 高 11pt / 0.5° 时
  // 约 14.5pt vs 11pt，多 32%），字号跟着错。|bl−tl| 才是真实行高，|tr−tl| 是真实长度。
  final quadRaw = span['points_px'];
  if (quadRaw is List && quadRaw.length == 8 && quadRaw.every((v) => v is num && v.isFinite)) {
    final q = <double>[for (final v in quadRaw) (v as num).toDouble()];
    double qx(int i) => pxToPt(q[i * 2], dpi);
    double qy(int i) => pxToPt(q[i * 2 + 1], dpi);
    final tlX = qx(0), tlY = qy(0), trX = qx(1), trY = qy(1), blX = qx(3), blY = qy(3);
    final trueW = _hypot(trX - tlX, trY - tlY);
    final trueH = _hypot(blX - tlX, blY - tlY);
    if (trueW > 0 && trueH > 0 && trueW <= boxW * 1.6 && trueH <= boxH * 1.6) {
      boxW = trueW;
      boxH = trueH;
    }
  }

  final size = boxH * kVSizeRatio > kMinSizePt ? boxH * kVSizeRatio : kMinSizePt;

  final chars = text.runes.map(String.fromCharCode).toList(growable: false);
  final widths = <double>[
    for (final ch in chars) meter.width1000(ch) * size / 1000.0,
  ];
  var natural = 0.0;
  for (final w in widths) {
    natural += w;
  }

  var k = 1.0;
  if (natural > 0) {
    k = boxW / natural;
    if (k > maxStretchRatio) {
      // 单字行 / 过宽行框：拉伸会把字距拉爆，退回自然宽度 + 左对齐。
      k = 1.0;
    }
  }

  // 基线：bbox 底边往上收一个 descent，使字形墨迹落在 bbox 内。
  final descentFrac = -meter.descent1000 / 1000.0;
  final baselineTd = y1 - descentFrac * size;
  final yBu = displayHeightPt - baselineTd;

  final out = <GlyphPlacement>[];
  var x = x0;
  for (var i = 0; i < chars.length; i++) {
    out.add(GlyphPlacement(ch: chars[i], xBu: x, yBu: yBu, sizePt: size));
    x += widths[i] * k;
  }
  return out;
}
double _hypot(double a, double b) => math.sqrt(a * a + b * b);
