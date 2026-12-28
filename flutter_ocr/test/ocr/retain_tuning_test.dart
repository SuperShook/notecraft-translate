import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_final_audit.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';
import 'package:flutter_ocr/ocr/translate/retain_tuning.dart';

RetainTuningNode _node(
  String id, {
  required double boxW,
  required double boxH,
  double baseFont = 10,
  double baseRatio = 1.12,
  double lines = 1,
  bool body = false,
  double x0 = 0,
  double? pageHeight,
}) {
  RetainNodeGeometry build(double f, double r) {
    final h = f * r * lines;
    final box = RetainRect(0, 0, boxW, boxH);
    final band = <RetainRect>[RetainRect(x0, 0, x0 + boxW, h)];
    final text = <RetainRect>[
      RetainRect(x0, 0, x0 + boxW, math.max(0, h - f * 0.2)),
    ];
    return RetainNodeGeometry(
      box: box,
      clientHeight: boxH,
      contentHeight: h,
      scrollHeight: math.max(boxH, h),
      lines: const [],
      text: text,
      band: band,
      visual: const [],
      bandBottomInset: 0,
      insets: const RetainInsets(0, 0),
    );
  }

  return RetainTuningNode(
    id: id,
    geometry: build(baseFont, baseRatio),
    baseFont: baseFont,
    baseLineRatio: baseRatio,
    isBodyText: body,
    pageHeight: pageHeight,
    relayout: build,
  );
}

