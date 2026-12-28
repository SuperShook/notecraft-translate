import 'dart:ui' show Rect, Size;

// 「这张图其实就是整页」的判据。
//
// 为什么要有它：扫描版 PDF 的每一页就是一张满页图 —— 双击页上任意一点都会命中
// 那唯一一个图片对象，于是「双击看图」变成「双击把整页原图放大一遍」，和直接缩放
// 页面没有增量，反而把单击唤回等行为挤掉（用户实测反馈：点哪里都会放大，要它何用）。
// 所以覆盖率过线的图按「这不是插图」处理，双击落空、交回原有行为。
//
// 0.85 这个阈值：真书里的整页扫描图覆盖率实测 ≥0.99（图框就是页面框）；而正常的
// 整幅插图常带图注、上下留白，覆盖率多在 0.5~0.8。取 0.85 把两类分开，而不是要求
// 恰好 1.0 —— 有些扫描件边上有 3~5% 的裁切白边。
const double kFullPageImageCoverage = 0.85;

/// [img]（纸面坐标）是否已经覆盖了 [page] 的绝大部分面积。
///
/// 退化输入（空矩形 / 零面积页）一律返回 false：判不出来的时候宁可照旧开窗，
/// 也不要静默吞掉用户的双击。
bool imgCoversPage(Rect img, Size page) {
  final double pageArea = page.width * page.height;
  if (pageArea <= 0 || img.width <= 0 || img.height <= 0) return false;
  return (img.width * img.height) / pageArea >= kFullPageImageCoverage;
}
