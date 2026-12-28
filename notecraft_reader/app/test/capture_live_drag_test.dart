// 拖拽必须**逐帧**生效（用户 2026-11-06 第 4 点：「为什么图片和框不能实时
// 跟着拖拽，必须等鼠标松开才落位」）。
//
// 两条都要钉住：
// 1. 蓝框（本层画的）在移动事件到达的那一帧就换了位置 —— 不用等抬手；
// 2. 插图（绘图层画的）同一帧收到 imageResizePreview —— 否则就是「框跟手、
//    图钉在原地，松手才跳过去」。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('拖把手：蓝框与插图同一帧跟手', (WidgetTester tester) async {
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    final List<Rect> previews = <Rect>[];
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
                    imageMovePreview: (Object _, Offset from, Offset to) {
                      final Rect r = Rect.fromLTWH(
                          el.rect.left + to.dx - from.dx,
                          el.rect.top + to.dy - from.dy,
                          el.rect.width,
                          el.rect.height);
                      previews.add(r);
                      return r;
                    },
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

    // 选中这张图
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 按图体拖动（插图豁免把手，用户 2026-11-07）
    g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveBy(const Offset(10, 6));
    await tester.pump();

    // 1) 插图同一帧收到预览（不必等抬手）
    expect(previews.length, 1, reason: '移动事件到了就必须把新几何递给绘图层');
    expect(previews.last, const Rect.fromLTWH(50, 36, 60, 40));
    // 2) 蓝框也已经在新位置（读画家手里的 rect，不是等提交）
    expect(_pendingRect(tester), const Rect.fromLTWH(50, 36, 60, 40));

    await g.moveBy(const Offset(5, 4));
    await tester.pump();
    expect(previews.length, 2);
    expect(_pendingRect(tester), const Rect.fromLTWH(55, 40, 60, 40));

    await g.up();
    await tester.pump();
    await tester.pump();
    expect(commits.length, 1, reason: '松手才提交一步撤销');
    expect(commits.single, const Rect.fromLTWH(55, 40, 60, 40));
  });
}

/// 蓝框当前几何：直接从 _PendingPainter 上读（它画什么、用户就看到什么）。
Rect? _pendingRect(WidgetTester tester) {
  for (final CustomPaint cp in tester.widgetList<CustomPaint>(
      find.byType(CustomPaint))) {
    final Object? p = cp.painter;
    if (p == null) continue;
    if (p.runtimeType.toString() != '_PendingPainter') continue;
    return (p as dynamic).rect as Rect?;
  }
  return null;
}
