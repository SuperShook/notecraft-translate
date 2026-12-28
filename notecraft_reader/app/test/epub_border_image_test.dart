// Bounded native CSS border-image slice for real guide div.test-result-style boxes:
// package-local source, numeric pixel slices, stretch only, native nine-slice colors/stretch/no-fill.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);
const EbookTypo _typo = EbookTypo(
  bodySize: 16,
  lineHeight: 1.2,
  paragraphGap: 0.4,
  indentFirstLine: false,
);

/// Non-square 100x60 source, 3x3 region colors with unequal slices 20/10/10/10.
Future<({Uint8List png, ui.Image image})> _patternPng() async {
  const int W = 100, H = 60;
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  void r(double x, double y, double w, double h, int argb) => c.drawRect(
    ui.Rect.fromLTWH(x, y, w, h),
    ui.Paint()..color = ui.Color(argb),
  );
  r(0, 0, 100, 60, 0xFF808080); // middle default gray
  r(0, 0, 10, 20, 0xFFFF0000); // TL red
  r(90, 0, 10, 20, 0xFF00FF00); // TR green
  r(0, 50, 10, 10, 0xFF0000FF); // BL blue
  r(90, 50, 10, 10, 0xFFFFFF00); // BR yellow
  r(10, 0, 80, 20, 0xFF00FFFF); // top middle cyan
  r(10, 50, 80, 10, 0xFFFF00FF); // bottom middle magenta
  r(0, 20, 10, 30, 0xFFFF8000); // left middle orange
  r(90, 20, 10, 30, 0xFF8000FF); // right middle purple
  final ui.Image img = await rec.endRecording().toImage(W, H);
  final ByteData png = (await img.toByteData(format: ui.ImageByteFormat.png))!;
  return (
    png: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    image: img,
  );
}

