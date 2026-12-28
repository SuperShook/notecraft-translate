// Managed block images · pure ownership/coordination core (stage 1, no UI wiring).
//
// Scope: only HD copies of *block-level* EPUB images are managed here. Inline
// images, vector art and PDF pages never pass through this coordinator.
//
// Ownership contract
// ------------------
// A decoded HD copy is an owned resource. It stays alive while at least one
// owner keeps a credential:
//   * [ManagedImageBorrow]      — a mounted/visible page (or an in-progress
//                                 render/forced-HD consumer) holds the copy.
//   * [ManagedPictureRef]       — a live recorded Picture drew the copy. The
//                                 Picture cache must keep this token next to the
//                                 Picture and release it when the Picture is
//                                 dropped. Disposing the decode-pool handle
//                                 alone is NOT enough: the Picture keeps the
//                                 SkImage pixels alive.
// Nothing is disposed while either kind of credential is outstanding. When
// the last credential goes away (or after [ManagedImageCoordinator.invalidate]
// once existing credentials are gone) the copy is disposed exactly once.
//
// Tiers
// -----
// A copy is decoded at one width bucket. Requests are for "at least bucket B":
// an already-ready copy of the same resource/epoch at a bucket >= B can be
// borrowed instead (servedBucket may be larger than requestedBucket). A lower
// bucket never satisfies a higher request. Different tiers of the same
// resource may coexist when different views need them.
//
// Async generations
// -----------------
// [ManagedImageCoordinator.invalidate] bumps the generation (book teardown,
// relayout, theme change). Decoders started before the bump are stale: their
// late result is handed straight to the disposer, never published, and their
// pending acquire resolves to null. Already-borrowed stale copies stay usable
// by their existing owners until released (e.g. a page animating out), but no
// new request can acquire them.
//
// The coordinator is single-isolate/synchronous-state, like the existing
// decode pool and Picture cache. It deliberately has no Flutter/ui imports so
// its invariants can be stress-tested with fake resources.

import 'dart:async';

/// Identity of one HD copy: book image epoch + resource path + decoded width
/// bucket. [bucket] mirrors the final `decodeWidthFor` target; the coordinator
/// never invents or lowers it.
class ManagedImageKey {
  const ManagedImageKey({
    required this.epoch,
    required this.path,
    required this.bucket,
  });

  final int epoch;
  final String path;

  /// Decoded width in pixels (existing bucket / native-width cap).
  final int bucket;

  @override
  bool operator ==(Object other) =>
      other is ManagedImageKey &&
      other.epoch == epoch &&
      other.path == path &&
      other.bucket == bucket;

  @override
  int get hashCode => Object.hash(epoch, path, bucket);

  @override
  String toString() => 'ManagedImageKey($epoch:$bucket:$path)';
}

enum ManagedImageState { decoding, ready, disposed }

/// Book-keeping for one HD copy. Public fields are read-only snapshots for
/// diagnostics and tests; mutators are private to the coordinator.
class ManagedImageEntry<T extends Object> {
  ManagedImageEntry._(this.key, this.generation);

  final ManagedImageKey key;
  final int generation;

  ManagedImageState _state = ManagedImageState.decoding;
  T? _resource;
  Future<void>? _future;
  int _borrowCount = 0;
  int _pictureRefCount = 0;
  int _waiters = 0;
  int lastUsedTick = 0;
  bool _condemned = false;
  int? _residentBytes;

  ManagedImageState get state => _state;
  int get borrowCount => _borrowCount;
  int get pictureRefCount => _pictureRefCount;

  /// True after [ManagedImageCoordinator.invalidate]; existing owners may
  /// still use the copy but no new request will be served from it.
  bool get condemned => _condemned;

  /// Caller-supplied byte weight while ready (null when decoding/disposed or
  /// when the coordinator was built without a `bytesOf` meter).
  int? get residentBytes =>
      _state == ManagedImageState.ready ? _residentBytes : null;

  /// Number of callers currently awaiting this entry (shared single-flight).
  int get waiterCount => _waiters;

  /// True only when no mounted/display owner and no live Picture references it.
  bool get hasNoOwners => _borrowCount == 0 && _pictureRefCount == 0;

  bool get isReady => _state == ManagedImageState.ready && _resource != null;

  @override
  String toString() =>
      'ManagedImageEntry(${key.toString()}, $_state, borrows=$_borrowCount, '
      'pictureRefs=$_pictureRefCount, waiters=$_waiters, condemned=$_condemned)';
}

/// A display/consumer credential for one HD copy. Must be released exactly
/// once (double release is an idempotent no-op).
class ManagedImageBorrow<T extends Object> {
  ManagedImageBorrow._(this._coordinator, this._entry, this.requestedBucket);

