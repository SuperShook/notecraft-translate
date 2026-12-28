// Stage-15 focused real-widget tests: two real PagedPageView widgets sharing
// one real EpubManagedPageRenderer.forSource on real-fogg layout (real codec/
// ui.Image/ui.Picture). Verifies multi-view shared HD record/lease protection,
// eager last-lease reclaim, independent pages, and real zoom bucket transition.
// No real prefs/process/UI automation.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_image_store.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';

const ui.Color _paper = Color(0xFFFFFFFF);
const Color _paperUi = _paper;
const Color _border = Color(0xFFE7E2D6);

Future<EpubBookSource> _openFogg(WidgetTester tester) async {
  final EpubBookSource? s = await tester.runAsync(() async {
    final EpubBookSource src = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: const LayoutColors(
        text: ui.Color(0xFF000000),
        muted: ui.Color(0xFF666666),
        link: ui.Color(0xFF0000FF),
        codeBackground: ui.Color(0xFFEEEEEE),
        rule: ui.Color(0xFFCCCCCC),
        quoteBar: ui.Color(0xFF999999),
      ),
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await src.layoutAll();
    return src;
  });
  return s!;
}

List<int> _imagePages(EpubBookSource src) {
  final List<int> pages = <int>[];
  for (int p = 0; p < src.pageCount; p++) {
    final LaidOutPage? pg = src.laidOutAt(p);
    if (pg != null && pg.items.whereType<ImageItem>().isNotEmpty) pages.add(p);
  }
  return pages;
}

Future<void> _settle(WidgetTester tester, bool Function() done,
    {int max = 220, String label = 'condition'}) async {
  for (int i = 0; i < max; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
    if (done()) return;
  }
  fail('Timed out waiting for $label');
}

List<BookPageCanvas> _canvases(WidgetTester tester) =>
    tester.widgetList<BookPageCanvas>(find.byType(BookPageCanvas)).toList();

Future<Uint8List> _rasterizePicture(
    ui.Picture picture, PageSize size, ui.Color bg) async {
  final int w = size.width.round();
  final int h = size.height.round();
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = bg);
  canvas.drawPicture(picture);
  final ui.Picture frame = rec.endRecording();
  final ui.Image img = await frame.toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  frame.dispose();
  return bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
}

Widget _pane(String id, int page, EpubBookSource source,
        EpubManagedPageRenderer renderer, double scale) =>
    PagedPageView(
      key: ValueKey<String>('view-$id'),
      book: source,
      pageIndex: page,
      fit: PagedFit.fitPage,
      zoomMul: 1.0,
      margin: 0,
      paper: _paperUi,
      border: _border,
      showPageNumber: false,
      scaleOverride: scale,
      sizeToContent: true,
      managedRenderer: renderer,
    );

Widget _app(Widget home) => MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      home: home,
    );

Future<void> _pumpSamePage(WidgetTester tester, EpubBookSource source,
    EpubManagedPageRenderer r, int page,
    {required bool showA, required double scale}) async {
  final Widget viewA = SizedBox(
      key: const ValueKey<String>('slot-A'),
      child: _pane('A', page, source, r, scale));
  final Widget viewB = SizedBox(
      key: const ValueKey<String>('slot-B'),
      child: _pane('B', page, source, r, scale));
  await tester.pumpWidget(_app(SingleChildScrollView(
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      if (showA) viewA,
      viewB,
    ]),
  )));
}

Future<void> _pumpTwoPages(WidgetTester tester, EpubBookSource source,
    EpubManagedPageRenderer r, int pageA, int pageB,
    {required bool showA}) async {
  final Widget viewA = SizedBox(
      key: const ValueKey<String>('slot-A'),
      child: _pane('A', pageA, source, r, 0.7));
  final Widget viewB = SizedBox(
      key: const ValueKey<String>('slot-B'),
      child: _pane('B', pageB, source, r, 0.7));
  await tester.pumpWidget(_app(SingleChildScrollView(
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      if (showA) viewA,
      viewB,
    ]),
  )));
}

