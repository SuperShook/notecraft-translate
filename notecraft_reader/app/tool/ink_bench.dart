import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

/// 一笔的压力曲线：正弦包络 + 中段凹口，接近真人行笔。
double _p(double t) {
  final env = math.pow(math.sin(t * math.pi), 0.42).toDouble();
  return (0.06 + 0.94 * env).clamp(0.0, 1.0);
}

List<PointVector> _stroke(int n, {double dx = 0.9}) {
  final out = <PointVector>[];
  for (int i = 0; i < n; i++) {
    final t = i / (n - 1);
    out.add(PointVector(
      dx * i + math.sin(t * 3.1) * 12 + 40,
      math.sin(t * math.pi * 2.2) * 60 + 120,
      _p(t),
    ));
  }
  return out;
}

StrokeOptions _opts({bool complete = true}) => StrokeOptions(
      size: 4.2,
      thinning: 0.75,
      smoothing: 0.45,
      streamline: 0.3,
      simulatePressure: false,
      isComplete: complete,
      start: StrokeEndOptions.start(taperEnabled: true),
      end: StrokeEndOptions.end(taperEnabled: true),
    );

double _ms(void Function() f, {int reps = 1}) {
  final sw = Stopwatch()..start();
  for (int i = 0; i < reps; i++) {
    f();
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000.0 / reps;
}

void main() {
  test('ink bench', () {
    final sb = StringBuffer();
    void w(String s) {
      sb.writeln(s);
      // ignore: avoid_print
      print(s);
    }

    w('=== 1. getStroke 单笔耗时 vs 点数（含 getStrokePoints + outline） ===');
    for (final n in <int>[20, 50, 100, 200, 500, 1000, 2000]) {
      final pts = _stroke(n);
      // 预热
      getStroke(pts, options: _opts());
      final reps = n <= 200 ? 200 : (n <= 500 ? 100 : 30);
      final t = _ms(() => getStroke(pts, options: _opts()), reps: reps);
      final outline = getStroke(pts, options: _opts()).length;
      w('  n=${n.toString().padLeft(4)}  ${t.toStringAsFixed(3)} ms/笔   轮廓点=$outline');
    }

    w('');
    w('=== 2. 拆开看：getStrokePoints（几何预处理） vs outline（外壳） ===');
    for (final n in <int>[100, 500, 1000]) {
      final pts = _stroke(n);
      final o = _opts();
      getStrokePoints(pts, options: o);
      final t1 = _ms(() => getStrokePoints(pts, options: o), reps: 100);
      final pre = getStrokePoints(pts, options: o);
      getStrokeOutlinePoints(pre, options: o);
      final t2 = _ms(() => getStrokeOutlinePoints(pre, options: o), reps: 100);
      w('  n=$n  points=${t1.toStringAsFixed(3)} ms   outline=${t2.toStringAsFixed(3)} ms');
    }

    w('');
    w('=== 3. 整页重画代价（30 笔/页，每笔 300 点）===');
    final page = List<List<PointVector>>.generate(30, (i) => _stroke(300));
    final tc = _ms(() {
      for (final s in page) {
        getStroke(s, options: _opts());
      }
    }, reps: 20);
    w('  30 笔 × 300 点，每帧全量 getStroke: ${tc.toStringAsFixed(2)} ms/帧');
    w('  60fps 预算 16.67 ms → ${(tc / 16.67 * 100).toStringAsFixed(0)}% 被吃掉');

    w('');
    w('=== 4. Path 构建 + 绘制命令（轮廓点 → Path.addPolygon） ===');
    final outlines = page.map((s) => getStroke(s, options: _opts())).toList();
    final tb = _ms(() {
      for (final o in outlines) {
        ui.Path()..addPolygon(o, true);
      }
    }, reps: 100);
    w('  30 条 Path.addPolygon: ${tb.toStringAsFixed(3)} ms/帧  (占 ${(tb / 16.67 * 100).toStringAsFixed(2)}%)');

    w('');
    w('=== 5. 输入点抽稀能省多少（每 3 点取 1） ===');
    for (final n in <int>[300, 1000]) {
      final pts = _stroke(n);
      final thin = <PointVector>[for (int i = 0; i < pts.length; i += 3) pts[i]];
      getStroke(pts, options: _opts());
      getStroke(thin, options: _opts());
      final a = _ms(() => getStroke(pts, options: _opts()), reps: 50);
      final b = _ms(() => getStroke(thin, options: _opts()), reps: 50);
      w('  n=$n 保持 → ${a.toStringAsFixed(3)} ms ；抽稀到 ${thin.length} → ${b.toStringAsFixed(3)} ms');
    }

    w('');
    w('=== 6. 草稿态（isComplete:false）—— 笔在动的每一帧 ===');
    for (final n in <int>[100, 300, 600]) {
      final pts = _stroke(n);
      getStroke(pts, options: _opts(complete: false));
      final t = _ms(() => getStroke(pts, options: _opts(complete: false)), reps: 100);
      w('  n=$n  ${t.toStringAsFixed(3)} ms');
    }
  });
}
