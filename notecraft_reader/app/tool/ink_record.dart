import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

StrokeOptions _o({bool complete = true}) => StrokeOptions(
      size: 4.2, thinning: 0.75, smoothing: 0.45, streamline: 0.3,
      simulatePressure: false, isComplete: complete,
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

/// 只做「录制」，不做光栅化 —— 这才是 UI 线程的 paint 开销
double _record(void Function(ui.Canvas) draw, {int reps = 200}) {
  for (int i = 0; i < 10; i++) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec, const ui.Rect.fromLTWH(0, 0, 420, 630));
    draw(c);
    rec.endRecording().dispose();
  }
  final sw = Stopwatch()..start();
  for (int i = 0; i < reps; i++) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec, const ui.Rect.fromLTWH(0, 0, 420, 630));
    draw(c);
    rec.endRecording().dispose();
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000.0 / reps;
}

void main() {
  test('ui thread recording', () {
    print('=== UI 线程录制开销（不含光栅化）—— 这是 paint() 真正花的 ===');
    print('');
    for (final count in <int>[10, 30, 60, 120]) {
      final strokes = List<List<PointVector>>.generate(count, (i) => _wobble(200, i));

      // A. 现状：每帧重建 Path + 描边
      final tA = _record((c) {
        final p = ui.Paint()..style = ui.PaintingStyle.stroke..strokeWidth = 2.0;
        for (final s in strokes) {
          final path = ui.Path()..moveTo(s.first.dx, s.first.dy);
          for (int i = 1; i < s.length; i++) {
            path.lineTo(s[i].dx, s[i].dy);
          }
          c.drawPath(path, p);
        }
      });

      // B. 每帧 getStroke + addPolygon + 填充
      final tB = _record((c) {
        final p = ui.Paint()..style = ui.PaintingStyle.fill..color = const ui.Color(0xFF1F1F1F);
        for (final s in strokes) {
          c.drawPath(ui.Path()..addPolygon(getStroke(s, options: _o()), true), p);
        }
      });

      // C. 每帧 getStroke + addPolygon，但 Path 缓存
      final cached = strokes.map((s) => ui.Path()..addPolygon(getStroke(s, options: _o()), true)).toList();
      final tC = _record((c) {
        final p = ui.Paint()..style = ui.PaintingStyle.fill..color = const ui.Color(0xFF1F1F1F);
        for (final path in cached) {
          c.drawPath(path, p);
        }
      });

      // D. 预烘焙 Picture
      final rec0 = ui.PictureRecorder();
      final c0 = ui.Canvas(rec0, const ui.Rect.fromLTWH(0, 0, 420, 630));
      final p0 = ui.Paint()..style = ui.PaintingStyle.fill..color = const ui.Color(0xFF1F1F1F);
      for (final path in cached) {
        c0.drawPath(path, p0);
      }
      final baked = rec0.endRecording();
      final tD = _record((c) => c.drawPicture(baked));

      print('$count 笔 × 200 点');
      print('  A 现状 描边+每帧建 Path : ${tA.toStringAsFixed(3)} ms');
      print('  B getStroke+填充 每帧全做: ${tB.toStringAsFixed(3)} ms');
      print('  C getStroke 只做一次，Path 缓存: ${tC.toStringAsFixed(3)} ms');
      print('  D 预烘焙 Picture: ${tD.toStringAsFixed(3)} ms');
      print('');
    }
  });
}
