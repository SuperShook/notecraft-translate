// retain_line_layout.dart —— 换行/自然宽层（上游 text/linebreak.js + text/measurer.js 的最小移植）：
// 真实字体度量 RetainFontMetrics.shape + CJK 标点行尾半宽删减（trimmedEnd/lineEndAdjustEm/lineWidthEm）
// + 避头尾 + greedy 断行；输出 measurer.layout 同口径的 lines（width 为 contentWidth，非 justify 后宽）。
// 尚未移植：Knuth-Plass 优化、URL 特例、balance、OBJECT 占位、完整 UAX#14。
library;

import 'dart:math' as math;

import 'retain_text_metrics.dart';

const String _lineSeparator = '\u2028';
const String _beginPunct = '“‘《〈（『「【〖〔［｛';
const String _endPunct = '”’，．。、：；》〉）』」】〗〕］｝？！';
const String _leftAligned = '，。．、：；》）』」】〗〕〉］｝？！”’';
const String _rightAligned = '《（『「【〖〔〈［｛“‘';
const String _centerAligned = '・·';
const double _eps = 1e-4;

bool _isSpace(String c) =>
    c == ' ' || c == '\t' || c == '\u00A0' || c == '\u3000';

bool _isCjkCp(int cp) =>
    (cp >= 0x3400 && cp <= 0x4DBF) ||
    (cp >= 0x4E00 && cp <= 0x9FFF) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0x3040 && cp <= 0x309F) ||
    (cp >= 0x30A0 && cp <= 0x30FF) ||
    (cp >= 0x20000 && cp <= 0x2FA1F);

bool _isLetterOrNumberCp(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xC0 && cp <= 0x24F) ||
    (cp >= 0x370 && cp <= 0x3FF) ||
    (cp >= 0x400 && cp <= 0x4FF) ||
    (cp >= 0x30 && cp <= 0x39) || // Nd (ASCII)
    cp == 0x23 ||
    cp == 0x24 ||
    cp == 0x25 ||
    cp == 0x26; // # $ % &

int _codePointAt(String s, int i) {
  final int first = s.codeUnitAt(i);
  if (first >= 0xD800 && first <= 0xDBFF && i + 1 < s.length) {
    final int second = s.codeUnitAt(i + 1);
    if (second >= 0xDC00 && second <= 0xDFFF) {
      return 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
    }
  }
  return first;
}

class RetainLine {
  const RetainLine({
    required this.start,
    required this.end,
    required this.width,
    required this.justified,
    required this.forced,
    required this.top,
    required this.baseline,
  });
  final int start;
  final int end;

  /// contentWidth（pt，自然排版宽，非 justify 后宽）。
  final double width;
  final bool justified;
  final bool forced;
  final double top;
  final double baseline;
}

class RetainLineLayout {
  const RetainLineLayout({
    required this.lines,
    required this.height,
    required this.maxLineWidth,
    required this.leading,
  });
  final List<RetainLine> lines;
  final double height;
  final double maxLineWidth;
  final double leading;
}

class _Prepared {
  _Prepared(this.text, this.fm) : n = text.length {
    adv = List<double>.filled(n, 0);
    shrinkL = List<double>.filled(n, 0);
    shrinkR = List<double>.filled(n, 0);
    spaceL = List<double>.filled(n, 0);
    spaceR = List<double>.filled(n, 0);
    kernR = List<double>.filled(n, 0);
    glyph = List<int>.filled(n, 0);
    cj = List<int>.filled(n, 0);
    punct = List<int>.filled(n, 0);
    prefix = List<double>.filled(n + 1, 0);
    _prepare();
  }
  final String text;
  final RetainFontMetrics fm;
  final int n;
  late final List<double> adv;
  late final List<double> shrinkL;
  late final List<double> shrinkR;
  late final List<double> spaceL;
  late final List<double> spaceR;
  late final List<double> kernR;
  late final List<int> glyph;
  late final List<int> cj;
  late final List<int> punct;
  late final List<double> prefix;

