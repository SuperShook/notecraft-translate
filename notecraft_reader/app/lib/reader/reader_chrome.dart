// Notecraft · 阅读器顶栏 / 底栏 / 目录面板
//
// 这一层的全部意义在于：**它只认 ReaderController，不认格式**。
// 顶栏左边显示书名，右边是「目录 / 适应宽度 / 单页双页滚动 / 字号 / 深浅色」。
// 字号控件只在 controller.reflowable 为真时出现 —— 而不是去判断「是不是 EPUB」。
// PDF 的版面是纸张自带的，改字号没有意义；不显示，比显示一个点了没反应的
// 按钮诚实。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../demo/tokens.dart';
import '../demo/widgets.dart';
import '../engines/book_model.dart';
import 'reader_controller.dart';

/// 阅读器顶栏。
class ReaderTopBar extends StatelessWidget {
  const ReaderTopBar({
    super.key,
    required this.c,
    required this.onClose,
    required this.onToggleTheme,
    this.title,
    this.onPickFile,
  });

  final ReaderController c;
  final VoidCallback onClose;
  final VoidCallback onToggleTheme;

  /// 覆盖显示的标题（书架跳进来时用书名）。
  final String? title;

  /// 「换一本书看」；为 null 时不显示这个按钮（书架那条路用不着）。
  final VoidCallback? onPickFile;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: t.chrome,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: <Widget>[
          NIconButton(ic: NIc.close, tooltip: '返回', onTap: onClose, size: 30),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title ?? c.book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                ),
                if (c.book.author.isNotEmpty)
                  Text(
                    c.book.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: t.faint),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (onPickFile != null)
            NIconButton(
              ic: NIc.folderOpen,
              tooltip: '打开本地文件（也可以直接把文件拖进窗口）',
              onTap: onPickFile!,
            ),
          if (c.book.warnings.isNotEmpty) _WarningBadge(warnings: c.book.warnings),
          NIconButton(
            ic: NIc.toc,
            tooltip: '目录',
            active: c.showToc,
            onTap: c.toggleToc,
          ),
          _FitMenu(c: c),
          _LayoutMenu(c: c),
          if (c.reflowable) _TypeSizeMenu(c: c),
          if (c.reflowable) _ReaderSettingsMenu(c: c),
          NIconButton(
            ic: c.dark ? NIc.sun : NIc.moon,
            tooltip: c.dark ? '切到浅色' : '切到深色',
            onTap: onToggleTheme,
          ),
        ],
      ),
    );
  }
}

/// 「这本书有几处读不出来」的角标。
///
/// 为什么必须有这一格：EPUB 的失败绝大多数是**非致命**的 —— 一张图画不出来、
/// 一段矢量图光栅化不了、一章的 HTML 里有认不出的东西。它们不抛异常，只让某处
/// 悄悄变成空白。不报的话，读者会以为「这本书本来就是这样」，然后开始怀疑自己
/// 手里那个文件是坏的 —— 而真正的问题是解析器少认了一条路径。
///
/// 数量只对读者说个大概（`3 处`），明细里去掉重、把重复次数写在后面：一整本
/// 书里每张图都挂的时候，逐条列出来是几百行，没人看得下去。
class _WarningBadge extends StatelessWidget {
  const _WarningBadge({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        NIconButton(
          ic: NIc.info,
          tooltip: '这本书有 ${warnings.length} 处内容没能显示出来，点开看明细',
          onTap: () => _showWarnings(context, t, warnings),
        ),
        Positioned(
          right: 1,
          top: 1,
          child: IgnorePointer(
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
            ),
          ),
        ),
      ],
    );
  }
}

/// 去重 + 计数，重的写在后面。返回值保持「第一次出现的顺序」——
/// 解析器是按书的顺序报的，那个顺序天然就是「哪一章出的问题」。
///
/// 公开出来是为了能写回归测试：这一段的语义（顺序、计数、第一次出现的位置）
/// 是给读者看的全部信息，写错了不会崩，只会让人看不懂。
List<({String message, int count})> groupWarnings(List<String> raw) {
  final index = <String, int>{};
  final out = <({String message, int count})>[];
  for (final w in raw) {
    final at = index[w];
    if (at == null) {
      index[w] = out.length;
      out.add((message: w, count: 1));
    } else {
      out[at] = (message: out[at].message, count: out[at].count + 1);
    }
  }
  return out;
}

