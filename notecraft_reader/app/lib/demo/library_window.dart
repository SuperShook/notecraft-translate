// Notecraft · 书籍库窗口
//
// 书是**纯资源**：它只躺在书籍库里，等某个笔记本把它打开。书架上看不到它，
// 左栏也看不到它 —— 这条界线是整个模型的地基（见 library_data.dart 头注释）。
//
// 一个窗口服务三个入口、两种模式：
//   · 书架右上角「书籍库」          → browse（浏览管理：移出 / 移除 / 加入笔记本）
//   · 新建笔记本 / 详情窗「新增书」  → pick（多选，第一本成为主力书）
// 做成一个而不是三个：三处的列表、筛选、排序、勾选完全一样，分三份实现迟早
// 会出现「书架里能看到、这里看不到」这种当面矛盾。
//
// 所有增删都必须走 LibraryService，不在这一层直接往 `Notebook.bookIds` 里
// push —— 那样书与笔记本的引用关系就有了第二个真相。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'book_detail_window.dart';
import 'drag_bus.dart';
import 'library_data.dart';
import 'library_fab.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 按住多久才算起拖。与书架内部同一档（shelf_area 的 _DragTile._dragDelay）：
/// 书籍行本身「点一下 = 勾选」，立刻起拖会把勾选抢走。
const Duration _kBookDragDelay = Duration(milliseconds: 220);

/// 书籍库现在为什么开着。
enum LibraryMode {
  /// 浏览管理：移出 / 移除 / 加入笔记本。
  browse,

  /// 选书：多选，第一本会成为主力书。
  pick,
}

/// 书籍库的开合状态。
///
/// 做成 ChangeNotifier 而不是 `showDialog`：这扇窗要能被详情窗盖住、
/// 也要能盖住书架，还得记住自己是「浏览」还是「选书」—— 对话框三者都做不到。
class LibraryWindowController extends ChangeNotifier {
  bool _open = false;

  /// 最小化中：窗口从屏幕上收起来，但**没有拆掉自己的 State**。
  ///
  /// 与 [_open] 分成两格，是因为这两件事对窗口的影响不一样：最小化要让位置 /
  /// 滚动 / 搜索词 / 筛选 / 排序原地等着被接回（见 [LibraryLayer] 里那层
  /// Offstage），而关闭是用户说「从头开始」，下一次开窗必须是新 State。
  bool _min = false;

  LibraryMode _mode = LibraryMode.browse;
  String _title = '书籍库';
  String? _target;
  ValueChanged<List<String>>? _onPicked;

  bool get isOpen => _open;

  /// 最小化中：窗口不渲染，等悬浮钮把它带回来。
  bool get minimized => _min;
  LibraryMode get mode => _mode;
  String get title => _title;

  /// 选书模式下「选好的书加进哪个笔记本」；浏览模式恒为 null。
  String? get targetNotebookId => _target;

  void show({
    LibraryMode mode = LibraryMode.browse,
    String title = '书籍库',
    String? targetNotebookId,
    ValueChanged<List<String>>? onPicked,
  }) {
    _open = true;
    _min = false;
    _mode = mode;
    _title = title;
    _target = targetNotebookId;
    _onPicked = onPicked;
    notifyListeners();
  }

  /// 最小化：窗口收起来，屏幕上只剩一个悬浮钮（LibraryFabLayer 画的，点它把
  /// 窗口带回来）。
  ///
  /// 与 [hide] 只差一处，但那一处就是全部：**不拆窗口的 State**。窗口位置、
  /// 滚动位置、搜索词、筛选、排序都留在原地 —— 用户按下最小化时想的是「先腾开
  /// 地方」，不是「重来」。也正因为如此，[_target] / [_onPicked] 也留着：选书
  /// 选到一半顺手收窗，接回来还得能接着按「确定」。
  void minimize() {
    if (_min) return;
    _min = true;
    _open = false;
    notifyListeners();
  }

  /// 从最小化把窗口带回来。
  ///
  /// 与 [show] 的差别就是「什么都不改，只让它再画出来」：模式、选书目标、
  /// 「确定」回调全部原样保留 —— 选书选到一半顺手收窗，回来还得能接着按。
  /// 这一条是给悬浮钮（library_fab.dart）用的：它只知道「把窗口带回来」，
  /// 不该知道窗口之前在干什么。
  void restore() {
    if (_open) return;
    _open = true;
    _min = false;
    notifyListeners();
  }

  void hide() {
    if (!_open && !_min) return;
    _open = false;
    _min = false;
    _target = null;
    _onPicked = null;
    notifyListeners();
  }

  /// 选书模式按下「确定」。先关窗再回调 —— 回调里通常会再开别的窗口。
  void confirmPick(List<String> bookIds) {
    final ValueChanged<List<String>>? cb = _onPicked;
    _open = false;
    _target = null;
    _onPicked = null;
    notifyListeners();
    cb?.call(bookIds);
  }
}

final LibraryWindowController libraryWindow = LibraryWindowController();

