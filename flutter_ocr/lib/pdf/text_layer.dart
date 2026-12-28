// 隐形文字层写入：**一段连续文字一个 text object**（不是逐字一个），**字号按行取**。
//
// 字体是合成的最小 TrueType（见 ttf_builder.dart），轮廓宽度匹配 advance、高度一 em
// ——轮廓留空的字形会被 PDFium 整个丢弃、导致 count_chars()=0，这是硬要求。文字
// 渲染模式设为 INVISIBLE(3)，所以视觉零变化。
//
// 为什么不再逐字建对象：pdfium 的 FPDFPage_GenerateContent 会把每个 text object
// 序列化成一个独立的 BT...ET 块。逐字建对象时，一页 120 个字就是 120 个 BT 块，
// 阅读器按对象算高亮矩形，于是选中框是一个个大小不一的小方块、带缝隙。
// 现在一个 span（OCR 的一行连续文字）就是一个对象：一页的对象数从「字数」降到
// 「行数」（book3 全书 372850 -> 13251，98.6% 的行只有一个 BT/ET 块）。
//
// 为什么字号按行取（而不是整页统一）：业界（OCRmyPDF renderer.py:455-485、
// Tesseract pdfrenderer.cpp）都是逐行算 Tf。整页统一字号的代价落在混合字号页上：
// 标题行只能靠横向缩放去凑自己的宽度，27pt 的标题排在一页 11.88pt 的正文里要横向
// 拉 2.27 倍，字形明显变形（而且 Tm 里出现 a=2.27 / d=1 这种不成比例的矩阵）。
// 改成每行用自己的行高之后，横向缩放退化成该行自身的排版系数 k（通常 ≈1），
// 见 [buildTextRuns] 与 [lineFontSizePt]。
//
// 两个已定的取舍（本文件两轮改造的实测结论，不要重复试）：
//   * **不做按脚本切段**（CJK 一段、拉丁一段）：buildTextRuns(splitByScript: true)
//     实测不改变任何落点、也不改变提取结果，只把对象数从 13251 涨到 32747。
//     切段没有收益只有代价，因此默认关闭、一行一个对象。
//   * **文本提取的基准是「与本页 OCR 源文本一致」**，不再是「与逐字改造前相同」：
//     旧的逐字版会丢字（book3 少 1346 字）并插入合成空格（多 5912 个空格）；
//     新版的内容字符数与 OCR 源完全相等、空白 24473。要求「与旧版逐字相同」等于
//     要求保留这个缺陷，所以该基准已被取代（断言见 test/pdf/text_layer_stamp_test
//     .dart 与 text_layer_runs_test.dart）。
//
// 坐标不在这里推：直接吃 layout.dart 的 displayToUserMatrix + layoutSpan。

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

// ttf_builder 里也有一个 isCjkCodePoint（只判「补字用 1000 还是 500 的 advance」，
// 不含 EAW 宽字符），与 layout.dart 里做清洗/分段用的那个不是同一个口径。分段必须
// 用 layout.dart 的那个，所以这里把 ttf_builder 的同名符号藏起来，避免歧义。
import 'layout.dart';
import 'pdfium_ffi.dart';
import 'ttf_builder.dart' hide isCjkCodePoint;

/// FPDF_FONT_TRUETYPE（fpdf_edit.h）。FPDF_FONT_TYPE1=1, FPDF_FONT_TRUETYPE=2。
const int kPdfiumFontTrueType = 2;

/// FPDF_TEXTRENDERMODE_INVISIBLE 的数值（PDF 的 Tr 3）；绑定里是枚举，
/// 调用处直接用 pdfium.FPDF_TEXTRENDERMODE_INVISIBLE。
const int kTextRenderModeInvisible = 3;

/// 判定"这页已经有文字层"的字符数阈值（幂等跳过）。
const int kExistingTextThreshold = 25;

/// FPDF_FONT_TRUETYPE_CID = (font_type=FPDF_FONT_TRUETYPE, cid=1)。
///
/// 返回 nullptr 表示 pdfium 拒绝这份字体数据。
pdfium.FPDF_FONT loadCidTrueTypeFont(
  PdfiumFfi pdfium,
  pdfium.FPDF_DOCUMENT document,
  Uint8List fontBytes,
) {
  final data = calloc<Uint8>(fontBytes.isEmpty ? 1 : fontBytes.length);
  try {
    if (fontBytes.isNotEmpty) {
      data.asTypedList(fontBytes.length).setAll(0, fontBytes);
    }
    // FPDFText_LoadFont 会拷贝 font data，所以调用后立刻释放是安全的。
    return pdfium.api.FPDFText_LoadFont(
      document,
      data,
      fontBytes.length,
      kPdfiumFontTrueType,
      1,
    );
  } finally {
    calloc.free(data);
  }
}

