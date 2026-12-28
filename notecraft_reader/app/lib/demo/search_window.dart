// Notecraft · 搜索窗
//
// 一个窗口，三类结果：笔记本 / 标签 / 摘录原文。
//
// 三条口径（见 design/DECISIONS-search-v2.md 的 D2）：
//   1. 索引层已经限了 limit，界面不再二次全扫；
//   2. 单字查询只命中书名 / 标签 / 文件夹名（索引层就只查 meta），界面必须
//      把这件事说出来，否则用户以为「搜不到」是 bug；
//   3. 输入防抖 250ms + 请求版本号：每次查询带一个自增号，回来时号对不上就丢弃。
//      现在是同步内存索引，版本号看着多余 —— 但 M4 换 SQLite FTS5 后查询会
//      变成异步，那时它就是唯一挡得住「慢查询覆盖新结果」的东西。
//
// 显示原文而不是索引文本：SearchHit.text 是归一化过的（全半角转半角 + 小写），
// 直接拿去显示会把用户的原文改掉，所以一律回查 Markup / MarkupBlock 的原文。

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'detail_window.dart';
import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 搜索窗的开关。
///
/// 和 tag_window.dart 的 [tagWindow] 同一套写法：一个 ChangeNotifier + 一个
/// 全局单例 + 一个 ListenableBuilder 包住的浮层。理由也相同 —— 顶栏那个
/// 搜索框在 canvas 上点不准，自动截图只能靠网址入参把窗口摆出来。
class SearchWindowController extends ChangeNotifier {
  bool _open = false;
  String _seed = '';

  bool get isOpen => _open;

  /// 打开时要预填的关键词（`?searchwin=1&q=制度` 用）。
  String get seed => _seed;

  void show({String? query}) {
    _seed = query ?? '';
    if (_open) {
      // 已经开着：只换关键词，不重建窗口（保住用户拖到的位置）。
      notifyListeners();
      return;
    }
    _open = true;
    notifyListeners();
  }

  void hide() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle() {
    if (_open) {
      hide();
    } else {
      show();
    }
  }
}

final SearchWindowController searchWindow = SearchWindowController();

/// 「把这条摘录打开给我看」。
///
/// 参数是笔记本（顶栏标签认的就是它）、0 基页号、那条摘录的 id，以及**摘录
/// 所属那本书的 id** —— 页号决定翻到哪，id 决定把哪一段涂黄，bookId 决定进
/// 哪一本书：一个笔记本里装着好几本书（摘录跟着书走），照笔记本的主力书打开
/// 会翻到另一本的正文上。bookId 可为空（笔记本级笔记），那时读主力书。
typedef ExcerptOpener = void Function(
  Nb nb,
  int page,
  String markupId,
  String? bookId,
);

/// 外壳在这里挂上「进书 + 翻页 + 涂黄」。
///
/// 方向是**外壳 → 搜索窗**：搜索窗只认识这个变量，不认识外壳，
/// 否则 app_shell ↔ search_window 就成环了。
/// 没人挂（比如纯组件测试）时为 null，[_open] 退回原来的「打开属性详情窗」。
ExcerptOpener? openExcerpt;

enum _Group { notebook, folder, tag, excerpt }

String _groupLabel(_Group g) => switch (g) {
  _Group.notebook => '笔记本',
  _Group.folder => '文件夹',
  _Group.tag => '标签',
  _Group.excerpt => '摘录原文',
};

/// 一条已经「还原成人话」的结果。
///
/// 索引给的是 SearchHit（归一化文本 + 一个 ownerId），界面要的是书名、页码、
/// 原文。这一层就是那个翻译。
class _Resolved {
  const _Resolved({
    required this.group,
    required this.title,
    required this.sub,
    required this.body,
    required this.ic,
    this.nb,
    this.folder,
    this.page,
    this.markupId,
    this.bookId,
  });

  final _Group group;
  final String title;
  final String sub;
  final String body;
  final NIc ic;
  final Nb? nb;
  final NbFolder? folder;

  /// 摘录行的 0 基页号与摘录 id —— 「进书并涂黄」靠这两个。
  /// 别的组（笔记本 / 文件夹 / 标签）没有「某一页上的某一段」，都是 null。
  final int? page;
  final String? markupId;

