// 「页面上自己矩形截图」那块图的命中判据 + 从笔记 body 还原它。
//
// 为什么单独成文件：截图笔记的几何只活在两行文本里
// （`img:captures/xxx.png` / `rect:l,t,w,h`）。「哪一块被点中」与「一行 body
// 讲的是哪块矩形」是同一件事的两半，都必须是能脱离窗口单测的纯函数；
// hybrid_main 里那套 static 助手（_imgRelOf / _rectOf）是给界面拼正文用的，
// 不进判据 —— 判据要能被测试逐条钉死。
import 'dart:typed_data';
import 'dart:ui';

/// 纸面上的一块矩形截图（一条截图笔记的几何）。
class CaptureRegion {
  const CaptureRegion({
    required this.page,
    required this.paperRect,
    required this.relPath,
  });

  /// 0 基页号：与 `NotesNote.target.page`、`Stroke.page` 同口径。
  final int page;

  /// 纸张点坐标，原样来自 `rect:` 行。
  final Rect paperRect;

  /// `captures/` 下的相对路径（宿主拿它拼绝对路径读字节）。
  final String relPath;
}

/// 纸面点 [paperPoint] 命中了哪一块截图；未命中 / 页号不符返回 null。
///
/// 两层重叠时取**面积最小的**（后截的那块小图通常压在旧图上）；面积相等取
/// 列表里靠后的（列表即绘制顺序，后画的在上）。与 [epubImageHitAt] 同一套
/// 取舍规则，用户在两处遇到的「点哪一块」是一致的。
///
/// 边界**含**右/下边：`Rect.contains` 排掉右/下边，贴着图边的那一点会漏点，
/// 这里逐边比，不用 contains。
CaptureRegion? captureHitAt(
  List<CaptureRegion> regions,
  int page,
  Offset paperPoint,
) {
  CaptureRegion? best;
  double bestArea = double.infinity;
  for (final CaptureRegion r in regions) {
    if (r.page != page) continue;
    final Rect box = r.paperRect;
    if (paperPoint.dx < box.left ||
        paperPoint.dx > box.right ||
        paperPoint.dy < box.top ||
        paperPoint.dy > box.bottom) {
      continue;
    }
    final double area = box.width * box.height;
    if (area <= bestArea) {
      best = r;
      bestArea = area;
    }
  }
  return best;
}

/// 一条截图笔记的 body → [CaptureRegion]。
///
/// body 形如 `img:captures/cap-20261104-021530.png\nrect:340.00,310.00,200.00,100.00\n`。
/// 缺 `img:` 行、缺 `rect:` 行、rect 不是 4 个有限数、宽高 ≤ 0 —— 一律 null：
/// 这种笔记画得出来（`_captureImageOf` 按首行画图），但没有可点的纸面矩形，
/// 不能让它吞掉点击。
CaptureRegion? captureFromBody({required int page, required String body}) {
  String? rel;
  Rect? rect;
  for (final String raw in body.split('\n')) {
    final String line = raw.trim();
    if (line.isEmpty) continue;
    if (rel == null && line.startsWith('img:')) {
      final String v = line.substring(4).trim();
      if (v.isNotEmpty) rel = v;
      continue;
    }
    if (rect == null && line.startsWith('rect:')) {
      final List<String> parts = line.substring(5).split(',');
      if (parts.length != 4) return null;
      final List<double?> nums =
          parts.map((String s) => double.tryParse(s.trim())).toList();
      if (nums.any((double? d) => d == null || !d.isFinite)) return null;
      rect = Rect.fromLTWH(nums[0]!, nums[1]!, nums[2]!, nums[3]!);
    }
  }
  if (rel == null || rect == null) return null;
  if (rect.width <= 0 || rect.height <= 0) return null;
  return CaptureRegion(page: page, paperRect: rect, relPath: rel);
}

/// PNG 的像素尺寸（读 IHDR，同步、精确）。
///
/// 看图窗的舞台尺寸、fit 基准、笔迹归一化的分母三处共用同一个数，而这个数
/// 必须在**首帧**就有 —— `decodeImageFromList` 是异步的，先摆一个猜的盒子
/// 会让紧凑的图跳一下、涂鸦落点错位。截图产物恒为 PNG，读 8 字节签名 + 4 字节
/// 长度 + `IHDR` 之后的两个大端 uint32 即可。不是 PNG 返回 null。
({int width, int height})? pngPixelSize(Uint8List bytes) {
  const List<int> sig = <int>[137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < 24) return null;
  for (int i = 0; i < sig.length; i++) {
    if (bytes[i] != sig[i]) return null;
  }
  if (bytes[12] != 0x49 || bytes[13] != 0x48 || bytes[14] != 0x44 ||
      bytes[15] != 0x52) {
    return null; // 不是 IHDR：损坏或不认识
  }
  int be32(int at) => (bytes[at] << 24) |
      (bytes[at + 1] << 16) |
      (bytes[at + 2] << 8) |
      bytes[at + 3];
  final int w = be32(16);
  final int h = be32(20);
  if (w <= 0 || h <= 0) return null;
  return (width: w, height: h);
}
