// Experimental managed block-image page renderer (stage 6).
//
// Independent of the production render() / PagedVectorCache / PagedPageView.
// Nothing in the reader imports this yet and no user switch/env is added.
//
// Pipeline for one laid-out EPUB page:
//   1. read `source.laidOutAt(page)`; block-level ImageItems only (inline
//      images / vector art / text are still painted by the existing
//      `paintLaidOutPage` exactly as before);
//   2. compute width buckets with the SAME `decodeWidthFor` rule as the old
//      render (`displayWidthPx = item.width * scale`, dpr 1.0, nativeWidth).
//      contentTag = buckets.join('/') (EpubVectorPage.tag rule, zoom itself
//      never enters the cache key — only the buckets it produces do);
//   3. cache hit: return a new independent ManagedDisplayLease on the cached
//      record without re-recording or acquiring HD images;
//   4. cache miss: acquire one borrow per unique path at the maximum bucket
//      needed on this page through EpubManagedImageStore (parallel, store is
//      single-flight). Record a real ui.Picture via ManagedPagedPictureCache:
//      `paintLaidOutPage` is called with a resolver returning the borrowed
//      ui.Image; the first time each unique path is actually drawn, its
//      borrow.retainForPicture() is registered on the recording session.
//      Missing/failed images resolve to null (old behaviour: skip drawing that
//      image, no ticket, no leak).
//   5. publish the real Picture (tickets owned by the page record), release
//      the temporary display borrows in finally (PictureRefs keep the HD
//      images alive), then acquire/return a display lease for the caller.
//   6. Any recording/decode error: cache rolls back adopted tickets and
//      disposes the unpublished Picture; this renderer releases every
//      temporary borrow it acquired; the error is rethrown. A closed store is
//      a hard error (StateError), not a silent text-only page.
//
// Callers own releasing the returned ManagedPageView.release() exactly once
// per view. The page Picture/Images retire via the ledger once the cache root
// is evicted/cleared/closed AND every display lease is released.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../engines/book_locator.dart';
import '../../reader/paged/managed_paged_picture_cache.dart';
import 'managed_page_leases.dart';
import 'epub_image_provider.dart' show decodeWidthFor;
import 'epub_layout.dart';
import 'epub_managed_image_store.dart';
import 'epub_managed_thumbnail_cache.dart';
import 'epub_source.dart';

/// Preview page cache content tag: previews never share a key with HD pages.
const String kManagedPreviewContentTag = 'preview128';
const String kManagedPreviewBookPrefix = 'preview|';

List<NativeSceneMotion> _motionsFor(LaidOutPage page) => nativeSceneMotionsFor(page);

/// One displayed managed HD page (a display lease plus its bucket metadata).
/// Eager HD policy: the last display lease returned evicts this record's HD
/// cache root; warm preview/thumbnail caches are intentionally different.
class ManagedPageView {
  ManagedPageView._({
    required this.lease,
    required this.page,
    required this.pageSize,
    required this.buckets,
    required this.contentTag,
    required this.cacheKey,
    required this.cacheHit,
    this.onDisplayLeaseReleased,
    this.motions = const <NativeSceneMotion>[],
    this.layout,
    this.colors,
  });

  final LaidOutPage? layout;
  final LayoutColors? colors;

  /// Native animated scene motions retained by this page record. Static
  /// pages have no entries; rendering the page picture is unchanged.
  final List<NativeSceneMotion> motions;

  /// Called after this view's display lease has been returned (see release).
  final void Function(ManagedDisplayLease<ui.Picture> lease)?
  onDisplayLeaseReleased;
  bool _released = false;

  /// Test-only constructor for widget/lifecycle fakes that own a real
  /// ManagedDisplayLease from a ManagedPageLedger. Production callers get
  /// views from [EpubManagedPageRenderer.renderPage].
  factory ManagedPageView.forTesting({
    required ManagedDisplayLease<ui.Picture> lease,
    required int page,
    required PageSize pageSize,
    required List<int> buckets,
    required String contentTag,
    required String cacheKey,
    required bool cacheHit,
    void Function(ManagedDisplayLease<ui.Picture> lease)?
    onDisplayLeaseReleased,
    List<NativeSceneMotion> motions = const <NativeSceneMotion>[],
  }) => ManagedPageView._(
    lease: lease,
    page: page,
    pageSize: pageSize,
    buckets: buckets,
    contentTag: contentTag,
    cacheKey: cacheKey,
    cacheHit: cacheHit,
    onDisplayLeaseReleased: onDisplayLeaseReleased,
    motions: motions,
  );

