// 一键流水线：原始扫描 PDF -> 一个输出 PDF，同时带「可搜索文字层」+「层级书签」+「目录页内链」。
//
// 为什么要有这一层：注入文字层（pdf/inject.dart）和写书签（toc/toc_add.dart）
// 是两套 API，各自都要求调用方自己准备 spans。串错顺序的代价很实在：
//   * 先写书签再注入 -> 注入那步会把整份 PDF 重存一遍（FPDF_SaveAsCopy 整份
//     重写），刚写进去的书签/内链在重存里必须被 pdfium 正确带过去，多一层风险；
//   * 注入前后各 OCR 一次 -> 465 页的书等于跑两遍 31 分钟。
// 所以顺序固定为 OCR -> 注入 -> 解析/写书签，且 OCR 只做一次：同一份 spans
// 既拿去注入隐形文字，也拿去解析目录（注入不改页面几何，坐标口径通用）。
//
// 断电/中断安全：**输入文件全程只读**（只读打开 + copySync 拷副本，从不写回），
// 所以用户在别的程序里开着这本书也能同时跑；大块中间产物（spans json / 注入后的
// PDF / 落盘前的成品）落在**系统临时目录**下这次运行独占的子目录里（RunScratch），
// 只有最后一步发布（publishOutputFile）才产出正式输出。任何一步抛异常都会在
// finally 里删掉那个中间目录——用户不会看到半成品，也不会丢掉原书。
//
// 为什么不把中间文件放在输出旁边：输出默认就在用户的书目录里（`E:\书\…`），
// 那儿有杀毒软件、同步盘（OneDrive/坚果云）和上一个进程留下的句柄。中间文件
// 落在那儿既脏又会偶发 errno=5/32（实测同一个文件名 1 秒后再写就成功 = 瞬时
// 冲突，不是权限），而且报错一直到不了用户手上（见下面的预检）。
//
// 断点续跑（A）：OCR 阶段边做边按页 append 到 **输出旁边的** <output>.toc-resume.jsonl
// （一行一页 {"page":i,"spans":[...]}）。它必须跨进程重启还活着（「继续上次」），
// 系统临时目录会被清理，所以它不进 RunScratch。崩溃/取消/关机后再点开始，同名
// 日志里的页直接复用，只补缺的页；整份输出落定后才删日志。
//
// 两阶段交付（B）：runQuickBookmarkPipeline 只对前若干页做低 dpi OCR 找目录页，
// 用目录页/最早正文页的页脚页码推一个恒定偏移，先把「书签 + 内链」的可用 PDF
// 交出去（分钟级），文字层留给用户满意后再补（复用同一份输出，书签不动）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../pdf/disk_space_ffi.dart';
import '../pdf/inject.dart';
import '../pdf/text_spans.dart';
import 'toc.dart';
import 'toc_add.dart';

/// 本机**逻辑处理器**数（现在只用于界面显示与提示文字）。
///
/// 优先读 `NUMBER_OF_PROCESSORS`，拿不到回退 4。
/// 曾经把它直接当 ONNX Runtime 的 intra-op 线程数：逻辑核数硬塞反而更慢
/// （同批页 34.1 s → 39.5 s），超线程对卷积推理没有收益。现在默认交给 ORT
/// 按物理核决定，用户可在界面下拉覆盖（`TOC_APP_THREADS` 只给自动化取证用）。
int detectCpuCores() {
  try {
    // dart:io 没有直接暴露核心数的 API，但 Windows 上可以用环境变量
    final env = Platform.environment['NUMBER_OF_PROCESSORS'];
    if (env != null) {
      final v = int.tryParse(env.trim());
      if (v != null && v > 0) return v;
    }
  } catch (_) {}
  // 回退：至少给 4 线程（i5-12400F 有 6 核 12 线程，回退 4 是安全的下限）
  return 4;
}

// ------------------------------------------ IO 安全：瞬时重试 / 错误翻译 / 预检
//
// 这三件事解决同一个用户可见的故障：写输出目录的那一刻偶发 errno=5（拒绝访问）
// 或 errno=32（共享冲突）—— 书目录被杀毒软件、同步盘、上一进程的残留句柄盯着
// 就会这样，实测同一个文件名 1 秒后再写就成功（瞬时冲突，不是权限）。真正要命
// 的不是这个错，而是**报错太晚**：快通道 80 秒、全书 34 分钟跑完，到最后一步
// 才发现写不进去，用户还得对着一个 errno 猜。

/// 瞬时 IO 错误码：5=拒绝访问（杀毒软件正拿着 / 残留句柄）、32=共享冲突、
/// 33=锁冲突。这三个重试一两次通常就过去了；真 ACL 权限问题重试也过不去，
/// 所以只重试这几种，别的立刻上抛。
const Set<int> kTransientIoErrnos = <int>{5, 32, 33};

/// 写满磁盘的错误码：28=ENOSPC、112=ERROR_DISK_FULL（Windows）。
const Set<int> kDiskFullErrnos = <int>{28, 112};

/// 默认重试节奏：3 次重试，间隔 200/400/800ms。杀毒扫描通常 1 秒内结束；再等
/// 下去就是在等一个真权限问题——早报错比让用户干等强。
const List<int> kIoRetryDelaysMs = <int>[200, 400, 800];

/// 从任意异常里取 errno；拿不到返回 null。
int? ioErrnoOf(Object error) {
  if (error is FileSystemException) {
    return error.osError?.errorCode;
  }
  if (error is OSError) {
    return error.errorCode;
  }
  if (error is OutputPreflightException) {
    return error.errno;
  }
  return null;
}

String _sizeText(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1) + ' GB';
  }
  return math.max(1, (bytes / (1024 * 1024)).round()).toString() + ' MB';
}

/// 把 IO 异常翻译成用户能照做的一句话。
///
/// 原始异常不吞：调用方把它放进 cause（\`cause.osError.errorCode\` 就是 errno），
/// 日志里照记，界面可展开看。
String translateIoError(Object error, {String? path, int? needBytes}) {
  if (error is OutputPreflightException) {
    return error.friendlyMessage;
  }
  final int? errno = ioErrnoOf(error);
  final String where = (path == null || path.isEmpty) ? '' : '\n位置：' + path;
  if (errno != null && kDiskFullErrnos.contains(errno)) {
    return '磁盘空间不足' +
        (needBytes == null ? '' : '（需要约 ' + _sizeText(needBytes) + '）') +
        '。请清理磁盘或点「更改…」换一个保存位置。' +
        where;
  }
  if (errno == 5) {
    return '目标文件夹无法写入（可能被杀毒软件占用或被其他程序锁定）。'
        '请稍后重试，或点「更改…」换一个保存位置。' + where;
  }
  if (errno == 32 || errno == 33) {
    return '文件正被其他程序使用。请关闭正在打开该文件的程序后重试。' + where;
  }
  if (errno == 2 || errno == 3) {
    return '目标文件夹不存在，请重新选择。' + where;
  }
  if (errno == 13) {
    return '没有权限写入这个位置。请点「更改…」换一个保存位置。' + where;
  }
  if (errno == 1 || errno == 123) {
    return '保存路径不合法（文件名里有不允许的字符，或路径太长）。'
        '请点「更改…」另选一个位置。' + where;
  }
  return '读写文件失败：' + error.toString() + where;
}

/// 给用户看的一句话（中文、可照做）。界面显示它，不显示 errno。
String describeFailure(Object error, {String? path, int? needBytes}) {
  if (error is OutputPreflightException) {
    return error.friendlyMessage;
  }
  if (error is FileSystemException || error is OSError) {
    return translateIoError(error, path: path, needBytes: needBytes);
  }
  if (error is ArgumentError) {
    return error.message.toString();
  }
  if (error is StateError) {
    return error.message;
  }
  return error.toString();
}

bool _isTransient(Object error) {
  final int? errno = ioErrnoOf(error);
  return errno != null && kTransientIoErrnos.contains(errno);
}

/// 同步版瞬时重试：给无法 await 的调用点用（[SpansJournal.ensureOpen]）。
/// [wait] 是测试注入点（默认真的 sleep）。
T withIoRetrySync<T>(
  T Function() action, {
  List<int> delaysMs = kIoRetryDelaysMs,
  void Function(int attempt, int errno)? onRetry,
  void Function(int ms)? wait,
}) {
  for (var attempt = 0; ; attempt++) {
    try {
      return action();
    } on FileSystemException catch (e) {
      final int? errno = e.osError?.errorCode;
      if (!_isTransient(e) || attempt >= delaysMs.length) {
        rethrow;
      }
      onRetry?.call(attempt + 1, errno!);
      final void Function(int) sleeper =
          wait ?? (int ms) => sleep(Duration(milliseconds: ms));
      sleeper(delaysMs[attempt]);
    }
  }
}

/// 异步版瞬时重试（重试间隔不阻塞 UI 线程）。流水线里的文件操作都走它。
Future<T> withIoRetry<T>(
  T Function() action, {
  List<int> delaysMs = kIoRetryDelaysMs,
  void Function(int attempt, int errno)? onRetry,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return action();
    } on FileSystemException catch (e) {
      final int? errno = e.osError?.errorCode;
      if (!_isTransient(e) || attempt >= delaysMs.length) {
        rethrow;
      }
      onRetry?.call(attempt + 1, errno!);
      await Future<void>.delayed(Duration(milliseconds: delaysMs[attempt]));
    }
  }
}

String _joinPath(String dir, String name) {
  final String sep = Platform.pathSeparator;
  return dir.endsWith(sep) ? dir + name : dir + sep + name;
}

