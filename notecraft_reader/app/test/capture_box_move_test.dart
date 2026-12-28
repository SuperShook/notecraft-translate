// 已落成的截图框：拖把手必须**改写那条笔记的 rect:**，而且顺序上要先写笔记、
// 再撤预览（用户 2026-11-07 两点：①「原本的框根本没动地方」= 免裁剪快捷路直接
// return，笔记几何永不更新；②「松手闪一个错误尺寸」= 预览先撤、笔记后写）。
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';

void main() {
  testWidgets('拖已落成框的把手：写回笔记几何，且先写笔记后撤预览', (tester) async {
    final CaptureBoxRef ref = CaptureBoxRef(
        noteId: 'n1',
        page: 0,
        bookKey: 'b',
        rect: const Rect.fromLTWH(40, 30, 60, 40));
    final List<String> events = <String>[];
    final List<Rect> updates = <Rect>[];
    final List<Rect> imageCommits = <Rect>[];
    int notes = 0;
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
                    addNote: (Uint8List _, Object? __) {
                      notes++;
                      events.add('note');
                    },
                    copyImage: (Uint8List _, Object? __) {},
                    ocr: (Uint8List _, Object? __) {},
                    leaveRect: (Rect r, Object? src) => src,
                    pickRect: (Offset local, Object? owned) {
                      if (!ref.rect.contains(local)) return null;
                      if (owned is CaptureBoxRef &&
                          identical(owned.noteId, ref.noteId)) {
                        return null;
                      }
                      return CapturedRect(ref.rect, stroke: ref);
                    },
                    updateBoxRect: (Object src, Rect local) {
                      updates.add(local);
                      events.add('update');
                    },
                    rectPreview: (Object? stroke, Rect? box) {
                      events.add(box == null ? 'clear' : 'preview');
                    },
                    commitImageResize: (Object _, Rect r) => imageCommits.add(r),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    final Offset tl = tester.getTopLeft(find.byType(PagedCaptureLayer));

    // 1) 点一下框内侧 = 选中它（这一次不许写笔记） 
    TestGesture g = await tester.startGesture(tl + const Offset(70, 50),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(updates, isEmpty, reason: '只是选中，几何没变');

    // 2) 按把手（框底 70 + 间距 14 + 半高 7 = 91）拖 (30, 20)
    events.clear();
    g = await tester.startGesture(tl + const Offset(70, 91),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveBy(const Offset(30, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(updates, hasLength(1), reason: '松手必须把新几何写回笔记');
    final Rect r = updates.single;
    expect(r.left, closeTo(70, 1));
    expect(r.top, closeTo(50, 1));
    expect(r.width, closeTo(60, 0.01), reason: '平移不改尺寸');
    expect(r.height, closeTo(40, 0.01));
    expect(notes, 1, reason: '截图笔记按新几何更新一次');
    expect(imageCommits, isEmpty, reason: '框不是图，别走图片提交');
    final int upd = events.indexOf('update');
    final int clearAfter = events.lastIndexOf('clear');
    expect(upd, isNonNegative);
    expect(upd, lessThan(clearAfter),
        reason: '先写笔记再撤预览：反了就是松手闪旧尺寸');
  });
}