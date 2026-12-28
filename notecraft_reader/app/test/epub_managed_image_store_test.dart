// Stage-2 real ui.Image store adapter tests.
//
// No downloads, no user prefs, no production wiring. Fixtures are generated
// in-process with dart:ui PictureRecorder -> PNG bytes; decoding goes through
// the real Flutter image codec (ImageDescriptor/instantiateCodec/getNextFrame).
// Disposed ui.Image handles are never read: before release we read live pixel
// bytes via borrow.resource.toByteData; after release we only consult the safe
// debug diagnostic `debugDisposed` (valid under asserts in flutter_test) and
// coordinator counters, plus released getters that throw before touching UI.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_managed_image_store.dart';

Future<Uint8List> _makePngBytes(int w, int h, ui.Color color) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = color,
  );
  // A contrasting block so bytes are not all identical.
  canvas.drawRect(
    ui.Rect.fromLTWH(w * 0.25, h * 0.25, w * 0.5, h * 0.5),
    ui.Paint()..color = const ui.Color(0xFFFFCC00),
  );
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  return bd!.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
}

Future<ui.Image> _makeLiveUiImage(int w, int h, ui.Color color) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = color,
  );
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  pic.dispose();
  return img;
}

Future<void> _pump() => Future<void>.delayed(const Duration(milliseconds: 1));

const String kBig = 'OEBPS/big.png';
const String kSmall = 'OEBPS/small.png';
const String kBad = 'OEBPS/bad.png';
const String kEmpty = 'OEBPS/empty.png';
const String kMissing = 'OEBPS/missing.png';
const String kRetry = 'OEBPS/retry.png';

