import 'dart:math' as math;
import 'dart:ui' show Size;

// 插入图片的初始尺寸规则（用户裁定 2026-11-06）。
//
// 为什么要有它：插图落进页面时如果按原始像素显示，扫描页上的大图会直接铺满甚至
// 超出可视区，用户第一眼看到的是「一块糊在纸上的巨图」而不是内容；反过来如果一律
// 缩到固定大小，小图标（比如页边 40px 的小箭头）会被放大成一片马赛克。
// 所以规则只管两件事：上限（面积不超过页面的 1/4）与「绝不放大」，
// 两者之间不做强行归一 —— 小图原样、大图等比缩，位置由调用方决定。

/// 插入图片的初始面积上限：页面面积的 1/4（用户裁定 2026-11-06）。
const double kInsertImageMaxAreaRatio = 0.25;

/// 像素 → pt 的换算系数：屏幕 96dpi，1px = 1/96 inch = 72/96 pt = 0.75pt。
const double _kPxToPt = 72 / 96;

/// 原始像素 [imgPx] 落进页面积 [pagePt]（pt）时应该用的初始显示尺寸。
///
/// 规则：原图换算后已 ≤ 上限 ⟹ 原尺寸显示，**绝不放大**；
/// 超过上限 ⟹ 等比缩到面积恰为上限（宽高同乘一个系数 k = sqrt(上限/原面积)，
/// 这样 k*w * k*h = k²*原面积 = 上限，比例天然保持不变）。
/// 返回值只描述尺寸；放置时以原点为左上角即可。
/// 输入非法（宽高 <=0 / NaN / 无穷，或换算后溢出）返回 null：判不出来的时候
/// 交回调用方按自己的兜底走，也不要悄悄塞一个 0×0 的尺寸进文档。
Size? fitInitialInsert({required Size imgPx, required Size pagePt}) {
  if (!_isFinitePositive(imgPx.width) || !_isFinitePositive(imgPx.height)) {
    return null;
  }
  if (!_isFinitePositive(pagePt.width) || !_isFinitePositive(pagePt.height)) {
    return null;
  }
  final double widthPt = imgPx.width * _kPxToPt;
  final double heightPt = imgPx.height * _kPxToPt;
  if (!_isFinitePositive(widthPt) || !_isFinitePositive(heightPt)) return null;
  final double naturalArea = widthPt * heightPt;
  final double maxArea =
      pagePt.width * pagePt.height * kInsertImageMaxAreaRatio;
  if (!(maxArea > 0) || !maxArea.isFinite) return null;
  // 没超上限：原尺寸返回。这条路径必须在前面，任何情况下都不允许出现放大。
  if (naturalArea <= maxArea) return Size(widthPt, heightPt);
  // 超上限：宽高同乘 k，面积恰好等于上限，宽高比不变。
  final double k = math.sqrt(maxArea / naturalArea);
  return Size(widthPt * k, heightPt * k);
}

bool _isFinitePositive(double v) => v > 0 && v.isFinite;
