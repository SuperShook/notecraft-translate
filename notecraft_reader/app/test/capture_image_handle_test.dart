// 插图也有把手（用户 2026-11-07：「插入图片的把手给我加回来啊？啥时候我让你把把手
// 删掉了？」）。把手几何与框共用：框底 +14..+28，宽度 (w*0.3).clamp(44,120)。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('选中插图后按把手拖动 = commitImageMove 一次（不是缩放）', (tester) async {
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    final List<Rect> moves = <Rect>[];
    final List<Rect> resizes = <Rect>[];
    Rect cur = el.rect;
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
                  holdGate: PagedHoldGate(),
                  actions: CaptureActions(
                    crop: (Rect r) async => Uint8List.fromList(<int>[1]),
                    addNote: (Uint8List _, Object? __) {},
                    copyImage: (Uint8List _, Object? __) {},
                    ocr: (Uint8List _, Object? __) {},
                    leaveRect: (Rect r, Object? src) => src,
                    pickImage: (Offset local, Object? owned) {
                      final Rect rr = cur;
                      if (!rr.contains(local)) return null;
                      if (owned is ImageRectSource &&
                          identical(owned.token, el)) return null;
                      return CapturedRect(rr, stroke: ImageRectSource(el));
                    },
                    deleteImage: (Object _) {},
                    imageBytes: (Object _) => Uint8List.fromList(<int>[2]),
                    imageMovePreview: (Object _, Offset o, Offset n) =>
                        Rect.fromLTWH(cur.left + (n.dx - o.dx),
                            cur.top + (n.dy - o.dy), cur.width, cur.height),
                    commitImageMove: (Object _, Rect __, Rect local) {
                      moves.add(local);
                      cur = local;
                    },
                    commitImageResize: (Object _, Rect local) {
                      resizes.add(local);
                      cur = local;
                    },
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));

    // 1) 单击图中央 = 选中（把手这时才存在）
    final TestGesture t1 = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t1.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 2) 按把手中心 (70, 91) 拖 (20,10)：框底 70 + gap 14 + 半高 7
    final TestGesture t2 = await tester.startGesture(tl + const Offset(70, 91),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t2.moveTo(tl + const Offset(90, 101));
    await tester.pump();
    await t2.up();
    await tester.pump();
    expect(resizes, isEmpty, reason: '把手只平移，不许当成缩放');
    expect(moves, hasLength(1));
    expect(moves.first, const Rect.fromLTWH(60, 40, 60, 40));
  });
}
