// Notecraft · 标签窗
//
// 左栏那个放大镜点开的就是这里。它做三件事，而这三件事必须放在一起：
//
//   1. **看**：标签云按用量排，颜色就是标签自己的颜色。
//   2. **整理分类法**：改名、换色、删掉整个标签。
//   3. **就地改标签**：下面那一列是「挂着这个标签的笔记本」，每行的标签
//      格可以直接增删。
//
// 为什么第 2 件只能在这儿做、不能塞进笔记本的右键菜单：`removeTag(nb, t)`
// 只摘掉这一本上的 `t`，`deleteTag(t)` 是把这个标签整个删掉、全库一起消失。
// 前者是编辑内容，后者是编辑分类法。做成同一个按钮之后，用户想「摘掉我
// 这本书的标签」时会把全库的分类删掉，而且是静默删、没有确认。
//
// 为什么第 3 件必须在这儿做：用户是顺着标签找过来的，来意往往正是「这几本
// 里有一本贴错了」。让他再跳去书架、再开详情窗、再改标签，等于绕两圈。
//
// 窗口外壳与书籍库共用同一套（同一个 NShadow.sh3、同一个圆角、同一个标题栏
// 拖动手势）—— 它俩是平级的「窗口」，不是弹窗。

import 'package:flutter/material.dart';

import 'item_menu.dart' show showTextPrompt;
import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 换色面板。八个颜色够用，且都是暖纸底上看得清的深色。
///
/// 刻意与 [kFolderPalette] 分开写：文件夹色和标签色是两套语义，将来任何
/// 一套要调，都不该牵连另一套。
const List<int> _kTagPalette = <int>[
  0xFFD97706, 0xFFE11D48, 0xFF2563EB, 0xFF0D9488,
  0xFF7C3AED, 0xFF15803D, 0xFFB45309, 0xFF92400C,
];

/// 打开 / 关闭标签窗。
///
/// 做成 ChangeNotifier 而不是 `showDialog`：标签窗要能一边开着、一边让用户
/// 看到底下的书架（用户常常是「看看这个标签下有哪几本，再决定删不删」）。
/// dialog 会先吞掉所有交互，视线也被挡板压暗。
class TagWindowController extends ChangeNotifier {
  bool _open = false;

  bool get isOpen => _open;

  void show() {
    if (_open) return;
    _open = true;
    notifyListeners();
  }

  void hide() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle() => _open ? hide() : show();
}

final TagWindowController tagWindow = TagWindowController();

/// 把标签窗挂进 `Scaffold.body` 的 `Stack`。
///
/// 不铺挡板 —— 与详情窗、书籍库同一条理由：窗口只是「多摆一个」，
/// 不是「先处理我」。
class TagLayer extends StatelessWidget {
  const TagLayer({super.key, this.onOpenNotebook});

  /// 双击一个笔记本 → 打开它去读。
  ///
  /// 交给外壳：标签窗只管「用户点了哪一个」，不认识阅读器。
  final ValueChanged<Nb>? onOpenNotebook;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tagWindow,
      builder: (BuildContext context, Widget? _) => tagWindow.isOpen
          ? _TagWindow(onOpenNotebook: onOpenNotebook)
          : const SizedBox.shrink(),
    );
  }
}

class _TagWindow extends StatefulWidget {
  const _TagWindow({this.onOpenNotebook});

  final ValueChanged<Nb>? onOpenNotebook;

  @override
  State<_TagWindow> createState() => _TagWindowState();
}

class _TagWindowState extends State<_TagWindow> {
  final TextEditingController _q = TextEditingController();

  /// 当前选中的标签。空串表示「还没选」，这时按第一个可见标签走。
  String _sel = '';

