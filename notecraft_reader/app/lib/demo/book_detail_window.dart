// Notecraft · 书的详情窗
//
// 与 demo/tag_window.dart、demo/search_window.dart 同一套结构：
// 全局控制器（show / hide / isOpen）+ 一个挂进 app_shell Stack 的层。
// 它**不是**模态弹窗 —— 窗开着的时候底下那层书架照样能点、能滚，
// 这正是「窗口」和「对话框」的分工。
//
// 看的是**书**（core 的 Book），不是笔记本：笔记本的详情窗在
// demo/detail_window.dart 里（那扇窗看的是「笔记本 + 主力书」）。
// 书在这里是纯资源 —— 星级、标签、备注、路径。
//
// 书级字段写在 Book 上、不走 LibraryService（见 library_data.dart:800 那段
// 注释），所以这里不订阅任何 stream：改完 `hub.generation` 自增一次，
// 这扇窗在 initState 里挂了它的 listener，重建即可。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'detail_window.dart';
import 'item_menu.dart';
import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

// ── 控制器 ──────────────────────────────────────────────────────

/// 书详情窗的开关。
///
/// 接口是钉死的（别的会话按这四个成员调用），不要改名：
/// `show(bookId)` / `hide()` / `isOpen` / `bookId`。
class BookDetailWindowController extends ChangeNotifier {
  bool _open = false;
  String? _bookId;

  /// 这扇窗现在看的是哪本书。关窗之后保留最后一次的值（便于「关掉再开回来」）。
  String? get bookId => _bookId;

  bool get isOpen => _open;

  /// 打开（或换一本）。已经在看同一本书时不重复通知 —— 每次通知都会让
  /// 整棵子树重建，而窗口里的输入框正在编辑时重建是有代价的。
  void show(String bookId) {
    if (_open && _bookId == bookId) return;
    _open = true;
    _bookId = bookId;
    notifyListeners();
  }

  void hide() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }
}

/// 全局一份：谁都能喊「看这本书的详情」。
final BookDetailWindowController bookDetailWindow =
    BookDetailWindowController();

// ── 浮层 ────────────────────────────────────────────────────────

/// 书详情浮层。挂在 `HomeShell` 的 `Scaffold.body` Stack 里，`Positioned.fill` 铺满。
///
/// 它**不铺挡板**：底下的书架该点的还能点（同 [DetailLayer]）。
class BookDetailLayer extends StatelessWidget {
  const BookDetailLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: bookDetailWindow,
      builder: (BuildContext context, Widget? _) {
        final String? id = bookDetailWindow.bookId;
        if (!bookDetailWindow.isOpen || id == null) {
          return const SizedBox.shrink();
        }
        // key 带上书 id：换一本书时状态整个换新，备注框里的草稿与「已复制」
        // 提示不会串到下一本书上。
        return _BookDetailWindow(key: ValueKey<String>('bookdetail:$id'), bookId: id);
      },
    );
  }
}

// ── 窗口 ────────────────────────────────────────────────────────

const double _kTitleBar = 44;

class _BookDetailWindow extends StatefulWidget {
  const _BookDetailWindow({super.key, required this.bookId});

  final String bookId;

  @override
  State<_BookDetailWindow> createState() => _BookDetailWindowState();
}

class _BookDetailWindowState extends State<_BookDetailWindow> {
  /// 拖过之后的位置。null = 还没拖过，由布局算一个居中的位置。
  Offset? _pos;

  /// 路径复制过的提示（重开回到右下角，这里只活在这一扇窗的生命周期里）。
  bool _copied = false;

  late final TextEditingController _remark;
  late final FocusNode _remarkFocus;

  @override
  void initState() {
    super.initState();
    _remark = TextEditingController(
      text: hub.lib.bookById(widget.bookId)?.remark ?? '',
    );
    // 失焦即保存：用户写完直接去点别的地方，是最常见的一步。
    _remarkFocus = FocusNode()..addListener(_onRemarkFocus);
    hub.generation.addListener(_onData);
  }

  @override
  void dispose() {
    hub.generation.removeListener(_onData);
    _remarkFocus.removeListener(_onRemarkFocus);
    _remarkFocus.dispose();
    _remark.dispose();
    super.dispose();
  }

  /// 库里任何一本书/笔记本/标签变了都可能影响这扇窗（星级、标签、摘录条数）。
  void _onData() {
    if (mounted) setState(() {});
  }

