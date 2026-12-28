import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

Future<({ChapterLayout layout, Uint8List rgba})> _run(String css) async {
  final ChapterContent c = parseChapterHtml(
    '<html><head><style>$css</style></head><body><p class="a">强调点文字测试</p><p>普通文字</p></body></html>',
    basePath: 'OEBPS/Text/em.xhtml',
    resolveHref: resolveHref,
  );
  final ChapterLayout l = await layoutChapter(
    content: c,
    paper: PageSize.ebook,
    typo: const EbookTypo(
      bodySize: 20,
      fontFamily: 'NotoSansSC',
      fontFamilyFallback: <String>['NotoSansSC'],
    ),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
  final LaidOutPage p = l.pages.single;
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 595, 842),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, p, colors: _colors);
  final ui.Image im = await rec.endRecording().toImage(595, 842);
  final ByteData raw = (await im.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  im.dispose();
  return (
    layout: l,
    rgba: Uint8List.fromList(
      raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('text-emphasis styles/color/position parse and native marks are drawn apart from glyphs', () async {
    final FontLoader f = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await f.load();
    const List<String> shapes = <String>[
      'filled dot',
      'open dot',
      'filled circle',
      'open circle',
      'filled double-circle',
      'open double-circle',
      'filled triangle',
      'open triangle',
      "'O'",
    ];
    for (final String shape in shapes) {
      final CssDecl d = CssSheet.parseInline(
        'text-emphasis-style: $shape; text-emphasis-color:#cc0000; text-emphasis-position:under',
      );
      expect(d.textEmphasisColorArgb, 0xFFCC0000, reason: shape);
      expect(d.textEmphasisPosition, 'under');
      expect(d.textEmphasisStyle, shape == "'O'" ? 'string:O' : shape);
    }
    expect(
      CssSheet.parseInline('text-emphasis-style:bogus').textEmphasisStyle,
      isNull,
    );
    expect(
      CssSheet.parseInline('text-emphasis-position:left').textEmphasisPosition,
      isNull,
    );

    final plain = await _run('.a{}');
    final under = await _run(
      '.a{text-emphasis-style:filled dot;text-emphasis-color:#cc0000;text-emphasis-position:under}',
    );
    final over = await _run(
      '.a{text-emphasis-style:open triangle;text-emphasis-color:#cc0000;text-emphasis-position:over}',
    );
    // Styling is paint-only: same pages/items/positions/text as the unstyled baseline.
    final List<TextItem> baseItems = plain.layout.pages.single.items
        .whereType<TextItem>()
        .toList();
    for (final ({ChapterLayout layout, Uint8List rgba}) styled
        in <({ChapterLayout layout, Uint8List rgba})>[under, over]) {
      final List<TextItem> its = styled.layout.pages.single.items
          .whereType<TextItem>()
          .toList();
      expect(styled.layout.pages.length, 1);
      expect(
        its.map((TextItem t) => t.text).toList(),
        baseItems.map((TextItem t) => t.text).toList(),
      );
      expect(
        its
            .map(
              (TextItem t) =>
                  '${t.x},${t.y},${t.painter.width},${t.painter.height}',
            )
            .toList(),
        baseItems
            .map(
              (TextItem t) =>
                  '${t.x},${t.y},${t.painter.width},${t.painter.height}',
            )
            .toList(),
      );
    }
    int reds(Uint8List bytes, {required double yMin, required double yMax}) {
      final int originY = under.layout.pages.single.contentOrigin.dy.round();
      final int top = (originY + yMin).floor().clamp(0, 841);
      final int bottom = (originY + yMax).ceil().clamp(0, 841);
      int n = 0;
      for (int y = top; y <= bottom; y++) {
        for (int x = 0; x < 595; x++) {
          final int i = (y * 595 + x) * 4;
          if (bytes[i] > 170 && bytes[i + 1] < 100 && bytes[i + 2] < 100) n++;
        }
      }
      return n;
    }

    expect(
      reds(plain.rgba, yMin: 0, yMax: 100),
      0,
      reason: 'baseline emphasis has no red marks',
    );
    final double y0 = baseItems.first.y;
    final double h = baseItems.first.height;
    expect(
      reds(under.rgba, yMin: y0, yMax: y0 + h),
      greaterThan(30),
      reason: 'under marks appear next to emphasized glyphs',
    );
    expect(
      reds(under.rgba, yMin: y0 + h + 3, yMax: y0 + h + 50),
      0,
      reason: 'under marks stay in the emphasized line',
    );
    final int overTop = reds(over.rgba, yMin: y0 - 8, yMax: y0 + h * 0.35);
    final int overBottom = reds(
      over.rgba,
      yMin: y0 + h * 0.55,
      yMax: y0 + h + 8,
    );
    expect(overTop, greaterThan(20), reason: 'over marks draw above glyphs');
    expect(
      overBottom,
      lessThan(overTop ~/ 2),
      reason: 'over marks stay above midline, not under',
    );
  });
}
