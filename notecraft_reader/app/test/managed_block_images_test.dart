// Focused unit/stress tests for the pure managed-block-image ownership core.
// No Flutter engine, no real codecs: fake resources let us assert exact
// dispose-once / no-use-after-dispose / single-flight / generation semantics.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/managed_block_images.dart';

class FakeImage {
  FakeImage(this.id, this.width);
  final int id;
  final int width;
  bool disposed = false;
  @override
  String toString() => 'FakeImage#$id(${width}px${disposed ? ',disposed' : ''})';
}

class Pending {
  Pending(this.key, this.generation, this.completer);
  final ManagedImageKey key;
  final int generation;
  final Completer<FakeImage?> completer;
}

class Harness {
  final List<Pending> pending = <Pending>[];
  final Map<int, FakeImage> handedOut = <int, FakeImage>{};
  final List<int> disposedIds = <int>[];
  final Set<int> doubleDispose = <int>{};
  int nextId = 1;

  late final ManagedImageCoordinator<FakeImage> c =
      ManagedImageCoordinator<FakeImage>(
    loader: (ManagedImageKey key, int generation) {
      final Completer<FakeImage?> comp = Completer<FakeImage?>();
      pending.add(Pending(key, generation, comp));
      return comp.future;
    },
    dispose: (FakeImage r) {
      if (r.disposed) doubleDispose.add(r.id);
      r.disposed = true;
      disposedIds.add(r.id);
    },
  );

  /// Complete one pending loader with a new fake resource; returns it.
  FakeImage give(Pending p, {int? width}) {
    final FakeImage img = FakeImage(nextId++, width ?? p.key.bucket);
    handedOut[img.id] = img;
    p.completer.complete(img);
    return img;
  }

  void fail(Pending p) => p.completer.completeError(StateError('decode failed'));
  void nullResult(Pending p) => p.completer.complete(null);

  Pending pendingFor(String path, int bucket) => pending.lastWhere(
      (Pending p) => p.key.path == path && p.key.bucket == bucket);

