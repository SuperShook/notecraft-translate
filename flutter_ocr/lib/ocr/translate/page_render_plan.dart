// ocr/translate/page_render_plan.dart
// 一页的渲染计划：要涂白哪些矩形、要画哪些译文。
//
// 为什么单独成一层（实施指导 §5 / §6）：
//   * 阅读态 = 把这份计划画到画布（Flutter CustomPainter）
//   * 导出态 = 把同一份计划写进 PDF（白矩形 + 可见文字对象）
// 两条路消费同一份数据，版面才会一致；否则改一处忘另一处。
//
// 坐标口径：**页面坐标，单位 pt，原点在页面左上，y 向下**。
// 这与 span 的 bbox_px 乘 72/dpi 的结果一致。写 PDF 时再翻 y（PDF 是左下原点）。
library;

import 'dart:math' as math;

import '../translate_block.dart';
import 'translated_layout.dart';

/// 没有原字号时的起点（抄 PageBridge 的 estimated_font_size）：
/// min(框高/1.2, sqrt(框面积/(字数*0.6)))。只作兜底，正常块都用 [TranslateBlock.fontSizePt]。
double _estimatedFontSize(List<double> box, String text) {
  final w = box[2] - box[0];
  final h = box[3] - box[1];
  final n = text.trim().runes.length;
  if (w > 0 && h > 0 && n >= 3) {
    return math.min(h / 1.2, math.sqrt(w * h / (n * 0.6)));
  }
  return h > 0 ? math.min(h, 12.0) : 12.0;
}

/// 一个块的采样颜色（照 retain-pdf visual_profile：局部背景色 + 文字色）。
/// 扫描页局部背景补丁的网格（每块 4×4 格，行优先）。
const int kBackgroundGridCols = 4;
const int kBackgroundGridRows = 4;

class BlockColors {
  const BlockColors({
    required this.backgroundRgb,
    required this.textRgb,
    this.bgGrid,
  });

  /// 0xRRGGBB。涂白框用背景色（不是硬编码纯白 —— 非白底页会露白块）。
  final int backgroundRgb;

  /// 0xRRGGBB。译文用原文字色。
  final int textRgb;

  /// 扫描页局部背景补丁：长度 16 的 0xRRGGBB 网格（行优先）。给了它就用 16 个
  /// 小矩形拼出明暗渐变，而不是一块实心色。原生文字页为 null（用 flat fill）。
  final List<int>? bgGrid;
}

/// 一个要涂白的矩形（盖住原文）。
class WhiteoutRect {
  const WhiteoutRect(this.bboxPt, {this.fillRgb, this.gridRgb});

  /// `[x0, y0, x1, y1]`，页面坐标（pt，y 向下）。
  final List<double> bboxPt;

  /// 填充色 0xRRGGBB；null = 调用方按默认（白）。
  final int? fillRgb;

  /// 扫描页局部背景补丁（4×4 网格，行优先）；null = 用 [fillRgb] 一块实心。
  final List<int>? gridRgb;

  @override
  String toString() => bboxPt.toString();
}

/// 一段要画的译文。
/// 一行里带样式的一段文字（来自译文的 <sN> 标签）。
class TextRun {
  const TextRun({
    required this.text,
    this.color = 0,
    this.bold = false,
    this.italic = false,
  });
  final String text;
  final int color;
  final bool bold;
  final bool italic;
}

/// 把带 <sN> 样式标签的译文解析成纯文本 + 样式段（[start,end,packed]，plain 下标）。
/// 标签不配对（模型写坏）时：取配得上的那些，其余丢掉、不报错（内容优先，样式降级）。
({String plain, List<List<int>> runs}) parseStyledText(
  String tagged,
  List<int> styleInfo,
) {
  final StringBuffer buf = StringBuffer();
  final List<List<int>> runs = <List<int>>[];
  final List<List<int>> stack = <List<int>>[]; // [sIndex, startLen]
  var i = 0;
  final RegExp re = RegExp(r'<(\/?)s(\d+)>');
  while (i < tagged.length) {
    final Match? m = re.matchAsPrefix(tagged, i);
    if (m == null) {
      buf.write(tagged[i]);
      i++;
      continue;
    }
    final bool close = m.group(1) == '/';
    final int idx = int.tryParse(m.group(2) ?? '') ?? -1;
    i = m.end;
    final int len = buf.length;
    if (!close) {
      stack.add(<int>[idx, len]);
    } else {
      var found = -1;
      for (var k = stack.length - 1; k >= 0; k--) {
        if (stack[k][0] == idx) {
          found = k;
          break;
        }
      }
      if (found < 0) continue;
      final int st = stack[found][1];
      // 丢掉 nested 未闭合的
      stack.removeRange(found, stack.length);
      if (len > st && idx >= 0 && idx < styleInfo.length) {
        runs.add(<int>[st, len, styleInfo[idx]]);
      }
    }
  }
  return (plain: buf.toString(), runs: runs);
}

class TextPlacement {
  const TextPlacement({
    required this.text,
    required this.x,
    required this.baselineY,
    required this.fontSize,
    required this.blockId,
    this.textRgb,
    this.segments,
    this.rotationDeg = 0,
  });

  final String text;

  /// 左起点 x（pt）。
  final double x;

  /// 基线 y（pt，页面坐标，y 向下）。写 PDF 时转成 `pageH - y`。
  final double baselineY;

  final double fontSize;

  /// 反查 block（阅读态做块联动、导出态做调试都靠它）。
  final String blockId;

  /// 文字色 0xRRGGBB；null = 默认（黑）。
  final int? textRgb;

  /// 富文本分段（<sN> 样式标签解析出来的颜色/粗体/斜体）；null = 用整行 textRgb。
  final List<TextRun>? segments;

  /// 文字旋转角（度，逆时针）：0=横排；90=竖排自下向上读（y 轴标签 "Percent"→"百分比"）；
  /// -90=竖排自上向下读。非 0 时 x/baselineY 是基线**起点锚点**（页面坐标，y 向下）：
  /// 90 时文字沿 -y（向上）延伸、字顶朝 -x；-90 时沿 +y 延伸、字顶朝 +x。
  final double rotationDeg;

  @override
  String toString() => text;
}

/// 一页的渲染计划。
class PageRenderPlan {
  PageRenderPlan({
    required this.page,
    required this.whiteouts,
    required this.texts,
    required this.skipped,
  });

  final int page;
  final List<WhiteoutRect> whiteouts;
  final List<TextPlacement> texts;

