import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/reader/img_viewer.dart'
    show epubImageRect, epubImageHitAt;
import 'package:notecraft/legacy/epub_engine/epub_document.dart' show TextRun;
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';
import 'package:notecraft/translate_view/epub_translate.dart';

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

  test('css-lab.epub 真实排版：epubBlocksForPage 抽出文字块（有 id/原文/页面内矩形/字号）', () async {
    final File f = File('assets/books/css-lab.epub');
    expect(f.existsSync(), isTrue);
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    expect(src.pageCount, greaterThan(0));
    final List<EpubBlock> blocks = epubBlocksForPage(src, 0);
    expect(blocks, isNotEmpty);
    expect(blocks.first.id, 'p0_b0');
    expect(blocks.first.text.trim(), isNotEmpty);
    expect(blocks.first.rect.width, greaterThan(0));
    expect(blocks.first.rect.height, greaterThan(0));
    expect(blocks.first.fontSize, greaterThan(0));
    expect(blocks.any((EpubBlock b) => b.baseStyle != null), isTrue);
    src.dispose();
  });

  test(
    'EpubTranslationSession：注入 chat 真走批量 prompt/parse，页内块写入译文并记 done',
    () async {
      final File f = File('assets/books/css-lab.epub');
      final EpubBookSource src = await EpubBookSource.openPath(
        f.path,
        paper: PageSize.ebook,
        colors: _colors,
      );
      await src.layoutAll();
      int calls = 0;
      Future<String> fakeChat(
        AiTranslateConfig cfg,
        dynamic postJson,
        String system,
        String user,
      ) async {
        calls++;
        expect(system.contains('JSON'), isTrue);
        final List<String> ids = <String>[
          for (final RegExpMatch m in RegExp(
            r'"item_id":"([^"]+)"',
          ).allMatches(user))
            m[1]!,
        ];
        expect(ids, isNotEmpty);
        return '{"translations":[' +
            ids
                .map(
                  (String id) =>
                      '{"item_id":"' +
                      id +
                      '","translated_text":"译文-' +
                      id +
                      '"}',
                )
                .join(',') +
            ']}';
      }

      final EpubTranslationSession s = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
      );
      Future<void> translate() => s.ensurePage(
        src,
        0,
        cfg: const AiTranslateConfig(
          baseUrl: 'http://127.0.0.1:1',
          model: 'fake',
        ),
        postJson: (Uri u, Map<String, String> h, Object b) async =>
            <String, Object?>{},
        targetLang: 'zh',
        glossary: const <String, String>{},
      );
      s.setPaused(true);
      await translate();
      expect(calls, 0);
      expect(s.done, isEmpty);
      s.setPaused(false);
      await translate();
      expect(s.inflight, 0);
      expect(s.batchDone, calls);
      expect(s.batchTotal, calls);
      expect(s.events.any((e) => e.contains('发出')), isTrue);
      expect(s.events.any((e) => e.contains('完成')), isTrue);
      expect(calls, greaterThan(0));
      expect(s.done.contains(0), isTrue);
      expect(s.errors, isEmpty);
      expect(s.pages[0]!.any((EpubBlock b) => b.translated != null), isTrue);
      expect(s.statusText(0), contains('已译'));
      src.dispose();
    },
  );

  test('buildTranslatedPage 1:1：文字项替换为译文且保留几何/CSS 盒，非文字项原样保留', () async {
    final File f = File('assets/books/css-lab.epub');
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    final LaidOutPage laid = src.laidOutAt(0)!;
    final List<EpubBlock> blocks = epubBlocksForPage(src, 0);
    final EpubBlock b0 = blocks.firstWhere(
      (EpubBlock b) => b.text.trim().isNotEmpty,
    );
    b0.translated = '【译文】' + b0.text;
    final LaidOutPage tp = buildTranslatedPage(
      laid,
      blocks,
      fontScale: 1.0,
      ink: const ui.Color(0xFF000000),
    );
    expect(tp.items.length, laid.items.length);
    final TextItem orig = laid.items[b0.itemIndex] as TextItem;
    final TextItem tr = tp.items[b0.itemIndex] as TextItem;
    expect(tr.text, b0.translated);
    expect(tr.x, orig.x);
    expect(tr.y, orig.y);
    expect(tr.cssBox, orig.cssBox);
    expect(tr.bgArgb, orig.bgArgb);
    expect(tr.runs.length, 1);
    expect(tr.runs.single.text, b0.translated);
    // 非文字项（如果有）保持同一实例（图片/表格结构/规则线/矢量等在整页绘制时原样画）。
    for (int i = 0; i < laid.items.length; i++) {
      if (laid.items[i] is TextItem) continue;
      expect(identical(tp.items[i], laid.items[i]), isTrue);
    }
    src.dispose();
  });

  test('译文右栏命中口径：纸面坐标（含 contentOrigin）能被 epubImageHitAt 命中图片', () async {
    final File f = File('assets/books/sample-epub-mixed.epub');
    expect(f.existsSync(), isTrue);
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    bool checked = false;
    for (int i = 0; i < src.pageCount && !checked; i++) {
      final LaidOutPage? laid = src.laidOutAt(i);
      if (laid == null) continue;
      for (final PageItem it in laid.items) {
        if (it is! ImageItem) continue;
        final ui.Rect r = epubImageRect(it, contentOrigin: laid.contentOrigin);
        final ImageItem? hit = epubImageHitAt(laid, r.center);
        expect(hit, isNotNull, reason: '纸面中心应命中该图片 page=' + i.toString());
        expect(hit!.path, it.path);
        checked = true;
        break;
      }
    }
    expect(checked, isTrue, reason: 'sample-epub-mixed 应至少有一张图片');
    src.dispose();
  });

  test('mapTranslatedRuns：多 run 按原文字符比例切片并保留各自样式；单 run/短译文退化', () {
    final List<TextRun> orig = <TextRun>[
      TextRun('Hello ', bold: true, colorArgb: 0xFFFF0000),
      TextRun('world', italic: true, colorArgb: 0xFF0000FF),
    ];
    final List<TextRun> mapped = mapTranslatedRuns(orig, '你好 世界', fontSize: 14);
    expect(mapped.length, 2);
    expect(mapped.map((TextRun r) => r.text).join(), '你好 世界');
    expect(mapped.first.bold, isTrue);
    expect(mapped.first.italic, isFalse);
    expect(mapped.first.colorArgb, 0xFFFF0000);
    expect(mapped.first.fontSizeAbsolutePt, 14);
    expect(mapped.last.italic, isTrue);
    expect(mapped.last.bold, isFalse);
    expect(mapped.last.colorArgb, 0xFF0000FF);
    // 单 run → 单 run，样式保留
    final List<TextRun> one = mapTranslatedRuns(
      <TextRun>[TextRun('abc', underline: true, colorArgb: 0xFF00FF00)],
      '甲乙丙',
      fontSize: 12,
    );
    expect(one.length, 1);
    expect(one.single.text, '甲乙丙');
    expect(one.single.underline, isTrue);
    expect(one.single.colorArgb, 0xFF00FF00);
    // 译文比 run 数短 → 退化单 run（不产生空 run）
    expect(mapTranslatedRuns(orig, '好', fontSize: 12).length, 1);
    expect(mapTranslatedRuns(orig, '  ', fontSize: 12), isEmpty);
  });

  test('EpubTranslationCache：按原文文本落盘，第二个会话命中缓存不再请求 API', () async {
    final File f = File('assets/books/css-lab.epub');
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    final Directory dir = Directory.systemTemp.createTempSync('nc_epub_cache_');
    try {
      final String cp = epubTranslationCachePath(
        exeBaseDir: dir.path,
        bookKey: '@trans:k:zh',
        lang: 'zh',
      );
      expect(cp.contains('transview'), isTrue);
      expect(cp.endsWith('.json'), isTrue);
      int calls = 0;
      Future<String> fakeChat(
        AiTranslateConfig cfg,
        dynamic postJson,
        String system,
        String user,
      ) async {
        calls++;
        final List<String> ids = <String>[
          for (final RegExpMatch m in RegExp(
            r'"item_id":"([^"]+)"',
          ).allMatches(user))
            m[1]!,
        ];
        return '{"translations":[' +
            ids
                .map(
                  (String id) =>
                      '{"item_id":"' +
                      id +
                      '","translated_text":"缓存译文-' +
                      id +
                      '"}',
                )
                .join(',') +
            ']}';
      }

      final EpubTranslationSession s1 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await s1.ensurePage(
        src,
        0,
        cfg: const AiTranslateConfig(baseUrl: 'http://127.0.0.1:1', model: 'm'),
        postJson: (Uri u, Map<String, String> h, Object b) async =>
            <String, Object?>{},
        targetLang: 'zh',
        glossary: const <String, String>{},
      );
      expect(s1.errors, isEmpty);
      expect(s1.done.contains(0), isTrue);
      expect(calls, greaterThan(0));
      expect(File(cp).existsSync(), isTrue);

      int calls2 = 0;
      Future<String> failIfCalled(
        AiTranslateConfig cfg,
        dynamic postJson,
        String system,
        String user,
      ) async {
        calls2++;
        throw StateError('缓存命中不应再请求 API');
      }

      final EpubTranslationSession s2 = EpubTranslationSession(
        onChanged: () {},
        chat: failIfCalled,
        cachePath: cp,
      );
      await s2.ensurePage(
        src,
        0,
        cfg: const AiTranslateConfig(baseUrl: 'http://127.0.0.1:1', model: 'm'),
        postJson: (Uri u, Map<String, String> h, Object b) async =>
            <String, Object?>{},
        targetLang: 'zh',
        glossary: const <String, String>{},
      );
      expect(calls2, 0);
      expect(s2.done.contains(0), isTrue);
      expect(s2.pages[0]!.every((EpubBlock b) => b.translated != null), isTrue);
      expect(s2.statusText(0), contains('已译'));
    } finally {
      dir.deleteSync(recursive: true);
    }
    src.dispose();
  });

  test('缓存签名：提示词/模型/术语变化后旧缓存作废并重新翻译；签名相同才命中', () async {
    final File f = File('assets/books/css-lab.epub');
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    final Directory dir = Directory.systemTemp.createTempSync('nc_epub_sig_');
    int calls = 0;
    Future<String> fakeChat(
      AiTranslateConfig cfg,
      dynamic postJson,
      String system,
      String user,
    ) async {
      calls++;
      final List<String> ids = <String>[
        for (final RegExpMatch m in RegExp(
          r'"item_id":"([^"]+)"',
        ).allMatches(user))
          m[1]!,
      ];
      return '{"translations":[' +
          ids
              .map(
                (String id) =>
                    '{"item_id":"' + id + '","translated_text":"新译文"}',
              )
              .join(',') +
          ']}';
    }

    try {
      final String cp = epubTranslationCachePath(
        exeBaseDir: dir.path,
        bookKey: 'k',
        lang: 'zh',
      );
      Future<void> run(EpubTranslationSession s, String prompt) => s.ensurePage(
        src,
        0,
        cfg: const AiTranslateConfig(
          baseUrl: 'http://127.0.0.1:1',
          model: 'm1',
        ),
        postJson: (Uri u, Map<String, String> h, Object b) async =>
            <String, Object?>{},
        targetLang: 'zh',
        glossary: const <String, String>{},
        customPrompt: prompt,
      );

      final EpubTranslationSession s1 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await run(s1, '提示词A');
      final int afterA = calls;
      expect(afterA, greaterThan(0));
      expect(s1.errors, isEmpty);

      // 同签名：命中缓存，不再请求
      final EpubTranslationSession s2 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await run(s2, '提示词A');
      expect(calls, afterA);

      // 换提示词：签名不一致 → 旧缓存作废 → 重新请求
      final EpubTranslationSession s3 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await run(s3, '提示词B');
      expect(calls, greaterThan(afterA));
      expect(s3.errors, isEmpty);
      expect(
        s3.pages[0]!.every((EpubBlock b) => b.translated == '新译文'),
        isTrue,
      );
    } finally {
      dir.deleteSync(recursive: true);
    }
    src.dispose();
  });

  test('force=true 忽略缓存重译并覆盖缓存（工具条重译当前页用）', () async {
    final File f = File('assets/books/css-lab.epub');
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    final Directory dir = Directory.systemTemp.createTempSync('nc_epub_force_');
    int calls = 0;
    String tag = '';
    Future<String> fakeChat(
      AiTranslateConfig cfg,
      dynamic postJson,
      String system,
      String user,
    ) async {
      calls++;
      final List<String> ids = <String>[
        for (final RegExpMatch m in RegExp(
          r'"item_id":"([^"]+)"',
        ).allMatches(user))
          m[1]!,
      ];
      return '{"translations":[' +
          ids
              .map(
                (String id) =>
                    '{"item_id":"' +
                    id +
                    '","translated_text":"' +
                    tag +
                    '重译$calls"}',
              )
              .join(',') +
          ']}';
    }

    try {
      final String cp = epubTranslationCachePath(
        exeBaseDir: dir.path,
        bookKey: 'k',
        lang: 'zh',
      );
      Future<void> run(EpubTranslationSession s, {bool force = false}) =>
          s.ensurePage(
            src,
            0,
            cfg: const AiTranslateConfig(
              baseUrl: 'http://127.0.0.1:1',
              model: 'm',
            ),
            postJson: (Uri u, Map<String, String> h, Object b) async =>
                <String, Object?>{},
            targetLang: 'zh',
            glossary: const <String, String>{},
            force: force,
          );

      final EpubTranslationSession s1 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await run(s1);
      final int after1 = calls;
      expect(after1, greaterThan(0));

      // 正常再进：命中缓存
      final EpubTranslationSession s2 = EpubTranslationSession(
        onChanged: () {},
        chat: fakeChat,
        cachePath: cp,
      );
      await run(s2);
      expect(calls, after1);

      tag = 'NEW-';
      // 重译当前页：清 state 后 force=true → 绕过缓存重新请求并覆盖缓存
      s2.done.remove(0);
      s2.pages.remove(0);
      await run(s2, force: true);
      expect(calls, greaterThan(after1));
      expect(s2.errors, isEmpty);
      expect(
        s2.pages[0]!.every(
          (EpubBlock b) => (b.translated ?? '').startsWith('NEW-'),
        ),
        isTrue,
      );
    } finally {
      dir.deleteSync(recursive: true);
    }
    src.dispose();
  });

  test('复制/导出纯函数：本页文本译文优先原文兜底；Markdown 只含已译页按页序；路径 _trans.md', () {
    EpubBlock b(String id, int item, String src, String? tr) => EpubBlock(
      id: id,
      page: 0,
      rect: ui.Rect.zero,
      text: src,
      fontSize: 12,
      itemIndex: item,
      translated: tr,
    );
    final List<EpubBlock> page0 = <EpubBlock>[
      b('p0_b0', 0, '原文一', '译文一'),
      b('p0_b1', 1, '原文二', null),
    ];
    expect(epubTranslatedPageText(page0), '译文一\n原文二');
    expect(epubTranslatedPageText(const <EpubBlock>[]), '');

    final Map<int, List<EpubBlock>> pages = <int, List<EpubBlock>>{
      2: <EpubBlock>[b('p2_b0', 0, '原三', '译文三')],
      0: page0,
      1: <EpubBlock>[b('p1_b0', 0, '原二', null)],
    };
    final String md = epubTranslatedMarkdown(bookTitle: '测试书', pages: pages);
    expect(md, contains('# 测试书'));
    expect(md, contains('## 第 1 页'));
    expect(md, contains('译文一'));
    expect(md, isNot(contains('原文二')));
    expect(md, contains('## 第 3 页'));
    expect(md, contains('译文三'));
    expect(md, isNot(contains('第 2 页')));
    expect(md.indexOf('第 1 页') < md.indexOf('第 3 页'), isTrue);
    expect(
      epubTranslatedMarkdown(
        bookTitle: '空',
        pages: <int, List<EpubBlock>>{
          0: <EpubBlock>[b('x', 0, '原', null)],
        },
      ),
      '',
    );
    final String path = epubTranslatedExportPath(
      exeBaseDir: 'C:/app',
      bookKey: 'a/b',
      lang: 'zh-tw',
    );
    expect(path, endsWith('_trans.md'));
    expect(path, contains('transview'));
  });

  test('派生阅读页刷新译文、不改原书', () async {
    final source = await EpubBookSource.openPath('assets/books/css-lab.epub', colors: _colors);
    addTearDown(source.dispose);
    await source.layoutAll();
    final blocks = epubBlocksForPage(source, 0);
    final original = await source.textAt(0);
    int revision = 0;
    final right = source.derivePageView(
      (page, laid, owner) => buildTranslatedPage(laid, blocks,
        fontScale: 1, ink: _colors.text, poolOwner: owner),
      (_) => revision,
    );
    final before = right.laidOutAt(0);
    expect(await right.textAt(0), original);
    for (final b in blocks) {
      b.translated = 'English translation ${b.id}';
    }
    revision++;
    expect(right.laidOutAt(0), isNot(same(before)));
    expect(await right.textAt(0), contains('English translation'));
    right.dispose();
    expect(await source.textAt(0), original);
  });

  testWidgets('同一块列表写入英文后，译文画布重绘', (tester) async {
    final book = (await tester.runAsync(() async {
      final book = await EpubBookSource.openPath('assets/books/css-lab.epub', colors: _colors);
      await book.layoutAll();
      return book;
    }))!;
    addTearDown(book.dispose);
    final blocks = epubBlocksForPage(book, 0);
    const key = ValueKey<String>('translated-frame');
    late StateSetter rebuild;
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: StatefulBuilder(builder: (_, setState) {
        rebuild = setState;
        return RepaintBoundary(
          key: key,
          child: EpubTranslatedPageView(
            book: book, page: 0, blocks: blocks, busy: false, fontScale: 1,
            paper: const ui.Color(0xFFFFFFFF), ink: _colors.text,
            accent: _colors.link, muted: _colors.muted,
          ),
        );
      }),
    ));
    Future<List<int>> pixels() async {
      return (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
        } finally {
          image.dispose();
        }
      }))!;
    }
    await tester.pumpAndSettle();
    final before = await pixels();
    rebuild(() {
      for (final b in blocks) {
        b.translated = 'English translation ${b.id}';
      }
    });
    await tester.pump();
    final after = await pixels();
    expect(listEquals(before, after), isFalse);
  });
}
