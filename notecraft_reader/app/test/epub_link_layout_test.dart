// EPUB 正文链接：href 从 HTML 一路到 TextRun，再变成排版时的命中矩形。
//
// 这条链子任何一环断了都不会崩 —— 只会「链接还是点不动」，所以每一环都要
// 单独钉住输入输出。fixture 自造，不依赖真书。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/epub_links.dart';

const String _chapter = 'OEBPS/text/ch3.xhtml';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

ChapterContent _parse(String body) => parseChapterHtml(
      '<html><body>@BODY@</body></html>'.replaceFirst('@BODY@', body),
      basePath: _chapter,
      resolveHref: resolveHref,
    );

Future<ChapterLayout> _layout(String body) => layoutChapter(
      content: _parse(body),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

List<String> _hrefs(ChapterContent c) => c.blocks
    .expand((Block b) => b.runs)
    .map((TextRun r) => r.href)
    .whereType<String>()
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseChapterHtml → TextRun.href', () {
    test('同章 frag / 跨章 / 外链三种 href 都原样带出来', () {
      final content = _parse(
        '<p>前<a href="#c03-note-0003">1</a>'
        '<a href="c06.xhtml">Chapters 6</a>'
        '<a href="https://example.com/x">站外</a></p>',
      );
      expect(_hrefs(content), <String>[
        '@CH#c03-note-0003'.replaceFirst('@CH', _chapter),
        'OEBPS/text/c06.xhtml',
        'https://example.com/x',
      ]);
    });

    test('纯 frag 不会被拼成「目录/#frag」这种废路径', () {
      final content = _parse('<p><a href="#c03-fig-0003">Figure 3.3</a></p>');
      expect(_hrefs(content), <String>['$_chapter#c03-fig-0003']);
    });

    test('相邻的两条链接不会因为样式相同被合并而丢掉 href', () {
      final content = _parse('<p><a href="#a">x</a><a href="#b">y</a></p>');
      final List<TextRun> runs = content.blocks.single.runs;
      expect(runs.length, 2);
      expect(runs[0].href, '$_chapter#a');
      expect(runs[1].href, '$_chapter#b');
      expect(runs[0].link, isTrue);
      expect(runs[0].underline, isTrue);
    });

    test('没有 href 的锚点不产生链接 run', () {
      final content = _parse('<p><a name="legacy">占位</a></p>');
      expect(_hrefs(content), isEmpty);
    });
  });

  group('排版 → LaidOutPage.links', () {
    test('fixture 里的 at href="#x" 最终变成页上的命中矩形', () async {
      final layout = await _layout(
        '<p>正文 <a href="#c03-note-0003">1</a> 与 '
        '<a href="#c03-fig-0003">Figure 3.3</a> 都在这一行。</p>',
      );
      final List<PageLinkRect> links = layout.pages.single.links;
      expect(links.length, 2, reason: '两条链接各一段 text box');
      expect(
        links.map((PageLinkRect l) => l.href).toSet(),
        <String>{'$_chapter#c03-note-0003', '$_chapter#c03-fig-0003'},
      );
      for (final PageLinkRect l in links) {
        expect(l.rect.width, greaterThan(0));
        expect(l.rect.height, greaterThan(0));
      }
      // 同一行上的两条链接不能互相盖住（否则点左边那条会命中右边那条）。
      expect(links[0].rect.intersect(links[1].rect).isEmpty, isTrue);
    });

    test('矩形口径是正文区：不越过纸张正文宽度', () async {
      final layout = await _layout(
        '<p><a href="#x">一段比较长的链接文字</a>后面还有正文。</p>',
      );
      final PageLinkRect link = layout.pages.single.links.single;
      expect(link.rect.left, greaterThanOrEqualTo(-0.01));
      expect(link.rect.right, lessThanOrEqualTo(PageSize.ebook.width + 0.01));
      expect(link.rect.top, greaterThanOrEqualTo(-0.01));
      expect(link.rect.bottom, lessThanOrEqualTo(PageSize.ebook.height + 0.01));
    });

    test('矩形落在段落的实际位置上（能被 linkAt 从纸面点上命中）', () async {
      final layout = await _layout('<p><a href="#x">点我</a></p>');
      final PageLinkRect link = layout.pages.single.links.single;
      final ui.Offset center = link.rect.center;
      expect(linkAt(layout.pages.single.links, center)?.href, link.href);
    });

    test('排到第二页的链接一样有矩形（矩形跟着所在的页走）', () async {
      final String filler = List<String>.filled(60, '<p>正文正文正文正文正文正文正文</p>').join();
      final layout = await _layout('$filler<p><a href="#late">迟到的链接</a></p>');
      expect(layout.pages.length, greaterThan(1));
      final int pageWithLink = layout.pages.indexWhere(
        (LaidOutPage p) => p.links.isNotEmpty,
      );
      expect(pageWithLink, greaterThan(0));
      expect(
        layout.pages[pageWithLink].links.single.href,
        '$_chapter#late',
      );
      // 别的页不许凭空多出链接矩形。
      for (int i = 0; i < layout.pages.length; i++) {
        if (i == pageWithLink) continue;
        expect(layout.pages[i].links, isEmpty, reason: '第 $i 页不该有链接');
      }
    });

    test('跨页切断的段落：两半各自带自己的链接矩形，且都在各自页上', () async {
      final String filler = List<String>.filled(60, '<p>正文正文正文正文正文正文正文</p>').join();
      final layout = await _layout(
        '$filler<p><a href="#split">这一条链接足够长</a>'
        '${List<String>.filled(400, '正文').join()}</p>',
      );
      int seen = 0;
      for (final LaidOutPage page in layout.pages) {
        for (final PageLinkRect l in page.links) {
          seen++;
          expect(l.href, '$_chapter#split');
          expect(l.rect.top, greaterThanOrEqualTo(-0.01));
          expect(l.rect.bottom, lessThanOrEqualTo(PageSize.ebook.height + 0.01));
        }
      }
      expect(seen, greaterThan(0));
    });

    test('只有图片的锚点不算链接矩形（行内图片没有字可选）', () async {
      final layout = await _layout(
        '<p><a href="#img"><img src="pic.png" alt="图"/></a></p>',
      );
      for (final LaidOutPage p in layout.pages) {
        expect(p.links, isEmpty);
      }
    });
  });

  group('锚点 → 章内页', () {
    test('行内 <a id> 也进 anchorPages（脚注条目、图注只挂行内 id）', () async {
      final String filler = List<String>.filled(1400, '正文').join();
      final ChapterLayout layout = await _layout(
        '<p>$filler</p>'
        '<ol><li class="noteEntry"><a id="note-9" href="#r-note-9">9</a> 注释正文</li></ol>'
        '<p id="para-x">图注段落</p>',
      );
      expect(layout.pages.length, greaterThan(1));
      final int? byInline = layout.anchorPages['note-9'];
      final int? byBlock = layout.anchorPages['para-x'];
      expect(byInline, isNotNull);
      expect(byInline, greaterThan(0));
      expect(layout.pages[byInline!].plainText.contains('注释正文'), isTrue);
      expect(byBlock, greaterThan(0));
      expect(layout.pages[byBlock!].plainText.contains('图注段落'), isTrue);
    });

    test('块跨页时锚点指块首所在页，不是续排的那一页', () async {
      // 跨页段落最容易指错：拿「排完之后」的页号回推会得到后一页，
      // 点脚注就落到注释正文的中段。段首标记只出现在首页，用它当判据。
      final String filler = List<String>.filled(1400, '正文').join();
      final String body = List<String>.filled(1200, '长文').join();
      final String tail = List<String>.filled(600, '续文').join();
      final ChapterLayout layout = await _layout(
        '<p>@F@</p>'
            '<p><a id="span-9">9</a>ZZTOP@B@ZZMID@T@</p>'
                .replaceFirst('@F@', filler)
                .replaceFirst('@B@', body)
                .replaceFirst('@T@', tail),
      );
      final int? page = layout.anchorPages['span-9'];
      expect(page, isNotNull);
      expect(layout.pages[page!].plainText.contains('ZZTOP'), isTrue);
      // 这一块确实跨了页 —— 否则这条测试证明不了「指块首」。
      expect(
        layout.pages.skip(page + 1).any((LaidOutPage p) => p.plainText.contains('ZZMID')),
        isTrue,
      );
    });
  });
}