Future<({Uint8List rgba, int w, int h})> _render(
  LaidOutPage page, {
  String? savePng,
}) async {
  final int w = page.size.width.ceil(), h = page.size.height.ceil();
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Picture pic = rec.endRecording();
  final ui.Image out = await pic.toImage(w, h);
  final ByteData raw = (await out.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  if (savePng != null) {
    final ByteData png = (await out.toByteData(
      format: ui.ImageByteFormat.png,
    ))!;
    File(savePng).writeAsBytesSync(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
  }
  final Uint8List rgba = Uint8List.fromList(
    raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
  );
  out.dispose();
  pic.dispose();
  return (rgba: rgba, w: w, h: h);
}

(int, int, int, int) _px(Uint8List b, int w, int x, int y) {
  final int i = (y * w + x) * 4;
  return (b[i], b[i + 1], b[i + 2], b[i + 3]);
}

String _sig(ChapterLayout l) => l.pages
    .map(
      (LaidOutPage p) => p.items
          .map(
            (PageItem i) => i is TextItem
                ? 'txt:${i.x},${i.y},${i.painter.width},${i.painter.height}:${i.text}'
                : '${i.runtimeType}:${i.x},${i.y}',
          )
          .join('|'),
    )
    .join('#');
int _black(Uint8List b) {
  int n = 0;
  for (int i = 0; i < b.length; i += 4) {
    if (b[i] == 0 && b[i + 1] == 0 && b[i + 2] == 0 && b[i + 3] == 255) n++;
  }
  return n;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('border-image parser: real guide quote/180 rules, shorthand canonical slices, optional numeric width, stretch only; round/repeat/remote/data/file/escape/gradient/bad/percentage fill rejected; longhands cascade', () {
    const String base = 'OEBPS/Styles/Stylesheet.css';
    CssBox? box(String css) => CssSheet.parseInline(css, basePath: base).box;
    final CssBox quote = box(
      'border-image:url("../Images/quote.png") 90 90 stretch',
    )!;
    expect(quote.borderImageSource, 'OEBPS/Images/quote.png');
    expect(quote.borderImageSlice, '90 90 90 90');
    expect(quote.borderImageWidth, '1');
    expect(quote.borderImageRepeat, 'stretch');
    final CssBox flower = box(
      'border-image:url("../Images/flower-border.png")180 180 stretch',
    )!;
    expect(
      (flower.borderImageSource, flower.borderImageSlice),
      ('OEBPS/Images/flower-border.png', '180 180 180 180'),
    );
    final CssBox bi = box(
      'border-image:URL(\'../Images/border-image.png\') 195 195 stretch',
    )!;
    expect(
      (bi.borderImageSource, bi.borderImageSlice),
      ('OEBPS/Images/border-image.png', '195 195 195 195'),
    );
    final CssBox four = box(
      'border-image:url(../Images/x.png) 1 2 3 4 stretch',
    )!;
    expect(four.borderImageSlice, '1 2 3 4');
    final CssBox two = box('border-image:url("../Images/x.png") 20 10')!;
    expect(two.borderImageSlice, '20 10 20 10');
    final CssBox three = box('border-image:url("../Images/x.png") 20 10 5')!;
    expect(three.borderImageSlice, '20 10 5 10');
    final CssBox w = box(
      'border-image:url("../Images/x.png") 20 10 10 10 / 2 stretch',
    )!;
    expect(w.borderImageWidth, '2');
    expect(box('border-image:none')!.borderImageSource, 'none');
    expect(
      box(
        'border-bottom:4px solid transparent;border-image:url(../Images/bolang.png)10 7 7 7 round',
      )?.borderImageSource,
      isNull,
    );
    for (final String bad in <String>[
      'url("../Images/x.png") 20 10 round',
      'url("../Images/x.png") 20 10 repeat',
      'url("../Images/x.png") 20 10 stretch repeat',
      'url("https://example.com/x.png") 20 stretch',
      'url(data:image/png;base64,AAAA) 20 stretch',
      'url(file:///C:/x.png) 20 stretch',
      'url(/Images/x.png) 20 stretch',
      'url(../../../x.png) 20 stretch',
      'linear-gradient(red,blue) 20 stretch',
      'url("../Images/x.png") 50% stretch',
      'url("../Images/x.png") 20 fill stretch',
      'url("../Images/x.png") -2 2 stretch',
      'url("../Images/x.png") 20 10 / 0 stretch',
      'url("../Images/x.png") 20 10 / 2pt stretch',
      'url("../Images/x.png")',
      'url("../Images/x.png") a b stretch',
      'url("../Images/a.png"),url("../Images/b.png") 20 stretch',
    ]) {
      expect(box('border-image:$bad')?.borderImageSource, isNull, reason: bad);
    }
    final CssDecl long = CssSheet.parseInline(
      'border-image-source:url("../Images/a.png");border-image-slice:10 20 30 40;border-image-width:2;border-image-repeat:stretch',
      basePath: base,
    );
    expect(
      (
        long.box!.borderImageSource,
        long.box!.borderImageSlice,
        long.box!.borderImageWidth,
        long.box!.borderImageRepeat,
      ),
      ('OEBPS/Images/a.png', '10 20 30 40', '2', 'stretch'),
    );
    final CssDecl reset = CssSheet.parseInline(
      'border-image:url("../Images/a.png") 20 stretch;border-image:none',
      basePath: base,
    );
    expect(reset.box!.borderImageSource, 'none');
    final CssDecl invalidAfter = CssSheet.parseInline(
      'border-image:url("../Images/a.png") 20 stretch;border-image-repeat:round',
      basePath: base,
    );
    expect(invalidAfter.box!.borderImageRepeat, 'stretch');
  });

  test('native nine-slice RGBA: non-square source corners each stay in own corner un-stretched, four middle strips stretch along edges, center fill absent; guide 24pt border; layout/text ink unchanged; none/round/missing/throw byte-equal baseline', () async {
    final ({Uint8List png, ui.Image image}) pat = await _patternPng();
    final ui.Codec dec = await ui.instantiateImageCodec(pat.png);
    final ui.Image img = (await dec.getNextFrame()).image;
    dec.dispose();
    expect((img.width, img.height), (100, 60));
    const String body = '<div class="framed"><p>FRAME TEXT 边框</p></div>';
    const String bordered = 'border:24pt solid transparent;';
    Future<ChapterLayout> lay(
      String extra, {
      ImageLoader? loader,
    }) => layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>.framed{$bordered$extra}</style></head><body>$body</body></html>',
        basePath: 'OEBPS/Text/ch.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => null,
      borderImageLoader: loader ?? (String p) async => img,
    );
    final ChapterLayout plain = await lay('');
    int called = 0;
    final ChapterLayout framed = await lay(
      'border-image:url("../Images/pattern.png") 20 10 10 10 stretch;',
      loader: (String p) async {
        called++;
        expect(p, 'OEBPS/Images/pattern.png');
        return img;
      },
    );
    expect(called, 1);
    expect(framed.pages.single.backdrops.single.borderImage, same(img));
    expect(_sig(framed), _sig(plain));
    final ({Uint8List rgba, int w, int h}) rb = await _render(
      plain.pages.single,
    );
    final ({Uint8List rgba, int w, int h}) rf = await _render(
      framed.pages.single,
      savePng: Platform.environment['NC_VISUAL_BORDERIMAGE_PNG'],
    );
    final ContainerBackdropItem bd = framed.pages.single.backdrops.single;
    final int ox = framed.pages.single.contentOrigin.dx.round(),
        oy = framed.pages.single.contentOrigin.dy.round();
    final int L = ox + bd.x.round(),
        T = oy + bd.y.round(),
        R = L + bd.width.round(),
        B = T + bd.height.round();
    const int s = 24; // 24pt border sides; slices stretch into these boxes
    expect(L + 2 * s < R && T + 2 * s < B, isTrue);
    (int, int, int, int) pix(int x, int y) => _px(rf.rgba, rf.w, x, y);
    expect(pix(L + 6, T + 6), (
      255,
      0,
      0,
      255,
    ), reason: 'top-left source corner red');
    expect(pix(R - 6, T + 6), (
      0,
      255,
      0,
      255,
    ), reason: 'top-right source corner green');
    expect(pix(L + 6, B - 6), (
      0,
      0,
      255,
      255,
    ), reason: 'bottom-left source corner blue');
    expect(pix(R - 6, B - 6), (
      255,
      255,
      0,
      255,
    ), reason: 'bottom-right source corner yellow');
    // Middle strips: same source middle color at both ends proves stretch along only that axis.
    for (final int x in <int>[L + s + 6, R - s - 6]) {
      expect(pix(x, T + 6), (
        0,
        255,
        255,
        255,
      ), reason: 'top edge cyan stretched across width');
      expect(pix(x, B - 6), (
        255,
        0,
        255,
        255,
      ), reason: 'bottom edge magenta stretched across width');
    }
    for (final int y in <int>[T + s + 8, B - s - 8]) {
      expect(pix(L + 6, y), (
        255,
        128,
        0,
        255,
      ), reason: 'left edge orange stretched down height');
      expect(pix(R - 6, y), (
        128,
        0,
        255,
        255,
      ), reason: 'right edge purple stretched down height');
    }
    // Corners don't smear into edges, and source center gray is not fill-painted.
    expect(pix(L + s - 2, T + s - 2), (255, 0, 0, 255));
    expect(pix(R - s + 2, T + s - 2), (0, 255, 0, 255));
    expect(pix(L + s - 2, B - s + 2), (0, 0, 255, 255));
    expect(pix(R - s + 2, B - s + 2), (255, 255, 0, 255));
    expect(pix(R - 30, B - 30), (
      255,
      255,
      255,
      255,
    ), reason: 'interior is not source center gray (no fill)');
    expect(_black(rb.rgba), greaterThan(30));
    expect(
      _black(rf.rgba),
      _black(rb.rgba),
      reason: 'opaque black text stays pure black on top of border image',
    );
    // Explicit none / unsupported round never call loader and remain byte-identical to baseline.
    for (final String no in <String>[
      'border-image:none;',
      'border-image:url("../Images/pattern.png") 20 10 10 10 round;',
      'border-image:url("../Images/pattern.png") 20 10 10 10 repeat;',
    ]) {
      int c = 0;
      final ChapterLayout l = await lay(
        no,
        loader: (String p) async {
          c++;
          return img;
        },
      );
      expect(c, 0, reason: no);
      expect(
        (await _render(l.pages.single)).rgba,
        orderedEquals(rb.rgba),
        reason: no,
      );
    }
    // Declared valid but loader missing/throws: transparent fallback, normal transparent border => byte-equal.
    final ChapterLayout miss = await lay(
      'border-image:url("../Images/pattern.png") 20 10 10 10 stretch;',
      loader: (String p) async => null,
    );
    expect((await _render(miss.pages.single)).rgba, orderedEquals(rb.rgba));
    final ChapterLayout boom = await lay(
      'border-image:url("../Images/pattern.png") 20 10 10 10 stretch;',
      loader: (String p) async => throw StateError('bad tile'),
    );
    expect((await _render(boom.pages.single)).rgba, orderedEquals(rb.rgba));
    img.dispose();
    pat.image.dispose();
  });

  test('fragmented border-image keeps true top corners only on first page, bottom corners only on last, and stretches side strips through every fragment', () async {
    final ({Uint8List png, ui.Image image}) pat = await _patternPng();
    final ui.Codec dec = await ui.instantiateImageCodec(pat.png);
    final ui.Image img = (await dec.getNextFrame()).image;
    dec.dispose();
    final String paragraphs = List<String>.generate(
      24,
      (int i) =>
          '<p>第${i + 1}段：跨页花边容器里的正文必须完整保留，不能被花边遮挡，也不能因为分页而丢失首尾角标。'
          '这里是用于撑开多页的连续中文正文，每一段都保持独立段落和正常行距，以便稳定地产生多个页面片段。</p>',
    ).join();
    final String html =
        '<html><head><style>.framed{border:24pt solid transparent;border-image:url("../Images/pattern.png") 20 10 10 10 stretch}</style></head>'
        '<body><div class="framed">$paragraphs</div></body></html>';
    Future<ChapterLayout> lay({required bool bordered}) => layoutChapter(
      content: parseChapterHtml(
        html,
        basePath: 'OEBPS/Text/ch.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => null,
      borderImageLoader: bordered ? (String p) async => img : null,
    );
    final ChapterLayout plain = await lay(bordered: false);
    final ChapterLayout framed = await lay(bordered: true);
    expect(framed.pages.length, greaterThanOrEqualTo(2));
    expect(
      _sig(framed),
      _sig(plain),
      reason: 'painting slice corners/strips must not move or split text differently',
    );
    final List<Uint8List> plainPx = <Uint8List>[];
    for (final LaidOutPage p in plain.pages) {
      plainPx.add((await _render(p)).rgba);
    }
    // At least one decorated box actually crosses the page boundary.
    final List<ContainerBackdropItem> fragments = <ContainerBackdropItem>[];
    for (int pi = 0; pi < framed.pages.length; pi++) {
      final List<ContainerBackdropItem> boxes = framed.pages[pi].backdrops
          .where((ContainerBackdropItem b) => b.borderImage != null)
          .toList();
      if (boxes.isEmpty) continue;
      expect(boxes, hasLength(1));
      final ContainerBackdropItem bd = boxes.single;
      final bool first = pi == 0;
      final bool last = pi == framed.pages.length - 1;
      expect(
        bd.startsBox,
        first,
        reason: 'only first page fragment owns true top corners',
      );
      expect(
        bd.endsBox,
        last,
        reason: 'only last page fragment owns true bottom corners',
      );
      fragments.add(bd);
      final int ox = framed.pages[pi].contentOrigin.dx.round(),
          oy = framed.pages[pi].contentOrigin.dy.round();
      final int L = ox + bd.x.round(),
          T = oy + bd.y.round(),
          R = L + bd.width.round(),
          B = T + bd.height.round();
      final ({Uint8List rgba, int w, int h}) r = await _render(
        framed.pages[pi],
        savePng: Platform.environment['NC_VISUAL_BORDERFRAG_PNG'],
      );
      const int s = 24;
      expect(
        B - T,
        greaterThan(2 * s + 8),
        reason: 'fixture fragment tall enough to inspect all four corner zones',
      );
      (int, int, int, int) pix(int x, int y) => _px(r.rgba, r.w, x, y);
      const (int, int, int, int) white = (255, 255, 255, 255);
      // Top outer corners/edge belong only to the first fragment. On later
      // fragments the corner zones are occupied by continuing side strips.
      expect(
        pix(L + 6, T + 6),
        first ? (255, 0, 0, 255) : (255, 128, 0, 255),
        reason: 'page ${pi + 1} top-left',
      );
      expect(
        pix(R - 6, T + 6),
        first ? (0, 255, 0, 255) : (128, 0, 255, 255),
        reason: 'page ${pi + 1} top-right',
      );
      expect(
        pix((L + R) ~/ 2, T + 6),
        first ? (0, 255, 255, 255) : white,
        reason: 'top stretch strip only on first fragment',
      );
      // Bottom corners/edge belong only to the last fragment. Earlier pages
      // continue their side strips through the bottom corner zones instead.
      expect(
        pix(L + 6, B - 6),
        last ? (0, 0, 255, 255) : (255, 128, 0, 255),
        reason: 'page ${pi + 1} bottom-left',
      );
      expect(
        pix(R - 6, B - 6),
        last ? (255, 255, 0, 255) : (128, 0, 255, 255),
        reason: 'page ${pi + 1} bottom-right',
      );
      expect(
        pix((L + R) ~/ 2, B - 6),
        last ? (255, 0, 255, 255) : white,
        reason: 'bottom stretch strip only on last fragment',
      );
      // Both side strips are continuous on every page: sample near top and bottom
      // of the fragment interior, plus the middle when it is tall enough.
      for (final int y in <int>[
        T + (first ? s : 0) + 6,
        B - (last ? s : 0) - 6,
      ]) {
        expect(pix(L + 6, y), (
          255,
          128,
          0,
          255,
        ), reason: 'left orange strip page ${pi + 1} y=$y');
        expect(pix(R - 6, y), (
          128,
          0,
          255,
          255,
        ), reason: 'right purple strip page ${pi + 1} y=$y');
      }
      // Baseline has plain white paper there (transparent border). Text ink is
      // identical pure black and is never covered by border artwork.
      for (final (int x, int y) in <(int, int)>[
        (L + 6, T + 6),
        (R - 6, T + 6),
        (L + 6, B - 6),
        (R - 6, B - 6),
      ]) {
        expect(_px(plainPx[pi], r.w, x, y), white);
      }
      expect(
        _black(r.rgba),
        _black(plainPx[pi]),
        reason: 'text ink preserved on page ${pi + 1}',
      );
    }
    expect(fragments.length, greaterThanOrEqualTo(2));
    img.dispose();
    pat.image.dispose();
  });

  test('EpubBookSource real pack border-image decoded via shared independent decoration cache once, recolor retains, dispose clears; guide bold quote rule resolves safely', () async {
    final ({Uint8List png, ui.Image image}) pat = await _patternPng();
    final Archive a = Archive();
    void add(String n, List<int> b) => a.addFile(ArchiveFile(n, b.length, b));
    add('mimetype', utf8.encode('application/epub+zip'));
    add(
      'META-INF/container.xml',
      utf8.encode(
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
      ),
    );
    add(
      'OEBPS/content.opf',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>BI</dc:title><dc:language>en</dc:language><dc:identifier id="id">bi</dc:identifier></metadata><manifest><item id="ch" href="Text/ch.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/><item id="img" href="Images/pattern.png" media-type="image/png"/></manifest><spine><itemref idref="ch"/></spine></package>',
      ),
    );
    add(
      'OEBPS/Styles/Stylesheet.css',
      utf8.encode(
        'div.test-result{border:24pt solid transparent;border-image:url("../Images/pattern.png") 20 10 10 10 stretch}',
      ),
    );
    add('OEBPS/Images/pattern.png', pat.png);
    add(
      'OEBPS/Text/ch.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>BI</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head><body><div class="test-result"><p>这是一个简单的正文段落。</p></div></body></html>',
      ),
    );
    final EpubBookSource src = await EpubBookSource.openData(
      Uint8List.fromList(ZipEncoder().encode(a)),
      colors: _colors,
      typo: const EbookTypo(bodySize: 16),
    );
    await src.layoutAll();
    final LaidOutPage p = src.laidOutAt(0)!;
    expect(p.backdrops.single.borderImage, isNotNull);
    expect(p.backdrops.single.borderImage!.width, 100);
    expect(
      src.debugBackgroundDecorationCacheCount,
      1,
      reason: 'shared independent decoration cache, one decode',
    );
    final ({Uint8List rgba, int w, int h}) rr = await _render(p);
    final int ox = p.contentOrigin.dx.round(), oy = p.contentOrigin.dy.round();
    expect(
      _px(
        rr.rgba,
        rr.w,
        ox + p.backdrops.single.x.round() + 6,
        oy + p.backdrops.single.y.round() + 6,
      ),
      (255, 0, 0, 255),
    );
    final EpubBookSource recol = src.recolorOnly(
      const LayoutColors(
        text: ui.Color(0xFF112233),
        muted: ui.Color(0xFF666666),
        link: ui.Color(0xFF0000FF),
        codeBackground: ui.Color(0xFFEEEEEE),
        rule: ui.Color(0xFFCCCCCC),
        quoteBar: ui.Color(0xFF999999),
      ),
    );
    expect(
      recol.laidOutAt(0)!.backdrops.single.borderImage,
      same(p.backdrops.single.borderImage),
    );
    expect(src.debugBackgroundDecorationCacheCount, 1);
    src.dispose();
    recol.dispose();
    expect(src.debugBackgroundDecorationCacheCount, 0);
    pat.image.dispose();
    final File guideCss = File(
      r'H:\DSH workspace\_iso-block-spacing-20261218\_audit_guide_20261220\extracted\OEBPS\Styles\Stylesheet.css',
    );
    if (guideCss.existsSync()) {
      final CssDecl g = CssSheet.parseInline(
        'border-image:url("../Images/quote.png") 90 90 stretch',
        basePath: 'OEBPS/Styles/Stylesheet.css',
      );
      expect(
        (
          g.box!.borderImageSource,
          g.box!.borderImageSlice,
          g.box!.borderImageRepeat,
        ),
        ('OEBPS/Images/quote.png', '90 90 90 90', 'stretch'),
      );
      expect(
        guideCss.readAsStringSync(),
        contains('border-image: url("../Images/quote.png") 90 90 stretch'),
      );
    }
  });
}
