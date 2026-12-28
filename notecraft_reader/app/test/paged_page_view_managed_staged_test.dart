// Stage-10 controlled widget tests: PagedPageView managed mode two-stage
// display (128px preview placeholder -> HD replacement) with request tokens
// and post-frame lease retirement. Fake renderer returns real
// ManagedPreviewView/ManagedPageView backed by real ledgers + real ui.Picture.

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
    throw StateError('legacy book.render must not run in managed mode');
  }

  @override
  void dispose() {}
}

class _PReq {
  _PReq(this.page, this.paper);
  final int page;
  final ui.Color paper;
  final Completer<ManagedPreviewView?> c = Completer<ManagedPreviewView?>();
}

class _HReq {
  _HReq(this.page, this.scale, this.paper);
  final int page;
  final double scale;
  final ui.Color paper;
  final Completer<ManagedPageView> c = Completer<ManagedPageView>();
}

class _FakeStagedRenderer implements EpubManagedPageRenderer {
  final List<_PReq> previewRequests = <_PReq>[];
  final List<_HReq> hdRequests = <_HReq>[];
  final List<ui.Picture> retiredPreviewPictures = <ui.Picture>[];
  final List<ui.Picture> retiredHdPictures = <ui.Picture>[];

  late final ManagedPageLedger<ui.Picture> previewLedger =
      ManagedPageLedger<ui.Picture>(onRetired: (ui.Picture p) {
    retiredPreviewPictures.add(p);
    p.dispose();
  });
  late final ManagedPageLedger<ui.Picture> hdLedger =
      ManagedPageLedger<ui.Picture>(onRetired: (ui.Picture p) {
    retiredHdPictures.add(p);
    p.dispose();
  });
  int _serial = 0;

  ui.Picture _draw(ui.Color paper, int id) {
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 900, 1350),
        ui.Paint()..color = paper);
    canvas.drawRect(Rect.fromLTWH(40.0 + id * 8, 40, 160, 90),
        ui.Paint()..color = const Color(0xFF2266AA));
    return rec.endRecording();
  }

  @override
  Future<ManagedPageView> renderPage({
    required int page,
    required double scale,
    required ui.Color paper,
  }) {
    final _HReq r = _HReq(page, scale, paper);
    hdRequests.add(r);
    return r.c.future;
  }

  @override
  Future<ManagedPreviewView?> renderPreviewPage({
    required int page,
    required ui.Color paper,
  }) {
    final _PReq r = _PReq(page, paper);
    previewRequests.add(r);
    return r.c.future;
  }

  ManagedPreviewView completePreview(_PReq r, {String? tag}) {
    expect(r.c.isCompleted, isFalse);
    final int id = ++_serial;
    final ui.Picture pic = _draw(r.paper, id);
    final String key = 'preview#fake:$id:${r.page}:${r.paper.toARGB32()}';
    previewLedger.beginRecording(key).publish(pic);
    final ManagedDisplayLease<ui.Picture> lease =
        previewLedger.acquireDisplay(key)!;
    // Mirror real eager preview-PAGE policy: root stays cached while any view
    // displays it; last preview view release evicts this record's root/Picture.
    final ManagedPreviewView v = ManagedPreviewView.forTesting(
      lease: lease,
      page: r.page,
      pageSize: _fakePage,
      contentTag: kManagedPreviewContentTag,
      cacheKey: key,
      cacheHit: false,
      onDisplayLeaseReleased: (ManagedDisplayLease<ui.Picture> l) {
        if (l.record.displayLeaseCount == 0) previewLedger.evict(key);
      },
    );
    r.c.complete(v);
    return v;
  }

  void previewNull(_PReq r) => r.c.complete(null);
  void previewFail(_PReq r) => r.c.completeError(StateError('preview failed'));

  ManagedPageView completeHd(_HReq r) {
    expect(r.c.isCompleted, isFalse);
    final int id = ++_serial;
    final ui.Picture pic = _draw(r.paper, id);
    final String key = 'hd#fake:$id:${r.page}:${r.scale.toStringAsFixed(3)}:${r.paper.toARGB32()}';
    hdLedger.beginRecording(key).publish(pic);
    final ManagedDisplayLease<ui.Picture> lease = hdLedger.acquireDisplay(key)!;
    // Mirror real eager HD policy: the cache root stays until the last display
    // lease of this record is returned; only then the root is evicted and the
    // Picture retires. Other views' leases protect it (never force).
    final ManagedPageView v = ManagedPageView.forTesting(
      lease: lease,
      page: r.page,
      pageSize: _fakePage,
      buckets: const <int>[768],
      contentTag: 'hd-tag',
      cacheKey: key,
      cacheHit: false,
      onDisplayLeaseReleased: (ManagedDisplayLease<ui.Picture> l) {
        if (l.record.displayLeaseCount == 0) hdLedger.evict(key);
      },
    );
    r.c.complete(v);
    return v;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester, {
  required BookSource book,
  required _FakeStagedRenderer renderer,
  int pageIndex = 0,
  double zoomMul = 1.0,
  Color paper = _paper,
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
      showPageNumber: false,
      managedRenderer: renderer,
    ),
  ));
}

