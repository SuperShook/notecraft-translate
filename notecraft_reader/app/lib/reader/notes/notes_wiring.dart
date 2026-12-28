// Notecraft · 宿主接线里的**纯逻辑**：书身份、笔记→搜索适配器、防抖写盘。
//
// 为什么单独一个文件、而不是继续塞在 hybrid_main.dart 里：宿主是一个 6600 行的
// State，里面的东西只能靠「把整个阅读页跑起来看一眼」来验证。而这里的三件事
// 都有干脆的输入输出 —— 一个书标识算出一个存储键、一条笔记映射成四个 getter、
// N 次触发合并成 1 次写 —— 抽出来就能直接断言。尤其第一条：键算错的后果是
// 「两本不同的书共用一份存档」，不抽出来就只能靠真机点开两本书去发现。
//
// 依赖纪律：本文件**不许** import hybrid_main.dart（那等于没抽走，宿主一重排
// 这里就全红），也不许出现 widget / BuildContext。DemoBook 是宿主类型，所以
// notesBookKeyOf 留在宿主里当三行转手，真正的规则在这里。

import 'dart:async';

import 'book_search.dart';
import 'notes_model.dart';

// ── 书身份 ────────────────────────────────────────────────────────────────

/// 一本书在笔记 / 墨迹存档里的身份。
///
/// 内置书原样用它的 key（`fogg` / `countries` …）：这些资源是固定的，
/// 存档跟着资源走才对得上。
///
/// 局部文件（用户从磁盘挑/拖进来的）用「文件名 + 字节数」，**不能**用 key：
/// 宿主的 `DemoBook.local` 把它们的 key 写死成 `'@local'`，一律用 key 的话，
/// 用户打开的第二本书会读到第一本存下的笔记与墨迹 —— 而且一个错都不报：
/// 换书那一刻，上一本的树被当成这一本的存档显示出来，接着的第一次编辑又把它
/// 写回同一个格子。用户看到「打开新书，里面全是我在另一本书里写的东西」，
/// 再删一条，那本书里的一条就真没了。这是会丢数据的那类 bug，不是显示问题。
///
/// 为什么用「文件名 + 字节数」而不是路径或内容哈希：
///   * 路径拿不到 —— 拖进来的文件只有字节和名字，`DemoBook` 不记路径；
///   * 内容哈希要算完整本书（几十 MB）且要新依赖，开书路径上不该有这种开销；
///   * 名字 + 长度足以分开「两本不同的文件」，而且同一个文件每次算出来一样，
///     存档才能接着上次。同名同长的两个不同文件会撞 —— 已知且可接受（要区分
///     它们就得读内容，成本在开书路径上付不起）。
String notesBookKeyFor({
  required String key,
  required bool isLocal,
  required String fileName,
  required int? localByteLength,
}) =>
    // 局部文件按**文件名**认书（去掉字节数）：OCR / 改内容之后字节数变了，
    // 带字节数的键会认不出这本书，旧笔记全部变孤儿（用户裁定）。
    // 重名的两个不同文件会共用一份笔记 —— 已知取舍。
    isLocal ? 'local:$fileName' : key;

// ── 多树根笔记本：合并与拆分（纯函数） ─────────────────────────────────────
//
// 需求原话：「笔记树跟着书走 → 书名要作为笔记栏里最原始的一条树根，
// 笔记本里有几本书就有几个树根」。存档层按书分键（一本书一个 key），
// 所以「多根树」只存在于内存：加载时合并、保存时拆回。这两个函数就是
// 合与拆的唯一实现 —— 宿主不许再写第二份（同一语义只写一次）。

