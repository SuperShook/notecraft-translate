// 「图片变暗」要管到 EPUB 页内图片：强度由 LayoutColors.imageDim 给，
// 浅色纸不套（朝纸色压只会把图洗白）。
//
// 用户 m08220 第 2 点：这个开关只压了插入的图片，EPUB 页内图片照旧。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/engines/paper_tone.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';

/// 只记 drawImageRect 的画笔 —— 滤镜挂在 Paint.colorFilter 上。
class _Probe implements Canvas {
  final List<Paint> paints = <Paint>[];

  @override
  void drawImageRect(ui.Image image, ui.Rect src, ui.Rect dst, Paint paint) =>
      paints.add(paint);

  @override
  void noSuchMethod(Invocation invocation) {}
}

LayoutColors _colors({required ui.Color paper, required double imageDim}) =>
    LayoutColors(
      text: const ui.Color(0xFF1C1917),
      muted: const ui.Color(0xFF666666),
      link: const ui.Color(0xFF0000FF),
      codeBackground: const ui.Color(0xFFEEEEEE),
      rule: const ui.Color(0xFFCCCCCC),
      quoteBar: const ui.Color(0xFF999999),
      paper: paper,
      imageDim: imageDim,
    );

LaidOutPage _page() => LaidOutPage(
      size: PageSize.ebook,
      items: <PageItem>[
        const ImageItem(
          x: 10,
          y: 20,
          path: 'a.png',
          naturalWidth: 4,
          naturalHeight: 4,
          width: 40,
          height: 40,
        ),
      ],
    );

Future<ui.Image> _solid(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  return recorder.endRecording().toImage(w, h);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LayoutColors 默认强度 = kDarkImageDim（保住旧行为）', () {
    expect(_colors(paper: kReadingPaperDark, imageDim: 0).imageDim, 0);
    const LayoutColors bare = LayoutColors(
      text: ui.Color(0xFF000000),
      muted: ui.Color(0xFF666666),
      link: ui.Color(0xFF0000FF),
      codeBackground: ui.Color(0xFFEEEEEE),
      rule: ui.Color(0xFFCCCCCC),
      quoteBar: ui.Color(0xFF999999),
    );
    expect(bare.imageDim, kDarkImageDim);
  });

  test('深色纸 + imageDim=0：图不套滤镜', () async {
    final ui.Image img = await _solid(4, 4);
    final _Probe probe = _Probe();
    paintLaidOutPage(
      probe,
      _page(),
      colors: _colors(paper: kReadingPaperDark, imageDim: 0),
      resolveImage: (String path) => img,
    );
    expect(probe.paints.length, 1);
    expect(probe.paints.single.colorFilter, isNull);
  });

  test('深色纸 + imageDim=0.3：套的就是 darkImageMatrix(paper, 0.3)', () async {
    final ui.Image img = await _solid(4, 4);
    final _Probe probe = _Probe();
    paintLaidOutPage(
      probe,
      _page(),
      colors: _colors(paper: kReadingPaperDark, imageDim: 0.3),
      resolveImage: (String path) => img,
    );
    final ColorFilter want = ColorFilter.matrix(
        darkImageMatrix(paper: kReadingPaperDark, strength: 0.3));
    expect(probe.paints.single.colorFilter.toString(), want.toString());
  });

  test('浅色纸不压：imageDim 给了也不套', () async {
    final ui.Image img = await _solid(4, 4);
    final _Probe probe = _Probe();
    paintLaidOutPage(
      probe,
      _page(),
      colors: _colors(paper: kReadingPaperLight, imageDim: kDarkImageDim),
      resolveImage: (String path) => img,
    );
    expect(probe.paints.single.colorFilter, isNull);
  });
}