  final ManagedImageCoordinator<T> _coordinator;
  final ManagedImageEntry<T> _entry;

  /// Width bucket the caller asked for.
  final int requestedBucket;

  bool _released = false;

  ManagedImageKey get key => _entry.key;

  /// Diagnostic view of the entry this borrow keeps alive.
  ManagedImageEntry<T> get entry => _entry;

  /// Bucket actually served (>= [requestedBucket]); a higher tier may satisfy
  /// a lower request.
  int get servedBucket => _entry.key.bucket;

  bool get isReleased => _released;

  /// The decoded copy. Reading after release (or after the coordinator
  /// disposed it) throws instead of touching a dead handle.
  T get resource {
    if (_released) {
      throw StateError('ManagedImageBorrow already released: $key');
    }
    final T? r = _entry._resource;
    if (_entry._state != ManagedImageState.ready || r == null) {
      throw StateError('ManagedImageBorrow used after dispose: $key');
    }
    return r;
  }

  /// Register that a Picture was recorded while drawing [resource]. The
  /// returned token must stay with that Picture until it is dropped.
  ManagedPictureRef<T> retainForPicture() =>
      _coordinator._retainForPicture(this);

  void release() {
    if (_released) return;
    _released = true;
    _coordinator._releaseBorrow(_entry);
  }

  @override
  String toString() =>
      'ManagedImageBorrow($key requested=$requestedBucket served=$servedBucket '
      'released=$_released)';
}

/// A credential held by one live recorded Picture. Release it only when that
/// Picture is dropped from every cache/tree reference.
class ManagedPictureRef<T extends Object> {
  ManagedPictureRef._(this._coordinator, this._entry);

  final ManagedImageCoordinator<T> _coordinator;
  final ManagedImageEntry<T> _entry;
  bool _released = false;

  ManagedImageKey get key => _entry.key;
  bool get isReleased => _released;

  /// Only valid before [release]; afterwards the copy may already be disposed.
  T get resource {
    if (_released) {
      throw StateError('ManagedPictureRef already released: $key');
    }
    final T? r = _entry._resource;
    if (_entry._state != ManagedImageState.ready || r == null) {
      throw StateError('ManagedPictureRef used after dispose: $key');
    }
    return r;
  }

  void release() {
    if (_released) return;
    _released = true;
    _coordinator._releasePictureRef(_entry);
  }

  @override
  String toString() =>
      'ManagedPictureRef($key, released=$_released)';
}

typedef ManagedImageLoader<T extends Object> = Future<T?> Function(
    ManagedImageKey key, int generation);
typedef ManagedImageDisposer<T extends Object> = void Function(T resource);

/// Owns HD copies, single-flight decoding and credential accounting.
class ManagedImageCoordinator<T extends Object> {
  ManagedImageCoordinator({
    required this.loader,
    required this.dispose,
    this.bytesOf,
  });

  final ManagedImageLoader<T> loader;
  final ManagedImageDisposer<T> dispose;

  /// Optional read-only meter (e.g. real decoded pixel bytes) used for
  /// diagnostics; it never influences ownership or eviction.
  final int Function(T resource)? bytesOf;

  final Map<ManagedImageKey, ManagedImageEntry<T>> _entries =
      <ManagedImageKey, ManagedImageEntry<T>>{};

  /// Condemned entries still pinned by old owners after invalidate(). They are
  /// no longer eligible for new requests, but remain tracked for accurate
  /// diagnostics until their last borrow/PictureRef goes (or a stale in-flight
  /// decode settles and is disposed).
  final Set<ManagedImageEntry<T>> _zombies = <ManagedImageEntry<T>>{};

  Iterable<ManagedImageEntry<T>> get _allEntries sync* {
    yield* _entries.values;
    yield* _zombies;
  }

  int _generation = 0;
  int _tick = 0;

  /// Diagnostics / stress-test observables.
  int loaderStarts = 0;
  int resourcesReceived = 0;
  int resourcesDisposed = 0;
  int staleResultsDiscarded = 0;

  int get generation => _generation;
  int get liveEntryCount => _entries.length + _zombies.length;
  int get readyEntryCount =>
      _allEntries.where((ManagedImageEntry<T> e) => e.isReady).length;
  int get decodingEntryCount => _allEntries
      .where((ManagedImageEntry<T> e) =>
          e._state == ManagedImageState.decoding)
      .length;

  /// Sum of [ManagedImageEntry.residentBytes] over ready copies (0 when no
  /// `bytesOf` meter was supplied). Removes nothing from the coordinator.
  int get readyBytes => _allEntries.fold<int>(
      0, (int sum, ManagedImageEntry<T> e) => sum + (e.residentBytes ?? 0));
  int get outstandingBorrowCount =>
      _allEntries.fold<int>(0, (int s, ManagedImageEntry<T> e) => s + e._borrowCount);
  int get outstandingPictureRefCount => _allEntries
      .fold<int>(0, (int s, ManagedImageEntry<T> e) => s + e._pictureRefCount);

