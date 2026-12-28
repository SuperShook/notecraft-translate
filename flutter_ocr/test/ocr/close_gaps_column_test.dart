import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_test/flutter_test.dart';

TranslateBlock _b(
  String id,
  BlockKind kind,
  String src,
  String tr,
  List<double> bb, {
  double fs = 9.5,
  List<List<double>>? lines,
}) => TranslateBlock(
  id: id,
  page: 1,
  kind: kind,
  bboxPx: bb,
  bboxPt: bb,
  linesPt: lines,
  sourceText: src,
  spanIds: const <String>[],
  translatedText: tr,
  fontSizePt: fs,
);

void main() {
  test('closeGaps：右栏固定小术语块不得把左栏正文踢出链，标题与下文分离', () {
    final List<TranslateBlock> bs = <TranslateBlock>[
      // 左栏：上一段（译文很短，产生空白）
      _b(
        'a',
        BlockKind.text,
        'A long paragraph above the heading that translates short. ' * 6,
        '上面的段落译文很短。',
        const <double>[37, 300, 334, 420],
        lines: const <List<double>>[
          <double>[37, 300, 334, 310],
          <double>[37, 312, 334, 322],
          <double>[37, 324, 334, 334],
          <double>[37, 336, 334, 346],
          <double>[37, 348, 334, 358],
          <double>[37, 360, 334, 370],
        ],
      ),
      // 左栏小标题
      _b(
        'h',
        BlockKind.title,
        'Public Schools',
        '公学',
        const <double>[37, 450, 137, 464],
        fs: 15,
        lines: const <List<double>>[
          <double>[37, 450, 137, 464],
        ],
      ),
      // 左栏正文（与右栏术语并排，旧 beside 判据会把它冻结）
      _b(
        'p',
        BlockKind.text,
        'Although many claim Britain has become a meritocracy, having good parents still helps. ' *
            5,
        '尽管许多人声称英国已成为精英社会，但拥有好的父母仍然有帮助。没有哪个社会是纯以能力为基础的。英国上层和上中产阶级传承其优势的一种方式是“公学”。',
        const <double>[37, 475, 334, 590],
        lines: const <List<double>>[
          <double>[37, 475, 334, 485],
          <double>[37, 487, 334, 497],
          <double>[37, 499, 334, 509],
          <double>[37, 511, 334, 521],
          <double>[37, 523, 334, 533],
          <double>[37, 535, 334, 545],
          <double>[37, 547, 334, 557],
          <double>[37, 559, 334, 569],
        ],
      ),
      // 右栏术语单行小块（tinySingleLine → 固定，不参与 moving）
      _b(
        'g1',
        BlockKind.text,
        'social class',
        '社会阶层',
        const <double>[346, 480, 420, 486],
        fs: 8,
        lines: const <List<double>>[
          <double>[346, 480, 420, 486],
        ],
      ),
      _b(
        'g2',
        BlockKind.text,
        'working class',
        '工人阶级',
        const <double>[346, 540, 420, 546],
        fs: 8,
        lines: const <List<double>>[
          <double>[346, 540, 420, 546],
        ],
      ),
    ];
    final PageRenderPlan plan = buildRenderPlan(
      page: 1,
      blocks: bs,
      fontScale: 1.0,
      pageWidth: 500,
      pageHeight: 700,
    );
    TextPlacement? titleLine;
    TextPlacement? paraLine;
    for (final TextPlacement t in plan.texts) {
      if (t.blockId == 'h' && titleLine == null) titleLine = t;
      if (t.blockId == 'p' && paraLine == null) paraLine = t;
    }
    expect(titleLine, isNotNull, reason: '标题应被排版');
    expect(paraLine, isNotNull, reason: '正文应被排版');
    final double gap = paraLine!.baselineY - titleLine!.baselineY;
    expect(
      gap,
      lessThan(40.0),
      reason: '标题与紧随其后的正文渲染间距不得被 closeGaps 拉到 40pt 以上（实测旧版 detached 为 ~70pt）',
    );
  });

  test('默认不上拉：译文变短时后续块仍停在源框原位（第126页 Geography 偏移回归）', () {
    final List<TranslateBlock> bs = <TranslateBlock>[
      _b(
        'a',
        BlockKind.text,
        'A long paragraph with a short translation.',
        '中中',
        const <double>[0, 0, 200, 100],
        fs: 12,
        lines: const <List<double>>[
          <double>[0, 0, 200, 100],
        ],
      ),
      _b(
        'b',
        BlockKind.text,
        'Following paragraph that must stay anchored.',
        '中中',
        const <double>[0, 120, 200, 220],
        fs: 12,
        lines: const <List<double>>[
          <double>[0, 120, 200, 220],
        ],
      ),
    ];
    final PageRenderPlan plan = buildRenderPlan(
      page: 1,
      blocks: bs,
      fontScale: 1.0,
      pageWidth: 500,
      pageHeight: 700,
    );
    final List<TextPlacement> bLines = plan.texts
        .where((TextPlacement t) => t.blockId == 'b')
        .toList();
    expect(bLines, isNotEmpty);
    // 源框 top=120；若错误地默认上拉，基线会掉到 ~57.8（约上移 72pt）。
    expect(
      bLines.first.baselineY,
      closeTo(129.6, 1.0),
      reason: '后续块默认不得被 closeGaps 上拉离开源框位置',
    );
  });
}
