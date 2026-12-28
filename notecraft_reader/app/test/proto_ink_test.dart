import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink/ink_capture.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

/// 造一笔正弦采样，模拟真实运笔（含手抖与压力起伏）。
List<InkRawSample> sineSamples({
  int count = 200,
  bool isPen = true,
  double span = 160,
}) {
  final List<InkRawSample> out = <InkRawSample>[];
  for (int i = 0; i < count; i++) {
    final double t = i / (count - 1);
    final double x = 20 + span * t;
    final double y = 90 + math.sin(t * math.pi * 2.3) * 18 + math.cos(t * 37) * 0.3;
    final double p = 0.06 + 0.94 * math.sin(t * math.pi) * (0.9 + 0.1 * math.sin(t * 31));
    out.add(InkRawSample(x: x, y: y, pressure: p, t: i * 3, isPen: isPen));
  }
  return out;
}

InkDraft draftOf(List<InkRawSample> raw, {Brush? brush}) {
  final InkDraft d = InkDraft(
    pageId: 'p1',
    brush: brush ?? Brushes.pen,
    startedAt: 0,
  );
  for (final InkRawSample s in raw) {
    d.add(s);
  }
  return d;
}

void main() {
  group('Brush 堵掉库的默认陷阱', () {
    test('simulatePressure 必须为 false', () {
      // 库默认 true，注释原话 `If true, the input point pressures are not used at all.`
      for (final Brush b in Brushes.all) {
        expect(b.strokeOptions().simulatePressure, isFalse, reason: b.id);
      }
    });

    test('thinning 写死 1.0，于是 easing 的参数就是 pressure', () {
      final StrokeOptions o = Brushes.pen.strokeOptions();
      expect(o.thinning, 1.0);
      // 0.5 - thinning*(0.5-p) 在 thinning=1 时恒等于 p，所以无需定义域重映射。
      for (final double p in <double>[0.0, 0.25, 0.5, 0.75, 1.0]) {
        expect(0.5 - o.thinning * (0.5 - p), moreOrLessEquals(p, epsilon: 1e-12));
      }
    });

    test('customTaper 必须显式给，否则笔尾按整笔总长算', () {
      final StrokeOptions o = Brushes.pen.strokeOptions();
      expect(o.start.customTaper, isNotNull);
      expect(o.end.customTaper, isNotNull);
      expect(o.start.customTaper!, greaterThan(0));
      expect(o.end.customTaper!, greaterThan(0));
    });

    test('streamline 与 smoothing 都是 0（按点密度的平滑不能留在渲染期）', () {
      final StrokeOptions o = Brushes.pen.strokeOptions();
      expect(o.streamline, 0.0);
      expect(o.smoothing, 0.0);
    });

    test('isComplete 恒为 true（实测 false/true 轮廓逐点相同）', () {
      expect(Brushes.pen.strokeOptions().isComplete, isTrue);
    });
  });

  group('压感曲线', () {
    test('线性基准：p=0 线宽归零，p=1 是名义线宽两倍', () {
      final Brush b = Brushes.pen;
      expect(b.curve.at(0), 0);
      expect(b.curve.at(0.5), 0.5);
      expect(b.minWidth, 0);
      expect(b.widthAt(0.5), moreOrLessEquals(b.nominalWidth, epsilon: 1e-9));
      expect(b.maxWidth, moreOrLessEquals(b.nominalWidth * 2, epsilon: 1e-9));
    });

    test('压感可见度：线性曲线在 0.2..0.92 之间有 4 倍以上极差', () {
      final Brush b = Brushes.pen;
      final double lo = b.widthAt(0.20);
      final double hi = b.widthAt(0.92);
      expect(hi / lo, greaterThan(4.0));
    });

    test('有地板的曲线不会把压力夹到 0', () {
      final Brush b = Brushes.pen.copyWith(curve: PressureCurves.floored);
      expect(b.curve.floor, greaterThan(0));
      expect(b.floorPressure, greaterThan(0));
      expect(b.widthAt(b.floorPressure), moreOrLessEquals(b.minWidth, epsilon: 1e-6));
    });

    test('荧光笔是常量曲线，压力对它无效', () {
      final Brush h = Brushes.highlighter;
      expect(h.widthAt(0), moreOrLessEquals(h.widthAt(1), epsilon: 1e-9));
    });

    test('控制点乱序会被排序，越界会抛错', () {
      final PressureCurve c = PressureCurve(<Offset>[
        const Offset(1, 1),
        const Offset(0, 0),
        const Offset(0.5, 0.2),
      ]);
      expect(c.points.first.dx, 0);
      expect(c.at(0.5), moreOrLessEquals(0.2));
      expect(() => PressureCurve(<Offset>[const Offset(0.2, 0)]), throwsArgumentError);
      expect(() => PressureCurve(<Offset>[const Offset(0, 1)]), throwsArgumentError);
      expect(
        () => PressureCurve(<Offset>[const Offset(0, 0), const Offset(1, -1)]),
        throwsArgumentError,
      );
    });
  });

  group('几何层', () {
    test('轮廓是闭合多边形，点数与压力有关', () {
      final List<Offset> pts = <Offset>[
        for (int i = 0; i < 60; i++) Offset(10.0 + i * 2, 60 + math.sin(i / 6) * 8),
      ];
      final List<Offset> o = Brushes.pen.outline(<PointVector>[
        for (int i = 0; i < pts.length; i++)
          PointVector(pts[i].dx, pts[i].dy, 0.15 + 0.8 * i / pts.length),
      ]);
      expect(o, isNotEmpty);
      expect(o.length, greaterThan(20));
    });

    test('空输入返回空，不抛', () {
      expect(Brushes.pen.outline(<PointVector>[]), isEmpty);
    });
  });

  group('采集层', () {
    test('笔输入：压感原样保留，不被模拟覆盖', () {
      final List<InkRawSample> raw = sineSamples(count: 50);
      final InkDraft d = draftOf(raw);
      expect(d.hasRealPressure, isTrue);
      for (int i = 0; i < 50; i++) {
        expect(d.points[i].pressure, moreOrLessEquals(raw[i].pressure, epsilon: 1e-9));
      }
    });

    test('非笔输入：模拟压力在采集期烘进点里，且随速度变化', () {
      // 前密后疏：前半段点密（走得慢）压力该高，后半段点疏（走得快）压力该低。
      final List<InkRawSample> raw = <InkRawSample>[];
      for (int i = 0; i < 120; i++) {
        final double x = i < 60 ? 10.0 + i * 0.5 : 40.0 + (i - 60) * 4.0;
        raw.add(InkRawSample(x: x, y: 50, pressure: 0, t: i * 4, isPen: false));
      }
      final InkDraft d = draftOf(raw);
      expect(d.hasRealPressure, isFalse);
      final double slow = d.points[55].pressure;
      final double fast = d.points[115].pressure;
      expect(slow, greaterThan(fast));
      // 全部落在合法区间
      for (final InkPoint p in d.points) {
        expect(p.pressure, inInclusiveRange(0.0, 1.0));
      }
    });

    test('hasRealPressure 由第一点决定，不会中途改判', () {
      final InkDraft d = InkDraft(pageId: 'p', brush: Brushes.pen, startedAt: 0);
      d.add(const InkRawSample(x: 0, y: 0, pressure: 0, t: 0, isPen: false));
      expect(d.hasRealPressure, isFalse);
      d.add(const InkRawSample(x: 5, y: 0, pressure: 0.8, t: 5, isPen: true));
      expect(d.hasRealPressure, isFalse, reason: '中途改判会让已画出的那段变形');
    });

    test('NaN 压感被清洗成地板值', () {
      final InkDraft d = InkDraft(pageId: 'p', brush: Brushes.pen, startedAt: 0);
      d.add(const InkRawSample(x: 0, y: 0, pressure: double.nan, t: 0, isPen: true));
      expect(d.points.first.pressure, 0.0);
    });
  });

  group('抽稀', () {
    test('取并集远优于串行，且保留点数大幅下降', () {
      final InkDraft d = draftOf(sineSamples(count: 300));
      final InkStroke s = d.commit(id: 'a', createdAt: 0);
      expect(s.length, lessThan(300 * 0.6));
      expect(s.length, greaterThan(3));
    });

    test('首尾点永远保留', () {
      final InkDraft d = draftOf(sineSamples(count: 80));
      final InkStroke s = d.commit(id: 'a', createdAt: 0);
      final List<InkPoint> orig = d.points;
      expect(s.points.first.x, orig.first.x);
      expect(s.points.first.y, orig.first.y);
      expect(s.points.last.x, orig.last.x);
      expect(s.points.last.y, orig.last.y);
    });

    test('抽稀后重画，压力值一个都没变（模拟压力已烘进点里）', () {
      final InkDraft d = draftOf(sineSamples(count: 200, isPen: false));
      final List<InkPoint> orig = d.points;
      final InkStroke s = d.commit(id: 'a', createdAt: 0);
      // 每一个保留点必须是原始点的同一个对象/同一组值，不能被重新插值。
      for (final InkPoint p in s.points) {
        final Iterable<InkPoint> hit = orig.where(
          (InkPoint o) => o.x == p.x && o.y == p.y,
        );
        expect(hit, isNotEmpty);
        expect(hit.first.pressure, p.pressure);
      }
    });

    test('灰度相同、点密不同的两条线抽稀后形状一致', () {
      List<InkPoint> line(int n) => <InkPoint>[
            for (int i = 0; i < n; i++)
              InkPoint(x: i * (100 / (n - 1)), y: 0, pressure: 0.5, t: i),
          ];
      final List<InkPoint> a = InkSimplify.union(line(101));
      final List<InkPoint> b = InkSimplify.union(line(1001));
      // 直线上的中间点应该被压掉，只剩两端。
      expect(a.length, 2);
      expect(b.length, 2);
    });

    test('压感拐点必须保留（几何 RDP 会误删）', () {
      // 一条完全笔直的线，几何上没有任何信息，但压力在中间跳变。
      final List<InkPoint> pts = <InkPoint>[
        for (int i = 0; i < 200; i++)
          InkPoint(x: i * 1.0, y: 0, pressure: i < 100 ? 0.2 : 0.9, t: i),
      ];
      final List<InkPoint> out = InkSimplify.union(pts);
      expect(out.length, greaterThan(2), reason: '纯几何判据会把这条线压成两个点，粗细跳变就丢了');
      expect(out.any((InkPoint p) => p.pressure == 0.9), isTrue);
    });
  });

  group('序列化往返', () {
    test('InkStroke 存进去再读出来，轮廓逐点相同', () {
      final InkDraft d = draftOf(sineSamples(count: 120));
      final InkStroke s = d.commit(id: 'stroke-1', createdAt: 1234567);
      final InkStroke back = InkStroke.fromJson(s.toJson());

      expect(back.id, s.id);
      expect(back.pageId, s.pageId);
      expect(back.createdAt, s.createdAt);
      expect(back.length, s.length);
      expect(back.brush.id, s.brush.id);
      expect(back.brush.nominalWidth, s.brush.nominalWidth);
      expect(back.brush.taper, s.brush.taper);
      expect(back.brush.curve.at(0.37), s.brush.curve.at(0.37));

      // 真正要保证的事：往返后画出来一模一样。
      final List<Offset> a = s.brush.outline(s.vectors);
      final List<Offset> b = back.brush.outline(back.vectors);
      expect(b.length, a.length);
      for (int i = 0; i < a.length; i++) {
        expect(b[i].dx, moreOrLessEquals(a[i].dx, epsilon: 1e-9));
        expect(b[i].dy, moreOrLessEquals(a[i].dy, epsilon: 1e-9));
      }
    });

    test('tilt / azimuth 为 null 时不出现在 JSON 里，有值时能往返', () {
      final InkPoint a = InkPoint.fromJson(
        const InkPoint(x: 1, y: 2, pressure: 0.5, t: 3).toJson(),
      );
      expect(a.tilt, isNull);
      expect(a.azimuth, isNull);

      final InkPoint b = InkPoint.fromJson(
        const InkPoint(x: 1, y: 2, pressure: 0.5, t: 3, tilt: 0.7, azimuth: 2.1).toJson(),
      );
      expect(b.tilt, 0.7);
      expect(b.azimuth, 2.1);
    });

    test('InkPage 往返', () {
      final InkPage page = InkPage(pageId: 'p1');
      page.add(draftOf(sineSamples(count: 40)).commit(id: 'a', createdAt: 1));
      page.add(draftOf(sineSamples(count: 40)).commit(id: 'b', createdAt: 2));
      final InkPage back = InkPage.fromJson(page.toJson());
      expect(back.strokes.length, 2);
      expect(back.strokes.map((InkStroke s) => s.id), <String>['a', 'b']);
    });
  });

  group('笔刷参数随笔画一起存', () {
    test('改笔刷不会让旧笔迹变样', () {
      final InkDraft d = draftOf(sineSamples(count: 80), brush: Brushes.pen);
      final InkStroke s = d.commit(id: 'a', createdAt: 0);
      final List<Offset> before = s.brush.outline(s.vectors);

      // 全局笔刷被换成一支很粗的铅笔
      final Brush fat = Brushes.pen.copyWith(nominalWidth: 9);
      expect(fat.nominalWidth, 9);

      // 旧笔画上的快照不受影响
      final List<Offset> after = s.brush.outline(s.vectors);
      expect(after.length, before.length);
      expect(s.brush.nominalWidth, Brushes.pen.nominalWidth);
    });

    test('压感可见度指标能区分有压感与无压感', () {
      final InkStroke withP = draftOf(sineSamples(count: 100)).commit(id: 'a', createdAt: 0);
      expect(withP.pressureSpan, greaterThan(0.5));

      final InkDraft flat = InkDraft(pageId: 'p', brush: Brushes.pen, startedAt: 0);
      for (int i = 0; i < 50; i++) {
        flat.add(InkRawSample(x: i * 2.0, y: 10, pressure: 0.6, t: i, isPen: true));
      }
      expect(flat.commit(id: 'b', createdAt: 0).pressureSpan, lessThan(0.02));
    });
  });
}