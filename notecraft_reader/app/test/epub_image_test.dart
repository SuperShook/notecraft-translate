// EPUB 图片回归测试。
//
// 钉住的是几条**不报错**的坑 —— 编译器不看画布，测试不看观感，所以这些错误
// 只能靠断言盯着：
//   1. 缩放同时有宽、高两条上限，比例必须取两者的较小值。取较大值就会冲破
//      其中一条，图的下半截画到纸张外面，被画布的 ClipRRect 悄悄裁掉。
//      竖版图的上限是整个内容高度（它是整页插图），横版图是 0.82 个内容高。
//   2. `imageLoader` 返回 null 就 `continue` → 那一块从版面上消失，读者只会
//      以为「这本书本来就没图」。
//   3. 段落里的 `<img>` 被当成块级图片 → 独占一整行、按原始像素放大、前后还各
//      加一段段间距。中文书里用图片画的生僻字因此把整段排版顶散。
//   4. 书里写的尺寸（`width="16"` / `width="50%"` / `style="width:25%"`）被完全
//      忽略，一律按图片的像素尺寸排 —— 图片字因此比旁边的字大两倍多，写 100%
//      的装饰图反倒只有 48pt 宽。「非常小 / 非常大」两个方向都是它。
//   5. `alt` 里的原字（图片字的等效文本）被丢掉，图挂了就只剩一个空白洞。

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show TextSelection;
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

const List<String> _samples = ['sample-epub3.epub', 'sample-epub2.epub', 'sample-epub-mixed.epub'];

EpubBook _book(String name) => parseEpub(File('assets/books/$name').readAsBytesSync());

/// 从 zip 里读图并解码。按路径缓存 —— 同一张图会被多页反复请求。
ImageLoader _archiveLoader(EpubBook book, Map<String, ui.Image?> cache) => (path) async {
      if (cache.containsKey(path)) return cache[path];
      ui.Image? image;
      final raw = book.readFile(path);
      if (raw != null) {
        try {
          final codec = await ui.instantiateImageCodec(raw);
          image = (await codec.getNextFrame()).image;
        } catch (_) {
          image = null;
        }
      }
      cache[path] = image;
      return image;
    };

