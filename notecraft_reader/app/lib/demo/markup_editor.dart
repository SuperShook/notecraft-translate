// 摘录卡片（Markup）的编辑窗 —— 点书页上的黄块打开它。
//
// 结构照 design/34-笔记编辑弹窗.png：
//   标题栏「编辑 · 第 N 页 · <类型中文名>」
//   黄底引文块（= Markup.text，只读）
//   一摞子块（可改文本、可删、可拖动排序）
//   底部「加一段 / 保存 / 取消」
// 样式按本项目的窗口范式（t.panel / NRadius.r12 / NShadow.sh3 / 44 高标题栏），
// 与稿子的差别只在这里。
//
// 三条自己定的规矩，理由都写在对应函数上：
//   · 文本改动只在「保存」时落库：每敲一个字写一次库 = 每次按键一次磁盘写
//     加一次全界面重画；
//   · 「加一段」立刻 addBlock：拖动排序要有真 id 才排得动。代价是「取消」
//     要负责把这些新段删掉，空的新段保存时也不留；
//   · kind 不是 text 的子块只读显示并标注「这类还不能编辑」，不假装支持；
//   · 「粘贴带格式」把剪贴板里的 HTML 转成子块插在当前行之后（见 _pasteRich）：
//     只留粗体 / 斜体 / 链接，转换规则全在 platform/html_to_blocks.dart。
//
// 数据层（hub.lib / hub.svc）不发通知，所以每次写库之后本窗自己 setState，
// 再叫一声 widget.onChanged 让外壳重建阅读器那一层 —— 黄块的文字就是
// Markup.text，改了得重新涂。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:notecraft_core/notecraft_core.dart';

import '../platform/html_to_blocks.dart';
import '../platform/paste_source.dart';
import '../platform/open_url.dart';
import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 摘录类型的中文名。core 的 MarkupKind 只有英文枚举名，显示名归界面层。
String markupKindLabel(MarkupKind k) => switch (k) {
  MarkupKind.highlight => '高亮摘录',
  MarkupKind.underline => '下划线圈注',
  MarkupKind.wavy => '波浪线圈注',
  MarkupKind.strike => '删除线',
  MarkupKind.boxComment => '方框批注',
  MarkupKind.imageExcerpt => '图片摘录',
  MarkupKind.ink => '手写墨迹',
};

/// 子块类型的中文名。只读行上要标出来「这是什么」。
String markupBlockKindLabel(MarkupBlockKind k) => switch (k) {
  MarkupBlockKind.text => '正文',
  MarkupBlockKind.heading => '小标题',
  MarkupBlockKind.quote => '引用',
  MarkupBlockKind.listItem => '列表项',
  MarkupBlockKind.image => '图片',
  MarkupBlockKind.formula => '公式',
};

/// 编辑窗的开关与「现在编辑哪一张卡片」。打开时带上笔记本 id ——
/// 摘录挂在笔记本下面，写库的每个 api 都要这一对 id。
class MarkupEditorController extends ChangeNotifier {
  String? _notebookId;
  String? _markupId;

  bool get isOpen => _markupId != null;
  String? get notebookId => _notebookId;
  String? get markupId => _markupId;

  void open({required String notebookId, required String markupId}) {
    if (_notebookId == notebookId && _markupId == markupId) return;
    _notebookId = notebookId;
    _markupId = markupId;
    notifyListeners();
  }

  void hide() {
    if (_markupId == null) return;
    _notebookId = null;
    _markupId = null;
    notifyListeners();
  }
}

/// 顶层单例：与 tagWindow / searchWindow / settingsWindow 同一套写法。
final MarkupEditorController markupEditor = MarkupEditorController();

/// 浮在最上层的一层。挂在外壳的 Stack 里。
class MarkupEditorLayer extends StatelessWidget {
  const MarkupEditorLayer({super.key, this.onChanged});

  /// 库被改过之后叫一声（外壳拿它重建阅读器：黄块的文字变了要重新涂）。
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: markupEditor,
      builder: (BuildContext context, Widget? _) {
        final String? id = markupEditor.markupId;
        if (id == null) return const SizedBox.shrink();
        // key 带上 id：换一张卡片就是换一个 State，行、输入框、脏标记全重来。
        return _MarkupEditor(
          key: ValueKey<String>(id),
          notebookId: markupEditor.notebookId!,
          markupId: id,
          onChanged: onChanged,
        );
      },
    );
  }
}

/// 这一行能不能编辑：文本类的四种段落都能改；图片 / 公式那种仍然只读。
bool _textLike(MarkupBlockKind k) =>
    k == MarkupBlockKind.text ||
    k == MarkupBlockKind.heading ||
    k == MarkupBlockKind.quote ||
    k == MarkupBlockKind.listItem;

bool _sameStyles(Set<InlineStyle> a, Set<InlineStyle> b) =>
    a.length == b.length && a.containsAll(b);