// 1600x1101: 1024 -> 705 (704.64 rounded), 768 -> 528 (528.48 rounded),
// 1536 -> 1057 (1056.96 rounded), 1600/above -> native.
const int kBigW = 1600;
const int kBigH = 1101;
const int kSmallW = 96;
const int kSmallH = 64;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List bigBytes;
  late Uint8List smallBytes;
  late Map<String, Uint8List?> bytesByPath;

  setUpAll(() async {
    bigBytes = await _makePngBytes(kBigW, kBigH, const ui.Color(0xFF2266AA));
    smallBytes = await _makePngBytes(kSmallW, kSmallH, const ui.Color(0xFF22AA66));
  });

  setUp(() {
    bytesByPath = <String, Uint8List?>{
      kBig: bigBytes,
      kSmall: smallBytes,
      kBad: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9]),
      kEmpty: Uint8List(0),
      kRetry: Uint8List.fromList(<int>[0, 0, 0, 0]),
    };
  });

  EpubManagedImageStore newStore() => EpubManagedImageStore(
        read: (String path) => bytesByPath[path],
      );

  test('real codec target sizing matches EpubDecodePool rules (shrink, round, clamp, no upscale)', () async {
    final EpubManagedImageStore store = newStore();
    // 1024 bucket < native 1600: target 1024x705.
    final ManagedImageBorrow<ui.Image> b1024 =
        (await store.acquire(epoch: 1, path: kBig, bucket: 1024))!;
    final ui.Image im1024 = b1024.resource;
    expect(im1024.width, 1024);
    expect(im1024.height, 705);
    expect(im1024.debugDisposed, isFalse);
    expect(b1024.requestedBucket, 1024);
    expect(b1024.servedBucket, 1024);
    expect(store.liveEntries, 1);
    expect(store.readyEntries, 1);
    expect(store.readyBytes, 1024 * 705 * 4);
    expect(store.decodeStarts, 1);
    expect(store.stats.decodeSucceeded, 1);
    expect(store.stats.resourcesReceived, 1);
    expect(store.stats.resourcesDisposed, 0);
    expect(store.borrowCount, 1);
    expect(store.pictureRefCount, 0);
    // Live real pixels readable while borrowed (never after release).
    final ByteData? raw =
        await im1024.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw, isNotNull);
    expect(raw!.lengthInBytes, 1024 * 705 * 4);
    b1024.release();
    expect(im1024.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.readyBytes, 0);
    expect(store.stats.resourcesDisposed, 1);

    // 768 bucket -> 528 (rounded); 1536 -> 1057.
    final ManagedImageBorrow<ui.Image> b768 =
        (await store.acquire(epoch: 1, path: kBig, bucket: 768))!;
    expect(b768.resource.width, 768);
    expect(b768.resource.height, 528);
    b768.release();
    final ManagedImageBorrow<ui.Image> b1536 =
        (await store.acquire(epoch: 1, path: kBig, bucket: 1536))!;
    expect(b1536.resource.width, 1536);
    expect(b1536.resource.height, 1057);
    b1536.release();

    // Bucket larger than natural width: never upscale, use native 1600x1101.
    final ManagedImageBorrow<ui.Image> b2048 =
        (await store.acquire(epoch: 1, path: kBig, bucket: 2048))!;
    expect(b2048.resource.width, kBigW);
    expect(b2048.resource.height, kBigH);
    b2048.release();

    // Small 96x64 image requested at 256/768 stays 96x64.
    final ManagedImageBorrow<ui.Image> bSmall =
        (await store.acquire(epoch: 1, path: kSmall, bucket: 768))!;
    expect(bSmall.resource.width, kSmallW);
    expect(bSmall.resource.height, kSmallH);
    bSmall.release();

    // Legacy bucket<=0 falls back to 1600 (same as ensureBlockImage).
    final ManagedImageBorrow<ui.Image> bLegacy =
        (await store.acquire(epoch: 1, path: kBig, bucket: 0))!;
    expect(bLegacy.requestedBucket, EpubManagedImageStore.kLegacyDecodeWidth);
    expect(bLegacy.resource.width, kBigW);
    expect(bLegacy.resource.height, kBigH);
    bLegacy.release();

    final EpubManagedImageStats s = store.stats;
    expect(s.liveEntries, 0);
    expect(s.readyEntries, 0);
    expect(s.readyBytes, 0);
    expect(s.resourcesReceived, s.resourcesDisposed);
    expect(s.resourcesDisposed, 6);
    expect(s.decodeStarts, 6);
    expect(s.decodeFailed, 0);
    expect(s.decodeSucceeded, 6);
  });

  test('two concurrent acquires of same key decode once and release borrows independently', () async {
    final EpubManagedImageStore store = newStore();
    final Future<ManagedImageBorrow<ui.Image>?> f1 =
        store.acquire(epoch: 7, path: kBig, bucket: 1024);
    final Future<ManagedImageBorrow<ui.Image>?> f2 =
        store.acquire(epoch: 7, path: kBig, bucket: 1024);
    final List<ManagedImageBorrow<ui.Image>?> both =
        await Future.wait(<Future<ManagedImageBorrow<ui.Image>?>>[f1, f2]);
    final ManagedImageBorrow<ui.Image> b1 = both[0]!;
    final ManagedImageBorrow<ui.Image> b2 = both[1]!;
    expect(store.decodeStarts, 1, reason: 'single-flight must decode once');
    expect(store.stats.decodeSucceeded, 1);
    expect(store.stats.resourcesReceived, 1);
    expect(store.readyEntries, 1);
    expect(store.borrowCount, 2);
    expect(identical(b1.entry, b2.entry), isTrue);
    final ui.Image img1 = b1.resource;
    final ui.Image img2 = b2.resource;
    expect(identical(img1, img2), isTrue);
    expect(img1.width, 1024);
    expect(img1.height, 705);
    expect(img1.debugDisposed, isFalse);

    // First release: still alive with one borrow remaining.
    b1.release();
    expect(img1.debugDisposed, isFalse);
    expect(store.readyEntries, 1);
    expect(store.borrowCount, 1);
    expect(store.readyBytes, 1024 * 705 * 4);
    expect(store.stats.resourcesDisposed, 0);
    expect(() => b1.resource, throwsStateError);
    // Repeated release is harmless and does not drop b2's borrow.
    b1.release();
    expect(store.borrowCount, 1);
    expect(img1.debugDisposed, isFalse);
    expect(identical(b2.resource, img1), isTrue);

    // Last borrow release disposes exactly once.
    b2.release();
    expect(img1.debugDisposed, isTrue);
    b2.release();
    expect(img2.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.readyEntries, 0);
    expect(store.readyBytes, 0);
    expect(store.borrowCount, 0);
    expect(store.stats.resourcesDisposed, 1);
    expect(() => b2.resource, throwsStateError);
  });

  test('last borrow plus PictureRef: no early dispose; repeated release safe; last credential disposes', () async {
    final EpubManagedImageStore store = newStore();
    final ManagedImageBorrow<ui.Image> b =
        (await store.acquire(epoch: 3, path: kBig, bucket: 768))!;
    final ui.Image img = b.resource;
    final ManagedPictureRef<ui.Image> pic = b.retainForPicture();
    expect(identical(pic.resource, img), isTrue);
    expect(store.borrowCount, 1);
    expect(store.pictureRefCount, 1);
    // Display borrow goes away, but a recorded Picture still pins the copy.
    b.release();
    b.release();
    expect(img.debugDisposed, isFalse);
    expect(store.readyEntries, 1);
    expect(store.readyBytes, 768 * 528 * 4);
    expect(store.borrowCount, 0);
    expect(store.pictureRefCount, 1);
    expect(store.stats.resourcesDisposed, 0);
    expect(identical(pic.resource, img), isTrue);
    // Still readable pixels while the Picture credential is alive.
    final ByteData? raw =
        await pic.resource.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw!.lengthInBytes, 768 * 528 * 4);
    // Dropping the Picture ref disposes exactly once; double release is safe.
    pic.release();
    pic.release();
    expect(img.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.readyEntries, 0);
    expect(store.readyBytes, 0);
    expect(store.borrowCount, 0);
    expect(store.pictureRefCount, 0);
    expect(store.stats.resourcesDisposed, 1);
    expect(() => pic.resource, throwsStateError);
    // Cannot retain a Picture ref from an already-released borrow.
    expect(() => b.retainForPicture(), throwsStateError);
  });

  test('higher bucket serves lower request; lower never serves higher; tiers coexist', () async {
    final EpubManagedImageStore store = newStore();
    // High 1024 ready first.
    final ManagedImageBorrow<ui.Image> high =
        (await store.acquire(epoch: 2, path: kBig, bucket: 1024))!;
    final ui.Image highImg = high.resource;
    // Low request 768 is served by the ready 1024 copy: no new decode.
    final ManagedImageBorrow<ui.Image> lowServed =
        (await store.acquire(epoch: 2, path: kBig, bucket: 768))!;
    expect(lowServed.requestedBucket, 768);
    expect(lowServed.servedBucket, 1024);
    expect(identical(lowServed.entry, high.entry), isTrue);
    expect(identical(lowServed.resource, highImg), isTrue);
    expect(lowServed.resource.width, 1024);
    expect(store.decodeStarts, 1);
    expect(store.readyEntries, 1);
    expect(store.borrowCount, 2);

    // Higher request 1536 cannot use 1024: separate real decode; both coexist.
    final ManagedImageBorrow<ui.Image> higher =
        (await store.acquire(epoch: 2, path: kBig, bucket: 1536))!;
    final ui.Image higherImg = higher.resource;
    expect(higher.servedBucket, 1536);
    expect(identical(higherImg, highImg), isFalse);
    expect(higherImg.width, 1536);
    expect(higherImg.height, 1057);
    expect(store.decodeStarts, 2);
    expect(store.readyEntries, 2);
    expect(store.readyBytes, 1024 * 705 * 4 + 1536 * 1057 * 4);
    expect(highImg.debugDisposed, isFalse);
    expect(higherImg.debugDisposed, isFalse);

    // 1024 has two borrowers; releasing one leaves both tiers alive.
    high.release();
    expect(highImg.debugDisposed, isFalse);
    expect(higherImg.debugDisposed, isFalse);
    expect(store.readyEntries, 2, reason: '1024 still has lowServed borrow; 1536 is also ready');
    expect(store.borrowCount, 2);
    lowServed.release();
    expect(highImg.debugDisposed, isTrue);
    expect(higherImg.debugDisposed, isFalse);
    expect(store.readyEntries, 1);
    expect(store.readyBytes, 1536 * 1057 * 4);
    higher.release();
    expect(higherImg.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.stats.resourcesDisposed, 2);

    // Reverse direction: only a low 768 copy exists; requesting 1024 must
    // start a new higher-tier decode instead of upscaling/borrowing 768.
    final ManagedImageBorrow<ui.Image> lowOnly =
        (await store.acquire(epoch: 2, path: kBig, bucket: 768))!;
    final int startsBefore = store.decodeStarts;
    final ManagedImageBorrow<ui.Image> needHigher =
        (await store.acquire(epoch: 2, path: kBig, bucket: 1024))!;
    expect(store.decodeStarts, startsBefore + 1);
    expect(needHigher.servedBucket, 1024);
    expect(needHigher.resource.width, 1024);
    expect(identical(needHigher.entry, lowOnly.entry), isFalse);
    expect(identical(needHigher.resource, lowOnly.resource), isFalse);
    expect(store.readyEntries, 2);
    lowOnly.release();
    needHigher.release();
    expect(store.liveEntries, 0);
  });

  test('invalidate discards a late real ui.Image result: disposed, never published; pending acquire null', () async {
    final Completer<ui.Image?> gate = Completer<ui.Image?>();
    final List<int> loaderGenerations = <int>[];
    final EpubManagedImageStore store = EpubManagedImageStore(
      read: (String path) => bytesByPath[path],
      loader: (ManagedImageKey key, int generation) {
        loaderGenerations.add(generation);
        return gate.future;
      },
    );
    final Future<ManagedImageBorrow<ui.Image>?> pending =
        store.acquire(epoch: 1, path: 'late.png', bucket: 512);
    await _pump();
    expect(loaderGenerations, <int>[0]);
    expect(store.stats.decodingEntries, 1);
    expect(store.liveEntries, 1);
    expect(store.readyEntries, 0);
    store.invalidate();
    expect(store.stats.generation, 1);
    // The condemned in-flight entry is still tracked until its loader settles,
    // but it is not ready/published and cannot be acquired.
    expect(store.readyEntries, 0);
    expect(store.readyBytes, 0);
    expect(store.liveEntries, 1);
    expect(store.stats.decodingEntries, 1);
    // Real ui.Image arrives late after the generation bump.
    final ui.Image late = await _makeLiveUiImage(320, 200, const ui.Color(0xFFAA2222));
    expect(late.debugDisposed, isFalse);
    gate.complete(late);
    final ManagedImageBorrow<ui.Image>? got = await pending;
    expect(got, isNull);
    expect(late.debugDisposed, isTrue, reason: 'late real resource disposed');
    final EpubManagedImageStats s = store.stats;
    expect(s.staleDiscarded, 1);
    expect(s.resourcesReceived, 1);
    expect(s.resourcesDisposed, 1);
    expect(s.readyEntries, 0);
    expect(s.readyBytes, 0);
    expect(s.liveEntries, 0);
    expect(s.borrowCount, 0);
    expect(s.pictureRefCount, 0);
    store.dispose();
  });

  test('invalidate keeps existing borrowed/Picture-pinned copy readable until release; new acquire decodes new generation', () async {
    final EpubManagedImageStore store = newStore();
    final ManagedImageBorrow<ui.Image> oldBorrow =
        (await store.acquire(epoch: 9, path: kBig, bucket: 1024))!;
    final ui.Image oldImg = oldBorrow.resource;
    final ManagedPictureRef<ui.Image> oldPic = oldBorrow.retainForPicture();
    expect(store.decodeStarts, 1);
    store.invalidate();
    expect(store.stats.generation, 1);
    // Old credentials stay valid for an exiting/transitioning owner.
    expect(oldImg.debugDisposed, isFalse);
    expect(identical(oldBorrow.resource, oldImg), isTrue);
    expect(identical(oldPic.resource, oldImg), isTrue);
    expect(oldImg.width, 1024);
    final ByteData? raw =
        await oldBorrow.resource.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw!.lengthInBytes, 1024 * 705 * 4);
    expect(store.borrowCount, 1);
    expect(store.pictureRefCount, 1);
    expect(store.stats.resourcesDisposed, 0);
    // New request cannot reuse condemned entry: new generation decodes again.
    final ManagedImageBorrow<ui.Image> newBorrow =
        (await store.acquire(epoch: 9, path: kBig, bucket: 1024))!;
    final ui.Image newImg = newBorrow.resource;
    expect(store.decodeStarts, 2);
    expect(identical(newImg, oldImg), isFalse);
    expect(identical(newBorrow.entry, oldBorrow.entry), isFalse);
    expect(newImg.debugDisposed, isFalse);
    expect(oldImg.debugDisposed, isFalse);
    expect(store.readyEntries, 2);
    expect(store.readyBytes, 2 * 1024 * 705 * 4);
    // Old borrow release alone: PictureRef still pins old copy.
    oldBorrow.release();
    expect(oldImg.debugDisposed, isFalse);
    expect(store.readyEntries, 2);
    oldPic.release();
    expect(oldImg.debugDisposed, isTrue);
    expect(newImg.debugDisposed, isFalse);
    expect(store.readyEntries, 1);
    expect(store.readyBytes, 1024 * 705 * 4);
    expect(store.stats.resourcesDisposed, 1);
    newBorrow.release();
    expect(newImg.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.stats.resourcesDisposed, 2);
  });

  test('bad bytes / empty / missing return null without publishing, and retry succeeds', () async {
    final EpubManagedImageStore store = newStore();
    expect(await store.acquire(epoch: 4, path: kBad, bucket: 768), isNull);
    expect(await store.acquire(epoch: 4, path: kEmpty, bucket: 768), isNull);
    expect(await store.acquire(epoch: 4, path: kMissing, bucket: 768), isNull);
    EpubManagedImageStats s = store.stats;
    expect(s.liveEntries, 0);
    expect(s.readyEntries, 0);
    expect(s.readyBytes, 0);
    expect(s.resourcesReceived, 0);
    expect(s.resourcesDisposed, 0);
    expect(s.decodeStarts, 3);
    expect(s.decodeFailed, 3);
    expect(s.staleDiscarded, 0);
    // Same key can be retried; bad bytes first, then good bytes.
    expect(await store.acquire(epoch: 4, path: kRetry, bucket: 768), isNull);
    s = store.stats;
    expect(s.decodeStarts, 4);
    expect(s.decodeFailed, 4);
    expect(s.liveEntries, 0);
    bytesByPath[kRetry] = bigBytes;
    final ManagedImageBorrow<ui.Image> ok =
        (await store.acquire(epoch: 4, path: kRetry, bucket: 768))!;
    expect(ok.resource.width, 768);
    expect(ok.resource.height, 528);
    expect(store.stats.decodeStarts, 5);
    expect(store.stats.decodeSucceeded, 1);
    expect(store.stats.decodeFailed, 4);
    expect(store.stats.resourcesReceived, 1);
    expect(store.stats.resourcesDisposed, 0);
    ok.release();
    expect(store.liveEntries, 0);
    expect(store.stats.resourcesDisposed, 1);
    // Injected loader that throws is also a null result, counted as error.
    final EpubManagedImageStore throwing = EpubManagedImageStore(
      read: (String path) => null,
      loader: (ManagedImageKey key, int generation) async =>
          throw StateError('injected decode failure'),
    );
    expect(await throwing.acquire(epoch: 4, path: 'x', bucket: 256), isNull);
    expect(throwing.liveEntries, 0);
    expect(throwing.stats.decodeFailed, 1);
    expect(throwing.stats.decodeErrors, 1);
    expect(throwing.stats.resourcesReceived, 0);
  });

  test('closed store rejects new acquire; in-flight late result disposed; borrowed copy survives until release', () async {
    // (a) Outstanding borrow survives dispose() until its last credential goes.
    final EpubManagedImageStore store = newStore();
    final ManagedImageBorrow<ui.Image> held =
        (await store.acquire(epoch: 5, path: kBig, bucket: 1024))!;
    final ui.Image heldImg = held.resource;
    final ManagedPictureRef<ui.Image> heldPic = held.retainForPicture();
    store.dispose();
    store.teardown(); // idempotent
    expect(store.isClosed, isTrue);
    expect(store.stats.closed, isTrue);
    expect(store.stats.generation, 1);
    await expectLater(
      store.acquire(epoch: 5, path: kBig, bucket: 1024),
      throwsStateError,
    );
    await expectLater(
      store.acquire(epoch: 5, path: kSmall, bucket: 256),
      throwsStateError,
    );
    expect(heldImg.debugDisposed, isFalse);
    expect(identical(held.resource, heldImg), isTrue);
    expect(identical(heldPic.resource, heldImg), isTrue);
    held.release();
    expect(heldImg.debugDisposed, isFalse);
    heldPic.release();
    expect(heldImg.debugDisposed, isTrue);
    expect(store.liveEntries, 0);
    expect(store.stats.resourcesDisposed, 1);

    // (b) Acquire started before close, result arrives late -> disposed/null.
    final Completer<ui.Image?> gate = Completer<ui.Image?>();
    final EpubManagedImageStore closing = EpubManagedImageStore(
      read: (String path) => bytesByPath[path],
      loader: (ManagedImageKey key, int generation) => gate.future,
    );
    final Future<ManagedImageBorrow<ui.Image>?> inFlight =
        closing.acquire(epoch: 5, path: 'late.png', bucket: 768);
    await _pump();
    expect(closing.stats.decodingEntries, 1);
    closing.dispose();
    await expectLater(
      closing.acquire(epoch: 5, path: 'late.png', bucket: 768),
      throwsStateError,
    );
    final ui.Image late =
        await _makeLiveUiImage(640, 360, const ui.Color(0xFF2244AA));
    gate.complete(late);
    expect(await inFlight, isNull);
    expect(late.debugDisposed, isTrue);
    final EpubManagedImageStats s = closing.stats;
    expect(s.closed, isTrue);
    expect(s.staleDiscarded, 1);
    expect(s.resourcesReceived, 1);
    expect(s.resourcesDisposed, 1);
    expect(s.liveEntries, 0);
    expect(s.readyEntries, 0);
    expect(s.readyBytes, 0);
    expect(s.borrowCount, 0);
    expect(s.pictureRefCount, 0);
    // Closing an idle store with no in-flight work or borrows rejects too.
    final EpubManagedImageStore closingFail = EpubManagedImageStore(
      read: (String path) => bytesByPath[path],
    );
    closingFail.dispose();
    await expectLater(
      closingFail.acquire(epoch: 1, path: kBig, bucket: 200),
      throwsStateError,
    );
    expect(closingFail.liveEntries, 0);
    expect(closingFail.resourcesDisposed, 0);
  });
}
