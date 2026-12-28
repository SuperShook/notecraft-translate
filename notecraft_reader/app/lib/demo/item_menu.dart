// Notecraft · 元素右键菜单与就地编辑窗
//
// 三样东西放一起，因为它们服务同一件事「对某个元素做点什么」：
//
//   1. showItemMenu  —— 文件夹与书籍共用的右键菜单（笔记本比文件夹多两档）。
//   2. showStarEditor —— 点星级弹的小窗。
//   3. showTagEditor  —— 点标签弹的小窗。
//
// 为什么菜单不收数据、不做事：它只把「用户点了哪一项」这个枚举交回去。
// 调用方（书架）才知道该改什么、改完要不要重排。菜单一旦自己动手改
// kBooks，就得同时知道排序规则、置顶规则、以及哪一份状态才是权威 ——
// 那是书架的职责，混进来两个地方都能改数据，早晚对不上。
//
// 为什么用 showMenu 而不是自绘浮层：桌面右键、触摸长按两条路都要能弹，
// showMenu 自带「点外面关掉」「Esc 关掉」「避开屏幕边缘」这三件事，
// 自绘要各写一遍还容易在窄屏上把菜单顶出屏幕。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 右键菜单能交回的动作。
enum ItemAction {
  open,

  /// 弹出「详细信息」窗口（文件夹与书都有）
  detail,

  /// 打开文件所在的文件夹（浏览器里只能给出路径，桌面端能真的打开）
  openLocation,

  pin,
  autoOpen,
  addTag,
  setRating,
  export,
  share,
  sync,
  delete,

  /// 「记忆位置」排序下自己挪一格
  moveUp,
  moveDown,

  /// 笔记本归属：移动到某个文件夹（先移出旧的，结果 = 只属于那一格）
  moveToFolder,

  /// 笔记本归属：复制到某个文件夹（旧的一条都不动，两处都有）
  copyToFolder,
}

/// 弹右键菜单，返回用户选的那一项；点外面关掉则返回 null。
///
/// [at] 是全局坐标（右键位置或长按位置）。菜单会自动避开屏幕边缘 ——
/// 靠近右下角的元素弹出完整十项时，不自避就会有一半在屏幕外点不到。
Future<ItemAction?> showItemMenu(
  BuildContext context, {
  required Offset at,
  required bool isBook,
  required bool pinned,
  required bool autoOpen,
  required bool canReorder,
}) {
  final t = context.tok;
  final RenderObject? overlay = Overlay.of(context).context.findRenderObject();
  final Size screen = overlay is RenderBox ? overlay.size : const Size(1920, 1080);

  final List<PopupMenuEntry<ItemAction>> items = <PopupMenuEntry<ItemAction>>[
    _item(t, ItemAction.open, NIc.bookOpen, '打开'),
    _item(t, ItemAction.detail, NIc.info, '详细信息…'),
    if (isBook) ...<PopupMenuEntry<ItemAction>>[
      _item(t, ItemAction.openLocation, NIc.folderOpen, '打开文件所在的文件夹'),
      _item(t, ItemAction.autoOpen, NIc.autoOpen, '打开软件时自动打开', trailing: autoOpen ? '已开' : null),
    ],
    _item(t, ItemAction.pin, NIc.pin, pinned ? '取消置顶' : '置顶', trailing: pinned ? '已置顶' : null),
    if (canReorder) ...<PopupMenuEntry<ItemAction>>[
      _item(t, ItemAction.moveUp, NIc.down, '上移一位', flip: true),
      _item(t, ItemAction.moveDown, NIc.down, '下移一位'),
    ],
    const PopupMenuDivider(),
    if (isBook) ...<PopupMenuEntry<ItemAction>>[
      // 归属那两档只给笔记本：文件夹的「在哪一层」靠 parentId（拖拽与新建时定），
      // 没有「同时属于两个文件夹」这回事，也就没有「复制到」可谈。
      // 文案带省略号：两项都会再弹一个小窗要用户接着答。
      _item(t, ItemAction.moveToFolder, NIc.folder, '移动到文件夹…'),
      _item(t, ItemAction.copyToFolder, NIc.folderOpen, '复制到文件夹…'),
      _item(t, ItemAction.addTag, NIc.tag, '添加标签…'),
      _item(t, ItemAction.setRating, NIc.star, '修改星级…'),
    ],
    _item(t, ItemAction.export, NIc.export, '导出'),
    _item(t, ItemAction.share, NIc.share, '分享'),
    _item(t, ItemAction.sync, NIc.sync, '同步'),
    const PopupMenuDivider(),
    _item(t, ItemAction.delete, NIc.trash, '删除', danger: true),
  ];

  return showMenu<ItemAction>(
    context: context,
    position: RelativeRect.fromRect(Rect.fromPoints(at, at), Offset.zero & screen),
    color: t.panel,
    items: items,
  );
}

