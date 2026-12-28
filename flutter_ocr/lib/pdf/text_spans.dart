// 从 PDF 文字层逐字取坐标，聚成行级 span（供 extractToc / planTocLinks 使用）。
//
// 存在的理由：目录识别（extractToc）原本只吃 OCR 产的 spans。已经带文字层的书
// （出版社 PDF、我们自己注入过隐形文字层的 PDF）没必要再 OCR 一遍——465 页约
// 31 分钟，而文字层取坐标是秒级。
//
// 口径必须与 OCR spans 一致（这是本文件唯一容易写错的地方）：
//   * 坐标单位：像素 = 点 * dpi / 72（与 render.dart 的 ceil 尺寸同一套等比关系，
//     但 span 是浮点，不做 ceil）。
//   * 原点：左上、y 向下。PDF 用户空间是左下、y 向上，所以要翻
//     y_down = pageHeight - y_up。
//   * /Rotate：FPDF_RenderPageBitmap 渲染时会按四分之一圈顺时针转，文字层坐标
//     却始终在**未旋转**的用户空间里，所以这里必须自己按 quarters 把点搬到显示
//     方向（与 render.dart 用同一个 quarters 口径），否则旋转页的 span 会整体
//     错位 90 度。
//   * 空白字符丢掉、标点保留：目录条目判定（V1 的右侧页码、V2 的尾随数字、页码
//     映射的页码候选）全都依赖标点与数字，丢掉标点会让整条链失效。
//
// 聚合规则参考 toc_parser.dart 的 mergeLineSpans（按 y 中心聚类、行内按 x 排序），
// 但**不改那个函数**——它吃的是 OCR span 列表，是 golden 钉住的既有契约。这里多
// 做一件事：行内按水平空隙再切段（OCR 的 det 也是按空隙切框的），否则「页眉 +
// 页脚页码」这种远离标题的块会被粘成一个 span，buildPageMapFromSpans 就拿不到
// 纯数字的页码候选，整本页码映射会退化成一条偏移。
import 'dart:ffi';
import 'dart:convert' show latin1;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import 'native_font_size.dart';
import 'pdfium_ffi.dart';
import 'pdfium_gate.dart';

/// spans 的像素口径默认值：与产品链（book3_e2e / pipe）一致。
const double kTextSpanDpi = 200.0;

/// 词间空格阈值：相邻字符水平空隙超过「字高 × 该系数」就补一个空格。
///
/// 0.28 是排版常识值（西文词间空格 0.25-0.33 em，中文连排接近 0）。
/// 参考实现（pdfminer）保留空格字符，我们用间距推断代替。
const double kWordSpaceEm = 0.28;

/// 行内切段阈值：相邻字符的水平空隙超过「中位行高 × 该系数」就断成两个 span。
///
/// 0.6 是排版经验值：西文词间空格约 0.25–0.35 em，中文连排几乎为 0，只有
/// 分栏/右对齐页码/页眉页脚之间才会超过 0.6 em。取值越大越接近「整行一个
/// span」，越小越接近 OCR 的逐块切分。
// 行内「大空隙」切段阈值（照 zmt pdfjsBlocks.ts mergeSpansToLines）：
//   gap > max(24pt, 2.5 × line height)
// 两侧对齐的西文行词距可达 1.46em（p19 实测 13.9pt @9.5pt = 1.46em），旧值 1.45em
// 把整行切成「have」「poster-heads—Geography,」「Democracy,」三段，后续各自成块
// 浮出（截图「海报标题——地理，民主，」）。栏缝/表列/多栏由 page gutter 扫（crossGutter）
// 负责，不靠行内词距阈值。
const double kSpanGapRatio = 2.5;

/// zmt 同款绝对下限：24pt（乘 scale 换算 px）。
const double kSpanGapMinPt = 24.0;

/// 行聚类判据：两个字符的竖直范围重叠到「较矮者高度」的多少以上算同一行。
///
/// 用框重叠而不是「全页中位字高 × 容差」：一页里混排 41pt 标题与 9.5pt 页脚
/// 时，中位字高只反映小字，大字行里字形顶边差几个 pt 就会被切成多行。
const double kLineOverlapRatio = 0.5;

/// 「页码分隔符丢失」的判据：行首数字与后面标题之间的空隙超过「中位行高 × 该系数」。
///
/// 只在行首是 1-4 位纯数字时启用，并在 title 侧补一个全角／（见
/// [_looksLikeLostFolioSeparator]）。取 1.0 em：真正的页码分隔位（／、制表位、
/// 缩进对齐）都远大于 1 em，而「1.1 节标题」这种编号后的普通空格只有 0.25-0.35 em，
/// 不会被误判。
const double kFolioSepGapRatio = 1.0;

/// 分隔符候选：这些字符已经能把「页码 | 标题」分开，就不需要补了。
const Set<int> _separatorChars = <int>{
  0x2F, // /
  0xFF0F, // ／
  0x2E, // .
  0xFF0E, // ．
  0xB7, // ·
  0x2026, // …
  0x2D, // -
  0x2014, // —
  0x2013, // –
};

/// 退化字符框阈值（pt）。
///
/// 实测（book3，465 页）：这本书的文字层是"扫描图 + 隐形文字层"，字形全按
/// size=1 排，FPDFText_GetCharBox 返回的 top 与 bottom 完全相等（高度 0），
/// 只剩 x 与 y 中心可用；此时行聚类、页码窄带判定全部失效。同一字符
/// FPDFText_GetLooseCharBox 会给出一条有高度的带（该 text object 的行带），
/// 所以高度不足该阈值时改用它。
const double kDegenerateCharBoxPt = 0.5;

/// 判定「这页有文字层」的字符数阈值，与 text_layer.dart 的
/// kExistingTextThreshold 同口径（那边是「注入前已有字符数 >= 25 就跳过」）。
///
/// 不直接 import 那个常量：text_layer.dart 会牵进 layout.dart（dart:ui 矩阵
/// 计算）与 ttf_builder.dart，而本文件只需要 pdfium。数值由单测钉住相等。
const int kTextLayerMinChars = 25;

/// 判定文字层可信时每页抽样的字符数（够判断乱码与落点，又不拖慢整本扫描）。
const int kTextLayerSampleChars = 200;

/// 一页的无损几何信息（文字层坐标翻转要用）。
class TextLayerPageGeometry {
  const TextLayerPageGeometry({
    required this.widthPt,
    required this.heightPt,
    required this.quarters,
  });

  /// 未旋转的页面宽（pt）。
  final double widthPt;

  /// 未旋转的页面高（pt）。
  final double heightPt;

  /// /Rotate 的四分之一圈数（0..3，顺时针）。
  final int quarters;
}

/// 逐页字符数扫描结果。
class TextLayerScan {
  const TextLayerScan({
    required this.pageCount,
    required this.charCounts,
    required this.geometries,
    this.trustedCounts = const <int>[],
  });

  /// 采样判定为「可信文字层」的页数。
  ///
  /// 参考 408-guided-reader 的 probe_embedded_text：只看「有没有字」不够，
  /// 还要看「字能不能用」。我们采样每页前 [kTextLayerSampleChars] 个字，
  /// 要求替换字符（U+FFFD）比例 <= 0.02、且有有效 bbox 的字 >= 95%。
  /// 坏 OCR 产出的文字层常常有字、但大部分没有落点，那种页面必须退回 OCR。
  int get trustedPages {
    var n = 0;
    for (var i = 0; i < charCounts.length; i++) {
      if (charCounts[i] < kTextLayerMinChars) continue;
      if (i < trustedCounts.length && trustedCounts[i] == 0) continue;
      n++;
    }
    return n;
  }

  /// 文档页数。
  final int pageCount;

  /// 每页字符数（FPDFText_CountChars），下标即 0-based 页号。
  final List<int> charCounts;

  /// 每页几何，下标同 [charCounts]。
  final List<TextLayerPageGeometry> geometries;

  /// 每页采样可信标记（1 = 可信，0 = 必须退回 OCR），下标同 [charCounts]。
  /// 空列表表示调用方没做采样检查，此时沿用「字符数够就算有文字层」的旧口径。
  final List<int> trustedCounts;

  /// 有文字层的页数（字符数 >= [kTextLayerMinChars]）。
  int get pagesWithTextLayer =>
      charCounts.where((c) => c >= kTextLayerMinChars).length;

  /// 有文字层的页占比（0..1）。只看「有没有字」，不判断字能不能用。
  double get textLayerRatio =>
      pageCount == 0 ? 0.0 : pagesWithTextLayer / pageCount;

  /// **可信**文字层的页占比（0..1）。
  ///
  /// 和 [textLayerRatio] 的区别：这里据采样检查过「乱码比例」与「落点比例」。
  /// 决定要不要跳过 OCR 时应该用这个——坏 OCR 产出的文字层有字但没有落点，
  /// 用它算坐标会得到一页错位的 span。
  double get trustedRatio => pageCount == 0 ? 0.0 : trustedPages / pageCount;
}

/// 只数页数：打开文档 → FPDF_GetPageCount → 关掉。
///
/// 为什么单独做一条：调用方常常只需要页数（例如界面要判断「这本书多少页」），
/// 而 [scanTextLayer] 会为了统计覆盖率把**每一页**的文字页都 LoadPage 一遍 ——
/// 496 页实测 1.7 s、603 页 3.0 s，全都堵在 UI 线程上，用户点一个按钮就是干等。
/// 这条走的是 O(1) 的文档级接口，实测毫秒级。
int pdfPageCount(String pdfPath) =>
    withPdfiumGate(() => _pdfPageCount(pdfPath));

