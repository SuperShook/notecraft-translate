// 抓手区归属（用户 m05565 第 1 点）：拖把手的时候不许起文本选中。
//
// 选字层的 _claims 在命中链里更深、先于截图层 Listener 跑，它判「空白拖选」
// 只看 holdGate.armed —— 而 armed 是截图层按下之后才置的（时序上已经晚了）。
// 所以两侧改用一个纯几何的同步判据 PagedCaptureLayer.anyGripAt(global)：
// 把手 / 已选中框的边框 / 选中图内部归截图层，其余还给选字层。
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

Widget harness(void Function(Rect) onLeave) => MaterialApp(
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
                  tapKey: 'grip-test',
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
                    pickRect: (Offset local, Object? owned) =>
                        const Rect.fromLTWH(20, 20, 100, 60).contains(local)
                            ? const CapturedRect(
                                Rect.fromLTWH(20, 20, 100, 60), stroke: 's1')
                            : null,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );

void main() {
  testWidgets('选中框之后：把手与边框归截图层，纸面别处不归', (tester) async {
    await tester.pumpWidget(harness((Rect _) {}));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));

    // 还没选中：任何一点都不归截图层（空白拖选必须正常）。
    expect(PagedCaptureLayer.anyGripAt(tl + const Offset(70, 91)), isFalse,
        reason: '没有选中框时不许抢选字层的地盘');

    // 点一下选中（框 20,20-120,80 ⟹ 把手中心 x=70, y=80+14+7=101）
    final TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();

    expect(PagedCaptureLayer.anyGripAt(tl + const Offset(70, 101)), isTrue,
        reason: '把手中心必须归截图层（拖它 = 移动，不是选字）');
    expect(PagedCaptureLayer.anyGripAt(tl + const Offset(20, 50)), isTrue,
        reason: '左边框归截图层（拖边框 = 缩放）');
    expect(PagedCaptureLayer.anyGripAt(tl + const Offset(220, 160)), isFalse,
        reason: '纸面别处必须还给选字层');
  });

  test('选字层的 _claims 必须先问 anyGripAt（源码级守卫）', () {
    final String src = File(
            'lib/reader/paged/paged_text_selection.dart')
        .readAsStringSync();
    final int claims = src.indexOf('bool _claims(');
    expect(claims, greaterThan(-1));
    final int grip = src.indexOf('PagedCaptureLayer.anyGripAt(', claims);
    final int zone = src.indexOf('pagedTextZone(', claims);
    expect(grip, greaterThan(-1), reason: '必须问截图层');
    expect(zone, greaterThan(-1));
    expect(grip, lessThan(zone),
        reason: '问在「在不在文字行上」之前：把手常压着正文行');
  });
}