PopupMenuItem<ItemAction> _item(
  NoteTokens t,
  ItemAction value,
  NIc ic,
  String label, {
  String? trailing,
  bool danger = false,
  bool flip = false,
}) {
  final Color fg = danger ? t.rose : t.text;
  return PopupMenuItem<ItemAction>(
    value: value,
    height: 34,
    child: Row(
      children: <Widget>[
        // 上移用同一个「下箭头」图标翻转 180°，省一个图标；翻转的是图标
        // 本身而不是整行，文字不能跟着倒过来。
        Transform.rotate(
          angle: flip ? 3.1415926535897932 : 0,
          child: NIcon(ic, size: 14, color: danger ? t.rose : t.muted),
        ),
        const SizedBox(width: 9),
        Text(label, style: TextStyle(fontSize: 12.5, color: fg)),
        if (trailing != null) ...<Widget>[
          const Spacer(),
          const SizedBox(width: 14),
          Text(trailing, style: TextStyle(fontSize: 10.5, color: t.faint)),
        ],
      ],
    ),
  );
}

/// 修改星级。返回新的星级（0 = 清除评分）；点取消返回 null。
Future<int?> showStarEditor(BuildContext context, {required String title, required int rating}) {
  return showDialog<int>(
    context: context,
    builder: (BuildContext context) {
      final t = context.tok;
      int picked = rating;
      return StatefulBuilder(
        builder: (BuildContext context, StateSetter setInner) {
          return _Sheet(
            title: title,
            subtitle: '给这本书打分',
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: () => Navigator.of(context).pop(picked),
            extra: picked > 0
                ? TextButton(
                    onPressed: () => setInner(() => picked = 0),
                    child: Text('清除评分', style: TextStyle(fontSize: 12, color: t.rose)),
                  )
                : null,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (int i = 1; i <= 5; i++) ...<Widget>[
                    if (i > 1) const SizedBox(width: 6),
                    // 每颗星各自带 tooltip：一是鼠标扫过能知道点它会打几分，
                    // 二是测试里能按文案精确定位到第 i 颗（五颗星的图标完全
                    // 一样，靠位置找就得数树，很容易随着布局改动失效）。
                    Tooltip(
                      message: '打 $i 分',
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => setInner(() => picked = i),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: NIcon(
                              NIc.star,
                              size: 26,
                              color: i <= picked ? t.accent : t.line2,
                              stroke: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  Text(
                    picked == 0 ? '未评分' : '$picked / 5',
                    style: TextStyle(fontSize: 12, color: t.muted),
                  ),
                ],
              ),
            ],
          );
        },
      );
    },
  );
}

