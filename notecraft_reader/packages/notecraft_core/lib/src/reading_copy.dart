/// 数据层 · 阅读副本（豆包文档「模式三：裸文档迁移」——只带走阅读素材）
///
/// ## 为什么另起一份，而不是给 [exportToJson] 加一个参数
///
/// 整库导出（library_export.dart）是**备份**，语义是「全都要」：书、笔记本、
/// 文件夹、标签、复习卡、页间链接、子块批注，一个不落。阅读副本要的恰好相反：
/// 「我的笔记一条都不带」。两者字段集合不同、导入校验路径不同、书的去重口径
/// 也不同 —— 塞进同一个函数，早晚会出现「备份顺手少带了一批笔记」这种没人
/// 会发现的错。所以这里是一份独立的小信封，不碰 [exportToJson]。
///
/// ## 带走什么、丢掉什么
///
/// 带走：
///   * 这本书的固有信息（文件名 / 作者 / 大小 / 路径 / 页数 / 文件时间 / 底色）；
///   * 保留下来的高亮 —— 每条只留 `page / kind / text / rects / color /
///     start / length` 七项。
///
/// 这七项是「把高亮精确画在原文上」的最小集合：[Markup.rects] 是几何，
/// [Markup.start] / [Markup.length] 是文本流坐标 —— 前者用于渲染，后者在换
/// 字号之后更稳，两样都得有。丢掉 [Markup.comment]（用户自己写的话）、
/// [Markup.blocks]（子块同样是用户写的内容）、id、notebookId、时间戳。
///
/// 丢掉所有引用指针与账目：id、notebookId、树挂载关系、页间链接（[BookLink]）、
/// 复习卡（[GenericNoteRecord]）、文件夹、标签、其它书、其它书的摘录。
/// **阅读副本里不存在「这条笔记属于谁」这个问题** —— 它是剪报，不是账本。
///
/// ## 为什么默认只带 [MarkupKind.highlight]
///
/// 豆包文档的原话是「可选保留：纯色块高亮（仅视觉标记，**不绑定任何笔记引用**）」。
/// 本仓七种摘录里只有 highlight 是这个东西：下划线 / 波浪线 / 删除线是另一层
/// 标注，方框批注自带文字入口，图片摘录要带图，手写墨迹要带笔迹数据。所以默认
/// `keepKinds = {highlight}`，而且**做成参数**：将来界面要加一个「也保留下划线」
/// 的勾选，改的是调用点，不是数据层。
///
/// ## 三条约定（与 library_export.dart 同一套）
///
/// 1) **只做明文 JSON**：不压缩、不加密 —— 收件人用记事本就能打开看一眼。
/// 2) **导出只读**：不改传进来的库，一个字段都不写。副本是「看一眼」；「看一眼」
///    把原库改了是最难查的那种 bug。
/// 3) **导入先校验再落地**：format / version / 每一条高亮的字段类型，任何一处
///    不对就整份拒绝、抛 [LibraryFormatException]，**目标库一个字不动**。宁可
///    让用户看到一句「这份文件不对」，也不要把半份数据读成一个看起来正常的
///    东西 —— 它一旦被存盘就等于替用户改了库。
///
/// id 的重编发生在**导入侧**：出口一个 id 都不写，读回来时全部用目标库的
/// [LibraryService.ids] 现生成（书行若命中去重则沿用既有的那个 id）。
library;

import 'dart:convert';

import 'migrations.dart';
import 'models.dart';
import 'store.dart';

/// 阅读副本信封上的格式标记。
///
/// 与 [kLibraryExportFormat] **必须分开**：两份文件的导入校验路径完全不同
/// （整库导出按库格式 + 迁移链读，阅读副本按这份小信封读）。共用标记的话，
/// 用户拿一份整库备份点「导入阅读副本」，会被当成「一份结构不完整的副本」；
/// 而真正该给他的回答是「这不是阅读副本，是整份备份，请走导入备份那条路」。
const String kReadingExportFormat = 'notecraft-reading-copy';

