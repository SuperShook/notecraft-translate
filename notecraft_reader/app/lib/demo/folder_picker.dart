// Notecraft · 「选文件夹」小浮层
//
// 一件事：让用户从**现有**文件夹里挑一个，或者明确地「不放进任何文件夹」。
// 它不建文件夹、不改归属、不认识书架 —— 只把用户挑的那一个 id 交回去。
//
// 为什么是 dialog，而不是像标签窗那样挂在 Stack 上的应用内浮层：
//   标签窗要一边开着一边看底下的书架（那是「整理」，是背景任务），所以它铺在
//   书架上、不挡交互。这里相反 —— 它是**一个必须答完的问题**：调用方拿到答案
//   才继续（挑完就归位）。做成应用内浮层就得自己实现挡板、点外面关、Esc 关
//   这三件事，还要在 Stack 里跟别人排层；showDialog 三样自带，且 item_menu.dart
//   的 _Sheet 已经把「这套壳长什么样」定好了 —— 抄它就不会跟别处不一致。
//   代价是这一屏被压暗，而在这里压暗正是想要的「先答这个」。
//
// 为什么列表是**平的**却带缩进 + 右侧完整路径：
//   文件夹是任意层级的树。做成可展开的折叠树会多出一整套「展开/收起」状态，
//   而选文件夹是个一次性动作，用户只关心「它在哪一层、在哪一支」。平铺 +
//   深度缩进让整棵树一眼看全（少点几下），右侧的 `甲 › 甲之一` 再把位置说死
//   —— 光有缩进的话，两个不同支下同名的「笔记」分不出谁是谁。
//
// 三个系统文件夹（所有笔记本 / 未被收录的笔记本 / 最近使用的笔记本）一条都不列：
// 它们是「按条件现算的视图」，不是**容器** —— 把笔记本「放进最近使用的笔记本」
// 明天就自己消失了，那不是用户能选的目的地（与 createNotebook 的 folderIds
// 注释同一条理由）。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 主文本的基准左内边距（不含层级缩进）。
const double _kPadLeft = 10;

/// 每深一层多缩进多少。16 = 一个图标宽度再多一点：三四层下来还能看出层级，
/// 又不至于把文件夹名挤到只剩两三个字。
const double _kIndent = 16;

/// 右侧那串完整路径最多占多宽。
///
/// 它是**补充说明**，不该把主文本（文件夹名）挤没：名字才是用户用来认的东西，
/// 路径是用来消歧的。两头都得看见，所以给副标题封顶、超出打省略号。
const double _kSubMax = 190;

/// 面板宽度。
const double _kWidth = 360;

/// 面板最高多高，超过就让内容滚。
///
/// 一个 40 行的列表铺满整屏会把「这是个小选择」这件事说反 —— 用户会以为进了
/// 一个新页面，然后找返回键。
const double _kMaxHeight = 420;

/// 一次选择的答案。
///
/// 刻意做成「picked + folderId」两个字段，而不是用 `String?` 兼表三态
/// （null = 取消 / null = 不放进任何文件夹，同一个 null 两种意思）：
/// 调用方写 `if (r.picked) ...` 时不可能把「用户关了窗」当成「不要文件夹」。
class FolderPick {
  const FolderPick.picked(this.folderId) : picked = true;
  const FolderPick.cancelled() : picked = false, folderId = null;

  /// true = 用户选了一个；false = 用户取消了（点外面 / Esc / 「取消」）。
  final bool picked;

  /// 选中的文件夹 id；null = 不放进任何文件夹。
  final String? folderId;

  @override
  String toString() => picked ? 'FolderPick.picked($folderId)' : 'FolderPick.cancelled()';
}

/// 弹出「选文件夹」，返回用户的选择。
///
/// 点外面 / Esc / 点「取消」三条路都返回 [FolderPick.cancelled]（showDialog
/// 在这三种情况下都交回 null，这里统一翻译一次，调用方不用各自判 null）。
Future<FolderPick> showFolderPicker(
  BuildContext context, {
  required String title,
  bool allowNone = false,
}) async {
  final FolderPick? r = await showDialog<FolderPick>(
    context: context,
    builder: (BuildContext context) => _FolderPicker(title: title, allowNone: allowNone),
  );
  return r ?? const FolderPick.cancelled();
}

/// 一行：一个文件夹（或「不放进任何文件夹」）加上它的层级缩进。
typedef _PickItem = ({NbFolder? f, int depth});

/// 把文件夹树摊平成一列，父在前、子孙紧跟在后（前序遍历）。
///
/// 用 [sortedFolders] 取根层（那里已经把系统文件夹排在前面、置顶的排在后面），
/// 只滤掉系统文件夹；子层靠 [NbFolder.children] 递归。
///
/// 最后那一步是兜底：parentId 指向一个已不存在的文件夹时，它既不在根层、
/// 也走不到，整个文件夹会在界面上凭空消失。文件是 JSON、手改得动，所以宁可
/// 把它当根层补在末尾 —— 「列所有非系统文件夹」这句话得字面成立。
List<_PickItem> _flatten() {
  final List<_PickItem> out = <_PickItem>[];
  final Set<String> seen = <String>{};

  void walk(NbFolder f, int depth) {
    if (!seen.add(f.id)) return;
    out.add((f: f, depth: depth));
    for (final NbFolder c in f.children) {
      walk(c, depth + 1);
    }
  }

  final List<NbFolder> roots = sortedFolders(0).where((NbFolder f) => !f.isSystem).toList();
  for (final NbFolder r in roots) {
    walk(r, 0);
  }
  for (final NbFolder f in kFolders) {
    if (!f.isSystem && !seen.contains(f.id)) walk(f, 0);
  }
  return out;
}

