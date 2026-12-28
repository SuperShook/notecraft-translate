import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 模拟真实手写：一条平滑曲线 + 手抖噪声（幅度 handJitter 像素）。
List<Offset> handwriting(int n, double handJitter, int seed) {
  final rnd = math.Random(seed);
  final out = <Offset>[];
  double x = 40, y = 200;
  for (int i = 0; i < n; i++) {
    x += 0.35 + rnd.nextDouble() * 0.1;
    y += math.sin(i * 0.07) * 0.9;
    out.add(Offset(
      x + (rnd.nextDouble() - 0.5) * handJitter,
      y + (rnd.nextDouble() - 0.5) * handJitter,
    ));
  }
  return out;
}

double perpDist(Offset p, Offset a, Offset b) {
  final dx = b.dx - a.dx, dy = b.dy - a.dy;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return (p - a).distance;
  double t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  return (p - Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}

/// Ramer-Douglas-Peucker，迭代版。
List<Offset> rdp(List<Offset> pts, double eps) {
  if (pts.length < 3) return List<Offset>.of(pts);
  final keep = List<bool>.filled(pts.length, false);
  keep[0] = true;
  keep[pts.length - 1] = true;
  final stack = <List<int>>[<int>[0, pts.length - 1]];
  while (stack.isNotEmpty) {
    final seg = stack.removeLast();
    final a = seg[0], b = seg[1];
    double best = 0;
    int idx = -1;
    for (int i = a + 1; i < b; i++) {
      final d = perpDist(pts[i], pts[a], pts[b]);
      if (d > best) {
        best = d;
        idx = i;
      }
    }
    if (idx >= 0 && best > eps) {
      keep[idx] = true;
      stack.add(<int>[a, idx]);
      stack.add(<int>[idx, b]);
    }
  }
  return <Offset>[
    for (int i = 0; i < pts.length; i++)
      if (keep[i]) pts[i]
  ];
}

/// 抽稀后到原始折线的最大偏差（真实误差，不是 eps 的输入值）。
double maxDeviation(List<Offset> orig, List<Offset> simp) {
  double worst = 0;
  int j = 0;
  for (final p in orig) {
    while (j < simp.length - 2 &&
        perpDist(p, simp[j], simp[j + 1]) >
            perpDist(p, simp[j + 1], simp[j + 2])) {
      j++;
    }
    if (simp.length < 2) return (p - simp.first).distance;
    final d = perpDist(p, simp[j], simp[j + 1]);
    if (d > worst) worst = d;
  }
  return worst;
}

String fmt(double v) => v.toStringAsFixed(2);

void main() {
  test('rdp', () {
    print('=== RDP 抽稀：点数保留率 vs 最大几何偏差（像素）===');
    print('    手抖 0.3px（高质量数位板） / 1.0px（Surface 手指抖动量级）');
    for (final jitter in <double>[0.3, 1.0]) {
      print('');
      print('  --- hand jitter = ' + fmt(jitter) + ' px ---');
      for (final n in <int>[300, 1000]) {
        final orig = handwriting(n, jitter, 42);
        for (final eps in <double>[0.0, 0.05, 0.1, 0.2, 0.3, 0.5]) {
          final t0 = DateTime.now().microsecondsSinceEpoch;
          final simp = rdp(orig, eps);
          final dt = (DateTime.now().microsecondsSinceEpoch - t0) / 1000.0;
          final dev = maxDeviation(orig, simp);
          final pct = 100.0 * simp.length / n;
          print('  n=' + n.toString().padLeft(5) +
              '  eps=' + fmt(eps).padLeft(5) +
              '  保留 ' + pct.toStringAsFixed(1).padLeft(5) + '%' +
              '  最大偏差 ' + fmt(dev).padLeft(5) + ' px' +
              '  ' + fmt(dt).padLeft(6) + ' ms');
        }
      }
    }

    print('');
    print('=== 极端：同一公式在低抖动手写上的视觉判断阈值 ===');
    print('  参考：size 4.2 笔刷，1px 偏差 ≈ 笔宽的 24%');
    print('  参考：420x630 页面上 1px ≈ 页面宽的 1/420');
  });
}
