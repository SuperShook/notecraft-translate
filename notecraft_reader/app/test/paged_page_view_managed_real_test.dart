// Opt-in real-fogg widget smoke test for PagedPageView(managedRenderer: ...).
// Verifies the real EpubManagedPageRenderer (real codec/Image, real Picture,
// real cache) delivers a content-bearing BookPageCanvas and releases the
// display lease/HD images when the widget is unmounted. No user prefs/process.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_page_renderer.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_page_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real fogg illustrated+text page renders through managedRenderer and releases on dispose', (tester) async {
    final EpubBookSource src = (await tester.runAsync(() async {
      final EpubBookSource s = await EpubBookSource.openPath(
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
      await s.layoutAll();
      return s;
    }))!;
    int page = -1;
    for (int p = 0; p < src.pageCount; p++) {
      final LaidOutPage? pg = src.laidOutAt(p);
      if (pg == null) continue;
      final bool hasImg = pg.items.whereType<ImageItem>().isNotEmpty;
      final bool hasText = pg.items
          .whereType<TextItem>()
          .any((TextItem t) => t.text.trim().isNotEmpty);
      if (hasImg && hasText) {
        page = p;
        break;
      }
    }
    expect(page, greaterThanOrEqualTo(0));
    final EpubManagedPageRenderer renderer =
        EpubManagedPageRenderer.forSource(src, maxEntries: 4);
    addTearDown(() {
      renderer.dispose();
      src.dispose();
    });

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      home: PagedPageView(
        book: src,
        pageIndex: page,
        fit: PagedFit.fitPage,
        zoomMul: 1.0,
        margin: 0,
        paper: const Color(0xFFFFFFFF),
        border: const Color(0xFFE7E2D6),
        showPageNumber: false,
        managedRenderer: renderer,
      ),
    ));

    PageContent? content;
    bool sawPreviewStage = false;
    for (int i = 0; i < 160; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
      content = tester
          .widget<BookPageCanvas>(find.byType(BookPageCanvas))
          .content;
      final int pvLease = renderer.previewCache.ledger.displayLeaseCount;
      final int hdLease = renderer.cache.ledger.displayLeaseCount;
      if (pvLease > 0 && hdLease == 0) sawPreviewStage = true;
      // Wait for the STAGED final state: HD adopted/current, preview lease
      // returned after HD replacement frame, and eager preview-PAGE root
      // evicted/retired (published preview record retired). Thumbnail pixel
      // cache stays warm separately.
      if (content != null &&
          renderer.cache.publishedPictures == 1 &&
          hdLease == 1 &&
          pvLease == 0 &&
          renderer.previewCache.publishedPictures >= 1 &&
          renderer.previewCache.cachedCount == 0 &&
          renderer.previewCache.retiredPictures ==
              renderer.previewCache.publishedPictures) {
        break;
      }
    }
    debugPrint('[t10-real] sawPreviewStage=$sawPreviewStage '
        'hdLeases=${renderer.cache.ledger.displayLeaseCount} '
        'previewLeases=${renderer.previewCache.ledger.displayLeaseCount} '
        'previewPublished=${renderer.previewCache.publishedPictures} '
        'previewRetired=${renderer.previewCache.retiredPictures} '
        'previewCached=${renderer.previewCache.cachedCount}');
    expect(content, isNotNull, reason: 'managed real fogg HD page should arrive');
    expect(renderer.cache.cachedCount, 1);
    expect(renderer.cache.publishedPictures, 1);
    expect(renderer.cache.ledger.displayLeaseCount, 1, reason: 'HD is the sole active display');
    expect(renderer.previewCache.ledger.displayLeaseCount, 0,
        reason: 'preview lease released after HD replacement frame');
    final int previewPublished = renderer.previewCache.publishedPictures;
    expect(previewPublished, greaterThanOrEqualTo(1));
    expect(renderer.previewCache.cachedCount, 0,
        reason: 'preview PAGE root eagerly evicted on last preview view release');
    expect(renderer.previewCache.liveRecordCount, 0);
    expect(renderer.previewCache.retiredPictures, previewPublished);
    expect(renderer.previewCache.eagerLastLeaseEvictions, greaterThanOrEqualTo(previewPublished));
    // Separate 128px thumbnail pixel cache stays warm (not disposed) even though
    // the preview page Picture (and its PreviewPictureRefs) retired.
    expect(renderer.thumbnails.stats.entries, greaterThan(0));
    expect(renderer.thumbnails.stats.pictureRefCount, 0);
    expect(renderer.thumbnails.stats.disposed, 0);
    expect(renderer.store.borrowCount, 0);
    expect(renderer.store.pictureRefCount, greaterThanOrEqualTo(1));
    expect(renderer.store.liveEntries, greaterThanOrEqualTo(1));
    expect(renderer.store.resourcesDisposed, 0);
    final int tickets = renderer.cache.ledger.liveRecords.single.recordingTicketCount;
    final String key = renderer.cache.ledger.liveRecords.single.cacheKey;
    final String tag = key.contains(':#') ? key.split(':#').last : '';
    expect(renderer.store.pictureRefCount, tickets);
    expect(tester.takeException(), isNull);

    // Unmount: State releases the last HD lease -> eager HD policy evicts its
    // own root immediately, disposing the HD Picture and freeing HD images.
    // Preview page record was already eagerly retired when HD replaced it;
    // only thumbnail pixel cache stays warm.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(renderer.cache.ledger.displayLeaseCount, 0);
    expect(renderer.previewCache.ledger.displayLeaseCount, 0);
    expect(renderer.cache.cachedCount, 0, reason: 'eager HD root evicted on last view');
    expect(renderer.cache.evict(page: page, paper: const Color(0xFFFFFFFF), contentTag: tag), isFalse);
    expect(renderer.cache.liveRecordCount, 0);
    expect(renderer.cache.retiredPictures, 1);
    expect(renderer.cache.eagerLastLeaseEvictions, greaterThanOrEqualTo(1));
    expect(renderer.store.pictureRefCount, 0);
    expect(renderer.store.liveEntries, 0);
    expect(renderer.store.resourcesDisposed, tickets);
    expect(renderer.previewCache.cachedCount, 0);
    expect(renderer.previewCache.evict(page: page, paper: const Color(0xFFFFFFFF), contentTag: kManagedPreviewContentTag), isFalse);
    expect(renderer.previewCache.liveRecordCount, 0);
    expect(renderer.previewCache.retiredPictures, previewPublished);
    expect(renderer.previewCache.eagerLastLeaseEvictions, greaterThanOrEqualTo(previewPublished));
    expect(renderer.thumbnails.stats.entries, greaterThan(0));
    expect(renderer.thumbnails.stats.disposed, 0);
    expect(renderer.thumbnails.stats.pictureRefCount, 0);
    expect(tester.takeException(), isNull);
  });
}

