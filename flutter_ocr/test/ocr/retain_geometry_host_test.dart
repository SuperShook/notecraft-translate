import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_body.dart';
import 'package:flutter_ocr/ocr/translate/retain_collision.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';
import 'package:flutter_ocr/ocr/translate/retain_line_geometry.dart';
import 'package:flutter_ocr/ocr/translate/retain_line_layout.dart';
import 'package:flutter_ocr/ocr/translate/retain_text_metrics.dart' as tm;

const String unit = '本研究采用合成数据分析冲击波在水中的传播并比较测量结果与数值模拟之间的差异。';

class RealHost implements RetainBodyHost {
  RealHost(this.nodes, this.fm);
  final List<RetainBodyNode> nodes;
  final tm.RetainFontMetrics fm;
  final Map<String, RetainRect> boxes = <String, RetainRect>{};

  RetainRect boxOf(RetainBodyNode n) {
    final RetainRect b = boxes[n.id]!;
    final double w = n.styleWidth ?? (b.right - b.left);
    return RetainRect(b.left, b.top, b.left + w, b.bottom);
  }

  String textOf(RetainBodyNode n) => n.sourceItems.isEmpty
      ? n.translatedText
      : n.sourceItems.map((RetainSourceItem i) => i.translatedText).join('');

  @override
  RetainNodeGeometry geometryOf(RetainBodyNode n) {
    final RetainRect b = boxOf(n);
    if (n.kind == 'block' && n.opaque) {
      return RetainNodeGeometry(
        box: b,
        clientHeight: b.bottom - b.top,
        contentHeight: 0,
        scrollHeight: b.bottom - b.top,
        lines: const [],
        text: const [],
        band: const [],
        visual: <RetainRect>[b],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
    }
    final double fs = n.layoutControlFontSize;
    final double ratio = n.effectiveLineRatio;
    final String text = textOf(n);
    const double contentW = 294.0;
    final RetainLineLayout lay = layoutLinesRetain(
      text,
      fm,
      fontSize: fs,
      width: contentW,
      lineHeight: 1.25,
      align: 'justify',
    );
    final List<RetainLineInput> inputs = <RetainLineInput>[
      for (final RetainLine l in lay.lines)
        RetainLineInput(
          width: l.width,
          text: text.substring(l.start, l.end),
          x: 52.0,
          available: contentW,
          justified: l.justified,
          forced: l.forced,
          ascent: 0,
          descent: 0,
        ),
    ];
    return layoutRetainNode(
      bbox: <double>[b.left, b.top, b.right, b.bottom],
      isStream: true,
      styleWidth: n.styleWidth,
      fontSize: fs,
      lineHeightRatio: ratio,
      paragraphs: <RetainParagraphSpec>[RetainParagraphSpec(lines: inputs)],
      gapEm: 0.16,
      retainLift: n.retainLift ?? 0,
      retainInkFloor: n.retainInkFloor,
      isOpaque: false,
    );
  }

  @override
  void applyStyle(RetainBodyNode n, double fontSize, double lineRatio) {
    n.styleFontSize = fontSize;
    n.styleLineRatio = lineRatio;
  }

  @override
  void setStyleWidth(RetainBodyNode n, double width) => n.styleWidth = width;

  @override
  void invalidate(RetainBodyNode n) {}

  RetainCollisionNode cn(RetainBodyNode n) => RetainCollisionNode(
    id: n.id,
    geometry: geometryOf(n),
    retainUnsettled: n.retainUnsettled,
    styleKind: n.styleKind,
  );

  @override
  RetainCollisionHit? collisionOf(RetainBodyNode n) =>
      retainTextCollisionDetails(
        <RetainCollisionNode>[cn(n)],
        pageWidth: 600,
        pageHeight: 800,
        includeGroupPeers: true,
        avoidPageOverflow: true,
        barrierPool: <RetainCollisionNode>[for (final x in nodes) cn(x)],
      );

  @override
  bool passes(RetainBodyNode n) => collisionOf(n) == null;

  @override
  bool passesAt(RetainBodyNode n, double fontSize, double lineRatio) {
    final double? sf = n.styleFontSize;
    final double? sr = n.styleLineRatio;
    n.styleFontSize = fontSize;
    n.styleLineRatio = lineRatio;
    final bool ok = passes(n);
    n.styleFontSize = sf;
    n.styleLineRatio = sr;
    return ok;
  }

  @override
  List<RetainRect> renderedRectsOf(RetainBodyNode n) {
    final RetainNodeGeometry g = geometryOf(n);
    if (g.text.isNotEmpty) return g.text;
    if (g.visual.isNotEmpty) return g.visual;
    return <RetainRect>[g.box];
  }

  @override
  RetainBodyNode? nodeById(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  RetainTextBandMetrics measureTextBandOf(RetainBodyNode n) =>
      measureRetainTextBand(geometryOf(n));

  @override
  bool get requireBand => false;

  @override
  double get capHeight => fm.capHeight;

  @override
  List<RetainBodyNode> allNodes() => nodes;

  @override
  List<RetainBodyNode> pageNodesOf(RetainBodyNode n) => nodes;

  @override
  ({double width, double height}) pageSizeOf(RetainBodyNode n) =>
      (width: 600, height: 800);

  @override
  double naturalWidth(RetainBodyNode n, double fontSize) =>
      naturalWidthLinesRetain(textOf(n), fm, fontSize: fontSize);

  @override
  double naturalWidthOf(String text, double fontSize) =>
      naturalWidthLinesRetain(text, fm, fontSize: fontSize);
}

class Case {
  Case(this.host, this.pass, this.a, this.b, this.events);
  final RealHost host;
  final RetainBodyPass pass;
  final RetainBodyNode a;
  final RetainBodyNode b;
  final List<Map<String, Object?>> events;
}

Case buildCase(
  tm.RetainFontMetrics fm, {
  int aLen = 74,
  double gap = 3,
  double? aboveBottom,
}) {
  final String textA = (unit * 4).substring(0, aLen);
  final String textB = (unit * 4).substring(0, 60);
  RetainBodyNode body(String id, double top, double bottom, String text) =>
      RetainBodyNode(
        id: id,
        page: 0,
        kind: 'stream',
        styleKind: 'body_text',
        flowKind: 'text',
        baseFont: 10,
        baseLineRatio: 1.25,
        styleAlign: 'justify',
        sourceText: 'x',
        translatedText: text,
        paragraphs: <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text(text)],
            prepared: true,
          ),
        ],
        sourceItems: <RetainSourceItem>[
          RetainSourceItem(
            id: id,
            text: 'x',
            translatedText: text,
            originalLineCount: ((bottom - top) / 12).round(),
          ),
        ],
      );
  final RetainBodyNode a = body('a', 100, 124, textA);
  final RetainBodyNode b = body('b', 124 + gap, 160, textB);
  final List<RetainBodyNode> nodes = <RetainBodyNode>[a, b];
  if (aboveBottom != null) {
    nodes.add(
      RetainBodyNode(
        id: 'above',
        kind: 'block',
        type: 'image',
        layoutKind: 'image',
        opaque: true,
        hasContent: false,
      ),
    );
  }
  final RealHost host = RealHost(nodes, fm);
  host.boxes['a'] = const RetainRect(50, 100, 350, 124);
  host.boxes['b'] = RetainRect(50, 124 + gap, 350, 160);
  if (aboveBottom != null)
    host.boxes['above'] = RetainRect(50, aboveBottom - 30, 350, aboveBottom);
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];
  final RetainBodyPass pass = RetainBodyPass(
    host,
    onTrace: (String id, String stage, Map<String, Object?> d) {
      events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
    },
  );
  return Case(host, pass, a, b, events);
}

