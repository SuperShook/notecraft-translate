import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// ── 键规则（这一节是全文件的契约，改之前先看下面的注释） ──────────────────────

/// 一本书的笔记树键前缀：完整键 = 前缀 + [safeStorageKey] 的结果。
///
/// 为什么带 `.v1.`：以后存档结构要换（比如正文改成分段存）时，键一起升到 v2，
/// 新代码就永远读不到旧结构、也不会把旧数据写坏。`proto_store.dart` 用的是同一套办法。
const String notesStoragePrefix = 'notecraft.notes.v1.';

/// 墨迹的键前缀。放在这里而不是 ink 那边，是因为 W4/W5 都要拼同一个键：
/// 各写一份常量迟早有一处不同步，那时墨迹存在两个格子里，表现是「画了但重开没了」。
const String inkStoragePrefix = 'notecraft.ink.v1.';

/// 跨书清单（哪些书有笔记、各自多少条）。清单自己也是一个键，不是一本书。
const String notesIndexStorageKey = 'notecraft.notes.v1.index';

/// 读坏时原样备份的后缀：`<原键>.broken`。和 `proto_store.dart:145-152` 同一个形状。
const String brokenStorageKeySuffix = '.broken';

/// **旧语义墨迹存档**的迁移备份后缀：`<墨迹键>.bak`。
///
/// 与 [brokenStorageKeySuffix] 分开：那不是「读坏了」，是「读得懂但语义过期」。
/// 原文一个字不动地留着，方便事后人工捞回（用户裁定：不写转换代码）。
const String inkMigrateBackupSuffix = '.bak';

/// 清单 JSON 自己的版本号，同样只增不改（读的时候按版本决定要不要理解字段）。
const int notesIndexVersion = 1;

/// 把任意书标识（`local:书名:12345`、含点号的文件名、中文标题）压成
/// SharedPreferences 能安全承载的键片段：输出只含 `[A-Za-z0-9_-]`。
///
/// 为什么不是「不合规的字符一律换成 `_`」：那样 `a.b` 与 `a_b` 会落进同一格，
/// 两本不同的书共用一份存档 —— 打开第二本就把第一本的笔记覆盖掉，而且**不报错**。
/// 键上的字符不能带 `.` 也是硬要求（SharedPreferences 带点的键会和嵌套结构串味，
/// 归档的 `annotation_store.dart` 踩过）。
///
/// 所以这里用可反解的单射编码：`[A-Za-z0-9-]` 原样保留，其余字符（**包括 `_` 自己**）
/// 一律写成 `_` + 该 UTF-16 码元的 4 位小写十六进制。`_` 只作为转义引导符出现，
/// 「`_` 后面必然是 4 位十六进制」，因此解码无歧义、编码不可能碰撞。
///
/// 空串返回 `_` 作占位：任何非空输入都产不出单独的 `_`（转义至少 5 个字符），
/// 所以占位符不会和别的书撞格子；若返回空串，键会以 `.` 结尾，还会和「没存过」混淆。
String safeStorageKey(String raw) {
  final StringBuffer out = StringBuffer();
  for (final int unit in raw.codeUnits) {
    final bool plain = (unit >= 0x30 && unit <= 0x39) || // 0-9
        (unit >= 0x41 && unit <= 0x5A) || // A-Z
        (unit >= 0x61 && unit <= 0x7A) || // a-z
        unit == 0x2D; // '-'
    if (plain) {
      out.writeCharCode(unit);
    } else {
      out
        ..write('_')
        ..write(unit.toRadixString(16).padLeft(4, '0'));
    }
  }
  return out.isEmpty ? '_' : out.toString();
}

/// 清单键占用的片段，一本书清洗出这个片段时必须让路（见 [_safeSegment]）。
const Set<String> _notesReservedSegments = <String>{'index'};

/// 清洗 + 避让保留字。
///
/// 为什么要避让：清单键正好是 `notecraft.notes.v1.index`，而 `safeStorageKey('index')`
/// 也是 `index`。真有一本书的书标识清洗成 `index`（本地文件就叫 index）时，
/// 它和清单共用一格 —— 写这本书的笔记就把清单覆盖掉，是静默丢数据。
/// 前缀一个 `_` 就能避开：`_index` 不是任何输入的编码结果（`_` 后面只能跟十六进制）。
String _safeSegment(String raw, Set<String> reserved) {
  final String safe = safeStorageKey(raw);
  return reserved.contains(safe) ? '_$safe' : safe;
}

