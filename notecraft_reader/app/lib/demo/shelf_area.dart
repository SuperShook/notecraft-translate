// Notecraft · 书架区（上下两格 + 可调节的 bar）
//
// 版面：文件夹与书各占一格，中间一条可以拖、可以点着互换的 bar。
//
//   ┌ 面包屑：书架 › 政治 / 历史                      [添加书籍] ┐
//   ├───────────────────────────────────────────────────────────┤
//   │ 文件夹  6 个                                    [网格|列表] │
//   │  ┌────┐┌────┐┌────┐┌────┐┌────┐┌────┐┌────┐               │  ← 上格
//   │  └────┘└────┘└────┘└────┘└────┘└────┘└────┘               │
//   ├═══════════ 拖动改比例 · 点 ⇅ 上下互换 ════════════════════┤  ← _MidBar
//   │ 尚未归纳的书  4 本                              [网格|列表] │
//   │  全部 16 · 最近在读 10 · 未读 3 · …   ⇅ 记忆位置            │  ← 下格
//   │  ┌────┐┌────┐┌────┐┌────┐┌────┐┌────┐┌────┐               │
//   │  └────┘└────┘└────┘└────┘└────┘└────┘└────┘               │
//   └───────────────────────────────────────────────────────────┘
//
// 几条来自需求的决定：
//   1. 文件夹与书**各占一格、各自滚动**（不再是一页到底共用一层滚动）。
//      理由：文件夹多了以后，一页到底要滚很久才看得到书；分格之后两边
//      都能独立定位，中间还可以拖出想要的占比。
//   2. 中间那条 bar 有三件事：拖拽改上下比例、点 ⇅ 把两格上下互换、
//      双击回到默认比例（0.42）。互换只换显示位置，不改数据。
//   3. 「尚未归纳的书」自成一个文件夹（inbox），图标与普通文件夹不同（收件匣），
//      跟「全部书籍」一样是系统项，不能改名、不能换图标。
//   4. 每个用户建的文件夹都可以换图标 —— 右键、长按、或者悬停时点右上角小按钮，
//      都会展开 _IconPicker 那条内联调色板。
//   5. 文件夹那一格、书那一格**各自**有网格/列表两种视图。
//   6. 文件夹列表是**多列**的：由可用宽度决定摆几列（最少每列 268），
//      列表里右侧还有空位就顺带显示「上次打开日期」，挤不下就把日期
//      收进 tooltip。
//   7. 点文件夹 → 书那一格变成那个文件夹里的书；文件夹一格自己始终在，
//      不做「下钻就把文件夹藏起来」。

import 'dart:async';

import 'package:flutter/material.dart';
// 拖笔记本读 Ctrl：同一次拖动，按着修饰键是「复制归属」，松着是「移动」。
import 'package:flutter/services.dart';
// kInboxFolderId：三个系统文件夹里唯一收笔记本的那一格（见 library_data 的 kSystemFolderOrder）。
import 'package:notecraft_core/notecraft_core.dart';

import 'detail_window.dart';
import 'drag_bus.dart';
import 'folder_picker.dart';
import 'item_menu.dart';
import 'library_data.dart';
import 'library_window.dart';
import 'shell.dart';
import 'tokens.dart';
import 'widgets.dart';

class ShelfArea extends StatefulWidget {
  const ShelfArea({
    super.key,
    required this.onGoArea,
    this.onOpenBook,
    this.initialFolder,
    this.initialGrid,
  });

  final ValueChanged<StartupArea> onGoArea;

  /// 点一本书 → 打开阅读器。由外壳（app_shell）接上，书架自己不知道
  /// 阅读器长什么样，只负责「用户点了哪一本」。
  final ValueChanged<Nb>? onOpenBook;

  /// 初始文件夹；不传就看网址参数 `?folder=<id>`。截图验证用。
  final String? initialFolder;

  /// 初始视图（true=网格）；不传就看网址参数 `?view=list`。截图验证用。
  final bool? initialGrid;

  @override
  State<ShelfArea> createState() => _ShelfAreaState();
}

class _ShelfAreaState extends State<ShelfArea> {
  late ShelfFilter _filter;

  /// 书那一节的视图：true = 网格
  late bool _bookGrid;

  /// 文件夹那一节的视图：true = 网格（小方卡）
  bool _folderGrid = true;

  /// 正在改图标的文件夹 id；null = 没在改
  String? _editing;

  /// 「加载更多」展开前先只显示这么几本
  static const int _pageSize = 12;
  bool _allLoaded = false;

  /// 上下两格的分割比例：上格占多高（0–1）。拖中间那条 bar 改它。
  ///
  /// 0.42 是默认值：文件夹通常只有几行，书要多留些地方。双击 bar 回到这里。
  double _split = _defaultSplit;
  static const double _defaultSplit = 0.42;

  /// true = 文件夹在上、书在下（默认）；false = 换过来。
  /// 只影响显示位置，不动任何数据。
  bool _foldersFirst = true;

  /// 拖动 bar 时的临时比例；null = 没在拖。
  ///
  /// 拖动期间**只改这个值**，松手才写回 [_split]。原因：拖动每帧都
  /// setState，如果每帧都重建两格里的滚动视图，手势会跟着卡。
  double? _dragSplit;

  /// 正在拖 bar —— 用来把高度约束信息带进手势回调。
  ///
  /// 34 = 胶囊里那个 28 的格子 + 上下各 1px 内边距 + 上下各 1px 描边。
  /// 原来是 20：鼠标勉强能抓、pad 上点不中。改这个值要回头确认
  /// [_MidBarState.build] 里那个 SizedBox 的高度跟着改（两处必须同值）。
  static const double _barH = 34;

  /// 每格最矮多少，防止拖到看不见。
  static const double _minPaneH = 92;

  @override
  void initState() {
    super.initState();
    // 网址参数只为「自动截图验证」存在：Flutter web 把界面画在 canvas 上，
    // 没有可点的 DOM 节点，只能靠入参把界面直接摆到想要的状态。
    final q = Uri.base.queryParameters;
    _filter = ShelfFilter(folderId: widget.initialFolder ?? q['folder'] ?? 'all');
    _bookGrid = widget.initialGrid ?? (q['view'] != 'list');
    _folderGrid = q['fview'] != 'list';
    final double? s = double.tryParse(q['split'] ?? '');
    if (s != null) _split = s.clamp(0.15, 0.85);
    if (q['order'] == 'books') _foldersFirst = false;
    // ?pin=folder:physics,book:系统之美 —— 给截图用。
    // 置顶状态平时靠右键菜单改，改完是内存态，截图脚本点不出来（见
    // `tools/cdp_batch3.mjs` 里为什么放弃按坐标点击），所以留一个入参
    // 把界面直接摆到「有东西被置顶」的样子，好核对图钉角标。
    for (final String item in (q['pin'] ?? '').split(',')) {
      final String k = item.trim();
      final int sep = k.indexOf(':');
      if (sep <= 0) continue;
      final String kind = k.substring(0, sep);
      final String name = k.substring(sep + 1);
      if (kind == 'folder') {
        for (final NbFolder f in kFolders) {
          if (f.id == name && !f.pinned) togglePinFolder(f);
        }
      } else if (kind == 'book') {
        for (final Nb b in kBooks) {
          if (b.title == name && !b.pinned) togglePinBook(b);
        }
      }
    }
    // ?tag=重点 —— 截图验证用：直接摆到「按这个标签筛过」的样子。
    final String? tg = q['tag'];
    if (tg != null && tg.isNotEmpty) {
      _filter = _filter.copyWith(tag: tg);
    }
    // 左栏点标签、标签窗点笔记本都会经过这里。
    //
    // 自己消费完立刻清回 null：书架在别的时机重建时不该被同一个请求
    // 反复筛住 —— 那样用户点过「清空筛选」，一换视图它又自己筛上了。
    shelfTagRequest.addListener(_onTagRequest);
    if (shelfTagRequest.value != null) {
      final String? pending = shelfTagRequest.value;
      shelfTagRequest.value = null;
      if (pending != null) _filter = _filter.copyWith(tag: pending);
    }
  }

  /// 有人请求「按某标签筛」。
  ///
  /// 用一次性请求（读完就清）而不是让书架长期订阅某个「当前标签」：
  /// 否则书架自己改筛选（点 chip 取消、点文件夹）之后，那个外部状态
  /// 还挂着旧值，下一次重建会把它重新盖回来 —— 用户会觉得「取消不掉」。
  void _onTagRequest() {
    final String? tag = shelfTagRequest.value;
    shelfTagRequest.value = null;
    if (tag == null || !mounted) return;
    setState(() {
      // 切到「全部笔记本」再看这个标签：用户点左栏标签时的意图是
      // 「带这个标签的那几本」，而不是「当前文件夹里带这个标签的那几本」。
      _filter = _filter.copyWith(folderId: 'all', tag: tag, stars: null, quick: 0);
      _allLoaded = false;
    });
  }

  @override
  void dispose() {
    shelfTagRequest.removeListener(_onTagRequest);
    super.dispose();
  }

  /// 这个文件夹当前显示哪个图标（用户改过就用改过的）。
  NIc _iconOf(NbFolder f) => folderIconOf(f);

  List<Nb> get _books {
    final List<Nb> list = _filter.apply();
    if (_allLoaded) return list;
    return list.take(_pageSize).toList();
  }

  int get _total => _filter.apply().length;

  String get _selectedFolder => _filter.folderId ?? 'all';

  String get _bookPaneTitle {
    final String id = _selectedFolder;
    if (id == 'all') return '全部笔记本';
    return kFolders.firstWhere((NbFolder f) => f.id == id).name;
  }

  /// 文件夹格现在列的是哪一层：null = 根层。
  ///
  /// 系统文件夹（「所有笔记本」「最近使用的笔记本」）不是容器、是一条按规则
  /// 现算的视图，它们自己就住在根层 —— 站在它们上面时文件夹格照样列根层。
  String? get _folderLayer {
    final String? id = _filter.folderId;
    if (id == null || id == 'all') return null;
    final int i = kFolders.indexWhere((NbFolder f) => f.id == id);
    if (i < 0) return null;
    return kFolders[i].isSystem ? null : id;
  }

  // ── 拖拽落位 ──────────────────────────────────────────────────
  //
  // 两条硬规矩：
  //   1. 落位前先把排序切回「记忆位置」（sortMode chip + sort 0）。别的排序
  //      方案下屏幕上根本不看 List 的下标，拖完顺序一点变化都没有，用户只会
  //      以为又坏了。
  //   2. 落位按「相对目标项」交给 library_data.dart 的 moveFolderTo /
  //      moveNotebookTo —— 现在显示的可能只是筛完的子集，用绝对下标会插错。

  /// 文件夹：把 [srcId] 插到 [targetId] 的前 / 后。
  void _dropFolder(String srcId, String targetId, bool before) {
    setState(() {
      // 落位就切回「记忆位置」：按别的方案排着的时候，表里的下标变了、
      // 显示仍按方案排，用户会以为拖了没反应。没落成（false）就不动筛选。
      if (moveFolderTo(srcId, targetId, before: before)) {
        _filter = _filter.copyWith(sortMode: 'chip', sort: 0);
      }
    });
  }

  /// 拖到系统文件夹身上：排到全部系统文件夹之后（也就是普通文件夹的最前头）。
  void _dropFolderAfterSystem(String srcId) {
    NbFolder? lastSystem;
    for (final NbFolder f in sortedFolders(0, parentId: _folderLayer)) {
      if (f.isSystem) lastSystem = f;
    }
    if (lastSystem == null) return;
    _dropFolder(srcId, lastSystem.id, false);
  }

  /// 笔记本：把 [srcId] 插到 [targetId] 的前 / 后。
  void _dropBook(String srcId, String targetId, bool before) {
    setState(() {
      if (moveNotebookTo(srcId, targetId, before: before)) {
        _filter = _filter.copyWith(sortMode: 'chip', sort: 0);
      }
    });
  }

  /// 落在文件夹卡的中间：把被拖的东西**放进**这一格。
  ///
  /// 文件夹是换父级。笔记本是改归属 —— 默认**移动**（先移出旧的，结果 = 只属于
  /// 这一格），按住 Ctrl 才是**复制归属**（旧的一条都不动，两处都有）。
  /// 拖到「未被收录的笔记本」那张卡是第三种：移出全部归属。
  ///
  /// 修饰键在**动作发生的这一刻**读，不缓存：用户可能拖着拖着才按下 Ctrl。
  /// core 会拒掉成环、系统项、以及「本来就挂在这儿」—— 被拒时什么都不做：
  /// 那不是错误，是「这样放没有意义」（这种落点在 _acceptsSide 里已经不亮）。
  void _dropInto(_DragItem data, String targetId) {
    setState(() {
      final bool ok = data.kind == _DragKind.folder
          ? moveFolderInto(data.id, targetId)
          : _dropNotebookInto(data.id, targetId);
      if (ok) _filter = _filter.copyWith(sortMode: 'chip', sort: 0);
    });
  }

  /// 笔记本落进 [targetId] 这一格时到底改什么。
  bool _dropNotebookInto(String notebookId, String targetId) {
    // 「未被收录的笔记本」是三个系统文件夹里唯一收笔记本的一个：它不是容器，
    // 但它**代表**「不属于任何文件夹」这一态，收下 = 把归属全摘掉。
    // Ctrl 在这里不改变语义：移出没有「复制」可言。
    if (targetId == kInboxFolderId) return clearNotebookFolders(notebookId);
    return HardwareKeyboard.instance.isControlPressed
        ? copyNotebookToFolder(notebookId, targetId)
        : moveNotebookToFolder(notebookId, targetId);
  }

  void _openFolder(String id) {
    setState(() {
      _filter = _filter.copyWith(folderId: id, tag: null, stars: null, quick: 0);
      _allLoaded = false;
      // 换了文件夹就把图标调色板收起来，省得两件事叠在一起
      _editing = null;
    });
  }

  void _setFilter(ShelfFilter f) {
    setState(() {
      _filter = f;
      _allLoaded = false;
    });
  }