  final ManagedDisplayLease<ui.Picture> lease;
  final int page;
  final PageSize pageSize;

  /// Per-ImageItem decode buckets in page item order (same as old render).
  final List<int> buckets;

  /// buckets.join('/') (empty for text-only pages).
  final String contentTag;
  final String cacheKey;

  /// True when this view reused an already cached record (no new recording).
  final bool cacheHit;

  bool get isReleased => _released || lease.isReleased;
  ManagedPageRecord<ui.Picture> get record => lease.record;
  ui.Picture get picture => lease.payload;
  int get generation => lease.generation;
  int get serial => lease.serial;

  /// Paint the recorded static picture and, when the layout contains a native
  /// animated geometry scene, overlay its layers rotated by [elapsedMs].
  void paint(ui.Canvas canvas, {int elapsedMs = 0}) {
    canvas.drawPicture(picture);
    final LaidOutPage? laid = layout;
    final LayoutColors? ink = colors;
    if (laid == null || ink == null || motions.isEmpty) return;
    for (final NativeSceneMotion m in motions) {
      final double radians =
          nativeSceneAngleDegrees(m, elapsedMs) * math.pi / 180;
      paintLaidOutPage(
        canvas,
        LaidOutPage(
          size: pageSize,
          items: m.layers,
          contentOrigin: laid.contentOrigin,
        ),
        colors: ink,
        sceneAngles: <int, double>{m.sceneId: radians},
      );
    }
  }

  /// Alias for [paint].
  void draw(ui.Canvas canvas) => paint(canvas);

  /// Release this view's display lease. Idempotent. Eager HD release-on-last-
  /// view: after returning the lease, the renderer is notified; only when this
  /// was the last display lease of this exact cached HD record does it evict
  /// that HD root (other views' leases always protect it; never forced).
  /// Retiring the root disposes the HD Picture, releases its PictureRefs and
  /// then lets the HD store dispose/remove images with no owners. Text-only
  /// (zero-ticket) records retire the same way. Late calls after renderer/
  /// cache disposal or replacement are harmless (no throw, no double dispose).
  /// Preview views deliberately keep their soft cache root (warm preview).
  void release() {
    if (_released) return;
    _released = true;
    lease.release();
    onDisplayLeaseReleased?.call(lease);
  }
}

/// One displayed PREVIEW page: a real recorded ui.Picture whose block images
/// were drawn from the 128px thumbnail cache. Clearly a preview, never HD.
class ManagedPreviewView {
  ManagedPreviewView._({
    required this.lease,
    required this.page,
    required this.pageSize,
    required this.contentTag,
    required this.cacheKey,
    required this.cacheHit,
    this.onDisplayLeaseReleased,
  });

  /// Test-only constructor for staged preview/HD widget fakes.
  factory ManagedPreviewView.forTesting({
    required ManagedDisplayLease<ui.Picture> lease,
    required int page,
    required PageSize pageSize,
    required String contentTag,
    required String cacheKey,
    required bool cacheHit,
    void Function(ManagedDisplayLease<ui.Picture> lease)?
    onDisplayLeaseReleased,
  }) => ManagedPreviewView._(
    lease: lease,
    page: page,
    pageSize: pageSize,
    contentTag: contentTag,
    cacheKey: cacheKey,
    cacheHit: cacheHit,
    onDisplayLeaseReleased: onDisplayLeaseReleased,
  );

  /// Called after this preview view's display lease has been returned.
  final void Function(ManagedDisplayLease<ui.Picture> lease)?
  onDisplayLeaseReleased;
  bool _released = false;

  final ManagedDisplayLease<ui.Picture> lease;
  final int page;
  final PageSize pageSize;

  /// Always [kManagedPreviewContentTag] — preview page cache key never equals
  /// an HD page key (separate preview cache instance/bookKey prefix too).
  final String contentTag;
  final String cacheKey;
  final bool cacheHit;