class _FolderPicker extends StatelessWidget {
  const _FolderPicker({required this.title, required this.allowNone});

  final String title;
  final bool allowNone;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    final List<_PickItem> rows = _flatten();
    void cancel() => Navigator.of(context).pop(const FolderPick.cancelled());
    void pick(String? id) => Navigator.of(context).pop(FolderPick.picked(id));

    final List<Widget> items = <Widget>[];
    if (allowNone) {
      items.add(_Row(ic: NIc.inbox, name: '不放进任何文件夹', sub: '', depth: 0, onTap: () => pick(null)));
    }
    for (final _PickItem r in rows) {
      items.add(
        _Row(
          ic: r.f!.ic,
          name: r.f!.name,
          // 从根算起的完整链，而不只是父名：父名在平铺列表里会撞车。
          // 根层文件夹的链只有它自己 —— 那串字与左边的主文本一模一样，
          // 两栏并排显示同一个名字（「政治 / 历史 | 政治 / 历史」）只是噪声。
          sub: r.f!.path.length > 1 ? r.f!.path.map((NbFolder x) => x.name).join(' › ') : '',
          depth: r.depth,
          onTap: () => pick(r.f!.id),
        ),
      );
    }
    if (rows.isEmpty) {
      // 空态只给一句话，不用 NEmpty（52px 的图标块在这个小窗里比内容还重）。
      // 注意 allowNone 时这一句是**追加**在那一行下面：这时候「不放进任何
      // 文件夹」恰恰是唯一还能做的选择，把它一起藏掉等于把用户关在没有出路的窗里。
      items.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
          child: Text(
            '还没有文件夹，先去书架建一个',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: t.faint),
          ),
        ),
      );
    }

    return Shortcuts(
      // 键盘用户不该只能靠鼠标点「取消」。这套写法与 item_menu.dart 的 _Sheet
      // 一致：Esc → DismissIntent → 就地当取消。
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (DismissIntent _) {
              cancel();
              return null;
            },
          ),
        },
        // 这个窗里没有输入框，焦点得自己找个落脚点：[Shortcuts] 只对**有焦点的
        // 子树**响应键盘事件，不给一个 autofocus 的焦点，Esc 根本传不到上面那层。
        child: Focus(
          autofocus: true,
          child: Dialog(
            // 面板壳照 tag_window 的窗口：t.panel + r12 + line2 + sh3。
            // 跟着 Dialog 走的是「语义」（挡板 / Esc / 点外面），不是外观。
            backgroundColor: Colors.transparent,
            elevation: 0,
            child: Container(
              decoration: BoxDecoration(
                color: t.panel,
                borderRadius: NRadius.r12,
                border: Border.all(color: t.line2),
                boxShadow: NShadow.sh3,
              ),
              child: ClipRRect(
                borderRadius: NRadius.r12,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _kWidth, maxHeight: _kMaxHeight),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _head(t, rows.length),
                      // 列表是唯一会被压缩/滚动的部分：标题与「取消」必须一直
                      // 在（用户点不着取消，就只能看着一屏文件夹发呆）。
                      Flexible(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: items,
                          ),
                        ),
                      ),
                      _foot(t, cancel),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _head(NoteTokens t, int n) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              NIcon(NIc.folder, size: 14, color: t.accent2),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            n == 0 ? '当前没有可选的文件夹' : '$n 个文件夹 · 缩进是层级，右侧是从根算起的位置',
            style: TextStyle(fontSize: 10.5, color: t.faint),
          ),
        ],
      ),
    );
  }

  Widget _foot(NoteTokens t, VoidCallback cancel) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 7, 9, 7),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          const Spacer(),
          TextButton(
            onPressed: cancel,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text('取消', style: TextStyle(fontSize: 12.5, color: t.muted)),
          ),
        ],
      ),
    );
  }
}

/// 列表里的一行。自己做悬停反馈 —— 平铺的树里，没有悬停高亮就看不清
/// 鼠标到底压在父行还是子行上。
class _Row extends StatefulWidget {
  const _Row({
    required this.ic,
    required this.name,
    required this.sub,
    required this.depth,
    required this.onTap,
  });

  final NIc ic;
  final String name;
  final String sub;
  final int depth;
  final VoidCallback onTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        // 整行可点（含名字与路径之间的空白）。缩进很深的行左半边是空的，
        // 只有文字能点的话，用户会以为那一行坏了。
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          decoration: BoxDecoration(
            color: _hover ? t.hover : null,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          padding: EdgeInsets.fromLTRB(_kPadLeft + widget.depth * _kIndent, 7, 12, 7),
          child: Row(
            children: <Widget>[
              NIcon(widget.ic, size: 14, color: _hover ? t.accent2 : t.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text),
                ),
              ),
              if (widget.sub.isNotEmpty) ...<Widget>[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _kSubMax),
                  child: Text(
                    widget.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 10.5, color: t.faint),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
