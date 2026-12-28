// Notecraft · 「详细信息」浮层窗口
//
// 需求（m08870）：
//   · 右键任何元素 → 「详细信息…」弹出一个**新窗口**，风格跟着当前主题走；
//   · 左边是预览：文件夹 → 内含的所有书籍（可切封面网格 / 列表两种视图）；
//                  书    → 书页缩略图（只渲染需要的那一页，不整本渲染）；
//   · 右边是一栏可编辑的字段：名称 / 大小 / 文件所在位置 / 创建时间 /
//     上次打开时间 / 星级 / tag（增删改查）/ 笔记数量 / 备注；
//   · 左右七三开，中间那条 bar 可以拖比例；
//   · 右上角依次：删除、分享到、最小化、关闭。
//
// 为什么做成「应用内浮层窗口」而不是 `showDialog`：
//   1. 要能**多开** —— 同时看三个元素的详情，dialog 天生互斥；
//   2. 要能**最小化成一个按钮再点回来** —— dialog 没有这个概念；
//   3. 要能拖动、能改大小 —— dialog 的定位是「相对某个锚点」，不适合自由摆放。
//   Web 上做不出真正的多窗口（浏览器只给一个 OS 窗口），所以做成浮层：
//   观感与桌面窗口一致，且桌面 / 平板 / 手机三端跑的是同一份代码。
//
// 缩略图**不走 ReaderController**：那个控制器带着整屏阅读的全部状态
// （翻页、缩放、滚动定位、主题重排）。为了画一张缩略图去建一整套阅读会话，
// 既浪费，又会和「真正打开这本书」的那个会话抢同一份 BookSource。
// 这里直接用引擎层（PdfBookSource / EpubBookSource）只渲染开头几页。

import 'dart:math' as math;

import 'package:flutter/material.dart' hide PageMetrics;
import 'package:flutter/services.dart';

import '../engines/book_model.dart';
import '../legacy/epub_engine/epub_layout.dart' show LayoutColors;
import '../legacy/epub_engine/epub_source.dart';
import '../engines/page_canvas.dart';
import '../engines/paper_tone.dart';
import '../engines/pdf_source.dart';
import 'demo_tag.dart';
import 'item_menu.dart';
import 'library_data.dart';
import 'library_window.dart';
import 'tokens.dart';
import 'widgets.dart';

/// pdfrx 拿 `sourceName` 当缓存键，重名会取到别的文档 —— 每开一次给一个新号。
int _thumbSeq = 0;

/// 窗口默认尺寸与层叠偏移。
const Size _kDefaultSize = Size(940, 610);
const Size _kMinSize = Size(420, 340);
const double _kSplitDefault = 0.70;

/// 左右之间那条 bar 的宽度。
///
/// 13 只够放一条线和抓手；交界处那颗收起按钮要做得看得清（26×26），
/// 所以放宽到 34 —— 按钮整块落在 bar 里，两边各留 4px，不会被裁掉。
const double _kBarW = 34;

/// 交界处收起按钮的边长。
///
/// 桌面端 26 是「一眼看得见、又不至于把分栏线撑成一条粗带」的尺寸；
/// 之前 18 太小，用户反馈辨识度不够。
const double _kToggleSize = 26;

// ── 窗口在看什么 ────────────────────────────────────────────────

/// 详情窗看的东西。
///
/// 用 sealed 是为了「左边预览画什么」这件事在**类型上**就分得清楚 ——
/// 不需要满文件写 `if (isBook)`，也就不会漏掉某一个分支。
sealed class DetailTarget {
  const DetailTarget();

  /// 标题栏上的名字（跟着改名走）。
  String get windowTitle;

  /// 标题栏右侧的小字。
  String get kindLabel;

  /// 标题栏左侧的图标。
  NIc get icon;

  /// 去重用。同一个东西再点一次「详细信息」不该开出第二个一模一样的窗。
  String get key;
}

class FolderTarget extends DetailTarget {
  const FolderTarget(this.folder);

  final NbFolder folder;

  @override
  String get windowTitle => folderNameOf(folder);

  @override
  String get kindLabel => folder.isSystem ? '系统文件夹' : '文件夹';

  @override
  NIc get icon => folderIconOf(folder);

  @override
  String get key => 'folder:${folder.id}';
}

/// 看一本**笔记本**的详情。
///
/// 名字仍叫 `BookTarget` 是因为界面文案就是「书详情」—— 但存的是 [Nb]，
/// 也就是「笔记本 + 主力书」的卡片视图。书本身是纯资源，没有星级、没有
/// 标签、没有进度，那些都在笔记本上。
class BookTarget extends DetailTarget {
  const BookTarget(this.book);

  final Nb book;

  @override
  String get windowTitle => titleOf(book);

  @override
  String get kindLabel => book.kind;

  @override
  NIc get icon => NIc.book;

  @override
  String get key => 'book:${book.title}';
}

// ── 窗口状态 ────────────────────────────────────────────────────

/// 一个开着的详情窗的全部状态。
class DetailWindowState {
  DetailWindowState({required this.id, required this.target});

  final String id;
  final DetailTarget target;

  /// 窗口左上角。null = 还没被拖过，由布局层按「第几个」给一个层叠位置。
  Offset? pos;

  Size size = _kDefaultSize;

  /// 最小化成右下角一个小按钮。
  bool minimized = false;

  /// 左边预览占多宽（0–1）。七三开 = 0.70。
  double split = _kSplitDefault;

  /// 文件夹预览：true = 封面网格。
  bool previewGrid = true;

  /// 笔记本预览：true = 主力书那一页，false = 内含所有书的封面网格。
  ///
  /// 和 [previewGrid] 分开存：两者默认值相反（书默认看页、文件夹默认看封面），
  /// 挤进一个字段就得靠「这扇窗装的是书还是文件夹」去反转语义，
  /// 那种反转迟早会在某处漏判。
  bool pagePreview = true;

  /// 右边那栏字段是不是展开的。收起来时左预览铺满整窗，只在最右边留
  /// 一条窄条用来点开 —— 看整页大图时那栏字段是碍事的。
  bool fieldsOpen = true;
}

/// 所有开着的详情窗，以及「谁在最上面」。
///
/// 和 `folderStore` 一样是「互不相识的子树共用一份状态」的解法：书架那边
/// 只管喊「打开这本」，窗口长什么样、画在哪、有几个，全由 [DetailLayer] 决定。
class DetailWindows extends ChangeNotifier {
  final List<DetailWindowState> _open = <DetailWindowState>[];
  int _seq = 0;

  /// 按打开的先后排列，最后一个是刚开的（也就是在最上面）。
  List<DetailWindowState> get open =>
      List<DetailWindowState>.unmodifiable(_open);

  bool get isEmpty => _open.isEmpty;

  DetailWindowState? byKey(String key) {
    for (final DetailWindowState w in _open) {
      if (w.target.key == key) return w;
    }
    return null;
  }

  /// 打开一个窗口。已经开着同一个东西就把它抬到最上面并还原 ——
  /// 再开一个一模一样的窗只会让人分不清哪个是哪个。
  DetailWindowState openTarget(DetailTarget target) {
    final DetailWindowState? existing = byKey(target.key);
    if (existing != null) {
      existing.minimized = false;
      _open.remove(existing);
      _open.add(existing);
      notifyListeners();
      return existing;
    }
    final DetailWindowState w = DetailWindowState(
      id: 'd${_seq++}',
      target: target,
    );
    _open.add(w);
    notifyListeners();
    return w;
  }

  void openFolder(NbFolder f) => openTarget(FolderTarget(f));

  void openBook(Nb b) => openTarget(BookTarget(b));

