/// **全局撤销栈**：一条栈装所有可撤销的东西（墨迹、摘录、笔记树关系）。
///
/// 为什么单独抽出来：墨迹那套现在是「只追加 + 重放」，而摘录/笔记树是
/// 「直接改数据 + 记住旧值」。两者共用的只有"栈"这一层语义：
///   push / undo（弹到重做）/ redo（压回来）/ 超上限时淘汰最老的。
///
/// 淘汰必须回调给使用方（墨迹那边要把它"压平进基线"），否则丢一步等于
/// 那一步的效果凭空消失 —— 这正是之前的真 bug。
class GlobalUndoStack<T> {
  GlobalUndoStack({this.maxDepth = 200, this.onEvict});

  final int maxDepth;

  /// 超出上限时，最老的一步被淘汰前先交给使用方处理（压平/丢弃）。
  final void Function(T step)? onEvict;

  final List<T> _undo = <T>[];
  final List<T> _redo = <T>[];

  /// 只读视图：重放需要按顺序遍历当前栈内的步（墨迹那条路在用）。
  List<T> get undoStepsView => List<T>.unmodifiable(_undo);

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoDepth => _undo.length;
  int get redoDepth => _redo.length;

  /// 入栈：新动作会清空重做栈（和所有编辑器一致）。
  void push(T step) {
    _undo.add(step);
    _redo.clear();
    _trim();
  }

  /// 撤销一步：弹出并进重做栈；没有可撤时返回 null。
  T? popForUndo() {
    if (_undo.isEmpty) return null;
    final T step = _undo.removeLast();
    _redo.add(step);
    return step;
  }

  /// 重做一步：弹出并回撤销栈；没有可重做时返回 null。
  T? popForRedo() {
    if (_redo.isEmpty) return null;
    final T step = _redo.removeLast();
    _undo.add(step);
    return step;
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }

  /// 丢弃当前的重做分支（新动作入栈时自动发生，这里给"手动清"留口）。
  void clearRedo() => _redo.clear();

  void _trim() {
    while (_undo.length > maxDepth) {
      final T oldest = _undo.removeAt(0);
      onEvict?.call(oldest);
    }
  }
}
