// 笔记栏的纯模型：NotesNote / NotesTree + id 派生、标题摘要、header / outline 文本。
//
// ── 为什么从 lib\hybrid_main.dart 顶部搬到这里 ──────────────────────────────
// 1. 宿主那一个文件已经 6000+ 行。模型住在里面时，任何并行工作（加正文字段、
//    落盘、搜索）都要在同一段文本上互相踩；搬成独立文件，三件事才能同时做。
// 2. 这里**不许出现 widget / ChangeNotifier / 控件层 import**，只依赖 dart 核心库。
//    否则「笔记模型」的单测就得拖起整个 Flutter 引擎，或者又得把模型塞回宿主。
//    这条是文件存在的前提，不是风格偏好。
//
// ── 三条硬规定（搬迁前就有的，原样保留）──────────────────────────────────────
//   1. 父指针单向（NotesNote.parentId），children 一律现算（childrenOf）——
//      存 children 的话「移动节点」要同时改两个方向，漏一处就是幽灵节点。
//   2. 种类显式（NotesNoteKind），不靠 page/href 是否为空去猜。
//   3. 根是「书」，可以有多条 —— 现在只开一本，但模型不写死成一本。
//
// 与 _tocTreeRows 的目录树（NoteNode）是两套，别混：那棵是「目录里的一章」，
// 只读、导入即整棵替换；这一棵是「笔记栏真正显示的东西」，根是**书**，要能长、
// 能删、能 pin。设计依据见 docs/DESIGN-ink-layers-and-notes-tree.md 第二部分。

/// 笔记本里每一本书的笔记栏根节点 id。
String bookIdFor(String bookKey) => 'b:$bookKey';

/// 目录节点的 id：**结构路径**，不是「第几条」。
///
/// 用「父的 id + 本级摘要」逐层拼，所以重新导入同一份目录会得到**同一串 id**，
/// pin 与用户挂上去的笔记都不会丢。本级用 [stableLabelKey] 摘要，避免标题里的
/// 空格 / 斜杠 / 中文标点进 key；末尾带 index 是为了同一父下重名章节不撞车。
String tocIdFor(String parentId, String label, {required int index}) =>
    '$parentId/${stableLabelKey(label)}#$index';

/// 用户笔记的 id：书根 + 序号 + 内容摘要。同一条内容重复登记会得到同一个 id，
/// 所以「把已有标记搬进树」跑几遍都不会越点越多。
String userIdFor(String rootId, int seq, String text) =>
    '$rootId/u$seq${stableLabelKey(text)}';

