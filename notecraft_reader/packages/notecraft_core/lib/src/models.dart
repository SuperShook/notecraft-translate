/// Notecraft 数据层 · 模型与序列化（纯 Dart，不依赖 Flutter，可单独测试）
///
/// ## 四种对象，别混
///
/// * **书（[Book]）** —— 纯资源。只有固有信息：文件名、格式、大小、所在位置、
///   页数、文件时间、首页缩略图。**用户的书架上永远看不到它**，它安静躺在
///   书籍库里等着被某个笔记本打开。
/// * **笔记本（[Notebook]）** —— 这个系统的**操作单元**，也就是「书架上的那本书」。
///   它承载主力书、学习进度、星级、标签、备注、置顶、笔记摘录、手写笔迹、
///   freespace 与心得体会。用户日常摆弄的全是它。
/// * **文件夹（[BookFolder]）** —— 笔记本的**索引**，不是存储结构。一个笔记本
///   可以同时出现在多个文件夹里；删掉文件夹不动笔记本，也不动书。
/// * **标签（[Tag]）** —— 挂在笔记本上。颜色属于标签本身，不属于「某个笔记本上
///   的这个标签」，所以换一次色全库同名标签一起改。
///
/// 书与笔记本是**多对多**：同一本书可以同时进多个笔记本。
/// 进度与缩略图只看**主力书**（[Notebook.primaryId]）。
///
/// ## 三条设计约定
///
/// 1) 摘录同时保存「页号 + 文本流区间 + 逐行矩形」，重新打开文件位置不丢；
/// 2) 大纲与脑图共用同一棵树（扁平列表 + parentId），增删改简单，以后做同步也方便；
/// 3) 文件带 version 字段，便于以后升级格式。
library;

import 'link.dart';
import 'migrations.dart';

/// 摘录类型。命名会直接写进 JSON，所以以后不要改名，只增不减。
enum MarkupKind { highlight, underline, wavy, strike, boxComment, imageExcerpt, ink }

MarkupKind markupKindFromName(String name) => MarkupKind.values.firstWhere(
      (k) => k.name == name,
      orElse: () => MarkupKind.highlight,
    );
/// 子块类型。命名会写进 JSON，只增不减。
///
/// [text] / [quote] / [image] / [formula] 是第一批（image 与 formula 还没有
/// 编辑界面）；[heading] 与 [listItem] 是富文本第二档加的两种段落类型 ——
/// 它们**只改呈现**，不改文本内容。
enum MarkupBlockKind { text, quote, image, formula, heading, listItem }

MarkupBlockKind markupBlockKindFromName(String name) =>
    MarkupBlockKind.values.firstWhere(
      (k) => k.name == name,
      orElse: () => MarkupBlockKind.text,
    );

/// 段内样式。命名会写进 JSON，只增不减。
///
/// 注意：链接**不是**样式，而是 [InlineRun.href] 这个属性 —— 判据统一为
/// 「href != null」。这样从根上避免「有 link 样式但没地址」那样的半截状态，
/// 所以这里永远不会有 InlineStyle.link。
enum InlineStyle { bold, italic }

/// 链接地址的归一：前后空白去掉；trim 之后是空串就当成「没有链接」。
String? cleanHref(String? href) {
  final String h = href?.trim() ?? '';
  return h.isEmpty ? null : h;
}

InlineStyle? inlineStyleFromName(String name) {
  for (final s in InlineStyle.values) {
    if (s.name == name) return s;
  }
  return null;
}

/// 一段带样式的文字：**只描述样式，不携带文本**。
///
/// [start] / [length] 是相对所属 [MarkupBlock.text] 的 **UTF-16 码元偏移**
/// （与 Dart 的 String.substring 口径一致），不是 rune 偏移、不是字节偏移。
///
/// 铁律：runs **永远不改变 block.text 一个字**。样式只影响呈现；搜索索引、
/// 涂黄定位、锚点全部只认 text。谁要是为了加粗往 text 里插标记，就是把
/// 这个项目最值钱的东西（文本锚点）弄坏。
class InlineRun {
  InlineRun({
    required this.start,
    required this.length,
    Set<InlineStyle>? styles,
    String? href,
  })  : styles = styles ?? <InlineStyle>{},
        // 链接在这里就归一：trim 后空串等于「没有链接」，别让空串链接流出去。
        href = cleanHref(href);

  final int start;
  final int length;
  final Set<InlineStyle> styles;

  /// 这一段文字的链接地址；null = 不是链接。
  ///
  /// 链接是**属性**不是样式（见 [InlineStyle] 上的说明）：判据统一为
  /// 「href != null」，所以「加链接」只是把这一段的 href 设上，
  /// 加粗斜体照旧，文本一个字都不动。
  final String? href;

  /// 与 [start] 组成左闭右开区间 [start, end)。
  int get end => start + length;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'start': start,
        'length': length,
        'styles': styles.map((s) => s.name).toList(),
        // 不是链接就不写这个键：v4 的文件里没有 href 就是 null，双向都安全。
        if (href != null) 'href': href,
      };

  /// 认不出来的样式名直接跳过（新版本写的文件给旧版本读，不该整条丢掉）。
  static InlineRun fromJson(Map<String, dynamic> j) {
    final Set<InlineStyle> styles = <InlineStyle>{};
    for (final s in (j['styles'] as List<dynamic>? ?? <dynamic>[])) {
      final InlineStyle? st = inlineStyleFromName(s as String);
      if (st != null) styles.add(st);
    }
    return InlineRun(
      start: (j['start'] as num?)?.toInt() ?? 0,
      length: (j['length'] as num?)?.toInt() ?? 0,
      styles: styles,
      // 缺字段（旧 v4 文件）就是 null；构造函数会把空串也归一成 null。
      href: j['href'] as String?,
    );
  }

  /// href 是可空的，光靠 href: null 分不清「没传」和「要清空链接」，
  /// 所以清链接要用 clearHref: true。
  InlineRun copyWith({
    int? start,
    int? length,
    Set<InlineStyle>? styles,
    String? href,
    bool clearHref = false,
  }) =>
      InlineRun(
        start: start ?? this.start,
        length: length ?? this.length,
        styles: styles ?? <InlineStyle>{...this.styles},
        href: clearHref ? null : (href ?? this.href),
      );

  /// 逐字段比（styles 比集合内容，不比 Set 实例）。setBlockRuns 的
  /// 「只写真的变过的」靠它，测试也比它。
  @override
  bool operator ==(Object other) =>
      other is InlineRun &&
      other.start == start &&
      other.length == length &&
      other.styles.length == styles.length &&
      other.styles.containsAll(styles) &&
      other.href == href;

  @override
  int get hashCode => Object.hash(
        start,
        length,
        Object.hashAllUnordered(styles.map((s) => s.name)),
        href,
      );

  @override
  String toString() =>
      'InlineRun($start,$length,{${styles.map((s) => s.name).join(',')}}'
      '${href == null ? '' : ',$href'})';
}

/// 一条笔记在某个笔记本里的状态 —— 界面照着它决定灰显、标识与可不可跳转。
///
/// 单列一个枚举而不是让界面拼条件：状态是**四选一**的划分，用 bool 组合表达
/// （isLost && !isExternal）会漏组合、也会让「失落笔记被误判成外链」这种错误
/// 无从在类型上被发现。判定入口见 [Library.noteStateOf]。
enum NoteState {
  /// 正常：老家书活着且属于这个笔记本，可见可跳转。
  live,

  /// 外链：老家书活着，但不在这个笔记本里（甲案，灰显 + 可「把书加回来」）。
  externalRef,

  /// 失落笔记：老家书已失落（[Book.isLost]）—— 不可跳转，按书显示标识与书名。
  lostBook,

  /// 悬空：节点没挂摘录、或摘录已被删 —— 坏数据，不可跳转。
  dangling,
}

/// 书文件的格式。书架上看不到它，但书籍库的筛选与排序按它分。
enum BookFormat { pdf, epub, mobi, other }

/// 判一本书的格式。
///
/// 参数可以是完整的文件名（`政治学通识.EPUB`）也可以只是扩展名（`epub`）——
/// **两种都要收**。调用点里天然会出现两种写法（导入时手上只有文件名，
/// 反序列化时可能只有扩展名），只认一种的话另一种会静默退回 [BookFormat.other]，
/// 表现为「导进来的 EPUB 全都显示成 OTHER」，而不会报任何错。
///
/// 不认的一律退回 [BookFormat.other]，绝不抛异常 ——
/// 书库里混进一个 .djvu 不该让整次导入失败。
BookFormat bookFormatFromExt(String nameOrExt) {
  final String s = nameOrExt.toLowerCase().trim();
  final int dot = s.lastIndexOf('.');
  // 末尾有点（`a.`）时取空串，让它会掉进 default 而不是把整串当扩展名。
  final String ext = dot >= 0 ? s.substring(dot + 1) : s;
  switch (ext) {
    case 'pdf':
      return BookFormat.pdf;
    case 'epub':
      return BookFormat.epub;
    case 'mobi':
    case 'azw3':
      return BookFormat.mobi;
    default:
      return BookFormat.other;
  }
}

/// 把字节数写成人看的：`12.2 MB`。小于 1 MB 显 KB，大于 1 GB 显 GB。
String humanSize(int bytes) {
  if (bytes <= 0) return '—';
  const int kb = 1024;
  const int mb = kb * 1024;
  const int gb = mb * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  return '${(bytes / kb).toStringAsFixed(0)} KB';
}

/// 矩形：x, y, 宽, 高。坐标是「相对页面左上角」的点（与页面渲染单位一致），
/// 不随窗口缩放变化——缩放只影响显示。
class Rect4 {
  const Rect4(this.x, this.y, this.w, this.h);

  final double x;
  final double y;
  final double w;
  final double h;

  List<double> toJson() => <double>[x, y, w, h];

  static Rect4 fromJson(List<dynamic> a) => Rect4(
        (a[0] as num).toDouble(),
        (a[1] as num).toDouble(),
        (a[2] as num).toDouble(),
        (a[3] as num).toDouble(),
      );

  @override
  bool operator ==(Object other) =>
      other is Rect4 && other.x == x && other.y == y && other.w == w && other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'Rect4($x, $y, $w, $h)';
}

// ─────────────────────────────────────────────────────────────────────────────
// 书：纯资源
// ─────────────────────────────────────────────────────────────────────────────

