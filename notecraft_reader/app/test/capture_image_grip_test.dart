// 插图选中/拖拽/缩放走蓝框同一套抓手（用户裁定 2026-11-07：插图与框同范畴）。
// 层侧验证：点图=选中弹卡（第一颗=删除）；框内拖=整体平移并 commit；边拖=只动那条边。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('点插图=蓝框选中；框内拖=平移提交；边拖=缩放提交', (tester) async {
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    final List<Rect> moves = <Rect>[];
    final List<Rect> resizes = <Rect>[];
    // 替身也要跟着 commit 改几何（真宿主就是这样）——否则第 4 步的命中判据
    // 还停在原位置，测的是假人的 bug 不是产品的。
    Rect cur = el.rect;
    int deletes = 0;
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
                    deleteImage: (Object _) => deletes++,
                    imageBytes: (Object _) => Uint8List.fromList(<int>[2]),
                    imageMovePreview: (Object _, Offset o, Offset n) =>
                        Rect.fromLTWH(cur.left + (n.dx - o.dx),
                            cur.top + (n.dy - o.dy),
                            cur.width, cur.height),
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

    // 1) 单击图中央 = 选中（gateUp 那条统一路）
    final TestGesture t1 = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t1.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget,
        reason: '图片选中态：浮窗第一颗 = 删除');

    // 2) 框内按下拖动 = 整体平移；松手提交一次
    final TestGesture t2 = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t2.moveTo(tl + const Offset(120, 90));
    await tester.pump();
    await t2.up();
    await tester.pump();
    expect(moves, hasLength(1));
    expect(moves.first, const Rect.fromLTWH(90, 70, 60, 40),
        reason: '平移 50,40 后矩形');

    // 3) 缩放下边（新位置 bottom=110）：只动 bottom，提交 resize
    //    落位后图不留蓝框（用户 2026-11-07 裁定），所以先点一下重新选中
    final TestGesture t3a = await tester.startGesture(tl + const Offset(120, 90),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t3a.up();
    await tester.pump();
    await tester.pump();
    final TestGesture t3 = await tester.startGesture(tl + const Offset(120, 110),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t3.moveTo(tl + const Offset(120, 140));
    await tester.pump();
    await t3.up();
    await tester.pump();
    expect(resizes, hasLength(1));
    expect(resizes.first, const Rect.fromLTWH(90, 70, 60, 70),
        reason: '下边往下 30');

    // 4) 重新选中后点删除钮
    //    节律用的是真实时钟（DateTime.now），pump 推的是假时钟 ⟹ 测试跑得比 500ms
    //    快时，连续两次单击会被判成双击（开看图窗、不弹卡）。先真等一会儿。
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)));
    final TestGesture t4 = await tester.startGesture(tl + const Offset(120, 100),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await t4.up();
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    expect(deletes, 1);
  });
}
