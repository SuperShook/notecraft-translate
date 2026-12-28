// Notecraft · 库数据层（应用侧）
//
// 这一层是**界面与 `notecraft_core` 之间唯一的桥**。核心包里放着模型、序列化
// 与业务规则；这里只做三件事：
//
//   1. 把种子数据装进一个真正的 `Library`（进程内单例 `hub`）；
//   2. 把界面上每一张卡片要用的东西拼成一个视图对象 —— [Nb]（笔记本）与
//      [NbFolder]（文件夹）；
//   3. 把界面上每一个动作用 `LibraryService` 落到那份 `Library` 上。
//
// ── 为什么界面看到的是笔记本，不是书 ──────────────────────────────
//
// 书是**纯资源**：文件名、格式、大小、位置、页数。它永远不出现在书架上。
// 用户平时说的「我那本书」，实际指的是**笔记本** —— 外面那层封面是主力书的
// 首页缩略图，进度是主力书读到哪一页，星级/标签/备注是他对「这次主题阅读」
// 的评价，而不是对那个 PDF 文件的评价。
//
// 所以 [Nb] 不是「书」，是「笔记本 + 主力书」拼出来的卡片视图。名字取 Nb
// 而不是 Book，就是为了让这条界线在代码里一眼看得见。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'library_seed.dart';
import 'search_seed.dart';
import 'widgets.dart';

/// 演示用的「现在」。
///
/// **不能用 `DateTime.now()`**：截图要能逐像素对照，相对时间一算出来就天天变。
/// 所有「多久以前」都由这个固定时刻减去真实日期得来，改它等于把全库时间线整体挪。
final DateTime kMockNow = DateTime(2026, 10, 16, 22, 40);

/// 没有真实路径时拼「文件所在位置」用的根目录。
const String kLibraryRoot = r'D:\Notecraft\书库';

/// 书名 → 样张资产。**显式覆盖**，不参与 [sampleAssetOf] 的散列。
///
/// 为什么需要这张表：种子摘录（search_seed.dart）的页码与原文必须真的能在
/// 打开的那本样张里找到，下一步「进书 → 在那一页把命中句涂黄」才涂得出来。
/// 而按书名散列挑样张的结果不可控 —— 同一句话可能被分到一本没有它的书里。
/// 所以这些书钉死到具体样张，其余（没有种子摘录的）继续走原来的散列。
///
/// 键是**书名**，不是笔记本名：摘录跟着书走（见 Library.markupsOf），同一本
/// 书会在含它的每本笔记本里出现 —— 按笔记本钉死，同一本书从两本笔记本打开
/// 就是两套完全不同的正文，页码与原文必然对不上。这张表由 11 本笔记本各自的
/// 主力书换算而来，冲突只有一处：政府论（上篇）同时属于「政治学导论」与
/// 「洛克：政府与理解论」，以种子摘录的正文为准，取灯塔史样张。
///
/// 两本中文样张的页数：sample-epub2 = 32 页（茶事），sample-epub3 = 49 页（灯塔史）。
/// 改这里等于改 search_seed.dart 里那 12 条摘录的前提，改完必须跑
/// test/seed_highlight_test.dart —— 它逐条断言页码与原文在样张里对得上。
const Map<String, String> kBookSampleAssets = <String, String>{
  // 茶事样张（sample-epub2，32 页）
  '政治学通识': 'assets/books/sample-epub2.epub',
  '制度基因：中国制度与极权主义制度的起源': 'assets/books/sample-epub2.epub',
  '代码大全（第2版）': 'assets/books/sample-epub2.epub',
  '证券分析：原书第 6 版': 'assets/books/sample-epub2.epub',
  '重温微积分': 'assets/books/sample-epub2.epub',
  '注意力：专注的科学与训练': 'assets/books/sample-epub2.epub',
  // 灯塔史样张（sample-epub3，49 页）
  '政府论（上篇）': 'assets/books/sample-epub3.epub',
  '《量子力学教程 第2版》全程导学及习题全解': 'assets/books/sample-epub3.epub',
  '尼采（上）': 'assets/books/sample-epub3.epub',
  '分析与思考：黄奇帆的复旦经济课': 'assets/books/sample-epub3.epub',
  '没有内容的人': 'assets/books/sample-epub3.epub',
};

/// 一本书用哪本样张（assets/ 下，路径交给阅读器）。
///
/// 先查 [kBookSampleAssets]：种子摘录的页码与原文必须真的出现在那里指定的
/// 样张里，散列挑样张让这件事不可控，所以那些书显式钉死。
String sampleAssetOf(Book? b) {
  if (b == null) return 'assets/books/sample-epub3.epub';
  final String? fixed = kBookSampleAssets[b.title];
  if (fixed != null) return fixed;
  if (b.format == BookFormat.pdf) return 'assets/books/sample-long.pdf';
  const List<String> eps = <String>[
    'assets/books/sample-epub3.epub',
    'assets/books/sample-epub2.epub',
    'assets/books/sample-epub-mixed.epub',
  ];
  // 自己算一个稳定的散列：String.hashCode 不保证跨版本一致，
  // 截图对照时同一本换了样张会让人以为改坏了。
  final int h = b.title.codeUnits.fold<int>(0, (int a, int x) => (a + x) % 9973);
  return eps[h % eps.length];
}

/// 书级种子：书名 → （星级、标签、备注）。
///
/// 为什么要有一张表：书级的三个字段是这一版才落到 Book 上的，种子书全部
/// rating=0 / tags=[] / remark='' —— 不补几条，「星级」「备注」两列会是一片
/// 「—」，左下角那节标签栏一个标签都没有，那两处到底是没做还是没数据就
/// 分不清了。
///
/// 按**书名**认书、不按下标：下标是 kSeedBooks 的书写顺序，中间插一本新书，
/// 后面每一条都跟着错位，而且错得很安静（星级挂到别的书上）。书名的代价是
/// 改名要同步改这里 —— 漏了只会少一条示范数据，不会张冠李戴。
///
/// 标签只用 kSeedTagColors 里已有的名字，免得动 Library.tags 又多出几行。
const List<(String, int, List<String>, String)> _kSeedBookNotes =
    <(String, int, List<String>, String)>[
  ('政治学通识', 5, <String>['重点', '已读完'], '通识课教材，第 3 章讲国家能力'),
  ('制度基因：中国制度与极权主义制度的起源', 4, <String>['需复习'], '制度起源那两章要重读'),
  ('证券分析：原书第 6 版', 2, <String>['待读', '工具书'], '太厚，先看第 1 篇'),
  ('《量子力学教程 第2版》全程导学及习题全解', 3, <String>['习题'], ''),
  ('代码大全（第2版）', 5, <String>['工具书', '已读完'], '案头常备，翻到哪页都有用'),
  ('正则表达式必知必会（修订版）', 4, <String>['已读完'], '第 6 章的回溯要小心'),
  ('没有内容的人', 3, <String>['待读', '哲学'], ''),
  ('制造消费者：消费主义全球史', 4, <String>['经济'], '消费主义史的入门读物'),
];

// ─────────────────────────────────────────────────────────────────────────────
// 库单例
// ─────────────────────────────────────────────────────────────────────────────

/// 装着一份 `Library` 与一个 `LibraryService` 的小壳子。
///
/// 为什么要有它：界面里几十处都要「读到某一本笔记本」和「改一下某一本笔记本」，
/// 一路透传 `Library` 与 `LibraryService` 会让每个小控件的构造签名都多两个字段。
/// 集中放一处，改动面小。
///
/// 注意它**不是 ChangeNotifier** —— 界面本来就用 `setState` 驱动重建，
/// 再挂一套通知等于两个真相。改完数据由调用方自己 `setState`。
class LibraryHub {
  LibraryHub() {
    _reset();
  }

  late Library _lib;
  late LibraryService _svc;

  Library get lib => _lib;
  LibraryService get svc => _svc;

  /// 换库信号：**只表示「整库对象被换掉了」**（[adopt] / [reset]），不表示
  /// 「库里某个字段变了」—— 后者仍由调用方自己 `setState`（见类注释）。
  ///
  /// 为什么非要有它：导入、重新载入、撤销删除都是**整份**换库，界面各处手里
  /// 捏着的是旧库里的对象，没有任何一条既有路径会通知它们 —— 换完之后顶栏、
  /// 左栏、书架、开始页还在显示旧内容，用户只会以为导入失败。所以只在
  /// 「整库被换掉」这一件调用方够不着的事上开一条只读信号。
  final ValueNotifier<int> generation = ValueNotifier<int>(0);

  /// 把库恢复成种子状态。测试的 `setUp` 靠它，免得一条用例改了星级
  /// 下一条读到的是改过的值，而失败信息只会说「期望 5 得到 4」。
  void reset() => _reset();

  /// 用一份从磁盘读回来的库替换当前库。启动时调一次。
  ///
  /// 为什么不是「构造时直接 load」：hub 是顶层 final，第一次被碰到就
  /// _reset() 从种子重建；而 load 是异步的。所以顺序是「先建好种子库，
  /// 再整份换掉」。种子库这一下的开销是毫秒级，换来的是 hub 保持成一个
  /// 简单的同步单例。
  void adopt(Library lib) {
    _lib = lib;
    // 老库在这里补齐：用户的 library.json 是在「所有笔记本」「未被收录的
    // 笔记本」之前落盘的，那份文件里只有 7 个文件夹。补种只加缺的、不覆盖
    // 已有的，所以**不需要用户删库重来**。
    ensureSystemFolders(lib);
    // 不传 ids：LibraryService 内部会自己 SeqIdGenerator() + seedFrom(allIds())，
    // 计数器从库里已有的最大编号续上，新建的笔记本/摘录不会跟老 id 撞车。
    _svc = LibraryService(lib);
    generation.value++;
  }

