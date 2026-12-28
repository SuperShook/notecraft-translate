// ocr/translate/pdf_export.dart
// 导出态：把一页的渲染计划写进 PDF（白矩形涂白 + 真字体可见译文 + 保留装饰）。
//
// 三条约束（实施指导 §6）：
//   1. 只盖「文字块」的矩形，图/表线/公式躺在原页内容里，一动不动 → 装饰不丢
//   2. 译文用**真字体**（合成字体的字形是实心矩形，可见时会画成黑块）
//   3. 保存用 FPDF_SaveAsCopy 全量写，导出后可直接打开，不需要二次翻译
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import '../rgb_image.dart';
import '../translate_block.dart';
import '../../pdf/native_font_size.dart' show pageUserSpaceRectOfDisplayBox;
import '../../pdf/pdfium_ffi.dart';
import '../../pdf/pdfium_gate.dart';
import '../../pdf/render.dart' show renderPdfPageToRgb;
import '../../pdf/text_layer.dart' show loadCidTrueTypeFont;
import '../../pdf/text_spans.dart' show pdfPageCount;
import '../../pdf/content_text_removal.dart';
import '../../pdf/latin_metrics.dart';
import '../../pdf/ttf_subset.dart';
import 'translated_layout.dart';
import 'page_render_plan.dart';
import 'visual_profile.dart';

/// 同一行里按字体族切开的一个 run。
class FontRun {
  FontRun(this.text, this.latin);
  final String text;
  final bool latin;

  /// 这个 run 在 [fontSize] 下的宽度（pt）。
  ///
  /// 拉丁用 Helvetica 的 AFM 宽度；非拉丁按全角 1em（中文等宽）。
  double widthPt(double fontSize) {
    if (latin) return helveticaWidthPt(text, fontSize);
    return text.runes.length * fontSize;
  }

  @override
  String toString() => (latin ? 'L' : 'C') + ':' + text;
}

/// 把一行文本按「能否由拉丁标准字体排」切成 run。
///
/// [allowLatin] 为 false（内置字体加载失败）时整行一个 run，退回单字体。
List<FontRun> splitFontRuns(String text, bool allowLatin) {
  if (!allowLatin) return <FontRun>[FontRun(text, false)];
  final out = <FontRun>[];
  final buf = StringBuffer();
  var curLatin = false;
  var started = false;
  for (final cp in text.runes) {
    final lat = isLatinStdCodePoint(cp);
    if (!started) {
      curLatin = lat;
      started = true;
    } else if (lat != curLatin) {
      out.add(FontRun(buf.toString(), curLatin));
      buf.clear();
      curLatin = lat;
    }
    buf.writeCharCode(cp);
  }
  if (buf.isNotEmpty) out.add(FontRun(buf.toString(), curLatin));
  return out;
}

/// 成品渲染实际使用的字宽量尺：拉丁 run 用 PDF 内置 Helvetica（[FontRun.widthPt]），
/// 其余按 1em（嵌入中文字体全角等宽）。
///
/// buildRenderPlan 默认的 textWidthPt 来自 simhei 静态表，ASCII 一律 0.5em；但
/// renderTranslatedPagePdf 会把 ASCII 切给 Helvetica（数字 0.556em、字母更宽）→
/// 排版按 0.5em 折行，实际画出时行宽超框（手动编辑一长串数字时尤其明显：整行
/// 越出原块框、压进邻栏）。这里按渲染器同一套分流规则量宽，保证 plan 行宽不越框。
double renderFontWidthPt(String text, double fontSize) {
  var w = 0.0;
  for (final FontRun run in splitFontRuns(text, true)) {
    w += run.widthPt(fontSize);
  }
  return w;
}

/// 一页写了多少东西。
class ExportPageResult {
  const ExportPageResult({
    required this.whiteouts,
    required this.lines,
    required this.failed,
  });
  final int whiteouts;
  final int lines;
  final int failed;

  @override
  String toString() =>
      '涂白 ' +
      whiteouts.toString() +
      '，译文 ' +
      lines.toString() +
      ' 行，失败 ' +
      failed.toString();
}

/// 把 [PageRenderPlan] 写进 PDF 的一页。
class PdfTranslateExporter {
  PdfTranslateExporter({
    required PdfiumFfi engine,
    required Uint8List fontBytes,
  }) : _engine = engine,
       _fontBytes = fontBytes;

  final PdfiumFfi _engine;
  final Uint8List _fontBytes;
  pdfium.FPDF_FONT? _font;
  pdfium.FPDF_DOCUMENT? _fontDoc;

  /// 拉丁标准字体（PDF 内置 Helvetica），null 表示加载失败、退回单字体。
  pdfium.FPDF_FONT? _latinFont;
  bool _latinTried = false;

