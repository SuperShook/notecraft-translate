import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'pressure_curve.dart';

/// 印章（dab）笔尖形状。
enum TipShape {
  /// 硬边圆头：圆珠笔 / 钢笔，边缘抗锯齿但内部实心。
  hardRound,

  /// 软边圆头：软头笔，中心实、外圈羽化。
  softRound,

  /// 颗粒头：铅笔。圆头里挖大量随机小孔，每盖一次图案不同。
  pencil,

  /// 散锋头：毛笔。若干条沿一个方向的细长条，模拟干笔飞白。
  bristle,

  /// 斜切头：书法 / 马克笔。椭圆笔尖，方向相关宽度。
  calligraphy,
}

/// 一支印章笔的完整参数。
///
/// 与 perfect_freehand 的 [BrushPreset] 是两套模型：
/// 前者是「一串点 -> 一个变宽多边形」，粗细只能沿长度变化；
/// 这里是「沿轨迹每隔一小段盖一个印章」，印章本身可以是任意形状 + 任意噪声，
/// 所以笔尖形状、纹理、飞白这些**跟长度无关**的特征才有地方放。
class DabSpec {
  const DabSpec({
    required this.id,
    required this.name,
    required this.widthPt,
    required this.curve,
    required this.tip,
    required this.spacing,
    required this.alpha,
    required this.jitterRot,
    required this.jitterPos,
    required this.taperFrac,
    this.note = '',
  });

  /// 与 [BrushId] 对齐的编号。
  final int id;
  final String name;

  /// 笔尖直径，单位是纸张点（渲染时再乘屏幕倍率）。
  final double widthPt;

  /// 压力 -> 尺寸倍率曲线。
  final PressureCurve curve;

  final TipShape tip;

  /// 相邻印章间距，单位是「笔尖直径的倍数」。0.05 极密、0.5 有颗粒感。
  final double spacing;

  /// 单个印章的不透明度上限（0~1）。
  final double alpha;

  /// 每个印章的随机旋转幅度（弧度）。
  final double jitterRot;

  /// 每个印章的随机位置偏移（笔尖直径的倍数）。
  final double jitterPos;

  /// 两端收尖占整笔长度的比例（0~1，0 表示不收）。
  final double taperFrac;

  final String note;
}

/// 五支笔的印章参数表。
class DabBrushes {
  const DabBrushes._();

  static final List<DabSpec> all = <DabSpec>[
    DabSpec(
      id: 0,
      name: '圆珠笔',
      widthPt: 2.2,
      curve: PressureCurves.gentle,
      tip: TipShape.hardRound,
      spacing: 0.08,
      alpha: 1.0,
      jitterRot: 0,
      jitterPos: 0,
      taperFrac: 0,
      note: '硬边实心，粗细几乎不随压力变，边缘干净',
    ),
    DabSpec(
      id: 1,
      name: '软头笔',
      widthPt: 3.6,
      curve: PressureCurves.legacy,
      tip: TipShape.softRound,
      spacing: 0.10,
      alpha: 1.0,
      jitterRot: 0,
      jitterPos: 0,
      taperFrac: 0.10,
      note: '羽化边缘 + 重压更粗，转折处有圆润的墨团',
    ),
    DabSpec(
      id: 2,
      name: '铅笔',
      widthPt: 2.4,
      curve: PressureCurves.gentle,
      tip: TipShape.pencil,
      spacing: 0.16,
      alpha: 0.55,
      jitterRot: 1.6,
      jitterPos: 0.22,
      taperFrac: 0.06,
      note: '颗粒笔尖 + 每个印章随机旋转，叠加出纸面砂感',
    ),
    DabSpec(
      id: 3,
      name: '钢笔',
      widthPt: 2.0,
      curve: PressureCurves.gentle,
      tip: TipShape.hardRound,
      spacing: 0.06,
      alpha: 1.0,
      jitterRot: 0,
      jitterPos: 0,
      taperFrac: 0.14,
      note: '硬边 + 长收尖，起落笔锋芒明显，中段等宽',
    ),
    DabSpec(
      id: 4,
      name: '毛笔',
      widthPt: 7.0,
      curve: PressureCurves.strong,
      tip: TipShape.bristle,
      spacing: 0.12,
      alpha: 0.85,
      jitterRot: 0.25,
      jitterPos: 0.10,
      taperFrac: 0.16,
      note: '散锋笔尖，重压散开、轻压收成一缕，可见飞白',
    ),
  ];

  static DabSpec byId(int id) => all[id.clamp(0, all.length - 1)];
}

/// 笔尖贴图缓存：同一形状生成 [variants] 个随机变体，按印章序号轮换。
class DabTips {
  DabTips._();

  static const int size = 192;

  /// dart:ui 的尺寸要 double，单独开个常量才能在 const 上下文里算半径。
  static const double tipSize = 192.0;
  static const int variants = 4;

  static final Map<TipShape, List<ui.Image>> _cache =
      <TipShape, List<ui.Image>>{};

  static Future<Map<TipShape, List<ui.Image>>> ensureAll() async {
    for (final TipShape s in TipShape.values) {
      _cache[s] ??= await _build(s);
    }
    return _cache;
  }

  static List<ui.Image>? of(TipShape s) => _cache[s];

  static Future<List<ui.Image>> _build(TipShape shape) async {
    final List<ui.Image> out = <ui.Image>[];
    for (int v = 0; v < variants; v++) {
      out.add(await _renderTip(shape, v));
    }
    return out;
  }