  void _onRemarkFocus() {
    if (_remarkFocus.hasFocus) return;
    final Book? b = hub.lib.bookById(widget.bookId);
    if (b != null) setBookRemark(b, _remark.text);
  }

  // ── 动作 ──────────────────────────────────────────────────────

  Future<void> _editRating(Book b) async {
    final int? v = await showStarEditor(context, title: b.title, rating: b.rating);
    if (v == null) return;
    setBookRating(b, v);
  }

  Future<void> _addTag(Book b) async {
    final String? name = await showTextPrompt(
      context,
      title: '加标签',
      subtitle: b.title,
      hint: '标签名',
    );
    if (name == null || name.isEmpty) return;
    addBookTag(b, name);
  }

  /// 复制失败不该让界面崩：测试环境（和其他平台）里剪贴板通道可能没实现。
  void _copyPath(Book b) {
    Clipboard.setData(ClipboardData(text: b.path)).catchError((Object _) {});
    setState(() => _copied = true);
  }

  // ── 画 ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    final Book? b = hub.lib.bookById(widget.bookId);
    // 书被删掉时（比如在书籍库里删的）这扇窗不该白屏，直接收起来。
    if (b == null) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = (c.maxWidth - 80).clamp(340.0, 560.0);
        final double h = (c.maxHeight - 80).clamp(320.0, 620.0);
        final Offset at = _pos ??
            Offset(
              (c.maxWidth - w) / 2,
              ((c.maxHeight - h) / 2 - 16).clamp(8.0, double.infinity),
            );
        final Offset clamped = Offset(
          at.dx.clamp(8.0, (c.maxWidth - w - 8).clamp(8.0, double.infinity)),
          at.dy.clamp(8.0, (c.maxHeight - h - 8).clamp(8.0, double.infinity)),
        );
        // 没拖过时把当前位置记下来：第一次拖动要从**现在这里**开始，
        // 而不是从 Offset.zero 跳过去。
        _pos ??= clamped;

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
                          _titleBar(t, b),
                          Expanded(child: _body(t, b)),
                          _footer(t, b),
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

