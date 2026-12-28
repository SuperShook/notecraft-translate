// 兼容性闸门：纸型固定为 A4；作者 CSS 只排纸面内容，不改纸型、不绕过强制分页、
// 不拆散图片+图注、不拆表格整行/整表。每次新增视觉 CSS 都跑本套件防旧功能回归。
import 'dart:ui' as ui;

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

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/safety.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(
  ChapterContent c, {
  EbookTypo? typo,
  Future<(double, double)?> Function(String)? sizeLoader,
  bool yieldToUi = false,
}) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: typo ?? EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
  sizeLoader: sizeLoader,
  yieldToUi: yieldToUi,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();


  test('冷开分段让出界面线程不改变分页和锚点', () async {
    final String body = List<String>.generate(
      300,
      (int i) => '<p id="p$i">第 $i 段。${List.filled(12, '阅读器分页。').join()}</p>',
    ).join();
    final ChapterLayout before = await _layout(_parse(body));
    final ChapterContent toSlice = _parse(body);
    bool uiEventRan = false;
    final Future<void> event = Future<void>.delayed(Duration.zero, () {
      uiEventRan = true;
    });
    final ChapterLayout sliced = await _layout(toSlice, yieldToUi: true);
    expect(uiEventRan, isTrue, reason: '长章节排完以前应已有机会处理界面事件');
    await event;
    expect(
      sliced.pages.map((p) => p.plainText),
      before.pages.map((p) => p.plainText),
    );
    expect(sliced.anchorPages, before.anchorPages);
  });

  test('纸型契约：EPUB 纸张仍是 A4，复杂 CSS 不会把任何一页换成别的尺寸', () async {
    expect(PageSize.ebook.width, PageSize.a4.width);
    expect(PageSize.ebook.height, PageSize.a4.height);
    expect(PageSize.a4.width, closeTo(595.28, 0.001));
    expect(PageSize.a4.height, closeTo(841.89, 0.001));

    final ChapterLayout l = await _layout(
      _parse(
        '<p class="big">大字<b>粗体</b></p>'
        '<p class="brk">强制下一页</p>'
        '<table><tr><th style="background:#eee;padding:4px 8px">表头</th></tr>'
        '<tr><td style="background:#def">数据</td></tr></table>',
        css:
            '.big{font-size:2em;text-indent:2em;background:#fff0cc;border:2px solid #a00;padding:8px}'
            '.brk{break-before:always;text-transform:uppercase;letter-spacing:0.1em}',
      ),
    );
    expect(l.pages.length, greaterThanOrEqualTo(2));
    for (final LaidOutPage p in l.pages) {
      expect(p.size.width, PageSize.a4.width);
      expect(p.size.height, PageSize.a4.height);
    }
  });

  test('强制分页仍优先执行：复杂样式只改变本页排版，不吞掉 break-before，也不多出空白页', () async {
    final ChapterContent c = _parse(
      '<p class="lead">第一块</p><p class="brk">next page</p>',
      css:
          '.lead{text-indent:2em;background:#eef;border:2px solid #447;padding:6px}'
          '.brk{break-before:always;text-transform:uppercase;letter-spacing:0.2em;'
          'background:#fee;padding:6px;border:1px solid #a44}',
    );
    final ChapterLayout on = await _layout(c);
    expect(on.pages.length, 2);
    expect(on.pages[0].plainText, contains('第一块'));
    expect(on.pages[0].plainText, isNot(contains('NEXT PAGE')));
    expect(on.pages[1].plainText, contains('NEXT PAGE'));
    expect(
      on.pages.every((LaidOutPage p) => p.items.isNotEmpty),
      isTrue,
      reason: '任何一页都不能因样式变成空白页',
    );

    final ChapterLayout off = await _layout(
      c,
      typo: EbookTypo.forLanguage('zh').copyWith(honorPageBreak: false),
    );
    expect(off.pages.length, 1, reason: '关闭强制分页后应回到普通流式排版');
    expect(off.pages.single.plainText, contains('NEXT PAGE'));
  });

  test('图片与图注保护仍生效：不同前文位置下，图注始终与图片落在同一页', () async {
    const String filler = '这是一段用于把图片推近页尾的填充文字，它应当在样式变化后正常换行，但不能把图片和图注拆到两页。';
    const String caption = '图注保护区测试标记';
    bool sawImage = false;
    bool sawLaterPage = false;
    for (int n = 0; n < 26; n++) {
      final StringBuffer body = StringBuffer();
      for (int i = 0; i < n; i++) {
        body.write('<p>$filler 第$i段</p>');
      }
      body.write(
        '<figure class="plate"><img src="OEBPS/plate.jpg" width="240"/>'
        '<figcaption style="background:#eef;border:1px solid #779;padding:4px 6px">$caption</figcaption>'
        '</figure><p>图后正文继续。<b>粗体与底色</b></p>',
      );
      final ChapterLayout l = await _layout(
        _parse(
          body.toString(),
          css: 'p{line-height:1.7}.plate img{max-width:80%}',
        ),
        typo: EbookTypo.forLanguage('zh').copyWith(imageShrinkToFit: true),
        sizeLoader: (String p) async => (360.0, 480.0),
      );
      int? imagePage;
      int? captionPage;
      for (int pi = 0; pi < l.pages.length; pi++) {
        for (final PageItem it in l.pages[pi].items) {
          if (it is ImageItem) {
            imagePage = pi;
            sawImage = true;
          }
          if (it is TextItem && it.text.contains(caption)) captionPage = pi;
        }
      }
      if (imagePage != null) {
        expect(
          captionPage,
          imagePage,
          reason: '前文 $n 段时图片与图注被拆散：image=p$imagePage caption=p$captionPage',
        );
        if (imagePage > 0) sawLaterPage = true;
      }
    }
    expect(sawImage, isTrue, reason: '夹具必须真的排出图片');
    expect(sawLaterPage, isTrue, reason: '至少一次图片被前文推到后面的页，才测到了预留保护');
  });

  test('表格保护仍生效：CSS 边框/底色/padding 后仍为同一张表、整行不拆、TableItem 命中区保留', () async {
    final StringBuffer body = StringBuffer('<table class="grid"><thead><tr>');
    for (int c = 0; c < 4; c++) {
      body.write('<th style="background:#e8e8e8">列$c</th>');
    }
    body.write('</tr></thead><tbody>');
    for (int r = 0; r < 28; r++) {
      body.write('<tr>');
      for (int c = 0; c < 4; c++) {
        body.write(
          '<td${c == 0 ? ' style="background:#f5faff"' : ''}>数据$r-$c</td>',
        );
      }
      body.write('</tr>');
    }
    body.write('</tbody></table>');
    final ChapterLayout l = await _layout(
      _parse(
        '<p>表前正文</p>$body<p>表后正文</p>',
        css:
            'table.grid{border-collapse:collapse}'
            '.grid th,.grid td{border:1px solid #666;padding:.35em .7em;text-align:left}',
      ),
    );
    final List<int> tablePages = <int>[];
    for (int i = 0; i < l.pages.length; i++) {
      final LaidOutPage p = l.pages[i];
      expect(p.size, PageSize.a4);
      if (p.items.any((PageItem it) => it is TableItem) ||
          p.items.whereType<TextItem>().any((TextItem t) => t.isTableCell)) {
        tablePages.add(i);
      }
    }
    expect(tablePages, hasLength(1), reason: '当前表格策略整表排在同一个 A4 页内');
    final LaidOutPage tp = l.pages[tablePages.single];
    final List<TableItem> hits = tp.items.whereType<TableItem>().toList();
    expect(hits, hasLength(1), reason: 'TableItem 双击/命中记录必须保留');
    expect(hits.single.table.rows.length, 29);
    final List<TextItem> cells = tp.items
        .whereType<TextItem>()
        .where((TextItem t) => t.isTableCell)
        .toList();
    expect(cells, hasLength(29 * 4));
    // 同一行四格都落在同一页且同一 y（行高一致、整行不拆）。
    for (int r = 0; r <= 28; r++) {
      final List<TextItem> row = cells
          .where((TextItem t) => t.cellRow == r)
          .toList();
      expect(row, hasLength(4), reason: '第$r行四格必须在同一页找到');
      final double y = row.first.y;
      expect(
        row.every((TextItem t) => (t.y - y).abs() < 0.001),
        isTrue,
        reason: '第$r行被拆散或对齐丢失',
      );
    }
    // 所有作者底色仍是独立矩形项，不挤掉表格/文字；作者边框成为同一
    // 装饰项的边框侧，不改变文字、表格或命中区域。
    final List<CellBackgroundItem> decos = tp.items
        .whereType<CellBackgroundItem>()
        .toList();
    expect(
      decos.where((CellBackgroundItem x) => x.argb != null),
      hasLength(4 + 28),
    );
    expect(
      decos.where((CellBackgroundItem x) => x.hasBorder),
      hasLength(29 * 4),
    );
  });
}