/// 把几本书的树合并成一棵**多根**树（每本书的根都是顶层根）。
///
/// [trees] 的键是书的存档键（notesBookKeyFor 的结果）。当前书 [currentKey]
/// 的根排最前（正在读的那本一眼可见），其余按 key 排序 —— 顺序稳定可测。
NotesTree notesMergeBookTrees(
  Map<String, NotesTree> trees, {
  required String currentKey,
}) {
  // 顺序恒按书键排 —— **不跟当前书走**（用户裁定 2026-11-02：换书把
  // 当前树提到最前会毁掉位置记忆）。当前书的高亮由渲染侧读 _dataKey 标记。
  final List<String> keys = trees.keys.toList()..sort();
  // ignore: unused_element_parameter —— currentKey 保留给调用方语义（拆分/合并往返）。
  assert(currentKey.isNotEmpty);
  final List<NotesNote> merged = <NotesNote>[];
  for (final String key in keys) {
    final String rootId = bookIdFor(key);
    final NotesTree tree = trees[key]!;
    if (tree[rootId] == null) continue;
    // 只并这本书自己根下的节点（含根）。别的书的根由它自己那一份负责，
    // 混进来就会出现两个同名根。
    for (final NotesNote n in tree.all) {
      if (n.id == rootId || _underRoot(tree, n, rootId)) merged.add(n);
    }
  }
  return NotesTree.empty.putAll(merged);
}

/// [n] 是否挂在 [rootId]（书根）之下（沿 parentId 上溯，多层也算）。
bool _underRoot(NotesTree tree, NotesNote n, String rootId) {
  String? cur = n.parentId;
  while (cur != null) {
    if (cur == rootId) return true;
    cur = tree[cur]?.parentId;
  }
  return false;
}

/// 把一棵多根树按书根拆开：每个书根（kind == book）连同后代归一组，
/// 键是「书根 id 去掉 b: 前缀」= 存档键。游离节点（没有书根祖先）不输出 ——
/// 它们属于坏数据，写进任何一本书都会污染那本的存档。
Map<String, NotesTree> notesSplitByBook(NotesTree tree) {
  final Map<String, List<NotesNote>> byRoot = <String, List<NotesNote>>{};
  String? rootBookIdOf(NotesNote n) {
    String? cur = n.id;
    while (cur != null) {
      final NotesNote? node = tree[cur];
      if (node == null) return null;
      if (node.kind == NotesNoteKind.book) return node.id;
      cur = node.parentId;
    }
    return null;
  }
  for (final NotesNote n in tree.all) {
    final String? rootId = rootBookIdOf(n);
    if (rootId == null) continue;
    byRoot.putIfAbsent(rootId, () => <NotesNote>[]).add(n);
  }
  final Map<String, NotesTree> out = <String, NotesTree>{};
  byRoot.forEach((String rootId, List<NotesNote> nodes) {
    final String? pin = tree.pinnedId;
    out[rootId.substring(2)] = NotesTree(
      notes: <String, NotesNote>{for (final NotesNote n in nodes) n.id: n},
      pinnedId: pin != null && nodes.any((NotesNote n) => n.id == pin)
          ? pin
          : null,
    );
  });
  return out;
}

// ── 笔记 → 搜索记录 ───────────────────────────────────────────────────────

/// 把一条 [NotesNote] 适配成 [NoteRecord]（搜索只认那四个 getter）。
///
/// 为什么要这层薄薄的适配、而不是让 `NotesNote` 直接 implements NoteRecord：
/// 搜索那条线刻意不认识笔记模型（见 book_search.dart 文件头），反过来让模型去
/// 实现搜索的接口，等于把两条已经解耦的线又绑回一起 —— 以后搜索要加字段，
/// 模型就被迫跟着改。五行的转手比那条耦合便宜得多。
class NotesNoteRecord implements NoteRecord {
  const NotesNoteRecord(this.note);

  final NotesNote note;

  @override
  String get id => note.id;

  @override
  String get label => note.label;

  @override
  String get body => note.body;

  /// 跳回哪一页。口径三条，别在这儿「顺手优化」：
  ///   * `target` 为空（书根、没摘到页码的节点）→ null。返回 0 或 -1 都会让
  ///     「跳到第 -1 页」这类越界请求流进引擎，表现是一次静默无反应；
  ///   * EPUB 的 href 锚点没有页码（恒 -1）→ null：它只能 href 跳，不能按页跳；
  ///   * PDF 的 0 基页码 → 原样。
  @override
  int? get page => note.target.isEmpty
      ? null
      : (note.target.page >= 0 ? note.target.page : null);
}

// ── 防抖写盘 ──────────────────────────────────────────────────────────────

