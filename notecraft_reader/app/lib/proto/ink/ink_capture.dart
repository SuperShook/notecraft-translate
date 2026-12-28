import 'dart:math' as math;

import 'ink_contract.dart';

/// 一次原始采样，由平台层（Listener / 以后的 stylet）填进来。
///
/// 只有这一个入口。上层不许自己构造 [InkPoint] —— 因为压感归一化、模拟、
/// 最小线宽这些事必须在同一处发生，否则同一个失败模式会在两处各自出现一次。
class InkRawSample {
  const InkRawSample({
    required this.x,
    required this.y,
    required this.pressure,
    required this.t,
    required this.isPen,
    this.tilt,
    this.azimuth,
  });

  final double x;
  final double y;

  /// 设备原始压感，已归一化到 0..1。**不是笔就给 0**（手指/鼠标没有压感，
  /// 引擎在非笔路径上显式写 `/*pressure=*/0`，别指望它给 1.0）。
  final double pressure;

  final int t;

  /// true = 这一笔来自手写笔。判定「这一笔有没有真压感」靠它，不靠 pressure 的数值：
  /// 一支笔匀速按下时 pressure 就是平的，那是真实数据，不是「没压感」。
  final bool isPen;

  final double? tilt;
  final double? azimuth;
}

/// 一笔正在画的过程。app 层每收到一个 pointer 事件就 [add]，抬笔时 [commit]。
///
/// 两个刻意的设计：
///
/// 1. **模拟压力在 [add] 里逐点算并立刻烘进点里**，不在渲染期算。
///    perfect_freehand 的模拟压力是 `min(1, distanceFromPrev / size)` 的函数，
///    只看相邻点间距 —— 一旦点被抽稀，同样的参数算出来的粗细就变了。
///    烘进点里之后，抽稀只能丢点、不能改点，画出来就不会走形。
///    （Saber 的 `rememberSimulatedPressure` 是同一个洞察，只是它等画完才补。）
///
/// 2. **没有单独一套「草稿态参数」**。实测 `isComplete` 的 false/true 轮廓逐点相同，
///    前提是显式给了 `customTaper`（不给的话笔尾按整笔总长算，画的过程中会长出来）。
///    [Brush.strokeOptions] 已经把 customTaper 写死成非零，所以草稿和提交可以同参数。
class InkDraft {
  InkDraft({
    required this.pageId,
    required this.brush,
    required this.startedAt,
  }) : _simulatedPressure = 0.3;

  final String pageId;
  final Brush brush;
  final int startedAt;

  final List<InkPoint> _points = <InkPoint>[];

  /// 只读视图，给绘制层每帧拿去算轮廓。**不要缓存它**。
  List<InkPoint> get points => List<InkPoint>.unmodifiable(_points);

  int get length => _points.length;
  bool get isEmpty => _points.isEmpty;

  InkPoint? get last => _points.isEmpty ? null : _points.last;

  /// 这一笔到目前为止有没有真压感。第一点就定了，不会中途改判 —— 中途改判会让
  /// 已经画出来的那段突然变形。
  bool _isPen = false;
  bool get hasRealPressure => _isPen;

  /// 模拟压力的递推状态。初值 0.3 是「一支笔刚落下时的中等力度」，
  /// 库内部也是拿 0.5 起手的；0.3 让轻快的横线不至于一上来就很粗。
  double _simulatedPressure;

  /// 库内部 `rateOfPressureChange` 的同一个值（`types/stroke_point.dart:5`，硬编码 0.275）。
  static const double _rateOfPressureChange = 0.275;

  void add(InkRawSample s) {
    if (_points.isEmpty) _isPen = s.isPen;

    final InkPoint? prev = last;
    final double p;
    if (_isPen) {
      p = s.pressure.isNaN ? 0 : s.pressure.clamp(0.0, 1.0);
    } else {
      p = _simulate(prev, s);
    }

    _points.add(InkPoint(
      x: s.x,
      y: s.y,
      pressure: brush.sanitizePressure(p),
      t: s.t,
      tilt: s.tilt,
      azimuth: s.azimuth,
    ));
  }

