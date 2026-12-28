// Stage-3 tests: page recording tickets + independent multi-view display
// leases. Pure fake-resource tests for the ledger contract and randomized
// stress; plus a thin real-adapter test using EpubManagedImageStore<ui.Image>
// and a real ui.Picture to prove two display leases share one recorded
// Picture while the HD copy is pinned only until the last lease/cache root
// goes away.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_image_store.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';

class FakePage {
  FakePage(this.id);
  final int id;
  bool disposed = false;
  int drawCalls = 0;

  /// Simulates painting/replaying the recorded payload. Throws if the page
  /// was already retired/disposed (a real ui.Picture would crash similarly).
  void draw() {
    if (disposed) throw StateError('draw on retired FakePage#$id');
    drawCalls++;
  }
}

class Harness {
  final List<int> retiredIds = <int>[];
  final Set<int> doubleRetired = <int>{};
  final Map<String, int> ticketReleaseCounts = <String, int>{};
  final Map<String, int> ticketCreations = <String, int>{};
  int nextPageId = 1;
  int nextTicketId = 1;

  late final ManagedPageLedger<FakePage> ledger =
      ManagedPageLedger<FakePage>(onRetired: (FakePage p) {
    if (p.disposed) {
      doubleRetired.add(p.id);
      return;
    }
    p.disposed = true;
    retiredIds.add(p.id);
  });

  String newTicketLabel() => 't${nextTicketId++}';

  /// Add [n] fake release tickets to [s] and return their labels.
  List<String> addTickets(ManagedPageRecordingSession<FakePage> s, int n) {
    final List<String> labels = <String>[];
    for (int i = 0; i < n; i++) {
      final String label = newTicketLabel();
      ticketCreations[label] = (ticketCreations[label] ?? 0) + 1;
      s.recordCallback(label, () {
        ticketReleaseCounts[label] = (ticketReleaseCounts[label] ?? 0) + 1;
      });
      labels.add(label);
    }
    return labels;
  }

