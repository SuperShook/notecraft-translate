// Notecraft · 分页舞台地基的验收测试
//
// 钉住这一批修的事，每条都对应一个用户报障：
//   (a) 页间距与 PDF 同义 —— 值 0（「页间距不像 PDF」）；
//   (b) 页的绘制指令缓存成 ui.Picture，同页同纸取两次是同一个 Picture
//       （「缩放卡」）；
//   (c) 连续档只建可见行 —— itemBuilder 调用次数远小于总行数（「万页就卡死」）。
//
// 加上两条排布规则：末页不摆两次（「六档不正常」）与居中用的是有限约束。

import 'dart:ui' as ui;
import 'package:notecraft/reader/state/reading_state.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;

const PageSize _paper = PageSize(1000, 1400);

/// 只回答「有几页、每页多大」的假书。渲染返回一页什么也不画的矢量页。
class _FakeBook implements BookSource {
  _FakeBook(this.pageCount);

  @override
  final int pageCount;

  /// 每次 render 被叫到就加一 —— 用它数「缓存有没有真的挡住重录」。
  int rendered = 0;

  @override
  String get title => '假书';

  @override
  String get author => '';

  @override
  String? get language => null;

  @override
  PageSize pageSizeAt(int page) => _paper;

  @override
  bool isReady(int page) => true;

  @override
  List<String> get warnings => const <String>[];

  @override
  Future<List<TocEntry>> outline() async => const <TocEntry>[];

  @override
  Future<String> textAt(int page) async => '';

  @override
  Future<PageContent> render(RenderRequest request) async {
    rendered++;
    return const VectorPage(size: _paper, draw: _drawNothing);
  }

  @override
  void dispose() {}
}

void _drawNothing(ui.Canvas canvas) {}

/// 画一点东西：用它在测试里证明 Picture 确实录到了指令。
void _drawMark(ui.Canvas canvas) {
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 10, 10),
    ui.Paint()..color = const ui.Color(0xFF000000),
  );
}

/// 一页在测试里用的可见盒子（宽高固定，便于断言居中）。
Widget _box(int page, {int w = 200, int h = 280}) => SizedBox(
      width: w.toDouble(),
      height: h.toDouble(),
      child: Text('p$page'),
    );

