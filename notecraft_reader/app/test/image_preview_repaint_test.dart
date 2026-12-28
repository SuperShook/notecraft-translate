import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

class _BuildCounter extends StatefulWidget {
  const _BuildCounter({required this.child});

  final Widget child;

  @override
  State<_BuildCounter> createState() => _BuildCounterState();
}

class _BuildCounterState extends State<_BuildCounter> {
  int builds = 0;

  @override
  Widget build(BuildContext context) {
    builds++;
    return widget.child;
  }
}

Future<ui.Image> _capture(WidgetTester tester) async {
  final RenderRepaintBoundary boundary = tester
      .renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary));
  return (await tester.runAsync<ui.Image>(
    () => boundary.toImage(pixelRatio: 1.0),
  ))!;
}

Future<int> _alphaIn(WidgetTester tester, ui.Image image, Rect region) async {
  final ByteData data = (await tester.runAsync<ByteData>(
    () async => (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
  ))!;
  final int left = region.left.floor().clamp(0, image.width);
  final int top = region.top.floor().clamp(0, image.height);
  final int right = region.right.ceil().clamp(0, image.width);
  final int bottom = region.bottom.ceil().clamp(0, image.height);
  int count = 0;
  for (int y = top; y < bottom; y++) {
    for (int x = left; x < right; x++) {
      if (data.getUint8((y * image.width + x) * 4 + 3) != 0) count++;
    }
  }
  return count;
}

Future<Uint8List> _solidRedPng() async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 20, 20),
    Paint()..color = const Color(0xFFFF0000),
  );
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = picture.toImageSync(20, 20);
  picture.dispose();
  final ByteData data = (await image.toByteData(
    format: ui.ImageByteFormat.png,
  ))!;
  image.dispose();
  return data.buffer.asUint8List();
}

