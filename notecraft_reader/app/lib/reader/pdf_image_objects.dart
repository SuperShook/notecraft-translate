// PDF 页内图片对象的矩形与命中判据（纯函数，无 IO、不依赖 pdfium）。
//
// 坐标系约定：**页内左上原点，单位 pt**（与宿主一致，见 hybrid_main.dart 的
// _pdfSnapSelect：Rect.fromLTRB(c.left, h - c.top, c.right, h - c.bottom) 把
// pdfium 的左下原点翻成左上原点）。本文件只吃已经翻好的 rect，不再做任何翻转。
//
// 这一层与取数层（pdfrx 里的 page object 枚举）故意解耦：取数要 native 句柄，
// 命中/去重是纯几何，能在 flutter test 里跑。

import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

/// 两个矩形算「同一个」的四边最大容差（pt）。
///
/// PDF 里一张图常被写成 image + SMask 两个 page object，两者 rect 逐边完全相同；
/// 也存在由矩阵算出的浮点尾数差（实测可见 0.01pt 量级）。0.5pt 在 72dpi 下约
/// 半个像素，肉眼与点选都分辨不出，足够把这类重复合并掉。
const double pdfImageRectMergeTolerance = 0.5;

/// 面积比较的浮点容差：小于它视为「面积相等」，用于命中时挑最内层的并列判定。
const double _areaEpsilon = 1e-6;

/// 页内一块矩形（**左上原点**、单位 pt）。
///
/// 取数层（native）返回它的子类 [PdfImageObject]；单测里也可以直接用本类构造
/// 参与几何判定的数据，不需要 pdfium。
class PdfImageRect {
  /// 用四条边构造（左上原点，pt）。
  const PdfImageRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// 左边界（pt）。
  final double left;

  /// 上边界（pt）。注意是**纸顶往下**的正数，不是 pdfium 的 y。
  final double top;

  /// 右边界（pt）。
  final double right;

  /// 下边界（pt）。
  final double bottom;

  /// 宽（pt）。
  double get width => right - left;

  /// 高（pt）。
  double get height => bottom - top;

  /// 面积（pt²）。命中判定用它挑最内层。
  double get area => width * height;

  /// 转成 Flutter 的 [Rect]（左上原点）。
  Rect get rect => Rect.fromLTRB(left, top, right, bottom);

  /// 点是否落在矩形内。**边界算命中**（四条边上都算），避免用户正好点在
  /// 图片的框线上时被判定为「点空了」。
  bool contains(Offset pagePoint) =>
      pagePoint.dx >= left &&
      pagePoint.dx <= right &&
      pagePoint.dy >= top &&
      pagePoint.dy <= bottom;

  /// 四边与 [other] 的差是否都不超过 [tolerance]（默认 [pdfImageRectMergeTolerance]）。
  bool isApproxSame(PdfImageRect other, {double tolerance = pdfImageRectMergeTolerance}) =>
      (left - other.left).abs() <= tolerance &&
      (top - other.top).abs() <= tolerance &&
      (right - other.right).abs() <= tolerance &&
      (bottom - other.bottom).abs() <= tolerance;

  @override
  String toString() =>
      'PdfImageRect(${left.toStringAsFixed(2)}, ${top.toStringAsFixed(2)}, '
      '${right.toStringAsFixed(2)}, ${bottom.toStringAsFixed(2)})';
}

/// 一页里的一个图片对象。
///
/// rect 是**页内左上原点、单位 pt**；[index] 是该对象在页内的序号（0 起，
/// 内容流里后画的大，命中并列时取大者 = 压在上面的那张）；
/// [pixelWidth]/[pixelHeight] 是解码后的像素尺寸，拿不到时为 0；
/// [sourceBytes] 是原图字节（JPEG/PNG 等），拿不到时为 null —— 取数失败一律
/// 给 null，不抛异常，因为「看原图」失败不该把点选链路带崩。
class PdfImageObject extends PdfImageRect {
  /// 构造一项图片对象。
  const PdfImageObject({
    required super.left,
    required super.top,
    required super.right,
    required super.bottom,
    required this.index,
    this.pixelWidth = 0,
    this.pixelHeight = 0,
    this.sourceBytes,
  });

