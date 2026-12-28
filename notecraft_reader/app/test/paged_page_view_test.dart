// Notecraft · 分页显示单元（PagedPageView / fitScaleFor）的验收测试
//
// 钉住四件事：
//   ① 适配数学：三档语义 + 留白 + 退化输入（不许出 NaN / 负数）；
//   ② 真 EPUB 能排成多页，纸张固定不随页变；
//   ③ 缩放只改变换，不重排（同一页不同倍率下逻辑尺寸一致）；
//   ④ 组件行为：尺寸 = 纸 × 倍率、没渲好画占位不空白、无参数变化的重建不重发渲染。
//
// 组件测试里的适配倍率刻意压在 ~1.11 以内，这是有原因的：BookPageCanvas 的
// 加载骨架（_LoadingPage）算行数用的是未缩放的高度、行高却乘了 zoom，倍率约
// 1.17 以上就会撑破纸面（测试里表现为「RenderFlex overflowed」直接判失败）。
// 那是既有文件里的既存缺陷（本次边界不许改它），不该让别的测试被它绊倒。
//
// 适配数学用假书（确定性、不依赖样张）；「真能排成多页」用真样张（排版是
// TextPainter 算出来的，mock 掉就等于没测）。两种各取所需。

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';

/// 纸色 / 边色：与 reader_page.dart 走的是同一对令牌值。
const Color _paper = Color(0xFFFFFFFF);
const Color _border = Color(0xFFE7E2D6);
/// 假书的纸。刻意取 900×1350（2:3，与真 EPUB 的纸同比例）：这样在 1000 宽的
/// 舞台上适配倍率是 ~1.11，避开 BookPageCanvas 加载骨架的既存溢出（见文件头）。
const PageSize _fakePage = PageSize(900, 1350);

/// 假书：只回答「有几页、每页多大、渲染了什么」，把渲染请求原样记下来。
///
/// [gate] 不为空时 render 会挂在它上面 —— 用它验「还没渲好时是加载占位」。
class _FakeBook implements BookSource {
  _FakeBook();

  final List<RenderRequest> requests = <RenderRequest>[];
  Completer<void>? gate;

  @override
  String get title => '假书';

  @override
  String get author => '无名';

  @override
  String? get language => 'zh-CN';

  @override
  int get pageCount => 12;

  @override
  PageSize pageSizeAt(int index) => _fakePage;

  @override
  bool isReady(int index) => gate == null;

  @override
  List<String> get warnings => const <String>[];

  @override
  Future<List<TocEntry>> outline() async => const <TocEntry>[];

  @override
  Future<String> textAt(int index) async => '第 $index 页';

  @override
  Future<PageContent> render(RenderRequest request) async {
    requests.add(request);
    final Completer<void>? g = gate;
    if (g != null) await g.future;
    return const VectorPage(size: _fakePage, draw: _paintNothing);
  }

  @override
  void dispose() {}
}

void _paintNothing(ui.Canvas canvas) {}

