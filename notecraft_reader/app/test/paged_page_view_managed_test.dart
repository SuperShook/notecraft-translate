// Stage-7 widget tests: PagedPageView optional managedRenderer lease lifecycle.
// Controlled fake renderer returns REAL ManagedPageView objects backed by a
// real ManagedPageLedger<ui.Picture> and real ui.Picture (debugDisposed is a
// safe asserts-only diagnostic). No production switch/hybrid changes.
// Default null legacy path is regression-tested by old paged_* test files.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';

const Color _paper = Color(0xFFFFFFFF);
const Color _paper2 = Color(0xFFFFF4E0);
const Color _border = Color(0xFFE7E2D6);
const PageSize _fakePage = PageSize(900, 1350);

class _FakeBook implements BookSource {
  _FakeBook(this.label);
  final String label;
  int legacyRenderCalls = 0;

  @override
  String get title => 'fake-$label';
  @override
  String get author => 'a';
  @override
  String? get language => 'zh-CN';
  @override
  int get pageCount => 12;
  @override
  PageSize pageSizeAt(int index) => _fakePage;
  @override
  bool isReady(int index) => true;
  @override
  List<String> get warnings => const <String>[];
  @override
  Future<List<TocEntry>> outline() async => const <TocEntry>[];
  @override
  Future<String> textAt(int index) async => 'page $index';
  @override
  Future<PageContent> render(RenderRequest request) async {
    legacyRenderCalls++;
    throw StateError('legacy book.render must not run in managed path');
  }

  @override
  void dispose() {}
}

class _Req {
  _Req(this.page, this.scale, this.paper);
  final int page;
  final double scale;
  final ui.Color paper;
  final Completer<ManagedPageView> completer = Completer<ManagedPageView>();
}

class _FakeManagedRenderer implements EpubManagedPageRenderer {
  final List<_Req> requests = <_Req>[];
  final List<ui.Picture> retiredPictures = <ui.Picture>[];
  late final ManagedPageLedger<ui.Picture> ledger =
      ManagedPageLedger<ui.Picture>(onRetired: (ui.Picture p) {
    retiredPictures.add(p);
    p.dispose();
  });
  int _serial = 0;

  @override
  Future<ManagedPageView> renderPage({
    required int page,
    required double scale,
    required ui.Color paper,
  }) {
    final _Req r = _Req(page, scale, paper);
    requests.add(r);
    return r.completer.future;
  }

  @override
  Future<ManagedPreviewView?> renderPreviewPage({
    required int page,
    required ui.Color paper,
  }) async =>
      null;

