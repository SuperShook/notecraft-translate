// Notecraft · 库持久化（桌面版：真的读写磁盘）
//
// 把整个库序列化成一份 library.json，落在一个「当前进程写得进去」的目录里。
// 网页版看到的是 library_file_stub.dart，两边 API 完全一致。
//
// ── 为什么是「脏检测轮询」而不是「每个写方法挂钩子」 ─────────────────────
//
// 库的写操作有 38 个 LibraryService 方法、app 侧还有 29 处调用点，其中
// demo/library_window.dart 里有三处**绕过 library_data 的包装函数直接调
// hub.svc.***。逐方法挂钩子的意思是「每一个写入口都要记得通知存储层」——
// 漏一个不会报错，只会静默丢数据，而且要等用户下次开机才发现。
//
// 所以反过来做：定时把当前库整体编码成字符串，与「上次存盘的内容」比对，
// 不同才写。库是全量对象，任何一条改动都会体现在这个字符串里，**没有
// 「漏挂」这种失败模式**。
//
// 代价：每个 tick 做一次全量序列化。当前规模（11 本笔记本 / 36 本书 /
// 12 张卡片）是微秒级，1.2 秒一次完全无感。这个取舍的失效点在两个地方：
//   * 库长到几千本笔记本、单次序列化进到几十毫秒 —— 那时轮询会吃掉帧预算；
//   * 换 SQLite 那天 —— 增量写本来就是 SQLite 的强项，钩子方案反而更自然。
// 到那时再把这里换成「写方法显式标脏 + 只序列化变动的实体」。
//
// ── 为什么落盘目录要探测，而不是写死 %APPDATA% ─────────────────────────
//
// 这个项目实际会遇到「进程是低完整性、写不了 %APPDATA%」的情况（仓库整棵树
// 带低完整性标签）。写死一个目录的后果是启动时抛异常或静默不保存，而正确
// 的降级是「换一个写得进去的目录」。所以按「用户数据目录 → exe 同级 →
// 当前目录」的顺序试，第一个能建、能写探针文件的就是它。全失败 ⇒ 本次运行
// 不持久化，但绝不抛异常、绝不拖慢启动。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:notecraft_core/notecraft_core.dart';

class LibraryFile {
  LibraryFile._();

  static const String _fileName = 'library.json';
  static const String _bakSuffix = '.bak';
  static const String _tmpSuffix = '.tmp';

  /// 轮询间隔。1.2 秒是「用户敲完一句话的停顿」与「一次全量序列化的成本」
  /// 之间的折中：再密就是白烧 CPU，再疏用户切出去杀进程时丢的就多了。
  static const Duration _pollInterval = Duration(milliseconds: 1200);

  /// 选定的落盘目录。null 且 [_probed] 为真 = 探测过且全失败。
  static String? _dir;
  static bool _probed = false;

  /// 测试用：强制目录。null = 走真实探测。
  static String? _forcedDir;

  static String? _lastError;

  /// 上一次**写成功**的时刻。从来没写过就是 null（「没有新改动不写盘」，
  /// 所以启动后一直没动过库时它是 null，不是「坏了」）。
  static DateTime? _lastSavedAt;

  static Library Function()? _getLibrary;

  /// 上一次「已经存到盘上」的库的快照。脏检测就是拿当前快照跟它比。
  static String? _lastSaved;

  static Timer? _timer;

  /// 写操作串行链。两次写交错会把 .tmp / .bak / 主文件三者的顺序搅乱，
  /// 轻则备份里是半截内容，重则主文件消失。
  ///
  /// 元素是「这次写成功没有」。失败**不会**让链变成 rejected —— 一个
  /// rejected 的链会让之后每一次写都连带失败，磁盘短暂被占用就会变成
  /// 永久不保存（见 _enqueue 里的 catchError）。
  static Future<bool> _chain = Future<bool>.value(true);

  /// 已经排进链、还没落定的那份快照。用来挡住「同一个内容被排两次」：
  /// 定时器 tick 与 flush 撞在一起时，两边都会看到差异。
  static String? _inFlight;

  /// 测试用：注入写盘失败。
  static bool _forcedFail = false;

