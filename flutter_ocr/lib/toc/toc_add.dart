// 「目录书签」的编排层：两个策略开关 + 两阶段（preview / apply）。
//
// 为什么要有这一层：写书签这条链（extractToc -> buildPageMapFromSpans ->
// planTocLinks -> writeBookmarksAndLinks）本身是齐的，但每一步都要求调用方自己
// 决定「spans 从哪来」「原有书签怎么办」。界面不该知道这些，所以在这里收敛成两个
// 枚举：
//
//   OcrMode      OCR 策略      alwaysOcr / skipIfTextLayer / askIfTextLayer
//   OutlineMode  原有目录策略  linksOnly / keepExisting / replaceExisting
//
// 两阶段的分界不是形式主义：465 页的书 OCR 要 31 分钟、写盘要几十秒，界面必须
// 先把「将要写什么」摊给用户看（条目预览 / 映射段数 / warning），用户点了确认才
// 落盘。因此 preview 只读，apply 才写，preview 算好的 spans 与树通过
// [TocAddPreview.carry] 带到 apply，避免重算（OCR 尤其不能重算两遍）。
//
// 两个开关的实际落点：
//   * skipIfTextLayer 命中时用 pdf/text_spans.dart 从文字层取坐标，完全不 OCR；
//   * linksOnly 走 writeBookmarksAndLinks(roots: 空, rebuildOutline: false)——
//     不写书签、只写内链，原有 /Outlines 原样保留（写入层没改过，这是它的既有
//     行为：roots 为空就一条书签都不加）；
//   * keepExisting 不写盘：apply 只把输入原样拷到输出，并如实报告「没有变更」；
//   * replaceExisting 走 rebuildOutline: true（= 清空原有顶层书签，只写我们这棵
//     树，不会翻倍）。
import 'dart:async';
import 'dart:io';

import '../ocr/onnx_ocr.dart';
import '../ocr/rgb_image.dart';
import '../ocr/text_layer_geometry.dart';
import '../ocr/latin_spacing.dart';
import '../ocr/mixed_spacing.dart';
import '../pdf/layout.dart' show cleanSpanText;
import '../pdf/bookmark_writer.dart';
import '../pdf/render.dart';
import '../pdf/text_spans.dart';
import 'toc.dart';

/// 用户没指定目录页时抛出的异常（界面用 `on Exception catch` 兜它）。
///
/// 产品上不再有「自动找目录页」这条路：找不准的时候与其猜，不如把选择权还给
/// 用户。这里必须是 Exception 而不是 Error —— Error 表示程序缺陷，界面不该
///（也不该被允许）用 catch 把它当成可恢复的输入错误。
class TocPagesNotSpecifiedException implements Exception {
  const TocPagesNotSpecifiedException();

  @override
  String toString() =>
      '请先点『选目录页…』指定目录在第几页（这本书没有目录就点『这本书没有目录』）。';
}

enum OcrMode {
  /// 总是 OCR（最准，最慢；465 页约 31 分钟）。
  alwaysOcr,

  /// 页面已有文字层就跳过 OCR（快 100 倍）；文字层覆盖率低于门槛时自动退回 OCR。
  skipIfTextLayer,

  /// 有文字层时先返回「需要用户决定」（[TocAddPreview.pendingQuestion] 非空）。
  askIfTextLayer,
}

/// 阅读顺序（文字层对象的排列顺序）策略。
///
/// 只影响**顺序**，不影响任何一个字被识别成什么、也不影响框坐标。
enum ReadingOrderMode {
  /// 只用几何：XY-Cut 投影切分（栏间空隙 → 分栏 → 栏内按 y → 跨栏块插回）。
  /// 双栏正文页已经是这条链路的强项；对表格/图区内的「列串」无能为力。
  geometry,

  /// 几何打底 + 版面模型补框内顺序（A2）。
  ///
  /// 原理：每页多跑一次版面模型（PP-DocLayout-S，480x480，实测 36ms/页，
  /// 是 OCR 单页 12.4s 的 0.3%），它回答一个 XY-Cut 天生看不见的问题——
  /// 「这块区域是 image / table / chart 还是正文」。然后**只在这些图形框内部**
  /// 把 span 按行聚类（同 y 差 <0.6 行高算一行、行内按 x）重排；框外一个元素都不动。
  ///
  /// 为什么必须限定在图形框内：几何上「表格一行多列」与「双栏一行两列」不可区分，
  /// 全页行聚类会把双栏正文排成逐行左右交替（F2 实测逆序 0 → 2977）。
  ///
  /// 实测（英文真书 Roskin 50 页、扫描外观）：框内被打断 612 → 502，改善 3 页、
  /// 恶化 0 页；中文癌病书 51 页 coljump 25 → 12。文本零变化（136,641 字逐页相等）。
  layoutBoxed,
}

/// 已有目录（/Outlines）的处理策略。
enum OutlineMode {
  /// 不动原书签，只加目录页内链。
  linksOnly,

  /// 什么都不做（原书签与内链都保留）：apply 只输出输入的原样副本。
  keepExisting,

  /// 询问后覆盖原书签（清空原有顶层书签，只写本次识别出的树）。
  replaceExisting,
}

/// 一次「加目录书签」的全部参数。
///
/// [fontPath] 是文字层注入用的字体路径，本文件的写盘路径（书签 + 内链）不注入
/// 文字层，因此当前不消费它；保留在参数里是为了与注入链的调用形状一致。
/// [modelsDir] / [textLayerRatio] / [onProgress] 是本层为界面加的：
/// 前两个让 GUI 能指定模型目录与「文字层算不算够用」的门槛，后者给长任务报进度。
class TocAddOptions {
  const TocAddOptions({
    this.ocrMode = OcrMode.skipIfTextLayer,
    this.outlineMode = OutlineMode.replaceExisting,
    this.dpi = 200,
    this.fontPath,
    this.modelsDir,
    this.textLayerRatio = 0.9,
    this.onPageScanned,
    this.pageTimeoutMs = 120000,
    this.onProgress,
    this.dedupeExistingLinks = true,
    this.addTocSelfBookmark = true,
    this.tocPageOverride,
    this.bookHasNoToc = false,
    this.pageOffsetDelta,
    this.pageOffsetDeltas,
    this.ortIntraThreads,
    this.readingOrderMode = ReadingOrderMode.geometry,
    this.recModel = RecModel.v6Small,
    this.customRecModelPath,
    this.customRecDictPath,
  });

  /// 用户直接给出的页码差值：**第一章所在 PDF 页 − 目录里写的该章页码**。
  ///
  /// 例：第一章在 PDF 第 29 页、目录写「第1章 …… 1」→ 差值 28；此后目录里
  /// 写 150 的条目跳到 PDF 178 页。
  ///
  /// 非空时**跳过一切自动标定**（页脚采样、正文首页一票、目录页邻域反推）：
  /// 那些都是猜，而实测一次猜错（锚点指在目录页上）就让 363 条书签没有一条跳对、
  /// 中位差 39 页。用户自己算出一个数，程序只做加法，既快又不可能指错。
  final int? pageOffsetDelta;

  /// 用户填的多个页码差值（逗号分隔，见 [pageOffsetDelta]）。
  /// 长度 >= 2 时启用「页码体系重启」分段规则；<= 1 一律走单差值老路径。
  final List<int>? pageOffsetDeltas;

  /// OCR 策略。
  final OcrMode ocrMode;

  /// 阅读顺序策略（见 [ReadingOrderMode]）。
  final ReadingOrderMode readingOrderMode;

  /// 随包 rec 档位（默认 v6_small）。见 [RecModel]。
  final RecModel recModel;

  /// 用户自备的 rec 模型文件（null = 随包模型）。
  ///
  /// 产品不换模型（体积是底线），但形近字是 mobile rec 的天花板，所以留这个口子：
  /// 用户自己放一份更强的 rec（如 PP-OCRv5 server）进来即可，包体积零增长。
  /// 必须与 [customRecDictPath] 一起给，否则 [OnnxOcr] 会拒绝启动。
  final String? customRecModelPath;

  /// 上述 rec 配套的字典（PaddleOCR keys 格式，每行一个字符）。
  final String? customRecDictPath;

  /// 已有目录处理策略。
  final OutlineMode outlineMode;

  /// 渲染/坐标 DPI（spans 的 bbox_px 口径）。
  final double dpi;

  /// 文字层注入用字体；写盘路径不消费（见类注释）。
  final String? fontPath;

  /// OCR 模型目录；null = 走 assets（移动端/已在包里放模型的桌面应用）。
  final String? modelsDir;

  /// 「文字层够用」的门槛：有文字层的页占比达到该值才跳过 OCR。
  final double textLayerRatio;

  /// 逐页扫描回调：界面靠它显示「第 N/M 页 · 已用 X 秒」，而不是整分钟没动静。
  final void Function(TocScanProgress progress)? onPageScanned;

  /// 单页 OCR 超时（毫秒）；0 = 不设超时。超时页跳过并记录，不让整条分析卡死。
  ///
  /// 注意：Dart 的 Future.timeout 只是不再等待，native 推理无法取消 —— 超时页
  /// 的 native 线程可能仍在跑。所以这只是「不再无限等」，不是「真的中止」。
  final int pageTimeoutMs;

  /// 长任务进度回调（OCR 逐页、文字层扫描等）。
  final void Function(String message)? onProgress;