  void _reset() {
    final Library l = Library();
    final IdGenerator ids = SeqIdGenerator();

    // ── 文件夹。第一个是系统文件夹「最近使用的笔记本」，
    //    它的 id 必须与 core 的 kRecentFolderId 一致，否则「最近」会退化成空文件夹。
    for (int i = 0; i < kSeedFolders.length; i++) {
      final FolderSeed s = kSeedFolders[i];
      final BookFolder f = BookFolder(
        id: s.id,
        name: s.name,
        icon: s.icon,
        color: s.color,
        system: s.system,
        pinned: s.pinned,
        order: i.toDouble(),
      );
      if (!s.system) {
        // 系统文件夹没有「上次打开」这个概念 —— 它永远是最新的。
        f.lastOpenedAt = DateTime.tryParse('2026-10-1${(i % 9).toString()}');
      }
      l.folders.add(f);
    }

    // ── 书。纯资源：只有文件名/格式/作者/大小/页数/时间。**没有进度、星级、标签。**
    final List<Book> books = <Book>[];
    for (int i = 0; i < kSeedBooks.length; i++) {
      final BookSeed s = kSeedBooks[i];
      final Book b = Book(
        id: ids.next('bk'),
        fileName: '${s.title}.${_extOf(s.format)}',
        format: s.format,
        author: s.author,
        pageCount: s.pages,
        sizeBytes: _estimateBytes(s.format, s.pages),
        path: '$kLibraryRoot\\${s.title}.${_extOf(s.format)}',
        color: s.color,
        // 导入时间拉成一条时间线，书籍库「按加入时间排」才有意义。
        addedAt: DateTime(2026, 1, 1).add(Duration(days: i * 7)),
        fileTime: DateTime(2025, 6, 1).add(Duration(days: i * 3)),
      );
      books.add(b);
      l.books.add(b);
    }

    // ── 笔记本。**这才是操作单元**：书单、主力书、进度、星级、标签、备注、归属。
    for (final NotebookSeed s in kSeedNotebooks) {
      final Notebook nb = Notebook(
        id: ids.next('nb'),
        name: s.name,
        bookIds: s.bookIndexes.map((int i) => books[i].id).toList(),
        page: s.page,
        rating: s.rating,
        tags: <String>[...s.tags],
        remark: s.remark,
        folderIds: <String>[...s.folderIds],
        pinned: s.pinned,
        created: DateTime.tryParse(s.created) ?? DateTime(2026, 1, 1),
        lastOpenedAt: DateTime.tryParse(s.lastOpened),
        color: kSeedBooks[s.bookIndexes.first].color,
      );
      l.notebooks.add(nb);
    }

    // ── 标签。颜色属于标签本身，不属于「某个笔记本上的这个标签」。
    for (final MapEntry<String, int> e in kSeedTagColors.entries) {
      l.tags.add(Tag(name: e.key, color: e.value));
    }

    // ── 书自己的星级 / 标签 / 备注（见 _kSeedBookNotes）。
    //
    // 这里只能动**局部变量** l 与 books：hub._lib 要到下面几行才赋值，
    // 而 kSeedTagColors / _nextTagColor 那类 helper 都是读 hub.lib 的，
    // 在这一段里调用会读到上一次的库（或直接抛 LateInitializationError）。
    for (final (String title, int stars, List<String> tags, String remark) in _kSeedBookNotes) {
      for (final Book b in books) {
        if (b.title != title) continue;
        b.rating = stars;
        for (final String t in tags) {
          if (!b.tags.contains(t)) b.tags.add(t);
          // 引用了 kSeedTagColors 之外的名字时补一行：标签栏是从 Book.tags
          // 现算的，而颜色要回 Library.tags 里查，缺行会显示成中性灰。
          if (l.tagByName(t) == null) {
            l.tags.add(Tag(name: t, color: kSeedTagColors[t] ?? 0xFF78716C));
          }
        }
        b.remark = remark;
        break;
      }
    }

    // 三个系统文件夹固定排在最前。种子里只写了「最近」，另外两个由补种补上 ——
    // 走的是与老库完全相同的那一条路径，免得「新库的顺序」与「老库补种后的
    // 顺序」变成两套各自演化。
    ensureSystemFolders(l);

    _lib = l;
    _svc = LibraryService(l, ids: ids);

    // ── 摘录。搜索窗要有东西可搜，先造一批手写的。
    //
    // 放在最后：addTextExcerpt 会顺带建大纲节点，得挂到已存在的笔记本上；
    // 而时间戳要统一按 kMockNow 往前推，不能让它用 DateTime.now()。
    seedDemoMarkups(_svc, kMockNow);

    generation.value++;
  }
}

/// 全局单例。界面通过它读数据。
final LibraryHub hub = LibraryHub();

/// 「请书架按这个标签筛」——左栏标签行、标签窗都可能发起。
///
/// 为什么用一条全局信号而不是给 [ShelfArea] 加一个 `initialTag` 参数：
/// 第 3 次点左栏标签时，书架那个 State 早就活着了，构造参数再变也不会
/// 重新走 `initState`。传参只对「第一次建出来」有效，用户会看到「点
/// 第一个标签生效、点第二个没反应」。
///
/// 写成 `ValueNotifier` 而不是普通变量：书架要能在自己活着的时候收到
/// 通知。它自己消费完就把值清回 null，免得下次重建又被同一个值筛住。
final ValueNotifier<String?> shelfTagRequest = ValueNotifier<String?>(null);

/// 估算字节数。种子数据里没有真实文件，按「页数 × 每页估算体积」算一个确定的值 ——
/// 写成常量表的话 36 本要各写一遍，且和页数对不上会被一眼看穿
/// （2000 页的选集显示 1.2 MB 就不像话）。同一本书永远得到同一个数。
int _estimateBytes(BookFormat f, int pages) {
  final int p = pages > 0 ? pages : 260;
  final double mb = f == BookFormat.pdf ? p * 0.62 : p * 0.012 + 1.4;
  return (mb * 1024 * 1024).round();
}

String _extOf(BookFormat f) => switch (f) {
  BookFormat.pdf => 'pdf',
  BookFormat.epub => 'epub',
  BookFormat.mobi => 'mobi',
  BookFormat.other => 'dat',
};

/// 全库笔记本各自能看到的摘录，**按摘录 id 去重**，顺序 = 笔记本顺序 ×
/// 笔记本内的 [Library.markupsOf] 顺序。
///
/// 为什么必须去重：书级摘录（[Markup.bookId] 有值且 [Markup.notebookId] 为空）
/// 跟书走 —— 同一本书挂在 3 个笔记本里，这条摘录就在 3 个笔记本的
/// [Library.markupsOf] 里各出现一次。复习队列、搜索结果、统计三处都是
/// 「遍历笔记本 × 它身上的摘录」，不去重就会把同一条卡算 3 遍。
///
/// 出现在多个笔记本里时，[markupNotebookOf] 给出的**第一个**所有者
/// （按 [Library.notebooks] 的顺序）就是界面显示的那一个出处。
List<Markup> visibleMarkups(Library lib) {
  final Set<String> seen = <String>{};
  final List<Markup> out = <Markup>[];
  for (final Notebook nb in lib.notebooks) {
    for (final Markup m in lib.markupsOf(nb)) {
      if (seen.add(m.id)) out.add(m);
    }
  }
  return out;
}

/// 这条摘录在界面上归哪个笔记本：第一个能看到它的那个（[Library.notebooks]
/// 的顺序）。书级摘录可能被好几个笔记本看到，取第一个才与复习卡出处那一行
/// 的写法一致。谁也看不到（无主）返回 null。
Notebook? markupNotebookOf(Library lib, String markupId) {
  for (final Notebook nb in lib.notebooks) {
    for (final Markup m in lib.markupsOf(nb)) {
      if (m.id == markupId) return nb;
    }
  }
  return null;
}

// ─────────────────────────────────────────────────────────────────────────────
// 视图对象：笔记本
// ─────────────────────────────────────────────────────────────────────────────

/// 界面视角的「一本书」——**其实是一个笔记本**。
///
/// 它把「笔记本自己的字段」和「主力书带过来的字段」拼在一起，凑成卡片需要的
/// 全部信息。界面只读它，改它一律走 [hub]。
class Nb {
  Nb(this.nb);

  final Notebook nb;

  Library get _lib => hub.lib;

  /// 主力书。**空笔记本返回 null**，调用方必须处理「没有主力书」这一态：
  /// 它没有缩略图也没有进度，封面用 [nb] 自己的纯色铺满。
  Book? get primary => _lib.primaryBookOf(nb);

  @override
  bool operator ==(Object other) => other is Nb && other.nb.id == nb.id;

  @override
  int get hashCode => nb.id.hashCode;

  // ── 笔记本自己的 ──────────────────────────────────────────────

  String get id => nb.id;

  /// 书名 = **笔记本名**。改名改的是它，不是磁盘上那个文件。
  String get title => nb.name;

  int get rating => nb.rating;
  List<String> get tags => nb.tags;
  String get remark => nb.remark;
  bool get pinned => nb.pinned;
  bool get autoOpen => nb.autoOpen;
  List<String> get folderIds => nb.folderIds;

  /// 第一个归属文件夹。列表视图只显示一个，所以取第一个。
  String? get folderId => nb.folderIds.isEmpty ? null : nb.folderIds.first;

  /// 已读页数（0 基）。
  int get read => nb.page;

  /// 笔记条数。**现算**，不存 —— 存一份就有两个真相。
  ///
  /// 口径走 [Library.markupsOf]：摘录的家已经在书库级的全库表上，
  /// `nb.markups` 永远空。
  int get notes => _lib.markupsOf(nb).length;

  /// 有手写笔迹（封面右下角小笔标记）。
  bool get writing =>
      _lib.markupsOf(nb).any((Markup m) => m.kind == MarkupKind.ink);

  /// 创建日期，ISO `yyyy-MM-dd`。
  String get created => _date(nb.created);

  /// 上次打开的日期，ISO `yyyy-MM-dd`；空串 = 从未打开。
  ///
  /// 存**日期**而不是「3 天前」这种相对文案，理由有两条：
  ///   1. 列表要按它排序，相对文案排不了；
  ///   2. 需求方明确要求列表那一列显示日期，不是「多少天前」。
  /// 相对时间仍然要（开始页「上次 2 小时前」更好读），由 [lastReadAgo] 现算。
  String get lastReadAt => nb.lastOpenedAt == null ? '' : _date(nb.lastOpenedAt!);

