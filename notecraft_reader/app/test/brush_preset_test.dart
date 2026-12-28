import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart' show StrokeOptions;
import 'package:notecraft/reader/ink/brush_preset.dart';
import 'package:notecraft/reader/ink/pressure_curve.dart';

void main() {
  group('PressureCurve', () {
    test('flat 恒等：压力对宽度无影响', () {
      expect(PressureCurves.flat.at(0), 1.0);
      expect(PressureCurves.flat.at(0.5), 1.0);
      expect(PressureCurves.flat.at(1), 1.0);
    });

    test('legacy 与现行硬编码 0.15+0.85p 逐点一致', () {
      for (final double p in <double>[0, 0.1, 0.25, 0.5, 0.75, 1]) {
        expect(
          PressureCurves.legacy.at(p),
          closeTo(0.15 + 0.85 * p, 1e-9),
          reason: 'p=$p',
        );
      }
    });

    test('NaN / 越界压力不炸', () {
      expect(PressureCurves.gentle.at(double.nan), PressureCurves.gentle.at(0));
      expect(PressureCurves.gentle.at(-3), PressureCurves.gentle.at(0));
      expect(PressureCurves.gentle.at(9), PressureCurves.gentle.at(1));
    });

    test('toJson / fromJson 往返', () {
      final PressureCurve c = PressureCurves.strong;
      final PressureCurve back = PressureCurve.fromJson(c.toJson());
      for (final double p in <double>[0, 0.3, 0.6, 1]) {
        expect(back.at(p), closeTo(c.at(p), 1e-9));
      }
    });

    test('磁盘坏数据（控制点不足 / 越界）被钳制而不是抛', () {
      final PressureCurve a = PressureCurve(<Offset>[]);
      expect(a.at(0.5), 1.0);
      final PressureCurve b = PressureCurve(<Offset>[
        const Offset(0.3, 0.4),
        const Offset(0.8, 0.9),
      ]);
      expect(b.points.first.dx, 0.0);
      expect(b.points.last.dx, 1.0);
    });
  });

  group('BrushPreset', () {
    test('五支笔编号唯一且稳定', () {
      expect(BrushPreset.all.length, 5);
      expect(BrushPreset.byId.length, 5);
      expect(BrushPreset.all.map((BrushPreset p) => p.id).toSet().length, 5);
    });

    test('id 0 = 旧存档 = 圆珠笔，零迁移', () {
      expect(BrushPreset.fromId(0).id, BrushId.ballpoint);
      expect(BrushPreset.legacy.id, BrushId.ballpoint);
      expect(BrushPreset.fromId(999).id, BrushId.ballpoint);
    });

    test('旧笔观感不变：圆珠笔 effectivePressure 恒 1', () {
      for (final double p in <double>[0, 0.2, 0.5, 0.9, 1]) {
        expect(BrushPreset.legacy.effectivePressure(p), 1.0);
      }
    });

    test('软头笔与现行曲线一致，轻按不断线', () {
      final BrushPreset soft = BrushPreset.fromId(BrushId.softTip);
      expect(soft.effectivePressure(0), closeTo(0.15, 1e-9));
      expect(soft.effectivePressure(1), closeTo(1.0, 1e-9));
      expect(
        soft.effectivePressure(0.2),
        greaterThan(soft.effectivePressure(0.05)),
      );
    });

    test('短笔保护：taper 不超过整笔弧长的 30%', () {
      final BrushPreset pen = BrushPreset.fromId(BrushId.fountain);
      expect(pen.taper, greaterThan(0));
      expect(pen.taperLenFor(10), closeTo(3.0, 1e-9));
      expect(pen.taperLenFor(1000), closeTo(pen.taper, 1e-9));
      expect(BrushPreset.legacy.taperLenFor(3), 0.0);
    });

    test('strokeOptions 六项写死值不被预设带偏', () {
      final StrokeOptions o = BrushPreset.fromId(BrushId.brush)
          .strokeOptions(taperLen: 8);
      expect(o.thinning, 1.0);
      expect(o.smoothing, 0.0);
      expect(o.streamline, 0.0);
      expect(o.simulatePressure, false);
      expect(o.isComplete, true);
      expect(o.start.taperEnabled, true);
      expect(o.start.customTaper, 8);
      expect(o.end.customTaper, 8);
    });

    test('taper=0 时退回圆帽、不启用 taper（现行链默认）', () {
      final StrokeOptions o = BrushPreset.legacy.strokeOptions(taperLen: 0);
      expect(o.start.taperEnabled, false);
      expect(o.end.taperEnabled, false);
      expect(o.start.cap, true);
    });

    test('cacheKey 区分不同笔', () {
      expect(
        BrushPreset.fromId(BrushId.pencil).cacheKey,
        isNot(BrushPreset.fromId(BrushId.fountain).cacheKey),
      );
    });
  });
}