/// 输出文件名（去扩展名）：只用来给系统临时目录里的子目录起个认得出的名字。
String _fileStem(String path) {
  final String name = path.split(RegExp(r'[\\/]')).last;
  final int dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// 一次运行独占的中间目录：\`<系统临时目录>/ocr_pdf_toc/<runId>/\`。
///
/// 大块中间产物全在这里，用户的目录里只该出现最终 PDF 和断点日志。运行结束
/// （成功 / 失败 / 取消）一律整个删掉；顺手清掉 3 天前崩溃留下的目录，不然每
/// 崩一次就在系统盘留几百 MB。
class RunScratch {
  RunScratch._(this.dir);

  /// 本次运行的中间目录。
  final Directory dir;

  /// %TEMP% 下的总目录名。
  static const String rootName = 'ocr_pdf_toc';

  /// 多久之前的残留目录算「崩溃遗留」。
  static const Duration staleAfter = Duration(days: 3);

  static int _seq = 0;

  /// 建一个独占目录。[tag] 只影响目录名（便于人眼在 %TEMP% 里认出是哪次运行）。
  ///
  /// [fallbackDir] 是「系统临时目录建不出来」时的退路（调用方传输出目录）：有它
  /// 就退回**输出目录里的隐藏子目录**继续干活，并在进度里说出来 —— 企业机器上
  /// %TEMP% 被策略锁死并不罕见，为此整条流水线跑不了才是更糟的结果。
  /// 传 null 则直接上抛（测试/严格模式）。
  static RunScratch create({String tag = 'run', String? fallbackDir}) {
    final String stamp = DateTime.now().millisecondsSinceEpoch.toString() +
        '-' +
        pid.toString() +
        '-' +
        (++_seq).toString();
    final String name = stamp + '-' + _safeTag(tag);
    final Directory root =
        Directory(_joinPath(Directory.systemTemp.path, rootName));
    FileSystemException? failure;
    try {
      root.createSync(recursive: true);
      final Directory dir = Directory(_joinPath(root.path, name))
        ..createSync(recursive: true);
      _sweepStale(root, keep: dir.path);
      return RunScratch._(dir);
    } on FileSystemException catch (e) {
      failure = e;
    }
    if (fallbackDir == null || fallbackDir.isEmpty) {
      throw failure;
    }
    // 注意：退路目录**不做** _sweepStale —— 那是在用户的书目录里扫，绝不能删
    // 别人的文件。
    final Directory fb =
        Directory(_joinPath(fallbackDir, '.ocrpdf-work-' + name))
          ..createSync(recursive: true);
    return RunScratch._(fb);
  }

  /// 目录内的文件路径。
  String file(String name) => _joinPath(dir.path, name);

  /// 删掉整个目录。删不掉不影响结果（系统会清 %TEMP%，[create] 也会扫残留）。
  void dispose() {
    try {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // 忽略。
    }
  }

  static String _safeTag(String tag) {
    final String cleaned = tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    return cleaned.length <= 24 ? cleaned : cleaned.substring(0, 24);
  }

  static void _sweepStale(Directory root, {required String keep}) {
    final DateTime cutoff = DateTime.now().subtract(staleAfter);
    List<FileSystemEntity> kids;
    try {
      kids = root.listSync();
    } on FileSystemException {
      return;
    }
    for (final FileSystemEntity e in kids) {
      if (e.path == keep) {
        continue;
      }
      try {
        if (e.statSync().modified.isAfter(cutoff)) {
          continue;
        }
        e.deleteSync(recursive: true);
      } on FileSystemException {
        // 别的实例正在用的目录删不掉很正常。
      }
    }
  }
}

/// 输出可行性预检的结果（空间够不够这件事也回传给界面/日志）。
class OutputPreflight {
  const OutputPreflight({
    required this.outputDir,
    required this.requiredBytes,
    this.freeBytes,
  });

  final String outputDir;

  /// 需要多少字节（输入大小 × 2）。
  final int requiredBytes;

  /// 目标盘剩余字节；null = 问不到（网络盘 / 非 Windows / 调用失败），此时跳过空间检查。
  final int? freeBytes;

  @override
  String toString() =>
      'OutputPreflight(dir=' +
      outputDir +
      ', need=' +
      requiredBytes.toString() +
      ', free=' +
      (freeBytes?.toString() ?? 'unknown') +
      ')';
}

/// 预检失败：[friendlyMessage] 直接显示给用户，[cause] 是原始异常（errno 在里面）。
class OutputPreflightException implements Exception {
  OutputPreflightException(
    this.friendlyMessage, {
    required this.cause,
    this.path = '',
  });

  final String friendlyMessage;
  final Object cause;
  final String path;

  /// 原始 errno（拿得到才有）。
  int? get errno => ioErrnoOf(cause);

  @override
  String toString() => friendlyMessage;
}

int _probeSeq = 0;

/// 路径所在的卷根（'E:' / '\\\\server\\share'）；认不出来返回空串。
String _volumeRoot(String path) {
  final String p = File(path).absolute.path;
  if (p.startsWith(r'\\')) {
    final List<String> parts = p.split(RegExp(r'[\\/]+'));
    if (parts.length >= 4) {
      return r'\\' + parts[2] + r'\' + parts[3];
    }
    return '';
  }
  final int colon = p.indexOf(':');
  return colon <= 0 ? '' : p.substring(0, colon + 1);
}

/// 目标盘剩余字节。**问不到就返回 null**（不当成 0：不知道就说不知道，别用
/// 假数据把用户挡在门外）。
///
/// 走 [freeBytesAvailableOfPath]：dart:ffi 直接调 kernel32 的
/// GetDiskFreeSpaceExW，按卷缓存，一次调用微秒级。**不 spawn 任何外部进程**：
/// 早先的外挂命令行卷工具在普通用户下直接「错误 5: 拒绝访问」（本机实测，只有
/// 管理员能用）；退到「起一个外壳进程问 .NET」那版虽然普通用户可用，却会在 GUI
/// 里闪一下控制台窗口（0.3–0.5s），而且桌面程序去起外壳进程是杀毒软件的重点关照
/// 行为（本机用户已经收到过告警）。
int? _freeBytesOf(String dirPath) => freeBytesAvailableOfPath(dirPath);

/// **在任何重活之前**确认这个输出位置真的写得进去。
///
/// 三项便宜检查：目标目录在（不在就建）/ 能建一个探测文件再删掉 / 剩余空间够
/// （≥ 输入大小 × 2）。任何一项不过就抛 [OutputPreflightException]。
///
/// 为什么非要放在最前面：全书 OCR 34 分钟、快通道 80 秒。让用户等到「阶段：
/// 书签」才看到 errno=5，等于白扔这些时间，还得自己猜是权限还是被占用。
///
/// [freeBytesOf] 是空间探测的注入点（测试用）；默认实现拿不到就跳过空间检查
/// —— 真写满时 errno=28/112 仍会被翻译成人话。
Future<OutputPreflight> preflightOutput({
  required String inputPath,
  required String outputPath,
  int? Function(String dir)? freeBytesOf,
}) async {
  // 源文件锁定检测：如果用户正在阅读器里打开这个 PDF，写输出时不会受影响
  // （输出是另存为），但读源文件可能被拒绝（errno=32）。提前检测给用户明确提示。
  try {
    final File srcFile = File(inputPath);
    if (!srcFile.existsSync()) {
      throw OutputPreflightException(
        '源文件不存在：' + inputPath,
        cause: FileSystemException('源文件不存在', inputPath,
            const OSError('源文件不存在', 2)),
        path: inputPath,
      );
    }
    // 尝试以只读方式打开（ShareMode.read）：如果文件被其他进程以写方式
    // 打开（比如阅读器正在加载），这里会抛 errno=32。给用户一个明确提示，
    // 而不是等到 OCR 跑了 30 分钟才在读页时炸。
    final randomAccess = srcFile.openSync(mode: FileMode.read);
    randomAccess.closeSync();
  } on FileSystemException catch (e) {
    final int? errno = e.osError?.errorCode;
    if (errno == 32) {
      throw OutputPreflightException(
        '源文件被占用：' + inputPath +
            '\n\n请关闭正在使用此文件的程序（如 PDF 阅读器），然后重试。',
        cause: e,
        path: inputPath,
      );
    }
    throw OutputPreflightException(
      translateIoError(e, path: inputPath),
      cause: e,
      path: inputPath,
    );
  }

  final File outFile = File(outputPath);
  final Directory dir = outFile.parent;
  final String dirPath = dir.path;
  if (!dir.existsSync()) {
    try {
      dir.createSync(recursive: true);
    } on FileSystemException catch (e) {
      throw OutputPreflightException(
        translateIoError(e, path: dirPath),
        cause: e,
        path: dirPath,
      );
    }
  }
  if (!dir.existsSync()) {
    final FileSystemException cause = FileSystemException(
      '目标文件夹不存在',
      dirPath,
      const OSError('目标文件夹不存在', 2),
    );
    throw OutputPreflightException(
      translateIoError(cause, path: dirPath),
      cause: cause,
      path: dirPath,
    );
  }
  // 探测文件：真走一次「建 + 删」。errno=5/32 会在这里现形，而不是 34 分钟以后。
  final String probe = _joinPath(
    dirPath,
    '.ocrpdf-probe-' + pid.toString() + '-' + (++_probeSeq).toString() + '.tmp',
  );
  try {
    await withIoRetry(() => File(probe).writeAsStringSync('ok', flush: true));
  } on FileSystemException catch (e) {
    throw OutputPreflightException(
      translateIoError(e, path: dirPath),
      cause: e,
      path: dirPath,
    );
  }
  try {
    await withIoRetry(() {
      final File f = File(probe);
      if (f.existsSync()) {
        f.deleteSync();
      }
    });
  } on FileSystemException {
    // 删不掉只留一个 3 字节探测文件；写入能力上面已经验证过了。
  }

  int inputBytes = 0;
  try {
    inputBytes = File(inputPath).lengthSync();
  } on FileSystemException {
    inputBytes = 0;
  }
  final int required = inputBytes * 2;
  int? free;
  try {
    free = freeBytesOf != null ? freeBytesOf(dirPath) : _freeBytesOf(dirPath);
  } on Object {
    free = null;
  }
  if (free != null && required > 0 && free < required) {
    final FileSystemException cause = FileSystemException(
      '磁盘空间不足',
      dirPath,
      const OSError('磁盘空间不足', 28),
    );
    throw OutputPreflightException(
      translateIoError(cause, path: dirPath, needBytes: required),
      cause: cause,
      path: dirPath,
    );
  }
  return OutputPreflight(
    outputDir: dirPath,
    requiredBytes: required,
    freeBytes: free,
  );
}

/// 把 [from]（系统临时目录里的成品）发布成 [outputPath]。
///
/// 中间产物在系统临时盘（多半 C:），输出可能在别的盘（\`E:\\书\`）——跨卷 rename
/// 会直接失败。所以跨卷时先拷到输出目录里的临时名（与输出同卷）再原子改名；
/// 同卷则直接 rename。用户看到 [outputPath] 的时间点，它永远是一个完整文件。
Future<void> publishOutputFile({
  required String from,
  required String outputPath,
}) async {
  final File src = File(from);
  if (!src.existsSync()) {
    throw FileSystemException('发布阶段没有产出文件', from);
  }
  final File outFile = File(outputPath);
  Future<void> replaceExisting() async {
    if (!outFile.existsSync()) {
      return;
    }
    await withIoRetry(() {
      if (outFile.existsSync()) {
        outFile.deleteSync();
      }
    });
  }

  if (_volumeRoot(from).toLowerCase() == _volumeRoot(outputPath).toLowerCase()) {
    await replaceExisting();
    await withIoRetry(() => src.renameSync(outputPath));
    return;
  }
  final File staged = File(outputPath + '.publishing');
  try {
    await withIoRetry(() => src.copySync(staged.path));
    await replaceExisting();
    await withIoRetry(() => staged.renameSync(outputPath));
  } on FileSystemException {
    // 失败时别把半成品留在用户的书目录里。
    try {
      if (staged.existsSync()) {
        staged.deleteSync();
      }
    } on FileSystemException {
      // 忽略。
    }
    rethrow;
  }
}

/// 一键流水线的参数。
class FullPipelineOptions {
  const FullPipelineOptions({
    this.dpi = 200,
    this.modelsDir,
    this.fontPath,
    this.addTocSelfBookmark = true,
    this.skipTextLayerIfExists = true,
    this.textLayerRatio = 0.9,
    this.outlineMode = OutlineMode.replaceExisting,
    this.dedupeExistingLinks = true,
    this.resumeOcr = true,
    this.skipBookmarkStage = false,
    this.tocPageOverride,
    this.bookHasNoToc = false,
    this.pageOffsetDelta,
    this.pageOffsetDeltas,
    this.shouldCancel,
    this.ortIntraThreads,
    this.readingOrderMode = ReadingOrderMode.geometry,
    this.customRecModelPath,
    this.customRecDictPath,
  });

  /// 渲染/坐标 DPI（spans 的 bbox_px 口径）。
  final double dpi;

  /// OCR 模型目录；null = 走 assets。
  final String? modelsDir;

  /// 文字层注入的母字体；null = 静态码位表（不依赖系统字体）。
  final String? fontPath;

  /// 给目录页自己补一条书签（**我们新增**的行为，见 ensureTocSelfBookmark）。
  final bool addTocSelfBookmark;

  /// 输入已有文字层时不重复注入（默认 true）：省掉一次整份重存。
  final bool skipTextLayerIfExists;

  /// 「已有文字层」的门槛：有文字层的页占比达到该值才算「已经能搜索」。
  final double textLayerRatio;

  /// 已有 /Outlines 的处理策略（沿用 toc_add 的三个策略）。
  final OutlineMode outlineMode;

  /// 阅读顺序策略（见 [ReadingOrderMode]）：geometry = 纯 XY-Cut；layoutBoxed = 加版面框内重排。
  final ReadingOrderMode readingOrderMode;

  /// 用户自备 rec 模型与配套字典（null = 随包 mobile 模型）。
  /// 产品不换模型（体积是底线）；形近字的天花板由用户自己换 rec 来突破。
  final String? customRecModelPath;
  final String? customRecDictPath;

  /// 内链去重（幂等重跑）。
  final bool dedupeExistingLinks;

  /// 复用同名断点日志里已完成的页（默认开）。关掉 = 删日志重跑，用于「我怀疑
  /// 上次的 OCR 结果不对」这种极端情况。
  final bool resumeOcr;

  /// 跳过「解析目录 + 写书签/内链」这一阶段（默认 false）。
  ///
  /// 两阶段交付的第二段（补全文字层）用它：输入是快通道产出的 PDF，书签/内链
  /// 已经在里面了，再解析一遍既慢又可能因为换了一套页码映射把它改错。
  final bool skipBookmarkStage;

  /// 用户手动指定的目录页（1-based），语义同 [TocAddOptions.tocPageOverride]：
  /// 非空则完全跳过「扫前 N 页找目录页」，按这些页解析。
  final List<int>? tocPageOverride;

  /// 用户直接给的页码差值（第一章所在 PDF 页 − 目录里写的该章页码）。见
  /// [TocAddOptions.pageOffsetDelta]：非空时跳过一切自动标定。
  final int? pageOffsetDelta;

  /// 多个页码差值（>= 2 时启用「印刷页码回落 = 换体系」的分段规则）。null = 单差值。
  final List<int>? pageOffsetDeltas;

  /// 用户标明「这本书没有目录页」：仍然 OCR + 注入文字层，但跳过书签阶段，
  /// 输出原样沿用输入的书签/内链 —— 只标一件事，不改别的。
  final bool bookHasNoToc;

  /// 取消检查（页边界调用）：返回 true 则停在当前页，已完成的页留在断点日志里，
  /// 下次点开始接着跑。null = 不可取消。
  final bool Function()? shouldCancel;

  /// ONNX Runtime intra-op 线程数。null = 自动（环境变量 DSH_ORT_INTRA 或系统默认）。
  /// 界面不暴露此开关，用户要调只能走环境变量。
  final int? ortIntraThreads;
}

/// 流水线被用户取消（与失败区分开：取消不是错误，输出文件没产出，断点还在）。
class FullPipelineCancelled implements Exception {
  FullPipelineCancelled({
    required this.stage,
    required this.pagesDone,
    required this.journalPath,
    required this.pagesReused,
  });

  /// 取消发生在哪个阶段。
  final String stage;

  /// 该阶段已完成页数（OCR 阶段 = 已 OCR + 已复用）。
  final int pagesDone;

  /// 断点日志路径（下次续跑就靠它）。
  final String journalPath;

  /// 其中有多少页是从上次的断点日志里复用的。
  final int pagesReused;

  @override
  String toString() =>
      '已取消（' +
      stage +
      ' 阶段，已完成 ' +
      pagesDone.toString() +
      ' 页，其中复用 ' +
      pagesReused.toString() +
      ' 页；断点已保留：' +
      journalPath +
      '）';
}

/// 一次流水线的结果。
class FullPipelineResult {
  const FullPipelineResult({
    required this.outputPath,
    required this.pagesOcr,
    required this.pagesStamped,
    required this.bookmarksWritten,
    required this.linksWritten,
    required this.elapsedMs,
    required this.warnings,
    required this.pageCount,
    required this.pagesWithTextLayer,
    required this.spansSource,
    required this.tocPages,
    required this.entryCount,
    required this.linksSkippedAsDuplicate,
    required this.stageMs,
    required this.selfBookmarkAdded,
    required this.textLayerCharsSampled,
    this.pagesReused = 0,
    this.journalPath = '',
  });

  /// 输出文件（唯一产物）。
  final String outputPath;

  /// 实际 OCR 了多少页（0 = 走了文字层快路径）。
  final int pagesOcr;

  /// 实际注入文字层的页数（0 = 已有文字层被跳过 / 每页都已有文字）。
  final int pagesStamped;

  /// 写进去的书签条数。
  final int bookmarksWritten;

  /// 写进去的内链条数。
  final int linksWritten;

  /// 计划里与已有内链重合、被跳过不写的条数。
  final int linksSkippedAsDuplicate;

  /// 整条流水线耗时（毫秒）。
  final int elapsedMs;

  /// 全部警告（OCR 警告 + 注入警告 + 解析/写入警告）。
  final List<String> warnings;

  /// 文档页数。
  final int pageCount;

  /// 输入本来就有文字层的页数。
  final int pagesWithTextLayer;

  /// 坐标来源：'ocr' / 'text-layer' / 'provided'。
  final String spansSource;

  /// 识别出的目录页（1-based）。
  final List<int> tocPages;

  /// 目录条目数（含我们新增的目录页自身书签）。
  final int entryCount;

  /// 各阶段耗时（毫秒）：'ocr' / 'inject' / 'bookmarks'。
  final Map<String, int> stageMs;

  /// 本次是否真的插入了「目录页自身」书签。
  final bool selfBookmarkAdded;

  /// 输出文件里抽查页的文字层字符数（独立回读，证明文字层真的写进去了）。
  final List<int> textLayerCharsSampled;

  /// 本次从断点日志里复用的页数（0 = 全新跑；等于页数 = 上次已经 OCR 完）。
  final int pagesReused;

  /// 本次用到的断点日志路径（空 = 没有走断点机制，例如文字层快路径）。
  final String journalPath;

  @override
  String toString() =>
      'FullPipelineResult(' + outputPath + ', pages=' + pageCount.toString() +
      ', ocr=' + pagesOcr.toString() + ', reused=' + pagesReused.toString() +
      ', stamped=' + pagesStamped.toString() +
      ', bookmarks=' + bookmarksWritten.toString() +
      ', links=' + linksWritten.toString() +
      ', ' + elapsedMs.toString() + 'ms)';
}

/// 流水线失败：带上失败阶段，界面才能说清「卡在哪一步」。
class FullPipelineException implements Exception {
  FullPipelineException(
    this.stage,
    this.cause, [
    this.stackTrace,
    String? friendlyMessage,
  ]) : friendlyMessage = friendlyMessage ?? describeFailure(cause);

  /// 失败阶段名（'预检' / '准备' / 'OCR' / '注入文字层' / '解析目录' / '写书签' /
  /// '落盘'）。
  final String stage;

  /// 原始异常。IO 失败时它的 `osError.errorCode` 就是 errno —— 界面不显示，
  /// 但排查/反馈时一定要能拿到。
  final Object cause;
  final StackTrace? stackTrace;

  /// 给用户看的一句话（中文、可照做，见 [translateIoError]）。**界面显示这句**。
  final String friendlyMessage;

  /// 原始 errno（拿得到才有；界面上可展开看）。
  int? get errno => ioErrnoOf(cause);

  @override
  String toString() =>
      '流水线在阶段「' + stage + '」失败：' + friendlyMessage +
      '（原始错误：' + cause.toString() + '）';
}

/// 跑一次完整流水线。
///
/// 流程（顺序不可换，理由见文件头）：
///   1. 全书 OCR 产 spans（复用 ocrSpansByPage，不重写）；
///   2. 用同一份 spans 把隐形文字层注入到中间文件（复用 injectTextLayer）；
///   3. 在**注入后**的文件上解析目录 + 页码映射 + 写书签/内链（复用 preview/applyTocAdd）；
///   4. 中间文件发布成正式输出（跨卷则先拷到同卷），中间目录整个删除。
///
/// **全程不写输入文件**：[inputPath] 只以只读方式打开（pdfium 只读渲染 +
/// [File.copySync] 拷出副本），所以用户在 Acrobat/阅读器里开着这本书也能同时跑
/// 本功能；输出路径与输入相同会被直接拒绝（就地改写会毁掉原书）。
///
/// 输出可行性预检在最前面（[preflightOutput]）：目录、可写探测、剩余空间。
/// 通不过就在**任何重活之前**抛 [FullPipelineException]（stage = '预检'）。
Future<FullPipelineResult> runFullPipeline({
  required String inputPath,
  required String outputPath,
  required FullPipelineOptions options,
  void Function(String status)? onProgress,
}) async {
  void report(String message) {
    try {
      onProgress?.call(message);
    } on Object {
      // 进度回调抛异常不该毁掉整条流水线。
    }
  }

  final totalSw = Stopwatch()..start();
  final warnings = <String>[];
  final stageMs = <String, int>{};
  var stage = '准备';
  // 断点日志句柄（只有真 OCR 的路径才打开；文字层快路径保持 null）。
  SpansJournal? journal;

  final input = File(inputPath);
  if (!input.existsSync()) {
    throw FullPipelineException('准备', ArgumentError('输入 PDF 不存在: ' + inputPath));
  }
  if (_samePath(inputPath, outputPath)) {
    throw FullPipelineException(
      '准备',
      ArgumentError('输出不能与输入相同（就地改写会毁掉原文件）: ' + outputPath),
    );
  }
  // 重活之前先把「这个位置到底写不写得进去」问清楚：目录在、探测文件能建能删、
  // 空间够。不过就立刻抛（中文 + 可照做），绝不等到 34 分钟后写书签才发现。
  stage = '预检';
  report('阶段 0/3 · 预检输出位置：' + outputPath + ' …');
  final RunScratch scratch;
  try {
    await preflightOutput(inputPath: inputPath, outputPath: outputPath);
    // 大块中间产物（spans json / 注入后的 PDF / 落盘前的成品）全部放进系统临时
    // 目录下这次运行独占的子目录：书目录只该出现最终 PDF。（系统 temp 建不出来
    // 就退回输出目录里的隐藏子目录，见 RunScratch.create。）
    scratch = RunScratch.create(
      tag: _fileStem(outputPath),
      fallbackDir: File(outputPath).parent.path,
    );
    if (scratch.dir.path.startsWith(Directory.systemTemp.path) == false) {
      report('注意：系统临时目录不可写，中间文件改用 ' + scratch.dir.path + '（结束后删除）…');
    }
  } on Object catch (e, st) {
    // 预检失败也要带阶段（界面按 stage 说「预检阶段失败」，不是「书签」）。
    throw FullPipelineException('预检', e, st);
  }
  final tmpSpans = scratch.file('spans.json');
  final tmpInjected = scratch.file('inject.pdf');
  final tmpOut = scratch.file('out.pdf');
  // 断点日志是**唯一不进中间目录的中间文件**：它就是「上次跑到哪」，必须跨进程
  // 重启还活着，所以留在输出旁边（系统 temp 会被清理）。
  final journalPath = SpansJournal.pathFor(outputPath);
  void cleanTemps() {
    scratch.dispose();
  }

  // 中间目录是这次运行独占的（RunScratch 每次新建 + 启动时扫掉 3 天前的残留），
  // 所以这里不需要「进来先清一遍同名残留」——**千万不要在这里 cleanTemps()**：
  // 它删的就是刚建好的运行目录，等到「注入文字层」写 spans.json 时才发现目录没了。
  if (!options.resumeOcr) {
    // 明确要求全新跑：旧断点必须清掉，否则会被当成这次的结果复用。
    try {
      final stale = File(journalPath);
      if (stale.existsSync()) stale.deleteSync();
    } on FileSystemException {
      // 删不掉也不致命：下面 resume=false 时本来就不会读它。
    }
  }

  try {
    report('阶段 0/3 · 扫描文字层与原有书签 …');
    final scan = scanTextLayer(inputPath);
    final pageCount = scan.pageCount;
    if (pageCount == 0) {
      throw StateError('这份 PDF 没有页: ' + inputPath);
    }
    final pagesWithText = scan.pagesWithTextLayer;
    final hasTextLayer = scan.textLayerRatio >= options.textLayerRatio;

    // ---- 1. OCR（或走文字层快路径）---------------------------------------
    stage = 'OCR';
    final ocrSw = Stopwatch()..start();
    List<Object?> spans;
    var pagesOcr = 0;
    var pagesReused = 0;
    String spansSource;
    if (options.skipTextLayerIfExists && hasTextLayer) {
      report(
        '阶段 1/3 · OCR：输入已有文字层（' + pagesWithText.toString() + '/' +
            pageCount.toString() + ' 页，' +
            (scan.textLayerRatio * 100).toStringAsFixed(1) +
            '%），跳过 OCR，直接从文字层取坐标 …',
      );
      spans = pagesSpansFromTextLayer(inputPath, dpi: options.dpi);
      spansSource = 'text-layer';
      warnings.add(
        '输入已有文字层（' + pagesWithText.toString() + '/' + pageCount.toString() +
            ' 页）：本次既不 OCR 也不注入，只补书签/内链。',
      );
    } else {
      // 断点续跑：同名日志里的页直接复用（页数/DPI/时间戳三重校验）。
      journal = SpansJournal.read(
        journalPath,
        pageCount: pageCount,
        dpi: options.dpi,
        inputMtime: input.lastModifiedSync(),
        identity: _journalIdentity(inputPath, options),
      );
      final reuse = options.resumeOcr
          ? journal.pages
          : <int, Map<String, dynamic>>{};
      // reuse 与 journal.pages 是同一个 Map（边 OCR 边 append），所以「复用了多少
      // 页」必须在开跑前记下来，否则跑完读到的会是「全部页」。
      final int reusedPages = reuse.length;
      final missing = pageCount - reusedPages;
      if (journal.found) {
        report(
          '阶段 1/3 · OCR：发现断点日志 ' + journalPath + '（' +
              journal.pages.length.toString() + ' 页可用' +
              (journal.badLines > 0
                  ? '，' + journal.badLines.toString() + ' 行损坏'
                  : '') +
              '）：复用 ' + reusedPages.toString() + ' 页、待 OCR ' +
              missing.toString() + ' 页 …',
        );
        if (journal.badLines > 0 || journal.discardedPages > 0) {
          warnings.add(
            '断点日志里有 ' + journal.badLines.toString() + ' 行损坏 / ' +
                journal.discardedPages.toString() +
                ' 页校验不通过（DPI 或页数对不上），这些页已重新 OCR。',
          );
        }
      }
      report(
        '阶段 1/3 · OCR：共 ' + pageCount.toString() + ' 页（复用 ' +
            reusedPages.toString() + ' 页、待 OCR ' + missing.toString() +
            ' 页；PP-OCRv4 中英混合，逐页推理；465 页约 31 分钟）…',
      );
      journal.ensureOpen();
      try {
        spans = await ocrSpansByPage(
          inputPath,
          pageCount: pageCount,
          dpi: options.dpi,
          modelsDir: options.modelsDir,
          onProgress: report,
          warnings: warnings,
          reuseByPage: reuse,
          onPageDone: journal.append,
          shouldCancel: options.shouldCancel,
          ortIntraThreads: options.ortIntraThreads,
          readingOrderMode: options.readingOrderMode,
          customRecModelPath: options.customRecModelPath,
          customRecDictPath: options.customRecDictPath,
        );
      } on OcrCancelled catch (e) {
        // 取消：已完成的页都在 journal 里（每页 append + flush），保留它下次续跑。
        journal.close();
        throw FullPipelineCancelled(
          stage: 'OCR',
          pagesDone: e.pagesDone,
          journalPath: journalPath,
          pagesReused: reusedPages,
        );
      }
      pagesReused = reusedPages;
      pagesOcr = spans.length - pagesReused;
      spansSource = 'ocr';
      if (hasTextLayer) {
        warnings.add(
          '输入本来就有文字层（' + pagesWithText.toString() + ' 页），但按设置仍然重新 OCR；'
          '注入时会跳过这些已有文字的页。',
        );
      }
      if (pagesReused > 0) {
        warnings.add(
          '本次从断点日志复用了 ' + pagesReused.toString() + ' 页（上次跑到一半的成果），'
          '只对剩下 ' + pagesOcr.toString() + ' 页重新 OCR。',
        );
      }
    }
    stageMs['ocr'] = ocrSw.elapsedMilliseconds;

    // ---- 2. 注入文字层 ----------------------------------------------------
    stage = '注入文字层';
    final injectSw = Stopwatch()..start();
    var pagesStamped = 0;
    var bookmarkSource = inputPath;
    if (spansSource == 'text-layer') {
      report('阶段 2/3 · 注入文字层：跳过（输入已经有文字层）…');
    } else {
      File(tmpSpans).writeAsStringSync(jsonEncode(spans));
      report('阶段 2/3 · 注入文字层 0/' + pageCount.toString() + ' …');
      final stats = await _injectInBackground(
        inputPath: inputPath,
        spansJsonPath: tmpSpans,
        outputPath: tmpInjected,
        fontPath: options.fontPath,
        onProgress: (int done, int total) =>
            report('阶段 2/3 · 注入文字层 ' + done.toString() + '/' + total.toString() + ' …'),
      );
      pagesStamped = stats.pagesStamped;
      bookmarkSource = tmpInjected;
      warnings.addAll(stats.warnings);
      report(
        '阶段 2/3 · 注入文字层完成：' + stats.pagesStamped.toString() + ' 页写入、' +
            stats.pagesSkipped.toString() + ' 页跳过（已有文字/无 spans）…',
      );
    }
    stageMs['inject'] = injectSw.elapsedMilliseconds;

    // ---- 3. 解析目录 + 写书签/内链（在注入后的文件上做）--------------------
    stage = '解析目录';
    final markSw = Stopwatch()..start();
    var bookmarksWritten = 0;
    var linksWritten = 0;
    var linksSkipped = 0;
    var entryCount = 0;
    var tocPagesFound = const <int>[];
    var selfAdded = false;
    if (options.bookHasNoToc) {
      // 用户断言这本书没有目录页：不解析、不猜、不写书签，但 OCR + 文字层
      // 已经在上面做完了（这条只影响书签阶段）。
      report('阶段 3/3 · 写书签：跳过（用户标明这本书没有目录页）…');
      warnings.add(kBookHasNoTocWarning);
      File(bookmarkSource).copySync(tmpOut);
      final int kept = readOutline(bookmarkSource).length;
      if (kept > 0) {
        warnings.add('输出里保留输入原有的 ' + kept.toString() + ' 条书签/内链，未新增。');
      }
      entryCount = 0;
      bookmarksWritten = 0;
    } else if (options.skipBookmarkStage) {
      report('阶段 3/3 · 写书签：跳过（只补文字层，沿用输入里已有的书签/内链）…');
      File(bookmarkSource).copySync(tmpOut);
      entryCount = readOutline(bookmarkSource).length;
      bookmarksWritten = entryCount;
      warnings.add(
        '只补文字层：书签/内链沿用输入（' + entryCount.toString() +
            ' 条），本次不重新解析目录，也不重写页码映射。',
      );
    } else {
      report('阶段 3/3 · 写书签：解析你指定的目录页 …');
      if ((options.tocPageOverride ?? const <int>[]).isEmpty) {
        throw const TocPagesNotSpecifiedException();
      }
      final tocOptions = TocAddOptions(
        ocrMode: OcrMode.skipIfTextLayer,
        outlineMode: options.outlineMode,
        dpi: options.dpi,
        modelsDir: options.modelsDir,
        onProgress: report,
        dedupeExistingLinks: options.dedupeExistingLinks,
        addTocSelfBookmark: options.addTocSelfBookmark,
        tocPageOverride: options.tocPageOverride,
        bookHasNoToc: options.bookHasNoToc,
        pageOffsetDelta: options.pageOffsetDelta,
        pageOffsetDeltas: options.pageOffsetDeltas,
      );
      // 关键：spans 已经在第 1 步算好，这里必须复用（spansByPage 非空 = 不 OCR）。
      final preview = await previewTocAdd(
        bookmarkSource,
        tocOptions,
        spansByPage: spans,
        spansSourceOverride: spansSource,
      );
      warnings.addAll(preview.warnings);

      stage = '写书签';
      report(
        '阶段 3/3 · 写书签：' + preview.entryCount.toString() + ' 条条目、' +
            preview.entriesWithPage.toString() + ' 条可定位 …',
      );
      final applied = await applyTocAdd(bookmarkSource, tmpOut, preview, tocOptions);
      warnings.addAll(applied.warnings);
      bookmarksWritten = applied.bookmarksWritten;
      linksWritten = applied.linksWritten;
      linksSkipped = applied.linksSkippedAsDuplicate;
      entryCount = preview.entryCount;
      tocPagesFound = preview.tocPages;
      selfAdded = preview.items.isNotEmpty &&
          preview.tocPages.isNotEmpty &&
          preview.items.first.pageIndex != null &&
          preview.items.first.pageIndex! + 1 ==
              preview.tocPages.reduce((a, b) => a < b ? a : b);
    }
    stageMs['bookmarks'] = markSw.elapsedMilliseconds;

    // ---- 4. 落盘 ----------------------------------------------------------
    stage = '落盘';
    final written = File(tmpOut);
    if (!written.existsSync()) {
      throw StateError('写入阶段没有产出文件: ' + tmpOut);
    }
    // 成品在系统 temp，输出可能在另一块盘：publishOutputFile 负责跨卷拷贝 +
    // 同卷原子改名，并在覆盖被占用时按瞬时冲突重试。
    await publishOutputFile(from: tmpOut, outputPath: outputPath);

    // 断点日志到这里才删：它保的是「OCR 那 30 分钟」，只有正式输出真的落定了
    // 才谈得上不再需要它（注入/写书签崩掉时留着还能续跑）。
    journal?.deleteFile();
    journal = null;

    // 独立回读抽查：证明文字层真的写进了输出文件（不是只写进中间文件）。
    final sampled = <int>[];
    try {
      final outScan = scanTextLayer(outputPath);
      final step = pageCount <= 5 ? 1 : (pageCount / 5).floor();
      for (var i = 0; i < pageCount && sampled.length < 5; i += step) {
        sampled.add(outScan.charCounts[i]);
      }
    } on Object catch (e) {
      warnings.add('输出回读抽查失败（不影响文件）：' + e.toString());
    }

    totalSw.stop();
    report(
      '完成：文字层 ' + pagesStamped.toString() + ' 页、书签 ' +
          bookmarksWritten.toString() + ' 条、内链 ' +
          linksWritten.toString() + ' 条' +
          (pagesReused > 0 ? '（OCR 复用 ' + pagesReused.toString() + ' 页）' : '') +
          '，共 ' +
          (totalSw.elapsedMilliseconds / 1000).toStringAsFixed(1) + ' 秒。',
    );
    return FullPipelineResult(
      outputPath: outputPath,
      pagesOcr: pagesOcr,
      pagesStamped: pagesStamped,
      bookmarksWritten: bookmarksWritten,
      linksWritten: linksWritten,
      linksSkippedAsDuplicate: linksSkipped,
      elapsedMs: totalSw.elapsedMilliseconds,
      warnings: compactInjectionWarnings(warnings),
      pageCount: pageCount,
      pagesWithTextLayer: pagesWithText,
      spansSource: spansSource,
      tocPages: tocPagesFound,
      entryCount: entryCount,
      stageMs: stageMs,
      selfBookmarkAdded: selfAdded,
      textLayerCharsSampled: sampled,
      pagesReused: pagesReused,
      journalPath: pagesReused > 0 ? journalPath : '',
    );
  } on FullPipelineCancelled {
    // 取消不是失败：输出没产出，断点日志必须留着（不能走 finally 里的清理）。
    stage = '已取消';
    rethrow;
  } on Object catch (e, st) {
    if (e is FullPipelineException) rethrow;
    throw FullPipelineException(stage, e, st);
  } finally {
    // 取消时 journal 已经关掉；其余情况这里兜底闭合文件句柄（不删文件）。
    journal?.close();
    cleanTemps();
  }
}

// ------------------------------------------------------- A：页级断点续跑

/// 页级 OCR 断点日志：`<输出路径>.toc-resume.jsonl`，**一行一页**。
///
/// 文件名故意不叫 .tmp：它是**断点**，不是临时垃圾——用户取消/崩溃之后要靠它
/// 「继续上次」，所以它必须留在输出旁边（不能进系统临时目录），界面也会显示
/// 「发现 N 页断点」。
///
/// 为什么不写成一整份 json：465 页的 spans 一次性写盘要几秒，而且中途崩溃就全废。
/// 一页一行 + 每页 flush 的代价只有几毫秒，代价是「崩溃/取消/关机后最多丢当前
/// 这一页」——那 30 分钟的 OCR 才算真的被保住。
///
/// 每行的形状是 page dict 加一个冗余的 `page` 键（`{"page":i,"spans":[...],...}`），
/// 这样既满足「一行一页」的可读格式，又能把整行直接当 page dict 喂给注入/解析。
/// 断点日志的身份指纹：输入内容 + 模型/字典 + DPI + 几何算法版本。
///
/// 只用文件名和 mtime 不够：mtime 只能发现「输入变新」，把另一本更旧的书放到
/// 同一路径照样全部通过；模型/字典换过也没有任何字段能发现，于是新配置会读到
/// 旧识别结果的文字与几何。指纹不同就按「没有日志」处理，宁可重跑。
String _journalIdentity(String inputPath, FullPipelineOptions options) {
  var size = 0;
  var head = 0;
  var tail = 0;
  try {
    final file = File(inputPath);
    size = file.lengthSync();
    final raf = file.openSync();
    try {
      const chunk = 64 * 1024;
      head = _fnv1a(raf.readSync(size < chunk ? size : chunk));
      if (size > chunk) {
        raf.setPositionSync(size - chunk);
        tail = _fnv1a(raf.readSync(chunk));
      }
    } finally {
      raf.closeSync();
    }
  } on FileSystemException {
    // 读不动（权限/占用）时退回 size-only：仍比纯 mtime 可靠。
  }
  return <String>[
    'spans-v1',
    size.toString(),
    head.toRadixString(16),
    tail.toRadixString(16),
    options.modelsDir ?? '',
    options.customRecModelPath ?? '',
    options.customRecDictPath ?? '',
    options.dpi.toStringAsFixed(2),
  ].join('|');
}

/// FNV-1a 32 位：只用来区分输入内容，不做安全用途。
int _fnv1a(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash = (hash ^ byte) & 0xFFFFFFFF;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}

class SpansJournal {
  SpansJournal._(this.path);

  /// 断点日志的后缀（贴在输出路径后面：与输出同目录、同卷）。
  static const String suffix = '.toc-resume.jsonl';

  /// 输出路径对应的断点日志路径。
  static String pathFor(String outputPath) => outputPath + suffix;

  /// 日志文件路径。
  final String path;

  /// 0-based 页号 -> page dict（已校验，可直接复用）。
  final Map<int, Map<String, dynamic>> pages = <int, Map<String, dynamic>>{};

  /// 同名日志是否存在（不等于「有可用页」，可用页看 [pages]）。
  bool found = false;

  /// 解析不了的行（进程在 write 中间被杀时会留半行）。
  int badLines = 0;

  /// 读到了但校验不过被丢掉的页（DPI / 页号 / spans 形状对不上）。
  int discardedPages = 0;

  RandomAccessFile? _raf;

  /// 本次运行的身份指纹（输入内容 + 模型/字典 + DPI + 几何算法版本）。
  /// 为空表示调用方不要求校验（老调用点）。
  String? _identity;

  /// 读同名日志。四重校验，任何一个不过的页都当「没有」重新 OCR：
  ///   * 页号必须落在 0..pageCount-1；
  ///   * page dict 里的 source.dpi 必须等于本次 DPI（换 DPI 后 bbox 口径不同，
  ///     混用会让文字层坐标整体错位）；
  ///   * 日志不能比输入文件更旧（输入换过了 —— 同名输出路径 + 另一本书 = 把上次
  ///     的坐标贴到这本书上，宁可重跑）；
  ///   * [identity] 非空时，page dict 里的 source.identity 必须相同。mtime 只能
  ///     发现「输入变新」，换成另一本更旧的书照样通过；模型/字典换过也没有
  ///     任何字段能发现。
  static SpansJournal read(
    String journalPath, {
    required int pageCount,
    required double dpi,
    DateTime? inputMtime,
    String? identity,
  }) {
    final journal = SpansJournal._(journalPath);
    journal._identity = identity;
    final file = File(journalPath);
    if (!file.existsSync()) {
      return journal;
    }
    journal.found = true;
    if (inputMtime != null) {
      DateTime mtime;
      try {
        mtime = file.lastModifiedSync();
      } on FileSystemException {
        mtime = DateTime.fromMillisecondsSinceEpoch(0);
      }
      if (inputMtime.isAfter(mtime)) {
        // 输入比日志新：整份日志作废（保留 found=true，调用方会报「发现但不可用」）。
        return journal;
      }
    }
    List<String> lines;
    try {
      lines = file.readAsLinesSync();
    } on FileSystemException {
      return journal;
    }
    for (final line in lines) {
      final text = line.trim();
      if (text.isEmpty) {
        continue;
      }
      Object? decoded;
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        decoded = null;
      }
      if (decoded is! Map) {
        journal.badLines++;
        continue;
      }
      final page = Map<String, dynamic>.from(decoded);
      final index = (page['page'] as num?)?.toInt() ??
          (page['page_index'] as num?)?.toInt();
      final source = page['source'];
      final readDpi = source is Map ? (source['dpi'] as num?)?.toDouble() : null;
      final identity = journal._identity;
      final readIdentity = source is Map ? source['identity'] : null;
      if (index == null ||
          index < 0 ||
          index >= pageCount ||
          page['spans'] is! List ||
          readDpi == null ||
          (readDpi - dpi).abs() > 0.01 ||
          identity != null && readIdentity != identity) {
        journal.discardedPages++;
        continue;
      }
      // 行里的 "page" 只是为了人读；复用时去掉，于是复用的 page dict 与
      // 当场 OCR 出来的逐字段相同（续跑与一次跑完的结果不该有任何差异）。
      page.remove('page');
      journal.pages[index] = page;
    }
    return journal;
  }

  /// 打开（或创建）日志文件准备 append；已打开则直接返回。
  RandomAccessFile ensureOpen() {
    final open = _raf;
    if (open != null) {
      return open;
    }
    final file = File(path);
    file.parent.createSync(recursive: true);
    // 断点日志就在用户的书目录里：杀毒软件正好扫它的时候 open 会 errno=5/32。
    // 这里用同步重试兜住（每页 append 都经过 ensureOpen，一次瞬时失败不该让
    // 34 分钟的 OCR 直接崩掉）。
    final raf = withIoRetrySync(() => file.openSync(mode: FileMode.append));
    final length = raf.lengthSync();
    if (length > 0) {
      // 最后一行可能只写了一半（进程在 write 中间被杀）：补一个换行让它成为
      // 独立的一行（解析失败按坏行丢弃），不会把下一页粘到这半行后面。
      raf.setPositionSync(length - 1);
      final last = raf.readByteSync();
      raf.setPositionSync(length);
      if (last != 0x0A) {
        raf.writeStringSync('\n');
      }
    }
    _raf = raf;
    return raf;
  }

  /// 追加一页并立刻落盘。
  void append(int pageIndex, Map<String, dynamic> page) {
    final raf = ensureOpen();
    // 身份写进 source：续跑时靠它判断这一页是不是本次输入与配置产出的。
    // 复用的 page dict 本身不加字段，保持与当场 OCR 的逐字段相同。
    final record = <String, dynamic>{...page, 'page': pageIndex};
    final identity = _identity;
    if (identity != null) {
      final source = record['source'];
      if (source is Map) {
        record['source'] = <String, dynamic>{...source, 'identity': identity};
      }
    }
    raf.writeStringSync(jsonEncode(record) + '\n');
    // flush 是这套机制的全部意义：不 flush 的话崩溃时数据还在进程缓冲里。
    raf.flushSync();
    pages[pageIndex] = page;
  }

  /// 把缓冲刷到磁盘（不关闭）。
  void flush() {
    try {
      _raf?.flushSync();
    } on FileSystemException {
      // 刷不动不影响主流程（下一步还会写）。
    }
  }

  /// 关闭文件句柄（保留文件）。
  void close() {
    final raf = _raf;
    _raf = null;
    if (raf == null) {
      return;
    }
    try {
      raf.flushSync();
      raf.closeSync();
    } on FileSystemException {
      // 句柄泄漏到一个进程结束也无所谓，但这个文件还要被下一次续跑读到。
    }
  }

  /// 删掉日志（只在正式输出落定后调用）。
  void deleteFile() {
    close();
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // 删不掉不影响正确性：下次进来会被当作断点复用（内容与刚产出的一致）。
    }
  }

  /// 数一下同名日志里有多少条非空行（界面用来决定要不要显示「继续上次」）。
  static int countLines(String journalPath) {
    final file = File(journalPath);
    if (!file.existsSync()) {
      return 0;
    }
    try {
      var n = 0;
      for (final line in file.readAsLinesSync()) {
        if (line.trim().isNotEmpty) {
          n++;
        }
      }
      return n;
    } on FileSystemException {
      return 0;
    }
  }
}