  static int _writeCount = 0;

  static String get _sep => Platform.pathSeparator;

  /// 库文件路径。探测失败时为 null（界面据此显示「本次不保存」）。
  static String? get path {
    final String? dir = _ensureDir();
    return dir == null ? null : '$dir$_sep$_fileName';
  }

  static String? get lastError => _lastError;

  /// 是否已经接上「当前库」并开始轮询脏检测。main.dart 启动时接一次；
  /// 没接上（网页版、或还没走到那一步）时界面显示「未启用」。
  static bool get attached => _getLibrary != null;

  /// 上一次写盘成功的时刻。见 [_lastSavedAt]。
  static DateTime? get lastSavedAt => _lastSavedAt;

  /// 本次运行里成功写盘的次数。设置窗拿它区分「这一下真的写了」与
  /// 「没有待写的改动」（后者不是失败，flush 会直接返回）。
  static int get writeCount => _writeCount;

  // ───────────────────────────────────────────────────────────────────────
  // 目录探测
  // ───────────────────────────────────────────────────────────────────────

  static String? _ensureDir() {
    if (_dir != null) return _dir;
    if (_probed) return null;
    _probed = true;

    final String? forced = _forcedDir;
    if (forced != null) {
      if (_probe(forced)) {
        _dir = forced;
        return _dir;
      }
      _lastError = '指定的库目录不可写：$forced';
      return null;
    }

    final List<String> candidates = <String>[];
    final String? appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      candidates.add('$appData${_sep}Notecraft');
    }
    // exe 同级：安装到只读目录时会失败，但这是「绿色版」最自然的位置。
    candidates.add(
      '${File(Platform.resolvedExecutable).parent.path}${_sep}notecraft-data',
    );
    candidates.add('${Directory.current.path}${_sep}notecraft-data');