/// 一本书。**只有固有信息**。
///
/// 进度、星级、标签、备注、置顶、上次打开、改名、笔记数量**全都不在这里** ——
/// 那些是用户的读完状态，属于笔记本。这个区分是整个模型的地基：
/// 同一本《政府论》进了两个笔记本，两个笔记本的进度本来就该各走各的。
class Book {
  Book({
    required this.id,
    required this.fileName,
    required this.format,
    this.author = '',
    this.sizeBytes = 0,
    this.path = '',
    this.pageCount = 0,
    DateTime? fileTime,
    DateTime? addedAt,
    this.thumbPath,
    this.color = 0xFF8A8A8A,
    this.rating = 0,
    List<String>? tags,
    this.remark = '',
    this.lostAt,
  })  : fileTime = fileTime ?? DateTime.fromMillisecondsSinceEpoch(0),
        addedAt = addedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        tags = tags ?? <String>[];

  final String id;

  /// 带扩展名的文件名，例如 `政治学通识.epub`。书名由 [title] 现算。
  String fileName;

  BookFormat format;

  /// 作者。从 PDF 的 `/Author` 或 EPUB 的 `dc:creator` 读出来。
  ///
  /// **可以为空串，而且经常为空** —— 这两个字段在真实文件里缺得厉害，
  /// PDF 里还常塞着 `Microsoft Word` 这类根本不是人名的值。界面负责判断
  /// 「像不像一个人名」，模型层不做这个决定：模型只管把读到的东西存下来。
  String author;

  /// 字节数。0 表示还没读到。
  int sizeBytes;

  /// 磁盘上的完整路径。网页版拿不到时为空，只留文件名。
  String path;

  /// 总页数。PDF 打开即知；EPUB 要排完版才知道，所以 0 是正常状态。
  int pageCount;

  /// 文件自身的时间（修改时间）。书籍库「按修改时间排」用它。
  DateTime fileTime;

  /// 加进书籍库的时间。书籍库「按加入时间排」用它 ——
  /// 与 [fileTime] 是两个字段：批量导入时加入时间几乎一样，而修改时间能拉出一条
  /// 有意义的时间线。
  DateTime addedAt;

  /// 首页缩略图缓存文件的路径。为空表示还没生成，界面退回 [color] 铺满。
  String? thumbPath;

  /// 没有缩略图时铺满色块用的颜色（ARGB）。
  int color;

  /// 0–5。0 表示未评分。**书自己的**星级 —— 同一本书出现在多个笔记本里时
  /// 共用它；与笔记本自己的 [Notebook.rating] 是两笔账（那是「这本文子」的评价）。
  int rating;

  /// 书自己的标签名。真身仍在 [Library.tags] 那张共用表里，与笔记本的标签
  /// 同一张表、同一套颜色 —— 只是挂的人不同。
  List<String> tags;

  /// 书自己的备注。
  String remark;

  /// 这本书被 [LibraryService.removeBook] 标记为「失落」的时刻；null = 正常书。
  ///
  /// **软删除，行留着**：用户要的是「保留原笔记的所有状态，只是把它们变灰，
  /// 按书打一个失落标签，并且显示它曾经的书名」。书名是 [title] 现算出来的，
  /// 把行删掉就只能往摘录里抄一份书名快照 —— 那是两份真相，与 [isExternalRef]、
  /// [noteCountOf] 的既有口径相悖。留着行，id 与书名都还在，标识天然可区分。
  ///
  /// 老文件没有这个键 → 读成 null，即「未失落」（见 [fromJson]）。这是纯加可选
  /// 字段，双向都安全，所以**不动库格式版本号**（与 v4 的 InlineRun.href 同一先例）。
  DateTime? lostAt;

  /// 这本书是不是「失落」的 —— 界面据此灰显、不可跳转、按书显示标识与原书名。
  bool get isLost => lostAt != null;

  /// 这本书还能不能打开。失落书打不开（数据层能判的就这一条：
  /// 「行在不在、失没失落」；文件在不在磁盘上数据层不知道）。
  bool get canOpen => !isLost;

  /// 书名：文件名去掉扩展名。**不单独存** —— 存了就有两个真相，
  /// 用户改文件名之后界面上会出现两个不一样的书名。
  String get title {
    final int i = fileName.lastIndexOf('.');
    return i > 0 ? fileName.substring(0, i) : fileName;
  }

  String get ext {
    final int i = fileName.lastIndexOf('.');
    return i > 0 ? fileName.substring(i + 1).toLowerCase() : '';
  }

  String get formatLabel => format.name.toUpperCase();

  String get sizeLabel => humanSize(sizeBytes);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'fileName': fileName,
        'format': format.name,
        'author': author,
        'sizeBytes': sizeBytes,
        'path': path,
        'pageCount': pageCount,
        'fileTime': fileTime.toIso8601String(),
        'addedAt': addedAt.toIso8601String(),
        'thumbPath': thumbPath,
        'color': color,
        'rating': rating,
        'tags': tags,
        'remark': remark,
        'lostAt': lostAt?.toIso8601String(),
      };

  static Book fromJson(Map<String, dynamic> j) => Book(
        id: j['id'] as String,
        fileName: j['fileName'] as String? ?? '',
        format: BookFormat.values.firstWhere(
          (f) => f.name == (j['format'] as String? ?? ''),
          orElse: () => bookFormatFromExt(j['fileName'] as String? ?? ''),
        ),
        sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
        path: j['path'] as String? ?? '',
        pageCount: (j['pageCount'] as num?)?.toInt() ?? 0,
        fileTime: DateTime.tryParse(j['fileTime'] as String? ?? ''),
        addedAt: DateTime.tryParse(j['addedAt'] as String? ?? ''),
        thumbPath: j['thumbPath'] as String?,
        color: (j['color'] as num?)?.toInt() ?? 0xFF8A8A8A,
        rating: (j['rating'] as num?)?.toInt() ?? 0,
        tags: ((j['tags'] as List<dynamic>?) ?? <dynamic>[]).cast<String>().toList(),
        remark: j['remark'] as String? ?? '',
        // 老文件没有这个键：tryParse(null/空串) 都是 null，于是读成「未失落」。
        lostAt: DateTime.tryParse(j['lostAt'] as String? ?? ''),
      );

  @override
  String toString() => 'Book($id, $fileName)';
}

// ─────────────────────────────────────────────────────────────────────────────
// 标签
// ─────────────────────────────────────────────────────────────────────────────

/// 一个标签。颜色与它绑定，与「谁挂了它」无关。
class Tag {
  Tag({required this.name, this.color = 0xFF78716C});

  /// 标签名就是它的主键 —— 用户眼里的「同一个标签」就是同一个词。
  ///
  /// 设为可写是为了支持改名：改名必须**同时**改写所有笔记本身上的引用，
  /// 那件事由 `LibraryService.renameTag` 一处负责。散着改会让笔记本指向一个
  /// 不存在的标签，而在界面上表现为「标签突然没了」。
  String name;

  /// ARGB。
  int color;

  Map<String, dynamic> toJson() => <String, dynamic>{'name': name, 'color': color};