  /// 点书。外壳给回调就交出去（打开阅读器），没给就什么都不做 ——
  /// 单独跑书架做截图验证时就是后面这种情形，不能因此崩掉。
  void _openBook(Nb b) => widget.onOpenBook?.call(b);

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final l = Layout.of(c);
        // 版式：面包屑 → 上下两格（文件夹 / 书），中间一条可拖的 bar。
        // 两格各自滚动：拖 bar 只改各自高度，互不干扰；哪一格在自己的
        // 框里滚，另一格就待在原地，找东西时视野不跟着乱跑。
        return Container(
          color: t.bg,
          child: Column(
            children: <Widget>[
              _CrumbBar(
                layout: l,
                filter: _filter,
                onHome: () => _setFilter(const ShelfFilter(folderId: 'all')),
                onCrumb: _onCrumb,
                onAddFolder: _newFolder,
                onAddNotebook: _newNotebook,
                onOpenLibrary: _openLibrary,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints inner) =>
                      _workbench(l, t, inner.maxHeight),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── 上下两格 + 中间那条 bar ──────────────────────────────────
  Widget _workbench(Layout l, NoteTokens t, double h) {
    // 两格分掉 bar 之外的全部高度
    final double avail = (h - _barH).clamp(_minPaneH * 2, double.infinity);
    // 拖动中是临时比例，松手才写回 _split —— 见 _dragSplit 的注释
    final double topPx = (avail * (_dragSplit ?? _split)).clamp(_minPaneH, avail - _minPaneH);
    final double bottomPx = avail - topPx;

    final Widget folders = _pane(l, t, _foldersFirst ? topPx : bottomPx, folders: true);
    final Widget books = _pane(l, t, _foldersFirst ? bottomPx : topPx, folders: false);

    return Column(
      children: <Widget>[
        if (_foldersFirst) folders else books,
        _MidBar(
          layout: l,
          foldersFirst: _foldersFirst,
          dragging: _dragSplit != null,
          onSwap: () => setState(() => _foldersFirst = !_foldersFirst),
          onDrag: (double dy) => _dragBy(dy, avail),
          onDragEnd: () => setState(() {
            if (_dragSplit != null) _split = _dragSplit!;
            _dragSplit = null;
          }),
          onReset: () => setState(() {
            _split = _defaultSplit;
            _dragSplit = null;
          }),
        ),
        if (_foldersFirst) books else folders,
      ],
    );
  }

  /// 拖 bar。把位移按像素换算成比例 —— 用像素算才能精确夹在
  /// 「每格至少 92 高」的边界上，直接对比例加减会随窗口高度变松紧。
  void _dragBy(double dy, double avail) {
    final double base = _dragSplit ?? _split;
    final double topPx = (avail * base + dy).clamp(_minPaneH, avail - _minPaneH);
    setState(() => _dragSplit = topPx / avail);
  }

  /// 一格：表头固定在上面，内容在自己框里滚。
  Widget _pane(Layout l, NoteTokens t, double h, {required bool folders}) {
    return SizedBox(
      height: h,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          folders ? _foldersHead(l, t) : _booksHead(l, t),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: l.isCompact ? 12 : 18),
              child: folders ? _foldersBody(l, t) : _booksBody(l, t),
            ),
          ),
        ],
      ),
    );
  }

  // ── 文件夹这一格 ──────────────────────────────────────────────
  Widget _foldersHead(Layout l, NoteTokens t) {
    return _PaneHead(
      layout: l,
      title: '文件夹',
      sub: '${kFolders.length} 个',
      hint: l.isCompact ? null : '点一个看它里的笔记本 · 右键更多操作',
      trailing: <Widget>[
        // 排序在左、视图切换在右 —— 和书籍那一格同一个位次。
        //
        // 只列两项：sortedFolders 只认两路（sort==1 按名字，其余一律手动
        // 顺序），把「加入时间 / 上次阅读 / 星级」列出来点了不会有任何反应。
        _SortIconButton(
          key: const ValueKey<String>('folders-sort-head'),
          filter: _filter,
          onFilter: _setFilter,
          only: const <int>[0, 1],
          footer: '系统文件夹与置顶的始终最前',
        ),
        _ViewSeg(
          grid: _folderGrid,
          onView: (bool v) => setState(() => _folderGrid = v),
          gridTip: '文件夹网格排列',
          listTip: '文件夹列表排列',
        ),
      ],
    );
  }

  Widget _foldersBody(Layout l, NoteTokens t) {
    // 当前这一层的子文件夹（不是永远根层）—— 父文件夹里除了直属笔记本，
    // 陈列的就是这些卡片。
    final List<NbFolder> folders = sortedFolders(_filter.sort, parentId: _folderLayer);
    // 正在改图标的那个文件夹（如果它还在当前排序结果里）。
    // `_editing` 存的是 id 而不是对象 —— 文件夹被置顶/重排之后，
    // 光比较对象会认不出来。
    NbFolder? editing;
    if (_editing != null) {
      for (final NbFolder f in folders) {
        if (f.id == _editing) editing = f;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (editing != null)
          _IconPicker(
            folder: editing,
            current: _iconOf(editing),
            onPick: (NIc ic) => setState(() => setFolderIcon(editing!.id, ic)),
            onClose: () => setState(() => _editing = null),
          ),
        if (_folderGrid)
          _FolderGrid(
            layout: l,
            folders: folders,
            selected: _selectedFolder,
            editing: _editing,
            onOpen: _openFolder,
            onEdit: (String id) => setState(() => _editing = id),
            onMenu: _folderMenu,
            onAdd: _newFolder,
            onReorder: _dropFolder,
            onSink: _dropFolderAfterSystem,
            onInto: _dropInto,
          )
        else
          _FolderList(
            layout: l,
            folders: folders,
            selected: _selectedFolder,
            editing: _editing,
            onOpen: _openFolder,
            onEdit: (String id) => setState(() => _editing = id),
            onMenu: _folderMenu,
            onAdd: _newFolder,
            onReorder: _dropFolder,
            onSink: _dropFolderAfterSystem,
            onInto: _dropInto,
          ),
      ],
    );
  }

  // ── 书这一格 ──────────────────────────────────────────────────
  Widget _booksHead(Layout l, NoteTokens t) {
    return _PaneHead(
      layout: l,
      title: _bookPaneTitle,
      sub: '$_total 本',
      trailing: <Widget>[
        _SortIconButton(
          key: const ValueKey<String>('books-sort-head'),
          filter: _filter,
          onFilter: _setFilter,
          footer: '置顶的项始终排在最前',
        ),
        _ViewSeg(
          grid: _bookGrid,
          // 切回封面视图时把排序权交还给右上角控件。
          //
          // 面板上没有列头了，可 `sortMode` 还停在 'col' 的话，顺序就由
          // 一个此刻根本看不见的列决定 —— 用户看到一堆封面按「创建日期
          // 倒序」排着，却找不到任何地方显示这件事，只能以为排序坏了。
          // 列表按列排、封面按控件排，各自有各自的入口，切过来就归位。
          onView: (bool v) => setState(() {
            _bookGrid = v;
            if (v && !_filter.byChip) {
              _filter = _filter.useChip();
            }
          }),
          gridTip: '书籍网格排列',
          listTip: '书籍列表排列',
        ),
      ],
    );
  }

  Widget _booksBody(Layout l, NoteTokens t) {
    final List<Nb> books = _books;
    return Padding(
      padding: EdgeInsets.fromLTRB(l.pad, 10, l.pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _Tools(layout: l, filter: _filter, onFilter: _setFilter),
          const SizedBox(height: 12),
          if (books.isEmpty)
            // 空的时候**也要有那张加号卡**。原来这里只放一句「这里还没有
            // 笔记本」，于是「新建笔记本」唯一入口在右上角 —— 用户点进一个
            // 空文件夹，眼前最自然的那个位置（第一格）是空的，得回头去屏幕
            // 另一头找按钮。空文件夹恰恰是最想往里加东西的地方。
            //
            // 工具条上有条件时不放：那时「没有笔记本」是筛出来的结果，不是
            // 真的空，摆一张加号卡会让人以为「建一个就能出现在当前筛选里」。
            //
            // 判据是 byFilter 而不是 hasAny：**选中的文件夹不算筛选**。空文件夹
            // 恰恰是最想往里加东西的地方，按 hasAny 判会把加号卡吞掉，用户只能
            // 回头去屏幕另一头的右上角找按钮。
            if (_filter.byFilter)
              const NEmpty(ic: NIc.notebook, title: '这个筛选下没有笔记本', hint: '换个筛选条件，或者清空筛选')
            else if (_bookGrid)
              _BookGrid(
                books: const <Nb>[],
                layout: l,
                onOpen: _openBook,
                onMenu: _bookMenu,
                onRating: _editRating,
                onTags: _editTags,
                onAdd: _newNotebook,
                onReorder: _dropBook,
              )
            else
              _BookList(
                books: const <Nb>[],
                layout: l,
                onOpen: _openBook,
                onMenu: _bookMenu,
                onRating: _editRating,
                onTags: _editTags,
                onAdd: _newNotebook,
                onReorder: _dropBook,
                filter: _filter,
                onFilter: _setFilter,
              )
          else if (_bookGrid)
            _BookGrid(
              books: books,
              layout: l,
              onOpen: _openBook,
              onMenu: _bookMenu,
              onRating: _editRating,
              onTags: _editTags,
              onAdd: _newNotebook,
              onReorder: _dropBook,
            )
          else
            // 列表视图不加加号行（除非是空的 —— 那一格由 _BookList 自己补）。
            // 一排 38px 的行里塞一条虚线「新建笔记本」，会和「点行选中」抢命中区，
            // 而列表本来就是拿来横扫、不是拿来建东西的。
            _BookList(
              books: books,
              layout: l,
              onOpen: _openBook,
              onMenu: _bookMenu,
              onRating: _editRating,
              onTags: _editTags,
              onAdd: _newNotebook,
              onReorder: _dropBook,
              filter: _filter,
              onFilter: _setFilter,
            ),
          const SizedBox(height: 16),
          _Footer(
            shown: books.length,
            total: _total,
            folderId: _filter.folderId,
            expanded: _allLoaded,
            onMore: () => setState(() => _allLoaded = !_allLoaded),
          ),
        ],
      ),
    );
  }

  // ── 右键菜单 ──────────────────────────────────────────────────

  /// 文件夹的右键菜单。返回的只是「用户点了哪一项」，
  /// 具体怎么改数据在这一层做 —— 菜单自己不知道排序规则与置顶规则。
  Future<void> _folderMenu(NbFolder f, Offset at) async {
    final List<NbFolder> shown = sortedFolders(_filter.sort, parentId: _folderLayer);
    final ItemAction? a = await showItemMenu(
      context,
      at: at,
      isBook: false,
      pinned: folderPinned(f),
      autoOpen: false,
      // 系统文件夹的顺序是规则算出来的（系统在前 + 自定义顺序），
      // 菜单里留着「上移一位 / 下移一位」只会让人点一下、什么也没发生，
      // 然后以为坏了。不给它这两项。
      canReorder: !f.isSystem,
    );
    if (a == null || !mounted) return;
    if (a == ItemAction.detail) {
      // 开窗不碰任何数据，也不改这一层要重画的东西（浮层自己听 detailWindows），
      // 所以提前返回，不把它塞进下面的 setState。
      openFolderDetail(f);
      return;
    }
    setState(() {
      switch (a) {
        case ItemAction.open:
          _openFolder(f.id);
        case ItemAction.pin:
          togglePinFolder(f);
        case ItemAction.moveUp:
          moveFolderIn(shown, f, -1);
        case ItemAction.moveDown:
          moveFolderIn(shown, f, 1);
        case ItemAction.addTag:
        case ItemAction.setRating:
        case ItemAction.autoOpen:
        case ItemAction.moveToFolder:
        case ItemAction.copyToFolder:
        // 上面已经提前返回了；后两项菜单里没给文件夹（文件夹没有「同时属于
        // 两个文件夹」这回事）。列在这里只是为了让 switch 对枚举穷尽。
        case ItemAction.detail:
        case ItemAction.openLocation:
        case ItemAction.export:
        case ItemAction.share:
        case ItemAction.sync:
        case ItemAction.delete:
          // 这些对文件夹还没有实现：演示阶段只做界面，不真删东西。
          break;
      }
    });
  }

  /// 「详细信息」：文件夹的。
  ///
  /// 名字按调用点写、没带下划线：这个动作迟早要给列表视图、拖拽浮层复用，
  /// 到时候它们不该为了调它去改可见性。
  ///
  /// 这里只负责「喊一声」，窗口长什么样、画在哪、能开几个，全由
  /// [DetailWindows] + [DetailLayer] 决定 —— 书架不需要认识浮层。
  void openFolderDetail(NbFolder f) => detailWindows.openFolder(f);

  /// 书的右键菜单。
  Future<void> _bookMenu(Nb b, Offset at) async {
    final List<Nb> shown = _filter.apply();
    final ItemAction? a = await showItemMenu(
      context,
      at: at,
      isBook: true,
      pinned: bookPinned(b),
      autoOpen: autoOpenOf(b),
      canReorder: true,
    );
    if (a == null || !mounted) return;

    // 两个编辑窗要先 await 出结果，再统一 setState：
    // 放在 setState 里面 await 会让「弹窗期间」这一次 rebuild 白做一遍。
    if (a == ItemAction.setRating) {
      final int? r = await showStarEditor(context, title: b.title, rating: ratingOf(b));
      if (r == null || !mounted) return;
      setState(() => setRating(b, r));
      return;
    }
    if (a == ItemAction.addTag) {
      final List<String>? tags = await showTagEditor(context, title: b.title, tags: tagsOf(b));
      if (tags == null || !mounted) return;
      setState(() => setTags(b, tags));
      return;
    }
    if (a == ItemAction.moveToFolder || a == ItemAction.copyToFolder) {
      final bool move = a == ItemAction.moveToFolder;
      // 「复制到文件夹…」不给「不放进任何文件夹」这一档：复制动作的目的地必须是
      // 一个真文件夹，选「哪儿都不放」等于什么都没做（那一行会一直在，点了却
      // 什么都不发生）。移动则相反 —— 「移出所有文件夹」是个真动作。
      final FolderPick r = await showFolderPicker(
        context,
        title: move ? '移动到文件夹…' : '复制到文件夹…',
        allowNone: move,
      );
      if (!r.picked || !mounted) return;
      final String? id = r.folderId;
      late final bool ok;
      setState(() {
        ok = id == null
            ? clearNotebookFolders(b.id)
            : move
            ? moveNotebookToFolder(b.id, id)
            : copyNotebookToFolder(b.id, id);
      });
      if (id == null) {
        _say(ok, '已把「${b.title}」移出所有文件夹', '「${b.title}」本来就不在任何文件夹里');
      } else {
        final String name = _folderNameOf(id);
        _say(ok, move ? '已移动到「$name」' : '已复制到「$name」', '已经在「$name」里了');
      }
      return;
    }
    if (a == ItemAction.detail) {
      _openBookDetail(b);
      return;
    }

    setState(() {
      switch (a) {
        case ItemAction.open:
          _openBook(b);
        case ItemAction.pin:
          togglePinBook(b);
        case ItemAction.autoOpen:
          toggleAutoOpen(b);
        case ItemAction.moveUp:
          moveBookIn(shown, b, -1);
        case ItemAction.moveDown:
          moveBookIn(shown, b, 1);
        case ItemAction.openLocation:
        case ItemAction.export:
        case ItemAction.share:
        case ItemAction.sync:
        case ItemAction.delete:
          // 演示阶段只做界面：这些动作先留空。
          break;
        case ItemAction.addTag:
        case ItemAction.setRating:
        case ItemAction.moveToFolder:
        case ItemAction.copyToFolder:
        // 上面已经提前返回了；列在这里只是为了让 switch 对枚举穷尽。
        case ItemAction.detail:
          break;
      }
    });
  }

  /// 归属那类动作的结果播报：变了与「没变化」各一句。
  ///
  /// 没变化也要说 —— 用户点了菜单、又挑了文件夹，界面上却纹丝不动的话，他只能
  /// 以为坏了；「已经在里面了」才是把这件事解释清楚的那句话。
  void _say(bool changed, String done, String same) => showToast(context, changed ? done : same);

  /// 文件夹名，只给提示文案用。认不出就退回空串 —— 一条提示不值得为它崩。
  String _folderNameOf(String id) {
    for (final NbFolder f in kFolders) {
      if (f.id == id) return f.name;
    }
    return '';
  }

  /// 「详细信息」：书籍的。
  ///
  /// 和文件夹那条一样，只喊一声 —— 具体的窗口由 [DetailWindows] 管。
  /// 之所以写成方法而不是把 `detailWindows.openBook(b)` 直接塞进 switch：
  /// 网格卡、列表行、预览缩略图三处都要开它，留一个口子将来好统一加东西。
  void _openBookDetail(Nb b) => detailWindows.openBook(b);

  /// 列表视图里点星级那一格：直接弹评分窗。
  Future<void> _editRating(Nb b) async {
    final int? r = await showStarEditor(context, title: b.title, rating: ratingOf(b));
    if (r == null || !mounted) return;
    setState(() => setRating(b, r));
  }

  /// 列表视图里点标签那一格：弹标签编辑窗。
  Future<void> _editTags(Nb b) async {
    final List<String>? tags = await showTagEditor(context, title: b.title, tags: tagsOf(b));
    if (tags == null || !mounted) return;
    setState(() => setTags(b, tags));
  }

  /// 点面包屑的某一节：那一节自己带着「点了回到哪个筛选状态」。
  ///
  /// 不能用「第几节」这种下标分派：文件夹一旦能嵌套，链的长度就是变的 ——
  /// 同一个下标昨天指根层那个文件夹、今天指它的某个子文件夹，「往回退一节」
  /// 会退到用户没点过的地方。
  void _onCrumb(ShelfFilter f) => _setFilter(f);

  // ── 面包屑右边那三个按钮 ──────────────────────────────────────

  /// 新建文件夹。
  ///
  /// 建完**立刻把图标调色板打开** —— 新文件夹默认是灰的、名字是「未命名文件夹」，
  /// 不马上给个机会改，用户回头就得自己找「换图标」藏在哪。
  Future<void> _newFolder() async {
    final String? name = await showTextPrompt(
      context,
      title: '新建文件夹',
      subtitle: '文件夹只收纳笔记本；删掉它也不会动任何一本笔记本',
      hint: '例如：政治 / 历史',
      confirmLabel: '新建',
    );
    if (name == null || !mounted) return;
    // 建在**当前所在的这一层**里：在哪个格子里点「新建」，东西就该出现在
    // 眼前这个格子里（和新建笔记本同一条理由）。
    final NbFolder f = createFolder(name, parentId: _folderLayer);
    setState(() => _editing = f.id);
  }

  /// 新建笔记本。
  ///
  /// 走「先选书、再建本」的顺序：空笔记本在书架上是张纯色卡，什么也点不开，
  /// 先选好书至少让它一落地就是能读的。取消选书就什么都不建 —— 这里刻意
  /// 不建空本子，否则「离开书架就自动消失」那条规则会让人白建一次。
  Future<void> _newNotebook() async {
    // 建在**当前所在的文件夹**里，而不是无条件放进「全部笔记本」。
    //
    // 用户在某个文件夹里点「新建」，期待的是「它出现在我眼前这个格子里」。
    // 建到别处会变成最难解释的一种失败：数量 +1 了，可当前这一屏什么都没
    // 多出来，用户以为没建成，再点一次，于是多出两个看不见的本子。
    //
    // 系统文件夹不当归属地 —— 它不是容器，是一条**按规则现算的视图**
    // （「最近使用的笔记本」「所有笔记本」都是），塞进去明天就自己漂走了。
    // 判据就是 NbFolder.isSystem，不再逐个 id 点名：以后再加系统文件夹也不用
    // 回来补一行。「未被收录」那一屏里建的本子本来就不归属任何文件夹，
    // 正好落回它 —— 那是**对的**，不用特判。
    final String? into = _filter.folderId;
    final bool assignable =
        into != null && kFolders.any((NbFolder f) => f.id == into && !f.isSystem);

    libraryWindow.show(
      mode: LibraryMode.pick,
      title: '选择要加入新笔记本的书',
      onPicked: (List<String> ids) {
        if (!mounted) return;
        // 第一本成为主力书 —— 选书时第一本就在最前面，与用户看到的顺序一致。
        final Nb nb = createNotebook(bookIds: ids, folderIds: assignable ? <String>[into] : null);
        setState(() {
          // ★ 只清标签/星级/快捷档这几个筛选，**不动 folderId**：
          // 新建的本子就在当前文件夹里，把它留在屏幕上才看得见成果。
          _filter = _filter.copyWith(tag: null, stars: null, quick: 0);
          _allLoaded = false;
        });
        final String where = assignable
            ? '，放在「${kFolders.firstWhere((NbFolder f) => f.id == into).name}」'
            : '';
        showToast(context, '已新建笔记本「${nb.title}」$where · 主力书是《${nb.primary?.title ?? ''}》');
      },
    );
  }

  /// 打开书籍库（浏览管理）。
  void _openLibrary() {
    libraryWindow.show(mode: LibraryMode.browse, title: '书籍库', onPicked: (List<String> _) {});
  }
}

