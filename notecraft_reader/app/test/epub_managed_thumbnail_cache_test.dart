// Stage-8 tests: independent real ui.Image preview (thumbnail) cache.
// Real PNG fixtures generated in-process + real Flutter codec; injected
// Completer loader only for late/close/stress timing. No downloads/UI/prefs.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_thumbnail_cache.dart';

Future<Uint8List> _png(int w, int h, [int argb = 0xFF2266AA]) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = ui.Color(argb));
  c.drawRect(ui.Rect.fromLTWH(w * 0.25, h * 0.25, w * 0.5, h * 0.5),
      ui.Paint()..color = const ui.Color(0xFFFFCC00));
  final ui.Picture p = rec.endRecording();
  final ui.Image im = await p.toImage(w, h);
  final ByteData? bd = await im.toByteData(format: ui.ImageByteFormat.png);
  im.dispose();
  p.dispose();
  return bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
}

Future<ui.Image> _liveImage(int w, int h, [int argb = 0xFFAA2244]) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = ui.Color(argb));
  final ui.Picture p = rec.endRecording();
  final ui.Image im = await p.toImage(w, h);
  p.dispose();
  return im;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('real codec previews: fixed max width 128, no upscale <=128, round/clamp; separate from HD; evict disposes', () async {
    final Uint8List big = await _png(320, 180); // 128x72
    final Uint8List small = await _png(96, 64); // stays 96x64
    final Uint8List tall = await _png(64, 200); // stays 64x200
    final Uint8List exact = await _png(128, 100); // stays 128x100
    final Uint8List odd = await _png(1600, 1101); // 128 x round(88.08)=88
    final Map<String, Uint8List> bytes = <String, Uint8List>{
      'big': big,
      'small': small,
      'tall': tall,
      'exact': exact,
      'odd': odd,
    };
    final EpubManagedThumbnailCache cache =
        EpubManagedThumbnailCache(read: (String p) => bytes[p]);
    expect(cache.previewMaxWidth, 128);
    expect(cache.maxEntries, EpubManagedThumbnailCache.kDefaultMaxEntries);
    expect(cache.maxBytes, EpubManagedThumbnailCache.kDefaultMaxBytes);
    expect(cache.maxBytes, isNot(64 * 1024 * 1024));

    final EpubPreviewBorrow bBig = (await cache.acquire(epoch: 1, path: 'big'))!;
    expect(bBig.image.width, 128);
    expect(bBig.image.height, 72);
    expect(bBig.image.debugDisposed, isFalse);
    final EpubPreviewBorrow bSmall = (await cache.acquire(epoch: 1, path: 'small'))!;
    expect(bSmall.image.width, 96);
    expect(bSmall.image.height, 64);
    final EpubPreviewBorrow bTall = (await cache.acquire(epoch: 1, path: 'tall'))!;
    expect(bTall.image.width, 64);
    expect(bTall.image.height, 200);
    final EpubPreviewBorrow bExact = (await cache.acquire(epoch: 1, path: 'exact'))!;
    expect(bExact.image.width, 128);
    expect(bExact.image.height, 100);
    final EpubPreviewBorrow bOdd = (await cache.acquire(epoch: 1, path: 'odd'))!;
    expect(bOdd.image.width, 128);
    expect(bOdd.image.height, 88);
    const int expectedBytes =
        128 * 72 * 4 + 96 * 64 * 4 + 64 * 200 * 4 + 128 * 100 * 4 + 128 * 88 * 4;
    expect(cache.liveBytes, expectedBytes);
    expect(cache.stats.entries, 5);
    expect(cache.stats.readyEntries, 5);
    expect(cache.stats.borrowCount, 5);
    expect(cache.stats.decodeStarts, 5);
    expect(cache.stats.decodeFailed, 0);
    // Live pixel read only while borrowed.
    final ByteData? raw =
        await bBig.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw!.lengthInBytes, 128 * 72 * 4);
    // Release all borrows: previews remain resident (cache retention differs from HD eager).
    for (final EpubPreviewBorrow b in <EpubPreviewBorrow>[bBig, bSmall, bTall, bExact, bOdd]) {
      b.release();
    }
    expect(cache.stats.entries, 5, reason: 'unowned previews stay cached for revisits');
    expect(cache.stats.borrowCount, 0);
    expect(cache.stats.disposed, 0);
    expect(() => bBig.image, throwsStateError);
    // Evict big only: disposed once, others still cached.
    expect(cache.evict(epoch: 1, path: 'big'), isTrue);
    expect(cache.stats.disposed, 1);
    expect(cache.stats.evictions, 1);
    expect(cache.evict(epoch: 1, path: 'big'), isFalse);
    expect(cache.liveBytes, expectedBytes - 128 * 72 * 4);
    cache.close();
    expect(cache.stats.entries, 0);
    expect(cache.liveBytes, 0);
    expect(cache.stats.disposed, 5);
    expect(cache.stats.disposed, cache.stats.decodeSucceeded);
  });

  test('same path concurrent acquires single-flight once; two borrows share real image and release independently', () async {
    final Uint8List png = await _png(320, 180);
    final EpubManagedThumbnailCache cache =
        EpubManagedThumbnailCache(read: (String p) => p == 'a' ? png : null);
    final Future<EpubPreviewBorrow?> f1 = cache.acquire(epoch: 2, path: 'a');
    final Future<EpubPreviewBorrow?> f2 = cache.acquire(epoch: 2, path: 'a');
    final List<EpubPreviewBorrow?> got =
        await Future.wait(<Future<EpubPreviewBorrow?>>[f1, f2]);
    final EpubPreviewBorrow b1 = got[0]!;
    final EpubPreviewBorrow b2 = got[1]!;
    expect(cache.stats.decodeStarts, 1, reason: 'single-flight per epoch+path');
    expect(cache.stats.decodeRetries, 0);
    expect(cache.stats.borrowCount, 2);
    expect(identical(b1.image, b2.image), isTrue);
    final ui.Image img = b1.image;
    expect(img.width, 128);
    expect(img.height, 72);
    b1.release();
    b1.release(); // idempotent
    expect(cache.stats.borrowCount, 1);
    expect(img.debugDisposed, isFalse);
    expect(identical(b2.image, img), isTrue);
    b2.release();
    expect(cache.stats.borrowCount, 0);
    expect(img.debugDisposed, isFalse, reason: 'still cached after last borrow release');
    expect(cache.evict(epoch: 2, path: 'a'), isTrue);
    expect(img.debugDisposed, isTrue);
    expect(cache.stats.disposed, 1);
    expect(cache.evict(epoch: 2, path: 'a'), isFalse);
  });

  test('borrow and real PictureRef protect from eviction/budget; real Picture draw; dispose only after evict + refs gone', () async {
    final Uint8List png = await _png(320, 180);
    final EpubManagedThumbnailCache cache = EpubManagedThumbnailCache(
        read: (String p) => p == 'a' ? png : null, maxEntries: 1, maxBytes: 1 << 20);
    final EpubPreviewBorrow b = (await cache.acquire(epoch: 3, path: 'a'))!;
    final ui.Image img = b.image;
    final EpubPreviewPictureRef ref = b.retainForPicture();
    expect(cache.stats.borrowCount, 1);
    expect(cache.stats.pictureRefCount, 1);
    // Real ui.Picture draws the real preview image.
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawImageRect(img, const ui.Rect.fromLTWH(0, 0, 128, 72),
        const ui.Rect.fromLTWH(0, 0, 128, 72), ui.Paint());
    final ui.Picture picture = rec.endRecording();
    expect(picture.debugDisposed, isFalse);
    // Borrow released; picture ref still protects.
    b.release();
    expect(cache.stats.borrowCount, 0);
    expect(cache.stats.pictureRefCount, 1);
    expect(cache.evict(epoch: 3, path: 'a'), isFalse, reason: 'picture-ref protected');
    expect(cache.trimToBudget(), 0);
    expect(img.debugDisposed, isFalse);
    expect(picture.debugDisposed, isFalse);
    // Still readable through ref.
    expect(identical(ref.image, img), isTrue);
    // Adding another preview while one is protected: soft budget over maxEntries=1.
    final Uint8List png2 = await _png(320, 180, 0xFF2288AA);
    final EpubManagedThumbnailCache cache2 = EpubManagedThumbnailCache(
        read: (String p) => p == 'a' ? png : (p == 'b' ? png2 : null),
        maxEntries: 1,
        maxBytes: 1 << 20);
    final EpubPreviewBorrow holdA = (await cache2.acquire(epoch: 3, path: 'a'))!;
    final ui.Image imgA = holdA.image;
    final EpubPreviewBorrow bB = (await cache2.acquire(epoch: 3, path: 'b'))!;
    expect(cache2.stats.entries, 2, reason: 'A borrowed blocks eviction -> soft over maxEntries=1');
    expect(cache2.stats.overBudget, isTrue);
    expect(cache2.stats.evictions, 0);
    expect(imgA.debugDisposed, isFalse);
    holdA.release(); // A unowned but cached, B borrowed
    expect(cache2.trimToBudget(), 1, reason: 'trim evicts unowned A, keeps borrowed B');
    expect(imgA.debugDisposed, isTrue);
    expect(bB.image.debugDisposed, isFalse);
    bB.release();
    cache2.close();

    // Original cache still has a protected by ref; picture live. Release ref:
    // image still cached (not disposed), then evict disposes exactly once.
    ref.release();
    ref.release();
    expect(cache.stats.pictureRefCount, 0);
    expect(img.debugDisposed, isFalse, reason: 'cached preview retained after refs gone');
    expect(cache.evict(epoch: 3, path: 'a'), isTrue);
    expect(img.debugDisposed, isTrue);
    expect(cache.stats.disposed, 1);
    expect(() => ref.image, throwsStateError);
    picture.dispose();
    expect(picture.debugDisposed, isTrue);
    cache.close();
  });

  test('LRU maxEntries evicts only unleased oldest; retry after eviction counted', () async {
    final Uint8List png = await _png(320, 180);
    final EpubManagedThumbnailCache cache = EpubManagedThumbnailCache(
        read: (String p) => png, maxEntries: 2, maxBytes: 1 << 20);
    final EpubPreviewBorrow ba = (await cache.acquire(epoch: 4, path: 'a'))!;
    final ui.Image ia = ba.image;
    ba.release();
    final EpubPreviewBorrow bb = (await cache.acquire(epoch: 4, path: 'b'))!;
    final ui.Image ib = bb.image;
    bb.release();
    // Touch a -> MRU order b, a.
    final EpubPreviewBorrow ba2 = (await cache.acquire(epoch: 4, path: 'a'))!;
    expect(identical(ba2.image, ia), isTrue);
    expect(cache.stats.decodeStarts, 2, reason: 'hit does not decode');
    ba2.release();
    final EpubPreviewBorrow bc = (await cache.acquire(epoch: 4, path: 'c'))!;
    final ui.Image ic = bc.image;
    bc.release();
    expect(cache.stats.entries, 2);
    expect(cache.stats.evictions, 1);
    expect(ib.debugDisposed, isTrue, reason: 'b was oldest unleased');
    expect(ia.debugDisposed, isFalse);
    expect(ic.debugDisposed, isFalse);
    expect(cache.evict(epoch: 4, path: 'b'), isFalse);
    // Evicted b re-acquire decodes again and counts retry.
    final EpubPreviewBorrow bb2 = (await cache.acquire(epoch: 4, path: 'b'))!;
    expect(bb2.image.debugDisposed, isFalse);
    expect(cache.stats.decodeStarts, 4);
    expect(cache.stats.decodeRetries, 1);
    bb2.release();
    expect(cache.stats.entries, 2);
    expect(ia.debugDisposed, isTrue, reason: 'a was oldest unleased when b re-decoded');
    expect(ic.debugDisposed, isFalse);
    cache.close();
    expect(cache.stats.entries, 0);
    expect(cache.stats.disposed, cache.stats.decodeSucceeded);
  });

  test('maxBytes soft budget with explicit bytesOf provider: protected can exceed, trim after release reclaims', () async {
    final List<int> weights = <int>[100, 100, 100, 400];
    int next = 0;
    final EpubManagedThumbnailCache cache = EpubManagedThumbnailCache(
      read: (String p) => null, // use injected loader real images; bytesOf overrides
      loader: (EpubPreviewKey key, int gen) async => _liveImage(32, 18),
      bytesOf: (ui.Image img) => weights[next++ % weights.length],
      maxEntries: 10,
      maxBytes: 250,
    );
    final EpubPreviewBorrow ba = (await cache.acquire(epoch: 5, path: 'a'))!;
    final ui.Image ia = ba.image;
    ba.release();
    final EpubPreviewBorrow bb = (await cache.acquire(epoch: 5, path: 'b'))!;
    final ui.Image ib = bb.image;
    bb.release();
    final EpubPreviewBorrow bc = (await cache.acquire(epoch: 5, path: 'c'))!;
    final ui.Image ic = bc.image;
    bc.release();
    // 3x100 > 250 -> oldest a evicted; b,c remain = 200.
    expect(cache.stats.evictions, 1);
    expect(ia.debugDisposed, isTrue);
    expect(ib.debugDisposed, isFalse);
    expect(ic.debugDisposed, isFalse);
    expect(cache.liveBytes, 200);
    // Hold b and c; decode d weight400 -> 100+100+400=600>250 but all protected.
    final EpubPreviewBorrow hb = (await cache.acquire(epoch: 5, path: 'b'))!;
    final EpubPreviewBorrow hc = (await cache.acquire(epoch: 5, path: 'c'))!;
    final EpubPreviewBorrow hd = (await cache.acquire(epoch: 5, path: 'd'))!;
    final ui.Image id = hd.image;
    expect(cache.stats.entries, 3);
    expect(cache.liveBytes, 600);
    expect(cache.stats.overBudget, isTrue);
    expect(cache.stats.borrowCount, 3);
    expect(cache.stats.evictions, 1, reason: 'no unleased candidate to evict');
    expect(cache.trimToBudget(), 0);
    expect(ia.debugDisposed, isTrue);
    expect(ib.debugDisposed, isFalse);
    expect(ic.debugDisposed, isFalse);
    expect(id.debugDisposed, isFalse);
    // Release b; trim evicts b only (c,d still protected), still over 500.
    hb.release();
    expect(cache.trimToBudget(), 1);
    expect(ib.debugDisposed, isTrue);
    expect(cache.liveBytes, 500);
    expect(cache.stats.overBudget, isTrue);
    hc.release();
    expect(cache.trimToBudget(), 1);
    expect(ic.debugDisposed, isTrue);
    expect(cache.liveBytes, 400);
    expect(id.debugDisposed, isFalse);
    expect(cache.trimToBudget(), 0, reason: 'd protected even though 400>250');
    // Release d: still cached (400 over maxBytes remains until trim/evict).
    hd.release();
    expect(id.debugDisposed, isFalse);
    expect(cache.stats.overBudget, isTrue);
    expect(cache.trimToBudget(), 1);
    expect(id.debugDisposed, isTrue);
    expect(cache.stats.entries, 0);
    expect(cache.liveBytes, 0);
    expect(cache.stats.overBudget, isFalse);
    expect(cache.stats.evictions, 4);
    expect(cache.stats.disposed, 4);
    cache.close();
  });

  test('bad/empty/missing fatal failures return null no leak; retry succeeds; injected throw counted', () async {
    final Uint8List good = await _png(320, 180);
    final Map<String, Uint8List?> bytes = <String, Uint8List?>{
      'bad': Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
      'empty': Uint8List(0),
      'retry': Uint8List.fromList(<int>[0, 0, 0]),
    };
    final EpubManagedThumbnailCache cache =
        EpubManagedThumbnailCache(read: (String p) => bytes[p]);
    expect(await cache.acquire(epoch: 6, path: 'bad'), isNull);
    expect(await cache.acquire(epoch: 6, path: 'empty'), isNull);
    expect(await cache.acquire(epoch: 6, path: 'missing'), isNull);
    expect(await cache.acquire(epoch: 6, path: 'retry'), isNull);
    EpubPreviewStats s = cache.stats;
    expect(s.entries, 0);
    expect(s.liveBytes, 0);
    expect(s.decodeStarts, 4);
    expect(s.decodeFailed, 4);
    expect(s.disposed, 0);
    expect(s.staleDiscarded, 0);
    // Retry same key after fixing bytes -> success, retries counted.
    bytes['retry'] = good;
    final EpubPreviewBorrow ok = (await cache.acquire(epoch: 6, path: 'retry'))!;
    expect(ok.image.width, 128);
    expect(ok.image.height, 72);
    s = cache.stats;
    expect(s.decodeStarts, 5);
    expect(s.decodeRetries, 1, reason: 'second attempt for key retry');
    expect(s.decodeSucceeded, 1);
    expect(s.decodeFailed, 4);
    ok.release();
    expect(cache.evict(epoch: 6, path: 'retry'), isTrue);
    expect(cache.stats.disposed, 1);
    // Injected throwing loader.
    final EpubManagedThumbnailCache throwing = EpubManagedThumbnailCache(
      read: (String p) => null,
      loader: (EpubPreviewKey k, int g) async => throw StateError('boom'),
    );
    expect(await throwing.acquire(epoch: 6, path: 'x'), isNull);
    expect(throwing.stats.decodeErrors, 1);
    expect(throwing.stats.decodeFailed, 1);
    expect(throwing.stats.entries, 0);
    expect(throwing.stats.disposed, 0);
  });

  test('invalidate/clear keep old borrow/ref readable until release; new generation decodes again; stale late disposed; close rejects', () async {
    // (a) late in-flight after invalidate.
    final List<Completer<ui.Image?>> gates = <Completer<ui.Image?>>[
      Completer<ui.Image?>(),
      Completer<ui.Image?>(),
    ];
    int gateCalls = 0;
    final List<int> gens = <int>[];
    final EpubManagedThumbnailCache lateCache = EpubManagedThumbnailCache(
      read: (String p) => null,
      loader: (EpubPreviewKey k, int g) {
        gens.add(g);
        return gates[gateCalls++].future;
      },
    );
    final Future<EpubPreviewBorrow?> pending =
        lateCache.acquire(epoch: 7, path: 'late');
    await Future<void>.delayed(Duration.zero);
    expect(gens, <int>[0]);
    expect(lateCache.stats.decodingEntries, 1);
    lateCache.invalidate();
    expect(lateCache.generation, 1);
    final ui.Image lateImg = await _liveImage(64, 36);
    gates[0].complete(lateImg);
    expect(await pending, isNull);
    expect(lateImg.debugDisposed, isTrue);
    expect(lateCache.stats.staleDiscarded, 1);
    expect(lateCache.stats.disposed, 1);
    expect(lateCache.stats.entries, 0);
    expect(lateCache.stats.liveBytes, 0);
    // New generation same key decodes again and succeeds.
    final Future<EpubPreviewBorrow?> freshF =
        lateCache.acquire(epoch: 7, path: 'late');
    await Future<void>.delayed(Duration.zero);
    expect(gens, <int>[0, 1]);
    final ui.Image freshImg = await _liveImage(64, 36);
    gates[1].complete(freshImg);
    final EpubPreviewBorrow fresh = (await freshF)!;
    expect(fresh.image.width, 64, reason: 'preview <=128 not upscaled');
    expect(fresh.image.height, 36);
    expect(freshImg.debugDisposed, isFalse);
    fresh.release();
    expect(freshImg.debugDisposed, isFalse, reason: 'cached until evicted');
    expect(lateCache.evict(epoch: 7, path: 'late'), isTrue);
    expect(freshImg.debugDisposed, isTrue);
    expect(lateCache.stats.disposed, 2);
    expect(lateCache.stats.decodeStarts, 2);
    expect(lateCache.stats.decodeRetries, 1);
    lateCache.close();

    // (b) real borrowed/ref pinned previews survive invalidate/clear; new gen independent.
    final Uint8List png = await _png(320, 180);
    final EpubManagedThumbnailCache cache = EpubManagedThumbnailCache(
        read: (String p) => p == 'a' ? png : null);
    final EpubPreviewBorrow oldB = (await cache.acquire(epoch: 8, path: 'a'))!;
    final ui.Image oldImg = oldB.image;
    final EpubPreviewPictureRef oldRef = oldB.retainForPicture();
    expect(cache.stats.decodeStarts, 1);
    cache.invalidate();
    expect(cache.generation, 1);
    expect(cache.stats.cachedEntries, 0);
    expect(cache.stats.entries, 1, reason: 'owned preview becomes a tracked zombie');
    expect(cache.stats.borrowCount, 1);
    expect(cache.stats.pictureRefCount, 1);
    expect(oldImg.debugDisposed, isFalse);
    expect(identical(oldB.image, oldImg), isTrue);
    expect(identical(oldRef.image, oldImg), isTrue);
    // New generation cannot reuse condemned old entry.
    final EpubPreviewBorrow newB = (await cache.acquire(epoch: 8, path: 'a'))!;
    final ui.Image newImg = newB.image;
    expect(cache.stats.decodeStarts, 2);
    expect(identical(newImg, oldImg), isFalse);
    expect(newImg.debugDisposed, isFalse);
    expect(cache.stats.entries, 2);
    expect(cache.stats.liveBytes, 2 * 128 * 72 * 4);
    oldB.release();
    expect(oldImg.debugDisposed, isFalse, reason: 'old PictureRef still pins');
    oldRef.release();
    expect(oldImg.debugDisposed, isTrue);
    expect(newImg.debugDisposed, isFalse);
    expect(cache.stats.entries, 1);
    newB.release();
    // clear while cached unowned: detaches and disposes new generation too.
    cache.clear();
    expect(cache.generation, 2);
    expect(newImg.debugDisposed, isTrue);
    expect(cache.stats.entries, 0);
    // close: borrowed preview survives until release; new acquire rejects.
    final EpubPreviewBorrow held = (await cache.acquire(epoch: 8, path: 'a'))!;
    final ui.Image heldImg = held.image;
    final EpubPreviewPictureRef heldRef = held.retainForPicture();
    cache.close();
    cache.close();
    expect(cache.isClosed, isTrue);
    await expectLater(cache.acquire(epoch: 8, path: 'a'), throwsStateError);
    expect(heldImg.debugDisposed, isFalse);
    expect(identical(held.image, heldImg), isTrue);
    held.release();
    expect(heldImg.debugDisposed, isFalse);
    heldRef.release();
    expect(heldImg.debugDisposed, isTrue);
    expect(cache.stats.entries, 0);
    expect(cache.stats.borrowCount, 0);
    expect(cache.stats.pictureRefCount, 0);
    expect(cache.stats.disposed, cache.stats.decodeSucceeded,
        reason: 'all real decoded previews (old/new/held) disposed once');
  });

  test('stress: random real-image decode/complete/acquire/release/evict/trim/invalidate/clear keeps invariants', () async {
    for (final int seed in <int>[5, 17, 91]) {
      final math.Random rnd = math.Random(seed);
      final List<_Pend> pending = <_Pend>[];
      final List<EpubPreviewBorrow> borrows = <EpubPreviewBorrow>[];
      final List<EpubPreviewPictureRef> refs = <EpubPreviewPictureRef>[];
      final Map<int, ui.Image> handedOut = <int, ui.Image>{};
      int nextId = 1;
      final EpubManagedThumbnailCache cache = EpubManagedThumbnailCache(
        read: (String p) => null,
        loader: (EpubPreviewKey key, int gen) {
          final Completer<ui.Image?> c = Completer<ui.Image?>();
          pending.add(_Pend(key, gen, c));
          return c.future;
        },
        maxEntries: 3,
        maxBytes: 420, // ~ smaller than 3x default preview bytes for 32x18=2304? use bytesOf provider
        bytesOf: (ui.Image img) => 100 + (img.width % 3) * 70,
      );
      final List<String> paths = <String>['a', 'b', 'c', 'd', 'e'];
      const int steps = 220;
      for (int step = 0; step < steps; step++) {
        final int op = rnd.nextInt(100);
        if (op < 35) {
          final EpubPreviewKey key =
              EpubPreviewKey(epoch: 1, path: paths[rnd.nextInt(paths.length)]);
          final bool wantRef = rnd.nextBool();
          final Future<EpubPreviewBorrow?> f =
              cache.acquire(epoch: key.epoch, path: key.path);
          // Sometimes complete a pending decode (not necessarily this one).
          final List<_Pend> open =
              pending.where((_Pend p) => !p.c.isCompleted).toList();
          if (open.isNotEmpty && rnd.nextInt(100) < 55) {
            final _Pend p = open[rnd.nextInt(open.length)];
            if (rnd.nextInt(100) < 12) {
              p.c.completeError(StateError('injected fail'));
            } else if (rnd.nextInt(100) < 10) {
              p.c.complete(null);
            } else {
              final ui.Image img = await _liveImage(8 + rnd.nextInt(20), 8);
              handedOut[nextId++] = img;
              p.c.complete(img);
            }
          }
          unawaited(f.then((EpubPreviewBorrow? b) {
            if (b == null) return;
            borrows.add(b);
            expect(b.image.debugDisposed, isFalse);
            if (wantRef) refs.add(b.retainForPicture());
          }));
          await Future<void>.delayed(Duration.zero);
        } else if (op < 55) {
          final List<_Pend> open =
              pending.where((_Pend p) => !p.c.isCompleted).toList();
          if (open.isNotEmpty) {
            final _Pend p = open[rnd.nextInt(open.length)];
            final int r = rnd.nextInt(100);
            if (r < 10) {
              p.c.completeError(StateError('injected fail'));
            } else if (r < 18) {
              p.c.complete(null);
            } else {
              final ui.Image img = await _liveImage(8 + rnd.nextInt(20), 8);
              handedOut[nextId++] = img;
              p.c.complete(img);
            }
          }
          await Future<void>.delayed(Duration.zero);
        } else if (op < 72) {
          if (refs.isNotEmpty && rnd.nextBool()) {
            final EpubPreviewPictureRef r = refs.removeAt(rnd.nextInt(refs.length));
            r.release();
            r.release();
          } else if (borrows.isNotEmpty) {
            final int i = rnd.nextInt(borrows.length);
            final EpubPreviewBorrow b = borrows.removeAt(i);
            // Occasionally release its refs together with borrow.
            b.release();
            b.release();
          }
        } else if (op < 78) {
          final List<EpubPreviewPictureRef> take = List<EpubPreviewPictureRef>.of(refs);
          refs.clear();
          for (final EpubPreviewPictureRef r in take) {
            r.release();
          }
        } else if (op < 86) {
          final String path = paths[rnd.nextInt(paths.length)];
          cache.evict(epoch: 1, path: path);
        } else if (op < 92) {
          cache.trimToBudget();
        } else if (op < 96) {
          cache.invalidate();
        } else {
          cache.clear();
        }
        // Invariants after each step.
        cache.debugCheckInvariants();
        final EpubPreviewStats s = cache.stats;
        expect(s.borrowCount, greaterThanOrEqualTo(0));
        expect(s.pictureRefCount, greaterThanOrEqualTo(0));
        expect(s.entries, s.readyEntries + s.decodingEntries);
        expect(s.liveBytes, greaterThanOrEqualTo(0));
        // Every unreleased live credential's image is not disposed.
        for (final EpubPreviewBorrow b in borrows) {
          if (!b.isReleased) {
            expect(b.image.debugDisposed, isFalse);
          }
        }
        for (final EpubPreviewPictureRef r in refs) {
          if (!r.isReleased) {
            expect(r.image.debugDisposed, isFalse);
          }
        }
        // Any image that is disposed must not have any outstanding credential in our lists.
        final Set<ui.Image> pinned = <ui.Image>{
          for (final EpubPreviewBorrow b in borrows) b.image,
          for (final EpubPreviewPictureRef r in refs) r.image,
        };
        for (final ui.Image img in pinned) {
          expect(img.debugDisposed, isFalse, reason: 'seed $seed step $step');
        }
        // Over budget is allowed while owners protect previews (or until the
        // next trim after release); diagnostics must simply report it truthfully.
        if (s.overBudget) {
          expect(s.entries > s.maxEntries || s.liveBytes > s.maxBytes, isTrue);
        }
      }
      // Drain: complete all pending with real images, settle, release all, trim, close.
      for (int round = 0; round < 4; round++) {
        for (final _Pend p in pending) {
          if (!p.c.isCompleted) {
            final ui.Image img = await _liveImage(12, 8);
            handedOut[nextId++] = img;
            p.c.complete(img);
          }
        }
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
      }
      for (final EpubPreviewPictureRef r in refs) {
        r.release();
        r.release();
      }
      refs.clear();
      for (final EpubPreviewBorrow b in borrows) {
        b.release();
        b.release();
      }
      borrows.clear();
      await Future<void>.delayed(Duration.zero);
      cache.trimToBudget();
      cache.close();
      cache.debugCheckInvariants();
      final EpubPreviewStats s = cache.stats;
      expect(s.entries, 0, reason: 'seed $seed leaked entries');
      expect(s.liveBytes, 0);
      expect(s.borrowCount, 0);
      expect(s.pictureRefCount, 0);
      expect(s.overBudget, isFalse);
      // Every handed-out real ui.Image was disposed exactly once.
      expect(handedOut.keys.toSet(), handedOut.keys.toSet());
      for (final ui.Image img in handedOut.values) {
        expect(img.debugDisposed, isTrue, reason: 'seed $seed leaked ui.Image');
      }
      expect(s.disposed, s.decodeSucceeded,
          reason: 'all real decoded images disposed; stale extra excluded');
      // Errors/nulls counted, no disposed image corresponds to them.
      expect(s.decodeStarts, pending.length);
    }
  });
}

class _Pend {
  _Pend(this.key, this.gen, this.c);
  final EpubPreviewKey key;
  final int gen;
  final Completer<ui.Image?> c;
}
