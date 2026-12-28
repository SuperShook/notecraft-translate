// 两处"新行为"的回归测试（此前只有真书 e2e 覆盖，改坏了不会被发现）：
//
//   1. planTocLinks 的段表口径 —— 不传 pageSegments 时自己用
//      buildPageMapFromSpans(spansByPage) 建表（缺口 B）。
//      改造前的 bug：不传时内链目标是印刷页，实测偏 21 页（《宏观经济学二十五讲》
//      写成了 16/16/16，应为 37/37/37）。这里用合成书钉住"不传 == 显式传入"，
//      并用 pageMapSource 区分 external / selfBuilt / none 三条口径。
//
//   2. findTocPages 的续页判据（_isTocStylePage）按「行」而不是按「span」统计。
//      旧口径下 p21 是 19/33 = 57.6% < 60% -> 整页丢掉，少 13 条目录条目；
//      新口径 13/14 = 92.9% -> 收进来（门槛仍是 0.6，没为某本书下调）。
//      _isTocStylePage 是私有的，全部通过公开的 findTocPages 间接验证。
//
// 坐标口径与 toc_page_map_test.dart / bookmark_writer_test.dart 一致（px，
// spans.json 的 bbox_px），不碰真书、不碰 pdfium。
import 'package:flutter_ocr/pdf/bookmark_writer.dart';
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(
  String text,
  double x0,
  double y0,
  double x1,
  double y1,
) => <String, Object?>{
  'text': text,
  'bbox_px': <double>[x0, y0, x1, y1],
};

Map<String, Object?> _page(List<Object?> spans) =>
    <String, Object?>{'spans': spans};

/// 正文占位块：给页宽/页高估计一个来源，且**不含数字**（不会被当成页码候选）。
Map<String, Object?> _body() => _span('正文占位一行文字', 800, 200, 3000, 1900);

/// 页脚的印刷页码：奇数页靠右、偶数页靠左（镜像），y 落在下部窄带里。
Map<String, Object?> _foot(int printed, int pdfPage) {
  final cx = pdfPage.isOdd ? 3400.0 : 400.0;
  return _span(printed.toString(), cx - 20, 2000, cx + 20, 2100);
}

/// 一页：正文 + 可选页脚页码。
Map<String, Object?> _bodyPage({Map<String, Object?>? foot}) =>
    _page(<Object?>[_body(), if (foot != null) foot]);

/// 一页目录：标题「目录」+ [printedPages] 各一条「标题 span + 独立页码 span」。
Map<String, Object?> _tocPage(List<int> printedPages) => _page(<Object?>[
  _span('目录', 100, 100, 200, 140),
  for (var i = 0; i < printedPages.length; i++) ...<Object?>[
    _span(
      (i + 1).toString() + '.1 某某节',
      800,
      300 + i * 200.0,
      3000,
      340 + i * 200.0,
    ),
    _span(
      printedPages[i].toString(),
      3400,
      300 + i * 200.0,
      3500,
      340 + i * 200.0,
    ),
  ],
]);

/// 目录页引用的印刷页码（三条）。
const List<int> _tocPrintedPages = <int>[3, 6, 12];

/// 32 页的合成书：物理 1..12 是前置页（不印页码），13..32 印 1..20
/// （恒定偏移 +12，与 toc_page_map_test.dart 的真书用例同构）；p2 换成目录页。
List<Object?> _bookWithToc() {
  final pages = <Object?>[];
  for (var p = 1; p <= 32; p++) {
    pages.add(_bodyPage(foot: p >= 13 ? _foot(p - 12, p) : null));
  }
  pages[1] = _tocPage(_tocPrintedPages);
  return pages;
}

/// 与 _bookWithToc 同构、且 buildPageMapFromSpans 实际会切出来的表。
const PageSegment _expectedSegment = PageSegment(
  printedStart: 1,
  pdfStart: 13,
  printedEnd: 20,
);

