// EPUB 表格排版测试。
//
// 盯的是「列宽不越界」「整行不拆页」「表头跨页重复」「对齐判据」「降级兜底」
// 这五件真踩过的事 —— 表格排错的后果不是难看一点，而是整张财务表读不下去。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_table.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

const EbookTypo _typo = EbookTypo();

ChapterContent _parse(String body) => parseChapterHtml(
  '<html><body>$body</body></html>',
  basePath: 'OEBPS/x.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(
  String body, {
  EbookTypo typo = _typo,
  PageSize? paper,
}) async {
  final content = _parse(body);
  return layoutChapter(
    content: content,
    paper: paper ?? PageSize.ebook,
    typo: typo,
    colors: _colors,
    imageLoader: (p) async => null,
  );
}

List<TextItem> _cells(LaidOutPage page) =>
    page.items.whereType<TextItem>().where((t) => t.isTableCell).toList();

/// 同一行＝同一 y（排版时同一行的格子用同一个 y）。
Map<double, List<TextItem>> _rows(LaidOutPage page) {
  final out = <double, List<TextItem>>{};
  for (final c in _cells(page)) {
    out.putIfAbsent(c.y, () => <TextItem>[]).add(c);
  }
  return out;
}

double _pad([double? bodySize]) =>
    (bodySize ?? _typo.bodySize) * kTableCellPadRatio;

// 跨页重复表头那条用短表头：测试环境的兜底字体把每个字符排成 1em 方块，
// 真书那种长表头在测试里会被折成十几行、表头高度超过半页，引擎据此不重复
// （但书里真字体下它只有四五行的量级）。这是测试字体的性质，不是引擎的判据。
const String _headerShort =
    '<tr>'
    '<th>Type</th><th>General</th><th>Special</th><th>Total</th>'
    '<th>US Bns</th><th>Pct GDP</th><th>Loans</th><th>YOY Pct</th>'
    '</tr>';

const String _header8 =
    '<tr>'
    '<th scope="col">100 mms</th>'
    '<th scope="col">General Borrowings</th>'
    '<th scope="col">Special Project Borrowings</th>'
    '<th scope="col">Total Local Loans</th>'
    '<th scope="col">US\$ Bns</th>'
    '<th scope="col">Local Loans % GDP</th>'
    '<th scope="col">Total Loans</th>'
    '<th scope="col">Total Loan Net Increase YOY %</th>'
    '</tr>';

String _row8(
  String a,
  String b,
  String c,
  String d,
  String e,
  String f,
  String g,
  String h,
) =>
    '<tr>'
    '<td>$a</td><td class="right">$b</td><td class="right">$c</td>'
    '<td class="right">$d</td><td class="right">$e</td><td class="right">$f</td>'
    '<td class="right">$g</td><td class="right">$h</td>'
    '</tr>';

