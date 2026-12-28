// PagedCaptureLayer 的设备归属契约（用户裁定 2026-11-04）：
//   · touch 一类 —— 完全不参与，手指拖页内空白照常滚动；
//   · mouse + stylus 一类 —— 页内空白按下拖拽 = 拉矩形去截图。
// 这两条断言就是「安卓/平板安全」的机器证明：以后谁把手势层改回
// 「不分设备地吃 pan」，这里必红。（上一版护盾就是这么废掉平板拖动的。）
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  // crop 返回 null = 不弹卡（测手势分流用这条；弹卡链路是宿主的事）。
  CaptureActions spy(void Function(Rect)? onCrop) => CaptureActions(
    crop: (Rect r) async { onCrop?.call(r); return null; },
    addNote: (Uint8List _, Object? __) {},
    copyImage: (Uint8List _, Object? __) {},
    ocr: (Uint8List _, Object? __) {},
  );

  Widget harness({
    required bool Function(Offset) blankAt,
    required void Function(Rect) onCrop,
    required ScrollController sc,
    Rect? blankIn,
  }) {
    return MaterialApp(
      home: SingleChildScrollView(
        controller: sc,
        child: SizedBox(
          width: 300,
          height: 1200,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 300,
              height: 200,
              child: Stack(
                children: <Widget>[
                  const ColoredBox(color: Color(0xFFFFFFFF)),
                  Positioned.fill(
                    child: PagedCaptureLayer(
                      blankAt: blankAt,
                      blankIn: blankIn,
                      actions: spy(onCrop),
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

  testWidgets('1. touch 在空白处拖 → 滚动发生、截图不触发', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      blankAt: (Offset _) => true, onCrop: crops.add, sc: sc,
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(400, 120), kind: PointerDeviceKind.touch);
    await tester.pump();
    await g.moveTo(const Offset(400, 40));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(sc.offset, greaterThan(0),
        reason: '手指拖页内空白必须能滚页 —— 平板/手机的命脉');
    expect(crops, isEmpty, reason: 'touch 不该进截图层');
  });

  testWidgets('2. mouse 右下拖 → 矩形到手', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      blankAt: (Offset _) => true, onCrop: crops.add, sc: sc,
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(400, 60), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(460, 130));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, hasLength(1));
    expect(crops[0].width, closeTo(60, 2));
    expect(crops[0].height, closeTo(70, 2));
  });

  // 用户报「只能从左往右从上往下」：上一版把 right/bottom 拿 left/top 当锚，
  // 往回拖塌成一条。这条断言反向拖拽必须同样出矩形。
  testWidgets('3. mouse 左上拖（反向）→ 矩形照样到手', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      blankAt: (Offset _) => true, onCrop: crops.add, sc: sc,
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(460, 130), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(400, 60));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, hasLength(1));
    expect(crops[0].width, closeTo(60, 2));
    expect(crops[0].height, closeTo(70, 2));
    expect(crops[0].left, closeTo(150, 2));
  });

  testWidgets('4. 字上（blankAt=false）→ mouse 拖也不归本层', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      blankAt: (Offset _) => false, onCrop: crops.add, sc: sc,
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(400, 60), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(460, 130));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, isEmpty, reason: '落在字上 → 本层整个不命中，拖选照常');
  });

  testWidgets('5. enabled=false（拿笔/橡皮）→ mouse 空白也不归本层', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(MaterialApp(
      home: SingleChildScrollView(
        controller: sc,
        child: SizedBox(
          width: 300,
          height: 1200,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: PagedCaptureLayer(
                  enabled: false,
                  blankAt: (Offset _) => true,
                  actions: spy(crops.add),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(150, 60), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(210, 130));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, isEmpty, reason: '整层让路时墨层要接空白处的落点');
  });

  // 用户报「忽拦忽不拦」的另一半：纸外按下也去问字表。blankIn 门必须挡住。
  testWidgets('6. 纸外（blankIn 之外）mouse 拖 → 不截图，归滚动', (WidgetTester tester) async {
    final ScrollController sc = ScrollController();
    addTearDown(sc.dispose);
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(MaterialApp(
      home: SingleChildScrollView(
        controller: sc,
        child: SizedBox(
          width: 800,
          height: 1200,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: PagedCaptureLayer(
                  blankAt: (Offset _) => true, // 判据说啥都算空白（纸外也别说拦）
                  blankIn: const Rect.fromLTWH(100, 100, 300, 200),
                  actions: spy(crops.add),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    // 从纸外 (50,50) 起拖：连命中都不算，拖拽归滚动。
    final TestGesture g = await tester.startGesture(
      const Offset(50, 50), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(110, 120));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, isEmpty, reason: '纸外按下不许进截图层');
  });

  // ── 新契约（2026-11-04 用户裁定：点击选中留痕矩形 / 拖动穿透 / 手指选中）──

  CaptureBoxRef boxRef(Rect rect) => CaptureBoxRef(
      noteId: 'note-1', page: 0, bookKey: 'book-a', rect: rect);

  CaptureActions pickSpy({
    required void Function(Rect) onCrop,
    Rect? Function(Offset local)? rectAt,
    CaptureBoxRef Function(Rect rect)? sourceForRect,
  }) {
    return CaptureActions(
      crop: (Rect r) async { onCrop.call(r); return Uint8List.fromList(<int>[0x89, 0x50]); },
      addNote: (Uint8List _, Object? __) {},
      copyImage: (Uint8List _, Object? __) {},
      ocr: (Uint8List _, Object? __) {},
      pickRect: (Offset local, Object? owned) {
        final Rect? r = rectAt?.call(local);
        return r == null
            ? null
            : CapturedRect(
                r,
                stroke: sourceForRect?.call(r),
              );
      },
    );
  }

  Widget pickHarness({
    required CaptureActions actions,
    required bool Function(Offset) blankAt,
    required ScrollController sc,
    String? tapKey,
  }) {
    return MaterialApp(
      home: SingleChildScrollView(
        controller: sc,
        child: SizedBox(
          width: 800,
          height: 1200,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: PagedCaptureLayer(
                  blankAt: blankAt,
                  tapKey: tapKey,
                  blankIn: const Rect.fromLTWH(100, 100, 400, 300),
                  actions: actions,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('下层派发点击（字上本层收不到）经 dispatchTap = 选中该框', (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final ScrollController sc = ScrollController();
    await tester.pumpWidget(pickHarness(
      sc: sc,
      tapKey: 't-dispatch',
      // 全程「字上」：本层 hit=false，Listener 收不到 —— 真机上由 pdfrx
      // onGeneralTap / EPUB 选择层 _onUp 喂 dispatchTap，这里模拟它们。
      blankAt: (Offset _) => false,
      actions: pickSpy(
        onCrop: crops.add,
        rectAt: (Offset p) => const Rect.fromLTWH(200, 200, 100, 60).contains(p)
            ? const Rect.fromLTWH(200, 200, 100, 60)
            : null,
        sourceForRect: boxRef,
      ),
    ));
    // 无蓝框 + 点在矩形上 = 选中
    expect(PagedCaptureLayer.dispatchTap(const Offset(250, 230)), isTrue,
        reason: '派发应被消费');
    await tester.pumpAndSettle();
    expect(crops, hasLength(1), reason: '点击整框命中应触发选中（现裁重开浮窗）');
    // 无蓝框 + 点在矩形外 = 不消费（交回下层清选区等原有语义）
    expect(PagedCaptureLayer.dispatchTap(const Offset(500, 500)), isTrue,
        reason: '已有蓝框：点框外 = 收起，算消费');
    await tester.pumpAndSettle();
    // 收起之后再点框外：没有蓝框、也不在矩形上 = 才真的不消费
    expect(PagedCaptureLayer.dispatchTap(const Offset(500, 500)), isFalse,
        reason: '无蓝框且矩形外不消费');
    PagedCaptureLayer.tapHandlers.clear();
    PagedCaptureLayer.rectAtHandlers.clear();
  });

  testWidgets('矩形内拖动 >6px = 穿透不选中（位移门槛，走的是拖拽语义）', (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final ScrollController sc = ScrollController();
    await tester.pumpWidget(pickHarness(
      sc: sc,
      blankAt: (Offset _) => false, // 字上：capture 不认领拖拽
      actions: pickSpy(
        onCrop: crops.add,
        rectAt: (Offset p) => const Rect.fromLTWH(200, 200, 100, 60).contains(p)
            ? const Rect.fromLTWH(200, 200, 100, 60)
            : null,
      ),
    ));
    final TestGesture g = await tester.startGesture(
      const Offset(250, 230), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(const Offset(290, 250));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, isEmpty, reason: '拖过的抬起=拖选收尾，不得选中矩形');
  });

  testWidgets('touch 轻点留痕矩形 = 也选中（用户裁定：手指也可以选中）', (WidgetTester tester) async {
    final List<Rect> crops = <Rect>[];
    final ScrollController sc = ScrollController();
    await tester.pumpWidget(pickHarness(
      sc: sc,
      blankAt: (Offset _) => true, // 空白态：Listener 收得到点按（本层命中）
      actions: pickSpy(
        onCrop: crops.add,
        rectAt: (Offset p) => const Rect.fromLTWH(200, 200, 100, 60).contains(p)
            ? const Rect.fromLTWH(200, 200, 100, 60)
            : null,
        sourceForRect: boxRef,
      ),
    ));
    final TestGesture g = await tester.startGesture(const Offset(250, 230));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, hasLength(1), reason: '手指点击也走同一选中入口');
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    final TestGesture again = await tester.startGesture(const Offset(250, 230));
    await again.up();
    await tester.pumpAndSettle();
    expect(crops, hasLength(1), reason: '触摸重复点击不重复裁图');
  });

}