/// 稳定的短摘要（FNV-1a 32 位，十六进制）。不是加密哈希，只求「同串同值」。
String stableLabelKey(String text) {
  int h = 0x811c9dc5;
  for (final int unit in text.codeUnits) {
    h ^= unit & 0xff;
    h = (h * 0x01000193) & 0xffffffff;
    h ^= (unit >> 8) & 0xff;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// 把一条标记的正文压成一行标题（笔记栏一行只画一行字）。
String noteLabelOf(String text, {int max = 80}) {
  final String one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (one.isEmpty) return '（空摘录）';
  return one.length <= max ? one : '${one.substring(0, max)}…';
}

/// 笔记节点的三种身份。
///
/// 分三种而不是「有 page 就是目录」，是因为用户笔记可能既没有页码也没有 href，
/// 而书根两者都没有 —— 靠字段猜，迟早把书根当成一条空笔记。
enum NotesNoteKind {
  /// 一册书的根。label = 书名。
  book,

  /// 从目录导入的章节。
  toc,

  /// 用户在书页上做出的标记（高亮 / 下划线 / 波浪）。
  user,
}

/// 拖拽落点三段：目标行**之前 / 之后**（同层插入）或**里面**（成为其子节点）。
enum NoteDropSide { before, after, into }

/// 三段判定：指针在这一行的纵向位置 [dy] → 落点。
///
/// **按行高的百分比划分**（[edgeRatio]），不用固定像素：Flutter 的逻辑像素
/// 已跟随系统缩放，百分比在任何分辨率 / 缩放比下都是「行高的两成」；固定
/// 像素在放大后相对变窄（越难命中），在极矮行上又会吞掉整行。
/// [minEdge] 只是矮行的下限保护，且边带永不超过行高的三分之一 ——
/// 否则行太矮时「进去」这一档会消失。
NoteDropSide noteDropSideAt(
  double dy,
  double height, {
  // **35 / 30 / 35**（用户实测：原来是 15/70/15，"中间那一大条"让往下拖时几乎
  // 总是判成"进入子节点"，想并列放到下面很难）。边界带放宽后，贴近行首/行尾
  // 就是并列插入，只有**正中间那条窄带**才是"收进去当子节点"。
  double edgeRatio = 0.35,
  double minEdge = 4,
}) {
  if (height <= 0) return NoteDropSide.into;
  final double raw = edgeRatio * height > minEdge ? edgeRatio * height : minEdge;
  // 边带最多 40%：保证中间仍留 20%，否则行太矮时「进去」这一档会消失。
  final double edge = raw > height * 0.4 ? height * 0.4 : raw;
  if (dy < edge) return NoteDropSide.before;
  if (dy > height - edge) return NoteDropSide.after;
  return NoteDropSide.into;
}

/// 横向定层：指针的**行内 x** → 目标层级（0 = 最外层）。
///
/// 与 [noteDropSideAt]（纵向决定插在哪一行旁边）合起来用：纵向决定**位置**，
/// 横向决定**层级**。这是编辑器文件树的常规做法，好处是深层节点可以往更浅的
/// 层插 —— 不必死盯父行自己那条窄带。
///
/// [depth] = 悬停行的层级，是**上限**：不能比悬停行更深（更深就等于「它的
/// 孩子」，那是中间那一段 into 的语义，两者不能混）。
/// [indent] = 每层缩进，[base] = 第 0 层的左起点（与行的 padding 一致）。
int noteDropLevelAt(
  double dx,
  int depth, {
  double indent = 13,
  double base = 2,
}) {
  if (depth <= 0) return 0;
  final int raw = ((dx - base) / indent).floor();
  if (raw < 0) return 0;
  return raw > depth ? depth : raw;
}

/// 一条笔记在书里的落点。只用来「跳回去」，不参与树的判定。
class NoteTarget {
  const NoteTarget({this.page = -1, this.href = '', this.bookKey = ''});

  /// PDF 的目标页，0 基；EPUB 恒 -1。
  final int page;

  /// EPUB 的目标 href；PDF 恒空串。
  final String href;

  /// 这条笔记指向哪本书（notesBookKeyOf 的结果）。空 = 当前书。
  /// 多根树下点笔记跳转要按它找书（老项目口径）。
  final String bookKey;

  bool get isEmpty => page < 0 && href.isEmpty && bookKey.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'page': page,
    'href': href,
    if (bookKey.isNotEmpty) 'book': bookKey,
  };

  static NoteTarget fromJson(Object? json) {
    if (json is! Map) return const NoteTarget();
    final Object? p = json['page'];
    final Object? h = json['href'];
    final Object? b = json['book'];
    return NoteTarget(
      page: p is num ? p.toInt() : -1,
      href: h is String ? h : '',
      bookKey: b is String ? b : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NoteTarget && other.page == page && other.href == href;

  @override
  int get hashCode => Object.hash(page, href);
}

/// 树上的一个节点。不可变：改一条就换一个新对象（copyWith）。
class NotesNote {
  const NotesNote({
    required this.id,
    required this.kind,
    required this.label,
    this.parentId,
    this.order = 0,
    this.seq = 0,
    this.target = const NoteTarget(),
    this.expanded = true,
    this.body = '',
    this.title = '',
    this.comments = const <NoteComment>[],
    this.excerpt = '',
  });

  /// 稳定 id：创建后不再变。构造规则见 [bookIdFor] / [tocIdFor] / [userIdFor]。
  final String id;

  final NotesNoteKind kind;

  /// 显示用标题。用户笔记就是它摘到的原文首行。
  final String label;

  /// 父节点 id。null = 这是一个根（只有 [NotesNoteKind.book] 允许）。
  final String? parentId;

  /// 同层排序键，见 [NotesTree.orderForAppend]。
  final int order;

  /// 创建序号（全局递增，不变）。排序 (order, seq)：order 是「用户手动排的
  /// 位置」，seq 只在 order **恰好相等**时兜底（同一批导入的兄弟按创建序）。
  /// 之前兜底是 id 字符串——目录 id 是结构摘要、与时间无关，order 相同的
  /// 两组目录会「随机」相对排列。fromJson 缺省 0，老存档兼容。
  final int seq;

  final NoteTarget target;

  /// 子节点是否展开。book / toc 才有意义。
  final bool expanded;

  /// 用户自己写的正文（纯文本，右侧详情面板编辑）。
  ///
  /// 为什么和 [label] 分开：label 是「摘到的原文首行」，随摘录自动生成、只画一行；
  /// body 是用户敲进去的思考，可以多行、可以为空。合成一个字段的话，
  /// 「正文为空」和「没摘到原文」就分不开，界面没法决定该显示哪句。
  /// 默认 '' 是刻意的：绝大多数调用点（目录导入、书根、没有正文的标记）
  /// 根本不该被逼着写 body: ''。
  final String body;

  /// ① 标题（二级编辑入口里可编辑）。**非空时笔记栏显示它，而不是摘录首行**。
  final String title;

  /// ③ 批注：用户自己的评论，可多条、带时间。旧存档的 body 迁移成第一条。
  final List<NoteComment> comments;

  /// ② 摘录的可编辑文本（用户 2026-11-14：第二栏要能改）。
  ///
  /// 为什么不直接改 [label]：`label` 是标记投影出来的原文首行，拖蓝点改边界
  /// 时会重新投影覆盖（那是期望行为）；用户手工修整过的文字不能被一次拖拽抹掉。
  /// 分工：
  ///   · [label]   = 机器投影（随标记变）；
  ///   · [excerpt] = 用户修整版（笔记栏显示它，导出/Anki 卡也用它）。
  /// 空串 = 没修整过，显示与导出都退回 [label]。
  final String excerpt;

  /// 笔记栏要显示的那一行：修整版优先，没修整就退回投影。
  String get displayText => excerpt.trim().isNotEmpty ? excerpt : label;

  /// 换父节点：多根树下把「挂错书根」的笔记挪回它自己那本书的根。
  ///
  /// 单独一个方法（而不是给 [copyWith] 加 parentId 参数）：父节点是结构，
  /// 随手改会让「这是谁的笔记」变得不可信；改名换锚都用 copyWith，只有
  /// 明确知道自己在修结构时才调这个。
  NotesNote reparented(String? newParentId, {int? newOrder}) => NotesNote(
        id: id,
        kind: kind,
        label: label,
        parentId: newParentId,
        order: newOrder ?? order,
        seq: seq,
        target: target,
        expanded: expanded,
        body: body,
        title: title,
        comments: comments,
      );

  /// 换一个改了字段的副本。
  ///
  /// [clearBody] 的理由和 [NotesTree.copyWith] 的 clearPin 一样：body 用
  /// `?? this.body` 兜底，传 '' 会被当成「没传」，于是**用户永远擦不掉正文**。
  /// 要清空就显式 clearBody: true。
  NotesNote copyWith({
    String? label,
    String? title,
    List<NoteComment>? comments,
    String? excerpt,
    String? body,
    int? order,
    bool? expanded,
    bool clearBody = false,
    /// 换锚点。用来把「从存档读回的旧笔记」重新指到它该在的位置 ——
    /// 旧笔记的 target 可能是空的（那时还没记页码），点它就不跳转。
    NoteTarget? target,
  }) =>
      NotesNote(
        id: id,
        kind: kind,
        label: label ?? this.label,
        parentId: parentId,
        order: order ?? this.order,
        seq: seq,
        target: target ?? this.target,
        expanded: expanded ?? this.expanded,
        body: clearBody ? '' : (body ?? this.body),
        title: title ?? this.title,
        comments: comments ?? this.comments,
        excerpt: excerpt ?? this.excerpt,
      );

  /// 序列化。'b' 只在正文非空时写 —— 空正文占的是绝大多数（目录节点、纯标记），
  /// 每条都写一个空的 "b":"" 会把一棵几百节点的树明显撑大，落盘体积白涨。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'kind': kind.name,
        'label': label,
        if (parentId != null) 'parent': parentId,
        'order': order,
        if (seq != 0) 'seq': seq,
        if (!target.isEmpty) 'at': target.toJson(),
        'exp': expanded,
        if (body.isNotEmpty) 'b': body,
        if (title.isNotEmpty) 't': title,
        if (excerpt.isNotEmpty) 'x': excerpt,
        if (comments.isNotEmpty)
          'cm': <Object?>[for (final NoteComment c in comments) c.toJson()],
      };

  /// 容错读：缺字段 / 未知 kind 一律返回 null，由调用方决定丢弃 ——
  /// 一条坏节点不该让整棵树打不开。
  ///
  /// 'b' 单独容错：缺字段、不是字符串（旧版 json / 手改坏的）一律读成 ''，
  /// **不抛**。正文丢一句是可以接受的损失，整棵树打不开不是。
  static NotesNote? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? id = json['id'];
    final Object? label = json['label'];
    if (id is! String || id.isEmpty || label is! String) return null;
    NotesNoteKind? kind;
    for (final NotesNoteKind k in NotesNoteKind.values) {
      if (k.name == json['kind']) kind = k;
    }
    if (kind == null) return null;
    final Object? parent = json['parent'];
    final Object? order = json['order'];
    final Object? seq = json['seq'];
    final Object? exp = json['exp'];
    final Object? body = json['b'];
    return NotesNote(
      id: id,
      kind: kind,
      label: label,
      parentId: parent is String && parent.isNotEmpty ? parent : null,
      order: order is num ? order.toInt() : 0,
      seq: seq is num ? seq.toInt() : 0,
      target: NoteTarget.fromJson(json['at']),
      expanded: exp is bool ? exp : true,
      body: body is String ? body : '',
      title: json['t'] is String ? json['t'] as String : '',
      excerpt: json['x'] is String ? json['x'] as String : '',
      // 旧存档：body 迁移成第一条批注（读一次即固化，之后 body 不再参与显示）。
      comments: NoteComment.listFromJson(json['cm'],
          legacyBody: body is String ? body : ''),
    );
  }
}


/// 一条批注（笔记的第二层：标题 / 摘录 / **批注** / 之后才是手加的块）。
///
/// 旧存档只有一句 body，读的时候迁移成 id="c0"、atMs=0 的第一条批注 ——
/// 迁移发生在**读取时**，写回后 body 不再参与显示。
class NoteComment {
  const NoteComment({required this.id, required this.text, this.atMs = 0});

  final String id;
  final String text;

  /// 毫秒时间戳；0 = 旧数据（没有时间）。
  final int atMs;

  NoteComment copyWith({String? text}) =>
      NoteComment(id: id, text: text ?? this.text, atMs: atMs);

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'text': text,
        if (atMs != 0) 'at': atMs,
      };

  static NoteComment? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? id = json['id'];
    final Object? text = json['text'];
    if (id is! String || text is! String) return null;
    final Object? at = json['at'];
    return NoteComment(id: id, text: text, atMs: at is num ? at.toInt() : 0);
  }

  /// 读一串批注；空/坏数据一律退回 '' + 旧 body 迁移。
  static List<NoteComment> listFromJson(Object? json, {String legacyBody = ''}) {
    final List<NoteComment> out = <NoteComment>[];
    if (json is List) {
      for (final Object? e in json) {
        final NoteComment? c = NoteComment.fromJson(e);
        if (c != null) out.add(c);
      }
    }
    if (out.isEmpty && legacyBody.isNotEmpty) {
      out.add(NoteComment(id: 'c0', text: legacyBody, atMs: 0));
    }
    return out;
  }
}

