// 按住拖动中的第一件事：宁可不收敛，也不许把框清掉（插图拖动同样走这条守卫）。
//
// 现场日志（用户 2026-11-06 23:47:14）：
//   DOWN p=495,325 ... inHandle=true
//   PEND-DROP 126x86 src=- drag=true at=..._dismissIfOutside
// ⟹ 宿主按下路径（PagedCaptureLayer.dismissOutside）把把手当成了「点了别处」，
//    连 _pendingSrc 一起清了：蓝框消失一下、图片拖完不落位（源没了）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('按住把手时宿主的 dismissOutside 不许清框；拖完图片照旧提交',
      (WidgetTester tester) async {
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    final List<Rect> commits = <Rect>[];
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 400,
        height: 300,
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
                  holdGate: PagedHoldGate(),
                  actions: CaptureActions(
                    crop: (Rect r) async => Uint8List.fromList(<int>[1]),
                    addNote: (Uint8List _, Object? __) {},
                    copyImage: (Uint8List _, Object? __) {},
                    ocr: (Uint8List _, Object? __) {},
                    leaveRect: (Rect r, Object? src) => src,
                    pickImage: (Offset local, Object? owned) {
                      if (!el.rect.contains(local)) return null;
                      if (owned is ImageRectSource &&
                          identical(owned.token, el)) {
                        return null;
                      }
                      return CapturedRect(el.rect, stroke: ImageRectSource(el));
                    },
                    deleteImage: (Object _) {},
                    imageBytes: (Object _) => Uint8List.fromList(<int>[2]),
                    openImage: (Object _) {},
                    commitImageMove: (Object _, Rect __, Rect r) => commits.add(r),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));

    // 1) 选中这张图
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 2) 按住图体（插图豁免把手，用户 2026-11-07）并让宿主跑一遍它的按下路径
    g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    PagedCaptureLayer.dismissOutside(tl + const Offset(70, 50));
    await tester.pump();

    // 3) 拖 (30,20) 松手：框和图都该按这次位移落账（源不许丢）
    await g.moveBy(const Offset(30, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(commits, hasLength(1), reason: '按住把手不等于点了别处');
    expect(commits.single.left, closeTo(70, 1));
    expect(commits.single.top, closeTo(50, 1));
  });
}