  /// 正在等用户确认「删掉整个标签」的那个标签名。空串 = 没有待确认的删除。
  ///
  /// 做成**就地确认条**而不是弹一个确认框：删标签的后果要在原地讲清楚
  /// （「会从 N 个笔记本上一并摘掉」），而弹框会把这一屏整个盖住，用户
  /// 看不见自己正要删的是哪一个。
  String _confirmDel = '';

  /// 只看常用标签（≥3 个笔记本）。标签多了以后，云里一大半是只挂过一次的，
  /// 而用户找的通常是那几个常用的。
  bool _commonOnly = false;

  /// 窗口位置。null = 还没拖过，按默认位摆。
  Offset? _pos;

  /// 每行「加标签」输入框的当前内容。
  final Map<String, String> _adding = <String, String>{};
  String _addingFor = '';

  /// 下面那一列里被选中的笔记本 id。
  ///
  /// 与书架列表守同一套规矩（用户 m12669 定的）：**单击选中、双击打开**。
  /// 这一列存在的意义是「顺着标签找过来、就地改标签」，而改标签要点胶囊、
  /// 点 ×、点「+ 加标签」—— 整行都算「打开」的话，手一抖就飞出这个窗了。
  String _selNb = '';

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  List<String> get _all => kTags.map((({String name, int count}) t) => t.name).toList();

  List<String> get _shown {
    final String q = _q.text.trim();
    Iterable<String> list = _all;
    if (_commonOnly) {
      list = list.where((String t) => notebooksWithTag(t).length >= 3);
    }
    if (q.isNotEmpty) {
      list = list.where((String t) => t.contains(q));
    }
    return list.toList();
  }

  String get _current {
    final List<String> shown = _shown;
    if (_sel.isNotEmpty && _all.contains(_sel)) return _sel;
    return shown.isEmpty ? '' : shown.first;
  }

