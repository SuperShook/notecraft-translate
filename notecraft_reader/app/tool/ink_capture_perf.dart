// 采集层效率审计：回答「自写采集层会不会拖性能」。
//
//   flutter test tool/ink_capture_perf.dart
//
// 量四件事：
//   1 单个 PointerEvent 的 Dart 处理开销（append / 归一化 / 最小线宽夹）
//   2 抽稀（几何 RDP + 压感按弧长）的开销与保留率
//   3 每帧重算轮廓：只算草稿一笔 vs 全页重算
//   4 Float32 落盘的字节成本

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

class P {
  const P(this.x, this.y, this.p);
  final double x;
  final double y;
  final double p;
}

List<P> synth(int n, {double rate = 360}) {
  final List<P> out = List<P>.empty(growable: true);
  for (int i = 0; i < n; i++) {
    final double t = i / rate;
    final double x = 200 + 120 * math.sin(t * 2.2) + i * 0.35;
    final double y = 300 + 60 * math.cos(t * 3.1);
    final double pr = (0.5 + 0.45 * math.sin(t * 1.7)).clamp(0.0, 1.0);
    out.add(P(x, y, pr));
  }
  return out;
}

double perp(P q, P a, P b) {
  final double dx = b.x - a.x, dy = b.y - a.y;
  final double len = math.sqrt(dx * dx + dy * dy);
  if (len == 0) {
    final double ex = q.x - a.x, ey = q.y - a.y;
    return math.sqrt(ex * ex + ey * ey);
  }
  return ((q.x - a.x) * dy - (q.y - a.y) * dx).abs() / len;
}

List<P> rdp(List<P> pts, double eps) {
  if (pts.length < 3) return List<P>.of(pts);
  final List<bool> keep = List<bool>.filled(pts.length, false);
  keep[0] = true;
  keep[pts.length - 1] = true;
  final List<List<int>> stack = List<List<int>>.empty(growable: true);
  stack.add(List<int>.from(<int>[0, pts.length - 1]));
  while (stack.isNotEmpty) {
    final List<int> seg = stack.removeLast();
    final int a = seg[0], b = seg[1];
    double best = -1;
    int bestI = -1;
    for (int i = a + 1; i < b; i++) {
      final double d = perp(pts[i], pts[a], pts[b]);
      if (d > best) { best = d; bestI = i; }
    }
    if (best > eps && bestI > 0) {
      keep[bestI] = true;
      stack.add(List<int>.from(<int>[a, bestI]));
      stack.add(List<int>.from(<int>[bestI, b]));
    }
  }
  final List<P> out = List<P>.empty(growable: true);
  for (int i = 0; i < pts.length; i++) {
    if (keep[i]) out.add(pts[i]);
  }
  return out;
}

List<P> thinWithPressure(List<P> geo, double epsP) {
  if (geo.length < 2) return List<P>.of(geo);
  final List<P> out = List<P>.empty(growable: true);
  out.add(geo.first);
  for (int i = 1; i < geo.length - 1; i++) {
    if ((geo[i].p - out.last.p).abs() > epsP) out.add(geo[i]);
  }
  out.add(geo.last);
  return out;
}

int us(void Function() f, {int iters = 1}) {
  final Stopwatch sw = Stopwatch()..start();
  for (int i = 0; i < iters; i++) {
    f();
  }
  sw.stop();
  return sw.elapsedMicroseconds;
}

String f2(double v) => v.toStringAsFixed(2);