/// 合并注入层的「MediaBox 有 <1pt 差异」提示。
///
/// 我们给 inject 的 media_box 是按渲染像素反推的（width*72/dpi），与文档真实值
/// 差不到 1pt；inject 每页各报 1–2 条。465 页的书就是上千条，真正的警告会被埋掉，
/// 界面上也没法读。这里只合并这一类「已知无害」的提示，其余原样保留。
List<String> compactInjectionWarnings(List<String> warnings) {
  final out = <String>[];
  var mediaBox = 0;
  for (final w in warnings) {
    if (w.contains('与 spans.json media_box=') || w.contains('声明的 display ')) {
      mediaBox++;
      continue;
    }
    out.add(w);
  }
  if (mediaBox > 0) {
    out.insert(
      0,
      '注入时按文档真实 MediaBox 排版：' + mediaBox.toString() +
          ' 条「与 spans 声明尺寸有 <1pt 差异」的提示已合并（不影响文字位置）。',
    );
  }
  return out;
}

bool _samePath(String a, String b) {
  try {
    return File(a).absolute.uri.normalizePath().toFilePath().toLowerCase() ==
        File(b).absolute.uri.normalizePath().toFilePath().toLowerCase();
  } on Object {
    return a.toLowerCase() == b.toLowerCase();
  }
}

