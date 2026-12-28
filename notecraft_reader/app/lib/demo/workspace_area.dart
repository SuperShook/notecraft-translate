// Notecraft · 工作区
//
// 照 design/48-工作区.png 与 design/screens9、10 还原：
//   * 左：大纲树（工作区的结构）
//   * 中：无限画布，上面是一堆「框」（= 人为父节点区域）
//   * 右上：说明卡「工作区怎么来的」
//   * 连接线：虚线表示「引用/来源」，实线表示「归属」
//   * 右下角：画布工具条
//   * 第 60 张稿的规则：连接线锚点「连批注接批注 / 连笔记接笔记」
//   * 第 61 张稿的规则：删除节点 → 连接线变两个断点
//
// 现状：静态演示数据，未接真实存储（见 demo_tag.dart）—— 画布 / 框 / 关系网连线 /
// 大纲树全是 area_data.dart 里的常量，标题旁挂着 NDemoTag 说明这件事。

import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import 'area_data.dart';
import 'demo_tag.dart';
import 'tokens.dart';
import 'widgets.dart';

class WorkspaceArea extends StatefulWidget {
  const WorkspaceArea({super.key});

  @override
  State<WorkspaceArea> createState() => _WorkspaceAreaState();
}

class _WorkspaceAreaState extends State<WorkspaceArea> {
  int _sel = 0;

  /// compact 档下左栏是覆盖式面板，默认收起。
  /// 390px 的手机屏上如果常驻 200px 左栏，画布只剩 190px，等于没法用。
  bool _treeOpen = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        // 档位一律从 Layout.of 取，别在这里另立一套宽度判断
        final Layout l = Layout.of(c);

        if (l.isCompact) {
          return Stack(
            children: <Widget>[
              Positioned.fill(child: _canvas(l, compact: true)),
              if (_treeOpen) ...<Widget>[
                // 点空白处收起
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => setState(() => _treeOpen = false),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.26),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 240,
                  child: _LeftTree(
                    sel: _sel,
                    onSel: (int i) => setState(() => _sel = i),
                  ),
                ),
              ],
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 左：工作区列表 + 大纲
            SizedBox(
              width: l.isExpanded ? 236 : 200,
              child: _LeftTree(
                sel: _sel,
                onSel: (int i) => setState(() => _sel = i),
              ),
            ),
            Expanded(child: _canvas(l)),
          ],
        );
      },
    );
  }

  /// 画布区：画布本身 + 浮在上面的说明卡、工具条、来源标题。
  Widget _canvas(Layout l, {bool compact = false}) {
    final t = context.tok;
    const double inset = 18;

    return Stack(
      children: <Widget>[
        // 顶部让出 30：说明行（inset=18 + 一行 11.5px 字）与画布上第一个节点
        // （area_data.dart 的 y=22）本来会叠在一起。让整个画布下移，节点坐标
        // 与连线端点都在 _Canvas 自己的坐标系里，一起动，不需要逐条改。
        const Positioned.fill(top: 30, child: _Canvas()),
        // 右上：说明卡。窄屏上这张卡会盖掉大半个画布，
        // 跟复习区右栏统计同一个判断——放不下就不是必需信息。
        // ignore: prefer_const_constructors —— top/right 是运行时 inset，
        // Positioned 整体不能 const；child 那一层已经 const 过了。
        if (!compact)
          // ignore: prefer_const_constructors
          Positioned(
            top: inset,
            right: inset,
            width: 250,
            child: const _HowItWorksCard(),
          ),
        // 右下：画布工具条
        const Positioned(
          left: inset,
          bottom: inset,
          child: _CanvasToolbar(),
        ),
        // 左上角：compact 档把左栏收成带文字的入口按钮（光一个图标不够好认）
        if (compact)
          Positioned(
            left: 12,
            top: 12,
            right: 12,
            child: Row(
              children: <Widget>[
                NPillButton(
                  label: '工作区',
                  ic: NIc.layer,
                  tooltip: _treeOpen ? '收起工作区与大纲' : '展开工作区与大纲',
                  onTap: () => setState(() => _treeOpen = !_treeOpen),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '从「草纸」提纯',
                    style: TextStyle(fontSize: 11.5, color: t.faint),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                // 窄屏放不下整枚胶囊：700 宽实测这行会挤（左侧按钮与说明文字压在一起、
                // 胶囊还被裁成「演…」）。compact 档只留一个小圆点，说法全在 tooltip 里；
                // 宽屏与复习区仍是完整的 NDemoTag。
                Tooltip(
                  message: kDemoTipWorkspace,
                  child: NDot(t.faint, size: 7),
                ),
              ],
            ),
          )
        else
          Positioned(
            left: inset,
            top: inset,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '工作区 · 从「草纸」提纯',
                  style: TextStyle(fontSize: 11.5, color: t.faint),
                ),
                const SizedBox(width: 8),
                const NDemoTag(tip: kDemoTipWorkspace),
              ],
            ),
          ),
      ],
    );
  }
}

