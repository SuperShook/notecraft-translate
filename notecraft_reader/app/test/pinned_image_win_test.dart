import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ui/pinned_image_win.dart';

/// 1×1 透明 PNG，只为拿到一个可用的 ImageProvider。
Uint8List _png() => base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: Stack(children: <Widget>[child])),
    );

class _Harness {
  bool closed = false;
  Offset? geomPos;
  Size? geomSize;
  final List<void Function(Offset)> outside = <void Function(Offset)>[];

  Future<void> pump(WidgetTester tester, {int holdMs = 500}) async {
    await tester.pumpWidget(_host(PinnedImageWin(
      image: MemoryImage(_png()),
      holdMs: holdMs,
      initial: const Offset(60, 120),
      initialSize: const Size(200, 160),
      aspect: 200 / 160,
      topBarH: 0,
      onClose: () => closed = true,
      onDoubleTap: () {},
      onGeom: (Offset p, Size s) {
        geomPos = p;
        geomSize = s;
      },
      registerOutsideDown: (void Function(Offset) f) => outside.add(f),
      unregisterOutsideDown: (void Function(Offset) f) => outside.remove(f),
    )));
    await tester.pump();
  }
}

/// 分 10 小步走：一次大跳会被 DragGestureRecognizer 的 slop 吞掉大半。
Future<void> _dragBy(WidgetTester tester, Finder f, Offset offset) async {
  final TestGesture g = await tester.startGesture(tester.getCenter(f));
  await tester.pump(const Duration(milliseconds: 10));
  final Offset step = offset / 10;
  for (int i = 0; i < 10; i++) {
    await g.moveBy(step);
    await tester.pump(const Duration(milliseconds: 10));
  }
  await g.up();
  await tester.pumpAndSettle(const Duration(milliseconds: 50));
}

Future<void> _showHandles(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byType(PinnedImageWin)));
  await tester.pump();
}

void main() {
  testWidgets('拖图像本体 → 窗口移动', (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester);
    final Offset before = tester.getTopLeft(find.byType(PinnedImageWin));

    await _dragBy(tester,
        find.byKey(const ValueKey<String>('pinned-win-body')),
        const Offset(30, 25));

    final Offset after = tester.getTopLeft(find.byType(PinnedImageWin));
    // pan 起手会吃掉一段 kTouchSlop(18)，只断言方向 + 明显位移。
    expect(after.dx, greaterThan(before.dx + 8), reason: '整窗拖动必须生效（右移）');
    expect(after.dy, greaterThan(before.dy + 5), reason: '整窗拖动必须生效（下移）');
  });

  testWidgets('把手：默认不显示；按一下窗内出现 8 个；点窗外收起',
      (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester);

    expect(find.byKey(const ValueKey<String>('pinned-win-handle-1-1')),
        findsNothing, reason: '没操作过时不该挂把手');

    await _showHandles(tester);
    const List<List<int>> all = <List<int>>[
      <int>[-1, -1],
      <int>[1, -1],
      <int>[-1, 1],
      <int>[1, 1],
      <int>[0, -1],
      <int>[0, 1],
      <int>[-1, 0],
      <int>[1, 0],
    ];
    for (final List<int> c in all) {
      expect(find.byKey(ValueKey<String>('pinned-win-handle-${c[0]}-${c[1]}')),
          findsOneWidget,
          reason: '八个把手都要在（含四边中点）');
    }

    expect(h.outside, isNotEmpty);
    h.outside.first(const Offset(900, 900));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('pinned-win-handle-1-1')),
        findsNothing, reason: '点窗外必须收起把手');
    // 收尾：把可能残留的倒计时走完，避免 pending timer 断言。
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('拖右下角 → 加宽且保持原始比例', (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester);
    await _showHandles(tester);
    final Size before = tester.getSize(find.byType(PinnedImageWin));

    await _dragBy(tester,
        find.byKey(const ValueKey<String>('pinned-win-handle-1-1')),
        const Offset(60, 0));

    final Size after = tester.getSize(find.byType(PinnedImageWin));
    expect(after.width, greaterThan(before.width + 10), reason: '拖角必须加宽');
    expect(after.width / after.height, closeTo(200 / 160, 0.02),
        reason: '拖角必须锁定原始比例');
  });

  testWidgets('拖右边中点 → 只加宽，高度不变', (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester);
    await _showHandles(tester);
    final Size before = tester.getSize(find.byType(PinnedImageWin));

    await _dragBy(tester,
        find.byKey(const ValueKey<String>('pinned-win-handle-1-0')),
        const Offset(40, 0));

    final Size after = tester.getSize(find.byType(PinnedImageWin));
    expect(after.width, greaterThan(before.width + 8));
    expect(after.height, closeTo(before.height, 1.0), reason: '拖边不该改高度');
  });

  testWidgets('长按不动走满 → 关闭', (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester, holdMs: 300);
    final TestGesture g =
        await tester.startGesture(tester.getCenter(find.byType(PinnedImageWin)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.closed, isTrue);
    await g.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  });

  testWidgets('长按过程中移动 → 取消倒数，不关闭', (WidgetTester tester) async {
    final _Harness h = _Harness();
    await h.pump(tester, holdMs: 300);
    final TestGesture g =
        await tester.startGesture(tester.getCenter(find.byType(PinnedImageWin)));
    await tester.pump(const Duration(milliseconds: 100));
    await g.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.closed, isFalse);
    await g.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  });
}