/// 笔记栏的树。**一律当不可变值用**：每次改返回新的 NotesTree。
class NotesTree {
  NotesTree({required Map<String, NotesNote> notes, this.pinnedId})
      : _notes = Map<String, NotesNote>.unmodifiable(notes);

  /// 空树。没开书时就是这个。
  static final NotesTree empty = NotesTree(notes: <String, NotesNote>{});

  final Map<String, NotesNote> _notes;

  /// pin 的是**目标父节点**，不是被选中的那条笔记：新笔记落到它下面。
  /// 全局单例 —— 一行上的图钉表示「现在钉的是不是这个节点」。
  final String? pinnedId;

  Iterable<NotesNote> get all => _notes.values;

  bool get isEmpty => _notes.isEmpty;

  int get length => _notes.length;

  NotesNote? operator [](String? id) => id == null ? null : _notes[id];

  /// 根节点（parentId == null），按 order 升序。
  ///
  /// 现在只开一本书，所以最多一条；但**不写死成一条** —— 用户说过「笔记本里有
  /// 几本书就有几个树根」，将来多书时这里直接就有内容。
  List<NotesNote> get roots => _sorted(<NotesNote>[
        for (final NotesNote n in _notes.values)
          if (n.parentId == null) n,
      ]);

  /// 某一层的子节点，按 (order, id) 排。
  List<NotesNote> childrenOf(String? parentId) => _sorted(<NotesNote>[
        for (final NotesNote n in _notes.values)
          if (n.parentId == parentId) n,
      ]);