// ── 左栏：工作区 + 大纲树 ───────────────────────────────────────
class _LeftTree extends StatelessWidget {
  const _LeftTree({required this.sel, required this.onSel});

  final int sel;
  final ValueChanged<int> onSel;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(right: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: <Widget>[
                Text(
                  '工作区',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const Spacer(),
                const NIconButton(ic: NIc.plus, tooltip: '新建工作区', size: 24),
              ],
            ),
          ),
          for (int i = 0; i < kWorkSpaces.length; i++)
            _WsRow(ws: kWorkSpaces[i], on: i == sel, onTap: () => onSel(i)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
            child: Text(
              '大纲',
              style: TextStyle(
                fontSize: 10.5,
                color: t.faint,
                letterSpacing: 0.4,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 12),
              children: const <Widget>[
                _OutRow(0, '建国史', null, group: true),
                _OutRow(1, '建党前夜', 1),
                _OutRow(2, '政治协商会议', 2),
                _OutRow(2, '三年内战时间线', 3),
                _OutRow(1, '制度依据', 5),
                _OutRow(2, '代行人大职权', 6),
                _OutRow(1, '关键论断', 8),
                _OutRow(2, '纪念碑碑文（图片）', 9),
                _OutRow(2, '手写指导草稿', 9),
                _OutRow(2, '待查证', 9),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WsRow extends StatefulWidget {
  const _WsRow({required this.ws, required this.on, required this.onTap});

  final WorkSpace ws;
  final bool on;
  final VoidCallback onTap;

  @override
  State<_WsRow> createState() => _WsRowState();
}

class _WsRowState extends State<_WsRow> {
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
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: widget.on
                ? t.accentSoft
                : (_hover ? t.hover : Colors.transparent),
            borderRadius: NRadius.r8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: widget.ws.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      widget.ws.name,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: widget.on ? t.accent2 : t.text,
                        fontWeight: widget.on
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                '${widget.ws.nodes} 个分支 · ${widget.ws.sources} 个元素',
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OutRow extends StatelessWidget {
  const _OutRow(this.level, this.title, this.page, {this.group = false});

  final int level;
  final String title;
  final int? page;
  final bool group;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Padding(
      padding: EdgeInsets.fromLTRB(10 + level * 14.0, 4, 10, 4),
      child: Row(
        children: <Widget>[
          NIcon(
            group ? NIc.folder : NIc.book,
            size: 12,
            color: group ? t.accent : t.faint,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12,
                color: group ? t.text : t.muted,
                fontWeight: group ? FontWeight.w600 : FontWeight.w400,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (page != null)
            Text('$page', style: TextStyle(fontSize: 10, color: t.faint)),
        ],
      ),
    );
  }
}

// ── 画布 ────────────────────────────────────────────────────────
class _Canvas extends StatelessWidget {
  const _Canvas();

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      color: t.canvas,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: 1400,
          height: 1000,
          child: Stack(
            children: <Widget>[
              // 连接线（先画线，框盖在上面）
              Positioned.fill(child: CustomPaint(painter: _LinkPainter(t))),
              for (final n in kWorkNodes)
                Positioned(left: n.x, top: n.y, width: n.w, child: _Node(n)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 连接线：虚线 = 引用/来源关系，实线 = 归属。
/// 稿子第 61 张的规则：删掉节点后，线要断开成两个端点，而不是连到别处。
class _LinkPainter extends CustomPainter {
  _LinkPainter(this.t);

  final NoteTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    void dashLine(Offset a, Offset c, Color col) {
      const double dash = 6, gap = 4;
      final Path path = Path()
        ..moveTo(a.dx, a.dy)
        ..cubicTo(a.dx, (a.dy + c.dy) / 2, c.dx, (a.dy + c.dy) / 2, c.dx, c.dy);
      final Paint p = Paint()
        ..color = col
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;

      for (final PathMetric m in path.computeMetrics()) {
        double d = 0;
        while (d < m.length) {
          final double end = (d + dash).clamp(0, m.length);
          canvas.drawPath(m.extractPath(d, end), p);
          d = end + gap;
        }
      }
      // 两端小圆点（锚点）
      final Paint dot = Paint()..color = col;
      canvas.drawCircle(a, 2, dot);
      canvas.drawCircle(c, 2, dot);
    }

    // 建国史 → 关键论断
    dashLine(
      const Offset(244, 70),
      const Offset(430, 210),
      t.accent.withValues(alpha: 0.75),
    );
    // 待查证 → 论点 A 组
    dashLine(
      const Offset(238, 380),
      const Offset(430, 300),
      t.violet.withValues(alpha: 0.65),
    );
    // 我的观点 → 论点 A 组（向上）
    dashLine(
      const Offset(244, 250),
      const Offset(500, 286),
      t.teal.withValues(alpha: 0.55),
    );
  }

  @override
  bool shouldRepaint(covariant _LinkPainter old) => old.t != t;
}

/// 一个「框」= 人为父节点区域。
class _Node extends StatelessWidget {
  const _Node(this.n);

  final WorkNode n;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final dashed = n.style == WorkNodeStyle.dashed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // 标题行：小方块 + 标题 + 元素数
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: n.color,
                  borderRadius: const BorderRadius.all(Radius.circular(2)),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                n.title,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${n.count} 个元素',
                style: TextStyle(fontSize: 10, color: t.faint),
              ),
            ],
          ),
        ),
        // 框体
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.paper.withValues(
              alpha: t == NoteTokens.dark ? 0.06 : 0.92,
            ),
            border: Border.all(
              color: dashed
                  ? n.color.withValues(alpha: 0.7)
                  : n.color.withValues(alpha: 0.55),
              width: dashed ? 1.4 : 1,
            ),
            borderRadius: NRadius.r8,
            boxShadow: NShadow.sh1,
          ),
          child: _body(context),
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final t = context.tok;
    switch (n.kind) {
      case WorkItemKind.timeline:
        return Row(
          children: <Widget>[
            for (int i = 0; i < 3; i++) ...<Widget>[
              if (i > 0)
                Expanded(
                  child: Container(
                    height: 1.4,
                    color: t.line2,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                ),
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: n.color.withValues(alpha: 0.85),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        );
      case WorkItemKind.quote:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: t.accentSoft,
            borderRadius: NRadius.r5,
          ),
          child: Text(
            n.items.isEmpty ? '' : n.items.first,
            style: TextStyle(fontSize: 11, color: t.text, height: 1.45),
          ),
        );
      case WorkItemKind.group:
        return Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: t.panel2,
                      borderRadius: NRadius.r6,
                      border: Border.all(color: t.line2),
                    ),
                    alignment: Alignment.center,
                    child: NIcon(NIc.frame, size: 16, color: t.faint),
                  ),
                  const SizedBox(height: 6),
                  Text('纪念碑碑文', style: TextStyle(fontSize: 11, color: t.text)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: t.panel2,
                      borderRadius: NRadius.r6,
                      border: Border.all(color: t.line2),
                    ),
                    alignment: Alignment.center,
                    child: CustomPaint(
                      size: const Size(56, 18),
                      painter: _InkSample(t.ink),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('手写指导', style: TextStyle(fontSize: 11, color: t.text)),
                ],
              ),
            ),
          ],
        );
      case WorkItemKind.audio:
        return Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                NIcon(NIc.play, size: 13, color: t.accent),
                const SizedBox(width: 6),
                Text(
                  '录音 · 03:12',
                  style: TextStyle(fontSize: 11, color: t.text),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                for (int i = 0; i < 14; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    child: Container(
                      height: 6 + (i % 5) * 4.0,
                      decoration: BoxDecoration(
                        color: t.accent.withValues(alpha: 0.55),
                        borderRadius: NRadius.r5,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      case WorkItemKind.ink:
        return Container(
          height: 40,
          alignment: Alignment.center,
          child: CustomPaint(
            size: const Size(120, 24),
            painter: _InkSample(t.ink),
          ),
        );
      case WorkItemKind.image:
        return Container(
          height: 46,
          decoration: BoxDecoration(
            color: t.panel2,
            borderRadius: NRadius.r6,
            border: Border.all(color: t.line2),
          ),
          alignment: Alignment.center,
          child: NIcon(NIc.frame, size: 16, color: t.faint),
        );
      case WorkItemKind.text:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final s in n.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      margin: const EdgeInsets.only(top: 5),
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: n.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        s,
                        style: TextStyle(
                          fontSize: 11,
                          color: t.text,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
    }
  }
}

/// 手写笔迹示意（工作区里「手写指导」那一格的波浪线）。
class _InkSample extends CustomPainter {
  _InkSample(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()..moveTo(0, size.height * 0.62);
    final double step = size.width / 4;
    path.cubicTo(
      step * 0.6,
      size.height * 0.05,
      step * 1.2,
      size.height * 1.05,
      step * 1.8,
      size.height * 0.5,
    );
    path.cubicTo(
      step * 2.4,
      size.height * 0.0,
      step * 3.0,
      size.height * 0.9,
      size.width,
      size.height * 0.35,
    );
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant _InkSample old) => old.color != color;
}

// ── 右上说明卡 ──────────────────────────────────────────────────
class _HowItWorksCard extends StatelessWidget {
  const _HowItWorksCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    const List<String> steps = <String>[
      '在草稿纸里随便放手写/粘东西',
      '挑出真正有用的，推进工作区',
      '在这里把它们分组、嵌套',
      '导出成 Markdown / 文档 / 脑图',
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r12,
        boxShadow: NShadow.sh1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '工作区怎么来的',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: t.text,
            ),
          ),
          const SizedBox(height: 9),
          for (int i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 15,
                    height: 15,
                    decoration: BoxDecoration(
                      color: t.panel2,
                      borderRadius: NRadius.r5,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 9,
                        color: t.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      steps[i],
                      style: TextStyle(
                        fontSize: 11,
                        color: t.muted,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: t.tealSoft,
              borderRadius: NRadius.r5,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: t.teal,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '草稿纸 = 原料',
                  style: TextStyle(fontSize: 10.5, color: t.text),
                ),
                const Spacer(),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: t.accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '工作区 = 成品',
                  style: TextStyle(fontSize: 10.5, color: t.text),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── 画布工具条 ──────────────────────────────────────────────────
class _CanvasToolbar extends StatelessWidget {
  const _CanvasToolbar();

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r9,
        boxShadow: NShadow.sh2,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: t.panel2,
              borderRadius: NRadius.r5,
            ),
            alignment: Alignment.center,
            child: NIcon(NIc.frame, size: 13, color: t.muted),
          ),
          const NIconButton(ic: NIc.brain, tooltip: '新建关系网', size: 26),
          const NIconButton(ic: NIc.pen, tooltip: '手写', size: 26),
          const NIconButton(ic: NIc.card, tooltip: '插入卡片', size: 26),
          const NIconButton(ic: NIc.share, tooltip: '连接', size: 26),
          const NIconButton(ic: NIc.tag, tooltip: '标签', size: 26),
          const NIconButton(ic: NIc.eye, tooltip: '预览', size: 26),
          const NIconButton(ic: NIc.grid, tooltip: '整理布局', size: 26),
          const NIconButton(ic: NIc.more, tooltip: '更多', size: 26),
        ],
      ),
    );
  }
}