int _pdfPageCount(String pdfPath) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final doc = _openDocument(api, engine, pdfPath);
  try {
    return api.FPDF_GetPageCount(doc);
  } finally {
    api.FPDF_CloseDocument(doc);
  }
}

/// 扫描整份文档的文字层覆盖情况（逐页 CountChars，句柄按
/// [kTextLayerPagesPerOpen] 页一段重开）。
TextLayerScan scanTextLayer(String pdfPath, {int? maxPages}) =>
    withPdfiumGate(() => _scanTextLayer(pdfPath, maxPages: maxPages));

TextLayerScan _scanTextLayer(String pdfPath, {int? maxPages}) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final counts = <int>[];
  final geoms = <TextLayerPageGeometry>[];
  final trusted = <int>[];
  var index = 0;
  while (true) {
    final doc = _openDocument(api, engine, pdfPath);
    try {
      final pageCount = api.FPDF_GetPageCount(doc);
      final limit = maxPages == null
          ? pageCount
          : math.min(pageCount, math.max(0, maxPages));
      final stop = math.min(limit, index + kTextLayerPagesPerOpen);
      while (index < stop) {
        final i = index++;
        final page = api.FPDF_LoadPage(doc, i);
        if (page == nullptr) {
          counts.add(0);
          trusted.add(0);
          geoms.add(
            const TextLayerPageGeometry(widthPt: 0, heightPt: 0, quarters: 0),
          );
          continue;
        }
        try {
          final textPage = api.FPDFText_LoadPage(page);
          try {
            final cnt = textPage == nullptr
                ? 0
                : api.FPDFText_CountChars(textPage);
            counts.add(cnt);
            trusted.add(
              textPage == nullptr || cnt < kTextLayerMinChars
                  ? 0
                  : _sampleTrust(textPage, cnt),
            );
          } finally {
            if (textPage != nullptr) engine.closeTextPage(textPage);
          }
          geoms.add(
            TextLayerPageGeometry(
              widthPt: api.FPDF_GetPageWidthF(page),
              heightPt: api.FPDF_GetPageHeightF(page),
              quarters: api.FPDFPage_GetRotation(page) & 3,
            ),
          );
        } finally {
          api.FPDF_ClosePage(page);
        }
      }
      if (index >= limit) {
        return TextLayerScan(
          pageCount: pageCount,
          charCounts: counts,
          geometries: geoms,
          trustedCounts: trusted,
        );
      }
    } finally {
      api.FPDF_CloseDocument(doc);
    }
  }
}

/// 单页：从文字层产 span 列表（口径见文件头）。
///
/// [pageIndex] 是 0-based 页下标；页码越界抛 [RangeError]。
/// 采样判断这一页的文字层是否可信：1 = 可信，0 = 必须退回 OCR。
///
/// 判据照抄 408-guided-reader 的 probe_embedded_text 里真正关于「文字层质量」
/// 的两条（另外几条是它自己坐标系的前提，不适用）：
///   * 替换字符（U+FFFD）占可见字符 <= 2%
///   * 有有效 bbox 的字符占可见字符 >= 95%
///
/// 只看前 [kTextLayerSampleChars] 个字：坏 OCR 产物在开头就会暴露，
/// 全量遍历每页几千个字符会让整本扫描慢一个量级。
int _sampleTrust(pdfium.FPDF_TEXTPAGE textPage, int count) {
  final api = PdfiumFfi.instance.api;
  final take = math.min(count, kTextLayerSampleChars);
  final buf = calloc<Double>(4);
  try {
    var visible = 0;
    var replacement = 0;
    var positioned = 0;
    for (var i = 0; i < take; i++) {
      final cp = api.FPDFText_GetUnicode(textPage, i);
      if (cp <= 0 || _isWhitespace(cp)) continue;
      visible++;
      if (cp == 0xFFFD) replacement++;
      if (api.FPDFText_GetCharBox(
            textPage,
            i,
            buf,
            buf + 1,
            buf + 2,
            buf + 3,
          ) !=
          0) {
        final l = buf[0], r = buf[1], b = buf[2], t = buf[3];
        if (l.isFinite &&
            r.isFinite &&
            b.isFinite &&
            t.isFinite &&
            r > l &&
            t > b) {
          positioned++;
        }
      }
    }
    if (visible == 0) return 0;
    if (replacement / visible > 0.02) return 0;
    if (positioned / visible < 0.95) return 0;
    return 1;
  } finally {
    calloc.free(buf);
  }
}

List<Map<String, dynamic>> spansFromTextLayer(
  String pdfPath,
  int pageIndex, {
  double dpi = kTextSpanDpi,
}) => withPdfiumGate(() => _spansFromTextLayer(pdfPath, pageIndex, dpi: dpi));

List<Map<String, dynamic>> _spansFromTextLayer(
  String pdfPath,
  int pageIndex, {
  double dpi = kTextSpanDpi,
}) {
  if (dpi <= 0) throw ArgumentError.value(dpi, 'dpi', '必须为正数');
  if (pageIndex < 0)
    throw ArgumentError.value(pageIndex, 'pageIndex', '必须 >= 0');
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final doc = _openDocument(api, engine, pdfPath);
  try {
    final pageCount = api.FPDF_GetPageCount(doc);
    if (pageIndex >= pageCount) {
      throw RangeError.range(pageIndex, 0, pageCount - 1, 'pageIndex');
    }
    final page = api.FPDF_LoadPage(doc, pageIndex);
    if (page == nullptr) {
      throw StateError(
        'FPDF_LoadPage 返回 NULL(pageIndex=' +
            pageIndex.toString() +
            '): ' +
            engine.lastErrorMessage,
      );
    }
    try {
      final pageWidth = api.FPDF_GetPageWidthF(page);
      final pageHeight = api.FPDF_GetPageHeightF(page);
      final crop = _pageVisibleBounds(api, page, pageWidth, pageHeight);
      final spans = _spansOfPage(api, page, dpi, crop);
      if (spans.isEmpty) return spans;
      // 原生字号：pdf_document 读内容流上的 Tf 字号，按框重叠贴到 span 上。
      // 读不了/没有重叠就保持原样（消费方仍按行框高估）。
      final runs = nativeFontRunsOfPage(pdfPath, pageIndex);
      if (runs.isNotEmpty) {
        attachNativeFontSizes(
          spans,
          runs,
          pageWidthPt: api.FPDF_GetPageWidthF(page),
          pageHeightPt: pageHeight,
          quarters: api.FPDFPage_GetRotation(page) & 3,
          dpi: dpi,
          cropLeftPt: crop.left,
          cropBottomPt: crop.bottom,
        );
      }
      return spans;
    } finally {
      api.FPDF_ClosePage(page);
    }
  } finally {
    api.FPDF_CloseDocument(doc);
  }
}

/// 文档句柄一段覆盖多少页。
///
/// pdfium 每 FPDFText_LoadPage 一页就在文档对象里攒下约 6.4 MB 的解析产物，
/// FPDFText_ClosePage 不回收，只有 FPDF_CloseDocument 才释放：1685 页的书
/// 单句柄走完峰值 11 GB、64 页一段 575-601 MB，整本耗时还略短。
const int kTextLayerPagesPerOpen = 64;

/// 整本流式：逐页产 page dict 交给 [onPage]，本函数不留引用，回调返回即可回收。
///
/// 单页 dict 与 [pageSpansFromTextLayer] 完全一致（键名契约同 spans.json）。
/// [shouldStop] 在处理下一页之前调用，返回 true 立即停下（已发出的页不再回收）。
/// 需要整本留在堆上的调用方用 [pagesSpansFromTextLayer]。
void forEachPageSpansFromTextLayer(
  String pdfPath, {
  double dpi = kTextSpanDpi,
  required void Function(int pageIndex, Map<String, dynamic> page) onPage,
  bool Function(int pageIndex)? shouldStop,
}) => withPdfiumGate(
  () => _forEachPageSpansFromTextLayer(
    pdfPath,
    dpi: dpi,
    onPage: onPage,
    shouldStop: shouldStop,
  ),
);

void _forEachPageSpansFromTextLayer(
  String pdfPath, {
  double dpi = kTextSpanDpi,
  required void Function(int pageIndex, Map<String, dynamic> page) onPage,
  bool Function(int pageIndex)? shouldStop,
}) {
  if (dpi <= 0) throw ArgumentError.value(dpi, 'dpi', '必须为正数');
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  var index = 0;
  while (true) {
    final doc = _openDocument(api, engine, pdfPath);
    try {
      final pageCount = api.FPDF_GetPageCount(doc);
      final stop = math.min(pageCount, index + kTextLayerPagesPerOpen);
      while (index < stop) {
        if (shouldStop != null && shouldStop(index)) return;
        onPage(index, pageSpansFromTextLayer(api, doc, index, dpi: dpi));
        index++;
      }
      if (index >= pageCount) return;
    } finally {
      api.FPDF_CloseDocument(doc);
    }
  }
}

/// 整本：把每页 page dict 收进一个 List（键名契约同 spans.json，可直接喂 extractToc）。
///
/// 内部走 [forEachPageSpansFromTextLayer]；1685 页的书这份 List 实测占 70-90 MB，
/// 只做单遍聚合的调用方请直接用流式版本，别把它一起留在堆上。
List<Map<String, dynamic>> pagesSpansFromTextLayer(
  String pdfPath, {
  double dpi = kTextSpanDpi,
}) {
  final out = <Map<String, dynamic>>[];
  forEachPageSpansFromTextLayer(
    pdfPath,
    dpi: dpi,
    onPage: (pageIndex, page) => out.add(page),
  );
  return out;
}

