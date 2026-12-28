// 「目录书签」主界面：选 PDF -> 选两个策略 -> 分析 -> 预览条目 -> 写入。
//
// 本文件只有界面：目录识别与写盘全部直连 flutter_ocr 的 lib/toc/toc_add.dart
// （previewTocAdd / applyTocAdd），这里不碰 PDF。界面上必须看得见四件事：
// 两个策略开关、分析摘要、条目预览、长任务进度（465 页 OCR 约 31 分钟，
// 所以除了按钮还要有转圈、状态文字和已用时间）。
//
// 环境变量只用于自动化取证，普通使用不会碰到：
//   TOC_APP_PDF / TOC_APP_OCR=A|B|C / TOC_APP_OUTLINE=A|B|C /
//   TOC_APP_AUTO=manual|ocr|saveover / TOC_APP_LOG=<file>
//   TOC_APP_NONINTERACTIVE=1 / TOC_APP_EXIT=1
//
// 非交互模式的语义见 noninteractive.dart：一个模态对话框都不弹，需要拍板的地方
// 走安全默认（不覆盖任何已有文件，输出名自动唯一化），关键事件连同结束码进日志。
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_ocr/system/cpu_topology_ffi.dart';
import 'package:flutter_ocr/toc/manual_toc.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_ocr/toc/toc_page_map.dart';

import 'batch_page.dart';
import 'manual_toc_dialog.dart';
import 'noninteractive.dart';
import 'output_path.dart';
import 'pdf_thumb.dart';
import 'save_over.dart';
import 'thumb_dialogs.dart';
import 'toc_page_picker.dart';
import 'translate_page.dart';


/// preview / apply 的签名，与 flutter_ocr 的 toc_add.dart 一致。做成构造参数
/// 只是为了 widget test 能喂固定结果；产品路径永远走默认值（真实现）。
typedef TocPreviewFn = Future<TocAddPreview> Function(
  String pdfPath,
  TocAddOptions options,
);
typedef TocApplyFn = Future<TocAddResult> Function(
  String pdfPath,
  String outputPath,
  TocAddPreview preview,
  TocAddOptions options,
);

/// 一键流水线的签名（与 flutter_ocr 的 runFullPipeline 一致）。
/// 同样做成构造参数：widget test 用假实现验证按钮/进度/结果面板，不跑真 OCR。
typedef FullPipelineFn =
    Future<FullPipelineResult> Function({
      required String inputPath,
      required String outputPath,
      required FullPipelineOptions options,
      void Function(String status)? onProgress,
    });

/// 快通道的签名（与 flutter_ocr 的 runQuickBookmarkPipeline 一致）。
/// 同样做成构造参数：widget test 用假实现验证两个按钮/快结果面板，不跑真 OCR。
typedef QuickPipelineFn =
    Future<QuickBookmarkResult> Function({
      required String inputPath,
      required String outputPath,
      QuickBookmarkOptions options,
      void Function(String status)? onProgress,
    });

/// 另存为对话框的签名。做成构造参数，widget test 才能不弹原生窗口地验证流程。
typedef SaveLocationPicker = Future<String?> Function({
  required String suggestedName,
  required String initialDirectory,
});

/// 数一份 PDF 有多少页。做成构造参数的原因和上面几个一样：widget test 不该为了
/// 点一个按钮就去碰 pdfium。产品路径 = pdfium 读页数（flutter_ocr 已有入口，
/// 不新增依赖）。
typedef PdfPageCountFn = Future<int> Function(String pdfPath);

/// 手动录入目录的写入通道：单对象入参，widget test 注入假实现不碰 pdfium。
typedef ManualTocFn = Future<ManualTocRunSummary> Function(ManualTocJob job);

/// 页数走文档级的 FPDF_GetPageCount（毫秒级）。
///
/// 曾经写成 `scanTextLayer(pdfPath).pageCount` —— 那条为了统计覆盖率会把每一页的
/// 文字页都 LoadPage 一遍（496 页 1.7 s、603 页 3.0 s），全堵在 UI 线程上，
/// 用户点「手动指定目录页」就是干等好几秒。
Future<int> _pdfPageCountFromPdfium(String pdfPath) async => pdfPageCount(pdfPath);

/// 产品路径：file_selector 的原生另存为对话框。
///
/// 默认建议文件名是 <原名>_bookmarked.pdf、默认目录是源文件目录——
/// 弹出来就能直接回车，而"到底写到哪"由用户按下的那一刻决定。
Future<String?> pickSaveLocation({
  required String suggestedName,
  required String initialDirectory,
}) async {
  final FileSaveLocation? location = await getSaveLocation(
    acceptedTypeGroups: const <XTypeGroup>[
      XTypeGroup(label: 'PDF', extensions: <String>['pdf']),
    ],
    suggestedName: suggestedName,
    initialDirectory: initialDirectory.isEmpty ? null : initialDirectory,
  );
  return location?.path;
}

const Map<OcrMode, String> _ocrModeLabels = <OcrMode, String>{
  OcrMode.alwaysOcr: 'A · 总是 OCR（最准，最慢）',
  OcrMode.skipIfTextLayer: 'B · 有文字层就跳过 OCR（快）',
  OcrMode.askIfTextLayer: 'C · 有文字层先询问',
};

/// 阅读顺序策略的界面文案。标签要短到能塞进下拉框，原理放 [_readingOrderHint]。
const Map<ReadingOrderMode, String> _readingOrderLabels = <ReadingOrderMode, String>{
  ReadingOrderMode.geometry: '标准 · 纯几何排序（快）',
  ReadingOrderMode.layoutBoxed: '增强 · 版面框内重排（可能更准）',
};

/// 选到「增强」时才显示的说明：讲清它做什么、成本多少、边界在哪。
const String _readingOrderHint =
    '增强模式会多跑一次版面模型（PP-DocLayout-S，480x480），它回答一个纯几何排序'
    '看不见的问题：这块区域是图、表格还是正文。然后只在图形框内部把文字按行重排，'
    '框外一个字都不动。典型收益是表格/图区里的文字不再“竖着串”——实测英文真书 '
    '50 页框内打断 612→502、中文书跨栏跳变 25→12，文本内容零变化。代价约 36ms/页'
    '（OCR 单页约 12.4 秒的 0.3%）。边界：它改的是顺序，不是识别率——模型没认出的字'
    '它补不回来；若版面模型把正文误标成图形框，那片文字的先后可能被改乱。';

const Map<OutlineMode, String> _outlineModeLabels = <OutlineMode, String>{
  OutlineMode.linksOnly: 'A · 只加内链（保留原书签）',
  OutlineMode.keepExisting: 'B · 不改动（只输出副本）',
  OutlineMode.replaceExisting: 'C · 询问后覆盖原书签',
};

class TocPage extends StatefulWidget {
  const TocPage({
    super.key,
    this.previewFn = previewTocAdd,
    this.applyFn = applyTocAdd,
    this.pipelineFn = runFullPipeline,
    this.quickPipelineFn = runQuickBookmarkPipeline,
    this.manualTocFn = defaultManualTocFn,
    this.saveLocationFn = pickSaveLocation,
    this.pageCountFn = _pdfPageCountFromPdfium,
    this.thumbRender,
    this.initialPdfPath = '',
    this.initialOutputPath = '',
    this.nonInteractive,
  });

  final TocPreviewFn previewFn;
  final TocApplyFn applyFn;
  final FullPipelineFn pipelineFn;
  final QuickPipelineFn quickPipelineFn;
  final ManualTocFn manualTocFn;
  final SaveLocationPicker saveLocationFn;

  /// 页数来源（手动指定目录页要用）；null 页数的地方就点不动这个按钮。
  final PdfPageCountFn pageCountFn;

  /// 缩略图渲染实现：null = 后台 isolate（产品路径）；测试注入假实现。
  final PdfThumbRenderFn? thumbRender;
  final String initialPdfPath;
  final String initialOutputPath;

  /// 非交互（跑批）模式；null = 读环境变量（TOC_APP_NONINTERACTIVE / TOC_APP_AUTO）。
  /// 做成构造参数只是为了 widget test 能强制开关，产品路径永远走环境变量。
  final bool? nonInteractive;

  @override
  State<TocPage> createState() => _TocPageState();
}

class _TocPageState extends State<TocPage> {
  String _pdfPath = '';

  /// 另存为选过的输出路径；空 = 默认的 <原名>_bookmarked.pdf（源文件同目录）。
  String _outputPathOverride = '';

  /// 会话内记住上一次的保存目录，换一份 PDF 后另存为仍从那里开始。
  String _lastSaveDir = '';

  /// 缩略图缓存：同一 (路径, 页号, dpi) 只渲染一次，滚动时复用。
  final PdfThumbCache _thumbs = PdfThumbCache();

  /// 常驻的错误提示（防覆盖被拒之类），下次动作成功才清掉。
  String _errorNotice = '';

  OcrMode _ocrMode = OcrMode.skipIfTextLayer;
  OutlineMode _outlineMode = OutlineMode.replaceExisting;
  ReadingOrderMode _readingOrderMode = ReadingOrderMode.geometry;

  /// 用户自备的 rec 模型与字典（null = 随包 mobile 模型）。
  /// 产品不换模型（体积是底线），但形近字是 mobile rec 的天花板，所以留这个口子。
  String? _customRecModel;
  String? _customRecDict;

  /// 用户手动指定的目录页（1-based 物理页）；null = 还没指定。
  ///
  /// 这是**唯一**的目录页来源：产品里没有「自动找目录页」了，没指定就
  /// 直接报错让用户去点「手动指定目录页…」。
  List<int>? _tocPageOverride;

  /// 用户标明「这本书没有目录页」：书签阶段整体停用，只剩 OCR / 文字层可跑。
  bool _bookHasNoToc = false;

  /// 用户直接填的页码差值（第一章所在 PDF 页 − 目录里写的该章页码）。
  ///
  /// 这是**唯一**的页码来源：程序只做加法（目录里写的页码 + 这个差值），任何
  /// 页脚采样/正文首页一票/目录页邻域反推都已经从产品里删除。理由是实测——
  /// 自动猜一次（锚点指在目录页上）就让 363 条书签零命中、中位差 39 页。

  /// 没填就不出页码：书签只有标题、page = null。单值时等于差值本身；
  /// 多值（逗号分隔）时 = null，改用 [_deltaText] / [_pageOffsetDeltas]。
  int? _pageOffsetDelta;

  /// 差值输入框的原始文本（可含逗号，如 '27, -12'）。单差值路径不受影响。
  String _deltaText = '';

  /// 多页码体系：>= 2 个差值才生效；空/单值一律走老路径。
  List<int> get _pageOffsetDeltas => parsePageOffsetDeltas(_deltaText);

  /// 差值输入框；初始化时用环境变量（自动化取证）填上。
  final TextEditingController _deltaCtrl = TextEditingController();

  TocAddPreview? _preview;
  TocAddResult? _result;

  /// 只 OCR（写隐形文字层，不写书签）的结果。
  FullPipelineResult? _pipelineResult;

  /// 快通道结果（书签 + 内链，没有文字层）。
  QuickBookmarkResult? _quickResult;

  /// [取消] 只置这个标志；真正的停点在 OCR 的页边界（流水线里的 shouldCancel）。
  bool _cancelRequested = false;

  /// shouldCancel 被调用的次数（每次 = 一个页边界），用于自动化取证的
  /// `TOC_APP_CANCEL_AFTER=N`：跑到第 N 页就主动取消。
  int _cancelProbe = 0;

  /// 断点日志里已有多少页（> 0 才显示 [继续上次]）。
  int _journalPages = 0;

  /// 当前输出路径 + 断点后缀：流水线与界面共用同一套命名。
  String get _journalPath => SpansJournal.pathFor(_outputPath);

  /// 页边界上的取消判断（流水线回调）。
  bool _shouldCancelNow() {
    _cancelProbe++;
    if (_cancelRequested) {
      return true;
    }
    final int cancelAfter =
        int.tryParse(Platform.environment['TOC_APP_CANCEL_AFTER'] ?? '') ?? 0;
    return cancelAfter > 0 && _cancelProbe > cancelAfter;
  }