  void close(String id) {
    final int i = _open.indexWhere((DetailWindowState w) => w.id == id);
    if (i < 0) return;
    _open.removeAt(i);
    notifyListeners();
  }

  /// 关掉看某个东西的窗（那个东西被删掉时用）。
  void closeKey(String key) {
    final DetailWindowState? w = byKey(key);
    if (w != null) close(w.id);
  }

  void closeAll() {
    if (_open.isEmpty) return;
    _open.clear();
    notifyListeners();
  }

  void toggleMinimize(String id) {
    final DetailWindowState? w = byId(id);
    if (w == null) return;
    w.minimized = !w.minimized;
    // 还原时顺手抬到最上面：刚点回来的那个窗理应在最前面。
    if (!w.minimized) {
      _open.remove(w);
      _open.add(w);
    }
    notifyListeners();
  }

  void bringToFront(String id) {
    final DetailWindowState? w = byId(id);
    if (w == null || _open.isEmpty || identical(_open.last, w)) return;
    _open.remove(w);
    _open.add(w);
    notifyListeners();
  }

  /// 改一个窗口自己的状态（位置、尺寸、比例、预览视图），然后通知重画。
  void edit(String id, void Function(DetailWindowState w) fn) {
    final DetailWindowState? w = byId(id);
    if (w == null) return;
    fn(w);
    notifyListeners();
  }

  DetailWindowState? byId(String id) {
    for (final DetailWindowState w in _open) {
      if (w.id == id) return w;
    }
    return null;
  }
}

/// 全局一份。
final DetailWindows detailWindows = DetailWindows();

// ── 浮层 ────────────────────────────────────────────────────────

/// 详情窗浮层。挂在 `HomeShell` 的 `Scaffold` 之上，`Positioned.fill` 铺满。
///
/// 它**不铺挡板**：底下该点的还能点（这正是「窗口」而不是「模态对话框」
/// 的关键 —— 你可以一边开着详情窗一边继续点书架）。
class DetailLayer extends StatelessWidget {
  const DetailLayer({super.key, this.onOpenBook});

