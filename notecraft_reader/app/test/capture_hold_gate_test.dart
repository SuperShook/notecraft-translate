// 蓝框**入口**门槛（用户裁定 2026-11-05 二次修正）的机器证明：
//   按住不动 = 起框；直接拖 = 选字（空白也归选择层，另见 paged_text_selection）。
// 1. 纯函数 dwellProgressAfterTick 的步长/封顶/关闭语义（复用于按住表）；
// 2. 空白按住 500ms 走满 ⟹ 上膛（armed），此后拖拽才起框；
// 3. 没上膛就拖 ⟹ 让位（识别器退出竞技场、表被撤），绝不起框；
// 4. 上膛后抬手不拖 ⟹ 框不出现，表随抬手复位；
// 5. holdMs=0（关闭门槛）⟹ 按下即上膛，回到旧行为；
// 6. 空白判据为假（点在纸外 / 落在框内）⟹ 永不上膛，也不起框。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  group('dwellProgressAfterTick 纯函数', () {
    test('500ms：16 tick 不满、第 17 tick 封顶 1.0', () {
      double p = 0;
      for (int i = 0; i < 16; i++) p = dwellProgressAfterTick(p, 500);
      expect(p, lessThan(1.0));
      p = dwellProgressAfterTick(p, 500);
      expect(p, 1.0);
    });

    test('600ms：与旧硬编码 0.05/tick 逐 tick 等价', () {
      double p = 0;
      for (int i = 0; i < 20; i++) {
        final double old = (p + 0.05).clamp(0.0, 1.0);
        p = dwellProgressAfterTick(p, 600);
        expect(p, old, reason: '第 ${i + 1} tick 不等价');
      }
      expect(p, 1.0);
    });

    test('0 / 负数 = 关闭：永不推进；越过 1.0 夹回 1.0', () {
      expect(dwellProgressAfterTick(0.4, 0), 0.4);
      expect(dwellProgressAfterTick(0.7, -500), 0.7);
      expect(dwellProgressAfterTick(0.99, 300), 1.0);
      expect(dwellProgressAfterTick(1.0, 300), 1.0);
    });
  });

  group('PagedHoldGate', () {
    test('reset 清 armed / progress（origin 保留到下次按下）', () {
      final PagedHoldGate gate = PagedHoldGate();
      gate.armed = true;
      gate.progress.value = 0.6;
      gate.origin = const Offset(3, 4);
      gate.reset();
      expect(gate.armed, isFalse);
      expect(gate.progress.value, 0.0);
    });
  });

  CaptureActions spyActions({void Function(Rect)? onCrop}) {
    return CaptureActions(
      crop: (Rect r) async {
        onCrop?.call(r);
        return Uint8List.fromList(<int>[1, 2, 3]);
      },
      addNote: (Uint8List _, Object? __) {},
      copyImage: (Uint8List _, Object? __) {},
      ocr: (Uint8List _, Object? __) {},
      leaveRect: (Rect r, Object? src) => src,
    );
  }

  Widget harness({
    required CaptureActions actions,
    int holdMs = 500,
    PagedHoldGate? gate,
    bool Function(Offset)? blankAt,
    void Function(Offset global)? onSelectStart,
    void Function(Offset global)? onSelectUpdate,
    void Function(Offset global)? onSelectEnd,
    Offset Function(Offset local)? snapSelectAt,
  }) {
    return MaterialApp(
      home: SizedBox(
        width: 800,
        height: 600,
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
                    blankAt: blankAt ?? (Offset _) => true,
                    blankIn: const Rect.fromLTWH(0, 0, 300, 200),
                    actions: actions,
                    holdMs: holdMs,
                    holdGate: gate,
                    onSelectStart: onSelectStart,
                    onSelectUpdate: onSelectUpdate,
                    onSelectEnd: onSelectEnd,
                    snapSelectAt: snapSelectAt,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 空白按下不动 holdMs 走满（17 tick of 30ms）。
  Future<void> hold(WidgetTester tester, int ticks) async {
    for (int i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  testWidgets('空白按住走满 ⟹ 上膛；此后拖拽才起框（crop 一次）',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 16);
    expect(gate.armed, isFalse, reason: '16 tick 还差一格');
    expect(gate.progress.value, lessThan(1.0));
    await hold(tester, 1);
    expect(gate.armed, isTrue, reason: '第 17 tick 上膛');
    expect(gate.progress.value, 1.0);
    expect(crops, isEmpty, reason: '上膛本身不出框');
    await g.moveTo(tl + const Offset(150, 120));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1), reason: '上膛后拖 = 起框');
    expect(gate.armed, isFalse, reason: '抬手撤表');
  });

  testWidgets('PDF 路：没上膛直接拖 ⟹ 转成拖选（start/update/end 三件都到），不起框',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    final List<Offset> starts = <Offset>[];
    final List<Offset> updates = <Offset>[];
    final List<Offset> ends = <Offset>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
      onSelectStart: starts.add,
      onSelectUpdate: updates.add,
      onSelectEnd: ends.add,
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 5);
    expect(gate.progress.value, greaterThan(0.0), reason: '圈已在走');
    await g.moveTo(tl + const Offset(120, 90));
    await tester.pump();
    expect(starts, hasLength(1), reason: '越过门槛即转成拖选起点');
    expect(gate.progress.value, 0.0, reason: '选字开始 ⟹ 圈当场收摊');
    expect(gate.armed, isFalse);
    await g.moveTo(tl + const Offset(180, 120));
    await tester.pump();
    expect(updates.length, greaterThanOrEqualTo(1), reason: '拖选要跟随');
    await g.up();
    await tester.pump();
    expect(ends, hasLength(1), reason: '抬手 = 拖选收尾');
    expect(crops, isEmpty, reason: '没上膛 ⟹ 一个框都不许起');
    // 全局坐标：层贴在 800×600 顶部居中（300×200），左缘 250。
    expect(starts.single.dx, closeTo(250 + 50, 0.01));
    expect(starts.single.dy, closeTo(40, 0.01));
    expect(ends.single.dx, closeTo(250 + 180, 0.01));
  });

  testWidgets('PDF 路：上膛后拖 ⟹ 不回传选字，照常起框', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    final List<Offset> starts = <Offset>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
      onSelectStart: starts.add,
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 17);
    expect(gate.armed, isTrue);
    await g.moveTo(tl + const Offset(150, 120));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(starts, isEmpty, reason: '上膛 = 蓝框模式，不该再转拖选');
    expect(crops, hasLength(1));
  });

  testWidgets('PDF 路：起点吸附生效（空白按下吸到最近字符，坐标仍是全局）',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Offset> starts = <Offset>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(),
      onSelectStart: starts.add,
      // 吸附口径：局部 +10,+10（宿主那边是按字表算的最近字心）。
      snapSelectAt: (Offset p) => p + const Offset(10, 10),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(tl + const Offset(120, 90));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(starts, hasLength(1));
    expect(starts.single.dx, closeTo(250 + 50 + 10, 0.01), reason: '起点吸附');
    expect(starts.single.dy, closeTo(40 + 10, 0.01));
  });
  testWidgets('没上膛就拖 ⟹ 让位：不起框、表被撤（EPUB 路：无选字回调）', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 5);
    expect(gate.progress.value, greaterThan(0.0), reason: '表已在走');
    await g.moveTo(tl + const Offset(160, 130)); // 一越 6px 立刻让位
    await tester.pump();
    expect(gate.progress.value, 0.0, reason: '让位 = 撤表');
    expect(gate.armed, isFalse);
    await g.up();
    await tester.pump();
    expect(crops, isEmpty, reason: '这一串手势归选择层，截图层不许起框');
  });

  testWidgets('上膛后抬手不拖 ⟹ 不起框，表复位', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(120, 90),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 17);
    expect(gate.armed, isTrue);
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(crops, isEmpty, reason: '没拖出面积，不算截图');
    expect(gate.armed, isFalse);
    expect(gate.progress.value, 0.0);
  });

  testWidgets('holdMs=0（关闭门槛）⟹ 按下即上膛，直接拖照样起框',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      holdMs: 0,
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(30, 30),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(gate.armed, isTrue, reason: '关闭门槛 = 旧行为（按下即起框）');
    await g.moveTo(tl + const Offset(140, 110));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1));
  });

  // 用户裁定 2026-11-05 第四次修正：**按住是「我要起框」的明确意图**，
  // 压在字上/字缝里也该能上膛。旧契约（空白判据为假 ⟹ 永不上膛）就是
  // 「有时候呼不出蓝框」的根因，已废。
  testWidgets('空白判据为假也不挡按住上膛（旧契约已废）', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      blankAt: (Offset _) => false,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await hold(tester, 30);
    expect(gate.armed, isTrue, reason: '非空白按下也起表（按住＝起框意图）');
    await g.moveTo(tl + const Offset(150, 120));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1));
  });

  // 用户裁定 2026-11-05 三次修正：**已经进入文本选中就不要再计时、不要画圈**。
  // 选择层从这里起选时会调用 takenByOther()，截图层那一侧必须当场收摊。
  testWidgets('选择层赢走按下 ⟹ 圈当场归零、走满也不上膛', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(40, 40),
        kind: PointerDeviceKind.mouse);
    await hold(tester, 5);
    expect(gate.progress.value, greaterThan(0.0), reason: '按住途中圈在长');
    gate.takenByOther(); // 选择层：这个按下我从最近一行起选了
    expect(gate.progress.value, 0.0, reason: '圈立刻消失');
    expect(gate.taken, isTrue);
    await hold(tester, 25);
    expect(gate.armed, isFalse, reason: '已经去选字了，不许再上膛去抢画框');
    expect(gate.progress.value, 0.0, reason: '停了就不能再推进');
    await g.up();
    await tester.pump();
    expect(crops, isEmpty);
  });

  testWidgets('taken 只对本串按下有效：下一次按下重新计时、照常上膛',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(
      gate: gate,
      actions: spyActions(onCrop: crops.add),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture a = await tester.startGesture(tl + const Offset(40, 40),
        kind: PointerDeviceKind.mouse);
    gate.takenByOther();
    await hold(tester, 3);
    await a.up();
    await tester.pump();
    expect(gate.armed, isFalse);
    final TestGesture b = await tester.startGesture(tl + const Offset(60, 60),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(gate.taken, isFalse, reason: '新按下重新开赛');
    await hold(tester, 20);
    expect(gate.armed, isTrue, reason: '这一次没人抢，走满上膛');
    await b.moveTo(tl + const Offset(170, 140));
    await tester.pump();
    await b.up();
    await tester.pump();
    expect(crops, hasLength(1));
  });
}
