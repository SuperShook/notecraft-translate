import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(int page) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: page, bookKey: 'b', width: 2,
      points: <ui.Offset>[const ui.Offset(10, 10), const ui.Offset(40, 10)],
      pressures: <double>[1, 1],
    );

void main() {
  test('脏页只标被影响的那一页（撤销不再重写整本）', () {
    final InkController c = InkController()..enabled = true;
    c.commit(_s(0));
    c.commit(_s(5));
    c.markPagesSaved();
    c.undo();
    final Set<int> dirty = c.dirtyPages;
    // ignore: avoid_print
    print('DIRTYPAGE afterUndo=' + dirty.toString());
    expect(dirty, <int>{5}, reason: '撤销的是第 5 页那一笔，第 0 页不该变脏');
    c.markPagesSaved();
    c.redo();
    expect(c.dirtyPages, <int>{5});
  });
}
