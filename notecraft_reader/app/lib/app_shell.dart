// Notecraft · 应用外壳（暖纸 · 琥珀）
//
// 这是「登录之后看到什么」的那一层：进来先落在**开始页**，开始页给出
// 书架区 / 工作区 / 复习卡片 三个入口，点进去就是对应的那一区。
//
// 四个视图：开始页 / 书架 / 工作区 / 复习卡片。
// 档位（compact / medium / expanded）由 LayoutBuilder 现算，窗口缩放即时生效：
//   compact  → 底部导航 + 抽屉式左栏
//   medium   → 左侧 72px 图标轨
//   expanded → 完整左栏 + 顶栏内的区切换段
//
// 设计依据是 `_shots/` 里的截图（desk-02-* / tab-02-* / phone-02-*），
// 不是 design/ 目录 —— 后者只当素材与废案集。
//
// 配色：demo/tokens.dart 的 NoteTokens（暖纸 #FFFDF8 + 琥珀 #D97706）。
// 那份 token 的 v3–v10 十轮迭代过程记在 comment 里，也是本文件配色的唯一来源。

import 'package:flutter/material.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'demo/book_detail_window.dart';
import 'demo/detail_window.dart';
import 'demo/library_data.dart';
import 'demo/library_fab.dart';
import 'demo/library_window.dart';
import 'demo/markup_editor.dart';
import 'demo/review_area.dart';
import 'demo/search_window.dart';
import 'demo/settings_window.dart';
import 'demo/shelf_area.dart';
import 'demo/shell.dart';
import 'demo/start_page.dart';
import 'demo/tag_window.dart';
import 'demo/tokens.dart';
import 'demo/widgets.dart';
import 'demo/workspace_area.dart';
import 'reader/reader_highlights.dart';
import 'reader/reader_screen.dart';

/// 从网址参数读初始状态（网页版有效；桌面版没有 Uri.base query，就用默认值）。
class Boot {
  static final Map<String, String> q = Uri.base.queryParameters;

  /// 默认落在「开始页」—— 打开应用看到的第一屏。
  static AppView get view => switch (q['area']) {
    'shelf' => AppView.shelf,
    'workspace' => AppView.workspace,
    'review' => AppView.review,
    _ => AppView.start,
  };

  static bool get dark => q['theme'] == 'dark';

  /// 开始页的「继续阅读」等入口要能直接跳某个区。
  static AppView? get initial => q['area'] == null ? null : view;

  /// 一进来就直接打开第 N 本书（0 基）。自动截图用：Flutter web 把界面画在
  /// canvas 上，没有可点的 DOM 节点，「点书名 → 打开阅读器」这条路径
  /// 只能靠入参把界面直接摆到那个状态。
  static int? get readIndex => int.tryParse(q['read'] ?? '');

  /// 一进来就开着的「详细信息」窗口，逗号分隔。
  ///
  /// 两种写法：`?detail=folder:physics` 看文件夹，`?detail=book:系统之美` 看书名。
  /// 和 `?read=` 同样的理由 —— 详情窗只能靠右键开出来，而右键菜单在 canvas
  /// 上点不准，自动截图必须能从网址入参直接把窗口摆出来。
  ///
  /// 顺带支持 `?detailwin=min` 让第一个窗口以「最小化」状态开局，用来拍
  /// 右下角那一排还原按钮。
  static List<String> get detailKeys => <String>[
    for (final String s in (q['detail'] ?? '').split(','))
      if (s.trim().isNotEmpty) s.trim(),
  ];

  /// 开着的窗口是否一进来就最小化。
  static bool get detailMinimized => q['detailwin'] == 'min';

  /// 开着的窗口是否一进来就把右边那栏字段收起来（`?detailfields=closed`）。
  ///
  /// 和 `?detailwin=min` 同样的理由：收起按钮在窗口最右那条 20px 窄轨上，
  /// canvas 上点不准，要拍「收起来长什么样」只能从入参直接摆出来。
  static bool get detailFieldsClosed => q['detailfields'] == 'closed';

