// ocr/translate/translated_layout.dart
// P2 的核心计算：「重新铺字」。
//
// 输入：块的框（pt）+ 译文。输出：字号 + 每行文本与基线。
//
// 为什么单独成文件：它是纯函数，不碰 PDF、不碰 UI，可以完整单测；
// 阅读态（画布）和导出态（写 PDF）都要用它，只是消费方式不同。
//
// 宽度用 font_coverage 的 advance 表算（母字体 simhei，unitsPerEm=256），
// 与写层用同一份度量 —— 这样画出来的排版和写进 PDF 的一致。
library;

import 'dart:math' as math;

import '../../pdf/font_coverage.dart';

/// 单行文字宽度测量（pt）。默认 null 时用静态字宽表 [textWidthPt]；
/// 阅读态传入与 painter 相同的 TextStyle/TextPainter 测量，避免「算得下」和
/// 「画得下」对不上（静态字宽表是母字体 simhei 的度量）。
typedef TextWidthMeasurer = double Function(String text, double fontSize);

/// 一行译文。
class TranslatedLine {
  TranslatedLine(this.text, this.baselineY);
  final String text;

  /// 基线 y，相对块框**上边**（pt，向下为正）。
  final double baselineY;

  @override
  String toString() => text;
}

/// 排版结果。
class TranslatedLayout {
  TranslatedLayout({
    required this.fontSize,
    required this.lines,
    required this.fits,
  });

  final double fontSize;
  final List<TranslatedLine> lines;

  /// 最小字号都塞不下时为 false（调用方应改为「截断并标注」或「外溢到框外」）。
  final bool fits;

  /// 排版占用的总高度（pt）。
  double get usedHeight =>
      lines.isEmpty ? 0 : lines.last.baselineY + fontSize * 0.25;
}

/// 一个字宽（pt）。不在覆盖表里的码位按 [fallbackAdvance] 算。
double charWidthPt(
  int codePoint,
  double fontSize, {
  int fallbackAdvance = 256,
}) {
  final a = advanceOf(codePoint) ?? fallbackAdvance;
  return a / kStaticUnitsPerEm * fontSize;
}

/// 一段文字的宽度（pt）。
double textWidthPt(String text, double fontSize) {
  var w = 0.0;
  for (final cp in text.runes) {
    w += charWidthPt(cp, fontSize);
  }
  return w;
}

/// 把译文排进 [bboxPt]（`[x0, y0, x1, y1]`）。
///
/// 策略：在 [[minFontSize], [maxFontSize]] 里二分找最大字号，使折行后的总高不超框。
/// 折行按「不可分割单元」：中日韩单字可断，西文按词断（避免把 DNA 拆成 D/N/A）。
TranslatedLayout layoutTranslated({
  required String text,
  required List<double> bboxPt,
  double minFontSize = 3.0,
  double maxFontSize = 48.0,
  double lineHeightRatio = 1.25,
}) {
  if (bboxPt.length != 4) {
    return TranslatedLayout(
      fontSize: minFontSize,
      lines: const [],
      fits: false,
    );
  }
  final x0 = bboxPt[0], y0 = bboxPt[1], x1 = bboxPt[2], y1 = bboxPt[3];
  final w = x1 - x0;
  final h = y1 - y0;
  final t = text.trim();
  if (t.isEmpty || w <= 0 || h <= 0) {
    return TranslatedLayout(
      fontSize: minFontSize,
      lines: const [],
      fits: false,
    );
  }

  var lo = minFontSize;
  var hi = maxFontSize;
  // 上限不该超过框高（一行都放不下就别试了）。
  if (hi > h) hi = h;
  TranslatedLayout? best;
  for (var iter = 0; iter < 20; iter++) {
    final mid = (lo + hi) / 2;
    final lines = _wrap(t, w, mid, textWidthPt);
    final totalH = lines.length * mid * lineHeightRatio;
    if (totalH <= h) {
      best = _build(lines, mid, lineHeightRatio);
      lo = mid;
    } else {
      hi = mid;
    }
  }
  if (best != null) return best;

  // 最小字号也塞不下：仍按最小字号排，但标记 fits=false。
  final lines = _wrap(t, w, minFontSize, textWidthPt);
  final laid = _build(lines, minFontSize, lineHeightRatio);
  return TranslatedLayout(
    fontSize: laid.fontSize,
    lines: laid.lines,
    fits: false,
  );
}

