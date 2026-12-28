import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:perfect_freehand/perfect_freehand.dart';

import '../../engines/book_locator.dart';
import '../anchor/anchor.dart';

/// 笔迹链条的第①层：一个采样点。
///
/// 定位（页码 / 章节 / 字符偏移）不在这里，由上层用 BookLocator 存；
/// 这里只管「这一笔在页框上的几何形状」，所以坐标是页框坐标，不是屏幕坐标。
class InkPoint {
  const InkPoint({
    required this.x,
    required this.y,
    required this.pressure,
    required this.t,
    this.tilt,
    this.azimuth,
  });

  final double x;
  final double y;

  /// 0..1。**没有真压感的输入（鼠标 / 手指）在采集端模拟后写回这里，之后永不重算。**
  /// 这一条是硬规矩：模拟压力依赖相邻点距离，一旦留到渲染期，抽稀一次粗细就变一次。
  final double pressure;

  /// 毫秒。只用于回放、统计、以后的速度笔刷。**渲染链不读它** —— 已核实
  /// perfect_freehand 的 radius 只由 pressure 决定，不掺时间。
  final int t;

  /// 倾斜，弧度。Windows 引擎给不了（FlutterPointerEvent 无 tilt 字段），
  /// 留位等 stylet 从 PEN_MASK_TILT_X/Y 补，拿不到就存 null。
  final double? tilt;

  /// 方位角，弧度。同上。
  final double? azimuth;

  Offset get offset => Offset(x, y);

  Map<String, Object?> toJson() => <String, Object?>{
        'x': x,
        'y': y,
        'p': pressure,
        't': t,
        if (tilt != null) 'ti': tilt,
        if (azimuth != null) 'az': azimuth,
      };

  static InkPoint fromJson(Map<String, Object?> json) => InkPoint(
        x: (json['x']! as num).toDouble(),
        y: (json['y']! as num).toDouble(),
        pressure: (json['p']! as num).toDouble(),
        t: (json['t']! as num).toInt(),
        tilt: (json['ti'] as num?)?.toDouble(),
        azimuth: (json['az'] as num?)?.toDouble(),
      );

  @override
  String toString() => 'InkPoint(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)}, p=${pressure.toStringAsFixed(3)})';
}

/// 「压力 → 线宽比例」曲线。第②层唯一的可调旋钮，也就是将来压感曲线编辑器编辑的东西。
///
/// 表示成按 x 升序的折线控制点。为什么是这个形状而不是贝塞尔：
///   1 可序列化（贝塞尔要存 4 个控制点 + 类型，还容易过冲把线宽算成负的）；
///   2 单调可控（折线只需要保证 y >= 0 就绝不会出现负线宽）；
///   3 编辑器好做（拖点即可，不用管手柄）。
///
/// 因为 Brush 把 perfect_freehand 的 thinning 写死成 1.0，
/// 库内部实际调用的是 easing(p)，所以这里的 `at(p)` **就是**最终的线宽比例，
/// 不需要再做 [0.5-thinning/2, 0.5+thinning/2] 的定义域重映射。
class PressureCurve {
  PressureCurve(List<Offset> points) : _pts = _normalize(points);

  final List<Offset> _pts;

  List<Offset> get points => List<Offset>.unmodifiable(_pts);

  static List<Offset> _normalize(List<Offset> raw) {
    if (raw.length < 2) {
      throw ArgumentError.value(raw, 'points', '至少要有 2 个控制点');
    }
    final List<Offset> s = List<Offset>.of(raw)
      ..sort((Offset a, Offset b) => a.dx.compareTo(b.dx));
    if (s.first.dx > 1e-9) {
      throw ArgumentError.value(raw, 'points', '第一个点的 x 必须是 0');
    }
    if (s.last.dx < 1 - 1e-9) {
      throw ArgumentError.value(raw, 'points', '最后一个点的 x 必须是 1');
    }
    for (final Offset p in s) {
      if (p.dy < 0) {
        throw ArgumentError.value(raw, 'points', 'y 不能为负（会算出负线宽）');
      }
    }
    return s;
  }

