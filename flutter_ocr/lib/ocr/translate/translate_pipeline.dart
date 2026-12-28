// ocr/translate/translate_pipeline.dart
// 一站式入口：给一个 PDF，出一份翻译后的 PDF。
//
// 把零散的环节串成一条链（每一步都复用已有实现）：
//
//   逐页 spansFromTextLayer          (text_spans.dart，原生文字层)
//     -> blocksFromSpans             (translate_block.dart：版面 kind + 阅读顺序 + 块合并)
//     -> TranslateQueue/Runner       (translate_queue.dart / translate_runner.dart)
//     -> buildRenderPlan             (page_render_plan.dart：涂白框 + 译文位置)
//     -> exportTranslatedPdf         (pdf_export.dart：涂白 + 双字体可见译文 + 子集化)
//
// 阅读态要同一份渲染计划：调用 [planOnly] 拿 PageRenderPlan，不要重算。
library;

import 'dart:io';
import 'dart:typed_data';

import '../../pdf/pdfium_ffi.dart';
import '../../pdf/render.dart';
import '../../pdf/text_spans.dart';
import '../layout_detect.dart';
import '../ocr_spans.dart';
import '../onnx_ocr.dart';
import '../rgb_image.dart';
import '../translate_block.dart';
import 'document_translator.dart';
import 'glossary.dart';
import 'page_render_plan.dart';
import 'pdf_export.dart';
import 'scan_ocr.dart';
import 'translate_queue.dart';
import 'translate_runner.dart';
import 'translation_provider.dart';
import 'translation_qa.dart';
import 'translation_validator.dart';

/// 一条链跑完的结果。
class TranslatePipelineResult {
  TranslatePipelineResult({
    required this.pages,
    required this.blocks,
    required this.queue,
    required this.export,
    required this.duration,
    this.qa,
  });

  final int pages;
  final List<TranslateBlock> blocks;
  final TranslateQueue queue;
  final ExportResult? export;
  final Duration duration;

  /// 完整编排（translateDocument）跑出来的 QA 报告；纯 TranslateRunner 路径为 null。
  final TranslationQaReport? qa;

  int get translated => queue.doneCount;
  int get failed => queue.failedCount;

  @override
  String toString() =>
      '翻译 ' +
      pages.toString() +
      ' 页 / ' +
      blocks.length.toString() +
      ' 块：成功 ' +
      translated.toString() +
      '，失败 ' +
      failed.toString() +
      (qa == null ? '' : '；QA ' + (qa!.ok ? '通过' : qa!.findings.length.toString() + ' 条')) +
      (export == null ? '' : '；' + export.toString()) +
      '；耗时 ' +
      (duration.inMilliseconds / 1000).toStringAsFixed(1) +
      's';
}

/// 逐页取 span 并建块（不翻译）。阅读态只要块和渲染计划时也用它。
List<TranslateBlock> collectBlocks({
  required String pdfPath,
  double dpi = 200.0,
  int? maxPages,
  List<LayoutBox> Function(int page)? layoutOf,
}) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final total = pdfPageCount(pdfPath);
  final limit = maxPages == null ? total : (maxPages < total ? maxPages : total);
  final out = <TranslateBlock>[];
  for (var i = 0; i < limit; i++) {
    final spans = spansFromTextLayer(pdfPath, i, dpi: dpi);
    if (spans.isEmpty) continue;
    out.addAll(blocksFromSpans(
      page: i,
      spans: spans,
      layoutBoxes: layoutOf == null ? const <LayoutBox>[] : layoutOf(i),
      dpi: dpi,
    ));
  }
  return out;
}

