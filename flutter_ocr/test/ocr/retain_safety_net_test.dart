import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_body.dart';
import 'package:flutter_ocr/ocr/translate/retain_collision.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';

/// collision-aware host：geometry 由 naturalTop/naturalHeight 回调 + retainInkFloor/retainLift 重算，
/// passes 调真实 retainTextCollisionDetails（COLLIDE 三项 + 整页 barrierPool）。
class _CH implements RetainBodyHost {
  _CH(this.nodes, this.topOf, this.heightOf);
  final List<RetainBodyNode> nodes;
  final double Function(RetainBodyNode) topOf;
  final double Function(RetainBodyNode) heightOf;
  final Map<String, RetainRect> boxes = <String, RetainRect>{};

  @override
  RetainNodeGeometry geometryOf(RetainBodyNode n) {
    final RetainRect b = boxes[n.id]!;
    final double natural = topOf(n);
    final double floor = b.top + (n.retainInkFloor ?? -1e9);
    final double top = math.max(natural, floor) - (n.retainLift ?? 0);
    final double h = heightOf(n);
    final RetainRect ink = RetainRect(b.left, top, b.right, top + h);
    return RetainNodeGeometry(
      box: b,
      clientHeight: b.bottom - b.top,
      contentHeight: h,
      scrollHeight: b.bottom - b.top,
      lines: const [],
      text: <RetainRect>[ink],
      band: const <RetainRect>[],
      visual: const <RetainRect>[],
      bandBottomInset: 0,
      insets: const RetainInsets(0, 0),
    );
  }

  RetainCollisionNode _cn(RetainBodyNode n) => RetainCollisionNode(
    id: n.id,
    geometry: geometryOf(n),
    retainUnsettled: n.retainUnsettled,
    styleKind: n.styleKind,
  );

