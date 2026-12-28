// Managed paged Picture cache adapter (stage 5, experimental & independent).
//
// This is a NEW instance-owned cache built on ManagedPageLedger<ui.Picture>.
// It does NOT replace or modify the existing static PagedVectorCache, and
// PagedPageView / hybrid_main do not import it yet: production behaviour is
// unchanged and no user switch/env is added.
//
// What it adds over the ledger
// ----------------------------
//   * Instance lifetime (not a process-global static table), with keys using
//     the SAME format as the old cache:
//       '<bookKey>:<page>:<paper.toARGB32()>' plus ':#<contentTag>' when nonempty.
//     `bookKey` is supplied by the caller (helper `bookKeyFor(book)` mirrors
//     the old EpubBookSource layoutSeq / identityHashCode convention).
//     Zoom is never part of the key; image resolution changes only through
//     the caller's contentTag (the existing EpubVectorPage bucket sequence).
//   * Real recording: `recordPage(paint:)` creates a real ui.PictureRecorder,
//     gives the caller a canvas + ManagedPageRecordingSession<ui.Picture>,
//     ends recording to a real ui.Picture and publishes it through the ledger.
//     If painting/publishing throws, already-adopted recording tickets are
//     rolled back (reverse order) and any un-published Picture is disposed;
//     the error is rethrown. A page with zero managed image tickets is valid.
//   * Cache-root budget: maxEntries + maxBytes (default
//     `picture.approximateBytesUsed`, optional explicit bytesOf provider).
//     Automatic/manual eviction NEVER detaches a record that has active
//     display leases. Only explicit `includeLeased: true` (or clear/invalidate/
//     close) detaches its cache root; existing leases stay valid and the
//     record/picture retires when the last lease is released.
//   * LRU order is maintained by this cache (LinkedHashMap insertion order;
//     acquireDisplayLease marks the key most-recently-used). Because a leased
//     record is temporarily non-evictable, cachedCount/cachedBytes may exceed
//     budget while the excess records are displayed; call `trimToBudget()`
//     after leases are returned (also enforced automatically on each record).
//
// Retirement is delegated to ManagedPageLedger: when both the cache root and
// every display lease are gone, recording tickets are released in reverse
// order and `onRetired` disposes the real ui.Picture exactly once.

import 'dart:collection';
import 'dart:ui' as ui;

import '../../engines/book_model.dart';
import '../../legacy/epub_engine/epub_source.dart';
import '../../legacy/epub_engine/managed_page_leases.dart';

typedef ManagedPagePaint = void Function(
  ui.Canvas canvas,
  ManagedPageRecordingSession<ui.Picture> session,
);

