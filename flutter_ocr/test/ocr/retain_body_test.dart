import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_body.dart';
import 'package:flutter_ocr/ocr/translate/retain_collision.dart';
import 'package:flutter_ocr/ocr/translate/retain_typography.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';

class _FakeHost implements RetainBodyHost {
  _FakeHost(this.nodes, {this.natural = 0});
  final List<RetainBodyNode> nodes;
  final Map<String, RetainRect> baseBox = <String, RetainRect>{};
  final double natural;

  RetainRect boxOf(RetainBodyNode n) {
    final RetainRect b = baseBox[n.id]!;
    final double w = n.styleWidth ?? (b.right - b.left);
    return RetainRect(b.left, b.top, b.left + w, b.bottom);
  }

  @override
  RetainNodeGeometry geometryOf(RetainBodyNode node) {
    final RetainRect b = boxOf(node);
    final double h = b.bottom - b.top;
    return RetainNodeGeometry(
      box: b,
      clientHeight: h,
      contentHeight: h,
      scrollHeight: h,
      lines: const [],
      text: const [],
      band: const [],
      visual: const [],
      bandBottomInset: 0,
      insets: const RetainInsets(0, 0),
    );
  }

  @override
  void applyStyle(RetainBodyNode node, double fontSize, double lineRatio) {
    node.styleFontSize = fontSize;
    node.styleLineRatio = lineRatio;
  }

  @override
  bool passes(RetainBodyNode node) => passesHook?.call(node) ?? true;

  @override
  bool passesAt(RetainBodyNode node, double fontSize, double lineRatio) =>
      passesAtHook?.call(node, fontSize, lineRatio) ?? true;

  @override
  RetainTextBandMetrics measureTextBandOf(RetainBodyNode node) =>
      const RetainTextBandMetrics(firstTop: 0, lastBottom: 0, hasText: false);

  @override
  bool get requireBand => false;

  @override
  double get capHeight => 0.729;

  @override
  List<RetainBodyNode> allNodes() => nodes;

  @override
  List<RetainBodyNode> pageNodesOf(RetainBodyNode node) => nodes;

  @override
  ({double width, double height}) pageSizeOf(RetainBodyNode node) =>
      (width: 600, height: 800);

  @override
  double naturalWidth(RetainBodyNode node, double fontSize) => natural;

  @override
  void setStyleWidth(RetainBodyNode node, double width) {
    node.styleWidth = (width * 1000).roundToDouble() / 1000;
  }

  @override
  void invalidate(RetainBodyNode node) {}

  RetainCollisionHit? Function(RetainBodyNode)? collisionHook;
  bool Function(RetainBodyNode)? passesHook;
  bool Function(RetainBodyNode, double, double)? passesAtHook;

  @override
  RetainCollisionHit? collisionOf(RetainBodyNode node) =>
      collisionHook?.call(node);

  @override
  List<RetainRect> renderedRectsOf(RetainBodyNode node) {
    final RetainNodeGeometry g = geometryOf(node);
    if (g.text.isNotEmpty) return g.text;
    if (g.visual.isNotEmpty) return g.visual;
    return <RetainRect>[g.box];
  }