  void expectCleanDisposal() {
    expect(doubleDispose, isEmpty, reason: 'a resource was disposed twice');
    final List<int> live = <int>[
      for (final FakeImage i in handedOut.values)
        if (!i.disposed) i.id
    ];
    expect(live, isEmpty, reason: 'resources still live: $live');
    expect(disposedIds.toSet().length, disposedIds.length);
    expect(disposedIds.toSet(), handedOut.keys.toSet());
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('single-flight shares one decode; dispose only after last borrow and picture ref', () async {
    final Harness h = Harness();
    final Future<ManagedImageBorrow<FakeImage>?> f1 =
        h.c.acquire(epoch: 7, path: 'OEBPS/a.jpg', bucket: 768);
    final Future<ManagedImageBorrow<FakeImage>?> f2 =
        h.c.acquire(epoch: 7, path: 'OEBPS/a.jpg', bucket: 768);
    expect(h.pending.length, 1, reason: 'single-flight per resource+tier');
    expect(h.c.loaderStarts, 1);
    expect(h.c.entries.single.waiterCount, 2);
    final FakeImage img = h.give(h.pending.single);
    final ManagedImageBorrow<FakeImage>? b1 = await f1;
    final ManagedImageBorrow<FakeImage>? b2 = await f2;
    expect(b1, isNotNull);
    expect(b2, isNotNull);
    expect(identical(b1!.resource, img), isTrue);
    expect(identical(b2!.resource, img), isTrue);
    expect(identical(b1.entry, b2.entry), isTrue);
    expect(img.disposed, isFalse);
    expect(b1.entry.borrowCount, 2);
    // Two recorded Pictures drew the same copy.
    final ManagedPictureRef<FakeImage> p1 = b1.retainForPicture();
    final ManagedPictureRef<FakeImage> p2 = b2.retainForPicture();
    expect(b1.entry.pictureRefCount, 2);
    // Release both display borrows: Pictures still pin it.
    b1.release();
    b1.release(); // idempotent
    expect(img.disposed, isFalse);
    b2.release();
    expect(img.disposed, isFalse);
    expect(b1.entry.pictureRefCount, 2);
    // Drop one Picture: still one live recorded ref.
    p1.release();
    p1.release();
    expect(img.disposed, isFalse);
    expect(b1.entry.pictureRefCount, 1);
    // Last Picture dropped -> disposed exactly once.
    p2.release();
    expect(img.disposed, isTrue);
    expect(h.disposedIds, <int>[img.id]);
    expect(h.c.liveEntryCount, 0);
    h.c.debugCheckInvariants();
    h.expectCleanDisposal();
    expect(() => b1.resource, throwsStateError, reason: 'no use after dispose');
    expect(() => p1.resource, throwsStateError);
  });

  test('release without any Picture disposes on last borrow', () async {
    final Harness h = Harness();
    final Future<ManagedImageBorrow<FakeImage>?> f =
        h.c.acquire(epoch: 1, path: 'p.jpg', bucket: 512);
    final FakeImage img = h.give(h.pending.single);
    final ManagedImageBorrow<FakeImage> b = (await f)!;
    expect(img.disposed, isFalse);
    b.release();
    expect(img.disposed, isTrue);
    expect(h.c.liveEntryCount, 0);
    h.expectCleanDisposal();
  });

  test('higher tier satisfies lower request; lower never satisfies higher; tiers coexist', () async {
    final Harness h = Harness();
    // High tier 1024 decodes first.
    final Future<ManagedImageBorrow<FakeImage>?> highF =
        h.c.acquire(epoch: 2, path: 'img.jpg', bucket: 1024);
    final FakeImage high = h.give(h.pending.single, width: 1024);
    final ManagedImageBorrow<FakeImage> highBorrow = (await highF)!;
    // Requesting 768 is served by the ready 1024 copy, no new decode.
    final ManagedImageBorrow<FakeImage> lowBorrow =
        (await h.c.acquire(epoch: 2, path: 'img.jpg', bucket: 768))!;
    expect(lowBorrow.requestedBucket, 768);
    expect(lowBorrow.servedBucket, 1024);
    expect(identical(lowBorrow.resource, high), isTrue);
    expect(h.pending.length, 1);
    expect(h.c.loaderStarts, 1);
    // Requesting 1536 cannot use 1024: separate decode, both coexist.
    final Future<ManagedImageBorrow<FakeImage>?> higherF =
        h.c.acquire(epoch: 2, path: 'img.jpg', bucket: 1536);
    expect(h.pending.length, 2);
    final FakeImage higher = h.give(h.pending.last, width: 1536);
    final ManagedImageBorrow<FakeImage> higherBorrow = (await higherF)!;
    expect(higherBorrow.servedBucket, 1536);
    expect(identical(higherBorrow.resource, higher), isTrue);
    expect(h.c.liveEntryCount, 2);
    expect(high.disposed, isFalse);
    // Pending high tier can satisfy a lower waiter; pending lower cannot satisfy high.
    final Future<ManagedImageBorrow<FakeImage>?> p1 =
        h.c.acquire(epoch: 2, path: 'new.jpg', bucket: 1280);
    final Future<ManagedImageBorrow<FakeImage>?> p2 =
        h.c.acquire(epoch: 2, path: 'new.jpg', bucket: 512);
    expect(h.pending.where((Pending p) => p.key.path == 'new.jpg').length, 1);
    final FakeImage n = h.give(h.pending.last, width: 1280);
    final ManagedImageBorrow<FakeImage> nb1 = (await p1)!;
    final ManagedImageBorrow<FakeImage> nb2 = (await p2)!;
    expect(identical(nb1.entry, nb2.entry), isTrue);
    expect(identical(nb2.resource, n), isTrue);
    // Different epoch never shares.
    final Future<ManagedImageBorrow<FakeImage>?> otherEpochF =
        h.c.acquire(epoch: 3, path: 'img.jpg', bucket: 768);
    expect(h.pending.last.key.epoch, 3);
    h.give(h.pending.last);
    final ManagedImageBorrow<FakeImage> oe = (await otherEpochF)!;
    expect(identical(oe.entry, lowBorrow.entry), isFalse);
    // Release all in mixed order.
    lowBorrow.release();
    highBorrow.release();
    expect(high.disposed, isTrue, reason: '1024 had two borrowers, both gone');
    expect(higher.disposed, isFalse);
    higherBorrow.release();
    expect(higher.disposed, isTrue);
    nb1.release();
    expect(n.disposed, isFalse);
    nb2.release();
    expect(n.disposed, isTrue);
    oe.release();
    h.c.debugCheckInvariants();
    h.expectCleanDisposal();
  });

  test('invalidate discards late results by generation and never publishes them', () async {
    final Harness h = Harness();
    final Future<ManagedImageBorrow<FakeImage>?> staleF =
        h.c.acquire(epoch: 5, path: 'old.jpg', bucket: 768);
    final Pending oldPending = h.pending.single;
    h.c.invalidate();
    expect(h.c.generation, 1);
    final FakeImage late = h.give(oldPending);
    expect(await staleF, isNull);
    expect(late.disposed, isTrue, reason: 'late resource disposed immediately');
    expect(h.c.staleResultsDiscarded, 1);
    expect(h.c.liveEntryCount, 0);
    // Same key after invalidation starts a fresh generation and succeeds.
    final Future<ManagedImageBorrow<FakeImage>?> freshF =
        h.c.acquire(epoch: 5, path: 'old.jpg', bucket: 768);
    expect(h.pending.length, 2);
    expect(h.pending.last.generation, 1);
    final FakeImage fresh = h.give(h.pending.last);
    final ManagedImageBorrow<FakeImage> freshB = (await freshF)!;
    expect(identical(freshB.resource, fresh), isTrue);
    expect(late.disposed, isTrue);
    freshB.release();
    expect(fresh.disposed, isTrue);
    h.c.debugCheckInvariants();
    h.expectCleanDisposal();
  });

  test('invalidate while borrowed: old owner keeps valid copy until release; new requests do not reuse it', () async {
    final Harness h = Harness();
    final Future<ManagedImageBorrow<FakeImage>?> f1 =
        h.c.acquire(epoch: 9, path: 'x.jpg', bucket: 768);
    final FakeImage old = h.give(h.pending.single);
    final ManagedImageBorrow<FakeImage> b1 = (await f1)!;
    final ManagedPictureRef<FakeImage> pic = b1.retainForPicture();
    h.c.invalidate();
    // Existing credentials remain valid (exiting page / live Picture).
    expect(old.disposed, isFalse);
    expect(identical(b1.resource, old), isTrue);
    expect(identical(pic.resource, old), isTrue);
    expect(b1.entry.isReady, isTrue);
    // New request cannot borrow the condemned copy; new generation decodes.
    final Future<ManagedImageBorrow<FakeImage>?> f2 =
        h.c.acquire(epoch: 9, path: 'x.jpg', bucket: 768);
    expect(h.pending.length, 2);
    expect(h.pending.last.generation, 1);
    final FakeImage neu = h.give(h.pending.last);
    final ManagedImageBorrow<FakeImage> b2 = (await f2)!;
    expect(identical(b2.resource, neu), isTrue);
    expect(identical(b2.entry, b1.entry), isFalse);
    b1.release();
    expect(old.disposed, isFalse, reason: 'picture ref still pins old copy');
    pic.release();
    expect(old.disposed, isTrue, reason: 'last old credential gone -> deferred dispose');
    expect(neu.disposed, isFalse);
    b2.release();
    expect(neu.disposed, isTrue);
    h.c.debugCheckInvariants();
    h.expectCleanDisposal();
  });

  test('decode failure/throw/null resolves null, records nothing and retry works', () async {
    final Harness h = Harness();
    final Future<ManagedImageBorrow<FakeImage>?> f1 =
        h.c.acquire(epoch: 4, path: 'bad.jpg', bucket: 768);
    h.fail(h.pending.single);
    expect(await f1, isNull);
    expect(h.c.liveEntryCount, 0);
    final Future<ManagedImageBorrow<FakeImage>?> f2 =
        h.c.acquire(epoch: 4, path: 'bad.jpg', bucket: 768);
    h.nullResult(h.pending.last);
    expect(await f2, isNull);
    expect(h.c.liveEntryCount, 0);
    final Future<ManagedImageBorrow<FakeImage>?> f3 =
        h.c.acquire(epoch: 4, path: 'bad.jpg', bucket: 768);
    final FakeImage good = h.give(h.pending.last);
    final ManagedImageBorrow<FakeImage> b = (await f3)!;
    expect(identical(b.resource, good), isTrue);
    // A second caller while ready shares without a new loader start.
    final int startsBefore = h.c.loaderStarts;
    final ManagedImageBorrow<FakeImage> b2 =
        (await h.c.acquire(epoch: 4, path: 'bad.jpg', bucket: 256))!;
    expect(h.c.loaderStarts, startsBefore);
    expect(identical(b2.resource, good), isTrue);
    b.release();
    expect(good.disposed, isFalse);
    b2.release();
    expect(good.disposed, isTrue);
    h.c.debugCheckInvariants();
    h.expectCleanDisposal();
  });

  test('stress: randomized acquire/complete/release/invalidate keeps ownership invariants', () async {
    for (final int seed in <int>[1, 7, 42, 1337, 9001]) {
      final math.Random rnd = math.Random(seed);
      final Harness h = Harness();
      final List<ManagedImageBorrow<FakeImage>> borrows =
          <ManagedImageBorrow<FakeImage>>[];
      final Map<ManagedImageBorrow<FakeImage>, List<ManagedPictureRef<FakeImage>>>
          refsByBorrow =
          <ManagedImageBorrow<FakeImage>, List<ManagedPictureRef<FakeImage>>>{};
      final List<String> paths = <String>['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg'];
      final List<int> buckets = <int>[256, 512, 768, 1024, 1536];
      const int steps = 360;
      for (int step = 0; step < steps; step++) {
        final int op = rnd.nextInt(100);
        if (op < 30) {
          // New display demand.
          final int epoch = rnd.nextInt(4) == 0 ? 2 : 1;
          final String path = paths[rnd.nextInt(paths.length)];
          final int bucket = buckets[rnd.nextInt(buckets.length)];
          final int beforePending = h.pending.length;
          // Don't block on a decode that may stay pending for many steps (a
          // real mounted page awaits asynchronously). Register the completion
          // callback so it joins the ownership model when the decode lands.
          final bool wantExtraPicture = rnd.nextBool();
          final Future<ManagedImageBorrow<FakeImage>?> f =
              h.c.acquire(epoch: epoch, path: path, bucket: bucket);
          final bool created = h.pending.length > beforePending;
          if (created && rnd.nextInt(100) < 45) {
            // Resolve some pending loader immediately-ish with varied outcome.
            final Pending p = h.pending[beforePending];
            final int outcome = rnd.nextInt(100);
            if (outcome < 12) {
              h.fail(p);
            } else if (outcome < 18) {
              h.nullResult(p);
            } else {
              h.give(p, width: p.key.bucket);
            }
          }
          unawaited(f.then((ManagedImageBorrow<FakeImage>? b) {
            if (b == null) return;
            borrows.add(b);
            refsByBorrow[b] = <ManagedPictureRef<FakeImage>>[];
            // Sometimes record a Picture while holding the borrow.
            if (wantExtraPicture) {
              refsByBorrow[b]!.add(b.retainForPicture());
            }
            expect(b.isReleased, isFalse);
            final FakeImage r = b.resource;
            expect(r.disposed, isFalse);
            expect(r.width, greaterThanOrEqualTo(bucket));
            expect(b.servedBucket, greaterThanOrEqualTo(bucket));
          }));
          await settle();
        } else if (op < 55) {
          // Complete one still-pending decode with a fresh resource.
          final List<Pending> open =
              h.pending.where((Pending p) => !p.completer.isCompleted).toList();
          if (open.isNotEmpty) {
            final Pending p = open[rnd.nextInt(open.length)];
            if (rnd.nextInt(100) < 10) {
              h.fail(p);
            } else {
              h.give(p, width: p.key.bucket);
            }
          }
          await settle();
        } else if (op < 72) {
          // Release one borrow (and sometimes its Pictures first).
          if (borrows.isNotEmpty) {
            final ManagedImageBorrow<FakeImage> b =
                borrows[rnd.nextInt(borrows.length)];
            final List<ManagedPictureRef<FakeImage>> refs = refsByBorrow[b]!;
            if (rnd.nextBool()) {
              // Sometimes a second Picture was recorded on the same borrow.
              // (Only valid while the borrow is still live.)
              if (!b.isReleased && refs.length < 3 && rnd.nextInt(100) < 40) {
                refs.add(b.retainForPicture());
              }
            }
            if (refs.isNotEmpty && rnd.nextBool()) {
              final ManagedPictureRef<FakeImage> r =
                  refs.removeAt(rnd.nextInt(refs.length));
              r.release();
              expect(r.isReleased, isTrue);
            } else {
              b.release();
              expect(b.isReleased, isTrue);
              if (rnd.nextBool()) b.release(); // idempotent double release
              for (final ManagedPictureRef<FakeImage> r in refs) {
                r.release();
              }
              refs.clear();
              borrows.remove(b);
              refsByBorrow.remove(b);
            }
          }
        } else if (op < 85) {
          // Drop one live Picture ref.
          final List<MapEntry<ManagedImageBorrow<FakeImage>,
              List<ManagedPictureRef<FakeImage>>>> withRefs = refsByBorrow.entries
              .where((MapEntry<ManagedImageBorrow<FakeImage>,
                  List<ManagedPictureRef<FakeImage>>> e) => e.value.isNotEmpty)
              .toList();
          if (withRefs.isNotEmpty) {
            final MapEntry<ManagedImageBorrow<FakeImage>,
                List<ManagedPictureRef<FakeImage>>> e =
                withRefs[rnd.nextInt(withRefs.length)];
            final ManagedPictureRef<FakeImage> r =
                e.value.removeAt(rnd.nextInt(e.value.length));
            r.release();
          }
        } else if (op < 90) {
          // Invalidate current generation (relayout/teardown).
          h.c.invalidate();
        } else {
          // Read-only snapshot checks.
          h.c.debugCheckInvariants();
          h.c.collectUnused();
        }
        // Invariant after every step: every unreleased credential points to a
        // live, non-disposed resource; released ones throw on access.
        h.c.debugCheckInvariants();
        for (final ManagedImageBorrow<FakeImage> b in borrows) {
          if (!b.isReleased) {
            final FakeImage r = b.resource;
            expect(r.disposed, isFalse, reason: 'seed $seed step $step borrow');
            expect(b.entry.borrowCount, greaterThan(0));
          }
        }
        for (final List<ManagedPictureRef<FakeImage>> refs
            in refsByBorrow.values) {
          for (final ManagedPictureRef<FakeImage> r in refs) {
            if (!r.isReleased) {
              expect(r.resource.disposed, isFalse,
                  reason: 'seed $seed step $step picture ref');
              expect(r.isReleased, isFalse);
            }
          }
        }
        // Any handed-out resource that is already disposed must have zero
        // outstanding credentials on its entry (otherwise it would be UAF).
        for (final ManagedImageEntry<FakeImage> e in h.c.entries) {
          if (e.state == ManagedImageState.disposed) {
            expect(e.hasNoOwners, isTrue);
          }
        }
      }
      // Drain: complete every pending decode, let completion callbacks register
      // their borrows, then release all credentials.
      for (int round = 0; round < 4; round++) {
        for (final Pending p in h.pending) {
          if (!p.completer.isCompleted) h.give(p, width: p.key.bucket);
        }
        await settle();
        await settle();
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
      for (final ManagedImageBorrow<FakeImage> b in borrows) {
        for (final ManagedPictureRef<FakeImage> r in refsByBorrow[b]!) {
          r.release();
        }
        if (!b.isReleased) b.release();
      }
      borrows.clear();
      refsByBorrow.clear();
      await settle();
      h.c.collectUnused();
      h.c.invalidate();
      h.c.collectUnused();
      h.c.debugCheckInvariants();
      expect(h.c.liveEntryCount, 0, reason: 'seed $seed leaked entries');
      expect(
        h.c.entries.where((ManagedImageEntry<FakeImage> e) => e.isReady),
        isEmpty,
      );
      h.expectCleanDisposal();
      expect(h.doubleDispose, isEmpty);
    }
  });
}