/// 扫描件路径：逐页先试原生文字层；**没有文字层的页**才调用 [ocrPage] 拿 OCR 框。
///
/// 这就是之前缺的那一段：collectBlocks 只认 spansFromTextLayer，扫描 PDF 会得到空块。
/// OCR 框走 spansFromOcrBoxes -> blocksFromSpans，与原生走同一条下游。
Future<List<TranslateBlock>> collectBlocksWithOcr({
  required String pdfPath,
  required Future<List<OcrBox>> Function(int pageIndex, RgbImage image) ocrPage,
  double dpi = 200.0,
  int? maxPages,
  List<LayoutBox> Function(int page)? layoutOf,
  Set<int>? onlyPages,
  bool Function()? shouldCancel,
  void Function(int page, int total, bool usedOcr)? onPage,
}) async {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final total = pdfPageCount(pdfPath);
  final limit = maxPages == null ? total : (maxPages < total ? maxPages : total);
  final out = <TranslateBlock>[];
  for (var i = 0; i < limit; i++) {
    if (shouldCancel != null && shouldCancel()) break;
    if (onlyPages != null && !onlyPages.contains(i)) continue;
    var spans = spansFromTextLayer(pdfPath, i, dpi: dpi);
    var usedOcr = false;
    if (spans.isEmpty) {
      final render = renderPdfPageToRgb(pdfPath: pdfPath, pageIndex: i, dpi: dpi);
      final boxes = await ocrPage(
        i,
        RgbImage(render.width, render.height, render.rgb),
      );
      spans = spansFromOcrBoxes(boxes);
      usedOcr = true;
    }
    onPage?.call(i, limit, usedOcr);
    if (spans.isEmpty) continue;
    out.addAll(blocksFromSpans(
      page: i,
      spans: spans,
      layoutBoxes: layoutOf == null ? const <LayoutBox>[] : layoutOf(i),
      dpi: dpi,
    ));
  }
  return out;
}