/// 把"显示空间 -> 用户空间"矩阵 [m] 与"平移到 (x, y) 再横向缩放 sx"复合：
/// p' = m ∘ T(x, y) ∘ S(sx, 1)。
///
/// 只动平移与水平缩放（矩阵右乘 translate 再右乘 scale）：
///   a' = a*sx, b' = b*sx, c' = c, d' = d
///   e' = a*x + c*y + e,  f' = b*x + d*y + f
///
/// 缩放只乘 a/b（文字的 x 轴）而不是整体缩放：文字的"字号"由纵向决定，横向只允许
/// 拉伸/压缩来对齐宽度（见 [buildTextRuns]）。
List<double> composeTranslateScale(List<double> m, double x, double y, double sx) {
  return <double>[
    m[0] * sx,
    m[1] * sx,
    m[2],
    m[3],
    m[0] * x + m[2] * y + m[4],
    m[1] * x + m[3] * y + m[5],
  ];
}

/// 把"显示空间 -> 用户空间"矩阵 [m] 与"平移到 (x, y)"复合（= 不缩放的情形）。
List<double> composeTranslate(List<double> m, double x, double y) =>
    composeTranslateScale(m, x, y, 1.0);

/// 一个 text object 要写的全部东西：一段连续文字 + 显示空间里的起点 + 横向缩放。
class TextRun {
  const TextRun({
    required this.text,
    required this.xBu,
    required this.yBu,
    required this.scaleX,
    required this.sizePt,
  });

  /// 直接交给 FPDFText_SetText 的字符串：字符与顺序与 OCR 逐字一致。
  final String text;


  /// 这段文字第一个字的起点（显示空间，y 向上，单位 pt）。
  final double xBu;
  final double yBu;

  /// 矩阵水平缩放（Tm 水平方向相对于纵向的倍数），= 该行的排版系数 k。
  final double scaleX;

  /// 这个对象自己的字号（内容流里的 Tf），= 该行的行高（见 [lineFontSizePt]）。
  final double sizePt;


  @override
  String toString() => 'TextRun("' +
      text +
      '", x_bu=' +
      xBu.toString() +
      ', y_bu=' +
      yBu.toString() +
      ', scale_x=' +
      scaleX.toString() +
      ', size_pt=' +
      sizePt.toString() +
      ')';
}

/// 一行的字号（写进该行 text object 的 Tf）= 这一行的行高。
///
/// 业界（OCRmyPDF renderer.py:455-485、Tesseract pdfrenderer.cpp）都按行算：
///   Tf       = H_line × Ascent ÷ (Ascent + |Descent|)
///   基线偏移 = -|Descent| ÷ (Ascent + |Descent|) × H_line
/// 我们的合成字体沿用源字体度量（静态表是 Ascent = 859 / Descent = -141，正好
/// 1000/1000 em），而 layoutSpan 的契约把 size 直接定义为 bbox 高
/// （kVSizeRatio = 1.0），并把 |Descent|/1000 × size 的基线偏移写进 y_bu：于是
/// 「em 框 = 行高」已经成立，上式退化为 Tf = H_line、基线不用再挪
/// （H_line 就是 placements 的 sizePt）。
///
/// 这里**不取整**：对象内每步前进 = scaleX × width1000(ch)/1000 × Tf，落点的精确
/// 性依赖 Tf 与 layoutSpan 用的 size 完全相等。
double lineFontSizePt(List<GlyphPlacement> line) {
  if (line.isEmpty) return 0;
  final size = line.first.sizePt;
  return size.isFinite && size > 0 ? size : 1.0;
}

/// 一组字号的中位数：只用于报表/日志（对象各自按行取字号，不再有「整页字号」）。
double medianSizePt(List<double> sizes) {
  if (sizes.isEmpty) return 0;
  final sorted = <double>[...sizes]..sort();
  final n = sorted.length;
  final median = n.isOdd
      ? sorted[n ~/ 2]
      : 0.5 * (sorted[n ~/ 2 - 1] + sorted[n ~/ 2]);
  // 报表用值收到 0.001pt，避免把 double 噪声打到日志里。
  return (median * 1000).roundToDouble() / 1000;
}

