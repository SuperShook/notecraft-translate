// 惰性选区：「谁该接管这一下点击」的全部判据。
//
// 为什么单独成文件：这几条是**语义**，不是渲染。
// 泵不起 HybridScreen（它一进 initState 就开引擎），藏成私有方法就只剩
// 「实机上看着还行」这一种验证方式；提成顶层纯函数才能单测。
//
// 为什么把 `PagedPressTarget` 也搬过来：它原先住在 `paged_text_selection.dart`
// （3640 行的渲染文件）里，而读它的三个判据函数住在 25k 行的宿主里 ——
// **判据和它依赖的枚举分居两处**，改一处就得翻两个文件。现在收在一处。
library;

/// 一次左键按下落在纸上的哪儿。
///
/// 惰性选区（松手之后仍然留着）要求「按下别处才消失」，于是必须先回答一个问题：
/// **这一下按的是谁**。答案只有这一个枚举给，外壳的浮窗收起、选择层的「点一下」
/// 都读它 —— 各判一次的话，两种极端（点了没反应 / 一点就全清）就是这样长出来的。
enum PagedPressTarget {
  /// 按在选中态那条标记的蓝点上：整段手势归拖蓝点。
  handle,

  /// 按在**当前选区里**：什么都不做。惰性选区正是靠这一条活着的。
  selection,

  /// 按在一条已落下的标记上：抬起来才算「编辑它」（拖动仍可变成新选区）。
  mark,

  /// 按在空白纸上（含别的段落、页边距）：这一下要收选区。
  blank,
}

/// 按在纸上某处时，外壳该做什么。
enum PagedPressAction {
  /// 什么都不做（按在蓝点或本次选区里）。
  ignore,

  /// 退出「编辑已有标记」那一套，**片段留着**（按在一条已落下的笔记上）。
  dropSelectionKeepFragments,

  /// 只退出编辑态（按在纸面空白处，而按下时正在编辑一条笔记）。
  exitMarkEdit,

  /// 放弃这一轮摘录（按在纸面空白处，而按下时是「新建选区」态）。
  abandonFragments,
}

/// 「这一下按在纸上」的语义分派。
///
/// [target] 由 [pagedPressTarget] 在按下那一刻给出。两种「脏」情形只在这里被
/// 处理一次，于是不会出现「点了没反应」（判据漏了 blank）或「一点就全清」
/// （判据把所有落点都当成 blank）：
///   * [editingMark] = 按下那一刻在不在「编辑已有标记」态。**必须**用按下那一瞬
///     的值 —— 外壳在按下时就把这一态退掉了，抬起时再读已经是 false。
///   * [additive] = 这一下按着 Ctrl。那是「准备再攒一段」，不是放弃。
PagedPressAction pagedPressAction(
  PagedPressTarget target, {
  required bool editingMark,
  required bool additive,
}) {
  switch (target) {
    case PagedPressTarget.handle:
    case PagedPressTarget.selection:
      return PagedPressAction.ignore;
    case PagedPressTarget.mark:
      return PagedPressAction.dropSelectionKeepFragments;
    case PagedPressTarget.blank:
      // **Ctrl 追加优先于「退出编辑态」。**
      //
      // 顺序反了就会：点了一条笔记 → 按住 Ctrl 去别处拖选 → 这一下被判
      // exitMarkEdit → `_pagedSelectedMark` 当场被清 → 随后的选区回调里
      // mark=false，追加没有目标，只能退化成「新选一段」。
      // 日志实证：`SEL(E) additive=true mark=false`（Ctrl 读到了，目标没了）。
      if (additive) return PagedPressAction.ignore;
      if (editingMark) return PagedPressAction.exitMarkEdit;
      return PagedPressAction.abandonFragments;
  }
}

/// 浮窗的 TapRegion 报「按在工具条外面了」时，外壳该做什么。
enum PagedToolbarDismissAction {
  /// 什么都不做：这一下已经落在纸上，语义归选择层。
  ignore,

  /// 收起浮窗，片段留着（分页模式下不该发生的兜底；非分页就是常规收起）。
  dismissSelection,

  /// 收起浮窗 + 丢掉片段（分页模式按下纸外 = 这一轮摘录结束）。
  abandonFragments,
}

/// Esc 该收掉哪一层。
enum PagedEscapeAction {
  /// 什么都没有，让 Esc 落到底下的键位处理（Ctrl+Z 之类）。
  ignore,

  /// 只退出「编辑已有标记」态，新建摘录的片段不动。
  exitMarkEdit,

  /// 收浮窗 + 丢掉这一轮攒下的片段。
  abandonFragments,

  /// 只收浮窗（非分页那一侧）。
  dismissSelection,
}

/// Esc 的分派：**恰好收掉一层**，不多不少。
///
/// 三层嵌套是有顺序的（见 `_HybridScreenState._onKey`）：选中态在最外层，其次
/// 是攒下的片段，最后才是裸的浮窗。一次全清的话，「按错了再按回 Esc」就说不通
/// 了；一层都不清则会出现「按 Esc 没反应」。
PagedEscapeAction pagedEscapeAction({
  required bool markSelected,
  required bool hasToolbar,
  required bool hasFragments,
  // **批注选中也是一层**（审计 P2-9）：只选中了一条批注时按 Esc 原先是
  // `ignore`，用户感觉「Esc 没反应」。它收在最外层之下、片段之上 ——
  // 因为批注框可能正开着，Esc 先收它是符合直觉的那一步。
  bool annoSelected = false,
}) {
  if (!markSelected && !hasToolbar && !hasFragments && !annoSelected) {
    return PagedEscapeAction.ignore;
  }
  if (markSelected) return PagedEscapeAction.exitMarkEdit;
  if (hasFragments) return PagedEscapeAction.abandonFragments;
  return PagedEscapeAction.dismissSelection;
}

/// 「按在工具条外面」的语义分派。
///
/// [takenByPaper] 由选择层在同一次 PointerDown 里抢先立起：它在命中链里更深，
/// 一定先跑，所以这个判据不是「猜顺序」。见 `_HybridScreenState._onPagedPress`。
PagedToolbarDismissAction pagedToolbarDismissAction({
  required bool takenByPaper,
  required bool paged,
}) {
  if (takenByPaper) return PagedToolbarDismissAction.ignore;
  return paged
      ? PagedToolbarDismissAction.abandonFragments
      : PagedToolbarDismissAction.dismissSelection;
}