  /// 该对象在页内的序号（0 起，内容流绘制顺序）。
  final int index;

  /// 解码后的像素宽；未知为 0。
  final int pixelWidth;

  /// 解码后的像素高；未知为 0。
  final int pixelHeight;

  /// 原图字节；未知为 null。
  final Uint8List? sourceBytes;

  /// 是否有原图字节可直接显示。
  bool get hasSourceBytes => sourceBytes != null && sourceBytes!.isNotEmpty;

  /// 是否拿到了像素尺寸。
  bool get hasPixelSize => pixelWidth > 0 && pixelHeight > 0;

  @override
  String toString() =>
      'PdfImageObject(#$index ${super.toString()}) '
      '${pixelWidth}x$pixelHeight '
      'bytes=${sourceBytes?.length ?? 0})';
}

/// 在 [pagePoint]（页内左上原点，pt）命中的图片对象里，取**面积最小**的那个。
///
/// 规则：
///   * 边界算命中（见 [PdfImageRect.contains]）；
///   * 面积最小 = 最内层，用户双击语义就是「这一层那张图」；
///   * 面积相同（浮点差 ≤ 1e-6 = 同一时刻画的同一层）时取 [PdfImageObject.index]
///     更大的那个 —— 内容流里后画的压在上面；
///   * 没有命中返回 null。
PdfImageObject? pdfImageHitAt(List<PdfImageObject> objs, Offset pagePoint) {
  PdfImageObject? best;
  for (final obj in objs) {
    if (!obj.contains(pagePoint)) continue;
    if (best == null) {
      best = obj;
      continue;
    }
    final delta = obj.area - best.area;
    if (delta < -_areaEpsilon || (delta.abs() <= _areaEpsilon && obj.index > best.index)) {
      best = obj;
    }
  }
  return best;
}

/// 把 rect 近似相同（四边差 ≤ [pdfImageRectMergeTolerance]）的对象合并成一条。
///
/// 合并规则：保留**首次出现**的 rect 与 [PdfImageObject.index] 的较小值（同一条
/// 内容流位置），[PdfImageObject.sourceBytes] 取组内第一个非空的，
/// 像素尺寸取组内面积最大的那份（SMask 常是灰度小图，真图更大）。
/// 顺序按首次出现，结果不可变。
List<PdfImageObject> pdfImageObjectsDedup(List<PdfImageObject> objs) {
  final merged = <PdfImageObject>[];
  for (final obj in objs) {
    var hit = false;
    for (var i = 0; i < merged.length; i++) {
      if (merged[i].isApproxSame(obj)) {
        merged[i] = _mergePair(merged[i], obj);
        hit = true;
        break;
      }
    }
    if (!hit) merged.add(obj);
  }
  return List<PdfImageObject>.unmodifiable(merged);
}

/// 宿主的一行入口：先去重再命中，返回该点最内层的图片对象（没有则 null）。
///
/// 必须先 [pdfImageObjectsDedup] 再 [pdfImageHitAt]：不去重时 image + SMask 会
/// 产生两条 rect 完全一样的条目，面积相同只能靠 index 兜底，选出来的可能是蒙版
/// 那条（没有原图字节）。
PdfImageObject? pdfImageObjectForPoint(List<PdfImageObject> objs, Offset pagePoint) =>
    pdfImageHitAt(pdfImageObjectsDedup(objs), pagePoint);

PdfImageObject _mergePair(PdfImageObject a, PdfImageObject b) {
  final aPixels = a.pixelWidth * a.pixelHeight;
  final bPixels = b.pixelWidth * b.pixelHeight;
  final richer = bPixels > aPixels ? b : a;
  return PdfImageObject(
    left: a.left,
    top: a.top,
    right: a.right,
    bottom: a.bottom,
    index: a.index < b.index ? a.index : b.index,
    pixelWidth: richer.pixelWidth,
    pixelHeight: richer.pixelHeight,
    sourceBytes: a.sourceBytes ?? b.sourceBytes,
  );
}