  /// 「在阅读器中打开」要交回给外壳 —— 这一层不认识阅读器。
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: detailWindows,
      builder: (BuildContext context, Widget? _) {
        final List<DetailWindowState> all = detailWindows.open;
        if (all.isEmpty) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final double w = c.maxWidth.isFinite ? c.maxWidth : 1280;
            final double h = c.maxHeight.isFinite ? c.maxHeight : 800;
            final Size avail = Size(w, h);
            final List<DetailWindowState> dock = <DetailWindowState>[
              for (final DetailWindowState s in all)
                if (s.minimized) s,
            ];
            return Stack(
              children: <Widget>[
                for (int i = 0; i < all.length; i++)
                  if (!all[i].minimized)
                    _placed(all[i], i, avail),
                if (dock.isNotEmpty)
                  Positioned(
                    right: 14,
                    bottom: 14,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(200, w - 28),
                      ),
                      child: _Dock(windows: dock),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  /// 算出一个窗口该摆在哪儿、多大。
  ///
  /// 位置与尺寸都夹在可视区里：窗口开到一半拖到屏幕外，用户就再也抓不回来了。
  ///
  /// ★ 最小值也要先夹进可视区。手机竖屏只有 390 宽，而窗口最小宽 420 ——
  /// 直接 `clamp(min, max)` 时 `min > max`，Dart 的 clamp 会返回 min（420），
  /// 于是窗口比屏幕还宽，右半边连标题栏上的关闭按钮都露不出来。
  /// 所以这里先算出「这个屏幕真的能给多少」，再拿它当上限。
  Widget _placed(DetailWindowState s, int index, Size avail) {
    final double minW = math.min(_kMinSize.width, math.max(160.0, avail.width - 16));
    final double minH = math.min(_kMinSize.height, math.max(160.0, avail.height - 16));
    final Size size = Size(
      s.size.width.clamp(minW, math.max(minW, avail.width - 16)),
      s.size.height.clamp(minH, math.max(minH, avail.height - 16)),
    );
    // 没被拖过就按「第几个」层叠着摆，多开时不会完全重合。
    final Offset want = s.pos ?? Offset(84 + index * 26, 54 + index * 26);
    final Offset at = Offset(
      want.dx.clamp(8.0, math.max(8.0, avail.width - size.width - 8)),
      want.dy.clamp(8.0, math.max(8.0, avail.height - size.height - 8)),
    );
    return Positioned(
      left: at.dx,
      top: at.dy,
      child: _Window(state: s, size: size, avail: avail, onOpenBook: onOpenBook),
    );
  }
}

// ── 一个窗口 ────────────────────────────────────────────────────

class _Window extends StatelessWidget {
  const _Window({
    required this.state,
    required this.size,
    required this.avail,
    this.onOpenBook,
  });

  final DetailWindowState state;
  final Size size;
  final Size avail;
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final String id = state.id;
    return Material(
      color: Colors.transparent,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          children: <Widget>[
            // 窗口本体
            Positioned.fill(
              child: GestureDetector(
                // 点窗口任意处就抬到最上面 —— 和桌面窗口一样。
                onTapDown: (_) => detailWindows.bringToFront(id),
                child: Container(
                  decoration: BoxDecoration(
                    color: t.panel,
                    borderRadius: NRadius.r12,
                    border: Border.all(color: t.line2),
                    // sh3 是三级阴影里最重的一档，设计上就是留给「弹出来的窗口」的。
                    boxShadow: NShadow.sh3,
                  ),
                  child: ClipRRect(
                    borderRadius: NRadius.r12,
                    child: Column(
                      children: <Widget>[
                        _TitleBar(
                          state: state,
                          onDrag: (Offset d) => _drag(d),
                        ),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Expanded(
                                child: _Body(
                                  state: state,
                                  onOpenBook: onOpenBook,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 右下角的改大小把手
            Positioned(
              right: 0,
              bottom: 0,
              child: _ResizeGrip(
                onDrag: (Offset d) => _resize(d),
                color: t.line2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _drag(Offset d) {
    detailWindows.edit(state.id, (DetailWindowState w) {
      final Offset base = w.pos ?? const Offset(84, 54);
      w.pos = Offset(
        (base.dx + d.dx).clamp(0.0, math.max(0.0, avail.width - w.size.width)),
        (base.dy + d.dy).clamp(0.0, math.max(0.0, avail.height - 48)),
      );
    });
  }

  void _resize(Offset d) {
    detailWindows.edit(state.id, (DetailWindowState w) {
      final double maxW = math.max(_kMinSize.width, avail.width - 16);
      final double maxH = math.max(_kMinSize.height, avail.height - 16);
      w.size = Size(
        (w.size.width + d.dx).clamp(_kMinSize.width, maxW),
        (w.size.height + d.dy).clamp(_kMinSize.height, maxH),
      );
    });
  }
}

/// 标题栏：图标 + 名字 + 右侧四个按钮（删除 / 分享到 / 最小化 / 关闭）。
class _TitleBar extends StatelessWidget {
  const _TitleBar({required this.state, required this.onDrag});

  final DetailWindowState state;
  final ValueChanged<Offset> onDrag;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final DetailTarget target = state.target;
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        // 拖标题栏移动窗口。按钮用的是 tap 手势，和 pan 不在同一个竞技场，
        // 所以按钮照样能点。
        onPanUpdate: (DragUpdateDetails d) => onDrag(d.delta),
        child: Container(
          height: 44,
          padding: const EdgeInsets.only(left: 13, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              NIcon(target.icon, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              // 名字与类型那两段吃掉中间**全部**空余（Expanded 而不是
              // Flexible + Spacer）。用 Flexible 的话，两个 flex:1 均分剩余
              // 空间，而 Flexible 是「松」的 —— 文字用不完的那半份会掉到
              // 行尾，四个按钮就被顶到窗口中间去了。
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        target.windowTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: t.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      target.kindLabel,
                      style: TextStyle(fontSize: 10.5, color: t.faint),
                    ),
                  ],
                ),
              ),
              _WinButton(
                ic: NIc.trash,
                tooltip: '删除',
                color: t.rose,
                onTap: () => _delete(context),
              ),
              _WinButton(
                ic: NIc.share,
                tooltip: '分享到',
                onTap: () => _share(context),
              ),
              _WinButton(
                ic: NIc.minimize,
                tooltip: '最小化成按钮（再点一次还原）',
                onTap: () => detailWindows.toggleMinimize(state.id),
              ),
              _WinButton(
                ic: NIc.close,
                tooltip: '关闭',
                onTap: () => detailWindows.close(state.id),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 删除 + 一句话「撤销」。
  ///
  /// 不做二次确认：窗口本身可以「最小化」，而且真删错了提示条上还挂着一个
  /// 「撤销」。删之前先留一份整库快照 [snapshotLibrary] —— 删文件夹会连带
  /// 抹掉各笔记上的引用，删笔记本会带走它的摘录与归档位置，逐条复原迟早
  /// 漏一处，整份换回去才精确（快照就是那次删除前的 library.json）。
  /// 系统项（全部书籍 / 尚未归纳的书）删不了 —— `removeFolder` 会拒绝，
  /// 这时不动库、也不留快照。
  void _delete(BuildContext context) {
    final DetailTarget target = state.target;
    if (target is FolderTarget) {
      final String snap = snapshotLibrary();
      final String name = target.folder.name;
      final String id = target.folder.id;
      if (!removeFolder(target.folder)) {
        _toast(context, '「$name」是系统文件夹，删不掉');
        return;
      }
      detailWindows.closeKey(target.key);
      _toast(context, '已删除文件夹「$name」', onUndo: () {
        if (!restoreLibrary(snap)) return '撤销失败：快照读不回来';
        // 撤销把库整份换回了删除前，手里的旧对象已经不属于新库了，要重取。
        final NbFolder? f = _folderById(id);
        if (f != null) detailWindows.openFolder(f);
        return '已恢复文件夹「$name」';
      });
      return;
    }
    if (target is BookTarget) {
      final String snap = snapshotLibrary();
      final String name = titleOf(target.book);
      final String id = target.book.id;
      removeBook(target.book);
      detailWindows.closeKey(target.key);
      _toast(context, '已删除《$name》', onUndo: () {
        if (!restoreLibrary(snap)) return '撤销失败：快照读不回来';
        final Nb? b = _bookById(id);
        if (b != null) detailWindows.openBook(b);
        return '已恢复《$name》';
      });
    }
  }

  /// 撤销之后按 id 把对象从「换回来的那个库」里重新取一遍。
  NbFolder? _folderById(String id) {
    for (final NbFolder f in kFolders) {
      if (f.id == id) return f;
    }
    return null;
  }

  Nb? _bookById(String id) {
    for (final Nb b in kBooks) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// 「分享到」。
  ///
  /// 前两项是真的（复制到剪贴板），后两项在演示阶段只占位 ——
  /// 宁可让用户看见「还没接」，也不要假装发出去了。
  Future<void> _share(BuildContext context) async {
    final DetailTarget target = state.target;
    final String path = target is BookTarget
        ? target.book.filePath
        : (target as FolderTarget).folder.dirPath;
    final String name = target.windowTitle;

    final RenderObject? box = context.findRenderObject();
    final Offset at = box is RenderBox
        ? box.localToGlobal(box.size.bottomRight(Offset.zero))
        : const Offset(200, 200);

    final String? picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx - 220, at.dy, at.dx, at.dy + 1),
      color: context.tok.panel,
      items: <PopupMenuEntry<String>>[
        _shareItem(context, 'path', NIc.folderOpen, '复制文件所在位置'),
        _shareItem(context, 'name', NIc.bookOpen, '复制名称'),
        const PopupMenuDivider(),
        _shareItem(context, 'export', NIc.export, '导出为…',
            trailing: '演示', trailingTip: kDemoTipExport),
        _shareItem(context, 'workspace', NIc.work, '发送到工作区',
            trailing: '演示', trailingTip: kDemoTipSendToWorkspace),
      ],
    );
    if (picked == null || !context.mounted) return;

    switch (picked) {
      case 'path':
        await Clipboard.setData(ClipboardData(text: path));
        if (context.mounted) _toast(context, '已复制：$path');
      case 'name':
        await Clipboard.setData(ClipboardData(text: name));
        if (context.mounted) _toast(context, '已复制：$name');
      case 'export':
      case 'workspace':
        if (context.mounted) _toast(context, '这一项还没接上');
    }
  }

  PopupMenuItem<String> _shareItem(
    BuildContext context,
    String value,
    NIc ic,
    String label, {
    String? trailing,
    String? trailingTip,
  }) {
    final t = context.tok;
    return PopupMenuItem<String>(
      value: value,
      height: 34,
      child: Row(
        children: <Widget>[
          NIcon(ic, size: 14, color: t.muted),
          const SizedBox(width: 9),
          Text(label, style: TextStyle(fontSize: 12.5, color: t.text)),
          if (trailing != null) ...<Widget>[
            const Spacer(),
            const SizedBox(width: 14),
            // 这里不挂 NDemoTag 那一枚胶囊：菜单行固定 34 高 / 定位按 220 宽算，
            // 胶囊会把行宽撑开。改为给「演示」这两个字加同一个 tooltip —— 口径与
            // 胶囊一致（见 demo_tag.dart 的 kDemoTip*），宽度一个像素都不变。
            Tooltip(
              message: trailingTip ?? kDemoTagLabel,
              child: Text(trailing, style: TextStyle(fontSize: 10.5, color: t.faint)),
            ),
          ],
        ],
      ),
    );
  }

  /// 一句话反馈。窗口是浮层，不能借用 Scaffold 的 SnackBar 位置
  /// （那会跑到窗口底下去），所以用 OverlayEntry 自己在窗口上方飘一条。
  ///
  /// 给了 [onUndo] 就是一条「可撤销」提示：右边多一个「撤销」，停留时间也从
  /// 1.8 秒放宽到 6 秒，期间不吃鼠标事件（没有撤销时整条都忽略指针，别挡住
  /// 底下的界面）。点下去先执行撤销，再用**同一条**提示条报结果 —— 这样
  /// 不必在旧窗口已经销毁之后去用它的 BuildContext。
  void _toast(BuildContext context, String message, {String Function()? onUndo}) {
    final t = context.tok;
    final OverlayState overlay = Overlay.of(context, rootOverlay: true);
    late OverlayEntry entry;
    String text = message;
    bool canUndo = onUndo != null;
    // 延时关闭用「第几次」记账而不是 Timer：本文件没有引 dart:async，而
    // 撤销之后要重新计时，旧的那次必须失效。
    int generation = 0;
    void arm(int ms) {
      final int g = ++generation;
      Future<void>.delayed(Duration(milliseconds: ms), () {
        if (g == generation && entry.mounted) entry.remove();
      });
    }

    entry = OverlayEntry(
      builder: (BuildContext c) => Positioned(
        left: 0,
        right: 0,
        bottom: 28,
        child: IgnorePointer(
          ignoring: !canUndo,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: t.text,
                borderRadius: NRadius.r8,
                boxShadow: NShadow.sh2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      text,
                      style: TextStyle(fontSize: 12, color: t.bg),
                    ),
                  ),
                  if (canUndo) ...<Widget>[
                    const SizedBox(width: 12),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          text = onUndo!();
                          canUndo = false;
                          entry.markNeedsBuild();
                          arm(1800);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            border: Border.all(color: t.bg),
                            borderRadius: NRadius.r6,
                          ),
                          child: Text(
                            '撤销',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: t.bg,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    arm(canUndo ? 6000 : 1800);
  }
}

/// 标题栏上的小按钮。
///
/// 不用 `NIconButton` 是因为它按「悬停换色」取前景色，而删除那个要**常驻**
/// 红色 —— 危险操作不该只有鼠标移上去才看得出来。
class _WinButton extends StatefulWidget {
  const _WinButton({
    required this.ic,
    required this.onTap,
    this.tooltip,
    this.color,
  });

  final NIc ic;
  final VoidCallback onTap;
  final String? tooltip;
  final Color? color;

  @override
  State<_WinButton> createState() => _WinButtonState();
}

class _WinButtonState extends State<_WinButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color fg = widget.color != null
        ? (_hover ? widget.color! : widget.color!.withValues(alpha: 0.78))
        : (_hover ? t.text : t.muted);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip ?? '',
        waitDuration: const Duration(milliseconds: 450),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(left: 2),
              decoration: BoxDecoration(
                color: _hover ? t.hover : Colors.transparent,
                borderRadius: NRadius.r7,
              ),
              alignment: Alignment.center,
              child: NIcon(widget.ic, size: 15, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// 右下角的改大小把手。
class _ResizeGrip extends StatefulWidget {
  const _ResizeGrip({required this.onDrag, required this.color});

  final ValueChanged<Offset> onDrag;
  final Color color;

  @override
  State<_ResizeGrip> createState() => _ResizeGripState();
}

class _ResizeGripState extends State<_ResizeGrip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeDownRight,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (DragUpdateDetails d) => widget.onDrag(d.delta),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CustomPaint(
            painter: _GripPainter(_hover ? t.accent : widget.color),
          ),
        ),
      ),
    );
  }
}

class _GripPainter extends CustomPainter {
  _GripPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    // 三道斜线，越靠角越长 —— 通行画法，一眼看出是「拽这里改大小」。
    for (int i = 1; i <= 3; i++) {
      final double d = i * 4.5;
      canvas.drawLine(
        Offset(size.width - d, size.height - 2),
        Offset(size.width - 2, size.height - d),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}

// ── 窗口主体：左预览 | 中间 bar | 右字段 ────────────────────────

class _Body extends StatelessWidget {
  const _Body({required this.state, this.onOpenBook});

  final DetailWindowState state;
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double barW = _kBarW;
        const double minLeft = 150;
        const double minRight = 190;
        final double avail = c.maxWidth - barW;

        // 右栏收起来了：左预览铺满，交界处只留一个展开按钮。
        // 看整页大图时那栏字段是碍事的，收起来之后纸能大一圈。
        if (!state.fieldsOpen) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: _Preview(state: state, onOpenBook: onOpenBook),
              ),
              _SplitBar(
                open: false,
                onToggle: () => detailWindows.edit(
                  state.id,
                  (DetailWindowState w) => w.fieldsOpen = true,
                ),
              ),
            ],
          );
        }

        final double leftW;
        if (avail <= minLeft + minRight) {
          // 窗口被拖得极窄：不再坚持比例，两边平分，bar 也藏起来，
          // 否则一侧会被压到 0 宽、内容直接溢出。
          leftW = math.max(0.0, avail * 0.5);
        } else {
          leftW = (avail * state.split).clamp(minLeft, avail - minRight);
        }
        final bool showBar = avail > minLeft + minRight;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: showBar ? leftW : avail * 0.5,
              child: _Preview(state: state, onOpenBook: onOpenBook),
            ),
            _SplitBar(
              open: true,
              onToggle: () => detailWindows.edit(
                state.id,
                (DetailWindowState w) => w.fieldsOpen = false,
              ),
              // 窄到放不下两栏时不画抓手（没有比例可调），
              // 但收起按钮还得在 —— 那是唯一的出路。
              onDrag: showBar ? (double dx) => _dragSplit(dx, avail) : null,
              onReset: showBar
                  ? () => detailWindows.edit(
                        state.id,
                        (DetailWindowState w) => w.split = _kSplitDefault,
                      )
                  : null,
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: t.bg,
                  border: Border(
                    left: BorderSide(color: showBar ? Colors.transparent : t.line),
                  ),
                ),
                child: _Fields(state: state),
              ),
            ),
          ],
        );
      },
    );
  }

  void _dragSplit(double dx, double avail) {
    detailWindows.edit(state.id, (DetailWindowState w) {
      const double minLeft = 150;
      const double minRight = 190;
      final double px = (avail * w.split + dx).clamp(minLeft, avail - minRight);
      w.split = px / avail;
    });
  }
}

/// 左右之间那条 bar。三件事：拖动改比例、双击回到七三开、交界处顶上的
/// 小按钮收起/展开右栏。和书架上下两格中间那条是同一套做法（贯穿细线 +
/// 中间抓手 + 双击复位），只是转 90° 并多了那颗按钮。
///
/// 按钮放**上方**而不是正中间：中间是拖拽抓手的位置（三颗圆点，用户已经
/// 认那个形状了），两个控件叠在一起会互相抢点击。上方那一格正好与左预览
/// 的表头同高（表头 36 高），按钮看着就像表头的一部分。
class _SplitBar extends StatefulWidget {
  const _SplitBar({
    required this.open,
    required this.onToggle,
    this.onDrag,
    this.onReset,
  });

  /// 右栏现在是展开的吗（决定箭头朝向与提示文案）。
  final bool open;

  /// 点那颗按钮。
  final VoidCallback onToggle;

  /// 右栏收起来时没有东西可拖，传 null。
  final ValueChanged<double>? onDrag;
  final VoidCallback? onReset;

  @override
  State<_SplitBar> createState() => _SplitBarState();
}

class _SplitBarState extends State<_SplitBar> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final bool hot = _hover || _dragging;
    final bool canDrag = widget.onDrag != null;
    return MouseRegion(
      cursor: canDrag ? SystemMouseCursors.resizeColumn : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: canDrag ? (_) => setState(() => _dragging = true) : null,
        onHorizontalDragUpdate:
            canDrag ? (DragUpdateDetails d) => widget.onDrag!(d.delta.dx) : null,
        onHorizontalDragEnd: canDrag ? (_) => setState(() => _dragging = false) : null,
        onHorizontalDragCancel: canDrag ? () => setState(() => _dragging = false) : null,
        onDoubleTap: widget.onReset,
        child: Tooltip(
          message: canDrag ? '拖动改左右比例 · 双击回到七三开' : '',
          waitDuration: const Duration(milliseconds: 500),
          child: SizedBox(
            width: _kBarW,
            child: Stack(
              children: <Widget>[
                // 贯穿整条 bar 的细线，悬停时亮起来。
                Align(
                  alignment: Alignment.center,
                  child: Container(width: 1, color: hot ? t.accent : t.line),
                ),
                // 中间的抓手。收起来之后没有比例可调，就不画了。
                if (canDrag)
                  Align(
                    alignment: Alignment.center,
                    child: Container(
                      width: 8,
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: hot ? t.accentSoft : t.panel2,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (int i = 0; i < 3; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 2),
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
                  ),
                // 交界处顶上的收起/展开按钮，压在细线上，看着像卡在
                // 分界线上的一颗扣子。
                Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _SplitToggle(open: widget.open, onTap: widget.onToggle),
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

/// 分界线上那颗按钮：收起 / 展开右栏。
///
/// 用面板底色 + 一圈边线压住贯穿的细线，所以读起来是「分界线上的一颗
/// 扣子」而不是浮在纸上的东西。
///
/// 静止状态也带完整的边线与图钉色（不是只在悬停时才有），因为它得能被
/// 一眼找出来 —— 但配的是 accent2（深赭 #92400E）那种慢色，不是高亮的
/// accent（#D97706）：分界线是块安静的地方，按钮醒目就够了，不该在那里
/// 亮起一盏灯。
class _SplitToggle extends StatefulWidget {
  const _SplitToggle({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  State<_SplitToggle> createState() => _SplitToggleState();
}

class _SplitToggleState extends State<_SplitToggle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final String label = widget.open ? '收起信息栏' : '展开信息栏';
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: _kToggleSize,
              height: _kToggleSize,
              decoration: BoxDecoration(
                // 底色始终是那层淡琥珀（accentSoft），不等到悬停才出现。
                // 用户要的是「一眼能看见」，但 accentSoft 只是纸面上一点暖色 ——
                // 亮的是边框和箭头，不是整块底色，所以醒目而不刺眼。
                color: t.accentSoft,
                borderRadius: NRadius.r6,
                // 边线与箭头静止时就用 accent2（深赭 #92400E），悬停才升到 accent。
                border: Border.all(color: _hover ? t.accent : t.accent2),
                boxShadow: _hover ? NShadow.sh2 : NShadow.sh1,
              ),
              alignment: Alignment.center,
              // 展开时箭头指向右（「收到右边去」），收起后翻过来（「放出来」）。
              child: Transform.rotate(
                angle: widget.open ? 0 : math.pi,
                child: NIcon(NIc.right, size: 14, color: _hover ? t.accent : t.accent2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 左边：预览 ──────────────────────────────────────────────────
class _Preview extends StatelessWidget {
  const _Preview({required this.state, this.onOpenBook});

  final DetailWindowState state;
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    final DetailTarget target = state.target;
    return switch (target) {
      FolderTarget(:final NbFolder folder) => _FolderPreview(
        state: state,
        folder: folder,
      ),
      BookTarget(:final Nb book) => _BookPreview(
        state: state,
        book: book,
        onOpenBook: onOpenBook,
      ),
    };
  }
}

// ── 左边（文件夹）：内含的所有书籍 ──────────────────────────────

class _FolderPreview extends StatelessWidget {
  const _FolderPreview({required this.state, required this.folder});

  final DetailWindowState state;
  final NbFolder folder;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // 口径统一走 folderBooks()，别在这里另写一遍 switch ——
    // 卡片说「34 本」而点开只有 12 本，就是这么来的。
    final List<Nb> books = folderBooks(folder);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          height: 36,
          padding: const EdgeInsets.only(left: 12, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              Text(
                '内含 ${books.length} 本',
                style: TextStyle(fontSize: 11.5, color: t.muted),
              ),
              const Spacer(),
              _PreviewSeg(
                grid: state.previewGrid,
                onPick: (bool v) => detailWindows.edit(
                  state.id,
                  (DetailWindowState w) => w.previewGrid = v,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: books.isEmpty
              ? const NEmpty(
                  ic: NIc.shelf,
                  title: '这个文件夹是空的',
                  hint: '右键书 → 打开文件所在的文件夹，可以把书归进来',
                )
              : state.previewGrid
              ? _PreviewGrid(books: books)
              : _PreviewList(books: books),
        ),
      ],
    );
  }
}

/// 预览里的「封面 / 列表」两个小切换。
class _PreviewSeg extends StatelessWidget {
  const _PreviewSeg({
    required this.grid,
    required this.onPick,
    this.icTrue = NIc.grid,
    this.icFalse = NIc.listRows,
    this.tipTrue = '封面显示',
    this.tipFalse = '列表显示',
  });

  final bool grid;
  final ValueChanged<bool> onPick;

  /// 两个格子的图标与提示语。文件夹预览是「封面 / 列表」，笔记本预览是
  /// 「整页 / 所有封面」—— 同样是两个格子，讲的是两件不同的事，
  /// 所以由调用方给，而不是在这里按 target 类型分叉。
  final NIc icTrue;
  final NIc icFalse;
  final String tipTrue;
  final String tipFalse;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r7,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _seg(context, true, icTrue, tipTrue),
          _seg(context, false, icFalse, tipFalse),
        ],
      ),
    );
  }

  Widget _seg(BuildContext context, bool value, NIc ic, String tip) {
    final t = context.tok;
    final bool on = grid == value;
    return Semantics(
      button: true,
      selected: on,
      label: tip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => onPick(value),
          child: Tooltip(
            message: tip,
            waitDuration: const Duration(milliseconds: 400),
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: 26,
              height: 22,
              decoration: BoxDecoration(
                color: on ? t.bg : Colors.transparent,
                borderRadius: NRadius.r5,
                boxShadow: on ? NShadow.sh1 : null,
              ),
              alignment: Alignment.center,
              child: NIcon(ic, size: 14, color: on ? t.accent2 : t.muted),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewGrid extends StatelessWidget {
  const _PreviewGrid({required this.books});

  final List<Nb> books;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double gap = 10;
        // 预览区通常不宽，每格给 78 就够认出是哪本书。
        final int cols = ((c.maxWidth + gap) / (78 + gap)).floor().clamp(2, 8);
        final double w = (c.maxWidth - gap * (cols - 1)) / cols;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
          child: Wrap(
            spacing: gap,
            runSpacing: gap + 2,
            children: <Widget>[
              for (final Nb b in books)
                SizedBox(
                  width: w,
                  child: _PreviewTile(book: b),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PreviewTile extends StatefulWidget {
  const _PreviewTile({required this.book});

  final Nb book;

  @override
  State<_PreviewTile> createState() => _PreviewTileState();
}

class _PreviewTileState extends State<_PreviewTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Nb b = widget.book;
    return Tooltip(
      message: '${titleOf(b)} · 看它的详细信息',
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          // 点开另一本书的详情窗 —— 顺手演示「窗口能多开」。
          onTap: () => detailWindows.openBook(b),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              AnimatedContainer(
                duration: NMotion.fast,
                transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
                decoration: BoxDecoration(
                  borderRadius: NRadius.r6,
                  boxShadow: _hover ? NShadow.sh2 : NShadow.sh1,
                ),
                // NBookCover 里面有 Stack，必须给死尺寸，否则会报
                // 「A Stack requires bounded constraints from its parent」。
                child: AspectRatio(
                  aspectRatio: 0.70,
                  child: NBookCover(
                    c1: b.c1,
                    c2: b.c2,
                    kind: b.kind,
                    title: titleOf(b),
                    author: b.author,
                    progress: b.progress,
                    writing: b.writing,
                    radius: 6,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                titleOf(b),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: t.text),
              ),
              const SizedBox(height: 2),
              Text(
                b.progressLabel,
                style: TextStyle(fontSize: 10, color: t.faint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewList extends StatelessWidget {
  const _PreviewList({required this.books});

  final List<Nb> books;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: books.length,
      separatorBuilder: (BuildContext context, int i) =>
          Divider(height: 1, color: t.line),
      itemBuilder: (BuildContext context, int i) {
        final Nb b = books[i];
        return InkWell(
          onTap: () => detailWindows.openBook(b),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            child: Row(
              children: <Widget>[
                Container(
                  width: 18,
                  height: 24,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: <Color>[b.c1, b.c2]),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        titleOf(b),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: t.text),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        b.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: t.faint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                NTag(b.kind),
                const SizedBox(width: 8),
                SizedBox(
                  width: 34,
                  child: Text(
                    b.progressLabel,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: b.finished ? t.ok : t.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ── 左边（书）：书页缩略图 ──────────────────────────────────────

/// 左边（笔记本）：主力书页预览 + 内含 N 本。
///
/// 「内含 N 本」本来就该待在左边：它回答的是「这本笔记本装了些什么」，
/// 和上面那张主力书首页是同一件事的两半。塞在右栏下沿会把十个字段顶上
/// 滚动条，而这扇窗的全部卖点就是「一眼看全」。
///
/// 一块笔记本能装好几本书，但封面、学习进度、详情窗预览**只看主力书**
/// —— 所以主力书必须是能换的（那一排书里点一下就是换），否则用户第一本
/// 选错了就再也没有补救的口子。
class _BookPreview extends StatelessWidget {
  const _BookPreview({required this.state, required this.book, this.onOpenBook});

  final DetailWindowState state;
  final Nb book;
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final List<Nb> inner = book.books;
    // 预览壳（在别处点一本「内含」的书开出来的窗）背后没有真笔记本，
    // 换主力书 / 新增书都无处落地，那两个控件直接不给。
    final bool real = !book.isPreview;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // ── 头：预览模式 ───────────────────────────────────────────
        Container(
          height: 36,
          padding: const EdgeInsets.only(left: 12, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              Text(
                state.pagePreview ? '主力书页预览' : '内含 ${inner.length} 本',
                style: TextStyle(fontSize: 11.5, color: t.muted),
              ),
              const SizedBox(width: 10),
              Text(
                '只渲染开头，不整本渲染',
                style: TextStyle(fontSize: 10, color: t.faint),
              ),
              const Spacer(),
              _PreviewSeg(
                grid: state.pagePreview,
                icTrue: NIc.eye,
                icFalse: NIc.grid,
                tipTrue: '主力书整页',
                tipFalse: '所有书的封面',
                onPick: (bool v) => detailWindows.edit(
                  state.id,
                  (DetailWindowState w) => w.pagePreview = v,
                ),
              ),
            ],
          ),
        ),

        // ── 主体 ───────────────────────────────────────────────────
        Expanded(
          child: ColoredBox(
            color: t.canvas,
            child: state.pagePreview
                ? _BookThumb(
                    key: ValueKey<String>('${book.id}@${book.primaryBookId}'),
                    book: book,
                  )
                : inner.isEmpty
                ? const NEmpty(
                    ic: NIc.book,
                    title: '这本笔记本还没有书',
                    hint: '点右边「新增书」，或把书拖到书架上的这本笔记本上',
                  )
                : _PreviewGrid(books: inner),
          ),
        ),

        // ── 内含 N 本 · 主力书 ─────────────────────────────────────
        if (state.pagePreview)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      '内含 ${inner.length} 本 · 主力书',
                      style: TextStyle(fontSize: 11.5, color: t.faint),
                    ),
                    const SizedBox(width: 8),
                    if (real && inner.isNotEmpty) _primaryPicker(context, inner),
                    const Spacer(),
                    if (real)
                      NPillButton(
                        label: '新增书',
                        ic: NIc.plus,
                        primary: true,
                        onTap: () => _addBooks(context),
                      ),
                  ],
                ),
                if (inner.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 9),
                  SizedBox(
                    height: 96,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: inner.length,
                      separatorBuilder: (BuildContext c, int i) =>
                          const SizedBox(width: 8),
                      itemBuilder: (BuildContext c, int i) => _InnerBook(
                        book: inner[i],
                        isPrimary: inner[i].soloBookId == book.primaryBookId,
                        onTap: () {
                          if (!real) return;
                          setPrimaryBookOf(book, inner[i].soloBookId);
                          detailWindows.edit(state.id, (DetailWindowState _) {});
                          showToast(
                            context,
                            '主力书已换成《${inner[i].title}》',
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

        // ── 脚：进度 + 打开 ────────────────────────────────────────
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(top: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              Text(
                '${book.read} / ${book.total > 0 ? book.total : '?'} 页',
                style: TextStyle(fontSize: 11.5, color: t.faint),
              ),
              const Spacer(),
              NPillButton(
                label: '打开笔记本（读主力书）',
                ic: NIc.bookOpen,
                onTap: onOpenBook == null ? null : () => onOpenBook!(book),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 主力书下拉。选项就是「内含」那一排书。
  Widget _primaryPicker(BuildContext context, List<Nb> inner) {
    final t = context.tok;
    final String current = book.primary?.title ?? '（无主力书）';
    return PopupMenuButton<String>(
      tooltip: '换主力书',
      position: PopupMenuPosition.under,
      onSelected: (String id) {
        setPrimaryBookOf(book, id);
        detailWindows.edit(state.id, (DetailWindowState _) {});
        final String name = inner
            .firstWhere(
              (Nb b) => b.soloBookId == id,
              orElse: () => inner.first,
            )
            .title;
        showToast(context, '主力书已换成《$name》');
      },
      itemBuilder: (BuildContext c) => <PopupMenuEntry<String>>[
        for (final Nb b in inner)
          PopupMenuItem<String>(
            value: b.soloBookId,
            height: 34,
            child: Row(
              children: <Widget>[
                NIcon(
                  b.soloBookId == book.primaryBookId ? NIc.check : NIc.book,
                  size: 13,
                  color: b.soloBookId == book.primaryBookId
                      ? t.accent2
                      : t.faint,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    b.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: t.text),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: t.bg,
          border: Border.all(color: t.line),
          borderRadius: NRadius.r7,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: t.text),
              ),
            ),
            const SizedBox(width: 4),
            NIcon(NIc.chevDown, size: 12, color: t.muted),
          ],
        ),
      ),
    );
  }

  /// 「新增书」：走书籍库的选书模式，选完加进这本笔记本。
  void _addBooks(BuildContext context) {
    libraryWindow.show(
      mode: LibraryMode.pick,
      title: '往「${book.title}」里新增书',
      targetNotebookId: book.id,
      onPicked: (List<String> ids) {
        if (ids.isEmpty) return;
        for (final String id in ids) {
          addBookTo(book, id);
        }
        detailWindows.edit(state.id, (DetailWindowState _) {});
        showToast(context, '已加入 ${ids.length} 本');
      },
    );
  }
}

/// 「内含 N 本」那一排里的一本。
class _InnerBook extends StatelessWidget {
  const _InnerBook({
    required this.book,
    required this.isPrimary,
    required this.onTap,
  });

  final Nb book;
  final bool isPrimary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Tooltip(
      message: isPrimary ? '当前主力书' : '点一下设为主力书',
      waitDuration: const Duration(milliseconds: 420),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(
            width: 62,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // NBookCover 里面有 Stack，必须给死尺寸。
                SizedBox(
                  width: 62,
                  height: 80,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: NBookCover(
                          c1: book.c1,
                          c2: book.c2,
                          kind: book.kind,
                          radius: 5,
                          showText: false,
                        ),
                      ),
                      if (isPrimary)
                        Positioned(
                          left: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: t.accent,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(5),
                                bottomRight: Radius.circular(4),
                              ),
                            ),
                            child: const Text(
                              '主力',
                              style: TextStyle(
                                fontSize: 8.5,
                                height: 1.3,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                // Flexible 是给这个 2px 溢出的：这一格的高度被外层
                // SizedBox(height: 96) 钉死，封面 80 + 间距 4 + 标题在测试
                // 字体下要 14（真字体约 12），RenderFlex 于是溢出 2px 画黄黑条。
                // 让标题按剩余空间收，比加高整条更稳 —— 加高只对当前字体生效。
                Flexible(
                  child: Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: isPrimary ? t.text : t.muted,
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

/// 一页缩略图。
///
/// 自己建 [BookSource]、自己 [BookSource.dispose] —— 引擎层每次开文档都会
/// 解压 / 建索引 / 缓存位图，漏掉 dispose 就是每开一次窗口泄漏一份。
class _BookThumb extends StatefulWidget {
  const _BookThumb({super.key, required this.book});

  final Nb book;

  @override
  State<_BookThumb> createState() => _BookThumbState();
}

class _BookThumbState extends State<_BookThumb> {
  BookSource? _src;
  PageContent? _page;
  PageSize? _size;
  Object? _error;
  String _stage = '正在打开…';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_src == null && _error == null && _size == null) _load();
  }

  @override
  void dispose() {
    _src?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final NoteTokens t = context.tok;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final bool isPdf = widget.book.sampleAsset.toLowerCase().endsWith('.pdf');
    BookSource? src;
    try {
      final ByteData data = await rootBundle.load(widget.book.sampleAsset);
      final Uint8List bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (isPdf) {
        src = await PdfBookSource.openData(
          bytes,
          sourceName: 'detail${_thumbSeq++}-${widget.book.sampleAsset.split('/').last}',
          titleHint: widget.book.title,
        );
      } else {
        final EpubBookSource e = await EpubBookSource.openData(
          bytes,
          colors: _thumbColors(t, dark),
          fontFamily: kReadingFontFamily,
          fontFamilyFallback: kFontFallback,
        );
        // 只排开头两章：缩略图要看的是第 1 页，把整本排完（大书要好几秒）
        // 纯属浪费，而这一窗的全部意义就是「省开销」。
        if (mounted) setState(() => _stage = '正在排版…');
        await e.layoutPrefix(count: 2);
        src = e;
      }
      if (!mounted) {
        src.dispose();
        return;
      }
      final PageSize size = src.pageSizeAt(0);
      final PageContent content = await src.render(
        const RenderRequest(
          page: 0,
          scale: 0.6,
          // 光栅底色恒为浅色纸：深色主题靠画布层的纸张变换翻过来（见
          // book_page_canvas 的 rasterMatrix），把底色染深反而会让变换的前提失效。
          style: PageStyle(background: kReadingPaperLight),
        ),
      );
      if (!mounted) {
        src.dispose();
        return;
      }
      setState(() {
        _src = src;
        _size = size;
        _page = content;
      });
    } catch (e) {
      src?.dispose();
      if (mounted) setState(() => _error = e);
    }
  }

  /// 纸色与墨色取自 paper_tone.dart 的同一对常量 —— 与阅读器同源。
  ///
  /// PDF 也不例外：位图虽然永远按浅色纸渲，但显示时同样要变成深色纸（画布层
  /// 套纸张变换），所以这里不再有「PDF 恒白纸」这条分支。留着它的后果是
  /// 「详细信息」里一张白纸、打开阅读器一张深色纸，同一本书两副面孔。
  static Color _thumbPaper(NoteTokens t, bool dark) =>
      dark ? kReadingPaperDark : kReadingPaperLight;

  static LayoutColors _thumbColors(NoteTokens t, bool dark) => dark
      ? LayoutColors(
          text: kReadingInkDark,
          muted: t.muted,
          link: t.blueSoft,
          codeBackground: t.panel,
          rule: t.line2,
          quoteBar: t.accent,
          paper: kReadingPaperDark,
        )
      : LayoutColors(
          text: kReadingInkLight,
          muted: t.paperMuted,
          link: t.blue,
          codeBackground: t.paperPanel,
          rule: t.paperLine,
          quoteBar: t.accent,
          paper: kReadingPaperLight,
        );

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Object? err = _error;
    if (err != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              NIcon(NIc.bookOpen, size: 26, color: t.faint),
              const SizedBox(height: 10),
              Text(
                '这一页画不出来',
                style: TextStyle(fontSize: 12.5, color: t.muted),
              ),
              const SizedBox(height: 6),
              Text(
                '$err',
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ],
          ),
        ),
      );
    }

    final PageSize? size = _size;
    final PageContent? page = _page;
    if (size == null || page == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: t.accent),
            ),
            const SizedBox(height: 12),
            Text(_stage, style: TextStyle(fontSize: 11.5, color: t.faint)),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double pad = 20;
        final double zoom = math.min(
          (c.maxWidth - pad * 2) / size.width,
          (c.maxHeight - pad * 2) / size.height,
        );
        final bool isDark = Theme.of(context).brightness == Brightness.dark;
        final bool isPdf = widget.book.kind == 'PDF';
        return Center(
          child: BookPageCanvas(
            size: size,
            content: page,
            zoom: zoom.clamp(0.05, 4.0),
            pageIndex: 0,
            pageNumber: 1,
            paper: _thumbPaper(t, isDark),
            // 深色主题下 PDF 缩略图整页翻过来 —— 与阅读器同一个矩阵、同一对色值。
            rasterMatrix: (isDark && isPdf)
                ? darkRasterMatrix(
                    sourcePaper: kReadingPaperLight,
                    sourceInk: const Color(0xFF000000),
                  )
                : null,
          ),
        );
      },
    );
  }
}

// ── 右边：字段栏 ────────────────────────────────────────────────

class _Fields extends StatelessWidget {
  const _Fields({required this.state});

  final DetailWindowState state;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return switch (state.target) {
      FolderTarget(:final NbFolder folder) => _folderFields(context, t, folder),
      BookTarget(:final Nb book) => _bookFields(context, t, book),
    };
  }

  Widget _folderFields(BuildContext context, NoteTokens t, NbFolder f) {
    final int notes = folderBooks(f).fold<int>(
      0,
      (int a, Nb b) => a + b.notes,
    );
    return _scroll(
      context,
      <Widget>[
        _EditField(
          label: '名称',
          value: folderNameOf(f),
          hint: f.editable ? '文件夹名称' : '系统项不能改名',
          enabled: f.editable,
          onChanged: (String v) => renameFolder(f.id, v),
        ),
        _ReadField(label: '大小', value: f.sizeLabel),
        _PathField(label: '文件所在位置', value: f.dirPath),
        _ReadField(label: '上次打开时间', value: f.lastOpenedLabel),
        _ReadField(label: '笔记数量', value: '$notes 条（${f.count} 本合计）'),
        _EditField(
          label: '备注',
          value: folderRemarkOf(f),
          hint: '给这个文件夹写点什么',
          maxLines: 3,
          onChanged: (String v) => setFolderRemark(f.id, v),
        ),
        const SizedBox(height: 6),
        Text(
          f.editable
              ? '文件夹没有星级与标签 —— 那是笔记本才有的字段。'
              : '「${f.name}」是系统文件夹：不能改名、换图标或删除。',
          style: TextStyle(fontSize: 10.5, color: t.faint),
        ),
      ],
    );
  }

  Widget _bookFields(BuildContext context, NoteTokens t, Nb b) {
    return _scroll(
      context,
      <Widget>[
        _EditField(
          label: '名称',
          value: titleOf(b),
          hint: '书名',
          onChanged: (String v) => renameBook(b, v),
        ),
        _ReadField(label: '大小', value: b.sizeLabel),
        _PathField(label: '文件所在位置', value: b.filePath),
        _ReadField(label: '创建时间', value: b.created.isEmpty ? '—' : b.created),
        _ReadField(
          label: '上次打开时间',
          value: b.lastReadAt.isEmpty ? '从未打开' : b.lastReadAt,
        ),
        _Field(
          label: '星级',
          child: Align(
            alignment: Alignment.centerLeft,
            child: NStars(
              rating: ratingOf(b),
              size: 17,
              onTap: () => _editStars(context, b),
            ),
          ),
        ),
        _Field(
          label: '标签',
          child: _TagField(book: b),
        ),
        _ReadField(label: '笔记数量', value: '${b.notes} 条'),
        _EditField(
          label: '备注',
          value: remarkOf(b),
          hint: '这一本你想记住的事',
          maxLines: 3,
          onChanged: (String v) => setRemark(b, v),
        ),
      ],
    );
  }

  Future<void> _editStars(BuildContext context, Nb b) async {
    final int? r = await showStarEditor(
      context,
      title: titleOf(b),
      rating: ratingOf(b),
    );
    if (r == null) return;
    setRating(b, r);
    // 数据层改了，但这一层不归任何 State 管 —— 借窗口自己的 edit 通知重画
    // （顺带把书架那边也刷了，见 mock_data 的 kLibraryChanged）。
    detailWindows.edit(state.id, (DetailWindowState _) {});
  }

  Widget _scroll(BuildContext context, List<Widget> children) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// 一个字段：小标题 + 内容。
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(fontSize: 11, color: t.faint),
          ),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }
}

/// 只读字段。
class _ReadField extends StatelessWidget {
  const _ReadField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return _Field(
      label: label,
      child: Text(
        value,
        style: TextStyle(fontSize: 12.5, color: t.text),
      ),
    );
  }
}

/// 路径字段：只读 + 一个复制按钮。
///
/// 路径通常比一栏宽，所以要能换行；又不能选中拖出去（TextField 的
/// 只读态会抢走拖拽），所以用 `SelectableText`。
class _PathField extends StatelessWidget {
  const _PathField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return _Field(
      label: label,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: t.panel2,
                borderRadius: NRadius.r7,
                border: Border.all(color: t.line),
              ),
              child: SelectableText(
                value,
                style: TextStyle(fontSize: 11.5, color: t.muted, height: 1.45),
              ),
            ),
          ),
          const SizedBox(width: 6),
          NIconButton(
            ic: NIc.export,
            size: 26,
            tooltip: '复制路径',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: value));
            },
          ),
        ],
      ),
    );
  }
}

/// 可编辑的一行。
///
/// 自己拿一个 `TextEditingController`：外部改了值（比如在别处改名）要跟着变，
/// 但**正在打字时不能被外部值打断** —— 所以只在「外部值与自己手上的不一致」
/// 时才回写，而打字这条路径上两者永远相等（写完就通知回上来了）。
class _EditField extends StatefulWidget {
  const _EditField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.maxLines = 1,
    this.enabled = true,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final int maxLines;
  final bool enabled;

  @override
  State<_EditField> createState() => _EditFieldState();
}

class _EditFieldState extends State<_EditField> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.value,
  );

  @override
  void didUpdateWidget(_EditField old) {
    super.didUpdateWidget(old);
    if (widget.value != _ctrl.text) {
      _ctrl.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return _Field(
      label: widget.label,
      child: TextField(
        controller: _ctrl,
        enabled: widget.enabled,
        maxLines: widget.maxLines,
        style: TextStyle(fontSize: 12.5, color: t.text),
        cursorColor: t.accent,
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.hint,
          hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 9,
            vertical: 8,
          ),
          filled: true,
          fillColor: t.panel2,
          enabledBorder: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.accent),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: NRadius.r7,
            borderSide: BorderSide(color: t.line),
          ),
        ),
        onChanged: widget.onChanged,
      ),
    );
  }
}

/// 标签字段：在这个窗口里就能增删改查。
///
/// 不做成「点一下弹一个编辑窗」：详情窗的整个卖点就是「一览无余」，
/// 为了加一个标签再叠一层弹窗，反而把它变成了两次跳转。
class _TagField extends StatefulWidget {
  const _TagField({required this.book});

  final Nb book;

  @override
  State<_TagField> createState() => _TagFieldState();
}

class _TagFieldState extends State<_TagField> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _add(String raw) {
    final String v = raw.trim();
    if (v.isEmpty) return;
    addTag(widget.book, v);
    _ctrl.clear();
    _bump();
  }

  void _remove(String tag) {
    removeTag(widget.book, tag);
    _bump();
  }

  /// 数据层没有 State 可 setState，靠窗口自己的通知重画这一栏。
  void _bump() {
    final DetailWindowState? w = detailWindows.byKey('book:${widget.book.title}');
    if (w != null) detailWindows.edit(w.id, (DetailWindowState _) {});
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final List<String> tags = tagsOf(widget.book);
    final List<String> suggestions = <String>[
      for (final ({String name, int count}) tg in kTags)
        if (!tags.contains(tg.name)) tg.name,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (tags.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '还没有标签',
              style: TextStyle(fontSize: 11.5, color: t.faint),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final String tg in tags)
                  GestureDetector(
                    onTap: () => _remove(tg),
                    child: Tooltip(
                      message: '点一下删掉「$tg」',
                      waitDuration: const Duration(milliseconds: 400),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 3, 5, 3),
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: NRadius.r6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              tg,
                              style: TextStyle(fontSize: 11.5, color: t.accent2),
                            ),
                            const SizedBox(width: 4),
                            NIcon(NIc.close, size: 11, color: t.accent2),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _ctrl,
                style: TextStyle(fontSize: 12, color: t.text),
                cursorColor: t.accent,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '输入标签，回车添加',
                  hintStyle: TextStyle(fontSize: 12, color: t.faint),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 8,
                  ),
                  filled: true,
                  fillColor: t.panel2,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: NRadius.r7,
                    borderSide: BorderSide(color: t.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: NRadius.r7,
                    borderSide: BorderSide(color: t.accent),
                  ),
                ),
                onSubmitted: _add,
              ),
            ),
            const SizedBox(width: 6),
            NIconButton(
              ic: NIc.plus,
              size: 28,
              tooltip: '添加标签',
              onTap: () => _add(_ctrl.text),
            ),
          ],
        ),
        if (suggestions.isNotEmpty) ...<Widget>[
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String s in suggestions.take(6))
                GestureDetector(
                  onTap: () => _add(s),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: NRadius.r6,
                      border: Border.all(color: t.line),
                    ),
                    child: Text(
                      '+ $s',
                      style: TextStyle(fontSize: 11, color: t.muted),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ── 最小化之后那一排小按钮 ──────────────────────────────────────

class _Dock extends StatelessWidget {
  const _Dock({required this.windows});

  final List<DetailWindowState> windows;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final DetailWindowState w in windows) _WinChip(state: w),
      ],
    );
  }
}

class _WinChip extends StatefulWidget {
  const _WinChip({required this.state});

  final DetailWindowState state;

  @override
  State<_WinChip> createState() => _WinChipState();
}

class _WinChipState extends State<_WinChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final DetailTarget target = widget.state.target;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () => detailWindows.toggleMinimize(widget.state.id),
        child: Tooltip(
          message: '点一下还原「${target.windowTitle}」',
          waitDuration: const Duration(milliseconds: 400),
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 32,
            padding: const EdgeInsets.only(left: 10, right: 4),
            decoration: BoxDecoration(
              color: t.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _hover ? t.accent : t.line2),
              boxShadow: NShadow.sh2,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NIcon(target.icon, size: 13, color: t.accent2),
                const SizedBox(width: 7),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    target.windowTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: t.text),
                  ),
                ),
                const SizedBox(width: 4),
                NIconButton(
                  ic: NIc.restore,
                  size: 22,
                  tooltip: '还原',
                  onTap: () => detailWindows.toggleMinimize(widget.state.id),
                ),
                NIconButton(
                  ic: NIc.close,
                  size: 22,
                  tooltip: '关闭',
                  onTap: () => detailWindows.close(widget.state.id),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