  /// 线性插值求值。控制在 10 个点以内，线性扫描比二分快。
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

  /// p=0 处的取值 = 「地板」：压力归零时线宽是否归零，就看这一个数。
  double get floor => at(0);

  List<List<double>> toJson() => <List<double>>[
        for (final Offset p in _pts) <double>[p.dx, p.dy],
      ];

  static PressureCurve fromJson(List<Object?> json) => PressureCurve(<Offset>[
        for (final Object? e in json)
          if (e is List<Object?>)
            Offset(
              (e[0]! as num).toDouble(),
              (e[1]! as num).toDouble(),
            ),
      ]);

  @override
  String toString() => 'PressureCurve(${_pts.map((Offset p) =>
      '(${p.dx.toStringAsFixed(2)}->${p.dy.toStringAsFixed(2)})').join(' ')})';
}

/// 内置曲线。注意 `linear` 就是当前选定的基准：压力归零线宽归零，最容易看出压感有没有接通。
abstract final class PressureCurves {
  /// C(p) = p。SpeedyNote 式。轻笔会一直细到 0，肉眼最容易验证压感链路。
  static final PressureCurve linear = PressureCurve(<Offset>[
    const Offset(0, 0),
    const Offset(1, 1),
  ]);

  /// C(p) = 0.5 + p。Saber 的默认观感：整笔偏胖，轻重差别温和，永远不会断线。
  static final PressureCurve soft = PressureCurve(<Offset>[
    const Offset(0, 0.5),
    const Offset(1, 1.5),
  ]);

  /// C(p) = 0.16 + 0.84 * p^0.8 的折线近似：有地板 + 中低力度抬起来。
  static final PressureCurve floored = PressureCurve(<Offset>[
    const Offset(0, 0.16),
    const Offset(0.2, 0.286),
    const Offset(0.3, 0.481),
    const Offset(0.5, 0.642),
    const Offset(0.8, 0.832),
    const Offset(1, 1.0),
  ]);
}

/// 一支笔 = 一组参数。**没有「笔刷引擎」这个东西**（Saber 的钢笔 vs 圆珠笔只差一个 bool）。
///
/// 刻意不暴露的字段（全部在 [strokeOptions] 里写死，调用者碰不到）：
///   * `simulatePressure` —— 库默认 true，注释原话 `If true, the input point's pressures
///     are not used at all.`。我们永远 false：模拟发生在采集端，且已写回点里。
///   * `thinning` —— 写死 1.0，这样 `easing` 的参数恰好等于 pressure，
///     [PressureCurve] 就是最终的线宽比例，不需要定义域重映射。
///   * `streamline` —— 写死 0。它是「每个点向上一个点靠拢固定比例」的指数平滑，
///     按点密度算；抽稀之后同样的 0.5 会变成完全不同的形状（实测偏差 0.04px -> 0.67px，17 倍）。
///   * `smoothing` —— 写死 0。同理，它决定轮廓点的最小间距（size * smoothing）；
///     平滑改为以后在几何层按弧长做。
///   * `isComplete` —— 写死 true。实测 false/true 的轮廓逐点完全相同，
///     它只影响上层要不要做贝塞尔拟合。
class Brush {
  Brush({
    required this.id,
    required this.name,
    required this.nominalWidth,
    required this.curve,
    required this.taper,
  })  : assert(nominalWidth > 0, 'nominalWidth 必须 > 0'),
        assert(taper > 0, 'taper 必须 > 0：只开 taperEnabled 不给 customTaper，'
            'taper 长度会取整笔总长，短笔会被收成橄榄形'),
        assert(curve.at(0.5) > 0, '曲线在 p=0.5 处不能是 0，否则反解不出 size');

  final String id;
  final String name;

  /// 压力 0.5 处的线宽（页框单位 px）。这样调压感曲线不会顺带把整支笔变粗变细。
  final double nominalWidth;

  final PressureCurve curve;

