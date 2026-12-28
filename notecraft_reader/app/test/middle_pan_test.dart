// 中键平移（用户裁定 2026-11-07：「epub下鼠标中键会拖动页面，并且还会留下蓝框。
// pdf下鼠标中键不会拖动页面，还会留下蓝框」⟹ 中键自造 autoscroll：按住中键
// 拖 = 平移页面，EPUB 两档 + PDF 都做；中键不许碰任何既有交互。
//
// 每条「中键不生效」的断言都配一条**反证**（同一序列换成左键必须照旧生效），
// 否则「整层什么都没跑」也能让中键那一条变绿 —— 蓝框当初就是这么漏的。
import 'dart:typed_data';
import 'dart:io';
import 'package:pdfrx/pdfrx.dart';
import 'package:notecraft/hybrid_main.dart' show scrollPdfByPixels;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/reader/paged/middle_pan.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';

const PageSize _paper = PageSize(1000, 1400);

/// 中键那一支的按键位（与 SDK kMiddleMouseButton 同源，别写死数字）。
const int _mid = kMiddleMouseButton;

/// 一次中键拖动（按住 → 移动 → 抬手）。落点必须在舞台内。
Future<void> midDrag(WidgetTester tester, Offset from, Offset to) async {
  final TestGesture g = await tester.startGesture(from,
      kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
  await tester.pump();
  await g.moveTo(to);
  await tester.pump();
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('real PDF MiddlePan adapter pixel delta and frozen gate', (tester) async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await tester.runAsync(() => pdfrxFlutterInitialize());
    final bytes = File('assets/books/real-countries.pdf').readAsBytesSync();
    final document = await tester.runAsync(() => PdfDocument.openData(bytes));
    expect(document, isNotNull);
    final controllers = List.generate(2, (_) => PdfViewerController());
    await tester.pumpWidget(MaterialApp(home: Row(children: [
      for (var i = 0; i < 2; i++) SizedBox(width: 300, height: 300,
        child: PdfViewer(PdfDocumentRefDirect(document!, autoDispose: false), controller: controllers[i],
          params: PdfViewerParams(errorBannerBuilder: (context, error, stack, ref) {
            throw StateError('PDF fixture load: $error');
          }))),
    ])));
    for (var attempt = 0; attempt < 20 && !controllers.every((c) => c.isReady); attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(controllers.every((c) => c.isReady), true);
    final c = controllers[1];
    for (final zoom in <double>[1, 1.5]) {
      await c.goTo(c.calcMatrixFor(c.layout.pageLayouts[0].center, zoom: zoom), duration: Duration.zero);
      await tester.pumpAndSettle();
      Offset point(PdfViewerController ctrl) => ctrl.documentToGlobal(ctrl.layout.pageLayouts[0].center)!;
      final before = point(c); final other = point(controllers[0]);
      MiddlePan.registerPan('real-pdf-slot-1', (d) => scrollPdfByPixels(c, -d,
        enabled: !PagedCaptureLayer.frozenSelected.value));
      MiddlePan.panners['real-pdf-slot-1']!(const Offset(0, -30));
      await tester.pump();
      expect(point(c).dy, closeTo(before.dy - 30, 0.01));
      expect(point(controllers[0]), other);
      final frozen = point(c); PagedCaptureLayer.frozenSelected.value = true;
      MiddlePan.panners['real-pdf-slot-1']!(const Offset(0, -30)); await tester.pump();
      expect(point(c), frozen); PagedCaptureLayer.frozenSelected.value = false;
    }
    MiddlePan.registerPan('real-pdf-slot-1', null);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => document!.dispose());
  });

  tearDown(() {
    // autoscroll 是个持续 ticker：不停掉的话 pumpAndSettle 永远等不到静止
    // （它按定义就是「一直在动」）。每条用例收尾都先停。
    MiddlePan.stopAutoScroll();
    MiddlePan.debugClearMiddle();
    MiddlePan.panners.clear();
  });

  // ── ① 位移通道：累计值与符号 ───────────────────────────────────────────

  testWidgets('① MiddlePan 收中键 down+move：panner 拿到累计位移，符号=内容跟手',
      (WidgetTester tester) async {
    final List<Offset> got = <Offset>[];
    MiddlePan.registerPan('t1', got.add);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: MiddlePan(
            panKey: 't1',
            child: SizedBox(
              width: 300,
              height: 300,
              child: ColoredBox(color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    ));

    // 落点必须在居中那块 300×300 里（屏幕 800×600 ⟹ 盒 = 250..550 / 150..450）。
    final TestGesture g = await tester.startGesture(
        const Offset(400, 300), kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    await g.moveTo(const Offset(430, 300)); // 右 30
    await tester.pump();
    await g.moveTo(const Offset(430, 360)); // 下 60
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    // 每一条增量都送到，方向与手的方向同号（内容跟手 = panner 收到的就是 d）。
    expect(got.length, 2, reason: '两次 move 各喂一条，不许合并不许丢');
    expect(got[0], const Offset(30, 0));
    expect(got[1], const Offset(0, 60));
    double sx = 0, sy = 0;
    for (final Offset o in got) { sx += o.dx; sy += o.dy; }
    expect(sx, 30);
    expect(sy, 60);
    expect(tester.takeException(), isNull);
  });

  testWidgets('①b 进行中光标 = SystemMouseCursors.move，抬手恢复',
      (WidgetTester tester) async {
    MiddlePan.registerPan('t1c', (Offset _) {});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MiddlePan(
          panKey: 't1c',
          child: SizedBox(
            width: 300,
            height: 300,
            child: ColoredBox(color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    ));
    MouseRegion region() => tester.widget<MouseRegion>(
        find.descendant(of: find.byType(MiddlePan), matching: find.byType(MouseRegion)));
    expect(region().cursor, isNot(SystemMouseCursors.move),
        reason: '没按中键之前不许是 move');

    final TestGesture g = await tester.startGesture(
        const Offset(150, 150), kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pumpAndSettle();
    expect(MiddlePan.panning, isTrue, reason: '中键按住 = 平移进行中');
    expect(region().cursor, SystemMouseCursors.move,
        reason: '进行中光标（Flutter 桌面没有原生 autoscroll 光标，用 move 表示）');
    await g.up();
    await tester.pump();
    // 这一下没位移 = 「按一下」⟹ 抬手立了 autoscroll（⑤ 那条的语义）。
    // 本用例只关心「平移态收尾」，所以先把它停掉再断言光标。
    MiddlePan.stopAutoScroll();
    await tester.pumpAndSettle();
    expect(MiddlePan.panning, isFalse, reason: '抬手必须收尾，不然光标永久 move');
    expect(region().cursor, isNot(SystemMouseCursors.move));
    expect(tester.takeException(), isNull);
  });

  // ── ② 左键不许被这条通道吃掉 ───────────────────────────────────────────

  testWidgets('② 左键序列不触发 panner（同一段位移，一条都不许送）',
      (WidgetTester tester) async {
    final List<Offset> got = <Offset>[];
    MiddlePan.registerPan('t2', got.add);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: MiddlePan(
            panKey: 't2',
            child: SizedBox(
              width: 300,
              height: 300,
              child: ColoredBox(color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    ));
    final TestGesture g = await tester.startGesture(
        const Offset(400, 300), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(430, 360));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(got, isEmpty, reason: '左键 = 既有交互，一条平移都不许喂');
    expect(MiddlePan.panning, isFalse);
  });

  testWidgets('②b 右键与笔侧键也不触发（kSecondaryStylusButton 与中键同位）',
      (WidgetTester tester) async {
    final List<Offset> got = <Offset>[];
    MiddlePan.registerPan('t2b', got.add);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: MiddlePan(
            panKey: 't2b',
            child: SizedBox(
              width: 300,
              height: 300,
              child: ColoredBox(color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    ));
    // 右键
    TestGesture g = await tester.startGesture(const Offset(400, 300),
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pump();
    await g.moveTo(const Offset(440, 360));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(got, isEmpty, reason: '右键归右键菜单，不许平移');
    // 笔侧键：0x04 与中键同一个位，但 kind 是 stylus —— 必须靠 kind 挡掉。
    expect(kSecondaryStylusButton, _mid, reason: '前提：两者同位（判据靠 kind）');
    g = await tester.startGesture(const Offset(400, 300),
        kind: PointerDeviceKind.stylus, buttons: _mid);
    await tester.pump();
    await g.moveTo(const Offset(440, 360));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(got, isEmpty, reason: '按住笔侧键拖 = 既有交互，不许变成拖页');
  });

  // ── ③ 截图层：中键不留蓝框、不喂点击判定 ──────────────────────────────

  CaptureActions spy(List<Rect> crops) => CaptureActions(
    crop: (Rect r) async { crops.add(r); return null; },
    addNote: (Uint8List _, Object? __) {},
    copyImage: (Uint8List _, Object? __) {},
    ocr: (Uint8List _, Object? __) {},
  );

  /// 一张 300×200 的纸 + 盖在上面的截图层；外面包 MiddlePan（与宿主挂载一致）。
  Widget capHarness({
    required String panKey,
    required CaptureActions actions,
    required PagedHoldGate gate,
    Rect? Function(Offset, Object?)? pickRect,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: MiddlePan(
            panKey: panKey,
            child: SizedBox(
              width: 300,
              height: 200,
              child: Stack(
                children: <Widget>[
                  const ColoredBox(color: Color(0xFFFFFFFF)),
                  Positioned.fill(
                    child: PagedCaptureLayer(
                      blankAt: (Offset _) => true,
                      blankIn: const Rect.fromLTWH(0, 0, 300, 200),
                      actions: actions,
                      tapKey: 'tap-$panKey',
                      holdMs: 120,
                      holdGate: gate,
                      direct: false,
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

  testWidgets('③ 中键 down+move+up：不留蓝框、不起按住计时、panner 正常收位移',
      (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final List<Offset> pan = <Offset>[];
    final PagedHoldGate gate = PagedHoldGate();
    MiddlePan.registerPan('cap1', pan.add);
    await tester.pumpWidget(capHarness(
      panKey: 'cap1',
      actions: spy(crops),
      gate: gate,
    ));

    final TestGesture g = await tester.startGesture(const Offset(150, 100),
        kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    // 按住超过 holdMs：中键若喂了起表，这里就会 armed 并进蓝框模式。
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(210, 160));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    expect(pan.length, greaterThan(0), reason: '中键得真的在平移（反证）');
    expect(gate.armed, isFalse, reason: '中键不许进入蓝框模式（按住计时不喂）');
    expect(gate.progress.value, 0.0, reason: '计时圈不许多走一格');
    expect(PagedCaptureLayer.probeAt(const Offset(150, 100)), contains('pend=false'),
        reason: '纸上不许留下蓝框：' + PagedCaptureLayer.probeAt(const Offset(150, 100)));
    expect(crops, isEmpty, reason: '中键不许起截图');
    expect(tester.takeException(), isNull);
  });

  testWidgets('③b 反证：同一序列换成左键 → 按住计时上膛、蓝框照旧起',
      (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final List<Offset> pan = <Offset>[];
    final PagedHoldGate gate = PagedHoldGate();
    MiddlePan.registerPan('cap2', pan.add);
    await tester.pumpWidget(capHarness(
      panKey: 'cap2',
      actions: spy(crops),
      gate: gate,
    ));

    final TestGesture g = await tester.startGesture(const Offset(150, 100),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(210, 160));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    expect(pan, isEmpty, reason: '左键不许喂平移通道');
    expect(gate.armed || crops.isNotEmpty, isTrue,
        reason: '左键按住再拖 = 起框截图，这条既有交互一字没改');
    expect(crops, hasLength(1), reason: '60×60 的框要落账');
    expect(crops[0].width, closeTo(60, 3));
    expect(crops[0].height, closeTo(60, 3));
  });

  testWidgets('③c 中键纯点击不喂 gateUp；同一点左键照旧选中留痕框（反证）',
      (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final PagedHoldGate gate = PagedHoldGate();
    final Rect box = const Rect.fromLTWH(40, 40, 80, 40);
    final CapturedRect hit = CapturedRect(box);
    MiddlePan.registerPan('cap3', (Offset _) {});
    await tester.pumpWidget(capHarness(
      panKey: 'cap3',
      actions: CaptureActions(
        crop: (Rect r) async { crops.add(r); return null; },
        addNote: (Uint8List _, Object? __) {},
        copyImage: (Uint8List _, Object? __) {},
        ocr: (Uint8List _, Object? __) {},
        // 点里有一块已留痕的框：gateUp 命中它会把它选成 _pending（蓝框）。
        pickRect: (Offset p, Object? owned) => box.contains(p) ? hit : null,
      ),
      gate: gate,
    ));

    // 中键点进框里：不许选中。
    TestGesture g = await tester.startGesture(const Offset(60, 55),
        kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    await g.up();
    await tester.pump();
    // 中键纯点击 = 「按一下」⟹ 立了 autoscroll（持续 ticker，pumpAndSettle 等不到
    // 静止）。本用例只关心「没喂 gateUp」，先停掉再断言。
    MiddlePan.stopAutoScroll();
    await tester.pumpAndSettle();
    expect(PagedCaptureLayer.probeAt(const Offset(60, 55)), contains('pend=false'),
        reason: '中键点框不许喂 gateUp：'
            + PagedCaptureLayer.probeAt(const Offset(60, 55)));

    // 反证：同一点换成左键 = 选中那块框。
    g = await tester.startGesture(const Offset(60, 55),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(PagedCaptureLayer.probeAt(const Offset(60, 55)), contains('pend=true'),
        reason: '左键点框的既有语义没被改坏：'
            + PagedCaptureLayer.probeAt(const Offset(60, 55)));
    expect(tester.takeException(), isNull);
  });

  // ── ④ 两档 EPUB：位移符号 + 不被 IV 抢成双倍 ──────────────────────────

  Widget scrollHarness(String panKey) => MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 800,
        height: 600,
        child: MiddlePan(
          panKey: panKey,
          child: PagedScrollStage(
            paper: _paper,
            zoom: 0.2, // 行高 = 1400×0.2 = 280：纸带远高过 600 的视口
            pageCount: 40,
            twoUp: false,
            currentPage: 0,
            panKey: panKey,
            pageAt: (int page) => SizedBox(
              key: ValueKey<String>('row-$page'),
              width: 200,
              height: 280,
              child: ColoredBox(color: const Color(0xFFFFFFFF)),
            ),
            onPage: (int _) {},
          ),
        ),
      ),
    ),
  );

  // ── ⑤ 出墨工具下让路（enabled = false）─────────────────────────────────

  testWidgets('⑤ enabled=false：中键既不喂 panner 也不认领竞技场（笔行为不改）',
      (WidgetTester tester) async {
    final List<Offset> got = <Offset>[];
    MiddlePan.registerPan('t5', got.add);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: MiddlePan(
            panKey: 't5',
            enabled: false,
            child: SizedBox(
              width: 300,
              height: 300,
              child: ColoredBox(color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ),
    ));
    await midDrag(tester, const Offset(400, 300), const Offset(440, 360));
    expect(got, isEmpty, reason: '关掉后一条位移都不许喂');
    expect(MiddlePan.panning, isFalse, reason: '关掉后进行中记号也不许立（光标归原层）');
  });


  testWidgets('④ 连续档：中键拖动 = 内容跟手，1:1 且只有一条通道',
      (WidgetTester tester) async {
    await tester.pumpWidget(scrollHarness('sc1'));
    await tester.pumpAndSettle();
    Rect row() => tester.getRect(find.byKey(const ValueKey<String>('row-0')));
    // 纸带顶部：_off 已经贴在夹取边界附近，先往上抓一大段离开边界，
    // 再反方向量 1:1 —— 在边界上量会把「夹住了」误读成「符号错了」。
    await midDrag(tester, const Offset(400, 300), const Offset(400, 100));
    final Rect anchor = row();
    await midDrag(tester, const Offset(400, 300), const Offset(400, 400));
    final double dy = row().top - anchor.top;
    // 符号：手往下 100 ⇒ 纸往下 100（内容跟手）。
    expect(dy, closeTo(100, 1.5),
        reason: '内容跟手（实测 ${dy.toStringAsFixed(1)}）');
    // 双倍 = 两条平移通道同时在跑（MiddlePan + IV 自己的 scale 识别器）。
    expect(dy, lessThan(150.0),
        reason: '中键平移只许一条通道；双倍速度说明 IV 没被挡在竞技场外');
    expect(tester.takeException(), isNull);
  });

  testWidgets('④b 连续档：横向没有位移余量时夹住不动（不许乱抖）',
      (WidgetTester tester) async {
    await tester.pumpWidget(scrollHarness('sc2'));
    await tester.pumpAndSettle();
    Rect row() => tester.getRect(find.byKey(const ValueKey<String>('row-0')));
    final Rect a = row();
    // 纸带比视口窄 ⟹ 横向本来就没有可平移的量：必须原地不动，不许抖。
    await midDrag(tester, const Offset(400, 300), const Offset(650, 300));
    expect((row().left - a.left).abs(), lessThan(1.0),
        reason: '无位移余量时夹取要把它按住（实测 ${(row().left - a.left)}）');
    expect(tester.takeException(), isNull);
  });

  testWidgets('④c 一屏档：中键拖动 = 内容跟手（滚轮的反向），且 build 注册 / dispose 摘除',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 600,
          child: MiddlePan(
            panKey: 'pg1',
            child: PagedPageStage(
              panKey: 'pg1',
              child: SizedBox(
                key: const ValueKey<String>('pg-paper'),
                width: 400,
                height: 3000,
                child: const ColoredBox(color: Color(0xFF00FF00)),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(MiddlePan.panners.containsKey('pg1'), isTrue,
        reason: 'build 时必须注册（与 tapHandlers 同范式）');
    Rect paper() =>
        tester.getRect(find.byKey(const ValueKey<String>('pg-paper')));

    final double t0 = paper().top;
    // 往上拖 200 = 抓纸向上 = 往下看 = 纸顶滚出视口（内容与滚轮同向）。
    await midDrag(tester, const Offset(450, 300), const Offset(450, 100));
    expect(paper().top - t0, closeTo(-200, 1.5),
        reason: '内容跟手：手往上 200 ⇒ 纸往上 200（实测 ${(paper().top - t0)}）');

    final double t1 = paper().top;
    await midDrag(tester, const Offset(450, 300), const Offset(450, 400));
    expect(paper().top - t1, closeTo(100, 1.5),
        reason: '反向也一样跟手（实测 ${(paper().top - t1)}）');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(MiddlePan.panners.containsKey('pg1'), isFalse,
        reason: 'dispose 必须摘除，否则换书后旧道还在被喂');
    expect(tester.takeException(), isNull);
  });

  // ── ⑤ 按一下 = autoscroll（用户 2026-11-07 第二轮修正）─────────────────
  //
  // 「按一下是 autoscroll，中键按住是你现在的拖动」—— 两者必须分得开：
  // 位移 ≤ kMiddleTapSlop 判「按一下」⟹ 抬手立 autoscroll；超过就只当平移。

  testWidgets('⑤ 按一下中键（不拖）= 立 autoscroll，显示自绘光标',
      (WidgetTester tester) async {
    MiddlePan.registerPan('t5', (Offset _) {});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MiddlePan(
          panKey: 't5',
          child: SizedBox(
            width: 300,
            height: 300,
            child: ColoredBox(color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    ));
    MouseRegion region() => tester.widget<MouseRegion>(find.descendant(
        of: find.byType(MiddlePan), matching: find.byType(MouseRegion)));
    expect(MiddlePan.autoScrolling, isFalse);

    // 按下 → 抬手，中间不动（手抖 1px 以内仍算「按一下」）。
    final TestGesture g = await tester.startGesture(
        const Offset(150, 150), kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    await g.moveTo(const Offset(151, 150));
    await tester.pump();
    await g.up();
    await tester.pump();

    expect(MiddlePan.autoScrolling, isTrue,
        reason: '按一下中键 = autoscroll（Windows 同款手感）');
    // 系统光标藏起来（none），由MiddleAutoScrollCursorPainter自绘圆环和四向箭头。
    expect(region().cursor, SystemMouseCursors.none,
        reason: 'autoscroll 进行中：系统光标藏起来，改由自绘光标显示');
    expect(
        find.descendant(
            of: find.byType(MiddlePan),
            matching: find.byType(CustomPaint)),
        findsWidgets,
        reason: '自绘光标必须真的挂上去');

    // 再按一下中键 = 停（中键是开关）。
    final TestGesture g2 = await tester.startGesture(
        const Offset(150, 150), kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    await g2.up();
    await tester.pump();
    expect(MiddlePan.autoScrolling, isFalse, reason: '再按一下必须停');
    expect(region().cursor, isNot(SystemMouseCursors.none),
        reason: '停掉后系统光标必须还回来');
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑤b 按住拖（超过 slop）= 只平移，抬手不立 autoscroll',
      (WidgetTester tester) async {
    final List<Offset> got = <Offset>[];
    MiddlePan.registerPan('t5b', got.add);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MiddlePan(
          panKey: 't5b',
          child: SizedBox(
            width: 300,
            height: 300,
            child: ColoredBox(color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    ));

    final TestGesture g = await tester.startGesture(
        const Offset(150, 150), kind: PointerDeviceKind.mouse, buttons: _mid);
    await tester.pump();
    await g.moveTo(const Offset(200, 150)); // 50 > slop
    await tester.pump();
    await g.up();
    await tester.pump();

    expect(got, isNotEmpty, reason: '拖动必须喂 panner');
    expect(MiddlePan.autoScrolling, isFalse,
        reason: '拖过就不是「按一下」，不许立 autoscroll');
    expect(tester.takeException(), isNull);
  });

  // ⑤c 用纯函数钉方向与速度曲线：ticker 那条路在 widget 测试里要伪造鼠标
  // hover 序列（MouseTracker 对 addPointer/removePointer 的配对有断言），
  // 而真正要守的不变量是「方向对不对、速度有没有上下限」—— 那是纯算术。
  test('⑤c autoscroll 方向：鼠标在锚点下方 ⟹ 内容上移（panner 收负 dy）', () {
    const Offset anchor = Offset(150, 150);
    final Offset down = middleAutoScrollStep(
        anchor: anchor, cursor: const Offset(150, 250), dtSeconds: 1 / 60);
    expect(down.dy, lessThan(0),
        reason: '鼠标在锚点下方 = 页面往下滚 = 内容上移（负 dy），实测 ${down.dy}');
    expect(down.dx.abs(), lessThan(0.001), reason: '纯竖直偏移不该有横向分量');

    final Offset up = middleAutoScrollStep(
        anchor: anchor, cursor: const Offset(150, 50), dtSeconds: 1 / 60);
    expect(up.dy, greaterThan(0), reason: '鼠标在锚点上方 = 页面往上滚 = 内容下移');

    final Offset right = middleAutoScrollStep(
        anchor: anchor, cursor: const Offset(250, 150), dtSeconds: 1 / 60);
    expect(right.dx, lessThan(0), reason: '鼠标在锚点右侧 = 页面往右滚 = 内容左移');
  });

  test('⑤d autoscroll 速度：锚点上不动、距离越远越快、有上下限、坏 dt 不出步', () {
    const Offset anchor = Offset(150, 150);
    // 鼠标还在锚点上（<1px）：不动 —— Windows 同款，否则点一下页面就自己跑
    expect(
        middleAutoScrollStep(
            anchor: anchor, cursor: const Offset(150.4, 150), dtSeconds: 1 / 60),
        Offset.zero);
    // 坏 dt：首帧 / 掉帧 / 挂起超过 250ms 一律不出步（免得跳一大段）
    expect(
        middleAutoScrollStep(
            anchor: anchor, cursor: const Offset(150, 250), dtSeconds: 0),
        Offset.zero);
    expect(
        middleAutoScrollStep(
            anchor: anchor, cursor: const Offset(150, 250), dtSeconds: 0.5),
        Offset.zero);

    // 每秒速度 = 一帧位移 / dt（dt 必须 ≤ 0.25，否则按「掉帧」返回零步）
    const double dt = 0.1;
    double speedAt(double dy) => middleAutoScrollStep(
            anchor: anchor, cursor: Offset(150, 150 + dy), dtSeconds: dt)
        .distance /
        dt;
    // 距离越远越快（单调）
    expect(speedAt(40), greaterThan(speedAt(20)));
    expect(speedAt(80), greaterThan(speedAt(40)));
    // 下限：贴着锚点也给一点速度（否则用户以为坏了）
    expect(speedAt(2), greaterThanOrEqualTo(kMiddleAutoScrollMinPxPerSec - 0.001));
    // 上限：点角落不会飞出去
    expect(speedAt(5000), lessThanOrEqualTo(kMiddleAutoScrollMaxPxPerSec + 0.001));
  });
}