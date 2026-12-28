// Notecraft · 应用外壳（自适应：桌面 / 平板 / 手机）
//
// 结构沿用 design/home.html，但按可用宽度分三档（档位定义见 tokens.dart 的 Layout）：
//
//   expanded ≥1100   顶栏 + 左栏(224 全文字) + 内容 + 状态栏
//   medium   ≥720    顶栏 + 左栏(72 图标轨) + 内容 + 状态栏
//   compact  <720    顶栏 + 内容 + 底部导航（左栏收进抽屉）
//
// 视图四个：开始页（登录后的落点）/ 书架 / 工作区 / 复习卡片。
// 点左上角 Notecraft 标识随时回开始页。

import 'package:flutter/material.dart';

import '../win/window_shell.dart';
import 'area_data.dart';
import 'library_data.dart';
import 'review_stats.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 三个分区。
enum StartupArea { shelf, workspace, review }

extension StartupAreaX on StartupArea {
  String get label => switch (this) {
    StartupArea.shelf => '书架',
    StartupArea.workspace => '工作区',
    StartupArea.review => '复习卡片',
  };

  /// 底部导航/图标轨用短名，省地方
  String get shortLabel => switch (this) {
    StartupArea.shelf => '书架',
    StartupArea.workspace => '工作区',
    StartupArea.review => '复习',
  };

  String get sub => switch (this) {
    StartupArea.shelf => '读的书都在这儿',
    StartupArea.workspace => '从草稿纸提纯的成品',
    StartupArea.review => '今天该复习的',
  };

  NIc get ic => switch (this) {
    StartupArea.shelf => NIc.shelf,
    StartupArea.workspace => NIc.work,
    StartupArea.review => NIc.card,
  };
}

/// 当前显示的页面：开始页 + 三个分区。
enum AppView { start, shelf, workspace, review }

extension AppViewX on AppView {
  StartupArea? get area => switch (this) {
    AppView.shelf => StartupArea.shelf,
    AppView.workspace => StartupArea.workspace,
    AppView.review => StartupArea.review,
    AppView.start => null,
  };

  String get title => switch (this) {
    AppView.start => '开始',
    AppView.shelf => '书架',
    AppView.workspace => '工作区',
    AppView.review => '复习卡片',
  };
}

AppView viewOfArea(StartupArea a) => switch (a) {
  StartupArea.shelf => AppView.shelf,
  StartupArea.workspace => AppView.workspace,
  StartupArea.review => AppView.review,
};

// ─────────────────────────────────────────────────────────────
// 顶栏
// ─────────────────────────────────────────────────────────────
/// 顶栏里的一个标签页。
///
/// 书籍是读的时候临时开出来的，三个分区是逛到就留下的 —— 但它们在顶栏里长得
/// 一样：点一下就切过去，右边有个 ×。所以用同一个模型。
class TopTab {
  const TopTab({
    required this.id,
    required this.label,
    required this.ic,
    this.closable = true,
  });

  /// `area:shelf` / `book:系统之美`。
  final String id;
  final String label;
  final NIc ic;

  /// 三个分区是常驻入口，不给关（关掉就没地方点回去了）。
  final bool closable;
}