  /// 两端渐细的长度（px）。必须显式给：库的 taper 默认取 max(size, 整笔总长)。
  final double taper;

  /// 反解出 perfect_freehand 的 `size`：radius = size * curve(p)，所以 width = 2*size*curve(p)。
  double get size => nominalWidth / (2 * curve.at(0.5));

  /// 压感落地前的最后一道闸：NaN 归零、超出 0..1 夹死、并且把「这一笔的最小线宽」
  /// 反向写进压力里。
  ///
  /// 为什么要在压力上夹而不是在渲染时 qMax 线宽：线宽是在轮廓里算出来的多边形顶点，
  /// 事后夹线宽等于把多边形往外推，起笔收笔的尖会变成平头。夹压感则轮廓形状是自洽的。
  /// 地板来自 [floorPressure]：曲线在 p=0 处不为 0 时，压力本来就不该掉到 0。
  double sanitizePressure(double p) {
    if (p.isNaN) return floorPressure;
    return p.clamp(floorPressure, 1.0);
  }

  /// 压力下限。曲线地板为 0 时返回 0（压力归零线宽归零，这是选定的基准行为）；
  /// 有地板时返回「线宽恰好等于地板线宽」的那个压力，保证采集端不会送出让线消失的点。
  double get floorPressure {
    final double f = curve.floor;
    if (f <= 0) return 0;
    double lo = 0;
    double hi = 1;
    for (int i = 0; i < 24; i++) {
      final double mid = (lo + hi) / 2;
      if (curve.at(mid) < f) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hi;
  }

  /// 某个压力下实际画出来的线宽（px）。
  double widthAt(double pressure) =>
      2 * size * curve.at(pressure.isNaN ? 0 : pressure.clamp(0.0, 1.0));

  /// 点一下（单点笔迹）画出来的直径。
  ///
  /// **不能用 `widthAt(压力)` 来算它**：一次点击没有可信的力度信息 ——
  /// 鼠标走的是模拟压感（初值 0.3，纯属约定），数位笔在落笔那一瞬又常常报 0
  /// 或一个很小的值。拿它算直径的结果就是「点一下变细点」，极端情况
  /// （线性基准笔 + 压力 0）直径直接等于 0 —— 画不出东西。
  ///
  /// 所以一个点画成**笔的名义宽度**，即「中等力度下这支笔有多粗」，
  /// 这正好是用户对「笔刷正常宽度」的直觉。
  double get dotDiameter => nominalWidth;

  /// 这一组压力下，几何层算出来的墨会不会薄到看不见。
  ///
  /// 典型触发：设备报的压力全是 0，而曲线地板也是 0（线性基准笔就是这样）。
  /// 那时轮廓多边形退化成零面积，`drawPath` 一个像素都不画 —— **用户写了却看不见**。
  /// 画家据此退回「按名义宽度描一条中心线」，保证写下去的墨一定看得见。
  bool inkVanishesAt(Iterable<double> pressures) {
    bool any = false;
    for (final double p in pressures) {
      any = true;
      if (widthAt(p) >= 0.5) return false;
    }
    return any;
  }

  /// 压力归零时的线宽。0 表示「压力归零线宽归零」。
  double get minWidth => widthAt(0);

  double get maxWidth => widthAt(1);

  StrokeOptions strokeOptions() => StrokeOptions(
        size: size,
        thinning: 1.0,
        smoothing: 0.0,
        streamline: 0.0,
        simulatePressure: false,
        isComplete: true,
        easing: curve.at,
        start: StrokeEndOptions.start(taperEnabled: true, customTaper: taper),
        end: StrokeEndOptions.end(taperEnabled: true, customTaper: taper),
      );

  /// 点 -> 轮廓多边形。这是第②层唯一的出口，纯函数，不缓存任何东西。
  List<Offset> outline(List<PointVector> points) {
    if (points.isEmpty) return const <Offset>[];
    return getStroke(points, options: strokeOptions());
  }

  Brush copyWith({String? name, double? nominalWidth, PressureCurve? curve, double? taper}) =>
      Brush(
        id: id,
        name: name ?? this.name,
        nominalWidth: nominalWidth ?? this.nominalWidth,
        curve: curve ?? this.curve,
        taper: taper ?? this.taper,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'w': nominalWidth,
        'curve': curve.toJson(),
        'taper': taper,
      };

  static Brush fromJson(Map<String, Object?> json) => Brush(
        id: json['id']! as String,
        name: json['name']! as String,
        nominalWidth: (json['w']! as num).toDouble(),
        curve: PressureCurve.fromJson(json['curve']! as List<Object?>),
        taper: (json['taper']! as num).toDouble(),
      );

  @override
  String toString() => 'Brush($id, w=${nominalWidth.toStringAsFixed(2)}, '
      'taper=${taper.toStringAsFixed(1)}, '
      'min/max= ${minWidth.toStringAsFixed(2)}/${maxWidth.toStringAsFixed(2)})';
}

/// 内置笔。原型阶段就三支，对应界面上的钢笔 / 荧光笔 / 铅笔。
abstract final class Brushes {
  /// 基准笔：线性压感。当前选定的测试基准（C 曲线）。
  static final Brush pen = Brush(
    id: 'pen',
    name: '钢笔',
    nominalWidth: 2.4,
    curve: PressureCurves.linear,
    taper: 4,
  );