  Widget _titleBar(NoteTokens t, Book b) {
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        onPanUpdate: (DragUpdateDetails d) {
          setState(() => _pos = (_pos ?? Offset.zero) + d.delta);
        },
        child: Container(
          height: _kTitleBar,
          padding: const EdgeInsets.only(left: 13, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.book, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text(
                      '书详情',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        b.title,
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
                onTap: bookDetailWindow.hide,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 窗身整块可滚：笔记本一多，那节列表就跟着滚上来 —— 一扇窗只有一个滚动面，
  /// 不去套第二层 ScrollView（嵌套滚动条在两个方向都能接手势时会互相抢）。
  Widget _body(NoteTokens t, Book b) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      children: <Widget>[
        _head(t, b),
        const SizedBox(height: 14),
        _ratingRow(t, b),
        const SizedBox(height: 12),
        _tagRow(t, b),
        const SizedBox(height: 12),
        _remarkBox(t, b),
        const SizedBox(height: 14),
        _notebooksSection(t, b),
      ],
    );
  }

  Widget _head(NoteTokens t, Book b) {
    final Color c1 = Color(b.color);
    final Color c2 = HSLColor.fromColor(c1)
        .withLightness((HSLColor.fromColor(c1).lightness - 0.12).clamp(0.0, 1.0))
        .toColor();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 62,
          height: 86,
          child: NBookCover(
            c1: c1,
            c2: c2,
            kind: b.formatLabel,
            title: b.title,
            author: b.author,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                b.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '${b.author} · ${b.formatLabel} · ${b.sizeLabel}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: t.muted),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Tooltip(
                      message: b.path,
                      child: Text(
                        _midEllipsis(b.path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  NIconButton(
                    ic: NIc.export,
                    tooltip: '复制路径',
                    size: 22,
                    onTap: () => _copyPath(b),
                  ),
                ],
              ),
              if (_copied)
                Text(
                  '已复制',
                  style: TextStyle(fontSize: 10, color: t.accent2),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 路径太长时**省略中间**：头（盘符/上层目录）与尾（文件名）都比中段有用。
  static String _midEllipsis(String s) {
    const int keep = 22;
    if (s.length <= keep * 2 + 1) return s;
    return '${s.substring(0, keep)}…${s.substring(s.length - keep)}';
  }

  Widget _ratingRow(NoteTokens t, Book b) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 48,
          child: Text('星级', style: TextStyle(fontSize: 11.5, color: t.faint)),
        ),
        NStars(rating: b.rating, size: 14, onTap: () => _editRating(b)),
      ],
    );
  }

  Widget _tagRow(NoteTokens t, Book b) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('标签', style: TextStyle(fontSize: 11.5, color: t.faint)),
            const Spacer(),
            NIconButton(
              ic: NIc.plus,
              tooltip: '加标签',
              size: 22,
              onTap: () => _addTag(b),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (b.tags.isEmpty)
          Text('还没有标签', style: TextStyle(fontSize: 11, color: t.faint))
        else
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final String name in b.tags) _tagChip(t, b, name),
            ],
          ),
      ],
    );
  }

  Widget _tagChip(NoteTokens t, Book b, String name) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        NTag(name, color: Color(bookTagColor(name))),
        NIconButton(
          ic: NIc.close,
          tooltip: '移除标签「$name」',
          size: 18,
          onTap: () => removeBookTag(b, name),
        ),
      ],
    );
  }

  Widget _remarkBox(NoteTokens t, Book b) {
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: NRadius.r7,
      borderSide: BorderSide(color: c),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text('备注', style: TextStyle(fontSize: 11.5, color: t.faint)),
            const Spacer(),
            NPillButton(label: '保存备注', onTap: () => setBookRemark(b, _remark.text)),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey<String>('bookRemarkField'),
          controller: _remark,
          focusNode: _remarkFocus,
          minLines: 2,
          maxLines: 4,
          style: TextStyle(fontSize: 12.5, color: t.text),
          decoration: InputDecoration(
            isDense: true,
            hintText: '写点什么…',
            hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
            filled: true,
            fillColor: t.panel2,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            border: border(t.line2),
            enabledBorder: border(t.line),
            focusedBorder: border(t.accent2),
          ),
        ),
      ],
    );
  }

  /// 这本书在哪些笔记本里（用户点名要的一节）。
  ///
  /// 每行 = 笔记本名 + **在这个笔记本里能看到的、这本书的**摘录条数。
  /// 口径走 [Library.markupsOf]（models.dart:1087）：书级摘录（notebookId 为空）
  /// 在每本含它的笔记本里都算一条，笔记本级摘录只算给自己的那本。
  Widget _notebooksSection(NoteTokens t, Book b) {
    final List<Nb> nbs = notebooksOfBook(b.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '目前所在的笔记本',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: t.muted,
          ),
        ),
        const SizedBox(height: 6),
        if (nbs.isEmpty)
          Text('这本书还没有放进任何笔记本', style: TextStyle(fontSize: 11, color: t.faint))
        else
          for (final Nb nb in nbs) _notebookRow(t, b, nb),
      ],
    );
  }

  Widget _notebookRow(NoteTokens t, Book b, Nb nb) {
    final int n = hub.lib
        .markupsOf(nb.nb)
        .where((Markup m) => m.bookId == b.id)
        .length;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 点一行 → 打开那个笔记本的详情窗（detail_window.dart 的既有入口）。
        onTap: () => detailWindows.openBook(nb),
        child: Container(
          // 行带上笔记本 id：测试要按**渲染出来的顺序**逐行核对条数，
          // 光靠文字找会碰上「两行都是 1 条摘录」这种同名情况。
          key: ValueKey<String>('bdnb:${nb.id}'),
          margin: const EdgeInsets.only(bottom: 5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: t.panel2,
            borderRadius: NRadius.r7,
            border: Border.all(color: t.line),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.notebook, size: 14, color: t.accent2),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  nb.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: t.text),
                ),
              ),
              Text(
                n == 0 ? '没有摘录' : '$n 条摘录',
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
              const SizedBox(width: 6),
              NIcon(NIc.right, size: 13, color: t.faint),
            ],
          ),
        ),
      ),
    );
  }

  /// 底部那行小字：这本书的笔记条数。
  ///
  /// **只看 BookId**：笔记按书归档，笔记本里的 Markup.notebookId 只说明
  /// 「这条笔记是在哪本笔记本里写的」，条数不能拿 Notebook.markups 去数
  /// （那个列表永远是空的，见 library_data.dart:362 那段注释）。
  Widget _footer(NoteTokens t, Book b) {
    final int n = hub.lib.markups.where((Markup m) => m.bookId == b.id).length;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            '这本书的笔记：$n 条',
            style: TextStyle(fontSize: 10.5, color: t.faint),
          ),
        ],
      ),
    );
  }
}
