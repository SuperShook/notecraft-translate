import 'dart:math' as math;
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

import 'image_stroke.dart';

/// 「插入图片」的绘制层纯函数（B3 切片：只画，不接线）。
///
/// 这一层只做两件事：算「怎么画」（[planForImage]）和照着算好的结果画
/// （[paintImageElement]）。位图从哪来、解码失败怎么办、缓存放在哪，都不在这里 ——
/// 那些归宿主接线，本文件不碰文件系统和任何可变状态。
///
/// 为什么把「算」和「画」拆开：算的部分能脱离运行时单测、数值可以钉死；画的部分
/// 只剩一行 drawImageRect，出错时一眼就知道是数据错还是调用错。

/// 一张图在某页画布上怎么画：源矩形、目标矩形、图从哪个文件来。纯数据、不可变。
@immutable
class ImagePaintPlan {
  const ImagePaintPlan({
    required this.dst,
    required this.src,
    required this.relPath,
  });

  /// 画布上的目标矩形（页内坐标，pt）。已经是「图与页的可见交集」。
  final Rect dst;

  /// 位图里要取的那一块（**像素**坐标，drawImageRect 的 srcRect 语义）。
  final Rect src;

  /// 相对书数据目录的图片路径（正斜杠）。这里不读它，只把它带给宿主去解码/查缓存。
  final String relPath;

  @override
  bool operator ==(Object other) =>
      other is ImagePaintPlan &&
      other.dst == dst &&
      other.src == src &&
      other.relPath == relPath;

  @override
  int get hashCode => Object.hash(dst, src, relPath);

  @override
  String toString() => 'ImagePaintPlan(dst: $dst, src: $src, relPath: $relPath)';
}

/// 算 [el] 落在 [pageSize] 大小的页上（可选裁到 [clipPage]）该怎么画。
///
/// 返回 null 表示这一帧**什么都不该画**：交集面积为 0，或者页/裁切尺寸本身非法。
///
/// 零面积判「不画」用的是严格 > 0：恰贴边（rect.left == 页宽 之类）时交集宽为 0，
/// 画出来是 0 像素，而 src 会退化成宽/高 0 的矩形 —— 不同后端对此行为不一致，
/// 与其赌一把不如直接不画。宿主若真要让图露出贴边那一侧，它的位置本就该往内挪。
///
/// src 对齐公式（关键，别改成「整张图塞进交集」）：整张位图线性映射到 el.rect，
/// 被裁掉的只是 rect 的一部分，所以 src 必须裁同一比例，可见内容才不错位不拉伸。
/// 记 rect = (L, T, W, H)，位图像素 = (pw, ph)，交集 dst = (dl, dt, dw, dh)：
///   srcX = (dl - L) / W * pw        srcY = (dt - T) / H * ph
///   srcW =  dw     / W * pw         srcH =  dh    / H * ph
/// 于是 srcW/dstW == srcH/dstH == pw/W == ph/H：src↔dst 是同一个均匀缩放，
/// 交集里显示的就是原图那一片像素本身。
ImagePaintPlan? planForImage(
  ImageElement el, {
  required Size pageSize,
  Rect? clipPage,
}) =>
    planForRect(el.rect, el.px, el.relPath,
        pageSize: pageSize, clipPage: clipPage);

/// 同一张图**画在另一个矩形里**（拖拽/缩放的实时预览用）：
/// 源永远是整张原图，目标矩形由调用方给 ⟹ 拖动时图真的跟着手走。
ImagePaintPlan? planForImageAt(
  ImageElement el,
  Rect box, {
  required Size pageSize,
  Rect? clipPage,
}) =>
    planForRect(box, el.px, el.relPath,
        pageSize: pageSize, clipPage: clipPage);

/// 几何本体（唯一实现）：[box] 是这张图占的纸面矩形，[px] 是原图像素尺寸。
ImagePaintPlan? planForRect(
  Rect box,
  Size px,
  String relPath, {
  required Size pageSize,
  Rect? clipPage,
}) {
  // 页尺寸非法：NaN / Infinity / 零面积会让交集和比例算出 NaN，铺满坏数据。
  if (!pageSize.isFinite || pageSize.width <= 0 || pageSize.height <= 0) {
    return null;
  }
  final Rect clip =
      clipPage ?? Rect.fromLTWH(0, 0, pageSize.width, pageSize.height);
  if (!clip.isFinite || clip.width <= 0 || clip.height <= 0) {
    return null;
  }

  // 手工求交集：Rect.intersect 在 debug 下会 assert「两矩形必须相交」，
  // 而「图片完全在页外」是正常情况，不能拿 assert 当控制流。
  final double l = math.max(box.left, clip.left);
  final double t = math.max(box.top, clip.top);
  final double r = math.min(box.right, clip.right);
  final double b = math.min(box.bottom, clip.bottom);
  final double dw = r - l;
  final double dh = b - t;
  if (dw <= 0 || dh <= 0) {
    return null; // 完全在页外，或恰贴边（零面积）
  }

  final Rect dst = Rect.fromLTRB(l, t, r, b);
  final Rect src = Rect.fromLTWH(
    (l - box.left) / box.width * px.width,
    (t - box.top) / box.height * px.height,
    dw / box.width * px.width,
    dh / box.height * px.height,
  );
  return ImagePaintPlan(dst: dst, src: src, relPath: relPath);
}