TranslatedLayout _build(List<String> lines, double fs, double lh) {
  final out = <TranslatedLine>[];
  for (var i = 0; i < lines.length; i++) {
    // 基线放在每行的「上沿 + 字号 * 0.8」：母字体 ascent 约 0.86em，
    // 0.8 让字形略偏上，和原书正文观感一致。
    final baseline = i * fs * lh + fs * 0.8;
    out.add(TranslatedLine(lines[i], baseline));
  }
  return TranslatedLayout(fontSize: fs, lines: out, fits: true);
}

/// 按 [width] 折行。
/// 行尾禁则允许「悬挂」的标点：末字是 NO_START 时，最多让它的 0.5em 挂进右余量。
double _hangingPunctWidth(String line, double fs, TextWidthMeasurer measure) {
  if (line.isEmpty) return 0;
  final String last = String.fromCharCode(line.runes.last);
  if (!_noStartChars.contains(last)) return 0;
  return math.min(measure(last, fs), 0.5 * fs);
}

/// 有效行宽（扣掉行尾悬挂标点；PaperBridge typeset.ts 的 lineWidth - hang）。
double _effectiveLineWidth(String line, double fs, TextWidthMeasurer measure) =>
    math.max(0, measure(line, fs) - _hangingPunctWidth(line, fs, measure));

/// 供页面级碰撞守卫复用：实际有效行宽（pt，含行尾标点悬挂扣减）。
double retainEffectiveLineWidth(
  String line,
  double fs,
  TextWidthMeasurer measure,
) => _effectiveLineWidth(line, fs, measure);

/// 单 CJK 字/全角标点可断（可被「行首禁则」拉着一起换行）；西文词不可断。
bool _isBreakableUnit(String u) {
  final runes = u.runes.toList();
  return runes.length == 1 && _isCjk(runes.first);
}

/// PaperBridge typeset.ts spaceMixed：汉字与 [A-Za-z0-9]（以及 %→汉字）之间补一个空格。
String retainSpaceMixed(String text) {
  bool isHan(int cp) =>
      (cp >= 0x3400 && cp <= 0x4DBF) ||
      (cp >= 0x4E00 && cp <= 0x9FFF) ||
      (cp >= 0xF900 && cp <= 0xFAFF) ||
      (cp >= 0x3040 && cp <= 0x309F) ||
      (cp >= 0x30A0 && cp <= 0x30FF) ||
      (cp >= 0xAC00 && cp <= 0xD7AF) ||
      (cp >= 0x20000 && cp <= 0x2FA1F);
  bool isAlnum(int cp) =>
      (cp >= 0x30 && cp <= 0x39) ||
      (cp >= 0x41 && cp <= 0x5A) ||
      (cp >= 0x61 && cp <= 0x7A);
  final runes = text.runes.toList();
  final b = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    final int cur = runes[i];
    if (i > 0) {
      final int prev = runes[i - 1];
      if ((isHan(prev) && isAlnum(cur)) ||
          ((isAlnum(prev) || prev == 0x25) && isHan(cur))) {
        b.write(' ');
      }
    }
    b.writeCharCode(cur);
  }
  return b.toString();
}

