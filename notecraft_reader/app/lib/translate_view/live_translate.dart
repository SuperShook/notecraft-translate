// TRANSVIEW: 逐页流式翻译（阅读器内联；P0-c 计划层接线）。
//
// 按页：collect blocks -> planBlocks(+linkPages 跨页续句) -> runPlannedPage
// （逐 item 翻译 + 校验/repair + maybeRenderPage 页级门槛）-> 整页齐后才
// renderTranslatedPagePdf 出单页 PDF 字节（PageState.done/bytes）。
// 未齐只报进度（onState/onPageState），不往页面贴碎片。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/layout_detect.dart' show LayoutBox;
import 'package:flutter_ocr/ocr/onnx_ocr.dart' show OnnxOcr;
import 'package:flutter_ocr/ocr/rgb_image.dart' show RgbImage;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:flutter_ocr/ocr/translate/batch_translate.dart';
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart'
    show renderTranslatedPagePdf, exportTranslatedPdf;
import 'package:flutter_ocr/ocr/translate/translate_page_runner.dart';
import 'package:flutter_ocr/ocr/translate/translate_page_session.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';
import 'package:flutter_ocr/ocr/translate/document_guide.dart';
import 'package:flutter_ocr/ocr/translate/term_extraction.dart';
import 'package:flutter_ocr/ocr/translate/refine_review.dart';
import 'package:flutter_ocr/ocr/translate/page_context_review.dart';
import 'package:flutter_ocr/ocr/translate/formula_guard.dart';
import 'package:flutter_ocr/toc/toc_add.dart' show ocrSpansByPage;

import '../ocr_pdf/ocr_pdf_runner.dart' show ensureOcrModelsDir;

import 'package:flutter_ocr/ocr/translate/wire_protocol.dart';
import 'package:flutter_ocr/ocr/translate/translation_qa.dart';
import 'package:flutter_ocr/ocr/translate/translation_validator.dart';
import 'package:flutter_ocr/ocr/translate/zh_simplified.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/render.dart'
    show PdfRenderResult, renderPdfPageToRgb;
import 'package:flutter_ocr/pdf/text_spans.dart';

import '../app/log.dart';
import '../reader/lookup/provider_factory.dart' show PostJson;
import '../reader/lookup/providers/ai_translate.dart';
import 'translation_store.dart';
import 'translation_journal.dart';

typedef LiveChat = Future<String> Function(
  AiTranslateConfig cfg,
  PostJson post,
  String system,
  String user,
);

/// 目标语言码（zh / zh-tw / en / ja / fr …）→ 给模型看的自然语言名。
String targetLangPromptName(String code) {
  final String l = code.trim().toLowerCase();
  if (l.startsWith('zh')) {
    if (l.contains('tw') ||
        l.contains('hant') ||
        l.contains('hk') ||
        l.contains('traditional')) {
      return 'Traditional Chinese';
    }
    return 'Simplified Chinese';
  }
  if (l.startsWith('en')) return 'English';
  if (l.startsWith('ja')) return 'Japanese';
  if (l.startsWith('ko')) return 'Korean';
  if (l.startsWith('fr')) return 'French';
  if (l.startsWith('de')) return 'German';
  if (l.startsWith('es')) return 'Spanish';
  if (l.startsWith('ru')) return 'Russian';
  if (l.startsWith('ar')) return 'Arabic';
  return code;
}

Future<String> liveChat(
  AiTranslateConfig cfg,
  PostJson postJson,
  String system,
  String user,
) async {
  // 多 wire 协议（T11）：openai=chat/completions+SSE；anthropic=//messages（x-api-key）；
  // responses=/responses。协议无关的构造/解析在 wire_protocol.dart（纯函数有单测）。
  final WireProtocol proto = wireProtocolFromString(cfg.wireProtocol);
  final bool stream = proto == WireProtocol.openai;
  final Map<String, Object?> body = wireBody(
    proto,
    model: cfg.model,
    system: system,
    user: user,
    temperature: cfg.temperature,
    stream: stream,
  );
  final raw = await postJson(
    cfg.endpoint,
    wireHeaders(proto, cfg.apiKey, stream: stream),
    body,
  );
  if (raw is! Map) {
    throw StateError('翻译接口没有返回（网络错误 / 密钥无效 / 额度用完）');
  }
  final String? content = parseWireContent(proto, raw);
  if (content == null) {
    if (proto == WireProtocol.openai) {
      final choices = raw['choices'];
      if (choices is! List || choices.isEmpty) {
        throw StateError('响应里没有 choices');
      }
    }
    throw StateError('响应里没有 content');
  }
  return content;
}

Uint8List? loadChineseFont() {
  final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  for (final name in const <String>['simhei.ttf', 'msyh.ttc']) {
    final f = File(root + r'\Fonts' + Platform.pathSeparator + name);
    if (f.existsSync()) return f.readAsBytesSync();
  }
  return null;
}

/// 译文视图的嵌入字体：先用设置里选的 .ttf（transFontPath），没有/读失败时退回
/// 系统黑体。**异步读字节**：以前 loadChineseFont 同步读 ~10MB，切译文模式时
/// 卡一下（UI 线程阻塞）。
Future<Uint8List?> loadTranslationFontBytes(String path) async {
  if (path.isNotEmpty) {
    try {
      final File f = File(path);
      if (await f.exists()) {
        final Uint8List b = await f.readAsBytes();
        // 最基本的 sfnt 魔数检查（0x00010000 / 'OTTO' / 'true' / 'ttcf'）；坏文件退回默认。
        if (b.length > 16 &&
            ((b[0] == 0 && b[1] == 1 && b[2] == 0 && b[3] == 0) ||
                (b[0] == 0x4F &&
                    b[1] == 0x54 &&
                    b[2] == 0x54 &&
                    b[3] == 0x4F) ||
                (b[0] == 0x74 &&
                    b[1] == 0x72 &&
                    b[2] == 0x75 &&
                    b[3] == 0x65))) {
          return b;
        }
      }
    } catch (_) {
      // 读失败退回默认字体
    }
  }
  final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
  for (final name in const <String>['simhei.ttf', 'msyh.ttc']) {
    final f = File(root + r'\Fonts' + Platform.pathSeparator + name);
    if (await f.exists()) return f.readAsBytes();
  }
  return null;
}