  List<Nb> get _hits => _current.isEmpty ? <Nb>[] : notebooksWithTag(_current);

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = (c.maxWidth - 80).clamp(320.0, 920.0);
        final double h = (c.maxHeight - 80).clamp(300.0, 620.0);
        final Offset at =
            _pos ??
            Offset((c.maxWidth - w) / 2, ((c.maxHeight - h) / 2 - 16).clamp(8.0, double.infinity));
        final Offset clamped = Offset(
          at.dx.clamp(8.0, (c.maxWidth - w - 8).clamp(8.0, double.infinity)),
          at.dy.clamp(8.0, (c.maxHeight - h - 8).clamp(8.0, double.infinity)),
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
              NIcon(NIc.tag, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              // 标题吃掉中间全部空余（Expanded 而不是 Flexible + Spacer）：
              // 用 Flexible 的话两个 flex:1 会均分剩余空间，按钮被顶到中间去。
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text(
                      '标签',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${_all.length} 个 · 颜色属于标签自己，换一次全库一起改',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ],
                ),
              ),
              NIconButton(
                ic: NIc.addFolder,
                tooltip: '新建一个空标签',
                size: 26,
                onTap: _newTag,
              ),
              const SizedBox(width: 2),
              NIconButton(
                ic: NIc.close,
                tooltip: '关闭',
                size: 26,
                onTap: tagWindow.hide,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(NoteTokens t) {
    final String cur = _current;
    final List<Nb> hits = _hits;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _searchRow(t),
          const SizedBox(height: 10),
          _cloud(t),
          if (_confirmDel.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            _confirmStrip(t),
          ],
          const SizedBox(height: 12),
          Container(height: 1, color: t.line),
          const SizedBox(height: 10),
          _hitsHead(t, cur, hits.length),
          const SizedBox(height: 6),
          Expanded(
            child: hits.isEmpty
                ? NEmpty(
                    ic: NIc.tag,
                    title: cur.isEmpty ? '还没有任何标签' : '没有笔记本挂「$cur」',
                    hint: cur.isEmpty
                        ? '在笔记本详情里加一个标签，它就会出现在这儿'
                        : '可以把标签删掉，或者在这里给别的笔记本加上它',
                  )
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: hits.length,
                    itemBuilder: (BuildContext context, int i) =>
                        _row(t, hits[i], last: i == hits.length - 1),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _searchRow(NoteTokens t) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Container(
            height: 30,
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
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: 12, color: t.text),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '搜索标签',
                      hintStyle: TextStyle(fontSize: 12, color: t.faint),
                    ),
                  ),
                ),
                if (_q.text.isNotEmpty)
                  NIconButton(
                    ic: NIc.close,
                    tooltip: '清空',
                    size: 20,
                    onTap: () => setState(_q.clear),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        NChip(
          label: '全部',
          count: _all.length,
          on: !_commonOnly,
          onTap: () => setState(() => _commonOnly = false),
        ),
        const SizedBox(width: 6),
        NChip(
          label: '常用',
          on: _commonOnly,
          onTap: () => setState(() => _commonOnly = true),
        ),
      ],
    );
  }

  Widget _cloud(NoteTokens t) {
    final List<String> shown = _shown;
    final String cur = _current;
    if (shown.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          _q.text.trim().isEmpty ? '还没有标签。' : '没有匹配「${_q.text.trim()}」的标签。',
          style: TextStyle(fontSize: 12, color: t.faint),
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 150),
      child: SingleChildScrollView(
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final String name in shown)
              _TagPill(
                name: name,
                count: notebooksWithTag(name).length,
                color: tagColor(name),
                on: name == cur && _confirmDel.isEmpty,
                onTap: () => setState(() {
                  _sel = name;
                  _confirmDel = '';
                  _addingFor = '';
                }),
                onDelete: () => setState(() {
                  _sel = name;
                  _confirmDel = _confirmDel == name ? '' : name;
                }),
                onMenu: (Offset at) => _tagMenu(at, name),
              ),
          ],
        ),
      ),
    );
  }

  Widget _confirmStrip(NoteTokens t) {
    final int n = notebooksWithTag(_confirmDel).length;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: t.rose.withValues(alpha: 0.10),
        borderRadius: NRadius.r8,
        border: Border.all(color: t.rose.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: <Widget>[
          NIcon(NIc.trash, size: 14, color: t.rose),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              // 说清楚后果。只写「确定删除吗」的话，用户不知道这是
              // 「从这一本摘掉」还是「全库删掉」—— 那正是最容易搞错的地方。
              n == 0
                  ? '删掉标签「$_confirmDel」？它现在没有挂任何笔记本。'
                  : '删掉标签「$_confirmDel」？会从 $n 个笔记本上一并摘掉，笔记本本身不受影响。',
              style: TextStyle(fontSize: 11.5, color: t.text),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => setState(() => _confirmDel = ''),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 26),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(
              '取消',
              style: TextStyle(fontSize: 11.5, color: t.muted),
            ),
          ),
          const SizedBox(width: 4),
          NPillButton(
            label: '删掉整个标签',
            ic: NIc.trash,
            primary: true,
            onTap: () {
              final int removed = deleteTag(_confirmDel);
              final String name = _confirmDel;
              setState(() {
                _confirmDel = '';
                _sel = '';
              });
              showToast(context, '已删掉标签「$name」，从 $removed 个笔记本上摘掉');
            },
          ),
        ],
      ),
    );
  }

  Widget _hitsHead(NoteTokens t, String cur, int n) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  cur.isEmpty ? '标签下的笔记本' : '标签「$cur」下的笔记本',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: t.accent2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$n 个 · 标签可直接在这一列改',
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ],
          ),
        ),
        if (cur.isNotEmpty)
          NPillButton(
            label: '改名 / 换色…',
            ic: NIc.edit,
            tooltip: '也可以右键标签',
            onTap: () => _tagMenu(
              Offset(MediaQuery.of(context).size.width / 2 - 80, 260),
              cur,
            ),
          ),
      ],
    );
  }

  Widget _row(NoteTokens t, Nb nb, {required bool last}) {
    final bool adding = _addingFor == nb.id;
    final bool on = _selNb == nb.id;
    // 列宽照设计稿 `.trow`：名称 1fr / N 本 52 / 主力书名 1fr / 星级 74 /
    // 进度 60 / 上次 82 / 标签 1.15fr。
    //
    // 为什么要把「主力书名」单列出来：一行里只有一个「名称」，而笔记本的
    // 名字和它主力书的名字经常不一样（「制度与治理」读的是《制度基因》）。
    // 少了这一列，用户在这屏上分不清哪个是笔记本、哪个是书。
    return Container(
      decoration: BoxDecoration(
        color: on ? t.accentSoft : null,
        border: last ? null : Border(bottom: BorderSide(color: t.line)),
      ),
      child: GestureDetector(
        // 单击只选中、双击才打开（用户 m12669 定的规矩，与书架列表一致）。
        // 这一列存在的意义是「就地改标签」，整行都算打开的话手一抖就飞了。
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selNb = on ? '' : nb.id),
        onDoubleTap: () {
          widget.onOpenNotebook?.call(nb);
          // 打开之后这个窗就没必要留着了：用户已经去看正文了。
          tagWindow.hide();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              // ★ flex 是**整数倍**，不是 "1.15fr"。名称给 100、标签给 115，
              // 两者才是同一个量级；写 flex:1 配 flex:115 会让名称列被压到
              // 只剩几个像素，整列文字全被省略号吞掉。
              Expanded(
                flex: 100,
                child: Row(
                  children: <Widget>[
                    NIcon(NIc.notebook, size: 14, color: t.accent2),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        nb.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: t.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 52,
                child: Text(
                  '${nb.books.length} 本',
                  style: TextStyle(fontSize: 11, color: t.faint),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 100,
                child: Text(
                  nb.primary?.title ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: t.faint),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 74,
                child: NStars(rating: nb.rating, size: 10),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 60,
                child: Text(
                  nb.progressLabel,
                  style: TextStyle(fontSize: 11, color: t.faint),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 82,
                child: Text(
                  nb.lastReadLabel,
                  style: TextStyle(fontSize: 11, color: t.faint),
                ),
              ),
              const SizedBox(width: 10),
              // 标签格。**整格都可交互**：没有标签的笔记本在这里恰恰最需要
              // 被点到，把命中区做成胶囊大小等于让它们点不着。
              Expanded(
                flex: 115,
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    for (final String tag in nb.tags)
                      _RemovableTag(
                        label: tag,
                        color: tagColor(tag),
                        onRemove: () {
                          removeTag(nb, tag);
                          setState(() {});
                        },
                      ),
                    if (adding)
                      _InlineAdd(
                        key: ValueKey<String>('add-${nb.id}'),
                        suggestions: _suggestionsFor(nb),
                        onPick: (String v) {
                          addTag(nb, v);
                          setState(() {
                            _addingFor = '';
                            _adding.remove(nb.id);
                          });
                        },
                        onCancel: () => setState(() {
                          _addingFor = '';
                          _adding.remove(nb.id);
                        }),
                      )
                    else
                      _AddTagChip(
                        onTap: () => setState(() => _addingFor = nb.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 这个笔记本还没挂的常见标签。
  ///
  /// 直接给一个空输入框等于让用户自己回忆「我都用过哪些标签」—— 那是让他
  /// 做我们的工作。已经挂在它身上的先滤掉。
  List<String> _suggestionsFor(Nb nb) {
    final List<String> all = _all;
    return all
        .where((String t) => !nb.tags.contains(t))
        .take(3)
        .toList();
  }

  Future<void> _newTag() async {
    final String? name = await showTextPrompt(
      context,
      title: '新建标签',
      subtitle: '空标签不会自动消失 —— 它等着你挂到笔记本上',
      hint: '例如：重点',
      confirmLabel: '新建',
    );
    if (name == null || !mounted) return;
    final bool ok = ensureTag(name);
    setState(() => _sel = name.trim());
    if (!ok) showToast(context, '标签「${name.trim()}」已经存在');
  }

  /// 右键菜单：改名 / 换色 / 删掉整个标签。
  ///
  /// 顺序从最轻到最重：改名最常做，删除最危险，放最后并且带一次确认。
  Future<void> _tagMenu(Offset at, String name) async {
    final NoteTokens t = context.tok;
    final String? picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(at, at),
        Offset.zero & MediaQuery.of(context).size,
      ),
      color: t.panel,
      shape: RoundedRectangleBorder(
        borderRadius: NRadius.r9,
        side: BorderSide(color: t.line2),
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          height: 34,
          enabled: false,
          child: Row(
            children: <Widget>[
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: tagColor(name),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'rename',
          height: 34,
          child: Text('改名…', style: TextStyle(fontSize: 12.5, color: t.text)),
        ),
        PopupMenuItem<String>(
          value: 'color',
          height: 34,
          child: Text('换色…', style: TextStyle(fontSize: 12.5, color: t.text)),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'delete',
          height: 34,
          child: Row(
            children: <Widget>[
              NIcon(NIc.trash, size: 13, color: t.rose),
              const SizedBox(width: 7),
              Text(
                '删掉整个标签',
                style: TextStyle(fontSize: 12.5, color: t.rose),
              ),
            ],
          ),
        ),
      ],
    );
    if (picked == null || !mounted) return;

    switch (picked) {
      case 'rename':
        final String? next = await showTextPrompt(
          context,
          title: '标签改名',
          subtitle: '新名字已经存在时会合并成一条',
          initial: name,
          hint: '标签名',
        );
        if (next == null || !mounted) return;
        final int n = renameTag(name, next);
        setState(() => _sel = next.trim());
        showToast(context, '已改名，$n 个笔记本跟着变');
      case 'color':
        final int? c = await _pickColor(name);
        if (c == null || !mounted) return;
        recolorTag(name, c);
        setState(() {});
      case 'delete':
        setState(() {
          _sel = name;
          _confirmDel = name;
        });
    }
  }

  Future<int?> _pickColor(String name) {
    final NoteTokens t = context.tok;
    final int cur = tagColor(name).toARGB32();
    return showDialog<int>(
      context: context,
      builder: (BuildContext context) => Dialog(
        backgroundColor: t.panel,
        shape: RoundedRectangleBorder(
          borderRadius: NRadius.r9,
          side: BorderSide(color: t.line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '换色 · $name',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '颜色属于标签本身，换一次全库同名的一起改',
                  style: TextStyle(fontSize: 11.5, color: t.faint),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final int c in _kTagPalette)
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(c),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Color(c),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: c == cur ? t.text : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: c == cur
                              ? const Center(
                                  child: NIcon(
                                    NIc.check,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 标签云里的一颗。
class _TagPill extends StatefulWidget {
  const _TagPill({
    required this.name,
    required this.count,
    required this.color,
    required this.on,
    required this.onTap,
    required this.onDelete,
    required this.onMenu,
  });

  final String name;
  final int count;
  final Color color;
  final bool on;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final void Function(Offset at) onMenu;

  @override
  State<_TagPill> createState() => _TagPillState();
}

class _TagPillState extends State<_TagPill> {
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
        onSecondaryTapUp: (TapUpDetails d) => widget.onMenu(d.globalPosition),
        child: Container(
          height: 26,
          padding: const EdgeInsets.only(left: 8, right: 3),
          decoration: BoxDecoration(
            color: widget.on
                ? widget.color.withValues(alpha: 0.14)
                : (_hover ? t.hover : t.panel2),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: widget.on
                  ? widget.color.withValues(alpha: 0.55)
                  : t.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                widget.name,
                style: TextStyle(
                  fontSize: 11.5,
                  color: widget.on ? t.text : t.muted,
                  fontWeight: widget.on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${widget.count}',
                style: TextStyle(fontSize: 10, color: t.faint),
              ),
              const SizedBox(width: 3),
              // 删除按钮只在悬停或选中时露面 —— 云里二三十颗标签，
              // 每颗都常驻一个 × 会让整片糊成一片。
              Opacity(
                opacity: (_hover || widget.on) ? 1 : 0,
                child: NIconButton(
                  ic: NIc.close,
                  tooltip: '删掉整个标签',
                  size: 20,
                  onTap: widget.onDelete,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 笔记本行里那颗带 × 的标签。
class _RemovableTag extends StatelessWidget {
  const _RemovableTag({
    required this.label,
    required this.color,
    required this.onRemove,
  });

  final String label;
  final Color color;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '从这个笔记本上摘掉「$label」',
      waitDuration: const Duration(milliseconds: 420),
      child: Container(
        height: 21,
        padding: const EdgeInsets.only(left: 5, right: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: NRadius.r5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(label, style: TextStyle(fontSize: 9.5, color: color)),
            const SizedBox(width: 2),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: NIcon(NIc.close, size: 9, color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「+ 加标签」那颗假胶囊。点开换成一个输入框 + 候选。
class _AddTagChip extends StatefulWidget {
  const _AddTagChip({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_AddTagChip> createState() => _AddTagChipState();
}

class _AddTagChipState extends State<_AddTagChip> {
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
          height: 21,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: NRadius.r5,
            border: Border.all(
              color: _hover ? t.accent : t.line2,
              // 虚线做不到（Flutter 没有 dashed border），改用细边 + 淡色，
              // 观感上同样是「这里还没填东西」。
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              NIcon(NIc.plus, size: 10, color: _hover ? t.accent : t.faint),
              const SizedBox(width: 3),
              Text(
                '加标签',
                style: TextStyle(
                  fontSize: 9.5,
                  color: _hover ? t.accent : t.faint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 内联输入框 + 常用候选。
class _InlineAdd extends StatefulWidget {
  const _InlineAdd({
    super.key,
    required this.suggestions,
    required this.onPick,
    required this.onCancel,
  });

  final List<String> suggestions;
  final ValueChanged<String> onPick;
  final VoidCallback onCancel;

  @override
  State<_InlineAdd> createState() => _InlineAddState();
}

class _InlineAddState extends State<_InlineAdd> {
  final TextEditingController _c = TextEditingController();
  final FocusNode _f = FocusNode();

  @override
  void initState() {
    super.initState();
    // 点开就能打字 —— 少一次点击。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _f.requestFocus();
    });
    _f.addListener(() {
      if (!_f.hasFocus && mounted) widget.onCancel();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    _f.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: 108,
          height: 22,
          child: TextField(
            controller: _c,
            focusNode: _f,
            style: TextStyle(fontSize: 11, color: t.text),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              hintText: '输入标签，回车',
              hintStyle: TextStyle(fontSize: 10.5, color: t.faint),
              filled: true,
              fillColor: t.panel2,
              border: OutlineInputBorder(
                borderRadius: NRadius.r5,
                borderSide: BorderSide(color: t.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: NRadius.r5,
                borderSide: BorderSide(color: t.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: NRadius.r5,
                borderSide: BorderSide(color: t.accent),
              ),
            ),
            onSubmitted: (String v) {
              if (v.trim().isNotEmpty) widget.onPick(v.trim());
            },
          ),
        ),
        for (final String s in widget.suggestions) ...<Widget>[
          const SizedBox(width: 4),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => widget.onPick(s),
              child: Container(
                height: 21,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: t.hover,
                  borderRadius: NRadius.r5,
                ),
                alignment: Alignment.center,
                child: Text(
                  s,
                  style: TextStyle(fontSize: 9.5, color: t.muted),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
