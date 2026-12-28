// EPUB stage 内的唯一 pointer owner 几何。
//
// 一个独立 PagedScrollStage 可能包含：
//   - single: 一张纸
//   - spread: 两张并排纸
//   - scroll/spreadScroll: 多张纸
//
// 这些纸共享一个 owner。split / splitHorizontal 则各自创建自己的 owner。
//
// 这个模块只做「全局点属于哪张纸」：不处理手势、不处理滚动、不访问 Flutter
// widget 状态。这样模式矩阵可以单测，真正的 stage 接入也不会再各处手写判定。
import 'dart:ui' show Offset, Rect;

/// 一张当前参与命中的纸。
class PagedStagePaperHitTarget {
  const PagedStagePaperHitTarget({
    required this.id,
    required this.page,
    required this.rect,
    this.column = 0,
    this.measureRect,
  });

  final String id;
  final int page;
  final Rect rect;
  final Rect? Function()? measureRect;
  final int column;
}

/// 一个独立 PagedScrollStage 的纸张 owner。
///
/// 约束：targets 必须来自**同一 stage 的当前帧**，不能把 split 的两个 stage
/// 混在一起。调用方负责按当前滚动/缩放重建 targets。
class PagedStagePointerOwner {
  PagedStagePointerOwner({this.edgeTolerance = 8});

  final double edgeTolerance;
  List<PagedStagePaperHitTarget> _targets = const <PagedStagePaperHitTarget>[];

  /// 替换当前帧的纸张几何。targets 的顺序不参与判定。
  void updateTargets(Iterable<PagedStagePaperHitTarget> targets) {
    _targets = List<PagedStagePaperHitTarget>.unmodifiable(targets);
  }

  /// 更新一张纸的当前屏幕矩形，供每个纸层在命中前登记。
  void updateTarget(PagedStagePaperHitTarget target) {
    final List<PagedStagePaperHitTarget> next = <PagedStagePaperHitTarget>[
      for (final t in _targets)
        if (t.id != target.id) t,
      target,
    ];
    _targets = List<PagedStagePaperHitTarget>.unmodifiable(next);
  }

  /// 纸张从当前 stage 卸载时注销其 target，避免旧矩形继续抢归属。
  void removeTarget(String id) {
    _targets = List<PagedStagePaperHitTarget>.unmodifiable(<PagedStagePaperHitTarget>[
      for (final target in _targets)
        if (target.id != id) target,
    ]);
  }

  List<PagedStagePaperHitTarget> get targets => _targets;

  /// 返回全局点唯一归属的纸；纸缝和纸外返回 null。
  ///
  /// 纸边容差只用于「纸边附近仍属于这张纸」，不允许两张纸在重叠容差区
  /// 同时命中：先按严格 rect 命中，只有严格命中失败才使用容差，避免双页
  /// 相邻边界出现随机归属。
  PagedStagePaperHitTarget? hitTest(Offset global) {
    _targets = <PagedStagePaperHitTarget>[
      for (final target in _targets)
        if (target.measureRect == null) target
        else if (target.measureRect!() case final Rect rect)
          PagedStagePaperHitTarget(id: target.id, page: target.page,
              column: target.column, rect: rect, measureRect: target.measureRect),
    ];
    for (final target in _targets) {
      if (target.rect.contains(global)) return target;
    }
    PagedStagePaperHitTarget? near;
    for (final target in _targets) {
      if (!target.rect.inflate(edgeTolerance).contains(global)) continue;
      if (near != null) return null;
      near = target;
    }
    return near;
  }
}