/// 把组件放进尺寸确定的舞台里：逻辑尺寸 1000×800、物理像素比可控。
///
/// 舞台尺寸必须能定下来 —— physicalSize 是**物理**像素，logical = physical / dpr，
/// 只改 dpr 不改 physicalSize 会把逻辑舞台一起改掉（倍率就对不上了）。
Future<void> _pump(
  WidgetTester tester,
  BookSource book, {
  required PagedFit fit,
  int pageIndex = 0,
  double zoomMul = 1.0,
  double margin = 0,
  bool showPageNumber = true,
  Size logical = const Size(1000, 800),
  double dpr = 1.0,
}) async {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = logical * dpr;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: noteTheme(NoteTokens.light, Brightness.light),
    home: PagedPageView(
      book: book,
      pageIndex: pageIndex,
      fit: fit,
      zoomMul: zoomMul,
      margin: margin,
      paper: _paper,
      border: _border,
      showPageNumber: showPageNumber,
    ),
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const Size box = Size(1000, 800);
  const Size pageSize = Size(400, 600);

  testWidgets('旧书渲染晚到不能占用新书的 Picture，也不能在退出后写回', (tester) async {
    PagedVectorCache.clear();
    addTearDown(PagedVectorCache.clear);
    final old = _FakeBook()..gate = Completer<void>();
    final next = _FakeBook()..gate = Completer<void>();
    await _pump(tester, old, fit: PagedFit.fitWidth);
    await _pump(tester, next, fit: PagedFit.fitWidth);
    old.gate!.complete();
    await tester.pump();
    expect(PagedVectorCache.entryCount, 0);
    next.gate!.complete();
    await tester.pump();
    expect(PagedVectorCache.entryCount, 1);
    expect(PagedVectorCache.removeBook(next), 1);
    final closing = _FakeBook()..gate = Completer<void>();
    await _pump(tester, closing, fit: PagedFit.fitWidth);
    await tester.pumpWidget(const SizedBox.shrink());
    PagedVectorCache.disposeRetiredPictures();
    closing.gate!.complete();
    await tester.pump();
    expect(PagedVectorCache.entryCount, 0);
    expect(tester.takeException(), isNull);
  });

  group('fitScaleFor 适配数学', () {
    test('fitWidth：宽度塞满', () {
      final double s = fitScaleFor(
        pageSize: pageSize,
        box: box,
        fit: PagedFit.fitWidth,
      );
      expect(s, closeTo(2.5, 1e-9));
      expect(s, closeTo(1000 / 400, 1e-9));
    });

    test('fitPage：整页塞进去，取更紧的那一边', () {
      final double s = fitScaleFor(
        pageSize: pageSize,
        box: box,
        fit: PagedFit.fitPage,
      );
      expect(s, closeTo(4 / 3, 1e-9), reason: 'min(1000/400, 800/600) = 800/600');
      expect(s, closeTo(800 / 600, 1e-9));
    });

    test('actual：恒为 1.0', () {
      expect(
        fitScaleFor(pageSize: pageSize, box: box, fit: PagedFit.actual),
        1.0,
      );
      // 舞台再小也不缩：实际大小就是实际大小。
      expect(
        fitScaleFor(pageSize: pageSize, box: const Size(10, 10), fit: PagedFit.actual),
        1.0,
      );
    });

    test('box 退化为 0 / 负 / 无穷：兜底 1.0，不出 NaN、负数、无穷', () {
      expect(fitScaleFor(pageSize: pageSize, box: Size.zero, fit: PagedFit.fitWidth), 1.0);
      expect(fitScaleFor(pageSize: pageSize, box: Size.zero, fit: PagedFit.fitPage), 1.0);
      const List<Size> degenerate = <Size>[
        Size(-100, 800),
        Size(1000, -100),
        Size(double.infinity, 800),
        Size(1000, double.infinity),
      ];
      for (final Size b in degenerate) {
        for (final PagedFit f in <PagedFit>[PagedFit.fitWidth, PagedFit.fitPage]) {
          final double s = fitScaleFor(pageSize: pageSize, box: b, fit: f);
          expect(s.isNaN, isFalse, reason: '$f @ $b');
          expect(s.isInfinite, isFalse, reason: '$f @ $b');
          expect(s, greaterThan(0), reason: '$f @ $b');
        }
      }
    });

    test('纸张尺寸非法：兜底 1.0', () {
      expect(
        fitScaleFor(pageSize: Size.zero, box: box, fit: PagedFit.fitWidth),
        1.0,
      );
      expect(
        fitScaleFor(pageSize: const Size(double.infinity, 600), box: box, fit: PagedFit.fitPage),
        1.0,
      );
    });

    test('margin 从可用区域里扣掉（每一边扣一条）', () {
      expect(
        fitScaleFor(pageSize: pageSize, box: box, fit: PagedFit.fitWidth, margin: 50),
        closeTo((1000 - 100) / 400, 1e-9),
      );
      expect(
        fitScaleFor(pageSize: pageSize, box: box, fit: PagedFit.fitPage, margin: 50),
        closeTo((800 - 100) / 600, 1e-9),
      );
      // 留白吃掉整个舞台：兜底 1.0，不是 0 或负数。
      expect(
        fitScaleFor(pageSize: pageSize, box: box, fit: PagedFit.fitWidth, margin: 600),
        1.0,
      );
    });
  });

  group('真 EPUB（样张）', () {
    const String asset = 'assets/books/sample-epub2.epub';
    late EpubBookSource src;

    setUpAll(() async {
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

    tearDownAll(() => src.dispose());

    test('排成多页，且纸张是固定尺寸（不随页变）', () {
      // 实测：样张排 32 页，纸恒为 420×630（PageSize.ebook）。这里只钉
      // 「不止一页」—— 页数是排版的结果，跟着字体与字号走，钉死数字会把
      // 排版改动的正常波动变成假红。
      expect(src.pageCount, greaterThan(1));
      final PageSize first = src.pageSizeAt(0);
      final PageSize second = src.pageSizeAt(1);
      expect(first, second, reason: '固定纸张：页码变了纸不能变');
      expect(first.width, greaterThan(0));
      expect(first.height, greaterThan(0));
    });

    test('同一页两次 render 的逻辑尺寸一致（倍率不改变页面尺寸）', () async {
      const PageStyle style = PageStyle(background: Color(0xFFFFFFFF));
      final PageContent once = await src.render(
        const RenderRequest(page: 3, scale: 1.0, style: style),
      );
      final PageContent twice = await src.render(
        const RenderRequest(page: 3, scale: 2.5, style: style),
      );
      expect(once, isA<VectorPage>(), reason: 'EPUB 走矢量页');
      expect(once.size, twice.size);
      expect(once.size, src.pageSizeAt(3));
    });
  });

  group('PagedPageView 组件', () {
    testWidgets('没渲好时是加载占位（画布在、内容为 null），渲好后出内容', (tester) async {
      final _FakeBook book = _FakeBook();
      final Completer<void> gate = Completer<void>();
      book.gate = gate;

      await _pump(tester, book, fit: PagedFit.fitWidth);
      expect(find.byType(BookPageCanvas), findsOneWidget);
      expect(
        tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNull,
        reason: '还没渲好：画布画骨架，不留空白',
      );
      expect(book.requests, hasLength(1));

      gate.complete();
      await tester.pumpAndSettle();
      final BookPageCanvas c = tester.widget<BookPageCanvas>(find.byType(BookPageCanvas));
      expect(c.content, isNotNull);
      expect(c.content!.size, _fakePage);
      expect(tester.takeException(), isNull);
    });

    testWidgets('尺寸 = 页面逻辑尺寸 × 适配倍率 × zoomMul，且逻辑尺寸不随倍率变', (tester) async {
      final _FakeBook book = _FakeBook();

      await _pump(tester, book, fit: PagedFit.fitWidth);
      await tester.pumpAndSettle();
      final Size fitWidth = tester.getSize(find.byType(BookPageCanvas));
      expect(fitWidth.width, closeTo(1000, 0.01), reason: '1000/900 × 900');
      expect(fitWidth.height, closeTo(1500, 0.01), reason: '1000/900 × 1350');

      await _pump(tester, book, fit: PagedFit.actual, zoomMul: 1.5);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(BookPageCanvas)), const Size(1350, 2025));
      expect(
        tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).size,
        _fakePage,
        reason: '放大只改变换：交出去的逻辑尺寸仍是纸的尺寸',
      );
    });

    testWidgets('无参数变化的重建不重发渲染；换页 / 换倍率才重发', (tester) async {
      final _FakeBook book = _FakeBook();
      await _pump(tester, book, fit: PagedFit.fitWidth);
      await tester.pumpAndSettle();
      expect(book.requests, hasLength(1));

      // 同一份参数重建一次：不该再发一次渲染请求（缓存归 BookSource）。
      await _pump(tester, book, fit: PagedFit.fitWidth);
      await tester.pumpAndSettle();
      expect(book.requests, hasLength(1), reason: '参数没变就不该重新发起');

      await _pump(tester, book, fit: PagedFit.fitWidth, pageIndex: 2);
      await tester.pumpAndSettle();
      expect(book.requests, hasLength(2));
      expect(book.requests.last.page, 2);

      await _pump(tester, book, fit: PagedFit.fitWidth, pageIndex: 2, zoomMul: 2.0);
      await tester.pumpAndSettle();
      expect(book.requests, hasLength(3), reason: '倍率变了要按新倍率重渲');
      expect(book.requests.last.page, 2);
      expect(
        book.requests.last.scale,
        closeTo(book.requests.first.scale * 2, 1e-6),
        reason: '渲染倍率跟着显示倍率走',
      );
    });

    testWidgets('渲染倍率带上物理像素比（位图页不糊的原因）', (tester) async {
      final _FakeBook book = _FakeBook();
      await _pump(tester, book, fit: PagedFit.fitWidth, dpr: 2.0);
      await tester.pumpAndSettle();
      expect(book.requests.single.scale, closeTo(1000 / 900 * 2.0, 1e-6));
    });

    testWidgets('页码是 1 基，可以关掉', (tester) async {
      final _FakeBook book = _FakeBook();
      await _pump(tester, book, fit: PagedFit.actual);
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);

      await _pump(tester, book, fit: PagedFit.actual, pageIndex: 4);
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(find.text('1'), findsNothing);

      await _pump(
        tester,
        book,
        fit: PagedFit.actual,
        pageIndex: 4,
        showPageNumber: false,
      );
      await tester.pumpAndSettle();
      expect(find.text('5'), findsNothing);
    });

    testWidgets('真 EPUB 也能画：内容到位、纸张对得上、不抛异常', (tester) async {
      const String asset = 'assets/books/sample-epub2.epub';
      final ByteData bytes = await rootBundle.load(asset);
      final Uint8List data =
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
      final EpubBookSource src = await EpubBookSource.openData(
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
      addTearDown(src.dispose);
      await src.layoutPrefix();

      // 用 actual 而不是 fitPage：见文件头，倍率一大就会被加载骨架的既存
      // 溢出绊倒，这个测试要验的是「真 EPUB 画得出来」，不是那条已知问题。
      await _pump(tester, src, fit: PagedFit.actual);
      await tester.pumpAndSettle();
      final BookPageCanvas c = tester.widget<BookPageCanvas>(find.byType(BookPageCanvas));
      expect(c.content, isNotNull);
      expect(c.size, src.pageSizeAt(0));
      expect(find.text('1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
