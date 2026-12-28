// CSS inline font-size on spans: em/% compound through nested spans, px/pt are
// absolute, and real native TextStyle metrics change without altering text.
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
  basePath: 'OEBPS/text/fontsize.xhtml',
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

TextSpan _rootOf(TextItem it) => it.painter.text! as TextSpan;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('行内 em/%/px/pt 字号到达真实 TextStyle；原文和字符数不变', () async {
    const String original = 'Big Pct Px Pt';
    final ChapterLayout l = await _layout(
      '<p><span class="big">Big</span> <span class="pct">Pct</span> '
          '<span class="px">Px</span> <span class="pt">Pt</span></p>',
      '.big{font-size:2em}.pct{font-size:75%}.px{font-size:24px}.pt{font-size:20pt}',
    );
    final TextItem it = _items(l).single;
    expect(it.text, original);
    expect(it.text.length, original.length);
    final TextRun big = it.runs.firstWhere((TextRun r) => r.text == 'Big');
    final TextRun px = it.runs.firstWhere((TextRun r) => r.text == 'Px');
    expect(big.fontSizeScale, 2.0);
    expect(big.fontSizeAbsolutePt, isNull);
    expect(px.fontSizeScale, isNull);
    expect(px.fontSizeAbsolutePt, closeTo(18, 0.001));
    final TextSpan root = _rootOf(it);
    expect(_spanContaining(root, 'Big')!.style!.fontSize, closeTo(35, 0.001));
    expect(
      _spanContaining(root, 'Pct')!.style!.fontSize,
      closeTo(13.125, 0.001),
    );
    expect(_spanContaining(root, 'Px')!.style!.fontSize, closeTo(18, 0.001));
    expect(_spanContaining(root, 'Pt')!.style!.fontSize, closeTo(20, 0.001));
  });

  test('嵌套 em/% 相对父 span 复合：2em→50%→2em 得 2×、1×、2×基准', () async {
    final ChapterLayout l = await _layout(
      '<p><span class="outer">A<span class="half">B<span class="twice">C</span>D</span>E</span>F</p>',
      '.outer{font-size:2em}.half{font-size:50%}.twice{font-size:2em}',
    );
    final TextItem it = _items(l).single;
    final TextSpan root = _rootOf(it);
    for (final MapEntry<String, double> e in <String, double>{
      'A': 35.0,
      'B': 17.5,
      'C': 35.0,
      'D': 17.5,
      'E': 35.0,
      'F': 17.5,
    }.entries) {
      expect(
        _spanContaining(root, e.key)!.style!.fontSize,
        closeTo(e.value, 0.001),
        reason: '${e.key} 的字号应按 CSS 嵌套相对大小计算',
      );
    }
    expect(it.text, 'ABCDEF');
  });

  test('绝对 px 父 span 下的 em 子 span 相对绝对父字号计算', () async {
    final ChapterLayout l = await _layout(
      '<p><span class="abs">A<span class="rel">B</span>C</span></p>',
      '.abs{font-size:24px}.rel{font-size:1.5em}',
    );
    final TextItem it = _items(l).single;
    final TextSpan root = _rootOf(it);
    expect(_spanContaining(root, 'A')!.style!.fontSize, closeTo(18, 0.001));
    expect(_spanContaining(root, 'B')!.style!.fontSize, closeTo(27, 0.001));
    expect(_spanContaining(root, 'C')!.style!.fontSize, closeTo(18, 0.001));
    expect(it.text, 'ABC');
  });

  test('字号实际参与行高/度量；不同字号不合并；copyWith/slice保留', () async {
    final TextItem normal = _items(await _layout('<p>Big world</p>', ''))
        .single;
    final TextItem mixed = _items(
      await _layout(
        '<p><span class="big">Big</span> world</p>',
        '.big{font-size:2em}',
      ),
    ).single;
    expect(mixed.text, normal.text);
    expect(normal.runs.length, 1);
    expect(mixed.runs.length, greaterThanOrEqualTo(2), reason: '字号不同不能被合并');
    expect(mixed.height, greaterThan(normal.height));
    final TextRun changed = mixed.runs.firstWhere(
      (TextRun r) => r.fontSizeScale != null,
    );
    final TextRun sliced = changed.slice(0, 2);
    expect(sliced.text, 'Bi');
    expect(sliced.fontSizeScale, 2.0);
    final TextRun copied = changed.copyWith(text: 'Other');
    expect(copied.fontSizeScale, 2.0);
  });
}