/// 已打开文档的单页 page dict（供批量路径复用文档句柄）。
Map<String, dynamic> pageSpansFromTextLayer(
  pdfium.PDFium api,
  pdfium.FPDF_DOCUMENT doc,
  int pageIndex, {
  double dpi = kTextSpanDpi,
}) => withPdfiumGate(
  () => _pageSpansFromTextLayer(api, doc, pageIndex, dpi: dpi),
);

Map<String, dynamic> _pageSpansFromTextLayer(
  pdfium.PDFium api,
  pdfium.FPDF_DOCUMENT doc,
  int pageIndex, {
  double dpi = kTextSpanDpi,
}) {
  final page = api.FPDF_LoadPage(doc, pageIndex);
  if (page == nullptr) {
    return _emptyPage(pageIndex, dpi);
  }
  try {
    final widthPt = api.FPDF_GetPageWidthF(page);
    final heightPt = api.FPDF_GetPageHeightF(page);
    final crop = _pageVisibleBounds(api, page, widthPt, heightPt);
    final cropWidth = crop.right - crop.left;
    final cropHeight = crop.top - crop.bottom;
    final quarters = api.FPDFPage_GetRotation(page) & 3;
    final swapped = quarters.isOdd;
    final dispW = swapped ? cropHeight : cropWidth;
    final dispH = swapped ? cropWidth : cropHeight;
    return <String, dynamic>{
      'schema': 'ocrpdf.spans/1',
      'page_index': pageIndex,
      'source': <String, dynamic>{
        'kind': 'pdf-text-layer',
        'dpi': dpi,
        'engine': 'pdfium FPDFText_GetCharBox',
      },
      'media_box': <double>[0, 0, dispW, dispH],
      'rotation': quarters * 90,
      'display': <String, dynamic>{'width_pt': dispW, 'height_pt': dispH},
      'spans': _spansOfPage(api, page, dpi, crop),
    };
  } finally {
    api.FPDF_ClosePage(page);
  }
}

Map<String, dynamic> _emptyPage(int pageIndex, double dpi) => <String, dynamic>{
  'schema': 'ocrpdf.spans/1',
  'page_index': pageIndex,
  'source': <String, dynamic>{
    'kind': 'pdf-text-layer',
    'dpi': dpi,
    'engine': 'pdfium FPDFText_GetCharBox',
  },
  'media_box': <double>[0, 0, 0, 0],
  'rotation': 0,
  'display': <String, dynamic>{'width_pt': 0.0, 'height_pt': 0.0},
  'spans': const <Map<String, dynamic>>[],
};

pdfium.FPDF_DOCUMENT _openDocument(
  pdfium.PDFium api,
  PdfiumFfi engine,
  String pdfPath,
) {
  final nativePath = pdfPath.toNativeUtf8();
  final pdfium.FPDF_DOCUMENT doc;
  try {
    doc = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  } finally {
    calloc.free(nativePath);
  }
  if (doc == nullptr) {
    throw StateError(
      'FPDF_LoadDocument 失败(' + pdfPath + '): ' + engine.lastErrorMessage,
    );
  }
  return doc;
}

// ------------------------------------------------------------- 逐字取坐标

class _CharItem {
  _CharItem(
    this.codeUnit,
    this.x0,
    this.y0,
    this.x1,
    this.y1,
    this.order, {
    this.fillColor = 0,
    this.bold = false,
    this.italic = false,
    this.fontSize = 0,
    this.baselinePx = double.nan,
    this.fontFamily = '',
    this.rotation = 0,
  });

  /// UTF-16 码元（代理对的一半也照收，拼回字符串时用 fromCharCodes）。
  final int codeUnit;
  final double x0;
  final double y0;
  final double x1;
  final double y1;

  /// 内容流里的原始次序，排序时做稳定兜底。
  final int order;

  /// 字符级样式（照 PaperBridge 的 ShowOp：每个 op 自带字体/颜色）：
  /// 填充色 0xRRGGBB（0 = 取不到）、粗体/斜体（字体 flags 或字体名判）。
  final int fillColor;
  final bool bold;
  final bool italic;

  /// 原生基线 y（px，显示方向 y 向下；来自 FPDFText_GetCharOrigin 的 origin.y）。
  /// NaN = 取不到，回退 bbox 重叠聚类。
  ///
  /// 归行必须用 baseline：紧行距的小字注记（7.5pt / 10pt leading）相邻两行的
  /// glyph bbox 竖直重叠可 >50%，旧的「重叠>=较矮者 50%」会把两行交错并成一行
  /// （实测 p29 页边注 "wprionms visoetse.s" —— 是 wins votes / promises 两行）。
  final double baselinePx;

  /// 字体族（小写，去掉子集前缀与 -Bold/-Roman 等字重后缀）：同一行里字体族变了
  /// 就是不同版面元素（如 9.5pt Palatino 正文旁的 7.5pt Caecilia 小定义 sidebar），
  /// 不能并进同一个 span/段（PaperBridge 实跑：小字迁移把 sidebar 吞进正文行）。
  final String fontFamily;

  /// 文字方向：0=横排；90=竖排自下向上读（如 y 轴标签 "Percent"，弧度≈4.71）；
  /// -90=竖排自上向下读（≈1.57）。来自 FPDFText_GetCharAngle，与页面 /Rotate 无关。
  final int rotation;

  /// 真实字号（pt，FPDFText_GetFontSize）。0 = 取不到。
  /// 之前块字号是从 span bbox 高度估的：同一行里带不带降部/升部的词高度差 >9%
  /// 会触发 blocksFromSpans 的 sizeBreak，把段落拆成一行一块的碎片送给模型，
  /// 模型把相邻碎片译文串位（第4页 p28 的翻译错位根因之一）。
  final double fontSize;
}

double _round2(double v) => (v * 100).roundToDouble() / 100;

/// 字体名 → 字体族（小写）：去子集前缀（ABCDEE+），去 -Bold/-Roman/-It 等字重/字形后缀。
/// 'CaeciliaLTStd-Bold' → 'caeciliastd'；同族粗/斜/常规保持同族（不拆行）。
/// 字体名粗体判定（token 级）：bold/semibold/heavy/black/demi，或 -Bd/-BdCn/-BdIt/
/// -BdSc/-Hv/-Blk/-Bk 等 PostScript 字重后缀。旧判据只认 -bd 结尾，漏了 BdCn。
bool _fontNameIsBold(String fname) {
  final String f = fname.toLowerCase();
  if (f.contains('bold') ||
      f.contains('heavy') ||
      f.contains('black') ||
      f.contains('demi')) {
    return true;
  }
  for (final String tok in f.split(RegExp(r'[^a-z0-9]+'))) {
    if (tok.isEmpty) continue;
    if (tok == 'hv' || tok == 'blk' || tok == 'bk') return true;
    if (tok == 'bd' || tok.startsWith('bd') && tok.length <= 5) {
      return true;
    }
  }
  return false;
}

bool _fontNameIsItalic(String fname) {
  final String f = fname.toLowerCase();
  if (f.contains('italic') || f.contains('oblique')) return true;
  for (final String tok in f.split(RegExp(r'[^a-z0-9]+'))) {
    if (tok == 'it' ||
        tok == 'il' ||
        tok.startsWith('it') && tok.length <= 5 ||
        tok.startsWith('obl') && tok.length <= 6) {
      return true;
    }
  }
  return false;
}

String _familyOfFont(String rawName) {
  var n = rawName.trim();
  final int plus = n.indexOf('+');
  if (plus >= 0) n = n.substring(plus + 1);
  final int dash = n.indexOf('-');
  if (dash > 0) n = n.substring(0, dash);
  final int comma = n.indexOf(',');
  if (comma > 0) n = n.substring(0, comma);
  return n.trim().toLowerCase();
}

/// 空白码位：空格、制表、换行、不换行空格、全角空格、零宽空格。
bool _isWhitespace(int cp) =>
    cp == 0x20 ||
    cp == 0x09 ||
    cp == 0x0A ||
    cp == 0x0B ||
    cp == 0x0C ||
    cp == 0x0D ||
    cp == 0xA0 ||
    cp == 0x3000 ||
    cp == 0x200B ||
    cp == 0x2028 ||
    cp == 0x2029 ||
    cp == 0xFEFF;

class _PageVisibleBounds {
  const _PageVisibleBounds(this.left, this.bottom, this.right, this.top);

  final double left;
  final double bottom;
  final double right;
  final double top;
}

_PageVisibleBounds _pageVisibleBounds(
  pdfium.PDFium api,
  pdfium.FPDF_PAGE page,
  double width,
  double height,
) {
  final rect = calloc<pdfium.FS_RECTF>();
  try {
    if (api.FPDF_GetPageBoundingBox(page, rect) != 0) {
      return _PageVisibleBounds(
        rect.ref.left,
        rect.ref.bottom,
        rect.ref.right,
        rect.ref.top,
      );
    }
    return _PageVisibleBounds(0, 0, width, height);
  } finally {
    calloc.free(rect);
  }
}

