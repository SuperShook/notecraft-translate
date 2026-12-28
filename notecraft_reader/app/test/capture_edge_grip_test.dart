// 任意边拖拽（用户 2026-11-06：抓住蓝框/矩形的任意一边都能拖）。
// 规则：边 = 只动那一条边，另外三条不许漂；边拖不出纸；边附近角优先（角=对角固定）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  late List<Rect> crops;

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
                  holdMs: 0,
                  holdGate: PagedHoldGate(),
                  actions: CaptureActions(
                    crop: (Rect r) async {
                      crops.add(r);
                      return Uint8List.fromList(<int>[1]);
                    },
                    addNote: (Uint8List _, Object? __) {},
                    copyImage: (Uint8List _, Object? __) {},
                    ocr: (Uint8List _, Object? __) {},
                    leaveRect: (Rect r, Object? src) => src,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    // 先拉一个框 (50,40)-(200,140)
    final TestGesture g = await tester.startGesture(tl + const Offset(50, 40),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(tl + const Offset(200, 140));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1));
    return tl;
  }

  Future<void> grab(WidgetTester tester, Offset tl, Offset from, Offset to) async {
    final TestGesture g = await tester.startGesture(tl + from,
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(tl + to);
    await tester.pump();
    await g.up();
    await tester.pump();
  }

  testWidgets('抓上边往下拖：只有 top 动', (tester) async {
    final Offset tl = await mount(tester);
    await grab(tester, tl, const Offset(120, 40), const Offset(120, 70));
    expect(crops.last, const Rect.fromLTRB(50, 70, 200, 140));
  });

  testWidgets('抓下边往上拖：只有 bottom 动', (tester) async {
    final Offset tl = await mount(tester);
    await grab(tester, tl, const Offset(120, 140), const Offset(120, 100));
    expect(crops.last, const Rect.fromLTRB(50, 40, 200, 100));
  });

  testWidgets('抓左边往右拖：只有 left 动', (tester) async {
    final Offset tl = await mount(tester);
    await grab(tester, tl, const Offset(50, 90), const Offset(80, 90));
    expect(crops.last, const Rect.fromLTRB(80, 40, 200, 140));
  });

  testWidgets('抓右边往左拖：只有 right 动', (tester) async {
    final Offset tl = await mount(tester);
    await grab(tester, tl, const Offset(200, 90), const Offset(160, 90));
    expect(crops.last, const Rect.fromLTRB(50, 40, 160, 140));
  });

  testWidgets('边拖不出纸：下边拖到 y=400 夹在 200', (tester) async {
    final Offset tl = await mount(tester);
    await grab(tester, tl, const Offset(120, 140), const Offset(120, 400));
    expect(crops.last, const Rect.fromLTRB(50, 40, 200, 200));
  });
}