    for (final String d in candidates) {
      if (_probe(d)) {
        _dir = d;
        return _dir;
      }
    }
    _lastError = '没有可写的库目录，本次运行不保存：${candidates.join(' / ')}';
    return null;
  }

  /// 建目录 + 写一个探针文件再删掉。
  ///
  /// 只 create 不写探针是不够的：目录可能存在但只读（create 对已存在目录
  /// 不报错），真正的失败要到第一次存盘才暴露 —— 那时用户的改动已经丢了。
  static bool _probe(String dir) {
    try {
      Directory(dir).createSync(recursive: true);
      final File probe = File('$dir$_sep.notecraft-probe');
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _mainPath(String dir) => '$dir$_sep$_fileName';
  static String _bakPath(String dir) => '$dir$_sep$_fileName$_bakSuffix';
  static String _tmpPath(String dir) => '$dir$_sep$_fileName$_tmpSuffix';

  // ───────────────────────────────────────────────────────────────────────
  // 读
  // ───────────────────────────────────────────────────────────────────────

  /// 读库。任何情况下都不抛 —— 读不到就返回 null，调用方从种子重建。
  ///
  /// 顺序：主文件 → （主文件坏了就改名留证）→ 备份 → null。
  /// 主文件坏了必须**改名而不是删除**：那是用户全部笔记的最后一份现场，
  /// 删掉就等于把「一次解析 bug」升级成「数据永久丢失」。
  static Future<Library?> load() async {
    final String? dir = _ensureDir();
    if (dir == null) return null;

    final File main = File(_mainPath(dir));
    final Library? primary = await _readOne(main);
    if (primary != null) return primary;

    if (await _exists(main)) {
      final String stamp = DateTime.now().millisecondsSinceEpoch.toString();
      try {
        main.renameSync('${main.path}.corrupt-$stamp');
        _lastError = '库文件解析失败，已留证为 ${main.path}.corrupt-$stamp';
      } catch (_) {
        // 留证是 best effort：文件被别的进程独占时改不动名，
        // 但「启动不了」比「没留下坏文件」严重得多。
      }
    }

    final Library? fallback = await _readOne(File(_bakPath(dir)));
    if (fallback != null) {
      _lastError ??= '主库文件不可用，已从备份恢复';
      return fallback;
    }
    return null;
  }

  static Future<bool> _exists(File f) async {
    try {
      return f.existsSync();
    } catch (_) {
      return false;
    }
  }

  static Future<Library?> _readOne(File f) async {
    try {
      if (!f.existsSync()) return null;
      final Object? raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map<String, dynamic>) {
        _lastError = '${f.path} 不是一个 JSON 对象';
        return null;
      }
      return LibraryCodec.decode(raw);
    } catch (e) {
      _lastError = '读 ${f.path} 失败：$e';
      return null;
    }
  }

  // ───────────────────────────────────────────────────────────────────────
  // 写
  // ───────────────────────────────────────────────────────────────────────

  /// 把一次写排进串行链。返回「这次写成功了没有」。
  static Future<bool> _enqueue(Library lib) {
    final String? dir = _ensureDir();
    if (dir == null) return Future<bool>.value(false);
    final Future<bool> next = _chain.then((_) => _writeNow(lib, dir));
    // _writeNow 自己 catch 了全部异常，这里的 catchError 只是保险：万一
    // 有同步抛出的意外，链子也必须停在「已知的失败」上，不能变成 rejected。
    _chain = next.catchError((Object _) => false);
    return _chain;
  }

  /// 原子写：先写 .tmp，再把主文件降级成 .bak，最后把 .tmp 顶上主文件位。
  ///
  /// 为什么不能直接覆盖主文件：写到一半断电，主文件就是半截 JSON ——
  /// 下次启动既读不出库，也没有备份可退。先落 .tmp 保证了「主文件永远是
  /// 一份完整的旧版或一份完整的新版」，不存在中间态。
  ///
  /// 为什么是「先删 .bak 再 rename」而不是「直接 rename 覆盖 .bak」：
  /// Windows 上 File.rename 覆盖已存在的目标会失败（POSIX 才允许）。
  ///
  /// 这里的读写用**同步**版本（`writeAsStringSync` / `renameSync` …）而不是
  /// await 版，有两个理由：编解码本来就在 UI 线程上同步做完了（`jsonEncode`
  /// 就在下面），真正省下的只有几毫秒的文件系统调用；而异步版有个硬伤 ——
  /// widget 测试跑在 fake async 里，**它不推进真实文件 I/O 的完成回调**，
  /// 于是「点保存 → 等写盘 → 更新界面」这条链在测试里永远停在半路，
  /// 保存按钮就成了没法验证的代码。同步版既让结果在同一帧里可见
  /// （设置窗的「立即保存」要的正是这个），也让整层在 widget 测试里可驱动。
  static Future<bool> _writeNow(Library lib, String dir) async {
    final File main = File(_mainPath(dir));
    final File bak = File(_bakPath(dir));
    final File tmp = File(_tmpPath(dir));
    try {
      if (_forcedFail) throw StateError('测试注入的写盘失败');
      final String blob = jsonEncode(LibraryCodec.encode(lib));
      tmp.writeAsStringSync(blob, flush: true);
      if (bak.existsSync()) bak.deleteSync();
      if (main.existsSync()) main.renameSync(bak.path);
      tmp.renameSync(main.path);
      _writeCount++;
      _lastError = null;
      _lastSavedAt = DateTime.now();
      return true;
    } catch (e) {
      // 丢一次存盘不该让软件崩，所以这里只记一句人话、不抛。但**必须**
      // 把失败告诉调用方：调用方据此决定不推进基线，下一个 tick 才会重新
      // 看到差异并重试。吞掉返回值就等于把「一次性的磁盘占用」变成
      // 「改动永久丢失」—— 那正是这套设计最想防的事。
      _lastError = '写 ${main.path} 失败：$e';
      return false;
    }
  }

  // ───────────────────────────────────────────────────────────────────────
  // 脏检测轮询
  // ───────────────────────────────────────────────────────────────────────

  /// 接上「当前库」并开始轮询。
  ///
  /// **启动时不写盘**：把当前快照直接记成「已保存」，于是只有真的改过才会
  /// 触发第一次写。否则每开一次软件就白写一次，还会把 .bak 冲成同一个版本，
  /// 备份就失去意义了。
  static void attach(Library Function() getLibrary) {
    _getLibrary = getLibrary;
    _timer?.cancel();
    // 写链换成**当前 zone** 里的新对象。Dart 的 Future 会记下自己出生的
    // zone，之后 await 它时推进 microtask 用的还是那个 zone —— 上一轮
    // 测试留下的 Future 属于一个已经拆掉的 fake-async zone，谁也不会再推进
    // 它的 microtask，await 它就等于永久挂起（症状：第二次测试里点保存，
    // 界面永远停在「写盘中」）。真实运行里 attach 只在启动调一次，这里没有代价。
    _chain = Future<bool>.value(false);
    _lastSaved = _snapshot(getLibrary());
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(_tick()));
  }

  static Future<void> _tick() async {
    final Library Function()? get = _getLibrary;
    if (get == null) return;
    final Library lib = get();
    final String? now = _snapshot(lib);
    if (now == null) return;
    await _writeIfDirty(lib, now);
  }

  /// 脏检测的唯一执行点：内容与「上次存盘」不同就写，**写成功了才推进基线**。
  ///
  /// 顺序是这里的关键。若先推进 _lastSaved 再写，一旦写失败（文件被杀软 /
  /// 同步盘独占、磁盘满、进程低完整性），基线已经等于新内容，下一个 tick
  /// 比对会认为「没变」而直接返回 —— 改动再也不会重试，用户看不到任何报错。
  /// 反过来「成功才推进」，失败就停在旧基线上，下一个 tick 自然重试。
  ///
  /// 重试不会把写请求堆起来：_chain 是串行的，_inFlight 又挡住了同一份
  /// 内容的重复排队，所以任意时刻最多只有「一份待写的内容」在链上。
  static Future<void> _writeIfDirty(Library lib, String now) async {
    if (now == _lastSaved) return;
    if (now == _inFlight) return;
    _inFlight = now;
    final bool ok = await _enqueue(lib);
    if (_inFlight == now) _inFlight = null;
    if (ok) _lastSaved = now;
  }

  /// 把库编码成一个字符串。失败返回 null（编码失败不该让轮询炸掉）。
  static String? _snapshot(Library lib) {
    try {
      return jsonEncode(LibraryCodec.encode(lib));
    } catch (e) {
      _lastError = '序列化库失败：$e';
      return null;
    }
  }

  /// 立刻做一次脏检测并等写链走完。给「关窗前」和测试用。
  static Future<void> flush() async {
    final Library Function()? get = _getLibrary;
    if (get != null) {
      final Library lib = get();
      final String? now = _snapshot(lib);
      if (now != null) await _writeIfDirty(lib, now);
    }
    await _chain;
  }

  // ───────────────────────────────────────────────────────────────────────
  // 测试钩子
  // ───────────────────────────────────────────────────────────────────────

  /// 把落盘目录钉到临时目录，避免测试碰到用户真实的库文件。
  /// 传 null 复位，下一次访问重新走真实探测。
  @visibleForTesting
  static void overrideDirectoryForTest(String? dir) {
    _forcedDir = dir;
    _dir = null;
    _probed = false;
    _lastError = null;
    _lastSaved = null;
    _lastSavedAt = null;
  }

  /// 停掉轮询。测试的 tearDown 必须调 —— 定时器活过测试会让
  /// flutter test 报「A Timer is still pending」。
  @visibleForTesting
  static void detachForTest() {
    _timer?.cancel();
    _timer = null;
    _getLibrary = null;
    _lastSaved = null;
    _inFlight = null;
    _forcedFail = false;
    _lastSavedAt = null;
    // 同上：别把属于上一轮 zone 的写链留给下一次 attach 之前的时间。
    _chain = Future<bool>.value(false);
  }

  /// 让接下来的写全部失败，用来验「写失败不丢改动、下次成功补上」。
  /// 传 false 复位。
  @visibleForTesting
  static void failWritesForTest(bool fail) {
    _forcedFail = fail;
  }

  /// 成功落盘的次数。脏检测的「不改就不写」靠它钉住。
  @visibleForTesting
  static int get writeCountForTest => _writeCount;

  @visibleForTesting
  static void resetWriteCountForTest() {
    _writeCount = 0;
  }
}