  /// Read-only snapshot of entries currently tracked (including decoding and
  /// condemned copies still pinned by old owners).
  List<ManagedImageEntry<T>> get entries =>
      List<ManagedImageEntry<T>>.unmodifiable(_allEntries);

  ManagedImageEntry<T>? entryFor(ManagedImageKey key) {
    final ManagedImageEntry<T>? active = _entries[key];
    if (active != null) return active;
    for (final ManagedImageEntry<T> e in _zombies) {
      if (e.key == key) return e;
    }
    return null;
  }

  ManagedImageEntry<T>? _pickReady(int epoch, String path, int requestedBucket) {
    ManagedImageEntry<T>? best;
    for (final ManagedImageEntry<T> e in _entries.values) {
      if (e.key.epoch != epoch ||
          e.key.path != path ||
          e.generation != _generation ||
          e._condemned ||
          e._state != ManagedImageState.ready ||
          e._resource == null ||
          e.key.bucket < requestedBucket) {
        continue;
      }
      if (best == null || e.key.bucket < best.key.bucket) best = e;
    }
    return best;
  }

  ManagedImageEntry<T>? _pickPending(
      int epoch, String path, int requestedBucket) {
    ManagedImageEntry<T>? best;
    for (final ManagedImageEntry<T> e in _entries.values) {
      if (e.key.epoch != epoch ||
          e.key.path != path ||
          e.generation != _generation ||
          e._condemned ||
          e._state != ManagedImageState.decoding ||
          e.key.bucket < requestedBucket) {
        continue;
      }
      if (best == null || e.key.bucket < best.key.bucket) best = e;
    }
    return best;
  }

  /// Acquire a borrow on an HD copy of [path] in [epoch] at width >= [bucket].
  ///
  /// Single-flight: concurrent callers for the same resource and an adequate
  /// tier share one decode. Returns null when the decode fails, throws, or
  /// becomes stale due to [invalidate].
  Future<ManagedImageBorrow<T>?> acquire({
    required int epoch,
    required String path,
    required int bucket,
  }) async {
    if (bucket <= 0) {
      throw ArgumentError.value(bucket, 'bucket', 'must be > 0');
    }
    ManagedImageEntry<T>? chosen = _pickReady(epoch, path, bucket) ??
        _pickPending(epoch, path, bucket);
    if (chosen == null) {
      final ManagedImageKey key =
          ManagedImageKey(epoch: epoch, path: path, bucket: bucket);
      chosen = ManagedImageEntry<T>._(key, _generation);
      _entries[key] = chosen;
      chosen._future = _run(chosen);
    }
    chosen._waiters++;
    try {
      await chosen._future;
    } finally {
      chosen._waiters--;
    }
    if (chosen.generation != _generation ||
        chosen._condemned ||
        chosen._state != ManagedImageState.ready ||
        chosen._resource == null) {
      _maybeDispose(chosen);
      return null;
    }
    chosen._borrowCount++;
    chosen.lastUsedTick = ++_tick;
    return ManagedImageBorrow<T>._(this, chosen, bucket);
  }

  Future<void> _run(ManagedImageEntry<T> entry) async {
    loaderStarts++;
    T? result;
    bool ok = false;
    try {
      result = await loader(entry.key, entry.generation);
      ok = result != null;
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      _retire(entry);
      return;
    }
    resourcesReceived++;
    final bool stale = entry.generation != _generation ||
        entry._condemned ||
        !identical(_entries[entry.key], entry) ||
        entry._state != ManagedImageState.decoding;
    if (stale) {
      staleResultsDiscarded++;
      dispose(result as T);
      resourcesDisposed++;
      _retire(entry);
      return;
    }
    entry._resource = result;
    entry._state = ManagedImageState.ready;
    entry._residentBytes = bytesOf?.call(result as T);
    entry.lastUsedTick = ++_tick;
    // If every waiter vanished while decoding (e.g. unmounted page whose
    // acquire is still awaiting), the fresh copy has no owner at all.
    if (entry._waiters == 0 &&
        entry._borrowCount == 0 &&
        entry._pictureRefCount == 0) {
      _disposeEntry(entry);
    }
  }

  void _retire(ManagedImageEntry<T> entry) {
    if (identical(_entries[entry.key], entry)) _entries.remove(entry.key);
    _zombies.remove(entry);
    entry._state = ManagedImageState.disposed;
  }