  /// 写一页。
  ///
  /// [pageHeightPt] 是页面高度（pt）。渲染计划的坐标是「左上原点、y 向下」，
  /// 而 PDF 是「左下原点、y 向上」，所以这里翻一次 y —— **只翻一次，别在别处再翻**。
  ExportPageResult stampPage({
    required pdfium.FPDF_DOCUMENT doc,
    required pdfium.FPDF_PAGE page,
    required PageRenderPlan plan,
    required double pageHeightPt,
  }) {
    final api = _engine.api;
    final font = _ensureFont(doc);
    var whiteouts = 0;
    var lines = 0;
    var failed = 0;

    // CropBox 原点偏移：pdfium 的显示坐标（FPDFText_GetCharBox / spans / plan）以
    // CropBox 左上角为 (0,0)；PDF 用户空间的 (0,0) 却是 MediaBox 原点。很多书的
    // CropBox 原点不是 0（本书 p7: crop=[55.74, 25.14, 559.02, 709.5]）→ 若直接拿
    // 显示坐标当用户坐标写，整页文字/白涂都会偏 (−55.74, +25.14)：看起来「歪 +
    // 有些原文字没盖住」。这里补上偏移。
    double cropLeft = 0;
    double cropBottom = 0;
    {
      final Pointer<Float> cl = calloc<Float>();
      final Pointer<Float> cb = calloc<Float>();
      final Pointer<Float> cr = calloc<Float>();
      final Pointer<Float> ct = calloc<Float>();
      try {
        if (api.FPDFPage_GetCropBox(page, cl, cb, cr, ct) != 0) {
          cropLeft = cl.value;
          cropBottom = cb.value;
        }
      } finally {
        calloc.free(cl);
        calloc.free(cb);
        calloc.free(cr);
        calloc.free(ct);
      }
    }

    // 1) 涂白
    for (final w in plan.whiteouts) {
      final b = w.bboxPt;
      if (b.length != 4) continue;
      final grid = w.gridRgb;
      if (grid != null &&
          grid.length == kBackgroundGridCols * kBackgroundGridRows) {
        // 扫描页：用采样到的 4×4 局部背景补丁拼出明暗渐变（不是一块实心色）。
        final bw = (b[2] - b[0]) / kBackgroundGridCols;
        final bh = (b[3] - b[1]) / kBackgroundGridRows;
        var ok = true;
        for (var r = 0; r < kBackgroundGridRows && ok; r++) {
          for (var c = 0; c < kBackgroundGridCols && ok; c++) {
            final x0 = b[0] + c * bw;
            final y0 = b[1] + r * bh;
            ok = _insertFillRect(
              api,
              page,
              pageHeightPt,
              x0,
              y0,
              x0 + bw,
              y0 + bh,
              grid[r * kBackgroundGridCols + c],
              cropLeft: cropLeft,
              cropBottom: cropBottom,
            );
          }
        }
        if (ok) {
          whiteouts += 1;
        } else {
          failed += 1;
        }
        continue;
      }
      if (_insertFillRect(
        api,
        page,
        pageHeightPt,
        b[0],
        b[1],
        b[2],
        b[3],
        w.fillRgb ?? 0xFFFFFF,
        cropLeft: cropLeft,
        cropBottom: cropBottom,
      )) {
        whiteouts += 1;
      } else {
        failed += 1;
      }
    }

    // 2) 画译文（真字体，可见）
    //
    // **按字符类型拆 run**：拉丁字符用 PDF 内置 Helvetica、其余用嵌入的中文字体。
    // 参考实现（PDFMathTranslate）就是这么做的：`tiro`(Times-Roman, 内置)
    // 与 `noto`(嵌入) 两套字体，逐字累加 adv 推进 x。
    //
    // 不拆的话，中文字体把拉丁字母一律按 0.5em 排（等宽），i / l 这类窄字母
    // 周围空一大块，渲染成「checkpoi nt」「moni tors」。实测 simhei 的拉丁
    // advance 全是 500/1000，而 Helvetica 的 'i'=222、'm'=833。
    final latinFont = _ensureLatinFont(doc);
    if (font != nullptr) {
      for (final t in plan.texts) {
        var cursorX = t.x;
        // 富文本：有 <sN> 样式段就逐段画（颜色/粗体），否则走整行单色旧路径。
        final List<TextRun> segs =
            t.segments ?? <TextRun>[TextRun(text: t.text)];
        for (final TextRun seg in segs) {
          final int segColor = seg.color != 0
              ? seg.color
              : (t.textRgb ?? 0x000000);
          for (final run in splitFontRuns(seg.text, latinFont != nullptr)) {
            final useFont = run.latin ? latinFont! : font;
            final obj = api.FPDFPageObj_CreateTextObj(doc, useFont, t.fontSize);
            if (obj == nullptr) {
              failed += 1;
              continue;
            }
            var ok = false;
            try {
              api.FPDFPageObj_SetFillColor(
                obj,
                (segColor >> 16) & 0xFF,
                (segColor >> 8) & 0xFF,
                segColor & 0xFF,
                255,
              );
              if (!_setText(api, obj, run.text)) {
                failed += 1;
                continue;
              }
              // 斜体：没有斜体中文字体 → 用 shear（c=0.21，约 12°）把字形向右歪。
              final double shear = seg.italic ? 0.21 : 0.0;
              final double ay0 = pageHeightPt - t.baselineY + cropBottom;
              final double ax0 = t.x + cropLeft;
              final double adv = cursorX - t.x;
              final List<double> m;
              if (t.rotationDeg > 0) {
                // 竖排 90° CCW（自下向上读）：基线沿 PDF +y，字顶朝 -x；R*S → [0,1,-1,shear]
                m = <double>[0, 1, -1, shear, ax0, ay0 + adv];
              } else if (t.rotationDeg < 0) {
                // 竖排 -90°（自上向下读）：基线沿 PDF -y，字顶朝 +x
                m = <double>[0, -1, 1, -shear, ax0, ay0 - adv];
              } else {
                m = <double>[1, 0, shear, 1, cursorX + cropLeft, ay0];
              }
              if (!_setMatrix(api, obj, m)) {
                failed += 1;
                continue;
              }
              if (seg.bold) {
                // 没有粗体中文字体 → 用填充+描边模拟粗体（描边色同字色，宽度按字号）。
                api.FPDFPageObj_SetStrokeColor(
                  obj,
                  (segColor >> 16) & 0xFF,
                  (segColor >> 8) & 0xFF,
                  segColor & 0xFF,
                  255,
                );
                // 小字号（目录 8pt 条目）之前只有 0.3pt：150dpi 下约 0.6px，抗锯齿后几乎
                // 看不出加粗（用户截图「一半粗体消失」）。按字号的 4.5% 且下限 0.42pt。
                final double sw = t.fontSize * 0.045 < 0.42
                    ? 0.42
                    : t.fontSize * 0.045;
                api.FPDFPageObj_SetStrokeWidth(obj, sw);
                api.FPDFTextObj_SetTextRenderMode(
                  obj,
                  pdfium.FPDF_TEXT_RENDERMODE.FPDF_TEXTRENDERMODE_FILL_STROKE,
                );
              } else {
                api.FPDFTextObj_SetTextRenderMode(
                  obj,
                  pdfium.FPDF_TEXT_RENDERMODE.FPDF_TEXTRENDERMODE_FILL,
                );
              }
              if (api.FPDFPage_InsertObject(page, obj) == 0) {
                failed += 1;
                continue;
              }
              ok = true;
              lines += 1;
            } finally {
              if (!ok) api.FPDFPageObj_Destroy(obj);
            }
            cursorX += run.widthPt(t.fontSize);
          }
        }
      }
    } else {
      failed += plan.texts.length;
    }

    // 3) 让新对象进入内容流。
    api.FPDFPage_GenerateContent(page);
    return ExportPageResult(whiteouts: whiteouts, lines: lines, failed: failed);
  }

