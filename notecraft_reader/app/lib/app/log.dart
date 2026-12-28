// Notecraft · 本地日志与崩溃面包屑
//
// 为什么需要它：桌面版由 `start notecraft.exe` 启动，那个进程**没有控制台**，
// Flutter 的 stdout / stderr 没有任何接收者。于是 debugPrint 看不到、异常不弹窗、
// release 下连红屏都没有 —— 用户报「用笔一画就卡死」时，我们这边一条痕迹都没有。
//
// 所以日志必须**自己落盘**，并且崩溃瞬间要把最近的用户操作一起写下去
// （「面包屑」），否则只有一条孤零零的报错，不知道用户之前点了什么。
//
// 三条设计取舍都不是随便定的：
//   · 落盘位置用 %APPDATA%\notecraft\logs。**不写安装目录**：将来装进
//     C:\Program Files 会因权限写失败。
//   · 单文件 2 MB、留最近 5 个：不轮转的话跑一晚上能写出几个 G。
//   · 双写：debug 模式照旧进控制台（flutter run 时看得到），release 只落盘。
//
// 零外部依赖，只用 dart:io。Sentry 那类是**发布期**工具（要 DSN、符号映射、
// 把日志送第三方），现在就上属纯负担。

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 日志级别。顺序有意义：低于 [Log.minLevel] 的不落盘。
enum LogLevel { debug, info, warn, error }

/// 最近 200 条「用户做了什么」的环形缓冲。
///
/// 崩溃时一起冲进日志 —— 有了它，一条报错才能读出上下文
/// （「他刚切了主题、然后笔画了一下」）。200 条足够覆盖一次操作链。
class Breadcrumbs {
  Breadcrumbs({this.capacity = 200});

  final int capacity;
  final Queue<String> _lines = Queue<String>();

  void add(String what) {
    _lines.addLast('${_hhmmss(DateTime.now())}  $what');
    while (_lines.length > capacity) {
      _lines.removeFirst();
    }
  }

  List<String> snapshot() => List<String>.of(_lines);

  void clear() => _lines.clear();
}

/// 全局日志服务。一个进程一份：[Log.init] 在 main 里调一次。
class Log {
  Log._();

  static final Log instance = Log._();

  bool _ready = false;
  File? _file;
  int _bytes = 0;

  /// 单文件上限 2 MB。
  static const int maxBytes = 2 * 1024 * 1024;

  /// 保留几个历史文件。
  static const int keepFiles = 5;

  /// 低于这个级别的不落盘。
  ///
  /// **默认全记**：日志本来就是「出事才打开」的诊断工具（NC_LOG=1），既然开了，
  /// 就不该把 debug 行滤掉 —— 之前 release 下这里是 info，于是笔的 down/move
  /// 全是 debug，一条都没落盘，排查时看着像「墨层根本没收到指针」，误导过一轮。
  /// 磁盘占用由轮转（2 MB × 5）兜住，不需要靠调高级别来省。
  LogLevel minLevel = LogLevel.debug;

  final Breadcrumbs crumbs = Breadcrumbs();

  /// 绕过 Picture 缓存的诊断开关（环境变量 NC_NOCACHE=1）。
  ///
  /// 存在的唯一目的：把「切主题字色不对」定位到「缓存命中了旧 Picture」还是
  /// 「渲染出来的颜色就是错的」。开着时每帧重录整页，会明显变慢 —— 只用来
  /// A/B 对照，不要常开。
  bool noPictureCache = false;

  /// 日志目录绝对路径（init 之后可用）。
  String? dirPath;

  /// 日志文件绝对路径。
  String? get logPath => _file?.path;