  /// 目录页自身书签（**我们新增**，toc_forge 没有这个行为）。
  ///
  /// 解析时「目录/目次」这一行是按源码 ignore_titles 主动跳过的，所以书签树默认
  /// 从第一章开始。开启后：树里没有任何一条指向目录页时，自动在最前面补一条
  /// 「目录」（标题优先取目录页上识别到的那个），目标 = 第一个目录页。
  final bool addTocSelfBookmark;

  /// 内链去重：写之前先看目标页已有的 /Link，目标页相同且矩形 IoU >= 0.8 就跳过。
  ///
  /// 默认 true（幂等），因为这个模式反复跑的真实场景太多了：用户点两次"加目录"、
  /// 或者先试 linksOnly 再试 replaceExisting。关闭后回到纯追加的旧行为（对已有
  /// N 条内链的书会写成 2N 条），只用于排查。
  final bool dedupeExistingLinks;

  /// 用户手动指定的目录页（1-based 物理页号，口径同 [TocAddPreview.tocPages]）。
  ///
  /// 非空时**只解析这些页**：不 findTocPages、不扫前 N 页、不续页。用户已经亲口
  /// 告诉我们目录在哪，再猜一遍只会把结果猜回去（实测有的书目录页排版奇特，
  /// 自动判定会把正文页当目录页，越「聪明」越错）。
  ///
  /// 为 null 时直接抛 [TocPagesNotSpecifiedException]：没有「自动找」这条退路。
  /// 页码只认 [pageOffsetDelta]，这里不推导任何偏移。
  final List<int>? tocPageOverride;

  /// 用户标明「这本书根本没有目录页」。
  ///
  /// 为 true 时不找目录页、不解析、不写书签，只给一条诚实的结论
  /// （[kBookHasNoTocWarning]）。**不能**用它替代「找了但没找到」：扫描预算
  /// 用完了要说「预算用完」，不能编一句「这本书没有目录」。
  /// 只影响书签阶段；OCR / 文字层阶段由调用方照常执行。
  final bool bookHasNoToc;

  /// ONNX Runtime intra-op 线程数；null = 由 ORT 自己决定（通常 = 物理核心数）。
  ///
  /// 用户在界面上选了线程数就透传到这里，没选就是 null。
  final int? ortIntraThreads;


  TocAddOptions copyWith({
    OcrMode? ocrMode,
    OutlineMode? outlineMode,
    double? dpi,
    String? fontPath,
    String? modelsDir,
    double? textLayerRatio,
    void Function(TocScanProgress progress)? onPageScanned,
    int? pageTimeoutMs,
    void Function(String message)? onProgress,
    bool? dedupeExistingLinks,
    bool? addTocSelfBookmark,
    List<int>? tocPageOverride,
    bool? bookHasNoToc,
    int? pageOffsetDelta,
    List<int>? pageOffsetDeltas,
    int? ortIntraThreads,
    ReadingOrderMode? readingOrderMode,
    RecModel? recModel,
    String? customRecModelPath,
    String? customRecDictPath,
  }) => TocAddOptions(
    ocrMode: ocrMode ?? this.ocrMode,
    readingOrderMode: readingOrderMode ?? this.readingOrderMode,
    recModel: recModel ?? this.recModel,
    outlineMode: outlineMode ?? this.outlineMode,
    dpi: dpi ?? this.dpi,
    fontPath: fontPath ?? this.fontPath,
    modelsDir: modelsDir ?? this.modelsDir,
    textLayerRatio: textLayerRatio ?? this.textLayerRatio,
    onPageScanned: onPageScanned ?? this.onPageScanned,
    pageTimeoutMs: pageTimeoutMs ?? this.pageTimeoutMs,
    onProgress: onProgress ?? this.onProgress,
    dedupeExistingLinks: dedupeExistingLinks ?? this.dedupeExistingLinks,
    addTocSelfBookmark: addTocSelfBookmark ?? this.addTocSelfBookmark,
    tocPageOverride: tocPageOverride ?? this.tocPageOverride,
    bookHasNoToc: bookHasNoToc ?? this.bookHasNoToc,
    pageOffsetDelta: pageOffsetDelta ?? this.pageOffsetDelta,
    pageOffsetDeltas: pageOffsetDeltas ?? this.pageOffsetDeltas,
    ortIntraThreads: ortIntraThreads ?? this.ortIntraThreads,
    customRecModelPath: customRecModelPath ?? this.customRecModelPath,
    customRecDictPath: customRecDictPath ?? this.customRecDictPath,
  );
}

/// 用户标明「这本书没有目录页」时唯一的结论文案。
///
/// 公开是为了让调用方（GUI、快通道）复用同一句话——这句话必须和「扫完没找到」
/// 区分开，措辞改一处就够。
const String kBookHasNoTocWarning = '用户标明这本书没有目录页，未生成书签';

/// 界面上要显示的一条目录条目。
class TocPreviewItem {
  const TocPreviewItem({
    required this.title,
    required this.level,
    required this.pageIndex,
    this.printPage,
    this.srcPageIndex,
    this.titleSource = 'toc',
    this.originalTitle,
  });

  final String title;

  /// 层级，从 1 起。
  final int level;

  /// 跳转目标页，**0-based**（界面上显示时 +1）；null = 这条没有目标页，写不出书签。
  final int? pageIndex;

  /// 书上印的页码（没有则为 null）。
  final int? printPage;

  /// 最终标题文字来自哪一页，**0-based**；null = 未知。
  ///
  /// 界面只需显示这一页的**缩略图**（老板明确说：不做原文截图、不裁行、不要
  /// 像素框）。目录条目 = 目录页，正文补回来的 = 正文页。
  final int? srcPageIndex;

  /// 标题来源：'toc' | 'body' | 'outline' | 'unrepaired'。
  ///
  /// 'unrepaired' = 被标成可疑但没能从正文页拿到 convincing 的标题，[title]
  /// 仍是原样（此时 [originalTitle] 与 [title] 相同，界面不必显示「恢复原标题」）。
  final String titleSource;

  /// 改之前的原标题（只有 [titleSource] == 'body' 时非空），供界面「恢复原标题」。
  final String? originalTitle;

  @override
  String toString() =>
      'L' + level.toString() + ' ' + title +
      (pageIndex == null ? ' (无目标页)' : ' -> p' + (pageIndex! + 1).toString());
}

/// 阶段 1 的结果：只读分析，不写盘。
class TocAddPreview {
  const TocAddPreview({
    required this.pageCount,
    required this.hasExistingOutline,
    required this.existingOutlineCount,
    required this.pagesWithTextLayer,
    required this.tocPages,
    required this.entryCount,
    required this.entriesWithPage,
    required this.pageMapSegments,
    required this.offset,
    required this.items,
    required this.warnings,
    required this.pendingQuestion,
    required this.carry,
    this.spansSource = 'none',
    this.spansElapsedMs = 0,
    this.pendingBlocksAnalysis = false,
  });

  /// 文档页数。
  final int pageCount;

  /// 输入是否自带书签。
  final bool hasExistingOutline;

  /// 输入自带书签条数（整棵树）。
  final int existingOutlineCount;

  /// 有文字层的页数。
  final int pagesWithTextLayer;

  /// 识别出的目录页，**1-based**。
  final List<int> tocPages;

  /// 目录条目数。
  final int entryCount;

  /// 其中有目标页的条目数。
  final int entriesWithPage;

  /// 页码映射段数。
  final int pageMapSegments;

  /// 校准出的恒定偏移（拿不到为 null）。
  final int? offset;

  /// 供界面预览的条目列表（按书的顺序）。
  final List<TocPreviewItem> items;

  /// 需要提示用户的异常/降级情况。
  final List<String> warnings;

  /// 非空 = 需要用户拍板，界面应弹框询问；null = 无需询问。
  ///
  /// 两种性质用 [pendingBlocksAnalysis] 区分：
  ///   * true（[OcrMode.askIfTextLayer] 命中）：问的是「要不要跳过 OCR」，
  ///     确认后要用 [OcrMode.skipIfTextLayer] **重新 preview**；
  ///   * false（[OutlineMode.replaceExisting] 且已有书签）：问的是「要不要覆盖」，
  ///     确认后直接 apply 即可。
  final String? pendingQuestion;

  /// 用于 apply：把 preview 阶段算好的东西带过去，避免重算。
  final Object? carry;

  /// spans 实际来源：'ocr' / 'text-layer' / 'provided'（流水线复用）/ 'none'
  /// （诊断与界面显示用）。
  final String spansSource;

  /// 取 spans 阶段的耗时（毫秒）。
  final int spansElapsedMs;

  /// [pendingQuestion] 是否卡住了分析（见字段注释）。
  final bool pendingBlocksAnalysis;

  @override
  String toString() =>
      'TocAddPreview(pages=' + pageCount.toString() +
      ', spans=' + spansSource +
      ', tocPages=' + tocPages.join(',') +
      ', entries=' + entryCount.toString() +
      '/' + entriesWithPage.toString() +
      ', segments=' + pageMapSegments.toString() +
      ', offset=' + offset.toString() + ')';
}

/// 阶段 2 的结果。
class TocAddResult {
  const TocAddResult({
    required this.outputPath,
    required this.bookmarksWritten,
    required this.linksWritten,
    required this.pageMapSegments,
    required this.warnings,
    required this.elapsedMs,
    this.noChange = false,
    this.linksSkippedAsDuplicate = 0,
  });

  /// 输出文件路径。
  final String outputPath;

  /// 写进去的书签条数。
  final int bookmarksWritten;

  /// 写进去的内链条数。
  final int linksWritten;