/// 位图缓存键：`'<bookKey>|<relPath>'`。
///
/// **刻意不含 rect / page / pane**：键要表示的是「哪张位图」，不是「画在哪」。
/// 同一张图被复制到三页、或被拖动改尺寸，底层字节完全没变，解码一次就该复用；
/// 把 rect 写进键会让每次拖拽、每次翻页都生产一个新键，缓存退化成「每次重解码」，
/// 内存里还同时留着同一张图的 N 份位图。relPath 只相对书数据目录，跨书会重名，
/// 所以键必须带 bookKey。分隔符取 `|`：Windows 路径与 relPath 的正斜杠约定里
/// 它都不是合法文件名字符。
String imageCacheKey(ImageElement el) => '${el.bookKey}|${el.relPath}';

/// 按 [plan] 把已解码的 [img] 画进 [canvas]。
///
/// 不裁、不改色、不加变换：裁切已经在 [planForImage] 里算进 dst/src 了，再叠一层
/// clip 会让「画在哪」出现两个真相。缩放质量取 low —— 这是文档插图不是纹理，
/// 犯不着 medium 的成本。
///
/// **解码失败不许走到这里**：[img] 必须是有效位图，本函数不做任何兜底
/// （缺图的样子归 [paintMissingPlaceholder]），调用方管。
/// [filter] 是深色主题的压暗滤镜（与 EPUB 插图、PDF 页内图片同一个
/// `darkImageMatrix`）：只影响画出来的样子，不改任何存档数值。
void paintImageElement(Canvas canvas, ImagePaintPlan plan, ui.Image img,
    {ColorFilter? filter}) {
  canvas.drawImageRect(
    img,
    plan.src,
    plan.dst,
    Paint()
      ..filterQuality = FilterQuality.low
      ..colorFilter = filter,
  );
}

const Color _kPlaceholderBorder = Color(0xFF9E9E9E);
const Color _kPlaceholderBar = Color(0xFFE0E0E0);
const double _kDashOn = 4.0;
const double _kDashOff = 3.0;
const double _kPlaceholderBarHeight = 10.0;
const double _kPlaceholderBarMaxWidth = 60.0;

/// 缺图占位：1pt 虚线灰框 + 右上角一条浅灰杠（高 10pt、宽 min(dst.width, 60)）。
/// 纯装饰，不可点、不带文字。
///
/// **不许抛**：走到这里的原因已经是「图没了」，再在绘制回调里抛异常等于把整页
/// 画布一起弄黑。所以对退化矩形（NaN / 零宽高 / 太窄画不下虚线）一律静默返回，
/// 而且不做任何会失败的操作（不读文件、不解码、不取字体、不排版）。
void paintMissingPlaceholder(Canvas canvas, Rect dst) {
  if (!dst.isFinite || dst.width <= 0 || dst.height <= 0) {
    return;
  }
  final Paint border = Paint()
    ..color = _kPlaceholderBorder
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.butt;

  // 描边线宽居中于路径，往里挪半格，虚线框才留在 dst 内部不溢出。
  final Rect box = dst.deflate(0.5);
  if (box.width > 0 && box.height > 0) {
    _dashSegment(canvas, border, Offset(box.left, box.top), Offset(box.right, box.top));
    _dashSegment(canvas, border, Offset(box.right, box.top), Offset(box.right, box.bottom));
    _dashSegment(canvas, border, Offset(box.right, box.bottom), Offset(box.left, box.bottom));
    _dashSegment(canvas, border, Offset(box.left, box.bottom), Offset(box.left, box.top));
  }

  final double barW = math.min(dst.width, _kPlaceholderBarMaxWidth);
  final double barH = math.min(_kPlaceholderBarHeight, dst.height);
  canvas.drawRect(
    Rect.fromLTWH(dst.right - barW, dst.top, barW, barH),
    Paint()..color = _kPlaceholderBar,
  );
}

/// 沿一条轴对齐线段按 [_kDashOn]/[_kDashOff] 画虚线。Flutter 的 Paint 没有虚线
/// 样式，只能自己走格子；线段退化（零长 / NaN）时静默跳过，守住
/// [paintMissingPlaceholder] 的不抛约定。
void _dashSegment(Canvas canvas, Paint paint, Offset a, Offset b) {
  final Offset delta = b - a;
  final double len = delta.distance;
  if (!len.isFinite || len <= 0) {
    return;
  }
  final double ux = delta.dx / len;
  final double uy = delta.dy / len;
  final Path path = Path();
  for (double p = 0; p < len; p += _kDashOn + _kDashOff) {
    final double end = math.min(p + _kDashOn, len);
    path.moveTo(a.dx + ux * p, a.dy + uy * p);
    path.lineTo(a.dx + ux * end, a.dy + uy * end);
  }
  canvas.drawPath(path, paint);
}
