// Notecraft 阅读器「外壳」四部件：左侧竖工具栏 / 可停靠笔记栏 / 顶部标签栏 /
// 右缘页码轴。
//
// 为什么单独成文件、而不是长在 hybrid_main.dart 里：宿主那个 StatefulWidget
// 同时管加载、桥接、分栏和渲染，再往里塞四个壳部件就没有单独调外观的余地。
// 这四个部件是**纯展示**的 —— 不 import 任何 hybrid / bridge / pdfrx / foliate
// 模块，不读文件、不发网络、不持全局状态，所有数据与回调都由参数传入，所以能
// 脱离宿主跑控件测试（test/shell_chrome_test.dart）。
//
// 骨架照 BookxNote：左侧一条工具列、笔记栏可停靠、顶上一条标签、右缘一条页码轴。
// 视觉是我们自己的（暖白纸面 + 琥珀），不学原生 QT 那种灰框。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:notecraft/app/log.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 选中相关浮层的 **TapRegion 分组**。
///
/// 同组的区域之间互不算「外面」：点在工具条上、或点在批注框上，都不会触发
/// 对方的 onTapOutside。批注框要能点进去输入文字，就必须和工具条同组 ——
/// 否则那一下会被判成「点了别处」，选中态当场清掉、框跟着消失
/// （用户 2026-11-17）。
const Object kSelectionTapGroup = _SelectionTapGroup();

class _SelectionTapGroup {
  const _SelectionTapGroup();
}

// ── 色板 ────────────────────────────────────────────────────────────────────

/// 阅读器外壳色板，深浅两套。与宿主 hybrid_main.dart 里的 Chrome 同值 ——
/// 换了颜色要两边一起改，否则外壳和阅读区会出现两种暖白。
class ReaderPalette {
  const ReaderPalette(this.dark);

  /// true = 棕黑深色主题。
  final bool dark;

  Color get canvas => dark ? const Color(0xFF100E0C) : const Color(0xFFF3EFE7);
  Color get panel => dark ? const Color(0xFF1E1A16) : const Color(0xFFFFFDF8);
  Color get panel2 => dark ? const Color(0xFF26211C) : const Color(0xFFF6F2EA);
  Color get ink => dark ? const Color(0xFFF5F0E8) : const Color(0xFF1C1917);
  Color get muted => dark ? const Color(0xFFA8A096) : const Color(0xFF78716C);
  Color get line => dark ? const Color(0xFF332C25) : const Color(0xFFE4DFD3);
  Color get accent => const Color(0xFFF59E0B);

  /// 琥珀的淡底，用于「当前工具」的底色。收在一处而不是散着写
  /// accent.withValues，是为了深色主题下只调一个地方就能压住这层淡底。
  Color get accentSoft => accent.withValues(alpha: 0.18);

  /// ── 弹出层 / toast 用的一套色 ────────────────────────────────────────
  ///
  /// 与宿主 `Chrome` 的同名项保持一致（`Chrome` 那边是本体的口径，这里是
  /// 外壳的口径）。**两处必须同值** —— 外壳画 toast、宿主画右键菜单，
  /// 颜色不一致就会看到「同一个提示框有两种底色」。
  Color get popupBg => dark ? const Color(0xFF2A241E) : const Color(0xFFFFFDF8);
  Color get popupFg => dark ? const Color(0xFFEDE7DD) : const Color(0xFF1C1917);
  Color get popupHint =>
      dark ? const Color(0xFF8F877C) : const Color(0xFF6B655C);
  Color get popupLine =>
      dark ? const Color(0xFF3D352C) : const Color(0xFFE4DFD3);
}

// ── 预设色 ──────────────────────────────────────────────────────────────────

/// 墨色预设：黑 / 红 / 蓝 / 绿 / 紫 / 橙。
const List<Color> inkColorPresets = <Color>[
  Color(0xFF111827),
  Color(0xFFDC2626),
  Color(0xFF2563EB),
  Color(0xFF16A34A),
  Color(0xFF7C3AED),
  Color(0xFFEA580C),
];

/// 荧光笔预设四色：偏柔，压在文字上不糊字。
const List<Color> highlightColorPresets = <Color>[
  Color(0xFFFDE68A),
  Color(0xFFBBF7D0),
  Color(0xFFBFDBFE),
  Color(0xFFFBCFE8),
];

/// 工具按钮的视觉尺寸。44 宽的竖条里留 6 边距，正好 32。
const double _kBtnSize = 32;

/// 每条工具的条目高（32 控件 + 2 间距）。
const double _kItemPitch = 34;

/// 左侧工具列的显示顺序：与 BookxNote 一致，用户逐条确认过。
/// 撤销 / 重做 / 橡皮擦 / 墨色 / 笔记栏 / 设置不在这个表里，它们形状不同，
/// 在 [ToolStrip.build] 里单独构造。
const List<InkTool> _stripToolOrder = <InkTool>[
  InkTool.select,
  InkTool.highlighter,
  InkTool.line,
  InkTool.rect,
  InkTool.oval,
  InkTool.lasso,
  InkTool.textHighlight,
  InkTool.underline,
  InkTool.textBox,
  InkTool.imageBox,
  InkTool.link,
  InkTool.pen,
];

IconData _toolIcon(InkTool tool) => switch (tool) {
  InkTool.select => Icons.near_me,
  InkTool.highlighter => Icons.border_color,
  InkTool.line => Icons.horizontal_rule,
  InkTool.rect => Icons.crop_square,
  InkTool.oval => Icons.circle_outlined,
  InkTool.lasso => Icons.gesture,
  InkTool.textHighlight => Icons.format_paint,
  InkTool.underline => Icons.format_underlined,
  InkTool.textBox => Icons.text_fields,
  InkTool.imageBox => Icons.image_outlined,
  InkTool.link => Icons.link,
  InkTool.pen => Icons.edit_outlined,
  InkTool.eraser => Icons.cleaning_services_outlined,
};

/// 色块菜单项。当前色打勾 —— 菜单是瞬时的，再打开时用户只想知道「现在用的哪个」。
List<PopupMenuItem<Color>> _swatchItems({
  required ReaderPalette palette,
  required List<Color> colors,
  required Color current,
}) => <PopupMenuItem<Color>>[
  for (final Color color in colors)
    PopupMenuItem<Color>(
      value: color,
      height: 38,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: palette.line, width: _kSelBorder),
            ),
          ),
          const SizedBox(width: 8),
          if (color == current)
            Icon(Icons.check, size: 14, color: palette.accent),
        ],
      ),
    ),
];

// ── 1 · ToolStrip ───────────────────────────────────────────────────────────

/// 左侧竖排工具栏。
///
/// 一物两态：既是「选哪个工具」的开关，也是「这一步能不能撤」的指示灯 ——
/// 宿主没有别的常驻界面能显示撤销栈深浅，所以放在最上面两个。
class ToolStrip extends StatelessWidget {
  const ToolStrip({
    super.key,
    required this.palette,
    required this.tool,
    required this.onTool,
    required this.eraserMode,
    required this.onEraserMode,
    required this.onUndo,
    required this.onRedo,
    required this.canUndo,
    required this.canRedo,
    required this.inkColor,
    required this.onInkColor,
    required this.highlightColor,
    required this.onHighlightColor,
    required this.fitModeLabel,
    required this.onDockNotes,
    required this.notesDocked,
    required this.onSettings,
    required this.onOpenFile,
    required this.onToggleDualBook,
    required this.dualBookOn,
    this.openFileAnchorKey,
    this.dualBookAnchorKey,
  });

  final ReaderPalette palette;

  /// 当前工具。
  final InkTool tool;

  final ValueChanged<InkTool> onTool;

  /// 橡皮擦当前的擦法。
  final EraserMode eraserMode;

  final ValueChanged<EraserMode> onEraserMode;

  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final bool canUndo;
  final bool canRedo;

  /// 当前墨色（手写 / 形状用）。
  final Color inkColor;

  final ValueChanged<Color> onInkColor;

  /// 当前荧光笔色。
  final Color highlightColor;

  final ValueChanged<Color> onHighlightColor;

  /// 缩放方式名，例如「适合宽度」。只显示，不在这里改。
  final String fitModeLabel;

  /// 开合笔记栏。
  final VoidCallback onDockNotes;

  /// 笔记栏当前是否已展开（决定按钮高亮）。
  final bool notesDocked;

  /// 「设置」入口，点了做什么由宿主决定。
  final VoidCallback onSettings;

  /// 打开文件（用户图里左下那个文件夹）。
  final VoidCallback onOpenFile;

  /// 双书模式开关（用户图里「双书模式开关」）。
  final VoidCallback onToggleDualBook;

  /// 双书模式当前是否开启（决定按钮高亮）。
  final bool dualBookOn;

  /// 「打开文件」按钮的 GlobalKey —— 宿主用它把这个菜单**贴着按钮弹出**。
  ///
  /// 早先宿主传的是写死的屏幕坐标，菜单会从屏幕中部（或别处）冒出来，
  /// 看起来不像「从这个按钮展开的」。
  final GlobalKey? openFileAnchorKey;

  /// 双书按钮的 GlobalKey —— 宿主用它把右格选书浮层**贴在这个按钮旁边**弹出。
  final GlobalKey? dualBookAnchorKey;