bool _sameRuns(List<InlineRun> a, List<InlineRun> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 一个码元上的东西：样式集合 + 链接地址。
///
/// 链接必须逐码元记，不能当样式塞进集合里：相邻两段可能样式一样但链接地址
/// 不同（这段链到 A、紧接着那段链到 B），换成「码元格子」才能表示成两条 run。
class _Cell {
  _Cell() : styles = <InlineStyle>{};

  /// 这一格带着的段内样式（可原地增删）。
  final Set<InlineStyle> styles;

  /// 这一格的链接地址；null = 没有链接。
  String? href;

  bool sameAs(_Cell other) => href == other.href && _sameStyles(styles, other.styles);
}

/// 把任意 runs 归并成「互不重叠、按 start 排好、贴着 text 长度」的规范形式。
///
/// 界面上出现的样式必须是规范形式，理由有两条：
///   1) 画的时候按区间切 TextSpan，重叠区间会切出负数长度；
///   2) 送进 setBlockRuns 的东西要经得起越界裁剪（裁剪后还要不重叠）。
/// 算法是「每个码元一个格子」再合并相邻同格子的区间 —— 文本是笔记长度，
/// 这点开销换「怎么重叠、怎么交错都不会错」值得。
List<InlineRun> normalizeRuns(List<InlineRun> runs, int length) =>
    _coalesce(_paintCells(runs, length));

/// 每个码元上的格子（[0, length) 之外一律丢弃 / 截断）。
List<_Cell> _paintCells(List<InlineRun> runs, int length) {
  if (length <= 0) return <_Cell>[];
  final List<_Cell> cells = <_Cell>[
    for (var i = 0; i < length; i++) _Cell(),
  ];
  for (final InlineRun r in runs) {
    final String? href = cleanHref(r.href);
    if (r.styles.isEmpty && href == null) continue;
    final int s = r.start < 0 ? 0 : r.start;
    final int e = r.end > length ? length : r.end;
    for (var i = s; i < e; i++) {
      cells[i].styles.addAll(r.styles);
      // 一个码元只能挂一个地址：后写的链接覆盖先写的（整段统一设地址靠它）。
      if (href != null) cells[i].href = href;
    }
  }
  return cells;
}

/// 把码元表合并成区间表（相邻同格子的合成一段，空格子不输出）。
List<InlineRun> _coalesce(List<_Cell> cells) {
  final List<InlineRun> out = <InlineRun>[];
  var i = 0;
  while (i < cells.length) {
    final _Cell cur = cells[i];
    var j = i + 1;
    while (j < cells.length && cells[j].sameAs(cur)) {
      j++;
    }
    if (cur.styles.isNotEmpty || cur.href != null) {
      out.add(InlineRun(
        start: i,
        length: j - i,
        styles: <InlineStyle>{...cur.styles},
        href: cur.href,
      ));
    }
    i = j;
  }
  return out;
}

/// 区间 [a, b) 是不是每个码元都带着这个样式（用来点亮 B / I）。
bool _rangeHas(List<InlineRun> runs, int a, int b, InlineStyle style) {
  for (var i = a; i < b; i++) {
    var hit = false;
    for (final InlineRun r in runs) {
      if (i >= r.start && i < r.end && r.styles.contains(style)) {
        hit = true;
        break;
      }
    }
    if (!hit) return false;
  }
  return true;
}

/// 段落类型在输入框里的样子（只改观感，绝不改文本）。
TextStyle _kindStyle(TextStyle base, MarkupBlockKind kind, NoteTokens t) {
  switch (kind) {
    case MarkupBlockKind.heading:
      return base.copyWith(fontSize: 15, fontWeight: FontWeight.w600, height: 1.35);
    case MarkupBlockKind.quote:
      return base.copyWith(color: t.muted, height: 1.55);
    case MarkupBlockKind.text:
    case MarkupBlockKind.listItem:
    case MarkupBlockKind.image:
    case MarkupBlockKind.formula:
      return base;
  }
}

/// 链接长什么样：下划线 + accent 色（叠在段内样式之上，所以链接色永远看得见）。
TextStyle _linkStyle(NoteTokens t, String? href) => href == null
    ? const TextStyle()
    : TextStyle(
        color: t.accent2,
        decoration: TextDecoration.underline,
        decorationColor: t.accent2,
      );

/// 样式集合翻成 TextStyle 上的差异（叠在段落类型之上）。
TextStyle _styleOf(Set<InlineStyle> styles) {
  var s = const TextStyle();
  if (styles.contains(InlineStyle.bold)) s = s.copyWith(fontWeight: FontWeight.w700);
  if (styles.contains(InlineStyle.italic)) s = s.copyWith(fontStyle: FontStyle.italic);
  return s;
}

/// 一行的输入控制器：既要能编辑，又要按 runs 显示样式。
///
/// 没有把文本行换成 Text.rich：那样文本就不能编辑了。TextField 自己就是
/// 用一摞 TextSpan 画的（buildTextSpan），所以在这里按 runs 切区间，
/// 光标、选区、输入法、多行换行全都照旧。
class _RunCtrl extends TextEditingController {
  _RunCtrl({
    required String text,
    required this.kind,
    required this.runs,
  }) : super(text: text);

  MarkupBlockKind kind;

  /// 规范形式的样式区间（normalizeRuns 的产物）。改完记得 refresh()。
  List<InlineRun> runs;

  /// 样式 / 段落类型被外面改过之后，让 TextField 按新的 spans 重画。
  /// （notifyListeners 是 protected，只能在类里调，所以包一层。）
  void refresh() => notifyListeners();

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final String text = this.text;
    final NoteTokens t = context.tok;
    final TextStyle base = _kindStyle(style ?? const TextStyle(), kind, t);
    if (text.isEmpty) return TextSpan(style: base, text: '');

    final List<InlineRun> rs = <InlineRun>[
      for (final InlineRun r in runs)
        if (r.length > 0 && r.start < text.length)
          InlineRun(
            start: r.start < 0 ? 0 : r.start,
            length: (r.end > text.length ? text.length : r.end) - (r.start < 0 ? 0 : r.start),
            styles: r.styles,
            href: r.href,
          ),
    ]..sort((InlineRun a, InlineRun b) => a.start.compareTo(b.start));

    final List<InlineSpan> spans = <InlineSpan>[];
    var at = 0;
    for (final InlineRun r in rs) {
      if (r.start > at) spans.add(TextSpan(text: text.substring(at, r.start)));
      if (r.end > r.start) {
        spans.add(TextSpan(
          text: text.substring(r.start, r.end),
          style: _styleOf(r.styles).merge(_linkStyle(t, r.href)),
        ));
        if (r.end > at) at = r.end;
      }
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: base, children: spans);
  }
}