List<String> _wrap(
  String text,
  double width,
  double fs,
  TextWidthMeasurer measure, {
  double firstIndent = 0,
  double restIndent = 0,
}) {
  final units = _splitUnits(retainSpaceMixed(text));
  if (units.isEmpty) return <String>[''];
  final ws = <double>[for (final u in units) measure(u, fs)];
  final lines = <String>[];
  // 行宽：首行 = width - firstIndent，其余行 = width - restIndent
  // （Retain 首行缩进 / 悬挂；默认 0 = 与旧行为一致）。
  double avail() => width - (lines.isEmpty ? firstIndent : restIndent);
  final cur = <int>[];
  var curW = 0.0;
  void flush() {
    // 行尾空白不进结果行。
    while (cur.isNotEmpty && units[cur.last].trim().isEmpty) {
      curW -= ws[cur.last];
      cur.removeLast();
    }
    if (cur.isNotEmpty) lines.add(cur.map((int i) => units[i]).join());
    cur.clear();
    curW = 0;
  }

  for (var i = 0; i < units.length; i++) {
    final String u = units[i];
    final double w = ws[i];
    // 行首不写空格（PaperBridge：space token 在空行被跳过）。
    if (cur.isEmpty && u.trim().isEmpty) continue;
    if (cur.isEmpty &&
        w > avail() + 1e-6 &&
        !_isBreakableUnit(u) &&
        u.runes.length > 1) {
      // 空行上放不下的不可断单元（长 URL/长词）：按字符均分拆行（PaperBridge breakLines）。
      final runes = u.runes.toList();
      final per = w / runes.length;
      final buf = StringBuffer();
      var lineW = 0.0;
      for (final cp in runes) {
        if (buf.isNotEmpty && lineW + per > avail() + 1e-6) {
          lines.add(buf.toString());
          buf.clear();
          lineW = 0;
        }
        buf.writeCharCode(cp);
        lineW += per;
      }
      if (buf.isNotEmpty) lines.add(buf.toString());
      continue;
    }
    if (cur.isEmpty || curW + w <= avail() + 1e-6) {
      cur.add(i);
      curW += w;
      continue;
    }
    final String first = String.fromCharCode(u.runes.first);
    // PaperBridge typeset.ts：行首禁则（。，、；：？！）」』》】〉… 等不能行首）。
    // 只有上一单元是可断单字（CJK）才把它一起带到下一行；西文词不拉，走悬挂。
    if (_noStartChars.contains(first)) {
      if (cur.length > 1) {
        final int prevIdx = cur.last;
        final String prevU = units[prevIdx];
        final String prevFirst = String.fromCharCode(prevU.runes.first);
        if (_isBreakableUnit(prevU) && !_noStartChars.contains(prevFirst)) {
          curW -= ws[prevIdx];
          cur.removeLast();
          flush();
          cur.add(prevIdx);
          curW += ws[prevIdx];
          cur.add(i);
          curW += w;
          continue;
        }
      }
      // 悬挂：留在本行，允许超出 width（有效宽度扣掉悬挂量，见 _effectiveLineWidth）。
      cur.add(i);
      curW += w;
      continue;
    }
    // Line-end forbidden: carry a trailing open bracket to the next line.
    int? carry;
    if (cur.length > 1) {
      final String lastU = units[cur.last];
      final String last = String.fromCharCode(lastU.runes.last);
      if (_noEndChars.contains(last)) {
        carry = cur.removeLast();
        curW -= ws[carry];
      }
    }
    flush();
    if (carry != null) {
      cur.add(carry);
      curW += ws[carry];
    }
    cur.add(i);
    curW += w;
  }
  flush();
  return lines.isEmpty ? <String>[''] : lines;
}

/// 行首禁则字符（PaperBridge typeset.ts NO_START）。
const String _noStartChars = '，。、；：？！）」』》】〉…—～,.;:?!)]}%”’·';

/// 行尾禁则字符（PaperBridge typeset.ts NO_END）。
const String _noEndChars = '（「『《【〈“‘([{';