/// 格头左右的内边距（_PaneHead 用）。
///
/// mid bar 那两枚胶囊的右边缘要跟格头的按钮对齐 —— 这个数字只有这一处，
/// 两边都读它，才不会改了一边忘了另一边。
double _paneHeadPad(Layout l) => l.isCompact ? 8 : 12;

/// _PaneHead 在最后一项 trailing 之后又补的一段间距。
///
/// 胶囊要对齐的是**按钮的右边缘**（不是格头的内边距），所以也要补上它。
const double _kPaneTrailGap = 8;

/// 格子之间的空隙归谁。
///
/// 「让空隙也能落位」只能靠**让格子盒子本身包含空隙**：命中测试在每一层祖先上
/// 都会先判 `_size.contains(position)`（RenderBox.hitTest），所以 Stack + 负边距
/// 把子节点撑大没用 —— 撑不出祖先的盒子。文件夹网格还严一层：
/// `RenderSliverGrid.hitTestChildren` 先按**不含 spacing** 的格子范围预检，落在
/// spacing 上的点连子节点都不会试。所以四个容器一律 `spacing: 0`，把空隙并进
/// 每格的内边距里（Wrap / Column 不做这层预检，同样处理即可）。
const double _gridGap = 12;

/// Wrap 的浮点坑：同一轮里累计宽度只要比可用宽度大哪怕 1e-13，最后一项就会被挤
/// 到下一轮，整排错位。每格宽度减掉这一点点，肉眼看不出来。
const double _wrapFit = 0.01;

/// 点卡片上那枚小按钮时的菜单锚点：取按钮自己的**左下角**（全局坐标）。
///
/// item_menu 把 `at` 当菜单左上角（item_menu.dart:101）。原来传 Offset.zero，
/// 菜单就弹到整个窗口的左上角去了；右键 / 长按那条路传的是指针位置，是对的。
Offset _menuAnchorAt(BuildContext context) {
  final RenderObject? ro = context.findRenderObject();
  if (ro is! RenderBox || !ro.hasSize) return Offset.zero;
  return ro.localToGlobal(Offset(0, ro.size.height));
}

// ── 两格中间那条 bar：拖拽改比例 · 点 ⇅ 上下互换 · 双击复位 ──────
//
// 为什么是一整条可拖的横条而不是一个滚动条式的细滑块：桌面端鼠标容易抓，
// 触摸端手指也不至于点不中；34px 高两种输入下都够。
class _MidBar extends StatefulWidget {
  const _MidBar({
    required this.layout,
    required this.foldersFirst,
    required this.dragging,
    required this.onSwap,
    required this.onDrag,
    required this.onDragEnd,
    required this.onReset,
  });

  final Layout layout;

  /// 当前文件夹在哪一格（true = 上）
  final bool foldersFirst;

  /// 正在拖 —— 用来给整条 bar 上高亮色
  final bool dragging;

  final VoidCallback onSwap;

  /// 手指/鼠标这一帧挪了多少像素（竖直）。上层负责换算成比例。
  final ValueChanged<double> onDrag;

  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<_MidBar> createState() => _MidBarState();
}

class _MidBarState extends State<_MidBar> {
  bool _hover = false;

  /// 一枚胶囊：28 的图标格子 + 上下左右各 1px 内边距 + 1px 描边 = 32，
  /// 圆角给到高度的一半（半圆角，像 pill）。外面这层只负责这圈壳，
  /// 悬停/按下还是走 NIconButton 自己那套。
  Widget _pill(NoteTokens t, {required NIc ic, required String tip, required VoidCallback onTap}) {
    return Tooltip(
      message: tip,
      child: Container(
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: t.panel2,
          border: Border.all(color: t.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: NIconButton(ic: ic, size: 28, tooltip: '', onTap: onTap),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final bool hot = _hover || widget.dragging;
    final Color line = hot ? t.accent : t.line;

    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: SizedBox(
        height: _ShelfAreaState._barH,
        child: Stack(
          children: <Widget>[
            // 线 + 抓手这一层负责「拖动改比例 / 双击复位」。
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (DragUpdateDetails d) => widget.onDrag(d.delta.dy),
                onVerticalDragEnd: (_) => widget.onDragEnd(),
                onVerticalDragCancel: widget.onDragEnd,
                onDoubleTap: widget.onReset,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    // 贯穿的那条线
                    Container(height: 1, color: line),
                    // 中间的抓手胶囊：三颗点，告诉用户「这里可以拖」
                    Container(
                      height: 8,
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        color: hot ? t.accentSoft : t.panel,
                        border: Border.all(color: line),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (int i = 0; i < 3; i++) ...<Widget>[
                            if (i > 0) const SizedBox(width: 3),
                            Container(
                              width: 3,
                              height: 3,
                              decoration: BoxDecoration(
                                color: hot ? t.accent : t.faint,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 右侧：上下互换 + 复位。这两枚**不在**上面那个 GestureDetector 里：
            // 同一条手势链上挂着 onDoubleTap 时，单击要等双击窗口（~300ms）
            // 过期才生效 —— 按钮不能这么钝。各自套一枚半圆角胶囊，右边缘与
            // 书籍格头部那排按钮（_ViewSeg）齐平 —— 靠 _paneHeadPad 对齐。
            Align(
              alignment: Alignment.centerRight,
              // mainAxisSize.min 不能漏：Row 默认撑满整条 bar，那样
              // 这排会被排到最左边，右边缘就对齐不上格头按钮了。
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _pill(
                    t,
                    ic: NIc.swap,
                    tip: widget.foldersFirst ? '把书籍换到上面去' : '把文件夹换到上面去',
                    onTap: widget.onSwap,
                  ),
                  const SizedBox(width: 4),
                  _pill(t, ic: NIc.sliders, tip: '双击这条 bar 也能恢复默认比例', onTap: widget.onReset),
                  // 格头的按钮外面还有 _kPaneTrailGap 那一段；只补
                  // _paneHeadPad 的话，胶囊会比格头按钮多凸出 8px。
                  SizedBox(width: _paneHeadPad(widget.layout) + _kPaneTrailGap),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── 一行的表头：标题 + 计数 + 右侧工具 ────────────────────────
class _PaneHead extends StatelessWidget {
  const _PaneHead({
    required this.layout,
    required this.title,
    required this.sub,
    this.hint,
    this.trailing = const <Widget>[],
  });

  final Layout layout;
  final String title;
  final String sub;
  final String? hint;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      height: 34,
      padding: EdgeInsets.symmetric(horizontal: _paneHeadPad(layout)),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.text),
          ),
          const SizedBox(width: 7),
          Text(sub, style: TextStyle(fontSize: 10.5, color: t.faint)),
          // ★ 这里必须是 Expanded，不能是 Flexible。
          // 说明 + Spacer 两个 flex:1 会均分剩余空间，而 Flexible 是「松」的：
          // 文字只占自己那么宽，剩下那一半就白留在那里，右侧工具被顶到中间去。
          // 结果就是「文件夹」那节的视图切换段比「书籍」那节左了 440px（实测）。
          // Expanded 吃满剩余空间，右侧工具才落在同一个 x 上。
          if (hint != null) ...<Widget>[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                hint!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ),
          ] else
            const Spacer(),
          for (final Widget w in trailing) ...<Widget>[w, const SizedBox(width: _kPaneTrailGap)],
        ],
      ),
    );
  }
}

// ── 面包屑 + 工具条 ───────────────────────────────────────────
/// 面包屑的一节：显示什么 + 点它要落到的筛选状态。
///
/// 每一节自带目标状态，是因为嵌套之后「第几节」的含义会漂（见 _onCrumb）。
class _Crumb {
  const _Crumb(this.label, this.filter);

  final String label;
  final ShelfFilter filter;
}

class _CrumbBar extends StatelessWidget {
  const _CrumbBar({
    required this.layout,
    required this.filter,
    required this.onHome,
    required this.onCrumb,
    required this.onAddFolder,
    required this.onAddNotebook,
    required this.onOpenLibrary,
  });

  final Layout layout;
  final ShelfFilter filter;
  final VoidCallback onHome;

  /// 点某一节：调用方直接拿到那一节的目标状态（不是下标）。
  final ValueChanged<ShelfFilter> onCrumb;
  final VoidCallback onAddFolder;
  final VoidCallback onAddNotebook;
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // 面包屑拆开存，每节自带「点了回到哪儿」
    final List<_Crumb> crumbs = <_Crumb>[const _Crumb('书架', ShelfFilter(folderId: 'all'))];
    final String? folderId = filter.folderId;
    if (folderId != null && folderId != 'all') {
      // 文件夹链要画**整条**：进到「甲之一」时面包屑上得看得见自己头上还有
      // 「甲」，点「甲」也真的回到甲那一层。
      final int i = kFolders.indexWhere((NbFolder f) => f.id == folderId);
      if (i >= 0) {
        for (final NbFolder f in kFolders[i].path) {
          // 回到某一层 = 把排在文件夹链后面的标签/星级/快捷档让开。
          crumbs.add(
            _Crumb(f.name, filter.copyWith(folderId: f.id, tag: null, stars: null, quick: 0)),
          );
        }
      }
    }
    if (filter.tag != null) {
      crumbs.add(_Crumb('标签「${filter.tag}」', filter.copyWith(stars: null, quick: 0)));
    }
    if (filter.stars != null) {
      crumbs.add(_Crumb('${filter.stars} 星以上', filter.copyWith(quick: 0)));
    }
    if (filter.quick != 0) {
      crumbs.add(
        _Crumb(switch (filter.quick) {
          1 => '最近在读',
          2 => '未读',
          3 => '已读完',
          4 => '有笔记',
          _ => '重点',
        }, filter),
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(layout.pad, 9, layout.pad, 9),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          // 只是「书架」两字时，给个回全部的小按钮
          if (crumbs.length == 1)
            _CrumbLabel(text: '书架', ic: NIc.shelf, on: true, onTap: onHome)
          else
            for (int i = 0; i < crumbs.length; i++) ...<Widget>[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: NIcon(NIc.right, size: 12, color: t.faint),
                ),
              _CrumbLabel(
                text: crumbs[i].label,
                ic: i == 0 ? NIc.shelf : null,
                on: i == crumbs.length - 1,
                onTap: () => onCrumb(crumbs[i].filter),
              ),
            ],
          if (filter.hasAny) ...<Widget>[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: t.accentSoft, borderRadius: NRadius.r5),
              child: Text(
                '${filter.apply().length} 本',
                style: TextStyle(fontSize: 10.5, color: t.accent2, fontWeight: FontWeight.w600),
              ),
            ),
          ],
          const Spacer(),
          // 设计稿 :891-895 就是这三个按钮，一个都不能少。
          //
          // 两个「新建」实心、书籍库描边：前者是「在这里造东西」，后者是
          // 「去另一个地方」。三个都做成实心的话，用户分不出层级。
          // 窄屏收成三个图标按钮 —— 挤成文字会把面包屑压没。
          if (layout.isCompact) ...<Widget>[
            NIconButton(
              ic: NIc.addFolder,
              onTap: onAddFolder,
              tooltip: '新建文件夹',
              size: 30,
              flat: false,
            ),
            const SizedBox(width: 6),
            NIconButton(
              ic: NIc.notebook,
              onTap: onAddNotebook,
              tooltip: '新建笔记本',
              size: 30,
              flat: false,
            ),
            const SizedBox(width: 6),
            NIconButton(
              ic: NIc.library,
              onTap: onOpenLibrary,
              tooltip: '书籍库',
              size: 30,
              flat: false,
            ),
          ] else ...<Widget>[
            NPillButton(label: '新建文件夹', ic: NIc.addFolder, primary: true, onTap: onAddFolder),
            const SizedBox(width: 8),
            NPillButton(label: '新建笔记本', ic: NIc.notebook, primary: true, onTap: onAddNotebook),
            const SizedBox(width: 8),
            NPillButton(label: '书籍库', ic: NIc.library, onTap: onOpenLibrary),
          ],
        ],
      ),
    );
  }
}

class _CrumbLabel extends StatefulWidget {
  const _CrumbLabel({required this.text, this.ic, this.on = false, required this.onTap});