  @override
  RetainCollisionHit? collisionOf(RetainBodyNode n) =>
      retainTextCollisionDetails(
        <RetainCollisionNode>[_cn(n)],
        pageWidth: 600,
        pageHeight: 800,
        includeGroupPeers: true,
        avoidPageOverflow: true,
        barrierPool: <RetainCollisionNode>[for (final x in nodes) _cn(x)],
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
  void applyStyle(RetainBodyNode n, double fontSize, double lineRatio) {
    n.styleFontSize = fontSize;
    n.styleLineRatio = lineRatio;
  }

  @override
  void invalidate(RetainBodyNode n) {}

  @override
  void setStyleWidth(RetainBodyNode n, double width) => n.styleWidth = width;

  @override
  List<RetainRect> renderedRectsOf(RetainBodyNode n) => geometryOf(n).text;

  @override
  RetainBodyNode? nodeById(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  double naturalWidthOf(String text, double fontSize) =>
      text.runes.length * fontSize;
  @override
  RetainTextBandMetrics measureTextBandOf(RetainBodyNode n) =>
      measureRetainTextBand(geometryOf(n));

  @override
  bool get requireBand => false;

  @override
  double get capHeight => 0.729;

  @override
  List<RetainBodyNode> allNodes() => nodes;

  @override
  List<RetainBodyNode> pageNodesOf(RetainBodyNode n) => nodes;

  @override
  ({double width, double height}) pageSizeOf(RetainBodyNode n) =>
      (width: 600, height: 800);

  @override
  double naturalWidth(RetainBodyNode n, double fontSize) => 0;
}

RetainBodyNode _n(
  String id,
  double top,
  double bottom, {
  String kind = 'stream',
  String styleKind = 'title',
  String type = '',
  String flowKind = '',
  double sourceFontSize = 0,
}) => RetainBodyNode(
  id: id,
  kind: kind,
  styleKind: styleKind,
  type: type,
  flowKind: flowKind,
  baseFont: 10,
  sourceFontSize: sourceFontSize,
);

void main() {
  test(
    'settleFirstLine：首行 ink 撞上方 B → retainInkFloor = aboveBottom - box.top + .05；collision 消失',
    () {
      final a = _n('a', 100, 140, styleKind: 'title');
      final b = _n('b', 60, 108, kind: 'block', styleKind: '', type: 'image');
      final h =
          _CH(
              <RetainBodyNode>[a, b],
              (n) => n.id == 'a' ? 100 : 60,
              (n) => n.id == 'a' ? 12 : 48,
            )
            ..boxes['a'] = const RetainRect(50, 100, 350, 140)
            ..boxes['b'] = const RetainRect(50, 60, 350, 108);
      final pass = RetainBodyPass(h);
      expect(h.collisionOf(a), isNotNull);
      pass.settleFirstLine(a);
      expect(a.retainInkFloor, closeTo(8.05, 1e-9)); // 108 - 100 + .05
      expect(h.geometryOf(a).text.first.top, closeTo(108.05, 1e-9));
      expect(h.collisionOf(a), isNull);
    },
  );

  test('settleFirstLine：floor > ownH*.4 不设', () {
    final a = _n('a', 100, 120);
    final b = _n('b', 60, 108, kind: 'block', styleKind: '', type: 'image');
    final h =
        _CH(
            <RetainBodyNode>[a, b],
            (n) => n.id == 'a' ? 100 : 60,
            (n) => n.id == 'a' ? 12 : 48,
          )
          ..boxes['a'] =
              const RetainRect(50, 100, 350, 120) // ownH 20 → *.4 = 8 < 8.05
          ..boxes['b'] = const RetainRect(50, 60, 350, 108);
    final pass = RetainBodyPass(h);
    pass.settleFirstLine(a);
    expect(a.retainInkFloor, isNull);
    expect(h.collisionOf(a), isNotNull);
  });

  test('pushLowerFirstLine：A 下缘撞 C 首行 → C.retainInkFloor=.05；unsettled 拒绝', () {
    final a = _n('a', 100, 130);
    final c = _n('c', 124, 160);
    final h =
        _CH(
            <RetainBodyNode>[a, c],
            (n) => n.id == 'a' ? 100 : 122,
            (n) => n.id == 'a' ? 24 : 12,
          )
          ..boxes['a'] = const RetainRect(50, 100, 350, 130)
          ..boxes['c'] = const RetainRect(50, 124, 350, 160);
    final pass = RetainBodyPass(h);
    expect(h.collisionOf(a)?.blockerId, 'c');
    final ok = pass.pushLowerFirstLine(a);
    expect(ok, isTrue);
    expect(c.retainInkFloor, closeTo(0.05, 1e-9)); // 124 - 124 + .05
    expect(h.geometryOf(c).text.first.top, closeTo(124.05, 1e-9));
    expect(h.passes(c), isTrue);

    // unsettled：拒绝
    final a2 = _n('a', 100, 130);
    final c2 = _n('c', 124, 160)..retainUnsettled = true;
    final h2 =
        _CH(
            <RetainBodyNode>[a2, c2],
            (n) => n.id == 'a' ? 100 : 122,
            (n) => n.id == 'a' ? 24 : 12,
          )
          ..boxes['a'] = const RetainRect(50, 100, 350, 130)
          ..boxes['c'] = const RetainRect(50, 124, 350, 160);
    final pass2 = RetainBodyPass(h2);
    expect(pass2.pushLowerFirstLine(a2), isFalse);
    expect(c2.retainInkFloor, isNull);
  });

  test('liftIntoSpaceAbove：成功 → 8 次二分最小可行 lift（round3），passes(A) true', () {
    final a = _n('a', 100, 130);
    final b = _n('b', 105, 140);
    // A ink natural 98..108；B ink 105..120（overlap 3）→ 需上抬 ≥3 才脱离；maxLift=min(12,5,97.95)=5
    final h =
        _CH(
            <RetainBodyNode>[a, b],
            (n) => n.id == 'a' ? 98 : 105,
            (n) => n.id == 'a' ? 10 : 15,
          )
          ..boxes['a'] = const RetainRect(50, 100, 350, 130)
          ..boxes['b'] = const RetainRect(50, 105, 350, 140);
    final pass = RetainBodyPass(h);
    expect(h.collisionOf(a)?.blockerId, 'b');
    final ok = pass.liftIntoSpaceAbove(a);
    expect(ok, isTrue);
    expect(a.retainLift, isNotNull);
    expect(a.retainLift!, lessThanOrEqualTo(5.0 + 1e-9));
    expect(
      a.retainLift!,
      closeTo(3.008, 0.02),
    ); // 98 - 5 + 0.05 = 93.05 → ink bottom 103.05 < 105
    expect(h.passes(a), isTrue);
  });

  test(
    'liftIntoSpaceAbove：上方保留元素挡住（maxLift ≤ .05）→ false、retainLift 保持 null',
    () {
      final a = _n('a', 100, 130);
      final b = _n('b', 105, 140);
      final p = _n('p', 40, 98, kind: 'block', styleKind: '', type: 'image');
      final h =
          _CH(
              <RetainBodyNode>[a, b, p],
              (n) => n.id == 'a' ? 98 : (n.id == 'b' ? 105 : 40),
              (n) => n.id == 'a' ? 10 : (n.id == 'b' ? 15 : 57.96),
            )
            ..boxes['a'] = const RetainRect(50, 100, 350, 130)
            ..boxes['b'] = const RetainRect(50, 105, 350, 140)
            ..boxes['p'] = const RetainRect(50, 40, 350, 98);
      final pass = RetainBodyPass(h);
      final ok = pass.liftIntoSpaceAbove(a);
      expect(ok, isFalse);
      expect(a.retainLift, isNull);
    },
  );

  test('yieldFromAbove：B 降字号到可行为止；失败恢复 B startStyle', () {
    final a = _n('a', 100, 130);
    final b = _n('b', 60, 96, styleKind: 'body_text', flowKind: 'text')
      ..styleFontSize = 10
      ..styleLineRatio = 1.12;
    // A ink 90..94.7；B ink 80..80+(B.fontSize-8.5)*8 → font 10: 92（撞）；font 8.5: 80（不撞）
    final h =
        _CH(
            <RetainBodyNode>[a, b],
            (n) => n.id == 'a' ? 90 : 80,
            (n) => n.id == 'a' ? 4.8 * 0.98 : (n.styleFontSize! - 8.5) * 8,
          )
          ..boxes['a'] = const RetainRect(50, 100, 350, 130)
          ..boxes['b'] = const RetainRect(50, 60, 350, 96);
    final pass = RetainBodyPass(h);
    expect(h.collisionOf(a)?.blockerId, 'b');
    final ok = pass.yieldFromAbove(a, 0.98);
    expect(ok, isTrue);
    expect(b.styleFontSize!, lessThan(10));
    expect(b.styleFontSize!, greaterThanOrEqualTo(8.5 - 1e-9));
    expect(
      b.styleLineRatio,
      closeTo(1.12, 1e-9),
    ); // minRatio=min(1.12, ratioFor(.44)=1.169)=1.12
    expect(h.passesAt(a, 4.8, 0.98), isTrue);

    // 失败回滚：B ink 高度不随字号变（恒 12 → 80..92 永远撞 A 90..94.7）
    final a2 = _n('a', 100, 130);
    final b2 = _n('b', 60, 96, styleKind: 'body_text', flowKind: 'text')
      ..styleFontSize = 10
      ..styleLineRatio = 1.12;
    final h2 =
        _CH(
            <RetainBodyNode>[a2, b2],
            (n) => n.id == 'a' ? 90 : 80,
            (n) => n.id == 'a' ? 4.8 * 0.98 : 12,
          )
          ..boxes['a'] = const RetainRect(50, 100, 350, 130)
          ..boxes['b'] = const RetainRect(50, 60, 350, 96);
    final pass2 = RetainBodyPass(h2);
    expect(pass2.yieldFromAbove(a2, 0.98), isFalse);
    expect(b2.styleFontSize, 10);
    expect(b2.styleLineRatio, 1.12);
  });

  test('repairNonBody collision-aware：修复碰撞并写 fit*；annotationFollow 返回拷贝', () {
    final body = _n('body', 60, 96, styleKind: 'body_text', flowKind: 'text');
    final f1 = _n(
      'f1',
      100,
      130,
      type: 'footnote',
      styleKind: 'footnote',
      sourceFontSize: 8,
    );
    final f2 = _n(
      'f2',
      140,
      170,
      type: 'footnote',
      styleKind: 'footnote',
      sourceFontSize: 0,
    );
    final obs = _n('obs', 90, 112, kind: 'block', styleKind: '', type: 'image');
    final h =
        _CH(
            <RetainBodyNode>[body, f1, f2, obs],
            (n) => n.id == 'obs'
                ? 90
                : (n.id == 'body' ? 60 : 100 + (n.id == 'f1' ? 0 : 40)),
            (n) => n.id == 'obs' ? 22 : 12,
          )
          ..boxes['body'] = const RetainRect(50, 60, 350, 96)
          ..boxes['f1'] = const RetainRect(50, 100, 350, 130)
          ..boxes['f2'] = const RetainRect(50, 140, 350, 170)
          ..boxes['obs'] = const RetainRect(50, 90, 350, 112);
    final pass = RetainBodyPass(
      h,
      bodySourceTextFont: 10,
      retainFaithfulSchedule: false,
    );
    pass.scheduleNonBody();
    expect(h.collisionOf(f1), isNotNull);
    final Map<String, RetainAnnotationFollow>? follow = pass.repairNonBody();
    expect(follow, isNotNull);
    expect(identical(follow, pass.annotationFollow), isFalse); // 拷贝
    expect(f1.retainUnsettled, isFalse);
    expect(f1.fitPass, 'retain-non-body');
    expect(f1.fitStopReason, pass.nonBodyDecisions['f1']!.why);
  });

  test(
    'blockFit：pageBodyFonts(.42/.46) → faithful schedule(seed 调整) → setStyle + retainDense + trace + repairToPass(.44)',
    () {
      final a = _n('a', 100, 130, styleKind: 'body_text', flowKind: 'text')
        ..baseFont = 10;
      final b = _n('b', 140, 170, styleKind: 'body_text', flowKind: 'text')
        ..baseFont = 11;
      final h =
          _CH(<RetainBodyNode>[a, b], (n) => n.id == 'a' ? 100 : 140, (n) => 12)
            ..boxes['a'] = const RetainRect(50, 100, 350, 130)
            ..boxes['b'] = const RetainRect(50, 140, 350, 170);
      final events = <Map<String, Object?>>[];
      final pass = RetainBodyPass(
        h,
        onTrace: (String id, String stage, Map<String, Object?> data) {
          if (stage == 'schedule')
            events.add(<String, Object?>{'id': id, ...data});
        },
      );
      pass.fitBody();
      // seeds [10, 11]：percentile(.42)=10, percentile(.46)=10 → body=max(10, 9.62)=10
      expect(events, hasLength(2));
      for (final e in events) {
        expect(e['pageBody'], 10);
        final RetainBodyNode n = e['id'] == 'a' ? a : b;
        if (n.id == 'a')
          expect(
            n.styleFontSize,
            e['decided'],
          ); // b 在 fitBody 的 unify 后变为 10.0（见下）
        expect(n.retainDenseSmall, e['denseSmall']);
        expect(n.retainDenseHeavy, false);
        expect(e['seed'], n.id == 'a' ? 10 : 11);
        expect(e['lines'], 1);
      }
      expect(a.styleFontSize, 10.0); // max(10, 10-.06) → min(…, 10+.24) = 10
      // blockFit 后 b=10.24（见 trace schedule decided）；fitBody 的 unify 把 b 降到 pageTarget 10.0（lowQuantile([10.0,10.24])=10.0）。
      expect(b.styleFontSize, 10.0); // min(11, 10.24)
    },
  );

  test(
    'pageTextWidthMedian：只纳入 stream 与 block type==text（不含 table_caption 等）',
    () {
      final s = _n('s', 100, 130, styleKind: 'title');
      final b1 = _n('b1', 140, 170, kind: 'block', type: 'text', styleKind: '');
      final b2 = RetainBodyNode(
        id: 'b2',
        kind: 'block',
        type: 'table_caption',
        hasContent: true,
        opaque: false,
      );
      final h = _CH(<RetainBodyNode>[s, b1, b2], (n) => 100, (n) => 10)
        ..boxes['s'] =
            const RetainRect(50, 100, 150, 130) // 100
        ..boxes['b1'] =
            const RetainRect(50, 140, 250, 170) // 200
        ..boxes['b2'] = const RetainRect(50, 180, 550, 210); // 500（不应纳入）
      final pass = RetainBodyPass(h);
      expect(pass.pageTextWidthMedian(0), 150); // median([100,200])
    },
  );

  test(
    'trace 事件：push-lower / lift 带 font/ratio 基础字段与 lower/floor/pushBy/moved/cap',
    () {
      // push-lower：a ink 100..124 撞 c 首行 122..134（c font 10）→ pushBy 2.05、moved 2.05、cap 5
      final a = _n('a', 100, 130)
        ..styleFontSize = 10
        ..styleLineRatio = 1.12;
      final c = _n('c', 124, 160);
      final h =
          _CH(
              <RetainBodyNode>[a, c],
              (n) => n.id == 'a' ? 100 : 122,
              (n) => n.id == 'a' ? 24 : 12,
            )
            ..boxes['a'] = const RetainRect(50, 100, 350, 130)
            ..boxes['c'] = const RetainRect(50, 124, 350, 160);
      final ev1 = <Map<String, Object?>>[];
      final p1 = RetainBodyPass(
        h,
        onTrace: (String id, String stage, Map<String, Object?> d) {
          ev1.add(<String, Object?>{'id': id, 'stage': stage, ...d});
        },
      );
      expect(h.collisionOf(a)!.blockerName, 'title #c @50,124,300x36');
      p1.repairToPass(a, 10, 1.12, 0.471, 0.44);
      final push = ev1.firstWhere((e) => e['stage'] == 'push-lower');
      expect(push['id'], 'a');
      expect(push['font'], 10);
      expect(push['ratio'], 1.12);
      expect(push['lower'], 'c');
      expect(push['floor'], closeTo(0.05, 1e-9));
      expect(push['pushBy'], closeTo(2.05, 1e-9));
      expect(push['moved'], closeTo(2.05, 1e-9));
      expect(push['cap'], 5.0);

      // lift：b baseFont 2 → cap 1 < pushBy 3.05 使 push 失败 → lift 成功
      final a2 = _n('a', 100, 130)
        ..styleFontSize = 10
        ..styleLineRatio = 1.12;
      final b2 = _n('b', 105, 140)..baseFont = 2;
      final h2 =
          _CH(
              <RetainBodyNode>[a2, b2],
              (n) => n.id == 'a' ? 98 : 105,
              (n) => n.id == 'a' ? 10 : 15,
            )
            ..boxes['a'] = const RetainRect(50, 100, 350, 130)
            ..boxes['b'] = const RetainRect(50, 105, 350, 140);
      final ev2 = <Map<String, Object?>>[];
      final p2 = RetainBodyPass(
        h2,
        onTrace: (String id, String stage, Map<String, Object?> d) {
          ev2.add(<String, Object?>{'id': id, 'stage': stage, ...d});
        },
      );
      p2.repairToPass(a2, 10, 1.12, 0.471, 0.44);
      final lift = ev2.firstWhere((e) => e['stage'] == 'lift');
      expect(lift['id'], 'a');
      expect(lift['font'], 10);
      expect(lift['ratio'], 1.12);
      expect(lift['lift'], closeTo(3.008, 0.02));
      expect(lift['maxLift'], closeTo(5.0, 1e-9));
      expect(lift['moved'], closeTo(lift['lift'] as double, 0.02));
      expect(lift['cap'], 5.0);
      expect(ev2.where((e) => e['stage'] == 'push-lower'), isEmpty);
    },
  );
}
