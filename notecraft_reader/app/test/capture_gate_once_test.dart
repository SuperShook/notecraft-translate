// 一次按下只许判一次点击（用户 2026-11-06：看门与截图层两条路都走 gateUp，
// 日志实证 DECIDE 每次按下打 2~3 遍）。幂等闸按**指针号**记账：谁先到谁判，
// 同一指针后到的让路；换了指针（新的一击）重新开放。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

Widget harness(void Function(Rect) onCrop) => MaterialApp(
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
                  onCrop(r);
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
);

void main() {
  testWidgets('同一轮按下重复派发只判一次；下一次按下重新判', (tester) async {
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(crops.add));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final Offset inside = tl + const Offset(70, 50);

    // 生产里这两次派发**同在一次指针抬起之内**（宿主 gate 与本层 _onUp），
    // 相隔微秒；所以这里也必须紧挨着调用，中间插 pump 就不是同一次了。
    final bool first = PagedCaptureLayer.dispatchTap(inside, pointer: 1);
    final bool second = PagedCaptureLayer.dispatchTap(inside, pointer: 1);
    expect(first, isTrue, reason: '第一次判定弹卡');
    expect(second, isFalse, reason: '同一次按下的重复派发不消费');
    await tester.pump();
    await tester.pump();
    expect(crops, hasLength(1), reason: '不许双弹卡/双裁图');

    // 新的一击（真的按下一次 + 真实时间）：重新开放判定，这一条框已是当前框
    // ⟹ 判成 keep（不重裁，但必须**被判定过**）。
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    expect(PagedCaptureLayer.dispatchTap(inside, pointer: 1), isTrue,
        reason: '过了去重窗口 = 新的一击，重新判一次');
    await tester.pump();
    await tester.pump();
    expect(crops, hasLength(1), reason: 'keep：同一条框已选中，不重裁');
  });

  testWidgets('真实手势：down/up 一对只判一次', (tester) async {
    final List<Rect> crops = <Rect>[];
    await tester.pumpWidget(harness(crops.add));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(crops, hasLength(1),
        reason: '一次按下抬起只判一次（层内 _onUp 与看门同账）');
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    final TestGesture again = await tester.startGesture(
        tl + const Offset(70, 50), kind: PointerDeviceKind.mouse);
    await again.up();
    await tester.pumpAndSettle();
    expect(crops, hasLength(1), reason: '重复点击复用首次裁图，不重复裁图');
  });
}
