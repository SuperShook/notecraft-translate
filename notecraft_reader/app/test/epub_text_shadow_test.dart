// CSS text-shadow: parser/cascade/per-run native ui.Shadow rendering.
// Verifies canonical none reset, multi-layer/colors/offsets, CSS blur→Gaussian
// sigma mapping via dart:ui.Shadow, inheritance/independence from decoration,
// unchanged text layout metrics and real painted pixels (default baseline ==
// explicit none; shadow adds visible offset color outside glyphs).
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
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
const LayoutColors _darkColors = LayoutColors(
  text: ui.Color(0xFFE8E2D6),
  muted: ui.Color(0xFFB0A999),
  link: ui.Color(0xFF66B3FF),
  codeBackground: ui.Color(0xFF2E2A22),
  rule: ui.Color(0xFF5A5244),
  quoteBar: ui.Color(0xFF8A8170),
  paper: ui.Color(0xFF241F17),
);

Future<ChapterLayout> _layout(String body, String css,
        {LayoutColors colors = _colors, String lang = 'en'}) async =>
    layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>$css</style></head><body>$body</body></html>',
        basePath: 'OEBPS/text/shadows.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage(lang),
      colors: colors,
      imageLoader: (String p) async => null,
    );

List<TextItem> _items(ChapterLayout l) => <TextItem>[
  for (final LaidOutPage p in l.pages)
    for (final PageItem it in p.items)
      if (it is TextItem) it,
];

TextSpan? _spanWith(TextSpan root, String needle) {
  if ((root.text ?? '').contains(needle)) return root;
  for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) {
      final TextSpan? found = _spanWith(child, needle);
      if (found != null) return found;
    }
  }
  return null;
}

TextStyle _style(TextItem it, String token) =>
    _spanWith(it.painter.text! as TextSpan, token)!.style!;

Future<Uint8List> _renderPainter(TextPainter painter, int w, int h,
    {int pad = 12}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  painter.paint(canvas, ui.Offset(pad.toDouble(), pad.toDouble()));
  final ui.Picture p = rec.endRecording();
  final ui.Image img = await p.toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  p.dispose();
  return bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
}

({int nonWhite, int redDominant}) _countPixels(Uint8List px, int w, int h) {
  int nonWhite = 0;
  int red = 0;
  for (int i = 0; i < px.length; i += 4) {
    final int r = px[i];
    final int g = px[i + 1];
    final int b = px[i + 2];
    if (r < 250 || g < 250 || b < 250) nonWhite++;
    if (r > 120 && r > g + 25 && r > b + 25) red++;
  }
  return (nonWhite: nonWhite, redDominant: red);
}

