// toc.dart 的单元测试。
//
// 期望值不是猜的：全部先由 Python 侧 src/ocrpdf/toc.py 在同一份 span 数据上
// 跑出来（见 .tmp/toc_verify/fixtures.py），再逐条抄成这里的断言。
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> sp(String text, double x0, double y0, double x1, double y1) =>
    <String, Object?>{'text': text, 'bbox_px': <double>[x0, y0, x1, y1]};

Map<String, Object?> pageOf(List<Map<String, Object?>> spans) =>
    <String, Object?>{'spans': spans};

/// 一个条目压成一行，便于整体比对。
String fmt(TocEntry e) =>
    e.title + ' | ' + (e.num ?? 'null') + ' | L' + e.levelHint.toString() +
    ' | ' + (e.printPage?.toString() ?? 'null');

void main() {
  group('mergeLineSpans', () {
    test('编号与标题被切成两个 span 时合并成一行', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        sp('1.1.2', 100, 100, 160, 120),
        sp('Rn中集合的连通性', 180, 102, 600, 118),
        sp('......', 620, 100, 700, 120),
        sp('3', 760, 100, 780, 120),
      ]));
      expect(lines.length, 1);
      expect(lines.single.text, '1.1.2 Rn中集合的连通性 ...... 3');
      // bbox 取并集
      expect(lines.single.bboxPx, <double>[100, 100, 780, 120]);
    });

    test('y 相差超过行高 60% 的行不合并', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        sp('1.1 函数', 100, 100, 900, 120),
        sp('1.2 极限', 100, 400, 900, 420),
      ]));
      expect(lines.length, 2);
      expect(lines.map((l) => l.text).toList(), <String>['1.1 函数', '1.2 极限']);
    });

    test('空 spans / 缺 bbox_px / 非 List 输入都返回空', () {
      expect(mergeLineSpans(null), isEmpty);
      expect(mergeLineSpans(<String, Object?>{}), isEmpty);
      expect(mergeLineSpans(<String, Object?>{'spans': <Object?>[]}), isEmpty);
      expect(
        mergeLineSpans(pageOf(<Map<String, Object?>>[
          <String, Object?>{'text': '1.1 没有 bbox'},
          <String, Object?>{'text': '1.1', 'bbox_px': <double>[1, 2, 3]}, // 只有 3 个分量
        ])),
        isEmpty,
      );
    });
  });

  group('parseTocPage', () {
    test('编号+标题两个 span：抠出编号、层级和右侧印刷页码', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('1.1.2', 100, 100, 160, 120),
        sp('Rn中集合的连通性', 180, 102, 600, 118),
        sp('......', 620, 100, 700, 120),
        sp('3', 760, 100, 780, 120),
      ]));
      expect(e.map(fmt).toList(), <String>['1.1.2 Rn中集合的连通性 | 1.1.2 | L3 | 3']);
    });

    test('多级编号 第1章 / 1.1 / 1.1.2 / 2.3 的层级', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('第1章 多元函数及其微分学', 100, 100, 700, 122),
        sp('1.1 n维Euclid空间', 120, 150, 600, 172),
        sp('1.1.2 Rn中集合', 140, 200, 600, 222),
        sp('2.3 极限与连续', 120, 250, 600, 272),
        sp('11', 760, 250, 790, 272),
      ]));
      expect(e.map(fmt).toList(), <String>[
        '第1章 多元函数及其微分学 | 1 | L1 | null',
        '1.1 n维Euclid空间 | 1.1 | L2 | null',
        '1.1.2 Rn中集合 | 1.1.2 | L3 | null',
        '2.3 极限与连续 | 2.3 | L2 | 11',
      ]);
    });

    test('点引导符：页码在正文 span 里时留在标题、printPage 为 null', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('1.1 函数......12', 100, 100, 700, 120),
        sp('1.2 极限与连续 ......', 100, 150, 700, 170),
      ]));
      expect(e.map(fmt).toList(), <String>[
        '1.1 函数......12 | 1.1 | L2 | null',
        '1.2 极限与连续 | 1.2 | L2 | null',
      ]);
    });

    test('页码缺失 / 习题 / 附录 的处理', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('1.3 多元函数', 100, 100, 600, 120),
        sp('习题1.3', 100, 150, 600, 170),
        sp('附录A 常用公式', 100, 200, 600, 220),
      ]));
      expect(e.map(fmt).toList(), <String>[
        '1.3 多元函数 | 1.3 | L2 | null',
        // Python 侧既有行为：习题段落没有标题时回落到 compact，于是编号出现两次。
        '习题1.3 习题1.3 | 1.3 | L2 | null',
        '附录A 常用公式 | A | L1 | null',
      ]);
    });

    test('跨行标题：续行没有编号，被整体丢弃（与 Python 一致）', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('1.2.3 向量值函数的', 100, 100, 600, 120),
        sp('微分与连续性', 100, 130, 400, 150),
        sp('1.2.4 偏导数', 100, 180, 600, 200),
      ]));
      expect(e.map(fmt).toList(), <String>[
        '1.2.3 向量值函数的 | 1.2.3 | L3 | null',
        '1.2.4 偏导数 | 1.2.4 | L3 | null',
      ]);
    });

    test('全角数字：编号保留原文、页码转成 int', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('１.２ 全角编号', 100, 100, 600, 120),
        sp('１２', 760, 100, 800, 120),
      ]));
      expect(e.map(fmt).toList(), <String>['１.２ 全角编号 | １.２ | L2 | 12']);
    });

    test('纯噪声行和空白行被跳过', () {
      final e = parseTocPage(pageOf(<Map<String, Object?>>[
        sp('·.．、，', 100, 100, 200, 118),
        sp('   ', 100, 130, 200, 148),
        sp('1.4 数量场的梯度', 100, 160, 600, 180),
      ]));
      expect(e.map(fmt).toList(), <String>['1.4 数量场的梯度 | 1.4 | L2 | null']);
    });
  });

  group('normNum', () {
    test('四种编号模式', () {
      expect(normNum('第1章多元函数'), '1');
      expect(normNum('第三章极限'), '3');
      expect(normNum('1.1.2 Rn'), '1.1.2');
      expect(normNum('习题1.3'), '1.3');
      expect(normNum('附录A常用公式'), 'A');
    });

    test('没有编号时返回 null', () {
      expect(normNum('封面'), isNull);
      expect(normNum('1 函数'), isNull); // 裸「1」不属于任何模式
      expect(normNum(''), isNull);
    });

    test('中文数字：十进制 "十" 记作 10，"一二三" 靠子串判定落到 1', () {
      expect(normNum('第十章'), '10');
      expect(normNum('第三章'), '3');
      // Python 用 raw in cn + cn.index(raw)，"一二三" 是 "零一二三四…" 的子串，
      // 于是命中的是子串起点（1）而不是 123。这里一比一照搬。
      expect(normNum('第一二三章'), '1');
      // "十二" 不是子串，也不是 ASCII 数字 -> 放弃（Python 同样返回 None）。
      expect(normNum('第十二章'), isNull);
      // "零" 不在 [0-9０-９一二三四五六七八九十] 里 -> 不匹配。
      expect(normNum('第零章'), isNull);
      // 全角数字按 isdigit() 原样返回。
      expect(normNum('第１０章'), '１０');
    });
  });

  group('findTocPages', () {
    test('命中：整词与跨 span 的「目录」', () {
      final pages = <Object?>[
        pageOf(<Map<String, Object?>>[sp('总目录', 0, 0, 10, 10)]),
        pageOf(<Map<String, Object?>>[sp('1.1 极限', 0, 0, 10, 10)]),
        pageOf(<Map<String, Object?>>[
          sp('目', 0, 0, 10, 10),
          sp('录', 5, 0, 15, 10),
        ]),
        pageOf(<Map<String, Object?>>[sp('目录', 0, 0, 10, 10)]),
      ];
      expect(findTocPages(pages), <int>[0, 2, 3]);
    });

    test('未命中 / maxScan 限制 / 非 Map 元素', () {
      final pages = <Object?>[
        pageOf(<Map<String, Object?>>[sp('前言', 0, 0, 10, 10)]),
        pageOf(<Map<String, Object?>>[sp('目录', 0, 0, 10, 10)]),
      ];
      expect(findTocPages(pages), <int>[1]);
      expect(findTocPages(pages, maxScan: 1), isEmpty);
      expect(findTocPages(<Object?>[]), isEmpty);
      expect(
        findTocPages(<Object?>[
          pageOf(<Map<String, Object?>>[]),
          null,
          pageOf(<Map<String, Object?>>[sp('目录', 0, 0, 1, 1)]),
        ]),
        <int>[2],
      );
    });
  });

  group('calibrateOffset', () {
    final outline = <TocNode>[
      TocNode('1.1 A', 2, page: 13),
      TocNode('1.2 B', 2, page: 20),
      TocNode('1.3 C', 2, page: 30),
      TocNode('1.4 D', 2, page: 40),
      TocNode('1.5 E', 2, page: 50),
      TocNode('1.6 F', 2, page: 60),
    ];
    List<TocEntry> entries(List<int> pages) => <TocEntry>[
      for (var i = 0; i < pages.length; i++)
        TocEntry(
          title: '1.' + (i + 1).toString() + ' x',
          num: '1.' + (i + 1).toString(),
          levelHint: 2,
          printPage: pages[i],
        ),
    ];

    test('恒定偏移 12 -> offset=12 / conf=1.0 / matched=6', () {
      final c = calibrateOffset(outline, entries(<int>[1, 8, 18, 28, 38, 48]));
      expect(c.offset, 12);
      expect(c.confidence, 1.0);
      expect(c.matched, 6);
    });

    test('匹配数 < 5 时不采纳（置信度照实返回）', () {
      final c = calibrateOffset(outline, entries(<int>[1, 8, 18, 28]));
      expect(c.offset, isNull);
      expect(c.confidence, 1.0);
      expect(c.matched, 4);
    });

    test('一个离群值：offset 仍取众数，置信度 0.833…', () {
      final c = calibrateOffset(outline, entries(<int>[1, 8, 18, 999, 38, 48]));
      expect(c.offset, 12);
      expect(c.confidence, closeTo(0.8333333333333334, 1e-12));
      expect(c.matched, 6);
    });

    test('置信度 < 0.5 时不采纳', () {
      final c = calibrateOffset(outline, entries(<int>[1, 2, 3, 4, 5]));
      expect(c.offset, isNull);
      expect(c.confidence, closeTo(0.2, 1e-12));
      expect(c.matched, 5);
    });

    test('空输入返回 (null, 0.0, 0)', () {
      final c = calibrateOffset(<TocNode>[], <TocEntry>[]);
      expect(c.offset, isNull);
      expect(c.confidence, 0.0);
      expect(c.matched, 0);
    });

    test('编号前缀回退：1.1.1.9 能对上 1.1.1', () {
      final c = calibrateOffset(<TocNode>[
        TocNode('1.1.1 deep', 3, page: 70),
      ], <TocEntry>[
        const TocEntry(title: 'x', num: '1.1.1.9', levelHint: 3, printPage: 58),
      ]);
      expect(c.matched, 1);
      expect(c.confidence, 1.0);
      expect(c.offset, isNull); // matched < 5
    });
  });

  group('buildTree', () {
    test('1 / 2 / 3 级与同级续行', () {
      final roots = buildTree(<TocNode>[
        TocNode('第1章 A', 1, page: 10),
        TocNode('1.1 B', 2, page: 11),
        TocNode('1.1.1 C', 3, page: 12),
        TocNode('1.2 D', 2, page: 20),
        TocNode('第2章 E', 1, page: 30),
        TocNode('2.1 F', 2, page: 31),
      ]);
      expect(roots.length, 2);
      expect(roots[0].title, '第1章 A');
      expect(
        roots[0].children.map((n) => n.title).toList(),
        <String>['1.1 B', '1.2 D'],
      );
      expect(roots[0].children[0].children.single.title, '1.1.1 C');
      expect(roots[1].children.single.title, '2.1 F');
      expect(roots[0].count(), 4);
      expect(roots[1].count(), 2);
    });

    test('空列表 -> 空树；print_page 一路带下去', () {
      expect(buildTree(<TocNode>[]), isEmpty);
      final roots = buildTree(<TocNode>[TocNode('A', 1, page: 10, printPage: 1)]);
      expect(roots.single.printPage, 1);
    });
  });

  group('cleanOutline / isJunkTitle', () {
    test('垃圾标题判定', () {
      expect(isJunkTitle('cov001.pdg'), isTrue);
      expect(isJunkTitle('!12.pdg'), isTrue);
      expect(isJunkTitle('123'), isTrue);
      expect(isJunkTitle('page'), isTrue);
      expect(isJunkTitle('page_12'), isTrue);
      expect(isJunkTitle('a.pdf'), isTrue);
      expect(isJunkTitle(''), isTrue);
      expect(isJunkTitle('   '), isTrue);
      expect(isJunkTitle('PNG'), isFalse);
      expect(isJunkTitle('1.1 标题'), isFalse);
    });

    test('删完重排 level，不出现 L1 -> L3 跳级', () {
      final out = cleanOutline(<TocNode>[
        TocNode('封面', 1, page: 1),
        TocNode('cov001.pdg', 2, page: 1),
        TocNode('123', 2, page: 2),
        TocNode('1.1 B', 3, page: 11),
      ]);
      expect(out.map((n) => n.level).toList(), <int>[1, 2]);
      expect(out.map((n) => n.title).toList(), <String>['封面', '1.1 B']);
    });
  });

  group('dedupePages', () {
    test('同一页只留第一条，page 为 null 的全留', () {
      final out = dedupePages(<TocNode>[
        TocNode('a', 1, page: 5),
        TocNode('b', 1, page: 5),
        TocNode('c', 1),
        TocNode('d', 1, page: 7),
      ]);
      expect(out.map((n) => n.title).toList(), <String>['a', 'c', 'd']);
    });
  });

  group('detectDrift / recalibrate', () {
    List<TocNode> series() => <TocNode>[
      for (var i = 0; i < 80; i++)
        TocNode(
          'n' + i.toString(),
          1,
          page: 100 + i + (i >= 40 ? 30 : 0),
          printPage: 100 + i,
        ),
    ];

    test('第 40 条起出现 30 页阶跃', () {
      final drifts = detectDrift(series());
      expect(drifts.length, 1);
      expect(drifts.single.index, 40);
      expect(drifts.single.oldOffset, 0);
      expect(drifts.single.newOffset, 30);
      expect(drifts.single.drift, 30);
    });

    test('recalibrate 按漂移点补回物理页', () {
      final nodes = series();
      final fixed = recalibrate(nodes, detectDrift(nodes));
      expect(fixed[0].page, 100);
      expect(fixed[40].page, 170);
      expect(fixed[79].page, 209);
      expect(fixed[40].printPage, 140);
    });

    test('没有漂移时原样返回', () {
      final nodes = series();
      expect(identical(recalibrate(nodes, <DriftPoint>[]), nodes), isTrue);
    });
  });

  group('nodesFromOutline', () {
    test('offset 给出时反推 print_page，未给则为 null', () {
      final nodes = <TocNode>[TocNode('A', 1, page: 13), TocNode('B', 1)];
      final withOffset = nodesFromOutline(nodes, offset: 12);
      expect(withOffset[0].printPage, 1);
      expect(withOffset[1].printPage, isNull);
      final without = nodesFromOutline(nodes);
      expect(without[0].printPage, isNull);
      expect(without[0].page, 13);
    });
  });
}