  /// 页码映射段数。
  final int pageMapSegments;

  final List<String> warnings;

  /// 本阶段耗时（毫秒）。
  final int elapsedMs;

  /// 是否「什么都没改」（[OutlineMode.keepExisting]）：输出是输入的原样副本。
  final bool noChange;

  /// 计划中因为「目标页相同 + 矩形 IoU >= 0.8」判定为重复、没写进 PDF 的内链条数。
  ///
  /// 非 0 = 这次是幂等重跑（或这份文件本来就有这些内链）：[linksWritten] 只是真正
  /// 新增的条数，PDF 里的 /Link 总数没有因此翻倍。
  final int linksSkippedAsDuplicate;

  @override
  String toString() =>
      'TocAddResult(' + outputPath + ', bookmarks=' + bookmarksWritten.toString() +
      ', links=' + linksWritten.toString() +
      (linksSkippedAsDuplicate > 0
          ? '(跳过重复 ' + linksSkippedAsDuplicate.toString() + ')'
          : '') +
      ', segments=' + pageMapSegments.toString() +
      ', ' + elapsedMs.toString() + 'ms' +
      (noChange ? ', 无变更' : '') + ')';
}

/// preview 与 apply 之间的载荷（不对外暴露，走 [TocAddPreview.carry]）。
class _Carry {
  const _Carry({
    required this.spansByPage,
    required this.tree,
    required this.source,
    required this.segments,
    required this.tocPages,
    required this.spansSource,
    required this.pageOffsetDeltas,
  });

  final List<Object?> spansByPage;
  final List<TocNode> tree;

  /// extractToc 的 info['source']（'outline' / 'toc_page' / 'none'）。
  final String source;
  final List<PageSegment> segments;
  final List<int> tocPages;
  final String spansSource;
  final List<int> pageOffsetDeltas;
}

/// 「找目录页」阶段的逐页进度。
///
/// 旧实现在 analyze start 与 analyze done 之间一行日志都没有（实测 scan_bm_04
/// 静默 305 秒），界面只能转圈。这里把「第几页 / 共几页 / 已用多少秒 / 目前已
/// 确认哪些目录页」逐页交出去，长任务至少是可见的。
class TocScanProgress {
  const TocScanProgress({
    required this.pageIndex,
    required this.pagesExamined,
    required this.pageCount,
    required this.scanLimit,
    required this.elapsedMs,
    required this.tocPages,
    required this.done,
  });

  /// 刚扫完的页（0-based）。
  final int pageIndex;

  /// 已扫页数（含本页，也含超时/失败但已跳过的页）。
  final int pagesExamined;

  /// 全书页数。
  final int pageCount;

  /// 本次最多扫多少页（往返扫描时与全书页数取小）。
  final int scanLimit;

  /// 本阶段已用毫秒。
  final int elapsedMs;

  /// 目前已确认的目录页（1-based，与 [TocAddPreview.tocPages] 同口径）。
  final List<int> tocPages;

  /// 本阶段是否已结束（预算用完 / 找到目录页并校准够了）。
  final bool done;
}

