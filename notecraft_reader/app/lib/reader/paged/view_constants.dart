import 'dart:math' as math;

// 视图常量：**数值一律对齐 pdfrx**，不在这里自创。
//
// 依据（vendor/pdfrx/lib/src/widgets/sizing/pdf_viewer_size_delegate_legacy.dart:47-48）：
//   maxScale = 8.0, minScale = 0.1
// 滚轮步长依据（pdf_viewer_params.dart:78）：
//   scrollByMouseWheel = 0.2  —— 视口高度的 20% 为一格
//
// 为什么集中在这里：EPUB 与 PDF 的体感要一致，而一致的前提是**同一个数**。
// 以前这些数散在 paged_stage / hybrid_main 里各写一份（0.2/8.0、0.25/4.0 都有），
// 于是两边缩放上限不同、滚轮一格滚的量也不同。

/// 缩放下限（pdfrx `minScale`）。
const double kViewMinScale = 0.2;

/// 缩放上限（pdfrx `maxScale`）。
const double kViewMaxScale = 8.0;

/// 鼠标滚轮一格 = 视口高度的这个比例（pdfrx `scrollByMouseWheel`）。
const double kViewWheelStepRatio = 0.2;

/// Ctrl+滚轮的单次缩放因子：与 pdfrx `_onWheelDelta` 完全同一条公式。
///
/// pdfrx：`zoomFactor = -(dx + dy) / 120`，`rawScaleFactor = 1.2^zoomFactor`，
/// 再按 `scaleByPointerScale`（默认 1.0）阻尼。EPUB 旧实现固定 1.1，
/// 同样滚一格比 PDF 少放大一半（1.1 vs 1.2），用户并排对比必然露馅。
/// 本机宿主没有改 `scaleByPointerScale`，因此这里与默认 1.0 同值。
double viewWheelZoomFactor(double dx, double dy) {
  final double zoomFactor = -(dx + dy) / 120.0;
  if (!zoomFactor.isFinite) return 1.0;
  return math.pow(1.2, zoomFactor).toDouble();
}