/// 阅读副本的格式版本。**只增不改** —— 改了以后，所有旧副本都会被当成
/// 「不是副本」拒掉。
///
/// v1 = 首版：一本书 + 若干条纯色高亮（page / kind / text / rects / color /
///      start / length）。以后加字段就走 v2，并在 [ReadingCopy.fromJson] 里
///      按版本号放行旧文件。
const int kReadingExportVersion = 1;

/// 默认保留的摘录类型：只有纯色块高亮（见文件头注释）。
const Set<MarkupKind> kReadingCopyDefaultKeepKinds = <MarkupKind>{
  MarkupKind.highlight,
};

/// 副本里的一条高亮。
///
/// 单列一个类而不是让导入侧在 Map 上现取键：导出与导入按同一个形状读写，
/// 就不会出现「导出写 page、导入读 pageNo」这种低级错配。
class ReadingHighlight {
  const ReadingHighlight({
    required this.page,
    required this.kind,
    required this.text,
    required this.rects,
    required this.color,
    this.start,
    this.length,
  });

  /// 0 基页号。
  final int page;

  final MarkupKind kind;

  /// 摘录原文。
  final String text;

  /// 逐行矩形 —— 把高亮画在原文上靠它。
  final List<Rect4> rects;

  /// #RRGGBB。
  final String color;

  /// 文本流里的起点与长度。属于最小集合，但不强制有：老数据里可能缺。
  final int? start;
  final int? length;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'page': page,
        'kind': kind.name,
        'text': text,
        'rects': rects.map((Rect4 r) => r.toJson()).toList(),
        'color': color,
        'start': start,
        'length': length,
      };

  /// [index] 只用来把错误消息说到「第几条」—— 一份副本坏了，用户要能知道坏在哪。
  static ReadingHighlight fromJson(Map<String, dynamic> j, int index) {
    final String where = '第 ' + (index + 1).toString() + ' 条高亮';
    return ReadingHighlight(
      page: _requireInt(j['page'], 'page', where),
      // 认不出的类目名落到 highlight（与全仓「认不出的 id 不许崩」同一条规矩）：
      // 副本是给别人看的，为一个拼错的类目名让整份文件读不进来并不值得。
      kind: markupKindFromName(_requireString(j['kind'], 'kind', where)),
      text: _requireString(j['text'], 'text', where),
      rects: _requireRects(j['rects'], where),
      color: _requireString(j['color'], 'color', where),
      start: _optionalInt(j['start'], 'start', where),
      length: _optionalInt(j['length'], 'length', where),
    );
  }
}

/// 副本里那本书的固有信息。
///
/// **故意只有这几项**：书名（[Book.title] 由文件名现算）、作者、大小、路径、
/// 页数、文件时间、封面色块。星级 / 标签 / 备注是「用户读完的状态」，
/// 失落标记是账目，缩略图路径是这台机器上的缓存文件 —— 都不是素材。
class ReadingBook {
  const ReadingBook({
    required this.fileName,
    this.author = '',
    this.sizeBytes = 0,
    this.path = '',
    this.pageCount = 0,
    this.fileTime,
    this.color = 0xFF8A8A8A,
  });

  final String fileName;
  final String author;
  final int sizeBytes;
  final String path;
  final int pageCount;
  final DateTime? fileTime;
  final int color;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fileName': fileName,
        'author': author,
        'sizeBytes': sizeBytes,
        'path': path,
        'pageCount': pageCount,
        'fileTime': fileTime?.toIso8601String(),
        'color': color,
      };

  static ReadingBook fromJson(Map<String, dynamic> j) {
    final String fileName = _requireString(j['fileName'], 'fileName', 'book');
    if (fileName.trim().isEmpty) {
      throw const LibraryFormatException('阅读副本里的书没有文件名：读回来只能建一个没有身份的书壳。');
    }
    final Object? rawAt = j['fileTime'];
    return ReadingBook(
      fileName: fileName,
      author: j['author'] as String? ?? '',
      sizeBytes: _optionalInt(j['sizeBytes'], 'sizeBytes', 'book') ?? 0,
      path: j['path'] as String? ?? '',
      pageCount: _optionalInt(j['pageCount'], 'pageCount', 'book') ?? 0,
      // 时间读不出来不算错：它只用于显示与排序，缺了就当不知道。
      fileTime: rawAt is String ? DateTime.tryParse(rawAt) : null,
      color: _optionalInt(j['color'], 'color', 'book') ?? 0xFF8A8A8A,
    );
  }
}

