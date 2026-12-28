import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';
import 'package:notecraft/proto/ink_pad_store.dart';

void main() {
  group('晃动塌缩（原地抖动不涨点）', () {
    test('原地晃 600 事件塌缩到个位数', () {
      final PadStroke s = PadStroke(width: 7, brush: 4);
      final math.Random rnd = math.Random(7);
      for (int i = 0; i < 600; i++) {
        final double a = i * 0.3;
        s.add(Offset(100 + 2 * math.sin(a) + rnd.nextDouble() * 0.4,
            100 + 2 * math.cos(a) + rnd.nextDouble() * 0.4), 0.5, 0.0, 0.0);
      }
      expect(s.pts.length, lessThan(10));
    });
    test('急转弯 V 角一个点不丢', () {
      final PadStroke s = PadStroke(width: 7, brush: 4);
      for (int i = 0; i < 10; i++) {
        s.add(Offset(100 + i * 6.0, 100), 0.5, 0.0, 0.0);
      }
      for (int i = 0; i < 10; i++) {
        s.add(Offset(160 - i * 6.0, 100 + i * 6.0), 0.5, 0.0, 0.0);
      }
      expect(s.pts.length, greaterThanOrEqualTo(18));
    });
    test('慢写一路向前照常记录', () {
      final PadStroke s = PadStroke(width: 7, brush: 4);
      for (int i = 0; i < 100; i++) {
        s.add(Offset(100 + i * 1.5, 100), 0.5, 0.0, 0.0);
      }
      expect(s.pts.length, greaterThan(40));
    });
  });

  group('v2 量化存储', () {
    test('往返：坐标 0.01px、压力/倾斜/方位无损', () {
      final PadStrokeDto d = PadStrokeDto(
        pts: <Offset>[const Offset(100.67, 200.33), const Offset(105.12, 210.99)],
        pres: <double>[0.5, 0.25],
        tilts: <double>[0.785, 0.0],
        azims: <double>[1.5708, double.nan],
        erased: <PadEraseBlotDto>[],
        width: 7,
        brush: 4,
        snapshot: PadBrushSnapshot.defaults,
      );
      final PadStrokeDto? back = PadStrokeDto.fromJson(d.toJson());
      expect(back, isNotNull);
      expect(back!.pts[0].dx, closeTo(100.67, 0.011));
      expect(back.pres[0], closeTo(0.5, 0.0002));
      expect(back.tilts[0], closeTo(0.785, 0.0006));
      expect(back.azims![0], closeTo(1.5708, 0.0006));
      expect(back.azims![1].isNaN, isTrue);
    });
    test('全空 azims 整个键不写', () {
      final PadStrokeDto d = PadStrokeDto(
        pts: <Offset>[const Offset(1, 2)],
        pres: <double>[0.5],
        tilts: <double>[0.0],
        azims: <double>[double.nan],
        erased: <PadEraseBlotDto>[],
        width: 7,
        brush: 4,
        snapshot: PadBrushSnapshot.defaults,
      );
      expect(d.toJson().containsKey('azims'), isFalse);
      expect(PadStrokeDto.fromJson(d.toJson())!.azims, isNull);
    });
    test('v1 老存档（浮点对）仍可读', () {
      final Map<String, Object?> v1 = <String, Object?>{
        'pts': <Object?>[<Object?>[100.5, 200.25]],
        'pres': <Object?>[0.5],
        'tilts': <Object?>[0.785],
        'erased': <Object?>[],
        'width': 7,
        'brush': 1,
      };
      final PadStrokeDto? back = PadStrokeDto.fromJson(v1);
      expect(back, isNotNull);
      expect(back!.pts[0].dx, closeTo(100.5, 1e-9));
      expect(back.pres[0], closeTo(0.5, 1e-9));
      expect(back.tilts[0], closeTo(0.785, 1e-9));
    });
  });
}
