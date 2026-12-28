import 'dart:io';
// 表格任意列都能选中（用户 2026-11-08：「列表选中还是只能选择第一列」）。
//
// 真凶在 pagedHitTest：它遍历 items 时**第一个纵向命中的就直接 return**。
// 表格里同一 y 上并排着 8 个格子（各自是独立 TextItem），只判纵向的话第一个
// （最左列）永远先命中，右边那些格子永远轮不到。
//
// 修法：纵向命中后还要检查**横向是否落在该 item 的范围内**，不在就继续找。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart'
    show pagedLines, pagedNearTextLine;

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

Future<LaidOutPage> _tablePage(int cols, int rows) async {
  final StringBuffer buf = StringBuffer('<table border="1"><thead><tr>');
  for (var i = 0; i < cols; i++) {
    buf.write('<th>Head $i</th>');
  }
  buf.write('</tr></thead><tbody>');
  for (var r = 0; r < rows; r++) {
    buf.write('<tr>');
    for (var i = 0; i < cols; i++) {
      buf.write('<td>v$r-$i</td>');
    }
    buf.write('</tr>');
  }
  buf.write('</tbody></table>');
  final ChapterContent content = parseChapterHtml(
    '<html><body>' + buf.toString() + '</body></html>',
    basePath: 'OEBPS/x.xhtml',
    resolveHref: resolveHref,
    skipSelfClosingSanitize: true,
  );
  final ChapterLayout layout = await layoutChapter(
    content: content,
    paper: PageSize.ebook,
    typo: const EbookTypo(),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
  return layout.pages.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('表格每一列都能选中（不只第一列）', () async {
    final LaidOutPage page = await _tablePage(8, 6);
    final List<TextItem> cells = page.items
        .whereType<TextItem>()
        .where((TextItem t) => t.isTableCell)
        .toList();
    expect(cells, isNotEmpty);

    // 取第一行（y 相同的一组），逐格点中心。
    final double firstY =
        cells.map((TextItem c) => c.y).reduce((double a, double b) => a < b ? a : b);
    final List<TextItem> row = cells
        .where((TextItem c) => (c.y - firstY).abs() < 0.5)
        .toList()
      ..sort((TextItem a, TextItem b) => a.x.compareTo(b.x));
    expect(row.length, 8, reason: '这一行应有 8 格');

    for (final TextItem c in row) {
      final double px = page.contentOrigin.dx + c.x + c.availW / 2;
      final double py = page.contentOrigin.dy + c.y + c.height / 2;
      final PagedTextHit? hit = pagedHitTest(page, ui.Offset(px, py), 0);
      expect(hit, isNotNull, reason: '点「${c.text}」中心必须命中');
      expect(hit!.itemIndex, page.items.indexOf(c),
          reason: '点「${c.text}」应命中它自己，而不是最左列');
    }
  });

  test('点格子右侧空白仍算这一格（不是掉到下一列）', () async {
    final LaidOutPage page = await _tablePage(4, 3);
    final List<TextItem> cells = page.items
        .whereType<TextItem>()
        .where((TextItem t) => t.isTableCell)
        .toList();
    final double firstY =
        cells.map((TextItem c) => c.y).reduce((double a, double b) => a < b ? a : b);
    final List<TextItem> row = cells
        .where((TextItem c) => (c.y - firstY).abs() < 0.5)
        .toList()
      ..sort((TextItem a, TextItem b) => a.x.compareTo(b.x));
    final TextItem second = row[1];
    // 点第二格**右边缘内侧**（文字可能只占半格）
    final double px =
        page.contentOrigin.dx + second.x + second.availW - 1.0;
    final double py =
        page.contentOrigin.dy + second.y + second.height / 2;
    final PagedTextHit? hit = pagedHitTest(page, ui.Offset(px, py), 0);
    expect(hit, isNotNull);
    expect(hit!.itemIndex, page.items.indexOf(second),
        reason: '格内右侧空白仍属这一格');
  });

  test('pagedNearTextLine 也要两维：否则起点建不起来（只有第一列能选）', () async {
    // 用户 2026-11-08：「列表的文本选中依旧只能选中第一列」。
    // 真凶不是 pagedHitTest（那个上一轮修了），而是 _start 里的
    //   onText = _onText(origin) != null || _onText(local) != null
    // 而 _onText 用 pagedNearTextLine —— 它只按纵向挑最近行，表格同一 y 上
    // 8 个格子纵向距离全 0，第一个（最左列）胜出，横向又不含右边那些点，
    // 于是 return null ⟹ textish=false ⟹ hit=null ⟹ 起点建不起来。
    final LaidOutPage page = await _tablePage(8, 4);
    final List<TextItem> cells = page.items
        .whereType<TextItem>()
        .where((TextItem t) => t.isTableCell)
        .toList();
    final double firstY =
        cells.map((TextItem c) => c.y).reduce((double a, double b) => a < b ? a : b);
    final List<TextItem> row = cells
        .where((TextItem c) => (c.y - firstY).abs() < 0.5)
        .toList()
      ..sort((TextItem a, TextItem b) => a.x.compareTo(b.x));
    final List<PagedLineBox> lines = pagedLines(page);
    for (final TextItem c in row) {
      final double px = page.contentOrigin.dx + c.x + c.availW / 2;
      final double py = page.contentOrigin.dy + c.y + c.height / 2;
      final PagedLineBox? near =
          pagedNearTextLine(lines, ui.Offset(px, py));
      expect(near, isNotNull,
          reason: '点「${c.text}」必须能建起点（否则只有第一列能选）');
      expect(near!.itemIndex, page.items.indexOf(c),
          reason: '点「${c.text}」应返回它自己那一行');
    }
  });

  test('源码守卫：严格命中必须同时判横向', () {
    final String src =
        File('lib/reader/paged/paged_selection.dart').readAsStringSync();
    // 多片段后横向起点是片段自己的原点 originX = item.x + piece.dx；
    // 判据仍是「点相对该片段的 dxRaw，必须同时通过横向范围」。
    expect(src.contains('final double dxRaw = local.dx - originX;'), isTrue,
        reason: '只判纵向会让最左列永远先命中');
    expect(src.contains('item.availW + (item.isTableCell ? 1.0 : item.availW)'),
        isTrue,
        reason: '表格格子严格卡右界，普通段落留出行尾空白');
  });
}