/// 阶段 1：只读分析，不写盘。可能返回 pendingQuestion 让界面询问。
///
/// [spansByPage] 非空时**不再 OCR、也不再读文字层**，直接用调用方给的 spans：
/// 一键流水线（toc_full_pipeline.dart）已经为注入文字层跑过一次全书 OCR，
/// 那份坐标必须复用——否则 465 页的书要 OCR 两遍（31 分钟 × 2）。
/// 坐标口径与 [TocAddOptions.dpi] 一致（注入不改页面几何，注入前后的 spans 通用）。
///
/// [spansSourceOverride] 用来如实标注坐标来源（'ocr' / 'text-layer' / 'provided'），
/// 影响界面显示与 [_repairTextLayerTitles] 是否生效（只有文字层来源才补救）。
Future<TocAddPreview> previewTocAdd(
  String pdfPath,
  TocAddOptions options, {
  List<Object?>? spansByPage,
  String? spansSourceOverride,
}) async {
  final file = File(pdfPath);
  if (!file.existsSync()) {
    throw FileSystemException('PDF 不存在', pdfPath);
  }
  final warnings = <String>[];
  void report(String message) => options.onProgress?.call(message);

  report('扫描文字层覆盖情况 …');
  final scan = scanTextLayer(pdfPath);
  final pageCount = scan.pageCount;
  final pagesWithTextLayer = scan.pagesWithTextLayer;
  if (pageCount == 0) {
    throw StateError('这份 PDF 没有页：' + pdfPath);
  }

  report('读取原有书签 …');
  final existing = readOutline(pdfPath);
  final existingCount = existing.length;
  final hasExisting = existingCount > 0;

  // 用户标明「这本书没有目录页」：不做任何目录页搜索、不解析、不写书签。
  // 这是一条**用户断言**，不是我们的推断，所以结论文案也必须照抄断言，不能写
  // 「没找到目录页」——那句话只有真的找过之后才配说（见 kBookHasNoTocWarning）。
  // OCR / 文字层阶段不在这里，调用方照常跑（本函数只负责书签这一段）。
  if (options.bookHasNoToc) {
    warnings.add(kBookHasNoTocWarning);
    return TocAddPreview(
      pageCount: pageCount,
      hasExistingOutline: hasExisting,
      existingOutlineCount: existingCount,
      pagesWithTextLayer: pagesWithTextLayer,
      tocPages: const <int>[],
      entryCount: 0,
      entriesWithPage: 0,
      pageMapSegments: 0,
      offset: null,
      items: const <TocPreviewItem>[],
      warnings: warnings,
      pendingQuestion: null,
      carry: null,
      spansSource: 'none',
    );
  }

  // C 模式：有文字层就先停下来问，不做任何后续工作。
  if (options.ocrMode == OcrMode.askIfTextLayer && pagesWithTextLayer > 0) {
    final pct = (scan.textLayerRatio * 100).toStringAsFixed(1);
    return TocAddPreview(
      pageCount: pageCount,
      hasExistingOutline: hasExisting,
      existingOutlineCount: existingCount,
      pagesWithTextLayer: pagesWithTextLayer,
      tocPages: const <int>[],
      entryCount: 0,
      entriesWithPage: 0,
      pageMapSegments: 0,
      offset: null,
      items: const <TocPreviewItem>[],
      warnings: <String>[
        '检测到 ' + pagesWithTextLayer.toString() + '/' + pageCount.toString() +
            ' 页已有文字层（' + pct + '%），可以跳过 OCR。',
      ],
      pendingQuestion: '这份 PDF 有 ' + pagesWithTextLayer.toString() +
          '/' + pageCount.toString() + ' 页带文字层（' + pct +
          '%）。确认 = 跳过 OCR 直接用文字层，取消 = 中止本次操作。',
      carry: null,
      spansSource: 'none',
      pendingBlocksAnalysis: true,
    );
  }

  // ---- spans 来源 -------------------------------------------------------
  final spansSw = Stopwatch()..start();
  List<Object?> spansResult;
  String spansSource;
  final needOcr = options.ocrMode == OcrMode.alwaysOcr ||
      // 用「可信」比例而不是「有字」比例：坏 OCR 产出的文字层有字却没有落点，
      // 拿它算坐标会得到整页错位的 span（参考 408 的 probe_embedded_text）。
      scan.trustedRatio < options.textLayerRatio;
  // 手动指定目录页：只在这里算一次，后面的 spans 与识别都按它走。
  // 注意 manualPages != null 与「列表非空」是两件事：给了但全越界时我们仍然
  // 不退回自动搜索（用户已经表态了，猜回去才是更坏的选择），只如实报警。
  final manualPages = _manualTocPages(options.tocPageOverride, pageCount, warnings);
  final manualIndexes = manualPages?.map((p) => p - 1).toList();
  if (manualPages != null) {
    warnings.add(
      '目录页由用户手动指定：' +
          (manualPages.isEmpty
              ? '（无有效页号）'
              : manualPages.map((p) => 'p' + p.toString()).join(', ')),
    );
  }
  if (manualIndexes == null) {
    // 不再自动找目录页：用户没指定就不猜，直接把话说明白，让他去点。
    // 即使调用方塞了 spans 也不放行 —— 没有页号就没有「按哪几页解析」的答案。
    throw const TocPagesNotSpecifiedException();
  }
  if (spansByPage != null) {
    report('复用已算好的逐页坐标（' + spansByPage.length.toString() + ' 页，不再 OCR）…');
    spansResult = spansByPage;
    spansSource = spansSourceOverride ?? 'provided';
  } else if (!needOcr) {
    report('从文字层取坐标（' + pageCount.toString() + ' 页）…');
    spansResult = pagesSpansFromTextLayer(pdfPath, dpi: options.dpi);
    spansSource = 'text-layer';
    if (pagesWithTextLayer < pageCount) {
      warnings.add(
        '有 ' + (pageCount - pagesWithTextLayer).toString() +
            ' 页没有文字层，这些页不参与目录识别（不影响已识别页的坐标口径）。',
      );
    }
  } else {
    // 只 OCR 用户点名的那几页：不搜目录页、不续页、不做任何自动标定。
    final wanted = <int>{...manualIndexes};
    report('OCR 开始（用户手动指定目录页，只扫 ' + wanted.length.toString() + ' 页）…');
    final scanned = await _ocrSpansByPage(
      pdfPath,
      pageCount: pageCount,
      dpi: options.dpi,
      modelsDir: options.modelsDir,
      report: report,
      warnings: warnings,
      pageTimeoutMs: options.pageTimeoutMs,
      ortIntraThreads: options.ortIntraThreads,
      onlyPages: wanted,
      recModel: options.recModel,
      customRecModelPath: options.customRecModelPath,
      customRecDictPath: options.customRecDictPath,
    );
    // 补齐成整本长度、且不留 null：下游（越界校验、写内链的页号）按整本算。
    spansResult = <Object?>[
      for (var i = 0; i < pageCount; i++)
        scanned[i] ?? _emptyOcrPage(i, options.dpi),
    ];
    spansSource = 'ocr';
  }
  spansSw.stop();
  final spansElapsedMs = spansSw.elapsedMilliseconds;

  // ---- 识别 + 页码映射 ---------------------------------------------------
  // 页码只认用户填的差值：目录里印的页码 + 差值 = PDF 页。除此之外不做任何
  // 推算（不读页脚、不投票、不拟合，也不去正文页补标题）。
  // 只填 1 个差值 = 全书单一线性页码（老路径，逐字不动）；填 2 个及以上 =
  // 双页码/多页码体系，按「印刷页码回落 = 换体系」这条规则切差值。
  report('识别目录条目 …');
  final int? userDelta = options.pageOffsetDelta;
  final List<int> deltas = options.pageOffsetDeltas ??
      (userDelta == null ? <int>[] : <int>[userDelta]);
  final bool multiRun = deltas.length >= 2;
  // 用户指哪打哪：不调 extractToc（它内部会 findTocPages，等于把自动识别又
  // 请回来），只解析他点名的那几页。
  // 只填 1 个差值但来自逗号文本（pageOffsetDelta 为 null）时也要照常映射：
  // 老路径靠 pageOffsetDelta 这一个整数，不能因为来源不同就把页码全丢掉。
  final int? effectiveDelta =
      userDelta ?? (deltas.length == 1 ? deltas.first : null);
  final extraction = _extractTocAtPages(
    spansResult,
    manualIndexes,
    pageOffsetDelta: effectiveDelta,
    pageOffsetDeltas: multiRun ? deltas : null,
  );
  final List<int> tocPages = manualPages!;
  final source = (extraction.info['source'] ?? 'none').toString();
  const segments = <PageSegment>[];
  final int? offset = userDelta ?? (deltas.isEmpty ? null : deltas.first);
  if (deltas.isEmpty) {
    warnings.add('没填页码差值：书签只写标题不跳页（页脚、目录页码一律不推算）。');
  } else if (multiRun) {
    warnings.add(
      '多页码体系：按目录阅读顺序，印刷页码回落时切到下一个差值（' +
          deltas.join('、') + '），不做自动探测。',
    );
  }

  // 文字层专用补救（见 _repairTextLayerTitles 的注释）：必须作用在树上，
  // 因为 apply 写的是这棵树，而界面预览读的是同一份结果。
  final repairedTree = spansSource == 'text-layer'
      ? _repairTextLayerTitles(extraction.roots, warnings)
      : extraction.roots;
  // 丢弃越界的条目页码（见 _dropOutOfRangePages 的注释）：
  // 宁可不出页码，也不要把会跳错的书签写进去。
  final parsedTree = _dropOutOfRangePages(
    repairedTree,
    warnings,
    pageCount: pageCount,
  );

  // 目录页自身书签（**我们新增**）：解析时「目录」这一行被主动跳过，所以这里
  // 按需补一条指向第一个目录页的书签，放在最前面；已有指向目录页的条目不重复加。
  final tree = ensureTocSelfBookmark(
    parsedTree,
    tocPages: tocPages,
    spansByPage: spansResult,
    enabled: options.addTocSelfBookmark,
    warnings: warnings,
  );

  final items = <TocPreviewItem>[];
  void walk(List<TocNode> nodes) {
    for (final n in nodes) {
      final page = n.page;
      items.add(
        TocPreviewItem(
          title: n.title,
          level: n.level,
          pageIndex: page != null && page > 0 ? page - 1 : null,
          printPage: n.printPage,
        ),
      );
      walk(n.children);
    }
  }

  walk(tree);
  final withPage = items.where((i) => i.pageIndex != null).length;

  if (source == 'outline') {
    warnings.add(
      '目录树来自输入自带的 /Outlines（' + existingCount.toString() +
          ' 条），不是目录页解析结果。',
    );
  }
  if (items.isEmpty) {
    warnings.add('没有识别出任何目录条目（既没有可用书签，也没有解析出目录页）。');
  }
  if (items.isNotEmpty && withPage == 0) {
    warnings.add('识别出条目但没有一条能定位到目标页：写不出可跳转的书签。');
  }
  // 目标页越界：把 465 页的书截成 30 页样本时就是这样——条目全都指到样本之外，
  // 写入层会跳过这些书签。不提示的话用户只会看到"识别出 28 条却只写了 2 条"。
  final outOfRange = items
      .where((i) => i.pageIndex != null && i.pageIndex! >= pageCount)
      .length;
  if (outOfRange > 0) {
    warnings.add(
      outOfRange.toString() + ' 条条目的目标页超出文档页数（共 ' +
          pageCount.toString() + ' 页），写入时会跳过这些书签。',
    );
  }
  if (extraction.info['refusedCalibration'] == true) {
    warnings.add(
      '解析出 ' + items.length.toString() + ' 条但无法校准页码：印刷页与物理页的'
          '偏移不可信，已丢弃全部页码（书签只保留标题，跳转不可用）。宁可不出'
          '书签，也不把错页码写进去。',
    );
  } else {
    final dropped = extraction.info['entriesDropped'] as int? ?? 0;
    if (dropped > 0) {
      warnings.add(
        dropped.toString() + ' 条条目的页码越界或无法映射，已丢弃（不写跳转）。',
      );
    }

  }
  if (tocPages.isEmpty && source == 'toc_page') {
    warnings.add('没找到目录页，但提取结果声称来自目录页（内部不一致）。');
  }

  // 已有书签 + 覆盖策略：问一句再动手（分析已经做完，确认后可直接 apply）。
  String? pending;
  var pendingBlocks = false;
  if (options.outlineMode == OutlineMode.replaceExisting && hasExisting) {
    pending = '输入已有 ' + existingCount.toString() +
        ' 条书签。覆盖策略会清空它们，只写本次识别出的 ' +
        items.length.toString() + ' 条。确认覆盖？';
  } else if (options.outlineMode == OutlineMode.keepExisting && hasExisting) {
    warnings.add(
      '已有目录策略 = 保持不变：本次不会写任何书签/内链，apply 只输出输入的原样副本。',
    );
  } else if (options.outlineMode == OutlineMode.linksOnly) {
    warnings.add(
      '已有目录策略 = 只加内链：不写书签，原有 ' + existingCount.toString() +
          ' 条书签（如果有）原样保留。',
    );
  }

  return TocAddPreview(
    pageCount: pageCount,
    hasExistingOutline: hasExisting,
    existingOutlineCount: existingCount,
    pagesWithTextLayer: pagesWithTextLayer,
    tocPages: tocPages,
    entryCount: items.length,
    entriesWithPage: withPage,
    pageMapSegments: segments.length,
    offset: offset,
    items: items,
    warnings: warnings,
    pendingQuestion: pending,
    carry: _Carry(
      spansByPage: spansResult,
      tree: tree,
      source: source,
      segments: segments,
      tocPages: tocPages,
      spansSource: spansSource,
      pageOffsetDeltas: deltas,
    ),
    spansSource: spansSource,
    spansElapsedMs: spansElapsedMs,
    pendingBlocksAnalysis: pendingBlocks,
  );
}

/// 阶段 2：按 preview 的结果写盘。
Future<TocAddResult> applyTocAdd(
  String pdfPath,
  String outputPath,
  TocAddPreview preview,
  TocAddOptions options,
) async {
  final sw = Stopwatch()..start();
  final warnings = <String>[];
  final carry = preview.carry;
  if (carry is! _Carry) {
    throw StateError(
      'preview 还没有可用的中间结果（pendingQuestion 未处理完？）：'
      '请先完成分析再写入。',
    );
  }

  // 保持不变：不写盘，原样拷贝（caller 仍然拿到一个合法的输出文件）。
  if (options.outlineMode == OutlineMode.keepExisting) {
    final out = File(outputPath);
    out.parent.createSync(recursive: true);
    File(pdfPath).copySync(outputPath);
    warnings.add('已有目录策略 = 保持不变：输出为输入的原样副本，未写任何书签/内链。');
    return TocAddResult(
      outputPath: outputPath,
      bookmarksWritten: preview.existingOutlineCount,
      linksWritten: 0,
      pageMapSegments: carry.segments.length,
      warnings: warnings,
      elapsedMs: sw.elapsedMilliseconds,
      noChange: true,
    );
  }

  final linksOnly = options.outlineMode == OutlineMode.linksOnly;
  final written = writeBookmarksAndLinks(
    inputPath: pdfPath,
    outputPath: outputPath,
    // 只加内链时不写书签：roots 为空 -> 写入层一条书签都不加，原有 /Outlines
    // 在增量追加里根本不进写路径，所以「只加内链」不需要改写入层。
    roots: linksOnly ? const <TocNode>[] : carry.tree,
    spansByPage: carry.spansByPage,
    dpi: options.dpi,
    calibrationOffset: preview.offset,
    pageSegments: carry.segments,
    pageOffsetDeltas: carry.pageOffsetDeltas,
    pageCount: preview.pageCount,
    rebuildOutline: options.outlineMode == OutlineMode.replaceExisting,
    // 只加内链时不带 tocSource：那次写入不是「重写书签」，写入层不该提示重复。
    tocSource: linksOnly ? null : carry.source,
    dedupeExistingLinks: options.dedupeExistingLinks,
    // 目录页用**我们这一轮用的那几页**（用户指定 / 解析出的同一份），不让写入层
    // 再自己猜一遍：猜出来的页与这几页不同时，/Link 矩形会摆到错的页上。
    tocPages: <int>[for (final int p in carry.tocPages) p - 1],
  );
  warnings.addAll(written.warnings);
  if (linksOnly) {
    warnings.add(
      '只加内链：本次写了 0 条书签、' +
          written.linksWritten.toString() +
          ' 条内链' +
          (written.linksSkippedAsDuplicate > 0
              ? '（另有 ' +
                  written.linksSkippedAsDuplicate.toString() +
                  ' 条与已有内链重合，已跳过）'
              : '') +
          '，原有书签保持不变。',
    );
  }
  return TocAddResult(
    outputPath: outputPath,
    bookmarksWritten: written.bookmarksWritten,
    linksWritten: written.linksWritten,
    linksSkippedAsDuplicate: written.linksSkippedAsDuplicate,
    pageMapSegments: written.pageMapSegments,
    warnings: warnings,
    elapsedMs: sw.elapsedMilliseconds,
  );
}

