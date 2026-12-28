// Conventional author raised-cap support: p::first-letter / .dropcap::first-letter.
// This is an inline enlarged first glyph, not a multi-line float drop cap.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show TextSelection;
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

Future<ChapterLayout> _layout(String css, String body) async {
  final ChapterContent content = parseChapterHtml(
    '<html><head><style>$css</style></head><body>$body</body></html>',
    basePath: 'OEBPS/c.xhtml',
    resolveHref: resolveHref,
  );
  return layoutChapter(
    content: content,
    paper: const PageSize(420, 630),
    typo: EbookTypo.forLanguage('en'),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
}

List<TextItem> _texts(ChapterLayout layout) => <TextItem>[
  for (final LaidOutPage p in layout.pages)
    ...p.items.whereType<TextItem>(),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('p::first-letter enlarges/colors only the first glyph; original text and offsets unchanged', () async {
    const String original = 'Once upon a time, a small press opened a very large book.';
    final ChapterLayout layout = await _layout(
      'p::first-letter { font-size: 3em; color: #ff0000; font-weight: bold; }',
      '<p>$original</p>',
    );
    final TextItem item = _texts(layout).firstWhere((TextItem it) => it.text.contains('Once upon'));
    expect(item.text, original, reason: 'logical plain text is preserved byte-for-byte');
    expect(item.runs.map((TextRun r) => r.text).join(), original,
        reason: 'split runs concatenate to the exact original text');
    expect(item.runs.first.text, 'O');
    expect(item.runs.first.fontSizeScale, closeTo(3.0, 0.0001));
    expect(item.runs.first.colorArgb, 0xFFFF0000);
    expect(item.runs.first.bold, isTrue);
    final Iterable<TextRun> rest = item.runs.skip(1);
    expect(rest.every((TextRun r) => r.fontSizeScale == null), isTrue,
        reason: 'first-letter style must not leak to the rest of the paragraph');
    expect(rest.every((TextRun r) => r.colorArgb == null), isTrue);
    expect(item.paintFragments.first.painter.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 1),
    ), isNotEmpty);
  });

  test('class/direct pseudo-element only applies to matching paragraphs; ::first-line stays unsupported', () async {
    final ChapterLayout layout = await _layout(
      '.dropcap::first-letter { font-size: 2.5em; } '
      'p::first-line { color: #00ff00; } '
      'p:first-child { font-size: 4em; }',
      '<p class="dropcap">Alpha beta gamma.</p>'
      '<p>Delta epsilon zeta.</p>',
    );
    final List<TextItem> items = _texts(layout);
    final TextItem drop = items.firstWhere((TextItem i) => i.text.startsWith('Alpha'));
    expect(drop.runs.first.text, 'A');
    expect(drop.runs.first.fontSizeScale, closeTo(2.5, 0.0001));
    expect(drop.runs.first.colorArgb, isNull,
        reason: 'p::first-line color must not be parsed as first-letter or normal style');
    final TextItem plain = items.firstWhere((TextItem i) => i.text.startsWith('Delta'));
    expect(plain.runs.every((TextRun r) => r.fontSizeScale == null), isTrue);
    expect(plain.runs.every((TextRun r) => r.colorArgb == null), isTrue);
    expect(plain.text, 'Delta epsilon zeta.');
  });

  test('legacy single-colon :first-letter and CJK initial are recognized', () async {
    final ChapterLayout layout = await _layout(
      'p:first-letter { font-size: 2em; color: #0000ff; }',
      '<p>春眠不觉晓，处处闻啼鸟。</p>',
    );
    final TextItem item = _texts(layout).firstWhere((TextItem i) => i.text.startsWith('春眠'));
    expect(item.runs.first.text, '春');
    expect(item.runs.first.fontSizeScale, closeTo(2.0, 0.0001));
    expect(item.runs.first.colorArgb, 0xFF0000FF);
    expect(item.runs.map((TextRun r) => r.text).join(), '春眠不觉晓，处处闻啼鸟。');
  });

  test('opening punctuation and combining marks stay with the enlarged first letter', () async {
    final ChapterLayout layout = await _layout(
      'p::first-letter { font-size: 3em; }',
      '<p>“Once upon a time,” she read.</p><p>(A) beginning.</p><p>e\u0301lan vital.</p>',
    );
    final List<TextItem> items = _texts(layout);
    final TextItem quoted = items.firstWhere((TextItem i) => i.text.startsWith('“Once'));
    expect(quoted.runs.first.text, '“O');
    expect(quoted.runs.first.fontSizeScale, closeTo(3.0, 0.0001));
    expect(quoted.runs.map((TextRun r) => r.text).join(), quoted.text);
    expect(items.firstWhere((TextItem i) => i.text.startsWith('(A)')).runs.first.text, '(A');

    final TextItem composed = items.firstWhere((TextItem i) => i.text.startsWith('e'));
    expect(composed.runs.first.text, 'e\u0301');
    expect(composed.runs.first.fontSizeScale, closeTo(3.0, 0.0001));
    expect(composed.runs.map((TextRun r) => r.text).join(), composed.text);
  });
}