  /// 加载 PDF 内置 Helvetica（标准 14 字体，不嵌字体数据）。
  ///
  /// 加载失败返回 null，调用方退回「全部用中文字体」—— 字距会难看，但不会崩。
  pdfium.FPDF_FONT? _ensureLatinFont(pdfium.FPDF_DOCUMENT doc) {
    if (_latinTried && _fontDoc == doc) return _latinFont;
    _latinTried = true;
    _fontDoc = doc;
    const n = 'Helvetica';
    // 长度必须 n.length+1（含结尾 NUL）。写成固定 8 会缓冲区溢出并让进程直接死掉。
    final name = calloc<Uint8>(n.length + 1);
    try {
      for (var i = 0; i < n.length; i++) {
        name[i] = n.codeUnitAt(i);
      }
      name[n.length] = 0;
      final f = _engine.api.FPDFText_LoadStandardFont(doc, name.cast());
      _latinFont = f == nullptr ? null : f;
      return _latinFont;
    } finally {
      calloc.free(name);
    }
  }

  /// 整本文档共用一个字体对象。
  pdfium.FPDF_FONT _ensureFont(pdfium.FPDF_DOCUMENT doc) {
    final cached = _font;
    if (cached != null && _fontDoc == doc) return cached;
    final f = loadCidTrueTypeFont(_engine, doc, _fontBytes);
    _font = f;
    _fontDoc = doc;
    return f;
  }

