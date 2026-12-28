// Managed page recording credentials + multi-view display leases (stage 3).
//
// Pure Dart ledger. It is NOT wired into PagedVectorCache / PagedPageView yet
// and adds no user switch or env: the existing reader keeps its own cache and
// display behaviour untouched.
//
// What this ledger owns
// ---------------------
// A [ManagedPageRecord] is one successfully recorded page payload `R` (in the
// future: a ui.Picture / cached vector page). It carries the recording tickets
// that must be released when the payload retires — typically the
// ManagedPictureRef<ui.Image> values returned by
// ManagedImageBorrow.retainForPicture() for every HD image that was actually
// drawn into that Picture. Tickets may also wrap borrows directly or arbitrary
// release callbacks (abstract tokens / fake resources in tests).
//
// Ownership has exactly two independent roots:
//   * the reusable cache table (at most one record per cache key), and
//   * display leases ([ManagedDisplayLease]), any number per record.
// The payload and its recording tickets stay alive until BOTH roots are gone:
//   * cache eviction detaches the cache root only — live leases keep working;
//   * releasing a display lease only drops that one view's root — another
//     view's lease, or the cache root, still keeps the page alive.
// When the last root disappears the record retires exactly once: tickets are
// released in reverse acquisition order, the payload stops being readable via
// the ledger/record/leases, and onRetired(payload) is invoked exactly once.
//
// Recording protocol
// ------------------
//   final ManagedPageRecordingSession<R> s = ledger.beginRecording(cacheKey);
//   try {
//     s.recordPictureRef(refFromBorrow);   // or recordBorrow / recordCallback
//     ...
//     final ManagedPageRecord<R> rec = s.publish(payload);
//   } catch (_) {
//     s.abort();                            // releases everything acquired so far
//     rethrow;
//   }
// `publish` succeeds even with zero tickets (text-only page). Calling abort()
// after a successful publish is a no-op; calling publish() after abort or
// after invalidate()/clear() is rejected, and the session rolls back all its
// tickets before throwing — a failed/stale recording never leaks credentials.
//
// Replacement / generations
// -------------------------
// [ManagedPageLedger.invalidate] and [clear] bump the ledger generation,
// detach every cached record and reject publish() from sessions started in an
// older generation. Records still held by display leases remain fully alive
// for those leases; new recordings can reuse the same cache-key string and
// get a new generation + serial without touching the old object. Publishing a
// new record under a key that still had a cached record is a page replacement:
// the old cache root is dropped (it retires immediately if unleased, or stays
// alive solely for its existing leases), and new acquireDisplay(key) requests
// see only the new record.

import 'managed_block_images.dart';

/// Release credential held by one recorded page for one drawn resource.
/// Release is idempotent; the wrapped callback runs at most once.
class ManagedRecordingTicket {
  ManagedRecordingTicket._(this.debugLabel, this._onRelease);

  /// Wrap an arbitrary release action (abstract token / fake resource).
  factory ManagedRecordingTicket.fromCallback(
    String debugLabel,
    void Function() onRelease,
  ) =>
      ManagedRecordingTicket._(debugLabel, onRelease);

  /// Wrap a real recorded-Picture credential from the managed HD store.
  static ManagedRecordingTicket fromPictureRef<T extends Object>(
    ManagedPictureRef<T> ref, {
    String? debugLabel,
  }) =>
      ManagedRecordingTicket._(
        debugLabel ?? 'pictureRef:${ref.key}',
        ref.release,
      );

  final String debugLabel;
  final void Function() _onRelease;
  bool _released = false;

  bool get isReleased => _released;

  void release() {
    if (_released) return;
    _released = true;
    _onRelease();
  }

  @override
  String toString() =>
      'ManagedRecordingTicket($debugLabel, released=$_released)';
}

/// One successfully recorded page payload and its recording credentials.
class ManagedPageRecord<R extends Object> {
  ManagedPageRecord._(
    this.cacheKey,
    this.generation,
    this.serial,
    this._payload,
    this._tickets,
  );