class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.onToggleTheme,
    required this.dark,
    required this.layout,
    required this.view,
    this.onHome,
    this.onSearch,
    this.onMenu,
    this.onSettings,
    this.tabs = const <TopTab>[],
    this.activeId,
    this.onTab,
    this.onTabClose,
  });

  final VoidCallback onToggleTheme;
  final bool dark;
  final Layout layout;
  final AppView view;

  /// 点 Notecraft 标识 → 回开始页
  final VoidCallback? onHome;
  final VoidCallback? onSearch;

  /// compact 档：唤出抽屉（手机上没有常驻左栏）
  final VoidCallback? onMenu;

  /// 顶栏那把齿轮 → 设置窗（库文件在哪、写盘成没成）。
  final VoidCallback? onSettings;

  /// 开着的标签页：逛过的区 + 打开过的书。
  final List<TopTab> tabs;
  final String? activeId;
  final ValueChanged<String>? onTab;
  final ValueChanged<String>? onTabClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return SizedBox(
      height: 46,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.bg,
          border: Border(bottom: BorderSide(color: t.line)),
        ),
        child: Padding(
          // 右边留 0：窗口按钮要贴到窗口边缘（桌面上的惯例）。没有窗口按钮的
          // 平台（网页）就把内边距补回来。
          padding: EdgeInsets.only(
            left: layout.isCompact ? 8 : 12,
            right: windowShellAvailable ? 0 : (layout.isCompact ? 8 : 12),
          ),
          // 整条顶栏都能拖着移动窗口（桌面版）。按钮与标签用的是 tap，
          // 和 pan 不在同一个竞技场，所以照样能点；标签条自己那条横向滚动
          // 比这一层更深，拖标签时滚的是标签，不是窗口。
          child: windowDragArea(
            child: Row(
        children: <Widget>[
          // 手机上左栏收起来了，这里给一个抽屉按钮
          if (layout.isCompact)
            NIconButton(ic: NIc.menu, tooltip: '菜单', onTap: onMenu),

          // 品牌 —— 点它回开始页（用户要求的入口）
          _Brand(compact: layout.isCompact, onTap: onHome),

          const NSep(),

          // 标签页区：品牌之后、搜索之前的所有空余都归它。书开多了横向滚，
          // 不去挤压右边那排固定工具。
          Expanded(
            child: _TabStrip(
              tabs: tabs,
              activeId: activeId,
              onTab: onTab,
              onTabClose: onTabClose,
            ),
          ),

          // 搜索框收窄过（原来是 300/200）—— 省下的地方给了标签页。
          if (layout.showSearchField)
            _SearchBox(width: layout.isExpanded ? 172 : 130, onTap: onSearch)
          else
            NIconButton(ic: NIc.search, tooltip: '搜索', onTap: onSearch),

          const SizedBox(width: 6),

          // 同步状态：绿点 + 文字（不靠颜色单独传达信息）
          if (!layout.isCompact) ...<Widget>[
            Row(
              children: <Widget>[
                NDot(t.ok, size: 6),
                const SizedBox(width: 6),
                Text('已同步', style: TextStyle(fontSize: 12, color: t.muted)),
              ],
            ),
            const SizedBox(width: 8),
          ],

          NIconButton(
            ic: NIc.theme,
            tooltip: dark ? '切换到浅色' : '切换到深色',
            onTap: onToggleTheme,
          ),
          if (!layout.isCompact)
            NIconButton(ic: NIc.set, tooltip: '设置', onTap: onSettings),
          const NIconButton(ic: NIc.user, tooltip: '账号'),

          // 窗口按钮只在这一栏里，没有第二套系统标题栏（见 win/window_shell.dart）。
          if (windowShellAvailable) const _WinControls(),
        ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏中段的标签页条。
class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.tabs,
    this.activeId,
    this.onTab,
    this.onTabClose,
  });

  final List<TopTab> tabs;
  final String? activeId;
  final ValueChanged<String>? onTab;
  final ValueChanged<String>? onTabClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    if (tabs.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Text(
            '打开的书会留在这里',
            style: TextStyle(fontSize: 11.5, color: t.faint),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: <Widget>[
          for (final TopTab tab in tabs)
            _TabItem(
              tab: tab,
              on: tab.id == activeId,
              onTap: onTab == null ? null : () => onTab!(tab.id),
              onClose: onTabClose == null ? null : () => onTabClose!(tab.id),
            ),
        ],
      ),
    );
  }
}

class _TabItem extends StatefulWidget {
  const _TabItem({
    required this.tab,
    required this.on,
    this.onTap,
    this.onClose,
  });

  final TopTab tab;
  final bool on;
  final VoidCallback? onTap;
  final VoidCallback? onClose;

  @override
  State<_TabItem> createState() => _TabItemState();
}

