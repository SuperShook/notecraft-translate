// test/ocr/span_split_test.dart
// det 把「同一 y 上相隔一段空白的两段文字」并成一个框时的切分判据单测。
//
// 覆盖：普通单行不得切 / 两段并排（空白+字号台阶+页级列边缘）才切 /
//      缺任何一条证据都不切（无列边缘族、字号相同、右侧尾随小块、字数太少）。
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/span_split.dart';
import 'package:flutter_test/flutter_test.dart';

/// 白底黑字的合成裁剪图。
RgbImage _canvas(int w, int h) {
  final img = RgbImage(w, h, Uint8List(w * h * 3)..fillRange(0, w * h * 3, 255));
  return img;
}

/// 画一段「文字」：x∈[x0,x1)，行范围 [top, top+height)，笔画宽 3 空 3。
void _run(RgbImage img, int x0, int x1, int top, int height) {
  for (var x = x0; x < x1; x++) {
    if ((x - x0) % 6 >= 3) continue;
    for (var y = top; y < top + height; y++) {
      img.setPixel(x, y, 0, 0, 0);
    }
  }
}

/// 页内其它框的列边缘：把右边缘都放在 [x] 上，模拟「切点就是这一页的栏边界」。
ColumnEdgeIndex _edgesAt(double x, {int count = 8, double minX = 40}) =>
    ColumnEdgeIndex.of(<List<double>>[
      for (var i = 0; i < count; i++) <double>[minX, 100.0 + i * 40, x, 140.0 + i * 40],
    ]);

