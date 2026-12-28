import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

StrokeOptions _o({bool complete = true}) => StrokeOptions(
      size: 4.2,
      thinning: 0.75,
      smoothing: 0.45,
      streamline: 0.3,
      simulatePressure: false,
      isComplete: complete,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
    );

List<PointVector> _wobble(int n, int seed) {
  final r = math.Random(seed);
  final out = <PointVector>[];
  double x = 20, y = 35 + (seed % 6) * 15.0;
  for (int i = 0; i < n; i++) {
    x += 0.7 + r.nextDouble() * 0.5;
    y += math.sin(i * 0.35) * 0.9;
    final t = i / (n - 1);
    out.add(PointVector(x, y, (0.15 + 0.8 * math.pow(math.sin(t * math.pi), 0.5).toDouble()).clamp(0.0, 1.0)));
  }
  return out;
}

/// 光栅化计时：真的画到 GPU/Skia 的位图上
Future<double> _raster(void Function(ui.Canvas) draw, {int reps = 30}) async {
  // 预热
  for (int i = 0; i < 3; i++) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec, const ui.Rect.fromLTWH(0, 0, 420, 630));
    draw(c);
    final img = await rec.endRecording().toImage(420, 630);
    img.dispose();
  }
  final sw = Stopwatch()..start();
  for (int i = 0; i < reps; i++) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec, const ui.Rect.fromLTWH(0, 0, 420, 630));
    draw(c);
    final img = await rec.endRecording().toImage(420, 630);
    img.dispose();
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000.0 / reps;
}

void main() {
  test('raster cost', () async {
    print('=== 光栅化实测：420×630 一页，画出 iPhone 版书页大小的位图 ===');
    print('    （这才是「会不会卡」的真正开销：getStroke 只是几何，画才要钱）');
    print('');

    for (final count in <int>[10, 30, 60]) {
      final strokes = List<List<PointVector>>.generate(count, (i) => _wobble(200, i));
      final outlines = strokes.map((s) => getStroke(s, options: _o())).toList();
      final paths = outlines.map((o) => ui.Path()..addPolygon(o, true)).toList();
      final totalPts = outlines.fold<int>(0, (a, b) => a + b.length);

      // A. 现状：等宽描边
      final tA = await _raster((c) {
        final p = ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round
          ..color = const ui.Color(0xFF1F1F1F);
        for (final s in strokes) {
          final path = ui.Path();
          path.moveTo(s.first.dx, s.first.dy);
          for (int i = 1; i < s.length; i++) {
            path.lineTo(s[i].dx, s[i].dy);
          }
          c.drawPath(path, p);
        }
      });

      // B. 轮廓填充
      final tB = await _raster((c) {
        final p = ui.Paint()
          ..style = ui.PaintingStyle.fill
          ..isAntiAlias = true
          ..color = const ui.Color(0xFF1F1F1F);
        for (final path in paths) {
          c.drawPath(path, p);
        }
      });

      print('$count 笔 × 200 点（轮廓共 $totalPts 点）');
      print('  A 等宽描边 ' + tA.toStringAsFixed(2) + ' ms/帧');
      print('  B 轮廓填充 ${tB.toStringAsFixed(2)} ms/帧');
      print('  差 ${(tB - tA).toStringAsFixed(2)} ms  (预算 16.67ms 的 ${(tB / 16.67 * 100).toStringAsFixed(0)}%)');
      print('');
    }

    print('=== 决定性对比：整页重画 vs Picture 复用 ===');
    final strokes = List<List<PointVector>>.generate(30, (i) => _wobble(200, i));
    final paths = strokes
        .map((s) => ui.Path()..addPolygon(getStroke(s, options: _o()), true))
        .toList();
    final p = ui.Paint()
      ..style = ui.PaintingStyle.fill
      ..isAntiAlias = true
      ..color = const ui.Color(0xFF1F1F1F);

    final tFull = await _raster((c) {
      for (final path in paths) {
        c.drawPath(path, p);
      }
    });

    // 预烘焙成 Picture，再每帧 drawPicture
    final rec0 = ui.PictureRecorder();
    final c0 = ui.Canvas(rec0, const ui.Rect.fromLTWH(0, 0, 420, 630));
    for (final path in paths) {
      c0.drawPath(path, p);
    }
    final baked = rec0.endRecording();

    final tBaked = await _raster((c) => c.drawPicture(baked));
    print('  30 笔整页 drawPath 每帧:   ${tFull.toStringAsFixed(2)} ms');
    print('  预烘焙 Picture 再 drawPicture: ${tBaked.toStringAsFixed(2)} ms');
    print('  提速 ${(tFull / tBaked).toStringAsFixed(1)}×');
  });
}