/// OCR 在页边界被取消。
///
/// 只带「已完成页数」：取消时调用方（一键流水线）靠它说清「停在第几页」，
/// 已经落盘的页由调用方自己的断点日志负责保留。
class OcrCancelled implements Exception {
  OcrCancelled(this.pagesDone);

  /// 已完成的页数（复用 + 本页循环真正 OCR 的）。
  final int pagesDone;

  @override
  String toString() => 'OCR 已取消（已完成 ' + pagesDone.toString() + ' 页）';
}

/// 全书逐页 OCR（公开入口）：产出的 spans 既能喂文字层注入，也能喂目录解析。
///
/// 一键流水线必须「只 OCR 一次」——注入和解析用的是同一份坐标，所以这段 OCR
/// 提到 preview/apply 之前单独跑。实现直接复用 [_ocrSpansByPage]（不重写第二份）。
///
/// 断点续跑用三个可选参数，都是为了「不重写第二份 OCR 循环」：
///   * [reuseByPage]：0-based 页号 -> 已有的 page dict（来自上次的落盘日志）；
///     命中的页既不渲染也不推理；
///   * [onPageDone]：每做完一页立刻回调（调用方在这里 append + flush 到磁盘）；
///   * [shouldCancel]：页边界检查，返回 true 时抛 [OcrCancelled]（已做完的页
///     已经通过 [onPageDone] 落盘，所以取消不会白跑）。
Future<List<Object?>> ocrSpansByPage(
  String pdfPath, {
  required int pageCount,
  double dpi = 200,
  String? modelsDir,
  void Function(String message)? onProgress,
  List<String>? warnings,
  Map<int, Map<String, dynamic>>? reuseByPage,
  void Function(int pageIndex, Map<String, dynamic> page)? onPageDone,
  bool Function()? shouldCancel,
  int pageTimeoutMs = 0,
  int? ortIntraThreads,
  /// GPU 加速（det/cls/rec；版面模型恒 CPU）。Windows=DirectML，Android=NNAPI/
  /// XNNPACK，iOS/macOS=CoreML；无可用 provider 时自动回退 CPU。
  bool useGpu = false,
  /// 只 OCR 这些页（0-based）；null = 整本。语义见 [_ocrSpansByPage.onlyPages]。
  Set<int>? onlyPages,
  /// 阅读顺序策略（见 [ReadingOrderMode]）。默认几何（XY-Cut）老行为。
  ReadingOrderMode readingOrderMode = ReadingOrderMode.geometry,
  /// 随包 rec 档位（默认 v6_small）。
  RecModel recModel = RecModel.v6Small,
  /// 用户自备 rec 模型与字典（null = 随包模型）。
  String? customRecModelPath,
  String? customRecDictPath,
}) {
  return _ocrSpansByPage(
    pdfPath,
    pageCount: pageCount,
    dpi: dpi,
    modelsDir: modelsDir,
    report: onProgress ?? (String _) {},
    warnings: warnings ?? <String>[],
    reuseByPage: reuseByPage,
    onPageDone: onPageDone,
    shouldCancel: shouldCancel,
    pageTimeoutMs: pageTimeoutMs,
    ortIntraThreads: ortIntraThreads,
    useGpu: useGpu,
    onlyPages: onlyPages,
    useLayout: readingOrderMode == ReadingOrderMode.layoutBoxed,
    customRecModelPath: customRecModelPath,
    customRecDictPath: customRecDictPath,
  );
}

/// 关掉「同层兄弟按页码排序」的开关（A/B 用；见 toc.dart 的 [orderTreeByPage]）。
///
/// 留这个开关不是为了保守，是因为排序会改变书签顺序：默认开、可一键回到旧行为
/// 才能在同一次测量里只动一个变量地证明它到底更好还是更坏。
const String kTocNoPageOrderEnvironmentVariable = 'TOC_NO_PAGE_ORDER';

bool tocPageOrderDisabled() {
  final raw = Platform.environment[kTocNoPageOrderEnvironmentVariable];
  return raw != null && raw.trim() == '1';
}


/// 校验并规范化用户手动指定的目录页（1-based）。
///
/// 返回 null = 用户没指定；返回空表 = 指定了但一个页号都不在 1..[pageCount] 里
/// （调用方仍然不许退回自动搜索）。去重 + 升序，免得 p12,p11,p12 这种输入把
/// 警告文案和解析顺序搞得乱七八糟。
List<int>? _manualTocPages(
  List<int>? raw,
  int pageCount,
  List<String> warnings,
) {
  if (raw == null || raw.isEmpty) {
    return null;
  }
  final valid = <int>{};
  final outside = <int>[];
  for (final p in raw) {
    if (p >= 1 && p <= pageCount) {
      valid.add(p);
    } else {
      outside.add(p);
    }
  }
  if (outside.isNotEmpty) {
    warnings.add(
      '手动指定的目录页里有 ' + outside.length.toString() + ' 个页号不在 1..' +
          pageCount.toString() + ' 内，已忽略：' + outside.join(', '),
    );
  }
  final pages = valid.toList()..sort();
  return pages;
}

/// 只按 [tocIndexes]（0-based）解析目录，绝不调用 [findTocPages]。
///
/// 页码只认用户填的差值：目录里印的页码 + [pageOffsetDelta] = PDF 页。
/// 没填差值就不出页码（书签只有标题、page = null），绝不自己推测。
/// [pageOffsetDeltas] 长度 >= 2 时改走「双页码体系」：先按印刷页码排序（两栏目录
/// 交错会把回落误判成重启），把尾部整段重新起编留在末尾，再顺着序列把
/// 印刷页码回落当换体系，逐段套下一个差值。
TocExtraction _extractTocAtPages(
  List<Object?> spansByPage,
  List<int> tocIndexes, {
  int? pageOffsetDelta,
  List<int>? pageOffsetDeltas,
}) {
  final pageCount = spansByPage.length;
  final entries = collectTocEntries(spansByPage, tocIndexes, useV2: true);
  if (entries.isEmpty) {
    return const TocExtraction(
      <TocNode>[],
      <String, Object?>{
        'source': 'none',
        'offset': null,
        'confidence': 0.0,
        'matched': 0,
        'total': 0,
      },
    );
  }
  var roots = nodesFromEntries(tocPageRoots(spansByPage, tocIndexes), 1);
  final List<int>? multiDeltas = pageOffsetDeltas;
  final bool multiRun = multiDeltas != null && multiDeltas.length >= 2;
  // 单差值（含没填）：老路径，按页号排序修两栏交错，代码逐字不动。
  // 多差值：两栏目录按行主序读出来时左右栏页码天然交错，不排序会把交错误判
  // 成「页码体系重启」；用与写入层同一个排序函数排一次（自带「尾部合法重启段
  // 留末尾」保护，排完仍能看出真正换体系的那一次回落）。
  if (!multiRun && !tocPageOrderDisabled()) {
    roots = orderTreeByPage(roots);
  }
  if (multiRun) {
    roots = orderForMultiDelta<TocNode>(
      roots,
      (TocNode n) => n.printPage,
      (TocNode n) => n.children,
      (TocNode n, List<TocNode> kids) => TocNode(
            n.title,
            n.level,
            page: n.page,
            printPage: n.printPage,
            children: kids,
            titleSource: n.titleSource,
            srcPageIndex: n.srcPageIndex,
            originalTitle: n.originalTitle,
          ),
    );
  }

  // 父先、深度优先收集印刷页码：与写入层重新排序后的 flattenTocEntries 是同一
  // 条序列，两边用同一个纯函数算目标页，书签与内链才不会各跳各的。
  final printedInOrder = <int?>[];
  void collect(List<TocNode> nodes) {
    for (final n in nodes) {
      printedInOrder.add(n.printPage);
      collect(n.children);
    }
  }

  collect(roots);
  final List<int?> mappedInOrder = multiRun
      ? mapPrintedPagesByRuns(printedInOrder, multiDeltas)
      : const <int?>[];

  var dropped = 0;
  var cursor = 0;
  // 显式循环而不是 collection-for：必须保证「先取本节点的目标页，再递归子节点」，
  // 否则游标顺序会错位（不依赖命名参数的求值顺序）。
  List<TocNode> mapTree(List<TocNode> nodes) {
    final out = <TocNode>[];
    for (final n in nodes) {
      int? pdf;
      if (multiRun) {
        pdf = mappedInOrder[cursor++];
      } else {
        final pp = n.printPage;
        final d = pageOffsetDelta;
        if (pp != null && d != null) pdf = pp + d;
      }
      if (pdf != null && (pdf < 1 || pdf > pageCount)) {
        dropped++;
        pdf = null;
      }
      out.add(TocNode(
        n.title,
        n.level,
        page: pdf,
        printPage: n.printPage,
        children: mapTree(n.children),
      ));
    }
    return out;
  }

  final mapped = mapTree(roots);
  return TocExtraction(mapped, <String, Object?>{
    'source': 'toc_page',
    'offset': pageOffsetDelta,
    'confidence': 0.0,
    'matched': entries.where((e) => e.printPage != null).length,
    'total': entries.length,
    'pageMapSegments': 0,
    'unmappedPrintedPages': 0,
    'entriesDropped': dropped,
    'calibrationSource': multiRun
        ? 'user-multi-delta'
        : (pageOffsetDelta == null ? 'none' : 'user-delta'),
    'refusedCalibration': pageOffsetDelta == null && !multiRun,
    'manualTocPages': tocIndexes.map((i) => i + 1).toList(),
  });
}

