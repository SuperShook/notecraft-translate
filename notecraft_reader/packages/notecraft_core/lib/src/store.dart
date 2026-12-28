/// Notecraft 数据层 · 存储接口与业务操作
///
/// 这里把「怎么存」和「存什么」分开：
///   * [LibraryStore] 只负责把整个库读出来 / 写回去（网页版写 localStorage，
///     桌面版写文件）；
///   * [LibraryService] 负责所有业务规则（加书、建笔记本、做摘录、删文件夹
///     不动笔记本……）。
/// 这样以后换存储方式、换界面框架，业务规则都不用动。
///
/// ## 两条最容易写错、也最贵的规则
///
/// 1) **书与笔记本是多对多**。同一本 PDF 可以同时进「政治学」和「西方哲學」
///    两个笔记本，两个笔记本各记各的进度。所以 [LibraryService.addBookToNotebook]
///    从来不「移动」书，只往 [Notebook.bookIds] 里补一个 id。
/// 2) **文件夹是索引，不是目录**。删掉一个文件夹绝不动笔记本，更不动书；
///    只把笔记本身上的 [Notebook.folderIds] 里那条引用抹掉。
library;

import 'dart:convert';

import 'link.dart';
import 'models.dart';
import 'srs.dart';

/// 存储后端接口。
abstract class LibraryStore {
  Future<Library?> load();

  Future<void> save(Library library);
}

/// 内存实现：测试用，也顺便验证序列化是否真的能往返。
class MemoryStore implements LibraryStore {
  String? _blob;

  int saveCount = 0;

  @override
  Future<Library?> load() async {
    final blob = _blob;
    if (blob == null) return null;
    return LibraryCodec.decode(jsonDecode(blob) as Map<String, dynamic>);
  }

  @override
  Future<void> save(Library library) async {
    _blob = jsonEncode(LibraryCodec.encode(library));
    saveCount++;
  }

  /// 让测试能检查「存下去的东西长什么样」。
  String? get rawBlob => _blob;
}

/// id 生成器：从已有数据里恢复计数，避免重开后 id 撞车。
abstract class IdGenerator {
  String next(String prefix);

  void seedFrom(Iterable<String> ids);
}

class SeqIdGenerator implements IdGenerator {
  final Map<String, int> _counters = <String, int>{};

  @override
  String next(String prefix) {
    final n = (_counters[prefix] ?? 0) + 1;
    _counters[prefix] = n;
    return '${prefix}_$n';
  }

  @override
  void seedFrom(Iterable<String> ids) {
    for (final id in ids) {
      final i = id.lastIndexOf('_');
      if (i <= 0 || i == id.length - 1) continue;
      final prefix = id.substring(0, i);
      final value = int.tryParse(id.substring(i + 1));
      if (value == null) continue;
      if ((_counters[prefix] ?? 0) < value) _counters[prefix] = value;
    }
  }
}

/// 书的唯一性键。
///
/// 导入时靠它认出「这本已经在库里了」：批量导入最容易出的事故是把同一本书
/// 导两遍，然后用户的书库里出现两份《政府论》，页数还不一样。
/// 优先用完整路径；网页版拿不到路径，退回「文件名 + 字节数」。
///
/// **大小未知时只用文件名**（`sizeBytes > 0` 才拼进去）。这一点很要紧：
/// 把一个「还不知道大小」的书算成 `名字#0`，会让它第二次导入（这次知道大小了）
/// 被当成一本新书 —— 于是「先导入、后补大小」这条再正常不过的路径，
/// 每次都会在书库里多留一份。
String bookKeyFor({required String fileName, String path = '', int sizeBytes = 0}) {
  if (path.isNotEmpty) return path.toLowerCase();
  final String name = fileName.toLowerCase();
  return sizeBytes > 0 ? '$name#$sizeBytes' : name;
}

/// 两条书记录是不是指同一个文件。
///
/// 比 [bookKeyFor] 宽松一档，因为要处理「一边知道大小、一边还不知道」：
/// 大小都已知且不同 → 判定为两本书（同名不同书很常见，只按名字去重会吃掉一本）；
/// 有一边未知 → 认作同一本，把已知信息补上去。
bool sameBookFile({
  required String aName,
  required String aPath,
  required int aSize,
  required String bName,
  required String bPath,
  required int bSize,
}) {
  if (aPath.isNotEmpty && bPath.isNotEmpty) {
    return aPath.toLowerCase() == bPath.toLowerCase();
  }
  if (aName.toLowerCase() != bName.toLowerCase()) return false;
  if (aSize > 0 && bSize > 0) return aSize == bSize;
  return true;
}

/// 删除预览清单里每份最多列几条。界面要的是「先告诉我多不多、再给我前几条」——
/// 一万条全展开既画不动，也让那句「一共 12345 条」淹没在噪声里。
const int kPreviewSampleLimit = 20;

/// 业务操作入口。
class LibraryService {
  LibraryService(this.library, {IdGenerator? ids}) : ids = ids ?? SeqIdGenerator() {
    this.ids.seedFrom(library.allIds());
  }

  final Library library;
  final IdGenerator ids;

  // ── 书库 ────────────────────────────────────────────────────────────────

  /// 往书库里加一本。已经加过（同路径，或同名且大小一致）就返回原来那条，
  /// 并顺手补上这次才知道的字段。
  ///
  /// **这条规则是这个类的存在理由之一**：书库里同一本书出现两份，
  /// 之后所有笔记本的 bookIds 就会指得乱七八糟，是没法事后修的那种脏。
  Book importBook({
    required String fileName,
    String path = '',
    int sizeBytes = 0,
    int pageCount = 0,
    DateTime? fileTime,
    String? thumbPath,
    int color = 0xFF8A8A8A,
  }) {
    for (final b in library.books) {
      final bool same = sameBookFile(
        aName: b.fileName,
        aPath: b.path,
        aSize: b.sizeBytes,
        bName: fileName,
        bPath: path,
        bSize: sizeBytes,
      );
      if (!same) continue;
      // 重新导入同一个文件 = 用户把那本书找回来了：清掉失落标记，它的笔记
      // 自动恢复成正常可见、可跳转。这是「把书加回来」的唯一入口，也是这次
      // 软删除的自然奖励 —— 因为 [removeBook] 没动 bookIds、也没动摘录与节点，
      // 这里只需要把标记清掉，什么都不用重建。
      if (b.isLost) b.lostAt = null;
      if (sizeBytes > 0) b.sizeBytes = sizeBytes;
      if (pageCount > 0) b.pageCount = pageCount;
      if (path.isNotEmpty) b.path = path;
      if (fileTime != null) b.fileTime = fileTime;
      if (thumbPath != null) b.thumbPath = thumbPath;
      return b;
    }
    final book = Book(
      id: ids.next('bk'),
      fileName: fileName,
      format: bookFormatFromExt(fileName),
      sizeBytes: sizeBytes,
      path: path,
      pageCount: pageCount,
      fileTime: fileTime,
      thumbPath: thumbPath,
      color: color,
    );
    library.books.add(book);
    return book;
  }

  /// 把一本书标记为「失落」—— **软删除，那一行留着**。
  ///
  /// 用户的原话是「保留原笔记的所有状态，只是把它们变灰，按书打一个失落笔记
  /// 的标签，变成不可跳转，并且显示它曾经的书名」。所以这里不删 [Book] 行：
  /// 书名是 [Book.title] 从 fileName 现算的，行删了名字就没了，只能往每条摘录
  /// 里抄一份书名快照 —— 那是两份真相，与 [Library.isExternalRef]、
  /// [Library.noteCountOf] 的现算口径相悖。留着行，id 与书名都在，一个笔记本里
  /// 同时失落 A、B 两本书时，两条笔记的标识天然可区分（不同 id、不同书名）。
  ///
  /// **笔记与大纳节点一个都不动**：它们的家是书、是树，不是笔记本的书单。
  /// 摘录的 bookId 仍指着那本失落书 → [Library.bookOfMarkup] 取得到书名，
  /// [Library.canOpenMarkup] 取得到「打不开」，[Library.noteStateOf] 判成
  /// [NoteState.lostBook]。
  ///
  /// **[Notebook.bookIds] 里也留着它的 id**（本次修订特意不改这一点）：
  /// 这是「这条失落笔记该出现在哪个笔记本」的现成来源 —— 摘掉它，失落笔记就
  /// 不知道自己属于哪，用户「一个笔记本里有 A、B 两书」的场景也就无从成立。
  /// 封面与进度**不靠 bookIds 解决**，靠 [Library.booksOf] / [Library.liveBooks]
  /// 排除失落书（那种过滤必须放在数据层，见 models.dart 里 booksOf 的注释）。
  /// [Notebook.primaryBookId] 同样不动：[Library.primaryBookOf] 会在书失落时
  /// 返回 null，而保留了 id 就让它能在书复活后自动恢复主力书，用户不用重设。
  ///
  /// 返回值保持「真删了才 true、重复调用 false」—— 判据是**原本是否失落**。
  /// 不能拿 books.length 当判据：行没删，长度不变，那样永远返回 false。
  ///
  /// 把它加回来：重新 [importBook] 同一个文件会命中既有的去重口径并复活它
  /// （见 [importBook]），它的笔记随之恢复成正常可见、可跳转。
  bool removeBook(String bookId) {
    final Book? b = library.bookById(bookId);
    if (b == null || b.isLost) return false;
    b.lostAt = DateTime.now();
    return true;
  }

  // ── 笔记本 ──────────────────────────────────────────────────────────────

  Notebook addNotebook(String name, {List<String>? bookIds, List<String>? folderIds}) {
    final nb = Notebook(
      id: ids.next('nb'),
      name: name,
      bookIds: bookIds == null ? <String>[] : List<String>.of(bookIds),
      folderIds: folderIds == null ? <String>[] : List<String>.of(folderIds),
    );
    library.notebooks.add(nb);
    return nb;
  }

  /// 删除笔记本。它的**大纲、手写笔迹**一并消失，**但它引用过的书一本都不动**
  /// —— 那些书还躺在书库里，别的笔记本还能用。
  ///
  /// 摘录呢？**一条都不删。** 书级摘录（跟着书走的那批）本来就不属于任何一个
  /// 笔记本，删掉这个笔记本只是少了一个看它的窗口；笔记本级的摘录
  /// （[Markup.notebookId] == 这个 id，草稿纸 / 无书笔记那类）**留在库里**，
  /// 成了「无主笔记」—— 不展示，但也绝不静默丢弃。
  ///
  /// 第一原则是笔记不能丢：用户删的是「一本笔记本」，不是「他在这本笔记本里
  /// 写过的所有字」。真要清掉那些笔记本级笔记，得有一个显式的、用户看得见的
  /// 入口，而不是让他删笔记本时顺手赔进去。
  bool removeNotebook(String notebookId) {
    final before = library.notebooks.length;
    library.notebooks.removeWhere((n) => n.id == notebookId);
    return library.notebooks.length != before;
  }