  static Future<ui.Image> _renderTip(TipShape shape, int variant) async {
    const double s = tipSize;
    const double r = s / 2;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas c = Canvas(rec);
    final math.Random rnd = math.Random(shape.index * 131 + variant * 7919);

    if (shape == TipShape.calligraphy) {
      // 斜切笔尖：把圆压扁再旋转，形成方向相关的宽度。
      c.translate(r, r);
      c.rotate(math.pi / 4);
      c.scale(0.30, 1.0);
      c.drawCircle(Offset.zero, r * 0.92, Paint()..color = const Color(0xFF000000));
    } else {
      final List<Color> stops = shape == TipShape.softRound
          ? const <Color>[Color(0xFF000000), Color(0xE0000000), Color(0x00000000)]
          : const <Color>[Color(0xFF000000), Color(0xFF000000), Color(0x00000000)];
      final List<double> taps = shape == TipShape.softRound
          ? const <double>[0.0, 0.55, 1.0]
          : const <double>[0.0, 0.93, 1.0];
      final Paint p = Paint()
        ..shader = ui.Gradient.radial(
          Offset(r, r),
          r,
          stops,
          taps,
        );
      c.drawCircle(Offset(r, r), r, p);
    }

    if (shape == TipShape.pencil) {
      // 在印章里挖随机小孔：颗粒在笔尖上，所以每盖一次纹理都不同。
      final Paint hole = Paint()..blendMode = BlendMode.dstOut;
      final int n = 260 + rnd.nextInt(120);
      for (int i = 0; i < n; i++) {
        final double a = rnd.nextDouble() * math.pi * 2;
        final double d = math.sqrt(rnd.nextDouble()) * r * 0.98;
        hole.color = Color.fromRGBO(0, 0, 0, 0.55 + rnd.nextDouble() * 0.45);
        c.drawCircle(
          Offset(r + math.cos(a) * d, r + math.sin(a) * d),
          r * (0.02 + rnd.nextDouble() * 0.05),
          hole,
        );
      }
    }

    if (shape == TipShape.bristle) {
      // 散锋：沿固定方向拉出一组细条，条与条之间留空 -> 飞白。
      final Paint cut = Paint()..blendMode = BlendMode.dstOut;
      for (int i = 0; i < 26; i++) {
        final double y = r + (rnd.nextDouble() - 0.5) * r * 1.7;
        final double w = r * (0.012 + rnd.nextDouble() * 0.03);
        cut.color = Color.fromRGBO(0, 0, 0, 0.35 + rnd.nextDouble() * 0.6);
        c.drawRect(
          Rect.fromLTWH(r * 0.15, y - w, r * 1.7, w * 2),
          cut,
        );
      }
    }

    final ui.Picture pic = rec.endRecording();
    return pic.toImage(size, size);
  }
}

/// 沿折线盖印章。
///
/// [scale] 是纸张点 -> 屏幕像素的倍率；[tips] 由 [DabTips.ensureAll] 提供。
void paintDabStroke({
  required Canvas canvas,
  required List<Offset> pts,
  required List<double> pressures,
  required DabSpec spec,
  required double scale,
  required Map<TipShape, List<ui.Image>> tips,
  Color color = const Color(0xFF202020),
}) {
  if (pts.length < 2) return;
  final List<ui.Image>? variants = tips[spec.tip];
  if (variants == null || variants.isEmpty) return;

  // 累计弧长，用于等距采样。
  final List<double> cum = List<double>.filled(pts.length, 0);
  for (int i = 1; i < pts.length; i++) {
    cum[i] = cum[i - 1] + (pts[i] - pts[i - 1]).distance;
  }
  final double total = cum.last;
  if (total <= 0.01) return;

  final double base = spec.widthPt * scale;
  final double step = math.max(0.6, base * spec.spacing);
  final int count = math.max(2, (total / step).ceil());
  final math.Random rnd = math.Random(spec.id * 977 + 13);

  canvas.saveLayer(
    Rect.fromLTWH(-64, -64, 4096, 4096),
    Paint(),
  );

  int seg = 1;
  for (int k = 0; k <= count; k++) {
    final double d = (k / count) * total;
    while (seg < pts.length - 1 && cum[seg] < d) {
      seg++;
    }
    final double segLen = cum[seg] - cum[seg - 1];
    final double t = segLen <= 0.0001 ? 0.0 : (d - cum[seg - 1]) / segLen;
    final Offset pos = Offset.lerp(pts[seg - 1], pts[seg], t)!;
    final double p = pressures[seg - 1] +
        (pressures[seg] - pressures[seg - 1]) * t;

    // 收尖：两端按比例缩短印章直径。
    final double u = k / count;
    double taper = 1.0;
    if (spec.taperFrac > 0) {
      if (u < spec.taperFrac) {
        taper = u / spec.taperFrac;
      } else if (u > 1 - spec.taperFrac) {
        taper = (1 - u) / spec.taperFrac;
      }
      taper = 0.15 + 0.85 * math.sqrt(taper.clamp(0.0, 1.0));
    }

    final double dia = base * spec.curve.at(p) * taper;
    if (dia < 0.35) continue;

    final double ang = math.atan2(
      pts[seg].dy - pts[seg - 1].dy,
      pts[seg].dx - pts[seg - 1].dx,
    );
    final ui.Image img = variants[k % variants.length];

    canvas.save();
    canvas.translate(
      pos.dx + (rnd.nextDouble() - 0.5) * base * spec.jitterPos,
      pos.dy + (rnd.nextDouble() - 0.5) * base * spec.jitterPos,
    );
    canvas.rotate(ang + (rnd.nextDouble() - 0.5) * spec.jitterRot);
    final double half = dia / 2;
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, DabTips.size.toDouble(), DabTips.size.toDouble()),
      Rect.fromLTWH(-half, -half, dia, dia),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = ColorFilter.mode(
          color.withValues(alpha: spec.alpha),
          BlendMode.srcIn,
        ),
    );
    canvas.restore();
  }

  canvas.restore();
}