/// 目录行：标题 span +（可选）右侧独立页码 span。行距 60、行高 30，
/// 远大于 mergeLineSpans 的 y 容差（30 * 0.6 = 18），一行不会被并进另一行。
List<Object?> _tocLine(String title, String? num, double y) => <Object?>[
  _span(title, 100, y, 600, y + 30),
  if (num != null) _span(num, 840, y, 900, y + 30),
];

/// 旧口径（改造前）：按 span 统计「自己以数字结尾」的比例。
///
/// 只在本测试里复现用来对照——lib 里已经没有这个判据了，但把它的比例钉下来，
/// 才能证明新判据真的解开了旧判据解不开的那一页。
double _spanLevelDigitRatio(Map<String, Object?> page) {
  final spans = page['spans'];
  if (spans is! List) return 0;
  var hit = 0;
  var total = 0;
  for (final s in spans) {
    if (s is! Map) continue;
    final t = (s['text'] as String? ?? '').trim();
    if (t.isEmpty) continue;
    total++;
    if (RegExp(r'\p{Nd}' + r'$', unicode: true).hasMatch(t)) hit++;
  }
  return total == 0 ? 0 : hit / total;
}

void main() {
  group('planTocLinks 段表口径', () {
    test('传入 pageSegments：内链目标是物理页，pageMapSource = external', () {
      final set = planTocLinks(
        spansByPage: _bookWithToc(),
        pageSegments: const <PageSegment>[_expectedSegment],
      );

      expect(set.pageMapSource, PageMapSource.external);
      expect(set.pageSegments, const <PageSegment>[_expectedSegment]);
      expect(set.warnings, isEmpty);

      // 印刷 3/6/12 -> 物理 15/18/24 -> 0-based 14/17/23
      expect(
        set.links.map((l) => l.targetPageIndex).toList(),
        <int>[14, 17, 23],
      );
      // 没有落到「印刷页」（3/6/12 -> 0-based 2/5/11）上
      expect(set.links.first.targetPageIndex, isNot(2));
      expect(set.links.map((l) => l.fromPageIndex).toSet(), <int>{1});
    });

    test('不传 pageSegments：自建段表，结果与显式传入逐条相同', () {
      final explicit = planTocLinks(
        spansByPage: _bookWithToc(),
        pageSegments: const <PageSegment>[_expectedSegment],
      );
      final selfBuilt = planTocLinks(spansByPage: _bookWithToc());

      expect(selfBuilt.pageMapSource, PageMapSource.selfBuilt);
      // 自建的表要回填到结果里，验收可直接复核
      expect(selfBuilt.pageSegments, const <PageSegment>[_expectedSegment]);
      expect(selfBuilt.pageSegments.single.offset, 12);
      expect(selfBuilt.pageMapSummary, contains('自建'));
      expect(explicit.pageMapSource, PageMapSource.external);

      // 逐条相同：起点页 / 目标页 / 标题 / 点击矩形 / 行 bbox
      expect(selfBuilt.links.length, explicit.links.length);
      expect(selfBuilt.warnings, explicit.warnings);
      expect(selfBuilt.tocPageIndices, explicit.tocPageIndices);
      for (var i = 0; i < explicit.links.length; i++) {
        final a = explicit.links[i];
        final b = selfBuilt.links[i];
        expect(b.fromPageIndex, a.fromPageIndex, reason: '第 ' + i.toString() + ' 条起点页');
        expect(b.targetPageIndex, a.targetPageIndex, reason: '第 ' + i.toString() + ' 条目标页');
        expect(b.title, a.title, reason: '第 ' + i.toString() + ' 条标题');
        expect(b.rect, a.rect, reason: '第 ' + i.toString() + ' 条点击矩形');
        expect(b.lineBboxPx, a.lineBboxPx, reason: '第 ' + i.toString() + ' 条行 bbox');
      }
      // 关键回归：目标页是物理页（15/18/24），不是印刷页（3/6/12）
      expect(
        selfBuilt.links.map((l) => l.targetPageIndex).toList(),
        <int>[14, 17, 23],
      );
    });

    test('spansByPage 里没有页码：段表为空 -> none，退回校准偏移且不崩', () {
      // 三页书，唯一的数字 span 是目录条目自己的印刷页码（同一页 -> 凑不出段）
      final pages = <Object?>[
        _tocPage(_tocPrintedPages),
        _bodyPage(),
        _bodyPage(),
      ];
      final set = planTocLinks(
        spansByPage: pages,
        calibrationOffset: 3,
        pageCount: 32,
      );

      expect(set.pageMapSource, PageMapSource.none);
      expect(set.pageSegments, isEmpty);
      expect(set.pageMapSummary, contains('无'));
      // 退回旧口径：印刷页码 + 校准偏移（3/6/12 -> 5/8/14），不是自建的物理页
      expect(
        set.links.map((l) => l.targetPageIndex).toList(),
        <int>[5, 8, 14],
      );
      expect(set.warnings, isEmpty);
    });

    test('传空 pageSegments 等同于不传（走自建）', () {
      final set = planTocLinks(
        spansByPage: _bookWithToc(),
        pageSegments: const <PageSegment>[],
      );
      expect(set.pageMapSource, PageMapSource.selfBuilt);
      expect(
        set.links.map((l) => l.targetPageIndex).toList(),
        <int>[14, 17, 23],
      );
    });
  });

  group('findTocPages 续页判据（按行统计）', () {
    test('标题/页码是两个独立 span 的目录页被判为续页', () {
      // p21 形态：14 行，13 行的末尾有独立页码 span（第 8 行是折行的续行，无页码）
      final cont = <Object?>[];
      for (var i = 0; i < 14; i++) {
        final y = 300 + i * 60.0;
        if (i == 7) {
          cont.addAll(_tocLine('某某节的第二部分（折行）', null, y));
        } else {
          cont.addAll(_tocLine('24.' + (i + 2).toString() + ' 某某节', (124 + i).toString(), y));
        }
      }
      final pages = <Object?>[
        _page(<Object?>[_span('目录', 100, 100, 300, 140)]),
        _page(cont),
      ];

      // 按行：13/14 = 92.9% >= 0.6 -> 收进续页
      expect(findTocPages(pages), <int>[0, 1]);
      // 同一份数据按旧口径（按 span）只有 13/27 = 48.1% -> 会被判成正文页
      expect(_spanLevelDigitRatio(_page(cont)), lessThan(0.6));
    });

    test('正文页（长句 span，末尾没有独立数字）判为 false 并中断续页传播', () {
      final bodyLines = <Object?>[];
      for (var i = 0; i < 6; i++) {
        final y = 300 + i * 100.0;
        bodyLines.add(
          _span(
            '这是正文的第' + (i + 1).toString() + '段，讲的是某个概念从何而来、又被谁改写过，句子很长。',
            100,
            y,
            900,
            y + 40,
          ),
        );
      }
      final pages = <Object?>[
        _page(<Object?>[_span('目录', 100, 100, 300, 140)]),
        _page(bodyLines),
        // 后面紧跟一页"像目录页"的页：只有正文页判 false 才会停在它前面
        _page(<Object?>[
          for (var i = 0; i < 6; i++)
            ..._tocLine('1.' + (i + 1).toString() + ' 某某节', (10 + i).toString(), 300 + i * 60.0),
        ]),
      ];

      // 第 1 页是正文 -> 只有确认页 p0
      expect(findTocPages(pages), <int>[0]);
    });

    test('p21 回归：旧口径（按 span）不足 60% 会被丢，新口径（按行）留下', () {
      // 真书 p21：33 个 span 里 19 个以数字结尾（57.6% < 60%，整页丢，少 13 条），
      // 14 行里 13 行命中（92.9% >= 60%，收进来）。
      // 这里造同构的一页，把两种统计单位的差异直接摆出来：
      //   行 1..10  [标题, 页码]                  -> span 命中 +1 / 行命中 +1
      //   行 11..12 [标题, '……141' 式页码, '·']    -> 末两 span 命中（容忍尾部小块）
      //   行 13     [标题, 页码]                  -> span 命中 +1 / 行命中 +1
      //   行 14     [标题里粘着页码 '出版后记 155'] -> 旧口径算命中，新口径不算
      final p21 = <Object?>[];
      var line = 0;
      double nextY() => 300 + (line++) * 60.0;
      for (var i = 0; i < 10; i++) {
        p21.addAll(_tocLine('24.' + (i + 2).toString() + ' 某某节', (124 + i).toString(), nextY()));
      }
      for (var i = 0; i < 2; i++) {
        final y = nextY();
        p21.addAll(<Object?>[
          _span('24.' + (i + 12).toString() + ' 某某节', 100, y, 700, y + 30),
          _span('……' + (140 + i).toString(), 720, y, 830, y + 30),
          _span('·', 840, y, 850, y + 30),
        ]);
      }
      final y13 = nextY();
      p21.addAll(_tocLine('24.14 某某节', '152', y13));
      final y14 = nextY();
      p21.addAll(<Object?>[_span('出版后记 155', 100, y14, 600, y14 + 30)]);

      final page = _page(p21);
      expect(p21.length, 29); // 10*2 + 2*3 + 2 + 1
      // 旧口径（按 span）：14/29 = 48.3% -> 旧口径整页丢
      expect(_spanLevelDigitRatio(page), lessThan(0.6));
      // 新口径：按合并行统计 13/14 = 92.9% >= 0.6
      final lines = mergeLineSpans(<String, Object?>{'spans': p21});
      expect(lines.length, 14);

      final pages = <Object?>[
        _page(<Object?>[_span('目录', 100, 100, 300, 140)]),
        page,
      ];
      expect(findTocPages(pages), <int>[0, 1]);
    });

    test('页码在左、／分隔的老式排版（341／第二十章）按行首页码命中', () {
      final pages = <Object?>[
        _page(<Object?>[_span('目录', 100, 100, 300, 140)]),
        _page(<Object?>[
          for (var i = 0; i < 4; i++)
            _span(
              (341 + i).toString() + '／第' + (20 + i).toString() + '章 某某',
              100,
              300 + i * 60.0,
              900,
              330 + i * 60.0,
            ),
        ]),
      ];

      expect(findTocPages(pages), <int>[0, 1]);
    });

    test('标题与页码粘在同一个 span、以 / 或 ／ 收尾也算目录页', () {
      // 《英文观止》（193 页）p8 形态：整页 23 行，其中 22 行是
      //   「第七章英文翻译中的最后一步：定状的汉化/30」
      // 标题与页码并进**一个** span，页码不独立成块 —— 前两条判据（行首 页码／、
      // 行尾独立数字 span）在这份数据上一行都命中不了：旧实现整页丢，条目 19 条
      // （应有 41 条），内链同样只有 19/41。
      final cont = <Object?>[];
      for (var i = 0; i < 22; i++) {
        final y = 300 + i * 60.0;
        cont.add(
          _span(
            '第' + (7 + i ~/ 10).toString() + '章某某：定状的汉化' +
                (i.isEven ? '/' : '／') + (30 + i).toString(),
            150,
            y,
            1000,
            y + 30,
          ),
        );
      }
      // 页脚那块孤立的罗马数字不命中（真书 p8 唯一的漏，22/23 = 95.7%）。
      cont.add(_span('VI', 160, 300 + 22 * 60.0, 210, 360 + 22 * 60.0));

      final lines = mergeLineSpans(<String, Object?>{'spans': cont});
      expect(lines.length, 23);
      // 行尾没有一块是「纯数字 / 点号+数字」——旧的第二条判据确实是 0 命中。
      final tailNum = RegExp(r'^[.．·…]*\p{Nd}{1,4}$', unicode: true);
      for (final ln in lines) {
        final parts = <String>[
          for (final p in ln.parts)
            if (pyStrip(p.text).isNotEmpty) pyStrip(p.text),
        ];
        expect(tailNum.hasMatch(parts.last), isFalse);
      }

      final pages = <Object?>[
        _page(<Object?>[_span('目录', 100, 100, 300, 140)]),
        _page(cont),
      ];
      // 新判据 22/23 = 95.7% >= 0.6 -> 收进续页（真书 tocPages 从 [7] 变 [7,8]）。
      expect(findTocPages(pages), <int>[0, 1]);
    });
  });
}
