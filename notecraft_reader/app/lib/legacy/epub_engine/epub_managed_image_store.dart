// Real ui.Image HD store adapter for managed block-level EPUB images (stage 2).
//
// This is a storage/ownership adapter ONLY. It is not imported by the reader
// yet: render(), EpubDecodePool, PagedPageView and PagedVectorCache keep
// their existing production paths untouched so the rollback baseline behaves
// exactly as before. No thumbnail/preview layer lives here.
//
// What it owns
// ------------
// One [ManagedImageCoordinator<ui.Image>] keyed by (epoch, path, bucket).
// Decoding follows the same target-size rule as EpubDecodePool._decode:
//   * targetW = bucket < nativeW ? bucket : nativeW   (never upscale)
//   * targetH = nativeH when no shrink, else
//       (nativeH * targetW / nativeW).round().clamp(1, nativeH)
// Final bucket choice still belongs to the caller's existing
// `decodeWidthFor`; this store deliberately does not compute buckets.
//
// Disposal is driven only by credentials owned through the coordinator:
//   * [ManagedImageBorrow<ui.Image>] from [acquire] — display/consumer owner;
//   * [ManagedPictureRef<ui.Image>] from borrow.retainForPicture() — a live
//     recorded Picture that drew the image.
// A real ui.Image is disposed exactly once, only when no credential pins it
// (or immediately when a decode result arrives stale after invalidate()).
//
// Lifecycle:
//   * [invalidate] — relayout/theme: bump generation, condemn current copies.
//     In-flight late results are disposed on arrival and never published; old
//     credentials may still read their copy until they release.
//   * [dispose]/[teardown] — close the store: same invalidation plus rejects
//     new acquire() calls with StateError. Already-open acquires resolve null
//     if their decode arrives late (resource disposed). Outstanding borrowed
//     copies stay readable for their owners until the last credential goes.
//   * [resetForBook] is intentionally NOT provided: a new book should create
//     a new store with its own epoch; the old store's dispose() handles its
//     in-flight work.
//
// Diagnostics are read-only accounting snapshots; no method here exposes a
// ui.Image without a borrow. Tests may inspect `ui.Image.debugDisposed` under
// asserts and read pixels only through a live borrow.resource.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'managed_block_images.dart';

export 'managed_block_images.dart'
    show
        ManagedImageBorrow,
        ManagedImageEntry,
        ManagedImageKey,
        ManagedImageLoader,
        ManagedImageState,
        ManagedPictureRef;

/// Read-only accounting snapshot of [EpubManagedImageStore].
class EpubManagedImageStats {
  const EpubManagedImageStats({
    required this.generation,
    required this.closed,
    required this.liveEntries,
    required this.decodingEntries,
    required this.readyEntries,
    required this.readyBytes,
    required this.borrowCount,
    required this.pictureRefCount,
    required this.decodeStarts,
    required this.decodeSucceeded,
    required this.decodeFailed,
    required this.decodeErrors,
    required this.resourcesReceived,
    required this.resourcesDisposed,
    required this.staleDiscarded,
    required this.lastDecodeMs,
    required this.readyKeys,
  });

  final int generation;
  final bool closed;
  final int liveEntries;
  final int decodingEntries;
  final int readyEntries;

  /// Sum of `width * height * 4` of ready real ui.Image handles (RGBA weight;
  /// not a process-memory measurement).
  final int readyBytes;
  final int borrowCount;
  final int pictureRefCount;

  /// Loader invocations begun (including in-flight, failed and later-stale).
  final int decodeStarts;
  final int decodeSucceeded;
  final int decodeFailed;
  final int decodeErrors;

  /// Non-null resources handed back by the loader, including ones later
  /// discarded as stale (those are counted in [staleDiscarded] and disposed).
  final int resourcesReceived;

  /// ui.Image.dispose calls performed by the coordinator (ready copies whose
  /// last credential went away + stale late results).
  final int resourcesDisposed;
  final int staleDiscarded;
  final int? lastDecodeMs;
  final List<ManagedImageKey> readyKeys;

  @override
  String toString() => 'EpubManagedImageStats(generation=$generation, '
      'closed=$closed, live=$liveEntries, decoding=$decodingEntries, '
      'ready=$readyEntries, readyBytes=$readyBytes, borrows=$borrowCount, '
      'pictureRefs=$pictureRefCount, decodeStarts=$decodeStarts, '
      'decodeSucceeded=$decodeSucceeded, decodeFailed=$decodeFailed, '
      'resourcesReceived=$resourcesReceived, '
      'resourcesDisposed=$resourcesDisposed, '
      'staleDiscarded=$staleDiscarded, lastDecodeMs=$lastDecodeMs)';
}

/// Decodes real `ui.Image` HD copies from EPUB bytes under explicit ownership.
class EpubManagedImageStore {
  EpubManagedImageStore({
    required this.read,
    ManagedImageLoader<ui.Image>? loader,
    this.warn,
  }) : _loaderOverride = loader {
    _coordinator = ManagedImageCoordinator<ui.Image>(
      loader: _runLoader,
      dispose: _disposeImage,
      bytesOf: imageByteWeight,
    );
  }

  /// Same legacy width as EpubDecodePool's bucket=0 path.
  static const int kLegacyDecodeWidth = 1600;

  /// RGBA weight used for diagnostics only.
  static int imageByteWeight(ui.Image image) =>
      image.width * image.height * 4;

  final Uint8List? Function(String path) read;
  final ManagedImageLoader<ui.Image>? _loaderOverride;
  final void Function(String message)? warn;

