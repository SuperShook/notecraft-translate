// 公式保护（PaperBridge 不透明占位 + RetainPDF 校验口径）。
//
// 适用：文字层里出现的数学公式/LaTeX 片段或已存在的占位 token。翻译前把它们换成
// 不透明 {vN}（模型不会改动），译文回来后先 checkTranslation 校验 {vN} 数量/顺序/
// 重复（缺、丢、多都判不合格，交给现有重试/修补），通过再 restore 回原公式。
//
// 为什么要保守：我们的 OCR 目前不识别公式（只出文字块）；对普通散文里随便一个
// "=" 或 "^" 做保护会把整句切碎。因此只认显式 LaTeX 定界符、已 token 化的占位符、
// 带上下标的 x^2 / a_i 这类裸公式片，不做大范围启发式。
library;

/// 一条被保护起来的公式。
class ProtectedFormula {
  const ProtectedFormula({
    required this.text,
    required this.start,
    required this.end,
  });
  final String text;
  final int start;
  final int end;
}

/// 保护后的文本 + 公式表（与 placeholders {vN} 一一对应）。
class FormulaProtectResult {
  const FormulaProtectResult({required this.source, required this.formulas});
  final String source;
  final List<String> formulas;
}

final RegExp _tokenFormula = RegExp(
  r'<f\d+-[0-9a-fA-F]{3}/>|\[\[[^\[\]\n]{1,80}\]\]|@@[A-Za-z]+\d+@@',
);
final RegExp _delimFormula = RegExp(
  r'\$\$[\s\S]{1,400}?\$\$|\\\[[\s\S]{1,300}?\\\]|\\\([\s\S]{1,300}?\\\)|\$[^$\n]{1,200}\$',
);
final RegExp _superscript = RegExp(
  r'\b[A-Za-z][A-Za-z0-9]*\s*[\^_]\s*(?:\{[A-Za-z0-9+\-*/=]+\}|[A-Za-z0-9]+)',
);
final RegExp _cjk = RegExp(r'[\u3400-\u9fff]');

bool _looksLikeDollarMath(String m) {
  final String inner = m.length >= 2 ? m.substring(1, m.length - 1) : '';
  if (inner.trim().isEmpty) return false;
  if (_cjk.hasMatch(inner)) return false; // "$5 美元" 这类货币写法不碰
  // 至少要有一个数学/LaTeX 特征，纯数字金额不碰。
  return RegExp(r'[A-Za-z\\^_=+<>]').hasMatch(inner);
}

List<ProtectedFormula> findFormulas(String text) {
  if (text.isEmpty) return const <ProtectedFormula>[];
  final List<ProtectedFormula> spans = <ProtectedFormula>[];
  void collect(RegExp re, {bool Function(Match)? accept}) {
    for (final Match m in re.allMatches(text)) {
      if (m.start < 0 || m.end <= m.start) continue;
      if (accept != null && !accept(m)) continue;
      spans.add(ProtectedFormula(text: m[0]!, start: m.start, end: m.end));
    }
  }

  collect(_tokenFormula);
  collect(_delimFormula, accept: (Match m) => _looksLikeDollarMath(m[0]!));
  collect(_superscript);
  if (spans.isEmpty) return const <ProtectedFormula>[];
  // 去掉相交/嵌套（保留更早更长的那个；公式 token 里包含 $…$ 时先取 token）。
  spans.sort((ProtectedFormula a, ProtectedFormula b) {
    final int c = a.start.compareTo(b.start);
    return c != 0 ? c : b.end.compareTo(a.end);
  });
  final List<ProtectedFormula> out = <ProtectedFormula>[];
  int lastEnd = -1;
  for (final ProtectedFormula s in spans) {
    if (s.start < lastEnd) continue;
    out.add(s);
    lastEnd = s.end;
  }
  return out;
}

/// 把公式换成 {v0}、{v1}…（顺序即出现顺序）。
FormulaProtectResult protectFormulas(String text) {
  final List<ProtectedFormula> spans = findFormulas(text);
  if (spans.isEmpty)
    return FormulaProtectResult(source: text, formulas: const <String>[]);
  final StringBuffer b = StringBuffer();
  final List<String> formulas = <String>[];
  int pos = 0;
  for (final ProtectedFormula s in spans) {
    b.write(text.substring(pos, s.start));
    b.write('{v' + formulas.length.toString() + '}');
    formulas.add(s.text);
    pos = s.end;
  }
  b.write(text.substring(pos));
  return FormulaProtectResult(source: b.toString(), formulas: formulas);
}

/// 把译文里的 {vN}（也认 { vN }）还原成原公式；越界/缺失的原样保留（校验已拦）。
String restoreFormulas(String translated, List<String> formulas) {
  if (formulas.isEmpty) return translated;
  return translated.replaceAllMapped(RegExp(r'\{\s*v\s*(\d+)\s*\}'), (Match m) {
    final int n = int.parse(m[1]!);
    if (n < 0 || n >= formulas.length) return m[0]!;
    return formulas[n];
  });
}
