// Bounded native CSS opacity slice: decorating div containing exactly one visible text block.
// Parser/clamp + whole-group saveLayer RGBA evidence (background, border, text, five guide alphas).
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
const EbookTypo _typo = EbookTypo(bodySize: 16, lineHeight: 1.2, paragraphGap: 0.4, indentFirstLine: false);

ChapterContent _content(String css, String body) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/Text/opacity.xhtml',
  resolveHref: resolveHref,
);
Future<ChapterLayout> _layout(String body, String css) async => layoutChapter(
  content: _content(css, body), paper: PageSize.ebook, typo: _typo, colors: _colors, imageLoader: (String p) async => null,
);
Future<({Uint8List rgba, int w, int h})> _render(LaidOutPage page, {String? savePng}) async {
  final int w = page.size.width.ceil(), h = page.size.height.ceil();
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  final ByteData raw = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  if (savePng != null) {
    final ByteData png = (await img.toByteData(format: ui.ImageByteFormat.png))!;
    File(savePng).writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
  }
  final Uint8List bytes = Uint8List.fromList(raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes));
  img.dispose(); pic.dispose();
  return (rgba: bytes, w: w, h: h);
}
(int, int, int, int) _rgba(Uint8List b, int w, int x, int y) {
  final int i = (y * w + x) * 4;
  return (b[i], b[i + 1], b[i + 2], b[i + 3]);
}
String _sig(ChapterLayout l) => l.pages.single.items.map((PageItem i) => i is TextItem ? 'txt:${i.x},${i.y},${i.painter.width},${i.painter.height}:${i.text}:${i.blockIndex}' : '${i.runtimeType}:${i.x},${i.y}').join('|');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('opacity parser: valid [0,1] numbers, clamp range, invalid ignored preserving earlier value, cascade/isEmpty independent', () {
    expect(CssSheet.parseInline('opacity:0').opacity, 0.0);
    expect(CssSheet.parseInline('opacity:.5').opacity, 0.5);
    expect(CssSheet.parseInline('opacity:0.8').opacity, 0.8);
    expect(CssSheet.parseInline('opacity:1.000').opacity, 1.0);
    expect(CssSheet.parseInline('opacity:1.25').opacity, 1.0);
    expect(CssSheet.parseInline('opacity:-.25').opacity, 0.0);
    expect(CssSheet.parseInline('opacity:0.6;opacity:wat').opacity, 0.6);
    expect(CssSheet.parseInline('opacity:0.6;opacity:50%').opacity, 0.6);
    for (final String bad in <String>['', 'none', 'inherit', 'NaN', 'Infinity', '.', '+']) {
      expect(CssSheet.parseInline('opacity:$bad').opacity, isNull, reason: bad);
    }
    const CssDecl a = CssDecl(opacity: 0.4);
    expect(a.isEmpty, isFalse);
    expect(a.affectsBlock, isTrue);
    expect(a.overriddenBy(const CssDecl(opacity: 0.2)).opacity, 0.2);
    expect(a.overriddenBy(const CssDecl(opacity: null)).opacity, 0.4);
    expect(a.overriddenBy(const CssDecl(underline: true)).opacity, 0.4);
    final CssDecl css = CssSheet.parseInline('background-color:#ff00ff;opacity:.6');
    expect(css.opacity, 0.6);
    expect(css.bgArgb, 0xFFFF00FF);
  });

  test('real native group RGBA: guide-like magenta box .8/.6/.5/.4/.2 fades background AND opaque black glyphs to group alpha; blue border too; opacity1 legacy byte-equal; 0 paints nothing', () async {
    const String body = '<div class="box"><p>OPACITY GROUP</p></div>';
    const String base = '.box{background-color:#ff00ff;}';
    final ChapterLayout plain = await _layout(body, base);
    final ChapterLayout one = await _layout(body, '.box{background-color:#ff00ff;opacity:1}');
    final ({Uint8List rgba, int w, int h}) rp = await _render(plain.pages.single);
    final ({Uint8List rgba, int w, int h}) r1 = await _render(one.pages.single);
    expect(r1.rgba, orderedEquals(rp.rgba), reason: 'explicit opacity:1 takes legacy path byte-for-byte');
    expect(_sig(one), _sig(plain));
    // Single-paragraph decorated containers now use the same structural box as
    // multi-paragraph ones (so their border/padding is not lost). Explicit
    // opacity:1 remains fully opaque and renders byte-identically.
    expect(plain.pages.single.backdrops, hasLength(1));
    expect(plain.pages.single.backdrops.single.opacity, 1.0);
    expect(one.pages.single.backdrops.single.opacity, 1.0);
    // Reference grouped geometry at alpha .999 (rounds to opaque byte 255) to locate pixels.
    final ChapterLayout ref = await _layout(body, '.box{background-color:#ff00ff;opacity:.999}');
    final ContainerBackdropItem bd = ref.pages.single.backdrops.single;
    final int ox = ref.pages.single.contentOrigin.dx.round(), oy = ref.pages.single.contentOrigin.dy.round();
    final int bx = ox + bd.x.round(), by = oy + bd.y.round(), bw = bd.width.round(), bh = bd.height.round();
    expect(bdup(bd), true);
    (int, int, int, int) bg = _rgba(rp.rgba, rp.w, bx + bw - 20, by + 20);
    expect(bg, (255, 0, 255, 255));
    int? tx, ty;
    for (int y = by + 2; y < by + bh - 2 && tx == null; y++) {
      for (int x = bx + 2; x < bx + bw - 2; x++) {
        final (int, int, int, int) c = _rgba(rp.rgba, rp.w, x, y);
        if (c.$1 < 8 && c.$2 < 8 && c.$3 < 8 && c.$4 == 255) { tx = x; ty = y; break; }
      }
    }
    expect(tx, isNotNull, reason: 'opaque black glyph ink exists in baseline magenta box');
    expect(bh, greaterThan(10));

    final Map<String, double> guides = <String, double>{'0.8': 0.8, '0.6': 0.6, '0.5': 0.5, '0.4': 0.4, '0.2': 0.2, '0': 0.0};
    for (final MapEntry<String, double> e in guides.entries) {
      final double a = e.value;
      final ChapterLayout l = await _layout(body, '.box{background-color:#ff00ff;opacity:${e.key}}');
      expect(l.pages.length, plain.pages.length);
      expect(_sig(l), _sig(plain), reason: 'opacity ${e.key} is paint-only, geometry/text unchanged');
      expect(l.pages.single.plainText, plain.pages.single.plainText);
      final ContainerBackdropItem g = l.pages.single.backdrops.single;
      expect(g.opacity, a);
      expect(g.opacityBlockIndex, plain.pages.single.items.whereType<TextItem>().single.blockIndex);
      final ({Uint8List rgba, int w, int h}) r = await _render(l.pages.single, savePng: e.key == '0.5' ? Platform.environment['NC_VISUAL_OPACITY_PNG'] : null);
      if (a == 0) {
        for (int i = 0; i < r.rgba.length; i += 4) {
          if (r.rgba[i] != 255 || r.rgba[i + 1] != 255 || r.rgba[i + 2] != 255 || r.rgba[i + 3] != 255) {
            fail('opacity:0 must not paint any group pixels; found ${_rgba(r.rgba, r.w, (i ~/ 4) % r.w, (i ~/ 4) ~/ r.w)} at pixel ${i ~/ 4}');
          }
        }
        continue;
      }
      // Magenta fill is one half of the group; white paper behind => R/B stay 255, G = 255*(1-a).
      final (int, int, int, int) bgA = _rgba(r.rgba, r.w, bx + bw - 20, by + 20);
      expect(bgA.$1, 255); expect(bgA.$3, 255); expect(bgA.$4, 255);
      // Native 8-bit alpha quantization/premultiply rounding: allow ±2 around the ideal.
      expect(bgA.$2, closeTo(255 * (1 - a), 2), reason: 'fill alpha ${e.key}');
      // Pure opaque black glyph drawn in SAME layer => gray 255*(1-a) on every channel, not magenta-tinted.
      final (int, int, int, int) inkA = _rgba(r.rgba, r.w, tx!, ty!);
      expect(inkA.$1, closeTo(255 * (1 - a), 2), reason: 'text R alpha ${e.key}');
      expect(inkA.$2, closeTo(255 * (1 - a), 2), reason: 'text G alpha ${e.key}');
      expect(inkA.$3, closeTo(255 * (1 - a), 2), reason: 'text B alpha ${e.key}');
      expect(inkA.$4, 255);
    }

    // Border belongs to the decorated group too: blue edge fades with fill/text at same alpha.
    const String bordered = '.box{background-color:#ff00ff;border:6pt solid #0000ff}';
    final ChapterLayout bHalf = await _layout(body, '$bordered.box{opacity:.5}');
    final ChapterLayout bRef = await _layout(body, '$bordered.box{opacity:.999}');
    // Grouped reference geometry at .999 (alpha rounds to opaque 255); plain legacy single-box
    // border is inset differently, so locate the real blue border in the grouped reference.
    final ({Uint8List rgba, int w, int h}) rb = await _render(bRef.pages.single);
    final ({Uint8List rgba, int w, int h}) rh = await _render(bHalf.pages.single);
    final ContainerBackdropItem bb = bRef.pages.single.backdrops.single;
    final int edgeX = ox + bb.x.round() + bb.width.round() ~/ 2, edgeY = oy + bb.y.round() + 2;
    expect(_rgba(rb.rgba, rb.w, edgeX, edgeY), (0, 0, 255, 255));
    final (int, int, int, int) blendedEdge = _rgba(rh.rgba, rh.w, edgeX, edgeY);
    expect(blendedEdge.$1, closeTo(128, 2));
    expect(blendedEdge.$2, closeTo(128, 2));
    expect(blendedEdge.$3, 255);
    expect(bHalf.pages.single.backdrops.single.opacity, 0.5);
    expect(bHalf.pages.single.backdrops.single.box?.borderTop?.width, '6pt');
  });

  test('explicit boundary: single-block decorated div enters group; multi-block/plain paragraph opacity is not half-implemented in this slice', () async {
    final ChapterContent single = _content('.box{background:#ff00ff;opacity:.4}', '<div class="box"><p>one</p></div>');
    expect(single.groups.single.opacity, 0.4);
    expect(single.blocks.single.bgArgb, isNull, reason: 'decoration moved once to group, not copied to child');
    final ChapterContent multi = _content('.box{background:#ff00ff;opacity:.4}', '<div class="box"><p>one</p><p>two</p></div>');
    expect(multi.groups.single.opacity, 1.0, reason: 'multi-block group opacity unsupported -> legacy opaque, not per-child alpha');
    expect(multi.blocks.every((Block b) => b.bgArgb == null), isTrue);
    final ChapterLayout p = await _layout('<p style="opacity:.4">plain</p>', 'p{color:#000000}');
    expect(p.pages.single.backdrops, isEmpty);
    final ({Uint8List rgba, int w, int h}) r = await _render(p.pages.single);
    int dark = 0;
    for (int i = 0; i < r.rgba.length; i += 4) {
      if (r.rgba[i] < 16 && r.rgba[i + 1] < 16 && r.rgba[i + 2] < 16) dark++;
    }
    expect(dark, greaterThan(20), reason: 'unsupported plain paragraph stays opaque black, not falsely faded');
  });
}

bool bdup(ContainerBackdropItem bd) => bd.width > 0 && bd.height > 0;