// ------------------------------------------------- B：两阶段交付（快通道）

/// 快通道页码映射的可信度。
///
/// 这不只是个标签：`singlePageOffset` 意味着「偏移是拿一页（或一小组页）的
/// 惠页码推出来的恒定值」，**全书没有校验过**。事实上有两类书会错：
///   * 偏移分段的书（前言用罗马/小页码、正文重新起页、附录又换一套）；
///   * 中途缺页/插页的书（重印时扫描漏页），偏移会阶跃变化。
/// 所以界面必须把 [wire] 与 [chinese] 一起显出来，并与「完整处理」明确区分。
enum PageMapConfidence {
  /// 单点恒定偏移（快通道在纯扫描件上的唯一可能值）。
  singlePageOffset,

  /// 全书页码表校验过（输入本来就有文字层，或走过完整流水线）。
  multiPageVerified,

  /// 推不出偏移。
  none;

  /// 写进日志/结果面板的机器可读名。
  String get wire => switch (this) {
    PageMapConfidence.singlePageOffset => 'singlePageOffset',
    PageMapConfidence.multiPageVerified => 'multiPageVerified',
    PageMapConfidence.none => 'none',
  };

  /// 界面上的中文说明（必须让人看出「未校验」）。
  String get chinese => switch (this) {
    PageMapConfidence.singlePageOffset => '单点推算 · 未校验全书',
    PageMapConfidence.multiPageVerified => '全书页码已校验',
    PageMapConfidence.none => '无法推算',
  };
}

