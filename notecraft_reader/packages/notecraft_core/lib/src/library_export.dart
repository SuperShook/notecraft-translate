/// 数据层 · 导出 / 导入（自包含 JSON）
///
/// ## 为什么要有它
///
/// 现在整个库只活在一个文件里（桌面版是 %APPDATA%\Notecraft\library.json）。
/// 没有导出就等于没有备份：一次误删、一次磁盘故障、一次格式改坏，用户的
/// 全部笔记一起没。这个文件提供的两件事就是「把库拿出来」和「把库放回去」。
///
/// ## 为什么是「自包含」
///
/// 导出文件里除了库本身，还带一层信封（format / version / exportedAt / meta）。
/// 信封不是为了好看，是为了**导入时能先判断该不该读**：
///   * 用户手滑选了别的 JSON 文件 —— 没有 format 就当场拒绝，不会把半份
///     不相干的数据解成一个空库、再存盘覆盖掉真库；
///   * 用户拿的是新版本软件导出的文件 —— 版本号在信封上就能挡住，不必
///     等迁移器在更深处抛；
///   * meta 里的计数是给人看的：导入前撇一眼就知道这份文件是不是空的。
///
/// 库本体仍然交给 [LibraryCodec]，所以**导出的是一份能被迁移链读的老/新版本
/// 文件**：今天导出的 v5 文件，明天 v7 的软件照样能导入。
///
/// ## 三条约定
///
/// 1) **只做明文 JSON**：不压缩、不加密。理由是「数据安全」这件事的第一层
///    是「用户能自己打开看一眼」；压缩/加密会让「备份坏了」变成无法自查的
///    黑盒。真要加密，应该在外面套一层（用户自己的压缩包 / 同步盘），
///    而不是让这份文件变得不可读。
/// 2) **导入是纯函数**：不读盘、不写盘、不碰全局状态，失败就抛。什么时候
///    覆盖当前库是界面层的事（它得先问用户）。
/// 3) **导入必须先校验再解析**：宁可整份拒绝，也不要把半份数据读成一个
///    看起来正常的空库 —— 后者一旦被存盘，就等于替用户删了库。
library;

import 'dart:convert';

import 'migrations.dart';
import 'models.dart';

/// 导出文件信封上的格式标记。**只增不改** —— 改了以后，所有旧导出文件都会
/// 被当成「不是 Notecraft 的文件」拒掉。
const String kLibraryExportFormat = 'notecraft-library';

/// 一份导出文件的结构。
///
/// 拆成一个类而不是在 [exportToJson] 里就地拼 Map：导入侧要能按同一个形状
/// 做校验，两边共用一处定义，就不会出现「导出写了 format 键、导入查的是
/// type 键」这种低级错配。
class LibraryExport {
  const LibraryExport({
    required this.format,
    required this.version,
    required this.exportedAt,
    required this.library,
    required this.meta,
  });

  /// 恒为 [kLibraryExportFormat]。留在字段里而不是硬编码，是为了让校验
  /// 能读到「文件自称是什么格式」。
  final String format;

  /// 库本体所用的格式版本（= 导出那一刻的 [LibraryCodec.formatVersion]）。
  final int version;

  /// 导出时间，UTC。
  ///
  /// 用 UTC 而不是本地时间：导出文件会被拷到别的机器、别的时区，本地时间
  /// 在没有时区标注的情况下会变成一个看不出对错的字符串。
  final DateTime exportedAt;

  /// 库本体，就是 [LibraryCodec.encode] 的产物。**不在这里解析** ——
  /// 留着原始 Map，导入时才能交给迁移链按版本处理。
  final Map<String, dynamic> library;

  /// 给人看的计数，不参与解析。导入方**不能**拿它当真值（它可以被手改），
  /// 真值一律以 [library] 为准。
  final Map<String, dynamic> meta;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'format': format,
        'version': version,
        'exportedAt': exportedAt.toIso8601String(),
        'library': library,
        'meta': meta,
      };

  /// 从已解析的 Map 读一份导出。**严格校验，任何一项不对都抛。**
  static LibraryExport fromJson(Map<String, dynamic> j) {
    final Object? format = j['format'];
    if (format != kLibraryExportFormat) {
      throw LibraryFormatException(
        '这不是 Notecraft 的导出文件：期望 format 为 "' +
            kLibraryExportFormat +
            '"，实际是 ' +
            _describe(format) +
            '。',
      );
    }

    final Object? rawVersion = j['version'];
    if (rawVersion is! num) {
      throw LibraryFormatException(
        '导出文件缺少可用的 version 字段（实际是 ' +
            _describe(rawVersion) +
            '），无法判断它是哪个版本写的。',
      );
    }
    final int version = rawVersion.toInt();
    // 信封上的版本先挡一道。库本体里也有 version，迁移器还会再挡一次 ——
    // 两道是有意的：这里能给出「这份导出文件」的说法（用户点的是「导入」，
    // 报错也该说导入），迁移器那边只能说「库文件」。
    if (version > kLibraryFormatVersion) {
      throw LibraryFormatException(
        '这份导出文件是更新版本的 Notecraft 写的（v' +
            version.toString() +
            '，本版本只认到 v' +
            kLibraryFormatVersion.toString() +
            '）。请先升级软件再导入：用当前版本强行导入，认不出的字段会被丢掉，'
            '再存盘就永久没了。',
      );
    }
    if (version < 1) {
      throw LibraryFormatException(
        '导出文件的 version 是 ' + version.toString() + '，不是合法版本号。',
      );
    }

    final Object? inner = j['library'];
    if (inner is! Map) {
      throw LibraryFormatException(
        '导出文件里没有 library 段（实际是 ' + _describe(inner) + '），没有库可以导入。',
      );
    }

    final Object? rawAt = j['exportedAt'];
    final DateTime? exportedAt =
        rawAt is String ? DateTime.tryParse(rawAt) : null;

    final Object? rawMeta = j['meta'];
    return LibraryExport(
      format: kLibraryExportFormat,
      version: version,
      // 导出时间读不出来不算错：它只用于显示，缺了就用「现在」占位，
      // 不该因为一个展示字段让整份备份导不进来。
      exportedAt: (exportedAt ?? DateTime.now()).toUtc(),
      library: inner.cast<String, dynamic>(),
      meta: rawMeta is Map
          ? rawMeta.cast<String, dynamic>()
          : <String, dynamic>{},
    );
  }

  /// 把 [library] 交给数据层解析（内部会先跑迁移链）。
  Library toLibrary() => LibraryCodec.decode(library);

  @override
  String toString() =>
      'LibraryExport(v' + version.toString() + ', ' + exportedAt.toIso8601String() + ')';
}

