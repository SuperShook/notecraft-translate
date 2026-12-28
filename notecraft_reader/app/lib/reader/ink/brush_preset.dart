import 'package:perfect_freehand/perfect_freehand.dart';

import 'pressure_curve.dart';

/// 一支笔 = 一组渲染参数（落笔那一刻的快照，跟着笔画一起存）。
///
/// 设计来源：原型链 `proto/ink/ink_contract.dart:178-292` 的 `Brush`，
/// 但**刻意不照搬**：正式链的存档是二进制 `page_file.dart v2`，
/// 每笔只有 stroke header 第 3 字节（原本保留、恒为 0）可用，
/// 所以这里只落一个 `int id`，其余参数全部由预设表在渲染时查得。
///
/// 这意味着：
///   · 旧存档 byte3 = 0 → `fromId(0)` = 圆珠笔（legacy），零迁移；
///   · 改预设数值会让旧笔迹变样 —— 这是**已知取舍**，
///     想完全冻结历史观感就把调好的数值定死不再改，或把快照写进 v3。
abstract class BrushId {
  static const int ballpoint = 0;
  static const int softTip = 1;
  static const int pencil = 2;
  static const int fountain = 3;
  static const int brush = 4;
}

class BrushPreset {
  const BrushPreset({
    required this.id,
    required this.name,
    required this.nominalWidth,
    required this.curve,
    required this.taper,
    this.alphaAt,
    this.texture,
    this.note = '',
  });

  /// 落盘用的稳定编号。**不要重排已有编号**：旧存档按这个数字查表。
  final int id;
  final String name;

  /// 压力 0.5 处的线宽（纸张点）。对应 `Stroke.width`。
  final double nominalWidth;

  /// 压力 -> 宽度倍率曲线。
  final PressureCurve curve;

  /// 两端渐细的长度（px，纸张点）。**必须显式给**：
  /// perfect_freehand 不给 customTaper 时会取 max(size, 整笔总长)，短笔被收成橄榄形
  /// （见 get_stroke_outline_points.dart:32-37）。
  /// 0 = 关闭 taper，走圆帽（现行链的默认行为）。
  final double taper;

  /// 可选的透明度曲线；null = 全程不透明。阶段 4 才用，先留位置。
  final PressureCurve? alphaAt;

  /// 可选的纹理标识；null = 无纹理。阶段 4 才用，先留位置。
  final String? texture;

  /// 给用户看的说明（实验页里显示）。
  final String note;

  /// 喂给 perfect_freehand 之前，把设备压力调制成「有效压力」。
  ///
  /// 这是正式链真正能改曲线的地方：`pagedStrokeOptionsFor` 写死 thinning = 1.0，
  /// 库内 radius = size * easing(p)，easing = identity，所以 p 本身就是宽度比例。
  /// `pagedPressureWidthFactor` 那个函数是死代码（只有注释和单测引用），别改它。
  double effectivePressure(double rawPressure) {
    final double p = rawPressure.isNaN ? 1.0 : rawPressure.clamp(0.0, 1.0);
    return curve.at(p).clamp(0.0, 1.0);
  }

  /// 生成 perfect_freehand 参数表。
  ///
  /// 六项与 `pagedStrokeOptionsFor` 保持一致（写死，理由见那边注释 :572-606），
  /// 只有 size / easing 思路 / taper 三项随预设变。
  /// `taper` 由调用方按笔长 clamp 后传进来（短笔保护）。
  StrokeOptions strokeOptions({required double taperLen}) => StrokeOptions(
    size: nominalWidth,
    thinning: 1.0,
    smoothing: 0.0,
    streamline: 0.0,
    simulatePressure: false,
    isComplete: true,
    start: StrokeEndOptions.start(
      cap: taperLen <= 0,
      taperEnabled: taperLen > 0,
      customTaper: taperLen > 0 ? taperLen : null,
    ),
    end: StrokeEndOptions.end(
      cap: taperLen <= 0,
      taperEnabled: taperLen > 0,
      customTaper: taperLen > 0 ? taperLen : null,
    ),
  );

  /// 短笔保护：taper 长度不得超过整笔弧长的 30%，否则短笔会变成橄榄形。
  double taperLenFor(double totalLength) {
    if (taper <= 0) return 0;
    final double cap = totalLength * 0.3;
    return taper > cap ? cap : taper;
  }

  /// 缓存键：`_geomKeyOf` 必须拼进这个，否则切笔不重算几何。
  String get cacheKey =>
      'b$id|w${nominalWidth.toStringAsFixed(2)}|c${curve.cacheKey}|t${taper.toStringAsFixed(2)}';

  static BrushPreset fromId(int id) => byId[id] ?? legacy;

  /// 旧存档（byte3 = 0）走这支：与现有行为完全一致。
  static BrushPreset get legacy => all[BrushId.ballpoint];

  static final List<BrushPreset> all = <BrushPreset>[
    BrushPreset(
      id: BrushId.ballpoint,
      name: '圆珠笔',
      nominalWidth: 2.4,
      curve: PressureCurves.flat,
      taper: 0,
      note: '等宽、实色。旧存档默认走这一支，保证观感逐像素不变。',
    ),
    BrushPreset(
      id: BrushId.softTip,
      name: '软头笔',
      nominalWidth: 3.2,
      curve: PressureCurves.legacy,
      taper: 2,
      note: '现行 stylus 模式：0.15+0.85p，轻按不断线。',
    ),
    BrushPreset(
      id: BrushId.pencil,
      name: '铅笔',
      nominalWidth: 1.8,
      curve: PressureCurves.gentle,
      taper: 1,
      alphaAt: PressureCurves.gentle,
      texture: 'grain',
      note: '轻微粗细 + 轻微透明度 + 颗粒。纹理与 alpha 在阶段 4 才生效。',
    ),
    BrushPreset(
      id: BrushId.fountain,
      name: '钢笔',
      nominalWidth: 2.2,
      curve: PressureCurves.gentle,
      taper: 10,
      note: '近乎等宽，靠 8~12px 的强收锋出笔锋。阶段 2 只开 taper 即可验证。',
    ),
    BrushPreset(
      id: BrushId.brush,
      name: '毛笔',
      nominalWidth: 5.0,
      curve: PressureCurves.strong,
      taper: 10,
      alphaAt: PressureCurves.gentle,
      texture: 'dry',
      note: '强压感 + 收锋。真侧锋/飞白需要 tilt + 时间戳（阶段 5 扩 v3）。',
    ),
  ];

  static final Map<int, BrushPreset> byId = <int, BrushPreset>{
    for (final BrushPreset p in all) p.id: p,
  };
}
