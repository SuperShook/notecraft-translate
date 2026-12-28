// CSS block-level font-size inheritance: nested blocks compound em/% against
// their parent's computed author size. px/pt parents become the basis for child
// relative sizes; rem resets to the reader's root baseline. Native metrics and
// original text are checked rather than only parser fields.
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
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

const double _base = 17.5;

ChapterContent _parse(String body, String css) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/text/blockfont.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(ChapterContent c, {double base = _base}) =>
    layoutChapter(
      content: c,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('en').copyWith(bodySize: base),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

Block _block(ChapterContent c, String starts) =>
    c.blocks.singleWhere((Block b) => b.plainText.startsWith(starts));
TextItem _item(ChapterLayout l, String starts) => l.pages
    .expand((LaidOutPage p) => p.items)
    .whereType<TextItem>()
    .singleWhere((TextItem t) => t.text.startsWith(starts));
TextSpan? _spanWith(TextSpan root, String needle) {
  if ((root.text ?? '').contains(needle) && root.style?.fontSize != null) {
    return root;
  }
  for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) {
      final TextSpan? found = _spanWith(child, needle);
      if (found != null) return found;
    }
  }
  return null;
}

double _nativeSize(TextItem it, String needle) =>
    _spanWith(it.painter.text! as TextSpan, needle)!.style!.fontSize!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nested block em sizes compound: div 1.2em → p 1.2em is 1.44× reader base', () async {
    const String bodyText = 'Nested paragraph text';
    final ChapterContent c = _parse(
      '<div class="outer"><p class="inner">$bodyText</p><p>Plain child</p></div><p>Outside</p>',
      '.outer{font-size:1.2em}.inner{font-size:1.2em}',
    );
    final Block nested = _block(c, 'Nested');
    expect(
      nested.fontSizeSpec,
      '1.2em',
      reason: 'raw declaration remains recorded',
    );
    expect(nested.resolvedFontSize!.absolutePt, isNull);
    expect(nested.resolvedFontSize!.factor, closeTo(1.44, 1e-9));
    expect(
      _block(c, 'Plain child').resolvedFontSize!.factor,
      closeTo(1.2, 1e-9),
    );
    expect(_block(c, 'Outside').resolvedFontSize, isNull);
    final ChapterLayout l = await _layout(c);
    final TextItem it = _item(l, 'Nested');
    expect(it.text, bodyText);
    expect(it.runs.map((TextRun r) => r.text).join(), bodyText);
    expect(_nativeSize(it, 'Nested'), closeTo(_base * 1.44, 0.001));
    expect(
      _nativeSize(_item(l, 'Plain child'), 'Plain'),
      closeTo(_base * 1.2, 0.001),
    );
    expect(_nativeSize(_item(l, 'Outside'), 'Outside'), closeTo(_base, 0.001));
    expect(it.height, greaterThan(_item(l, 'Plain child').height + 0.01));
    expect(
      _item(l, 'Plain child').height,
      greaterThan(_item(l, 'Outside').height + 0.01),
    );
  });

  test('percentage nesting and sibling isolation: 1.5em → 50% → 2em = 1.5×, .75×, 1.5×', () async {
    final ChapterContent c = _parse(
      '<div class="a"><p>A1</p><div class="b"><p>B1</p><p class="c">C1</p><p>B2</p></div><p>A2</p></div>',
      '.a{font-size:1.5em}.b{font-size:50%}.c{font-size:2em}',
    );
    expect(_block(c, 'A1').resolvedFontSize!.factor, closeTo(1.5, 1e-9));
    expect(_block(c, 'B1').resolvedFontSize!.factor, closeTo(.75, 1e-9));
    expect(_block(c, 'C1').resolvedFontSize!.factor, closeTo(1.5, 1e-9));
    expect(
      _block(c, 'B2').resolvedFontSize!.factor,
      closeTo(.75, 1e-9),
      reason: 'override in one child must not leak to later sibling',
    );
    expect(
      _block(c, 'A2').resolvedFontSize!.factor,
      closeTo(1.5, 1e-9),
      reason:
          'descendant override must not rewrite parent or its following blocks',
    );
    final ChapterLayout l = await _layout(c);
    for (final MapEntry<String, double> e in <String, double>{
      'A1': 1.5,
      'B1': .75,
      'C1': 1.5,
      'B2': .75,
      'A2': 1.5,
    }.entries) {
      final TextItem it = _item(l, e.key);
      expect(
        _nativeSize(it, e.key),
        closeTo(_base * e.value, .001),
        reason: e.key,
      );
      expect(it.text, e.key);
    }
  });

  test('absolute px/pt block bases scale child em/% as lengths; rem returns to reader root', () async {
    final ChapterContent c = _parse(
      '<div class="px"><p class="em">PXem</p><p class="half">PXhalf</p></div>'
          '<div class="pt"><p class="ptem">PTem</p><div class="rem"><p class="remchild">REMchild</p><p>REMplain</p></div></div>',
      '.px{font-size:24px}.em{font-size:1.5em}.half{font-size:50%}'
          '.pt{font-size:20pt}.ptem{font-size:.5em}.rem{font-size:1.5rem}.remchild{font-size:50%}',
    );
    expect(_block(c, 'PXem').resolvedFontSize!.absolutePt, closeTo(27, 1e-9));
    expect(_block(c, 'PXhalf').resolvedFontSize!.absolutePt, closeTo(9, 1e-9));
    expect(_block(c, 'PTem').resolvedFontSize!.absolutePt, closeTo(10, 1e-9));
    expect(_block(c, 'REMplain').resolvedFontSize!.absolutePt, isNull);
    expect(
      _block(c, 'REMplain').resolvedFontSize!.factor,
      closeTo(1.5, 1e-9),
      reason: 'rem is relative to reader root, not the 20pt parent',
    );
    expect(_block(c, 'REMchild').resolvedFontSize!.factor, closeTo(.75, 1e-9));
    final ChapterLayout l = await _layout(c);
    expect(_nativeSize(_item(l, 'PXem'), 'PXem'), closeTo(27, .001));
    expect(_nativeSize(_item(l, 'PXhalf'), 'PXhalf'), closeTo(9, .001));
    expect(_nativeSize(_item(l, 'PTem'), 'PTem'), closeTo(10, .001));
    expect(
      _nativeSize(_item(l, 'REMplain'), 'REMplain'),
      closeTo(_base * 1.5, .001),
      reason: 'rem does not multiply the absolute parent by 1.5',
    );
    expect(
      _nativeSize(_item(l, 'REMchild'), 'REMchild'),
      closeTo(_base * .75, .001),
    );
  });

  test('inline span inside computed-size block compounds with block size; original offsets unchanged', () async {
    const String original = 'Base Big Small';
    final ChapterContent c = _parse(
      '<div class="outer"><p><span class="big">Base</span> Big <span class="half">Small</span></p></div>',
      '.outer{font-size:1.5em}.big{font-size:1.5em}.half{font-size:50%}',
    );
    final ChapterLayout l = await _layout(c);
    final TextItem it = _item(l, 'Base');
    expect(it.text, original);
    expect(_nativeSize(it, 'Base'), closeTo(_base * 1.5 * 1.5, .001));
    expect(_nativeSize(it, 'Big'), closeTo(_base * 1.5, .001));
    expect(_nativeSize(it, 'Small'), closeTo(_base * .75, .001));
    final TextRun spanRun = it.runs.firstWhere((TextRun r) => r.text == 'Base');
    expect(spanRun.fontSizeScale, closeTo(1.5, 1e-9));
    expect(spanRun.fontSizeAbsolutePt, isNull);
    // No marker/placeholder inserted: logical text equals source characters.
    expect(it.text.codeUnitAt(0), original.codeUnitAt(0));
    expect(it.text.length, original.length);
  });

  test('computed block font feeds line-height px/% and group padding em', () async {
    final ChapterContent c = _parse(
      '<div class="outer"><div class="inner"><p class="line">Measured line</p>'
          '<p class="pct">Percent line</p></div>'
          '<div class="box"><p>Boxed child</p><p>Boxed second</p></div></div>',
      '.outer{font-size:1.2em}.inner{font-size:1.2em}'
          '.line{line-height:36px}.pct{line-height:120%}'
          '.box{font-size:1.2em;border:2px solid #aa0000;background:#fff2cc;padding:1em}'
          'p{margin:0}',
    );
    final ChapterLayout l = await _layout(c);
    final TextItem line = _item(l, 'Measured line');
    const double size = _base * 1.44;
    expect(_nativeSize(line, 'Measured'), closeTo(size, .001));
    // 36 CSS px = 27 pt fixed line box, independent of final font size.
    expect(
      line.height,
      closeTo(27.0, .15),
      reason: 'px line-height uses final computed size',
    );
    final TextSpan root = line.painter.text! as TextSpan;
    expect(
      _spanWith(root, 'Measured')!.style!.height,
      closeTo(27.0 / size, .002),
    );
    final TextItem pctLine = _item(l, 'Percent line');
    expect(_nativeSize(pctLine, 'Percent'), closeTo(size, .001));
    expect(
      pctLine.height,
      closeTo(size * 1.2, .3),
      reason: 'percent line-height resolves against computed block size (native line-box rounding)',
    );
    expect(
      _spanWith(pctLine.painter.text! as TextSpan, 'Percent')!.style!.height,
      closeTo(1.2, .002),
    );
    expect(c.groups.length, 1);
    final DecoratedBlockGroup g = c.groups.single;
    expect(g.resolvedFontSize!.factor, closeTo(1.44, 1e-9));
    final ContainerBackdropItem bd = l.pages
        .expand((LaidOutPage p) => p.backdrops)
        .single;
    final TextItem boxed = _item(l, 'Boxed child');
    // Inner box's own 1.2em compounds with outer 1.2em = 1.44×17.5 = 25.2pt.
    // padding:1em is therefore 25.2pt; 2px border is 1.5pt.
    expect(
      boxed.x - bd.x,
      closeTo(26.7, .05),
      reason: 'group padding em follows its resolved author font-size',
    );
    expect(boxed.y - bd.y, closeTo(26.7, .05));
    expect(_nativeSize(boxed, 'Boxed'), closeTo(25.2, .001));
  });

  test('same parsed content reflows correctly when reader base changes; invalid sizes inherit', () async {
    final ChapterContent c = _parse(
      '<div class="outer"><p>Normal</p><p class="bad">Invalid</p><p class="zero">Zero</p></div>',
      '.outer{font-size:1.5em}.bad{font-size:-2em}.zero{font-size:0em}',
    );
    for (final double base in <double>[17.5, 12, 24]) {
      final ChapterLayout l = await _layout(c, base: base);
      expect(
        _nativeSize(_item(l, 'Normal'), 'Normal'),
        closeTo(base * 1.5, .001),
      );
      expect(
        _nativeSize(_item(l, 'Invalid'), 'Invalid'),
        closeTo(base * 1.5, .001),
        reason:
            'invalid font-size declaration is ignored, inherited size remains',
      );
      expect(_nativeSize(_item(l, 'Zero'), 'Zero'), closeTo(base * 1.5, .001));
      expect(_item(l, 'Normal').text, 'Normal');
    }
  });

  test('direct text and list items inherit computed block font; unstyled baseline stays exact', () async {
    final ChapterContent styled = _parse(
      '<div class="outer">Loose text<ul><li>List child</li></ul></div>',
      '.outer{font-size:1.25em}',
    );
    final ChapterLayout sl = await _layout(styled);
    expect(
      _nativeSize(_item(sl, 'Loose'), 'Loose'),
      closeTo(_base * 1.25, .001),
    );
    expect(
      _nativeSize(_item(sl, 'List child'), 'List child'),
      closeTo(_base * 1.25, .001),
    );
    final ChapterContent plain = _parse('<p>Baseline</p><h1>Heading</h1>', '');
    expect(_block(plain, 'Baseline').resolvedFontSize, isNull);
    final ChapterLayout pl = await _layout(plain);
    expect(
      _nativeSize(_item(pl, 'Baseline'), 'Baseline'),
      closeTo(_base, .001),
    );
    expect(
      _nativeSize(_item(pl, 'Heading'), 'Heading'),
      closeTo(_base * 2, .001),
    );
  });
}
