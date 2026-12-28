// PDF 页内图片对象的取数薄封装（app 侧唯一取数入口）。
//
// 分工：几何与判据在 pdf_image_objects.dart（纯函数，可单测），native 句柄与
// page object 枚举在 vendor/pdfrx_engine（PdfPageHandleHost.usePageHandle +
// pdfPageImageObjects）。本文件只做两件事：DTO → [PdfImageObject] 的映射，
// 以及映射后立刻去重（引擎返回的是**原始** page object，SMask 会重复一条）。
//
// 不做缓存（取舍）：一页的枚举要在 pdfium worker 停摆窗口里同步跑完，结果里还
// 带着原图字节（单页可能几 MB）。挂缓存等于把它们钉在内存里，而双击看图的频率
// 远低于翻页频率 —— 翻一页缓存就全失效，收益抵不上内存代价。将来若要缓存，
// 只缓存 rect（不带 sourceBytes），键用 (documentId, pageIndex)。

import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Rect;

import 'package:pdfrx/pdfrx.dart';

import 'pdf_image_objects.dart';

/// 取 [page] 上的图片对象（已去重，左上原点、单位 pt、按内容流顺序）。
///
/// 后端的枚举失败一律降级成空列表，不抛：web/mock 后端没有 native 句柄
/// （`pdfPageImageObjects` 直接返回空列表），文档已释放时也会失败，而「双击
/// 页内图片」这条链路拿不到数据时只应表现为「这一页没有图」，不该把交互带崩。
Future<List<PdfImageObject>> pdfPageImageObjectsOf(PdfPage page) async {
  final List<PdfPageImageObject> raw;
  try {
    // pdfrx 3.2 起，枚举是上游自带的 PdfPage.loadImages()（原 vendor 补丁退休）。
    raw = await page.loadImages();
  } catch (_) {
    return const <PdfImageObject>[];
  }
  final int rotation = page.rotation.index & 3;
  final double contentWidth = rotation.isOdd ? page.height : page.width;
  final double contentHeight = rotation.isOdd ? page.width : page.height;
  final List<PdfImageObject> mapped = <PdfImageObject>[];
  for (var i = 0; i < raw.length; i++) {
    final PdfPageImageObject object = raw[i];
    final PdfRect b = object.bounds;
    final ({double left, double top, double right, double bottom}) r =
        _displayRect(
      left: b.left,
      bottom: b.bottom,
      right: b.right,
      top: b.top,
      contentWidth: contentWidth,
      contentHeight: contentHeight,
      rotation: rotation,
    );
    if (r.right - r.left <= 0.01 || r.bottom - r.top <= 0.01) continue;
    mapped.add(
      PdfImageObject(
        left: r.left,
        top: r.top,
        right: r.right,
        bottom: r.bottom,
        index: i,
        pixelWidth: object.width,
        pixelHeight: object.height,
        // 上游 0.10.7 不再暴露原图编码字节；用 loadImage() 解码后的位图转 PNG 顶回。
        sourceBytes: await pdfImageObjectPngBytes(object),
      ),
    );
  }
  return pdfImageObjectsDedup(mapped);
}