/// Redistribute horizontal advances within the original run's exact extent.
/// Font vertical metrics, Tf, origin, baseline and the stretch fallback are
/// inherited from the baseline layout, never inferred from parser bbox/size.
TextRun reflowTextRun(
  TextRun baseline, {
  required GlyphMeter baselineMeter,
  required GlyphMeter advanceMeter,
}) {
  var oldWidth = 0, newWidth = 0;
  for (final cp in baseline.text.runes) {
    final ch = String.fromCharCode(cp);
    oldWidth += baselineMeter.width1000(ch);
    newWidth += advanceMeter.width1000(ch);
  }
  if (oldWidth <= 0 || newWidth <= 0) return baseline;
  return TextRun(
    text: baseline.text,
    xBu: baseline.xBu,
    yBu: baseline.yBu,
    scaleX: baseline.scaleX * oldWidth / newWidth,
    sizePt: baseline.sizePt,
  );
}

/// A reusable advance profile and its document-owned native font handle.
typedef SpanFont = ({pdfium.FPDF_FONT font, FontMetrics metrics});

/// Occurrence CIDs can share a glyph while retaining independent Unicode.
class PositionedSpanFont {
  PositionedSpanFont({
    required this.font,
    required this.charCodes,
    this.spacingMetrics,
    this.originPx,
    this.pitchPx,
  });
  final pdfium.FPDF_FONT font;
  final List<int> charCodes;
  final FontMetrics? spacingMetrics;
  final double? originPx, pitchPx;
}

/// 把一行（一个 span）的逐字位置合并成 text object：连续同类脚本的字合成一段。
///
/// 默认**一行（一个 span）一个对象**：这样一行只产生一个 BT/ET 块，选中框整行连成
/// 一片，对象数也从「字数」降到「行数」（book3 全书 372850 → 13251，98.6% 的行只有
/// 一个对象）。
///
/// [splitByScript] 可选按脚本再切段：CJK（含全角标点）一段、非 CJK（拉丁字母/数字/
/// 半角标点）一段，空格跟着前一段走（段首空格跟着后一段）。**实测这不改变任何
/// 落点、也不改变文本提取结果**（同一个 span 内各段的 scaleX 恒等，而且全角/比例
/// 宽度本来就由字体的 hmtx 逐字决定），只会把行拆成 2-3 个对象（book3 全书从
/// 13251 涨到 32747）。切段只有代价没有收益，所以默认一直关着；参数保留给
/// 「想要每段独立对象」的调用方。
///
/// 字号 [TextRun.sizePt] 按行取 = 该行行高（见 [lineFontSizePt]），横向缩放
/// [TextRun.scaleX] 就是 layoutSpan 用过的系数 k（见 [_spanLayoutScale]）：
///   对象内每步前进 = k × width1000(ch)/1000 × 行字号 = 逐字布局里的那一步前进
/// 于是**每个字的落点与逐字布局逐字相等**，变的只是「谁一次写多少个字」。
/// 这里不需要假设「合成字体每字前进固定」——合成字体的 hmtx 逐字沿用源字体的
/// advance（见 ttf_builder.dart），全角/比例宽度由字体本身决定。
///
/// 一个 span 的所有段共用同一个字号与同一个 scaleX（宽度按字宽等比例分配），
/// 因此分段不改变任何落点：段与段的框首尾相接、没有缝隙。
List<TextRun> buildTextRuns({
  required List<GlyphPlacement> placements,
  required GlyphMeter meter,
  bool splitByScript = false,
}) {
  if (placements.isEmpty) return const <TextRun>[];

  // layoutSpan 给的是逐字落点，行自身的字号与横向系数要反推出来：
  //   size = placements[0].sizePt（同一 span 内恒定）
  //   k    = (末字 x - 首字 x) / 前 n-1 个字的自然宽度（同一 span 内恒定）
  final sizePt = lineFontSizePt(placements);
  final k = _spanLayoutScale(placements, meter, placements.first.sizePt);
  // 基线就是 layoutSpan 算出来的那条：字号按行取，纵向不再需要补偿。
  final yBu = placements.first.yBu;

  final runs = <TextRun>[];
  var start = 0;
  bool? cjk;
  if (!splitByScript) {
    runs.add(_runOf(placements, 0, placements.length - 1, sizePt, k, yBu));
    return runs;
  }
  for (var i = 0; i < placements.length; i++) {
    final ch = placements[i].ch;
    if (ch == ' ') continue; // 空格归前一段（段首空格归后一段）
    final isCjk = isCjkCodePoint(ch.runes.first);
    if (cjk == null) {
      cjk = isCjk;
      continue;
    }
    if (isCjk == cjk) continue;
    runs.add(_runOf(placements, start, i - 1, sizePt, k, yBu));
    start = i;
    cjk = isCjk;
  }
  runs.add(_runOf(placements, start, placements.length - 1, sizePt, k, yBu));
  return runs;
}