  void _prepare() {
    final List<double> shaped = fm.shape(text);
    for (var i = 0; i < n; i++) {
      adv[i] = shaped[i];
    }
    final List<int> glyphs = <int>[];
    var i = 0;
    while (i < n) {
      final int cp = _codePointAt(text, i);
      final int width = cp > 0xFFFF ? 2 : 1;
      final String ch = String.fromCharCode(cp);
      final bool continuation = i > 0 && adv[i] == 0 && !_isSpace(ch);
      if (!continuation) {
        glyph[i] = 1;
        glyphs.add(i);
        cj[i] = _isCjkCp(cp) ? 1 : 0;
        if (_leftAligned.contains(ch)) {
          punct[i] = 1;
          shrinkR[i] = adv[i] / 2;
        } else if (_rightAligned.contains(ch)) {
          punct[i] = 2;
          shrinkL[i] = adv[i] / 2;
        } else if (_centerAligned.contains(ch)) {
          punct[i] = 3;
          shrinkL[i] = adv[i] / 4;
          shrinkR[i] = adv[i] / 4;
        }
      }
      i += width;
    }
    bool letter(int index) => _isLetterOrNumberCp(_codePointAt(text, index));
    for (var k = 0; k < glyphs.length; k++) {
      final int gi = glyphs[k];
      if (cj[gi] == 0) continue;
      if (k + 1 < glyphs.length && letter(glyphs[k + 1])) {
        adv[gi] += 0.25;
        spaceR[gi] = 0.25;
      }
      if (k > 0 && letter(glyphs[k - 1])) {
        adv[gi] += 0.25;
        spaceL[gi] = 0.25;
      }
    }
    for (var k = 0; k + 1 < glyphs.length; k++) {
      final int a = glyphs[k];
      final int b = glyphs[k + 1];
      if (punct[a] == 0 || punct[b] == 0) continue;
      final double delta = adv[a] / 2;
      if (shrinkR[a] + shrinkL[b] >= delta) {
        final double left = math.min(shrinkR[a], delta);
        adv[a] -= left;
        shrinkR[a] -= left;
        adv[b] -= delta - left;
        shrinkL[b] -= delta - left;
      }
    }
    for (var i = 0; i < n; i++) {
      prefix[i + 1] = prefix[i] + adv[i];
    }
  }

  int trimmedEnd(int start, int end, bool mandatory) {
    var e = end;
    while (e > start &&
        (text[e - 1] == _lineSeparator || text[e - 1] == '\n')) {
      e -= 1;
    }
    if (!mandatory) {
      while (e > start && _isSpace(text[e - 1])) {
        e -= 1;
      }
    }
    return e;
  }

  int lastGlyph(int start, int end) {
    for (var i = end - 1; i >= start; i--) {
      if (glyph[i] == 1) return i;
    }
    return -1;
  }

  bool endsInCjk(int e) {
    if (e <= 0) return false;
    var idx = e - 1;
    final int cu = text.codeUnitAt(idx);
    if (cu >= 0xDC00 && cu <= 0xDFFF && idx > 0) {
      final int prev = text.codeUnitAt(idx - 1);
      if (prev >= 0xD800 && prev <= 0xDBFF) idx -= 1;
    }
    final int cp = _codePointAt(text, idx);
    final String ch = String.fromCharCode(cp);
    return _endPunct.contains(ch) || _isCjkCp(cp);
  }

  double lineEndAdjustEm(int start, int e) {
    if (e <= start) return 0;
    if (!endsInCjk(e)) return 0;
    final int g = lastGlyph(start, e);
    if (g < 0) return 0;
    if (punct[g] == 1) return shrinkR[g];
    if (cj[g] == 1 && spaceR[g] > 0) return spaceR[g];
    return 0;
  }

