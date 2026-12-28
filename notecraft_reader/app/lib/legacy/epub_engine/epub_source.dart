// Notecraft · EPUB 侧的 [BookSource] 实现
//
// 和 pdf_source.dart 是平行的两份实现，对阅读器暴露**完全相同**的能力。
// 阅读器拿到 EpubBookSource 和拿到 PdfBookSource，行为一模一样 ——
// 这是「PDF 与 EPUB 阅读体验完全相同」在代码上的落点。
//
// EPUB 是「重排」格式：它本身没有页的概念，页是排版时算出来的。
// 所以这里做了一件 PDF 侧不需要的事 —— **预先分页**：
//   载入 → 章节 XHTML 解析成块 → 按纸张尺寸排版成页 → 拼成一条全局页表
// 只有先把整本书排完，才能回答「一共多少页」和「第 N 页是什么」，
// 而这两个能力是 PDF 侧天生就有的，EPUB 必须补上才能对齐。
//
// 代价与取舍：
//   * 排版是 CPU 活。一本几十万字的书全量排完约 1-3 秒（在 UI isolate 之外
//     也做不到，TextPainter 必须在主 isolate）。所以**按章惰性排版**不合适 ——
//     页码会飘。这里选择「载入时全排」，并把过程分段 await，避免长时间卡住
//     事件循环导致界面假死。
//   * 纸张尺寸固定（PageSize.ebook），不随窗口变。理由见 book_model.dart：
//     页码一旦随窗口宽度变化，书签/摘录/进度全部失效。

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show FontLoader;

import 'epub_fonts.dart';
import 'epub_image_provider.dart';

import '../../engines/book_model.dart';
import '../../engines/page_highlights.dart';
import '../../reader/epub_links.dart';
import '../../app/log.dart';
import 'epub_document.dart';
import 'epub_layout.dart';
import 'epub_parser.dart';
import '../../reader/ink/gif_frames.dart';

/// 排版好的一章在全局页表里占的区间。
class _ChapterSlot {
  _ChapterSlot({
    required this.chapterIndex,
    required this.firstPage,
    required this.layout,
  });

  final int chapterIndex;

  /// 本章第一页在全局页表里的序号（0 基）。
  final int firstPage;

  final ChapterLayout layout;

  int get pageCount => layout.pages.length;
  int get lastPage => firstPage + pageCount - 1;
}

/// 一页 EPUB 的矢量内容，额外带上「这一页每张图按哪个宽度桶解码」。
///
/// 为什么桶要跟着内容走：PagedVectorCache 的键原本是「书 + 页 + 纸」，不含
/// 缩放（按缩放重录是用户报过的卡顿）。但图片分辨率**必须**随缩放变，所以
/// 把桶序列做成亮着的 [tag] 塞进键里：桶没变 = 键没变 = 命中旧 Picture（不重录）；
/// 跨桶 = 新键 = 视口内那几页各重录一次（见 PagedVectorCache.keyFor）。
///
/// 空桶（这一页没有图）= tag 是空串，键与普通 [VectorPage] 完全一致 ——
/// 纯文字页的缓存行为一点没变。
class EpubVectorPage extends VectorPage {
  EpubVectorPage({
    required super.size,
    required super.draw,
    required List<int> buckets,
    this.motions = const <NativeSceneMotion>[],
    this.gifOverlays = const <GifPageOverlay>[],
    this.sceneOrigin = ui.Offset.zero,
    this.sceneColors,
    String? tagOverride,
  }) : buckets = List<int>.unmodifiable(buckets),
       tag = tagOverride ?? buckets.join('/');

  /// Native rotating geometry scenes on this page (empty for ordinary pages).
  final List<NativeSceneMotion> motions;
  final List<GifPageOverlay> gifOverlays;
  final ui.Offset sceneOrigin;
  final LayoutColors? sceneColors;

  /// Draw only the animated native geometry layers for [elapsedMs], on top of
  /// the cached static picture (which skipped those layers). Cheap: no text
  /// shaping or image decode, just the few vector circles/layers.
  bool get hasAnimatedOverlay =>
      motions.isNotEmpty || gifOverlays.isNotEmpty;

  void paintSceneOverlay(ui.Canvas canvas, int elapsedMs) {
    if (motions.isNotEmpty && sceneColors != null) {
      for (final NativeSceneMotion m in motions) {
        final double radians =
            nativeSceneAngleDegrees(m, elapsedMs) * math.pi / 180;
        paintLaidOutPage(
          canvas,
          LaidOutPage(
            size: size,
            items: m.layers,
            contentOrigin: sceneOrigin,
          ),
          colors: sceneColors,
          sceneAngles: <int, double>{m.sceneId: radians},
        );
      }
    }
    paintGifOverlays(
      canvas,
      gifOverlays,
      sceneOrigin,
      sceneColors,
      elapsedMs,
    );
  }

  /// 与页内 ImageItem 同序的解码宽度桶。
  final List<int> buckets;

  /// 桶序列的字符串形式，进 Picture 缓存的键；空串 = 这一页没有图。
  final String tag;

  /// 这一页最宽的桶（探针用：一眼看出当前页按多大解码）。
  int get decodeBucket =>
      buckets.isEmpty ? 0 : buckets.reduce((a, b) => a > b ? a : b);
}

/// One lazily derived page and the inputs that produced it.
class _DerivedPageEntry {
  _DerivedPageEntry({
    required this.revision,
    required this.original,
    required this.page,
  });

  final int revision;
  final LaidOutPage original;
  final LaidOutPage page;
}

class EpubBookSource implements BookSource, ReflowableBook, HighlightableBook {
  static final List<EpubBookSource> debugLiveSources = <EpubBookSource>[];

  EpubBookSource._(this._book, this._typo, this._colors, this._paper)
      : _origin = null,
        _derivePage = null,
        _revisionOf = null {
    _book.retainFontSource();
    debugLiveSources.add(this);
  }

  EpubBookSource._derived(
    EpubBookSource origin,
    this._derivePage,
    this._revisionOf,
  ) : _origin = origin,
      _book = origin._book,
      _typo = origin.typo,
      _colors = origin.colors,
      _paper = origin._paper {
    _book.retainFontSource();
    debugLiveSources.add(this);
  }

  /// 用**已经解析好的** [book] 再建一个排版实例。
  ///
  /// 换主题要「排到新实例、再一次性替换」，但**不能**重新 parseEpub —— 那是
  /// 解析整本 XHTML（300 章的书要几百毫秒到几秒），用户会直接感到「切主题变慢」。
  /// 解析结果与主题无关，可以安全复用：
  ///   · [EpubBook] 是解析产物（块结构、锚点、图片），只读；
  ///   · 排版结果（页表、TextPainter）才与配色有关，必须重建。
  ///
  /// 所以这里只新建一个「排版状态为空」的实例，随后 layoutAll() 填满。
  EpubBookSource.reflowWith(
    EpubBook book, {
    required LayoutColors colors,
    EbookTypo? typo,
    PageSize? paper,
  }) : _origin = null,
       _derivePage = null,
       _revisionOf = null,
       _book = book,
       // 换字号/换字体走过这条路：新 typo 也必须挂上本书的嵌入字体账本，
       // 否则作者 @font-face 会在一次重排后悄悄退回读者字体。
       _typo = (typo ?? EbookTypo.forLanguage(book.metadata.language)).copyWith(
         fonts: book.fontRegistry,
       ),
       // ignore: prefer_initializing_formals
       _colors = colors,
       _paper = paper ?? PageSize.ebook {
    book.retainFontSource();
    debugLiveSources.add(this);
  }

  final EpubBook _book;

  /// Non-null only for a derived page view; images/providers and layout are
  /// borrowed from this source instead of being copied or owned again.
  final EpubBookSource? _origin;
  final LaidOutPage Function(int page, LaidOutPage original, Object owner)?
      _derivePage;
  final int Function(int page)? _revisionOf;
  final Map<int, _DerivedPageEntry> _derivedPages = <int, _DerivedPageEntry>{};

  EpubBookSource get _resourceRoot => _origin?._resourceRoot ?? this;

  /// 已解析的书（换主题时复用，避免重复 parseEpub）。
  EpubBook get parsedBook => _book;

  /// 全局递增的**排版版本号**：每建一个 EpubBookSource 就 +1。
  ///
  /// 为什么需要它：Picture 缓存键原本用 `identityHashCode(book)`，而旧实例被
  /// dispose 之后，新实例完全可能分配到同一个地址 —— 哈希碰撞，于是缓存命中
  /// **上一个主题**录好的 Picture（字色是旧的）。表现就是「纸变了、字没变」，
  /// 而且日志里每一层的颜色都是对的（因为数据确实对，错的是缓存里那张图）。
  ///
  /// 用单调递增的号代替地址哈希：物理上不可能重复。
  static int _seqCounter = 0;

  /// 本实例的排版序号。缓存键用它代替 identityHashCode。
  final int layoutSeq = ++_seqCounter;
  int _layoutRevision = 0;
  int get layoutRevision => _layoutRevision;

  EbookTypo _typo;
  LayoutColors _colors;
  final PageSize _paper;

  /// 全局页表：每个元素指向「哪一章的第几页」。
  ///
  /// 不把每页的内容直接摊平，是因为摊平之后每页都要持有一份 items 列表，
  /// 一本大书就是几十万个对象；用「章 + 章内偏移」两级索引，内存只有章数级别。
  final List<({int chapter, int pageInChapter})> _pageIndex = [];

  final List<_ChapterSlot> _slots = [];

  /// 按需排版的章节：spine 序号 → 是否已排。
  final Set<int> _laidOut = <int>{};

  /// 正在排版的章节，避免重复排。
  final Map<int, Future<void>> _laying = {};

  String? _language;

