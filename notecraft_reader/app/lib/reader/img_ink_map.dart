// 看图窗涂鸦 → 页内墨迹：坐标 / 线宽的纯换算（无 widget、无全局状态）。
//
// 为什么单独一个文件：宿主 _commitImgInk 里会出错的三件事 —— 归一化点落到
// 纸面哪里、线宽缩成多少、退化矩形怎么办 —— 都在这里，测试不必造整个宿主
// （而宿主本身也靠这几个函数，没有第二份换算）。
//
// 坐标系：输入是 ImgViewerStroke 的**图片归一化坐标**（0..1，分母是插图的
// 自然像素盒，见 img_viewer.dart:87），输出是**纸张点**（与 InkController
// 里 Stroke.points 同口径）。

import 'package:flutter/painting.dart';

import 'img_viewer.dart';
import 'tools/ink_model.dart';

/// 页内墨迹线宽下限（pt）：看图窗里 3px 的笔落在 300pt 宽的图上只有 0.01，
/// 缩回纸上会细到亚像素（打印/截图里直接消失）。0.6pt ≈ 0.8px，肉眼仍在。
const double kImgInkMinWidthPt = 0.6;

/// 上限（pt）：极端放大（viewport 宽 / 图片宽 上百倍）时不让一笔铺满整页。
const double kImgInkMaxWidthPt = 40.0;

/// 相邻采样点去重阈值（pt）：插值/浮点误差造成的重复点会进折线绘制与
/// 压感插值，白白拉长点数；0.05pt 远小于一个像素，删掉不改变观感。
const double kImgInkDedupPt = 0.05;

/// 矩形能不能用来换算（宽高都 > 0 且有限）。
///
/// 退化矩形来自「插图在纸上量不到尺寸」这类异常（图还没排版、图宽高为 0、
/// 纸张被裁成一条线），此时任何比例换算都没有意义 —— 三个换算函数各自的
/// 兜底见下。
bool imgInkRectDegenerate(Rect paperRect) =>
    !paperRect.left.isFinite ||
    !paperRect.top.isFinite ||
    !paperRect.width.isFinite ||
    !paperRect.height.isFinite ||
    paperRect.width <= 0 ||
    paperRect.height <= 0;

/// 图片归一化点 → 纸张点：按矩形宽高等比缩放，再夹进矩形闭区间。
///
/// 夹的原因是浮点：norm=1.0 时 x 可能算出 right+1e-15，落到纸外的一个点上
/// 会被判空笔迹的人当成「图外的墨」。退化矩形返回左上角（一个确定的点，
/// 宁可墨堆在原点，也不要 NaN 进笔迹——NaN 会污染 bounds 与判空）。
Offset imgInkNormToPaper(Offset norm, Rect paperRect) {
  if (imgInkRectDegenerate(paperRect)) {
    return paperRect.topLeft.isFinite ? paperRect.topLeft : Offset.zero;
  }
  final double x = paperRect.left + norm.dx * paperRect.width;
  final double y = paperRect.top + norm.dy * paperRect.height;
  final double cx =
      x < paperRect.left ? paperRect.left : (x > paperRect.right ? paperRect.right : x);
  final double cy =
      y < paperRect.top ? paperRect.top : (y > paperRect.bottom ? paperRect.bottom : y);
  return Offset(cx, cy);
}

/// 一整串归一化点 → 纸张点，顺带删掉与上一个点距离 < [kImgInkDedupPt] 的点。
///
/// 退化矩形返回**空列表**：没有尺寸就画不出一条有意义的笔迹，返回单点只会
/// 在纸角留下一堆点状墨。
///
/// [keptIndices] 非 null 时把「留下的点在输入里的下标」写进去：压感是逐点的，
/// 去重删了点，压感列表必须跟着删同几个 —— 否则第 5 个点的压力会装到第 3 个
/// 点上，整条的粗细沿笔画错位。
List<Offset> imgInkPointsToPaper(
  List<Offset> normPoints,
  Rect paperRect, {
  List<int>? keptIndices,
}) {
  if (imgInkRectDegenerate(paperRect)) return const <Offset>[];
  final List<Offset> out = <Offset>[];
  for (int i = 0; i < normPoints.length; i++) {
    final Offset p = imgInkNormToPaper(normPoints[i], paperRect);
    if (out.isNotEmpty && (p - out.last).distance < kImgInkDedupPt) continue;
    out.add(p);
    keptIndices?.add(i);
  }
  return out;
}