  @override
  Widget build(BuildContext context) {
    final List<Widget> items = <Widget>[
      _StripButton(
        key: const ValueKey<String>('undo'),
        palette: palette,
        icon: Icons.undo,
        message: '撤销  Ctrl+Z',
        onTap: onUndo,
        enabled: canUndo,
      ),
      _StripButton(
        key: const ValueKey<String>('redo'),
        palette: palette,
        icon: Icons.redo,
        message: '重做  Ctrl+Y',
        onTap: onRedo,
        enabled: canRedo,
      ),
      _StripDivider(palette: palette),
      for (final InkTool t in _stripToolOrder) _stripTool(t),
      _eraserEntry(),
      // 墨色与缩放名是「笔的属性」，跟工具同一组收在分隔线上面：分隔线以下
      // 只留外壳开关（笔记栏 / 设置），两种语义不要混。
      _inkColorEntry(),
      _fitLabel(),
      _StripDivider(palette: palette),
      _StripButton(
        key: const ValueKey<String>('dock-notes'),
        palette: palette,
        icon: Icons.sticky_note_2_outlined,
        message: notesDocked ? '收起笔记栏' : '展开笔记栏',
        onTap: onDockNotes,
        active: notesDocked,
      ),
      _StripButton(
        key: openFileAnchorKey ?? const ValueKey<String>('open-file'),
        palette: palette,
        icon: Icons.folder_open_outlined,
        message: '打开文件',
        onTap: onOpenFile,
      ),
      // 双书模式：开/关两个阅读器并排。
      //
      // 图标先用 columns 占位 —— 用户说过「做一个 icon 先占位，后面再设计样式」。
      _StripButton(
        key: dualBookAnchorKey ?? const ValueKey<String>('dual-book'),
        palette: palette,
        icon: dualBookOn ? Icons.view_column : Icons.view_column_outlined,
        message: dualBookOn ? '关闭双书模式' : '双书模式',
        onTap: onToggleDualBook,
        active: dualBookOn,
      ),
      _StripButton(
        key: const ValueKey<String>('settings'),
        palette: palette,
        icon: Icons.settings_outlined,
        message: '设置',
        onTap: onSettings,
      ),
    ];

    return SizedBox(
      width: 44,
      // 宽高都固定的竖条不该自己决定高度，滚动交给内部的 SingleChildScrollView：
      // 窗口再矮也不会溢出，缩到 400 高时用户仍然能滚到最下面的设置。
      height: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(right: BorderSide(color: palette.line)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: items),
        ),
      ),
    );
  }

  Widget _stripTool(InkTool t) {
    return _StripButton(
      key: ValueKey<String>('tool-${t.name}'),
      palette: palette,
      icon: _toolIcon(t),
      message: '${t.label}  ${t.shortcut}',
      active: tool == t,
      onTap: () => onTool(t),
      // 荧光笔的颜色挂在它自己的角上：用户点「荧光笔」时想看的就是笔色，
      // 让他再跑到别处找一个全局色板是多余的一步。
      corner: t == InkTool.highlighter ? _highlightCorner() : null,
    );
  }

  Widget _highlightCorner() {
    return PopupMenuButton<Color>(
      key: const ValueKey<String>('highlight-color'),
      tooltip: '荧光笔颜色',
      padding: EdgeInsets.zero,
      onSelected: onHighlightColor,
      itemBuilder: (BuildContext context) => _swatchItems(
        palette: palette,
        colors: highlightColorPresets,
        current: highlightColor,
      ),
      child: SizedBox(
        width: 14,
        height: 14,
        child: Center(
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: highlightColor,
              shape: BoxShape.circle,
              border: Border.all(color: palette.muted.withValues(alpha: 0.5)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _eraserEntry() {
    return _EraserButton(
      key: const ValueKey<String>('tool-eraser'),
      palette: palette,
      mode: eraserMode,
      active: tool == InkTool.eraser,
      // 再点一次是「取消橡皮擦」。这里退回指针工具而不是退回上一个工具：上一个
      // 是什么只有宿主知道，部件不替它记，否则两边记忆会走岔。
      onTap: () =>
          onTool(tool == InkTool.eraser ? InkTool.select : InkTool.eraser),
      onMode: onEraserMode,
    );
  }

  Widget _inkColorEntry() {
    return PopupMenuButton<Color>(
      key: const ValueKey<String>('ink-color'),
      tooltip: '墨色',
      padding: EdgeInsets.zero,
      onSelected: onInkColor,
      itemBuilder: (BuildContext context) => _swatchItems(
        palette: palette,
        colors: inkColorPresets,
        current: inkColor,
      ),
      // 外圈是当前色、里面一颗实心点：只画一个实心块看不出「这里还能点」。
      child: SizedBox(
        width: _kBtnSize,
        height: _kBtnSize,
        child: Center(
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: inkColor, width: 2),
            ),
            child: Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: inkColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fitLabel() {
    return Tooltip(
      message: '当前缩放：$fitModeLabel',
      child: Container(
        width: 44,
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        alignment: Alignment.center,
        child: Text(
          fitModeLabel,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 9, height: 1.15, color: palette.muted),
        ),
      ),
    );
  }
}

/// 工具列里一个方块按钮。长按出浮层（桌面鼠标上则是悬停出）。
class _StripButton extends StatelessWidget {
  const _StripButton({
    super.key,
    required this.palette,
    required this.icon,
    required this.message,
    this.onTap,
    this.active = false,
    this.enabled = true,
    this.corner,
  });

  final ReaderPalette palette;
  final IconData icon;
  final String message;
  final VoidCallback? onTap;
  final bool active;
  final bool enabled;

  /// 右下角的小挂件（颜色点 / 菜单入口）。
  final Widget? corner;

  @override
  Widget build(BuildContext context) {
    final Color color = !enabled
        ? palette.muted.withValues(alpha: 0.4)
        : (active ? palette.accent : palette.muted);
    final Widget box = Container(
      width: _kBtnSize,
      height: _kBtnSize,
      decoration: active
          ? BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(6),
            )
          : null,
      child: Icon(icon, size: 18, color: color),
    );
    final Widget surface = InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(6),
      hoverColor: palette.accentSoft,
      child: corner == null
          ? box
          : Stack(
              children: <Widget>[
                box,
                Positioned(right: 0, bottom: 0, child: corner!),
              ],
            ),
    );

    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 420),
      triggerMode: TooltipTriggerMode.longPress,
      child: SizedBox(
        width: 44,
        height: _kItemPitch,
        child: Center(
          child: SizedBox(width: _kBtnSize, height: _kBtnSize, child: surface),
        ),
      ),
    );
  }
}

/// 橡皮擦按钮：点图标开合，点右下角小三角 / 长按弹出三种擦法。
///
/// 为什么擦法要藏在二级菜单里：三种擦法的区别是语义（擦一条 / 擦一块 / 连底层
/// 一起擦），不是三个并列工具。平铺三个按钮会让人以为它们是三支不同的笔。
class _EraserButton extends StatefulWidget {
  const _EraserButton({
    super.key,
    required this.palette,
    required this.mode,
    required this.active,
    required this.onTap,
    required this.onMode,
  });

  final ReaderPalette palette;
  final EraserMode mode;
  final bool active;
  final VoidCallback onTap;
  final ValueChanged<EraserMode> onMode;

  @override
  State<_EraserButton> createState() => _EraserButtonState();
}

class _EraserButtonState extends State<_EraserButton> {
  /// 长按要能弹出同一个菜单，只能借 PopupMenuButton 自己的 state。
  final GlobalKey<PopupMenuButtonState<EraserMode>> _menuKey =
      GlobalKey<PopupMenuButtonState<EraserMode>>();

  @override
  Widget build(BuildContext context) {
    final ReaderPalette palette = widget.palette;
    final Color color = widget.active ? palette.accent : palette.muted;

    return Tooltip(
      message: '${InkTool.eraser.label}  ${InkTool.eraser.shortcut}',
      waitDuration: const Duration(milliseconds: 420),
      // manual：长按留给下面的 InkWell 弹菜单，浮层只在鼠标悬停时出。
      triggerMode: TooltipTriggerMode.manual,
      child: SizedBox(
        width: 44,
        height: _kItemPitch,
        child: Center(
          child: SizedBox(
            width: _kBtnSize,
            height: _kBtnSize,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: InkWell(
                    onTap: widget.onTap,
                    onLongPress: () => _menuKey.currentState?.showButtonMenu(),
                    borderRadius: BorderRadius.circular(6),
                    hoverColor: palette.accentSoft,
                    child: Container(
                      decoration: widget.active
                          ? BoxDecoration(
                              color: palette.accentSoft,
                              borderRadius: BorderRadius.circular(6),
                            )
                          : null,
                      child: Icon(
                        _toolIcon(InkTool.eraser),
                        size: 18,
                        color: color,
                      ),
                    ),
                  ),
                ),
                // 当前擦法用三个小点表示档位：一行副标题在 44 宽里放不下。
                Positioned(
                  left: 2,
                  bottom: 2,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (final EraserMode m in EraserMode.values)
                        Container(
                          width: 3,
                          height: 3,
                          margin: const EdgeInsets.only(right: 2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: m == widget.mode
                                ? palette.accent
                                : palette.line,
                          ),
                        ),
                    ],
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: PopupMenuButton<EraserMode>(
                    key: _menuKey,
                    tooltip: '擦除方式',
                    padding: EdgeInsets.zero,
                    onSelected: widget.onMode,
                    itemBuilder: (BuildContext context) =>
                        <PopupMenuItem<EraserMode>>[
                          for (final EraserMode m in EraserMode.values)
                            PopupMenuItem<EraserMode>(
                              value: m,
                              height: 46,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  SizedBox(
                                    width: 18,
                                    child: m == widget.mode
                                        ? Icon(
                                            Icons.check,
                                            size: 13,
                                            color: palette.accent,
                                          )
                                        : null,
                                  ),
                                  // 说明文字定宽：菜单默认只有 256 宽，不限宽的话三档
                                  // 里最长的那句会把 Row 撑破（RenderFlex overflow）。
                                  SizedBox(
                                    width: 190,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          m.label,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: palette.ink,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          m.description,
                                          style: TextStyle(
                                            fontSize: 10,
                                            height: 1.2,
                                            color: palette.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: Center(
                        child: Icon(
                          Icons.arrow_drop_down,
                          size: 12,
                          color: color,
                        ),
                      ),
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

/// 工具列里的分隔线。
class _StripDivider extends StatelessWidget {
  const _StripDivider({required this.palette});

  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(width: 22, height: 1, color: palette.line),
    );
  }
}

// ── 2 · NotesPanel ──────────────────────────────────────────────────────────

/// 笔记栏的停靠位。[hidden] = 完全收起（不占布局空间）。
enum NotesDock { left, right, top, bottom, hidden }

/// 可停靠笔记栏。
///
/// 只做壳：标题行、停靠切换、滚动容器、空态。列表本身由宿主塞进 [child] ——
/// 排序 / 分组 / 跳转是业务，壳不该知道。
class NotesPanel extends StatelessWidget {
  const NotesPanel({
    super.key,
    required this.palette,
    required this.dock,
    this.width = 300,
    required this.header,
    this.empty = false,
    required this.onClose,
    required this.onDockChanged,
    required this.onSearch,
    required this.child,
    this.actions = const <Widget>[],
  });

  final ReaderPalette palette;

  final NotesDock dock;

  /// 停靠在左右两侧时的宽度（上下停靠固定 160 高，不吃宽度）。
  final double width;

  /// 标题，条数由宿主自己拼进来（例如「笔记 · 12」）。
  final String header;

  /// 宿主一条笔记都没有时置 true，壳自己画空态。
  /// 之所以要显式告诉：child 是不透明的 Widget，壳没法看出里面是不是空的。
  final bool empty;

  final VoidCallback onClose;

  final ValueChanged<NotesDock> onDockChanged;

  /// 「只查笔记」入口。
  final VoidCallback onSearch;

  final Widget child;

  /// 宿主自己的动作按钮（展开/收起、缩进…），画在标题数字后面。
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    if (dock == NotesDock.hidden) return const SizedBox.shrink();

    // **笔记栏用自己那一套字体**（[NFonts.notes]）。
    //
    // 不跟阅读正文共用同一个：笔记是「我写的东西」，书里印的是「作者写的」，
    // 两者在视觉上要能区分（用户明确要的第三套接口）。
    // 用 DefaultTextStyle 一次覆盖整棵子树 —— 面板里几十个 Text 不必逐个改。
    final Widget themed = DefaultTextStyle.merge(
      style: TextStyle(
        fontFamily: NFonts.notes,
        fontFamilyFallback: NFonts.notesFallback,
        fontWeight: NFonts.notesWeight,
      ),
      child: _body(context),
    );
    return themed;
  }

  Widget _body(BuildContext context) {
    final bool side = dock == NotesDock.left || dock == NotesDock.right;
    // 边框只画在朝阅读区那一侧：贴边那侧也画的话，会和外框重成两像素。
    final BorderSide side1 = BorderSide(color: palette.line);
    final BoxBorder border = switch (dock) {
      NotesDock.left => Border(right: side1),
      NotesDock.right => Border(left: side1),
      NotesDock.top => Border(bottom: side1),
      NotesDock.bottom => Border(top: side1),
      // 上面的 hidden 已经提前 return，这里只为 switch 穷尽。
      NotesDock.hidden => Border(top: side1),
    };

    return SizedBox(
      width: side ? width : double.infinity,
      height: side ? double.infinity : 160,
      child: DecoratedBox(
        decoration: BoxDecoration(color: palette.panel, border: border),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _header(),
            Expanded(
              child: empty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '这一册的笔记还是空的',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.muted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '用左边工具在书上划一下就有了',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    )
                  // **细滚动条、无导轨、无底色**（用户要求）：只留一条 thumb。
                  : ScrollbarTheme(
                      data: ScrollbarThemeData(
                        // 8px：够粗才拖得动；crossAxisMargin 0 ⟹ 与右边缘色条无缝。
                        thickness: WidgetStateProperty.all(8),
                        radius: const Radius.circular(4),
                        crossAxisMargin: 0,
                        mainAxisMargin: 2,
                        thumbColor: WidgetStateProperty.all(
                          palette.muted.withValues(alpha: 0.35),
                        ),
                        trackVisibility: WidgetStateProperty.all(false),
                        trackBorderColor: WidgetStateProperty.all(
                          Colors.transparent,
                        ),
                      ),
                      // **primary: true** ⟹ 这个滚动视图挂到 PrimaryScrollController 上，
                      // Scrollbar 才拿得到 controller、thumb 才能拖（之前没有 controller，
                      // 只能显示不能拖）。
                      child: Scrollbar(
                        thumbVisibility: true,
                        interactive: true,
                        child: SingleChildScrollView(
                          primary: true,
                          padding: const EdgeInsets.all(8),
                          child: child,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      height: 34,
      padding: const EdgeInsets.only(left: 10, right: 2),
      decoration: BoxDecoration(
        color: palette.panel2,
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              header,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.ink,
              ),
            ),
          ),
          ...actions,
          _IconAction(
            key: const ValueKey<String>('notes-search'),
            palette: palette,
            icon: Icons.search,
            message: '只查笔记',
            onTap: onSearch,
          ),
          PopupMenuButton<NotesDock>(
            key: const ValueKey<String>('notes-dock'),
            tooltip: '停靠位置',
            padding: EdgeInsets.zero,
            onSelected: onDockChanged,
            itemBuilder: (BuildContext context) => <PopupMenuItem<NotesDock>>[
              for (final NotesDock d in <NotesDock>[
                NotesDock.left,
                NotesDock.right,
                NotesDock.top,
                NotesDock.bottom,
              ])
                PopupMenuItem<NotesDock>(
                  value: d,
                  height: 36,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 18,
                        child: d == dock
                            ? Icon(Icons.check, size: 13, color: palette.accent)
                            : null,
                      ),
                      Text(
                        _dockLabel(d),
                        style: TextStyle(fontSize: 12, color: palette.ink),
                      ),
                    ],
                  ),
                ),
            ],
            child: SizedBox(
              width: 24,
              height: 24,
              child: Center(
                child: Icon(Icons.open_with, size: 14, color: palette.muted),
              ),
            ),
          ),
          _IconAction(
            key: const ValueKey<String>('notes-close'),
            palette: palette,
            icon: Icons.close,
            message: '关闭笔记栏',
            onTap: onClose,
          ),
        ],
      ),
    );
  }

  static String _dockLabel(NotesDock d) => switch (d) {
    NotesDock.left => '停靠左侧',
    NotesDock.right => '停靠右侧',
    NotesDock.top => '停靠上方',
    NotesDock.bottom => '停靠下方',
    NotesDock.hidden => '收起',
  };
}

/// 标题行里的 24×24 小图标按钮（Material 的 IconButton 最小 48，塞不进 34 高的头）。
class _IconAction extends StatelessWidget {
  const _IconAction({
    super.key,
    required this.palette,
    required this.icon,
    required this.message,
    required this.onTap,
  });

  final ReaderPalette palette;
  final IconData icon;
  final String message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 420),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        hoverColor: palette.accentSoft,
        child: SizedBox(
          width: 24,
          height: 24,
          child: Icon(icon, size: 14, color: palette.muted),
        ),
      ),
    );
  }
}

// ── 3 · BookTabBar ──────────────────────────────────────────────────────────

/// 顶部标签栏里的一条书。
class BookTab {
  const BookTab({
    required this.id,
    required this.title,
    required this.kind,
    this.progress,
  });

  /// 宿主侧的稳定 id（打开顺序 / 路径哈希都行，只要唯一）。
  final String id;

  /// 书名，过长在标签里省略。
  final String title;

  /// 'EPUB' 或 'PDF'。
  final String kind;

  /// 阅读进度 0..1；null = 连续滚动视图，没有可算的页进度。
  final double? progress;
}

/// 顶部标签栏。
class BookTabBar extends StatelessWidget {
  const BookTabBar({
    super.key,
    required this.palette,
    required this.tabs,
    required this.activeId,
    required this.onSelect,
    required this.onClose,
    required this.onNewTab,
    required this.trailing,
  });

  final ReaderPalette palette;
  final List<BookTab> tabs;
  final String activeId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback onNewTab;

  /// 最右侧的附加区（页码、设置等由宿主决定）。
  final Widget trailing;

  /// 标签宽按书名长度估，夹在 120..220：太窄书名没意义，太宽一行放不下两本。
  double _tabWidth(BookTab tab) {
    final double guess = 78 + tab.title.length * 13;
    return guess.clamp(120.0, 220.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.panel2,
          border: Border(bottom: BorderSide(color: palette.line)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final BookTab tab in tabs) _tab(tab),
                    _newTabButton(),
                  ],
                ),
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }

  Widget _tab(BookTab tab) {
    final bool active = tab.id == activeId;
    final double w = _tabWidth(tab);
    return SizedBox(
      width: w,
      height: 38,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: InkWell(
              onTap: () => onSelect(tab.id),
              hoverColor: palette.accentSoft,
              child: Container(
                color: active ? palette.panel : Colors.transparent,
                padding: const EdgeInsets.only(left: 10, right: 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: active ? palette.ink : palette.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tab.kind,
                      style: TextStyle(
                        fontSize: 8.5,
                        letterSpacing: 0.5,
                        color: palette.muted,
                      ),
                    ),
                    // 只有激活标签给 ×：非激活标签上的叉既容易误点，又让每本书
                    // 看起来都悬着「要被关掉」。留一个手动关当前这本就够了。
                    if (active)
                      _TabCloseButton(
                        key: ValueKey<String>('tab-close-${tab.id}'),
                        palette: palette,
                        onTap: () => onClose(tab.id),
                      )
                    else
                      const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
          if (active)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(height: 2, color: palette.accent),
            ),
          if (tab.progress != null)
            Positioned(
              bottom: 0,
              left: 0,
              // 进度线只走标签自己的宽度，所以直接按比例算宽度而不是画在 Expanded 里。
              child: SizedBox(
                width: w * tab.progress!.clamp(0.0, 1.0).toDouble(),
                height: 1.5,
                child: ColoredBox(color: palette.accent),
              ),
            ),
        ],
      ),
    );
  }

  Widget _newTabButton() {
    return Tooltip(
      message: '打开另一本书',
      waitDuration: const Duration(milliseconds: 420),
      child: InkWell(
        key: const ValueKey<String>('tab-new'),
        onTap: onNewTab,
        hoverColor: palette.accentSoft,
        child: SizedBox(
          width: 34,
          height: 38,
          child: Center(child: Icon(Icons.add, size: 15, color: palette.muted)),
        ),
      ),
    );
  }
}

