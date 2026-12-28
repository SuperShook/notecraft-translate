//
// ## 动作族谱（以后新功能照这个归类，别再另起一套）
//
// | 族 | what | pages/books | boardLabel | revert / apply |
// |---|---|---|---|---|
// | 墨迹·画 | 笔画 | 有 | null | 空（靠重放） |
// | 墨迹·擦 | 橡皮 | 有 | null | 空（靠重放） |
// | 摘录 | 摘录 | 有 | null | 删/加那条摘录 |
// | 笔记树·新增/删除 | 新建 / 删除 | 空 | null | 删/加节点 |
// | 笔记树·移动/重排 | 移动 | 空 | null | 还原父级与顺序 |
// | 改名（提交时） | 改名 | 空 | null | 写回旧名 |
// | 插入图片/文字 | 插入图片 / 插入文字 | 有 | null | 删除该对象 |
// | 套索移动/缩放 | 移动 / 缩放 | 有 | null | 写回旧几何 |
// | 样式修改（颜色/线宽） | 改样式 | 有 | null | 写回旧样式 |
// | 自由画布 | 任意 | 空 | 画布名 | 各自实现 |
//
// **一次用户手势 = 一个动作**：涉及多个对象时用 CompositeStep 包起来，
// 只入栈一步（套索移 5 笔 = 1 步，插入图片 + 建笔记 = 1 步）。
//
/// **可撤销动作的统一接口**：全局栈只认这一层，不认具体是墨迹、摘录、
/// 笔记树还是自由画布（freespace）。
///
/// 两类实现方式并存（这是有意的）：
///   · 墨迹：只追加 + 重放（[InkHistoryV2] 的做法），不提供 apply/revert；
///   · 其它：直接改数据 + 记住旧值，靠 [revert] / [apply] 成对实现。
/// 栈只负责顺序与淘汰，怎么恢复交给动作自己。
abstract class UndoableStep {
  /// 人看的对象名：'笔画' / '橡皮' / '摘录' / '移动' …
  String get what;

  /// 涉及的页号（0 基）。没有页码语义的动作返回空集（笔记树、自由画布）。
  Set<int> get pages;

  /// 涉及的书键。同上，没有就返回空集。
  Set<String> get books;

  /// 自由画布 / 其它"非书"容器上的动作，返回它的名字；返回 null 表示按书+页描述。
  String? get boardLabel => null;

  /// 撤销（恢复到这一步之前）。墨迹那条路不实现，栈也不调用它。
  void revert() {}

  /// 重做（重新应用这一步）。同上。
  void apply() {}
}

/// **组合动作**：一次用户操作产生多个子动作时，只入栈一步。
///
/// 典型场景：
///   · 套索选中 5 条笔迹后整体移动 → 5 个位移子动作 = 1 步
///   · 「插入图片 + 自动建一条笔记」 → 2 个子动作 = 1 步
///   · 批量删除 / 批量改样式
///
/// 撤销按**逆序**回滚（先做的后撤），否则依赖关系会错。
class CompositeStep implements UndoableStep {
  CompositeStep({required this.what, required List<UndoableStep> children})
      : children = List<UndoableStep>.unmodifiable(children);

  @override
  final String what;

  final List<UndoableStep> children;

  @override
  Set<int> get pages => <int>{for (final UndoableStep c in children) ...c.pages};

  @override
  Set<String> get books =>
      <String>{for (final UndoableStep c in children) ...c.books};

  @override
  String? get boardLabel {
    // 只有一个子动作带画布名时才透传；混合容器就不写画布（免得误导）。
    final Set<String?> labels =
        <String?>{for (final UndoableStep c in children) c.boardLabel};
    if (labels.length != 1) return null;
    return labels.first;
  }

  @override
  void revert() {
    for (final UndoableStep c in children.reversed) {
      c.revert();
    }
  }

  @override
  void apply() {
    for (final UndoableStep c in children) {
      c.apply();
    }
  }
}

/// **值快照动作**：最省事、最不容易错的一类恢复方式 —— 记住改前/改后的整份值。
///
/// 适用：笔记树（不可变结构，`moveNote` 直接返回新树）、设置、样式表。
/// 不适用：大对象（整本书的墨迹）——那类走重放。
///
/// [displayName] 是给提示条用的对象名（笔记名 / 画布名 …）；为空则提示条按书+页写。
class ValueStep<T> implements UndoableStep {
  ValueStep({
    required this.what,
    required this.before,
    required this.after,
    required this.onApply,
    this.displayName,
  });

  @override
  final String what;

  final T before;
  final T after;

  /// 把某一份值塞回运行时（UI + 持久层由调用方决定）。
  final void Function(T value) onApply;

  final String? displayName;

  @override
  Set<int> get pages => const <int>{};

  @override
  Set<String> get books => const <String>{};

  @override
  String? get boardLabel => null;

  @override
  void revert() => onApply(before);

  @override
  void apply() => onApply(after);
}