  ManagedPageView complete(_Req r, {String? tag}) {
    expect(r.completer.isCompleted, isFalse);
    final int id = ++_serial;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 900, 1350),
        ui.Paint()..color = r.paper);
    canvas.drawRect(Rect.fromLTWH(50.0 + id * 10, 50, 120, 80),
        ui.Paint()..color = const Color(0xFF2266AA));
    final ui.Picture pic = rec.endRecording();
    final String key = 'fake#$id:${r.page}:${r.scale.toStringAsFixed(3)}:${r.paper.toARGB32()}';
    final ManagedPageRecord<ui.Picture> record =
        ledger.beginRecording(key).publish(pic);
    final ManagedDisplayLease<ui.Picture> lease =
        ledger.acquireDisplay(key)!;
    expect(identical(lease.record, record), isTrue);
    // Fake cache detaches its reusable cache root immediately: the returned
    // view lease is the sole ownership root (mirrors cache evicted page still
    // displayed by a view), so releasing the last lease retires the Picture.
    expect(ledger.evict(key), isTrue);
    final ManagedPageView view = ManagedPageView.forTesting(
      lease: lease,
      page: r.page,
      pageSize: _fakePage,
      buckets: const <int>[768],
      contentTag: tag ?? 'tag-${r.page}',
      cacheKey: key,
      cacheHit: false,
    );
    r.completer.complete(view);
    return view;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpManaged(
  WidgetTester tester, {
  required BookSource book,
  required _FakeManagedRenderer renderer,
  int pageIndex = 0,
  double zoomMul = 1.0,
  Color paper = _paper,
  bool showPageNumber = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1000, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: noteTheme(NoteTokens.light, Brightness.light),
    home: PagedPageView(
      book: book,
      pageIndex: pageIndex,
      fit: PagedFit.fitPage,
      zoomMul: zoomMul,
      margin: 0,
      paper: paper,
      border: _border,
      showPageNumber: showPageNumber,
      managedRenderer: renderer,
    ),
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('initial load owns one lease; same-param rebuild reuses Future/lease; dispose releases once and retires Picture', (tester) async {
    final _FakeBook book = _FakeBook('a');
    final _FakeManagedRenderer renderer = _FakeManagedRenderer();
    await _pumpManaged(tester, book: book, renderer: renderer);
    expect(renderer.requests.length, 1);
    expect(renderer.requests.single.page, 0);
    expect(find.byType(BookPageCanvas), findsOneWidget);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNull, reason: 'managed view not yet delivered: skeleton, no lease');
    expect(renderer.ledger.liveRecordCount, 0);

    final ManagedPageView v0 = renderer.complete(renderer.requests.single);
    expect(v0.record.displayLeaseCount, 1,
        reason: 'completed view already owns its lease; adoption transfers it to State');
    await tester.pump();
    expect(renderer.ledger.liveRecordCount, 1);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(v0.record.displayLeaseCount, 1);
    expect(v0.isReleased, isFalse);
    expect(v0.picture.debugDisposed, isFalse);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNotNull);
    final PageContent? c0 =
        tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content;

    // Rebuild same parameters (new widget instance, same State): no new request,
    // no extra lease, same displayed content/picture.
    await _pumpManaged(tester, book: book, renderer: renderer);
    await tester.pump();
    expect(renderer.requests.length, 1, reason: 'same params must reuse in-flight/completed Future');
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(v0.record.displayLeaseCount, 1);
    expect(identical(
            tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
            c0),
        isTrue);
    expect(book.legacyRenderCalls, 0, reason: 'managed path never calls old book.render');

    // Dispose State: display lease released exactly once, record retires,
    // real Picture disposed once.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(v0.isReleased, isTrue);
    expect(v0.record.displayLeaseCount, 0);
    expect(renderer.ledger.displayLeaseCount, 0);
    expect(renderer.ledger.liveRecordCount, 0);
    expect(renderer.ledger.retiredCount, 1);
    expect(renderer.retiredPictures.length, 1);
    expect(() => v0.picture, throwsStateError);
    expect(renderer.retiredPictures.single.debugDisposed, isTrue);
  });

  testWidgets('late Future after State dispose: view released immediately, not adopted, no setState/exception', (tester) async {
    final _FakeBook book = _FakeBook('late');
    final _FakeManagedRenderer renderer = _FakeManagedRenderer();
    await _pumpManaged(tester, book: book, renderer: renderer);
    expect(renderer.requests.length, 1);
    // Unmount while request is still pending.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(renderer.ledger.liveRecordCount, 0);
    // Complete after dispose: view must be released immediately.
    final ManagedPageView lateV = renderer.complete(renderer.requests.single);
    expect(lateV.record.displayLeaseCount, 1);
    await tester.pump();
    await tester.pump();
    expect(lateV.isReleased, isTrue);
    expect(lateV.record.displayLeaseCount, 0);
    expect(renderer.ledger.displayLeaseCount, 0);
    expect(renderer.ledger.liveRecordCount, 0);
    expect(renderer.ledger.retiredCount, 1);
    expect(renderer.retiredPictures.length, 1);
    expect(renderer.retiredPictures.single.debugDisposed, isTrue);
    expect(tester.takeException(), isNull,
        reason: 'stale completion after dispose must be swallowed, no setState');
  });

  testWidgets('page replacement: old view lease/Picture stay alive while new pending and until new frame painted; release old once after adoption', (tester) async {
    final _FakeBook book = _FakeBook('page');
    final _FakeManagedRenderer renderer = _FakeManagedRenderer();
    await _pumpManaged(tester, book: book, renderer: renderer);
    final ManagedPageView v0 = renderer.complete(renderer.requests.single);
    await tester.pump();
    expect(v0.record.displayLeaseCount, 1);
    expect(v0.picture.debugDisposed, isFalse);

    // Page 0 -> 1: new request starts, new future pending.
    await _pumpManaged(tester, book: book, renderer: renderer, pageIndex: 1);
    expect(renderer.requests.length, 2);
    expect(renderer.requests.last.page, 1);
    expect(renderer.ledger.displayLeaseCount, 1, reason: 'old lease still held, no new yet');
    expect(v0.isReleased, isFalse, reason: 'must not release old when starting replacement');
    expect(v0.picture.debugDisposed, isFalse);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNull, reason: 'different page: old page not reused as current content');

    // Complete new view but BEFORE pump: still not adopted, old still alive.
    final ManagedPageView v1 = renderer.complete(renderer.requests.last);
    expect(v0.isReleased, isFalse);
    expect(v0.picture.debugDisposed, isFalse);
    expect(v1.isReleased, isFalse);
    expect(renderer.ledger.displayLeaseCount, 2,
        reason: 'old v0 + completed v1 lease exist before adoption frame');

    // Observe at end of the frame that paints v1: old must still be alive at
    // that moment (our post-frame release runs after the observer).
    bool oldAliveAtEndOfPaintingFrame = false;
    tester.binding.addPostFrameCallback((_) {
      oldAliveAtEndOfPaintingFrame = !v0.isReleased && !v0.picture.debugDisposed;
    });
    await tester.pump();
    expect(oldAliveAtEndOfPaintingFrame, isTrue,
        reason: 'old lease/Picture must not be released before replacement frame paints');
    expect(v0.isReleased, isTrue, reason: 'released after replacement frame');
    expect(v0.record.displayLeaseCount, 0);
    expect(v0.record.isRetired, isTrue);
    expect(renderer.retiredPictures.length, 1);
    expect(renderer.retiredPictures.single.debugDisposed, isTrue);
    expect(v1.isReleased, isFalse);
    expect(v1.record.displayLeaseCount, 1);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(v1.picture.debugDisposed, isFalse);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNotNull);

    // Dispose releases current v1 once; v0 double release not repeated.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(v1.isReleased, isTrue);
    expect(renderer.ledger.displayLeaseCount, 0);
    expect(renderer.ledger.liveRecordCount, 0);
    expect(renderer.ledger.retiredCount, 2);
    expect(renderer.retiredPictures.length, 2);
  });

  testWidgets('zoom/paper/book changes trigger new requests; old same-page view remains displayed during zoom pending, released after new frame', (tester) async {
    final _FakeBook book1 = _FakeBook('b1');
    final _FakeBook book2 = _FakeBook('b2');
    final _FakeManagedRenderer renderer = _FakeManagedRenderer();
    await _pumpManaged(tester, book: book1, renderer: renderer);
    final ManagedPageView v0 = renderer.complete(renderer.requests.single);
    final ui.Picture p0 = v0.picture;
    await tester.pump();
    final PageContent? c0 =
        tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content;
    expect(c0, isNotNull);

    // Zoom change: same page/paper -> old content shown while new pending.
    await _pumpManaged(tester, book: book1, renderer: renderer, zoomMul: 1.2);
    expect(renderer.requests.length, 2);
    expect(renderer.requests.last.scale, greaterThan(renderer.requests.first.scale));
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNotNull);
    expect(v0.isReleased, isFalse);
    expect(v0.picture.debugDisposed, isFalse);
    final ManagedPageView v1 = renderer.complete(renderer.requests.last);
    final ui.Picture p1 = v1.picture;
    expect(v0.isReleased, isFalse, reason: 'not released before new frame');
    bool oldAliveAtFrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      oldAliveAtFrameEnd = !v0.isReleased && !p0.debugDisposed;
    });
    await tester.pump();
    expect(oldAliveAtFrameEnd, isTrue);
    expect(v0.isReleased, isTrue);
    expect(p0.debugDisposed, isTrue);
    expect(v1.isReleased, isFalse);
    expect(v1.record.displayLeaseCount, 1);

    // Paper change: new request; old not reused for display (theme may differ)
    // but lease stays alive until replacement frame.
    await _pumpManaged(tester, book: book1, renderer: renderer, zoomMul: 1.2, paper: _paper2);
    expect(renderer.requests.length, 3);
    expect(renderer.requests.last.paper, _paper2);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNull);
    expect(v1.isReleased, isFalse);
    expect(p1.debugDisposed, isFalse);
    final ManagedPageView v2 = renderer.complete(renderer.requests.last);
    final ui.Picture p2 = v2.picture;
    await tester.pump();
    expect(v1.isReleased, isTrue);
    expect(p1.debugDisposed, isTrue);
    expect(v2.isReleased, isFalse);
    expect(v2.record.displayLeaseCount, 1);
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content,
        isNotNull);

    // Book change triggers new request too.
    await _pumpManaged(tester, book: book2, renderer: renderer, zoomMul: 1.2, paper: _paper2);
    expect(renderer.requests.length, 4);
    expect(v2.isReleased, isFalse);
    final ManagedPageView v3 = renderer.complete(renderer.requests.last);
    final ui.Picture p3 = v3.picture;
    await tester.pump();
    expect(v2.isReleased, isTrue);
    expect(p2.debugDisposed, isTrue);
    expect(v3.isReleased, isFalse);
    expect(p3.debugDisposed, isFalse);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(renderer.retiredPictures.length, 3);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(v3.isReleased, isTrue);
    expect(p3.debugDisposed, isTrue);
    expect(renderer.ledger.displayLeaseCount, 0);
    expect(renderer.ledger.liveRecordCount, 0);
    expect(renderer.retiredPictures.length, 4);
  });

  testWidgets('rapid consecutive requests: stale completed views release immediately; active old held until final frame; no leaked leases', (tester) async {
    final _FakeBook book = _FakeBook('rapid');
    final _FakeManagedRenderer renderer = _FakeManagedRenderer();
    await _pumpManaged(tester, book: book, renderer: renderer);
    final ManagedPageView v0 = renderer.complete(renderer.requests.single);
    final ui.Picture p0 = v0.picture;
    await tester.pump();
    expect(renderer.ledger.displayLeaseCount, 1);

    // page0 -> page1 (req1 pending) -> page2 (req2 pending) before req1 completes.
    await _pumpManaged(tester, book: book, renderer: renderer, pageIndex: 1);
    expect(renderer.requests.length, 2);
    final _Req req1 = renderer.requests[1];
    await _pumpManaged(tester, book: book, renderer: renderer, pageIndex: 2);
    expect(renderer.requests.length, 3);
    final _Req req2 = renderer.requests[2];

    // v0 (old active) still not released while both new requests pending.
    expect(v0.isReleased, isFalse);
    expect(p0.debugDisposed, isFalse);

    // req1 completes stale (superseded): its view must be released right away,
    // never adopted/published, old v0 still active.
    final ManagedPageView v1 = renderer.complete(req1);
    await tester.pump();
    expect(v1.isReleased, isTrue, reason: 'stale completed view released immediately');
    expect(v1.record.displayLeaseCount, 0);
    expect(renderer.retiredPictures.length, 1);
    expect(renderer.retiredPictures.single.debugDisposed, isTrue);
    expect(v0.isReleased, isFalse, reason: 'v0 still old active until req2 adopted/painted');
    expect(p0.debugDisposed, isFalse);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(tester.takeException(), isNull, reason: 'stale request error is swallowed by FutureBuilder');

    // req2 completes current: adopt v2, hold v0 until frame paints v2.
    final ManagedPageView v2 = renderer.complete(req2);
    expect(v0.isReleased, isFalse);
    expect(v2.isReleased, isFalse);
    bool oldAliveAtFrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      oldAliveAtFrameEnd = !v0.isReleased && !p0.debugDisposed;
    });
    await tester.pump();
    expect(oldAliveAtFrameEnd, isTrue);
    expect(v0.isReleased, isTrue);
    expect(p0.debugDisposed, isTrue);
    expect(v2.isReleased, isFalse);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(renderer.ledger.liveRecordCount, 1);
    expect(renderer.ledger.retiredCount, 2);

    // Intermediate adopted view replaced before a next frame: both old views
    // released only after final view's frame, each exactly once.
    await _pumpManaged(tester, book: book, renderer: renderer, pageIndex: 3);
    final _Req req3 = renderer.requests.last;
    await _pumpManaged(tester, book: book, renderer: renderer, pageIndex: 4);
    final _Req req4 = renderer.requests.last;
    final ManagedPageView v3 = renderer.complete(req3); // adopted by microtask only if token current? token now req4 -> stale
    await tester.pump();
    expect(v3.isReleased, isTrue);
    final ManagedPageView v4 = renderer.complete(req4);
    await tester.pump();
    expect(v2.isReleased, isTrue, reason: 'old active released after v4 frame');
    expect(v4.isReleased, isFalse);
    expect(renderer.ledger.displayLeaseCount, 1);
    expect(renderer.ledger.liveRecordCount, 1);
    expect(renderer.retiredPictures.length, 4);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(v4.isReleased, isTrue);
    expect(renderer.ledger.displayLeaseCount, 0);
    expect(renderer.ledger.liveRecordCount, 0);
    expect(renderer.retiredPictures.length, 5);
    expect(tester.takeException(), isNull);
  });
}