/// 一份阅读副本的结构。
class ReadingCopy {
  const ReadingCopy({
    required this.format,
    required this.version,
    required this.exportedAt,
    required this.notebookName,
    required this.book,
    required this.highlights,
    required this.meta,
  });

  /// 恒为 [kReadingExportFormat]。
  final String format;

  /// 副本格式版本。
  final int version;

  /// 导出时间，UTC —— 副本会被拷到别的机器、别的时区。
  final DateTime exportedAt;

  /// 读回来要建的那个笔记本的名字。
  ///
  /// 存名字而不是存「原来属于哪个笔记本的 id」，是有意的：阅读副本不带笔记本
  /// 身份（带了就是一条引用指针），但读回来的人得看到一个像样的笔记本标题。
  final String notebookName;

  final ReadingBook book;

  final List<ReadingHighlight> highlights;

  /// 给人看的计数，不参与解析（可以被人手改，真值一律以 book / highlights 为准）。
  final Map<String, dynamic> meta;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'format': format,
        'version': version,
        'exportedAt': exportedAt.toIso8601String(),
        'notebookName': notebookName,
        'book': book.toJson(),
        'highlights': highlights.map((ReadingHighlight h) => h.toJson()).toList(),
        'meta': meta,
      };

  /// 从已解析的 Map 读一份副本。**严格校验，任何一项不对都抛。**
  static ReadingCopy fromJson(Map<String, dynamic> j) {
    final Object? format = j['format'];
    if (format != kReadingExportFormat) {
      throw LibraryFormatException(
        '这不是 Notecraft 的阅读副本：期望 format 为 "' +
            kReadingExportFormat +
            '"，实际是 ' +
            _describe(format) +
            '。整库备份请走 importFromJson —— 那是另一个入口。',
      );
    }

    final Object? rawVersion = j['version'];
    if (rawVersion is! num) {
      throw LibraryFormatException(
        '阅读副本缺少可用的 version 字段（实际是 ' +
            _describe(rawVersion) +
            '），无法判断它是哪个版本写的。',
      );
    }
    final int version = rawVersion.toInt();
    if (version > kReadingExportVersion) {
      throw LibraryFormatException(
        '这份阅读副本是更新版本的 Notecraft 写的（v' +
            version.toString() +
            '，本版本只认到 v' +
            kReadingExportVersion.toString() +
            '）。请先升级软件再导入：认不出的字段会被丢掉。',
      );
    }
    if (version < 1) {
      throw LibraryFormatException(
        '阅读副本的 version 是 ' + version.toString() + '，不是合法版本号。',
      );
    }

    final Object? name = j['notebookName'];
    if (name is! String || name.trim().isEmpty) {
      throw LibraryFormatException(
        '阅读副本缺少笔记本名字（实际是 ' +
            _describe(name) +
            '）：读回来的新笔记本会是一格没有标题的空白。',
      );
    }

    final Object? rawBook = j['book'];
    if (rawBook is! Map) {
      throw LibraryFormatException(
        '阅读副本里没有 book 段（实际是 ' + _describe(rawBook) + '），没有书可以还原。',
      );
    }

    final Object? rawHighlights = j['highlights'];
    if (rawHighlights is! List) {
      throw LibraryFormatException(
        '阅读副本里没有 highlights 段（实际是 ' +
            _describe(rawHighlights) +
            '），无从知道要还原哪些高亮。',
      );
    }
    final List<ReadingHighlight> highlights = <ReadingHighlight>[];
    for (int i = 0; i < rawHighlights.length; i++) {
      final Object? h = rawHighlights[i];
      if (h is! Map) {
        throw LibraryFormatException(
          '阅读副本的第 ' + (i + 1).toString() + ' 条高亮不是一个对象（实际是 ' + _describe(h) + '）。',
        );
      }
      highlights.add(ReadingHighlight.fromJson(h.cast<String, dynamic>(), i));
    }

    final Object? rawAt = j['exportedAt'];
    final DateTime? exportedAt = rawAt is String ? DateTime.tryParse(rawAt) : null;
    final Object? rawMeta = j['meta'];
    return ReadingCopy(
      format: kReadingExportFormat,
      version: version,
      // 导出时间读不出来不算错：它只用于显示，缺了就用「现在」占位。
      exportedAt: (exportedAt ?? DateTime.now()).toUtc(),
      notebookName: name.trim(),
      book: ReadingBook.fromJson(rawBook.cast<String, dynamic>()),
      highlights: highlights,
      meta: rawMeta is Map ? rawMeta.cast<String, dynamic>() : <String, dynamic>{},
    );
  }

  /// 从文本读一份副本：先解 JSON，再按上一条严格校验。
  static ReadingCopy parse(String text) {
    if (text.trim().isEmpty) {
      throw const LibraryFormatException('文件是空的，没有阅读副本可以导入。');
    }
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException catch (e) {
      // 原样带上解析器的说法：它能指出「第几行第几个字符」。
      throw LibraryFormatException('不是合法的 JSON：' + e.message);
    }
    if (raw is! Map) {
      throw LibraryFormatException(
        '阅读副本的最外层应该是一个 JSON 对象，实际是 ' + _describe(raw) + '。',
      );
    }
    return ReadingCopy.fromJson(raw.cast<String, dynamic>());
  }

  @override
  String toString() =>
      'ReadingCopy(v' +
      version.toString() +
      ', ' +
      notebookName +
      ', ' +
      highlights.length.toString() +
      ' 条高亮)';
}