class _TabItemState extends State<_TabItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final bool on = widget.on;
    return Center(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 28,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.only(left: 9, right: 3),
            decoration: BoxDecoration(
              color: on ? t.panel : (_hover ? t.hover : Colors.transparent),
              border: Border.all(color: on ? t.line2 : Colors.transparent),
              borderRadius: NRadius.r7,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NIcon(
                  widget.tab.ic,
                  size: 13,
                  color: on ? t.accent2 : t.muted,
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 132),
                  child: Text(
                    widget.tab.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: on ? t.text : t.muted,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (widget.tab.closable) ...<Widget>[
                  const SizedBox(width: 2),
                  NIconButton(
                    ic: NIc.close,
                    size: 18,
                    tooltip: '关闭「${widget.tab.label}」',
                    onTap: widget.onClose,
                  ),
                ] else
                  const SizedBox(width: 7),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏最右侧那三个窗口按钮。
///
/// 用户的原话是「要集成到 notecraft 这栏去，不要丑陋的系统再加一个窗口上去」，
/// 所以系统标题栏整条被去掉了（见 win/window_shell_io.dart），这里就是唯一的
/// 一份。关闭按钮悬停变红 —— 那是桌面用户认了几十年的信号，不该省。
class _WinControls extends StatefulWidget {
  const _WinControls();

  @override
  State<_WinControls> createState() => _WinControlsState();
}

class _WinControlsState extends State<_WinControls> {
  bool _max = false;

  @override
  void initState() {
    super.initState();
    _max = windowShellMaximized;
    windowShellAddListener(_sync);
  }

  @override
  void dispose() {
    windowShellRemoveListener(_sync);
    super.dispose();
  }

  /// 最大化状态不只由按钮改 —— 拖边框、双击标题栏、Win+↑ 都会改。
  /// 所以订阅系统消息，而不是自己记一份。
  void _sync() {
    if (!mounted) return;
    final bool m = windowShellMaximized;
    if (m != _max) setState(() => _max = m);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const NSep(),
        // ignore: prefer_const_constructors —— onTap 是顶层函数引用，Dart 认得出；
        // 但 _WinBtn 是 private 类、构造里有默认值分支，用 const 会把
        // _WinBtnState 的 hover 语义打乱，不划算。
        // ignore: prefer_const_constructors —— 同上（restore/max 二选一）。
        _WinBtn(
          ic: NIc.winMin,
          tooltip: '最小化',
          onTap: windowShellMinimize,
        ),
        _WinBtn(
          ic: _max ? NIc.restore : NIc.winMax,
          tooltip: _max ? '向下还原' : '最大化',
          onTap: windowShellToggleMaximize,
        ),
        // ignore: prefer_const_constructors —— 同上。
        _WinBtn(
          ic: NIc.close,
          tooltip: '关闭',
          danger: true,
          onTap: windowShellClose,
        ),
      ],
    );
  }
}

class _WinBtn extends StatefulWidget {
  const _WinBtn({
    required this.ic,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });

  final NIc ic;
  final String tooltip;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Color bg = _hover
        ? (widget.danger ? t.rose : t.hover)
        : Colors.transparent;
    final Color fg = _hover
        ? (widget.danger ? Colors.white : t.text)
        : t.muted;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Semantics(
          button: true,
          label: widget.tooltip,
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: 44,
              height: 46,
              color: bg,
              alignment: Alignment.center,
              child: NIcon(widget.ic, size: 14, color: fg, stroke: 1.3),
            ),
          ),
        ),
      ),
    );
  }
}

/// 品牌区：点一下回开始页。
class _Brand extends StatefulWidget {
  const _Brand({required this.compact, this.onTap});

  final bool compact;
  final VoidCallback? onTap;

  @override
  State<_Brand> createState() => _BrandState();
}

class _BrandState extends State<_Brand> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Tooltip(
      message: '回到开始页',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Semantics(
          button: true,
          label: '回到开始页',
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: _hover ? t.hover : Colors.transparent,
                borderRadius: NRadius.r7,
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[t.accent, t.accent2],
                      ),
                      borderRadius: NRadius.r6,
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'N',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!widget.compact) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      'Notecraft',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                        letterSpacing: 0.2,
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
  }
}

class _SearchBox extends StatefulWidget {
  const _SearchBox({required this.width, this.onTap});