void main() {
  test('1) applyGroup：fontCap/lineRatioCap 截断 + round2/round3', () {
    final a = _node('a', boxW: 100, boxH: 100)
      ..fontCap = 9.006
      ..lineRatioCap = 1.2344;
    retainApplyGroup(<RetainTuningNode>[a], 12, 1.4);
    expect(a.fontSize, 9.01);
    expect(a.lineRatio, 1.234);
    final b = _node('b', boxW: 100, boxH: 100);
    retainApplyGroup(<RetainTuningNode>[b], 12.346, 1.4567);
    expect(b.fontSize, 12.35);
    expect(b.lineRatio, 1.457);
  });

  test('2) tuneNodes 初始回退：先减 lineRatio，减到 min 后才减 fontSize', () {
    final a = _node(
      'a',
      boxW: 100,
      boxH: 60,
      baseFont: 10,
      baseRatio: 1.12,
      lines: 6,
    );
    final res = retainTuneNodes(
      <RetainTuningNode>[a],
      const RetainTuningOptions(),
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(a.lineRatio, closeTo(1.0, 1e-9));
    expect(a.fontSize, 10);
    expect(res.stopReason, 'filled');

    final b = _node(
      'b',
      boxW: 100,
      boxH: 50,
      baseFont: 10,
      baseRatio: 1.0,
      lines: 6,
    );
    retainTuneNodes(
      <RetainTuningNode>[b],
      const RetainTuningOptions(),
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(b.lineRatio, closeTo(1.0, 1e-9));
    expect(b.fontSize, closeTo(8.5, 1e-9));
  });

  test('3) stopWhenFilled 用 measureGroup.allReachedBand（bottomGap<=band）', () {
    final a = _node(
      'a',
      boxW: 100,
      boxH: 100,
      baseFont: 10,
      baseRatio: 1.12,
      lines: 8,
      pageHeight: 400,
    );
    final res = retainTuneNodes(
      <RetainTuningNode>[a],
      const RetainTuningOptions(stopWhenFilled: true),
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(res.stopReason, 'filled');
    expect(a.fontSize, closeTo(10.5, 1e-9));
  });

  test('4) continueUnderfilled：正文统一 min(font)+step 直到 fill>=target', () {
    final a = _node(
      'a',
      boxW: 100,
      boxH: 100,
      baseFont: 10,
      baseRatio: 1.12,
      lines: 6,
      body: true,
    );
    final b = _node(
      'b',
      boxW: 100,
      boxH: 100,
      baseFont: 10,
      baseRatio: 1.12,
      lines: 6,
      body: true,
      x0: 200,
    );
    retainContinueUnderfilled(
      <RetainTuningNode>[a, b],
      const RetainTuningOptions(),
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(a.fontSize, closeTo(13.0, 1e-9));
    expect(b.fontSize, closeTo(13.0, 1e-9));
  });

  test(
    '5) final-audit：首行越 top 先 +.025；body 到 minRatio 不再缩字号并 exhausted；非 body 缩到 4.8',
    () {
      RetainNodeGeometry buildTop(double f, double r) {
        final top = r >= 1.145 - 1e-9 ? 10.0 : 8.0;
        return RetainNodeGeometry(
          box: const RetainRect(0, 10, 100, 100),
          clientHeight: 90,
          contentHeight: 20,
          scrollHeight: 90,
          lines: const [],
          text: <RetainRect>[RetainRect(0, top, 50, top + 10)],
          band: <RetainRect>[RetainRect(0, top, 50, top + 10)],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        );
      }

      final t = RetainTuningNode(
        id: 'top',
        geometry: buildTop(10, 1.12),
        baseFont: 10,
        baseLineRatio: 1.12,
        relayout: buildTop,
      );
      final obs = RetainTuningNode(
        id: 'obs',
        geometry: RetainNodeGeometry(
          box: const RetainRect(0, 0, 100, 9),
          clientHeight: 9,
          contentHeight: 9,
          scrollHeight: 9,
          lines: const [],
          text: <RetainRect>[RetainRect(0, 0, 100, 9)],
          band: <RetainRect>[RetainRect(0, 0, 100, 9)],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        ),
        baseFont: 10,
        baseLineRatio: 1.0,
        lineRatio: 1.0,
      );
      final r1 = retainFinalAudit(
        <RetainTuningNode>[t, obs],
        pageWidth: 400,
        pageHeight: 400,
        strict: false, // 5a 只验「非 body 首行越 top 先 +.025」；strict 的 blocker 转移见测试 7
      );
      expect(t.lineRatio, closeTo(1.145, 1e-9));
      expect(r1.repairs, 1);
      expect(r1.exhausted, isEmpty);

      RetainNodeGeometry mk(List<double> b, List<double> tr) {
        final box = RetainRect(b[0], b[1], b[2], b[3]);
        final r = RetainRect(tr[0], tr[1], tr[2], tr[3]);
        return RetainNodeGeometry(
          box: box,
          clientHeight: box.bottom - box.top,
          contentHeight: r.bottom - box.top,
          scrollHeight: box.bottom - box.top,
          lines: const [],
          text: <RetainRect>[r],
          band: <RetainRect>[r],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        );
      }

      final x = RetainTuningNode(
        id: 'X',
        geometry: mk(<double>[0, 0, 100, 100], <double>[0, 10, 60, 20]),
        baseFont: 10,
        baseLineRatio: 1.02,
        lineRatio: 1.02,
        isBodyText: true,
        relayout: (f, r) =>
            mk(<double>[0, 0, 100, 100], <double>[0, 10, 60, 20]),
      );
      final y = RetainTuningNode(
        id: 'Y',
        geometry: mk(<double>[50, 0, 150, 100], <double>[40, 10, 80, 20]),
        baseFont: 10,
        baseLineRatio: 1.0,
        lineRatio: 1.0,
        relayout: (f, r) =>
            mk(<double>[50, 0, 150, 100], <double>[40, 10, 80, 20]),
      );
      final r2 = retainFinalAudit(
        <RetainTuningNode>[x, y],
        pageWidth: 400,
        pageHeight: 400,
      );
      expect(x.fontSize, 10);
      expect(x.lineRatio, closeTo(1.02, 1e-9));
      expect(r2.exhausted, contains('X'));
      expect(y.fontSize, closeTo(4.8, 1e-9));
      expect(r2.exhausted, contains('Y'));
    },
  );
  test('6) final-audit：单节点修复上限 192 → exhausted', () {
    RetainNodeGeometry build(double f, double r) => RetainNodeGeometry(
      box: const RetainRect(0, 10, 100, 100),
      clientHeight: 90,
      contentHeight: 20,
      scrollHeight: 90,
      lines: const [],
      text: <RetainRect>[RetainRect(0, 8, 50, 18)],
      band: <RetainRect>[RetainRect(0, 8, 50, 18)],
      visual: const [],
      bandBottomInset: 0,
      insets: const RetainInsets(0, 0),
    );
    late RetainTuningNode t;
    t = RetainTuningNode(
      id: 'cap',
      geometry: build(10, 1.12),
      baseFont: 10,
      baseLineRatio: 1.12,
      // 模拟几何不稳定：每次 relayout 都把 lineRatio 复位到 1.12，首行越顶永不消失 → 触发 192 上限。
      relayout: (f, r) {
        t.lineRatio = 1.12;
        return build(f, 1.12);
      },
    );
    final obs = RetainTuningNode(
      id: 'obs',
      geometry: RetainNodeGeometry(
        box: const RetainRect(0, 0, 100, 9),
        clientHeight: 9,
        contentHeight: 9,
        scrollHeight: 9,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 0, 100, 9)],
        band: <RetainRect>[RetainRect(0, 0, 100, 9)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      ),
      baseFont: 4.8,
      baseLineRatio: 0.98,
      lineRatio: 0.98,
    );
    // obs 在上方：若 obs 进候选会触发 strict 责任转移 → 用 barrierPool 只作屏障、候选只 [t]，纯测 192。
    final r = retainFinalAudit(
      <RetainTuningNode>[t],
      pageWidth: 400,
      pageHeight: 400,
      barrierPool: <RetainTuningNode>[t, obs],
    );
    expect(r.exhausted, contains('cap'));
    // attempts 口径（含触发 guard 的那一次，与 repairCounts 同口径）：192 次修复 + 第 193 次触发 guard。
    expect(r.repairsByNode['cap'], kFinalAuditMaxRepairsPerNode + 1);
    expect(r.fitLabels['cap'], kFitLabelGuard);
  });

  test('7) strict blocker 责任转移：下方源首行撞到上方 blocker → 修 blocker，源不动', () {
    RetainNodeGeometry buildAbove(double f, double r) {
      final h = 10.0 * r;
      return RetainNodeGeometry(
        box: const RetainRect(0, 0, 100, 100),
        clientHeight: 100,
        contentHeight: h,
        scrollHeight: 100,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 0, 50, h)],
        band: <RetainRect>[RetainRect(0, 0, 50, h)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
    }

    final obs = RetainTuningNode(
      id: 'above',
      geometry: buildAbove(10, 1.12),
      baseFont: 10,
      baseLineRatio: 1.12,
      relayout: buildAbove,
    );
    final t = RetainTuningNode(
      id: 't',
      geometry: RetainNodeGeometry(
        box: const RetainRect(0, 10, 100, 100),
        clientHeight: 90,
        contentHeight: 10,
        scrollHeight: 90,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 10, 50, 20)],
        band: <RetainRect>[RetainRect(0, 10, 50, 20)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      ),
      baseFont: 10,
      baseLineRatio: 1.12,
      relayout: (f, r) => RetainNodeGeometry(
        box: const RetainRect(0, 10, 100, 100),
        clientHeight: 90,
        contentHeight: 10,
        scrollHeight: 90,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 10, 50, 20)],
        band: <RetainRect>[RetainRect(0, 10, 50, 20)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      ),
    );
    final r = retainFinalAudit(
      <RetainTuningNode>[t, obs],
      pageWidth: 400,
      pageHeight: 400,
    );
    expect(obs.lineRatio, lessThan(1.12)); // blocker 被修
    expect(t.lineRatio, closeTo(1.12, 1e-9)); // 源未动
    expect(r.repairsByNode.containsKey('t'), isFalse);
    expect(r.repairsByNode['above'], greaterThan(0));
  });

  test(
    '8) capBodyNodes 逐节点：松节点无 cap，紧节点 lineRatioCap≈1.0；fontCap 走 tick 到 8.0',
    () {
      final loose = _node(
        'loose',
        boxW: 200,
        boxH: 400,
        baseFont: 10,
        baseRatio: 1.12,
        lines: 4,
      );
      final tight = _node(
        'tight',
        boxW: 200,
        boxH: 50,
        baseFont: 10,
        baseRatio: 1.12,
        lines: 4,
      );
      retainCapBodyNodes(
        <RetainTuningNode>[loose, tight],
        minFont: 5.5,
        maxFont: 13,
        step: 0.5,
        minLineRatio: 1.0,
      );
      expect(loose.lineRatioCap, isNull);
      expect(loose.fontCap, isNull);
      expect(tight.lineRatioCap, isNotNull);
      expect(tight.lineRatioCap!, closeTo(1.0, 0.011));
      expect(tight.fontCap, isNull);
      expect(tight.fontSize, 10); // 恢复原 style
      expect(tight.lineRatio, closeTo(1.12, 1e-9));

      final tight2 = _node(
        'tight2',
        boxW: 200,
        boxH: 30,
        baseFont: 10,
        baseRatio: 1.0,
        lines: 4,
      );
      retainCapBodyNodes(
        <RetainTuningNode>[tight2],
        minFont: 5.5,
        maxFont: 13,
        step: 0.5,
        minLineRatio: 1.0,
      );
      expect(tight2.lineRatioCap, closeTo(1.0, 1e-9));
      expect(tight2.fontCap, closeTo(8.0, 1e-9));
    },
  );

  test('9) continueUnderfilled 外层重算整组：A 恢复后同一字号下 B 也被降 lineRatio（不先涨字号）', () {
    RetainNodeGeometry mkGeo(double x0, double f, double r) {
      final h = f * r * 1.2;
      return RetainNodeGeometry(
        box: RetainRect(x0, 0, x0 + 100, 100),
        clientHeight: 100,
        contentHeight: h,
        scrollHeight: 100,
        lines: const [],
        text: <RetainRect>[RetainRect(x0, 0, x0 + 50, h)],
        band: <RetainRect>[RetainRect(x0, 0, x0 + 50, h)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
    }

    RetainNodeGeometry obstacle(double x0) => RetainNodeGeometry(
      box: RetainRect(x0, 0, x0 + 100, 100),
      clientHeight: 100,
      contentHeight: 13.5,
      scrollHeight: 100,
      lines: const [],
      // 障碍带在 y=13.5..17：只有 ink 高度 >13.5 才碰（0..13.5 会与任何 ink 永久相交）。
      text: <RetainRect>[RetainRect(x0 + 10, 13.5, x0 + 40, 17)],
      band: <RetainRect>[RetainRect(x0 + 10, 13.5, x0 + 40, 17)],
      visual: const [],
      bandBottomInset: 0,
      insets: const RetainInsets(0, 0),
    );

    final a = RetainTuningNode(
      id: 'A',
      geometry: mkGeo(0, 10, 1.12),
      baseFont: 10,
      baseLineRatio: 1.12,
      isBodyText: true,
      relayout: (f, r) => mkGeo(0, f, r),
    );
    final b = RetainTuningNode(
      id: 'B',
      geometry: mkGeo(200, 10, 1.12),
      baseFont: 10,
      baseLineRatio: 1.12,
      isBodyText: true,
      relayout: (f, r) => mkGeo(200, f, r),
    );
    final oa = RetainTuningNode(
      id: 'OA',
      geometry: obstacle(0),
      baseFont: 4.8,
      baseLineRatio: 0.98,
      lineRatio: 0.98,
    );
    final ob = RetainTuningNode(
      id: 'OB',
      geometry: obstacle(200),
      baseFont: 4.8,
      baseLineRatio: 0.98,
      lineRatio: 0.98,
    );
    retainContinueUnderfilled(
      <RetainTuningNode>[a, b],
      const RetainTuningOptions(maxFont: 10.5, step: 0.5, lineStep: 0.04),
      pageWidth: 400,
      pageHeight: 400,
      pageNodes: <RetainTuningNode>[a, b, oa, ob],
    );
    expect(a.fontSize, closeTo(10.5, 1e-9));
    expect(b.fontSize, closeTo(10.5, 1e-9));
    expect(a.lineRatio, closeTo(1.04, 1e-9));
    expect(b.lineRatio, closeTo(1.04, 1e-9)); // 旧逻辑（内层后不重算整组）会让 B 停留 1.12
  });

  test(
    '10) final-audit selector（strict 含非 formula 有字 block；非 strict 只 streams）+ fitLabel',
    () {
      RetainNodeGeometry geo({bool text = true}) => RetainNodeGeometry(
        box: const RetainRect(0, 0, 100, 100),
        clientHeight: 100,
        contentHeight: 10,
        scrollHeight: 100,
        lines: const [],
        text: text
            ? <RetainRect>[RetainRect(0, 0, 50, 10)]
            : const <RetainRect>[],
        band: text
            ? <RetainRect>[RetainRect(0, 0, 50, 10)]
            : const <RetainRect>[],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
      RetainTuningNode n(
        String id, {
        String kind = '',
        String flow = '',
        bool formula = false,
        bool text = true,
      }) => RetainTuningNode(
        id: id,
        geometry: geo(text: text),
        baseFont: 10,
        baseLineRatio: 1.12,
        kind: kind,
        flowKind: flow,
        isFormula: formula,
      );
      final all = <RetainTuningNode>[
        n('s1', kind: 'stream', flow: 'text'),
        n('s2', kind: 'stream', flow: 'ref_text'),
        n('s3', kind: 'stream', flow: 'title'),
        n('b1', kind: 'block', formula: false),
        n('b2', kind: 'block', formula: true),
        n('b3', kind: 'block', formula: false, text: false),
      ];
      expect(
        retainFinalAuditCandidates(all, strict: true).map((x) => x.id).toList(),
        <String>['s1', 's2', 'b1'],
      );
      expect(
        retainFinalAuditCandidates(
          all,
          strict: false,
        ).map((x) => x.id).toList(),
        <String>['s1', 's2'],
      );

      // fitLabel：guard 与 backoff
      RetainNodeGeometry build(double f, double r) => RetainNodeGeometry(
        box: const RetainRect(0, 10, 100, 40),
        clientHeight: 30,
        contentHeight: 20,
        scrollHeight: 30,
        lines: const [],
        text: <RetainRect>[
          RetainRect(0, r >= 1.4 ? 10 : 8, 50, r >= 1.4 ? 20 : 18),
        ],
        band: <RetainRect>[
          RetainRect(0, r >= 1.4 ? 10 : 8, 50, r >= 1.4 ? 20 : 18),
        ],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
      final t = RetainTuningNode(
        id: 'lbl',
        geometry: build(10, 1.12),
        baseFont: 10,
        baseLineRatio: 1.12,
        relayout: build,
      );
      final obs = RetainTuningNode(
        id: 'obs',
        geometry: RetainNodeGeometry(
          box: const RetainRect(0, 0, 100, 9),
          clientHeight: 9,
          contentHeight: 9,
          scrollHeight: 9,
          lines: const [],
          text: <RetainRect>[RetainRect(0, 0, 100, 9)],
          band: <RetainRect>[RetainRect(0, 0, 100, 9)],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        ),
        baseFont: 10,
        baseLineRatio: 1.12,
      );
      final r = retainFinalAudit(
        <RetainTuningNode>[t, obs],
        pageWidth: 400,
        pageHeight: 400,
        strict: false,
      );
      expect(r.fitLabels['lbl'], kFitLabelBackoff);
      expect(t.fit.fitLabel, kFitLabelBackoff);
    },
  );

  test('11) final-audit 继承正文 font-first：撞首行时先降字号，不先加行距', () {
    RetainNodeGeometry build(double f, double r) {
      // font > 9.9 时 ink 顶到 box 上方（越 top-1）；降到 9.75 后 ink 回盒内 → 不再碰撞。
      final top = f > 9.9 ? 8.0 : 10.0;
      return RetainNodeGeometry(
        box: const RetainRect(0, 10, 100, 100),
        clientHeight: 90,
        contentHeight: 20,
        scrollHeight: 90,
        lines: const [],
        text: <RetainRect>[RetainRect(0, top, 50, top + 10)],
        band: <RetainRect>[RetainRect(0, top, 50, top + 10)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
    }

    final t = RetainTuningNode(
      id: 'inh',
      geometry: build(10, 1.12),
      baseFont: 10,
      baseLineRatio: 1.12,
      styleKind: 'body_text',
      isBodyText: true,
      bodyInherited: true,
      relayout: build,
    );
    final obs = RetainTuningNode(
      id: 'obs',
      geometry: RetainNodeGeometry(
        box: const RetainRect(0, 0, 100, 9),
        clientHeight: 9,
        contentHeight: 9,
        scrollHeight: 9,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 0, 100, 9)],
        band: <RetainRect>[RetainRect(0, 0, 100, 9)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      ),
      baseFont: 4.8,
      baseLineRatio: 0.98,
      lineRatio: 0.98,
    );
    final r = retainFinalAudit(
      <RetainTuningNode>[t, obs],
      pageWidth: 400,
      pageHeight: 400,
      strict: false,
    );
    expect(t.fontSize, closeTo(9.75, 1e-9)); // font 先降 .25
    expect(t.lineRatio, closeTo(1.12, 1e-9)); // 行距未动
    expect(r.repairsByNode['inh'], 1);
    expect(r.fitLabels['inh'], kFitLabelBackoff);
  });

  test(
    '12) final-audit guard 来自上方 blocker 时 scanIndex 前进（当前 candidate 被跳过）',
    () {
      RetainNodeGeometry aboveGeo(double f, double r) => RetainNodeGeometry(
        box: const RetainRect(0, 0, 100, 100),
        clientHeight: 100,
        contentHeight: 11.2,
        scrollHeight: 100,
        lines: const [],
        text: <RetainRect>[RetainRect(0, 0, 100, 11.2)],
        band: <RetainRect>[RetainRect(0, 0, 100, 11.2)],
        visual: const [],
        bandBottomInset: 0,
        insets: const RetainInsets(0, 0),
      );
      late RetainTuningNode above;
      above = RetainTuningNode(
        id: 'above',
        geometry: aboveGeo(10, 1.12),
        baseFont: 10,
        baseLineRatio: 1.12,
        relayout: (f, r) {
          above.lineRatio = 1.12; // 不稳定几何：首行越顶/碰撞永不消失 → 触发 192 guard
          return aboveGeo(f, 1.12);
        },
      );
      final t = RetainTuningNode(
        id: 't',
        geometry: RetainNodeGeometry(
          box: const RetainRect(0, 10, 100, 100),
          clientHeight: 90,
          contentHeight: 10,
          scrollHeight: 90,
          lines: const [],
          text: <RetainRect>[RetainRect(0, 10, 50, 20)],
          band: <RetainRect>[RetainRect(0, 10, 50, 20)],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        ),
        baseFont: 10,
        baseLineRatio: 1.12,
        relayout: (f, r) => RetainNodeGeometry(
          box: const RetainRect(0, 10, 100, 100),
          clientHeight: 90,
          contentHeight: 10,
          scrollHeight: 90,
          lines: const [],
          text: <RetainRect>[RetainRect(0, 10, 50, 20)],
          band: <RetainRect>[RetainRect(0, 10, 50, 20)],
          visual: const [],
          bandBottomInset: 0,
          insets: const RetainInsets(0, 0),
        ),
      );
      final r = retainFinalAudit(
        <RetainTuningNode>[t, above],
        pageWidth: 400,
        pageHeight: 400,
      );
      expect(r.exhausted, contains('above'));
      expect(
        r.repairsByNode['above'],
        kFinalAuditMaxRepairsPerNode + 1,
      ); // attempts 口径含触发 guard 的一次
      expect(r.fitLabels['above'], kFitLabelGuard);
      expect(
        r.repairsByNode.containsKey('t'),
        isFalse,
      ); // guard 后 scanIndex 前进 → 跳过当前 candidate
    },
  );
}