  /// 因为「没有译文」或「框太小塞不下」而没画的块。
  final List<String> skipped;

  bool get isEmpty => texts.isEmpty;

  @override
  String toString() =>
      'page ' +
      page.toString() +
      ': 涂白 ' +
      whiteouts.length.toString() +
      ' 块，译文 ' +
      texts.length.toString() +
      ' 行，跳过 ' +
      skipped.length.toString() +
      ' 块';
}

/// 由已翻译的 block 生成一页的渲染计划。
///
/// 只有「有译文」且「可翻译」的块才会涂白 —— 没翻译就不动原文，
/// 这样「只译一部分」时页面仍然可读。
///
/// 字号用拟合器 v2（[fitTextInto]）：起点是块的原字号 [TranslateBlock.fontSizePt]，
/// 装不下才逐档缩；单行块不折行。不再用「从 4pt 往上试」的老办法。
/// 模型丢掉 <sN> 标签时的确定性样式回退（基于原文 styleRuns 的覆盖率）：
/// 仅当原文样式覆盖 ≥60% 非空白字符且 ≥85% 集中在同一 packed 样式时，
/// 给整段译文套该样式；若原文首个样式段是行首 ≤2 字符的彩色符号（■ 等）且译文
/// 也以该符号开头，则符号保留自己的颜色。否则返回空（不猜）。
List<List<int>> _styleFallbackFromSource(
  String source,
  List<List<int>> srcRuns,
  String plain,
) {
  if (plain.trim().isEmpty || srcRuns.isEmpty) return const <List<int>>[];
  var nonSpace = 0;
  for (var i = 0; i < source.length; i++) {
    if (source[i].trim().isNotEmpty) nonSpace++;
  }
  if (nonSpace == 0) return const <List<int>>[];
  final Map<int, int> cover = <int, int>{};
  for (final List<int> r in srcRuns) {
    if (r.length < 3 || r[2] == 0) continue;
    final int len = (r[1] - r[0]).clamp(0, source.length);
    if (len > 0) cover[r[2]] = (cover[r[2]] ?? 0) + len;
  }
  if (cover.isEmpty) return const <List<int>>[];
  var dominant = 0;
  var best = 0;
  var total = 0;
  cover.forEach((int k, int v) {
    total += v;
    if (v > best) {
      best = v;
      dominant = k;
    }
  });
  if (total < nonSpace * 0.6 || best < total * 0.85) {
    // 不是「整块统一风格」的混合富文本（如中间个别术语加粗/变色）：模型标签丢了
    // 也照样把原文的富文本结构按字符比例复制到译文上（原样保留格式的思路）。
    return _transferRunsByRatio(srcRuns, source.length, plain);
  }
  final List<List<int>> out = <List<int>>[];
  var start = 0;
  final List<int> first = srcRuns.firstWhere(
    (List<int> r) => r.length >= 3 && r[2] != 0,
    orElse: () => const <int>[],
  );
  if (first.isNotEmpty &&
      first[0] == 0 &&
      (first[1] - first[0]) <= 2 &&
      first[2] != dominant) {
    var k = 0;
    final RegExp word = RegExp(r'[A-Za-z0-9\u4e00-\u9fff]');
    while (k < plain.length &&
        k < 2 &&
        plain[k].trim().isNotEmpty &&
        !word.hasMatch(plain[k])) {
      k++;
    }
    while (k < plain.length && k < 3 && plain[k].trim().isEmpty) {
      k++;
    }
    if (k > 0) {
      out.add(<int>[0, k, first[2]]);
      start = k;
    }
  }
  if (plain.length > start) out.add(<int>[start, plain.length, dominant]);
  return out;
}

/// 把原文富文本 runs 按字符比例复制到译文上（模型丢弃 <sN> 时的确定性回退）。
List<List<int>> _transferRunsByRatio(
  List<List<int>> srcRuns,
  int srcLen,
  String plain,
) {
  final int n = plain.length;
  if (srcLen <= 0 || n == 0) return const <List<int>>[];
  final List<List<int>> raw = <List<int>>[];
  for (final List<int> r in srcRuns) {
    if (r.length < 3 || r[2] == 0) continue;
    final int a0 = ((r[0].clamp(0, srcLen) / srcLen) * n).round();
    final int b0 = ((r[1].clamp(0, srcLen) / srcLen) * n).round();
    final int a = a0.clamp(0, n - 1);
    final int b = b0.clamp(a + 1, n);
    if (b <= a) continue;
    raw.add(<int>[a, b, r[2]]);
  }
  if (raw.isEmpty) return const <List<int>>[];
  raw.sort(
    (List<int> x, List<int> y) =>
        x[0] != y[0] ? x[0].compareTo(y[0]) : x[1].compareTo(y[1]),
  );
  final List<List<int>> out = <List<int>>[];
  for (final List<int> r in raw) {
    if (out.isNotEmpty && out.last[2] == r[2] && out.last[1] >= r[0]) {
      if (r[1] > out.last[1]) out.last[1] = r[1];
    } else {
      out.add(List<int>.of(r));
    }
  }
  return out;
}