/// 切「不可分割单元」：中日韩单字一个单元；西文按词（空格分隔）；标点跟随前一个单元。
List<String> _splitUnits(String text) {
  final out = <String>[];
  final buf = StringBuffer();
  void flush() {
    if (buf.isNotEmpty) {
      out.add(buf.toString());
      buf.clear();
    }
  }

  for (final cp in text.runes) {
    final isCjk = _isCjk(cp);
    if (cp == 0x20) {
      // 空格：结束当前词，空格单独成单元（PaperBridge space token；行首跳过、行尾去掉）。
      flush();
      out.add(' ');
      continue;
    }
    if (isCjk) {
      flush();
      out.add(String.fromCharCode(cp));
      continue;
    }
    // 西文标点跟随前一个词，避免行首出现「,」。
    // BUG 修复：必须「当前词 buf 为空」且上一个单元是真实词（不是空格 token）才跟上去。
    // 旧逻辑对 "1.3" 的 '.' 直接 out.last(' ') += '.'，buf 里的 "1" 之后 flush 成 "13"
    // → 行文本变成 "学习目标 .13"（数字 1 丢失 + 与 processed 对不上 → 样式段 segs=null
    //   → 红色 "学习目标 1.3" 丢色；Key Terms "p. 9" 同样中招）。
    if (_isTrailingPunct(cp) &&
        buf.isEmpty &&
        out.isNotEmpty &&
        out.last.trim().isNotEmpty) {
      out[out.length - 1] = out.last + String.fromCharCode(cp);
      continue;
    }
    buf.writeCharCode(cp);
  }
  flush();
  return out;
}

bool _isCjk(int cp) =>
    (cp >= 0x3400 && cp <= 0x9FFF) ||
    (cp >= 0x3000 && cp <= 0x303F) ||
    (cp >= 0xFF00 && cp <= 0xFFEF);

bool _isTrailingPunct(int cp) =>
    cp == 0x2C ||
    cp == 0x2E ||
    cp == 0x3B ||
    cp == 0x3A ||
    cp == 0x29 ||
    cp == 0x5D ||
    cp == 0x7D ||
    cp == 0x3002 ||
    cp == 0xFF0C ||
    cp == 0xFF09;

// ===========================================================================
// 拟合器 v2：把译文塞进原框。
//
// 规则不是我们发明的，是照两个实现抄的：
//   * PageBridge（macOS/Sources/PageBridgeCore/StructuredReadingTextLayout.swift:92-135）
//     在 [minimum, maximum] 里二分找能装下的最大字号；minimum = max(5, min(8, S0 * 0.85))；
//     到 minimum 还装不下 -> overflows = true，调用方 clip 到原框（"overflow never grows it"）。
//   * retain-pdf（render/layout/payload/fit_typst_bounds.py:26-85）
//     字号和行距都缩，各有硬地板：正文字号地板 6.6~7.1pt、缩幅 42~52%；行距地板按比例。
//
// 为什么要有档位：缩字号、压行距、硬裁三件事的优先级要说清楚，调用方才知道
// 手里这块到底挨了哪一刀。
// ===========================================================================

/// 拟合档位，从好到差。
enum FitTier {
  /// 原字号、原行高就装得下。
  base,

  /// 只缩了字号，行高没动。
  shrink,

  /// 字号到软下限后，行高也压到了下限档。
  shrinkLeading,

  /// 缩到底还装不下：照排、标记、由调用方裁到框内。
  overflow,
}

/// 拟合参数。默认值全部来自 PageBridge 与 retain-pdf 的硬数字。
class TextFitOptions {
  const TextFitOptions({
    this.readerMinFontSize = 8.0,
    // Retain MIN_FONT = 4.8：碰撞/放不下时最低缩到 4.8pt（之前 5.0）。
    this.absoluteMinFontSize = 4.8,
    this.preferredShrinkCap = 0.85,
    this.hardFloorFontSize = 4.0,
    this.hardShrinkRatio = 0.60,
    this.preferredLeadingFloor = 0.85,
    this.absoluteMinLeading = 1.05,
    this.iterations = 12,
    this.epsilon = 0.05,
  });

  /// PageBridge 的 minimumFontSize：正文 9.4pt 以上保 8pt 底。
  final double readerMinFontSize;

  /// PageBridge 的绝对底 5pt。
  final double absoluteMinFontSize;

  /// PageBridge 的 0.85：小字允许缩到原字号 85%。
  final double preferredShrinkCap;

  /// retain-pdf 的正文地板（6.6~7.1pt 取最松的 6.6）。
  final double hardFloorFontSize;

  /// retain-pdf 的缩幅（正文 42~52% 取中间 45%）。
  final double hardShrinkRatio;