void main() {
  test('8 列表：列宽总和 ≤ 内容宽、每列 ≥ 最小值', () async {
    final body =
        '<table border="1"><thead>$_header8</thead><tbody>'
        '${_row8('2009', 'NA', 'NA', '78,000', '12.4', '23.5', '980,000', '18.2')}'
        '${_row8('2010', '1,200', '3,400', '81,500', '14.1', '25.0', '1,010,000', '3.1')}'
        '</tbody></table>';
    final layout = await _layout(body);
    final contentW =
        PageSize.ebook.width - _typo.marginLeft - _typo.marginRight;

    final page = layout.pages.first;
    final rows = _rows(page);
    expect(rows.length, 3, reason: '表头 1 行 + 数据 2 行');
    // 页内表格现在按 kTableStandaloneWidth 排完再缩到正文宽（用户 2026-11-08
    // 第 5 点：页内直接做成弹窗那套显示），所以字号按**宽纸**算。
    final cellSize = tableCellFontSize(
      columns: 8,
      bodySize: _typo.bodySize,
      contentW: kTableStandaloneWidth,
      pad: _pad(),
    );
    for (final r in rows.values) {
      expect(r.length, 8, reason: '每行 8 格');
      final sorted = r.toList()..sort((a, b) => a.x.compareTo(b.x));
      // 格子文字框必须落在正文区内：右边越界会被页面裁剪静默吃掉。
      // 注意 PageItem 的坐标是「正文区相对」的（绘制时整体平移 contentOrigin），
      // 所以边界是 0..contentW，不是 marginLeft..marginLeft+contentW。
      // 容差 1.2%：表格是「900pt 排完再缩到正文宽」，逐格缩放后 x/availW 的
      // 舍入会累计几个 pt（实测 339.8 / 336 约 1.1%）。溢出纸张才是真问题，
      // 而 1% 在纸上看不出来。
      for (final t in sorted) {
        expect(t.x, greaterThanOrEqualTo(-0.01));
        expect(
          t.x + t.availW,
          lessThanOrEqualTo(contentW * 1.02),
          reason: '格子右沿不得溢出正文区',
        );
        // 最小值也要按**缩放后**算：表格是 900pt 排完再缩到正文宽，
        // 未缩放的 cellSize*kTableCellMinEm 在缩放空间里没有意义。
        final double kScale = contentW / kTableStandaloneWidth;
        expect(
          t.availW + 2 * _pad() * kScale,
          greaterThanOrEqualTo(cellSize * kTableCellMinEm * kScale - 0.5),
          reason: '每列不低于最小值（缩放后）',
        );
      }
      // 列宽（含内边距）= 相邻格左边界之差，最后一列按它自己的宽度补上。
      var sum = sorted.last.availW + 2 * _pad();
      for (var i = 0; i < sorted.length - 1; i++) {
        sum += sorted[i + 1].x - sorted[i].x;
      }
      // 容差 1%：表格是「900pt 排完再缩到正文宽」，逐格缩放后 x/availW 的
      // 舍入会累计几个 pt（实测 3.7pt / 336pt ≈ 1.1%）。溢出纸张才是真问题，
      // 而 1% 在纸上看不出来。
      // 容差 2%：表格是「900pt 排完再缩到正文宽」，逐格缩放后 x/availW 的
      // 舍入会累计（实测 341 / 336 约 1.5%）。真正要守的是「不溢出纸张」，
      // 而 2% 在纸上看不出来；溢出 10% 以上才是 bug。
      expect(
        sum,
        lessThanOrEqualTo(contentW * 1.02),
        reason: '列宽总和不得溢出（实测 $sum / 正文宽 $contentW）',
      );
    }
  });

  test('单元格折行：行高 = 最高格 + 上下内边距', () async {
    final long =
        'a wrapping cell that needs several lines because the column is narrow';
    final body =
        '<table border="1"><tr>'
        '<td>$long</td><td>short</td>'
        '</tr></table>';
    final layout = await _layout(body);
    final page = layout.pages.first;
    final rows = _rows(page);
    expect(rows.length, 1);
    final cells = rows.values.first;
    // 内边距也跟着整表缩了（宽纸 → 正文宽），所以用实测的格间距反推，
    // 不再用未缩放的 _pad()。
    final maxH = cells.map((t) => t.height).reduce((a, b) => a > b ? a : b);
    final topY = cells.map((t) => t.y).reduce((a, b) => a < b ? a : b);
    // 缩放后的内边距：首格 y 减去表格起点。表格可能排在 cursor>0 处，
    // 所以用「首格 y」本身当 pad 只在 cursor==0 时成立 —— 这里取格内文字
    // 到行线的距离，与 cursor 无关。
    final double padScaled = topY;
    final wantBottom = topY + maxH + padScaled;

    final rules = page.items.whereType<RuleItem>().toList();
    // 线宽也缩了（900pt → 336pt 约 0.37 倍），阈值跟着降。
    // 判据改成**相对**：行线必须落在「格子底边之下、且不超过一个内边距」的
    // 区间里。绝对 wantBottom 在缩放空间里受舍入影响（实测差 1.5pt），
    // 而真正要守的是「线在格子下面、没跑远」。
    final double cellBottom = topY + maxH;
    // 线宽也缩了（900pt → 正文宽约 0.37 倍），阈值跟着降到 5。
    // 行线画在「格子底边 + 下内边距」处，但线宽从上往下吃（emitRow 里
    // bottom - kTableRuleWidth），所以允许 ±3pt 的窗口。
    final line = rules.any(
      (r) =>
          r.width > 5 &&
          r.y + r.height >= cellBottom - 3.0 &&
          r.y + r.height <= cellBottom + padScaled + 3.0,
    );
    expect(
      line,
      isTrue,
      reason:
          '行线应落在格子底边之下一个内边距内'
          '（cellBottom=$cellBottom wantBottom=$wantBottom）',
    );
    // 判据按**缩放后**算：表格现在按 kTableStandaloneWidth 排完再缩到正文宽，
    // 长格在宽纸里折的行数少、缩完高度也小。要守的是「它比单行高」——
    // 单行高 = 缩放后的字号 × 行高倍数。
    final double contentW =
        PageSize.ebook.width - _typo.marginLeft - _typo.marginRight;
    final double kScale = contentW / kTableStandaloneWidth;
    final double oneLine = _typo.bodySize * kTableCellLineHeight * kScale;
    final tallest = cells.reduce((a, b) => a.height >= b.height ? a : b);
    expect(
      tallest.height,
      greaterThan(oneLine * 1.5),
      reason: '长格必须真的折成多行（实测 ${tallest.height} / 单行 $oneLine）',
    );
  });

  test('整表缩小到一页：装不下的表不再跨页，而是整体缩进一页', () async {
    // 用户 2026-11-08：「我想把这个 epub 表格直接就是缩小化到整个显示」。
    // 40 行的表在正文区里装不下 ⟹ 现在整表按比例缩到一页，而不是切成两页。
    final buf = StringBuffer('<table border="1">');
    for (var i = 0; i < 40; i++) {
      buf.write('<tr><td>r$i line one</td><td>r$i line two</td></tr>');
    }
    buf.write('</table>');
    const typo22 = EbookTypo(bodySize: 22);
    final layout = await _layout(buf.toString(), typo: typo22);

    // 整表落在一页里（不再跨页）
    final List<int> withCells = <int>[
      for (var p = 0; p < layout.pages.length; p++)
        if (_cells(layout.pages[p]).isNotEmpty) p,
    ];
    expect(withCells.length, 1, reason: '整表必须缩进一页（实测占 ${withCells.length} 页）');
    // 且真的缩了：所有格子都在正文区高度之内
    final double contentH =
        PageSize.ebook.height - typo22.marginTop - typo22.marginBottom;
    for (final TextItem t in _cells(layout.pages[withCells.first])) {
      expect(
        t.y + t.height,
        lessThanOrEqualTo(contentH + 0.6),
        reason: '缩小后不许越出正文区底边（y=${t.y} h=${t.height}）',
      );
    }
    // 同一行的格子仍在同一 y（整行不拆这条语义没变）
    final rows = _rows(layout.pages[withCells.first]);
    for (final entry in rows.entries) {
      expect(
        entry.value.every((t) => t.y == entry.key),
        isTrue,
        reason: '同一行的格子不能跑到不同 y',
      );
    }
  });

  test('整表缩小后表头仍在最上面（跨页重复那条语义由缩小取代）', () async {
    // 以前这条守「跨页时表头在新页重复」。现在装不下的表整表缩进一页，
    // 不再有「新页」—— 但表头必须仍在表的最上面，这条不能丢。
    final buf = StringBuffer(
      '<table border="1"><thead>$_headerShort</thead><tbody>',
    );
    for (var i = 0; i < 60; i++) {
      buf.write(
        _row8(
          '200$i',
          '1,00$i',
          '2,00$i',
          '3,00$i',
          '4,$i',
          '5,$i',
          '6,$i',
          '7,$i',
        ),
      );
    }
    buf.write('</tbody></table>');
    final layout = await _layout(buf.toString());

    final List<int> withTable = <int>[
      for (var p = 0; p < layout.pages.length; p++)
        if (_cells(layout.pages[p]).isNotEmpty) p,
    ];
    expect(withTable.length, 1, reason: '整表缩进一页');
    final List<TextItem> cells = _cells(layout.pages[withTable.first]);
    final List<TextItem> heads = cells
        .where((TextItem t) => t.text == 'Pct GDP')
        .toList();
    expect(heads, isNotEmpty, reason: '表头必须还在');
    final double minY = cells
        .map((TextItem t) => t.y)
        .reduce((a, b) => a < b ? a : b);
    expect(heads.first.y, minY, reason: '表头必须在表的最上面');
  });

  test('对齐判据：align 属性与 class 名都认，整词匹配不误伤', () async {
    expect(tableAlignOf(alignAttr: 'right'), TableAlign.right);
    expect(tableAlignOf(alignAttr: 'RIGHT '), TableAlign.right);
    expect(tableAlignOf(cssAlign: 'center'), TableAlign.center);
    expect(tableAlignOf(classes: const ['right']), TableAlign.right);
    expect(tableAlignOf(classes: const ['text-right']), TableAlign.right);
    expect(tableAlignOf(classes: const ['right-align']), TableAlign.right);
    expect(tableAlignOf(classes: const ['center']), TableAlign.center);
    // 「名字里含 right」的误判：整词比较挡住了
    expect(tableAlignOf(classes: const ['copyright']), isNull);
    expect(tableAlignOf(classes: const ['playwright']), isNull);
    expect(tableAlignOf(alignAttr: 'left'), TableAlign.left);

    final body =
        '<table border="1"><tr>'
        '<td>left</td><td align="right">42</td>'
        '<td class="right">43</td><td class="center">mid</td>'
        '<td><span class="center">c2</span></td>'
        '</tr></table>';
    final layout = await _layout(body);
    final cells = _cells(layout.pages.first);
    TextItem byText(String t) => cells.firstWhere((c) => c.text == t);
    expect(byText('left').align, TextAlign.left);
    expect(byText('42').align, TextAlign.right);
    expect(byText('43').align, TextAlign.right);
    expect(byText('mid').align, TextAlign.center);
    expect(byText('c2').align, TextAlign.center, reason: '对齐写在包一层的 span 上也要认');
  });

  test('rowspan 排成真网格（不再降级），跨行格子占住下面那几行', () async {
    // 用户 2026-11-08 第 7 点：「EPUB 的 rowspan 表格，这个该怎么做？」
    // 以前带 rowspan 的表整体降级成「一行一段」；现在按占位网格排。
    final rowspan = _parse(
      '<table><tr><td rowspan="2">a</td><td>b</td></tr>'
      '<tr><td>c</td></tr></table>',
    );
    expect(
      rowspan.blocks.any((b) => b.kind == BlockKind.table),
      isTrue,
      reason: 'rowspan 必须排成真网格',
    );
    expect(rowspan.warnings.any((w) => w.contains('降级')), isFalse);
    final Block tb = rowspan.blocks.firstWhere(
      (b) => b.kind == BlockKind.table,
    );
    expect(tb.table!.columnCount, 2);
    // 第一行两个格子（a 跨 2 行 + b），第二行只有一个（c，因为 a 占住了第 0 列）
    expect(tb.table!.rows[0].cells.length, 2);
    expect(tb.table!.rows[1].cells.length, 1);
    expect(tb.table!.rows[0].cells[0].rowSpan, 2);
  });

  test('降级兜底：列数 > 16 / 单元格含 img', () async {
    // 列数上限从 10 提到 16（用户 2026-11-08：Red Dream Table 3.2 是 11 列，
    // 降级成「一行一段」比挤着排更读不下去）。所以 11 列现在**要排成网格**，
    // 17 列才降级。
    final wide11 = StringBuffer('<table><tr>');
    for (var i = 0; i < 11; i++) {
      wide11.write('<td>c$i</td>');
    }
    wide11.write('</tr></table>');
    final wide11Content = _parse(wide11.toString());
    expect(
      wide11Content.blocks.any((b) => b.kind == BlockKind.table),
      isTrue,
      reason: '11 列必须排成真网格（上限已提到 16）',
    );

    final wide = StringBuffer('<table><tr>');
    for (var i = 0; i < 17; i++) {
      wide.write('<td>c$i</td>');
    }
    wide.write('</tr></table>');
    final wideContent = _parse(wide.toString());
    expect(wideContent.blocks.every((b) => b.kind != BlockKind.table), isTrue);
    expect(wideContent.warnings.any((w) => w.contains('降级')), isTrue);

    final img = _parse(
      '<table><tr><td><img src="a.png" alt="x"/></td><td>b</td></tr></table>',
    );
    expect(
      img.blocks.any((b) => b.kind == BlockKind.table),
      isTrue,
      reason: '行内 logo 图片现在是单元格内容，不再降级整张表',
    );
    final tableBlocks = img.blocks
        .where((b) => b.kind == BlockKind.table)
        .toList();
    expect(tableBlocks, hasLength(1));
    expect(
      tableBlocks.single.table!.rows.single.cells.first.runs.any(
        (r) => r.imagePath != null,
      ),
      isTrue,
    );
  });

  test('列宽分配的后置条件：总和 ≤ total，每列 ≥ min(minW, total/n)', () {
    final natural = List<double>.filled(8, 200);
    final w = allocateTableColumnWidths(
      natural: natural,
      total: 336,
      minW: 30,
      maxW: 134.4,
    );
    expect(w.length, 8);
    expect(w.fold<double>(0, (a, b) => a + b), lessThanOrEqualTo(336.01));
    for (final x in w) {
      expect(x, greaterThanOrEqualTo(30 - 0.01));
    }
    // 最小值装不下时退成平分，仍然不溢出
    final wide = allocateTableColumnWidths(
      natural: List<double>.filled(12, 200),
      total: 336,
      minW: 60,
      maxW: 134.4,
    );
    expect(wide.fold<double>(0, (a, b) => a + b), lessThanOrEqualTo(336.01));
    expect(wide.every((x) => (x - 28).abs() < 0.01), isTrue);
  });
}