  /// 荧光笔：等宽，不吃压感（曲线是常量 1，压力对它毫无影响）。
  static final Brush highlighter = Brush(
    id: 'highlighter',
    name: '荧光笔',
    nominalWidth: 14,
    curve: PressureCurve(<Offset>[const Offset(0, 1), const Offset(1, 1)]),
    taper: 1,
  );

  /// 铅笔：同样的线性压感，但名义线宽细一点、收笔更短，方便对比观感。
  static final Brush pencil = Brush(
    id: 'pencil',
    name: '铅笔',
    nominalWidth: 1.6,
    curve: PressureCurves.linear,
    taper: 3,
  );

  static final List<Brush> all = <Brush>[pen, highlighter, pencil];
}

/// 一笔。第①层落盘的最小单位。
///
/// 刻意**不存**轮廓多边形：轮廓是 [Brush.outline] 的纯函数结果，存了就锁死笔刷，
/// 以后换曲线旧笔迹永远不会变。Saber 也是这么做的（`_lowQualityPolygon ??= ...` 只是缓存）。
class InkStroke {
  InkStroke({
    required this.id,
    required this.pageId,
    required this.brush,
    required this.points,
    required this.createdAt,
    this.anchor,
    this.layerId = baseLayer,
  }) : assert(points.isNotEmpty, '一笔至少要有一个点');

  /// 默认层。老数据（没有图层概念时写的）一律落在这里。
  static const String baseLayer = 'l0';

  final String id;

  /// 「这一笔落在哪一页」的**粗索引**，不是位置。换纸张尺寸 / 换排版之后，
  /// 同一页号里已经完全不是原来那段内容了 —— 位置由 [anchor] 负责。
  /// 保留它是为了让 [InkPage.add] 的不变量（笔画与页必须一致）继续成立。
  final String pageId;

  /// 这一笔跟着**纸上的什么东西**走（契约见 DECISIONS-anchor-v1 §C）。
  ///
  /// null = 老数据，只有 [pageId]（裸页锚）：[project] 原样返回坐标，零迁移成本。
  final Anchor? anchor;

  /// 这一笔属于哪一层。
  ///
  /// 图层的作用只有一个：让橡皮的「裁剪」与「穿透」**真的不一样**。
  /// 只有一层时那两档行为完全相同，用户按下去找不到差别。
  /// 层序 = 每层第一次出现的前后（见 [InkPage.orderedStrokes]），后画的层盖在上面。
  final String layerId;

  /// 落笔那一刻的笔刷快照。**必须跟着笔画一起存**，否则改笔刷会让所有旧笔迹变样。
  final Brush brush;

  final List<InkPoint> points;
  final int createdAt;