/// 造一张纯色图，尺寸可控 —— 用来把「书里写的宽度」和「图片自己的像素」区分开。
Future<ui.Image> _solid(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  return recorder.endRecording().toImage(w, h);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('图片一定落在纸张的正文区里（宽高两条上限都要满足）', () async {
    for (final name in _samples) {
      final book = _book(name);
      final typo = EbookTypo.forLanguage(book.metadata.language);
      final contentH = PageSize.ebook.height - typo.marginTop - typo.marginBottom;
      final contentW = PageSize.ebook.width - typo.marginLeft - typo.marginRight;
      final cache = <String, ui.Image?>{};
      var sawImage = false;

      for (final spine in book.linearSpine) {
        final item = spine.item;
        if (item == null || !item.isXhtml) continue;
        final raw = book.readFile(item.fullPath);
        if (raw == null) continue;
        final content =
            parseChapterHtml(String.fromCharCodes(raw), basePath: item.fullPath, resolveHref: resolveHref);
        final layout = await layoutChapter(
          content: content,
          paper: PageSize.ebook,
          typo: typo,
          colors: _colors,
          imageLoader: _archiveLoader(book, cache),
        );
        for (final page in layout.pages) {
          for (final it in page.items) {
            final double x;
            final double y;
            final double w;
            final double h;
            if (it is ImageItem) {
              sawImage = true;
              x = it.x;
              y = it.y;
              w = it.width;
              h = it.height;
            } else if (it is MissingImageItem) {
              sawImage = true;
              x = it.x;
              y = it.y;
              w = it.width;
              h = it.height;
            } else {
              continue;
            }
            final where = '$name ${item.fullPath}';
            expect(x, greaterThanOrEqualTo(-0.5), reason: '$where：图片左边界越界');
            expect(y, greaterThanOrEqualTo(-0.5), reason: '$where：图片上边界越界');
            expect(x + w, lessThanOrEqualTo(page.size.width + 0.5), reason: '$where：图片右边界越界');
            expect(y + h, lessThanOrEqualTo(page.size.height + 0.5), reason: '$where：图片下边界越界');
            // 真正的不变量：一张图永远不超过「一个正文区」的大小。突破了它，
            // 说明缩放只满足了宽高两条上限里的一条。
            expect(w, lessThanOrEqualTo(contentW + 0.5), reason: '$where：图片比正文区还宽');
            expect(h, lessThanOrEqualTo(contentH + 0.5),
                reason: '$where：图片比正文区还高，缩放比例只满足了两条上限里的一条');
          }
        }
      }
      expect(sawImage, isTrue, reason: '$name 里一张图都没排到，这个测试就没在测东西');
    }
  });

  test('图片加载失败要留占位块，不能静默消失', () async {
    final book = _book('sample-epub3.epub');
    final typo = EbookTypo.forLanguage(book.metadata.language);
    var sawPlaceholder = false;

    for (final spine in book.linearSpine) {
      final item = spine.item;
      if (item == null || !item.isXhtml) continue;
      final raw = book.readFile(item.fullPath);
      if (raw == null) continue;
      final content =
          parseChapterHtml(String.fromCharCodes(raw), basePath: item.fullPath, resolveHref: resolveHref);
      if (!content.blocks.any((b) => b.kind == BlockKind.image)) continue;

      // 故意让加载器全部失败。
      final layout = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: typo,
        colors: _colors,
        imageLoader: (p) async => null,
      );
      for (final page in layout.pages) {
        for (final it in page.items.whereType<MissingImageItem>()) {
          sawPlaceholder = true;
          expect(it.label, isNotEmpty);
          expect(it.height, greaterThan(0));
        }
      }
    }
    expect(sawPlaceholder, isTrue, reason: '图全挂了却一个占位块都没有 —— 读者会以为这本书本来就没图');
  });

  test('段落里的图是行内的，整段只有图才是块级', () {
    const html = '<html><body>'
        '<p>一个<img src="zi.png" alt="生僻字"/>字</p>'
        '<p><img src="plate.png"/></p>'
        '</body></html>';
    final content = parseChapterHtml(
      html,
      basePath: 'OEBPS/text/ch1.xhtml',
      resolveHref: resolveHref,
    );

    final mixed = content.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
    expect(mixed.runs.length, 3, reason: '行内图不该被并进相邻文字，也不该拆成更多 run');
    expect(mixed.runs[1].imagePath, isNotNull);
    expect(mixed.runs[1].text, TextRun.imagePlaceholder);
    // 占位符算一个字符：文本没有丢，也没有多出别的东西。
    expect(mixed.plainText, '一个\uFFFC字');

    final solo = content.blocks.where((b) => b.kind == BlockKind.image).toList();
    expect(solo.length, 1, reason: '整段只有一张图的应该交回块级图片（能占满宽、能翻页）');
    expect(solo.first.imageSrc, endsWith('plate.png'));
  });

  test('行内图片在排版里占住一个字的宽度，跟着文字走', () async {
    final book = _book('sample-epub3.epub');
    final typo = EbookTypo.forLanguage(book.metadata.language);
    final cache = <String, ui.Image?>{};
    final loader = _archiveLoader(book, cache);

    // 从包里挑一张真图，算出它相对 OPF 目录的路径。
    bool isImage(String p) {
      final l = p.toLowerCase();
      return l.endsWith('.png') || l.endsWith('.jpg') || l.endsWith('.jpeg') || l.endsWith('.gif');
    }

    final candidates = book.manifest.values.where((m) => isImage(m.fullPath)).toList();
    expect(candidates, isNotEmpty, reason: '样书里应该有图片条目，否则这个测试没在测东西');
    final imgItem = candidates.first;
    final opfDir = book.opfDir;
    expect(imgItem.fullPath.startsWith(opfDir), isTrue,
        reason: '样书的图片都该在 OPF 目录下；不满足就得先想清楚相对路径怎么算');
    final rel = imgItem.fullPath.substring(opfDir.length);

    final html = '<html><body><p>甲<img src="$rel"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: opfDir, resolveHref: resolveHref);
    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: loader,
    );

    final page = layout.pages.first;
    final text = page.items.whereType<TextItem>().first;
    expect(text.imageSlots.length, 1, reason: '行内图应该在文本里留下一个落点');
    final (at, image) = text.imageSlots.first;
    expect(image, isNotNull, reason: '图在包里，应该能解出来');
    expect(text.painter.plainText[at], TextRun.imagePlaceholder);

    // 占位字符的矩形就是这张图的地方。用同一个 painter 问出来，必然一致。
    final box = text.painter
        .getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1))
        .first
        .toRect();
    expect(box.width, greaterThan(0));
    expect(text.y + box.bottom, lessThanOrEqualTo(page.size.height + 0.5));
    // 不能比正文的「两行高」还高 —— 那就是又变回块级大图了。
    expect(box.width / (image!.width / image.height), lessThanOrEqualTo(typo.bodySize * 2 + 0.5));
  });

  // 下面四条钉住「书里写的尺寸」。这是「图片要么非常小、要么非常大」的正解：
  // 排版软件导出时算出来的 width 就是权威答案，图片自己的像素尺寸只是后备。
  test('行内图按书里写的宽度排，不按图片的像素尺寸', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(64, 64); // 64px 方图：忽略 width 的话会排成 48pt 高
    const html = '<html><body><p>甲<img src="zi.png" width="16"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final text = layout.pages.first.items.whereType<TextItem>().first;
    final (at, _) = text.imageSlots.first;
    final box = text.painter
        .getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1))
        .first
        .toRect();
    // width="16" = 12pt（CSS px 是 96/inch，排版用 72/inch）。
    expect(box.width, closeTo(12.0, 0.5),
        reason: '书里写了 16px 宽就该排成 12pt；忽略它这张 64px 的图会变成 40pt，'
            '比旁边 16pt 的正文大两倍多 —— 就是「图片字突兀、把布局弄烂」');
    expect(box.height, lessThan(typo.bodySize * 1.5));
  });

  test('行内图也能用百分比宽度', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(64, 64);
    const html = '<html><body><p>甲<img src="zi.png" style="width:25%"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final text = layout.pages.first.items.whereType<TextItem>().first;
    final (at, _) = text.imageSlots.first;
    final box = text.painter
        .getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1))
        .first
        .toRect();
    expect(box.width, greaterThan(12.0), reason: '25% 的宽度比 12pt 大，说明 style 里的宽度被认了');
  });

  test('块级图按书里写的宽度排（写了 100% 的装饰图就该占满一行）', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(64, 64);
    const html = '<html><body><p><img src="rule.png" width="50%"/></p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final block = content.blocks.firstWhere((b) => b.kind == BlockKind.image);
    expect(block.imageWidthSpec, '50%');

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final item = layout.pages.first.items.whereType<ImageItem>().first;
    final contentW = PageSize.ebook.width - typo.marginLeft - typo.marginRight;
    expect(item.width, closeTo(contentW * 0.5, 1.0),
        reason: '写了 50% 就该占一半宽；按图片像素算只有 48pt，那就是「非常小」');
  });

  test('alt 是那个字时，图挂了就把字当文字显示', () async {
    final typo = EbookTypo.forLanguage('zh');
    const html = '<html><body><p>甲<img src="zi.png" alt="龘"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final para = content.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
    expect(para.runs[1].imageText, '龘', reason: 'alt 里的原字不该丢');
    expect(para.runs[1].isSingleCharacter, isTrue);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => null, // 故意让图挂掉
    );
    final text = layout.pages.first.items.whereType<TextItem>().first;
    expect(text.imageSlots, isEmpty, reason: '图都没解出来，不该还留一个图片落点');
    expect(text.painter.plainText.contains('龘'), isTrue,
        reason: '读者要的是那个字；显示一个字远比留一个空白洞诚实');
  });

  test('alt 是说明文字（不是单个字）时不冒充等效文本', () async {
    const html = '<html><body><p>甲<img src="p.png" alt="图 1-3"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);
    final para = content.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
    expect(para.runs[1].imageText, '图 1-3');
    expect(para.runs[1].isSingleCharacter, isFalse,
        reason: '把「图 1-3」当字符插进正文，等于往句子中间塞半句话');
  });

  test('行内图也认 em 宽度', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(64, 64);
    // 2em 比「两行高」还大，会被高度上限压回来 —— 所以用 1em，刚好一行高。
    const html = '<html><body><p>甲<img src="zi.png" width="1em"/>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final text = layout.pages.first.items.whereType<TextItem>().first;
    final (at, _) = text.imageSlots.first;
    final box = text.painter
        .getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1))
        .first
        .toRect();
    expect(box.width, closeTo(typo.bodySize, 0.5),
        reason: '1em 就是「和正文一个字一样宽」；em 要用我们的正文字号算，'
            '不能用书里的 font-size（我们整条 CSS 白名单都不认字号）');
  });

  test('竖版整页图用满正文区高度，不再被压到 82%', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(600, 1000); // 整页扫描图的样子
    const html = '<html><body><p><img src="plate.png"/></p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final item = layout.pages.first.items.whereType<ImageItem>().first;
    final contentH = PageSize.ebook.height - typo.marginTop - typo.marginBottom;
    expect(item.height, greaterThan(contentH * typo.imageMaxHeight + 1),
        reason: '整页图压到 82% 的内容高就是「扫描页看起来非常小」');
    expect(item.height, lessThanOrEqualTo(contentH * 0.98 + 0.5),
        reason: '放宽上限也不能超出正文区');
  });

  test('没写尺寸的小图保持原尺寸，不会被拉大', () async {
    final typo = EbookTypo.forLanguage('zh');
    final img = await _solid(32, 32);
    const html = '<html><body><p><img src="dot.png"/></p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => img,
    );
    final item = layout.pages.first.items.whereType<ImageItem>().first;
    expect(item.width, closeTo(32 * kCssPxToPt, 0.5),
        reason: '只缩不放：一张 32px 的装饰图不该被拉成满页宽');
  });

  test('块级矢量图要么画出来，要么留占位，绝不静默消失', () async {
    final typo = EbookTypo.forLanguage('zh');
    // 一条简单的 path —— 我们画得出来。
    const html = '<html><body>'
        '<svg viewBox="0 0 100 100" aria-label="插图一"><path d="M0 0 L100 100"/></svg>'
        '</body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);
    final vectors = content.blocks.where((b) => b.kind == BlockKind.vector).toList();
    expect(vectors.length, 1, reason: '块级矢量图要落成一个块，不能整块消失');
    expect(vectors.first.imageAlt, '插图一');

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => null,
    );
    final items = layout.pages.first.items;
    final art = items.whereType<VectorArtItem>().toList();
    final ph = items.whereType<MissingImageItem>().toList();
    expect(art.length + ph.length, 1, reason: '要么画出来，要么留占位，不能什么都不留');
    expect(art, hasLength(1), reason: '这条 path 画得出来，该是真图形而不是占位块');
    expect(ph, isEmpty);
    expect(art.first.width, greaterThan(0));
    expect(art.first.height, greaterThan(0));
  });

  test('画不出来的块级矢量图要留占位（只有 <text> 的 SVG）', () async {
    final typo = EbookTypo.forLanguage('zh');
    const html = '<html><body>'
        '<svg viewBox="0 0 100 40" aria-label="图注"><text x="0" y="20">说明</text></svg>'
        '</body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);

    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => null,
    );
    final items = layout.pages.first.items;
    expect(items.whereType<VectorArtItem>(), isEmpty);
    final ph = items.whereType<MissingImageItem>().toList();
    expect(ph, hasLength(1));
    expect(ph.first.label, contains('矢量插图'));
    expect(ph.first.height, greaterThan(0));
  });

  test('行内小 SVG 是装饰，不占位（否则满页都是告示）', () {
    const html = '<html><body><p>甲<svg viewBox="0 0 10 10"><path d="M0 0 L10 10"/></svg>乙</p></body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);
    expect(content.blocks.where((b) => b.kind == BlockKind.vector), isEmpty);
    final para = content.blocks.firstWhere((b) => b.kind == BlockKind.paragraph);
    expect(para.plainText, '甲乙');
  });

  test('SVG 里包着位图时取那张位图（EPUB 封面最常见的写法）', () {
    const html = '<html><body>'
        '<svg viewBox="0 0 600 800"><image xlink:href="cover.jpg" width="600" height="800"/></svg>'
        '</body></html>';
    final content = parseChapterHtml(html, basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);
    final images = content.blocks.where((b) => b.kind == BlockKind.image).toList();
    expect(images.length, 1, reason: '这种封面以前整张变白');
    expect(images.first.imageSrc, endsWith('cover.jpg'));
    expect(content.blocks.where((b) => b.kind == BlockKind.vector), isEmpty);
  });
}