  ManagedPictureRef<T> _retainForPicture(ManagedImageBorrow<T> borrow) {
    if (!identical(borrow._coordinator, this)) {
      throw StateError('Borrow belongs to another coordinator');
    }
    if (borrow._released) {
      throw StateError('Cannot retain a released borrow: ${borrow.key}');
    }
    final ManagedImageEntry<T> e = borrow._entry;
    if (e._state != ManagedImageState.ready || e._resource == null) {
      throw StateError('Cannot retain a disposed entry: ${borrow.key}');
    }
    e._pictureRefCount++;
    e.lastUsedTick = ++_tick;
    return ManagedPictureRef<T>._(this, e);
  }

  void _releaseBorrow(ManagedImageEntry<T> entry) {
    if (entry._borrowCount <= 0) {
      throw StateError('Borrow count underflow: $entry');
    }
    entry._borrowCount--;
    entry.lastUsedTick = ++_tick;
    _maybeDispose(entry);
  }

  void _releasePictureRef(ManagedImageEntry<T> entry) {
    if (entry._pictureRefCount <= 0) {
      throw StateError('Picture ref count underflow: $entry');
    }
    entry._pictureRefCount--;
    entry.lastUsedTick = ++_tick;
    _maybeDispose(entry);
  }

  /// Dispose only when the copy has no display borrows and no live recorded
  /// Picture references. Safe to call repeatedly.
  void _maybeDispose(ManagedImageEntry<T> entry) {
    if (entry._state != ManagedImageState.ready) return;
    if (!entry.hasNoOwners) return;
    _disposeEntry(entry);
  }

  void _disposeEntry(ManagedImageEntry<T> entry) {
    final T? res = entry._resource;
    if (res == null) return;
    entry._resource = null;
    entry._residentBytes = null;
    entry._state = ManagedImageState.disposed;
    if (identical(_entries[entry.key], entry)) _entries.remove(entry.key);
    _zombies.remove(entry);
    dispose(res);
    resourcesDisposed++;
  }

  /// Drop any ready copy that has no owners. With eager release in [_maybeDispose]
  /// this is normally a no-op; kept as an explicit maintenance hook.
  void collectUnused() {
    for (final ManagedImageEntry<T> e in _allEntries.toList()) {
      _maybeDispose(e);
    }
  }

  /// Book teardown / relayout: invalidate every in-flight decode generation
  /// and condemn existing copies. Late results are disposed immediately;
  /// copies still borrowed by a mounted/exiting page or a live Picture stay
  /// valid for those owners and are disposed when their last credential goes.
  void invalidate() {
    _generation++;
    final List<ManagedImageEntry<T>> all = _allEntries.toList();
    for (final ManagedImageEntry<T> e in all) {
      e._condemned = true;
    }
    for (final ManagedImageEntry<T> e in all) {
      if (e._state == ManagedImageState.disposed) {
        _zombies.remove(e);
        continue;
      }
      // Detach from the active key map immediately so a new generation can
      // start fresh; keep the old instance tracked as a zombie while its old
      // owners (or its in-flight loader) still exist.
      if (identical(_entries[e.key], e)) _entries.remove(e.key);
      if (e._state == ManagedImageState.ready) {
        if (e.hasNoOwners) {
          _disposeEntry(e);
        } else {
          _zombies.add(e);
        }
      } else {
        _zombies.add(e);
      }
    }
  }

  /// Debug helper used by stress tests: structural invariants that must hold
  /// between event-loop turns.
  void debugCheckInvariants() {
    final Set<ManagedImageEntry<T>> seen = <ManagedImageEntry<T>>{};
    for (final MapEntry<ManagedImageKey, ManagedImageEntry<T>> kv
        in _entries.entries) {
      final ManagedImageEntry<T> e = kv.value;
      if (e.key != kv.key) {
        throw StateError('Entry stored under wrong key: ${e.key} != ${kv.key}');
      }
      if (!seen.add(e)) throw StateError('Duplicate entry instance: $e');
      if (e._condemned) {
        throw StateError('Condemned entry still in active map: $e');
      }
    }
    for (final ManagedImageEntry<T> e in _zombies) {
      if (!seen.add(e)) throw StateError('Duplicate zombie entry: $e');
      if (!e._condemned) throw StateError('Zombie entry not condemned: $e');
    }
    for (final ManagedImageEntry<T> e in _allEntries) {
      if (!seen.contains(e)) throw StateError('Stray entry instance: $e');
      if (e._borrowCount < 0 || e._pictureRefCount < 0 || e._waiters < 0) {
        throw StateError('Negative credential count: $e');
      }
      if (e._state == ManagedImageState.disposed && e._resource != null) {
        throw StateError('Disposed entry still holds resource: $e');
      }
      if (e._state == ManagedImageState.ready && e._resource == null) {
        throw StateError('Ready entry without resource: $e');
      }
    }
  }
}