  /// 行高倍数的相对下限：L_floor = max(absoluteMinLeading, L0 * 该值)。
  final double preferredLeadingFloor;

  /// 行高倍数的绝对下限（Flutter TextPainter.height 口径）。
  final double absoluteMinLeading;

  final int iterations;
  final double epsilon;
}

/// 一次拟合的结果。调用方应把它写进文档，回看与导出都用同一份。
class TextFitResult {
  const TextFitResult({
    required this.fontSize,
    required this.lineHeight,
    required this.lines,
    required this.fits,
    required this.overflowPt,
    required this.tier,
    this.overflowWidthPt = 0,
  });

  final double fontSize;
  final double lineHeight;
  final List<String> lines;
  final bool fits;

  /// 竖向溢出（pt）：usedHeight - boxHeight，装得下时为 0。
  final double overflowPt;

  /// 横向溢出（pt）：最宽一行 - boxWidth，装得下时为 0。
  final double overflowWidthPt;

  final FitTier tier;

  /// 实际占用高度（照 PaperBridge：(n-1)×pitch + em×(ascent .86 + descent .24)）。
  double get usedHeight => lines.isEmpty
      ? 0
      : (lines.length - 1) * fontSize * lineHeight + fontSize * 1.1;
}

class _FitTry {
  _FitTry(
    this.lines,
    this.pitch,
    this.maxLineWidth,
    this.heightOk,
    this.fontSize,
  );
  final List<String> lines;

  /// 行距（pt，基线到基线）。
  final double pitch;
  final double maxLineWidth;
  final bool heightOk;
  final double fontSize;
}

