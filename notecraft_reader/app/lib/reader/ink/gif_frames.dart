import 'dart:typed_data';
import 'dart:ui' as ui;

/// GIF 动画的最小实现面：**只回答两件事** —— 这是不是 GIF、这一毫秒该显示第几帧。
///
/// 为什么要单独一个文件：绘图层是 CustomPainter（不能持有个体 ticker），
/// 而『几帧、每帧停多久』是纯粹算术，放进图层里就测不动（要起 widget）。
/// 所以解码产物与帧索引判据都放这里，图层只负责『挂着解码器 + 按节拍问』。

/// GIF 魔数：GIF87a / GIF89a。
bool isGifBytes(Uint8List bytes) {
  if (bytes.length < 6) return false;
  return bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61;
}

/// 解出来的动画帧（**调用方负责 dispose 这些 image**）。
class GifAnimation {
  GifAnimation(this.frames, this.durationsMs) {
    for (final int d in durationsMs) {
      totalMs += d;
    }
  }

  final List<ui.Image> frames;
  final List<int> durationsMs;
  int totalMs = 0;

  bool get isAnimated => frames.length > 1 && totalMs > 0;
}

/// 这一毫秒该显示第几帧（**只看时长表**，所以不用真解图就能测）。
/// 越界、空表、零时长一律返回合法索引，绝不抛。
int gifFrameIndexIn(List<int> durationsMs, int elapsedMs) {
  final int n = durationsMs.length;
  if (n <= 1) return 0;
  int total = 0;
  for (final int d in durationsMs) {
    total += d <= 0 ? 1 : d;
  }
  if (total <= 0) return 0;
  int t = elapsedMs % total;
  if (t < 0) t += total;
  int acc = 0;
  for (int i = 0; i < n; i++) {
    acc += durationsMs[i] <= 0 ? 1 : durationsMs[i];
    if (t < acc) return i;
  }
  return n - 1;
}

/// 同上，直接对着解出来的动画问。
int gifFrameIndexAt(GifAnimation a, int elapsedMs) {
  if (a.frames.length <= 1) return 0;
  return gifFrameIndexIn(a.durationsMs, elapsedMs);
}

/// 解码一段 GIF 字节。单帧 GIF、坏文件、超预算一律返回 null（= 当静态图处理）。
///
/// 两个预算：帧数（[maxFrames]）与总像素（[maxPixels]）。手写笔记里插图最大
/// 也就一页大小，一张 1280×720 的 60 帧 GIF 全价约 220MB —— 没有上限就是给
/// 自己埋内存炸弹。超了就从某一帧截断（动画变短，但不会崩）。
Future<GifAnimation?> decodeGifAnimation(
  Uint8List bytes, {
  int maxFrames = 60,
  int maxPixels = 8000000,
  int? targetWidth,
  int? targetHeight,
}) async {
  if (!isGifBytes(bytes)) return null;
  ui.Codec? codec;
  final List<ui.Image> frames = <ui.Image>[];
  final List<int> durations = <int>[];
  try {
    codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final int n = codec.frameCount;
    if (n <= 1) {
      codec.dispose();
      return null;
    }
    final int limit = n < maxFrames ? n : maxFrames;
    int px = 0;
    for (int i = 0; i < limit; i++) {
      final ui.FrameInfo fi = await codec.getNextFrame();
      frames.add(fi.image);
      final int ms = fi.duration.inMilliseconds;
      durations.add(ms <= 0 ? 100 : ms);
      px += fi.image.width * fi.image.height;
      if (px + fi.image.width * fi.image.height > maxPixels && frames.length > 1) {
        break;
      }
    }
    codec.dispose();
    codec = null;
  } catch (_) {
    codec?.dispose();
    for (final ui.Image f in frames) {
      f.dispose();
    }
    return null;
  }
  final GifAnimation g = GifAnimation(frames, durations);
  if (!g.isAnimated) {
    for (final ui.Image f in frames) {
      f.dispose();
    }
    return null;
  }
  return g;
}