  /// 块级图解码池：键 = 书 epoch + 解码宽度桶 + 路径。
  ///
  /// 为什么不是「官方 ImageCache + 本实例引用表」：官方那张表的键里没有宽度，
  /// 同一张图放大后拿不到更清的那一份。池按桶各存一份，zoom 跨桶只解新桶
  /// （旧的仍留在池里，缩回去立刻命中），上限 = 张数 48 + 字节 64MB 双限，LRU 淘汰。
  final EpubDecodePool _blockPool = EpubDecodePool();

  /// On-demand animated GIF frames for pages that were actually rendered.
  /// Bounded in count/frames/pixels; once full, further GIFs stay static first
  /// frame rather than evicting frames a visible page may still be drawing.
  static const int _kMaxAnimatedGifs = 3;
  static const int _kGifMaxFrames = 40;
  static const int _kGifMaxPixels = 3000000;
  final Map<String, GifAnimation> _gifAnimations = <String, GifAnimation>{};
  final Map<String, Future<GifAnimation?>> _gifDecoding =
      <String, Future<GifAnimation?>>{};
  final Set<String> _gifUnavailable = <String>{};

  Future<GifAnimation?> _gifAnimationFor(String path, int bucket) async {
    final String key = '$path@$bucket';
    final GifAnimation? hit = _gifAnimations[key];
    if (hit != null) return hit;
    if (_gifUnavailable.contains(key)) return null;
    if (_gifAnimations.length >= _kMaxAnimatedGifs) {
      _gifUnavailable.add(key);
      return null;
    }
    final Future<GifAnimation?>? inFlight = _gifDecoding[key];
    if (inFlight != null) return inFlight;
    Future<GifAnimation?>? mine;
    mine = () async {
      final Uint8List? bytes = _readImageBytes(path);
      if (bytes == null || bytes.isEmpty || _disposed) return null;
      final GifAnimation? a = await decodeGifAnimation(
        bytes,
        maxFrames: _kGifMaxFrames,
        maxPixels: _kGifMaxPixels,
        targetWidth: bucket > 0 ? bucket : null,
      );
      if (a == null || _disposed || _gifAnimations.length >= _kMaxAnimatedGifs) {
        if (a != null) {
          for (final ui.Image f in a.frames) {
            f.dispose();
          }
        }
        return null;
      }
      _gifAnimations[key] = a;
      return a;
    }();
    _gifDecoding[key] = mine;
    try {
      final GifAnimation? a = await mine;
      if (a == null) _gifUnavailable.add(key);
      return a;
    } finally {
      if (identical(_gifDecoding[key], mine)) _gifDecoding.remove(key);
    }
  }

  /// Decode animated GIFs on a page only when that page is rendered. Non-GIF
  /// images and malformed/single-frame GIFs stay on the existing static path.
  Future<List<GifPageOverlay>> gifOverlaysFor(
    LaidOutPage page,
    List<int> buckets,
  ) async {
    final EpubBookSource root = _resourceRoot;
    if (!identical(root, this)) return root.gifOverlaysFor(page, buckets);
    final List<ImageItem> images = page.items.whereType<ImageItem>().toList();
    if (images.isEmpty) return const <GifPageOverlay>[];
    final Map<String, int> bucketByPath = <String, int>{};
    for (int i = 0; i < images.length; i++) {
      final ImageItem it = images[i];
      if (!it.path.toLowerCase().endsWith('.gif')) continue;
      final int b = i < buckets.length ? buckets[i] : 0;
      final int? old = bucketByPath[it.path];
      if (old == null || b > old) bucketByPath[it.path] = b;
    }
    if (bucketByPath.isEmpty) return const <GifPageOverlay>[];
    final Map<String, GifAnimation> animations = <String, GifAnimation>{};
    for (final MapEntry<String, int> e in bucketByPath.entries) {
      final GifAnimation? a = await _gifAnimationFor(e.key, e.value);
      if (a != null) animations[e.key] = a;
    }
    if (animations.isEmpty) return const <GifPageOverlay>[];
    final List<GifPageOverlay> out = <GifPageOverlay>[];
    for (final ImageItem it in images) {
      final GifAnimation? a = animations[it.path];
      if (a == null) continue;
      out.add(
        GifPageOverlay(
          path: it.path,
          x: it.x,
          y: it.y,
          width: it.width,
          height: it.height,
          animation: a,
        ),
      );
    }
    return out;
  }

  /// 没给缩放档的老调用方（只传 path）按旧上限 1600 解一张。
  static const int _kLegacyDecodeWidth = 1600;

  /// 行内图片字：排版期一次解码、TextItem.imageSlots 长期持有，**不 dispose**
  /// （slot 拿的就是这张表里的同一个对象，旧纪律原样保留）。图片字是 KB 级，
  /// 不设上限；EPUB 里同一张图常被多章引用，按路径去重。
  /// 行内图排在正文里，高度最多两行字；不必为小图字保留原始大截图像素。
  static const int _kInlineDecodeWidth = 512;
  final Map<String, ui.Image> _inline = <String, ui.Image>{};

  /// Decorative page backgrounds have their own small LRU, independent of the body-image
  /// 48-entry/64MiB block pool and inline map. Count-bounded (8 decoded images); eviction only
  /// drops the cache reference (older pages may still borrow the image), clears on dispose.
  static const int _kBackgroundDecorationCacheMax = 8;
  final Map<String, ui.Image> _backgroundDecoration = <String, ui.Image>{};
  final Map<String, Future<ui.Image?>> _backgroundDecorationLoading =
      <String, Future<ui.Image?>>{};

  /// Diagnostics only: currently cached decorative page-background decodes.
  @visibleForTesting
  int get debugBackgroundDecorationCacheCount =>
      _resourceRoot._backgroundDecoration.length;

  /// Decode a package-local decorative background once, safely. Parser only supplies normalized
  /// in-package paths; this still treats missing/corrupt bytes as null (transparent fallback).
  Future<ui.Image?> _loadPageBackground(String path) async {
    final ui.Image? hit = _backgroundDecoration.remove(path);
    if (hit != null) {
      _backgroundDecoration[path] = hit; // LRU touch
      return hit;
    }
    final Future<ui.Image?>? flight = _backgroundDecorationLoading[path];
    if (flight != null) return flight;
    Future<ui.Image?> load() async {
      final Uint8List? bytes = _readImageBytes(path);
      if (bytes == null || bytes.isEmpty) return null;
      try {
        final ui.Codec codec = await ui.instantiateImageCodec(bytes);
        final ui.FrameInfo frame = await codec.getNextFrame();
        codec.dispose();
        final ui.Image img = frame.image;
        if (_disposed) {
          img.dispose();
          return null;
        }
        _backgroundDecoration[path] = img;
        while (_backgroundDecoration.length > _kBackgroundDecorationCacheMax) {
          _backgroundDecoration.remove(
            _backgroundDecoration.keys.first,
          ); // drop ref only
        }
        return img;
      } catch (_) {
        return null;
      }
    }

    final Future<ui.Image?> pending = load();
    _backgroundDecorationLoading[path] = pending;
    try {
      return await pending;
    } finally {
      _backgroundDecorationLoading.remove(path);
    }
  }

  /// provider 按路径复用（completer 由官方全局缓存持有，我们不留流）。
  final Map<String, EpubImageProvider> _providers =
      <String, EpubImageProvider>{};

  /// 本实例的官方 provider：读字节绑在 [_book]（跨 relayout 复用），
  /// 键 = 书 epoch + 路径（EpubBook.imageEpoch，单调、不碰撞）。
  EpubImageProvider imageProviderFor(String path) {
    final EpubBookSource root = _resourceRoot;
    return root._providers.putIfAbsent(
      path,
      () => EpubImageProvider(
        epoch: root._book.imageEpoch,
        path: path,
        maxDecodeWidth: _kInlineDecodeWidth,
        read: (String p) =>
            p.startsWith('data:') ? _decodeDataUri(p) : root._book.readFile(p),
      ),
    );
  }

  /// 插图查看器（原分辨率）用的**字节**入口：只读，不改任何现有行为。
  ///
  /// 为什么不给查看器一个 maxDecodeWidth 更大的 [EpubImageProvider]：它的
  /// ImageCache 键是「书 epoch + 路径」，1600px 那份已经占住同一个键 —— 再要
  /// 一份 4096 只会拿到缓存里的降采样图（键撞了，上限根本没参与）。字节交给
  /// 调用方自己解码（MemoryImage），原图像素才真的到手。
  Uint8List? imageBytes(String path) => _resourceRoot._readImageBytes(path);

  /// Diagnostics/tests: animated GIF resources decoded on demand for pages
  /// that were rendered (not a count of GIF ImageItems in the book).
  int get debugAnimatingGifCount => _resourceRoot._gifAnimations.length;
  int get debugAnimatingGifFrameBytes =>
      _resourceRoot._gifAnimations.values.fold<int>(
    0,
    (int sum, GifAnimation a) => sum +
        a.frames.fold<int>(
          0,
          (int s, ui.Image f) => s + f.width * f.height * 4,
        ),
  );

  /// 取一张块级图进解码池（[bucket] = 解码宽度，见 [decodeWidthFor]）。
  ///
  /// bucket = 0 表示调用方没给缩放档：按旧的 1600 上限解一张，老行为不变。
  /// 给了桶就按桶解 —— 同一张图不同桶各一份，zoom 变化只解新桶，不整池清空。
  Future<ui.Image?> ensureBlockImage(String path, {int bucket = 0}) async {
    final EpubBookSource root = _resourceRoot;
    if (root._disposed) return null;
    final int b = bucket > 0 ? bucket : _kLegacyDecodeWidth;
    return root._blockPool.load(
      epoch: root._book.imageEpoch,
      bucket: b,
      path: path,
      read: root._readImageBytes,
      warn: root._noteImage,
    );
  }

  /// 图片字节的来源：data: 内联图就地解码，其余按需从 zip 取。
  ///
  /// 排版完成后 zip 已经放掉（[EpubBook.releaseArchive]），这条路就退化成
  /// 「打开文件、读一条、立刻关掉」—— 探针 [epub zip] reopen 打的就是它。
  Uint8List? _readImageBytes(String path) =>
      path.startsWith('data:') ? _decodeDataUri(path) : _book.readFile(path);

