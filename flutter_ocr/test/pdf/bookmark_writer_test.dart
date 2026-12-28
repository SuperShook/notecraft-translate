// bookmark_writer 的纯计算单元测试：层级复算 + 目录页点击区换算。
//
// 这里不碰 70 MB 真书（那是 ocr_test/bin/bookmark_writer_e2e.dart 的活），
// 只用合成 spans 钉住两个容易改坏的地方：
//   * 跳过的节点不占位，剩余节点的 level 要复算成 PDF 里实际读回来的层级；
//   * 像素 -> 点、y 方向的换算（计划矩形是"左上原点、y 向下"，写前才翻）。
import 'package:flutter_ocr/pdf/bookmark_writer.dart';
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(String text, double x0, double y0, double x1, double y1) =>
    <String, Object?>{'text': text, 'bbox_px': <double>[x0, y0, x1, y1]};

Map<String, Object?> _page(List<Map<String, Object?>> spans) =>
    <String, Object?>{'spans': spans};

void main() {
  group('flattenTocNodes 层级复算', () {
    test('祖先被跳过时，孙节点提到顶层，同级仍是同级', () {
      final roots = <TocNode>[
        TocNode(
          '第1章',
          1,
          children: <TocNode>[
            TocNode(
              '1.1',
              2,
              children: <TocNode>[
                TocNode('1.1.1', 3),
                TocNode('1.1.5', 3, page: 6),
              ],
            ),
            TocNode('1.2', 2, page: 7),
          ],
        ),
      ];
      final plans = flattenTocNodes(roots, pageCount: 348);
      expect(plans.bookmarks.length, 2);
      // 1.1.5 的 L1/L2 祖先都没有目标页 -> 只能落在顶层
      expect(plans.bookmarks[0].title, '1.1.5');
      expect(plans.bookmarks[0].level, 1);
      expect(plans.bookmarks[0].pageIndex, 5);
      // 1.2 与 1.1 同级，因此也是顶层
      expect(plans.bookmarks[1].title, '1.2');
      expect(plans.bookmarks[1].level, 1);
      expect(plans.warnings.length, 3);
    });

    test('page=null / page<1 / 越界 一律跳过并记 warning，不当成第 1 页', () {
      final roots = <TocNode>[
        TocNode('a', 1),
        TocNode('b', 1, page: 0),
        TocNode('c', 1, page: 349),
        TocNode('d', 1, page: 1),
      ];
      final plans = flattenTocNodes(roots, pageCount: 348);
      expect(plans.bookmarks.length, 1);
      expect(plans.bookmarks.single.title, 'd');
      expect(plans.bookmarks.single.pageIndex, 0);
      expect(plans.warnings.length, 3);
    });

    test('未跳过的三层树原样保留层级', () {
      final roots = <TocNode>[
        TocNode(
          '第1章',
          1,
          page: 10,
          children: <TocNode>[
            TocNode(
              '1.1',
              2,
              page: 11,
              children: <TocNode>[TocNode('1.1.1', 3, page: 12)],
            ),
          ],
        ),
      ];
      final plans = flattenTocNodes(roots);
      expect(plans.bookmarks.map((b) => b.level).toList(), <int>[1, 2, 3]);
      expect(plans.bookmarks.map((b) => b.pageIndex).toList(), <int>[9, 10, 11]);
    });
  });

  group('planTocLinks 点击区换算', () {
    test('整行宽度 + 上下各扩 3pt，像素按 72/dpi 折算', () {
      // 目录页：两行条目，右边各带印刷页码。第 2 行故意不给页码（模拟 OCR 掉字）。
      final spans = <Object?>[
        _page(<Map<String, Object?>>[
          _span('目录', 100, 100, 200, 140),
          _span('1.1 函数', 800, 2000, 3000, 2100),
          _span('12', 3400, 2000, 3500, 2100),
          _span('1.2 极限', 800, 2400, 3000, 2500),
        ]),
      ];
      final set = planTocLinks(spansByPage: spans, dpi: 200, pageCount: 348);
      expect(set.tocPageIndices, <int>[0]);
      // "目录"两字不是条目；1.2 那行没有页码，跳过
      expect(set.links.length, 1);
      expect(set.warnings.length, 1);

      final link = set.links.single;
      expect(link.fromPageIndex, 0);
      expect(link.targetPageIndex, 11); // 印刷第 12 页 -> 0-based 11
      // x：本页条目行的 min x0=800 / max x1=3500（含页码那个 span），各留 4pt
      const s = 72.0 / 200.0; // 0.36 pt/px
      expect(link.rect.left, closeTo(800 * s - 4, 1e-9));
      expect(link.rect.right, closeTo(3500 * s + 4, 1e-9));
      // y：第 1 行（第一行）的 y0=2000 / y1=2100，上下各扩 3pt
      expect(link.rect.top, closeTo(2000 * s - 3, 1e-9));
      expect(link.rect.bottom, closeTo(2100 * s + 3, 1e-9));
      expect(link.rect.width, closeTo(2700 * s + 8, 1e-9));
      expect(link.rect.height, closeTo(100 * s + 6, 1e-9));
    });

    test('校准偏移直接加在印刷页码上', () {
      final spans = <Object?>[
        _page(<Map<String, Object?>>[
          _span('目录', 100, 100, 200, 140),
          _span('1.1 函数', 800, 2000, 3000, 2100),
          _span('12', 3400, 2000, 3500, 2100),
        ]),
      ];
      final set = planTocLinks(
        spansByPage: spans,
        dpi: 200,
        calibrationOffset: 12,
        pageCount: 348,
      );
      expect(set.links.single.targetPageIndex, 23); // 12 + 12 - 1
    });

    test('目标页越界的条目跳过', () {
      final spans = <Object?>[
        _page(<Map<String, Object?>>[
          _span('目录', 100, 100, 200, 140),
          _span('1.1 函数', 800, 2000, 3000, 2100),
          _span('400', 3400, 2000, 3500, 2100),
        ]),
      ];
      final set = planTocLinks(spansByPage: spans, dpi: 200, pageCount: 348);
      expect(set.links, isEmpty);
      expect(set.warnings.single, contains('越界'));
    });

    test('多差值：印刷页码回落时切到第二个差值（与书签共用规则）', () {
      // 6 行目录：正文印 1,2,3，附录重新起编也印 1,2,3。
      // 差值 27（正文）/ 100（附录）-> 目标 0-based 页 27,28,29 / 100,101,102。
      // 只关心「几条低页 + 几条高页」这套集合，故排序后比，不受解析出的层级顺序影响。
      final spans = <Object?>[
        _page(<Map<String, Object?>>[
          _span('1.1 甲', 800, 2000, 3000, 2100),
          _span('1', 3400, 2000, 3500, 2100),
          _span('1.2 乙', 800, 2400, 3000, 2500),
          _span('2', 3400, 2400, 3500, 2500),
          _span('1.3 丙', 800, 2800, 3000, 2900),
          _span('3', 3400, 2800, 3500, 2900),
          _span('2.1 丁', 800, 3200, 3000, 3300),
          _span('1', 3400, 3200, 3500, 3300),
          _span('2.2 戊', 800, 3600, 3000, 3700),
          _span('2', 3400, 3600, 3500, 3700),
          _span('2.3 己', 800, 4000, 3000, 4100),
          _span('3', 3400, 4000, 3500, 4100),
        ]),
      ];
      final set = planTocLinks(
        spansByPage: spans,
        dpi: 200,
        pageOffsetDeltas: const <int>[27, 100],
        tocPages: const <int>[0],
        pageCount: 400,
      );
      final targets = set.links.map((l) => l.targetPageIndex).toList()..sort();
      expect(set.links.length, 6, reason: '6 行都应生成内链');
      expect(targets, <int>[27, 28, 29, 100, 101, 102]);

      // 只填 1 个差值时不启用多段规则，走纯加法老路径（零回归的闸门）。
      final single = planTocLinks(
        spansByPage: spans,
        dpi: 200,
        pageOffsetDeltas: const <int>[27],
        calibrationOffset: 27,
        tocPages: const <int>[0],
        pageCount: 400,
      );
      final singleTargets =
          single.links.map((l) => l.targetPageIndex).toList()..sort();
      expect(singleTargets, <int>[27, 27, 28, 28, 29, 29]);
    });
  });
}