List<Map<String, dynamic>> _spansOfPage(
  pdfium.PDFium api,
  pdfium.FPDF_PAGE page,
  double dpi,
  _PageVisibleBounds crop,
) {
  final widthPt = api.FPDF_GetPageWidthF(page);
  final heightPt = api.FPDF_GetPageHeightF(page);
  if (widthPt <= 0 || heightPt <= 0) return const <Map<String, dynamic>>[];
  final quarters = api.FPDFPage_GetRotation(page) & 3;
  final cropLeft = crop.left;
  final cropBottom = crop.bottom;
  final cropWidth = crop.right - cropLeft;
  final cropHeight = crop.top - cropBottom;
  final textPage = api.FPDFText_LoadPage(page);
  if (textPage == nullptr) return const <Map<String, dynamic>>[];
  final engine = PdfiumFfi.instance;
  try {
    final count = api.FPDFText_CountChars(textPage);
    if (count <= 0) return const <Map<String, dynamic>>[];
    final scale = dpi / 72.0;
    final buf = calloc<Double>(4);
    final originX = calloc<Double>(1);
    final originY = calloc<Double>(1);
    final loose = calloc<pdfium.FS_RECTF>();
    final colorBuf = calloc<UnsignedInt>(4);
    final fontNameBuf = calloc<UnsignedShort>(128);
    final fontFlags = calloc<Int>(1);
    final chars = <_CharItem>[];
    try {
      final leftP = buf;
      final rightP = buf + 1;
      final bottomP = buf + 2;
      final topP = buf + 3;
      for (var i = 0; i < count; i++) {
        final cp = api.FPDFText_GetUnicode(textPage, i);
        if (cp <= 0 || _isWhitespace(cp)) continue;
        if (api.FPDFText_GetCharBox(
              textPage,
              i,
              leftP,
              rightP,
              bottomP,
              topP,
            ) ==
            0) {
          continue;
        }
        final left = buf[0];
        final right = buf[1];
        final bottom = buf[2];
        final top = buf[3];
        if (!left.isFinite ||
            !right.isFinite ||
            !bottom.isFinite ||
            !top.isFinite) {
          continue;
        }
        // 用户空间（左下原点、y 向上）-> 未旋转的 y 向下 pt。
        var ux0 = math.min(left, right);
        var ux1 = math.max(left, right);
        var uy0 = math.min(bottom, top);
        var uy1 = math.max(bottom, top);
        // 退化框（隐形文字层，size=1，top==bottom）改用 loose box 补高度；
        // 水平仍以 tight 的 advance 为准（loose 的 x 可能比字宽）。
        if (uy1 - uy0 < kDegenerateCharBoxPt &&
            api.FPDFText_GetLooseCharBox(textPage, i, loose) != 0) {
          final lr = loose.ref;
          if (ux1 - ux0 <= 0) {
            ux0 = math.min(lr.left, lr.right);
            ux1 = math.max(lr.left, lr.right);
          }
          uy0 = math.min(lr.bottom, lr.top);
          uy1 = math.max(lr.bottom, lr.top);
        }
        // PDFium glyph boxes use media-page coordinates; visible page coordinates
        // start at the CropBox origin used by pdfrx rendering.
        final dx0 = ux0 - cropLeft;
        final dx1 = ux1 - cropLeft;
        final dy0 = crop.top - uy1;
        final dy1 = crop.top - uy0;
        // 未旋转 y 向下 -> 显示方向（与 render.dart 的 quarters 同一口径）。
        // 标量直算：每字两次 List<double> 分配，一本 1685 页的书就是百万级垃圾。
        double ax0, ay0, ax1, ay1;
        switch (quarters) {
          case 1:
            ax0 = cropHeight - dy0;
            ay0 = dx0;
            ax1 = cropHeight - dy1;
            ay1 = dx1;
            break;
          case 2:
            ax0 = cropWidth - dx0;
            ay0 = cropHeight - dy0;
            ax1 = cropWidth - dx1;
            ay1 = cropHeight - dy1;
            break;
          case 3:
            ax0 = dy0;
            ay0 = cropWidth - dx0;
            ax1 = dy1;
            ay1 = cropWidth - dx1;
            break;
          default:
            ax0 = dx0;
            ay0 = dy0;
            ax1 = dx1;
            ay1 = dy1;
        }
        // 字符级样式（照 PaperBridge：每个 ShowOp 自带字体/颜色，而非按块取样）：
        // 填充色 FPDFText_GetFillColor → 0xRRGGBB；粗/斜看 FPDFText_GetFontInfo 的
        // flags（PDF FontDescriptor：bit6=Italic、bit18=ForceBold）+ 字体名兜底。
        var fillColor = 0;
        if (api.FPDFText_GetFillColor(
              textPage,
              i,
              colorBuf,
              colorBuf + 1,
              colorBuf + 2,
              colorBuf + 3,
            ) !=
            0) {
          final int r = colorBuf[0] & 0xFF;
          final int g = colorBuf[1] & 0xFF;
          final int b = colorBuf[2] & 0xFF;
          fillColor = (r << 16) | (g << 8) | b;
        }
        var bold = false;
        var italic = false;
        var fontFamily = '';
        if (api.FPDFText_GetFontInfo(
              textPage,
              i,
              fontNameBuf.cast<Void>(),
              256,
              fontFlags,
            ) >
            0) {
          final int fl = fontFlags[0];
          if ((fl & (1 << 6)) != 0) italic = true;
          if ((fl & (1 << 18)) != 0) bold = true;
          // pdfium 这里实测写的是单字节 ASCII 字体名（"HelveticaNeueLTStd-Bd"）；
          // 若呈 UTF-16LE 形态（奇数下标多为 0）再按 UTF-16 解。
          final Uint8List fnBytes = fontNameBuf.cast<Uint8>().asTypedList(256);
          var n = 0;
          while (n < 255 && fnBytes[n] != 0) {
            n++;
          }
          if (n > 0) {
            final bool utf16 = n > 2 && fnBytes[1] == 0 && fnBytes[3] == 0;
            final String raw = utf16
                ? String.fromCharCodes(
                    fontNameBuf.cast<Uint16>().asTypedList(n ~/ 2),
                  )
                : latin1.decode(fnBytes.sublist(0, n));
            final String fname = raw.toLowerCase();
            fontFamily = _familyOfFont(raw);
            // 粗体：字体名 token 判定。实测这本书 ToC 标签用 HelveticaNeueLTStd-BdCn
            // （bold condensed，flags 无 ForceBold 位），旧判据只认 endsWith('-bd') →
            // 「DEMOCRACY:」等标签全部漏判为非粗体（用户截图：译文 民主：不粗、
            // 经济关联粗 —— 源头就是这里）。-BdCn/-BdIt/-BdSc/-Hv/-Blk 都算粗体。
            if (_fontNameIsBold(fname)) bold = true;
            if (_fontNameIsItalic(fname)) italic = true;
          }
        }
        double fsPt = 0;
        try {
          final double fs = api.FPDFText_GetFontSize(textPage, i);
          if (fs.isFinite && fs > 0) fsPt = fs;
        } catch (_) {}
        // 原生基线（FPDFText_GetCharOrigin，PDF 用户空间 y 向上）→ 未旋转 top-down
        // → 按 quarters 旋转到显示方向 → px。和 CharBox 同一套变换，保证与 bbox 同口径。
        var baselinePx = double.nan;
        try {
          if (api.FPDFText_GetCharOrigin(textPage, i, originX, originY) != 0) {
            final double dx = originX.value - cropLeft;
            final double dy = crop.top - originY.value;
            double ay;
            switch (quarters) {
              case 1:
                ay = dx;
                break;
              case 2:
                ay = cropHeight - dy;
                break;
              case 3:
                ay = cropWidth - dx;
                break;
              default:
                ay = dy;
            }
            if (ay.isFinite) baselinePx = ay * scale;
          }
        } catch (_) {}
        // 字符方向（FPDFText_GetCharAngle）：横排=0；竖直标签（图表 y 轴 Percent 等）
        // 实测 4.71rad（=3π/2）→自下向上读（rotation=90）；1.57rad→自上向下读(-90)。
        var rotation = 0;
        try {
          final double ang = api.FPDFText_GetCharAngle(textPage, i);
          if (ang.isFinite) {
            final double a = ang % (2 * math.pi);
            if ((a - 3 * math.pi / 2).abs() < 0.45) {
              rotation = 90;
            } else if ((a - math.pi / 2).abs() < 0.45) {
              rotation = -90;
            }
          }
        } catch (_) {}
        chars.add(
          _CharItem(
            cp,
            math.min(ax0, ax1) * scale,
            math.min(ay0, ay1) * scale,
            math.max(ax0, ax1) * scale,
            math.max(ay0, ay1) * scale,
            i,
            fillColor: fillColor,
            bold: bold,
            italic: italic,
            fontSize: fsPt,
            baselinePx: baselinePx,
            fontFamily: fontFamily,
            rotation: rotation,
          ),
        );
      }
    } finally {
      calloc.free(loose);
      calloc.free(buf);
      calloc.free(originX);
      calloc.free(originY);
      calloc.free(colorBuf);
      calloc.free(fontNameBuf);
      calloc.free(fontFlags);
    }
    return _groupToSpans(
      chars,
      scale,
      (quarters.isOdd ? cropHeight : cropWidth) * scale,
    );
  } finally {
    engine.closeTextPage(textPage);
  }
}