/// 一行子块在窗里的状态。saved = 库里本来就有（false = 这次新加的）。
///
/// 样式（runs）与段落类型（kind）都只在界面上改，**保存时才写库**；
/// 载入时那一份留成 loadedRuns / loadedKind，用来判断「真的动过没有」。
class _Row {
  _Row({
    required this.id,
    required MarkupBlockKind kind,
    required List<InlineRun> runs,
    required this.original,
    required this.saved,
    String? text,
  })  : loadedKind = kind,
        loadedRuns = <InlineRun>[...runs],
        editable = _textLike(kind),
        ctrl = _RunCtrl(text: text ?? original, kind: kind, runs: <InlineRun>[...runs]);

  final String id;

  /// 库里那一份文本（保存时用来判断「真的改过没有」）。
  final String original;

  final bool saved;
  final bool editable;
  final MarkupBlockKind loadedKind;
  final List<InlineRun> loadedRuns;

  /// 文本、样式、段落类型都挂在控制器上：TextField 自己按它画。
  final _RunCtrl ctrl;

  MarkupBlockKind get kind => ctrl.kind;
  List<InlineRun> get runs => ctrl.runs;

  bool get styleDirty => !_sameRuns(ctrl.runs, loadedRuns);
  bool get kindDirty => ctrl.kind != loadedKind;

  void dispose() => ctrl.dispose();
}

class _MarkupEditor extends StatefulWidget {
  const _MarkupEditor({
    super.key,
    required this.notebookId,
    required this.markupId,
    this.onChanged,
  });

  final String notebookId;
  final String markupId;
  final VoidCallback? onChanged;

  @override
  State<_MarkupEditor> createState() => _MarkupEditorState();
}

class _MarkupEditorState extends State<_MarkupEditor> {
  Offset? _pos;

  /// 窗里那一摞子块，顺序就是用户看到的顺序（保存时按它传 reorderBlocks）。
  final List<_Row> _rows = <_Row>[];

  /// 已经退场的行（被删掉的、保存后重新载入前的）。它们的
  /// TextEditingController 不能在当帧 dispose —— 树里那一帧还在用它，
  /// 所以统一留到本 State 销毁时再放。
  final List<_Row> _dead = <_Row>[];

  /// 本次打开期间新加的段 id。取消时要照着这张表把它们删回去。
  final Set<String> _added = <String>{};

  /// 本次打开期间删掉的段 id（新的旧的都记）。保存时才真删。
  final Set<String> _removed = <String>{};

  /// 载入时的 id 顺序，用来判断「顺序真的动过没有」。
  List<String> _loadedOrder = <String>[];

  /// 保存之后的一句反馈（null = 还没操作过）。
  String? _note;
  bool _noteOk = true;