  int get length => points.length;

  List<PointVector> get vectors => <PointVector>[
        for (final InkPoint p in points) PointVector(p.x, p.y, p.pressure),
      ];

  /// 换一层（落笔时由界面指定「现在画在哪一层」）。
  InkStroke withLayer(String id) => InkStroke(
        id: this.id,
        pageId: pageId,
        brush: brush,
        points: points,
        createdAt: createdAt,
        anchor: anchor,
        layerId: id,
      );

  /// 补一个锚（采集时还不知道锚，落盘前才算得出来）。
  ///
  /// 只在 [anchor] 为 null 时有意义；已有锚的笔画不该被重新挂到别处。
  InkStroke withAnchor(Anchor a) => InkStroke(
        id: id,
        pageId: pageId,
        brush: brush,
        points: points,
        createdAt: createdAt,
        anchor: a,
        layerId: layerId,
      );

  /// 只用于统计与界面提示，不参与渲染：这一笔的压感可见度 = (最粗 - 最细) / 平均线宽。
  double get pressureSpan {
    double lo = double.infinity;
    double hi = -double.infinity;
    double sum = 0;
    for (final InkPoint p in points) {
      if (p.pressure < lo) lo = p.pressure;
      if (p.pressure > hi) hi = p.pressure;
      sum += p.pressure;
    }
    final double mean = sum / points.length;
    if (mean <= 0) return 0;
    return (hi - lo) / mean;
  }

  /// 这一笔在当前上下文下应该画在哪。锚解析不出来（missing）时返回 null ——
  /// 宁可不画，也不画在错的地方（DECISIONS-anchor-v1 §A4）。
  ///
  /// **每一笔只做一次刚体变换**，这里全是纯平移：锚的位移算一次，整笔加上去。
  /// 逐点重锚会把笔画拉变形（§F4 的「大胖子」就是这么来的）—— 绕着「一行字」
  /// 画的圈在重排后必须还是个圈，哪怕那行字已经变成三行。
  ///
  /// 页锚走的是精确路径：目标点是 [PageAnchor.pointIn] 在**当前**页框里的位置，
  /// 起点是它在**落笔时**那张纸上的位置（锚自己记的 pageW/pageH 与 rotation，
  /// 采集端把这两个数记成当时的页框尺寸与旋转）。
  Future<List<Offset>?> project(AnchorContext ctx) async {
    final Anchor? a = anchor;
    if (a == null) {
      // 老数据：坐标就是位置。原样返回，一个数都不动。
      return <Offset>[for (final InkPoint p in points) p.offset];
    }
    if (a is PageAnchor) {
      if ((await a.resolve(ctx)).isEmpty) return null;
      final Offset was = a.pointIn(
        Size(a.pageW, a.pageH),
        rotationOverride: a.rotation,
      );
      final Offset now = a.pointIn(ctx.pageFrame, rotationOverride: ctx.rotation);
      return _shiftedBy(now - was);
    }
    // 文字区间 / 页边 / 成对锚：矩形一律现算，落笔时的矩形根本没落盘（§A），
    // 所以用这一笔的包围盒中心去对齐当前矩形的中心 —— 同样只是一次平移。
    final Rect? box = _unionOf(await a.resolve(ctx));
    if (box == null) return null;
    return _shiftedBy(box.center - _storedBox().center);
  }

  List<Offset> _shiftedBy(Offset d) => <Offset>[
        for (final InkPoint p in points) p.offset + d,
      ];

