// Stage-5 tests for the independent ManagedPagedPictureCache adapter.
// Real ui.PictureRecorder/ui.Picture for every recording; real-adapter groups
// use EpubManagedImageStore's real ui.Image. Fake tickets are only release
// counters (rollback/stress), never a replacement for real Picture/Image
// disposal checks. Old PagedVectorCache is untouched and not used here.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_image_store.dart';
import 'package:notecraft/legacy/epub_engine/managed_page_leases.dart';
import 'package:notecraft/reader/paged/managed_paged_picture_cache.dart';

const ui.Color kPaper = ui.Color(0xFFF5F0E6);
const ui.Color kPaper2 = ui.Color(0xFFFFFFFF);

Future<Uint8List> _makePng(int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF2266AA));
  c.drawRect(ui.Rect.fromLTWH(w * 0.25, h * 0.25, w * 0.5, h * 0.5),
      ui.Paint()..color = const ui.Color(0xFFFFCC00));
  final ui.Picture p = rec.endRecording();
  final ui.Image im = await p.toImage(w, h);
  final ByteData? bd = await im.toByteData(format: ui.ImageByteFormat.png);
  im.dispose();
  p.dispose();
  return bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
}

void _drawSimple(ui.Canvas canvas, ui.Color color) {
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 40, 30),
      ui.Paint()..color = color);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ManagedPagedPictureCache (real ui.Picture; fake tickets only where noted)', () {
    test('key format matches old rule: bookKey/page/paperARGB/contentTag, zoom absent; instances independent', () {
      const ui.Color paper = kPaper;
      final int argb = paper.toARGB32();
      expect(
        ManagedPagedPictureCache.keyForBook(
            bookKey: 'epub#7', page: 35, paper: paper),
        'epub#7:35:$argb',
      );
      expect(
        ManagedPagedPictureCache.keyForBook(
            bookKey: 'epub#7', page: 35, paper: paper, contentTag: '768'),
        'epub#7:35:$argb:#768',
      );
      expect(
        ManagedPagedPictureCache.keyForBook(
            bookKey: 'epub#7',
            page: 1360,
            paper: kPaper2,
            contentTag: '768/768@p'),
        'epub#7:1360:${kPaper2.toARGB32()}:#768/768@p',
      );
      // Same formula as old PagedVectorCache.keyFor (verified by literal form).
      String oldFormat(String bookKey, int page, ui.Color paper, String tag) =>
          '$bookKey:$page:${paper.toARGB32()}${tag.isEmpty ? '' : ':#$tag'}';
      expect(
        ManagedPagedPictureCache.keyForBook(
            bookKey: 'epub#12', page: 9, paper: kPaper, contentTag: '1024/256@p'),
        oldFormat('epub#12', 9, kPaper, '1024/256@p'),
      );
      final ManagedPagedPictureCache a =
          ManagedPagedPictureCache(bookKey: 'epub#1', maxEntries: 2);
      final ManagedPagedPictureCache b =
          ManagedPagedPictureCache(bookKey: 'epub#2', maxEntries: 2);
      expect(a.maxEntries, 2);
      expect(a.maxBytes, ManagedPagedPictureCache.kDefaultMaxBytes);
      expect(a.keyFor(page: 3, paper: kPaper, contentTag: '768'),
          isNot(b.keyFor(page: 3, paper: kPaper, contentTag: '768')));
      a.recordPage(
          page: 3,
          paper: kPaper,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFFAA0000)));
      expect(a.cachedCount, 1);
      expect(b.cachedCount, 0, reason: 'instance-owned, not process-global');
      expect(b.peekRecord(page: 3, paper: kPaper, contentTag: '768'), isNull);
      a.close();
      b.close();
      expect(() => ManagedPagedPictureCache(bookKey: ''), throwsArgumentError);
      expect(() => ManagedPagedPictureCache(bookKey: 'x', maxEntries: 0),
          throwsArgumentError);
      expect(() => ManagedPagedPictureCache(bookKey: 'x', maxBytes: 0),
          throwsArgumentError);
    });

    test('zero-ticket real page: same-key hit shares record; evict detaches leased root only; no premature Picture dispose', () {
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#1', maxEntries: 2, maxBytes: 1 << 20);
      final ManagedPageRecord<ui.Picture> rec = cache.recordPage(
        page: 1,
        paper: kPaper,
        paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
            _drawSimple(c, const ui.Color(0xFF00AA00)),
      );
      final ui.Picture pic = rec.payload;
      expect(rec.recordingTicketCount, 0, reason: 'text-only page = valid 0 tickets');
      expect(rec.generation, 0);
      expect(cache.cachedCount, 1);
      expect(cache.publishedPictures, 1);
      expect(cache.retiredPictures, 0);
      expect(identical(cache.peekRecord(page: 1, paper: kPaper), rec), isTrue);
      expect(cache.hasCached(page: 1, paper: kPaper), isTrue);
      expect(cache.peekRecord(page: 1, paper: kPaper2), isNull);

      final ManagedDisplayLease<ui.Picture> a =
          cache.acquireDisplayLease(page: 1, paper: kPaper)!;
      final ManagedDisplayLease<ui.Picture> b =
          cache.acquireDisplayLease(page: 1, paper: kPaper)!;
      expect(identical(a.record, rec), isTrue);
      expect(identical(b.record, rec), isTrue);
      expect(identical(a.payload, pic), isTrue);
      expect(identical(b.payload, pic), isTrue);
      expect(rec.displayLeaseCount, 2);
      expect(cache.displayLeaseCount, 2);

      a.release();
      expect(() => a.payload, throwsStateError);
      expect(rec.isRetired, isFalse);
      expect(pic.debugDisposed, isFalse);
      expect(identical(b.payload, pic), isTrue);
      expect(rec.displayLeaseCount, 1);

      // Default evict refuses leased record. Forced detach only drops cache root.
      expect(cache.evict(page: 1, paper: kPaper), isFalse);
      expect(cache.cachedCount, 1);
      expect(cache.forcedLeasedEvictions, 0);
      expect(cache.evict(page: 1, paper: kPaper, includeLeased: true), isTrue);
      expect(cache.forcedLeasedEvictions, 1);
      expect(cache.cachedCount, 0);
      expect(cache.liveRecordCount, 1, reason: 'still displayed by lease b');
      expect(rec.isCacheOwned, isFalse);
      expect(rec.isRetired, isFalse);
      expect(pic.debugDisposed, isFalse);
      expect(identical(b.payload, pic), isTrue);
      expect(cache.acquireDisplayLease(page: 1, paper: kPaper), isNull);

      b.release();
      b.release();
      expect(rec.isRetired, isTrue);
      expect(pic.debugDisposed, isTrue);
      expect(cache.liveRecordCount, 0);
      expect(cache.displayLeaseCount, 0);
      expect(cache.retiredPictures, 1);
      expect(cache.retiredCount, 1);
      expect(() => rec.payload, throwsStateError);
      cache.close();
      expect(cache.retiredPictures, 1);
    });

    test('recording exception rolls back adopted tickets and leaks no published Picture; stale publish rejected', () {
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#exc', maxEntries: 4, maxBytes: 1 << 20);
      final Map<String, int> released = <String, int>{};
      void throwingPaint(ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) {
        _drawSimple(c, const ui.Color(0xFF0000AA));
        s.recordCallback('ticket-a', () => released['a'] = (released['a'] ?? 0) + 1);
        s.recordCallback('ticket-b', () => released['b'] = (released['b'] ?? 0) + 1);
        throw StateError('simulated draw failure');
      }
      expect(
        () => cache.recordPage(
            page: 2, paper: kPaper, contentTag: '768', paint: throwingPaint),
        throwsStateError,
      );
      expect(released['a'], 1);
      expect(released['b'], 1);
      expect(cache.cachedCount, 0);
      expect(cache.cachedBytes, 0);
      expect(cache.liveRecordCount, 0);
      expect(cache.publishedPictures, 0);
      expect(cache.publishedCount, 0);
      expect(cache.retiredPictures, 0);
      expect(cache.retiredCount, 0);

      // invalidate inside paint -> session stale: publish rejected, tickets
      // rolled back and the already-recorded Picture disposed (no publish).
      expect(
        () => cache.recordPage(
          page: 2,
          paper: kPaper,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) {
            _drawSimple(c, const ui.Color(0xFF0000AA));
            s.recordCallback('ticket-stale',
                () => released['stale'] = (released['stale'] ?? 0) + 1);
            cache.invalidate();
          },
        ),
        throwsStateError,
      );
      expect(released['stale'], 1);
      expect(cache.cachedCount, 0);
      expect(cache.liveRecordCount, 0);
      expect(cache.publishedPictures, 0);
      expect(cache.retiredPictures, 0);

      final ManagedPageRecord<ui.Picture> ok = cache.recordPage(
          page: 2,
          paper: kPaper,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF00AA00)));
      expect(cache.cachedCount, 1);
      expect(ok.payload.debugDisposed, isFalse);
      cache.close();
      expect(ok.isRetired, isTrue);
    });

    test('different tags/paper coexist; replacing same key keeps old lease on old Picture', () {
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#tags', maxEntries: 4, maxBytes: 1 << 20);
      final ManagedPageRecord<ui.Picture> rec768 = cache.recordPage(
          page: 5,
          paper: kPaper,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF110000)));
      final ManagedPageRecord<ui.Picture> rec1024 = cache.recordPage(
          page: 5,
          paper: kPaper,
          contentTag: '1024',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF001100)));
      expect(cache.cachedCount, 2);
      expect(identical(rec768, rec1024), isFalse);
      expect(identical(rec768.payload, rec1024.payload), isFalse);
      expect(rec1024.serial, greaterThan(rec768.serial));
      final ManagedDisplayLease<ui.Picture> l768 =
          cache.acquireDisplayLease(page: 5, paper: kPaper, contentTag: '768')!;
      final ManagedDisplayLease<ui.Picture> l1024 =
          cache.acquireDisplayLease(page: 5, paper: kPaper, contentTag: '1024')!;
      expect(identical(l768.payload, rec768.payload), isTrue);
      expect(identical(l1024.payload, rec1024.payload), isTrue);
      final ManagedPageRecord<ui.Picture> recWhite = cache.recordPage(
          page: 5,
          paper: kPaper2,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF000011)));
      expect(cache.cachedCount, 3);
      expect(identical(recWhite, rec768), isFalse);

      final ui.Picture oldPic = rec768.payload;
      final ManagedPageRecord<ui.Picture> rec768New = cache.recordPage(
          page: 5,
          paper: kPaper,
          contentTag: '768',
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF220000)));
      expect(rec768New.serial, greaterThan(rec768.serial));
      expect(identical(cache.peekRecord(page: 5, paper: kPaper, contentTag: '768'),
          rec768New), isTrue);
      expect(rec768.isCacheOwned, isFalse);
      expect(rec768.isRetired, isFalse, reason: 'old lease holds old picture');
      expect(oldPic.debugDisposed, isFalse);
      expect(identical(l768.payload, oldPic), isTrue);
      expect(identical(l1024.payload, rec1024.payload), isTrue);
      final ManagedDisplayLease<ui.Picture> newLease =
          cache.acquireDisplayLease(page: 5, paper: kPaper, contentTag: '768')!;
      expect(identical(newLease.record, rec768New), isTrue);
      expect(identical(newLease.payload, rec768New.payload), isTrue);
      expect(identical(newLease.payload, oldPic), isFalse);
      l768.release();
      expect(rec768.isRetired, isTrue);
      expect(oldPic.debugDisposed, isTrue);
      expect(rec768New.isRetired, isFalse);
      expect(rec768New.payload.debugDisposed, isFalse);
      l1024.release();
      newLease.release();
      cache.close();
      expect(rec1024.isRetired, isTrue);
      expect(rec768New.isRetired, isTrue);
      expect(recWhite.isRetired, isTrue);
      expect(cache.retiredPictures, 4);
    });

    test('maxEntries/maxBytes budget evicts LRU unleased only; explicit bytesOf provider; leased kept alive', () {
      final List<int> planned = <int>[100, 100, 100, 100, 100, 400, 120];
      int next = 0;
      final Map<ui.Picture, int> weight = Map<ui.Picture, int>.identity();
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
        bookKey: 'epub#budget',
        maxEntries: 3,
        maxBytes: 250,
        bytesOf: (ui.Picture p) {
          final int w = planned[next++ % planned.length];
          weight[p] = w;
          return w;
        },
      );
      ManagedPageRecord<ui.Picture> rec(int page) => cache.recordPage(
          page: page,
          paper: kPaper,
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF000088)));

      final ManagedPageRecord<ui.Picture> r0 = rec(0); // 100
      final ui.Picture pic0 = r0.payload;
      final ManagedPageRecord<ui.Picture> r1 = rec(1); // 100
      final ui.Picture pic1 = r1.payload;
      final ManagedPageRecord<ui.Picture> r2 = rec(2); // 100
      final ui.Picture pic2 = r2.payload;
      expect(weight[pic0], 100);
      expect(cache.cachedCount, 2, reason: '300>250: oldest unleased r0 evicted');
      expect(cache.cachedBytes, 200);
      expect(r0.isRetired, isTrue);
      expect(pic0.debugDisposed, isTrue);
      expect(identical(cache.peekRecord(page: 1, paper: kPaper), r1), isTrue);
      expect(identical(cache.peekRecord(page: 2, paper: kPaper), r2), isTrue);
      expect(pic1.debugDisposed, isFalse);
      expect(pic2.debugDisposed, isFalse);

      // Lease r2; inserting r3/r4 must never evict leased r2.
      final ManagedDisplayLease<ui.Picture> lease2 =
          cache.acquireDisplayLease(page: 2, paper: kPaper)!;
      final ManagedPageRecord<ui.Picture> r3 = rec(3); // 100
      expect(r1.isRetired, isTrue, reason: 'r1 oldest unleased evicted');
      expect(r2.isRetired, isFalse);
      expect(pic2.debugDisposed, isFalse);
      expect(identical(lease2.payload, pic2), isTrue);
      final ManagedPageRecord<ui.Picture> r4 = rec(4); // 100
      expect(r3.isRetired, isTrue, reason: 'r3 oldest unleased after leased r2 skipped');
      expect(r2.isRetired, isFalse);
      expect(r4.isRetired, isFalse);
      expect(cache.cachedCount, 2);
      expect(cache.cachedBytes, 200);
      expect(r2.isCacheOwned, isTrue);
      expect(identical(cache.peekRecord(page: 2, paper: kPaper), r2), isTrue);

      // Release r2 lease: still cached (cache root remains). Insert oversize 400.
      lease2.release();
      expect(r2.isRetired, isFalse);
      final ManagedPageRecord<ui.Picture> big = rec(5); // 400 > maxBytes 250
      final ui.Picture bigPic = big.payload;
      expect(weight[bigPic], 400);
      expect(r2.isRetired, isTrue, reason: 'unleased r2 evicted while shrinking to oversize');
      expect(pic2.debugDisposed, isTrue);
      expect(r4.isRetired, isTrue);
      expect(big.isRetired, isFalse);
      expect(cache.cachedCount, 1, reason: 'single oversize record allowed');
      expect(cache.cachedBytes, 400);

      final ManagedPageRecord<ui.Picture> small = rec(6); // 120
      expect(big.isRetired, isTrue);
      expect(bigPic.debugDisposed, isTrue);
      expect(small.isRetired, isFalse);
      expect(cache.cachedCount, 1);
      expect(cache.cachedBytes, 120);
      expect(cache.retiredPictures, cache.retiredCount);
      cache.close();
      expect(small.isRetired, isTrue);
      expect(cache.liveRecordCount, 0);
      expect(cache.cachedCount, 0);
      expect(cache.cachedBytes, 0);
      expect(cache.retiredPictures, 7);
    });

    test('leased records skipped by budget/trim; clear/invalidate/close keep live leases valid', () {
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#leases', maxEntries: 1, maxBytes: 1 << 20);
      ManagedPageRecord<ui.Picture> rec(int page) => cache.recordPage(
          page: page,
          paper: kPaper,
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF008800)));
      final ManagedPageRecord<ui.Picture> r0 = rec(0);
      final ManagedDisplayLease<ui.Picture> l0 =
          cache.acquireDisplayLease(page: 0, paper: kPaper)!;
      final ui.Picture p0 = r0.payload;
      final ManagedPageRecord<ui.Picture> r1 = rec(1);
      final ui.Picture p1 = r1.payload;
      expect(cache.cachedCount, 2, reason: 'r0 leased cannot evict; r1 protected on insert');
      expect(r0.isRetired, isFalse);
      expect(p0.debugDisposed, isFalse);
      expect(r1.isRetired, isFalse);
      // trimToBudget has no protected key: r0 leased skipped; r1 unleased evicted.
      expect(cache.trimToBudget(), 1);
      expect(r1.isRetired, isTrue);
      expect(p1.debugDisposed, isTrue);
      expect(r0.isRetired, isFalse);
      expect(p0.debugDisposed, isFalse);
      expect(identical(l0.payload, p0), isTrue);
      expect(cache.cachedCount, 1);
      l0.release();
      expect(r0.isRetired, isFalse, reason: 'still cached after last lease');
      expect(cache.evict(page: 0, paper: kPaper), isTrue);
      expect(r0.isRetired, isTrue);
      expect(p0.debugDisposed, isTrue);
      expect(cache.cachedCount, 0);
      cache.close();

      // Fresh cache for clear / invalidate / close semantics.
      final ManagedPagedPictureCache c2 = ManagedPagedPictureCache(
          bookKey: 'epub#sem', maxEntries: 4, maxBytes: 1 << 20);
      ManagedPageRecord<ui.Picture> rec2(int page) => c2.recordPage(
          page: page,
          paper: kPaper,
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF008800)));
      final ManagedPageRecord<ui.Picture> q0 = rec2(0);
      final ManagedPageRecord<ui.Picture> q1 = rec2(1);
      final ManagedDisplayLease<ui.Picture> leaseQ1 =
          c2.acquireDisplayLease(page: 1, paper: kPaper)!;
      final ui.Picture picQ0 = q0.payload;
      final ui.Picture picQ1 = q1.payload;
      final int gen0 = c2.generation;
      c2.clear();
      expect(c2.generation, gen0 + 1);
      expect(c2.cachedCount, 0);
      expect(c2.cachedBytes, 0);
      expect(q0.isRetired, isTrue);
      expect(picQ0.debugDisposed, isTrue, reason: 'unleased cached page retires on clear');
      expect(q1.isRetired, isFalse, reason: 'displayed page not freed early by clear');
      expect(picQ1.debugDisposed, isFalse);
      expect(identical(leaseQ1.payload, picQ1), isTrue);
      expect(c2.acquireDisplayLease(page: 1, paper: kPaper), isNull);

      final ManagedPageRecord<ui.Picture> q2 = rec2(2);
      final ui.Picture picQ2 = q2.payload;
      expect(q2.generation, gen0 + 1);
      c2.invalidate();
      expect(c2.generation, gen0 + 2);
      expect(c2.cachedCount, 0);
      expect(q2.isRetired, isTrue);
      expect(picQ2.debugDisposed, isTrue);
      expect(() => q2.payload, throwsStateError);
      expect(q1.isRetired, isFalse);
      expect(picQ1.debugDisposed, isFalse);
      expect(identical(leaseQ1.payload, picQ1), isTrue);

      final ManagedPageRecord<ui.Picture> q3 = rec2(3);
      final ManagedDisplayLease<ui.Picture> leaseQ3 =
          c2.acquireDisplayLease(page: 3, paper: kPaper)!;
      final ui.Picture picQ3 = q3.payload;
      expect(q3.generation, gen0 + 2);
      c2.close();
      c2.close();
      expect(c2.isClosed, isTrue);
      expect(c2.cachedCount, 0);
      expect(c2.cachedBytes, 0);
      expect(q3.isRetired, isFalse, reason: 'leaseQ3 still displayed at close');
      expect(picQ3.debugDisposed, isFalse);
      expect(q1.isRetired, isFalse);
      expect(() => c2.recordPage(
            page: 4,
            paper: kPaper,
            paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
                _drawSimple(c, const ui.Color(0xFFFFFFFF)),
          ), throwsStateError);
      expect(c2.acquireDisplayLease(page: 3, paper: kPaper), isNull);
      expect(c2.peekRecord(page: 3, paper: kPaper), isNull);
      expect(c2.evict(page: 3, paper: kPaper), isFalse);
      expect(c2.trimToBudget(), 0);
      leaseQ1.release();
      expect(q1.isRetired, isTrue);
      expect(picQ1.debugDisposed, isTrue);
      leaseQ3.release();
      leaseQ3.release();
      expect(q3.isRetired, isTrue);
      expect(picQ3.debugDisposed, isTrue);
      expect(c2.liveRecordCount, 0);
      expect(c2.displayLeaseCount, 0);
      expect(c2.retiredPictures, 4);
      expect(c2.retiredCount, 4);
    });

    test('stress: random hit/miss/replace/evict/trim/clear/invalidate/release keeps Pictures disposed once and no leaks', () {
      for (final int seed in <int>[3, 11, 29, 101]) {
        final math.Random rnd = math.Random(seed);
        final List<int> planned = <int>[120, 180, 260, 400];
        int next = 0;
        final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#stress$seed',
          maxEntries: 3,
          maxBytes: 600,
          bytesOf: (ui.Picture p) => planned[next++ % planned.length],
        );
        final List<({int page, String tag})> slots =
            <({int page, String tag})>[
          for (int page = 0; page < 4; page++)
            for (final String tag in <String>['', '256', '512@p'])
              (page: page, tag: tag),
        ];
        final List<ManagedDisplayLease<ui.Picture>> leases =
            <ManagedDisplayLease<ui.Picture>>[];
        final List<ManagedPageRecord<ui.Picture>> allRecords =
            <ManagedPageRecord<ui.Picture>>[];
        final Map<ManagedPageRecord<ui.Picture>, ui.Picture> picOf =
            Map<ManagedPageRecord<ui.Picture>, ui.Picture>.identity();
        final Map<String, int> ticketCreated = <String, int>{};
        final Map<String, int> ticketReleased = <String, int>{};
        int ticketSeq = 0;
        const int steps = 260;
        for (int step = 0; step < steps; step++) {
          final int op = rnd.nextInt(100);
          if (op < 30) {
            // Cache hit attempt -> independent display lease.
            final ({int page, String tag}) slot = slots[rnd.nextInt(slots.length)];
            final ManagedDisplayLease<ui.Picture>? l = cache.acquireDisplayLease(
                page: slot.page, paper: kPaper, contentTag: slot.tag);
            if (l != null) {
              leases.add(l);
              expect(l.payload.debugDisposed, isFalse);
              expect(l.record.isRetired, isFalse);
            }
          } else if (op < 58) {
            // Miss or forced re-record/replace with real PictureRecorder.
            final ({int page, String tag}) slot = slots[rnd.nextInt(slots.length)];
            final ManagedPageRecord<ui.Picture> rec = cache.recordPage(
              page: slot.page,
              paper: rnd.nextInt(10) == 0 ? kPaper2 : kPaper,
              contentTag: slot.tag,
              paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) {
                _drawSimple(c, const ui.Color(0xFF0000AA));
                final int n = rnd.nextInt(3);
                for (int i = 0; i < n; i++) {
                  final String label = 's$seed-t${ticketSeq++}';
                  ticketCreated[label] = (ticketCreated[label] ?? 0) + 1;
                  s.recordCallback(label, () {
                    ticketReleased[label] = (ticketReleased[label] ?? 0) + 1;
                    expect(ticketReleased[label], 1);
                  });
                }
              },
            );
            allRecords.add(rec);
            picOf[rec] = rec.payload;
            expect(rec.isRetired, isFalse);
            expect(rec.isCacheOwned, isTrue);
            // Enforcement on insert may be over budget only when a leased
            // cached record (or the just-published protected record) blocks it.
            final bool overOnInsert = cache.cachedCount > cache.maxEntries ||
                (cache.cachedBytes > cache.maxBytes && cache.cachedCount > 1);
            if (overOnInsert) {
              final bool blockedByLeased = cache.ledger.liveRecords
                  .any((r) => r.isCacheOwned && r.displayLeaseCount > 0);
              expect(blockedByLeased, isTrue,
                  reason: 'seed $seed step $step insert over budget without leased blocker');
            }
          } else if (op < 73) {
            if (leases.isNotEmpty) {
              final int i = rnd.nextInt(leases.length);
              final ManagedDisplayLease<ui.Picture> l = leases.removeAt(i);
              final ManagedPageRecord<ui.Picture> rec = l.record;
              final ui.Picture pic = picOf[rec]!;
              l.release();
              expect(l.isReleased, isTrue);
              expect(() => l.payload, throwsStateError);
              if (rnd.nextBool()) l.release(); // idempotent
              expect(pic.debugDisposed, rec.isRetired);
            }
          } else if (op < 84) {
            final ({int page, String tag}) slot = slots[rnd.nextInt(slots.length)];
            cache.evict(
                page: slot.page,
                paper: kPaper,
                contentTag: slot.tag,
                includeLeased: rnd.nextInt(100) < 20);
          } else if (op < 90) {
            cache.trimToBudget();
          } else if (op < 95) {
            cache.clear();
          } else {
            cache.invalidate();
          }

          // ---- invariants after every step ----
          for (final ManagedDisplayLease<ui.Picture> l in leases) {
            expect(l.isReleased, isFalse);
            expect(l.record.isRetired, isFalse,
                reason: 'seed $seed step $step: lease refers to retired record');
            final ui.Picture pic = l.payload;
            expect(pic.debugDisposed, isFalse);
            expect(identical(pic, picOf[l.record]), isTrue);
          }
          for (final ManagedPageRecord<ui.Picture> rec in cache.ledger.liveRecords) {
            expect(rec.isRetired, isFalse);
            expect(rec.displayLeaseCount, greaterThanOrEqualTo(0));
            expect(rec.displayLeaseCount > 0 || rec.isCacheOwned, isTrue);
            expect(rec.payload.debugDisposed, isFalse);
            if (rec.isCacheOwned) {
              expect(identical(cache.ledger.cachedRecord(rec.cacheKey), rec), isTrue);
            }
          }
          // Cache bytes/count budgets only soft when an alternative leased record blocks eviction.
          final bool overEntries = cache.cachedCount > cache.maxEntries;
          final bool overBytes =
              cache.cachedBytes > cache.maxBytes && cache.cachedCount > 1;
          if (overEntries || overBytes) {
            final bool hasCachedLeased = cache.ledger.liveRecords
                .any((r) => r.isCacheOwned && r.displayLeaseCount > 0);
            if (!hasCachedLeased) {
              // Only possible right after a lease released its blocking
              // record; a budget pass must then restore the limits.
              expect(cache.trimToBudget(), greaterThan(0),
                  reason: 'seed $seed step $step over budget without leased must trim');
              expect(cache.cachedCount <= cache.maxEntries, isTrue);
              expect(cache.cachedBytes <= cache.maxBytes || cache.cachedCount <= 1,
                  isTrue);
            }
          }
          expect(cache.retiredPictures, cache.retiredCount);
          expect(cache.cachedCount, cache.ledger.cachedCount);
          expect(cache.cachedBytes, greaterThanOrEqualTo(0));
          for (final MapEntry<String, int> e in ticketReleased.entries) {
            expect(e.value, 1, reason: 'ticket ${e.key} must release exactly once');
          }
          for (final ManagedPageRecord<ui.Picture> rec in allRecords) {
            if (rec.isRetired) {
              expect(picOf[rec]!.debugDisposed, isTrue);
            } else {
              expect(picOf[rec]!.debugDisposed, isFalse);
            }
          }
        }
        // Drain all leases and cache roots.
        for (final ManagedDisplayLease<ui.Picture> l in leases) {
          l.release();
          l.release();
        }
        leases.clear();
        cache.trimToBudget();
        // After all leases are gone, budget must be satisfiable by eviction.
        expect(cache.cachedCount, lessThanOrEqualTo(cache.maxEntries));
        expect(cache.cachedBytes <= cache.maxBytes || cache.cachedCount <= 1, isTrue);
        cache.close();
        expect(cache.cachedCount, 0);
        expect(cache.cachedBytes, 0);
        expect(cache.liveRecordCount, 0);
        expect(cache.displayLeaseCount, 0);
        expect(cache.retiredCount, allRecords.length,
            reason: 'seed $seed: every published record retires exactly once');
        expect(cache.retiredPictures, allRecords.length);
        expect(ticketReleased.keys.toSet(), ticketCreated.keys.toSet());
        for (final String label in ticketCreated.keys) {
          expect(ticketReleased[label], 1, reason: 'seed $seed ticket $label');
        }
        for (final ManagedPageRecord<ui.Picture> rec in allRecords) {
          expect(rec.isRetired, isTrue);
          expect(picOf[rec]!.debugDisposed, isTrue);
        }
      }
    });
  });

  group('real adapter: EpubManagedImageStore<ui.Image> + ManagedPagedPictureCache real ui.Picture', () {
    late Uint8List png;
    setUpAll(() async {
      png = await _makePng(320, 180);
    });

    EpubManagedImageStore newStore() => EpubManagedImageStore(
          read: (String path) => path == 'OEBPS/a.png' ? png : null,
        );

    test('two display leases share one Picture; release A/budget/evict keep alive; last release+evict retire Picture and Image once', () async {
      final EpubManagedImageStore store = newStore();
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#42', maxEntries: 1, maxBytes: 1 << 20);
      final ManagedImageBorrow<ui.Image> borrow =
          (await store.acquire(epoch: 42, path: 'OEBPS/a.png', bucket: 256))!;
      final ui.Image hd = borrow.resource;
      expect(hd.width, 256);
      expect(hd.height, 144);

      final ManagedPageRecord<ui.Picture> rec = cache.recordPage(
        page: 5,
        paper: kPaper,
        contentTag: '256',
        paint: (ui.Canvas canvas, ManagedPageRecordingSession<ui.Picture> session) {
          // Register the Picture ticket in the same step it is drawn.
          final ManagedPictureRef<ui.Image> ref = borrow.retainForPicture();
          session.recordPictureRef(ref, debugLabel: 'a.png@256');
          final ui.Image img = borrow.resource;
          canvas.drawImageRect(
            img,
            const ui.Rect.fromLTWH(0, 0, 256, 144),
            const ui.Rect.fromLTWH(0, 0, 256, 144),
            ui.Paint(),
          );
        },
      );
      borrow.release();
      final ui.Picture picture = rec.payload;
      expect(rec.recordingTicketCount, 1);
      expect(picture.debugDisposed, isFalse);
      expect(hd.debugDisposed, isFalse);
      expect(store.borrowCount, 0);
      expect(store.pictureRefCount, 1);
      expect(store.readyEntries, 1);
      expect(cache.cachedCount, 1);
      expect(cache.publishedPictures, 1);

      // Two panes acquire display leases for the same key -> same record/Picture.
      final ManagedDisplayLease<ui.Picture> paneA =
          cache.acquireDisplayLease(page: 5, paper: kPaper, contentTag: '256')!;
      final ManagedDisplayLease<ui.Picture> paneB =
          cache.acquireDisplayLease(page: 5, paper: kPaper, contentTag: '256')!;
      expect(identical(paneA.record, rec), isTrue);
      expect(identical(paneB.record, rec), isTrue);
      expect(identical(paneA.payload, picture), isTrue);
      expect(identical(paneB.payload, picture), isTrue);
      expect(rec.displayLeaseCount, 2);
      paneA.release();
      expect(rec.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(hd.debugDisposed, isFalse);
      expect(identical(paneB.payload, picture), isTrue);
      expect(store.pictureRefCount, 1);
      expect(store.readyEntries, 1);

      // maxEntries=1: recording a text page cannot evict leased page5.
      final ManagedPageRecord<ui.Picture> textPage = cache.recordPage(
          page: 6,
          paper: kPaper,
          paint: (ui.Canvas c, ManagedPageRecordingSession<ui.Picture> s) =>
              _drawSimple(c, const ui.Color(0xFF00AA00)));
      expect(cache.cachedCount, 2, reason: 'leased page5 protected; budget soft');
      expect(rec.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(hd.debugDisposed, isFalse);
      expect(store.pictureRefCount, 1);
      expect(textPage.isRetired, isFalse);
      // trimToBudget skips leased page5 and evicts the only unleased textPage.
      expect(cache.trimToBudget(), 1);
      expect(textPage.isRetired, isTrue);
      expect(() => textPage.payload, throwsStateError);
      expect(cache.cachedCount, 1, reason: 'only leased page5 remains cached');
      expect(rec.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(hd.debugDisposed, isFalse);
      expect(identical(paneB.payload, picture), isTrue);

      // Default evict refuses leased; forced root detach keeps displayed page alive.
      expect(cache.evict(page: 5, paper: kPaper, contentTag: '256'), isFalse);
      expect(cache.evict(page: 5, paper: kPaper, contentTag: '256', includeLeased: true),
          isTrue);
      expect(cache.cachedCount, 0);
      expect(rec.isCacheOwned, isFalse);
      expect(rec.isRetired, isFalse);
      expect(picture.debugDisposed, isFalse);
      expect(hd.debugDisposed, isFalse);
      expect(store.pictureRefCount, 1);
      expect(identical(paneB.payload, picture), isTrue);

      // Last display lease exits -> ticket releases real PictureRef (ui.Image
      // disposed), onRetired disposes real ui.Picture, both exactly once.
      paneB.release();
      paneB.release();
      expect(rec.isRetired, isTrue);
      expect(picture.debugDisposed, isTrue);
      expect(hd.debugDisposed, isTrue);
      expect(store.pictureRefCount, 0);
      expect(store.liveEntries, 0);
      expect(store.readyEntries, 0);
      expect(store.readyBytes, 0);
      expect(store.stats.resourcesDisposed, 1);
      // textPage was retired earlier by trimToBudget; page5 retires now => 2 total.
      expect(cache.retiredPictures, 2);
      expect(cache.retiredCount, 2);
      expect(cache.retiredTicketCount, 1);
      expect(cache.liveRecordCount, 0);
      expect(cache.displayLeaseCount, 0);
      cache.close();
      store.dispose();
    });

    test('cross-tag real pages coexist independently; each tag/Image disposes only with its own leases+roots', () async {
      final EpubManagedImageStore store = newStore();
      final ManagedPagedPictureCache cache = ManagedPagedPictureCache(
          bookKey: 'epub#43', maxEntries: 4, maxBytes: 1 << 20);
      // Tag 256: native 320x180 -> 256x144.
      final ManagedImageBorrow<ui.Image> b256 =
          (await store.acquire(epoch: 43, path: 'OEBPS/a.png', bucket: 256))!;
      final ui.Image img256 = b256.resource;
      final ManagedPageRecord<ui.Picture> r256 = cache.recordPage(
          page: 9,
          paper: kPaper,
          contentTag: '256',
          paint: (ui.Canvas canvas, ManagedPageRecordingSession<ui.Picture> s) {
            s.recordPictureRef(b256.retainForPicture(), debugLabel: 'a@256');
            canvas.drawImageRect(img256, const ui.Rect.fromLTWH(0, 0, 256, 144),
                const ui.Rect.fromLTWH(0, 0, 256, 144), ui.Paint());
          });
      b256.release();
      // Tag 512: bucket > native 320 -> no upscale, decodes native 320x180.
      final ManagedImageBorrow<ui.Image> b512 =
          (await store.acquire(epoch: 43, path: 'OEBPS/a.png', bucket: 512))!;
      final ui.Image img512 = b512.resource;
      expect(img512.width, 320);
      expect(img512.height, 180);
      final ManagedPageRecord<ui.Picture> r512 = cache.recordPage(
          page: 9,
          paper: kPaper,
          contentTag: '512@p',
          paint: (ui.Canvas canvas, ManagedPageRecordingSession<ui.Picture> s) {
            s.recordPictureRef(b512.retainForPicture(), debugLabel: 'a@512');
            canvas.drawImageRect(img512, const ui.Rect.fromLTWH(0, 0, 320, 180),
                const ui.Rect.fromLTWH(0, 0, 320, 180), ui.Paint());
          });
      b512.release();
      expect(cache.cachedCount, 2);
      expect(identical(r256, r512), isFalse);
      expect(r512.serial, greaterThan(r256.serial));
      expect(r512.generation, r256.generation);
      expect(identical(r256.payload, r512.payload), isFalse);
      expect(store.pictureRefCount, 2);
      expect(store.readyEntries, 2);

      final ManagedDisplayLease<ui.Picture> l256 =
          cache.acquireDisplayLease(page: 9, paper: kPaper, contentTag: '256')!;
      final ManagedDisplayLease<ui.Picture> l512 =
          cache.acquireDisplayLease(page: 9, paper: kPaper, contentTag: '512@p')!;
      expect(identical(l256.record, r256), isTrue);
      expect(identical(l512.record, r512), isTrue);
      expect(identical(l256.payload, r256.payload), isTrue);
      expect(identical(l512.payload, r512.payload), isTrue);
      l256.release();
      l512.release();
      expect(cache.evict(page: 9, paper: kPaper, contentTag: '256'), isTrue);
      expect(cache.evict(page: 9, paper: kPaper, contentTag: '512@p'), isTrue);
      expect(r256.isRetired, isTrue);
      expect(r512.isRetired, isTrue);
      expect(() => r256.payload, throwsStateError);
      expect(() => r512.payload, throwsStateError);
      expect(cache.retiredPictures, 2);
      expect(cache.cachedCount, 0);
      expect(cache.liveRecordCount, 0);
      expect(store.pictureRefCount, 0);
      expect(store.liveEntries, 0);
      expect(store.readyEntries, 0);
      expect(store.stats.resourcesDisposed, 2);
      cache.close();
      store.dispose();
    });
  });
}
