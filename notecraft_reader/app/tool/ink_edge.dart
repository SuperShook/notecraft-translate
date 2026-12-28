import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

StrokeOptions _opts({
  double size = 4.2,
  double thinning = 0.75,
  double smoothing = 0.45,
  double streamline = 0.3,
  bool simulatePressure = false,
  bool complete = true,
  bool taper = true,
  double? customTaper,
}) =>
    StrokeOptions(
      size: size,
      thinning: thinning,
      smoothing: smoothing,
      streamline: streamline,
      simulatePressure: simulatePressure,
      isComplete: complete,
      start: StrokeEndOptions.start(taperEnabled: taper, customTaper: customTaper),
      end: StrokeEndOptions.end(taperEnabled: taper, customTaper: customTaper),
    );

/// 从轮廓点估算这条笔迹的实际最大/最小半宽（用质心距离近似）
void _widthStats(List<Offset> outline) {
  if (outline.isEmpty) {
    print('    轮廓为空');
    return;
  }
  // 用相邻轮廓点距离的峰值作为直径近似不准，改用：轮廓点到中心线距离
  // 简化：取所有轮廓点包围盒的短边/2
  double minX = outline.first.dx, maxX = minX, minY = outline.first.dy, maxY = minY;
  for (final o in outline) {
    if (o.dx < minX) minX = o.dx;
    if (o.dx > maxX) maxX = o.dx;
    if (o.dy < minY) minY = o.dy;
    if (o.dy > maxY) maxY = o.dy;
  }
  print('    bbox=${(maxX - minX).toStringAsFixed(2)}×${(maxY - minY).toStringAsFixed(2)}  轮廓点=${outline.length}');
}

void main() {
  test('ink edge cases', () {
    print('=== A. 短笔画：taper 默认值把整笔吃掉吗？ ===');
    for (final len in <double>[0.5, 1.0, 2.0, 3.0, 4.2, 8.0, 20.0]) {
      final pts = <PointVector>[
        PointVector(10, 10, 0.9),
        PointVector(10 + len, 10, 0.9),
        PointVector(10 + len, 10.001, 0.9),
      ];
      final withTaper = getStroke(pts, options: _opts());
      final noTaper = getStroke(pts, options: _opts(taper: false));
      print('  len=${len.toString().padLeft(5)} 带taper:');
      _widthStats(withTaper);
      print('           不带taper:');
      _widthStats(noTaper);
    }

    print('');
    print('=== B. taper 默认 = max(size, totalLength) —— 短笔会被压扁 ===');
    print('  源码 get_stroke_outline_points.dart:32-37');
    print('  taperStart = options.start.customTaper ?? max(size, totalLength)');

    print('');
    print('=== C. streamline 造成的笔尖滞后 ===');
    for (final sl in <double>[0.0, 0.3, 0.5, 0.8]) {
      final t = 0.15 + (1 - sl) * 0.85;
      print('  streamline=${sl.toStringAsFixed(1)} → 插值系数 t=${t.toStringAsFixed(3)}'
          '  （越小越跟手；0.5 默认值 = ${(1 - t).toStringAsFixed(0)} 的滞后被吃掉一半以上）');
    }

    print('');
    print('=== D. 草稿态最后一帧：笔尖离真实最后一个输入点有多远 ===');
    for (final complete in <bool>[false, true]) {
      for (final sl in <double>[0.3, 0.5]) {
        // 一条直线，每点间隔 3px
        final pts = <PointVector>[
          for (int i = 0; i < 40; i++) PointVector(10 + i * 3.0, 10, 0.7 + i * 0.005),
        ];
        final out = getStroke(pts, options: _opts(complete: complete, streamline: sl));
        final lastX = out.map((o) => o.dx).reduce(math.max);
        final trueX = pts.last.dx;
        print('  isComplete=$complete streamline=$sl  真实末点 x=${trueX.toStringAsFixed(1)}'
            '  轮廓最右 x=${lastX.toStringAsFixed(1)}  差=${(trueX - lastX).toStringAsFixed(2)} px');
      }
    }

    print('');
    print('=== E. 每帧把 List<Offset>+pressure 转成 List<PointVector> 的分配代价 ===');
    final n = 300;
    final offs = <Offset>[for (int i = 0; i < n; i++) Offset(i * 0.9, math.sin(i * 0.1) * 40)];
    final prs = <double>[for (int i = 0; i < n; i++) 0.5 + 0.4 * math.sin(i * 0.05)];
    final sw = Stopwatch()..start();
    for (int r = 0; r < 3000; r++) {
      final v = <PointVector>[
        for (int i = 0; i < n; i++) PointVector(offs[i].dx, offs[i].dy, prs[i]),
      ];
      if (v.isEmpty) print('x');
    }
    sw.stop();
    print('  300 点转换: ${(sw.elapsedMicroseconds / 1000 / 3000).toStringAsFixed(4)} ms/笔');

    print('');
    print('=== F. 200 笔/页（重度整页）每帧全量 ===');
    final page = List<List<PointVector>>.generate(
        200, (k) => <PointVector>[for (int i = 0; i < 300; i++) PointVector(i * 0.9 + k, 100.0, 0.8)]);
    final sw2 = Stopwatch()..start();
    for (int r = 0; r < 10; r++) {
      for (final s in page) {
        getStroke(s, options: _opts());
      }
    }
    sw2.stop();
    print('  200 笔 × 300 点: ${(sw2.elapsedMicroseconds / 1000 / 10).toStringAsFixed(2)} ms/帧');

    print('');
    print('=== G. 极端长笔（一笔写 5 秒、5000 点）===');
    final long = <PointVector>[for (int i = 0; i < 5000; i++) PointVector(i * 0.5, 100 + math.sin(i * 0.02) * 50, 0.8)];
    getStroke(long, options: _opts());
    final sw3 = Stopwatch()..start();
    final o3 = getStroke(long, options: _opts());
    sw3.stop();
    print('  5000 点 → ${(sw3.elapsedMicroseconds / 1000).toStringAsFixed(3)} ms，轮廓点 ${o3.length}');

    print('');
    print('=== H. 高亮笔若误用 thinning 会怎样 ===');
    for (final th in <double>[0.0, 0.75]) {
      final out = getStroke(long.sublist(0, 100),
          options: _opts(size: 12, thinning: th, taper: false));
      print('  thinning=' + th.toString() + ' 高亮笔轮廓:');
      _widthStats(out);
    }
  });
}