  /// 日志总开关。默认**关**。
  ///
  /// 为什么要有个开关：用户是双击桌面快捷方式来用的，他不该因为「我在排查一个
  /// bug」而永久在机器上留一份日志。所以：
  ///   · 默认不落盘（`debugPrint` 仍在 debug 构建里输出，flutter run 照常看得到）；
  ///   · 要排查时设环境变量 `NC_LOG=1` 再启动，日志就写到 exe 同目录的 logs\。
  /// 这样「平时干净」与「出事能查」两头都占住，而不是二选一。
  static bool get enabled => _enabled;
  static bool _enabled = false;
  static final bool _layoutTraceEnabled =
      Platform.environment['NC_TRACE_LAYOUT'] == '1';

  /// 高频排版逐元素诊断只在显式 trace 模式写盘，避免 NC_LOG 启用时拖慢全书排版。
  void layoutTrace(String tag, String message) {
    if (_layoutTraceEnabled) info(tag, message);
  }

  /// 初始化：建目录、开文件、写启动横幅。**幂等**。
  ///
  /// [force] 为 true 时无视开关强制开启（测试用）。
  static Future<void> init({String? dir, bool force = false}) async {
    final Log l = instance;
    if (l._ready) return;
    // 开关判定：环境变量优先，其次是显式 force。
    if (!force) {
      final String? flag = Platform.environment['NC_LOG'];
      _enabled = flag == '1' || flag == 'true';
      if (!_enabled) {
        // 关着就什么都不做：连目录都不建，机器上不留任何东西。
        debugPrint('[log] 未开启（设 NC_LOG=1 可开启落盘）');
        return;
      }
    } else {
      _enabled = true;
    }
    try {
      final Directory d = dir != null ? Directory(dir) : await _defaultLogDir();
      // 先记一条「我准备写这里」到回退文件：如果下面的 createSync 挂掉，
      // 至少知道它选了哪个路径（这一步本身也可能失败，忽略即可）。
      if (!d.existsSync()) d.createSync(recursive: true);
      l.dirPath = d.path;
      final File f = File('${d.path}${Platform.pathSeparator}notecraft.log');
      // 追加而不是覆盖：前面几次运行的痕迹要留着。
      if (f.existsSync()) l._bytes = f.lengthSync();
      l._file = f;
      l._ready = true;
      l.info('log', '===== 启动 pid=$pid ${Platform.operatingSystem} =====');
      l.info('log', 'exe=${Platform.resolvedExecutable}');
      l.info('log', 'dir=${d.path}');
      l.info('log', 'logPath=${f.path} bytes=${l._bytes}');
    } catch (e, st) {
      // 初始化失败必须留下证据：release 下 debugPrint 没人接，等于静默失败。
      // 退路是 exe 同目录（那是唯一一定可写的地方之一），实在不行还有系统临时目录。
      debugPrint('[log] 初始化失败：$e');
      _writeFallback('init 失败：$e\n$st');
    }
  }

  /// 启动阶段（连绑定都没起来）就失败时的证据落点。
  ///
  /// 单独一个入口而不是复用 [_writeFallback]：这条要能被 main 的第一层
  /// try/catch 直接调用，且**不依赖** [init] 是否跑过。
  static void writeStartupFailure(Object error, StackTrace stack) {
    debugPrint('[log] 启动失败：$error');
    _writeFallback('启动失败：$error\n$stack');
  }

  /// 初始化失败时的证据落点：依次尝试 exe 目录、系统临时目录。
  ///
  /// 存在的理由：日志初始化本身失败时，如果不写点什么，release 版就完全静默 ——
  /// 我们只会看到「日志没出现」，却不知道为什么。
  static void _writeFallback(String text) {
    final String stamp = DateTime.now().toIso8601String();
    for (final String dir in <String>[
      _exeDir() ?? '',
      Directory.systemTemp.path,
    ]) {
      if (dir.isEmpty) continue;
      try {
        File('$dir${Platform.pathSeparator}notecraft-log-error.txt')
            .writeAsStringSync(
              '$stamp $text\n',
              mode: FileMode.append,
              flush: true,
            );
        return;
      } catch (_) {
        // 换下一个候选位置。
      }
    }
  }

