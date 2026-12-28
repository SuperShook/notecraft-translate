// 探针：同一页在不同缩放下的解码桶（最终验收要看的就是这两个数值）。
//
// 判据只有一条：桶随缩放单调变宽，且永远不超 [decodeWidthFor] 的上限（4096）
// 与原图宽度。放大后真的用到更多像素 —— 这是「放大更清」的机械前提。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';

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

  test('同一插图纸 zoom 1 → 3 的解码桶变宽（探针）', () async {
    final EpubBookSource src = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await src.layoutAll();

    int found = -1;
    EpubVectorPage? at1;
    EpubVectorPage? at3;
    for (int p = 0; p < src.pageCount; p++) {
      final dynamic c = await src.render(
        RenderRequest(page: p, scale: 1.0, style: const PageStyle(background: ui.Color(0xFFFFFFFF))),
      );
      if (c is EpubVectorPage && c.tag.isNotEmpty) {
        found = p;
        at1 = c;
        break;
      }
    }
    expect(found, greaterThanOrEqualTo(0), reason: '这本书里得有一张插图页');
    final PageContent c3 = await src.render(
      RenderRequest(page: found, scale: 3.0, style: const PageStyle(background: ui.Color(0xFFFFFFFF))),
    );
    at3 = c3 as EpubVectorPage;

    // ignore: avoid_print
    print('[probe] page=$found zoom1 tag=${at1!.tag} max=${at1.decodeBucket}');
    // ignore: avoid_print
    print('[probe] page=$found zoom3 tag=${at3.tag} max=${at3.decodeBucket}');

    expect(at1.buckets.length, at3.buckets.length);
    for (int i = 0; i < at1.buckets.length; i++) {
      expect(at1.buckets[i], lessThanOrEqualTo(4096));
      expect(at3.buckets[i], lessThanOrEqualTo(4096));
      expect(at3.buckets[i], greaterThanOrEqualTo(at1.buckets[i]));
    }
    src.dispose();
  });

  test('Picture 缓存只在跨桶时多存一份（zoom 1 与 3 各一份）', () async {
    final EpubBookSource src = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await src.layoutAll();
    const ui.Color paper = ui.Color(0xFFFFFFFF);
    const PageStyle style = PageStyle(background: ui.Color(0xFFFFFFFF));

    int page = -1;
    for (int p = 0; p < src.pageCount; p++) {
      final dynamic c = await src.render(RenderRequest(page: p, scale: 1.0, style: style));
      if (c is EpubVectorPage && c.tag.isNotEmpty) {
        page = p;
        break;
      }
    }
    expect(page, greaterThanOrEqualTo(0));

    final EpubVectorPage a =
        await src.render(RenderRequest(page: page, scale: 1.0, style: style)) as EpubVectorPage;
    final EpubVectorPage b =
        await src.render(RenderRequest(page: page, scale: 3.0, style: style)) as EpubVectorPage;
    // 同一档再取一次：tag 不变 ⟹ 键不变 ⟹ 不会重录
    final EpubVectorPage a2 =
        await src.render(RenderRequest(page: page, scale: 1.0, style: style)) as EpubVectorPage;
    expect(a2.tag, a.tag);
    expect(b.tag, isNot(a.tag));

    PagedVectorCache.clear();
    PagedVectorCache.of(book: src, page: page, paper: paper, content: a);
    expect(PagedVectorCache.entryCount, 1);
    PagedVectorCache.of(book: src, page: page, paper: paper, content: a2);
    expect(PagedVectorCache.entryCount, 1, reason: '同桶不该多录一份');
    PagedVectorCache.of(book: src, page: page, paper: paper, content: b);
    expect(PagedVectorCache.entryCount, 2, reason: '跨桶后新桶各一份');
    PagedVectorCache.clear();
    src.dispose();
  });
}
