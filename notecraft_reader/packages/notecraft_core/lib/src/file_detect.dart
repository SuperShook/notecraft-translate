/// 数据层 · 文件识别入口（「这是不是、是哪一种 Notecraft 文件」）
///
/// ## 为什么要有它
///
/// 在这之前，拿到一份别人交来的文件只能**挨个 try/catch 导入入口去试**：
/// 先试 importFromJson、再试 importReadingCopy，两条都失败时用户看到的是
/// 「库文件格式错误」—— 而那恰恰是最没用的答案。用户要知道的是「这是一份
/// 阅读副本，请走导入副本那条路」，不是「错了」。
///
/// ## 与 design/CONTRACT-note-format-v1.md 的关系
///
/// 本文件实现契约 §6 要求的那个识别入口，判定口径与 §2 的「格式标记」一致：
///   * 顶层 format 字符串 → 这是**哪一种**文件（只增不改，见 §2 铁律）；
///   * 顶层 version → 形状是**哪一代**（库本体版本，唯一真相在 migrations.dart）；
///   * meta 里的计数 → 给人看，**不参与判定**（契约 §6 第 3 条，meta 可以被手改）。
///
/// ## 三条约定（与 library_export.dart / reading_copy.dart 同一套）
///
/// 1) **绝不抛异常**。它的职责就是回答「这是不是、是哪一种」——认不出是它的
///    正常返回值（[DetectedFileKind.unknown] + 一句人话 problem），不是失败。
///    垃圾 JSON / 顶层是数组 / 空串都走这条路，而不是让 jsonDecode 的异常冒出去。
///    真正导入的入口（importFromJson / importReadingCopy）**照旧抛**
///    LibraryFormatException —— 那是失败路径，与这条查询路径职责不同。
/// 2) **只读**：不读盘、不写盘、不改传进来的任何东西（文本是 String，不可变；
///    解析出的 Map 只被读）。测试用「调用前后整库快照逐字不变」钉住这一点。
/// 3) **「自称」与「实际」分开报**。[DetectedFile.selfDeclaredFormat] 是文件
///    自己写的那个字符串（可能是伪造/损坏的），[DetectedFile.kind] 是**按实际
///    结构**判出来的那种。两者对不上就是 [DetectedFile.ok] == false，problem
///    里说清「自称什么、实际结构是什么」—— 这正是伪造/损坏与真的的分界。
library;

import 'dart:convert';

import 'library_export.dart';
import 'migrations.dart';
import 'reading_copy.dart';

/// 识别结果的四种可能。
///
/// 用 enum 而不是 sealed class：四种之间没有需要多态处理的行为差异，调用方
/// 要的是「switch 一遍就能分派到对应导入入口」，enum + switch 最直接。
enum DetectedFileKind {
  /// 整库导出：有 format = [kLibraryExportFormat]，且带 library 段。
  libraryExport,

  /// 阅读副本：有 format = [kReadingExportFormat]，且带 book / highlights 段。
  readingCopy,

  /// 裸库文件：没有 format，但顶层就是 version + books/notebooks/…（桌面版
  /// 磁盘上那份 library.json 本体）。判据与 [looksLikeBareLibrary] 同一口径。
  bareLibrary,

  /// 认不出（或者自称与实际对不上时，「实际」那一面也落在这里）。
  unknown,
}

/// 一份文件的识别结论。
///
/// 字段刻意分成两组：**机器判定用**（kind / ok / version）与**给人看**
/// （counts / problem / selfDeclaredFormat）。混在一起的话，界面迟早会拿
/// meta 里的计数去做判定 —— 那是可以被手改的数（契约 §6 第 3 条明确说它
/// 不参与解析）。
class DetectedFile {
  const DetectedFile({
    required this.kind,
    required this.version,
    required this.ok,
    required this.problem,
    this.selfDeclaredFormat,
    this.counts = const <String, dynamic>{},
  });

  /// 按**实际结构**判出来的种类。
  final DetectedFileKind kind;

  /// 文件自称的 format 字符串（顶层 format 是字符串时原样带来），没有则 null。
  /// 注意它**只是自称**：能不能信要看 [ok] 与 [kind]。
  final String? selfDeclaredFormat;