  /// 这条摘录**属于哪本书**（[Markup.bookId]，可为空）。打开时靠它挑正文：
  /// 摘录跟着书走，笔记本的主力书不一定是这一段所在的那一本。
  final String? bookId;
}

class _Results {
  const _Results(this.rows, this.total);
  final List<_Resolved> rows;
  final int total;
}

/// 浮层：搜索窗开着就画，关着什么都不占。
class SearchLayer extends StatelessWidget {
  const SearchLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: searchWindow,
      builder: (BuildContext c, Widget? _) => searchWindow.isOpen
          ? const _SearchWindow()
          : const SizedBox.shrink(),
    );
  }
}

class _SearchWindow extends StatefulWidget {
  const _SearchWindow();

  @override
  State<_SearchWindow> createState() => _SearchWindowState();
}

class _SearchWindowState extends State<_SearchWindow> {
  late final InMemorySearchIndex _index;
  final TextEditingController _q = TextEditingController();
  Timer? _debounce;

  /// 请求版本号：回来时对不上就丢弃（异步化之后才有用，见文件头）。
  int _req = 0;

  String _query = '';
  List<_Resolved> _rows = const <_Resolved>[];
  int _total = 0;

  Offset? _pos;

  /// 输入框的焦点。autofocus 的胜负是「同一帧里谁先要」—— 顶栏那个搜索框也
  /// 在抢，所以打开后再显式要一次（见 initState 末尾）。
  final FocusNode _focus = FocusNode(debugLabel: 'search-field');

  /// 结果区里「当前选中」那一行在 _rows 里的下标。-1 = 没得选（空结果）。
  /// 结果一出来就选第一条：打完字直接回车就能开，不用先按一下 ↓。
  int _sel = -1;

  /// 每行一个 GlobalKey —— 「把选中行滚进可视区」要靠它拿到那一行的 RenderObject。
  /// 按序号复用（不随查询重建），列表重画时元素不搬家。
  final List<GlobalKey> _rowKeys = <GlobalKey>[];

  /// 结果列表的滚动控制器。选中行还没被建出来时（ListView 懒构建）拿不到它的
  /// element，只能靠这个估个位置先滚过去。
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    // 每次打开都重建索引：摘录会被改、会被删，而索引只有 12 张卡片 + 小域，
    // 重建的代价远小于「搜到一条已经不存在的东西」的代价。
    _index = InMemorySearchIndex();
    rebuildIndex(_index, hub.lib);

    _q.text = searchWindow.seed;
    final String seed = _q.text.trim();
    if (seed.isNotEmpty) {
      // 网址入参带词进来：跳过防抖，第一帧就有结果。
      _apply(seed);
    }