  // ── 主力书带过来的 ────────────────────────────────────────────

  /// 作者。**可能为空串，而且经常为空** —— PDF 的 `/Author` 缺得厉害。
  String get author => primary?.author ?? '';

  /// `PDF` / `EPUB`。空笔记本给 `—`。
  String get kind => primary?.formatLabel ?? '—';

  int get total => primary?.pageCount ?? 0;

  double get progress => _lib.progressOf(nb);
  bool get finished => total > 0 && read >= total;
  bool get unread => read == 0;

  /// 列表/网格里的进度显示文案。
  String get progressLabel {
    if (total <= 0) return '0%';
    if (finished) return '100%';
    return '${(progress * 100).round()}%';
  }

  /// 排序用的时间戳；从未打开给一个极小值，排到最后。
  int get lastReadStamp =>
      nb.lastOpenedAt?.millisecondsSinceEpoch ?? 0;

  /// 相对时间（「2 小时前」「昨天」）。开始页和状态栏要这个；
  /// 书架列表那一列按需求显示**日期**，用 [lastReadLabel]。
  String get lastReadAgo {
    final DateTime? d = nb.lastOpenedAt;
    if (d == null) return '未开始';
    final int days = kMockNow.difference(d).inDays;
    if (days <= 0) return '今天';
    if (days == 1) return '昨天';
    if (days < 7) return '$days 天前';
    if (days < 14) return '上周';
    if (days < 35) return '${(days / 7).round()} 周前';
    return '${(days / 30).round()} 个月前';
  }

  /// 列表里显示的那一列：日期本身。
  String get lastReadLabel => lastReadAt.isEmpty ? '—' : lastReadAt;

  /// 封面主色。空笔记本用笔记本自己的颜色，有主力书就用它的。
  Color get c1 => Color(primary?.color ?? nb.color);

  /// 封面副色。种子只给了一个色，副色由它算出来（135° 渐变的下半段）。
  Color get c2 {
    final HSLColor h = HSLColor.fromColor(c1);
    return h.withLightness((h.lightness - 0.12).clamp(0.0, 1.0)).toColor();
  }

  /// 演示用的样张资产路径（`assets/` 下）。
  ///
  /// 就是**主力书**的样张：走 [sampleAssetOf] 这个与阅读器同样的入口，
  /// 「打开笔记本」与「从摘录进书」两条路径不会各自挑出一份不一样的正文。
  String get sampleAsset => sampleAssetOf(primary);

  /// 文件大小文案（详情窗用）。
  String get sizeLabel {
    final Book? b = primary;
    if (b == null) return '—';
    return humanSize(b.sizeBytes);
  }

  /// 磁盘上的完整路径（详情窗「文件所在位置」那一栏）。
  String get filePath {
    final Book? b = primary;
    if (b == null) return '—';
    if (b.path.isNotEmpty) return b.path;
    return '$kLibraryRoot\\${b.fileName}';
  }

  /// 主力书那本书的 id。空笔记本给 null。
  String? get primaryBookId => nb.primaryId;

  /// 是不是 [Nb.book] 造出来的临时壳（详情窗里点一本「内含」的书开的那扇）。
  ///
  /// 这种壳的 id 带 `preview:` 前缀，库里查不到 —— 往它身上「新增书」
  /// 或「换主力书」都会落空，所以那些按钮在这种窗里要藏起来。
  bool get isPreview => id.startsWith('preview:');

  /// 详情窗左栏那一排「内含 N 本」里的每一项，代表的是**一本书**而不是
  /// 一个笔记本。这个 getter 把包装还原回书的 id —— 换主力书时要拿它去
  /// 调 `setPrimaryBook`。
  String get soloBookId => nb.bookIds.isEmpty ? '' : nb.bookIds.first;

  /// 这个笔记本里装的书（含主力书），按加入顺序。
  ///
  /// 每一项都是**只装那一本书的临时笔记本** —— 详情窗左侧那块「内含 N 本」
  /// 的预览要能和文件夹预览共用同一套卡片组件，而卡片上的星级/进度/标签
  /// 对一个笔记本才有意义。书本身没有这些，临时笔记本上它们自然是空的，正好。
  List<Nb> get books => _lib.booksOf(nb).map(Nb.book).toList();

  /// 把一本**资源书**包成只装它的临时笔记本。
  ///
  /// id 加 `preview:` 前缀是为了不跟库里真正的笔记本撞车 —— [id] 参与相等
  /// 判断，撞了会让两扇不同的详情窗被当成同一扇。
  factory Nb.book(Book b) => Nb(
    Notebook(
      id: 'preview:${b.id}',
      name: b.title,
      bookIds: <String>[b.id],
      color: b.color,
    ),
  );

  @override
  String toString() => 'Nb(${nb.name})';
}

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

// ─────────────────────────────────────────────────────────────────────────────
// 视图对象：文件夹
// ─────────────────────────────────────────────────────────────────────────────

/// 界面视角的文件夹。**它是笔记本的索引，不是目录** ——
/// 同一个笔记本可以同时出现在好几个文件夹里，删掉文件夹不动笔记本。
class NbFolder {
  NbFolder(this.f);

  final BookFolder f;

  @override
  bool operator ==(Object other) => other is NbFolder && other.f.id == f.id;

  @override
  int get hashCode => f.id.hashCode;

  String get id => f.id;
  String get name => f.name;

  /// 图标。core 里存的是名字串（要能进 JSON），界面要的是 [NIc]。
  NIc get ic => iconFromName(f.icon);

  /// 颜色。**存在文件夹自己身上**（core 的 `color`），不再按 id 查表 ——
  /// 按 id 查表意味着用户新建的文件夹永远分不到颜色。
  Color get color => Color(f.color);

  /// 系统文件夹：不给改名、不给删除、不给换图标（见 [kSystemFolderOrder]）。
  bool get isSystem => f.system;

  /// 是不是「未被收录的笔记本」那一格。以前恒 false（口子先留着），
  /// 现在这个文件夹真的存在了，让它说真话。
  bool get isInbox => f.id == kInboxFolderId;
  bool get editable => !f.system;

  bool get pinned => f.pinned;

  int get count => hub.lib.notebooksIn(f.id).length;

  /// 上一级文件夹；null = 根层。
  String? get parentId => f.parentId;

  /// **直属**子文件夹（不平铺子孙），按 order 升序。父文件夹里除了直属
  /// 笔记本，显示的就是这些卡片。
  List<NbFolder> get children =>
      hub.lib.childFoldersOf(f.id).map(NbFolder.new).toList();

  /// 从根到它自己（含它）的链，面包屑用。core 侧带防环，坏数据不会转圈。
  List<NbFolder> get path =>
      hub.lib.folderAncestors(f.id).map(NbFolder.new).toList();

  int get lastOpenedStamp =>
      f.lastOpenedAt?.millisecondsSinceEpoch ?? 0;

  String get lastOpenedLabel {
    final DateTime? d = f.lastOpenedAt;
    return d == null ? '—' : _date(d);
  }

  /// 磁盘上的路径。文件夹是虚拟分组，路径按名字拼。
  String get dirPath => '$kLibraryRoot\\$name';

  /// 里面所有书的合计体积文案。
  String get sizeLabel {
    int bytes = 0;
    for (final Nb n in notebooks) {
      final Book? b = n.primary;
      if (b != null) bytes += b.sizeBytes;
    }
    return humanSize(bytes);
  }

  /// 这个文件夹里有哪些笔记本。
  List<Nb> get notebooks =>
      hub.lib.notebooksIn(f.id).map(Nb.new).toList();

  @override
  String toString() => 'NbFolder(${f.name})';
}

// ─────────────────────────────────────────────────────────────────────────────
// 图标名 ↔ NIc
// ─────────────────────────────────────────────────────────────────────────────

/// 图标名 → [NIc]。core 里存名字串（要能进 JSON），界面要枚举。
///
/// 认不出来的名字退回 [NIc.folder] —— 用户在别处存了个新图标名，
/// 旧版本打开时不该整张卡都画不出来。
NIc iconFromName(String name) => _byIconName[name] ?? NIc.folder;

String iconNameOf(NIc ic) => _iconNames[ic] ?? 'folder';

final Map<String, NIc> _byIconName = <String, NIc>{
  for (final MapEntry<NIc, String> e in _iconNames.entries) e.value: e.key,
};

const Map<NIc, String> _iconNames = <NIc, String>{
  NIc.folder: 'folder',
  NIc.clock: 'clock',
  NIc.star: 'star',
  NIc.flag: 'flag',
  NIc.fire: 'fire',
  NIc.brain: 'brain',
  NIc.chart: 'chart',
  NIc.layer: 'layer',
  NIc.book: 'book',
  NIc.tag: 'tag',
  NIc.cal: 'cal',
  NIc.check: 'check',
  NIc.pen: 'pen',
  NIc.card: 'card',
  NIc.work: 'work',
  NIc.shelf: 'shelf',
  NIc.eye: 'eye',
  NIc.home: 'home',
  NIc.inbox: 'inbox',
};

/// 换图标调色板。**只列语义讲得通的那些** ——
/// 把整个 [NIc] 摊出来会让用户在一堆箭头和播放键里挑文件夹图标。
const List<NIc> kFolderIconChoices = <NIc>[
  NIc.folder,
  NIc.inbox,
  NIc.layer,
  NIc.star,
  NIc.flag,
  NIc.fire,
  NIc.brain,
  NIc.chart,
  NIc.book,
  NIc.tag,
  NIc.clock,
  NIc.cal,
  NIc.check,
  NIc.pen,
  NIc.card,
  NIc.work,
  NIc.shelf,
  NIc.eye,
  NIc.home,
  NIc.frame,
  NIc.filter,
  NIc.play,
];

// ─────────────────────────────────────────────────────────────────────────────
// 读：列表
// ─────────────────────────────────────────────────────────────────────────────

/// 全部笔记本。
List<Nb> get kBooks => hub.lib.notebooks.map(Nb.new).toList();

/// 全部文件夹。
List<NbFolder> get kFolders => hub.lib.folders.map(NbFolder.new).toList();

