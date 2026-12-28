// text_match.dart
// 选区 ↔ 块 的对齐打分（照 zmt packages/core/src/align/matcher.ts 与 pdfjsBlocks 的 norm1000）。
// 纯函数、无依赖：normalizeText（连字/连字符断行/小写/去标点）+ 包含度 + 3-gram Dice + bbox 重叠率；
// norm1000（0..1000 整数比，抗 DPI/缩放/旋转）双向换算。
library;

const Map<String, String> _ligatures = <String, String>{
  '\uFB00': 'ff',
  '\uFB01': 'fi',
  '\uFB02': 'fl',
  '\uFB03': 'ffi',
  '\uFB04': 'ffl',
  '\uFB05': 'st',
  '\uFB06': 'st',
};

/// zmt normalizeText：去连字、连字符断行回接、小写、非字母数字 CJK 变空格、压空格。
String normalizeMatchText(String text) {
  if (text.isEmpty) return '';
  var out = text;
  _ligatures.forEach((String k, String v) => out = out.replaceAll(k, v));
  out = out.replaceAllMapped(
    RegExp(r'([A-Za-z])-\s*\r?\n\s*([A-Za-z])'),
    (Match m) => m[1]! + m[2]!,
  );
  out = out.toLowerCase();
  // 保留 Unicode 字母/数字（Dart 无 \p{L}，用「非 ASCII 空白/标点」近似：把标点替换为空格）
  out = out.replaceAll(
    RegExp(r'''[!"#$%&'()*+,\-./:;<=>?@\[\]^_\{|}~，。！？、；：（）【】「」《》“”‘’…—–]'''),
    ' ',
  );
  out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  return out;
}

Set<String> _charTrigrams(String compact) {
  final Set<String> grams = <String>{};
  if (compact.length < 3) {
    if (compact.isNotEmpty) grams.add(compact);
    return grams;
  }
  for (var i = 0; i <= compact.length - 3; i++) {
    grams.add(compact.substring(i, i + 3));
  }
  return grams;
}

/// zmt computeTextMatchScore：相等 1.0；包含 0.85–1.0；反向包含 0.72–0.92；否则 3-gram Dice × 0.7。
double textMatchScore(String selNorm, String srcNorm) {
  if (selNorm.isEmpty || srcNorm.isEmpty) return 0;
  if (srcNorm == selNorm) return 1.0;
  if (srcNorm.contains(selNorm)) {
    final double ratio =
        selNorm.length / (srcNorm.length > 1 ? srcNorm.length.toDouble() : 1.0);
    return 0.85 + 0.15 * (ratio > 1 ? 1 : ratio);
  }
  if (selNorm.contains(srcNorm) && srcNorm.length >= 6) {
    final double ratio =
        srcNorm.length / (selNorm.length > 1 ? selNorm.length.toDouble() : 1.0);
    return 0.72 + 0.2 * (ratio > 1 ? 1 : ratio);
  }
  final Set<String> a = _charTrigrams(selNorm);
  final Set<String> b = _charTrigrams(srcNorm);
  if (a.isEmpty || b.isEmpty) return 0;
  var inter = 0;
  for (final String g in a) {
    if (b.contains(g)) inter++;
  }
  final double dice = 2.0 * inter / (a.length + b.length);
  return dice * 0.7;
}

double _rectArea(List<double> r) {
  if (r.length != 4) return 0;
  final double w = r[2] - r[0];
  final double h = r[3] - r[1];
  return (w > 0 && h > 0) ? w * h : 0;
}

