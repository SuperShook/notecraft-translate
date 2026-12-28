// Bounded authored page-canvas background-image slice (body.chapter-cover guide style):
// safe package-local CSS parsing, real ui.Image decode, native RGBA/PNG, cache/dispose, fallbacks.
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
const String _coverCss = '''
body.cover {
  background-image: url("../Images/bg.png");
  background-repeat: no-repeat;
  background-position: bottom center;
  background-size: 100% auto;
}
''';

Future<({Uint8List png, ui.Image image})> _makePng(int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, w / 2, h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  c.drawRect(
    ui.Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF0000FF),
  );
  final ui.Image im = await rec.endRecording().toImage(w, h);
  final ByteData png = (await im.toByteData(format: ui.ImageByteFormat.png))!;
  return (
    png: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    image: im,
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
  final ui.Image img = await pic.toImage(w, h);
  final ByteData raw = (await img.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  if (savePng != null) {
    final ByteData png = (await img.toByteData(
      format: ui.ImageByteFormat.png,
    ))!;
    File(savePng).writeAsBytesSync(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
  }
  final Uint8List rgba = Uint8List.fromList(
    raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
  );
  img.dispose();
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

  test('background-image CSS parser: quoted/case/encoding and local multi-layer lists normalized; remote/data/abs/escape and unsupported gradients rejected; none reset; bounded size/position/repeat normalized not defaulted', () {
    const String base = 'OEBPS/Styles/Stylesheet.css';
    CssDecl p(String v) =>
        CssSheet.parseInline('background-image:$v', basePath: base);
    expect(
      p('url("../Images/chapter.png")').backgroundImagePath,
      'OEBPS/Images/chapter.png',
    );
    expect(
      p("url('../Images/A%20B.PNG')").backgroundImagePath,
      'OEBPS/Images/A B.PNG',
    );
    expect(
      p('URL(../Images/cookies.png)').backgroundImagePath,
      'OEBPS/Images/cookies.png',
    );
    expect(p('NONE').backgroundImagePath, 'none');
    expect(
      p('url("../a.png"), url("../b.png")').backgroundImagePath,
      '\u001fmulti\u001fOEBPS/a.png\u001eOEBPS/b.png',
    );
    expect(
      p('url("../a.png"), linear-gradient(90deg, red, blue)')
          .backgroundImagePath,
      startsWith('\u001fmulti\u001fOEBPS/a.png\u001elinear-gradient(90.0000|'),
    );
    expect(
      p('linear-gradient(red, blue)').backgroundImagePath,
      'linear-gradient(180.0000|4294901760:0.000000|4278190335:1.000000)',
    );
    expect(
      p('radial-gradient(red, blue)').backgroundImagePath,
      'radial-gradient(ellipse;farthest-corner;center center|4294901760:0.000000|4278190335:1.000000)',
    );
    for (final String bad in <String>[
      'url(https://example.com/x.png)',
      'url(http://x/y.png)',
      'url(//cdn/x.png)',
      'url(data:image/png;base64,AAAA)',
      'url(file:///C:/x.png)',
      'url(/OEBPS/Images/x.png)',
      'url(../../../outside.png)',
      'url(C:\\Windows\\x.png)',
      'linear-gradient(red)',
      'url("../a.png"), url("https://example.com/b.png")',
      'radial-gradient(red)',
      'radial-gradient(circle 40%, red, blue)',
      'radial-gradient(circle 40px 20px, red, blue)',
      'radial-gradient(ellipse 40px, red, blue)',
      'radial-gradient(closest-side, red)',
      'repeating-linear-gradient(red, blue)',
      'linear-gradient(45, red, blue)',
      'linear-gradient(to sideways, red, blue)',
      'linear-gradient(red 10px, blue 20px)',
      'linear-gradient(red, notacolor)',
      'url("../Images/no-close.png"',
      'url()',
      'inherit',
    ]) {
      expect(p(bad).backgroundImagePath, isNull, reason: bad);
    }
    // Inline declarations without a base path cannot resolve relative urls => ignored.
    expect(
      CssSheet.parseInline('background-image:url("../Images/x.png")')
          .backgroundImagePath,
      isNull,
    );
    final CssDecl all = CssSheet.parseInline(
      'background-image:url("../Images/bg.png"); background-repeat:NO-REPEAT; background-position:center bottom; background-size:100% AUTO',
      basePath: base,
    );
    expect(all.backgroundImagePath, 'OEBPS/Images/bg.png');
    expect(all.backgroundRepeat, 'no-repeat');
    expect(all.backgroundPosition, 'bottom center');
    expect(all.backgroundSize, '100% auto');
    // Canonical modes are retained for native fixed-box painting. The root
    // page-canvas path still accepts only its narrower no-repeat/bottom/100% auto slice.
    expect(
      CssSheet.parseInline('background-repeat:repeat-x').backgroundRepeat,
      'repeat-x',
    );
    expect(
      CssSheet.parseInline('background-size:cover').backgroundSize,
      'cover',
    );
    expect(
      CssSheet.parseInline('background-size:contain').backgroundSize,
      'contain',
    );
    expect(
      CssSheet.parseInline('background-size:100% 100%').backgroundSize,
      '100% 100%',
    );
    expect(
      CssSheet.parseInline('background-position:center center')
          .backgroundPosition,
      'center center',
    );
    expect(
      CssSheet.parseInline('background-size:42%').backgroundSize,
      '42% auto',
    );
    expect(
      CssSheet.parseInline('background-position:17px 23px').backgroundPosition,
      '17px 23px',
    );
    expect(
      CssSheet.parseInline('background-size:42em').backgroundSize,
      '42em auto',
    );
    expect(
      CssSheet.parseInline('background-size:42rem').backgroundSize,
      '42rem auto',
    );
    expect(CssSheet.parseInline('background-size:42ch').backgroundSize, isNull);
    expect(
      CssSheet.parseInline('background-position:17rem 23px').backgroundPosition,
      '17rem 23px',
    );
    expect(
      CssSheet.parseInline('background-position:17ex 23px').backgroundPosition,
      isNull,
    );
    final CssDecl reset = CssSheet.parseInline(
      'background-image:url("../Images/a.png"); background-image:none',
      basePath: base,
    );
    expect(reset.backgroundImagePath, 'none');
    expect(CssSheet.parseInline('background-image:none').isEmpty, isFalse);
  });

  test('native real ui.Image page background: red/blue 100x50 decodes, fills page width at bottom center behind text; one decode across pages; layout/text unchanged; opacity/glyph ink not tinted', () async {
    final ({Uint8List png, ui.Image image}) asset = await _makePng(100, 50);
    final ui.Codec decoded = await ui.instantiateImageCodec(asset.png);
    final ui.Image real = (await decoded.getNextFrame()).image;
    decoded.dispose();
    expect((real.width, real.height), (100, 50));
    final String body =
        '<p>TEXT ABOVE BACKGROUND</p>${List<String>.generate(55, (int i) => '<p>Line number $i with ink over the lower page region and more words to wrap naturally across the page.</p>').join()}';
    int loads = 0;
    final ChapterLayout base = await layoutChapter(
      content: parseChapterHtml(
        '<html><head><title>t</title></head><body>$body</body></html>',
        basePath: 'OEBPS/Text/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final ChapterLayout styled = await layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>$_coverCss</style></head><body class="cover">$body</body></html>',
        basePath: 'OEBPS/Text/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => null,
      pageBackgroundLoader: (String p) async {
        loads++;
        expect(p, 'OEBPS/Images/bg.png');
        return real;
      },
    );
    expect(
      loads,
      1,
      reason: 'one declared background decoded once for whole chapter',
    );
    expect(styled.pages.length, greaterThan(1));
    expect(
      _sig(styled),
      _sig(base),
      reason:
          'background is paint-only: items/text/layout/page count identical',
    );
    expect(
      styled.pages.every(
        (LaidOutPage p) => p.pageBackground?.path == 'OEBPS/Images/bg.png',
      ),
      isTrue,
    );
    expect(
      styled.pages.every(
        (LaidOutPage p) => identical(p.pageBackground?.image, real),
      ),
      isTrue,
    );
    expect(styled.anchorPages, base.anchorPages);

    final ({Uint8List rgba, int w, int h}) rb = await _render(base.pages.first);
    final String? save = Platform.environment['NC_VISUAL_BGIMAGE_PNG'];
    final ({Uint8List rgba, int w, int h}) rs = await _render(
      styled.pages.first,
      savePng: save,
    );
    expect(rs.rgba, isNot(orderedEquals(rb.rgba)));
    // Width=595 or rounded page width, height=width*50/100≈297.5 anchored bottom. Bottom margin below text shows image.
    final int w = rs.w, h = rs.h;
    final int bottomY = h - 8;
    expect(_px(rs.rgba, w, (w * 0.25).floor(), bottomY), (255, 0, 0, 255));
    expect(_px(rs.rgba, w, (w * 0.75).floor(), bottomY), (0, 0, 255, 255));
    expect(_px(rb.rgba, w, (w * 0.25).floor(), bottomY), (255, 255, 255, 255));
    expect(_px(rs.rgba, w, (w * 0.25).floor(), 8), (
      255,
      255,
      255,
      255,
    ), reason: 'above the bottom-anchored image stays paper white');
    // All real opaque black text ink in baseline remains pure black over the colored banner (drawn on top).
    final int blackBase = _black(rb.rgba);
    expect(blackBase, greaterThan(100));
    expect(
      _black(rs.rgba),
      blackBase,
      reason: 'opaque text ink is painted after background and not tinted',
    );
    // Every page has same authored decoration object, not layout-shifted by image.
    for (final LaidOutPage p in styled.pages.skip(1)) {
      expect(identical(p.pageBackground?.image, real), isTrue);
      expect(
        p.items
            .map((PageItem i) => i is TextItem ? i.text : i.runtimeType)
            .toList(),
        base.pages[styled.pages.indexOf(p)].items
            .map((PageItem i) => i is TextItem ? i.text : i.runtimeType)
            .toList(),
      );
    }
    real.dispose();
    asset.image.dispose();
  });

  test('fallback: undeclared, explicit none, unsupported cover/repeat, missing/throw loader are transparent and byte-identical to legacy; loader never called for unsupported', () async {
    final ({Uint8List png, ui.Image image}) asset = await _makePng(8, 8);
    const String body = '<p>fallback text</p>';
    Future<ChapterLayout> lay(String css, {ImageLoader? bg}) => layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>$css</style></head><body class="cover">$body</body></html>',
        basePath: 'OEBPS/Text/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => null,
      pageBackgroundLoader: bg,
    );
    final ChapterLayout plain = await lay('body.cover{color:#000000}');
    final ({Uint8List rgba, int w, int h}) rp = await _render(
      plain.pages.single,
    );
    expect(plain.pages.single.pageBackground, isNull);
    final Map<String, String> cases = <String, String>{
      'none': 'body.cover{background-image:none;background-repeat:no-repeat;background-position:bottom center;background-size:100% auto}',
      'cover-unsupported': 'body.cover{background-image:url("../Images/a.png");background-repeat:no-repeat;background-position:bottom center;background-size:cover}',
      'repeat-default-unsupported': 'body.cover{background-image:url("../Images/a.png");background-position:bottom center;background-size:100% auto}',
      'position-center-center-unsupported': 'body.cover{background-image:url("../Images/a.png");background-repeat:no-repeat;background-position:center center;background-size:100% auto}',
      'remote-rejected': 'body.cover{background-image:url("https://example.com/a.png");background-repeat:no-repeat;background-position:bottom center;background-size:100% auto}',
    };
    for (final MapEntry<String, String> e in cases.entries) {
      int loads = 0;
      final ChapterLayout l = await lay(
        e.value,
        bg: (String p) async {
          loads++;
          return asset.image;
        },
      );
      expect(loads, 0, reason: e.key);
      expect(l.pages.single.pageBackground, isNull, reason: e.key);
      expect(
        (await _render(l.pages.single)).rgba,
        orderedEquals(rp.rgba),
        reason: e.key,
      );
    }
    // Declared supported path but missing/loader throws => transparent fallback, layout still completes.
    int loads = 0;
    final ChapterLayout missing = await lay(
      _coverCss,
      bg: (String p) async {
        loads++;
        return null;
      },
    );
    expect(loads, 1);
    expect(missing.pages.single.pageBackground, isNull);
    expect((await _render(missing.pages.single)).rgba, orderedEquals(rp.rgba));
    final ChapterLayout boom = await lay(
      _coverCss,
      bg: (String p) async {
        throw StateError('bad decoration');
      },
    );
    expect(boom.pages.single.pageBackground, isNull);
    expect((await _render(boom.pages.single)).rgba, orderedEquals(rp.rgba));
    asset.image.dispose();
  });

  test('EpubBookSource production cache: embedded real PNG pack background decoded once via bounded dedicated cache, recolor/reopen reuse, dispose clears refs; body.chapter-cover guide rule resolves package-local chapter.png', () async {
    final ({Uint8List png, ui.Image image}) asset = await _makePng(100, 50);
    final Archive a = Archive();
    void add(String name, List<int> bytes) =>
        a.addFile(ArchiveFile(name, bytes.length, bytes));
    add('mimetype', utf8.encode('application/epub+zip'));
    add(
      'META-INF/container.xml',
      utf8.encode(
        '''<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>''',
      ),
    );
    add(
      'OEBPS/content.opf',
      utf8.encode(
        '''<?xml version="1.0" encoding="UTF-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>BG Probe</dc:title><dc:language>en</dc:language><dc:identifier id="id">bg-probe</dc:identifier></metadata><manifest><item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/><item id="bg" href="Images/bg.png" media-type="image/png"/></manifest><spine><itemref idref="ch1"/></spine></package>''',
      ),
    );
    add(
      'OEBPS/Styles/Stylesheet.css',
      utf8.encode(
        'body.cover{background-image:url("../Images/bg.png");background-repeat:no-repeat;background-position:bottom center;background-size:100% auto}.opacity-demo{background-image:url("../Images/bg.png");background-repeat:no-repeat;background-size:cover}',
      ),
    );
    add('OEBPS/Images/bg.png', asset.png);
    add(
      'OEBPS/Text/ch1.xhtml',
      utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>BG</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head><body class="cover"><p>REAL PACKAGE BACKGROUND</p><div class="opacity-demo"><p>non-root decorative unsupported stays legacy</p></div></body></html>',
      ),
    );
    final Uint8List epub = Uint8List.fromList(ZipEncoder().encode(a));
    final EpubBookSource src = await EpubBookSource.openData(
      epub,
      colors: _colors,
      typo: const EbookTypo(bodySize: 16),
    );
    await src.layoutAll();
    final LaidOutPage p = src.laidOutAt(0)!;
    expect(p.pageBackground, isNotNull);
    expect(p.pageBackground!.path, 'OEBPS/Images/bg.png');
    expect(p.pageBackground!.image.width, 100);
    expect(
      src.debugBackgroundDecorationCacheCount,
      1,
      reason: 'one package-local bounded-cache decode',
    );
    final ({Uint8List rgba, int w, int h}) rendered = await _render(p);
    expect(
      _px(
        rendered.rgba,
        rendered.w,
        (rendered.w * 0.25).floor(),
        rendered.h - 8,
      ),
      (255, 0, 0, 255),
    );
    final EpubBookSource recolored = src.recolorOnly(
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
      identical(recolored.laidOutAt(0)!.pageBackground, p.pageBackground),
      isTrue,
    );
    expect(src.debugBackgroundDecorationCacheCount, 1);
    src.dispose();
    expect(src.debugBackgroundDecorationCacheCount, 0);
    recolored.dispose();
    asset.image.dispose();

    // Audit the real guide's authored rule through this same parser (read-only extracted CSS).
    final File guideCss = File(
      r'H:\DSH workspace\_iso-block-spacing-20261218\_audit_guide_20261220\extracted\OEBPS\Styles\Stylesheet.css',
    );
    if (guideCss.existsSync()) {
      final CssDecl g = CssSheet.parseInline(
        'background-image:url("../Images/chapter.png");background-repeat:no-repeat;background-position:bottom center;background-size:100% auto;background-attachment:fixed',
        basePath: 'OEBPS/Styles/Stylesheet.css',
      );
      expect(g.backgroundImagePath, 'OEBPS/Images/chapter.png');
      expect(
        (g.backgroundRepeat, g.backgroundPosition, g.backgroundSize),
        ('no-repeat', 'bottom center', '100% auto'),
      );
      expect(
        guideCss.readAsStringSync(),
        contains('background-image: url("../Images/chapter.png")'),
      );
    }
  });
}
