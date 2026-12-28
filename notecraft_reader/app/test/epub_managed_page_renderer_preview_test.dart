// Stage-9 tests: Managed renderer PREVIEW path (128px real thumbnails ->
// real ui.Picture -> independent preview page cache/leases), completely
// isolated from the HD store/cache. Real real-fogg layout; old render/
// PagedVectorCache used only as pixel reference and cleared.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_thumbnail_cache.dart';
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

({int outside, int inside}) _diffRegions(
    Uint8List a, Uint8List b, int w, int h, List<ui.Rect> allowed) {
  expect(a.length, b.length);
  int outside = 0;
  int inside = 0;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int i = (y * w + x) * 4;
      bool differs = false;
      for (int c = 0; c < 4; c++) {
        if (a[i + c] != b[i + c]) {
          differs = true;
          break;
        }
      }
      if (!differs) continue;
      bool ok = false;
      for (final ui.Rect r in allowed) {
        if (x >= r.left && x < r.right && y >= r.top && y < r.bottom) {
          ok = true;
          break;
        }
      }
      if (ok) {
        inside++;
      } else {
        outside++;
      }
    }
  }
  return (outside: outside, inside: inside);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late EpubBookSource source;
  late int imgPage;
  late int textPage;
  late LaidOutPage imgLaid;
  late List<String> imgPaths;
  late String sharedPath;
  late int sharedPageA;
  late int sharedPageB;

  setUpAll(() async {
    source = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await source.layoutAll();
    imgPage = -1;
    textPage = -1;
    int fallbackImg = -1;
    final Map<String, int> firstPageOfPath = <String, int>{};
    sharedPath = '';
    sharedPageA = -1;
    sharedPageB = -1;
    for (int p = 0; p < source.pageCount; p++) {
      final LaidOutPage? pg = source.laidOutAt(p);
      if (pg == null) continue;
      final List<ImageItem> imgs = pg.items.whereType<ImageItem>().toList();
      final bool hasText = pg.items
          .whereType<TextItem>()
          .any((TextItem t) => t.text.trim().isNotEmpty);
      if (imgs.isNotEmpty && hasText && imgPage < 0) imgPage = p;
      if (imgs.isNotEmpty && fallbackImg < 0) fallbackImg = p;
      if (imgs.isEmpty && hasText && textPage < 0) textPage = p;
      for (final ImageItem it in imgs) {
        final int? prev = firstPageOfPath[it.path];
        if (prev != null && prev != p && sharedPath.isEmpty) {
          sharedPath = it.path;
          sharedPageA = prev;
          sharedPageB = p;
        } else {
          firstPageOfPath.putIfAbsent(it.path, () => p);
        }
      }
    }
    if (imgPage < 0) imgPage = fallbackImg;
    expect(imgPage, greaterThanOrEqualTo(0));
    expect(textPage, greaterThanOrEqualTo(0));
    imgLaid = source.laidOutAt(imgPage)!;
    imgPaths = imgLaid.items.whereType<ImageItem>().map((ImageItem i) => i.path).toSet().toList();
    expect(imgPaths, isNotEmpty);
  });

  tearDownAll(() {
    PagedVectorCache.clear();
    source.dispose();
  });

  test('preview page: real 128px thumbnails + real Picture, identical text/geometry outside image boxes, different pixels only inside; HD untouched; lifecycle', () async {
    PagedVectorCache.clear();
    final RenderRequest req = RenderRequest(
        page: imgPage,
        scale: 1.0,
        style: const PageStyle(background: kPaper));
    final EpubVectorPage oldPage = (await source.render(req)) as EpubVectorPage;
    final CachedVectorPage oldCached = PagedVectorCache.of(
        book: source, page: imgPage, paper: kPaper, content: oldPage);
    final PageSize pageSize = source.pageSizeAt(imgPage);
    final Uint8List oldPx = await _rasterize(oldCached.picture, pageSize, kPaper);

    final EpubManagedPageRenderer r = EpubManagedPageRenderer.forSource(source,
        maxEntries: 4, maxBytes: 1 << 30);
    expect(r.ownsThumbnails, isTrue);
    expect(r.ownsPreviewPageCache, isTrue);
    expect(r.previewCache.bookKey, startsWith(kManagedPreviewBookPrefix));
    expect(r.previewCache.bookKey, isNot(r.cache.bookKey));
    final EpubPreviewStats t0 = r.thumbnails.stats;
    expect(t0.decodeStarts, 0);
    expect(r.store.decodeStarts, 0);

    final ManagedPreviewView pv1 =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    expect(pv1.isPreview, isTrue);
    expect(pv1.cacheHit, isFalse);
    expect(pv1.contentTag, kManagedPreviewContentTag);
    expect(pv1.cacheKey, contains(kManagedPreviewBookPrefix));
    expect(pv1.cacheKey, endsWith(':#$kManagedPreviewContentTag'));
    final ManagedPageRecord<ui.Picture> rec = pv1.record;
    final ui.Picture pic = pv1.picture;
    expect(rec.recordingTicketCount, imgPaths.length);
    expect(pic.debugDisposed, isFalse);
    expect(r.previewCache.publishedPictures, 1);
    expect(r.previewCache.cachedCount, 1);
    // HD store/cache completely untouched by preview rendering.
    expect(r.store.decodeStarts, 0, reason: 'preview must not trigger HD decode');
    expect(r.store.liveEntries, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.stats.resourcesReceived, 0);
    expect(r.cache.publishedPictures, 0);
    expect(r.cache.cachedCount, 0);
    // Thumbnail cache decoded real 128px previews; borrows ended, PictureRefs pin.
    final EpubPreviewStats t1 = r.thumbnails.stats;
    expect(t1.decodeStarts, imgPaths.length);
    expect(t1.decodeSucceeded, imgPaths.length);
    expect(t1.borrowCount, 0);
    expect(t1.pictureRefCount, imgPaths.length);
    expect(t1.disposed, 0);
    expect(t1.entries, imgPaths.length);
    // Inspect real preview frame dimensions via cached borrow (hit, no new decode).
    final EpubPreviewBorrow tb = (await r.thumbnails.acquire(
        epoch: source.imageEpoch, path: imgPaths.first))!;
    final ui.Image thumb = tb.image;
    final ImageItem firstImg = imgLaid.items
        .whereType<ImageItem>()
        .firstWhere((ImageItem it) => it.path == imgPaths.first);
    final int nw = firstImg.naturalWidth.round();
    final int nh = firstImg.naturalHeight.round();
    final int expW = nw <= 128 ? nw : 128;
    final int expH = nw <= 128 ? nh : (nh * 128 / nw).round().clamp(1, nh);
    expect(thumb.width, expW);
    expect(thumb.height, expH);
    expect(thumb.debugDisposed, isFalse);
    tb.release();
    expect(r.thumbnails.stats.decodeStarts, imgPaths.length);

    // Preview frame vs old complete frame: differences allowed ONLY inside the
    // laid-out image boxes (same text/vector/frame geometry), and at least the
    // image region must differ (soft preview vs HD).
    final Uint8List pvPx = await _rasterize(pic, pageSize, kPaper);
    final Offset origin = imgLaid.contentOrigin;
    final List<ui.Rect> imageBoxes = <ui.Rect>[
      for (final ImageItem it in imgLaid.items.whereType<ImageItem>())
        ui.Rect.fromLTWH(origin.dx + it.x, origin.dy + it.y, it.width, it.height)
            .inflate(2.0),
    ];
    final ({int outside, int inside}) diff = _diffRegions(
        oldPx, pvPx, pageSize.width.round(), pageSize.height.round(), imageBoxes);
    expect(diff.outside, 0,
        reason: 'preview must not move/change text, vectors or image box layout');
    expect(diff.inside, greaterThan(0),
        reason: '128px preview should visibly differ from HD inside image boxes');

    // Second view reuses same preview record/Picture without re-recording/decoding.
    final ManagedPreviewView pv2 =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    expect(pv2.cacheHit, isTrue);
    expect(identical(pv2.record, rec), isTrue);
    expect(identical(pv2.picture, pic), isTrue);
    expect(r.previewCache.publishedPictures, 1);
    expect(r.thumbnails.stats.decodeStarts, imgPaths.length);
    expect(rec.displayLeaseCount, 2);

    // First view exits: second lease keeps preview-page root/Picture/PictureRefs.
    pv1.release();
    expect(pv1.isReleased, isTrue);
    expect(() => pv1.picture, throwsStateError);
    expect(rec.isRetired, isFalse);
    expect(pic.debugDisposed, isFalse);
    expect(rec.displayLeaseCount, 1);
    expect(rec.isCacheOwned, isTrue);
    expect(r.previewCache.cachedCount, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 1);
    expect(r.previewCache.retiredPictures, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 0);
    expect(r.thumbnails.stats.pictureRefCount, imgPaths.length);
    expect(r.thumbnails.stats.disposed, 0);
    // Manual evict still refuses while pv2 lease is alive.
    expect(r.previewCache.evict(page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(identical(pv2.picture, pic), isTrue);

    // Last preview lease exits: eager preview-PAGE policy evicts its root and
    // retires the preview page Picture (ticket refs released); the separate
    // thumbnail IMAGE cache roots stay warm/resident (not disposed).
    pv2.release();
    pv2.release();
    expect(rec.isRetired, isTrue);
    expect(pic.debugDisposed, isTrue);
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.liveRecordCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.previewCache.manualEvictions, 0);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.borrowCount, 0);
    expect(r.thumbnails.stats.disposed, 0,
        reason: 'thumbnail cache root keeps 128px preview images resident after preview page retire');
    expect(r.thumbnails.stats.entries, imgPaths.length);
    final EpubPreviewBorrow tb2 = (await r.thumbnails.acquire(
        epoch: source.imageEpoch, path: imgPaths.first))!;
    expect(identical(tb2.image, thumb), isTrue);
    expect(thumb.debugDisposed, isFalse);
    tb2.release();
    // Evict thumbnails: now real preview ui.Images dispose once.
    for (final String p in imgPaths) {
      expect(r.thumbnails.evict(epoch: source.imageEpoch, path: p), isTrue);
    }
    expect(thumb.debugDisposed, isTrue);
    expect(r.thumbnails.stats.entries, 0);
    expect(r.thumbnails.stats.disposed, imgPaths.length);
    // Still HD untouched; dispose closes owned preview/thumbnail caches+HD.
    expect(r.store.decodeStarts, 0);
    r.dispose();
    r.dispose();
    expect(r.previewCache.isClosed, isTrue);
    expect(r.thumbnails.isClosed, isTrue);
    expect(r.store.isClosed, isTrue);
    PagedVectorCache.clear();
  });

  test('HD vs preview isolation same page: preview never decodes HD; HD pixels still identical to old base; retiring one side never hurts the other', () async {
    final EpubManagedPageRenderer r = EpubManagedPageRenderer.forSource(source,
        maxEntries: 4, maxBytes: 1 << 30);
    final ManagedPreviewView pv =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pvPic = pv.picture;
    expect(r.store.decodeStarts, 0);
    final ManagedPageView hd =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture hdPic = hd.picture;
    final int hdTickets = hd.record.recordingTicketCount;
    final int pvTickets = pv.record.recordingTicketCount;
    expect(identical(hd.record, pv.record), isFalse);
    expect(identical(hdPic, pvPic), isFalse);
    expect(hd.cacheKey, isNot(pv.cacheKey));
    expect(hd.contentTag, isNot(pv.contentTag));
    expect(r.store.decodeStarts, greaterThan(0));
    expect(r.store.pictureRefCount, hdTickets);
    expect(r.store.liveEntries, hdTickets);
    expect(r.thumbnails.pictureRefCountProxy, pvTickets);
    expect(r.cache.publishedPictures, 1);
    expect(r.previewCache.publishedPictures, 1);
    expect(hdPic.debugDisposed, isFalse);
    expect(pvPic.debugDisposed, isFalse);

    // HD frame still pixel-identical to old base path (same page/scale/paper).
    PagedVectorCache.clear();
    final EpubVectorPage oldPage = (await source.render(RenderRequest(
            page: imgPage,
            scale: 1.0,
            style: const PageStyle(background: kPaper)))) as EpubVectorPage;
    final CachedVectorPage oldCached = PagedVectorCache.of(
        book: source, page: imgPage, paper: kPaper, content: oldPage);
    final PageSize pageSize = source.pageSizeAt(imgPage);
    final Uint8List oldPx = await _rasterize(oldCached.picture, pageSize, kPaper);
    final Uint8List hdPx = await _rasterize(hdPic, pageSize, kPaper);
    int diff = 0;
    for (int i = 0; i < oldPx.length; i++) {
      if (oldPx[i] != hdPx[i]) diff++;
    }
    expect(diff, 0, reason: 'HD managed frame remains pixel-identical to old base');
    PagedVectorCache.clear();

    // Retire PREVIEW only: eager preview-page root eviction disposes preview
    // Picture; thumbnail image roots stay warm; HD picture/store images remain.
    pv.release();
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.evict(
            page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.previewCache.retiredPictures, 1);
    expect(pv.record.isRetired, isTrue);
    expect(pvPic.debugDisposed, isTrue);
    expect(r.thumbnails.pictureRefCountProxy, 0);
    expect(r.thumbnails.disposedCount, 0);
    expect(hdPic.debugDisposed, isFalse);
    expect(hd.record.isRetired, isFalse);
    expect(r.store.pictureRefCount, hdTickets);
    expect(r.store.liveEntries, hdTickets);
    expect(r.store.resourcesDisposed, 0);
    expect(r.cache.cachedCount, 1);

    // Re-create preview while HD alive: thumbnails are cache hits (no new decode).
    final int thumbStarts = r.thumbnails.decodeStarts;
    final ManagedPreviewView pv2 =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pv2Pic = pv2.picture;
    expect(pv2.cacheHit, isFalse, reason: 'preview page record was evicted');
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(pv2Pic.debugDisposed, isFalse);

    // Retire HD only: HD Picture/store images disposed; preview2 + thumbnail
    // images remain alive (HD eager release does not touch preview caches).
    expect(r.previewCache.cachedCount, 1, reason: 'pv2 preview root still displayed');
    hd.release();
    expect(r.cache.cachedCount, 0);
    expect(r.cache.evict(page: imgPage, paper: kPaper, contentTag: hd.contentTag),
        isFalse);
    expect(r.cache.eagerLastLeaseEvictions, greaterThanOrEqualTo(1));
    expect(hd.record.isRetired, isTrue);
    expect(hdPic.debugDisposed, isTrue);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.resourcesDisposed, hdTickets);
    expect(pv2Pic.debugDisposed, isFalse);
    expect(pv2.record.isRetired, isFalse);
    expect(r.thumbnails.pictureRefCountProxy, pvTickets);
    expect(r.thumbnails.disposedCount, 0);
    expect(r.thumbnails.entriesCount, pvTickets);

    // Retire preview2 last: eager preview root eviction disposes Picture;
    // thumbnail image cache stays warm until renderer dispose.
    pv2.release();
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.evict(
            page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(r.previewCache.eagerLastLeaseEvictions, 2);
    expect(r.previewCache.retiredPictures, 2);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(pv2Pic.debugDisposed, isTrue);
    expect(r.thumbnails.pictureRefCountProxy, 0);
    expect(r.thumbnails.stats.entries, pvTickets);
    expect(r.thumbnails.disposedCount, 0);
    r.dispose(); // owned caches close -> thumbnails disposed once
    expect(r.thumbnails.disposedCount, pvTickets);
    expect(r.thumbnails.entriesCount, 0);
    expect(r.thumbnails.isClosed, isTrue);
    expect(r.previewCache.isClosed, isTrue);
  });

  test('two panes share preview record/leases; same page two papers are separate preview records sharing thumbnail entry; real repeated image across pages shares thumbnail single-flight', () async {
    final EpubManagedPageRenderer r = EpubManagedPageRenderer.forSource(source,
        maxEntries: 4, maxBytes: 1 << 30);
    final ManagedPreviewView a =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ManagedPreviewView b =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final ui.Picture pWhite = a.picture;
    expect(a.cacheHit, isFalse);
    expect(b.cacheHit, isTrue);
    expect(identical(a.record, b.record), isTrue);
    expect(identical(a.picture, b.picture), isTrue);
    expect(a.record.displayLeaseCount, 2);
    expect(r.previewCache.publishedPictures, 1);
    expect(r.thumbnails.decodeStarts, imgPaths.length);
    expect(r.thumbnails.pictureRefCountProxy, imgPaths.length);

    // Same page, different paper -> separate preview page record/Picture, but
    // same thumbnail entries (no new preview image decode).
    final ManagedPreviewView cream =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper2))!;
    final ui.Picture pCream = cream.picture;
    expect(cream.cacheHit, isFalse);
    expect(cream.cacheKey, isNot(a.cacheKey));
    expect(identical(cream.record, a.record), isFalse);
    expect(identical(pCream, pWhite), isFalse);
    expect(r.previewCache.cachedCount, 2);
    expect(r.previewCache.publishedPictures, 2);
    expect(r.thumbnails.decodeStarts, imgPaths.length,
        reason: 'thumbnail entry shared across preview page records');
    expect(r.thumbnails.pictureRefCountProxy, imgPaths.length * 2);
    // Two leases on white record + one on cream. First release leaves one
    // lease, so the shared white preview root/Picture stays cached and alive.
    a.release();
    expect(r.previewCache.cachedCount, 2);
    expect(a.record.displayLeaseCount, 1);
    expect(a.record.isRetired, isFalse);
    expect(pWhite.debugDisposed, isFalse);
    expect(r.previewCache.eagerLastLeaseEvictions, 0);
    b.release();
    // Last white lease exits -> eager preview root eviction retires white.
    expect(r.previewCache.cachedCount, 1, reason: 'only cream preview root remains');
    expect(r.previewCache.evict(page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(a.record.isRetired, isTrue);
    expect(pWhite.debugDisposed, isTrue);
    expect(pCream.debugDisposed, isFalse);
    expect(cream.record.displayLeaseCount, 1);
    expect(r.thumbnails.pictureRefCountProxy, imgPaths.length);
    expect(r.thumbnails.disposedCount, 0);
    cream.release();
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.evict(page: imgPage, paper: kPaper2, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(r.previewCache.eagerLastLeaseEvictions, 2);
    expect(r.previewCache.retiredPictures, 2);
    expect(cream.record.isRetired, isTrue);
    expect(pCream.debugDisposed, isTrue);
    expect(r.thumbnails.pictureRefCountProxy, 0);
    expect(r.thumbnails.disposedCount, 0, reason: 'thumbnail cache roots persist');
    r.dispose();

    // Real repeated block-image path across different laid-out pages.
    if (sharedPath.isNotEmpty && sharedPageA != sharedPageB) {
      final EpubManagedPageRenderer r2 = EpubManagedPageRenderer.forSource(source,
          maxEntries: 4, maxBytes: 1 << 30);
      final LaidOutPage la = source.laidOutAt(sharedPageA)!;
      final LaidOutPage lb = source.laidOutAt(sharedPageB)!;
      final Set<String> pathsA = la.items
          .whereType<ImageItem>()
          .map((ImageItem i) => i.path)
          .toSet();
      final Set<String> pathsB = lb.items
          .whereType<ImageItem>()
          .map((ImageItem i) => i.path)
          .toSet();
      final int unionCount = pathsA.union(pathsB).length;
      expect(pathsA.contains(sharedPath), isTrue);
      expect(pathsB.contains(sharedPath), isTrue);
      expect(unionCount, lessThan(pathsA.length + pathsB.length),
          reason: 'shared image reduces decoded preview keys across pages');
      final ManagedPreviewView va = (await r2.renderPreviewPage(
              page: sharedPageA, paper: kPaper))!;
      final ManagedPreviewView vb = (await r2.renderPreviewPage(
              page: sharedPageB, paper: kPaper))!;
      expect(va.cacheHit, isFalse);
      expect(vb.cacheHit, isFalse);
      expect(identical(va.record, vb.record), isFalse,
          reason: 'different pages => different preview records');
      final ui.Picture picA = va.picture;
      final ui.Picture picB = vb.picture;
      expect(identical(picA, picB), isFalse);
      expect(r2.thumbnails.decodeStarts, unionCount,
          reason: 'same preview key across pages decoded once (cache/single-flight)');
      expect(r2.thumbnails.decodeRetries, 0);
      expect(r2.thumbnails.readyEntryCount, unionCount);
      expect(r2.thumbnails.pictureRefCountProxy,
          va.record.recordingTicketCount + vb.record.recordingTicketCount);
      expect(r2.thumbnails.borrowCount, 0);
      expect(r2.store.decodeStarts, 0);
      va.release();
      expect(r2.previewCache.cachedCount, 1, reason: 'vb page preview still displayed');
      expect(picA.debugDisposed, isTrue);
      expect(picB.debugDisposed, isFalse);
      vb.release();
      expect(r2.previewCache.cachedCount, 0);
      expect(r2.previewCache.evict(page: sharedPageA, paper: kPaper, contentTag: kManagedPreviewContentTag),
          isFalse);
      expect(r2.previewCache.evict(page: sharedPageB, paper: kPaper, contentTag: kManagedPreviewContentTag),
          isFalse);
      expect(r2.previewCache.eagerLastLeaseEvictions, 2);
      expect(r2.previewCache.retiredPictures, 2);
      expect(picA.debugDisposed, isTrue);
      expect(picB.debugDisposed, isTrue);
      expect(r2.thumbnails.pictureRefCountProxy, 0);
      r2.dispose();
      expect(r2.thumbnails.disposedCount, unionCount);
    } else {
      // real-fogg.epub references some images in multiple XHTML docs, but the
      // laid-out block pages scanned here have unique block paths. Cover the
      // cross-record single-flight sharing with two CONCURRENT preview records
      // for the same laid-out page under different papers: both preview pages
      // miss the preview page cache, both request the same thumbnail keys at
      // the same time, and the thumbnail cache must decode each key only once.
      final EpubManagedPageRenderer rc = EpubManagedPageRenderer.forSource(source,
          maxEntries: 4, maxBytes: 1 << 30);
      final List<ManagedPreviewView?> both = await Future.wait(
          <Future<ManagedPreviewView?>>[
        rc.renderPreviewPage(page: imgPage, paper: kPaper),
        rc.renderPreviewPage(page: imgPage, paper: kPaper2),
      ]);
      final ManagedPreviewView va = both[0]!;
      final ManagedPreviewView vb = both[1]!;
      expect(va.cacheHit, isFalse);
      expect(vb.cacheHit, isFalse);
      expect(va.cacheKey, isNot(vb.cacheKey));
      expect(identical(va.record, vb.record), isFalse);
      expect(identical(va.picture, vb.picture), isFalse);
      expect(rc.thumbnails.decodeStarts, imgPaths.length,
          reason: 'same preview keys across concurrent preview page records decode once');
      expect(rc.thumbnails.decodeRetries, 0);
      expect(rc.thumbnails.readyEntryCount, imgPaths.length);
      expect(rc.thumbnails.pictureRefCountProxy, imgPaths.length * 2);
      expect(rc.thumbnails.borrowCount, 0);
      expect(rc.store.decodeStarts, 0);
      final ui.Picture pa = va.picture;
      final ui.Picture pb = vb.picture;
      va.release();
      expect(rc.previewCache.cachedCount, 1, reason: 'vb paper preview still displayed');
      expect(pa.debugDisposed, isTrue);
      expect(pb.debugDisposed, isFalse);
      vb.release();
      expect(rc.previewCache.cachedCount, 0);
      expect(rc.previewCache.evict(
              page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
          isFalse);
      expect(rc.previewCache.evict(
              page: imgPage, paper: kPaper2, contentTag: kManagedPreviewContentTag),
          isFalse);
      expect(rc.previewCache.eagerLastLeaseEvictions, 2);
      expect(rc.previewCache.retiredPictures, 2);
      expect(pa.debugDisposed, isTrue);
      expect(pb.debugDisposed, isTrue);
      expect(rc.thumbnails.pictureRefCountProxy, 0);
      rc.dispose();
      expect(rc.thumbnails.disposedCount, imgPaths.length);
    }
    expect(r.thumbnails.disposedCount, imgPaths.length);
    expect(r.thumbnails.entriesCount, 0);
  });

  test('preview failure rolls back preview tickets/borrows/Picture; closed/missing paths leak nothing; injected thumbnail/preview caches stay caller-owned', () async {
    final EpubManagedPageRenderer failing = EpubManagedPageRenderer.forSource(source,
        maxEntries: 4,
        maxBytes: 1 << 30,
        debugAfterPreviewPaint: () => throw StateError('preview paint failure'));
    await expectLater(
      failing.renderPreviewPage(page: imgPage, paper: kPaper),
      throwsStateError,
    );
    expect(failing.previewCache.cachedCount, 0);
    expect(failing.previewCache.cachedBytes, 0);
    expect(failing.previewCache.publishedPictures, 0);
    expect(failing.previewCache.retiredPictures, 0);
    expect(failing.previewCache.liveRecordCount, 0);
    expect(failing.thumbnails.borrowCount, 0, reason: 'temp preview borrows released');
    expect(failing.thumbnails.pictureRefCountProxy, 0,
        reason: 'adopted preview PictureRefs rolled back');
    expect(failing.store.decodeStarts, 0, reason: 'preview failure never touches HD');
    expect(failing.store.liveEntries, 0);
    // Thumbnail decode succeeded into cache roots (no leak: no credentials, disposed on close).
    expect(failing.thumbnails.decodeStarts, imgPaths.length);
    expect(failing.thumbnails.disposedCount, 0);
    failing.dispose();
    expect(failing.thumbnails.disposedCount, imgPaths.length);
    expect(failing.thumbnails.entriesCount, 0);

    // Missing preview bytes: page still records with zero tickets, images skipped.
    final EpubManagedThumbnailCache missingThumb =
        EpubManagedThumbnailCache(read: (String p) => null);
    final ManagedPagedPictureCache externalPreviewCache = ManagedPagedPictureCache(
        bookKey: 'preview|external-test');
    final EpubManagedPageRenderer rMissing = EpubManagedPageRenderer.forSource(
      source,
      maxEntries: 4,
      maxBytes: 1 << 30,
      thumbnails: missingThumb,
      previewPageCache: externalPreviewCache,
    );
    expect(rMissing.ownsThumbnails, isFalse);
    expect(rMissing.ownsPreviewPageCache, isFalse);
    final ManagedPreviewView mv =
        (await rMissing.renderPreviewPage(page: imgPage, paper: kPaper))!;
    expect(mv.record.recordingTicketCount, 0, reason: 'missing previews skipped');
    final ui.Picture mvPic = mv.picture;
    expect(mvPic.debugDisposed, isFalse);
    expect(missingThumb.stats.decodeFailed, imgPaths.length);
    expect(missingThumb.borrowCount, 0);
    expect(missingThumb.stats.pictureRefCount, 0);
    expect(missingThumb.disposedCount, 0);
    expect(rMissing.store.decodeStarts, 0);
    mv.release();
    expect(externalPreviewCache.cachedCount, 0);
    expect(externalPreviewCache.evict(
            page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag),
        isFalse);
    expect(externalPreviewCache.eagerLastLeaseEvictions, 1);
    expect(mvPic.debugDisposed, isTrue);
    rMissing.dispose();
    // Injected caches are caller-owned: NOT closed by renderer.dispose().
    expect(missingThumb.isClosed, isFalse);
    expect(externalPreviewCache.isClosed, isFalse);
    missingThumb.close();
    externalPreviewCache.close();

    // Disposed renderer / closed preview or thumbnail cache fails fast, no borrows.
    final EpubManagedPageRenderer closed = EpubManagedPageRenderer.forSource(source);
    closed.dispose();
    expect(closed.thumbnails.isClosed, isTrue);
    expect(closed.previewCache.isClosed, isTrue);
    await expectLater(
        closed.renderPreviewPage(page: imgPage, paper: kPaper), throwsStateError);
    expect(closed.thumbnails.borrowCount, 0);
    expect(closed.previewCache.cachedCount, 0);
    expect(closed.store.liveEntries, 0);

    final EpubManagedPageRenderer extClosed =
        EpubManagedPageRenderer.forSource(source);
    extClosed.thumbnails.close();
    await expectLater(extClosed.renderPreviewPage(page: imgPage, paper: kPaper),
        throwsStateError);
    expect(extClosed.previewCache.publishedPictures, 0);
    expect(extClosed.store.decodeStarts, 0);
    extClosed.dispose();
  });
}

extension on EpubManagedThumbnailCache {
  // Read-only diagnostic aliases so tests state intent clearly.
  int get pictureRefCountProxy => stats.pictureRefCount;
  int get borrowCount => stats.borrowCount;
  int get entriesCount => stats.entries;
  int get readyEntryCount => stats.readyEntries;
}