/// 快通道的扫描质量档。
///
/// 为什么要有档位：书签标题一旦写进 PDF 就固化了，错字改不回来。而低 dpi 的
/// 代价正好落在标题上——同一本 465 页真书（book3_scan465.pdf，快速模式扫 20 页）
/// 与 dpi 200 完整流水线产物逐条对账实测：
///
/// | 档位 | 20 页耗时 | 书签标题错误 |
/// |---|---|---|
/// | [fastest] dpi 60 | 77–84 s | 6/28 条带错字（形式主文 / 演漫主义 / 历史暂学 /
///   结构主文 / 批评的副析 …）|
/// | [balanced] dpi 100 | 81 s | 0/28（28 条标题、页码、层级与完整流水线逐字相同）|
///
/// 两档的**扫描页数、书签条数、目标页完全相同**（实测 28/28 一一对应）：档位只改
/// 渲染 dpi，不改找目录页与推偏移的逻辑。耗时也基本一样（单页推理由检测网络的
/// 输入尺寸决定，与渲染 dpi 无关），所以准确性几乎是白拿的，默认就是 [balanced]。
enum QuickScanQuality {
  /// dpi 60：最快，标题可能有错字。
  fastest,

  /// dpi 100：默认，标题准确。
  balanced;

  /// 该档位找目录页用的 dpi（渲染口径，决定小字认不认得清）。
  double get dpi => switch (this) {
    QuickScanQuality.fastest => 60,
    QuickScanQuality.balanced => 100,
  };