  final String text;
  final NIc? ic;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_CrumbLabel> createState() => _CrumbLabelState();
}

class _CrumbLabelState extends State<_CrumbLabel> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = widget.on ? t.text : t.muted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: NMotion.fast,
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: _hover ? t.hover : Colors.transparent,
            borderRadius: NRadius.r6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (widget.ic != null) ...<Widget>[
                NIcon(widget.ic!, size: 13, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                widget.text,
                style: TextStyle(
                  fontSize: 12.5,
                  color: fg,
                  fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 网格 / 列表 二选一。文件夹行和书行各有一个，
/// 所以 tooltip 可以自定义 —— 否则两个开关在无障碍树里叫同一个名字。
class _ViewSeg extends StatelessWidget {
  const _ViewSeg({
    required this.grid,
    required this.onView,
    this.gridTip = '网格视图',
    this.listTip = '列表视图',
  });

  final bool grid;
  final ValueChanged<bool> onView;
  final String gridTip;
  final String listTip;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r7,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _seg(context, NIc.grid, grid, gridTip, () => onView(true)),
          _seg(context, NIc.list, !grid, listTip, () => onView(false)),
        ],
      ),
    );
  }

  Widget _seg(BuildContext context, NIc ic, bool on, String tip, VoidCallback tap) {
    final t = context.tok;
    return Tooltip(
      message: tip,
      child: Semantics(
        button: true,
        selected: on,
        label: tip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: tap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              // 用户要「做的大一点，以后适配 pad 点击」：26×22 → 32×26。
              // 28 也放得下（格子外还有 2px 内边距 + 1px 描边，合计正好 34 =
              // 表头高度），但那样顶满上下、和旁边 24 高的排序按钮不在一个
              // 视觉节奏上，留 1px 余量更稳。
              width: 32,
              height: 26,
              decoration: BoxDecoration(
                color: on ? t.bg : Colors.transparent,
                borderRadius: NRadius.r5,
                boxShadow: on ? NShadow.sh1 : null,
              ),
              alignment: Alignment.center,
              child: NIcon(ic, size: 16, color: on ? t.accent2 : t.muted),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 拖拽落位（文件夹与笔记本的「记忆位置」）───────────────────────
//
// 这一节只管**手势与视觉**：怎么起拖、落点算在目标前还是后、指示线画在哪。
// 「落位之后怎么改数据」交给调用方（_dropFolder / _dropBook），最终落到
// library_data.dart 的 moveFolderTo / moveNotebookTo。
//
// 三个取舍：
//   1. 用 LongPressDraggable 而不是 Draggable —— 只有它带 delay，鼠标按住
//      一小会儿才起拖；否则「点一下」会被当成拖的开头。
//   2. delay 到点，DelayedMultiDragGestureRecognizer 就抢下手势竞技场
//      （_delayPassed → resolve(accepted)），于是「按住超过 delay 再松手」
//      这一下，tile 自己的 onTap 与 onLongPressStart 都收不到。这里补一档：
//      松手时既没被落点接住、也没移动过，就按按住时长还给调用方 ——
//      短的当点击、长的当长按菜单（右键那条路不受影响，拖只认主键）。
//   3. 网格按左右两半定前后、列表按上下四分位 —— 中间那一段返回 none，
//      手抖一下不会插错位置。

enum _DragKind { folder, book }

class _DragItem {
  const _DragItem({required this.kind, required this.id, required this.label, this.pinned = false});

  final _DragKind kind;
  final String id;
  final String label;

  /// 被拖的这一项是不是置顶的。置顶项只在置顶组内换位（library_data 的
  /// _sortPinnedFirst 把置顶固定在各组最前），所以它落到非置顶目标上会
  /// 「表里下标变了、显示纹丝不动」—— 那种落点直接当无效。
  final bool pinned;
}

/// 落点。`before` / `after` = 插到这一格的前 / 后；`sink` = 排到这一格代表的
/// 那一块之后（系统文件夹）；`into` = 被拖的东西归属到这一格。
enum _DropSide { before, after, sink, into, none }

/// 拖拽时跟在指针下面的那张半透明小卡。
class _DragGhost extends StatelessWidget {
  const _DragGhost(this.item);

  final _DragItem item;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return Material(
      color: Colors.transparent,
      child: Opacity(
        opacity: 0.85,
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
              NIcon(
                item.kind == _DragKind.folder ? NIc.folder : NIc.notebook,
                size: 14,
                color: t.accent2,
              ),
              const SizedBox(width: 6),
              Text(item.label, style: TextStyle(fontSize: 12, color: t.text)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 把一格（文件夹卡片 / 书卡片 / 列表行）包成「可拖、同时可作落点」。
///
/// [reorderable] false = 这一格不能拖（三个系统文件夹），但仍然可以作落点。
/// [sink] true = 落到这一格不是「插在它前后」，而是「排到它代表的那一块之后」。
/// 「放进去」这一态的传递：只有被拖到的那一格会包上它。
///
/// 为什么要传下去而不是在 _DragTile 里叠一层半透明罩：罩子画在内容之上，
/// 会把卡名压淡 —— 而拖着东西要落进某个文件夹时，卡名正是唯一要读的信息。
/// 卡片把这个标志变成自己的底色（内容之下），文字与图标始终清晰。
class _IntoScope extends InheritedWidget {
  const _IntoScope({required this.into, required super.child});

  final bool into;

  static bool of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_IntoScope>()?.into ?? false;

  @override
  bool updateShouldNotify(_IntoScope old) => into != old.into;
}

class _DragTile extends StatefulWidget {
  const _DragTile({
    required this.item,
    required this.child,
    this.vertical = false,
    this.reorderable = true,
    this.sink = false,
    this.onReorder,
    this.onSink,
    this.onInto,
    this.onStillTap,
    this.onStillHold,
  });

  final _DragItem item;
  final Widget child;

  /// 列表（上下排）为 true，网格（左右排）为 false。
  final bool vertical;

  /// false = 这一格不能拖，但仍可作落点。
  final bool reorderable;

  /// true = 落到这一格上时按「排到它所在的那一块之后」处理。
  final bool sink;

  final void Function(String srcId, String targetId, bool before)? onReorder;
  final void Function(String srcId)? onSink;

  /// 「放进去」：被拖的那一项归属到这一格（笔记本加归属 / 文件夹换父级）。
  final void Function(_DragItem data, String targetId)? onInto;

  /// 起拖的 delay 抢走了手势时，还给调用方的两档短按。
  final VoidCallback? onStillTap;
  final void Function(Offset globalPosition)? onStillHold;

  @override
  State<_DragTile> createState() => _DragTileState();
}

class _DragTileState extends State<_DragTile> {
  /// 鼠标按住多久才算真的要拖：Flutter 长按的默认时长（kLongPressTimeout）。
  /// 本文件没引 gestures.dart，所以写死这两个数。
  static const Duration _dragDelay = Duration(milliseconds: 220);
  static const Duration _holdLong = Duration(milliseconds: 500);

  /// 移动超过这么多像素就不算「按住不动」了。
  static const double _slop = 8;

  /// 列表里中线上下各留这么多像素当「不动作」缓冲。
  ///
  /// 原来是上/下四分位：中间整整一半不动作，用户抱怨「只能停在左右几个像素才
  /// 认」。现在只有中线这条窄带不动作，其余都算。
  static const double _deadBand = 6;

  _DropSide _side = _DropSide.none;
  Offset? _down;
  Offset? _last;
  bool _moved = false;
  bool _heldLong = false;
  Timer? _holdTimer;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  /// 两侧多窄算「排前 / 排后」，中间剩下的都算「放进去」。
  ///
  /// 用户抱怨「只能停在左右几个像素才认」—— 原来文件夹卡只有前后两档，
  /// 中间一大块是死区。现在两侧各 22% 换位，中间 56% 收进这一格。
  static const double _edgeBand = 0.22;

  /// 这一格收不收 [data] 落在 [s] 上。
  ///
  /// **必须按侧判**：同一张卡上「插到前面」和「放进去」的收留条件不一样。
  bool _acceptsSide(_DragItem data, _DropSide s) {
    if (data.id == widget.item.id) return false;
    if (s == _DropSide.into) {
      // 笔记本卡装不下东西：笔记本之间只有顺序，没有从属。
      if (widget.item.kind != _DragKind.folder) return false;
      final bool inbox = widget.item.id == kInboxFolderId && data.kind == _DragKind.book;
      // 系统文件夹是一条按规则现算的视图（「最近使用的笔记本」「所有笔记本」），
      // 不是容器：往里塞归属，明天它就自己漂走了。唯一的例外是「未被收录的
      // 笔记本」收笔记本 —— 那不是加归属，是**摘掉**归属，它正好代表没有归属。
      if (widget.sink && !inbox) return false;
      if (data.kind == _DragKind.book) {
        final int b = kBooks.indexWhere((Nb x) => x.id == data.id);
        if (b < 0) return false;
        final bool copy = HardwareKeyboard.instance.isControlPressed;
        final List<String> cur = kBooks[b].folderIds;
        // **只有「拖过去不会改变任何东西」才拒** —— 亮起来再什么都不发生是骗
        // 用户，所以判据必须与 _dropInto 真会执行的那个动作对得上：
        //   · 未被收录那一格：它本来就一个归属都没有 → 摘不出东西；
        //   · 按住 Ctrl（复制）：它已经属于这一格 → 加不了第二条；
        //   · 不按 Ctrl（移动）：它**恰好只属于这一格** → 移出再加回，结果没变。
        // 它同时还属于别的文件夹时，拖过去是有效操作（结果 = 只归这一格）。
        final bool noChange = inbox
            ? cur.isEmpty
            : copy
            ? cur.contains(widget.item.id)
            : cur.length == 1 && cur.first == widget.item.id;
        if (noChange) return false;
      }
      if (data.kind == _DragKind.folder) {
        final int i = kFolders.indexWhere((NbFolder f) => f.id == data.id);
        // 认不出的、系统文件夹（固定在根层，不许搬家）、本来就挂在这一格上
        // 的（core 也判 false —— 别让用户先看到高亮、松手却什么都没有）、
        // 以及会成环的（把一段子树挂到自己身上 = 整棵子树从界面里消失）。
        if (i < 0 || kFolders[i].isSystem) return false;
        if (kFolders[i].parentId == widget.item.id) return false;
        if (hub.lib.isDescendantFolder(widget.item.id, data.id)) return false;
      }
      return true;
    }
    if (data.kind != widget.item.kind) return false;
    // 置顶项只接置顶目标：落到非置顶项上表里下标变了、显示却纹丝不动，
    // 那等于骗用户，干脆不收 —— 不画插入线、不回调、松手什么都不发生。
    // 反方向不受限：非置顶项插到置顶项上 = 插到非置顶组的最前面，看得见。
    // 系统文件夹（sink）也没有例外：它不是置顶项，腾挪完显示一样不动。
    // 「放进去」那条路不走这个判据：归属真的变了，是看得见的。
    return !(data.pinned && !widget.item.pinned);
  }

  /// [at] 是指针的全局位置，[data] 是**被拖的东西**。
  ///
  /// 文件夹卡分三段（两侧换位、中间收下）；笔记本卡仍然只有前后两档。
  _DropSide _sideFor(_DragItem data, Offset at) {
    if (widget.sink) {
      // 系统文件夹卡通常只有「排到系统块之后」这一档；但「未被收录的笔记本」
      // 收笔记本时有确定的意思（摘掉全部归属），那一档走「放进去」——
      // 整张卡亮起来，与落进普通文件夹卡的手感一致。
      if (widget.item.id == kInboxFolderId && data.kind == _DragKind.book) {
        return _DropSide.into;
      }
      return _DropSide.sink;
    }
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _DropSide.none;
    final Rect r = box.localToGlobal(Offset.zero) & box.size;
    if (widget.item.kind == _DragKind.folder) {
      // 笔记本落到文件夹卡上：整张卡都是「放进去」。笔记本本来就不在这一格
      // 排队（它在另一格里），先后两档对它没有意义。
      if (data.kind == _DragKind.book) return _DropSide.into;
      final double band = widget.vertical ? r.height * _edgeBand : r.width * _edgeBand;
      final double q = widget.vertical ? at.dy : at.dx;
      if (q < (widget.vertical ? r.top : r.left) + band) return _DropSide.before;
      if (q > (widget.vertical ? r.bottom : r.right) - band) return _DropSide.after;
      return _DropSide.into;
    }
    if (widget.vertical) {
      // 列表按「上半 / 下半」判前后，只有中线 ±_deadBand 那条窄带不动作。
      if (at.dy < r.center.dy - _deadBand) return _DropSide.before;
      if (at.dy > r.center.dy + _deadBand) return _DropSide.after;
      return _DropSide.none;
    }
    return at.dx < r.center.dx ? _DropSide.before : _DropSide.after;
  }

  void _hover(_DragItem data, Offset at) {
    // DragTarget 的 didMove 不看「接受与否」就回调 onMove（flutter 的
    // drag_target.dart:804-809），所以落点有效与否必须在这里自己判：
    // 不收的落点一条线都不画。
    final _DropSide s = _sideFor(data, at);
    if (!_acceptsSide(data, s)) {
      _clear();
      return;
    }
    if (s != _side) setState(() => _side = s);
  }

  void _clear() {
    if (_side != _DropSide.none) setState(() => _side = _DropSide.none);
  }

  void _drop(DragTargetDetails<_DragItem> d) {
    final _DropSide s = _sideFor(d.data, d.offset);
    setState(() => _side = _DropSide.none);
    if (!_acceptsSide(d.data, s)) return;
    switch (s) {
      case _DropSide.sink:
        widget.onSink?.call(d.data.id);
      case _DropSide.into:
        widget.onInto?.call(d.data, widget.item.id);
      case _DropSide.before:
      case _DropSide.after:
        widget.onReorder?.call(d.data.id, widget.item.id, s == _DropSide.before);
      case _DropSide.none:
        break;
    }
  }

  void _onDown(PointerDownEvent e) {
    _down = e.position;
    _last = e.position;
    _moved = false;
    _heldLong = false;
    _holdTimer?.cancel();
    _holdTimer = Timer(_holdLong, () => _heldLong = true);
  }

  void _onMove(PointerMoveEvent e) {
    _last = e.position;
    if (_moved) return;
    if ((e.position - (_down ?? e.position)).distance <= _slop) return;
    _moved = true;
    _holdTimer?.cancel();
  }

  void _onDragEnd(DraggableDetails d) {
    if (d.wasAccepted || _moved) return;
    if (_heldLong) {
      widget.onStillHold?.call(_last ?? Offset.zero);
    } else {
      widget.onStillTap?.call();
    }
  }

  Widget _mark(NoteTokens t) {
    if (_side == _DropSide.sink) {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: t.accent, width: 1.5),
          borderRadius: NRadius.r8,
        ),
      );
    }
    if (_side == _DropSide.into) {
      // 「放进去」不是插队：画那条 2px 竖线会让人以为要插到某一侧，
      // 整张卡亮起来才是「这一格把它收下」。
      // 底色与边框现在由卡片自己画（内容之下，见 _IntoScope / _FolderTileState /
      // _FolderRowState 的 into 分支）：画在这一层会把卡名压没，而拖着东西要落进
      // 某个文件夹时，那张卡的标题正是唯一需要读的信息。
      // key 只为测试用：中间的「放进去」必须能和两侧的插入线分开认。
      return const SizedBox.expand(key: ValueKey<String>('drag-into-mark'));
    }
    final bool before = _side == _DropSide.before;
    return Align(
      alignment: widget.vertical
          ? (before ? Alignment.topCenter : Alignment.bottomCenter)
          : (before ? Alignment.centerLeft : Alignment.centerRight),
      // key 只为测试用：pinned 项落到非置顶目标上时这条线必须不存在。
      child: Container(
        key: const ValueKey<String>('drag-insert-mark'),
        width: widget.vertical ? double.infinity : 2,
        height: widget.vertical ? 2 : double.infinity,
        color: t.accent,
      ),
    );
  }

  Widget _body(NoteTokens t) {
    if (_side == _DropSide.none) return widget.child;
    return Stack(
      children: <Widget>[
        // into 时要让卡片自己知道（它把底色画在自己的内容之下）：
        // 只有在这一态才包这一层，卡片查不到就是 false。
        _IntoScope(into: _side == _DropSide.into, child: widget.child),
        Positioned.fill(child: IgnorePointer(child: _mark(t))),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    final Widget target = DragTarget<_DragItem>(
      onWillAcceptWithDetails: (DragTargetDetails<_DragItem> d) =>
          _acceptsSide(d.data, _sideFor(d.data, d.offset)),
      onMove: (DragTargetDetails<_DragItem> d) => _hover(d.data, d.offset),
      onLeave: (_DragItem? data) => _clear(),
      onAcceptWithDetails: _drop,
      builder: (BuildContext c, List<_DragItem?> candidate, List<Object?> rejected) => _body(t),
    );
    if (!widget.reorderable) return target;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: (PointerUpEvent e) => _holdTimer?.cancel(),
      onPointerCancel: (PointerCancelEvent e) => _holdTimer?.cancel(),
      child: LongPressDraggable<_DragItem>(
        data: widget.item,
        delay: _dragDelay,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: _DragGhost(widget.item),
        childWhenDragging: Opacity(opacity: 0.3, child: target),
        onDragEnd: _onDragEnd,
        child: target,
      ),
    );
  }
}

/// 笔记本卡外面那层「接书」的落点。
///
/// 为什么与 _DragTile 的落点分两层：那一层认书架内部的拖拽（_DragItem），
/// 这一层认从书籍库窗口拖过来的书（ShelfDragData）。一个 DragTarget 只认一个
/// 类型，两层各收各的，谁也不挡谁。
///
/// 高亮与判据同一条：亮起来 = 松手真的会加进去。已经在里面了**不亮**（那一次
/// 落下只会给一句「已经在里面了」，不该先许一个愿）。但它仍然被接住 ——
/// 接住才有那句提示，不然用户拖着书在卡上松手，得到的是一片沉默。
class _BookDropTarget extends StatelessWidget {
  const _BookDropTarget({required this.book, required this.child});

  /// 这一格对应的笔记本。
  final Nb book;

  /// 卡片本身（网格卡或列表行）。
  final Widget child;

  bool _has(String bookId) {
    final nb = hub.lib.notebookById(book.id);
    return nb != null && nb.bookIds.contains(bookId);
  }

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return DragTarget<ShelfDragData>(
      onWillAcceptWithDetails: (DragTargetDetails<ShelfDragData> d) =>
          d.data.kind == ShelfDragKind.book,
      onAcceptWithDetails: (DragTargetDetails<ShelfDragData> d) {
        final String id = d.data.id;
        if (d.data.kind != ShelfDragKind.book) return;
        final String name = hub.lib.bookById(id)?.title ?? '';
        if (_has(id)) {
          showToast(context, '《$name》已经在「${book.title}」里了');
          return;
        }
        addBookTo(book, id);
        showToast(context, '已把《$name》加进「${book.title}」');
      },
      builder: (BuildContext c, List<ShelfDragData?> cand, List<Object?> rej) {
        // 亮不亮按「这一下会不会真的改变什么」算，不是按「收不收」算。
        final bool lit = cand.any(
          (ShelfDragData? d) => d != null && d.kind == ShelfDragKind.book && !_has(d.id),
        );
        if (!lit) return child;
        // 高亮画在卡片**之外**：卡名是拖着书要落下去时唯一需要读的信息，
        // 盖一层半透明罩上去会把它压淡。
        // key 只为测试用：「会不会加进去」必须能和「收不收」分开认。
        return DecoratedBox(
          key: const ValueKey<String>('book-drop-lit'),
          decoration: BoxDecoration(
            border: Border.all(color: t.accent, width: 1.5),
            borderRadius: NRadius.r8,
          ),
          child: child,
        );
      },
    );
  }
}

// ── 文件夹：网格（小方卡，一屏容下更多）───────────────────────
class _FolderGrid extends StatelessWidget {
  const _FolderGrid({
    required this.layout,
    required this.folders,
    required this.selected,
    required this.editing,
    required this.onOpen,
    required this.onEdit,
    required this.onMenu,
    required this.onAdd,
    required this.onReorder,
    required this.onSink,
    required this.onInto,
  });

  final Layout layout;

  /// 拖拽落位：把 [srcId] 插到 [targetId] 的前/后（文件夹按「记忆位置」排）。
  final void Function(String srcId, String targetId, bool before) onReorder;

  /// 拖到系统文件夹身上：排到全部系统文件夹之后（系统块的位置是固定的）。
  final ValueChanged<String> onSink;

  /// 落在卡片中间 = 把被拖的东西放进这个文件夹。
  final void Function(_DragItem data, String targetId) onInto;

  /// 已经按当前排序方案（含置顶优先）排好的文件夹
  final List<NbFolder> folders;
  final String selected;
  final String? editing;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onEdit;

  /// 右键 / 长按 / 点右下角小按钮都走这一条
  final void Function(NbFolder f, Offset at) onMenu;

  /// 第一格那张虚线加号卡。
  ///
  /// 为什么卡片行要有一张加号卡、而右上角已经有「新建文件夹」：加号卡摆在
  /// **文件夹序列的开头**，用户翻着文件夹往下走，走到头想再建一个，视线
  /// 不用回到屏幕右上角去。两处入口，一个目的地。
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    // 这一格自己已经是外层某个 SingleChildScrollView 的内容，
    // 这里必须 shrinkWrap 且关掉自己的滚动，否则会「滚动套滚动」。
    //
    // 尺寸按设计稿：桌面上一行 6 张、每张约 204×86，高与宽都容得下
    // 「图标 + 名称」一行加下面一行计数。maxCrossAxisExtent 取 200 时
    // 在 1300 左右的可用宽度下正好切成 6 列。
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      // 空隙归格子（见文件头 _gridGap 的说明）：spacing 变 0，每格自己留
      // _gridGap/2 的内边距，容器再把少掉的那半圈外边距补回来 —— 卡片的位置与
      // 大小逐像素与从前一致，但格子之间的缝也成了落点。
      padding: EdgeInsets.fromLTRB(
        layout.pad - _gridGap / 2,
        12 - _gridGap / 2,
        layout.pad - _gridGap / 2,
        14 - _gridGap / 2,
      ),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200 + _gridGap,
        mainAxisExtent: 82 + _gridGap,
        crossAxisSpacing: 0,
        mainAxisSpacing: 0,
      ),
      // +1 是第一格那张加号卡。它跟文件夹走同一套网格尺寸，所以看起来
      // 就是「序列里的第一项」，而不是一个另类的按钮。
      itemCount: folders.length + 1,
      itemBuilder: (BuildContext context, int i) {
        // Padding 在 _DragTile 的 child 里：命中盒 = 整格（含空隙）。
        const EdgeInsets pad = EdgeInsets.all(_gridGap / 2);
        if (i == 0) {
          return Padding(
            padding: pad,
            child: _AddCard(label: '新建文件夹', onTap: onAdd),
          );
        }
        final NbFolder f = folders[i - 1];
        return _DragTile(
          item: _DragItem(kind: _DragKind.folder, id: f.id, label: f.name, pinned: folderPinned(f)),
          // 三个系统文件夹不能拖，但可以当落点：拖上去 = 排到系统块之后。
          reorderable: f.editable,
          sink: !f.editable,
          onReorder: onReorder,
          onSink: onSink,
          onInto: onInto,
          onStillTap: () => onOpen(f.id),
          onStillHold: (Offset at) => onMenu(f, at),
          child: Padding(
            padding: pad,
            child: _FolderTile(
              folder: f,
              ic: folderIconOf(f),
              selected: f.id == selected,
              editing: f.id == editing,
              pinned: folderPinned(f),
              onTap: () => onOpen(f.id),
              onEdit: f.editable ? () => onEdit(f.id) : null,
              onMenu: (Offset at) => onMenu(f, at),
            ),
          ),
        );
      },
    );
  }
}

// ── 加号卡 / 加号行 ───────────────────────────────────────────
//
// 两行（文件夹、笔记本）的第一格都是加号，形状各按自己那行的形态走：
// 网格里是虚线方块，列表里是虚线横条。设计稿里就是这么分的 ——
// 在一排 38px 的行里塞一个 82px 高的方块，看起来像排版出错。
//
// 右上角已经有「新建文件夹」「新建笔记本」，这里再来一个是**刻意的**：
// 用户翻着序列往下走，走到头想再建一个，视线不用回到屏幕右上角。
class _AddCard extends StatefulWidget {
  const _AddCard({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_AddCard> createState() => _AddCardState();
}

class _AddCardState extends State<_AddCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: widget.label,
        waitDuration: const Duration(milliseconds: 420),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            decoration: BoxDecoration(
              color: _hover ? t.accentSoft : Colors.transparent,
              borderRadius: NRadius.r12,
              border: Border.all(color: _hover ? t.accent : t.line2, width: 1.5),
            ),
            child: Center(child: NIcon(NIc.plus, size: 22, color: _hover ? t.accent : t.faint)),
          ),
        ),
      ),
    );
  }
}

