import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_collision.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';

RetainRect _r(double l, double t, double r, double b) => RetainRect(l, t, r, b);

RetainNodeGeometry _geo(
  List<double> b, {
  List<RetainRect> text = const <RetainRect>[],
  List<RetainRect> band = const <RetainRect>[],
  List<RetainRect> visual = const <RetainRect>[],
}) {
  final box = RetainRect(b[0], b[1], b[2], b[3]);
  final ch = box.bottom - box.top;
  return RetainNodeGeometry(
    box: box,
    clientHeight: ch,
    contentHeight: ch,
    scrollHeight: ch,
    lines: const [],
    text: text,
    band: band,
    visual: visual,
    bandBottomInset: 0,
    insets: const RetainInsets(0, 0),
  );
}

RetainCollisionNode _n(
  String id,
  RetainNodeGeometry g, {
  bool unsettled = false,
  String styleKind = '',
  double? pageHeight,
  double? fitBandRatio,
}) => RetainCollisionNode(
  id: id,
  geometry: g,
  retainUnsettled: unsettled,
  styleKind: styleKind,
  pageHeight: pageHeight,
  fitBandRatio: fitBandRatio,
);

void main() {
  test('1) page overflow 零容差：超右边界 0.01 → hit；在边界内不 hit', () {
    final over = <RetainCollisionNode>[
      _n(
        'a',
        _geo(
          <double>[0, 0, 200, 100],
          text: <RetainRect>[_r(0, 0, 200.01, 10)],
        ),
      ),
    ];
    final hit = retainTextCollisionDetails(
      over,
      pageWidth: 200,
      pageHeight: 100,
    );
    expect(hit, isNotNull);
    expect(hit!.kind, 'page');
    expect(hit.blockerName, 'page-boundary');

    final inside = <RetainCollisionNode>[
      _n(
        'a',
        _geo(<double>[0, 0, 200, 100], text: <RetainRect>[_r(0, 0, 200, 10)]),
      ),
    ];
    expect(
      retainTextCollisionDetails(inside, pageWidth: 200, pageHeight: 100),
      isNull,
    );
  });

  test('2) ink-only barrier：box 相交但 ink 不相交 → 不 hit；ink 相交 → hit', () {
    final sep = <RetainCollisionNode>[
      _n(
        'A',
        _geo(<double>[0, 0, 100, 100], text: <RetainRect>[_r(0, 5, 40, 15)]),
      ),
      _n(
        'B',
        _geo(<double>[50, 0, 150, 100], text: <RetainRect>[_r(50, 5, 80, 15)]),
      ),
    ];
    expect(
      retainTextCollisionDetails(sep, pageWidth: 400, pageHeight: 400),
      isNull,
    );

    final hitNodes = <RetainCollisionNode>[
      _n(
        'A',
        _geo(<double>[0, 0, 100, 100], text: <RetainRect>[_r(0, 5, 40, 15)]),
      ),
      _n(
        'B2',
        _geo(<double>[50, 0, 150, 100], text: <RetainRect>[_r(30, 5, 80, 15)]),
      ),
    ];
    final hit = retainTextCollisionDetails(
      hitNodes,
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(hit, isNotNull);
    expect(hit!.kind, 'ink');
    expect(hit.blockerId, 'B2');
  });

  test('3) unsettled：屏障只算 owned ink；settled 时用 allInk（含 box 外 spill）', () {
    final a = _n(
      'A',
      _geo(<double>[205, 0, 215, 20], text: <RetainRect>[_r(205, 22, 215, 28)]),
    );
    final uUnsettled = _n(
      'U',
      _geo(
        <double>[100, 0, 200, 100],
        text: <RetainRect>[_r(100, 5, 150, 15), _r(100, 20, 215, 30)],
      ),
      unsettled: true,
    );
    expect(
      retainTextCollisionDetails(
        <RetainCollisionNode>[a],
        pageWidth: 400,
        pageHeight: 400,
        barrierPool: <RetainCollisionNode>[a, uUnsettled],
      ),
      isNull,
    );
    final uSettled = _n(
      'U',
      _geo(
        <double>[100, 0, 200, 100],
        text: <RetainRect>[_r(100, 5, 150, 15), _r(100, 20, 215, 30)],
      ),
    );
    final hit = retainTextCollisionDetails(
      <RetainCollisionNode>[a],
      pageWidth: 400,
      pageHeight: 400,
      barrierPool: <RetainCollisionNode>[a, uSettled],
    );
    expect(hit, isNotNull);
    expect(hit!.blockerId, 'U');

    final a2 = _n(
      'A2',
      _geo(<double>[130, 0, 160, 20], text: <RetainRect>[_r(130, 6, 150, 12)]),
    );
    final hit2 = retainTextCollisionDetails(
      <RetainCollisionNode>[a2],
      pageWidth: 400,
      pageHeight: 400,
      barrierPool: <RetainCollisionNode>[a2, uUnsettled],
    );
    expect(hit2, isNotNull);
    expect(hit2!.blockerId, 'U');
  });

  test(
    '4) band 越界：depth=1.01 & width=1.01 → hit；depth=1.0 或 width=1.0 → 不 hit',
    () {
      RetainCollisionHit? run(double bandBottom, List<double> bBox) {
        final a = _n(
          'A',
          _geo(
            <double>[0, 0, 200, 100],
            band: <RetainRect>[_r(10, 90, 100, bandBottom)],
          ),
        );
        final b = _n(
          'B',
          _geo(bBox, text: <RetainRect>[_r(105, 120, 115, 130)]),
        );
        return retainTextCollisionDetails(
          <RetainCollisionNode>[a, b],
          pageWidth: 400,
          pageHeight: 400,
        );
      }

      final hit = run(101.01, <double>[50, 100, 150, 150]);
      expect(hit, isNotNull);
      expect(hit!.kind, 'band');
      expect(hit.blockerId, 'B');

      expect(run(101.0, <double>[50, 100, 150, 150]), isNull); // depth=1.0
      expect(run(101.01, <double>[99, 100, 150, 150]), isNull); // width=1.0
    },
  );

  test(
    '5) measureGroup：overflowTolerance 1.5 / overflowAmount>0.5；allReachedBand',
    () {
      RetainMeasureGroupResult mg(double lastBottom) =>
          retainMeasureGroup(<RetainCollisionNode>[
            _n(
              'g',
              _geo(
                <double>[0, 0, 200, 20],
                band: <RetainRect>[_r(0, 0, 10, lastBottom)],
              ),
            ),
          ]);
      expect(mg(21.4).overflow, isFalse);
      // 公式：overflowAmount = lastBottom - 20 - 1.5；21.6 → 0.1（未过 0.5，不 overflow）
      expect(mg(21.6).overflow, isFalse);
      expect(mg(22.1).overflow, isTrue); // 0.6 > 0.5

      final reached = retainMeasureGroup(<RetainCollisionNode>[
        _n(
          'g',
          _geo(<double>[0, 0, 200, 20], band: <RetainRect>[_r(0, 0, 10, 10)]),
        ),
      ]);
      expect(reached.allReachedBand, isTrue); // bottomGap=10 <= 792*.02=15.84
      final notReached = retainMeasureGroup(<RetainCollisionNode>[
        _n(
          'g',
          _geo(<double>[0, 0, 200, 20], band: <RetainRect>[_r(0, 0, 10, 10)]),
          pageHeight: 100,
        ),
      ]);
      expect(notReached.allReachedBand, isFalse); // band=2.0, bottomGap=10
      final byRatio = retainMeasureGroup(<RetainCollisionNode>[
        _n(
          'g',
          _geo(<double>[0, 0, 200, 20], band: <RetainRect>[_r(0, 0, 10, 10)]),
          fitBandRatio: 1.0,
        ),
      ]);
      expect(byRatio.allReachedBand, isTrue);
      expect(
        retainMeasureGroup(<RetainCollisionNode>[]).allReachedBand,
        isTrue,
      );
    },
  );
  test('page overflow 在 ink policy 下恒定检查（avoidPageOverflow=false 也查）', () {
    final over = <RetainCollisionNode>[
      _n(
        'a',
        _geo(
          <double>[0, 0, 200, 100],
          text: <RetainRect>[_r(0, 0, 200.01, 10)],
        ),
      ),
    ];
    final hit = retainTextCollisionDetails(
      over,
      pageWidth: 200,
      pageHeight: 100,
      avoidPageOverflow: false,
    );
    expect(hit, isNotNull);
    expect(hit!.kind, 'page');
  });

  test('includeGroupPeers=false：同组节点不入屏障池', () {
    final a = _n(
      'A',
      _geo(<double>[0, 0, 100, 100], text: <RetainRect>[_r(0, 5, 60, 15)]),
    );
    final b = _n(
      'B',
      _geo(<double>[50, 0, 150, 100], text: <RetainRect>[_r(40, 5, 80, 15)]),
    );
    expect(
      retainTextCollisionDetails(
        <RetainCollisionNode>[a, b],
        pageWidth: 400,
        pageHeight: 400,
      ),
      isNotNull,
    );
    expect(
      retainTextCollisionDetails(
        <RetainCollisionNode>[a, b],
        pageWidth: 400,
        pageHeight: 400,
        includeGroupPeers: false,
      ),
      isNull,
    );
  });
}