  /// 重新数一遍断点日志（换文件、跑完、取消后都要刷新 [继续上次] 的可见性）。
  void _refreshJournal() {
    final int pages = SpansJournal.countLines(_journalPath);
    if (!mounted || pages == _journalPages) {
      return;
    }
    setState(() => _journalPages = pages);
    _note('journal: $pages 页可续跑 ($_journalPath)');
  }

  void _cancelRun() {
    if (!_busy) {
      return;
    }
    _note('cancel requested: 等当前页做完就停');
    setState(() => _cancelRequested = true);
    _setStatus('正在取消：当前页做完就停，已完成的页会保留 …');
  }

  /// 是否给目录页自己补一条书签（默认开；toc_forge 没有这个行为，我们新增）。
  bool _selfBookmark = true;

  /// 流水线当前阶段（'OCR' / '注入文字层' / '写书签' …）与阶段内的原始进度文字。
  String _stageName = '';
  String _stageLine = '';

  /// 阶段内进度（0~1）；null = 该阶段无法给出页级进度。
  double? _stageProgress;

  /// OCR 推理线程数：null = 交给 ONNX Runtime 自己决定（按物理核）。
  ///
  /// 实测把逻辑核数硬塞给 intra-op 反而更慢（同批页 34.1 s → 39.5 s）：
  /// 超线程对卷积推理没有收益。默认就是自动，但允许用户覆盖。
  int? _ortThreads = _initOrtThreads();

  /// 本机拓扑：逻辑核 / 物理核 /（大小核时）两档划分。只用于界面显示与下拉范围。
  late final CpuTopology _cpu = detectCpuTopology();

  /// 线程下拉的档位：自动 + 1…逻辑核数（不再手写死列表，避免「有 1 没有 10」这种坑）。
  List<int> get _threadChoices => <int>[
    for (int n = 1; n <= _cpu.logicalCores; n++) n,
  ];

  static int? _initOrtThreads() {
    final String raw = Platform.environment['TOC_APP_THREADS'] ?? '';
    final int? v = int.tryParse(raw);
    return v != null && v > 0 ? v : null;
  }

  /// 流水线参数（环境变量只给自动化取证用，普通使用走默认值）。
  double get _pipelineDpi {
    final String raw = Platform.environment['TOC_APP_DPI'] ?? '';
    final double? v = double.tryParse(raw);
    return v != null && v > 0 ? v : 200;
  }

  String? get _modelsDir {
    final String v = Platform.environment['TOC_APP_MODELS'] ?? '';
    return v.isEmpty ? null : v;
  }

  /// 自动化取证通道：TOC_APP_REC_MODEL / TOC_APP_REC_DICT（成对给才生效）。
  /// UI 的 _customRecModel 优先；两者都没给 = 随包模型。
  String? get _envRecModel {
    final String m = Platform.environment['TOC_APP_REC_MODEL'] ?? '';
    final String d = Platform.environment['TOC_APP_REC_DICT'] ?? '';
    if (m.isEmpty || d.isEmpty) {
      return null;
    }
    return m;
  }

  String? get _envRecDict {
    final String m = Platform.environment['TOC_APP_REC_MODEL'] ?? '';
    final String d = Platform.environment['TOC_APP_REC_DICT'] ?? '';
    if (m.isEmpty || d.isEmpty) {
      return null;
    }
    return d;
  }

  String? get _fontPath {
    final String v = Platform.environment['TOC_APP_FONT'] ?? '';
    return v.isEmpty ? null : v;
  }

  /// 覆盖/跳过确认的结果：false 表示用户点了取消，写入必须被挡住。
  bool _confirmed = true;

  bool _busy = false;
  String _status = '选择一份 PDF，然后点「分析」。';
  final Stopwatch _clock = Stopwatch();
  Timer? _ticker;
  final String _logPath = Platform.environment['TOC_APP_LOG'] ?? '';

  /// 非交互（跑批）模式：不弹任何对话框，需要拍板的地方走安全默认。
  /// 由 [TocPage.nonInteractive] 或环境变量决定（见 noninteractive.dart）。
  bool _nonInteractive = false;

  /// 非交互模式跑完的结束码：0 成功 / 1 失败 / 2 取消（脚本直接判断）。
  int _exitCode = 0;

  @override
  void initState() {
    super.initState();
    _nonInteractive =
        widget.nonInteractive ?? isNonInteractive(Platform.environment);
    final String envPdf = Platform.environment['TOC_APP_PDF'] ?? '';
    _pdfPath = widget.initialPdfPath.isNotEmpty ? widget.initialPdfPath : envPdf;
    final String envOut = Platform.environment['TOC_APP_OUT'] ?? '';
    _outputPathOverride = widget.initialOutputPath.isNotEmpty
        ? widget.initialOutputPath
        : envOut;
    if (_outputPathOverride.isNotEmpty) {
      _lastSaveDir = parentDirectory(_outputPathOverride);
    }
    switch (Platform.environment['TOC_APP_OCR']) {
      case 'A':
        _ocrMode = OcrMode.alwaysOcr;
      case 'C':
        _ocrMode = OcrMode.askIfTextLayer;
      default:
        _ocrMode = OcrMode.skipIfTextLayer;
    }
    if (Platform.environment['TOC_APP_SELF_BOOKMARK'] == '0') {
      _selfBookmark = false;
    }
    // 质量档也能用环境变量指定：自动化取证要跑「更快」档**本身**（连同它传给
    // 用户的提示），而不是只把 dpi 改小、档位仍显示「标题更准」。
    switch (Platform.environment['TOC_APP_QUICK_QUALITY']) {
      case 'fastest':
        _quickQuality = QuickScanQuality.fastest;
      case 'balanced':
        _quickQuality = QuickScanQuality.balanced;
    }
    switch (Platform.environment['TOC_APP_OUTLINE']) {
      case 'A':
        _outlineMode = OutlineMode.linksOnly;
      case 'B':
        _outlineMode = OutlineMode.keepExisting;
      default:
        _outlineMode = OutlineMode.replaceExisting;
    }
    // 手动指定目录页的自动化取证通道：TOC_APP_TOC_PAGES='11,12'（1-based）。
    // 与 TOC_APP_PDF / TOC_APP_OCR 同一族，普通使用不会碰到。
    final String envTocPages = Platform.environment['TOC_APP_TOC_PAGES'] ?? '';
    if (envTocPages.trim().isNotEmpty) {
      final pages = <int>{
        for (final part in envTocPages.split(RegExp(r'[,;\s]+')))
          if (int.tryParse(part.trim()) case final int v when v > 0) v,
      }.toList()
        ..sort();
      if (pages.isNotEmpty) _tocPageOverride = pages;
    }
    // 页码差值的自动化取证通道：TOC_APP_PAGE_DELTA='28'（单值，老用法），
    // 或 TOC_APP_PAGE_DELTAS='27,-12'（多页码体系，按目录阅读顺序回落时切换）。
    final String envDeltas = Platform.environment['TOC_APP_PAGE_DELTAS'] ?? '';
    final String envDelta = Platform.environment['TOC_APP_PAGE_DELTA'] ?? '';
    final String deltaText = envDeltas.trim().isNotEmpty ? envDeltas : envDelta;
    if (deltaText.trim().isNotEmpty) {
      _deltaText = deltaText.trim();
      _deltaCtrl.text = _deltaText;
      final List<int> parsed = parsePageOffsetDeltas(_deltaText);
      _pageOffsetDelta = parsed.length == 1 ? parsed.first : null;
    }

    // 上次跑到一半的断点日志（<输出>.toc-resume.jsonl）：有就显示 [继续上次]。
    _journalPages = SpansJournal.countLines(_journalPath);
    if (_nonInteractive) {
      _note(
        'non-interactive: on（不弹任何对话框；需拍板处走安全默认：'
        '输出已存在 -> 唯一输出名，绝不覆盖 / C 策略询问 -> 自动选 A 最少破坏性）',
      );
      _note(
        'non-interactive: 窗口仍会闪一下——Flutter Windows 外壳无法从 Dart 侧'
        '禁止窗口显示或激活；这里只做到不请求焦点、不改窗口尺寸',
      );
    }
    final String auto = Platform.environment['TOC_APP_AUTO'] ?? '';
    if (auto.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_autoRun(auto));
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _clock.stop();
    super.dispose();
  }

  // ---------------------------------------------------------------- 小工具

  /// 当前输出路径：另存为选过就用它，否则默认 <原名>_bookmarked.pdf。
  String get _outputPath {
    if (_outputPathOverride.trim().isNotEmpty) {
      return _outputPathOverride.trim();
    }
    return defaultOutputPath(_pdfPath);
  }

  String get _pdfName {
    final String path = _pdfPath.trim();
    final int cut = path.lastIndexOf(Platform.pathSeparator);
    return cut >= 0 ? path.substring(cut + 1) : path;
  }

  /// 取证日志：TOC_APP_LOG 指向文件时，关键步骤同步追加到磁盘。
  /// 界面截图证明不了「分析出 28 条」这种数字，这份文本可以。
  void _note(String line) {
    if (_logPath.isEmpty) {
      return;
    }
    try {
      File(_logPath).writeAsStringSync(
        '$line\n',
        mode: FileMode.append,
        flush: true,
      );
    } on FileSystemException {
      // 日志写不进去不该影响主流程。
    }
  }