  /// 界面上的短名（日志 / 结果面板）。
  String get chinese => switch (this) {
    QuickScanQuality.fastest => '更快',
    QuickScanQuality.balanced => '标题更准',
  };

  /// 下拉/分段控件上的完整标签（含耗时预期）。
  String get label => switch (this) {
    QuickScanQuality.fastest => '更快（约 1 分钟）',
    QuickScanQuality.balanced => '标题更准（约 2 分钟）',
  };

  /// 选了这一档时界面必须显示的一句提示；null = 不需要额外提示。
  String? get hint => switch (this) {
    QuickScanQuality.fastest => '速度优先，个别标题可能识别有误',
    QuickScanQuality.balanced => null,
  };
}

/// 快通道的参数。
class QuickBookmarkOptions {
  const QuickBookmarkOptions({
    this.quality = QuickScanQuality.balanced,
    this.dpi,
    this.modelsDir,
    this.addTocSelfBookmark = true,
    this.outlineMode = OutlineMode.replaceExisting,
    this.dedupeExistingLinks = true,
    this.textLayerRatio = 0.9,
    this.textLayerDpi = 200,
    this.tocPageOverride,
    this.bookHasNoToc = false,
    this.pageOffsetDelta,
    this.pageOffsetDeltas,
    this.shouldCancel,
    this.ortIntraThreads,
  });