/// 把 [text] 塞进 [boxWidth] × [boxHeight]，优先用 [preferredFontSize]（原字号）。
///
/// [singleLine] 为 true 时按「单行单元格」处理：不折行，只按宽度缩字号
/// （PaperDuet 的表格单元格就是「一行尽可能大」）。
/// 把 [text] 塞进 [boxWidth] × [boxHeight]，优先用 [preferredFontSize]（原字号）。
///
/// 高度/行距口径照 PaperBridge typeset.ts layoutParagraph：
///   orig = 原行距(pt) = preferredLineHeight × preferredFontSize
///   pref = clamp(orig, 1.22em, 1.6em)；minP = max(1.08em, min(1.15em, orig × scale))
///   room = boxHeight + 0.3em - 1.1em（ascent .86 + descent .24）；(n-1)×pitch ≤ room
/// 行距先压（到 minP），压不够才继续缩字号。
TextFitResult fitTextInto({
  required String text,
  required double boxWidth,
  required double boxHeight,
  required double preferredFontSize,
  double preferredLineHeight = 1.25,
  bool singleLine = false,
  TextFitOptions options = const TextFitOptions(),
  TextWidthMeasurer? measureWidth,

  /// 碰撞回退时的字号上限（null = preferredFontSize）。
  double? maxFontSize,

  /// 首行缩进 / 其余行缩进（pt，Retain 首行缩进 / 悬挂；默认 0 = 旧行为）。
  double firstLineIndent = 0,
  double restIndent = 0,
}) {
  final t = text.trim();
  if (t.isEmpty || boxWidth <= 0 || boxHeight <= 0 || preferredFontSize <= 0) {
    return const TextFitResult(
      fontSize: 0,
      lineHeight: 0,
      lines: <String>[],
      fits: false,
      overflowPt: 0,
      tier: FitTier.overflow,
    );
  }

  final widthMeasure = measureWidth ?? textWidthPt;
  final double s0 = math.min(
    preferredFontSize,
    maxFontSize ?? preferredFontSize,
  );
  final double l0 = preferredLineHeight;
  const double kAscent = 0.86;
  const double kDescent = 0.24;
  const double kSlack = 0.30;
  final double origPitch = l0 * s0;

  _FitTry measure(double s) {
    final lines = singleLine
        ? <String>[t]
        : _wrap(
            t,
            boxWidth,
            s,
            widthMeasure,
            firstIndent: firstLineIndent,
            restIndent: restIndent,
          );
    var maxW = 0.0;
    for (var li = 0; li < lines.length; li++) {
      final String ln = lines[li];
      // 行尾 NO_START 标点允许悬挂 0.5em（PaperBridge lineWidth - hang）。
      final double indent = singleLine
          ? 0.0
          : (li == 0 ? firstLineIndent : restIndent);
      final double w = indent + _effectiveLineWidth(ln, s, widthMeasure);
      if (w > maxW) maxW = w;
    }
    final int n = lines.length;
    final double pref = math.min(math.max(origPitch, s * 1.22), s * 1.6);
    final double minP = math.max(
      s * 1.08,
      math.min(s * 1.15, origPitch * (s / s0)),
    );
    final double room = boxHeight + kSlack * s - s * (kAscent + kDescent);
    double pitch;
    bool heightOk;
    if (singleLine) {
      pitch = s * l0;
      heightOk = room >= -0.01;
    } else if (n <= 1) {
      pitch = pref;
      heightOk = room >= -0.01;
    } else if ((n - 1) * pref <= room + 0.01) {
      pitch = pref;
      heightOk = true;
    } else if ((n - 1) * minP <= room + 0.01) {
      pitch = room / (n - 1);
      heightOk = true;
    } else {
      pitch = pref;
      heightOk = false;
    }
    return _FitTry(lines, pitch, maxW, heightOk, s);
  }

  bool fitsIn(_FitTry m) => m.maxLineWidth <= boxWidth + 0.5 && m.heightOk;

  TextFitResult resultOf(_FitTry m, FitTier tier, {required bool fits}) {
    final double lh = m.fontSize > 0 ? m.pitch / m.fontSize : l0;
    final double usedH = m.lines.length <= 1
        ? (m.lines.isEmpty ? 0 : m.fontSize * (kAscent + kDescent))
        : (m.lines.length - 1) * m.pitch + m.fontSize * (kAscent + kDescent);
    return TextFitResult(
      fontSize: m.fontSize,
      lineHeight: lh,
      lines: m.lines,
      fits: fits,
      overflowPt: fits ? 0 : math.max(0.0, usedH - boxHeight),
      overflowWidthPt: fits ? 0 : math.max(0.0, m.maxLineWidth - boxWidth),
      tier: tier,
    );
  }

  final atBase = measure(s0);
  if (fitsIn(atBase)) {
    return resultOf(atBase, FitTier.base, fits: true);
  }

  // 软下限（照旧：PageBridge 的 8pt / 85% 规则）。
  final double softUnclamped = math.max(
    options.absoluteMinFontSize,
    math.min(options.readerMinFontSize, s0 * options.preferredShrinkCap),
  );
  final double sSoft = math.min(s0, softUnclamped);
  final double sHard = math.min(
    sSoft,
    math.max(options.hardFloorFontSize, s0 * options.hardShrinkRatio),
  );

  final double? shrink = _largestFittingSize(
    measure,
    fitsIn,
    sSoft,
    s0,
    options,
  );
  if (shrink != null) {
    return resultOf(measure(shrink), FitTier.shrink, fits: true);
  }

  final double? hard = _largestFittingSize(
    measure,
    fitsIn,
    sHard,
    sSoft,
    options,
  );
  if (hard != null) {
    return resultOf(measure(hard), FitTier.shrinkLeading, fits: true);
  }

  return resultOf(measure(sHard), FitTier.overflow, fits: false);
}

/// 在 [lo, hi] 里二分找「装得下」的最大字号；[lo] 都装不下返回 null。
double? _largestFittingSize(
  _FitTry Function(double s) measure,
  bool Function(_FitTry) fitsIn,
  double lo,
  double hi,
  TextFitOptions options,
) {
  if (!fitsIn(measure(lo))) return null;
  if (fitsIn(measure(hi))) return hi;
  var a = lo;
  var b = hi;
  for (var i = 0; i < options.iterations && b - a > options.epsilon; i++) {
    final double mid = (a + b) / 2;
    if (fitsIn(measure(mid))) {
      a = mid;
    } else {
      b = mid;
    }
  }
  return a;
}