/// 字符 -> 行（按竖直重叠聚类）-> 段（按水平空隙切分）。
List<Map<String, dynamic>> _groupToSpans(
  List<_CharItem> chars,
  double scale,
  double pageWidthPx,
) {
  if (chars.isEmpty) return const <Map<String, dynamic>>[];
  // 竖排字符单独走「竖向聚类 → 旋转 span」；横排流程完全不受影响。
  final List<_CharItem> rotChars = <_CharItem>[
    for (final c in chars)
      if (c.rotation != 0) c,
  ];
  final List<_CharItem> normChars = <_CharItem>[
    for (final c in chars)
      if (c.rotation == 0) c,
  ];
  if (normChars.isEmpty) {
    return _rotatedSpans(rotChars, scale);
  }

  // 1) 行聚类：逐行维护 y 范围，按「框的竖直重叠 >= 较矮者的 50%」归行。
  //    不用全页中位字高做容差：同一页混着 41pt 封面标题和 9.5pt 页脚时，
  //    中位被小字拉到 6.6pt → 容差 3.96pt，标题里 o/p/t 的 y0 差 4~9pt 就
  //    被从中间切开（实测 Concepts → "Conce"/"p"/"t"/"s"）。
  //
  //    但「逐字扩大行带」会被超大字形（段首 drop cap 的大写 S 高一倍多）撑爆：
  //    行带一变成 3 行高，后面三行都满足重叠 → 全部并进一行 → 按 x 排序时
  //    多行字符交错成乱码（用户截图 Preface：「Sbtoimuvteeiptsoht…」、整段丢失）。
  //    修法：正常高度字先聚类；超大字形挂到「顶部最接近、且与行有竖直重叠」的
  //    那一行，挂上后不扩大该行行带；无正常行可挂（全是大字的标题行）再单独聚类。
  List<List<_CharItem>> clusterByY(List<_CharItem> src) {
    if (src.isEmpty) return <List<_CharItem>>[];
    final sortedSrc = List<_CharItem>.of(src)
      ..sort((a, b) {
        final byY = a.y0.compareTo(b.y0);
        if (byY != 0) return byY;
        final byX = a.x0.compareTo(b.x0);
        if (byX != 0) return byX;
        return a.order.compareTo(b.order);
      });
    final out = <List<_CharItem>>[];
    var cur = <_CharItem>[];
    var curTop = 0.0;
    var curBot = 0.0;
    for (final c in sortedSrc) {
      if (cur.isEmpty) {
        cur.add(c);
        curTop = c.y0;
        curBot = c.y1;
        continue;
      }
      final h = c.y1 - c.y0;
      final overlap = math.min(curBot, c.y1) - math.max(curTop, c.y0);
      final minH = math.min(curBot - curTop, h);
      // 退化框（高 0）没有重叠可算：退回行中心 ±1pt 内算同一行。
      final same = minH > 0
          ? overlap >= kLineOverlapRatio * minH
          : (c.y0 + c.y1) / 2.0 >= curTop - 1.0 &&
                (c.y0 + c.y1) / 2.0 <= curBot + 1.0;
      if (same) {
        cur.add(c);
        if (c.y0 < curTop) curTop = c.y0;
        if (c.y1 > curBot) curBot = c.y1;
      } else {
        out.add(cur);
        cur = <_CharItem>[c];
        curTop = c.y0;
        curBot = c.y1;
      }
    }
    if (cur.isNotEmpty) out.add(cur);
    return out;
  }

  final hsPage = <double>[];
  for (final c in normChars) {
    final h = c.y1 - c.y0;
    if (h > 0.05) hsPage.add(h);
  }
  hsPage.sort();
  final double pageMedH = hsPage.isEmpty ? 1.0 : hsPage[hsPage.length ~/ 2];
  final double tallLimit = math.max(pageMedH * 1.8, 0.5);
  final normalChars = <_CharItem>[];
  final tallChars = <_CharItem>[];
  for (final c in normChars) {
    if ((c.y1 - c.y0) > tallLimit) {
      tallChars.add(c);
    } else {
      normalChars.add(c);
    }
  }
  // 原生基线归行（PaperBridge/Retain 同款）：有 origin 的字符按 baseline 聚类，
  // 容差 = 0.5 × 本行字高中位（上/下标与正文基线差 ~0.33em 仍归同一行；相邻行
  // 行距 ≥1.1em ≈ 1.5×字高必分）。没有 origin 的（合成/异常）回退 bbox 重叠聚类。
  List<List<_CharItem>> clusterByBaseline(List<_CharItem> src) {
    if (src.isEmpty) return <List<_CharItem>>[];
    final List<_CharItem> sortedSrc = List<_CharItem>.of(src)
      ..sort((a, b) {
        final int c = a.baselinePx.compareTo(b.baselinePx);
        if (c != 0) return c;
        return a.x0.compareTo(b.x0);
      });
    final out = <List<_CharItem>>[];
    var cur = <_CharItem>[];
    var curBase = 0.0;
    for (final c in sortedSrc) {
      if (cur.isEmpty) {
        cur.add(c);
        curBase = c.baselinePx;
        continue;
      }
      final List<double> hs = <double>[for (final m in cur) (m.y1 - m.y0).abs()]
        ..sort();
      final double medH = hs[hs.length ~/ 2];
      final double tol = math.max(0.6, medH * 0.5);
      if ((c.baselinePx - curBase).abs() <= tol) {
        cur.add(c);
      } else {
        out.add(cur);
        cur = <_CharItem>[c];
        curBase = c.baselinePx;
      }
    }
    if (cur.isNotEmpty) out.add(cur);
    return out;
  }

  final int validBase = normalChars.where((c) => c.baselinePx.isFinite).length;
  final bool useBaseline =
      normalChars.isNotEmpty && validBase * 2 >= normalChars.length;
  final lines = useBaseline
      ? clusterByBaseline(normalChars)
      : clusterByY(normalChars);
  final tallRest = <_CharItem>[];
  for (final c in tallChars) {
    int best = -1;
    var bestScore = double.infinity;
    for (var li = 0; li < lines.length; li++) {
      final line = lines[li];
      var lt = double.infinity;
      var lb = -double.infinity;
      for (final m in line) {
        if (m.y0 < lt) lt = m.y0;
        if (m.y1 > lb) lb = m.y1;
      }
      final overlap = math.min(lb, c.y1) - math.max(lt, c.y0);
      if (overlap <= 0) continue;
      final double dt = lt - c.y0;
      // drop cap 起笔：字的顶略高于首行顶部（或同一高度），最多差 ~2 行高。
      if (dt < -pageMedH * 3.0 || dt > pageMedH * 2.0) continue;
      double score = dt.abs() + math.max(0.0, lt - c.y1);
      // 同一基线的大写/升部小字（不是 drop cap）：按「行中位基线」优先归行。
      // 之前只按顶端距离评分：p56 标题 "Prime Ministers and Democracy" 的 P/i/M/i/i
      // 顶端离上一行术语释义比离本行 x-height 字母更近 → 被塞进上一行，按 x 排序
      // 后变成 "P i / Mi i / r me n sters and Democracy" 乱码。
      if (c.baselinePx.isFinite) {
        final List<double> bs = <double>[
          for (final m in line)
            if (m.baselinePx.isFinite) m.baselinePx,
        ]..sort();
        final double medB = bs.isEmpty ? double.nan : bs[bs.length >> 1];
        final double ch = c.y1 - c.y0;
        final double lh = lb - lt;
        if (!medB.isNaN && lh > 0 && ch <= lh * 1.6) {
          score += (medB - c.baselinePx).abs() * 4.0;
        }
      }
      if (score < bestScore) {
        bestScore = score;
        best = li;
      }
    }
    if (best >= 0) {
      lines[best].add(c);
    } else {
      tallRest.add(c);
    }
  }
  if (tallRest.isNotEmpty) lines.addAll(clusterByY(tallRest));

  // 同一视觉行不能被 baseline 拆成两簇：p23 标题 "Longman Atlas of World Issues"
  // 的文本层里「有大写/升部的词」（L, Atl, f W ld I）与「只有 x-height 的词」
  // （ongman, as o, or, ssues）origin-y 不同 → baseline 聚类把一行拆成两簇，两簇
  // 各自按 x 排又互相穿插 → 采成 "L ongman Atl as o f W ld I or ssues"（标题乱码、
  // 残片 "ssues" 自成一格，截图「ssues 没盖住」）。两簇墨迹在竖向大幅重叠（> 较矮
  // 簇墨迹高的 50%）→ 视为同一行，合并后再按 x 排（排序在下面切段循环里做）。
  if (lines.length >= 2) {
    double lineTop(List<_CharItem> l) {
      var m = double.infinity;
      for (final c in l) {
        if (c.y0 < m) m = c.y0;
      }
      return m;
    }

    double lineBot(List<_CharItem> l) {
      var m = -double.infinity;
      for (final c in l) {
        if (c.y1 > m) m = c.y1;
      }
      return m;
    }

    final List<List<_CharItem>> sortedLines = List<List<_CharItem>>.of(lines)
      ..sort((a, b) => lineTop(a).compareTo(lineTop(b)));
    double lineMinX(List<_CharItem> l) {
      var m = double.infinity;
      for (final c in l) {
        if (c.x0 < m) m = c.x0;
      }
      return m;
    }

    double lineMaxX(List<_CharItem> l) {
      var m = -double.infinity;
      for (final c in l) {
        if (c.x1 > m) m = c.x1;
      }
      return m;
    }

    // 片段合并只针对「同一行被拆成的碎片」（drop cap 碎屑 / 标题两个碎片 / 题号 "2."）：
    // 必须看两条线的**中位基线**是否基本相同。只看 bbox 重叠会把相邻两行误并：
    // p53 边注 7.5pt/9pt 行距，个别标点的 origin 误差把某字归到上一行，上一行 bbox
    // 被撑大到与下一行重叠（356..391.6 vs 365.6..402.8，ov=26）→ 两行被并成一行、
    // 按 x 排序后字符交错成乱码（用户旧报 p53 "Leloewcteerdh, oimus…" 的真相；
    // 不是字体 cmap 乱码，也不是需要 OCR）。
    double lineMedianBase(List<_CharItem> l) {
      final List<double> bs = <double>[
        for (final c in l)
          if (c.baselinePx.isFinite) c.baselinePx,
      ]..sort();
      return bs.isEmpty ? double.nan : bs[bs.length >> 1];
    }

    final List<List<_CharItem>> mergedLines = <List<_CharItem>>[];
    for (final List<_CharItem> l in sortedLines) {
      if (mergedLines.isNotEmpty) {
        final List<_CharItem> prev = mergedLines.last;
        final double hPrev = lineBot(prev) - lineTop(prev);
        final double hL = lineBot(l) - lineTop(l);
        final double ov =
            math.min(lineBot(prev), lineBot(l)) -
            math.max(lineTop(prev), lineTop(l));
        final double xOv =
            math.min(lineMaxX(prev), lineMaxX(l)) -
            math.max(lineMinX(prev), lineMinX(l));
        final double wMin = math.min(
          lineMaxX(prev) - lineMinX(prev),
          lineMaxX(l) - lineMinX(l),
        );
        // 竖向：重叠 > **较高**簇墨迹高的一半（零碎小簇如右栏题号 "2." 的高度小、
        // 不能拉着一张正文行跟下一行并）；横向：两簇水平范围重叠 > 较窄簇宽一半
        // （左右两栏同高不并；p23 标题两个碎片都横跨 258..465 → 并）。
        final double bPrev = lineMedianBase(prev);
        final double bL = lineMedianBase(l);
        final double bDiff = (bPrev.isNaN || bL.isNaN)
            ? 0.0
            : (bPrev - bL).abs();
        final double bTol = math.max(2.0, math.min(hPrev, hL) * 0.35);
        if (hPrev > 0 &&
            hL > 0 &&
            wMin > 0 &&
            ov > 0.5 * math.max(hPrev, hL) &&
            xOv > 0.5 * wMin &&
            (bPrev.isNaN || bL.isNaN || bDiff <= bTol)) {
          prev.addAll(l);
          continue;
        }
      }
      mergedLines.add(List<_CharItem>.of(l));
    }
    lines
      ..clear()
      ..addAll(mergedLines);
  }

  double lineCenterY(List<_CharItem> line) {
    final cs = <double>[for (final c in line) (c.y0 + c.y1) / 2]..sort();
    return cs[cs.length ~/ 2];
  }

  lines.sort((a, b) {
    final ca = lineCenterY(a);
    final cb = lineCenterY(b);
    if (ca != cb) return ca.compareTo(cb);
    return a.first.x0.compareTo(b.first.x0);
  });

  // 2) 行内按 x 排序后按空隙切段；3) 拼文本（必要时补丢掉的页码分隔符）、算 bbox。
  // 2a) 先排序并给每行算一次「本行字高/字号」，再做全局栏缝扫描：
  //     pdfium 偶尔把同一基线上左右两栏并成一条 span（p17「tribute strongly to this
  //     question and provide both …United States…」整行 x=37.5..466.1）——只靠行内
  //     gap 阈值（1.45×em≈20pt）切不开 12.4pt 的栏缝 → 两栏文字串成一段（截图
  //     「连起来了」）。栏缝 = 行内字符间隙 gap>max(4pt, 0.55em) 在 ≥15% 行（≥3 行）
  //     都被覆盖的 x 带（宽≥4pt），覆盖范围逐行交叉即切。
  for (final line in lines) {
    line.sort((a, b) {
      final byX = a.x0.compareTo(b.x0);
      if (byX != 0) return byX;
      return a.order.compareTo(b.order);
    });
  }
  final List<double> lineHs = <double>[];
  final List<double> lineEms = <double>[];
  for (final line in lines) {
    final hs = line.map((c) => c.y1 - c.y0).toList()..sort();
    final double lineH = hs[hs.length ~/ 2];
    final ems = <double>[
      for (final c in line)
        if (c.fontSize > 0) c.fontSize * scale,
    ]..sort();
    final double rawEm = ems.isEmpty ? 0.0 : ems[ems.length ~/ 2];
    final double lineEm = rawEm >= lineH * 0.9 ? rawEm : lineH / 0.68;
    lineHs.add(lineH);
    lineEms.add(lineEm);
  }
  // 栏缝（照 zmt pdfjsBlocks.ts mergeSpansToLines 的 center-gap 规则）：
  //   一条行里存在 gap：左段右缘 <= 页中+容差、右段左缘 >= 页中-容差、且 gap > max(1.6% 页宽, 行高)。
  //   整页 ≥3 行出现这种跨页中的间隙 → 认为存在中缝列，所有行在该处切开。
  // 容差由 strict 的 0 放宽到 max(0.5×行高, 1%页宽)：本书页中 251.64pt，左栏右缘到 256.4pt
  // （差 4.8pt≈0.95%页宽）；p19 两端对齐词距 13.9pt 位于 x=277.7（离中 26pt）仍不会命中。
  final double pageMid = pageWidthPx > 0 ? pageWidthPx / 2 : double.infinity;
  bool isCenterGap(double leftEnd, double rightStart, double lineH) {
    if (pageWidthPx <= 0) return false;
    final double tol = math.max(lineH * 0.5, pageWidthPx * 0.01);
    final double gap = rightStart - leftEnd;
    return leftEnd <= pageMid + tol &&
        rightStart >= pageMid - tol &&
        gap > math.max(pageWidthPx * 0.016, lineH);
  }

  var centerGapLines = 0;
  for (var li = 0; li < lines.length; li++) {
    final List<_CharItem> l = lines[li];
    for (var k = 1; k < l.length; k++) {
      if (isCenterGap(l[k - 1].x1, l[k].x0, lineHs[li])) {
        centerGapLines++;
        break;
      }
    }
  }
  final bool useCenterGap = centerGapLines >= 3;
  final out = <Map<String, dynamic>>[];
  for (var li = 0; li < lines.length; li++) {
    final line = lines[li];
    // 切段阈值取本行自己的字高/字号（不取全页中位）：大字行词距本来就宽。
    final double lineH = lineHs[li];
    final double lineEm = lineEms[li];
    final gapTol = math.max(kSpanGapMinPt * scale, lineEm * kSpanGapRatio);
    final folioGap = lineH * kFolioSepGapRatio;
    var seg = <_CharItem>[];
    var segIndex = 0;
    String prefix = '';
    for (final c in line) {
      final gap = seg.isEmpty ? 0.0 : c.x0 - _maxX(seg);
      // 字体族变化也切 span：同 baseline 的正文与 sidebar（不同族）不能并成一个
      // span，否则到块级时只剩一个 span，失去了按族/位置分开的机会。
      // 例外：行首悬挂编号/项目符号（如 p295 学习目标 "7.1" Helvetica + 正文 Palatino
      // 同 baseline、间隔仅 8.4pt）不是 sidebar —— 它是列表标签，必须和正文留在同一
      // span，否则编号列与正文列各自成流（5 条目标正文并成一段、译完只剩 3 行）。
      final bool fontChange =
          seg.isNotEmpty &&
          c.fontFamily.isNotEmpty &&
          seg.last.fontFamily.isNotEmpty &&
          c.fontFamily != seg.last.fontFamily &&
          !_isHangingMarker(seg);
      // 中缝跨越（zmt center-gap）：本段右缘在页中左侧、当前字左缘在页中右侧、间隙大于阈值 → 切。
      final double segRight = seg.isEmpty ? 0.0 : _maxX(seg);
      final bool centerGap =
          useCenterGap && seg.isNotEmpty && isCenterGap(segRight, c.x0, lineH);
      if (seg.isNotEmpty && (gap > gapTol || fontChange || centerGap)) {
        final span = _spanOf(
          seg,
          prefix: prefix,
          scale: scale,
          newSeg: segIndex > 0,
        );
        if (span != null) out.add(span);
        // 行首是纯数字、后面隔着一大段空白：这是「文字层里页码分隔符整段丢失」
        // 的形态（真书 book3 的 p11 有 8 行这样），补一个全角／再接标题。
        prefix =
            segIndex == 0 &&
                gap > folioGap &&
                _isFolioDigits(seg) &&
                !_startsWithSeparator(c)
            ? '／'
            : '';
        segIndex++;
        seg = <_CharItem>[];
      }
      seg.add(c);
    }
    if (seg.isNotEmpty) {
      final span = _spanOf(
        seg,
        prefix: prefix,
        scale: scale,
        newSeg: segIndex > 0,
      );
      if (span != null) out.add(span);
    }
  }
  if (rotChars.isNotEmpty) {
    out.addAll(_rotatedSpans(rotChars, scale));
  }
  return out;
}