  @override
  RetainBodyNode? nodeById(String id) {
    for (final RetainBodyNode n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  double naturalWidthOf(String text, double fontSize) =>
      text.runes.length * fontSize;
}

void _prepareTests() {
  group('RetainBodyPass.prepare', () {
    test(
      'widenShortLines：单行 title 译文更宽 → 按 widen-policy 右扩；blendBodySeeds/seedLeading/topGaps',
      () {
        final title = RetainBodyNode(
          id: 't',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 8,
          originalLines: 'single',
          sourceText: 'Title',
          translatedText: '标题测试短句',
          paragraphs: const <RetainParagraphContent>[
            RetainParagraphContent(
              runs: <RetainTextRun>[RetainTextRun.text('标题')],
              prepared: true,
            ),
          ],
        );
        final head = RetainBodyNode(
          id: 'h',
          kind: 'block',
          type: 'title',
          baseFont: 10,
        );
        final obs = RetainBodyNode(
          id: 'obs',
          kind: 'block',
          type: 'image',
          opaque: true,
        );
        final a = RetainBodyNode(
          id: 'a',
          baseFont: 10,
          styleKind: 'body_text',
          flowKind: 'text',
          sourceItems: const <RetainSourceItem>[
            RetainSourceItem(originalLineCount: 2),
          ],
        );
        final b = RetainBodyNode(
          id: 'b',
          baseFont: 10,
          styleKind: 'body_text',
          flowKind: 'text',
          sourceItems: const <RetainSourceItem>[
            RetainSourceItem(originalLineCount: 3),
          ],
        );
        final host =
            _FakeHost(<RetainBodyNode>[title, head, obs, a, b], natural: 120)
              ..baseBox['t'] = const RetainRect(50, 60, 150, 72)
              ..baseBox['h'] = const RetainRect(50, 40, 300, 60)
              ..baseBox['obs'] = const RetainRect(50, 50, 350, 99)
              ..baseBox['a'] = const RetainRect(50, 100, 350, 124)
              ..baseBox['b'] = const RetainRect(50, 127, 350, 160);
        final widened = <Map<String, Object?>>[];
        final pass = RetainBodyPass(
          host,
          onWiden: (List<Map<String, Object?>> w) => widened.addAll(w),
        );
        pass.prepare();

        // widen：need = naturalWidth 120 + padding(stream 2+4)=126；wanted=50+126*1.02=178.52
        expect(title.styleWidth, closeTo(128.52, 1e-9));
        expect(widened, hasLength(1));
        expect(widened.first['id'], 't');
        expect(widened.first['need'], closeTo(176, 1e-9));

        // topGaps：a 上方 obs bottom=99 → gap=1 <3 → floor=INK_CLEARANCE-gap=0.05-1=-0.95
        expect(a.retainInkFloor, closeTo(-0.95, 1e-9));
        expect(b.retainInkFloor, isNull);

        // blendBodySeeds：pitch a=(24-11.5)/1=12.5, b=(33-11.5)/2=10.75；pagePitch=percentile(...,.42)=10.75
        // a: scale=clamp(12.5/10.75,.97,1.03)=1.03 → 10*1.03*.86+10*.14=10.258 → 10.26
        // b: scale=1 → 10.0
        expect(a.baseFont, closeTo(10.26, 1e-9));
        expect(b.baseFont, closeTo(10.0, 1e-9));

        // seedLeading(a)：fact.seed=10.26, pitch=(24-1.15*10.26)/1=12.201
        final la = bodyLeadingEm(fontSize: 10.26, sourcePitch: 12.201);
        expect(a.retainLeadingEm, la);
        expect(a.styleFontSize, 10.26);
        expect(a.styleLineRatio, retainRatioFor(la, capHeight: 0.729));

        // seedLeading(title nonbody)：nonBodyLeadingEm(fs 8, pitch 0) = .47 → ratio=1.199
        expect(title.baseLineRatio, 1.199);
        expect(title.styleLineRatio, 1.199);
      },
    );
    test(
      'scheduleNonBody faithful：title 走 fitTranslatedBlockMetrics；setStyle + retainUnsettled + decisions',
      () {
        final title = RetainBodyNode(
          id: 't',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 8,
          originalLines: 'single',
          sourceText: 'Title',
          translatedText: '标题测试短句',
          paragraphs: const <RetainParagraphContent>[
            RetainParagraphContent(
              runs: <RetainTextRun>[RetainTextRun.text('标题')],
              prepared: true,
            ),
          ],
        );
        final head = RetainBodyNode(
          id: 'h',
          kind: 'block',
          type: 'title',
          baseFont: 10,
        );
        final host = _FakeHost(<RetainBodyNode>[title, head], natural: 120)
          ..baseBox['t'] = const RetainRect(50, 60, 150, 72)
          ..baseBox['h'] = const RetainRect(50, 40, 300, 60);
        final pass = RetainBodyPass(host);
        pass.prepare();
        expect(title.styleWidth, closeTo(128.52, 1e-9));
        pass.scheduleNonBody();

        final fact = pass.factsOf(title);
        const double leadingEm = 0.47;
        final double pageArea = 600.0 * 800.0;
        final double ratio = fact.width * fact.height / pageArea;
        final double seedStep = math.max(8 * 1.02, 8 * (1 + leadingEm));
        final double layoutDensity = layoutDensityRatio(
          width: fact.width,
          height: fact.height,
          text: title.translatedText,
          fontSize: 8,
          lineStep: seedStep,
        );
        final double densityRatio = translationDensityRatio(
          title.sourceText,
          title.translatedText,
        );
        final bool ds = denseSmallBox(
          densityRatio: densityRatio,
          layoutDensity: layoutDensity,
          pageBoxAreaRatio: ratio,
        );
        final bool hds = heavyDenseSmallBox(
          densityRatio: densityRatio,
          layoutDensity: layoutDensity,
          pageBoxAreaRatio: ratio,
        );
        final decided = fitTranslatedBlockMetrics(
          isBody: false,
          fontSize: 8,
          leadingEm: leadingEm,
          pageBodyFont: 0,
          width: fact.width,
          height: fact.height,
          visualLines: math.max(1, fact.sourceLines),
          sourceText: title.sourceText,
          translatedText: title.translatedText,
          denseSmall: ds,
          heavyDenseSmall: hds,
        );
        expect(ds, isTrue);
        expect(hds, isTrue);
        expect(title.styleFontSize, decided.font);
        expect(title.styleLineRatio, retainRatioFor(decided.leadingEm));
        expect(title.retainUnsettled, isTrue);
        expect(pass.nonBodyDecisions['t'], isNotNull);
        expect(pass.nonBodyDecisions['t']!.why, decided.why);
        expect(pass.nonBodyDecisions['t']!.denseSmall, isTrue);
        expect(pass.nonBodyDecisions['t']!.heavyDenseSmall, isTrue);
        expect(pass.nonBodyDecisions['t']!.seedAdjusted, 8);
        expect(pass.nonBodyDecisions.containsKey('h'), isFalse);
      },
    );

    test(
      'scheduleNonBody 非 faithful：decided = {font: fact.seed, leadingEm: leadingOf(node)}',
      () {
        final n = RetainBodyNode(
          id: 'n',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 8,
          sourceText: 'x',
          translatedText: '中文',
        );
        final host = _FakeHost(<RetainBodyNode>[n])
          ..baseBox['n'] = const RetainRect(50, 60, 200, 80);
        final pass = RetainBodyPass(host, retainFaithfulSchedule: false);
        pass.prepare();
        pass.scheduleNonBody();
        final fact = pass.factsOf(n);
        final double lead = pass.leadingOf(n);
        expect(pass.nonBodyDecisions['n']!.font, fact.seed);
        expect(pass.nonBodyDecisions['n']!.leadingEm, lead);
        expect(n.styleFontSize, fact.seed);
        expect(n.styleLineRatio, retainRatioFor(lead));
        expect(n.retainUnsettled, isTrue);
      },
    );

    test('annotationRole：footnote/caption 小写匹配；其他空', () {
      final host = _FakeHost(<RetainBodyNode>[]);
      final pass = RetainBodyPass(host);
      RetainBodyNode n({String type = '', String blockKind = ''}) =>
          RetainBodyNode(id: 'x', type: type, blockKind: blockKind);
      expect(pass.annotationRole(n(type: 'Table_Caption')), 'caption');
      expect(pass.annotationRole(n(blockKind: 'page_footnote')), 'footnote');
      expect(pass.annotationRole(n(type: 'text')), '');
      expect(
        pass.annotationRole(n(type: 'footnote', blockKind: 'caption')),
        'footnote',
      );
    });

    test(
      'unifyAnnotations：caption 两个 → annotationTarget/UnifiedFont/CappedFont + decisions.font',
      () {
        final b1 = RetainBodyNode(
          id: 'b1',
          baseFont: 10.4,
          styleKind: 'body_text',
          flowKind: 'text',
        );
        final b2 = RetainBodyNode(
          id: 'b2',
          baseFont: 10.4,
          styleKind: 'body_text',
          flowKind: 'text',
        );
        final c1 = RetainBodyNode(
          id: 'c1',
          type: 'table_caption',
          baseFont: 9.5,
          styleKind: 'table_caption',
          flowKind: 'caption',
          sourceText: 's',
          translatedText: '中文图题',
        );
        final c2 = RetainBodyNode(
          id: 'c2',
          type: 'table_caption',
          baseFont: 9.5,
          styleKind: 'table_caption',
          flowKind: 'caption',
          sourceText: 's',
          translatedText: '中文图题',
        );
        final host = _FakeHost(<RetainBodyNode>[b1, b2, c1, c2]);
        for (final n in <RetainBodyNode>[b1, b2, c1, c2]) {
          host.baseBox[n.id] = const RetainRect(50, 100, 350, 140);
        }
        final pass = RetainBodyPass(host);
        pass.scheduleNonBody();
        final fontsBefore = <double>[
          c1.layoutControlFontSize,
          c2.layoutControlFontSize,
        ];
        final target = annotationTarget(fontsBefore, 'caption', 10.4);
        final unified = annotationUnifiedFont(
          fontsBefore[0],
          target,
          'caption',
        );
        final capped = annotationCappedFont(unified, 'caption', 10.4);
        pass.unifyAnnotations();
        expect(capped, lessThanOrEqualTo(9.15)); // round2(10.4*.88)
        expect(c1.styleFontSize, capped);
        expect(c2.styleFontSize, capped);
        expect(pass.nonBodyDecisions['c1']!.font, capped);
        expect(pass.nonBodyDecisions['c2']!.font, capped);
        expect(pass.annotationFollow.containsKey('caption'), isFalse);
      },
    );

    test(
      'unifyAnnotations：footnote 有 bodySourceTextFont → followSourceSizes（wholeRole）',
      () {
        final b1 = RetainBodyNode(
          id: 'b1',
          baseFont: 10.4,
          styleKind: 'body_text',
          flowKind: 'text',
        );
        final f1 = RetainBodyNode(
          id: 'f1',
          type: 'footnote',
          baseFont: 9,
          styleKind: 'footnote',
          flowKind: 'footnote',
          sourceFontSize: 8,
          sourceText: 's',
          translatedText: '中文脚注',
        );
        final f2 = RetainBodyNode(
          id: 'f2',
          type: 'footnote',
          baseFont: 9,
          styleKind: 'footnote',
          flowKind: 'footnote',
          sourceFontSize: 0,
          sourceText: 's',
          translatedText: '中文脚注',
        );
        final host = _FakeHost(<RetainBodyNode>[b1, f1, f2]);
        for (final n in <RetainBodyNode>[b1, f1, f2]) {
          host.baseBox[n.id] = const RetainRect(50, 100, 350, 140);
        }
        final pass = RetainBodyPass(host, bodySourceTextFont: 10);
        pass.scheduleNonBody();
        pass.unifyAnnotations();
        final follow = pass.annotationFollow['footnote'];
        expect(follow, isNotNull);
        expect(follow!.source, 8);
        expect(follow.target, 8.32); // round2(8 * clamp(10.4/10,.8,1.4)=1.04)
        expect(follow.scale, 1.04);
        expect(follow.nodes, 2);
        expect(f1.styleFontSize, 8.32);
        expect(f2.styleFontSize, 8.32);
        expect(pass.nonBodyDecisions['f1']!.font, 8.32);
        expect(pass.nonBodyDecisions['f2']!.font, 8.32);
      },
    );

    test(
      'repairToPass leading-first：tight 可行时二分最大 k → setStyle(font, tight+lo*.01)',
      () {
        final n = RetainBodyNode(
          id: 'n',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 10,
        );
        final host = _FakeHost(<RetainBodyNode>[n])
          ..baseBox['n'] = const RetainRect(50, 100, 350, 140);
        host.passesHook = (RetainBodyNode node) => false;
        host.passesAtHook = (RetainBodyNode node, double f, double r) =>
            r >= 1.00 - 1e-9;
        final pass = RetainBodyPass(host);
        // ratio=1.20, leadingEm=.471, minLeadingEm=.44 → tight=ratioFor(.44)=1.169
        pass.repairToPass(n, 10, 1.20, 0.471, 0.44);
        // steps=round((1.20-1.169)/.01)=3；lo=2 → 1.169+.02=1.189
        expect(n.styleFontSize, 10);
        expect(n.styleLineRatio, closeTo(1.189, 1e-9));
        expect(n.fitLabel, '');
      },
    );

    test(
      'repairToPass floor 失败：yield 不可行 → font=4.8, fitLabel=RETAIN block fit at floor',
      () {
        final n = RetainBodyNode(
          id: 'n',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 10,
        );
        final host = _FakeHost(<RetainBodyNode>[n])
          ..baseBox['n'] = const RetainRect(50, 100, 350, 140);
        host.passesHook = (RetainBodyNode node) => false;
        host.passesAtHook = (RetainBodyNode node, double f, double r) => false;
        host.collisionHook = (RetainBodyNode node) => null;
        final pass = RetainBodyPass(host);
        pass.repairToPass(n, 10, 1.20, 0.471, 0.26);
        expect(n.styleFontSize, 4.8);
        expect(n.styleLineRatio, closeTo(0.989, 1e-9));
        expect(n.fitLabel, 'RETAIN block fit at floor');
      },
    );

    test(
      'repairNonBody：unifyAnnotations → 清 retainUnsettled → repairToPass(decided.font) → node.fit*；返回 null',
      () {
        final n = RetainBodyNode(
          id: 'n',
          kind: 'stream',
          styleKind: 'title',
          flowKind: 'title',
          baseFont: 8,
          sourceText: 'Title',
          translatedText: '中文标题',
        );
        final host = _FakeHost(<RetainBodyNode>[n])
          ..baseBox['n'] = const RetainRect(50, 60, 200, 80);
        final pass = RetainBodyPass(host);
        pass.prepare();
        pass.scheduleNonBody();
        expect(n.retainUnsettled, isTrue);
        final decided = pass.nonBodyDecisions['n']!;
        final result = pass.repairNonBody();
        expect(result, isNull);
        expect(n.retainUnsettled, isFalse);
        expect(n.fitPass, 'retain-non-body');
        expect(n.fitStopReason, decided.why);
        expect(n.fitLimiter, isFalse);
        expect(n.fitBlocker, '');
      },
    );

    test('lengthRatio：跳过 !prepared 段（原库 paragraph.prepared ? setWidth : 0）', () {
      final n = RetainBodyNode(
        id: 'n',
        kind: 'stream',
        styleKind: 'title',
        flowKind: 'title',
        baseFont: 10,
        paragraphs: const <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text('中文')],
            prepared: true,
          ),
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text('不统计')],
            prepared: false,
          ),
        ],
        sourceItems: const <RetainSourceItem>[RetainSourceItem(text: 'x')],
      );
      final host = _FakeHost(<RetainBodyNode>[n])
        ..baseBox['n'] = const RetainRect(50, 60, 200, 80);
      final pass = RetainBodyPass(host);
      final len = pass.lengthRatio(n);
      expect(len, isNotNull);
      // _FakeHost.naturalWidthOf = runes.length * fontSize → prepared '中文' = 2，source 'x' = 1 → rho 2.0（未 gate 会得 5/1）。
      expect(len!.rho, closeTo(2.0, 1e-9));
      expect(len.weight, closeTo(1.0, 1e-9));
    });
  });
}