class ManagedPagedPictureCache {
  ManagedPagedPictureCache({
    required this.bookKey,
    this.maxEntries = kDefaultMaxEntries,
    this.maxBytes = kDefaultMaxBytes,
    this.bytesOf,
  }) {
    if (bookKey.isEmpty) {
      throw ArgumentError.value(bookKey, 'bookKey', 'must not be empty');
    }
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be >= 1');
    }
    if (maxBytes < 1) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'must be >= 1');
    }
    _ledger = ManagedPageLedger<ui.Picture>(onRetired: _retirePicture);
  }

  // Same defaults as the old PagedVectorCache; passed per instance so tests
  // and future book/session scopes can choose their own budget.
  static const int kDefaultMaxEntries = 96;
  static const int kDefaultMaxBytes = 32 * 1024 * 1024;

  final String bookKey;
  final int maxEntries;
  final int maxBytes;
  final int Function(ui.Picture picture)? bytesOf;

  late final ManagedPageLedger<ui.Picture> _ledger;

  /// Cache key -> cached byte weight, in LRU order (oldest first).
  final LinkedHashMap<String, int> _cacheBytes = LinkedHashMap<String, int>();
  int _bytes = 0;
  bool _closed = false;

  /// Diagnostics.
  int publishedPictures = 0;
  int retiredPictures = 0;
  int budgetEvictions = 0;
  int manualEvictions = 0;
  int forcedLeasedEvictions = 0;

  /// Eager page release-on-last-view: roots evicted when the last display
  /// lease of that exact cached record was returned (used by both HD and
  /// preview page caches; thumbnail pixel cache is separate and stays warm).
  /// Distinct from manualEvictions.
  int eagerLastLeaseEvictions = 0;

  ManagedPageLedger<ui.Picture> get ledger => _ledger;
  bool get isClosed => _closed;
  int get generation => _ledger.generation;
  int get cachedCount => _ledger.cachedCount;
  int get cachedBytes => _bytes;
  int get liveRecordCount => _ledger.liveRecordCount;
  int get displayLeaseCount => _ledger.displayLeaseCount;
  int get retiredCount => _ledger.retiredCount;
  int get publishedCount => _ledger.publishedCount;
  int get retiredTicketCount => _ledger.retiredTicketCount;

  /// Book key convention matching old PagedVectorCache.bookKey.
  static String bookKeyFor(BookSource book) => book is EpubBookSource
      ? 'epub#${book.layoutSeq}'
      : 'obj#${identityHashCode(book)}';

  /// Exact old key format; zoom is deliberately not a parameter.
  static String keyForBook({
    required String bookKey,
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) =>
      '$bookKey:$page:${paper.toARGB32()}'
      '${contentTag.isEmpty ? '' : ':#$contentTag'}';

  String keyFor({
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) =>
      keyForBook(
          bookKey: bookKey, page: page, paper: paper, contentTag: contentTag);

  int pictureBytes(ui.Picture picture) =>
      bytesOf?.call(picture) ?? picture.approximateBytesUsed;

  void _retirePicture(ui.Picture picture) {
    retiredPictures++;
    picture.dispose();
  }

  /// Cached reusable record for this key, without taking a lease or touching
  /// LRU order. Null on miss/after close.
  ManagedPageRecord<ui.Picture>? peekRecord({
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) {
    if (_closed) return null;
    return _ledger.cachedRecord(
        keyFor(page: page, paper: paper, contentTag: contentTag));
  }

  /// Convenience alias for [peekRecord].
  ManagedPageRecord<ui.Picture>? cachedRecord({
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) =>
      peekRecord(page: page, paper: paper, contentTag: contentTag);

  bool hasCached({
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) =>
      peekRecord(page: page, paper: paper, contentTag: contentTag) != null;

  /// Acquire an independent display lease on the cached record for this key.
  /// Returns null on miss or after [close]. Marks the key MRU on hit.
  ManagedDisplayLease<ui.Picture>? acquireDisplayLease({
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) {
    if (_closed) return null;
    final String key =
        keyFor(page: page, paper: paper, contentTag: contentTag);
    final ManagedPageRecord<ui.Picture>? rec = _ledger.cachedRecord(key);
    if (rec == null) return null;
    final ManagedDisplayLease<ui.Picture>? lease = _ledger.acquireDisplay(key);
    if (lease != null) _touch(key);
    return lease;
  }

  void _touch(String key) {
    final int? b = _cacheBytes.remove(key);
    if (b != null) _cacheBytes[key] = b;
  }

  /// Record a page using a real `ui.PictureRecorder` and publish the real
  /// `ui.Picture` through the ledger. Re-recording an existing key replaces
  /// its cached record (old leases keep the old picture alive until released).
  ///
  /// [paint] must draw onto [canvas] and register any managed-image tickets on
  /// [session] (e.g. `session.recordPictureRef(borrow.retainForPicture())` in
  /// the same step the image is drawn). Zero tickets is valid for text pages.
  ///
  /// Throws StateError after [close]. On any exception from [paint]/publish,
  /// adopted tickets are rolled back, the un-published Picture (if recorded)
  /// is disposed, and the error is rethrown.
  ManagedPageRecord<ui.Picture> recordPage({
    required int page,
    required ui.Color paper,
    String contentTag = '',
    required ManagedPagePaint paint,
  }) {
    if (_closed) {
      throw StateError('ManagedPagedPictureCache is closed');
    }
    final String key =
        keyFor(page: page, paper: paper, contentTag: contentTag);
    final ManagedPageRecordingSession<ui.Picture> session =
        _ledger.beginRecording(key);
    final ui.PictureRecorder rec = ui.PictureRecorder();
    ui.Picture? picture;
    bool ended = false;
    bool published = false;
    try {
      paint(ui.Canvas(rec), session);
      picture = rec.endRecording();
      ended = true;
      final ManagedPageRecord<ui.Picture> record = session.publish(picture);
      published = true;
      _onPublished(key, picture);
      return record;
    } catch (_) {
      if (!published) {
        if (ended) {
          try {
            picture?.dispose();
          } catch (_) {}
        } else {
          try {
            rec.endRecording().dispose();
          } catch (_) {}
        }
        session.abort();
      }
      rethrow;
    }
  }

  void _onPublished(String key, ui.Picture picture) {
    final int bytes = pictureBytes(picture);
    final int? old = _cacheBytes.remove(key);
    if (old != null) _bytes -= old;
    _cacheBytes[key] = bytes;
    _bytes += bytes;
    publishedPictures++;
    _enforceBudget(protectedKey: key);
  }

  bool _removeCachedKey(String key) {
    final ManagedPageRecord<ui.Picture>? rec = _ledger.cachedRecord(key);
    if (rec == null) return false;
    final bool ok = _ledger.evict(key);
    if (!ok) return false;
    final int? b = _cacheBytes.remove(key);
    if (b != null) _bytes -= b;
    return true;
  }

  String? _oldestEvictable({String? except}) {
    for (final String key in _cacheBytes.keys) {
      if (key == except) continue;
      final ManagedPageRecord<ui.Picture>? rec = _ledger.cachedRecord(key);
      if (rec == null) continue;
      if (rec.displayLeaseCount == 0) return key;
    }
    return null;
  }

  /// Enforce budget after publishing [protectedKey]; never evicts leased
  /// records nor the just-published key. May temporarily stay over budget if
  /// every other cached record is displayed.
  void _enforceBudget({required String protectedKey}) {
    while (_ledger.cachedCount > maxEntries ||
        (_bytes > maxBytes && _ledger.cachedCount > 1)) {
      final String? victim =
          _oldestEvictable(except: protectedKey);
      if (victim == null) break;
      if (!_removeCachedKey(victim)) break;
      budgetEvictions++;
    }
  }

  /// Public budget pass (e.g. after display leases are returned). Evicts LRU
  /// unleased records until within maxEntries/maxBytes; keeps at least one
  /// record for the maxBytes rule, mirroring old cache's single-oversize rule.
  int trimToBudget() {
    if (_closed) return 0;
    int n = 0;
    while (_ledger.cachedCount > maxEntries ||
        (_bytes > maxBytes && _ledger.cachedCount > 1)) {
      final String? victim = _oldestEvictable();
      if (victim == null) break;
      if (!_removeCachedKey(victim)) break;
      budgetEvictions++;
      n++;
    }
    return n;
  }

  /// Evict one cached key manually. By default a record with active display
  /// leases is NOT evicted (returns false). With [includeLeased] true only its
  /// cache root is detached; the record/picture stays alive for its leases.
  bool evict({
    required int page,
    required ui.Color paper,
    String contentTag = '',
    bool includeLeased = false,
  }) {
    if (_closed) return false;
    final String key =
        keyFor(page: page, paper: paper, contentTag: contentTag);
    final ManagedPageRecord<ui.Picture>? rec = _ledger.cachedRecord(key);
    if (rec == null) return false;
    if (rec.displayLeaseCount > 0) {
      if (!includeLeased) return false;
      forcedLeasedEvictions++;
    } else {
      manualEvictions++;
    }
    return _removeCachedKey(key);
  }

  /// Eager page release-on-last-view helper (HD and preview page caches): evict
  /// the cache root only when [record] is still the exact cached record at its
  /// key and has zero display leases. Never forces past another view's lease; a
  /// replaced/stale record with the same key is untouched; closed cache is a
  /// harmless false. Retiring that root releases its recording tickets/
  /// PictureRefs/Picture; HD owners' ui.Images dispose when no other records
  /// pin them, while preview pages only release their PreviewPictureRefs and
  /// the separate thumbnail image cache stays warm under its own soft budget.
  bool evictRecordOnLastDisplayRelease(ManagedPageRecord<ui.Picture> record) {
    if (_closed) return false;
    final String key = record.cacheKey;
    final ManagedPageRecord<ui.Picture>? cached = _ledger.cachedRecord(key);
    if (!identical(cached, record)) return false;
    if (record.displayLeaseCount != 0) return false;
    if (!_removeCachedKey(key)) return false;
    eagerLastLeaseEvictions++;
    return true;
  }

  /// Evict all cached keys matching [predicate]. Leased records are skipped
  /// unless [includeLeased] true (root detach only; leases stay valid).
  int evictWhere(
    bool Function(String key, ManagedPageRecord<ui.Picture> record) predicate, {
    bool includeLeased = false,
  }) {
    if (_closed) return 0;
    final List<String> keys = _cacheBytes.keys.toList();
    int n = 0;
    for (final String key in keys) {
      final ManagedPageRecord<ui.Picture>? rec = _ledger.cachedRecord(key);
      if (rec == null) continue;
      if (!predicate(key, rec)) continue;
      if (rec.displayLeaseCount > 0) {
        if (!includeLeased) continue;
        forcedLeasedEvictions++;
      } else {
        manualEvictions++;
      }
      if (_removeCachedKey(key)) n++;
    }
    return n;
  }

  /// Drop all cache roots (unleased records retire now; leased records remain
  /// alive for their existing leases). Starts a new ledger generation; no
  /// display lease is invalidated early. No-op after [close].
  void clear() {
    if (_closed) return;
    _ledger.clear();
    _cacheBytes.clear();
    _bytes = 0;
  }

  /// Relayout/theme invalidation: same ownership guarantees as [clear], bumps
  /// generation so older-generation recordings would be rejected (recordPage
  /// is synchronous, so in practice this is a generation marker for future
  /// asynchronous callers). Returns new generation. No-op after [close].
  int invalidate() {
    if (_closed) return _ledger.generation;
    _ledger.invalidate();
    _cacheBytes.clear();
    _bytes = 0;
    return _ledger.generation;
  }

  /// Final close: detach all cache roots and reject any new recording/lease
  /// request. Existing display leases remain valid until their owners release
  /// them; then the ledger releases tickets and disposes the Picture once.
  /// Idempotent.
  void close() {
    if (_closed) return;
    _closed = true;
    _ledger.invalidate();
    _cacheBytes.clear();
    _bytes = 0;
  }
}