  static Tag fromJson(Map<String, dynamic> j) => Tag(
        name: j['name'] as String,
        color: (j['color'] as num?)?.toInt() ?? 0xFF78716C,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// 文件夹：笔记本的索引
// ─────────────────────────────────────────────────────────────────────────────

/// 一个文件夹。**它不是存储结构，是索引** —— 同一个笔记本可以同时出现在
/// 好几个文件夹里，删掉文件夹只是删掉一条索引。
class BookFolder {
  BookFolder({
    required this.id,
    required this.name,
    this.icon = 'folder',
    this.color = 0xFFD97706,
    this.system = false,
    this.pinned = false,
    this.order = 1.0,
    this.parentId,
    DateTime? lastOpenedAt,
  }) : lastOpenedAt = lastOpenedAt;

  final String id;
  String name;

  /// 图标名（对应界面里的图标表）。系统文件夹不给换。
  String icon;

  /// ARGB。
  int color;

  /// 系统文件夹：用户不能改名、不能删除、不能换图标。
  /// 目前只有一个 —— 「最近使用的笔记本」，它索引的是**笔记本**，
  /// 而不是像普通文件夹那样索引笔记本。
  bool system;

  bool pinned;

  /// 记忆位置。用户自己拖出来的顺序，置顶项除外（置顶无视排序规则）。
  double order;

  /// 上一级文件夹；null = 根层。
  ///
  /// 和 [OutlineNode.parentId] 是同一套做法：文件夹是一张**扁平表 + parentId**，
  /// 不是嵌套结构 —— 增删改只动一行，插入不用重写整棵树；树里嵌一份、索引里
  /// 再存一份的话就有两个真相，迟早会忘记同步其中一个。数量是「几十个文件夹」
  /// 量级，找子项线性扫描够快，不值得为它维护一张索引表。
  String? parentId;

  /// 上次打开时间。列表视图里「上次打开」那一列的来源。
  DateTime? lastOpenedAt;

  bool get editable => !system;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'icon': icon,
        'color': color,
        'system': system,
        'pinned': pinned,
        'order': order,
        // 在根层的文件夹不写这个键（和 [InlineRun.href] 同一个做法）：
        // 老文件里没有 parentId 就是根层，两个方向读都安全。
        if (parentId != null) 'parentId': parentId,
        'lastOpenedAt': lastOpenedAt?.toIso8601String(),
      };

  static BookFolder fromJson(Map<String, dynamic> j) => BookFolder(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        icon: j['icon'] as String? ?? 'folder',
        color: (j['color'] as num?)?.toInt() ?? 0xFFD97706,
        system: j['system'] as bool? ?? false,
        pinned: j['pinned'] as bool? ?? false,
        order: (j['order'] as num?)?.toDouble() ?? 1.0,
        // 老文件里没有这个键 = 根层，所以**不用迁移**、formatVersion 也不用动。
        parentId: j['parentId'] as String?,
        lastOpenedAt: DateTime.tryParse(j['lastOpenedAt'] as String? ?? ''),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// 摘录 / 大纲
// ─────────────────────────────────────────────────────────────────────────────

/// 一条摘录下面的子块（子项）。
///
/// 一张卡片 = 父级原文（[Markup.text]）+ 0..N 个子块。子块是用户自己的话、
/// 粘贴进来的 AI 对话、追问……**单独成表**（这里体现为 [Markup.blocks] 里的
/// 独立对象，各自有 id），不塞进父级的一个字符串里。三条理由：
///   1) 要按子块单独检索 —— 索引记录直接指向子块 id；
///   2) 要按子块单独编辑 —— 改一个错字不必重写整张卡片；
///   3) 增量索引只处理变动的那个块。
///
/// [parentBlockId] 本期恒为 null，只为将来支持「子块下再挂子块」时不必迁移数据。
class MarkupBlock {
  MarkupBlock({
    required this.id,
    this.kind = MarkupBlockKind.text,
    this.text = '',
    this.order = 1.0,
    this.parentBlockId,
    List<InlineRun>? runs,
    DateTime? created,
    DateTime? updatedAt,
  })  : runs = runs ?? <InlineRun>[],
        created = created ?? DateTime.now(),
        updatedAt = updatedAt;

  final String id;

  MarkupBlockKind kind;

  /// 子块文本。可以很长（粘贴一整段 AI 回答），也可以为空（先建后填）。
  String text;

  /// 同级排序。用分数索引，插入不必重写整张卡片。
  double order;

  /// 将来支持嵌套时用。本期恒为 null。
  String? parentBlockId;

  /// 段内样式（粗体 / 斜体）。空列表 = 全段无样式。
  ///
  /// 只描述样式，绝不改 [text]：见 [InlineRun] 上的铁律。
  final List<InlineRun> runs;

  DateTime created;
  DateTime? updatedAt;

  DateTime get updated => updatedAt ?? created;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'kind': kind.name,
        'text': text,
        'order': order,
        'parentBlockId': parentBlockId,
        'runs': runs.map((r) => r.toJson()).toList(),
        'created': created.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  static MarkupBlock fromJson(Map<String, dynamic> j) => MarkupBlock(
        id: j['id'] as String,
        kind: markupBlockKindFromName(j['kind'] as String? ?? 'text'),
        text: j['text'] as String? ?? '',
        order: (j['order'] as num?)?.toDouble() ?? 1.0,
        parentBlockId: j['parentBlockId'] as String?,
        // 旧文件没有 runs：缺字段就是空列表，v3 及更早的文件直接可读。
        runs: <InlineRun>[
          for (final r in (j['runs'] as List<dynamic>? ?? <dynamic>[]))
            InlineRun.fromJson(r as Map<String, dynamic>),
        ],
        created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
      );
}
/// 一条摘录（高亮 / 下划线 / 波浪线 / 删除线 / 框选批注 / 图片摘录 / 手写）。
///
/// **家在书库，不在笔记本**：所有摘录都放在 [Library.markups] 这一张全库表里，
/// 笔记本只是把它们「看成自己的」（见 [Library.markupsOf]）。同一本书出现在
/// 三个笔记本里，看到的就是同一批摘录，改一处三处都变 —— 这是对「一切账目在
/// 笔记本」那版决策的修订。
///
/// 三态，就看 [bookId] 与 [notebookId] 谁非空：
///
///   * [bookId] 有值且 [notebookId] 为空 —— **书级**：跟着书走，出现在所有
///     含这本书的笔记本里；
///   * [notebookId] 有值 —— **笔记本级**：草稿纸 / 无书笔记，只属于那一个
///     笔记本；
///   * 两个都空 —— **无主**：保留但不展示，别扔（用户的东西一条都不删）。
class Markup {
  Markup({
    required this.id,
    this.bookId,
    this.notebookId,
    required this.page,
    required this.kind,
    this.text = '',
    List<Rect4>? rects,
    this.color = '#FBE9A8',
    this.start,
    this.length,
    this.comment,
    List<MarkupBlock>? blocks,
    DateTime? created,
    DateTime? updatedAt,
  })  : rects = rects ?? <Rect4>[],
        blocks = blocks ?? <MarkupBlock>[],
        created = created ?? DateTime.now(),
        updatedAt = updatedAt;

  final String id;

  /// 摘录出自哪本书（页号与矩形都是这本书里的坐标）。空 = 不属于任何一本书的
  /// 笔记（笔记本级或无主，看类的三态说明）。
  final String? bookId;

  /// 只属于哪一个笔记本。空 = 书级（跟书走）或无主（再看 [bookId] 有没有值）。
  final String? notebookId;

  /// 0 基页号。
  final int page;

  MarkupKind kind;

  /// 摘录原文。
  String text;

  /// 逐行矩形，用来把高亮精确画在原文上。
  List<Rect4> rects;

  /// #RRGGBB。这里是字符串而不是 int，因为要直接写进 EPUB 的 CSS 覆盖。
  String color;

  /// 文本流里的起始偏移与长度（比矩形更稳，换字号后还能靠它找回来）。
  int? start;
  int? length;

  /// 用户批注。
  String? comment;

  /// 子块。一张卡片 = 父级原文 + 这些子块；子块可被单独搜到，命中的展示
  /// 单位仍是整张卡片（见 design/DECISIONS-search-v2.md 的 D1）。
  final List<MarkupBlock> blocks;

  DateTime created;

  /// 最后一次修改（父级原文或任一子块）。索引排序用它 —— 空值退回 [created]。
  DateTime? updatedAt;

  DateTime get updated => updatedAt ?? created;

  /// 按 order 排好、递归取不到（本期不嵌套）的子块。
  List<MarkupBlock> get sortedBlocks =>
      blocks.where((b) => b.parentBlockId == null).toList()..sort((a, b) => a.order.compareTo(b.order));

  /// 卡片里所有能被搜到的文本：父级原文 + 每个子块。空白的自动跳过。
  List<String> get searchableTexts => <String>[
        if (text.trim().isNotEmpty) text,
        for (final MarkupBlock b in sortedBlocks)
          if (b.text.trim().isNotEmpty) b.text,
      ];

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'bookId': bookId,
        'notebookId': notebookId,
        'page': page,
        'kind': kind.name,
        'text': text,
        'rects': rects.map((r) => r.toJson()).toList(),
        'color': color,
        'start': start,
        'length': length,
        'comment': comment,
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'created': created.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  static Markup fromJson(Map<String, dynamic> j) => Markup(
        id: j['id'] as String,
        // 兼容 v1 的 docId：那是一份已经写出去过、可能存在的旧文件。
        // 两个键都没有就是空（笔记本级 / 无主笔记）。
        bookId: (j['bookId'] ?? j['docId']) as String?,
        // v6 之前没有这个键：老摘录一律是书级（这里是 null），由 _v5ToV6
        // 把它们从笔记本搬到全库表里。
        notebookId: j['notebookId'] as String?,
        page: (j['page'] as num).toInt(),
        kind: markupKindFromName(j['kind'] as String? ?? 'highlight'),
        text: j['text'] as String? ?? '',
        rects: ((j['rects'] as List<dynamic>?) ?? <dynamic>[])
            .map((e) => Rect4.fromJson(e as List<dynamic>))
            .toList(),
        color: j['color'] as String? ?? '#FBE9A8',
        start: (j['start'] as num?)?.toInt(),
        length: (j['length'] as num?)?.toInt(),
        comment: j['comment'] as String?,
        // 旧文件没有 blocks / updatedAt：缺就是没有，不要造一个空子块出来。
        blocks: ((j['blocks'] as List<dynamic>?) ?? <dynamic>[])
            .map((e) => MarkupBlock.fromJson(e as Map<String, dynamic>))
            .toList(),
        created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
      );
}

/// 大纲 / 脑图节点。一个节点要么是「标题」（markupId 为空），要么挂着一条摘录。
class OutlineNode {
  OutlineNode({
    required this.id,
    this.parentId,
    this.order = 1.0,
    this.title = '',
    this.markupId,
    this.collapsed = false,
  });

  final String id;
  String? parentId;

  /// 同级排序用。以后拖拽重排时用分数索引，插入不用重写整棵树。
  double order;
  String title;
  String? markupId;
  bool collapsed;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'parentId': parentId,
        'order': order,
        'title': title,
        'markupId': markupId,
        'collapsed': collapsed,
      };

  static OutlineNode fromJson(Map<String, dynamic> j) => OutlineNode(
        id: j['id'] as String,
        parentId: j['parentId'] as String?,
        order: (j['order'] as num?)?.toDouble() ?? 1.0,
        title: j['title'] as String? ?? '',
        markupId: j['markupId'] as String?,
        collapsed: j['collapsed'] as bool? ?? false,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// 笔记本：操作单元
// ─────────────────────────────────────────────────────────────────────────────

/// 一个笔记本 —— 用户的「脚手架」。
///
/// 它承载书、笔记摘录、手写笔迹、freespace 与自己的心得体会。用户平时看到的
/// 「一本书」其实是它：外面那层封面是主力书的首页缩略图，进度是主力书读到哪，
/// 星级/标签/备注是用户对「这次主题阅读」的评价，而不是对那个 PDF 文件的评价。
class Notebook {
  Notebook({
    required this.id,
    required this.name,
    List<String>? bookIds,
    this.primaryBookId,
    this.page = 0,
    this.rating = 0,
    List<String>? tags,
    this.remark = '',
    List<String>? folderIds,
    this.pinned = false,
    this.autoOpen = false,
    DateTime? created,
    this.lastOpenedAt,
    this.color = 0xFFD97706,
  })  : bookIds = bookIds ?? <String>[],
        tags = tags ?? <String>[],
        folderIds = folderIds ?? <String>[],
        created = created ?? DateTime.now();

  final String id;
  String name;

  /// 内含的书。顺序 = 加入顺序，「加入时间」排序与「默认主力书」都看它。
  List<String> bookIds;

  /// 用户手动指定的主力书。为空时取 [bookIds] 的第一本，也就是最先加入的那本。
  String? primaryBookId;

  /// 主力书读到第几页（0 基）。进度 = 它 / 主力书总页数。
  int page;

  /// 0–5。0 表示未评分 —— 界面显示「未评分」而不是五颗空星，
  /// 空星看起来像「评价很低」。
  int rating;

  List<String> tags;
  String remark;

  /// 所属文件夹。**复数**：文件夹是索引，同一个笔记本可以同时归入多个。
  List<String> folderIds;

  bool pinned;

  /// 打开软件时自动打开这本。全局只认一个。
  bool autoOpen;

  DateTime created;
  DateTime? lastOpenedAt;

  /// 没有主力书时铺满卡片的颜色（ARGB）。
  int color;

  /// **旧文件里的摘录入口，不再是家。**
  ///
  /// v6 起所有摘录都归 [Library.markups]，存盘时不再写这个键（见 [toJson]）；
  /// 这里只为读 v5 及更早的文件而保留 —— [Notebook.fromJson] 仍把老文件里的
  /// 摘录读进来，再由迁移步 _v5ToV6 搬进全库表并清空这里。
  /// 界面要「这个笔记本里的笔记」请用 [Library.markupsOf]。
  final List<Markup> markups = <Markup>[];

  /// 大纲树。与摘录同属这个笔记本。
  final List<OutlineNode> outline = <OutlineNode>[];

  /// 空笔记本：一本都没选就建出来的草稿。它没有缩略图也没有进度，
  /// 「最近使用的笔记本」不收它。
  bool get isEmpty => bookIds.isEmpty;

  /// 实际拿来做主力的那本。
  String? get primaryId {
    if (primaryBookId != null && bookIds.contains(primaryBookId)) return primaryBookId;
    return bookIds.isEmpty ? null : bookIds.first;
  }

  // ── 大纲树 ──────────────────────────────────────────────────────────────

  /// 按 id 找一个节点。
  ///
  /// 大纲是一张扁平表 + parentId，不是嵌套结构：增删改只动一行，
  /// 排序用 [OutlineNode.order] 的分数索引，插入不用重写整棵树。
  /// 节点数量是「一本书的摘录数」量级（几百），线性找够快，
  /// 不值得为它维护一张索引表 —— 索引表才是会忘记同步的那个东西。
  OutlineNode? nodeById(String id) {
    for (final n in outline) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// [parentId] 的直系子节点，按 [OutlineNode.order] 升序。parentId 为 null
  /// 取根层。
  List<OutlineNode> childrenOf(String? parentId) {
    final List<OutlineNode> out =
        outline.where((n) => n.parentId == parentId).toList()..sort((a, b) => a.order.compareTo(b.order));
    return out;
  }

  /// 从根到 [nodeId]（含自己）那条链 —— 面包屑，也是反查答案里的路径。
  ///
  /// **防环，而且要把环报出来**：老文件不可信（手改过的、半截写入的都可能让
  /// parentId 成环，最短的环就是节点自己当自己的爹）。走到重复 id 就停，把那个
  /// 被重复走到的节点记进 [OutlinePath.cycleFromId] —— 静默截断会让界面拿到一条
  /// 看起来正常的路径，用户照着去别处找一个根本不在那儿的节点。
  ///
  /// 找不到 [nodeId] 返回空路径（与 [Library.folderAncestors] 同一口径）。
  OutlinePath outlinePathOf(String nodeId) {
    final OutlineNode? node = nodeById(nodeId);
    if (node == null) return const OutlinePath(<OutlinePathEntry>[], null);
    final List<OutlinePathEntry> entries = <OutlinePathEntry>[];
    final Set<String> seen = <String>{};
    String? cycleFrom;
    OutlineNode? cur = node;
    while (cur != null) {
      if (!seen.add(cur.id)) {
        // 父链绕回了自己：再往上走就没有尽头了。照实报出来，但从这里断开 ——
        // 已经收到的那几节仍然是有用的面包屑。
        cycleFrom = cur.id;
        break;
      }
      entries.insert(
          0, OutlinePathEntry(nodeId: cur.id, title: cur.title, markupId: cur.markupId));
      final String? parentId = cur.parentId;
      cur = parentId == null ? null : nodeById(parentId);
    }
    return OutlinePath(entries, cycleFrom);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'bookIds': bookIds,
        'primaryBookId': primaryBookId,
        'page': page,
        'rating': rating,
        'tags': tags,
        'remark': remark,
        'folderIds': folderIds,
        'pinned': pinned,
        'autoOpen': autoOpen,
        'created': created.toIso8601String(),
        'lastOpenedAt': lastOpenedAt?.toIso8601String(),
        'color': color,
        // 大纲是这个笔记本自己的东西，必须一起存。
        // 漏掉它不会报错，只会让用户重开软件后发现大纲全没了。
        //
        // 摘录**故意不写**：v6 起它们的家是全库的 [Library.markups]，
        // 由 [LibraryCodec.encode] 统一写一次。写两处就有两个真相。
        'outline': outline.map((o) => o.toJson()).toList(),
      };

  static Notebook fromJson(Map<String, dynamic> j) {
    final nb = Notebook(
      id: j['id'] as String,
      name: j['name'] as String? ?? '',
      bookIds: ((j['bookIds'] as List<dynamic>?) ?? <dynamic>[]).cast<String>().toList(),
      primaryBookId: j['primaryBookId'] as String?,
      page: (j['page'] as num?)?.toInt() ?? 0,
      rating: (j['rating'] as num?)?.toInt() ?? 0,
      tags: ((j['tags'] as List<dynamic>?) ?? <dynamic>[]).cast<String>().toList(),
      remark: j['remark'] as String? ?? '',
      folderIds: ((j['folderIds'] as List<dynamic>?) ?? <dynamic>[]).cast<String>().toList(),
      pinned: j['pinned'] as bool? ?? false,
      autoOpen: j['autoOpen'] as bool? ?? false,
      created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
      lastOpenedAt: DateTime.tryParse(j['lastOpenedAt'] as String? ?? ''),
      color: (j['color'] as num?)?.toInt() ?? 0xFFD97706,
    );
    for (final m in (j['markups'] as List<dynamic>? ?? <dynamic>[])) {
      nb.markups.add(Markup.fromJson(m as Map<String, dynamic>));
    }
    for (final o in (j['outline'] as List<dynamic>? ?? <dynamic>[])) {
      nb.outline.add(OutlineNode.fromJson(o as Map<String, dynamic>));
    }
    return nb;
  }

  @override
  String toString() => 'Notebook($id, $name, ${bookIds.length} 本)';
}
/// 从根到某个节点的一节路径。见 [Notebook.outlinePathOf]。
///
/// 单列一个类型而不是直接给一串标题字符串：面包屑要区分「这一段按标题显示」
/// 还是「按它挂着的书显示」—— 偷懒给字符串的话，空标题的枝桠在界面上就是一行
/// 空白，而它本来该显示那本书的书名。
class OutlinePathEntry {
  OutlinePathEntry({required this.nodeId, required this.title, this.markupId});

  final String nodeId;

  /// 节点自己的标题。空串表示这一段要按 [markupId] 那条摘录的书名显示。
  final String title;

  /// 挂在这一段上的摘录（纯标题节点为 null）。
  final String? markupId;

  @override
  String toString() => 'OutlinePathEntry(' + nodeId + ', "' + title + '")';
}

/// [Notebook.outlinePathOf] 的结果：链 + 环的位置。
///
/// 单独返回一个类型而不是只给 List：调用方绝不能因为看不见环就当它是一条完整
/// 路径 —— 坏数据必须能被显示出来，而不是被静默抹平成一条看起来正常的链。
class OutlinePath {
  const OutlinePath(this.entries, this.cycleFromId);

  final List<OutlinePathEntry> entries;

  /// 非空 = 父链在这里绕回了自己，链到此为止。值是那个**被重复走到**的节点 id
  /// （自环时就是 [entries] 里第一节自己）。
  final String? cycleFromId;

  /// 这条链上有没有环。有环时 [entries] 仍然是从根（或从断开处）到该节点的
  /// 那几节，界面照常显示，只是在末尾标一句「这条父链有环」。
  bool get hasCycle => cycleFromId != null;

  /// 标题链（从根到该节点自己）。空标题的段照原样给空串 —— 要退回成书名是界面
  /// 的事，数据层不替它猜。
  List<String> get titles => entries.map((OutlinePathEntry e) => e.title).toList();

  @override
  String toString() => 'OutlinePath(' + titles.join(' → ') +
      (cycleFromId == null ? '' : ' ⟲' + cycleFromId!) + ')';
}

/// 一条摘录被某处引用着 —— [Library.referrersOf] 的元素。
///
/// 「引用」的两端都带上：只给节点 id 的话，界面还得再查一次笔记本才知道它挂在
/// 哪棵树、哪条路径上 —— 而反查的全部价值恰恰在于「别的笔记本里」。
///
/// [node] 直接给节点本体，不在这里抄一遍 order / collapsed：抄一份就是又留了一个
/// 会过期的副本（同 [Library.noteCountOf] 现算的理由）。
class MarkupRef {
  MarkupRef({
    required this.notebookId,
    required this.notebookName,
    required this.bookId,
    required this.node,
    required this.path,
    required this.totalInNotebook,
    this.truncated = false,
    this.pathCycleFromId,
  });

  final String notebookId;

  /// 笔记本名。带上是为了界面能直接显示「在《主题阅读》里」，不必再查一次。
  final String notebookName;

  /// 摘录的老家书（[Markup.bookId]）。空 = 笔记本级/无主笔记。
  final String? bookId;

  /// 树上那个节点本身。
  final OutlineNode node;

  /// 从根到 [node] 的标题链（含 [node] 自己）。
  final List<String> path;

  /// 这个笔记本里指向该摘录的节点总数（不受 [Library.referrersOf] 上限截断）。
  final int totalInNotebook;

  /// true = 本行是前 N 条之一，这个笔记本里还有更多引用；真数看 [totalInNotebook]。
  final bool truncated;

  /// 非空 = 这条路径的父链成环（坏数据），值是那个被重复走到的节点 id。
  /// 见 [Notebook.outlinePathOf]：界面要能把这件事显示出来，而不是显示一条
  /// 看起来正常的路径。
  final String? pathCycleFromId;

  /// 这条路径的父链是不是有环。
  bool get pathHasCycle => pathCycleFromId != null;

  @override
  String toString() => 'MarkupRef(' +
      notebookId +
      '/' +
      node.id +
      ' ' +
      path.join('/') +
      (pathCycleFromId == null ? '' : ' ⟲' + pathCycleFromId!) +
      (truncated ? ' …共 ' + totalInNotebook.toString() + ' 处' : '') +
      ')';
}

/// 删除预览清单里的一行。
///
/// [original] 是豆包那份文档要的**二分**，界面照着它分两栏显示：
///   * true —— **本笔记本原生内容**：摘录的老家就在这个笔记本里（书级摘录且书属于
///     它，或摘录本来就是笔记本级的），删掉它确实是在删「自己写的字」；
///   * false —— **本体在外部笔记本，这里只有引用**：拆掉这一处枝桠不等于删掉笔记，
///     别处（别的笔记本、别的书）还可能引用着同一条。
///
/// 这个 bool 由 [LibraryService] 用 [Library.noteStateOf] 现算得出，**不落字段** ——
/// 落字段就要迁移老文件，而且会跟树一起变旧（同 [Library.isExternalRef] 的理由）。
///
/// [pathCycleFromId] 非空 = 这条路径的父链成环（坏数据）：界面要照实标出来，
/// 不能把环当成一条正常路径显示。
class DeletionImpactItem {
  DeletionImpactItem({
    required this.notebookId,
    required this.notebookName,
    required this.nodeId,
    required this.path,
    required this.markupId,
    required this.noteText,
    required this.bookLabel,
    required this.original,
    required this.reason,
    this.pathCycleFromId,
  });

  final String notebookId;
  final String notebookName;

  /// 树上的节点 id。无主笔记（哪棵树都不在）为空串。
  final String nodeId;

  /// 从根到该节点的标题链。无主笔记是空表。
  final List<String> path;

  /// 这条清单讲的是哪条摘录。
  final String? markupId;

  /// 摘录原文（弹窗里那行摘要文字）。
  final String noteText;

  /// 老家书名。空 = 笔记本级 / 无主笔记。
  final String? bookLabel;

  /// 二分：true = 本笔记本原生内容；false = 本体在别处、这里只是引用。
  final bool original;

  /// 给界面照抄的一句话：这一行为什么出现在清单里。
  final String reason;

  /// 非空 = 路径父链成环（[Notebook.outlinePathOf] 报出来的那个节点 id）。
  final String? pathCycleFromId;

  bool get pathHasCycle => pathCycleFromId != null;

  /// 本体在别处、这里只有引用。[original] 的反面单列一个 getter，
  /// 因为界面要分两栏，而「!original」这种写法散到几处之后容易有人写反。
  bool get isReference => !original;

  /// 「笔记本 → 书 → 树路径」那一行的现成文本。
  String get trail {
    final String head = notebookName;
    final String book = bookLabel == null ? '' : ' · ' + bookLabel!;
    final String chain = path.isEmpty ? '' : ' · ' + path.join(' / ');
    final String cycle =
        pathCycleFromId == null ? '' : ' · 父链成环(' + pathCycleFromId! + ')';
    return head + book + chain + cycle;
  }

  @override
  String toString() =>
      'DeletionImpactItem(' + (original ? '原生' : '引用') + ' ' + trail + ')';
}

/// 一次删除操作的影响预览 —— 三个预览入口的返回类型。
///
/// [counts] 是**分类计数**，[sample] 是最多 [kPreviewSampleLimit] 条具体清单，
/// [total] 是真数：界面要的是「先告诉我多不多、再给我前几条」，一万条全展开既
/// 画不动，也让那句「一共 N 条」淹没在噪声里（[sampleTruncated] 判有没有被截）。
///
/// 计数键按操作分（删书 / 删笔记本 / 删节点各一套），所以取值走 [countOf] 而不是
/// 每套都长一堆 getter。三套共用的两条是 notesDeleted（这次操作**真的会删掉**
/// 几条笔记）与 notesKeptInLibrary（会留在库里几条）—— 界面主要靠它们做判断。
class DeletionPreview {
  DeletionPreview({
    required this.exists,
    required this.summary,
    required this.counts,
    required this.sample,
    required this.total,
  });

  /// 目标对象是否还在库里。false = 已被删 / 从没有过，这次预览无事可报。
  final bool exists;

  /// 一句话总结。界面可以直接当弹窗正文用。
  final String summary;

  final Map<String, int> counts;
  final List<DeletionImpactItem> sample;

  /// 真数（不受 [sample] 上限截断）。
  final int total;

  /// 清单被截断了吗（真数看 [total]）。
  bool get sampleTruncated => total > sample.length;

  int countOf(String key) => counts[key] ?? 0;

  /// 清单里「本笔记本原生」那几条（受 [sample] 上限截断，真数在计数键里）。
  List<DeletionImpactItem> get homeItems =>
      sample.where((DeletionImpactItem i) => i.original).toList();

  /// 清单里「本体在别处、这里只有引用」那几条。
  List<DeletionImpactItem> get referencedItems =>
      sample.where((DeletionImpactItem i) => i.isReference).toList();

  @override
  String toString() =>
      'DeletionPreview(' +
      (exists ? '存在' : '不存在') +
      ', 共 ' +
      total.toString() +
      ' 条' +
      (sampleTruncated ? '（列前 ' + sample.length.toString() + ' 条）' : '') +
      ')';
}

/// 删一个节点的预览：**两条路**各一份清单。
///
/// 界面上的二次确认就是拿这两份并排问用户：「只拆枝桠」还是「连笔记一起删」。
/// 拆成两个 [DeletionPreview] 而不是往里塞一堆字段：两条路算的本来就是**不同的
/// 东西**（一条算树上会少什么，一条算全库会少什么），合成一个对象迟早有人把树上
/// 的数当全库的用。
class NodeRemovalPreview {
  NodeRemovalPreview({
    required this.notebookId,
    required this.nodeId,
    required this.branch,
    required this.purge,
  });

  final String notebookId;
  final String nodeId;

  /// 默认路（removeMarkupToo 为 false）：只拆枝桠，摘录一条不删。
  final DeletionPreview branch;

  /// removeMarkupToo 为 true：连摘录一起删，删的是**全库那条**。
  final DeletionPreview purge;

  /// 节点还在不在树上（两条路同一判定，取 [branch] 的）。
  bool get exists => branch.exists;

  @override
  String toString() =>
      'NodeRemovalPreview(' +
      nodeId +
      ', 拆枝 ' +
      branch.total.toString() +
      ' 个节点 / 连笔记删 ' +
      purge.total.toString() +
      ' 条)';
}

/// 把一本书从 W1 挪到 W2 的**只读**预演：两个原语各报一份清单。
///
/// 与 [NodeRemovalPreview] 同构（两个 [DeletionPreview] 而不是一个大对象），因为两条
/// 路算的是**不同的问题**：一条问「W1 会少什么、会不会变形」，一条问「W2 会不会多什么、
/// 多在哪里」。合成一个对象，迟早有人把 W1 的数当 W2 的用。
///
/// 但名字不是「甲案 / 乙案」：这两项**不是二选一**，而是两个可独立执行、可叠加、
/// 各自都不丢东西的原语（详见 [LibraryService.previewMoveBookToNotebook]）——
///   * [detach] 只动 [Notebook.bookIds]，树形逐字不变，随时加回来；
///   * [carry] 只是「把书也加进目标笔记本的书单」，源笔记本一个节点都不少。
/// 所以这个类型只报后果，不推荐、不表态。
class BookMovePreview {
  BookMovePreview({
    required this.bookId,
    required this.bookTitle,
    required this.fromNotebookId,
    required this.fromNotebookName,
    required this.toNotebookId,
    required this.toNotebookName,
    required this.summary,
    required this.carry,
    required this.detach,
  });

  final String bookId;

  /// 书名。空 = 这本书不在库里（那时 [exists] 为假，其余字段无事可报）。
  final String? bookTitle;

  final String fromNotebookId;
  final String fromNotebookName;
  final String toNotebookId;
  final String toNotebookName;

  /// 弹窗正文：一句话说完两个原语各自会发生什么。界面可以直接照抄。
  final String summary;

  /// 原语一「带一份」：[Notebook.bookIds] 里加进这本书（[LibraryService.addBookToNotebook]）。
  /// 报的是目标笔记本会新看见几条摘录、树上有没有它们的位置。**源笔记本一个字节都不变。**
  final DeletionPreview carry;

  /// 原语二「搬走」：[Notebook.bookIds] 里拿掉这本书（[LibraryService.removeBookFromNotebook]）。
  /// 报的是源笔记本有多少节点会变成外链灰节点、少看见几条摘录。
  /// **树形状逐字不变，书还在书库。**
  final DeletionPreview detach;

  /// 这本书还在不在书库。两个原语都只动 [Notebook.bookIds]，**谁也不删书** ——
  /// 与 [LibraryService.previewRemoveBook] 那条软删除是两回事，界面上必须分开说：
  /// 看到「搬走」就以为书没了，是这套二分里最容易犯的误读。
  bool get exists => carry.exists;

  @override
  String toString() =>
      'BookMovePreview(' +
      bookId +
      ' ' +
      fromNotebookName +
      '→' +
      toNotebookName +
      ', 搬走 ' +
      detach.total.toString() +
      ' 个节点变灰 / 带一份 ' +
      carry.total.toString() +
      ' 处落位)';
}

/// [LibraryService.carrySubtreeToNotebook] 的结果。
///
/// 为什么不只返回一个新根节点：那次操作**故意没做一件事** —— 没有替用户把书加进目标
/// 笔记本（加书是归属问题，该由 [LibraryService.addBookToNotebook] 单独做一次）。那件
/// 「没做的事」必须跟着结果一起报出来，否则界面照常渲染 id、渲染不出内容，用户第一屏
/// 看到的就是「节点在、里面是空的」。所以 [booksNotInTarget] 与 [root] 平级。
class SubtreeCarry {
  SubtreeCarry({
    required this.root,
    required this.nodeIdMap,
    required this.booksNotInTarget,
  });

  /// 目标笔记本里的新根节点（界面用它定位 / 选中刚带过来的那一份）。
  final OutlineNode root;

  /// 源节点 id → 新节点 id，**只含这次真的复制过去的节点**，顺序 = 源子树的大纲顺序
  /// （撤销时照着它逐个 [LibraryService.removeOutlineNode] 即可）。
  final Map<String, String> nodeIdMap;

  /// 这些书还不在目标笔记本里 —— 它们的摘录**在目标笔记本里看不见**（可见与否看
  /// [Library.markupsOf]，与「树上挂没挂」是两件事，口径见 [Library.referrersOf]）。
  /// 空表 = 都齐，不需要用户再补一步。
  final List<String> booksNotInTarget;

  /// 复制过去的节点数。**严格等于源子树节点数** —— 这是「复制一层有界、不递归膨胀、
  /// 不把自己再带上一次」这件事的可断言形式。
  int get copiedNodes => nodeIdMap.length;

  /// 目标笔记本的书已经齐了，带过来的节点立刻就有内容。
  bool get complete => booksNotInTarget.isEmpty;

  @override
  String toString() =>
      'SubtreeCarry(' +
      root.id +
      ', 复制 ' +
      copiedNodes.toString() +
      ' 个节点' +
      (complete ? '' : '，目标缺 ' + booksNotInTarget.length.toString() + ' 本书') +
      ')';
}


// ─────────────────────────────────────────────────────────────────────────────
// 整个库
// ─────────────────────────────────────────────────────────────────────────────

/// 「最近使用的笔记本」这个系统文件夹的 id。定成常量，因为界面、排序、
/// 详情窗三处都要认它。
const String kRecentFolderId = 'recent';

/// 「所有笔记本」这个系统文件夹的 id —— 全库笔记本平铺，**含空笔记本**。
///
/// 别和界面侧 ShelfFilter 的哨兵值 'all' 混起来：'all' 表示「不挑文件夹」
/// （根态），不是一张真实的文件夹卡。
const String kAllFolderId = 'allbooks';

/// 「未被收录的笔记本」这个系统文件夹的 id —— 一个文件夹都没挂的笔记本。
const String kInboxFolderId = 'inbox';

/// 最近列表收多少个。用户说的是 30。
const int kRecentLimit = 30;

// ─────────────────────────────────────────────────────────────────────────────
// 通用笔记记录：给「还没定义的类目」留的位置
// ─────────────────────────────────────────────────────────────────────────────

/// 一条「类目还没定型」的笔记。
///
/// 存在的理由：现在能记的东西都被摘录（[Markup]）的形状绑死了 —— 一定属于
/// 某个笔记本、一定挂在某本书的某一页。而闪卡、freespace 卡片、手写页这些
/// 类目，用户还没定属性，硬塞进 [Markup] 会把模型拧变形，等真定义了再拆出来
/// 就是一次大迁移。
///
/// 所以这里给一个**形状最小、能装任意类目**的容器：
///   * [kind] 是类目 id，取值见 kind_registry.dart 里的注册表；
///   * [data] 是自由键值，类目自己的属性全放这里，数据层不解释它。
///
/// 加一个新类目时**不需要改这个类**，也不需要改 [LibraryCodec] —— 这正是
/// 它存在的全部意义。等到某个类目的属性稳定下来、需要查询/索引/校验时，
/// 再把它从 [data] 提升成正式字段（那是一次有明确边界的迁移）。
class GenericNoteRecord {
  GenericNoteRecord({
    required this.id,
    required this.kind,
    this.title = '',
    this.body = '',
    Map<String, dynamic>? data,
    DateTime? created,
    DateTime? updatedAt,
  })  : data = data ?? <String, dynamic>{},
        created = created ?? DateTime.now(),
        updatedAt = updatedAt ?? created ?? DateTime.now();

  /// 主键。与其它对象共用同一套 [IdGenerator]，所以也进 [Library.allIds]。
  final String id;

  /// 类目 id（注册表里的那个字符串）。落盘契约：只增不改。
  ///
  /// 设为 final：改一条记录的类目等于换了一个东西，那该是「删一条建一条」，
  /// 而不是悄悄原地变身 —— 原地变身的记录，旧类目的字段会留在 [data] 里
  /// 变成垃圾，而且没人能查出它曾经是什么。
  final String kind;

  String title;

  /// 纯文本正文。富文本 / 结构化内容放 [data]，别塞这里 ——
  /// 搜索要能拿一个字段就扫，不用懂每个类目的结构。
  String body;

  /// 类目自由使用的键值。数据层**不解释**它的内容，只负责原样存取。
  Map<String, dynamic> data;

  final DateTime created;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'kind': kind,
        'title': title,
        'body': body,
        'data': data,
        'created': created.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  static GenericNoteRecord fromJson(Map<String, dynamic> j) => GenericNoteRecord(
        id: j['id'] as String,
        // 缺 kind 的记录不该让整库打不开：给一个明确的占位 id，界面上会走
        // fallbackKind 显示成「未知类目」。
        kind: j['kind'] as String? ?? 'unknown',
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        // 只做一层浅转换，嵌套的 Map/List 原样保留 —— 类目自己的结构由它
        // 自己解释，数据层多走一遍反而会把它压平。
        data: (j['data'] as Map<dynamic, dynamic>?)?.cast<String, dynamic>() ??
            <String, dynamic>{},
        created: DateTime.tryParse(j['created'] as String? ?? ''),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
      );

  @override
  String toString() => 'GenericNoteRecord($id, $kind)';
}

/// 整个库。
class Library {
  Library({
    List<Book>? books,
    List<Notebook>? notebooks,
    List<BookFolder>? folders,
    List<Tag>? tags,
    List<Markup>? markups,
    List<BookLink>? links,
    List<GenericNoteRecord>? records,
  })  : books = books ?? <Book>[],
        notebooks = notebooks ?? <Notebook>[],
        folders = folders ?? <BookFolder>[],
        tags = tags ?? <Tag>[],
        markups = markups ?? <Markup>[],
        links = links ?? <BookLink>[],
        records = records ?? <GenericNoteRecord>[];

  final List<Book> books;
  final List<Notebook> notebooks;
  final List<BookFolder> folders;
  final List<Tag> tags;

  /// 全库唯一的摘录表（v6 起的「笔记的家」）。
  ///
  /// 笔记本不再各存一份：同一本书进了几个笔记本，这几个笔记本看到的就是这里
  /// 同一批对象（见 [markupsOf]）。存一份才有唯一的真相。
  final List<Markup> markups;

  /// 全库唯一的超链接表。链接挂在**书**上（[BookLink.bookId]）。
  final List<BookLink> links;

  /// 类目还没定型的笔记（闪卡、freespace 卡片、手写页……）。
  ///
  /// 和上面四个列表并列放在库上，而不是挂在某个笔记本下：这些类目**不
  /// 属于任何一本书**。等到某个类目确定「必须挂在笔记本里」再单独迁移。
  final List<GenericNoteRecord> records;

  // ── 查找 ────────────────────────────────────────────────────────────────

  Book? bookById(String id) {
    for (final b in books) {
      if (b.id == id) return b;
    }
    return null;
  }

  Notebook? notebookById(String id) {
    for (final n in notebooks) {
      if (n.id == id) return n;
    }
    return null;
  }

  BookFolder? folderById(String id) {
    for (final f in folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  Tag? tagByName(String name) {
    for (final t in tags) {
      if (t.name == name) return t;
    }
    return null;
  }

  // ── 笔记本 ↔ 书 ─────────────────────────────────────────────────────────

  /// 这个笔记本里**活着的**书（顺序按 [Notebook.bookIds]）。
  ///
  /// 失落书（[Book.isLost]）不在其中：书架、封面、缩略图、进度都只认活书。
  /// 过滤放在这一层，**不靠界面各自去滤** —— 界面漏滤一处就会露出封面空白的
  /// 幽灵格子，而且那种 bug 是逐屏发现的。
  ///
  /// 注意 [Notebook.bookIds] **仍然保留失落书的 id**（见 [LibraryService.removeBook]）：
  /// 那是「这条失落笔记属于哪个笔记本」的唯一来源。所以这里要为界面、
  /// [bookIds] 要为归属，两者分工不同。
  List<Book> booksOf(Notebook nb) {
    final List<Book> out = <Book>[];
    for (final id in nb.bookIds) {
      final Book? b = bookById(id);
      if (b != null && !b.isLost) out.add(b);
    }
    return out;
  }

  /// 全库的活书 —— 书架/书库视图用的那一份。
  List<Book> get liveBooks => books.where((b) => !b.isLost).toList();

  /// 全库的失落书。
  List<Book> get lostBooks => books.where((b) => b.isLost).toList();

  /// 主力书。空笔记本返回 null —— 调用方必须处理「没有主力书」这一态。
  ///
  /// 主力书失落时也返回 null（封面与进度不能指着一本打不开的书），
  /// 但 [Notebook.primaryId] 本身不动 —— 用户「把这本书加回来」之后
  /// 主力书应当自动恢复，不需要他重设一次。
  Book? primaryBookOf(Notebook nb) {
    final Book? b = nb.primaryId == null ? null : bookById(nb.primaryId!);
    return (b == null || b.isLost) ? null : b;
  }

  /// 学习进度 0.0–1.0。只看主力书。总页数还不知道（EPUB 没排完）时返回 0。
  double progressOf(Notebook nb) {
    final Book? b = primaryBookOf(nb);
    if (b == null || b.pageCount <= 0) return 0;
    return (nb.page / b.pageCount).clamp(0.0, 1.0);
  }

  /// 这个笔记本里看到的摘录，顺序 = 全库表 [markups] 的顺序。
  ///
  /// 两个来源，互斥（只看 [Markup.notebookId] 是否为空来分）：
  ///
  ///   * 书级：[Markup.bookId] 在这个笔记本的书里（[Notebook.bookIds]）；
  ///   * 笔记本级：[Markup.notebookId] == 这个笔记本的 id。
  ///
  /// 书级那一支对空笔记本（一本书都没选）天然为空 —— 那种笔记本只能看到自己
  /// 的笔记本级笔记（草稿纸）。无主摘录（两个 id 都空）谁也看不到，但仍在库里。
  Iterable<Markup> markupsOf(Notebook nb) sync* {
    for (final m in markups) {
      if (m.notebookId != null) {
        if (m.notebookId == nb.id) yield m;
      } else if (m.bookId != null && nb.bookIds.contains(m.bookId)) {
        yield m;
      }
    }
  }

  /// 一条笔记在**这个笔记本里**处于哪种状态。
  ///
  /// 四态是「一条笔记从哪来、现在还能不能打开」的完整划分，界面照着它决定
  /// 灰显、标识、可不可跳转 —— **不要让界面自己拼条件**：条件散到几处之后，
  /// 每加一种状态都要改一遍所有屏幕，改漏一处的表现就是「有的地方点得动、
  /// 有的地方点不动」。
  ///
  /// 判定顺序即优先级（前面的先命中）：
  ///
  ///   * [NoteState.dangling]：节点是纯标题、或摘录已被删 —— 坏数据，不可跳转；
  ///   * [NoteState.lostBook]：摘录的老家（书）已失落（[Book.isLost]）——
  ///     不可跳转，但要显示书曾经的标识与书名；
  ///   * [NoteState.externalRef]：老家是活书、只是不在这个笔记本里 —— 甲案，
  ///     灰显 + 可「把书加回来」；
  ///   * [NoteState.live]：老家是活书且属于这个笔记本 —— 正常可见可跳转。
  ///
  /// 注意 [NoteState.lostBook] 要排在 [NoteState.externalRef] **前面**：
  /// 「失落」和「不在本子里」是两回事，而失落那本书的 id 可能仍留在
  /// [Notebook.bookIds] 里。顺序反了（先判 bookIds）就会把一本已经失落的书
  /// 当成「只是不在本子里」，界面上给用户一个点不动的「把这本书加回来」。
  NoteState noteStateOf(Notebook nb, OutlineNode node) {
    final String? markupId = node.markupId;
    if (markupId == null) return NoteState.dangling; // 纯标题节点
    final Markup? m = markupById(markupId);
    if (m == null) return NoteState.dangling;
    final String? bookId = m.bookId;
    if (bookId == null) return NoteState.live; // 笔记本级/无主笔记：不属于任何书
    // 取局部变量再判空：bookId 是公开字段，Dart 的字段提升在这种位置不生效。
    final Book? b = bookById(bookId);
    if (b == null) return NoteState.dangling; // 摘录指着不存在的书 id
    if (b.isLost) return NoteState.lostBook;
    if (!nb.bookIds.contains(bookId)) return NoteState.externalRef;
    return NoteState.live;
  }

  /// 这条摘录的老家书；失落书也能取到（名字与标识从这里来）。
  Book? bookOfMarkup(Markup m) {
    final String? bookId = m.bookId;
    return bookId == null ? null : bookById(bookId);
  }

  /// 这条摘录还打不打得开 —— 「不可跳转」在数据层就能判，界面不用猜。
  ///
  /// 笔记本级/无主笔记（没有 [Markup.bookId]）也算打得开：它们不指向任何一本
  /// 书，展示的是自己的文字。真正打不开的只有两种：老家书失落了，或者摘录的
  /// 老家已经不存在（坏数据）。
  bool canOpenMarkup(Markup m) {
    final String? bookId = m.bookId;
    if (bookId == null) return true;
    final Book? b = bookById(bookId);
    return b != null && !b.isLost;
  }

  /// 这个节点是不是「外链」—— 甲案（灰色外链节点）判定的唯一入口。
  ///
  /// 口径：枝桠位置永不改变，变的只是「这本摘录的老家还属不属于这个笔记本」。
  /// 摘录的老家是书（[Markup.bookId]），书还在书库、只是不再属于这个笔记本时，
  /// 节点不该消失、摘录也不该凭空不见，而应该灰显成「外链」。
  ///
  /// **纯派生，不落字段**：[removeBookFromNotebook] 只动 [Notebook.bookIds]，
  /// 不删书（[bookById] 仍解析得到），所以这一态完全由「节点 → 摘录 → 书」
  /// 现推即可。落一个 bool 字段就意味着 [OutlineNode.toJson] 多一个键、老文件
  /// 要迁移、而且两份真相迟早对不上 —— 与 [noteCountOf] 现算的理由同源。
  ///
  /// **四种情况返回 false**（前三种都是坏数据，不是外链）：
  ///
  ///   1. 节点是纯标题，没挂摘录；
  ///   2. 摘录已被删（[markupById] 找不到）—— 悬空节点，归 [_purgeMarkup] 清；
  ///   3. 摘录的老家已不在书库（[removeBook] 把整本书删了）—— 老家都没了，
  ///      界面能给的只有「把这本书加回来」，而那本书已无从加起；
  ///   4. 摘录的老家就是这个笔记本（自己人）。
  ///
  /// 第 3 条容易和第 2 条混：**书被移出笔记本**（[removeBookFromNotebook]）是外链
  /// （书还在书库，加得回来），**书被删掉**（[removeBook]）不是外链（老家已不存在）。
  /// 只看「bookId 不在 bookIds 里」会把这两支一起放行，让灰色节点为一条永远
  /// 看不见、又点不动「加回来」的死数据亮起来。
  ///
  /// **失落书 ≠ 外链**（本次修订）：书失落时 [Book.isLost] 为真，笔记是
  /// [NoteState.lostBook] —— 它不可跳转，但界面要给的是「按书标识 + 原书名」，
  /// 而不是「把这本书加回来」（那本书还在库里，只是被标记失落了）。所以这里
  /// 直接复用 [noteStateOf]，不再自己拼条件：判定只有一处，状态才不会分家。
  bool isExternalRef(Notebook nb, OutlineNode node) =>
      noteStateOf(nb, node) == NoteState.externalRef;

  /// 这个笔记本里全部「外链」节点（甲案里要灰显的那一批）。
  List<OutlineNode> externalRefsOf(Notebook nb) =>
      nb.outline.where((n) => isExternalRef(nb, n)).toList();

  /// 全库**所有笔记本**里指向这条摘录的节点 —— 「我把这条笔记加到哪里了」。
  ///
  /// 为什么必须跨笔记本：[LibraryService.nodesOfMarkup] 只查一个笔记本，而同一本
  /// 书的摘录在含它的每个笔记本里都看得见、都可能各挂各的节点（口径：一条摘录可以
  /// 挂多处，跨书嫁接是常态）。只问一个笔记本，用户会在另一棵树里看见同一条摘录的
  /// 第二次出现，却问不出它是被谁挂上去的。
  ///
  /// **防环**：路径由 [Notebook.outlinePathOf] 给，遍历只写在那里一处 —— 人家
  /// 成环的坏数据能收敛、能被报出来（[MarkupRef.pathCycleFromId]），不会让界面
  /// 死循环，也不会静默截成一条假路径。
  ///
  /// 名单里只收**树上真有节点**的笔记本 —— 收的是「树上挂着它的地方」，
  /// 而**「可见 ≠ 被挂」**：书级摘录在含这本书的**每个**笔记本里都看得见
  /// （[markupsOf]），但那些笔记本的大纲上未必挂着指向它的节点。一本被签进来、
  /// 一棵树上一处没挂是正常状态，不是坏数据，也不该出现在「引用过它」的答案里。
  ///
  /// 这条差别有个很自然的踩法：想造「同一条笔记挂在三个笔记本里」的场景时，用
  /// [LibraryService.addTextExcerpt] 在三个笔记本里各建一条 —— 那建出来的是**三条
  /// 不同的摘录**（各自的 id），反查当然只收到一条。要让同一条挂多处，只能拿已有
  /// 的 markupId 直接往树上加节点（服务层没有「把已有摘录挂进另一个笔记本」的
  /// 入口：[addOutlineNode] 不收 markupId，[addTextExcerpt] 只会新建）。
  ///
  /// **现算，不落索引表**：索引表要跟 [LibraryCodec.encode] 一起存、要在五处增删
  /// 路径上同步，还会在老文件里留下「表里说挂了两处、树上只剩一处」这种两份真相
  /// —— 与 [noteCountOf] 现算的理由同源。
  ///
  /// [maxNodesPerNotebook] 是**防爆的上限（防止清单炸成一万条），不是分页**：超出时只收前 N 条，把
  /// [MarkupRef.truncated] 置真并给出真数 [MarkupRef.totalInNotebook]。界面要的是
  /// 「先告诉我多不多、再给我前几条」，而不是先算一万条再丢掉。
  List<MarkupRef> referrersOf(String markupId, {int maxNodesPerNotebook = 50}) {
    final Markup? markup = markupById(markupId);
    final List<MarkupRef> out = <MarkupRef>[];
    for (final Notebook nb in notebooks) {
      final List<OutlineNode> hits =
          nb.outline.where((OutlineNode n) => n.markupId == markupId).toList();
      if (hits.isEmpty) continue;
      final bool cut = hits.length > maxNodesPerNotebook;
      final Iterable<OutlineNode> take = cut ? hits.take(maxNodesPerNotebook) : hits;
      for (final OutlineNode n in take) {
        final OutlinePath path = nb.outlinePathOf(n.id);
        out.add(MarkupRef(
          notebookId: nb.id,
          notebookName: nb.name,
          bookId: markup?.bookId,
          node: n,
          path: path.titles,
          totalInNotebook: hits.length,
          truncated: cut,
          pathCycleFromId: path.cycleFromId,
        ));
      }
    }
    return out;
  }

  /// 这个笔记本的笔记条数。**现算**：存一份计数就有两个真相，
  /// 删摘录时漏更新一次，界面上的数字就永远对不上了。
  int noteCountOf(Notebook nb) => markupsOf(nb).length;

  // ── 文件夹 ──────────────────────────────────────────────────────────────

  /// 这个文件夹里有哪些笔记本。
  ///
  /// 三个系统文件夹各有各的口径，**都不看 [Notebook.folderIds]**：
  ///
  ///   - [kRecentFolderId]：按上次打开时间现算，空笔记本不计入；
  ///   - [kAllFolderId]：全库，且**空笔记本也算**（它就是「一眼看全」那一格）；
  ///   - [kInboxFolderId]：[Notebook.folderIds] 为空的那些（没被任何文件夹收录）。
  ///
  /// 其余文件夹走普通的「索引里有它就算」。
  List<Notebook> notebooksIn(String folderId) {
    if (folderId == kRecentFolderId) return recentNotebooks();
    if (folderId == kAllFolderId) return notebooks.toList();
    if (folderId == kInboxFolderId) {
      return notebooks.where((n) => n.folderIds.isEmpty).toList();
    }
    return notebooks.where((n) => n.folderIds.contains(folderId)).toList();
  }

  /// [parentId] 的**直属**子文件夹，按 [BookFolder.order] 升序；parentId 为 null
  /// 取根层。
  ///
  /// 只给直属、不平铺子孙：父文件夹里显示的就是「直属笔记本 + 这些子文件夹」。
  /// 扁平表 + parentId，理由同 [OutlineNode.childrenOf] —— 线性扫描够快，
  /// 不值得为它维护一张会忘记同步的索引表。
  List<BookFolder> childFoldersOf(String? parentId) {
    final List<BookFolder> out =
        folders.where((f) => f.parentId == parentId).toList()..sort((a, b) => a.order.compareTo(b.order));
    return out;
  }

  /// 从根到 [id] 自己（含它）的那条链，面包屑用。找不到 [id] 返回空表。
  ///
  /// **防环**：数据被手改成 A→B→A 时，走到重复的 id 就停。这条链是用来画
  /// 面包屑的，宁可少画一节，也不能让界面死在死循环里。
  List<BookFolder> folderAncestors(String id) {
    final List<BookFolder> out = <BookFolder>[];
    final Set<String> seen = <String>{};
    BookFolder? cur = folderById(id);
    while (cur != null && seen.add(cur.id)) {
      out.insert(0, cur);
      final String? p = cur.parentId;
      cur = p == null ? null : folderById(p);
    }
    return out;
  }

  /// [candidateId] 是不是 [ancestorId] 的**子孙**（不含它自己）。
  ///
  /// 同样防环：走到重复节点就停。自己传自己返回 false —— 「自己算不算自己的
  /// 子孙」不是这条口子要回答的问题，调用方那边单独拦「移到自己」。
  bool isDescendantFolder(String candidateId, String ancestorId) {
    final Set<String> seen = <String>{};
    BookFolder? cur = folderById(candidateId);
    while (cur != null && cur.parentId != null && seen.add(cur.id)) {
      final BookFolder? p = folderById(cur.parentId!);
      if (p == null) return false;
      if (p.id == ancestorId) return true;
      cur = p;
    }
    return false;
  }

  /// 最近使用的笔记本：按 [Notebook.lastOpenedAt] 倒序，取前 [kRecentLimit] 个。
  /// 空笔记本与从未打开过的都不收。
  List<Notebook> recentNotebooks({int limit = kRecentLimit}) {
    final List<Notebook> hit = notebooks
        .where((n) => !n.isEmpty && n.lastOpenedAt != null)
        .toList()
      ..sort((a, b) => b.lastOpenedAt!.compareTo(a.lastOpenedAt!));
    return hit.length > limit ? hit.sublist(0, limit) : hit;
  }

  /// 挂着某个标签的笔记本。
  List<Notebook> notebooksWithTag(String tag) =>
      notebooks.where((n) => n.tags.contains(tag)).toList();

  /// 标签清单，按出现次数降序、同次数按名字。**现算，不存** ——
  /// 存下来的话左栏说「重点 4 个」而点进去只列出 3 本，用户会当场觉得坏了。
  List<Tag> tagsInUse() {
    final Map<String, int> count = <String, int>{};
    for (final n in notebooks) {
      for (final t in n.tags) {
        count[t] = (count[t] ?? 0) + 1;
      }
    }
    final List<Tag> out = tags.where((t) => count.containsKey(t.name)).toList()
      ..sort((a, b) {
        final int c = (count[b.name] ?? 0).compareTo(count[a.name] ?? 0);
        return c != 0 ? c : a.name.compareTo(b.name);
      });
    return out;
  }

  int tagCountOf(String tag) =>
      notebooks.where((n) => n.tags.contains(tag)).length;

  /// 全库的摘录（含笔记本级与无主的那两条）。搜索与重建索引用。
  ///
  /// 就是 [markups] 本身：索引是「按内容」找，不管它在哪个笔记本里。
  Iterable<Markup> get allMarkups => markups;

  /// 按 id 找一条摘录（全库）。找不到返回 null —— 索引里可能残留一条
  /// 指向已删摘录的记录，调用方必须能处理这种「指空」。
  Markup? markupById(String id) {
    for (final m in markups) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// 按子块 id 找它所属的摘录。搜索结果要「拿到父级」就靠它。
  Markup? markupOfBlock(String blockId) {
    for (final m in markups) {
      for (final b in m.blocks) {
        if (b.id == blockId) return m;
      }
    }
    return null;
  }

  // ── 书内超链接 ──────────────────────────────────────────────────────────

  /// 这本书里的链接，顺序 = 全局表 [links] 的顺序。
  List<BookLink> linksOf(String bookId) =>
      links.where((l) => l.bookId == bookId).toList();

  /// 按 id 找一条链接。找不到返回 null（与 [markupById] 一致）。
  BookLink? linkById(String id) {
    for (final l in links) {
      if (l.id == id) return l;
    }
    return null;
  }

  // ── 通用记录 ────────────────────────────────────────────────────────────

  /// 按 id 找一条通用记录。找不到返回 null（与 [markupById] 一致）。
  GenericNoteRecord? recordById(String id) {
    for (final r in records) {
      if (r.id == id) return r;
    }
    return null;
  }

  // ── 校验 ────────────────────────────────────────────────────────────────

  /// 库里所有对象 id。只用来给 [IdGenerator] 喂种子。
  ///
  /// **必须把摘录、子块、大纲节点、链接的 id 也算进来** —— 漏掉它们的话，重开程序后
  /// 生成器从 1 重新数，新摘录会拿到一个已经存在的 id；接着 `removeMarkup`
  /// 按 id 删，一次删掉两条，用户看到的是「删一条笔记，别处也少了一条」。
  Iterable<String> allIds() sync* {
    for (final b in books) {
      yield b.id;
    }
    for (final n in notebooks) {
      yield n.id;
      for (final o in n.outline) {
        yield o.id;
      }
    }
    // 摘录住在库上（v6 起），不再从笔记本里数。
    for (final m in markups) {
      yield m.id;
      // 子块也有自己的 id，也必须喂进生成器。漏掉的话重开程序后新子块会
      // 拿到一个已存在的 id，改一处会连带改掉别处。
      for (final b in m.blocks) {
        yield b.id;
      }
    }
    // 链接与其它对象共用同一套生成器。漏掉它们的后果和漏掉子块一样：重开
    // 程序后新链接拿到一个已存在的 id，删一条会连带删掉别处。
    for (final l in links) {
      yield l.id;
    }
    for (final f in folders) {
      yield f.id;
    }
    // 通用记录与其它对象共用同一套生成器。漏掉它们的后果和漏掉子块一样：
    // 重开程序后新记录拿到一个已存在的 id，删一条会连带删掉别处。
    for (final r in records) {
      yield r.id;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// JSON
// ─────────────────────────────────────────────────────────────────────────────

/// JSON 读写。格式自带 version，以后升级时按版本号做迁移。
class LibraryCodec {
  /// v1 = 书与笔记本混在一起的旧模型（书上有进度/星级/标签）。
  /// v2 = 书是纯资源、笔记本才是操作单元。
  /// v3 = 摘录可以带子块（blocks）与 updatedAt；v2 文件直接可读，无需迁移。
  /// v4 = 子块可以带段内样式（runs）与两种新段落类型（heading / listItem）；
  ///      v3 及更早直接可读 —— runs 缺字段就是空列表，kind 认不出来的落到 text。
  ///      v4 的 InlineRun 还可带 href（段内链接）：没有这个键就是 null，
  ///      旧版本读新文件只是忽略它，双向都安全，所以版本号不动。
  /// v5 = 库上多了顶层 `records`（[GenericNoteRecord]），给类目还没定型的
  ///      笔记留位置。v4 及更早的库由迁移链补一个空列表。
  /// v6 = **摘录按书归档**：摘录从「各笔记本自己一份」搬到库上的顶层
  ///      `markups`，于是同一本书在所有笔记本里看到同一批；同时多一张顶层
  ///      `links`（书内超链接）。v5 及更早的文件由迁移步 _v5ToV6 把笔记本里的
  ///      摘录搬进顶层表 —— 搬过去的摘录一律是**书级**（notebookId 为空），
  ///      于是它在所有含这本书的笔记本里都出现，正是本次要的语义。
  ///
  /// v6 之后又加了 [Book.lostAt]（失落书：软删除，行留着）。它是**纯可选字段**：
  /// 老文件没有这个键就读成「未失落」，双向都安全，所以**不动版本号** ——
  /// 与 v4 的 InlineRun.href 同一先例（只加可选字段的改动不值得让全库升版，
  /// 升版反而会让老版本软件打不开新文件）。
  ///
  /// 数值本身定义在 migrations.dart（迁移链的目标版本与它必须是同一个数），
  /// 这里只是对外沿用老名字。
  static const int formatVersion = kLibraryFormatVersion;

  static Map<String, dynamic> encode(Library lib) => <String, dynamic>{
        'version': formatVersion,
        'books': lib.books.map((b) => b.toJson()).toList(),
        'notebooks': lib.notebooks.map((n) => n.toJson()).toList(),
        'folders': lib.folders.map((f) => f.toJson()).toList(),
        'tags': lib.tags.map((t) => t.toJson()).toList(),
        'records': lib.records.map((r) => r.toJson()).toList(),
        // 摘录的家在库上（v6）：只在这里写一次，笔记本侧不再写。
        'markups': lib.markups.map((m) => m.toJson()).toList(),
        'links': lib.links.map((l) => l.toJson()).toList(),
      };

  /// 读一份库。**先过迁移链，再解析**。
  ///
  /// 迁移是必需的，不是保险：`fromJson` 只保证「缺字段有默认值」，它不知道
  /// 字段**改名了**或者**搬走了**。那种变化只能靠按版本号的迁移步骤做，否则
  /// 旧文件会被静默读成半空的库，用户下次存盘就把原数据盖掉。
  ///
  /// 两种情况下抛 [LibraryFormatException]，都故意不吞：
  ///   * 文件版本比当前代码新（降级读会丢字段）；
  ///   * 迁移链缺一步（当前代码不知道怎么读）。
  /// 其余「字段缺失 / 类型意外」仍按老规矩容忍 —— 那是向前兼容，不是格式错误。
  static Library decode(Map<String, dynamic> json) {
    final Map<String, dynamic> migrated = libraryMigrations.run(json);
    final Library lib = Library();
    // 一律读迁移后的那一份：迁移可能把整个列表搬到别处（v1→v2 那种跨对象
    // 的改动就是这么做的），混着读原始 json 会读出一半新一半旧。
    for (final b in (migrated['books'] as List<dynamic>? ?? <dynamic>[])) {
      lib.books.add(Book.fromJson(b as Map<String, dynamic>));
    }
    for (final n in (migrated['notebooks'] as List<dynamic>? ?? <dynamic>[])) {
      lib.notebooks.add(Notebook.fromJson(n as Map<String, dynamic>));
    }
    for (final f in (migrated['folders'] as List<dynamic>? ?? <dynamic>[])) {
      lib.folders.add(BookFolder.fromJson(f as Map<String, dynamic>));
    }
    for (final t in (migrated['tags'] as List<dynamic>? ?? <dynamic>[])) {
      lib.tags.add(Tag.fromJson(t as Map<String, dynamic>));
    }
    for (final r in (migrated['records'] as List<dynamic>? ?? <dynamic>[])) {
      lib.records.add(GenericNoteRecord.fromJson(r as Map<String, dynamic>));
    }
    for (final m in (migrated['markups'] as List<dynamic>? ?? <dynamic>[])) {
      lib.markups.add(Markup.fromJson(m as Map<String, dynamic>));
    }
    for (final l in (migrated['links'] as List<dynamic>? ?? <dynamic>[])) {
      lib.links.add(BookLink.fromJson(l as Map<String, dynamic>));
    }
    // 兜底：万一还有笔记本自带摘录（迁移已经搬过一遍了，但手写的文件、半截
    // 写入的文件都可能留下这个键），也搬进全库表 —— 留在笔记本里就等于
    // 悄悄丢掉用户的笔记，那是这套设计唯一不能犯的错。按 id 去重。
    for (final Notebook n in lib.notebooks) {
      for (final Markup m in n.markups) {
        if (lib.markupById(m.id) == null) lib.markups.add(m);
      }
      n.markups.clear();
    }
    return lib;
  }
}