Future<void> _pumpScales(WidgetTester tester, EpubBookSource source,
    EpubManagedPageRenderer r, int page,
    {required bool showA, required double scaleA, required double scaleB}) async {
  final Widget viewA = _pane('A', page, source, r, scaleA);
  final Widget viewB = _pane('B', page, source, r, scaleB);
  await tester.pumpWidget(_app(SingleChildScrollView(
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      if (showA) viewA,
      viewB,
    ]),
  )));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('same real fogg illustrated page in two real PagedPageViews sharing one renderer: lease2 protects HD record; first unmount keeps root/B paint; last unmount eager reclaims Picture/HD images', (tester) async {
    final EpubBookSource source = await _openFogg(tester);
    addTearDown(source.dispose);
    final List<int> imgs = _imagePages(source);
    expect(imgs, isNotEmpty);
    final int page = imgs.first;
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    addTearDown(r.dispose);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(2200, 1000);
    addTearDown(tester.view.reset);
    await _pumpSamePage(tester, source, r, page, showA: true, scale: 0.7);
    await _settle(
        tester,
        () =>
            _canvases(tester).length == 2 &&
            _canvases(tester).every((BookPageCanvas c) => c.content != null) &&
            r.cache.publishedPictures == 1 &&
            r.cache.cachedCount == 1 &&
            r.cache.ledger.displayLeaseCount == 2 &&
            r.previewCache.ledger.displayLeaseCount == 0,
        label: 'both real views HD adopted');
    final List<BookPageCanvas> both = _canvases(tester);
    expect(both.length, 2);
    expect(both[0].content, isNotNull);
    expect(both[1].content, isNotNull);
    expect(tester.takeException(), isNull);
    final ManagedPageRecord<ui.Picture> rec = r.cache.ledger.liveRecords.single;
    final ui.Picture picture = rec.payload;
    final int tickets = rec.recordingTicketCount;
    expect(tickets, greaterThanOrEqualTo(1));
    expect(rec.displayLeaseCount, 2);
    expect(rec.isRetired, isFalse);
    expect(rec.isCacheOwned, isTrue);
    expect(r.cache.publishedPictures, 1);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.retiredPictures, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(r.cache.ledger.displayLeaseCount, 2);
    expect(r.store.borrowCount, 0);
    expect(r.store.pictureRefCount, tickets);
    expect(r.store.liveEntries, 1, reason: 'one unique image doc on this page');
    expect(r.store.readyEntries, 1);
    expect(r.store.readyBytes, greaterThan(0));
    expect(r.store.resourcesDisposed, 0);
    expect(picture.debugDisposed, isFalse);
    expect(r.previewCache.ledger.displayLeaseCount, 0,
        reason: 'both views replaced preview by HD');
    final Uint8List beforeBytes = (await tester.runAsync(() =>
        _rasterizePicture(picture, source.pageSizeAt(page), _paper)))!;
    expect(beforeBytes.length, source.pageSizeAt(page).width.round() * source.pageSizeAt(page).height.round() * 4);

    // Destroy A only (B keeps its keyed State/lease): shared root must remain.
    await _pumpSamePage(tester, source, r, page, showA: false, scale: 0.7);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('slot-A')), findsNothing);
    expect(find.byKey(const ValueKey<String>('slot-B')), findsOneWidget);
    expect(_canvases(tester).length, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(rec.displayLeaseCount, 1);
    expect(rec.isRetired, isFalse);
    expect(rec.isCacheOwned, isTrue);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.retiredPictures, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(picture.debugDisposed, isFalse);
    expect(r.store.borrowCount, 0);
    expect(r.store.pictureRefCount, tickets);
    expect(r.store.liveEntries, 1);
    expect(r.store.readyEntries, 1);
    expect(r.store.readyBytes, greaterThan(0));
    expect(r.store.resourcesDisposed, 0);
    final PageContent? bContent = _canvases(tester).single.content;
    expect(bContent, isNotNull, reason: 'B still displays shared HD page after A unmounted');

    // Force B to rebuild (same State): still reads same live managed content/Picture.
    await _pumpSamePage(tester, source, r, page, showA: false, scale: 0.7);
    await tester.pump();
    expect(identical(_canvases(tester).single.content, bContent), isTrue);
    expect(rec.displayLeaseCount, 1);
    expect(r.cache.publishedPictures, 1, reason: 'rebuild does not re-record');
    expect(picture.debugDisposed, isFalse);
    final Uint8List afterABytes = (await tester.runAsync(() =>
        _rasterizePicture(picture, source.pageSizeAt(page), _paper)))!;
    // Picture still paints the same full page bytes after A is gone/rebuild.
    int diff = 0;
    for (int i = 0; i < beforeBytes.length; i++) {
      if (beforeBytes[i] != afterABytes[i]) diff++;
    }
    expect(diff, 0, reason: 'shared HD Picture still paints identical frame for B');
    expect(tester.takeException(), isNull);

    // Destroy B (last lease): eager eviction retires Picture and HD images.
    await tester.pumpWidget(_app(const SizedBox()));
    await tester.pump();
    expect(_canvases(tester), isEmpty);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(rec.displayLeaseCount, 0);
    expect(rec.isRetired, isTrue);
    expect(rec.isCacheOwned, isFalse);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.liveRecordCount, 0);
    expect(r.cache.retiredPictures, 1);
    expect(r.cache.eagerLastLeaseEvictions, greaterThanOrEqualTo(1));
    expect(picture.debugDisposed, isTrue);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, tickets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two different real illustrated pages in two widgets sharing one renderer: each owns its lease/root; unmount A reclaims only A; last B reclaims B', (tester) async {
    final EpubBookSource source = await _openFogg(tester);
    addTearDown(source.dispose);
    final List<int> imgs = _imagePages(source);
    expect(imgs.length, greaterThanOrEqualTo(2));
    final int pageA = imgs[0];
    final int pageB = imgs[1];
    expect(pageA, isNot(pageB));
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    addTearDown(r.dispose);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(2200, 1000);
    addTearDown(tester.view.reset);
    await _pumpTwoPages(tester, source, r, pageA, pageB, showA: true);
    await _settle(
        tester,
        () =>
            _canvases(tester).length == 2 &&
            _canvases(tester).every((BookPageCanvas c) => c.content != null) &&
            r.cache.publishedPictures == 2 &&
            r.cache.cachedCount == 2 &&
            r.cache.ledger.displayLeaseCount == 2 &&
            r.previewCache.ledger.displayLeaseCount == 0,
        label: 'two distinct pages HD adopted');
    expect(tester.takeException(), isNull);
    final List<ManagedPageRecord<ui.Picture>> before =
        r.cache.ledger.liveRecords.toList();
    expect(before.length, 2);
    final ManagedPageRecord<ui.Picture> recA =
        before.firstWhere((ManagedPageRecord<ui.Picture> rec) => rec.cacheKey.contains(':$pageA:'));
    final ManagedPageRecord<ui.Picture> recB =
        before.firstWhere((ManagedPageRecord<ui.Picture> rec) => rec.cacheKey.contains(':$pageB:'));
    final ui.Picture picA = recA.payload;
    final ui.Picture picB = recB.payload;
    final int ticketsA = recA.recordingTicketCount;
    final int ticketsB = recB.recordingTicketCount;
    expect(ticketsA, greaterThanOrEqualTo(1));
    expect(ticketsB, greaterThanOrEqualTo(1));
    expect(r.store.pictureRefCount, ticketsA + ticketsB);
    expect(r.store.liveEntries, ticketsA + ticketsB);
    expect(r.store.readyEntries, ticketsA + ticketsB);
    expect(r.store.resourcesDisposed, 0);
    expect(picA.debugDisposed, isFalse);
    expect(picB.debugDisposed, isFalse);

    // Remove A only: its last lease eagerly retires A root/Picture/images;
    // B's distinct record/lease/Picture/HD images stay untouched.
    await _pumpTwoPages(tester, source, r, pageA, pageB, showA: false);
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('slot-A')), findsNothing);
    expect(_canvases(tester).length, 1);
    expect(_canvases(tester).single.content, isNotNull);
    expect(recA.isRetired, isTrue);
    expect(picA.debugDisposed, isTrue);
    expect(recB.isRetired, isFalse);
    expect(recB.displayLeaseCount, 1);
    expect(picB.debugDisposed, isFalse);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.liveRecordCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(r.cache.publishedPictures, 2);
    expect(r.cache.retiredPictures, 1);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.store.pictureRefCount, ticketsB);
    expect(r.store.liveEntries, ticketsB);
    expect(r.store.readyEntries, ticketsB);
    expect(r.store.resourcesDisposed, ticketsA);
    expect(tester.takeException(), isNull);

    // Remove B last: its root eager retires too; all decoded images freed.
    await tester.pumpWidget(_app(const SizedBox()));
    await tester.pump();
    expect(_canvases(tester), isEmpty);
    expect(recB.isRetired, isTrue);
    expect(picB.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.liveRecordCount, 0);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(r.cache.retiredPictures, 2);
    expect(r.cache.eagerLastLeaseEvictions, 2);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, ticketsA + ticketsB);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same page two real widgets shared old scale -> both live-update to a different renderScale/bucket: old shared record exits only after both views switch; new bucket decodes fresh shared record; thumbnails not re-decoded', (tester) async {
    final EpubBookSource source = await _openFogg(tester);
    addTearDown(source.dispose);
    final int page = _imagePages(source).first;
    final LaidOutPage laid = source.laidOutAt(page)!;
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    addTearDown(r.dispose);
    // Pick a real low/high zoom pair whose real decoded width bucket differs by
    // at least 256 for every block image on the page.
    const List<double> candidates = <double>[0.4, 0.5, 0.6, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    double? oldScale;
    double? newScale;
    late List<int> oldBuckets;
    late List<int> newBuckets;
    for (int i = 0; i < candidates.length && oldScale == null; i++) {
      final List<int> lo = r.bucketsFor(laid, candidates[i]);
      for (int j = i + 1; j < candidates.length; j++) {
        final List<int> hi = r.bucketsFor(laid, candidates[j]);
        bool ok = true;
        for (int k = 0; k < lo.length; k++) {
          if (hi[k] - lo[k] < 256) ok = false;
        }
        if (ok) {
          oldScale = candidates[i];
          newScale = candidates[j];
          oldBuckets = lo;
          newBuckets = hi;
          break;
        }
      }
    }
    expect(oldScale, isNotNull, reason: 'real fogg image supports >=256 bucket gap');
    expect(newScale, isNotNull);
    expect(newBuckets.length, oldBuckets.length);
    for (int k = 0; k < oldBuckets.length; k++) {
      expect(newBuckets[k] - oldBuckets[k], greaterThanOrEqualTo(256));
    }
    final String oldTag = oldBuckets.join('/');
    final String newTag = newBuckets.join('/');
    expect(oldTag, isNot(newTag));
    final List<String> paths = laid.items.whereType<ImageItem>().map((ImageItem i) => i.path).toSet().toList();

    // dpr 1.0 makes renderScale == scaleOverride, so the real buckets recorded
    // by PagedPageView are exactly the ones computed above by bucketsFor().
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(4300, 1700); // two high-zoom panes side-by-side
    addTearDown(tester.view.reset);
    await _pumpScales(tester, source, r, page,
        showA: true, scaleA: oldScale!, scaleB: oldScale);
    await _settle(
        tester,
        () =>
            _canvases(tester).length == 2 &&
            _canvases(tester).every((BookPageCanvas c) => c.content != null) &&
            r.cache.publishedPictures == 1 &&
            r.cache.cachedCount == 1 &&
            r.cache.ledger.displayLeaseCount == 2 &&
            r.previewCache.ledger.displayLeaseCount == 0,
        label: 'old scale shared record ready');
    final ManagedPageRecord<ui.Picture> oldRec = r.cache.ledger.liveRecords.single;
    final ui.Picture oldPic = oldRec.payload;
    final int oldTickets = oldRec.recordingTicketCount;
    expect(oldRec.cacheKey, contains(':#$oldTag'));
    expect(oldRec.displayLeaseCount, 2);
    expect(r.cache.publishedPictures, 1);
    expect(r.cache.cachedCount, 1);
    expect(r.store.pictureRefCount, oldTickets);
    expect(r.store.liveEntries, oldTickets);
    final int oldDecodeStarts = r.store.decodeStarts;
    final int oldThumbStarts = r.thumbnails.stats.decodeStarts;
    final int oldThumbEntries = r.thumbnails.stats.entries;
    final int oldThumbBytes = r.thumbnails.liveBytes;
    // Record actual decoded dimensions of old bucket via the real HD store.
    final List<String> oldDims = <String>[];
    for (int k = 0; k < paths.length; k++) {
      final ManagedImageBorrow<ui.Image>? b = await r.store.acquire(
          epoch: source.imageEpoch, path: paths[k], bucket: oldBuckets[k]);
      expect(b, isNotNull);
      oldDims.add('${b!.resource.width}x${b.resource.height}');
      b.release();
    }
    expect(tester.takeException(), isNull);
    debugPrint('[t15-crossbucket] oldScale=$oldScale newScale=$newScale '
        'oldTag=$oldTag oldBuckets=$oldBuckets oldDims=$oldDims '
        'oldTickets=$oldTickets oldDecodeStarts=$oldDecodeStarts '
        'oldThumbStarts=$oldThumbStarts');

    // Live-update BOTH real widgets to the new renderScale (same keys/State).
    // Old HD stays displayed until each new HD replacement frame; old shared
    // record only retires after the last old lease leaves.
    await _pumpScales(tester, source, r, page,
        showA: true, scaleA: newScale!, scaleB: newScale);
    await _settle(
        tester,
        () {
          if (_canvases(tester).length != 2) return false;
          if (!_canvases(tester).every((BookPageCanvas c) => c.content != null)) return false;
          if (!_canvases(tester).every((BookPageCanvas c) => (c.zoom - newScale!).abs() < 1e-9)) return false;
          if (!oldRec.isRetired) return false;
          if (r.cache.cachedCount != 1) return false;
          if (r.cache.ledger.displayLeaseCount != 2) return false;
          if (r.previewCache.ledger.displayLeaseCount != 0) return false;
          final ManagedPageRecord<ui.Picture>? current = r.cache.ledger.liveRecords.isEmpty
              ? null
              : r.cache.ledger.liveRecords.single;
          return current != null && !identical(current, oldRec);
        },
        max: 260, label: 'both real views switched to new bucket scale');
    expect(oldRec.isRetired, isTrue);
    expect(oldPic.debugDisposed, isTrue);
    expect(r.cache.publishedPictures, greaterThanOrEqualTo(2));
    expect(r.cache.cachedCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 2);
    expect(r.cache.retiredPictures, greaterThanOrEqualTo(1));
    expect(r.cache.eagerLastLeaseEvictions, greaterThanOrEqualTo(1));
    final ManagedPageRecord<ui.Picture> newRec = r.cache.ledger.liveRecords.single;
    final ui.Picture newPic = newRec.payload;
    final int newTickets = newRec.recordingTicketCount;
    expect(identical(newRec, oldRec), isFalse);
    expect(newRec.cacheKey, contains(':#$newTag'));
    expect(newRec.cacheKey, isNot(oldRec.cacheKey));
    expect(newRec.displayLeaseCount, 2);
    expect(newRec.isRetired, isFalse);
    expect(newPic.debugDisposed, isFalse);
    expect(r.store.decodeStarts, greaterThan(oldDecodeStarts));
    expect(r.store.pictureRefCount, newTickets);
    expect(r.store.liveEntries, newTickets);
    expect(r.store.readyEntries, newTickets);
    expect(r.store.resourcesDisposed, oldTickets,
        reason: 'old bucket HD images disposed after old shared lease left');
    // New bucket real decoded dimensions differ by >=256 px in width bucket.
    final List<String> newDims = <String>[];
    for (int k = 0; k < paths.length; k++) {
      final ManagedImageBorrow<ui.Image>? b = await r.store.acquire(
          epoch: source.imageEpoch, path: paths[k], bucket: newBuckets[k]);
      expect(b, isNotNull);
      newDims.add('${b!.resource.width}x${b.resource.height}');
      b.release();
    }
    for (int k = 0; k < oldDims.length; k++) {
      final int oldW = int.parse(oldDims[k].split('x').first);
      final int newW = int.parse(newDims[k].split('x').first);
      expect(newW, greaterThan(oldW));
      expect(newW - oldW, greaterThanOrEqualTo(256));
    }
    // Preview/thumbnails stayed warm; zoom never re-decoded thumbnails.
    expect(r.thumbnails.stats.decodeStarts, oldThumbStarts);
    expect(r.thumbnails.stats.entries, oldThumbEntries);
    expect(r.thumbnails.liveBytes, oldThumbBytes);
    expect(r.thumbnails.stats.decodeRetries, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    final List<BookPageCanvas> finalCanvases = _canvases(tester);
    expect(finalCanvases[0].zoom, newScale);
    expect(finalCanvases[1].zoom, newScale);
    expect(finalCanvases[0].content, isNotNull);
    expect(finalCanvases[1].content, isNotNull);
    expect(tester.takeException(), isNull);
    final Uint8List newPx = (await tester.runAsync(() =>
        _rasterizePicture(newPic, source.pageSizeAt(page), _paper)))!;
    expect(newPx.length, source.pageSizeAt(page).width.round() * source.pageSizeAt(page).height.round() * 4);
    debugPrint('[t15-crossbucket] newTag=$newTag newBuckets=$newBuckets '
        'newDims=$newDims newTickets=$newTickets '
        'published=${r.cache.publishedPictures} retired=${r.cache.retiredPictures} '
        'eager=${r.cache.eagerLastLeaseEvictions} '
        'decodeStarts=${r.store.decodeStarts} resourcesDisposed=${r.store.resourcesDisposed} '
        'thumbStarts=${r.thumbnails.stats.decodeStarts} thumbEntries=${r.thumbnails.stats.entries}');

    // Unmount both: new shared root reverts to eager reclaim; store fully freed.
    await tester.pumpWidget(_app(const SizedBox()));
    await tester.pump();
    expect(newRec.isRetired, isTrue);
    expect(newPic.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.liveRecordCount, 0);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, oldTickets + newTickets);
    expect(tester.takeException(), isNull);
  });
}