int _diffBytes(Uint8List a, Uint8List b) {
  int diff = 0;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) diff++;
  }
  return diff;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('text-shadow parser: none sentinel, single/multi layer, color before/after/middle, negative offsets, zero/default blur, rgba alpha, canonical forms', () {
    final CssDecl none = CssSheet.parseInline('text-shadow:NONE');
    expect(none.textShadow, 'none');
    expect(none.isEmpty, isFalse);
    expect(none.affectsBlock, isTrue);

    expect(CssSheet.parseInline('text-shadow:2pt 3pt').textShadow,
        '2pt 3pt 0 currentColor');
    expect(CssSheet.parseInline('text-shadow:red 2pt 3pt').textShadow,
        '2pt 3pt 0 #ff0000');
    expect(CssSheet.parseInline('text-shadow:2pt 3pt red').textShadow,
        '2pt 3pt 0 #ff0000');
    expect(CssSheet.parseInline('text-shadow:2pt red 3pt').textShadow,
        '2pt 3pt 0 #ff0000');
    expect(CssSheet.parseInline('text-shadow:2pt 3pt currentColor').textShadow,
        '2pt 3pt 0 currentColor');
    expect(
        CssSheet.parseInline('text-shadow:2pt 3pt rgba(255, 0, 0, 0.5)')
            .textShadow,
        '2pt 3pt 0 #ff000080');
    expect(
        CssSheet.parseInline('text-shadow:2pt 3pt rgba(0,0,255,.25)')
            .textShadow,
        '2pt 3pt 0 #0000ff40');
    expect(CssSheet.parseInline('text-shadow:-2px -3pt 4pt #00ff00').textShadow,
        '-2px -3pt 4pt #00ff00');
    expect(CssSheet.parseInline('text-shadow:1px 1px 0 #0000ff').textShadow,
        '1px 1px 0 #0000ff');
    expect(CssSheet.parseInline('text-shadow:0 0').textShadow,
        '0 0 0 currentColor');
    expect(CssSheet.parseInline('text-shadow:+2px -0px navy').textShadow,
        '2px 0 0 #000080');
    expect(CssSheet.parseInline('text-shadow:1pt 2pt transparent').textShadow,
        '1pt 2pt 0 #00000000');
    expect(
        CssSheet.parseInline(
                'text-shadow:1pt 2pt #ff0000, -1px 0 3px rgba(0,0,255,.5), .5em .25em currentColor')
            .textShadow,
        '1pt 2pt 0 #ff0000, -1px 0 3px #0000ff80, .5em .25em 0 currentColor');
    // Eight layers accepted; nine rejected as an engineering-bounded whole.
    final String eight =
        List<String>.filled(8, '1px 2px red').join(', ');
    expect(CssSheet.parseInline('text-shadow:$eight').textShadow,
        List<String>.filled(8, '1px 2px 0 #ff0000').join(', '));
    final String nine = List<String>.filled(9, '1px 2px red').join(', ');
    expect(CssSheet.parseInline('text-shadow:$nine').textShadow, isNull);
  });

  test('text-shadow parser rejects malformed declarations as a whole and keeps previous valid declaration', () {
    for (final String bad in <String>[
      '',
      ' ',
      '1px red', // only one length
      '1px 2px 3px 4px red', // four lengths
      '1px 2px -1px red', // negative blur
      '1px 2px -0.25pt red', // negative blur
      '1 2 red', // nonzero unitless offsets
      '1px 2px 3 red', // nonzero unitless blur
      '1px 2px 10%', // percentage length invalid for text-shadow
      '1px 2px red blue', // multiple colors
      '1px 2px bogus', // bad color
      '1px 2px hsl(0, 100%, 50%)', // existing CSS color parser has no hsl
      '1px 2px,', // empty trailing layer
      ',1px 2px red',
      '1px 2px red,,0 0 blue',
      'none, 1px 2px red',
      '1px 2px none',
      '1px 2px rgb(255, 0)', // bad rgb color
    ]) {
      final String css = 'text-shadow:$bad';
      expect(CssSheet.parseInline(css).textShadow, isNull, reason: bad);
    }
    final CssDecl keep = CssSheet.parseInline(
        'text-shadow:1pt 2pt red;text-shadow:-1px 0 -1pt red');
    expect(keep.textShadow, '1pt 2pt 0 #ff0000',
        reason: 'invalid later declaration ignored, earlier valid retained');
  });

  test('text-shadow cascade: isEmpty/affectsBlock/overriddenBy, explicit none sentinel beats inherited shadow, unrelated properties independent', () {
    const CssDecl shadow = CssDecl(textShadow: '1pt 1pt 0 #ff0000');
    const CssDecl reset = CssDecl(textShadow: 'none');
    const CssDecl deco = CssDecl(underline: true);
    expect(shadow.isEmpty, isFalse);
    expect(shadow.affectsBlock, isTrue);
    expect(reset.isEmpty, isFalse);
    expect(reset.affectsBlock, isTrue);
    expect(shadow.overriddenBy(deco).textShadow, shadow.textShadow);
    expect(deco.overriddenBy(shadow).underline, isTrue);
    expect(deco.overriddenBy(shadow).textShadow, shadow.textShadow);
    final CssDecl childReset = shadow.overriddenBy(reset);
    expect(childReset.textShadow, 'none');
    expect(childReset.textShadow, isNotNull, reason: 'none is a sentinel, not absent');
    final CssDecl childShadow = reset.overriddenBy(shadow);
    expect(childShadow.textShadow, shadow.textShadow);
  });

  test('real TextStyle.shadows: offsets/colors/alphas/multi-layer/sharp zero blur and native blurSigma = CSS radius / 2; em/px/pt relative to run CSS font size', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="multi">multishadow</span> '
      '<span class="sharp">sharpzero</span> '
      '<span class="blurred">blurred</span> '
      '<span class="pxu">pxunit</span> '
      '<span class="emu">emunit</span> '
      '<span class="tiny">tinyblur</span> '
      '<span class="cur">currentcolor</span> '
      '<span class="none">noneshadow</span></p>',
      'p{font-size:16pt;letter-spacing:2pt;color:#336699;text-shadow:1pt 2pt #ff0000}'
          '.multi{text-shadow:1pt 2pt #ff0000, -2pt 1pt 4pt rgba(0,0,255,0.5)}'
          '.sharp{text-shadow:3pt -1pt 0 #00ff00}'
          '.blurred{text-shadow:0 0 4pt #00ff00}'
          '.pxu{text-shadow:2px 3px 8px currentColor}'
          '.emu{text-shadow:.5em 1em 2em red}'
          '.tiny{text-shadow:1pt 1pt .5pt red}'
          '.cur{text-shadow:1pt 1pt}'
          '.none{text-shadow:none}',
    );
    final TextItem it = _items(l).single;
    // Root style: flat red shadow offset 1,2 pt; no blur; default currentColor.
    final List<ui.Shadow> root = _style(it, 'root ').shadows!;
    expect(root.length, 1);
    expect(root[0].offset, const ui.Offset(1, 2));
    expect(root[0].color.toARGB32(), 0xFFFF0000);
    expect(root[0].blurRadius, 0);
    expect(root[0].blurSigma, 0);

    // Multi-layer preserves order, offsets/negative offset, color alpha & blur.
    final List<ui.Shadow> multi = _style(it, 'multishadow').shadows!;
    expect(multi.length, 2);
    expect(multi[0].offset, const ui.Offset(1, 2));
    expect(multi[0].color.toARGB32(), 0xFFFF0000);
    expect(multi[0].blurRadius, 0);
    expect(multi[1].offset, const ui.Offset(-2, 1));
    expect(multi[1].color.toARGB32(), 0x800000FF);
    expect(multi[1].blurSigma, closeTo(2.0, 1e-4), reason: 'CSS 4pt blur → sigma 2');
    expect(multi[1].blurRadius, closeTo((2.0 - 0.5) / 0.57735, 1e-4),
        reason: 'inverse of Skia convertRadiusToSigma, not CSS px=sigma');

    final ui.Shadow sharp = _style(it, 'sharpzero').shadows!.single;
    expect(sharp.offset, const ui.Offset(3, -1));
    expect(sharp.color.toARGB32(), 0xFF00FF00);
    expect(sharp.blurRadius, 0);
    expect(sharp.blurSigma, 0);

    final ui.Shadow blurred = _style(it, 'blurred').shadows!.single;
    expect(blurred.offset, ui.Offset.zero);
    expect(blurred.blurSigma, closeTo(2.0, 1e-4));
    expect(blurred.blurRadius, closeTo((2.0 - 0.5) / 0.57735, 1e-4));

    // px→pt kCssPxToPt (0.75), em/rem relative to run CSS font size 16pt.
    final ui.Shadow px = _style(it, 'pxunit').shadows!.single;
    expect(px.offset.dx, closeTo(2 * kCssPxToPt, 1e-9));
    expect(px.offset.dy, closeTo(3 * kCssPxToPt, 1e-9));
    expect(px.color.toARGB32(), 0xFF336699, reason: 'currentColor = run ink #336699');
    expect(px.blurSigma, closeTo((8 * kCssPxToPt) / 2, 1e-4));

    final ui.Shadow em = _style(it, 'emunit').shadows!.single;
    expect(em.offset, const ui.Offset(8, 16));
    expect(em.color.toARGB32(), 0xFFFF0000);
    expect(em.blurSigma, closeTo(16.0, 1e-4)); // blur 2em=32pt → sigma16

    final ui.Shadow tiny = _style(it, 'tinyblur').shadows!.single;
    expect(tiny.blurSigma, 0,
        reason: '0<CSS blur<=1pt cannot express sigma<=0.5 with native radius field; mapped sharp');
    expect(tiny.blurRadius, 0);

    final ui.Shadow cur = _style(it, 'currentcolor').shadows!.single;
    expect(cur.color.toARGB32(), 0xFF336699,
        reason: 'missing color resolves to actual inherited/current run ink');
    expect(_style(it, 'noneshadow').shadows, isNull,
        reason: 'child text-shadow:none clears inherited shadow');
    // Letter spacing/font-size are untouched by shadows.
    expect(_style(it, 'multishadow').fontSize, 16);
    expect(_style(it, 'multishadow').letterSpacing, 2);
  });

  test('inheritance, nested spans, explicit none reset only shadow, inline style/link, adjacent runs with different shadows not merged, light/dark currentColor uses real ownColor', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="wrap">wrap '
      '<span class="none">cleared</span> '
      '<span class="blue">blue</span></span> '
      '<span style="text-shadow:2pt 2pt #00ff00">inline</span> '
      '<a href="#dest" style="text-shadow:1pt 1pt #ff00ff">link</a> '
      '<span class="adjA">aaaa</span><span class="adjB">bbbb</span></p>',
      'p{font-size:16pt;text-decoration:underline;text-shadow:1pt 2pt #ff0000}'
          '.wrap{color:#336699}'
          '.none{text-shadow:none}'
          '.blue{text-shadow:-1pt 1pt 2pt #0000ff}'
          '.adjA{text-shadow:1pt 1pt #ff0000}'
          '.adjB{text-shadow:2pt 2pt #00ff00}',
    );
    final TextItem it = _items(l).single;
    expect(it.text, contains('root wrap cleared blue inline link aaaabbbb'));
    // Parent declaration flows to root and nested span; .wrap only sets color.
    expect(_style(it, 'root ').shadows!.single.offset, const ui.Offset(1, 2));
    expect(_style(it, 'wrap ').shadows!.single.offset, const ui.Offset(1, 2));
    // .none clears only text-shadow; inherited decoration underline remains.
    final TextStyle cleared = _style(it, 'cleared');
    expect(cleared.shadows, isNull);
    expect(cleared.decoration, TextDecoration.underline);
    // Sibling overrides.
    final ui.Shadow blue = _style(it, 'blue').shadows!.single;
    expect(blue.offset, const ui.Offset(-1, 1));
    expect(blue.color.toARGB32(), 0xFF0000FF);
    expect(blue.blurSigma, closeTo(1.0, 1e-4));
    // Inline style span and link run propagate shadows.
    final ui.Shadow inline = _style(it, 'inline').shadows!.single;
    expect(inline.offset, const ui.Offset(2, 2));
    expect(inline.color.toARGB32(), 0xFF00FF00);
    final ui.Shadow link = _style(it, 'link').shadows!.single;
    expect(link.offset, const ui.Offset(1, 1));
    expect(link.color.toARGB32(), 0xFFFF00FF);
    // Adjacent spans differing only by shadow must stay separate runs/styles.
    final TextRun runA = it.runs.firstWhere((TextRun r) => r.text.contains('aaaa'));
    final TextRun runB = it.runs.firstWhere((TextRun r) => r.text.contains('bbbb'));
    expect(runA.text, 'aaaa');
    expect(runB.text, 'bbbb');
    expect(runA.textShadow, '1pt 1pt 0 #ff0000');
    expect(runB.textShadow, '2pt 2pt 0 #00ff00');

    // Dark theme: default currentColor uses actual theme text color; link run
    // currentColor uses its own link ink (ownColor), explicit red preserved.
    final ChapterLayout dark = await _layout(
      '<p>darktext <a href="#x">darklink</a> <span class="red">explicitred</span></p>',
      'p{font-size:16pt;text-shadow:1pt 1pt}'
          '.red{text-shadow:2pt 2pt #ff0000}',
      colors: _darkColors,
    );
    final TextItem darkIt = _items(dark).single;
    expect(_style(darkIt, 'darktext').color, isNull,
        reason: 'inherits root theme ink when author sets no color');
    expect(_style(darkIt, 'darktext').shadows!.single.color.toARGB32(),
        _darkColors.text.toARGB32());
    expect(_style(darkIt, 'darklink').color!.toARGB32(),
        _darkColors.link.toARGB32());
    expect(_style(darkIt, 'darklink').shadows!.single.color.toARGB32(),
        _darkColors.link.toARGB32(),
        reason: 'currentColor shadow resolves to the link run ownColor, not default text');
    expect(_style(darkIt, 'explicitred').shadows!.single.color.toARGB32(),
        0xFFFF0000);
  });

  test('layout metrics unchanged: TextPainter width/height/line metrics identical with default, explicit none and multi-layer blur shadow; undeclared/none shadows null', () async {
    const String body = '<p>The quick brown fox jumps over the lazy dog 0123456789.</p>';
    const String baseProps =
        'font-size:16pt;letter-spacing:1.5pt;word-spacing:1pt;line-height:1.5';
    final ChapterLayout plain = await _layout(body, 'p{$baseProps}');
    final ChapterLayout explicitNone =
        await _layout(body, 'p{$baseProps;text-shadow:none}');
    final ChapterLayout shadowed = await _layout(body,
        'p{$baseProps;text-shadow:2pt 3pt 4pt #ff0000, -1pt 1pt 0 #0000ff}');
    final TextItem p = _items(plain).single;
    final TextItem n = _items(explicitNone).single;
    final TextItem s = _items(shadowed).single;
    expect(p.painter.width, s.painter.width);
    expect(p.painter.height, s.painter.height);
    expect(p.painter.computeLineMetrics().length,
        s.painter.computeLineMetrics().length);
    final List<LineMetrics> pl = p.painter.computeLineMetrics();
    final List<LineMetrics> sl = s.painter.computeLineMetrics();
    for (int i = 0; i < pl.length; i++) {
      expect(pl[i].width, closeTo(sl[i].width, 1e-9));
      expect(pl[i].height, closeTo(sl[i].height, 1e-9));
      expect(pl[i].baseline, closeTo(sl[i].baseline, 1e-9));
      expect(pl[i].left, closeTo(sl[i].left, 1e-9));
    }
    expect(p.text, s.text);
    expect(p.runs.length, s.runs.length);
    expect(p.text, n.text);
    expect(p.painter.width, n.painter.width);
    expect(p.painter.height, n.painter.height);
    // Undeclared, explicit none and inherited-reset all keep native shadows null.
    expect(_style(p, 'The quick').shadows, isNull);
    expect(_style(n, 'The quick').shadows, isNull);
    expect(s.runs.every((TextRun r) => r.textShadow != null), isTrue);
    expect(_style(s, 'The quick').shadows!.length, 2);
    expect(s.runs.first.fontSizeScale, p.runs.first.fontSizeScale);
    expect(s.runs.first.letterSpacingSpec, p.runs.first.letterSpacingSpec);
  });

  test('inline image placeholder run is unstyled and native shadows/decoration are ignored like decoration; surrounding text keeps shadows', () async {
    final ChapterLayout l = await _layout(
      '<p>甲<img src="zi.png" width="1em"/>乙</p>',
      'p{font-size:16pt;text-decoration:underline;text-shadow:1pt 2pt #ff0000}',
    );
    final TextItem it = _items(l).first;
    final TextRun img = it.runs.firstWhere((TextRun r) => r.imagePath != null);
    expect(img.text, TextRun.imagePlaceholder);
    expect(img.textShadow, isNull,
        reason: 'synthetic inline image placeholder carries only image fields');
    final TextSpan? placeholder = _spanWith(
        it.painter.text! as TextSpan, TextRun.imagePlaceholder);
    expect(placeholder, isNotNull);
    expect(placeholder!.style!.shadows, isNull,
        reason: 'image run must not cast glyph text-shadow');
    expect(placeholder.style!.decoration, isNull,
        reason: 'image run ignores decoration too');
    // Surrounding text runs still carry native shadows.
    expect(_style(it, '甲').shadows!.single.offset, const ui.Offset(1, 2));
    expect(_style(it, '乙').shadows!.single.offset, const ui.Offset(1, 2));
  });

  test('painted pixels: default undeclared equals explicit none byte-for-byte; real shadow renders visible offset red outside glyphs; blurred shadow visible; no shadow pixels in baseline', () async {
    const String body = '<p>SHADOW text</p>';
    final TextItem plain = _items(await _layout(body, 'p{font-size:24pt;color:#000000}')).single;
    final TextItem explicitNone = _items(await _layout(
        body, 'p{font-size:24pt;color:#000000;text-shadow:none}')).single;
    final TextItem sharp = _items(await _layout(
        body, 'p{font-size:24pt;color:#000000;text-shadow:3pt 3pt 0 #ff0000}')).single;
    final TextItem blurred = _items(await _layout(
        body, 'p{font-size:24pt;color:#000000;text-shadow:3pt 3pt 6pt #ff0000}')).single;
    const int pad = 12;
    final int w = plain.painter.width.ceil() + pad * 2;
    final int h = plain.painter.height.ceil() + pad * 2 + 18;
    final Uint8List pxPlain = await _renderPainter(plain.painter, w, h, pad: pad);
    final Uint8List pxNone = await _renderPainter(explicitNone.painter, w, h, pad: pad);
    final Uint8List pxSharp = await _renderPainter(sharp.painter, w, h, pad: pad);
    final Uint8List pxBlur = await _renderPainter(blurred.painter, w, h, pad: pad);
    expect(_diffBytes(pxPlain, pxNone), 0,
        reason: 'default undeclared baseline is pixel-identical to explicit text-shadow:none');
    final ({int nonWhite, int redDominant}) bp = _countPixels(pxPlain, w, h);
    final ({int nonWhite, int redDominant}) sp = _countPixels(pxSharp, w, h);
    final ({int nonWhite, int redDominant}) bl = _countPixels(pxBlur, w, h);
    expect(bp.nonWhite, greaterThan(0), reason: 'baseline glyphs rendered');
    expect(bp.redDominant, 0, reason: 'no shadow/red pixels without declaration');
    expect(sp.redDominant, greaterThan(0),
        reason: 'offset red shadow visibly painted outside/around glyphs');
    expect(sp.nonWhite, greaterThan(bp.nonWhite),
        reason: 'shadow extends colored coverage beyond baseline glyph pixels');
    expect(bl.redDominant, greaterThan(0),
        reason: 'real Gaussian blurred shadow still visibly painted');
    expect(_diffBytes(pxPlain, pxSharp), greaterThan(0));
    expect(_diffBytes(pxPlain, pxBlur), greaterThan(0));
    // Blur spreads/changes shadow silhouette relative to sharp zero-blur.
    expect(_diffBytes(pxSharp, pxBlur), greaterThan(0));
    expect(sharp.painter.width, plain.painter.width);
    expect(sharp.painter.height, plain.painter.height);
  });
}
