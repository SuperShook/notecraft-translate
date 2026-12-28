// 通用拖拽把手（用户 2026-11-06 第 3 点）：框底边中央的小柄，拖它整体平移。
// 图片与框共用同一个入口 —— 这条测试钉住『把手在框外正中』『拖多少移多少』
// 『松手走缩放提交的同一个出口』（几何变了才提交，纯点击只叫回浮窗）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('拖把手 = 整框平移，走 commitImageResize 同一个出口', (tester) async {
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
                    commitImageResize: (Object _, Rect r) => commits.add(r),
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
    // 1) 先选中这张图（浮窗第一颗=删除）
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 2) 按图体（插图已豁免把手），拖 (30, 20) ⟹ 整图平移同样距离
    g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveBy(const Offset(30, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(commits, hasLength(1), reason: '松手提交一次');
    final Rect r = commits.single;
    expect(r.left, closeTo(70, 1));
    expect(r.top, closeTo(50, 1));
    expect(r.width, closeTo(60, 0.01), reason: '平移不改尺寸');
    expect(r.height, closeTo(40, 0.01));
  });

  testWidgets('拖完把手抬手：宿主那一次点击不许把框清掉', (tester) async {
    // 真因（用户 2026-11-06：『拖这个把手框会直接消失掉』）：把手在框外，
    // 抬手后宿主看门拿同一点再判一次点击，那一点不在框内 ⟹ dismiss ⟹ 框消失。
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    int crops = 0;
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
                    crop: (Rect r) async {
                      crops++;
                      return Uint8List.fromList(<int>[1]);
                    },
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
                    commitImageResize: (Object _, Rect r) => commits.add(r),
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
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    // 按图体拖动（插图没有把手）
    g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveBy(const Offset(20, 10));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(commits, hasLength(1));
    // 宿主在抬手后拿同一点（框外）再判一次：必须是「吞掉」，不是 dismiss。
    final int cropsBefore = crops;
    expect(PagedCaptureLayer.dispatchTap(tl + const Offset(20, 20)),
        isTrue,
        reason: '拖完把手那一次点击必须被吞掉，否则框当场消失');
    expect(crops, cropsBefore, reason: '更不许因此去截一张新图');
    expect(commits, hasLength(1), reason: '挪一步就只该提交一步');
  });
}