  /// 扫描质量档（默认 [QuickScanQuality.balanced] = dpi 100，标题准确）。
  ///
  /// 档位只决定渲染 dpi；解析与写书签的逻辑完全一样，所以两档的**书签条数
  /// 与目标页相同**，差别只在标题认得准不准。
  final QuickScanQuality quality;

  /// 显式覆盖 dpi；null = 由 [quality] 决定（正常路径）。
  ///
  /// 留它是给两个场景：自动化取证要扫中间 dpi，以及环境变量
  /// `TOC_APP_QUICK_DPI` 只覆盖 dpi、不改档位语义（界面上仍显示所选档位，
  /// 结果面板另显示实际 dpi，两者不一致时用户看得出来）。
  final double? dpi;

  /// 本次真正使用的 dpi（显式覆盖优先，否则取档位默认）。
  double get scanDpi => dpi ?? quality.dpi;

  /// OCR 模型目录；null = 走 assets。
  final String? modelsDir;

  /// 给目录页自己补一条书签（与完整流水线同一行为）。
  final bool addTocSelfBookmark;

  /// 已有 /Outlines 的处理策略。
  final OutlineMode outlineMode;

  /// 内链去重（幂等重跑）。
  final bool dedupeExistingLinks;

  /// 「已有文字层」的门槛（与完整流水线一致）。
  final double textLayerRatio;

  /// 已有文字层时从文字层取坐标用的 dpi（决定 bbox_px 口径，bookmark 内链靠它
  /// 换算点击区，必须与完整流水线一致，否则两阶段产物点击区不同）。
  final double textLayerDpi;

  /// 用户手动指定的目录页（1-based），语义同 [TocAddOptions.tocPageOverride]：
  /// **必填**（为空直接抛 [TocPagesNotSpecifiedException]），只 OCR 这些页，
  /// 不再 findTocPages、不再续页扫描。
  final List<int>? tocPageOverride;

  /// 用户直接给的页码差值（第一章所在 PDF 页 − 目录里写的该章页码）。见
  /// [TocAddOptions.pageOffsetDelta]：非空时跳过一切自动标定。
  final int? pageOffsetDelta;

  /// 多个页码差值（>= 2 时启用「印刷页码回落 = 换体系」的分段规则）。null = 单差值。
  final List<int>? pageOffsetDeltas;

  /// 用户标明「这本书没有目录页」：不找目录页、不写书签/内链，输出原样副本，
  /// 并给出一条诚实的结论（[kBookHasNoTocWarning]）。
  final bool bookHasNoToc;

  /// ONNX Runtime intra-op 线程数；null = 由 ORT 自己决定。
  ///
  /// 界面不暴露这个开关：ORT 默认就是物理核心数，自己改小是亏。用户要调
  /// 只能走环境变量 DSH_ORT_INTRA（OnnxOcr 构造时读）。
  final int? ortIntraThreads;

  /// 取消检查（页边界调用）。
  final bool Function()? shouldCancel;
}

/// 快通道失败：带上阶段，界面才能说清「卡在哪一步、接下来该点哪个按钮」。
class QuickPipelineException implements Exception {
  QuickPipelineException(this.stage, this.cause, [String? friendlyMessage])
      : friendlyMessage = friendlyMessage ?? describeFailure(cause);

  final String stage;

  /// 原始异常。IO 失败时它的 `osError.errorCode` 就是 errno（界面不显示，
  /// 但反馈/排查一定要能拿到）。
  final Object cause;

  /// 给用户看的一句话（中文、可照做）。**界面显示这句**。
  final String friendlyMessage;

  /// 原始 errno（拿得到才有）。
  int? get errno => ioErrnoOf(cause);

  @override
  String toString() =>
      '快通道在阶段「' + stage + '」失败：' + friendlyMessage +
      '（原始错误：' + cause.toString() + '）';
}

/// 快通道的结果。
class QuickBookmarkResult {
  const QuickBookmarkResult({
    required this.outputPath,
    required this.pageCount,
    required this.pagesScanned,
    required this.pagesOcr,
    required this.scanQuality,
    required this.scanDpi,
    required this.tocPages,
    required this.entryCount,
    required this.entriesWithPage,
    required this.bookmarksWritten,
    required this.linksWritten,
    required this.linksSkippedAsDuplicate,
    required this.pageMapConfidence,
    required this.offset,
    required this.offsetEvidence,
    required this.offsetCorroboratedPages,
    required this.textLayerExisted,
    required this.elapsedMs,
    required this.stageMs,
    required this.warnings,
    required this.textLayerCharsSampled,
  });

  /// 输出文件（书签 + 内链，**没有文字层**——纯扫描件时）。
  final String outputPath;
  final int pageCount;

  /// 为了找目录页实际扫描了几页（低 dpi OCR）。
  final int pagesScanned;

  /// 其中真正做了 OCR 的页数（= [pagesScanned]；保留字段以便与完整流水线对齐）。
  final int pagesOcr;

  /// 这次实际用的扫描质量档（标题准不准由它决定）。
  final QuickScanQuality scanQuality;

  /// 这次实际用的 dpi：档位默认值，或者 `TOC_APP_QUICK_DPI` 覆盖后的值。
  ///
  /// 与 [scanQuality].dpi 不一致 = 有人用环境变量改了 dpi，界面要照实显示
  /// 这个数字（事后判断「标题为什么有错字」唯一可靠的线索）。
  final double scanDpi;

  /// 识别出的目录页（1-based 物理页）。
  final List<int> tocPages;

  /// 解析出的条目数（含目录页自身书签）。
  final int entryCount;

  /// 能定位到物理页的条目数。
  final int entriesWithPage;

  final int bookmarksWritten;
  final int linksWritten;
  final int linksSkippedAsDuplicate;

  /// 页码映射的可信度（快通道扫描件 = singlePageOffset）。
  final PageMapConfidence pageMapConfidence;

  /// 推算出来的恒定偏移（物理页 − 印刷页）；null = 没算出来。
  final int? offset;

  /// 偏移是怎么来的（人话，含具体页号），直接显示给用户。
  final String offsetEvidence;

  /// 有多少页的正文页码与这个偏移一致（0 = 纯单点，无任何印证）。
  final int offsetCorroboratedPages;

  /// 输入本来就有文字层（这时两个按钮都走快路径，不需要补文字层）。
  final bool textLayerExisted;

  final int elapsedMs;

  /// 各阶段耗时：'ocr' / 'bookmarks'。
  final Map<String, int> stageMs;

  final List<String> warnings;

  /// 输出文件抽查页的文字层字符数（纯扫描件的快通道结果应全为 0）。
  final List<int> textLayerCharsSampled;

  @override
  String toString() =>
      'QuickBookmarkResult(' + outputPath + ', pages=' + pageCount.toString() +
      ', scanned=' + pagesScanned.toString() +
      ', quality=' + scanQuality.name + '@' + scanDpi.toStringAsFixed(0) +
      ', bookmarks=' + bookmarksWritten.toString() +
      ', links=' + linksWritten.toString() +
      ', confidence=' + pageMapConfidence.wire +
      ', offset=' + (offset?.toString() ?? 'null') +
      ', ' + elapsedMs.toString() + 'ms)';
}

// ------------------------------------------------------------ 注入（后台 isolate）

