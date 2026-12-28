/// EPUB 分页阅读位置的**唯一换算**：视口像素偏移 ↔ (页, 页内纸张 Y)。
///
/// 为什么要单独一个纯模块（用户 2026-11-13：「你他妈重构 epub 吧，全是 bug」）：
///
/// 分页舞台里同一件事写了三遍，每遍都自己算：
///   · `_jumpToCurrent`（跳页/锚点落位）
///   · 首帧落位（`_firstFrameLanded`）
///   · `_reportRow`（滚动后反算"现在在第几页的哪个 Y"）
/// 三处只要有一处符号/边距写错，就出现：开书退一页、进退双书跑页、闪一帧。
/// 历史 bug 全部长在这条换算上（台账 R35/R37/R40/R41）。
///
/// 现在只允许这一个文件回答"偏移是多少 / 现在在哪"，舞台只调用它。
///
/// 口径（与引擎一致）：
///   · `rowOffset` = 该页所在行在内容盒里的**像素**起点；
///   · `pad` = 内容盒上方的 kReaderPad；
///   · `contentOriginY` = 页上边距（纸张坐标）；
///   · `zoom` = 纸张缩放（屏幕 px / 纸张 pt）。
///
/// 公式：
///   offset(anchorY) = rowOffset + pad + (anchorY + contentOriginY) * zoom
///   anchorY(offset) = (offset - pad - rowOffset) / zoom - contentOriginY
library;

import 'dart:math' as math;

/// 一次换算所需的几何。全部由调用方给出（本模块不读任何全局状态）。
class EpubViewport {
  const EpubViewport({
    required this.rowOffset,
    required this.zoom,
    required this.pad,
    required this.contentOriginY,
  });

  /// 该页行首在内容盒里的像素位置。
  final double rowOffset;

  /// 纸张缩放（屏幕逻辑像素 / 纸张 pt）。必须 > 0。
  final double zoom;

  /// 内容盒上方的固定留白（kReaderPad）。
  final double pad;

  /// 页上边距（纸张坐标系）。
  final double contentOriginY;

  bool get isUsable => zoom > 0.0001;

  /// 把「页内纸张 Y」（正文区坐标，与 jumpPaperY 同单位）换算成滚动偏移。
  ///
  /// 结果未夹取；调用方按内容盒边界夹。
  double offsetFor(double anchorPaperY) =>
      rowOffset + pad + (anchorPaperY + contentOriginY) * zoom;

  /// 反向：当前滚动偏移对应页内的哪个纸张 Y。
  double anchorPaperYFor(double offset) {
    if (!isUsable) return 0;
    final double y = (offset - pad - rowOffset) / zoom - contentOriginY;
    return y < 0 ? 0 : y;
  }
}

/// 把纸张 Y 夹进 [0, 页高]（页高 = 纸张高度与正文区高度的差由引擎给）。
double clampPaperY(double y, double pagePaperHeight) {
  if (!y.isFinite) return 0;
  final double maxY = math.max(0, pagePaperHeight);
  if (y < 0) return 0;
  if (y > maxY) return maxY;
  return y;
}