/// 把**一本书**导成一份阅读副本。
///
/// [keepKinds] 为空时用 [kReadingCopyDefaultKeepKinds]（只有纯色高亮）。传一个
/// 空的 Set 表示「一条高亮都不带，只要原文」—— 那也是一个正当的用法。
///
/// [now] 只给测试用：导出时间进文件，不固定住就没法断言。
///
/// **只读**：函数体一个字段都不写回 [lib]，测试用整库 JSON 快照钉住这一点。
///
/// 找不齐 [bookId] 对应的书时抛 [ArgumentError]（调用方给错了 id，是代码错，
/// 不是数据坏 —— 与 [LibraryFormatException] 的两种失败分得开）。
String exportReadingCopy(
  Library lib,
  String bookId, {
  Set<MarkupKind>? keepKinds,
  DateTime? now,
}) {
  final Book? book = lib.bookById(bookId);
  if (book == null) {
    throw ArgumentError.value(
      bookId,
      'bookId',
      '书库里没有这本书（id 不存在），导不出阅读副本。',
    );
  }
  final Set<MarkupKind> kinds = keepKinds ?? kReadingCopyDefaultKeepKinds;

  // 只收**书级**摘录：[Markup.notebookId] 非空的那批属于「某个笔记本」，
  // 而阅读副本要丢掉的正是笔记本身份 —— 它们的语义是「这本笔记本里的东西」，
  // 跟着走就得往副本里写一个 notebookId，那才是真正的漏引用。
  final List<Markup> kept = <Markup>[
    for (final Markup m in lib.markups)
      if (m.bookId == bookId && m.notebookId == null && kinds.contains(m.kind)) m,
  ]..sort(_compareReadingOrder);

  final List<ReadingHighlight> highlights = <ReadingHighlight>[
    for (final Markup m in kept)
      ReadingHighlight(
        page: m.page,
        kind: m.kind,
        text: m.text,
        // 拷一份几何：副本不该持有原库的列表引用，免得导出后原库再动一下，
        // 编出来的 JSON 就跟着变了。
        rects: List<Rect4>.of(m.rects),
        color: m.color,
        start: m.start,
        length: m.length,
      ),
  ];

  final ReadingCopy copy = ReadingCopy(
    format: kReadingExportFormat,
    version: kReadingExportVersion,
    exportedAt: (now ?? DateTime.now()).toUtc(),
    notebookName: _defaultReadingName(book),
    book: ReadingBook(
      fileName: book.fileName,
      author: book.author,
      sizeBytes: book.sizeBytes,
      path: book.path,
      pageCount: book.pageCount,
      fileTime: book.fileTime,
      color: book.color,
    ),
    highlights: highlights,
    meta: <String, dynamic>{
      'title': book.title,
      'pages': book.pageCount,
      'highlights': highlights.length,
    },
  );
  return jsonEncode(copy.toJson());
}