PageContent? _content(WidgetTester tester) =>
    tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).content;

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('preview arrives first: active preview lease1 while HD pending; HD replaces only after painted frame; preview lease released once post-frame; HD sole', (tester) async {
    final _FakeBook book = _FakeBook('a');
    final _FakeStagedRenderer r = _FakeStagedRenderer();
    await _pump(tester, book: book, renderer: r);
    expect(r.previewRequests.length, 1);
    expect(r.hdRequests.length, 1);
    expect(book.legacyRenderCalls, 0);
    expect(_content(tester), isNull);

    // Preview arrives first -> adopted, its own lease active; HD still pending.
    final ManagedPreviewView pv = r.completePreview(r.previewRequests[0]);
    final ui.Picture pvPic = pv.picture;
    expect(r.previewLedger.displayLeaseCount, 1, reason: 'completed preview holds its lease');
    await tester.pump();
    expect(r.previewLedger.displayLeaseCount, 1);
    expect(r.previewLedger.cachedCount, 1, reason: 'active preview page root cached');
    expect(pv.record.displayLeaseCount, 1);
    expect(pv.record.isRetired, isFalse);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(pvPic.debugDisposed, isFalse);
    final PageContent? previewContent = _content(tester);
    expect(previewContent, isNotNull, reason: 'preview full-page frame visible while HD pending');

    // HD completes, but before pump: preview still alive and displayed.
    final ManagedPageView hv = r.completeHd(r.hdRequests[0]);
    final ui.Picture hdPic = hv.picture;
    expect(pv.isReleased, isFalse);
    expect(pvPic.debugDisposed, isFalse);
    expect(r.previewLedger.displayLeaseCount, 1);
    expect(r.hdLedger.displayLeaseCount, 1, reason: 'completed HD holds its lease before adoption');
    expect(_content(tester), same(previewContent));

    // At the end of the replacement-paint frame, preview must still be alive
    // when our pre-registered observer runs (release callback is queued after).
    bool previewAliveAtReplacementFrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      previewAliveAtReplacementFrameEnd =
          !pv.isReleased && !pvPic.debugDisposed && !hv.isReleased;
    });
    await tester.pump();
    expect(previewAliveAtReplacementFrameEnd, isTrue);
    // After that frame: preview lease returned once -> eager preview-page root
    // eviction retires its Picture; HD is sole active/root.
    expect(pv.isReleased, isTrue);
    expect(pvPic.debugDisposed, isTrue);
    expect(pv.record.isRetired, isTrue);
    expect(r.retiredPreviewPictures.length, 1);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(r.previewLedger.cachedCount, 0,
        reason: 'staged preview record root reclaimed after HD replacement frame');
    expect(hv.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(r.hdLedger.cachedCount, 1, reason: 'current HD root stays while displayed');
    expect(r.retiredHdPictures, isEmpty);
    expect(hdPic.debugDisposed, isFalse);
    final PageContent? hdContent = _content(tester);
    expect(hdContent, isNotNull);
    expect(identical(hdContent, previewContent), isFalse,
        reason: 'HD replacement content replaced preview canvas content');
    expect(tester.takeException(), isNull);

    // Dispose releases HD sole lease once; no double dispose.
    await _unmount(tester);
    expect(hv.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(r.hdLedger.cachedCount, 0, reason: 'last HD view release eagerly evicts root');
    expect(r.retiredHdPictures.length, 1);
    expect(hdPic.debugDisposed, isTrue);
    expect(r.retiredHdPictures.single.debugDisposed, isTrue);
    expect(r.retiredPreviewPictures.length, 1);
  });

  testWidgets('HD arrives first: adopted immediately; late preview released immediately, never downgrades active HD', (tester) async {
    final _FakeBook book = _FakeBook('b');
    final _FakeStagedRenderer r = _FakeStagedRenderer();
    await _pump(tester, book: book, renderer: r);
    expect(r.previewRequests.length, 1);
    expect(r.hdRequests.length, 1);

    final ManagedPageView hv = r.completeHd(r.hdRequests[0]);
    final ui.Picture hdPic = hv.picture;
    await tester.pump();
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(hdPic.debugDisposed, isFalse);
    final PageContent? hdContent = _content(tester);
    expect(hdContent, isNotNull);
    expect(hv.isReleased, isFalse);

    // Late preview for the same request arrives after HD is displayed.
    final ManagedPreviewView pv = r.completePreview(r.previewRequests[0]);
    final ui.Picture pvPic = pv.picture;
    expect(pvPic.debugDisposed, isFalse);
    await tester.pump();
    expect(pv.isReleased, isTrue, reason: 'late preview released, not adopted');
    expect(pvPic.debugDisposed, isTrue);
    expect(r.retiredPreviewPictures.length, 1);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(hv.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(hdPic.debugDisposed, isFalse);
    expect(identical(_content(tester), hdContent), isTrue,
        reason: 'HD content remains displayed; no preview downgrade');
    expect(tester.takeException(), isNull);

    await _unmount(tester);
    expect(hv.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(r.retiredHdPictures.length, 1);
  });

  testWidgets('preview null or error never blocks HD display; no exceptions/leaks', (tester) async {
    for (final bool fail in <bool>[false, true]) {
      final _FakeBook book = _FakeBook('null$fail');
      final _FakeStagedRenderer r = _FakeStagedRenderer();
      await _pump(tester, book: book, renderer: r);
      if (fail) {
        r.previewFail(r.previewRequests[0]);
      } else {
        r.previewNull(r.previewRequests[0]);
      }
      await tester.pump();
      expect(_content(tester), isNull);
      expect(r.previewLedger.displayLeaseCount, 0);
      final ManagedPageView hv = r.completeHd(r.hdRequests[0]);
      await tester.pump();
      await tester.pump();
      expect(_content(tester), isNotNull);
      expect(r.hdLedger.displayLeaseCount, 1);
      expect(hv.isReleased, isFalse);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
      expect(hv.isReleased, isTrue);
      expect(r.hdLedger.displayLeaseCount, 0);
      expect(r.previewLedger.displayLeaseCount, 0);
      expect(r.retiredPreviewPictures, isEmpty);
    }
  });

  testWidgets('rapid page0→1→2: stale previews/HDs release immediately; old active held until new frame; preview2 replaced by HD2 post-frame; no leak', (tester) async {
    final _FakeBook book = _FakeBook('rapid');
    final _FakeStagedRenderer r = _FakeStagedRenderer();
    await _pump(tester, book: book, renderer: r);
    final ManagedPreviewView pv0 = r.completePreview(r.previewRequests[0]);
    final ui.Picture pv0Pic = pv0.picture;
    await tester.pump();
    expect(r.previewLedger.displayLeaseCount, 1);
    final _HReq h0 = r.hdRequests[0];

    await _pump(tester, book: book, renderer: r, pageIndex: 1);
    expect(r.previewRequests.length, 2);
    expect(r.hdRequests.length, 2);
    final _PReq p1 = r.previewRequests[1];
    final _HReq h1 = r.hdRequests[1];
    await _pump(tester, book: book, renderer: r, pageIndex: 2);
    expect(r.previewRequests.length, 3);
    expect(r.hdRequests.length, 3);
    final _PReq p2 = r.previewRequests[2];
    final _HReq h2 = r.hdRequests[2];

    // Old preview0 not reusable for page2 (content null) yet lease held.
    expect(_content(tester), isNull);
    expect(pv0.isReleased, isFalse);
    expect(pv0Pic.debugDisposed, isFalse);

    // Stale preview1 and stale HD0/HD1 all complete late -> release immediately.
    final ManagedPreviewView pv1 = r.completePreview(p1);
    final ui.Picture pv1Pic = pv1.picture;
    final ManagedPageView hd0 = r.completeHd(h0);
    final ui.Picture hd0Pic = hd0.picture;
    final ManagedPageView hd1 = r.completeHd(h1);
    final ui.Picture hd1Pic = hd1.picture;
    await tester.pump();
    expect(pv1.isReleased, isTrue);
    expect(pv1Pic.debugDisposed, isTrue);
    expect(hd0.isReleased, isTrue);
    expect(hd0Pic.debugDisposed, isTrue);
    expect(hd1.isReleased, isTrue);
    expect(hd1Pic.debugDisposed, isTrue);
    expect(r.previewLedger.displayLeaseCount, 1, reason: 'only old active pv0 remains');
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(pv0.isReleased, isFalse);
    expect(pv0Pic.debugDisposed, isFalse);
    expect(tester.takeException(), isNull);

    // Current preview2 arrives: adopt; frame paints it; old pv0 released after frame.
    final ManagedPreviewView pv2 = r.completePreview(p2);
    final ui.Picture pv2Pic = pv2.picture;
    expect(pv0.isReleased, isFalse, reason: 'old active not released before new frame');
    bool oldPv0AliveAtNewPreviewFrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      oldPv0AliveAtNewPreviewFrameEnd = !pv0.isReleased && !pv0Pic.debugDisposed;
    });
    await tester.pump();
    expect(oldPv0AliveAtNewPreviewFrameEnd, isTrue);
    expect(pv0.isReleased, isTrue);
    expect(pv0Pic.debugDisposed, isTrue);
    expect(pv2.isReleased, isFalse);
    expect(pv2Pic.debugDisposed, isFalse);
    expect(r.previewLedger.displayLeaseCount, 1);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(_content(tester), isNotNull);

    // Current HD2 arrives: replace preview2 after painted frame.
    final ManagedPageView hd2 = r.completeHd(h2);
    final ui.Picture hd2Pic = hd2.picture;
    bool pv2AliveAtHd2FrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      pv2AliveAtHd2FrameEnd = !pv2.isReleased && !pv2Pic.debugDisposed && !hd2.isReleased;
    });
    await tester.pump();
    expect(pv2AliveAtHd2FrameEnd, isTrue);
    expect(pv2.isReleased, isTrue);
    expect(pv2Pic.debugDisposed, isTrue);
    expect(hd2.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(hd2Pic.debugDisposed, isFalse);

    await _unmount(tester);
    expect(hd2.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(r.retiredHdPictures.length, 3, reason: 'stale hd0, stale hd1, active hd2');
    expect(r.retiredPreviewPictures.length, 3, reason: 'pv0,pv1,pv2');
  });

  testWidgets('same page zoom pending: old HD stays displayed; late/current preview never downgrades; new HD replaces after frame; old HD released once', (tester) async {
    final _FakeBook book = _FakeBook('zoom');
    final _FakeStagedRenderer r = _FakeStagedRenderer();
    await _pump(tester, book: book, renderer: r);
    final ManagedPageView hd0 = r.completeHd(r.hdRequests[0]);
    final ui.Picture hd0Pic = hd0.picture;
    await tester.pump();
    final PageContent? hd0Content = _content(tester);
    expect(hd0Content, isNotNull);
    // Complete old request's preview late: must be released (already HD active).
    final ManagedPreviewView pv0 = r.completePreview(r.previewRequests[0]);
    await tester.pump();
    expect(pv0.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 1);

    // Zoom change same page+paper -> new preview+HD requests start concurrently.
    await _pump(tester, book: book, renderer: r, zoomMul: 1.2);
    expect(r.previewRequests.length, 2);
    expect(r.hdRequests.length, 2);
    expect(r.hdRequests[1].scale, greaterThan(r.hdRequests[0].scale));
    // Old HD remains displayed/held while new HD pending.
    expect(hd0.isReleased, isFalse);
    expect(hd0Pic.debugDisposed, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(identical(_content(tester), hd0Content), isTrue,
        reason: 'same page/paper zoom pending keeps old HD content');

    // New preview arrives while old HD displayed -> released immediately, no downgrade.
    final ManagedPreviewView pv1 = r.completePreview(r.previewRequests[1]);
    final ui.Picture pv1Pic = pv1.picture;
    await tester.pump();
    expect(pv1.isReleased, isTrue, reason: 'preview must not replace displayed HD');
    expect(pv1Pic.debugDisposed, isTrue);
    expect(r.retiredPreviewPictures.length, 2);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(hd0.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(identical(_content(tester), hd0Content), isTrue);

    // New HD arrives: old HD stays alive at the replacement frame end, then released.
    final ManagedPageView hd1 = r.completeHd(r.hdRequests[1]);
    final ui.Picture hd1Pic = hd1.picture;
    expect(hd0.isReleased, isFalse);
    bool oldHdAliveAtFrameEnd = false;
    tester.binding.addPostFrameCallback((_) {
      oldHdAliveAtFrameEnd = !hd0.isReleased && !hd0Pic.debugDisposed;
    });
    await tester.pump();
    expect(oldHdAliveAtFrameEnd, isTrue);
    expect(hd0.isReleased, isTrue);
    expect(hd0Pic.debugDisposed, isTrue);
    expect(r.retiredHdPictures.length, 1);
    expect(hd1.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(hd1Pic.debugDisposed, isFalse);
    final PageContent? hd1Content = _content(tester);
    expect(hd1Content, isNotNull);
    expect(identical(hd1Content, hd0Content), isFalse);

    await _unmount(tester);
    expect(hd1.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(r.retiredHdPictures.length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paper and book changes: old root held until new frame; new preview/HD adopted; no stale reuse', (tester) async {
    final _FakeBook book1 = _FakeBook('paper');
    final _FakeBook book2 = _FakeBook('book2');
    final _FakeStagedRenderer r = _FakeStagedRenderer();
    await _pump(tester, book: book1, renderer: r);
    final ManagedPreviewView pv0 = r.completePreview(r.previewRequests[0]);
    final ui.Picture pv0Pic = pv0.picture;
    await tester.pump();
    expect(r.previewLedger.displayLeaseCount, 1);

    // Paper change -> new preview+HD; old paper content not reused but lease held.
    await _pump(tester, book: book1, renderer: r, paper: _paper2);
    expect(r.previewRequests.length, 2);
    expect(r.hdRequests.length, 2);
    expect(r.previewRequests.last.paper, _paper2);
    expect(_content(tester), isNull);
    expect(pv0.isReleased, isFalse);
    expect(pv0Pic.debugDisposed, isFalse);
    final ManagedPreviewView pv1 = r.completePreview(r.previewRequests[1]);
    final ui.Picture pv1Pic = pv1.picture;
    await tester.pump();
    expect(pv0.isReleased, isTrue);
    expect(pv0Pic.debugDisposed, isTrue);
    expect(pv1.isReleased, isFalse);
    expect(r.previewLedger.displayLeaseCount, 1);
    expect(_content(tester), isNotNull);

    // Book change -> new requests; old preview1 held until new HD frame adopted.
    await _pump(tester, book: book2, renderer: r, paper: _paper2);
    expect(r.previewRequests.length, 3);
    expect(r.hdRequests.length, 3);
    expect(_content(tester), isNull);
    expect(pv1.isReleased, isFalse);
    final ManagedPageView hd2 = r.completeHd(r.hdRequests[2]);
    await tester.pump();
    expect(pv1.isReleased, isTrue);
    expect(pv1Pic.debugDisposed, isTrue);
    expect(hd2.isReleased, isFalse);
    expect(r.hdLedger.displayLeaseCount, 1);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(_content(tester), isNotNull);

    await _unmount(tester);
    expect(hd2.isReleased, isTrue);
    expect(r.hdLedger.displayLeaseCount, 0);
    expect(r.previewLedger.displayLeaseCount, 0);
    expect(r.retiredPreviewPictures.length, 2);
    expect(r.retiredHdPictures.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unmount with pending preview+HD and with active preview+pending HD: late results released immediately, no setState/errors/leaks', (tester) async {
    // Phase 1: nothing adopted yet; both completers arrive after unmount.
    final _FakeBook book1 = _FakeBook('unmount1');
    final _FakeStagedRenderer r1 = _FakeStagedRenderer();
    await _pump(tester, book: book1, renderer: r1);
    final _PReq p1 = r1.previewRequests[0];
    final _HReq h1 = r1.hdRequests[0];
    await _unmount(tester);
    final ManagedPreviewView pvLate = r1.completePreview(p1);
    final ui.Picture pvLatePic = pvLate.picture;
    final ManagedPageView hdLate = r1.completeHd(h1);
    final ui.Picture hdLatePic = hdLate.picture;
    await tester.pump();
    await tester.pump();
    expect(pvLate.isReleased, isTrue);
    expect(pvLatePic.debugDisposed, isTrue);
    expect(hdLate.isReleased, isTrue);
    expect(hdLatePic.debugDisposed, isTrue);
    expect(r1.previewLedger.displayLeaseCount, 0);
    expect(r1.hdLedger.displayLeaseCount, 0);
    expect(r1.retiredPreviewPictures.length, 1);
    expect(r1.retiredHdPictures.length, 1);
    expect(tester.takeException(), isNull);

    // Phase 2: preview active, HD still pending; unmount immediately releases
    // active preview; late HD released on arrival.
    final _FakeBook book2 = _FakeBook('unmount2');
    final _FakeStagedRenderer r2 = _FakeStagedRenderer();
    await _pump(tester, book: book2, renderer: r2);
    final ManagedPreviewView pvActive = r2.completePreview(r2.previewRequests[0]);
    final ui.Picture pvActivePic = pvActive.picture;
    await tester.pump();
    expect(r2.previewLedger.displayLeaseCount, 1);
    final _HReq h2 = r2.hdRequests[0];
    await _unmount(tester);
    expect(pvActive.isReleased, isTrue);
    expect(pvActivePic.debugDisposed, isTrue);
    expect(r2.previewLedger.displayLeaseCount, 0);
    final ManagedPageView hdLate2 = r2.completeHd(h2);
    final ui.Picture hdLate2Pic = hdLate2.picture;
    await tester.pump();
    await tester.pump();
    expect(hdLate2.isReleased, isTrue);
    expect(hdLate2Pic.debugDisposed, isTrue);
    expect(r2.hdLedger.displayLeaseCount, 0);
    expect(r2.retiredHdPictures.length, 1);
    expect(r2.retiredPreviewPictures.length, 1);
    expect(tester.takeException(), isNull);
  });
}