  static List<NotesNote> _sorted(List<NotesNote> list) => list
    ..sort((NotesNote a, NotesNote b) {
      // (order, seq)：seq 只在 order 相等时兜底（创建序），不再用 id 字符串
      // ——目录 id 是结构摘要，与时间无关，兜底会「随机」排（不稳定）。
      final int byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.seq.compareTo(b.seq);
    });

  /// 从某个节点一路往上（不含自己）。防环：坏数据里 parent 指回子孙时不能死转。
  List<NotesNote> ancestorsOf(String? id) {
    final List<NotesNote> out = <NotesNote>[];
    String? cursor = _notes[id]?.parentId;
    final Set<String> seen = <String>{};
    while (cursor != null && seen.add(cursor)) {
      final NotesNote? n = _notes[cursor];
      if (n == null) break;
      out.add(n);
      cursor = n.parentId;
    }
    return out;
  }

  /// 子树（含自己）的全部 id。
  Set<String> subtreeIds(String id) {
    final Set<String> out = <String>{id};
    final List<String> queue = <String>[id];
    while (queue.isNotEmpty) {
      final String cursor = queue.removeLast();
      for (final NotesNote child in childrenOf(cursor)) {
        if (out.add(child.id)) queue.add(child.id);
      }
    }
    return out;
  }

