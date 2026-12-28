// EPUB 位图的官方缓存接入：ImageProvider + ImageCache 一条龙。
//
// 设计（为什么长这样，每条都有框架源码依据）：
//  · **键 = 书 epoch + 资源路径**。EpubBook.imageEpoch 单调递增，规避
//    identityHashCode 的 dispose 后地址复用碰撞（Picture 缓存为同样的坑写过注释）。
//  · **解码交给官方 decode 回调 + getTargetSize**：与 ResizeImage 同一条
//    instantiateImageCodecWithSize 通道 —— 「≤1600px 自适应降采样」保住了，
//    没有为了上官方缓存丢掉这半内存。
//  · **生命周期完全不管**：LRU（默认 1000 张 / 100MB）、驱逐时机的 keepAlive
//    句柄、真 dispose —— 全是框架的事。官方驱逐会 dispose 位图，而 Picture
//    录制时已引用住像素（test/picture_image_dispose_spike_test.dart 实测：
//    源图 dispose 后重放像素完好），所以"淘汰即真释放"在这里是安全的。
//    旧自建池"淘汰不 dispose 防 Picture 崩"的纪律，随自建池一起退役。
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 官方 ImageCache 用的键：纯值对象，== 稳定。
@immutable
class EpubImageKey {
  const EpubImageKey(this.epoch, this.path);

  final int epoch;
  final String path;

  @override
  bool operator ==(Object other) =>
      other is EpubImageKey && other.epoch == epoch && other.path == path;

  @override
  int get hashCode => Object.hash(epoch, path);

  @override
  String toString() => 'EpubImageKey($epoch, $path)';
}

/// 从 zip 里按需取字节、走官方解码管道的 EPUB 图片 provider。
///
/// [read] 绑定在 EpubBook（跨 relayout 复用）而不是 source 上：换书的排版实例
/// 不改变"哪些字节属于哪张图"；书真换了，epoch 变了，键自然不撞。
class EpubImageProvider extends ImageProvider<EpubImageKey> {
  EpubImageProvider({
    required this.epoch,
    required this.path,
    required this.read,
    this.maxDecodeWidth = 1600,
  });

  final int epoch;
  final String path;
  final Uint8List? Function(String path) read;
  final int maxDecodeWidth;

  @override
  Future<EpubImageKey> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<EpubImageKey>(EpubImageKey(epoch, path));

  @override
  ImageStreamCompleter loadImage(EpubImageKey key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _decode(decode),
      scale: 1,
      debugLabel: 'epub:${path.split('/').last}',
    );
  }

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    final Uint8List? bytes = read(path);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('EPUB 资源读不到：$path');
    }
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    // 与旧 _loadImage 同一条规则：不超上限原样，超了等比缩到上限宽。
    // 返回类型是 ui.TargetImageSize（像素整数），不是 Size —— ResizeImage
    // 走的就是这个回调，框架自己的源码是最终权威。
    return decode(buffer, getTargetSize: (int iw, int ih) {
      if (iw <= maxDecodeWidth) {
        return ui.TargetImageSize(width: iw, height: ih);
      }
      final double s = maxDecodeWidth / iw;
      return ui.TargetImageSize(width: maxDecodeWidth, height: (ih * s).round());
    });
  }

  @override
  String toString() => 'EpubImageProvider($epoch, $path)';
}

/// 解码宽度：把「屏幕上占多少物理像素」换算成一个固定档宽（256 的倍数）。
///
/// [displayWidthPx] 是这张图在屏幕上占的**逻辑**宽度（pt），[dpr] 是物理像素比；
/// 相乘再乘 [extra]（默认 1.25，留一点余量给插值/亚像素）就是最少要解的像素。
/// 向上取到 256 的整数倍得到「桶」：同一档里只解一次，zoom 每拧一格不会各解一份，
/// 跨桶才懒加载新的一份。
///
/// 上限 min(nativeWidth, 4096)，下限 256；**任何情况下不超过原图宽度** ——
/// 解码放大只会更糊、白占内存，真正的清晰来自「按显示像素解」。
int decodeWidthFor({
  required double displayWidthPx,
  required double dpr,
  required int nativeWidth,
  double extra = 1.25,
}) {
  const int step = 256;
  const int ceiling = 4096;
  if (nativeWidth <= 0) return step;
  final int nativeCap = nativeWidth < ceiling ? nativeWidth : ceiling;
  final double need = displayWidthPx * dpr * extra;
  if (!need.isFinite || need <= 0) return nativeCap < step ? nativeCap : step;
  if (need >= ceiling) return nativeCap < ceiling ? nativeCap : ceiling;
  final int bucket = (need / step).ceil() * step;
  return bucket < nativeCap ? bucket : nativeCap;
}

/// EPUB 位图解码池：键 = 书 epoch + 宽度桶 + 资源路径。
///
/// 和官方 ImageCache 的分工：官方那份按「一张图」缓存（键里没有宽度），拿不到
/// 「同一张图两个清晰档」；这里按桶各存一份，zoom 跨桶时新的一档懒加载，
/// **不整池清空** —— 缩回去还是命中原先那档。
///
/// 两条上限（张数 48 / 字节 64MB）与 LRU 淘汰顺序是这个类存在的理由：
/// 一本插图多的书在 3× 档下能解出上百张 2000px 级的位图，无上限就是 OOM。
/// 用户明确不接受靠硬砍缓存张数省内存，默认预算保持 48 张 / 64MiB；后续
/// 方向是低清占位→视口内高清、离开视口及时释放的动态加载，而非缩水缓存。
/// 淘汰时 dispose 是安全的：Picture 录制时已引用住像素（见文件头）。
class EpubDecodePool {
  EpubDecodePool({this.maxEntries = 48, this.maxBytes = 64 * 1024 * 1024});