  Markup? get _markup => hub.lib.markupById(widget.markupId);
  Notebook? get _notebook => hub.lib.notebookById(widget.notebookId);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final _Row r in _rows) {
      r.dispose();
    }
    for (final _Row r in _dead) {
      r.dispose();
    }
    super.dispose();
  }

  /// 从库里重新读一遍子块（打开时、保存后各一次）。
  ///
  /// 读的是 sortedBlocks：它是「父级为空 + 按 order 排」的权威顺序 ——
  /// 拖动排序最终要落成的就是它。
  void _load() {
    final Markup? m = _markup;
    if (m == null) return;
    for (final _Row r in _rows) {
      _dead.add(r);
    }
    _rows.clear();
    for (final MarkupBlock b in m.sortedBlocks) {
      _rows.add(_Row(
        id: b.id,
        kind: b.kind,
        runs: normalizeRuns(b.runs, b.text.length),
        original: b.text,
        saved: true,
      ));
    }
    _loadedOrder = <String>[for (final _Row r in _rows) r.id];
    _added.clear();
    _removed.clear();
  }

  /// 有没保存的东西吗（标题栏上那个小提示、以及「保存」要不要写库）。
  bool get _dirty {
    if (_removed.isNotEmpty) return true;
    for (final _Row r in _rows) {
      if (!r.saved) return true;
      if (r.editable && r.ctrl.text != r.original) return true;
      if (r.editable && (r.styleDirty || r.kindDirty)) return true;
    }
    return false;
  }

  /// 新加一段。**立刻落库**：拖动排序要真 id 才能排；空段在保存时清掉。
  void _addRow() {
    final Markup? m = _markup;
    final Notebook? nb = _notebook;
    if (m == null || nb == null) return;
    final MarkupBlock b = hub.svc.addBlock(nb.id, m.id);
    setState(() {
      _added.add(b.id);
      _rows.add(_Row(
        id: b.id,
        kind: b.kind,
        runs: const <InlineRun>[],
        original: b.text,
        saved: false,
      ));
      _note = null;
    });
    widget.onChanged?.call();
  }

  /// 删掉一行。真删留到保存（新的与旧的都记在 _removed 里）。
  void _dropRow(_Row r) {
    setState(() {
      _rows.remove(r);
      _dead.add(r);
      _removed.add(r.id);
      _note = null;
    });
  }

  /// 拖动排序：ReorderableListView 给的是「从哪到哪」，这里落成行的新顺序。
  ///
  /// 用 onReorderItem 而不是已废弃的 onReorder：前者的 newIndex 已经替我们
  /// 扣掉了「被抽走的那一项」，再自己减一格会错位。
  void _onReorder(int from, int to) {
    setState(() {
      final _Row r = _rows.removeAt(from);
      _rows.insert(to.clamp(0, _rows.length), r);
      _note = null;
    });
  }

  static bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 保存：文本 → 删除 → 顺序，三步都只写真的变过的东西。
  ///
  /// 顺序必须**一次给完整的 id 表**，不要逐条 moveBlock：拖动是整表重排，
  /// 逐条挪要挪 N 次、中间还会互相踩。
  void _save() {
    final Markup? m = _markup;
    final Notebook? nb = _notebook;
    if (m == null || nb == null) {
      setState(() {
        _noteOk = false;
        _note = '这张摘录已经不在库里了';
      });
      return;
    }
    bool wrote = false;

    // 库里已经没有的行（保存时就别再碰它，setBlockRuns 会抛 StateError）。
    final Set<String> gone = <String>{};

    // 1) 文本。空的新段顺手清掉 —— 用户点了「加一段」又没写字，不该留一条空块。
    for (final _Row r in _rows) {
      if (!r.editable) continue;
      final String text = r.ctrl.text;
      if (r.saved) {
        if (text != r.original && hub.svc.updateBlockText(nb.id, m.id, r.id, text)) {
          wrote = true;
        }
      } else if (text.trim().isEmpty) {
        if (hub.svc.removeBlock(nb.id, m.id, r.id)) wrote = true;
        gone.add(r.id);
      } else if (hub.svc.updateBlockText(nb.id, m.id, r.id, text)) {
        wrote = true;
      }
    }

    // 2) 删除（含本次新加又被删掉的：它已经在库里，得删）。
    for (final String id in _removed) {
      if (hub.svc.removeBlock(nb.id, m.id, id)) wrote = true;
    }

    // 3) 顺序：活下来的段按界面顺序报一遍。
    final List<String> order = <String>[
      for (final _Row r in _rows)
        if (r.saved || r.ctrl.text.trim().isNotEmpty) r.id,
    ];
    if (order.isNotEmpty && !_sameOrder(order, _loadedOrder)) {
      if (hub.svc.reorderBlocks(nb.id, m.id, order)) wrote = true;
    }

    // 4) 段内样式与段落类型。这两样**只影响呈现，一个字都不改文本**，
    //    所以放在文本/删除/顺序都落定之后 —— 越界的样式区间由库里裁掉。
    //    没变过的行也照样提交：setBlockRuns / setBlockKind 自己判断「没变 = false」。
    //    新段也在这里：它已经用 addBlock 落库了，样式与类型得跟上（粘贴进来的段
    //    天生就带着 runs / kind）。
    for (final _Row r in _rows) {
      if (!r.editable || gone.contains(r.id) || _removed.contains(r.id)) {
        continue;
      }
      if (hub.svc.setBlockRuns(nb.id, m.id, r.id, r.runs)) wrote = true;
      if (hub.svc.setBlockKind(nb.id, m.id, r.id, r.kind)) wrote = true;
    }

    setState(() {
      _noteOk = true;
      _note = wrote ? '已保存' : '没有改动';
    });
    _load();
    if (wrote) {
      setState(() {});
      widget.onChanged?.call();
    }
  }

  /// 取消：把这次新加的段从库里删掉，然后关窗。已经存在的段一行都不动。
  void _cancel() {
    final Markup? m = _markup;
    final Notebook? nb = _notebook;
    if (m != null && nb != null && _added.isNotEmpty) {
      for (final String id in _added) {
        hub.svc.removeBlock(nb.id, m.id, id);
      }
      widget.onChanged?.call();
    }
    markupEditor.hide();
  }

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = (c.maxWidth - 80).clamp(360.0, 860.0);
        final double h = (c.maxHeight - 80).clamp(300.0, 640.0);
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
                          _footer(t),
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
    final Markup? m = _markup;
    final String title = m == null
        ? '编辑 · 摘录'
        : '编辑 · 第 ${m.page + 1} 页 · ${markupKindLabel(m.kind)}';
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
              NIcon(NIc.edit, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                    ),
                    const SizedBox(width: 8),
                    if (_dirty)
                      Flexible(
                        child: Text(
                          '有未保存的改动',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: t.accent2),
                        ),
                      ),
                  ],
                ),
              ),
              NIconButton(
                ic: NIc.close,
                tooltip: '关闭（没保存的编辑会丢掉）',
                size: 26,
                onTap: _cancel,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(NoteTokens t) {
    final Markup? m = _markup;
    if (m == null) {
      return Center(
        child: Text('这张摘录已经不在库里了', style: TextStyle(fontSize: 12, color: t.faint)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: t.hl, borderRadius: NRadius.r8),
            child: SelectableText(
              m.text.isEmpty ? '（这条摘录没有原文）' : m.text,
              style: TextStyle(fontSize: 12.5, height: 1.5, color: t.text),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
          child: Text(
            '子块 ${_rows.length} 段',
            style: TextStyle(fontSize: 10.5, color: t.faint),
          ),
        ),
        Expanded(
          child: _rows.isEmpty
              ? Center(
                  child: Text('还没有子块，点下面的「加一段」', style: TextStyle(fontSize: 12, color: t.faint)),
                )
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  itemCount: _rows.length,
                  onReorderItem: _onReorder,
                  itemBuilder: (BuildContext context, int i) {
                    final _Row r = _rows[i];
                    return Padding(
                      key: ValueKey<String>(r.id),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: r.editable ? _textRow(t, r, i) : _readOnlyRow(t, r),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _textRow(NoteTokens t, _Row r, int i) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ReorderableDragStartListener(
          index: i,
          child: Tooltip(
            message: '按住拖动排序',
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: const EdgeInsets.only(top: 9, right: 6),
                child: NIcon(NIc.list, size: 14, color: t.faint),
              ),
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
            controller: r.ctrl,
            maxLines: null,
            style: TextStyle(fontSize: 12.5, height: 1.45, color: t.text),
            decoration: InputDecoration(
              isDense: true,
              hintText: '这一段写点什么',
              hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
              filled: true,
              fillColor: t.panel2,
              contentPadding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              border: OutlineInputBorder(
                borderRadius: NRadius.r8,
                borderSide: BorderSide(color: t.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: NRadius.r8,
                borderSide: BorderSide(color: t.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: NRadius.r8,
                borderSide: BorderSide(color: t.accent),
              ),
            ),
            onTap: () => _onTapText(r),
            onChanged: (String v) {
              setState(() {
                // 文本变了：样式区间跟着正文裁一遍（一个字都不改文本）。
                r.ctrl.runs = normalizeRuns(r.ctrl.runs, v.length);
                r.ctrl.refresh();
                _note = null;
              });
            },
          ),
              const SizedBox(height: 4),
              _tools(t, r),
            ],
          ),
        ),
        NIconButton(
          ic: NIc.trash,
          tooltip: '删掉这一段',
          size: 26,
          onTap: () => _dropRow(r),
        ),
      ],
    );
  }

  /// 一行底下的格式条：B / I / 段落类型。
  ///
  /// 三样都**不写库** —— 点了只是改界面态，按「保存」才一起提交
  /// （避免点一下 B 就刷一次 updatedAt，把「按修改时间排序」搅乱）。
  Widget _tools(NoteTokens t, _Row r) {
    return Row(
      children: <Widget>[
        _styleButton(t, r, label: 'B', style: InlineStyle.bold, tooltip: '把选中的文字加粗'),
        const SizedBox(width: 6),
        _styleButton(t, r, label: 'I', style: InlineStyle.italic, tooltip: '把选中的文字变成斜体'),
        const SizedBox(width: 6),
        _linkButton(t, r),
        const SizedBox(width: 6),
        _pasteButton(t, r),
        const SizedBox(width: 10),
        PopupMenuButton<MarkupBlockKind>(
          tooltip: '这一段是什么类型',
          padding: EdgeInsets.zero,
          position: PopupMenuPosition.under,
          onSelected: (MarkupBlockKind k) => _setKind(r, k),
          itemBuilder: (BuildContext context) => <PopupMenuEntry<MarkupBlockKind>>[
            for (final MarkupBlockKind k in _kindChoices)
              PopupMenuItem<MarkupBlockKind>(
                value: k,
                height: 34,
                child: Text(markupBlockKindLabel(k), style: const TextStyle(fontSize: 12)),
              ),
          ],
          child: Container(
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: NRadius.r7,
              border: Border.all(color: t.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(markupBlockKindLabel(r.kind), style: TextStyle(fontSize: 10.5, color: t.muted)),
                const SizedBox(width: 4),
                NIcon(NIc.chevDown, size: 10, color: t.faint),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 文本类段落能选的四种类型（顺序就是下拉里的顺序）。
  static const List<MarkupBlockKind> _kindChoices = <MarkupBlockKind>[
    MarkupBlockKind.text,
    MarkupBlockKind.heading,
    MarkupBlockKind.quote,
    MarkupBlockKind.listItem,
  ];

  /// B / I 小按钮：选区整段带着这个样式时点亮。
  Widget _styleButton(
    NoteTokens t,
    _Row r, {
    required String label,
    required InlineStyle style,
    required String tooltip,
  }) {
    final bool on = _selAllStyle(r, style);
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => _toggleStyle(r, style),
          child: Container(
            width: 26,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? t.accentSoft : Colors.transparent,
              borderRadius: NRadius.r7,
              border: Border.all(color: on ? t.accent : t.line),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: label == 'B' ? FontWeight.w700 : FontWeight.w400,
                fontStyle: label == 'I' ? FontStyle.italic : FontStyle.normal,
                color: on ? t.accent2 : t.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 选区是不是每个字都带着这个样式（用来点亮 B / I）。
  bool _selAllStyle(_Row r, InlineStyle style) {
    final TextSelection sel = r.ctrl.selection;
    if (!sel.isValid || sel.isCollapsed) return false;
    final int a = sel.start < sel.end ? sel.start : sel.end;
    final int b = sel.start < sel.end ? sel.end : sel.start;
    return _rangeHas(r.runs, a, b, style);
  }

  /// B / I：只作用于**当前选区**，没选区就只在底部提示一句。
  ///
  /// 选区跨段（一段一个 TextField，各段各有各的选区）在结构上不可能出现，
  /// 所以这里只管一段之内的区间。
  void _toggleStyle(_Row r, InlineStyle style) {
    final TextSelection sel = r.ctrl.selection;
    final String what = style == InlineStyle.bold ? '加粗' : '斜体';
    if (!sel.isValid || sel.isCollapsed) {
      setState(() {
        _noteOk = false;
        _note = '先选中要$what的文字 —— B / I 只作用于选区';
      });
      return;
    }
    final int a = sel.start < sel.end ? sel.start : sel.end;
    final int b = sel.start < sel.end ? sel.end : sel.start;
    final bool on = !_rangeHas(r.runs, a, b, style);
    setState(() {
      final List<_Cell> cells = _paintCells(r.runs, r.ctrl.text.length);
      for (var i = a < 0 ? 0 : a; i < b && i < cells.length; i++) {
        if (on) {
          cells[i].styles.add(style);
        } else {
          cells[i].styles.remove(style);
        }
      }
      r.ctrl.runs = _coalesce(cells);
      r.ctrl.refresh();
      _note = null;
    });
  }

  /// 改段落类型（不写库，保存时提交）。
  void _setKind(_Row r, MarkupBlockKind kind) {
    if (r.kind == kind) return;
    setState(() {
      r.ctrl.kind = kind;
      r.ctrl.refresh();
      _note = null;
    });
  }

  /// 「链接」按钮：选区落在链接里就点亮。
  Widget _linkButton(NoteTokens t, _Row r) {
    final bool on = _selHref(r) != null;
    return Tooltip(
      message: '给选中的文字加链接 / 改链接 / 移除链接',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => unawaited(_editLink(r)),
          child: Container(
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? t.accentSoft : Colors.transparent,
              borderRadius: NRadius.r7,
              border: Border.all(color: on ? t.accent : t.line),
            ),
            child: Text('链接', style: TextStyle(fontSize: 10.5, color: on ? t.accent2 : t.muted)),
          ),
        ),
      ),
    );
  }

  /// 「粘贴带格式」按钮。
  Widget _pasteButton(NoteTokens t, _Row r) {
    return Tooltip(
      message: '把剪贴板里带格式的内容粘到这一段后面（只保留粗体 / 斜体 / 链接）',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => unawaited(_pasteRich(r)),
          child: Container(
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: NRadius.r7,
              border: Border.all(color: t.line),
            ),
            child: Text('粘贴带格式', style: TextStyle(fontSize: 10.5, color: t.muted)),
          ),
        ),
      ),
    );
  }

  /// 粘贴带格式的内容：插到这一行**之后**，一段一个子块。
  ///
  /// 三条口径：
  ///   · 只留粗体 / 斜体 / 链接（颜色字号在模型里没有位置，html_to_blocks 直接丢）；
  ///   · 新段**立刻 addBlock**（与「加一段」一致：拖动排序要真 id），文本 / 样式 /
  ///     段落类型仍按本窗的规矩留到「保存」时提交，「取消」负责把本次新加的段删回去；
  ///   · 剪贴板里没有 HTML（.NET / 记事本那种来源）与「有 HTML 但解不出段落」是**同一件事**：
  ///     都退回纯文本粘贴；连纯文本也没有 → 只在底部给一句回执，一行库都不写。
  Future<void> _pasteRich(_Row r) async {
    final Markup? m = _markup;
    final Notebook? nb = _notebook;
    if (m == null || nb == null) {
      setState(() {
        _noteOk = false;
        _note = '这张摘录已经不在库里了';
      });
      return;
    }

    // 桌面版走 FFI 读 CF_HTML；网页版恒为 null，于是直接落到下面的纯文本兜底。
    // 这两个读取入口都是 platform/paste_source.dart 里的可替换函数：测试注入假的，
    // 产品运行时不赋值（默认就是真剪贴板）。
    final String? html = htmlClipboardReader();
    List<HtmlPara> paras = html == null ? const <HtmlPara>[] : htmlToParas(html);
    final bool plain = paras.isEmpty;
    if (plain) {
      paras = _plainParas(await textClipboardReader());
    }
    if (!mounted) return;
    // 走到这里 plain 一定是 true：HTML 解出段落的话 paras 非空，这个 if 根本进不来。
    if (paras.isEmpty) {
      setState(() {
        _noteOk = false;
        _note = '剪贴板里没有可粘贴的文字';
      });
      return;
    }

    int at = _rows.indexOf(r);
    if (at < 0) at = _rows.length;

    final List<_Row> fresh = <_Row>[];
    for (final HtmlPara p in paras) {
      final MarkupBlock b = hub.svc.addBlock(nb.id, m.id);
      fresh.add(_Row(
        id: b.id,
        kind: p.kind,
        runs: p.runs,
        text: p.text,
        original: b.text,
        saved: false,
      ));
      _added.add(b.id);
    }
    setState(() {
      _rows.insertAll(at + 1, fresh);
      _noteOk = true;
      _note = plain
          ? '剪贴板里没有带格式的内容，按纯文本插入了 ${fresh.length} 段'
          : '已插入 ${fresh.length} 段（只保留粗体 / 斜体 / 链接）';
    });
    widget.onChanged?.call();
  }

  /// 纯文本兜底：一行一段，空行不要（与带格式那条路一样按段落落库）。
  List<HtmlPara> _plainParas(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <HtmlPara>[];
    final List<HtmlPara> out = <HtmlPara>[];
    for (final String line in raw.split('\n')) {
      final String s = line.trim();
      if (s.isEmpty) continue;
      out.add(HtmlPara(text: s, kind: MarkupBlockKind.text, runs: const <InlineRun>[]));
    }
    return out;
  }

  /// 选区落在的链接地址：取与选区相交的第一条带 href 的 run。
  String? _selHref(_Row r) {
    final TextSelection sel = r.ctrl.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final int a = sel.start < sel.end ? sel.start : sel.end;
    final int b = sel.start < sel.end ? sel.end : sel.start;
    for (final InlineRun run in r.runs) {
      if (run.href != null && run.end > a && run.start < b) return run.href;
    }
    return null;
  }

  /// 第 [offset] 个码元落在哪条链接里。左闭右开：光标停在链接末尾不算。
  String? _hrefAt(_Row r, int offset) {
    for (final InlineRun run in r.runs) {
      if (run.href != null && offset >= run.start && offset < run.end) return run.href;
    }
    return null;
  }

  /// 「链接」按钮：给选区设地址 / 改地址 / 移除链接。
  ///
  /// 没有选区就只在底部提示一句（与 B / I 同一口径）。有选区时先问地址，
  /// 再把这一个区间**整段统一**成那个地址：区内原来挂着别的地址也一并覆盖，
  /// 绝不留下两条首尾相接却地址不同的重叠区间。样式一个字都不动。
  Future<void> _editLink(_Row r) async {
    final TextSelection sel = r.ctrl.selection;
    if (!sel.isValid || sel.isCollapsed) {
      setState(() {
        _noteOk = false;
        _note = '先选中要加链接的文字 —— 链接只作用于选区';
      });
      return;
    }
    final int a = sel.start < sel.end ? sel.start : sel.end;
    final int b = sel.start < sel.end ? sel.end : sel.start;
    final String? current = _selHref(r);
    final String? got = await _askHref(initial: current ?? '', canRemove: current != null);
    if (got == null || !mounted) return; // 取消
    setState(() {
      _applyHref(r, a, b, got);
      _note = null;
    });
  }

  /// 把 [a, b) 整段刷成同一个地址（null = 移除链接）。样式一个字都不动。
  void _applyHref(_Row r, int a, int b, String? href) {
    final String? to = cleanHref(href);
    final List<_Cell> cells = _paintCells(r.runs, r.ctrl.text.length);
    for (var i = a < 0 ? 0 : a; i < b && i < cells.length; i++) {
      cells[i].href = to;
    }
    r.ctrl.runs = _coalesce(cells);
    r.ctrl.refresh();
  }

  /// 问一个地址：确定返回输入内容（trim 后空串 = 移除链接），取消返回 null。
  Future<String?> _askHref({required String initial, required bool canRemove}) =>
      showDialog<String>(
        context: context,
        builder: (BuildContext ctx) => _LinkDialog(initial: initial, canRemove: canRemove),
      );

  /// 点正文：光标落在链接里就弹「打开 / 复制地址 / 取消」的小面板。
  ///
  /// 别处点一下只是放光标，什么都不做。判据是**光标位置** —— 桌面平台的
  /// TextField 在鼠标按下时就把光标放到点击处，onTap 是之后才回调的
  /// （flutter/lib/src/widgets/text_selection.dart:3634 先 onSingleTapUp 再
  /// onUserTap，而 :2631 的注释写明桌面平台的光标在 tap down 就设好了），
  /// 所以不必去碰 RenderEditable 的内部命中测试。
  void _onTapText(_Row r) {
    final TextSelection sel = r.ctrl.selection;
    if (!sel.isValid || !sel.isCollapsed) return;
    final String? href = _hrefAt(r, sel.baseOffset);
    if (href == null) return;
    unawaited(_linkPanel(href));
  }

  /// 链接面板：三件事，绝不点一下就跳走（误触代价太大）。
  Future<void> _linkPanel(String href) async {
    final bool? open = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        final NoteTokens t = ctx.tok;
        return AlertDialog(
          backgroundColor: t.panel,
          title: Text(
            href,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: t.text),
          ),
          content: Text('这条链接要做什么？', style: TextStyle(fontSize: 12, color: t.muted)),
          actions: <Widget>[
            NPillButton(
              label: '打开',
              ic: NIc.export,
              primary: true,
              tooltip: '交给系统默认浏览器打开',
              onTap: () => Navigator.of(ctx).pop(true),
            ),
            NPillButton(
              label: '复制地址',
              tooltip: '把地址复制到剪贴板',
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            NPillButton(label: '取消', onTap: () => Navigator.of(ctx).pop()),
          ],
        );
      },
    );
    if (open == null || !mounted) return;
    if (!open) {
      // 剪贴板归系统管，可能失败（没有剪贴板的平台、被拒绝的权限）——
      // 不抛给用户，如实给一句回执。
      var copied = false;
      try {
        await Clipboard.setData(ClipboardData(text: href));
        copied = true;
      } catch (_) {
        copied = false;
      }
      if (!mounted) return;
      setState(() {
        _noteOk = copied;
        _note = copied ? '地址已复制到剪贴板' : '复制失败（这台机器的剪贴板用不了）';
      });
      return;
    }
    final bool ok = await openUrl(href);
    if (!mounted) return;
    setState(() {
      _noteOk = ok;
      _note = ok ? '已交给系统浏览器打开' : '打不开这个链接（地址不合法，或系统里没有可用的浏览器）';
    });
  }

  /// kind 不是 text 的子块：只读，并明确写清「还不能编辑」。
  Widget _readOnlyRow(NoteTokens t, _Row r) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: t.panel2,
        borderRadius: NRadius.r8,
        border: Border.all(color: t.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: SelectableText(
              r.ctrl.text.isEmpty ? '（空）' : r.ctrl.text,
              style: TextStyle(fontSize: 12.5, height: 1.45, color: t.muted),
            ),
          ),
          const SizedBox(width: 8),
          NChip(label: '${markupBlockKindLabel(r.kind)} · 这类还不能编辑'),
        ],
      ),
    );
  }

  Widget _footer(NoteTokens t) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          NPillButton(
            label: '加一段',
            ic: NIc.plus,
            tooltip: '在末尾加一段子块',
            onTap: _addRow,
          ),
          const SizedBox(width: 8),
          NPillButton(
            label: '保存',
            ic: NIc.check,
            primary: true,
            tooltip: '把改动写进库里',
            onTap: _save,
          ),
          const SizedBox(width: 8),
          NPillButton(label: '取消', tooltip: '丢掉没保存的编辑并关窗', onTap: _cancel),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _note ?? '拖动左侧把手可以调顺序',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                color: _note == null ? t.faint : (_noteOk ? t.ok : t.rose),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 问一个链接地址的小窗（加链接 / 改链接）。