  /// 追加时的 order：**同层末尾**。用空档（1000 / 2000 / …）而不是 max+1，
  /// 将来要「插在两条之间」时取中点即可，不必重排全表。
  int orderForAppend(String? parentId) {
    int max = 0;
    for (final NotesNote n in _notes.values) {
      if (n.parentId == parentId && n.order > max) max = n.order;
    }
    return max + 1000;
  }

  // ── 拖拽 / 键盘的结构操作（纯函数；非法一律返回原树） ─────────────────────

  /// 该层子节点里 target 的前一个 / 后一个（排序后相邻）。无邻居返回 null。
  NotesNote? _neighborOf(String? parentId, String targetId, bool before) {
    final List<NotesNote> siblings = childrenOf(parentId);
    final int at = siblings.indexWhere((NotesNote n) => n.id == targetId);
    if (at < 0) return null;
    final int other = before ? at - 1 : at + 1;
    if (other < 0 || other >= siblings.length) return null;
    return siblings[other];
  }

  /// 中值 order：插在 [prev] 与 [next] 之间。挤满（差 < 1）时该层重排后重算。
  /// 返回 (order, 重排后的中间树)。
  (int, NotesTree) _orderBetween(
      String? parentId, NotesNote? prev, NotesNote? next, NotesTree tree) {
    if (prev == null) {
      // 排最前：比第一个小一档。
      final List<NotesNote> kids = tree.childrenOf(parentId);
      if (kids.isEmpty) return (1000, tree);
      final int first = kids.first.order;
      return first <= -900000 ? (first - 1000, _renormalized(parentId, tree)) : (first - 500, tree);
    }
    if (next == null) return (prev.order + 1000, tree);
    if (next.order - prev.order > 1) {
      return (prev.order + ((next.order - prev.order) ~/ 2), tree);
    }
    // 挤满：该层整体重排（×1000），再取中值。
    final NotesTree renorm = tree._renormalized(parentId, tree);
    final NotesNote? p2 = renorm[prev.id];
    final NotesNote? n2 = renorm[next.id];
    if (p2 == null || n2 == null) return (prev.order + 1, renorm);
    return (p2.order + ((n2.order - p2.order) ~/ 2), renorm);
  }

  /// 某层按当前序重排为 0,1000,2000…（挤满时兜底；不动 seq）。
  NotesTree _renormalized(String? parentId, NotesTree tree) {
    final List<NotesNote> kids = tree.childrenOf(parentId);
    Map<String, NotesNote> next = Map<String, NotesNote>.of(tree._notes);
    for (int i = 0; i < kids.length; i++) {
      final NotesNote k = kids[i];
      next[k.id] = k.copyWith(order: i * 1000);
    }
    return NotesTree(notes: next, pinnedId: tree.pinnedId);
  }