  /// 库本体格式版本（顶层 version）。读得到就给，读不到（缺失/非数字/小于 1）
  /// 时为 null —— 不猜一个假版本出来，那会让人以为文件是好的。
  final int? version;

  /// 自称与实际是否对得上。
  ///
  /// true 仅当 [kind] 不是 [DetectedFileKind.unknown]，且文件也没有额外毛病
  /// （自称的 format 与实际判出的种类一致、version 合法）。[problem] 非空时
  /// 它必为 false。
  final bool ok;

  /// 认不出或对不上时的一句人话；一切正常时为 null。
  ///
  /// 「不许只说格式错误」是这条入口存在的理由之一，所以每一条失败路径都
  /// 给出了「是什么、缺了什么、该怎么办」。
  final String? problem;

  /// 给人看的计数。整库导出的 meta / 阅读副本的 meta 都放这里；裸库则现算
  /// 顶层列表的长度（裸库没有 meta 那一层）。**不参与判定**。
  final Map<String, dynamic> counts;

  /// 这份文件的版本超出了本版本代码能读到的上限。
  ///
  /// **上限随种类而定**：整库导出与裸库比的是库本体版本
  /// [kLibraryFormatVersion]，阅读副本比的是副本自己的 [kReadingExportVersion]
  /// —— 这两个是**两套独立的版本号**（契约 §2 第 3 条），拿错上限会把一份
  /// 正常的 v2 副本误判成「更新版本」。
  ///
  /// 现算而不是落一个字段（契约 §7「不要造第二份真相」）：这是界面必须单独
  /// 提示的一种情况（「请先升级软件」），而不是「文件坏了」。此时 kind 仍然
  /// 按实际结构报出来（我们认得它的形状），但 [ok] 为 false。
  bool get isFromNewerVersion {
    final int? ceiling = switch (kind) {
      DetectedFileKind.readingCopy => kReadingExportVersion,
      DetectedFileKind.libraryExport ||
      DetectedFileKind.bareLibrary =>
        kLibraryFormatVersion,
      // 认不出种类时没有可比的版本上限：一份「未来的未知文件」不在这里下结论，
      // 调用方拿到的 version 原样可读。
      DetectedFileKind.unknown => null,
    };
    return version != null && ceiling != null && version! > ceiling;
  }

  /// 一句话总结，给日志与调试看（界面要显示的话请用 problem / counts）。
  @override
  String toString() {
    final String v = version == null ? '版本未知' : 'v' + version.toString();
    return 'DetectedFile(' +
        kind.name +
        ', ' +
        v +
        (ok ? '' : ', ok=false') +
        ')';
  }
}

