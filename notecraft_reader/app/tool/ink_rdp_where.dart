import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

double _perp(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx, dy = b.dy - a.dy;
  final double l2 = dx * dx + dy * dy;
  if (l2 == 0) return (p - a).distance;
  final double t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / l2;
  return (p - ui.Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}
double _seg(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx, dy = b.dy - a.dy;
  final double l2 = dx * dx + dy * dy;
  if (l2 == 0) return (p - a).distance;
  final double t = (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / l2).clamp(0.0, 1.0);
  return (p - ui.Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}
List<int> rdpGeom(List<ui.Offset> pts, double eps) {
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
List<int> rdpPressure(List<double> ps, double eps) {
  final int n = ps.length;
  if (n < 3) return <int>[for (int i = 0; i < n; i++) i];
  final List<bool> k = List<bool>.filled(n, false);
  k[0] = true; k[n - 1] = true;
  final List<List<int>> st = <List<int>>[<int>[0, n - 1]];
  while (st.isNotEmpty) {
    final List<int> s = st.removeLast();
    if (s[1] - s[0] < 2) continue;
    final double xa = s[0].toDouble(), xb = s[1].toDouble();
    final double pa = ps[s[0]], pb = ps[s[1]];
    double best = -1; int at = -1;
    for (int i = s[0] + 1; i < s[1]; i++) {
      final double lerp = pa + (pb - pa) * ((i - xa) / (xb - xa));
      final double d = (ps[i] - lerp).abs();
      if (d > best) { best = d; at = i; }
    }
    if (best > eps && at > 0) { k[at] = true; st.add(<int>[s[0], at]); st.add(<int>[at, s[1]]); }
  }
  return <int>[for (int i = 0; i < n; i++) if (k[i]) i];
}

void main() {
  test('where does the deviation live', () {
    const int n = 120;
    for (final List<double> cfg in <List<double>>[
      <double>[13, 0.3, -4], <double>[15, 2.0, 3], <double>[12, 3.5, -6]]) {
    final double amp = cfg[0], phase = cfg[1], drift = cfg[2];
    final List<ui.Offset> pts = <ui.Offset>[];
    final List<double> pr = <double>[];
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      pts.add(ui.Offset(t * 84, math.sin(t * math.pi * 2.3 + phase) * amp + t * drift));
      final double env = math.pow(math.sin(t * math.pi), 0.42).toDouble();
      final double wob = 0.82 + 0.18 * math.sin(t * math.pi * 3.4 + phase * 0.6);
      final double dip = 1.0 - 0.55 * math.exp(-math.pow((t - 0.55) / 0.055, 2));
      pr.add((0.06 + 0.94 * env * wob * dip).clamp(0.0, 1.0));
    }
    double ours(double p) => 0.16 + 0.84 * math.pow(p, 0.8).toDouble();
    List<ui.Offset> run(List<int> keep) => getStroke(
      <PointVector>[for (final int i in keep) PointVector(pts[i].dx, pts[i].dy, pr[i])],
      options: StrokeOptions(
        size: 2.4 / (2 * ours(0.5)), thinning: 1.0, smoothing: 0.0, streamline: 0.0,
        simulatePressure: false, isComplete: true,
        start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
        end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
      ),
    );
    final List<int> full = <int>[for (int i = 0; i < n; i++) i];
    final List<int> g = rdpGeom(pts, 0.15);
    final Set<int> u = <int>{...g}..addAll(rdpPressure(pr, 0.02));
    final List<int> un = u.toList()..sort();
    final List<ui.Offset> A = run(full);
    for (final List<int> kk in <List<int>>[full, g, un]) {
      final List<ui.Offset> B = run(kk);
      double worst = 0; double worstAt = 0; int worstIdx = 0;
      for (int i = 0; i < B.length; i++) {
        double best = double.infinity;
        for (int j = 0; j + 1 < A.length; j++) {
          final double d = _seg(B[i], A[j], A[j + 1]);
          if (d < best) best = d;
        }
        if (best > worst) { worst = best; worstAt = i / (B.length - 1); worstIdx = i; }
      }
      final List<double> head = <double>[];
      for (int i = 0; i < math.min(20, B.length); i++) {
        double best = double.infinity;
        for (int j = 0; j + 1 < A.length; j++) {
          final double d = _seg(B[i], A[j], A[j + 1]);
          if (d < best) best = d;
        }
        head.add(best);
      }
      final List<double> tail = <double>[];
      for (int i = math.max(0, B.length - 20); i < B.length; i++) {
        double best = double.infinity;
        for (int j = 0; j + 1 < A.length; j++) {
          final double d = _seg(B[i], A[j], A[j + 1]);
          if (d < best) best = d;
        }
        tail.add(best);
      }
      print('cfg=amp' + amp.toStringAsFixed(0) + '/ph' + phase.toStringAsFixed(1)
          + '  keep=' + kk.length.toString().padLeft(3)
          + '  outline=' + B.length.toString().padLeft(3)
          + '  max=' + worst.toStringAsFixed(3)
          + '  位置=' + worstAt.toStringAsFixed(2)
          + '  前20点max=' + head.reduce(math.max).toStringAsFixed(3)
          + '  后20点max=' + tail.reduce(math.max).toStringAsFixed(3)
          + '  中段max=' + (() { double w = 0; for (int i = 20; i < B.length - 20; i++) { double best = double.infinity; for (int j = 0; j + 1 < A.length; j++) { final double d = _seg(B[i], A[j], A[j+1]); if (d < best) best = d; } if (best > w) w = best; } return w; })().toStringAsFixed(3));
    }
    }
  });
}