/// 把一份阅读副本读回 [into] 那个库里。
///
/// 做的三件事：
///   1. 校验信封 —— 不是本格式 / 版本太新 / 字段坏了，整份拒绝、抛
///      [LibraryFormatException]，**此前的库一个字不动**；
///   2. 建/复用书（同一本书已在库里就沿用去重口径，见 [LibraryService.importBook]）；
///   3. 建一个新笔记本，把每条高亮建成**书级**摘录（notebookId 留空），
///      并在新笔记本的大纲根下各挂一个平铺节点（title 用摘录文字）。
///
/// 为什么高亮也要有节点：让「阅读副本」在本仓里也是一个**能正常显示和计数**的
/// 笔记本（[Library.markupsOf] / [Library.noteCountOf] 才有东西可看），而不是一批
/// 没有窗口看得见的孤儿笔记。丢的是**原来的树形**（父子挂载关系），不是
/// 「笔记本里能看见」这件事。文档第 321 行要的「点击无跳转」由「没有 comment /
/// 没有子块 / 没有页间链接」自然满足，不靠把节点做成不可点 —— 后者会与
/// [Library.noteStateOf] 的现有口径打架。
///
/// [notebookName] 只在非空白时覆盖副本自带的名字：收件人把「《政府论》 阅读副本」
/// 改成「老王给的那份」是他的事，而空名字建出来的笔记本在列表里就是一行空白。
///
/// **纯函数**：除了往 [into] 里加东西，不读盘、不写盘、不碰全局状态。
Library importReadingCopy(
  String text,
  LibraryService into, {
  String? notebookName,
}) {
  final ReadingCopy copy = ReadingCopy.parse(text);

  final Book book = _mergeBook(into, copy.book);
  final String name = notebookName == null || notebookName.trim().isEmpty
      ? copy.notebookName
      : notebookName.trim();
  final Notebook nb = into.addNotebook(name, bookIds: <String>[book.id]);
  for (final ReadingHighlight h in copy.highlights) {
    // 复用 [LibraryService.addTextExcerpt]：它一处负责「新摘录的 id、书级归属
    // （notebookId 留空）、大纲节点（title 用摘录文字、平铺挂到根下）」。在这里
    // 重写一遍就等于把同一套规则抄成两份，将来改一处必漏一处。
    into.addTextExcerpt(
      notebookId: nb.id,
      bookId: book.id,
      page: h.page,
      text: h.text,
      rects: h.rects,
      kind: h.kind,
      color: h.color,
      start: h.start,
      length: h.length,
    );
  }
  return into.library;
}