  double lineWidthEm(int start, int end, bool mandatory, bool lead) {
    final int e = trimmedEnd(start, end, mandatory);
    if (e <= start) return 0;
    double width = prefix[e] - prefix[start];
    final String first = text[start];
    if (!(lead && start == 0) &&
        (_beginPunct.contains(first) || cj[start] == 1)) {
      if (punct[start] == 2) {
        width -= shrinkL[start];
      } else if (cj[start] == 1 && spaceL[start] > 0) {
        width -= spaceL[start];
      }
    }
    if (e < n) {
      final int g = lastGlyph(start, e);
      if (g >= 0) width -= kernR[g];
    }
    return width - lineEndAdjustEm(start, e);
  }

  /// 简化 break 机会：不在 END_PUNCT 前断行（避头尾）；ASCII 字母/数字串内不断。
  bool canBreakBefore(int i) {
    if (i <= 0 || i >= n) return false;
    final int cp = _codePointAt(text, i);
    final String ch = String.fromCharCode(cp);
    if (_endPunct.contains(ch)) return false;
    final int prev = _codePointAt(text, i - 1);
    if (_isLetterOrNumberCp(prev) && _isLetterOrNumberCp(cp)) return false;
    return true;
  }

  // ── linebreak.js:532-708,790-800：adjustability / cjkRunt / lineCost / optimizedBreaks / withoutRunt ──
  List<double>? _stretchSums;
  List<double>? _shrinkSums;
  List<int>? _justSums;
  bool? _hasHan;

  double _leftShrink(int i) => shrinkL[i] + (spaceL[i] > 0 ? 0.125 : 0);

  ({double stretch, double shrink, int justifiables}) glyphAdjustability(
    int i,
  ) {
    final String c = text[i];
    if (c == _lineSeparator) return (stretch: 0, shrink: 0, justifiables: 0);
    if (_isSpace(c)) {
      return (
        stretch: adv[i] * 0.5,
        shrink: math.min(adv[i] / 3, adv[i] * 0.75),
        justifiables: 1,
      );
    }
    final double shrink =
        _leftShrink(i) + shrinkR[i] + (spaceR[i] > 0 ? 0.125 : 0);
    final bool justifiable =
        cj[i] == 1 ||
        punct[i] > 0 ||
        (i + 1 < n &&
            spaceL[i + 1] > 0 &&
            _isLetterOrNumberCp(_codePointAt(text, i)));
    return (stretch: 0, shrink: shrink, justifiables: justifiable ? 1 : 0);
  }

  void _ensureAdjustSums() {
    if (_stretchSums != null) return;
    final List<double> st = List<double>.filled(n + 1, 0);
    final List<double> sh = List<double>.filled(n + 1, 0);
    final List<int> ju = List<int>.filled(n + 1, 0);
    for (var i = 0; i < n; i++) {
      final ({double stretch, double shrink, int justifiables}) a =
          glyph[i] == 1
          ? glyphAdjustability(i)
          : (stretch: 0, shrink: 0, justifiables: 0);
      st[i + 1] = st[i] + a.stretch;
      sh[i + 1] = sh[i] + a.shrink;
      ju[i + 1] = ju[i] + a.justifiables;
    }
    _stretchSums = st;
    _shrinkSums = sh;
    _justSums = ju;
  }

