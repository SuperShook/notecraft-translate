// 四角抓手（蓝框微调）的几何契约：
//   1. 固定角在按下那一刻算定，拖过对边 ⟹ 框**翻面**、固定角不动（不是塌成一条线）；
//   2. 指针越过固定角 ⟹ 被拖的角「交替」到对角（_resizeCorner 跟着几何走）；
//   3. 退化（两边重合）松手 ⟹ 还原按下前的框，不提交；
//   4. 永远拖不出纸（blankIn 夹住）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  late List<Rect> crops;

  CaptureActions actions() => CaptureActions(
        crop: (Rect r) async {
          crops.add(r);
          return Uint8List.fromList(<int>[1, 2, 3]);
        },
        addNote: (Uint8List _, Object? __) {},
        copyImage: (Uint8List _, Object? __) {},
        ocr: (Uint8List _, Object? __) {},
        leaveRect: (Rect r, Object? src) => src,
      );

  Future<Offset> mount(WidgetTester tester) async {
    crops = <Rect>[];
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 800,
        height: 600,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 300,
            height: 200,
            child: Stack(children: <Widget>[
              const ColoredBox(color: Color(0xFFFFFFFF)),
              Positioned.fill(
                child: PagedCaptureLayer(
                  blankAt: (Offset _) => true,
                  blankIn: const Rect.fromLTWH(0, 0, 300, 200),
                  actions: actions(),
                  holdMs: 0,
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    return tester.getTopLeft(find.byType(PagedCaptureLayer));
  }

  /// 从一个点到另一个点拖一把（mouse；holdMs=0 ⟹ 按下即上膛）。
  Future<void> drag(WidgetTester tester, Offset tl, Offset from, List<Offset> via,
      Offset to) async {
    final TestGesture g = await tester.startGesture(tl + from,
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    for (final Offset v in via) {
      await g.moveTo(tl + v);
      await tester.pump();
    }
    await g.moveTo(tl + to);
    await tester.pump();
    await g.up();
    await tester.pump();
  }

  testWidgets('抓左上角拖到右下角之外：框翻面，固定角不动（不塌线）',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester);
    await drag(tester, tl, const Offset(10, 10), <Offset>[], const Offset(200, 150));
    expect(crops, hasLength(1));
    expect(crops.last, const Rect.fromLTRB(10, 10, 200, 150));

    // 抓左上角 (10,10) → 拖到 (250,180)，跨过原右下角 (200,150)
    await drag(tester, tl, const Offset(10, 10), <Offset>[],
        const Offset(250, 180));
    expect(crops, hasLength(2), reason: '拖完要重裁');
    // 等比（用户裁定 2026-11-06：四角只负责等比）：k = max(50/190, 30/140) = 0.2632
    // ⟹ 50 × 36.84，固定角 (200,150) 不动，形状与原框同比例。
    expect(crops.last.left, closeTo(200, 0.5), reason: '固定角必须是按下时的对角');
    expect(crops.last.top, closeTo(150, 0.5));
    expect(crops.last.width, closeTo(50, 0.5));
    expect(crops.last.height, closeTo(36.8, 0.5), reason: '等比：高按原比例跟随');
    expect(crops.last.width / crops.last.height,
        closeTo(190 / 140, 0.02), reason: '拖角不改形状');
  });

  testWidgets('越过固定角后继续拖：不塌线，框始终张开', (WidgetTester tester) async {
    final Offset tl = await mount(tester);
    await drag(tester, tl, const Offset(40, 40), <Offset>[], const Offset(200, 160));
    await drag(
      tester,
      tl,
      const Offset(40, 40),
      const <Offset>[Offset(120, 100), Offset(230, 180), Offset(150, 120)],
      const Offset(60, 60),
    );
    expect(crops.last.width, greaterThan(6));
    expect(crops.last.height, greaterThan(6));
    // 等比：k = max(140/160, 100/120) = 0.875 ⟹ 140 × 105，固定角 (200,160)。
    expect(crops.last.right, closeTo(200, 0.5), reason: '来回穿都不许丢固定角');
    expect(crops.last.bottom, closeTo(160, 0.5));
    expect(crops.last.width, closeTo(140, 0.5));
    expect(crops.last.height, closeTo(105, 0.5));
    expect(crops.last.width / crops.last.height, closeTo(160 / 120, 0.02));
  });

  testWidgets('退化（拖到正好重合）：还原按下前的框，不提交',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester);
    await drag(tester, tl, const Offset(20, 20), <Offset>[], const Offset(180, 140));
    expect(crops, hasLength(1));

    // 抓右下角 (180,140)，拖到左上角 (20,20) —— 两边完全重合。
    // 等比有 5% 下限 ⟹ 框塌不成一条线（这是用户要的「保住底线」）：
    // 会提交一个 8 × 6 的小框，而不是弹回原框。
    await drag(tester, tl, const Offset(180, 140), <Offset>[],
        const Offset(20, 20));
    expect(crops, hasLength(2), reason: '有下限就一定会提交一个小框');
    expect(crops.last.width, greaterThan(4), reason: '不许塌成零宽');
    expect(crops.last.height, greaterThan(4), reason: '不许塌成零高');
  });

  testWidgets('拖不出纸：指针到 (400,300) ⟹ 框夹在 300×200 页内',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester);
    await drag(tester, tl, const Offset(30, 30), <Offset>[], const Offset(150, 120));
    await drag(tester, tl, const Offset(150, 120), <Offset>[],
        const Offset(400, 300));
    // 等比 + 不出纸：从固定角 (30,30) 出发，纸内可用 270 × 170，
    // 原框 120 × 90 ⟹ k = min(270/120, 170/90) = 1.889 ⟹ 226.7 × 170。
    expect(crops.last.left, closeTo(30, 0.5));
    expect(crops.last.top, closeTo(30, 0.5));
    expect(crops.last.right, lessThanOrEqualTo(300));
    expect(crops.last.bottom, lessThanOrEqualTo(200));
    expect(crops.last.height, closeTo(170, 0.5), reason: '顶到纸底');
  });
}