  /// 填一个实心矩形（页面坐标：pt、左上原点、y 向下）。
  ///
  /// 坑：FPDFPageObj_CreateNewRect 的参数是 (x, y, width, height)，
  /// **不是** (left, bottom, right, top)。
  /// 关键：CreateNewRect 建的是**路径对象**，默认「不填充也不描边」——
  /// 不调 SetDrawMode 的话白块根本不会画出来（原文直接叠在译文上）。
  bool _insertFillRect(
    pdfium.PDFium api,
    pdfium.FPDF_PAGE page,
    double pageHeightPt,
    double x0,
    double y0,
    double x1,
    double y1,
    int rgb, {
    double cropLeft = 0,
    double cropBottom = 0,
  }) {
    final rect = api.FPDFPageObj_CreateNewRect(
      x0 + cropLeft, // x（补 CropBox 左偏移）
      pageHeightPt - y1 + cropBottom, // y（PDF 左下原点 + CropBox 底偏移）
      x1 - x0, // width
      y1 - y0, // height
    );
    if (rect == nullptr) return false;
    var ok = false;
    try {
      api.FPDFPath_SetDrawMode(
        rect,
        1, // FPDF_FILLMODE_ALTERNATE（even-odd）
        0, // 不描边：描边了会在块边留灰框
      );
      api.FPDFPageObj_SetFillColor(
        rect,
        (rgb >> 16) & 0xFF,
        (rgb >> 8) & 0xFF,
        rgb & 0xFF,
        255,
      );
      if (api.FPDFPage_InsertObject(page, rect) == 0) return false;
      ok = true;
      return true;
    } finally {
      if (!ok) api.FPDFPageObj_Destroy(rect);
    }
  }

  bool _setText(pdfium.PDFium api, pdfium.FPDF_PAGEOBJECT obj, String text) {
    // FPDFText_SetText 要 UTF-16LE。Dart String 本身就是 UTF-16 码元。
    final units = text.codeUnits;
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
}

/// 导出结果。
class ExportResult {
  const ExportResult({
    required this.pages,
    required this.whiteouts,
    required this.lines,
    required this.failed,
    required this.outPath,
    required this.bytes,
  });
  final int pages;
  final int whiteouts;
  final int lines;
  final int failed;
  final String outPath;
  final int bytes;

