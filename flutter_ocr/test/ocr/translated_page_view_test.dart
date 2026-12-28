import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

Future<ui.Image> _render(TranslatedPagePainter p, Size size) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  p.paint(canvas, size);
  return rec.endRecording().toImage(size.width.round(), size.height.round());
}

Future<Uint8List> _rgba(ui.Image img) async {
  final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

List<int> _px(Uint8List rgba, int w, int x, int y) {
  final i = (y * w + x) * 4;
  return <int>[rgba[i], rgba[i + 1], rgba[i + 2]];
}

Future<ui.Image> _solidImage(int w, int h, int r, int g, int b) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = Color.fromARGB(255, r, g, b),
  );
  return rec.endRecording().toImage(w, h);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pageSize = Size(200, 80);

  PageRenderPlan makePlan({bool withColors = true}) {
    return buildRenderPlan(
      page: 0,
      blocks: <TranslateBlock>[
        TranslateBlock(
          id: 'b0',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 1, 1],
          bboxPt: const <double>[10, 10, 110, 40],
          sourceText: 'hello',
          spanIds: const <String>[],
          fontSizePt: 12,
          translatedText: '译',
        ),
      ],
      colors: withColors
          ? const <String, BlockColors>{
              'b0': BlockColors(backgroundRgb: 0xF0E8D8, textRgb: 0x202020),
            }
          : null,
    );
  }

  test('白框填采样背景色；译文按文字色画出来', () async {
    final img = await _render(
      TranslatedPagePainter(pageSize: pageSize, plan: makePlan()),
      pageSize,
    );
    final rgba = await _rgba(img);
    // 涂白框 = bbox ± 0.3em → [6.4,6.4,113.6,43.6]；(110,12) 在框内、文字右侧
    expect(_px(rgba, 200, 110, 12), <int>[0xF0, 0xE8, 0xD8]);

    var dark = 0;
    for (var y = 8; y < 34; y++) {
      for (var x = 8; x < 40; x++) {
        final p = _px(rgba, 200, x, y);
        if (p[0] < 100 && p[1] < 100 && p[2] < 100) dark += 1;
      }
    }
    expect(dark, greaterThan(0), reason: '文字区应有深色像素');
  });

  test('invert=true：整页反相（白框/文字色 255-c）', () async {
    final img = await _render(
      TranslatedPagePainter(pageSize: pageSize, plan: makePlan(), invert: true),
      pageSize,
    );
    final rgba = await _rgba(img);
    expect(_px(rgba, 200, 110, 12), <int>[255 - 0xF0, 255 - 0xE8, 255 - 0xD8]);
    var light = 0;
    for (var y = 8; y < 34; y++) {
      for (var x = 8; x < 40; x++) {
        final p = _px(rgba, 200, x, y);
        if (p[0] > 150 && p[1] > 150 && p[2] > 150) light += 1;
      }
    }
    expect(light, greaterThan(0), reason: '反相后文字应变成亮色');
  });

  test('底图：白框外是原图、白框内被采样色盖住；反相时底图一起反相', () async {
    final base = await _solidImage(10, 10, 0, 0, 255);
    final plain = await _render(
      TranslatedPagePainter(
        pageSize: pageSize,
        plan: makePlan(),
        baseImage: base,
      ),
      pageSize,
    );
    final rgba = await _rgba(plain);
    expect(_px(rgba, 200, 150, 60), <int>[0, 0, 255], reason: '白框外应看到底图');
    expect(_px(rgba, 200, 110, 12), <int>[0xF0, 0xE8, 0xD8],
        reason: '白框内应是采样背景色');

    final inverted = await _render(
      TranslatedPagePainter(
        pageSize: pageSize,
        plan: makePlan(),
        baseImage: base,
        invert: true,
      ),
      pageSize,
    );
    final rgba2 = await _rgba(inverted);
    expect(_px(rgba2, 200, 150, 60), <int>[255, 255, 0],
        reason: '反相后底图蓝→黄');
  });

  test('没给采样色：白框是白、文字是黑（默认）', () async {
    final img = await _render(
      TranslatedPagePainter(pageSize: pageSize, plan: makePlan(withColors: false)),
      pageSize,
    );
    final rgba = await _rgba(img);
    expect(_px(rgba, 200, 110, 12), <int>[255, 255, 255]);
    var dark = 0;
    for (var y = 8; y < 34; y++) {
      for (var x = 8; x < 40; x++) {
        final p = _px(rgba, 200, x, y);
        if (p[0] < 60 && p[1] < 60 && p[2] < 60) dark += 1;
      }
    }
    expect(dark, greaterThan(0));
  });

  test('扫描页背景补丁：4×4 网格逐格填色（左白右蓝，不是单色）', () async {
    // 左两列白、右两列蓝
    const grid = <int>[
      0xFFFFFF, 0xFFFFFF, 0x0000FF, 0x0000FF, //
      0xFFFFFF, 0xFFFFFF, 0x0000FF, 0x0000FF, //
      0xFFFFFF, 0xFFFFFF, 0x0000FF, 0x0000FF, //
      0xFFFFFF, 0xFFFFFF, 0x0000FF, 0x0000FF, //
    ];
    final plan = buildRenderPlan(
      page: 0,
      blocks: <TranslateBlock>[
        TranslateBlock(
          id: 'b0',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 1, 1],
          bboxPt: const <double>[10, 10, 110, 40],
          sourceText: 'hello',
          spanIds: const <String>[],
          fontSizePt: 12,
          translatedText: '译',
        ),
      ],
      colors: const <String, BlockColors>{
        'b0': BlockColors(
          backgroundRgb: 0xFFFFFF,
          textRgb: 0x202020,
          bgGrid: grid,
        ),
      },
    );
    final img = await _render(
      TranslatedPagePainter(pageSize: pageSize, plan: plan),
      pageSize,
    );
    final rgba = await _rgba(img);
    // 白框 x 6.4..113.6：左半（x=20）白、右半（x=90）蓝（y=40 避开文字行）
    expect(_px(rgba, 200, 20, 40), <int>[255, 255, 255]);
    expect(_px(rgba, 200, 90, 40), <int>[0, 0, 255]);
  });

  test('textPainterMeasurer 与 painter 共用 translatedTextStyle；highlightRect 变化触发重绘', () {
    final m = textPainterMeasurer(
      fontFamily: 'NoSuchFont',
      fontFamilyFallback: const <String>['Fallback'],
      fontWeight: FontWeight.w600,
    );
    final w = m('abc', 12);
    expect(w, greaterThan(0));
    final style = translatedTextStyle(
      fontSize: 12,
      fontFamily: 'NoSuchFont',
      fontFamilyFallback: const <String>['Fallback'],
      fontWeight: FontWeight.w600,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'abc', style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    )..layout();
    expect(w, tp.width);

    final p1 = TranslatedPagePainter(
      pageSize: pageSize,
      plan: makePlan(),
      highlightRect: const Rect.fromLTWH(1, 1, 10, 10),
    );
    final p2 = TranslatedPagePainter(pageSize: pageSize, plan: makePlan());
    expect(p2.shouldRepaint(p1), isTrue);
  });
}
