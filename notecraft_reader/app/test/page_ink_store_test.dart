import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_ink_store.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(int page, double y) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: page, bookKey: 'bk', width: 3,
      color: const Color(0xFF111111),
      points: <ui.Offset>[for (int i = 0; i < 20; i++) ui.Offset(i * 2.0, y)],
      pressures: <double>[for (int i = 0; i < 20; i++) 0.5],
      traces: <EraseTrace>[
        if (page == 5) EraseTrace(<ui.Offset>[const ui.Offset(0, 20), const ui.Offset(30, 20)], 24),
      ],
    );

void main() {
  test('页存档：只写有笔迹的页、重读一致、擦痕跟着走', () async {
    final Directory dir = Directory.systemTemp.createTempSync('inkstore');
    final PageInkStore st = PageInkStore(dir);
    await st.save('bk', <Stroke>[_s(0, 10), _s(5, 20), _s(5, 40)]);
    final File p5 = File('${dir.path}/bk/pages/p00005.strokes');
    final File p0 = File('${dir.path}/bk/pages/p00000.strokes');
    final bool p5Exists = p5.existsSync();
    final bool p0Exists = p0.existsSync();
    final int pages = Directory('${dir.path}/bk/pages').listSync().length;
    final List<Stroke> back = await st.load('bk');
    final int traces = back
        .whereType<FreehandStroke>()
        .fold<int>(0, (int a, FreehandStroke s) => a + s.traces.length);
    await st.save('bk', <Stroke>[_s(0, 10)]);
    final bool p5Gone = !p5.existsSync();
    // ignore: avoid_print
    print('PAGEINK pages=' + pages.toString() +
        ' p0=' + p0Exists.toString() +
        ' p5=' + p5Exists.toString() +
        ' loaded=' + back.length.toString() +
        ' traces=' + traces.toString() +
        ' p5GoneAfterEmpty=' + p5Gone.toString());
    expect(pages, 2);
    expect(back.length, 3);
    expect(traces, 2, reason: '第 5 页两条笔迹各带一条轨迹，都要存下来');
    expect(p5Gone, isTrue, reason: '页上没有笔迹了 ⟹ 页文件删掉');
    dir.deleteSync(recursive: true);
  });
}
