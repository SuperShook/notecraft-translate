import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart'
    show renderFontWidthPt;
import 'package:flutter_ocr/ocr/translate/translated_layout.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

TranslateBlock _blk({
  required String id,
  required String translated,
  required List<double> bboxPt,
  double? fontSizePt,
  BlockKind kind = BlockKind.text,
}) => TranslateBlock(
  id: id,
  page: 0,
  kind: kind,
  bboxPx: const <double>[0, 0, 1, 1],
  bboxPt: bboxPt,
  sourceText: translated,
  translatedText: translated,
  spanIds: const <String>[],
  fontSizePt: fontSizePt,
);

void main() {
  group('PaperBridge 禁则（行首/行尾）', () {
    test('行首禁则：句号不落行首，上一字带下去', () {
      // 10pt、宽 40：一二三四 = 40；。 放不下 → 把「四」一起带到下一行。
      final r = fitTextInto(
        text: '一二三四。五六',
        boxWidth: 40,
        boxHeight: 60,
        preferredFontSize: 10,
      );
      expect(r.fits, isTrue);
      expect(r.lines, <String>['一二三', '四。五六']);
      for (final ln in r.lines) {
        expect(ln.startsWith('。'), isFalse);
      }
    });

    test('行尾禁则：左括号不落行尾，带到下一行', () {
      final r = fitTextInto(
        text: '一二（三四）五',
        boxWidth: 30,
        boxHeight: 100,
        preferredFontSize: 10,
      );
      expect(r.fits, isTrue);
      expect(r.lines, <String>['一二', '（三', '四）五']);
      for (final ln in r.lines) {
        expect(ln.endsWith('（'), isFalse);
      }
    });
  });

  group('fitTextInto maxFontSize', () {
    test('maxFontSize 压低起始字号（碰撞回退用）', () {
      final r = fitTextInto(
        text: '中中中中',
        boxWidth: 200,
        boxHeight: 100,
        preferredFontSize: 12,
        maxFontSize: 9,
      );
      expect(r.fontSize, 9);
      expect(r.fits, isTrue);
    });
  });

  group('buildRenderPlan 页面级守卫', () {
    test('缩到地板还装不下 → 保留原文（不涂白不画），记入 skipped', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'b0',
            translated: '中' * 30,
            bboxPt: const <double>[0, 0, 100, 10],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts, isEmpty);
      expect(plan.whiteouts, isEmpty);
      expect(plan.skipped, <String>['b0']);
    });

    test('两个块框/ink 完全重叠 → C1：后块向下借空白（不缩字不跳过），两块都画且不重叠', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '中中中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts.map((t) => t.blockId).toSet(), <String>{'a', 'b'});
      expect(plan.skipped, isNot(contains('b')));
      final double baseA = plan.texts
          .firstWhere((t) => t.blockId == 'a')
          .baselineY;
      final double baseB = plan.texts
          .firstWhere((t) => t.blockId == 'b')
          .baselineY;
      expect(baseB, greaterThan(baseA));
      expect(
        plan.texts.firstWhere((t) => t.blockId == 'b').fontSize,
        closeTo(12.0, 0.01),
      );
    });

    test('块框重叠但 ink 不相交 → 两块都画（不按框框误杀）', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '中中中中',
            bboxPt: const <double>[0, 35, 100, 80],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts.map((t) => t.blockId).toSet(), <String>{'a', 'b'});
    });

    test('块间不重叠 → 两块都画', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '中中中中',
            bboxPt: const <double>[0, 60, 100, 100],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts.map((t) => t.blockId).toSet(), <String>{'a', 'b'});
      expect(plan.skipped, isEmpty);
    });
  });

  group('PaperBridge 细节（review 补测）', () {
    // 每字符 0.5em、空格 0.25em 的确定性度量
    double m(String s, double fs) =>
        s.runes.fold<double>(
          0,
          (double a, int r) => a + (r == 0x20 ? 0.25 : 0.5),
        ) *
        fs;

    test('西文词 + 句号：不可断词不拉行，句号悬挂，fits=true 且不缩字号', () {
      final r = fitTextInto(
        text: 'AlexNet。',
        boxWidth: 36,
        boxHeight: 40,
        preferredFontSize: 10,
        measureWidth: m,
      );
      expect(r.fits, isTrue);
      expect(r.fontSize, 10);
      expect(r.lines, <String>['AlexNet。']);
    });

    test('行边界遇空格：新行不以空格开头，行尾空格不进行宽', () {
      final r = fitTextInto(
        text: 'Hello world',
        boxWidth: 40,
        boxHeight: 40,
        preferredFontSize: 10,
        measureWidth: m,
      );
      expect(r.fits, isTrue);
      expect(r.lines, <String>['Hello', 'world']);
      for (final ln in r.lines) {
        expect(ln.startsWith(' '), isFalse);
        expect(ln.endsWith(' '), isFalse);
      }
    });
  });

  group('白涂 pad 与页面边界', () {
    test('白涂 pad 不越过邻块边界（不擦邻块原文）', () {
      // a 框 [0,0,100,40] fs12 → pad=3.6；邻块 b 在右 100 处（紧贴）。白涂右缘应收到 100。
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '',
            bboxPt: const <double>[100, 0, 200, 40],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts.map((t) => t.blockId).toList(), <String>['a']);
      expect(plan.whiteouts.single.bboxPt[2], closeTo(100.0, 1e-6));
    });

    test('页面边界：行框出页（pageWidth 太窄）→ 保留原文', () {
      final plan = buildRenderPlan(
        page: 0,
        pageWidth: 30,
        pageHeight: 100,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中' * 30,
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts, isEmpty);
      expect(plan.skipped, <String>['a']);
    });

    test('页面边界：白涂 clamp 到页内', () {
      final plan = buildRenderPlan(
        page: 0,
        pageWidth: 100,
        pageHeight: 100,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中',
            bboxPt: const <double>[0, 0, 100, 40],
            fontSizePt: 12,
          ),
        ],
      );
      final w = plan.whiteouts.single.bboxPt;
      expect(w[0], greaterThanOrEqualTo(0));
      expect(w[2], lessThanOrEqualTo(100));
    });
  });

  group('spaceMixed 与 closeGaps（PaperBridge）', () {
    test('spaceMixed：汉字↔[A-Za-z0-9] 与 %→汉字 之间补空格', () {
      expect(
        retainSpaceMixed('概率95%的Transformer模型'),
        '概率 95% 的 Transformer 模型',
      );
      expect(retainSpaceMixed('abc 中文 def'), 'abc 中文 def');
      expect(retainSpaceMixed('纯中文无变化。'), '纯中文无变化。');
    });

    test('closeGaps：短译文后段上拉（显式 opt-in），把留白均分到段距（最多一行）', () {
      final plan = buildRenderPlan(
        page: 0,
        closeGaps: true,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中',
            bboxPt: const <double>[0, 0, 200, 100],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '中中',
            bboxPt: const <double>[0, 120, 200, 220],
            fontSizePt: 12,
          ),
        ],
      );
      final bLines = plan.texts.where((t) => t.blockId == 'b').toList();
      expect(bLines, isNotEmpty);
      // 预期 b 顶=48.2（orig gap 20 + extra 15）→ 首行基线 48.2 + 0.8*12 = 57.8。
      expect(bLines.first.baselineY, closeTo(57.8, 0.05));
      final aLines = plan.texts.where((t) => t.blockId == 'a').toList();
      expect(aLines.first.baselineY, closeTo(9.6, 0.05));
    });

    test('closeGaps=false：不移动', () {
      final plan = buildRenderPlan(
        page: 0,
        closeGaps: false,
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            translated: '中中',
            bboxPt: const <double>[0, 0, 200, 100],
            fontSizePt: 12,
          ),
          _blk(
            id: 'b',
            translated: '中中',
            bboxPt: const <double>[0, 120, 200, 220],
            fontSizePt: 12,
          ),
        ],
      );
      final bLines = plan.texts.where((t) => t.blockId == 'b').toList();
      expect(bLines.first.baselineY, closeTo(120 + 9.6, 0.05));
    });

    test('成品量尺：ASCII 用 Helvetica 宽（比静态表宽），长数字行按真实宽度折进原框', () {
      const String digits = '11111111111111111111'; // 20 个
      // 静态表 20×0.5em=10em；Helvetica 20×0.556em=11.12em → 10pt 下 100 vs 111.2。
      expect(renderFontWidthPt(digits, 10), closeTo(111.2, 0.2));
      expect(textWidthPt(digits, 10), closeTo(100.0, 0.2));
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            id: 'd',
            translated: digits,
            bboxPt: const <double>[0, 0, 100, 80],
            fontSizePt: 10,
          ),
        ],
        measureWidth: renderFontWidthPt,
        pageWidth: 400,
        pageHeight: 400,
      );
      final List<TextPlacement> lines = plan.texts
          .where((TextPlacement t) => t.blockId == 'd')
          .toList();
      expect(
        lines.length,
        greaterThan(1),
        reason: '20 个数字按 Helvetica 宽 111pt 放不进 100pt 框，必须折成多行',
      );
      for (final TextPlacement t in lines) {
        expect(renderFontWidthPt(t.text, t.fontSize), lessThanOrEqualTo(100.5));
      }
    });
  });
}
