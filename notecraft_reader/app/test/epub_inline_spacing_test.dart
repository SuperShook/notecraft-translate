// CSS letter-spacing / word-spacing per inline run: real TextStyle overrides,
// inherited through nested spans, without inserting characters or changing offsets.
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
  basePath: 'OEBPS/text/spacing.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(String body, String css) => layoutChapter(
  content: _parse(body, css),
  paper: PageSize.a4,
  typo: EbookTypo.forLanguage('en'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _items(ChapterLayout l) => <TextItem>[
  for (final LaidOutPage p in l.pages)
    for (final PageItem it in p.items)
      if (it is TextItem) it,
];

TextSpan? _spanContaining(TextSpan root, String needle) {
  if ((root.text ?? '').contains(needle)) return root;
  for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) {
      final TextSpan? found = _spanContaining(child, needle);
      if (found != null) return found;
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '行内 span 的 letter-spacing / word-spacing 到达 TextRun 与原生 TextStyle',
    () async {
      const String original = 'Wide a b c';
      final ChapterLayout l = await _layout(
        '<p><span class="ls">Wide</span> <span class="ws">a b c</span></p>',
        '.ls{letter-spacing:0.25em}.ws{word-spacing:.5em}',
      );
      final TextItem it = _items(l).single;
      expect(it.text, original);
      expect(it.text.length, original.length);
      expect(it.runs.length, greaterThanOrEqualTo(3), reason: '不同字距的相邻片段不能被合并');
      final TextRun ls = it.runs.firstWhere((TextRun r) => r.text == 'Wide');
      final TextRun ws = it.runs.firstWhere((TextRun r) => r.text == 'a b c');
      expect(ls.letterSpacingSpec, '0.25em');
      expect(ls.wordSpacingSpec, isNull);
      expect(ws.wordSpacingSpec, '.5em');
      expect(ws.letterSpacingSpec, isNull);

      final TextSpan root = it.painter.text! as TextSpan;
      // en 基准字号 17.5pt；.25em=4.375pt，.5em=8.75pt。
      expect(
        _spanContaining(root, 'Wide')!.style!.letterSpacing,
        closeTo(4.375, 0.001),
      );
      expect(
        _spanContaining(root, 'a b c')!.style!.wordSpacing,
        closeTo(8.75, 0.001),
      );
    },
  );

  test('嵌套 span 继承字距并叠加词距；内层覆盖；负字距有效', () async {
    final ChapterLayout l = await _layout(
      '<p><span class="ls">A<span class="both">B C</span>D</span> <span class="neg">EF</span></p>',
      '.ls{letter-spacing:.2em}.both{word-spacing:.4em}.neg{letter-spacing:-1px}',
    );
    final TextItem it = _items(l).single;
    final TextRun both = it.runs.firstWhere((TextRun r) => r.text == 'B C');
    expect(both.letterSpacingSpec, '.2em');
    expect(both.wordSpacingSpec, '.4em');
    final TextRun neg = it.runs.firstWhere((TextRun r) => r.text == 'EF');
    expect(neg.letterSpacingSpec, '-1px');
    final TextSpan root = it.painter.text! as TextSpan;
    final TextStyle bothStyle = _spanContaining(root, 'B C')!.style!;
    expect(bothStyle.letterSpacing, closeTo(3.5, 0.001)); // .2 × 17.5pt
    expect(bothStyle.wordSpacing, closeTo(7.0, 0.001)); // .4 × 17.5pt
    expect(
      _spanContaining(root, 'EF')!.style!.letterSpacing,
      closeTo(-0.75, 0.001),
    );
  });

  test('字距实际参与断行：同一长文本加宽后行数增加，字符与逻辑文本保持不变', () async {
    const String text =
        'one two three four five six seven eight nine ten eleven twelve '
        'thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty';
    final ChapterLayout normalL = await _layout('<p>$text</p>', '');
    final ChapterLayout wideL = await _layout(
      '<p><span class="wide">$text</span></p>',
      '.wide{letter-spacing:.3em}',
    );
    final TextItem normal = _items(normalL).single;
    final TextItem wide = _items(wideL).single;
    expect(normal.text, text);
    expect(wide.text, text);
    final int nLines = normal.painter.computeLineMetrics().length;
    final int wLines = wide.painter.computeLineMetrics().length;
    expect(wLines, greaterThan(nLines), reason: '字距变宽应真实影响换行，不只是存入字段');
    // 字距是绘制度量，不向字符串插入空格。
    expect(wide.text.codeUnits.length, text.codeUnits.length);
  });

  test('子 span 的 letter-spacing:normal / word-spacing:0 可真正关掉上层字距', () async {
    final ChapterLayout l = await _layout(
      '<p class="outer">Outer <span class="reset">Inner words</span> end</p>',
      '.outer{letter-spacing:.2em;word-spacing:.4em}'
          '.reset{letter-spacing:normal;word-spacing:0}',
    );
    final TextItem it = _items(l).single;
    final TextItem untouched = _items(
      await _layout(
        '<p class="outer">Outer words end</p>',
        '.outer{letter-spacing:.2em;word-spacing:.4em}',
      ),
    ).single;
    expect(it.text, 'Outer Inner words end');
    final TextSpan root = it.painter.text! as TextSpan;
    final TextSpan reset = _spanContaining(root, 'Inner words')!;
    expect(reset.style!.letterSpacing, isNull, reason: 'normal 清掉继承字距');
    expect(reset.style!.wordSpacing, isNull, reason: '0 清掉继承词距');
    final TextSpan outer =
        (_spanContaining(root, 'Outer ') ?? _spanContaining(root, 'Outer'))!;
    expect(outer.style!.letterSpacing, closeTo(3.5, 0.001));
    // 父层其它仍带字距的片段和对照段一致，不被 reset 全局取消。
    final TextSpan control = _spanContaining(
      untouched.painter.text! as TextSpan,
      'Outer',
    )!;
    expect(outer.style!.letterSpacing, control.style!.letterSpacing);
    expect(outer.style!.wordSpacing, control.style!.wordSpacing);
    final List<String?> letterSpecs = it.runs
        .map((TextRun r) => r.letterSpacingSpec)
        .toList();
    final List<String?> wordSpecs = it.runs
        .map((TextRun r) => r.wordSpacingSpec)
        .toList();
    expect(letterSpecs, contains('normal'));
    expect(wordSpecs, contains('0'));
  });

  test('TextRun.copyWith / slice 保留字距规格', () {
    const TextRun r = TextRun(
      'abcd',
      letterSpacingSpec: '.2em',
      wordSpacingSpec: '4px',
    );
    final TextRun sliced = r.slice(1, 3);
    expect(sliced.text, 'bc');
    expect(sliced.letterSpacingSpec, '.2em');
    expect(sliced.wordSpacingSpec, '4px');
    final TextRun copied = r.copyWith(text: 'xyz');
    expect(copied.letterSpacingSpec, '.2em');
    expect(copied.wordSpacingSpec, '4px');
  });
}
