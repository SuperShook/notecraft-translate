// Regression for The Red Dream page 35: after the wide-table pass is shrunk
// to body width (and possibly again to fit page height), cached TextItem
// pieces must be rebuilt with the scaled font and column width. Reusing the
// originals painted one long unbroken line past the paper's right edge while
// metadata/height claimed it was wrapped.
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

ChapterContent _parse() {
  final StringBuffer rows = StringBuffer();
  for (int i = 0; i < 32; i++) {
    rows.write(
      '<tr><td>Code$i</td><td>Comprehensive financial institution explanation number $i with several words</td></tr>',
    );
  }
  return parseChapterHtml(
    '<html><body><table><tbody>$rows</tbody></table></body></html>',
    basePath: 'OEBPS/text/shrink.xhtml',
    resolveHref: resolveHref,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shrunk table text painters use new width/font, wrap inside cells and match stored height', () async {
    final ChapterContent c = _parse();
    expect(c.blocks.single.kind, BlockKind.table);
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage(null)
          .copyWith(bodySize: 18, latinFontFamily: null),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    expect(l.pages, hasLength(1));
    final LaidOutPage p = l.pages.single;
    final TableItem table = p.items.whereType<TableItem>().single;
    expect(
      table.shrink,
      lessThan(0.99),
      reason: 'fixture must actually exercise body-table fitting',
    );
    final List<TextItem> cells = p.items
        .whereType<TextItem>()
        .where((TextItem t) => t.isTableCell)
        .toList();
    expect(cells, isNotEmpty);
    int wrappedCount = 0;
    for (final TextItem t in cells) {
      final List<TextPaintFragment> painted = t.paintFragments;
      expect(painted, hasLength(1));
      final TextPainter tp = painted.single.painter;
      final TextRun run = t.runs.single;
      expect(run.text.isNotEmpty, isTrue);
      expect(
        tp.width,
        lessThanOrEqualTo(t.availW + 0.05),
        reason:
            'painted paragraph width ${tp.width} must fit cell available width ${t.availW}',
      );
      expect(
        tp.height,
        closeTo(t.height, 0.05),
        reason:
            'stored item height must equal the rebuilt native paragraph height',
      );
      if (tp.computeLineMetrics().length > 1) wrappedCount++;
      expect(t.x, greaterThanOrEqualTo(table.x - 0.1));
      expect(t.x + t.availW, lessThanOrEqualTo(table.x + table.width + 0.1));
      expect(t.y + t.height, lessThanOrEqualTo(p.size.height + 0.1));
    }
    expect(
      wrappedCount,
      greaterThan(0),
      reason: 'long right-hand descriptions should wrap, not clip',
    );
    // Both columns include wrapped text: original unscaled fragment widths
    // would leave the right column unbroken and far wider than its cell.
    final Iterable<TextItem> right = cells.where(
      (TextItem t) => t.text.startsWith('Comprehensive'),
    );
    expect(right, isNotEmpty);
    final TextPainter rt = right.first.painter;
    final List<ui.LineMetrics> metrics = rt.computeLineMetrics();
    expect(metrics.length, greaterThan(1));
    for (final ui.LineMetrics m in metrics) {
      expect(m.width, lessThanOrEqualTo(right.first.availW + 0.5));
    }
  });
}
