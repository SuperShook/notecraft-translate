import 'dart:typed_data';
import 'dart:ui' as ui;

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

/// Tall three-band pattern (red/green/blue, 100 px each) so a background that
/// restarts on each page produces visibly different colour from one continuous
/// background sliced at page breaks.
Future<ui.Image> _tallPattern() async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  const List<ui.Color> bands = <ui.Color>[
    ui.Color(0xFFFF0000),
    ui.Color(0xFF00FF00),
    ui.Color(0xFF0000FF),
  ];
  for (int y = 0; y < 5000; y += 100) {
    c.drawRect(
      ui.Rect.fromLTWH(0, y.toDouble(), 40, 100),
      ui.Paint()..color = bands[(y ~/ 100) % 3],
    );
  }
  return rec.endRecording().toImage(40, 5000);
}

Future<ui.Image> _quadrantTile() async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    const ui.Rect.fromLTWH(0, 0, 10, 10),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  c.drawRect(
    const ui.Rect.fromLTWH(10, 0, 10, 10),
    ui.Paint()..color = const ui.Color(0xFF0000FF),
  );
  c.drawRect(
    const ui.Rect.fromLTWH(0, 10, 10, 10),
    ui.Paint()..color = const ui.Color(0xFF00FF00),
  );
  c.drawRect(
    const ui.Rect.fromLTWH(10, 10, 10, 10),
    ui.Paint()..color = const ui.Color(0xFFFFFF00),
  );
  return rec.endRecording().toImage(20, 20);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('one flowing decorated group slices radius, shadow and image background across pages', () async {
    final ui.Image pattern = await _tallPattern();
    final StringBuffer body = StringBuffer('<div class="card">');
    for (int i = 0; i < 45; i++) {
      body.write('<p>第${i + 1}段正文必须保持完整，圆角与外阴影只属于同一个结构盒，不在分页处重复生成。</p>');
    }
    body.write('</div>');
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.card{width:300px;margin:0 auto;padding:20px;border:6px solid #333333;border-radius:40px;background-color:#eeeeee;background-image:url("../Images/tall.png");background-repeat:no-repeat;background-size:auto auto;position:left top;background-position:left top;box-shadow:10px 10px 0 #0000ff}.card p{margin:0 0 8px 0}</style></head><body>$body</body></html>',
      basePath: 'OEBPS/Text/card.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.groups, hasLength(1));
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String path) async => pattern,
    );
    final List<({int page, ContainerBackdropItem bd})> frags =
        <({int page, ContainerBackdropItem bd})>[];
    for (int p = 0; p < layout.pages.length; p++) {
      for (final ContainerBackdropItem bd in layout.pages[p].backdrops) {
        if (bd.box != null) frags.add((page: p, bd: bd));
      }
    }
    expect(
      frags.length,
      greaterThanOrEqualTo(3),
      reason: 'fixture must really cross pages',
    );
    expect(frags.first.bd.startsBox, isTrue);
    expect(frags.first.bd.endsBox, isFalse);
    expect(frags[1].bd.startsBox, isFalse);
    expect(frags[1].bd.endsBox, isFalse);
    expect(frags.last.bd.startsBox, isFalse);
    expect(frags.last.bd.endsBox, isTrue);
    for (final ({int page, ContainerBackdropItem bd}) f in frags) {
      expect(f.bd.fullBox, isNotNull);
      expect(f.bd.radiusTopLeftX, closeTo(30, 0.01));
      expect(f.bd.radiusBottomRightX, closeTo(30, 0.01));
      expect(f.bd.backgroundImage, same(pattern));
      expect(f.bd.box?.boxShadow, contains('#0000ff'));
    }

    Future<Uint8List> render(int pageIndex) async {
      final LaidOutPage page = layout.pages[pageIndex];
      final int w = 595, h = 842;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(w, h);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      return Uint8List.fromList(
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      );
    }

    final Map<int, Uint8List> shots = <int, Uint8List>{};
    for (final int p in frags.map((f) => f.page).toSet()) {
      shots[p] = await render(p);
    }
    (int, int, int) pixel(int page, double x, double y) {
      final ui.Offset origin = layout.pages[page].contentOrigin;
      final int ix = (origin.dx + x).round(), iy = (origin.dy + y).round();
      final int i = (iy * 595 + ix) * 4;
      final Uint8List b = shots[page]!;
      return (b[i], b[i + 1], b[i + 2]);
    }

    bool white((int, int, int) c) => c.$1 > 248 && c.$2 > 248 && c.$3 > 248;
    bool dark((int, int, int) c) => c.$1 < 80 && c.$2 < 80 && c.$3 < 80;
    bool blue((int, int, int) c) => c.$3 > 220 && c.$1 < 40 && c.$2 < 40;

    final ({int page, ContainerBackdropItem bd}) first = frags.first;
    final ({int page, ContainerBackdropItem bd}) middle = frags[1];
    final ({int page, ContainerBackdropItem bd}) last = frags.last;
    // Radius belongs to whole box: only top corners of first and bottom
    // corners of last are cut; continuation edges must stay square.
    expect(
      white(pixel(first.page, first.bd.x + 1.5, first.bd.y + 1.5)),
      isTrue,
      reason: 'first fragment top-left rounded',
    );
    expect(
      dark(
        pixel(first.page, first.bd.x + 1.5, first.bd.y + first.bd.height - 1.5),
      ),
      isTrue,
      reason: 'first fragment bottom-left continues square',
    );
    expect(
      dark(pixel(middle.page, middle.bd.x + 1.5, middle.bd.y + 1.5)),
      isTrue,
      reason: 'middle fragment top-left must not be rounded',
    );
    expect(
      dark(
        pixel(
          middle.page,
          middle.bd.x + 1.5,
          middle.bd.y + middle.bd.height - 1.5,
        ),
      ),
      isTrue,
      reason: 'middle fragment bottom-left must not be rounded',
    );
    expect(
      dark(pixel(last.page, last.bd.x + 1.5, last.bd.y + 1.5)),
      isTrue,
      reason: 'last fragment top-left continues square',
    );
    expect(
      white(
        pixel(last.page, last.bd.x + 1.5, last.bd.y + last.bd.height - 1.5),
      ),
      isTrue,
      reason: 'last fragment bottom-left rounded',
    );
    expect(
      white(
        pixel(first.page, first.bd.x + first.bd.width - 1.5, first.bd.y + 1.5),
      ),
      isTrue,
      reason: 'first fragment top-right rounded',
    );
    expect(
      dark(pixel(last.page, last.bd.x + last.bd.width - 1.5, last.bd.y + 1.5)),
      isTrue,
      reason: 'last fragment top-right continues square',
    );
    // The centered box no longer runs off the paper, so its 10px/7.5pt shadow
    // is genuinely visible through the transparent rounded corner underneath.
    final (int, int, int) corner = pixel(
      last.page,
      last.bd.x + last.bd.width - 1.5,
      last.bd.y + last.bd.height - 1.5,
    );
    expect(
      corner.$3,
      greaterThan(corner.$1 + 20),
      reason:
          'last fragment bottom-right is rounded; partial blue shadow (${corner}) shows instead of opaque box fill',
    );
    expect(corner.$3, greaterThan(240));

    // Outer shadow sides continue through every fragment; no bottom shadow
    // appears at a page break and no top shadow appears on continuation pages.
    for (final ({int page, ContainerBackdropItem bd}) f in frags) {
      final (int, int, int) side = pixel(
        f.page,
        f.bd.x + f.bd.width + 3,
        f.bd.y + f.bd.height / 2,
      );
      expect(
        blue(side),
        isTrue,
        reason: 'blue side shadow on page ${f.page + 1}: $side',
      );
    }
    expect(
      white(
        pixel(
          first.page,
          first.bd.x + first.bd.width / 2,
          first.bd.y + first.bd.height + 2,
        ),
      ),
      isTrue,
      reason: 'no horizontal shadow at first page break',
    );
    expect(
      white(
        pixel(middle.page, middle.bd.x + middle.bd.width / 2, middle.bd.y - 2),
      ),
      isTrue,
      reason: 'no top shadow at continuation page start',
    );
    expect(
      blue(
        pixel(
          last.page,
          last.bd.x + last.bd.width / 2,
          last.bd.y + last.bd.height + 3,
        ),
      ),
      isTrue,
      reason: 'complete-box bottom shadow appears on last fragment',
    );

    // Background image is positioned once against the complete box. Expected
    // band is computed from virtual offset inside the full box; a per-page
    // restart would always show the red first band.
    for (int i = 0; i < frags.length; i++) {
      final ({int page, ContainerBackdropItem bd}) f = frags[i];
      final ui.Rect full = f.bd.fullBox!;
      final double fragStartVirtual = f.bd.y - full.top;
      final double extra = f.bd.height > 120 ? 80 : f.bd.height * 0.45;
      final double sampleY = f.bd.y + extra;
      final double relPt = (sampleY - full.top) - 4.5; // border-top 6px
      if (relPt < 0 || relPt > 5000 * 0.75 - 4) continue;
      final int band = ((relPt / 0.75) ~/ 100) % 3;
      final (int, int, int) c = pixel(f.page, f.bd.x + 8, sampleY);
      final bool ok = band == 0
          ? (c.$1 > 235 && c.$2 < 30 && c.$3 < 30)
          : band == 1
          ? (c.$2 > 235 && c.$1 < 30 && c.$3 < 30)
          : (c.$3 > 235 && c.$1 < 30 && c.$2 < 30);
      expect(
        ok,
        isTrue,
        reason:
            'page ${f.page + 1} fragment $i virtual ${relPt.toStringAsFixed(1)}pt expects band $band, got $c (fragStart ${fragStartVirtual.toStringAsFixed(1)})',
      );
    }
    // Texts remain intact and unchanged in order.
    final String all = content.blocks.map((Block b) => b.plainText).join();
    for (int i = 0; i < 45; i++) {
      expect(all, contains('第${i + 1}段正文'));
    }
    pattern.dispose();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('group outline follows complete rounded box and only closes at first/last fragment', () async {
    final StringBuffer body = StringBuffer('<div class="outlinecard">');
    for (int i = 0; i < 45; i++) {
      body.write('<p>圆角外轮廓续页正文${i + 1}：描边不能在每个分页断口重新封口。</p>');
    }
    body.write('</div>');
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.outlinecard{width:300px;margin:0 auto;padding:20px;border-radius:40px;background-color:#ff0000;outline:#00ffff solid 4px;outline-offset:4px}.outlinecard p{margin:0 0 8px 0}</style></head><body>$body</body></html>',
      basePath: 'OEBPS/Text/outlinecard.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String path) async => null,
    );
    final List<({int page, ContainerBackdropItem bd})> frags =
        <({int page, ContainerBackdropItem bd})>[];
    for (int p = 0; p < layout.pages.length; p++) {
      for (final ContainerBackdropItem bd in layout.pages[p].backdrops) {
        if (bd.box != null) frags.add((page: p, bd: bd));
      }
    }
    expect(frags.length, greaterThanOrEqualTo(3));
    final Map<int, Uint8List> shots = <int, Uint8List>{};
    for (final int p in frags.map((f) => f.page).toSet()) {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 595, 842),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, layout.pages[p], colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(595, 842);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      shots[p] = Uint8List.fromList(
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      );
    }
    (int, int, int) pixel(int page, double x, double y) {
      final ui.Offset origin = layout.pages[page].contentOrigin;
      final int ix = (origin.dx + x).round(), iy = (origin.dy + y).round();
      final int i = (iy * 595 + ix) * 4;
      final Uint8List b = shots[page]!;
      return (b[i], b[i + 1], b[i + 2]);
    }

    bool cyan((int, int, int) c) => c.$1 < 55 && c.$2 > 210 && c.$3 > 210;
    bool white((int, int, int) c) => c.$1 > 248 && c.$2 > 248 && c.$3 > 248;
    final ({int page, ContainerBackdropItem bd}) first = frags.first;
    final ({int page, ContainerBackdropItem bd}) middle = frags[1];
    final ({int page, ContainerBackdropItem bd}) last = frags.last;
    expect(
      cyan(
        pixel(first.page, first.bd.x + first.bd.width / 2, first.bd.y - 4.5),
      ),
      isTrue,
      reason: 'top outline on first fragment',
    );
    int arc = 0;
    for (int k = 3; k <= 9; k++) {
      if (cyan(
        pixel(first.page, first.bd.x + k.toDouble(), first.bd.y + k.toDouble()),
      ))
        arc++;
    }
    expect(
      arc,
      greaterThan(0),
      reason: 'first fragment outline curves around top-left radius',
    );
    for (final ({int page, ContainerBackdropItem bd}) f in frags) {
      final (int, int, int) side = pixel(
        f.page,
        f.bd.x - 4.5,
        f.bd.y + f.bd.height / 2,
      );
      expect(
        cyan(side),
        isTrue,
        reason: 'left outline continues on page ${f.page + 1}: $side',
      );
    }
    expect(
      white(
        pixel(
          first.page,
          first.bd.x + first.bd.width / 2,
          first.bd.y + first.bd.height + 4,
        ),
      ),
      isTrue,
      reason: 'no closing outline at first page break',
    );
    expect(
      white(
        pixel(middle.page, middle.bd.x + middle.bd.width / 2, middle.bd.y - 4),
      ),
      isTrue,
      reason: 'no reopening outline at continuation page top',
    );
    expect(
      cyan(
        pixel(
          last.page,
          last.bd.x + last.bd.width / 2,
          last.bd.y + last.bd.height + 4.5,
        ),
      ),
      isTrue,
      reason: 'bottom outline appears on last fragment',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('dotted, dashed and double rounded outlines stay sliced across flowing group pages', () async {
    for (final ({String style, double width}) mode
        in <({String style, double width})>[
          (style: 'dotted', width: 4),
          (style: 'dashed', width: 4),
          (style: 'double', width: 12),
        ]) {
      final StringBuffer body = StringBuffer('<div class="outlinecard">');
      for (int i = 0; i < 45; i++) {
        body.write('<p>${mode.style}轮廓续页正文${i + 1}：每个片段共用完整盒的同一条描边路径。</p>');
      }
      body.write('</div>');
      final ChapterContent content = parseChapterHtml(
        '<html><head><style>.outlinecard{width:300px;margin:0 auto;padding:20px;border-radius:40px;background-color:#ff0000;outline:#0000ff ${mode.style} ${mode.width}px;outline-offset:4px}.outlinecard p{margin:0 0 8px 0}</style></head><body>$body</body></html>',
        basePath: 'OEBPS/Text/outline_${mode.style}.xhtml',
        resolveHref: resolveHref,
      );
      final ChapterLayout layout = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: const EbookTypo(
          bodySize: 16,
          fontFamily: 'Noto Sans',
          fontFamilyFallback: <String>[],
        ),
        colors: _colors,
        imageLoader: (String path) async => null,
      );
      final List<({int page, ContainerBackdropItem bd})> frags =
          <({int page, ContainerBackdropItem bd})>[];
      for (int p = 0; p < layout.pages.length; p++) {
        for (final ContainerBackdropItem bd in layout.pages[p].backdrops) {
          if (bd.box != null) frags.add((page: p, bd: bd));
        }
      }
      expect(frags.length, greaterThanOrEqualTo(3), reason: mode.style);
      final Map<int, Uint8List> shots = <int, Uint8List>{};
      for (final int p in frags.map((f) => f.page).toSet()) {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        final ui.Canvas canvas = ui.Canvas(rec);
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 595, 842),
          ui.Paint()..color = const ui.Color(0xFFFFFFFF),
        );
        paintLaidOutPage(canvas, layout.pages[p], colors: _colors);
        final ui.Image im = await rec.endRecording().toImage(595, 842);
        final ByteData raw = (await im.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        im.dispose();
        shots[p] = Uint8List.fromList(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        );
      }
      bool isBlue(int page, int x, int y) {
        final ui.Offset o = layout.pages[page].contentOrigin;
        final int ix = (o.dx + x).round(), iy = (o.dy + y).round();
        if (ix < 0 || ix >= 595 || iy < 0 || iy >= 842) return false;
        final Uint8List b = shots[page]!;
        final int i = (iy * 595 + ix) * 4;
        return b[i + 2] > 150 &&
            b[i + 2] > b[i] + 50 &&
            b[i + 2] > b[i + 1] + 50;
      }

      int countBlueIn(
        int page,
        double left,
        double top,
        double right,
        double bottom,
      ) {
        int n = 0;
        for (int y = top.floor(); y <= bottom.ceil(); y++) {
          for (int x = left.floor(); x <= right.ceil(); x++) {
            if (isBlue(page, x, y)) n++;
          }
        }
        return n;
      }

      final ({int page, ContainerBackdropItem bd}) first = frags.first;
      final ({int page, ContainerBackdropItem bd}) middle = frags[1];
      final ({int page, ContainerBackdropItem bd}) last = frags.last;
      final double ow = mode.width * 0.75;
      final double offset = 3.0;
      final double centerline = offset + ow / 2;
      // A side segment inside the middle fragment must contain real ink.
      final double scanTop = middle.bd.y + middle.bd.height * 0.3;
      final double scanBottom = scanTop + 80;
      final int sideBlue = countBlueIn(
        middle.page,
        middle.bd.x - centerline - 1.5,
        scanTop,
        middle.bd.x - centerline + 1.5,
        scanBottom,
      );
      expect(
        sideBlue,
        greaterThan(10),
        reason: '${mode.style} side outline ink exists',
      );
      if (mode.style == 'double') {
        // 12px=9pt: inner ring centred 4.5pt out, outer ring centred 10.5pt out.
        // Each ring is 3pt wide; 7.5pt out is the paper gap between them.
        final int inner = countBlueIn(
          middle.page,
          middle.bd.x - 6,
          scanTop,
          middle.bd.x - 3,
          scanBottom,
        );
        final int outer = countBlueIn(
          middle.page,
          middle.bd.x - 12,
          scanTop,
          middle.bd.x - 9,
          scanBottom,
        );
        // Stay strictly inside the paper interval (-9pt, -6pt): including its
        // edges samples antialiased pixels belonging to the two ring strokes.
        final double gapCenter = middle.bd.x - 7.5;
        final int gap = countBlueIn(
          middle.page,
          gapCenter,
          scanTop,
          gapCenter,
          scanBottom,
        );
        expect(inner, greaterThan(100), reason: 'inner double ring continues');
        expect(outer, greaterThan(100), reason: 'outer double ring continues');
        expect(
          gap,
          0,
          reason: 'paper gap between double rings stays clear on continuation fragment',
        );
      } else {
        // Both dotted and dashed outlines have periodic gaps. The side scan is
        // 81 rows x 4 px; a solid side would fill hundreds of pixels.
        final int solidLike = ((scanBottom - scanTop + 1) * 4 * 0.8).round();
        expect(
          sideBlue,
          lessThan(solidLike),
          reason: '${mode.style} continuation side has real gaps: $sideBlue',
        );
      }
      // No horizontal closure at continuation page cuts.
      expect(
        countBlueIn(
          middle.page,
          middle.bd.x + 20,
          middle.bd.y - offset - ow - 2,
          middle.bd.x + middle.bd.width - 20,
          middle.bd.y - offset + 1,
        ),
        0,
        reason: '${mode.style} no outline reopening at continuation page top',
      );
      expect(
        countBlueIn(
          first.page,
          first.bd.x + 20,
          first.bd.y + first.bd.height + offset - 1,
          first.bd.x + first.bd.width - 20,
          first.bd.y + first.bd.height + offset + ow + 2,
        ),
        0,
        reason: '${mode.style} no outline closing at first page break',
      );
      // True outer top/bottom arcs do have ink on first/last fragments.
      expect(
        countBlueIn(
          first.page,
          first.bd.x + 20,
          first.bd.y - offset - ow - 2,
          first.bd.x + first.bd.width - 20,
          first.bd.y - offset + 1,
        ),
        greaterThan(0),
        reason: '${mode.style} top outline on first fragment',
      );
      expect(
        countBlueIn(
          last.page,
          last.bd.x + 20,
          last.bd.y + last.bd.height + offset - 1,
          last.bd.x + last.bd.width - 20,
          last.bd.y + last.bd.height + offset + ow + 2,
        ),
        greaterThan(0),
        reason: '${mode.style} bottom outline on last fragment',
      );
      final String plain = content.blocks.map((Block b) => b.plainText).join();
      expect(plain, contains('${mode.style}轮廓续页正文1'));
      expect(plain, contains('${mode.style}轮廓续页正文45'));
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('linear-gradient background is painted once in full-box space and sliced across pages', () async {
    final StringBuffer body = StringBuffer('<div class="gradcard">');
    for (int i = 0; i < 45; i++) {
      body.write('<p>渐变续页正文${i + 1}：纵向渐变必须沿整个盒连续变化，不能在每页顶部重新从红开始。</p>');
    }
    body.write('</div>');
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.gradcard{width:300px;margin:0 auto;padding:20px;border-radius:40px;background-image:linear-gradient(to bottom,#ff0000 0%,#0000ff 100%)}.gradcard p{margin:0 0 8px 0}</style></head><body>$body</body></html>',
      basePath: 'OEBPS/Text/gradcard.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.groups, hasLength(1));
    expect(
      content.groups.single.backgroundImagePath,
      startsWith('linear-gradient(180.0000|'),
    );
    int loads = 0;
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String path) async {
        loads++;
        return null;
      },
    );
    expect(loads, 0, reason: 'gradient must never hit package image loader');
    final List<({int page, ContainerBackdropItem bd})> frags =
        <({int page, ContainerBackdropItem bd})>[];
    for (int p = 0; p < layout.pages.length; p++) {
      for (final ContainerBackdropItem bd in layout.pages[p].backdrops) {
        if (bd.box != null) frags.add((page: p, bd: bd));
      }
    }
    expect(frags.length, greaterThanOrEqualTo(3));
    for (final f in frags) {
      expect(f.bd.backgroundImage, isNull);
      expect(f.bd.backgroundGradient, startsWith('linear-gradient(180.0000|'));
    }
    final Map<int, Uint8List> shots = <int, Uint8List>{};
    for (final int p in frags.map((f) => f.page).toSet()) {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 595, 842),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, layout.pages[p], colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(595, 842);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      shots[p] = Uint8List.fromList(
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      );
    }
    double minT = 1, maxT = 0;
    for (final f in frags) {
      final ui.Rect full = f.bd.fullBox!;
      final double sampleY = f.bd.y + f.bd.height * 0.25;
      final double t = ((sampleY - full.top) / full.height).clamp(0.0, 1.0);
      minT = t < minT ? t : minT;
      maxT = t > maxT ? t : maxT;
      final int ix = (layout.pages[f.page].contentOrigin.dx + f.bd.x + 8)
          .round();
      final int iy = (layout.pages[f.page].contentOrigin.dy + sampleY).round();
      final int off = (iy * 595 + ix) * 4;
      final Uint8List b = shots[f.page]!;
      final int r = b[off], g = b[off + 1], bl = b[off + 2];
      final double expectedR = 255 * (1 - t), expectedB = 255 * t;
      expect(
        (r - expectedR).abs(),
        lessThan(14),
        reason:
            'page ${f.page + 1} t=${t.toStringAsFixed(3)} red=$r expected≈${expectedR.toStringAsFixed(1)}',
      );
      expect(
        (bl - expectedB).abs(),
        lessThan(14),
        reason:
            'page ${f.page + 1} t=${t.toStringAsFixed(3)} blue=$bl expected≈${expectedB.toStringAsFixed(1)}',
      );
      expect(g, lessThan(18));
    }
    expect(
      maxT - minT,
      greaterThan(0.25),
      reason:
          'samples actually cover different positions along the full gradient',
    );
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('repeating background tile keeps one phase across all fragments of a flowing group', () async {
    final ui.Image tile = await _quadrantTile();
    final StringBuffer body = StringBuffer('<div class="tilebox">');
    for (int i = 0; i < 45; i++) {
      body.write('<p>铺图续页正文${i + 1}：背景必须沿同一个完整盒连续平铺。</p>');
    }
    body.write('</div>');
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.tilebox{width:300px;margin:0 auto;padding:20px;border:6px solid #333333;border-radius:40px;background-color:#eeeeee;background-image:url("../Images/quad.png");background-repeat:repeat;background-position:left top}.tilebox p{margin:0 0 8px 0}</style></head><body>$body</body></html>',
      basePath: 'OEBPS/Text/tilecard.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String path) async => tile,
    );
    final List<({int page, ContainerBackdropItem bd})> frags =
        <({int page, ContainerBackdropItem bd})>[];
    for (int p = 0; p < layout.pages.length; p++) {
      for (final ContainerBackdropItem bd in layout.pages[p].backdrops) {
        if (bd.box != null) frags.add((page: p, bd: bd));
      }
    }
    expect(frags.length, greaterThanOrEqualTo(3));
    final Map<int, Uint8List> shots = <int, Uint8List>{};
    for (final int p in frags.map((f) => f.page).toSet()) {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 595, 842),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, layout.pages[p], colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(595, 842);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      shots[p] = Uint8List.fromList(
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
      );
    }
    bool sawBottomGreen = false;
    for (int i = 0; i < frags.length; i++) {
      final ({int page, ContainerBackdropItem bd}) f = frags[i];
      final ui.Rect full = f.bd.fullBox!;
      const double extraY = 24;
      const double sampleXOffset = 8;
      final double virtualStart = f.bd.y - full.top;
      // Image origin is the full border box inset by 6px=4.5pt. Tile 20px=15pt,
      // quadrant 10px=7.5pt; x rel=3.5pt is in the left column.
      final double relImgY = virtualStart + extraY - 4.5;
      final double phase = relImgY % 15.0;
      final bool bottomRow = phase >= 7.5;
      final int ix =
          (layout.pages[f.page].contentOrigin.dx + f.bd.x + sampleXOffset)
              .round();
      final int iy = (layout.pages[f.page].contentOrigin.dy + f.bd.y + extraY)
          .round();
      final int off = (iy * 595 + ix) * 4;
      final Uint8List b = shots[f.page]!;
      final (int, int, int) c = (b[off], b[off + 1], b[off + 2]);
      final bool ok = bottomRow
          ? (c.$2 > 235 && c.$1 < 35 && c.$3 < 35)
          : (c.$1 > 235 && c.$2 < 35 && c.$3 < 35);
      expect(
        ok,
        isTrue,
        reason:
            'fragment $i page ${f.page + 1} virtualStart=${virtualStart.toStringAsFixed(2)} relY=${relImgY.toStringAsFixed(2)} phase=${phase.toStringAsFixed(2)} expected ${bottomRow ? 'green' : 'red'}, got $c',
      );
      if (bottomRow) sawBottomGreen = true;
    }
    expect(
      sawBottomGreen,
      isTrue,
      reason: 'at least one continuation fragment must show the shifted green row, unlike a per-page restart',
    );
    // Verify source text remains complete and in order.
    final String plain = content.blocks.map((Block b) => b.plainText).join();
    for (int i = 0; i < 45; i++) {
      expect(plain, contains('铺图续页正文${i + 1}'));
    }
    tile.dispose();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