String evLine(Map<String, Object?> e) {
  return 'EV ' +
      e['id'].toString() +
      ' ' +
      e['stage'].toString() +
      ' font=' +
      e['font'].toString() +
      ' ratio=' +
      e['ratio'].toString() +
      ' floor=' +
      e['floor'].toString() +
      ' pushBy=' +
      e['pushBy'].toString() +
      ' moved=' +
      e['moved'].toString() +
      ' cap=' +
      e['cap'].toString() +
      ' lift=' +
      e['lift'].toString() +
      ' maxLift=' +
      e['maxLift'].toString() +
      ' from=' +
      e['from'].toString() +
      ' to=' +
      e['to'].toString() +
      ' floorOk=' +
      e['floorOk'].toString() +
      ' decided=' +
      e['decided'].toString() +
      ' why=' +
      e['why'].toString();
}

void main() {
  late tm.RetainFontMetrics fm;
  setUpAll(() {
    fm = tm.retainFontMetricsFromJson(
      File(
        'test/ocr/fixtures/fonts/source-han-serif-sc-regular.json',
      ).readAsStringSync(),
    );
  });

  test('initial lines: a74/b60 各 3 行', () {
    final c = buildCase(fm);
    expect(c.host.geometryOf(c.a).text.length, 3);
    expect(c.host.geometryOf(c.b).text.length, 3);
  });

  test(
    'stackedModel 7 例：pre-unify 严格断言（events/payload/style/dense/lines/blocker）',
    () {
      Map<String, Object?> ev(
        List<Map<String, Object?>> es,
        String id,
        String stage,
      ) => es.firstWhere(
        (Map<String, Object?> e) => e['id'] == id && e['stage'] == stage,
      );
      List<String> stagesOf(List<Map<String, Object?>> es) => <String>[
        for (final e in es) e['id'].toString() + ':' + e['stage'].toString(),
      ];

      // 期望（Node 原库 golden + 对方裁定的 pre-unify 值）：
      // a 的 blockFit+repair 后 font/ratio；b pre-unify 恒 10/1.239；lines a/b。
      final List<Map<String, Object>> cases = <Map<String, Object>>[
        <String, Object>{
          'name': 'default',
          'finalA': 8.75,
          'finalARatio': 1.269,
          'finalALines': 3,
          'finalB': 9.15,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'densityA': 1.684375,
          'densityB': 0.8007575757575759,
          'aLen': 74,
          'gap': 3.0,
          'prefix': <String>[
            'a:schedule',
            'a:push-lower',
            'a:lift',
            'b:schedule',
          ],
          'aFont': 8.75,
          'aRatio': 1.269,
          'aLines': 3,
          'bLines': 3,
          'floor': 2.686250000000018,
          'pushBy': 4.196250000000023,
          'moved': 4.196250000000035,
          'lift': 0.598,
          'maxLift': 4.375,
          'liftMoved': 0.597999999999999,
          'blocker': 'body_text #b @50,127,300x33',
        },
        <String, Object>{
          'name': 'gap4',
          'finalA': 8.75,
          'finalARatio': 1.269,
          'finalALines': 3,
          'finalB': 9.2,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'densityA': 1.684375,
          'densityB': 0.8257812500000001,
          'aLen': 74,
          'gap': 4.0,
          'prefix': <String>['a:schedule', 'a:push-lower', 'b:schedule'],
          'aFont': 8.75,
          'aRatio': 1.269,
          'aLines': 3,
          'bLines': 3,
          'floor': 1.6862500000000182,
          'pushBy': 3.196250000000023,
          'moved': 3.1962500000000347,
          'blocker': 'body_text #b @50,128,300x32',
        },
        <String, Object>{
          'name': 'aLen68',
          'finalA': 8.75,
          'finalARatio': 1.269,
          'finalALines': 3,
          'finalB': 9.15,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'aLen': 68,
          'gap': 3.0,
          'prefix': <String>[
            'a:schedule',
            'a:push-lower',
            'a:lift',
            'b:schedule',
          ],
          'aFont': 8.75,
          'aRatio': 1.269,
          'aLines': 3,
          'bLines': 3,
          'floor': 2.686250000000018,
          'pushBy': 4.196250000000023,
          'moved': 4.196250000000035,
          'lift': 0.598,
          'maxLift': 4.375,
          'liftMoved': 0.597999999999999,
          'blocker': 'body_text #b @50,127,300x33',
        },
        <String, Object>{
          'name': 'aLen78',
          'finalA': 8.75,
          'finalARatio': 1.269,
          'finalALines': 3,
          'finalB': 9.15,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'aLen': 78,
          'gap': 3.0,
          'prefix': <String>[
            'a:schedule',
            'a:push-lower',
            'a:lift',
            'b:schedule',
          ],
          'aFont': 8.75,
          'aRatio': 1.269,
          'aLines': 3,
          'bLines': 3,
          'floor': 3.3862500000000066,
          'pushBy': 4.896250000000012,
          'moved': 4.896250000000023,
          'lift': 0.598,
          'maxLift': 4.375,
          'liftMoved': 0.597999999999999,
          'blocker': 'body_text #b @50,127,300x33',
        },
        <String, Object>{
          'name': 'aLen80_gap1_5',
          'finalA': 7.6,
          'finalARatio': 1.169,
          'finalALines': 3,
          'finalB': 7.95,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'densityA': 1.3499999999999999,
          'densityB': 0.6565217391304349,
          'aLen': 80,
          'gap': 1.5,
          'prefix': <String>['a:schedule', 'a:safety-shrink', 'b:schedule'],
          'aFont': 7.5,
          'aRatio': 1.169,
          'aLines': 3,
          'bLines': 3,
          'shrinkFrom': 8.75,
          'shrinkTo': 7.5,
          'blocker': 'body_text #b @50,126,300x35',
        },
        <String, Object>{
          'name': 'aLen90_gap1',
          'finalA': 7.5,
          'finalARatio': 1.169,
          'finalALines': 3,
          'finalB': 7.95,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'aLen': 90,
          'gap': 1.0,
          'prefix': <String>['a:schedule', 'a:safety-shrink', 'b:schedule'],
          'aFont': 7.5,
          'aRatio': 1.169,
          'aLines': 3,
          'bLines': 3,
          'shrinkFrom': 8.75,
          'shrinkTo': 7.5,
          'blocker': 'body_text #b @50,125,300x35',
        },
        <String, Object>{
          'name': 'aboveBottom104',
          'finalA': 7.8,
          'finalARatio': 1.169,
          'finalALines': 2,
          'finalB': 8.25,
          'finalBRatio': 1.239,
          'finalBLines': 2,
          'densityA': 0.9359999999999999,
          'densityB': 0.7138181818181819,
          'aLen': 74,
          'gap': 3.0,
          'above': 104.0,
          'prefix': <String>['a:schedule', 'a:safety-shrink', 'b:schedule'],
          'aFont': 7.8,
          'aRatio': 1.169,
          'aLines': 2,
          'bLines': 3,
          'shrinkFrom': 8.75,
          'shrinkTo': 7.8,
          'inkFloor': 4.05,
          'blocker': 'body_text #b @50,127,300x33',
        },
      ];
      for (final c0 in cases) {
        final c = buildCase(
          fm,
          aLen: c0['aLen'] as int,
          gap: c0['gap'] as double,
          aboveBottom: c0['above'] as double?,
        );
        c.pass.prepare();
        c.pass.scheduleNonBody();
        c.pass.fitBody();
        c.pass.repairNonBody();
        final String name = c0['name'] as String;
        final List<String> stages = stagesOf(c.events);
        final List<String> prefix = c0['prefix'] as List<String>;
        expect(
          stages.sublist(0, prefix.length),
          prefix,
          reason: name + ' stages prefix',
        );
        // R3c：两轮 unify（fill 前各一次）+ fill（若有 leading 变化）+ a:final/b:final。
        final List<String> suffix = stages.sublist(prefix.length);
        expect(suffix.sublist(0, 4), <String>[
          'a:unify',
          'b:unify',
          'a:unify',
          'b:unify',
        ], reason: name + ' unify rounds');
        expect(suffix.sublist(suffix.length - 2), <String>[
          'a:final',
          'b:final',
        ], reason: name + ' final');

        final Map<String, Object?> schA = ev(c.events, 'a', 'schedule');
        expect(schA['decided'], 8.75, reason: name + ' a schedule decided');
        expect(schA['why'], 'emergency-floor', reason: name + ' a why');
        expect(
          schA['blocker'],
          c0['blocker'],
          reason: name + ' a schedule blocker',
        );
        final Map<String, Object?> schB = ev(c.events, 'b', 'schedule');
        expect(schB['decided'], 10.0, reason: name + ' b decided');
        expect(schB['why'], 'fits', reason: name + ' b why');
        expect(schB['blocker'], '', reason: name + ' b schedule blocker');

        if (c0.containsKey('floor')) {
          final Map<String, Object?> pl = ev(c.events, 'a', 'push-lower');
          expect(pl['lower'], 'b', reason: name + ' push-lower lower');
          expect(
            pl['floor'],
            closeTo(c0['floor'] as double, 1e-9),
            reason: name + ' floor',
          );
          expect(
            pl['pushBy'],
            closeTo(c0['pushBy'] as double, 1e-9),
            reason: name + ' pushBy',
          );
          expect(
            pl['moved'],
            closeTo(c0['moved'] as double, 1e-9),
            reason: name + ' moved',
          );
          expect(pl['cap'], closeTo(5.0, 1e-9), reason: name + ' cap');
        }
        if (c0.containsKey('lift')) {
          final Map<String, Object?> lf = ev(c.events, 'a', 'lift');
          expect(
            lf['lift'],
            closeTo(c0['lift'] as double, 1e-9),
            reason: name + ' lift',
          );
          expect(
            lf['maxLift'],
            closeTo(c0['maxLift'] as double, 1e-9),
            reason: name + ' maxLift',
          );
          expect(
            lf['moved'],
            closeTo(c0['liftMoved'] as double, 1e-9),
            reason: name + ' lift moved',
          );
          expect(lf['cap'], closeTo(4.375, 1e-9), reason: name + ' lift cap');
        }
        if (c0.containsKey('shrinkFrom')) {
          final Map<String, Object?> ss = ev(c.events, 'a', 'safety-shrink');
          expect(ss['from'], c0['shrinkFrom'], reason: name + ' shrink from');
          expect(ss['to'], c0['shrinkTo'], reason: name + ' shrink to');
          expect(ss['floorOk'], true, reason: name + ' floorOk');
          expect(ss['inkFloor'], c0['inkFloor'], reason: name + ' inkFloor');
        }
        // blockFit+repair 后的 style 与 dense（pre-unify；R3 后值：default b9.15、aLen80 a7.6/b7.95、aboveBottom104 b8.25 等留 R3 断言）
        expect(c.a.styleFontSize, c0['finalA'], reason: name + ' a final font');
        expect(
          c.a.styleLineRatio,
          closeTo(c0['finalARatio'] as double, 1e-9),
          reason: name + ' a final ratio',
        );
        expect(c.a.retainDenseSmall, isTrue, reason: name + ' a denseSmall');
        expect(c.a.retainDenseHeavy, isTrue, reason: name + ' a denseHeavy');
        expect(c.b.retainDenseSmall, isTrue, reason: name + ' b denseSmall');
        expect(c.b.retainDenseHeavy, isFalse, reason: name + ' b denseHeavy');
        expect(
          c.host.geometryOf(c.a).text.length,
          c0['finalALines'],
          reason: name + ' a final lines',
        );
        // unify round 1（R3a）：a 已等于 pageTarget；b 从 10 改到 pageTarget（ratio 不变）。
        final Map<String, Object?> ua = ev(c.events, 'a', 'unify');
        final Map<String, Object?> ub = ev(c.events, 'b', 'unify');
        expect(ua['font'], c0['aFont'], reason: name + ' unify a font');
        expect(ua['target'], c0['aFont'], reason: name + ' unify a target');
        expect(ua['decision'], 'target', reason: name + ' unify a decision');
        expect(ub['font'], 10.0, reason: name + ' unify b font');
        expect(ub['target'], c0['aFont'], reason: name + ' unify b target');
        expect(ub['decision'], 'target', reason: name + ' unify b decision');
        if (c0.containsKey('densityA')) {
          expect(
            ua['densityAtTarget'],
            closeTo(c0['densityA'] as double, 1e-9),
            reason: name + ' unify a density',
          );
          expect(
            ub['densityAtTarget'],
            closeTo(c0['densityB'] as double, 1e-9),
            reason: name + ' unify b density',
          );
        }
        // unify round 2：a/b 都已等于 pageTarget，font/target 均 = aFont。
        final List<Map<String, Object?>> uaAll = c.events
            .where(
              (Map<String, Object?> e) =>
                  e['id'] == 'a' && e['stage'] == 'unify',
            )
            .toList();
        final List<Map<String, Object?>> ubAll = c.events
            .where(
              (Map<String, Object?> e) =>
                  e['id'] == 'b' && e['stage'] == 'unify',
            )
            .toList();
        expect(uaAll.length, 2, reason: name + ' unify a rounds');
        expect(ubAll.length, 2, reason: name + ' unify b rounds');
        expect(uaAll[1]['font'], c0['aFont'], reason: name + ' unify2 a font');
        expect(
          uaAll[1]['target'],
          c0['aFont'],
          reason: name + ' unify2 a target',
        );
        expect(ubAll[1]['font'], c0['aFont'], reason: name + ' unify2 b font');
        expect(
          ubAll[1]['target'],
          c0['aFont'],
          reason: name + ' unify2 b target',
        );
        expect(c.b.retainUnified, isTrue, reason: name + ' b unified');
        // final（R3c）：fill 后的 font/ratio/lines 与 golden nodes 一致；final trace target=bookTarget(0)。
        expect(c.b.styleFontSize, c0['finalB'], reason: name + ' b final font');
        expect(
          c.b.styleLineRatio,
          closeTo(c0['finalBRatio'] as double, 1e-9),
          reason: name + ' b final ratio',
        );
        expect(
          c.host.geometryOf(c.b).text.length,
          c0['finalBLines'],
          reason: name + ' b final lines',
        );
        final Map<String, Object?> fa = ev(c.events, 'a', 'final');
        final Map<String, Object?> fb = ev(c.events, 'b', 'final');
        expect(fa['font'], c0['finalA'], reason: name + ' a final trace font');
        expect(
          fa['ratio'],
          closeTo(c0['finalARatio'] as double, 1e-9),
          reason: name + ' a final trace ratio',
        );
        expect(fa['target'], 0, reason: name + ' a final trace target');
        expect(fb['font'], c0['finalB'], reason: name + ' b final trace font');
        expect(
          fb['ratio'],
          closeTo(c0['finalBRatio'] as double, 1e-9),
          reason: name + ' b final trace ratio',
        );
        expect(fb['target'], 0, reason: name + ' b final trace target');
      }
    },
  );
  test(
    'fill leading 端到端（Node 合成样例）：schedule→fill→final，font 10.6 / ratio 1.499',
    () {
      const String src =
          'This is the original English source paragraph for testing fill leading behavior in retained layouts.';
      final String trans = unit.substring(0, 30);
      RetainBodyNode mk() => RetainBodyNode(
        id: 'a',
        page: 0,
        kind: 'stream',
        styleKind: 'body_text',
        flowKind: 'text',
        baseFont: 10,
        baseLineRatio: 1.25,
        styleAlign: 'justify',
        sourceText: src,
        translatedText: trans,
        paragraphs: <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text(trans)],
            prepared: true,
          ),
        ],
        sourceItems: <RetainSourceItem>[
          RetainSourceItem(
            id: 'a',
            text: src,
            translatedText: trans,
            originalLineCount: 4,
          ),
        ],
      );
      Case build(
        RetainBodyPass Function(RealHost, List<Map<String, Object?>>) mkPass,
      ) {
        final RetainBodyNode a = mk();
        final RealHost host = RealHost(<RetainBodyNode>[a], fm);
        host.boxes['a'] = const RetainRect(50, 90, 350, 230);
        final List<Map<String, Object?>> events = <Map<String, Object?>>[];
        final RetainBodyPass pass = mkPass(host, events);
        return Case(host, pass, a, a, events);
      }

      final c = build(
        (RealHost host, List<Map<String, Object?>> events) => RetainBodyPass(
          host,
          onTrace: (String id, String stage, Map<String, Object?> d) {
            events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
          },
        ),
      );
      c.pass.prepare();
      c.pass.scheduleNonBody();
      c.pass.fitBody();
      c.pass.repairNonBody();
      final List<String> stages = <String>[
        for (final e in c.events)
          e['id'].toString() + ':' + e['stage'].toString(),
      ];
      expect(
        stages,
        containsAllInOrder(<String>['a:schedule', 'a:fill', 'a:final']),
      );
      final Map<String, Object?> sch = c.events.firstWhere(
        (e) => e['stage'] == 'schedule',
      );
      expect(sch['font'], 10.0);
      expect(sch['ratio'], 1.409);
      expect(sch['why'], 'fits');
      expect(sch['lines'], 2);
      final Map<String, Object?> fl = c.events.firstWhere(
        (e) => e['stage'] == 'fill',
      );
      expect(fl['font'], 10.6);
      expect(fl['ratio'], 1.499);
      expect(fl['from'], 1.409);
      expect(fl['target'], 1.5);
      expect(fl['rho'], closeTo(0.6414505334730272, 1e-12));
      final Map<String, Object?> fin = c.events.firstWhere(
        (e) => e['stage'] == 'final',
      );
      expect(fin['font'], 10.6);
      expect(fin['ratio'], 1.499);
      expect(fin['target'], 0);
      expect(c.a.styleFontSize, 10.6);
      expect(c.a.styleLineRatio, 1.499);
      expect(c.host.geometryOf(c.a).text.length, 2);

      // reserveEm 巨大 → fitsWithRatio(current, reserveEm) 恒 false → 不触发 fill leading，ratio 保持 schedule 的 1.409。
      final Case skip = build((
        RealHost host,
        List<Map<String, Object?>> events,
      ) {
        final RetainBodyPass pass = RetainBodyPass(
          host,
          onTrace: (String id, String stage, Map<String, Object?> d) {
            events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
          },
        );
        pass.retainFillPolicy = <String, double>{'reserveEm': 1000.0};
        return pass;
      });
      skip.pass.prepare();
      skip.pass.scheduleNonBody();
      skip.pass.fitBody();
      skip.pass.repairNonBody();
      expect(skip.events.where((e) => e['stage'] == 'fill'), isEmpty);
      expect(skip.a.styleLineRatio, 1.409);
      expect(skip.events.where((e) => e['stage'] == 'final').length, 1);
    },
  );
  test(
    'R3b retainFill:false A：单节点 grow/recover → final 13.75/1.429（2 lines）',
    () {
      const String src =
          'This is the original English source paragraph for testing fill leading behavior in retained layouts.';
      final String trans = unit.substring(0, 30);
      final RetainBodyNode a = RetainBodyNode(
        id: 'a',
        page: 0,
        kind: 'stream',
        styleKind: 'body_text',
        flowKind: 'text',
        baseFont: 10,
        baseLineRatio: 1.25,
        styleAlign: 'justify',
        sourceText: src,
        translatedText: trans,
        paragraphs: <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text(trans)],
            prepared: true,
          ),
        ],
        sourceItems: <RetainSourceItem>[
          RetainSourceItem(
            id: 'a',
            text: src,
            translatedText: trans,
            originalLineCount: 4,
          ),
        ],
      );
      final RealHost host = RealHost(<RetainBodyNode>[a], fm);
      host.boxes['a'] = const RetainRect(50, 90, 350, 230);
      final List<Map<String, Object?>> events = <Map<String, Object?>>[];
      final RetainBodyPass pass = RetainBodyPass(
        host,
        onTrace: (String id, String stage, Map<String, Object?> d) {
          events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
        },
      )..retainFill = false;
      pass.prepare();
      pass.scheduleNonBody();
      pass.fitBody();
      pass.repairNonBody();
      final List<String> stages = <String>[
        for (final e in events)
          e['id'].toString() + ':' + e['stage'].toString(),
      ];
      expect(stages, <String>['a:schedule', 'a:final']);
      final Map<String, Object?> sch = events.first;
      expect(sch['font'], 10.0);
      expect(sch['ratio'], 1.409);
      expect(sch['why'], 'fits');
      expect(sch['lines'], 2);
      final Map<String, Object?> fin = events.last;
      expect(fin['font'], 13.75);
      expect(fin['ratio'], 1.429);
      expect(fin['target'], 0);
      expect(a.styleFontSize, 13.75);
      expect(a.styleLineRatio, 1.429);
      expect(host.geometryOf(a).text.length, 2);
      expect(a.retainGrewFrom, isNotNull);
    },
  );

  test(
    'R3b retainFill:false B（retainSmoothing:false 黄金）：双节点 grow→harmonize→recover1→unify2→recover2 → final a/b 10/1.429，target 10',
    () {
      const String src =
          'This is the original English source paragraph for testing fill leading behavior in retained layouts.';
      final String trans = unit.substring(0, 30);
      RetainBodyNode mk(String id) => RetainBodyNode(
        id: id,
        page: 0,
        kind: 'stream',
        styleKind: 'body_text',
        flowKind: 'text',
        baseFont: 10,
        baseLineRatio: 1.25,
        styleAlign: 'justify',
        sourceText: src,
        translatedText: trans,
        paragraphs: <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text(trans)],
            prepared: true,
          ),
        ],
        sourceItems: <RetainSourceItem>[
          RetainSourceItem(
            id: id,
            text: src,
            translatedText: trans,
            originalLineCount: 4,
          ),
        ],
      );
      final RetainBodyNode a = mk('a');
      final RetainBodyNode b = mk('b');
      final RealHost host = RealHost(<RetainBodyNode>[a, b], fm);
      host.boxes['a'] = const RetainRect(50, 80, 350, 220);
      host.boxes['b'] = const RetainRect(50, 230, 350, 320);
      final List<Map<String, Object?>> events = <Map<String, Object?>>[];
      final RetainBodyPass pass =
          RetainBodyPass(
              host,
              onTrace: (String id, String stage, Map<String, Object?> d) {
                events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
              },
            )
            ..retainFill = false
            ..retainSmoothing = false;
      pass.prepare();
      pass.scheduleNonBody();
      pass.fitBody();
      pass.repairNonBody();
      final List<String> stages = <String>[
        for (final e in events)
          e['id'].toString() + ':' + e['stage'].toString(),
      ];
      expect(stages, <String>[
        'a:schedule',
        'b:schedule',
        'a:unify',
        'b:unify',
        'a:unify',
        'b:unify',
        'a:final',
        'b:final',
      ]);
      Map<String, Object?> ev(String id, String stage) =>
          events.firstWhere((e) => e['id'] == id && e['stage'] == stage);
      expect(ev('a', 'schedule')['font'], 10.24);
      expect(ev('a', 'schedule')['ratio'], 1.409);
      expect(ev('a', 'schedule')['seed'], 10.26);
      expect(ev('b', 'schedule')['font'], 10.0);
      expect(ev('b', 'schedule')['ratio'], 1.409);
      final List<Map<String, Object?>> ua = events
          .where((e) => e['id'] == 'a' && e['stage'] == 'unify')
          .toList();
      final List<Map<String, Object?>> ub = events
          .where((e) => e['id'] == 'b' && e['stage'] == 'unify')
          .toList();
      expect(ua[0]['font'], 10.24);
      expect(ua[0]['target'], 10.0);
      expect(ua[0]['densityAtTarget'], closeTo(0.24000000000000002, 1e-12));
      expect(ub[0]['font'], 10.0);
      expect(ub[0]['densityAtTarget'], closeTo(0.37333333333333335, 1e-12));
      expect(ua[1]['font'], 10.55);
      expect(ub[1]['font'], 10.55);
      expect(ua[1]['target'], 10.0);
      expect(
        ua[1]['ratio'],
        1.429,
      ); // retainSmoothing:false 黄金（R3b 隔离；默认 smoothing 见 R3d）
      expect(ua[1]['densityAtTarget'], closeTo(0.24285714285714285, 1e-12));
      expect(ub[1]['ratio'], 1.429);
      expect(ub[1]['densityAtTarget'], closeTo(0.37777777777777777, 1e-12));
      expect(ev('a', 'final')['font'], 10.0);
      expect(ev('a', 'final')['ratio'], 1.429);
      expect(ev('a', 'final')['target'], 10.0);
      expect(ev('b', 'final')['font'], 10.0);
      expect(ev('b', 'final')['ratio'], 1.429);
      expect(ev('b', 'final')['target'], 10.0);
      expect(a.styleFontSize, 10.0);
      expect(a.styleLineRatio, 1.429);
      expect(b.styleFontSize, 10.0);
      expect(b.styleLineRatio, 1.429);
      expect(host.geometryOf(a).text.length, 2);
      expect(host.geometryOf(b).text.length, 2);
    },
  );
  test(
    'R3d smoothing 默认开：B 第二 unify 恢复 Node 默认黄金（ratio 1.409, density .24/.3733），final 10/1.429/target10',
    () {
      const String src =
          'This is the original English source paragraph for testing fill leading behavior in retained layouts.';
      final String trans = unit.substring(0, 30);
      RetainBodyNode mk(String id) => RetainBodyNode(
        id: id,
        page: 0,
        kind: 'stream',
        styleKind: 'body_text',
        flowKind: 'text',
        baseFont: 10,
        baseLineRatio: 1.25,
        styleAlign: 'justify',
        sourceText: src,
        translatedText: trans,
        paragraphs: <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text(trans)],
            prepared: true,
          ),
        ],
        sourceItems: <RetainSourceItem>[
          RetainSourceItem(
            id: id,
            text: src,
            translatedText: trans,
            originalLineCount: 4,
          ),
        ],
      );
      final RetainBodyNode a = mk('a');
      final RetainBodyNode b = mk('b');
      final RealHost host = RealHost(<RetainBodyNode>[a, b], fm);
      host.boxes['a'] = const RetainRect(50, 80, 350, 220);
      host.boxes['b'] = const RetainRect(50, 230, 350, 320);
      final List<Map<String, Object?>> events = <Map<String, Object?>>[];
      final RetainBodyPass pass = RetainBodyPass(
        host,
        onTrace: (String id, String stage, Map<String, Object?> d) {
          events.add(<String, Object?>{'id': id, 'stage': stage, ...d});
        },
      )..retainFill = false;
      pass.prepare();
      pass.scheduleNonBody();
      pass.fitBody();
      pass.repairNonBody();
      final List<Map<String, Object?>> ua = events
          .where((e) => e['id'] == 'a' && e['stage'] == 'unify')
          .toList();
      final List<Map<String, Object?>> ub = events
          .where((e) => e['id'] == 'b' && e['stage'] == 'unify')
          .toList();
      expect(ua.length, 2);
      expect(ub.length, 2);
      expect(ua[0]['densityAtTarget'], closeTo(0.24000000000000002, 1e-12));
      expect(ub[0]['densityAtTarget'], closeTo(0.37333333333333335, 1e-12));
      // smoothing.smoothAdjacent → smoothPair 末尾 normalize 把 leading .70 压回 .68 → ratio 1.409
      expect(ua[1]['font'], 10.55);
      expect(ua[1]['ratio'], 1.409);
      expect(ua[1]['densityAtTarget'], closeTo(0.24000000000000002, 1e-12));
      expect(ub[1]['font'], 10.55);
      expect(ub[1]['ratio'], 1.409);
      expect(ub[1]['densityAtTarget'], closeTo(0.37333333333333335, 1e-12));
      expect(a.styleFontSize, 10.0);
      expect(a.styleLineRatio, 1.429);
      expect(b.styleFontSize, 10.0);
      expect(b.styleLineRatio, 1.429);
      expect(
        events.lastWhere(
          (e) => e['stage'] == 'final' && e['id'] == 'a',
        )['target'],
        10.0,
      );
    },
  );
}
