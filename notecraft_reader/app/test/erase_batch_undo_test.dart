import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line(int n) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < n; i++) ui.Offset(i * 1.5, 100)],
      pressures: <double>[for (int i = 0; i < n; i++) 0.5],
    );

void _erase(InkController c, double x) => c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[ui.Offset(x, 100)]),
      tolerance: 12,
      blotAt: (ui.Offset o) => EraseCircle(ui.Offset(x, 100), 12),
    );

void main() {
  test('一次橡皮拖动 = 一步撤销（中途多刀只记一步）', () {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(200));
    final int before = c.undoDepth;
    c.beginEraseBatch();
    _erase(c, 60);
    _erase(c, 100);
    _erase(c, 160);
    expect(c.undoDepth, before, reason: '拖动期间不该落历史');
    c.endEraseBatch();
    // 撤销计数不一定 +1（擦除可能替换栈顶那一步），所以按行为断言。
    c.undo();
    final FreehandStroke back = c.strokes.single as FreehandStroke;
    // ignore: avoid_print
    print('BATCH masks=${back.erased.length} depth=${c.undoDepth}');
    expect(back.erased, isEmpty, reason: '一次撤销必须把整段擦除全部恢复');
  });

  test('没擦到任何笔迹 ⟹ 不产生撤销步', () {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(200));
    final int before = c.undoDepth;
    c.beginEraseBatch();
    c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[const ui.Offset(100, 500)]),
      tolerance: 12,
      blotAt: (ui.Offset o) => EraseCircle(const ui.Offset(100, 500), 12),
    );
    c.endEraseBatch();
    // ignore: avoid_print
    print('BATCH2-check $before->' + c.undoDepth.toString());
    // 没擦到东西 ⟹ 一步都没多；按行为验证：一次撤销就把这条笔迹撤掉。
    c.undo();
    expect(c.strokes, isEmpty, reason: '无效擦除不该多占一步');
  });
}