  bool get isPreview => true;
  bool get isReleased => _released || lease.isReleased;
  ManagedPageRecord<ui.Picture> get record => lease.record;
  ui.Picture get picture => lease.payload;
  int get generation => lease.generation;
  int get serial => lease.serial;

  /// Paint the preview page's real ui.Picture (same page geometry as old/HD).
  void paint(ui.Canvas canvas) {
    canvas.drawPicture(picture);
  }

  void draw(ui.Canvas canvas) => paint(canvas);

  /// Release this preview view's display lease. Idempotent. Eager preview-
  /// page release-on-last-view: after returning the lease, the renderer is
  /// notified; only when this was the last display lease of this exact cached
  /// preview page record does it evict that preview-page root (other views'
  /// leases protect it; never forced). Retiring the preview Picture releases
  /// its PreviewPictureRefs, but the persistent 128px thumbnail IMAGE cache
  /// stays warm under its own soft budget, so re-entering re-records the
  /// preview page without re-decoding thumbnails. HD cache/store are untouched.
  void release() {
    if (_released) return;
    _released = true;
    lease.release();
    onDisplayLeaseReleased?.call(lease);
  }
}

/// Owns a real store + managed page cache for one EpubBookSource (experiment).
class EpubManagedPageRenderer {
  EpubManagedPageRenderer({
    required this.source,
    required this.store,
    required this.cache,
    EpubManagedThumbnailCache? thumbnails,
    ManagedPagedPictureCache? previewPageCache,
    this.debugAfterPaint,
    this.debugAfterPreviewPaint,
  }) : _ownsThumbnails = thumbnails == null,
       _ownsPreviewPageCache = previewPageCache == null {
    this.thumbnails =
        thumbnails ??
        EpubManagedThumbnailCache(
          read: (String path) => source.imageBytes(path),
        );
    previewCache =
        previewPageCache ??
        ManagedPagedPictureCache(
          bookKey:
              '$kManagedPreviewBookPrefix${ManagedPagedPictureCache.bookKeyFor(source)}',
        );
  }

