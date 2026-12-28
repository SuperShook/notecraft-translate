// 批量跑：队列语义 + 状态归类 + 总表文本，全是纯逻辑（不碰界面、不碰 pdfium）。
//
// 为什么抽出来：owner 的要求里最容易错的不是 OCR，而是"队列"——顺序、
// 两本之间生效的取消、失败归类、总表汇总。这些必须能在 flutter test 里
// 用假 runner 验证，而不是靠真跑 12 本书。
/// 批量只有一种模式：仅 OCR（写隐形文字层）。
///
/// 原来的三档（OCR+目录书签 / 仅 OCR / 仅加目录书签）已经砍成一档：**加目录书签
/// 必须逐本指定目录页与页码差值**，批量里没人给这个输入，硬跑只能出 0 条书签或
/// 错页书签。保留枚举而不是删掉类型，是为了让队列/总表/日志的「这条是什么活」
/// 仍然有名字可写，也让 wire 值 'ocr' 不变（老日志还能认）。
enum BatchMode {
  /// 仅 OCR（写隐形文字层），不写书签。
  ocrOnly,
}

extension BatchModeText on BatchMode {
  String get label => switch (this) {
    BatchMode.ocrOnly => '仅 OCR（写隐形文字层）',
  };

  /// 环境变量 / 日志里的 ASCII 值。
  String get wire => switch (this) {
    BatchMode.ocrOnly => 'ocr',
  };
}

/// TOC_APP_BATCH_MODE 的解析：只认「仅 OCR」。
///
/// 老的 'both' / 'bookmarks' 一律返回 null —— 调用方按 null 处理（跑仅 OCR 并在
/// 日志里说明被忽略），而不是悄悄跑成别的活。
BatchMode? batchModeFromWire(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'ocr':
    case 'textlayer':
      return BatchMode.ocrOnly;
  }
  return null;
}

/// 一本的结局。顺序固定，界面按这个顺序分组。
enum BatchStatus {
  success,
  noTocPage,
  noPageNumbers,
  failed,
  cancelled,
}

extension BatchStatusText on BatchStatus {
  /// 总表里那四个字（失败要带原因，见 [BatchItemResult.statusLabel]）。
  String get label => switch (this) {
    BatchStatus.success => '成功',
    BatchStatus.noTocPage => '没有目录页（需手动指定）',
    BatchStatus.noPageNumbers => '页码没算出（只有标题）',
    BatchStatus.failed => '失败',
    BatchStatus.cancelled => '取消',
  };
}

/// 「有没有写文字层」这一列。产品上必须区分"这次写的"和"本来就有"：
/// 用户问的是"我的扫描件现在能不能选中文字"，两者都算能，但证据不同。
enum BatchTextLayer { written, existing, none, unknown }

extension BatchTextLayerText on BatchTextLayer {
  String get label => switch (this) {
    BatchTextLayer.written => '写入',
    BatchTextLayer.existing => '原有',
    BatchTextLayer.none => '无',
    BatchTextLayer.unknown => '—',
  };
}

/// 一台机器上一本书跑完的全部事实（总表的一行）。
class BatchItemResult {
  const BatchItemResult({
    required this.inputPath,
    required this.status,
    this.outputPath = '',
    this.bookmarkCount = 0,
    this.textLayer = BatchTextLayer.unknown,
    this.elapsedMs = 0,
    this.note = '',
  });

  final String inputPath;
  final BatchStatus status;
  final String outputPath;
  final int bookmarkCount;
  final BatchTextLayer textLayer;
  final int elapsedMs;

  /// 备注：失败原因、备份名、"已取消（未开始）"之类。
  final String note;

  bool get wrote => outputPath.isNotEmpty;

  /// 只取文件名：总表一行给不下全路径，全路径放备注/Tooltip 里。
  String get fileName {
    final String p = inputPath;
    final int cut = p.lastIndexOf('/') > p.lastIndexOf('\\')
        ? p.lastIndexOf('/')
        : p.lastIndexOf('\\');
    return cut >= 0 ? p.substring(cut + 1) : p;
  }

  String get statusLabel => status == BatchStatus.failed && note.isNotEmpty
      ? '${status.label}（$note）'
      : status.label;
}

/// 队列里的一本"正在跑"。
class BatchProgress {
  const BatchProgress({
    required this.index,
    required this.total,
    required this.inputPath,
    required this.elapsedMs,
  });

  /// 1 基：界面显示"第 3/12 本"。
  final int index;
  final int total;
  final String inputPath;
  final int elapsedMs;

  String get fileName => BatchItemResult(
    inputPath: inputPath,
    status: BatchStatus.success,
  ).fileName;