  ({double stretch, double shrink, int justifiables}) lineAdjustability(
    int start,
    int end,
    bool mandatory,
    bool lead,
  ) {
    final int e = trimmedEnd(start, end, mandatory);
    if (e <= start) return (stretch: 0, shrink: 0, justifiables: 0);
    _ensureAdjustSums();
    final double stretch = _stretchSums![e] - _stretchSums![start];
    double shrink = _shrinkSums![e] - _shrinkSums![start];
    int justifiables = _justSums![e] - _justSums![start];
    if (glyph[start] == 1 &&
        !(lead && start == 0) &&
        !_isSpace(text[start]) &&
        (punct[start] == 2 || (cj[start] == 1 && spaceL[start] > 0))) {
      shrink -= _leftShrink(start);
    }
    final int g = lastGlyph(start, e);
    if (g >= 0) {
      if (lineEndAdjustEm(start, e) > 0) {
        if (punct[g] == 1) {
          shrink -= shrinkR[g];
        } else if (cj[g] == 1 && spaceR[g] > 0) {
          shrink -= 0.125;
        }
      }
      if (cj[g] == 1 || punct[g] > 0) justifiables -= 1;
    }
    return (
      stretch: math.max(0, stretch),
      shrink: math.max(0, shrink),
      justifiables: math.max(0, justifiables),
    );
  }

  bool _isHanCp(int cp) =>
      (cp >= 0x3400 && cp <= 0x4DBF) ||
      (cp >= 0x4E00 && cp <= 0x9FFF) ||
      (cp >= 0xF900 && cp <= 0xFAFF) ||
      (cp >= 0x20000 && cp <= 0x2FA1F);

  /// cjkRunt：末行（非首行、含 Han）可见字符 0 < visible ≤ 2。
  bool cjkRunt(int start, int end) {
    _hasHan ??= text.runes.any(_isHanCp);
    if (!(_hasHan ?? false) || start == 0) return false;
    var visible = 0;
    for (var i = start; i < end; i++) {
      final String c = text[i];
      if (_isSpace(c) || c == _lineSeparator || c == '\n') continue;
      visible += 1;
      if (visible > 2) return false;
    }
    return visible > 0;
  }

  static const double _minRatio = -1;
  static const double _runtCost = 100;
  static const double _cjkRuntCost = 200;
  static const double _boundEps = 1e-3;

  ({double width, double ratio, bool overfull, double cost}) lineCost({
    required double availableFirst,
    required double availableRest,
    required double size,
    required bool justify,
    required bool lead,
    required int start,
    required int end,
    required bool mandatory,
    required bool unbreakable,
  }) {
    final bool first = start == 0;
    final double width = lineWidthEm(start, end, mandatory, lead) * size;
    final double available = first ? availableFirst : availableRest;
    double delta = available - width;
    if (delta.abs() < 1e-9) delta = 0;
    final ({double stretch, double shrink, int justifiables}) adj =
        lineAdjustability(start, end, mandatory, lead);
    final double adjustability = (delta >= 0 ? adj.stretch : adj.shrink) * size;
    double ratio = adjustability > 0
        ? delta / adjustability
        : (delta == 0
              ? 0
              : (delta > 0 ? double.infinity : double.negativeInfinity));
    if (ratio > 1) {
      final double extra =
          (delta - adjustability) / math.max(1, adj.justifiables);
      ratio = 1 + extra / (size / 2);
    }
    ratio = math.min(10, math.max(_minRatio - 1, ratio));
    final double minRatio = justify ? _minRatio : 0;
    double badness;
    if (ratio < minRatio) {
      badness = 1e6;
    } else if (!mandatory || ratio < 0) {
      badness = 100 * math.pow(ratio.abs(), 3).toDouble();
    } else {
      badness = 0;
    }
    final double runt = mandatory && end >= n && cjkRunt(start, end)
        ? _cjkRuntCost
        : 0;
    final double penalty = math.max(
      mandatory && unbreakable ? _runtCost : 0,
      runt,
    );
    final double base = 1 + badness + penalty;
    return (
      width: width,
      ratio: ratio,
      overfull: ratio < minRatio,
      cost: base * base,
    );
  }
}

