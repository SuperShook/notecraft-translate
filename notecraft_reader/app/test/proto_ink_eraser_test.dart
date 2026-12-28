import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_eraser.dart';

InkStroke horiz(
  String id, {
  double y = 100,
  double x0 = 0,
  double x1 = 200,
  int n = 100,
  double pressure = 0.5,
}) {
  return InkStroke(
    id: id,
    pageId: 'p',
    brush: Brushes.pen,
    points: <InkPoint>[
      for (int i = 0; i < n; i++)
        InkPoint(
          x: x0 + (x1 - x0) * i / (n - 1),
          y: y,
          pressure: pressure,
          t: i,
        ),
    ],
    createdAt: 0,
  );
}

void main() {
  group('扫过区域判据', () {
    test('单点：圆内命中，圆外不命中', () {
      final EraserSweep s = EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 8);
      expect(s.covers(const Offset(104, 104)), isTrue);
      expect(s.covers(const Offset(120, 100)), isFalse);
    });

    test('胶囊链：两个采样圆之间的缝隙也不会漏（这是橡皮最常见的 bug）', () {
      // 圆心相距 40px，半径只有 6px —— 两圆之间的中点离两个圆心都 20px，
      // 按「孤立圆」判定必然漏掉。按线段判定必须命中。
      final EraserSweep s = EraserSweep(
        centers: <Offset>[const Offset(0, 0), const Offset(40, 0)],
        radius: 6,
      );
      expect(s.covers(const Offset(20, 0)), isTrue, reason: '缝隙中点必须被擦到');
      expect(s.covers(const Offset(20, 7)), isFalse, reason: '半径外不该命中');
    });

    test('多段折线：每个拐点都覆盖', () {
      final EraserSweep s = EraserSweep(
        centers: <Offset>[
          const Offset(0, 0),
          const Offset(50, 0),
          const Offset(50, 50),
        ],
        radius: 5,
      );
      expect(s.covers(const Offset(25, 0)), isTrue);
      expect(s.covers(const Offset(50, 25)), isTrue);
      expect(s.covers(const Offset(25, 25)), isFalse, reason: 'L 形的内侧不在这条链上');
    });

    test('包围盒是粗筛用的，必须包含半径外扩', () {
      final EraserSweep s = EraserSweep(
        centers: <Offset>[const Offset(10, 10), const Offset(110, 60)],
        radius: 9,
      );
      expect(s.bounds.left, 10 - 9);
      expect(s.bounds.right, 110 + 9);
      expect(s.bounds.top, 10 - 9);
      expect(s.bounds.bottom, 60 + 9);
    });

    test('空 sweep 什么都不命中', () {
      final EraserSweep s = EraserSweep(centers: const <Offset>[], radius: 5);
      expect(s.isEmpty, isTrue);
      expect(s.covers(const Offset(0, 0)), isFalse);
    });

    test('半径必须为正', () {
      expect(
        () => EraserSweep(centers: <Offset>[Offset.zero], radius: 0),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('档 1 整笔删', () {
    test('笔迹中线进圈就整条删，没进圈一条不动', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100));
      page.add(horiz('b', y: 200));

      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 6),
        EraserMode.wholeStroke,
        nextId: () => 'n',
      );
      expect(r.removed.map((InkStroke s) => s.id), <String>['a']);
      expect(r.added, isEmpty, reason: '整笔删不产生新段');
    });

    test('整笔删不裁剪，哪怕只碰到一点', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100));
      final EraseResult r = Eraser.erasePage(
        page,
        // 只擦到笔迹最右端
        EraserSweep(centers: <Offset>[const Offset(199, 100)], radius: 5),
        EraserMode.wholeStroke,
        nextId: () => 'n',
      );
      expect(r.removed.length, 1);
      expect(r.added, isEmpty, reason: '整笔删不会留下残段');
    });
  });

  group('档 2 圆形裁剪', () {
    test('擦中间：一笔变两段，两段各自保留原笔刷', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 200, n: 201));

      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.removed.length, 1);
      expect(r.added.length, 2, reason: '中间擦掉应该断成两段');

      final InkStroke left = r.added[0];
      final InkStroke right = r.added[1];
      expect(left.points.last.x, lessThan(95), reason: '断口要停在圆边附近');
      expect(right.points.first.x, greaterThan(105));
      expect(left.brush.id, Brushes.pen.id);
      expect(left.points.first.pressure, 0.5);
    });

    test('断口要插值，不能直接删点（否则会留下一大截直的）', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 200, n: 21)); // 每 10px 一个点

      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 6),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.added.length, 2);
      // 采样点在 90 和 110，边界应在 94 和 106 附近，而不是直接停在 90 / 110。
      expect(r.added[0].points.last.x, greaterThan(90), reason: '必须插值到边界');
      expect(r.added[1].points.first.x, lessThan(110), reason: '必须插值到边界');
      expect(r.added[0].points.last.x, closeTo(94, 1.5));
      expect(r.added[1].points.first.x, closeTo(106, 1.5));
    });

    test('断口压力也要插值（不插的话写粗笔会跳）', () {
      final InkStroke s = InkStroke(
        id: 'a',
        pageId: 'p',
        brush: Brushes.pen,
        points: <InkPoint>[
          const InkPoint(x: 0, y: 100, pressure: 0.2, t: 0),
          const InkPoint(x: 100, y: 100, pressure: 0.8, t: 1),
        ],
        createdAt: 0,
      );
      final List<List<InkPoint>> segs = Eraser.crop(
        s,
        EraserSweep(centers: <Offset>[const Offset(50, 100)], radius: 5),
      );
      expect(segs.length, 2);
      final double endP = segs[0].last.pressure;
      expect(endP, greaterThan(0.2));
      expect(endP, lessThan(0.8));
      expect(endP, closeTo(0.46, 0.06));
    });

    test('两端分两次擦：只剩中间一段', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 200, n: 201));

      // 一次 sweep 是「一次连续拖动」，圆心 (0,100)→(200,100) 的胶囊会覆盖整条笔迹。
      // 要表达「点了左端、再点右端」必须分两次调用 —— 这也正是撤销栈的粒度。
      final EraseResult r1 = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(0, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 's1',
      );
      Eraser.apply(page, r1);
      final EraseResult r2 = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(200, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 's2',
      );
      expect(r2.added.length, 1);
      expect(r2.added.first.points.first.x, greaterThan(5));
      expect(r2.added.first.points.last.x, lessThan(195));
    });

    test('整条被擦：没有残段（长度不足 2 点的段丢掉）', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 40, n: 41));
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(
          centers: <Offset>[
            const Offset(0, 100),
            const Offset(20, 100),
            const Offset(40, 100),
          ],
          radius: 12,
        ),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.removed.length, 1);
      expect(r.added, isEmpty);
    });

    test('单点笔迹：在圈里就没了，不在就留着', () {
      final InkStroke dot = InkStroke(
        id: 'd',
        pageId: 'p',
        brush: Brushes.pen,
        points: <InkPoint>[const InkPoint(x: 100, y: 100, pressure: 0.5, t: 0)],
        createdAt: 0,
      );
      expect(
        Eraser.crop(dot, EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 5)),
        isEmpty,
      );
      expect(
        Eraser.crop(dot, EraserSweep(centers: <Offset>[const Offset(300, 300)], radius: 5)).first.length,
        1,
      );
    });

    test('完全没碰到：返回原样一段，不算改动', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 50));
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(300, 300)], radius: 5),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.isEmpty, isTrue);
    });

    test('擦两次得到 3 段（第二次擦的是上次留下的残段）', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 300, n: 301));

      final EraseResult r1 = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 8),
        EraserMode.cropCurrentLayer,
        nextId: () => 'x1',
      );
      expect(r1.added.length, 2);
      Eraser.apply(page, r1);

      final EraseResult r2 = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(200, 100)], radius: 8),
        EraserMode.cropCurrentLayer,
        nextId: () => 'x2',
      );
      Eraser.apply(page, r2);
      expect(page.strokes.length, 3);
    });

    test('结果不改动传入的 page（算与应用分离）', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100));
      Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(page.strokes.length, 1, reason: 'erasePage 只算不改，apply 才改');
      expect(page.strokes.first.points.length, 100);
    });
  });

  group('apply / revert 往返', () {
    test('apply 后再 revert，笔迹集合回到原样', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, n: 201));
      page.add(horiz('b', y: 200, n: 201));
      final List<String> before = page.strokes.map((InkStroke s) => s.id).toList();

      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      Eraser.apply(page, r);
      expect(page.strokes.length, 3, reason: 'a 断成两段 + b');

      Eraser.revert(page, r);
      expect(page.strokes.map((InkStroke s) => s.id).toList(), before);
      expect(page.strokes.first.points.length, 201, reason: '撤销要放回原笔，不是拼回残段');
    });

    test('apply 整笔删后再 revert，笔回到原位', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100));
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 6),
        EraserMode.wholeStroke,
        nextId: () => 'n',
      );
      Eraser.apply(page, r);
      expect(page.strokes, isEmpty);
      Eraser.revert(page, r);
      expect(page.strokes.length, 1);
      expect(page.strokes.first.id, 'a');
    });
  });

  group('档位与穿透', () {
    test('四档的深度与范围对应正确', () {
      expect(EraserMode.wholeStroke.depth, EraserDepth.whole);
      expect(EraserMode.wholeStroke.reach, EraserReach.currentLayer);
      expect(EraserMode.cropCurrentLayer.depth, EraserDepth.crop);
      expect(EraserMode.cropAllLayers.reach, EraserReach.allLayers);
      expect(EraserMode.cropAllKinds.reach, EraserReach.allKinds);
    });

    test('只有档 4 碰摘录', () {
      expect(EraserMode.wholeStroke.touchesExcerpts, isFalse);
      expect(EraserMode.cropCurrentLayer.touchesExcerpts, isFalse);
      expect(EraserMode.cropAllLayers.touchesExcerpts, isFalse);
      expect(EraserMode.cropAllKinds.touchesExcerpts, isTrue);
    });

    test('档 2 和档 3 目前几何行为相同（差别只在遍历范围，等图层）', () {
      InkPage mk() {
        final InkPage p = InkPage(pageId: 'p');
        p.add(horiz('a', y: 100, n: 201));
        return p;
      }

      final EraseResult r2 = Eraser.erasePage(
        mk(),
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 's',
      );
      final EraseResult r3 = Eraser.erasePage(
        mk(),
        EraserSweep(centers: <Offset>[const Offset(100, 100)], radius: 10),
        EraserMode.cropAllLayers,
        nextId: () => 's',
      );
      expect(r2.added.length, r3.added.length);
    });
  });

  group('摘录的擦除判定', () {
    test('扫过区域碰到矩形才算命中', () {
      final EraserSweep hit = EraserSweep(centers: <Offset>[const Offset(50, 50)], radius: 6);
      final EraserSweep miss = EraserSweep(centers: <Offset>[const Offset(300, 300)], radius: 6);
      const Rect rect = Rect.fromLTWH(40, 40, 30, 12);
      expect(sweepHitsRect(hit, rect), isTrue);
      expect(sweepHitsRect(miss, rect), isFalse);
    });

    test('圆心不在矩形里但穿过矩形边，也算命中', () {
      const Rect rect = Rect.fromLTWH(0, 40, 100, 12);
      // 橡皮从矩形上方扫过，圆心都在矩形外，但轨迹穿过矩形。
      final EraserSweep s = EraserSweep(
        centers: <Offset>[const Offset(50, 20), const Offset(50, 80)],
        radius: 5,
      );
      expect(rect.contains(s.centers.first), isFalse);
      expect(sweepHitsRect(s, rect), isTrue, reason: '垂直穿过也要命中');
    });

    test('擦到摘录是整条删，不拆文字区间', () {
      // 这条是语义约束：摘录的「一段话」拆成两半后各自语义残缺。
      const Rect half = Rect.fromLTWH(0, 0, 20, 10);
      final EraserSweep s = EraserSweep(centers: <Offset>[const Offset(5, 5)], radius: 3);
      expect(sweepHitsRect(s, half), isTrue);
      // 判据只有布尔值，没有「拆成两个 Rect」的接口 —— 接口层面就杜绝了。
    });
  });

  group('性能护栏：粗筛必须生效', () {
    test('一千笔里只有一支在扫过区域内时，其余靠包围盒排除', () {
      final InkPage page = InkPage(pageId: 'p');
      for (int i = 0; i < 1000; i++) {
        page.add(horiz('s$i', y: 100.0 + i * 0.5, x0: 0, x1: 60, n: 61));
      }
      final Stopwatch sw = Stopwatch()..start();
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(30, 100)], radius: 3),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      sw.stop();
      expect(r.isEmpty, isFalse);
      // 一根都没有真被裁剪（全靠包围盒排除），耗时应远小于逐点算。
      expect(sw.elapsedMilliseconds, lessThan(120),
          reason: '1000 笔若不走包围盒粗筛会明显变慢');
    });
  });

  group('裁剪后重画不产生视觉突变', () {
    test('裁剪产生的段，轮廓点数与原始段量级一致', () {
      final InkPage page = InkPage(pageId: 'p');
      page.add(horiz('a', y: 100, x0: 0, x1: 300, n: 301));
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(150, 100)], radius: 8),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.added.length, 2);
      for (final InkStroke s in r.added) {
        expect(s.brush.outline(s.vectors).length, greaterThan(4));
      }
    });

    test('裁剪不改变笔刷参数（旧笔迹换不了笔刷的快照仍然有效）', () {
      final InkPage page = InkPage(pageId: 'p');
      final InkStroke fat = InkStroke(
        id: 'fat',
        pageId: 'p',
        brush: Brushes.pen.copyWith(nominalWidth: 9),
        points: <InkPoint>[
          for (int i = 0; i < 101; i++)
            InkPoint(x: i * 3.0, y: 60, pressure: 0.6, t: i),
        ],
        createdAt: 0,
      );
      page.add(fat);
      final EraseResult r = Eraser.erasePage(
        page,
        EraserSweep(centers: <Offset>[const Offset(150, 60)], radius: 10),
        EraserMode.cropCurrentLayer,
        nextId: () => 'seg',
      );
      expect(r.added, isNotEmpty);
      for (final InkStroke s in r.added) {
        expect(s.brush.nominalWidth, 9, reason: '裁剪不能把笔刷换回默认');
      }
    });
  });

  group('胶囊链 vs 孤立圆（回归）', () {
    test('快速拖动生成的大间距采样，按胶囊链能擦干净', () {
      // 采样间距 30px，橡皮半径 6px —— 孤立圆方案会漏掉大半。
      final List<Offset> fast = <Offset>[
        for (int i = 0; i < 10; i++) Offset(i * 30.0, 100),
      ];
      final EraserSweep s = EraserSweep(centers: fast, radius: 6);
      for (double x = 0; x <= 270; x += 3) {
        expect(s.covers(Offset(x, 100)), isTrue, reason: 'x=$x 处的笔迹必须被擦到');
      }
    });

    test('笔迹与慢速拖动相比，被擦掉的长度一致（不取决于是怎么拖的）', () {
      int erasedLen(List<Offset> centers) {
        final EraserSweep s = EraserSweep(centers: centers, radius: 6);
        int n = 0;
        for (int x = 0; x <= 270; x++) {
          if (s.covers(Offset(x.toDouble(), 100))) n++;
        }
        return n;
      }

      final int fast = erasedLen(<Offset>[
        for (int i = 0; i < 10; i++) Offset(i * 30.0, 100),
      ]);
      final int slow = erasedLen(<Offset>[
        for (int i = 0; i <= 270; i++) Offset(i.toDouble(), 100),
      ]);
      expect((fast - slow).abs(), lessThanOrEqualTo(2),
          reason: '擦除量不能取决于拖动速度');
    });
  });

  test('随机一致性：裁剪产物的所有点都不在扫过区域内', () {
    final math.Random rnd = math.Random(7);
    for (int trial = 0; trial < 20; trial++) {
      final InkStroke s = InkStroke(
        id: 'r',
        pageId: 'p',
        brush: Brushes.pen,
        points: <InkPoint>[
          for (int i = 0; i < 200; i++)
            InkPoint(
              x: 20 + i * 1.5,
              y: 100 + math.sin(i / 9) * 20,
              pressure: 0.2 + rnd.nextDouble() * 0.7,
              t: i,
            ),
        ],
        createdAt: 0,
      );
      final EraserSweep sweep = EraserSweep(
        centers: <Offset>[
          Offset(100 + trial * 5.0, 100), 
          Offset(160 + trial * 5.0, 110),
        ],
        radius: 7,
      );
      for (final List<InkPoint> seg in Eraser.crop(s, sweep)) {
        for (final InkPoint p in seg) {
          expect(sweep.covers(p.offset), isFalse, reason: '裁剪后不该残留圈内的点');
        }
      }
    }
  });
}