/// 列表形态的加号行。高度与 [_FolderRow] 一致，虚线框住整行。
class _AddRow extends StatefulWidget {
  const _AddRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_AddRow> createState() => _AddRowState();
}

class _AddRowState extends State<_AddRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = _hover ? t.accent : t.faint;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hover ? t.accentSoft : Colors.transparent,
            borderRadius: NRadius.r8,
            border: Border.all(color: _hover ? t.accent : t.line2, width: 1.5),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.plus, size: 15, color: fg),
              const SizedBox(width: 7),
              Text(widget.label, style: TextStyle(fontSize: 12, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderTile extends StatefulWidget {
  const _FolderTile({
    required this.folder,
    required this.ic,
    required this.selected,
    required this.editing,
    required this.pinned,
    required this.onTap,
    required this.onMenu,
    this.onEdit,
  });

  final NbFolder folder;
  final NIc ic;
  final bool selected;
  final bool editing;

  /// 置顶：右上角会钉一个图钉
  final bool pinned;

  final VoidCallback onTap;
  final void Function(Offset at) onMenu;

  /// null = 这个文件夹不能换图标（「全部书籍」「尚未归纳的书」是系统项）
  final VoidCallback? onEdit;

  @override
  State<_FolderTile> createState() => _FolderTileState();
}

class _FolderTileState extends State<_FolderTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final on = widget.selected;
    final NbFolder f = widget.folder;
    // 每个文件夹一个色相，靠颜色区分记忆点；
    // 但颜色不是唯一线索 —— 图标、名字、计数始终都在。
    final Color color = folderColor(f, t);
    // 被拖到这一格（「放进去」）：底色画在卡片自己的内容之下，卡名照读。
    final bool into = _IntoScope.of(context);

    return Semantics(
      button: true,
      selected: on,
      label:
          '${f.name}，${f.count} 本笔记本'
          '${widget.pinned ? '，已置顶' : ''}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          // 右键弹菜单；触摸端靠长按。菜单里同时留着「换图标」那条内联路径
          // （悬停时右下角的小按钮），三条路都通到同一个地方。
          onSecondaryTapUp: (TapUpDetails d) => widget.onMenu(d.globalPosition),
          onLongPressStart: (LongPressStartDetails d) => widget.onMenu(d.globalPosition),
          child: AnimatedContainer(
            duration: NMotion.fast,
            padding: const EdgeInsets.fromLTRB(11, 10, 9, 10),
            decoration: BoxDecoration(
              color: into ? t.accentSoft : (on ? color.withValues(alpha: 0.10) : t.panel),
              border: Border.all(
                color: into
                    ? t.accent
                    : (widget.editing ? color : (on ? color : (_hover ? t.line2 : t.line))),
                width: into ? 1.5 : ((on || widget.editing) ? 1.4 : 1),
              ),
              borderRadius: NRadius.r8,
            ),
            child: Stack(
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    // 第一行：图标 + 名称贴着排（设计稿里它们是一对，
                    // 名称不另起一行，卡片才压得矮、一行能放 6 张）
                    Row(
                      children: <Widget>[
                        NIcon(widget.ic, size: 15, color: on ? color : t.muted),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                              // 名称一律用 t.text：这排卡片本来就只有名字和本数，
                              // 未选中的再压暗就整排都糊了（列表视图那边才用 muted 分层）。
                              color: t.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('${f.count} 本', style: TextStyle(fontSize: 11, color: t.faint)),
                  ],
                ),
                // 置顶角标：一枚图钉，钉在右上角（需求原话「大头针 pin 住
                // 右上角」）。选中时那个实心圆勾也让着它 —— 两者可以同时
                // 出现，图钉往左退一个身位，不然正好叠在一起。
                if (widget.pinned)
                  Positioned(
                    right: on ? 20 : 0,
                    top: 0,
                    child: Tooltip(
                      message: '已置顶',
                      child: NIcon(NIc.pin, size: 12, color: color),
                    ),
                  ),
                // 选中角标：设计稿里是右上角的实心圆勾
                if (on)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: const NIcon(NIc.check, size: 10, color: Colors.white),
                    ),
                  ),
                // 悬停时右下角露出「更多操作」；触摸端靠长按，两条路都通
                if (_hover && !on)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    // 锚点用按钮自己的左下角（Builder 的 ctx 是这枚按钮自己），
                    // 菜单才会贴着卡片往下展开。
                    child: Builder(
                      builder: (BuildContext ctx) => NIconButton(
                        ic: NIc.more,
                        size: 16,
                        tooltip: '更多操作',
                        onTap: () => widget.onMenu(_menuAnchorAt(ctx)),
                      ),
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

/// 文件夹的色相。
///
/// 直接读文件夹自己身上的颜色（core 的 `BookFolder.color`），**不再按 id 查表** ——
/// 按 id 查表有两个毛病：一是用户新建的文件夹永远分不到颜色、全挤在同一个默认色上；
/// 二是表里那几个 id（`politics`/`physics`/…）是旧模型的，文件夹一改名或换个库，
/// 颜色就静默退化成兜底色，界面上看着像「颜色功能坏了」而没有任何报错。
Color folderColor(NbFolder f, NoteTokens t) => f.color;

// ── 文件夹：列表（多列，由可用宽度决定 1/2/3 列）────────────────
//
// 需求要的是「多列显示，由空间决定单排双排三排，但要设最小 pix 以防
// 显示不全」。所以不是固定列数，也不是塞满为止：先按最小列宽 [_minColW]
// 算出能放几列，再夹到 1–3 列。
//
// 为什么不塞满（比如 5 列）：文件夹总数只有个位数，列再多也是一堆空位；
// 而且列一窄，右侧的「上次打开日期」必然被挤掉，反而看不出信息。
class _FolderList extends StatelessWidget {
  const _FolderList({
    required this.layout,
    required this.folders,
    required this.selected,
    required this.editing,
    required this.onOpen,
    required this.onEdit,
    required this.onMenu,
    required this.onAdd,
    required this.onReorder,
    required this.onSink,
    required this.onInto,
  });

  final Layout layout;
  final List<NbFolder> folders;

  /// 拖拽落位（与网格同一套语义，只是列表按上下窄边定前后）。
  final void Function(String srcId, String targetId, bool before) onReorder;

  /// 拖到系统文件夹身上：排到全部系统文件夹之后。
  final ValueChanged<String> onSink;

  /// 落在行中间 = 把被拖的东西放进这个文件夹。
  final void Function(_DragItem data, String targetId) onInto;
  final String selected;
  final String? editing;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onEdit;
  final void Function(NbFolder f, Offset at) onMenu;

  /// 列表里的加号行。
  ///
  /// 不沿用网格那张 82px 高的虚线方块 —— 在一排 38px 的行里塞一个方块，
  /// 看起来像排版出错。列表形态就给一行同高的虚线行，横着写「新建文件夹」。
  final VoidCallback onAdd;

  /// 一列最窄多少。窄过这个数，「上次打开日期」就一定要被挤掉。
  static const double _minColW = 216;

  /// 列与列之间（格子宽里含它，见 build 里的注释）
  static const double _gap = 12;

  /// 行与行之间
  static const double _rowGap = 4;

  @override
  Widget build(BuildContext context) {
    // 这一格已经是外层某个滚动视图的内容，这里不能再自己滚。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double avail = c.maxWidth - layout.pad * 2;
        final int cols = avail <= 0 ? 1 : ((avail + _gap) / (_minColW + _gap)).floor().clamp(1, 3);
        // 格子宽度里含列间距（空隙归格子，见文件头 _gridGap 的说明），容器的
        // 左右内边距同步各减 _gap/2：卡片宽 = (avail+_gap)/cols - _gap，与原来的
        // (avail - _gap*(cols-1))/cols 完全一样。_wrapFit 见文件头。
        final double cellW = (avail + _gap) / cols - _wrapFit;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            layout.pad - _gap / 2,
            10 - _rowGap / 2,
            layout.pad - _gap / 2,
            14 - _rowGap / 2,
          ),
          child: Wrap(
            spacing: 0,
            runSpacing: 0,
            children: <Widget>[
              SizedBox(
                width: cellW,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _gap / 2, vertical: _rowGap / 2),
                  child: _AddRow(label: '新建文件夹', onTap: onAdd),
                ),
              ),
              for (final NbFolder f in folders)
                SizedBox(
                  width: cellW,
                  child: _DragTile(
                    item: _DragItem(
                      kind: _DragKind.folder,
                      id: f.id,
                      label: f.name,
                      pinned: folderPinned(f),
                    ),
                    vertical: true,
                    reorderable: f.editable,
                    sink: !f.editable,
                    onReorder: onReorder,
                    onSink: onSink,
                    onInto: onInto,
                    onStillTap: () => onOpen(f.id),
                    onStillHold: (Offset at) => onMenu(f, at),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _gap / 2,
                        vertical: _rowGap / 2,
                      ),
                      child: _FolderRow(
                        folder: f,
                        ic: folderIconOf(f),
                        selected: f.id == selected,
                        editing: f.id == editing,
                        pinned: folderPinned(f),
                        onOpen: () => onOpen(f.id),
                        onEdit: f.editable ? () => onEdit(f.id) : null,
                        onMenu: (Offset at) => onMenu(f, at),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _FolderRow extends StatefulWidget {
  const _FolderRow({
    required this.folder,
    required this.ic,
    required this.selected,
    required this.editing,
    required this.pinned,
    required this.onOpen,
    required this.onMenu,
    this.onEdit,
  });

  final NbFolder folder;
  final NIc ic;
  final bool selected;
  final bool editing;
  final bool pinned;
  final VoidCallback onOpen;
  final void Function(Offset at) onMenu;
  final VoidCallback? onEdit;

  @override
  State<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends State<_FolderRow> {
  bool _hover = false;

  /// 「上次打开」那一列要多宽。窄过这个宽度就不显示，收进 tooltip。
  static const double _dateW = 74;

  /// 名字至少要留出这么宽才不至于看不出来是哪一本。
  static const double _minNameW = 72;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final on = widget.selected;
    final NbFolder f = widget.folder;
    final Color color = folderColor(f, t);
    // 同 _FolderTile：into 的底色画在行自己身上，别盖住文件夹名。
    final bool into = _IntoScope.of(context);
    final String opened = f.lastOpenedLabel;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onOpen,
        onSecondaryTapUp: (TapUpDetails d) => widget.onMenu(d.globalPosition),
        onLongPressStart: (LongPressStartDetails d) => widget.onMenu(d.globalPosition),
        child: AnimatedContainer(
          duration: NMotion.fast,
          height: 36,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: into ? t.accentSoft : (on ? color.withValues(alpha: 0.10) : t.panel),
            border: Border.all(
              color: into ? t.accent : (widget.editing ? color : (on ? color : t.line)),
              width: into ? 1.5 : ((on || widget.editing) ? 1.3 : 1),
            ),
            borderRadius: NRadius.r8,
          ),
          // 用 LayoutBuilder 量一下这一格还剩多少：够就补显「上次打开日期」，
          // 不够就整个收进 tooltip —— 需求要的就是这个「有多余位置才加」。
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              // 固定占掉的：图标 + 间距 + 计数 + 换图标按钮 + 各处间隙
              const double reserved = 14 + 9 + 42 + 6 + 20 + 6;
              final double spare = c.maxWidth - reserved;
              final bool showDate = spare >= _dateW + _minNameW;
              final String tip = '${f.name} · ${f.count} 本 · 上次打开 $opened';

              final Widget row = Row(
                children: <Widget>[
                  if (widget.pinned) ...<Widget>[
                    NIcon(NIc.pin, size: 11, color: color),
                    const SizedBox(width: 4),
                  ],
                  NIcon(widget.ic, size: 14, color: on ? color : t.muted),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                        color: on ? t.text : t.muted,
                      ),
                    ),
                  ),
                  Text('${f.count} 本', style: TextStyle(fontSize: 10.5, color: t.faint)),
                  // 余位够就显日期，不够就什么都不显（内容在上面的 tooltip 里）
                  if (showDate) ...<Widget>[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: _dateW,
                      child: Text(
                        opened,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  if (widget.onEdit != null)
                    AnimatedOpacity(
                      duration: NMotion.fast,
                      opacity: _hover ? 1 : 0,
                      child: NIconButton(
                        ic: NIc.edit,
                        size: 20,
                        tooltip: '换图标',
                        onTap: widget.onEdit,
                      ),
                    ),
                ],
              );

              // 显了日期就不再套 tooltip（同一份内容说两遍反而碍事）
              return showDate ? row : Tooltip(message: tip, child: row);
            },
          ),
        ),
      ),
    );
  }
}

// ── 换图标的内联调色板 ────────────────────────────────────────
//
// 没有用弹出菜单：一是桌面右键 / 触摸长按两套手势要各写一遍，
// 二是弹层在窄行里容易被裁。内联一条，三端手感一致，也方便截图验证。
class _IconPicker extends StatelessWidget {
  const _IconPicker({
    required this.folder,
    required this.current,
    required this.onPick,
    required this.onClose,
  });

  final NbFolder folder;
  final NIc current;
  final ValueChanged<NIc> onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 8, 8),
      decoration: BoxDecoration(
        color: t.accentSoft,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '给「${folder.name}」换一个图标',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: t.accent2),
              ),
              const SizedBox(width: 8),
              Text(
                '${kFolderIconChoices.length} 个可选',
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
              const Spacer(),
              NIconButton(ic: NIc.close, size: 22, tooltip: '收起图标选择', onTap: onClose),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 30,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final NIc ic in kFolderIconChoices)
                    _IconChoice(ic: ic, on: ic == current, onTap: () => onPick(ic)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconChoice extends StatefulWidget {
  const _IconChoice({required this.ic, required this.on, required this.onTap});

  final NIc ic;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_IconChoice> createState() => _IconChoiceState();
}

class _IconChoiceState extends State<_IconChoice> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Tooltip(
        message: '设为文件夹图标',
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: widget.on ? t.bg : (_hover ? t.panel : Colors.transparent),
                border: Border.all(
                  color: widget.on ? t.accent : (_hover ? t.line2 : t.line),
                  width: widget.on ? 1.5 : 1,
                ),
                borderRadius: NRadius.r7,
              ),
              alignment: Alignment.center,
              child: NIcon(widget.ic, size: 15, color: widget.on ? t.accent2 : t.muted),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 筛选工具条 ────────────────────────────────────────────────
class _Tools extends StatelessWidget {
  const _Tools({required this.layout, required this.filter, required this.onFilter});

  final Layout layout;
  final ShelfFilter filter;
  final ValueChanged<ShelfFilter> onFilter;

  static const List<({int id, String label})> _quick = <({int id, String label})>[
    (id: 0, label: '全部'),
    (id: 1, label: '最近在读'),
    (id: 2, label: '未读'),
    (id: 3, label: '已读完'),
    (id: 4, label: '有笔记'),
    (id: 5, label: '重点'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (final ({int id, String label}) q in _quick)
          NChip(
            label: '${q.label} ${bookCountOf(q.id)}',
            on: filter.quick == q.id,
            onTap: () => onFilter(filter.copyWith(quick: q.id)),
          ),

        // 标签筛
        if (!layout.isCompact) ...<Widget>[
          Container(width: 1, height: 16, color: t.line),
          for (final ({String name, int count}) tg in kTags.take(3))
            NChip(
              label: tg.name,
              on: filter.tag == tg.name,
              onTap: () => onFilter(filter.copyWith(tag: filter.tag == tg.name ? null : tg.name)),
            ),
        ],

        // 星级筛
        if (layout.isExpanded) ...<Widget>[
          Container(width: 1, height: 16, color: t.line),
          for (final int s in <int>[4, 5])
            NChip(
              label: '$s 星以上',
              on: filter.stars == s,
              onTap: () => onFilter(filter.copyWith(stars: filter.stars == s ? null : s)),
            ),
        ],

        // 排序（控件那一路）
        if (!layout.isCompact) _SortChip(filter: filter, onFilter: onFilter),

        // 清空筛选
        if (filter.hasAny)
          NChip(
            label: '清空筛选',
            ic: NIc.close,
            on: false,
            onTap: () => onFilter(const ShelfFilter(folderId: 'all')),
          ),
      ],
    );
  }
}