/// layoutLinesRetain：greedy → withoutRunt（末行 CJK runt 时用 optimizedBreaks，以 greedy cost 为 bound）。
/// 字段口径同上游 measurer.layout：width=contentWidth(pt)、justified=align=='justify' && !last && !forced、
/// top=y、baseline=top+ascender*fontSize、y=baseline+descender*fontSize+(last?0:leading)。
RetainLineLayout layoutLinesRetain(
  String text,
  RetainFontMetrics fm, {
  required double fontSize,
  required double width,
  double lineHeight = 1.25,
  String align = 'justify',
  double firstLineIndent = 0,
  double hangingIndent = 0,
}) {
  final _Prepared p = _Prepared(text, fm);
  final double leading = math.max(0, (lineHeight - 1) * fontSize);
  final double ascent = fm.ascender * fontSize;
  final double descent = fm.descender * fontSize;
  final bool lead = firstLineIndent > 0 || hangingIndent > 0;
  final bool justify = align == 'justify';
  final double availableFirst = width;
  final double availableRest = width - hangingIndent;
  double lineWidthPt(int start, int end, bool first, bool mandatory) =>
      p.lineWidthEm(start, end, mandatory, lead) * fontSize +
      (first ? firstLineIndent : 0);
  double avail(bool first) => first ? availableFirst : availableRest;

  final List<({int position, bool mandatory})> breaks =
      <({int position, bool mandatory})>[
        for (var i = 1; i < p.n; i++)
          if (p.canBreakBefore(i)) (position: i, mandatory: false),
        (position: p.n, mandatory: true),
      ];

  // greedy（linebreak.js:802-829）
  final List<({int start, int end, double width, bool mandatory})> greedy =
      <({int start, int end, double width, bool mandatory})>[];
  var start = 0;
  ({int end, double width})? last;
  for (final ({int position, bool mandatory}) bk in breaks) {
    final bool first = greedy.isEmpty;
    double current = lineWidthPt(start, bk.position, first, bk.mandatory);
    if (current > avail(first) + _eps && last != null) {
      greedy.add((
        start: start,
        end: last.end,
        width: last.width,
        mandatory: false,
      ));
      start = last.end;
      last = null;
      current = lineWidthPt(start, bk.position, greedy.isEmpty, bk.mandatory);
    }
    if (bk.mandatory || current > avail(greedy.isEmpty) + _eps) {
      greedy.add((
        start: start,
        end: bk.position,
        width: current,
        mandatory: bk.mandatory,
      ));
      start = bk.position;
      last = null;
    } else {
      last = (end: bk.position, width: current);
    }
  }
  if (last != null) {
    greedy.add((
      start: start,
      end: last.end,
      width: last.width,
      mandatory: false,
    ));
  }

  var chosen = greedy;
  // withoutRunt（linebreak.js:790-800）
  if (greedy.length >= 2) {
    final lastLine = greedy.last;
    if (lastLine.end >= p.n && p.cjkRunt(lastLine.start, lastLine.end)) {
      try {
        final alt = _optimizedBreaks(
          p,
          breaks,
          lineWidthPt,
          avail,
          fontSize,
          justify,
          lead,
          greedy,
        );
        final endLine = alt.last;
        if (alt.length == greedy.length &&
            !p.cjkRunt(endLine.start, endLine.end)) {
          chosen = alt;
        }
      } catch (_) {
        // 保持 greedy
      }
    }
  }

  final List<RetainLine> lines = <RetainLine>[];
  var y = 0.0;
  var maxLineWidth = 0.0;
  for (var i = 0; i < chosen.length; i++) {
    final l = chosen[i];
    final bool isLast = i == chosen.length - 1;
    final bool forced = l.mandatory;
    final int e = p.trimmedEnd(l.start, l.end, l.mandatory);
    final bool justified = justify && !isLast && !forced;
    lines.add(
      RetainLine(
        start: l.start,
        end: e,
        width: l.width,
        justified: justified,
        forced: forced,
        top: y,
        baseline: y + ascent,
      ),
    );
    maxLineWidth = math.max(maxLineWidth, l.width);
    y = y + ascent + descent + (isLast ? 0 : leading);
  }
  return RetainLineLayout(
    lines: lines,
    height: y,
    maxLineWidth: maxLineWidth,
    leading: leading,
  );
}