/// 竖排（旋转）字符 → span：按方向分列（同列 x 中心相近、y 连续），列内按阅读方向
/// 排序（90：自下向上；-90：自上向下），按轴向间隙补空格；输出 span 带 'rotation' 键。
List<Map<String, dynamic>> _rotatedSpans(
  List<_CharItem> rotChars,
  double scale,
) {
  if (rotChars.isEmpty) return const <Map<String, dynamic>>[];
  // 先按「列」归并（同方向、x 中心在字宽容差内），再在列内按 y 排序分段：
  // 之前用带 epsilon 的比较器先按 cx 再按 y 排序（比较器不满足传递性）导致 y 顺序
  // 来回跳，竖向 gap 检查把 "Percent" 切成 t / ercen / P 三截（实测 p129 探针）。
  final List<List<_CharItem>> columns = <List<_CharItem>>[];
  final List<double> colCx = <double>[];
  final List<int> colRot = <int>[];
  for (final _CharItem c in rotChars) {
    final double cx = (c.x0 + c.x1) / 2;
    final double cw = math.max(1.0, c.x1 - c.x0);
    final double tol = math.max(4.0, cw * 0.9);
    var found = -1;
    for (var i = 0; i < columns.length; i++) {
      if (colRot[i] != c.rotation) continue;
      if ((cx - colCx[i]).abs() <= tol) {
        found = i;
        break;
      }
    }
    if (found < 0) {
      columns.add(<_CharItem>[c]);
      colCx.add(cx);
      colRot.add(c.rotation);
    } else {
      columns[found].add(c);
      final int n = columns[found].length;
      colCx[found] = colCx[found] + (cx - colCx[found]) / n;
    }
  }
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
  for (final List<_CharItem> col in columns) {
    col.sort((a, b) => a.y0.compareTo(b.y0));
    final List<double> adv = <double>[
      for (final _CharItem c in col)
        if ((c.y1 - c.y0) > 0.3) c.y1 - c.y0,
    ]..sort();
    final double medAdv = adv.isEmpty ? 1.0 : adv[adv.length ~/ 2];
    var start = 0;
    for (var i = 1; i <= col.length; i++) {
      final bool cut =
          i == col.length || (col[i].y0 - col[i - 1].y1) > medAdv * 3.0;
      if (!cut) continue;
      final List<_CharItem> seg = col.sublist(start, i);
      start = i;
      if (seg.isEmpty) continue;
      final Map<String, dynamic>? m = _rotatedSpanOf(seg, scale);
      if (m != null) out.add(m);
    }
  }
  return out;
}

