import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

/// 段落池治理回归（实验田）。
///
/// 钉三件事：
///  1. 每次排版带自己的 poolOwner —— purge 精准只清自己家的，别人的不碰；
///  2. 换色派生（withColors）继承同键 —— 新条目仍归原主人治理；
///  3. 生产链路（layoutChapter）把 owner 盖到每个排出的 TextItem 上 ——
///     没有盖章，dispose 的精准摘除就是空转（换书滞留的根源）。
void main() {
  const LayoutColors light = LayoutColors(
    text: Color(0xFF1C1917),
    muted: Color(0xFF78716C),
    link: Color(0xFF2563EB),
    codeBackground: Color(0xFFF2EFE6),
    rule: Color(0xFFE7E2D6),
    quoteBar: Color(0xFFD97706),
    paper: Color(0xFFFFFFFF),
  );
  const LayoutColors dark = LayoutColors(
    text: Color(0xFFF5F0E8),
    muted: Color(0xFFA8A096),
    link: Color(0xFF60A5FA),
    codeBackground: Color(0xFF26211C),
    rule: Color(0xFF332C25),
    quoteBar: Color(0xFFF59E0B),
    paper: Color(0xFF241F17),
  );

  Future<List<TextItem>> layoutItems(Object owner) async {
    const html =
        '<html><body><p>主人标记测试文本，重复几遍让它成为可重建的'
        '段落。主人标记测试文本，重复几遍让它成为可重建的段落。</p></body></html>';
    final content = parseChapterHtml(
      html,
      basePath: 'OEBPS/t/c.xhtml',
      resolveHref: resolveHref,
    );
    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: light,
      imageLoader: (p) async => null,
      poolOwner: owner,
    );
    return [
      for (final p in layout.pages)
        for (final it in p.items)
          if (it is TextItem) it,
    ];
  }

  test('purge 只清自己家的段落，别家的留在池里', () async {
    final bookA = Object();
    final bookB = Object();
    final itemsA = await layoutItems(bookA);
    final itemsB = await layoutItems(bookB);
    expect(itemsA, isNotEmpty);
    // 都重建进池（painterFor = 重建 + 入池）。
    for (final it in [...itemsA, ...itemsB]) {
      it.painter;
    }
    expect(painterPoolCountOwnedBy(bookA), itemsA.length);
    expect(painterPoolCountOwnedBy(bookB), itemsB.length);
    final before = painterPoolSize;

    final purged = painterPoolPurge(bookA);
    expect(purged, itemsA.length, reason: 'A 家条目全部摘除');
    expect(painterPoolCountOwnedBy(bookA), 0);
    expect(
      painterPoolCountOwnedBy(bookB),
      itemsB.length,
      reason: 'B 家一条不能少 —— 换书不能伤到在场的那本书',
    );
    expect(painterPoolSize, before - purged);
  });

  test('withColors 派生继承主人：换色后仍归原书治理', () async {
    final owner = Object();
    final items = await layoutItems(owner);
    final recolored = recolorLaidOutPage(
      LaidOutPage(
        size: PageSize.ebook,
        items: items,
        contentOrigin: Offset.zero,
      ),
      dark,
    );
    final newItems = [
      for (final it in recolored.items)
        if (it is TextItem) it,
    ];
    newItems.first.painter; // 重建入池，键 = 派生 item
    expect(
      painterPoolCountOwnedBy(owner),
      greaterThanOrEqualTo(1),
      reason: '派生条目必须带着同一个 poolOwner，否则换书清不掉它（滞留漏洞）',
    );
  });

  test('不传 poolOwner 的匿名条目不受 purge 影响（测试路径语义）', () async {
    const html = '<html><body><p>匿名段落测试，长度够触发一次重建。</p></body></html>';
    final content = parseChapterHtml(
      html,
      basePath: 'OEBPS/t/a.xhtml',
      resolveHref: resolveHref,
    );
    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: light,
      imageLoader: (p) async => null,
    );
    final items = [
      for (final p in layout.pages)
        for (final it in p.items)
          if (it is TextItem) it,
    ];
    for (final it in items) {
      it.painter;
    }
    // 匿名条目：purge 任何具名主人都不能碰它们。
    final anon = items.length;
    final before = painterPoolSize;
    painterPoolPurge(Object());
    expect(painterPoolSize, before, reason: '匿名条目不许被误伤');
    expect(anon, greaterThan(0));
  });

  test('真实 EpubBookSource.dispose 摘除自己段落池条目，不伤另一本书；重复 dispose 幂等', () async {
    Future<EpubBookSource> open(String name) => EpubBookSource.openPath(
      File('assets/books/$name').path,
      paper: PageSize.a4,
      colors: light,
      typo: EbookTypo.forLanguage('zh'),
    );
    List<TextItem> textItems(EpubBookSource src) => <TextItem>[
      for (int i = 0; i < src.pageCount; i++)
        for (final PageItem it in src.laidOutAt(i)?.items ?? const <PageItem>[])
          if (it is TextItem) it,
    ];

    final EpubBookSource a = await open('css-margin-right.epub');
    final EpubBookSource b = await open('css-lab.epub');
    await a.layoutAll();
    await b.layoutAll();
    final List<TextItem> ai = textItems(a);
    final List<TextItem> bi = textItems(b);
    for (final TextItem it in <TextItem>[...ai, ...bi]) {
      it.painter; // 按需重建并进入进程级 LRU 池
    }
    final int aOwned = painterPoolCountOwnedBy(a);
    final int bOwned = painterPoolCountOwnedBy(b);
    expect(aOwned, greaterThan(0));
    expect(bOwned, greaterThan(0));
    expect(ai, isNotEmpty);
    expect(bi, isNotEmpty);

    a.dispose();
    expect(
      painterPoolCountOwnedBy(a),
      0,
      reason: '关闭/换掉的书不得继续被静态段落池强引用到 LRU 挤出',
    );
    expect(painterPoolCountOwnedBy(b), bOwned, reason: '清旧书不能误伤仍在场的另一本书');
    a.dispose();
    expect(painterPoolCountOwnedBy(b), bOwned, reason: '重复 dispose 不应改变池');

    b.dispose();
    expect(painterPoolCountOwnedBy(b), 0);
  });

  test('段落池有上限：超出上限只淘汰旧 painter，再次访问按原文重建且文本/几何一致', () async {
    final Object owner = Object();
    final StringBuffer body = StringBuffer('<html><body>');
    for (int i = 0; i < kPainterPoolCap + 25; i++) {
      body.write('<p>缓存校准段落第 $i 条：同一组规格重建后仍须保持原文和断行。</p>');
    }
    body.write('</body></html>');
    final ChapterContent content = parseChapterHtml(
      body.toString(),
      basePath: 'OEBPS/poolcap.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('zh'),
      colors: light,
      imageLoader: (String p) async => null,
      poolOwner: owner,
    );
    final List<TextItem> items = <TextItem>[
      for (final LaidOutPage p in layout.pages)
        for (final PageItem it in p.items)
          if (it is TextItem) it,
    ];
    expect(items.length, greaterThan(kPainterPoolCap));
    String fragmentText(TextItem it) => it.paintFragments
        .map((TextPaintFragment f) => f.painter.plainText)
        .join();
    final List<String> firstOriginals = items.first.paintFragments
        .map((TextPaintFragment f) => f.painter.plainText)
        .toList();
    final List<double> firstHeights = items.first.paintFragments
        .map((TextPaintFragment f) => f.painter.height)
        .toList();
    for (final TextItem it in items) {
      expect(fragmentText(it), it.text, reason: '每段重建出的各物理片段拼回原文必须一致');
    }
    expect(
      painterPoolSize,
      lessThanOrEqualTo(kPainterPoolCap),
      reason: 'LRU 水位不能超过校准后的上限',
    );
    expect(painterPoolCountOwnedBy(owner), lessThanOrEqualTo(kPainterPoolCap));
    // 首项已在访问后面的段落时被逐出；再次访问仍须按同一规格重建出正确内容与行框。
    final TextItem first = items.first;
    final List<TextPaintFragment> rebuilt = first.paintFragments;
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.plainText).toList(),
      firstOriginals,
      reason: '逐出后再次访问必须重建出相同的物理片段文本',
    );
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.height).toList(),
      firstHeights,
      reason: '重建后的行高与原来一致',
    );
    expect(painterPoolSize, lessThanOrEqualTo(kPainterPoolCap));
    expect(painterPoolCountOwnedBy(owner), lessThanOrEqualTo(kPainterPoolCap));
    painterPoolPurge(owner);
    expect(painterPoolCountOwnedBy(owner), 0);
  });
}