PageRenderPlan buildRenderPlan({
  required int page,
  required List<TranslateBlock> blocks,
  double lineHeightRatio = 1.25,
  TextFitOptions fitOptions = const TextFitOptions(),

  /// 字号比例（默认 1.0 = 原字号起排并自适应缩到框内）。>1 时译文起点更大、
  /// 尽量填满块框，仍然装不下会按 fitter 缩小；<1 更小。
  double fontScale = 1.0,

  /// 涂白矩形在块框外扩的余量（按字号）。会被收边到邻块边界，不擦邻块原文。
  double whiteoutPadFrac = 0.30,

  /// 每块的采样颜色（视觉画像，照 retain-pdf visual_profile）；缺省全用默认色。
  Map<String, BlockColors>? colors,

  /// 阅读态传入 TextPainter 测量（与 painter 同一字体）；null 走静态字宽表（导出/QA 旧行为）。
  TextWidthMeasurer? measureWidth,

  /// 缩到地板还装不下（fits=false）时**保留原文**（不涂白、不重画）而不是照画溢出的译文。
  /// 与 PaperBridge 的 overflow → 保留原文一致。
  bool keepOriginalOnOverflow = true,

  /// 页面级碰撞守卫：块的行 ink 框与同页静态障碍（图/表/公式/未译块）或已接受块相交时，
  /// 缩字号重试；仍相交就保留原文。候选之间按「面积大者优先」裁决，避免互相都跳过。
  bool avoidBlockOverlap = true,

  /// closeGaps：同栏连续正文/标题段在译文变短后上拉，把留白分到段间距（PaperBridge 同款）。
  /// 默认关：中文译文普遍更短，开上拉会把整块（甚至整节标题+正文）拉离原框
  /// （p125 Geography 区块上移约 40pt），且与预览(off)位置不一致。块应停在原
  /// 源框位置；参数仅留给实验/单测。
  bool closeGaps = false,
  int maxOverlapRetries = 10,
  double overlapShrinkStep = 0.9,

  /// 页面宽高（pt）。给了就做页面边界检查：行框/白涂不越出页面。
  double? pageWidth,
  double? pageHeight,
}) {
  final whiteouts = <WhiteoutRect>[];
  final texts = <TextPlacement>[];
  final skipped = <String>[];
  final wm = measureWidth ?? textWidthPt;

  final List<TranslateBlock> pageBlocks = <TranslateBlock>[
    for (final b in blocks)
      if (b.page == page) b,
  ];

  // 1) 先对每个可译块做一次 fit。
  final List<_Cand> cands = <_Cand>[];
  for (final b in pageBlocks) {
    if (!b.kind.translatable) continue;
    final String rawTranslated = b.translatedText ?? '';
    if (rawTranslated.trim().isEmpty) {
      skipped.add(b.id);
      continue;
    }
    // 富文本：译文里的 <sN> 样式标签先剥掉再量/排（排版按纯文本，渲染按样式段）。
    final List<int> styleInfo = b.styleInfo ?? const <int>[];
    String translated = rawTranslated;
    if (styleInfo.isNotEmpty && rawTranslated.contains('<s')) {
      translated = parseStyledText(rawTranslated, styleInfo).plain;
      if (translated.trim().isEmpty) {
        skipped.add(b.id);
        continue;
      }
    }
    final box = b.bboxPt;
    if (box == null || box.length != 4) {
      skipped.add(b.id);
      continue;
    }
    final double preferredBase =
        b.fontSizePt ?? _estimatedFontSize(box, translated);
    final double preferred = fontScale == 1.0
        ? preferredBase
        : (preferredBase * fontScale).clamp(4.0, 300.0);
    final lh = b.lineHeightRatio ?? lineHeightRatio;
    final double w = box[2] - box[0];
    final double h = box[3] - box[1];
    // 竖排/旋转块（如图表 y 轴标签 "Percent"）：走独立旋转排版——文字沿框的高方向
    // （长边）fit，按旋转角摆放；不进普通横排流（不参与碰撞/closeGaps）。
    if (b.rotation != 0) {
      final TextFitResult laidR = fitTextInto(
        text: translated,
        boxWidth: math.max(h, preferred * 0.5),
        boxHeight: math.max(w, preferred * lh),
        preferredFontSize: preferred,
        preferredLineHeight: lh,
        options: fitOptions,
        measureWidth: measureWidth,
      );
      if (laidR.lines.isEmpty) {
        skipped.add(b.id);
        continue;
      }
      final BlockColors? colR = colors?[b.id];
      final double padR = math.max(1.5, preferredBase * 0.30);
      whiteouts.add(
        WhiteoutRect(
          <double>[box[0] - padR, box[1] - padR, box[2] + padR, box[3] + padR],
          fillRgb: colR?.backgroundRgb,
          gridRgb: colR?.bgGrid,
        ),
      );
      final bool up = b.rotation > 0;
      final double fsR = laidR.fontSize;
      final double pitchR = fsR * laidR.lineHeight;
      final double cx = (box[0] + box[2]) / 2;
      for (var li = 0; li < laidR.lines.length; li++) {
        final String line = laidR.lines[li];
        if (line.trim().isEmpty) continue;
        final double lw = textWidthPt(line, fsR);
        final double ay = up
            ? box[3] - (h - lw) / 2 - li * pitchR
            : box[1] + (h - lw) / 2 + li * pitchR;
        final double ax = up
            ? cx + fsR * 0.29 + li * pitchR
            : cx - fsR * 0.29 - li * pitchR;
        texts.add(
          TextPlacement(
            text: line,
            x: ax,
            baselineY: ay,
            fontSize: fsR,
            blockId: b.id,
            textRgb: colR?.textRgb ?? b.textColor,
            rotationDeg: up ? 90 : -90,
          ),
        );
      }
      continue;
    }
    // 排版盒高度 = 按字号算的行高，不是文本层的墨迹框高：
    // 文本层 bbox 只有字墨高（15pt 的字墨高≈10.7pt，不含 ascent/descent/行距），
    // 拿它当「可用高度」→ 15pt 字装不进 10.7pt 盒 → 必缩字（审计：1258 条译文里
    // 358 条（28.5%）是这种墨迹盒，其中已排版的 321 条有 304 条被缩字，63 个跳过里
    // 37 个是它）。通解：可用高度 = max(原始墨迹高, 源行数 × 字号 × 行距)。
    final int srcLineN = math.max(1, b.linesPt?.length ?? 1);
    final double effH = math.max(h, srcLineN * preferred * lh);
    // Retain 首行缩进 / 悬挂：源块首行左缘 vs 其余行左缘中位。差 ≥ 门槛
    // max(3, 0.5×字号) 才认，缩进量夹到上限 max(8, 2.2×字号)（x0 即 pt）。
    double firstIndent = 0;
    double restIndent = 0;
    final List<List<double>>? srcLines = b.linesPt;
    if (b.kind == BlockKind.text && srcLines != null && srcLines.length >= 2) {
      final double bx = box[0];
      final double f0 = srcLines.first.length >= 4
          ? math.max(0.0, srcLines.first[0] - bx)
          : 0.0;
      final List<double> rxs = <double>[
        for (var li = 1; li < srcLines.length; li++)
          if (srcLines[li].length >= 4)
            math.max(0.0, srcLines[li][0] - bx)
          else
            0.0,
      ]..sort();
      final double r0 = rxs[rxs.length ~/ 2];
      final double thr = math.max(3.0, 0.5 * preferredBase);
      final double cap = math.max(8.0, 2.2 * preferredBase);
      if ((f0 - r0).abs() >= thr) {
        firstIndent = f0.clamp(0.0, cap).toDouble();
        restIndent = r0.clamp(0.0, cap).toDouble();
        // 缩进后可用宽度不足 40% 就不缩（避免把行压太窄）。
        if (w - firstIndent < w * 0.4 || w - restIndent < w * 0.4) {
          firstIndent = 0;
          restIndent = 0;
        }
      }
    }
    final laid = fitTextInto(
      text: translated,
      boxWidth: w,
      boxHeight: effH,
      preferredFontSize: preferred,
      preferredLineHeight: lh,
      options: fitOptions,
      measureWidth: measureWidth,
      firstLineIndent: firstIndent,
      restIndent: restIndent,
    );
    if (laid.lines.isEmpty || (keepOriginalOnOverflow && !laid.fits)) {
      skipped.add(b.id);
      continue;
    }
    cands.add(
      _Cand(
          b: b,
          box: box,
          laid: laid,
          preferred: preferred,
          lh: lh,
          w: w,
          h: effH,
        )
        ..firstIndent = firstIndent
        ..restIndent = restIndent
        ..plain = translated,
    );
  }

  // 2) 碰撞裁决：大块先占位；静态障碍 = 非候选块（图/表/公式/未译/已 overflow 块）。
  final Set<String> candIds = <String>{for (final c in cands) c.b.id};
  // 被主文字块吞没的小符号块（® / 商标 / 上标 / 脚注号）：源文抽取把它们拆成独立小块、
  // 又因字母 <2 不进候选 → 成了静态障碍压在文字框内 → 碰撞守卫把 15pt 标题一路缩到
  // 7.2pt（p23_b2 'PowerPoint Presentation' 的 ® 在 [336..344,173..181] 落在标题框里；
  // 截图「字体异常变小」）。面积 <300pt²、中心落在某候选块框内、面积 < 该块 15% →
  // 不算障碍（它会被标题块的涂白盖掉）。
  final Set<String> absorbedIds = <String>{};
  for (final b in pageBlocks) {
    if (candIds.contains(b.id)) continue;
    final bb = b.bboxPt;
    if (bb == null || bb.length != 4) continue;
    final double a = (bb[2] - bb[0]) * (bb[3] - bb[1]);
    if (a <= 0 || a > 300.0) continue;
    final double cx = (bb[0] + bb[2]) / 2;
    final double cy = (bb[1] + bb[3]) / 2;
    for (final _Cand c in cands) {
      final List<double> cb = c.box;
      final double ca = (cb[2] - cb[0]) * (cb[3] - cb[1]);
      if (ca > 0 &&
          a < ca * 0.15 &&
          cx > cb[0] &&
          cx < cb[2] &&
          cy > cb[1] &&
          cy < cb[3]) {
        absorbedIds.add(b.id);
        break;
      }
    }
  }
  final List<({String id, List<double> box})> staticObstacles =
      <({String id, List<double> box})>[
        for (final b in pageBlocks)
          if (!candIds.contains(b.id) &&
              !absorbedIds.contains(b.id) &&
              b.bboxPt != null &&
              b.bboxPt!.length == 4)
            (id: b.id, box: b.bboxPt!),
      ];

  List<List<double>> inkRectsOf(_Cand c) {
    final double fs = c.laid.fontSize;
    final double pitch = fs * c.laid.lineHeight;
    final double inkH = fs * 1.1;
    final List<List<double>> out = <List<double>>[];
    for (var li = 0; li < c.laid.lines.length; li++) {
      final double top = c.box[1] + c.dy + li * pitch;
      final double left = c.box[0] + (li == 0 ? c.firstIndent : c.restIndent);
      final double right =
          left + retainEffectiveLineWidth(c.laid.lines[li], fs, wm);
      out.add(<double>[left, top, right, top + inkH]);
    }
    return out;
  }

  bool overlaps(List<double> r, List<double> ob) {
    final double ox = math.min(r[2], ob[2]) - math.max(r[0], ob[0]);
    final double oy = math.min(r[3], ob[3]) - math.max(r[1], ob[1]);
    return ox > 0.5 && oy > 0.5;
  }

  bool collides(
    _Cand c,
    List<({String id, List<double> box})> obstacles,
    List<List<List<double>>> acceptedInk,
  ) {
    final rects = inkRectsOf(c);
    if (pageWidth != null || pageHeight != null) {
      final double pw = pageWidth ?? double.infinity;
      final double ph = pageHeight ?? double.infinity;
      for (final r in rects) {
        if (r[0] < -0.5 || r[1] < -0.5 || r[2] > pw + 0.5 || r[3] > ph + 0.5) {
          return true;
        }
      }
    }
    for (final r in rects) {
      for (final o in obstacles) {
        if (o.id == c.b.id) continue;
        if (overlaps(r, o.box)) return true;
      }
      for (final ink in acceptedInk) {
        for (final r2 in ink) {
          if (overlaps(r, r2)) return true;
        }
      }
    }
    return false;
  }

  // C1 排版（用户选）：位置基本不动、**字号不缩、行宽不收**；碰撞只「向下借空白」——
  // 把本块 ink 下移到不碰任何已接受块 / 静态障碍（按阅读顺序处理，后续块顺次下推）。
  // 只有借到页底还撞，才回退到缩字号（底 4.8）。审计（修 effH 后）103 个缩字里 101 个
  // 按原字号本来就排得下、是被「碰撞就缩字」逼缩的（中文 97/103 比原文短，不是中文长）。
  final List<_Cand> ordered = List<_Cand>.of(cands)
    ..sort((_Cand a, _Cand b) {
      final double ay = a.box[1] + a.dy;
      final double by = b.box[1] + b.dy;
      final int cmp = ay.compareTo(by);
      if (cmp != 0) return cmp;
      return a.box[0].compareTo(b.box[0]);
    });
  final List<_Cand> accepted = <_Cand>[];
  final List<List<List<double>>> acceptedInk = <List<List<double>>>[];
  final double pageBottomLimit = pageHeight != null
      ? pageHeight - 1.0
      : double.infinity;
  for (final _Cand c in ordered) {
    if (!avoidBlockOverlap) {
      accepted.add(c);
      continue;
    }
    if (c.laid.lines.isEmpty || (keepOriginalOnOverflow && !c.laid.fits)) {
      skipped.add(c.b.id);
      continue;
    }
    // 0) Retain widenShortLines：译文一行放不下时，**先把可用宽度右扩**到
    //    「同列块的最大右缘 / 旁障碍左缘 / 页右缘」，再按原字号重排——而不是换行→缩字。
    //    审计：修 effH 后仍缩字的 101 块里 100 块是「源 1 行、译文在原宽下 wrap 成 2 行+」。
    {
      final String plainTr = (c.b.translatedText ?? '')
          .replaceAll(RegExp(r'</?s\d+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (plainTr.isNotEmpty) {
        final double natural =
            retainEffectiveLineWidth(plainTr, c.preferred, wm) * 1.02 + 1.0;
        final double needRight = c.box[0] + natural;
        if (needRight > c.box[2] + 0.5) {
          double colRight = c.box[2];
          for (final b2 in pageBlocks) {
            if (b2.id == c.b.id) continue;
            final bb = b2.bboxPt;
            if (bb == null || bb.length != 4) continue;
            final double ov =
                math.min(bb[2], c.box[2]) - math.max(bb[0], c.box[0]);
            final double minW = math.min(bb[2] - bb[0], c.box[2] - c.box[0]);
            if (minW > 0 && ov > 0.5 * minW) {
              colRight = math.max(colRight, bb[2]);
            }
          }
          double beside = double.infinity;
          for (final b2 in pageBlocks) {
            if (b2.id == c.b.id) continue;
            final bb = b2.bboxPt;
            if (bb == null || bb.length != 4) continue;
            final bool yOv =
                math.min(bb[3], c.box[3]) - math.max(bb[1], c.box[1]) > 0.5;
            if (yOv && bb[0] > c.box[0] + 1.0 && bb[0] - 2.0 < beside) {
              beside = bb[0] - 2.0;
            }
          }
          final double pageRight = pageWidth != null
              ? pageWidth - 4.0
              : double.infinity;
          final double newRight = math.min(
            needRight,
            math.min(colRight, math.min(beside, pageRight)),
          );
          if (newRight > c.box[2] + 0.5 && newRight > c.box[0] + 4.0) {
            final TextFitResult re = fitTextInto(
              text: c.plain,
              boxWidth: newRight - c.box[0],
              boxHeight: c.h,
              preferredFontSize: c.preferred,
              preferredLineHeight: c.lh,
              options: fitOptions,
              measureWidth: measureWidth,
              firstLineIndent: c.firstIndent,
              restIndent: c.restIndent,
            );
            if (re.lines.isNotEmpty && re.fontSize > c.laid.fontSize + 0.01) {
              c.laid = re;
              c.effW = newRight - c.box[0];
            }
          }
        }
      }
    }
    // 1) 碰撞 → 向下借空白（dy 累加），不缩字、不收窄。
    var guard = 0;
    while (guard < 40 && collides(c, staticObstacles, acceptedInk)) {
      double maxBottom = double.negativeInfinity;
      for (final r in inkRectsOf(c)) {
        for (final o in staticObstacles) {
          if (o.id == c.b.id) continue;
          if (overlaps(r, o.box)) {
            maxBottom = math.max(maxBottom, o.box[3]);
          }
        }
        for (final ink in acceptedInk) {
          for (final r2 in ink) {
            if (overlaps(r, r2)) maxBottom = math.max(maxBottom, r2[3]);
          }
        }
      }
      if (maxBottom == double.negativeInfinity) break;
      final List<List<double>> cur = inkRectsOf(c);
      final double need = maxBottom + 1.0 - cur.first[1];
      if (need <= 0.01) break;
      if (cur.last[3] + need > pageBottomLimit) break;
      c.dy += need;
      guard++;
    }
    if (collides(c, staticObstacles, acceptedInk)) {
      // 2) Retain 式温和回退（借空白借不到时）：每轮 -0.25pt，下限 = max(4.8, 0.78×原
      //    字号)（Retain floor：body size*0.78 / title *0.72；MIN_FONT 4.8）。
      //    之前 ×0.9 连缩 10 次可到 4.8 → 4.8~15pt 的怪字；现在最多温和缩 ~22%。
      final double floor = math.max(
        fitOptions.absoluteMinFontSize,
        c.preferred * 0.78,
      );
      while (collides(c, staticObstacles, acceptedInk)) {
        final double nextMax = c.laid.fontSize - 0.25;
        if (nextMax < floor - 1e-6) break;
        final TextFitResult re = fitTextInto(
          text: c.plain,
          boxWidth: c.effW,
          boxHeight: c.h,
          preferredFontSize: c.preferred,
          preferredLineHeight: c.lh,
          options: fitOptions,
          measureWidth: measureWidth,
          maxFontSize: nextMax,
          firstLineIndent: c.firstIndent,
          restIndent: c.restIndent,
        );
        if (re.lines.isEmpty) {
          c.laid = re;
          break;
        }
        c.laid = re;
      }
    }
    if (c.laid.lines.isEmpty ||
        (keepOriginalOnOverflow && !c.laid.fits) ||
        collides(c, staticObstacles, acceptedInk)) {
      skipped.add(c.b.id);
      continue;
    }
    accepted.add(c);
    acceptedInk.add(inkRectsOf(c));
  }

  // closeGaps（PaperBridge translatePdf.ts:1421-1510 移植，默认关）：译文变短后底部留白，
  // 同栏连续正文/标题链上拉，把省出的空间均分到段间距（每段最多一行）。白涂冻结在原位，
  // 移动的是行 baselineY（dy<0 = 上移）；移动后做 ink 碰撞复验，撞则整链回退。
  final Map<String, double> shifts = <String, double>{};
  if (closeGaps) {
    final Set<String> movingIds = <String>{};
    final List<_Cand> moving = <_Cand>[];
    for (final c in accepted) {
      // 被 C1 下推过的块不再上提（避免与借空白互相拉扯）。
      if ((c.b.kind == BlockKind.text || c.b.kind == BlockKind.title) &&
          c.dy <= 0.01) {
        // 表格单元格/小标签（单行、字墨高 bboxH ≈ 0.75×字号，如 p29_b0_c2 6.84pt/7.5pt）
        // 不参与 closeGaps「省出的空白上拉」：它们不是段落链，被当成同行段落串起来
        // 上移后 baseline 会跑到框外（日志 p29_b0_c2 base=422.4 而 box.top=425.2），
        // 用户截图「表格在框内错位出格」。只让真正的段落（≥2 行）和标题参与上拉。
        // 注意用块的真实 bbox 高：_Cand.h 是撑到字号/行高的 effH(9.4)，不是 6.84。
        final double bboxH = (c.b.bboxPt != null && c.b.bboxPt!.length == 4)
            ? c.b.bboxPt![3] - c.b.bboxPt![1]
            : c.h;
        // 源块单行小字（术语表词条/表格小标签，如 p19_b8）不参与上拉：译文即使
        // 折成两行也不能被拉出原框（audit baselineAboveBox 实测 base=518 而 top=561）。
        final bool srcSingleSmall =
            (c.b.linesPt?.length ?? 2) <= 1 &&
            (bboxH < c.preferred * 1.1 || c.h < c.preferred * 1.1);
        final bool tinySingleLine =
            c.b.kind != BlockKind.title &&
            (c.laid.lines.length <= 1 || srcSingleSmall) &&
            (bboxH < c.laid.fontSize * 1.1 ||
                c.h < c.laid.fontSize * 1.1 ||
                srcSingleSmall);
        if (!tinySingleLine) {
          moving.add(c);
          movingIds.add(c.b.id);
        }
      }
    }
    moving.sort((_Cand a, _Cand b) {
      final int cmp = a.box[1].compareTo(b.box[1]);
      return cmp != 0 ? cmp : a.box[0].compareTo(b.box[0]);
    });
    final List<List<double>> fixed = <List<double>>[
      for (final b in pageBlocks)
        if (!movingIds.contains(b.id) &&
            b.bboxPt != null &&
            b.bboxPt!.length == 4)
          b.bboxPt!,
    ];
    final List<_Cand> kept = <_Cand>[];
    for (final _Cand c in moving) {
      final List<double> b = c.box;
      final double size = c.laid.fontSize;
      var beside = false;
      for (final f in fixed) {
        final double gap = math.max(f[0] - b[2], b[0] - f[2]);
        // 「并排固定块」必须是同一栏内紧挨（gap≈0），不能把另一栏的术语/边注
        // 当并排：双栏书栏沟 ~12pt < 3×字号(28pt)，旧判据把左栏正文整段踢出
        // closeGaps 链（p71 正文 b17 被冻结在原地），标题 b9 单独上飞 50pt。
        final double sameColGap = math.max(2.0, size * 0.25);
        if (f[1] < b[3] && f[3] > b[1] && gap < sameColGap && gap >= -0.5) {
          beside = true;
          break;
        }
      }
      var anchored = false;
      if (!beside &&
          (c.b.kind == BlockKind.title || c.laid.lines.length <= 2)) {
        final double bottom = b[3];
        for (final f in fixed) {
          final double ox = math.min(b[2], f[2]) - math.max(b[0], f[0]);
          if (ox > 0 && f[1] >= bottom - 2 && f[1] - bottom <= size * 1.8) {
            anchored = true;
            break;
          }
        }
      }
      if (beside || anchored) {
        fixed.add(b);
      } else {
        kept.add(c);
      }
    }
    final List<List<_Cand>> chains = <List<_Cand>>[];
    for (final _Cand c in kept) {
      // 按「同栏最近链」挂接，而不是只看全局上一条 kept：双栏页里右栏的小块会
      // 在 y 顺序上插进左栏标题与它下面的段落之间，旧逻辑被插队后就断了链 →
      // p71「Public Schools」标题被 closeGaps 单独上拉 50pt，和它自己的段落分离
      // （用户截图「前不着村后不着店」）。改为检查所有链的链尾，找同栏且紧邻其下、
      // 中间无固定块的链。
      var attached = false;
      for (var ci = chains.length - 1; ci >= 0; ci--) {
        final List<_Cand> chain = chains[ci];
        final _Cand prev = chain.last;
        final List<double> a = prev.box, bb = c.box;
        final double overlap = math.min(a[2], bb[2]) - math.max(a[0], bb[0]);
        final double wa = a[2] - a[0], wb = bb[2] - bb[0];
        final bool below =
            bb[1] >= a[3] - 1 &&
            bb[1] - a[3] < math.max(prev.laid.fontSize, c.laid.fontSize) * 3;
        var blocked = false;
        for (final f in fixed) {
          if (f[1] < a[3] - 0.5 &&
              f[3] > bb[1] + 0.5 &&
              math.min(f[2], bb[2]) - math.max(f[0], bb[0]) > 1) {
            blocked = true;
            break;
          }
        }
        if (overlap > math.min(wa, wb) * 0.6 && below && !blocked) {
          chain.add(c);
          attached = true;
          break;
        }
      }
      if (!attached) chains.add(<_Cand>[c]);
    }
    for (final List<_Cand> chain in chains) {
      if (chain.length < 2) continue;
      final List<double> origTops = <double>[for (final c in chain) c.box[1]];
      // 原框高用来算「原始段间距」（PaperBridge span.bottom）；实际占用高度
      // （PaperBridge layout.height = 行距压缩后的 usedHeight）用来算上拉后的前块底边。
      final List<double> boxHeights = <double>[
        for (final c in chain) c.box[3] - c.box[1],
      ];
      final List<double> heights = <double>[
        for (final c in chain) c.laid.usedHeight,
      ];
      final double lastBottomOrig = chain.last.box[3];
      List<double> place(double extra) {
        final List<double> tops = <double>[origTops[0]];
        for (var k = 1; k < chain.length; k++) {
          final double prevBottom = tops[k - 1] + heights[k - 1];
          final double origGap = math.max(
            0.0,
            origTops[k] - (origTops[k - 1] + boxHeights[k - 1]),
          );
          final double gap =
              origGap + (chain[k - 1].b.kind == BlockKind.title ? 0 : extra);
          tops.add(math.min(origTops[k], prevBottom + gap));
        }
        return tops;
      }

      final List<double> tight = place(0);
      final int last = chain.length - 1;
      final double freeSpace = lastBottomOrig - (tight[last] + heights[last]);
      final int gaps = chain
          .sublist(0, last)
          .where((_Cand c) => c.b.kind != BlockKind.title)
          .length;
      final List<double> pitches = <double>[
        for (final c in chain) c.laid.fontSize * c.laid.lineHeight,
      ]..sort();
      final double pitch = pitches.isEmpty
          ? chain.first.laid.fontSize * 1.2
          : pitches[pitches.length >> 1];
      final List<double> tops = (gaps > 0 && freeSpace > 0)
          ? place(math.min(freeSpace / gaps, pitch))
          : tight;
      final List<double> dy = <double>[
        for (var k = 0; k < chain.length; k++) tops[k] - origTops[k],
      ];
      var ok = true;
      final List<List<List<double>>> shifted = <List<List<double>>>[];
      for (var k = 0; k < chain.length && ok; k++) {
        final List<List<double>> rects = <List<double>>[
          for (final r in inkRectsOf(chain[k]))
            <double>[r[0], r[1] + dy[k], r[2], r[3] + dy[k]],
        ];
        shifted.add(rects);
        for (final r in rects) {
          if (pageWidth != null || pageHeight != null) {
            final double pw = pageWidth ?? double.infinity;
            final double ph = pageHeight ?? double.infinity;
            if (r[0] < -0.5 ||
                r[1] < -0.5 ||
                r[2] > pw + 0.5 ||
                r[3] > ph + 0.5) {
              ok = false;
              break;
            }
          }
          for (final f in fixed) {
            if (math.min(r[2], f[2]) - math.max(r[0], f[0]) > 0.5 &&
                math.min(r[3], f[3]) - math.max(r[1], f[1]) > 0.5) {
              ok = false;
              break;
            }
          }
          if (!ok) break;
          for (final _Cand c2 in accepted) {
            if (chain.any((_Cand x) => x.b.id == c2.b.id)) continue;
            for (final r2 in inkRectsOf(c2)) {
              if (math.min(r[2], r2[2]) - math.max(r[0], r2[0]) > 0.5 &&
                  math.min(r[3], r2[3]) - math.max(r[1], r2[1]) > 0.5) {
                ok = false;
                break;
              }
            }
            if (!ok) break;
          }
          if (!ok) break;
        }
      }
      for (var i = 0; i < shifted.length && ok; i++) {
        for (var j = i + 1; j < shifted.length && ok; j++) {
          for (final r in shifted[i]) {
            for (final r2 in shifted[j]) {
              if (math.min(r[2], r2[2]) - math.max(r[0], r2[0]) > 0.5 &&
                  math.min(r[3], r2[3]) - math.max(r[1], r2[1]) > 0.5) {
                ok = false;
                break;
              }
            }
            if (!ok) break;
          }
        }
      }
      if (!ok) continue;
      for (var k = 0; k < chain.length; k++) {
        if (dy[k] < -0.01) shifts[chain[k].b.id] = dy[k];
      }
    }
  }

  // 3) 输出（按原块顺序）。
  final Map<String, _Cand> acceptedById = <String, _Cand>{
    for (final c in accepted) c.b.id: c,
  };
  for (final b in pageBlocks) {
    final _Cand? c = acceptedById[b.id];
    if (c == null) continue;
    final List<double> box = c.box;
    final TextFitResult laid = c.laid;
    final BlockColors? col = colors?[b.id];
    final double pad = laid.fontSize * whiteoutPadFrac;
    double wl = box[0] - pad, wt = box[1] - pad;
    double wr = box[2] + pad, wb = box[3] + pad;
    if (pageWidth != null) {
      wl = math.max(0.0, wl);
      wr = math.min(pageWidth, wr);
    }
    // C1 下推：白涂要同时盖住原位置（box）与下移后的位置（box+dy），否则原文字还露着。
    if (c.dy > 0.01) {
      wb = math.max(wb, box[3] + c.dy + pad);
    }
    if (pageHeight != null) {
      wt = math.max(0.0, wt);
      wb = math.min(pageHeight, wb);
    }
    if (avoidBlockOverlap) {
      for (final o in staticObstacles) {
        if (o.id == b.id) continue;
        final ob = o.box;
        final bool overlapY =
            math.min(box[3], ob[3]) - math.max(box[1], ob[1]) > 0.05;
        final bool overlapX =
            math.min(box[2], ob[2]) - math.max(box[0], ob[0]) > 0.05;
        if (overlapY) {
          if (ob[2] <= box[0] + 0.05 && ob[2] > wl) wl = ob[2];
          if (ob[0] >= box[2] - 0.05 && ob[0] < wr) wr = ob[0];
        }
        if (overlapX) {
          if (ob[3] <= box[1] + 0.05 && ob[3] > wt) wt = ob[3];
          if (ob[1] >= box[3] - 0.05 && ob[1] < wb) wb = ob[1];
        }
      }
    }
    whiteouts.add(
      WhiteoutRect(
        <double>[wl, wt, wr, wb],
        fillRgb: col?.backgroundRgb,
        gridRgb: col?.bgGrid,
      ),
    );
    // 富文本分段：按 <sN> 标签把每行切成带颜色/粗体/斜体的段。
    final String rawTr = b.translatedText ?? '';
    final List<int> styleInfo2 = b.styleInfo ?? const <int>[];
    String plainTr = rawTr;
    List<List<int>> styleRuns = const <List<int>>[];
    if (styleInfo2.isNotEmpty && rawTr.contains('<s')) {
      final ({String plain, List<List<int>> runs}) parsed2 = parseStyledText(
        rawTr,
        styleInfo2,
      );
      plainTr = parsed2.plain;
      styleRuns = parsed2.runs;
    }
    // 模型偶尔把 <sN> 标签整段丢掉（审计：743 个带样式译文里 51 个无标签；另有 47 个
    // 旧缓存没有 styleInfo）。此时不要退回「整块单一 textColor」——若原文样式基本覆盖
    // 整块（≥60% 非空白字符、且 85% 集中在同一 packed 样式，如整条目录标题粗体、
    // 边注术语粗体），用原文样式确定性地给整段译文上同一风格；行首短彩色项目符号
    // （■ ● 等 ≤2 字符）单独保留其原色。混合段落（中间只有个别术语加粗）不猜。
    // 「原样复制富文本」：源有字符级样式时，译文格式最终以源样式结构为准：
    //  - 模型保留了 <sN> 且样式覆盖率与原文接近 → 用模型标签（语义位置更准）；
    //  - 模型丢标签 / 只标了一小部分（覆盖率差 >30%）→ 用 _styleFallbackFromSource
    //    把源 runs 的富文本结构复制到译文（统一风格整段套用；混合富文本按字符比例映射）。
    final bool srcHasStyle = b.styleRuns?.isNotEmpty ?? false;
    bool trustModelTags = styleRuns.isNotEmpty;
    if (trustModelTags && srcHasStyle) {
      var srcStyled = 0;
      for (final List<int> r in b.styleRuns!) {
        if (r.length >= 3 && r[2] != 0) {
          srcStyled += (r[1] - r[0]).clamp(0, b.sourceText.length);
        }
      }
      var trStyled = 0;
      for (final List<int> r in styleRuns) {
        trStyled += (r[1] - r[0]).clamp(0, plainTr.length);
      }
      final double srcFrac = b.sourceText.isEmpty
          ? 0
          : srcStyled / b.sourceText.length;
      final double trFrac = plainTr.isEmpty ? 0 : trStyled / plainTr.length;
      if (srcFrac - trFrac > 0.3) trustModelTags = false;
    }
    if ((!trustModelTags || styleRuns.isEmpty) && srcHasStyle) {
      final List<List<int>> fb = _styleFallbackFromSource(
        b.sourceText,
        b.styleRuns!,
        plainTr,
      );
      if (fb.isNotEmpty) styleRuns = fb;
    }
    // _wrap 内部先做 retainSpaceMixed(原文)（中英之间插空格、行首/行尾空白被丢），
    // 所以 laid.lines 是 processed 的子串，而不是 plainTr 的子串。把每行的区间映射到
    // processed 再按 styleRuns（plainTr 下标）取样式；之前直接 plainTr.indexOf(lineText)
    // 找不到就退回 lineCursor+len → substring 越界（p140 RangeError，整页排版失败）。
    final String processed = styleRuns.isEmpty
        ? plainTr
        : retainSpaceMixed(plainTr);
    final List<int> procToOrig = <int>[];
    if (styleRuns.isNotEmpty) {
      var oi = 0;
      for (var pi = 0; pi < processed.length; pi++) {
        if (oi < plainTr.length &&
            processed.codeUnitAt(pi) == plainTr.codeUnitAt(oi)) {
          procToOrig.add(oi);
          oi++;
        } else {
          // retainSpaceMixed 插入的空白：继承前一个原字符的样式
          procToOrig.add(oi > 0 ? oi - 1 : 0);
        }
      }
    }
    int runPackedAt(int procPos) {
      if (procPos < 0 || procPos >= procToOrig.length) return 0;
      final int pos = procToOrig[procPos];
      for (final r in styleRuns) {
        if (pos >= r[0] && pos < r[1]) return r[2];
      }
      return 0;
    }

    var lineCursor = 0;
    for (var li = 0; li < laid.lines.length; li++) {
      final baseline =
          li * laid.fontSize * laid.lineHeight + laid.fontSize * 0.8;
      final double ddy = (shifts[b.id] ?? 0) + c.dy;
      List<TextRun>? segs;
      if (styleRuns.isNotEmpty) {
        final String lineText = laid.lines[li];
        if (lineText.isNotEmpty) {
          var at = lineCursor <= processed.length
              ? processed.indexOf(lineText, lineCursor)
              : -1;
          if (at < 0) at = processed.indexOf(lineText);
          if (at >= 0) {
            final int st = at;
            final int en = math.min(at + lineText.length, processed.length);
            lineCursor = en;
            final List<TextRun> parts = <TextRun>[];
            var p = st;
            while (p < en) {
              final int packed = runPackedAt(p);
              var q = p + 1;
              while (q < en && runPackedAt(q) == packed) {
                q++;
              }
              parts.add(
                TextRun(
                  text: processed.substring(p, q),
                  color: packed & 0xFFFFFF,
                  bold: (packed & (1 << 24)) != 0,
                  italic: (packed & (1 << 25)) != 0,
                ),
              );
              p = q;
            }
            if (parts.isNotEmpty) segs = parts;
          } else {
            // 对不上行的极端情况：整行默认样式（不切、不越界）。
            lineCursor = math.min(
              lineCursor + lineText.length,
              processed.length,
            );
          }
        }
      }
      texts.add(
        TextPlacement(
          text: laid.lines[li],
          x: box[0] + (li == 0 ? c.firstIndent : c.restIndent),
          baselineY: box[1] + baseline + ddy,
          fontSize: laid.fontSize,
          blockId: b.id,
          textRgb: col?.textRgb,
          segments: segs,
        ),
      );
    }
  }

  // 选文顺序 = 原书阅读顺序：按 pageBlocks 顺序（blocksFromSpans 已按栏→行排好，
  // 双栏是左栏完再右栏），块内按 baselineY、x。以前 texts 按候选/面积顺序输出：
  // PDF 内容流和宿主透明 Text 层顺序都跟着乱，双栏跨栏拖选时文字顺序不是原文顺序。
  // 复刻原 PDF 选中顺序：有 streamOrder（原文字符流索引）的页优先按 streamOrder 排；
  // 旧页/OCR 没有时回退到 pageBlocks 阅读顺序。
  final List<TranslateBlock> _ordered = List<TranslateBlock>.of(pageBlocks);
  final bool _hasStream = _ordered.any((TranslateBlock b) => b.streamOrder > 0);
  if (_hasStream) {
    _ordered.sort((TranslateBlock a, TranslateBlock b) {
      final int sa = a.streamOrder > 0 ? a.streamOrder : (1 << 30);
      final int sb = b.streamOrder > 0 ? b.streamOrder : (1 << 30);
      return sa.compareTo(sb);
    });
  }
  final Map<String, int> _blockOrder = <String, int>{
    for (var i = 0; i < _ordered.length; i++) _ordered[i].id: i,
  };
  texts.sort((TextPlacement a, TextPlacement b) {
    final int ia = _blockOrder[a.blockId] ?? (1 << 30);
    final int ib = _blockOrder[b.blockId] ?? (1 << 30);
    if (ia != ib) return ia.compareTo(ib);
    final int byY = a.baselineY.compareTo(b.baselineY);
    if (byY != 0) return byY;
    return a.x.compareTo(b.x);
  });
  return PageRenderPlan(
    page: page,
    whiteouts: whiteouts,
    texts: texts,
    skipped: skipped,
  );
}

class _Cand {
  _Cand({
    required this.b,
    required this.box,
    required this.laid,
    required this.preferred,
    required this.lh,
    required this.w,
    required this.h,
  }) : effW = w;
  final TranslateBlock b;
  final List<double> box;
  TextFitResult laid;
  final double preferred;
  final double lh;
  final double w;
  final double h;

  /// 收窄后的可用行宽（默认 = w；C1 起不再收窄）。
  double effW;

  /// C1 向下借空白的位移（pt，>0 = 下移；白涂/行位置都用它）。
  double dy = 0;

  /// 已剥掉 <sN> 样式标签的译文纯文本：碰撞重排（widen/shrink）重 fit 时也必须用
  /// 它，不能用 b.translatedText（带标签）——否则重排后的 laid.lines 含字面
  /// <s0>…</s0>，与 processed 对不上 → segs=null + 标签被当正文画出来
  /// （审计发现 p124_b0 / p201_b2 / p204_b36 四块）。
  String plain = '';

  /// Retain 首行缩进 / 其余行缩进（pt；0 = 不缩）。
  double firstIndent = 0;
  double restIndent = 0;
}