/// 下标区间 [i0, i1] 合成一个 text object。
TextRun _runOf(
  List<GlyphPlacement> placements,
  int i0,
  int i1,
  double sizePt,
  double k,
  double yBu,
) {
  final buf = StringBuffer();
  for (var i = i0; i <= i1; i++) {
    buf.write(placements[i].ch);
  }
  // 逐字布局的横向系数：段内每步前进 = k × width1000(ch)/1000 × 行字号，与
  // layoutSpan 里那一步相同，所以不必再按 target/natural 重新分配（二者恒等）。
  var scaleX = k;
  if (!scaleX.isFinite || scaleX <= 0) scaleX = 1.0;
  return TextRun(
    text: buf.toString(),
    xBu: placements[i0].xBu,
    yBu: yBu,
    scaleX: scaleX,
    sizePt: sizePt,
    // 照抄 Python 原版 _content_stream：每个字一个绝对位置。
    // 只在 placements 的 x 非均匀（即 layoutSpan 用了 rec 逐字框）时启用；
    // 均匀时留 null，历史行为逐字节不变。
  );
}

/// 从逐字落点反推 layoutSpan 用过的横向系数 k（含它 >maxStretchRatio 时退回 1.0
/// 的分支——这里看到的就是最终生效值）。
///
/// 单字行反推不出来，按 1.0 处理：一个字的落点本来就不受 k 影响。
double _spanLayoutScale(
  List<GlyphPlacement> placements,
  GlyphMeter meter,
  double lineSize,
) {
  if (placements.length < 2 || lineSize <= 0) return 1.0;
  var natural = 0.0;
  for (var i = 0; i < placements.length - 1; i++) {
    natural += meter.width1000(placements[i].ch) * lineSize / 1000.0;
  }
  if (natural <= 0) return 1.0;
  final k = (placements.last.xBu - placements.first.xBu) / natural;
  if (!k.isFinite || k <= 0) return 1.0;
  return k;
}

/// 一页的写入结果。
class PageStampResult {
  const PageStampResult({
    required this.pageIndex,
    required this.written,
    required this.skippedChars,
    required this.existingChars,
    required this.alreadyStamped,
    required this.warnings,
    this.medianFontSizePt = 0,
  });

  final int pageIndex;

  /// 实际写入的 text object 数：一段连续文字一个对象（不再是逐字一个）。
  final int written;

  /// 因字体/映射失败没写进去的字符数。
  final int skippedChars;

  /// 这页各 text object 字号的中位数（pt），只用于报表/日志：对象各自用自己那一
  /// 行的行高（见 [lineFontSizePt]），页内不再有统一字号。跳过/未写入的页为 0。
  final double medianFontSizePt;

  /// 写入前这页已有的字符数（FPDFText_CountChars）。
  final int existingChars;

  /// 因为已有文字层而整页跳过。
  final bool alreadyStamped;

  final List<String> warnings;

  /// 逐行逐字 x（页面 pt）；null 行 = 均匀铺字。

}

/// 一页的文档真值：/MediaBox 与 /Rotate。
class PageGeometry {
  const PageGeometry(this.mediaBox, this.rotation);

  final List<double> mediaBox;

  /// 已归一成 0/90/180/270。
  final int rotation;
}

/// MediaBox 比较容差（pt）。FPDFPage_GetMediaBox 用 float32 返回，
/// 1416.24 会读成 1416.2399…，所以不能按全等比较。
const double kGeometryTolerancePt = 0.02;

/// FPDFPage_GetRotation 的单位（四分之一圈数 0-3 或度数）统一成 0/90/180/270。
int normalizePageRotation(int raw) {
  if (raw < 0) return -1;
  if (raw <= 3) return raw * 90;
  return raw % 360;
}