/// 某个文件夹里的笔记本。传 `null` 或 `'all'` 表示全库。
List<Nb> booksIn(String? folderId) {
  if (folderId == null || folderId == 'all') return kBooks;
  return hub.lib.notebooksIn(folderId).map(Nb.new).toList();
}

/// 一个文件夹里到底有哪些笔记本。
///
/// 单独抽出来是因为卡片计数、详情窗的左侧预览、文件夹体积三处都要用同一套
/// 口径 —— 各自写一遍迟早会出现「卡片说 4 本、点开只有 3 本」这种当面矛盾。
List<Nb> folderBooks(NbFolder f) => f.notebooks;

/// 一个笔记本独立成「书详情」时用的临时视图。
Nb bookByName(String title) =>
    kBooks.firstWhere((Nb b) => b.title == title, orElse: () => kBooks.first);

// ─────────────────────────────────────────────────────────────────────────────
// 读：单个字段
// ─────────────────────────────────────────────────────────────────────────────

int ratingOf(Nb b) => b.rating;
List<String> tagsOf(Nb b) => b.tags;
String titleOf(Nb b) => b.title;
String remarkOf(Nb b) => b.remark;
bool bookPinned(Nb b) => b.pinned;
bool folderPinned(NbFolder f) => f.pinned;
bool autoOpenOf(Nb b) => b.autoOpen;

int bookOrderOf(Nb b) => hub.lib.notebooks.indexWhere((Notebook n) => n.id == b.id);
int folderOrderOf(NbFolder f) =>
    hub.lib.folders.indexWhere((BookFolder x) => x.id == f.id);

NIc folderIconOf(NbFolder f) => f.ic;
String folderNameOf(NbFolder f) => f.name;

// ── 文件夹备注：搭在标签表上的载体 ───────────────────────────────────────
//
// 为什么不能直接写在文件夹上：BookFolder（core，只读，不许改）没有备注字段，
// 而 LibraryCodec 只落盘 books / notebooks / folders / tags 四张表。标签表是
// 唯一「能进 library.json、又不会在界面上露脸」的地方 —— 标签云 kTags 是从
// 笔记本身上的标签现算的，没有任何笔记本引用的标签在界面上根本看不见
// （连标签窗也列不出来）。
//
// 名字里带 \u0001 与 \u0002：用户在输入框里敲不出这两个控制字符，所以一条
// 真标签不可能撞上这个前缀。格式：<前缀><文件夹 id><分隔符><正文>

const String _kRemarkPrefix = '\u0001foldernote\u0001';
const String _kRemarkSep = '\u0002';

/// 这条标签名是不是「文件夹备注的载体」。
///
/// 公开出来是给界面用的：载体躺在 tags 表里，任何**遍历标签表**的地方
/// （搜索窗把命中文本翻成显示名、颜色查找…）都得先把它排除掉，
/// 否则用户会看见一条带控制字符的「标签」。判据只有这一处，别各处自己写。
bool isFolderRemarkTag(String name) => name.startsWith(_kRemarkPrefix);

/// 用户看得见的标签（= 标签表里剔掉备注载体）。
List<Tag> get visibleTags =>
    hub.lib.tags.where((Tag t) => !isFolderRemarkTag(t.name)).toList(growable: false);

bool _isRemarkCarrier(Tag t) => isFolderRemarkTag(t.name);

String _remarkHead(String folderId) => '$_kRemarkPrefix$folderId$_kRemarkSep';

/// 摘掉一个文件夹的备注载体。改备注与删文件夹都要走它。
void _dropFolderRemark(String id) {
  final String head = _remarkHead(id);
  hub.lib.tags.removeWhere((Tag t) => t.name.startsWith(head));
}

/// 文件夹备注。没写过就是空串。
String folderRemarkOf(NbFolder f) {
  final String head = _remarkHead(f.id);
  for (final Tag t in hub.lib.tags) {
    if (t.name.startsWith(head)) return t.name.substring(head.length);
  }
  return '';
}

// ─────────────────────────────────────────────────────────────────────────────
// 写：全部走 LibraryService
// ─────────────────────────────────────────────────────────────────────────────

void setRating(Nb b, int stars) => hub.svc.setRating(b.id, stars);
void setRemark(Nb b, String v) => hub.svc.setRemark(b.id, v.trim());
void renameBook(Nb b, String name) => hub.svc.renameNotebook(b.id, name.trim());
void togglePinBook(Nb b) => hub.svc.togglePin(b.id);

/// 把某本书设成这个笔记本的主力书。
///
/// 主力书决定三件事：封面用哪本书的首页、学习进度按哪本算、详情窗左边
/// 预览的是哪一页。所以它必须是 bookIds 里的一本 —— 这条由 core 的
/// `setPrimaryBook` 把关，这里不重复判。
void setPrimaryBookOf(Nb nb, String bookId) =>
    hub.svc.setPrimaryBook(nb.id, bookId);

/// 往笔记本里加一本书。已经在里面的话 core 返回 false，这里照样不报错 ——
/// 「重复加入」对用户来说不是失败，是「我要的结果已经是这样了」。
void addBookTo(Nb nb, String bookId) =>
    hub.svc.addBookToNotebook(nb.id, bookId);
void togglePinFolder(NbFolder f) => hub.svc.toggleFolderPin(f.id);
void toggleAutoOpen(Nb b) {
  // 全局只认一个 —— 打开软件时自动打开「很多本」是没有意义的状态。
  final bool on = !b.autoOpen;
  for (final Notebook n in hub.lib.notebooks) {
    if (n.autoOpen) hub.svc.setAutoOpen(n.id, false);
  }
  hub.svc.setAutoOpen(b.id, on);
}

void setTags(Nb b, List<String> tags) {
  for (final String t in b.tags.toList()) {
    if (!tags.contains(t)) hub.svc.removeTag(b.id, t);
  }
  for (final String t in tags) {
    hub.svc.addTag(b.id, t);
  }
}

void addTag(Nb b, String tag) {
  final String t = tag.trim();
  if (t.isEmpty) return;
  hub.svc.ensureTag(t, color: kSeedTagColors[t] ?? 0xFF78716C);
  hub.svc.addTag(b.id, t);
}

void removeTag(Nb b, String tag) => hub.svc.removeTag(b.id, tag);

// ── 书自己的星级 / 标签 / 备注 ───────────────────────────────────────────────
//
// 与上面那一族（setRating / setTags / setRemark）是**两件事**：那些写在
// Notebook 上（这本笔记本里我怎么看这本书），这几个写在 Book 上（这本书
// 本身是什么）。同一本书可以在这个笔记本里是「重点」、在书库里是「已读完」。
//
// 为什么不走 LibraryService：core 的写口按 notebookId 定位（store.dart 的
// setRating / addTag 全是笔记本级），书级字段是 Book 上的一等字段，直接改 +
// 通知一次就够，为它新开一层 service 只会多一个要同步的地方。

/// 改一本书的星级。0 = 未评分（界面显示「—」）。超出 0..5 的值夹回边界。
void setBookRating(Book b, int stars) {
  final int v = stars < 0 ? 0 : (stars > 5 ? 5 : stars);
  if (b.rating == v) return;
  b.rating = v;
  hub.generation.value++;
}

/// 改一本书的标签（整份替换，与 [setTags] 同款逐个增删）。
///
/// 新名字会补进 [Library.tags] —— 左下角那节标签栏是从 Book.tags 现算的，
/// 但标签的颜色回 Library.tags 里查，缺行会显示成中性灰。删掉的标签**不动**
/// [Library.tags]：那是全局分类法，笔记本可能还在用（真删是 [deleteTag]）。
void setBookTags(Book b, List<String> tags) {
  final List<String> want = <String>[];
  for (final String t in tags) {
    final String s = t.trim();
    if (s.isNotEmpty && !want.contains(s)) want.add(s);
  }
  b.tags
    ..clear()
    ..addAll(want);
  for (final String t in want) {
    _ensureTagRow(t);
  }
  hub.generation.value++;
}

/// 给一本书挂一个标签。
void addBookTag(Book b, String tag) {
  final String s = tag.trim();
  if (s.isEmpty || b.tags.contains(s)) return;
  b.tags.add(s);
  _ensureTagRow(s);
  hub.generation.value++;
}

/// 摘掉一本书上的某个标签。标签本身留在库里（见 [setBookTags]）。
void removeBookTag(Book b, String tag) {
  if (!b.tags.remove(tag)) return;
  hub.generation.value++;
}

/// 改一本书的备注。空串 = 没有备注（界面显示「—」）。
void setBookRemark(Book b, String text) {
  final String v = text.trim();
  if (b.remark == v) return;
  b.remark = v;
  hub.generation.value++;
}

/// 库里**被书用过**的标签名（所有 Book.tags 的并集）。
///
/// 排序与左栏标签云（[kTags]）一致：挂的书多的在前，同数按名字 —— 界面
/// 直接照这个顺序画，不要自己再排一遍。
List<String> bookTagNames() {
  final Map<String, int> c = _bookTagCounts();
  final List<String> names = c.keys.toList();
  names.sort((String a, String b) {
    final int d = c[b]!.compareTo(c[a]!);
    return d != 0 ? d : a.compareTo(b);
  });
  return names;
}

/// 有多少本书挂着这个标签。
int bookTagCount(String name) => _bookTagCounts()[name] ?? 0;

/// 挂着这个标签的书，顺序与 [Library.books] 一致。
///
/// 不做「只算当前分区 / 当前格式」的过滤：那是界面把三件事叠起来的事，
/// 数据层只回答「谁挂了这个标签」。
List<Book> booksWithTag(String name) =>
    hub.lib.books.where((Book b) => b.tags.contains(name)).toList();

/// 这本书在哪些笔记本里，按笔记本在库里的顺序（左栏的顺序）。
List<Nb> notebooksOfBook(String bookId) => hub.lib.notebooks
    .where((Notebook n) => n.bookIds.contains(bookId))
    .map(Nb.new)
    .toList();

