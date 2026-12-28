// 视窗状态的**行为快照** —— 重构视窗模型的安全网。
//
// ## 为什么要有它（2026-11-17 复盘）
//
// 视窗模型重构我失败了三次，每次都是「看屏幕觉得对，一进双书就崩」。
// 根因：**「哪一格显示哪本书、页号多少、视窗树长什么样」这个状态零测试覆盖**。
//
// 现有 2104 条测试检查的是排版、页号算法、批注几何、设置编解码 —— 没有一条
// 检查双书状态。所以改完只能看屏幕，而屏幕一次只显示一个状态。
//
// 这个文件把「一次操作之后视窗应该是什么样」提成**纯数据 + 纯函数**，
// 于是重构前后可以逐字段对比。
//
// ## 快照装什么
//
// 只装**用户能看见的**和**渲染依赖的**：
//   · 格数（1 还是 2）
//   · 每格的书（key）
//   · 每格的排版档
//   · 每格拆没拆（格内拆分）
//   · 激活格
//
// 不装：滚动偏移、缩放倍率、页内锚点 —— 那些有自己的测试，且与视窗结构无关。
library;

import 'reader_view.dart' show ReaderViewMode;

/// 一格的可观察状态。
class PaneSnapshot {
  const PaneSnapshot({
    required this.bookKey,
    required this.mode,
    required this.innerSplit,
  });

  /// 这一格显示哪本书（null = 还没装）。
  final String? bookKey;

  /// 这一格的排版档（不含拆分）。
  final ReaderViewMode mode;

  /// 这一格拆没拆（格内拆分）。
  final bool innerSplit;

  @override
  String toString() =>
      'Pane(book=$bookKey, mode=${mode.name}, inner=$innerSplit)';

  @override
  bool operator ==(Object other) =>
      other is PaneSnapshot &&
      other.bookKey == bookKey &&
      other.mode == mode &&
      other.innerSplit == innerSplit;

  @override
  int get hashCode => Object.hash(bookKey, mode, innerSplit);
}

/// 整个视窗的可观察状态。
class ViewSnapshot {
  const ViewSnapshot({
    required this.panes,
    required this.activePane,
    required this.dualBook,
  });

  /// 各格状态。长度 1 = 单书；2 = 拆分/双书。
  final List<PaneSnapshot> panes;

  /// 激活格（0/1）。
  final int activePane;

  /// 是不是双书（两格都装了书）。
  final bool dualBook;

  int get paneCount => panes.length;

  /// 是不是拆分（两格）。
  bool get isSplit => panes.length > 1;

  /// 两格装的是不同的书。
  bool get isDifferentBooks {
    if (panes.length < 2) return false;
    final String? a = panes[0].bookKey;
    final String? b = panes[1].bookKey;
    return a != null && b != null && a != b;
  }

  @override
  String toString() => 'View(panes=$panes, active=$activePane, dual=$dualBook)';

  @override
  bool operator ==(Object other) {
    if (other is! ViewSnapshot) return false;
    if (other.activePane != activePane) return false;
    if (other.dualBook != dualBook) return false;
    if (other.panes.length != panes.length) return false;
    for (int i = 0; i < panes.length; i++) {
      if (other.panes[i] != panes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(panes), activePane, dualBook);
}