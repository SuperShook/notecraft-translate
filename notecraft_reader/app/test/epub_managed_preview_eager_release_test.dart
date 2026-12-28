// Stage-16 focused tests: eager PREVIEW-PAGE release-on-last-view.
// Preview page Pictures (and their pinned text/Paragraph objects) retire when
// the last preview display lease returns; the separate persistent 128px
// thumbnail pixel cache stays warm and is NOT re-decoded on re-entry/backflip.
// HD eager behavior and caches remain independent and unchanged.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_thumbnail_cache.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);
const ui.Color kPaper = ui.Color(0xFFFFFFFF);
const ui.Color kPaper2 = ui.Color(0xFFFFF4E0);

Future<EpubBookSource> _openFogg() async {
  final EpubBookSource s = await EpubBookSource.openPath(
    'assets/books/real-fogg.epub',
    colors: _colors,
    typo: EbookTypo.forLanguage(null),
    paper: PageSize.ebook,
  );
  await s.layoutAll();
  return s;
}

List<int> _imagePages(EpubBookSource src) {
  final List<int> pages = <int>[];
  for (int p = 0; p < src.pageCount; p++) {
    final LaidOutPage? pg = src.laidOutAt(p);
    if (pg != null && pg.items.whereType<ImageItem>().isNotEmpty) pages.add(p);
  }
  return pages;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EpubBookSource source;
  late int imgPage;
  late List<String> imgPaths;

  setUpAll(() async {
    source = await _openFogg();
    final List<int> pages = _imagePages(source);
    expect(pages, isNotEmpty);
    imgPage = pages.first;
    imgPaths = source
        .laidOutAt(imgPage)!
        .items
        .whereType<ImageItem>()
        .map((ImageItem i) => i.path)
        .toSet()
        .toList();
    expect(imgPaths, isNotEmpty);
  });

  tearDownAll(() => source.dispose());

  test('a: single real preview view release eagerly retires preview page Picture/PreviewPictureRefs; thumbnail pixel ui.Image stays warm and live; re-render re-records preview without thumbnail decode', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPreviewView pv =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPageRecord<ui.Picture> rec = pv.record;
    final ui.Picture pic = pv.picture;
    final int tickets = rec.recordingTicketCount;
    expect(tickets, imgPaths.length);
    expect(tickets, greaterThanOrEqualTo(1));
    expect(rec.displayLeaseCount, 1);
    expect(rec.isCacheOwned, isTrue);
    expect(pic.debugDisposed, isFalse);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.liveRecordCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.publishedPictures, 1);
    expect(r.previewCache.retiredPictures, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 0);
    final int thumbStarts = r.thumbnails.decodeStarts;
    final int thumbEntries = r.thumbnails.stats.entries;
    final int thumbBytes = r.thumbnails.liveBytes;
    expect(thumbStarts, greaterThan(0));
    expect(thumbEntries, greaterThan(0));
    expect(r.thumbnails.stats.pictureRefCount, tickets);
    expect(r.thumbnails.stats.disposed, 0);
    // Capture the real decoded 128px thumbnail ui.Image object for later proof.
    final EpubPreviewBorrow tb = (await r.thumbnails.acquire(
        epoch: source.imageEpoch, path: imgPaths.first))!;
    final ui.Image thumb = tb.image;
    final int thumbW = thumb.width;
    expect(thumbW, lessThanOrEqualTo(128));
    tb.release();
    expect(thumb.debugDisposed, isFalse);
    // HD caches/store completely untouched by preview path.
    expect(r.store.decodeStarts, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.stats.resourcesReceived, 0);
    expect(r.cache.publishedPictures, 0);
    expect(r.cache.cachedCount, 0);

    pv.release();
    pv.release(); // idempotent
    expect(pv.isReleased, isTrue);
    expect(() => pv.picture, throwsStateError);
    expect(r.previewCache.cachedCount, 0, reason: 'preview PAGE root eagerly evicted');
    expect(r.previewCache.cachedBytes, 0);
    expect(r.previewCache.liveRecordCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(rec.isRetired, isTrue);
    expect(rec.isCacheOwned, isFalse);
    expect(pic.debugDisposed, isTrue);
    expect(r.previewCache.publishedPictures, 1);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.retiredTicketCount, tickets);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.previewCache.manualEvictions, 0);
    expect(r.previewCache.budgetEvictions, 0);
    expect(r.previewCache.forcedLeasedEvictions, 0);
    // Preview Picture's tickets released their PreviewPictureRefs, but the
    // real thumbnail ui.Image in the separate warm cache is NOT disposed.
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.borrowCount, 0);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.liveBytes, thumbBytes);
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.stats.disposed, 0);
    expect(thumb.debugDisposed, isFalse);
    // HD untouched.
    expect(r.store.decodeStarts, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.resourcesDisposed, 0);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(r.previewCache.evict(
        page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag), isFalse);

    // Re-enter: preview PAGE is a miss and re-records a fresh real Picture;
    // thumbnail pixels are still a warm cache hit (no new codec decode/retry).
    final ManagedPreviewView pv2 =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPageRecord<ui.Picture> rec2 = pv2.record;
    final ui.Picture pic2 = pv2.picture;
    expect(pv2.cacheHit, isFalse, reason: 'preview page root was eagerly retired');
    expect(identical(rec2, rec), isFalse);
    expect(identical(pic2, pic), isFalse);
    expect(rec2.isRetired, isFalse);
    expect(pic2.debugDisposed, isFalse);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.publishedPictures, 2);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.thumbnails.decodeStarts, thumbStarts,
        reason: 'warm 128px thumbnails must not be re-decoded on preview page re-record');
    expect(r.thumbnails.decodeRetries, 0);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.liveBytes, thumbBytes);
    expect(r.thumbnails.stats.pictureRefCount, tickets);
    expect(r.thumbnails.stats.disposed, 0);
    final EpubPreviewBorrow tb2 = (await r.thumbnails.acquire(
        epoch: source.imageEpoch, path: imgPaths.first))!;
    expect(identical(tb2.image, thumb), isTrue);
    expect(thumb.debugDisposed, isFalse);
    tb2.release();
    expect(r.store.decodeStarts, 0, reason: 'preview re-record never touches HD store');

    pv2.release();
    expect(rec2.isRetired, isTrue);
    expect(pic2.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.retiredPictures, 2);
    expect(r.previewCache.eagerLastLeaseEvictions, 2);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.disposed, 0);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(thumb.debugDisposed, isFalse);
    // Warm thumbnail pixels are disposed only when their own cache closes.
    r.dispose();
    expect(thumb.debugDisposed, isTrue);
    expect(r.thumbnails.stats.entries, 0);
    expect(r.thumbnails.disposedCount, thumbEntries);
  });

  test('b: two real preview views share record; first release keeps root/Picture live/lease1; last release eagerly reclaims exactly once', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPreviewView a =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPreviewView b =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPageRecord<ui.Picture> rec = a.record;
    final ui.Picture pic = a.picture;
    final int tickets = rec.recordingTicketCount;
    final int thumbStarts = r.thumbnails.decodeStarts;
    expect(b.cacheHit, isTrue);
    expect(identical(b.record, rec), isTrue);
    expect(identical(b.picture, pic), isTrue);
    expect(rec.displayLeaseCount, 2);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.publishedPictures, 1);

    a.release();
    expect(rec.isRetired, isFalse);
    expect(rec.isCacheOwned, isTrue);
    expect(rec.displayLeaseCount, 1);
    expect(pic.debugDisposed, isFalse);
    expect(r.previewCache.cachedCount, 1, reason: 'b lease still protects preview root');
    expect(r.previewCache.liveRecordCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.retiredPictures, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 0);
    expect(r.previewCache.evict(
        page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag), isFalse);
    expect(identical(b.picture, pic), isTrue);
    expect(r.thumbnails.stats.pictureRefCount, tickets);
    expect(r.thumbnails.stats.disposed, 0);

    b.release();
    b.release();
    expect(rec.isRetired, isTrue);
    expect(rec.isCacheOwned, isFalse);
    expect(pic.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.liveRecordCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.retiredTicketCount, tickets);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.previewCache.manualEvictions, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.entries, greaterThan(0));
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.stats.disposed, 0);
    r.dispose();
  });

  test('c: preview and HD caches are independent — retiring preview leaves active HD/Picture/store live; retiring HD leaves active preview live; re-preview reuses warm thumbnails', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPreviewView pv =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pvPic = pv.picture;
    final int pvTickets = pv.record.recordingTicketCount;
    expect(r.previewCache.cachedCount, 1);
    final ManagedPageView hd =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture hdPic = hd.picture;
    final ManagedPageRecord<ui.Picture> hdRec = hd.record;
    final int hdTickets = hdRec.recordingTicketCount;
    final int thumbStarts = r.thumbnails.decodeStarts;
    final int thumbEntries = r.thumbnails.stats.entries;
    expect(identical(hdRec, pv.record), isFalse);
    expect(identical(hdPic, pvPic), isFalse);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.store.pictureRefCount, hdTickets);
    expect(r.store.liveEntries, hdTickets);
    expect(r.thumbnails.stats.pictureRefCount, pvTickets);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 0);

    // Retiring preview page only: HD record/Picture/HD images stay fully live.
    pv.release();
    expect(pv.record.isRetired, isTrue);
    expect(pvPic.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(hdRec.isRetired, isFalse);
    expect(hdRec.displayLeaseCount, 1);
    expect(hdRec.isCacheOwned, isTrue);
    expect(hdPic.debugDisposed, isFalse);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(r.cache.retiredPictures, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(r.store.pictureRefCount, hdTickets);
    expect(r.store.liveEntries, hdTickets);
    expect(r.store.resourcesDisposed, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.stats.disposed, 0);

    // Re-enter preview while HD still alive: new preview page record, warm
    // thumbnails are hits (decode count unchanged), HD still untouched.
    final ManagedPreviewView pv2 =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pv2Pic = pv2.picture;
    expect(pv2.cacheHit, isFalse);
    expect(identical(pv2Pic, pvPic), isFalse);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.publishedPictures, 2);
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.decodeRetries, 0);
    expect(r.thumbnails.stats.pictureRefCount, pvTickets);
    expect(hdRec.isRetired, isFalse);
    expect(hdPic.debugDisposed, isFalse);
    expect(r.cache.cachedCount, 1);

    // Retiring HD only: HD Picture/PictureRefs/HD images reclaimed; active pv2
    // preview Picture remains live and still pins warm thumbnail pixels.
    hd.release();
    expect(hdRec.isRetired, isTrue);
    expect(hdPic.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(r.cache.retiredPictures, 1);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, hdTickets);
    expect(pv2.record.isRetired, isFalse);
    expect(pv2Pic.debugDisposed, isFalse);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.thumbnails.stats.pictureRefCount, pvTickets);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.stats.disposed, 0);

    pv2.release();
    expect(pv2.record.isRetired, isTrue);
    expect(pv2Pic.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.retiredPictures, 2);
    expect(r.previewCache.eagerLastLeaseEvictions, 2);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.disposed, 0);
    r.dispose();
    expect(r.thumbnails.stats.entries, 0);
  });

  test('d: preview failure rollback and late preview release after renderer/cache close are harmless — no throw, no double dispose; closed preview cache rejects new render', () async {
    final EpubManagedPageRenderer failing = EpubManagedPageRenderer.forSource(source,
        maxEntries: 8, maxBytes: 1 << 30,
        debugAfterPreviewPaint: () => throw StateError('preview eager test failure'));
    await expectLater(
        failing.renderPreviewPage(page: imgPage, paper: kPaper), throwsStateError);
    expect(failing.previewCache.cachedCount, 0);
    expect(failing.previewCache.publishedPictures, 0);
    expect(failing.previewCache.retiredPictures, 0);
    expect(failing.previewCache.eagerLastLeaseEvictions, 0);
    expect(failing.store.decodeStarts, 0);
    expect(failing.store.liveEntries, 0);
    expect(failing.thumbnails.stats.pictureRefCount, 0);
    expect(failing.thumbnails.stats.borrowCount, 0);
    expect(failing.thumbnails.stats.disposed, 0);
    final int failingThumbEntries = failing.thumbnails.stats.entries;
    expect(failingThumbEntries, greaterThan(0));
    failing.dispose();
    expect(failing.thumbnails.stats.entries, 0);
    expect(failing.thumbnails.stats.disposed, failingThumbEntries);

    // Renderer disposed while preview lease is still held: view/Picture stay
    // valid until release; late release after cache closed is harmless.
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPreviewView late =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPageRecord<ui.Picture> lateRec = late.record;
    final ui.Picture latePic = late.picture;
    final int lateTickets = lateRec.recordingTicketCount;
    r.dispose();
    expect(r.previewCache.isClosed, isTrue);
    expect(r.thumbnails.isClosed, isTrue);
    expect(lateRec.isRetired, isFalse);
    expect(latePic.debugDisposed, isFalse);
    expect(lateRec.displayLeaseCount, 1);
    // Externally closed preview cache rejects new preview requests fast.
    await expectLater(
        r.renderPreviewPage(page: imgPage, paper: kPaper), throwsStateError);
    late.release();
    late.release(); // idempotent, cache closed -> callback false, no throw
    expect(lateRec.isRetired, isTrue);
    expect(latePic.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 0,
        reason: 'closed cache callback is harmless false; close already detached root');
    expect(r.previewCache.publishedPictures, 1);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.store.decodeStarts, 0);
    expect(r.store.liveEntries, 0);
    expect(r.thumbnails.isClosed, isTrue);
    expect(r.thumbnails.stats.entries, 0);
    expect(r.thumbnails.stats.disposed, lateTickets);
    // Closing an externally shared preview cache while two preview views live:
    // both leases remain valid until each releases; no double dispose/throw.
    final EpubManagedPageRenderer r2 =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPreviewView a =
        (await r2.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPreviewView b =
        (await r2.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pA = a.picture;
    final int thumbStarts2 = r2.thumbnails.decodeStarts;
    r2.previewCache.close();
    a.release();
    expect(pA.debugDisposed, isFalse, reason: 'b lease still protects closed-cache record');
    expect(r2.previewCache.cachedCount, 0);
    a.release();
    b.release();
    b.release();
    expect(pA.debugDisposed, isTrue);
    expect(a.record.isRetired, isTrue);
    expect(b.record.isRetired, isTrue);
    expect(r2.previewCache.eagerLastLeaseEvictions, 0);
    expect(r2.thumbnails.stats.pictureRefCount, 0);
    expect(r2.thumbnails.stats.entries, greaterThan(0));
    expect(r2.thumbnails.stats.disposed, 0);
    expect(r2.thumbnails.decodeStarts, thumbStarts2);
    r2.dispose();
    expect(lateTickets, greaterThanOrEqualTo(1));
  });

  testWidgets('e: real PagedPageView staged preview->HD backflip: preview page root reclaims after HD frame, HD eager on leaving, real thumbnail pixels never re-decoded on backflip', (tester) async {
    final EpubBookSource src = (await tester.runAsync(_openFogg))!;
    addTearDown(src.dispose);
    final List<int> pages = _imagePages(src);
    expect(pages.length, greaterThanOrEqualTo(2));
    final int pageA = pages[0];
    final int pageB = pages[1];
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(src, maxEntries: 8, maxBytes: 1 << 30);
    addTearDown(r.dispose);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.reset);

    Future<void> pumpPage(int page) async {
      await tester.pumpWidget(MaterialApp(
        theme: noteTheme(NoteTokens.light, Brightness.light),
        home: PagedPageView(
          book: src,
          pageIndex: page,
          fit: PagedFit.fitPage,
          zoomMul: 1.0,
          margin: 0,
          paper: kPaper,
          border: const Color(0xFFE7E2D6),
          showPageNumber: false,
          managedRenderer: r,
        ),
      ));
    }

    Future<void> waitUntil(bool Function() done, String label) async {
      for (int i = 0; i < 200; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
        if (done()) return;
      }
      fail('Timed out waiting for $label');
    }

    bool stablePreviewRetired(int hdPublished, int previewPublished) {
      final PageContent? content = tester
          .widget<BookPageCanvas>(find.byType(BookPageCanvas))
          .content;
      return content != null &&
          r.cache.publishedPictures == hdPublished &&
          r.cache.ledger.displayLeaseCount == 1 &&
          r.previewCache.publishedPictures == previewPublished &&
          r.previewCache.cachedCount == 0 &&
          r.previewCache.ledger.displayLeaseCount == 0 &&
          r.previewCache.retiredPictures == previewPublished &&
          r.previewCache.liveRecordCount == 0;
    }

    // First page A: real preview recorded then replaced by real HD; eager
    // preview root already retired; HD sole root/lease.
    await pumpPage(pageA);
    await waitUntil(() => stablePreviewRetired(1, 1), 'page A HD after preview');
    expect(tester.takeException(), isNull);
    final int thumbStartsA = r.thumbnails.stats.decodeStarts;
    final int thumbEntriesA = r.thumbnails.stats.entries;
    final int thumbBytesA = r.thumbnails.liveBytes;
    expect(thumbStartsA, greaterThan(0));
    expect(thumbEntriesA, greaterThan(0));
    expect(r.thumbnails.stats.disposed, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.retiredPictures, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);

    // Next page B: new HD decodes; old HD A eagerly reclaimed on last lease;
    // old preview A already retired; B preview also retired after its HD frame.
    await pumpPage(pageB);
    await waitUntil(() => stablePreviewRetired(2, 2), 'page B HD after preview');
    expect(tester.takeException(), isNull);
    final int thumbStartsB = r.thumbnails.stats.decodeStarts;
    final int thumbEntriesB = r.thumbnails.stats.entries;
    final int thumbBytesB = r.thumbnails.liveBytes;
    expect(thumbStartsB, greaterThan(thumbStartsA));
    expect(thumbEntriesB, greaterThanOrEqualTo(thumbEntriesA));
    expect(thumbBytesA, greaterThan(0));
    expect(thumbBytesB, greaterThan(0));
    expect(r.thumbnails.stats.disposed, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 2);
    expect(r.previewCache.retiredPictures, 2);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.retiredPictures, 1);
    expect(r.cache.eagerLastLeaseEvictions, 1);

    // Backflip to page A: HD must re-decode A (old A HD eagerly retired), the
    // preview PAGE is re-recorded then replaced/retired again, but the warm
    // 128px thumbnail pixels are NOT re-decoded at all.
    await pumpPage(pageA);
    await waitUntil(() => stablePreviewRetired(3, 3), 'backflip page A HD after preview');
    expect(tester.takeException(), isNull);
    expect(r.thumbnails.stats.decodeStarts, thumbStartsB,
        reason: 'backflip re-records preview page but never re-decodes warm thumbnails');
    expect(r.thumbnails.stats.decodeRetries, 0);
    expect(r.thumbnails.stats.entries, thumbEntriesB);
    expect(r.thumbnails.liveBytes, thumbBytesB);
    expect(r.thumbnails.stats.disposed, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.borrowCount, 0);
    expect(r.previewCache.publishedPictures, 3);
    expect(r.previewCache.retiredPictures, 3);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 3);
    expect(r.previewCache.liveRecordCount, 0);
    expect(r.cache.publishedPictures, 3);
    expect(r.cache.retiredPictures, 2);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.eagerLastLeaseEvictions, 2);
    expect(r.cache.ledger.displayLeaseCount, 1);
    // Real decoded thumbnail object for page A's first image is still live and
    // served from warm cache without changing decode count or disposing it.
    final String pathA = src
        .laidOutAt(pageA)!
        .items
        .whereType<ImageItem>()
        .first
        .path;
    final EpubPreviewBorrow? tb = await tester.runAsync<EpubPreviewBorrow?>(
        () => r.thumbnails.acquire(epoch: src.imageEpoch, path: pathA));
    expect(tb, isNotNull);
    expect(tb!.image.width, lessThanOrEqualTo(128));
    expect(tb.image.debugDisposed, isFalse);
    tb.release();
    expect(r.thumbnails.stats.decodeStarts, thumbStartsB);
    expect(r.thumbnails.stats.disposed, 0);

    // Unmount current page A HD: last HD lease releases -> eager HD root
    // evicted; preview root already gone; thumbnail warm pixels remain.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(r.cache.cachedCount, 0);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, greaterThanOrEqualTo(3));
    expect(r.cache.retiredPictures, 3);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.thumbnails.stats.entries, thumbEntriesB);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.disposed, 0);
    expect(tester.takeException(), isNull);
  });
}