  /// 行内图的 imageLoader（异步一帧无妨：排版期调用、数量小、KB 级）。
  Future<ui.Image?> _loadImageInline(String path) async {
    if (_disposed) return null;
    final ui.Image? cached = _inline[path];
    if (cached != null) return cached;
    final ImageStream stream = imageProviderFor(path)
        .resolve(ImageConfiguration.empty);
    final Completer<ui.Image?> got = Completer<ui.Image?>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        final ui.Image mine = info.image.clone();
        info.dispose();
        stream.removeListener(listener);
        // The source stays owned by this book instance; don't let the global
        // ImageCache retain an extra reference and fill up with duplicate pages.
        imageProviderFor(path).evict();
        if (!got.isCompleted) got.complete(mine);
      },
      onError: (Object e, StackTrace? s) {
        stream.removeListener(listener);
        _noteImage('行内图解码失败：$path（$e）');
        if (!got.isCompleted) got.complete(null);
      },
    );
    stream.addListener(listener);
    final ui.Image? img = await got.future;
    if (img == null) return null;
    if (_disposed) {
      img.dispose();
      return null;
    }
    _inline[path] = img; // 不 dispose（见字段注释）；随本实例整体退场。
    return img;
  }

  /// 只读文件头拿自然尺寸（排版期，零像素分配、零解码排队）。
  Future<(double, double)?> _loadImageSize(String path) async {
    final bytes = path.startsWith('data:')
        ? _decodeDataUri(path)
        : _book.readFile(path);
    if (bytes == null) {
      _noteImage('取不到数据：$path');
      return null;
    }
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        // 与 _loadImageSize 的旧兜底同语义：拿不到尺寸（web 抛）→ 按原图解，
        // 尺寸未知就返回 null 走 MissingImageItem —— 但桌面端恒可读。
        final double w = descriptor.width.toDouble(),
            h = descriptor.height.toDouble();
        return (w > 0 && h > 0) ? (w, h) : null;
      } finally {
        descriptor.dispose();
      }
    } catch (e) {
      _noteImage('取尺寸失败：$path（$e）');
      return null;
    }
  }

  /// 把这一页要用的块级图按各自的桶取进解码池（render 前调，Picture 录进前
  /// 图必在场）。[buckets] 与 items 里 ImageItem 的解码桶同序（[render] 算好的）。
  Future<void> prefetchImages(
    List<PageItem> items, {
    List<int>? buckets,
  }) async {
    final EpubBookSource root = _resourceRoot;
    if (root._disposed) return;
    var i = 0;
    for (final it in items.whereType<ImageItem>()) {
      if (_disposed || root._disposed) return;
      final int b = (buckets != null && i < buckets.length) ? buckets[i] : 0;
      i++;
      await root.ensureBlockImage(it.path, bucket: b);
    }
  }

  /// 绘制期的同步解析器：给了桶就取池里那一份，不给就取池里最大的那份
  /// （截图/导出那条路只传 path，见 hybrid_main 的 _capturePngForEpub）。
  ui.Image? blockImageOf(String path, [int bucket = 0]) {
    final EpubBookSource root = _resourceRoot;
    return bucket > 0
        ? root._blockPool.peek(
            epoch: root._book.imageEpoch,
            bucket: bucket,
            path: path,
          )
        : root._blockPool.peekLargest(path);
  }

  /// 图片链路里「掉了但没崩」的记录（取不到数据、解不出来）。
  final List<String> imageWarnings = [];

  /// 章节解析里掉的记录（SVG 光栅化不了、图片路径找不到…）。
  final List<String> chapterWarnings = [];

  /// 书能读，但有些地方读不干净 —— 交给顶栏那个角标显示。
  ///
  /// 两条链路分开收集是因为它们发生的时间不一样（解析时 vs 解码时），但对
  /// 读者来说都是「这本书有东西没显示出来」，所以在这里合起来给。
  @override
  List<String> get warnings =>
      _origin?.warnings ?? <String>[...chapterWarnings, ...imageWarnings];

  bool _disposed = false;
  bool _outlineBuilt = false;
  List<TocEntry> _outline = const [];

  /// 打开一本 EPUB。
  ///
  /// [colors] 由 UI 层按当前主题传入 —— 排版层不认识主题，但文字颜色必须
  /// 在排版时就定下来（TextPainter 会把它烘进线段里）。
  /// 所以**切换主题需要重新排版**，见 [relayout]。
  static Future<EpubBookSource> openData(
    Uint8List bytes, {
    required LayoutColors colors,
    EbookTypo? typo,
    PageSize? paper,
    String? fontFamily,
    List<String>? fontFamilyFallback,
  }) async {
    final book = parseEpub(bytes);
    book.fontRegistry.loader ??= _loadEpubFontFamily;
    final base = typo ?? EbookTypo.forLanguage(book.metadata.language);
    // 字体族名与系统回落链从外面带进来（自带 CJK 字体 + 多语言链）。排版层
    // 自己挑不到它们 —— 这里自建 TextPainter，不经过 ThemeData 的字体回落链。
    final typo2 = base.copyWith(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      fonts: book.fontRegistry,
    );
    return EpubBookSource._(book, typo2, colors, paper ?? PageSize.ebook);
  }

  /// 从**磁盘路径**打开：zip 全程不常驻。
  ///
  /// 排版时按偏移懒读（不复制整本），排完 [EpubBook.releaseArchive] 放掉句柄；
  /// 之后要图片字节就「重开 → 读一条 → 关掉」，一次几毫秒，不占驻留。
  /// 只有真的有稳定路径的书走这条路（素材包里的样书没有路径，见 openData）。
  static Future<EpubBookSource> openPath(
    String path, {
    required LayoutColors colors,
    EbookTypo? typo,
    PageSize? paper,
    String? fontFamily,
    List<String>? fontFamilyFallback,
  }) async {
    final book = parseEpubFile(path);
    book.fontRegistry.loader ??= _loadEpubFontFamily;
    final base = typo ?? EbookTypo.forLanguage(book.metadata.language);
    final typo2 = base.copyWith(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      fonts: book.fontRegistry,
    );
    return EpubBookSource._(book, typo2, colors, paper ?? PageSize.ebook);
  }

  /// 把整本书排完。载入后调用一次。
  ///
  /// 之所以做成显式的一步而不是塞进 openData：调用方需要知道「什么时候可以
  /// 显示进度」和「什么时候排完了」。一开始就全排完是对的 —— 阅读器要立刻
  /// 知道总页数（进度条、目录、跳转都要），惰性排版会让页码在半途中变化。
  Future<void> layoutAll({
    void Function(int done, int total)? onProgress,
  }) async {
    // 只排 linear 章节。非线性的（如附录、弹窗内容）不该进正文页码。
    final items = _book.linearSpine;
    var done = 0;
    final List<_ChapterProbe> probes = <_ChapterProbe>[];
    final Stopwatch allTimer = Stopwatch()..start();
    for (var i = 0; i < items.length; i++) {
      if (_disposed) return;
      final _ChapterProbe pr = _ChapterProbe(i);
      await _layoutChapter(i, pr);
      probes.add(pr);
      if (pr.totalMs >= 50) {
        Log.instance.info(
          'perf',
          'EPUB-LAYOUT ch=' +
              pr.ch.toString() +
              ' ms=' +
              pr.totalMs.toString() +
              ' read=' +
              pr.readMs.toString() +
              ' decode=' +
              pr.decodeMs.toString() +
              ' parse=' +
              pr.parseMs.toString() +
              ' layout=' +
              pr.layoutMs.toString() +
              ' append=' +
              pr.appendMs.toString() +
              ' pages=' +
              pr.pages.toString() +
              ' items=' +
              pr.items.toString() +
              ' cumPages=' +
              _pageIndex.length.toString(),
        );
      }
      done++;
      onProgress?.call(done, items.length);
      // 每章让一次事件循环。不给的话一本 300 章的书会把界面冻住好几秒，
      // 用户看到的是「点了没反应」然后突然全部出现。
      await Future<void>.delayed(Duration.zero);
    }
    if (probes.isNotEmpty) {
      int sum(int Function(_ChapterProbe) f) =>
          probes.fold<int>(0, (int a, _ChapterProbe p) => a + f(p));
      final List<_ChapterProbe> worst = List<_ChapterProbe>.of(probes)
        ..sort((_ChapterProbe a, _ChapterProbe b) => b.totalMs - a.totalMs);
      final String top = worst
          .take(5)
          .map(
            (_ChapterProbe p) =>
                'ch' + p.ch.toString() + ':' + p.totalMs.toString(),
          )
          .join(',');
      Log.instance.info(
        'perf',
        'EPUB-LAYOUT-SUM chapters=' +
            probes.length.toString() +
            ' sumMs=' +
            allTimer.elapsedMilliseconds.toString() +
            ' read=' +
            sum((_ChapterProbe p) => p.readMs).toString() +
            ' decode=' +
            sum((_ChapterProbe p) => p.decodeMs).toString() +
            ' parse=' +
            sum((_ChapterProbe p) => p.parseMs).toString() +
            ' layout=' +
            sum((_ChapterProbe p) => p.layoutMs).toString() +
            ' append=' +
            sum((_ChapterProbe p) => p.appendMs).toString() +
            ' pages=' +
            sum((_ChapterProbe p) => p.pages).toString() +
            ' items=' +
            sum((_ChapterProbe p) => p.items).toString() +
            ' slowest=' +
            top,
      );
    }
    // 排完版就把 zip 与解压副本放掉：正文已经变成页表，图片之后按需从文件
    // 重开取（探针 [epub zip] release / reopen 各打一行）。
    _book.releaseArchive();
  }

  /// 只排前 [count] 章。
  ///
  /// 详情窗的缩略图只画第 0 页，为它把整本排完纯属浪费：一本 300 章的书
  /// 要好几秒，而一张缩略图一秒都不该等。排完前 [count] 章之后 [pageCount]
  /// 会是个偏小的数 —— 这是预期的，缩略图不关心总页数。
  Future<void> layoutPrefix({int count = 1}) async {
    final int total = _book.linearSpine.length;
    final int n = count.clamp(1, total == 0 ? 1 : total);
    for (var i = 0; i < n; i++) {
      if (_disposed) return;
      await _layoutChapter(i);
    }
    // 与 layoutAll 同一条判据：这一批排完就放 zip。之后再要读章节/图片字节，
    // EpubBook.readFile 会按路径重开、读完即弃。
    _book.releaseArchive();
  }

  /// 只换配色、**不重新排版**：把已排好的每一页原地换色。
  ///
  /// 什么时候能用：字号 / 行高 / 纸尺寸都没变，只有颜色变（深浅主题切换就是
  /// 这一种）。此时页切分结果与原来完全一致，重排等于把 786 页的断行测量全部
  /// 重跑一遍 —— 用户实测「切主题要一秒」就是这么来的。
  ///
  /// 什么时候不能用：字号档变了（行高变 ⟹ 断行变 ⟹ 页数变）。调用方自己判断，
  /// 这里不做检测（检测要存一份排版参数快照，代价比收益大）。
  ///
  /// 返回新实例，旧实例原样不动（屏幕上可能还在画它）。
  EpubBookSource recolorOnly(LayoutColors colors) {
    final EpubBookSource next = EpubBookSource.reflowWith(
      _book,
      colors: colors,
      typo: _typo,
      paper: _paper,
    );
    // 页表与章槽直接复制：切分没变。
    next._pageIndex.addAll(_pageIndex);
    for (final _ChapterSlot s in _slots) {
      next._slots.add(
        _ChapterSlot(
          chapterIndex: s.chapterIndex,
          firstPage: s.firstPage,
          layout: ChapterLayout(
            pages: <LaidOutPage>[
              for (final LaidOutPage p in s.layout.pages)
                recolorLaidOutPage(p, colors),
            ],
            anchorPages: s.layout.anchorPages,
            headingPages: s.layout.headingPages,
            // 片段索引表必须一起搬：blockFragments 是笔记自愈的唯一入口。
            // 漏搬则换主题后所有标记 RESOLVE-NOFRAG 退回归位（实测 14→0）。
            blockFragments: s.layout.blockFragments,
          ),
        ),
      );
    }
    // 池归属改登记到**新实例**：withColors 派生的 item 沿用了旧 poolOwner，

    // 于是 disposeOld() 摘旧实例条目时会把**新实例正在用的 painter 一起摘掉**

    // —— 换色后头一帧整页没有排版好的段落，画出来就是空白/骨架条（用户报的

    // 「反色失败的文字页」里那一批）。重新登记后两条链各自独立回收。

    for (final _ChapterSlot s in next._slots) {
      for (final LaidOutPage p in s.layout.pages) {
        for (final PageItem it in p.items) {
          if (it is TextItem) it.poolOwner = next;
        }
      }
    }

    next._laidOut.addAll(_laidOut);
    next._outline = _outline;
    next._outlineBuilt = _outlineBuilt;

    return next;
  }

  /// Per-page content revision. Ordinary sources have no writable page seam;
  /// a derived view consults [revision] so only that page re-derives.
  int pageRevision(int page) => _revisionOf?.call(page) ?? 0;

  /// Deferred, non-disk view of this source's pages. [derive] receives the
  /// original page and this view as `owner` (for pooled text ownership);
  /// images, providers and the source layout remain shared and untouched.
  EpubBookSource derivePageView(
    LaidOutPage Function(int page, LaidOutPage original, Object owner) derive,
    int Function(int page) revision,
  ) {
    if (_disposed) throw StateError('EpubBookSource 已释放');
    return EpubBookSource._derived(this, derive, revision);
  }

  /// 用新的排版规格 / 配色重排整本。
  ///
  /// 改字号或切深浅色后必须走这里：文字颜色在排版时就被烘进了 TextPainter，
  /// 事后改画布颜色是改不动的。重排会丢弃已有页表，[onProgress] 用于让界面
  /// 显示「正在重新排版」而不是假装卡死。
  ///
  /// 注意：页码会变。调用方应当在重排前后用 [BookLocator] 而不是页码来
  /// 记住位置 —— 这也是 book_locator.dart 存在的理由。
  Future<void> relayout({
    EbookTypo? typo,
    LayoutColors? colors,
    void Function(int done, int total)? onProgress,
  }) async {
    if (_disposed) return;
    if (typo != null) _typo = typo;
    if (colors != null) _colors = colors;

    // 页表、章槽、锚点全部作废，但**图片缓存留着**（官方 ImageCache 是进程级的，重排天然命中） —— 解码一次就够了，
    // 重排时重新解码整本书的图会慢到无法接受。
    // 重排 = 旧段落全部作废：先摘本实例在池里的条目，再排新的。
    _layoutRevision++;
    final int purged = painterPoolPurge(this);
    debugPrint('[epub] relayout seq=$layoutSeq purged_painters=$purged');
    _pageIndex.clear();
    _slots.clear();
    _laidOut.clear();
    _laying.clear();
    _outlineBuilt = false;
    _outline = const [];
    // 警告也要重来一遍。解码失败的图不进引用表，重排时会再失败一次，
    // 不清的话每切一次主题 / 改一次字号，角标上的数字就往上翻一倍。
    chapterWarnings.clear();
    imageWarnings.clear();

    await layoutAll(onProgress: onProgress);
  }

  /// 按统一的 [BookStyle] 重排。
  ///
  /// 阅读器只认识 [BookStyle]（纸张、字号、行高、几种颜色），不认识
  /// [EbookTypo] 和 [LayoutColors] —— 那是 EPUB 自己的排版细节。这一层翻译
  /// 放在这里，界面上就永远不会出现「EPUB 专用参数」这种东西，PDF 与 EPUB
  /// 的控制项才能真的长成同一套。
  @override
  Future<void> reflow(
    BookStyle style, {
    void Function(int done, int total)? onProgress,
  }) {
    return relayout(
      typo: _typo.copyWith(
        bodySize: style.bodySize,
        lineHeight: style.lineHeight,
        fontFamily: style.fontFamily,
        fontFamilyFallback: style.fontFamilyFallback,
        honorPageBreak: style.honorPageBreak,
      ),
      colors: LayoutColors(
        text: style.text,
        muted: style.muted,
        link: style.link,
        codeBackground: style.codeBackground,
        rule: style.rule,
        quoteBar: style.quoteBar,
        paper: style.background,
      ),
      onProgress: onProgress,
    );
  }

  /// 当前排版规格。界面上的「字号」控件读它显示当前值。
  EbookTypo get typo => _origin?.typo ?? _typo;

  /// 当前配色。切主题时用它比对是否需要重排。
  LayoutColors get colors => _origin?.colors ?? _colors;

  /// [managed-image experiment] read-only image epoch for the managed store
  /// adapter. Additive getter only; existing render/decode paths unchanged.
  int get imageEpoch => _book.imageEpoch;

  /// 排版进度（0–1）。重排期间界面用它画进度。
  double get layoutProgress {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.layoutProgress;
    final total = _book.linearSpine.length;
    if (total == 0) return 1;
    return (_laidOut.length / total).clamp(0, 1);
  }

  Future<void> _layoutChapter(int chapterIndex, [_ChapterProbe? probe]) async {
    if (_laidOut.contains(chapterIndex)) return;
    final pending = _laying[chapterIndex];
    if (pending != null) return pending;

    final future = _doLayoutChapter(chapterIndex, probe);
    _laying[chapterIndex] = future;
    try {
      await future;
    } finally {
      // Map.remove 返回被删的值（这里是 void），本来就是丢弃 —— 不是漏 await。
      unawaited(_laying.remove(chapterIndex));
    }
  }

  Future<void> _doLayoutChapter(
    int chapterIndex, [
    _ChapterProbe? probe,
  ]) async {
    final Stopwatch sw = Stopwatch()..start();
    int mark() {
      final int ms = sw.elapsedMilliseconds;
      sw.reset();
      return ms;
    }

    final items = _book.linearSpine;
    if (chapterIndex < 0 || chapterIndex >= items.length) return;

    final spineItem = items[chapterIndex];
    final manifestItem = spineItem.item;
    if (manifestItem == null) {
      // spine 里指向了不存在的 idref。插一张空页占位，保证页码不塌陷。
      _appendChapter(
        chapterIndex,
        ChapterLayout(
          pages: [LaidOutPage(size: _paper, items: const [])],
          anchorPages: const {},
        ),
      );
      return;
    }

    final bytes = _book.readFile(manifestItem.fullPath);
    if (probe != null) probe.readMs += mark();
    if (bytes == null) {
      _appendChapter(
        chapterIndex,
        ChapterLayout(
          pages: [LaidOutPage(size: _paper, items: const [])],
          anchorPages: const {},
        ),
      );
      return;
    }

    final html = _decodeText(bytes);
    if (probe != null) probe.decodeMs += mark();
    final content = parseChapterHtml(
      html,
      basePath: manifestItem.fullPath,
      resolveHref: resolveHref,
      // SVG 里包着光栅图的那种封面，要读出文件才能剥壳，所以把「按路径取
      // 文本」交给内容层 —— 它自己不该碰 zip。
      readText: (path) {
        final b = _book.readFile(path);
        return b == null ? null : _decodeText(b);
      },
    );
    // 按实际排版用途注册：从本章解析后保留的可见 Block/TextRun（含表格各格）收集作者栈与
    // 最终字重/斜体，只注册被至少一个真实需求选中的字面；样式表声明了却没人用的字面不读。
    // 必须仍在任何 TextPainter 布局之前完成。正常开书 layoutAll 会排完整本，所以各章真实
    // 用到的字体仍都会在首次开书期间加载；不是滚动到哪章才按章懒加载。
    await _book.fontRegistry.register(
      content.fontFaces,
      readBytes: _book.readFile,
      usedBy: collectEpubFontUsages(content, _typo),
    );
    if (probe != null) probe.parseMs += mark();
    if (content.warnings.isNotEmpty) {
      chapterWarnings.addAll(content.warnings);
      for (final w in content.warnings) {
        debugPrint('[epub chapter] ${manifestItem.fullPath}: $w');
      }
    }

    final layout = await layoutChapter(
      content: content,
      paper: _paper,
      typo: _typo,
      colors: _colors,
      imageLoader: _loadImageInline,
      // 块级图排版期只读文件头（零解码）；行内图走官方缓存。
      sizeLoader: _loadImageSize,
      // 段落池治理键：本实例是这些段落的主人（dispose/relayout 精准清）。
      poolOwner: this,
      pageBackgroundLoader: _loadPageBackground,
      // Border-image tiles borrow the same small independent decoration LRU (page backgrounds
      // and border images share the count-bounded cache, never the body-image pools).
      borderImageLoader: _loadPageBackground,
      // An opening source has not been published to the reader. Keep reflow
      // scheduling unchanged while allowing cold-open input between blocks.
      yieldToUi: _layoutRevision == 0,
    );

    if (probe != null) {
      probe.layoutMs += mark();
      probe.pages = layout.pages.length;
      int items = 0;
      for (final LaidOutPage p in layout.pages) {
        items += p.items.length;
      }
      probe.items = items;
    }
    final Stopwatch appendSw = Stopwatch()..start();
    _appendChapter(chapterIndex, layout);
    if (probe != null) {
      probe.appendMs += appendSw.elapsedMilliseconds;
      probe.totalMs =
          probe.readMs +
          probe.decodeMs +
          probe.parseMs +
          probe.layoutMs +
          probe.appendMs;
    }
  }

  void _appendChapter(int chapterIndex, ChapterLayout layout) {
    final firstPage = _pageIndex.length;
    _slots.add(
      _ChapterSlot(
        chapterIndex: chapterIndex,
        firstPage: firstPage,
        layout: layout,
      ),
    );
    for (var i = 0; i < layout.pages.length; i++) {
      _pageIndex.add((chapter: chapterIndex, pageInChapter: i));
    }
    _laidOut.add(chapterIndex);
  }

  /// EPUB 规范要求 UTF-8，但老书里有 GBK/Big5 的。
  ///
  /// 判断方式：先声明成 UTF-8 解，如果出现替换字符（U+FFFD）就说明解错了，
  /// 再用 latin1 兜底试一次 —— 这里不引入完整的编码嗅探库，够用就行。
  String _decodeText(Uint8List bytes) {
    // BOM
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return String.fromCharCodes(bytes.sublist(3));
    }
    // 注意：这里用 codeUnits 长度判断是否「有内容」，空文件直接给空串。
    if (bytes.isEmpty) return '';

    // 先在字节层找 XML 声明里的 encoding。
    final head = String.fromCharCodes(bytes.take(200));
    final m = RegExp(
      r'encoding\s*=\s*["'
      "'"
      r']([-\w]+)',
    ).firstMatch(head);
    final declared = m?.group(1)?.toLowerCase();
    if (declared != null && declared != 'utf-8' && declared != 'utf8') {
      // 非 UTF-8 声明。Dart 没有内置的 GBK 解码器，退回逐字节映射，
      // 至少不会抛出异常；真正的多编码支持等接入 charset 库再说。
      return String.fromCharCodes(bytes);
    }

    final decoded = _tryUtf8(bytes);
    if (decoded != null) return decoded;

    // 声明是 UTF-8 却解不出来 —— 有些老书就是这么写的。
    return String.fromCharCodes(bytes);
  }

  static String? _tryUtf8(Uint8List bytes) {
    try {
      return const Utf8Decoder(allowMalformed: false).convert(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 解码 `data:image/png;base64,…`；非 base64 的（`data:…,%xx`）也认。
  static Uint8List? _decodeDataUri(String uri) {
    final comma = uri.indexOf(',');
    if (comma < 0) return null;
    final meta = uri.substring(5, comma); // 跳过 'data:'
    final payload = uri.substring(comma + 1);
    try {
      if (meta.endsWith(';base64')) return base64Decode(payload);
      return Uint8List.fromList(Uri.decodeComponent(payload).codeUnits);
    } catch (_) {
      return null;
    }
  }

  void _noteImage(String message) {
    imageWarnings.add(message);
    debugPrint('[epub image] $message');
  }

  // ── BookSource ─────────────────────────────────────────────────────

  @override
  String get title => _book.metadata.title;

  @override
  String get author => _book.metadata.author;

  @override
  String? get language => _language ??= _book.metadata.language;

  @override
  int get pageCount =>
      _origin?.pageCount ?? (_pageIndex.isEmpty ? 1 : _pageIndex.length);

  @override
  PageSize pageSizeAt(int page) => _origin?.pageSizeAt(page) ?? _paper;

  @override
  bool isReady(int page) => _origin?.isReady(page) ?? _laidsOut(page);

  bool _laidsOut(int page) {
    if (page < 0 || page >= _pageIndex.length) return false;
    final slot = _pageIndex[page];
    final s = _slots.where((x) => x.chapterIndex == slot.chapter).firstOrNull;
    return s != null && slot.pageInChapter < s.pageCount;
  }

  /// 「章文件 → 章首页 / 章内锚点」索引。目录与正文链接必须共用这一份换算。
  ///
  /// 每次现算而不是缓存：缓存要在排版推进、重排、换书的每个入口失效，
  /// 漏一处的表现是「跳转落到旧页号」——比省下的这点分配贵得多。
  /// 锚点所在块的**纯文本**（注释浮窗的正文）。
  ///
  /// 排版时已抄进 `ChapterLayout.anchorNoteTexts` —— 不在消费端现取，
  /// 因为排版会把块切成多片，那时 `runs` 只剩最后一片，取到的文字是残缺的。
  String anchorNoteTextOf(String chapterPath, String anchorId) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.anchorNoteTextOf(chapterPath, anchorId);
    for (final _ChapterSlot s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null || item.fullPath != chapterPath) continue;
      return s.layout.anchorNoteTexts[anchorId] ?? '';
    }
    return '';
  }

  /// 锚点所在块引用的**图片路径**（图注浮窗要显示图）。空串 = 没有图。
  String anchorNoteImageOf(String chapterPath, String anchorId) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.anchorNoteImageOf(chapterPath, anchorId);
    for (final _ChapterSlot s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null || item.fullPath != chapterPath) continue;
      final String hit = s.layout.anchorNoteImages[anchorId] ?? '';
      // **探针：查不到时把两边的键都打出来**（用户 2026-11-21：「表、图依旧不
      // 显示。重新排查」）。
      if (hit.isEmpty) {
        Log.instance.warn(
          'link',
          'NOTE-IMG-MISS path=' +
              chapterPath +
              ' frag=' +
              anchorId +
              ' keys=' +
              s.layout.anchorNoteImages.keys.take(8).toString(),
        );
      }
      return hit;
    }
    Log.instance.warn(
      'link',
      'NOTE-IMG-NOSLOT path=' +
          chapterPath +
          ' frag=' +
          anchorId +
          ' slots=' +
          _slots.length.toString(),
    );
    return '';
  }

  /// **item 内纵向位置 → 字符偏移**（插入图记锚点用）。
  ///
  /// 用户 2026-11-25：「插入图自愈 现在又失败了，看日志」。
  ///
  /// 用 `TextPainter.getPositionForOffset` 问「这一点是第几个字符」——
  /// 与选区/锚点同一条判据（都是排版层算出来的，不另写一套）。
  /// 越界/空文本返回 null。
  int? _charOffsetAt(TextItem it, double dx, double dy) {
    try {
      TextPaintFragment? piece;
      for (final TextPaintFragment f in it.paintFragments) {
        if (dy >= f.dy && dy < f.dy + f.painter.height) {
          piece = f;
          break;
        }
      }
      if (piece == null) {
        // 点在段落下/上方的空白：取纵向最近的一片，而不是永远取首行。
        double best = double.infinity;
        for (final TextPaintFragment f in it.paintFragments) {
          final double mid = f.dy + f.painter.height / 2;
          final double d = (dy - mid).abs();
          if (d < best) {
            best = d;
            piece = f;
          }
        }
      }
      if (piece == null) return null;
      final TextPainter p = piece.painter;
      if (p.plainText.isEmpty) return null;
      final Offset at = Offset(
        (dx - piece.dx).clamp(0.0, math.max(0.0, p.width)),
        (dy - piece.dy).clamp(0.0, math.max(0.0, p.height)),
      );
      final int off = p.getPositionForOffset(at).offset.clamp(0, piece.length);
      return (piece.start + off).clamp(0, it.text.length);
    } catch (_) {
      return null;
    }
  }

  /// **按页 + 纵向位置反查最近的文字锚点**（插入图片时记锚点用）。
  ///
  /// 用户 2026-11-25：「插入图片自愈也可以做」。
  ///
  /// 返回 `(href, blockIndex, charOffset)`：该页上**最接近 [paperY] 的那一行**
  /// 所属块的起点。查不到返回 null（调用方不记锚点 ⟹ 该图不自愈，不破坏数据）。
  /// [paperX] / [paperY] 是**要落锚的那一点**（插入图片传左上角）。
  ({String href, int blockIndex, int charOffset, double lineTop})?
  anchorAtPoint(int page, double paperX, double paperY) {
    final LaidOutPage? laid = laidOutAt(page);
    if (laid == null) return null;
    final int? ch = chapterOfPage(page);
    if (ch == null) return null;
    final item = _book.linearSpine[ch].item;
    if (item == null) return null;
    // 找**纵向区间包含落点**的那个文字块（内容区坐标 = 纸张 - 页边距）。
    //
    // 用户 2026-11-25：「插入图片笔记自愈失败，点击该笔记跳转错误」。
    //
    // 早先用「离块起点最近」：`d = (it.y - y).abs()`。但 `it.y` 是块**在这一页**
    // 的起始 y —— 块从上一页续排过来时 `it.y` 接近 0，而落点 y 可能很大 ⟹
    // 距离算出来很大 ⟹ 选到页顶那个块（不是落点所在块）⟹ 锚点记错 ⟹ 自愈
    // 把图挪到别的章（日志实证：`page=12->4`，锚点指向 text00001 的块 20）。
    //
    // 现在：用 `[it.y, it.y + it.height]` 区间判命中；落点不在任何块内时，
    // 退回「区间距离最近」（不是起点距离）。
    final double y = paperY - laid.contentOrigin.dy;
    double? lineTop;
    int? bestBlock;
    double bestD = double.infinity;
    for (final PageItem it in laid.items) {
      if (it is! TextItem) continue;
      final double top = it.y;
      final double bottom = it.y + it.height;
      // 区间内 ⟹ 直接命中（距离 0）。
      final double d = (y >= top && y <= bottom)
          ? 0.0
          : (y < top ? top - y : y - bottom);
      if (d < bestD) {
        bestD = d;
        bestBlock = it.blockIndex;
      }
    }
    if (bestBlock == null) return null;
    // **charOffset 必须是「块内偏移」，不能写 0**（用户 2026-11-25：「插入图片
    // 笔记自愈失败，点击该笔记跳转错误」）。
    //
    // 日志实证：`HEAL-INS page=12->4` —— 图插在第 12 页，自愈却把它挪到第 4 页。
    // 根因：`charOffset: 0` ⟹ `pickFragment` 取「最后一个 start <= 0」的片段 ⟹
    // 永远是**块的第一页**。块跨多页时，图就被拉回块首。
    //
    // 正确做法：取**当前页对应的那个片段**的 `start`（块内偏移）。
    final ({int firstPage, ChapterLayout layout})? slot = chapterSlotOf(ch);
    if (slot == null) return null;
    final int pageInChapter = page - slot.firstPage;
    int charOffset = 0;
    final List<({int page, int start, int itemIndex})>? frags =
        slot.layout.blockFragments[bestBlock];
    if (frags != null) {
      for (final f in frags) {
        if (f.page <= pageInChapter) charOffset = f.start;
      }
    }
    // **再按落点在这一页的纵向位置，推进到块内对应的字符**（用户 2026-11-25：
    // 「插入图自愈 现在又失败了，看日志」）。
    //
    // 日志实证：`ANCHOR-AT page=9 paperY=420.9 blk=6 charOff=0` ⟹ 自愈把图放到
    // 块首行（`topY=192.4`），而原图在 `paperY=420.9` ⟹ 偏差 228pt。
    //
    // 根因：`charOffset` 只取片段 `start`（块首），没算落点在块内第几行。
    // 现在：在该页的 `TextItem` 上按 `y` 反查行，再取该行的字符偏移。
    for (final PageItem it in laid.items) {
      if (it is! TextItem || it.blockIndex != bestBlock) continue;
      // 该 item 在这一页的块内起点。
      int itemStart = charOffset;
      for (final f
          in frags ?? const <({int page, int start, int itemIndex})>[]) {
        if (f.page == pageInChapter) {
          itemStart = f.start;
          break;
        }
      }
      final int? inner = _charOffsetAt(it, paperX - it.x, y - it.y);
      // **探针**：`_charOffsetAtY` 的输入输出（用户 2026-11-25：「锚点不是一直
      // 都没变过吗？为什么越挪越偏」）。
      Log.instance.info(
        'font',
        'ANCHOR-INNER blk=' +
            bestBlock.toString() +
            ' itY=' +
            it.y.toStringAsFixed(1) +
            ' itH=' +
            it.height.toStringAsFixed(1) +
            ' paperYinContent=' +
            y.toStringAsFixed(1) +
            ' dx=' +
            (paperX - it.x).toStringAsFixed(1) +
            ' dy=' +
            (y - it.y).toStringAsFixed(1) +
            ' painterH=' +
            it.height.toStringAsFixed(1) +
            ' len=' +
            it.text.length.toString() +
            ' itemStart=' +
            itemStart.toString() +
            ' inner=' +
            (inner?.toString() ?? 'null'),
      );
      if (inner != null) charOffset = itemStart + inner;
      // **锚点行的顶部（纸张坐标）**：自愈要用它算「相对行高的距离」
      // （用户 2026-11-25：「距离应该算相对距离，比如行高这种换算单位」）。
      final double? lt = lineTopInItem(it, inner ?? 0);
      lineTop = it.y + (lt ?? 0) + laid.contentOrigin.dy;
      break;
    }
    // **探针：记锚点时的实际值**（用户 2026-11-25：「你别瞎改，停下来好好看看
    // 哪里出问题了，推演几轮直到通了再说」）。
    Log.instance.info(
      'font',
      'ANCHOR-AT page=' +
          page.toString() +
          ' paperY=' +
          paperY.toStringAsFixed(1) +
          ' ch=' +
          ch.toString() +
          ' blk=' +
          bestBlock.toString() +
          ' pageInCh=' +
          pageInChapter.toString() +
          ' charOff=' +
          charOffset.toString() +
          ' frags=' +
          (frags?.length.toString() ?? 'null'),
    );
    return (
      href: item.fullPath,
      blockIndex: bestBlock,
      charOffset: charOffset,
      lineTop: lineTop ?? paperY,
    );
  }

  /// **按文字锚点查当前页与页内纵向位置**（插入图片重排自愈用）。
  ///
  /// 用户 2026-11-25：「插入图片自愈也可以做」。
  ///
  /// 返回 `(page, topY)`：`page` 是全局页号，`topY` 是**纸张坐标**的纵向位置
  /// （该块在该页的首行顶部）。查不到返回 null（调用方保持原样，不破坏数据）。
  ///
  /// 为什么用 `(href, blockIndex, charOffset)` 而不是页号：页号是排版的产物，
  /// 换字号/换字体后全变；块下标 + 块内字符偏移是排版无关的。
  ({int page, double topY})? anchorPositionOf(
    String chapterPath,
    int blockIndex,
    int charOffset,
  ) {
    final EpubBookSource? origin = _origin;
    if (origin != null) {
      return origin.anchorPositionOf(chapterPath, blockIndex, charOffset);
    }
    for (final _ChapterSlot s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null || item.fullPath != chapterPath) continue;
      final List<({int page, int start, int itemIndex})>? frags =
          s.layout.blockFragments[blockIndex];
      if (frags == null || frags.isEmpty) return null;
      // 取「最后一个 start <= charOffset」的片段（与 paged_mark_projection 的
      // pickFragment 同一条判据）。
      ({int page, int start, int itemIndex})? best;
      for (final f in frags) {
        if (f.start <= charOffset) best = f;
      }
      best ??= frags.first;
      final int page = s.firstPage + best.page;
      final LaidOutPage? laid = laidOutAt(page);
      if (laid == null) return null;
      // **按 `charOffset` 找那一行**，不是块首行（用户 2026-11-25：「自愈到差不多
      // 位置了，但是每次都有偏差」）。
      //
      // 日志实证：`ANCHOR-AT blk=75 charOff=191` → `ANCHOR-POS topY=491.2`，
      // 而 491.2 是**块首行**的 y ⟹ 偏差 = 191 个字符的行高。
      //
      // `lineTopInItem(item, charOffset)` 是排版层现成的「块内偏移 → 行顶」。
      double? topY;
      for (final PageItem it in laid.items) {
        if (it is! TextItem || it.blockIndex != blockIndex) continue;
        // 该 item 在这一页的块内起点（`blockFragments` 里同页同 item 的 start）。
        int itemStart = 0;
        for (final f in frags) {
          if (f.page == best.page && f.itemIndex == laid.items.indexOf(it)) {
            itemStart = f.start;
            break;
          }
        }
        final int inner = charOffset - itemStart;
        final double? lineTop = inner >= 0 ? lineTopInItem(it, inner) : null;
        topY = it.y + (lineTop ?? 0) + laid.contentOrigin.dy;
        break;
      }
      if (topY == null) return null;
      // **探针：自愈查到的实际值**（同上）。
      Log.instance.info(
        'font',
        'ANCHOR-POS href=' +
            chapterPath +
            ' blk=' +
            blockIndex.toString() +
            ' charOff=' +
            charOffset.toString() +
            ' frags=' +
            frags.length.toString() +
            ' bestPage=' +
            best.page.toString() +
            ' bestStart=' +
            best.start.toString() +
            ' -> page=' +
            page.toString() +
            ' topY=' +
            topY.toStringAsFixed(1),
      );
      return (page: page, topY: topY);
    }
    return null;
  }

  /// **图片在哪一页**（按 zip 内路径查）。null = 这本书里没有这张图。
  ///
  /// 用户 2026-11-24：「书内图自愈可以做，而且应该做」。
  ///
  /// 为什么需要它：图片笔记（`NativeImageRef`）存的是 `path`（稳定）+ `page`
  /// （会变）。重排后页号失效，靠 `path` 反查当前页才能把框画回正确位置。
  int? pageOfImagePath(String path) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.pageOfImagePath(path);
    if (path.isEmpty) return null;
    for (final _ChapterSlot s in _slots) {
      final List<LaidOutPage> pages = s.layout.pages;
      for (int i = 0; i < pages.length; i++) {
        for (final PageItem it in pages[i].items) {
          if (it is ImageItem && it.path == path) {
            return s.firstPage + i;
          }
        }
      }
    }
    return null;
  }

  /// **图片在它那一页里的矩形**（纸张坐标，含页边距）。null = 找不到。
  ///
  /// 与 [pageOfImagePath] 配对使用：重排后先查页、再查矩形，两者一起更新。
  Rect? imageRectOnPage(int page, String path) {
    final LaidOutPage? laid = laidOutAt(page);
    if (laid == null) return null;
    final Offset org = laid.contentOrigin;
    for (final PageItem it in laid.items) {
      if (it is ImageItem && it.path == path) {
        // `PageItem` 的坐标是**内容区**相对；笔记存的是**纸张**坐标。
        return Rect.fromLTWH(it.x + org.dx, it.y + org.dy, it.width, it.height);
      }
    }
    return null;
  }

  /// 锚点同 figure 分组里的**表格数据**（表格浮窗要显示它）。null = 没有。
  ///
  /// 用户 2026-11-24：「点 table 链接 ⟹ 浮窗不显示表格」。
  /// 早先 `anchorNoteTableOf` 只返回下标、且只用在探针里，从来没接到渲染。
  TableData? anchorNoteTableDataOf(String chapterPath, String anchorId) {
    final EpubBookSource? origin = _origin;
    if (origin != null) {
      return origin.anchorNoteTableDataOf(chapterPath, anchorId);
    }
    for (final _ChapterSlot s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null || item.fullPath != chapterPath) continue;
      return s.layout.anchorNoteTableData[anchorId];
    }
    return null;
  }

  /// 锚点同 figure 分组里的**表格块下标**（表格浮窗要显示它）。null = 没有。
  int? anchorNoteTableOf(String chapterPath, String anchorId) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.anchorNoteTableOf(chapterPath, anchorId);
    for (final _ChapterSlot s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null || item.fullPath != chapterPath) continue;
      return s.layout.anchorNoteTables[anchorId];
    }
    return null;
  }

  EpubJumpIndex jumpIndex() {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.jumpIndex();
    final firstPage = <String, int>{};
    final anchors = <String, Map<String, int>>{};
    final headings = <String, Map<String, int>>{};
    final headingTops = <String, Map<String, double>>{};
    final tops = <String, Map<String, double>>{};
    final dbg = <String, Map<String, String>>{};
    for (final s in _slots) {
      final item = _book.linearSpine[s.chapterIndex].item;
      if (item == null) continue;
      firstPage[item.fullPath] = s.firstPage;
      anchors[item.fullPath] = s.layout.anchorPages;
      headings[item.fullPath] = s.layout.headingPages;
      if (s.layout.headingTops.isNotEmpty) {
        headingTops[item.fullPath] = s.layout.headingTops;
      }
      // 锚点的页内纵向起点（跳转落位用，用户 2026-11-08 第 3 点）。
      if (s.layout.anchorTops.isNotEmpty) {
        tops[item.fullPath] = s.layout.anchorTops;
      }
      if (s.layout.anchorDebug.isNotEmpty) {
        dbg[item.fullPath] = s.layout.anchorDebug;
      }
    }
    return EpubJumpIndex(
      firstPage: firstPage,
      anchors: anchors,
      headings: headings,
      headingTops: headingTops,
      anchorTops: tops,
      anchorDebug: dbg,
    );
  }

  /// 第 [page] 页属于哪个章节文件 —— 正文链接解析时的「当前章」。越界返回 null。
  String? chapterPathOfPage(int page) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.chapterPathOfPage(page);
    if (page < 0 || page >= _pageIndex.length) return null;
    final int chapter = _pageIndex[page].chapter;
    if (chapter < 0 || chapter >= _book.linearSpine.length) return null;
    return _book.linearSpine[chapter].item?.fullPath;
  }

  @override
  Future<List<TocEntry>> outline() async {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.outline();
    if (_outlineBuilt) return _outline;

    final index = jumpIndex();

    final out = <TocEntry>[];
    void walk(List<EpubTocNode> nodes, int level) {
      for (final n in nodes) {
        // 一级目录就是「第几个章文件」，直接查表。
        // 二级往下常常和父节点共用同一个文件，得再往里找一层：
        //   先认 `#锚点`（准），退而用标题文字回查（实测中文书大多只有文字可用）。
        final first = index.firstPage[n.href];
        var page = first;
        if (first != null) {
          final frag = n.anchor;
          if (frag != null) {
            final within = index.anchors[n.href]?[frag];
            if (within != null) page = first + within;
          }
          if (page == first) {
            final within =
                index.headings[n.href]?[normalizeHeadingText(n.title)];
            if (within != null) page = first + within;
          }
        }
        out.add(
          TocEntry(
            title: n.title.trim().isEmpty ? '未命名章节' : n.title.trim(),
            page: page ?? (out.isEmpty ? 0 : out.last.page),
            level: level,
            targetHref: n.href,
            targetFragment: n.anchor,
            targetHeadingKey: normalizeHeadingText(n.title),
          ),
        );
        if (n.children.isNotEmpty) walk(n.children, level + 1);
      }
    }

    walk(_book.toc, 0);
    _outline = out;
    _outlineBuilt = true;
    return _outline;
  }

  /// Resolve a retained EPUB TOC href against one current layout index.
  ({int page, double? paperY})? _resolveTocTarget(
    EpubJumpIndex index,
    TocEntry entry,
  ) {
    final String? href = entry.targetHref;
    if (href == null || href.isEmpty) return null;
    final String target = entry.targetFragment == null
        ? href
        : '$href#${entry.targetFragment}';
    int? page = index.linkPage('', target);
    final double? paperY = index.linkTop('', target);
    if (page == null) return null;
    if (paperY == null && entry.targetHeadingKey != null) {
      final int? first = index.firstPage[href];
      final int? within = index.headings[href]?[entry.targetHeadingKey];
      if (first != null && within != null) {
        page = first + within;
        return (
          page: page,
          paperY: index.headingTops[href]?[entry.targetHeadingKey],
        );
      }
    }
    return (page: page, paperY: paperY);
  }

  ({int page, double? paperY})? resolveTocTarget(TocEntry entry) =>
      _resolveTocTarget(jumpIndex(), entry);

  List<({TocEntry entry, int page, double? paperY, bool resolved})>
  resolveTocEntries(Iterable<TocEntry> entries) {
    final EpubJumpIndex index = jumpIndex();
    return <({TocEntry entry, int page, double? paperY, bool resolved})>[
      for (final TocEntry entry in entries)
        (() {
          final target = _resolveTocTarget(index, entry);
          return (
            entry: entry,
            page: target?.page ?? entry.page,
            paperY: target?.paperY,
            resolved: target != null,
          );
        })(),
    ];
  }

  @override
  Future<String> textAt(int page) async {
    return laidOutAt(page)?.plainText ?? '';
  }

  /// 第 [page] 页排好版的内容。越界返回 null。
  ///
  /// 走的是和 [textAt] / [render] 同一条链：全局页表 → 章节槽 → 章内页。
  /// 抽出来是因为「文字 → 矩形」需要拿到 PageItem 级别的数据，光有纯文本不够。
  /// 某一页属于第几章（spine 序号）。越界返回 null。
  ///
  /// 创建笔记时用它把 `chapterIndex` 补进 [PagedTextHit] —— 排版层
  /// （`pagedHitTest`）只认识「一页」，不知道章。
  int? chapterOfPage(int page) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.chapterOfPage(page);
    if (page < 0 || page >= _pageIndex.length) return null;
    return _pageIndex[page].chapter;
  }

  /// 某一章的排版槽：`firstPage`（本章第一页在全书页表里的序号）+ 排版结果。
  ///
  /// 重排后自愈要用它：`layout.blockFragments[块下标]` 给出「这个块现在在哪几页」，
  /// 而那里的页号是**章内**的，必须加 `firstPage` 才是全书页号。
  ({int firstPage, ChapterLayout layout})? chapterSlotOf(int chapter) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return origin.chapterSlotOf(chapter);
    final _ChapterSlot? s = _slots
        .where((_ChapterSlot x) => x.chapterIndex == chapter)
        .firstOrNull;
    return s == null ? null : (firstPage: s.firstPage, layout: s.layout);
  }

  LaidOutPage? laidOutAt(int page) {
    final EpubBookSource? origin = _origin;
    if (origin != null) return _derivedPageAt(page)?.page;
    return _originalLaidOutAt(page);
  }

  LaidOutPage? _originalLaidOutAt(int page) {
    if (page < 0 || page >= _pageIndex.length) return null;
    final slot = _pageIndex[page];
    final chapter = _slots
        .where((s) => s.chapterIndex == slot.chapter)
        .firstOrNull;
    if (chapter == null) return null;
    final pages = chapter.layout.pages;
    if (slot.pageInChapter < 0 || slot.pageInChapter >= pages.length)
      return null;
    return pages[slot.pageInChapter];
  }

  _DerivedPageEntry? _derivedPageAt(int page) {
    final EpubBookSource? origin = _origin;
    if (origin == null || _disposed) return null;
    final LaidOutPage? original = origin.laidOutAt(page);
    if (original == null) return null;
    final int revision = _revisionOf!(page);
    final _DerivedPageEntry? hit = _derivedPages[page];
    if (hit != null &&
        hit.revision == revision &&
        identical(hit.original, original)) {
      return hit;
    }
    final LaidOutPage derived = _derivePage!(page, original, this);
    final _DerivedPageEntry entry = _DerivedPageEntry(
      revision: revision,
      original: original,
      page: derived,
    );
    _derivedPages[page] = entry;
    return entry;
  }

  @override
  Future<List<ui.Rect>> rectsForTextOn(int page, String text) async {
    final p = laidOutAt(page);
    if (p == null || text.isEmpty) return const <ui.Rect>[];
    return rectsForText(p, text);
  }

  @override
  Future<PageContent> render(RenderRequest request) async {
    if (_disposed) throw StateError('EpubBookSource 已释放');
    final EpubBookSource? origin = _origin;
    final _DerivedPageEntry? derived =
        origin == null ? null : _derivedPageAt(request.page);
    final LaidOutPage? laidOut = origin == null
        ? _originalLaidOutAt(request.page)
        : derived?.page;
    final int? derivedRevision = derived?.revision;
    final PageSize size = origin == null
        ? pageSizeAt(request.page)
        : (laidOut?.size ?? pageSizeAt(request.page));

    // 解码宽度桶：request.scale 已经是 zoom × dpr（PagedPageView 算好的），
    // 所以显示像素宽 = 排版宽 × scale，这里的 dpr 传 1.0 —— 别乘第二遍。
    final List<int> buckets = laidOut == null
        ? const <int>[]
        : _bucketsFor(laidOut.items, request.scale);

    // 画之前把这一页的块级图按桶取进池 —— Picture 录进前图必在场；段落同理
    // 预热（render 是异步阶段，绘制帧只剩池内命中）。
    if (laidOut != null) {
      await prefetchImages(laidOut.items, buckets: buckets);
      if (_disposed) throw StateError('EpubBookSource 已释放');
      for (final it in laidOut.items) {
        if (it is TextItem) painterFor(it);
      }
    }

    // 矢量页：绘制指令按 point 坐标，由调用方缩放到当前 zoom。这就是 EPUB 比
    // 位图清晰的原因 —— 放大时重新描边，没有像素插值；图按桶解码，跨桶后由
    // Picture 缓存的 tag 触发重录（见 EpubVectorPage）。
    final List<NativeSceneMotion> motions = laidOut == null
        ? const <NativeSceneMotion>[]
        : nativeSceneMotionsFor(laidOut);
    final List<GifPageOverlay> gifOverlays =
        laidOut == null || !request.animateGif
        ? const <GifPageOverlay>[]
        : await gifOverlaysFor(laidOut, buckets);
    final String bucketsTag = buckets.join('/');
    final String? tagOverride;
    if (origin == null) {
      // Original rendering semantics: empty text tag stays empty.
      tagOverride = gifOverlays.isEmpty ? null : '${bucketsTag}|gif';
    } else {
      // A derived view must never collide with the source page or with a
      // previous revision of this page. Unchanged pages keep their tag.
      final String derivedTag =
          'view=$layoutSeq|rev=${derivedRevision ?? 0}|$bucketsTag';
      tagOverride = gifOverlays.isEmpty ? derivedTag : '$derivedTag|gif';
    }
    return EpubVectorPage(
      size: size,
      buckets: buckets,
      motions: motions,
      gifOverlays: gifOverlays,
      // Animated-GIF pages cache only the static base (GIF frames skipped).
      // Distinct tag stops collision with the toggle-off first-frame picture.
      tagOverride: tagOverride,
      sceneOrigin: laidOut?.contentOrigin ?? ui.Offset.zero,
      sceneColors: laidOut == null ? null : colors,
      draw: laidOut == null
          ? (ui.Canvas canvas) {
              // 还没排到的页：画个淡淡的提示，而不是空白，
              // 免得用户以为「这页是空的」。
              _drawPlaceholder(canvas, size, fontFamily: typo.fontFamily);
            }
          : (ui.Canvas canvas) {
              final Map<String, int> byPath = _bucketByPath(
                laidOut.items,
                buckets,
              );
              paintLaidOutPage(
                canvas,
                laidOut,
                colors: colors,
                skipAnimatedScenes: motions.isNotEmpty,
                skipImagePaths: <String>{
                  for (final GifPageOverlay g in gifOverlays) g.path,
                },
                // 命中本桶优先；万一这一档刚被池淘汰（48 张上限），退到
                // 池里已有的最宽一档 —— 画面略糊也好过整张图消失。
                resolveImage: (String path) =>
                    blockImageOf(path, byPath[path] ?? 0) ?? blockImageOf(path),
              );
            },
    );
  }

  /// 这一页每张块级图的解码宽度桶，与 items 里 ImageItem 的顺序一致。
  List<int> _bucketsFor(List<PageItem> items, double scale) {
    final out = <int>[];
    for (final it in items.whereType<ImageItem>()) {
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

  /// 路径 → 桶。同一页同一张图出现两次时取大的桶（画面只会更清）。
  Map<String, int> _bucketByPath(List<PageItem> items, List<int> buckets) {
    final map = <String, int>{};
    var i = 0;
    for (final it in items.whereType<ImageItem>()) {
      final int b = i < buckets.length ? buckets[i] : 0;
      i++;
      final int? prev = map[it.path];
      if (prev == null || b > prev) map[it.path] = b;
    }
    return map;
  }

  static void _drawPlaceholder(
    ui.Canvas canvas,
    PageSize size, {
    String? fontFamily,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: '正在排版…',
        style: TextStyle(
          fontSize: 13,
          color: const ui.Color(0xFFA8A29E),
          fontFamily: fontFamily,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset((size.width - tp.width) / 2, size.height / 2 - tp.height / 2),
    );
    tp.dispose();
  }

  @override
  /// Read-only ownership accounting for NC_MEMDIAG; estimates decoded pixels,
  /// never changes a cache or claims to measure native Skia allocations.
  Map<String, Object> debugMemoryReport() {
    int pixels(ui.Image image) => image.width * image.height * 4;
    int inlineBytes = 0;
    for (final ui.Image image in _inline.values) {
      inlineBytes += pixels(image);
    }
    int slotRefs = 0;
    int slotInlineBytes = 0;
    int pages = 0;
    int textItems = 0;
    int allItems = 0;
    final Set<ui.Image> distinctSlotImages = HashSet<ui.Image>.identity();
    for (final _ChapterSlot slot in _slots) {
      for (final LaidOutPage page in slot.layout.pages) {
        pages++;
        allItems += page.items.length;
        for (final PageItem item in page.items) {
          if (item is! TextItem) continue;
          textItems++;
          slotRefs += item.imageSlots.length;
          for (final (int _, ui.Image? image) in item.imageSlots) {
            if (image != null && distinctSlotImages.add(image)) {
              slotInlineBytes += pixels(image);
            }
          }
        }
      }
    }
    int decorationBytes = 0;
    for (final ui.Image image in _backgroundDecoration.values) {
      decorationBytes += pixels(image);
    }
    return <String, Object>{
      'layout': layoutSeq,
      'pages': pages,
      'items': allItems,
      'textItems': textItems,
      'inlineUnique': _inline.length,
      'inlineEstRGBA': inlineBytes,
      'slotRefs': slotRefs,
      'slotDistinctImages': distinctSlotImages.length,
      'slotEstRGBA': slotInlineBytes,
      'providers': _providers.length,
      'decorations': _backgroundDecoration.length,
      'decorationEstRGBA': decorationBytes,
      'blockPoolEntries': _blockPool.entryCount,
      'blockPoolBytes': _blockPool.byteCount,
      'blockDecodes': _blockPool.decodes,
      'blockEvictions': _blockPool.evictions,
      'painterPoolEntries': painterPoolSize,
      'painterPoolFragments': painterPoolFragmentCount,
    };
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    debugLiveSources.remove(this);
    if (_origin == null) {
      // 段落池里属于本实例的条目转入延迟释放队列；等替换帧与旧 Picture
      // 退役后再 dispose，避免仍在重放时过早释放原生 Paragraph。
      painterPoolRetire(this);
      // 块级图池：还掉池里每一份（Picture 不受牵连，spike 实测）。
      _blockPool.clear();
      // 本实例按需解码的 GIF 帧随实例退出释放。
      for (final GifAnimation a in _gifAnimations.values) {
        for (final ui.Image frame in a.frames) {
          frame.dispose();
        }
      }
      _gifAnimations.clear();
      _gifUnavailable.clear();
      // 行内图片字：TextItem.imageSlots 可能还画着 —— 与旧池同纪律，不 dispose，
      // 让 GC 随排版实例整体回收。
      _inline.clear();
      _providers.clear();
      // Drop decoration-cache refs without disposing: existing page pictures may still borrow.
      _backgroundDecoration.clear();
      _slots.clear();
      _pageIndex.clear();
    } else {
      // Derived view: release only what this view owns. Shared source caches,
      // providers, originals and external LaidOutPage holders are untouched.
      painterPoolRetire(this);
      _derivedPages.clear();
    }
    // 嵌入字体：FontLoader 没有卸载 API，dispose 不会也不能把已加载字面还回去；
    // 进程缓存只增不减。重开同书时新 registry 复用既有运行时族，自己 loaded/bytes 为 0、
    // reused>0；processLoaded/processBytes 才是整个进程真正交给 FontLoader 的账。
    final EpubFontRegistry fr = _book.fontRegistry;
    if (fr.totalFaceCount > 0) {
      Log.instance.info(
        'font',
        'EPUB-FONTS-DISPOSE book=${_book.imageEpoch} owned=${fr.totalFaceCount}'
            ' fresh=${fr.loadedFaceCount} reused=${fr.reusedFaceCount}',
      );
    }
    if (_book.releaseFontSource()) {
      fr.releaseFonts();
      if (fr.cache.canUnload) {
        Log.instance.info(
          'font',
          'EPUB-FONTS-RELEASE book=${_book.imageEpoch} active=${fr.cache.uniqueFontCount}'
              ' pendingTrim=${fr.cache.pendingTrimCount}${fr.cache.nativeFontStats}',
        );
      }
    }
  }
}

/// 生产加载器：直接交给 Flutter FontLoader，族名是本书唯一的运行时名。
Future<void> _loadEpubFontFamily(String family, Uint8List bytes) async {
  final FontLoader loader = FontLoader(family);
  loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await loader.load();
  Log.instance.info(
    'font',
    'EPUB-FONT-LOAD family=$family bytes=${bytes.length}',
  );
}

/// 探针：单章排版各阶段耗时。仅 Log 打开时输出，不参与任何判定。
class _ChapterProbe {
  _ChapterProbe(this.ch);
  final int ch;
  int readMs = 0;
  int decodeMs = 0;
  int parseMs = 0;
  int layoutMs = 0;
  int appendMs = 0;
  int totalMs = 0;
  int pages = 0;
  int items = 0;
}