/// 编辑标签。返回新标签列表；点取消返回 null。
Future<List<String>?> showTagEditor(
  BuildContext context, {
  required String title,
  required List<String> tags,
}) {
  return showDialog<List<String>>(
    context: context,
    builder: (BuildContext context) {
      final t = context.tok;
      final List<String> working = List<String>.of(tags);
      final TextEditingController ctrl = TextEditingController();
      // 「常用标签」取自库里的标签统计，用户不用每次手打。
      final List<String> suggestions = <String>[
        for (final ({String name, int count}) tg in kTags) tg.name,
      ];

      void add(String v) {
        final String s = v.trim();
        if (s.isEmpty || working.contains(s)) return;
        working.add(s);
      }

      return StatefulBuilder(
        builder: (BuildContext context, StateSetter setInner) {
          return _Sheet(
            title: title,
            subtitle: '${working.length} 个标签',
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String tg in working)
                    GestureDetector(
                      onTap: () => setInner(() => working.remove(tg)),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 3, 5, 3),
                        decoration: BoxDecoration(color: t.accentSoft, borderRadius: NRadius.r6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(tg, style: TextStyle(fontSize: 11.5, color: t.accent2)),
                            const SizedBox(width: 5),
                            NIcon(NIc.close, size: 11, color: t.accent2),
                          ],
                        ),
                      ),
                    ),
                  if (working.isEmpty)
                    Text('还没有标签', style: TextStyle(fontSize: 11.5, color: t.faint)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: ctrl,
                      autofocus: true,
                      style: TextStyle(fontSize: 12.5, color: t.text),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '输入标签，回车添加',
                        hintStyle: TextStyle(fontSize: 12.5, color: t.faint),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: NRadius.r7,
                          borderSide: BorderSide(color: t.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: NRadius.r7,
                          borderSide: BorderSide(color: t.line),
                        ),
                      ),
                      onSubmitted: (String v) => setInner(() => add(v)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  NPillButton(
                    label: '添加',
                    ic: NIc.plus,
                    onTap: () => setInner(() => add(ctrl.text)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 建议标签：点一下加进去，点第二次去掉
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String s in suggestions)
                    if (!working.contains(s))
                      GestureDetector(
                        onTap: () => setInner(() => add(s)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            border: Border.all(color: t.line),
                            borderRadius: NRadius.r6,
                          ),
                          child: Text('+ $s', style: TextStyle(fontSize: 11, color: t.muted)),
                        ),
                      ),
                ],
              ),
            ],
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: () => Navigator.of(context).pop(working),
          );
        },
      );
    },
  );
}

/// 一个只有一行输入框的小窗。新建文件夹 / 新建笔记本 / 重命名都走它。
///
/// 不用 `AlertDialog` + `TextField` 自己拼：这套壳已经把 Esc 关窗、点外面
/// 关闭、按钮配色、圆角描边都定好了，再造一个只会跟别处不一致。
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  String subtitle = '',
  String initial = '',
  String hint = '',
  String confirmLabel = '确定',
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) {
      final t = context.tok;
      final TextEditingController ctrl = TextEditingController(text: initial)
        ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
      void submit() {
        final String v = ctrl.text.trim();
        if (v.isEmpty) return;
        Navigator.of(context).pop(v);
      }

      return _Sheet(
        title: title,
        subtitle: subtitle,
        confirmLabel: confirmLabel,
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: submit,
        children: <Widget>[
          TextField(
            controller: ctrl,
            autofocus: true,
            style: TextStyle(fontSize: 13, color: t.text),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: TextStyle(fontSize: 13, color: t.faint),
              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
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
            onSubmitted: (String _) => submit(),
          ),
        ],
      );
    },
  );
}

/// 两个编辑窗共用的外壳：标题 + 内容 + 右下角按钮。
class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.title,
    required this.subtitle,
    required this.children,
    required this.onCancel,
    required this.onConfirm,
    this.extra,
    this.confirmLabel = '确定',
  });

  final String title;
  final String subtitle;
  final List<Widget> children;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final Widget? extra;

  /// 右下角那个主按钮的字。默认「确定」，新建类操作传「新建」更贴切。
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // Shortcuts 让 Esc 关窗。默认只有点外面才关，键盘用户会卡在这里。
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (DismissIntent _) {
              onCancel();
              return null;
            },
          ),
        },
        child: Dialog(
          backgroundColor: t.panel,
          shape: RoundedRectangleBorder(
            borderRadius: NRadius.r9,
            side: BorderSide(color: t.line),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.text),
                  ),
                  const SizedBox(height: 3),
                  Text(subtitle, style: TextStyle(fontSize: 11.5, color: t.faint)),
                  const SizedBox(height: 16),
                  ...children,
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      ?extra,
                      const Spacer(),
                      TextButton(
                        onPressed: onCancel,
                        child: Text('取消', style: TextStyle(fontSize: 12.5, color: t.muted)),
                      ),
                      const SizedBox(width: 6),
                      NPillButton(label: confirmLabel, primary: true, onTap: onConfirm),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
