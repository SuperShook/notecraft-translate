// 弹窗选字的惰性态与抓手（用户 2026-11-08：「弹窗里选字没有惰性态和手柄，
// 但浮窗正常出现」）。
//
// 关键事实：pendingRects / pendingEnds / handleColor 都是
// PagedPaperSelectionLayer **自己的参数**，不需要接宿主 —— 传进去就有。
// 这条测试钉住「弹窗确实传了」。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/table_standalone.dart' show PinnedPageWindow;
import 'package:notecraft/reader/paged/paged_text_selection.dart'
    show PagedMark;
import 'package:notecraft/reader/shell/shell_chrome.dart' show ReaderPalette;

void main() {
  test('源码守卫：弹窗把 pendingRects / pendingEnds / handleColor 传给选字层', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(
      src.contains('pendingRects: _selPaperRects'),
      isTrue,
      reason: 'pendingRects 要**纸张坐标**（选字层自己乘倍率）',
    );
    expect(
      src.contains('pendingEnds: _selEnds'),
      isTrue,
      reason: '端点不传的话拖蓝点会回弹',
    );
    expect(
      src.contains('handleColor: widget.handleColor'),
      isTrue,
      reason: '手柄色必须与阅读页同一个值（c.accent），不是 selectedColor',
    );
    expect(src.contains('handlePaper: widget.handlePaper'), isTrue);
    expect(
      src.contains('onLazyEdgeChanged:'),
      isTrue,
      reason: '拖蓝点改边界要落回弹窗自己的选区',
    );
    expect(src.contains('_selEnds = PagedEnds('), isTrue, reason: '建立选区时也要记端点');
  });

  test('源码守卫：弹窗必须传 holdGate（否则空白不认领 ⟹ 闪一下就没了）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(
      src.contains('final PagedHoldGate _holdGate = PagedHoldGate();'),
      isTrue,
    );
    expect(
      src.contains('holdGate: _holdGate,'),
      isTrue,
      reason: '_claims 的空白认领判据是 gesture && gate != null && !gate.armed',
    );
  });

  test('源码守卫：弹窗要画标记层（否则高亮看不见）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(
      src.contains('PagedMarkPainter('),
      isTrue,
      reason: '高亮落进笔记但弹窗从没画过标记层',
    );
    expect(src.contains('page: widget.pageIndex,'), isTrue);
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String settings = File('lib/reader/settings/global_settings.dart')
        .readAsStringSync();
    expect(host.contains('marks: _marksOf(pane),'), isTrue);
  });

  test('源码守卫：链接落点提示按矩形存，不靠 href 匹配', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(
      host.contains('_linkFlashRect[slot]'),
      isTrue,
      reason: '正文 ⇄ 注解两边 href 不同，匹配永远为空',
    );
    // 文字回查不许覆盖块级精确页号（那是「注释回跳差一页」的真凶）。
    final String lay2 = File('lib/legacy/epub_engine/epub_layout.dart')
        .readAsStringSync();
    expect(
      lay2.contains('if (anchorPages.containsKey(a)) continue;'),
      isTrue,
      reason: '块级精确页号优先，文字回查只补缺',
    );
    expect(host.contains('void _scheduleLinkFlash('), isTrue);
    final String layout = File('lib/legacy/epub_engine/epub_layout.dart')
        .readAsStringSync();
    // 旧做法（文字回查覆盖页号后作废 top）已被「精确页号优先」取代 ——
    // 根因是覆盖本身，不是 top 没作废。
    expect(
      layout.contains('if (anchorPages.containsKey(a)) continue;'),
      isTrue,
    );
  });

  testWidgets('source page point roundtrips through crop/zoom/resize matrix', (
    tester,
  ) async {
    final TransformationController tx = TransformationController();
    final GlobalKey pageKey = GlobalKey();
    addTearDown(tx.dispose);
    const Rect crop = Rect.fromLTWH(42, 46, 300, 320);
    const Offset sourcePoint = Offset(250, 340);
    Future<void> pump(Size viewport, double scale) async {
      tx.value = Matrix4.identity()
        ..translate(-crop.left * scale, -crop.top * scale)
        ..scale(scale);
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: viewport,
              child: ClipRect(
                child: Transform(
                  alignment: Alignment.topLeft,
                  transform: tx.value,
                  child: SizedBox(key: pageKey, width: 420, height: 630),
                ),
              ),
            ),
          ),
        ),
      );
      final RenderBox page =
          pageKey.currentContext!.findRenderObject()! as RenderBox;
      final Offset global = page.localToGlobal(sourcePoint);
      final Offset back = page.globalToLocal(global);
      expect(back.dx, closeTo(sourcePoint.dx, 0.01));
      expect(back.dy, closeTo(sourcePoint.dy, 0.01));
    }

    await pump(const Size(560, 440), 0.7);
    await pump(const Size(560, 440), 1.35);
    await pump(const Size(740, 520), 1.35);
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(src.contains('return box.localToGlobal(paper);'), isTrue);
    expect(src.contains('box.localToGlobal(paper * _viewScale)'), isFalse);
    expect(src.contains('final LaidOutPage laid = realPage;'), isTrue);
    expect(src.contains('_SinglePageBook(_paper, widget.pageIndex)'), isTrue);
  });

  test('源码守卫：跳转落点要补页上边距（正文区坐标 → 纸张坐标）', () {
    final String stage = File('lib/reader/paged/paged_stage.dart')
        .readAsStringSync();
    expect(stage.contains('final double contentOriginY;'), isTrue);
    // **新契约（R42 重构）**：换算只允许在 `lib/reader/epub/epub_viewport.dart`
    // 一处；舞台不许再手写这条公式，否则又会分叉成"开书退一页/进退双书跑页"。
    final String vp = File('lib/reader/epub/epub_viewport.dart')
        .readAsStringSync();
    expect(
      vp.contains('(anchorPaperY + contentOriginY) * zoom'),
      isTrue,
      reason: '锚点 y 是正文区坐标，换算里必须补页上边距',
    );
    expect(
      stage.contains('EpubViewport('),
      isTrue,
      reason: '跳页/首帧/上报都必须走 EpubViewport 这一个换算',
    );
    expect(
      stage.contains(
        '((widget.jumpPaperY ?? 0) + widget.contentOriginY) * widget.zoom',
      ),
      isFalse,
      reason: '舞台里不许再出现手写换算',
    );
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(
      RegExp(r'contentOriginY:\s*\(_epubOf\(pane\)\s*\?\?\s*_epubBook\)')
          .hasMatch(host),
      isTrue,
    );
    expect(
      RegExp(r'_epubJumpPaperY\[slot\]\s*=\s*null;').hasMatch(host),
      isTrue,
      reason: '落点提示清除时归零该格的一次性跳页偏移',
    );
  });

  test('源码守卫：弹窗不新造控件（蓝底/手柄/浮窗全复用选字层）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    // 用户 2026-11-08：「我们的控件也能复用不用你瞎做新的」。
    expect(
      src.contains('class _TableSelPainter'),
      isFalse,
      reason: '蓝底由选字层的 PagedMarkHandlesPainter 画，不该自造',
    );
    expect(src.contains('PagedPaperSelectionLayer('), isTrue);
    expect(src.contains('SelectionToolbar('), isTrue);
    expect(src.contains('PagedMarkPainter('), isTrue);
    // 点已有标记 = 选中它（弹窗自己管，宿主的锚点要量阅读页）
    expect(src.contains('PagedMark? _selMark;'), isTrue);
    expect(src.contains('selectedMark: _selMark,'), isTrue);
    // 点空白收起
    expect(src.contains('onPress:'), isTrue, reason: '退出走 onPress（与阅读页同一条路）');
    // 浮窗夹取用 Stack 实际尺寸
    // 浮窗挂在 Overlay 上（高于弹窗），用全局坐标 + 整屏 bounds。
    expect(
      src.contains('Widget _toolbarOverlay()'),
      isTrue,
      reason: '浮窗是高于弹窗的显示层，不该放在弹窗 Stack 里被裁剪',
    );
    expect(src.contains('_toolbarOverlay(),'), isTrue);
    expect(src.contains('Offset? _selAnchorGlobal;'), isTrue);
  });

  test('源码守卫：段落跨页时 blockTops 必须作废（否则落点偏一页）', () {
    final String layout = File('lib/legacy/epub_engine/epub_layout.dart')
        .readAsStringSync();
    // 段落跨页时 top 要改成新页的内容起点（含本块 border/padding inset），
    // 不能置 -1 或沿用旧页 y —— 否则锚点没有 top / 落点偏一页。
    expect(
      layout.contains('blockTops[blockIndex] = insets.top;'),
      isTrue,
      reason: '跨页后 top 取新页内容起点，不能置 -1',
    );
  });

  test('源码守卫：source-page表格选择按block/char anchor重算', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String layout = File('lib/legacy/epub_engine/epub_layout.dart')
        .readAsStringSync();
    final String selection = File('lib/reader/paged/paged_selection.dart')
        .readAsStringSync();
    expect(
      host.contains('PagedTextHit? resolveCell(PagedTextHit hit)'),
      isTrue,
    );
    expect(host.contains('pagedSelect(laid, page, from, to)'), isTrue);
    expect(layout.contains('blockCharOffset: cell.blockCharOffset'), isTrue);
    expect(selection.contains('blockStart: item.blockCharOffset'), isTrue);
    expect(selection.contains('blockEnd: item.blockCharOffset'), isTrue);
    expect(selection.contains('line.start'), isTrue);
    expect(selection.contains('line.end'), isTrue);
  });

  test('源码守卫：点笔记外任意地方退出（走 onPress，不是垫底层）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    // 约定：点除此笔记外的任意地方都退出。阅读页走 onPress + PagedPressTarget，
    // 弹窗必须同一条路 —— 垫底 GestureDetector 会被表格盖住，收不到。
    expect(src.contains('onPress:'), isTrue);
    expect(src.contains('PagedPressTarget t'), isTrue);
    expect(src.contains('PagedPressTarget'), isTrue);
    expect(src.contains('.handle'), isTrue);
    expect(src.contains('.selection'), isTrue);
    expect(src.contains('.mark'), isTrue);
  });

  test('源码守卫：弹窗支持涂鸦（复用 PagedInkLayer，按真实页号存）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(src.contains('PagedInkLayer('), isTrue, reason: '与阅读页同一个墨层组件，不新造');
    expect(
      src.contains('pageIndex: widget.pageIndex,'),
      isTrue,
      reason: '墨迹按真实页号存，才能落回正文',
    );
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(
      host.contains('inkCtl: _ink,'),
      isTrue,
      reason: '同一份 InkController（撤销栈也共用）',
    );
  });

  test('源码守卫：多选按source page字符锚点重算真实页字区', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(host.contains('blockCharOffset: offset'), isTrue);
    expect(host.contains('pagedSelect(laid, page, from, to)'), isTrue);
    expect(host.contains('if (from == null || to == null) return;'), isTrue);
    final String layout = File('lib/legacy/epub_engine/epub_layout.dart')
        .readAsStringSync();
    expect(layout.contains('blockCharOffset: cell.blockCharOffset'), isTrue);
    expect(layout.contains('blockIndex: blockIndex'), isTrue);
  });

  test('源码守卫：弹窗有笔迹工具栏（否则涂鸦进不去）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    // 用户 2026-11-08：「我根本没法调出来笔迹工具来测试，图片弹窗那边有个
    // 小笔迹工具栏供我测试的」。
    expect(src.contains('Widget _inkBar()'), isTrue);
    expect(src.contains("Key('table-ink-pen')"), isTrue);
    expect(src.contains("Key('table-ink-eraser')"), isTrue);
    expect(src.contains('void _toggleInk({required bool eraser})'), isTrue);
    // 互斥：涂鸦模式下选字层让开、墨层才收事件
    expect(src.contains('!_inkMode'), isTrue);
    expect(src.contains('pointerDevices: _inkMode'), isTrue);
  });

  test('源码守卫：格子rect作为source-page crop，不重复转换items', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(host.contains('table.x + laid.contentOrigin.dx'), isTrue);
    expect(host.contains('table.y + laid.contentOrigin.dy'), isTrue);
    expect(src.contains('cropRect: cropRect'), isTrue);
    expect(src.contains('return box.localToGlobal(paper);'), isTrue);
    expect(src.contains('box.localToGlobal(paper * _viewScale)'), isFalse);
  });

  test('源码守卫：两个弹窗的 InteractiveViewer 都要 constrained: false', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    // constrained: true 时 IV 只会在「纸被压进视口」那一小块里缩放，
    // 纸比视口大就缩不动（用户 2026-11-08：「缩放和拖拽都做不利索」）。
    final int n = 'constrained: false,'.allMatches(src).length;
    expect(n, greaterThanOrEqualTo(2), reason: '模态弹窗与 pin 浮窗都要（实测 $n 处）');
  });

  test('源码守卫：Dialog 自己透明（否则后面多一块矩形）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(
      src.contains('backgroundColor: Colors.transparent,'),
      isTrue,
      reason: 'Dialog 的 backgroundColor 会铺满整个可用区域',
    );
  });

  test('源码守卫：表格弹窗压暗有开关', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String settings = File('lib/reader/settings/global_settings.dart')
        .readAsStringSync();
    expect(host.contains('bool _tableDialogDim = true;'), isTrue);
    expect(host.contains('barrierDim: _tableDialogDim ? 0.4 : 0.0,'), isTrue);
    // 存盘键搬到 GlobalSettings.toJson()（L41）。
    expect(settings.contains("'tableDialogDim': tableDialogDim,"), isTrue);
  });

  test('源码守卫：pin 成非模态浮窗（能边看边标记正文）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    // 用户 2026-11-08：「栏目上给一个 pin 图标把它 pin 住然后拖到一边不碍事的
    // 地方边看边继续阅读做正文标记的」。
    expect(src.contains("Key('table-standalone-pin')"), isTrue);
    // 用户 2026-11-24：「泛化用一套」—— 类名从 PinnedTableWindow 改成
    // PinnedPageWindow（表格 / 图片共用），语义不变。
    expect(
      src.contains('class PinnedPageWindow extends StatefulWidget'),
      isTrue,
    );
    expect(
      src.contains('final void Function(Offset delta) onMove;'),
      isTrue,
      reason: '浮窗要能拖',
    );
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(
      host.contains('OverlayEntry? _pinnedTable;'),
      isTrue,
      reason: 'showDialog 是模态的（有全屏遮罩），必须换 OverlayEntry',
    );
    expect(host.contains('void _pinTableDialog({'), isTrue);
    expect(host.contains('ov.insert(entry);'), isTrue);
  });

  test('源码守卫：弹窗不要投影（浅色背景上就是一块灰矩形）', () {
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(
      src.contains('blurRadius: 24'),
      isFalse,
      reason: '用户 2026-11-08：「弹窗后面那块矩形你直接删了不就完了？」',
    );
  });

  test('源码守卫：跳转落点提示有开关', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(host.contains('bool _linkFlashOn = true;'), isTrue);
    expect(host.contains('if (_linkFlashOn) _scheduleLinkFlash('), isTrue);
    // 存盘键搬到 GlobalSettings.toJson()（L41）。
    final String settings = File('lib/reader/settings/global_settings.dart')
        .readAsStringSync();
    expect(settings.contains("'linkFlashOn': linkFlashOn,"), isTrue);
  });

  test('源码守卫：弹窗手柄颜色与阅读页同一个值（c.accent）', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(
      host.contains('handleColor: _c.accent,'),
      isTrue,
      reason: '以前弹窗传 selectedColor（蓝），阅读页是 accent（琥珀）',
    );
    final String src = File('lib/reader/table_standalone.dart')
        .readAsStringSync();
    expect(src.contains('handleColor: widget.handleColor,'), isTrue);
    expect(
      src.contains('handleColor: widget.selectedColor'),
      isFalse,
      reason: '不许再用 selectedColor 当手柄色',
    );
  });

  test('源码守卫：合并多根树里别的书的笔记不许参与本页绘制与命中', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(host.contains('bool _noteBelongsHere('), isTrue);
    expect(host.contains("nid.startsWith(bookIdFor(bookKey) + '/')"), isTrue);
    // 四个入口：按 rel 找笔记、图片命中、captureBoxesFor 绘制、几何回查。
    final int uses = 'if (!_noteBelongsHere('.allMatches(host).length;
    expect(uses, greaterThanOrEqualTo(3));
    expect(
      host.contains("if (bookKey != null && !_noteBelongsHere(n.id, bookKey))"),
      isTrue,
    );
  });
  test('源码守卫：非当前书的笔记框一律不画（另一本书的框串不过来）', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final int start = host.indexOf('List<CaptureBox> _captureBoxesFor(');
    expect(start, greaterThan(0));
    final String body = host.substring(start, start + 1600);
    expect(body.contains('BOX-KEY-MISMATCH'), isTrue);
    expect(
      body.contains('return const <CaptureBox>[];'),
      isTrue,
      reason: 'bookKey 与 _dataKey 不一致时必须直接返回空，否则空 bookKey 的旧笔记会串书',
    );
  });

  test('源码守卫：弹窗笔记页号改写成真实页（否则高亮跑到第一页）', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(host.contains('pageIndex: index,'), isTrue);
    expect(host.contains('_onPagedSelectionFromTable('), isTrue);
    expect(
      host.contains(
        'final LaidOutPage? laid = (_epubOf(pane) ?? _epubBook)?.laidOutAt(page)',
      ),
      isTrue,
    );
  });

  test('note font step persists and rebuilds the pinned overlay', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    // 浮窗自己的按钮与设置面板共用同一步进函数。
    expect(
      host.contains('onNotePopupFontStep: _stepNotePopupFontSize'),
      isTrue,
    );
    // 重建通知只有一处：在步进函数里，任何入口改字号都会刷新已开的浮窗。
    expect(host.contains('_pinnedNote?.markNeedsBuild();'), isTrue);
  });

  testWidgets(
    'note popup uses finite scroll viewport, font controls, and no ink tools',
    (tester) async {
      final List<double> steps = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PinnedPageWindow(
                paper: const Size(320, 240),
                content: const SingleChildScrollView(
                  child: SizedBox(height: 900, child: Text('annotation note')),
                ),
                scrollable: true,
                title: '注释',
                background: Colors.white,
                ink: Colors.black,
                palette: const ReaderPalette(false),
                pageIndex: 0,
                marks: const <PagedMark>[],
                selectedColor: Colors.blue,
                handleColor: Colors.amber,
                handlePaper: null,
                inkCtl: null,
                inkPane: 1,
                inkBookKey: '',
                inkColor: Colors.black,
                inkWidth: 2,
                inkEraserRadius: 12,
                onMove: (_) {},
                onClose: () {},
                onPinToggle: () {},
                notePopupFontSize: 13.5,
                onNotePopupFontStep: steps.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byType(SingleChildScrollView), findsWidgets);
      expect(find.byKey(const Key('note-popup-font-smaller')), findsOneWidget);
      expect(find.byKey(const Key('note-popup-font-larger')), findsOneWidget);
      expect(find.byKey(const Key('pinned-window-pin')), findsOneWidget);
      expect(find.byKey(const Key('pinned-table-ink-pen')), findsNothing);
      expect(find.byKey(const Key('pinned-table-ink-eraser')), findsNothing);
      await tester.tap(find.byKey(const Key('note-popup-font-larger')));
      expect(steps, <double>[1]);
      await tester.tap(find.byKey(const Key('pinned-table-close')));
      await tester.pumpAndSettle();
    },
  );
}