/// 浮层。挂在 `HomeShell` 的 Stack 里，压在详情窗之上。
class LibraryLayer extends StatelessWidget {
  const LibraryLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: libraryWindow,
      // 三态，但外面这层 Offstage 一直在 —— 树的形状必须稳定：最小化时把外壳
      // 换掉（比如直接返回 SizedBox.shrink）就等于拆掉里面的 State，位置 /
      // 滚动 / 搜索词 / 筛选 / 排序会跟着一起没，而那正是「接回来」要的东西。
      builder: (BuildContext context, Widget? _) => Offstage(
        // 最小化：留在树上，但不画、不接指针，默认 Finder 也看不见它 ——
        // 在用户眼里就是收起来了。
        offstage: !libraryWindow.isOpen,
        child: libraryWindow.isOpen || libraryWindow.minimized
            ? const _LibraryWindow()
            // 关闭才真的拆：下一次开窗是一个干净的 State（见 _LibraryWindow
            // 头注释：上一轮挑剩的勾选留着才是最糟的）。
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// 列表能按哪一项排。
///
/// 前 7 项有列头，顺序就是列头从左到右的顺序；added / modified 没有列头 ——
/// 它们是窗口右上那枚排序下拉里原有的入口。那个下拉用户还在考虑要不要删，
/// 本单只把它做成真的（方向可切），不替用户删。
enum _Col { title, format, author, size, notebook, rating, remark, added, modified }

/// 列/排序项 → 标题。**列头与排序下拉共用这一份**，两处各写一遍迟早对不上。
const Map<_Col, String> _kColLabel = <_Col, String>{
  _Col.title: '书名',
  _Col.format: '格式',
  _Col.author: '作者',
  _Col.size: '大小',
  _Col.notebook: '所在笔记本',
  _Col.rating: '星级',
  _Col.remark: '备注',
  _Col.added: '加入时间',
  _Col.modified: '修改时间',
};

/// 有列头的那 7 列，以及各自的宽度权重（×10）。
///
/// **只有这一份宽度表**：表头与每一行都照它算宽。各写一份的话，改一处就会
/// 出现「表头写着「大小」、格子里装的却是作者」。
///
/// 用 flex 权重而不是固定像素：窗口最窄能到 320px，7 列固定宽度加起来 600 多，
/// 那条 Row 必然 RenderFlex 溢出；按比例分，最坏也只是各自省略号。
const List<(_Col, int)> _kCols = <(_Col, int)>[
  (_Col.title, 60),
  (_Col.format, 17),
  (_Col.author, 33),
  (_Col.size, 20),
  (_Col.notebook, 34),
  (_Col.rating, 16),
  (_Col.remark, 34),
];

/// 书籍行 / 书籍卡右键菜单里的三项。
///
/// 不复用 item_menu.dart 的 ItemAction：那套十项是文件夹与书架卡片共用的，
/// 里面有「删除」「移动到文件夹…」这类本层不该有的入口 —— 书籍库页脚已经摆着
/// 「只移出（不删除）」与「移除」两枚按钮，菜单里再来一遍，同一个不可逆的操作
/// 就有了两条路，而且从这个菜单点下去的那条更隐蔽。
enum _RowMenu { detail, addToNotebook, copyPath }

/// 右键菜单里的一行。
///
/// 尺寸与 item_menu.dart 的 _item 逐项对齐（34 高 / 图标 14 / 文案 12.5 /
/// 图与字之间 9、禁用项用灰字）：两份菜单会同时出现在用户眼前（书架一份、
/// 书籍库一份），差一点就会被读成「另一个软件的菜单」。那一层只许读不许改，
/// 照抄它的尺寸是这里唯一能对齐的办法。
PopupMenuItem<_RowMenu> _rowMenuItem(
  NoteTokens t,
  _RowMenu value,
  NIc ic,
  String label, {
  required bool on,
}) {
  return PopupMenuItem<_RowMenu>(
    value: value,
    enabled: on,
    height: 34,
    child: Row(
      children: <Widget>[
        NIcon(ic, size: 14, color: on ? t.muted : t.faint),
        const SizedBox(width: 9),
        Text(label, style: TextStyle(fontSize: 12.5, color: on ? t.text : t.faint)),
      ],
    ),
  );
}

/// 一本书在磁盘上的完整路径。
///
/// 与 [Nb.filePath]（详情窗「文件所在位置」那一栏）同一套拼法：书自己带着 path
/// 就用它，否则是 kLibraryRoot + 文件名。核心的 Book 只认「相对书库的文件名」，
/// 拼绝对路径这件事属于界面这一层。
String _diskPath(Book b) =>
    b.path.isNotEmpty ? b.path : '$kLibraryRoot\\${b.fileName}';

/// 书籍库本体。
///
/// **关闭之后**再开窗是一个新 State —— 搜索词、筛选、勾选全从空白开始。上一轮
/// 挑剩的勾选留着才是最糟的：用户点「新建笔记本」，一开窗就发现里面已经勾了
/// 三本。（**最小化**不走这条路：它只收不拆，见 [LibraryWindowController.minimize]。）
class _LibraryWindow extends StatefulWidget {
  const _LibraryWindow();

  @override
  State<_LibraryWindow> createState() => _LibraryWindowState();
}

class _LibraryWindowState extends State<_LibraryWindow> {
  final TextEditingController _q = TextEditingController();
  final Set<String> _sel = <String>{};

  /// 左栏分区：all / recent / used / unused
  String _section = 'all';

  /// 格式筛选：0 全部 / 1 EPUB / 2 PDF
  int _fmt = 0;

  /// 按哪一列排、方向如何。**列头与右上那枚排序下拉共用这一份状态** ——
  /// design\screens11.html:706 把两者写成「同一件事的两个入口」：谁在干活
  /// 另一个也高亮，在任意一处点同一个入口就继续翻同一份方向。
  _Col _sortCol = _Col.title;
  bool _sortDesc = false;

  /// 左下角「书的标签」里选中的标签（null = 没筛）。
  String? _tag;

  /// 左下角标签栏自己的小搜索框：只过滤标签名，不动书的列表。
  final TextEditingController _tq = TextEditingController();

  bool _grid = false;
  Offset? _pos;

  @override
  void initState() {
    super.initState();
    // 书级字段（星级 / 备注 / 标签）不走 LibraryService，改完只由 library_data
    // 里那几条写口把 hub.generation 加一。全 app 只有 app_shell 一处听
    // generation，而它重建不到本 State（LibraryLayer 返回的是 const
    // _LibraryWindow，同一个实例）—— 不听这一手，在别处改了星级，这里要关窗
    // 重开才看得见。
    hub.generation.addListener(_onData);
  }

  void _onData() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    hub.generation.removeListener(_onData);
    _q.dispose();
    _tq.dispose();
    super.dispose();
  }

  // ── 数据 ──────────────────────────────────────────────────────

  List<Book> get _all => hub.lib.books;

  /// 已经被某个笔记本打开过的书。
  Set<String> get _used {
    final Set<String> s = <String>{};
    for (final Notebook n in hub.lib.notebooks) {
      s.addAll(n.bookIds);
    }
    return s;
  }

  int _countOf(String section) => switch (section) {
    'recent' => _all.length < 16 ? _all.length : 16,
    'used' => _used.length,
    'unused' => _all.length - _used.length,
    _ => _all.length,
  };

  int _countFmt(int fmt) => switch (fmt) {
    1 => _all.where((Book b) => b.format == BookFormat.epub).length,
    2 => _all.where((Book b) => b.format == BookFormat.pdf).length,
    _ => _all.length,
  };

  /// 这本书在哪些笔记本里（按笔记本在库里的顺序）。
  List<String> _notebookNames(String bookId) => <String>[
    for (final Nb nb in notebooksOfBook(bookId)) nb.title,
  ];

  /// 「所在笔记本」那一格的字。
  ///
  /// 超过两个就不再往下列：「政治学导论、政府论精读 等 5 个」挤在 147px 里会
  /// 连第一个名字都被省略号吃掉，而「它在几个笔记本里」比后面那两个名字更值得
  /// 占这点宽度。
  String _notebookLabel(Book b) {
    final List<String> ns = _notebookNames(b.id);
    if (ns.isEmpty) return '—';
    if (ns.length <= 2) return ns.join('、');
    return '${ns[0]}、${ns[1]} 等 ${ns.length} 个';
  }

  /// 搜索命中：书名 / 文件名 / 作者 / 格式 / 备注 / 标签 / 所在笔记本名。
  ///
  /// 「任意词条」就是这一条：用户记得住「Ben Forta」「阿甘本」，记不住它在
  /// 书名里还是在笔记本名里。大小写不敏感，q 由调用方 trim + toLowerCase 过。
  bool _hit(Book b, String q) {
    bool has(String s) => s.toLowerCase().contains(q);
    if (has(b.title) || has(b.fileName) || has(b.author)) return true;
    if (has(b.formatLabel) || has(b.remark)) return true;
    for (final String t in b.tags) {
      if (has(t)) return true;
    }
    for (final String n in _notebookNames(b.id)) {
      if (has(n)) return true;
    }
    return false;
  }

  /// 排一列用的键。文本列给字符串、数值列给数字、时间列给毫秒。
  ///
  /// 空值（作者没填 / 星级 0 / 不在任何笔记本里 / 备注空）一律 null，交给
  /// [_sortBooks] 沉到最后：它们在界面上显示的是「—」，排在中间会被当成真的值。
  Comparable<Object>? _sortKey(Book b, _Col c) {
    final List<String> ns = _notebookNames(b.id);
    return switch (c) {
      _Col.title => b.title,
      _Col.format => b.formatLabel,
      _Col.author => b.author.isEmpty ? null : b.author,
      _Col.size => b.sizeBytes,
      _Col.notebook => ns.isEmpty ? null : ns.join('、'),
      _Col.rating => b.rating == 0 ? null : b.rating,
      _Col.remark => b.remark.isEmpty ? null : b.remark,
      _Col.added => b.addedAt.millisecondsSinceEpoch,
      _Col.modified => b.fileTime.millisecondsSinceEpoch,
    };
  }

  /// 就地排 [list]。
  ///
  /// 两件事得自己扛：① 空值恒最后（与升降序无关）—— 升序时「—」不该挤在
  /// 开头，降序时也不该冒充最大；② Dart 的 sort **不稳定**，相等时拿库里的
  /// 原始下标兜底，否则同一份数据排两次顺序会变，截图对照就没法看。
  void _sortBooks(List<Book> list) {
    final List<Book> order = _all;
    final Map<String, int> at = <String, int>{
      for (int i = 0; i < order.length; i++) order[i].id: i,
    };
    int tie(Book a, Book b) => (at[a.id] ?? 0).compareTo(at[b.id] ?? 0);
    list.sort((Book a, Book b) {
      final Comparable<Object>? ka = _sortKey(a, _sortCol);
      final Comparable<Object>? kb = _sortKey(b, _sortCol);
      if (ka == null || kb == null) {
        if (ka != null) return -1;
        if (kb != null) return 1;
        return tie(a, b);
      }
      final int d = ka.compareTo(kb);
      if (d != 0) return _sortDesc ? -d : d;
      return tie(a, b);
    });
  }

  /// 按某一列排；**同一个入口再点一次＝翻方向**，换一列则回到升序。
  /// 列头与排序下拉共用这一条（design\screens11.html:727 的 useCol）。
  void _useCol(_Col c) {
    if (_sortCol == c) {
      _sortDesc = !_sortDesc;
    } else {
      _sortCol = c;
      _sortDesc = false;
    }
  }

  /// 当前这一屏要显示的书。分区 → 标签 → 搜索 → 格式 → 排序，顺序不能反：
  /// 先排序再筛选的话，筛选后的结果就丢了顺序（where 保序，但 sort 在前面时
  /// 「最近加入」那 16 本的截断会发生在排序之前，取到的不是最新 16 本）。
  List<Book> get _shown {
    final Set<String> used = _used;
    List<Book> list = switch (_section) {
      'used' => _all.where((Book b) => used.contains(b.id)).toList(),
      'unused' => _all.where((Book b) => !used.contains(b.id)).toList(),
      _ => _all.toList(),
    };

    final String? tag = _tag;
    if (tag != null) {
      list = list.where((Book b) => b.tags.contains(tag)).toList();
    }

    final String q = _q.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((Book b) => _hit(b, q)).toList();
    }

    if (_fmt == 1) {
      list = list.where((Book b) => b.format == BookFormat.epub).toList();
    } else if (_fmt == 2) {
      list = list.where((Book b) => b.format == BookFormat.pdf).toList();
    }

    _sortBooks(list);

    if (_section == 'recent') {
      list = list.take(16).toList();
    }
    return list;
  }