  final double width;
  final VoidCallback? onTap;

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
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
        child: AnimatedContainer(
          duration: NMotion.fast,
          width: widget.width,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: t.chrome,
            border: Border.all(color: _hover ? t.line2 : t.line),
            borderRadius: NRadius.r8,
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.search, size: 14, color: t.faint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '搜索书籍、笔记、工作区…',
                  style: TextStyle(fontSize: 12.5, color: t.faint),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // 只有宽屏才画快捷键提示
              if (widget.width >= 260)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    border: Border.all(color: t.line2),
                    borderRadius: NRadius.r5,
                    color: t.bg,
                  ),
                  child: Text(
                    'Ctrl K',
                    style: TextStyle(fontSize: 10.5, color: t.faint),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// 左栏：桌面全文字 / 平板图标轨
// ─────────────────────────────────────────────────────────────
class SideNav extends StatelessWidget {
  const SideNav({
    super.key,
    required this.view,
    required this.layout,
    required this.onNav,
    this.onPickTag,
    this.onSearchTags,
    this.onAllNotebooks,
  });

  final AppView view;
  final Layout layout;
  final ValueChanged<AppView> onNav;

  /// 点左栏一个标签 → 书架筛出「带这个标签的笔记本」。
  ///
  /// 交回给外壳而不是自己 setState：左栏不认识书架，书架也不认识左栏；
  /// 它们只共享一个「当前该显示什么」的意图。
  final ValueChanged<String>? onPickTag;

  /// 标签区右上角那个放大镜 —— 打开标签搜索窗。
  final VoidCallback? onSearchTags;

  /// 「所有笔记本」—— 清掉书架上所有筛选，回到全库。
  ///
  /// 和 [onPickTag] 分开是因为语义不同：一个是「按主题挑」，一个是
  /// 「我不筛了」。合成一个之后，左栏这一项点下去得传个空串当标签，
  /// 而空串在书架的筛选模型里表示「不按标签筛」—— 它恰好对，但那是
  /// 巧合，将来筛选模型一改就会静默错掉。
  final VoidCallback? onAllNotebooks;

  static int _countOf(StartupArea a) => switch (a) {
    StartupArea.shelf => kBookCount,
    StartupArea.workspace => kWorkSpaces.length,
    StartupArea.review => reviewDueToday(hub),
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // 平板档：宽度不够摆全文字栏，收成图标轨
    if (layout.isMedium) return _Rail(view: view, onNav: onNav);

    return Container(
      width: 224,
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(right: BorderSide(color: t.line)),
      ),
      child: Column(
        children: <Widget>[
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: <Widget>[
                // 开始页单列在最上面（设计稿就是这样），点左上角品牌标识
                // 与点这一项是同一个去处。
                const SizedBox(height: 6),
                _NavItem(
                  ic: NIc.home,
                  label: '开始页',
                  count: null,
                  on: view == AppView.start,
                  onTap: () => onNav(AppView.start),
                ),
                _sec(context, '分区'),
                for (final a in StartupArea.values)
                  _NavItem(
                    ic: a.ic,
                    label: a.label,
                    count: _countOf(a),
                    on: view.area == a,
                    onTap: () => onNav(viewOfArea(a)),
                  ),
                _sec(context, '最近'),
                for (final r in kRecent)
                  _RecentItem(title: r.title, c1: r.c1, c2: r.c2, page: r.page),
                // 「所有笔记本」入口。
                //
                // 为什么需要它：书架第二行本来就叫「全部笔记本」，但用户
                // 一旦点过文件夹、点过左栏标签，第二行就只剩那一条线里
                // 的笔记本 —— 而**没有任何一处能一键回到全部**。面包屑
                // 上的「书架」管用，但它在内容区左上角，离「我点了什么
                // 才变成现在这样」的左栏隔了一整个屏幕。
                //
                // 放在「最近」之后、「标签」之前：它上承「我刚看过的几本」，
                // 下接「按主题挑几本」，位置正好是分界线。
                _NavItem(
                  ic: NIc.layer,
                  label: '所有笔记本',
                  count: kBookCount,
                  on: false,
                  onTap: onAllNotebooks ?? () => onNav(AppView.shelf),
                ),
                // 标签区**从笔记本现算，不写死清单**：删掉一个标签之后左栏的
                // 数字会跟着掉 —— 否则用户删完标签回到左栏，看见「重点 4」而
                // 实际上只剩 3 本，会以为没删掉。
                _sec(
                  context,
                  '标签',
                  trailing: NIconButton(
                    ic: NIc.search,
                    size: 20,
                    tooltip: '搜索与整理标签',
                    onTap: onSearchTags,
                  ),
                ),
                for (final ({String name, int count}) tg in kTags)
                  _TagRow(
                    name: tg.name,
                    count: tg.count,
                    color: tagColor(tg.name),
                    onTap: onPickTag == null
                        ? null
                        : () => onPickTag!(tg.name),
                  ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.line)),
            ),
            padding: const EdgeInsets.all(8),
            child: _RecentItem(
              title: '我的笔记本',
              leading: NIcon(NIc.layer, size: 14, color: t.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sec(BuildContext context, String label, {Widget? trailing}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 10, 6),
        child: Row(
          children: <Widget>[
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                color: context.tok.faint,
                letterSpacing: 0.4,
              ),
            ),
            const Spacer(),
            ?trailing,
          ],
        ),
      );
}

/// 左栏标签区里的一行：色块 + 名字 + 计数。
///
/// 用色块而不是图标 —— 标签的颜色**属于标签自己**（换一次色，全库同名的一起改），
/// 所以这里显示的必须是那个颜色本身，不能拿某个固定的 tag 图标糊过去。
class _TagRow extends StatefulWidget {
  const _TagRow({
    required this.name,
    required this.count,
    required this.color,
    this.onTap,
  });

  final String name;
  final int count;
  final Color color;
  final VoidCallback? onTap;

  @override
  State<_TagRow> createState() => _TagRowState();
}

class _TagRowState extends State<_TagRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: NMotion.fast,
          height: 30,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hover ? t.hover : Colors.transparent,
            borderRadius: NRadius.r8,
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.name,
                  style: TextStyle(
                    fontSize: 12,
                    color: _hover ? t.text : t.muted,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
              Text(
                '${widget.count}',
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 图标轨：平板竖屏用，只有图标 + 文字标签，宽度 72。
class _Rail extends StatelessWidget {
  const _Rail({required this.view, required this.onNav});

  final AppView view;
  final ValueChanged<AppView> onNav;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      width: 72,
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(right: BorderSide(color: t.line)),
      ),
      child: Column(
        children: <Widget>[
          const SizedBox(height: 6),
          for (final a in StartupArea.values)
            _RailItem(
              ic: a.ic,
              label: a.shortLabel,
              on: view.area == a,
              onTap: () => onNav(viewOfArea(a)),
            ),
          const Spacer(),
          _RailItem(ic: NIc.layer, label: '笔记本', on: false, onTap: () {}),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.ic,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final NIc ic;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final on = widget.on;
    final fg = on ? t.accent2 : (_hover ? t.text : t.muted);
    return Tooltip(
      message: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Semantics(
          button: true,
          selected: on,
          label: widget.label,
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: NMotion.fast,
              width: 56,
              margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: on
                    ? t.accentSoft
                    : (_hover ? t.hover : Colors.transparent),
                borderRadius: NRadius.r8,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  NIcon(widget.ic, size: 17, color: fg),
                  const SizedBox(height: 3),
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: fg,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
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

/// 底部导航（手机）。
class BottomNav extends StatelessWidget {
  const BottomNav({super.key, required this.view, required this.onNav});

  final AppView view;
  final ValueChanged<AppView> onNav;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: <Widget>[
              for (final a in StartupArea.values)
                _BottomItem(
                  ic: a.ic,
                  label: a.shortLabel,
                  on: view.area == a,
                  onTap: () => onNav(viewOfArea(a)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomItem extends StatelessWidget {
  const _BottomItem({
    required this.ic,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final NIc ic;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: InkWell(
          onTap: onTap,
          // 触摸目标整格 56 高，满足 ≥48dp
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              NIcon(ic, size: 20, color: on ? t.accent2 : t.muted),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: on ? t.accent2 : t.muted,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.ic,
    required this.label,
    required this.count,
    required this.on,
    required this.onTap,
  });

  final NIc ic;
  final String label;
  final int? count;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final on = widget.on;
    final fg = on ? t.accent2 : (_hover ? t.text : t.muted);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        selected: on,
        label: widget.label,
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 38,
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: on ? t.accentSoft : (_hover ? t.hover : Colors.transparent),
              borderRadius: NRadius.r8,
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 18,
                  child: Center(child: NIcon(widget.ic, size: 16, color: fg)),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 13,
                      color: fg,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (widget.count != null)
                  Text(
                    '${widget.count}',
                    style: TextStyle(
                      fontSize: 11,
                      color: on ? t.accent2 : t.faint,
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

class _RecentItem extends StatefulWidget {
  const _RecentItem({
    required this.title,
    this.c1,
    this.c2,
    this.page,
    this.leading,
  });

  final String title;
  final Color? c1, c2;
  final int? page;
  final Widget? leading;

  @override
  State<_RecentItem> createState() => _RecentItemState();
}

class _RecentItemState extends State<_RecentItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: NMotion.fast,
        height: 34,
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: _hover ? t.hover : Colors.transparent,
          borderRadius: NRadius.r8,
        ),
        child: Row(
          children: <Widget>[
            if (widget.leading != null)
              SizedBox(width: 18, child: Center(child: widget.leading))
            else
              // Row 里主方向是无限宽，封面必须给死尺寸，否则内部 Stack 会拿到无穷宽
              SizedBox(
                width: 16,
                height: 22,
                child: NBookCover(
                  c1: widget.c1!,
                  c2: widget.c2!,
                  kind: '',
                  showText: false,
                  radius: 3,
                ),
              ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                widget.title,
                style: TextStyle(fontSize: 12, color: _hover ? t.text : t.muted),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
            if (widget.page != null)
              Text('${widget.page}', style: TextStyle(fontSize: 10.5, color: t.faint)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// 状态栏
// ─────────────────────────────────────────────────────────────
class StatusBar extends StatelessWidget {
  const StatusBar({super.key, required this.view, required this.layout});

  final AppView view;
  final Layout layout;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final left = switch (view) {
      AppView.start => '开始页 · 书架 $kBookCount 本',
      AppView.shelf => '书架 · 全部 $kBookCount 本',
      AppView.workspace => '工作区 · ${kWorkSpaces.length} 个',
      AppView.review => '复习 · 今日待复习 ${reviewDueToday(hub)} 张',
    };

    return Container(
      height: 24,
      padding: EdgeInsets.symmetric(horizontal: layout.pad),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              left,
              style: TextStyle(fontSize: 10.5, color: t.faint),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // 次要信息按档位逐级显示，避免小屏挤成一团
          if (!layout.isCompact) ...<Widget>[
            const SizedBox(width: 10),
            _dot(context),
            const SizedBox(width: 10),
            _txt(context, '工作区 ${kWorkSpaces.length} 个'),
          ],
          if (layout.isExpanded) ...<Widget>[
            const SizedBox(width: 10),
            _dot(context),
            const SizedBox(width: 10),
            _txt(context, '今日待复习 ${reviewDueToday(hub)} 张'),
          ],
          const Spacer(),
          if (!layout.isCompact) ...<Widget>[
            _txt(context, '上次同步 3 分钟前'),
            const SizedBox(width: 10),
          ],
          _txt(context, '本地库 · 12.4 GB'),
        ],
      ),
    );
  }

  Widget _txt(BuildContext context, String s) =>
      Text(s, style: TextStyle(fontSize: 10.5, color: context.tok.faint));

  Widget _dot(BuildContext context) =>
      Text('·', style: TextStyle(fontSize: 10.5, color: context.tok.faint));
}

/// 手机上从左侧滑出的抽屉：把桌面左栏的内容装进去。
class NavDrawer extends StatelessWidget {
  const NavDrawer({
    super.key,
    required this.view,
    required this.onNav,
    required this.close,
  });

  final AppView view;
  final ValueChanged<AppView> onNav;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Drawer(
      width: 264,
      backgroundColor: t.panel,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: SideNav(
          view: view,
          layout: const Layout.full(),
          onNav: (AppView v) {
            onNav(v);
            close();
          },
        ),
      ),
    );
  }
}