void main() {
  _retainBodyBasics();
  _prepareTests();
}

void _retainBodyBasics() {
  test('常量对齐 retain-body.js:55-68', () {
    expect(kRetainCapHeight, 0.729);
    expect(kRetainFontStep, 0.05);
    expect(kRetainMinFont, 4.8);
    expect(kRetainYieldMinScale, 0.85);
    expect(kRetainInkClearance, 0.05);
    expect(kRetainNudgeMaxEm, 0.5);
    expect(kRetainLeadingFillStep, 0.01);
    expect(kRetainFollowScaleMin, 0.8);
    expect(kRetainFollowScaleMax, 1.4);
    expect(kRetainSameAsBodyPt, 0.1);
  });

  test('retainMedian：有限值过滤；奇偶', () {
    expect(retainMedian(<double>[3, 1, 2]), 2);
    expect(retainMedian(<double>[4, 1, 2, 3]), 2.5);
    expect(retainMedian(<double>[double.nan, 5, 7]), 6);
    expect(retainMedian(<double>[]), 0);
  });

  test('retainRatioFor：capHeight+leading 保留 3 位', () {
    expect(retainRatioFor(0.42), 1.149);
    expect(retainRatioFor(0.0), 0.729);
    expect(retainRatioFor(0.5), 1.229);
  });

  test('retainDeriveSourcePitch：given 优先；>=2 行推导；单行 0', () {
    expect(
      retainDeriveSourcePitch(height: 100, seed: 10, sourceLines: 3, given: 12),
      12,
    );
    expect(
      retainDeriveSourcePitch(height: 100, seed: 10, sourceLines: 3),
      closeTo((100 - 11.5) / 2, 1e-9),
    );
    expect(retainDeriveSourcePitch(height: 100, seed: 10, sourceLines: 1), 0);
    expect(retainDeriveSourcePitch(height: 5, seed: 10, sourceLines: 3), 0);
  });

  test('retainLargestPassing：全通过取 high 网格点；部分通过二分；high<=low 返回 low', () {
    expect(
      retainLargestPassing(4.8, 13.0, 0.05, (double v) => true),
      closeTo(13.0, 1e-9),
    );
    expect(
      retainLargestPassing(4.8, 13.0, 0.05, (double v) => v <= 10.0 + 1e-9),
      closeTo(10.0, 1e-9),
    );
    expect(retainLargestPassing(5.0, 5.0, 0.05, (double v) => true), 5.0);
    expect(
      retainLargestPassing(4.8, 13.0, 0.05, (double v) => v <= 4.8 + 1e-9),
      closeTo(4.8, 1e-9),
    );
  });

  test('isBodyNode / isNonBodyText 照原库判定', () {
    RetainBodyNode n({
      String kind = 'stream',
      String styleKind = '',
      String flowKind = '',
      String type = '',
      String layoutKind = '',
      bool toc = false,
      bool hasContent = false,
      bool opaque = false,
    }) => RetainBodyNode(
      id: 'n',
      kind: kind,
      styleKind: styleKind,
      flowKind: flowKind,
      type: type,
      layoutKind: layoutKind,
      toc: toc,
      hasContent: hasContent,
      opaque: opaque,
    );
    expect(
      retainIsBodyNode(n(styleKind: 'body_text', flowKind: 'text')),
      isTrue,
    );
    expect(
      retainIsBodyNode(n(styleKind: 'body_text', flowKind: 'ref_text')),
      isFalse,
    );
    expect(
      retainIsBodyNode(
        n(kind: 'block', styleKind: 'body_text', flowKind: 'text'),
      ),
      isFalse,
    );
    // 非正文 stream：!body && !toc
    expect(retainIsNonBodyText(n(styleKind: 'title')), isTrue);
    expect(retainIsNonBodyText(n(toc: true)), isFalse);
    // block：type!=title && layoutKind!=formula && content && !opaque
    expect(retainIsNonBodyText(n(kind: 'block', hasContent: true)), isTrue);
    expect(
      retainIsNonBodyText(n(kind: 'block', hasContent: true, type: 'title')),
      isFalse,
    );
    expect(
      retainIsNonBodyText(
        n(kind: 'block', hasContent: true, layoutKind: 'formula'),
      ),
      isFalse,
    );
    expect(
      retainIsNonBodyText(n(kind: 'block', hasContent: true, opaque: true)),
      isFalse,
    );
    expect(retainIsNonBodyText(n(kind: 'block', hasContent: false)), isFalse);
  });

  test(
    'retainBodyTokenCount / factsOf：sourceLines 来源、sourcePitch 推导、formulaDiscount',
    () {
      final node = RetainBodyNode(
        id: 'a',
        baseFont: 10,
        styleKind: 'body_text',
        flowKind: 'text',
        paragraphs: const <RetainParagraphContent>[
          RetainParagraphContent(
            runs: <RetainTextRun>[
              RetainTextRun.text('中文 abc'),
              RetainTextRun.math(r'\frac{a}{b}'),
            ],
          ),
          RetainParagraphContent(
            runs: <RetainTextRun>[RetainTextRun.text('x')],
          ),
        ],
        sourceItems: const <RetainSourceItem>[
          RetainSourceItem(id: 'i1', originalLineCount: 3),
          RetainSourceItem(id: 'i2', originalLineCount: 4),
        ],
      );
      final tc = retainBodyTokenCount(node);
      // '中文 abc' → 中, 文, 空格, abc = 4；math 记 1；第二段 'x' 记 1 → 6
      expect(tc.tokenCount, 6);
      expect(tc.formulas, <String>[r'\frac{a}{b}']);
      final f = retainBodyFactsOf(node, const RetainRect(50, 100, 350, 220));
      expect(f.width, 300);
      expect(f.height, 120);
      expect(f.sourceLines, 7);
      expect(f.seed, 10);
      expect(f.sourcePitch, closeTo((120 - 1.15 * 10) / (7 - 1), 1e-9));
      expect(
        f.formulaDiscount,
        formulaEstimateDiscount(6, <String>[r'\frac{a}{b}']),
      );

      final one = RetainBodyNode(
        id: 'b',
        baseFont: 10,
        sourceLinePitch: 12,
        sourceItems: const <RetainSourceItem>[
          RetainSourceItem(originalLineCount: 3),
        ],
      );
      expect(
        retainBodyFactsOf(one, const RetainRect(0, 0, 100, 80)).sourcePitch,
        12,
      );
      expect(
        retainBodyFactsOf(one, const RetainRect(0, 0, 100, 80)).sourceLines,
        3,
      );

      final noItems = RetainBodyNode(id: 'c', baseFont: 0, sourceLineCount: 5);
      final fn = retainBodyFactsOf(noItems, const RetainRect(0, 0, 100, 80));
      expect(fn.sourceLines, 5);
      expect(fn.seed, 8);
      expect(fn.formulaDiscount, 1.0);

      final seedLines = RetainBodyNode(
        id: 'd',
        baseFont: 10,
        originalLinesSeedLines: 4,
      );
      expect(
        retainBodyFactsOf(
          seedLines,
          const RetainRect(0, 0, 100, 80),
        ).sourceLines,
        4,
      );
    },
  );

  test('effectiveLineRatio：equationDense → 1.04；否则 style ?? base', () {
    final a = RetainBodyNode(
      id: 'a',
      baseLineRatio: 1.12,
      styleLineRatio: 1.25,
      equationDense: true,
    );
    expect(a.effectiveLineRatio, 1.04);
    final b = RetainBodyNode(
      id: 'b',
      baseLineRatio: 1.12,
      styleLineRatio: 1.25,
    );
    expect(b.effectiveLineRatio, 1.25);
    final c = RetainBodyNode(id: 'c', baseLineRatio: 1.06);
    expect(c.effectiveLineRatio, 1.06);
    expect(RetainBodyNode(id: 'd').layoutControlFontSize, 8.0);
    expect(
      RetainBodyNode(
        id: 'e',
        styleFontSize: 0,
        baseFont: 10,
      ).layoutControlFontSize,
      10.0,
    );
  });
}