/// 逐页 OCR 产 page dict（键名契约同 spans.json）。
///
/// 断点续跑的落点就是这里的循环体：命中 [reuseByPage] 的页跳过渲染+推理，
/// 每做完一页立刻 [onPageDone]（调用方负责 append + flush），页边界查
/// [shouldCancel]。三件事都只在循环里做一次，所以「续跑」和「一次跑完」走的是
/// 同一条代码路径——两边结果不可能有结构性差异。
Future<List<Object?>> _ocrSpansByPage(
  String pdfPath, {
  required int pageCount,
  required double dpi,
  required String? modelsDir,
  required void Function(String message) report,
  required List<String> warnings,
  Map<int, Map<String, dynamic>>? reuseByPage,
  void Function(int pageIndex, Map<String, dynamic> page)? onPageDone,
  bool Function()? shouldCancel,
  /// 每扫完一页问一次「还扫不扫下一批」。返回 true 时停在当前页（剩余页留 null）。
  /// 与 [shouldCancel] 的区别：这是**正常**的提前收工（找到目录页 / 预算用完），
  /// 不抛异常 —— 调用方拿到的就是一份「扫到一半」的真实结果。
  bool Function(int pageIndex)? shouldStop,
  int pageTimeoutMs = 0,
  int? ortIntraThreads,
  bool useGpu = false,
  /// 只 OCR 这些页（0-based）；null = 整本。
  ///
  /// 手动指定目录页时用：用户已经告诉我们目录在哪，没必要为了坐标把前 N 页
  /// 全推一遍。不在集合里的页返回 null（调用方自己补空页）。
  Set<int>? onlyPages,
  /// 早退下限（0-based，含）：扫到这一页之前 [shouldStop] 不会被采纳。
  ///
  /// 页号稀疏时，早退判据容易把中间空着的候选页当成已过场，于是后半段目录
  /// 还没 OCR 就收工。这里只挡住早退，预算/取消两条不受影响。
  int? stopNotBefore,
  /// 是否启用版面模型（A2 框内重排的依据）。
  bool useLayout = false,
  /// 用户自备 rec 模型与字典（null = 随包模型）。见 OnnxOcr.customRecModelPath。
  String? customRecModelPath,
  String? customRecDictPath,
  RecModel recModel = RecModel.v6Small,
}) async {
  final reuse = reuseByPage ?? const <int, Map<String, dynamic>>{};
  // 按页号预置，保证返回值的下标 = page_index（复用页与 OCR 页混排也不乱序）。
  final pages = List<Object?>.filled(pageCount, null);
  var missing = 0;
  for (var i = 0; i < pageCount; i++) {
    if (onlyPages != null && !onlyPages.contains(i)) {
      continue;
    }
    final cached = reuse[i];
    if (cached != null) {
      pages[i] = cached;
    } else {
      missing++;
    }
  }
  final sw = Stopwatch()..start();
  if (missing == 0) {
    report(
      'OCR 跳过：' + pageCount.toString() + ' 页全部来自断点缓存（0 页需要推理）…',
    );
    return pages;
  }

  final ocr = OnnxOcr(
    modelsDir: modelsDir,
    loadFromAsset: modelsDir == null,
    // 逐页串行推理，arena 关掉：OCR 完就把中间张量还给系统（实测常驻内存
    // 从 ~880 MB 降到 33–408 MB），FX 里跑一小时的活不该一直占着。
    useArena: false,
    ortIntraThreads: ortIntraThreads,
    useGpu: useGpu,
    useLayout: useLayout,
    recModel: recModel,
    customRecModelPath: customRecModelPath,
    customRecDictPath: customRecDictPath,
  );
  final int _tInit0 = sw.elapsedMilliseconds;
  await ocr.init();
  report('OCR-STAGE init=' + (sw.elapsedMilliseconds - _tInit0).toString() + 'ms');
  // 已完成页数（含复用）：取消时如实报「停在哪」。
  var done = pageCount - missing;
  try {
    for (var i = 0; i < pageCount; i++) {
      if (pages[i] != null) {
        continue;
      }
      if (onlyPages != null && !onlyPages.contains(i)) {
        continue;
      }
      // 页边界检查：上一页已经落盘，这里取消不会丢进度。
      if (shouldCancel != null && shouldCancel()) {
        throw OcrCancelled(done);
      }
      // 单页超时保护：超时页跳过并记录，不让整条分析卡死（实测 A12/B08/D02
      // 整本 OCR 超过 900 秒仍无输出）。Future.timeout 只是不再等待，native
      // 推理无法取消 —— 超时页的 native 线程可能仍在跑，所以真正的兜底是
      // 调用方限定要扫的页（previewTocAdd 只扫用户点名的目录页）。
      late PdfRenderResult render;
      List boxes = const [];
      var failed = false;
      try {
        final int _tRender0 = sw.elapsedMilliseconds;
        render = renderPdfPageToRgb(pdfPath: pdfPath, pageIndex: i, dpi: dpi);
        report(
          'OCR-STAGE render=' +
              (sw.elapsedMilliseconds - _tRender0).toString() +
              'ms px=' +
              render.width.toString() +
              'x' +
              render.height.toString(),
        );
        final int _tRec0 = sw.elapsedMilliseconds;
        boxes = pageTimeoutMs > 0
            ? await ocr
                .recognize(RgbImage(render.width, render.height, render.rgb))
                .timeout(Duration(milliseconds: pageTimeoutMs))
            : await ocr.recognize(
                RgbImage(render.width, render.height, render.rgb),
              );
        report(
          'OCR-STAGE recog=' +
              (sw.elapsedMilliseconds - _tRec0).toString() +
              'ms boxes=' +
              boxes.length.toString(),
        );
      } on TimeoutException catch (_) {
        // 放弃这个会话，下一页自动重建：那一页的 native 推理还在跑，继续
        // 复用它没有意义；直接 dispose 又要冒关掉正在使用句柄的风险。
        ocr.abandonSession();
        warnings.add(
          '第 ' + (i + 1).toString() + ' 页 OCR 超过 ' +
              (pageTimeoutMs / 1000).toStringAsFixed(0) + ' 秒，已跳过（不写该页坐标）。',
        );
        failed = true;
      } on Object catch (e) {
        warnings.add(
          '第 ' + (i + 1).toString() + ' 页 OCR 失败，已跳过：' + e.toString(),
        );
        failed = true;
      }
      // 失败/超时与成功走同一条收尾路径：失败页也要计入 done、也要问一次
      // shouldStop —— 否则「一整段页都在超时」时预算永远不起作用。
      if (failed) {
        pages[i] = _emptyOcrPage(i, dpi);
        done++;
        if (shouldStop != null &&
            (stopNotBefore == null || i >= stopNotBefore) &&
            shouldStop(i)) {
          break;
        }
        continue;
      }
      final spans = <Map<String, dynamic>>[];
      final textLayerImage = RgbImage(render.width, render.height, render.rgb);
      final neighborBboxes = [for (final b in boxes) List<double>.from(b.bbox)];
      for (final b in boxes) {
        final box = b.bbox;
        // Measure only the text layer in original render pixels. Keep the OCR
        // detection box for TOC parsing, page mapping and reading order.
        final textLayerBox = refineCjkTextLayerBox(
          image: textLayerImage,
          bboxPx: List<double>.from(box),
          text: cleanSpanText(b.text as String),
        );
        final latinSpacing = inferLatinSpacing(
          image: textLayerImage,
          bboxPx: List<double>.from(box),
          text: cleanSpanText(b.text as String),
          neighborBboxes: neighborBboxes,
        );
        final mixedSpacing = inferMixedSpacing(
          image: textLayerImage,
          bboxPx: List<double>.from(box),
          text: cleanSpanText(b.text as String),
          recognition: b.recognition,
          neighborBboxes: neighborBboxes,
        );
        // 轮廓来源：混合模型自带 ink_bounds > 帧号推字宽（照抄官方词内间距）> 墨迹测量。
        final spanCps = cleanSpanText(b.text as String).runes.toList();
        final recog = b.recognition;
        final frameRaw = recog == null ? null : recog['frames'];
        final frameList = frameRaw is List
            ? frameRaw.map((e) => (e as num).round()).toList()
            : null;
        List<List<int>?>? cjkContours;
        var leadPx = 0.0;
        if (mixedSpacing != null) {
          cjkContours = null;
        } else if (frameList != null &&
            frameList.length == spanCps.length &&
            spanCps.length >= 2) {
          cjkContours = contoursFromFrames(
            frames: frameList,
            advances1000: List<int>.filled(spanCps.length, 1000),
            lineWidthPx: box[2] - box[0],
            totalFrames: (recog['frame_count'] is num)
                ? (recog['frame_count'] as num).round()
                : 0,
          );
        } else {
          cjkContours = textLayerBox == null
              ? null
              : measureAlignedContours(
                  image: textLayerImage,
                  bboxPx: List<double>.from(box),
                  text: cleanSpanText(b.text as String),
                  originPx: textLayerBox[0],
                  pitchPx: (textLayerBox[2] - textLayerBox[0]) /
                      cleanSpanText(b.text as String).runes.length,
                  advances1000: [for (final _ in spanCps) 1000],
                );
        }

        // 行首对正：在扫描图上量「本行第一列墨迹」相对 det 框左缘的落白，
        // 写层把它加回 x0。det 框左边常比文字左边多留一段（实测 6pt 量级），
        // 整行因此左移，每行第一个字最明显。
        // 基准必须和写层一致：写层用 text_layer_bbox_px（refine 收紧后的框），
        // 不是 det 框。两者左缘能差 5px，用错了 lead 就量偏、行首对不正。
        // 真实字高：对 bbox 做水平投影，找有墨迹的垂直范围。
        // 字号原来直接取 det 框高（unclip 扩张过），在紧行距排版上会和行距一样大，
        // 相邻行字形 bbox 垂直重叠 → 阅读器无法可靠分行 → 选中乱跑闪烁。
        final vspan = _measureTextHeight(image: textLayerImage, bbox: box);
        final leadBox = textLayerBox ?? box;
        leadPx = _measureLeadOffset(
          image: textLayerImage,
          bbox: leadBox,
          maxScanPx: (leadBox[2] - leadBox[0]) * 0.2,
        );
        spans.add(<String, dynamic>{
          'text': b.text,
          'bbox_px': <double>[
            _round2(box[0]),
            _round2(box[1]),
            _round2(box[2]),
            _round2(box[3]),
          ],
          // det 的原始四点（tl,tr,br,bl，像素）。写层用它取真实行高/行宽：
          // 斜行的外接矩形把高度放大 W·sinθ + H·cosθ（0.5° 时 +32%），字号跟着错。
          if (b.points is List && (b.points as List).length == 8)
            'points_px': <double>[
              for (final v in (b.points as List)) _round2((v as num).toDouble()),
            ],
          if (textLayerBox != null) 'text_layer_bbox_px': textLayerBox,
          if (latinSpacing != null) 'text_layer_spacing': latinSpacing,
          if (mixedSpacing != null) 'text_layer_horizontal': mixedSpacing,
          if (cjkContours != null) 'text_layer_ink': {
            'text': cleanSpanText(b.text as String), 'bounds1000': cjkContours,
          },
          if (leadPx > 0.5) 'text_layer_lead_px': _round2(leadPx),
          if (vspan != null)
            'text_layer_vspan_px': <double>[
              _round2(vspan[0]),
              _round2(vspan[1]),
            ],
          if (b.recognition != null) 'recognition_geometry': b.recognition,
          'conf': double.parse(b.score.toStringAsFixed(4)),
        });
      }
      retainDominantLatinSpacing(spans);
      final page = <String, dynamic>{
        'schema': 'ocrpdf.spans/1',
        'page_index': i,
        'source': <String, dynamic>{
          'kind': 'pdf',
          'dpi': dpi,
          'engine': 'toc_add (OnnxOcr)',
        },
        'media_box': <double>[
          0,
          0,
          render.width * 72.0 / dpi,
          render.height * 72.0 / dpi,
        ],
        'rotation': 0,
        'display': <String, dynamic>{
          'width_pt': render.width * 72.0 / dpi,
          'height_pt': render.height * 72.0 / dpi,
        },
        'spans': spans,
      };
      pages[i] = page;
      done++;
      onPageDone?.call(i, page);
      if (i % 5 == 0 || i == pageCount - 1) {
        final secs = sw.elapsedMilliseconds / 1000.0;
        report(
          'OCR 第 ' + (i + 1).toString() + '/' + pageCount.toString() +
              ' 页' +
              (done > i + 1 ? '（含复用 ' + (done - i - 1).toString() + ' 页）' : '') +
              '（已用 ' + secs.toStringAsFixed(1) +
              ' 秒，' + (secs / (i + 1 - (done - i - 1))).toStringAsFixed(1) +
              ' 秒/页，' + dpi.toStringAsFixed(0) + ' dpi）…',
        );
      }
      // 页边界上的「还扫不扫」：找到目录页 / 预算用完就停在这里，已扫的页原样返回。
      // [stopNotBefore] 挡住的是「页号稀疏时早退判据把没扫的候选页当已过场」。
      if (shouldStop != null &&
          (stopNotBefore == null || i >= stopNotBefore) &&
          shouldStop(i)) {
        break;
      }
    }
  } finally {
    // 分阶段累计耗时（det / cls / rec，毫秒）：这是回答「一页为什么这么慢、
    // 降 dpi 到底省了哪一段」的唯一现场证据（见 docs/扫描书-目录页定位提速.md）。
    final stages = <String>[
      for (final String k in ocrStageMs.keys) k + '=' + ocrStageMs[k].toString(),
    ].join(' ');
    ocrStageMs.clear();
    await ocr.dispose();
    // 默认不出声（这是给跑批取证用的）：量成本时设 TOC_OCR_STAGES=1，
    // 让 det / cls / rec 各自的毫秒数落进日志。
    if (stages.isNotEmpty && Platform.environment['TOC_OCR_STAGES'] == '1') {
      warnings.add('OCR 分阶段累计毫秒 ' + stages);
    }
  }
  return pages;
}