  final String cacheKey;

  /// Ledger generation at publish time.
  final int generation;

  /// Globally monotonic record serial; distinguishes replacements even within
  /// one generation or when a cache-key string is reused.
  final int serial;

  R? _payload;
  List<ManagedRecordingTicket>? _tickets;
  int _displayLeases = 0;
  bool _cacheOwned = false;
  bool _retired = false;

  bool get isRetired => _retired;
  bool get isCacheOwned => _cacheOwned;
  int get displayLeaseCount => _displayLeases;
  int get recordingTicketCount => _tickets?.length ?? 0;

  /// The live payload. Throws StateError after retirement or after a lease
  /// that referenced it was released.
  R get payload {
    final R? p = _payload;
    if (_retired || p == null) {
      throw StateError('ManagedPageRecord already retired: $cacheKey#$serial');
    }
    return p;
  }

  @override
  String toString() => 'ManagedPageRecord($cacheKey#$serial, '
      'gen=$generation, retired=$_retired, cacheOwned=$_cacheOwned, '
      'displayLeases=$_displayLeases)';
}

/// A display root for one view/window showing a recorded page. Multiple leases
/// of the same record are independent; each must be released by its owner.
class ManagedDisplayLease<R extends Object> {
  ManagedDisplayLease._(this._ledger, this._record);

  final ManagedPageLedger<R> _ledger;
  final ManagedPageRecord<R> _record;
  bool _released = false;

  ManagedPageRecord<R> get record => _record;
  String get cacheKey => _record.cacheKey;
  int get generation => _record.generation;
  int get serial => _record.serial;
  bool get isReleased => _released;

  /// The page payload while this lease is alive. Reading after release throws
  /// even if another view still keeps the page alive.
  R get payload {
    if (_released) {
      throw StateError('ManagedDisplayLease already released: $cacheKey#${_record.serial}');
    }
    return _record.payload;
  }

  void release() {
    if (_released) return;
    _released = true;
    _ledger._releaseDisplay(_record);
  }

  @override
  String toString() => 'ManagedDisplayLease($cacheKey#${_record.serial}, '
      'gen=${_record.generation}, released=$_released)';
}

/// One recording attempt for [cacheKey]. Owns every ticket/borrow recorded
/// through it until [publish] transfers them to the record or [abort] (or a
/// rejected publish) rolls them back.
class ManagedPageRecordingSession<R extends Object> {
  ManagedPageRecordingSession._(this._ledger, this.cacheKey, this._epoch);

  final ManagedPageLedger<R> _ledger;
  final String cacheKey;
  final int _epoch;
  final List<ManagedRecordingTicket> _tickets = <ManagedRecordingTicket>[];
  bool _finished = false;

  bool get isFinished => _finished;
  int get ticketCount => _tickets.length;

  void _ensureOpen() {
    if (_finished) {
      throw StateError('Recording session already finished: $cacheKey');
    }
  }

  /// Adopt an already-created abstract ticket. Returns it for convenience.
  ManagedRecordingTicket own(ManagedRecordingTicket ticket) {
    _ensureOpen();
    _tickets.add(ticket);
    return ticket;
  }

  /// Register an abstract release callback as a ticket owned by this session.
  ManagedRecordingTicket recordCallback(
      String debugLabel, void Function() onRelease) {
    _ensureOpen();
    final ManagedRecordingTicket t =
        ManagedRecordingTicket.fromCallback(debugLabel, onRelease);
    _tickets.add(t);
    return t;
  }

  /// Wrap a real `ManagedPictureRef` (e.g. from
  /// `borrow.retainForPicture()`) so page retirement releases it.
  ManagedRecordingTicket recordPictureRef<T extends Object>(
    ManagedPictureRef<T> ref, {
    String? debugLabel,
  }) {
    _ensureOpen();
    final ManagedRecordingTicket t =
        ManagedRecordingTicket.fromPictureRef(ref, debugLabel: debugLabel);
    _tickets.add(t);
    return t;
  }

