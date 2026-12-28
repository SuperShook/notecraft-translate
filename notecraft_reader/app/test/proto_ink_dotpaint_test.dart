import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_painter.dart';

/// **把墨真正画出来再量像素** —— 单点笔迹的尺寸与「看不见的墨」这两条，
/// 只断言 `Brush` 的数值不算数：真正决定观感的是画家那一段。
///
/// 做法：`PictureRecorder` → `toImage` → 数非透明像素的外接框。
/// 页框与画布都取 420×630（1:1），所以量出来的像素就是页框坐标下的像素。
const double kPageW = 420;
const double kPageH = 630;

/// 把这一页画出来，返回墨的外接框；整页都没墨返回 null。
Future<Rect?> renderedInkBBox(InkPage page) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas canvas = Canvas(rec);
  InkPainter(
    page: page,
    draft: null,
    // 每次用新 revision + 新 pageId，躲开 InkPainter 的静态缓存。
    revision: 1,
    frame: const InkPageFrame(),
    inkColor: const Color(0xFF000000),
    highlightColor: const Color(0xFF000000),
  ).paint(canvas, const Size(kPageW, kPageH));

  final ui.Image img = await rec.endRecording().toImage(kPageW.toInt(), kPageH.toInt());
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  if (bd == null) return null;

  double left = double.infinity, top = double.infinity;
  double right = -double.infinity, bottom = -double.infinity;
  for (int y = 0; y < kPageH; y++) {
    for (int x = 0; x < kPageW; x++) {
      final int a = bd.getUint8((y * kPageW.toInt() + x) * 4 + 3);
      if (a == 0) continue;
      if (x < left) left = x.toDouble();
      if (y < top) top = y.toDouble();
      if (x > right) right = x.toDouble();
      if (y > bottom) bottom = y.toDouble();
    }
  }
  if (left == double.infinity) return null;
  return Rect.fromLTRB(left, top, right + 1, bottom + 1);
}

InkPage pageWith(String id, List<InkStroke> strokes) =>
    InkPage(pageId: id, strokes: List<InkStroke>.of(strokes));

InkStroke dot(String id, Brush b, double pressure) => InkStroke(
      id: id,
      pageId: 'p',
      brush: b,
      points: <InkPoint>[InkPoint(x: 200, y: 300, pressure: pressure, t: 0)],
      createdAt: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('单点笔迹真的画出来了，而且直径就是笔的名义宽度（不是压力决定的）', () async {
    final Rect? box = await renderedInkBBox(pageWith('dot-p03', <InkStroke>[
      dot('d1', Brushes.pen, 0.3),
    ]));
    expect(box, isNotNull, reason: '鼠标点一下必须有墨');
    // 抗锯齿会让边缘每边多约 1px，所以这里**验不了亚像素**：2.4 与旧值 1.44
    // 在像素上只差 1px。精确的尺寸契约由 proto_ink_dot_test.dart 断言
    // （`dotDiameter == nominalWidth`）；这条只管「画出来了，且量级对」。
    expect(box!.width, greaterThan(1.5), reason: '实测 ${box.width}px，不该是旧实现的量级');
    expect(box.width, lessThan(Brushes.pen.dotDiameter + 2.5));
    expect(box.height, greaterThan(1.5));
  });

  test('压力 0 与压力 0.3 画出来的点一样大（旧实现前者会消失、后者只有六成）', () async {
    final Rect? low = await renderedInkBBox(pageWith('dot-p0', <InkStroke>[
      dot('d0', Brushes.pen, 0.0),
    ]));
    final Rect? mid = await renderedInkBBox(pageWith('dot-p03b', <InkStroke>[
      dot('d3', Brushes.pen, 0.3),
    ]));
    expect(low, isNotNull, reason: '数位笔落笔报 0 压力时，墨不许消失');
    expect(mid, isNotNull);
    expect(low!.width, closeTo(mid!.width, 0.01), reason: '一次点击没有可信力度，直径不该跟着压力变');
    // 旧实现下 0.3 压力只有名义宽度的 60%，这里明确比它大。
    expect(low.width, greaterThan(Brushes.pen.widthAt(0.3) + 0.5));
  });

  test('多点亮、压力全是 0：兜底成一条看得见的线，而不是零面积多边形', () async {
    // 线性基准笔在压力 0 处线宽为 0；若没有兜底，轮廓多边形面积为零、一个像素都画不出来。
    expect(Brushes.pen.inkVanishesAt(<double>[0, 0, 0]), isTrue);
    final InkStroke flat = InkStroke(
      id: 'flat',
      pageId: 'p',
      brush: Brushes.pen,
      points: <InkPoint>[
        for (int i = 0; i < 12; i++)
          InkPoint(x: 100 + i * 10.0, y: 300, pressure: 0, t: i),
      ],
      createdAt: 1,
    );
    final Rect? box = await renderedInkBBox(pageWith('flat', <InkStroke>[flat]));
    expect(box, isNotNull, reason: '用户写了却看不见是最糟的结果');
    expect(box!.width, greaterThan(100), reason: '应当覆盖这一整段的长度');
    expect(box.height, greaterThan(0.5), reason: '而且要有一点厚度');
  });
}
