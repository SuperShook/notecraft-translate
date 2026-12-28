// 冒烟：PagedPageView 在**真实宿主主题**（带 NoteTokens 扩展）里能画出一页。
//
// 这条测试来自一次真实的翻车：画页组件 BookPageCanvas 的纸色/墨色取自
// context.tok（NoteTokens 主题扩展）。阅读器外壳原先没提供它，于是 build
// 空断言崩溃、release 下整块渲染成灰。这里锁住「宿主提供令牌 → 能画」。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/a11y/paged_semantics.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PagedPageView 在没有 NoteTokens 的外壳里能画出一页', (WidgetTester tester) async {
    // testWidgets 跑在假时钟里：rootBundle / layoutAll 这类真异步必须放进
    // runAsync，否则 await 永远等不到回调（表现是测试卡在 +0 不动）。
    late EpubBookSource src;
    await tester.runAsync(() async {
      final ByteData raw = await rootBundle.load('assets/books/sample-epub2.epub');
      final Uint8List bytes =
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
      src = await EpubBookSource.openData(
        bytes,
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
        paper: PageSize.ebook,
        fontFamily: 'NotoSansSC',
      );
      await src.layoutAll();
    });
    final SemanticsHandle semantics = tester.ensureSemantics();

    // 画布（BookPageCanvas）的纸色/墨色来自 NoteTokens 扩展，宿主必须提供 ——
    // 这正是当初「阅读器里整块渲染成灰」的根因。用真实主题复现宿主环境。
    await tester.pumpWidget(MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 1000,
          height: 800,
          child: PagedPageView(
            book: src,
            pageIndex: 0,
            fit: PagedFit.fitWidth,
            zoomMul: 1,
            margin: 26,
            paper: const Color(0xFFFFFFFF),
            border: const Color(0xFFE4DFD3),
            pageNumberColor: const Color(0xFF78716C),
          ),
        ),
      ),
    ));

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull,
        reason: '组件在无 NoteTokens 的外壳里 build/paint 抛异常了');
    final lines = buildPagedLineSemantics(
      page: src.laidOutAt(0)!,
      zoom: 1,
      textDirection: TextDirection.rtl,
    );
    expect(lines, isNotEmpty);
    expect(lines.first.properties.textDirection, TextDirection.rtl);
    expect(find.byType(BookPageCanvas), findsOneWidget);
    semantics.dispose();
    await tester.runAsync(() async => src.dispose());
  });
}