  /// Wrap a borrow directly (e.g. a non-Picture consumer credential); the
  /// ticket owns releasing that borrow when the page retires.
  ManagedRecordingTicket recordBorrow<T extends Object>(
    ManagedImageBorrow<T> borrow, {
    String? debugLabel,
  }) {
    _ensureOpen();
    final ManagedRecordingTicket t = ManagedRecordingTicket._(
      debugLabel ?? 'borrow:${borrow.key}',
      borrow.release,
    );
    _tickets.add(t);
    return t;
  }

  /// Record a new ticket around a value produced by [obtain] during drawing.
  /// If the drawing step throws after obtaining, use [rollbackOne] or simply
  /// [abort] (which releases every ticket adopted so far).
  T track<T>(ManagedRecordingTicket Function(T resource) obtain, T resource) {
    _ensureOpen();
    final ManagedRecordingTicket t = obtain(resource);
    _tickets.add(t);
    return resource;
  }

  /// Roll back all tickets adopted so far, in reverse acquisition order.
  /// Idempotent and a no-op after a successful [publish].
  void abort() {
    if (_finished) return;
    _finished = true;
    _releaseAll(_tickets);
    _tickets.clear();
  }

  static void _releaseAll(List<ManagedRecordingTicket> tickets) {
    for (int i = tickets.length - 1; i >= 0; i--) {
      tickets[i].release();
    }
  }

  /// Publish [payload] under [cacheKey]. Empty ticket sets are valid (pages
  /// without managed images). If this session was aborted, or the ledger was
  /// invalidated/cleared since [beginRecording], every adopted ticket is
  /// released and StateError is thrown; nothing enters the cache.
  ManagedPageRecord<R> publish(R payload) {
    if (_finished) {
      throw StateError('Recording session already finished: $cacheKey');
    }
    return _ledger._publish(this, payload);
  }
}

/// Ledger of recorded pages, reusable cache roots and independent display
/// leases. See file header for the ownership contract.
class ManagedPageLedger<R extends Object> {
  ManagedPageLedger({required this.onRetired});

  /// Invoked exactly once when a record loses its last root (cache + display
  /// leases). Recording tickets have already been released. Must not throw;
  /// dispose the payload / release the ui.Picture here.
  final void Function(R payload) onRetired;

  final Map<String, ManagedPageRecord<R>> _cache =
      <String, ManagedPageRecord<R>>{};
  final Set<ManagedPageRecord<R>> _live = <ManagedPageRecord<R>>{};

  int _epoch = 0;
  int _nextSerial = 0;

  /// Diagnostics.
  int retiredCount = 0;
  int publishedCount = 0;
  int retiredTicketCount = 0;

  int get generation => _epoch;
  int get cachedCount => _cache.length;
  int get liveRecordCount => _live.length;

  /// Sum of outstanding display leases across all live records.
  int get displayLeaseCount => _live.fold<int>(
      0, (int s, ManagedPageRecord<R> r) => s + r._displayLeases);

  /// Currently cached reusable record for [cacheKey] (may also have leases).
  ManagedPageRecord<R>? cachedRecord(String cacheKey) => _cache[cacheKey];

  List<ManagedPageRecord<R>> get liveRecords =>
      List<ManagedPageRecord<R>>.unmodifiable(_live);

  bool isRetired(ManagedPageRecord<R> record) => record._retired;

  /// Start one recording attempt. Sessions from an older generation are
  /// rejected at publish time and roll back their tickets.
  ManagedPageRecordingSession<R> beginRecording(String cacheKey) {
    if (cacheKey.isEmpty) {
      throw ArgumentError.value(cacheKey, 'cacheKey', 'must not be empty');
    }
    return ManagedPageRecordingSession<R>._(this, cacheKey, _epoch);
  }

