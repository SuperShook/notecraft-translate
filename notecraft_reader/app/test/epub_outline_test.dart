import 'dart:typed_data';
import 'dart:ui' as ui;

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('fixed decoration boxes paint outline outside border box without adding layout thickness', () async {
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>.b{width:200px;height:100px;background-color:#ff0000;outline-style:dotted;outline-width:4px;outline-color:#0000ff;outline-offset:5px}</style></head><body><div class="b"></div></body></html>',
      basePath: 'OEBPS/Text/outlinebox.xhtml',
      resolveHref: resolveHref,
    );
    expect(c.blocks.single.kind, BlockKind.backgroundBox);
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final CellBackgroundItem it = page.items
        .whereType<CellBackgroundItem>()
        .single;
    expect(it.outline?.style, 'dotted');
    expect(it.outline?.width, closeTo(3, 0.01));
    expect(it.outlineOffset, closeTo(3.75, 0.01));
    expect(
      it.width,
      closeTo(150, 0.01),
    ); // 200px -> 150pt, outline adds no layout width.
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List rgba = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    bool blue(int x, int y) {
      final int i = (y * 600 + x) * 4;
      return rgba[i] < 40 && rgba[i + 1] < 40 && rgba[i + 2] > 220;
    }

    bool red(int x, int y) {
      final int i = (y * 600 + x) * 4;
      return rgba[i] > 235 && rgba[i + 1] < 30 && rgba[i + 2] < 30;
    }

    final int left = (page.contentOrigin.dx + it.x).round();
    final int top = (page.contentOrigin.dy + it.y).round();
    final int right = (page.contentOrigin.dx + it.x + it.width).round();
    int dots = 0;
    for (int y = top - 7; y <= top - 3; y++) {
      int n = 0;
      for (int x = left; x <= right; x++) if (blue(x, y)) n++;
      dots = n > dots ? n : dots;
    }
    expect(
      dots,
      greaterThan(12),
      reason: 'blue dotted outline visible outside top edge',
    );
    // Outline pixels should not appear 3pt beyond its outer edge.
    int outside = 0;
    for (int y = top - 10; y < top - 8; y++) {
      for (int x = left; x <= right; x++) if (blue(x, y)) outside++;
    }
    expect(outside, 0);
    expect(
      red(left + 10, top + 10),
      isTrue,
      reason: 'red background fills fixed box inside outline',
    );
  });

  test('outline shorthand and offset are parsed and painted outside authored border', () async {
    final CssDecl d = CssSheet.parseInline(
      'outline: #f75555 dotted 2px; outline-offset: 5px',
    );
    expect(d.box?.outline?.width, '2px');
    expect(d.box?.outline?.style, 'dotted');
    expect(d.box?.outline?.colorArgb, 0xFFF75555);
    expect(d.box?.outlineOffset, '5px');
    expect(d.box?.hasOutline, isTrue);
    expect(
      CssSheet.parseInline('outline-offset:17%').box?.outlineOffset,
      isNull,
    );
    final CssDecl longs = CssSheet.parseInline(
      'outline-width:4px; outline-style:dotted; outline-color:#0000ff; outline-offset:5px',
    );
    expect(longs.box?.outline?.width, '4px');
    expect(longs.box?.outline?.style, 'dotted');
    expect(longs.box?.outline?.colorArgb, 0xFF0000FF);
    expect(longs.box?.outlineOffset, '5px');
    final CssDecl overridden = CssSheet.parseInline(
      'outline:#0000ff dotted 4px; outline-width:8px; outline-style:dashed; outline-color:#00ff00',
    );
    expect(overridden.box?.outline?.width, '8px');
    expect(overridden.box?.outline?.style, 'dashed');
    expect(overridden.box?.outline?.colorArgb, 0xFF00FF00);
    expect(CssSheet.parseInline('outline-width:bogus').box, isNull);

    final ChapterContent c = parseChapterHtml(
      '<html><head><style>.demo{width:200px;padding:5px;border:1px solid #f75555;outline:#f75555 dotted 2px;outline-offset:5px;font-size:.85em;text-align:center}</style></head><body><div class="demo"><p>描边演示</p></div></body></html>',
      basePath: 'OEBPS/Text/outline.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final ContainerBackdropItem bd = page.backdrops.single;
    expect(bd.box?.outline?.style, 'dotted');
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 595, 842),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(595, 842);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List rgba = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    int countRed(int y) {
      int n = 0;
      for (int x = 0; x < 595; x++) {
        final int i = (y * 595 + x) * 4;
        if (rgba[i] > 220 && rgba[i + 1] < 130 && rgba[i + 2] < 130) n++;
      }
      return n;
    }

    final int oy = page.contentOrigin.dy.round(),
        ox = page.contentOrigin.dx.round();
    final int top = (oy + bd.y - 5).floor();
    int dots = 0;
    for (int y = top - 2; y <= top + 2; y++)
      dots = dots > countRed(y) ? dots : countRed(y);
    expect(
      dots,
      greaterThan(15),
      reason: 'red dotted outline must be visible outside the border',
    );
    // Nothing paints beyond the outline outer edge (offset 3.75pt + width 1.5pt).
    final int outerTop = (oy + bd.y - 5.25).floor();
    expect(countRed(outerTop - 4), 0);
    expect(ox, greaterThanOrEqualTo(0));
  });
}
