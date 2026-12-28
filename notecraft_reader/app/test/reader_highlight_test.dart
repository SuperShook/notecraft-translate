// 阅读器涂黄的验收测试。
//
// 钉住三件事，缺一条整条链路就是断的：
//   1. 给某一页一条高亮，画布真的收到了矩形（不是「参数传了但没人用」）；
//   2. 没高亮的页不会平白多出矩形（否则整本书都被涂黄）；
//   3. 搜索窗点一条摘录会把「哪本书、第几页、哪条」交给外壳挂的回调，然后关掉。
//
// 前两条用真样张：矩形是 TextPainter 算出来的，mock 掉就等于没测。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/detail_window.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/search_window.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/reader_highlights.dart';
import 'package:notecraft/reader/reader_page.dart';

Widget host(Widget child) => MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String asset = 'assets/books/sample-epub2.epub';

  // 第 6 页正文里确实存在的一段（page_highlights_test.dart 已经钉过同一句）。
  const String needle = '提手采要求拇指与食指夹住芽叶';

  late EpubBookSource src;

  // 每个测试单独开一份书：ReaderPage 释放时 ReaderController 会连带
  // book.dispose()（reader_controller.dart:529），共享一份就会被第一个测试拆掉，
  // 后面的测试拿到 pageCount == 1 的残骸。
  setUp(() async {
    final ByteData bytes = await rootBundle.load(asset);
    final Uint8List data =
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    src = await EpubBookSource.openData(
      data,
      colors: const LayoutColors(
        text: Color(0xFF1C1917),
        muted: Color(0xFF78716C),
        link: Color(0xFF2563EB),
        codeBackground: Color(0xFFF2EFE6),
        rule: Color(0xFFE7E2D6),
        quoteBar: Color(0xFFD97706),
        paper: Color(0xFFFFFFFF),
      ),
      typo: EbookTypo.forLanguage(null),
      fontFamily: 'NotoSansSC',
    );
    await src.layoutAll();
  });

  // dispose 幂等（epub_source.dart:581），被 ReaderController 释放过也不会炸。
  tearDownAll(() => src.dispose());

  /// 把阅读页摆到第 [page] 页，[highlights] 原样传进去。
  ///
  /// 桌面尺寸而不是手机尺寸：单页模式下窄屏会把页码条挤没，
  /// 跟涂黄无关的布局噪声不该出现在这条测试里。
  Future<void> pumpReader(
    WidgetTester tester, {
    required int page,
    Map<int, List<ReaderHighlight>> highlights =
        const <int, List<ReaderHighlight>>{},
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(ReaderPage(
      book: src,
      dark: false,
      title: '茶事',
      initialPage: page,
      highlights: highlights,
      onClose: () {},
      onToggleTheme: () {},
    )));
    // 正文与矩形各是一个 Future，都要等落地。
    await tester.pumpAndSettle();
  }

  testWidgets('这一页有高亮：画布收到的 highlights 非空', (WidgetTester tester) async {
    // **不硬编码页码**：纸尺寸变了（420×630 → A4）分页就变。
    // 先找那句话在哪一页，再查那一页。
    int at = -1;
    for (int p = 0; p < src.pageCount && at < 0; p++) {
      if ((await src.textAt(p)).contains(needle)) at = p;
    }
    expect(at, greaterThanOrEqualTo(0), reason: '整本书里都找不到「$needle」');

    await pumpReader(
      tester,
      page: at,
      highlights: <int, List<ReaderHighlight>>{
        at: <ReaderHighlight>[ReaderHighlight(markupId: 'm1', text: needle)],
      },
    );

    final Finder canvas = find.byType(BookPageCanvas);
    expect(canvas, findsOneWidget);
    final BookPageCanvas w = tester.widget<BookPageCanvas>(canvas);
    expect(w.pageIndex, at);
    expect(w.highlights, isNotEmpty);

    // 再跟书自己算的比一次：数量必须一致，否则说明中间被谁丢了或乘了 zoom。
    final List<ui.Rect> expected = await src.rectsForTextOn(at, needle);
    expect(expected, isNotEmpty);
    expect(w.highlights.length, expected.length);
  });

  testWidgets('这一页没有高亮：画布收到的 highlights 为空', (WidgetTester tester) async {
    // 任意一页都行 —— 这条测的是「没传高亮就不画」，与页码无关。
    await pumpReader(tester, page: 0);

    final Finder canvas = find.byType(BookPageCanvas);
    expect(canvas, findsOneWidget);
    expect(tester.widget<BookPageCanvas>(canvas).highlights, isEmpty);
  });

  testWidgets('高亮只涂它自己那一页，别的页不受影响', (WidgetTester tester) async {
    await pumpReader(
      tester,
      page: 1,
      highlights: const <int, List<ReaderHighlight>>{
        0: <ReaderHighlight>[ReaderHighlight(markupId: 'm1', text: needle)],
      },
    );

    final Finder canvas = find.byType(BookPageCanvas);
    expect(canvas, findsOneWidget);
    final BookPageCanvas w = tester.widget<BookPageCanvas>(canvas);
    expect(w.pageIndex, 1);
    expect(w.highlights, isEmpty);
  });

  group('搜索窗 → 进书并涂黄', () {
    setUp(() {
      resetDemoState();
      searchWindow.hide();
      detailWindows.closeAll();
      openExcerpt = null;
    });
    tearDown(() {
      openExcerpt = null;
      searchWindow.hide();
      detailWindows.closeAll();
      resetDemoState();
    });

    testWidgets('点一条摘录会调到外壳挂的回调，并关掉搜索窗',
        (WidgetTester tester) async {
      final List<(String, int, String)> calls = <(String, int, String)>[];
      openExcerpt = (Nb nb, int page, String markupId, String? bookId) {
        calls.add((nb.title, page, markupId));
      };

      searchWindow.show(query: '合理估值');
      await tester.pumpWidget(host(const SearchLayer()));
      await tester.pump(const Duration(milliseconds: 400));

      // 「合理估值」只在子块批注里，命中后回到父级卡片（投资与周期，第 7 页）。
      final Finder hit = find.descendant(
        of: find.byType(ListView),
        matching: find.textContaining('合理估值'),
      );
      expect(hit, findsOneWidget);

      await tester.tap(hit);
      await tester.pump();

      expect(calls.length, 1);
      expect(calls.first.$1, '投资与周期');
      expect(calls.first.$2, 7);
      expect(calls.first.$3, isNotEmpty);
      // 摘录走的是新回调，不该再开属性详情窗。
      expect(detailWindows.open, isEmpty);
      expect(searchWindow.isOpen, isFalse);
    });

    testWidgets('没人挂回调时退回原来的属性详情窗', (WidgetTester tester) async {
      searchWindow.show(query: '合理估值');
      await tester.pumpWidget(host(const SearchLayer()));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.descendant(
        of: find.byType(ListView),
        matching: find.textContaining('合理估值'),
      ));
      await tester.pump();

      expect(detailWindows.open.length, 1);
      expect(searchWindow.isOpen, isFalse);
    });
  });
}