double _roundPt(double v) => (v * 1000).roundToDouble() / 1000;

int _wrap360(int v) {
  final m = v % 360;
  return m < 0 ? m + 360 : m;
}

/// 读页面对象自身的 /Rotate 与 /MediaBox，读不到才回退 spans.json 的声明。
///
/// 与 Python 参考实现 _rotation() / _media_box() 同序：文档优先，spans.json 兜底。
/// 两者不一致时加 warning，并按**文档真值**返回（页面 /Rotate 才是屏幕顺序的唯一
/// 依据，spans.json 的 rotation 只是 OCR 侧的声明）。
///
/// 返回 null 表示文档与 spans.json 都拿不到合法 MediaBox。
PageGeometry? resolvePageGeometry({
  required pdfium.PDFium api,
  required pdfium.FPDF_PAGE page,
  required Map<String, dynamic> pageSpans,
  required int pageIndex,
  required List<String> warnings,
}) {
  final declaredBox = _asDoubleList(pageSpans['media_box']);
  final declaredRotation = (pageSpans['rotation'] as num?)?.toInt() ?? 0;

  final left = calloc<Float>();
  final bottom = calloc<Float>();
  final right = calloc<Float>();
  final top = calloc<Float>();
  List<double>? docBox;
  try {
    if (api.FPDFPage_GetMediaBox(page, left, bottom, right, top) != 0) {
      // FPDFPage_GetMediaBox 是 FPDF_FLOAT（float32）：1416.24 会读成
      // 1416.239990234375。PDF 的 MediaBox 精度不会比 0.001pt 更细，四舍五入
      // 到 3 位小数即可干净还原，避免 float32 噪声污染 Tm 坐标。
      docBox = <double>[
        _roundPt(left.value),
        _roundPt(bottom.value),
        _roundPt(right.value),
        _roundPt(top.value),
      ];
    }
  } finally {
    calloc.free(left);
    calloc.free(bottom);
    calloc.free(right);
    calloc.free(top);
  }

  final rawRotation = api.FPDFPage_GetRotation(page);
  final docRotation = normalizePageRotation(rawRotation);

  final mediaBox = docBox != null && docBox[2] > docBox[0] && docBox[3] > docBox[1]
      ? docBox
      : declaredBox;
  if (mediaBox.length < 4) {
    warnings.add('page ' + pageIndex.toString() + ': 文档与 spans.json 都没有合法 MediaBox');
    return null;
  }
  if (docBox == null) {
    warnings.add('page ' +
        pageIndex.toString() +
        ': FPDFPage_GetMediaBox 失败(' +
        rawRotation.toString() +
        ')，回退 spans.json media_box=' +
        declaredBox.toString());
  } else if (declaredBox.length >= 4 &&
      ((docBox[0] - declaredBox[0]).abs() > kGeometryTolerancePt ||
          (docBox[1] - declaredBox[1]).abs() > kGeometryTolerancePt ||
          (docBox[2] - declaredBox[2]).abs() > kGeometryTolerancePt ||
          (docBox[3] - declaredBox[3]).abs() > kGeometryTolerancePt)) {
    warnings.add('page ' +
        pageIndex.toString() +
        ': 文档 /MediaBox=' +
        docBox.toString() +
        ' 与 spans.json media_box=' +
        declaredBox.toString() +
        ' 不一致，按文档真值排版');
  }

  int rotation;
  if (docRotation >= 0) {
    rotation = docRotation;
    if (_wrap360(declaredRotation) != docRotation) {
      warnings.add('page ' +
          pageIndex.toString() +
          ': 文档 /Rotate=' +
          docRotation.toString() +
          ' 与 spans.json rotation=' +
          declaredRotation.toString() +
          ' 不一致，按文档真值 /Rotate=' +
          docRotation.toString() +
          ' 排版');
    }
  } else {
    rotation = _wrap360(declaredRotation);
    warnings.add('page ' +
        pageIndex.toString() +
        ': FPDFPage_GetRotation 返回 ' +
        rawRotation.toString() +
        '，回退 spans.json rotation=' +
        declaredRotation.toString());
  }
  return PageGeometry(mediaBox, rotation);
}