    // 打开就落到输入框里，用户不用先点一下才能打字。autofocus 管的是
    // 「这一帧里谁先要焦点」，顶栏那个搜索框可能先一步拿到 —— 这里等到
    // 这一轮的 autofocus 都结算完了再要一次，一定落在本窗的输入框上。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _scroll.dispose();
    _q.dispose();
    super.dispose();
  }

  void _apply(String raw) {
    final _Results r = _resolve(raw);
    _query = raw;
    _adoptRows(r.rows);
    _total = r.total;
  }

  void _runSearch() {
    final int my = ++_req;
    final String q = _q.text.trim();
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _rows = const <_Resolved>[];
        _total = 0;
      });
      return;
    }
    final _Results r = _resolve(q);
    if (my != _req) return;
    setState(() {
      _query = q;
      _adoptRows(r.rows);
      _total = r.total;
    });
    _revealSelection();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _runSearch);
  }

  void _clear() {
    _debounce?.cancel();
    _req++;
    setState(() {
      _q.clear();
      _query = '';
      _rows = const <_Resolved>[];
      _total = 0;
      _sel = -1;
      _rowKeys.clear();
    });
  }

  // ── 键盘 ──────────────────────────────────────────────────────────

  /// 结果换了一批：选中行回到第一条，行的 GlobalKey 也跟着对齐。
  void _adoptRows(List<_Resolved> rows) {
    _rows = rows;
    _sel = rows.isEmpty ? -1 : 0;
    _ensureRowKeys(rows.length);
  }

  /// GlobalKey 按序号复用：查询换了几轮，同一个下标的 key 还是同一个，
  /// 元素不搬家（鼠标停在哪一行的 hover 状态也不会被清掉）。
  void _ensureRowKeys(int n) {
    while (_rowKeys.length < n) {
      _rowKeys.add(GlobalKey(debugLabel: 'search-row-${_rowKeys.length}'));
    }
    if (_rowKeys.length > n) {
      _rowKeys.removeRange(n, _rowKeys.length);
    }
  }

  /// 这个浮层里所有按键的总入口。
  ///
  /// 挂在包住整个窗口的 [Focus] 上：焦点在输入框里，按键从输入框往上冒泡，
  /// 所以这里比框架默认的文本编辑快捷键（WidgetsApp 那一层的 Shortcuts）
  /// 先看到 —— ↓ / ↑ / 回车都能在这里截下来，不会被输入框先吃掉。
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // 输入法正在组字（拼音候选框开着）时，回车的归属是输入法：抢过来用户
    // 就永远选不中候选词。Esc 例外 —— 关窗没有歧义，任何时候都该管用。
    if (_q.value.composing.isValid &&
        e.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    switch (e.logicalKey) {
      case LogicalKeyboardKey.escape:
        searchWindow.hide();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _moveSelection(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _moveSelection(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        _submit();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  /// ↓ / ↑。到顶 / 到底就停住 —— 不越界，也不绕圈。
  void _moveSelection(int delta) {
    if (_rows.isEmpty) return;
    final int last = _rows.length - 1;
    final int next =
        _sel < 0 ? (delta > 0 ? 0 : last) : (_sel + delta).clamp(0, last);
    if (next == _sel) return;
    setState(() => _sel = next);
    _revealSelection();
  }

  /// 回车：打开当前选中的那一条 —— 与鼠标点那一行走同一个 [_open]，
  /// 所以「摘录进书涂黄 / 笔记本、文件夹开详情窗」的行为完全一致。
  void _submit() {
    // 一次回车可能两条路都到：硬件键盘的 Enter（[_onKey]）和输入法的
    // done action（TextField.onSubmitted）。开过一条就不再开第二条。
    if (!mounted || !searchWindow.isOpen) return;
    _debounce?.cancel();
    // 防抖还没到点就回车（打完字立刻按）：先把这一轮搜出来，否则打开的
    // 是上一轮的陈旧结果。_runSearch 是同步的，请求版本号扔掉的只是
    // 「回来晚了的那一次」，这里就是最新的一次。
    if (_q.text.trim() != _query) _runSearch();
    final int i = _sel;
    if (i >= 0 && i < _rows.length) _open(_rows[i]);
  }

  /// 把选中行滚进可视区。列表长的时候（最多 200 条命中）不做这件事，用户
  /// 按 ↓ 就是在屏幕外「空按」。
  void _revealSelection() => _reveal(exactOnly: false);

  /// [exactOnly] = 这一趟只做精确判断（给估算出来的那次补一刀），不再回头
  /// 估算 —— 否则「估算 → 补一刀 → 又估算」会自己转圈：行高不完全一样，
  /// maxScrollExtent 每帧都在微动，滚动动画永远走不完。
  void _reveal({required bool exactOnly}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sel < 0 || _sel >= _rowKeys.length) return;
      final BuildContext? row = _rowKeys[_sel].currentContext;
      if (row == null) {
        // 选中的那一行还没被建出来：ListView 懒构建，连按 ↓ 时选中会跑在
        // 滚动前面，还没滚到的行压根没有 element。
        if (!exactOnly) _scrollByIndex();
        return;
      }
      final ScrollableState? sc = Scrollable.maybeOf(row);
      final RenderObject? rowObj = row.findRenderObject();
      final RenderObject? viewObj = sc?.context.findRenderObject();
      if (rowObj is! RenderBox || viewObj is! RenderBox) return;
      final Rect r = rowObj.localToGlobal(Offset.zero) & rowObj.size;
      final Rect v = viewObj.localToGlobal(Offset.zero) & viewObj.size;
      // 整行已经看得见就不动 —— 否则每按一下 ↓ 列表都要跟着抖一下。
      final double? alignment =
          r.bottom > v.bottom ? 1.0 : (r.top < v.top ? 0.0 : null);
      if (alignment == null) return;
      unawaited(Scrollable.ensureVisible(
        row,
        alignment: alignment,
        duration: NMotion.fast,
        curve: Curves.easeOut,
      ));
    });
  }

  /// 目标行还没建出来时的兜底：按「第几条 / 一共几条」的比例估一个滚动位置。
  /// 行高不完全一样，估出来只是近似，所以滚完再精确对一次 —— 那时候目标行
  /// 已经被建出来了，判断是准的。
  void _scrollByIndex() {
    if (!_scroll.hasClients || _rows.length <= 1) return;
    final ScrollPosition pos = _scroll.position;
    final double at = pos.maxScrollExtent * _sel / (_rows.length - 1);
    final double to = at.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((to - pos.pixels).abs() < 1) return;
    unawaited(pos
        .animateTo(to, duration: NMotion.fast, curve: Curves.easeOut)
        .whenComplete(() => _reveal(exactOnly: true)));
  }

  // ── 索引结果 → 人话 ────────────────────────────────────────────────

  _Results _resolve(String raw) {
    final Library lib = hub.lib;
    final SearchResult res = _index.search(raw, limit: 200);
    final List<_Resolved> notes = <_Resolved>[];
    final List<_Resolved> folders = <_Resolved>[];
    final List<_Resolved> tags = <_Resolved>[];
    final List<_Resolved> excerpts = <_Resolved>[];

    for (final SearchHit h in res.hits) {
      if (h.kind == SearchKind.meta) {
        final BookFolder? f = lib.folderById(h.ownerId);
        if (f != null) {
          folders.add(_Resolved(
            group: _Group.folder,
            title: f.name,
            sub: '${lib.notebooksIn(f.id).length} 本',
            body: '',
            ic: NIc.folder,
            folder: NbFolder(f),
          ));
          continue;
        }
        final Notebook? nb = lib.notebookById(h.ownerId);
        if (nb == null) continue;
        // 同一个 ownerId 下可能挂着「笔记本名」和「某个标签」两条 meta，
        // 靠文本是否等于笔记本名区分。
        if (normalizeForSearch(nb.name) == h.text) {
          notes.add(_Resolved(
            group: _Group.notebook,
            title: nb.name,
            sub: '${lib.markupsOf(nb).length} 条摘录',
            body: '',
            ic: NIc.notebook,
            nb: Nb(nb),
          ));
        } else {
          // 文件夹备注的载体也躺在 tags 表里，它不是真标签：搜到也不显示。
          final String label = _tagLabel(lib, h.text);
          if (label.isEmpty) continue;
          tags.add(_Resolved(
            group: _Group.tag,
            title: label,
            sub: '在「${nb.name}」里',
            body: '',
            ic: NIc.tag,
            nb: Nb(nb),
          ));
        }
        continue;
      }

      // 摘录：父级原文或子块批注，都回到整张卡片。
      final Markup? m = h.isBlock
          ? lib.markupOfBlock(h.blockId ?? '')
          : lib.markupById(h.ownerId);
      if (m == null) continue;
      final Notebook? owner = _ownerOf(lib, m.id);
      if (owner == null) continue;
      final String body = h.isBlock ? _blockText(m, h.blockId ?? '') : m.text;
      excerpts.add(_Resolved(
        group: _Group.excerpt,
        title: owner.name,
        sub: '第 ${m.page} 页',
        body: body,
        ic: NIc.mark,
        nb: Nb(owner),
        page: m.page,
        markupId: m.id,
        bookId: m.bookId,
      ));
    }

    return _Results(
      <_Resolved>[...notes, ...folders, ...tags, ...excerpts],
      res.total,
    );
  }

  /// 把命中的规范化文本翻回标签的显示名。返回空串 = 这条不是真标签
  /// （文件夹备注的载体混在 tags 表里，判据见 library_data.dart 的
  /// isFolderRemarkTag）—— 调用方据此跳过它。
  String _tagLabel(Library lib, String normalized) {
    for (final Tag t in lib.tags) {
      if (normalizeForSearch(t.name) != normalized) continue;
      if (isFolderRemarkTag(t.name)) return '';
      return t.name;
    }
    return normalized;
  }

  String _blockText(Markup m, String blockId) {
    for (final MarkupBlock b in m.blocks) {
      if (b.id == blockId) return b.text;
    }
    return m.text;
  }

  /// 这条摘录归哪个笔记本：第一个能看到它的那个。返回第一个就天然去重 ——
  /// 书级摘录可能被好几个笔记本看到，但搜索结果只出一条。
  Notebook? _ownerOf(Library lib, String markupId) =>
      markupNotebookOf(lib, markupId);

  void _open(_Resolved r) {
    // 摘录优先走「进书 + 翻页 + 涂黄」：用户搜到一句话，想看的是它在书里的
    // 位置，而不是又开一层属性面板再自己翻过去。没人挂回调时（纯组件测试）
    // 退回原来的行为，至少不丢响应。
    final ExcerptOpener? open = openExcerpt;
    if (r.group == _Group.excerpt &&
        open != null &&
        r.nb != null &&
        r.page != null &&
        r.markupId != null) {
      open(r.nb!, r.page!, r.markupId!, r.bookId);
    } else if (r.folder != null) {
      detailWindows.openFolder(r.folder!);
    } else if (r.nb != null) {
      detailWindows.openBook(r.nb!);
    }
    searchWindow.hide();
  }

  // ── 画 ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // 键盘总入口包在最外面。焦点在输入框里，按键从输入框往上冒泡，所以
    // [_onKey] 比框架默认的文本编辑快捷键（WidgetsApp 那一层的 Shortcuts）
    // 先看到 —— ↓ / ↑ / 回车 / Esc 都能在这里截下来。
    // canRequestFocus: false —— 它只是个按键中转站，不参与焦点走动，免得
    // 跟输入框抢焦点。
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _onKey,
      child: _frame(),
    );
  }

  /// 窗口本体：尺寸跟着可用空间走，位置可以被标题栏拖。
  Widget _frame() {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext c, BoxConstraints box) {
        final double w = (box.maxWidth - 80).clamp(360.0, 860.0);
        final double h = (box.maxHeight - 80).clamp(300.0, 640.0);
        final Offset at = _pos ??
            Offset(
              (box.maxWidth - w) / 2,
              ((box.maxHeight - h) / 2 - 16).clamp(8.0, double.infinity),
            );
        final Offset clamped = Offset(
          at.dx.clamp(8.0, (box.maxWidth - w - 8).clamp(8.0, double.infinity)),
          at.dy.clamp(8.0, (box.maxHeight - h - 8).clamp(8.0, double.infinity)),
        );
        return Stack(
          children: <Widget>[
            Positioned(
              left: clamped.dx,
              top: clamped.dy,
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
                      boxShadow: NShadow.sh3,
                    ),
                    child: ClipRRect(
                      borderRadius: NRadius.r12,
                      child: Column(
                        children: <Widget>[
                          _titleBar(t),
                          Expanded(child: _body(t)),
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
    final String sub = _query.isEmpty ? '书名、标签、摘录原文一起搜' : '$_total 条结果';
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        onPanUpdate: (DragUpdateDetails d) =>
            setState(() => _pos = (_pos ?? Offset.zero) + d.delta),
        child: Container(
          height: 44,
          padding: const EdgeInsets.only(left: 13, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.search, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text('搜索',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.text)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ],
                ),
              ),
              NIconButton(
                ic: NIc.close,
                tooltip: '关闭',
                size: 26,
                onTap: searchWindow.hide,
              ),
              const SizedBox(width: 2),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(NoteTokens t) {
    final bool single = _query.runes.length == 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _searchRow(t),
          if (single) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                NIcon(NIc.info, size: 12, color: t.faint),
                const SizedBox(width: 6),
                Text(
                  '单字搜索只查书名与标签',
                  style: TextStyle(fontSize: 10.5, color: t.faint),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Container(height: 1, color: t.line),
          const SizedBox(height: 6),
          Expanded(child: _results(t)),
        ],
      ),
    );
  }

  Widget _searchRow(NoteTokens t) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: t.panel2,
        borderRadius: NRadius.r7,
        border: Border.all(color: t.line),
      ),
      child: Row(
        children: <Widget>[
          NIcon(NIc.search, size: 13, color: t.faint),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              controller: _q,
              focusNode: _focus,
              autofocus: true,
              onChanged: _onChanged,
              // 输入法的「完成」键也走 [Focus.onKeyEvent] 那条路：组字过程中
              // 回车往往先被输入法吃掉、只回一个 done action（[_onKey] 看不到）。
              // 两条路都进 [_submit]，靠 searchWindow.isOpen 去重。
              onSubmitted: (String _) => _submit(),
              style: TextStyle(fontSize: 12.5, color: t.text),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索笔记本、标签、摘录原文…',
                hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
              ),
            ),
          ),
          if (_q.text.isNotEmpty)
            NIconButton(
              ic: NIc.close,
              tooltip: '清空',
              size: 20,
              onTap: _clear,
            ),
        ],
      ),
    );
  }

  Widget _results(NoteTokens t) {
    if (_query.isEmpty) {
      return const NEmpty(
        ic: NIc.search,
        title: '搜笔记本、标签、摘录原文',
        hint: '两个字以上直接搜；单字只查书名与标签',
      );
    }
    if (_rows.isEmpty) {
      return NEmpty(
        ic: NIc.search,
        title: '没有找到「$_query」',
        hint: '换个说法试试，或者少写几个字',
      );
    }
    return ListView(
      controller: _scroll,
      padding: EdgeInsets.zero,
      children: _list(t),
    );
  }

  List<Widget> _list(NoteTokens t) {
    final List<Widget> out = <Widget>[];
    _Group? last;
    // 行的 GlobalKey 数量要跟结果数对齐（组标题不占行号）。
    _ensureRowKeys(_rows.length);
    int ri = -1;
    for (final _Resolved r in _rows) {
      ri++;
      if (r.group != last) {
        last = r.group;
        out.add(Padding(
          padding: EdgeInsets.only(top: out.isEmpty ? 2 : 14, bottom: 6),
          child: Row(
            children: <Widget>[
              Text(
                _groupLabel(r.group),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: t.muted,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Container(height: 1, color: t.line)),
            ],
          ),
        ));
      }
      out.add(_ResultRow(
        key: _rowKeys[ri],
        r: r,
        query: _query,
        selected: ri == _sel,
        onTap: () => _open(r),
      ));
    }
    return out;
  }
}

