import 'dart:ui' show Offset;

/// 压力 -> 线宽倍率的折线曲线。
///
/// 从原型链 `proto/ink/ink_contract.dart:75-137` 摘出，但做了两处收敛：
///   · 归一化抛异常改成钳制（正式链读的是磁盘数据，不能让一条坏记录炸掉整页）；
///   · 增加 `cacheKey`，供 `_geomKeyOf` 拼缓存键。
///
/// 约定：x = 原始压力 0..1，y = 宽度倍率 0..1（>1 会被 effectivePressure 钳到 1）。
class PressureCurve {
  PressureCurve(List<Offset> points) : _pts = _normalize(points);

  final List<Offset> _pts;

  List<Offset> get points => List<Offset>.unmodifiable(_pts);

  static List<Offset> _normalize(List<Offset> raw) {
    if (raw.length < 2) return const <Offset>[Offset(0, 1), Offset(1, 1)];
    final List<Offset> s = List<Offset>.of(raw)
      ..sort((Offset a, Offset b) => a.dx.compareTo(b.dx));
    // 磁盘数据可能越界：钳制而不是抛，保证老存档一定能画出来。
    final List<Offset> out = <Offset>[
      for (final Offset p in s)
        Offset(p.dx.clamp(0.0, 1.0), p.dy < 0 ? 0.0 : p.dy),
    ];
    if (out.first.dx > 1e-9) out.insert(0, Offset(0, out.first.dy));
    if (out.last.dx < 1 - 1e-9) {
      out.add(Offset(1, out.last.dy));
    }
    return out;
  }

  /// p=0 处的取值 = 地板：压力归零时线宽是否归零，就看这一个数。
  double get floor => at(0);

  double at(double p) {
    final double x = p.isNaN ? 0 : p.clamp(0.0, 1.0);
    if (x <= _pts.first.dx) return _pts.first.dy;
    for (int i = 1; i < _pts.length; i++) {
      final Offset a = _pts[i - 1];
      final Offset b = _pts[i];
      if (x <= b.dx) {
        final double span = b.dx - a.dx;
        if (span <= 0) return b.dy;
        final double u = (x - a.dx) / span;
        return a.dy + (b.dy - a.dy) * u;
      }
    }
    return _pts.last.dy;
  }

  String get cacheKey => _pts
      .map(
        (Offset p) => '${p.dx.toStringAsFixed(3)}:${p.dy.toStringAsFixed(3)}',
      )
      .join(',');

  List<List<double>> toJson() => <List<double>>[
    for (final Offset p in _pts) <double>[p.dx, p.dy],
  ];

  static PressureCurve fromJson(List<Object?> json) => PressureCurve(<Offset>[
    for (final Object? e in json)
      if (e is List<Object?>)
        Offset((e[0]! as num).toDouble(), (e[1]! as num).toDouble()),
  ]);

  @override
  String toString() => 'PressureCurve($cacheKey)';
}

/// 五支笔用的内置曲线。
///
/// `legacy` 是现行链唯一的硬编码行为（paged_ink_layer.dart:1466 的 0.15+0.85p），
/// 单独留一支，保证「圆珠/软头」两档与现状逐像素一致。
abstract class PressureCurves {
  /// 等宽：压力对它毫无影响。圆珠笔 / 旧存档。
  static final PressureCurve flat = PressureCurve(<Offset>[
    const Offset(0, 1),
    const Offset(1, 1),
  ]);

  /// 0.15 + 0.85p。现行 stylus 模式；轻按不断线，重按正好 1.0（不变宽）。
  static final PressureCurve legacy = PressureCurve(<Offset>[
    const Offset(0, 0.15),
    const Offset(1, 1.0),
  ]);

  /// 0.55 + 0.45p。轻微粗细变化，铅笔 / 钢笔用。
  static final PressureCurve gentle = PressureCurve(<Offset>[
    const Offset(0, 0.55),
    const Offset(1, 1.0),
  ]);

  /// 0.1 + 0.9p，中低力度抬起来一点。毛笔用。
  static final PressureCurve strong = PressureCurve(<Offset>[
    const Offset(0, 0.10),
    const Offset(0.2, 0.28),
    const Offset(0.5, 0.62),
    const Offset(1, 1.0),
  ]);
}
