// retain_linebreak.dart —— 移植 retain-pdf text/linebreak.js 的核心「断行机会 + 禁断 + 贪心首拟合」。
// 依据 G:/OCRPDF/RetainPDF-fit-model-Dart移植清单.md 第 3 节 + 研究窗口验收清单 A1(1)-(7)。
library;

import 'dart:math' as math;

/// 开始标点：不能留在行尾。
const String kBeginPunct = '“‘《〈（『「【〖〔［｛';

/// 结束标点：不能落在行首（U+FF0C 全角逗号，不含 ASCII comma）。
const String kEndPunct = '”’，．。、：；》〉）』」】〗〕］｝？！';

/// 行首禁则（含 ・·：原库 CENTER_ALIGNED，keepTogether 禁止落行首）。
const String kNoLineStart = '”’，．。、：；》〉）』」】〗〕］｝？！・·';

/// 参考词：后面紧跟数字/左括号时不断开（图3.23 / 式(1.22)）。
const String kRefWords = '图表式节章题例第页';

/// 量词：前面是数字时不断开（3章 / 5页）。
const String kCounters = '章节页条款卷期部篇次';

/// 这些连接符两侧是字母数字时不断（10–20 / C—H / kJ/mol）。
const String kJoinOps = '–—/';

bool isCjk(int c) =>
    (c >= 0x3000 && c <= 0x303f) ||
    (c >= 0x3400 && c <= 0x9fff) ||
    (c >= 0xf900 && c <= 0xfaff) ||
    (c >= 0xff00 && c <= 0xffef);

bool _digit(int c) => c >= 0x30 && c <= 0x39;
bool _letter(int c) => (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a);
bool _alnum(int c) => _digit(c) || _letter(c);

/// 可 trim 的空白（含 NBSP、全角空格）：用于行尾 trim。
bool _trimSpace(int c) => c == 0x20 || c == 0x09 || c == 0xa0 || c == 0x3000;

/// 可断的空白：NBSP(U+00A0) 是 glue，不是断点。
bool _breakSpace(int c) => c == 0x20 || c == 0x09 || c == 0x3000;
bool _lowSurrogate(int c) => c >= 0xdc00 && c <= 0xdfff;

/// URL 内部类别：字母=1、数字=2、开括号=3、其他=0（linkBreaks）。
int _linkClass(int c) {
  if (_letter(c)) return 1;
  if (_digit(c)) return 2;
  if (c == 0x28 || c == 0x5b) return 3; // ( [
  return 0;
}

/// 断行机会：返回值 i 表示可在 text[i] 前断（行 = text[..i]，下一行从 i 起）。
List<int> breakOpportunities(String text, {bool cjk = true}) {
  final int n = text.length;
  final out = <int>[];
  if (n <= 1) return out;
  // URL 片段：token 含 "://" 或 "www." 开头 → 类别转换处断、开括号后不断（NBSP 不作 token 边界）。
  final url = List<bool>.filled(n, false);
  var s = 0;
  while (s < n) {
    while (s < n && _breakSpace(text.codeUnitAt(s))) s++;
    var e = s;
    while (e < n && !_breakSpace(text.codeUnitAt(e))) e++;
    if (e > s) {
      final tok = text.substring(s, e);
      if (tok.contains('://') || tok.startsWith('www.')) {
        for (var k = s; k < e; k++) url[k] = true;
      }
    }
    s = e;
  }
  for (var i = 1; i < n; i++) {
    final p = text.codeUnitAt(i - 1);
    final c = text.codeUnitAt(i);
    if (_lowSurrogate(c)) continue; // 不在代理对中间断
    if (p == 0xa0) continue; // NBSP 之后不断（glue 两侧都连）
    if (_breakSpace(p)) {
      if (!_breakSpace(c) && c != 0xa0) out.add(i); // NBSP 前不断（glue）
      continue;
    }
    if (_trimSpace(c)) continue; // 行首不放任何空白（含 NBSP）
    final ps = String.fromCharCode(p);
    final cs = String.fromCharCode(c);
    if (url[i] && url[i - 1]) {
      final pc = _linkClass(p);
      final cc = _linkClass(c);
      if (pc != 3 && pc != cc) out.add(i); // 类别转换处断；开括号后不断
      continue;
    }
    if (kNoLineStart.contains(cs)) continue; // 避头：行首禁则
    if (kBeginPunct.contains(ps)) continue; // 避尾：开始标点不能在行尾
    final prev2 = i >= 2 ? text.codeUnitAt(i - 2) : -1;
    if (kJoinOps.contains(ps) && _alnum(c) && _alnum(prev2))
      continue; // 10–20 / kJ/mol
    if (p == 0x2d && cjk && isCjk(c) && _digit(prev2)) continue; // 1,3-丁二烯
    if (kRefWords.contains(ps) && (_digit(c) || c == 0x28))
      continue; // 图3.23 / 式(1.22)
    if (kCounters.contains(cs) && _digit(p)) continue; // 3章 / 5页
    if (cjk && (isCjk(p) || isCjk(c))) {
      out.add(i); // 中文逐字断
      continue;
    }
    if (p == 0x2d) {
      out.add(i); // 显式连字符后可断
      continue;
    }
    if (p == 0x2f) out.add(i); // 非 alnum-alnum 斜杠后可断
  }
  return out;
}

/// 贪心首拟合折行：每段第一行可用宽为 [firstWidth]（缺省 = width），其余 width；
/// 行尾只 trimRight。单断行单元超宽时不硬切 code unit（提交到第一个断点，交给
/// collision/final-audit 兜底），与原库 greedy 一致。
List<String> wrapLinesRetain(
  String text,
  double Function(String) measure, {
  required double width,
  double? firstWidth,
  bool cjk = true,
}) {
  final lines = <String>[];
  final paras = text.split('\n');
  for (var pi = 0; pi < paras.length; pi++) {
    final raw = paras[pi].replaceAll(RegExp(r'[ \t]+'), ' ').trimRight();
    if (raw.trim().isEmpty) {
      lines.add('');
      continue;
    }
    final body = raw;
    final opps = breakOpportunities(body, cjk: cjk);
    final avail0 = math.max(1.0, firstWidth ?? width);
    final int beforePara = lines.length;
    var start = 0;
    while (start < body.length) {
      while (start < body.length && _breakSpace(body.codeUnitAt(start))) {
        start++;
      }
      if (start >= body.length) break;
      final bool isFirst = lines.length == beforePara;
      final double limit = isFirst ? avail0 : width;
      var bestEnd = -1;
      var bestText = '';
      for (final e in <int>[...opps, body.length]) {
        if (e <= start) continue;
        final cand = body.substring(start, e).trimRight();
        if (cand.isEmpty) continue;
        if (measure(cand) <= limit) {
          bestEnd = e;
          bestText = cand;
        } else {
          break;
        }
      }
      if (bestEnd < 0) {
        // 第一个断点就超宽 → 提交到第一个断点（overfull），不按 code unit 硬切。
        var e = body.length;
        for (final o in opps) {
          if (o > start) {
            e = o;
            break;
          }
        }
        bestEnd = e;
        bestText = body.substring(start, e).trimRight();
      }
      lines.add(bestText);
      start = bestEnd;
      while (start < body.length && _breakSpace(body.codeUnitAt(start))) {
        start++;
      }
    }
  }
  return lines;
}