/// 标签上的关闭叉。单独一个小件，只为了悬停时变琥珀 ——
/// InkWell 的 hoverColor 只染底色，染不到图标。
class _TabCloseButton extends StatefulWidget {
  const _TabCloseButton({
    super.key,
    required this.palette,
    required this.onTap,
  });

  final ReaderPalette palette;
  final VoidCallback onTap;

  @override
  State<_TabCloseButton> createState() => _TabCloseButtonState();
}

class _TabCloseButtonState extends State<_TabCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(3),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            Icons.close,
            size: 12,
            color: _hover ? widget.palette.accent : widget.palette.muted,
          ),
        ),
      ),
    );
  }
}

// ── 4 · PageRail ────────────────────────────────────────────────────────────

/// 右缘页码轴。
///
/// 徽标是**贴着轨道走**的，不是钉在底部的页码条 —— 底栏只能告诉你「第几页」，
/// 而一个随进度上下移动的徽标同时告诉你「读到全书的哪个位置」。这是
/// BookxNote 那条竖轴的用处，也是它比底部状态栏更好的地方。
///
/// 已被 [PageScrollRail] 取代，新代码不要再用。
class PageRail extends StatelessWidget {
  const PageRail({
    super.key,
    required this.palette,
    required this.page,
    required this.total,
    required this.onJump,
    this.width = 34,
  });

  final ReaderPalette palette;

  /// 当前页，1 起；null = 未知（还在加载，或这册没有页码）。
  final int? page;

  /// 总页数；null = 未知（连续滚动视图没有页的概念）。
  final int? total;

  /// 用户点了某个比例位置，传目标页（1 起）。
  final ValueChanged<int> onJump;

  final double width;