/// 「这一页的坐标是空的」的标准形状（公开版，给流水线补齐没 OCR 的页用）。
///
/// 形态必须与真 OCR 产物一致：下游按「页是 Map、spans 是 List」读，null 会在
/// 某些分支被静默跳过、另一些分支直接崩，所以一律补成这个形状而不是留 null。
Map<String, dynamic> emptyOcrPage(int pageIndex, double dpi) =>
    _emptyOcrPage(pageIndex, dpi);

/// 跳过的一页（渲染失败 / OCR 超时）：结构与 OCR 产物一致，只是没有框。
/// 下游按「没有 spans」处理，不会因为缺字段而崩。
Map<String, dynamic> _emptyOcrPage(int pageIndex, double dpi) => <String, dynamic>{
  'schema': 'ocrpdf.spans/1',
  'page_index': pageIndex,
  'source': <String, dynamic>{
    'kind': 'pdf',
    'dpi': dpi,
    'engine': 'toc_add (OnnxOcr)',
  },
  'media_box': <double>[0, 0, 0, 0],
  'rotation': 0,
  'display': <String, dynamic>{'width_pt': 0.0, 'height_pt': 0.0},
  'spans': <Map<String, dynamic>>[],
};


/// 量「本行文字的实际垂直范围」（像素）。
///
/// 为什么需要：字号原来直接取 det 框高（`kVSizeRatio = 1.0`），而 det 框被
/// unclipRatio 扩张过。在行距紧的排版上（实测原生 PDF 行距 14.40pt），字号会
/// 和行距一样大（14.57pt），相邻行的字形 bbox 垂直重叠，PDFium 与阅读器无法
/// 可靠分行 —— 表现就是用户看到的「选中乱跑、闪烁」。
///
/// 这里对 bbox 区域做水平投影，找「有墨迹的连续行范围」，返回 [top, bottom]（像素）。
/// 与量字宽的 contoursFromFrames 同一条思路，只是方向从横改竖。
List<double>? _measureTextHeight({
  required RgbImage image,
  required List<double> bbox,
}) {
  final x0 = bbox[0].floor().clamp(0, image.width - 1);
  final x1 = bbox[2].ceil().clamp(x0 + 1, image.width);
  final y0 = bbox[1].floor().clamp(0, image.height - 1);
  final y1 = bbox[3].ceil().clamp(y0 + 1, image.height);
  // 找「最长的连续有墨迹段」，而不是「第一行到最后一行的总范围」。
  // 后者在 det 框跨行时会把邻行的墨迹算进来：实测有一行量出 18.64pt，
  // 而真值同高 11.12pt（该行 det 框扫到了上一行的下降部）。
  var bestStart = -1;
  var bestEnd = -1;
  var curStart = -1;
  var totalStart = -1;
  var totalEnd = -1;
  for (var y = y0; y < y1; y++) {
    var has = false;
    final rowBase = y * image.width;
    for (var x = x0; x < x1; x++) {
      final o = (rowBase + x) * 3;
      if (image.rgb[o] * 299 +
              image.rgb[o + 1] * 587 +
              image.rgb[o + 2] * 114 <
          150000) {
        has = true;
        break;
      }
    }
    if (has) {
      if (curStart < 0) curStart = y;
      if (totalStart < 0) totalStart = y;
      totalEnd = y;
      if (curStart >= 0 && (bestEnd < 0 || y - curStart > bestEnd - bestStart)) {
        bestStart = curStart;
        bestEnd = y;
      }
    } else {
      curStart = -1;
    }
  }
  if (bestStart < 0) return null;
  // 自适应：只有在「最长连续段明显短于总范围」时才用最长段。
  //
  // 理由（实测四种方案）：
  //   * 用「总范围」精度最好（p90 2.70、英文 0.16、标点 0.46），因为它让基线贴合墨迹；
  //   * 但 det 框跨行时总范围会把邻行墨迹算进来（实测一行 18.64pt vs 真值 11.12pt），
  //     那行的字形比邻居大 68%，阅读器分行必乱 —— 就是用户看到的闪烁。
  //   * 用「最长段」能修掉异常，但会损失总范围对正常行的好处。
  //
  // 所以：总范围 / 最长段 <= 1.3（未跨行）就用总范围，否则用最长段。
  final totalSpan = (totalEnd - totalStart + 1).toDouble();
  final bestSpan = (bestEnd - bestStart + 1).toDouble();
  if (bestSpan > 0 && totalSpan / bestSpan <= 1.3) {
    return <double>[totalStart.toDouble(), (totalEnd + 1).toDouble()];
  }
  return <double>[bestStart.toDouble(), (bestEnd + 1).toDouble()];
}