/// 逐点压感按去重结果重排。源缺失或长度与点列不符 ⟹ null（宁可没有压感，也
/// 不让原生笔按错位的值画粗细）。
List<double>? imgInkPressuresKept(
  List<double>? pressures,
  int pointCount,
  List<int> keptIndices,
) {
  if (pressures == null || pressures.length != pointCount) return null;
  return <double>[for (final int i in keptIndices) pressures[i]];
}

/// 擦除遮挡（归一化）→ 纸张坐标的 [EraseCircle]。
///
/// 半宽/半高分开乘：在归一化空间里 x 除以图宽、y 除以图高，混用会把圆擦成
/// 椭圆。半径与半高都要夹到纸面的合理量级，退化时返回空（不擦比乱擦好）。
List<EraseCircle> imgInkErasedToPaper(
  List<ImgViewerEraseCircle>? erased,
  Rect paperRect,
) {
  if (erased == null || erased.isEmpty) return const <EraseCircle>[];
  if (imgInkRectDegenerate(paperRect)) return const <EraseCircle>[];
  final List<EraseCircle> out = <EraseCircle>[];
  for (final ImgViewerEraseCircle c in erased) {
    final double r = imgInkWidthToPaper(c.radiusNorm, paperRect);
    final double hh = imgInkWidthToPaper(c.halfHNorm, paperRect);
    if (r <= 0 || hh <= 0) continue;
    out.add(EraseCircle(
      imgInkNormToPaper(c.center, paperRect),
      r,
      halfH: hh,
      corner: (c.cornerNorm * paperRect.width).clamp(0.0, r),
    ));
  }
  return out;
}

/// 归一化线宽（相对图片宽）→ 纸张线宽（pt），夹在 [kImgInkMinWidthPt]..[kImgInkMaxWidthPt]。
///
/// 退化矩形返回下限：0 宽的笔迹在判空里等于不存在，用户看到的是「涂了没了」。
double imgInkWidthToPaper(double widthNorm, Rect paperRect) {
  if (imgInkRectDegenerate(paperRect)) return kImgInkMinWidthPt;
  final double w = widthNorm * paperRect.width;
  if (!w.isFinite || w <= 0) return kImgInkMinWidthPt;
  if (w < kImgInkMinWidthPt) return kImgInkMinWidthPt;
  if (w > kImgInkMaxWidthPt) return kImgInkMaxWidthPt;
  return w;
}

/// 看图窗回传的一整组笔迹 → 可以直接进墨迹栈的 [FreehandStroke] 列表。
///
/// 放在这里（而不是只写在宿主的 private 方法里）是为了让「生成的笔迹字段
/// 对不对」能单独测：宿主那条路只剩「建列表 + 提交 + 打日志」。
///
/// 跳过：橡皮轨迹（[ImgViewerStroke.eraserApplied]，它只是预览，产墨的是被
/// 擦掉的那些笔）与换算后没有点的笔迹（退化矩形 / 空点列）。
List<FreehandStroke> imgInkToStrokes({
  required List<ImgViewerStroke> strokes,
  required Rect paperRect,
  required int pane,
  required int page,
  required String bookKey,
  InkTool tool = InkTool.pen,
}) {
  final List<FreehandStroke> out = <FreehandStroke>[];
  if (imgInkRectDegenerate(paperRect)) return out;
  for (final ImgViewerStroke s in strokes) {
    if (s.eraserApplied) continue;
    final List<int> keep = <int>[];
    final List<Offset> pts =
        imgInkPointsToPaper(s.points, paperRect, keptIndices: keep);
    if (pts.isEmpty) continue;
    // 压感与擦痕是「原生笔迹在纸上长什么样」的全部依据：不带走，纸面就退回
    // 一条等宽折线（看图窗里看到的粗细变化、橡皮切口全丢）。
    final List<double>? pr = imgInkPressuresKept(s.pressures, s.points.length, keep);
    final List<EraseCircle> cut = imgInkErasedToPaper(s.erased, paperRect);
    out.add(FreehandStroke(
      tool: tool,
      pane: pane,
      page: page,
      bookKey: bookKey,
      points: pts,
      color: s.color,
      width: imgInkWidthToPaper(s.widthNorm, paperRect),
      pressures: pr,
      erased: cut,
    ));
  }
  return out;
}
