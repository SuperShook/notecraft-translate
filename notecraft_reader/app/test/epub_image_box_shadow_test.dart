// Native CSS outer box-shadow for block images: parser/cascade, paint-only geometry,
// real RGBA pixel evidence (offset/spread/blur), caption text stays on top, legacy byte-equal.
import 'dart:io';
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
const EbookTypo _typo = EbookTypo(
  bodySize: 16,
  lineHeight: 1.2,
  paragraphGap: 0.4,
  indentFirstLine: false,
);

Future<ui.Image> _solid(int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  return rec.endRecording().toImage(w, h);
}

Future<ChapterLayout> _layout(String body, String css, ui.Image img) async =>
    layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>$css</style></head><body>$body</body></html>',
        basePath: 'OEBPS/Text/pic.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => img,
    );

Future<({Uint8List rgba, int w, int h})> _render(
  LaidOutPage page,
  ui.Image img, {
  String? savePng,
}) async {
  final int w = page.size.width.ceil();
  final int h = page.size.height.ceil();
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors, resolveImage: (String p) => img);
  final ui.Picture pic = rec.endRecording();
  final ui.Image out = await pic.toImage(w, h);
  final ByteData raw = (await out.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  if (savePng != null) {
    final ByteData png = (await out.toByteData(format: ui.ImageByteFormat.png))!;
    File(savePng).writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
  }
  final Uint8List rgba = Uint8List.fromList(raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes));
  out.dispose();
  pic.dispose();
  return (rgba: rgba, w: w, h: h);
}

ui.Color _at(Uint8List bytes, int w, int x, int y) {
  final int i = (y * w + x) * 4;
  return ui.Color.fromARGB(bytes[i + 3], bytes[i], bytes[i + 1], bytes[i + 2]);
}