  void _toggle(String id) {
    setState(() {
      if (!_sel.remove(id)) _sel.add(id);
    });
  }

  // ── 动作 ──────────────────────────────────────────────────────

  /// 浏览模式：把选中的书从**所有**笔记本里摘掉，书本身留在书库。
  void _detachSelected() {
    if (_sel.isEmpty) return;
    int n = 0;
    for (final Notebook nb in hub.lib.notebooks) {
      for (final String id in _sel.toList()) {
        if (nb.bookIds.contains(id)) {
          hub.svc.removeBookFromNotebook(nb.id, id);
          n++;
        }
      }
    }
    setState(_sel.clear);
    showToast(context, n == 0 ? '这些书本来就不在任何笔记本里' : '已从 $n 处引用里移出，书还在书籍库');
  }

  /// 浏览模式：从书籍库移除记录。**磁盘文件不动** —— 这一层根本不知道磁盘。
  void _removeSelected() {
    if (_sel.isEmpty) return;
    final int n = _sel.length;
    for (final String id in _sel.toList()) {
      hub.svc.removeBook(id);
    }
    setState(_sel.clear);
    showToast(context, '已从书籍库移除 $n 本（磁盘文件不动）');
  }

  /// 浏览模式：把**选中的**那几本加进某个笔记本。
  Future<void> _addSelectedTo() async {
    if (_sel.isEmpty) return;
    if (await _addBooksTo(_sel.toList())) setState(_sel.clear);
  }

