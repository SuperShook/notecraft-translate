// CSS 2.2 §13.3.3 分页控制：orphans（页底最少行）、widows（下一页页首最少行）、
// break-inside:avoid（能整块放下时不从中间切开）。两条文字排版路径都验：
// 无首行缩进（旧循环）与中文默认首行缩进（物理片段循环）。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

String _hardLines(int n) =>
    List<String>.generate(n, (i) => String.fromCharCode(0x4e00 + i)).join('<br/>');

Future<ChapterLayout> _lay({
  required bool indented,
  required String css,
  required int fillerLines,
  required int bodyLines,
  required double paperHeight,
}) async {
  final String filler =
      fillerLines == 0 ? '' : '<p id="f">${_hardLines(fillerLines)}</p>';
  final String html =
      '<html><head><style>$css</style></head><body>'
      '$filler<p id="b">${_hardLines(bodyLines)}</p></body></html>';
  final content = parseChapterHtml(
    html,
    basePath: 'OEBPS/fragment.xhtml',
    resolveHref: resolveHref,
  );
  final typo = EbookTypo(
    bodySize: 10,
    lineHeight: 1.2,
    paragraphGap: 0,
    indentFirstLine: indented,
    marginTop: 0,
    marginBottom: 0,
    marginLeft: 0,
    marginRight: 0,
  );
  return layoutChapter(
    content: content,
    paper: PageSize(140, paperHeight),
    typo: typo,
    colors: _colors,
    imageLoader: (String p) async => null,
  );
}

int _bodyLinesOnPage(ChapterLayout layout, int page, int bodyBlock) => pagedLines(
  layout.pages[page],
).where((b) => b.blockIndex == bodyBlock && b.end > b.start).length;

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final bool indented in <bool>[false, true]) {
    // Measure the real Flutter line-box height instead of assuming a font metric.
    final probe = await _lay(
      indented: indented,
      css: '',
      fillerLines: 0,
      bodyLines: 4,
      paperHeight: 500,
    );
    final TextItem probeItem = probe.pages.first.items.whereType<TextItem>().single;
    final double lineH = probeItem.height / 4;
    final String pathName = indented ? '中文缩进路径（物理片段）' : '无缩进路径（整段 TextPainter）';
    group(pathName, () {
      test('默认 widows=2：4 行段落当前页只容 3 行时留 2+2，不把 1 行甩到下一页', () async {
        final l = await _lay(
          indented: indented,
          css: '',
          fillerLines: 0,
          bodyLines: 4,
          paperHeight: 3 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 0), 2);
        expect(_bodyLinesOnPage(l, 1, 0), 2);
      });

      test('默认 orphans=2：当前页只剩 1 行余量、整段能进新页时整段移走', () async {
        final l = await _lay(
          indented: indented,
          css: '',
          fillerLines: 4,
          bodyLines: 4,
          paperHeight: 5 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 0), 4, reason: '第一页只有 filler');
        expect(_bodyLinesOnPage(l, 0, 1), 0);
        expect(_bodyLinesOnPage(l, 1, 1), 4, reason: '第二页整段 4 行');
      });

      test('超一页长段落按 orphans=2/widows=2 逐页切：9 行 → 4+3+2，不出现末页孤行', () async {
        final l = await _lay(
          indented: indented,
          css: '',
          fillerLines: 0,
          bodyLines: 9,
          paperHeight: 4 * lineH + 0.05,
        );
        expect(l.pages.length, 3);
        expect(_bodyLinesOnPage(l, 0, 0), 4);
        expect(_bodyLinesOnPage(l, 1, 0), 3);
        expect(_bodyLinesOnPage(l, 2, 0), 2);
      });

      test('作者显式 orphans:1;widows:1 允许 3+1 切分', () async {
        final l = await _lay(
          indented: indented,
          css: '#b{orphans:1;widows:1}',
          fillerLines: 0,
          bodyLines: 4,
          paperHeight: 3 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 0), 3);
        expect(_bodyLinesOnPage(l, 1, 0), 1);
      });

      test('break-inside:avoid：能整块放进新页就不在当前页只留 2 行切开', () async {
        final l = await _lay(
          indented: indented,
          css: '#b{break-inside:avoid}',
          fillerLines: 3,
          bodyLines: 4,
          paperHeight: 5 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 0), 3);
        expect(_bodyLinesOnPage(l, 0, 1), 0, reason: 'avoid 不允许在段内分页');
        expect(_bodyLinesOnPage(l, 1, 1), 4);
      });

      test('对照 break-inside:auto：同样版式正常切成 2+2', () async {
        final l = await _lay(
          indented: indented,
          css: '#b{break-inside:auto}',
          fillerLines: 3,
          bodyLines: 4,
          paperHeight: 5 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 1), 2);
        expect(_bodyLinesOnPage(l, 1, 1), 2);
      });

      test('break-inside:avoid 但段落比整页更高：约束不可满足，仍必须切且无死循环', () async {
        final l = await _lay(
          indented: indented,
          css: '#b{break-inside:avoid}',
          fillerLines: 0,
          bodyLines: 5,
          paperHeight: 3 * lineH + 0.05,
        );
        expect(l.pages.length, 2);
        expect(_bodyLinesOnPage(l, 0, 0), 3);
        expect(_bodyLinesOnPage(l, 1, 0), 2);
      });
    });
  }
}