String _rgba(ui.Color c) => '${(c.r * 255).round()},${(c.g * 255).round()},${(c.b * 255).round()},${(c.a * 255).round()}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('box-shadow parser: outer layers canonical, offset/blur/spread/color order, none reset, inset/malformed rejected whole, text-shadow independent', () {
    expect(CssSheet.parseInline('box-shadow:3px 3px 10px #bfbfbf').box!.boxShadow, '3px 3px 10px 0 #bfbfbf');
    expect(CssSheet.parseInline('box-shadow:red 1pt -2px').box!.boxShadow, '1pt -2px 0 0 #ff0000');
    expect(CssSheet.parseInline('box-shadow:1pt 2pt 4pt 3px rgba(255,0,0,0.5)').box!.boxShadow, '1pt 2pt 4pt 3px #ff000080');
    expect(CssSheet.parseInline('box-shadow:0 0 0 -2px navy').box!.boxShadow, '0 0 0 -2px #000080');
    expect(CssSheet.parseInline('box-shadow:2px 3px').box!.boxShadow, '2px 3px 0 0 currentColor');
    expect(CssSheet.parseInline('box-shadow:1px 1px #f00, -2px 0 4px 1px #0000ff80').box!.boxShadow,
        '1px 1px 0 0 #ff0000, -2px 0 4px 1px #0000ff80');
    expect(CssSheet.parseInline('box-shadow:NONE').box!.boxShadow, 'none');
    final CssDecl reset = CssSheet.parseInline('box-shadow:1px 1px red; box-shadow:none');
    expect(reset.box!.boxShadow, 'none');
    final CssDecl invalidLater = CssSheet.parseInline('box-shadow:1px 1px red; box-shadow:1px 1px -2px blue');
    expect(invalidLater.box!.boxShadow, '1px 1px 0 0 #ff0000');
    for (final String bad in <String>[
      'inset 1px 1px red', '1px 1px red inset', '1px', '1px 2px 3px 4px 5px red',
      '1px 2px -1px red', '1px 2px 3px 4px 5px red', '1 2 red',
      '1px 2px 3 red', '1px 2px 10% red', '1px 2px red blue', '1px 2px bogus',
      '1em 2em red', '1px 2px,', 'none, 1px 2px red',
    ]) {
      expect(CssSheet.parseInline('box-shadow:$bad').box?.boxShadow, isNull, reason: bad);
    }
    final CssDecl both = CssSheet.parseInline('text-shadow:1px 2px red; box-shadow:3px 3px 10px #bfbfbf');
    expect(both.textShadow, '1px 2px 0 #ff0000');
    expect(both.box!.boxShadow, '3px 3px 10px 0 #bfbfbf');
    expect(const CssBox(boxShadow: 'none').isEmpty, isFalse);
    expect(const CssBox(boxShadow: 'none').hasBorder, isFalse);
  });

  test('native layout+paint: guide-style gray blur shadow really paints outside image; no declaration == explicit none; geometry/caption unchanged', () async {
    final ui.Image img = await _solid(120, 80);
    const String body = '<p>Paragraph before image with visible text.</p>'
        '<img class="shadow" src="../Images/pic.png" alt="picture"/>'
        '<p>Caption after the image. Caption must stay readable.</p>';
    final ChapterLayout plain = await _layout(body, '.shadow{}', img);
    final ChapterLayout none = await _layout(body, '.shadow{box-shadow:none}', img);
    final ChapterLayout blur = await _layout(body, '.shadow{box-shadow:3px 3px 10px #bfbfbf}', img);
    expect(plain.pages.length, 1);
    expect(none.pages.length, plain.pages.length);
    expect(blur.pages.length, plain.pages.length);
    ImageItem imageOf(ChapterLayout l) => l.pages.single.items.whereType<ImageItem>().single;
    expect(imageOf(plain).boxShadow, isNull);
    expect(imageOf(none).boxShadow, 'none');
    expect(imageOf(blur).boxShadow, '3px 3px 10px 0 #bfbfbf');
    final ImageItem base = imageOf(plain);
    final ImageItem sh = imageOf(blur);
    expect((sh.x, sh.y, sh.width, sh.height, sh.path), (base.x, base.y, base.width, base.height, base.path));
    String signature(ChapterLayout l) => l.pages.single.items.map((PageItem i) {
      if (i is ImageItem) return 'img:${i.x},${i.y},${i.width},${i.height},${i.path}';
      if (i is TextItem) return 'txt:${i.x},${i.y},${i.painter.width},${i.painter.height}:${i.text}';
      return '${i.runtimeType}:${i.x},${i.y}';
    }).join('|');
    expect(signature(blur), signature(plain));
    expect(signature(none), signature(plain));
    // Caption stays on same page as its image in all versions.
    final int imagePage = plain.pages.indexWhere((LaidOutPage p) => p.items.any((PageItem i) => i is ImageItem && i.path == base.path));
    expect(plain.pages[imagePage].items.whereType<TextItem>().any((TextItem t) => t.text.contains('Caption after')), isTrue);

    final String? save = Platform.environment['NC_VISUAL_SHADOW_PNG'];
    final ({Uint8List rgba, int w, int h}) rPlain = await _render(plain.pages.single, img);
    final ({Uint8List rgba, int w, int h}) rNone = await _render(none.pages.single, img);
    final ({Uint8List rgba, int w, int h}) rBlur = await _render(blur.pages.single, img, savePng: save);
    expect(rPlain.rgba.length, rNone.rgba.length);
    expect(rNone.rgba, orderedEquals(rPlain.rgba), reason: 'explicit none byte-equal legacy baseline');
    int diff = 0;
    for (int i = 0; i < rPlain.rgba.length; i++) {
      if (rPlain.rgba[i] != rBlur.rgba[i]) diff++;
    }
    expect(diff, greaterThan(0), reason: 'guide blur shadow changes native pixels');
    final int ox = plain.pages.single.contentOrigin.dx.round();
    final int oy = plain.pages.single.contentOrigin.dy.round();
    final int left = ox + base.x.round(), top = oy + base.y.round();
    final int right = left + base.width.round(), bottom = top + base.height.round();
    // Opaque image interior unchanged; outside right/bottom now has gray shadow halo on white.
    expect(_rgba(_at(rBlur.rgba, rBlur.w, left + 30, top + 20)), _rgba(_at(rPlain.rgba, rPlain.w, left + 30, top + 20)));
    expect(_rgba(_at(rBlur.rgba, rBlur.w, left + 30, top + 20)), '51,102,153,255');
    for (final (int x, int y) in <(int, int)>[(right + 1, top + 30), (left + 80, bottom + 1)]) {
      final ui.Color c = _at(rBlur.rgba, rBlur.w, x, y);
      final int rr = (c.r * 255).round();
      final int gg = (c.g * 255).round();
      final int bb = (c.b * 255).round();
      expect(rr, lessThan(254), reason: 'gray halo visible at $x,$y: ${_rgba(c)}');
      expect(rr, gg);
      expect(gg, bb);
      expect(_rgba(_at(rPlain.rgba, rPlain.w, x, y)), '255,255,255,255');
    }
    // Text drawn after shadows: caption / preceding paragraph still have real black ink.
    int blackInCaption(Uint8List b, int y0, int y1) {
      int n = 0;
      for (int y = y0; y < y1; y++) {
        for (int x = 0; x < rBlur.w; x++) {
          final int i = (y * rBlur.w + x) * 4;
          if (b[i] < 48 && b[i + 1] < 48 && b[i + 2] < 48) n++;
        }
      }
      return n;
    }
    final int baseBlack = blackInCaption(rPlain.rgba, bottom, (bottom + 120).clamp(0, rPlain.h - 1));
    expect(baseBlack, greaterThan(20));
    expect(blackInCaption(rBlur.rgba, bottom, (bottom + 120).clamp(0, rBlur.h - 1)), baseBlack,
        reason: 'opaque text ink over shadow remains black, not washed out');
    img.dispose();
  });

  test('real native pixels: sharp offset appears bottom-right, negative spread shrinks, green spread expands all sides outside box while center stays image color', () async {
    final ui.Image img = await _solid(100, 64);
    const String body = '<img class="shadow" src="../Images/pic.png" alt="picture"/>';
    Future<({LaidOutPage page, ImageItem item, Uint8List rgba, int w, int h})> render(String rule, {String? save}) async {
      final ChapterLayout l = await _layout(body, '.shadow{box-shadow:$rule}', img);
      final ImageItem it = l.pages.single.items.whereType<ImageItem>().single;
      final ({Uint8List rgba, int w, int h}) r = await _render(l.pages.single, img, savePng: save);
      return (page: l.pages.single, item: it, rgba: r.rgba, w: r.w, h: r.h);
    }
    final ({LaidOutPage page, ImageItem item, Uint8List rgba, int w, int h}) sharp = await render('14pt 10pt 0 0 #ff0000', save: Platform.environment['NC_VISUAL_SHARP_PNG']);
    final int ox = sharp.page.contentOrigin.dx.round(), oy = sharp.page.contentOrigin.dy.round();
    final int left = ox + sharp.item.x.round(), top = oy + sharp.item.y.round();
    final int right = left + sharp.item.width.round(), bottom = top + sharp.item.height.round();
    final int cy = top + 24;
    // Offset shadow only outside: right/bottom red, top-left remains white, image interior untouched.
    expect(_rgba(_at(sharp.rgba, sharp.w, right + 4, cy)), '255,0,0,255');
    expect(_rgba(_at(sharp.rgba, sharp.w, right - 8, bottom + 4)), '255,0,0,255');
    expect(_rgba(_at(sharp.rgba, sharp.w, left - 4, top - 4)), '255,255,255,255');
    expect(_rgba(_at(sharp.rgba, sharp.w, left + 50, top + 30)), '51,102,153,255');
    // Spread 6pt with zero offsets: green visible on all four outside sides, not inside.
    final ({LaidOutPage page, ImageItem item, Uint8List rgba, int w, int h}) ring = await render('0 0 0 6pt #00ff00');
    final int rl = ring.item.x.round() + ring.page.contentOrigin.dx.round();
    final int rt = ring.item.y.round() + ring.page.contentOrigin.dy.round();
    final int rr = rl + ring.item.width.round(), rb = rt + ring.item.height.round();
    final int mx = rl + ring.item.width.round() ~/ 2, my = rt + ring.item.height.round() ~/ 2;
    for (final (int x, int y) in <(int, int)>[(rl - 3, my), (rr + 3, my), (mx, rt - 3), (mx, rb + 3)]) {
      expect(_rgba(_at(ring.rgba, ring.w, x, y)), '0,255,0,255', reason: 'green spread outside image at $x,$y');
    }
    expect(_rgba(_at(ring.rgba, ring.w, mx, my)), '51,102,153,255');
    // Negative spread with no offset lies inside image box and is fully clipped → no visible paint.
    final ({LaidOutPage page, ImageItem item, Uint8List rgba, int w, int h}) none = await render('none');
    final ({LaidOutPage page, ImageItem item, Uint8List rgba, int w, int h}) neg = await render('0 0 0 -3pt #ff0000');
    expect(neg.rgba, orderedEquals(none.rgba));
    img.dispose();
  });
}