/// zmt computeBBoxOverlap：选区矩形落在块框内的面积 / 选区总面积（0..1）。
double bboxOverlapScore(List<List<double>> selRects, List<double>? blockBox) {
  if (blockBox == null || blockBox.length != 4 || selRects.isEmpty) return 0;
  var total = 0.0;
  var inside = 0.0;
  for (final List<double> r in selRects) {
    final double a = _rectArea(r);
    if (a <= 0) continue;
    total += a;
    final double ox =
        (r[2] < blockBox[2] ? r[2] : blockBox[2]) -
        (r[0] > blockBox[0] ? r[0] : blockBox[0]);
    final double oy =
        (r[3] < blockBox[3] ? r[3] : blockBox[3]) -
        (r[1] > blockBox[1] ? r[1] : blockBox[1]);
    if (ox > 0 && oy > 0) inside += ox * oy;
  }
  return total > 0 ? inside / total : 0;
}

/// 选一个最匹配的块：score = 文本分 × 0.7 + bbox 重叠 × 0.3（缺 bbox 时只用文本分）。
/// 返回 (index, score)；index < 0 表示都不够像（< 0.25）。
({int index, double score}) matchBlockForSelection({
  required String text,
  List<List<double>>? rects,
  required List<String> blockTexts,
  List<List<double>?>? blockBoxes,
}) {
  final String selNorm = normalizeMatchText(text);
  var bestI = -1;
  var bestS = 0.0;
  for (var i = 0; i < blockTexts.length; i++) {
    final double ts = textMatchScore(
      selNorm,
      normalizeMatchText(blockTexts[i]),
    );
    final double bo =
        (rects != null &&
            rects.isNotEmpty &&
            blockBoxes != null &&
            i < blockBoxes.length)
        ? bboxOverlapScore(rects, blockBoxes[i])
        : 0.0;
    final double s = (bo > 0) ? ts * 0.7 + bo * 0.3 : ts;
    if (s > bestS) {
      bestS = s;
      bestI = i;
    }
  }
  return (index: bestS >= 0.25 ? bestI : -1, score: bestS);
}

/// PDF 用户空间矩形 [x0,y0,x1,y1]（pt，y 向上或向下均可）→ norm1000（0..1000 整数，
/// 左上原点、y 向下），照 zmt pdfJsRectToNorm1000。pageW/pageH 为可见页尺寸（CropBox）。
List<int> toNorm1000(List<double> rect, double pageW, double pageH) {
  final double w = pageW > 0 ? pageW : 1;
  final double h = pageH > 0 ? pageH : 1;
  final double minX = rect[0] < rect[2] ? rect[0] : rect[2];
  final double maxX = rect[0] > rect[2] ? rect[0] : rect[2];
  // bbox 约定 y 向下（pt）时直接用；这里按「顶=minY」的统一约定处理。
  final double minY = rect[1] < rect[3] ? rect[1] : rect[3];
  final double maxY = rect[1] > rect[3] ? rect[1] : rect[3];
  int cl(double v) => v.round().clamp(0, 1000);
  return <int>[
    cl(minX / w * 1000),
    cl(minY / h * 1000),
    cl(maxX / w * 1000),
    cl(maxY / h * 1000),
  ];
}

/// norm1000 → 页内 pt 矩形（调用方给 viewBox = [x0,y0,w,h] of 可见页）。
List<double> fromNorm1000(List<int> bbox, List<double> viewBox) {
  final double vx = viewBox.length > 0 ? viewBox[0] : 0;
  final double vy = viewBox.length > 1 ? viewBox[1] : 0;
  final double w = viewBox.length > 2 && viewBox[2] > 0 ? viewBox[2] : 1;
  final double h = viewBox.length > 3 && viewBox[3] > 0 ? viewBox[3] : 1;
  final int nx0 = bbox[0] < bbox[2] ? bbox[0] : bbox[2];
  final int nx1 = bbox[0] > bbox[2] ? bbox[0] : bbox[2];
  final int ny0 = bbox[1] < bbox[3] ? bbox[1] : bbox[3];
  final int ny1 = bbox[1] > bbox[3] ? bbox[1] : bbox[3];
  return <double>[
    vx + nx0 / 1000 * w,
    vy + ny0 / 1000 * h,
    vx + nx1 / 1000 * w,
    vy + ny1 / 1000 * h,
  ];
}