void _showWarnings(BuildContext context, NoteTokens t, List<String> raw) {
  final groups = groupWarnings(raw);
  showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: t.panel,
      shape: RoundedRectangleBorder(
        borderRadius: NRadius.r12,
        side: BorderSide(color: t.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 10),
              child: Row(
                children: <Widget>[
                  NIcon(NIc.info, size: 15, color: t.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '这本书有 ${raw.length} 处内容没能显示',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                  ),
                  NIconButton(
                    ic: NIc.close,
                    tooltip: '关闭',
                    size: 26,
                    onTap: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: t.line),
            Flexible(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: groups.length,
                itemBuilder: (_, i) {
                  final g = groups[i];
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.only(top: 7, right: 9),
                          decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                        ),
                        Expanded(
                          child: SelectableText(
                            g.message,
                            style: TextStyle(fontSize: 12, height: 1.5, color: t.text),
                          ),
                        ),
                        if (g.count > 1)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              '×${g.count}',
                              style: TextStyle(fontSize: 11.5, color: t.faint),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
              child: Text(
                '书能正常读，这些只是没能显示出来的部分。',
                style: TextStyle(fontSize: 11.5, color: t.faint),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 「适应」下拉：适应宽度 / 适应整页 / 缩放百分比。
class _FitMenu extends StatelessWidget {
  const _FitMenu({required this.c});

  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return PopupMenuButton<int>(
      tooltip: '缩放方式',
      position: PopupMenuPosition.under,
      color: t.panel,
      onSelected: (v) {
        if (v == 0) {
          c.setFit(ReaderFit.width);
        } else if (v == 1) {
          c.setFit(ReaderFit.page);
        } else {
          c.zoomBy(v == 2 ? 1.2 : 1 / 1.2);
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        _item(context, 0, '适应宽度', c.fit == ReaderFit.width),
        _item(context, 1, '适应整页', c.fit == ReaderFit.page),
        const PopupMenuDivider(),
        _item(context, 2, '放大', false),
        _item(context, 3, '缩小', false),
      ],
      child: _MenuFace(ic: NIc.fitWidth, label: '${(c.zoom * 100).round()}%'),
    );
  }
}

/// 「版面」下拉：单页 / 双页 / 连续滚动。
class _LayoutMenu extends StatelessWidget {
  const _LayoutMenu({required this.c});

  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return PopupMenuButton<int>(
      tooltip: '页面排列',
      position: PopupMenuPosition.under,
      color: t.panel,
      onSelected: (v) => c.setLayout(switch (v) {
        0 => ReaderLayout.single,
        1 => ReaderLayout.spread,
        _ => ReaderLayout.scroll,
      }),
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        _item(context, 0, '单页', c.layout == ReaderLayout.single),
        _item(context, 1, '双页', c.layout == ReaderLayout.spread),
        _item(context, 2, '连续滚动', c.layout == ReaderLayout.scroll),
      ],
      child: _MenuFace(ic: switch (c.layout) {
        ReaderLayout.single => NIc.singlePage,
        ReaderLayout.spread => NIc.spread,
        ReaderLayout.scroll => NIc.scroll,
      }),
    );
  }
}

/// 字号下拉。**只有能重排的书才构造它** —— 调用处已经判过了。
class _TypeSizeMenu extends StatelessWidget {
  const _TypeSizeMenu({required this.c});

  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return PopupMenuButton<int>(
      tooltip: '字号',
      position: PopupMenuPosition.under,
      color: t.panel,
      onSelected: (v) => c.setBodySize(c.bodySize + v * 1.0),
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        _item(context, 1, '放大字号', false),
        _item(context, -1, '缩小字号', false),
        const PopupMenuDivider(),
        _item(context, 0, '当前 ${c.bodySize.toStringAsFixed(1)} pt', true),
      ],
      child: const _MenuFace(ic: NIc.typeSize),
    );
  }
}

PopupMenuItem<int> _item(BuildContext context, int value, String label, bool checked) {
  final t = context.tok;
  return PopupMenuItem<int>(
    value: value,
    height: 34,
    child: Row(
      children: <Widget>[
        SizedBox(
          width: 18,
          child: checked ? NIcon(NIc.check, size: 13, color: t.accent2) : null,
        ),
        Text(label, style: TextStyle(fontSize: 12.5, color: t.text)),
      ],
    ),
  );
}

/// 阅读器的偏好开关。
///
/// 只放**影响排版但不动数据**的项：改它们会让页码变，但笔记位置用的是
/// [BookLocator]（章 + 块 + 字偏移），重排之后笔记自己会回到新页上 ——
/// 所以这种「手感」级的选择可以放心交给读者，不必我们替他定。
///
/// PDF 不进这一格：页是固定的，没有可重排的东西，放上去点了没反应比不放更糟。
class _ReaderSettingsMenu extends StatelessWidget {
  const _ReaderSettingsMenu({required this.c});

  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return PopupMenuButton<int>(
      tooltip: '阅读设置',
      position: PopupMenuPosition.under,
      color: t.panel,
      onSelected: (v) {
        if (v == 1) c.setHonorPageBreak(!c.honorPageBreak);
      },
      itemBuilder: (_) => <PopupMenuEntry<int>>[
        PopupMenuItem<int>(
          value: 1,
          height: 46,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 18,
                child: c.honorPageBreak
                    ? NIcon(NIc.check, size: 13, color: t.accent2)
                    : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text('按书里的分页符分页',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                    const SizedBox(height: 2),
                    Text('作者写的 break-before: always 是否生效',
                        style: TextStyle(fontSize: 11, color: t.faint)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
      child: const _MenuFace(ic: NIc.sliders),
    );
  }
}

/// 顶栏里那个「图标 + 可选文字」的小按钮面。
class _MenuFace extends StatefulWidget {
  const _MenuFace({required this.ic, this.label});

  final NIc ic;
  final String? label;

  @override
  State<_MenuFace> createState() => _MenuFaceState();
}

class _MenuFaceState extends State<_MenuFace> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: widget.label == null ? 0 : 9),
        constraints: const BoxConstraints(minWidth: 30),
        decoration: BoxDecoration(
          color: _hover ? t.hover : Colors.transparent,
          borderRadius: NRadius.r7,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            NIcon(widget.ic, size: 15, color: _hover ? t.text : t.muted),
            if (widget.label != null) ...<Widget>[
              const SizedBox(width: 5),
              Text(
                widget.label!,
                style: TextStyle(fontSize: 11.5, color: _hover ? t.text : t.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 阅读器底栏：页码 / 进度条 / 翻页按钮。
///
/// PDF 与 EPUB 完全一致 —— 因为页码、总页数、进度都是 [BookSource] 给的，
/// 而 EPUB 在载入时就把整本排完了，所以它「天生就有页码」。
class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    required this.c,
    required this.layout,
    this.compact = false,
  });

  final ReaderController c;
  final Layout layout;

  /// 窄屏：只留页码与进度，翻页靠手势。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final pct = (c.progress * 100).round();

    return Container(
      height: compact ? 40 : 44,
      decoration: BoxDecoration(
        color: t.chrome,
        border: Border(top: BorderSide(color: t.line)),
      ),
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
      child: Row(
        children: <Widget>[
          if (!compact) ...<Widget>[
            NIconButton(
              ic: NIc.chevDown,
              tooltip: '上一页',
              onTap: c.page > 0 ? c.prev : null,
              size: 28,
            ),
            const SizedBox(width: 2),
          ],
          Text(
            '${c.page + 1}',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text),
          ),
          Text(
            ' / ${c.pageCount}',
            style: TextStyle(fontSize: 12, color: t.faint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _SeekBar(c: c),
          ),
          const SizedBox(width: 12),
          if (!compact) ...<Widget>[
            Text(
              '$pct%',
              style: TextStyle(fontSize: 12, color: t.muted),
            ),
            const SizedBox(width: 6),
            NIconButton(
              ic: NIc.down,
              tooltip: '下一页',
              onTap: c.page < c.pageCount - 1 ? c.next : null,
              size: 28,
            ),
          ] else
            Text('$pct%', style: TextStyle(fontSize: 12, color: t.muted)),
        ],
      ),
    );
  }
}

/// 可拖的进度条。拖动时**不**逐帧跳页（会把渲染打满），松手才跳。
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.c});

  final ReaderController c;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragValue;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final value = _dragValue ?? widget.c.progress;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: LayoutBuilder(
        builder: (context, cons) {
          final w = cons.maxWidth;
          void seek(double dx) {
            final v = (dx / w).clamp(0.0, 1.0);
            setState(() => _dragValue = v);
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              final v = (d.localPosition.dx / w).clamp(0.0, 1.0);
              widget.c.goTo((v * (widget.c.pageCount - 1)).round());
            },
            onHorizontalDragStart: (d) => seek(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => seek(d.localPosition.dx),
            onHorizontalDragEnd: (_) {
              final v = _dragValue;
              setState(() => _dragValue = null);
              if (v != null) widget.c.goTo((v * (widget.c.pageCount - 1)).round());
            },
            child: SizedBox(
              height: 20,
              child: Center(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: <Widget>[
                    Container(
                      height: _hover || _dragValue != null ? 4 : 3,
                      decoration: BoxDecoration(
                        color: t.panel2,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: value.clamp(0.0, 1.0),
                      child: Container(
                        height: _hover || _dragValue != null ? 4 : 3,
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 目录面板。左侧浮出，宽度按屏宽自适应。
///
/// PDF 的目录来自 pdfrx 的 outline，EPUB 的来自 nav.xhtml 或 toc.ncx ——
/// 但在界面这一层，两者都只是 `List<TocEntry>`。
class ReaderTocPanel extends StatefulWidget {
  const ReaderTocPanel({
    super.key,
    required this.c,
    required this.layout,
    required this.onPick,
  });

  final ReaderController c;
  final Layout layout;

  /// 参数是目录里的**下标**，不是条目本身 —— 「当前项」只认一项，需要下标。
  final ValueChanged<int> onPick;

  @override
  State<ReaderTocPanel> createState() => _ReaderTocPanelState();
}

class _ReaderTocPanelState extends State<ReaderTocPanel> {
  /// 目录自带控制器，不借 PrimaryScrollController：目录栏与正文滚动区同时在场，
  /// 谁抢到那个「主」控制器都会让另一条路的手势落到错的区域上。
  final ScrollController _list = ScrollController();

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final c = widget.c;
    final layout = widget.layout;

    final w = layout.isCompact ? math.min(280.0, layout.w * 0.82) : 300.0;

    return SizedBox(
      width: w,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.panel,
          border: Border(right: BorderSide(color: t.line)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              height: 38,
              padding: const EdgeInsets.only(left: 14, right: 6),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: t.line)),
              ),
              child: Row(
                children: <Widget>[
                  NIcon(NIc.toc, size: 15, color: t.muted),
                  const SizedBox(width: 7),
                  Text('目录', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text)),
                  const Spacer(),
                  if (c.tocLoaded)
                    Text('${c.toc.length} 条', style: TextStyle(fontSize: 11, color: t.faint)),
                  const SizedBox(width: 6),
                  NIconButton(ic: NIc.close, tooltip: '收起目录', onTap: c.hideToc, size: 26),
                ],
              ),
            ),
            Expanded(child: _body(t)),
          ],
        ),
      ),
    );
  }

  Widget _body(NoteTokens t) {
    final c = widget.c;
    if (!c.tocLoaded) {
      return Center(
        child: Text('正在读取目录…', style: TextStyle(fontSize: 12, color: t.faint)),
      );
    }
    if (c.toc.isEmpty) {
      return const NEmpty(
        ic: NIc.toc,
        title: '这本书没有目录',
        hint: '有些 PDF 不带书签、有些 EPUB 不带 nav。\n阅读不受影响，用底栏进度条跳转即可。',
      );
    }
    return Scrollbar(
      controller: _list,
      child: ListView.builder(
        controller: _list,
        padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: c.toc.length,
      itemBuilder: (context, i) => _TocRow(
        entry: c.toc[i],
        // 只亮一项。同一页上挂多个书签（章标题＋小节）很常见，按页判定会让
        // 整组一起亮 —— 那就等于没有「当前在哪一节」这个信息。
        current: i == c.tocActive,
        onTap: () => widget.onPick(i),
      ),
      ),
    );
  }
}

class _TocRow extends StatefulWidget {
  const _TocRow({required this.entry, required this.current, required this.onTap});

  final TocEntry entry;
  final bool current;
  final VoidCallback onTap;

  @override
  State<_TocRow> createState() => _TocRowState();
}

class _TocRowState extends State<_TocRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final e = widget.entry;
    final on = widget.current;

    return Semantics(
      button: true,
      selected: on,
      label: e.title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            height: 32,
            padding: EdgeInsets.only(left: 12 + e.level * 13, right: 10),
            color: on ? t.accentSoft : (_hover ? t.hover : Colors.transparent),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: on ? t.accent2 : t.text,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('${e.page + 1}', style: TextStyle(fontSize: 11, color: t.faint)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