List<({int start, int end, double width, bool mandatory})> _optimizedBreaks(
  _Prepared p,
  List<({int position, bool mandatory})> breaks,
  double Function(int, int, bool, bool) lineWidthPt,
  double Function(bool) avail,
  double size,
  bool justify,
  bool lead,
  List<({int start, int end, double width, bool mandatory})> greedy,
) {
  ({double width, double ratio, bool overfull, double cost}) cost(
    int start,
    int end,
    bool mandatory,
    bool unbreakable,
  ) {
    return p.lineCost(
      availableFirst: avail(true),
      availableRest: avail(false),
      size: size,
      justify: justify,
      lead: lead,
      start: start,
      end: end,
      mandatory: mandatory,
      unbreakable: unbreakable,
    );
  }

  double bound = 0;
  var k = 0;
  for (final g in greedy) {
    while (k < breaks.length && breaks[k].position <= g.start) {
      k += 1;
    }
    final bool unbreakable = !(k < breaks.length && breaks[k].position < g.end);
    bound += cost(g.start, g.end, g.mandatory, unbreakable).cost;
  }
  final List<({int pred, double total, int end, bool mandatory, double width})>
  table = <({int pred, double total, int end, bool mandatory, double width})>[
    (pred: 0, total: 0, end: 0, mandatory: false, width: 0),
  ];
  var active = 0;
  var prevEnd = 0;
  for (final bk in breaks) {
    ({int pred, double total, int end, bool mandatory, double width})? best;
    double? lower;
    for (var index = active; index < table.length; index++) {
      final pred = table[index];
      if (lower != null && pred.total + lower > bound + _Prepared._boundEps)
        continue;
      final line = cost(
        pred.end,
        bk.position,
        bk.mandatory,
        prevEnd == pred.end,
      );
      if (line.overfull && active == index) active += 1;
      final double total = pred.total + line.cost;
      if (line.ratio > 0 && lower == null) lower = line.cost;
      if (total > bound + _Prepared._boundEps) continue;
      if (best == null || best.total >= total) {
        best = (
          pred: index,
          total: total,
          end: bk.position,
          mandatory: bk.mandatory,
          width: line.width,
        );
      }
    }
    if (bk.mandatory) active = table.length;
    if (best != null) table.add(best);
    prevEnd = bk.position;
  }
  var index = table.length - 1;
  if (table[index].end != p.n &&
      breaks.isNotEmpty &&
      table[index].end != breaks.last.position) {
    throw StateError('optimized line breaking: incomplete layout');
  }
  final List<({int start, int end, double width, bool mandatory})> lines =
      <({int start, int end, double width, bool mandatory})>[];
  while (index > 0) {
    final entry = table[index];
    lines.insert(0, (
      start: table[entry.pred].end,
      end: entry.end,
      width: entry.width,
      mandatory: entry.mandatory,
    ));
    index = entry.pred;
  }
  return lines;
}

/// naturalWidth（上游 Linebreak.naturalWidth）：按 mandatory 换行（\u2028）分段，取最大未换行行宽
/// （lineWidthEm 含 CJK–Latin spacing、连续标点压缩、行尾标点半宽删减、kern）。纯文本=整段一行。
double naturalWidthLinesRetain(
  String text,
  RetainFontMetrics fm, {
  double fontSize = 1.0,
}) {
  final _Prepared p = _Prepared(text, fm);
  var best = 0.0;
  var start = 0;
  for (var i = 0; i <= p.n; i++) {
    final bool sep = i == p.n || text[i] == _lineSeparator;
    if (!sep) continue;
    if (i > start) {
      final double w = p.lineWidthEm(start, i, true, false) * fontSize;
      if (w > best) best = w;
    }
    start = i + 1;
  }
  return best;
}