///
/// 做成 StatefulWidget 是为了让**它自己**管输入框控制器：对话框关掉之后
/// 由它的 dispose 收尾，不用在调用方那边猜「路由动画走完了没有」。
class _LinkDialog extends StatefulWidget {
  const _LinkDialog({required this.initial, required this.canRemove});

  /// 预填的地址（选区已经在链接里时是当前地址，否则空串）。
  final String initial;

  /// 能不能「移除链接」—— 只有选区已经在链接里才给这个按钮。
  final bool canRemove;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return AlertDialog(
      backgroundColor: t.panel,
      title: Text(
        widget.canRemove ? '改链接' : '加链接',
        style: TextStyle(fontSize: 14, color: t.text),
      ),
      content: SizedBox(
        width: 380,
        child: TextField(
          controller: _c,
          autofocus: true,
          style: TextStyle(fontSize: 12.5, color: t.text),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'https://…',
            hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
            filled: true,
            fillColor: t.panel2,
            contentPadding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            border: OutlineInputBorder(
              borderRadius: NRadius.r8,
              borderSide: BorderSide(color: t.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: NRadius.r8,
              borderSide: BorderSide(color: t.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: NRadius.r8,
              borderSide: BorderSide(color: t.accent),
            ),
          ),
          onSubmitted: (String v) => Navigator.of(context).pop(v),
        ),
      ),
      actions: <Widget>[
        if (widget.canRemove)
          NPillButton(
            label: '移除链接',
            tooltip: '把这一段变回普通文字',
            onTap: () => Navigator.of(context).pop(''),
          ),
        NPillButton(label: '取消', onTap: () => Navigator.of(context).pop()),
        NPillButton(
          label: '确定',
          primary: true,
          tooltip: '把这个区间整段设成这个地址',
          onTap: () => Navigator.of(context).pop(_c.text),
        ),
      ],
    );
  }
}