class _ResultRow extends StatefulWidget {
  const _ResultRow({
    super.key,
    required this.r,
    required this.query,
    required this.selected,
    required this.onTap,
  });

  final _Resolved r;
  final String query;

  /// 键盘的「当前选中行」。底色（t.active）+ 描边（t.accent2）双重标记 ——
  /// 鼠标 hover 只是划过，这一行是回车会打开的那条，得让人一眼看出来。
  final bool selected;

  final VoidCallback onTap;

  @override
  State<_ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<_ResultRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final _Resolved r = widget.r;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (PointerEnterEvent e) => setState(() => _hover = true),
      onExit: (PointerExitEvent e) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: NMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: widget.selected
                ? t.active
                : (_hover ? t.hover : Colors.transparent),
            borderRadius: NRadius.r7,
            // 均匀描边（透明时不显形，但 1px 内缩一直在），所以选中 / 未选中
            // 之间不会有布局跳动。
            border: Border.all(
              color: widget.selected ? t.accent2 : Colors.transparent,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: NIcon(
                  r.ic,
                  size: 13,
                  color: (_hover || widget.selected) ? t.accent2 : t.faint,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            r.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: t.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          r.sub,
                          style: TextStyle(fontSize: 10.5, color: t.faint),
                        ),
                      ],
                    ),
                    if (r.body.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      _marked(r.body, widget.query, t),
                    ],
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

/// 正文里把命中的那几个字标出来。找不到就整段原样显示 ——
/// 归一化（全角转半角）会让个别命中在原文里对不上位置，那时不该乱切。
Widget _marked(String text, String query, NoteTokens t) {
  final String q = query.trim();
  final int i = q.isEmpty ? -1 : text.toLowerCase().indexOf(q.toLowerCase());
  final TextStyle base = TextStyle(
    fontSize: 11.5,
    height: 1.45,
    color: t.muted,
  );
  if (i < 0) {
    return Text(text, maxLines: 3, overflow: TextOverflow.ellipsis, style: base);
  }
  return Text.rich(
    TextSpan(
      children: <TextSpan>[
        TextSpan(text: text.substring(0, i)),
        TextSpan(
          text: text.substring(i, i + q.length),
          style: TextStyle(color: t.accent2, fontWeight: FontWeight.w600),
        ),
        TextSpan(text: text.substring(i + q.length)),
      ],
    ),
    maxLines: 3,
    overflow: TextOverflow.ellipsis,
    style: base,
  );
}