/// 把上游 [PdfPageImageObject.loadImage] 解码出的位图转成 PNG 字节。
///
/// 旧引擎补丁给的是 24-bit BMP；3.7 起改用 loadImage() + Flutter 的 PNG 编码。
/// 整张图都是保护区，所以 pdfImagePixelFilter（深色主题反色）一个像素都不改。
Future<Uint8List?> pdfImageObjectPngBytes(PdfPageImageObject object) async {
  try {
    final PdfRawImage? raw = await object.loadImage();
    if (raw == null) return null;
    try {
      final ui.Image image = await raw.createImage(
        protectRects: <Rect>[
          Rect.fromLTWH(0, 0, raw.width.toDouble(), raw.height.toDouble()),
        ],
      );
      try {
        final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
        return png?.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      raw.dispose();
    }
  } catch (_) {
    return null;
  }
}

/// 把 PDF 页坐标（左下原点、y 向上、内容流坐标）翻成**显示页左上原点**的矩形。
/// 与旧 vendor/pdfrx_engine 的 _displayRect 逐行同一套公式（含旋转）。
({double left, double top, double right, double bottom}) _displayRect({
  required double left,
  required double bottom,
  required double right,
  required double top,
  required double contentWidth,
  required double contentHeight,
  required int rotation,
}) {
  final double vTop = contentHeight - top;
  final double vBottom = contentHeight - bottom;
  final (double l, double t, double r, double b) = switch (rotation & 3) {
    0 => (left, vTop, right, vBottom),
    1 => (contentHeight - vBottom, left, contentHeight - vTop, right),
    2 => (contentWidth - right, vTop, contentWidth - left, vBottom),
    _ => (vBottom, contentWidth - right, vTop, contentWidth - left),
  };
  return (left: l, top: t, right: r, bottom: b);
}

/// 取 [pagePoint]（页内左上原点、pt）命中的那一张图；没有命中返回 null。
///
/// 「命中」的判据全在 [pdfImageHitAt]：最内层（面积最小）优先，同面积取后画的。
/// 入参坐标必须已经是**页内**坐标（宿主那边要先减掉 pageRect.topLeft）。
Future<PdfImageObject?> pdfImageAtPointOf(PdfPage page, Offset pagePoint) async {
  final objects = await pdfPageImageObjectsOf(page);
  return pdfImageHitAt(objects, pagePoint);
}

/// 一次点击落在**哪一页、页内哪一点**（页内左上原点、pt）。
///
/// 文档坐标（[PdfViewerController.globalToDocument] 的那套）与页内 pt 是
/// **同一把尺**：宿主的各个 pdfLayout 都是直接按 page.width/height 把页摆在
/// 文档空间里的（旋转已含在 page.width/height 里），所以这里只平移、不缩放。
class PdfImageTapTarget {
  const PdfImageTapTarget({
    required this.pageIndex,
    required this.pageRect,
    required this.paperPoint,
  });

  /// 页索引（0 基，与 [PdfPage.pageNumber] - 1 同口径）。
  final int pageIndex;

  /// 这一页在文档坐标里的矩形（pt）。页间距不在任何一页的矩形里。
  final Rect pageRect;

  /// 页内坐标（左上原点、pt），可直接喂 [pdfImageAtPointOf]。
  final Offset paperPoint;

  @override
  String toString() => 'PdfImageTapTarget(page=$pageIndex, '
      'paper=${paperPoint.dx.toStringAsFixed(1)},'
      '${paperPoint.dy.toStringAsFixed(1)})';
}

/// 文档坐标点 → 命中页与页内点；落在页外（含页间距）返回 null。
///
/// 退化矩形（宽或高 ≤ 1pt）一律跳过：一屏/跨页档会把别的页摆到屏幕外，
/// 用 1×1 的哨兵矩形占位（kPdfOffscreen），它若参与命中就会把整屏的点都
/// 抢走。真页在 72dpi 下最小也有几十 pt，1pt 这条线不会误伤。
PdfImageTapTarget? pdfImageTapTargetOf(
  Offset documentPoint,
  List<Rect> pageLayouts,
) {
  for (var i = 0; i < pageLayouts.length; i++) {
    final Rect pageRect = pageLayouts[i];
    if (pageRect.width <= 1.0 || pageRect.height <= 1.0) continue;
    // 边界算命中（与 [PdfImageRect.contains] 同一口径）：正好点在页的右/下边
    // 那一像素上不该判成「没点到页」。Rect.contains 是右/下开区间，这里不用它。
    if (documentPoint.dx < pageRect.left || documentPoint.dx > pageRect.right) {
      continue;
    }
    if (documentPoint.dy < pageRect.top || documentPoint.dy > pageRect.bottom) {
      continue;
    }
    return PdfImageTapTarget(
      pageIndex: i,
      pageRect: pageRect,
      paperPoint: documentPoint - pageRect.topLeft,
    );
  }
  return null;
}

/// 一次点击的结论。
enum PdfImageTapVerdict {
  /// 第一击：照原样放行（不吞掉）。
  firstTap,

  /// 第二击但没落在图上：不吞掉。
  miss,

  /// 第二击且落在图上：吞掉这一击并开窗。
  open,
}

/// 双击看图的总判据：**只有第二击命中图片才开窗**。
///
/// 第一击永远 [PdfImageTapVerdict.firstTap]，与 [hit] 无关 —— 宿主保证第一击
/// 连字节都不取（命中要问 pdfium，是异步且要读 BMP 的），这样单击的原有行为
/// （选区、截图层）一个字节都不受影响。
PdfImageTapVerdict pdfImageTapVerdict({
  required bool secondTap,
  required PdfImageObject? hit,
}) {
  if (!secondTap) return PdfImageTapVerdict.firstTap;
  return hit == null ? PdfImageTapVerdict.miss : PdfImageTapVerdict.open;
}