  /// id 是否为 ancestorId 的后代（含多层；不含自身相等）。
  bool isDescendantOf(String id, String ancestorId) {
    String? cur = this[id]?.parentId;
    while (cur != null) {
      if (cur == ancestorId) return true;
      cur = this[cur]?.parentId;
    }
    return false;
  }

  /// 拖拽落位的唯一入口：把 [id] 放到 [targetId] 的 before/after（同层）
  /// 或 into（成为目标的子节点、排该层末尾）。书根不可拖；拖进自己的
  /// 后代 = 环，拒绝。任何非法返回原树。
  NotesTree moveNote(String id,
      {required String targetId, required NoteDropSide side}) {
    final NotesNote? self = this[id];
    final NotesNote? target = this[targetId];
    if (self == null || target == null) return this;
    if (self.kind == NotesNoteKind.book) return this; // 书根不可拖
    if (id == targetId) return this;
    if (target.kind == NotesNoteKind.book && side != NoteDropSide.into) {
      // 书根只有「放进去」一档（排在根下的最前/最后由 order 决定，
      // before/after 对根没有意义——统一折成 into 排队尾）。
      side = NoteDropSide.into;
    }
    if (side == NoteDropSide.into && target.kind == NotesNoteKind.book) {
      // 根节点收编：挂到根下，排尾。
      return put(self.reparented(target.id, newOrder: orderForAppend(target.id)));
    }
    if (isDescendantOf(targetId, id)) return this; // 环

    if (side == NoteDropSide.into) {
      // 收起的目标顺手展开（放了却看不见等于没放）。
      NotesNote t = target;
      if (!t.expanded) {
        put(t.copyWith(expanded: true));
        t = this[targetId]!;
      }
      return put(self.reparented(t.id, newOrder: orderForAppend(t.id)));
    }

    final String? newParent = target.parentId;
    final NotesNote? prev =
        side == NoteDropSide.before ? _neighborOf(newParent, targetId, true) : target;
    final NotesNote? next =
        side == NoteDropSide.after ? _neighborOf(newParent, targetId, false) : target;
    final (int, NotesTree) r = _orderBetween(newParent, prev, next, this);
    final NotesTree base = r.$2;
    final NotesNote? moved = base[id];
    if (moved == null) return this;
    return base.put(moved.reparented(newParent, newOrder: r.$1));
  }

  /// Tab：[id] 成为**前一可见兄弟**的子节点（降一级）。没有前兄弟则原样。
  NotesTree indentNote(String id) {
    final NotesNote? self = this[id];
    if (self == null || self.kind == NotesNoteKind.book) return this;
    final List<NotesNote> siblings = childrenOf(self.parentId);
    final int at = siblings.indexWhere((NotesNote n) => n.id == id);
    if (at <= 0) return this;
    final NotesNote prev = siblings[at - 1];
    return moveNote(id, targetId: prev.id, side: NoteDropSide.into);
  }

  /// Shift+Tab：[id] 提升一级（与父同级、紧跟父之后）。根下原样。
  NotesTree outdentNote(String id) {
    final NotesNote? self = this[id];
    if (self == null || self.kind == NotesNoteKind.book) return this;
    final String? parent = self.parentId;
    if (parent == null) return this;
    final NotesNote? p = this[parent];
    if (p == null || p.kind == NotesNoteKind.book) return this; // 已在书根下
    return moveNote(id, targetId: p.id, side: NoteDropSide.after);
  }

  /// 删除一组（含各自整棵子树）。返回 (新树, 实际删掉的节点数)。
  (NotesTree, int) deleteNotes(Set<String> ids) {
    final Set<String> doom = <String>{};
    void collect(String id) {
      if (!doom.add(id)) return;
      for (final NotesNote c in childrenOf(id)) {
        collect(c.id);
      }
    }

    int removed = 0;
    for (final String id in ids) {
      final NotesNote? n = this[id];
      if (n == null || n.kind == NotesNoteKind.book) continue; // 书根不可删
      collect(id);
    }
    removed = doom.length;
    if (removed == 0) return (this, 0);
    final Map<String, NotesNote> next = Map<String, NotesNote>.of(_notes);
    for (final String id in doom) {
      next.remove(id);
    }
    String? pin = pinnedId;
    if (pin != null && doom.contains(pin)) pin = null;
    return (NotesTree(notes: next, pinnedId: pin), removed);
  }

