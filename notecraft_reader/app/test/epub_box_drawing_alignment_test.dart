// Box-drawing tree characters are transparent in text paint and redrawn as
// geometric strokes over native glyph advances/boxes. This is a native raster
// regression: actual pixels across line boundaries must be continuous, with
// no dependence on a terminal font happening to be tall enough at this zoom.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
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

TextSpan? _spanWith(TextSpan root, String needle) {
  if ((root.text ?? '').contains(needle)) return root;
  for (final InlineSpan c in root.children ?? const <InlineSpan>[]) {
    if (c is TextSpan) {
      final TextSpan? f = _spanWith(c, needle);
      if (f != null) return f;
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tree code glyphs advance natively and geometric strokes connect across lines', () async {
    const String cascadia = 'C:/Windows/Fonts/CascadiaMono.ttf';
    const String arial = 'C:/Windows/Fonts/arial.ttf';
    if (!File(cascadia).existsSync() || !File(arial).existsSync()) {
      // Windows without optional Cascadia font still keeps the fallback chain;
      // this raster regression is meaningful only where the tall font exists.
      return;
    }
    Future<ByteData> bytes(String p) async =>
        ByteData.sublistView(Uint8List.fromList(File(p).readAsBytesSync()));
    final FontLoader cf = FontLoader('Cascadia Mono');
    cf.addFont(bytes(cascadia));
    await cf.load();
    final FontLoader af = FontLoader('Arial');
    af.addFont(bytes(arial));
    await af.load();

    final ChapterContent c = parseChapterHtml(
      '<html><head><style>p{font-size:13.5pt;line-height:1.25em;margin:0}</style></head><body><p>│　mimetype</p><p>├─META-INF</p><p>│　container.xml</p><p>└─OEBPS</p></body></html>',
      basePath: 'OEBPS/text/tree.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage(null).copyWith(
        bodySize: 18,
        fontFamily: 'Arial',
        latinFontFamily: 'Arial',
        fontFamilyFallback: const <String>[],
      ),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final List<TextItem> lines = page.items.whereType<TextItem>().toList();
    expect(lines, hasLength(4));
    final TextSpan root = lines.first.painter.text! as TextSpan;
    final TextSpan symbol = _spanWith(root, '│')!;
    expect(symbol.style!.fontFamily, 'Cascadia Mono');
    expect(symbol.style!.color?.a, 0, reason: 'native glyph is transparent; vector strokes carry the ink');
    expect(symbol.style!.decorationColor, const ui.Color(0xFF000000));
    expect(symbol.style!.fontFamilyFallback, contains('Consolas'));
    expect(lines.first.painter.plainText, contains('mimetype'));
    expect(lines.first.painter.plainText, startsWith('│'));

    // Rasterize with native Paragraph glyphs and inspect the vertical stroke.
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 595, 842),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image img = await rec.endRecording().toImage(595, 842);
    final ByteData rgba = (await img.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    img.dispose();
    // Glyph coverage extends outside the line's selection box on purpose, so
    // scan the actual painted stroke through the full four-line tree height.
    // (The raster was visually checked: one unbroken vertical line.)
    final int originX = page.contentOrigin.dx.round();
    final int originY = page.contentOrigin.dy.round();
    final List<({double xTop, double xBottom, double centerX})> spans =
        <({double xTop, double xBottom, double centerX})>[];
    for (final TextItem line in lines) {
      final TextBox box = line.painter
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .first;
      spans.add((
        xTop: line.y + box.top,
        xBottom: line.y + box.bottom,
        centerX: line.x + box.left + (box.right - box.left) / 2,
      ));
    }
    bool hasInkAt(double px, double py) {
      final int x = px.round(), y = py.round();
      for (int dx = 2; dx <= 6; dx++) {
        final int r = rgba.getUint8((y * 595 + x + dx) * 4);
        if (r < 220) return true;
      }
      return false;
    }

    // The first/last lines' bars must meet across every line boundary.
    for (int i = 0; i < 3; i++) {
      final double a = spans[i].xBottom, b = spans[i + 1].xTop;
      // Glyph strokes extend past the selection box, so inspect the actual
      // join around the upper line's box bottom.
      final int boundary = spans[i].xBottom.floor();
      final int top = boundary - 4;
      final int bottom = boundary + 5;
      int blank = 0;
      for (int y = top; y <= bottom; y++) {
        if (!hasInkAt(originX.toDouble(), originY + y.toDouble())) blank++;
      }
      expect(
        blank,
        0,
        reason:
            'vertical alignment bar must not have gaps through line boundary ${i + 1} (a=${a.toStringAsFixed(1)}, b=${b.toStringAsFixed(1)})',
      );
    }
  });
}