  bool renameNotebook(String notebookId, String name) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.name = name.trim();
    return true;
  }

  /// 往笔记本里加书。加过了什么都不做（多对多，允许同一本进多个笔记本，
  /// 但不允许同一本在同一个笔记本里出现两次）。
  bool addBookToNotebook(String notebookId, String bookId) {
    final nb = library.notebookById(notebookId);
    if (nb == null || library.bookById(bookId) == null) return false;
    // 失落书不能「加进笔记本」：把书加回来是 [importBook] 的事（用户重新找到
    // 那个文件），不是往书单里塞一个 id —— 后者只会让一本打不开的书重新出现在
    // 这张书单上。所以复活只有一条路，状态不会分出两个来源。
    final Book? b = library.bookById(bookId);
    if (b == null || b.isLost) return false;
    if (nb.bookIds.contains(bookId)) return false;
    nb.bookIds.add(bookId);
    return true;
  }

  /// 只从这个笔记本里拿掉一本书，书本身留在书库。
  bool removeBookFromNotebook(String notebookId, String bookId) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    final removed = nb.bookIds.remove(bookId);
    if (nb.primaryBookId == bookId) nb.primaryBookId = null;
    return removed;
  }

  /// 指定主力书。指定的书不在这个笔记本里时返回 false ——
  /// 允许设一本不存在的书会让 [Library.primaryBookOf] 返回 null，
  /// 界面上一片空白，而用户以为自己设成功了。
  bool setPrimaryBook(String notebookId, String bookId) {
    final nb = library.notebookById(notebookId);
    if (nb == null || !nb.bookIds.contains(bookId)) return false;
    // 失落书不能当主力书：它能留在 bookIds 里（那是失落笔记归属的来源），
    // 但「打开软件时自动打开 / 封面 / 进度」都指着一本打不开的书 —— 那正是
    // 旧注释警告的「封面变空、进度算不出来」，现在由这一行挡住，不指望界面自觉。
    final Book? b = library.bookById(bookId);
    if (b == null || b.isLost) return false;
    nb.primaryBookId = bookId;
    return true;
  }

  bool setPage(String notebookId, int page) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.page = page < 0 ? 0 : page;
    return true;
  }

  /// 标记「打开了这个笔记本」。最近使用的笔记本靠它排。
  bool touchNotebook(String notebookId, {DateTime? at}) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.lastOpenedAt = at ?? DateTime.now();
    return true;
  }

  bool setRating(String notebookId, int rating) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.rating = rating.clamp(0, 5);
    return true;
  }

  bool setRemark(String notebookId, String remark) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.remark = remark;
    return true;
  }

  bool togglePin(String notebookId) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    nb.pinned = !nb.pinned;
    return true;
  }

  /// 设「打开软件时自动打开」。全局只认一个：先把别人取消掉，
  /// 否则下次启动会有两本都在抢着打开。
  bool setAutoOpen(String notebookId, bool on) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    for (final n in library.notebooks) {
      n.autoOpen = on && n.id == notebookId;
    }
    return true;
  }

  // ── 标签 ────────────────────────────────────────────────────────────────

  /// 把标签贴到笔记本上。标签不存在就先建一个 —— 用户不需要「先建标签」，
  /// 他只需要打一个字。
  bool addTag(String notebookId, String tag) {
    final nb = library.notebookById(notebookId);
    final name = tag.trim();
    if (nb == null || name.isEmpty) return false;
    ensureTag(name);
    if (nb.tags.contains(name)) return false;
    nb.tags.add(name);
    return true;
  }

  bool removeTag(String notebookId, String tag) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    return nb.tags.remove(tag);
  }

  /// 保证标签表里有这个名字。颜色只在新建时定，之后靠 [recolorTag] 改。
  Tag ensureTag(String name, {int color = 0xFF78716C}) {
    final existing = library.tagByName(name);
    if (existing != null) return existing;
    final t = Tag(name: name, color: color);
    library.tags.add(t);
    return t;
  }

  /// 给标签换色。**改的是标签本身**，所以全库同名标签一起变色 ——
  /// 「重点」在每本书上都是同一个颜色，这是标签该有的样子。
  bool recolorTag(String name, int color) {
    final t = library.tagByName(name);
    if (t == null) return false;
    t.color = color;
    return true;
  }

  /// 改标签名。批量改写所有笔记本身上的引用，并把标签表里的记录换过去。
  /// 新名字已经存在时**合并**（把引用并到那一个标签上），不报错 ——
  /// 用户把两个标签改成同一个名字，意思就是他想合并。
  int renameTag(String oldName, String newName) {
    final name = newName.trim();
    if (name.isEmpty || name == oldName) return 0;
    final existing = library.tagByName(oldName);
    if (existing == null) return 0;

    if (library.tagByName(name) == null) {
      existing.name = name;
    } else {
      library.tags.remove(existing);
    }
    int touched = 0;
    for (final nb in library.notebooks) {
      final i = nb.tags.indexOf(oldName);
      if (i < 0) continue;
      nb.tags.removeAt(i);
      if (!nb.tags.contains(name)) nb.tags.add(name);
      touched++;
    }
    return touched;
  }

  /// 删掉一个标签：标签表里去掉，所有笔记本身上也去掉。
  int deleteTag(String name) {
    library.tags.removeWhere((t) => t.name == name);
    int touched = 0;
    for (final nb in library.notebooks) {
      if (nb.tags.remove(name)) touched++;
    }
    return touched;
  }

  // ── 文件夹（笔记本的索引）──────────────────────────────────────────────

  /// 新建文件夹。[BookFolder.order] 排在现有之后。
  BookFolder addFolder(String name, {String icon = 'folder', int color = 0xFFD97706}) {
    double max = 0;
    for (final f in library.folders) {
      if (f.order > max) max = f.order;
    }
    final f = BookFolder(id: ids.next('fd'), name: name, icon: icon, color: color, order: max + 1);
    library.folders.add(f);
    return f;
  }

  /// 删除文件夹。**这是最容易被写错的一个操作**：删文件夹绝不动笔记本，
  /// 更不动书，只把笔记本身上那条引用抹掉。
  ///
  /// 子文件夹**提升到根层**（`parentId = null`），不跟着一起消失：这个软件的
  /// 第一原则是「笔记不能丢」，删一个父文件夹就把整棵子树连笔记本一起从文件夹
  /// 区抹掉，等于把「整理」变成不可逆的数据事故；提升到根层用户立刻看得见、
  /// 能重新归置，代价只是文件夹区多几项。
  ///
  /// **只提升直属一层**：子项升到根层后，它们的子仍然指向它们 —— 整棵子树跟着
  /// 上移一层，本来就不需要递归；递归反而会在环形数据（A→B→A）上绕圈。
  bool removeFolder(String folderId) {
    final f = library.folderById(folderId);
    if (f == null || f.system) return false; // 系统文件夹不给删
    // 先安置内容、再拆架子：认出子项用的是 folderId（不是 f），所以先提升还是
    // 先摘掉自己都不会漏，这里按读起来顺的顺序写。
    for (final child in library.folders) {
      if (child.parentId == folderId) child.parentId = null;
    }
    library.folders.remove(f);
    for (final nb in library.notebooks) {
      nb.folderIds.remove(folderId);
    }
    return true;
  }

  bool renameFolder(String folderId, String name) {
    final f = library.folderById(folderId);
    if (f == null || !f.editable || name.trim().isEmpty) return false;
    f.name = name.trim();
    return true;
  }

  bool setFolderIcon(String folderId, String icon) {
    final f = library.folderById(folderId);
    if (f == null || !f.editable) return false;
    f.icon = icon;
    return true;
  }

  bool setFolderColor(String folderId, int color) {
    final f = library.folderById(folderId);
    if (f == null || !f.editable) return false;
    f.color = color;
    return true;
  }

  bool toggleFolderPin(String folderId) {
    final f = library.folderById(folderId);
    if (f == null) return false;
    f.pinned = !f.pinned;
    return true;
  }

  /// 把文件夹挪到另一个文件夹底下（[parentId] 为 null = 移回根层）。
  ///
  /// 只改 parentId 一个字段，**不动 [BookFolder.order]**：位置由「同层里的
  /// order」决定，换层不该顺手把用户记下的位置抹掉。
  ///
  /// 拒绝四种情况：文件夹不存在、目标不存在、目标是系统文件夹（系统文件夹
  /// 不接子项）、自己移到自己或自己的子孙底下 —— 最后这条不是洁癖：那等于把
  /// 一段子树挂到它自己身上，从根层再也走不到，界面里整棵子树直接消失。
  ///
  /// 父级本来就等于 [parentId] 时也返回 false：什么都没改，不该让调用方以为
  /// 发生了移动（和 [setMembership] 对重复归入的处理一致）。
  bool setFolderParent(String folderId, String? parentId) {
    final f = library.folderById(folderId);
    if (f == null) return false;
    if (f.system) return false; // 系统文件夹固定在根层
    if (parentId != null) {
      final BookFolder? p = library.folderById(parentId);
      if (p == null || p.system) return false;
      if (parentId == folderId || library.isDescendantFolder(parentId, folderId)) {
        return false;
      }
    }
    if (f.parentId == parentId) return false;
    f.parentId = parentId;
    return true;
  }

  /// 把笔记本放进文件夹 / 从文件夹里拿出来。**文件夹是索引** ——
  /// 同一个笔记本可以同时归入多个，所以这是「加一条引用」而不是「移动」。
  bool setMembership(String notebookId, String folderId, bool inFolder) {
    final nb = library.notebookById(notebookId);
    if (nb == null) return false;
    if (inFolder) {
      if (library.folderById(folderId) == null || nb.folderIds.contains(folderId)) return false;
      nb.folderIds.add(folderId);
    } else {
      if (!nb.folderIds.remove(folderId)) return false;
    }
    return true;
  }

  // ── 排序 ────────────────────────────────────────────────────────────────

  /// 把文件夹挪到相邻位置。整份回写序号，不做两两交换 ——
  /// 置顶项会插到最前面，交换相邻两项会让序号不再单调，下次排序就乱了。
  bool moveFolder(String folderId, int delta) {
    final list = library.folders.toList()..sort((a, b) => a.order.compareTo(b.order));
    final i = list.indexWhere((f) => f.id == folderId);
    if (i < 0) return false;
    final j = i + delta;
    if (j < 0 || j >= list.length) return false;
    final f = list.removeAt(i);
    list.insert(j, f);
    for (int k = 0; k < list.length; k++) {
      list[k].order = (k + 1).toDouble();
    }
    return true;
  }

  // ── 摘录 / 大纲 ────────────────────────────────────────────────────────

  /// 核心操作：把选中的文字做成摘录，并自动挂进大纲树。
  ///
  /// [parentId] 为空时挂到根节点（界面上的「当前焦点节点」由调用方传入）。
  ///
  /// 摘录挂在**书库**上（[Markup] 的家是 [Library.markups]），[bookId] 说明它
  /// 讲的是哪一本书：同一本书在「政治学」和「西方哲學」里看到的是**同一批**
  /// 摘录 —— 一处改了，两个笔记本都跟着变。
  ///
  /// 这是本仓库的一次口径修订：原先「一切账目在笔记本」（design/
  /// DECISIONS-viewport-v3.md），用户明确要求改成「一本书的笔记跟着这本书走，
  /// 这本书在很多笔记本里，笔记在各个笔记本里都保持相同」。
  ///
  /// 所以这里只往全库表里加一条，不往笔记本里塞：笔记本只是「从哪个角度看这批
  /// 摘录」的窗口（见 [Library.markupsOf]）。新摘录一律是书级的
  /// （[Markup.notebookId] 留空），凡是含这本书的笔记本都看得见它。
  ({Markup markup, OutlineNode node}) addTextExcerpt({
    required String notebookId,
    required String bookId,
    required int page,
    required String text,
    required List<Rect4> rects,
    MarkupKind kind = MarkupKind.highlight,
    String color = '#FBE9A8',
    int? start,
    int? length,
    String? comment,
    List<String> blocks = const <String>[],
    String? parentId,
    String? title,
  }) {
    final nb = _notebook(notebookId);
    final markup = Markup(
      id: ids.next('mk'),
      bookId: bookId,
      page: page,
      kind: kind,
      text: text,
      rects: List<Rect4>.of(rects),
      color: color,
      start: start,
      length: length,
      comment: comment,
    );
    // 建卡片时可以顺手带几段子块（例如把选中文字和自己的批注一起存）。
    for (final t in blocks) {
      if (t.trim().isEmpty) continue;
      markup.blocks.add(MarkupBlock(id: ids.next('bl'), text: t, order: markup.blocks.length + 1.0));
    }
    library.markups.add(markup);

    final node = OutlineNode(
      id: ids.next('nd'),
      parentId: parentId,
      order: _nextOrder(nb, parentId),
      title: (title ?? text).trim(),
      markupId: markup.id,
    );
    nb.outline.add(node);
    return (markup: markup, node: node);
  }

  /// 加一个纯标题节点（大纲里手动加的一级/二级标题）。
  OutlineNode addOutlineNode(String notebookId, {String title = '', String? parentId}) {
    final nb = _notebook(notebookId);
    final node = OutlineNode(
      id: ids.next('nd'),
      parentId: parentId,
      order: _nextOrder(nb, parentId),
      title: title,
    );
    nb.outline.add(node);
    return node;
  }

  /// 删除节点。默认**只拆掉这条枝桠，不动摘录**。
  ///
  /// 摘录的老家是书（[Markup.bookId]），大纲上的位置只是「引用位置」：同一个
  /// 笔记本里可以挂多处，别的笔记本也可能挂着它。删一处引用就把全库那一条抹掉，
  /// 等于替用户别的引用做了决定 —— 摘录要删就明着走 [removeMarkup]。
  /// [removeMarkupToo] 留给「这条摘录就是靠这个节点活着的」那种特例。
  bool removeOutlineNode(String notebookId, String nodeId, {bool removeMarkupToo = false}) {
    final nb = _notebook(notebookId);
    final node = nb.nodeById(nodeId);
    if (node == null) return false;
    // 先递归收掉子节点，避免留下孤儿
    for (final child in nb.childrenOf(nodeId)) {
      removeOutlineNode(notebookId, child.id, removeMarkupToo: removeMarkupToo);
    }
    if (removeMarkupToo && node.markupId != null) {
      _purgeMarkup(node.markupId!);
    }
    nb.outline.removeWhere((n) => n.id == nodeId);
    return true;
  }

  /// 删一条摘录。
  ///
  /// **删掉的是全库那一条**：摘录是书级的，同一本书在几个笔记本里看到的是同一
  /// 批，所以从哪个笔记本删都一样（这是「改一处三处都变」的另一半）。[notebookId]
  /// 只用来确认「这条摘录确实出现在这个笔记本里」—— 看不见的东西不该被删掉，
  /// 不在这个笔记本的视野里就返回 false。
  ///
  /// 「出现在这个笔记本里」有**两条路，缺一不可**：视野里看得见它
  /// （[Library.markupsOf]），或者本笔记本的大纲里挂着指向它的节点（[nodesOfMarkup]）。
  /// 第二条是本次修订补的：书被移出笔记本后，摘录的老家（书）还在书库、节点也还
  /// 挂在树上，唯独视野里看不见它了 —— 只认视野，用户就再也删不掉那个明明还在
  /// 眼前的节点，甲案的灰色外链会变成只进不出的死结。
  ///
  /// 连带清掉**所有笔记本**大纲里指向它的节点，不留悬空节点。本来就不存在
  /// 返回 false，重复调用不炸。
  bool removeMarkup(String notebookId, String markupId) {
    final nb = _notebook(notebookId);
    final visible = library.markupsOf(nb).any((m) => m.id == markupId);
    if (!visible && nodesOfMarkup(notebookId, markupId).isEmpty) return false;
    return _purgeMarkup(markupId);
  }

  /// 从全库摘录表里摘掉一条，并清掉**所有**笔记本里指向它的节点。
  ///
  /// 单独抽出来是因为有两条入口：用户直接删摘录（[removeMarkup]），和删掉挂着
  /// 它的大纲节点（[removeOutlineNode]）。走哪条入口都得清干净 —— 三个笔记本
  /// 可能都挂了指向它的节点，只清当前这个会留下悬空节点，界面上点进去就是一个
  /// 不存在的摘录。
  bool _purgeMarkup(String markupId) {
    final int before = library.markups.length;
    library.markups.removeWhere((m) => m.id == markupId);
    for (final nb in library.notebooks) {
      final orphan =
          nb.outline.where((n) => n.markupId == markupId).map((n) => n.id).toList();
      for (final id in orphan) {
        removeOutlineNode(nb.id, id, removeMarkupToo: false);
      }
    }
    return library.markups.length != before;
  }

  // ── 删除前的影响预览（只读，一律不改库）────────────────────────────────
  //
  // 三种删法（删书 / 删笔记本 / 删节点）都要求「先说清会波及什么，再让用户按确认」。
  // 界面照抄的文案就取自这里：**原生**（老家就在这个笔记本里 —— 含书已失落、
  // 但 id 仍留在 bookIds 的那批，见 _isHomeNote）与**引用**（老家不在这里，只是在
  // 树上挂了一处枝桠，拆掉不等于丢笔记）。后者才是要拦人的那一类 —— 用户以为删的
  // 是自己写的字，实际动到的是另一本书、另一个笔记本里的东西。
  //
  // 三个入口必须**纯查询**：只读库，不建列表、不刷新时间戳、不动任何对象 ——
  // 「先动了再问用户要不要动」的预览比没有预览更坏，因为它连可撤销性都赔进去了。
  // 这条承诺由测试用整库 JSON 快照钉住（预览前后逐字相同）。
  //
  // 一律现算、不落字段（口径）：预览讲的是「此刻的真实形状」，落库的索引会比真实
  // 形状晚一步，而晚一步的预览会让用户在弹窗里看错数字，然后按确认。

  /// 删一本书（[removeBook] 软删除）会波及什么。
  ///
  /// 软删除不删行、不删笔记、不动 [Notebook.bookIds]，所以这里报的「影响」是：
  /// 有多少条摘录会变成 [NoteState.lostBook]（连路上没挂节点的也算，它们同样会
  /// 变灰）、树上有多少个节点会失去可跳转、涉及哪些笔记本。**一条笔记都不会被删。**
  ///
  /// 清单收的是「会变成失落笔记的**节点**」，计数里节点与摘录分开报：同一本书的
  /// 摘录可能在多个笔记本里各挂一处，用户问的是「多少条笔记没了」而不是
  /// 「多少个枝桠灰了」，两个数字都得给。
  DeletionPreview previewRemoveBook(String bookId) {
    final Book? book = library.bookById(bookId);
    if (book == null) {
      return DeletionPreview(
        exists: false,
        summary: '书库里没有这本书，删不掉。',
        counts: <String, int>{},
        sample: <DeletionImpactItem>[],
        total: 0,
      );
    }
    final Set<String> owned = library.markups
        .where((Markup m) => m.bookId == bookId)
        .map((Markup m) => m.id)
        .toSet();
    final List<DeletionImpactItem> items = <DeletionImpactItem>[];
    final Set<String> affectedNotebooks = <String>{};
    final Set<String> mounted = <String>{};
    int nodes = 0;
    for (final Notebook nb in library.notebooks) {
      var touched = false;
      for (final OutlineNode n in nb.outline) {
        final String? id = n.markupId;
        if (id == null || !owned.contains(id)) continue;
        nodes++;
        mounted.add(id);
        touched = true;
        if (items.length < kPreviewSampleLimit) {
          items.add(_impactOf(nb, n, '删掉这本书后，这个节点是失落笔记：变灰、不可跳转、显示原书名'));
        }
      }
      if (touched) affectedNotebooks.add(nb.id);
    }
    return DeletionPreview(
      exists: true,
      summary: '软删除：这本书的行与书名留着，' +
          owned.length.toString() +
          ' 条摘录一条都不删，只是变灰不可跳转；' +
          nodes.toString() +
          ' 个树上的节点落在 ' +
          affectedNotebooks.length.toString() +
          ' 个笔记本里。重新导入原文件即可整本复活。',
      counts: <String, int>{
        'notesBecomeLost': owned.length,
        'notesMounted': mounted.length,
        'nodesAffected': nodes,
        'notebooksAffected': affectedNotebooks.length,
        'notesDeleted': 0,
        'booksDeleted': 0,
      },
      sample: items,
      total: nodes,
    );
  }

  /// 删一个笔记本（[removeNotebook]）会波及什么。
  ///
  /// 口径是「删除笔记本**不带走任何笔记**」（见 [removeNotebook] 的注释）：书级
  /// 摘录跟着书走、书留在书库，笔记本级摘录也只是**成无主**（留在库里、不再有
  /// 窗口看得见它）。所以这里最值得警告的一格是 [DeletionPreview.counts] 里的
  /// unreachableNotes —— 那批真的会「从用户眼前消失但仍躺在库里」的笔记，
  /// 数量报出来，界面才有资格问一句「确定」。
  ///
  /// 清单同时给出「别的笔记本里还挂着同一批摘录的节点数」：它证明这次删除没有
  /// 动到别人的树，用户不会在另一个笔记本里发现东西少了。
  ///
  /// 计数口径（三个数字别混）：
  ///   * 树上挂着的摘录**按条算**（同一条在同一个笔记本里挂两处只算一条，清单列它
  ///     第一次出现的位置），节点数另看 treeNodes —— 「几条笔记」和「几个枝桠」是
  ///     两个不同的数字；
  ///   * orphanNotes：笔记本级笔记里**没有树节点代表**的那几条（本来就不展示）；
  ///   * unreachableNotes：笔记本级笔记**总数** —— 删掉这本之后它们全都不再有窗口
  ///     看得见，界面最该警告的是这个数（含前一条）。
  DeletionPreview previewRemoveNotebook(String notebookId) {
    final Notebook? nb = library.notebookById(notebookId);
    if (nb == null) {
      return DeletionPreview(
        exists: false,
        summary: '库里没有这个笔记本，删不掉。',
        counts: <String, int>{},
        sample: <DeletionImpactItem>[],
        total: 0,
      );
    }
    final Map<String, OutlineNode> firstNode = <String, OutlineNode>{};
    for (final OutlineNode n in nb.outline) {
      final String? id = n.markupId;
      if (id != null) firstNode.putIfAbsent(id, () => n);
    }
    final int nativeNotes =
        firstNode.keys.where((String id) => _isHomeNote(nb, id)).length;
    final int referenceNotes =
        firstNode.keys.where((String id) => _isReferenceOnly(nb, id)).length;
    // 「笔记本级」= 只属于这个笔记本、不看任何书的那些（草稿纸 / 无书笔记）。
    // 删掉这本之后**它们全都不再有窗口看得见**（notebookId 指着一个不存在的笔记本），
    // 所以警示数字用全部笔记本级的条数，而不是只数「树上没挂节点」的那批 —— 后者
    // 是另一种情况：连树都没代表过它，本来就不展示。
    final List<Markup> notebookLevel =
        library.markups.where((Markup m) => m.notebookId == notebookId).toList();
    final List<Markup> orphan = notebookLevel
        .where((Markup m) => !firstNode.containsKey(m.id))
        .toList();
    final Set<String> kept = <String>{
      ...firstNode.keys,
      ...orphan.map((Markup m) => m.id),
    };
    int otherNodes = 0;
    for (final Notebook other in library.notebooks) {
      if (other.id == notebookId) continue;
      for (final OutlineNode n in other.outline) {
        final String? id = n.markupId;
        if (id != null && firstNode.containsKey(id)) otherNodes++;
      }
    }
    final List<DeletionImpactItem> items = <DeletionImpactItem>[];
    for (final MapEntry<String, OutlineNode> e in firstNode.entries) {
      if (items.length >= kPreviewSampleLimit) break;
      items.add(_impactOf(
        nb,
        e.value,
        _isHomeNote(nb, e.key)
            ? '本笔记本原生内容：删掉这本就少一个窗口（摘录的家是书，仍在库里）'
            : '本体在外部：这里只是引用，删掉这本连引用一起走，别处那条仍在',
      ));
    }
    for (final Markup m in orphan) {
      if (items.length >= kPreviewSampleLimit) break;
      items.add(DeletionImpactItem(
        notebookId: nb.id,
        notebookName: nb.name,
        nodeId: '',
        path: <String>[],
        markupId: m.id,
        noteText: m.text,
        bookLabel: library.bookOfMarkup(m)?.title,
        original: true,
        reason: '无主笔记：删掉这本之后没有任何笔记本看得见它（仍留在库里，一条都不删）',
      ));
    }
    return DeletionPreview(
      exists: true,
      summary: '删除笔记本不带走任何一条笔记：' +
          firstNode.length.toString() +
          ' 条树上的摘录留在库里（仍然跟着书走），另有 ' +
          notebookLevel.length.toString() +
          ' 条笔记本级笔记成无主（不再有窗口看得见，其中 ' +
          orphan.length.toString() +
          ' 条本来就没挂在树上）。书一本都不动，别的笔记本里 ' +
          otherNodes.toString() +
          ' 处引用原样保留。',
      counts: <String, int>{
        'treeNodes': nb.outline.length,
        'mountedNotes': firstNode.length,
        'nativeNotes': nativeNotes,
        'referenceNotes': referenceNotes,
        'orphanNotes': orphan.length,
        'unreachableNotes': notebookLevel.length,
        'notesKeptInLibrary': kept.length,
        'otherNotebookNodes': otherNodes,
        'notesDeleted': 0,
      },
      sample: items,
      total: firstNode.length + orphan.length,
    );
  }

  /// 删一个节点（[removeOutlineNode]）在**两条路**下各会波及什么。
  ///
  ///   * [NodeRemovalPreview.branch] —— 默认路：只拆枝桠（连子树），摘录一条不删。
  ///     这正是「删引用：本体还在别处」那一半。
  ///   * [NodeRemovalPreview.purge] —— removeMarkupToo: true：连摘录一起删，
  ///     而且是**全库那条**（[removeOutlineNode] 走 [_purgeMarkup]）。这就是界面要
  ///     二次确认的那一半：用户在某个笔记本里按「连笔记一起删」，被删掉的可能是
  ///     另一个笔记本里的原生内容 —— [DeletionPreview.counts] 里的
  ///     referenceNotesPurged 就是「肉身在别处、却会被这次操作删掉」的条数。
  NodeRemovalPreview previewRemoveOutlineNode(String notebookId, String nodeId) {
    final Notebook? nb = library.notebookById(notebookId);
    final OutlineNode? node = nb?.nodeById(nodeId);
    if (nb == null || node == null) {
      return NodeRemovalPreview(
        notebookId: notebookId,
        nodeId: nodeId,
        branch: DeletionPreview(
          exists: false,
          summary: '这个节点已经不在树上了，两条路都无事可做。',
          counts: <String, int>{},
          sample: <DeletionImpactItem>[],
          total: 0,
        ),
        purge: DeletionPreview(
          exists: false,
          summary: '这个节点已经不在树上了，两条路都无事可做。',
          counts: <String, int>{},
          sample: <DeletionImpactItem>[],
          total: 0,
        ),
      );
    }
    final List<OutlineNode> branch = _subtreeOf(nb, nodeId);
    final List<Markup> selfNotes = <Markup>[];
    final Set<String> seen = <String>{};
    for (final OutlineNode n in branch) {
      final String? id = n.markupId;
      if (id == null || !seen.add(id)) continue;
      final Markup? m = library.markupById(id);
      if (m != null) selfNotes.add(m);
    }
    final Set<String> selfIds = selfNotes.map((Markup m) => m.id).toSet();

    // 路一：只拆枝桠。摘录一条不删，所以只有「别处还剩几处引用」值得报。
    int otherRefs = 0;
    final int branchRefNodes = branch.where((OutlineNode n) => n.markupId != null).length;
    for (final Notebook any in library.notebooks) {
      for (final OutlineNode n in any.outline) {
        final String? id = n.markupId;
        if (id == null || !selfIds.contains(id)) continue;
        final bool inBranch = any.id == nb.id && branch.any((OutlineNode b) => b.id == n.id);
        if (!inBranch) otherRefs++;
      }
    }
    final List<DeletionImpactItem> branchSample = <DeletionImpactItem>[];
    for (final OutlineNode n in branch) {
      if (branchSample.length >= kPreviewSampleLimit) break;
      final String? id = n.markupId;
      if (id == null) continue;
      branchSample.add(_impactOf(nb, n, '只拆掉这一处枝桠：摘录本体留在库里，别处仍引用得到'));
    }

    // 路二：连笔记一起删。_purgeMarkup 清的是全库那条摘录，以及**所有**笔记本里
    // 指向它的节点 —— 所以这里要把「别处会跟着消失的节点」一起算出来。
    int purgeNodes = 0;
    int purgeElsewhere = 0;
    for (final Notebook any in library.notebooks) {
      for (final OutlineNode n in any.outline) {
        final String? id = n.markupId;
        if (id == null || !selfIds.contains(id)) continue;
        purgeNodes++;
        if (any.id != nb.id) purgeElsewhere++;
      }
    }
    final int nativePurged = selfNotes.where((Markup m) => _isHomeNote(nb, m.id)).length;
    final int foreignPurged = selfNotes.where((Markup m) => _isReferenceOnly(nb, m.id)).length;
    final List<DeletionImpactItem> purgeSample = <DeletionImpactItem>[];
    for (final OutlineNode n in branch) {
      if (purgeSample.length >= kPreviewSampleLimit) break;
      final String? id = n.markupId;
      if (id == null) continue;
      purgeSample.add(_impactOf(nb, n, '连笔记一起删：这条摘录会从**全库**消失，别处的引用节点也跟着清掉'));
    }

    return NodeRemovalPreview(
      notebookId: notebookId,
      nodeId: nodeId,
      branch: DeletionPreview(
        exists: true,
        summary: '只拆枝桠（默认）：' +
            branch.length.toString() +
            ' 个节点连同子树从这棵树上消失，' +
            selfIds.length.toString() +
            ' 条摘录一条都不删 —— 别处还有 ' +
            otherRefs.toString() +
            ' 处引用照常打得开。',
        counts: <String, int>{
          'branchNodes': branch.length,
          'branchRefNodes': branchRefNodes,
          'branchNotes': selfNotes.length,
          'nativeNotes': nativePurged,
          'referenceNotes': foreignPurged,
          'otherRefNodes': otherRefs,
          'notesKeptInLibrary': selfNotes.length,
          'notesDeleted': 0,
        },
        sample: branchSample,
        total: branch.length,
      ),
      purge: DeletionPreview(
        exists: true,
        summary: '连笔记一起删：' +
            selfNotes.length.toString() +
            ' 条摘录会从全库消失，其中 ' +
            foreignPurged.toString() +
            ' 条的肉身本来在别处（别的笔记本/失落书）；全库一共 ' +
            purgeNodes.toString() +
            ' 个节点跟着清掉（本笔记本之外还有 ' +
            purgeElsewhere.toString() +
            ' 个）。',
        counts: <String, int>{
          'purgedNotes': selfNotes.length,
          'nativeNotesPurged': nativePurged,
          'referenceNotesPurged': foreignPurged,
          'purgedNodesTotal': purgeNodes,
          'otherNotebookNodesPurged': purgeElsewhere,
          'branchNodes': branch.length,
        },
        sample: purgeSample,
        total: selfNotes.length,
      ),
    );
  }

  // ── 搬书：只读预演 + 把一棵子树带进另一个笔记本 ─────────────────────────
  //
  // 这一节把「树形」与「笔记本体」分开，各自有各自的原语，谁也不覆盖谁：
  //
  //   * 树形是**每个笔记本私有**的 —— [carrySubtreeToNotebook] 复制一份过去，源一个
  //     节点都不少。复制是**一层有界**的操作：数据模型里只有一种引用形状
  //     「树节点 → 摘录」（[OutlineNode.markupId]），**摘录之间没有互相引用**
  //     （[BookLink] 是书内页与页之间的超链接，不是笔记互引）→ 没有可递归的东西，
  //     「循环检索 / 子节点爆炸 / 带上自己」在数据结构上不可能发生。
  //   * 笔记本体是**书级**的 —— 同一本书在含它的每个笔记本里看到的是同一批摘录
  //     （[Library.markupsOf]）。多窗口共享正文是本来就成立的，**不需要任何同步机制**：
  //     改一处几处都变，因为它本来就是同一条。
  //
  // 于是「搬走」与「带一份」不是二选一，而是两个可以只用一件、也可以叠加的原语。
  // [previewMoveBookToNotebook] 把两者的后果都算给用户看，但不替他选。

  /// 把一本书从 [fromNotebookId] 挪到 [toNotebookId] 的**只读**预演。
  ///
  /// 为什么不是「甲案 / 乙案 选一个」：[BookMovePreview.detach]（搬走，只动书单）与
  /// [BookMovePreview.carry]（带一份，把这本书也加进目标）**互不排斥、都不丢东西** ——
  /// 前者让源笔记本的枝桠变灰但树形逐字不变，后者让目标多一个窗口而源一个节点不少。
  /// 所以这里只算后果，不推荐、不表态；界面照 [BookMovePreview.summary] 直接问用户。
  ///
  /// [BookMovePreview.detach] 的数字全部**现算**，不做「模拟执行」（模拟执行会顺手改库，
  /// 那就不是预览了）：
  ///   * 树形逐字不变 —— [removeBookFromNotebook] 只动 [Notebook.bookIds]，
  ///     [Notebook.outline] 与它无关；
  ///   * 几个节点变灰 —— 按 [Library.noteStateOf] 的口径现判（书级摘录挂在这个笔记本的
  ///     树上、而书要从书单里拿掉 → [NoteState.externalRef]），不落字段，
  ///     也就不存在「字段比真实形状晚一步」；
  ///   * 少看见几条 —— 只动书单、不动树，所以恰好等于「这本书的全库摘录数」
  ///     （书不在书单里之后，[Library.markupsOf] 一条也不给）。
  ///
  /// [BookMovePreview.carry] 算的是目标**新**看见几条（`newlyVisibleNotes`，已扣掉它本来
  /// 就看得见的 `alreadyVisibleNotes`）与树上有几处落位。落位恒为 0 是这条口径的关键：
  /// **书进本子 ≠ 树上有节点**（[Library.referrersOf] 的整段注释讲的就是「可见 ≠ 被挂」）。
  ///
  /// 失落书单独说明：它留在 [Notebook.bookIds] 里（见 [removeBook] 的注释），但
  /// [addBookToNotebook] 拒绝把它加进书单，搬走也不会让它的节点从 [NoteState.lostBook]
  /// 变成 [NoteState.externalRef] —— 两边都得报出来，否则用户看到「加了 0 条」「灰了 0 个」
  /// 却以为操作失败了。
  ///
  /// 纯查询的承诺由测试用整库 JSON 快照钉住（同三个删除预览：调用前后逐字相同）。
  BookMovePreview previewMoveBookToNotebook(
    String bookId,
    String fromNotebookId,
    String toNotebookId,
  ) {
    final Book? book = library.bookById(bookId);
    final Notebook? from = library.notebookById(fromNotebookId);
    final Notebook? to = library.notebookById(toNotebookId);
    final String fromName = from?.name ?? fromNotebookId;
    final String toName = to?.name ?? toNotebookId;
    final bool bookLost = book != null && book.isLost;
    final bool fromHasBook = from != null && _effectiveBooks(from).contains(bookId);
    final bool toHasBook = to != null && _effectiveBooks(to).contains(bookId);
    final List<Markup> notes = _bookNotes(bookId);
    final Set<String> noteIds = notes.map((Markup m) => m.id).toSet();

    // 源笔记本的树上挂着这本书的节点 —— 搬走后它们全部变成外链灰节点。
    // 三个条件缺一不可：挂了摘录 / 摘录的老家是这本书 / 这本书此刻真的在书单里
    // （本来就灰着的节点不算「搬走后变灰」，把它们算进来会把数字虚报大一截）。
    // 失落书另行排除：它的节点是 [NoteState.lostBook]，搬走不会改变这一点。
    int nodesBecomeGrey = 0;
    final List<DeletionImpactItem> detachSample = <DeletionImpactItem>[];
    if (from != null) {
      for (final OutlineNode n in from.outline) {
        final String? id = n.markupId;
        if (id == null) continue;
        final Markup? m = library.markupById(id);
        if (m == null || m.bookId != bookId) continue;
        if (!from.bookIds.contains(bookId)) continue;
        if (bookLost) continue;
        nodesBecomeGrey++;
        if (detachSample.length < kPreviewSampleLimit) {
          detachSample.add(_impactOf(from, n,
              '搬走后这个节点是外链：灰显、不可跳转，「把这本书加回来」即可复原'));
        }
      }
    }

    // 目标本来看得见哪些 —— 用 id 集合逐条比，不拿「加减法」估：同一本书的摘录在
    // 多个笔记本里看到的是同一批，加进书单之后正好等于目标目前看不见的那些。
    final Set<String> visibleInTo = <String>{};
    if (to != null) {
      for (final Markup m in library.markupsOf(to)) {
        visibleInTo.add(m.id);
      }
    }
    int alreadyVisible = 0;
    int newlyVisible = 0;
    for (final Markup m in notes) {
      if (visibleInTo.contains(m.id)) {
        alreadyVisible++;
      } else {
        newlyVisible++;
      }
    }

    // 目标树上「有没有它们的位置」—— 应为 0，这正是「可见 ≠ 被挂」。
    int mountedInTo = 0;
    final List<DeletionImpactItem> carrySample = <DeletionImpactItem>[];
    if (to != null) {
      for (final OutlineNode n in to.outline) {
        final String? id = n.markupId;
        if (id == null || !noteIds.contains(id)) continue;
        mountedInTo++;
        if (carrySample.length < kPreviewSampleLimit) {
          carrySample.add(_impactOf(to, n,
              '树上有它的位置：带一份不落位，这一处是用户以前自己搭的'));
        }
      }
    }

    // 别处还被引用着几处、涉及几个笔记本 —— 只有搬走需要这个数：一条摘录可以挂多处
    // （跨书嫁接是常态），那些枝桠本身就是「搬走也不丢」的证据。
    int elsewhereRefs = 0;
    final Set<String> elsewhereNotebooks = <String>{};
    for (final Markup m in notes) {
      for (final MarkupRef r in library.referrersOf(m.id)) {
        if (r.notebookId == fromNotebookId || r.notebookId == toNotebookId) continue;
        elsewhereRefs++;
        elsewhereNotebooks.add(r.notebookId);
      }
    }

    // 其它笔记本（W3…）的规模：两个原语都不动它们。这两个数字是给界面看的见证，
    // 「逐字不变」由测试的快照深比较钉住（同 outline_feasibility_test.dart 的写法）。
    int otherNodes = 0;
    int otherNotes = 0;
    for (final Notebook o in library.notebooks) {
      if (o.id == fromNotebookId || o.id == toNotebookId) continue;
      otherNodes += o.outline.length;
      otherNotes += library.noteCountOf(o);
    }

    // 搬走唯一的附带效果：目标书是主力书时，[removeBookFromNotebook] 会把 primaryBookId
    // 清空 —— 封面与进度要另选一本。不说出来，用户会在下一个屏幕上遇到它。
    final int fewerVisible = fromHasBook ? notes.length : 0;
    final bool clearsPrimary = from != null && from.primaryBookId == bookId;
    final int leftBooks = from == null
        ? 0
        : (from.bookIds.contains(bookId) ? from.bookIds.length - 1 : from.bookIds.length);
    final String title = book?.title ?? bookId;

    // 逐句拼给界面：缺席的书单必须点名，不许沉默 —— 否则用户会看到一堆「带过来了、
    // 但点开是空的」的节点，而不知道只要再按一次「把这本书加进来」。
    final String toMissingNote = toHasBook
        ? ''
        : '（这本书还不在《' + toName + '》的书单里：带一份要连「把书加进来」一起做，否则节点在、内容看不见。）';
    final String lostNote = bookLost
        ? '这本书已失落：两个原语都不动它 —— 加不进书单，树上的节点也仍是失落笔记（不是外链）。'
        : '';
    final String primaryNote = clearsPrimary
        ? '另：《' + fromName + '》的主力书是它，搬走后封面与进度要另选一本（剩 ' + leftBooks.toString() + ' 本）。'
        : '';

    return BookMovePreview(
      bookId: bookId,
      bookTitle: book?.title,
      fromNotebookId: fromNotebookId,
      fromNotebookName: fromName,
      toNotebookId: toNotebookId,
      toNotebookName: toName,
      summary: book == null
          ? '书库里没有这本书，两个原语都无事可做。'
          : '《' + title + '》：' + fromName + ' → ' + toName +
              '。两个原语各自都不丢东西，可以只用一件，也可以叠着用 —— ' +
              '① 带一份：只把书加进《' + toName + '》的书单，它立刻多看见 ' +
              newlyVisible.toString() + ' 条摘录；树上新增 0 个节点（书进本子 ≠ 树上有位置，位置要自己搭），《' +
              fromName + '》一个节点都不少。' +
              '② 搬走：把书从《' + fromName + '》的书单里拿掉，《' + fromName + '》少看见 ' +
              fewerVisible.toString() + ' 条、' + nodesBecomeGrey.toString() +
              ' 个节点变灰成外链，树形逐字不变，书还在书库、随时加回来。' +
              toMissingNote + lostNote + primaryNote,
      carry: DeletionPreview(
        exists: book != null && to != null,
        summary: to == null
            ? '库里没有《' + toName + '》这个笔记本，加不进去。'
            : '带一份：把《' + title + '》加进《' + toName + '》的书单，它会多看见 ' +
                newlyVisible.toString() + ' 条摘录（它本来就看得见的 ' +
                alreadyVisible.toString() + ' 条不变），树上落位 ' + mountedInTo.toString() +
                ' 处 —— 书进本子不等于树上有节点，位置要自己搭；《' + fromName +
                '》的树与可见笔记逐字不变。' + toMissingNote + lostNote,
        counts: <String, int>{
          'newlyVisibleNotes': newlyVisible,
          'alreadyVisibleNotes': alreadyVisible,
          'notesInBook': notes.length,
          'nodesMountedInTarget': mountedInTo,
          'nodesInTargetNotebook': to?.outline.length ?? 0,
          'nodesInSourceNotebook': from?.outline.length ?? 0,
          'otherNotebookNodes': otherNodes,
          'otherNotebookNotes': otherNotes,
          'booksDeleted': 0,
          'notesDeleted': 0,
        },
        sample: carrySample,
        total: newlyVisible,
      ),
      detach: DeletionPreview(
        exists: book != null && from != null,
        summary: from == null
            ? '库里没有《' + fromName + '》这个笔记本，搬不走。'
            : '搬走：只把《' + title + '》从《' + fromName + '》的书单里拿掉 —— 树形逐字不变，' +
                nodesBecomeGrey.toString() + ' 个节点变成灰色外链（不可跳转，「把这本书加回来」即可复原），《' +
                fromName + '》少看见 ' + fewerVisible.toString() + ' 条摘录。书本身还在书库（这不是删书），' +
                '这本书的摘录一共 ' + notes.length.toString() + ' 条，其中 ' + elsewhereRefs.toString() +
                ' 处还挂在别的地方（' + elsewhereNotebooks.length.toString() +
                ' 个笔记本）不受影响；别的笔记本也逐字不变。' + lostNote + primaryNote,
        counts: <String, int>{
          'nodesBecomeExternalRef': nodesBecomeGrey,
          'notesNoLongerVisible': fewerVisible,
          'notesInBook': notes.length,
          'treeNodesUnchanged': from?.outline.length ?? 0,
          'notesReferencedElsewhere': elsewhereRefs,
          'referringNotebooksElsewhere': elsewhereNotebooks.length,
          'removesPrimaryBook': clearsPrimary ? 1 : 0,
          'otherNotebookNodes': otherNodes,
          'otherNotebookNotes': otherNotes,
          'booksDeleted': 0,
          'notesDeleted': 0,
        },
        sample: detachSample,
        total: nodesBecomeGrey,
      ),
    );
  }

  /// 把 [fromNotebookId] 里 [nodeId] 的整棵子树（含自己）**复制**进 [toNotebookId]。
  ///
  /// 三件事各就各位：
  ///
  ///   * 节点**用新 id**：[OutlineNode] 的 id 是全局唯一键（[Library.allIds] 拿它建
  ///     计数器，重开文件也不能撞车），两个笔记本各有一份当然要各有一个 id。父指针只在
  ///     这份拷贝内部重新连 —— 拷贝与源树之间**没有指针关系**。
  ///   * [OutlineNode.markupId] **原样照抄**：摘录是书级的、全库只有一条，复制一份摘录
  ///     就成了两条（此后两边各改各的，谁也说不清哪条是真的）。这也正是「复制有界」的
  ///     来源：子树里每个节点最多指向一条**已经存在**的摘录，而摘录之间不互相引用，
  ///     所以复制没有可递归的东西 —— 新节点数严格等于源子树节点数。
  ///   * 只抄 [OutlineNode.title] / [OutlineNode.order] / [OutlineNode.collapsed] 这几个
  ///     结构字段。内部节点的 [OutlineNode.order] 整体照抄，不重算：重排会改掉用户自己
  ///     搭好的同级顺序；只有新根要一个不跟目标现有兄弟打架的序号。
  ///
  /// 新根的落点由 [parentId] 给：为空（或指着一个已经被删掉的节点）就落在目标笔记本的
  /// 根层末尾。找不到落点时**退回根层而不是抛异常** —— 界面拖放的落点常常是「刚选中过的
  /// 那个节点」，而它可能已经被删了，为这个让整次操作失败不值得。
  ///
  /// **不自动改目标的书单**：加书是归属问题（那是 [addBookToNotebook] 的事）。让一个
  /// 「复制子树」的动作顺手改归属，用户就再也说不清「我只是复制了一下，怎么这本书也在
  /// 这个本子里了」。缺的书只报不改 —— 见 [SubtreeCarry.booksNotInTarget]：那批摘录在
  /// 目标笔记本里**看不见**（[Library.markupsOf]），节点会在那儿空着，界面必须说出来。
  ///
  /// 守卫：两个笔记本都要存在（[_notebook] 找不到就抛 [StateError]，与其它入口同口径），
  /// 源节点必须存在，且**不能把一棵树复制进它自己**（同源同本 → 白复制一份，还会让
  /// 「刚才那下到底成没成」变得模糊）。
  ///
  /// 遍历走 [_subtreeOf]，它自带 visited：老文件里父子成环（手改过的）照样收敛，
  /// 不重复计数、也不会无限递归。
  SubtreeCarry carrySubtreeToNotebook(
    String fromNotebookId,
    String nodeId,
    String toNotebookId, {
    String? parentId,
  }) {
    final Notebook from = _notebook(fromNotebookId);
    final Notebook to = _notebook(toNotebookId);
    final OutlineNode? source = from.nodeById(nodeId);
    if (source == null) {
      throw StateError('大纲节点不存在：' + nodeId + '（笔记本 ' + fromNotebookId + '）');
    }
    if (from.id == to.id) {
      throw StateError('不能把子树复制进它自己：' + fromNotebookId);
    }
    final String? anchor =
        parentId != null && to.nodeById(parentId) != null ? parentId : null;

    // [_subtreeOf] 的顺序是「自己 → 每个孩子的整棵子树」，父节点必定排在它的孩子前面，
    // 所以这一趟循环里 idMap[cur.parentId] 一定已经就位。
    final List<OutlineNode> subtree = _subtreeOf(from, nodeId);
    final Map<String, String> idMap = <String, String>{};
    final List<OutlineNode> attached = <OutlineNode>[];
    final double rootOrder = _nextOrder(to, anchor);
    for (final OutlineNode cur in subtree) {
      final bool isRoot = cur.id == source.id;
      final String newId = ids.next('nd');
      // 坏数据（某个节点的父指针指着子树外面的东西）时映射取不到：退回落点所在的根层，
      // 而不是把一个不存在的 parentId 写进新树，让目标树上多出一个悬空节点。
      final String? newParent = isRoot ? anchor : (idMap[cur.parentId] ?? anchor);
      idMap[cur.id] = newId;
      final OutlineNode copy = OutlineNode(
        id: newId,
        parentId: newParent,
        order: isRoot ? rootOrder : cur.order,
        title: cur.title,
        markupId: cur.markupId,
        collapsed: cur.collapsed,
      );
      to.outline.add(copy);
      attached.add(copy);
    }

    // 这次没替用户做的第二步：哪些书还不在目标书单里（那些摘录在目标里看不见）。
    // 只报不改 —— 「不沉默」在这里的意思就是把这个清单带回去给界面。
    final List<String> missing = <String>[];
    for (final OutlineNode n in attached) {
      final String? id = n.markupId;
      if (id == null) continue;
      final Markup? m = library.markupById(id);
      final String? bookId = m?.bookId;
      if (bookId == null) continue;
      if (to.bookIds.contains(bookId)) continue;
      if (missing.contains(bookId)) continue;
      missing.add(bookId);
    }

    return SubtreeCarry(
      root: attached.first,
      nodeIdMap: idMap,
      booksNotInTarget: missing,
    );
  }
  // ── 子块（一条摘录下面挂的多段文字）──────────────────────────────────────

  /// 给摘录加一个子块。子块是用户自己的话 / 粘贴进来的 AI 对话等，
  /// **能被单独搜到**，但展示单位仍是整张卡片。
  MarkupBlock addBlock(
    String notebookId,
    String markupId, {
    String text = '',
    MarkupBlockKind kind = MarkupBlockKind.text,
    String? parentBlockId,
  }) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    final block = MarkupBlock(
      id: ids.next('bl'),
      kind: kind,
      text: text,
      order: _nextBlockOrder(markup, parentBlockId),
      parentBlockId: parentBlockId,
    );
    markup.blocks.add(block);
    markup.updatedAt = DateTime.now();
    return block;
  }

  /// 改子块文本。改完刷新父摘录的 updatedAt —— 索引排序看它，
  /// 不刷新的话「刚改过的卡片」会沉在结果列表底部。
  bool updateBlockText(String notebookId, String markupId, String blockId, String text) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    for (final b in markup.blocks) {
      if (b.id != blockId) continue;
      if (b.text == text) return false;
      b.text = text;
      b.updatedAt = DateTime.now();
      markup.updatedAt = b.updatedAt;
      return true;
    }
    return false;
  }

  /// 删子块。删到只剩父级原文也是一张合法卡片（只是没有子块）。
  bool removeBlock(String notebookId, String markupId, String blockId) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    final before = markup.blocks.length;
    markup.blocks.removeWhere((b) => b.id == blockId || b.parentBlockId == blockId);
    if (markup.blocks.length == before) return false;
    markup.updatedAt = DateTime.now();
    return true;
  }

  /// 子块重排：把 [blockId] 挪到 [order] 那个位置。
  bool moveBlock(String notebookId, String markupId, String blockId, double order) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    for (final b in markup.blocks) {
      if (b.id != blockId) continue;
      b.order = order;
      markup.updatedAt = DateTime.now();
      return true;
    }
    return false;
  }

  /// 整卡重排：按 [orderedIds] 的顺序，把命中的子块依次写成 order = 1.0, 2.0, 3.0 …
  ///
  /// 拖动排序松手时由界面调用 —— 一次把整张卡片里的同级子块重编号，
  /// 不做分数索引、不做大间隔整数、不做 LexoRank（见
  /// design/DECISIONS-blocks-v1.md 的 D4：松手即整卡重编）。
  ///
  /// 约定：
  ///   * 本函数**不校验层级**（不看 parentBlockId），只按 id 命中就写。调用方
  ///     负责只传同一层的 id；跨层的 id 也会被照写，排序结果由调用方负责。
  ///   * 不在该卡片里的 id 直接跳过，不算错误、不抛异常（列表可能来自过期的界面态）。
  ///   * 同一个 id 在 [orderedIds] 里重复出现时，只认第一次出现的位置。
  ///   * 命中项从 1.0 起连号：跳过的 id 与重复的 id 都不占号。
  ///   * 真的写动了至少一个 order 才刷 [Markup.updatedAt] 并返回 true；
  ///     一个都没匹配上、或所有命中项本来就在目标位置上，则不动数据、返回 false。
  bool reorderBlocks(String notebookId, String markupId, List<String> orderedIds) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    final seen = <String>{};
    var next = 1.0;
    var changed = false;
    for (final id in orderedIds) {
      if (!seen.add(id)) continue; // 重复 id 只认第一次
      for (final b in markup.blocks) {
        if (b.id != id) continue;
        if (b.order != next) {
          b.order = next;
          changed = true;
        }
        next += 1.0;
        break;
      }
    }
    if (!changed) return false;
    markup.updatedAt = DateTime.now();
    return true;
  }

  /// 写子块的段内样式（粗体 / 斜体）。
  ///
  /// 口径（与 [reorderBlocks] 同一套）：
  ///   * 越界的样式条目**丢弃**：start < 0、length <= 0、end 超过 text 长度，
  ///     或者一条样式都没有 —— 不抛异常，也**不去缩短别人的区间**（界面上的
  ///     选区可能来自上一版文本，随手改别人的区间比丢掉更坏）；
  ///   * 存进去之前按 start 排一遍，读取方拿到的顺序总是稳定的；
  ///   * 只写真的变过的（逐条比 start / length / styles），没变返回 false；
  ///   * 真变了就刷子块与父摘录的 updatedAt —— 索引排序看父摘录的；
  ///   * 未知 blockId 抛 StateError（与 [_markup] 对未知摘录一致）。
  ///
  /// **绝不改 block.text 一个字**：样式只影响呈现，文本锚点是命根子。
  bool setBlockRuns(
    String notebookId,
    String markupId,
    String blockId,
    List<InlineRun> runs,
  ) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    for (final b in markup.blocks) {
      if (b.id != blockId) continue;
      final List<InlineRun> clean = _sanitizeRuns(runs, b.text.length);
      if (_sameRuns(b.runs, clean)) return false;
      b.runs
        ..clear()
        ..addAll(clean);
      b.updatedAt = DateTime.now();
      markup.updatedAt = b.updatedAt;
      return true;
    }
    throw StateError('子块不存在：$blockId（摘录 $markupId）');
  }

  /// 改子块的段落类型（正文 / 小标题 / 引用 / 列表项 …）。
  ///
  /// 与 [setBlockRuns] 同一套口径：只写真的变过的、真变了刷 updatedAt、
  /// 未知 blockId 抛 StateError。kind 只影响呈现，不改 text 一个字。
  bool setBlockKind(
    String notebookId,
    String markupId,
    String blockId,
    MarkupBlockKind kind,
  ) {
    final nb = _notebook(notebookId);
    final markup = _markup(nb, markupId);
    for (final b in markup.blocks) {
      if (b.id != blockId) continue;
      if (b.kind == kind) return false;
      b.kind = kind;
      b.updatedAt = DateTime.now();
      markup.updatedAt = b.updatedAt;
      return true;
    }
    throw StateError('子块不存在：$blockId（摘录 $markupId）');
  }

  /// 丢掉越界与「既没样式也没链接」的条目，并按 start 排成稳定顺序。
  ///
  /// href 只做归一（trim 后空串 = 没有链接），**绝不因为 href 空就丢掉整条** ——
  /// 样式与链接是两件独立的事，丢样式比留一个空链接更伤。
  static List<InlineRun> _sanitizeRuns(List<InlineRun> runs, int textLength) {
    final List<InlineRun> out = <InlineRun>[];
    for (final r in runs) {
      if (r.start < 0 || r.length <= 0 || r.end > textLength) continue;
      final String? href = cleanHref(r.href);
      if (r.styles.isEmpty && href == null) continue;
      out.add(InlineRun(
        start: r.start,
        length: r.length,
        styles: <InlineStyle>{...r.styles},
        href: href,
      ));
    }
    out.sort(_byStart);
    return out;
  }

  /// 两份 runs 的内容是否相同。顺序无关：各排一份副本再逐条比。
  static bool _sameRuns(List<InlineRun> a, List<InlineRun> b) {
    if (a.length != b.length) return false;
    final List<InlineRun> x = <InlineRun>[...a]..sort(_byStart);
    final List<InlineRun> y = <InlineRun>[...b]..sort(_byStart);
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  static int _byStart(InlineRun a, InlineRun b) =>
      a.start == b.start ? a.end.compareTo(b.end) : a.start.compareTo(b.start);

  /// 在这个笔记本的视野里找一条摘录。
  ///
  /// 找的是「这个笔记本看得见的那批」（[Library.markupsOf]），而不是笔记本
  /// 自己身上的一份副本 —— 摘录的家在全库表里，笔记本身上那份早就不再维护。
  /// 找不到仍抛 [StateError]：调用方传了一个这个笔记本看不见的 id 属于编程
  /// 错误，静默返回 null 只会把错误推到更远的地方。
  Markup _markup(Notebook nb, String markupId) {
    for (final m in library.markupsOf(nb)) {
      if (m.id == markupId) return m;
    }
    throw StateError('摘录不存在：$markupId（笔记本 ${nb.id}）');
  }

  double _nextBlockOrder(Markup markup, String? parentBlockId) {
    double max = 0;
    for (final b in markup.blocks) {
      if (b.parentBlockId != parentBlockId) continue;
      if (b.order > max) max = b.order;
    }
    return max + 1;
  }

  /// 把摘录挂到另一个节点下面（拖拽整理时用）。
  bool moveNode(String notebookId, String nodeId, {String? newParentId, double? order}) {
    final nb = _notebook(notebookId);
    final node = nb.nodeById(nodeId);
    if (node == null) return false;
    if (newParentId != null && _isDescendant(nb, ancestorId: nodeId, candidateId: newParentId)) {
      return false; // 不能把节点拖进自己的子树里
    }
    node.parentId = newParentId;
    if (order != null) node.order = order;
    return true;
  }

  /// 本笔记本大纲里**所有**指向这条摘录的节点，按大纲顺序。
  ///
  /// 摘录是全库一条、大纲位置只是引用，所以「这条摘录挂在哪」是复数 ——
  /// 一条摘录挂两处（甲案里跨书嫁接的常态）时，[nodeOfMarkup] 只给得出第一个，
  /// 做不了删除/高亮/统计这类要收全的动作。
  List<OutlineNode> nodesOfMarkup(String notebookId, String markupId) {
    final nb = _notebook(notebookId);
    return nb.outline.where((n) => n.markupId == markupId).toList();
  }

  /// 兼容入口：[nodesOfMarkup] 的第一个，没挂返回 null。
  /// 只想知道「有没有挂、挂在哪」的老调用点不必为了多条引用各改一遍。
  OutlineNode? nodeOfMarkup(String notebookId, String markupId) {
    final nodes = nodesOfMarkup(notebookId, markupId);
    return nodes.isEmpty ? null : nodes.first;
  }

  /// 这个笔记本看得见的、出自某一本书的摘录，按页排好（右侧卡片列表用）。
  ///
  /// 书级摘录对所有含这本书的笔记本都成立，所以同一个 bookId 在哪个笔记本里
  /// 调，拿到的都是同一批（连顺序也一样）。
  List<Markup> markupsOfBook(String notebookId, String bookId) {
    final nb = _notebook(notebookId);
    return library.markupsOf(nb).where((m) => m.bookId == bookId).toList()
      ..sort((a, b) => a.page == b.page ? a.created.compareTo(b.created) : a.page.compareTo(b.page));
  }

  /// 大纲里挂着「这本书的摘录」的节点 —— **不论这本书现在还在不在这个笔记本里**。
  ///
  /// 这是 [removeBookFromNotebook] 那条静默断边的解药：书被移出后 [markupsOfBook]
  /// 立刻变空，但挂在上面的节点还在树上。没有这个入口，那些节点就成了「看得见、
  /// 却问不出是什么、也删不掉」的幽灵。[Library.isExternalRef] 判的就是它们。
  List<OutlineNode> nodesOfMarkupOfBook(String notebookId, String bookId) {
    final nb = _notebook(notebookId);
    final owned = library.markups.where((m) => m.bookId == bookId).map((m) => m.id).toSet();
    return nb.outline.where((n) => owned.contains(n.markupId)).toList();
  }

  // ── 超链接 ──────────────────────────────────────────────────────────────
  //
  // 链接和摘录一样是**书级**的：它讲的是「这本书的第 12 页和这本书的第 30 页
  // 有关系」，所以家在库上、跟着书走，含这本书的每个笔记本都看得见同一条。
  // 锚点里带 notebookId / elementId，是为了将来能指向「某个笔记本里的某个
  // 元素」（手写页、freespace 卡片那种没有页码的东西）。

  /// 建一条超链接。id 用 lk 前缀，与书/笔记本/摘录/子块/大纲节点同一套 id 池，
  /// 所以重开文件也不会撞 id（见 [Library.allIds]）。
  BookLink addLink({
    required String bookId,
    required LinkAnchor from,
    required LinkAnchor to,
  }) {
    final BookLink link = BookLink(
      id: ids.next('lk'),
      bookId: bookId,
      from: from,
      to: to,
    );
    library.links.add(link);
    return link;
  }

  /// 删一条链接。找不到返回 false，删两次不炸。
  bool removeLink(String id) {
    final int before = library.links.length;
    library.links.removeWhere((l) => l.id == id);
    return library.links.length != before;
  }

  /// 改一条链接的端点。
  ///
  /// **变了才刷 [BookLink.updatedAt]**：界面上的拖动会高频回调，值没变还刷时间
  /// 戳的话，一条没动过的链接会一直排到「最近修改」的最前面。没变返回 false
  /// （与 [setBlockRuns]、[reorderBlocks] 同一套口径：只写真的变过的）。
  bool updateLink(String id, {LinkAnchor? from, LinkAnchor? to}) {
    final BookLink? link = library.linkById(id);
    if (link == null) return false;
    final LinkAnchor nextFrom = from ?? link.from;
    final LinkAnchor nextTo = to ?? link.to;
    if (nextFrom == link.from && nextTo == link.to) return false;
    link.from = nextFrom;
    link.to = nextTo;
    link.updatedAt = DateTime.now();
    return true;
  }

  // ── 通用记录 ────────────────────────────────────────────────────────────

  /// 建一条「类目还没定型」的笔记（闪卡 / freespace 卡片 / 手写页……）。
  ///
  /// [kind] 是注册表里的类目 id（见 `kind_registry.dart`）。这里**不校验**它
  /// 认不认识：数据层要是拦下未知类目，以后每加一个类目都得先改数据层，
  /// 那就把「加类目 = 加一个文件」这件事废掉了。认不认识是显示层的问题。
  GenericNoteRecord addRecord(
    String kind, {
    String title = '',
    String body = '',
    Map<String, dynamic> data = const <String, dynamic>{},
  }) {
    final GenericNoteRecord r = GenericNoteRecord(
      id: ids.next('rec'),
      kind: kind,
      title: title,
      body: body,
      // 拷一份：调用方手里那个 map 之后可能还被它自己改，而这条记录一旦
      // 存进库就该是独立的一份，不然改调用方的临时变量会悄悄改到库里。
      data: Map<String, dynamic>.of(data),
    );
    library.records.add(r);
    return r;
  }

  /// 删一条通用记录。找不到返回 false —— 删除要能被重复调用而不炸
  /// （界面上「删两次」很容易发生）。
  bool removeRecord(String id) {
    final int before = library.records.length;
    library.records.removeWhere((r) => r.id == id);
    return library.records.length != before;
  }

  /// 按 id 找一条通用记录，找不到返回 null。
  GenericNoteRecord? recordById(String id) => library.recordById(id);

  // ── 复习调度 ────────────────────────────────────────────────────────────
  //
  // 状态用 [GenericNoteRecord] 存：kind = [kReviewStateKind]，data 里放
  // [ReviewState] 的 JSON。**不新增字段、不改 models.dart** —— 这正是上一批
  // 「类目还没定型的笔记」那套地基要证明的事。

  /// 某张卡的复习状态；这张卡从没复习过就返回 null（不是抛异常，也不是
  /// 拿一张假的新卡糊弄调用方）。
  ReviewState? reviewStateOf(String cardId) {
    final GenericNoteRecord? rec = _reviewRecordOf(cardId);
    return rec == null ? null : ReviewState.fromJson(rec.data);
  }

  /// 全部复习状态（界面右栏的今日进度 / 未来 7 天 / 掌握度都从这里算）。
  List<ReviewState> allReviewStates() {
    final List<ReviewState> out = <ReviewState>[];
    for (final GenericNoteRecord r in library.records) {
      if (r.kind != kReviewStateKind) continue;
      out.add(ReviewState.fromJson(r.data));
    }
    return out;
  }

  /// 给一张卡评分并落库，返回评分之后的状态。
  ///
  /// 第一次评分的卡从 [initialReviewState] 起步**再按 [grade] 推进**：用户按了
  /// 按钮就必须真的排出下一次到期时间，否则按钮看起来坏了。
  ///
  /// 每张卡只占一条记录：第二次起是原地更新，不会越评越多条。
  /// 评审时间由 [now] 决定（不传就用 [DateTime.now]），测试里固定它。
  ReviewState gradeCard(String cardId, ReviewGrade grade, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final ReviewState base = reviewStateOf(cardId) ?? initialReviewState(cardId, now: at);
    final ReviewState next = schedule(base, grade, now: at);
    final GenericNoteRecord? rec = _reviewRecordOf(cardId);
    if (rec == null) {
      // 新建走 addRecord（id 生成与「data 拷一份」都归它管），再把 updatedAt
      // 对齐到评审时刻：created 记「这条记录何时进库」，updatedAt 记「何时复习」。
      final GenericNoteRecord made =
          addRecord(kReviewStateKind, title: cardId, data: next.toJson());
      made.updatedAt = at;
    } else {
      rec.data = next.toJson();
      rec.updatedAt = at;
    }
    return next;
  }

  /// 找某张卡的复习状态记录。按 data 里的 cardId 找，而不是按记录 id ——
  /// 卡片来自摘录，它的 id 与记录的 id 是两套东西。
  GenericNoteRecord? _reviewRecordOf(String cardId) {
    for (final GenericNoteRecord r in library.records) {
      if (r.kind != kReviewStateKind) continue;
      if (r.data['cardId'] != cardId) continue;
      return r;
    }
    return null;
  }

  /// 预览清单里的一行。**纯读**：只拼一个值对象，不写任何字段 ——
  /// 预览一旦顺手刷了时间戳或建了缓存，它就不是预览了。
  ///
  /// 路径走 [Notebook.outlinePathOf]，环由它照实标出（[DeletionImpactItem.pathCycleFromId]）：
  /// 坏数据能被显示出来，而不是被抹平成一条看起来正常的路径。
  DeletionImpactItem _impactOf(Notebook nb, OutlineNode node, String reason) {
    final Markup? m = node.markupId == null ? null : library.markupById(node.markupId!);
    final OutlinePath p = nb.outlinePathOf(node.id);
    return DeletionImpactItem(
      notebookId: nb.id,
      notebookName: nb.name,
      nodeId: node.id,
      path: p.titles,
      markupId: node.markupId,
      noteText: m?.text ?? '',
      bookLabel: m == null ? null : library.bookOfMarkup(m)?.title,
      original: _isHomeNote(nb, node.markupId),
      reason: reason,
      pathCycleFromId: p.cycleFromId,
    );
  }

  /// 这条摘录在这个笔记本里是不是**原生**（「这些笔记是本笔记本原生内容」那一栏）。
  ///
  /// 判据是「老家属不属于这个笔记本」，**不是**「书还活不活着」：
  ///   * [NoteState.live]：老家书活着且属于它 —— 原生；
  ///   * [NoteState.lostBook]：老家书失落了，但它的 id 特意留在 [Notebook.bookIds]
  ///     里（那是「这条失落笔记属于哪个笔记本」的唯一来源）—— **也是原生**。把它
  ///     算成引用，弹窗就会对用户说「这条是你别处笔记的引用」，而它明明是自己的
  ///     笔记、只是变灰了；
  ///   * 其余（[NoteState.externalRef] 外链、[NoteState.dangling] 坏数据）—— 引用。
  ///     外链的「老家在别处」正是这一栏要说的：拆掉只是拆引用。
  ///
  /// 复用 [Library.noteStateOf] 现算，不在这里另拼条件：状态只有一处判定。
  bool _isHomeNote(Notebook nb, String? markupId) {
    final OutlineNode? n = _anyNodeOf(nb, markupId);
    if (n == null) return false;
    final NoteState s = library.noteStateOf(nb, n);
    return s == NoteState.live || s == NoteState.lostBook;
  }

  /// 「本体在外部笔记本、这里只有引用」那一栏 = [:_isHomeNote]。单列一个函数而不是
  /// 让调用点自己写取反：界面靠这两栏分色，写反一处就是文案与事实相反。
  bool _isReferenceOnly(Notebook nb, String? markupId) => !_isHomeNote(nb, markupId);

  OutlineNode? _anyNodeOf(Notebook nb, String? markupId) {
    if (markupId == null) return null;
    for (final OutlineNode n in nb.outline) {
      if (n.markupId == markupId) return n;
    }
    return null;
  }

  /// [nodeId] 的整棵子树（含自己），大纲顺序。
  ///
  /// **带已访问集合**：不信任老文件。手改过的数据可以出现 A→B→A 的父子环
  /// （两个节点的 parentId 互相指着对方），没有 seen 集合时这里的递归会一路
  /// 顺着环转下去，预览直接挂在死循环里 —— 而预览本来是为了让用户安全地做决定，
  /// 它自己先卡死是最坏的结果。重复 id 的节点也靠它去重，不重复计数。
  List<OutlineNode> _subtreeOf(Notebook nb, String nodeId) {
    final List<OutlineNode> out = <OutlineNode>[];
    final Set<String> seen = <String>{};
    final OutlineNode? self = nb.nodeById(nodeId);
    if (self == null) return out;
    seen.add(self.id);
    out.add(self);
    void walk(String parentId) {
      for (final OutlineNode n in nb.childrenOf(parentId)) {
        if (!seen.add(n.id)) continue;
        out.add(n);
        walk(n.id);
      }
    }

    walk(nodeId);
    return out;
  }

  // ── 内部 ────────────────────────────────────────────────────────────────

  Notebook _notebook(String id) {
    final nb = library.notebookById(id);
    if (nb == null) throw StateError('笔记本不存在: $id');
    return nb;
  }

  /// 下一个可用 order：**单趟扫出最大值**，不排序、不建中间列表。
  ///
  /// 早先写成 `nb.childrenOf(parentId).last.order + 1`，而 [Notebook.childrenOf]
  /// 会 where + toList + sort 一遍全表。批量建节点时（每个节点都要算一次 order）
  /// 这是 **O(n² log n)**：实测 4000 个节点已到 581 ms、每个 145 us，
  /// 20000 个节点要 18 秒（见 tool/scale_probe2.dart ①）。
  ///
  /// 改成一趟 for：同样是 O(n)，但没有 sort 的比较与交换、没有 toList 的分配，
  /// 常数小得多。**语义完全不变**（取同级最大 order 再加一）。
  ///
  /// 为什么不缓存「每个父下的最大 order」：`Notebook.outline` 是公开可变列表，
  /// 外部（含测试）会直接 `outline.add(...)`，缓存无法被可靠地失效 ——
  /// 拿一份可能过期的缓存去生成 order，会造出重复 order（同级并列，显示顺序变得不确定）。
  /// **宁可每次多扫一趟，也不要一个会静默算错顺序的缓存。**
  ///
  /// 真要用量到「一次批量导入上万条」，正确做法是**批量入口**自己维护游标
  /// （一次扫出初始值，之后自增），而不是让单条 API 带缓存状态。
  double _nextOrder(Notebook nb, String? parentId) {
    double max = 0;
    var any = false;
    for (final OutlineNode n in nb.outline) {
      if (n.parentId != parentId) continue;
      any = true;
      if (n.order > max) max = n.order;
    }
    return any ? max + 1.0 : 1.0;
  }

  /// 这个笔记本「实际上有」哪些书 —— 把老文件里留在 [Notebook.markups] 上的摘录所
  /// 指向的书也算进来。
  ///
  /// 为什么不能只看 [Notebook.bookIds]：书级摘录在含这本书的**每个**笔记本里都看得见
  /// （[Library.markupsOf]），而「书在不在书单里」是另一件事。老文件（v5 及更早）里摘录
  /// 还住在 [Notebook.markups] 上，那些书未必进过 [Notebook.bookIds]；只认 bookIds，
  /// 预览就会把一个明明看得见这本书的笔记本报成「加了才有」，用户照着数字操作，
  /// 看到的结果与弹窗对不上。
  Set<String> _effectiveBooks(Notebook nb) => <String>{
        ...nb.bookIds,
        for (final Markup m in nb.markups)
          if (m.bookId != null) m.bookId!,
      };

  /// 全库表里出自这本书的摘录（书级：跟着书走，不跟着笔记本走）。
  List<Markup> _bookNotes(String bookId) =>
      library.markups.where((Markup m) => m.bookId == bookId).toList();

  bool _isDescendant(Notebook nb, {required String ancestorId, required String candidateId}) {
    var current = nb.nodeById(candidateId);
    while (current != null) {
      if (current.id == ancestorId) return true;
      final parentId = current.parentId;
      if (parentId == null) return false;
      current = nb.nodeById(parentId);
    }
    return false;
  }
}