  /// 复制一组（各自整棵子树）挂到 [targetId] 下排尾。返回 (新树, 新根 id 集)。
  /// 新 id = 旧 id + '#c<序号>'；同一源复制多次序号不同，不撞。
  (NotesTree, List<String>) copyNotesInto(
      Set<String> ids, String targetId) {
    if (this[targetId] == null) return (this, const <String>[]);
    int copySeq = DateTime.now().microsecondsSinceEpoch % 1000000;
    final Map<String, NotesNote> add = <String, NotesNote>{};
    final List<String> newRoots = <String>[];

    void clone(String srcId, String newParentId, int order) {
      final NotesNote src = this[srcId]!;
      final String newId = '${src.id}#c$copySeq';
      copySeq++;
      // **复制要换 id**：reparented 保留源 id，putAll 按 Note.id 落键 ——
      // 拿它复制的话新 id 的条目会以旧 id 进树，查新 id 永远是 null。
      add[newId] = NotesNote(
        id: newId,
        kind: src.kind,
        label: src.label,
        parentId: newParentId,
        order: order,
        seq: src.seq,
        target: src.target,
        expanded: src.expanded,
        body: src.body,
      );
      if (newParentId == targetId) newRoots.add(newId);
      for (final NotesNote c in childrenOf(src.id)) {
        clone(c.id, newId, c.order);
      }
    }

    int order = orderForAppend(targetId);
    for (final String id in ids) {
      if (this[id] == null || add.containsKey(id)) continue;
      clone(id, targetId, order);
      order += 1000;
    }
    if (add.isEmpty) return (this, const <String>[]);
    final NotesNote? t = this[targetId];
    NotesTree base = this;
    if (t != null && !t.expanded) {
      base = put(t.copyWith(expanded: true));
    }
    return (base.putAll(add.values), newRoots);
  }

  NotesTree copyWith({
    Map<String, NotesNote>? notes,
    String? pinnedId,
    bool clearPin = false,
  }) =>
      NotesTree(
        notes: notes ?? _notes,
        pinnedId: clearPin ? null : (pinnedId ?? this.pinnedId),
      );

  /// 放一个节点进去（同 id 覆盖）。自动进树靠它做幂等：同一条标记重复登记不增行。
  NotesTree put(NotesNote note) =>
      copyWith(notes: <String, NotesNote>{..._notes, note.id: note});

  NotesTree putAll(Iterable<NotesNote> notes) => copyWith(
        notes: <String, NotesNote>{
          ..._notes,
          for (final NotesNote n in notes) n.id: n,
        },
      );

  /// 删一个节点**连它的整棵子树**。删的若是 pin 目标，pin 走 [resolvePin] 降级。
  NotesTree removeSubtree(String id) {
    final Set<String> gone = subtreeIds(id);
    final Map<String, NotesNote> next = <String, NotesNote>{};
    for (final NotesNote n in _notes.values) {
      if (gone.contains(n.id)) continue;
      next[n.id] = n;
    }
    final NotesTree out = NotesTree(notes: next, pinnedId: pinnedId);
    if (pinnedId == null || !(gone.contains(pinnedId))) return out;
    return out.copyWith(pinnedId: out.resolvePin(pinnedId), clearPin: out.resolvePin(pinnedId) == null);
  }

  /// pin 一个节点（同一条再 pin = 取消）。
  NotesTree pin(String id) =>
      pinnedId == id ? copyWith(clearPin: true) : copyWith(pinnedId: id);

  /// 把可能失效的 pin 解析成一个仍然存在的目标。降级顺序：
  /// ① 原目标还在 → 原样；② 否则沿结构 id 往上找最近存活祖先；
  /// ③ 否则钉第一条书根；④ 都没有 → null（= 无 pin）。
  String? resolvePin(String? id) {
    if (id == null) return null;
    if (_notes.containsKey(id)) return id;
    String probe = id;
    while (true) {
      final int cut = probe.lastIndexOf('/');
      if (cut <= 0) break;
      probe = probe.substring(0, cut);
      if (_notes.containsKey(probe)) return probe;
    }
    for (final NotesNote r in roots) {
      if (r.kind == NotesNoteKind.book) return r.id;
    }
    return null;
  }

  /// 新笔记该落到哪个父下：pin 的节点活着就钉它，否则落到根下（= 树里最底部，
  /// 因为它 order 最大）。返回 null 表示这棵树还没有根。
  String? targetParentFor(String? rootId) => resolvePin(pinnedId) ?? rootId;