/// 识别一份文本是 Notecraft 的哪一种文件。**绝不抛异常、绝不改任何状态。**
///
/// 返回 [DetectedFile]：kind = 哪一种、selfDeclaredFormat = 它自称什么、
/// version = 库本体版本、counts = 给人看的计数、ok = 自称与实际是否对得上、
/// problem = 认不出或对不上时的一句人话。
///
/// 调用方（界面）的标准用法是把 kind switch 到对应入口：
///   libraryExport → importFromJson；readingCopy → importReadingCopy；
///   bareLibrary → importFromJson（它同样认裸库）；
///   unknown → 显示 problem，什么都别导入。
DetectedFile detectNotecraftFile(String text) {
  // 第一关：空文本。它与「不是 JSON」要分开说 —— 用户拿到的可能是个空文件，
  // 那和「拷坏了」是两件事，给的提示也该不一样。
  if (text.trim().isEmpty) {
    return const DetectedFile(
      kind: DetectedFileKind.unknown,
      version: null,
      ok: false,
      problem: '文件是空的，没有内容可以识别。请确认文件已下载完整或重新导出一份。',
    );
  }

  // 第二关：解析。jsonDecode 的异常在这里被吞掉并翻译成人话 —— 这一条就是
  // 「识别入口绝不抛」的核心：同一份垃圾输入，导入入口负责任地抛，识别入口
  // 负责任地回答「它不是 Notecraft 的文件，因为第 x 行不是 JSON」。
  final Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException catch (e) {
    return DetectedFile(
      kind: DetectedFileKind.unknown,
      version: null,
      ok: false,
      // 原样带上解析器的定位信息：「第几行第几个字符」能帮用户判断是拷坏了
      // 还是根本不是 JSON。
      problem: '不是合法的 JSON，读不出任何结构：' + e.message,
    );
  } catch (e) {
    // 兜底捕获：jsonDecode 对超大/畸形输入还可能抛别的（例如栈溢出型的
    // 深嵌套）。识别入口的契约是「绝不抛」，所以这里必须接住。
    return DetectedFile(
      kind: DetectedFileKind.unknown,
      version: null,
      ok: false,
      problem: '这段文本读不成 JSON 对象：' + e.toString(),
    );
  }

  // 第三关：最外层必须是对象。数组 / 数字 / 字符串 / null 都没有「信封」，
  // 也就不可能是一份 Notecraft 文件。
  if (raw is! Map) {
    return DetectedFile(
      kind: DetectedFileKind.unknown,
      version: null,
      ok: false,
      problem: '最外层应该是 JSON 对象（{…}），实际是 ' +
          _describe(raw) +
          '。Notecraft 的两种文件都是带 format 的信封，最外层不是对象就不是我们的文件。',
    );
  }
  final Map<String, dynamic> root = raw.cast<String, dynamic>();

  final Object? rawFormat = root['format'];
  final String? selfDeclared = rawFormat is String ? rawFormat : null;
  // 读得到的版本原样报出来（包括「未来版本」——那正是要报的，不是要藏）。
  //
  // 这里**不能**写 `(root['version'] as num?)`：version 是字符串时那个 cast
  // 会抛 TypeError，而「绝不抛异常」是这条入口的第一条硬要求。所以先判类型。
  final Object? rawVersion = root['version'];
  final int? number = rawVersion is num ? rawVersion.toInt() : null;
  // 版本非法（缺失 / 不是数字 / 0 / 负）时不算「读到了版本」：报一个 0 出来
  // 会让人以为文件是好的。
  final int? version = (number == null || number < 1) ? null : number;
  final Map<String, dynamic> counts = _countsOf(root, rawFormat);

  // 第四关：由 format 分派。有自称的走「自称 vs 实际」，没有的走「裸库还是不认识」。
  if (rawFormat != null) {
    return _detectDeclared(root, rawFormat, selfDeclared, rawVersion, version, counts);
  }
  return _detectUndeclared(root, version, counts);
}

