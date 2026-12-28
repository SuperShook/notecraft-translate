// 探针：抽稀之后形状为什么会变？怀疑是 streamline 按「点密度」而不是「弧长」算。
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

double _perp(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx, dy = b.dy - a.dy;
  final double len2 = dx * dx + dy * dy;
  if (len2 == 0) return (p - a).distance;
  final double t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2;
  return (p - ui.Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}
double _seg(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx, dy = b.dy - a.dy;
  final double len2 = dx * dx + dy * dy;
  if (len2 == 0) return (p - a).distance;
  final double t = (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2).clamp(0.0, 1.0);
  return (p - ui.Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}
double maxDev(List<ui.Offset> a, List<ui.Offset> b) {
  double worst = 0;
  for (final ui.Offset p in b) {
    double best = double.infinity;
    for (int i = 0; i + 1 < a.length; i++) {
      final double d = _seg(p, a[i], a[i + 1]);
      if (d < best) best = d;
    }
    if (best > worst) worst = best;
  }
  return worst;
}

List<int> rdp(List<ui.Offset> pts, double eps) {
  final int n = pts.length;
  if (n < 3) return <int>[for (int i = 0; i < n; i++) i];
  final List<bool> k = List<bool>.filled(n, false);
  k[0] = true; k[n - 1] = true;
  final List<List<int>> st = <List<int>>[<int>[0, n - 1]];
  while (st.isNotEmpty) {
    final List<int> s = st.removeLast();
    if (s[1] - s[0] < 2) continue;
    double best = -1; int at = -1;
    for (int i = s[0] + 1; i < s[1]; i++) {
      final double d = _perp(pts[i], pts[s[0]], pts[s[1]]);
      if (d > best) { best = d; at = i; }
    }
    if (best > eps && at > 0) { k[at] = true; st.add(<int>[s[0], at]); st.add(<int>[at, s[1]]); }
  }
  return <int>[for (int i = 0; i < n; i++) if (k[i]) i];
}

void main() {
  test('probe', () {
    final List<ui.Offset> pts = <ui.Offset>[];
    final List<double> pr = <double>[];
    const int n = 120;
    const double amp = 15, drift = 3;
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      pts.add(ui.Offset(t * 84, math.sin(t * math.pi * 2.3 + 2.0) * amp + t * drift));
      final double env = math.pow(math.sin(t * math.pi), 0.42).toDouble();
      final double wob = 0.82 + 0.18 * math.sin(t * math.pi * 3.4 + 1.2);
      final double dip = 1.0 - 0.55 * math.exp(-math.pow((t - 0.55) / 0.055, 2));
      pr.add((0.06 + 0.94 * env * wob * dip).clamp(0.0, 1.0));
    }
    double ours(double p) => 0.16 + 0.84 * math.pow(p, 0.8).toDouble();

    List<ui.Offset> run(List<ui.Offset> p, List<double> q, double sl) => getStroke(
      <PointVector>[for (int i = 0; i < p.length; i++) PointVector(p[i].dx, p[i].dy, q[i])],
      options: StrokeOptions(
        size: 2.4 / (2 * ours(0.5)),
        thinning: 1.0,
        smoothing: 0.0,
        streamline: sl,
        easing: ours,
        simulatePressure: false,
        isComplete: true,
        start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
        end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
      ),
    );

    for (final double eps in <double>[0.30, 0.15, 0.05]) {
      final List<int> idx = rdp(pts, eps);
      final List<ui.Offset> p2 = <ui.Offset>[for (final int i in idx) pts[i]];
      final List<double> q2 = <double>[for (final int i in idx) pr[i]];
      for (final double sl in <double>[0.5, 0.0]) {
        final double d = maxDev(run(pts, pr, sl), run(p2, q2, sl));
        print('eps=' + eps.toStringAsFixed(2) + '  streamline=' + sl.toStringAsFixed(1)
            + '  保留 ' + idx.length.toString() + '/' + n.toString()
            + '  最大偏差 ' + d.toStringAsFixed(3) + 'px');
      }
    }
    for (final double sl in <double>[0.0, 0.3, 0.5, 0.7]) {
      final double d = maxDev(run(pts, pr, 0.0), run(pts, pr, sl));
      print('streamline=' + sl.toStringAsFixed(1) + ' 相对 streamline=0 的最大偏差 ' + d.toStringAsFixed(3) + 'px');
    }
  });
}