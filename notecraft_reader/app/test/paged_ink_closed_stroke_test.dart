// 擦除的**几何组装**：clipper2 的差集结果必须按「外环 + 孔」装成**一条**路径，
// 填充用 evenOdd —— 逐条 Path64 各画一次（默认 nonZero）等于把每个孔都当成
// 一个独立的外环填实。
//
// 用户实测：画一个圈/闭合曲线，橡皮在旁边蹭一下之后，圈内被整体填成实心。
// 为什么「蹭一下」才现原形：橡皮形状（半径 12）比笔迹（半宽 ~2.9）宽得多，
// 正对着擦会把环切开（孔随之消失）；**贴边蹭**只吃掉环的一半宽度，环仍然是闭合的
// ⟹ 环内仍然是 clipper 结果里的一个「孔」，逐条填就把它填实了。
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

const int _n = 240;
const double _nf = 240;

FreehandStroke _stroke(int page, List<ui.Offset> pts) => FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: page,
      points: pts,
      pressures: <double>[for (final _ in pts) 0.6],
      width: 6,
    );

/// 半径 [r] 的闭合圆（首尾同点 = 真的闭合）。
List<ui.Offset> _circle({double r = 40, int segments = 120}) => <ui.Offset>[
      for (int i = 0; i <= segments; i++)
        ui.Offset(120 + r * math.cos(i * 2 * math.pi / segments),
            120 + r * math.sin(i * 2 * math.pi / segments)),
    ];

/// 8 字形（双纽线）：**自相交**笔迹，两瓣各是一个闭合区域。
List<ui.Offset> _eight({int segments = 200}) => <ui.Offset>[
      for (int i = 0; i <= segments; i++)
        ui.Offset(120 + 55 * math.sin(i / segments * 2 * math.pi),
            120 + 35 * math.sin(2 * (i / segments * 2 * math.pi))),
    ];

PagedInkPainter _painter(int page, List<Stroke> strokes) => PagedInkPainter(
      strokes: strokes,
      page: page,
      pane: 1,
      scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      useCache: false,
    );

Future<Uint8List> _raster(PagedInkPainter p) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  p.paint(Canvas(rec), const ui.Size(_nf, _nf));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = pic.toImageSync(_n, _n);
  final ByteData? bytes = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  pic.dispose();
  return bytes!.buffer.asUint8List();
}

int _a(Uint8List d, int x, int y) => d[(y * _n + x) * 4 + 3];

int _ink(Uint8List d) {
  int n = 0;
  for (int i = 3; i < d.length; i += 4) {
    if (d[i] != 0) n++;
  }
  return n;
}

void _eraseAt(InkController c, ui.Offset center, double r, {required int page}) {
  c.eraseMaskAlong(
    EraserSweep(pane: 1, page: page, points: <ui.Offset>[center]),
    tolerance: r,
    blotAt: (ui.Offset _) => EraseCircle(center, r),
  );
}

void main() {
  test('1. 闭合圆没被擦时圈内是空的（基线：nonZero 会把内环当孔）', () async {
    final Uint8List px = await _raster(_painter(0, <Stroke>[_stroke(0, _circle())]));
    final int center = _a(px, 120, 120);
    final int ring = _a(px, 160, 120);
    // ignore: avoid_print
    print('CLOSED1a centerAlpha=$center ringAlpha=$ring inkPixels=${_ink(px)}');
    expect(center, 0, reason: '没擦的时候圈内必须是空的');
    expect(ring, greaterThan(0), reason: '圈本身必须有墨');
  });

  test('2. 橡皮贴边蹭过闭合圆：圈内仍然透明（孔必须还是孔）', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_stroke(1, _circle()));
    // 圆心 (120,120)、半径 40 ⟹ 环的中心线在 y=160；橡皮半径 12 放在 y=170：
    // 距离中心线 10 ≤ 12（命中），但笔迹半宽只有 ~2.9 ⟹ 只吃掉环的外半边，
    // 环仍然是闭合的，环内仍然是布尔结果里的一个孔。
    _eraseAt(c, const ui.Offset(120, 170), 12, page: 1);
    final FreehandStroke cut = c.strokes.single as FreehandStroke;
    final Uint8List px = await _raster(_painter(1, c.strokes));
    final int center = _a(px, 120, 120);
    final int inner = _a(px, 130, 120);
    final int left = _a(px, 80, 120);
    final int top = _a(px, 120, 80);
    // ignore: avoid_print
    print('CLOSED2 masks=${eraseCirclesOf(cut).length} centerAlpha=$center innerAlpha=$inner '
        'left=$left top=$top inkPixels=${_ink(px)}');
    expect(eraseCirclesOf(cut).length, greaterThanOrEqualTo(1), reason: '这一蹭必须真的挂上擦除形状（否则测的不是布尔那条路）');
    expect(left, greaterThan(0), reason: '环的左边必须有墨');
    expect(top, greaterThan(0), reason: '环的上边必须有墨');
    expect(center, 0, reason: '圈内必须透明：外环 + 孔要装成一条路径、用 evenOdd 填');
    expect(inner, 0, reason: '靠近内环的圈内也必须透明');
  });

  test('3. 8 字形笔迹被擦一刀：两瓣内部都不是实心', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_stroke(2, _eight()));
    // 擦在右瓣的边上（曲线在参数 π/4 处经过 (159,155)）：右瓣被切开，
    // **左瓣仍然是闭合的** ⟹ 左瓣内部必须透明。
    _eraseAt(c, const ui.Offset(159, 155), 10, page: 2);
    final Uint8List px = await _raster(_painter(2, c.strokes));
    final int leftLobe = _a(px, 95, 120);
    final int rightLobe = _a(px, 145, 120);
    final int crossing = _a(px, 120, 110);
    final int lit = _ink(px);
    // ignore: avoid_print
    print('CLOSED3 masks=${eraseCirclesOf(c.strokes.single as FreehandStroke).length} '
        'leftLobeAlpha=$leftLobe rightLobeAlpha=$rightLobe '
        'crossingAlpha=$crossing inkPixels=$lit');
    expect(lit, greaterThan(0), reason: '总得有墨（不能把整条都吃掉）');
    expect(leftLobe, 0, reason: '左瓣是一个孔，不能被填成实心');
    expect(rightLobe, 0, reason: '右瓣被切开了，内部当然也没有墨');
  });
}