  /// Convenience experimental factory: creates a real EpubManagedImageStore
  /// (reading bytes from the already-parsed source) and an instance cache
  /// keyed with the same bookKey convention as the old cache.
  factory EpubManagedPageRenderer.forSource(
    EpubBookSource source, {
    int maxEntries = ManagedPagedPictureCache.kDefaultMaxEntries,
    int maxBytes = ManagedPagedPictureCache.kDefaultMaxBytes,
    int Function(ui.Picture picture)? bytesOf,
    EpubManagedThumbnailCache? thumbnails,
    ManagedPagedPictureCache? previewPageCache,
    void Function()? debugAfterPaint,
    void Function()? debugAfterPreviewPaint,
  }) {
    final EpubManagedImageStore store = EpubManagedImageStore(
      read: (String path) => source.imageBytes(path),
    );
    final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
      bookKey: ManagedPagedPictureCache.bookKeyFor(source),
      maxEntries: maxEntries,
      maxBytes: maxBytes,
      bytesOf: bytesOf,
    );
    return EpubManagedPageRenderer(
      source: source,
      store: store,
      cache: cache,
      thumbnails: thumbnails,
      previewPageCache: previewPageCache,
      debugAfterPaint: debugAfterPaint,
      debugAfterPreviewPaint: debugAfterPreviewPaint,
    );
  }

  final EpubBookSource source;
  final EpubManagedImageStore store;
  final ManagedPagedPictureCache cache;

  /// Independent 128px preview image cache. Injected instances stay owned by
  /// the caller (dispose() will NOT close them); a default one is created and
  /// owned by this renderer.
  late final EpubManagedThumbnailCache thumbnails;

  /// Independent PREVIEW page cache (separate instance + preview bookKey
  /// prefix + preview128 tag). Injected instances stay caller-owned.
  late final ManagedPagedPictureCache previewCache;
  final bool _ownsThumbnails;
  final bool _ownsPreviewPageCache;
  bool get ownsThumbnails => _ownsThumbnails;
  bool get ownsPreviewPageCache => _ownsPreviewPageCache;
  bool _disposed = false;

  /// Test-only hook invoked inside the paint callback after the page was
  /// drawn (tickets already adopted) but before the Picture is published.
  /// Throwing here exercises real rollback of PictureRefs/borrows/Picture.
  final void Function()? debugAfterPaint;

  /// Preview-recording counterpart of [debugAfterPaint]; if null falls back to
  /// [debugAfterPaint].
  final void Function()? debugAfterPreviewPaint;

  /// Compute per-ImageItem buckets with the existing formula.
  List<int> bucketsFor(LaidOutPage laidOut, double scale) {
    final List<int> out = <int>[];
    for (final ImageItem it in laidOut.items.whereType<ImageItem>()) {
      out.add(
        decodeWidthFor(
          displayWidthPx: it.width * scale,
          dpr: 1.0,
          nativeWidth: it.naturalWidth.round(),
        ),
      );
    }
    return out;
  }

  /// Render (or reuse) one page at [scale] for [paper] and return a managed
  /// view holding an independent display lease. Call [ManagedPageView.release].
  Future<ManagedPageView> renderPage({
    required int page,
    required double scale,
    required ui.Color paper,
  }) async {
    if (cache.isClosed) {
      throw StateError('ManagedPagedPictureCache is closed');
    }
    if (store.isClosed) {
      throw StateError('EpubManagedImageStore is closed');
    }
    final LaidOutPage? laidOut = source.laidOutAt(page);
    if (laidOut == null) {
      throw ArgumentError.value(page, 'page', 'page is not laid out');
    }
    final List<int> buckets = bucketsFor(laidOut, scale);
    final String contentTag = buckets.join('/');

    // Cache hit: another view/pane may share the same record; each gets its
    // own independent display lease and no new decode/recording happens.
    ManagedDisplayLease<ui.Picture>? lease = cache.acquireDisplayLease(
      page: page,
      paper: paper,
      contentTag: contentTag,
    );
    if (lease != null) {
      return _hdView(
        lease: lease,
        page: page,
        paper: paper,
        buckets: buckets,
        contentTag: contentTag,
        cacheHit: true,
      );
    }

    // Path -> maximum bucket needed by any ImageItem of this path on the page
    // (same rule as old _bucketByPath).
    final Map<String, int> byPath = <String, int>{};
    {
      int i = 0;
      for (final ImageItem it in laidOut.items.whereType<ImageItem>()) {
        final int b = i < buckets.length ? buckets[i] : 0;
        i++;
        final int? prev = byPath[it.path];
        if (prev == null || b > prev) byPath[it.path] = b;
      }
    }

    // Parallel single-flight decode/borrows for unique paths.
    final List<String> paths = byPath.keys.toList();
    Object? firstError;
    StackTrace? firstStack;
    final List<ManagedImageBorrow<ui.Image>?> acquired =
        await Future.wait<ManagedImageBorrow<ui.Image>?>(
          paths.map((String path) async {
            try {
              return await store.acquire(
                epoch: source.imageEpoch,
                path: path,
                bucket: byPath[path]!,
              );
            } catch (e, st) {
              firstError ??= e;
              firstStack ??= st;
              return null;
            }
          }),
        );
    if (firstError != null) {
      for (final ManagedImageBorrow<ui.Image>? b in acquired) {
        b?.release();
      }
      Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
    }
    final Map<String, ManagedImageBorrow<ui.Image>> borrows =
        <String, ManagedImageBorrow<ui.Image>>{};
    for (int i = 0; i < paths.length; i++) {
      final ManagedImageBorrow<ui.Image>? b = acquired[i];
      if (b != null) borrows[paths[i]] = b;
    }

    ManagedPageRecord<ui.Picture> record;
    try {
      // Re-check after the awaits: another concurrent render may have
      // published this key while our borrows were decoding. Prefer its record.
      lease = cache.acquireDisplayLease(
        page: page,
        paper: paper,
        contentTag: contentTag,
      );
      if (lease != null) {
        return _hdView(
          lease: lease,
          page: page,
          paper: paper,
          buckets: buckets,
          contentTag: contentTag,
          cacheHit: true,
        );
      }
      record = cache.recordPage(
        page: page,
        paper: paper,
        contentTag: contentTag,
        paint:
            (
              ui.Canvas canvas,
              ManagedPageRecordingSession<ui.Picture> session,
            ) {
              final Set<String> retained = <String>{};
              paintLaidOutPage(
                canvas,
                laidOut,
                colors: source.colors,
                skipAnimatedScenes: _motionsFor(laidOut).isNotEmpty,
                resolveImage: (String path) {
                  final ManagedImageBorrow<ui.Image>? borrow = borrows[path];
                  if (borrow == null)
                    return null; // missing/failed: old skip behaviour
                  final ui.Image img = borrow.resource;
                  if (retained.add(path)) {
                    final ManagedPictureRef<ui.Image> ref = borrow
                        .retainForPicture();
                    try {
                      session.recordPictureRef(
                        ref,
                        debugLabel: 'managed:$path@${byPath[path]}',
                      );
                    } catch (_) {
                      ref.release();
                      rethrow;
                    }
                  }
                  return img;
                },
              );
              debugAfterPaint?.call();
            },
      );
    } finally {
      // Temporary display borrows end here; PictureRefs retained above keep
      // each drawn HD image alive until this page record retires.
      for (final ManagedImageBorrow<ui.Image>? b in acquired) {
        b?.release();
      }
    }

    lease = cache.acquireDisplayLease(
      page: page,
      paper: paper,
      contentTag: contentTag,
    );
    if (lease == null) {
      throw StateError(
        'Managed page vanished immediately after publish: page=$page tag=$contentTag',
      );
    }
    assert(identical(lease.record, record));
    return _hdView(
      lease: lease,
      page: page,
      paper: paper,
      buckets: buckets,
      contentTag: contentTag,
      cacheHit: false,
    );
  }

  ManagedPageView _hdView({
    required ManagedDisplayLease<ui.Picture> lease,
    required int page,
    required ui.Color paper,
    required List<int> buckets,
    required String contentTag,
    required bool cacheHit,
  }) => ManagedPageView._(
    lease: lease,
    page: page,
    pageSize: source.pageSizeAt(page),
    buckets: buckets,
    contentTag: contentTag,
    cacheKey: cache.keyFor(page: page, paper: paper, contentTag: contentTag),
    cacheHit: cacheHit,
    motions: _motionsFor(source.laidOutAt(page)!),
    layout: source.laidOutAt(page),
    colors: source.colors,
    // Eager HD release-on-last-view. Every ManagedPageView made by this
    // renderer (hit or fresh, text-only or image page) returns its display
    // lease first; only then is the exact cached HD record considered for
    // root eviction. Other views' leases make the cache method refuse.
    // Preview pages use _previewView and never call this (warm preview).
    onDisplayLeaseReleased: (ManagedDisplayLease<ui.Picture> l) {
      cache.evictRecordOnLastDisplayRelease(l.record);
    },
  );

  /// Record (or reuse) a PREVIEW version of [page] at [paper]: block images
  /// come exclusively from the 128px thumbnail cache; text/vector/layout are
  /// painted by the same `paintLaidOutPage` with identical page geometry.
  /// Never touches the HD store or HD page cache (HD decodeStarts stays 0).
  /// Returns a [ManagedPreviewView] holding an independent preview display
  /// lease; call [ManagedPreviewView.release]. Throws StateError if this
  /// renderer/preview path is disposed or the preview/thumbnail caches are
  /// closed. Missing/failed thumbnails are skipped (null resolver) and yield
  /// a zero-ticket preview page rather than leaking or throwing.
  Future<ManagedPreviewView?> renderPreviewPage({
    required int page,
    required ui.Color paper,
  }) async {
    if (_disposed || previewCache.isClosed || thumbnails.isClosed) {
      throw StateError('Managed preview path is closed');
    }
    final LaidOutPage? laidOut = source.laidOutAt(page);
    if (laidOut == null) {
      throw ArgumentError.value(page, 'page', 'page is not laid out');
    }
    const String contentTag = kManagedPreviewContentTag;
    ManagedDisplayLease<ui.Picture>? lease = previewCache.acquireDisplayLease(
      page: page,
      paper: paper,
      contentTag: contentTag,
    );
    if (lease != null) {
      return _previewView(lease, page, paper, contentTag, cacheHit: true);
    }
    // Unique block image paths in page order (fixed preview key: epoch+path).
    final Set<String> pathSet = <String>{};
    for (final ImageItem it in laidOut.items.whereType<ImageItem>()) {
      pathSet.add(it.path);
    }
    final List<String> paths = pathSet.toList();
    Object? firstError;
    StackTrace? firstStack;
    final List<EpubPreviewBorrow?> acquired =
        await Future.wait<EpubPreviewBorrow?>(
          paths.map((String path) async {
            try {
              return await thumbnails.acquire(
                epoch: source.imageEpoch,
                path: path,
              );
            } catch (e, st) {
              firstError ??= e;
              firstStack ??= st;
              return null;
            }
          }),
        );
    if (firstError != null) {
      for (final EpubPreviewBorrow? b in acquired) {
        b?.release();
      }
      Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
    }
    final Map<String, EpubPreviewBorrow> borrows =
        <String, EpubPreviewBorrow>{};
    for (int i = 0; i < paths.length; i++) {
      final EpubPreviewBorrow? b = acquired[i];
      if (b != null) borrows[paths[i]] = b;
    }
    try {
      // Re-check after awaits: another pane may have recorded this preview.
      lease = previewCache.acquireDisplayLease(
        page: page,
        paper: paper,
        contentTag: contentTag,
      );
      if (lease != null) {
        return _previewView(lease, page, paper, contentTag, cacheHit: true);
      }
      previewCache.recordPage(
        page: page,
        paper: paper,
        contentTag: contentTag,
        paint:
            (
              ui.Canvas canvas,
              ManagedPageRecordingSession<ui.Picture> session,
            ) {
              final Set<String> retained = <String>{};
              paintLaidOutPage(
                canvas,
                laidOut,
                colors: source.colors,
                resolveImage: (String path) {
                  final EpubPreviewBorrow? borrow = borrows[path];
                  if (borrow == null) return null;
                  final ui.Image img = borrow.image;
                  if (retained.add(path)) {
                    final EpubPreviewPictureRef ref = borrow.retainForPicture();
                    try {
                      // Preview PictureRef -> page-recording ticket callback.
                      session.recordCallback('preview:$path', ref.release);
                    } catch (_) {
                      ref.release();
                      rethrow;
                    }
                  }
                  return img;
                },
              );
              (debugAfterPreviewPaint ?? debugAfterPaint)?.call();
            },
      );
    } finally {
      for (final EpubPreviewBorrow? b in acquired) {
        b?.release();
      }
    }
    lease = previewCache.acquireDisplayLease(
      page: page,
      paper: paper,
      contentTag: contentTag,
    );
    if (lease == null) {
      throw StateError(
        'Managed preview page vanished after publish: page=$page tag=$contentTag',
      );
    }
    return _previewView(lease, page, paper, contentTag, cacheHit: false);
  }

  ManagedPreviewView _previewView(
    ManagedDisplayLease<ui.Picture> lease,
    int page,
    ui.Color paper,
    String contentTag, {
    required bool cacheHit,
  }) => ManagedPreviewView._(
    lease: lease,
    page: page,
    pageSize: source.pageSizeAt(page),
    contentTag: contentTag,
    cacheKey: previewCache.keyFor(
      page: page,
      paper: paper,
      contentTag: contentTag,
    ),
    cacheHit: cacheHit,
    // Eager preview-page release-on-last-view. Only the preview page
    // Picture root is reclaimed; the thumbnail pixel cache is separate and
    // stays warm under its own soft budget; HD cache/store are untouched.
    onDisplayLeaseReleased: (ManagedDisplayLease<ui.Picture> l) {
      previewCache.evictRecordOnLastDisplayRelease(l.record);
    },
  );

  /// Close the page cache (displayed views stay valid until their leases are
  /// released) and dispose/close the HD store. Owned thumbnail/preview page
  /// caches are closed too; caller-injected preview caches are left alone.
  /// Idempotent.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cache.close();
    store.dispose();
    if (_ownsPreviewPageCache) previewCache.close();
    if (_ownsThumbnails) thumbnails.close();
  }
}