/// 只读探测：这页已有的字符数（FPDFText_CountChars）。返回 -1 表示页面打不开。
///
/// 幂等判定必须先于造字体：countExistingChars 只读，不会往文档里挂任何对象。
int countExistingChars(
    PdfiumFfi pdfium, pdfium.FPDF_DOCUMENT document, int pageIndex) {
  final api = pdfium.api;
  final page = api.FPDF_LoadPage(document, pageIndex);
  if (page == nullptr) return -1;
  try {
    final textPage = api.FPDFText_LoadPage(page);
    if (textPage == nullptr) return 0;
    try {
      final n = api.FPDFText_CountChars(textPage);
      return n < 0 ? 0 : n;
    } finally {
      pdfium.closeTextPage(textPage);
    }
  } finally {
    api.FPDF_ClosePage(page);
  }
}

/// 删掉这一页的文字对象，返回删除个数。
///
/// 只删 TEXT（类型 1）：图片、矢量、注释、表单都留在原位。倒序删除，因为
/// FPDFPage_RemoveObject 之后后面的索引会往前挪。
int _removeTextObjects(
  pdfium.PDFium api,
  pdfium.FPDF_PAGE page,
  int pageIndex,
  List<String> warnings,
) {
  final count = api.FPDFPage_CountObjects(page);
  var removed = 0;
  for (var i = count - 1; i >= 0; i--) {
    final obj = api.FPDFPage_GetObject(page, i);
    if (obj == nullptr) continue;
    if (api.FPDFPageObj_GetType(obj) != 1) continue;
    if (api.FPDFPage_RemoveObject(page, obj) == 0) {
      warnings.add('page ' +
          pageIndex.toString() +
          ': 第 ' +
          i.toString() +
          ' 个文字对象移除失败，保留原样');
      continue;
    }
    // RemoveObject 只把它从页上摘下来，对象本身仍要自己销毁。
    api.FPDFPageObj_Destroy(obj);
    removed++;
  }
  return removed;
}