int _rotPacked(_CharItem c) {
  final int col = c.fillColor & 0xFFFFFF;
  final int r = (col >> 16) & 0xFF;
  final int g = (col >> 8) & 0xFF;
  final int b = col & 0xFF;
  final int spread = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
  final bool colored = col != 0 && spread > 24;
  if (!colored && !c.bold && !c.italic) return 0;
  return col | (c.bold ? (1 << 24) : 0) | (c.italic ? (1 << 25) : 0);
}

Map<String, dynamic>? _rotatedSpanOf(List<_CharItem> seg, double scale) {
  if (seg.isEmpty) return null;
  final bool up = seg.first.rotation > 0;
  final List<_CharItem> cs = List<_CharItem>.of(seg)
    ..sort((a, b) {
      // 90°（自下向上读）：y0 大（靠下）的在前；-90°：y0 小的在前。
      return up ? b.y0.compareTo(a.y0) : a.y0.compareTo(b.y0);
    });
  final List<double> adv = <double>[
    for (final _CharItem c in cs)
      if ((c.y1 - c.y0) > 0.3) c.y1 - c.y0,
  ]..sort();
  final double medAdv = adv.isEmpty ? 1.0 : adv[adv.length ~/ 2];
  final double wordGap = medAdv * 0.28;
  final List<int> units = <int>[];
  final List<int> packedList = <int>[];
  for (var i = 0; i < cs.length; i++) {
    if (i > 0) {
      final _CharItem prev = cs[i - 1];
      final _CharItem curC = cs[i];
      final double gap = up ? (prev.y0 - curC.y1) : (curC.y0 - prev.y1);
      if (gap > wordGap) {
        units.add(0x20);
        packedList.add(0);
      }
    }
    final int cu = _cleanTextUnit(cs[i].codeUnit);
    if (cu < 0) continue;
    units.add(cu);
    packedList.add(_rotPacked(cs[i]));
  }
  if (units.isEmpty) return null;
  final String text = String.fromCharCodes(units);
  if (text.trim().isEmpty) return null;
  final List<List<int>> runs = <List<int>>[];
  var runStart = 0;
  var runPacked = packedList[0];
  for (var i = 1; i <= packedList.length; i++) {
    if (i == packedList.length || packedList[i] != runPacked) {
      if (runPacked != 0 && i > runStart) {
        runs.add(<int>[runStart, i, runPacked]);
      }
      if (i < packedList.length) {
        runStart = i;
        runPacked = packedList[i];
      }
    }
  }
  double minX = cs.first.x0;
  double maxX = cs.first.x1;
  double minY = cs.first.y0;
  double maxY = cs.first.y1;
  final Map<int, int> colorCount = <int, int>{};
  var boldN = 0;
  var italicN = 0;
  for (final _CharItem c in cs) {
    if (c.x0 < minX) minX = c.x0;
    if (c.x1 > maxX) maxX = c.x1;
    if (c.y0 < minY) minY = c.y0;
    if (c.y1 > maxY) maxY = c.y1;
    if (c.fillColor != 0) {
      colorCount[c.fillColor] = (colorCount[c.fillColor] ?? 0) + 1;
    }
    if (c.bold) boldN++;
    if (c.italic) italicN++;
  }
  var domColor = 0;
  var bestCount = 0;
  colorCount.forEach((int k, int v) {
    if (v > bestCount) {
      bestCount = v;
      domColor = k;
    }
  });
  final List<double> sizes = <double>[
    for (final _CharItem c in cs)
      if (c.fontSize > 0) c.fontSize,
  ]..sort();
  final double sizePt = sizes.isNotEmpty
      ? sizes[sizes.length ~/ 2]
      : medAdv / scale * 0.75;
  double? basePt;
  for (final _CharItem c in cs) {
    if (c.baselinePx.isFinite) {
      basePt = c.baselinePx / scale;
      break;
    }
  }
  int _minRotOrder = 1 << 30;
  for (final c in cs) {
    if (c.order < _minRotOrder) _minRotOrder = c.order;
  }
  return <String, dynamic>{
    'text': text,
    if (runs.isNotEmpty) 'runs': runs,
    if (_minRotOrder < (1 << 30)) 'order': _minRotOrder,
    'bbox_px': <double>[
      _round2(minX),
      _round2(minY),
      _round2(maxX),
      _round2(maxY),
    ],
    'conf': 1.0,
    'color': domColor,
    'bold': boldN * 2 > cs.length,
    'italic': italicN * 2 > cs.length,
    'size_pt': sizePt,
    if (basePt != null) 'baseline_pt': basePt,
    'font': cs.first.fontFamily,
    'rotation': up ? 90 : -90,
    'new_seg': true,
  };
}

double _maxX(List<_CharItem> seg) {
  var m = seg.first.x1;
  for (final c in seg) {
    if (c.x1 > m) m = c.x1;
  }
  return m;
}

/// 这段字符是不是「行首印刷页码」：1-4 位纯数字（半角或全角）。
bool _isFolioDigits(List<_CharItem> seg) {
  if (seg.isEmpty || seg.length > 4) return false;
  for (final c in seg) {
    final cp = c.codeUnit;
    final isDigit =
        (cp >= 0x30 && cp <= 0x39) || (cp >= 0xFF10 && cp <= 0xFF19);
    if (!isDigit) return false;
  }
  return true;
}

/// 下一个片段是不是已经带分隔符（避免补成 '98／／第…'）。
bool _startsWithSeparator(_CharItem c) => _separatorChars.contains(c.codeUnit);

/// 行首悬挂标签（"7.1" / "2." / "(a)" / "•" / "IV." 等）：有的 PDF 用 Helvetica/Symbol
/// 排编号、Palatino 排正文，同 baseline；按字体族切 span 会把编号和正文拆成两列。
bool _isHangingMarker(List<_CharItem> seg) {
  if (seg.isEmpty || seg.length > 8) return false;
  final String t = String.fromCharCodes(<int>[
    for (final _CharItem c in seg) c.codeUnit,
  ]).trim();
  if (t.isEmpty || t.length > 8) return false;
  return RegExp(
    r'^(?:[•·●○◦▪▫■□◆◇※§¶\-–—*+]|'
    r'\(?\d{1,2}(?:\.\d{1,2})*[.)]?|'
    r'\(?[A-Za-z]\)|[A-Za-z][.)]|'
    r'[ivxlcdmIVXLCDM]{1,4}[.)])$',
  ).hasMatch(t);
}

/// PDF 文字层软连字符/断词标记常是控制字符（实测 p17 "compara\x02 tive"、p31 "popu\x02"）：
/// 0x02/0xAD → '-'（交给 _joinStyleText 的跨行连字符合并逻辑），其余控制字符丢弃（-1）。
int _cleanTextUnit(int u) {
  if (u == 0x02 || u == 0xAD) return 0x2D;
  if (u < 0x20 && u != 0x09 && u != 0x0A && u != 0x0D) return -1;
  if (u == 0x7F) return -1;
  return u;
}