  @override
  String toString() =>
      '导出 ' +
      outPath +
      '（' +
      (bytes / 1024).toStringAsFixed(1) +
      ' KB）：' +
      pages.toString() +
      ' 页，涂白 ' +
      whiteouts.toString() +
      ' 块，译文 ' +
      lines.toString() +
      ' 行，失败 ' +
      failed.toString();
}

/// 把译文写进原 PDF，另存为新文件。
///
/// 这是用户要的「另存为」：导出后直接打开就是译好的版面，不需要二次翻译。
///
/// [blocks] 里带 [TranslateBlock.translatedText] 的块才会被涂白并重写；
/// 没译的块原样保留（只译一部分时页面仍然可读）。
///
/// [fontBytes] 必须是**含真实字形**的 TTF/OTF。合成字体（`ttf_builder.dart`）
/// 的字形是实心矩形 —— 隐形时无影响，可见时会画成黑块。
ExportResult exportTranslatedPdf({
  required PdfiumFfi engine,
  required String srcPath,
  required String outPath,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  double lineHeightRatio = 1.25,
  TextFitOptions fitOptions = const TextFitOptions(),
  double fontScale = 1.0,

  /// 块的 bboxPx 是在哪个 dpi 下取的（采样颜色要把框缩放到采样图口径）。
  double dpi = 200.0,

  /// 哪些页是扫描页（blocks 来自 OCR）：这些页的涂白用 4×4 局部背景补丁
  /// （明暗渐变）而不是单色块。null/空 = 全部按原生页（单色）。
  Set<int>? scanPages,
}) => withPdfiumGate(
  () => _exportTranslatedPdf(
    engine: engine,
    srcPath: srcPath,
    outPath: outPath,
    blocks: blocks,
    fontBytes: fontBytes,
    lineHeightRatio: lineHeightRatio,
    fitOptions: fitOptions,
    dpi: dpi,
    scanPages: scanPages,
    fontScale: fontScale,
  ),
);

ExportResult _exportTranslatedPdf({
  required PdfiumFfi engine,
  required String srcPath,
  required String outPath,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  double lineHeightRatio = 1.25,
  TextFitOptions fitOptions = const TextFitOptions(),
  double dpi = 200.0,
  Set<int>? scanPages,
  double fontScale = 1.0,
}) {
  final api = engine.api;
  // 1) 先按页算渲染计划。计划只含「可翻译**且有译文**」的块（没译出的块保留原文、
  //    不涂白）、以及它们采样到的背景色/文字色。后面删字和画字共用这一份。
  final plans = <int, PageRenderPlan>{};
  final totalPages = pdfPageCount(srcPath);
  for (var i = 0; i < totalPages; i++) {
    final pageBlocks = blocks.where((b) => b.page == i).toList();
    if (pageBlocks.isEmpty) continue;
    final colors = _samplePageColors(
      srcPath,
      i,
      pageBlocks,
      dpi,
      scanPage: scanPages?.contains(i) ?? false,
    );
    final plan = buildRenderPlan(
      page: i,
      blocks: pageBlocks,
      lineHeightRatio: lineHeightRatio,
      fitOptions: fitOptions,
      colors: colors,
      fontScale: fontScale,
      measureWidth: renderFontWidthPt,
    );
    if (!plan.isEmpty) plans[i] = plan;
  }
  if (plans.isEmpty) {
    // 一个块都没译出来：原样另存（不动内容流，原文字全保留）。
    final same = File(srcPath).readAsBytesSync();
    File(outPath).writeAsBytesSync(same);
    return ExportResult(
      pages: 0,
      whiteouts: 0,
      lines: 0,
      failed: 0,
      outPath: outPath,
      bytes: same.length,
    );
  }

  // 2) 照 retain-pdf 的 source_cleanup：只删**落在涂白框里**的原文字元素
  //    （按框删，不是整页删）。公式/表格/页眉脚注/没译出的块原样留在页上；
  //    图片（Do）和线条（re/S/f）本来就不动。
  final stripDisplay = <int, List<List<double>>>{
    for (final e in plans.entries)
      e.key: <List<double>>[for (final w in e.value.whiteouts) w.bboxPt],
  };
  // 保留块：不在涂白里的块（没译出的可翻译块 + 不可翻译块 + 拟合跳过的块）。
  // 它们的原文不能误删 —— 特别是一行文字元素横跨「译了的半行 + 没译的半行」时。
  final keepDisplay = <int, List<List<double>>>{};
  for (final b in blocks) {
    final translated =
        b.kind.translatable && (b.translatedText?.trim().isNotEmpty ?? false);
    if (translated) continue;
    final box = b.bboxPt;
    if (box == null || box.length != 4) continue;
    if (b.sourceText.trim().isEmpty) continue;
    final pad = (b.fontSizePt ?? 0) * 0.5;
    keepDisplay.putIfAbsent(b.page, () => <List<double>>[]).add(<double>[
      box[0] - pad,
      box[1] - pad,
      box[2] + pad,
      box[3] + pad,
    ]);
  }
  final stripByPage = _displayBoxesInUserSpace(engine, srcPath, stripDisplay);
  final keepByPage = _displayBoxesInUserSpace(engine, srcPath, keepDisplay);
  final stripped = removeOriginalText(
    File(srcPath).readAsBytesSync(),
    stripBoxes: stripByPage,
    keepBoxes: keepByPage,
  );
  // 中间文件写到源文件旁边，用完就删：srcPath 可能在只读书库或 fixtures 里。
  final staged = srcPath + '.ocrpdf-notxt.pdf';
  File(staged).writeAsBytesSync(stripped);

  final nativePath = staged.toNativeUtf8();
  final pdfium.FPDF_DOCUMENT doc;
  try {
    doc = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  } finally {
    calloc.free(nativePath);
  }
  if (doc == nullptr) {
    throw StateError('FPDF_LoadDocument 失败(' + srcPath + ')');
  }

  // 只嵌入译文实际用到的字形：完整 simhei 是 9.29 MB/本，子集化后通常几十到几百 KB。
  // 子集化失败就退回完整字体 —— 宁可用大字体，也不要用一个坏字体。
  final needed = <int>{};
  for (final b in blocks) {
    final t = b.translatedText;
    if (t == null || t.isEmpty) continue;
    needed.addAll(t.runes);
  }
  final subset = subsetTrueType(fontBytes, needed);
  final useBytes = subset.bytes ?? fontBytes;
  final exporter = PdfTranslateExporter(engine: engine, fontBytes: useBytes);
  var pages = 0;
  var whiteouts = 0;
  var lines = 0;
  var failed = 0;
  try {
    final pageCount = api.FPDF_GetPageCount(doc);
    for (var i = 0; i < pageCount; i++) {
      final plan = plans[i];
      if (plan == null) continue;
      final page = api.FPDF_LoadPage(doc, i);
      if (page == nullptr) continue;
      try {
        final h = api.FPDF_GetPageHeightF(page);
        final r = exporter.stampPage(
          doc: doc,
          page: page,
          plan: plan,
          pageHeightPt: h,
        );
        pages += 1;
        whiteouts += r.whiteouts;
        lines += r.lines;
        failed += r.failed;
      } finally {
        api.FPDF_ClosePage(page);
      }
    }
    final bytes = _saveDocument(engine, doc);
    File(outPath).writeAsBytesSync(bytes);
    return ExportResult(
      pages: pages,
      whiteouts: whiteouts,
      lines: lines,
      failed: failed,
      outPath: outPath,
      bytes: bytes.length,
    );
  } finally {
    api.FPDF_CloseDocument(doc);
    // 中间文件必须在 CloseDocument **之后**删：Windows 上文档没关时文件还被占用，
    // 之前放在前面，deleteSync 抛异常被 catch 吞掉，中间文件就永久留在书库里了。
    try {
      final f = File(staged);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

/// FPDF_SaveAsCopy 的写盘回调：把每块数据收进 BytesBuilder。
int _writeBlock(
  Pointer<pdfium.FPDF_FILEWRITE_> self,
  Pointer<Void> data,
  int size,
) {
  final sink = _sinks[self.address];
  if (sink == null) return 0;
  if (size > 0) sink.add(data.cast<Uint8>().asTypedList(size));
  return 1;
}

final Map<int, BytesBuilder> _sinks = <int, BytesBuilder>{};

/// 建一个可写的临时目录：优先 systemTemp；失败时退回 exe 同级 transview_tmp/。
/// 这台机器上阅读器进程的 Directory.systemTemp 被拒（PathAccessException errno=5 拒绝访问），
/// 之前 renderTranslatedPagePdf 在这里直接 createTempSync('notecraft_tr_') → 整页排版失败。
Directory _writableTmpDir(String prefix) {
  try {
    return Directory.systemTemp.createTempSync(prefix);
  } catch (_) {
    String base = Directory.current.path;
    try {
      final String exe = Platform.resolvedExecutable;
      final int sep = exe.lastIndexOf(Platform.pathSeparator);
      if (sep > 0) base = exe.substring(0, sep);
    } catch (_) {}
    final Directory root = Directory(
      base + Platform.pathSeparator + 'transview_tmp',
    );
    if (!root.existsSync()) root.createSync(recursive: true);
    return root.createTempSync(prefix);
  }
}

const int _kSaveFlags = 0;

Uint8List _saveDocument(PdfiumFfi engine, pdfium.FPDF_DOCUMENT doc) {
  final builder = BytesBuilder(copy: true);
  final holder = calloc<pdfium.FPDF_FILEWRITE_>();
  final callable =
      NativeCallable<
        Int Function(
          Pointer<pdfium.FPDF_FILEWRITE_>,
          Pointer<Void>,
          UnsignedLong,
        )
      >.isolateLocal(_writeBlock, exceptionalReturn: 0);
  try {
    holder.ref
      ..version = 1
      ..WriteBlock = callable.nativeFunction;
    _sinks[holder.address] = builder;
    if (engine.api.FPDF_SaveAsCopy(doc, holder, _kSaveFlags) == 0) {
      throw StateError('FPDF_SaveAsCopy 失败');
    }
    return builder.takeBytes();
  } finally {
    _sinks.remove(holder.address);
    callable.close();
    calloc.free(holder);
  }
}

/// 每页块框（显示方向 pt）→ 未旋转页用户空间（y 向上，pt）。
///
/// 给 removeOriginalText(stripBoxes:/keepBoxes:) 用；与 PdfContentElement.bounds
/// 同一坐标系。用 pdfium 读页宽高与 /Rotate（宽高是未旋转口径，和 text_spans 一致）。
Map<int, List<List<double>>> _displayBoxesInUserSpace(
  PdfiumFfi engine,
  String srcPath,
  Map<int, List<List<double>>> displayBoxesByPage,
) {
  final out = <int, List<List<double>>>{};
  if (displayBoxesByPage.isEmpty) return out;
  final api = engine.api;
  final nativePath = srcPath.toNativeUtf8();
  final pdfium.FPDF_DOCUMENT doc;
  try {
    doc = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  } finally {
    calloc.free(nativePath);
  }
  if (doc == nullptr) return out;
  try {
    for (final e in displayBoxesByPage.entries) {
      if (e.value.isEmpty) continue;
      final page = api.FPDF_LoadPage(doc, e.key);
      if (page == nullptr) continue;
      try {
        final w = api.FPDF_GetPageWidthF(page);
        final h = api.FPDF_GetPageHeightF(page);
        final crop = calloc<pdfium.FS_RECTF>();
        var cropLeft = 0.0;
        var cropBottom = 0.0;
        try {
          if (api.FPDF_GetPageBoundingBox(page, crop) != 0) {
            cropLeft = crop.ref.left;
            cropBottom = crop.ref.bottom;
          }
        } finally {
          calloc.free(crop);
        }
        final q = api.FPDFPage_GetRotation(page) & 3;
        out[e.key] = <List<double>>[
          for (final box in e.value)
            pageUserSpaceRectOfDisplayBox(
              displayBoxPt: box,
              pageWidthPt: w,
              pageHeightPt: h,
              quarters: q,
              cropLeftPt: cropLeft,
              cropBottomPt: cropBottom,
            ),
        ];
      } finally {
        api.FPDF_ClosePage(page);
      }
    }
  } finally {
    api.FPDF_CloseDocument(doc);
  }
  return out;
}

/// 每块的背景色/文字色采样（页面按 72dpi 渲成小图；失败就返回空表用默认色）。
Map<String, BlockColors> _samplePageColors(
  String srcPath,
  int page,
  List<TranslateBlock> blocks,
  double dpi, {
  bool scanPage = false,
}) {
  final out = <String, BlockColors>{};
  try {
    const double sampleDpi = 72.0;
    final render = renderPdfPageToRgb(
      pdfPath: srcPath,
      pageIndex: page,
      dpi: sampleDpi,
    );
    final img = RgbImage(render.width, render.height, render.rgb);
    final k = dpi > 0 ? sampleDpi / dpi : 1.0;
    for (final b in blocks) {
      if (!b.kind.translatable) continue;
      final t = b.translatedText;
      if (t == null || t.trim().isEmpty) continue;
      final bx = b.bboxPx;
      if (bx.length != 4) continue;
      final box = <double>[bx[0] * k, bx[1] * k, bx[2] * k, bx[3] * k];
      final base = sampleBlockColors(img, box);
      // 扫描页额外采「局部背景补丁」（框外一圈插值的 4×4 网格）。
      final grid = scanPage ? sampleBackgroundGrid(img, box) : null;
      out[b.id] = BlockColors(
        backgroundRgb: base.backgroundRgb,
        // 主文字色优先用 span 级 FPDFText_GetFillColor 的众数（block.textColor）；
        // 72dpi 光栅采样会把细笔画采成浅灰（#999999），只在拿不到时兜底。
        textRgb: b.textColor ?? base.textRgb,
        bgGrid: grid,
      );
    }
  } catch (_) {
    // 采样失败 = 用默认白底黑字，不拦导出。
  }
  return out;
}

/// 生成**单页**译文 PDF 字节（真实文字对象 + 嵌入字体子集；原页矢量/图片保留）。
///
/// 阅读器「译文视图」用它喂真正的 PDF 查看器（pdfrx）：译文页因此和原版 PDF 一样
/// 可拖选/复制、可缩放平移，而不是自绘 Canvas + 覆盖层 Text。
/// 该页没有可画译文时返回 null。
Uint8List? renderTranslatedPagePdf({
  required PdfiumFfi engine,
  required String srcPath,
  required int pageIndex,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  double lineHeightRatio = 1.25,
  TextFitOptions fitOptions = const TextFitOptions(),
  double dpi = 200.0,
  bool scanPage = false,
  double fontScale = 1.0,
  bool closeGaps = false,
}) => withPdfiumGate(
  () => _renderTranslatedPagePdf(
    engine: engine,
    srcPath: srcPath,
    pageIndex: pageIndex,
    blocks: blocks,
    fontBytes: fontBytes,
    lineHeightRatio: lineHeightRatio,
    fitOptions: fitOptions,
    dpi: dpi,
    scanPage: scanPage,
    fontScale: fontScale,
    closeGaps: closeGaps,
  ),
);

Uint8List? _renderTranslatedPagePdf({
  required PdfiumFfi engine,
  required String srcPath,
  required int pageIndex,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  required double lineHeightRatio,
  required TextFitOptions fitOptions,
  required double dpi,
  required bool scanPage,
  double fontScale = 1.0,
  bool closeGaps = false,
}) {
  engine.initLibrary();
  final api = engine.api;
  final pageBlocks = <TranslateBlock>[
    for (final b in blocks)
      if (b.page == pageIndex) b,
  ];
  if (pageBlocks.isEmpty) return null;

  final nativeSrc = srcPath.toNativeUtf8();
  final pdfium.FPDF_DOCUMENT srcDoc;
  try {
    srcDoc = api.FPDF_LoadDocument(nativeSrc.cast(), nullptr);
  } finally {
    calloc.free(nativeSrc);
  }
  if (srcDoc == nullptr) return null;

  pdfium.FPDF_DOCUMENT? oneDoc;
  try {
    // 1) 源页尺寸（pt）→ 计划（与导出一致的 fitter / 页面边界守卫）
    double pageW = 0;
    double pageH = 0;
    final sp = api.FPDF_LoadPage(srcDoc, pageIndex);
    if (sp == nullptr) return null;
    try {
      pageW = api.FPDF_GetPageWidthF(sp);
      pageH = api.FPDF_GetPageHeightF(sp);
    } finally {
      api.FPDF_ClosePage(sp);
    }
    final colors = _samplePageColors(
      srcPath,
      pageIndex,
      pageBlocks,
      dpi,
      scanPage: scanPage,
    );
    final plan = buildRenderPlan(
      page: pageIndex,
      blocks: pageBlocks,
      lineHeightRatio: lineHeightRatio,
      fitOptions: fitOptions,
      colors: colors,
      pageWidth: pageW,
      pageHeight: pageH,
      fontScale: fontScale,
      closeGaps: closeGaps,
      measureWidth: renderFontWidthPt,
    );
    if (plan.isEmpty) return null;

    // 2) 只留这一页：FPDF_CreateNewDocument + FPDF_ImportPagesByIndex
    oneDoc = api.FPDF_CreateNewDocument();
    if (oneDoc == nullptr) return null;
    final idxPtr = calloc<Int>();
    try {
      idxPtr.value = pageIndex;
      if (api.FPDF_ImportPagesByIndex(oneDoc, srcDoc, idxPtr, 1, 0) == 0) {
        return null;
      }
    } finally {
      calloc.free(idxPtr);
    }
    final oneRaw = _saveDocument(engine, oneDoc);
    api.FPDF_CloseDocument(oneDoc);
    oneDoc = null;

    // 3) 删落在涂白框里的原文字（保留块保护，与导出口径一致）
    final stripDisplay = <List<double>>[
      for (final w in plan.whiteouts) w.bboxPt,
    ];
    final keepDisplay = <List<double>>[];
    for (final b in blocks) {
      if (b.page != pageIndex) continue;
      final bool translated =
          b.kind.translatable && (b.translatedText?.trim().isNotEmpty ?? false);
      if (translated) continue;
      final box = b.bboxPt;
      if (box == null || box.length != 4) continue;
      if (b.sourceText.trim().isEmpty) continue;
      final double pad = (b.fontSizePt ?? 0) * 0.5;
      keepDisplay.add(<double>[
        box[0] - pad,
        box[1] - pad,
        box[2] + pad,
        box[3] + pad,
      ]);
    }
    final stripUser = _displayBoxesInUserSpace(
      engine,
      srcPath,
      <int, List<List<double>>>{pageIndex: stripDisplay},
    )[pageIndex];
    final keepUser = keepDisplay.isEmpty
        ? null
        : _displayBoxesInUserSpace(engine, srcPath, <int, List<List<double>>>{
            pageIndex: keepDisplay,
          })[pageIndex];
    final stripped = removeOriginalText(
      oneRaw,
      stripBoxes: <int, List<List<double>>>{
        0: stripUser ?? const <List<double>>[],
      },
      keepBoxes: keepUser == null
          ? null
          : <int, List<List<double>>>{0: keepUser},
    );

    // 4) 临时文件必经：pdfium 只从路径加载；写盘后由 PdfTranslateExporter 盖真字
    final tmpDir = _writableTmpDir('notecraft_tr_');
    try {
      final tmp = File(tmpDir.path + Platform.pathSeparator + 'p.pdf');
      tmp.writeAsBytesSync(stripped, flush: true);
      final nativeTmp = tmp.path.toNativeUtf8();
      final pdfium.FPDF_DOCUMENT doc;
      try {
        doc = api.FPDF_LoadDocument(nativeTmp.cast(), nullptr);
      } finally {
        calloc.free(nativeTmp);
      }
      if (doc == nullptr) return null;
      try {
        final needed = <int>{};
        for (final b in pageBlocks) {
          final t = b.translatedText;
          if (t == null || t.isEmpty) continue;
          needed.addAll(t.runes);
        }
        final subset = subsetTrueType(fontBytes, needed);
        final exporter = PdfTranslateExporter(
          engine: engine,
          fontBytes: subset.bytes ?? fontBytes,
        );
        final page = api.FPDF_LoadPage(doc, 0);
        if (page == nullptr) return null;
        try {
          final h = api.FPDF_GetPageHeightF(page);
          exporter.stampPage(doc: doc, page: page, plan: plan, pageHeightPt: h);
        } finally {
          api.FPDF_ClosePage(page);
        }
        return _saveDocument(engine, doc);
      } finally {
        api.FPDF_CloseDocument(doc);
      }
    } finally {
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  } finally {
    if (oneDoc != null) api.FPDF_CloseDocument(oneDoc);
    api.FPDF_CloseDocument(srcDoc);
  }
}
