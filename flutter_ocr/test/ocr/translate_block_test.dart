import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';

Map<String, dynamic> _span(List<double> bb, String t) => <String, dynamic>{
  'text': t,
  'bbox_px': bb,
  'conf': 1.0,
};

void main() {
  group('TranslateBlock 合并', () {
    test('同栏同 kind 且间距小于 1.5 倍行高 -> 合成一块', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 400, 120], '第一行'),
        _span(<double>[100, 130, 400, 150], '第二行'),
        _span(<double>[100, 160, 400, 180], '第三行'),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.length, 1);
      expect(blocks.first.sourceText, '第一行 第二行 第三行');
      expect(blocks.first.spanIds, <String>['s0', 's1', 's2']);
      expect(blocks.first.id, 'p0_b0');
      expect(blocks.first.bboxPx, <double>[100, 100, 400, 180]);
    });

    test('词级 span 的两行段（首行缩进）不被拆行；右栏同行词不误并', () {
      // 左栏一段 2 行（逐词 span）：首行缩进 154 起，第二行从 104 起；右栏同排有词。
      final spans = <Map<String, dynamic>>[
        _span(<double>[154, 100, 196, 120], 'The'),
        _span(<double>[208, 100, 290, 120], 'structure'),
        _span(<double>[300, 100, 330, 120], 'of'),
        _span(<double>[104, 130, 190, 150], 'concepts'),
        _span(<double>[200, 130, 290, 150], 'continue'),
        _span(<double>[300, 130, 340, 150], 'here.'),
        _span(<double>[500, 100, 800, 120], 'right-top'),
        _span(<double>[500, 130, 800, 150], 'right-bottom'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      final left = blocks
          .where((b) => b.sourceText.contains('structure'))
          .toList();
      expect(left, hasLength(1), reason: '同一段两行必须合成一块，不能被切碎');
      expect(left.first.sourceText, 'The structure of concepts continue here.');
      final right = blocks
          .where((b) => b.sourceText.contains('right-top'))
          .toList();
      expect(right, hasLength(1));
    });

    test('首行缩进 -> 新段（同栏、行距正常也断开）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 400, 120], '第一段第一行'),
        _span(<double>[100, 130, 400, 150], '第一段第二行'),
        _span(<double>[130, 160, 400, 180], '第二段第一行'),
        _span(<double>[100, 190, 400, 210], '第二段第二行'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      expect(blocks, hasLength(2));
      expect(blocks[0].sourceText, '第一段第一行 第一段第二行');
      expect(blocks[1].sourceText, '第二段第一行 第二段第二行');
    });

    test('连字符断行遇数字：GPT- + 4 -> GPT-4（不插空格）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 160, 120], 'GPT-'),
        _span(<double>[100, 130, 120, 150], '4'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      expect(blocks.single.sourceText, 'GPT-4');
    });

    test('目录页：页码并进词 span 尾部时拆出（不进译文、不建页码块）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[37, 40, 213, 50], '■ Democracy: The Developmentalist'),
        // pdfium 把页码并进同一条目 span 尾部（x1 靠近右对齐页码列 245）；该行是条目结束
        _span(<double>[50, 54, 245, 64], 'Impulse 447'),
        _span(<double>[50, 68, 150, 78], 'The Corruption Factor'),
        _span(<double>[231, 68, 245, 78], '442'),
        _span(<double>[37, 82, 150, 92], '■ Geography: Bound Guinea'),
        _span(<double>[231, 82, 245, 92], '443'),
        _span(<double>[37, 96, 150, 106], '■ China Lessons: Danger'),
        _span(<double>[231, 96, 245, 106], '444'),
        _span(<double>[37, 110, 150, 120], '■ Geography: Sahara'),
        _span(<double>[231, 110, 245, 120], '445'),
        _span(<double>[37, 124, 150, 134], '■ Geography: China'),
        _span(<double>[231, 124, 245, 134], '446'),
        _span(<double>[37, 138, 150, 148], '■ Geography: India'),
        _span(<double>[231, 138, 245, 148], '448'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      final texts = blocks.where((b) => b.kind == BlockKind.text).toList();
      expect(
        texts.any(
          (b) => b.sourceText == '■ Democracy: The Developmentalist Impulse',
        ),
        isTrue,
        reason: '页码 447 必须从条目文字里拆出去',
      );
      expect(
        texts.any((b) => b.sourceText == 'The Corruption Factor'),
        isTrue,
        reason: '带页码的行结束上一条目；下一行是新条目',
      );
      expect(
        texts.any((b) => b.sourceText.contains('447')),
        isFalse,
        reason: '合成页码不进译文',
      );
    });

    test('编号题条目：题号+prompt 同块，缩进续行并入本题（markerEntry 不算新段）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 115, 115], '2.'),
        _span(<double>[120, 100, 180, 115], 'Does'),
        _span(<double>[125, 120, 260, 135], 'and/or religious roots?'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      expect(blocks.length, 1);
      expect(blocks.single.sourceText, '2. Does and/or religious roots?');
    });

    test('双栏 + 中部跨栏标题：列优先分段，标题不落到页尾', () {
      final spans = <Map<String, dynamic>>[];
      for (var i = 0; i < 12; i++) {
        spans.add(
          _span(<double>[
            40,
            40.0 + i * 30,
            200,
            50.0 + i * 30,
          ], 'L' + i.toString()),
        );
        spans.add(
          _span(<double>[
            240,
            40.0 + i * 30,
            400,
            50.0 + i * 30,
          ], 'R' + i.toString()),
        );
      }
      spans.add(_span(<double>[100, 105, 380, 117], 'MIDDLE SECTION'));
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      final texts = blocks.map((b) => b.sourceText).toList();
      // 标题上方各栏 3 行（L0-2, R0-2），然后标题，然后下方各栏行
      expect(texts.length, 25);
      expect(texts.sublist(0, 6), <String>['L0', 'L1', 'L2', 'R0', 'R1', 'R2']);
      expect(texts[6], 'MIDDLE SECTION');
      expect(texts[7], 'L3');
      expect(texts[16], 'R3');
      expect(texts.last, 'R11');
    });

    test('目录页：每条目录项成块（含悬挂缩进续行合并）、页码单独成不可译块', () {
      final spans = <Map<String, dynamic>>[
        // 左栏 4 条（条目1 折两行）
        _span(<double>[
          37,
          70,
          213,
          80,
        ], '■ Personalities: Failed Reformers: Nikita'),
        _span(<double>[50, 86, 100, 96], 'Khrushchev'),
        _span(<double>[231, 86, 245, 96], '252'),
        _span(<double>[37, 102, 125, 112], 'Patterns of Interaction'),
        _span(<double>[232, 102, 245, 112], '253'),
        _span(<double>[49, 118, 177, 128], 'Reformers versus Conservatives'),
        _span(<double>[232, 118, 245, 128], '253'),
        _span(<double>[49, 134, 150, 144], 'President versus Parliament'),
        _span(<double>[232, 134, 245, 144], '254'),
        // 右栏 4 条（条目1 折两行）
        _span(<double>[
          258,
          70,
          419,
          80,
        ], '■ Political Culture: Chinese Words in'),
        _span(<double>[270, 86, 333, 96], 'Roman Letters'),
        _span(<double>[451, 86, 466, 96], '276'),
        _span(<double>[
          258,
          102,
          350,
          112,
        ], '■ Geography: Sailing the East Sea'),
        _span(<double>[451, 102, 466, 112], '280'),
        _span(<double>[258, 118, 350, 128], '■ China Lessons: Brinton Stages'),
        _span(<double>[451, 118, 466, 128], '281'),
        _span(<double>[258, 134, 350, 144], '■ Geography: Bengali Waterways'),
        _span(<double>[451, 134, 466, 144], '282'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      final texts = blocks.where((b) => b.kind == BlockKind.text).toList();
      final nums = blocks.where((b) => b.kind == BlockKind.other).toList();
      expect(texts, hasLength(8), reason: '左右栏各 4 条目录项');
      expect(nums, hasLength(8), reason: '每个页码单独一块且不可译');
      final firstLeft = texts.firstWhere(
        (b) => b.sourceText.contains('Nikita'),
      );
      expect(
        firstLeft.sourceText,
        '■ Personalities: Failed Reformers: Nikita Khrushchev',
      );
      final firstRight = texts.firstWhere(
        (b) => b.sourceText.contains('Roman Letters'),
      );
      expect(
        firstRight.sourceText,
        '■ Political Culture: Chinese Words in Roman Letters',
      );
      expect(
        texts.any((b) => b.sourceText == 'Patterns of Interaction'),
        isTrue,
      );
      expect(
        texts.any((b) => b.sourceText == 'Reformers versus Conservatives'),
        isTrue,
      );
      expect(nums.every((b) => !b.kind.translatable), isTrue);
    });

    test('段间空白显著大于行距 -> 分成两个译文块，避免白框盖住相邻栏/条目', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 400, 110], '第一段第一行'),
        _span(<double>[100, 112, 400, 122], '第一段第二行'),
        _span(<double>[100, 135, 400, 145], '第二段第一行'),
        _span(<double>[100, 147, 400, 157], '第二段第二行'),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 72);
      expect(blocks, hasLength(2));
      expect(blocks[0].sourceText, '第一段第一行 第一段第二行');
      expect(blocks[1].sourceText, '第二段第一行 第二段第二行');
      expect(blocks[0].bboxPt![3], lessThan(blocks[1].bboxPt![1]));
    });

    test('间距大于 1.5 倍行高 -> 断开（段落边界）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 400, 120], '上段'),
        _span(<double>[100, 200, 400, 220], '下段'),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.length, 2);
      expect(blocks[0].sourceText, '上段');
      expect(blocks[1].sourceText, '下段');
    });

    test('不同栏（x 不重叠）-> 不合并', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 300, 120], '左栏上'),
        _span(<double>[600, 100, 900, 120], '右栏上'),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.length, 2);
    });

    test('版面框改 kind：标题与正文不合并', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 400, 120], '标题'),
        _span(<double>[100, 130, 400, 150], '正文'),
      ];
      final boxes = <LayoutBox>[
        LayoutBox(
          <double>[90, 95, 410, 125],
          0.9,
          kLayoutLabels.indexOf('paragraph_title'),
        ),
        LayoutBox(
          <double>[90, 125, 410, 160],
          0.9,
          kLayoutLabels.indexOf('text'),
        ),
      ];
      final blocks = blocksFromSpans(
        page: 3,
        spans: spans,
        layoutBoxes: boxes,
        dpi: 200,
      );
      expect(blocks.length, 2);
      expect(blocks[0].kind, BlockKind.title);
      expect(blocks[1].kind, BlockKind.text);
      expect(blocks[0].id, 'p3_b0');
      expect(blocks[1].id, 'p3_b1');
    });

    test('bboxPt 按 dpi 换算：px * 72 / dpi', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[200, 100, 400, 200], 'x'),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.first.bboxPt, <double>[72, 36, 144, 72]);
    });

    test('空输入 / 缺字段 / 零面积 -> 跳过', () {
      expect(blocksFromSpans(page: 0, spans: const []), isEmpty);
      expect(
        blocksFromSpans(
          page: 0,
          spans: <Map<String, dynamic>>[
            <String, dynamic>{'text': 'a'},
            <String, dynamic>{
              'text': 'b',
              'bbox_px': <double>[10, 10, 10, 20],
            },
            <String, dynamic>{
              'text': '   ',
              'bbox_px': <double>[1, 1, 9, 9],
            },
          ],
        ),
        isEmpty,
      );
    });

    test('toJson 带 target_text（翻译回填后的形态）', () {
      final b = blocksFromSpans(
        page: 1,
        spans: <Map<String, dynamic>>[
          _span(<double>[0, 0, 10, 10], '原文'),
        ],
        dpi: 200,
      ).first.withTranslation('译文');
      final j = b.toJson();
      expect(j['source_text'], '原文');
      expect(j['target_text'], '译文');
      expect(j['kind'], 'text');
    });
  });

  group('BlockKind 映射', () {
    test('PP-DocLayout 标签 -> kind', () {
      expect(blockKindOfLabel('doc_title'), BlockKind.title);
      expect(blockKindOfLabel('paragraph_title'), BlockKind.title);
      expect(blockKindOfLabel('text'), BlockKind.text);
      expect(blockKindOfLabel('figure_title'), BlockKind.caption);
      expect(blockKindOfLabel('table_title'), BlockKind.caption);
      expect(blockKindOfLabel('footnote'), BlockKind.footnote);
      expect(blockKindOfLabel('table'), BlockKind.table);
      expect(blockKindOfLabel('image'), BlockKind.other);
      expect(blockKindOfLabel('不存在的标签'), BlockKind.other);
    });

    test('哪些 kind 要翻译', () {
      expect(BlockKind.title.translatable, isTrue);
      expect(BlockKind.text.translatable, isTrue);
      expect(BlockKind.caption.translatable, isTrue);
      expect(BlockKind.table.translatable, isFalse);
      expect(BlockKind.other.translatable, isFalse);
    });
  });

  group('表格按单元格拆分', () {
    final tableBox = LayoutBox(
      <double>[80, 80, 420, 220],
      0.95,
      kLayoutLabels.indexOf('table'),
    );

    test('2×2 表格框 -> 4 个可翻译单元格块（kind=text）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 180, 130], '姓名'),
        _span(<double>[300, 100, 380, 130], '年龄'),
        _span(<double>[100, 160, 180, 190], '张三'),
        _span(<double>[300, 160, 380, 190], '18'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        layoutBoxes: <LayoutBox>[tableBox],
        dpi: 200,
      );
      expect(blocks.length, 4);
      for (final b in blocks) {
        expect(b.kind, BlockKind.text, reason: '单元格要能送去翻译');
        expect(b.kind.translatable, isTrue);
      }
      expect(blocks.map((b) => b.sourceText).toSet(), <String>{
        '姓名',
        '年龄',
        '张三',
        '18',
      });
      final name = blocks.firstWhere((b) => b.sourceText == '姓名');
      expect(name.bboxPt![0], closeTo(36.0, 0.01));
      expect(name.bboxPt![2], closeTo(64.8, 0.01));
      expect(name.bboxPt![3], closeTo(46.8, 0.01));
    });

    test('同一格内相邻 span 不拆开（间隙 < 行高）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 140, 130], 'First'),
        _span(<double>[150, 100, 195, 130], 'name'),
        _span(<double>[300, 100, 380, 130], 'Age'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        layoutBoxes: <LayoutBox>[tableBox],
        dpi: 200,
      );
      expect(blocks.length, 2);
      expect(blocks[0].sourceText, 'First name');
      expect(blocks[1].sourceText, 'Age');
    });

    test('跨栏长行的 bbox 不能并入较短行后覆盖邻列内容', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 450, 110], '通栏标题'),
        _span(<double>[100, 130, 220, 140], '左列条目'),
        _span(<double>[250, 130, 380, 140], '右列条目'),
        _span(<double>[100, 150, 210, 160], '左列下一项'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 72,
        sortReadingOrderFirst: false,
      );
      for (var i = 0; i < blocks.length; i++) {
        for (var j = i + 1; j < blocks.length; j++) {
          final a = blocks[i].bboxPt!;
          final b = blocks[j].bboxPt!;
          final overlapX = math.min(a[2], b[2]) - math.max(a[0], b[0]);
          final overlapY = math.min(a[3], b[3]) - math.max(a[1], b[1]);
          expect(overlapX > 0 && overlapY > 0, isFalse);
        }
      }
    });

    test('双栏页：左右两栏各自成块，不并成一个跨栏大块', () {
      final spans = <Map<String, dynamic>>[
        for (var i = 0; i < 4; i++)
          _span(<double>[
            100,
            100.0 + i * 40,
            300,
            120.0 + i * 40,
          ], 'L' + (i + 1).toString()),
        for (var i = 0; i < 4; i++)
          _span(<double>[
            320,
            100.0 + i * 40,
            520,
            120.0 + i * 40,
          ], 'R' + (i + 1).toString()),
      ];
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.length, 2, reason: '两栏应各自成块');
      expect(blocks[0].sourceText, 'L1 L2 L3 L4');
      expect(blocks[1].sourceText, 'R1 R2 R3 R4');
    });

    test('阅读顺序错位：上方的词不能被并进下面的行（防跨页大块）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 573, 160, 580], 'Columbus'),
        _span(<double>[170, 573, 230, 580], 'Boston'),
        _span(<double>[180, 98, 300, 127], 'Conce'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        dpi: 200,
        sortReadingOrderFirst: false,
      );
      expect(blocks.length, 2, reason: 'Conce 在上一行，不能并进 Columbus 行');
      expect(blocks[0].sourceText, 'Columbus Boston');
      expect(blocks[1].sourceText, 'Conce');
    });

    test('表格框内只有一格 -> 保持旧行为（kind=table，不译）', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 100, 180, 130], '单格'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        layoutBoxes: <LayoutBox>[tableBox],
        dpi: 200,
      );
      expect(blocks.length, 1);
      expect(blocks.single.kind, BlockKind.table);
    });

    test('表外正文与表格交错：顺序保持、id 不撞', () {
      final spans = <Map<String, dynamic>>[
        _span(<double>[100, 20, 400, 50], '表前正文'),
        _span(<double>[100, 100, 180, 130], '甲'),
        _span(<double>[300, 100, 380, 130], '乙'),
        _span(<double>[100, 300, 400, 330], '表后正文'),
      ];
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        layoutBoxes: <LayoutBox>[tableBox],
        dpi: 200,
      );
      expect(blocks.map((b) => b.sourceText).toList(), <String>[
        '表前正文',
        '甲',
        '乙',
        '表后正文',
      ]);
      expect(blocks.map((b) => b.id).toSet().length, blocks.length);
      expect(blocks[0].kind, BlockKind.text);
      expect(blocks[1].kind, BlockKind.text);
      expect(blocks[3].kind, BlockKind.text);
    });
  });
}