  /// 一行进度：第 3/12 本：xxx.pdf（已用 4 分 12 秒）
  String get line =>
      '第 $index/$total 本：$fileName（已用 ${formatDuration(elapsedMs)}）';
}

/// 一本的执行体。产品路径 = batch_runner.dart（真流水线）；测试里换成假实现。
typedef BatchRunner =
    Future<BatchItemResult> Function(String inputPath, BatchMode mode);

/// 队列结果（总表的原材料）。
class BatchQueueResult {
  const BatchQueueResult({
    required this.mode,
    required this.items,
    required this.cancelled,
    required this.elapsedMs,
  });

  final BatchMode mode;
  final List<BatchItemResult> items;

  /// 用户按过取消（可能在最后一本之后，也可能一本都没跑）。
  final bool cancelled;
  final int elapsedMs;

  int count(BatchStatus status) =>
      items.where((BatchItemResult i) => i.status == status).length;

  int get total => items.length;
  int get succeeded => count(BatchStatus.success);

  /// 这些书要用户自己指目录页。
  List<BatchItemResult> get needsManualToc =>
      items.where((BatchItemResult i) => i.status == BatchStatus.noTocPage).toList();

  /// 总表文本：等宽对齐、可直接复制、可另存 .txt。
  String reportText() {
    final StringBuffer out = StringBuffer();
    out.writeln('批量处理总表（模式：${mode.label}）');
    out.writeln(
      '合计 $total 本：成功 $succeeded、'
      '没有目录页（需手动指定） ${count(BatchStatus.noTocPage)}、'
      '页码没算出（只有标题） ${count(BatchStatus.noPageNumbers)}、'
      '失败 ${count(BatchStatus.failed)}、'
      '取消 ${count(BatchStatus.cancelled)}',
    );
    out.writeln('耗时合计 ${formatDuration(elapsedMs)}');
    if (cancelled) {
      out.writeln('（中途取消：当前那本跑完才停，已完成的书保留）');
    }
    out.writeln();
    const List<String> head = <String>[
      '序号',
      '文件名',
      '状态',
      '书签',
      '文字层',
      '耗时',
      '备注',
    ];
    final List<List<String>> rows = <List<String>>[
      head,
      for (int i = 0; i < items.length; i++)
        <String>[
          '${i + 1}',
          items[i].fileName,
          items[i].statusLabel,
          '${items[i].bookmarkCount}',
          items[i].textLayer.label,
          formatDuration(items[i].elapsedMs),
          items[i].note,
        ],
    ];
    final List<int> widths = <int>[
      for (int c = 0; c < head.length; c++)
        rows.map((List<String> r) => displayWidth(r[c])).reduce(_maxInt),
    ];
    for (final List<String> row in rows) {
      final List<String> cells = <String>[
        for (int c = 0; c < row.length; c++)
          c == row.length - 1 ? row[c] : padRightDisplay(row[c], widths[c]),
      ];
      out.writeln(cells.join('  ').trimRight());
    }
    final List<BatchItemResult> manual = needsManualToc;
    if (manual.isNotEmpty) {
      out.writeln();
      out.writeln('需要手动指定目录页（在单本界面选「选目录页并加书签」重跑）：');
      for (final BatchItemResult item in manual) {
        out.writeln('  - ${item.fileName}（${item.inputPath}）');
      }
    }
    final List<BatchItemResult> failed =
        items.where((BatchItemResult i) => i.status == BatchStatus.failed).toList();
    if (failed.isNotEmpty) {
      out.writeln();
      out.writeln('失败原因：');
      for (final BatchItemResult item in failed) {
        out.writeln('  - ${item.fileName}：${item.note}');
      }
    }
    return out.toString();
  }
}

int _maxInt(int a, int b) => a >= b ? a : b;