/// format 键存在（不管是不是字符串）时的判定。
DetectedFile _detectDeclared(
  Map<String, dynamic> root,
  Object? rawFormat,
  String? selfDeclared,
  Object? rawVersion,
  int? version,
  Map<String, dynamic> counts,
) {
  // format 存在但不是字符串：不是「缺 format」，而是「这个键的形状不对」，
  // 两种说法的下一步动作不同，所以分开报。
  if (selfDeclared == null) {
    return DetectedFile(
      kind: DetectedFileKind.unknown,
      selfDeclaredFormat: null,
      version: version,
      ok: false,
      problem: 'format 应该是字符串，实际是 ' +
          _describe(rawFormat) +
          '，所以读不出这份文件自称是哪种格式。它不可能是 Notecraft 导出的文件。',
      counts: counts,
    );
  }

  // 版本本身有问题（缺失 / 非数字 / 小于 1）：形状先按自称判出来，但 ok=false。
  // 为什么仍要报 kind —— 用户最想知道的是「这是一份阅读副本，只是版本号坏了」，
  // 报 unknown 反而把这个最有用的信息藏起来了。
  final String? versionProblem = version == null
      ? (rawVersion == null
          ? '顶层没有 version 字段，无法判断它是哪一代格式写的。'
          : '顶层的 version 是 ' + _describe(rawVersion) + '，不是合法版本号（应是一个从 1 起的整数）。')
      : null;

  if (selfDeclared == kLibraryExportFormat) {
    // 自称整库导出 → 必须有 library 段，否则是「自称与实际对不上」。
    final Object? inner = root['library'];
    if (inner is! Map) {
      return DetectedFile(
        kind: DetectedFileKind.unknown,
        selfDeclaredFormat: selfDeclared,
        version: version,
        ok: false,
        problem: '它自称是整库导出（format = "' +
            kLibraryExportFormat +
            '"），但顶层没有 library 段（实际是 ' +
            _describe(inner) +
            '）：整库导出必须带一份库本体。这份文件是**假的或坏的**，别当备份用 —— 真备份请重新导出。',
        counts: counts,
      );
    }
    final List<String> notes = <String>[];
    if (versionProblem != null) notes.add(versionProblem);
    final bool newer = version != null && version > kLibraryFormatVersion;
    if (newer) {
      notes.add('这是一份更新版本的 Notecraft 写的文件（v' +
          version.toString() +
          '，本版本只认到 v' +
          kLibraryFormatVersion.toString() +
          '）。请先升级软件再导入：用当前版本强行导入，认不出的字段会被丢掉。');
    }
    if (notes.isNotEmpty) {
      return DetectedFile(
        kind: DetectedFileKind.libraryExport,
        selfDeclaredFormat: selfDeclared,
        version: version,
        ok: false,
        problem: notes.join(' '),
        counts: counts,
      );
    }
    return DetectedFile(
      kind: DetectedFileKind.libraryExport,
      selfDeclaredFormat: selfDeclared,
      version: version,
      ok: true,
      problem: null,
      counts: counts,
    );
  }

  if (selfDeclared == kReadingExportFormat) {
    final Object? book = root['book'];
    final Object? highlights = root['highlights'];
    if (book is! Map || highlights is! List) {
      return DetectedFile(
        kind: DetectedFileKind.unknown,
        selfDeclaredFormat: selfDeclared,
        version: version,
        ok: false,
        problem: '它自称是阅读副本（format = "' +
            kReadingExportFormat +
            '"），但实际结构对不上：book 段是 ' +
            _describe(book) +
            '、highlights 段是 ' +
            _describe(highlights) +
            '（两者都必须是 对象 / 列表）。这份副本是**假的或坏的**。',
        counts: counts,
      );
    }
    final List<String> notes = <String>[];
    if (versionProblem != null) notes.add(versionProblem);
    if (version != null && version > kReadingExportVersion) {
      notes.add('这是一份更新版本的 Notecraft 写的阅读副本（v' +
          version.toString() +
          '，本版本只认到 v' +
          kReadingExportVersion.toString() +
          '），请先升级软件再导入。');
    }
    if (notes.isNotEmpty) {
      return DetectedFile(
        kind: DetectedFileKind.readingCopy,
        selfDeclaredFormat: selfDeclared,
        version: version,
        ok: false,
        problem: notes.join(' '),
        counts: counts,
      );
    }
    return DetectedFile(
      kind: DetectedFileKind.readingCopy,
      selfDeclaredFormat: selfDeclared,
      version: version,
      ok: true,
      problem: null,
      counts: counts,
    );
  }

  // 自称了一个我们不认识的 format。**不硬猜它是哪一种** —— 契约 §2 第 2 条：
  // 新增格式必须配新字符串，认不出的字符串就说明它不属于本版本的软件。
  // 但把「有版本、有多少东西」一并报出来，用户至少能判断它是不是 Notecraft
  // 家族里的东西。
  return DetectedFile(
    kind: DetectedFileKind.unknown,
    selfDeclaredFormat: selfDeclared,
    version: version,
    ok: false,
    problem: '它自称 format = "' +
        selfDeclared +
        '"，但本版本不认识这个标记：已知的只有 "' +
        kLibraryExportFormat +
        '"（整库导出）与 "' +
        kReadingExportFormat +
        '"（阅读副本）。它要么是更新版本 Notecraft 写的新式文件，要么根本不是 Notecraft 的文件。',
    counts: counts,
  );
}

