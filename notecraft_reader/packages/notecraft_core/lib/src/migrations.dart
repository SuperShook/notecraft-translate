/// Notecraft 数据层 · 格式迁移
///
/// ## 为什么现在就写，哪怕还没有真正的迁移
///
/// 库文件带 `version` 字段已经很久了（models.dart 的 v1–v4 注释），但
/// [LibraryCodec.decode] 从来没有读过它：不管文件写的是几版，都按当前
/// 代码的形状去解析。这在「只加可选字段」的时候碰巧能跑，一旦需要真改
/// 结构（改字段名、把某个列表搬到别处、拆分对象）就会静默读错 —— 而读错
/// 的后果是用户下次存盘时把错的东西覆盖回去，原数据就没了。
///
/// 所以框架先立起来：每一步迁移是一个纯函数（进 Map，出 Map），按版本
/// 升序一条条跑。缺环就报错，绝不「猜着解析」。
///
/// ## 三条约定
///
/// 1) **迁移函数只做数据变换，不读不写文件、不碰全局状态** —— 它要能在
///    测试里单独跑，也要能在以后搬到别的地方跑。
/// 2) **版本号由 [MigrationRunner] 推进，不由迁移函数自己写** —— 迁移函数
///    忘了加一，链就会原地打转；统一由 runner 盖戳，这个错误根本长不出来。
/// 3) **认不出的「未来版本」必须报错**，不能按老格式硬解 —— 那是降级丢数据。
library;

/// 一步迁移：把「从第 N 版读出来的 JSON」变成「第 N+1 版的样子」。
///
/// 入参与出参都是 [LibraryCodec.encode] 产出的那个整体结构（books /
/// notebooks / folders / tags …），不是单个对象。这样一步就能做跨对象的
/// 改动（例如把分散在各处的某字段收进一个新容器）。
typedef Migration = Map<String, dynamic> Function(Map<String, dynamic> json);

/// 当前代码写出的库格式版本。**唯一真相在这里** —— `LibraryCodec.formatVersion`
/// 直接引用它，免得「迁移链跑到 5、写文件还盖 4」这种错配，那会让下一版
/// 读到一份自称 v4 的 v5 文件。
/// v6 起，[Book] 上多了可选字段 lostAt（失落书标记）。**不升版本号**：
/// 没有这个键的老文件读成「未失落」，新文件里的这个键老版本软件只会忽略，
/// 双向安全 —— 与 v4 的 InlineRun.href 同一先例。所以迁移链**不需要**新步骤：
/// 「加一个可选字段」这件事 [Book.fromJson] 的默认值已经处理了。
const int kLibraryFormatVersion = 6;

/// 库文件在格式层面出问题时抛这个。
///
/// 单独一个类型而不是 [StateError]：调用方（界面 / 持久化层）要能区分
/// 「文件坏了」和「我代码写错了」—— 前者该提示用户、该留证改名；后者该
/// 崩溃报 bug。
class LibraryFormatException implements Exception {
  const LibraryFormatException(this.message);

  final String message;

  @override
  String toString() => '库文件格式错误：' + message;
}

/// 按版本号串起来的迁移链。
class MigrationRunner {
  MigrationRunner({required this.targetVersion});

  /// 当前代码能理解的最高版本。迁移链跑到这里为止。
  final int targetVersion;

  /// from = 起始版本。注册的是「v[from] → v[from+1]」这一步。
  final Map<int, Migration> _steps = <int, Migration>{};

  /// 注册一步迁移。同一个起始版本重复注册会被覆盖（后注册的生效）。
  void add(int from, Migration migration) {
    if (from < 1) {
      throw ArgumentError.value(from, 'from', '版本号从 1 起');
    }
    _steps[from] = migration;
  }

  /// 已注册的起始版本，升序。给测试与自检用。
  List<int> get steps => _steps.keys.toList()..sort();

  bool has(int from) => _steps.containsKey(from);

  /// 把任意版本的 JSON 升到 [targetVersion]。
  ///
  /// 返回**新的一份** Map（浅拷贝后逐步覆盖），不改调用方传进来的那个 ——
  /// 迁移失败时调用方手里的原始 JSON 还得能用（例如拿它去改名留证）。
  Map<String, dynamic> run(Map<String, dynamic> json) {
    int version = versionOf(json);

    // 未来版本：别人用新版写的库。硬按老格式解析的话，认不出的字段会被
    // 丢掉，用户下一次存盘就把它们永久覆盖了。宁可打不开，也不能读一半。
    if (version > targetVersion) {
      throw LibraryFormatException(
        '这份库是更新版本的 Notecraft 写的（v' +
            version.toString() +
            '，本版本只认到 v' +
            targetVersion.toString() +
            '）。请先升级软件再打开，用当前版本强行保存会丢数据。',
      );
    }

    Map<String, dynamic> out = Map<String, dynamic>.of(json);
    while (version < targetVersion) {
      final Migration? step = _steps[version];
      if (step == null) {
        throw LibraryFormatException(
          '从 v' +
              version.toString() +
              ' 到 v' +
              targetVersion.toString() +
              ' 缺 v' +
              (version + 1).toString() +
              ' 这一步迁移。文件没被改动，但当前代码不知道怎么读它。',
        );
      }
      out = step(out);
      version += 1;
      // 版本号由这里统一盖戳。迁移函数自己写一遍也没用，会被这一行覆盖 ——
      // 这样「忘了推进版本」不会变成死循环。
      out['version'] = version;
    }
    return out;
  }