void main() {
  test('普通单行（行内均匀小间隙、两侧同高）不切', () {
    final img = _canvas(400, 40);
    _run(img, 10, 390, 6, 28);
    final cut = findSpanCut(img, textLength: 30, boxMinX: 10, edges: _edgesAt(300));
    expect(cut, isNull);
  });

  test('两段并排 + 字号台阶 + 列边缘族 → 在空白带中线切开', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34); // 左半：正文（高 34）
    _run(img, 340, 590, 10, 24); // 右半：图注（高 24），空白带 [300,340)
    final cut =
        findSpanCut(img, textLength: 40, boxMinX: 10, edges: _edgesAt(310));
    expect(cut, isNotNull);
    expect(cut!.gapStart, 300);
    expect(cut.gapEnd, 340);
    expect(cut.cut, 320);
  });

  test('同一张图但没有列边缘族（页内只有本框）→ 不切', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34);
    _run(img, 340, 590, 10, 24);
    final cut = findSpanCut(img, textLength: 40, boxMinX: 10, edges: _edgesAt(900));
    expect(cut, isNull);
  });

  test('两侧字号相同（没有字号台阶）→ 不切', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34);
    _run(img, 340, 590, 4, 34);
    final cut =
        findSpanCut(img, textLength: 40, boxMinX: 10, edges: _edgesAt(310));
    expect(cut, isNull);
  });

  test('右侧只是很窄的尾随小块（<25% 框宽）→ 不切', () {
    final img = _canvas(600, 44);
    _run(img, 10, 500, 4, 34);
    _run(img, 520, 560, 10, 24);
    final cut =
        findSpanCut(img, textLength: 30, boxMinX: 10, edges: _edgesAt(510));
    expect(cut, isNull);
  });

  test('字数太少（< minChars）→ 不切', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34);
    _run(img, 340, 590, 10, 24);
    final cut =
        findSpanCut(img, textLength: 5, boxMinX: 10, edges: _edgesAt(310));
    expect(cut, isNull);
  });

  test('全白框（没有墨迹）→ 不切', () {
    final img = _canvas(600, 44);
    final cut =
        findSpanCut(img, textLength: 40, boxMinX: 10, edges: _edgesAt(310));
    expect(cut, isNull);
  });

  // ---------- 跨栏路（同字号双栏）与页级栏间空隙 ----------

  test('页级栏间空隙：右边缘族 + 左边缘族同时出现才算栏线', () {
    final boxes = <List<double>>[
      for (var i = 0; i < 5; i++) <double>[40, 100.0 + i * 40, 300, 130.0 + i * 40],
      for (var i = 0; i < 5; i++) <double>[340, 100.0 + i * 40, 600, 130.0 + i * 40],
    ];
    final g = PageGutters.of(boxes);
    expect(g.count, 1);
    expect(g.starts[0], closeTo(300, 0.01));
    expect(g.ends[0], closeTo(340, 0.01));
    expect(g.overlapsAny(250, 400), isTrue);
    expect(g.overlapsAny(40, 300), isFalse);
  });

  test('只有一侧边缘族（单栏行尾参差）→ 不算栏间空隙', () {
    final boxes = <List<double>>[
      for (var i = 0; i < 8; i++) <double>[40, 100.0 + i * 40, 300, 130.0 + i * 40],
    ];
    expect(PageGutters.of(boxes).count, 0);
  });

  test('两段并排 + 同字号（没有字号台阶）+ 页级空隙覆盖空白带 → 跨栏切开', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34); // 左栏行尾
    _run(img, 340, 590, 4, 34); // 右栏行首（同字号）
    final gutters = PageGutters.of(<List<double>>[
      for (var i = 0; i < 5; i++) <double>[40, 100.0 + i * 40, 300, 130.0 + i * 40],
      for (var i = 0; i < 5; i++) <double>[340, 100.0 + i * 40, 600, 130.0 + i * 40],
    ]);
    final cut = findSpanCut(img, textLength: 40, boxMinX: 0, edges: _edgesAt(310),
        gutters: gutters);
    expect(cut, isNotNull);
    expect(cut!.crossColumn, isTrue);
    expect(cut.gapStart, 300);
    expect(cut.gapEnd, 340);
  });

  test('跨栏路：空白带只与栏间空隙部分重叠（没覆盖）→ 不切', () {
    final img = _canvas(600, 44);
    _run(img, 10, 250, 4, 34);
    _run(img, 270, 590, 4, 34); // 空白带 [250,270)，栏间空隙在 [300,340)
    final gutters = PageGutters.of(<List<double>>[
      for (var i = 0; i < 5; i++) <double>[40, 100.0 + i * 40, 300, 130.0 + i * 40],
      for (var i = 0; i < 5; i++) <double>[340, 100.0 + i * 40, 600, 130.0 + i * 40],
    ]);
    expect(findSpanCut(img, textLength: 40, boxMinX: 0, edges: _edgesAt(310),
            gutters: gutters),
        isNull);
  });

  test('跨栏路只服务拉丁文本：latinText=false 时不切（中文全角标点不能当栏距）', () {
    final img = _canvas(600, 44);
    _run(img, 10, 300, 4, 34);
    _run(img, 340, 590, 4, 34);
    final gutters = PageGutters.of(<List<double>>[
      for (var i = 0; i < 5; i++) <double>[40, 100.0 + i * 40, 300, 130.0 + i * 40],
      for (var i = 0; i < 5; i++) <double>[340, 100.0 + i * 40, 600, 130.0 + i * 40],
    ]);
    final probe = probeBox(img,
        textLength: 40, boxMinX: 0, gutters: gutters, latinText: false);
    expect(probe, isNotNull);
    expect(probe!.cut, isNull);
    // 墨迹范围仍然算得出来（排序用收紧框靠它）
    expect(probe.inkFirst, 10);
    expect(probe.inkLast, greaterThan(580));
  });

  // ---------- 词间空格补全 ----------

  /// 造一帧序列：文本每个字一帧，帧间隔 [1,2,1,3,...]；[props] 是每帧的 p(space)。
  test('空格概率高的空白帧 → 补一个空格', () {
    // 文本 "ab cd"：帧号 0,1,2,3,4（空格字符也占一帧）
    final text = 'abcd';
    final frames = <int>[0, 2, 4, 6];
    final ps = Float32List(8); // 帧 1 / 3 / 5 是空白帧
    ps[1] = 0.1;
    ps[3] = 0.9; // b|c 之间：强词边界
    ps[5] = 0.1;
    expect(insertMissedSpaces(text, frames, ps), 'ab cd');
  });

  test('空格概率都低 → 一个空格都不插', () {
    final frames = <int>[0, 2, 4, 6];
    final ps = Float32List(8)
      ..[1] = 0.05
      ..[3] = 0.05
      ..[5] = 0.05;
    expect(insertMissedSpaces('abcd', frames, ps), 'abcd');
  });

  test('中文正文：p(space) 再高也不插', () {
    final frames = <int>[0, 2, 4, 6];
    final ps = Float32List(8)
      ..[1] = 0.99
      ..[3] = 0.99
      ..[5] = 0.99;
    expect(insertMissedSpaces('中文正文', frames, ps), '中文正文');
  });

  test('中英混排（拉丁占比低）→ 原样返回', () {
    final frames = <int>[0, 2, 4, 6];
    final ps = Float32List(8)
      ..[1] = 0.99
      ..[3] = 0.99
      ..[5] = 0.99;
    expect(insertMissedSpaces('ab中文正文', frames, ps), 'ab中文正文');
  });

  test('模型已吐空格的位置不重复插', () {
    final frames = <int>[0, 2, 4, 6];
    final ps = Float32List(8)
      ..[1] = 0.99
      ..[3] = 0.99
      ..[5] = 0.99;
    expect(insertMissedSpaces('ab cd', frames, ps), 'ab cd');
  });
}