/// 顶层**没有** format 时的判定：按裸库口径，或「不是我们的文件」。
DetectedFile _detectUndeclared(
  Map<String, dynamic> root,
  int? version,
  Map<String, dynamic> counts,
) {
  // 与 importFromJson 同一口径（同一个函数，不复制判据）：有 version 且至少
  // 有一个库列表，才算裸库。随便一份 {"version":1} 不算。
  if (looksLikeBareLibrary(root)) {
    // 裸库没有信封上的版本校验可挡，未来版本只能在这里说清。
    if (version != null && version > kLibraryFormatVersion) {
      return DetectedFile(
        kind: DetectedFileKind.bareLibrary,
        version: version,
        ok: false,
        problem: '没有 format，但形状是一份裸库文件；而它是**更新版本的 Notecraft** 写的（v' +
            version.toString() +
            '，本版本只认到 v' +
            kLibraryFormatVersion.toString() +
            '）。请先升级软件再导入，强行导入会丢字段。',
        counts: counts,
      );
    }
    if (version == null) {
      return DetectedFile(
        kind: DetectedFileKind.bareLibrary,
        version: null,
        ok: false,
        problem: '形状像一份裸库文件（有库列表），但没有可用的 version，判断不出它是哪一代格式 —— '
            '迁移链会把它当成 v1 处理，读出来可能不是一个正常的库。',
        counts: counts,
      );
    }
    return DetectedFile(
      kind: DetectedFileKind.bareLibrary,
      version: version,
      ok: true,
      problem: null,
      counts: counts,
    );
  }

  // 既没有 format，形状也不是裸库 —— 与库无关的 JSON。要说清「我查了什么，
  // 所以判定它不是」，而不是丢一句「格式错误」（那正是这条入口要消灭的说法）。
  final List<String> present = root.keys.take(8).map((String k) => '"' + k + '"').toList();
  return DetectedFile(
    kind: DetectedFileKind.unknown,
    version: version,
    ok: false,
    problem: '没有 format 标记，形状也不像一份裸库文件（裸库要求顶层有 version '
        '且至少有一个 books / notebooks / folders / tags / records 列表）。'
        '顶层读到的键是 ' +
        (present.isEmpty ? '（一个键都没有）' : present.join('、')) +
        (root.length > present.length ? ' 等 ' + root.length.toString() + ' 个' : '') +
        '。它不是 Notecraft 的文件。',
    counts: counts,
  );
}

/// 给人看的计数。
///
/// 口径与导出侧一致（契约 §6 第 3 条）：整库导出 / 阅读副本直接用它自己
/// meta 里的那份（**不拿它当真值**，真值以结构为准），裸库没有 meta 那一层
/// 就现算顶层列表的长度。返回值里**没有**结构信息，调用方无法拿它做判定。
Map<String, dynamic> _countsOf(
  Map<String, dynamic> root,
  Object? rawFormat,
) {
  if (rawFormat == kLibraryExportFormat || rawFormat == kReadingExportFormat) {
    final Object? meta = root['meta'];
    if (meta is Map) return Map<String, dynamic>.of(meta.cast<String, dynamic>());
    // 自称了格式却没有 meta：这不是「结构对不上」的硬伤（meta 本来就只给人看），
    // 所以退回现算 —— 有东西就报出来。
  }
  final Map<String, dynamic> out = <String, dynamic>{};
  for (final String key in const <String>['books', 'notebooks', 'folders', 'tags', 'records', 'markups', 'links']) {
    final Object? v = root[key];
    if (v is List) out[key] = v.length;
  }
  if (root['book'] is Map && root['highlights'] is List) {
    out['highlights'] = (root['highlights'] as List).length;
  }
  return out;
}

/// 把「实际是什么」说成人话。只说「期望 X」没有用 —— 用户手里那份文件到底
/// 哪里不对，得靠这句话。与 library_export.dart / reading_copy.dart 里的同名
/// 私有函数口径一致（那两处是 private，不跨库共用）。
String _describe(Object? v) {
  if (v == null) return '缺失';
  if (v is String) return '"' + v + '"';
  if (v is List) return '一个长度 ' + v.length.toString() + ' 的数组';
  if (v is Map) return '一个对象';
  if (v is num) return '一个数字（' + v.toString() + '）';
  if (v is bool) return '一个布尔值';
  return v.runtimeType.toString();
}