  /// 落笔时这一笔的包围盒（存的坐标原样用，不含任何变换）。
  Rect _storedBox() {
    double left = points.first.x;
    double right = left;
    double top = points.first.y;
    double bottom = top;
    for (final InkPoint p in points) {
      left = math.min(left, p.x);
      right = math.max(right, p.x);
      top = math.min(top, p.y);
      bottom = math.max(bottom, p.y);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// 多个矩形（可能跨页）的外接盒。锚解析不出来时是 null。
  static Rect? _unionOf(Map<int, List<Rect>> rects) {
    Rect? box;
    for (final List<Rect> group in rects.values) {
      for (final Rect r in group) {
        box = box == null ? r : box.expandToInclude(r);
      }
    }
    return box;
  }

  Map<String, Object?> toJson() {
    final Anchor? a = anchor;
    return <String, Object?>{
      'id': id,
      'page': pageId,
      'brush': brush.toJson(),
      't': createdAt,
      'pts': <Object?>[for (final InkPoint p in points) p.toJson()],
      // 老格式没有这个字段（null 时省略），读回去就是 null = 裸页锚。
      if (a != null) 'a': anchorToJson(a),
      // 默认层不写盘：旧文件读回来自然落到 baseLayer，不用迁移。
      if (layerId != baseLayer) 'l': layerId,
    };
  }

  static InkStroke fromJson(Map<String, Object?> json) => InkStroke(
        id: json['id']! as String,
        pageId: json['page']! as String,
        brush: Brush.fromJson(json['brush']! as Map<String, Object?>),
        createdAt: (json['t']! as num).toInt(),
        points: <InkPoint>[
          for (final Object? e in json['pts']! as List<Object?>)
            InkPoint.fromJson(e! as Map<String, Object?>),
        ],
        anchor: anchorFromJson(json['a']),
        layerId: (json['l'] as String?) ?? baseLayer,
      );

  @override
  String toString() => 'InkStroke($id, $pageId, ${points.length} pts)';
}

// ── 锚的落盘形态 ──────────────────────────────────────────────────────────
//
// anchor.dart 里没有 toJson：锚定层只负责「解析」，不负责「存储」，而且那个文件
// 有别人在改。所以编码写在这里 —— 类型字段 'k' + 各锚自己的字段，键名尽量短。
// 解码一律容错：缺字段 / 未知类型 / 脏数据都当 null（= 老数据，裸页锚），
// 绝不因为一条笔迹的锚读不出来就让整页笔迹丢掉。

List<Object?> _locatorToJson(BookLocator loc) => <Object?>[
      loc.chapter,
      loc.block,
      loc.charOffset,
    ];

BookLocator _locatorFromJson(Object? raw) {
  final List<Object?> l = raw! as List<Object?>;
  return BookLocator(
    chapter: (l[0]! as num).toInt(),
    block: (l[1]! as num).toInt(),
    charOffset: (l[2] as num?)?.toInt() ?? 0,
  );
}

Map<String, Object?> anchorToJson(Anchor a) {
  if (a is PageAnchor) {
    return <String, Object?>{
      'k': 'page',
      'doc': a.docId,
      'p': a.page,
      'u': a.u,
      'v': a.v,
      'w': a.pageW,
      'h': a.pageH,
      'r': a.rotation,
    };
  }
  if (a is TextRangeAnchor) {
    return <String, Object?>{
      'k': 'textrange',
      'doc': a.docId,
      'runs': <Object?>[
        for (final TextRange run in a.runs)
          <Object?>[_locatorToJson(run.start), _locatorToJson(run.end)],
      ],
      // 指纹里的分隔符是 U+0000，JSON 字符串能原样带过去。
      'fp': a.fingerprint,
    };
  }
  if (a is MarginAnchor) {
    return <String, Object?>{
      'k': 'margin',
      'doc': a.docId,
      'loc': _locatorToJson(a.locator),
      't': a.anchorText,
      'side': a.side,
      'dx': a.dx,
      'dy': a.dy,
    };
  }
  if (a is PairAnchor) {
    return <String, Object?>{
      'k': 'pair',
      'a': anchorToJson(a.a),
      'b': anchorToJson(a.b),
    };
  }
  throw ArgumentError.value(a, 'a', '未知锚类型：序列化只覆盖四类锚');
}

Anchor? anchorFromJson(Object? raw) {
  if (raw is! Map) return null;
  final Map<String, Object?> m = raw.cast<String, Object?>();
  switch (m['k']) {
    case 'page':
      final Object? p = m['p'];
      final Object? w = m['w'];
      final Object? h = m['h'];
      if (p is! num || w is! num || h is! num) return null;
      return PageAnchor(
        docId: m['doc'] as String? ?? '',
        page: p.toInt(),
        u: (m['u'] as num?)?.toDouble() ?? 0,
        v: (m['v'] as num?)?.toDouble() ?? 0,
        pageW: w.toDouble(),
        pageH: h.toDouble(),
        rotation: (m['r'] as num?)?.toInt() ?? 0,
      );
    case 'textrange':
      final Object? runs = m['runs'];
      if (runs is! List<Object?>) return null;
      return TextRangeAnchor(
        docId: m['doc'] as String? ?? '',
        runs: <TextRange>[
          for (final Object? e in runs)
            if (e is List<Object?>)
              TextRange(
                start: _locatorFromJson(e[0]),
                end: _locatorFromJson(e.length > 1 ? e[1] : e[0]),
              ),
        ],
        fingerprint: m['fp'] as String? ?? '',
      );
    case 'margin':
      final Object? loc = m['loc'];
      if (loc is! List<Object?>) return null;
      return MarginAnchor(
        docId: m['doc'] as String? ?? '',
        locator: _locatorFromJson(loc),
        anchorText: m['t'] as String? ?? '',
        side: m['side'] as String? ?? 'left',
        dx: (m['dx'] as num?)?.toDouble() ?? 0,
        dy: (m['dy'] as num?)?.toDouble() ?? 0,
      );
    case 'pair':
      final Anchor? a = anchorFromJson(m['a']);
      final Anchor? b = anchorFromJson(m['b']);
      if (a == null || b == null) return null;
      return PairAnchor(a: a, b: b);
    default:
      return null;
  }
}

/// 一页的笔迹集合。原型阶段就是一层；多图层以后在 InkStroke 上加 layerId。
class InkPage {
  InkPage({required this.pageId, List<InkStroke>? strokes})
      : strokes = strokes ?? List<InkStroke>.empty(growable: true);

  final String pageId;
  final List<InkStroke> strokes;

  void add(InkStroke s) {
    assert(s.pageId == pageId, '笔画与页不一致：${s.pageId} vs $pageId');
    strokes.add(s);
  }

  /// 这一页用到了哪几层，按**每层第一次出现**的先后。
  ///
  /// 不排序、不按 id 排：层的上下关系就是「谁先被写出来」这个事实，
  /// 一旦按字典序排，用户在界面上看到的层序会跟他画出来的顺序对不上。
  List<String> get layers {
    final List<String> out = <String>[];
    for (final InkStroke s in strokes) {
      if (!out.contains(s.layerId)) out.add(s.layerId);
    }
    return out;
  }

  /// 按层分好、层内保持落笔顺序。**画家按它画**，所以后出现的层盖在上面。
  List<InkStroke> get orderedStrokes {
    final Map<String, List<InkStroke>> byLayer = <String, List<InkStroke>>{};
    for (final InkStroke s in strokes) {
      (byLayer[s.layerId] ??= <InkStroke>[]).add(s);
    }
    return <InkStroke>[for (final List<InkStroke> g in byLayer.values) ...g];
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'page': pageId,
        'strokes': <Object?>[for (final InkStroke s in strokes) s.toJson()],
      };

  static InkPage fromJson(Map<String, Object?> json) => InkPage(
        pageId: json['page']! as String,
        strokes: <InkStroke>[
          for (final Object? e in json['strokes']! as List<Object?>)
            InkStroke.fromJson(e! as Map<String, Object?>),
        ],
      );
}

/// 页框：所有笔迹坐标都在这个坐标系里，与屏幕缩放、PDF 裁剪无关。
/// 取自 engines/book_locator.dart 的 PageSize.ebook = 420 x 630。
class InkPageFrame {
  const InkPageFrame({this.width = 420, this.height = 630});
  final double width;
  final double height;

  static const InkPageFrame ebook = InkPageFrame();

  double get shortSide => math.min(width, height);
}