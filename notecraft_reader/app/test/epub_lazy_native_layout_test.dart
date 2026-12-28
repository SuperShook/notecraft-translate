// 排版期的锚点上报与链接矩形收集不应为纯文字段落急切建原生 TextPainter。
// 这两条只需已有逻辑片段/真正有链接的少量段落，不能把整本段落灌进 LRU。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/epub_links.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('锚点回调直接读逻辑片段：不急切创建原生段落，页码/item/字符偏移仍准确', () async {
    final Object owner = Object();
    final String filler = List<String>.filled(700, '正文').join();
    final ChapterContent content = parseChapterHtml(
      '<html><body><p>纯文字缓冲段一，没有链接也没有锚点。</p>'
      '<p>纯文字缓冲段二，也没有任何需要命中矩形的行内标记。</p>'
      '<p><i>甲</i><a id="inline-1"/>锚乙</p>'
      '<p><i>$filler</i><a id="late-page"/>$filler</p>'
      '<p><a id="link-target"/>末锚结尾</p></body></html>',
      basePath: 'OEBPS/text/anchors.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout layout;
    try {
      layout = await layoutChapter(
        content: content,
        paper: PageSize.a4,
        typo: EbookTypo.forLanguage('zh'),
        colors: _colors,
        imageLoader: (String p) async => null,
        poolOwner: owner,
      );
      final Map<String, ({int page, int itemIndex, int ch})> reports =
          layout.anchorRecords;
      expect(
        reports.keys.toSet(),
        containsAll(<String>{'inline-1', 'late-page', 'link-target'}),
      );
      expect(layout.pages.length, greaterThan(1));
      for (final String id in <String>[
        'inline-1',
        'late-page',
        'link-target',
      ]) {
        final ({int page, int itemIndex, int ch}) r = reports[id]!;
        final TextItem item =
            layout.pages[r.page].items[r.itemIndex] as TextItem;
        int expected = 0;
        bool found = false;
        for (final TextRun run in item.runs) {
          if (run.anchorId == id) {
            found = true;
            break;
          }
          expected += run.text.length;
        }
        expect(found, isTrue, reason: '$id 必须落在报告的 item 中');
        expect(r.ch, expected, reason: '$id 字符偏移必须与逻辑 run 完全一致');
      }
      final List<TextItem> allItems = <TextItem>[
        for (final LaidOutPage p in layout.pages)
          for (final PageItem it in p.items)
            if (it is TextItem) it,
      ];
      final int withAnchor = allItems
          .where(
            (TextItem it) => it.runs.any(
              (TextRun r) => r.anchorId != null && r.anchorId!.isNotEmpty,
            ),
          )
          .length;
      expect(withAnchor, greaterThan(0));
      expect(allItems.length, greaterThan(withAnchor + 1));
      expect(
        painterPoolCountOwnedBy(owner),
        0,
        reason: '锚点/标题的行顶测量使用临时原生 painter，用完释放，不把元数据读取留在段落池',
      );
      expect(allItems.length, greaterThan(withAnchor));
      // 正常显示路径仍按需重建，不受临时测量对象释放影响。
      final TextItem shown = allItems.lastWhere(
        (TextItem it) => it.runs.any((TextRun r) => r.imagePath == null),
      );
      expect(shown.painter.plainText.isNotEmpty, isTrue);
      expect(painterPoolCountOwnedBy(owner), 1);
    } finally {
      painterPoolPurge(owner);
    }
  });

  test('只有含链接文字的 TextItem 才进入段落池；链接矩形与跨页分段仍完整', () async {
    final Object owner = Object();
    final String filler = List<String>.filled(55, '正文').join();
    final ChapterContent content = parseChapterHtml(
      '<html><body><p>普通第一段，没有链接。</p>'
      '<p>普通第二段 <strong>同样没有链接。</strong></p>'
      '<p>$filler<a href="#note-a">链接甲</a>中间文字$filler</p>'
      '<p>尾段带<a href="https://example.com/x">外链乙</a>。</p></body></html>',
      basePath: 'OEBPS/text/links.xhtml',
      resolveHref: resolveHref,
    );
    try {
      final ChapterLayout layout = await layoutChapter(
        content: content,
        paper: PageSize.a4,
        typo: EbookTypo.forLanguage('zh'),
        colors: _colors,
        imageLoader: (String p) async => null,
        poolOwner: owner,
      );
      final List<TextItem> items = <TextItem>[
        for (final LaidOutPage p in layout.pages)
          for (final PageItem it in p.items)
            if (it is TextItem) it,
      ];
      final Iterable<TextItem> linked = items.where(
        (TextItem it) => it.runs.any(
          (TextRun r) =>
              r.href != null &&
              r.href!.isNotEmpty &&
              r.imagePath == null &&
              r.text.trim().isNotEmpty,
        ),
      );
      expect(linked.length, greaterThanOrEqualTo(2));
      expect(
        painterPoolCountOwnedBy(owner),
        0,
        reason:
            '含链接文字的 item 仍真实计算命中矩形，但使用临时 painter，量完 dispose，不占段落池；纯文字 item 更不建',
      );
      expect(items.length, greaterThan(linked.length + 1));
      final List<PageLinkRect> links = <PageLinkRect>[
        for (final LaidOutPage p in layout.pages) ...p.links,
      ];
      expect(links.map((PageLinkRect l) => l.href).toSet(), <String>{
        'OEBPS/text/links.xhtml#note-a',
        'https://example.com/x',
      });
      for (final PageLinkRect l in links) {
        expect(l.rect.width, greaterThan(0));
        expect(l.rect.height, greaterThan(0));
      }
    } finally {
      painterPoolPurge(owner);
    }
  });
}