  @override
  Widget build(BuildContext context) {
    final int? current = page;
    final int? totalPages = total;
    // 页码未知时不画徽标也不响应点击：拿不到 total 就没法把一次点击换成页号，
    // 与其猜一个，不如什么都不做。
    final bool known = current != null && totalPages != null && totalPages > 1;

    return SizedBox(
      width: width,
      height: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(right: BorderSide(color: palette.line)),
        ),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // 上下各留 14：徽标半高 9 再加一点余量，首末页的徽标才不会被切掉。
            const double pad = 14;
            final double trackHeight = (constraints.maxHeight - pad * 2)
                .clamp(0.0, 1e6)
                .toDouble();
            final double ratio = known ? (current - 1) / (totalPages - 1) : 0;

            return Stack(
              children: <Widget>[
                Positioned(
                  left: (width - 3) / 2,
                  top: pad,
                  bottom: pad,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: palette.line,
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                ),
                if (known)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: pad + trackHeight * ratio - 9,
                    child: Center(
                      child: Container(
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Center(
                          child: Text(
                            '$current',
                            style: const TextStyle(
                              fontSize: 10.5,
                              height: 1.1,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // 点击区盖满整条放在最上层：徽标自己不该吃点击，用户点到的永远是
                // 「这条轴上的某个比例位置」。
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (TapDownDetails details) {
                      if (!known || trackHeight <= 0) return;
                      final double ratioAt =
                          ((details.localPosition.dy - pad) / trackHeight)
                              .clamp(0.0, 1.0)
                              .toDouble();
                      final int target = (1 + ratioAt * (totalPages - 1))
                          .round()
                          .clamp(1, totalPages);
                      onJump(target);
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
// ── 5b · HorizontalScrollRail（横向连续的底部横条）───────────────────────

/// 页码标签的显示时机（用户 2026-11-16 设置项）。两条滚动条共用。
enum RailLabelMode {
  always('一直显示'),
  onHover('鼠标靠近时显示');

  const RailLabelMode(this.label);
  final String label;

  static RailLabelMode byName(String? n) => RailLabelMode.values.firstWhere(
    (RailLabelMode m) => m.name == n,
    orElse: () => RailLabelMode.onHover,
  );
}

// 竖条与横条**共用**的尺寸常量（横条照抄竖条的视觉与手感）。

/// 轨道右边留给真滚动条的通道宽。
const double _kRailChannel = 6;

/// 滚动条可点击的宽度。
const double kRailTapWidth = 16;

/// 轨道宽（细到只当一条分界线用）。
const double _kRailTrackWidth = 3;

/// 滑块常态宽 / hover 宽。
const double _kRailThumbWidth = 5;
const double _kRailThumbWidthHover = 6;

/// 滑块没拿到可视比例时的固定长度。
const double _kRailThumbFixed = 44;
const double _kRailThumbMin = 18;

/// 轨道两端留白。
const double _kRailPad = 14;

/// 页码标签的高与字号。
const double _kRailLabelHeight = 24;
const double _kRailLabelFont = 11.5;

/// Esc 的 keyId（跳页框里用来取消）。
const int _kEscapeKeyId = 0x0010000001b;

/// 横条总高：**上面一行放页码牌，下面一条细轨道**。
///
/// 与竖条的关系（用户 2026-11-16 反复强调「直接抄」）：
/// 竖条是「44px 宽的列里，轨道占右缘 6px、标签占左边其余部分」；
/// 横条就是把它转 90°：「26px 高的带里，轨道占底边 6px、标签占上面其余部分」。
/// 两者都是**浮在纸上的覆盖层**，不占正文空间（见 `_hbarUnder`）。
const double kRailHBarHeight = 26;

/// 横条里"轨道那一条"的高度（对应竖条的 [_kRailChannel] = 6）。
const double _kHBarTrackBand = 6;

/// 横条页码牌的**最小宽度**（不是固定宽度）。
///
/// 用户 2026-11-16：竖条的标签是**随位数变宽**的，横条也必须一样
/// （"这个东西本身就该统一的"）。所以宽度回到内容自适应，
/// 这里只给一个下限，避免"1"这种一位数把牌子缩成一个小点。
///
/// 同轴问题用另一条路解决：标签用 `FractionalTranslation` 按**自身宽度**
/// 平移一半 —— 宽度是多少都能精确居中，不需要预先知道它多宽。
const double _kHBarLabelMinWidth = 22;

/// 横向连续档的**底部横向滚动条**。
///
/// 用户 2026-11-16：**照竖条做，别自己发挥**。所以这里不是"另设计一个滚动条"，
/// 而是把 [PageScrollRail] 的同一套视觉与交互原样转置 90°：
///
/// | 竖条（旧版） | 横条（本类） |
/// |---|---|
/// | 44px 宽的列 = 隐形悬停区 | 26px 高的带 = 隐形悬停区 |
/// | 轨道占右缘 6px（3px 可见） | 轨道占底边 6px（3px 可见） |
/// | 5px 圆角滑块 | 同（同一批 `_kRail*` 常量） |
/// | 标签在轨道**左边**、与滑块中线对齐 | 标签在轨道**上方**、与滑块中线对齐 |
/// | 点/拖轨道按比例翻页 | 同 |
/// | **拖标签**翻页（累计位移 + 同页去重） | 同 |
/// | **点标签**弹跳页框 | 同 |
class HorizontalScrollRail extends StatefulWidget {
  const HorizontalScrollRail({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.onJumpPage,
    required this.track,
    required this.thumb,
    required this.accent,
    required this.labelBg,
    required this.labelFg,
    this.onJumpDialog,
    this.labelMode = RailLabelMode.onHover,
    this.height = kRailHBarHeight,
  });

  final int? currentPage;
  final int? totalPages;
  final ValueChanged<int> onJumpPage;

  final Color track;
  final Color thumb;
  final Color accent;
  final Color labelBg;
  final Color labelFg;
  final VoidCallback? onJumpDialog;
  final RailLabelMode labelMode;
  final double height;

  @override
  State<HorizontalScrollRail> createState() => _HorizontalScrollRailState();
}

class _HorizontalScrollRailState extends State<HorizontalScrollRail> {
  bool _hovering = false;

  /// **拖动进行中**（用户 2026-11-20：「拖拽事件未结束不该自动取消」）。
  ///
  /// 为什么需要：`onExit` 会 `setState(() => _hovering = false)` ⟹ 页码牌
  /// 从树上摘掉 ⟹ 它的 `GestureDetector` 被 dispose ⟹ 手势中断。
  /// 指针一离开那条带（拖快一点就离开）拖动就断，表现是「离开范围就取消」。
  /// 横竖两条滚动条都有这个 bug，判据统一放在这里。
  bool _dragging = false;

  bool get _known {
    final int? t = widget.totalPages;
    final int? c = widget.currentPage;
    return c != null && t != null && t > 1;
  }

  int get _total => widget.totalPages ?? 1;
  int get _cur => (widget.currentPage ?? 1).clamp(1, _total);

  int? _lastLabelJump;
  int? _labelDragStartPage;
  double _labelDragAccum = 0;

  int _pageAt(double dx, double trackW) {
    if (_total <= 1 || trackW <= 0) return 1;
    final double t = (dx / trackW).clamp(0.0, 1.0);
    return (1 + (t * (_total - 1)).round()).clamp(1, _total);
  }

  /// [dx] 是**相对整条带左缘**的坐标（`GestureDetector` 覆盖 `left:0,right:0`）。
  ///
  /// 轨道从 `_kRailPad` 开始、宽 `trackW`，所以先减 pad 再按 trackW 归一。
  /// **只减一次** —— 早先调用处传 `d.localPosition.dx`、这里又减一次，
  /// 于是拖动位置整体左移 14px，滑块永远追不上指针（用户 2026-11-18：
  /// 「我没法拖动页码标签走」）。
  void _jumpAt(double dx, double trackW) {
    if (!_known || trackW <= 0) return;
    widget.onJumpPage(_pageAt(dx - _kRailPad, trackW));
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints cons) {
          final double w = cons.maxWidth.isFinite ? cons.maxWidth : 0;
          final double trackW = w > _kRailPad * 2 ? w - _kRailPad * 2 : 0;
          final bool known = _known;
          final double ratio = known ? (_cur - 1) / (_total - 1) : 0.0;
          // 滑块长度：与竖条同一条规则（没给可视比例就定长 44）。
          final double thumbW = math.min(_kRailThumbFixed, trackW);
          final double thumbLeft =
              _kRailPad + (trackW - thumbW) * ratio.clamp(0.0, 1.0);
          final Color thumbColor = _hovering
              ? (Color.lerp(widget.thumb, widget.accent, 0.4) ?? widget.thumb)
              : widget.thumb;
          // 轨道贴**底边**那条 6px 带的中线（对应竖条的右缘 6px 通道）。
          final double bandTop = widget.height - _kHBarTrackBand;
          final double trackTop =
              bandTop + (_kHBarTrackBand - _kRailTrackWidth) / 2;
          final double thumbTop =
              bandTop + (_kHBarTrackBand - _kRailThumbWidth) / 2;
          final bool showLabel =
              known &&
              (widget.labelMode == RailLabelMode.always ||
                  _hovering ||
                  _dragging);

          // **整条带 = 隐形悬停区**（与竖条那 44px 宽的列同构）：
          // 指针落在标签上时仍在带内 ⟹ 标签不会因为"离开轨道"而闪没。
          return MouseRegion(
            onEnter: (_) => setState(() => _hovering = true),
            // **拖动期间不响应 onExit**（否则重建会中断手势）。
            onExit: (_) {
              if (_dragging) return;
              setState(() => _hovering = false);
            },
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // **命中区 = 整条**（用户 2026-11-20：「超出判定区会自动取消
                // 拖拽动作」）。
                //
                // 早先只有底部 6px 带可拖，指针稍一偏就离开命中区 ⟹ 手势中断。
                // 现在整条都能点/拖；页码牌是**后画的子项**，指针落在它上面时
                // 由它自己的识别器赢下竞技场（Flutter 里更深的子项优先），
                // 所以「拖标签翻页」与「拖轨道跳页」互不干扰。
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (TapUpDetails d) =>
                        _jumpAt(d.localPosition.dx, trackW),
                    onHorizontalDragStart: (_) => _dragging = true,
                    onHorizontalDragUpdate: (DragUpdateDetails d) =>
                        _jumpAt(d.localPosition.dx, trackW),
                    onHorizontalDragEnd: (_) => _dragging = false,
                    onHorizontalDragCancel: () => _dragging = false,
                  ),
                ),
                // 轨道：3px，与竖条同宽同色同圆角
                Positioned(
                  left: _kRailPad,
                  width: trackW,
                  top: trackTop,
                  height: _kRailTrackWidth,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        color: widget.track,
                        borderRadius: BorderRadius.circular(
                          _kRailTrackWidth / 2,
                        ),
                      ),
                    ),
                  ),
                ),
                if (known)
                  Positioned(
                    left: thumbLeft,
                    top: thumbTop,
                    width: thumbW,
                    height: _kRailThumbWidth,
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: thumbColor,
                          borderRadius: BorderRadius.circular(
                            _kRailThumbWidth / 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                // 页码牌：与竖条同款（半透明、圆角 6、内边距 6/3、FittedBox），
                // 挂在轨道**上方**、与滑块中线对齐 —— 对应竖条"挂在轨道左边"。
                if (showLabel)
                  Positioned(
                    // 先按"滑块中心"定位，再用 FractionalTranslation 按**自身宽度**
                    // 左移一半 ⟹ 无论标签多宽都严格同轴（用户 2026-11-16）。
                    // **不 clamp**：标签用 `FractionalTranslation(-0.5)` 按自身
                    // 宽度左移一半，`left` 就是它的**中心**。夹到 `[0, w]` 会让
                    // 标签在两端卡住不动，而滑块还在走 ⟹ 指针离开标签 ⟹ 手势
                    // 中断 ⟹「拖拽时灵时不灵」（用户 2026-11-18）。
                    //
                    // 两端溢出交给 `Stack` 的 `clipBehavior: Clip.none` 处理。
                    left: thumbLeft + thumbW / 2,
                    top: 0,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onJumpDialog?.call(),
                        onHorizontalDragStart: (_) {
                          _dragging = true;
                          _labelDragStartPage = widget.currentPage;
                          _labelDragAccum = 0;
                        },
                        onHorizontalDragUpdate: (DragUpdateDetails d) {
                          final int? start = _labelDragStartPage;
                          if (start == null || _total <= 1 || trackW <= 0) {
                            return;
                          }
                          _labelDragAccum += d.delta.dx;
                          final int next =
                              (start +
                                      (_labelDragAccum / trackW * (_total - 1))
                                          .round())
                                  .clamp(1, _total);
                          // 探针：拖不动时看这一行有没有打（AGENTS §6：判断依据
                          // 必须在日志里，不靠推理）。
                          Log.instance.info(
                            'rail',
                            'HBAR-LABEL-DRAG start=$start acc=${_labelDragAccum.toStringAsFixed(1)} '
                                'trackW=${trackW.toStringAsFixed(1)} total=$_total next=$next '
                                'last=$_lastLabelJump',
                          );
                          if (next == _lastLabelJump) return;
                          _lastLabelJump = next;
                          widget.onJumpPage(next);
                        },
                        onHorizontalDragEnd: (_) {
                          _dragging = false;
                          _labelDragStartPage = null;
                          _labelDragAccum = 0;
                          _lastLabelJump = null;
                        },
                        onHorizontalDragCancel: () {
                          _dragging = false;
                          _labelDragStartPage = null;
                          _labelDragAccum = 0;
                          _lastLabelJump = null;
                        },
                        // **宽度随位数自适应**（与竖条一致），居中靠
                        // FractionalTranslation(-0.5) 按自身宽度平移。
                        child: FractionalTranslation(
                          translation: const Offset(-0.5, 0),
                          child: Container(
                            constraints: const BoxConstraints(
                              minWidth: _kHBarLabelMinWidth,
                            ),
                            height: _kRailLabelHeight - 6,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: widget.labelBg.withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '$_cur',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: _kRailLabelFont,
                                  fontWeight: FontWeight.w600,
                                  height: 1.15,
                                  letterSpacing: 0.2,
                                  color: widget.labelFg,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 右缘「细滚动条 + 常驻页码标签」，PDF 与 EPUB 共用。
///
/// 和旧 [PageRail] 的区别：这里画的是**真滚动条** —— 3px 轨道加 5px 圆角滑块，
/// 一起挤在最右侧的 6px 通道里，所以它既不像一栏竖着的工具栏，也不抢正文的视觉；
/// 滑块左边挂一个常驻（不是 hover 才冒出来）的半透明页码小标签，位置跟着滑块走。
/// 点标签弹跳页框，点或拖轨道按比例翻页。
///
/// 它既不认识 PDF 也不认识 EPUB：当前页、总页数、配色、滑块长度全由调用方传入
/// （EPUB 连续滚动传 [viewportFraction]，PDF 整幅翻页可以不给）。
class PageScrollRail extends StatefulWidget {
  const PageScrollRail({
    super.key,
    required this.width,
    required this.currentPage,
    required this.totalPages,
    required this.onJumpPage,
    required this.track,
    required this.thumb,
    required this.labelBg,
    required this.labelFg,
    required this.accent,
    this.viewportFraction,
    this.palette = const ReaderPalette(false),
    this.labelMode = RailLabelMode.onHover,
  });

  /// 整条 rail 的占位宽（调用方从正文里让出来的那一列）。
  ///
  /// 右侧固定 6px 给滚动条，剩下的宽度给页码标签，所以两位页码 22 够用，
  /// 三位页码建议 >= 30。
  final double width;

  /// 配色主题：跳页框要用它，否则弹出来是 Material 默认的白紫配色，
  /// 在棕黑主题里像另一个应用。轨道/滑块/标签仍走上面那几个显式色槽
  /// （它们要能被调用方单独调，例如深色下压暗一档）。
  final ReaderPalette palette;

  /// 当前页，1 起；null = 还不知道（书还没量完页数）。
  final int? currentPage;

  /// 总页数；null 或 <= 1 时只画轨道，不画滑块与标签。
  final int? totalPages;

  /// 用户确定了要跳的页（1 起，已 clamp 到 1..totalPages）。
  final ValueChanged<int> onJumpPage;

  /// 轨道色。
  final Color track;

  /// 滑块色；hover 时向 [accent] 靠拢并加宽 1px。
  final Color thumb;

  /// 页码标签底色（画的时候会乘 0.7 的透明度，所以传不透明的本色即可）。
  final Color labelBg;

  /// 页码标签文字色。
  final Color labelFg;

  /// 强调色：hover 时的滑块、跳页框的确认按钮。
  final Color accent;

  /// 可选的可视比例（一屏占全书的多少，0..1）；
  /// null = 按「一屏一页」折算成 `1 / 总页数`（见 [_PageScrollRailState._thumbLength]）。
  final double? viewportFraction;

  /// 页码标签何时显示（设置项，与横条共用 [RailLabelMode]）。
  ///
  /// **只影响"标签画不画"，不碰滑块/轨道/拖拽/跳页的任何逻辑** ——
  /// 用户 2026-11-16 要求竖条保持原样，所以这里只加一个判据。
  final RailLabelMode labelMode;

  @override
  State<PageScrollRail> createState() => _PageScrollRailState();
}

class _PageScrollRailState extends State<PageScrollRail> {
  bool _hovering = false;

  /// **拖动进行中**（用户 2026-11-20：「超出判定区会自动取消拖拽动作」，
  /// 横竖两条都有这个 bug）。
  ///
  /// `onExit` 会 `setState` ⟹ 页码牌重建/摘除 ⟹ 手势中断。
  /// 拖动期间一律不响应 onExit，并且强制显示页码牌。
  bool _dragging = false;

  /// 页数齐了才画滑块与标签：拿不到总页数就没法把一次点击换成页号。
  bool get _known {
    final int? total = widget.totalPages;
    final int? current = widget.currentPage;
    return current != null && total != null && total > 1;
  }

  int get _totalPages => widget.totalPages ?? 1;

  int get _currentPage => (widget.currentPage ?? 1).clamp(1, _totalPages);

  @override
  Widget build(BuildContext context) {
    final bool known = _known;
    return SizedBox(
      width: widget.width,
      height: double.infinity,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double railHeight = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 0;
          final double trackHeight = railHeight > _kRailPad * 2
              ? railHeight - _kRailPad * 2
              : 0;
          final double ratio = known
              ? (_currentPage - 1) / (_totalPages - 1)
              : 0.0;
          final double thumbLength = _thumbLength(trackHeight);
          final double thumbTop =
              _kRailPad + (trackHeight - thumbLength) * ratio;
          final double thumbWidth = _hovering
              ? _kRailThumbWidthHover
              : _kRailThumbWidth;
          final double thumbLeft =
              widget.width - _kRailChannel + (_kRailChannel - thumbWidth) / 2;
          final Color thumbColor = _hovering
              ? (Color.lerp(widget.thumb, widget.accent, 0.4) ?? widget.thumb)
              : widget.thumb;

          // 悬停判定铺满整盒（标签浮出后指针移过去不许闪没）。

          return MouseRegion(
            onEnter: (_) => setState(() => _hovering = true),

            // **拖动期间不响应 onExit**（否则重建会中断手势）。
            onExit: (_) {
              if (_dragging) return;
              setState(() => _hovering = false);
            },

            child: Stack(
              children: <Widget>[
                // **交互层只铺轨道那一列，不再铺满整条 rail。**
                //
                // 这条 rail 的宽度里有一大半是给页码标签的（[width] 是「从正文
                // 里让出来的那一列」），而轨道只占右边 [_kRailChannel]。早先交互层
                // 用 Positioned.fill 铺满整列，于是「离轨道老远点一下也会跳页」
                // —— 用户的原话是「滚动条离老远就能点到跳转了」，
                // 并且那一大片本来该是能点的空白 / 能交给舞台的区域。
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  // 不悬停时只有 6px 轨道可点（rail 悬浮在纸上，宽点击列会吞掉纸
                  // 右缘的划选）；悬停才扩到 16px —— 所见即可点。
                  width: _hovering ? kRailTapWidth : _kRailChannel,
                  child: _tapLayer(known, trackHeight),
                ),
                Positioned(
                  left:
                      widget.width -
                      _kRailChannel +
                      (_kRailChannel - _kRailTrackWidth) / 2,
                  top: _kRailPad,
                  child: IgnorePointer(
                    child: Container(
                      width: _kRailTrackWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: widget.track,
                        borderRadius: BorderRadius.circular(
                          _kRailTrackWidth / 2,
                        ),
                      ),
                    ),
                  ),
                ),
                if (known)
                  Positioned(
                    left: thumbLeft,
                    top: thumbTop,
                    child: IgnorePointer(
                      child: Container(
                        width: thumbWidth,
                        height: thumbLength,
                        decoration: BoxDecoration(
                          color: thumbColor,
                          borderRadius: BorderRadius.circular(thumbWidth / 2),
                        ),
                      ),
                    ),
                  ),
                // 标签在滚动条左边，画在最上层，并且自己吃点击（弹跳页框）。
                // 页码牌**只在悬停时浮出**（用户裁定 2026-11-02：右缘不许有

                // 恒定 44px 的视觉带；常驻牌是旧裁定，被本轮覆盖）。
                if (known &&
                    (widget.labelMode == RailLabelMode.always ||
                        _hovering ||
                        _dragging))
                  Positioned(
                    left: 0,
                    right: _kRailChannel + 1,
                    top: _labelTop(thumbTop + thumbLength / 2, railHeight),
                    height: _kRailLabelHeight,
                    child: _label(trackHeight),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 全高可点的那一层：点/拖按比例换页，hover 让滑块变深变宽。
  Widget _tapLayer(bool known, double trackHeight) {
    return MouseRegion(
      cursor: known ? SystemMouseCursors.click : MouseCursor.defer,
      // hover 状态由**整盒**那层 MouseRegion 统一管（见 build）：这里再设一次

      // 会在指针从轨道移向标签时把它闪没。这层只管光标形状。

      // **轨道本身按滚动条该有的方式工作（用户明确要求）：**
      //   · 点一下轨道 → 跳到那个位置对应的页；
      //   · 按住拖 → 跟着手指连续翻页。
      //
      // 上一版把两者对调了（点=弹窗、拖=跳页），于是「看起来像滚动条，
      // 用起来不像」。跳页框仍然在**页码标签**上弹（[_label] 的 onTap），
      // 那是用户认可的行为，没有改动。
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (TapUpDetails details) =>
            _jumpAt(details.localPosition.dy, trackHeight),
        onVerticalDragStart: (DragStartDetails details) {
          _dragging = true;
          _jumpAt(details.localPosition.dy, trackHeight);
        },
        onVerticalDragUpdate: (DragUpdateDetails details) =>
            _jumpAt(details.localPosition.dy, trackHeight),
        onVerticalDragEnd: (_) => _dragging = false,
        onVerticalDragCancel: () => _dragging = false,
      ),
    );
  }

  /// 上一次拖标签发出的页号（去重，避免同一页反复回调）。
  int? _lastLabelJump;

  /// 拖标签翻页的起点与累计位移。
  int? _labelDragStartPage;
  double _labelDragAccum = 0;

  /// 常驻页码标签：半透明小方块。**点 = 跳页框；拖 = 翻页。**
  ///
  /// 用户原话：「点击弹窗（正常就是这样）加上一个可拖拽，这个小标签就是滚动条
  /// 翻页」。标签本来就跟着滑块沿轨道跑（见 _labelTop），所以拖它翻页是自然的
  /// —— 它既是页码显示，也是拖动把手。
  Widget _label(double trackHeight) {
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_openJumpDialog()),
        onVerticalDragStart: (_) {
          _dragging = true;
          _labelDragStartPage = widget.currentPage;
          _labelDragAccum = 0;
        },
        onVerticalDragUpdate: (DragUpdateDetails details) {
          final int? startPage = _labelDragStartPage;
          final int? total = widget.totalPages;
          if (startPage == null || total == null || total <= 1) return;
          if (trackHeight <= 0) return;
          _labelDragAccum += details.delta.dy;
          final double ratio = _labelDragAccum / trackHeight;
          final int next = (startPage + (ratio * (total - 1)).round()).clamp(
            1,
            total,
          );
          if (next == _lastLabelJump) return;
          _lastLabelJump = next;
          widget.onJumpPage(next);
        },
        onVerticalDragEnd: (_) {
          _dragging = false;
          _labelDragStartPage = null;
          _labelDragAccum = 0;
          _lastLabelJump = null;
        },
        onVerticalDragCancel: () {
          _dragging = false;
          _labelDragStartPage = null;
          _labelDragAccum = 0;
          _lastLabelJump = null;
        },
        // 贴住滚动条右对齐：标签占的地方越靠右，越不会压到正文那一侧。
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: widget.labelBg.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(6),
            ),
            // rail 窄、页码到四位数时宁可把字缩一点，也不要让标签溢出这一列。
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '$_currentPage',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: _kRailLabelFont,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                  letterSpacing: 0.2,
                  color: widget.labelFg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 滑块长度：轨道长 × 可视比例，下限 [_kRailThumbMin]。
  ///
  /// 规则抄官方 `ScrollbarPainter._setThumbExtent`（flutter/lib/src/widgets/
  /// scrollbar.dart）：`thumbExtent = track × fractionVisible`，再夹到
  /// `[minLength, track]`；官方 `_kMinThumbExtent` 也是 18，与这里同值。
  ///
  /// **没给可视比例时按「一屏一页」折算**（`1 / 总页数`）—— 这正是官方
  /// `fractionVisible = viewport / content` 在按页翻页时的同一个量。
  /// 早先这里直接吃固定 44pt ⟹ 一本 2 页的书滑块也是 44pt，与「读了多少」无关
  /// （用户 2026-12-14：「滚动条不是根据页数自适应的」）。
  double _thumbLength(double trackHeight) {
    if (trackHeight <= 0) {
      return 0;
    }
    final double? fraction = widget.viewportFraction;
    final double visible = (fraction ?? (1.0 / math.max(1, _totalPages)))
        .clamp(0.0, 1.0)
        .toDouble();
    final double wanted = trackHeight * visible;
    final double floor = trackHeight < _kRailThumbMin
        ? trackHeight
        : _kRailThumbMin;
    final double capped = wanted > trackHeight ? trackHeight : wanted;
    return capped < floor ? floor : capped;
  }

  /// 标签的上边：和滑块中线对齐，首末页夹在 rail 里面不被切。
  double _labelTop(double thumbCenterY, double railHeight) {
    final double maxTop = railHeight > _kRailLabelHeight
        ? railHeight - _kRailLabelHeight
        : 0;
    final double wanted = thumbCenterY - _kRailLabelHeight / 2;
    if (wanted < 0) {
      return 0;
    }
    return wanted > maxTop ? maxTop : wanted;
  }

  /// 把轨道上的一点换成页号。拖动过程中每帧都会进来，只回调、不弹窗。
  void _jumpAt(double dy, double trackHeight) {
    if (!_known || trackHeight <= 0) {
      return;
    }
    final double ratio = ((dy - _kRailPad) / trackHeight)
        .clamp(0.0, 1.0)
        .toDouble();
    final int target = (1 + ratio * (_totalPages - 1)).round().clamp(
      1,
      _totalPages,
    );
    if (target == _currentPage) {
      return;
    }
    widget.onJumpPage(target);
  }

  /// 点标签后的跳页确认框；取消（含 Esc）返回 null，什么都不做。
  Future<void> _openJumpDialog() async {
    if (!_known) {
      return;
    }
    final int? target = await showDialog<int>(
      context: context,
      barrierColor: widget.palette.ink.withValues(alpha: 0.34),
      builder: (BuildContext context) => _JumpPageDialog(
        current: _currentPage,
        total: _totalPages,
        accent: widget.accent,
        palette: widget.palette,
      ),
    );
    if (!mounted || target == null) {
      return;
    }
    widget.onJumpPage(target.clamp(1, _totalPages));
  }
}

/// 跳页框：一个数字输入框 + 「共 N 页」 + 取消/跳转。
///
/// 输入框默认填当前页并全选，回车与「跳转」等价，Esc 关掉；越界输入先 clamp
/// 再交出去 —— 手滑多打两个 9 不该把书翻到不存在的地方。
class _JumpPageDialog extends StatefulWidget {
  const _JumpPageDialog({
    required this.current,
    required this.total,
    required this.accent,
    required this.palette,
  });

  final int current;
  final int total;
  final Color accent;

  /// 深浅两套主题的来源：弹窗里每一处颜色都从这里取，
  /// 不让 Material 的默认皮肤漏进来（默认是白底紫强调，跟外壳不是一家人）。
  final ReaderPalette palette;

  @override
  State<_JumpPageDialog> createState() => _JumpPageDialogState();
}

class _JumpPageDialogState extends State<_JumpPageDialog> {
  /// Esc 的按下与抬起都会进 onKeyEvent，回车也可能先于「跳转」按钮到达；
  /// 没有这个标记就会对同一次关闭 pop 两次，把底下那一层路由也弹掉。
  bool _settled = false;

  late final TextEditingController _controller = TextEditingController(
    text: '${widget.current}',
  );

  late final FocusNode _focusNode = FocusNode(
    onKeyEvent: (FocusNode node, event) {
      if (event.logicalKey.keyId == _kEscapeKeyId) {
        _close();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );

  @override
  void initState() {
    super.initState();
    // 打开就全选：用户直接打数字即可覆盖，不用先按退格。
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    if (_settled || !mounted) {
      return;
    }
    _settled = true;
    Navigator.of(context).pop();
  }

  void _submit() {
    if (_settled || !mounted) {
      return;
    }
    _settled = true;
    final int parsed = int.tryParse(_controller.text.trim()) ?? widget.current;
    Navigator.of(context).pop(parsed.clamp(1, widget.total));
  }

  @override
  Widget build(BuildContext context) {
    final ReaderPalette p = widget.palette;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: 272,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.line),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: p.dark ? 0.5 : 0.14),
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '跳到第几页',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '范围 1 – ${widget.total}',
              style: TextStyle(fontSize: 11.5, color: p.muted),
            ),
            const SizedBox(height: 12),
            Container(
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.panel2,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.line),
              ),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                textAlign: TextAlign.center,
                cursorColor: p.accent,
                onSubmitted: (String _) => _submit(),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '共 ${widget.total} 页',
              style: TextStyle(fontSize: 11.5, color: p.muted),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  onPressed: _close,
                  style: TextButton.styleFrom(
                    foregroundColor: p.muted,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 6),
                _AccentPill(label: '跳转', accent: p.accent, onTap: _submit),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 琥珀实底的小按钮：跳页框和外壳里其他强调动作用同一个形状。
///
/// 单独拎出来是因为 `FilledButton` 会跟 ThemeData 走，而这个文件要求
/// 所有颜色都来自 [ReaderPalette] —— 换主题时不能有任何一处漏到 Material 默认。
class _AccentPill extends StatelessWidget {
  const _AccentPill({
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: accent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              // 琥珀底上只能是深色字；深浅两套主题都一样，所以写常量。
              color: Color(0xFF1C1917),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 6 · SelectionToolbar ────────────────────────────────────────────────────

// ── 6 · SelectionToolbar ────────────────────────────────────────────────────

/// 选区工具条上的一排动作，声明顺序就是显示顺序（[SelectionAction.values]）。
///
/// 前三个是「标记」类（会落到正文里、可长存），中间两个是「收集」类（进笔记栏），
/// 后两个是「拿出去」类（复制 / 翻译）。分组不影响布局，只是这个枚举的读法。
enum SelectionAction {
  highlighter,
  underline,
  wavy,
  bookmark,
  annotate,
  copy,
  translate,
}

/// 8 个色块，顺序即显示顺序：前 4 个直接复用 [highlightColorPresets]（正文高亮
/// 已经在用的四色，工具条上换成别的颜色会让人以为这是另一种标记）；
/// 后 4 个是本工具条自己补的柔和色，都压低过饱和度／拉高过明度，
/// **压在浅色纸上一整条也会透出字，不糊字**。
///
/// 为什么是 8 而不是 4：用户要「一排色块」的表盘感，4 个撑不满 224 宽的一排。
const List<Color> selectionColorPresets = <Color>[
  ...highlightColorPresets,
  // 淡珊瑚：偏暖的红，与上面的黄、粉都不撞，标重点比黄色更「有情绪」。
  Color(0xFFFCD5C5),
  // 薄荷：偏冷的绿，和 BB F7 D0 的嫩绿分开，做「已确认 / 已读」这类次要标记。
  Color(0xFFCFF3E4),
  // 淡紫（薰衣草）：冷紫压到近灰，配棕黑纸不发脏，适合批注型标记。
  Color(0xFFE0D9FB),
  // 淡杏（沙黄）：暖橙的极淡版，和琥珀 accent 同族但不抢 accent 的「当前工具」语义。
  Color(0xFFFBE8C4),
];

/// 工具条上一个工具按钮的边长。
const double _kSelButton = 28;

/// 按钮里的图标边长。
const double _kSelIcon = 16;

/// 相邻两个工具按钮的间距。
const double _kSelGap = 2;

/// 一个色块的直径。
const double _kSelSwatch = 14;

/// 相邻两个色块的间距。
const double _kSelSwatchGap = 6;

/// 工具条四周内边距。7 而不是 8：容器的 1px 边打在盒子内侧，
/// 7 + 1 看起来才是 8 的视觉留白；这样内宽正好等于工具行宽，不会挤出 Flex 溢出。
const double _kSelPad = 7;

/// 容器描边宽。
const double _kSelBorder = 1;

/// 分隔线两端的内缩：线不顶到圆角上。
const double _kSelDividerInset = 6;

/// 工具行与分隔线、分隔线与色块行之间的竖直留白。
const double _kSelRowGap = 8;

/// 工具条里按钮的个数，也是 [SelectionAction] 的个数（宽度算式要用它）。
const int _kSelToolCount = 7;

/// 工具条常态宽：7×28 + 6×2 + 左右内边距 7×2 + 描边 1×2 = 224。
const double _kSelToolbarWidth =
    _kSelToolCount * _kSelButton +
    (_kSelToolCount - 1) * _kSelGap +
    _kSelPad * 2 +
    _kSelBorder * 2;

/// 分隔线高度。
const double _kSelDividerWidth = 1;

/// 工具条常态高：内边距 7×2 + 工具行 28 + 留白 8×2 + 分隔线 1 + 色块 14 + 描边 1×2 = 75。
const double _kSelToolbarHeight =
    _kSelPad * 2 +
    _kSelButton +
    _kSelRowGap * 2 +
    _kSelDividerWidth +
    _kSelSwatch +
    _kSelBorder * 2;

/// 工具条的既定尺寸（scale = 1 时）。调用方拿它算 [placeToolbar] 的 size。
const Size kSelectionToolbarSize = Size(_kSelToolbarWidth, _kSelToolbarHeight);

/// 浮窗避让选区时**额外**留出的边距（逻辑像素）。
///
/// 只为让开拖拽手柄：手柄圆心在选区角外 [kPagedMarkHandleGapPx]、半径
/// [kPagedMarkHandleRadiusPx]，再留一点余量。不留这一条，浮窗按「避开选区」
/// 算出来的位置经常正好压住那两个圆点 —— 用户报的「浮窗会和那个拖拽的点
/// 相互冲突占位置」。
const double kSelectionToolbarHandleClearance = 18;

/// 工具按钮的图标。顺序与 [SelectionAction] 一致。
IconData _selectionIcon(SelectionAction action) => switch (action) {
  SelectionAction.highlighter => Icons.border_color,
  SelectionAction.underline => Icons.format_underlined,
  SelectionAction.wavy => Icons.gesture,
  SelectionAction.bookmark => Icons.bookmark_border,
  SelectionAction.annotate => Icons.sticky_note_2_outlined,
  SelectionAction.copy => Icons.content_copy,
  SelectionAction.translate => Icons.translate,
};

/// 工具按钮的 Tooltip 文案（中文，与外壳其余部分一致）。
String _selectionLabel(SelectionAction action) => switch (action) {
  SelectionAction.highlighter => '高亮',
  SelectionAction.underline => '下划线',
  SelectionAction.wavy => '波浪线',
  SelectionAction.bookmark => '收藏',
  SelectionAction.annotate => '批注',
  SelectionAction.copy => '复制',
  SelectionAction.translate => '翻译',
};

/// 把工具条摆到哪：选区末尾 [anchor] 的右下方，装不下就翻边，翻不动就贴边内缩。
///
/// 规则来自用户逐条确认的四步，顺序不能换：
/// 1. 默认右下方：left = anchor.dx + 8、top = anchor.dy + 8。
/// 2. 右边装不下 → 翻到 anchor **左侧**向右展开（left = anchor.dx - width - 8）。
///    为什么是左侧而不是硬贴右缘：anchor 就是选区末尾，往左铺才是压在刚选完的
///    文字上方；往右挤会盖住还没读的下一段。
/// 3. 左边也越界（选区太长、anchor 靠左）→ 贴右缘内缩 4：left = bounds.width - width - 4。
/// 4. 竖直同理：top 先右转下 → 翻到 anchor 上方，还越界就贴下缘内缩 4。
/// 5. 最后 left/top 各自 clamp 到 >= 4：贴边留一口气，四角同时越界时也不压线。
///
/// 纯函数：不碰 context、不读尺寸，单测直接喂三个数断言，不用起 widget。
Offset placeToolbar({
  required Offset anchor,
  required Size bounds,
  required Size size,

  /// 选区的舞台外接框（可空）。给了就**主动避开它**，不给则只夹在舞台内。
  ///
  /// 用户原话：「它和文本选中后自动弹出的浮窗栏不要打架，留好空间，而且要自适应」。
  /// 早先只做「不超出舞台」，于是短选区、贴近右下角时工具条会整块压在选中的
  /// 字上 —— 刚选中的文字被浮窗盖住，等于白选。
  Rect? selection,
}) {
  const double gap = 8;
  const double margin = 4;

  double clampLeft(double v) {
    final double max = bounds.width - size.width - margin;
    return v.clamp(margin, max < margin ? margin : max);
  }

  double clampTop(double v) {
    final double max = bounds.height - size.height - margin;
    return v.clamp(margin, max < margin ? margin : max);
  }

  // **判据只有一条：不遮住高亮（选区）和它的两个抓手。**
  //
  // 用户原话：「你只需要注意浮窗不能遮住高亮，不用添加顺着选倒着选的判定」。
  //
  // 之前的错：`sel` 先被 inflate(18) 再拿它算抓手圆心 —— 抓手位置被放大
  // 了 18px，判定自然不准，浮窗就压到手柄上。现在：
  //   · `raw`  = 原选区（不加余量），用来判「有没有压到高亮」；
  //   · `hot`  = 原选区外扩抓手余量，用来判「有没有压到两个圆点」。
  final Rect? raw = selection;
  final Rect? sel = selection?.inflate(kSelectionToolbarHandleClearance);
  if (sel != null) {
    // **优先级：能放下面就先放下面。**
    //
    // 用户原话：「我希望优先级是这个浮窗在下面出现而不是在上面出现，除非
    // 下面没有地方给浮窗显示」。以前的顺序是「右下 → 右上 → …」，一旦右下
    // 放不下就直接跳到左上，于是常见的表现是浮窗总在选区上方。
    //
    // 现在的顺序：正下方 → 右下 → 左下 → 正上方 → 右上 → 左上。
    // 水平方向仍是「优先右侧」（贴近阅读方向），但垂直方向一律先试下面。
    // **判据优先级（用户明确）：A 离鼠标近 > B 不遮挡笔记 > C 放不下就遮挡。**
    //
    // 早先我把「不遮挡」排在前面，于是浮窗被推到选区外侧，离鼠标很远 ——
    // 用户报的「浮窗离鼠标很远」就是这个。
    //
    // 现在的算法：先算「以鼠标为中心的候选位」，再按距离由近到远试：
    //   ① 正下方、贴鼠标（首选）
    //   ② 正上方、贴鼠标
    //   ③ 右下 / 左下 / 右上 / 左上（依次外推）
    // 每一步只要**不越界**就接受；与选区重叠与否只在同距离档里做次级取舍。
    // 都不行 → 贴鼠标 + 夹进舞台（允许遮挡，这是用户认可的兜底）。
    // **判据只有一条：以「终点」为基准，自适应四个角，尽量不挡笔记和手柄。**
    //
    // 用户原话：「你不该这么做，你只需要判定终点，然后自适应浮窗角，尽量
    // 不让它挡住笔记和手柄就好了」。
    //
    // 关键点：`anchor` 必须是**选区终点**（不管正序倒序），不能是指针位置 ——
    // 指针在拖手柄时位于被拖的那一端，用它会把浮窗甩到起点侧，看起来就是
    // 「浮窗不跟随」。终点由调用方保证（见 SelectionToolbar 的 anchor）。
    //
    // 四个角全部枚举，评分顺序：不压手柄 > 不压选区 > 离终点近。
    final List<({double left, double top})>
    tries = <({double left, double top})>[
      // ① 终点右下（浮窗左上角贴终点）
      (left: anchor.dx + gap, top: anchor.dy + gap),
      // ② 终点右上（左下角贴终点）
      (left: anchor.dx + gap, top: anchor.dy - size.height - gap),
      // ③ 终点左下（右上角贴终点）
      (left: anchor.dx - size.width - gap, top: anchor.dy + gap),
      // ④ 终点左上（右下角贴终点）
      (left: anchor.dx - size.width - gap, top: anchor.dy - size.height - gap),
    ];
    // 两个抓手的真实位置：圆心在**原选区**的两个角上（不是外扩后的）。
    // 半径用抓手命中半径 + 一点余量，够把浮窗推离圆点即可。
    final Rect hit = raw ?? sel;
    // 抓手半径：画出来的 5.5 + 命中 3（见 paged_text_selection.dart 的两个常量），
    // 这里再留 4 的余量，浮窗就推得开。本文件不 import 那个模块，所以写死这个数
    // 并注明来源 —— 改那边时记得同步。
    const double handleR = 5.5 + 3 + 4;
    final List<Rect> handles = <Rect>[
      Rect.fromCircle(center: hit.topLeft, radius: handleR),
      Rect.fromCircle(center: hit.bottomRight, radius: handleR),
    ];

    // **用户定的判据（含补充）：**
    //   A. 离鼠标近（必须）
    //   B. 与手柄**错开**——"并排"，不盖住抓手圆点
    //   C. 放不下就遮挡笔记，但必须在鼠标附近
    //   D. 必须显示在窗口内
    //   E. 鼠标在笔记偏下 → 浮窗在下面；偏上 → 在上面
    //
    // "错开"的实现：浮窗与笔记**同一侧纵向对不齐**——把手柄占的那条横带
    // （首行上沿 / 末行下沿的抓手圈）让出来，浮窗贴着这条带的外侧放。
    // 横向以鼠标为中心，只做舞台夹取。
    final bool belowSide = anchor.dy >= hit.center.dy;
    // 抓手圈在首行上沿 / 末行下沿再往外 14px（圆点 + 余量）。
    final double topBelow = hit.bottom + 14 + gap;
    final double topAbove = hit.top - 14 - size.height - gap;
    double tp = belowSide ? topBelow : topAbove;
    double l = clampLeft(anchor.dx - size.width / 2);

    // **两条补充判据（用户补充）：**
    //   D. 不能显示在窗口之外 —— 预测出界就改「遮挡笔记」自适应一个位置。
    //   E. 不遮挡手柄 —— 多留一点空间给抓手圆点。
    final Rect hitHandles = Rect.fromPoints(
      hit.topLeft - const Offset(6, 14), // 上方多留（抓手在首行上沿）
      hit.bottomRight + const Offset(6, 14), // 下方多留（抓手在末行下沿）
    );
    bool outOfBounds(double y) =>
        y < margin || y + size.height > bounds.height - margin;
    bool coversHandles(Rect box) => handles.any((Rect h) => box.overlaps(h));

    // 首选位出界 → 换另一侧（仍贴鼠标纵向就近原则的镜像）。
    if (outOfBounds(tp)) {
      tp = belowSide ? topAbove : topBelow;
    }
    double l0 = l;
    Rect box0 = Rect.fromLTWH(l0, tp, size.width, size.height);
    // 首选位压手柄 → 微调：先试横向平移一点（贴鼠标），不行再允许遮挡笔记
    // 但**仍不压手柄**（把手柄让出来是硬要求）。
    if (coversHandles(box0)) {
      for (final double dl in <double>[-gap, gap, -24, 24, -48, 48]) {
        final double cand = clampLeft(l0 + dl);
        final Rect candBox = Rect.fromLTWH(cand, tp, size.width, size.height);
        if (!coversHandles(candBox) && !outOfBounds(tp)) {
          l0 = cand;
          box0 = candBox;
          break;
        }
      }
      // 横向挪不开 → 换纵向另一侧（也贴鼠标）。
      if (coversHandles(box0)) {
        final double altTp = belowSide ? topAbove : topBelow;
        if (!outOfBounds(altTp)) {
          final Rect altBox = Rect.fromLTWH(
            clampLeft(l0),
            altTp,
            size.width,
            size.height,
          );
          if (!coversHandles(altBox)) {
            return Offset(clampLeft(l0), altTp);
          }
        }
        // 真不行 → 接受遮挡笔记，但绝不压手柄：横向继续找。
        for (final double dl in <double>[-96, 96, -160, 160]) {
          final double cand = clampLeft(l0 + dl);
          final Rect candBox = Rect.fromLTWH(cand, tp, size.width, size.height);
          if (!coversHandles(candBox)) {
            l0 = cand;
            break;
          }
        }
      }
    }
    return Offset(l0, tp);
  }

  // 兜底：与旧行为一致（贴 anchor 右下，再夹进舞台）。
  double left = anchor.dx + gap;
  if (left + size.width > bounds.width) {
    left = anchor.dx - size.width - gap;
  }
  double top = anchor.dy + gap;
  if (top + size.height > bounds.height) {
    top = anchor.dy - size.height - gap;
  }
  return Offset(clampLeft(left), clampTop(top));
}

/// 选中文字后浮在选区末尾的小工具条：上排 7 个动作，下排 8 个高亮色块。
///
/// 它自己不处理「什么时候出现」：选区上报（rects / cfi / text）由网页侧与
/// reader_bridge 负责，这里只收一个已经换算到 Stack 坐标系的 [anchor]，
/// 以及一块用来夹边的 [bounds]。所以它既不认识 PDF 也不认识 EPUB。
///
/// 选中状态由调用方持有：[selectedColor] 只决定哪个色块画描边，
/// 点色块**立刻**用这个颜色做高亮（[onColor]），不再弹二段颜色选择。
/// [onDismiss] 是「点空白处 / 按 Esc」的退出通道，由调用方在 Stack 里接线
/// （工具条自身不收外部点击，否则会把正文的点击一起吞掉）。
/// 全局统一的一条瞬时提示（toast）。
///
/// **所有提示都必须走这里。** 早先各处直接 `ScaffoldMessenger.showSnackBar`，
/// 于是样式各写各的：圆角、内边距、字号、深色下的底色全都不一样
/// （用户报的「不要出现样式不一样的情况」）。
///
/// 样式只从 [Chrome] 取（`popupBg` / `popupFg` / `popupLine`），所以明暗主题
/// 自动跟随、与右键菜单同一套观感。
///
/// **留给软件本体的接口**：以后接系统设置时，改 [Chrome] 的来源即可；
/// 若本体有自己的 toast 组件，把 [NToast.show] 的实现换成转调它 ——
/// 调用点（`_snack` / `_toastBusy`）一处都不用动。
class NToast {
  const NToast._();

  /// 显示一条提示。
  ///
  /// [busy] 为 true 时表示「正在处理，稍等」：停留更久一点、左侧带一个
  /// 细进度条，让人知道它不会自己消失得那么快。
  static void show(
    BuildContext context,
    String message, {
    required ReaderPalette palette,
    bool busy = false,
  }) {
    final ScaffoldMessengerState? m = ScaffoldMessenger.maybeOf(context);
    if (m == null) return;
    // **新提示顶掉旧提示**：连按 Ctrl+Z 时排队会让提示落后好几秒（用户实测）。
    // removeCurrentSnackBar 是立即移除，没有退场动画。
    m
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy) ...<Widget>[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      palette.popupHint,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Text(
                  message,
                  style: TextStyle(
                    color: palette.popupFg,
                    fontSize: 12.5,
                    fontWeight: NFonts.uiWeight,
                    fontFamily: NFonts.ui,
                    fontFamilyFallback: NFonts.uiFallback,
                  ),
                ),
              ),
            ],
          ),
          // 样式收在一处：底色/描边/圆角/内边距/悬浮位置。
          backgroundColor: palette.popupBg,
          elevation: 6,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: palette.popupLine),
          ),
          // 提示统一 1 秒：连按撤销时更跟手（用户裁定）。busy 那种"正在处理"稍长一点。
          duration: Duration(milliseconds: busy ? 1200 : 1000),
        ),
      );
  }
}

class SelectionToolbar extends StatelessWidget {
  const SelectionToolbar({
    super.key,
    required this.anchor,
    required this.bounds,
    required this.palette,
    required this.onAction,
    required this.onColor,
    required this.onDismiss,
    this.selectedColor,
    this.scale = 1.0,
    this.selectionRect,
    this.copyOnly = false,
  });

  /// 选区的舞台外接框（可空）。给了就让浮窗主动避开它（见 [placeToolbar]）。

  /// 选区末尾右下角，已换算成本工具条所在 Stack 的坐标系（CSS px）。
  final Offset anchor;

  /// 可用区域尺寸：工具条不许超出它。
  final Size bounds;

  final ReaderPalette palette;

  /// 点某个工具：交出枚举值，由调用方决定是落标记还是走系统能力。
  final ValueChanged<SelectionAction> onAction;

  /// 点某个色块：立刻用这个颜色做高亮。
  final ValueChanged<Color> onColor;

  /// 点空白处 / 按 Esc 时由调用方接线调用。
  final VoidCallback onDismiss;

  /// 当前正在生效的高亮色，null = 没有选中色块。
  final Color? selectedColor;

  /// 整体缩放。默认 1；测试里放大看细节用。
  final double scale;

  /// 选区在舞台里的外接框。浮窗靠它避让，不压在刚选中的字上。
  final Rect? selectionRect;

  /// 译文虚拟书提供选字复制，不写入源书的笔记。
  final bool copyOnly;

  @override
  Widget build(BuildContext context) {
    final double width = copyOnly ? _kSelButton + 2 * _kSelPad + 2 : _kSelToolbarWidth;
    final double height = copyOnly ? _kSelButton + 2 * _kSelPad + 2 : _kSelToolbarHeight;
    final Offset at = placeToolbar(
      anchor: anchor,
      bounds: bounds,
      size: Size(
        width * scale,
        height * scale,
      ),
      selection: selectionRect,
    );

    final Widget bar = Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(_kSelPad),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.line),
        borderRadius: BorderRadius.circular(8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.ink.withValues(alpha: 0.10),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: copyOnly ? Center(child: _button(SelectionAction.copy)) : Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              for (
                int i = 0;
                i < SelectionAction.values.length;
                i++
              ) ...<Widget>[
                if (i > 0) const SizedBox(width: _kSelGap),
                _button(SelectionAction.values[i]),
              ],
            ],
          ),
          const SizedBox(height: _kSelRowGap),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _kSelDividerInset),
            child: SizedBox(
              height: _kSelDividerWidth,
              child: ColoredBox(color: palette.line),
            ),
          ),
          const SizedBox(height: _kSelRowGap),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              for (
                int i = 0;
                i < selectionColorPresets.length;
                i++
              ) ...<Widget>[
                if (i > 0) const SizedBox(width: _kSelSwatchGap),
                _swatch(i, selectionColorPresets[i]),
              ],
            ],
          ),
        ],
      ),
    );

    return Positioned(
      left: at.dx,
      top: at.dy,
      child: Transform.scale(
        scale: scale,
        alignment: Alignment.topLeft,
        // TapRegion 不是遮罩：工具条外面那一下照旧落到正文上（该点词就点词），
        // 只是在落下去的同时通知一次 [onDismiss]，调用方据此收起本工具条。
        child: TapRegion(
          // **分组**（用户 2026-11-17）：批注框也属于「工具条这一族」，点在它上面
          // 不该算「点了别处」。不分组的后果：点批注框想输入文字，浮窗先收到
          // onTapOutside 把选中态清掉，框当场消失。
          groupId: kSelectionTapGroup,
          onTapOutside: (PointerDownEvent _) => onDismiss(),
          child: bar,
        ),
      ),
    );
  }

  /// 上排的一个工具按钮：未激活是 muted 灰，hover 才上琥珀淡底 + ink 深色。
  Widget _button(SelectionAction action) {
    return SizedBox(
      width: _kSelButton,
      height: _kSelButton,
      child: IconButton(
        onPressed: () => onAction(action),
        tooltip: _selectionLabel(action),
        icon: Icon(_selectionIcon(action), size: _kSelIcon),
        padding: EdgeInsets.zero,
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith<Color>(
            (Set<WidgetState> states) => states.contains(WidgetState.hovered)
                ? palette.ink
                : palette.muted,
          ),
          backgroundColor: WidgetStateProperty.resolveWith<Color?>(
            (Set<WidgetState> states) => states.contains(WidgetState.hovered)
                ? palette.accentSoft
                : null,
          ),
          overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
          iconSize: const WidgetStatePropertyAll<double>(_kSelIcon),
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.zero,
          ),
          minimumSize: const WidgetStatePropertyAll<Size>(
            Size(_kSelButton, _kSelButton),
          ),
          maximumSize: const WidgetStatePropertyAll<Size>(
            Size(_kSelButton, _kSelButton),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
        ),
      ),
    );
  }

  /// 下排的一个色块：直径 14 的圆，选中时加一圈 ink 描边。
  Widget _swatch(int index, Color color) {
    final bool selected = selectedColor != null && selectedColor == color;
    return GestureDetector(
      key: ValueKey<String>('selection-swatch-$index'),
      behavior: HitTestBehavior.opaque,
      onTap: () => onColor(color),
      child: Container(
        width: _kSelSwatch,
        height: _kSelSwatch,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: selected ? Border.all(color: palette.ink, width: 1.5) : null,
        ),
      ),
    );
  }
}