  /// 读出文件里记的版本。
  ///
  /// 缺字段按 v1 处理：v1 是最早的格式，一份没有 version 的库只可能是
  /// 那个年代留下的。按 v1 走迁移链，比当成「当前版本」安全 —— 后者会
  /// 跳过所有该做的变换。
  static int versionOf(Map<String, dynamic> json) {
    final int? v = (json['version'] as num?)?.toInt();
    return v == null || v < 1 ? 1 : v;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 现役迁移链
// ─────────────────────────────────────────────────────────────────────────────

/// v1 → v2：书从笔记本里独立出来。
///
/// 不需要改数据：`Notebook.fromJson` 只认 bookIds，多出来的 docs 列表自然被
/// 忽略；摘录上的 `docId` 由 `Markup.fromJson` 的兼容分支接住。这里留一个
/// 恒等步骤而不是删掉它，是为了让迁移链**连续** —— 空着的槽位会被
/// [MigrationRunner.run] 当成「缺这一步」直接报错，那样所有 v1 老文件都
/// 打不开了。
Map<String, dynamic> _v1ToV2(Map<String, dynamic> json) => json;

/// v2 → v3：摘录可以带子块（blocks）与 updatedAt。两者都是可选字段，
/// 缺了就是「没有」，所以不需要补。
Map<String, dynamic> _v2ToV3(Map<String, dynamic> json) => json;

/// v3 → v4：子块可以带段内样式（runs）与两种新段落类型。同样只加可选
/// 字段：runs 缺就是空列表，kind 认不出就落到 text（`markupBlockKindFromName`
/// 的 orElse）。
Map<String, dynamic> _v3ToV4(Map<String, dynamic> json) => json;

/// v4 → v5：库上多了一个顶层 `records` 列表（通用笔记记录）。
///
/// 老文件没有这个键，补成空列表：让「v5 文件」的形状在迁移出口处是确定的，
/// 下游解析不用再判空。这也是迁移链第一次真正动数据 —— 从这里开始，
/// 「按版本迁移」这件事才有实际负载。
Map<String, dynamic> _v4ToV5(Map<String, dynamic> json) {
  final Map<String, dynamic> out = Map<String, dynamic>.of(json);
  out['records'] = (json['records'] as List<dynamic>?) ?? <dynamic>[];
  return out;
}

/// v5 → v6：**摘录按书归档**。
///
/// v5 及更早，摘录存在各自的笔记本里（`notebooks[i].markups`），于是同一本书
/// 在两个笔记本里的摘录互不相干。v6 起摘录归库上的顶层 `markups`：这一趟把
/// 所有笔记本的摘录收进顶层表，并把笔记本侧清空。
///
/// 搬过去的摘录**不带 notebookId** —— 老文件里没有这个字段，它们全是「跟着书
/// 走」的书级笔记，于是会自动出现在所有含这本书的笔记本里。这正是本次修订要
/// 的效果：老笔记不会因为换了存储位置就从某个笔记本里消失。
///
/// 幂等：搬完笔记本侧就空了，再跑一次搬不出东西（顶层表原样保留）。
Map<String, dynamic> _v5ToV6(Map<String, dynamic> json) {
  final Map<String, dynamic> out = Map<String, dynamic>.of(json);
  final List<dynamic> notebooks =
      (json['notebooks'] as List<dynamic>?) ?? <dynamic>[];
  // 拷一份再往里加：迁移不许就地改调用方传进来的那份 JSON。
  final List<dynamic> moved = <dynamic>[
    ...(json['markups'] as List<dynamic>? ?? <dynamic>[]),
  ];
  final Set<String> seen = <String>{
    for (final dynamic m in moved)
      if (m is Map<String, dynamic>) (m['id'] as String?) ?? '',
  };
  for (final dynamic n in notebooks) {
    if (n is! Map<String, dynamic>) continue;
    for (final dynamic m in (n['markups'] as List<dynamic>?) ?? <dynamic>[]) {
      if (m is! Map<String, dynamic>) continue;
      final String id = (m['id'] as String?) ?? '';
      // 同一个 id 只留一条：两条同 id 的摘录，删一条会连带删掉别处。
      if (id.isEmpty || seen.add(id)) moved.add(m);
    }
  }
  out['markups'] = moved;
  out['links'] = (json['links'] as List<dynamic>?) ?? <dynamic>[];
  // 笔记本侧清空：摘录的家已经搬到顶层，两边都留就是两个真相。
  out['notebooks'] = <dynamic>[
    for (final dynamic n in notebooks)
      if (n is Map<String, dynamic>)
        <String, dynamic>{...n, 'markups': <dynamic>[]}
      else
        n,
  ];
  return out;
}

/// 全库共用的迁移链。
///
/// 用 [MigrationRunner] 的实例而不是一堆顶层函数：以后要写「把库升到指定
/// 版本」的工具、或者要在测试里造一条断链，都只需要 new 一个 runner。
final MigrationRunner libraryMigrations = MigrationRunner(
  targetVersion: kLibraryFormatVersion,
)
  ..add(1, _v1ToV2)
  ..add(2, _v2ToV3)
  ..add(3, _v3ToV4)
  ..add(4, _v4ToV5)
  ..add(5, _v5ToV6);
