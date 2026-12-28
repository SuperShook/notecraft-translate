// 蓝框入口的两条补充契约（用户 2026-11-05）：
//   1. 按住门槛只在「纸内」判 —— 压在字上/字缝里也能按住上膛、拖出蓝框
//      （旧判据要求按下点是空白 ⟹ 那些地方按多久都呼不出框）；
//   2. 蓝框（含新拉的）永远被夹在页面内。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  late List<Rect> crops;

  Future<Offset> mount(WidgetTester tester,
      {bool blank = true, int holdMs = 500}) async {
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
                  blankAt: (Offset _) => blank,
                  blankIn: const Rect.fromLTWH(0, 0, 300, 200),
                  holdMs: holdMs,
                  holdGate: PagedHoldGate(),
                  actions: CaptureActions(
                    crop: (Rect r) async {
                      crops.add(r);
                      return Uint8List.fromList(<int>[1, 2, 3]);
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
    return tester.getTopLeft(find.byType(PagedCaptureLayer));
  }

  testWidgets('压在字上（blankAt=false）按住走满 ⟹ 上膛，继续拖就出蓝框',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester, blank: false);
    final TestGesture g = await tester.startGesture(tl + const Offset(80, 60),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    for (int i = 0; i < 17; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(crops, isEmpty, reason: '只是按住，还没拖');
    await g.moveTo(tl + const Offset(180, 130));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1), reason: '按住之后拖 = 起框（哪怕按在字上）');
    expect(crops.last.topLeft, const Offset(80, 60), reason: '起点是按下点');
  });

  testWidgets('新拉的蓝框夹在纸内：拖到 (400,300) ⟹ 框停在 300×200',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester, holdMs: 0);
    final TestGesture g = await tester.startGesture(tl + const Offset(20, 20),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(tl + const Offset(400, 300));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, hasLength(1));
    expect(crops.last, const Rect.fromLTRB(20, 20, 300, 200));
  });
}