/// 标签名 → 库里那一行的颜色。查不到时给中性灰（与 [tagColor] 的兜底同色）。
int bookTagColor(String name) => hub.lib.tagByName(name)?.color ?? 0xFF78716C;

/// 标签名 → 挂着它的书的数量。一次遍历算完整张表，给上面几个函数共用。
Map<String, int> _bookTagCounts() {
  final Map<String, int> c = <String, int>{};
  for (final Book b in hub.lib.books) {
    for (final String t in b.tags) {
      c[t] = (c[t] ?? 0) + 1;
    }
  }
  return c;
}

/// 保证 [Library.tags] 里有这个名字的那一行。只加不删。
void _ensureTagRow(String name) {
  if (hub.lib.tagByName(name) != null) return;
  hub.svc.ensureTag(name, color: kSeedTagColors[name] ?? _nextTagColor());
}

// ── 标签本身的操作（库级，不是某一个笔记本上的那一份）────────────────────
//
// 为什么要把这两族分开写、也分开放在界面上：
// `removeTag(b, '重点')` 只摘掉这一本笔记本上的「重点」；
// `deleteTag('重点')` 是**把这个标签整个删掉**，全库所有笔记本一起消失。
// 前者是编辑内容，后者是编辑分类法。把两者做成同一个按钮，用户想「摘掉
// 我这本书的标签」时会把全库的分类删掉，而且删除是静默没有确认的。

/// 挂着这个标签的笔记本。
List<Nb> notebooksWithTag(String tag) =>
    hub.lib.notebooksWithTag(tag).map(Nb.new).toList();

/// 建一个**还没挂到任何笔记本上**的标签。
///
/// 标签云里的标签是从笔记本现算的，所以空标签在云里看不见 —— 但用户
/// 在标签窗里刚输完一个新标签，总得让他在云里看到它，否则「新建」这个
/// 动作没有任何可见回执。返回是否真的新建（已存在则为 false）。
bool ensureTag(String name) {
  final String t = name.trim();
  if (t.isEmpty) return false;
  if (hub.lib.tagByName(t) != null) return true;
  hub.svc.ensureTag(t, color: _nextTagColor());
  return true;
}

/// 删掉整个标签。返回它之前挂了多少个笔记本（调用方拿去 toast）。
int deleteTag(String name) => hub.svc.deleteTag(name);

/// 标签改名。新名字已存在时 core 会**合并**成一条，返回受影响的笔记本数。
int renameTag(String oldName, String newName) =>
    hub.svc.renameTag(oldName, newName.trim());

/// 换色。颜色属于标签自己，换一次全库同名的一起改。
bool recolorTag(String name, int argb) => hub.svc.recolorTag(name, argb);

/// 新标签的默认色：在调色板里轮转，避开已经在用的颜色。
///
/// 不随机也不固定取第一个 —— 固定的话新标签全是同一个色，用户刚建的
/// 那个在云里认不出来；随机会让同一批操作每次截图都不一样。
int _nextTagColor() {
  const List<int> palette = <int>[
    0xFFD97706, 0xFFE11D48, 0xFF2563EB, 0xFF0D9488,
    0xFF7C3AED, 0xFF15803D, 0xFFB45309, 0xFF92400E,
  ];
  final Set<int> used = <int>{for (final Tag t in hub.lib.tags) t.color};
  for (final int c in palette) {
    if (!used.contains(c)) return c;
  }
  // 只数「用户看得见的标签」：文件夹备注的载体也躺在 tags 里（见 _kRemarkPrefix），
  // 把它算进来会让这个兜底色跟着备注数量漂移。
  final int visible = hub.lib.tags.where((Tag t) => !_isRemarkCarrier(t)).length;
  return palette[visible % palette.length];
}

void setFolderIcon(String id, NIc ic) => hub.svc.setFolderIcon(id, iconNameOf(ic));
void renameFolder(String id, String name) => hub.svc.renameFolder(id, name.trim());
/// 写文件夹备注。空串（或全是空白）= 抹掉。
void setFolderRemark(String id, String v) {
  _dropFolderRemark(id);
  final String text = v.trim();
  if (text.isEmpty) return;
  // 走 service 而不是直接 tags.add：标签表的新增路径只有这一条，标签窗与
  // addTag 都从这儿进，绕过它会多出一套真相。
  hub.svc.ensureTag('${_remarkHead(id)}$text');
}
void setFolderColor(String id, int argb) => hub.svc.setFolderColor(id, argb);

/// 移出书籍库 —— 书的记录消失，磁盘文件不动。
bool removeBook(Nb b) => hub.svc.removeNotebook(b.id);

/// 删文件夹。**笔记本与书都不动**，只是少了一条索引。
///
/// 顺带把它的备注载体从标签表里摘掉 —— 文件夹没了，载体就是谁也读不到的
/// 孤儿（界面上看不见，却会一直躺在 library.json 里）。
bool removeFolder(NbFolder f) {
  if (!hub.svc.removeFolder(f.id)) return false;
  _dropFolderRemark(f.id);
  return true;
}

// ─────────────────────────────────────────────────────────────────────────────
// 新建
// ─────────────────────────────────────────────────────────────────────────────

/// 新建一个空文件夹，返回它的包装。
///
/// 颜色按已有文件夹数轮转取 [kFolderPalette] —— 用户新建之后立刻能一眼认出
/// 「这是我刚建的那个」，而不是七八个一模一样的灰块。
///
/// [parentId] 非 null = 建在那一层里。界面在哪个格子里点「新建文件夹」，
/// 新建的就该出现在哪个格子里。
NbFolder createFolder(String name, {String? parentId}) {
  final String n = name.trim();
  final BookFolder f = hub.svc.addFolder(
    n.isEmpty ? '未命名文件夹' : n,
    color: kFolderPalette[hub.lib.folders.length % kFolderPalette.length],
  );
  // 归属只能建完再设：addFolder 不认父参数，而 setFolderParent 是唯一会写
  // parentId、并且带防环校验的入口。
  if (parentId != null) hub.svc.setFolderParent(f.id, parentId);
  return NbFolder(f);
}

/// 新建一个空笔记本。
///
/// 空笔记本在书架上是「未命名笔记本」的纯色卡；一旦离开书架还没被改过名，
/// 就会自动消失（这条规则由 [pruneUntouchedNotebooks] 落实）。
///
/// [folderIds] 是**新本子一落地就归属的文件夹**。用户在某个文件夹里点
/// 「新建笔记本」，期待的是「它出现在我眼前这个格子里」；建到别处、或者
/// 建成一个不属于任何文件夹的孤儿，用户会以为创建失败 —— 数量加了 1，
/// 却哪儿都看不见它。系统文件夹（最近使用）不当归属地：它不是容器，
/// 是一条按时间现算的视图，塞进去明天就自己消失了。
Nb createNotebook({
  String name = '未命名笔记本',
  List<String>? bookIds,
  List<String>? folderIds,
}) {
  final Notebook n = hub.svc.addNotebook(
    name,
    bookIds: bookIds,
    folderIds: folderIds,
  );
  n.created = kMockNow;
  return Nb(n);
}

/// 用户「从没动过」的空笔记本自动消失。
///
/// 判据是「一本书都没装 + 名字还是默认名 + 从没被打开过」。三条同时成立才算 ——
/// 少一条就会误删用户真想留下的空本子（比如他改好了名字，正要往里加书）。
///
/// 返回删掉的个数，调用方拿它决定要不要 toast。
int pruneUntouchedNotebooks() {
  final List<Notebook> dead = <Notebook>[
    for (final Notebook n in hub.lib.notebooks)
      if (n.isEmpty && n.name == '未命名笔记本' && n.lastOpenedAt == null) n,
  ];
  for (final Notebook n in dead) {
    hub.svc.removeNotebook(n.id);
  }
  return dead.length;
}

/// 新建文件夹时轮着用的颜色。与设计稿左栏那几个分类色同一族。
const List<int> kFolderPalette = <int>[
  0xFFD97706,
  0xFFE11D48,
  0xFF0D9488,
  0xFF7C3AED,
  0xFF2563EB,
  0xFFB45309,
  0xFF15803D,
  0xFF78716C,
];

/// 重新装一遍种子。测试的 `setUp` / `tearDown` 靠它。
void resetDemoState() => hub.reset();

// ─────────────────────────────────────────────────────────────────────────────
// 拖文件导入
// ─────────────────────────────────────────────────────────────────────────────

/// 拖进来能认的扩展名。**小写、不带点**，比的时候统一 toLowerCase。
const List<String> kImportableExtensions = <String>['epub', 'pdf'];