void main() {
  test('采集层效率', () {
    const int rate = 360;
    const int perStroke = 720;
    final List<P> raw = synth(perStroke);
    final List<List<P>> all = List<List<P>>.empty(growable: true);
    for (int s = 0; s < 150; s++) {
      all.add(synth(perStroke - s * 4));
    }

    print('=== 1 单个 PointerEvent 的采集开销（一笔 ' + perStroke.toString() + ' 点） ===');
    final List<P> bufA = List<P>.empty(growable: true);
    final int aUs = us(() {
      bufA.clear();
      for (final P q in raw) { bufA.add(q); }
    }, iters: 200);

    final List<double> px = List<double>.empty(growable: true);
    final List<double> py = List<double>.empty(growable: true);
    final List<double> pp = List<double>.empty(growable: true);
    final int bUs = us(() {
      px.clear(); py.clear(); pp.clear();
      for (final P q in raw) {
        px.add(q.x); py.add(q.y);
        pp.add(q.p < 0.02 ? 0.02 : (q.p > 1 ? 1 : q.p));
      }
    }, iters: 200);

    final List<double> packs = List<double>.empty(growable: true);
    final int cUs = us(() {
      packs.clear();
      for (final P q in raw) {
        final double p = q.p < 0.02 ? 0.02 : (q.p > 1 ? 1 : q.p);
        packs.add(q.x); packs.add(q.y); packs.add(p); packs.add(1);
      }
    }, iters: 200);

    final double peA = aUs / 200 / perStroke;
    final double peB = bUs / 200 / perStroke;
    final double peC = cUs / 200 / perStroke;
    print('  A 纯 append                 ' + f2(peA) + ' us/点');
    print('  B append + 归一化 + 夹线宽   ' + f2(peB) + ' us/点');
    print('  C B + 落盘四元组构造         ' + f2(peC) + ' us/点');
    print('  → 360Hz 一秒采集开销        ' + f2(peC * rate) + ' us/s');
    print('  → 每帧(60fps)均摊            ' + f2(peC * rate / 60) + ' us/帧');
    print('  → 占 16.7ms 帧预算           ' + f2(peC * rate / 60 / 16667 * 100) + ' %');

    print('');
    print('=== 2 抽稀开销与保留率 ===');
    final List<double> epss = List<double>.from(<double>[0.1, 0.15, 0.3]);
    for (final double eps in epss) {
      final int t = us(() { rdp(raw, eps); }, iters: 200);
      final List<P> kept = rdp(raw, eps);
      print('  几何 RDP eps=' + f2(eps) + '  ' + f2(t / 200 / 1000) +
          ' ms/笔   保留 ' + kept.length.toString() + '/' + perStroke.toString() +
          ' (' + f2(kept.length / perStroke * 100) + '%)');
    }
    final List<P> geo15 = rdp(raw, 0.15);
    final List<double> epsPs = List<double>.from(<double>[0.01, 0.02, 0.04]);
    for (final double epsP in epsPs) {
      final int t = us(() { thinWithPressure(geo15, epsP); }, iters: 500);
      final List<P> kept = thinWithPressure(geo15, epsP);
      print('  压感按弧长 eps=' + f2(epsP) + '  ' + f2(t / 500 / 1000) +
          ' ms/笔   保留 ' + kept.length.toString() + '/' + geo15.length.toString() +
          '  (总保留率 ' + f2(kept.length / perStroke * 100) + '%)');
    }

    print('');
    print('=== 3 每帧轮廓重算（perfect_freehand） ===');
    final StrokeOptions draft = StrokeOptions(
      size: 4.2, thinning: 0.75, smoothing: 0.45, streamline: 0.3,
      simulatePressure: false, isComplete: false,
    );
    final StrokeOptions done = StrokeOptions(
      size: 4.2, thinning: 0.75, smoothing: 0.45, streamline: 0.3,
      simulatePressure: false, isComplete: true,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
    );
    List<PointVector> pv(List<P> pts) {
      final List<PointVector> o = List<PointVector>.empty(growable: true);
      for (final P q in pts) { o.add(PointVector(q.x, q.y, q.p)); }
      return o;
    }
    final List<P> draftPts = raw.sublist(0, 600);
    final int dUs = us(() { getStroke(pv(draftPts), options: draft); }, iters: 200);
    print('  草稿一笔 600 点（每帧一次）   ' + f2(dUs / 200 / 1000) + ' ms/帧');
    final List<int> ns = List<int>.from(<int>[30, 60, 150]);
    for (final int n in ns) {
      final List<List<P>> page = all.sublist(0, n);
      final int t = us(() {
        for (final List<P> s in page) { getStroke(pv(s), options: done); }
      }, iters: 20);
      final double ms = t / 20 / 1000;
      print('  全页重算 ' + n.toString() + ' 笔              ' + f2(ms) +
          ' ms/帧   超 16.7ms: ' + (ms > 16.7 ? '超' : '不超'));
    }

    print('');
    print('=== 4 落盘成本 ===');
    final int pkUs = us(() {
      final Float32List f = Float32List(raw.length * 3);
      for (int i = 0; i < raw.length; i++) {
        f[i * 3] = raw[i].x;
        f[i * 3 + 1] = raw[i].y;
        f[i * 3 + 2] = raw[i].p;
      }
      f.buffer.asUint8List();
    }, iters: 200);
    print('  Float32 打包 ' + raw.length.toString() + ' 点       ' + f2(pkUs / 200 / 1000) +
        ' ms    ' + (raw.length * 12).toString() + ' 字节 (12B/点)');
    final List<P> thin = thinWithPressure(rdp(raw, 0.15), 0.02);
    print('  抽稀后实际体积               ' + thin.length.toString() + ' 点 = ' +
        (thin.length * 12).toString() + ' 字节/笔');
  });
}