/// 一本书的笔记树键：`notecraft.notes.v1.<safe(bookKey)>`。
String notesStorageKey(String bookKey) =>
    '$notesStoragePrefix${_safeSegment(bookKey, _notesReservedSegments)}';

/// 一本书的全部墨迹键：`notecraft.ink.v1.<safe(bookKey)>`。给 W4/W5 共用。
String inkStorageKey(String bookKey) =>
    '$inkStoragePrefix${_safeSegment(bookKey, const <String>{})}';

// ── 存储后端 ────────────────────────────────────────────────────────────

/// 键值后端抽象。
///
/// 为什么要抽这一层：测试不能依赖 SharedPreferences 的平台通道（`flutter test`
/// 里没有 Windows 实现，一行都跑不动）；而 prod 代码也不该为了可测性去接一个全局单例。
/// 后端只有三个动作（读 / 写 / 删），谁实现都行 —— 以后换成文件或数据库只改实现。
abstract class NotesKv {
  /// 没存过返回 null（**不是**空串）：空串和 null 在「这本书有没有存档」上是两种语义。
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> remove(String key);
}

/// SharedPreferences 实现。
///
/// 每次调用都取一次 `getInstance()`：它内部缓存单例，重复取不读盘，
/// 但能保证「进程早启动、prefs 后初始化」时不会拿到一个还没就绪的实例。
/// **清掉所有笔记存档**（只留墨迹）。
///
/// 用途：功能调试期把「旧测试笔记」一次清干净，免得旧存档遮住新加的笔记
/// （用户要求：「把那些破烂测试笔记都删掉，我现在看不见新增的笔记」）。
///
/// 只清 [notesStoragePrefix] 与清单键，**不碰** [inkStoragePrefix] —— 手写
/// 墨迹是用户真正的劳动成果，不能因为清笔记一起没。
Future<int> clearAllNotesStorage() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final List<String> doomed = <String>[
    for (final String k in prefs.getKeys())
      if (k.startsWith(notesStoragePrefix)) k,
  ];
  for (final String k in doomed) {
    await prefs.remove(k);
  }
  return doomed.length;
}

class PrefsNotesKv implements NotesKv {
  @override
  Future<String?> read(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}

/// 内存实现（测试用）。
///
/// 除了当后端，它还兼职「检查落盘现场」：[snapshot] 能看到真实落下去的键，
/// [writeCount] 能证明「该写的时候写了、不该写的时候一个字都没写」。
/// 这两件事没法只看 API 返回值验证 —— 尤其是「编码失败不写坏数据」那条。
class MemoryNotesKv implements NotesKv {
  final Map<String, String> _data = <String, String>{};

  /// 写入次数（含备份写入）。用来钉住「失败时零写入」这类断言。
  int writeCount = 0;

  /// 当前所有键值对的只读快照。
  Map<String, String> snapshot() => Map<String, String>.unmodifiable(_data);

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
    writeCount++;
  }

  @override
  Future<void> remove(String key) async {
    _data.remove(key);
  }
}

// ── 存档 ────────────────────────────────────────────────────────────────

/// 笔记树的按书存档。
///
/// 刻意**不认识笔记模型**：API 只吞吐 `Map<String, Object?>`（就是笔记树的 JSON）。
/// 理由有两条：模型正在被搬走，硬绑会让两条工作互相踩；而且存档格式和模型解耦更耐用，
/// 模型改了字段也不至于连存档层一起改。
///
/// 三条语义，谁实现都别改：
/// 1. 没存过 → `load` 返回 null；存了一棵空树 → 返回空 map。二者不同。
/// 2. 读坏 → 原文备份到 `<key>.broken` 后返回 null，**绝不静默覆盖**。
/// 3. 写之前先校验能编码成 JSON，编不出来就不写（写进去的是读不回来的数据）。
class NotesStore {
  NotesStore(this._kv);

  final NotesKv _kv;