/// 注入是同步 FFI 长任务（465 页要整份重存），必须离开 UI isolate：
/// 否则界面在注入的那几分钟里完全冻结，连「已用 xx 秒」都不刷新。
///
/// 进度与结果都走 SendPort（只发基本类型，不发送 InjectStats 实例）。
Future<InjectStats> _injectInBackground({
  required String inputPath,
  required String spansJsonPath,
  required String outputPath,
  required String? fontPath,
  required void Function(int done, int total) onProgress,
}) async {
  final ReceivePort port = ReceivePort();
  final Completer<InjectStats> done = Completer<InjectStats>();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn<List<Object?>>(
      _injectEntry,
      <Object?>[port.sendPort, inputPath, spansJsonPath, outputPath, fontPath],
      debugName: 'toc-inject',
    );
  } on Object {
    // 极端环境（不允许 spawn）退化为同步：进度会卡住，但结果仍正确。
    final stats = injectTextLayer(
      inputPath: inputPath,
      spansJson: spansJsonPath,
      outputPath: outputPath,
      fontPath: fontPath,
      onProgress: onProgress,
    );
    port.close();
    return stats;
  }

  port.listen((Object? message) {
    if (message is! Map) return;
    final kind = message['kind'];
    if (kind == 'progress') {
      final d = (message['done'] as num?)?.toInt() ?? 0;
      final t = (message['total'] as num?)?.toInt() ?? 0;
      if (t > 0) onProgress(d, t);
    } else if (kind == 'done') {
      if (!done.isCompleted) {
        done.complete(
          InjectStats(
            pagesTotal: (message['pagesTotal'] as num?)?.toInt() ?? 0,
            pagesStamped: (message['pagesStamped'] as num?)?.toInt() ?? 0,
            pagesSkipped: (message['pagesSkipped'] as num?)?.toInt() ?? 0,
            bytesIn: (message['bytesIn'] as num?)?.toInt() ?? 0,
            bytesOut: (message['bytesOut'] as num?)?.toInt() ?? 0,
            warnings: <String>[
              for (final w in (message['warnings'] as List? ?? const <Object?>[]))
                w.toString(),
            ],
            fontBytes: (message['fontBytes'] as num?)?.toInt() ?? 0,
            uniqueChars: (message['uniqueChars'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    } else if (kind == 'error') {
      if (!done.isCompleted) {
        done.completeError(
          StateError(message['message']?.toString() ?? '注入失败'),
          StackTrace.fromString(message['stack']?.toString() ?? ''),
        );
      }
    }
  });

  try {
    return await done.future;
  } finally {
    port.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

/// 后台 isolate 入口：只做注入，把页级进度与统计发回主 isolate。
void _injectEntry(List<Object?> args) {
  final SendPort port = args[0] as SendPort;
  final String inputPath = args[1] as String;
  final String spansJson = args[2] as String;
  final String outputPath = args[3] as String;
  final String? fontPath = args[4] as String?;
  try {
    final stats = injectTextLayer(
      inputPath: inputPath,
      spansJson: spansJson,
      outputPath: outputPath,
      fontPath: fontPath,
      onProgress: (int done, int total) => port.send(<String, Object?>{
        'kind': 'progress',
        'done': done,
        'total': total,
      }),
    );
    port.send(<String, Object?>{
      'kind': 'done',
      'pagesTotal': stats.pagesTotal,
      'pagesStamped': stats.pagesStamped,
      'pagesSkipped': stats.pagesSkipped,
      'bytesIn': stats.bytesIn,
      'bytesOut': stats.bytesOut,
      'fontBytes': stats.fontBytes,
      'uniqueChars': stats.uniqueChars,
      'warnings': stats.warnings,
    });
  } on Object catch (e, st) {
    port.send(<String, Object?>{
      'kind': 'error',
      'message': e.toString(),
      'stack': st.toString(),
    });
  }
}

/// 快通道：**只出书签 + 内链**（不写文字层），而且只处理用户指定的目录页。
///
/// 产品上已经没有「自动找目录页 / 自动标定页码」这条路（owner 的决定）：这里只
/// 做三件事 —— 按用户点名的页取坐标、解析条目、按用户填的差值换算页码。没指定
/// 目录页就抛 [TocPagesNotSpecifiedException]，绝不去猜；没填差值就只有标题。
Future<QuickBookmarkResult> runQuickBookmarkPipeline({
  required String inputPath,
  required String outputPath,
  QuickBookmarkOptions options = const QuickBookmarkOptions(),
  void Function(String status)? onProgress,
}) async {
  void report(String message) {
    try {
      onProgress?.call(message);
    } on Object {
      // 进度回调不该影响主流程。
    }
  }

  final Stopwatch totalSw = Stopwatch()..start();
  final List<int> tocPages = options.tocPageOverride ?? const <int>[];
  if (tocPages.isEmpty) {
    throw const TocPagesNotSpecifiedException();
  }
  if (options.bookHasNoToc) {
    throw const TocPagesNotSpecifiedException();
  }
  final double dpi = options.scanDpi;
  // 重活之前先问清楚「这个位置到底写不写得进去」：与完整流水线同一条预检，
  // 让「保存不了」在 OCR 之前就说出来，而不是等用户等了几十秒才听坏消息。
  report('预检输出位置：' + outputPath + ' …');
  try {
    await preflightOutput(inputPath: inputPath, outputPath: outputPath);
  } on Object catch (e) {
    throw QuickPipelineException('预检', e);
  }
  report(
    '只处理你指定的目录页 ' + tocPages.map((int p) => 'p' + p.toString()).join(',') + ' …',
  );
  final TocAddOptions addOptions = TocAddOptions(
    ocrMode: OcrMode.skipIfTextLayer,
    outlineMode: options.outlineMode,
    dpi: dpi,
    modelsDir: options.modelsDir,
    textLayerRatio: options.textLayerRatio,
    addTocSelfBookmark: options.addTocSelfBookmark,
    dedupeExistingLinks: options.dedupeExistingLinks,
    ortIntraThreads: options.ortIntraThreads,
    tocPageOverride: tocPages,
    pageOffsetDelta: options.pageOffsetDelta,
    pageOffsetDeltas: options.pageOffsetDeltas,
    onProgress: report,
  );
  final TocAddPreview preview = await previewTocAdd(inputPath, addOptions);
  final int ocrMs = totalSw.elapsedMilliseconds;
  final Stopwatch writeSw = Stopwatch()..start();
  final TocAddResult applied = await applyTocAdd(
    inputPath,
    outputPath,
    preview,
    addOptions,
  );
  final int writeMs = writeSw.elapsedMilliseconds;
  report(
    '快通道完成：书签 ' + applied.bookmarksWritten.toString() + ' 条、内链 ' +
        applied.linksWritten.toString() + ' 条，共 ' +
        (totalSw.elapsedMilliseconds / 1000).toStringAsFixed(1) + ' 秒。',
  );
  final int? delta = options.pageOffsetDelta;
  final List<int> deltas = options.pageOffsetDeltas ??
      (delta == null ? <int>[] : <int>[delta]);
  final bool multiRun = deltas.length >= 2;
  return QuickBookmarkResult(
    outputPath: applied.outputPath,
    pageCount: preview.pageCount,
    pagesScanned: tocPages.length,
    pagesOcr: preview.spansSource == 'ocr' ? tocPages.length : 0,
    scanQuality: options.quality,
    scanDpi: dpi,
    tocPages: preview.tocPages,
    entryCount: preview.entryCount,
    entriesWithPage: preview.entriesWithPage,
    bookmarksWritten: applied.bookmarksWritten,
    linksWritten: applied.linksWritten,
    linksSkippedAsDuplicate: applied.linksSkippedAsDuplicate,
    pageMapConfidence: deltas.isEmpty
        ? PageMapConfidence.none
        : PageMapConfidence.singlePageOffset,
    offset: preview.offset,
    offsetEvidence: deltas.isEmpty
        ? '没填页码差值：书签只写标题，不跳页'
        : multiRun
            ? '按你填的 ' + deltas.length.toString() +
                ' 段差值（' + deltas.join('、') +
                '）换算：印刷页码回落时切到下一段，纯规则不探测'
            : '按你填的差值 ' + deltas.first.toString() +
                ' 换算（纯加法，不做任何推算）',
    offsetCorroboratedPages: preview.entriesWithPage,
    textLayerExisted: preview.pagesWithTextLayer > 0,
    elapsedMs: totalSw.elapsedMilliseconds,
    stageMs: <String, int>{'ocr': ocrMs, 'bookmarks': writeMs},
    warnings: <String>[...preview.warnings, ...applied.warnings],
    textLayerCharsSampled: const <int>[],
  );
}

final RegExp _wholeFolio = RegExp(r'^[0-9]{1,4}$');

/// 装饰符夹住的页码：`·22·`、`- 20 •`（页眉里页码与 running head 粘连的形态）。
final RegExp _decoratedFolio = RegExp(
  r'(?<![0-9.．])[·•・．.-—–_|]\s*([0-9]{1,4})(?![0-9])\s*'
  r'[·•・．.-—–_|](?![·•・．.-—–_|]?\s*[0-9])',
);

final RegExp _hasLetter = RegExp(r'[\u4e00-\u9fa5A-Za-z]');

/// 全角数字转半角（OCR 有时输出 ０-９）。
String _normalizeDigits(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      buffer.writeCharCode(rune - 0xFF10 + 0x30);
    } else if (rune >= 0x0660 && rune <= 0x0669) {
      buffer.writeCharCode(rune - 0x0660 + 0x30);
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// 从一块文字里抠出页码；抠不到返回 null。
///
/// 三档，与 toc_page_map.dart 的候选口径一致（但这里一页只取一个读数）：
///   1. 整块都是数字；
///   2. 装饰符夹住的数字（`·22·癌症的分子基础`）；
///   3. 页码与 running head 粘连：奇数页取最右、偶数页取最左的 1-4 位数字。
int? _parseFolio(String text, {required int pdfPage}) {
  final t = _normalizeDigits(text).trim();
  if (t.isEmpty || t.length > 60) {
    return null;
  }
  if (_wholeFolio.hasMatch(t)) {
    final v = int.tryParse(t);
    return (v != null && v > 0) ? v : null;
  }
  final decorated = _decoratedFolio.firstMatch(t);
  if (decorated != null) {
    final v = int.tryParse(decorated.group(1)!);
    if (v != null && v > 0) {
      return v;
    }
  }
  if (_hasLetter.hasMatch(t)) {
    final m = pdfPage.isOdd
        ? RegExp(r'([0-9]{1,4})$').firstMatch(t)
        : RegExp(r'^([0-9]{1,4})').firstMatch(t);
    if (m != null) {
      final v = int.tryParse(m.group(1)!);
      if (v != null && v > 0) {
        return v;
      }
    }
  }
  return null;
}

/// 每页读一个页脚/页眉页码：返回 (1-based 物理页, 印刷页码)。
///
/// 只认上下两条窄带（页面下部 7% / 上部 10%），因为正文里的数字（公式、图号、
/// 脚注）不是页码。同一页多个候选时取**最靠边**的那个：页码永远贴在纸边。
List<({int pdfPage, int printed})> readFolioNumbers(
  List<Object?> spansByPage, {
  required double dpi,
}) {
  final out = <({int pdfPage, int printed})>[];
  for (var i = 0; i < spansByPage.length; i++) {
    final page = spansByPage[i];
    if (page is! Map) {
      continue;
    }
    final spans = page['spans'];
    if (spans is! List || spans.isEmpty) {
      continue;
    }
    final heightPt = _pageHeightPt(page);
    if (heightPt <= 0) {
      continue;
    }
    // page dict 的几何是 pt；bbox_px 是像素 —— 窄带判断统一用像素。
    final heightPx = heightPt * dpi / 72.0;
    final bottom = <(double y, int printed)>[];
    final top = <(double y, int printed)>[];
    for (final s in spans) {
      if (s is! Map) {
        continue;
      }
      final text = s['text']?.toString() ?? '';
      final bbox = s['bbox_px'];
      if (text.isEmpty || bbox is! List || bbox.length < 4) {
        continue;
      }
      final y0 = (bbox[1] as num).toDouble();
      final y1 = (bbox[3] as num).toDouble();
      final value = _parseFolio(text, pdfPage: i + 1);
      if (value == null) {
        continue;
      }
      if (y1 >= heightPx * 0.93) {
        bottom.add((y1, value));
      } else if (y0 <= heightPx * 0.10) {
        top.add((y0, value));
      }
    }
    if (bottom.isNotEmpty) {
      bottom.sort((a, b) => b.$1.compareTo(a.$1));
      out.add((pdfPage: i + 1, printed: bottom.first.$2));
    } else if (top.isNotEmpty) {
      top.sort((a, b) => a.$1.compareTo(b.$1));
      out.add((pdfPage: i + 1, printed: top.first.$2));
    }
  }
  return out;
}

double _pageHeightPt(Map page) {
  final media = page['media_box'];
  if (media is List && media.length >= 4) {
    final h = ((media[3] as num) - (media[1] as num)).toDouble();
    if (h > 0) {
      return h;
    }
  }
  final display = page['display'];
  if (display is Map) {
    final h = (display['height_pt'] as num?)?.toDouble();
    if (h != null && h > 0) {
      return h;
    }
  }
  return 0;
}
