// 用户 2026-11-07 第 1/2/3 点：出墨模式下蓝框倒计时必须让路；Delete 删选中物；
// 撤销框几何时蓝框要跟着走。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

CaptureActions actions({
  void Function(Rect)? onCrop,
  void Function(Object)? onDeleteBox,
  CaptureBoxRef? ref,
}) {
  return CaptureActions(
    crop: (Rect r) async {
      onCrop?.call(r);
      return Uint8List.fromList(<int>[1]);
    },
    addNote: (Uint8List _, Object? __) {},
    copyImage: (Uint8List _, Object? __) {},
    ocr: (Uint8List _, Object? __) {},
    leaveRect: (Rect r, Object? src) => src,
    pickRect: (Offset local, Object? owned) {
      final CaptureBoxRef? b = ref;
      if (b == null || !b.rect.contains(local)) return null;
      if (owned is CaptureBoxRef && identical(owned.noteId, b.noteId)) {
        return null;
      }
      return CapturedRect(b.rect, stroke: b);
    },
    deleteBox: (Object src) => onDeleteBox?.call(src),
  );
}

Widget harness(PagedCaptureLayer layer) => MaterialApp(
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
              Positioned.fill(child: layer),
            ]),
          ),
        ),
      ),
    );

void main() {
  testWidgets('出墨模式（blankAt 为 null）：这一层不起表、不截图', (tester) async {
    int crops = 0;
    final PagedHoldGate gate = PagedHoldGate();
    await tester.pumpWidget(harness(PagedCaptureLayer(
      blankAt: null,
      blankIn: const Rect.fromLTWH(0, 0, 300, 200),
      holdMs: 200,
      holdGate: gate,
      actions: actions(onCrop: (Rect _) => crops++),
    )));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(60, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 30));
    expect(gate.armed, isFalse, reason: '笔模式下倒计时不许上膛，否则墨出不来');
    await g.moveBy(const Offset(40, 30));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(crops, 0, reason: '这一层整轮让路');
  });

  testWidgets('Delete 删掉选中的截图框；笔记没了选中态也收掉', (tester) async {
    final CaptureBoxRef ref = CaptureBoxRef(
        noteId: 'n1', page: 0, bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40));
    final List<Object> deleted = <Object>[];
    await tester.pumpWidget(harness(PagedCaptureLayer(
      blankAt: (Offset _) => true,
      blankIn: const Rect.fromLTWH(0, 0, 300, 200),
      holdMs: 500,
      holdGate: PagedHoldGate(),
      actions: actions(ref: ref, onDeleteBox: deleted.add),
    )));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    expect(PagedCaptureLayer.deleteSelected(), isFalse, reason: '还没选中，没人认领');
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();

    expect(PagedCaptureLayer.deleteSelected(), isTrue);
    expect(deleted, hasLength(1));
    expect((deleted.single as CaptureBoxRef).noteId, 'n1');
    expect(PagedCaptureLayer.deleteSelected(), isFalse, reason: '删完选中态已经收掉');

    // 再选一次，然后笔记整棵树里没了它 ⟹ 选中态跟着收。
    g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    PagedCaptureLayer.pruneBoxes((String _) => false);
    await tester.pump();
    expect(PagedCaptureLayer.deleteSelected(), isFalse);
  });

  testWidgets('撤销框几何：蓝框跟着笔记里的新矩形走', (tester) async {
    final CaptureBoxRef ref = CaptureBoxRef(
        noteId: 'n1', page: 0, bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40));
    await tester.pumpWidget(harness(PagedCaptureLayer(
      blankAt: (Offset _) => true,
      blankIn: const Rect.fromLTWH(0, 0, 300, 200),
      holdMs: 500,
      holdGate: PagedHoldGate(),
      actions: actions(ref: ref),
    )));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));
    final TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();

    PagedCaptureLayer.syncBoxRect('n1', const Rect.fromLTWH(120, 80, 60, 40));
    await tester.pump();
    final CustomPaint paint = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .firstWhere((CustomPaint p) =>
            p.painter.runtimeType.toString() == '_PendingPainter')
        as CustomPaint;
    final Rect? box = (paint.painter as dynamic).rect as Rect?;
    expect(box, const Rect.fromLTWH(120, 80, 60, 40));
    expect(ref.rect, const Rect.fromLTWH(120, 80, 60, 40),
        reason: '选中源上的几何也一起更新，下一次拖拽从新位置起算');
  });
}