  /// 读一本书的笔记树。
  ///
  /// 返回 null 有两种情形，且都要求调用方**不要**当成「用户把笔记删光了」去覆盖：
  /// - 这本书从来没存过；
  /// - 存过但读不出来（原文已备份到 `<key>.broken`）。
  ///
  /// 后端本身报错（prefs 抛异常）不再往下吞：吞掉会把「读不到」伪装成「没存过」，
  /// 紧接着的那次保存就会把用户原有笔记覆盖掉 —— 那是我们最不想要的后果。
  Future<Map<String, Object?>?> load(String bookKey) async {
    final String key = notesStorageKey(bookKey);
    final String? raw = await _kv.read(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      // 根节点必须是对象：JSON 合法但根是数组 / 数字，同样属于读坏（形状不对）。
      if (decoded is! Map) {
        throw const FormatException('笔记存档的根节点不是 JSON 对象');
      }
      return Map<String, Object?>.from(decoded);
    } catch (_) {
      await _backupBroken(key, raw);
      return null;
    }
  }

  /// 写一本书的笔记树。
  ///
  /// [tree] 必须能编码成 JSON：编不出来（含循环引用、`DateTime` 之类没有 JSON 形式的值）
  /// 时抛 [ArgumentError]，**并且一个字都不写** —— 半个存档比没有存档更难救。
  Future<void> save(String bookKey, Map<String, Object?> tree) async {
    final String raw = _encodeJson(tree, '笔记树');
    await _kv.write(notesStorageKey(bookKey), raw);
  }

  /// 删掉一本书的笔记存档（回到「没存过」）。
  ///
  /// 只删树，不删清单：清单是跨书的索引，由 [writeIndex] 负责，单本书的删除不该顺手改它
  /// （改了就会出现「清单说有、实际没有」的幽灵条目）。
  Future<void> clear(String bookKey) async {
    await _kv.remove(notesStorageKey(bookKey));
  }

  /// 写跨书清单。目前只写不读（界面还没接），但读回的能力先备好，
  /// 不然接线时又要动存档层。
  Future<void> writeIndex(List<Map<String, Object?>> books) async {
    final String raw = _encodeJson(<String, Object?>{
      'v': notesIndexVersion,
      'books': <Object?>[for (final Map<String, Object?> book in books) book],
    }, '书清单');
    await _kv.write(notesIndexStorageKey, raw);
  }

  /// 读跨书清单。没写过 / 读坏都返回空列表 —— 清单是「索引」不是「数据」：
  /// 它丢了可以从各本书重建，所以这里不需要让调用方区分两种空。
  /// 读坏时原文照样备份到 `<清单键>.broken`，别把证据擦掉。
  Future<List<Map<String, Object?>>> readIndex() async {
    final String? raw = await _kv.read(notesIndexStorageKey);
    if (raw == null || raw.isEmpty) return <Map<String, Object?>>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('清单的根节点不是 JSON 对象');
      }
      final Object? rawBooks = decoded['books'];
      if (rawBooks is! List) {
        throw const FormatException('清单里没有 books 数组');
      }
      final List<Map<String, Object?>> books = <Map<String, Object?>>[];
      for (final Object? book in rawBooks) {
        // 单条坏掉不该废掉整张清单：清单是可重建的索引，能救几条救几条。
        if (book is Map) books.add(Map<String, Object?>.from(book));
      }
      return books;
    } catch (_) {
      await _backupBroken(notesIndexStorageKey, raw);
      return <Map<String, Object?>>[];
    }
  }

  /// 读坏时的唯一善后：原文原样搬到 `<key>.broken`。
  ///
  /// 三件都不做才叫不丢数据：不把坏数据写回原键（那等于亲手覆盖）、不丢弃（用户可能想救）、
  /// 不抛异常（界面在启动路径上，崩掉比少一棵树严重）。
  Future<void> _backupBroken(String key, String raw) async {
    await _kv.write('$key$brokenStorageKeySuffix', raw);
  }

  /// 先编码、后写入：任何编码异常都在落盘之前暴露，[description] 只用于错误信息。
  String _encodeJson(Map<String, Object?> value, String description) {
    try {
      return jsonEncode(value);
    } catch (error) {
      // JsonUnsupportedObjectError / JsonCyclicError 都在这里；不重抛原始异常是故意的：
      // 原始异常的 message 是英文的「Converting object to an encodable object failed」，
      // 现场排查时看不出是哪一份数据出问题。
      throw ArgumentError(
        '这份$description 无法编码成 JSON，已放弃写入（$error）。'
        '写进去的会是一份下次读不回来的数据，不如不写。',
      );
    }
  }
}