  void _startBusy(String message) {
    _clock
      ..reset()
      ..start();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) {
        setState(() {});
      }
    });
    setState(() {
      _busy = true;
      _status = message;
    });
  }

  void _stopBusy(String message) {
    _clock.stop();
    _ticker?.cancel();
    _ticker = null;
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _status = message;
    });
  }

  void _setStatus(String message) {
    if (!mounted) {
      return;
    }
    setState(() => _status = message);
  }

  TocAddOptions _options() => TocAddOptions(
    ocrMode: _ocrMode,
    outlineMode: _outlineMode,
    onProgress: _setStatus,
    ortIntraThreads: _ortThreads,
    tocPageOverride: _tocPageOverride,
    bookHasNoToc: _bookHasNoToc,
    pageOffsetDelta: _pageOffsetDelta,
    pageOffsetDeltas: _pageOffsetDeltas,
    readingOrderMode: _readingOrderMode,
    customRecModelPath: _customRecModel ?? _envRecModel,
    customRecDictPath: _customRecDict ?? _envRecDict,
  );

  /// 唯一主流程：先让用户指认目录页，选好了就顺势跑「快速加书签」。
  ///
  /// 为什么把两件事合成一个按钮：用户的心理模型是「我告诉你目录在哪，你去写书签」，
  /// 不是一个「先设置、再执行」的两段式操作。取消（返回 null）时什么都不做。
  Future<void> _pickThenQuick() async {
    if (_busy) {
      return;
    }
    final bool hadPick = await _pickTocPages();
    if (!mounted || !hadPick) {
      return;
    }
    if (_bookHasNoToc) {
      // 用户说这本书没目录：书签阶段没有意义，改成去补文字层（只 OCR）。
      await _runOcrOnly();
      return;
    }
    await _runManualBookmarks();
  }

  /// 打开手动目录页选择器，并把结果记住（含「这本书没有目录」这条断言）。
  ///
  /// 页数在按钮按下时才读：pdfium 是同步 FFI，放在 build 里会把首帧拖住。
  /// 返回 true = 用户确实做了选择（false = 取消或出错，调用方应就此收手）。
  Future<bool> _pickTocPages() async {
    if (_busy) {
      return false;
    }
    final String path = _pdfPath.trim();
    if (path.isEmpty) {
      _setStatus('先选一份 PDF。');
      return false;
    }
    // 页数是同步 FFI 读的（496 页约 1.7 s、603 页约 3.0 s）：先把这一帧画出去，
    // 否则用户点了按钮看到的是「没反应」。
    _setStatus('正在读页数…（大书要一两秒）');
    await WidgetsBinding.instance.endOfFrame;
    int pageCount;
    try {
      pageCount = await widget.pageCountFn(path);
    } on Object catch (e) {
      _note('manual toc: page count failed: $e');
      _setStatus('读不到这份 PDF 的页数：$e');
      return false;
    }
    if (!mounted) {
      return false;
    }
    if (pageCount <= 0) {
      _setStatus('这份 PDF 没有页：$path');
      return false;
    }
    final TocPagePickerResult? picked = await showTocPagePicker(
      context,
      pdfPath: path,
      pageCount: pageCount,
      initialPages: _tocPageOverride ?? const <int>[],
      initialDelta: _pageOffsetDelta,
      initialDeltaText: _deltaText,
      render: widget.thumbRender,
    );
    if (!mounted || picked == null) {
      // null = 用户取消，保持原样（不能取消一下就把上次的选择清掉）。
      return false;
    }
    setState(() {
      _bookHasNoToc = picked.bookHasNoToc;
      _tocPageOverride = picked.bookHasNoToc ? null : picked.pages;
      // 差值：用户填了就照它走；这本书没目录时清掉（没有页码要映射）。
      // 回填原始文本，逗号分隔的多值不能被 int.tryParse 抹成单个数。
      _pageOffsetDelta = picked.bookHasNoToc ? null : picked.pageOffsetDelta;
      _deltaText = picked.bookHasNoToc ? '' : (picked.deltaText ?? '');
      _deltaCtrl.text = _deltaText;
      // 目录页变了，旧的预览（tocPages/条目）就不再代表这次会写什么。
      _preview = null;
    });
    _note(
      'manual toc: bookHasNoToc=$_bookHasNoToc '
      'pages=${_tocPageOverride?.join(',') ?? '-'} '
      'pageCount=$pageCount',
    );
    _setStatus(
      _bookHasNoToc
          ? '已标明：这本书没有目录（只跑 OCR/文字层，不写书签）。'
          : '目录页：${_formatManualPages(_tocPageOverride!)}（手动指定）',
    );
    return true;
  }

  /// 清掉手动指定（下次点主按钮会重新问）。
  void _clearTocPick() {
    if (_busy || (_tocPageOverride == null && !_bookHasNoToc)) {
      return;
    }
    setState(() {
      _tocPageOverride = null;
      _bookHasNoToc = false;
      _preview = null;
    });
    _note('manual toc: cleared');
    _setStatus('已清除手动指定的目录页。');
  }

  static String _formatManualPages(List<int> pages) =>
      pages.map((int p) => 'p$p').join(', ');

  Future<bool> _ask(String question) async {
    // 非交互模式：一个对话框都不弹，按选项 A（最少破坏性）继续，并把
    // 「为什么自动选」写进日志——自动化脚本没有屏幕可看。
    if (_nonInteractive) {
      _note(
        'non-interactive: 自动选择 A（确认 / 最少破坏性），'
        '原因：非交互模式不能等待人工拍板；问题原文：${question.replaceAll('\n', ' ')}',
      );
      _note(
        'non-interactive: autoPick=A reason=no-human-responder '
        'question=${question.replaceAll('\n', ' ')}',
      );
      return true;
    }
    final bool? answer = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('需要你确认'),
        content: SizedBox(width: 420, child: Text(question)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  Future<void> _openFolder(String path) async {
    try {
      await Process.run('explorer.exe', <String>['/select,', path]);
      _note('open folder: $path');
    } on ProcessException catch (e) {
      _setStatus('打开文件夹失败：${e.message}');
    }
  }

  /// 用系统默认程序打开输出文件（Windows 走 cmd start，与"打开文件夹"同一套路）。
  Future<void> _openWithSystem(String path) async {
    if (!File(path).existsSync()) {
      _setStatus('文件不存在：$path');
      return;
    }
    try {
      await Process.run('cmd', <String>['/c', 'start', '', path]);
      _note('open with system default: $path');
    } on ProcessException catch (e) {
      _setStatus('用系统程序打开失败：${e.message}');
    }
  }

  /// 另存为：原生对话框，默认 <原名>_bookmarked.pdf + 源文件目录；
  /// 选完立刻校验一次，选回源文件会当场被拒。
  Future<void> _chooseOutput() async {
    final String source = _pdfPath.trim();
    if (source.isEmpty) {
      _setStatus('先选一份 PDF，再选保存位置。');
      return;
    }
    final String startDir = _lastSaveDir.isNotEmpty
        ? _lastSaveDir
        : parentDirectory(source);
    try {
      final String? picked = await widget.saveLocationFn(
        suggestedName: baseName(defaultOutputPath(source)),
        initialDirectory: startDir,
      );
      if (picked == null || picked.trim().isEmpty) {
        return;
      }
      final String fixed = ensurePdfExtension(picked.trim());
      if (!mounted) {
        return;
      }
      setState(() {
        _outputPathOverride = fixed;
        _lastSaveDir = parentDirectory(fixed);
      });
      _journalPages = SpansJournal.countLines(_journalPath);
      _note('save-as picked: $fixed journalPages=$_journalPages');
      final String? bad = validateOutputPath(input: source, output: fixed);
      if (bad != null) {
        _setStatus(bad);
        _flashError(bad);
        return;
      }
      _clearError();
      _setStatus('输出位置已改为：$fixed');
    } on Exception catch (e) {
      _setStatus('打开另存为对话框失败：$e');
    }
  }

  /// 输出文件已存在：必须问一句才覆盖（默认动作是取消）。
  Future<bool> _confirmOverwrite(String path) async {
    // 非交互模式不该走到这里（[outputPathDecision] 已经把输出改成唯一名字）；
    // 万一走到了，也绝不能静默覆盖用户的文件。
    if (_nonInteractive) {
      _note('non-interactive: 拦截覆盖确认弹框（不覆盖已有文件）: $path');
      return false;
    }
    final bool? answer = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('文件已存在'),
        content: SizedBox(
          width: 460,
          child: Text('文件已存在，是否覆盖？\n\n$path\n\n源文件不会被改动。'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('覆盖'),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  /// 输出文件已存在时怎么定输出路径。返回 null = 放弃本次写入。
  ///
  /// 交互模式：问一句（默认动作是取消）。非交互模式：**不问**，改成唯一名字
  /// 原名词干-pid.pdf，撞名再加 -2、-3…… —— 跑批绝不覆盖已有文件。
  Future<String?> _resolveOutputPath(String out) async {
    if (!File(out).existsSync()) {
      return out;
    }
    if (_nonInteractive) {
      final String unique = uniqueOutputPath(out);
      _note(
        'non-interactive: 自动跳过覆盖确认（不弹框），改用唯一输出名 $unique'
        '（原因：$out 已存在，非交互模式绝不覆盖已有文件）',
      );
      _note('non-interactive: 实际输出路径 = $unique');
      // ASCII 键值行：自动化脚本没有中文编码的顾虑，直接 grep 这一行。
      _note(
        'non-interactive: overwriteConfirm=skipped reason=output-exists '
        'requested=$out out=$unique',
      );
      if (mounted) {
        setState(() => _outputPathOverride = unique);
      } else {
        _outputPathOverride = unique;
      }
      return unique;
    }
    final bool overwrite = await _confirmOverwrite(out);
    if (!overwrite) {
      return null;
    }
    _note('overwrite confirmed: $out');
    return out;
  }

  /// 失败时给用户看的那句话。
  ///
  /// 流水线异常自带 [FullPipelineException.friendlyMessage] /
  /// [QuickPipelineException.friendlyMessage]：中文、能照做（「换一个保存位置」
  /// 「关掉正在打开它的程序」）。原来直接把 e.toString() 抛给用户，于是界面上
  /// 只有一句 `PathAccessException … errno=5` —— 用户看不懂也不知道下一步。
  /// 原始异常仍在 cause 里，日志/排查照旧拿得到。
  String _failureText(Object e) {
    if (e is FullPipelineException) {
      return '${e.stage}阶段失败：${e.friendlyMessage}';
    }
    if (e is QuickPipelineException) {
      return '快速加书签失败（${e.stage}阶段）：${e.friendlyMessage}';
    }
    return e.toString();
  }

  /// [assertOutputWritable] 的结论要过一遍这里再显示。
  ///
  /// output_path.dart 判「目录在不在」用的是 `Directory.existsSync()`；对**被 ACL
  /// 拒绝写入**的目录它会返回 false（Dart 的 exists 要开句柄），同一件事就被说成
  /// 「输出目录不存在」—— 目录明明在，只是写不进去。按真实类型纠一次，别让用户拿
  /// 着「不存在」去查路径。
  String _outputPathAdvice(String message, String output) {
    if (!message.contains('输出目录不存在')) {
      return message;
    }
    final String dir = parentDirectory(output);
    if (dir.isEmpty) {
      return message;
    }
    try {
      if (Directory(dir).statSync().type == FileSystemEntityType.directory) {
        return translateIoError(
          FileSystemException('写入失败', dir, const OSError('拒绝访问。', 5)),
          path: dir,
        );
      }
    } on FileSystemException {
      // 连 stat 都失败：保留原话（真的是不可达路径）。
    }
    return message;
  }

  /// 拒绝写入之类的事故必须显眼且不消失：常驻错误条 + 状态栏同一句。
  void _flashError(String message) {
    if (!mounted) {
      return;
    }
    setState(() => _errorNotice = message);
  }

  void _clearError() {
    if (!mounted || _errorNotice.isEmpty) {
      return;
    }
    setState(() => _errorNotice = '');
  }

  /// 放大单页预览：条目目标页、目录页都走这里。
  Future<void> _previewPage({
    required String pdfPath,
    required int pageIndex,
    required String title,
    String? subtitle,
  }) async {
    final String pdf = pdfPath.trim();
    if (pdf.isEmpty) {
      _setStatus('先选一份 PDF。');
      return;
    }
    final int pages = _preview?.pageCount ?? 0;
    await showPagePreviewDialog(
      context,
      pdfPath: pdf,
      cache: _thumbs,
      pageIndex: pageIndex,
      pageCount: pages > 0 ? pages : pageIndex + 1,
      title: title,
      subtitle: subtitle,
      render: widget.thumbRender,
    );
  }

  /// 输出文件抽查的页表：目录页 + 最多 8 个不同的书签目标页（不渲染全书）。
  List<PdfPreviewTarget> _outputTargets(TocAddPreview? preview) {
    if (preview == null) {
      return const <PdfPreviewTarget>[];
    }
    final List<PdfPreviewTarget> targets = <PdfPreviewTarget>[];
    final Set<int> seen = <int>{};
    for (final int pageNo in preview.tocPages) {
      if (seen.add(pageNo - 1)) {
        targets.add(
          PdfPreviewTarget(pageIndex: pageNo - 1, label: '目录 p$pageNo'),
        );
      }
    }
    int picked = 0;
    for (final TocPreviewItem it in preview.items) {
      if (picked >= 8) {
        break;
      }
      final int? idx = it.pageIndex;
      if (idx == null || !seen.add(idx)) {
        continue;
      }
      picked++;
      targets.add(
        PdfPreviewTarget(
          pageIndex: idx,
          label: '第 ${idx + 1} 页 · ${it.title}',
        ),
      );
    }
    return targets;
  }

  /// 写入成功后抽查输出文件本身（不是源文件）。
  Future<void> _previewOutput(TocAddResult result) async {
    final List<PdfPreviewTarget> targets = _outputTargets(_preview);
    if (targets.isEmpty) {
      _setStatus('没有可抽查的页：分析结果里没有目录页与书签目标页。');
      return;
    }
    await showOutputPreviewDialog(
      context,
      pdfPath: result.outputPath,
      cache: _thumbs,
      targets: targets,
      pageCount: _preview?.pageCount ?? 0,
      render: widget.thumbRender,
      onOpenWithSystem: () => _openWithSystem(result.outputPath),
    );
  }

  // ------------------------------------------------------------------ 动作

  /// 让用户自己指定更强的 rec 模型 + 配套字典（null 时用随包 mobile 模型）。
  ///
  /// 为什么做成手动：体积是产品底线，而形近字（人/入、0/O、Iran→lran）是 mobile
  /// rec 的能力天花板。需要更高精度的用户自己放一份 rec 进来，包体积零增长。
  /// 两个文件必须成对：不同 rec 模型的字符表不同，用错字典会把文字解成乱码
  /// （OnnxOcr 会在首次前向时校验类别数并当场报错，不静默）。
  Future<void> _pickCustomRec() async {
    try {
      final XFile? model = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'ONNX 模型', extensions: <String>['onnx']),
        ],
      );
      if (model == null || !mounted) {
        return;
      }
      final XFile? dict = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: '字符表', extensions: <String>['txt']),
        ],
      );
      if (dict == null || !mounted) {
        return;
      }
      setState(() {
        _customRecModel = model.path;
        _customRecDict = dict.path;
      });
      _note('custom-rec: model=${model.path} dict=${dict.path}');
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _errorNotice = '选择自定义模型失败：$e');
    }
  }

  Future<void> _pickFile() async {
    try {
      final XFile? file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'PDF', extensions: <String>['pdf']),
        ],
      );
      if (file == null) {
        return;
      }
      if (!mounted) {
        return;
      }
      _thumbs.clear(); // 换书了：旧书的缩略图缓存没用了
      setState(() {
        _pdfPath = file.path;
        _outputPathOverride = ''; // 输出回到新文件的默认位置
        _preview = null;
        _result = null;
        _quickResult = null;
        _pipelineResult = null;
        _confirmed = true;
        _status = '已选择：${file.path}';
      });
      _journalPages = SpansJournal.countLines(_journalPath);
      _note('selected pdf: ${file.path} journalPages=$_journalPages');
    } on Exception catch (e) {
      _setStatus('选择文件失败：$e');
    }
  }

  Future<void> _analyze() async {
    final String path = _pdfPath.trim();
    if (path.isEmpty) {
      _setStatus('先选一份 PDF。');
      return;
    }
    if (!File(path).existsSync()) {
      _setStatus('文件不存在：$path');
      return;
    }
    _clearError();
    _note('analyze start: $path ocr=${_ocrMode.name} outline=${_outlineMode.name}');
    _startBusy('分析中（只读，不会改文件）…');
    try {
      TocAddPreview preview = await widget.previewFn(path, _options());
      // C 模式（有文字层先询问）：这次预览没有带中间结果，确认后要按 B 重跑。
      while (preview.pendingQuestion != null && preview.pendingBlocksAnalysis) {
        if (!mounted) {
          return;
        }
        final bool ok = await _ask(preview.pendingQuestion!);
        if (!ok) {
          _note('analyze aborted by user at pending question');
          _exitCode = 2;
          _stopBusy('已中止（你点了取消）。');
          return;
        }
        _ocrMode = OcrMode.skipIfTextLayer;
        if (!mounted) {
          return;
        }
        setState(() => _status = '按你的选择跳过 OCR，重新分析 …');
        preview = await widget.previewFn(path, _options());
        // 非交互模式已经把「询问」自动答成 A 了；如果跳过 OCR 之后还在要人确认，
        // 那这个循环就永远转下去了——跑批最不能接受的就是无限等，直接收摊。
        if (_nonInteractive &&
            preview.pendingQuestion != null &&
            preview.pendingBlocksAnalysis) {
          _note(
            'non-interactive: giveUp reason=still-blocked-after-autoPick stage=analyze',
          );
          _exitCode = 1;
          _stopBusy('分析无法继续：跳过 OCR 后仍然要求人工确认（非交互模式已中止）。');
          return;
        }
      }
      bool confirmed = true;
      if (preview.pendingQuestion != null) {
        if (!mounted) {
          return;
        }
        confirmed = await _ask(preview.pendingQuestion!);
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _preview = preview;
        _result = null;
        _confirmed = confirmed;
      });
      _note('analyze done: pages=${preview.pageCount} existingOutline=${preview.existingOutlineCount} hasOutline=${preview.hasExistingOutline} pagesWithTextLayer=${preview.pagesWithTextLayer} tocPages=${preview.tocPages.join(',')} entries=${preview.entryCount} entriesWithPage=${preview.entriesWithPage} segments=${preview.pageMapSegments} offset=${preview.offset?.toString() ?? 'null'} spansSource=${preview.spansSource} spansElapsedMs=${preview.spansElapsedMs}');
      for (final String w in preview.warnings) {
        _note('  warning: $w');
      }
      final int shown = preview.items.length > 10 ? 10 : preview.items.length;
      for (int i = 0; i < shown; i++) {
        final TocPreviewItem it = preview.items[i];
        _note('  item[$i] L${it.level} ${it.title} -> page ${it.pageIndex == null ? 'null' : (it.pageIndex! + 1).toString()}');
      }
      _stopBusy(confirmed
          ? '分析完成：共 ${preview.entryCount} 条，可以写入。'
          : '分析完成，但覆盖确认被取消：写入已禁用。');
    } on Exception catch (e, st) {
      _note('analyze failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      _stopBusy('分析失败：$e');
    }
  }

  Future<void> _write() async {
    if (_bookHasNoToc) {
      _setStatus('你已标明这本书没有目录，没有书签可写；要补文字层请用「仅 OCR」。');
      return;
    }
    final TocAddPreview? preview = _preview;
    if (preview == null) {
      _setStatus('先点「分析」：没有分析结果就没有要写的东西。');
      return;
    }
    if (!_confirmed) {
      _setStatus('覆盖确认被取消：请重新分析并确认。');
      return;
    }
    String out = _outputPath;
    if (out.isEmpty) {
      _setStatus('输出路径为空。');
      return;
    }
    // 硬底线：输出与源文件相同 -> 一个字也不写。比对前两边都规范化成绝对路径，
    // 所以 相对路径 / 大小写不同 / 经过符号链接 的同等写法都会被抓到。
    try {
      assertOutputWritable(input: _pdfPath.trim(), output: out);
    } on OutputPathException catch (e) {
      _note('apply blocked: ${e.message}');
      _exitCode = 1;
      _setStatus(e.message);
      _flashError(e.message);
      return;
    }
    final String? decided = await _resolveOutputPath(out);
    if (decided == null) {
      _note('apply cancelled at overwrite confirm: $out');
      _exitCode = 2;
      _setStatus('已取消：输出文件已存在，没有覆盖，什么也没写。');
      return;
    }
    out = decided;
    _clearError();
    _note('apply start: in=${_pdfPath.trim()} out=$out');
    _startBusy('写入中 …（书签 + 内链）');
    try {
      final TocAddResult result = await widget.applyFn(
        _pdfPath.trim(),
        out,
        preview,
        _options(),
      );
      if (!mounted) {
        return;
      }
      setState(() => _result = result);
      _note('apply done: bookmarks=${result.bookmarksWritten} links=${result.linksWritten} segments=${result.pageMapSegments} elapsedMs=${result.elapsedMs} noChange=${result.noChange} duplicatesSkipped=${result.linksSkippedAsDuplicate} out=${result.outputPath}');
      for (final String w in result.warnings) {
        _note('  warning: $w');
      }
      _stopBusy('写入完成：书签 ${result.bookmarksWritten} 条、内链 ${result.linksWritten} 条、${(result.elapsedMs / 1000).toStringAsFixed(1)} 秒。');
    } on Exception catch (e, st) {
      _note('apply failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      _stopBusy('写入失败：$e');
    }
  }

  /// 打开「批量处理」页：一次选多本，串行跑完再给一张总表（不逐本弹框）。
  Future<void> _openTranslate() async {
    final String current = _pdfPath.trim();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) => TranslatePage(
          initialPdfPath: current.isEmpty ? null : current,
          modelsDir: _modelsDir,
        ),
      ),
    );
  }

  Future<void> _openBatch() async {
    final String current = _pdfPath.trim();
    _note('open batch page: seed=${current.isEmpty ? '(none)' : current}');
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) => BatchPage(
          initialFiles: current.isEmpty ? const <String>[] : <String>[current],
        ),
      ),
    );
  }

  /// 「保存到原文件」：书签写回原 PDF，原文件只在全部校验通过后才被替换。
  ///
  /// 五步在 save_over.dart 里（备份 -> 同目录临时文件 -> 校验 -> 原子 rename ->
  /// 失败清理），这里只负责：问一句、显示进度、把中文错误摆到界面上。
  Future<void> _saveOver() async {
    final String source = _pdfPath.trim();
    if (_bookHasNoToc) {
      _setStatus('你已标明这本书没有目录，没有书签可写。');
      return;
    }
    final TocAddPreview? preview = _preview;
    if (preview == null) {
      _setStatus('先点「分析」：没有分析结果就没有要写的东西。');
      return;
    }
    if (!_confirmed) {
      _setStatus('覆盖确认被取消：请重新分析并确认。');
      return;
    }
    if (source.isEmpty || !File(source).existsSync()) {
      _setStatus('原文件不存在：$source');
      return;
    }
    if (!_nonInteractive) {
      final String backup = baseName(nextBackupPath(source));
      final bool? go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext ctx) => AlertDialog(
          title: const Text('把书签写回原文件？'),
          content: SizedBox(
            width: 520,
            child: Text(
              '原文件将被替换：\n$source\n\n'
              '替换前会先备份为 $backup（已有同名备份就改用 .bak2/.bak3，'
              '绝不覆盖旧备份）。\n'
              '产物先写在同目录的临时文件并校验（页数不变、pdfium 能打开、'
              '书签 > 0），校验通过才替换。\n'
              '任何一步失败：临时文件删除，原文件一动不动。',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('备份并替换'),
            ),
          ],
        ),
      );
      if (go != true) {
        _note('save-over cancelled at confirm: $source');
        _setStatus('已取消：原文件没有改动。');
        return;
      }
    }
    _clearError();
    _note('save-over start: src=$source entries=${preview.entryCount}');
    _startBusy('保存到原文件 …（备份 -> 校验 -> 替换）');
    try {
      final SaveOverResult result = await saveOverOriginal(
        originalPath: source,
        writeTemp: (String temp) async {
          await widget.applyFn(source, temp, preview, _options());
        },
        onStep: (String line) => _note('save-over $line'),
      );
      if (!mounted) {
        return;
      }
      _note(
        'save-over done: backup=${result.backupPath} pages=${result.pageCount} '
        'bookmarks=${result.bookmarkCount} bytes=${result.bytes} '
        'elapsedMs=${result.elapsedMs}',
      );
      _stopBusy(result.summary);
    } on SaveOverException catch (e) {
      _note('save-over failed: stage=${e.stage} msg=${e.friendlyMessage}');
      _exitCode = 1;
      final String text = '保存到原文件失败（${e.stage}）：${e.friendlyMessage}';
      _stopBusy(text);
      _flashError(text);
    } on Object catch (e, st) {
      _note('save-over failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      final String text = '保存到原文件失败：$e';
      _stopBusy(text);
      _flashError(text);
    }
  }

  /// 流水线进度回调：阶段名 + 页级进度（如 `OCR 第 123/465 页`）+ 原始文字。
  ///
  /// 30 分钟的任务只给一句话是不合格的：界面必须能看出「现在在哪一阶段、
  /// 这一阶段走到第几页」，否则用户以为卡死了。
  void _onPipelineProgress(String message) {
    if (!mounted) {
      return;
    }
    final RegExpMatch? stage = RegExp(
      r'(?:阶段|快通道)\s*\d+\s*/\s*\d+\s*·\s*([^：:0-9]+)',
    ).firstMatch(message);
    final RegExpMatch? page = RegExp(r'(\d+)\s*/\s*(\d+)').firstMatch(message);
    double? progress;
    if (page != null) {
      final int done = int.parse(page.group(1)!);
      final int total = int.parse(page.group(2)!);
      if (total > 0) {
        progress = (done / total).clamp(0.0, 1.0);
      }
    }
    // 取证用：TOC_APP_LOG 打开时把每一句阶段/页级进度落到日志里
    // （界面截图证明不了「OCR 走到第 340/465 页」，日志可以）。
    _note('progress: $message');
    setState(() {
      _stageLine = message;
      if (stage != null) {
        _stageName = stage.group(1)!.trim();
      }
      if (progress != null) {
        _stageProgress = progress;
      }
    });
  }

  /// 快速加书签的扫描质量档：默认「标题更准」（dpi 100）。
  ///
  /// 默认不用最快那档，是因为标题写进 PDF 就固化了：实测 465 页真书 dpi 60 有
  /// 6/28 条标题带错字，dpi 100 是 0/28，而两者都是「等一两分钟」的量级。
  QuickScanQuality _quickQuality = QuickScanQuality.balanced;

  /// 快通道 dpi 的环境变量覆盖（自动化取证用；null = 由 [_quickQuality] 决定）。
  double? get _quickDpiOverride {
    final String raw = Platform.environment['TOC_APP_QUICK_DPI'] ?? '';
    final double? v = double.tryParse(raw);
    return v != null && v > 0 ? v : null;
  }

  /// 本次真正会传给快通道的 dpi（覆盖值优先，否则取档位默认）。
  double get _quickDpi => _quickDpiOverride ?? _quickQuality.dpi;

  /// 加目录书签（约 1 分钟）：只 OCR 用户指定的目录页 -> 按用户填的页码差值
  /// 换算 -> 书签 + 内链。产物**没有文字层**，页码映射可信度标
  /// singlePageOffset（= 用户给的单点差值、未校验全书），界面必须说清。
  ///
  /// 没有「先自己找目录页」的退路：[_tocPageOverride] 为空时流水线直接抛
  /// TocPagesNotSpecifiedException，界面会把它变成一句可执行的提示。
  Future<void> _runManualBookmarks() async {
    if (_busy) {
      return;
    }
    if (_bookHasNoToc) {
      _setStatus('你已标明这本书没有目录，书签阶段不跑；要补文字层请用「仅 OCR」。');
      return;
    }
    final String path = _pdfPath.trim();
    if (path.isEmpty) {
      _setStatus('先选一份 PDF。');
      return;
    }
    if (!File(path).existsSync()) {
      _setStatus('文件不存在：$path');
      return;
    }
    String out = _outputPath;
    try {
      assertOutputWritable(input: path, output: out);
    } on OutputPathException catch (e) {
      final String advice = _outputPathAdvice(e.message, out);
      _note('quick blocked: ${e.message} -> $advice');
      _exitCode = 1;
      _setStatus(advice);
      _flashError(advice);
      return;
    }
    final String? decided = await _resolveOutputPath(out);
    if (decided == null) {
      _note('quick cancelled at overwrite confirm: $out');
      _exitCode = 2;
      _setStatus('已取消：输出文件已存在，没有覆盖，什么也没写。');
      return;
    }
    out = decided;
    _clearError();
    _note(
      'quick start: in=$path out=$out quality=${_quickQuality.name} dpi=$_quickDpi '
      '(override=${_quickDpiOverride ?? '-'}) '
      'selfBookmark=$_selfBookmark models=${_modelsDir ?? '(assets)'}',
    );
    setState(() {
      _stageName = '';
      _stageLine = '准备中 …';
      _stageProgress = null;
      _quickResult = null;
      _pipelineResult = null;
      _result = null;
      _cancelRequested = false;
      _cancelProbe = 0;
    });
    _startBusy('快速加书签（只 OCR 目录页，约 1 分钟）…');
    try {
      final QuickBookmarkResult result = await widget.quickPipelineFn(
        inputPath: path,
        outputPath: out,
        options: QuickBookmarkOptions(
          quality: _quickQuality,
          dpi: _quickDpiOverride,
          modelsDir: _modelsDir,
          addTocSelfBookmark: _selfBookmark,
          tocPageOverride: _tocPageOverride,
          bookHasNoToc: _bookHasNoToc,
          pageOffsetDelta: _pageOffsetDelta,
          pageOffsetDeltas: _pageOffsetDeltas,
          shouldCancel: _shouldCancelNow,
          ortIntraThreads: _ortThreads,
        ),
        onProgress: _onPipelineProgress,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _quickResult = result;
        _stageProgress = 1;
      });
      _note(
        'quick done: out=${result.outputPath} pages=${result.pageCount} '
        'quality=${result.scanQuality.name} dpi=${result.scanDpi} '
        'scanned=${result.pagesScanned} tocPages=${result.tocPages.join(',')} '
        'entries=${result.entryCount}/${result.entriesWithPage} '
        'bookmarks=${result.bookmarksWritten} links=${result.linksWritten} '
        'dupes=${result.linksSkippedAsDuplicate} '
        'confidence=${result.pageMapConfidence.wire} offset=${result.offset} '
        'evidence=${result.offsetEvidence} corroborated=${result.offsetCorroboratedPages} '
        'textLayerExisted=${result.textLayerExisted} '
        'stages=${result.stageMs} charsSampled=${result.textLayerCharsSampled} '
        'elapsedMs=${result.elapsedMs}',
      );
      for (final String w in result.warnings) {
        _note('  warning: $w');
      }
      _thumbs.evictFile(result.outputPath);
      try {
        final TocAddPreview after = await widget.previewFn(
          result.outputPath,
          _options(),
        );
        if (mounted) {
          setState(() => _preview = after);
        }
        _note(
          'post-quick preview: entries=${after.entryCount} '
          'tocPages=${after.tocPages} warnings=${after.warnings.length}',
        );
      } on Object catch (e) {
        _note('post-quick preview failed: $e');
      }
      if (!mounted) {
        return;
      }
      _stopBusy(
        '快速加书签完成：书签 ${result.bookmarksWritten} 条、内链 ${result.linksWritten} 条，'
        '页码映射 ${result.pageMapConfidence.wire}（未校验全书），'
        '${(result.elapsedMs / 1000).toStringAsFixed(1)} 秒。',
      );
      _refreshJournal();
    } on FullPipelineCancelled catch (e) {
      _note('quick cancelled: $e');
      _exitCode = 2;
      _stopBusy('已取消快速加书签（已完成 ${e.pagesDone} 页）。');
      if (mounted) {
        setState(() => _cancelRequested = false);
      }
    } on Object catch (e, st) {
      _note('quick failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      _stopBusy(_failureText(e));
      _flashError(_failureText(e));
    }
  }

  /// 只写文字层：不生成任何书签，输出单独命名，避免覆盖已做好的成品。
  String get _ocrOnlyOutputPath {
    final String out = _outputPath;
    final String stem = out.toLowerCase().endsWith('.pdf')
        ? out.substring(0, out.length - 4)
        : out;
    return '${stem.replaceAll('_bookmarked', '_ocr')}_textlayer.pdf';
  }

  Future<void> _runOcrOnly() => _runFullStage(
    inputPath: _pdfPath.trim(),
    outputPath: _ocrOnlyOutputPath,
    busyLabel: '只做 OCR + 文字层（不写书签，可能 30+ 分钟）…',
  );

  /// 全书 OCR -> 注入文字层 -> 一个输出文件（书签阶段恒不开）。
  ///
  /// 支持取消与断点续跑：取消只在 OCR 的**页边界**生效，已做完的页留在
  /// `<输出>.toc-resume.jsonl` 里，再点一次开始（或 [继续上次]）就接着跑。
  Future<void> _runFullStage({
    required String inputPath,
    required String outputPath,
    required String busyLabel,
  }) async {
    final String path = inputPath;
    if (path.isEmpty) {
      _setStatus('先选一份 PDF。');
      return;
    }
    if (!File(path).existsSync()) {
      _setStatus('文件不存在：$path');
      return;
    }
    String out = outputPath;
    try {
      assertOutputWritable(input: path, output: out);
    } on OutputPathException catch (e) {
      final String advice = _outputPathAdvice(e.message, out);
      _note('pipeline blocked: ${e.message} -> $advice');
      _exitCode = 1;
      _setStatus(advice);
      _flashError(advice);
      return;
    }
    final String? decided = await _resolveOutputPath(out);
    if (decided == null) {
      _note('pipeline cancelled at overwrite confirm: $out');
      _exitCode = 2;
      _setStatus('已取消：输出文件已存在，没有覆盖，什么也没写。');
      return;
    }
    out = decided;
    _clearError();
    _note(
      'pipeline start: in=$path out=$out dpi=$_pipelineDpi '
      'models=${_modelsDir ?? '(assets)'} journalPages=$_journalPages',
    );
    setState(() {
      _stageName = '';
      _stageLine = '准备中 …';
      _stageProgress = null;
      _pipelineResult = null;
      _result = null;
      _cancelRequested = false;
      _cancelProbe = 0;
    });
    _startBusy(busyLabel);
    try {
      final FullPipelineResult result = await widget.pipelineFn(
        inputPath: path,
        outputPath: out,
        options: FullPipelineOptions(
          dpi: _pipelineDpi,
          modelsDir: _modelsDir,
          fontPath: _fontPath,
          skipBookmarkStage: true,
          shouldCancel: _shouldCancelNow,
          readingOrderMode: _readingOrderMode,
          customRecModelPath: _customRecModel ?? _envRecModel,
          customRecDictPath: _customRecDict ?? _envRecDict,
        ),
        onProgress: _onPipelineProgress,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _pipelineResult = result;
        _stageProgress = 1;
      });
      _note(
        'pipeline done: out=${result.outputPath} pages=${result.pageCount} '
        'ocr=${result.pagesOcr} stamped=${result.pagesStamped} '
        'bookmarks=${result.bookmarksWritten} links=${result.linksWritten} '
        'dupes=${result.linksSkippedAsDuplicate} selfBookmark=${result.selfBookmarkAdded} '
        'tocPages=${result.tocPages.join(',')} stages=${result.stageMs} '
        'charsSampled=${result.textLayerCharsSampled} elapsedMs=${result.elapsedMs}',
      );
      for (final String w in result.warnings) {
        _note('  warning: $w');
      }
      _thumbs.evictFile(result.outputPath);
      // 顺手把输出文件再分析一遍：一键处理完，条目列表里就该显示刚写进去的树。
      // 失败不影响结果（输出文件已经落盘），只记日志。
      try {
        final TocAddPreview after = await widget.previewFn(
          result.outputPath,
          _options(),
        );
        if (mounted) {
          setState(() => _preview = after);
        }
        _note(
          'post-run preview: entries=${after.entryCount} '
          'tocPages=${after.tocPages} warnings=${after.warnings.length}',
        );
      } on Object catch (e) {
        _note('post-run preview failed: $e');
      }
      if (!mounted) {
        return;
      }
      final String reusedNote = result.pagesReused > 0
          ? '（复用断点 ${result.pagesReused} 页）'
          : '';
      _stopBusy(
        '文字层补全完成：'
        '文字层 ${result.pagesStamped} 页$reusedNote，'
        '${(result.elapsedMs / 1000).toStringAsFixed(1)} 秒。',
      );
      _refreshJournal();
    } on FullPipelineCancelled catch (e) {
      // 取消不是失败：断点还在，界面要能一键接着跑。
      _note('pipeline cancelled: $e');
      _exitCode = 2;
      _stopBusy(
        '已取消：OCR 已完成 ${e.pagesDone} 页（复用 ${e.pagesReused} 页），'
        '断点已保留。点「继续上次」接着跑。',
      );
      _refreshJournal();
      if (mounted) {
        setState(() => _cancelRequested = false);
      }
    } on Object catch (e, st) {
      _note('pipeline failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      _stopBusy(_failureText(e));
      _flashError(_failureText(e));
      _refreshJournal();
    }
  }

  /// 快路径：不重跑 OCR，按现有两段（分析 -> 写入）只补书签/内链。
  Future<void> _fastPath() async {
    if (_busy) {
      return;
    }
    if (_bookHasNoToc) {
      _setStatus('你已标明这本书没有目录，书签阶段不跑；要补文字层请用「仅 OCR」。');
      return;
    }
    setState(() {
      _ocrMode = OcrMode.skipIfTextLayer;
      _pipelineResult = null;
      _stageName = '';
      _stageLine = '';
      _stageProgress = null;
    });
    await _analyze();
    if (!mounted || _preview == null || !_confirmed) {
      return;
    }
    await _write();
  }

  /// 打开「手动录入目录」对话框：与「选目录页 -> OCR」并列的独立一条路。
  Future<void> _openManualToc() async {
    if (_busy) {
      return;
    }
    final String path = _pdfPath.trim();
    if (path.isEmpty) {
      _setStatus('先选一份 PDF。');
      return;
    }
    if (!File(path).existsSync()) {
      _setStatus('文件不存在：$path');
      return;
    }
    final int pageCount;
    try {
      pageCount = await widget.pageCountFn(path);
    } on Object catch (e) {
      _setStatus('读页数失败：$e');
      return;
    }
    if (!mounted) {
      return;
    }
    final ManualTocRequest? request = await showManualTocDialog(
      context,
      pageCount: pageCount,
      initialDeltaText: _deltaText,
      initialTocPages: _tocPageOverride ?? const <int>[],
    );
    if (request == null || !mounted) {
      return;
    }
    await _runManualToc(request);
  }

  Future<void> _runManualToc(ManualTocRequest request) async {
    final String modeName = request.mode.name;
    final int lineCount = request.lines.length;
    final String tocPagesCsv = request.tocPages.join(',');
    final String deltaTextRaw = request.deltaText;
    final bool thenOcr = request.thenFullOcr;
    final String path = _pdfPath.trim();
    String out = _outputPath;
    try {
      assertOutputWritable(input: path, output: out);
    } on OutputPathException catch (e) {
      final String advice = _outputPathAdvice(e.message, out);
      final String msg = e.message;
      _note('manual toc blocked: $msg -> $advice');
      _exitCode = 1;
      _setStatus(advice);
      _flashError(advice);
      return;
    }
    final String? decided = await _resolveOutputPath(out);
    if (decided == null) {
      _note('manual toc cancelled at overwrite confirm: $out');
      _exitCode = 2;
      _setStatus('已取消：输出文件已存在，没有覆盖，什么也没写。');
      return;
    }
    out = decided;
    _clearError();
    _note(
      'manual toc start: in=$path out=$out mode=$modeName lines=$lineCount '
      'delta=$deltaTextRaw tocPages=$tocPagesCsv thenFullOcr=$thenOcr',
    );
    setState(() {
      _stageName = '';
      _stageLine = '准备中 …';
      _stageProgress = null;
      _quickResult = null;
      _pipelineResult = null;
      _result = null;
      _cancelRequested = false;
      _cancelProbe = 0;
    });
    _startBusy('写入手动录入的书签…');
    try {
      final ManualTocRunSummary summary = await widget.manualTocFn(
        ManualTocJob(
          inputPath: path,
          outputPath: out,
          lines: request.lines,
          mode: request.mode,
          tocPages: request.tocPages,
          dpi: _pipelineDpi,
          modelsDir: _modelsDir,
          onProgress: _onPipelineProgress,
          shouldCancel: _shouldCancelNow,
          ortIntraThreads: _ortThreads,
        ),
      );
      if (!mounted) {
        return;
      }
      final int bms = summary.bookmarksWritten;
      final int lks = summary.linksWritten;
      final int warnCount = summary.warnings.length;
      _note(
        'manual toc done: out=$out bookmarks=$bms links=$lks warnings=$warnCount',
      );
      for (final String w in summary.warnings) {
        _note('  warning: $w');
      }
      _thumbs.evictFile(out);
      _stopBusy('手动目录写入完成：书签 $bms 条、内链 $lks 条。');
      _refreshJournal();
      if (thenOcr) {
        await _runFullStage(
          inputPath: out,
          outputPath: _ocrOnlyOutputPath,
          busyLabel: '写完后补全书 OCR + 文字层（保留书签，可能 30+ 分钟）…',
        );
      }
    } on Object catch (e, st) {
      _note('manual toc failed: $e');
      _exitCode = 1;
      debugPrint(st.toString());
      _stopBusy(_failureText(e));
      _flashError(_failureText(e));
    }
  }

  /// 无人值守取证：TOC_APP_AUTO=manual_entry，从文本文件读粘贴目录。
  Future<void> _runManualTocFromEnv() async {
    final String textPath = Platform.environment['TOC_APP_MANUAL_TOC'] ?? '';
    if (textPath.trim().isEmpty) {
      _note('TOC_APP_AUTO=manual_entry 但 TOC_APP_MANUAL_TOC 没给文本文件路径，不跑。');
      _exitCode = 1;
      return;
    }
    final File f = File(textPath.trim());
    if (!f.existsSync()) {
      _note('manual toc text file not found: $textPath');
      _exitCode = 1;
      _setStatus('录入目录的文本文件不存在：$textPath');
      return;
    }
    final String text;
    try {
      text = f.readAsStringSync();
    } on Object catch (e) {
      _note('manual toc read failed: $e');
      _exitCode = 1;
      _setStatus('读取录入目录文本失败：$e');
      return;
    }
    final int pageCount = await widget.pageCountFn(_pdfPath.trim());
    final List<ManualTocLine> lines = parseManualTocText(text);
    applyManualTocPages(
      lines,
      deltas: _pageOffsetDeltas,
      pageCount: pageCount,
    );
    if (lines.isEmpty) {
      _note('manual toc env: 文本里解析不出任何标题，不跑。');
      _exitCode = 1;
      return;
    }
    final String modeWire = Platform.environment['TOC_APP_MANUAL_MODE'] ?? 'a';
    final ManualTocMode mode = modeWire.toLowerCase() == 'b'
        ? ManualTocMode.ocrReinforce
        : ManualTocMode.bookmarksOnly;
    final List<int> tocPages = _tocPageOverride ?? const <int>[];
    if (mode == ManualTocMode.ocrReinforce && tocPages.isEmpty) {
      _note('manual toc env: B 模式但 TOC_APP_TOC_PAGES 没给目录页，不跑。');
      _exitCode = 1;
      return;
    }
    final bool thenFullOcr =
        Platform.environment['TOC_APP_MANUAL_THEN_OCR'] == '1';
    await _runManualToc(
      ManualTocRequest(
        lines: lines,
        mode: mode,
        tocPages: tocPages,
        thenFullOcr: thenFullOcr,
        deltaText: _deltaText,
      ),
    );
  }

  Future<void> _autoRun(String mode) async {
    // TOC_APP_AUTO 只剩四个无人值守入口（全书 OCR 依赖插件，只能真进程跑）：
    //   TOC_APP_AUTO=manual_entry -> 手动录入目录：TOC_APP_MANUAL_TOC=<文本文件>
    //                           TOC_APP_MANUAL_MODE=a|b、TOC_APP_PAGE_DELTA(S)，
    //                           B 还要 TOC_APP_TOC_PAGES
    //   TOC_APP_AUTO=manual   -> 手动流程：用 TOC_APP_TOC_PAGES 指定目录页 +
    //                           TOC_APP_PAGE_DELTA(S) 填差值，写书签（等同于点
    //                           「选目录页并加书签」，只是页号来自环境变量）
    //   TOC_APP_AUTO=ocr      -> 只 OCR + 写隐形文字层
    //   TOC_APP_AUTO=saveover -> 保存到原文件（.bak 备份）
    // 曾经还有 analyze/write/quick/complete/pipeline：那些都在「自动找目录页 /
    // 自动标定页码」的旧路径上，已经随功能一起删除。
    switch (mode) {
      case 'manual':
        if (_tocPageOverride == null || _tocPageOverride!.isEmpty) {
          _note('TOC_APP_AUTO=manual 但 TOC_APP_TOC_PAGES 没给目录页，不跑。');
          _exitCode = 1;
          break;
        }
        await _runManualBookmarks();
      case 'manual_entry':
        await _runManualTocFromEnv();
      case 'ocr':
        await _runOcrOnly();
      case 'saveover':
        // 保存到原文件（五步安全流程）：自动化取证用，验证 .bak/页数/书签。
        await _analyze();
        if (mounted && _preview != null && _confirmed) {
          await _saveOver();
        }
      default:
        _note(
          'TOC_APP_AUTO=$mode 不再支持（只剩 manual|manual_entry|ocr|saveover：'
          '自动找目录页/自动标定页码已经删除）',
        );
    }
    // TOC_APP_EXIT=1：跑完就退出，供脚本无人值守取证用。
    // 非交互模式（跑批）额外自动退出并带上结束码——一个等谁来关的窗口就是
    // 一次卡死，脚本还要能从退出码判断成败。
    if (Platform.environment['TOC_APP_EXIT'] == '1' || _nonInteractive) {
      _note(
        'auto run finished (mode=$mode nonInteractive=$_nonInteractive '
        'exitCode=$_exitCode) quitting',
      );
      _note('exit code: $_exitCode (0=成功 1=失败 2=取消)');
      exit(_exitCode);
    }
  }

  // ------------------------------------------------------------------ 视图

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _header(theme),
            const Divider(height: 1),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(width: 372, child: _controls(theme)),
                    const SizedBox(width: 16),
                    Expanded(child: _results(theme)),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            _statusBar(theme),
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.menu_book_outlined,
              color: theme.colorScheme.onPrimary,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '目录书签',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '扫描 PDF 目录页 → 层级书签 + 可点击内链',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const Spacer(),
          TextButton.icon(
            key: const Key('open_translate'),
            onPressed: _openTranslate,
            icon: const Icon(Icons.translate, size: 18),
            label: const Text('翻译…'),
          ),
          const SizedBox(width: 8),
          if (_busy)
            Row(
              children: <Widget>[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  '运行中 · 已用 ${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            )
          else
            Text(
              '空闲',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _controls(ThemeData theme) {
    final TocAddPreview? preview = _preview;
    // 用户标明了「这本书没有目录页」就没得写：书签阶段整体停用（这条断言不是
    // 一次失败的搜索，界面不能装作还有机会），OCR/文字层照跑。
    final bool canWrite = !_busy &&
        !_bookHasNoToc &&
        preview != null &&
        _confirmed &&
        preview.entryCount > 0;
    // 「保存到原文件」= 更重的一步（会替换原文件），门槛不比写入低。
    final bool canSaveOver =
        canWrite && _pdfPath.trim().isNotEmpty && File(_pdfPath.trim()).existsSync();
    // 主操作固定在左下角：窗口再矮也点得到（30 分钟的任务不能因为滚动就消失），
    // 文件与策略在上面滚动。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ListView(
            children: <Widget>[
        _Panel(
          title: '1 · 文件（输入 / 输出）',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _pickFile,
                      icon: const Icon(Icons.folder_open, size: 18),
                      label: const Text('选择 PDF'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _openBatch,
                      icon: const Icon(Icons.library_add_outlined, size: 18),
                      label: const Text('批量处理…'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_pdfPath.isEmpty)
                Text(
                  '尚未选择文件',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _pdfName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Tooltip(
                      message: _pdfPath,
                      child: Text(
                        _pdfPath,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 6),
              Text(
                '输出（另存为 / 写回原文件，写回前先备份）',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Tooltip(
                      message: _outputPath.isEmpty ? '先选 PDF' : _outputPath,
                      child: Text(
                        _outputPath.isEmpty ? '（先选 PDF）' : _outputPath,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busy || _pdfPath.trim().isEmpty
                        ? null
                        : _chooseOutput,
                    child: const Text('更改…'),
                  ),
                  const SizedBox(width: 6),
                  // 写回原文件是「输出」的另一种落点，和「更改…」（另存为）放同一行：
                  // 用户的直觉是「存哪儿」都在这一个框里决定，不该跑到下面的动作区。
                  Tooltip(
                    message: _pdfPath.isEmpty
                        ? '先选 PDF'
                        : '覆盖原文件：先备份为 '
                              '${baseName(nextBackupPath(_pdfPath.trim()))}'
                              '，校验通过才替换',
                    child: OutlinedButton(
                      key: const Key('save-over-button'),
                      onPressed: canSaveOver ? _saveOver : null,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                        side: BorderSide(
                          color: theme.colorScheme.error.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                      child: const Text('保存到原文件'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 手动目录页放在同一行：1100x820 下控件区没有多余竖向空间，
              // 按钮 + 状态 chip 竖直堆叠会顶掉底部那条「目录页自己也加一条书签」。
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const Key('toc-manual-pick'),
                    onPressed: _busy || _pdfPath.trim().isEmpty
                        ? null
                        : _pickTocPages,
                    icon: const Icon(Icons.toc, size: 16),
                    label: const Text('手动指定目录页…'),
                  ),
                  if (_bookHasNoToc || _tocPageOverride != null) ...<Widget>[
                    const SizedBox(width: 6),
                    Icon(
                      _bookHasNoToc ? Icons.block_outlined : Icons.push_pin_outlined,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _bookHasNoToc
                            ? '已标明：这本书没有目录'
                            : '目录页：${_formatManualPages(_tocPageOverride!)}（手动）',
                        key: const Key('toc-manual-chip'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: IconButton(
                        key: const Key('toc-manual-clear'),
                        padding: EdgeInsets.zero,
                        iconSize: 14,
                        tooltip: '清除手动指定的目录页',
                        onPressed: _busy ? null : _clearTocPick,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  const SizedBox(width: 6),
                  // 页码差值：唯一的标定入口，贴在行尾（1100x820 下没有多余的
                  // 竖向空间再多开一行）。填了它，页脚采样、正文首页一票、目录页
                  // 邻域反推全部跳过 —— 用户自己算一个数，程序只做加法。
                  Tooltip(
                    message:
                        '页码差值 = 第一章所在的 PDF 页 − 目录里写的该章页码。'
                        '例：第一章在 PDF 第 29 页、目录写「第1章 …… 1」，就填 28。'
                        '填了它就不再做任何自动标定，所有页码照这个数加。'
                        '多套页码（前言另起 / 多卷合订 / 附录重新编号）用逗号填多个，'
                        '如 28,15：目录阅读顺序里印刷页码回落一次就切到下一个差值。',
                    child: Text('页码差值', style: theme.textTheme.bodySmall),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 54,
                    child: TextField(
                      key: const Key('page-delta-field'),
                      controller: _deltaCtrl,
                      keyboardType: TextInputType.text,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '28,15',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 8,
                        ),
                      ),
                      onChanged: (String v) => setState(() {
                        _deltaText = v;
                        final List<int> parsed = parsePageOffsetDeltas(v);
                        _pageOffsetDelta = parsed.length == 1 ? parsed.first : null;
                      }),
                    ),
                  ),
                ],
              ),

            ],
          ),
        ),
        const SizedBox(height: 8),
        _Panel(
          title: '2 · 策略与执行',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<OcrMode>(
                      // key: 分析时 C 模式会自动切到 B（跳过 OCR 重跑），而
                      // initialValue 只在 FormField 首次构建时生效，换 key 才能
                      // 让下拉框显示真实生效的策略。
                      key: ValueKey<OcrMode>(_ocrMode),
                      initialValue: _ocrMode,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'OCR 策略',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _ocrModeLabels.entries
                          .map(
                            (MapEntry<OcrMode, String> e) => DropdownMenuItem<OcrMode>(
                              value: e.key,
                              child: Text(e.value, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: _busy
                          ? null
                          : (OcrMode? v) {
                              if (v == null) {
                                return;
                              }
                              setState(() => _ocrMode = v);
                            },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<OutlineMode>(
                      key: ValueKey<OutlineMode>(_outlineMode),
                      initialValue: _outlineMode,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '已有目录策略',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _outlineModeLabels.entries
                          .map(
                            (MapEntry<OutlineMode, String> e) => DropdownMenuItem<OutlineMode>(
                              value: e.key,
                              child: Text(e.value, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: _busy
                          ? null
                          : (OutlineMode? v) {
                              if (v == null) {
                                return;
                              }
                              setState(() => _outlineMode = v);
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 阅读顺序策略：默认「标准」= 与历史行为逐字节一致；选「增强」才加载版面模型。
              DropdownButtonFormField<ReadingOrderMode>(
                key: ValueKey<ReadingOrderMode>(_readingOrderMode),
                initialValue: _readingOrderMode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '阅读顺序',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: _readingOrderLabels.entries
                    .map(
                      (MapEntry<ReadingOrderMode, String> e) => DropdownMenuItem<ReadingOrderMode>(
                        value: e.key,
                        child: Text(e.value, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (ReadingOrderMode? v) {
                        if (v == null) {
                          return;
                        }
                        setState(() => _readingOrderMode = v);
                        _note('reading-order: ${v.name}');
                      },
              ),
              if (_readingOrderMode == ReadingOrderMode.layoutBoxed)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _readingOrderHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '引擎 PP-OCRv6 中英混合',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('pick-custom-rec'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 24),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _busy ? null : _pickCustomRec,
                    child: Text(
                      _customRecModel == null ? '自备识别模型…' : '自定义 rec',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  if (_customRecModel != null)
                    InkWell(
                      key: const Key('clear-custom-rec'),
                      onTap: _busy
                          ? null
                          : () => setState(() {
                                _customRecModel = null;
                                _customRecDict = null;
                              }),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(Icons.restart_alt, size: 16),
                      ),
                    ),
                  const SizedBox(width: 6),
                  DropdownButton<int?>(
                    value: _ortThreads,
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    items: <DropdownMenuItem<int?>>[
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('线程：自动'),
                      ),
                      for (final int n in _threadChoices)
                        DropdownMenuItem<int?>(
                          value: n,
                          child: Text('线程：$n'),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (int? v) => setState(() => _ortThreads = v),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${_cpu.summary}。自动 = 按物理核开线程。',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Text(
                '扫描质量：标题更准（dpi 100）',
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
              ),
              const SizedBox(height: 4),
              // 主流程 = 手动：先让用户指认目录页，再跑书签。产品里没有
              // 「自动找目录页」这个入口了 —— 实测它在扫描书上又慢又不准。
              FilledButton.icon(
                key: const Key('toc-manual-flow'),
                onPressed: _busy || _pdfPath.trim().isEmpty
                    ? null
                    : () => _pickThenQuick(),
                icon: const Icon(Icons.toc, size: 18),
                label: Text(
                  _bookHasNoToc
                      ? '标明没有目录 → 仅 OCR'
                      : _tocPageOverride == null
                      ? '选目录页并加书签'
                      : '改选目录页并加书签',
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _bookHasNoToc
                    ? '你已标明这本书没有目录：书签阶段停用，仍可「仅 OCR」补文字层。'
                    : _tocPageOverride == null
                    ? '先翻到印着「目录 / Contents」的那几页点选（可多选），再填右边的页码差值。'
                    : '书签按你指定的目录页生成；页码 = 目录里写的页码 + 你填的差值。',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: _bookHasNoToc
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _runOcrOnly,
                      icon: const Icon(Icons.subject, size: 18),
                      label: const Text('仅 OCR'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy || _bookHasNoToc ? null : _fastPath,
                      icon: const Icon(Icons.bolt, size: 18),
                      label: const Text('仅加书签'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('toc-manual-entry'),
                      onPressed: _busy || _pdfPath.trim().isEmpty
                          ? null
                          : _openManualToc,
                      icon: const Icon(Icons.playlist_add, size: 18),
                      label: const Text('录入目录'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '仅 OCR 只补文字层；仅加书签复用已有文字层。',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Divider(height: 10),
              // 不用 SwitchListTile：它要求最近的 Material 祖先来画墨水效果，
              // 而 _Panel 是带背景色的 DecoratedBox，Flutter 会直接断言失败。
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '目录页自己也加一条书签',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Switch(
                    value: _selfBookmark,
                    onChanged: _busy ? null : (bool v) => setState(() => _selfBookmark = v),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _analyze,
                icon: const Icon(Icons.search, size: 18),
                label: const Text('分析'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: canWrite ? _write : null,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('写入书签'),
              ),
            ),
          ],
        ),

        if (_errorNotice.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.colorScheme.error),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.block,
                  size: 16,
                  color: theme.colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _errorNotice,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_result != null) ...<Widget>[
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _openFolder(_result!.outputPath),
              icon: const Icon(Icons.folder_rounded, size: 18),
              label: const Text('打开所在文件夹'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _results(ThemeData theme) {
    final TocAddPreview? preview = _preview;
    final TocAddResult? result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_busy || _stageLine.isNotEmpty || _journalPages > 0) ...<Widget>[
          _progressPanel(theme),
          const SizedBox(height: 12),
        ],
        if (_quickResult != null) ...<Widget>[
          _quickPanel(theme, _quickResult!),
          const SizedBox(height: 12),
        ],
        if (_pipelineResult != null) ...<Widget>[
          _pipelinePanel(theme, _pipelineResult!),
          const SizedBox(height: 12),
        ],
        if (result != null) ...<Widget>[
          _resultBanner(theme, result),
          const SizedBox(height: 12),
          _outputPreviewPanel(theme, result),
          const SizedBox(height: 12),
        ],
        _summaryPanel(theme, preview),
        if (preview != null && preview.tocPages.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _tocPagesPanel(theme, preview),
        ],
        const SizedBox(height: 12),
        if (preview != null && preview.warnings.isNotEmpty) ...<Widget>[
          _warningPanel(theme, preview.warnings),
          const SizedBox(height: 12),
        ],
        Expanded(child: _itemsPanel(theme, preview)),
      ],
    );
  }

  Widget _summaryPanel(ThemeData theme, TocAddPreview? preview) {
    if (preview == null) {
      return _Panel(
        title: '分析结果',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '还没有分析结果。选好 PDF 与策略后点「分析」，这里会显示页数、'
            '原有书签、文字层覆盖、目录页位置、条目数与页码映射。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    final String tocPages = preview.tocPages.isEmpty
        ? '未找到'
        : '${preview.tocPages.join(' / ')} 页';
    final String offset = preview.offset == null
        ? '—'
        : (preview.offset! >= 0
              ? '+${preview.offset!}'
              : preview.offset!.toString());
    return _Panel(
      title: '分析结果',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          _Stat('页数', preview.pageCount.toString()),
          _Stat(
            '原书签',
            preview.hasExistingOutline
                ? '${preview.existingOutlineCount} 条'
                : '无',
          ),
          _Stat(
            '带文字层',
            '${preview.pagesWithTextLayer} / ${preview.pageCount} 页',
          ),
          _Stat('目录页', tocPages),
          _Stat(
            '解析条目',
            '${preview.entryCount} 条（可定位 ${preview.entriesWithPage}）',
          ),
          _Stat('映射段数', '${preview.pageMapSegments} 段'),
          _Stat('页码偏移', offset),
          _Stat(
            '坐标来源',
            switch (preview.spansSource) {
              'ocr' => 'OCR',
              'provided' => 'OCR（流水线复用）',
              _ => '文字层',
            },
          ),
        ],
      ),
    );
  }

  Widget _warningPanel(ThemeData theme, List<String> warnings) {
    return _Panel(
      title: '警告 ${warnings.length} 条',
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 96),
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: warnings.length,
          separatorBuilder: (_, _) => const SizedBox(height: 4),
          itemBuilder: (BuildContext ctx, int i) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.warning_amber_rounded,
                size: 15,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  warnings[i],
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 目录页缩略图：让用户先看清"我们解析的到底是哪几页"。
  /// 每张都懒加载（进可视区才渲染），dpi 70 够看清版式。
  Widget _tocPagesPanel(ThemeData theme, TocAddPreview preview) {
    final List<int> pages = preview.tocPages;
    final String pdf = _pdfPath.trim();
    return _Panel(
      title: '目录页预览 · ${pages.length} 页（解析的就是这几页，点击放大）',
      child: SizedBox(
        height: 192,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: pages.length,
          separatorBuilder: (BuildContext _, int _) => const SizedBox(width: 10),
          itemBuilder: (BuildContext ctx, int i) {
            final int pageNo = pages[i]; // 1 基页号
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                PdfThumbnail(
                  pdfPath: pdf,
                  pageIndex: pageNo - 1,
                  cache: _thumbs,
                  dpi: 70,
                  width: 120,
                  height: 156,
                  render: widget.thumbRender,
                  tooltip: '目录页 p$pageNo · 点击放大',
                  onTap: () => _previewPage(
                    pdfPath: pdf,
                    pageIndex: pageNo - 1,
                    title: '目录页 p$pageNo',
                    subtitle: '第 $pageNo 页 · 分析时解析的就是这一页',
                  ),
                ),
                const SizedBox(height: 4),
                Text('p$pageNo', style: theme.textTheme.bodySmall),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 写入后抽查输出文件：目录页 + 前几个书签目标页，看路径换成了输出文件。
  Widget _outputPreviewPanel(ThemeData theme, TocAddResult result) {
    final List<PdfPreviewTarget> targets = _outputTargets(_preview);
    return _Panel(
      title: '写入后预览 · 输出文件（抽查目录页与书签目标页）',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Tooltip(
            message: result.outputPath,
            child: Text(
              result.outputPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              FilledButton.tonalIcon(
                onPressed: targets.isEmpty
                    ? null
                    : () => _previewOutput(result),
                icon: const Icon(Icons.preview_outlined, size: 18),
                label: const Text('预览输出'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _openWithSystem(result.outputPath),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('用系统默认程序打开'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _itemsPanel(ThemeData theme, TocAddPreview? preview) {
    final List<TocPreviewItem> items =
        preview?.items ?? const <TocPreviewItem>[];
    return _Panel(
      title: '条目预览${items.isEmpty ? '' : ' · ${items.length} 条'}',
      padded: false,
      fill: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 48,
                  child: Text('层级', style: theme.textTheme.labelSmall),
                ),
                const SizedBox(width: 62),
                Expanded(
                  child: Text('标题', style: theme.textTheme.labelSmall),
                ),
                SizedBox(
                  width: 88,
                  child: Text(
                    '目标页',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      '没有条目可预览',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: items.length,
                    // 行高 84 = 缩略图 72 + 上下留白：缩略图放大到能被看清，
                    // 又不至于把一屏能看的条目数砍掉一半。
                    itemExtent: 84,
                    itemBuilder: (BuildContext ctx, int i) {
                      final TocPreviewItem it = items[i];
                      final double indent = (it.level - 1) * 14.0;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 48,
                              child: Text(
                                'L${it.level}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 62,
                              child: it.pageIndex == null
                                  ? const SizedBox.shrink()
                                  : PdfThumbnail(
                                      pdfPath: _pdfPath.trim(),
                                      pageIndex: it.pageIndex!,
                                      cache: _thumbs,
                                      dpi: 60,
                                      width: 56,
                                      height: 72,
                                      render: widget.thumbRender,
                                      tooltip:
                                          '第 ${it.pageIndex! + 1} 页 · 点击放大',
                                      onTap: () => _previewPage(
                                        pdfPath: _pdfPath,
                                        pageIndex: it.pageIndex!,
                                        title: it.title,
                                        subtitle:
                                            '条目目标页 · 第 ${it.pageIndex! + 1} 页',
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: indent.clamp(0, 84),
                                ),
                                child: Text(
                                  it.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 88,
                              child: Text(
                                it.pageIndex == null
                                    ? '—'
                                    : '第 ${it.pageIndex! + 1} 页',
                                textAlign: TextAlign.right,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  /// 多阶段进度：阶段名 + 阶段内页级进度 + 已用时间。
  ///
  /// 一键处理是 30 分钟级的任务（465 页 × 约 4 秒/页），只给一个转圈是不够的：
  /// 用户必须能看出「现在在哪一阶段、这一阶段走到第几页」。
  Widget _progressPanel(ThemeData theme) {
    final double? progress = _stageProgress;
    return _Panel(
      title: '处理进度',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                _stageName.isEmpty ? '准备' : _stageName,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              if (progress != null)
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              const Spacer(),
              Text(
                '已用 ${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: progress, minHeight: 8),
          ),
          const SizedBox(height: 6),
          Text(
            _stageLine.isEmpty ? '等待开始 …' : _stageLine,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              if (_busy)
                OutlinedButton.icon(
                  onPressed: _cancelRequested ? null : _cancelRun,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(_cancelRequested ? '正在取消 …' : '取消处理'),
                ),
              if (_busy) const SizedBox(width: 8),
              if (!_busy && _journalPages > 0)
                FilledButton.tonalIcon(
                  onPressed: _runOcrOnly,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text('继续上次（复用 $_journalPages 页）'),
                ),
              if (!_busy && _journalPages > 0) const SizedBox(width: 8),
              if (_journalPages > 0)
                Expanded(
                  child: Text(
                    '断点日志：$_journalPages 页已落盘，不会重跑',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ),
              if (_journalPages == 0 && _busy) const Spacer(),
            ],
          ),
        ],
      ),
    );
  }

  /// 快通道结果面板。
  ///
  /// **必须显著提示不确定性**：singlePageOffset 意味着页码是拿一页读数推的恒定
  /// 偏移，偏移分段的书（前言/正文/附录各一套页码）会跳到错页。所以这里不写
  /// 「完成」，而写「快速结果（页码未校验全书）」，并把偏移是怎么算出来的摊开。
  Widget _quickPanel(ThemeData theme, QuickBookmarkResult result) {
    final bool trusted = result.pageMapConfidence == PageMapConfidence.multiPageVerified;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: trusted
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.55)
            : theme.colorScheme.tertiaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (trusted ? theme.colorScheme.primary : theme.colorScheme.tertiary)
              .withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                trusted ? Icons.check_circle_outline : Icons.bolt_rounded,
                size: 18,
                color: trusted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.tertiary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  trusted ? '快速结果完成（编号与全书一致）' : '快速结果（页码未校验全书）',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '总耗时 ${(result.elapsedMs / 1000).toStringAsFixed(1)} s',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: (trusted
                        ? theme.colorScheme.primary
                        : theme.colorScheme.tertiary)
                    .withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      trusted ? Icons.verified_outlined : Icons.warning_amber_rounded,
                      size: 16,
                      color: trusted
                          ? theme.colorScheme.primary
                          : theme.colorScheme.tertiary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        trusted
                            ? '页码映射：${result.pageMapConfidence.wire}（${result.pageMapConfidence.chinese}）'
                            : '页码映射基于目录页自身页码推算，未用全书校验',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      result.pageMapConfidence.wire,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '偏移 ${result.offset == null ? '未算出' : (result.offset! >= 0 ? '+' : '') + result.offset!.toString()}'
                  ' · 依据：${result.offsetEvidence}',
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
                const SizedBox(height: 4),
                Text(
                  trusted
                      ? '全书页脚页码参与建表，分段偏移（前言/正文/附录各自起页）也能算对。'
                      : '偏移是拿一页读数推的恒定值：如果这本书前言/正文/附录各用一套页码，'
                          '或者中途有缺页/插页，部分条目会跳到错页。建议先抽 2–3 章点开看看，'
                          '确认无误再用；不满意就点「完整处理」重跑（可搜索文字层也一并产出）。',
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _Stat('页数', '${result.pageCount}'),
              _Stat(
                '扫描质量',
                '${result.scanQuality.chinese} · dpi ${result.scanDpi.toStringAsFixed(0)}',
              ),
              _Stat('扫描页', '${result.pagesScanned} 页'),
              _Stat('目录页', result.tocPages.isEmpty ? '未找到' : result.tocPages.join(' / ')),
              _Stat('条目', '${result.entryCount}（${result.entriesWithPage} 可定位）'),
              _Stat('书签', '${result.bookmarksWritten} 条'),
              _Stat('内链', '${result.linksWritten} 条'),
              _Stat(
                '文字层',
                result.textLayerExisted
                    ? '输入已有（无需补）'
                    : '无（${result.textLayerCharsSampled.fold<int>(0, (int a, int b) => a + b)} 字符抽查）',
              ),
              _Stat('页码印证', '${result.offsetCorroboratedPages} 页'),
            ],
          ),
          if (result.scanQuality == QuickScanQuality.fastest) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '本次用的是「更快」档（dpi ${result.scanDpi.toStringAsFixed(0)}）：'
              '个别标题可能识别有误。标题写进 PDF 就固化，介意的话用「标题更准」重跑。',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: theme.colorScheme.tertiary,
              ),
            ),
          ],
          if (result.stageMs.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '阶段耗时：${<String>[
                if (result.stageMs['ocr'] != null)
                  '定位目录页 ${(result.stageMs['ocr']! / 1000).toStringAsFixed(1)}s',
                if (result.stageMs['bookmarks'] != null)
                  '写书签 ${(result.stageMs['bookmarks']! / 1000).toStringAsFixed(1)}s',
              ].join(' · ')}',
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
          const SizedBox(height: 8),
          Tooltip(
            message: result.outputPath,
            child: Row(
              children: <Widget>[
                const Icon(Icons.description_outlined, size: 15),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '输出：${result.outputPath}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => _openFolder(result.outputPath),
                icon: const Icon(Icons.folder_rounded, size: 18),
                label: const Text('打开所在文件夹'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _openWithSystem(result.outputPath),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('用系统默认程序打开'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 流水线结果：一次处理的全部数字（含各阶段耗时与文字层回读抽查）。
  Widget _pipelinePanel(ThemeData theme, FullPipelineResult result) {
    final String stages = <String>[
      if (result.stageMs['ocr'] != null)
        'OCR ${(result.stageMs['ocr']! / 1000).toStringAsFixed(1)}s',
      if (result.stageMs['inject'] != null)
        '注入 ${(result.stageMs['inject']! / 1000).toStringAsFixed(1)}s',
      if (result.stageMs['bookmarks'] != null)
        '书签 ${(result.stageMs['bookmarks']! / 1000).toStringAsFixed(1)}s',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.check_circle_outline,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                '一键处理完成',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '总耗时 ${(result.elapsedMs / 1000).toStringAsFixed(1)} s',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _Stat('页数', '${result.pageCount}'),
              _Stat(
                'OCR 页数',
                result.pagesOcr == 0 ? '跳过（有文字层）' : '${result.pagesOcr} 页',
              ),
              _Stat('注入文字层', '${result.pagesStamped} 页'),
              _Stat('书签', '${result.bookmarksWritten} 条'),
              _Stat('内链', '${result.linksWritten} 条'),
              _Stat(
                '目录页自书签',
                result.selfBookmarkAdded ? '已加' : '已有/未加',
              ),
              _Stat(
                '文字层抽查',
                result.textLayerCharsSampled.isEmpty
                    ? '—'
                    : '${result.textLayerCharsSampled.join('/')} 字符',
              ),
              _Stat('目录页', result.tocPages.isEmpty ? '未找到' : result.tocPages.join(' / ')),
            ],
          ),
          if (stages.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '阶段耗时：$stages',
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
          const SizedBox(height: 8),
          Tooltip(
            message: result.outputPath,
            child: Row(
              children: <Widget>[
                const Icon(Icons.description_outlined, size: 15),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '输出：${result.outputPath}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => _openFolder(result.outputPath),
                icon: const Icon(Icons.folder_rounded, size: 18),
                label: const Text('打开所在文件夹'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _openWithSystem(result.outputPath),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('用系统默认程序打开'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultBanner(ThemeData theme, TocAddResult result) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                result.noChange
                    ? Icons.info_outline
                    : Icons.check_circle_outline,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                result.noChange ? '完成（按策略未改动原文件）' : '写入完成',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '耗时 ${(result.elapsedMs / 1000).toStringAsFixed(1)} s',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _Stat('书签', '${result.bookmarksWritten} 条'),
              _Stat('内链', '${result.linksWritten} 条'),
              _Stat('映射段', '${result.pageMapSegments} 段'),
              if (result.linksSkippedAsDuplicate > 0)
                _Stat(
                  '去重跳过',
                  '${result.linksSkippedAsDuplicate} 条',
                ),
            ],
          ),
          const SizedBox(height: 8),
          Tooltip(
            message: result.outputPath,
            child: Row(
              children: <Widget>[
                const Icon(Icons.description_outlined, size: 15),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '输出：${result.outputPath}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBar(ThemeData theme) {
    final String elapsed = (_clock.elapsedMilliseconds / 1000).toStringAsFixed(
      1,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
      child: Row(
        children: <Widget>[
          if (_busy)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              Icons.circle,
              size: 8,
              color: theme.colorScheme.outlineVariant,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _status,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (_busy)
            Text(
              '已用 $elapsed s',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// 带标题的白卡片，界面里所有分区都用它，保证间距一致。
///
/// [fill] 用于占满剩余高度的分区（条目列表）：此时卡片本身是 fixed 高度，
/// body 用 Expanded 吃掉标题之外的空间。放进 ListView 的卡片必须保持
/// fill=false，否则高度无界会直接抛 RenderFlex 异常。
class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.child,
    this.padded = true,
    this.fill = false,
  });

  final String title;
  final Widget child;
  final bool padded;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    Widget body = padded
        ? Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: child,
          )
        : child;
    if (fill) {
      body = Expanded(child: body);
    }
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          body,
        ],
      ),
    );
  }
}

/// 一个小数字块：标签在上、值在下。摘要与结果都用它，读数一眼可比。
class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 104, maxWidth: 176),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 10.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