/// 笔记 / 墨迹写盘前的静默窗口。
///
/// 400ms 是取舍：再短（100ms）等于每敲两个字写一次 prefs，中文输入法一个词组
/// 就是一次 JSON 编码；再长（2s）用户关窗口时「刚才最后那几个字」更容易赶上
/// 还没来得及 flush 的窗口（关窗口那条路我们已经 flush，但进程被强杀就不是了）。
const Duration notesSaveDebounce = Duration(milliseconds: 400);

/// 一个可以取消的定时器。
///
/// 只为了可测：测试里不许真 sleep 400ms（全量测试会变慢、还会偶发失败），
/// 所以把「怎么定时」抽成一个能注入的工厂，测试塞一个手动触发的假定时器。
abstract class WiringTimer {
  void cancel();
}

/// 造定时器的方式（正式运行 = [Timer.new]，测试 = 手动触发）。
typedef WiringTimerFactory = WiringTimer Function(
  Duration delay,
  void Function() onFire,
);

/// 正式运行用的定时器：包一层 [Timer]，让它能塞进 [WiringTimerFactory]。
class _SystemWiringTimer implements WiringTimer {
  _SystemWiringTimer(this._timer);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

/// 正式运行的定时器工厂。宿主不显式传 `timers` 时用它。
WiringTimer systemWiringTimer(Duration delay, void Function() onFire) =>
    _SystemWiringTimer(Timer(delay, onFire));

/// 把一段时间内的多次「有改动」合并成一次真正的写。
///
/// 为什么必须有它：笔记正文是 `onChanged` 里逐字符改树的，一次输入就是一次
/// 「树变了」；不合并的话，敲 20 个字 = 20 次 jsonEncode + 20 次 prefs 写，
/// 全是主线程上的同步活，输入框会明显卡顿，闪存也白写几十遍。
///
/// 三条语义，改之前先看：
/// 1. [schedule] 只登记「有改动」并重置窗口，**不写**；
/// 2. 窗口到点、或有人 [flush]（换书前 / 关窗口前 / 用户点清空后）才写一次，
///    写的是**当下**的树而不是登记那一刻的快照（中途又改的内容照样落盘）；
/// 3. 写失败不往上抛：回调自己负责提示，这里再兜一层（见 [_swallow]），
///    因为一个飘到 zone 外的异步异常在 release 下等于「什么都没发生，
///    但用户的笔记已经没了」。
class DebouncedWriter {
  DebouncedWriter({
    required this.delay,
    required this.write,
    WiringTimerFactory? timers,
  }) : _timers = timers ?? systemWiringTimer;

  /// 静默窗口（见 [notesSaveDebounce]）。
  final Duration delay;

  /// 真正落盘的那一下（宿主里就是「把当前的树 / 当前的墨迹写进这本书的键」）。
  final Future<void> Function() write;

  final WiringTimerFactory _timers;

  WiringTimer? _timer;
  bool _dirty = false;

  /// 串行链。上一次写还没落盘时又该写了，就排在它后面 ——
  /// 两次写并发落到同一个键上，写反了顺序就是「新的被旧的盖掉」。
  Future<void> _tail = Future<void>.value();

  int _writeCount = 0;

  /// 真正发生过的写入次数（测试与自检用：证明「该写的写了、不该写的没写」）。
  int get writeCount => _writeCount;

  /// 是否有改动还没落盘。
  bool get isPending => _dirty;

  /// 登记一次「有改动」，把写推迟到 [delay] 之后；窗口内的重复登记合并成一次。
  void schedule() {
    _dirty = true;
    _timer?.cancel();
    _timer = _timers(delay, _fire);
  }

  void _fire() {
    _timer = null;
    unawaited(flush());
  }

  /// 立刻把待写的改动写掉。没有待写就什么都不做（不会白写一次盘）。
  ///
  /// 返回的 Future 永远不抛：调用方（换书路径、dispose）不需要 try/catch。
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (!_dirty) return _tail;
    _dirty = false;
    final Future<void> next = _tail.then((_) async {
      _writeCount++;
      await write();
    });
    _tail = _swallow(next);
    return _tail;
  }

  /// 把一次写的异常吃掉（回调里已经提示过用户了）。
  ///
  /// 不这么做，异常会变成「没人认领的异步错误」，release 下既不显示也不记录，
  /// 而用户的改动已经悄悄丢了。
  static Future<void> _swallow(Future<void> future) =>
      future.catchError((Object _) {});
}
