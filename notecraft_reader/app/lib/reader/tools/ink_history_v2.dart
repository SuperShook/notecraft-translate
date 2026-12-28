import 'dart:ui' show Offset;

import '../../app/log.dart';
import '../history/global_undo.dart';
import 'ink_model.dart';

/// 一版更简单但更晚到的笔迹历史，为「橡皮 = 遮罩 + 撤销栈只追加」而写。
class EraseStep {
  EraseStep(this.replaced, this.replacement);
  final List<Stroke> replaced;
  final List<Stroke> replacement;
}

class DrawStep {
  DrawStep(this.strokes);
  final List<Stroke> strokes;
}

class InkHistoryV2 {
  InkHistoryV2({this.maxDepth = 200});

  final int maxDepth;
  /// 栈本身抽到了 [GlobalUndoStack]：以后摘录/笔记树共用同一条栈。
  /// 淘汰回调 = 把最老的一步压平进基线（否则丢一步 = 它的效果凭空消失）。
  late final GlobalUndoStack<Object> _stack = GlobalUndoStack<Object>(
    maxDepth: maxDepth,
    onEvict: _foldIntoBase,
  );

  final List<Stroke> _base = <Stroke>[];

  bool get canUndo => _stack.canUndo;
  bool get canRedo => _stack.canRedo;
  int get undoDepth => _stack.undoDepth;
  int get redoDepth => _stack.redoDepth;

  /// 载入：整批进入基线，不占撤销步。
  void resetTo(Iterable<Stroke> strokes) {
    _base
      ..clear()
      ..addAll(strokes);
    _stack.clear();
  }

  void clear() {
    _base.clear();
    _stack.clear();
  }

  /// 可见内容 = 按顺序重放。draw 加、erase 隐藏被替换者并加替换品。
  List<Stroke> get strokes {
    final List<Stroke> out = <Stroke>[];
    final Set<Stroke> hidden = Set<Stroke>.identity();
    for (final Stroke st in _base) {
      if (!hidden.contains(st)) out.add(st);
    }
    for (final Object step in _stack.undoStepsView) {
      if (step is EraseStep) {
        hidden.addAll(step.replaced);
        out.removeWhere(hidden.contains);
        out.addAll(step.replacement);
      } else if (step is DrawStep) {
        for (final Stroke st in step.strokes) {
          if (!hidden.contains(st)) out.add(st);
        }
      }
    }
    return List<Stroke>.unmodifiable(out);
  }

  int get strokeCount => strokes.length;

  /// 落笔：追加一步（可一次多条）。
  void push(Iterable<Stroke> strokes) {
    final List<Stroke> list = List<Stroke>.unmodifiable(strokes);
    if (list.isEmpty) return;
    Log.instance.info('ink',
        'STEP-PUSH draw n=' + list.length.toString() + ' depth=' + (_stack.undoDepth + 1).toString());
    _stack.push(DrawStep(list));
  }

  /// 擦除：只追加一步，**绝不改写已有的步**。
  void erase(Iterable<Stroke> replaced, [List<Stroke> replacement = const <Stroke>[]]) {
    final List<Stroke> gone = List<Stroke>.unmodifiable(replaced);
    if (gone.isEmpty) return;
    Log.instance.info('ink',
        'STEP-PUSH erase gone=${gone.length} repl=${replacement.length} '
        'depth=' + (_stack.undoDepth + 1).toString());
    _stack.push(EraseStep(gone, List<Stroke>.unmodifiable(replacement)));
  }

  // ---- 兼容旧控制器的入口（内部仍是「只追加 + 重放」）----
  void pushAll(Iterable<Stroke> strokes) => push(strokes);

  void eraseWithReplacement(Iterable<Stroke> victims, List<Stroke> repl) =>
      erase(victims, repl);

  List<Stroke> strokesInPane(int pane) =>
      List<Stroke>.unmodifiable(strokes.where((Stroke st) => st.pane == pane));

  /// v2 不需要手动还原：撤销=弹步，可见链重放。
  void restoreErased(Object? step) {}

  /// 烘焙暂不参与（等烘焙那一轮再设计），恒返回 0。
  int bakeErased({int keepDepth = 0}) => 0;
  Object? undo() {
    final Object? step = _stack.popForUndo();
    if (step == null) return null;
    return step;
  }

  Object? redo() {
    final Object? step = _stack.popForRedo();
    if (step == null) return null;
    return step;
  }

  /// 把一步的效果永久写进基线（之后不再需要重放它）。
  void _foldIntoBase(Object step) {
    if (step is DrawStep) {
      for (final Stroke s in step.strokes) {
        if (!_base.contains(s)) _base.add(s);
      }
      return;
    }
    if (step is EraseStep) {
      final Set<Stroke> gone = step.replaced.toSet();
      _base.removeWhere(gone.contains);
      for (final Stroke s in step.replacement) {
        if (!_base.contains(s)) _base.add(s);
      }
    }
  }
}