/// 跑一批。**串行**：owner 要的是"后台跑完再报告"，不是并发挤爆内存。
///
/// 取消语义（唯一一处 cancel）：每本书**开始之前**检查一次 [shouldCancel]，
/// 一旦为真，剩下的书全部记为"取消"并立刻收尾——正在跑的那本不受影响
/// （它自己跑完，结果保留）。队列不抛异常：runner 抛什么都归到某本书的
/// [BatchStatus.failed] 上，一本坏书不该中断整批。
Future<BatchQueueResult> runBatchQueue({
  required List<String> inputs,
  required BatchMode mode,
  required BatchRunner runner,
  bool Function()? shouldCancel,
  void Function(BatchProgress progress)? onProgress,
}) async {
  final Stopwatch clock = Stopwatch()..start();
  final List<BatchItemResult> items = <BatchItemResult>[];
  var cancelled = false;
  for (int i = 0; i < inputs.length; i++) {
    if (shouldCancel != null && shouldCancel()) {
      cancelled = true;
      for (int j = i; j < inputs.length; j++) {
        items.add(
          BatchItemResult(
            inputPath: inputs[j],
            status: BatchStatus.cancelled,
            note: '已取消（未开始）',
          ),
        );
      }
      break;
    }
    onProgress?.call(
      BatchProgress(
        index: i + 1,
        total: inputs.length,
        inputPath: inputs[i],
        elapsedMs: clock.elapsedMilliseconds,
      ),
    );
    final Stopwatch one = Stopwatch()..start();
    BatchItemResult result;
    try {
      result = await runner(inputs[i], mode);
    } on Object catch (e) {
      result = BatchItemResult(
        inputPath: inputs[i],
        status: classifyBatchFailure('$e'),
        note: '$e',
        elapsedMs: one.elapsedMilliseconds,
      );
    }
    items.add(
      result.elapsedMs > 0
          ? result
          : BatchItemResult(
              inputPath: result.inputPath,
              status: result.status,
              outputPath: result.outputPath,
              bookmarkCount: result.bookmarkCount,
              textLayer: result.textLayer,
              elapsedMs: one.elapsedMilliseconds,
              note: result.note,
            ),
    );
  }
  clock.stop();
  if (inputs.isEmpty) {
    cancelled = cancelled || (shouldCancel?.call() ?? false);
  }
  return BatchQueueResult(
    mode: mode,
    items: items,
    cancelled: cancelled,
    elapsedMs: clock.elapsedMilliseconds,
  );
}

/// 失败原因 -> 状态。顺序有意义：先判"没有目录页"，再判"页码没算出"。
///
/// 这两句话来自流水线已有的异常文案（见 toc_add.dart 的预筛失败、快通道的
/// StateError）：**如实转述，不放宽阈值重试**。低分辨率扫描件在批量里就是
/// 拿不到目录页，硬凑出来的书签比没有更糟。
BatchStatus classifyBatchFailure(String message) {
  final String m = message;
  if (m.contains('没有目录页') ||
      m.contains('没有目录') ||
      m.contains('未找到目录') ||
      m.contains('手动指定目录页') ||
      m.contains('TocPrescanEmpty')) {
    return BatchStatus.noTocPage;
  }
  if (m.contains('页码') || m.contains('只有标题') || m.contains('偏移')) {
    return BatchStatus.noPageNumbers;
  }
  return BatchStatus.failed;
}

/// 成功 -> 状态。"跑完了但一条书签都没写出来"不算成功：那是只有标题的情况。
BatchStatus classifyBatchSuccess({
  required BatchMode mode,
  required int bookmarkCount,
}) {
  // 批量只剩「仅 OCR」：OCR 跑完就是成功，不看书签数（它本来就不写书签）。
  return BatchStatus.success;
}

/// 4 分 12 秒 / 12.3 秒 / 0.4 秒。
String formatDuration(int ms) {
  if (ms < 0) {
    return '0.0 秒';
  }
  final int seconds = ms ~/ 1000;
  if (seconds < 60) {
    return '${(ms / 1000).toStringAsFixed(1)} 秒';
  }
  final int minutes = seconds ~/ 60;
  final int rest = seconds % 60;
  if (minutes < 60) {
    return '$minutes 分 $rest 秒';
  }
  final int hours = minutes ~/ 60;
  return '$hours 小时 ${minutes % 60} 分 $rest 秒';
}

/// 显示宽度：CJK / 全角标点按 2 格算，不然总表的列永远对不齐。
int displayWidth(String s) {
  var width = 0;
  for (final int rune in s.runes) {
    width += _isWide(rune) ? 2 : 1;
  }
  return width;
}

bool _isWide(int rune) {
  if (rune < 0x1100) {
    return false;
  }
  return (rune >= 0x1100 && rune <= 0x115F) ||
      (rune >= 0x2E80 && rune <= 0xA4CF) ||
      (rune >= 0xAC00 && rune <= 0xD7A3) ||
      (rune >= 0xF900 && rune <= 0xFAFF) ||
      (rune >= 0xFE30 && rune <= 0xFE6F) ||
      (rune >= 0xFF00 && rune <= 0xFF60) ||
      (rune >= 0xFFE0 && rune <= 0xFFE6) ||
      (rune >= 0x1F300 && rune <= 0x1F64F) ||
      (rune >= 0x20000 && rune <= 0x3FFFD);
}

String padRightDisplay(String s, int width) {
  final int w = displayWidth(s);
  return w >= width ? s : s + ' ' * (width - w);
}