/// 这次拖进来的文件名认不认。连点都没有的名字（README）也不认。
bool _isImportableName(String name) {
  final int dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return kImportableExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// 笔记本名 = 文件名去掉最后一个扩展名；去完是空的（.epub 这种）退回默认名。
String _notebookNameOf(String fileName) {
  final int dot = fileName.lastIndexOf('.');
  final String stem = dot < 0 ? fileName : fileName.substring(0, dot);
  return stem.trim().isEmpty ? '未命名笔记本' : stem;
}

/// 把一批拖进来的文件收进书库，返回这次涉及的笔记本，顺序与 [files] 一致。
///
/// 为什么元数据由调用方解析好再传进来：本文件不许 import `dart:io` ——
/// 它会跟着进 web 构建，`File` 一被碰到整个包就编不过。所以「文件多大、
/// 什么时候改的、桌面上的真路径是什么」由拿得到 `File` 的那一层读好，
/// 这里只收结果（未知的大小给 0、未知的时间给 null）。
///
/// 去重分两层，缺一层都会留下脏数据：
///   1. [LibraryService.importBook] 按路径（或同名同大小）认同一本书 ——
///      同一份文件拖两次只会多出**一条 Book**；
///   2. 这本书已经被某个笔记本当主力书，就**复用那个笔记本**（不新建）——
///      否则同一本书拖两次会多出两个笔记本，封面一模一样、进度各自算，
///      用户根本分不清哪个才是自己在读的那本。
List<Nb> importBooksAt({
  required List<({String path, String name, int sizeBytes, DateTime? fileTime})> files,
  String? folderId,
}) {
  final List<Nb> out = <Nb>[];
  for (final ({String path, String name, int sizeBytes, DateTime? fileTime}) f in files) {
    if (!_isImportableName(f.name)) continue; // .txt / .md 之类的静静跳过
    final Book book = hub.svc.importBook(
      fileName: f.name,
      path: f.path,
      sizeBytes: f.sizeBytes,
      fileTime: f.fileTime,
    );
    final Notebook? owner = _notebookOwning(book.id);
    if (owner != null) {
      // 复用：本子已经躺在书架上了，只是这次可能才第一次知道它属于哪个文件夹。
      if (folderId != null) hub.svc.setMembership(owner.id, folderId, true);
      out.add(Nb(owner));
      continue;
    }
    final Nb created = createNotebook(
      name: _notebookNameOf(f.name),
      bookIds: <String>[book.id],
      folderIds: folderId == null ? null : <String>[folderId],
    );
    setPrimaryBookOf(created, book.id);
    out.add(created);
  }
  return out;
}

/// 哪一个笔记本把 [bookId] 当主力书。
///
/// 比的是 `primaryId`（**实际**拿来当主力的那本）而不是 `primaryBookId`
/// 字段：字段可能还没被显式设过，而只装这一本书的本子实际主力就是它 —— 只看
/// 字段会把它漏掉，同一本书拖两次就多出一个笔记本，正是上面第 2 条要防的事。
Notebook? _notebookOwning(String bookId) {
  for (final Notebook n in hub.lib.notebooks) {
    if (n.primaryId == bookId) return n;
  }
  return null;
}
// ─────────────────────────────────────────────────────────────────────────────
// 删除撤销：整库快照
// ─────────────────────────────────────────────────────────────────────────────

/// 删除**之前**留一份整库快照（内容就是 library.json 里那份 JSON）。
///
/// 为什么要整份快照，而不是「记住删了哪一个」：删除会连带改一片东西 ——
/// 删文件夹要抹掉各笔记本身上的引用，删笔记本要连它的摘录、它在文件夹里的
/// 位置一起走。逐条复原迟早漏一处；整份换回去是**精确**的。
String snapshotLibrary() => jsonEncode(LibraryCodec.encode(hub.lib));

/// 用 [snapshotLibrary] 留下的快照把整库换回去（= 撤销刚才那次删除）。
///
/// 换库走 hub.adopt：它会重建 LibraryService，id 生成器按新库里的最大编号
/// 续号，撤销之后新建的东西不会跟老 id 撞车。
bool restoreLibrary(String snap) {
  try {
    hub.adopt(LibraryCodec.decode(jsonDecode(snap) as Map<String, dynamic>));
    return true;
  } catch (_) {
    // 快照是刚刚自己 encode 出来的，读不回来只可能是出了大问题。这里不抛：
    // 撤销失败该给用户一句话，而不是让整个界面炸掉。
    return false;
  }
}

// 这里原来有一个 `void restoreRemoved() => hub.reset();`。在「删除只是改一张
// 内存覆盖表」的年代它勉强能用，T5 让库真落盘之后就成了假的：reset() 会把
// 用户改过的星级/标签/备注一起清掉，而删掉的那个文件夹并不会回来。删除撤销
// 现在走上面这套快照，界面见 detail_window.dart 的 _delete / _toast。

// ─────────────────────────────────────────────────────────────────────────────
// 记忆位置：整份回写
// ─────────────────────────────────────────────────────────────────────────────

/// 把 [b] 在 [shown] 里挪动 [delta] 格。
///
/// **整份回写序号，不是只交换相邻两项** —— 记忆位置是一串稠密序号，
/// 带筛选或置顶时两两交换会让序号立刻不再单调。
void moveBookIn(List<Nb> shown, Nb b, int delta) {
  final int i = shown.indexWhere((Nb x) => x.id == b.id);
  if (i < 0) return;
  final int j = i + delta;
  if (j < 0 || j >= shown.length) return;
  final List<Notebook> order = shown.map((Nb x) => x.nb).toList();
  final Notebook moved = order.removeAt(i);
  order.insert(j, moved);
  // 重排整张表：先按新顺序放，未出现在 shown 里的追加在后面。
  final List<Notebook> all = <Notebook>[...order];
  for (final Notebook n in hub.lib.notebooks) {
    if (!all.any((Notebook x) => x.id == n.id)) all.add(n);
  }
  hub.lib.notebooks
    ..clear()
    ..addAll(all);
}

/// 文件夹版。同上。
void moveFolderIn(List<NbFolder> shown, NbFolder f, int delta) {
  final int i = shown.indexWhere((NbFolder x) => x.id == f.id);
  if (i < 0) return;
  final int j = i + delta;
  if (j < 0 || j >= shown.length) return;
  final List<BookFolder> order = shown.map((NbFolder x) => x.f).toList();
  final BookFolder moved = order.removeAt(i);
  order.insert(j, moved);
  final List<BookFolder> all = <BookFolder>[...order];
  for (final BookFolder x in hub.lib.folders) {
    if (!all.any((BookFolder y) => y.id == x.id)) all.add(x);
  }
  hub.lib.folders
    ..clear()
    ..addAll(all);
}

// ─────────────────────────────────────────────────────────────────────────────
// 记忆位置：拖拽落位（按「相对目标项」，不是目标下标）
// ─────────────────────────────────────────────────────────────────────────────

/// 把文件夹 [id] 挪到 [targetId] 的前面（before）或后面，在**完整列表**里挪。
///
/// 为什么按「目标项」而不是「目标下标」：界面上那一片可能是筛选/搜索之后的
/// 子集，子集里的第 2 个在整表里可能是第 7 个 —— 拿子集下标去插会插错地方。
///
/// 返回 false 的情况：不认识这个 id、不认识目标、自己拖到自己、或者拖的是
/// 系统文件夹（系统文件夹排在固定位置，见 sortedFolders）。界面收到 false
/// 就什么都不做。
bool moveFolderTo(String id, String targetId, {bool before = true}) {
  if (id == targetId) return false;
  final List<BookFolder> all = hub.lib.folders;
  final int from = all.indexWhere((BookFolder f) => f.id == id);
  if (from < 0) return false;
  final BookFolder moved = all[from];
  if (moved.system) return false;
  final int to = all.indexWhere((BookFolder f) => f.id == targetId);
  if (to < 0) return false;
  // **只在同层内换位**：跨层不是「换位」而是「换父级」，那件事归 moveFolderInto
  // （它才改 parentId）。这里必须先拒掉 —— 否则会出现「界面上看着挪过去了、
  // parentId 却没变」的中间态，刷新一次弹回原位，用户会以为拖拽坏了。
  // 同层内则保留原来的下标数学：它已经是对的（被拖项只改自己的下标，
  // 同层兄弟的相对顺序不会被动到）。
  if (all[to].parentId != moved.parentId) return false;
  all.removeAt(from);
  // 目标自己被拖走那一项顶掉之后，它前面少了一项：插到它「之后」时
  // 用的是它原来的下标，插到它「之前」时才是下标减一。
  all.insert(before ? (to > from ? to - 1 : to) : (to > from ? to : to + 1), moved);
  return true;
}

/// 把一个文件夹放进另一个文件夹（[newParentId] 为 null = 移回根层）。
///
/// 和 [moveFolderTo] 的分工：那个是「同层换位」（不动 parentId），这个是
/// 「换父级」。拒绝的四种情况见 core 的 LibraryService.setFolderParent。
bool moveFolderInto(String folderId, String? newParentId) =>
    hub.svc.setFolderParent(folderId, newParentId);

/// 把一个笔记本**加进**某个文件夹。
///
/// 和 [createNotebook] 的 `folderIds` 是同一件事的两种时机：那个在新建时给
/// 归属，这个给已经在书架上的本子补一条。文件夹是索引，所以这**不是移动**
/// —— 本子同时属于几个文件夹是常态。core 对「已经在里面」「文件夹不存在」
/// 返回 false，界面收到 false 就什么都不做。
bool putNotebookInFolder(String notebookId, String folderId) =>
    hub.svc.setMembership(notebookId, folderId, true);

/// 把一个笔记本**挪到**某个文件夹：先移出它现在所在的所有文件夹，再加入目标。
///
/// 和 [putNotebookInFolder] 的分工：那个是「往索引里再加一条」（多归属是常态，
/// 详情窗里勾一下就走它）；这个是拖过去 —— 用户把一本从「甲」拖到「乙」，
/// 期待的是「它现在在乙里」，不是「它同时在甲和乙里」。所以旧的必须先清掉。
///
/// 真变了才返回 true：本来就只属于目标、笔记本不认识、目标文件夹不存在
/// 这三种都返回 false，界面收到 false 就什么都不做。
bool moveNotebookToFolder(String notebookId, String folderId) {
  final Notebook? nb = hub.lib.notebookById(notebookId);
  if (nb == null) return false;
  if (hub.lib.folderById(folderId) == null) return false;
  // 「已经只属于目标」要先判：接着走「先移出再加入」会把它移出又加回，
  // 归属顺序被打乱，返回 true 却说不出哪里变了。
  if (nb.folderIds.length == 1 && nb.folderIds.first == folderId) return false;
  bool changed = false;
  for (final String id in nb.folderIds.toList()) {
    if (id == folderId) continue; // 目标那条留着：移出再重加是白折腾
    if (hub.svc.setMembership(notebookId, id, false)) changed = true;
  }
  if (!nb.folderIds.contains(folderId) &&
      hub.svc.setMembership(notebookId, folderId, true)) {
    changed = true;
  }
  return changed;
}

/// 复制归属：只往目标里加一条，原有的一条都不动。
///
/// 和 [putNotebookInFolder] 是同一个动作（core 的 setMembership 加一条），
/// 「复制」只是它在拖拽语境下的名字：拖动是移动（[moveNotebookToFolder]），
/// 按着修饰键拖动是复制。留一个自己的入口，调用处才读得出这两种手势的差别。
bool copyNotebookToFolder(String notebookId, String folderId) =>
    putNotebookInFolder(notebookId, folderId);

/// 移出全部文件夹 —— 笔记本回到「未被收录的笔记本」那一格。
///
/// 只摘归属，不删笔记本、更不动它装的书：文件夹是索引，从索引里摘掉一条引用
/// 不等于删掉被索引的东西。本来就没有归属时返回 false（什么都没变）。
bool clearNotebookFolders(String notebookId) {
  final Notebook? nb = hub.lib.notebookById(notebookId);
  if (nb == null) return false;
  bool changed = false;
  for (final String id in nb.folderIds.toList()) {
    if (hub.svc.setMembership(notebookId, id, false)) changed = true;
  }
  return changed;
}

/// 笔记本版。同上（笔记本没有系统项）。
///
/// 笔记本**没有嵌套**（归属靠 Notebook.folderIds 多归属），所以这里没有
/// 「同层」可对齐：扁平表换位只改被拖项自己的下标，同层兄弟的相对顺序不会动。
/// 真要「从一个文件夹挪进另一个文件夹」那是改归属（setMembership），不是换位。
bool moveNotebookTo(String id, String targetId, {bool before = true}) {
  if (id == targetId) return false;
  final List<Notebook> all = hub.lib.notebooks;
  final int from = all.indexWhere((Notebook n) => n.id == id);
  if (from < 0) return false;
  final int to = all.indexWhere((Notebook n) => n.id == targetId);
  if (to < 0) return false;
  final Notebook moved = all.removeAt(from);
  all.insert(before ? (to > from ? to - 1 : to) : (to > from ? to : to + 1), moved);
  return true;
}

// ─────────────────────────────────────────────────────────────────────────────
// 统计
// ─────────────────────────────────────────────────────────────────────────────

int get kBookCount => hub.lib.notebooks.length;
int get kReadingCount =>
    kBooks.where((Nb b) => b.read > 0 && !b.finished).length;
int get kUnreadCount => kBooks.where((Nb b) => b.unread).length;
int get kFinishedCount => kBooks.where((Nb b) => b.finished).length;
int get kNotedCount => kBooks.where((Nb b) => b.notes > 0).length;

/// 书架筛选各档的条目数：
/// 0 全部 / 1 最近在读 / 2 未读 / 3 已读完 / 4 有笔记 / 5 重点(星级≥4)
int bookCountOf(int filter) => switch (filter) {
  1 => kReadingCount,
  2 => kUnreadCount,
  3 => kFinishedCount,
  4 => kNotedCount,
  5 => kBooks.where((Nb b) => b.rating >= 4).length,
  _ => kBooks.length,
};

/// 标签云。**从笔记本现算，不写死** —— 写死的话左栏说「重点 4 个」、
/// 点进去只列出 3 本，用户会当场觉得坏了。
List<({String name, int count})> get kTags {
  final Map<String, int> c = <String, int>{};
  for (final Notebook n in hub.lib.notebooks) {
    for (final String t in n.tags) {
      c[t] = (c[t] ?? 0) + 1;
    }
  }
  int colorOf(String t) {
    for (final Tag x in hub.lib.tags) {
      if (x.name == t) return x.color;
    }
    return 0xFF78716C;
  }

  final List<({String name, int count})> out = c.entries
      .map((MapEntry<String, int> e) => (name: e.key, count: e.value))
      .toList()
    ..sort((({String name, int count}) a, ({String name, int count}) b) {
      final int d = b.count.compareTo(a.count);
      return d != 0 ? d : a.name.compareTo(b.name);
    });
  // 颜色存在 Tag 上，界面按名字取 —— 留一个查表入口给它们。
  _tagColorCache
    ..clear()
    ..addEntries(c.keys.map((String k) => MapEntry<String, int>(k, colorOf(k))));
  return out;
}

final Map<String, int> _tagColorCache = <String, int>{};

Color tagColor(String name) => Color(_tagColorCache[name] ?? 0xFF78716C);

// ─────────────────────────────────────────────────────────────────────────────
// 排序
// ─────────────────────────────────────────────────────────────────────────────

/// 排序方案的名字。索引即 [ShelfFilter.sort] 的取值。
///
/// 五项与设计稿的 `CHIPKEYS` 一致：记忆位置 / 名称 / 加入时间 / 上次阅读 / 星级。
/// 右上角那个控件和列表里的列头**必须能排同一批东西** —— 两个入口能排的
/// 项不一样的话，用户点完列头抬头一看控件上的名字没变，会以为两者互不相干。
const List<String> kSortLabels = <String>['记忆位置', '名称', '加入时间', '上次阅读', '星级'];

/// 列排序的键。
///
/// 比 [kSortLabels] 多一个 `progress`：「学习进度」只在列头里有，控件上没有 ——
/// 控件那五个位置已经占满，而进度是个连续量，塞进去会让人以为它和
/// 「记忆位置」是同一类东西（一个是用户拖出来的位置，一个是读书读到哪）。
const List<String> kColumnKeys = <String>[
  'name',
  'created',
  'last',
  'rating',
  'progress',
];

/// 置顶优先的比较器包装：先比置顶，再交给 [rule]。
///
/// 若只做一次 `sort` 再把置顶挪到前面，置顶内部与非置顶内部就各自无序了 ——
/// 看起来像顺序随机。
void _sortPinnedFirst(List<Nb> list, int Function(Nb a, Nb b) rule) {
  list.sort((Nb a, Nb b) {
    final bool pa = bookPinned(a);
    final bool pb = bookPinned(b);
    if (pa != pb) return pa ? -1 : 1;
    return rule(a, b);
  });
}

/// 按右上角控件的方案排序，就地改 [list]。
void sortBooks(List<Nb> list, int sort) {
  _sortPinnedFirst(list, (Nb a, Nb b) => switch (sort) {
    1 => a.title.compareTo(b.title),
    2 => a.created.compareTo(b.created), // 早加入的在前
    3 => b.lastReadStamp.compareTo(a.lastReadStamp), // 最近读的在前
    4 => ratingOf(b).compareTo(ratingOf(a)), // 评分高的在前
    _ => bookOrderOf(a).compareTo(bookOrderOf(b)), // 记忆位置
  });
}

/// 按列表列头排序，就地改 [list]。
///
/// [desc] 只翻转比较方向，**不改变「置顶永远最前」** —— 倒序时把置顶的
/// 挪到队尾，用户会以为图钉坏了。
void sortByColumn(List<Nb> list, String col, bool desc) {
  int Function(Nb a, Nb b) rule = switch (col) {
    'name' => (Nb a, Nb b) => a.title.compareTo(b.title),
    'created' => (Nb a, Nb b) => a.created.compareTo(b.created),
    'last' => (Nb a, Nb b) => a.lastReadStamp.compareTo(b.lastReadStamp),
    'rating' => (Nb a, Nb b) => ratingOf(a).compareTo(ratingOf(b)),
    'progress' => (Nb a, Nb b) => a.progress.compareTo(b.progress),
    _ => (Nb a, Nb b) => bookOrderOf(a).compareTo(bookOrderOf(b)),
  };
  if (desc) {
    final int Function(Nb a, Nb b) asc = rule;
    rule = (Nb a, Nb b) => asc(b, a);
  }
  _sortPinnedFirst(list, rule);
}

// ─────────────────────────────────────────────────────────────────────────────
// 系统文件夹：所有笔记本 / 未被收录的笔记本 / 最近使用的笔记本
// ─────────────────────────────────────────────────────────────────────────────

/// 三个系统文件夹的**固定顺序**。
///
/// 两处读者共用这一份：补种（[ensureSystemFolders] 决定插在哪）与排序
/// （[sortedFolders] 决定谁在最前）—— 各记一套迟早出现「补种补在后面、
/// 排序按另一个顺序排」这种当面矛盾。
const List<String> kSystemFolderOrder = <String>[
  kAllFolderId,
  kInboxFolderId,
  kRecentFolderId,
];

/// 补种时给两个新系统文件夹用的名字 / 图标 / 颜色。
///
/// 图标名必须是 [iconFromName] 认得的（认不出会悄悄退成 folder）。特意用
/// shelf 而不是 library：映射表里没有 library 这个名字。
const Map<String, ({String name, String icon, int color})> kSystemFolderMeta =
    <String, ({String name, String icon, int color})>{
  kAllFolderId: (name: '所有笔记本', icon: 'shelf', color: 0xFF334155),
  kInboxFolderId: (name: '未被收录的笔记本', icon: 'inbox', color: 0xFF0284C7),
};

/// 把库里缺的系统文件夹补齐，并让这三个固定排在最前。
///
/// 为什么要有它：用户的 library.json 是在「所有笔记本」「未被收录的笔记本」
/// 之前落盘的，那份文件里只有 7 个文件夹。启动时补种即可，**不需要删库
/// 重来**；新库走同一条路径（种子只写「最近」），两边顺序因此永远一致。
///
/// 规矩：已存在的文件夹**一个字段都不改**（名字/图标/颜色/order 都不覆盖），
/// 只补缺的；重复调用无副作用。
void ensureSystemFolders(Library l) {
  int at = 0; // 下一个系统文件夹该待的下标
  for (final String id in kSystemFolderOrder) {
    final int found = l.folders.indexWhere((BookFolder x) => x.id == id);
    if (found < 0) {
      final ({String name, String icon, int color})? meta = kSystemFolderMeta[id];
      if (meta == null) continue; // 只认识自己造的那两个
      l.folders.insert(
        at,
        BookFolder(
          id: id,
          name: meta.name,
          icon: meta.icon,
          color: meta.color,
          system: true,
          pinned: false,
          order: at.toDouble(),
        ),
      );
    } else if (found != at) {
      // 老库里的「最近」本来就在最前，这一步不会真动它；万一被挪开过就按固定
      // 顺序挪回来 —— 挪的是列表位置，文件夹本身仍是那一个对象、字段没改。
      l.folders.insert(at, l.folders.removeAt(found));
    }
    at++;
  }
}

/// 系统文件夹在 [kSystemFolderOrder] 里的位次；不是系统文件夹返回 -1。
/// 认不出的系统文件夹排在三个之后 —— 宁可偏后，也不要它插到置顶的前面。
int systemFolderRank(NbFolder f) {
  final int i = kSystemFolderOrder.indexOf(f.id);
  if (i >= 0) return i;
  return f.isSystem ? kSystemFolderOrder.length : -1;
}

/// 文件格的显示顺序：**系统文件夹永远最前**（[kSystemFolderOrder] 的固定序）
/// → 置顶的 → 其余。sort 只管组内：1 = 按名字，其余 = 用户拖出来的顺序。
///
/// 为什么分三段而不是「置顶优先 + 一条规则」：按名字排时「所有笔记本」会落到
/// 一堆文件夹中间 —— 而用户要的是这三个**默认靠前**。注意置顶排不到系统
/// 文件夹前面，哪怕置顶的是别的文件夹。
/// [parentId] 非 null 时只返回该文件夹的**直属子文件夹**（默认 null = 根层）。
///
/// 系统文件夹只在根层出现：子层里冒出「所有笔记本」是错的 —— 它索引的是全库，
/// 不是这一层的子项。正常情况下这三个的 parentId 本来就是 null，这一句只是
/// 防手改过的数据。
List<NbFolder> sortedFolders(int sort, {String? parentId}) {
  final List<NbFolder> list = kFolders
      .where((NbFolder f) => f.parentId == parentId)
      .where((NbFolder f) => parentId == null || !f.isSystem)
      .toList();
  int byRule(NbFolder a, NbFolder b) => switch (sort) {
    1 => a.name.compareTo(b.name),
    _ => folderOrderOf(a).compareTo(folderOrderOf(b)),
  };
  list.sort((NbFolder a, NbFolder b) {
    final int ra = systemFolderRank(a);
    final int rb = systemFolderRank(b);
    if ((ra >= 0) != (rb >= 0)) return ra >= 0 ? -1 : 1;
    if (ra >= 0) return ra.compareTo(rb);
    final bool pa = folderPinned(a);
    final bool pb = folderPinned(b);
    if (pa != pb) return pa ? -1 : 1;
    return byRule(a, b);
  });
  return list;
}

// ─────────────────────────────────────────────────────────────────────────────
// 开始页要的「最近打开」
// ─────────────────────────────────────────────────────────────────────────────

/// 最近打开的几本笔记本。开始页、状态栏、侧栏都用它。
///
/// **现算**，不写死：写死的话用户读了一下午，回到开始页发现「最近」
/// 还是那四个名字，会以为软件没保存。空笔记本与从未打开过的不计。
List<({String title, Color c1, Color c2, int page})> get kRecent {
  return hub.lib
      .recentNotebooks(limit: 6)
      .map(Nb.new)
      .map(
        (Nb b) => (title: b.title, c1: b.c1, c2: b.c2, page: b.read),
      )
      .toList();
}

// ─────────────────────────────────────────────────────────────────────────────
// 筛选状态
// ─────────────────────────────────────────────────────────────────────────────

@immutable
class ShelfFilter {
  const ShelfFilter({
    this.folderId,
    this.tag,
    this.stars,
    this.quick = 0,
    this.sort = 0,
    this.sortMode = 'chip',
    this.colKey = 'last',
    this.colDesc = false,
  });

  /// 选中的文件夹；null = 未按文件夹筛
  final String? folderId;

  /// 选中的标签；null = 不筛标签
  final String? tag;

  /// 星级筛选：选中 n 表示「≥ n 星」
  final int? stars;

  /// 工具条上的快捷档：0 全部 / 1 最近在读 / 2 未读 / 3 已读完 / 4 有笔记 / 5 重点
  final int quick;

  /// 排序方案，取值见 [kSortLabels]：
  /// 0 记忆位置 / 1 名称 / 2 加入时间 / 3 上次阅读 / 4 星级。
  final int sort;

  /// 谁在干活：`chip` = 右上角那个控件，`col` = 列表的列头。
  ///
  /// **两套排序是联动的**：一个启用，另一个就变灰。变灰不等于禁用 ——
  /// 它照样可点，点一下就换回来。这是这个设计里唯一一处「灰」表示
  /// 「备选」而不是「不可用」的地方，所以两边的 tooltip 都写清楚了。
  final String sortMode;

  /// 列排序当前按哪一列，取值见 [kColumnKeys]。
  final String colKey;

  /// 列排序的方向。**只翻转比较方向，不改变「置顶永远最前」**。
  final bool colDesc;

  /// 控件那一路在干活（封面视图里只有它可用）。
  bool get byChip => sortMode != 'col';

  /// 有没有「真的在筛」。默认态是 folderId: 'all'（全部笔记本），
  /// 那不算筛 —— 否则「清空筛选」按钮会一直亮着。
  bool get hasAny =>
      (folderId != null && folderId != 'all') ||
      tag != null ||
      stars != null ||
      quick != 0;

  /// 工具条上真的加了条件（标签 / 星级 / 快捷档）——**不含选中的文件夹**。
  ///
  /// 文件夹是容器，不是筛子：点进一个文件夹是「进到这个格子里」，不是
  /// 「把不合条件的滤掉」。所以一个空文件夹进去就是真的空，那时最该看到
  /// 的是「新建笔记本」那张加号卡；只有三样工具条条件才让「一本都没有」
  /// 变成「筛出来是空的」。
  bool get byFilter => tag != null || stars != null || quick != 0;

  /// 书架最外层：停在「全部笔记本」且没有任何额外筛选。
  bool get atRoot => (folderId == null || folderId == 'all') && !hasAny;

  ShelfFilter copyWith({
    Object? folderId = _sentinel,
    Object? tag = _sentinel,
    Object? stars = _sentinel,
    int? quick,
    int? sort,
    String? sortMode,
    String? colKey,
    bool? colDesc,
  }) => ShelfFilter(
    folderId: folderId == _sentinel ? this.folderId : folderId as String?,
    tag: tag == _sentinel ? this.tag : tag as String?,
    stars: stars == _sentinel ? this.stars : stars as int?,
    quick: quick ?? this.quick,
    sort: sort ?? this.sort,
    sortMode: sortMode ?? this.sortMode,
    colKey: colKey ?? this.colKey,
    colDesc: colDesc ?? this.colDesc,
  );

  static const Object _sentinel = Object();

  /// 面包屑路径，每节已展开成文字。
  List<String> get crumbParts {
    final List<String> parts = <String>['书架'];
    if (folderId != null && folderId != 'all') {
      final NbFolder? f = _folderById(folderId!);
      parts.add(f?.name ?? folderId!);
    }
    if (tag != null) parts.add('标签「$tag」');
    if (stars != null) parts.add('$stars 星以上');
    if (quick != 0) parts.add(_quickLabel(quick));
    return parts;
  }

  /// 面包屑：书架 > 物理教材 > 标签「物理」
  String get crumb => crumbParts.join(' > ');

  /// 应用筛选 + 排序，返回要显示的列表。
  List<Nb> apply() {
    // 「最近使用的笔记本」这一格例外：它**不认排序方案、也不认置顶**，
    // 永远按上次打开倒序。这个文件夹的名字就是它的排序规则 —— 一旦让
    // 置顶插进来，列表中间就会出现一段「日期往回跳」，而用户读到的
    // 仍然是「最近」。core 的 `recentNotebooks()` 已经排好了，直接用。
    if (folderId == kRecentFolderId) {
      return hub.lib.recentNotebooks().map(Nb.new).toList();
    }

    // 文件夹：
    //   null / 'all'  → 全库（文件夹另有专门一行陈列，这里不该再藏书）
    //   具体文件夹 id  → 只给这个文件夹里的笔记本
    List<Nb> list = kBooks.toList();
    switch (folderId) {
      case null || 'all':
        break;
      default:
        list = hub.lib.notebooksIn(folderId!).map(Nb.new).toList();
    }

    // 标签与星级读的是「当前值」而不是构造时常量：用户在列表里点一下
    // 就能改星级/加标签，筛完却不认刚改的结果，用户会以为没生效。
    if (tag != null) {
      list = list.where((Nb b) => tagsOf(b).contains(tag)).toList();
    }
    if (stars != null) {
      list = list.where((Nb b) => ratingOf(b) >= stars!).toList();
    }
    list = switch (quick) {
      1 => list.where((Nb b) => b.read > 0 && !b.finished).toList(),
      2 => list.where((Nb b) => b.unread).toList(),
      3 => list.where((Nb b) => b.finished).toList(),
      4 => list.where((Nb b) => b.notes > 0).toList(),
      5 => list.where((Nb b) => ratingOf(b) >= 4).toList(),
      _ => list,
    };

    // 两套排序是联动的：列头接管时走列排序，否则走右上角控件。
    // 封面视图里没有列头，那一屏的 sortMode 永远是 chip（切换视图时归位，
    // 见 `_ViewSeg` 的回调）—— 否则用户从列表切到封面，会发现顺序还在
    // 按一个他此刻看不见的列在排。
    if (sortMode == 'col') {
      sortByColumn(list, colKey, colDesc);
    } else {
      sortBooks(list, sort);
    }
    return list;
  }

  /// 切到「控件排序」。
  ///
  /// [cycle] 为真时轮换到下一项 —— 点击控件本身是这个意思。列头接管之后
  /// 再点控件，要**回到用户上次在控件里选的那一项**，所以 `sort` 不重置。
  ShelfFilter useChip({bool cycle = false}) => copyWith(
    sortMode: 'chip',
    sort: cycle ? (sort + 1) % kSortLabels.length : sort,
  );

  /// 切到「列排序」。
  ///
  /// 同一列再点一次翻转方向；换一列则重置为升序 —— 与资源管理器一致：
  /// 用户换列是想「按这个看」，不是想「按这个倒着看」。
  ShelfFilter useColumn(String key) => sortMode == 'col' && colKey == key
      ? copyWith(colDesc: !colDesc)
      : copyWith(sortMode: 'col', colKey: key, colDesc: false);
}

NbFolder? _folderById(String id) {
  for (final NbFolder f in kFolders) {
    if (f.id == id) return f;
  }
  return null;
}

String _quickLabel(int quick) => switch (quick) {
  1 => '最近在读',
  2 => '未读',
  3 => '已读完',
  4 => '有笔记',
  _ => '重点',
};