  late final ManagedImageCoordinator<ui.Image> _coordinator;
  bool _closed = false;

  int _decodeSucceeded = 0;
  int _decodeFailed = 0;
  int _decodeErrors = 0;
  int? _lastDecodeMs;

  bool get isClosed => _closed;

  /// Same contract as EpubDecodePool.ensureBlockImage: positive bucket is the
  /// caller's final decode-width bucket; bucket <= 0 falls back to 1600 and is
  /// still capped by the image's natural width.
  Future<ManagedImageBorrow<ui.Image>?> acquire({
    required int epoch,
    required String path,
    required int bucket,
  }) {
    if (_closed) {
      return Future<ManagedImageBorrow<ui.Image>?>.error(
          StateError('EpubManagedImageStore is closed'));
    }
    final int b = bucket > 0 ? bucket : kLegacyDecodeWidth;
    return _coordinator.acquire(epoch: epoch, path: path, bucket: b);
  }

  /// Relayout/theme generation bump. See file header.
  void invalidate() {
    _coordinator.invalidate();
  }

  /// Close the store; idempotent. Does not force-dispose copies still held by
  /// a live borrow/picture credential — those are disposed when released.
  void dispose() {
    if (_closed) return;
    _closed = true;
    _coordinator.invalidate();
  }

  /// Alias for [dispose] for callers that name book teardown "teardown".
  void teardown() => dispose();

  EpubManagedImageStats get stats {
    final List<ManagedImageEntry<ui.Image>> ready = _coordinator.entries
        .where((ManagedImageEntry<ui.Image> e) => e.isReady)
        .toList();
    return EpubManagedImageStats(
      generation: _coordinator.generation,
      closed: _closed,
      liveEntries: _coordinator.liveEntryCount,
      decodingEntries: _coordinator.decodingEntryCount,
      readyEntries: _coordinator.readyEntryCount,
      readyBytes: _coordinator.readyBytes,
      borrowCount: _coordinator.outstandingBorrowCount,
      pictureRefCount: _coordinator.outstandingPictureRefCount,
      decodeStarts: _coordinator.loaderStarts,
      decodeSucceeded: _decodeSucceeded,
      decodeFailed: _decodeFailed,
      decodeErrors: _decodeErrors,
      resourcesReceived: _coordinator.resourcesReceived,
      resourcesDisposed: _coordinator.resourcesDisposed,
      staleDiscarded: _coordinator.staleResultsDiscarded,
      lastDecodeMs: _lastDecodeMs,
      readyKeys: List<ManagedImageKey>.unmodifiable(
          ready.map((ManagedImageEntry<ui.Image> e) => e.key)),
    );
  }

  // Convenience read-only getters mirroring the stats fields most used by
  // integration diagnostics.
  int get liveEntries => _coordinator.liveEntryCount;
  int get readyEntries => _coordinator.readyEntryCount;
  int get readyBytes => _coordinator.readyBytes;
  int get borrowCount => _coordinator.outstandingBorrowCount;
  int get pictureRefCount => _coordinator.outstandingPictureRefCount;
  int get decodeStarts => _coordinator.loaderStarts;
  int get resourcesDisposed => _coordinator.resourcesDisposed;
  int get staleDiscarded => _coordinator.staleResultsDiscarded;

  Future<ui.Image?> _runLoader(ManagedImageKey key, int generation) async {
    final Stopwatch sw = Stopwatch()..start();
    try {
      final ui.Image? img = _loaderOverride != null
          ? await _loaderOverride(key, generation)
          : await _decodeRealImage(key);
      _lastDecodeMs = sw.elapsedMilliseconds;
      if (img == null) {
        _decodeFailed++;
        return null;
      }
      _decodeSucceeded++;
      return img;
    } catch (e) {
      _lastDecodeMs = sw.elapsedMilliseconds;
      _decodeFailed++;
      _decodeErrors++;
      warn?.call('EPUB 托管图片解码失败：${key.path}（$e）');
      return null;
    }
  }

  /// Mirrors EpubDecodePool._decode's target-size logic on real bytes.
  Future<ui.Image?> _decodeRealImage(ManagedImageKey key) async {
    final Uint8List? bytes = read(key.path);
    if (bytes == null || bytes.isEmpty) {
      warn?.call('EPUB 托管图片读不到字节：${key.path}');
      return null;
    }
    ui.ImageDescriptor? desc;
    ui.Codec? codec;
    try {
      final ui.ImmutableBuffer buffer =
          await ui.ImmutableBuffer.fromUint8List(bytes);
      desc = await ui.ImageDescriptor.encoded(buffer);
      final int nativeW = desc.width;
      final int nativeH = desc.height;
      if (nativeW <= 0 || nativeH <= 0) {
        warn?.call('EPUB 托管图片尺寸非法：${key.path}（${nativeW}x$nativeH）');
        return null;
      }
      // Never upscale; only shrink when the requested bucket is narrower than
      // the natural width. Height stays proportional via round + clamp.
      final int targetW = key.bucket < nativeW ? key.bucket : nativeW;
      final int targetH = targetW == nativeW
          ? nativeH
          : (nativeH * targetW / nativeW).round().clamp(1, nativeH);
      codec = await desc
          .instantiateCodec(targetWidth: targetW, targetHeight: targetH);
      final ui.FrameInfo frame = await codec.getNextFrame();
      return frame.image;
    } catch (e) {
      warn?.call('EPUB 托管图片解码失败：${key.path}（$e）');
      return null;
    } finally {
      codec?.dispose();
      desc?.dispose();
    }
  }

  static void _disposeImage(ui.Image image) {
    image.dispose();
  }
}