/// 量「本行第一列墨迹」相对 det 框左缘的像素偏移。
///
/// det 框左缘常比真实文字左缘多留一段空白（实测 6pt 量级），整行于是整体左移，
/// 每行第一个字最明显。这里返回那段落白，写层把它加回 x0。
///
/// 不能从轮廓推：contoursFromFrames 是「居中收窄」，左右对称，不含墨迹真实位置。
/// 只在 maxScanPx 范围内找，避免把邻行的字误当成行首。
double _measureLeadOffset({
  required RgbImage image,
  required List<double> bbox,
  required double maxScanPx,
}) {
  final y0 = bbox[1].floor().clamp(0, image.height - 1);
  final y1 = bbox[3].ceil().clamp(y0 + 1, image.height);
  final xStart = bbox[0].floor().clamp(0, image.width - 1);
  final xEnd = (xStart + maxScanPx.ceil()).clamp(xStart + 1, image.width);
  for (var x = xStart; x < xEnd; x++) {
    for (var y = y0; y < y1; y++) {
      final o = (y * image.width + x) * 3;
      if (image.rgb[o] * 299 +
              image.rgb[o + 1] * 587 +
              image.rgb[o + 2] * 114 <
          150000) {
        return (x - xStart).toDouble();
      }
    }
  }
  return 0;
}

double _round2(double v) => (v * 100).roundToDouble() / 100;

/// 标题开头的「印刷页码 + 空白」，用于补救文字层丢分隔符的条目。
final RegExp _leadingPrintedPage = RegExp(r'^(\d{1,4})\s+(\S.*)$');

/// 文字层里整段丢失的「页码分隔符」补救。
///
/// 真书实测（book3，465 页；p11 的 24 行目录里有 8 行）：这些行的印刷版面是
/// `98／第三章…`，但文字层的字符序列只有 `9`,`8`,空格,`第`,`三`,`章`…——`／`
/// 那一段**连字符都不存在**（整页 cp==0 的字符数为 0，不是解码失败）。于是
/// toc_parse_v2 的「斜线页码」（_headSepPageNum，要求标题里出现 / 或 ／）认不出来，
/// 条目落成「无印刷页码」，再被 flattenTocNodes/planTocLinks 跳过——实测只写出
/// 18 条书签（同书 OCR 路径 27 条）。
///
/// 补救刻意做得极窄：
///   * 只对 spansSource == 'text-layer' 的结果生效（OCR 的斜线是识别出来的，
///     那条链已被真书 golden 盯住，不动）；
///   * 只动 printPage == null 的条目；
///   * 只认「1-4 位数字 + 至少一个空白 + 余下非空」的标题前缀（V2 把行内两块
///     用空格拼起来，丢分隔符的那种正好长这样），命中后数字即印刷页码；
///   * 数字 <= 0 或余下为空时不动。
List<TocNode> _repairTextLayerTitles(
  List<TocNode> roots,
  List<String> warnings,
) {
  var fixed = 0;
  TocNode one(TocNode n, List<TocNode> children) {
    if (n.printPage != null) {
      return TocNode(n.title, n.level,
          page: n.page, printPage: n.printPage, children: children);
    }
    final m = _leadingPrintedPage.firstMatch(n.title);
    if (m == null) {
      return TocNode(n.title, n.level,
          page: n.page, printPage: null, children: children);
    }
    final printed = int.tryParse(m.group(1)!);
    final rest = m.group(2)!.trim();
    if (printed == null || printed <= 0 || rest.isEmpty) {
      return TocNode(n.title, n.level,
          page: n.page, printPage: null, children: children);
    }
    fixed++;
    return TocNode(rest, n.level,
        page: n.page, printPage: printed, children: children);
  }

  List<TocNode> walk(List<TocNode> nodes) =>
      <TocNode>[for (final n in nodes) one(n, walk(n.children))];

  final out = walk(roots);
  if (fixed > 0) {
    warnings.add(
      '文字层里有 ' + fixed.toString() +
          ' 条目录行的「页码分隔符」整段丢失（字符序列里根本不存在），'
          '已按标题前缀的数字补回印刷页码。',
    );
  }
  return out;
}

/// 丢弃**越界**的条目页码：**宁可不出页码，也不要把会跳错的书签写进去。**
///
/// 绝对安全的那一类错误：`page` 超出 `[1, pageCount]`。这种值不可能对应真实的
/// 目标页（实测 book3 出现过 19,571,654 这种垃圾值），保留它只会让书签跳到文档外。
///
/// **刻意不做的两件事**（都试行过、都造成更严重的回归）：
///   1. 用「回跳比例 / 最大回跳」整树否决——实测把 book1/book3/b2 三本中文书的
///      正常页码也一并清空，比原问题更糟。
///   2. 丢弃「页码非单调」的单条——真书目录尾部常见附录/索引倒序，误杀率高。
///
/// 英文书上「第 1 章被映射到全书末尾」那类**系统性**映射错误，靠本函数解决不了，
/// 需要修 `toc_page_map.dart` 的段表/偏移算法；在那之前单独加这层守卫只治越界。
List<TocNode> _dropOutOfRangePages(
  List<TocNode> roots,
  List<String> warnings, {
  required int pageCount,
}) {
  final pages = <int>[];
  void collect(List<TocNode> nodes) {
    for (final n in nodes) {
      final p = n.page;
      if (p != null && p > 0) pages.add(p);
      collect(n.children);
    }
  }

  collect(roots);
  if (pages.isEmpty) return roots;

  // 第一道：逐条越界（page 超出 [1, pageCount]）。绝对安全——这种值不可能对应
  // 真实目标页，实测 book3 出现过 19571654 这种垃圾值。
  var outOfRange = 0;
  var offOutlier = 0;

  // 第二道：偏移离群。同一段落区的 (物理页 - 印刷页) 应基本恒定；若某条与全书中
  // 位数相差过大，说明它落进了垃圾段。实测依据（685 页英文书）：好段偏移 14
  // （1 Introduction 印刷页 1 -> pdf 15），垃圾段偏移 598 / 417（1.2 -> p602）。
  final offsets = <int>[];
  void collectOffsets(List<TocNode> nodes) {
    for (final n in nodes) {
      final p = n.page;
      final pp = n.printPage;
      if (p != null && p >= 1 && p <= pageCount && pp != null && pp > 0) {
        offsets.add(p - pp);
      }
      collectOffsets(n.children);
    }
  }

  collectOffsets(roots);
  int? medianOffset;
  if (offsets.length >= 5) {
    final sorted = List<int>.from(offsets)..sort();
    medianOffset = sorted[sorted.length ~/ 2];
  }
  // 容差 30 页：真书段落区之间的偏移差通常是个位数（罗马数字前言、附录重编号），
  // 而垃圾段偏差是几百页，区分度很高。
  const int offsetTolerance = 30;

  bool bad(TocNode n) {
    final p = n.page;
    if (p == null) return false;
    if (p < 1 || p > pageCount) {
      outOfRange++;
      return true;
    }
    final pp = n.printPage;
    if (medianOffset != null && pp != null && pp > 0) {
      final off = p - pp;
      if ((off - medianOffset).abs() > offsetTolerance) {
        offOutlier++;
        return true;
      }
    }
    return false;
  }

  late List<TocNode> Function(List<TocNode>) fix;
  fix = (List<TocNode> nodes) => <TocNode>[
        for (final n in nodes)
          bad(n)
              ? TocNode(
                  n.title,
                  n.level,
                  printPage: n.printPage,
                  children: fix(n.children),
                )
              : TocNode(
                  n.title,
                  n.level,
                  page: n.page,
                  printPage: n.printPage,
                  children: fix(n.children),
                ),
      ];

  final out = fix(roots);
  if (outOfRange > 0) {
    warnings.add(
      '有 ' + outOfRange.toString() + ' 条条目的目标页超出文档页数（共 ' +
          pageCount.toString() + ' 页），已丢弃这些页码，不写入会跳错的书签。',
    );
  }
  if (offOutlier > 0) {
    warnings.add(
      '有 ' + offOutlier.toString() +
          ' 条条目的页码映射明显偏离全书一致偏移（中位数 ' +
          (medianOffset ?? 0).toString() + ' 页），已丢弃这些页码，不写入会跳错的书签。',
    );
  }
  return out;
}