  /// exe 所在目录；取不到返回 null。
  static String? _exeDir() {
    try {
      final String exe = Platform.resolvedExecutable;
      final int i = exe.lastIndexOf(Platform.pathSeparator);
      return i <= 0 ? null : exe.substring(0, i);
    } catch (_) {
      return null;
    }
  }

  /// 默认日志目录。
  ///
  /// **首选 exe 同目录**：这是唯一一个「一定可写、且不需要任何插件」的位置 ——
  /// 实测在 Flutter release 进程里 `Platform.environment['APPDATA']` 取不到值
  /// （环境块没被继承），于是按 APPDATA 建目录会静默失败，日志一条都不落。
  ///
  /// 次选 %APPDATA%（若环境变量确实有值），末选系统临时目录。
  /// 将来真要装进 C:\Program Files，这里会退到 APPDATA —— 那时应该换成
  /// path_provider 的 getApplicationSupportDirectory()，因为 exe 目录不可写。
  static Future<Directory> _defaultLogDir() async {
    final String? exe = _exeDir();
    if (exe != null && exe.isNotEmpty) {
      final Directory d = Directory('$exe${Platform.pathSeparator}logs');
      // 先试着建一下：建不成才往下退，而不是把失败留给调用方。
      try {
        if (!d.existsSync()) d.createSync(recursive: true);
        return d;
      } catch (_) {
        // 落到下一个候选。
      }
    }
    final Map<String, String> env = Platform.environment;
    final String? base = env['APPDATA'] ?? env['LOCALAPPDATA'];
    if (base != null && base.isNotEmpty) {
      return Directory(
        '$base${Platform.pathSeparator}notecraft'
        '${Platform.pathSeparator}logs',
      );
    }
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}notecraft-logs',
    );
  }

  void log(LogLevel level, String tag, String message) {
    if (!_ready) return;
    if (level.index < minLevel.index) return;
    final String line =
        '${_hhmmss(DateTime.now())} '
        '[${level.name.toUpperCase().padRight(5)}] [$tag] $message';
    debugPrint(line);
    _append(line);
  }

  void debug(String tag, String message) => log(LogLevel.debug, tag, message);
  void info(String tag, String message) => log(LogLevel.info, tag, message);
  void warn(String tag, String message) => log(LogLevel.warn, tag, message);

  void error(String tag, String message, [Object? err, StackTrace? st]) {
    log(LogLevel.error, tag, err == null ? message : '$message | $err');
    if (st != null) _append(st.toString());
  }

  /// 记一条面包屑（只进环形缓冲，**不**立即落盘：否则刷屏会掩盖真报错）。
  void crumb(String what) => crumbs.add(what);

  /// 把当前面包屑全部写进日志（崩溃时调用）。
  void dumpCrumbs(String reason) {
    final List<String> all = crumbs.snapshot();
    _append('----- 面包屑（$reason，共 ${all.length} 条）-----');
    for (final String l in all) {
      _append(l);
    }
    _append('----- 面包屑结束 -----');
    // 面包屑只在崩溃路径写：这里必须同步刷下去，不能等定时器。
    flushNow();
  }

  /// 待落盘的整行（含换行），按批写出。
  ///
  /// **为什么不是逐条同步写**：writeAsStringSync(flush: true) 在 Surface 上实测
  /// 4.2 ms/行（不 flush 的缓冲写 0.315 ms）。热路径（拖动每帧的 LAYOUT-HIT /
  /// PDF-OVERLAY、按下时的 GATE-DOWN…）一次手势就是 13–17 行，等于 55–71 ms 的
  /// UI 线程占用 —— 触摸 move 被合并、VelocityTracker 拿不到 3 个样本、惯性消失。
  /// 也就是说：同步日志把「被测量的现象」改掉了。这一条必须先修，否则任何滚动 /
  /// 手势的测量都不可信。
  ///
  /// 落盘策略：攒到 _flushIntervalMs 或攒够 _flushBatchLines 行就批量写一次
  /// （不带 flush，交给系统缓冲）；崩溃 / 面包屑走 flushNow() 同步刷盘。
  final List<String> _pending = <String>[];
  Timer? _flushTimer;
  static const int _flushIntervalMs = 300;
  static const int _flushBatchLines = 400;

  void _append(String text) {
    if (!_ready || _file == null) return;
    _pending.add(text);
    if (_pending.length >= _flushBatchLines) {
      _flush();
      return;
    }
    _flushTimer ??= Timer(
      const Duration(milliseconds: _flushIntervalMs),
      _flush,
    );
  }

  void _flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return;
    final File? f = _file;
    if (!_ready || f == null) {
      _pending.clear();
      return;
    }
    final String buf = _pending.map((String l) => '$l\n').join();
    _pending.clear();
    try {
      f.writeAsStringSync(buf, mode: FileMode.append);
      _bytes += buf.length;
      if (_bytes >= maxBytes) _rotate();
    } catch (_) {
      // 写日志失败不能引发二次崩溃。
    }
  }

  /// 把待落盘的行立刻同步刷下去。崩溃那一刻进程可能立刻就没，只能同步。
  void flushNow() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return;
    final File? f = _file;
    if (!_ready || f == null) {
      _pending.clear();
      return;
    }
    final String buf = _pending.map((String l) => '$l\n').join();
    _pending.clear();
    try {
      f.writeAsStringSync(buf, mode: FileMode.append, flush: true);
      _bytes += buf.length;
      if (_bytes >= maxBytes) _rotate();
    } catch (_) {}
  }

  /// 轮转：notecraft.log → .1 → .2 …，超过 [keepFiles] 的删掉。
  void _rotate() {
    try {
      final String base = _file!.path;
      final File oldest = File('$base.$keepFiles');
      if (oldest.existsSync()) oldest.deleteSync();
      for (int i = keepFiles - 1; i >= 1; i--) {
        final File from = File('$base.$i');
        if (from.existsSync()) from.renameSync('$base.${i + 1}');
      }
      if (_file!.existsSync()) _file!.renameSync('$base.1');
      _file = File(base);
      _bytes = 0;
      info('log', '日志轮转（${maxBytes ~/ 1024} KB）');
    } catch (_) {}
  }

  /// 装两类异常钩子。**两类都要**，只装一个另一个照样漏：
  ///   · PlatformDispatcher.onError —— 异步未捕获（Future / Timer / Isolate）
  ///   · FlutterError.onError —— 框架与构建期（build 里抛、布局溢出、setState after dispose）
  /// 装异常钩子。**即使日志关闭也要装**：
  ///
  /// 关掉的只是「落盘」，不是「捕获」。debug 构建下 debugPrint 仍会输出，
  /// `flutter run` 照常看得到；release 关日志时钩子仍然阻止异常直接 terminate
  /// 进程（返回 false = 已处理）。
  static void installErrorHandlers() {
    final Log l = instance;
    final FlutterExceptionHandler? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      l.error(
        'flutter',
        details.exceptionAsString(),
        details.exception,
        details.stack,
      );
      l.dumpCrumbs('框架异常');
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      l.error('async', '未捕获的异步异常', error, stack);
      l.dumpCrumbs('异步异常');
      // false = 已处理，别再抛给默认处理器（那会 terminate 进程）。
      return false;
    };
  }

  /// 退出前收尾：正常关闭时的最后状态往往最有用。
  void shutdown(String reason) {
    if (!_ready) return;
    dumpCrumbs(reason);
    info('log', '===== 退出（$reason）=====');
  }
}

/// hh:mm:ss.SSS，日志行前缀。
String _hhmmss(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}:'
    '${t.second.toString().padLeft(2, '0')}.'
    '${t.millisecond.toString().padLeft(3, '0')}';
