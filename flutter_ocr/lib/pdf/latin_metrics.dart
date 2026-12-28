// pdf/latin_metrics.dart
// 拉丁标准字体（Helvetica）的字符宽度，单位 1/1000 em。
//
// 为什么需要：中文字体（simhei 等）把拉丁字母一律按 0.5 em 排（等宽），
// 于是 i / l 这类窄字母周围空一大块，渲染出来是「checkpoi nt」「moni tors」。
// 参考实现 PDFMathTranslate 的做法是**拉丁字符用 PDF 内置的 Times-Roman、
// 非拉丁用嵌入的 Noto**，按字符类型拆 run，各自用自己的度量推进。
//
// 这张表是从 pdfium 的 FPDFFont_GetGlyphWidth(FPDFText_LoadStandardFont(doc,"Helvetica"))
// 逐码位读出来的（Helvetica 的 Type1 glyph index 就等于 ASCII 码），
// 数据本身是 Adobe Core 14 的公开 AFM 度量。
//
// 只覆盖 ASCII 32-126；其余字符一律走非拉丁字体。
library;

/// Helvetica 在 ASCII 32..126 的 advance（1/1000 em）。
const List<int> kHelveticaWidthsAscii = <int>[
  278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333,
  278, 278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278,
  584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278,
  500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944,
  667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556,
  278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500,
  278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584,
];

/// 码位属于「拉丁标准字体能排」的集合（ASCII 可打印字符）。
bool isLatinStdCodePoint(int cp) => cp >= 32 && cp <= 126;

/// 该码位在 Helvetica 里的 advance（1/1000 em）。超出范围返回 [fallback]。
int helveticaAdvance1000(int cp, {int fallback = 500}) {
  if (cp < 32 || cp > 126) return fallback;
  return kHelveticaWidthsAscii[cp - 32];
}

/// 一段文本在 Helvetica 里的宽度（pt）。
double helveticaWidthPt(String text, double fontSize) {
  var w = 0;
  for (final cp in text.runes) {
    w += helveticaAdvance1000(cp);
  }
  return w * fontSize / 1000.0;
}