  /// 一进来就开着标签窗（`?tagwin=1`），并可先用 `?tag=重点` 选中某个标签。
  ///
  /// 和 `?detail=` / `?read=` 同一个理由：左栏那个放大镜在 canvas 上点不准，
  /// 「打开标签窗」这一步只能从网址入参摆出来。
  static bool get tagWindowOpen => q['tagwin'] == '1';

  /// 一进来就开着搜索窗（`?searchwin=1`），并可先用 `?q=制度` 带上关键词。
  ///
  /// 和上面几个入参同一个理由：顶栏那个搜索框在 canvas 上点不准，
  /// 「打开搜索窗 + 窗里有结果」这一态只能从网址入参摆出来。
  /// 只给 `?q=` 不给 `searchwin` 也照样开 —— 带了词就是要看结果。
  static bool get searchWindowOpen => q['searchwin'] == '1' || searchQuery.isNotEmpty;

  /// 一进来就开着设置窗（`?setwin=1`）。
  ///
  /// 和上面几个入参同一个理由：顶栏那个齿轮按钮在 canvas 上点不准，
  /// 「设置窗开着」这一态只能从网址入参摆出来（截图验收也靠它）。
  static bool get settingsWindowOpen => q['setwin'] == '1';

  static String get searchQuery => (q['q'] ?? '').trim();
}

/// 阅读器此刻该打开**哪本书**。
///
/// [readingBookId] 非空 ＝「从搜索窗点了一条摘录」，那就是摘录所属的那本书；
/// 空 ＝ 正常打开笔记本，读它的主力书。id 在库里查不到（库被换掉了）时回落到
/// 主力书 —— 宁可打开一本不对的，也不能白屏。
///
/// 提成顶层纯函数是为了能直接测：外壳的状态是私有的，而「打开的到底是哪本书」
/// 正是这一版要钉住的行为（见 test/book_sample_test.dart）。
Book? bookInReading(Library lib, Notebook nb, String? readingBookId) {
  final String? id = readingBookId;
  if (id != null) {
    final Book? b = lib.bookById(id);
    if (b != null) return b;
  }
  return lib.primaryBookOf(nb);
}

/// 阅读器那一刻要加载的样张：先定书（[bookInReading]），再按书挑
/// （[sampleAssetOf]）。**两个入口共用这一个**：从书架打开笔记本，与从搜索窗
/// 点一条摘录进书，挑出来的必须是同一份正文。
String readingAsset(Library lib, Notebook nb, String? readingBookId) =>
    sampleAssetOf(bookInReading(lib, nb, readingBookId));

/// 当前显示那本书要涂黄的东西：页号 → 那几段原文。
///
/// 只收**这本书**的摘录（外加本笔记本自己的笔记本级笔记）：摘录跟着书走，
/// 一个笔记本里可以装着好几本书，别的书的页号与这一本根本不是一回事 ——
/// 把它们也涂上，用户会在这一页上看到几段不属于这里的文字。
/// 空文本的摘录跳过：没有字就没有矩形可算。
Map<int, List<ReaderHighlight>> highlightsOfBook(
  Library lib,
  Notebook nb,
  String? bookId,
) {
  final List<Markup> markups = <Markup>[
    for (final Markup m in lib.markupsOf(nb))
      if (m.notebookId != null || m.bookId == bookId) m,
  ];
  if (markups.isEmpty) return const <int, List<ReaderHighlight>>{};
  final Map<int, List<ReaderHighlight>> out = <int, List<ReaderHighlight>>{};
  for (final Markup m in markups) {
    if (m.text.isEmpty) continue;
    (out[m.page] ??= <ReaderHighlight>[]).add(
      ReaderHighlight(markupId: m.id, text: m.text),
    );
  }
  return out;
}