/// 把副本里的书合进目标库。
///
/// 去重不自己写：走 [LibraryService.importBook] 的现成口径（同路径，或同名且
/// 大小一致视为同一本）——「同一本书在库里出现两份，之后所有笔记本的 bookIds
/// 都会指得乱七八糟」这条代价，那个函数已经替全仓扛着了。
Book _mergeBook(LibraryService into, ReadingBook b) {
  final int before = into.library.books.length;
  final Book book = into.importBook(
    fileName: b.fileName,
    path: b.path,
    sizeBytes: b.sizeBytes,
    pageCount: b.pageCount,
    fileTime: b.fileTime,
    color: b.color,
  );
  // 只在**真新建了一行**时补作者：命中去重说明这本书已经是这个库的资产，
  // 不该被一份从别处来的副本改写。（importBook 自己会补 sizeBytes / pageCount /
  // path / fileTime —— 那是它既有口径，不是这里新加的。）
  if (into.library.books.length > before) {
    book.author = b.author;
  }
  return book;
}

/// 阅读副本的默认笔记本名。
///
/// 不抄源笔记本的名字：那要先决定「这本书的三个笔记本里抄哪一个」，而这个决定
/// 本层做不了（调用方只给了 bookId）。用书名现算，同一本书导出多少次都一样。
String _defaultReadingName(Book book) => book.title + ' 阅读副本';

/// 阅读顺序：先页号，再文本流起点，再长度，最后用 id 收尾。
///
/// 为什么排序：阅读副本按原文顺序读下来才顺，导入侧建出的平铺节点也就是这个
/// 顺序。为什么最后要用 id 收尾：List.sort 不保证稳定，没有兜底键时两条同值的
/// 高亮在两次导出里可能换位，「同一本书导出两次逐字相同」就立不住了。
int _compareReadingOrder(Markup a, Markup b) {
  if (a.page != b.page) return a.page.compareTo(b.page);
  final int as = a.start ?? -1;
  final int bs = b.start ?? -1;
  if (as != bs) return as.compareTo(bs);
  final int al = a.length ?? -1;
  final int bl = b.length ?? -1;
  if (al != bl) return al.compareTo(bl);
  return a.id.compareTo(b.id);
}

int _requireInt(Object? v, String what, String where) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  throw LibraryFormatException(
    where + ' 的 ' + what + ' 不是数字（实际是 ' + _describe(v) + '）。',
  );
}

int? _optionalInt(Object? v, String what, String where) =>
    v == null ? null : _requireInt(v, what, where);

String _requireString(Object? v, String what, String where) {
  if (v is String) return v;
  throw LibraryFormatException(
    where + ' 的 ' + what + ' 不是字符串（实际是 ' + _describe(v) + '）。',
  );
}

/// 逐行矩形：必须是 [[x, y, w, h], ...]。
///
/// 这里**宁可整份拒绝**：几何是高亮能画在原文上的唯一依据，缺一个数就画不准，
/// 而画歪的高亮比没有高亮更让人困惑。
List<Rect4> _requireRects(Object? v, String where) {
  if (v is! List) {
    throw LibraryFormatException(
      where + ' 的 rects 不是列表（实际是 ' + _describe(v) + '），没有几何就画不准高亮。',
    );
  }
  final List<Rect4> out = <Rect4>[];
  for (int i = 0; i < v.length; i++) {
    final Object? e = v[i];
    if (e is! List || e.length < 4) {
      throw LibraryFormatException(
        where + ' 的第 ' + (i + 1).toString() + ' 个矩形不是 [x, y, w, h] 四元组（实际是 ' + _describe(e) + '）。',
      );
    }
    out.add(Rect4(
      _numAt(e[0], where, i),
      _numAt(e[1], where, i),
      _numAt(e[2], where, i),
      _numAt(e[3], where, i),
    ));
  }
  return out;
}

double _numAt(Object? v, String where, int i) {
  if (v is num) return v.toDouble();
  throw LibraryFormatException(
    where + ' 的第 ' + (i + 1).toString() + ' 个矩形里有非数字（实际是 ' + _describe(v) + '）。',
  );
}

/// 把「实际是什么」说成人话 —— 错误消息里只说「期望 X」没有用。
String _describe(Object? v) {
  if (v == null) return '缺失';
  if (v is String) return '"' + v + '"';
  return v.runtimeType.toString();
}
