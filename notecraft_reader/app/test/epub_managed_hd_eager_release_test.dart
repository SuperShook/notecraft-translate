// Stage-13 focused tests: eager HD release-on-last-display-view.
// Real fogg layout + real ui.Image/ui.Picture. Warm preview/thumbnail caches
// are intentionally untouched; only the HD page-cache root is evicted when
// the last display lease of that exact record is returned.

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EpubBookSource source;
  late int imgPage;

  setUpAll(() async {
    source = await EpubBookSource.openPath(
      'assets/books/real-fogg.epub',
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
    );
    await source.layoutAll();
    imgPage = -1;
    for (int p = 0; p < source.pageCount; p++) {
      final LaidOutPage? pg = source.laidOutAt(p);
      if (pg != null && pg.items.whereType<ImageItem>().isNotEmpty) {
        imgPage = p;
        break;
      }
    }
    expect(imgPage, greaterThanOrEqualTo(0));
  });

  tearDownAll(() => source.dispose());

  test('a: single image page — release returns lease then eagerly evicts HD root, disposes Picture, frees PictureRefs/HD images; idempotent', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView v =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture pic = v.picture;
    final ManagedPageRecord<ui.Picture> rec = v.record;
    final int tickets = rec.recordingTicketCount;
    expect(tickets, greaterThanOrEqualTo(1));
    expect(rec.isRetired, isFalse);
    expect(rec.displayLeaseCount, 1);
    expect(rec.isCacheOwned, isTrue);
    expect(rec.recordingTicketCount, tickets);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(r.store.liveEntries, tickets);
    expect(r.store.readyEntries, tickets);
    expect(r.store.readyBytes, greaterThan(0));
    expect(r.store.pictureRefCount, tickets);
    expect(r.store.borrowCount, 0);
    expect(r.store.resourcesDisposed, 0);
    expect(pic.debugDisposed, isFalse);

    v.release();
    expect(v.isReleased, isTrue);
    expect(() => v.picture, throwsStateError);
    // Last display lease returned -> eager HD root eviction -> retire.
    expect(r.cache.cachedCount, 0, reason: 'HD root eagerly evicted');
    expect(r.cache.cachedBytes, 0);
    expect(r.cache.ledger.displayLeaseCount, 0);
    expect(r.cache.liveRecordCount, 0);
    expect(rec.isRetired, isTrue);
    expect(rec.isCacheOwned, isFalse);
    expect(pic.debugDisposed, isTrue);
    expect(r.cache.retiredPictures, 1);
    expect(r.cache.retiredTicketCount, tickets);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.cache.manualEvictions, 0);
    expect(r.cache.budgetEvictions, 0);
    expect(r.cache.forcedLeasedEvictions, 0);
    // PictureRefs released -> real HD ui.Images disposed.
    expect(r.store.pictureRefCount, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, tickets);
    expect(r.cache.evict(page: imgPage, paper: kPaper, contentTag: v.contentTag), isFalse);

    // Idempotent second release: no extra retire/eviction/dispose.
    v.release();
    v.release();
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.cache.retiredPictures, 1);
    expect(r.store.resourcesDisposed, tickets);
    r.dispose();
  });

  test('b+c: two panes share record; first release protected by remaining lease; hit while one lease lives; last release reclaims; next render redecodes fresh', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView a =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ManagedPageView b =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture pic1 = a.picture;
    final ManagedPageRecord<ui.Picture> rec1 = a.record;
    final int tickets = rec1.recordingTicketCount;
    expect(b.cacheHit, isTrue);
    expect(identical(b.record, rec1), isTrue);
    expect(identical(b.picture, pic1), isTrue);
    expect(rec1.displayLeaseCount, 2);
    expect(r.cache.cachedCount, 1);
    final int hdDecodes = r.store.decodeStarts;

    // First pane exits: not last lease -> root must remain, HD images pinned.
    a.release();
    expect(rec1.isRetired, isFalse);
    expect(rec1.displayLeaseCount, 1);
    expect(rec1.isCacheOwned, isTrue);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.ledger.displayLeaseCount, 1);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(pic1.debugDisposed, isFalse);
    expect(r.store.pictureRefCount, tickets);
    expect(r.store.liveEntries, tickets);
    expect(r.store.readyBytes, greaterThan(0));
    expect(r.store.resourcesDisposed, 0);

    // New pane requests same key while B still views it -> genuine cache hit,
    // no new record/decode, independent third lease.
    final ManagedPageView c =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    expect(c.cacheHit, isTrue);
    expect(identical(c.record, rec1), isTrue);
    expect(identical(c.picture, pic1), isTrue);
    expect(rec1.displayLeaseCount, 2);
    expect(r.cache.publishedPictures, 1);
    expect(r.store.decodeStarts, hdDecodes);

    // B exits -> C still protects.
    b.release();
    expect(rec1.isRetired, isFalse);
    expect(rec1.displayLeaseCount, 1);
    expect(r.cache.cachedCount, 1);
    expect(pic1.debugDisposed, isFalse);
    expect(r.store.liveEntries, tickets);
    expect(r.cache.eagerLastLeaseEvictions, 0);

    // Last lease exits -> eager reclaim.
    c.release();
    expect(rec1.isRetired, isTrue);
    expect(rec1.displayLeaseCount, 0);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(pic1.debugDisposed, isTrue);
    expect(r.store.liveEntries, 0);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.resourcesDisposed, tickets);

    // Next request after eviction is a fresh miss; decodes HD again and works.
    final ManagedPageView d =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture pic2 = d.picture;
    expect(d.cacheHit, isFalse);
    expect(identical(d.record, rec1), isFalse);
    expect(identical(pic2, pic1), isFalse);
    expect(r.cache.cachedCount, 1);
    expect(r.store.decodeStarts, greaterThan(hdDecodes));
    expect(r.store.liveEntries, d.record.recordingTicketCount);
    expect(pic2.debugDisposed, isFalse);
    d.release();
    expect(pic2.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.cache.eagerLastLeaseEvictions, 2);
    r.dispose();
  });

  test('d: two HD page records sharing one decoded image — first eager release disposes only its Picture, store image stays pinned by second record; second release disposes store image', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView first =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture p1 = first.picture;
    final int tickets = first.record.recordingTicketCount;
    final int decodesAfterFirst = r.store.decodeStarts;
    final int refsAfterFirst = r.store.pictureRefCount;
    expect(refsAfterFirst, tickets);
    final ManagedPageView second =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper2);
    final ui.Picture p2 = second.picture;
    expect(second.cacheHit, isFalse);
    expect(identical(second.record, first.record), isFalse);
    expect(identical(p2, p1), isFalse);
    expect(r.cache.cachedCount, 2);
    expect(r.store.decodeStarts, decodesAfterFirst,
        reason: 'same epoch/path/bucket ready HD entry reused by second record');
    expect(r.store.pictureRefCount, refsAfterFirst * 2);

    // First record's last lease goes: only its root retires; shared HD image
    // still has the second record PictureRef.
    first.release();
    expect(first.record.isRetired, isTrue);
    expect(p1.debugDisposed, isTrue);
    expect(p2.debugDisposed, isFalse);
    expect(second.record.isRetired, isFalse);
    expect(r.cache.cachedCount, 1);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.store.readyEntries, greaterThanOrEqualTo(1));
    expect(r.store.pictureRefCount, refsAfterFirst);
    expect(r.store.liveEntries, greaterThanOrEqualTo(1));
    expect(r.store.resourcesDisposed, 0);

    // Second record's last lease goes: root retires -> refs 0 -> HD images disposed.
    second.release();
    expect(second.record.isRetired, isTrue);
    expect(p2.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, 2);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.readyBytes, 0);
    expect(r.store.resourcesDisposed, refsAfterFirst);
    r.dispose();
  });

  test('f: HD eager eviction forces HD re-decode on next render; preview page also retires eagerly; warm thumbnail pixel cache is not re-decoded or evicted', () async {
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    // Preview path first establishes warm thumbnail entries + preview root.
    final ManagedPreviewView pv =
        (await r.renderPreviewPage(page: imgPage, paper: kPaper))!;
    final int thumbStarts = r.thumbnails.decodeStarts;
    final int thumbEntries = r.thumbnails.stats.entries;
    final int thumbBytes = r.thumbnails.liveBytes;
    final int previewTickets = r.thumbnails.stats.pictureRefCount;
    expect(thumbStarts, greaterThan(0));
    expect(thumbEntries, thumbStarts);
    pv.release();
    // Preview PAGE also retires eagerly on last view; its PreviewPictureRefs
    // are released but the thumbnail pixel cache stays warm (not disposed).
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.disposedCount, 0);

    final ManagedPageView v1 =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture p1 = v1.picture;
    final int hdStarts1 = r.store.decodeStarts;
    expect(hdStarts1, greaterThan(0));
    expect(r.cache.cachedCount, 1);
    expect(r.previewCache.cachedCount, 0);
    v1.release();
    expect(p1.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, 1);
    expect(r.store.liveEntries, 0);
    expect(r.store.resourcesDisposed, hdStarts1);
    // Preview page already eagerly retired; its warm thumbnail pixels remain
    // untouched by HD eager release (no re-decode, refs already released).
    expect(r.previewCache.cachedCount, 0);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.previewCache.ledger.displayLeaseCount, 0);
    expect(r.previewCache.eagerLastLeaseEvictions, 1);
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.liveBytes, thumbBytes);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.disposedCount, 0);
    expect(previewTickets, greaterThan(0));

    final ManagedPageView v2 =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture p2 = v2.picture;
    expect(v2.cacheHit, isFalse);
    expect(identical(p2, p1), isFalse);
    expect(r.store.decodeStarts, greaterThan(hdStarts1),
        reason: 'HD re-decoded after eager root eviction');
    expect(r.cache.cachedCount, 1);
    // Thumbnail cache was not re-decoded by either HD render or eviction.
    expect(r.thumbnails.decodeStarts, thumbStarts);
    expect(r.thumbnails.stats.entries, thumbEntries);
    expect(r.thumbnails.liveBytes, thumbBytes);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.previewCache.cachedCount, 0);
    v2.release();
    expect(p2.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);

    // Preview page root was already eagerly retired; manual evict is false.
    // Thumbnail pixels remain warm until their own cache is closed.
    expect(r.previewCache.evict(
        page: imgPage, paper: kPaper, contentTag: kManagedPreviewContentTag), isFalse);
    expect(r.previewCache.retiredPictures, 1);
    expect(r.thumbnails.stats.pictureRefCount, 0);
    expect(r.thumbnails.disposedCount, 0, reason: 'thumbnail cache roots persist');
    r.dispose();
    expect(r.thumbnails.disposedCount, thumbEntries);
    expect(r.thumbnails.stats.entries, 0);
  });

  test('late release after renderer dispose/cache close: harmless, idempotent, no throw or double dispose; stale old record cannot evict replaced root', () async {
    // Renderer disposed while a view still owns its lease.
    final EpubManagedPageRenderer r =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView late =
        await r.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture latePic = late.picture;
    final ManagedPageRecord<ui.Picture> lateRec = late.record;
    final int tickets = lateRec.recordingTicketCount;
    r.dispose();
    expect(r.cache.isClosed, isTrue);
    // Closing cache detaches its root; view lease still keeps record/picture
    // alive until it returns (never invalidate a live view early).
    expect(lateRec.isRetired, isFalse);
    expect(latePic.debugDisposed, isFalse);
    expect(lateRec.displayLeaseCount, 1);
    late.release(); // cache closed -> callback harmless false; ledger retires once.
    late.release();
    expect(lateRec.isRetired, isTrue);
    expect(latePic.debugDisposed, isTrue);
    expect(r.cache.cachedCount, 0);
    expect(r.cache.eagerLastLeaseEvictions, 0);
    expect(r.store.borrowCount, 0);
    expect(r.store.pictureRefCount, 0);
    expect(r.store.liveEntries, 0);
    expect(r.store.resourcesDisposed, tickets);
    expect(tickets, greaterThanOrEqualTo(1));

    // Explicit cache.close() while two views exist; both releases harmless.
    final EpubManagedPageRenderer r2 =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView a =
        await r2.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ManagedPageView b =
        await r2.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ui.Picture pA = a.picture;
    r2.cache.close();
    a.release();
    expect(pA.debugDisposed, isFalse, reason: 'B lease still holds record after cache close');
    b.release();
    expect(pA.debugDisposed, isTrue);
    expect(r2.cache.cachedCount, 0);
    expect(r2.store.pictureRefCount, 0);
    r2.dispose();

    // Same-key replacement identity guard: an old record's late release must
    // NOT evict a newer cached record that now occupies the same key.
    final EpubManagedPageRenderer r3 =
        EpubManagedPageRenderer.forSource(source, maxEntries: 8, maxBytes: 1 << 30);
    final ManagedPageView oldView =
        await r3.renderPage(page: imgPage, scale: 1.0, paper: kPaper);
    final ManagedPageRecord<ui.Picture> oldRec = oldView.record;
    final ui.Picture oldPic = oldView.picture;
    // Detach old root while its lease stays alive so a fresh record can publish
    // at the same key (old lease remains valid on oldRec).
    expect(
        r3.cache.evict(
            page: imgPage,
            paper: kPaper,
            contentTag: oldView.contentTag,
            includeLeased: true),
        isTrue);
    expect(oldRec.isRetired, isFalse);
    final ManagedPageRecord<ui.Picture> newRec = r3.cache.recordPage(
      page: imgPage,
      paper: kPaper,
      contentTag: oldView.contentTag,
      paint: (ui.Canvas canvas, ManagedPageRecordingSession<ui.Picture> session) {
        canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 900, 1350),
            ui.Paint()..color = kPaper);
      },
    );
    final ui.Picture newPic = newRec.payload;
    expect(identical(newRec, oldRec), isFalse);
    expect(newRec.displayLeaseCount, 0);
    expect(newRec.isCacheOwned, isTrue);
    final int eagerBefore = r3.cache.eagerLastLeaseEvictions;
    oldView.release();
    expect(oldRec.isRetired, isTrue, reason: 'old detached record retires on its last lease');
    expect(oldPic.debugDisposed, isTrue);
    // Identity guard: old callback must not evict newRec (same key, no lease).
    expect(r3.cache.cachedCount, 1);
    expect(identical(r3.cache.peekRecord(
        page: imgPage, paper: kPaper, contentTag: oldView.contentTag), newRec),
        isTrue);
    expect(newRec.isRetired, isFalse);
    expect(newPic.debugDisposed, isFalse);
    expect(r3.cache.eagerLastLeaseEvictions, eagerBefore);
    expect(r3.cache.evict(
        page: imgPage, paper: kPaper, contentTag: oldView.contentTag), isTrue);
    expect(newRec.isRetired, isTrue);
    expect(newPic.debugDisposed, isTrue);
    r3.dispose();
  });
}
