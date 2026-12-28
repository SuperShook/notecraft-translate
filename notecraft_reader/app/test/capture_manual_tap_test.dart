// 按住已落成的留痕框、没拖出面积 ⟹ 抬手仍要选中它（gateUp 语义不许被手动通道吃掉）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('按住已有留痕框不动再抬手 ⟹ 选中（弹卡）', (WidgetTester tester) async {
    final PagedHoldGate gate = PagedHoldGate();
    int crops = 0;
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
                  holdGate: gate,
                  actions: CaptureActions(
                    crop: (Rect r) async {
                      crops++;
                      return Uint8List.fromList(<int>[1]);
                    },
                    addNote: (Uint8List _, Object? __) {},
                    copyImage: (Uint8List _, Object? __) {},
                    ocr: (Uint8List _, Object? __) {},
                    leaveRect: (Rect r, Object? src) => src,
                    pickRect: (Offset local, Object? owned) => CapturedRect(
                      const Rect.fromLTWH(20, 20, 100, 60),
                      stroke: CaptureBoxRef(
                        noteId: 'note-1',
                        page: 0,
                        bookKey: 'book-a',
                        rect: const Rect.fromLTWH(20, 20, 100, 60),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    // 按在留痕框里（非角点），按住走满，再抬手不动。
    final TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    for (int i = 0; i < 17; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(gate.armed, isTrue);
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(crops, 1, reason: '抬手 = 点击选中那条留痕框（pickRect→_showCard→crop）');
  });
}