/// 排序菜单项 —— 工具条上的 `_SortChip` 与书籍区头部那个 `_SortButton` 共用
/// 这一份。
///
/// 两处各写一遍的话，以后加一种排序方式只会改到一处，另一处就悄悄少一项。
/// [showCheck] 只管当前项前面那个勾：工具条那个在「列头在排序」的时候要把勾
/// 收起来（那会儿顺序不由它决定），头部那个永远显示勾。
/// [footer] 是菜单底下那行灰字说明，两处说法不一样，所以由调用点给。
/// [only] 限定「只列这几项」（下标），null = 五套全列。文件夹那一格只有两路
/// 可排（见 sortedFolders），列出来的其余几项点了也不会有任何反应 —— 那是在
/// 骗用户，所以宁可少列。
List<PopupMenuEntry<int>> _sortMenuItems(
  BuildContext context,
  int sort, {
  bool showCheck = true,
  String? footer,
  List<int>? only,
}) {
  final t = context.tok;
  final List<int> idx = only ?? <int>[for (int i = 0; i < kSortLabels.length; i++) i];
  final List<PopupMenuEntry<int>> items = <PopupMenuEntry<int>>[
    for (final int i in idx)
      PopupMenuItem<int>(
        value: i,
        height: 36,
        child: Row(
          children: <Widget>[
            if (showCheck && sort == i) ...<Widget>[
              NIcon(NIc.check, size: 13, color: t.accent2),
              const SizedBox(width: 7),
            ] else
              const SizedBox(width: 20),
            Text(kSortLabels[i], style: TextStyle(fontSize: 12.5, color: t.text)),
            if (i == 0) ...<Widget>[
              const SizedBox(width: 10),
              Text('自定义顺序', style: TextStyle(fontSize: 10.5, color: t.faint)),
            ],
          ],
        ),
      ),
  ];
  if (footer != null) {
    items.addAll(<PopupMenuEntry<int>>[
      const PopupMenuDivider(),
      PopupMenuItem<int>(
        enabled: false,
        height: 30,
        child: Text(footer, style: TextStyle(fontSize: 10.5, color: t.faint)),
      ),
    ]);
  }
  return items;
}