  ManagedPageRecord<R> _publish(
      ManagedPageRecordingSession<R> session, R payload) {
    if (session._epoch != _epoch) {
      session.abort();
      throw StateError(
          'Stale recording rejected for ${session.cacheKey} '
          '(started gen ${session._epoch}, current gen $_epoch)');
    }
    final ManagedPageRecord<R> record = ManagedPageRecord<R>._(
      session.cacheKey,
      _epoch,
      ++_nextSerial,
      payload,
      List<ManagedRecordingTicket>.of(session._tickets),
    );
    session._finished = true;
    session._tickets.clear(); // ownership moved to the record
    // Replacement: the previous cached record loses only its cache root.
    final ManagedPageRecord<R>? old = _cache[session.cacheKey];
    if (old != null) {
      _cache.remove(session.cacheKey);
      old._cacheOwned = false;
      _maybeRetire(old);
    }
    _cache[session.cacheKey] = record;
    record._cacheOwned = true;
    _live.add(record);
    publishedCount++;
    return record;
  }

  /// Acquire an independent display lease on the currently cached record for
  /// [cacheKey]. Returns null on cache miss (caller should record/load first).
  ManagedDisplayLease<R>? acquireDisplay(String cacheKey) {
    final ManagedPageRecord<R>? record = _cache[cacheKey];
    if (record == null || record._retired) return null;
    record._displayLeases++;
    return ManagedDisplayLease<R>._(this, record);
  }

  /// Synchronous view of whether [cacheKey] currently has a cached record.
  bool hasCached(String cacheKey) => _cache.containsKey(cacheKey);

  /// Evict one key from the reusable cache table only. Records still shown by
  /// a display lease stay fully alive; an unleased record retires now.
  bool evict(String cacheKey) {
    final ManagedPageRecord<R>? record = _cache.remove(cacheKey);
    if (record == null) return false;
    record._cacheOwned = false;
    _maybeRetire(record);
    return true;
  }

  /// Evict every cached record matching [predicate] (e.g. LRU trim policy).
  int evictWhere(
      bool Function(String cacheKey, ManagedPageRecord<R> record) predicate) {
    final List<String> victims = <String>[];
    _cache.forEach((String k, ManagedPageRecord<R> r) {
      if (predicate(k, r)) victims.add(k);
    });
    for (final String k in victims) {
      evict(k);
    }
    return victims.length;
  }

  void _releaseDisplay(ManagedPageRecord<R> record) {
    if (record._displayLeases <= 0) {
      throw StateError('Display lease underflow: $record');
    }
    record._displayLeases--;
    _maybeRetire(record);
  }

  void _maybeRetire(ManagedPageRecord<R> record) {
    if (record._retired) return;
    if (record._displayLeases > 0 || record._cacheOwned) return;
    final List<ManagedRecordingTicket>? tickets = record._tickets;
    record._retired = true;
    _live.remove(record);
    int released = 0;
    if (tickets != null) {
      for (int i = tickets.length - 1; i >= 0; i--) {
        if (!tickets[i].isReleased) released++;
        tickets[i].release();
      }
      retiredTicketCount += released;
      record._tickets = null;
    }
    final R? payload = record._payload;
    record._payload = null;
    retiredCount++;
    if (payload != null) onRetired(payload);
  }

  /// Invalidate the current generation: detach every cached record and reject
  /// in-flight recordings from older generations. Records still held by
  /// display leases stay readable/usable for those leases and retire when the
  /// last lease goes. New recordings may reuse any cache-key string.
  int invalidate() {
    _epoch++;
    _detachAll();
    return _epoch;
  }

  /// Clear the reusable cache (book switch / teardown). Same ownership rules
  /// as [invalidate]: displayed records are never freed early.
  void clear() {
    _epoch++;
    _detachAll();
  }

  void _detachAll() {
    final List<ManagedPageRecord<R>> cached = _cache.values.toList();
    _cache.clear();
    for (final ManagedPageRecord<R> r in cached) {
      r._cacheOwned = false;
      _maybeRetire(r);
    }
  }
}
