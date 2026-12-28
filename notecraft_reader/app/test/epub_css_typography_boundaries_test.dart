// Easy typography boundaries: explicit line-height:normal must reset an
// inherited authored value; invalid line-heights must not override it;
// text-align-last is not ordinary text-align. Text-indent/margin-left em now
// follow the block's resolved author font-size (computed by block cascade).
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

ChapterContent _parse(String body, String css) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/text/typography.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.a4,
  typo: EbookTypo.forLanguage('en'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _items(ChapterLayout l) =>
    l.pages.expand((LaidOutPage p) => p.items).whereType<TextItem>().toList();
TextItem _item(ChapterLayout l, String prefix) =>
    _items(l).singleWhere((TextItem t) => t.text.startsWith(prefix));
TextSpan _firstNativeSpan(TextItem it) {
  final TextSpan root = it.painter.text! as TextSpan;
  if (root.style != null && (root.text ?? '').isNotEmpty) return root;
  for (final InlineSpan s in root.children ?? const <InlineSpan>[]) {
    if (s is TextSpan && (s.text ?? '').isNotEmpty && s.style != null) return s;
  }
  return root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('line-height:normal resets inherited authored ratio; tight siblings keep 1.2', () async {
    final ChapterContent c = _parse(
      '<div class="tight"><p class="reset">Normal line</p><p>Still tight</p></div>',
      '.tight{line-height:1.2}.reset{line-height:normal}',
    );
    final Block reset = c.blocks.singleWhere(
      (Block b) => b.plainText.startsWith('Normal'),
    );
    final Block tight = c.blocks.singleWhere(
      (Block b) => b.plainText.startsWith('Still'),
    );
    expect(
      reset.lineHeightSpec,
      'normal',
      reason: 'explicit normal is a reset sentinel',
    );
    expect(tight.lineHeightSpec, '1.2');
    final ChapterLayout l = await _layout(c);
    final TextItem normal = _item(l, 'Normal line');
    final TextItem still = _item(l, 'Still tight');
    // Reader default for alphabetic typography is 1.72. Same font-size 17.5pt.
    expect(_firstNativeSpan(normal).style!.height, closeTo(1.72, .001));
    expect(_firstNativeSpan(still).style!.height, closeTo(1.2, .001));
    expect(normal.height, greaterThan(still.height + 5));
    expect(normal.text, 'Normal line');
    expect(still.text, 'Still tight');
  });

  test('invalid or non-positive line-height declarations are ignored and inherit parent', () async {
    final ChapterContent c = _parse(
      '<div class="tight"><p class="zero">Zero</p><p class="neg">Negative</p>'
          '<p class="unit">Bad unit</p><p class="ok">Valid percent</p><p class="frac">Fraction</p></div>',
      '.tight{line-height:1.2}.zero{line-height:0}.neg{line-height:-2}'
          '.unit{line-height:2rem}.ok{line-height:150%}.frac{line-height:.8}',
    );
    expect(
      c.blocks
          .singleWhere((Block b) => b.plainText.startsWith('Zero'))
          .lineHeightSpec,
      '1.2',
    );
    expect(
      c.blocks
          .singleWhere((Block b) => b.plainText.startsWith('Negative'))
          .lineHeightSpec,
      '1.2',
    );
    expect(
      c.blocks
          .singleWhere((Block b) => b.plainText.startsWith('Bad unit'))
          .lineHeightSpec,
      '1.2',
    );
    expect(
      c.blocks
          .singleWhere((Block b) => b.plainText.startsWith('Valid percent'))
          .lineHeightSpec,
      '150%',
    );
    expect(
      c.blocks
          .singleWhere((Block b) => b.plainText.startsWith('Fraction'))
          .lineHeightSpec,
      '.8',
    );
    final ChapterLayout l = await _layout(c);
    for (final String label in <String>['Zero', 'Negative', 'Bad unit']) {
      expect(
        _firstNativeSpan(_item(l, label)).style!.height,
        closeTo(1.2, .001),
        reason: 'invalid line-height on $label must not override parent',
      );
    }
    expect(
      _firstNativeSpan(_item(l, 'Valid percent')).style!.height,
      closeTo(1.5, .001),
    );
    expect(
      _firstNativeSpan(_item(l, 'Fraction')).style!.height,
      closeTo(.8, .001),
    );
  });

  test('text-align-last does not overwrite text-align regardless of declaration order', () async {
    final ChapterContent c = _parse(
      '<p class="a">First</p><p class="b">Second</p><p class="c">Only last</p>',
      '.a{text-align:left;text-align-last:right}'
          '.b{text-align:center;text-align-last:justify}'
          '.c{text-align-last:right}',
    );
    expect(c.blocks[0].align, 'left');
    expect(c.blocks[1].align, 'center');
    expect(
      c.blocks[2].align,
      isNull,
      reason: 'unsupported last-line alignment is ignored, not promoted',
    );
    final TextItem a = _item(await _layout(c), 'First');
    expect(a.painter.textAlign, TextAlign.left);
  });

  test('text-indent em uses resolved nested block font size (1.2em×1.2em → 2em = 50.4pt)', () async {
    const String text =
        'Indented nested paragraph with enough words to wrap onto several lines so the first-line indent is measurable in the real native layout geometry.';
    final ChapterContent styled = _parse(
      '<div class="outer"><p class="inner">$text</p></div>',
      '.outer{font-size:1.2em}.inner{font-size:1.2em;text-indent:2em}',
    );
    final ChapterLayout l = await _layout(styled);
    final TextItem it = _item(l, 'Indented');
    expect(it.text, text);
    final List<TextPaintFragment> pieces = it.paintFragments;
    expect(
      pieces.length,
      greaterThanOrEqualTo(2),
      reason: 'positive indent creates first-line + continuation pieces',
    );
    expect(pieces.first.dx, closeTo(2 * 17.5 * 1.44, .05));
    expect(pieces[1].dx, closeTo(0, .001));
    final ChapterContent plain = _parse(
      '<p style="text-indent:2em">$text</p>',
      '',
    );
    final TextItem base = _item(await _layout(plain), 'Indented');
    expect(base.paintFragments.first.dx, closeTo(35, .05));
    expect(it.runs.map((TextRun r) => r.text).join(), text);
  });

  test('margin-left em follows resolved block font size; negative text-indent can cancel it', () async {
    final ChapterContent c = _parse(
      '<div class="outer"><p class="first">Hanging heading</p><p class="second">Indented body</p></div>',
      '.outer{font-size:1.2em}.first{font-size:1.2em;margin-left:2em;text-indent:-2em}'
          '.second{font-size:1.2em;margin-left:2em}',
    );
    final ChapterLayout l = await _layout(c);
    final TextItem first = _item(l, 'Hanging');
    final TextItem second = _item(l, 'Indented');
    const double em = 17.5 * 1.44;
    expect(first.x, closeTo(2 * em, .05), reason: 'margin-left:2em = 2×25.2pt');
    expect(
      first.paintFragments.first.dx,
      closeTo(-2 * em, .05),
      reason: 'negative text-indent cancels the margin at first-line origin',
    );
    expect(second.x, closeTo(2 * em, .05));
    expect(second.paintFragments.first.dx, closeTo(0, .001));
    expect(first.text, 'Hanging heading');
    expect(second.text, 'Indented body');
  });
}