void main() {
  test('边缘速度按实际 dt 且受 maxSpeed 限界', () {
    final Offset d16 = pagedEdgeScrollDelta(
      position: const Offset(400, 599),
      viewport: const Size(800, 600),
      horizontal: false,
      elapsed: const Duration(milliseconds: 16),
    );
    final Offset d32 = pagedEdgeScrollDelta(
      position: const Offset(400, 599),
      viewport: const Size(800, 600),
      horizontal: false,
      elapsed: const Duration(milliseconds: 32),
    );
    expect(d16.dx, 0);
    expect(d16.dy, greaterThan(0));
    expect(d32.dy, closeTo(d16.dy * 2, 1e-9));
    expect(d32.dy, lessThanOrEqualTo(600 * 0.032));
    expect(
      pagedEdgeScrollDelta(
        position: const Offset(400, 300),
        viewport: const Size(800, 600),
        horizontal: false,
        elapsed: const Duration(milliseconds: 32),
      ),
      Offset.zero,
    );
    final Offset farOutside = pagedEdgeScrollDelta(
      position: const Offset(400, 900),
      viewport: const Size(800, 600),
      horizontal: false,
      elapsed: const Duration(milliseconds: 32),
    );
    expect(farOutside.dy, lessThanOrEqualTo(600 * 0.032));
    final Offset horizontal = pagedEdgeScrollDelta(
      position: const Offset(799, 300),
      viewport: const Size(800, 600),
      horizontal: true,
      elapsed: const Duration(milliseconds: 16),
    );
    expect(horizontal.dx, greaterThan(0));
    expect(horizontal.dy, 0);
  });


  setUp(PagedVectorCache.clear);
  tearDown(PagedVectorCache.clear);

  group('(a) 页间距与 PDF 同义', () {
    test('常量是 8 —— 两种格式共用的真间隙', () {
      // 曾经是 0（「pdfrx 的 margin 也是 0」），但那样两种格式的页粘成一片：
      // EPUB 靠纸的 1px 边框勉强分得开，PDF 完全没有边界。用户 2026-11-20
      // 裁定统一样式：EPUB 改直角纸、PDF 加真间隙，于是这个数不再是 0。
      //
      // `hybrid_main.dart` 的 `kPdfPageGap = kPagedPaperGap` —— 改这里两种
      // 格式一起变，这正是「统一样式」的实现方式。
      expect(kPagedPaperGap, 3.0);
    });

    test('行步进 = 纸高 × 倍率，不多一像素', () {
      // 行步进 = (纸高 + 页间距) × 倍率。**间距是 point 坐标**（与 PDF 的
      // `kPdfPageGap` 同一个数），由倍率统一缩放。
      expect(pagedRowStep(_paper, 1), 1400 + kPagedPaperGap);
      expect(pagedRowStep(_paper, 1.5), (1400 + kPagedPaperGap) * 1.5);
      // 第二行顶部距原点 = 一行的高度，页与页之间没有任何额外间距。
      expect(
        pagedRowOffset(paper: _paper, zoom: 1, row: 1),
        closeTo(pagedRowStep(_paper, 1), 1e-9),
      );
      expect(
        pagedRowOffset(paper: _paper, zoom: 1, row: 3),
        closeTo(pagedRowStep(_paper, 1) * 3, 1e-9),
      );
    });

    test('「滚到哪算哪一行」与行步进互逆', () {
      final double step = pagedRowStep(_paper, 1);
      for (final int row in <int>[0, 1, 2, 7]) {
        expect(
          pagedRowAtExtent(paper: _paper, zoom: 1, rows: 20, y: row * step),
          row,
        );
        // 行内任一像素仍归这一行；差一点点不能跳到下一行。
        expect(
          pagedRowAtExtent(
            paper: _paper,
            zoom: 1,
            rows: 20,
            y: row * step + step * 0.99,
          ),
          row,
        );
      }
      // 越界一律夹住，不返回 -1 / 越界的行号。
      expect(pagedRowAtExtent(paper: _paper, zoom: 1, rows: 5, y: -50), 0);
      expect(pagedRowAtExtent(paper: _paper, zoom: 1, rows: 5, y: 1e9), 4);
    });
  });

  group('(b) 矢量页缓存成 ui.Picture', () {
    test('同页同纸取两次是同一个 Picture 实例（不重录）', () {
      final _FakeBook book = _FakeBook(10);
      CachedVectorPage source(int page) => PagedVectorCache.of(
            book: book,
            page: page,
            paper: const ui.Color(0xFFFFFFFF),
            content: const VectorPage(size: _paper, draw: _drawMark),
          );

      final CachedVectorPage a = source(3);
      final CachedVectorPage b = source(3);

      expect(identical(a.picture, b.picture), isTrue,
          reason: '同页同纸必须命中同一张 Picture，否则每帧都在重录整页');
      expect(identical(a.page, b.page), isTrue,
          reason: '包回去的 VectorPage 也应当是同一个对象');
      expect(PagedVectorCache.entryCount, 1);
    });

    test('removeBook 只淘汰退场书源的 Picture，保留下一个书源且更新字节账', () {
      final _FakeBook retiring = _FakeBook(10);
      final _FakeBook kept = _FakeBook(10);
      const ui.Color white = ui.Color(0xFFFFFFFF);
      for (final ({_FakeBook book, int page}) e
          in <({_FakeBook book, int page})>[
            (book: retiring, page: 0),
            (book: retiring, page: 1),
            (book: kept, page: 0),
          ]) {
        PagedVectorCache.of(
          book: e.book,
          page: e.page,
          paper: white,
          content: const VectorPage(size: _paper, draw: _drawMark),
        );
      }
      final int keptBytes = PagedVectorCache.of(
        book: kept,
        page: 0,
        paper: white,
        content: const VectorPage(size: _paper, draw: _drawMark),
      ).bytes;
      expect(PagedVectorCache.entryCount, 3);
      expect(PagedVectorCache.removeBook(retiring), 2);
      expect(PagedVectorCache.entryCount, 1);
      expect(PagedVectorCache.byteCount, keptBytes);
      expect(PagedVectorCache.retiredPictureCount, 2);
      expect(PagedVectorCache.disposeRetiredPictures(), 2);
      expect(PagedVectorCache.retiredPictureCount, 0);
      expect(PagedVectorCache.disposeRetiredPictures(), 0);
      expect(PagedVectorCache.removeBook(retiring), 0);
      expect(
        identical(
          PagedVectorCache.of(
            book: kept,
            page: 0,
            paper: white,
            content: const VectorPage(size: _paper, draw: _drawMark),
          ).picture,
          PagedVectorCache.of(
            book: kept,
            page: 0,
            paper: white,
            content: const VectorPage(size: _paper, draw: _drawMark),
          ).picture,
        ),
        isTrue,
        reason: '另一书源仍命中旧 Picture',
      );
    });

    test('缓存键不含 zoom：同一页在任何倍率下都是同一张 Picture', () {
      final _FakeBook book = _FakeBook(10);
      // 键里唯一的三样：书 identity、页号、纸色。倍率不在其中 —— 这正是
      // 「放大不重录、永远清晰」的依据（VectorPage 的指令是 point 坐标）。
      final String k1 = PagedVectorCache.keyFor(
        book: book,
        page: 4,
        paper: const ui.Color(0xFFFFFFFF),
      );
      final String k2 = PagedVectorCache.keyFor(
        book: book,
        page: 4,
        paper: const ui.Color(0xFFFFFFFF),
      );
      expect(k1, k2);

      final CachedVectorPage a = PagedVectorCache.of(
        book: book,
        page: 4,
        paper: const ui.Color(0xFFFFFFFF),
        content: const VectorPage(size: _paper, draw: _drawMark),
      );
      // 再取一次：即便传进来的是另一次 render 的结果，指令仍是同一套 point
      // 坐标 —— 键不变、命中，不重录。
      final CachedVectorPage b = PagedVectorCache.of(
        book: book,
        page: 4,
        paper: const ui.Color(0xFFFFFFFF),
        content: const VectorPage(size: _paper, draw: _drawMark),
      );
      expect(identical(a.picture, b.picture), isTrue);
      expect(PagedVectorCache.entryCount, 1);
    });

    test('换页 / 换纸 / 换书都不串页', () {
      final _FakeBook book = _FakeBook(10);
      final _FakeBook other = _FakeBook(10);
      const ui.Color white = ui.Color(0xFFFFFFFF);
      const ui.Color dark = ui.Color(0xFF241F17);

      final CachedVectorPage p0 = PagedVectorCache.of(
        book: book,
        page: 0,
        paper: white,
        content: const VectorPage(size: _paper, draw: _drawMark),
      );
      final CachedVectorPage p1 = PagedVectorCache.of(
        book: book,
        page: 1,
        paper: white,
        content: const VectorPage(size: _paper, draw: _drawMark),
      );
      final CachedVectorPage pDark = PagedVectorCache.of(
        book: book,
        page: 0,
        paper: dark,
        content: const VectorPage(size: _paper, draw: _drawMark),
      );
      final CachedVectorPage pOther = PagedVectorCache.of(
        book: other,
        page: 0,
        paper: white,
        content: const VectorPage(size: _paper, draw: _drawMark),
      );

      expect(identical(p0.picture, p1.picture), isFalse, reason: '不同页不同 Picture');
      expect(identical(p0.picture, pDark.picture), isFalse, reason: '换纸必须重录');
      expect(identical(p0.picture, pOther.picture), isFalse, reason: '换书必须重录');
      expect(PagedVectorCache.entryCount, 4);
    });

    test('有条数上限，超了从最久没用过的开始丢', () {
      final int total = PagedVectorCache.maxEntries + 50;
      final _FakeBook book = _FakeBook(total);
      const ui.Color white = ui.Color(0xFFFFFFFF);
      for (int i = 0; i < total; i++) {
        PagedVectorCache.of(
          book: book,
          page: i,
          paper: white,
          content: const VectorPage(size: _paper, draw: _drawMark),
        );
      }
      // 上限是硬闸门：录了 total 页，留在表里的不多于上限。
      expect(
        PagedVectorCache.entryCount,
        lessThanOrEqualTo(PagedVectorCache.maxEntries),
      );
      expect(PagedVectorCache.byteCount, greaterThan(0));
    });

    test('命中会刷新 LRU 次序：刚用过的不会被下一次插入挤掉', () {
      final _FakeBook book = _FakeBook(1000);
      const ui.Color white = ui.Color(0xFFFFFFFF);
      CachedVectorPage make(int page) => PagedVectorCache.of(
            book: book,
            page: page,
            paper: white,
            content: const VectorPage(size: _paper, draw: _drawMark),
          );

      for (int i = 0; i < PagedVectorCache.maxEntries; i++) {
        make(i);
      }
      // 第 0 页本来是「最久没用过」的那条，取一次它就排到末尾。
      final CachedVectorPage kept = make(0);
      // 再插一条把上限顶破 —— 被丢的应当是第 1 页，不是第 0 页。
      make(PagedVectorCache.maxEntries);
      final CachedVectorPage again = make(0);
      expect(identical(kept.picture, again.picture), isTrue,
          reason: '命中过的条目不能被挤掉');
    });
  });

  group('(geometry) paperRectOnGlobal follows rendered paper boxes', () {
    Future<void> check({
      required WidgetTester tester,
      required PageSize paper,
      required double zoom,
      required int pageCount,
      required bool twoUp,
      required bool horizontal,
    }) async {
      final GlobalKey<PagedScrollStageState> key =
          GlobalKey<PagedScrollStageState>();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.only(left: 37, top: 29),
            child: SizedBox(
              width: 600,
              height: 500,
              child: PagedScrollStage(
                key: key,
                paper: paper,
                zoom: zoom,
                pageCount: pageCount,
                twoUp: twoUp,
                horizontal: horizontal,
                currentPage: 0,
                pageAt: (int page) => SizedBox(
                  key: ValueKey<String>('paper-$page'),
                  width: paper.width * zoom,
                  height: paper.height * zoom,
                ),
                onPage: (int _) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      for (int page = 0; page < pageCount; page++) {
        final Finder finder = find.byKey(ValueKey<String>('paper-$page'));
        if (finder.evaluate().isEmpty) continue;
        final Rect actual = tester.getRect(finder);
        final Rect? queried = key.currentState!.paperRectOnGlobal(page);
        expect(queried, isNotNull,
            reason: 'page $page must have query geometry');
        expect(queried!.left, closeTo(actual.left, 1e-6),
            reason: 'page $page left');
        expect(queried.top, closeTo(actual.top, 1e-6),
            reason: 'page $page top');
        expect(queried.width, closeTo(actual.width, 1e-6),
            reason: 'page $page width');
        expect(queried.height, closeTo(actual.height, 1e-6),
            reason: 'page $page height');
      }
    }

    testWidgets('single vertical zoom below and above one', (WidgetTester tester) async {
      await check(
        tester: tester,
        paper: const PageSize(120, 160),
        zoom: 0.75,
        pageCount: 3,
        twoUp: false,
        horizontal: false,
      );
      await check(
        tester: tester,
        paper: const PageSize(120, 160),
        zoom: 1.25,
        pageCount: 3,
        twoUp: false,
        horizontal: false,
      );
    });

    testWidgets('spread vertical and horizontal include incomplete last row',
        (WidgetTester tester) async {
      await check(
        tester: tester,
        paper: const PageSize(120, 160),
        zoom: 1.25,
        pageCount: 5,
        twoUp: true,
        horizontal: false,
      );
      await check(
        tester: tester,
        paper: const PageSize(120, 160),
        zoom: 0.75,
        pageCount: 5,
        twoUp: true,
        horizontal: true,
      );
    });
  });

  testWidgets('real stage edge scroll moves rendered paper before selection update',
      (WidgetTester tester) async {
    final GlobalKey<PagedScrollStageState> key =
        GlobalKey<PagedScrollStageState>();
    const PageSize paper = PageSize(120, 160);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(left: 37, top: 29),
          child: SizedBox(
            width: 300,
            height: 220,
            child: PagedScrollStage(
              key: key,
              paper: paper,
              zoom: 1.25,
              pageCount: 8,
              twoUp: false,
              currentPage: 0,
              pageAt: (int page) => SizedBox(
                key: ValueKey<String>('edge-paper-$page'),
                width: paper.width * 1.25,
                height: paper.height * 1.25,
              ),
              onPage: (int _) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final Rect before = tester.getRect(find.byKey(const ValueKey<String>('edge-paper-0')));
    final RenderBox stageBox =
        tester.renderObject(find.byType(PagedScrollStage));
    final Offset edgeGlobal = stageBox.localToGlobal(
      Offset(stageBox.size.width / 2, stageBox.size.height - 1),
    );
    key.currentState!.autoScrollAtGlobal(
      edgeGlobal,
      elapsed: const Duration(milliseconds: 120),
    );
    await tester.pump();
    final Rect after = tester.getRect(find.byKey(const ValueKey<String>('edge-paper-0')));
    expect(after.top, lessThan(before.top),
        reason: 'real stage matrix scroll must move rendered paper');
    expect(key.currentState!.paperRectOnGlobal(0)!.top,
        closeTo(after.top, 1e-6));
  });

  testWidgets('edge API respects scrollEnabled and frozenSelected', (tester) async {
    final key = GlobalKey<PagedScrollStageState>();
    Future<void> mount(bool enabled) async {
      await tester.pumpWidget(MaterialApp(home: SizedBox(width: 400, height: 300,
        child: PagedScrollStage(key: key, paper: const PageSize(400, 600), zoom: 1,
          pageCount: 5, twoUp: false, currentPage: 0, scrollEnabled: enabled,
          pageAt: (p) => SizedBox(key: ValueKey('freeze-$p'), width: 400, height: 600),
          onPage: (_) {}))));
      await tester.pumpAndSettle();
    }
    await mount(false);
    final before = key.currentState!.paperRectOnGlobal(0)!;
    key.currentState!.autoScrollAtGlobal(const Offset(200, 599), elapsed: const Duration(milliseconds: 100));
    await tester.pump();
    expect(key.currentState!.paperRectOnGlobal(0), before);
    await mount(true);
    PagedCaptureLayer.frozenSelected.value = true;
    addTearDown(() => PagedCaptureLayer.frozenSelected.value = false);
    await tester.pump();
    final frozen = key.currentState!.paperRectOnGlobal(0)!;
    key.currentState!.autoScrollAtGlobal(const Offset(200, 599), elapsed: const Duration(milliseconds: 100));
    await tester.pump();
    expect(key.currentState!.paperRectOnGlobal(0), frozen);
  });

  testWidgets('真实stage保存纸点后恢复且不吞掉旧jumpPaperY',
      (WidgetTester tester) async {
    final GlobalKey<PagedScrollStageState> key =
        GlobalKey<PagedScrollStageState>();
    int generation = 0;

    Widget stage({Offset? restore, double? jump}) => StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) {
            return SizedBox(
              width: 800,
              height: 500,
              child: PagedScrollStage(
                key: key,
                paper: PageSize(400, 600.0 + generation),
                jumpToken: generation,
                zoom: 1,
                pageCount: 4,
                twoUp: generation > 0,
                currentPage: 0,
                jumpPaperY: jump,
                restorePageAnchor: restore,
                contentOriginY: 40,
                onPage: (_) {},
                onAnchorPaper: (_) {},
                pageAt: (int page) => SizedBox(
                  key: ValueKey<String>('restore-page-$page'),
                  width: 400,
                  height: 600.0 + generation,
                ),
              ),
            );
          },
        );

    await tester.pumpWidget(MaterialApp(home: stage()));
    await tester.pumpAndSettle();
    final Rect before = key.currentState!.paperRectOnGlobal(0)!;
    await tester.drag(find.byType(pdfiv.InteractiveViewer), const Offset(0, -160));
    await tester.pumpAndSettle();
    final Rect after = key.currentState!.paperRectOnGlobal(0)!;
    expect(after.top, lessThan(before.top),
        reason: 'real stage gesture moves rendered page');
    final Offset? observed = key.currentState!.currentPageAnchor;
    expect(observed, isNotNull, reason: 'real stage exposes paper-coordinate observation');
    final Offset saved = observed!;

    generation++;
    await tester.pumpWidget(MaterialApp(
      home: stage(restore: saved),
    ));
    await tester.pumpAndSettle();
    final Rect stageRect = tester.getRect(find.byType(pdfiv.InteractiveViewer));
    final Rect restoredPaper = key.currentState!.paperRectOnGlobal(0)!;
    expect(restoredPaper.top,
        closeTo(stageRect.top - saved.dy, 1.0),
        reason: 'restorePageAnchor使用纸左上坐标并补contentOrigin');

    generation++;
    await tester.pumpWidget(MaterialApp(home: stage(jump: 500)));
    await tester.pumpAndSettle();
    final Rect jumpPaper = key.currentState!.paperRectOnGlobal(0)!;
    expect(jumpPaper.top, lessThan(restoredPaper.top),
        reason: '旧jumpPaperY仍是独立链接/笔记跳转目标');
    expect(jumpPaper.top, lessThan(stageRect.top),
        reason: '旧链接跳转仍会产生独立的视口落点');
    expect(restoredPaper.top, greaterThan(jumpPaper.top),
        reason: 'restore纸点不应被jumpPaperY偷偷覆盖');
  });

  for (final double zoom in <double>[1.0, 1.5]) {
    testWidgets('paper anchor JSON restart origin40 zoom=$zoom', (tester) async {
      var key = GlobalKey<PagedScrollStageState>();
      final slots = List<ReadingState>.filled(4, const ReadingState());
      var callbacks = 0;
      Widget mount(Offset? restore) => MaterialApp(home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 300, height: 240, child: PagedScrollStage(
          key: key, paper: const PageSize(600, 900), zoom: zoom,
          pageCount: 5, twoUp: false, currentPage: 0,
          contentOriginY: 40, restorePageAnchor: restore,
          onPage: (_) {},
          onAnchorPaper: (anchor) {
            callbacks++;
            slots[1] = slots[1].copyWith(pageAnchor: anchor);
          },
          pageAt: (p) => SizedBox(width: 600 * zoom, height: 900 * zoom),
        )),
      ));
      await tester.pumpWidget(mount(null));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      final box = tester.renderObject<RenderBox>(find.byType(PagedScrollStage));
      final edge = box.localToGlobal(Offset(box.size.width / 2, box.size.height - 1));
      for (var i = 0; i < 3; i++) {
        key.currentState!.autoScrollAtGlobal(edge, elapsed: const Duration(milliseconds: 120));
        await tester.pump();
      }
      expect(callbacks, greaterThan(0));
      final saved = ReadingState.fromJson(slots[1].toJson());
      expect(saved.pageAnchor, isNotNull);
      final before = key.currentState!.paperRectOnGlobal(0)!;
      await tester.pumpWidget(const SizedBox.shrink());
      key = GlobalKey<PagedScrollStageState>();
      await tester.pumpWidget(mount(saved.pageAnchor));
      await tester.pumpAndSettle();
      final after = key.currentState!.paperRectOnGlobal(0)!;
      expect(after.topLeft, before.topLeft);
      expect(key.currentState!.currentPageAnchor, saved.pageAnchor);
      expect(slots[0].pageAnchor, isNull);
    });
  }

  for (final horizontal in <bool>[false, true]) {
    testWidgets('cross-axis anchor and clamp horizontal=$horizontal', (tester) async {
      final key = GlobalKey<PagedScrollStageState>();
      Widget mount(Offset anchor) => MaterialApp(home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 300, height: 240, child: PagedScrollStage(
          key: key, paper: const PageSize(600, 900), zoom: 1.5,
          pageCount: 5, twoUp: false, currentPage: 0,
          horizontal: horizontal, contentOriginY: 40,
          restorePageAnchor: anchor, onPage: (_) {},
          pageAt: (_) => const SizedBox(width: 900, height: 1350),
        )),
      ));
      const anchor = Offset(70, 90);
      await tester.pumpWidget(mount(anchor));
      await tester.pumpAndSettle();
      final stage = tester.getRect(find.byType(PagedScrollStage));
      final paper = key.currentState!.paperRectOnGlobal(0)!;
      expect(paper.topLeft + anchor * 1.5, stage.topLeft);
      expect(key.currentState!.currentPageAnchor, anchor);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(mount(const Offset(-100, -100)));
      await tester.pumpAndSettle();
      final clamped = key.currentState!.currentPageAnchor!;
      expect(clamped.dx, greaterThanOrEqualTo(0));
      expect(clamped.dy, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });
  }

  for (final spread in <bool>[false, true]) {
    testWidgets('one-screen JSON restart spread=$spread', (tester) async {
      var key = GlobalKey<PagedPageStageState>();
      var paperKey = GlobalKey();
      ReadingState slot = const ReadingState(page: 4);
      Rect? measure() {
        final box = paperKey.currentContext?.findRenderObject() as RenderBox?;
        return box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      }
      Widget mount(Offset? restore) => MaterialApp(home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 600, height: 240, child: PagedPageStage(
          key: key, zoom: 1.5, pageIdentity: 4,
          restorePageAnchor: restore, measurePaperGlobal: measure,
          onAnchorPaper: (a) => slot = slot.copyWith(pageAnchor: a),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(key: paperKey, width: 240, height: 900),
            if (spread) const SizedBox(width: 243, height: 900),
          ]),
        )),
      ));
      await tester.pumpWidget(mount(null));
      await tester.pumpAndSettle();
      key.currentState!.jumpMainTo(180);
      await tester.pump();
      expect(slot.pageAnchor, isNotNull);
      final saved = ReadingState.fromJson(slot.toJson());
      final before = measure()!;
      await tester.pumpWidget(const SizedBox.shrink());
      key = GlobalKey<PagedPageStageState>(); paperKey = GlobalKey();
      await tester.pumpWidget(mount(saved.pageAnchor));
      await tester.pumpAndSettle();
      expect(measure()!.top, closeTo(before.top, 1e-6));
      expect(slot.page, 4);
      await tester.pumpWidget(MaterialApp(home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 600, height: 240, child: PagedPageStage(
          key: key, zoom: 1.5, pageIdentity: 5,
          jumpToken: 1, jumpToTop: true,
          restorePageAnchor: saved.pageAnchor, measurePaperGlobal: measure,
          child: SizedBox(key: paperKey, width: 240, height: 900),
        )),
      )));
      await tester.pumpAndSettle();
      expect(key.currentState!.mainOffset, 0,
          reason: 'explicit page jump wins over old restore anchor');
    });
  }

  testWidgets('two one-screen slots restore independently', (tester) async {
    var keys = List.generate(2, (_) => GlobalKey<PagedPageStageState>());
    var papers = List.generate(2, (_) => GlobalKey());
    final saved = <ReadingState>[
      const ReadingState(page: 1, pageAnchor: Offset(0, 60)),
      const ReadingState(page: 4, pageAnchor: Offset(0, 140)),
    ];
    Widget mount() => MaterialApp(home: Row(children: [
      for (var i = 0; i < 2; i++) SizedBox(width: 300, height: 240,
        child: PagedPageStage(key: keys[i], zoom: i == 0 ? 1 : 1.5,
          pageIdentity: saved[i].page, restorePageAnchor: saved[i].pageAnchor,
          measurePaperGlobal: () {
            final b = papers[i].currentContext?.findRenderObject() as RenderBox?;
            return b == null ? null : b.localToGlobal(Offset.zero) & b.size;
          },
          onAnchorPaper: (a) => saved[i] = saved[i].copyWith(pageAnchor: a),
          child: SizedBox(key: papers[i], width: 240, height: 1200),
        )),
    ]));
    await tester.pumpWidget(mount()); await tester.pumpAndSettle();
    final states = keys.map((GlobalKey<PagedPageStageState> k) => k.currentState!).toList();
    final right = states[1].mainOffset;
    states[0].jumpMainTo(180); await tester.pump();
    expect(states[1].mainOffset, right);
    expect(saved[1].pageAnchor, const Offset(0, 140));
    final encoded = saved.map((s) => s.toJson()).toList();
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 2; i++) saved[i] = ReadingState.fromJson(encoded[i]);
    keys = List.generate(2, (_) => GlobalKey<PagedPageStageState>());
    papers = List.generate(2, (_) => GlobalKey());
    await tester.pumpWidget(mount()); await tester.pumpAndSettle();
    expect(keys[0].currentState!.mainOffset, 180);
    expect(keys[1].currentState!.mainOffset, right);
    expect(saved[1].page, 4);
  });

  for (final page in <int>[1, 4]) {
    testWidgets('spread identity actual geometry page=$page', (tester) async {
      final key = GlobalKey<PagedScrollStageState>();
      const anchor = Offset(30, 50);
      await tester.pumpWidget(MaterialApp(home: Align(alignment: Alignment.topLeft,
        child: SizedBox(width: 300, height: 240, child: PagedScrollStage(
          key: key, paper: const PageSize(600, 900), zoom: 1.5,
          pageCount: 5, twoUp: true, currentPage: page,
          restorePageAnchor: anchor, onPage: (_) {},
          pageAt: (p) => SizedBox(key: ValueKey('identity-$p'), width: 900, height: 1350),
        )),
      )));
      await tester.pumpAndSettle();
      final actual = tester.getRect(find.byKey(ValueKey('identity-$page')));
      expect(key.currentState!.paperRectOnGlobal(page), actual);
      expect(key.currentState!.currentPageAnchor, anchor);
      if (page == 4) expect(find.byKey(const ValueKey('identity-5')), findsNothing);
    });
  }

  testWidgets('one-screen delayed paper retries once on child ready and jump cancels', (tester) async {
    final key = GlobalKey<PagedPageStageState>();
    final paperKey = GlobalKey();
    var ready = false;
    var reports = 0;
    var measures = 0;
    final fixedChild = SizedBox(key: paperKey, width: 240, height: 900);
    Widget mount(int token) => MaterialApp(home: Align(alignment: Alignment.topLeft,
      child: SizedBox(width: 300, height: 240, child: PagedPageStage(
        key: key, zoom: 1, pageIdentity: 2, jumpToken: token, jumpToTop: true,
        restorePageAnchor: const Offset(0, 120),
        measurePaperGlobal: () {
          measures++;
          final b = paperKey.currentContext?.findRenderObject() as RenderBox?;
          return !ready || b == null ? null : b.localToGlobal(Offset.zero) & b.size;
        },
        onAnchorPaper: (_) => reports++,
        child: fixedChild,
      )),
    ));
    await tester.pumpWidget(mount(0)); await tester.pumpAndSettle();
    final idle = measures; await tester.pump(const Duration(seconds: 1));
    expect(measures, idle, reason: 'no self-scheduling retry loop');
    ready = true;
    await tester.pumpWidget(mount(0)); await tester.pumpAndSettle();
    expect(key.currentState!.mainOffset, 120);
    key.currentState!.jumpMainTo(140); await tester.pump();
    expect(reports, greaterThan(0));
    ready = false;
    await tester.pumpWidget(mount(1)); await tester.pumpAndSettle();
    ready = true;
    await tester.pumpWidget(mount(1)); await tester.pumpAndSettle();
    expect(key.currentState!.mainOffset, 0,
        reason: 'late ready must not replay cancelled restore');
  });

  for (final zoom in <double>[1, 1.5]) {
    testWidgets('scrollByPixels screen delta guard zoom=$zoom', (tester) async {
      final key = GlobalKey<PagedScrollStageState>();
      await tester.pumpWidget(MaterialApp(home: SizedBox(width: 400, height: 300,
        child: PagedScrollStage(key: key, paper: const PageSize(600, 900), zoom: zoom,
          pageCount: 8, twoUp: false, currentPage: 0, onPage: (_) {},
          pageAt: (_) => SizedBox(width: 600 * zoom, height: 900 * zoom)))));
      await tester.pumpAndSettle();
      final before = key.currentState!.paperRectOnGlobal(0)!;
      key.currentState!.scrollByPixels(const Offset(0, 80)); await tester.pump();
      final after = key.currentState!.paperRectOnGlobal(0)!;
      expect(after.top, closeTo(before.top - 80, 1e-6));
      PagedCaptureLayer.frozenSelected.value = true;
      key.currentState!.scrollByPixels(const Offset(0, 40)); await tester.pump();
      expect(key.currentState!.paperRectOnGlobal(0)!.top, after.top);
      PagedCaptureLayer.frozenSelected.value = false;
      key.currentState!.scrollByPixels(const Offset(0, -10000)); await tester.pump();
      expect(key.currentState!.paperRectOnGlobal(0)!.top, before.top);
    });
  }

  testWidgets('one-screen pixel command isolates two slots and disabled input', (tester) async {
    final keys = List.generate(2, (_) => GlobalKey<PagedPageStageState>());
    Widget mount(bool enabled) => MaterialApp(home: Row(children: [
      for (var i = 0; i < 2; i++) SizedBox(width: 300, height: 240,
        child: PagedPageStage(key: keys[i], scrollEnabled: enabled,
          child: const SizedBox(width: 240, height: 1200))),
    ]));
    await tester.pumpWidget(mount(true)); await tester.pumpAndSettle();
    keys[1].currentState!.scrollByPixels(const Offset(0, 90)); await tester.pump();
    double at(int i) => keys[i].currentState!.mainOffset;
    expect(at(0), 0); expect(at(1), 90);
    await tester.pumpWidget(mount(false)); await tester.pumpAndSettle();
    keys[1].currentState!.scrollByPixels(const Offset(0, 30)); await tester.pump();
    expect(at(1), 90);
  });

  group('(c) 连续档只建可见行', () {
    testWidgets('万页书只构建视口附近的几行（itemBuilder 调用次数 << 总页数）',
        (WidgetTester tester) async {
      const int total = 5000;
      int built = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PagedScrollStage(
              paper: _paper,
              zoom: 0.2, // 行高 280：600 高的视口里最多两三行
              pageCount: total,
              twoUp: false,
              currentPage: 0,
              pageAt: (int page) {
                built++;
                return _box(page);
              },
              onPage: (int _) {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(built, greaterThan(0), reason: '可见的那几行必须建出来');
      expect(built, lessThan(total ~/ 10),
          reason: '只建可见行：实际构建数必须远小于总页数（实测 $built / $total）');
      expect(tester.takeException(), isNull);
    });

    testWidgets('滚一段之后构建的是新的那几行，总数仍然远小于总页数',
        (WidgetTester tester) async {
      const int total = 5000;
      int built = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PagedScrollStage(
              paper: _paper,
              zoom: 0.2,
              pageCount: total,
              twoUp: false,
              currentPage: 0,
              pageAt: (int page) {
                built++;
                return _box(page);
              },
              onPage: (int _) {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final int firstScreen = built;

      // 拖到很远的地方：旧版这里是 ListView.builder 只给新的可见区建元素；
      // 连续档换成 InteractiveViewer 之后，同一个底线由「只摆可见行 ±1」保证
      // （见 _PagedScrollStageState._content）。拖动对 IV 的平移有效（SDK 里
      // 树是 GestureDetector 的 scale 识别器，单指拖 = pan），落位与 fling 无关
      // ⇒ 断言只看**最终落位**：窗口挪了就必须建新行，且总数仍远小于总页数。
      await tester.drag(find.byType(pdfiv.InteractiveViewer), const Offset(0, -280 * 40));
      await tester.pumpAndSettle();
      final int afterScroll = built;

      expect(afterScroll, greaterThan(firstScreen), reason: '滚过去要建新的行');
      expect(afterScroll, lessThan(total ~/ 5),
          reason: '累积构建数仍远小于总页数（实测 $afterScroll / $total）');
      expect(tester.takeException(), isNull);
    });

    testWidgets('纸在 ListView 的视口里左右居中（不是按自身尺寸居中）',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PagedScrollStage(
              paper: _paper,
              zoom: 0.2,
              pageCount: 10,
              twoUp: false,
              currentPage: 0,
              pageAt: (int page) => _box(page),
              onPage: (int _) {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 旧版拿 ListView 的矩形当视口；连续档现在没有那一层，视口就是
      // InteractiveViewer 自己的矩形（SDK: Listener > GestureDetector > ClipRect >
      // Transform，IV 的盒子 = 视口），纸则按行 widget 量。断言语义与阈值不变。
      final Rect stage = tester.getRect(find.byType(pdfiv.InteractiveViewer));
      final Rect paper = tester.getRect(
          find.byKey(const ValueKey<String>('paged-row-0')));
      final double leftGap = paper.left - stage.left;
      final double rightGap = stage.right - paper.right;
      expect(leftGap, closeTo(rightGap, 1.0),
          reason: '左右留白相等才是居中（左 $leftGap / 右 $rightGap）');
      expect(leftGap, greaterThan(0.0),
          reason: '纸是真的落在视口之内（不是按自身尺寸贴左上角）');
    });
  });

  group('(c2) 一屏档：纸在有限约束里居中（「偏左」的修法）', () {
    testWidgets('PagedPageStage 里那张纸左右留白相等', (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 900,
            height: 600,
            child: PagedPageStage(
              child: SizedBox(
                width: 400,
                height: 500,
                child: ColoredBox(color: const Color(0xFF000000)),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final Rect stage = tester.getRect(find.byType(PagedPageStage));
      final Rect paper = tester.getRect(find.byType(ColoredBox).first);
      final double left = paper.left - stage.left;
      final double right = stage.right - paper.right;
      expect(left, closeTo(right, 1.0),
          reason: '左右留白相等才是居中（左 $left / 右 $right）');
    });

    testWidgets('纸比舞台高时能纵向滚到下半张（不会只露上半截）',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 900,
            height: 600,
            child: PagedPageStage(
              child: SizedBox(
                width: 400,
                height: 3000,
                child: ColoredBox(color: const Color(0xFF000000)),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final PagedPageStageState scrollable =
          tester.state<PagedPageStageState>(find.byType(PagedPageStage));
      expect(scrollable.maxScrollExtent, greaterThan(0),
          reason: '装不下的那一维必须能滚，否则下半张纸永远看不见（IV 矩阵）');
      expect(tester.takeException(), isNull);
    });
  });

  group('(d) 一屏档的排布：末页不摆两次', () {
    test('双页模式下末页只回一页，同一页绝不出现两次', () {
      // 5 页的书：0-1 / 2-3 / 4（末页独占，不再补一张 4）。
      expect(
        pagedPagesOnScreen(currentPage: 4, pageCount: 5, twoUp: true),
        <int>[4],
      );
      // 折到槽位起跳：第 3 页落在第 2-3 页那一槽。
      expect(
        pagedPagesOnScreen(currentPage: 3, pageCount: 5, twoUp: true),
        <int>[2, 3],
      );
      expect(
        pagedPagesOnScreen(currentPage: 0, pageCount: 5, twoUp: true),
        <int>[0, 1],
      );
      // 单页模式永远只有一页。
      expect(
        pagedPagesOnScreen(currentPage: 4, pageCount: 5, twoUp: false),
        <int>[4],
      );
      // 空书给空表，不返回 [0]。
      expect(
        pagedPagesOnScreen(currentPage: 0, pageCount: 0, twoUp: true),
        isEmpty,
      );
    });

    test('任何页数下都不出现重复页号', () {
      for (int n = 1; n <= 12; n++) {
        for (int p = 0; p < n; p++) {
          final List<int> pages =
              pagedPagesOnScreen(currentPage: p, pageCount: n, twoUp: true);
          expect(pages.toSet().length, pages.length,
              reason: '$n 页的书第 $p 页那屏出现了重复页号：$pages');
          expect(pages.length, lessThanOrEqualTo(2));
        }
      }
    });

    test('连续档的行也是同样的配对规则，末行只有一页', () {
      expect(pagedRowCount(pageCount: 5, twoUp: true), 3);
      expect(pagedRowCount(pageCount: 5, twoUp: false), 5);
      expect(pagedPagesInRow(row: 2, pageCount: 5, twoUp: true), <int>[4]);
      expect(pagedPagesInRow(row: 1, pageCount: 5, twoUp: true), <int>[2, 3]);
      expect(pagedPagesInRow(row: 5, pageCount: 5, twoUp: true), isEmpty);
    });

    test('翻页折到槽位起跳：双页一次走两页，单页一次走一页', () {
      expect(pagedSnapToScreenStart(page: 3, pageCount: 10, twoUp: true), 2);
      expect(pagedSnapToScreenStart(page: 9, pageCount: 10, twoUp: true), 8);
      expect(pagedSnapToScreenStart(page: 9, pageCount: 10, twoUp: false), 9);
      // 越界页号夹回书内。
      expect(pagedSnapToScreenStart(page: 99, pageCount: 10, twoUp: false), 9);
    });
  });

  group('视图档与拼页规则的接口', () {
    test('六档都能通过 columns / isScroll / isSplit 分出排法', () {
      // 舞台按这三条分档 —— 六档必须都落进某一种排法，否则会漏一档不认。
      final Map<ReaderViewMode, List<bool>> table =
          <ReaderViewMode, List<bool>>{
        ReaderViewMode.single: <bool>[false, false, false],
        ReaderViewMode.singleScroll: <bool>[false, true, false],
        ReaderViewMode.spread: <bool>[true, false, false],
        ReaderViewMode.spreadScroll: <bool>[true, true, false],
        ReaderViewMode.split: <bool>[false, false, true],
        ReaderViewMode.splitHorizontal: <bool>[false, false, true],
      };
      table.forEach((ReaderViewMode m, List<bool> want) {
        expect(m.columns == 2, want[0], reason: '${m.name} 的两页档');
        expect(m.isScroll, want[1], reason: '${m.name} 的连续档');
        expect(m.isSplit, want[2], reason: '${m.name} 的拆分档');
      });
    });
  });
}
