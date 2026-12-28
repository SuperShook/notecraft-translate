// 撤销入口唯一性：工具条/右键菜单/键盘都只能走 _undoStep（全局栈）。
//
// lab 交叉检查发现：直调 _ink.undo() 与全局栈并存时，按钮撤一步后
// 全局栈顶仍是那步墨迹 ⟹ 再按 Ctrl+Z 会再撤一步。这条测试用源码断言
// 钉住"只有一个入口"，防止以后又有人顺手直调。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hybrid_main 里不存在直调 _ink.undo / _ink.redo', () {
    final String src =
        File('lib/hybrid_main.dart').readAsStringSync();
    final int undo = '_ink.undo'.allMatches(src).length;
    final int redo = '_ink.redo'.allMatches(src).length;
    expect(undo, 0, reason: '撤销必须走 _undoStep（全局栈）');
    expect(redo, 0, reason: '重做必须走 _undoStep（全局栈）');
  });

  test('_undoStep 是唯一入口，工具条与菜单都指向它', () {
    final String src = File('lib/hybrid_main.dart').readAsStringSync();
    expect(src.contains('onUndo: () => _undoStep(false)'), isTrue);
    expect(src.contains('onRedo: () => _undoStep(true)'), isTrue);
    expect(src.contains('canUndo: _undo.canUndo'), isTrue);
    expect(src.contains('canRedo: _undo.canRedo'), isTrue);
  });
}
