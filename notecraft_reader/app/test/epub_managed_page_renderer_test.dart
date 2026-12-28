// Stage-6 tests: independent managed block-image renderer on the real
// real-fogg.epub layout (no user prefs/process touched; flutter_test only).
// Real codec ui.Image via EpubManagedImageStore + real ui.PictureRecorder/
// ui.Picture via ManagedPagedPictureCache. Old render()/PagedVectorCache are
// only used here as the pixel-comparison reference and cleared afterwards.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_image_store.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';
import 'package:notecraft/reader/paged/managed_paged_picture_cache.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';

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

Future<Uint8List> _rasterize(ui.Picture picture, PageSize size, ui.Color bg) async {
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

int _diffPixels(Uint8List a, Uint8List b, {List<int>? outMaxDiff}) {
  expect(a.length, b.length);
  int diffPixels = 0;
  int maxDiff = 0;
  for (int i = 0; i < a.length; i += 4) {
    bool differs = false;
    for (int c = 0; c < 4; c++) {
      final int d = (a[i + c] - b[i + c]).abs();
      if (d != 0) {
        differs = true;
        if (d > maxDiff) maxDiff = d;
      }
    }
    if (differs) diffPixels++;
  }
  outMaxDiff?.add(maxDiff);
  return diffPixels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late EpubBookSource source;
  late int imgTextPage;
  late int textPage;
  late LaidOutPage imgLaid;
  late int imgTextCount;

  setUpAll(() async {
    source = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await source.layoutAll();
    imgTextPage = -1;
    textPage = -1;
    int fallbackImg = -1;
    for (int p = 0; p < source.pageCount; p++) {
      final LaidOutPage? pg = source.laidOutAt(p);
      if (pg == null) continue;
      final bool hasImg = pg.items.whereType<ImageItem>().isNotEmpty;
      final bool hasText = pg.items
          .whereType<TextItem>()
          .any((TextItem t) => t.text.trim().isNotEmpty);
      if (hasImg && hasText && imgTextPage < 0) imgTextPage = p;
      if (hasImg && fallbackImg < 0) fallbackImg = p;
      if (!hasImg && hasText && textPage < 0) textPage = p;
    }
    if (imgTextPage < 0) imgTextPage = fallbackImg;
    expect(imgTextPage, greaterThanOrEqualTo(0), reason: 'fogg needs an image page');
    expect(textPage, greaterThanOrEqualTo(0), reason: 'fogg needs a text-only page');
    imgLaid = source.laidOutAt(imgTextPage)!;
    imgTextCount = imgLaid.items
        .whereType<TextItem>()
        .where((TextItem t) => t.text.trim().isNotEmpty)
        .length;
  });

  tearDownAll(() {
    PagedVectorCache.clear();
    source.dispose();
  });

  group('EpubManagedPageRenderer on real fogg layout', () {
    test('real illustrated+text page: managed stable frame pixel-identical to old render->PagedVectorCache; two views share; retire disposes once', () async {
      final RenderRequest req = RenderRequest(
        page: imgTextPage,
        scale: 1.0,
        style: const PageStyle(background: kPaper),
      );
      PagedVectorCache.clear();
      final EpubVectorPage oldPage =
          (await source.render(req)) as EpubVectorPage;
      expect(oldPage.tag, isNotEmpty);
      final CachedVectorPage oldCached = PagedVectorCache.of(
          book: source, page: imgTextPage, paper: kPaper, content: oldPage);
      final ui.Picture oldPicture = oldCached.picture;
      expect(oldPicture.debugDisposed, isFalse);
      final PageSize pageSize = source.pageSizeAt(imgTextPage);

      final EpubManagedPageRenderer renderer = EpubManagedPageRenderer.forSource(
        source,
        maxEntries: 8,
        maxBytes: 1 << 30,
      );
      final ManagedPageView viewA = await renderer.renderPage(
          page: imgTextPage, scale: 1.0, paper: kPaper);
      expect(viewA.cacheHit, isFalse);
      expect(viewA.contentTag, oldPage.tag,
          reason: 'managed contentTag must equal old bucket tag');
      expect(viewA.buckets, oldPage.buckets);
      final ManagedPageRecord<ui.Picture> recordA = viewA.record;
      final ui.Picture managedPicture = viewA.picture;
      expect(recordA.recordingTicketCount, greaterThanOrEqualTo(1));
      final int ticketCount = recordA.recordingTicketCount;
      expect(recordA.isCacheOwned, isTrue);
      expect(managedPicture.debugDisposed, isFalse);
      expect(renderer.cache.cachedCount, 1);
      expect(renderer.cache.publishedPictures, 1);
      final EpubManagedImageStats stA = renderer.store.stats;
      expect(stA.borrowCount, 0, reason: 'temporary recording borrows released');
      expect(stA.pictureRefCount, ticketCount);
      expect(stA.liveEntries, stA.readyEntries);
      expect(stA.resourcesDisposed, 0);

      // Pixel equality: old render->PagedVectorCache vs managed final Picture.
      final Uint8List oldPixels = await _rasterize(oldPicture, pageSize, kPaper);
      final Uint8List newPixels = await _rasterize(managedPicture, pageSize, kPaper);
      final List<int> maxDiff = <int>[];
      final int diff = _diffPixels(oldPixels, newPixels, outMaxDiff: maxDiff);
      expect(diff, 0, reason: 'managed frame must match old frame pixel-for-pixel');
      expect(maxDiff.single, 0);
      expect(oldPixels.length, pageSize.width.round() * pageSize.height.round() * 4);
      // Ensure the comparison is non-trivial: page contains text + image.
      expect(imgTextCount, greaterThan(0));

      // Second view: cache hit on same key -> same record/Picture, independent lease.
      final int decodeStartsBefore = renderer.store.decodeStarts;
      final int publishedBefore = renderer.cache.publishedPictures;
      final ManagedPageView viewB = await renderer.renderPage(
          page: imgTextPage, scale: 1.0, paper: kPaper);
      expect(viewB.cacheHit, isTrue);
      expect(identical(viewB.record, recordA), isTrue);
      expect(identical(viewB.picture, managedPicture), isTrue);
      expect(viewB.generation, viewA.generation);
      expect(viewB.serial, viewA.serial);
      expect(renderer.cache.publishedPictures, publishedBefore,
          reason: 'hit must not re-record');
      expect(renderer.store.decodeStarts, decodeStartsBefore,
          reason: 'hit must not decode');
      expect(recordA.displayLeaseCount, 2);

      // First view exits: page/Picture/Image pinned remain alive.
      viewA.release();
      expect(viewA.isReleased, isTrue);
      expect(() => viewA.picture, throwsStateError);
      expect(recordA.isRetired, isFalse);
      expect(managedPicture.debugDisposed, isFalse);
      expect(recordA.displayLeaseCount, 1);
      expect(renderer.store.pictureRefCount, ticketCount);
      expect(renderer.store.stats.resourcesDisposed, 0);

      // Cache eviction while B displayed: default refuses; forced detach root only.
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper, contentTag: viewA.contentTag), isFalse);
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper, contentTag: viewA.contentTag, includeLeased: true),
          isTrue);
      expect(renderer.cache.cachedCount, 0);
      expect(recordA.isCacheOwned, isFalse);
      expect(recordA.isRetired, isFalse);
      expect(managedPicture.debugDisposed, isFalse);
      expect(identical(viewB.picture, managedPicture), isTrue);
      expect(renderer.store.pictureRefCount, ticketCount);

      // Last view exits: Picture disposed once, every real HD image disposed.
      viewB.release();
      viewB.release();
      expect(recordA.isRetired, isTrue);
      expect(managedPicture.debugDisposed, isTrue);
      expect(renderer.store.pictureRefCount, 0);
      expect(renderer.store.borrowCount, 0);
      expect(renderer.store.liveEntries, 0);
      expect(renderer.store.readyEntries, 0);
      expect(renderer.store.readyBytes, 0);
      expect(renderer.store.resourcesDisposed, ticketCount);
      expect(renderer.cache.retiredPictures, 1);
      expect(renderer.cache.retiredTicketCount, ticketCount);
      expect(renderer.cache.liveRecordCount, 0);
      expect(() => recordA.payload, throwsStateError);

      renderer.dispose();
      PagedVectorCache.clear();
    });

    test('text-only page: 0 tickets, real Picture pixel-identical to old path, retire on evict', () async {
      PagedVectorCache.clear();
      final RenderRequest req = RenderRequest(
          page: textPage,
          scale: 1.0,
          style: const PageStyle(background: kPaper));
      final EpubVectorPage oldPage = (await source.render(req)) as EpubVectorPage;
      expect(oldPage.tag, isEmpty);
      final CachedVectorPage oldCached = PagedVectorCache.of(
          book: source, page: textPage, paper: kPaper, content: oldPage);
      final EpubManagedPageRenderer renderer = EpubManagedPageRenderer.forSource(source);
      final ManagedPageView view =
          await renderer.renderPage(page: textPage, scale: 1.0, paper: kPaper);
      expect(view.cacheHit, isFalse);
      expect(view.buckets, isEmpty);
      expect(view.contentTag, '');
      expect(view.record.recordingTicketCount, 0);
      expect(renderer.store.decodeStarts, 0);
      expect(renderer.store.liveEntries, 0);
      final Uint8List oldPx = await _rasterize(oldCached.picture, source.pageSizeAt(textPage), kPaper);
      final Uint8List newPx = await _rasterize(view.picture, source.pageSizeAt(textPage), kPaper);
      expect(_diffPixels(oldPx, newPx), 0);
      final ui.Picture pic = view.picture;
      expect(pic.debugDisposed, isFalse);
      view.release();
      // Eager HD release-on-last-view: zero-ticket text page root is evicted
      // immediately when its only display lease returns.
      expect(view.record.isRetired, isTrue, reason: 'HD root evicted on last view');
      expect(pic.debugDisposed, isTrue);
      expect(renderer.cache.cachedCount, 0);
      expect(renderer.cache.evict(page: textPage, paper: kPaper), isFalse);
      expect(renderer.cache.eagerLastLeaseEvictions, 1);
      expect(renderer.cache.manualEvictions, 0);
      expect(renderer.cache.retiredPictures, 1);
      expect(renderer.cache.retiredTicketCount, 0);
      view.release(); // idempotent: no second eviction/dispose
      expect(renderer.cache.eagerLastLeaseEvictions, 1);
      expect(renderer.cache.retiredPictures, 1);
      renderer.dispose();
      PagedVectorCache.clear();
    });

    test('two records sharing one HD resource: second recording reuses ready decoded entry, PictureRefs=2; retiring one keeps image for the other', () async {
      final EpubManagedPageRenderer renderer = EpubManagedPageRenderer.forSource(
          source, maxEntries: 8, maxBytes: 1 << 30);
      // Same laid-out page recorded under two paper keys => two distinct page
      // records/Pictures using the same block image path.
      final ManagedPageView first =
          await renderer.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper);
      final int decodesAfterFirst = renderer.store.decodeStarts;
      final int refsAfterFirst = renderer.store.pictureRefCount;
      final ManagedPageView second = await renderer.renderPage(
          page: imgTextPage, scale: 1.0, paper: kPaper2);
      expect(second.cacheHit, isFalse);
      expect(second.cacheKey, isNot(first.cacheKey));
      expect(identical(second.record, first.record), isFalse);
      expect(identical(second.picture, first.picture), isFalse);
      expect(renderer.cache.cachedCount, 2);
      expect(renderer.store.decodeStarts, decodesAfterFirst,
          reason: 'same epoch/path/bucket ready entry reused; no second decode');
      expect(renderer.store.readyEntries, refsAfterFirst ~/ 1);
      expect(renderer.store.pictureRefCount, refsAfterFirst * 2);
      final ui.Picture p1 = first.picture;
      final ui.Picture p2 = second.picture;
      expect(p1.debugDisposed, isFalse);
      expect(p2.debugDisposed, isFalse);
      // Retire first record: its only view release eagerly evicts its own HD
      // root, disposing p1 and releasing one PictureRef; the shared HD image
      // must remain alive for the second record's PictureRef.
      first.release();
      expect(first.record.isRetired, isTrue);
      expect(p1.debugDisposed, isTrue);
      expect(p2.debugDisposed, isFalse);
      expect(renderer.cache.cachedCount, 1, reason: 'second record root remains');
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper, contentTag: first.contentTag), isFalse);
      expect(renderer.store.pictureRefCount, refsAfterFirst);
      expect(renderer.store.readyEntries, refsAfterFirst ~/ 1);
      expect(renderer.store.resourcesDisposed, 0);
      expect(renderer.cache.eagerLastLeaseEvictions, 1);
      // Retire second: eager root eviction releases the last PictureRef -> all
      // HD images disposed.
      second.release();
      expect(second.record.isRetired, isTrue);
      expect(p2.debugDisposed, isTrue);
      expect(renderer.cache.cachedCount, 0);
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper2, contentTag: second.contentTag), isFalse);
      expect(renderer.store.pictureRefCount, 0);
      expect(renderer.store.liveEntries, 0);
      expect(renderer.store.resourcesDisposed, refsAfterFirst);
      expect(renderer.cache.eagerLastLeaseEvictions, 2);
      renderer.dispose();
    });

    test('cross-bucket: two scales produce two tags/Pictures and two real decoded tiers coexisting; retire independently', () async {
      final EpubManagedPageRenderer renderer = EpubManagedPageRenderer.forSource(
          source, maxEntries: 8, maxBytes: 1 << 30);
      // Find two scales giving different bucket tags for this page.
      final List<int> b1 = renderer.bucketsFor(imgLaid, 1.0);
      // Choose a scale requesting a HIGHER bucket than 1.0: a lower request is
      // intentionally served by the already-ready higher tier (store policy),
      // while a higher request must decode a second tier.
      double s2 = 2.0;
      if (renderer.bucketsFor(imgLaid, s2).join('/') == b1.join('/')) s2 = 3.0;
      expect(renderer.bucketsFor(imgLaid, s2).join('/'), isNot(b1.join('/')),
          reason: 'fogg illustrated page should cross a higher bucket at 2.0 or 3.0');
      final ManagedPageView v1 = await renderer.renderPage(
          page: imgTextPage, scale: 1.0, paper: kPaper);
      final ManagedPageView v2 = await renderer.renderPage(
          page: imgTextPage, scale: s2, paper: kPaper);
      expect(v1.contentTag, isNot(v2.contentTag));
      expect(v1.cacheKey, isNot(v2.cacheKey));
      expect(v2.cacheHit, isFalse);
      expect(identical(v1.record, v2.record), isFalse);
      expect(identical(v1.picture, v2.picture), isFalse);
      expect(renderer.cache.cachedCount, 2);
      final int uniqueImgs = v1.record.recordingTicketCount;
      expect(v2.record.recordingTicketCount, uniqueImgs);
      // Different buckets => separate decoded tiers (unless native cap forces
      // same target, this fogg image is larger than both buckets).
      expect(renderer.store.readyEntries, uniqueImgs * 2);
      expect(renderer.store.pictureRefCount, uniqueImgs * 2);
      final ui.Picture pic1 = v1.picture;
      final ui.Picture pic2 = v2.picture;
      expect(pic1.debugDisposed, isFalse);
      expect(pic2.debugDisposed, isFalse);
      // Retire only the low-scale record: eager root eviction disposes its
      // Picture and frees its tier; the other bucket tier remains live.
      v1.release();
      expect(v1.record.isRetired, isTrue);
      expect(pic1.debugDisposed, isTrue);
      expect(renderer.cache.cachedCount, 1);
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper,
              contentTag: v1.contentTag), isFalse);
      expect(v2.record.isRetired, isFalse);
      expect(pic2.debugDisposed, isFalse);
      expect(renderer.store.readyEntries, uniqueImgs);
      expect(renderer.store.pictureRefCount, uniqueImgs);
      expect(renderer.store.resourcesDisposed, uniqueImgs);
      // Retire second tier: eager root eviction now frees its tier too.
      v2.release();
      expect(renderer.cache.cachedCount, 0);
      expect(renderer.cache.evict(page: imgTextPage, paper: kPaper,
              contentTag: v2.contentTag), isFalse);
      expect(renderer.cache.eagerLastLeaseEvictions, 2);
      expect(v2.record.isRetired, isTrue);
      expect(pic2.debugDisposed, isTrue);
      expect(renderer.store.liveEntries, 0);
      expect(renderer.store.resourcesDisposed, uniqueImgs * 2);
      renderer.dispose();
    });

    test('recording error rolls back retained PictureRefs, temporary borrows and unpublished Picture; renderer remains reusable', () async {
      final EpubManagedPageRenderer failing = EpubManagedPageRenderer.forSource(
        source,
        maxEntries: 8,
        maxBytes: 1 << 30,
        debugAfterPaint: () => throw StateError('simulated recording failure'),
      );
      await expectLater(
        failing.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper),
        throwsStateError,
      );
      expect(failing.cache.cachedCount, 0);
      expect(failing.cache.cachedBytes, 0);
      expect(failing.cache.publishedPictures, 0);
      expect(failing.cache.retiredPictures, 0);
      expect(failing.cache.liveRecordCount, 0);
      expect(failing.store.borrowCount, 0, reason: 'temp borrows released');
      expect(failing.store.pictureRefCount, 0, reason: 'adopted PictureRefs rolled back');
      expect(failing.store.liveEntries, 0, reason: 'real ui.Images disposed after rollback');
      expect(failing.store.readyEntries, 0);
      expect(failing.store.readyBytes, 0);
      expect(failing.store.decodeStarts, greaterThan(0));
      expect(failing.store.resourcesDisposed, failing.store.stats.resourcesReceived);
      failing.dispose();

      // Same source, non-failing renderer works afterwards.
      final EpubManagedPageRenderer ok = EpubManagedPageRenderer.forSource(source);
      final ManagedPageView view =
          await ok.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper);
      expect(view.picture.debugDisposed, isFalse);
      view.release();
      expect(ok.cache.evict(page: imgTextPage, paper: kPaper, contentTag: view.contentTag), isFalse);
      expect(view.record.isRetired, isTrue);
      expect(ok.cache.cachedCount, 0);
      expect(ok.cache.eagerLastLeaseEvictions, 1);
      expect(ok.store.liveEntries, 0);
      ok.dispose();
    });

    test('closed store / closed cache fail fast with StateError and no leaks; missing image bytes skip like old path', () async {
      final EpubManagedPageRenderer closedStore = EpubManagedPageRenderer.forSource(source);
      closedStore.store.dispose();
      await expectLater(
        closedStore.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper),
        throwsStateError,
      );
      expect(closedStore.cache.cachedCount, 0);
      expect(closedStore.cache.publishedPictures, 0);
      expect(closedStore.store.borrowCount, 0);
      expect(closedStore.store.liveEntries, 0);
      closedStore.cache.close();

      final EpubManagedPageRenderer closedCache = EpubManagedPageRenderer.forSource(source);
      closedCache.cache.close();
      await expectLater(
        closedCache.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper),
        throwsStateError,
      );
      expect(closedCache.store.decodeStarts, 0);
      expect(closedCache.store.liveEntries, 0);
      closedCache.dispose();

      // Missing bytes: store acquire returns null (normal failure, not throw);
      // page still records/retires 0 tickets, no image leak, no PictureRef.
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: ManagedPagedPictureCache.bookKeyFor(source),
          maxEntries: 8,
          maxBytes: 1 << 30);
      final EpubManagedImageStore missingStore =
          EpubManagedImageStore(read: (String path) => null);
      final EpubManagedPageRenderer missing = EpubManagedPageRenderer(
          source: source, store: missingStore, cache: cache);
      final ManagedPageView view =
          await missing.renderPage(page: imgTextPage, scale: 1.0, paper: kPaper);
      expect(view.cacheHit, isFalse);
      expect(view.record.recordingTicketCount, 0,
          reason: 'missing images skipped, no tickets');
      expect(missing.store.stats.decodeFailed, greaterThan(0));
      expect(missing.store.liveEntries, 0);
      expect(missing.store.borrowCount, 0);
      expect(missing.store.pictureRefCount, 0);
      expect(missing.store.stats.resourcesReceived, 0);
      final ui.Picture missingPic = view.picture;
      expect(missingPic.debugDisposed, isFalse);
      view.release();
      expect(cache.evict(page: imgTextPage, paper: kPaper, contentTag: view.contentTag), isFalse);
      expect(view.record.isRetired, isTrue);
      expect(cache.cachedCount, 0);
      expect(cache.eagerLastLeaseEvictions, 1);
      expect(missingPic.debugDisposed, isTrue);
      missing.dispose();
    });
  });
}
