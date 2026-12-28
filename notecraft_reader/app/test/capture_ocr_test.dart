import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';
import 'package:notecraft/reader/capture_ocr.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('透明底合成白色，长边限为 1000 且保留宽高比', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 500, 40),
      Paint()..color = const Color(0xff000000),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(2000, 40);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final rgb = await decodeCaptureForOcr(png!.buffer.asUint8List());
    expect((rgb.width, rgb.height), (1000, 20));
    expect(rgb.rgb.take(3), [0, 0, 0]);
    expect(rgb.rgb.skip(rgb.rgb.length - 3), [255, 255, 255]);
  });

  testWidgets('OCR 等当前裁图完成且不留框、不入笔记；结果由用户决定复制', (tester) async {
    final crop = Completer<Uint8List?>();
    final text = Completer<String>();
    int calls = 0;
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Stack(
            children: [
              Positioned.fill(
                child: PagedCaptureLayer(
                  blankAt: (_) => true,
                  blankIn: const Rect.fromLTWH(0, 0, 800, 600),
                  holdMs: 0,
                  holdGate: PagedHoldGate(),
                  actions: CaptureActions(
                    crop: (_) => crop.future,
                    addNote: (_, _) => fail('不能建笔记'),
                    copyImage: (_, _) => fail('不能复制图'),
                    leaveRect: (_, _) => fail('不能留框'),
                    pickRect: (_, _) => CapturedRect(
                      const Rect.fromLTWH(150, 80, 170, 100),
                      stroke: CaptureBoxRef(
                        noteId: 'demo-ocr',
                        page: 0,
                        bookKey: 'book',
                        rect: const Rect.fromLTWH(150, 80, 170, 100),
                      ),
                    ),
                    ocr: (data, _) {
                      expect(data, [42]);
                      calls++;
                      showDialog<void>(
                        context: context,
                        builder: (_) => CaptureOcrDialog(
                          palette: const ReaderPalette(false),
                          recognize: () => text.future,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(
      PagedCaptureLayer.dispatchTap(const Offset(200, 100), pointer: 401),
      isTrue,
    );
    await tester.pump();
    await tester.tap(find.text('OCR'));
    await tester.pump();
    expect(calls, 0);
    crop.complete(Uint8List.fromList([42]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(calls, 1);
    expect(find.text('正在本机识别…'), findsOneWidget);
    text.complete('正文\n123');
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(clipboard, isNull);
    await tester.tap(find.text('复制全文'));
    await tester.pumpAndSettle();
    expect(clipboard, '正文\n123');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(CaptureOcrDialog), findsNothing);
  });

  testWidgets('失败可重试，空图不用复制，也不展示异常详情', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CaptureOcrDialog(
          palette: const ReaderPalette(true),
          recognize: () async {
            if (++calls == 1) throw StateError('sensitive path');
            return '';
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('sensitive'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未识别到文字'), findsOneWidget);
    expect(find.text('复制全文'), findsNothing);
    expect(calls, 2);
  });
}
