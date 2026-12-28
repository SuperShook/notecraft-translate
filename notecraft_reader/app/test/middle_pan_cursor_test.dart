import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/middle_pan.dart';

void main() {
  tearDown(() {
    MiddlePan.stopAutoScroll();
    MiddlePan.debugClearMiddle();
    MiddlePan.panners.clear();
  });

  testWidgets(
    'autoscroll cursor follows hover while original scroll anchor remains active',
    (WidgetTester tester) async {
      const String panKey = 'cursor-follow';
      const int middle = kMiddleMouseButton;
      final List<Offset> steps = <Offset>[];
      MiddlePan.registerPan(panKey, steps.add);
      final GlobalKey viewportKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: viewportKey,
                child: MiddlePan(
                  panKey: panKey,
                  cursorColor: Colors.blue,
                  child: const SizedBox(
                    width: 300,
                    height: 300,
                    child: ColoredBox(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final Rect viewport = tester.getRect(find.byKey(viewportKey));
      final Offset anchor = viewport.topLeft + const Offset(90, 100);
      final Offset pointer = viewport.topLeft + const Offset(210, 145);
      final TestGesture trigger = await tester.startGesture(
        anchor,
        kind: PointerDeviceKind.mouse,
        buttons: middle,
      );
      await tester.pump();
      await trigger.up();
      await tester.pump();
      expect(MiddlePan.autoScrolling, isTrue);

      final String? captureTag =
          Platform.environment['MIDDLE_PAN_CURSOR_CAPTURE'];
      if (captureTag != null && captureTag.isNotEmpty) {
        await _captureCursor(
          tester,
          find.byKey(viewportKey),
          captureTag,
          'before-hover',
        );
      }
      await trigger.moveTo(pointer);
      await tester.pump(const Duration(milliseconds: 20));
      if (captureTag != null && captureTag.isNotEmpty) {
        await _captureCursor(
          tester,
          find.byKey(viewportKey),
          captureTag,
          'after-hover',
        );
      }

      final Finder cursorFinder = find.descendant(
        of: find.byKey(viewportKey),
        matching: find.byType(CustomPaint),
      );
      final MiddleAutoScrollCursorPainter painter =
          tester.widget<CustomPaint>(cursorFinder).painter!
              as MiddleAutoScrollCursorPainter;
      expect(
        painter.position,
        pointer - viewport.topLeft,
        reason: 'overlay cursor must follow the latest mouse hover',
      );
      expect(
        painter.color,
        Colors.black,
        reason:
            'autoscroll icon uses neutral high-contrast ink, not theme blue',
      );
      expect(
        steps,
        isNotEmpty,
        reason:
            'moving the cursor from the fixed origin must continue auto-scroll',
      );
      expect(
        steps.last.dy,
        lessThan(0),
        reason: 'pointer below the original anchor keeps the existing scroll direction',
      );

      await trigger.moveTo(viewport.bottomRight + const Offset(20, 20));
      await tester.pump();
      expect(
        MiddlePan.autoScrolling,
        isFalse,
        reason: 'leaving the viewport stops auto-scroll',
      );
      expect(
        _middleRegion(tester, find.byKey(viewportKey)).cursor,
        isNot(SystemMouseCursors.none),
        reason: 'leaving auto-scroll restores the platform cursor',
      );
      await trigger.removePointer();
      await tester.pump();
    },
  );

  testWidgets(
    'middle-button pan still moves content and cancel restores cursor',
    (WidgetTester tester) async {
      const String panKey = 'cancel-pan';
      final List<Offset> deltas = <Offset>[];
      MiddlePan.registerPan(panKey, deltas.add);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: MiddlePan(
                panKey: panKey,
                child: const SizedBox(
                  width: 300,
                  height: 300,
                  child: ColoredBox(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );

      final Finder panFinder = find.byType(MiddlePan);
      final Offset start =
          tester.getRect(panFinder).topLeft + const Offset(80, 80);
      final TestGesture gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.pump();
      expect(_middleRegion(tester, panFinder).cursor, SystemMouseCursors.move);
      await gesture.moveTo(start + const Offset(40, 25));
      await tester.pump();
      expect(deltas, contains(const Offset(40, 25)));

      await gesture.cancel();
      await tester.pump();
      expect(MiddlePan.panning, isFalse);
      expect(
        MiddlePan.autoScrolling,
        isFalse,
        reason: 'cancel ends pan without converting it to auto-scroll',
      );
      expect(
        _middleRegion(tester, panFinder).cursor,
        isNot(SystemMouseCursors.move),
      );
      expect(
        _middleRegion(tester, panFinder).cursor,
        isNot(SystemMouseCursors.none),
      );
      await gesture.removePointer();
    },
  );
}

MouseRegion _middleRegion(WidgetTester tester, Finder ancestor) =>
    tester.widget<MouseRegion>(
      find.descendant(of: ancestor, matching: find.byType(MouseRegion)),
    );

Future<void> _captureCursor(
  WidgetTester tester,
  Finder finder,
  String scenario,
  String phase,
) async {
  final RenderRepaintBoundary boundary = tester.renderObject(finder);
  final String path =
      '${Directory.systemTemp.parent.path}${Platform.pathSeparator}'
      'notecraft_middle_pan_cursor_${scenario}_${phase}.png';
  final File file = File(path);
  if (file.existsSync()) {
    throw StateError('Refusing to overwrite screenshot: $path');
  }
  await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage(pixelRatio: 1);
    try {
      final ByteData? data = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      await file.writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
  // ignore: avoid_print
  print('CURSOR_SCREENSHOT=$path');
}
