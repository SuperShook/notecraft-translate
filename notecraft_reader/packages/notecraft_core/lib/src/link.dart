/// Notecraft 数据层 · 书内超链接
///
/// 链接回答的是「从这里能跳到那里」。它挂在**书**上（[BookLink.bookId]），
/// 和摘录一样住在库级的表里（Library.links）—— 一本书进了几个笔记本，这几个
/// 笔记本看到的是**同一批**链接，改一处三处都变。
///
/// ## 为什么要归一化坐标
///
/// 落点不能存像素：同一个位置在 100% 缩放下是 (640, 320)，调到 150% 就变了，
/// 换个窗口宽度、换一种排版、换台显示器全都不作数。所以 [LinkAnchor.x] /
/// [LinkAnchor.y] 存的是 0..1 的**相对位置**（页面左上角为原点），页面尺寸
/// 怎么变，换算回去都落在同一处。
library;

/// 链接落点的类型。命名会直接写进 JSON，所以以后不要改名，只增不减。
enum LinkTargetKind {
  /// 书里的一页：[LinkAnchor.bookId] + [LinkAnchor.page]，
  /// [LinkAnchor.x] / [LinkAnchor.y] 是页内位置。
  bookPage,

  /// 笔记本里的一个元素（子块 / 卡片 / 手写页……）：
  /// [LinkAnchor.notebookId] + [LinkAnchor.elementId]。
  notebookElement,

  /// 外网地址：[LinkAnchor.url]（http / https）。
  externalUrl,

  /// 本机文件路径：[LinkAnchor.url]（例如 D:\\书\\附录.pdf）。
  filePath,
}

/// 名字 → 枚举。认不出来的落回 [LinkTargetKind.bookPage]，与
/// [markupKindFromName] 同一条规矩：以后多一种落点，老版本读新文件最多把它
/// 当成页链接，而不是整条链接读不进来。
LinkTargetKind linkTargetKindFromName(String? name) =>
    LinkTargetKind.values.firstWhere(
      (k) => k.name == name,
      orElse: () => LinkTargetKind.bookPage,
    );

/// 链接的一端（起点或终点）。
///
/// 只带 [kind] 用得上的那几个字段，其余留 null —— 不为了「结构整齐」硬编一个
/// 假值（假值会被当成真的读出来）。
class LinkAnchor {
  LinkAnchor({
    required this.kind,
    this.bookId,
    this.page = 0,
    this.x = 0,
    this.y = 0,
    this.notebookId,
    this.elementId,
    this.url,
  });

  final LinkTargetKind kind;

  /// [LinkTargetKind.bookPage] / [LinkTargetKind.notebookElement] 用：哪本书。
  final String? bookId;

  /// 0 基页号（[LinkTargetKind.bookPage] 用）。
  final int page;

  /// 页内相对位置，0..1，左上角为原点。页面尺寸变了仍落在同一处。
  final double x;
  final double y;

  /// [LinkTargetKind.notebookElement] 用：哪个笔记本里的元素。
  final String? notebookId;

  /// [LinkTargetKind.notebookElement] 用：元素 id（子块 id 或摘录 id）。
  final String? elementId;

  /// [LinkTargetKind.externalUrl] / [LinkTargetKind.filePath] 用。
  final String? url;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind.name,
        'bookId': bookId,
        'page': page,
        'x': x,
        'y': y,
        'notebookId': notebookId,
        'elementId': elementId,
        'url': url,
      };

  /// 缺字段一律给默认值：老文件没有的键就是没有，不因此读不进来。
  static LinkAnchor fromJson(Map<String, dynamic> j) => LinkAnchor(
        kind: linkTargetKindFromName(j['kind'] as String?),
        bookId: j['bookId'] as String?,
        page: (j['page'] as num?)?.toInt() ?? 0,
        x: (j['x'] as num?)?.toDouble() ?? 0,
        y: (j['y'] as num?)?.toDouble() ?? 0,
        notebookId: j['notebookId'] as String?,
        elementId: j['elementId'] as String?,
        url: j['url'] as String?,
      );

  /// **值相等**（不是同一个对象才算相等）。
  ///
  /// [LibraryService.updateLink] 要靠它判断「这一趟到底改没改」：没改就不该
  /// 刷新时间戳、也不该返回 true —— 否则界面会以为用户动过，白白多存一次盘。
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LinkAnchor &&
          other.kind == kind &&
          other.bookId == bookId &&
          other.page == page &&
          other.x == x &&
          other.y == y &&
          other.notebookId == notebookId &&
          other.elementId == elementId &&
          other.url == url;

  @override
  int get hashCode =>
      Object.hash(kind, bookId, page, x, y, notebookId, elementId, url);

  @override
  String toString() => 'LinkAnchor(${kind.name}, book: $bookId, page: $page, '
      'notebook: $notebookId, element: $elementId, url: $url)';
}

/// 一条超链接：从 [from] 指向 [to]，两端都属于 [bookId] 这本书
/// （跨书跳转本期不做 —— 那条规则一旦进来，就得处理「目标书被删了」）。
class BookLink {
  BookLink({
    required this.id,
    required this.bookId,
    required this.from,
    required this.to,
    DateTime? created,
    DateTime? updatedAt,
  })  : created = created ?? DateTime.now(),
        updatedAt = updatedAt ?? created ?? DateTime.now();

  final String id;

  /// 这条链接属于哪本书。书被移出书库后链接原样留着（[LibraryService.removeBook]
  /// 只标 missing），用户后悔时还找得回来。
  final String bookId;

  LinkAnchor from;
  LinkAnchor to;

  DateTime created;

  /// 最后一次改动（端点被换掉时刷新）。没改过就等于 [created]。
  DateTime updatedAt;

  DateTime get updated => updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'bookId': bookId,
        'from': from.toJson(),
        'to': to.toJson(),
        'created': created.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  /// 缺 from / to 时给一个空的书页锚点，而不是抛：一条读不进来的链接等于
  /// 用户白白丢一条，而「少了一个端点」是能显示成坏链让人重接的。
  static BookLink fromJson(Map<String, dynamic> j) => BookLink(
        id: j['id'] as String,
        bookId: j['bookId'] as String? ?? '',
        from: _anchorOf(j['from']),
        to: _anchorOf(j['to']),
        created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
      );

  static LinkAnchor _anchorOf(dynamic raw) => raw is Map<String, dynamic>
      ? LinkAnchor.fromJson(raw)
      : LinkAnchor(kind: LinkTargetKind.bookPage);

  @override
  String toString() => 'BookLink($id, book: $bookId, $from → $to)';
}
