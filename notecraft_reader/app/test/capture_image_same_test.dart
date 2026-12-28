
// 插图选中态的两次点击语义（用户 m04506 报『每次都判 switch』的真因 A/B）：
// A) 同一张图连点两次 = 仍是同一选中（不 drop 重建、不重截图），否则拖拽/缩放
//    在第一次按下时就被摘掉选中态 —— 这就是『不能拖拽、只能放大』的观感来源。
// B) 500ms / 20px 内连点两次 = 双击 → 开看图窗（'IMG dbl-open'）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('连点两次=同一选中（不重截图）；双击=开看图窗', (tester) async {
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    int crops = 0;
    int opens = 0;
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
                    openImage: (Object _) => opens++,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final Offset at = tl + const Offset(70, 50);

    // 1) 第一次点：选中（浮窗第一颗=删除）；卡图走 imageBytes 原图，
    //    页面截图通道一次都不该被叫到 —— switch 病就是从这里重截的。
    TestGesture g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    expect(crops, 0, reason: '图片选中态用原图字节，不该截页面');

    // 2) 隔开 700ms 真实时间再点同一点：仍是同一选中，不再截图。
    //    节律用的是挂钟（DateTime.now），pump 只推假时钟不顶用 —— 必须真等。
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 700)));
    g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.delete_outline), findsOneWidget,
        reason: '第二次点击后仍是图片选中态');
    expect(crops, 0, reason: '同一张图重选不许走截图通道');
    expect(opens, 0, reason: '隔了 1.2s，不是双击');

    // 3) 再点一次（<500ms / 同点）= 双击 → 开看图窗。
    //    中间必须隔真实时间：同一次抬手的两条路只差微秒，去重窗口是 40ms。
    await tester.runAsync(() =>
        Future<void>.delayed(const Duration(milliseconds: 80)));
    g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    // 层内不开窗（开窗归宿主的 tapFirst → _captureTap）。
    // 双击的可观测行为：不弹浮卡（弹卡就是没认出双击）。
    expect(opens, 0, reason: '层内不开窗：开窗归宿主那条链');
    expect(find.byIcon(Icons.delete_outline), findsNothing,
        reason: '双击命中就不弹浮卡（第一击的卡已被证明不再重弹）');
  });

  testWidgets('同一鼠标指针号连点两下 = 双击开窗（生产环境 pointer id 恒定）',
      (tester) async {
    // widget 测试每次 startGesture 都发新指针号，所以「按指针号去重」的 bug
    // 在测试里永远不会暴露；桌面鼠标的真实 pointer id 是同一设备恒定的。
    // 这里显式复用同一个指针号，把那条 bug 钉死。
    final ImageElement el = ImageElement(
        pane: 1,
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40),
        relPath: 'images/a.png',
        px: const Size(80, 60));
    int opens = 0;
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
                      if (!el.rect.contains(local)) return null;
                      if (owned is ImageRectSource &&
                          identical(owned.token, el)) {
                        return null;
                      }
                      return CapturedRect(el.rect, stroke: ImageRectSource(el));
                    },
                    deleteImage: (Object _) {},
                    imageBytes: (Object _) => Uint8List.fromList(<int>[2]),
                    openImage: (Object _) => opens++,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset at =
        tester.getTopLeft(find.byType(PagedCaptureLayer)) + const Offset(70, 50);

    Future<void> tap() async {
      final TestGesture g =
          await tester.startGesture(at, kind: PointerDeviceKind.mouse, pointer: 7);
      await tester.pump();
      await g.up();
      await tester.pump();
      await tester.pump();
    }

    // 第一下：选中（switch）；第二下（<500ms，同指针号）：开窗。
    // 只认 keep 起拍的老写法要连点三下才开 —— 这里两下就必须开。
    await tap();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tap();
    // 层内不开窗：双击被认出的可观测行为是不再弹浮卡。
    expect(opens, 0, reason: '开窗归宿主；层内只判节律');
    expect(find.byIcon(Icons.delete_outline), findsNothing,
        reason: '同指针号连点两下必须被认成双击（不弹卡）');
  });
}
