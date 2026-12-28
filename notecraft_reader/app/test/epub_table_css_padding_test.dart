// CSS 表格单元格 padding：四边独立，支持简写/单位/显式 0；影响列自然宽、
// 正文内缩、行高，并继续与整表缩放、作者底色配合。无 CSS 时保留旧兜底 padding。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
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

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/table-pad.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _cellTexts(LaidOutPage page) => page.items
    .whereType<TextItem>()
    .where((TextItem t) => t.isTableCell)
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析', () {
    test('padding 简写按 1~4 值展开，四边进入 CssBox', () {
      CssBox b = CssSheet.parseInline('padding: 1px').box!;
      expect(
        <String?>[b.paddingTop, b.paddingRight, b.paddingBottom, b.paddingLeft],
        <String>['1px', '1px', '1px', '1px'],
      );
      b = CssSheet.parseInline('padding: 1px 2px').box!;
      expect(
        <String?>[b.paddingTop, b.paddingRight, b.paddingBottom, b.paddingLeft],
        <String>['1px', '2px', '1px', '2px'],
      );
      b = CssSheet.parseInline('padding: 1px 2px 3px').box!;
      expect(
        <String?>[b.paddingTop, b.paddingRight, b.paddingBottom, b.paddingLeft],
        <String>['1px', '2px', '3px', '2px'],
      );
      b = CssSheet.parseInline('padding: 1px 2px 3px 4px').box!;
      expect(
        <String?>[b.paddingTop, b.paddingRight, b.paddingBottom, b.paddingLeft],
        <String>['1px', '2px', '3px', '4px'],
      );
    });

    test('方向 longhand 单独覆盖/显式零；未写侧保留', () {
      final CssBox b = CssSheet.parseInline(
        'padding:1em 2em; padding-left:0; padding-top:6px',
      ).box!;
      expect(b.paddingTop, '6px');
      expect(b.paddingRight, '2em');
      expect(b.paddingBottom, '1em');
      expect(b.paddingLeft, '0');
      expect(CssSheet.parseInline('padding-left:0').box!.paddingLeft, '0');
      expect(CssSheet.parseInline('padding-left:0').box!.paddingTop, isNull);
    });
  });

  group('排版几何', () {
    test('th/td 解析出 TableCell.box，四边不同 padding 的真实文字 gap 比例正确', () async {
      final ChapterContent c = _parse(
        '<table><tr><td class="p" style="background:#eeeeee">A</td></tr></table>',
        css: '.p{padding:2px 4px 6px 8px}',
      );
      final TableCell tc = c.blocks.single.table!.rows.single.cells.single;
      expect(tc.box?.paddingTop, '2px');
      expect(tc.box?.paddingRight, '4px');
      expect(tc.box?.paddingBottom, '6px');
      expect(tc.box?.paddingLeft, '8px');
      final ChapterLayout l = await _layout(c);
      final LaidOutPage page = l.pages.first;
      final CellBackgroundItem bg = page.items
          .whereType<CellBackgroundItem>()
          .single;
      final TextItem text = _cellTexts(page).single;
      final double gapLeft = text.x - bg.x;
      final double gapRight = (bg.x + bg.width) - (text.x + text.availW);
      final double gapTop = text.y - bg.y;
      final double gapBottom = (bg.y + bg.height) - (text.y + text.height);
      // CSS px → pt 后 top:right:bottom:left = 1.5:3:4.5:6 = 1:2:3:4。
      expect(gapLeft, greaterThan(0.5));
      expect(gapTop / gapLeft, closeTo(0.25, 0.04), reason: '上 2px / 左 8px');
      expect(gapRight / gapLeft, closeTo(0.50, 0.04), reason: '右 4px / 左 8px');
      // 背景高度按宽纸行盒乘缩放比；文字在缩放后重测行高，字体取整会带来
      // 零点几 pt 的差，因此底部比例放宽容差，另由下方底边距增量测试精确验证。
      expect(gapBottom / gapLeft, closeTo(0.75, 0.20), reason: '下 6px / 左 8px');
      expect(gapBottom, greaterThan(gapRight), reason: '下 6px 应明显大于右 4px');
      expect(text.height, greaterThan(0));
    });

    test('只改 padding-bottom：底色向下多出的距离与增量成正比', () async {
      Future<({double gap, double scale})> run(String css) async {
        final ChapterLayout l = await _layout(
          _parse(
            '<table><tr><td style="background:#eeeeee;$css">A</td></tr></table>',
          ),
        );
        final LaidOutPage page = l.pages.first;
        final CellBackgroundItem bg = page.items
            .whereType<CellBackgroundItem>()
            .single;
        final TextItem text = _cellTexts(page).single;
        // 单列自然宽封顶 900×0.40=360pt，缩放后底色宽 / 360 = 实际缩放比。
        return (
          gap: (bg.y + bg.height) - (text.y + text.height),
          scale: bg.width / 360.0,
        );
      }

      final a = await run('padding-bottom:6px');
      final b = await run('padding-bottom:24px');
      // 增量 18 CSS px × 0.75 pt/px = 13.5pt，再乘整表缩放比。
      expect(
        (b.gap - a.gap) / a.scale,
        closeTo(13.5, 0.8),
        reason: '底内边距必须真实进入整行高度与背景底边',
      );
    });

    test('padding:0 是显式零：相对默认收紧行高、扩大实际文字宽', () async {
      final ChapterLayout def = await _layout(
        _parse('<table><tr><td>Zero</td></tr></table>'),
      );
      final ChapterLayout zero = await _layout(
        _parse('<table><tr><td style="padding:0">Zero</td></tr></table>'),
      );
      final LaidOutPage pd = def.pages.first;
      final LaidOutPage pz = zero.pages.first;
      final TextItem td = _cellTexts(pd).single;
      final TextItem tz = _cellTexts(pz).single;
      final TableItem tbD = pd.items.whereType<TableItem>().single;
      final TableItem tbZ = pz.items.whereType<TableItem>().single;
      expect(tz.y, lessThan(td.y));
      expect(tz.availW, greaterThan(td.availW + 0.5));
      expect(tbZ.height, lessThan(tbD.height));
      expect(tbZ.shrink, tbD.shrink, reason: '两表同宽字同，缩放策略一致');
    });

    test('每格按自身 padding 排：同表两格左内边距不同，文字内缩不同', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr>'
          '<td style="background:#ff0000">甲</td>'
          '<td style="background:#0000ff;padding-left:40px;padding-right:0;padding-top:0;padding-bottom:0">乙</td>'
          '</tr></table>',
        ),
      );
      final LaidOutPage page = l.pages.first;
      final List<CellBackgroundItem> bgs =
          page.items.whereType<CellBackgroundItem>().toList()..sort(
            (CellBackgroundItem a, CellBackgroundItem b) => a.x.compareTo(b.x),
          );
      final List<TextItem> ts = _cellTexts(page)
        ..sort((TextItem a, TextItem b) => a.x.compareTo(b.x));
      expect(bgs.length, 2);
      final double left1 = ts[0].x - bgs[0].x;
      final double left2 = ts[1].x - bgs[1].x;
      expect(left1, greaterThan(0.5));
      expect(left2, greaterThan(left1 * 2), reason: '蓝格 40px 左内距远大于默认兜底');
      expect(
        bgs[0].height,
        closeTo(bgs[1].height, 0.1),
        reason: '同一行各格背景仍取共同行高',
      );
      expect(ts[0].y - bgs[0].y, greaterThan(0.5));
      expect(ts[1].y - bgs[1].y, closeTo(0, 0.05), reason: '蓝格显式上下 padding:0');
    });

    test('独立 padding-left:0 只清左侧，其余三边继续用兜底', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr><td style="background:#eeeeee;padding-left:0">甲</td></tr></table>',
        ),
      );
      final LaidOutPage page = l.pages.first;
      final CellBackgroundItem bg = page.items
          .whereType<CellBackgroundItem>()
          .single;
      final TextItem t = _cellTexts(page).single;
      expect(t.x - bg.x, closeTo(0, 0.05));
      expect(t.y - bg.y, greaterThan(0.5));
      expect((bg.x + bg.width) - (t.x + t.availW), greaterThan(0.5));
      expect((bg.y + bg.height) - (t.y + t.height), greaterThan(0.5));
    });

    test('大左右 padding 真正缩窄换行区，长文字比 padding:0 折更多行', () async {
      const String text = '这是一段需要换行来验证水平内边距确实参与列宽分配与文本换行的足够长文字内容';
      final ChapterLayout zero = await _layout(
        _parse('<table><tr><td style="padding:0">$text</td></tr></table>'),
      );
      final ChapterLayout widePad = await _layout(
        _parse('<table><tr><td style="padding:0 80px">$text</td></tr></table>'),
      );
      final TextItem a = _cellTexts(zero.pages.first).single;
      final TextItem b = _cellTexts(widePad.pages.first).single;
      expect(a.text, text);
      expect(b.text, text);
      expect(b.availW, lessThan(a.availW - 20));
      expect(b.height, greaterThan(a.height + 1), reason: '可用宽度变窄后必须多折行');
      expect(
        widePad.pages.first.items.whereType<TableItem>().single.height,
        greaterThan(
          zero.pages.first.items.whereType<TableItem>().single.height,
        ),
      );
    });
  });
}