  Map<String, Object?> toJson() => <String, Object?>{
        if (pinnedId != null) 'pin': pinnedId,
        'notes': <Object?>[for (final NotesNote n in _notes.values) n.toJson()],
      };

  /// 容错读：坏节点逐个丢弃，**绝不因为一条坏数据丢掉整棵树**。
  static NotesTree fromJson(Object? json) {
    if (json is! Map) return NotesTree.empty;
    final Object? rawPin = json['pin'];
    final Map<String, NotesNote> notes = <String, NotesNote>{};
    final Object? rawNotes = json['notes'];
    if (rawNotes is List) {
      for (final Object? item in rawNotes) {
        final NotesNote? n = NotesNote.fromJson(item);
        if (n != null) notes[n.id] = n;
      }
    }
    // 父指针指向不存在的节点 → 挂到根，别留幽灵。
    // 这里逐字段重建而不是 copyWith，因为 copyWith 明说不改 parentId；
    // body 必须一起带上 —— 漏了它就是「读一次盘正文全没，而且不报错」。
    final Map<String, NotesNote> fixed = <String, NotesNote>{};
    for (final NotesNote n in notes.values) {
      fixed[n.id] = n.parentId != null && !notes.containsKey(n.parentId)
          ? NotesNote(
              id: n.id,
              kind: n.kind,
              label: n.label,
              order: n.order,
              target: n.target,
              expanded: n.expanded,
              body: n.body,
            )
          : n;
    }
    final NotesTree tree = NotesTree(
      notes: fixed,
      pinnedId: rawPin is String && rawPin.isNotEmpty ? rawPin : null,
    );
    return _withResolvedPin(tree);
  }
}

/// 把 pin 落到一个仍然存在的目标上（悬挂降级）。读盘后、删节点后都过一遍。
NotesTree _withResolvedPin(NotesTree tree) {
  final String? resolved = tree.resolvePin(tree.pinnedId);
  if (resolved == tree.pinnedId) return tree;
  return tree.copyWith(pinnedId: resolved, clearPin: resolved == null);
}

/// 换书时把 pin 清掉 —— **pin 不能跨书残留**。
///
/// 树可以留着（笔记要跟着书走，用户的标记还在），但「钉在谁身上」是这本书里的
/// 位置，指向另一本书的节点毫无意义。
NotesTree notesRepinOnBookSwitch(NotesTree tree) => tree.copyWith(clearPin: true);

/// 笔记栏头部那行字。抽成纯函数是为了能单测「有 pin 时头部长什么样」。
String notesHeaderText({
  required int noteCount,
  required int tocCount,
  required NotesTree tree,
}) {
  // **只留数字**（用户裁定："笔记数"三个字占地方）：`(1362)`。
  final String base = '($noteCount)';
  final String withToc = tocCount == 0 ? base : '$base · 目录 $tocCount';
  final NotesNote? pin = tree[tree.pinnedId];
  return pin == null ? withToc : '$withToc · 钉在「${pin.label}」';
}

/// 按书名把当前这本书登记成笔记栏最原始的树根。
///
/// 只收 key + title，不收宿主的 DemoBook：模型一旦认识宿主类型，这个文件就再也
/// 离不开 hybrid_main.dart（绕回搬迁前的老问题）。宿主的 bookRootOf(DemoBook)
/// 现在只是转手调用它。
NotesNote notesBookRoot({required String bookKey, required String title}) =>
    NotesNote(
      id: bookIdFor(bookKey),
      kind: NotesNoteKind.book,
      label: title,
      order: 1000,
    );

/// 树的形状摘要：给测试与自检用的一行字。
///
/// 形如 b:fogg(2)[u:…, t:…(1)[u:…]]。不参与渲染，只为了让「新笔记落到了哪儿」
/// 这件事可断言 —— 不然只能靠截图。
String notesOutline(NotesTree tree) {
  final StringBuffer out = StringBuffer();
  void walk(String? parentId, int depth) {
    for (final NotesNote n in tree.childrenOf(parentId)) {
      out.write('\n${'  ' * depth}');
      out.write(n.id);
      if (n.kind == NotesNoteKind.book) out.write(' [book]');
      if (!n.expanded) out.write(' [-]');
      walk(n.id, depth + 1);
    }
  }

  for (final NotesNote r in tree.roots) {
    walk(r.parentId, 0);
  }
  return out.toString().trimLeft();
}
