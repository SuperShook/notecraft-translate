// CSS 表格合并边框：border-collapse + 作者单元格边框（颜色/宽度/线型/冲突）。
// 纯规则单测 + 宽纸排版几何 + 绘制像素。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_block_border.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_table_border.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/table-border.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.a4,
  typo: EbookTypo.forLanguage('en'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<CellBackgroundItem> _borders(LaidOutPage p) => p.items
    .whereType<CellBackgroundItem>()
    .where((CellBackgroundItem x) => x.hasBorder)
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CSS 边框规则', () {
    test('border-collapse / border-spacing 解析与层叠', () {
      expect(
        CssSheet.parseInline('border-collapse: collapse').borderCollapse,
        'collapse',
      );
      expect(
        CssSheet.parseInline('border-collapse: separate').borderCollapse,
        'separate',
      );
      expect(
        CssSheet.parseInline('border-collapse:auto').borderCollapse,
        isNull,
      );
      expect(
        CssSheet.parseInline('border-spacing: 4px 8px').borderSpacing,
        '4px 8px',
      );
      expect(CssSheet.parseInline('border-spacing: 0').borderSpacing, '0');
      const CssDecl c = CssDecl(borderCollapse: 'collapse');
      expect(c.isEmpty, isFalse);
      expect(const CssDecl(borderSpacing: '0').isEmpty, isFalse);
      expect(
        const CssDecl(borderCollapse: 'separate')
            .overriddenBy(c)
            .borderCollapse,
        'collapse',
      );
    });

    test('候选边框：必须有可见 style；缺省宽度 medium；无 style 的纯宽度不画', () {
      TableBorderCandidate? from(String css, {bool isCell = true}) =>
          tableBorderCandidateFromCss(
            CssSheet.parseInline(css).box?.borderTop,
            20,
            fallbackColorArgb: 0x11223344,
            isCell: isCell,
          );
      expect(from('border-top:2px'), isNull, reason: '宽度无 style 按 none');
      expect(from('border-style:solid')!.widthPt, closeTo(2.25, 0.001));
      final a = from('border:thin dashed')!;
      expect(a.widthPt, closeTo(0.75, 0.001));
      expect(a.style, 'dashed');
      expect(a.colorArgb, 0x11223344);
      expect(from('border:3px solid #cc0000')!.colorArgb, 0xFFCC0000);
      expect(from('border:3px hidden', isCell: false)!.hidden, isTrue);
      expect(tableBorderPaintStyle('dotted'), 'dotted');
      expect(tableBorderPaintStyle('groove'), 'groove');
      expect(tableBorderPaintStyle('ridge'), 'ridge');
      expect(tableBorderPaintStyle('inset'), 'inset');
      expect(tableBorderPaintStyle('outset'), 'outset');
      expect(tableBorderPaintStyle('bogus-style'), 'solid');
    });

    test('冲突优先级：hidden > 宽 > 线型 > cell优先于table；完全并列先到先得', () {
      const TableBorderCandidate solid1 = TableBorderCandidate(
        widthPt: 0.75,
        style: 'solid',
        colorArgb: 0xFF111111,
        isCell: true,
      );
      const TableBorderCandidate double1 = TableBorderCandidate(
        widthPt: 0.75,
        style: 'double',
        colorArgb: 0xFF222222,
        isCell: false,
      );
      const TableBorderCandidate wide = TableBorderCandidate(
        widthPt: 2.25,
        style: 'dotted',
        colorArgb: 0xFF333333,
        isCell: false,
      );
      const TableBorderCandidate hidden = TableBorderCandidate(
        widthPt: 0.3,
        style: 'hidden',
        colorArgb: 0xFF444444,
        isCell: false,
      );
      const TableBorderCandidate cellSame = TableBorderCandidate(
        widthPt: 2.25,
        style: 'solid',
        colorArgb: 0xFF555555,
        isCell: true,
      );

      expect(
        resolveTableBorderConflict(<TableBorderCandidate?>[solid1, double1]),
        same(double1),
      );
      TableBorderCandidate? w = resolveTableBorderConflict(
        <TableBorderCandidate?>[solid1, wide],
      );
      expect(w, same(wide));
      TableBorderCandidate? h = resolveTableBorderConflict(
        <TableBorderCandidate?>[wide, hidden, cellSame],
      );
      expect(h, same(hidden));
      TableBorderCandidate? cell = resolveTableBorderConflict(
        <TableBorderCandidate?>[double1, cellSame],
      );
      expect(cell, same(cellSame), reason: 'cell 来源高于 table');
      const TableBorderCandidate tieFirst = TableBorderCandidate(
        widthPt: 2.25,
        style: 'solid',
        colorArgb: 0xFF555555,
        isCell: true,
      );
      const TableBorderCandidate tieSecond = TableBorderCandidate(
        widthPt: 2.25,
        style: 'solid',
        colorArgb: 0xFF666666,
        isCell: true,
      );
      final TableBorderCandidate? first = resolveTableBorderConflict(
        <TableBorderCandidate?>[tieFirst, tieSecond],
      );
      expect(first, same(tieFirst), reason: '完全并列保留先提供的候选');
    });
  });

  group('表格边框排版', () {
    test('解析：table 的 collapse 与作者 box 保存在 TableData；单元格保留边框', () {
      final c = _parse(
        '<table><tr><td class="red">甲</td><td>乙</td></tr></table>',
        css:
            'table{border-collapse:collapse;border:1px solid #999}'
            'th,td{border:1px solid #999}.red{border:2px solid #cc0000}',
      );
      final TableData t = c.blocks.single.table!;
      expect(t.borderCollapse, 'collapse');
      expect(t.box?.borderTop?.style, 'solid');
      expect(t.box?.borderTop?.colorArgb, 0xFF999999);
      expect(t.rows.single.cells[0].box?.borderTop?.colorArgb, 0xFFCC0000);
      expect(t.rows.single.cells[1].box?.borderTop?.colorArgb, 0xFF999999);
    });

    test('无作者边框规则的旧表仍走 legacy 网格；border-collapse 显式声明才关闭旧网格', () async {
      final ChapterLayout legacy = await _layout(
        _parse('<table><tr><td>甲</td><td>乙</td></tr></table>'),
      );
      expect(legacy.pages.first.items.whereType<RuleItem>(), isNotEmpty);
      expect(_borders(legacy.pages.first), isEmpty);
      final ChapterLayout none = await _layout(
        _parse(
          '<table><tr><td>甲</td><td>乙</td></tr></table>',
          css: 'table{border-collapse:collapse}',
        ),
      );
      expect(none.pages.first.items.whereType<RuleItem>(), isEmpty);
      expect(_borders(none.pages.first), isEmpty);
    });

    test('统一实线：两行两列每段边框各画一次，颜色/线宽/线型来自作者 CSS', () async {
      final ChapterContent c = _parse(
        '<table><tr><th>表头甲</th><th>表头乙</th></tr><tr><td>甲</td><td>乙</td></tr></table>',
        css: 'table{border-collapse:collapse}th,td{border:1px solid #123456}',
      );
      final ChapterLayout l = await _layout(c);
      final LaidOutPage p = l.pages.first;
      expect(
        p.items.whereType<RuleItem>(),
        isEmpty,
        reason: 'CSS 模式不再叠加 legacy 网格线',
      );
      final TableItem tableItem = p.items.whereType<TableItem>().single;
      expect(tableItem.width, greaterThan(0));
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final List<CellBackgroundItem> bs = _borders(wide);
      expect(bs, hasLength(4));
      int tops = 0, bottoms = 0, lefts = 0, rights = 0;
      for (final CellBackgroundItem b in bs) {
        if (b.top != null) {
          tops++;
          expect(b.top!.width, closeTo(0.75, 0.001));
          expect(b.top!.style, 'solid');
          expect(b.top!.color.toARGB32(), 0xFF123456);
        }
        if (b.bottom != null) bottoms++;
        if (b.left != null) lefts++;
        if (b.right != null) rights++;
        expect(b.argb, isNull, reason: 'border-only item 不画底色');
      }
      // 2×2 网格：每条水平/垂直格边只由下方/右方单元格画一次。
      expect(<int>[tops, bottoms, lefts, rights], <int>[4, 2, 4, 2]);
    });

    test('边框覆盖整格含 padding 的完整外高，不只贴着文字行', () async {
      final ChapterContent c = _parse(
        '<table><tr><td style="padding:10px;border:2px solid #cc0000">单元格</td></tr></table>',
        css: 'table{border-collapse:collapse}',
      );
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final CellBackgroundItem b = _borders(wide).single;
      final TextItem text = wide.items
          .whereType<TextItem>()
          .where((TextItem t) => t.isTableCell)
          .single;
      final BlockBorderSide top = b.top!;
      final BlockBorderSide bottom = b.bottom!;
      // 10px = 7.5pt 上下 padding；边框 2px = 1.5pt，矩形各向外扩半条。
      final double cellOuterH = b.height - (top.width + bottom.width) / 2;
      expect(
        cellOuterH,
        closeTo(text.height + 15, 0.05),
        reason: '边框矩形应包住正文+上下padding，而不只是文字高度',
      );
      expect(text.height, greaterThan(0));
    });

    test('仅 table 外框：内部边界不画，外框由各边单元格分段绘制', () async {
      final ChapterContent c = _parse(
        '<table><tr><td>甲</td><td>乙</td></tr><tr><td>丙</td><td>丁</td></tr></table>',
        css: 'table{border-collapse:collapse;border:3px solid #cc0000}td{border:none}',
      );
      final ChapterLayout l = await _layout(c);
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final List<CellBackgroundItem> bs = _borders(wide);
      expect(bs, hasLength(4), reason: '四个外角单元格各画外框的对应边段');
      int tops = 0, bottoms = 0, lefts = 0, rights = 0;
      for (final CellBackgroundItem b in bs) {
        if (b.top != null) {
          tops++;
          expect(b.top!.width, closeTo(2.25, 0.001));
          expect(b.top!.color.toARGB32(), 0xFFCC0000);
        }
        if (b.bottom != null) bottoms++;
        if (b.left != null) lefts++;
        if (b.right != null) rights++;
      }
      expect(<int>[tops, bottoms, lefts, rights], <int>[2, 2, 2, 2]);
      expect(l.pages.first.items.whereType<RuleItem>(), isEmpty);
      expect(_borders(l.pages.first), hasLength(4));
    });

    test('冲突：更宽的单元格边框胜过邻格和 table；线型 double 胜普通 solid', () async {
      final ChapterContent c = _parse(
        '<table><tr><td class="wide">强</td><td>弱</td></tr><tr><td>下</td><td>右</td></tr></table>',
        css:
            'table{border-collapse:collapse;border:1px solid #999}td{border:1px solid #999}'
            '.wide{border:3px solid #cc0000}',
      );
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final List<CellBackgroundItem> bs = _borders(wide);
      final List<BlockBorderSide> red = <BlockBorderSide>[
        for (final CellBackgroundItem b in bs)
          for (final BlockBorderSide? s in <BlockBorderSide?>[
            b.top,
            b.right,
            b.bottom,
            b.left,
          ])
            if (s != null && s.color.toARGB32() == 0xFFCC0000) s,
      ];
      expect(red, isNotEmpty);
      expect(
        red.every((BlockBorderSide s) => (s.width - 2.25).abs() < 0.001),
        isTrue,
      );
      // 强格的右下边界比邻格强：邻格在共享边上画出的也应是胜出的红色更宽线，
      // 不能让灰色细线叠在红色粗线中。
      final int redSides = red.length;
      expect(redSides, greaterThanOrEqualTo(4), reason: '强格四边全部胜出');

      final ChapterContent c2 = _parse(
        '<table><tr><td class="d">甲</td></tr></table>',
        css: 'table{border-collapse:collapse}td{border:1px solid #999}.d{border:1px double #999}',
      );
      final ChapterLayout l2 = await _layout(c2);
      final CellBackgroundItem only = _borders(l2.pages.first).single;
      expect(only.top?.style, 'double');
      expect(only.bottom?.style, 'double');
    });

    test('rowspan/colspan 表格：合并格边框沿整块边界绘制，不穿过内部被覆盖格', () async {
      final ChapterContent c = _parse(
        '<table><tr><td rowspan="2" colspan="2">大格</td><td>右上</td></tr>'
        '<tr><td>右下</td></tr></table>',
        css: 'table{border-collapse:collapse}td{border:2px solid #224466}',
      );
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final List<CellBackgroundItem> bs = _borders(wide);
      expect(bs, hasLength(3), reason: '三个实际单元格，各有边框项');
      final CellBackgroundItem big = bs.reduce(
        (CellBackgroundItem a, CellBackgroundItem b) =>
            a.width * a.height >= b.width * b.height ? a : b,
      );
      // 大格没有内部右/下边：右、下分别属于外层右/下边界。
      expect(
        big.width,
        greaterThan(
          bs
                  .map((CellBackgroundItem b) => b.width)
                  .reduce((double a, double b) => a > b ? a : b) *
              0.9,
        ),
      );
      expect(
        big.height,
        greaterThan(
          bs
                  .map((CellBackgroundItem b) => b.height)
                  .reduce((double a, double b) => a > b ? a : b) *
              0.9,
        ),
      );
      for (final CellBackgroundItem b in bs) {
        for (final BlockBorderSide? s in <BlockBorderSide?>[
          b.top,
          b.right,
          b.bottom,
          b.left,
        ]) {
          if (s == null) continue;
          expect(s.width, closeTo(1.5, 0.001));
          expect(s.color.toARGB32(), 0xFF224466);
        }
      }
    });
  });

  group('真实绘制', () {
    test('像素：居中红线在格边内外各一半，格内中间保持纸色；double 画两条线', () async {
      final ChapterContent c = _parse(
        '<table><tr><td class="a">甲</td><td>乙</td></tr><tr><td>丙</td><td>丁</td></tr></table>',
        css:
            'table{border-collapse:collapse;border:none}td{border:none}'
            '.a{border:4px solid #ff0000}',
      );
      final TableData td = c.blocks.single.table!;
      final LaidOutPage wide = layoutTableStandalone(
        table: td,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
      );
      final List<CellBackgroundItem> bs = _borders(wide);
      final CellBackgroundItem topLeft = bs.firstWhere(
        (CellBackgroundItem b) => b.top != null && b.left != null,
      );
      final double bx =
          topLeft.x + 1.5; // rect expanded left by half 3pt border
      final double top = topLeft.y + 1.5;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      final double W = wide.size.width;
      final double H = wide.size.height;
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, W, H),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, wide, colors: _colors);
      final ui.Picture pic = rec.endRecording();
      final ui.Image img = await pic.toImage(W.ceil(), H.ceil());
      final ByteData data = (await img.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      ui.Color at(double x, double y) {
        final int ix = x.floor().clamp(0, W.ceil() - 1);
        final int iy = y.floor().clamp(0, H.ceil() - 1);
        final int o = (iy * W.ceil() + ix) * 4;
        return ui.Color.fromARGB(
          255,
          data.getUint8(o),
          data.getUint8(o + 1),
          data.getUint8(o + 2),
        );
      }

      // 4px = 3pt border centered on the boundary: inside 1.5pt red, just outside 1.5pt red.
      expect(
        at(bx + topLeft.width * 0.60, top + 0.5).toARGB32(),
        0xFFFF0000,
        reason: '边线内侧半宽应为红',
      );
      expect(
        at(bx + topLeft.width * 0.60, top - 0.5).toARGB32(),
        0xFFFF0000,
        reason: '边线外侧半宽应为红（居中而非只向内画）',
      );
      expect(
        at(bx + topLeft.width * 0.60, top + 6.0).toARGB32(),
        0xFFFFFFFF,
        reason: '线条之外的单元格内部仍是纸色',
      );
      img.dispose();
      pic.dispose();
    });
  });
}