/// 把一个页记录（spans.json 里的一项）的隐形文字写进 [document]。
PageStampResult stampPageSpans({
  required PdfiumFfi pdfium,
  required pdfium.FPDF_DOCUMENT document,
  required pdfium.FPDF_FONT font,
  required Map<String, dynamic> pageSpans,
  required FontMetrics metrics,
  Map<String, SpanFont> spacingFonts = const {},
  Map<Map<String, dynamic>, PositionedSpanFont> positionedFonts = const {},
  int existingTextThreshold = kExistingTextThreshold,
  bool replaceExistingText = true,
}) {
  final api = pdfium.api;
  final warnings = <String>[];
  final pageIndex = (pageSpans['page_index'] as num?)?.toInt() ?? 0;

  final page = api.FPDF_LoadPage(document, pageIndex);
  if (page == nullptr) {
    warnings.add('page ' + pageIndex.toString() + ': FPDF_LoadPage 返回 NULL');
    return PageStampResult(
      pageIndex: pageIndex,
      written: 0,
      skippedChars: 0,
      existingChars: 0,
      alreadyStamped: false,
      warnings: warnings,
    );
  }

  try {
    // 幂等：这页已经有足够多的字符就整页跳过。
    var existingChars = 0;
    final probe = api.FPDFText_LoadPage(page);
    if (probe != nullptr) {
      existingChars = api.FPDFText_CountChars(probe);
      if (existingChars < 0) existingChars = 0;
      pdfium.closeTextPage(probe);
    }
    // 这页已经有文字时先删掉再写，而不是叠加：叠加会让同一页越跑越多对象和
    // 字体；整页跳过又会让「上次只写了几个字」的短页永远补不上。
    // 逐页删、逐页写，任何一页失败只影响这一页，不会先把整本删空。
    // 显式传 replaceExistingText=false 才保留旧行为（超过阈值就跳过）。
    if (existingChars > 0 && replaceExistingText) {
      final removed = _removeTextObjects(api, page, pageIndex, warnings);
      if (removed > 0) {
        warnings.add('page ' +
            pageIndex.toString() +
            ': 删除 ' +
            removed.toString() +
            ' 个已有文字对象后重写（原有 ' +
            existingChars.toString() +
            ' 个字符）');
      }
    } else if (existingChars > existingTextThreshold) {
      return PageStampResult(
        pageIndex: pageIndex,
        written: 0,
        skippedChars: 0,
        existingChars: existingChars,
        alreadyStamped: true,
        warnings: warnings,
      );
    }

    // 排版尺寸以文档真值为准：/Rotate 与 /MediaBox 先读页面对象，
    // spans.json 的 rotation/media_box 只是声明，读不到文档时兜底。
    final geometry = resolvePageGeometry(
      api: api,
      page: page,
      pageSpans: pageSpans,
      pageIndex: pageIndex,
      warnings: warnings,
    );
    if (geometry == null) {
      return PageStampResult(
        pageIndex: pageIndex,
        written: 0,
        skippedChars: 0,
        existingChars: existingChars,
        alreadyStamped: false,
        warnings: warnings,
      );
    }
    final mediaBox = geometry.mediaBox;
    final rotation = geometry.rotation;

    final DisplaySize displaySize;
    try {
      displaySize = expectedDisplaySize(rotation, mediaBox);
    } on ArgumentError catch (e) {
      warnings.add('page ' + pageIndex.toString() + ' skipped: ' + e.toString());
      return PageStampResult(
        pageIndex: pageIndex,
        written: 0,
        skippedChars: 0,
        existingChars: existingChars,
        alreadyStamped: false,
        warnings: warnings,
      );
    }
    final declaredDisplay = pageSpans['display'];
    if (declaredDisplay is Map &&
        declaredDisplay['width_pt'] is num &&
        declaredDisplay['height_pt'] is num) {
      final dw = (declaredDisplay['width_pt'] as num).toDouble();
      final dh = (declaredDisplay['height_pt'] as num).toDouble();
      if ((dw - displaySize.widthPt).abs() > 0.5 ||
          (dh - displaySize.heightPt).abs() > 0.5) {
        warnings.add('page ' +
            pageIndex.toString() +
            ': 声明的 display ' +
            dw.toStringAsFixed(2) +
            'x' +
            dh.toStringAsFixed(2) +
            ' != 文档推导 ' +
            displaySize.widthPt.toStringAsFixed(2) +
            'x' +
            displaySize.heightPt.toStringAsFixed(2) +
            '，按文档推导值排版');
      }
    }
    final displayHeightPt = displaySize.heightPt;
    final source = pageSpans['source'];
    final dpi = source is Map ? _asDouble(source['dpi']) : 72.0;
    if (dpi <= 0) {
      warnings.add('page ' + pageIndex.toString() + ': dpi 不合法');
      return PageStampResult(
        pageIndex: pageIndex,
        written: 0,
        skippedChars: 0,
        existingChars: existingChars,
        alreadyStamped: false,
        warnings: warnings,
      );
    }

    final userMatrix = displayToUserMatrix(rotation, mediaBox);
    final rawSpans = pageSpans['spans'];
    final spanList =
        rawSpans is List ? rawSpans.whereType<Map<String, dynamic>>() : const <Map<String, dynamic>>[];

    // 逐行排版、逐行定字号（Tf = 该行行高）：整页统一字号会让混合字号页上的标题
    // 行被横向拉伸（27pt 标题排在一页 11.88pt 正文里要拉 2.27 倍）。行业做法也是
    // 按行（OCRmyPDF renderer.py:455-485、Tesseract pdfrenderer.cpp）。
    var written = 0;
    var skippedChars = 0;
    final sizes = <double>[];
    for (final span in spanList) {
      final placements = layoutSpan(
        span,
        dpi: dpi,
        displayHeightPt: displayHeightPt,
        meter: metrics,
      );
      if (placements.isEmpty) {
        skippedChars++;
        continue;
      }
      sizes.add(lineFontSizePt(placements));
      final runs = buildTextRuns(placements: placements, meter: metrics);
      final eligible = placements.every((p) =>
          p.ch.runes.every((cp) => cp >= 32 && cp <= 126));
      final spacingFont = eligible ? spacingFonts[span['text_layer_spacing']] : null;
      final positioned = positionedFonts[span];
      for (final baseline in runs) {
        final spacingMetrics =
            positioned?.spacingMetrics ?? spacingFont?.metrics;
        var run = spacingMetrics == null ? baseline : reflowTextRun(
          baseline, baselineMeter: metrics, advanceMeter: spacingMetrics,
        );
        if (positioned?.originPx != null && positioned?.pitchPx != null) {
          run = TextRun(
            text: baseline.text,
            xBu: pxToPt(positioned!.originPx!, dpi),
            yBu: baseline.yBu,
            sizePt: baseline.sizePt,
            scaleX: pxToPt(positioned.pitchPx!, dpi) / baseline.sizePt,
          );
        }
        if (!_stampRun(
          api: api,
          page: page,
          document: document,
          font: positioned?.font ?? spacingFont?.font ?? font,
          run: run,
          charCodes: positioned?.charCodes,
          userMatrix: userMatrix,
          engine: pdfium,
        )) {
          skippedChars += run.text.length;
        } else {
          written++;
        }
      }
    }

    if (api.FPDFPage_GenerateContent(page) == 0) {
      warnings.add('page ' + pageIndex.toString() + ': FPDFPage_GenerateContent 失败');
    }

    return PageStampResult(
      pageIndex: pageIndex,
      written: written,
      skippedChars: skippedChars,
      existingChars: existingChars,
      alreadyStamped: false,
      warnings: warnings,
      medianFontSizePt: medianSizePt(sizes),
    );
  } finally {
    api.FPDF_ClosePage(page);
  }
}

