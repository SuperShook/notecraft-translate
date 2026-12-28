import '../../app/log.dart';
import '../ink/ink_layer.dart';
import 'global_undo.dart';
import 'undoable_step.dart';

/// **文档级撤销的唯一入口**：墨迹、笔记树、摘录、将来的 freespace 都往这里推，
/// `Ctrl+Z` 也只从这里走 —— 栈只有一条，顺序才是用户看到的那条时间线。
///
/// 墨迹那条路自己还留着"只追加 + 重放"的历史；这里存的是**适配器**：
/// 撤销时调 `ink.undo()`，由墨迹自己弹它的步。两者步数一一对应，
/// 前提是每次墨迹入栈都要通知这里（`InkController.onStep`）。
class DocumentUndo {
  DocumentUndo(this.ink) {
    ink.onStep = (UndoAction action) => _stack.push(_InkStep(ink, action));
  }

  final InkController ink;

  final GlobalUndoStack<UndoableStep> _stack = GlobalUndoStack<UndoableStep>();

  /// 最近一次撤销/重做动了什么（提示条用）。
  UndoAction? last;

  /// 每个入栈动作**当时**的描述（页号/前五个字/笔记名都在这里）。
  /// 撤销时不能从 step 重新构造：ValueStep.pages 恒为空，会把页号与文本丢掉，
  /// 于是提示退化成"笔记《书名》的…"，而且当页操作也被当成别页。
  final Map<UndoableStep, UndoAction> _meta =
      Map<UndoableStep, UndoAction>.identity();

  bool get canUndo => _stack.canUndo;
  bool get canRedo => _stack.canRedo;
  int get depth => _stack.undoDepth;

  /// 非墨迹动作（笔记树 / 摘录 / 画布…）入栈。
  void push(UndoableStep step,
      {required String verb,
      String? noteLabel,
      Set<int>? pages,
      Set<String>? books,
      String? snippet}) {
    _stack.push(step);
    last = UndoAction(
      verb: verb,
      what: step.what,
      pages: pages ?? step.pages,
      books: books ?? step.books,
      boardLabel: step.boardLabel,
      noteLabel: noteLabel,
      snippet: snippet,
    );
    _meta[step] = last!;
  }

  void undo() {
    final UndoableStep? step = _stack.popForUndo();
    if (step == null) {
      Log.instance.info('ink', 'UNDO-POP empty');
      return;
    }
    final UndoAction? meta = _meta[step];
    Log.instance.info('ink',
        'UNDO-POP kind=' +
            (step is _InkStep ? 'ink' : 'doc') +
            ' what=' +
            step.what +
            ' pages=' +
            ((meta?.pages ?? step.pages).length).toString() +
            ' snippet=' +
            (meta?.snippet ?? '-') +
            ' depth=' +
            _stack.redoDepth.toString());
    step.revert();
    if (step is _InkStep) {
      // 墨迹自己会写 lastAction（含页/书信息），这里跟着它。
      last = ink.lastAction;
    } else {
      // **用入栈时那份描述**：从 step 重建会丢掉页号与前五个字。
      final UndoAction? meta = _meta[step];
      last = meta == null
          ? UndoAction(
              verb: '撤销',
              what: step.what,
              pages: step.pages,
              books: step.books,
              boardLabel: step.boardLabel,
            )
          : UndoAction(
              verb: '撤销',
              what: meta.what,
              pages: meta.pages,
              books: meta.books,
              boardLabel: meta.boardLabel,
              noteLabel: meta.noteLabel,
              snippet: meta.snippet,
            );
    }
  }

  void redo() {
    final UndoableStep? step = _stack.popForRedo();
    if (step == null) return;
    step.apply();
    if (step is _InkStep) {
      last = ink.lastAction;
    } else {
      final UndoAction? meta = _meta[step];
      last = meta == null
          ? UndoAction(
              verb: '重做',
              what: step.what,
              pages: step.pages,
              books: step.books,
              boardLabel: step.boardLabel,
            )
          : UndoAction(
              verb: '重做',
              what: meta.what,
              pages: meta.pages,
              books: meta.books,
              boardLabel: meta.boardLabel,
              noteLabel: meta.noteLabel,
              snippet: meta.snippet,
            );
    }
  }

  void clear() => _stack.clear();
}

/// 墨迹步的适配器：真正的撤销/重做由 [InkController] 的"重放"完成。
class _InkStep implements UndoableStep {
  _InkStep(this.ink, this.action);

  final InkController ink;
  final UndoAction action;

  @override
  String get what => action.what;

  @override
  Set<int> get pages => action.pages;

  @override
  Set<String> get books => action.books;

  @override
  String? get boardLabel => action.boardLabel;

  @override
  void revert() => ink.undo();

  @override
  void apply() => ink.redo();
}