  final int maxEntries;
  final int maxBytes;

  /// 插入序即 LRU 序；命中时挪到末尾。
  final LinkedHashMap<String, ui.Image> _entries = LinkedHashMap<String, ui.Image>();
  final Map<String, int> _bytesOf = <String, int>{};
  final Map<String, Future<ui.Image?>> _inflight = <String, Future<ui.Image?>>{};

  int _bytes = 0;

  /// 探针计数（报告与测试看得到数值）。
  int decodes = 0;
  int evictions = 0;
  String? lastEvicted;

  static String keyFor({required int epoch, required int bucket, required String path}) =>
      '$epoch:$bucket:$path';

  int get entryCount => _entries.length;
  int get byteCount => _bytes;

  /// 命中就返回并刷新 LRU（同步，绘制期用）。
  ui.Image? peek({required int epoch, required int bucket, required String path}) {
    final String k = keyFor(epoch: epoch, bucket: bucket, path: path);
    final ui.Image? img = _entries.remove(k);
    if (img == null) return null;
    _entries[k] = img; // 触达 = 挪到末尾
    return img;
  }

  /// 这张图已解码的最大一档（截图那条路只关心「有没有、够不够大」）。
  ui.Image? peekLargest(String path) {
    String? bestKey;
    int bestBucket = -1;
    for (final String k in _entries.keys) {
      if (!k.endsWith(':$path')) continue;
      final int i = k.indexOf(':');
      final int j = k.indexOf(':', i + 1);
      final int b = int.tryParse(k.substring(i + 1, j)) ?? 0;
      if (b > bestBucket) {
        bestBucket = b;
        bestKey = k;
      }
    }
    if (bestKey == null) return null;
    final ui.Image? img = _entries.remove(bestKey);
    if (img != null) _entries[bestKey] = img;
    return img;
  }

  /// 收下一张解好的位图（超上限立刻按 LRU 淘汰）。测试也用它造池内容。
  ui.Image? adopt({
    required int epoch,
    required int bucket,
    required String path,
    required ui.Image image,
  }) {
    final String k = keyFor(epoch: epoch, bucket: bucket, path: path);
    final ui.Image? old = _entries.remove(k);
    if (old != null) {
      _bytes -= _bytesOf.remove(k) ?? 0;
      old.dispose();
    }
    final int b = image.width * image.height * 4;
    _entries[k] = image;
    _bytesOf[k] = b;
    _bytes += b;
    _evict();
    return identical(_entries[k], image) ? image : null;
  }

  Future<ui.Image?> load({
    required int epoch,
    required int bucket,
    required String path,
    required Uint8List? Function(String path) read,
    void Function(String message)? warn,
  }) {
    final ui.Image? hit = peek(epoch: epoch, bucket: bucket, path: path);
    if (hit != null) return Future<ui.Image?>.value(hit);
    final String k = keyFor(epoch: epoch, bucket: bucket, path: path);
    final Future<ui.Image?>? pending = _inflight[k];
    if (pending != null) return pending;
    final Future<ui.Image?> f =
        _decode(epoch: epoch, bucket: bucket, path: path, read: read, warn: warn);
    _inflight[k] = f;
    return f.whenComplete(() => _inflight.remove(k));
  }

  Future<ui.Image?> _decode({
    required int epoch,
    required int bucket,
    required String path,
    required Uint8List? Function(String path) read,
    void Function(String message)? warn,
  }) async {
    final Uint8List? bytes = read(path);
    if (bytes == null || bytes.isEmpty) {
      warn?.call('EPUB 资源读不到：$path');
      return null;
    }
    final Stopwatch sw = Stopwatch()..start();
    ui.ImageDescriptor? desc;
    ui.Codec? codec;
    try {
      final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      desc = await ui.ImageDescriptor.encoded(buffer);
      final int nativeW = desc.width;
      final int nativeH = desc.height;
      // 不超原图：桶比原图宽就按原图宽解。
      final int targetW = bucket < nativeW ? bucket : nativeW;
      final int targetH = targetW == nativeW
          ? nativeH
          : (nativeH * targetW / nativeW).round().clamp(1, nativeH);
      codec = await desc.instantiateCodec(targetWidth: targetW, targetHeight: targetH);
      final ui.FrameInfo frame = await codec.getNextFrame();
      decodes++;
      debugPrint('[epub image] decode path=$path bucket=$bucket '
          'target=${targetW}x$targetH native=${nativeW}x$nativeH '
          'ms=${sw.elapsedMilliseconds} entries=$entryCount');
      return adopt(epoch: epoch, bucket: bucket, path: path, image: frame.image);
    } catch (e) {
      warn?.call('解码失败：$path（$e）');
      return null;
    } finally {
      codec?.dispose();
      desc?.dispose();
    }
  }

  void _evict() {
    while (_entries.length > maxEntries || (_bytes > maxBytes && _entries.length > 1)) {
      final String oldest = _entries.keys.first;
      final ui.Image? gone = _entries.remove(oldest);
      if (gone == null) break;
      _bytes -= _bytesOf.remove(oldest) ?? 0;
      gone.dispose();
      evictions++;
      lastEvicted = oldest;
      debugPrint('[epub image] evict $oldest entries=$entryCount '
          'bytes=$_bytes evictions=$evictions');
    }
  }

  void clear() {
    for (final ui.Image img in _entries.values) {
      img.dispose();
    }
    _entries.clear();
    _bytesOf.clear();
    _inflight.clear();
    _bytes = 0;
  }
}