  FakePage newPage() => FakePage(nextPageId++);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ManagedPageLedger (fake resources)', () {
    test('successful recording with tickets or empty set publishes; retire releases tickets then onRetired once', () {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;

      // Text-only page: zero tickets is a valid successful recording.
      final ManagedPageRecordingSession<FakePage> emptyS =
          ledger.beginRecording('text-page');
      final FakePage emptyPage = h.newPage();
      final ManagedPageRecord<FakePage> emptyRec = emptyS.publish(emptyPage);
      expect(emptyRec.recordingTicketCount, 0);
      expect(emptyRec.isCacheOwned, isTrue);
      expect(emptyRec.isRetired, isFalse);
      expect(ledger.cachedCount, 1);
      expect(ledger.liveRecordCount, 1);

      // Illustrated page: recording tickets are held until retirement.
      final ManagedPageRecordingSession<FakePage> s =
          ledger.beginRecording('img-page');
      final List<String> labels = h.addTickets(s, 3);
      final FakePage imgPage = h.newPage();
      final ManagedPageRecord<FakePage> rec = s.publish(imgPage);
      expect(rec.recordingTicketCount, 3);
      expect(rec.generation, 0);
      expect(rec.serial, greaterThan(emptyRec.serial));
      expect(rec.isCacheOwned, isTrue);
      expect(rec.displayLeaseCount, 0);
      expect(identical(rec.payload, imgPage), isTrue);
      for (final String l in labels) {
        expect(h.ticketReleaseCounts[l], isNull, reason: 'ticket $l must stay held');
      }
      expect(ledger.cachedCount, 2);
      expect(ledger.liveRecordCount, 2);

      // abort() after successful publish is a no-op: tickets remain owned by record.
      s.abort();
      expect(h.ticketReleaseCounts.values.where((int n) => n > 0), isEmpty);
      expect(ledger.cachedRecord('img-page'), same(rec));

      // Evict text-only page: retires without tickets, onRetired once.
      expect(ledger.evict('text-page'), isTrue);
      expect(emptyRec.isRetired, isTrue);
      expect(emptyPage.disposed, isTrue);
      expect(h.retiredIds, <int>[emptyPage.id]);
      expect(ledger.retiredCount, 1);
      expect(ledger.liveRecordCount, 1);
      expect(() => emptyRec.payload, throwsStateError);
      expect(() => emptyPage.draw(), throwsStateError);
      expect(ledger.evict('text-page'), isFalse, reason: 'already evicted');

      // Evict illustrated page: tickets released reverse once, then payload retires once.
      expect(ledger.evict('img-page'), isTrue);
      expect(rec.isRetired, isTrue);
      expect(imgPage.disposed, isTrue);
      expect(h.retiredIds, <int>[emptyPage.id, imgPage.id]);
      for (final String l in labels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      expect(ledger.retiredCount, 2);
      expect(ledger.retiredTicketCount, 3);
      expect(ledger.liveRecordCount, 0);
      expect(ledger.cachedCount, 0);
      expect(() => rec.payload, throwsStateError);
      // Releasing again via evict/ticket is harmless.
      expect(ledger.evict('img-page'), isFalse);
      expect(ledger.retiredCount, 2);
      expect(h.doubleRetired, isEmpty);
    });

    test('recording that throws mid-way rolls back all adopted tickets/borrows with no leak', () async {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;
      final List<String> created = <String>[];

      // Simulate a drawing loop that adopts tickets one by one then throws.
      void failingRecording() {
        final ManagedPageRecordingSession<FakePage> s =
            ledger.beginRecording('fail-page');
        created.addAll(h.addTickets(s, 2));
        try {
          // Third image drawing fails before its ticket is adopted / or after:
          final String lateTicket = h.newTicketLabel();
          h.ticketCreations[lateTicket] = 1;
          final ManagedRecordingTicket owned =
              s.recordCallback(lateTicket, () {
            h.ticketReleaseCounts[lateTicket] =
                (h.ticketReleaseCounts[lateTicket] ?? 0) + 1;
          });
          created.add(lateTicket);
          expect(owned.isReleased, isFalse);
          throw StateError('simulated draw failure');
        } catch (_) {
          s.abort();
          rethrow;
        }
      }

      await expectLater(() async => failingRecording(), throwsStateError);
      expect(created.length, 3);
      for (final String l in created) {
        expect(h.ticketReleaseCounts[l], 1, reason: 'rollback must release $l once');
      }
      expect(ledger.cachedCount, 0);
      expect(ledger.liveRecordCount, 0);
      expect(ledger.publishedCount, 0);
      expect(ledger.retiredCount, 0);
      expect(() => failingRecording(), throwsStateError);
      for (final String l in created) {
        expect(h.ticketReleaseCounts[l], 1);
      }

      // Aborting a session explicitly is idempotent and publish afterwards fails.
      final ManagedPageRecordingSession<FakePage> aborted =
          ledger.beginRecording('aborted');
      final List<String> al = h.addTickets(aborted, 2);
      aborted.abort();
      aborted.abort();
      for (final String l in al) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      final FakePage neverPublished = h.newPage();
      expect(() => aborted.publish(neverPublished), throwsStateError);
      expect(neverPublished.disposed, isFalse, reason: 'ledger never owned payload');
      expect(ledger.cachedCount, 0);

      // Real-store style borrow ticket: rollback releases borrow -> store would dispose.
      int borrowReleases = 0;
      final ManagedPageRecordingSession<FakePage> s2 =
          ledger.beginRecording('borrow-rollback');
      final ManagedRecordingTicket bt = s2.recordCallback(
          'fake-borrow', () => borrowReleases++);
      expect(bt.isReleased, isFalse);
      expect(s2.ticketCount, 1);
      s2.abort();
      expect(borrowReleases, 1);
      expect(bt.isReleased, isTrue);
    });

    test('two views share one record with independent leases; evict keeps displayed page alive; last root retires once', () {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;
      final ManagedPageRecordingSession<FakePage> s = ledger.beginRecording('p:5');
      final List<String> labels = h.addTickets(s, 2);
      final FakePage page = h.newPage();
      final ManagedPageRecord<FakePage> rec = s.publish(page);

      // Two panes acquire display leases on the same cached record.
      final ManagedDisplayLease<FakePage> a = ledger.acquireDisplay('p:5')!;
      final ManagedDisplayLease<FakePage> b = ledger.acquireDisplay('p:5')!;
      expect(ledger.acquireDisplay('missing'), isNull);
      expect(identical(a.record, rec), isTrue);
      expect(identical(b.record, rec), isTrue);
      expect(identical(a.payload, page), isTrue);
      expect(identical(b.payload, page), isTrue);
      expect(rec.displayLeaseCount, 2);
      expect(ledger.displayLeaseCount, 2);
      a.payload.draw();
      b.payload.draw();
      expect(page.drawCalls, 2);

      // First pane exits: must NOT dispose or release tickets; other lease works.
      a.release();
      expect(a.isReleased, isTrue);
      expect(() => a.payload, throwsStateError);
      expect(rec.isRetired, isFalse);
      expect(page.disposed, isFalse);
      expect(rec.displayLeaseCount, 1);
      expect(b.payload.draw, returnsNormally);
      for (final String l in labels) {
        expect(h.ticketReleaseCounts[l], isNull);
      }
      expect(ledger.retiredCount, 0);
      // Double release/idempotence: no underflow, b still owns its lease.
      a.release();
      a.release();
      expect(rec.displayLeaseCount, 1);
      expect(identical(b.payload, page), isTrue);
      expect(() => b.payload.draw(), returnsNormally);

      // Cache eviction ONLY removes the reusable table entry.
      expect(ledger.evict('p:5'), isTrue);
      expect(ledger.cachedCount, 0);
      expect(rec.isCacheOwned, isFalse);
      expect(rec.isRetired, isFalse, reason: 'still displayed by lease b');
      expect(page.disposed, isFalse);
      expect(identical(b.payload, page), isTrue);
      expect(() => b.payload.draw(), returnsNormally);
      expect(ledger.acquireDisplay('p:5'), isNull, reason: 'cache miss for new view');
      for (final String l in labels) {
        expect(h.ticketReleaseCounts[l], isNull);
      }
      expect(ledger.retiredCount, 0);

      // Last root (lease b) gone: tickets released exactly once, payload retired once.
      b.release();
      expect(rec.isRetired, isTrue);
      expect(page.disposed, isTrue);
      expect(h.retiredIds, <int>[page.id]);
      expect(ledger.retiredCount, 1);
      expect(ledger.liveRecordCount, 0);
      expect(ledger.displayLeaseCount, 0);
      for (final String l in labels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      expect(() => rec.payload, throwsStateError);
      expect(() => b.payload, throwsStateError);
      // Releasing again cannot double-retire or underflow.
      b.release();
      expect(ledger.retiredCount, 1);
      expect(h.ticketReleaseCounts.values.fold<int>(0, (int s, int v) => s + v), 2);
      expect(h.doubleRetired, isEmpty);
    });

    test('cache root alone keeps page alive after last lease returns; last root retires once', () {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;
      final ManagedPageRecordingSession<FakePage> s = ledger.beginRecording('k');
      final List<String> labels = h.addTickets(s, 1);
      final FakePage page = h.newPage();
      final ManagedPageRecord<FakePage> rec = s.publish(page);
      final ManagedDisplayLease<FakePage> lease = ledger.acquireDisplay('k')!;
      lease.release();
      expect(rec.isRetired, isFalse, reason: 'cache still owns the record');
      expect(rec.displayLeaseCount, 0);
      expect(rec.isCacheOwned, isTrue);
      expect(page.disposed, isFalse);
      expect(h.ticketReleaseCounts[labels.single], isNull);
      expect(ledger.evict('k'), isTrue);
      expect(rec.isRetired, isTrue);
      expect(page.disposed, isTrue);
      expect(h.ticketReleaseCounts[labels.single], 1);
      expect(ledger.retiredCount, 1);
      expect(h.doubleRetired, isEmpty);
    });

    test('replacement/re-record separates old and new records; old lease keeps old object', () {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;
      // Old record under key 'page:9'.
      final ManagedPageRecordingSession<FakePage> sOld =
          ledger.beginRecording('page:9');
      final List<String> oldLabels = h.addTickets(sOld, 2);
      final FakePage oldPage = h.newPage();
      final ManagedPageRecord<FakePage> oldRec = sOld.publish(oldPage);
      final ManagedDisplayLease<FakePage> oldLease =
          ledger.acquireDisplay('page:9')!;
      expect(identical(oldLease.payload, oldPage), isTrue);

      // Replacement publish for same key (e.g. HD upgrade re-record): new session.
      final ManagedPageRecordingSession<FakePage> sNew =
          ledger.beginRecording('page:9');
      final List<String> newLabels = h.addTickets(sNew, 1);
      final FakePage newPage = h.newPage();
      final ManagedPageRecord<FakePage> newRec = sNew.publish(newPage);
      expect(newRec.serial, greaterThan(oldRec.serial));
      expect(newRec.generation, oldRec.generation);
      expect(identical(newRec, oldRec), isFalse);
      expect(identical(newRec.payload, newPage), isTrue);
      expect(identical(newRec.payload, oldPage), isFalse);
      expect(ledger.cachedRecord('page:9'), same(newRec));
      expect(oldRec.isCacheOwned, isFalse, reason: 'old lost cache root');
      expect(oldRec.isRetired, isFalse, reason: 'old lease still shows old page');
      expect(identical(oldLease.payload, oldPage), isTrue);
      expect(identical(oldLease.record, oldRec), isTrue);
      expect(() => oldLease.payload.draw(), returnsNormally);
      expect(oldPage.disposed, isFalse);
      for (final String l in oldLabels) {
        expect(h.ticketReleaseCounts[l], isNull);
      }
      // New requests get the new object, sharing it independently from old lease.
      final ManagedDisplayLease<FakePage> newLeaseA =
          ledger.acquireDisplay('page:9')!;
      final ManagedDisplayLease<FakePage> newLeaseB =
          ledger.acquireDisplay('page:9')!;
      expect(identical(newLeaseA.record, newRec), isTrue);
      expect(identical(newLeaseA.payload, newPage), isTrue);
      expect(identical(newLeaseB.payload, newPage), isTrue);
      expect(newRec.displayLeaseCount, 2);
      // Retiring new record does not touch old record/lease.
      newLeaseA.release();
      newLeaseB.release();
      expect(ledger.evict('page:9'), isTrue);
      expect(newRec.isRetired, isTrue);
      expect(newPage.disposed, isTrue);
      expect(oldRec.isRetired, isFalse);
      expect(oldPage.disposed, isFalse);
      expect(identical(oldLease.payload, oldPage), isTrue);
      expect(h.ticketReleaseCounts[oldLabels[0]], isNull);
      // Old generation object still only retires when its old lease ends.
      oldLease.release();
      expect(oldRec.isRetired, isTrue);
      expect(oldPage.disposed, isTrue);
      for (final String l in oldLabels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      for (final String l in newLabels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      expect(h.retiredIds.toSet(), <int>{oldPage.id, newPage.id});
      expect(h.doubleRetired, isEmpty);
    });

    test('invalidate and clear detach cache, reject stale recordings with rollback, never free displayed pages early', () {
      final Harness h = Harness();
      final ManagedPageLedger<FakePage> ledger = h.ledger;
      // Displayed record A (lease kept), idle cached record B.
      final ManagedPageRecordingSession<FakePage> sA = ledger.beginRecording('A');
      final List<String> aLabels = h.addTickets(sA, 2);
      final FakePage pageA = h.newPage();
      final ManagedPageRecord<FakePage> recA = sA.publish(pageA);
      final ManagedDisplayLease<FakePage> leaseA = ledger.acquireDisplay('A')!;
      final ManagedPageRecordingSession<FakePage> sB = ledger.beginRecording('B');
      final List<String> bLabels = h.addTickets(sB, 1);
      final FakePage pageB = h.newPage();
      final ManagedPageRecord<FakePage> recB = sB.publish(pageB);
      expect(ledger.cachedCount, 2);

      // In-flight recording started before invalidate (with tickets already adopted).
      final ManagedPageRecordingSession<FakePage> inFlight =
          ledger.beginRecording('C');
      final List<String> cLabels = h.addTickets(inFlight, 2);
      final FakePage stalePayload = h.newPage();

      final int gen = ledger.invalidate();
      expect(gen, 1);
      expect(ledger.generation, 1);
      // A remains fully alive for old lease; B was idle and retires now.
      expect(recA.isCacheOwned, isFalse);
      expect(recA.isRetired, isFalse);
      expect(pageA.disposed, isFalse);
      expect(identical(leaseA.payload, pageA), isTrue);
      expect(() => leaseA.payload.draw(), returnsNormally);
      for (final String l in aLabels) {
        expect(h.ticketReleaseCounts[l], isNull);
      }
      expect(recB.isRetired, isTrue);
      expect(pageB.disposed, isTrue);
      expect(h.ticketReleaseCounts[bLabels.single], 1);
      expect(ledger.cachedCount, 0);
      expect(ledger.acquireDisplay('A'), isNull);
      expect(ledger.acquireDisplay('B'), isNull);

      // Stale session publish is rejected; its tickets are rolled back, payload not entered/retired.
      expect(() => inFlight.publish(stalePayload), throwsStateError);
      for (final String l in cLabels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      expect(stalePayload.disposed, isFalse);
      expect(ledger.cachedCount, 0);
      expect(ledger.liveRecordCount, 1, reason: 'only old displayed record A');
      expect(ledger.publishedCount, 2);
      expect(ledger.retiredCount, 1);

      // New generation can reuse key 'A' with a brand new record; old lease still points old.
      final ManagedPageRecordingSession<FakePage> sA2 = ledger.beginRecording('A');
      final List<String> a2Labels = h.addTickets(sA2, 1);
      final FakePage pageA2 = h.newPage();
      final ManagedPageRecord<FakePage> recA2 = sA2.publish(pageA2);
      expect(recA2.generation, 1);
      expect(recA2.serial, greaterThan(recA.serial));
      expect(ledger.cachedRecord('A'), same(recA2));
      expect(ledger.cachedCount, 1);
      expect(recA.isRetired, isFalse);
      expect(identical(leaseA.payload, pageA), isTrue);
      final ManagedDisplayLease<FakePage> newLease = ledger.acquireDisplay('A')!;
      expect(identical(newLease.record, recA2), isTrue);
      expect(identical(newLease.payload, pageA2), isTrue);
      expect(identical(newLease.payload, pageA), isFalse);

      // clear(): new lease on A2 still held; A old still held; neither freed early.
      final ManagedPageRecordingSession<FakePage> inFlight2 =
          ledger.beginRecording('D');
      final List<String> dLabels = h.addTickets(inFlight2, 1);
      ledger.clear();
      expect(ledger.generation, 2);
      expect(ledger.cachedCount, 0);
      expect(recA2.isRetired, isFalse);
      expect(pageA2.disposed, isFalse);
      expect(identical(newLease.payload, pageA2), isTrue);
      expect(recA.isRetired, isFalse);
      expect(identical(leaseA.payload, pageA), isTrue);
      expect(() => inFlight2.publish(h.newPage()), throwsStateError);
      expect(h.ticketReleaseCounts[dLabels.single], 1);

      // Releasing old A and new A2 independently retires each once at its own last lease.
      leaseA.release();
      expect(recA.isRetired, isTrue);
      expect(pageA.disposed, isTrue);
      for (final String l in aLabels) {
        expect(h.ticketReleaseCounts[l], 1);
      }
      expect(recA2.isRetired, isFalse);
      expect(identical(newLease.payload, pageA2), isTrue);
      newLease.release();
      expect(recA2.isRetired, isTrue);
      expect(pageA2.disposed, isTrue);
      expect(h.ticketReleaseCounts[a2Labels.single], 1);
      expect(ledger.liveRecordCount, 0);
      expect(ledger.displayLeaseCount, 0);
      expect(h.doubleRetired, isEmpty);
      expect(h.retiredIds.toSet(), <int>{pageA.id, pageB.id, pageA2.id});
    });

    test('stress: randomized record/publish/acquire/release/evict/replace/invalidate keeps ownership invariants', () {
      for (final int seed in <int>[1, 7, 42, 314, 2718]) {
        final math.Random rnd = math.Random(seed);
        final Harness h = Harness();
        final ManagedPageLedger<FakePage> ledger = h.ledger;
        final List<String> keys = <String>['k0', 'k1', 'k2', 'k3', 'k4', 'k5'];
        final List<ManagedPageRecordingSession<FakePage>> openSessions =
            <ManagedPageRecordingSession<FakePage>>[];
        final Map<ManagedPageRecordingSession<FakePage>, List<String>>
            sessionTickets = <ManagedPageRecordingSession<FakePage>, List<String>>{};
        final List<ManagedDisplayLease<FakePage>> leases =
            <ManagedDisplayLease<FakePage>>[];
        final Set<int> publishedPageIds = <int>{};
        const int steps = 480;
        for (int step = 0; step < steps; step++) {
          final int op = rnd.nextInt(100);
          if (op < 24) {
            // Begin a recording attempt in the current generation and adopt 0..3 tickets.
            final String key = keys[rnd.nextInt(keys.length)];
            final ManagedPageRecordingSession<FakePage> s = ledger.beginRecording(key);
            openSessions.add(s);
            sessionTickets[s] = h.addTickets(s, rnd.nextInt(4));
          } else if (op < 48) {
            // Publish or abort a random open session.
            if (openSessions.isNotEmpty) {
              final int i = rnd.nextInt(openSessions.length);
              final ManagedPageRecordingSession<FakePage> s = openSessions.removeAt(i);
              final List<String> labels = sessionTickets.remove(s)!;
              final int choice = rnd.nextInt(100);
              if (choice < 25) {
                s.abort();
                for (final String l in labels) {
                  expect(h.ticketReleaseCounts[l], 1);
                }
              } else {
                final FakePage p = h.newPage();
                try {
                  final ManagedPageRecord<FakePage> rec = s.publish(p);
                  publishedPageIds.add(p.id);
                  expect(rec.recordingTicketCount, labels.length);
                  expect(rec.isCacheOwned, isTrue);
                  expect(ledger.cachedRecord(s.cacheKey), same(rec));
                } on StateError {
                  // Stale generation: publish rejected and rolled back.
                  expect(p.disposed, isFalse);
                  for (final String l in labels) {
                    expect(h.ticketReleaseCounts[l], 1);
                  }
                }
              }
            }
          } else if (op < 68) {
            // Display acquire on a random key (cache hit or miss).
            final String key = keys[rnd.nextInt(keys.length)];
            final ManagedDisplayLease<FakePage>? lease = ledger.acquireDisplay(key);
            if (lease != null) {
              leases.add(lease);
              final FakePage p = lease.payload;
              expect(p.disposed, isFalse);
              p.draw();
              expect(identical(p, ledger.cachedRecord(key)!.payload), isTrue);
            }
          } else if (op < 82) {
            // Release a random display lease (possibly twice).
            if (leases.isNotEmpty) {
              final int i = rnd.nextInt(leases.length);
              final ManagedDisplayLease<FakePage> lease = leases[i];
              final FakePage p = lease.payload;
              final int drawsBefore = p.drawCalls;
              lease.release();
              expect(lease.isReleased, isTrue);
              expect(() => lease.payload, throwsStateError);
              if (rnd.nextBool()) lease.release(); // idempotent
              expect(p.drawCalls, drawsBefore, reason: 'release must not draw');
              leases.removeAt(i);
            }
          } else if (op < 91) {
            // Cache eviction only: by key or predicate (e.g. LRU trim).
            if (rnd.nextBool()) {
              ledger.evict(keys[rnd.nextInt(keys.length)]);
            } else {
              ledger.evictWhere((String k, ManagedPageRecord<FakePage> r) =>
                  rnd.nextInt(100) < 35);
            }
          } else if (op < 96) {
            ledger.invalidate();
          } else {
            ledger.clear();
          }

          // ---- Invariants after every step ----
          // Outstanding leases keep their exact payload alive/readable.
          final Map<ManagedPageRecord<FakePage>, int> expectedLeases =
              <ManagedPageRecord<FakePage>, int>{};
          for (final ManagedDisplayLease<FakePage> lease in leases) {
            expect(lease.isReleased, isFalse);
            final ManagedPageRecord<FakePage> rec = lease.record;
            expect(rec.isRetired, isFalse, reason: 'seed $seed step $step: leased record retired');
            expect(rec.isCacheOwned || rec.displayLeaseCount > 0, isTrue);
            final FakePage p = lease.payload;
            expect(p.disposed, isFalse);
            expect(identical(p, rec.payload), isTrue);
            expectedLeases[rec] = (expectedLeases[rec] ?? 0) + 1;
          }
          // Live records: no negative counts, cache membership consistent, payload alive.
          for (final ManagedPageRecord<FakePage> rec in ledger.liveRecords) {
            expect(rec.isRetired, isFalse);
            expect(rec.displayLeaseCount, greaterThanOrEqualTo(0));
            expect(rec.displayLeaseCount,
                greaterThanOrEqualTo(expectedLeases[rec] ?? 0));
            expect(rec.displayLeaseCount > 0 || rec.isCacheOwned, isTrue,
                reason: 'no live record without a root');
            if (rec.isCacheOwned) {
              expect(ledger.cachedRecord(rec.cacheKey), same(rec));
              // One cached record per key; replacement never leaves two cache-owned same key.
            } else {
              expect(rec.displayLeaseCount, greaterThan(0));
            }
            expect(rec.payload.disposed, isFalse);
          }
          // Ledger live set equals records with a root.
          expect(ledger.liveRecordCount,
              ledger.liveRecords.where((ManagedPageRecord<FakePage> r) => !r.isRetired).length);
          expect(ledger.liveRecordCount, lessThanOrEqualTo(publishedPageIds.length));
          // Release counters never exceed one per ticket (no double-free callback).
          for (final MapEntry<String, int> e in h.ticketReleaseCounts.entries) {
            expect(e.value, lessThanOrEqualTo(1),
                reason: 'seed $seed step $step ticket ${e.key} released ${e.value} times');
          }
          // No page retired twice.
          expect(h.doubleRetired, isEmpty);
          expect(ledger.retiredCount, h.retiredIds.length);
        }
        // ---- Drain: abort every unfinished recording, release every lease, clear cache ----
        for (final ManagedPageRecordingSession<FakePage> s in openSessions) {
          s.abort();
        }
        openSessions.clear();
        for (final ManagedDisplayLease<FakePage> lease in leases) {
          lease.release();
          lease.release(); // idempotent
        }
        leases.clear();
        ledger.evictWhere((String k, ManagedPageRecord<FakePage> r) => true);
        ledger.clear();
        expect(ledger.liveRecordCount, 0, reason: 'seed $seed leaked records');
        expect(ledger.cachedCount, 0);
        expect(ledger.displayLeaseCount, 0);
        expect(ledger.retiredCount, publishedPageIds.length,
            reason: 'seed $seed every published record retires exactly once');
        expect(h.retiredIds.toSet(), publishedPageIds);
        expect(h.retiredIds.length, publishedPageIds.length);
        expect(h.doubleRetired, isEmpty);
        // Every ticket ever created by this seed was released exactly once.
        expect(h.ticketCreations.keys.toSet(), h.ticketReleaseCounts.keys.toSet(),
            reason: 'seed $seed some adopted ticket never released');
        for (final String label in h.ticketCreations.keys) {
          expect(h.ticketReleaseCounts[label], 1,
              reason: 'seed $seed ticket $label');
        }
        // Every published fake payload was disposed exactly once (retiredIds set
        // equality + doubleRetired empty above). Further eviction/invalidate is inert.
        ledger.evictWhere((String k, ManagedPageRecord<FakePage> r) => true);
        ledger.invalidate();
        expect(ledger.retiredCount, publishedPageIds.length);
      }
    });
  });

  group('thin real adapter: EpubManagedImageStore<ui.Image> + real ui.Picture', () {
    test('two display leases share one Picture; HD image pinned until cache+last lease gone', () async {
      // Generate a real PNG fixture in process (no download, no user files).
      final ui.PictureRecorder genRec = ui.PictureRecorder();
      ui.Canvas(genRec).drawRect(
        const ui.Rect.fromLTWH(0, 0, 320, 180),
        ui.Paint()..color = const ui.Color(0xFF2266AA),
      );
      final ui.Picture genPic = genRec.endRecording();
      final ui.Image genImg = await genPic.toImage(320, 180);
      final ByteData? genPng =
          await genImg.toByteData(format: ui.ImageByteFormat.png);
      genImg.dispose();
      genPic.dispose();
      final Uint8List pngBytes =
          genPng!.buffer.asUint8List(genPng.offsetInBytes, genPng.lengthInBytes);

      final EpubManagedImageStore store = EpubManagedImageStore(
        read: (String path) => path == 'OEBPS/a.png' ? pngBytes : null,
      );
      final ManagedImageBorrow<ui.Image> borrow = (await store.acquire(
          epoch: 11, path: 'OEBPS/a.png', bucket: 256))!;
      final ui.Image hd = borrow.resource;
      expect(hd.width, 256);
      expect(hd.height, 144); // 180*256/320=144
      // Record a real Picture that draws the real HD ui.Image.
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawImageRect(
        hd,
        const ui.Rect.fromLTWH(0, 0, 256, 144),
        const ui.Rect.fromLTWH(0, 0, 256, 144),
        ui.Paint(),
      );
      final ui.Picture picture = rec.endRecording();
      final ManagedPictureRef<ui.Image> picRef = borrow.retainForPicture();
      // Borrow released; only the recorded-Picture credential pins the HD image.
      borrow.release();
      expect(hd.debugDisposed, isFalse);
      expect(store.borrowCount, 0);
      expect(store.pictureRefCount, 1);
      expect(store.readyEntries, 1);

      final List<ui.Picture> retiredPictures = <ui.Picture>[];
      final ManagedPageLedger<ui.Picture> ledger =
          ManagedPageLedger<ui.Picture>(onRetired: (ui.Picture p) {
        retiredPictures.add(p);
        p.dispose();
      });
      final ManagedPageRecordingSession<ui.Picture> s =
          ledger.beginRecording('epub#1:3:white:#256');
      final ManagedRecordingTicket ticket =
          s.recordPictureRef(picRef, debugLabel: 'Image00003@256');
      final ManagedPageRecord<ui.Picture> record = s.publish(picture);
      expect(ticket.isReleased, isFalse);
      expect(record.recordingTicketCount, 1);

      // Two panes acquire display leases on the same cached recorded page.
      final ManagedDisplayLease<ui.Picture> paneA =
          ledger.acquireDisplay('epub#1:3:white:#256')!;
      final ManagedDisplayLease<ui.Picture> paneB =
          ledger.acquireDisplay('epub#1:3:white:#256')!;
      expect(identical(paneA.payload, picture), isTrue);
      expect(identical(paneB.payload, picture), isTrue);
      expect(picture.debugDisposed, isFalse);
      expect(record.displayLeaseCount, 2);

      // Pane A exits: page and real picture stay alive, HD still pinned by picRef.
      paneA.release();
      expect(record.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(identical(paneB.payload, picture), isTrue);
      expect(hd.debugDisposed, isFalse);
      expect(store.pictureRefCount, 1);
      expect(store.readyEntries, 1);

      // Cache evicts the reusable entry while pane B still shows it: no retire.
      expect(ledger.evict('epub#1:3:white:#256'), isTrue);
      expect(record.isCacheOwned, isFalse);
      expect(record.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(identical(paneB.payload, picture), isTrue);
      expect(hd.debugDisposed, isFalse);
      expect(store.pictureRefCount, 1);
      expect(retiredPictures, isEmpty);

      // Last lease exits: ticket releases real ManagedPictureRef -> ui.Image disposed;
      // onRetired disposes the real ui.Picture; both exactly once.
      paneB.release();
      paneB.release(); // idempotent, no double dispose
      expect(record.isRetired, isTrue);
      expect(retiredPictures.length, 1);
      expect(identical(retiredPictures.single, picture), isTrue);
      expect(picture.debugDisposed, isTrue);
      expect(hd.debugDisposed, isTrue);
      expect(store.pictureRefCount, 0);
      expect(store.liveEntries, 0);
      expect(store.readyEntries, 0);
      expect(store.readyBytes, 0);
      expect(store.stats.resourcesDisposed, 1);
      expect(ticket.isReleased, isTrue);
      expect(ledger.retiredCount, 1);
      expect(ledger.retiredTicketCount, 1);
      expect(ledger.liveRecordCount, 0);
      expect(() => record.payload, throwsStateError);
      expect(() => paneA.payload, throwsStateError);
      expect(() => ticket.release(), returnsNormally);
      store.dispose();
    });
  });
}