/// 一格头部右上角的排序图标（在视图切换按钮左边）。
///
/// 书籍那一格与文件夹那一格**共用这一枚**，差别只有：下拉里列几项、footer
/// 说什么、以及各自一个 ValueKey（两格同时都在屏幕上，测试要能分别找到）。
///
/// 和工具条上的 [_SortChip] 是同一份状态的第二个入口：两边都写
/// `filter.copyWith(sortMode: 'chip', sort: i)`，所以点哪边、另一边都跟着变，
/// 不需要谁去通知谁。
///
/// 用户要的是「一个简单 icon，点击是下拉选择」——所以这里只有一枚
/// [NIc.sort]，当前方案名挪进 tooltip（形如「排序方式：名称」），方案本身在
/// 点开的下拉里选。工具条那枚 [_SortChip] 仍然带文字：它在列表视图里有信息量
/// （列头接管时会变灰），跟这枚不是同一个角色。
///
/// 头部只有 34px 高（见 [_PaneHead]），所以这里是 24px 的紧凑按钮。
///
/// [only] 限定下拉里列出哪几项（下标）；给了它而当前方案不在里面时，勾与
/// tooltip 都按 [only] 的第一项来 —— 那本来就是实际生效的规则（比如 sort=3 时
/// 文件夹用的就是手动顺序，也就是「记忆位置」），不能把勾落在看不见的地方。
class _SortIconButton extends StatelessWidget {
  const _SortIconButton({
    super.key,
    required this.filter,
    required this.onFilter,
    this.only,
    this.footer,
  });

  final ShelfFilter filter;
  final ValueChanged<ShelfFilter> onFilter;

  /// 下拉里只列这些下标；null = 五套全列。
  final List<int>? only;

  /// 菜单底下那行灰字说明。
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final int raw = filter.sort.clamp(0, kSortLabels.length - 1);
    final List<int>? idx = only;
    final int sort = idx == null || idx.contains(raw) ? raw : idx.first;

    return PopupMenuButton<int>(
      // 当前方案名进 tooltip：按钮本身只剩一枚图标，名字得有地方看。
      tooltip: '排序方式：${kSortLabels[sort]}',
      onSelected: (int i) => onFilter(filter.copyWith(sortMode: 'chip', sort: i)),
      color: t.panel,
      itemBuilder: (BuildContext context) =>
          _sortMenuItems(context, sort, only: idx, footer: footer),
      child: Container(
        width: 28,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: t.panel2,
          border: Border.all(color: t.line),
          borderRadius: NRadius.r7,
        ),
        child: NIcon(NIc.sort, size: 14, color: t.muted),
      ),
    );
  }
}

/// 排序方案选择 —— 两套排序里的「控件那一路」。
///
/// 五套方案与设计稿的 `CHIPKEYS` 一致：记忆位置 / 名称 / 加入时间 /
/// 上次阅读 / 星级。点它轮换到下一项，点菜单直接选某一项。
///
/// ★ **与列头联动**：列表视图里点过列头之后，列排序接手，这个控件变灰。
/// 变灰不是禁用 —— 它照样可点，点一下就换回来（回到用户上次在这里选的
/// 那一项，不是回到默认）。这是整个设计里唯一一处「灰」表示「备选」而不是
/// 「不可用」的地方，所以两边的 tooltip 都把这层意思写出来了。
class _SortChip extends StatelessWidget {
  const _SortChip({required this.filter, required this.onFilter});

  final ShelfFilter filter;
  final ValueChanged<ShelfFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final int sort = filter.sort.clamp(0, kSortLabels.length - 1);
    final String label = kSortLabels[sort];
    // 列头在干活 → 这里退成备选态
    final bool off = !filter.byChip;

    return PopupMenuButton<int>(
      tooltip: off ? '点了改用这个排序' : '排序方式',
      onSelected: (int i) => onFilter(filter.copyWith(sortMode: 'chip', sort: i)),
      color: t.panel,
      itemBuilder: (BuildContext context) => _sortMenuItems(
        context,
        sort,
        showCheck: !off,
        footer: off ? '列头在排序 · 点上面任一项换回来' : '置顶的项始终排在最前',
      ),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: off ? t.bg : t.panel,
          border: Border.all(color: off ? t.line : t.line2),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            NIcon(NIc.sort, size: 13, color: off ? t.faint : t.muted),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, color: off ? t.faint : t.muted)),
            const SizedBox(width: 4),
            NIcon(NIc.down, size: 11, color: off ? t.line2 : t.faint),
          ],
        ),
      ),
    );
  }
}

// ── 网格视图 ──────────────────────────────────────────────────
class _BookGrid extends StatelessWidget {
  const _BookGrid({
    required this.books,
    required this.layout,
    required this.onOpen,
    required this.onMenu,
    required this.onRating,
    required this.onTags,
    required this.onAdd,
    required this.onReorder,
  });

  final List<Nb> books;
  final Layout layout;

  /// 拖拽落位：把 srcId 插到 targetId 的前/后（笔记本按「记忆位置」排）。
  final void Function(String srcId, String targetId, bool before) onReorder;
  final ValueChanged<Nb> onOpen;
  final void Function(Nb b, Offset at) onMenu;
  final ValueChanged<Nb> onRating;
  final ValueChanged<Nb> onTags;