/// 把整库导出成一份自包含的 JSON 文本。
///
/// [now] 只给测试用：导出时间进文件，不固定住就没法断言。
String exportToJson(Library lib, {DateTime? now}) {
  final LibraryExport export = LibraryExport(
    format: kLibraryExportFormat,
    version: LibraryCodec.formatVersion,
    exportedAt: (now ?? DateTime.now()).toUtc(),
    library: LibraryCodec.encode(lib),
    meta: <String, dynamic>{
      'books': lib.books.length,
      'notebooks': lib.notebooks.length,
      // 摘录分散在各笔记本里，外面没有现成的计数。这里现算一遍：导出的
      // 那一刻拍一张「这份文件里有多少东西」的快照，用户备份完能对得上。
      'markups': lib.markups.length,
      'records': lib.records.length,
    },
  );
  return jsonEncode(export.toJson());
}

/// 把一份导出 JSON 读回成 [Library]。
///
/// 任何一处不对都抛 [LibraryFormatException]，**绝不返回一个「看起来正常
/// 但是空的」库** —— 调用方拿到空库多半会直接覆盖当前库，那就等于替用户
/// 删了数据。失败时调用方手里的原库原封不动。
///
/// 兼容两种输入：
///   * 本文件导出的信封格式（有 format）；
///   * **裸库文件**，也就是桌面版磁盘上那份 library.json 本体
///     （没有 format，但顶层就有 version + books/notebooks/…）。
///     后者是有意留的：用户今天能自己做的「备份」就是把那个文件复制出来，
///     如果导入不认它，那条最朴素的救命路就断了。
Library importFromJson(String text) {
  final Map<String, dynamic> root = _decodeRoot(text);

  // 没有 format 但形状像裸库 —— 按裸库读。注意这里必须**同时**要求
  // 「有 version」和「至少一个库列表」，否则一份随便的 {} 也会被当成
  // 空库导入，而空库正是我们最不该交出去的东西。
  if (root['format'] == null && _looksLikeBareLibrary(root)) {
    return LibraryCodec.decode(root);
  }

  return LibraryExport.fromJson(root).toLibrary();
}

Map<String, dynamic> _decodeRoot(String text) {
  if (text.trim().isEmpty) {
    throw const LibraryFormatException('文件是空的，没有内容可以导入。');
  }
  Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException catch (e) {
    // 原样带上解析器的说法：它能指出「第几行第几个字符」，用户据此能判断
    // 是拷坏了还是根本不是 JSON。
    throw LibraryFormatException('不是合法的 JSON：' + e.message);
  }
  if (raw is! Map) {
    throw LibraryFormatException(
      '导出文件的最外层应该是一个 JSON 对象，实际是 ' + _describe(raw) + '。',
    );
  }
  return raw.cast<String, dynamic>();
}

/// 「这份 JSON 是不是一份裸库」的公开口径。
///
/// 裸库 = 桌面版磁盘上那份 library.json 本体：**没有 format**，但顶层有
/// version 且至少有一个库列表。它是有意留的救命路 —— 用户今天能自己做的
/// 备份就是把那个文件复制出来，导入不认它那条路就断了。
///
/// 为什么把它公开：识别入口（file_detect.dart）必须与导入入口**判同一件事**。
/// 判据分两处写，迟早出现「识别说它是裸库、导入却说不认识」这种最气人的错配。
/// 导出侧原有行为一个字未动 —— [_looksLikeBareLibrary] 仍是这里的实现。
bool looksLikeBareLibrary(Map<String, dynamic> j) => _looksLikeBareLibrary(j);

bool _looksLikeBareLibrary(Map<String, dynamic> j) {
  if (!j.containsKey('version')) return false;
  const List<String> lists = <String>[
    'books',
    'notebooks',
    'folders',
    'tags',
    'records',
  ];
  for (final String k in lists) {
    if (j.containsKey(k)) return true;
  }
  return false;
}

/// 把「实际是什么」说成人话。错误消息里只说「期望 X」没有用 ——
/// 用户手里那份文件到底哪里不对，得靠这句话。
String _describe(Object? v) {
  if (v == null) return '缺失';
  if (v is String) return '"' + v + '"';
  return v.runtimeType.toString();
}