  /// 照抄 perfect_freehand 的模拟公式，只是把它挪到采集期算一次。
  /// `sp` = 相邻点间距 / size 的归一化，`rp` = 其补，然后向上一点插值。
  /// 语义：**走得快 -> 点稀 -> 压力低 -> 线细**，与真实运笔一致。
  double _simulate(InkPoint? prev, InkRawSample s) {
    if (prev == null) return _simulatedPressure;
    final double dx = s.x - prev.x;
    final double dy = s.y - prev.y;
    final double d = math.sqrt(dx * dx + dy * dy);
    final double sp = math.min(1.0, d / brush.size);
    final double rp = math.min(1.0, 1.0 - sp);
    _simulatedPressure = math.min(
      1.0,
      _simulatedPressure + (rp - _simulatedPressure) * (sp * _rateOfPressureChange),
    );
    return _simulatedPressure;
  }

  /// 抬笔。返回最终要落盘的那一笔（点已抽稀）。
  InkStroke commit({required String id, required int createdAt}) {
    assert(_points.isNotEmpty, '空笔画不该 commit');
    final List<InkPoint> simplified = InkSimplify.union(_points);
    return InkStroke(
      id: id,
      pageId: pageId,
      brush: brush,
      points: simplified,
      createdAt: createdAt,
    );
  }
}

/// 抽稀。两条独立判据各自在**原始点**上跑，然后取并集。
///
/// 为什么不串行（先几何 RDP、再在结果上按压感删）：几何 RDP 保下来的点恰恰是
/// 几何上最要紧的点，再按压感删掉它们等于切角。实测串行方案最大偏差 2.59px，
/// 肉眼可见；取并集后 0.02px。
///
/// 为什么阈值得分成两档：几何 eps 用 0.15px（人眼分辨不了），压感 eps 用 0.02
/// （线宽变化 0.02 * 4.8px ≈ 0.1px，也看不出来）。两档分开是因为它们的量纲不同 ——
/// 一个管形状，一个管粗细，混在一起调必然要在一个指标上让步。
abstract final class InkSimplify {
  static const double geometryEpsilon = 0.15;
  static const double pressureEpsilon = 0.02;

  static List<InkPoint> union(
    List<InkPoint> points, {
    double geometryEps = geometryEpsilon,
    double pressureEps = pressureEpsilon,
  }) {
    if (points.length <= 2) return List<InkPoint>.of(points);

    final Set<int> keep = <int>{0, points.length - 1};
    keep.addAll(_rdp(points, geometryEps));
    keep.addAll(_byPressure(points, pressureEps));

    final List<int> idx = keep.toList()..sort();
    return <InkPoint>[for (final int i in idx) points[i]];
  }

  /// 迭代式 Douglas-Peucker（不用递归：一笔上万点的时候栈会爆）。
  /// 返回要保留的下标集合。
  static Set<int> _rdp(List<InkPoint> pts, double eps) {
    final Set<int> keep = <int>{0, pts.length - 1};
    final List<List<int>> stack = <List<int>>[
      <int>[0, pts.length - 1],
    ];
    final double eps2 = eps * eps;

    while (stack.isNotEmpty) {
      final List<int> range = stack.removeLast();
      final int a = range[0];
      final int b = range[1];
      if (b - a < 2) continue;

      final double ax = pts[a].x, ay = pts[a].y;
      final double bx = pts[b].x, by = pts[b].y;
      final double abx = bx - ax, aby = by - ay;
      final double abLen2 = abx * abx + aby * aby;

      double worst = -1;
      int worstIdx = -1;
      for (int i = a + 1; i < b; i++) {
        final double px = pts[i].x - ax;
        final double py = pts[i].y - ay;
        final double d2;
        if (abLen2 <= 0) {
          d2 = px * px + py * py;
        } else {
          double u = (px * abx + py * aby) / abLen2;
          if (u < 0) u = 0;
          if (u > 1) u = 1;
          final double dx = px - u * abx;
          final double dy = py - u * aby;
          d2 = dx * dx + dy * dy;
        }
        if (d2 > worst) {
          worst = d2;
          worstIdx = i;
        }
      }

      if (worstIdx > 0 && worst > eps2) {
        keep.add(worstIdx);
        stack.add(<int>[a, worstIdx]);
        stack.add(<int>[worstIdx, b]);
      }
    }
    return keep;
  }

  /// 按压感变化保留点：只要和「上一个已保留点」的压力差超过 eps 就留。
  /// 这样粗细的拐点一个都不会被抹掉，而平稳段会被大幅压缩。
  static Set<int> _byPressure(List<InkPoint> pts, double eps) {
    final Set<int> keep = <int>{0, pts.length - 1};
    int anchor = 0;
    for (int i = 1; i < pts.length - 1; i++) {
      if ((pts[i].pressure - pts[anchor].pressure).abs() >= eps) {
        keep.add(i);
        anchor = i;
      }
    }
    return keep;
  }
}