// 目录页自身书签：**我们新增的行为**（toc_forge 源码没有）。
//
// 解析器照搬源码的 ignore_titles，识别目录条目时会主动跳过「目录/目次」这一行，
// 于是书签树直接从第一章开始，用户想回目录只能翻页。ensureTocSelfBookmark 负责
// 在树的最前面补一条指向第一个目录页的书签——但不许重复添加。
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(String text, double height) => <String, Object?>{
  'text': text,
  'bbox_px': <double>[100, 100, 300, 100 + height],
  'conf': 0.99,
};

Map<String, Object?> _page(int index, List<Map<String, Object?>> spans) =>
    <String, Object?>{
      'schema': 'ocrpdf.spans/1',
      'page_index': index,
      'spans': spans,
    };

void main() {
  group('ensureTocSelfBookmark', () {
    test('目录里没写目录页：首条书签是「目录」，目标 = 第一个目录页', () {
      final List<Object?> spans = <Object?>[
        _page(0, <Map<String, Object?>>[_span('第一章 总则', 20)]),
        _page(10, <Map<String, Object?>>[
          _span('目 录', 48), // 目录页自己的大标题
          _span('xviii 目录', 12), // 页眉残留（更小，不该被选中）
          _span('第一章 总则 …… 1', 14),
        ]),
      ];
      final List<TocNode> roots = <TocNode>[
        TocNode('第一章 总则', 1, page: 20, printPage: 1),
        TocNode('第二章 细则', 1, page: 40, printPage: 21),
      ];
      final List<String> warnings = <String>[];
      final List<TocNode> out = ensureTocSelfBookmark(
        roots,
        tocPages: <int>[11, 12],
        spansByPage: spans,
        warnings: warnings,
      );
      expect(out.length, roots.length + 1);
      // 书签标题取「剥掉页眉/噪声后」的文本，不是带空格的原样版面。
      expect(out.first.title, '目录');
      expect(out.first.level, 1);
      expect(out.first.page, 11, reason: '目标必须是 0-based 目录页 +1 的物理页');
      expect(out.first.children, isEmpty, reason: '目录页自己的书签不带子项');
      expect(out.sublist(1).map((TocNode n) => n.title), <String>['第一章 总则', '第二章 细则']);
      expect(warnings.any((String w) => w.contains('我们新增')), isTrue);
    });

    test('识别不到目录页标题时退回「目录」', () {
      final List<Object?> spans = <Object?>[
        _page(4, <Map<String, Object?>>[_span('第一章 总则 …… 1', 14)]),
      ];
      final List<TocNode> out = ensureTocSelfBookmark(
        <TocNode>[TocNode('第一章 总则', 1, page: 20)],
        tocPages: <int>[5],
        spansByPage: spans,
      );
      expect(out.first.title, '目录');
      expect(out.first.page, 5);
    });

    test('英文目录页印的是 Contents：标题就用它', () {
      final List<Object?> spans = <Object?>[
        _page(2, <Map<String, Object?>>[_span('Contents', 40)]),
      ];
      final List<TocNode> out = ensureTocSelfBookmark(
        <TocNode>[TocNode('Preface', 1, page: 9)],
        tocPages: <int>[3],
        spansByPage: spans,
      );
      expect(out.first.title, 'Contents');
    });

    test('已经有指向目录页的条目：不重复添加（顶层）', () {
      final List<TocNode> roots = <TocNode>[
        TocNode('目录', 1, page: 11),
        TocNode('第一章', 1, page: 20),
      ];
      final List<TocNode> out = ensureTocSelfBookmark(
        roots,
        tocPages: <int>[11, 12],
        spansByPage: <Object?>[_page(10, <Map<String, Object?>>[_span('目录', 40)])],
      );
      expect(identical(out, roots), isTrue, reason: '不该新建一份树');
      expect(out.where((TocNode n) => n.page == 11).length, 1);
    });

    test('已经有指向目录页的条目：不重复添加（深层子节点）', () {
      final List<TocNode> roots = <TocNode>[
        TocNode(
          '前言',
          1,
          page: 9,
          children: <TocNode>[TocNode('目录', 2, page: 12)],
        ),
      ];
      final List<TocNode> out = ensureTocSelfBookmark(roots, tocPages: <int>[11, 12]);
      expect(out.length, 1);
      expect(out.first.title, '前言');
    });

    test('开关关闭 / 没找到目录页：都不加', () {
      final List<TocNode> roots = <TocNode>[TocNode('第一章', 1, page: 20)];
      expect(
        ensureTocSelfBookmark(roots, tocPages: <int>[11], enabled: false).length,
        1,
      );
      expect(ensureTocSelfBookmark(roots, tocPages: const <int>[]).length, 1);
    });

    test('tocSelfTitleFromSpans 剥掉页眉前缀后仍能认出「目录」', () {
      final List<Object?> spans = <Object?>[
        _page(7, <Map<String, Object?>>[
          _span('Xviii|目录', 30),
          _span('目次', 26),
        ]),
      ];
      // 两条都是合法候选，字高更大的胜出；返回值剥掉了页眉前缀。
      expect(tocSelfTitleFromSpans(spans, 7), '目录');
      expect(tocSelfTitleFromSpans(spans, 99), isNull);
    });
  });
}