/// 写一个 text object：整段文字一次性 SetText，字号 = 该行行高 + 该行横向系数。
bool _stampRun({
  required pdfium.PDFium api,
  required pdfium.FPDF_PAGE page,
  required pdfium.FPDF_DOCUMENT document,
  required pdfium.FPDF_FONT font,
  required TextRun run,
  required List<double> userMatrix,
  List<int>? charCodes,
  PdfiumFfi? engine,
}) {
  // 逐字定位已实测证伪：FPDFText_SetPositions 能让位置精确，但 pdfium 会把
  // 每个字符当成独立的 text run，阅读器读出「一个字一行」（实测 40 行 -> 1459 行），
  // 违反「一行必须是一个可整行拖选的文字对象」这条硬约束。故保持整行一个对象。
  final obj = api.FPDFPageObj_CreateTextObj(document, font, run.sizePt);
  if (obj == nullptr) return false;

  var ok = false;
  try {
    if (charCodes == null) {
      if (!_setText(api, obj, run.text)) return false;
    } else {
      final codes = calloc<Uint32>(charCodes.length);
      try {
        codes.asTypedList(charCodes.length).setAll(0, charCodes);
        if (api.FPDFText_SetCharcodes(obj, codes, charCodes.length) == 0)
          return false;
      } finally {
        calloc.free(codes);
      }
    }
    final m =
        composeTranslateScale(userMatrix, run.xBu, run.yBu, run.scaleX);
    if (!_setMatrix(api, obj, m)) return false;
    api.FPDFTextObj_SetTextRenderMode(
        obj, pdfium.FPDF_TEXT_RENDERMODE.FPDF_TEXTRENDERMODE_INVISIBLE);
    if (api.FPDFPage_InsertObject(page, obj) == 0) return false;
    // InsertObject 成功后所有权转给 page，不能再 destroy。
    ok = true;
    return true;
  } finally {
    if (!ok) api.FPDFPageObj_Destroy(obj);
  }
}

/// FPDFText_SetText：UTF-16LE + 结尾 NUL。
bool _setText(pdfium.PDFium api, pdfium.FPDF_PAGEOBJECT obj, String text) {
  final units = text.codeUnits; // Dart String 本身就是 UTF-16 码元
  final buf = calloc<UnsignedShort>(units.length + 1);
  try {
    for (var i = 0; i < units.length; i++) {
      buf[i] = units[i];
    }
    buf[units.length] = 0;
    return api.FPDFText_SetText(obj, buf) != 0;
  } finally {
    calloc.free(buf);
  }
}

bool _setMatrix(
  pdfium.PDFium api,
  pdfium.FPDF_PAGEOBJECT obj,
  List<double> m,
) {
  final mx = calloc<pdfium.FS_MATRIX>();
  try {
    mx.ref
      ..a = m[0]
      ..b = m[1]
      ..c = m[2]
      ..d = m[3]
      ..e = m[4]
      ..f = m[5];
    return api.FPDFPageObj_SetMatrix(obj, mx) != 0;
  } finally {
    calloc.free(mx);
  }
}

double _asDouble(Object? v) => v is num ? v.toDouble() : 0.0;

List<double> _asDoubleList(Object? v) {
  if (v is List && v.length >= 4) {
    return <double>[
      _asDouble(v[0]),
      _asDouble(v[1]),
      _asDouble(v[2]),
      _asDouble(v[3]),
    ];
  }
  return const <double>[];
}