Map<String, dynamic>? _spanOf(
  List<_CharItem> seg, {
  String prefix = '',
  double scale = 1.0,
  bool newSeg = false,
}) {
  // 词距/切段按段内字高的中位算（不用第一个字：段首可能是 drop cap 大 S，
  // 高 34pt 时词距阈值会被拉到 9.5pt，后面单词之间的空格全部消失）。
  final hs = <double>[];
  for (final c in seg) {
    final h = (c.y1 - c.y0).abs();
    if (h > 0.05) hs.add(h);
  }
  hs.sort();
  final segH = hs.isEmpty ? 0.0 : hs[hs.length ~/ 2];
  final double tallLim = segH > 0 ? segH * 1.8 : double.infinity;
  var minX = seg.first.x0;
  var maxX = seg.first.x1;
  var minY = double.infinity;
  var maxY = -double.infinity;
  var anyY = false;
  for (final c in seg) {
    if (c.x0 < minX) minX = c.x0;
    if (c.x1 > maxX) maxX = c.x1;
    final h = (c.y1 - c.y0).abs();
    if (hs.isEmpty || h <= tallLim) {
      if (c.y0 < minY) minY = c.y0;
      if (c.y1 > maxY) maxY = c.y1;
      anyY = true;
    }
  }
  if (!anyY) {
    minY = seg.first.y0;
    maxY = seg.first.y1;
  }
  final units = <int>[];
  // 字符级样式段（与 units 同步）：颜色/粗体/斜体逐字符保留，不再只取整段众数。
  // 对照 PaperBridge ShowOp：同一行里「■ 蓝色方块 + 蓝色标题 + 黑色副题」、列表项
  // 「红色 7.1 + 黑色正文」都必须保留各自的样式，否则译文只剩一种颜色。
  final List<List<int>> spanRuns = <List<int>>[];
  var curRunPacked = 0;
  var curRunStart = 0;
  int packedOfChar(_CharItem c) {
    final int col = c.fillColor & 0xFFFFFF;
    final int r = (col >> 16) & 0xFF;
    final int g = (col >> 8) & 0xFF;
    final int b = col & 0xFF;
    final int spread =
        math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
    final bool colored = col != 0 && spread > 24;
    if (!colored && !c.bold && !c.italic) return 0;
    return col | (c.bold ? (1 << 24) : 0) | (c.italic ? (1 << 25) : 0);
  }

  void noteStyle(int unitIndex, _CharItem? owner) {
    final int packed = owner == null ? 0 : packedOfChar(owner);
    if (unitIndex == 0) {
      curRunStart = 0;
      curRunPacked = packed;
      return;
    }
    if (packed != curRunPacked) {
      if (curRunPacked != 0 && unitIndex > curRunStart) {
        spanRuns.add(<int>[curRunStart, unitIndex, curRunPacked]);
      }
      curRunStart = unitIndex;
      curRunPacked = packed;
    }
  }

  // 词间空格：逐个字符看「与上一个字符的 x 间隔」，超过 [kWordSpaceEm] em 就补一个空格。
  //
  // 为什么必须补：`FPDFText_GetUnicode` 里空格是**真实字符**，但上面收集字符时
  // 用 `_isWhitespace` 把它跳过了（隐形文字层的空格框常常退化，留着会污染行聚类）。
  // 跳过之后 `of geography` 拼成 `ofgeography` —— 翻译器和阅读器都会把它当一个词。
  // 参考实现（pdfminer）保留空格字符，所以没有这个问题。
  //
  // 0.28 em 是排版常识值：西文词间空格 0.25-0.33 em，中文字间连排接近 0。
  // 切段阈值是 0.6 em（kSpanGapRatio），所以这里不会和「切段」打架。
  final wordGap = segH > 0 ? segH * kWordSpaceEm : 0.0;
  _CharItem? prev;
  bool prevTall = false;
  for (final c in seg) {
    // drop cap（大 S）后面不补词间空格：S 的框宽到下一字母只有 ~1pt 的缝，
    // 但按 6.5pt 字的词距阈值去量会被误判成空格 → "S ome"。
    // 两个数字之间不补空格：目录页码「110」在文字层里字距被撑到 0.5em 左右，
    // 补成 "1 10" 后 ToC 的 ^\d{1,4}$ 认不出来 → 该行判成「没有页码」，
    // 后续无页码子条目全并进上一块、整段挤成一行（图2 框住的条目）。
    final double dx = prev == null ? 0.0 : c.x0 - prev.x1;
    final bool pDigit =
        prev != null && prev.codeUnit >= 0x30 && prev.codeUnit <= 0x39;
    final bool cDigit = c.codeUnit >= 0x30 && c.codeUnit <= 0x39;
    final bool digitPair = pDigit && cDigit;
    // 编号里的标点：'1' + '.'、'1' + ')'、'.' + '1'（学习目标 "1.1" 在这些页的字距
    // 被撑开，旧规则会补成 "1 .1" → 分级编号正则会话/段落切分全不认 → 1.1–1.7
    // 七条目标被并成一个 8 行大段（用户截图：列表结构丢失））。同页 ToC 页码仍靠
    // digitPair 规则合并。
    final bool numPunct =
        prev != null &&
        ((pDigit &&
                (c.codeUnit == 0x2E ||
                    c.codeUnit == 0x2C ||
                    c.codeUnit == 0x3A ||
                    c.codeUnit == 0x29)) ||
            ((prev.codeUnit == 0x2E ||
                    prev.codeUnit == 0x29 ||
                    prev.codeUnit == 0x2D) &&
                cDigit));
    if (prev != null &&
        !prevTall &&
        wordGap > 0 &&
        dx > wordGap &&
        !((digitPair || numPunct) && dx <= segH * 0.85)) {
      noteStyle(units.length, prev);
      units.add(0x20);
    }
    final int cu = _cleanTextUnit(c.codeUnit);
    if (cu >= 0) {
      noteStyle(units.length, c);
      units.add(cu);
    }
    prev = c;
    prevTall = (c.y1 - c.y0).abs() > tallLim;
  }
  if (curRunPacked != 0 && units.length > curRunStart) {
    spanRuns.add(<int>[curRunStart, units.length, curRunPacked]);
  }
  final text = prefix + String.fromCharCodes(units);
  final List<List<int>> textRuns = <List<int>>[
    if (prefix.isNotEmpty)
      for (final r in spanRuns)
        <int>[r[0] + prefix.length, r[1] + prefix.length, r[2]]
    else
      ...spanRuns,
  ];
  if (text.trim().isEmpty) return null;
  // 字符级样式汇总到 span：填充色取众数（出现最多的那个颜色），粗/斜过半。
  final colorCount = <int, int>{};
  var boldN = 0;
  var italicN = 0;
  for (final c in seg) {
    if (c.fillColor != 0) {
      colorCount[c.fillColor] = (colorCount[c.fillColor] ?? 0) + 1;
    }
    if (c.bold) boldN++;
    if (c.italic) italicN++;
  }
  var domColor = 0;
  var bestCount = 0;
  colorCount.forEach((k, v) {
    if (v > bestCount) {
      bestCount = v;
      domColor = k;
    }
  });
  int _minOrder = 1 << 30;
  for (final c in seg) {
    if (c.order < _minOrder) _minOrder = c.order;
  }
  final outMap = <String, dynamic>{
    'text': text,
    if (_minOrder < (1 << 30)) 'order': _minOrder,
    if (newSeg) 'new_seg': true,
    if (textRuns.isNotEmpty) 'runs': textRuns,
    'bbox_px': <double>[
      _round2(minX),
      _round2(minY),
      _round2(maxX),
      _round2(maxY),
    ],
    // 文字层没有 OCR 置信度；给 1.0 表示「这是真值」，排序/筛选逻辑不因缺键而崩。
    'conf': 1.0,
    // 字符级富文本属性（照 PaperBridge ShowOp）：颜色 + 粗体 + 斜体。
    'color': domColor,
    'bold': boldN * 2 > seg.length,
    'italic': italicN * 2 > seg.length,
    // 段首是超大字形（drop cap）：块合并时它的 x0 不能当成栏左边界（否则下一行
    // 会被误判成「首行缩进的新段」而断块，Preface 每行一块、整段丢失）。
    if (seg.isNotEmpty &&
        segH > 0 &&
        (seg.first.y1 - seg.first.y0).abs() > tallLim)
      'dropcap': true,
  };
  final List<double> emsPt = <double>[
    for (final c in seg)
      if (c.fontSize > 0) c.fontSize,
  ]..sort();
  final double sizePt = emsPt.isEmpty ? 0.0 : emsPt[emsPt.length ~/ 2];
  if (sizePt > 0) outMap['size_pt'] = sizePt;
  // 行基线（pt，页内 y 向下）：消费方（blocksFromSpans 行聚簇等）按它归行，
  // 不再用 bbox 重叠（紧行距小字会交错）。
  final List<double> bases = <double>[
    for (final c in seg)
      if (c.baselinePx.isFinite) c.baselinePx / scale,
  ]..sort();
  if (bases.isNotEmpty) {
    outMap['baseline_pt'] = _round2(bases[bases.length ~/ 2]);
  }
  // 字体族（字符数加权众数）：消费方按族切行/切段（sidebar vs 正文）。
  final Map<String, int> famW = <String, int>{};
  for (final c in seg) {
    if (c.fontFamily.isEmpty) continue;
    famW[c.fontFamily] = (famW[c.fontFamily] ?? 0) + 1;
  }
  if (famW.isNotEmpty) {
    String top = '';
    var topN = 0;
    famW.forEach((k, v) {
      if (v > topN) {
        topN = v;
        top = k;
      }
    });
    if (top.isNotEmpty) outMap['font'] = top;
  }
  return outMap;
}