/// 整本译文 PDF（统一导出用）：已译页重排嵌字、未译页原样保留。
/// 顶层函数 + Isolate.run，和 renderPageBytesIsolated 同一套 pdfium 初始化约定。
Future<Uint8List?> exportTranslatedPdfIsolated({
  required String srcPath,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  double fontScale = 1.0,
}) {
  final List<TranslateBlock> plainBlocks = <TranslateBlock>[
    for (final TranslateBlock b in blocks)
      TranslateBlock(
        id: b.id,
        page: b.page,
        kind: b.kind,
        bboxPx: b.bboxPx,
        bboxPt: b.bboxPt,
        linesPt: b.linesPt,
        sourceText: b.sourceText,
        spanIds: b.spanIds,
        translatedText: b.translatedText,
        fontSizePt: b.fontSizePt,
        lineHeightRatio: b.lineHeightRatio,
        fontFamily: b.fontFamily,
        styleRuns: b.styleRuns,
        styleInfo: b.styleInfo,
        textColor: b.textColor,
        rotation: b.rotation,
        streamOrder: b.streamOrder,
      ),
  ];
  return Isolate.run<Uint8List?>(() {
    PdfiumFfi.instance.initLibrary();
    Directory tmp;
    try {
      tmp = Directory.systemTemp.createTempSync('notecraft_export_');
    } catch (_) {
      final String exe = Platform.resolvedExecutable;
      final int sep = exe.lastIndexOf(Platform.pathSeparator);
      final String base = sep > 0
          ? exe.substring(0, sep)
          : Directory.current.path;
      tmp = Directory(base + Platform.pathSeparator + 'transview_tmp')
        ..createSync(recursive: true);
    }
    try {
      final String out =
          tmp.path + Platform.pathSeparator + 'notecraft_export.pdf';
      exportTranslatedPdf(
        engine: PdfiumFfi.instance,
        srcPath: srcPath,
        outPath: out,
        blocks: plainBlocks,
        fontBytes: fontBytes,
        fontScale: fontScale,
      );
      final File f = File(out);
      if (!f.existsSync()) return null;
      final Uint8List bytes = f.readAsBytesSync();
      try {
        f.deleteSync();
      } catch (_) {}
      return bytes;
    } finally {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}

/// 在 isolate 里渲染单页译文 PDF。
/// 必须是**顶层函数**且只把纯数据（路径/页码/blocks/font 字节）传进 Isolate.run：
/// 之前把 Isolate.run 写在 _translatePage 的 render 闭包里，闭包捕获了外层 context
/// （LiveTranslationJob -> onPageState -> _HybridScreenState 的 _Timer）→ dart:isolate
/// 报 unsendable _Timer，排版直接失败（用户截图 p17 红字「排版失败: ... _Timer」）。
Future<Uint8List?> renderPageBytesIsolated({
  required String srcPath,
  required int pageIndex,
  required List<TranslateBlock> blocks,
  required Uint8List fontBytes,
  double fontScale = 1.0,
}) {
  return Isolate.run<Uint8List?>(() {
    PdfiumFfi.instance.initLibrary();
    return renderTranslatedPagePdf(
      engine: PdfiumFfi.instance,
      srcPath: srcPath,
      pageIndex: pageIndex,
      blocks: blocks,
      fontBytes: fontBytes,
      dpi: 200,
      fontScale: fontScale,
      // 固定不上拉：预览与成品都停在源框位置（closeGaps 会把整块拉离原框）。
      closeGaps: false,
    );
  });
}

// ── 版式识别（PP-DocLayout-S）：翻译视图的段落块分类要用 ──────────────────
// 用户：「版式识别确实有必要，要不然会移位」。用现有 flutter_ocr 的版面模型
// （pp_doclayout_s.onnx，23 类）离线给每页出 LayoutBox（原图像素坐标，dpi 200
// 与 spans 同口径），传给 blocksFromSpans(layoutBoxes:) → 标题/图注/表格/页眉/
// 脚注/aside 等分类由模型给，不再只靠几何猜。失败/无模型 → 空表（退回几何）。
OnnxOcr? _layoutEngine;
bool _layoutTried = false;

/// 从 asset 读布局模型字节 → 写到唯一临时文件 → 用 modelsDir 建会话。
/// 不走 createSessionFromAsset：它把模型解到固定的 TEMP/pp_doclayout_s.onnx.tmp，
/// 上一次残留/被锁时直接 PathAccessException(拒绝访问)（真机日志 19:39:33 就是它）。
Future<OnnxOcr?> _initLayoutEngine() async {
  const List<String> keys = <String>[
    'packages/flutter_ocr/assets/models/pp_doclayout_s.onnx',
    'assets/models/pp_doclayout_s.onnx',
  ];
  for (final String key in keys) {
    try {
      final ByteData bd = await rootBundle.load(key);
      final Uint8List bytes = bd.buffer.asUint8List(
        bd.offsetInBytes,
        bd.lengthInBytes,
      );
      // 这台机器上阅读器进程的 systemTemp 被拒（PathAccessException errno=5）→ 退 exe 同级 transview_tmp/。
      Directory dir;
      try {
        dir = Directory.systemTemp.createTempSync('nc_layout_');
      } catch (_) {
        final String exe = Platform.resolvedExecutable;
        final int sep = exe.lastIndexOf(Platform.pathSeparator);
        final String base = sep > 0
            ? exe.substring(0, sep)
            : Directory.current.path;
        final Directory root = Directory(
          base + Platform.pathSeparator + 'transview_tmp',
        );
        if (!root.existsSync()) root.createSync(recursive: true);
        dir = root.createTempSync('nc_layout_');
      }
      final File f = File(
        dir.path + Platform.pathSeparator + 'pp_doclayout_s.onnx',
      );
      f.writeAsBytesSync(bytes, flush: true);
      final OnnxOcr engine = OnnxOcr(
        layoutOnly: true,
        useLayout: true,
        loadFromAsset: false,
        modelsDir: dir.path,
      );
      await engine.init();
      return engine;
    } catch (e) {
      Log.instance.warn(
        'transview',
        'LAYOUT model load fail key=' + key + ' ' + e.toString(),
      );
    }
  }
  return null;
}

// P4：跨页并发后多页可能同时走 _ensurePageLoaded → 版面模型只有一份 ONNX 引擎，
// detectLayoutBoxes 不能并发调用；且 _layoutTried 先置位再 await init 会让并发第二页
// 看到 _layoutEngine==null 而返回空框。用串行链把「初始化+推理」排队。
Future<void> _layoutChain = Future<void>.value();

Future<List<LayoutBox>> _layoutBoxesForPage(String pdfPath, int page) {
  final Future<List<LayoutBox>> f = _layoutChain.then(
    (_) => _layoutBoxesForPageInner(pdfPath, page),
  );
  _layoutChain = f.then((_) {}, onError: (_) {});
  return f;
}

Future<List<LayoutBox>> _layoutBoxesForPageInner(
  String pdfPath,
  int page,
) async {
  final Stopwatch swAll = Stopwatch()..start();
  try {
    if (!_layoutTried) {
      _layoutTried = true;
      _layoutEngine = await _initLayoutEngine();
    }
    final OnnxOcr? engine = _layoutEngine;
    if (engine == null) return const <LayoutBox>[];
    // 渲染放后台 isolate（200dpi 整页 RGB），主线程只留 ONNX 推理 + 后处理。
    final Stopwatch swR = Stopwatch()..start();
    PageRgb pr;
    try {
      pr = await renderPageRgbIsolated(pdfPath, page, 200);
    } catch (_) {
      final PdfRenderResult render = renderPdfPageToRgb(
        pdfPath: pdfPath,
        pageIndex: page,
        dpi: 200,
      );
      pr = PageRgb(render.width, render.height, render.rgb);
    }
    final int renderMs = swR.elapsedMilliseconds;
    final RgbImage rgb = RgbImage(pr.width, pr.height, pr.rgb);
    final Stopwatch swI = Stopwatch()..start();
    final List<LayoutBox> boxes = await engine.detectLayoutBoxes(rgb);
    final int inferMs = swI.elapsedMilliseconds;
    Log.instance.info(
      'transview',
      'LAYOUT page=' +
          page.toString() +
          ' boxes=' +
          boxes.length.toString() +
          ' render=' +
          renderMs.toString() +
          'ms infer=' +
          inferMs.toString() +
          'ms total=' +
          swAll.elapsedMilliseconds.toString() +
          'ms',
    );
    return boxes;
  } catch (e) {
    Log.instance.warn(
      'transview',
      'LAYOUT fail page=' + page.toString() + ' ' + e.toString(),
    );
    return const <LayoutBox>[];
  }
}

/// 给「还没轮到翻译」的页懒算原页行盒（pt）：spans → blocks → linesPt。
/// 译文虚拟书上未完成页的挖空占位统一用这套（之前只有 collect 过的页才画灰条）。
Future<List<List<double>>?> transLineBoxesForPage({
  required String pdfPath,
  required int page,
}) async {
  try {
    List<Map<String, dynamic>> spans;
    try {
      spans = await pageSpansIsolated(pdfPath, page, 200);
    } catch (_) {
      spans = spansFromTextLayer(pdfPath, page, dpi: 200);
    }
    if (spans.isEmpty) return const <List<double>>[];
    final List<TranslateBlock> blocks = blocksFromSpans(
      page: page,
      spans: spans,
      dpi: 200,
    );
    final List<List<double>> lines = <List<double>>[];
    for (final TranslateBlock b in blocks) {
      final List<List<double>>? lp = b.linesPt;
      if (lp == null) continue;
      for (final List<double> l in lp) {
        if (l.length == 4) lines.add(l);
      }
    }
    return lines;
  } catch (_) {
    return null;
  }
}

/// 文字层是否几乎为空（扫描页）：去空白后总字符数 < 8 → 值得 OCR 回退。
bool textLayerTooEmptyForOcr(List<Map<String, dynamic>> spans) {
  int n = 0;
  for (final Map<String, dynamic> sp in spans) {
    final String t = (sp['text'] ?? '').toString();
    for (final int c in t.codeUnits) {
      if (c > 32) n++;
    }
  }
  return n < 8;
}

/// 文字层抽取（pdfium FFI）搬到后台 isolate：UI 线程不再被 spansFromTextLayer 阻塞。
Future<List<Map<String, dynamic>>> pageSpansIsolated(
  String pdfPath,
  int page,
  double dpi,
) {
  return Isolate.run<List<Map<String, dynamic>>>(() {
    PdfiumFfi.instance.initLibrary();
    return spansFromTextLayer(pdfPath, page, dpi: dpi);
  });
}

/// 版面识别用的整页位图渲染也搬到后台 isolate（大块 RGB 用 Isolate.exit 零拷贝送回）。
class PageRgb {
  const PageRgb(this.width, this.height, this.rgb);
  final int width;
  final int height;
  final Uint8List rgb;
}

Future<PageRgb> renderPageRgbIsolated(String pdfPath, int page, double dpi) {
  return Isolate.run<PageRgb>(() {
    PdfiumFfi.instance.initLibrary();
    final PdfRenderResult r = renderPdfPageToRgb(
      pdfPath: pdfPath,
      pageIndex: page,
      dpi: dpi,
    );
    return PageRgb(r.width, r.height, r.rgb);
  });
}

/// 去掉 <sN> 样式标签（只做文本比较用）。
String transPlainNoTags(String s) => s.replaceAll(RegExp(r'</?s\d+>'), '');

/// 模型把批内上一条（常是小标题）的译文复制到本条开头（实例 p29：标题 Aristotle →
/// 正文译文开头多出 <s0>亚里士多德</s0>，把正文里的样式段也挤乱了）。只有本条原文
/// 不含上一条原文时才剥，避免误删真正重复的内容（如两行都含相同术语）。
String dropLeakedPrevPrefix(
  String tagged,
  String prevTrPlain,
  String prevSrcPlain,
  String curSrcPlain,
) {
  final String prev = prevTrPlain.trim();
  final String prevSrc = prevSrcPlain.trim();
  if (prev.length < 2 || prevSrc.isEmpty) return tagged;
  if (curSrcPlain.toLowerCase().contains(prevSrc.toLowerCase())) return tagged;
  final String plain = transPlainNoTags(tagged).trimLeft();
  if (!plain.startsWith(prev)) return tagged;
  var out = tagged.trimLeft();
  final RegExp leadTag = RegExp(r'^<s\d+>([^<]*)</s\d+>\s*');
  while (true) {
    final Match? m = leadTag.firstMatch(out);
    if (m == null) break;
    final String inner = (m.group(1) ?? '').trim();
    if (inner != prev) break;
    out = out.substring(m.end).trimLeft();
  }
  final String p2 = transPlainNoTags(out).trimLeft();
  if (p2.startsWith(prev) && p2.length > prev.length) {
    if (out.startsWith(prev)) out = out.substring(prev.length).trimLeft();
  }
  return out;
}

/// 后台翻译实时活动快照（顶部细化进度条 + 「后台检测」浮窗共用；只读）。
class TransActivity {
  const TransActivity({
    required this.stage,
    required this.detail,
    required this.page,
    required this.reqDone,
    required this.reqTotal,
    required this.inflight,
    required this.since,
    required this.events,
    required this.meta,
  });

  /// idle / load / batch / wait / verify / runner / render / persist / done / error
  final String stage;
  final String detail;
  final int page;
  final int reqDone;
  final int reqTotal;
  final int inflight;
  final DateTime since;
  final List<String> events;
  final String meta;
}

/// 对照术语表检查一条译文：源文命中、译文既没有指定译法也没有保留原术语 → 缺。
/// 纯函数（单测覆盖）；PB/Retain 术语双路径用。
Set<String> glossaryMissingTerms(
  Map<String, String> glossary,
  String srcText,
  String? trText,
) {
  if (glossary.isEmpty) return const <String>{};
  final String trRaw = (trText ?? '').trim();
  if (trRaw.isEmpty) return const <String>{};
  final String src = srcText.toLowerCase();
  final String tr = transPlainNoTags(trRaw).toLowerCase();
  final Set<String> out = <String>{};
  glossary.forEach((String term, String want) {
    final String t = term.trim().toLowerCase();
    final String w = want.trim().toLowerCase();
    if (t.isEmpty || w.isEmpty) return;
    if (!src.contains(t)) return;
    if (tr.contains(w)) return;
    if (tr.contains(t)) return;
    out.add(term);
  });
  return out;
}

/// HTTP/网络失败分级（RetainPDF upstream_resilience 口径）：
///   · transient：408/409/425/429/5xx、超时/断连/网络错误 → 退避重试；
///   · fatal：400/401/402/403/404 → 立即停止整个任务（不再逐块烧）。
/// 其它（如「high risk」审核拒答）走原有按批/逐条重试路径。
enum ApiFailureKind { transient, fatal, other }

ApiFailureKind classifyApiFailure(String error) {
  final String e = error.toLowerCase();
  final RegExpMatch? m = RegExp(r'http\s+(\d{3})').firstMatch(e);
  if (m != null) {
    final int code = int.parse(m[1]!);
    if (code == 408 ||
        code == 409 ||
        code == 425 ||
        code == 429 ||
        code >= 500) {
      return ApiFailureKind.transient;
    }
    if (code == 400 ||
        code == 401 ||
        code == 402 ||
        code == 403 ||
        code == 404) {
      return ApiFailureKind.fatal;
    }
    return ApiFailureKind.other;
  }
  if (e.contains('timeout') ||
      e.contains('connection closed') ||
      e.contains('connection reset') ||
      e.contains('socketexception') ||
      e.contains('网络错误')) {
    return ApiFailureKind.transient;
  }
  return ApiFailureKind.other;
}

class LiveTranslationJob {
  LiveTranslationJob({
    required this.bookKey,
    required this.pdfPath,
    required this.cfg,
    required this.fontBytes,
    required this.postJson,
    required this.targetLang,
    required this.focusPage,
    required this.onPageCollected,
    required this.onBlock,
    required this.onPageDone,
    required this.onState,
    this.onPageState,
    this.onPagePreview,
    this.onActivity,
    this.batchItems = 6,
    this.batchChars = 1800,
    this.concurrency = 2,
    this.focusDebounceMs = 600,
    this.keepStyle = true,
    this.sourceLang = 'auto',
    this.fontScale = 1.0,
    this.glossary = const <String, String>{},
    this.customPrompt = '',
    this.docTitle = '',
    this.forceRetranslatePages = const <int>{},
    this.contextMode = 'needed',
    this.glossaryMode = 'matched',
    this.memoryMode = 'matched',
    this.preScan = false,
    this.review = false,
    this.pageReview = false,
    this.ocrUseGpu = false,
  });

  final String bookKey;
  final String pdfPath;
  final AiTranslateConfig cfg;
  final Uint8List fontBytes;
  final PostJson postJson;
  final String targetLang;
  final int Function() focusPage;
  final void Function(int page, List<TranslateBlock> blocks) onPageCollected;
  final void Function(int page, TranslateBlock block, int done, int total)
  onBlock;
  final Future<void> Function(int page, List<TranslateBlock> blocks) onPageDone;
  final void Function(String state) onState;

  /// 渐进预览（流式方案1）：每批译文回来就先把「已译块 + 未译块留原文」的当前页
  /// 渲染成 bytes 交给宿主热替换可见页图；最终 done 再以校验后的整页覆盖。
  final void Function(int page, List<TranslateBlock> blocks, Uint8List bytes)?
  onPagePreview;

  /// 翻页优先防抖（ms）：节点位置变化要稳定这么久（由 100ms 轮询计时）才切换
  /// 翻译顺序到新页；0 = 立即。解决快速翻页时反复抢占、以及翻页后旧页还在
  /// 继续跑几页才换顺序的问题。
  final int focusDebounceMs;

  /// 经过防抖后的稳定焦点页（定时器维护）。-1 = 尚未初始化。
  int _stableFocus = -1;

  /// 已做过「缺术语修订」的条目（page#k，每块最多一次，PB：只修一次、缺得更少才采纳）。
  final Set<String> _glossaryRevised = <String>{};
  int _focusCand = -1;
  DateTime _focusCandSince = DateTime.now();
  Timer? _focusTimer;

  void _startFocusTimer() {
    _focusTimer?.cancel();
    _focusCand = focusPage().clamp(0, _pageCount - 1);
    _stableFocus = _focusCand;
    _focusCandSince = DateTime.now();
    _focusTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_stop) return;
      final int fp = focusPage().clamp(0, _pageCount - 1);
      final DateTime now = DateTime.now();
      if (fp != _focusCand) {
        _focusCand = fp;
        _focusCandSince = now;
      }
      if (fp != _stableFocus &&
          (focusDebounceMs <= 0 ||
              now.difference(_focusCandSince).inMilliseconds >=
                  focusDebounceMs)) {
        _stableFocus = fp;
      }
    });
  }

  int _settledFocus() {
    if (_stableFocus < 0) {
      return focusPage().clamp(0, (_pageCount > 0 ? _pageCount : 1) - 1);
    }
    return _stableFocus;
  }

  /// 译文视图设置（设置面板「译文视图」段）：每批段数 / 每批字数上限。
  final int batchItems;
  final int batchChars;

  /// 同时在飞的批量请求数（照 PaperBridge limiter ≤3）。
  final int concurrency;

  /// 源语言：'auto'（自动识别，默认，含法语等第三语言）/ '英语' / '法语' …
  final String sourceLang;

  /// 字号比例（默认 1.0 = 自适应；>1 译文更大、尽量填满块框，仍会自动缩到装得下）。
  final double fontScale;

  /// 用户术语表（设置里的「术语表」：原文 → 译法）；拼进批量系统提示词（最高优先级）。
  final Map<String, String> glossary;

  /// RetainPDF control_context 三模式：contextMode=needed/all/off，
  /// glossaryMode=matched/all/off，memoryMode=matched/broad/off。
  final String contextMode;
  final String glossaryMode;
  final String memoryMode;

  /// RetainPDF 译前准备（默认关，开启会多花若干次模型调用）：全书术语预扫+审定、
  /// 领域推断、风格指南；结果并入本任务术语表与提示词。
  final bool preScan;

  /// RetainPDF 审校 + 定点修订 + QA（默认关，开启后每页多 1~2 次模型调用）：
  /// reviewTranslations 找问题 → 只对有问题的块 buildRefineFix/parse/applyFixEdits
  /// → 改了才重渲该页；每页结束跑 runTranslationQa 记日志。
  final bool review;

  /// PaperBridge 页级上下文复核（默认关，每页多 1 次模型调用）：整页源文+译文一起给
  /// 模型只返回需改条目（纠错 JSON），逐条 checkItem 校验、不回退才采纳。
  final bool pageReview;
  final bool ocrUseGpu;

  /// 请求 journal（断点续跑对账/诊断；页级续跑仍以 store 为准）。
  String _journalPath = '';

  void _journalWrite(String op, int page, List<String> ids) {
    if (_journalPath.isEmpty) return;
    appendJournalRecord(
      _journalPath,
      op == 'dispatch'
          ? journalDispatchRecord(page, ids)
          : journalDoneRecord(page, ids),
    );
  }

  /// 本任务实际使用的术语表（用户术语优先，预扫术语 putIfAbsent 补充）。
  late final Map<String, String> _glossary = Map<String, String>.of(glossary);

  /// 译前准备得到的风格指南文本（拼进 customPrompt）。
  String _styleNotes = '';

  String get _promptWithStyle =>
      customPrompt.trim() +
      (_styleNotes.trim().isEmpty ? '' : '\n\n[全书风格指南]\n' + _styleNotes.trim());

  /// 用户自定义提示词（设置里的「AI 提示词」；留空用内置默认）。
  final String customPrompt;

  /// 书名/题名（上下文线索，zmt：题名主题词帮助定术语）。
  final String docTitle;

  /// 用户点了「重新翻译本页」的页：本次任务跳过这些页的 store 译文缓存，
  /// 只保留源块/样式几何重新翻译（旧译文在 store 里保留到新译文成功落盘）。
  final Set<int> forceRetranslatePages;

  /// 保留原文的字符级样式（颜色/粗体/斜体）：<sN> 样式段随文本送译。
  final bool keepStyle;

  /// 可选（P0-c 新回调）：页级状态发布（queued/running/done/skipped/error + bytes）。
  /// 旧调用方（hybrid_main）暂未接线时为 null。
  final void Function(int page, PageState state)? onPageState;

  /// 可选：后台实时活动快照（阶段 / 批进度 / 在飞请求 / 最近事件）。
  /// 顶部进度条和「后台检测」浮窗读它；不参与翻译调度，也不改任何行为。
  final void Function(TransActivity activity)? onActivity;

  bool _stop = false;
  bool get stopRequested => _stop;

  /// 宿主侧事件（译文书换源/恢复位置/忽略滚动同步回声…）写进浮窗事件环。
  void noteEvent(String msg) => _actEvent(msg);
  void requestStop() {
    _stop = true;
    _focusTimer?.cancel();
    _focusTimer = null;
    for (final Completer<void> c in _apiWaiters) {
      if (!c.isCompleted) c.complete();
    }
    _apiWaiters.clear();
  }

  final Map<int, List<TranslateBlock>> _blocksByPage =
      <int, List<TranslateBlock>>{};
  final Map<int, PagePlan> _plans = <int, PagePlan>{};
  final Map<int, List<String>> _raw = <int, List<String>>{};
  final Map<int, PageState> _states = <int, PageState>{};
  final Set<int> _force = <int>{};

  /// 页级抽取版本表（页 → store 写入时的 extractVersion）；只有它 == 当前版本的全译页
  /// 才允许跳过 LOAD（旧分块的页必须重抽）。
  Map<int, int> _storeExtractPages = <int, int>{};

  /// 内容筛选（清单4）：第一次见到 References 标题的页 / 该标题块 id（之后的页不译）。
  int? _refsFromPage;
  String? _refsHeadingId;
  final Map<int, Future<PagePlan>> _planLoading = <int, Future<PagePlan>>{};
  final Set<int> _prefetching = <int>{};
  // 后台修补（P3：首轮先出页，失败块后台修好再重渲该页）。_pageGen 防止旧修补覆盖新结果。
  final Set<int> _bgRepairing = <int>{};
  final Map<int, int> _pageGen = <int, int>{};
  final Set<int> _previewBusy = <int>{};
  final Map<int, bool> _previewDirty = <int, bool>{};
  final Map<int, int> _previewLastMs = <int, int>{};
  bool _failed = false;

  /// 被抢占让路的页集合（P4：跨页并发后 _preempted 不能是单布尔；按页记，谁在批
  /// 边界让路就把它加进来，主循环/该页 _translatePage 各自消费自己的页号）。
  final Set<int> _preemptedPages = <int>{};

  /// 当前正在执行的页（跨页并发调度用；wakeNext 递归前要避开已在飞的页）。
  final Set<int> _activePages = <int>{};

  // P4 全局 API 并发池（跨页共享，池大小 = 设置里的「批并发数」）：单页待译块少时
  // 不再浪费并发槽，多页的 API 等待互相重叠；焦点页的请求插队首优先拿释放的槽。
  int _apiInUse = 0;
  final List<Completer<void>> _apiWaiters = <Completer<void>>[];

  int get _apiPoolSize => concurrency < 1 ? 1 : concurrency;

  Future<bool> _acquireApiSlot({required bool priority}) async {
    while (_apiInUse >= _apiPoolSize) {
      if (_stop) return false;
      final Completer<void> c = Completer<void>();
      if (priority) {
        _apiWaiters.insert(0, c);
      } else {
        _apiWaiters.add(c);
      }
      await c.future;
      if (_stop) return false;
    }
    _apiInUse++;
    return true;
  }

  void _releaseApiSlot() {
    if (_apiInUse > 0) _apiInUse--;
    if (_apiWaiters.isNotEmpty) {
      final Completer<void> c = _apiWaiters.removeAt(0);
      if (!c.isCompleted) c.complete();
    }
  }

  /// 本页开始翻译那一刻的焦点页：只有「用户把焦点滚到别的未完成页」才抢占。
  /// 之前用 _lastStartedPage 判「焦点页已试过」在补译轮回里会被立刻覆盖成当前页 →
  /// 焦点页（queued）永远 != _lastStartedPage → 每次刚进 _batch 就抢占 → 死循环
  /// （01:59 p289 每秒刷几千次 PAGE-TIME、界面未响应）。改成记录开始时的焦点。
  int _focusAtStart = -1;

  /// 上一轮看到的焦点页：焦点变化时先等它稳定（防滚动中一页页空转）。
  int _lastFocusSeen = -1;

  /// 顺序推进游标（run 启动时 = 当时的焦点页；之后只往前扫，不跟焦点页跑）。
  int _runCursor = -1;

  /// 版面识别结果按页缓存（同一 job 内 prev/next 预取与当前页不重复推理）。
  final Map<int, List<LayoutBox>> _layoutCache = <int, List<LayoutBox>>{};

  /// 扫描页 OCR 回退缓存（按页）：文字层几乎为空时只 OCR 这一页一次。
  final Map<int, List<Map<String, dynamic>>> _ocrFallbackCache =
      <int, List<Map<String, dynamic>>>{};

  /// 当前页时间分配计数（_translatePage 内重置，PAGE-TIME 日志用）。
  int _tSingleCalls = 0;
  int _tSingleFails = 0;
  int _tSingleMs = 0;
  int _tRenderMs = 0;

  // ── 后台活动状态（只读展示：进度条细化 + 后台检测浮窗）─────────────────
  String _actStage = 'idle';
  String _actDetail = '';
  int _actPage = -1;
  int _actReqDone = 0;
  int _actReqTotal = 0;
  int _actInflight = 0;
  DateTime _actSince = DateTime.now();
  final List<String> _actEvents = <String>[];

  // 自适应批预算：失败/缺项减半（下限 25%），连续 5 批干净成功后每次 +25% 回升。
  double _batchBudgetScale = 1.0;
  int _batchSuccessStreak = 0;

  String get _actMeta =>
      '并发上限 ' +
      concurrency.toString() +
      ' · 每批 ≤' +
      batchItems.toString() +
      ' 条（短块≤24）/ ≤' +
      batchChars.toString() +
      ' 字';

  void _activity(
    String stage,
    String detail, {
    int? page,
    int? reqDone,
    int? reqTotal,
    int? inflight,
    bool resetTimer = true,
    String? event,
  }) {
    if (resetTimer) _actSince = DateTime.now();
    _actStage = stage;
    _actDetail = detail;
    if (page != null) _actPage = page;
    if (reqDone != null) _actReqDone = reqDone;
    if (reqTotal != null) _actReqTotal = reqTotal;
    if (inflight != null) _actInflight = inflight;
    if (event != null && event.isNotEmpty) {
      final DateTime now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      _actEvents.add(
        two(now.hour) +
            ':' +
            two(now.minute) +
            ':' +
            two(now.second) +
            ' ' +
            event,
      );
      if (_actEvents.length > 12) _actEvents.removeAt(0);
    }
    final void Function(TransActivity)? cb = onActivity;
    if (cb == null) return;
    cb(
      TransActivity(
        stage: _actStage,
        detail: _actDetail,
        page: _actPage,
        reqDone: _actReqDone,
        reqTotal: _actReqTotal,
        inflight: _actInflight,
        since: _actSince,
        events: List<String>.unmodifiable(_actEvents),
        meta: _actMeta,
      ),
    );
  }

  /// 只追加一条事件（保持当前阶段/计时不变）：预取完成、缓存失配等旁路信息。
  void _actEvent(String msg) {
    _activity(_actStage, _actDetail, resetTimer: false, event: msg);
  }

  /// 模型/网关的内容审核拒绝文本（不是译文）。
  bool _isRefusal(String t) {
    final String s = t.toLowerCase();
    return s.contains('considered high risk') ||
        s.contains('request was rejected') ||
        s.contains('content filter') ||
        s.contains('内容审核');
  }

  /// 上游内容审核 high-risk 误杀的学术词/短语：句级最小请求仍拒答时，把命中词替换成
  /// [TERM1] 方括号占位符（模型原样保留），译回后再还原中文。只在正常单句请求被
  /// 拒答后作为最后兜底（实测 p17_b6: "overthrowing the regime"→[TERM1]、
  /// "Zhongnanhai"/"democratize"→[TERM1]/[TERM2] 均立刻通过审核并完整成句）。
  static const List<List<String>> _refusalMaskTerms = <List<String>>[
    <String>['overthrowing the regime', '推翻政权'],
    <String>['overthrow the regime', '推翻政权'],
    <String>['toppling the regime', '推翻政权'],
    <String>['overthrowing the government', '推翻政府'],
    <String>['Chinese students', '中国学生'],
    <String>['Marxist terms', '马克思主义术语'],
    <String>['Marxist', '马克思主义'],
    <String>['Marxism', '马克思主义'],
    <String>['Marx', '马克思'],
    <String>['Zhongnanhai', '中南海'],
    <String>['Xi Jinping', '习近平'],
    <String>['Communist Party', '共产党'],
    <String>['Hong Kong', '香港'],
    <String>['Beijing', '北京'],
    <String>['Chinese', '中国'],
    <String>['China', '中国'],
    <String>['Taiwan', '台湾'],
    <String>['Tibet', '西藏'],
    <String>['Xinjiang', '新疆'],
    <String>['CCP', '中国共产党'],
    <String>['democratization', '民主化'],
    <String>['democratize', '民主化'],
    <String>['democracy', '民主'],
    <String>['regime', '政权'],
    <String>['overthrowing', '推翻'],
    <String>['overthrow', '推翻'],
    <String>['coup', '政变'],
  ];

  String _maskTermPattern(String term) =>
      term.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');

  /// 命中至少一个敏感词才返回 masked；terms 记录 [TERMn] → 中文。
  ({String masked, Map<String, String> terms})? _maskRefusalTerms(String text) {
    var out = text;
    final Map<String, String> terms = <String, String>{};
    for (final List<String> pair in _refusalMaskTerms) {
      final RegExp re = RegExp(
        r'\b' + _maskTermPattern(pair[0]) + r'\b',
        caseSensitive: false,
      );
      if (!re.hasMatch(out)) continue;
      final String token = '[TERM' + (terms.length + 1).toString() + ']';
      out = out.replaceAll(re, token);
      terms[token] = pair[1];
    }
    if (terms.isEmpty || out == text) return null;
    return (masked: out, terms: terms);
  }

  String _trimQuotes(String raw) {
    var t = raw.trim();
    if (t.length >= 2) {
      final String f = t.substring(0, 1);
      final String l = t.substring(t.length - 1);
      if ((f == '"' && l == '"') ||
          (f == '\u201c' && l == '\u201d') ||
          (f == '\u300c' && l == '\u300d')) {
        t = t.substring(1, t.length - 1).trim();
      }
    }
    return t;
  }

  /// 无上下文最小请求：整块/整批被上游「high risk」审核拒绝时，上下文里邻近块的
  /// 敏感内容（政治教材常见）会把无辜的块连坐；去掉 context/customPrompt/feedback
  /// 逐句单独重试。若整句仍被拒 → 用 [_refusalMaskTerms] 占位符遮罩后再试。
  Future<String?> _tryPlainSingle(
    OpenAiCompatProvider provider,
    String text, {
    String id = 'q',
    Map<String, String> glossary = const <String, String>{},
  }) async {
    if (text.trim().isEmpty) return null;
    final bool zhSimple = _zhTarget && !_zhTraditional;
    final String targetName = targetLangPromptName(targetLang);
    final String sysPlain = zhSimple
        ? '你是学术出版翻译。把用户给出的英文片段翻译成简体中文。只输出译文本身，不要解释，不要加引号.'
        : '你是专业翻译。把用户给出的文本翻译成 ' + targetName + '。只输出译文本身，不要解释，不要加引号。';
    String first;
    try {
      first = await liveChat(
        cfg,
        postJson,
        sysPlain,
        text,
      ).timeout(const Duration(seconds: 60));
    } catch (e) {
      Log.instance.warn(
        'transview',
        'PLAIN-SINGLE err id=' + id + ' ' + _shortErr(e),
      );
      return null;
    }
    final String t0 = _trimQuotes(first);
    if (t0.isNotEmpty && !_isRefusal(t0)) return _zhNorm(t0);
    // ② 占位符遮罩重试（仅内容审核拒答/空回复；网络错误已在上方返回）
    final mk = _maskRefusalTerms(text);
    if (mk != null) {
      final String sysMask = zhSimple
          ? '你是学术出版翻译。把用户给出的英文片段翻译成简体中文。保留 [TERM1]、[TERM2] 这类方括号占位符原样不变。只输出译文本身，不要解释，不要加引号.'
          : '你是专业翻译。把用户给出的文本翻译成 ' +
                targetName +
                '。保留 [TERM1]、[TERM2] 这类方括号占位符原样不变。只输出译文本身，不要解释，不要加引号。';
      try {
        final String second = await liveChat(
          cfg,
          postJson,
          sysMask,
          mk.masked,
        ).timeout(const Duration(seconds: 60));
        final String t1 = _trimQuotes(second);
        if (t1.isNotEmpty && !_isRefusal(t1)) {
          var ok = true;
          for (final String token in mk.terms.keys) {
            if (!t1.contains(token)) {
              ok = false;
              break;
            }
          }
          if (ok) {
            var restored = t1;
            mk.terms.forEach((String token, String zh) {
              restored = restored.replaceAll(token, zh);
            });
            restored = restored
                .replaceAll(RegExp(r'\s+([，。；：、！？）》】])'), r'$1')
                .replaceAll(RegExp(r'([（《【])\s+'), r'$1');
            Log.instance.info(
              'transview',
              'PLAIN-SINGLE masked id=' +
                  id +
                  ' terms=' +
                  mk.terms.length.toString(),
            );
            return _zhNorm(restored);
          }
        }
      } catch (e) {
        Log.instance.warn(
          'transview',
          'PLAIN-MASK err id=' + id + ' ' + _shortErr(e),
        );
      }
    }
    Log.instance.warn(
      'transview',
      'PLAIN-SINGLE refused id=' + id + ' len=' + text.length.toString(),
    );
    return null;
  }

  String _shortErr(Object e) {
    final String t = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 70 ? t.substring(0, 70) : t;
  }

  List<TranslateBlock> _stored = const <TranslateBlock>[];
  int _pageCount = 0;

  bool _pageDone(int p) => _states[p]?.status == PageStatus.done;

  /// 页面滚动优先：用户滚到另一张还没 done 的页（focus 变了）→ 当前页让路。
  /// 当前页剩的段留给补译轮回/下次 resume（已译部分已写回块并落盘）。
  bool _shouldPreempt(int page) {
    if (_stop) return false;
    final int fp = _settledFocus().clamp(0, _pageCount - 1);
    if (fp == page) return false;
    if (_pageDone(fp) || _states[fp]?.status == PageStatus.skipped)
      return false;
    // 只在「焦点页还没译完」时让路；让路点在批量之间（不取消已发 HTTP），
    // 已回来的译文先落盘、页保持 queued，稍后按缓存续译，不丢已花的钱。
    return true;
  }

  /// 等焦点稳定 settle（默认 350ms）：用户还在滚时不要一页页空转（日志里
  /// BATCH batches=0 的根因就是滚动连续抢占 + tried 已记录）。
  Future<bool> _waitFocusSettled(int focus, {int settleMs = 180}) async {
    final Stopwatch sw = Stopwatch()..start();
    while (!_stop) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_stop) return false;
      final int fp = focusPage().clamp(0, _pageCount - 1);
      if (fp != focus) return false;
      if (sw.elapsedMilliseconds >= settleMs) return true;
    }
    return false;
  }

  bool get _zhTarget => targetLang.trim().toLowerCase().startsWith('zh');

  bool get _zhTraditional {
    final String l = targetLang.trim().toLowerCase();
    return l.contains('tw') ||
        l.contains('hant') ||
        l.contains('hk') ||
        l.contains('traditional');
  }

  /// 目标语言是简体中文时把繁体/异体字规范成简体（繁体目标不动）。
  String _zhNorm(String s) =>
      _zhTarget && !_zhTraditional ? toSimplifiedChinese(s) : s;

  /// 把 raw 里有效且校验通过的译文写回块（含 cont 两半）并落盘。
  Future<void> _persistPartial(
    PagePlan plan,
    List<TranslateBlock> blocks,
    List<String> raw,
  ) async {
    var any = false;
    for (var k = 0; k < plan.items.length && k < raw.length; k++) {
      final String t = _zhNorm(raw[k]);
      if (t.trim().isEmpty) continue;
      final TranslateItem item = plan.items[k];
      final CheckResult c = checkItem(
        item,
        t,
        targetLang: targetLang,
        lenient: true,
      );
      if (!c.ok) continue;
      final List<(String, String)> parts = displayParts(
        item,
        t,
        targetLang: targetLang,
      );
      for (final (String id, String text) in parts) {
        if (item.block.id == id) {
          item.block.translatedText = text;
          any = true;
        } else if (item.cont != null && item.cont!.block.id == id) {
          item.cont!.block.translatedText = text;
          any = true;
        }
      }
    }
    if (any) {
      await TranslationStore.save(
        bookKey,
        targetLang,
        blocks,
        authoritative: true,
      );
    }
  }

  static TranslateBlock _withoutTranslation(TranslateBlock b) => TranslateBlock(
    id: b.id,
    page: b.page,
    kind: b.kind,
    bboxPx: b.bboxPx,
    bboxPt: b.bboxPt,
    linesPt: b.linesPt,
    sourceText: b.sourceText,
    spanIds: b.spanIds,
    fontSizePt: b.fontSizePt,
    lineHeightRatio: b.lineHeightRatio,
    fontFamily: b.fontFamily,
    textColor: b.textColor,
    rotation: b.rotation,
    streamOrder: b.streamOrder,
  );

  /// 跨栏续句项（cont）的缓存重建：两半各自的译文都在 store 里时，用断栏标记
  /// 拼回 merged raw 并通过校验 → 不必为它再发一次单条重译请求。
  String? _mergedCached(TranslateItem it) {
    final Continuation? cont = it.cont;
    if (cont == null) {
      final String t = it.block.translatedText?.trim() ?? '';
      return t.isEmpty ? null : t;
    }
    final String a = it.block.translatedText?.trim() ?? '';
    final String b = cont.block.translatedText?.trim() ?? '';
    if (a.isEmpty || b.isEmpty) return null;
    final String marker = '{v' + (cont.offset - 1).toString() + '}';
    final String merged = a + ' ' + marker + ' ' + b;
    final CheckResult r = checkItem(
      it,
      merged,
      targetLang: targetLang,
      lenient: true,
    );
    return r.ok ? r.text : null;
  }

  /// 单页 OCR 回退（本地 ONNX PP-OCR；只扫当前页，结果按页缓存）。
  Future<List<Map<String, dynamic>>> _ocrSpansForPage(int page) async {
    final List<Map<String, dynamic>>? cached = _ocrFallbackCache[page];
    if (cached != null) return cached;
    final Stopwatch sw = Stopwatch()..start();
    Log.instance.info('transview', 'OCR-FALLBACK-START page=' + page.toString());
    try {
      final String? modelsDir = await ensureOcrModelsDir();
      Log.instance.info(
        'transview',
        'OCR-FALLBACK-MODELS page=' +
            page.toString() +
            ' dir=' +
            (modelsDir ?? 'null') +
            ' ms=' +
            sw.elapsedMilliseconds.toString(),
      );
      if (modelsDir == null) {
        Log.instance.warn(
          'transview',
          'OCR-FALLBACK-NOMODELS page=' + page.toString(),
        );
        return const <Map<String, dynamic>>[];
      }
      Log.instance.info(
        'transview',
        'OCR-FALLBACK-CALL page=' +
            page.toString() +
            ' pageCount=' +
            _pageCount.toString() +
            ' pdf=' +
            pdfPath.split(Platform.pathSeparator).last +
            ' ms=' +
            sw.elapsedMilliseconds.toString(),
      );
      final List<String> ocrWarnings = <String>[];
      final List<Object?> raw = await ocrSpansByPage(
        pdfPath,
        pageCount: _pageCount,
        dpi: 200,
        modelsDir: modelsDir,
        onlyPages: <int>{page},
        useGpu: ocrUseGpu,
        warnings: ocrWarnings,
        onProgress: (String m) =>
            Log.instance.info('transview', 'OCR-PROG ' + m),
        onPageDone: (int i, Map<String, dynamic> pg) => Log.instance.info(
          'transview',
          'OCR-PAGEDONE ' +
              i.toString() +
              ' spans=' +
              ((pg['spans'] as List?)?.length ?? -1).toString() +
              ' ms=' +
              sw.elapsedMilliseconds.toString(),
        ),
        shouldCancel: () => _stop,
      );
      if (ocrWarnings.isNotEmpty) {
        Log.instance.warn(
          'transview',
          'OCR-WARN ' + ocrWarnings.join(' | '),
        );
      }
      Log.instance.info(
        'transview',
        'OCR-FALLBACK-RET page=' +
            page.toString() +
            ' raw=' +
            raw.length.toString() +
            ' ms=' +
            sw.elapsedMilliseconds.toString(),
      );
      List<Map<String, dynamic>> got = const <Map<String, dynamic>>[];
      for (final Object? p in raw) {
        if (p is! Map) continue;
        final Map pm = p as Map;
        final Object? pi = pm['page_index'];
        if (raw.length > 1 && pi is num && pi.toInt() != page) continue;
        final Object? sp = pm['spans'];
        if (sp is List) {
          got = <Map<String, dynamic>>[
            for (final Object? s in sp)
              if (s is Map) Map<String, dynamic>.from(s as Map),
          ];
          break;
        }
      }
      _ocrFallbackCache[page] = got;
      Log.instance.info(
        'transview',
        'OCR-FALLBACK page=' +
            page.toString() +
            ' spans=' +
            got.length.toString() +
            ' ms=' +
            sw.elapsedMilliseconds.toString(),
      );
      return got;
    } catch (e) {
      Log.instance.warn(
        'transview',
        'OCR-FALLBACK-FAIL page=' + page.toString() + ' ' + e.toString(),
      );
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<TranslateBlock>> _loadBlocks(int page) async {
    final Stopwatch swAll = Stopwatch()..start();
    final Stopwatch swS = Stopwatch()..start();
    List<Map<String, dynamic>> spans;
    try {
      spans = await pageSpansIsolated(pdfPath, page, 200);
    } catch (_) {
      spans = spansFromTextLayer(pdfPath, page, dpi: 200);
    }
    // 扫描页回退：文字层去空白后不足 8 个字符 → 本地 ONNX OCR 这一页，
    // 用 OCR spans 走同一条 blocksFromSpans/翻译/涂白渲染链。
    if (textLayerTooEmptyForOcr(spans)) {
      final List<Map<String, dynamic>> ocr = await _ocrSpansForPage(page);
      if (ocr.isNotEmpty) {
        spans = ocr;
      }
    }
    final int spansMs = swS.elapsedMilliseconds;

    int layoutMs = 0;
    List<LayoutBox> boxes = const <LayoutBox>[];
    if (spans.isNotEmpty) {
      final List<LayoutBox>? hit = _layoutCache[page];
      if (hit != null) {
        boxes = hit;
      } else {
        final Stopwatch swL = Stopwatch()..start();
        boxes = await _layoutBoxesForPage(pdfPath, page);
        layoutMs = swL.elapsedMilliseconds;
        _layoutCache[page] = boxes;
      }
    }

    final Stopwatch swB = Stopwatch()..start();
    final List<TranslateBlock> blocks = spans.isEmpty
        ? <TranslateBlock>[]
        : blocksFromSpans(
            page: page,
            spans: spans,
            layoutBoxes: boxes,
            dpi: 200,
          );
    // 目录页判定（≥6 个纯数字 other 块）：旧 join 会把左右栏的目录条目粘在一起，
    // 旧译文按块切回会错位（p14/15/16 的「人物：古德勒克·乔纳森！■，」）。
    var tocNum = 0;
    for (final TranslateBlock b in blocks) {
      if (b.kind == BlockKind.other &&
          RegExp(r'^\d{1,4}$').hasMatch(b.sourceText.trim())) {
        tocNum++;
      }
    }
    final bool looksToc = tocNum >= 6;
    // 缓存复用口径：
    //  - 同一抽取版本（extractVersion）的整页译文 → 复用；
    //  - 旧版本（v3–v6）的非目录页 → 也复用（逐块校验 id+原文+样式签名+坏译卫生，
    //    匹配不上的块才重译）。R115 改成一刀切 ep==7，导致 60 页已译内容全部重译、
    //    每页 20–100s 等 API —— 用户实测「每页都发呆」的直接原因；
    //  - 旧版本的目录页 → 只有 ep>=6（ToC 跳过 join 修复已在 v6 起）才复用；
    //    v3–v5 的目录页旧 join 错译仍整页重译。
    //  - v8（悬挂编号 span 合并）只改块切分：非目录页旧译文逐块按 id+原文匹配，
    //    匹配不上的块（如 p295 学习目标）单独重译，不再整页重来。
    final int? ep = _storeExtractPages[page];
    final bool cacheTrusted =
        ep == TranslationStore.extractVersion ||
        (ep != null && (!looksToc || ep >= 6));
    final Map<String, TranslateBlock> cached = <String, TranslateBlock>{
      if (cacheTrusted)
        for (final TranslateBlock b in _stored)
          if (b.page == page) b.id: b,
    };
    String normSrc(String x) => x.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 样式段签名（buildJob 按 styleRuns 生成 <sN>）：缓存译文的 <sN> 是按旧 styleInfo
    // 生成的；样式签名变了（如 ToC 样式修复/抽取版本升级）就不能复用旧译文，否则
    // 粗体/颜色还是旧样子（「依然颜色传染、粗体消失」就是这么来的）→ 丢掉让这块重译。
    List<String> styleSigOf(TranslateBlock blk) {
      final List<List<int>>? runs = blk.styleRuns;
      final List<String> out = <String>[];
      if (runs == null || runs.isEmpty) return out;
      final List<List<int>> sorted = List<List<int>>.of(runs)
        ..sort((List<int> x, List<int> y) => x[0].compareTo(y[0]));
      for (final List<int> rr in sorted) {
        if (rr.length < 3 || rr[1] <= rr[0]) continue;
        // 覆盖范围也要进签名：旧 ToC 译文只把 "The Economy Connection" 标粗
        // （Democracy: 因 BdCn 漏判），修正后整条标题粗 → 必须让旧 tags 失效重译，
        // 否则旧译文里 "民主：" 永远在标签外（不粗）。只看 packed 去重会漏掉这种变化。
        out.add(
          rr[0].toString() + ':' + rr[1].toString() + ':' + rr[2].toString(),
        );
      }
      return out;
    }

    for (final TranslateBlock b in blocks) {
      final TranslateBlock? old = cached[b.id];
      if (old == null) continue;
      // 块 id 只是页内顺序号：原文文本变了（如文字层抽取修复：drop cap 乱码/目录
      // 页码 "1 10"）就不能再用旧译文，否则错位复用到新原文上（Preface 丢开头）。
      if (normSrc(old.sourceText) != normSrc(b.sourceText)) continue;
      final String? t = old.translatedText;
      if (t == null || t.trim().isEmpty) continue;
      // 坏缓存卫生：源有 ≥2 个拉丁字母，旧译文却是「无汉字且 ≠ 原文」的垃圾
      // （ToC 页码被错配到标题：'An Elite Game' → '410 410'）→ 不复用，重译。
      final int latinN = RegExp(r'[A-Za-z]').allMatches(b.sourceText).length;
      String squash(Object? x) =>
          (x ?? '').toString().replaceAll(RegExp(r'\s+'), '').toLowerCase();
      if (latinN >= 2 &&
          !RegExp(r'[\u4e00-\u9fff]').hasMatch(t) &&
          squash(t) != squash(b.sourceText)) {
        continue;
      }
      final List<String> oldSig = styleSigOf(old);
      final List<String> newSig = styleSigOf(b);
      if (oldSig.isNotEmpty &&
          newSig.isNotEmpty &&
          oldSig.join('|') != newSig.join('|')) {
        continue;
      }
      // 旧缓存（富文本上线前存的）：原文这块有字符级样式段，但缓存没有 styleInfo
      // → 丢掉缓存让它重译（否则永远按块级采样色渲染：无粗体/颜色，还可能发灰）。
      if (keepStyle &&
          (old?.styleInfo == null || old!.styleInfo!.isEmpty) &&
          b.styleRuns != null &&
          b.styleRuns!.isNotEmpty) {
        continue;
      }
      b.translatedText = t;
      if (old?.styleInfo != null) b.styleInfo = old!.styleInfo;
    }
    // 旧缓存卫生：修复块切分/批内串位后的坏缓存不能继续顶用（否则新原文配旧错译）。
    final List<TranslateBlock> withTr = <TranslateBlock>[
      for (final TranslateBlock b in blocks)
        if ((b.translatedText ?? '').trim().isNotEmpty) b,
    ];
    final bool zhTarget = _zhTarget;
    for (final TranslateBlock b in withTr) {
      final String rawT = b.translatedText!.trim();
      final String plainT = transPlainNoTags(rawT);
      var bad = false;
      // ① 译文开头是 <s0>…</s0>，但原文第一个样式段不在开头 → 模型把上一条
      //    （标题）的译文/标签抄来了（p29_b5 的 <s0>亚里士多德</s0>）。
      if (rawT.startsWith('<s') &&
          (b.styleRuns == null ||
              b.styleRuns!.isEmpty ||
              b.styleRuns!.first[0] > 1)) {
        bad = true;
      }
      // ①b 译文与原文相同（去标签/空白/大小写）且原文是普通英文词（如 glossary 的
      //    nation/state/sovereignty）→ 旧缓存把英文原样当译文，必须丢弃重译。
      final String squashTr0 = plainT
          .replaceAll(RegExp(r'\s+'), '')
          .toLowerCase();
      final String squashSrc0 = transPlainNoTags(b.sourceText)
          .replaceAll(RegExp(r'\s+'), '')
          .toLowerCase();
      if (zhTarget &&
          squashTr0.isNotEmpty &&
          squashTr0 == squashSrc0 &&
          !identicalTranslationAcceptable(b.sourceText)) {
        bad = true;
      }
      // ①c 译文残留成句英文 / 全是乱码英文（部分装配未清干净）→ 丢弃缓存重译。
      if (zhTarget &&
          looksLikeUntranslatedEnglishLeftover(plainT, b.sourceText)) {
        bad = true;
      }
      // ①d 译文以悬空标点/「的」开头（缺前半句，如 p31_b8「的制度或政府要素。」、
      //    p35_b10「；商品和服务的总和」）→ 丢弃缓存重译。
      final String trPref = plainT.trimLeft();
      final String srcPref = b.sourceText.trimLeft();
      if (zhTarget &&
          trPref.isNotEmpty &&
          (RegExp(r'^[；，。、：;,]').hasMatch(trPref) ||
              (trPref.startsWith('的') &&
                  !RegExp(
                    r'^(?:of|the|a|an)\b',
                    caseSensitive: false,
                  ).hasMatch(srcPref)))) {
        bad = true;
      }
      // ② 长度离谱：英文词数 vs 译文汉字数（极小碎片配一大段 / 大段配极小译文）。
      final int words = RegExp(r'[A-Za-z]+').allMatches(b.sourceText).length;
      final int han = RegExp(r'[\u4e00-\u9fff]').allMatches(plainT).length;
      final bool mixedLeft = RegExp(r'[A-Za-z]{3,}[,.;:!?]?\s+[A-Za-z]{3,}')
          .hasMatch(plainT);
      if (zhTarget &&
          words >= 3 &&
          (han > words * 7 + 10 ||
              (words >= 6 && han < words * 8 ~/ 10 && !mixedLeft))) {
        bad = true;
      }
      // ④ 目录页（≥6 个纯数字 other 块）：项目符号/页码错配 —— 源无 ■ 而译文有 ■
      //    （或反之），或译文是纯数字/标点（页码当译文）→ 丢弃重译。
      if (looksToc) {
        final bool srcB = b.sourceText.trimLeft().startsWith('■');
        final bool trB = plainT.contains('■');
        if (srcB != trB) bad = true;
        if (RegExp(r'^[\d\s.,;:()\-]+$').hasMatch(plainT.trim())) bad = true;
      }
      if (bad) {
        b.translatedText = null;
        b.styleInfo = null;
      }
    }
    // ③ 同页两块译文互相包含（其中一块其实是另一块的前缀/重复）：清掉短的那块。
    final Map<String, String> srcNorm = <String, String>{
      for (final TranslateBlock b in blocks) b.id: normSrc(b.sourceText),
    };
    for (final TranslateBlock a in withTr) {
      final String ta = (a.translatedText ?? '').trim();
      if (ta.length < 8) continue;
      for (final TranslateBlock c in withTr) {
        if (identical(a, c)) continue;
        final String tc = (c.translatedText ?? '').trim();
        if (tc.length > ta.length &&
            srcNorm[a.id] != srcNorm[c.id] &&
            tc.contains(ta)) {
          a.translatedText = null;
          a.styleInfo = null;
          break;
        }
      }
    }
    final int blocksMs = swB.elapsedMilliseconds;
    Log.instance.info(
      'transview',
      'LOAD page=' +
          page.toString() +
          ' spans=' +
          spansMs.toString() +
          'ms' +
          ' layout=' +
          layoutMs.toString() +
          'ms' +
          ' boxes=' +
          boxes.length.toString() +
          ' blocks=' +
          blocksMs.toString() +
          'ms' +
          ' n=' +
          blocks.length.toString() +
          ' total=' +
          swAll.elapsedMilliseconds.toString() +
          'ms',
    );
    _blocksByPage[page] = blocks;
    return blocks;
  }

  bool _storedPageComplete(int page) {
    if (_storeExtractPages[page] != TranslationStore.extractVersion) {
      return false;
    }
    final List<TranslateBlock> trans = <TranslateBlock>[
      for (final TranslateBlock b in _stored)
        if (b.page == page && b.kind.translatable) b,
    ];
    if (trans.isEmpty) return false;
    final bool zhTarget = _zhTarget;
    for (final TranslateBlock b in trans) {
      final String raw = (b.translatedText ?? '').trim();
      if (raw.isEmpty) return false;
      // 缓存卫生也要过：否则 v15 页（全非空）里混着残留英文/原样英文/悬空前缀
      // 仍会 LOAD-SKIP 直接渲染（p44_b11 残留英文句就是因为跳过 _loadBlocks 卫生检查）。
      final String plain = transPlainNoTags(raw);
      if (zhTarget &&
          looksLikeUntranslatedEnglishLeftover(plain, b.sourceText)) {
        return false;
      }
      final String sqT = plain.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      final String sqS = transPlainNoTags(b.sourceText)
          .replaceAll(RegExp(r'\s+'), '')
          .toLowerCase();
      if (zhTarget &&
          sqT.isNotEmpty &&
          sqT == sqS &&
          !identicalTranslationAcceptable(b.sourceText)) {
        return false;
      }
      final String pref = plain.trimLeft();
      final String srcPref = b.sourceText.trimLeft();
      if (zhTarget &&
          pref.isNotEmpty &&
          (RegExp(r'^[；，。、：;,]').hasMatch(pref) ||
              (pref.startsWith('的') &&
                  !RegExp(
                    r'^(?:of|the|a|an)\b',
                    caseSensitive: false,
                  ).hasMatch(srcPref)))) {
        return false;
      }
    }
    return true;
  }

  /// 页的块：**store 命中且抽取版本一致的全译页 → 直接用 store 块，不跑 spans/layout**
  /// （解析缓存与翻译缓存分离；解析=LOAD，翻译=store。12:52 日志里回访已译页每页
  ///  还要 plan=170–230ms+ 的 LOAD，就是这里省掉）。
  /// 去掉译文但保留源块几何/样式（强制重译用；与新译文落盘前旧 store 不动）。
  static TranslateBlock _stripTranslation(TranslateBlock b) => TranslateBlock(
    id: b.id,
    page: b.page,
    kind: b.kind,
    bboxPx: b.bboxPx,
    bboxPt: b.bboxPt,
    linesPt: b.linesPt,
    sourceText: b.sourceText,
    spanIds: b.spanIds,
    fontSizePt: b.fontSizePt,
    lineHeightRatio: b.lineHeightRatio,
    fontFamily: b.fontFamily,
    styleRuns: b.styleRuns,
    textColor: b.textColor,
    rotation: b.rotation,
    streamOrder: b.streamOrder,
  );

  Future<List<TranslateBlock>> _blocksForPage(int page) async {
    if (forceRetranslatePages.contains(page)) {
      final List<TranslateBlock> stored = <TranslateBlock>[
        for (final TranslateBlock b in _stored)
          if (b.page == page) b,
      ];
      final bool storedUsable =
          _storeExtractPages[page] == TranslationStore.extractVersion &&
          stored.isNotEmpty;
      final List<TranslateBlock> base = storedUsable
          ? stored
          : await _loadBlocks(page);
      final List<TranslateBlock> fresh = <TranslateBlock>[
        for (final TranslateBlock b in base) _stripTranslation(b),
      ];
      Log.instance.info(
        'transview',
        'FORCE-RETRANSLATE page=' +
            page.toString() +
            ' blocks=' +
            fresh.length.toString() +
            ' source=' +
            (storedUsable ? 'store' : 'load'),
      );
      _blocksByPage[page] = fresh;
      return fresh;
    }
    if (_storedPageComplete(page)) {
      final List<TranslateBlock> bl = <TranslateBlock>[
        for (final TranslateBlock b in _stored)
          if (b.page == page) b,
      ];
      Log.instance.info(
        'transview',
        'LOAD-SKIP page=' +
            page.toString() +
            ' blocks=' +
            bl.length.toString() +
            ' (store全译 + 抽取版本一致)',
      );
      return bl;
    }
    return _loadBlocks(page);
  }

  /// 建/取某页 plan（同页并发去重：预取与正式翻译同时要同一页只 LOAD 一次）。
  Future<PagePlan> _ensurePageLoaded(int page) async {
    final PagePlan? had = _plans[page];
    if (had != null) return had;
    final Future<PagePlan>? inflight = _planLoading[page];
    if (inflight != null) return inflight;
    final Future<PagePlan> f = () async {
      final List<TranslateBlock> blocks = await _blocksForPage(page);
      // 修复：跳 LOAD 的分支也要把 blocks 记进 _blocksByPage（_translatePage 从这里取）。
      _blocksByPage[page] = blocks;
      final PagePlan p = planBlocks(
        pageIndex: page,
        blocks: blocks,
        keepStyle: keepStyle,
      );
      _plans[page] = p;
      return p;
    }();
    _planLoading[page] = f;
    try {
      return await f;
    } finally {
      _planLoading.remove(page);
    }
  }

  /// 等 API 的空档预取后面 2 页的 spans+版面并建 plan（解析与翻译解耦）。
  /// 已 plan / 已译 / 正在预取的页跳过；只碰纯数据，不写状态机。
  void _prefetchAhead(int page) {
    for (final int p in <int>[page + 1, page + 2]) {
      if (p < 0 || p >= _pageCount) continue;
      if (_plans.containsKey(p) || _prefetching.contains(p)) continue;
      if (_raw[p] != null || _pageDone(p)) continue;
      _prefetching.add(p);
      unawaited(() async {
        final Stopwatch sw = Stopwatch()..start();
        try {
          if (_stop) return;
          final PagePlan plan = await _ensurePageLoaded(p);
          Log.instance.info(
            'transview',
            'PREFETCH page=' +
                p.toString() +
                ' items=' +
                plan.items.length.toString() +
                ' ms=' +
                sw.elapsedMilliseconds.toString(),
          );
          _actEvent(
            '预取第 ' +
                (p + 1).toString() +
                ' 页就绪（' +
                plan.items.length.toString() +
                ' 块，' +
                sw.elapsedMilliseconds.toString() +
                'ms）',
          );
        } catch (e) {
          Log.instance.warn(
            'transview',
            'PREFETCH fail page=' + p.toString() + ' ' + e.toString(),
          );
          _actEvent('预取第 ' + (p + 1).toString() + ' 页失败');
        } finally {
          _prefetching.remove(p);
        }
      }());
    }
  }

  Future<PagePlan> _ensurePlan(int page) async {
    final PagePlan plan = await _ensurePageLoaded(page);
    // A priority page must keep its first block unless the preceding page
    // is already translating it. Loading an unscheduled page is not enough.
    if (_raw[page] == null && page > 0 &&
        _activePages.contains(page - 1) && _raw[page - 1] == null) {
      final PagePlan? previous = _plans[page - 1];
      if (previous != null) linkPages(previous, plan);
    }
    if (page + 1 < _pageCount && _raw[page] == null && _raw[page + 1] == null) {
      final PagePlan next = await _ensurePageLoaded(page + 1);
      if (_raw[page] == null && _raw[page + 1] == null) linkPages(plan, next);
    }
    return plan;
  }

  /// PaperBridge 页级上下文复核（可选）：把整页原文+当前译文交给模型，只接收
  /// 确需修改的条目（纠错 JSON）；逐条用 checkItem 校验，且候选校验结果不比首轮差
  /// 才采纳（不回退保留首轮）。返回实际改动的块数。
  Future<int> _pageContextReviewFix(
    int page,
    PagePlan plan,
    List<String> raw,
  ) async {
    final List<int> ks = <int>[
      for (var k = 0; k < plan.items.length && k < raw.length; k++)
        if (raw[k].trim().isNotEmpty) k,
    ];
    if (ks.isEmpty) return 0;
    final List<({String itemId, String source, String translation})> items =
        <({String itemId, String source, String translation})>[
          for (final int k in ks)
            (
              itemId: plan.items[k].block.id,
              source: plan.items[k].text,
              translation: raw[k],
            ),
        ];
    String resp;
    try {
      resp = await liveChat(
        cfg,
        postJson,
        buildPageContextReviewSystemPrompt(
          targetLanguage: targetLangPromptName(targetLang),
        ),
        buildPageContextReviewUserPrompt(items),
      ).timeout(const Duration(seconds: 120));
    } catch (e) {
      Log.instance.warn(
        'transview',
        'PAGE-REVIEW-FAIL page=' + page.toString() + ' ' + _shortErr(e),
      );
      return 0;
    }
    final List<PageReviewFix> fixes = parsePageContextReviewResponse(resp);
    if (fixes.isEmpty) return 0;
    final Map<String, int> idToK = <String, int>{
      for (final int k in ks) plan.items[k].block.id: k,
    };
    int changed = 0;
    for (final PageReviewFix fx in fixes) {
      final int? k = idToK[fx.itemId];
      if (k == null) continue;
      final String cand = _zhNorm(fx.translatedText.trim());
      final String cur = raw[k];
      if (cand.isEmpty || cand == cur) continue;
      // 不回退：候选必须过 checkItem；若首轮本来校验通过、候选不通过 → 保留首轮。
      final CheckResult cNew = checkItem(
        plan.items[k],
        cand,
        targetLang: targetLang,
        lenient: true,
      );
      if (!cNew.ok) {
        Log.instance.info(
          'transview',
          'PAGE-REVIEW-REJECT page=' +
              page.toString() +
              ' k=' +
              k.toString() +
              ' status=' +
              cNew.status,
        );
        continue;
      }
      raw[k] = cand;
      changed++;
    }
    if (changed > 0) {
      Log.instance.info(
        'transview',
        'PAGE-REVIEW-FIX page=' +
            page.toString() +
            ' fixed=' +
            changed.toString(),
      );
    }
    return changed;
  }

  /// RetainPDF 审校 + 定点修订（可选）：对已译块做 review，仅对有问题的块请模型给
  /// 最小编辑操作（replace/insert_after），只采纳合法且非空的修改；最后跑确定性 QA
  /// 记日志（只报告，不改写）。返回实际改动的块数。
  Future<int> _reviewPageFix(int page, PagePlan plan, List<String> raw) async {
    final List<int> ks = <int>[
      for (var k = 0; k < plan.items.length && k < raw.length; k++)
        if (raw[k].trim().isNotEmpty) k,
    ];
    if (ks.isEmpty) return 0;
    Future<String> chat(String system, String user) =>
        liveChat(cfg, postJson, system, user);
    int fixed = 0;
    for (var off = 0; off < ks.length; off += 8) {
      if (_stop) break;
      final List<int> chunk = ks.sublist(off, math.min(off + 8, ks.length));
      final List<ReviewInput> inputs = <ReviewInput>[
        for (final int k in chunk)
          ReviewInput(
            itemId: plan.items[k].block.id,
            page: page,
            source: plan.items[k].text,
            translation: raw[k],
            contextBefore: k > 0 ? plan.items[k - 1].text : null,
            contextAfter: k + 1 < plan.items.length
                ? plan.items[k + 1].text
                : null,
            lockedTerms: _glossary,
            qaFlags: const <String>[],
          ),
      ];
      final List<ReviewFinding> findings = await reviewTranslations(
        chat: chat,
        items: inputs,
        styleNotes: _styleNotes,
      );
      if (findings.isEmpty) continue;
      final Map<String, List<ReviewFinding>> byId =
          <String, List<ReviewFinding>>{};
      for (final ReviewFinding f in findings) {
        byId.putIfAbsent(f.itemId, () => <ReviewFinding>[]).add(f);
      }
      final Map<String, int> idToK = <String, int>{
        for (final int k in chunk) plan.items[k].block.id: k,
      };
      final List<FixInput> fixInputs = <FixInput>[];
      byId.forEach((String id, List<ReviewFinding> fs) {
        final int? k = idToK[id];
        if (k == null) return;
        final String cur = raw[k];
        fixInputs.add(
          FixInput(
            itemId: id,
            source: plan.items[k].text,
            translation: cur,
            issues: fs,
            lockedTerms: _glossary,
            maxChars: cur.length + 40,
            mayGrow: true,
          ),
        );
      });
      if (fixInputs.isEmpty) continue;
      final String fixRaw = await chat(
        buildRefineFixSystemPrompt(),
        buildRefineFixUserPrompt(fixInputs),
      );
      final List<Map<String, Object?>> fixes = parseRefineFixResponse(fixRaw);
      for (final Map<String, Object?> fx in fixes) {
        final String id = (fx['item_id'] ?? '').toString();
        final int? k = idToK[id];
        if (k == null) continue;
        final List<FixEdit> edits =
            (fx['edits'] as List?)?.cast<FixEdit>() ?? const <FixEdit>[];
        if (edits.isEmpty) continue;
        final String cur = raw[k];
        final String? fixedT = applyFixEdits(
          cur,
          edits,
          maxChars: cur.length + 40,
          mayGrow: true,
        );
        if (fixedT == null || fixedT == cur || fixedT.trim().isEmpty) continue;
        raw[k] = _zhNorm(fixedT.trim());
        fixed++;
      }
    }
    if (fixed > 0) {
      Log.instance.info(
        'transview',
        'REVIEW-FIX page=' + page.toString() + ' fixed=' + fixed.toString(),
      );
    }
    try {
      final List<TranslateBlock> qaBlocks = <TranslateBlock>[
        for (var k = 0; k < plan.items.length && k < raw.length; k++)
          plan.items[k].block.withTranslation(
            raw[k].trim().isEmpty ? null : raw[k],
          ),
      ];
      final TranslationQaReport qa = runTranslationQa(
        blocks: qaBlocks,
        sourceLang: sourceLang.trim().isEmpty ? 'auto' : sourceLang.trim(),
        targetLang: targetLang,
        glossary: _glossary,
        validator: TranslationValidator(),
      );
      Log.instance.info(
        'transview',
        'QA page=' + page.toString() + ' ' + qa.toString(),
      );
    } catch (_) {}
    return fixed;
  }

  /// RetainPDF 译前准备（可选）：抽前两页原文 → 术语预扫+审定、领域推断、风格指南。
  /// 术语并入 _glossary（用户填的优先，不被覆盖）；风格指南拼进 batch/single 提示词。
  /// 任一步失败只记日志不阻塞翻译（同 document_translator 的容错）。
  Future<void> _preparePreScan(int pageCount) async {
    final Stopwatch sw = Stopwatch()..start();
    final List<String> segments = <String>[];
    final int maxP = math.min(2, pageCount);
    for (int p = 0; p < maxP && segments.length < 160; p++) {
      if (_stop) return;
      try {
        final List<TranslateBlock> bs = await _blocksForPage(p);
        for (final TranslateBlock b in bs) {
          final String t = b.sourceText.trim();
          if (t.isEmpty) continue;
          segments.add(t.length > 600 ? t.substring(0, 600) : t);
          if (segments.length >= 160) break;
        }
      } catch (_) {}
    }
    if (segments.isEmpty) return;
    final StringBuffer sampleBuf = StringBuffer();
    for (final String t in segments.take(30)) {
      if (sampleBuf.length + t.length > 4000) break;
      sampleBuf.writeln(t);
    }
    final String sample = sampleBuf.toString().trim();
    final String name = targetLangPromptName(targetLang);
    Future<String> chat(String system, String user) =>
        liveChat(cfg, postJson, system, user);
    try {
      final List<ReviewedTerm> terms = await prescanAndReviewTerms(
        chat: chat,
        segments: segments.take(80).toList(),
        targetLanguage: name,
        lockedTerms: _glossary,
      );
      final Map<String, String> locked = lockedGlossaryFromReviewed(terms);
      locked.forEach((String k, String v) {
        _glossary.putIfAbsent(k, () => v);
      });
      DomainGuidance? domain;
      StyleGuide? style;
      try {
        domain = await inferDomain(chat: chat, sampleText: sample);
        style = await generateStyleGuide(
          chat: chat,
          domain: domain,
          terms: terms,
          sampleText: sample,
          targetLanguage: name,
        );
      } catch (_) {}
      final List<String> parts = <String>[];
      if (domain != null) {
        if (domain.domain.trim().isNotEmpty)
          parts.add('领域：' + domain.domain.trim());
        if (domain.translationGuidance.trim().isNotEmpty) {
          parts.add(domain.translationGuidance.trim());
        }
      }
      if (style != null) {
        if (style.register.trim().isNotEmpty)
          parts.add('语体：' + style.register.trim());
        if (style.audience.trim().isNotEmpty)
          parts.add('读者：' + style.audience.trim());
        for (final StyleRule r in style.rules) {
          if (r.rule.trim().isNotEmpty) parts.add('规则：' + r.rule.trim());
        }
        if (style.doNotTranslate.isNotEmpty) {
          parts.add('不译：' + style.doNotTranslate.join('、'));
        }
        if (style.notes.trim().isNotEmpty) parts.add(style.notes.trim());
      }
      _styleNotes = parts.join('\n');
      Log.instance.info(
        'transview',
        'PRESCAN terms=' +
            terms.length.toString() +
            ' locked=' +
            locked.length.toString() +
            ' domain=' +
            (domain?.domain ?? '-') +
            ' styleRules=' +
            (style?.rules.length ?? 0).toString() +
            ' ms=' +
            sw.elapsedMilliseconds.toString(),
      );
    } catch (e) {
      Log.instance.warn('transview', 'PRESCAN-FAIL ' + _shortErr(e));
    }
  }

  Future<void> run({required int pageCount}) async {
    _pageCount = pageCount;
    _stored =
        await TranslationStore.load(bookKey, targetLang) ??
        const <TranslateBlock>[];
    _storeExtractPages = await TranslationStore.loadExtractPages(
      bookKey,
      targetLang,
    );
    // 请求 journal：读上轮记录记日志（续跑本身由 store 页级落盘保证）。
    try {
      final String exe = Platform.resolvedExecutable;
      final int sep = exe.lastIndexOf(Platform.pathSeparator);
      final String base = sep > 0
          ? exe.substring(0, sep)
          : Directory.current.path;
      _journalPath = translationJournalPath(
        exeBaseDir: base,
        bookKey: bookKey,
        lang: targetLang,
      );
      final JournalSummary js = readTranslationJournal(_journalPath);
      if (js.records > 0) {
        Log.instance.info(
          'transview',
          'JOURNAL found records=' +
              js.records.toString() +
              ' done=' +
              js.done.toString() +
              ' pagesDone=' +
              js.pagesDone.length.toString() +
              ' unmatched=' +
              js.unmatched.toString(),
        );
      }
    } catch (_) {}
    final Set<int> tried = <int>{};
    if (preScan && pageCount > 0 && !_stop) {
      await _preparePreScan(pageCount);
    }
    _startFocusTimer();
    _lastFocusSeen = _settledFocus().clamp(0, pageCount - 1);
    _runCursor = _lastFocusSeen;
    int focusServed = -1;
    _activity(
      'idle',
      '准备任务…',
      page: -1,
      event: '开始：共 ' + pageCount.toString() + ' 页',
    );
    // P4：跨页并发调度。同时最多 maxPages 页在飞（共享全局 API 池 concurrency）；
    // 焦点页永远最优先（可越过 maxPages 立即启动，其它在飞页在批边界让路）；
    // 游标顺序不变：焦点页之后 focus+1、focus+2… 顺序推进，只是多页的 API 等待重叠。
    final int maxPages = concurrency <= 1 ? 1 : math.min(4, concurrency);
    final Map<int, Future<int>> active = <int, Future<int>>{};
    void launch(int p) {
      tried.add(p);
      _activePages.add(p);
      active[p] = _translatePage(p).then((_) => p).whenComplete(() {
        _activePages.remove(p);
      });
    }

    while (!_stop && !_failed) {
      final int focus = _settledFocus().clamp(0, pageCount - 1);
      final bool focusChanged = focus != focusServed;
      bool focusPending = false;
      if (focusChanged) {
        focusServed = focus;
        _runCursor = (focus + 1) % pageCount;
        focusPending =
            !_pageDone(focus) && _states[focus]?.status != PageStatus.skipped;
        if (focusPending && !active.containsKey(focus)) {
          launch(focus);
          _activity(
            'idle',
            '当前页优先：第 ' + (focus + 1).toString() + ' 页',
            page: -1,
            event:
                '焦点页 ' +
                (focus + 1).toString() +
                ' 插队（接着译第 ' +
                (focus + 2).toString() +
                ' 页起）',
          );
          focusPending = false; // 已在飞，下面先别再铺背景页，等它拿完槽/完成
        }
      }
      // 焦点页在飞期间不铺新的背景页（避免背景页先占满池子）；焦点页已完成/不在飞时
      // 才把后台页填到 maxPages。
      final bool focusInFlight = active.containsKey(focus);
      if (!focusInFlight) {
        while (!_stop && !_failed && active.length < maxPages) {
          int? next;
          final int start = _runCursor >= 0 ? _runCursor : focus;
          for (int k = 0; k < pageCount; k++) {
            final int p = (start + k) % pageCount;
            if (tried.contains(p)) continue;
            if (active.containsKey(p) || _activePages.contains(p)) continue;
            if (_pageDone(p) || _states[p]?.status == PageStatus.skipped) {
              tried.add(p);
              continue;
            }
            next = p;
            break;
          }
          if (next == null) break;
          _runCursor = (next + 1) % pageCount;
          launch(next);
        }
      }
      if (active.isEmpty) break;
      // 最多等 150ms 就重评一次焦点（用户翻页后新焦点页不必等在飞页结束才启动；
      // 在飞页会在各自批边界检查 _shouldPreempt 让路，已发请求不取消）。
      final int? donePage = await Future.any<int?>(<Future<int?>>[
        ...active.values,
        Future<int?>.delayed(const Duration(milliseconds: 150), () => null),
      ]);
      if (donePage == null) continue;
      active.remove(donePage);
      if (_preemptedPages.remove(donePage)) {
        tried.remove(donePage); // 让路的页回队列，等游标/焦点再轮到
      }
      if (_failed) break;
    }
    // 收尾：若主循环是因为 _stop/_failed 退出，等在飞的页各自收尾（它们会看到 _stop）。
    if (active.isNotEmpty) {
      await Future.wait<int>(
        active.values.map((Future<int> f) => f.catchError((_) => -1)),
      );
      active.clear();
    }
    // 补译轮回：一轮里没 done 的页（queued/error —— 个别段没过校验 / 批请求失败）再补最多 2 轮；
    // skipped（保留原文/排不进）不重试。滚动抢占不消耗轮次、不记失败。
    for (var pass = 0; pass < 2 && !_stop && !_failed; pass++) {
      final Set<int> attempted = <int>{};
      var spin = 0;
      while (!_stop && !_failed) {
        final int focus = _settledFocus().clamp(0, pageCount - 1);
        final List<int> left = <int>[
          for (var p = 0; p < pageCount; p++)
            if (!attempted.contains(p) &&
                (_states[p]?.status == PageStatus.queued ||
                    _states[p]?.status == PageStatus.error))
              p,
        ];
        if (left.isEmpty) break;
        left.sort(
          (int a, int b) => (a - focus).abs().compareTo((b - focus).abs()),
        );
        final int p = left.first;
        _preemptedPages.remove(p);
        await _translatePage(p);
        if (_preemptedPages.remove(p)) {
          final int fpNow = _settledFocus().clamp(0, pageCount - 1);
          if (fpNow == focus) {
            spin++;
            if (spin >= 3) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
              if (spin >= 6) break;
            }
          } else {
            spin = 0;
          }
          continue;
        }
        spin = 0;
        attempted.add(p);
      }
    }
    // 跨页/整书 QA 汇总（确定性检查；只记日志不改写）：把本任务已译页的块合起来跑一次。
    if (!_stop) {
      try {
        final List<TranslateBlock> all = <TranslateBlock>[];
        _blocksByPage.forEach((int p, List<TranslateBlock> bs) {
          final List<String>? r = _raw[p];
          for (var k = 0; k < bs.length; k++) {
            final String? t =
                (r != null && k < r.length && r[k].trim().isNotEmpty)
                ? r[k]
                : bs[k].translatedText;
            if (t == null || t.trim().isEmpty) continue;
            all.add(bs[k].withTranslation(t));
          }
        });
        if (all.isNotEmpty) {
          final TranslationQaReport qa = runTranslationQa(
            blocks: all,
            sourceLang: sourceLang.trim().isEmpty ? 'auto' : sourceLang.trim(),
            targetLang: targetLang,
            glossary: _glossary,
            validator: TranslationValidator(),
          );
          Log.instance.info(
            'transview',
            'QA-ALL pages=' +
                _blocksByPage.length.toString() +
                ' ' +
                qa.toString(),
          );
        }
      } catch (_) {}
    }
    _activity(
      _stop ? 'paused' : (_failed ? 'error' : 'done'),
      _stop ? '已暂停' : (_failed ? '任务出错' : '队列已处理完'),
      page: -1,
      inflight: 0,
      event: _stop ? '已暂停' : (_failed ? '任务出错' : '队列处理完'),
    );
    _focusTimer?.cancel();
    _focusTimer = null;
    onState(_stop ? 'paused' : (_failed ? 'error' : 'done'));
  }

  /// 本批原文命中的用户术语（只注入出现过的，省 token/避免干扰）。
  Map<String, String> _glossaryFor(PagePlan plan, Iterable<int> ks) {
    if (_glossary.isEmpty || glossaryMode == 'off') {
      return const <String, String>{};
    }
    if (glossaryMode == 'all') return Map<String, String>.of(_glossary);
    final StringBuffer buf = StringBuffer();
    for (final int k in ks) {
      buf.writeln(plan.items[k].text);
    }
    final String hay = buf.toString().toLowerCase();
    final Map<String, String> out = <String, String>{};
    _glossary.forEach((String term, String tr) {
      final String t = term.trim().toLowerCase();
      if (t.isNotEmpty && hay.contains(t)) out[term] = tr;
    });
    return out;
  }

  /// 本块源文命中、但译文里没有出现指定译法的术语（PB/Retain 术语双路径检查）。
  /// 译文保留原术语（人名/缩写）也算已处理，不逼改。
  Set<String> _glossaryMissing(String srcText, String? trText) {
    if (_glossary.isEmpty || glossaryMode == 'off') return const <String>{};
    return glossaryMissingTerms(_glossary, srcText, trText);
  }

  /// 批次上下文：书名 + 篇首标题 + 最近已完成的 1–2 个前块原文/译文尾部 520 字。
  /// 用「向前找已完成」而不是固定 firstK-2/firstK-1：并发时前一批可能还没回来。
  List<String> _contextFor(
    PagePlan plan,
    List<String?> cached,
    Iterable<int> ks,
  ) {
    final List<String> out = <String>[];
    final bool keepContext =
        contextMode != 'off' &&
        (contextMode == 'all' || _contextNeeded(plan, ks));
    if (keepContext) {
      final String title = docTitle.trim();
      if (title.isNotEmpty) out.add('书名/题名（主题词线索）：' + title);
      var firstK = plan.items.length;
      for (final int k in ks) {
        if (k >= 0 && k < firstK) firstK = k;
      }
      for (var i = 0; i < firstK; i++) {
        final TranslateItem it = plan.items[i];
        if (it.block.kind != BlockKind.title) continue;
        final String src = transPlainNoTags(it.text).trim();
        if (src.isNotEmpty) {
          out.add('篇首标题：' + (src.length > 120 ? src.substring(0, 120) : src));
        }
        break;
      }
      var added = 0;
      for (var i = firstK - 1; i >= 0 && added < 2; i--) {
        if (i >= cached.length) continue;
        final String tr = (cached[i] ?? '').trim();
        if (tr.isEmpty) continue;
        final String src = plan.items[i].text.trim();
        final String st = src.length > 520
            ? src.substring(src.length - 520)
            : src;
        final String tt = tr.length > 520 ? tr.substring(tr.length - 520) : tr;
        out.add('前文原文与译文：' + jsonEncode(<String>[st, tt]));
        added++;
      }
    }
    for (final String m in _memoryFor(plan, ks)) {
      out.add(m);
    }
    return out;
  }

  /// RetainPDF context_mode=needed：只有半句/短块（缺句末标点或很短）才带上下文。
  bool _contextNeeded(PagePlan plan, Iterable<int> ks) {
    for (final int k in ks) {
      if (k < 0 || k >= plan.items.length) continue;
      final String t = plan.items[k].text.trim();
      if (t.isEmpty) continue;
      if (t.length < 80) return true;
      if (!RegExp(r'[.!?。！？；;:：)\]）】”’"]$').hasMatch(t)) return true;
    }
    return false;
  }

  /// RetainPDF memory_mode：从 store 已译内容取参考（matched 按关键词命中，
  /// broad 取最近已译两页）。它只是参考数据，绝不能译进当前输出。
  List<String> _memoryFor(PagePlan plan, Iterable<int> ks) {
    if (memoryMode == 'off') return const <String>[];
    final List<TranslateBlock> done = <TranslateBlock>[
      for (final TranslateBlock b in _stored)
        if (b.page != plan.pageIndex &&
            b.sourceText.trim().isNotEmpty &&
            (b.translatedText ?? '').trim().isNotEmpty)
          b,
    ];
    if (done.isEmpty) return const <String>[];
    String clip(String s, int n) => s.length > n ? s.substring(0, n) : s;
    String oneLine(String s) =>
        transPlainNoTags(s).replaceAll(RegExp(r'\s+'), ' ').trim();
    final List<String> out = <String>[];
    void addPair(TranslateBlock b) {
      out.add(
        '前文参考（仅供术语/风格一致，禁止把内容译进当前输出）：' +
            jsonEncode(<String>[
              clip(oneLine(b.sourceText), 220),
              clip(oneLine(b.translatedText!), 220),
            ]),
      );
    }

    if (memoryMode == 'broad') {
      done.sort(
        (TranslateBlock a, TranslateBlock b) => b.page.compareTo(a.page),
      );
      for (final TranslateBlock b in done.take(2)) {
        addPair(b);
      }
      return out;
    }
    final StringBuffer hay = StringBuffer();
    for (final int k in ks) {
      if (k >= 0 && k < plan.items.length) {
        hay.writeln(transPlainNoTags(plan.items[k].text));
      }
    }
    final String h = hay.toString().toLowerCase();
    final Set<String> tokens = <String>{
      for (final Match m in RegExp(r'[A-Za-z]{4,}').allMatches(h)) m[0]!,
    };
    if (tokens.isEmpty) return const <String>[];
    for (final TranslateBlock b in done) {
      if (out.length >= 2) break;
      final String src = b.sourceText.toLowerCase();
      bool hit = false;
      for (final String t in tokens) {
        if (src.contains(t)) {
          hit = true;
          break;
        }
      }
      if (hit) addPair(b);
    }
    return out;
  }

  /// 块级批量翻译：动态工作队列 + 自适应合批 + 缺块重排（不再递归拆半）。
  ///  - 批预算以字符为主、条数为辅；短块（目录/列表/词汇表 ≤120 字）可合到最多 24 条；
  ///  - 失败/缺项只重排缺失块（attempts ≤3），同时批预算 ×0.5、短暂退避；连续成功后回升；
  ///  - 每批有效译文回来即回调 onPartial（宿主增量落盘，暂停不丢已完成批次）。
  Future<void> _batchTranslateMissing(
    OpenAiCompatProvider provider,
    PagePlan plan,
    List<String?> cached, {
    void Function(int done, int total)? onProgress,
    void Function()? onPartial,
    bool Function()? shouldPreempt,
  }) async {
    final List<int> pending = <int>[];
    for (var k = 0; k < plan.items.length; k++) {
      if ((cached[k] ?? '').trim().isEmpty) pending.add(k);
    }
    if (pending.isEmpty) return;
    final int missingTotal = pending.length;
    final Stopwatch swAll = Stopwatch()..start();
    final String srcLang = sourceLang.trim().isEmpty
        ? 'auto'
        : sourceLang.trim();
    final int workers = concurrency < 1 ? 1 : concurrency;
    final List<int> retry = <int>[];
    // 审核拒答会整批拒（"The request was rejected because it was considered high risk"）：
    // 被拒批里的非敏感块也被连坐成英文（Preface p17 / p86 连续两轮整批被拒）。标记成
    // singles 后逐条重发，只有真正被拒的那一块留在原文。
    final Set<int> singles = <int>{};
    final Map<int, int> attempts = <int, int>{};
    var lastTransient = false;
    var batches = 0;
    var requests = 0;
    var fails = 0;
    var preempted = false;

    void reportProgress() {
      final int doneNow = cached
          .where((String? t) => (t ?? '').trim().isNotEmpty)
          .length;
      onProgress?.call(doneNow, plan.items.length);
    }

    List<int> takeBatch(List<int> source) {
      if (source.isNotEmpty && singles.contains(source.first)) {
        return <int>[source.removeAt(0)];
      }

      final double sc = _batchBudgetScale.clamp(0.25, 1.0);
      final int baseItems = batchItems < 1 ? 6 : batchItems;
      final int baseChars = batchChars < 400 ? 1800 : batchChars;
      final bool shortRun =
          source.length >= 4 &&
          source.take(4).every((int k) => plan.items[k].text.length <= 120);
      int maxItems = (baseItems * sc).floor().clamp(1, 24);
      if (shortRun) {
        // 目录/词汇表等短块：按字数优先合并（上限 24；69 条 → 3 批左右）。
        // 上限 16：24 条/批响应体量大，常在上游网关 ~20s 处断连（p9 两个 24 条批都断，
        // 拆成 12 条后成功）；16 是「批次数少」与「不触网关超时」的折中。
        // 短块（目录/词汇表）合批上限 8（原 16）：配并发 3，8 条/批的响应体量小、
        // 长尾延迟低（16 条批实测常 ~20s，断连也集中在那边）；翻页抢占时最多等的
        // 一个在飞请求时间也减半。慢响应时跟随预算缩到 4–6 条。
        final int shortItems = (8 * math.max(sc, 0.6)).round().clamp(4, 8);
        maxItems = math.min(maxItems, shortItems);
      }
      final int maxChars = math.max(
        200,
        (baseChars * (shortRun ? math.max(sc, 0.75) : sc)).round(),
      );
      final List<int> out = <int>[];
      var chars = 0;
      while (source.isNotEmpty && out.length < maxItems) {
        final int k = source.first;
        final int len = plan.items[k].text.length;
        if (out.isNotEmpty && chars + len > maxChars) break;
        out.add(k);
        source.removeAt(0);
        chars += len;
      }
      return out;
    }

    Future<void> worker() async {
      while (true) {
        if (_stop) throw StateError('cancelled');
        if (preempted || (shouldPreempt?.call() ?? false)) {
          preempted = true;
          _preemptedPages.add(plan.pageIndex);
          return;
        }
        final List<int> batch = retry.isNotEmpty
            ? takeBatch(retry)
            : (pending.isNotEmpty ? takeBatch(pending) : const <int>[]);
        if (batch.isEmpty) return;
        final int maxAttempt = batch
            .map((int k) => attempts[k] ?? 0)
            .fold<int>(0, math.max);
        if (maxAttempt > 0) {
          // 瞬态失败（408/429/5xx/超时/断连）指数退避 0.8s→1.6s→…（上限 8s）；
          // 其它失败保持旧的 220ms×次数 短退避。
          final int waitMs = lastTransient
              ? math.min(8000, 800 * (1 << (maxAttempt - 1).clamp(0, 4)))
              : 220 * maxAttempt;
          await Future<void>.delayed(Duration(milliseconds: waitMs));
          if (_stop) throw StateError('cancelled');
        }
        // P4：先申请全局 API 槽（焦点页优先）再发请求；等槽期间被抢占/停了就归还退出。
        final bool gotSlot = await _acquireApiSlot(
          priority: plan.pageIndex == _settledFocus(),
        );
        if (!gotSlot) throw StateError('cancelled');
        if (preempted || (shouldPreempt?.call() ?? false)) {
          preempted = true;
          _preemptedPages.add(plan.pageIndex);
          _releaseApiSlot();
          return;
        }
        requests++;
        _actReqTotal = requests;
        _actInflight++;
        _activity(
          'wait',
          '第 ' +
              (plan.pageIndex + 1).toString() +
              ' 页 · 等 API 响应（批 ' +
              _actReqDone.toString() +
              '/' +
              _actReqTotal.toString() +
              '，请求中 ' +
              _actInflight.toString() +
              ' 个）',
          page: plan.pageIndex,
          inflight: _actInflight,
          reqDone: _actReqDone,
          reqTotal: _actReqTotal,
        );
        // 公式保护（PB 不透明占位 + Retain 校验）：批内每条先把显式公式/LaTeX/
        // 已有占位 token 换成 {vN} 再送译；回来校验占位符数量/顺序并用原公式还原。
        final Map<int, FormulaProtectResult> formulaProt =
            <int, FormulaProtectResult>{
              for (final int k in batch) k: protectFormulas(plan.items[k].text),
            };
        final int formulaCount = formulaProt.values.fold<int>(
          0,
          (int a, FormulaProtectResult r) => a + r.formulas.length,
        );
        if (formulaCount > 0) {
          Log.instance.info(
            'transview',
            'FORMULA-PROTECT page=' +
                plan.pageIndex.toString() +
                ' items=' +
                batch.length.toString() +
                ' formulas=' +
                formulaCount.toString(),
          );
        }
        final List<String> journalIds = <String>[
          for (final int k in batch) 'i' + k.toString(),
        ];
        _journalWrite('dispatch', plan.pageIndex, journalIds);
        final BatchTranslateRequest req = BatchTranslateRequest(
          items: <BatchTranslateItem>[
            for (final int k in batch)
              BatchTranslateItem(
                id: 'i' + k.toString(),
                text: (formulaProt[k]?.source ?? plan.items[k].text),
              ),
          ],
          sourceLang: srcLang,
          targetLang: targetLang,
          targetLangName: targetLangPromptName(targetLang),
          glossary: _glossaryFor(plan, batch),
          customPrompt: _promptWithStyle,
          context: _contextFor(plan, cached, batch),
        );
        var got = 0;
        String? err;
        final Stopwatch swReq = Stopwatch()..start();
        try {
          final BatchParseResult res = await provider
              .translateBatch(req)
              .timeout(const Duration(seconds: 120));
          batches++;
          if (res.error == null) {
            var prevK = -1;
            var prevSrcPlain = '';
            for (final int k in batch) {
              final String? rawT = res.translations['i' + k.toString()];
              if (rawT == null || rawT.trim().isEmpty) continue;
              if (_isRefusal(rawT)) continue; // 审核拒绝消息不能当译文存
              var t = rawT.trim();
              final FormulaProtectResult? fp = formulaProt[k];
              if (fp != null && fp.formulas.isNotEmpty) {
                final CheckResult fchk = checkTranslation(
                  fp.source,
                  fp.formulas.length,
                  t,
                );
                if (!fchk.ok) {
                  // 占位符丢了/重复/多出：当作这条没译好，交给现有重试/修补，
                  // 不把坏译文落盘（与 RetainPDF 公式校验同口径）。
                  Log.instance.info(
                    'transview',
                    'FORMULA-DROP page=' +
                        plan.pageIndex.toString() +
                        ' k=' +
                        k.toString() +
                        ' status=' +
                        fchk.status,
                  );
                  continue;
                }
                t = restoreFormulas(t, fp.formulas);
              }
              final String curSrcPlain = transPlainNoTags(plan.items[k].text)
                  .trim();
              if (prevK >= 0) {
                final String prevTr = transPlainNoTags(cached[prevK] ?? '')
                    .trim();
                t = dropLeakedPrevPrefix(t, prevTr, prevSrcPlain, curSrcPlain);
              }
              if (t.trim().isEmpty) continue;
              cached[k] = _zhNorm(t.trim());
              got++;
              prevK = k;
              prevSrcPlain = curSrcPlain;
            }
            // PB/Retain 术语表双路径：只在「本轮其余块完整」时对缺术语的条目发**一次**
            // 修订请求（带缺失术语清单）；修订后缺得更少才采纳，否则保留首轮。
            if (got == batch.length && _glossaryFor(plan, batch).isNotEmpty) {
              String gkey(int k) =>
                  plan.pageIndex.toString() + '#' + k.toString();
              final List<int> revise = <int>[
                for (final int k in batch)
                  if (!_glossaryRevised.contains(gkey(k)) &&
                      _glossaryMissing(
                        plan.items[k].text,
                        cached[k],
                      ).isNotEmpty)
                    k,
              ];
              if (revise.isNotEmpty) {
                requests++;
                _actReqTotal = requests;
                final List<String> fb = <String>[
                  for (final int k in revise)
                    '条目 i' +
                        k.toString() +
                        ' 缺少术语表要求的译法（必须逐字照用）：' +
                        _glossaryMissing(plan.items[k].text, cached[k])
                            .map(
                              (String term) =>
                                  term + ' ⇒ ' + (_glossary[term] ?? ''),
                            )
                            .join('；'),
                ];
                try {
                  final BatchParseResult rev = await provider
                      .translateBatch(
                        BatchTranslateRequest(
                          items: <BatchTranslateItem>[
                            for (final int k in revise)
                              BatchTranslateItem(
                                id: 'i' + k.toString(),
                                text: plan.items[k].text,
                              ),
                          ],
                          sourceLang: srcLang,
                          targetLang: targetLang,
                          targetLangName: targetLangPromptName(targetLang),
                          glossary: _glossaryFor(plan, revise),
                          customPrompt: _promptWithStyle,
                          context: _contextFor(plan, cached, revise),
                          feedback:
                              '上一轮译文缺少术语表要求的译法，请只重译下列条目并返回完整 JSON：\n' +
                              fb.join('\n'),
                        ),
                      )
                      .timeout(const Duration(seconds: 120));
                  if (rev.error == null) {
                    for (final int k in revise) {
                      _glossaryRevised.add(gkey(k));
                      final String? rawT = rev.translations['i' + k.toString()];
                      if (rawT == null ||
                          rawT.trim().isEmpty ||
                          _isRefusal(rawT)) {
                        continue;
                      }
                      final String cand = _zhNorm(rawT.trim());
                      final int before = _glossaryMissing(
                        plan.items[k].text,
                        cached[k],
                      ).length;
                      final int after = _glossaryMissing(
                        plan.items[k].text,
                        cand,
                      ).length;
                      if (after < before) {
                        cached[k] = cand;
                        Log.instance.info(
                          'transview',
                          'GLOSSARY-REV page=' +
                              plan.pageIndex.toString() +
                              ' k=' +
                              k.toString() +
                              ' before=' +
                              before.toString() +
                              ' after=' +
                              after.toString(),
                        );
                      }
                    }
                  }
                } catch (e) {
                  Log.instance.warn(
                    'transview',
                    'GLOSSARY-REV-ERR page=' +
                        plan.pageIndex.toString() +
                        ' ' +
                        _shortErr(e),
                  );
                }
                reportProgress();
              }
            }
            reportProgress();
          } else {
            err = res.error;
          }
        } catch (e) {
          err = e is TimeoutException ? 'timeout' : e.toString();
        } finally {
          _actInflight = _actInflight > 0 ? _actInflight - 1 : 0;
          _actReqDone++;
          _releaseApiSlot();
        }
        final bool incomplete = got < batch.length;
        if (!incomplete) {
          _journalWrite('done', plan.pageIndex, journalIds);
        }
        if (got > 0) onPartial?.call();
        if (_stop) throw StateError('cancelled');
        final int reqMs = swReq.elapsedMilliseconds;
        // RetainPDF 重试分级：400/401/402/403/404 属不可重试（密钥/额度/权限/请求错），
        // 立即置任务失败并抛出 —— 不再对剩余块逐批重试白烧时间/额度。
        if (incomplete && err != null) {
          final ApiFailureKind kind = classifyApiFailure(err);
          if (kind == ApiFailureKind.fatal) {
            _failed = true;
            Log.instance.warn(
              'transview',
              'API-FATAL page=' + plan.pageIndex.toString() + ' err=' + err,
            );
            throw StateError('翻译接口拒绝请求（不可重试）：' + err);
          }
          lastTransient = kind == ApiFailureKind.transient;
        } else {
          lastTransient = false;
        }
        if (!incomplete) {
          _batchSuccessStreak++;
          if (_batchSuccessStreak >= 2 && _batchBudgetScale < 1.0) {
            _batchBudgetScale = math.min(1.0, _batchBudgetScale + 0.25);
            _batchSuccessStreak = 0;
          }
          // 时快时慢的根因是上游单批延迟 1.5s–25s 方差大：成功但很慢（>15s）说明
          // 这批体量已顶到上游长尾 → 下一批缩 25%（下限 50%），避免后续批继续撞
          // 20s 网关断连；快批不动。
          if (reqMs > 15000 && batch.length > 3) {
            _batchBudgetScale = math.max(0.5, _batchBudgetScale * 0.75);
            _batchSuccessStreak = 0;
          }
          _activity(
            'batch',
            '第 ' +
                (plan.pageIndex + 1).toString() +
                ' 页 · 已完成 ' +
                _actReqDone.toString() +
                '/' +
                _actReqTotal.toString() +
                ' 批',
            page: plan.pageIndex,
            resetTimer: false,
            inflight: _actInflight,
            reqDone: _actReqDone,
            reqTotal: _actReqTotal,
          );
          continue;
        }
        fails++;
        _batchBudgetScale = math.max(0.5, _batchBudgetScale * 0.75);
        _batchSuccessStreak = 0;
        final List<int> missing = <int>[
          for (final int k in batch)
            if ((cached[k] ?? '').trim().isEmpty) k,
        ];
        final bool refused = err != null && _isRefusal(err);
        if (batch.length > 1 && (refused || err == null)) {
          for (final int k in missing) {
            singles.add(k);
          }
        }
        for (final int k in missing) {
          final int a = (attempts[k] ?? 0) + 1;
          attempts[k] = a;
          // 批内最多 2 次；仍失败 → 留给后台 repair（总共 3 次）。
          if (a < 2) retry.add(k);
        }
        final String why = err ?? 'missing';
        Log.instance.warn(
          'transview',
          'BATCH retry page=' +
              plan.pageIndex.toString() +
              ' n=' +
              batch.length.toString() +
              ' got=' +
              got.toString() +
              ' missing=' +
              missing.length.toString() +
              ' err=' +
              why,
        );
        _activity(
          'batch',
          '第 ' +
              (plan.pageIndex + 1).toString() +
              ' 页 · ' +
              (err == 'timeout' ? '接口超时' : '接口断开/缺项') +
              '，缺块重排（批预算降到 ' +
              (_batchBudgetScale * 100).round().toString() +
              '%）',
          page: plan.pageIndex,
          resetTimer: false,
          inflight: _actInflight,
          reqDone: _actReqDone,
          reqTotal: _actReqTotal,
          event:
              '第 ' +
              (plan.pageIndex + 1).toString() +
              ' 页：批 ' +
              batch.length.toString() +
              ' 块' +
              (got > 0 ? '缺 ' + (batch.length - got).toString() + ' 块' : '失败') +
              '（' +
              _shortErr(why) +
              '）→ 缺块重排（第 ' +
              (missing.isEmpty ? 0 : (attempts[missing.first] ?? 0))
                  .toString() +
              '/2 次批内，余下交单条兜底）',
        );
      }
    }

    await Future.wait(<Future<void>>[
      for (var w = 0; w < workers; w++) worker(),
    ]);
    if (preempted) {
      Log.instance.info(
        'transview',
        'BATCH preempt page=' +
            plan.pageIndex.toString() +
            ' (focus moved; partial persisted, page queued)',
      );
      return;
    }

    final int leftover = cached
        .where((String? t) => (t ?? '').trim().isEmpty)
        .length;
    var recovered = 0;
    attempts.forEach((int k, int a) {
      if ((cached[k] ?? '').trim().isNotEmpty) recovered++;
    });
    Log.instance.info(
      'transview',
      'BATCH page=' +
          plan.pageIndex.toString() +
          ' missing=' +
          missingTotal.toString() +
          ' batches=' +
          batches.toString() +
          ' requests=' +
          requests.toString() +
          ' fails=' +
          fails.toString() +
          ' leftover=' +
          leftover.toString() +
          ' retried=' +
          attempts.length.toString() +
          ' retryOk=' +
          recovered.toString() +
          ' ms=' +
          swAll.elapsedMilliseconds.toString() +
          ' concurrency=' +
          workers.toString() +
          ' budget=' +
          (_batchBudgetScale * 100).round().toString() +
          '%',
    );
  }

  /// 渐进预览（流式方案1，块级）：批量翻译期间每回来一批（onProgress）就把该页
  /// 当前已译块先排版渲染，可见页热替换（未译块保留原文，不涂白）。节流 180ms +
  /// 同时只渲一张；只渲焦点页（远处页等最终 done 一次出图）。最终 done 的整页
  /// 渲染仍由 runPlannedPage 完成并用校验后的 bytes 覆盖预览。
  Future<void> _previewPage(
    int page,
    PagePlan plan,
    List<TranslateBlock> blocks,
    List<String?> cached,
    int gen,
  ) async {
    if (onPagePreview == null || _stop) return;
    if (page != _settledFocus()) return; // 只渐进渲用户正看的那一页
    if (_previewBusy.contains(page)) {
      _previewDirty[page] = true;
      return;
    }
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - (_previewLastMs[page] ?? 0) < 180) {
      _previewDirty[page] = true;
      return;
    }
    _previewBusy.add(page);
    _previewLastMs[page] = nowMs;
    try {
      if (_stop || _pageGen[page] != gen) return;
      final List<String> raw = <String>[
        for (var k = 0; k < plan.items.length; k++)
          k < cached.length ? (cached[k] ?? '').trim() : '',
      ];
      if (raw.every((String t) => t.isEmpty)) return;
      applyPlanTranslations(plan, raw, targetLang: targetLang);
      final Uint8List? bytes = await renderPageBytesIsolated(
        srcPath: pdfPath,
        pageIndex: page,
        blocks: blocks,
        fontBytes: fontBytes,
        fontScale: fontScale,
      );
      if (bytes == null || bytes.isEmpty || _stop || _pageGen[page] != gen) {
        return;
      }
      onPagePreview?.call(page, blocks, bytes);
      Log.instance.info(
        'transview',
        'PREVIEW page=' +
            page.toString() +
            ' done=' +
            raw.where((String t) => t.isNotEmpty).length.toString() +
            '/' +
            plan.items.length.toString() +
            ' bytes=' +
            bytes.length.toString(),
      );
    } catch (e) {
      Log.instance.warn(
        'transview',
        'PREVIEW fail page=' + page.toString() + ' ' + _shortErr(e),
      );
    } finally {
      _previewBusy.remove(page);
      if ((_previewDirty[page] ?? false) && !_stop) {
        _previewDirty[page] = false;
        // 渲染期间又回来了新批 → 立刻按最新 cached 再渲一张
        Future<void>.microtask(() async {
          if (!_stop) unawaited(_previewPage(page, plan, blocks, cached, gen));
        });
      }
    }
  }

  /// 后台修补（P3）：页面按首轮可取译文先出页后，这里对 pendingRepair 的块做
  /// 有界重试（按校验原因分组、每组 ≤4 条/≤1800 字，带 feedback+上下文+命中术语），
  /// 仍不过的多句块走句组批量（≤6 句/≤1500 字）。任何修好都写回 raw；有修复才重渲并
  /// 通过 onPageState(done+bytes)/onPageDone 热替换该页图。不阻塞翻译队列。
  Future<void> _repairInBackground(
    int page,
    PagePlan plan,
    List<TranslateBlock> blocks,
    List<String> raw,
    List<int> pending,
    int gen,
  ) async {
    if (_bgRepairing.contains(page)) return;
    _bgRepairing.add(page);
    final Stopwatch swAll = Stopwatch()..start();
    try {
      final List<int> failing = <int>[];
      final Map<int, CheckResult> checksByK = <int, CheckResult>{};
      for (final int k in pending) {
        if (k < 0 || k >= plan.items.length) continue;
        final String cur = k < raw.length ? raw[k].trim() : '';
        if (cur.isNotEmpty) {
          final CheckResult r = checkItem(
            plan.items[k],
            cur,
            targetLang: targetLang,
            lenient: true,
          );
          if (r.ok) continue;
          if (r.status == 'identical' &&
              r.detail == 'translation equals the original' &&
              identicalTranslationAcceptable(plan.items[k].text)) {
            continue;
          }
          checksByK[k] = r;
        } else {
          checksByK[k] = CheckResult.fail('missing', 'no translation yet');
        }
        failing.add(k);
      }
      if (failing.isEmpty) return;
      Log.instance.info(
        'transview',
        'BG-REPAIR start page=' +
            page.toString() +
            ' pending=' +
            failing
                .map(
                  (int k) =>
                      plan.items[k].block.id +
                      ':' +
                      (checksByK[k]?.status ?? '?'),
                )
                .join(','),
      );
      _activity(
        'repair',
        '第 ' +
            (page + 1).toString() +
            ' 页 · 后台修补 ' +
            failing.length.toString() +
            ' 块（页面已先出）',
        page: page,
        resetTimer: true,
        event:
            '第 ' +
            (page + 1).toString() +
            ' 页已先出页；后台修补 ' +
            failing.length.toString() +
            ' 块',
      );
      final OpenAiCompatProvider provider = OpenAiCompatProvider(
        endpoint: cfg.endpoint.toString(),
        apiKey: cfg.apiKey,
        model: cfg.model,
        chatOverride: (String system, String user) =>
            liveChat(cfg, postJson, system, user),
      );
      final String srcLang = sourceLang.trim().isEmpty
          ? 'auto'
          : sourceLang.trim();
      final Map<int, String> fixed = <int, String>{};

      Map<String, List<int>> pendingByHint(List<int> ks) {
        final Map<String, List<int>> groups = <String, List<int>>{};
        for (final int k in ks) {
          final CheckResult ck =
              checksByK[k] ?? CheckResult.fail('missing', 'no translation yet');
          final String hint = retryHint(
            ck.status,
            plan.items[k].text,
            itemFormulaCount(plan.items[k]),
          );
          groups.putIfAbsent(ck.status + '|' + hint, () => <int>[]).add(k);
        }
        return groups;
      }

      Future<void> tryBatch(List<int> ks, {required String tag}) async {
        // 按 hint 分组；每组每次 ≤4 条 / ≤1600 字（上游网关约 20s，批太大易断连），
        // 失败不重试整批（后台不无限占 API）：留给下一组/下次启动。
        final Map<String, List<int>> groups = pendingByHint(ks);
        for (final MapEntry<String, List<int>> g in groups.entries) {
          final int bar = g.key.indexOf('|');
          final String hint = bar >= 0 ? g.key.substring(bar + 1) : '';
          final List<int> ks2 = g.value;
          var pos = 0;
          while (pos < ks2.length) {
            if (_stop || _pageGen[page] != gen) return;
            final List<int> chunk = <int>[];
            final List<BatchTranslateItem> bitems = <BatchTranslateItem>[];
            var chars = 0;
            while (pos < ks2.length &&
                chunk.length < 4 &&
                (chunk.isEmpty ||
                    chars + plan.items[ks2[pos]].text.length <= 1600)) {
              final int k = ks2[pos++];
              chunk.add(k);
              bitems.add(
                BatchTranslateItem(
                  id: 'b' + k.toString(),
                  text: plan.items[k].text,
                ),
              );
              chars += plan.items[k].text.length;
            }
            try {
              final BatchParseResult res = await provider
                  .translateBatch(
                    BatchTranslateRequest(
                      items: bitems,
                      sourceLang: srcLang,
                      targetLang: targetLang,
                      targetLangName: targetLangPromptName(targetLang),
                      glossary: _glossaryFor(plan, chunk),
                      customPrompt: _promptWithStyle,
                      context: _contextFor(plan, raw, chunk),
                      feedback: hint.isEmpty ? '上一版未通过校验，请重新翻译并保证完整准确。' : hint,
                    ),
                  )
                  .timeout(const Duration(seconds: 60));
              if (res.error != null) {
                // 整批被审核拒绝 → 逐条单独发，不让一块敏感文本连坐整批。
                if (_isRefusal(res.error ?? '') && chunk.length > 1) {
                  for (final int k in chunk) {
                    if (_stop || _pageGen[page] != gen) return;
                    try {
                      final BatchParseResult r1 = await provider
                          .translateBatch(
                            BatchTranslateRequest(
                              items: <BatchTranslateItem>[
                                BatchTranslateItem(
                                  id: 'b' + k.toString(),
                                  text: plan.items[k].text,
                                ),
                              ],
                              sourceLang: srcLang,
                              targetLang: targetLang,
                              targetLangName: targetLangPromptName(targetLang),
                              glossary: _glossaryFor(plan, <int>[k]),
                              customPrompt: _promptWithStyle,
                              context: _contextFor(plan, raw, <int>[k]),
                              feedback: hint.isEmpty
                                  ? '上一版未通过校验，请重新翻译并保证完整准确。'
                                  : hint,
                            ),
                          )
                          .timeout(const Duration(seconds: 60));
                      if (r1.error != null) continue;
                      final String? t1 = r1.translations['b' + k.toString()];
                      if (t1 == null || t1.trim().isEmpty || _isRefusal(t1)) {
                        continue;
                      }
                      final CheckResult r2 = checkItem(
                        plan.items[k],
                        _zhNorm(t1.trim()),
                        targetLang: targetLang,
                        lenient: true,
                      );
                      if (r2.ok) {
                        fixed[k] = r2.text;
                        Log.instance.info(
                          'transview',
                          'BG-REPAIR-OK page=' +
                              page.toString() +
                              ' block=' +
                              plan.items[k].block.id +
                              ' via=' +
                              tag +
                              '-single',
                        );
                      }
                    } catch (_) {}
                  }
                }
                continue;
              }
              for (final int k in chunk) {
                final String? t = res.translations['b' + k.toString()];
                if (t == null || t.trim().isEmpty || _isRefusal(t)) continue;
                final CheckResult r2 = checkItem(
                  plan.items[k],
                  _zhNorm(t.trim()),
                  targetLang: targetLang,
                  lenient: true,
                );
                if (r2.ok) {
                  fixed[k] = r2.text;
                  Log.instance.info(
                    'transview',
                    'BG-REPAIR-OK page=' +
                        page.toString() +
                        ' block=' +
                        plan.items[k].block.id +
                        ' via=' +
                        tag,
                  );
                }
              }
            } catch (e) {
              Log.instance.warn(
                'transview',
                'BG-REPAIR fail page=' +
                    page.toString() +
                    ' n=' +
                    chunk.length.toString() +
                    ' ' +
                    _shortErr(e),
              );
            }
          }
        }
      }

      await tryBatch(failing, tag: 'repair');
      final List<int> still = <int>[
        for (final int k in failing)
          if (!fixed.containsKey(k)) k,
      ];
      if (still.isNotEmpty) {
        for (final int k in still) {
          if (_stop || _pageGen[page] != gen) return;
          final TranslateItem item = plan.items[k];
          final bool wasMissing = (checksByK[k]?.status ?? '') == 'missing';
          final List<String> sents = splitSentences(item.text);
          if (wasMissing) {
            // 审核拒绝（high risk）或网络失败的块：按 {vN} 断栏占位切成段，每段再逐句，
            // 用最小提示词单句请求重试（不带 JSON 规则/上下文/反馈）。能翻的句子翻成
            // 中文；被审核拒答的句子保留原文（不丢内容）；占位符原样保留供 cont 切回。
            final List<String> rawSegs = transPlainNoTags(item.text)
                .split(RegExp(r'\{v\d+\}'));
            final List<String> marks = <String>[
              for (final Match m in RegExp(r'\{v\d+\}').allMatches(item.text))
                m[0]!,
            ];
            final List<String> segOut = <String>[];
            var okN = 0;
            var totalN = 0;
            for (final String segRaw in rawSegs) {
              if (_stop || _pageGen[page] != gen) return;
              final String plainSrc = segRaw
                  .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]\s*'), '')
                  .trim();
              if (plainSrc.isEmpty) {
                segOut.add('');
                continue;
              }
              final List<String> parts = splitSentences(plainSrc);
              if (parts.isEmpty) {
                segOut.add('');
                continue;
              }
              final List<String> segParts = <String>[];
              for (var j = 0; j < parts.length; j++) {
                if (_stop || _pageGen[page] != gen) return;
                final String part = parts[j].trim();
                if (part.isEmpty) continue;
                totalN++;
                String? tr;
                if (part.length <= 900) {
                  tr = await _tryPlainSingle(
                    provider,
                    part,
                    id: 'q' + j.toString(),
                    glossary: _glossaryFor(plan, <int>[k]),
                  );
                }
                if (tr != null && tr.trim().isNotEmpty) {
                  segParts.add(tr.trim());
                  okN++;
                } else {
                  segParts.add(part);
                }
              }
              segOut.add(segParts.join(' '));
            }
            if (okN == 0) {
              Log.instance.warn(
                'transview',
                'BG-REPAIR-REFUSED page=' +
                    page.toString() +
                    ' block=' +
                    item.block.id +
                    ' sentences=' +
                    totalN.toString(),
              );
              continue;
            }
            final StringBuffer jb = StringBuffer(segOut[0]);
            for (
              var mi = 0;
              mi < marks.length && mi + 1 < segOut.length;
              mi++
            ) {
              jb.write(' ' + marks[mi] + ' ' + segOut[mi + 1]);
            }
            final String joined = jb.toString().trim();
            if (joined.isEmpty) continue;
            final CheckResult r3 = checkItem(
              item,
              joined,
              targetLang: targetLang,
              lenient: true,
            );
            final bool partial = okN < totalN;
            final bool hasHan = RegExp(r'\u4e00-\u9fff').hasMatch(joined);
            if (r3.ok || (partial && hasHan)) {
              fixed[k] = r3.ok ? r3.text : joined;
              Log.instance.info(
                'transview',
                'BG-REPAIR-' +
                    (partial ? 'PARTIAL' : 'OK') +
                    ' page=' +
                    page.toString() +
                    ' block=' +
                    item.block.id +
                    ' ok=' +
                    okN.toString() +
                    '/' +
                    totalN.toString(),
              );
            } else {
              Log.instance.warn(
                'transview',
                'BG-REPAIR-CHECKFAIL page=' +
                    page.toString() +
                    ' block=' +
                    item.block.id +
                    ' ' +
                    r3.status +
                    ' ' +
                    r3.detail +
                    ' ok=' +
                    okN.toString() +
                    '/' +
                    totalN.toString(),
              );
            }
            continue;
          }
          // 校验不过的多句块：按句组批量（≤6 句/≤1500 字，带同块上下文+术语）。
          if (item.text.contains('{v') || sents.length < 2) continue;
          final List<String?> got = List<String?>.filled(sents.length, null);
          var pos = 0;
          var okAll = true;
          while (pos < sents.length) {
            if (_stop || _pageGen[page] != gen) return;
            final List<int> chunk = <int>[];
            var chars = 0;
            while (pos < sents.length &&
                chunk.length < 6 &&
                (chunk.isEmpty || chars + sents[pos].length <= 1500)) {
              chunk.add(pos);
              chars += sents[pos].length;
              pos++;
            }
            try {
              final BatchParseResult res = await provider
                  .translateBatch(
                    BatchTranslateRequest(
                      items: <BatchTranslateItem>[
                        for (final int j in chunk)
                          BatchTranslateItem(
                            id: 's' + j.toString(),
                            text: sents[j],
                          ),
                      ],
                      sourceLang: srcLang,
                      targetLang: targetLang,
                      targetLangName: targetLangPromptName(targetLang),
                      glossary: _glossaryFor(plan, <int>[k]),
                      customPrompt: _promptWithStyle,
                      context: _contextFor(plan, raw, <int>[k]),
                      feedback: '按 item_id 逐句翻译同一段落，保持语气术语一致，不合并省略。',
                    ),
                  )
                  .timeout(const Duration(seconds: 60));
              if (res.error != null) {
                okAll = false;
                break;
              }
              for (final int j in chunk) {
                final String? t = res.translations['s' + j.toString()];
                if (t == null || t.trim().isEmpty || _isRefusal(t)) {
                  okAll = false;
                  break;
                }
                got[j] = _zhNorm(t.trim());
              }
            } catch (_) {
              okAll = false;
              break;
            }
            if (!okAll) break;
          }
          if (okAll && got.every((String? x) => x != null && x!.isNotEmpty)) {
            final String joined = got.map((String? x) => x!.trim()).join(' ');
            final CheckResult r3 = checkItem(
              item,
              joined,
              targetLang: targetLang,
              lenient: true,
            );
            if (r3.ok) {
              fixed[k] = r3.text;
              Log.instance.info(
                'transview',
                'BG-REPAIR-OK page=' +
                    page.toString() +
                    ' block=' +
                    item.block.id +
                    ' via=sentences',
              );
            }
          }
        }
      }

      if (fixed.isEmpty) {
        Log.instance.info(
          'transview',
          'BG-REPAIR none page=' +
              page.toString() +
              ' pending=' +
              failing.length.toString() +
              ' ms=' +
              swAll.elapsedMilliseconds.toString(),
        );
        return;
      }
      if (_pageGen[page] != gen) return;
      fixed.forEach((int k, String t) {
        if (k >= 0 && k < raw.length) raw[k] = t;
      });
      applyPlanTranslations(plan, raw, targetLang: targetLang);
      final Uint8List? bytes = await renderPageBytesIsolated(
        srcPath: pdfPath,
        pageIndex: page,
        blocks: blocks,
        fontBytes: fontBytes,
        fontScale: fontScale,
      );
      if (bytes == null || bytes.isEmpty || _pageGen[page] != gen) return;
      _raw[page] = raw;
      final int doneN = raw.where((String t) => t.trim().isNotEmpty).length;
      final PageState st = PageState(
        status: PageStatus.done,
        done: doneN,
        total: plan.items.length,
        bytes: bytes,
      );
      _states[page] = st;
      onPageState?.call(page, st);
      await onPageDone(page, blocks);
      await _persistPartial(plan, blocks, raw);
      Log.instance.info(
        'transview',
        'BG-REPAIR done page=' +
            page.toString() +
            ' fixed=' +
            fixed.length.toString() +
            '/' +
            failing.length.toString() +
            ' ms=' +
            swAll.elapsedMilliseconds.toString(),
      );
      _activity(
        'done',
        '第 ' +
            (page + 1).toString() +
            ' 页 · 后台修补完成 ' +
            fixed.length.toString() +
            ' 块（已重渲）',
        page: page,
        inflight: 0,
        resetTimer: false,
        event:
            '第 ' +
            (page + 1).toString() +
            ' 页后台修补 +' +
            fixed.length.toString() +
            ' 块，已重渲更新',
      );
    } catch (e) {
      Log.instance.warn(
        'transview',
        'BG-REPAIR abort page=' + page.toString() + ' ' + _shortErr(e),
      );
    } finally {
      _bgRepairing.remove(page);
    }
  }

  Future<void> _translatePage(int page) async {
    onState('page:' + page.toString());
    _activity(
      'load',
      '第 ' + (page + 1).toString() + ' 页 · 解析文字层与版面',
      page: page,
      reqDone: 0,
      reqTotal: 0,
      inflight: 0,
    );
    _focusAtStart = _settledFocus().clamp(0, _pageCount - 1);
    _preemptedPages.remove(page);
    final Stopwatch swTotal = Stopwatch()..start();
    int planMs = 0;
    int batchMs = 0;
    int runnerMs = 0;
    int persistMs = 0;
    _tSingleCalls = 0;
    _tSingleFails = 0;
    _tSingleMs = 0;
    _tRenderMs = 0;
    _pageGen[page] = (_pageGen[page] ?? 0) + 1;
    final int myGen = _pageGen[page]!;

    void dumpTime(String status, int done, int total, String? msg) {
      final String m = (msg ?? '').replaceAll(RegExp(r'\s+'), ' ');
      Log.instance.info(
        'transview',
        'PAGE-TIME page=' +
            page.toString() +
            ' status=' +
            status +
            ' done=' +
            done.toString() +
            '/' +
            total.toString() +
            ' total=' +
            swTotal.elapsedMilliseconds.toString() +
            'ms plan=' +
            planMs.toString() +
            'ms batch=' +
            batchMs.toString() +
            'ms runner=' +
            runnerMs.toString() +
            'ms render=' +
            _tRenderMs.toString() +
            'ms persist=' +
            persistMs.toString() +
            'ms single=' +
            _tSingleMs.toString() +
            'ms(calls=' +
            _tSingleCalls.toString() +
            ',fails=' +
            _tSingleFails.toString() +
            ')' +
            (m.isEmpty
                ? ''
                : ' msg=' + (m.length > 120 ? m.substring(0, 120) : m)),
      );
    }

    // 增量落盘（P0）：每批有效译文回来就写回块并落盘（链式单写者）。
    // 暂停/取消/闪退时已完成批次不丢，resume 只补缺块。
    PagePlan? persistPlan;
    List<TranslateBlock> persistBlocks = const <TranslateBlock>[];
    List<String?>? persistCached;
    Future<void> persistChain = Future<void>.value();
    bool persistQueued = false;
    void queuePartialPersist() {
      if (persistQueued) return;
      persistQueued = true;
      persistChain = persistChain.then((_) async {
        persistQueued = false;
        final PagePlan? pp = persistPlan;
        final List<String?>? pc = persistCached;
        if (pp == null || pc == null) return;
        final List<String> rawNow = <String>[
          for (var k = 0; k < pp.items.length; k++)
            k < pc.length ? (pc[k] ?? '').trim() : '',
        ];
        if (rawNow.every((String t) => t.isEmpty)) return;
        try {
          await _persistPartial(pp, persistBlocks, rawNow);
        } catch (e) {
          Log.instance.warn(
            'transview',
            'PARTIAL-PERSIST fail page=' + page.toString() + ' ' + _shortErr(e),
          );
        }
      });
    }

    try {
      final Stopwatch swPlan = Stopwatch()..start();
      final PagePlan plan = await _ensurePlan(page);
      planMs = swPlan.elapsedMilliseconds;
      _activity(
        'batch',
        '第 ' +
            (page + 1).toString() +
            ' 页 · ' +
            plan.items.length.toString() +
            ' 块待处理',
        page: page,
        reqDone: 0,
        reqTotal: 0,
        inflight: 0,
        resetTimer: false,
      );
      // 等 API 的空档：后台预取后两页的 spans+版面（不阻塞当前页）。
      _prefetchAhead(page);
      final List<TranslateBlock> blocks =
          _blocksByPage[page] ?? const <TranslateBlock>[];
      // ── 内容筛选（清单4，zmt C）：封面页整页跳过 / References 之后不译 / 无可译块明确报状态 ──
      if (page == 0 && looksLikeCoverPage(blocks)) {
        final PageState cov = PageState(
          status: PageStatus.skipped,
          msg: '封面页（跳过）',
        );
        _states[page] = cov;
        onPageState?.call(page, cov);
        Log.instance.info(
          'transview',
          'COVER-SKIP page=0 blocks=' + blocks.length.toString(),
        );
        dumpTime('skipped', 0, 0, 'cover page');
        return;
      }
      for (final TranslateBlock b in blocks) {
        if (!looksLikeReferenceHeading(b)) continue;
        if (_refsFromPage == null || page < _refsFromPage!) {
          _refsFromPage = page;
          _refsHeadingId = b.id;
          Log.instance.info(
            'transview',
            'REFS-START page=' + page.toString() + ' id=' + b.id,
          );
        }
        break;
      }
      if (_refsFromPage != null && page > _refsFromPage!) {
        final PageState rs = PageState(
          status: PageStatus.skipped,
          msg: 'References 之后不译',
        );
        _states[page] = rs;
        onPageState?.call(page, rs);
        Log.instance.info('transview', 'REFS-SKIP page=' + page.toString());
        dumpTime('skipped', 0, 0, 'after references');
        return;
      }
      if (_refsFromPage == page &&
          _refsHeadingId != null &&
          plan.orderOf[_refsHeadingId!] != null) {
        final int cut = plan.orderOf[_refsHeadingId!]!;
        final int beforeN = plan.items.length;
        plan.items.removeWhere(
          (TranslateItem it) => (plan.orderOf[it.block.id] ?? 0) >= cut,
        );
        Log.instance.info(
          'transview',
          'REFS-CUT page=' +
              page.toString() +
              ' items ' +
              beforeN.toString() +
              '→' +
              plan.items.length.toString(),
        );
      }
      if (plan.items.isEmpty) {
        final PageState emptySt = PageState(
          status: PageStatus.skipped,
          msg: blocks.isEmpty ? '这一页没有文字' : '这一页没有可翻译的文本',
        );
        _states[page] = emptySt;
        onPageState?.call(page, emptySt);
        Log.instance.info(
          'transview',
          'FILTER-EMPTY page=' +
              page.toString() +
              ' blocks=' +
              blocks.length.toString(),
        );
        dumpTime('skipped', 0, 0, 'no translatable blocks');
        return;
      }
      // 只把「无译文副本」交给宿主：页级门槛 —— 整页 done 前视图不应看到任何 translatedText。
      onPageCollected(page, <TranslateBlock>[
        for (final TranslateBlock b in blocks) _withoutTranslation(b),
      ]);

      final OpenAiCompatProvider provider = OpenAiCompatProvider(
        endpoint: cfg.endpoint.toString(),
        apiKey: cfg.apiKey,
        model: cfg.model,
        chatOverride: (String system, String user) =>
            liveChat(cfg, postJson, system, user),
      );

      final bool force = _force.remove(page);
      final List<String?> cached;
      if (force && _raw[page] != null) {
        // 强制重排（例如上一页译文到达、incoming 就绪）：复用已有 raw，不重新翻译。
        cached = List<String?>.of(_raw[page]!);
      } else {
        // 普通项用块译文；跨栏续句项（cont）若两半都有译文则拼回 merged raw 当缓存
        // （之前 cont 一律 null → 每次 resume 都把整段合并项重新单条发请求，慢）。
        cached = <String?>[
          for (final TranslateItem it in plan.items) _mergedCached(it),
        ];
      }
      persistPlan = plan;
      persistBlocks = blocks;
      persistCached = cached;

      if (!(force && _raw[page] != null)) {
        final Stopwatch swBatch = Stopwatch()..start();
        await _batchTranslateMissing(
          provider,
          plan,
          cached,
          onProgress: (int d, int t) {
            if (plan.items.isNotEmpty) {
              onBlock(page, plan.items.first.block, d, t);
            }
            // 每批回来就渐进渲当前可见页（流式方案1）
            unawaited(_previewPage(page, plan, blocks, cached, myGen));
          },
          onPartial: queuePartialPersist,
          shouldPreempt: () => _shouldPreempt(page),
        );
        batchMs = swBatch.elapsedMilliseconds;
      }

      if (_preemptedPages.remove(page)) {
        // 批量阶段被滚动抢占：已回来的译文先写回落盘，页保持 queued（不是 error）。
        final List<String> raw = <String>[
          for (var k = 0; k < plan.items.length; k++) (cached[k] ?? '').trim(),
        ];
        final Stopwatch swP = Stopwatch()..start();
        await persistChain;
        await _persistPartial(plan, blocks, raw);
        persistMs += swP.elapsedMilliseconds;
        final PageState st = PageState(
          status: PageStatus.queued,
          msg: '排队中…',
          done: raw.where((String t) => t.isNotEmpty).length,
          total: plan.items.length,
        );
        _states[page] = st;
        onPageState?.call(page, st);
        Log.instance.info(
          'transview',
          'LIVE page-preempt page=' +
              page.toString() +
              ' done=' +
              st.done.toString() +
              '/' +
              st.total.toString(),
        );
        dumpTime('queued', st.done, st.total, 'preempted');
        return;
      }

      bool incomingReady = false;
      final Incoming? inc = plan.incoming;
      if (inc != null) {
        final PagePlan? prev = _plans[inc.fromPage];
        final List<String>? prevRaw = _raw[inc.fromPage];
        if (prev != null && prevRaw != null) {
          incomingReady =
              incomingTranslation(
                prev,
                prevRaw,
                plan,
                targetLang: targetLang,
              ) !=
              null;
        }
      }

      int total = plan.items.length;
      final String srcLang = sourceLang.trim().isEmpty
          ? 'auto'
          : sourceLang.trim();
      _activity(
        'verify',
        '第 ' + (page + 1).toString() + ' 页 · 校验与补齐译文',
        page: page,
        inflight: 0,
      );
      final Stopwatch swRunner = Stopwatch()..start();
      PlannedPageOutcome outcome = await runPlannedPage(
        plan: plan,
        cachedRaw: cached,
        // P3：首轮只做批量翻译+本地校验就先出页；未通过校验的块交给后台修补，
        // 修好后重渲该页。之前修补（repairBatch→句组→逐句单条 100s+）不完成不渲染，
        // 用户看到的就是「页面一直空着/空跑」。
        firstPassOnly: true,
        targetLang: targetLang,
        incomingReady: incomingReady,
        current: _states[page],
        force: force,
        onLog: (String m) {
          if (m.startsWith('CHECK-FAIL') ||
              m.startsWith('KEEP-ORIGIN') ||
              m.startsWith('KEEP-BESTEFFORT') ||
              m.startsWith('TRANS-FAIL')) {
            Log.instance.warn('transview', m);
          } else {
            Log.instance.info('transview', m);
          }
        },
        translate: (TranslateItem item, String source) async {
          if (_stop) throw StateError('cancelled');
          if (_shouldPreempt(page)) throw StateError('preempted');
          final Stopwatch swS = Stopwatch()..start();
          _tSingleCalls++;
          try {
            final FormulaProtectResult fp = protectFormulas(source);
            final String sendSource = fp.formulas.isEmpty ? source : fp.source;
            final TranslateResult r = await provider
                .translate(
                  TranslateRequest(
                    blockId: item.block.id,
                    sourceText: sendSource,
                    kind: item.block.kind,
                    sourceLang: srcLang,
                    targetLang: targetLang,
                    glossary: _glossary,
                    customPrompt: _promptWithStyle,
                  ),
                )
                .timeout(const Duration(seconds: 90));
            if (_stop) throw StateError('cancelled');
            if (fp.formulas.isNotEmpty) {
              final CheckResult fchk = checkTranslation(
                fp.source,
                fp.formulas.length,
                r.text,
              );
              if (!fchk.ok) {
                throw StateError('formula-placeholder: ' + fchk.status);
              }
              return restoreFormulas(r.text, fp.formulas);
            }
            return r.text;
          } catch (e) {
            _tSingleFails++;
            rethrow;
          } finally {
            _tSingleMs += swS.elapsedMilliseconds;
          }
        },
        // 不过校验的项合并成一个批量请求（照 PaperBridge repairTranslations 分组批量），
        // 不再逐项单发 —— 慢接口上每项 10-40s，逐项会把一页拖成几分钟。
        repairBatch:
            (
              List<int> indices,
              List<TranslateItem> items,
              List<CheckResult> checks,
            ) async {
              if (_stop) throw StateError('cancelled');
              if (_shouldPreempt(page)) throw StateError('preempted');
              final Map<int, String> out = <int, String>{};
              // 照 PaperBridge repairTranslations：按 (校验状态, retryHint) 分组，同组
              // 共享一条反馈（feedback）批量重译；每组最多 8 条 / 2400 字（PB 的上限）。
              const int repMaxItems = 8;
              const int repMaxChars = 2400;
              final Map<String, List<int>> groups = <String, List<int>>{};
              for (var j = 0; j < indices.length; j++) {
                final CheckResult ck = checks[j];
                final TranslateItem it = items[j];
                final String hint = retryHint(
                  ck.status,
                  it.text,
                  itemFormulaCount(it),
                );
                final String key = ck.status + '|' + hint;
                groups.putIfAbsent(key, () => <int>[]).add(j);
              }
              for (final MapEntry<String, List<int>> g in groups.entries) {
                final int bar = g.key.indexOf('|');
                final String hint = bar >= 0 ? g.key.substring(bar + 1) : '';
                final List<int> positions = g.value;
                var pos = 0;
                while (pos < positions.length) {
                  if (_stop) throw StateError('cancelled');
                  if (_shouldPreempt(page)) throw StateError('preempted');
                  final List<int> chunkKs = <int>[];
                  final List<BatchTranslateItem> bitems =
                      <BatchTranslateItem>[];
                  var chars = 0;
                  while (pos < positions.length &&
                      chunkKs.length < repMaxItems &&
                      (chunkKs.isEmpty ||
                          chars + items[positions[pos]].text.length <=
                              repMaxChars)) {
                    final int j = positions[pos];
                    pos++;
                    chunkKs.add(indices[j]);
                    bitems.add(
                      BatchTranslateItem(
                        id: 'r' + indices[j].toString(),
                        text: items[j].text,
                      ),
                    );
                    chars += items[j].text.length;
                  }
                  final Stopwatch swS = Stopwatch()..start();
                  _tSingleCalls++;
                  try {
                    final BatchParseResult res = await provider
                        .translateBatch(
                          BatchTranslateRequest(
                            items: bitems,
                            sourceLang: srcLang,
                            targetLang: targetLang,
                            targetLangName: targetLangPromptName(targetLang),
                            glossary: _glossaryFor(plan, chunkKs),
                            customPrompt: _promptWithStyle,
                            context: _contextFor(plan, cached, chunkKs),
                            feedback: hint.isEmpty ? null : hint,
                          ),
                        )
                        .timeout(const Duration(seconds: 90));
                    if (res.error == null) {
                      for (final int k in chunkKs) {
                        final String? t = res.translations['r' + k.toString()];
                        if (t != null && t.trim().isNotEmpty) {
                          out[k] = _zhNorm(t.trim());
                        }
                      }
                    } else {
                      _tSingleFails++;
                    }
                  } catch (e) {
                    _tSingleFails++;
                    if (_stop) throw StateError('cancelled');
                    Log.instance.warn(
                      'transview',
                      'REPAIR fail page=' +
                          page.toString() +
                          ' n=' +
                          chunkKs.length.toString() +
                          ' ' +
                          e.toString(),
                    );
                  } finally {
                    _tSingleMs += swS.elapsedMilliseconds;
                  }
                }
              }
              Log.instance.info(
                'transview',
                'REPAIR page=' +
                    page.toString() +
                    ' items=' +
                    indices.length.toString() +
                    ' got=' +
                    out.length.toString(),
              );
              return out;
            },
        // 长段校验失败：先按句组批量重译（8 句/1800 字一批，带同块上下文+命中术语），
        // 失败才由 runner 回退逐句单条（P2）。
        sentenceBatch: (TranslateItem item, List<String> sentences) async {
          if (_stop) throw StateError('cancelled');
          final int ki = plan.items.indexWhere(
            (TranslateItem it) => identical(it, item),
          );
          final Map<String, String> gl = ki >= 0
              ? _glossaryFor(plan, <int>[ki])
              : const <String, String>{};
          final List<String> ctx = ki >= 0
              ? _contextFor(plan, cached, <int>[ki])
              : const <String>[];
          final List<String?> out = List<String?>.filled(
            sentences.length,
            null,
          );
          const int maxSentItems = 8;
          const int maxSentChars = 1800;
          var si = 0;
          while (si < sentences.length) {
            if (_stop) throw StateError('cancelled');
            final List<int> chunk = <int>[];
            var chars = 0;
            while (si < sentences.length && chunk.length < maxSentItems) {
              final int len = sentences[si].length;
              if (chunk.isNotEmpty && chars + len > maxSentChars) break;
              chunk.add(si);
              chars += len;
              si++;
            }
            final BatchTranslateRequest req = BatchTranslateRequest(
              items: <BatchTranslateItem>[
                for (final int j in chunk)
                  BatchTranslateItem(
                    id: 's' + j.toString(),
                    text: sentences[j],
                  ),
              ],
              sourceLang: srcLang,
              targetLang: targetLang,
              targetLangName: targetLangPromptName(targetLang),
              glossary: gl,
              customPrompt: _promptWithStyle,
              context: ctx,
              feedback:
                  '下面是同一段译文未通过校验后的逐句重译；按 item_id 返回每句译文，'
                  '保持同一段落的语气、术语和照应一致，不要合并或省略。',
            );
            final BatchParseResult res = await provider
                .translateBatch(req)
                .timeout(const Duration(seconds: 120));
            if (res.error != null) return null;
            for (final int j in chunk) {
              final String? t = res.translations['s' + j.toString()];
              if (t == null || t.trim().isEmpty) return null;
              out[j] = _zhNorm(t.trim());
            }
          }
          return out;
        },
        render: (PagePlan p, List<String> raw) async {
          if (_stop) throw StateError('cancelled');
          if (_shouldPreempt(page)) throw StateError('preempted');
          _activity(
            'render',
            '第 ' + (page + 1).toString() + ' 页 · 排版生成 PDF',
            page: page,
            inflight: 0,
          );
          final Stopwatch swR = Stopwatch()..start();
          try {
            // 走顶层 helper 进 isolate：只发送纯数据，不捕获 this/State/Timer；
            // 不吞异常：真实 PDFium/字体/文件错误抛回 runPlannedPage 的 render catch 进 error。
            final Uint8List? bytes = await renderPageBytesIsolated(
              srcPath: pdfPath,
              pageIndex: page,
              blocks: blocks,
              fontBytes: fontBytes,
              fontScale: fontScale,
            );
            if (_stop) throw StateError('cancelled');
            return bytes;
          } finally {
            _tRenderMs += swR.elapsedMilliseconds;
          }
        },
        onItem: (int i, TranslateItem item, int d, int t) {
          total = t;
          _activity(
            'runner',
            '第 ' +
                (page + 1).toString() +
                ' 页 · 校验/写回 ' +
                d.toString() +
                '/' +
                t.toString() +
                ' 块',
            page: page,
            resetTimer: false,
          );
          // 段落级进度（工具栏/侧栏用）；未完成的块不写回页面，页级门槛由 outcome 决定。
          onBlock(page, item.block, d, t);
        },
        onState: (PageState st) {
          _states[page] = st;
          onPageState?.call(page, st);
        },
        isCancelled: (Object e) {
          final String s = e.toString().toLowerCase();
          return _stop ||
              s.contains('cancel') ||
              s.contains('abort') ||
              s.contains('preempt');
        },
        // 协作式取消：每个 item 翻译前 / repair 前 / 排版前检查；停止后不再发新请求。
        shouldContinue: () => !_stop,
      );
      runnerMs = swRunner.elapsedMilliseconds;
      // RetainPDF review + 定点修订 + QA；PaperBridge 页级上下文复核（都可选，默认关）：
      // 仅整页 done 且无待修补项时跑；真的改了才重渲本页，未改/失败保持首轮。
      if ((review || pageReview) &&
          outcome.state.status == PageStatus.done &&
          outcome.pendingRepair.isEmpty &&
          !_stop &&
          !_shouldPreempt(page)) {
        try {
          int changed = 0;
          if (review) changed += await _reviewPageFix(page, plan, outcome.raw);
          if (pageReview && !_stop) {
            changed += await _pageContextReviewFix(page, plan, outcome.raw);
          }
          if (changed > 0 && !_stop && _pageGen[page] == myGen) {
            applyPlanTranslations(plan, outcome.raw, targetLang: targetLang);
            final Uint8List? bytes = await renderPageBytesIsolated(
              srcPath: pdfPath,
              pageIndex: page,
              blocks: blocks,
              fontBytes: fontBytes,
              fontScale: fontScale,
            );
            if (bytes != null && bytes.isNotEmpty && !_stop) {
              outcome = PlannedPageOutcome(
                state: PageState(
                  status: PageStatus.done,
                  done: outcome.state.done,
                  total: outcome.state.total,
                  bytes: bytes,
                ),
                raw: outcome.raw,
                rendered: true,
                errors: outcome.errors,
                pendingRepair: outcome.pendingRepair,
              );
              Log.instance.info(
                'transview',
                'REVIEW-RERENDER page=' +
                    page.toString() +
                    ' fixed=' +
                    changed.toString() +
                    ' bytes=' +
                    bytes.length.toString(),
              );
            }
          }
        } catch (e) {
          Log.instance.warn(
            'transview',
            'REVIEW-FAIL page=' + page.toString() + ' ' + _shortErr(e),
          );
        }
      }

      _raw[page] = outcome.raw;
      _states[page] = outcome.state;
      onPageState?.call(page, outcome.state);

      // 部分进度也写回块并落盘（整页未齐/暂停时，已译且校验通过的段落写回
      // block.translatedText → 下次 resume 按块 id 合并回来当 cached）。
      _activity(
        'persist',
        '第 ' + (page + 1).toString() + ' 页 · 写回缓存',
        page: page,
        inflight: 0,
        resetTimer: false,
      );
      await persistChain;
      final Stopwatch swPersist = Stopwatch()..start();
      await _persistPartial(plan, blocks, outcome.raw);
      persistMs += swPersist.elapsedMilliseconds;

      dumpTime(
        outcome.state.status.name,
        outcome.state.done,
        outcome.state.total,
        outcome.state.msg,
      );

      final bool rendered = outcome.state.status == PageStatus.done;
      _activity(
        rendered ? 'done' : 'error',
        '第 ' +
            (page + 1).toString() +
            ' 页' +
            (rendered
                ? ' 完成'
                : ' ' +
                      outcome.state.status.name +
                      '：' +
                      (outcome.state.msg ?? '未完成')),
        page: page,
        inflight: 0,
        resetTimer: false,
        event:
            '第 ' +
            (page + 1).toString() +
            ' 页' +
            (rendered
                ? ' 完成（' +
                      outcome.state.done.toString() +
                      '/' +
                      outcome.state.total.toString() +
                      ' 块）'
                : ' ' +
                      outcome.state.status.name +
                      ' ' +
                      (outcome.state.msg ?? '')),
      );
      if (rendered) {
        // 整页 done：通知宿主整页完成
        // （这是唯一会让译文视图整页重绘的时机；queued/error/skipped 不调用 onPageDone，
        //  否则宿主会把 _transDone=_transTotal 显示成 100%）。
        Log.instance.info(
          'transview',
          'LIVE page-done page=' +
              page.toString() +
              ' status=' +
              outcome.state.status.name +
              ' blocks=' +
              blocks.length.toString() +
              ' items=' +
              plan.items.length.toString() +
              ' done=' +
              outcome.state.done.toString() +
              '/' +
              total.toString(),
        );
        await onPageDone(page, blocks);
        if (outcome.pendingRepair.isNotEmpty && !_stop) {
          unawaited(
            _repairInBackground(
              page,
              plan,
              blocks,
              outcome.raw,
              outcome.pendingRepair,
              myGen,
            ),
          );
        }

        // 上一页译文到达 → 唤醒下一页：若下一页已访问过（queued/未完成），用 force 重跑门槛/重绘。
        // 焦点页若已换成别的未译页，不在这里递归抢跑 —— 交还主循环立刻译焦点页。
        if (page + 1 < _pageCount &&
            !_shouldPreempt(page) &&
            !_activePages.contains(page + 1)) {
          final PagePlan? np = _plans[page + 1];
          if (np != null &&
              np.incoming?.fromPage == page &&
              _states[page + 1] != null) {
            _activePages.add(page + 1);
            try {
              _force.add(page + 1);
              await _translatePage(page + 1);
            } finally {
              _activePages.remove(page + 1);
            }
          }
        }
      } else {
        if (outcome.state.status == PageStatus.skipped) {
          // 保留原文：清掉块上译文，避免旧视图拿缓存/未校验译文出页。
          for (final TranslateBlock b in blocks) {
            b.translatedText = null;
          }
          if (blocks.isEmpty) await onPageDone(page, const <TranslateBlock>[]);
        }
        Log.instance.info(
          'transview',
          'LIVE page-state page=' +
              page.toString() +
              ' status=' +
              outcome.state.status.name +
              ' done=' +
              outcome.state.done.toString() +
              '/' +
              outcome.state.total.toString() +
              (outcome.state.msg == null ? '' : ' msg=' + outcome.state.msg!),
        );
      }
    } catch (e) {
      // 取消不吞：标停止状态，避免 running 悬挂。
      final String errorText = e.toString().toLowerCase();
      final bool preempted = errorText.contains('preempted');
      final bool cancelled =
          _stop || errorText.contains('cancel') || errorText.contains('abort');
      // 取消（暂停/停止）≠ skipped（skipped 语义是「保留原文、不再译」）：必须回 queued，
      // 继续时重译这一页。此前 cancelled → skipped → 界面 0/11、像没翻过（page=42 实证）。
      final bool keepQueued = preempted || cancelled;
      // 异常/暂停/取消：把已完成批次的译文落盘（增量写的漏网补上），不丢进度。
      final PagePlan? pp = persistPlan;
      final List<String?>? pc = persistCached;
      if (pp != null && pc != null) {
        try {
          await persistChain;
          final List<String> rawNow = <String>[
            for (var k = 0; k < pp.items.length; k++)
              k < pc.length ? (pc[k] ?? '').trim() : '',
          ];
          if (rawNow.any((String t) => t.isNotEmpty)) {
            final Stopwatch swPP = Stopwatch()..start();
            await _persistPartial(pp, persistBlocks, rawNow);
            persistMs += swPP.elapsedMilliseconds;
          }
        } catch (e) {
          Log.instance.warn(
            'transview',
            'PARTIAL-PERSIST catch fail page=' +
                page.toString() +
                ' ' +
                _shortErr(e),
          );
        }
      }
      final PageState st = PageState(
        status: keepQueued ? PageStatus.queued : PageStatus.error,
        msg: preempted ? '排队中…' : (cancelled ? '已暂停' : '翻译失败：' + e.toString()),
      );
      _states[page] = st;
      onPageState?.call(page, st);
      _activity(
        'error',
        '第 ' +
            (page + 1).toString() +
            ' 页 · ' +
            (preempted ? '让路（排队中）' : (cancelled ? '已暂停' : '失败')),
        page: page,
        inflight: 0,
        event:
            '第 ' +
            (page + 1).toString() +
            ' 页 ' +
            (preempted ? '让路' : (cancelled ? '取消' : '失败')) +
            '：' +
            _shortErr(e),
      );
      Log.instance.warn(
        'transview',
        'LIVE page-fail page=' +
            page.toString() +
            ' cancelled=' +
            cancelled.toString() +
            ' ' +
            e.toString(),
      );
      dumpTime(
        keepQueued ? 'queued' : 'error',
        st.done,
        st.total,
        e.toString(),
      );
      // 不调用 onPageDone（非 done；宿主会误显示 100%）；只发布 onPageState(error/skipped)。
      if (!cancelled && !preempted) _failed = true;
    }
  }
}
