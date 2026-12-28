import 'package:flutter_ocr/toc/manual_toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(String t, double x0, double y0, double x1, double y1) =>
    <String, Object?>{'text': t, 'bbox_px': <double>[x0, y0, x1, y1]};

Map<String, Object?> _page(List<Map<String, Object?>> spans) =>
    <String, Object?>{'spans': spans};

void main() {
  test('解析：点线 / 行尾页码 / 编号层级 / 纯数字行丢弃', () {
    final lines = parseManualTocText([
      '第1章 游戏制作概述........ 1',
      '  1.1 什么是游戏 … 2',
      '（一）引擎选择  3',
      '随便一个标题 12',
      '999',
    ].join('\n'));
    expect(lines.length, 4);
    expect(lines.map((e) => e.title).toList(),
        <String>['第1章 游戏制作概述', '1.1 什么是游戏', '（一）引擎选择', '随便一个标题']);
    expect(lines.map((e) => e.printPage).toList(), <int?>[1, 2, 3, 12]);
    expect(lines.map((e) => e.level).toList(), <int>[1, 2, 2, 1]);
  });

  test('差值：单值纯加 / 负数 / 多段回落 / 越界置 null', () {
    List<ManualTocLine> mk() => parseManualTocText(
        '第1章 甲 1\n1.1 乙 2\n第2章 丙 3',
    );
    final a = mk();
    applyManualTocPages(a, deltas: <int>[27], pageCount: 60);
    expect(a.map((e) => e.pdfPage).toList(), <int?>[28, 29, 30]);
    final b = mk();
    applyManualTocPages(b, deltas: <int>[-2], pageCount: 60);
    expect(b.first.pdfPage, null, reason: '1-2=-1 越界');
    expect(b.last.pdfPage, 1);
    final c = parseManualTocText('甲 1\n乙 2\n丙 3\n丁 1\n戊 2');
    applyManualTocPages(c, deltas: <int>[27, 100], pageCount: 200);
    expect(c.map((e) => e.pdfPage).toList(), <int?>[28, 29, 30, 101, 102]);
    final d = mk();
    applyManualTocPages(d, deltas: <int>[27], pageCount: 3);
    expect(d.map((e) => e.pdfPage).toList(), <int?>[null, null, null]);
  });

  test('层级：跳级压平，page 用换算后的 1-based PDF 页', () {
    final lines = <ManualTocLine>[
      ManualTocLine(title: '第一章', level: 1, printPage: 1, pdfPage: 28),
      ManualTocLine(title: '1.1 小节', level: 2, printPage: 2, pdfPage: 29),
      ManualTocLine(title: '1.1.1 细目', level: 3, printPage: 3, pdfPage: 30),
      ManualTocLine(title: '第二章', level: 1, printPage: 4, pdfPage: 31),
    ];
    final roots = buildManualTocTree(lines);
    expect(roots.length, 2);
    expect(roots[0].children.length, 1);
    expect(roots[0].children[0].children.length, 1);
    expect(roots[0].children[0].level, 2);
    expect(roots[0].children[0].children[0].level, 3);
    expect(roots[1].page, 31);
    expect(roots[0].titleSource, 'manual');
    // 跳级：level 5 直接排在 level 1 后面只能落到 2。
    final jump = buildManualTocTree(<ManualTocLine>[
      ManualTocLine(title: 'A', level: 1, pdfPage: 1),
      ManualTocLine(title: 'B', level: 5, pdfPage: 2),
    ]);
    expect(jump[0].children[0].level, 2);
  });

  test('B 模式：OCR 字框 + 人工目标页，逐行对齐', () {
    final spans = <Object?>[
      _page(<Map<String, Object?>>[
        _span('第1章 游戏制作概述 1', 20, 30, 300, 45),
        _span('1.1 什么是游戏 2', 30, 70, 300, 85),
        _span('第2章 策划 12', 20, 110, 300, 125),
      ]),
    ];
    final lines = parseManualTocText(
        '第1章 游戏制作概述 1\n1.1 什么是游戏 2\n第2章 策划 12');
    applyManualTocPages(lines, deltas: <int>[27], pageCount: 60);
    final plans = planManualTocLinks(
      spansByPage: spans,
      tocPages: <int>[0],
      lines: lines,
      dpi: 100,
      pageCount: 60,
    );
    expect(plans.length, 3);
    expect(plans.map((p) => p.targetPageIndex).toList(), <int>[27, 28, 38]);
    expect(plans.map((p) => p.title).toList(),
        <String>['第1章 游戏制作概述', '1.1 什么是游戏', '第2章 策划']);
    // double 乘 72/100 会有 ~1e-15 的尾差，逐个坐标比。
    expect(plans.first.rect.left, closeTo(10.4, 1e-9));
    expect(plans.first.rect.top, closeTo(18.6, 1e-9));
    expect(plans.first.rect.right, closeTo(220.0, 1e-9));
    expect(plans.first.rect.bottom, closeTo(35.4, 1e-9));
    expect(plans.first.fromPageIndex, 0);
    expect(plans.first.lineBboxPx, <double>[20, 30, 300, 45]);
  });

  test('B 模式：对不上的 OCR 行跳过，不把后面整体错位', () {
    final spans = <Object?>[
      _page(<Map<String, Object?>>[
        _span('第1章 游戏制作概述 1', 20, 30, 300, 45),
        _span('完全不相干的 ZZZZ 2', 30, 70, 300, 85),
        _span('第2章 策划 12', 20, 110, 300, 125),
      ]),
    ];
    final lines = parseManualTocText('第1章 游戏制作概述 1\n1.1 什么是游戏 2\n第2章 策划 12');
    applyManualTocPages(lines, deltas: <int>[27], pageCount: 60);
    final plans = planManualTocLinks(
        spansByPage: spans, tocPages: <int>[0], lines: lines, dpi: 100, pageCount: 60);
    expect(plans.map((p) => p.title).toList(),
        <String>['第1章 游戏制作概述', '第2章 策划']);
    expect(plans.last.targetPageIndex, 38);
  });

  test('标题相似度：归一后字符集合交集 / 较短一方', () {
    expect(manualTitleSimilarity('第1章 游戏制作概述', '第1章 游戏制作概述'), 1.0);
    expect(manualTitleSimilarity('abc', 'xyz'), 0.0);
    expect(manualTitleSimilarity('第一章  导论', '第一章导论'), 1.0);
  });
}