  /// 网格里的加号卡。与文件夹那一行同形（虚线方块），因为两行都是封面网格 ——
  /// 位置也在第一格：翻着封面往下走，走到头想再建一个，视线不用回到右上角。
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double gap = 14;
        const double rowGap = gap + 4;
        // 每格最小 116 宽，据此算列数；再用剩余空间平分
        final int cols = ((c.maxWidth + gap) / (116 + gap)).floor().clamp(2, 12);
        // 空隙归格子（同 _FolderGrid 的说明）：spacing 变 0，每格自己带边距。
        // 这一格没有自己的 padding（外边距是上层面板给的），所以边距只能**按边
        // 给**：贴容器边、贴每排头尾的那一侧留 0，其余各留一半 —— 每排总宽仍是
        // cols*w + (cols-1)*gap、每排总高仍是 h + rowGap，卡片的位置与大小逐像素
        // 与从前一致，但格子之间的缝（横竖都）成了落点。
        // 空隙归谁：公摊给相邻两格 —— 指针落在哪一半就归哪一格。
        final double w = (c.maxWidth - gap * (cols - 1)) / cols - _wrapFit;
        final int n = books.length + 1;
        double lpadOf(int i) => i % cols == 0 ? 0 : gap / 2;
        double rpadOf(int i) => (i % cols == cols - 1 || i == n - 1) ? 0 : gap / 2;
        double tpadOf(int i) => i < cols ? 0 : rowGap / 2;
        double bpadOf(int i) => i >= n - cols ? 0 : rowGap / 2;
        EdgeInsets padOf(int i) => EdgeInsets.fromLTRB(lpadOf(i), tpadOf(i), rpadOf(i), bpadOf(i));
        double wOf(int i) => w + lpadOf(i) + rpadOf(i);
        return Wrap(
          spacing: 0,
          runSpacing: 0,
          children: <Widget>[
            SizedBox(
              width: wOf(0),
              child: Padding(
                padding: padOf(0),
                // 封面是 3:4 上下 + 下方元信息行，加号卡只占封面那一段高度，
                // 否则它会比邻座高出一截，整排看起来参差不齐。
                child: AspectRatio(
                  aspectRatio: layout.isCompact ? 0.70 : 0.72,
                  child: _AddCard(label: '新建笔记本', onTap: onAdd),
                ),
              ),
            ),
            for (int i = 0; i < books.length; i++)
              SizedBox(
                width: wOf(i + 1),
                // 外面这层接书籍库拖过来的书，里面那层接书架内部的重排。
                child: _BookDropTarget(
                  book: books[i],
                  child: _DragTile(
                    item: _DragItem(
                      kind: _DragKind.book,
                      id: books[i].id,
                      label: books[i].title,
                      pinned: bookPinned(books[i]),
                    ),
                    onReorder: onReorder,
                    onStillTap: () => onOpen(books[i]),
                    onStillHold: (Offset at) => onMenu(books[i], at),
                    child: Padding(
                      padding: padOf(i + 1),
                      child: _BookTile(
                        book: books[i],
                        compact: layout.isCompact,
                        pinned: bookPinned(books[i]),
                        onTap: () => onOpen(books[i]),
                        onMenu: (Offset at) => onMenu(books[i], at),
                        onRating: () => onRating(books[i]),
                        onTags: () => onTags(books[i]),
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
}

class _BookTile extends StatefulWidget {
  const _BookTile({
    required this.book,
    required this.compact,
    required this.pinned,
    required this.onTap,
    required this.onMenu,
    required this.onRating,
    required this.onTags,
  });

  final Nb book;
  final bool compact;
  final bool pinned;
  final VoidCallback onTap;
  final void Function(Offset at) onMenu;
  final VoidCallback onRating;
  final VoidCallback onTags;

  @override
  State<_BookTile> createState() => _BookTileState();
}

class _BookTileState extends State<_BookTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Nb b = widget.book;
    // 星级与标签一律走「当前值」（可能被列表视图或编辑窗改过），
    // 不能直接读 b.rating / b.tags —— 那是构建时常量，改完界面不会动。
    final int stars = ratingOf(b);
    final List<String> tags = tagsOf(b);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapUp: (TapUpDetails d) => widget.onMenu(d.globalPosition),
        onLongPressStart: (LongPressStartDetails d) => widget.onMenu(d.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // 封面：整格可点，悬停抬起
            AnimatedContainer(
              duration: NMotion.base,
              transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
              decoration: BoxDecoration(
                borderRadius: NRadius.r6,
                boxShadow: _hover ? NShadow.sh2 : NShadow.sh1,
              ),
              // 置顶角标要压在封面上，所以封面这层用 Stack 而不是直接放
              child: Stack(
                children: <Widget>[
                  AspectRatio(
                    aspectRatio: widget.compact ? 0.70 : 0.72,
                    child: NBookCover(
                      c1: b.c1,
                      c2: b.c2,
                      kind: b.kind,
                      title: b.title,
                      author: b.author,
                      progress: b.progress,
                      writing: b.writing,
                      radius: 6,
                    ),
                  ),
                  // 右上角只留「已置顶」图钉
                  if (widget.pinned)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: t.bg.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Tooltip(
                          message: '已置顶',
                          child: NIcon(NIc.pin, size: 12, color: t.accent2),
                        ),
                      ),
                    ),
                  // 「更多操作」挪到封面右下角，与文件夹卡片同一个角（统一风格）；
                  // 触摸端靠长按，两条路都通到同一个菜单。
                  if (_hover)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: t.bg.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Builder(
                          builder: (BuildContext ctx) => NIconButton(
                            ic: NIc.more,
                            size: 12,
                            tooltip: '更多操作',
                            onTap: () => widget.onMenu(_menuAnchorAt(ctx)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Text(
              b.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: t.text),
            ),
            const SizedBox(height: 2),
            Text(
              b.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: t.faint),
            ),
            const SizedBox(height: 5),
            // 星级 + 进度百分比。网格里星级也可点改分 —— 需求只点名了
            // 列表视图，但同一处数字点两次给两种结果最招人骂。
            Row(
              children: <Widget>[
                NStars(rating: stars, size: 10, onTap: widget.onRating),
                const Spacer(),
                Text(
                  b.progressLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: b.finished ? t.ok : t.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            NProgress(value: b.progress, color: b.finished ? t.ok : t.accent, height: 3),
            const SizedBox(height: 6),
            // 标签行：最多两个，超过就不显示（列表视图能看到全部）
            SizedBox(
              height: 15,
              child: tags.isEmpty
                  ? null
                  : Row(
                      children: <Widget>[
                        for (final String tg in tags.take(2)) ...<Widget>[
                          NTag(tg),
                          const SizedBox(width: 4),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── 列表视图（全字段）────────────────────────────────────────
class _BookList extends StatelessWidget {
  const _BookList({
    required this.books,
    required this.layout,
    required this.onOpen,
    required this.onMenu,
    required this.onRating,
    required this.onTags,
    required this.onAdd,
    required this.filter,
    required this.onFilter,
    required this.onReorder,
  });

  final List<Nb> books;

  /// 拖拽落位（列表按上下四分位定前后）。
  final void Function(String srcId, String targetId, bool before) onReorder;
  final Layout layout;
  final ValueChanged<Nb> onOpen;
  final void Function(Nb b, Offset at) onMenu;
  final ValueChanged<Nb> onRating;
  final ValueChanged<Nb> onTags;

  /// 列表里的加号行。
  ///
  /// 只在 [books] 为空时出现 —— 列表本来是用来横扫比对的，一长串行中间插
  /// 一条虚线会打断扫视节奏，也会和「点行选中」抢命中区。但**空的时候必须
  /// 有**：一屏空白里连一个可点的东西都没有，用户只能回头去右上角找按钮，
  /// 而空文件夹恰恰是最想往里加东西的地方。
  final VoidCallback onAdd;

  /// 列头要知道「现在谁在排序、按哪列、什么方向」，这全在筛选里。
  final ShelfFilter filter;

  /// 点列头 → 回传给书架，由它 setState 重建。列表自己不改状态：
  /// 改了之后右上角那个控件读不到，两套排序的联动就断了。
  final ValueChanged<ShelfFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      decoration: BoxDecoration(
        color: t.panel,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r9,
      ),
      child: Column(
        children: <Widget>[
          _ListHead(layout: layout, filter: filter, onFilter: onFilter),
          if (books.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: _AddRow(label: '新建笔记本', onTap: onAdd),
            )
          else
            for (int i = 0; i < books.length; i++)
              _BookDropTarget(
                book: books[i],
                child: _DragTile(
                  item: _DragItem(
                    kind: _DragKind.book,
                    id: books[i].id,
                    label: books[i].title,
                    pinned: bookPinned(books[i]),
                  ),
                  vertical: true,
                  onReorder: onReorder,
                  onStillTap: () => onOpen(books[i]),
                  onStillHold: (Offset at) => onMenu(books[i], at),
                  child: _BookRow(
                    book: books[i],
                    layout: layout,
                    last: i == books.length - 1,
                    pinned: bookPinned(books[i]),
                    onTap: () => onOpen(books[i]),
                    onMenu: (Offset at) => onMenu(books[i], at),
                    onRating: () => onRating(books[i]),
                    onTags: () => onTags(books[i]),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// 列宽比例 —— 表头和数据行必须用同一套，否则对不齐。
/// 这正是原版设计稿里最容易出错的地方，所以抽成常量共用。
class _Cols {
  const _Cols._();

  static const double cover = 30;
  static const double type = 46;
  static const double date = 82;
  static const double lastRead = 76;
  static const double stars = 62;
  static const double progress = 92;
  static const double tags = 108;
  // 名称与备注占剩余空间
  static const int nameFlex = 34;
  static const int remarkFlex = 26;
}

class _ListHead extends StatelessWidget {
  const _ListHead({required this.layout, required this.filter, required this.onFilter});

  final Layout layout;

  /// 两套排序的联动状态要从筛选里读：谁在干活、哪一列、什么方向。
  final ShelfFilter filter;

  /// 点列头 → 交给 `ShelfFilter.useColumn`。列头自己不记状态 ——
  /// 记了就有两份真相，切换视图或重进书架时其中一份会过期。
  final ValueChanged<ShelfFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final TextStyle style = TextStyle(fontSize: 10.5, color: t.faint, letterSpacing: 0.3);
    final List<Widget> cols = <Widget>[
      const SizedBox(width: _Cols.cover),
      Expanded(flex: _Cols.nameFlex, child: _head(context, '名称', 'name', style, alignLeft: true)),
      const SizedBox(width: 6),
      Text('类型', style: style),
      const SizedBox(width: _Cols.type - 24),
      if (layout.listShowSecondaryCols) ...<Widget>[
        SizedBox(
          width: _Cols.date,
          child: _head(context, '创建日期', 'created', style, alignLeft: true),
        ),
        SizedBox(
          width: _Cols.lastRead,
          child: _head(context, '上次阅读', 'last', style, alignLeft: true),
        ),
      ],
      SizedBox(width: _Cols.stars, child: _head(context, '星级', 'rating', style, alignLeft: true)),
      SizedBox(
        width: _Cols.progress,
        child: _head(context, '学习进度', 'progress', style, alignLeft: true),
      ),
      if (layout.listShowSecondaryCols) ...<Widget>[
        SizedBox(
          width: _Cols.tags,
          child: Text('标签', style: style),
        ),
      ],
      if (layout.listShowTertiaryCols)
        Expanded(
          flex: _Cols.remarkFlex,
          child: Text('备注', style: style),
        ),
    ];

    return Container(
      height: 32,
      padding: EdgeInsets.symmetric(horizontal: layout.isCompact ? 10 : 14),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(bottom: BorderSide(color: t.line)),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
      ),
      child: Row(
        children: <Widget>[
          // 表头左侧留出封面缩略图的空位
          for (final Widget w in cols) w,
        ],
      ),
    );
  }

  /// 一个可排序的列头。
  ///
  /// 为什么只有这几列能点：名称 / 创建日期 / 上次阅读 / 星级 / 学习进度
  /// 都是**有确定大小关系的量**，用户点它之后能预期「谁排前面」。
  /// 类型、标签、备注是文本或无序集合，按它们排出来的顺序没人看得懂，
  /// 所以连箭头都不给 —— 给一个点了没反应的箭头比不给更糟。
  Widget _head(
    BuildContext context,
    String label,
    String key,
    TextStyle style, {
    bool alignLeft = false,
  }) {
    final t = context.tok;
    // 只有「列排序在干活」且「就是这一列」时才算激活。控件排序时
    // 五列全是灰的 —— 这正是联动：一眼看出现在听谁的。
    final bool on = filter.sortMode == 'col' && filter.colKey == key;
    final bool desc = on && filter.colDesc;

    return Align(
      alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onFilter(filter.useColumn(key)),
          child: Tooltip(
            message: on
                ? (desc ? '按「$label」倒序 · 再点一下转正序' : '按「$label」正序 · 再点一下转倒序')
                : '按「$label」排序',
            waitDuration: const Duration(milliseconds: 420),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(label, style: style.copyWith(color: on ? t.accent2 : t.faint)),
                const SizedBox(width: 3),
                // 箭头只在激活时出现：五个灰箭头并排会显得整张表都在
                // 等着被点，而实际上此刻听的是右上角那个控件。
                if (on)
                  Transform.rotate(
                    angle: desc ? 3.1415926535897932 : 0,
                    child: NIcon(NIc.chevDown, size: 10, color: t.accent2),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookRow extends StatefulWidget {
  const _BookRow({
    required this.book,
    required this.layout,
    required this.last,
    required this.pinned,
    required this.onTap,
    required this.onMenu,
    required this.onRating,
    required this.onTags,
  });

  final Nb book;
  final Layout layout;
  final bool last;
  final bool pinned;
  final VoidCallback onTap;
  final void Function(Offset at) onMenu;
  final VoidCallback onRating;
  final VoidCallback onTags;

  @override
  State<_BookRow> createState() => _BookRowState();
}

class _BookRowState extends State<_BookRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Nb b = widget.book;
    final Layout l = widget.layout;
    // 行高留够，让 12px 正文有呼吸；触摸端再高一点
    final double rowH = l.isCompact ? 52 : 46;
    // 星级与标签读「当前值」：这两个格子点开就能改，
    // 读构建时常量的话改完界面不会动。
    final int stars = ratingOf(b);
    final List<String> tags = tagsOf(b);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        // 整行右键 = 这本书的菜单。行尾那个「更多操作」按钮走同一条路，
        // 触摸端长按也走同一条路 —— 三个入口一个出口。
        onSecondaryTapUp: (TapUpDetails d) => widget.onMenu(d.globalPosition),
        onLongPressStart: (LongPressStartDetails d) => widget.onMenu(d.globalPosition),
        child: AnimatedContainer(
          duration: NMotion.fast,
          height: rowH,
          padding: EdgeInsets.symmetric(horizontal: l.isCompact ? 10 : 14),
          decoration: BoxDecoration(
            color: _hover ? t.hover : Colors.transparent,
            border: widget.last ? null : Border(bottom: BorderSide(color: t.line)),
            borderRadius: widget.last
                ? const BorderRadius.vertical(bottom: Radius.circular(9))
                : null,
          ),
          child: Row(
            children: <Widget>[
              // 封面色条 —— 列表里认书靠颜色最快。
              // 置顶的书压一枚图钉在角上（同一格，不另开列，
              // 免得整张表的列宽都要跟着动）。
              SizedBox(
                width: _Cols.cover,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Container(
                        width: 20,
                        height: 26,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[b.c1, b.c2],
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      if (widget.pinned)
                        Positioned(
                          right: -3,
                          top: -3,
                          child: Tooltip(
                            message: '已置顶',
                            child: Container(
                              padding: const EdgeInsets.all(1.5),
                              decoration: BoxDecoration(
                                color: t.bg,
                                shape: BoxShape.circle,
                                border: Border.all(color: t.line),
                              ),
                              child: NIcon(NIc.pin, size: 9, color: t.accent2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // 名称 + 作者
              Expanded(
                flex: _Cols.nameFlex,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text(
                      b.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: t.text),
                    ),
                    if (!l.isCompact) ...<Widget>[
                      const SizedBox(height: 1),
                      Text(
                        b.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // 类型
              NTag(b.kind),
              const SizedBox(width: _Cols.type - 24),

              if (l.listShowSecondaryCols) ...<Widget>[
                SizedBox(
                  width: _Cols.date,
                  child: Text(b.created, style: TextStyle(fontSize: 11, color: t.muted)),
                ),
                SizedBox(
                  width: _Cols.lastRead,
                  child: Text(
                    // 需求：这一列显示**日期**，不是「多少天前」。
                    // 相对时间在开始页和状态栏用（Nb.lastReadAgo）。
                    b.lastReadLabel,
                    style: TextStyle(fontSize: 11, color: t.muted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],

              // 星级：点这一格直接弹评分窗（需求点名的一处）
              SizedBox(
                width: _Cols.stars,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: NStars(rating: stars, size: 11, onTap: widget.onRating),
                ),
              ),

              // 进度：条 + 百分比
              SizedBox(
                width: _Cols.progress,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: NProgress(
                        value: b.progress,
                        color: b.finished ? t.ok : t.accent,
                        height: 4,
                      ),
                    ),
                    const SizedBox(width: 7),
                    SizedBox(
                      width: 30,
                      child: Text(
                        b.progressLabel,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: b.finished ? t.ok : t.muted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // 标签：点这一格直接弹标签编辑窗（需求点名的一处）。
              // 命中区要盖满整列 —— 只在标签胶囊上挂手势的话，
              // 「没有标签」的那些书就没有任何可点的地方，而它们恰恰最需要点。
              //
              // ★ 高度必须写死。没有标签时里面的 Row 是空的，高度自然塌成 0，
              // 那么这一格虽然画得出来却点不中（命中区面积为零）——
              // 于是「没标签的书点一下就能加」这条正好失效在它最该生效的地方。
              if (l.listShowSecondaryCols)
                SizedBox(
                  width: _Cols.tags,
                  height: 24,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onTags,
                      child: Tooltip(
                        message: tags.isEmpty ? '点一下添加标签' : '点一下修改标签',
                        child: Row(
                          children: <Widget>[
                            if (tags.isNotEmpty) NTag(tags.first),
                            if (tags.length > 1) ...<Widget>[
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '+${tags.length - 1}',
                                  style: TextStyle(fontSize: 10, color: t.faint),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              if (l.listShowTertiaryCols)
                Expanded(
                  flex: _Cols.remarkFlex,
                  child: Text(
                    b.remark,
                    style: TextStyle(fontSize: 11, color: t.muted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),

              // 行尾操作：悬停才显形，避免平时干扰阅读
              if (!l.isCompact)
                AnimatedOpacity(
                  duration: NMotion.fast,
                  opacity: _hover ? 1 : 0,
                  child: const Row(
                    children: <Widget>[
                      SizedBox(width: 6),
                      NIconButton(ic: NIc.more, size: 22, tooltip: '更多操作'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 底部：计数 + 加载更多 ────────────────────────────────────
class _Footer extends StatelessWidget {
  const _Footer({
    required this.shown,
    required this.total,
    required this.folderId,
    required this.expanded,
    required this.onMore,
  });

  final int shown;
  final int total;
  final String? folderId;
  final bool expanded;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final String folderName = folderId == null || folderId == 'all'
        ? '全部笔记本'
        : kFolders.firstWhere((NbFolder f) => f.id == folderId).name;
    final bool more = total > shown;

    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            expanded ? '已显示全部 $total 本 · 文件夹：$folderName' : '已显示 $shown / $total 本 · 点「加载更多」看剩下的',
            style: TextStyle(fontSize: 11, color: t.faint),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (more)
          NPillButton(
            label: expanded ? '收起' : '加载更多',
            ic: expanded ? NIc.down : NIc.more,
            onTap: onMore,
          )
        else if (expanded)
          NPillButton(label: '收起', ic: NIc.down, onTap: onMore),
      ],
    );
  }
}
