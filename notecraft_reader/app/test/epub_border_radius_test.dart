import 'dart:math' as math;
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

Future<({Uint8List bytes, LaidOutPage page, CellBackgroundItem item})> _raster(
  String style,
  int w,
  int h,
) async {
  final ChapterContent c = parseChapterHtml(
    '<html><head><style>.b{$style}</style></head><body><div class="b"></div></body></html>',
    basePath: 'OEBPS/Text/radius.xhtml',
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
  return (
    bytes: Uint8List.fromList(
      raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    ),
    page: page,
    item: it,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('border-radius shorthand, per-corner longhands, slash and invalid values canonicalize', () {
    final CssBox a = CssSheet.parseInline('border-radius:50%').box!;
    expect(a.borderTopLeftRadius, '50%');
    expect(a.borderTopRightRadius, '50%');
    expect(a.borderBottomRightRadius, '50%');
    expect(a.borderBottomLeftRadius, '50%');
    final CssBox b = CssSheet.parseInline('border-radius:75px 65px 0 10px')
        .box!;
    expect(
      [
        b.borderTopLeftRadius,
        b.borderTopRightRadius,
        b.borderBottomRightRadius,
        b.borderBottomLeftRadius,
      ],
      ['75px', '65px', '0', '10px'],
    );
    final CssBox c = CssSheet.parseInline('border-radius:10px 20px / 5% 15%')
        .box!;
    expect(
      [
        c.borderTopLeftRadius,
        c.borderTopRightRadius,
        c.borderBottomRightRadius,
        c.borderBottomLeftRadius,
      ],
      ['10px 5%', '20px 15%', '10px 5%', '20px 15%'],
    );
    final CssBox d = CssSheet.parseInline(
      'border-radius:20px; border-top-left-radius:30px 40px',
    ).box!;
    expect(d.borderTopLeftRadius, '30px 40px');
    expect(d.borderTopRightRadius, '20px');
    expect(d.borderBottomLeftRadius, '20px');
    expect(CssSheet.parseInline('border-top-left-radius:-2px').box, isNull);
    expect(
      CssSheet.parseInline('border-radius:10px 20px 30px 40px 50px').box,
      isNull,
    );
  });

  test('fixed colored boxes paint clipped elliptical corner radii and 50 percent circles', () async {
    final r = await _raster(
      'width:150px;height:150px;background-color:#f75555;border-top-left-radius:20px;border-top-right-radius:30px;border-bottom-right-radius:40px;border-bottom-left-radius:50px',
      150,
      150,
    );
    expect(r.item.radiusTopLeftX, closeTo(15, 0.01));
    expect(r.item.radiusTopRightX, closeTo(22.5, 0.01));
    expect(r.item.radiusBottomRightX, closeTo(30, 0.01));
    expect(r.item.radiusBottomLeftX, closeTo(37.5, 0.01));
    (int, int, int) at(double dx, double dy) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    bool red((int, int, int) c) => c.$1 > 235 && c.$2 < 120 && c.$3 < 120;
    expect(at(1, 1), (
      255,
      255,
      255,
    ), reason: 'top-left 20px radius clips corner');
    expect(at(r.item.width - 2, 1), (
      255,
      255,
      255,
    ), reason: 'top-right 30px radius clips corner');
    expect(at(r.item.width - 2, r.item.height - 2), (
      255,
      255,
      255,
    ), reason: 'bottom-right 40px radius clips corner');
    expect(at(1, r.item.height - 2), (
      255,
      255,
      255,
    ), reason: 'bottom-left 50px radius clips corner');
    expect(red(at(r.item.width / 2, 5)), isTrue);
    expect(red(at(15, 15)), isTrue);
    expect(red(at(r.item.width / 2, r.item.height / 2)), isTrue);
    final (int, int, int) insideBl = at(28, r.item.height - 10);
    expect(
      insideBl.$1,
      greaterThan(235),
      reason: 'inside bottom-left arc: $insideBl',
    );

    final circle = await _raster(
      'width:150px;height:150px;background-color:#f75555;border-radius:50%',
      150,
      150,
    );
    expect(circle.item.radiusTopLeftX, closeTo(56.25, 0.01));
    (int, int, int) cat(double dx, double dy) {
      final int x = (circle.page.contentOrigin.dx + circle.item.x + dx).round();
      final int y = (circle.page.contentOrigin.dy + circle.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (circle.bytes[i], circle.bytes[i + 1], circle.bytes[i + 2]);
    }

    for (final (double, double) p in <(double, double)>[
      (1, 1),
      (110, 1),
      (110, 110),
      (1, 110),
    ]) {
      expect(cat(p.$1, p.$2), (255, 255, 255));
    }
    expect(cat(56.25, 56.25).$1, greaterThan(235));
  });

  test('rounded fixed box outline follows the elliptical border curve outside the box', () async {
    final r = await _raster(
      'width:150px;height:150px;background-color:#ff0000;border-radius:50%;outline:#00ffff solid 4px;outline-offset:5px',
      150,
      150,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    bool cyan((int, int, int) c) => c.$1 < 50 && c.$2 > 200 && c.$3 > 200;
    expect(
      cyan(at(r.item.width / 2, -5)),
      isTrue,
      reason: 'outline follows rounded top center outside the box',
    );
    expect(
      cyan(at(r.item.width + 5.25, r.item.height / 2)),
      isTrue,
      reason: 'outline follows right extreme outside circle',
    );
    int arc = 0;
    for (int k = 8; k <= 17; k++) {
      if (cyan(at(k.toDouble(), k.toDouble()))) arc++;
    }
    expect(
      arc,
      greaterThan(0),
      reason: 'outline follows the top-left circular arc instead of a square corner',
    );
    expect(
      cyan(at(1, 1)),
      isFalse,
      reason: 'no square outline corner at the clipped box corner',
    );
    expect(
      at(r.item.width / 2, r.item.height / 2).$1,
      greaterThan(235),
      reason: 'red interior remains intact',
    );
  });

  test('rounded outline dotted, dashed and double strokes follow the circular path', () async {
    const String base =
        'width:150px;height:150px;background-color:#ff0000;border-radius:50%;outline-color:#0000ff;outline-offset:5px;';
    final solid = await _raster(
      '${base}outline-style:solid;outline-width:4px',
      150,
      150,
    );
    final dotted = await _raster(
      '${base}outline-style:dotted;outline-width:4px',
      150,
      150,
    );
    final dashed = await _raster(
      '${base}outline-style:dashed;outline-width:4px',
      150,
      150,
    );
    final dbl = await _raster(
      '${base}outline-style:double;outline-width:12px',
      150,
      150,
    );
    bool blue(int r, int g, int b) => b > 150 && b > r + 50 && b > g + 50;
    (int, int, int) sample(
      ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r,
      double angle,
    ) {
      // Circle centre = 56.25pt, centreline radius = 56.25 + 5px*0.75 + 4px*0.75/2 = 61.5pt.
      final double x = r.item.x + 56.25 + 61.5 * math.cos(angle);
      final double y = r.item.y + 56.25 + 61.5 * math.sin(angle);
      final int ix = (r.page.contentOrigin.dx + x).round();
      final int iy = (r.page.contentOrigin.dy + y).round();
      final int i = (iy * 600 + ix) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    int countBlue(
      ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r,
    ) {
      int n = 0;
      for (int deg = 0; deg < 360; deg++) {
        final (int, int, int) c = sample(r, deg * math.pi / 180);
        if (blue(c.$1, c.$2, c.$3)) n++;
      }
      return n;
    }

    final int solidCount = countBlue(solid);
    final int dotCount = countBlue(dotted);
    final int dashCount = countBlue(dashed);
    expect(
      solidCount,
      greaterThan(320),
      reason: 'solid rounded outline is a continuous ring',
    );
    expect(
      dotCount,
      greaterThan(80),
      reason: 'dotted rounded outline draws visible dots on circular path',
    );
    expect(
      dashCount,
      greaterThan(80),
      reason: 'dashed rounded outline draws visible dashes on circular path',
    );
    expect(
      dotCount,
      lessThan((solidCount * 0.82).round()),
      reason: 'dotted ring has real gaps: $dotCount vs $solidCount',
    );
    expect(
      dashCount,
      lessThan((solidCount * 0.82).round()),
      reason: 'dashed ring has real gaps: $dashCount vs $solidCount',
    );
    // 12px double outline: each ring is width/3=3pt wide. Outer ring
    // centreline radius=56.25+offset3.75+width9-width/6(1.5)=67.5pt; inner
    // centreline=61.5pt. Ring edges are 66..69 and 60..63, so radius 64.5pt
    // lies in the 3pt paper gap between them.
    final ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r =
        dbl;
    (int, int, int) at(double dx, double dy) {
      final int ix = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int iy = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (iy * 600 + ix) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    final (int, int, int) outerTop = at(56.25, 56.25 - 67.5);
    final (int, int, int) gapTop = at(56.25, 56.25 - 64.5);
    final (int, int, int) innerTop = at(56.25, 56.25 - 61.5);
    expect(
      blue(outerTop.$1, outerTop.$2, outerTop.$3),
      isTrue,
      reason: 'outer double ring: $outerTop',
    );
    expect(
      blue(innerTop.$1, innerTop.$2, innerTop.$3),
      isTrue,
      reason: 'inner double ring: $innerTop',
    );
    expect(
      blue(gapTop.$1, gapTop.$2, gapTop.$3),
      isFalse,
      reason: 'double outline has a real gap between rings: $gapTop',
    );
  });

  test(
    'semi-circle radius 75px uses top elliptical radii with square bottom',
    () async {
      final r = await _raster(
        'width:150px;height:75px;background-color:#f75555;border-radius:75px 75px 0 0',
        150,
        75,
      );
      expect(r.item.radiusTopLeftX, closeTo(56.25, 0.01));
      expect(r.item.radiusTopLeftY, closeTo(56.25, 0.01));
      expect(r.item.radiusBottomLeftX, 0);
      (int, int, int) at(double dx, double dy) {
        final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
        final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
        final int i = (y * 600 + x) * 4;
        return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
      }

      bool red((int, int, int) c) => c.$1 > 235 && c.$2 < 120 && c.$3 < 120;
      expect(at(1, 1), (
        255,
        255,
        255,
      ), reason: 'upper-left square is outside semi-circle');
      expect(at(r.item.width - 2, 1), (
        255,
        255,
        255,
      ), reason: 'upper-right square is outside semi-circle');
      expect(
        red(at(r.item.width / 2, r.item.height / 2)),
        isTrue,
        reason: 'semi-circle top center is filled',
      );
      expect(
        red(at(2, r.item.height - 2)),
        isTrue,
        reason: 'bottom-left stays square and filled',
      );
      expect(
        red(at(r.item.width - 2, r.item.height - 2)),
        isTrue,
        reason: 'bottom-right stays square and filled',
      );
    },
  );
}
