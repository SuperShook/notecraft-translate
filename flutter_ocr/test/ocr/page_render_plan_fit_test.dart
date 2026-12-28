import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';

TranslateBlock _blk({
  required String text,
  required List<double> bboxPt,
  double? fontSizePt,
  String? translated,
}) => TranslateBlock(
  id: 'p0_b0',
  page: 0,
  kind: BlockKind.text,
  bboxPx: const <double>[0, 0, 1, 1],
  bboxPt: bboxPt,
  sourceText: text,
  translatedText: translated,
  spanIds: const <String>[],
  fontSizePt: fontSizePt,
);

void main() {
  group('块的原字号量取', () {
    test('没有 size_pt 时用行框高（px 换 pt）', () {
      final blocks = blocksFromSpans(
        page: 0,
        dpi: 200,
        spans: <Map<String, dynamic>>[
          <String, dynamic>{
            'text': '第一行',
            'bbox_px': <double>[100, 100, 400, 120],
            'conf': 1.0,
          },
        ],
      );
      expect(blocks.single.fontSizePt, closeTo(20 * 72 / 200, 0.01));
    });

    test('带 size_pt 时优先用它', () {
      final blocks = blocksFromSpans(
        page: 0,
        dpi: 200,
        spans: <Map<String, dynamic>>[
          <String, dynamic>{
            'text': 'hello',
            'bbox_px': <double>[100, 100, 400, 120],
            'conf': 1.0,
            'size_pt': 10.5,
          },
        ],
      );
      expect(blocks.single.fontSizePt, 10.5);
    });
  });

  group('buildRenderPlan 走拟合器 v2', () {
    test('原字号装得下 → 字号不变，首行基线 = 框顶 + 0.8em', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            text: 'short',
            translated: 'short',
            bboxPt: const <double>[10, 20, 210, 120],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts.length, 1);
      expect(plan.texts.first.fontSize, 12);
      expect(plan.texts.first.baselineY, closeTo(20 + 12 * 0.8, 0.001));
    });

    test('译文太长 → 缩字号排进框内（不是从 4pt 往上试）', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            text: '中' * 30,
            translated: '中' * 30,
            bboxPt: const <double>[0, 0, 100, 30],
            fontSizePt: 12,
          ),
        ],
      );
      expect(plan.texts, isNotEmpty);
      final fs = plan.texts.first.fontSize;
      expect(fs, lessThan(12));
      expect(fs, greaterThanOrEqualTo(8 - 1e-6));
      // 所有基线都在框内。
      for (final t in plan.texts) {
        expect(t.baselineY, lessThanOrEqualTo(30));
      }
    });

    test('没给原字号时也能兜底（estimated size）', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            text: '短文本',
            translated: '短文本',
            bboxPt: const <double>[0, 0, 200, 60],
          ),
        ],
      );
      expect(plan.texts, isNotEmpty);
      expect(plan.texts.first.fontSize, greaterThan(0));
    });

    test('没译出的块不涂白不重画（保留原文）；不可翻译的块同理', () {
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[
          _blk(
            text: 'untranslated',
            bboxPt: const <double>[0, 0, 200, 40],
            fontSizePt: 12,
          ),
          TranslateBlock(
            id: 'p0_b1',
            page: 0,
            kind: BlockKind.formula,
            bboxPx: const <double>[0, 0, 1, 1],
            bboxPt: const <double>[0, 50, 200, 80],
            sourceText: 'E=mc^2',
            spanIds: const <String>[],
            fontSizePt: 12,
            translatedText: 'E=mc^2',
          ),
        ],
      );
      expect(plan.texts, isEmpty);
      expect(plan.whiteouts, isEmpty);
      expect(plan.skipped, <String>['p0_b0']);
    });

    test('给了采样颜色：白框带背景色、译文带文字色；不给则都 null', () {
      final blocks = <TranslateBlock>[
        _blk(
          text: 'hello',
          translated: '你好',
          bboxPt: const <double>[0, 0, 200, 40],
          fontSizePt: 12,
        ),
      ];
      final withColors = buildRenderPlan(
        page: 0,
        blocks: blocks,
        colors: const <String, BlockColors>{
          'p0_b0': BlockColors(backgroundRgb: 0xF0E8D8, textRgb: 0x202020),
        },
      );
      expect(withColors.whiteouts.single.fillRgb, 0xF0E8D8);
      expect(withColors.texts.first.textRgb, 0x202020);
      // 扫描页局部背景补丁：bgGrid 原样带到 WhiteoutRect.gridRgb
      final withGrid = buildRenderPlan(
        page: 0,
        blocks: blocks,
        colors: const <String, BlockColors>{
          'p0_b0': BlockColors(
            backgroundRgb: 0xF0E8D8,
            textRgb: 0x202020,
            bgGrid: <int>[
              1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, //
            ],
          ),
        },
      );
      expect(withGrid.whiteouts.single.gridRgb?.length, 16);
      expect(withGrid.whiteouts.single.gridRgb?.last, 16);
      final noColors = buildRenderPlan(page: 0, blocks: blocks);
      expect(noColors.whiteouts.single.fillRgb, isNull);
      expect(noColors.texts.first.textRgb, isNull);
    });
  });

  test(
    'Retain 首行缩进 / 悬挂：源行 x0 差 ≥ max(3,0.5×字号) → 译文同缩进（上限 max(8,2.2×字号)）',
    () {
      const String tr = '测试文字测试文字测试文字测试文字测试文字测试文字测试文字测试文字测试文字';
      final indentBlk = TranslateBlock(
        id: 'i1',
        page: 0,
        kind: BlockKind.text,
        bboxPx: const <double>[0, 0, 1, 1],
        bboxPt: const <double>[50, 100, 250, 180],
        linesPt: const <List<double>>[
          <double>[62, 100, 250, 112],
          <double>[50, 114, 250, 126],
          <double>[50, 128, 250, 140],
          <double>[50, 142, 250, 154],
        ],
        sourceText:
            'Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda',
        translatedText: tr,
        spanIds: const <String>[],
        fontSizePt: 10,
      );
      final plan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[indentBlk],
      );
      expect(plan.texts.length, greaterThan(1));
      expect(plan.texts.first.x, closeTo(62, 0.01));
      expect(plan.texts[1].x, closeTo(50, 0.01));

      final hangBlk = TranslateBlock(
        id: 'h1',
        page: 0,
        kind: BlockKind.text,
        bboxPx: const <double>[0, 0, 1, 1],
        bboxPt: const <double>[50, 200, 250, 280],
        linesPt: const <List<double>>[
          <double>[50, 200, 250, 212],
          <double>[62, 214, 238, 226],
          <double>[62, 228, 238, 240],
        ],
        sourceText: '1. Alpha beta gamma delta epsilon zeta eta theta iota',
        translatedText: tr,
        spanIds: const <String>[],
        fontSizePt: 10,
      );
      final plan2 = buildRenderPlan(page: 0, blocks: <TranslateBlock>[hangBlk]);
      expect(plan2.texts.length, greaterThan(1));
      expect(plan2.texts.first.x, closeTo(50, 0.01));
      expect(plan2.texts[1].x, closeTo(62, 0.01));
    },
  );

  test('墨迹盒（单行 bbox 高<字号）不缩字：可用高度=max(墨迹高, 源行数×字号×行距)', () {
    final plan = buildRenderPlan(
      page: 0,
      blocks: <TranslateBlock>[
        _blk(
          text: 'PowerPoint Presentation',
          translated: 'PowerPoint 演示文稿',
          bboxPt: const <double>[100, 176.6, 400, 187.3],
          fontSizePt: 15,
        ),
      ],
    );
    expect(plan.texts.length, 1);
    expect(plan.texts.first.fontSize, closeTo(15.0, 0.01));
  });
}