  /// 把 [ids] 这批书加进某个笔记本；用户真的挑中了一个就返回 true。
  ///
  /// 页脚那枚「加入笔记本」与书籍行右键共用这一份：两处各写一遍，迟早出现
  /// 「页脚能加、右键点了没反应」这种当面矛盾。锚点 [at] 只有右键那条路给 ——
  /// 菜单该弹在鼠标那儿，而不是固定在窗口里某个写死的点。
  Future<bool> _addBooksTo(List<String> ids, {Offset? at}) async {
    if (ids.isEmpty) return false;
    final List<Notebook> targets = hub.lib.notebooks;
    if (targets.isEmpty) {
      showToast(context, '还没有任何笔记本 —— 先新建一个');
      return false;
    }
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    final Offset anchor = at ??
        (box == null ? const Offset(400, 300) : box.localToGlobal(const Offset(400, 300)));
    final String? id = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(anchor.dx, anchor.dy, anchor.dx, anchor.dy),
      items: <PopupMenuEntry<String>>[
        for (final Notebook n in targets)
          PopupMenuItem<String>(
            value: n.id,
            height: 34,
            child: Text(n.name, style: TextStyle(fontSize: 12.5, color: context.tok.text)),
          ),
      ],
    );
    if (id == null || !mounted) return false;
    int ok = 0;
    for (final String bid in ids) {
      if (hub.svc.addBookToNotebook(id, bid)) ok++;
    }
    final Notebook? nb = hub.lib.notebookById(id);
    showToast(context, '已加入「${nb?.name ?? ''}」$ok 本');
    return true;
  }

  // ── 右键菜单 ──────────────────────────────────────────────────

  /// 书籍行 / 书籍卡的右键菜单：打开详情 / 加入笔记本 / 复制文件路径。
  ///
  /// 锚点用事件里的全局坐标（照 shelf_area 里
  /// onSecondaryTapUp: (d) => onMenu(d.globalPosition) 那条现成做法）：菜单弹在
  /// 鼠标那儿，而不是窗口左上角。
  Future<void> _rowMenu(Book b, Offset at) async {
    final NoteTokens t = context.tok;
    final RenderObject? overlay = Overlay.of(context).context.findRenderObject();
    final Size screen = overlay is RenderBox ? overlay.size : const Size(1920, 1080);
    // 与页脚那枚「加入笔记本」同一条规矩：它在「一个笔记本都没有」时是灰的
    // （onTap 传 null），选书模式下它压根不在。页脚点不动、右键却能点，
    // 用户只会以为右键这一条坏了。
    final bool canAdd = libraryWindow.mode == LibraryMode.browse && hub.lib.notebooks.isNotEmpty;

    final _RowMenu? a = await showMenu<_RowMenu>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromPoints(at, at), Offset.zero & screen),
      color: t.panel,
      items: <PopupMenuEntry<_RowMenu>>[
        _rowMenuItem(t, _RowMenu.detail, NIc.info, '打开详情', on: true),
        _rowMenuItem(t, _RowMenu.addToNotebook, NIc.notebook, '加入笔记本…', on: canAdd),
        _rowMenuItem(t, _RowMenu.copyPath, NIc.folderOpen, '复制文件路径', on: true),
      ],
    );
    if (a == null || !mounted) return;
    switch (a) {
      case _RowMenu.detail:
        // 只喊一声：那扇窗长什么样、画在哪、能开几个，由
        // BookDetailWindowController 决定 —— 书库这一层不需要认识它
        // （与书架 openFolderDetail 同一手法）。
        bookDetailWindow.show(b.id);
      case _RowMenu.addToNotebook:
        await _addBooksTo(<String>[b.id], at: at);
      case _RowMenu.copyPath:
        await Clipboard.setData(ClipboardData(text: _diskPath(b)));
        if (!mounted) return;
        showToast(context, '已复制文件路径');
    }
  }

  // ── 视图 ──────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double availW = c.maxWidth.isFinite ? c.maxWidth : 1280;
        final double availH = c.maxHeight.isFinite ? c.maxHeight : 800;
        final double w = (availW - 60).clamp(320.0, 1180.0);
        final double h = (availH - 60).clamp(260.0, 660.0);
        // 第一次开窗摆在中间偏上；拖过就听用户的。位置永远夹在可视区里 ——
        // 拖到屏幕外就再也抓不回来了。
        final Offset want = _pos ?? Offset((availW - w) / 2, (availH - h) / 2 - 20);
        final Offset at = Offset(
          want.dx.clamp(8.0, (availW - w - 8).clamp(8.0, double.infinity)),
          want.dy.clamp(8.0, (availH - h - 8).clamp(8.0, double.infinity)),
        );

        return Stack(
          children: <Widget>[
            Positioned(
              left: at.dx,
              top: at.dy,
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.panel,
                      borderRadius: NRadius.r12,
                      border: Border.all(color: t.line2),
                      // 与详情窗同一档阴影：两者是平级的「窗口」。
                      boxShadow: NShadow.sh3,
                    ),
                    child: ClipRRect(
                      borderRadius: NRadius.r12,
                      child: Column(
                        children: <Widget>[
                          _titleBar(t),
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                _side(t),
                                Container(width: 1, color: t.line),
                                Expanded(child: _main(t)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _titleBar(NoteTokens t) {
    final bool pick = libraryWindow.mode == LibraryMode.pick;
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        onPanUpdate: (DragUpdateDetails d) {
          setState(() {
            _pos = (_pos ?? const Offset(0, 0)) + d.delta;
          });
        },
        child: Container(
          height: 44,
          padding: const EdgeInsets.only(left: 13, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.library, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              // 标题吃掉中间全部空余（Expanded 而不是 Flexible + Spacer）。
              // 用 Flexible 的话两个 flex:1 会均分剩余空间，按钮被顶到中间去。
              Expanded(
                child: Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        libraryWindow.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      pick ? '选书模式' : '指定目录 $kLibraryRoot',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: t.faint),
                    ),
                  ],
                ),
              ),
              _WinBtn(
                ic: NIc.minimize,
                tooltip: '最小化',
                // 收窗 + 留一个悬浮钮。两件事在这里各喊一声，而不是让其中一方
                // 去叫另一方：窗口状态归控制器，悬浮钮归悬浮钮那一层，
                // 谁都不用认识对方的内部。
                onTap: () {
                  libraryFab.show();
                  libraryWindow.minimize();
                },
              ),
              _WinBtn(ic: NIc.close, tooltip: '关闭', onTap: libraryWindow.hide),
            ],
          ),
        ),
      ),
    );
  }

  Widget _side(NoteTokens t) {
    final List<(String, NIc, String)> rows = <(String, NIc, String)>[
      ('all', NIc.folderOpen, kLibraryRoot),
      ('recent', NIc.clock, '最近加入'),
      ('used', NIc.star, '已在笔记本里'),
      ('unused', NIc.inbox, '尚未加入'),
    ];
    return SizedBox(
      width: 232,
      // 整栏可滚：窗口最矮 260（见 _frame 的 clamp）时，上面四行分区加下面那段
      // 说明合起来比可视区还高，固定高度的 Column 在那里就是一个 RenderFlex
      // overflow；可滚的整栏压多矮都不会炸，正常高度下也看不出区别（没有滚动条）。
      child: SingleChildScrollView(
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: <Widget>[
                NIcon(NIc.folderOpen, size: 14, color: t.accent2),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    kLibraryRoot,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: t.text),
                  ),
                ),
                NIcon(NIc.chevDown, size: 12, color: t.faint),
              ],
            ),
          ),
          for (final (String id, NIc ic, String label) in rows)
            _SideRow(
              ic: ic,
              label: label,
              count: _countOf(id),
              on: _section == id,
              onTap: () => setState(() {
                _section = id;
                _sel.clear();
              }),
            ),
          // ── 书的标签（左下角这块原来是个 Spacer，一直是空的）
          _tagSection(t),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.line)),
            ),
            child: Text(
              '目录在「设置 → 书籍库目录」里指定，不自动扫盘。'
              '书只在这里等笔记本打开，书架上看不到它。',
              style: TextStyle(fontSize: 10.5, height: 1.7, color: t.faint),
            ),
          ),
        ],
      ),
      ),
    );
  }

  /// 左下角「书的标签」：列出**被书用过的**标签（所有 Book.tags 的并集）+
  /// 各挂几本，自带一枚小搜索框 —— 标签多起来之后「找到那一个」本身就该有个
  /// 入口，而不是在一串名字里用眼睛扫。
  ///
  /// 只列被书用过的：Library.tags 是全局表，里面还躺着登记的、一本都没挂的标签
  /// （用户在别处建的），那些列在这里只会让人以为过滤坏了。
  ///
  /// 整节套 Expanded + SingleChildScrollView，而不是一笔固定高度：窗口最矮能到
  /// 260（见 _frame 里的 clamp），上面四行分区会把这里压到只剩几十像素；固定
  /// 高度在那时就是一个 RenderFlex overflow，而可滚的整节压多矮都不会炸。
  Widget _tagSection(NoteTokens t) {
    final String q = _tq.text.trim().toLowerCase();
    final List<String> names = <String>[
      for (final String n in bookTagNames())
        if (q.isEmpty || n.toLowerCase().contains(q)) n,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 12, 12, 6),
            child: Row(
              children: <Widget>[
                NIcon(NIc.tag, size: 12, color: t.accent2),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '书的标签',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: t.faint, letterSpacing: 0.4),
                  ),
                ),
                if (_tag != null)
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: const ValueKey<String>('libtagclear'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _tag = null),
                      child: NIcon(NIc.close, size: 11, color: t.faint),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: _searchBox(
              key: const ValueKey<String>('libtq'),
              c: _tq,
              hint: '搜标签',
              width: double.infinity,
              height: 24,
              fontSize: 11.5,
            ),
          ),
          if (names.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 2, 12, 0),
              child: Text(
                bookTagNames().isEmpty ? '还没有书带标签' : '没有匹配的标签',
                style: TextStyle(fontSize: 10.5, height: 1.7, color: t.faint),
              ),
            )
          else
            for (final String n in names)
              _BookTagRow(
                name: n,
                count: bookTagCount(n),
                color: bookTagColor(n),
                on: _tag == n,
                onTap: () => setState(() {
                  // 点已经选中的那一个 = 取消（「再点取消」）。
                  _tag = _tag == n ? null : n;
                  _sel.clear();
                }),
              ),
          const SizedBox(height: 8),
        ],
    );
  }

  Widget _main(NoteTokens t) {
    final bool pick = libraryWindow.mode == LibraryMode.pick;
    final List<Book> list = _shown;
    return Column(
      children: <Widget>[
        // 工具条
        Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          // 左右两簇各自弹性、各自可横滚：窗口窄下来时不再由「谁先挤爆」决定
          // 谁被省略号吃掉 —— 搜索框被压到 60px 宽就等于没有。
          child: Row(
            children: <Widget>[
              Flexible(flex: 3, child: _searchAndFilters(t)),
              const SizedBox(width: 10),
              Flexible(flex: 1, child: _sortAndView(t)),
            ],
          ),
        ),
        // 列头：只有列表视图有「列」这回事，宫格视图不显示。
        if (!_grid) _headRow(t),
        // 列表
        Expanded(
          child: list.isEmpty
              ? const NEmpty(ic: NIc.book, title: '这里没有书', hint: '换一个分区，或者把搜索词清掉')
              : _grid
              ? _gridView(list, t)
              : _listView(list, t),
        ),
        // 底部
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: t.line)),
          ),
          child: pick ? _footPick(t) : _footBrowse(t),
        ),
      ],
    );
  }

  /// 工具条左簇：搜索框 + 格式过滤。
  Widget _searchAndFilters(NoteTokens t) {
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            _searchBox(
              key: const ValueKey<String>('libq'),
              c: _q,
              hint: '搜书名 / 作者 / 标签 / 备注 / 所在笔记本',
              width: 220,
              height: 28,
              fontSize: 12,
            ),
            const SizedBox(width: 10),
            for (final (int id, String label) in <(int, String)>[
              (1, 'EPUB'),
              (2, 'PDF'),
              (0, '全部'),
            ]) ...<Widget>[
              _Chip(
                label: '$label ${_countFmt(id)}',
                on: _fmt == id,
                onTap: () => setState(() => _fmt = id),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
      ),
    );
  }

  /// 工具条右簇：排序入口 + 视图切换。
  ///
  /// reverse:true 是为了窗口太窄时**先露出右端**（视图切换）而不是把它推出屏外：
  /// 横滚条在右簇里，用户看到的是「还能往左拉」，而不是一片空白。
  Widget _sortAndView(NoteTokens t) {
    return Align(
      alignment: Alignment.centerRight,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: <Widget>[
            _SortChip(
              col: _sortCol,
              desc: _sortDesc,
              onPick: (_Col c) => setState(() => _useCol(c)),
              onToggle: () => setState(() => _useCol(_sortCol)),
            ),
            const SizedBox(width: 8),
            _Seg(grid: _grid, onPick: (bool g) => setState(() => _grid = g)),
          ],
        ),
      ),
    );
  }

  /// 搜索输入框。
  ///
  /// 工具条那枚与左下角标签栏那枚**只差尺寸**：样式写两份，改一处圆角、另一处
  /// 忘改，两个框就会长得不一样。
  Widget _searchBox({
    required Key key,
    required TextEditingController c,
    required String hint,
    required double width,
    required double height,
    required double fontSize,
  }) {
    final NoteTokens t = context.tok;
    return SizedBox(
      width: width,
      height: height,
      child: TextField(
        key: key,
        controller: c,
        onChanged: (String _) => setState(() {}),
        style: TextStyle(fontSize: fontSize, color: t.text),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(fontSize: fontSize, color: t.faint),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 8, right: 5),
            child: NIcon(NIc.search, size: fontSize + 1, color: t.faint),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          contentPadding: const EdgeInsets.symmetric(vertical: 7),
          filled: true,
          fillColor: t.chrome,
          border: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.accent),
          ),
        ),
      ),
    );
  }

  /// 列表视图的列头。点一列按它排，再点同一列翻正倒。
  ///
  /// 宽度权重与左右边距都跟每一行共用 [_kCols] 与那两处 12 / 25 —— 各写一份
  /// 宽度的结果就是表头与格子错开半格，看着像没对齐的表格。
  Widget _headRow(NoteTokens t) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          // 与每一行等宽：勾选框 15 + 间隔 10。
          const SizedBox(width: 25),
          for (final (_Col c, int flex) in _kCols)
            Expanded(
              flex: flex,
              child: Padding(
                // 与每一行的单元格同样缩进 4 —— 表头文字与列里的文字对不齐
                // 在一张表上是一眼就看得出来的毛病。
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Align(
                  alignment: c == _Col.size ? Alignment.centerRight : Alignment.centerLeft,
                  child: _ColHead(
                    c: c,
                    on: _sortCol == c,
                    desc: _sortDesc,
                    onTap: () => setState(() => _useCol(c)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 某一格的内容。样式集中在这里，免得同一列在别处长得不一样。
  Widget _cell(Book b, _Col c, NoteTokens t, bool on) {
    Widget tx(String s, double size, Color color, {bool right = false, FontWeight? weight}) {
      return Text(
        s,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: TextStyle(fontSize: size, color: color, fontWeight: weight),
      );
    }

    return switch (c) {
      _Col.title => tx(b.title, 12.5, t.text, weight: on ? FontWeight.w600 : FontWeight.w400),
      _Col.format => tx(b.formatLabel, 10.5, t.faint),
      _Col.author => tx(b.author.isEmpty ? '—' : b.author, 11, t.muted),
      _Col.size => tx(b.sizeLabel, 11, t.muted, right: true),
      _Col.notebook => tx(_notebookLabel(b), 10.5, t.muted),
      _Col.rating => tx(
        b.rating == 0 ? '—' : '★' * b.rating,
        11,
        b.rating == 0 ? t.faint : t.accent2,
      ),
      _Col.remark => tx(b.remark.isEmpty ? '—' : b.remark, 10.5, t.faint),
      // added / modified 没有列头，不走这条路；给个兜底保持 switch 穷尽。
      _ => tx('—', 11, t.faint),
    };
  }

  /// 把一本书包成「可以拖到书架卡片上」的拖拽源。
  ///
  /// 用 LongPressDraggable 而不是 Draggable：行本身「点一下 = 勾选」，立刻起拖
  /// 会把勾选抢走（与书架内部同一档延迟）。
  ///
  /// 拖动期间**不关窗、也不最小化** —— 用户就是一边看着书库里的书，一边把它往
  /// 书架卡片上放；窗一收，书就看不见了，这个手势也就没意义了。
  Widget _dragSource({required Book book, required Widget child}) {
    final ShelfDragData data = ShelfDragData(kind: ShelfDragKind.book, id: book.id);
    return LongPressDraggable<ShelfDragData>(
      data: data,
      delay: _kBookDragDelay,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => dragBus.begin(data),
      onDragEnd: (DraggableDetails _) => dragBus.end(),
      feedback: _BookGhost(book),
      childWhenDragging: Opacity(opacity: 0.4, child: child),
      child: child,
    );
  }

  Widget _listView(List<Book> list, NoteTokens t) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: list.length,
      itemBuilder: (BuildContext context, int i) {
        final Book b = list[i];
        final bool on = _sel.contains(b.id);
        return _dragSource(
          book: b,
          child: InkWell(
            onTap: () => _toggle(b.id),
            onSecondaryTapUp: (TapUpDetails d) => _rowMenu(b, d.globalPosition),
            child: Container(
              key: ValueKey<String>('librow:${b.id}'),
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: on ? t.accentSoft : null,
              // 7 列全部按 [_kCols] 的权重分，**没有一个固定宽度**：窗口最窄时
              // 各列一起收窄、各自省略号，而不是某几列固定不动、把剩下的挤爆。
              child: Row(
                children: <Widget>[
                  _Checkbox(on: on),
                  const SizedBox(width: 10),
                  for (final (_Col c, int flex) in _kCols)
                    Expanded(
                      flex: flex,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: _cell(b, c, t, on),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _gridView(List<Book> list, NoteTokens t) {
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 132,
        mainAxisExtent: 196,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: list.length,
      itemBuilder: (BuildContext context, int i) {
        final Book b = list[i];
        final bool on = _sel.contains(b.id);
        return _dragSource(
          book: b,
          child: InkWell(
            onTap: () => _toggle(b.id),
            onSecondaryTapUp: (TapUpDetails d) => _rowMenu(b, d.globalPosition),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  height: 148,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: NBookCover(
                          c1: Color(b.color),
                          c2: _shade(Color(b.color)),
                          kind: b.formatLabel,
                          title: b.title,
                          author: b.author,
                        ),
                      ),
                      if (on)
                        Positioned(
                          left: 5,
                          top: 5,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(color: t.accent, borderRadius: NRadius.r5),
                            child: NIcon(NIc.check, size: 11, color: t.panel),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  b.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: t.text,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _footPick(NoteTokens t) {
    final int n = _sel.length;
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            n == 0 ? '选几本书 · 第一本会成为主力书' : '已选 $n 本 · 第一本会成为主力书',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: t.muted),
          ),
        ),
        const SizedBox(width: 8),
        // Wrap 而不是一排 Row：窗口窄到放不下两枚按钮时它们**换行**，而不是
        // RenderFlex overflow；也不像横滚那样把「确定」推出可见区 —— 那是这一步
        // 的主按钮，藏起来等于逼用户猜。
        Flexible(
          // 窄窗放不下这排按钮：横滚，而不是被 Wrap 压成一条缝 —— Wrap 没有宽度
          // 可给时会把 NPillButton 压到二十来像素宽，而那个公共控件内部的 Row 不会
          // 缩，结果就是一条 RenderFlex overflow。reverse 让右端的主按钮先露出来。
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                NPillButton(label: '取消', onTap: libraryWindow.hide),
                NPillButton(
                  label: '确定',
                  ic: NIc.check,
                  primary: true,
                  // 一本都没选就建出一个空笔记本 —— 那是「新建笔记本」按钮该做的事，
                  // 不该从「选书」这条路偷偷发生。
                  onTap: n == 0 ? null : () => libraryWindow.confirmPick(_sel.toList()),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _footBrowse(NoteTokens t) {
    final int n = _sel.length;
    final Set<String> used = _used;
    final int usedIn = _sel.where(used.contains).length;
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            n == 0
                ? '共 ${_all.length} 本 · ${used.length} 本已在笔记本里'
                : '选中 $n 本 · $usedIn 本已在笔记本里',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: t.muted),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          // 窄窗放不下这排按钮：横滚，而不是被 Wrap 压成一条缝 —— Wrap 没有宽度
          // 可给时会把 NPillButton 压到二十来像素宽，而那个公共控件内部的 Row 不会
          // 缩，结果就是一条 RenderFlex overflow。reverse 让右端的主按钮先露出来。
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                NPillButton(label: '只移出（不删除）', onTap: n == 0 ? null : _detachSelected),
                NPillButton(label: '移除', ic: NIc.trash, onTap: n == 0 ? null : _removeSelected),
                NPillButton(label: '加入笔记本', primary: true, onTap: n == 0 ? null : _addSelectedTo),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 拖着书时跟着指针的那张小卡。与书架内部那张 _DragGhost 同形（淡底 +
/// accent 描边 + 阴影），让人一眼看出「松手会落到那张卡上」。
class _BookGhost extends StatelessWidget {
  const _BookGhost(this.book);

  final Book book;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return Material(
      color: Colors.transparent,
      child: Opacity(
        opacity: 0.85,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: t.panel2,
              border: Border.all(color: t.accent),
              borderRadius: NRadius.r7,
              boxShadow: NShadow.sh1,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NIcon(NIc.book, size: 14, color: t.accent2),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: t.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面副色：把主色压暗一点。
///
/// 不往 `Book` 上加第二个颜色字段 —— 那意味着每一处构造都得记住填它，
/// 忘一处就出现一块纯色封面。派生比存一份更可靠。
Color _shade(Color c) {
  final HSLColor h = HSLColor.fromColor(c);
  return h.withLightness((h.lightness - 0.12).clamp(0.0, 1.0)).toColor();
}

class _SideRow extends StatefulWidget {
  const _SideRow({
    required this.ic,
    required this.label,
    required this.count,
    required this.on,
    required this.onTap,
  });

  final NIc ic;
  final String label;
  final int count;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_SideRow> createState() => _SideRowState();
}

class _SideRowState extends State<_SideRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = widget.on ? t.accent2 : (_hover ? t.text : t.muted);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: widget.on ? t.active : (_hover ? t.hover : null),
            borderRadius: NRadius.r7,
          ),
          child: Row(
            children: <Widget>[
              NIcon(widget.ic, size: 14, color: fg),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: fg,
                    fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              Text('${widget.count}', style: TextStyle(fontSize: 10.5, color: t.faint)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: widget.on ? t.accentSoft : (_hover ? t.hover : Colors.transparent),
            borderRadius: NRadius.r6,
            border: Border.all(color: widget.on ? t.accent : t.line),
          ),
          child: Center(
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 11,
                color: widget.on ? t.accent2 : t.muted,
                fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 右上角那枚排序入口。
///
/// 它是列头的**第二个入口**，不是另一个功能：两处共用 [_sortCol] / [_sortDesc]，
/// 在哪边点了，另一边的高亮和箭头都跟着变。
///
/// 菜单里现在是 [_Col] 的全部 9 项（原来是名称 / 加入时间 / 修改时间 / 大小 4 项）：
/// 列头有的 7 列在菜单里也必须能选到 —— 同一个入口分成两半是最难解释的那种不一致。
class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.col,
    required this.desc,
    required this.onPick,
    required this.onToggle,
  });

  final _Col col;
  final bool desc;
  final ValueChanged<_Col> onPick;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return PopupMenuButton<_Col>(
      tooltip: '排序（点箭头翻正倒）',
      onSelected: onPick,
      offset: const Offset(0, 30),
      color: t.panel,
      shape: RoundedRectangleBorder(
        borderRadius: NRadius.r9,
        side: BorderSide(color: t.line),
      ),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<_Col>>[
        for (final _Col c in _Col.values)
          PopupMenuItem<_Col>(
            value: c,
            height: 32,
            child: Text(
              _kColLabel[c]!,
              style: TextStyle(fontSize: 12, color: c == col ? t.accent2 : t.text),
            ),
          ),
      ],
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          borderRadius: NRadius.r6,
          border: Border.all(color: t.line),
        ),
        child: Row(
          children: <Widget>[
            NIcon(NIc.sort, size: 12, color: t.muted),
            const SizedBox(width: 5),
            Text(_kColLabel[col]!, style: TextStyle(fontSize: 11, color: t.muted)),
            const SizedBox(width: 4),
            // 箭头自己是一枚按钮：点它翻正倒，点别处才开菜单。放在菜单里面的话，
            // 「想翻个方向」就得先开菜单、再点一次同一项，多一步且看不出能这样用。
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: const ValueKey<String>('libsortdir'),
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
                child: Transform.rotate(
                  angle: desc ? math.pi : 0,
                  child: NIcon(NIc.chevDown, size: 11, color: t.faint),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一列表头：点它按这一列排，再点同一列翻正倒。
class _ColHead extends StatefulWidget {
  const _ColHead({
    required this.c,
    required this.on,
    required this.desc,
    required this.onTap,
  });

  final _Col c;
  final bool on;
  final bool desc;
  final VoidCallback onTap;

  @override
  State<_ColHead> createState() => _ColHeadState();
}

class _ColHeadState extends State<_ColHead> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = widget.on ? t.accent2 : (_hover ? t.text : t.muted);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: ValueKey<String>('libhead:${widget.c.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // ClipRect：列窄到装不下「所在笔记本」四个字时，让它老老实实打省略号，
        // 而不是把字画到隔壁列上去。
        child: ClipRect(
          // 列被窗口压到十几像素宽时，标题和箭头再也分不出两下地方：宁可只留
          // 标题（省略号），也不要一条 RenderFlex overflow。宽窗口下照常画箭头。
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints box) => Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  _kColLabel[widget.c]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: fg,
                    fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              if (widget.on && box.maxWidth >= 30) ...<Widget>[
                const SizedBox(width: 3),
                // 升序箭头朝下、降序翻上来 —— 与资源管理器的肌肉记忆一致
                // （design\screens11.html:431-432）。_kColLabel 里没有「朝上」的
                // 图标（NIc 也没有 chevUp），只能把同一枚图标转半圈。
                Transform.rotate(
                  angle: widget.desc ? math.pi : 0,
                  child: NIcon(NIc.chevDown, size: 10, color: t.accent2),
                ),
              ],
            ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 左下角「书的标签」里的一行：色块 + 名字 + 挂它的书数。
///
/// 与左边的分区行（_SideRow）同形，只多那块颜色：标签的颜色是它在全 app 里的
/// 身份，不带色就分不出「重点」和「需复习」。
class _BookTagRow extends StatefulWidget {
  const _BookTagRow({
    required this.name,
    required this.count,
    required this.color,
    required this.on,
    required this.onTap,
  });

  final String name;
  final int count;
  final int color;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_BookTagRow> createState() => _BookTagRowState();
}

class _BookTagRowState extends State<_BookTagRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = widget.on ? t.accent2 : (_hover ? t.text : t.muted);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: ValueKey<String>('libtag:${widget.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 28,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: widget.on ? t.active : (_hover ? t.hover : null),
            borderRadius: NRadius.r7,
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: Color(widget.color), borderRadius: NRadius.r5),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: fg,
                    fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              Text(widget.count.toString(), style: TextStyle(fontSize: 10.5, color: t.faint)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Seg extends StatelessWidget {
  const _Seg({required this.grid, required this.onPick});

  final bool grid;
  final ValueChanged<bool> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    Widget one(bool g, NIc ic, String tip) {
      final bool on = g == grid;
      return Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 420),
        child: GestureDetector(
          onTap: () => onPick(g),
          child: Container(
            width: 28,
            height: 26,
            decoration: BoxDecoration(
              color: on ? t.panel : Colors.transparent,
              borderRadius: NRadius.r5,
            ),
            child: Center(child: NIcon(ic, size: 13, color: on ? t.accent2 : t.faint)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.panel2,
        borderRadius: NRadius.r6,
        border: Border.all(color: t.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[one(true, NIc.grid, '封面视图'), one(false, NIc.list, '列表视图')],
      ),
    );
  }
}

class _Checkbox extends StatelessWidget {
  const _Checkbox({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      width: 15,
      height: 15,
      decoration: BoxDecoration(
        color: on ? t.accent : Colors.transparent,
        borderRadius: NRadius.r5,
        border: Border.all(color: on ? t.accent : t.line2),
      ),
      child: on ? NIcon(NIc.check, size: 10, color: t.panel) : null,
    );
  }
}

class _WinBtn extends StatefulWidget {
  const _WinBtn({required this.ic, required this.onTap, this.tooltip});

  final NIc ic;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Widget btn = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 26,
          height: 26,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: _hover ? t.hover : Colors.transparent,
            borderRadius: NRadius.r5,
          ),
          child: Center(child: NIcon(widget.ic, size: 14, color: _hover ? t.text : t.muted)),
        ),
      ),
    );
    return widget.tooltip == null
        ? btn
        : Tooltip(
            message: widget.tooltip!,
            waitDuration: const Duration(milliseconds: 420),
            child: btn,
          );
  }
}
