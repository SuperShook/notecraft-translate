// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

// 草稿态抖动探针：一边画一边重画时，已经画好的那一段会不会变？
// 做法：取一笔的前 gamma 比例当作「画到一半」，算出轮廓，
// 再沿中线把每个轮廓点映射回弧长、取半径；比较不同 gamma 下同一弧长处的半径。

double _curve(double p) => 0.16 + 0.84 * math.pow(p, 0.8).toDouble();

class Trail {
  Trail(this.pts, this.prs);
  final List<ui.Offset> pts;
  final List<double> prs;
}

Trail _make() {
  final List<ui.Offset> pts = <ui.Offset>[];
  final List<double> prs = <double>[];
  const int n = 160;
  for (int i = 0; i < n; i++) {
    final double t = i / (n - 1);
    pts.add(ui.Offset(10 + t * 300,
        60 + math.sin(t * math.pi * 2.2) * 26 + math.sin(t * math.pi * 5.1) * 2.5));
    prs.add((0.20 + 0.72 * math.pow(math.sin(t * math.pi), 0.5)).clamp(0.0, 1.0).toDouble());
  }
  return Trail(pts, prs);
}

// size 让 p=0.5 处的线宽等于 2.4px
final double _size = 2.4 / (2 * _curve(0.5));

StrokeOptions _opts({required bool complete, required double taper}) => StrokeOptions(
      size: _size,
      thinning: 1.0,
      smoothing: 0.0,
      streamline: 0.0,
      simulatePressure: false,
      isComplete: complete,
      easing: _curve,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: taper),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: taper),
    );

List<double> _arcOf(List<ui.Offset> p) {
  final List<double> a = <double>[0];
  for (int i = 1; i < p.length; i++) {
    a.add(a[i - 1] + (p[i] - p[i - 1]).distance);
  }
  return a;
}

// 轮廓点到中线的距离 + 该点在弧长上的位置
class Mapped {
  Mapped(this.arc, this.half);
  final double arc;
  final double half;
}

List<Mapped> _map(List<ui.Offset> outline, Trail t, List<double> arc) {
  final List<Mapped> out = <Mapped>[];
  for (final ui.Offset q in outline) {
    double best = double.infinity;
    double bestArc = 0;
    for (int j = 0; j + 1 < t.pts.length; j++) {
      final ui.Offset a = t.pts[j];
      final ui.Offset b = t.pts[j + 1];
      final ui.Offset ab = b - a;
      final double len2 = ab.dx * ab.dx + ab.dy * ab.dy;
      double u = len2 == 0 ? 0 : ((q - a).dx * ab.dx + (q - a).dy * ab.dy) / len2;
      u = u.clamp(0.0, 1.0);
      final ui.Offset proj = a + ab * u;
      final double d = (q - proj).distance;
      if (d < best) {
        best = d;
        bestArc = arc[j] + (arc[j + 1] - arc[j]) * u;
      }
    }
    out.add(Mapped(bestArc, best));
  }
  return out;
}

// 沿弧长采样半宽（桶内取最大）
List<double> _profile(List<Mapped> m, double total, List<double> at) {
  // 采样窗按总弧长的 2.5% 开桶 —— 轮廓点稀疏，窗口太窄会一个都落不进来。
  final List<double> r = List<double>.filled(at.length, 0);
  for (int k = 0; k < at.length; k++) {
    final double w = total * 0.025;
    final double lo = at[k] - w, hi = at[k] + w;
    for (final Mapped x in m) {
      if (x.arc >= lo && x.arc <= hi && x.half > r[k]) r[k] = x.half;
    }
  }
  return r;
}

void main() {
  test('draft breathing probe', () {
    final Trail full = _make();
    final List<double> arcFull = _arcOf(full.pts);
    final double lenFull = arcFull.last;
    const List<double> samples = <double>[0.10, 0.20, 0.30, 0.40, 0.50];
    final List<double> at = <double>[for (final double s in samples) s * lenFull];

    stdout.writeln('size = ' + _size.toStringAsFixed(4) + '  nominal p=0.5 width = 2.40px');
    stdout.writeln('full length = ' + lenFull.toStringAsFixed(1) + 'px');
    stdout.writeln('');

    for (final double taper in <double>[4.0, -1.0]) {
      final String tag = taper < 0 ? 'customTaper 不给（用整笔总长）' : 'customTaper = 4';
      stdout.writeln('--- ' + tag + ' ---');
      final Map<double, List<double>> byGamma = <double, List<double>>{};
      for (final double g in <double>[0.5, 0.7, 0.85, 1.0]) {
        final int n = (full.pts.length * g).round();
        final Trail part = Trail(full.pts.sublist(0, n), full.prs.sublist(0, n));
        final List<PointVector> vs = <PointVector>[
          for (int i = 0; i < n; i++) PointVector(part.pts[i].dx, part.pts[i].dy, part.prs[i]),
        ];
        final List<ui.Offset> outline = getStroke(vs, options: _opts(complete: false, taper: taper));
        byGamma[g] = _profile(_map(outline, part, _arcOf(part.pts)), arcFull.last, at);
      }
      String line = '  弧长位置   ';
      for (final double s in samples) {
        line += (s * 100).toStringAsFixed(0).padLeft(7) + '%';
      }
      stdout.writeln(line);
      for (final double g in <double>[0.5, 0.7, 0.85, 1.0]) {
        String row = '  gamma ' + g.toStringAsFixed(2) + '  ';
        for (final double v in byGamma[g]!) {
          row += v.toStringAsFixed(3).padLeft(8);
        }
        stdout.writeln(row);
      }
      // 同一弧长处，各 gamma 之间最大差
      double worst = 0;
      for (int k = 0; k < at.length; k++) {
        double lo = double.infinity, hi = 0;
        for (final double g in <double>[0.5, 0.7, 0.85, 1.0]) {
          final double v = byGamma[g]![k];
          if (v < lo) lo = v;
          if (v > hi) hi = v;
        }
        if (hi - lo > worst) worst = hi - lo;
      }
      stdout.writeln('  -> 同一弧长处，不同 gamma 之间最大半宽差 = '
          + (worst * 2).toStringAsFixed(4) + 'px（线宽差）');
      stdout.writeln('');
    }

    // isComplete 在给了 customTaper 之后还影响几何吗？
    for (final double taper in <double>[4.0, -1.0]) {
      final List<PointVector> vs = <PointVector>[
        for (int i = 0; i < full.pts.length; i++)
          PointVector(full.pts[i].dx, full.pts[i].dy, full.prs[i]),
      ];
      final List<ui.Offset> a = getStroke(vs, options: _opts(complete: false, taper: taper));
      final List<ui.Offset> b = getStroke(vs, options: _opts(complete: true, taper: taper));
      bool same = a.length == b.length;
      if (same) {
        for (int i = 0; i < a.length; i++) {
          if (a[i] != b[i]) { same = false; break; }
        }
      }
      stdout.writeln('customTaper=' + taper.toStringAsFixed(0)
          + '  isComplete false vs true byte-identical: ' + same.toString());
    }
  });
}
