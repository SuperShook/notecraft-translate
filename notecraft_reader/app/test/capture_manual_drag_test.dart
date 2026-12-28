// 手动拖框通道（用户 2026-11-05：按住上膛后拖，蓝框随机呼不出来）。
//
// 根因不是门槛，是竞技场的输赢：日志里 HOLD arm 之后紧跟
// HOLD rejected by-other armed=true —— 上膛成功但 pdfrx 页层的 pan 先
// accept，本层识别器判负，于是没人拿移动事件画框；谁先 accept 与手速有关，
// 所以现象随机。修法：上膛那一刻起用 Listener 旁听的 move 自己画。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  late List<Rect> crops;
  late List<Offset> selStarts;

  Future<Offset> mount(WidgetTester tester, {PagedHoldGate? gate}) async {
    crops = <Rect>[];
    selStarts = <Offset>[];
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
                  holdMs: 500,
                  holdGate: gate ?? PagedHoldGate(),
                  // PDF 路：识别器没上膛也进场（forwardWhenUnarmed），
                  // 正是竞技场上最容易被抢走的那条路。
                  onSelectStart: (Offset g) => selStarts.add(g),
                  onSelectUpdate: (Offset _) {},
                  onSelectEnd: (Offset _) {},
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

  Future<void> holdStill(WidgetTester tester, int ticks) async {
    for (int i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  testWidgets('PDF 路：在字上按住走满再拖 出蓝框，且不转成选字',
      (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    final Offset tl = await mount(tester, gate: gate);
    final TestGesture g = await tester.startGesture(tl + const Offset(60, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await holdStill(tester, 17); // 500ms 走满
    expect(gate.armed, isTrue);
    await g.moveTo(tl + const Offset(170, 120));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(selStarts, isEmpty, reason: '上膛之后拖不许再转成选字');
    expect(crops, hasLength(1), reason: '手动通道必须把框画出来');
    expect(crops.first, const Rect.fromLTRB(60, 50, 170, 120));
  });

  testWidgets('按住后只动 2px 就抬手 不出框（不是截图）',
      (WidgetTester tester) async {
    final Offset tl = await mount(tester);
    final TestGesture g = await tester.startGesture(tl + const Offset(80, 60),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await holdStill(tester, 17);
    await g.moveTo(tl + const Offset(82, 61));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(crops, isEmpty);
  });
}