class NotecraftApp extends StatefulWidget {
  const NotecraftApp({super.key});

  @override
  State<NotecraftApp> createState() => _NotecraftAppState();
}

class _NotecraftAppState extends State<NotecraftApp> {
  late ThemeMode _mode = Boot.dark ? ThemeMode.dark : ThemeMode.light;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Notecraft',
      debugShowCheckedModeBanner: false,
      theme: noteTheme(NoteTokens.light, Brightness.light),
      darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
      themeMode: _mode,
      // 这一层 Material 是给弹出菜单用的：PopupMenuButton 的菜单挂在根 Overlay 上，
      // 而 Overlay 之上的祖先链里没有 Material（Scaffold 在它下面），墨水层断言
      // 会判死。用 transparency 类型，不画底色、不吃命中、不改层级。
      home: Material(
        type: MaterialType.transparency,
        child: HomeShell(
          initial: Boot.initial,
          dark: _mode == ThemeMode.dark,
          onToggleTheme: () => setState(
            () => _mode = _mode == ThemeMode.light
                ? ThemeMode.dark
                : ThemeMode.light,
          ),
        ),
      ),
    );
  }
}

/// 外壳本体：顶栏 + （左栏 | 底部导航）+ 内容 + 状态栏。
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.dark,
    required this.onToggleTheme,
    this.initial,
  });

  final bool dark;
  final VoidCallback onToggleTheme;
  final AppView? initial;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late AppView _view = widget.initial ?? AppView.start;
  final GlobalKey<ScaffoldState> _scaffold = GlobalKey<ScaffoldState>();

  /// 正在读的那本笔记本。非 null 时内容区换成阅读器，但**顶栏留着** ——
  /// 顶栏上有标签页，读着这本想换那本得有个地方点。
  ///
  /// 它是**笔记本**不是书：打开一本笔记本 = 读它的主力书。书本身永远
  /// 不会出现在书架上，也不会出现在标签页里。
  Nb? _reading;

  /// 开过的笔记本（按打开顺序）。它们就是顶栏里那排可关的标签页。
  final List<Nb> _opened = <Nb>[];

  /// 「翻到这一页」。只在「从搜索窗点了一条摘录」之后有值 ——
  /// 那一下用户点名要看某一页，不能让他自己再翻回去。
  ///
  /// 它是**一次性的**：从书架正常开书、切标签、关标签都会清掉，
  /// 否则下一次开书会莫名其妙停在上次搜索的那一页。
  int? _focusPage;

  /// 正在读的那本书。null ＝ 读这个笔记本的**主力书**（[Nb.primary]）。
  ///
  /// 非 null 只发生在一种情况下：从搜索窗点了一条摘录。摘录跟着**书**走
  /// （见 Library.markupsOf），一个笔记本里可以装着好几本书 —— 点《政府论
  /// （上篇）》上的摘录就该打开它自己，而不是这个笔记本的主力书。
  /// 从书架开笔记本、切标签、关标签、切区都会清回 null（见各处赋值）。
  ///
  /// 顶栏标签仍然只认笔记本（[Nb]）：书不出现在标签里，这条语义没变。
  String? _readingBookId;

  @override
  void initState() {
    super.initState();
    // 搜索窗要把「打开这条摘录」交回来。方向是**这里塞给它**，
    // 搜索窗不 import 本文件（否则 app_shell ↔ search_window 成环）。
    openExcerpt = _openExcerpt;
    // 整库被换掉（导入 / 重新载入 / 撤销删除）时把整个外壳重画一遍：各区
    // 手里捏着的是旧库里的对象，没有这条通知就会一直显示旧内容。普通写库
    // 不走这里（数据层不通知界面，那是另一个约定，见 LibraryHub 的类注释）。
    hub.generation.addListener(_onLibraryChanged);
    // `?read=N`：一进来就打开第 N 本书。截图验证用，见 Boot.readIndex。
    final int? i = Boot.readIndex;
    if (i != null && i >= 0 && i < kBooks.length) _openBook(kBooks[i]);
    _openBootDetails();
    // `?tagwin=1`：一进来就开着标签窗。截图验证用，见 Boot.tagWindowOpen。
    if (Boot.tagWindowOpen) tagWindow.show();
    // `?searchwin=1&q=制度`：一进来就开着搜索窗并带着关键词。
    if (Boot.searchWindowOpen) searchWindow.show(query: Boot.searchQuery);
    // `?setwin=1`：一进来就开着设置窗。截图验证用，见 Boot.settingsWindowOpen。
    if (Boot.settingsWindowOpen) settingsWindow.show();
  }

  /// 打开一本笔记本：内容区切过去，顶栏补一个标签（已经开过就不重复加）。
  void _openBook(Nb b) {
    if (!_opened.any((Nb x) => x.title == b.title)) _opened.add(b);
    setState(() {
      _reading = b;
      // 正常开书要「从上次读到的地方接着读」，不是从上次搜索的那一页开始。
      _focusPage = null;
      // 也不是从上一条摘录的那本书开始：回到笔记本自己的主力书。
      _readingBookId = null;
    });
  }

  /// 从搜索窗点了一条摘录：进这本书、翻到那一页，并让那一页把原文涂黄。
  ///
  /// 打开的是**摘录所属的那本书**（[bookId]），不是笔记本的主力书：一个
  /// 笔记本里可以装着好几本书，而摘录跟着书走。bookId 为空（笔记本级笔记）
  /// 时读主力书。顶栏标签仍然是这个笔记本 —— 那一条语义没变。
  ///
  /// 涂黄不需要在这里记「涂哪一段」—— 页面会把**这本书**的摘录一起算出来
  /// （见 [highlightsOfBook]），用户点的那条自然在里面。
  void _openExcerpt(Nb nb, int page, String markupId, String? bookId) {
    if (!_opened.any((Nb x) => x.title == nb.title)) _opened.add(nb);
    setState(() {
      _reading = nb;
      _readingBookId = bookId;
      _focusPage = page;
    });
  }

  /// 点书页上的黄块 → 开这条摘录的编辑窗。
  ///
  /// 黄块只带得回 markupId（它是页上唯一稳定的身份）。笔记本得从库里反查：
  /// 摘录挂在笔记本下面，写库的每个 api 都要「笔记本 id + 摘录 id」这一对。
  void _openMarkupEditor(String markupId) {
    for (final nb in hub.lib.notebooks) {
      for (final m in hub.lib.markupsOf(nb)) {
        if (m.id == markupId) {
          markupEditor.open(notebookId: nb.id, markupId: markupId);
          return;
        }
      }
    }
  }

  /// 编辑窗写库之后叫一声：数据层不通知界面，而阅读器那一层的黄块文字
  /// 就是 Markup.text —— 改了得让阅读器重新算一遍矩形。
  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  /// 当前这本书要涂黄的东西：页号 → 那几段原文。
  ///
  /// 「当前这本书」由 [_readingBookId] 定（见 [bookInReading]）—— 一个笔记本
  /// 里装着好几本书时，只涂正在显示的那一本的摘录：别的书的页号和这一本不是
  /// 一回事，一起涂上就是几段莫名其妙的黄块。判据与内容在 [highlightsOfBook]
  /// 里，这里只负责把状态读出来。
  Map<int, List<ReaderHighlight>> _highlightsOf(Nb nb) => highlightsOfBook(
        hub.lib,
        nb.nb,
        bookInReading(hub.lib, nb.nb, _readingBookId)?.id,
      );

  /// 关掉一个书籍标签。关的是当前这本就退回原来那一区。
  void _closeBookTab(String title) {
    setState(() {
      _opened.removeWhere((Nb x) => x.title == title);
      if (_reading?.title == title) {
        _reading = null;
        _readingBookId = null;
        _focusPage = null;
      }
    });
  }

  void _closeTab(String id) {
    if (id.startsWith('book:')) _closeBookTab(id.substring(5));
  }

  void _pickTab(String id) {
    if (id.startsWith('book:')) {
      final String title = id.substring(5);
      for (final Nb b in _opened) {
        if (b.title == title) {
          setState(() {
            _reading = b;
            // 切回来就是「接着读」，不是「回到上次搜索的那一页」，
            // 也不是「回到上次搜索的那本书」。
            _readingBookId = null;
            _focusPage = null;
          });
          return;
        }
      }
      return;
    }
    // 三个区是常驻标签，点它就离开阅读。
    setState(() {
      _reading = null;
      _readingBookId = null;
    });
    switch (id) {
      case 'area:shelf':
        _go(AppView.shelf);
      case 'area:workspace':
        _go(AppView.workspace);
      case 'area:review':
        _go(AppView.review);
      case 'area:start':
        _go(AppView.start);
    }
  }

  /// 顶栏标签表：三个区常驻在最前面，后面接开过的书。
  List<TopTab> get _tabs => <TopTab>[
    for (final StartupArea a in StartupArea.values)
      TopTab(
        id: 'area:${a.name}',
        label: a.label,
        ic: a.ic,
        closable: false,
      ),
    for (final Nb b in _opened)
      TopTab(id: 'book:${b.title}', label: b.title, ic: NIc.bookOpen),
  ];

  String? get _activeTab {
    final Nb? r = _reading;
    if (r != null) return 'book:${r.title}';
    return _view.area == null ? null : 'area:${_view.area!.name}';
  }

  /// `?detail=folder:physics,book:系统之美`：一进来就把这些详情窗摆出来。
  ///
  /// 在 initState 里开而不是在 build 里开：build 会被调很多次，在里面开窗
  /// 等于每次重画都往 `detailWindows` 里塞一遍。这里只跑一次。
  void _openBootDetails() {
    final List<String> keys = Boot.detailKeys;
    if (keys.isEmpty) return;
    for (final String k in keys) {
      final int sep = k.indexOf(':');
      if (sep <= 0) continue;
      final String kind = k.substring(0, sep);
      final String name = k.substring(sep + 1);
      if (kind == 'folder') {
        for (final NbFolder f in kFolders) {
          if (f.id == name) detailWindows.openFolder(f);
        }
      } else if (kind == 'book') {
        for (final Nb b in kBooks) {
          if (b.title == name) detailWindows.openBook(b);
        }
      }
    }
    if (Boot.detailMinimized && detailWindows.open.isNotEmpty) {
      detailWindows.toggleMinimize(detailWindows.open.first.id);
    }
    if (Boot.detailFieldsClosed && detailWindows.open.isNotEmpty) {
      final String id = detailWindows.open.last.id;
      detailWindows.edit(id, (DetailWindowState w) => w.fieldsOpen = false);
    }
  }

  void _go(AppView v) => setState(() {
    _view = v;
    // 从标签页/左栏切区就是离开阅读 —— 否则内容区还是那本书，
    // 但左栏高亮的却是别的区，看着像坏了。
    _reading = null;
    _readingBookId = null;
    _focusPage = null;
  });

  @override
  void dispose() {
    // 回调指向本 State 的方法，不清掉就是一条悬空引用（热重载/多开时会串台）。
    // 只在确实是自己挂的那条上清，避免踩掉别人挂的。
    if (openExcerpt == _openExcerpt) openExcerpt = null;
    hub.generation.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _goArea(StartupArea a) => _go(viewOfArea(a));

  /// 点左栏一个标签 → 切到书架，由书架按这个标签筛。
  ///
  /// 走 [shelfTagRequest] 而不是给 ShelfArea 传参：书架那个 State 可能
  /// 早就活着了（用户第二次点标签时），构造参数变了它也不会重走 initState，
  /// 结果就是「第一个标签生效、后面全部没反应」。
  void _pickTag(String tag) {
    setState(() {
      _view = AppView.shelf;
      _reading = null;
      _readingBookId = null;
      _focusPage = null;
    });
    shelfTagRequest.value = tag;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Nb? reading = _reading;
    // 阅读器这一刻要打开的那本书：从摘录进来时是**摘录所属的书**，
    // 否则是这个笔记本的主力书（见 [bookInReading]）。
    final Book? readingBook = reading == null
        ? null
        : bookInReading(hub.lib, reading.nb, _readingBookId);

    return Scaffold(
      key: _scaffold,
      backgroundColor: t.bg,
      // 手机档才用抽屉装左栏；桌面/平板左栏常驻，这里给空
      drawer: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) =>
            Layout.of(c).isCompact
            ? NavDrawer(
                view: _view,
                onNav: _go,
                close: () => Navigator.of(context).maybePop(),
              )
            : const SizedBox.shrink(),
      ),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints c) {
                final l = Layout.of(c);

                // 阅读时内容区整块让给阅读器，但**顶栏留着** —— 顶栏上有
                // 标签页，读着这本想换那本得有个地方点。
                final Widget body = reading != null
                    ? ReaderScreen(
                        // key 里带上书：同一个笔记本里换一本书（比如从搜索窗
                        // 点了另一本书的摘录）必须让 ReaderScreen 重建 —— 它
                        // 只在建的时候读一次 asset，不重建就还是上一本的正文。
                        // 同一个 key 只是翻页（[focusPage]），那边走
                        // reader_page 自己的 goTo，不需要重建。
                        key: ValueKey<String>(
                            '${reading.title}@${readingBook?.id ?? ''}'),
                        asset: readingAsset(hub.lib, reading.nb, _readingBookId),
                        title: reading.title,
                        dark: widget.dark,
                        // 书里存的是「读到第几页」，从那儿接着读。取 0 基。
                        // 刚从搜索窗点了一条摘录的话，那一页优先 —— 用户点名
                        // 要看的是它，不是「上次读到哪」。
                        page:
                            _focusPage ??
                            (reading.read > 0 ? reading.read - 1 : 0),
                        focusPage: _focusPage,
                        highlights: _highlightsOf(reading),
                        onClose: () => _closeBookTab(reading.title),
                        onToggleTheme: widget.onToggleTheme,
                        onTapHighlight: _openMarkupEditor,
                      )
                    : switch (_view) {
                        AppView.start => StartPage(
                          onGo: _goArea,
                          // 开始页的「继续阅读」直接开书 —— 不必先绕到书架再点一次
                          onOpenBook: _openBook,
                        ),
                        AppView.shelf => ShelfArea(
                          onGoArea: _goArea,
                          onOpenBook: _openBook,
                        ),
                        AppView.workspace => const WorkspaceArea(),
                        AppView.review => const ReviewArea(),
                      };

                return Column(
                  children: <Widget>[
                    TopBar(
                      dark: widget.dark,
                      layout: l,
                      view: _view,
                      onToggleTheme: widget.onToggleTheme,
                      onHome: () => _go(AppView.start),
                      onMenu: l.isCompact
                          ? () => _scaffold.currentState?.openDrawer()
                          : null,
                      tabs: _tabs,
                      activeId: _activeTab,
                      onTab: _pickTab,
                      onTabClose: _closeTab,
                      onSearch: () => searchWindow.show(),
                      onSettings: settingsWindow.show,
                    ),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // 读书时左栏收起来：书页要的是整幅宽度，
                          // 而且这时候左栏那些入口点了也是离开阅读。
                          if (l.showSideNav && reading == null)
                            SideNav(
            view: _view,
            layout: l,
            onNav: _go,
            // 放大镜 → 标签窗；点一个标签 → 切到书架并按它筛。
            //
            // 两件事都交给外壳而不是让左栏自己去开：左栏不认识书架，
            // 书架也不认识左栏，它们只共享一个「当前该显示什么」的意图。
            onSearchTags: tagWindow.show,
            onPickTag: _pickTag,
            // 「所有笔记本」= 我不筛了，回全库。传空串表示「清掉筛选」，
            // 不是「按名为空的标签筛」—— 后者会得到零条结果。
            onAllNotebooks: () => _pickTag(''),
          ),
                          Expanded(
                            // 切页淡入，符合设计稿 200–300ms 的动效约定
                            child: AnimatedSwitcher(
                              duration: NMotion.slow,
                              switchInCurve: Curves.easeOut,
                              switchOutCurve: Curves.easeIn,
                              child: KeyedSubtree(
                                key: ValueKey<String>(
                                  reading?.title ?? _view.name,
                                ),
                                child: body,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!l.useBottomNav) StatusBar(view: _view, layout: l),
                    if (l.useBottomNav) BottomNav(view: _view, onNav: _go),
                  ],
                );
              },
            ),
          ),
          // 「详细信息」浮层盖在最上面。
          //
          // 它**不铺挡板** —— 底下的书架照样能点、能滚、能右键。这正是它
          // 与 `showDialog` 的分工：弹窗要「先处理我」，窗口只是「多摆一个」，
          // 用户可以一边开着三本书的详情一边继续翻书架。
          //
          // 挂在 Scaffold.body 而不是 MaterialApp.builder：这一层要盖住顶栏、
          // 左栏、状态栏（窗口压在它们上面才像窗口），但不必盖住系统级的东西。
          Positioned.fill(
            child: DetailLayer(onOpenBook: _openBook),
          ),
          // 书籍库压在详情窗**之上**：从「笔记本详情 → 新增书」打开选书窗时，
          // 用户要看的正是那扇新窗，不能被底下的详情窗盖住。
          const Positioned.fill(child: LibraryLayer()),
          // 标签窗在最上层：它和书籍库是平级的窗口，但用户点开标签窗时
          // 就是「现在要整理标签」，被别的窗盖住等于没打开。
          //
          // 双击一行笔记本 → 交给外壳去开：标签窗只管「点了哪一个」，
          // 不认识阅读器。
          Positioned.fill(child: TagLayer(onOpenNotebook: _openBook)),
          // 搜索窗在最最上层：它是「我现在就要找东西」，被任何窗口盖住都算没打开。
          // 点结果 → 开详情窗（不直接进阅读器：阅读器那条线在另一个会话里改，
          // 而且从搜索结果直接跳正文会丢掉「这本书在哪个笔记本里」这一层上下文）。
          const Positioned.fill(child: SearchLayer()),
          // 设置窗再压一层：它是「停下来看看落盘状态」，用户刚点了齿轮，
          // 被任何一个窗口盖住都等于没打开。
          const Positioned.fill(child: SettingsLayer()),
          // 摘录编辑窗：点黄块打开它，所以它在最上层（正在编辑的那张卡片
          // 不该被别的窗盖住）。onChanged 让外壳重建阅读器，黄块文字跟着变。
          Positioned.fill(child: MarkupEditorLayer(onChanged: _onLibraryChanged)),
          // 书的详情窗再压一层：从书籍库（或别处）点「看这本书」时，
          // 用户要看的就是这扇新窗。它和笔记本详情窗（DetailLayer）是两扇
          // 不同的窗 —— 那扇看的是「笔记本 + 主力书」，这扇看的是书本身。
          const Positioned.fill(child: BookDetailLayer()),
          // 书籍库悬浮钮压在最上面：它要浮在阅读页、工作区、复习区、书架
          // 之上。visible 为假时这一层是零尺寸，不挡任何东西。
          const Positioned.fill(child: LibraryFabLayer()),
        ],
      ),
    );
  }
}
