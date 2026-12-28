// V2 解析器（几何驱动，移植自 toc_forge）的行为测试。
//
// 覆盖源码里那 6 种页码模式中最关键的几条，以及层级/建树/缺页码继承：
//   点号引导符（"1.1 标题……2"）、尾随数字（"Preface 1" / "The Limit Laws140"）、
//   括号数字（"概述 (12)"）、斜线页码（"12／绪论"，移植时新增的兜底）、
//   目录行丢弃、层级与树。
import 'package:flutter_ocr/toc/toc_parse_v2.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> span(String text, double x0, double y, double x1) =>
    <String, dynamic>{
      'text': text,
      'bbox_px': <double>[x0, y, x1, y + 20],
    };

List<Map<String, dynamic>> page(List<List<Map<String, dynamic>>> rows) {
  final out = <Map<String, dynamic>>[];
  for (final r in rows) {
    out.addAll(r);
  }
  return out;
}

void main() {
  group('parseTocPageV2 页码模式', () {
    test('点号引导符：页码在片段内，且片段贴住内容区右边界', () {
      final e = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[span('1.1 关于机器学习……2', 100, 100, 600)],
        ]),
      );
      expect(e.length, 1);
      expect(e.first.title, '1.1 关于机器学习');
      expect(e.first.printPage, 2);
      expect(e.first.rawPageNum, '2');
    });

    test('尾随数字：空格分隔与粘连两种', () {
      final e = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[span('Preface 1', 100, 100, 400)],
          <Map<String, dynamic>>[span('The Limit Laws140', 100, 200, 700)],
        ]),
      );
      expect(e.map((x) => x.title).toList(), <String>[
        'Preface',
        'The Limit Laws',
      ]);
      expect(e.map((x) => x.printPage).toList(), <int?>[1, 140]);
    });

    test('括号页码：整页过半行是 (12) 形式时启用', () {
      final e = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[
            span('第一章 绪论', 100, 100, 400),
            span('(12)', 500, 100, 560),
          ],
          <Map<String, dynamic>>[
            span('第二章 方法', 100, 200, 400),
            span('(3)', 500, 200, 545),
          ],
        ]),
      );
      expect(e.map((x) => x.title).toList(), <String>['第一章 绪论', '第二章 方法']);
      expect(e.map((x) => x.printPage).toList(), <int?>[12, 3]);
    });

    test('斜线页码：页码在标题左侧（"12／绪论"）', () {
      final e = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[span('12／绪论', 100, 100, 600)],
        ]),
      );
      expect(e.length, 1);
      expect(e.first.title, '绪论');
      expect(e.first.printPage, 12);
      // 关掉斜线兜底就退回源码行为：整行当标题、没有页码
      final raw = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[span('12／绪论', 100, 100, 600)],
        ]),
        sepPageNum: false,
      );
      expect(raw.first.title, '12／绪论');
      expect(raw.first.printPage, isNull);
    });

    test('「目录」行与「xviii目录」页眉被丢掉', () {
      final e = parseTocPageV2(
        page(<List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[span('目录', 300, 40, 380)],
          <Map<String, dynamic>>[span('xviii目录', 100, 80, 300)],
          <Map<String, dynamic>>[span('第一章 绪论……1', 100, 120, 600)],
        ]),
      );
      expect(e.length, 1);
      expect(e.first.title, '第一章 绪论');
    });
  });

  group('parseTocPagesV2 层级与树', () {
    test('章为根、编号小节挂在章下，页码/层级都带上', () {
      final roots = parseTocPagesV2(<Map<String, dynamic>>[
        <String, dynamic>{
          'page': 0,
          'spans': page(<List<Map<String, dynamic>>>[
            <Map<String, dynamic>>[span('第一章 总论 5', 100, 100, 500)],
            <Map<String, dynamic>>[span('1.1 甲……9', 140, 140, 500)],
            <Map<String, dynamic>>[span('1.2 乙……12', 140, 180, 500)],
          ]),
        },
      ]);
      expect(roots.length, 1);
      final root = roots.first;
      expect(root.title, '第一章 总论');
      expect(root.printPage, 5);
      expect(root.levelHint, 1);
      expect(root.children.length, 2);
      expect(root.children.map((c) => c.title).toList(), <String>['1.1 甲', '1.2 乙']);
      expect(root.children.map((c) => c.levelHint).toList(), <int>[2, 2]);
      expect(root.children.map((c) => c.printPage).toList(), <int?>[9, 12]);
    });

    test('缺页码从子节点继承（inherit_page_numbers）', () {
      // 章的片段自己没带页码，子条目带 9 —— 章应当继承 9
      final roots = parseTocPagesV2(<Map<String, dynamic>>[
        <String, dynamic>{
          'page': 0,
          'spans': page(<List<Map<String, dynamic>>>[
            <Map<String, dynamic>>[span('第一章 总论', 100, 100, 500)],
            <Map<String, dynamic>>[span('1.1 甲……9', 140, 140, 500)],
          ]),
        },
      ]);
      // 章自己没页码，继承子节点的 9
      expect(flattenTocEntries(roots).first.printPage, 9);
    });

  group('部级标题行（罗马部号与部名被拆成两块）', () {
    // 《癌症的分子基础》p17：部级标题被 OCR 拆成 ['I'] ['癌变和癌症遗传学']，而这一页
    // 成立了「尾随数字模式」（过半行以页码收尾）。旧实现把右边的部名当成页码，标题
    // 只剩 'I'、部级那行的页码一起丢 —— GT 里唯一的缺失条目「Ⅰ癌变和癌症遗传学」
    // 就是这一行。
    List<Map<String, dynamic>> b2Page() => page(<List<Map<String, dynamic>>>[
      <Map<String, dynamic>>[
        span('I', 142, 100, 161),
        span('癌变和癌症遗传学', 215, 100, 450),
      ],
      <Map<String, dynamic>>[span('第1章 癌症：一种遗传疾病', 215, 160, 578)],
      <Map<String, dynamic>>[
        span('第2章 癌基因与信号转导', 214, 220, 594),
        span('15', 1567, 220, 1595),
      ],
      <Map<String, dynamic>>[
        span('第3章 抑癌基因', 213, 280, 486),
        span('27', 1564, 280, 1598),
      ],
      <Map<String, dynamic>>[
        span('第4章 DNA修复通路与人类肿瘤', 213, 340, 660),
        span('34', 1565, 340, 1599),
      ],
    ]);

    test('部名不被当成页码：标题完整、部级那行没有页码', () {
      final e = parseTocPageV2(b2Page());
      expect(e.map((x) => x.title).toList().first, 'I 癌变和癌症遗传学');
      expect(e.any((x) => x.title == 'I'), isFalse);
      expect(e.first.printPage, isNull);
      expect(
        e.where((x) => x.printPage != null).map((x) => x.printPage).toList(),
        <int>[15, 27, 34],
      );
    });

    test('部级标题不从后继兄弟继承页码，章照旧继承', () {
      final roots = parseTocPagesV2(<Map<String, dynamic>>[
        <String, dynamic>{'page': 0, 'spans': b2Page()},
      ]);
      final flat = flattenTocEntries(roots);
      final part = flat.firstWhere((x) => x.title.contains('癌变'));
      final ch1 = flat.firstWhere((x) => x.title.startsWith('第1章'));
      // 部级：宁可没有页码（书签跳过），也不要继承到章的页码、跳到章的中间。
      expect(part.printPage, isNull);
      // 章：沿用「缺页码从后继兄弟继承」，第1章拿第2章的 15。
      expect(ch1.printPage, 15);
    });
  });
  });

  group('章号 + 章名被拆成两块、章级页码在更右侧独立列', () {
    // 《现代主义烹调 第1卷》p4/p5（真书实测，见 docs/地狱测试-现代主义烹调.md）：
    // 目录排版是「章号列 | 章名+点线+页码 | 章级页码列」。章级那几行 OCR 只认出
    // 左边两块（'7' + '传统烹调'），章级页码在更右侧没检出。旧实现把右块当页码，
    // 于是书名整块消失、书签里只剩一个 '7'。
    List<Map<String, dynamic>> toyToc() => page(<List<Map<String, dynamic>>>[
      <Map<String, dynamic>>[
        span('7', 910, 100, 960),
        span('传统烹调', 1026, 100, 1147),
      ],
      <Map<String, dynamic>>[
        span('炙烤', 1026, 160, 1084),
        span('28', 1560, 160, 1601),
      ],
      <Map<String, dynamic>>[
        span('煎烤', 1026, 220, 1085),
        span('37', 1560, 220, 1601),
      ],
      <Map<String, dynamic>>[
        span('第1卷', 162, 280, 269),
        span('历史与基础', 259, 280, 505),
      ],
      <Map<String, dynamic>>[
        span('11', 910, 340, 960),
        span('肉类与海鲜', 1031, 340, 1177),
      ],
      <Map<String, dynamic>>[
        span('重组', 1026, 400, 1088),
        span('220', 1567, 400, 1604),
      ],
      <Map<String, dynamic>>[
        span('切割', 1026, 460, 1093),
        span('44', 1560, 460, 1601),
      ],
    ]);

    test('章名不被当成页码：整行留作标题，页码留空', () {
      final e = parseTocPageV2(toyToc());
      expect(e.map((x) => x.title).toList(), <String>[
        '7 传统烹调',
        '炙烤',
        '煎烤',
        '第1卷 历史与基础',
        '11 肉类与海鲜',
        '重组',
        '切割',
      ]);
      expect(e.map((x) => x.printPage).toList(), <int?>[
        null,
        28,
        37,
        null,
        null,
        220,
        44,
      ]);
      expect(e.where((x) => x.title == '7'), isEmpty);
      expect(e.where((x) => x.rawPageNum == '传统烹调'), isEmpty);
    });

    test('章级行不缺标题，子条目照旧带页码', () {
      final roots = parseTocPagesV2(<Map<String, dynamic>>[
        <String, dynamic>{'page': 0, 'spans': toyToc()},
      ]);
      final flat = flattenTocEntries(roots);
      final chapter = flat.firstWhere((x) => x.title == '7 传统烹调');
      // 章级行自己没有页码：从第一个子条目继承（书签总比丢掉好）。
      expect(chapter.printPage, 28);
      expect(flat.where((x) => x.title == '炙烤').single.printPage, 28);
    });
  });
}