Future<int> _redIn(WidgetTester tester, ui.Image image, Rect region) async {
  final ByteData data = (await tester.runAsync<ByteData>(
    () async => (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
  ))!;
  final int left = region.left.floor().clamp(0, image.width);
  final int top = region.top.floor().clamp(0, image.height);
  final int right = region.right.ceil().clamp(0, image.width);
  final int bottom = region.bottom.ceil().clamp(0, image.height);
  int count = 0;
  for (int y = top; y < bottom; y++) {
    for (int x = left; x < right; x++) {
      final int i = (y * image.width + x) * 4;
      final int r = data.getUint8(i);
      final int g = data.getUint8(i + 1);
      final int b = data.getUint8(i + 2);
      final int a = data.getUint8(i + 3);
      // Use chroma rather than a channel order assumption: Windows readback
      // may expose the platform's channel order, but the pure PNG is non-gray.
      if (a > 220 &&
          (math.max(r, math.max(g, b)) > 180) &&
          ((r - g).abs() > 80 || (r - b).abs() > 80 || (g - b).abs() > 80)) {
        count++;
      }
    }
  }
  return count;
}

void main() {
  testWidgets('liveImageRepaint：同一 PagedInkLayer 读取活 Map 并局部重绘，不重建 host', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(100, 100);
    addTearDown(tester.view.reset);

    const String rel = 'images/live-repaint-test.png';
    final Map<String, Rect> live = <String, Rect>{
      rel: const Rect.fromLTWH(10, 10, 20, 20),
    };
    final ValueNotifier<int> repaint = ValueNotifier<int>(0);
    addTearDown(repaint.dispose);
    final InkController controller = InkController();
    final ImageElement image = ImageElement(
      pane: 1,
      page: 0,
      bookKey: 'book',
      rect: const Rect.fromLTWH(10, 10, 20, 20),
      relPath: rel,
      px: const Size(20, 20),
    );

    await tester.pumpWidget(
      _BuildCounter(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 100,
            height: 100,
            child: PagedInkLayer(
              controller: controller,
              pageIndex: 0,
              pane: 1,
              bookKey: 'book',
              scale: 1,
              paperSize: const Size(100, 100),
              inkColor: const Color(0xFF111111),
              accent: const Color(0xFFCC6600),
              images: <ImageElement>[image],
              liveImageRects: live,
              liveImageRepaint: repaint,
              // Null deliberately keeps the real missing-image placeholder
              // path synchronous and deterministic; no decode is involved.
              imageBytesOf: null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final _BuildCounterState host = tester.state<_BuildCounterState>(
      find.byType(_BuildCounter),
    );
    expect(host.builds, 1);
    final ui.Image before = await _capture(tester);
    final int oldBefore = await _alphaIn(
      tester,
      before,
      const Rect.fromLTWH(8, 8, 24, 24),
    );
    before.dispose();
    expect(oldBefore, greaterThan(0), reason: '初始活矩形必须实际画出占位框');

    // Same Map identity, same PagedInkLayer/renderer; only the notifier changes.
    live[rel] = const Rect.fromLTWH(60, 10, 20, 20);
    repaint.value++;
    await tester.pump();

    expect(host.builds, 1, reason: '局部 notifier repaint 不应重建 host widget');
    final ui.Image after = await _capture(tester);
    final int oldAfter = await _alphaIn(
      tester,
      after,
      const Rect.fromLTWH(8, 8, 24, 24),
    );
    final int newAfter = await _alphaIn(
      tester,
      after,
      const Rect.fromLTWH(58, 8, 24, 24),
    );
    after.dispose();
    expect(oldAfter, 0, reason: '重绘后旧活矩形不应残留');
    expect(newAfter, greaterThan(0), reason: '重绘必须读取同一 Map 的最新位置');
  });

  test('真实 PNG：同一 Painter 的活 Map 移动后 drawImageRect 使用新位置', () async {
    final Uint8List png = await _solidRedPng();
    const String rel = 'images/live-repaint-real-png.png';
    final Map<String, Rect> live = <String, Rect>{
      rel: const Rect.fromLTWH(10, 10, 20, 20),
    };
    final ImageElement image = ImageElement(
      pane: 1,
      page: 0,
      bookKey: 'book',
      rect: const Rect.fromLTWH(10, 10, 20, 20),
      relPath: rel,
      px: const Size(20, 20),
    );
    final PagedInkPainter painter = PagedInkPainter(
      strokes: const <Stroke>[],
      page: 0,
      pane: 1,
      bookKey: 'book',
      scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFFF00),
      accent: const Color(0xFFCC6600),
      draft: null,
      draftTick: 0,
      revision: 0,
      useCache: false,
      images: <ImageElement>[image],
      imageBytesOf: (_) => png,
      liveImageRects: live,
    );

    RecordedInvocation? draw;
    for (int i = 0; i < 100 && draw == null; i++) {
      final TestRecordingCanvas frame = TestRecordingCanvas();
      painter.paint(frame, const Size(100, 100));
      for (final RecordedInvocation invocation in frame.invocations) {
        if (invocation.invocation.memberName.toString().contains(
          'drawImageRect',
        )) {
          draw = invocation;
          break;
        }
      }
      if (draw == null)
        await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(draw, isNotNull, reason: '真实 PNG 解码后 Painter 必须画出 drawImageRect');
    expect(
      draw!.invocation.positionalArguments[2],
      const Rect.fromLTWH(10, 10, 20, 20),
    );

    live[rel] = const Rect.fromLTWH(60, 10, 20, 20);
    final TestRecordingCanvas moved = TestRecordingCanvas();
    painter.paint(moved, const Size(100, 100));
    final RecordedInvocation? movedDraw = moved.invocations
        .cast<RecordedInvocation?>()
        .firstWhere(
          (RecordedInvocation? invocation) =>
              invocation != null &&
              invocation.invocation.memberName.toString().contains(
                'drawImageRect',
              ),
          orElse: () => null,
        );
    expect(movedDraw, isNotNull, reason: '缓存真图后移动仍应画出图片');
    expect(
      movedDraw!.invocation.positionalArguments[2],
      const Rect.fromLTWH(60, 10, 20, 20),
    );
  });

  test('host live-image path only mutates Map and notifies both PagedInkLayer mounts', () {
    final String src = File('lib/hybrid_main.dart').readAsStringSync();
    final int start = src.indexOf('void _setLiveImageRect(');
    final int end = src.indexOf('  /// 拖拽中的**留痕框', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final String body = src.substring(start, end);
    expect(body, contains('_liveImageRects[relPath] = r;'));
    expect(body, contains('_liveImageRepaint.value++;'));
    expect(body, isNot(contains('setState(')));
    expect(
      RegExp(r'liveImageRepaint: _liveImageRepaint').allMatches(src).length,
      2,
      reason: 'EPUB/PDF 两个 PagedInkLayer 挂载都必须接 notifier',
    );
  });
}