/// 给 [srcPath]，翻译后写到 [outPath]。
///
/// [fontBytes] 必须是含真实字形的 TTF（可见译文要真字形，合成字体是实心矩形）。
/// [glossary] 论文级术语表；[validator] 三项校验；缺省用默认实例。
/// [onProgress] 每译完一块回调一次，可直接接进度条。
Future<TranslatePipelineResult> translatePdf({
  required String srcPath,
  required String outPath,
  required TranslationProvider provider,
  required Uint8List fontBytes,
  /// false = 只翻译、不写真 PDF（画布实时视图用）；跳过 export 阶段，export 返回 null。
  /// onCollected / onProgress 照常。默认 true 保持旧行为。
  bool writePdf = true,
  Glossary? glossary,
  TranslationValidator? validator,
  String sourceLang = 'en',
  String targetLang = 'zh',
  double dpi = 200.0,
  int? maxPages,
  List<LayoutBox> Function(int page)? layoutOf,
  void Function(QueueItem item, int done, int total)? onProgress,
  void Function(String stage)? onStage,
  ScanOcrPage? ocrPage,
  String? modelsDir,
  bool? useLayout,
  bool? useGpu,
  Set<int>? onlyPages,
  bool Function()? shouldCancel,
  void Function(int page, int total, bool usedOcr)? onPage,

  /// 块建好后、翻译开始前调用一次。blocks 与后续 onProgress 的 item.block 是
  /// 同一批可变对象（translatedText 原地更新）；scanPages 是走了 OCR 的页。
  /// 阅读态拿它来建实时视图（底图 + 采样色只算一次，逐块重算该页 plan）。
  void Function(List<TranslateBlock> blocks, Set<int> scanPages)? onCollected,

  /// 编排层的 chat 钩子（system, user -> content）。给了它且 [orchestrate] 为真：
  /// 走 [translateDocument] 完整 retain-pdf 流水线（术语 → 领域/风格 → 批量翻译
  /// → 收尾 → 审校/修订 → QA）；不给就只跑 TranslateRunner（老行为）。
  Future<String> Function(String system, String user)? chat,
  String? targetLanguageName,
  bool orchestrate = true,
  int batchSize = 8,
}) async {
  final sw = Stopwatch()..start();
  if (!File(srcPath).existsSync()) {
    throw StateError('源文件不存在: ' + srcPath);
  }
  final cancelled = shouldCancel ?? () => false;

  onStage?.call('collect');
  // 没有文字层的页走 OCR：
  //   - 调用方给了 [ocrPage] 就用它（测试/自备引擎）；
  //   - 否则用 DefaultScanOcr（懒建 OnnxOcr：只有真遇到扫描页才 init，
  //     纯原生 PDF 一辈子不碰模型；[modelsDir] 桌面必填，Android/iOS 可省）。
  final defaultOcr = ocrPage == null
      ? DefaultScanOcr(
          modelsDir: modelsDir,
          useLayout: useLayout,
          useGpu: useGpu,
        )
      : null;
  final ScanOcrPage scanOcr = ocrPage ?? defaultOcr!.call;
  // 哪些页的文字是 OCR 来的（扫描页）：导出时这些页用局部背景补丁覆盖。
  final scanPages = <int>{};
  try {
    final blocks = await collectBlocksWithOcr(
      pdfPath: srcPath,
      ocrPage: scanOcr,
      dpi: dpi,
      maxPages: maxPages,
      layoutOf: layoutOf,
      onlyPages: onlyPages,
      shouldCancel: cancelled,
      onPage: (int page, int total, bool usedOcr) {
        if (usedOcr) scanPages.add(page);
        onPage?.call(page, total, usedOcr);
      },
    );
    if (blocks.isEmpty && !cancelled()) {
      throw StateError('没有可翻译的内容（文字层为空，OCR 也没识别出文字）: ' + srcPath);
    }
    onCollected?.call(blocks, scanPages);
    if (cancelled()) {
      sw.stop();
      return TranslatePipelineResult(
        pages: pdfPageCount(srcPath),
        blocks: blocks,
        queue: TranslateQueue(blocks),
        export: null,
        duration: sw.elapsed,
      );
    }

    onStage?.call('translate');
    final TranslateQueue q;
    TranslationQaReport? qa;
    if (orchestrate && chat != null) {
      // 完整 retain-pdf 流水线：术语预扫/审定 → 领域/风格 → 批量翻译 →
      // 收尾补译 → 审校+定点修订 → QA。
      final doc = await translateDocument(
        blocks: blocks,
        provider: provider,
        chat: chat,
        sourceLang: sourceLang,
        targetLang: targetLang,
        targetLanguageName: targetLanguageName ??
            (targetLang.toLowerCase().startsWith('zh') ? '简体中文' : 'English'),
        glossary: glossary,
        validator: validator,
        batchSize: batchSize,
        shouldCancel: cancelled,
        onProgress: onProgress,
        onStage: onStage,
      );
      q = doc.queue;
      qa = doc.qa;
    } else {
      q = TranslateQueue(blocks);
      final runner = TranslateRunner(
        provider: provider,
        glossary: glossary ?? Glossary(),
        validator: validator,
        sourceLang: sourceLang,
        targetLang: targetLang,
        batchSize: batchSize,
      );
      await runner.run(q, onProgress: onProgress, shouldStop: cancelled);
    }

    if (cancelled()) {
      sw.stop();
      return TranslatePipelineResult(
        pages: pdfPageCount(srcPath),
        blocks: blocks,
        queue: q,
        export: null,
        duration: sw.elapsed,
        qa: qa,
      );
    }

    if (!writePdf) {
      sw.stop();
      return TranslatePipelineResult(
        pages: pdfPageCount(srcPath),
        blocks: blocks,
        queue: q,
        export: null,
        duration: sw.elapsed,
        qa: qa,
      );
    }

    onStage?.call('export');
    final exp = exportTranslatedPdf(
      engine: PdfiumFfi.instance,
      srcPath: srcPath,
      outPath: outPath,
      blocks: q.items.map((e) => e.block).toList(),
      fontBytes: fontBytes,
      dpi: dpi,
      scanPages: scanPages,
    );

    onStage?.call('done');
    sw.stop();
    return TranslatePipelineResult(
      pages: pdfPageCount(srcPath),
      blocks: blocks,
      queue: q,
      export: exp,
      duration: sw.elapsed,
      qa: qa,
    );
  } finally {
    await defaultOcr?.dispose();
  }
}

/// 只出渲染计划（阅读态用）。不写 PDF。
List<PageRenderPlan> planOnly({
  required String pdfPath,
  required Map<String, String> translations,
  double dpi = 200.0,
  int? maxPages,
  List<LayoutBox> Function(int page)? layoutOf,
}) {
  final blocks = collectBlocks(
    pdfPath: pdfPath,
    dpi: dpi,
    maxPages: maxPages,
    layoutOf: layoutOf,
  );
  final byPage = <int, List<TranslateBlock>>{};
  for (final b in blocks) {
    final t = translations[b.id];
    final withT = t == null ? b : b.withTranslation(t);
    byPage.putIfAbsent(b.page, () => <TranslateBlock>[]).add(withT);
  }
  final pages = byPage.keys.toList()..sort();
  return <PageRenderPlan>[
    for (final p in pages) buildRenderPlan(page: p, blocks: byPage[p]!),
  ];
}
