import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';

TranslateBlock _blk(
  String id,
  BlockKind kind,
  String text, {
  List<double> bbox = const <double>[37, 100, 246, 130],
  List<List<double>>? lines,
  double size = 10,
}) {
  return TranslateBlock(
    id: id,
    page: 0,
    kind: kind,
    bboxPx: <double>[for (final v in bbox) v * 200 / 72],
    bboxPt: bbox,
    linesPt: lines ?? <List<double>>[bbox],
    sourceText: text,
    spanIds: const <String>[],
    fontSizePt: size,
  );
}

void main() {
  group('计划层（照 PaperBridge translatePdf.ts 移植）', () {
    test('checkTranslation：空 / 占位符 / 数字 / 相同 / 中文 / 过短 / 标签清理', () {
      expect(checkTranslation('x', 0, '   ').status, 'empty');
      expect(
        checkTranslation('a {v0} b {v1}', 2, '甲 {v0}').status,
        'placeholder',
      );
      expect(
        checkTranslation('a {v0} b {v1}', 2, '甲 {v0} 乙 {v0}').status,
        'placeholder',
      );
      expect(
        checkTranslation('a {v0}', 1, '甲 {v0} 乙 {v1}').status,
        'placeholder',
      );
      final l = checkTranslation('a {v0}', 1, '甲 {v0} 乙 {v1}', lenient: true);
      expect(l.ok, isTrue);
      expect(l.text.contains('{v1}'), isFalse);
      expect(
        checkTranslation('Chapter 7 has 25 pages.', 0, '这一章有很多页。').status,
        'numbers',
      );
      expect(
        scaledForms('About 3.6 billion people.', '3.6').contains('36'),
        isTrue,
      );
      expect(
        checkTranslation(
          'About 3.6 billion people.',
          0,
          '大约36亿人。',
          targetLang: 'zh',
        ).ok,
        isTrue,
      );
      expect(
        checkTranslation(
          'There are two kinds of it.',
          0,
          '有两种。',
          targetLang: 'zh',
        ).ok,
        isTrue,
      );
      expect(
        checkTranslation('Hello world', 0, 'Hello world').status,
        'identical',
      );
      expect(
        checkTranslation(
          'Hello world',
          0,
          'Bonjour le monde',
          targetLang: 'zh',
        ).status,
        'identical',
      );
      final longSrc =
          'This is a long English sentence that contains more than sixty letters in total to trigger the too short check.';
      expect(
        checkTranslation(longSrc, 0, '很短。', targetLang: 'zh').status,
        'short',
      );
      final r = checkTranslation(
        'a {v0} b',
        1,
        '甲 <s1>{v0} 乙',
        targetLang: 'zh',
      );
      expect(r.ok, isTrue);
      expect(r.text.contains('<s1>'), isFalse);
      expect(r.text.contains('{v0}'), isTrue);
    });

    test('checkItem：合并条目的断栏标记 {v(offset-1)} 在 lenient 下可选', () {
      final a = _blk('a', BlockKind.text, 'Left part ends here with Britain');
      final b = _blk(
        'b',
        BlockKind.text,
        'and France continues the sentence here',
      );
      final jobA = TranslateJob(
        source: a.sourceText,
        formulas: const <String>[],
        size: 10,
      );
      final jobB = TranslateJob(
        source: b.sourceText,
        formulas: const <String>[],
        size: 10,
      );
      final joined = TranslateItem(
        block: a,
        job: jobA,
        text:
            'Left part ends here with Britain {v0} and France continues the sentence here',
        cont: Continuation(block: b, job: jobB, offset: 1),
      );
      expect(itemFormulaCount(joined), 1);
      expect(checkItem(joined, '左半段到英国 {v0} 法国接着写完这句').ok, isTrue);
      expect(checkItem(joined, '左半段到英国 法国接着写完这句').status, 'placeholder');
      expect(checkItem(joined, '左半段到英国 法国接着写完这句', lenient: true).ok, isTrue);
    });

    test('joinContinuations：左栏末段 + 右栏顶段 → 一个 item，含 {v0} 断栏标记', () {
      final left = _blk(
        'L',
        BlockKind.text,
        'The story starts in the left column and ends with (1) Britain',
        bbox: const <double>[37, 650, 246, 700],
        lines: const <List<double>>[
          <double>[37, 650, 246, 662],
          <double>[37, 664, 246, 676],
          <double>[37, 678, 246, 690],
        ],
      );
      final right = _blk(
        'R',
        BlockKind.text,
        'and France, (2) which is where it continues on the right',
        bbox: const <double>[258, 65, 466, 95],
        lines: const <List<double>>[
          <double>[258, 65, 466, 75],
          <double>[258, 78, 466, 88],
        ],
      );
      final plan = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[left, right],
      );
      expect(plan.items, hasLength(1));
      final it = plan.items.single;
      expect(it.cont, isNotNull);
      expect(it.cont!.block.id, 'R');
      expect(it.cont!.offset, 1);
      expect(
        it.text,
        'The story starts in the left column and ends with (1) Britain {v0} '
        'and France, (2) which is where it continues on the right',
      );
      final parts = splitJoined(it, '故事从左栏开始，到英国（1）为止 {v0} 接着是法国（2），在右栏继续。');
      expect(parts.$1, contains('英国'));
      expect(parts.$2, contains('法国'));
    });

    test(
      'linkPages：跨页续句 → prev cont.crossPage + next incoming；incomingTranslation 切回',
      () {
        final prevBlock = _blk(
          'p0',
          BlockKind.text,
          'The chapter ends in the middle of a sentence that continues',
          bbox: const <double>[37, 600, 466, 640],
          lines: const <List<double>>[
            <double>[37, 600, 466, 612],
            <double>[37, 615, 466, 627],
          ],
        );
        final nextBlock = _blk(
          'p1',
          BlockKind.text,
          'on the next page with more words here',
          bbox: const <double>[37, 80, 466, 100],
          lines: const <List<double>>[
            <double>[37, 80, 466, 90],
            <double>[37, 92, 466, 102],
          ],
        );
        final prev = planBlocks(
          pageIndex: 0,
          blocks: <TranslateBlock>[prevBlock],
        );
        final next = planBlocks(
          pageIndex: 1,
          blocks: <TranslateBlock>[nextBlock],
        );
        linkPages(prev, next);
        expect(prev.items.single.cont, isNotNull);
        expect(prev.items.single.cont!.crossPage, isTrue);
        expect(prev.items.single.text, contains('{v0}'));
        expect(next.items, isEmpty);
        expect(next.incoming, isNotNull);
        expect(incomingOwner(prev, next), 0);
        final raw = <String>['本章在句子中间结束，这句话接着 {v0} 在下一页继续并有更多文字'];
        final incT = incomingTranslation(prev, raw, next, targetLang: 'zh');
        expect(incT, isNotNull);
        expect(incT!, contains('下一页'));
      },
    );

    test('splitJoined：标记可信按标记切；标记缺失按比例切且占位符不越界', () {
      final a = _blk('a', BlockKind.text, 'First part {v0} ends here');
      final b = _blk('b', BlockKind.text, 'second part {v0} here');
      final jobA = TranslateJob(
        source: a.sourceText,
        formulas: const <String>['x'],
        size: 10,
      );
      final jobB = TranslateJob(
        source: b.sourceText,
        formulas: const <String>['y'],
        size: 10,
      );
      final item = TranslateItem(
        block: a,
        job: jobA,
        text: joinedText(
          TranslateItem(block: a, job: jobA, text: a.sourceText),
          TranslateItem(block: b, job: jobB, text: b.sourceText),
          2,
        ),
        cont: Continuation(block: b, job: jobB, offset: 2),
      );
      expect(item.text, 'First part {v0} ends here {v1} second part {v2} here');
      expect(itemFormulaCount(item), 3);
      final withMarker = splitJoined(item, '第一段 {v0} 结束 {v1} 第二段 {v2} 在这里');
      expect(withMarker.$1.contains('{v0}'), isTrue);
      expect(withMarker.$1.contains('{v2}'), isFalse);
      expect(withMarker.$2.contains('{v2}'), isTrue);
      expect(withMarker.$2.contains('{v0}'), isFalse);
      final noMarker = splitJoined(item, '第一段 {v0} 结束 第二段 {v2} 在这里');
      expect(noMarker.$1.contains('{v0}'), isTrue);
      expect(noMarker.$1.contains('{v2}'), isFalse);
      expect(noMarker.$2.contains('{v2}'), isTrue);
      expect(noMarker.$2.contains('{v0}'), isFalse);
    });

    test('repairTranslations：不合格（数字丢失）重译一次；identical 不重试', () async {
      final plan = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'There are 25 pages in this chapter.',
            bbox: const <double>[37, 100, 466, 130],
            lines: const <List<double>>[
              <double>[37, 100, 466, 110],
              <double>[37, 112, 466, 122],
            ],
          ),
          _blk(
            't2',
            BlockKind.text,
            'GDP',
            bbox: const <double>[37, 200, 466, 220],
          ),
        ],
      );
      final raw = <String>['这一章有很多页。', 'GDP'];
      var calls = 0;
      final repaired = await repairTranslations(plan, raw, (
        item,
        check,
        hint,
      ) async {
        calls++;
        return '这一章有25页。';
      }, targetLang: 'zh');
      expect(calls, 1);
      expect(repaired, <int>[0]);
      expect(raw[0], '这一章有25页。');
    });

    test(
      'planBlocks：保留 header/formula/table/other；title/text/caption 建 item',
      () {
        final blocks = <TranslateBlock>[
          _blk(
            'h',
            BlockKind.header,
            'Preface xix',
            bbox: const <double>[37, 40, 466, 55],
          ),
          _blk(
            't',
            BlockKind.text,
            'Body text here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
          _blk(
            'c',
            BlockKind.caption,
            'Figure 1. Caption here.',
            bbox: const <double>[37, 200, 466, 220],
          ),
          _blk(
            'ti',
            BlockKind.title,
            'Chapter One',
            bbox: const <double>[37, 300, 466, 320],
          ),
          _blk(
            'f',
            BlockKind.formula,
            'E = mc^2',
            bbox: const <double>[37, 400, 466, 420],
          ),
          _blk(
            'tb',
            BlockKind.table,
            'a b c',
            bbox: const <double>[37, 500, 466, 520],
          ),
          _blk(
            'o',
            BlockKind.other,
            '123',
            bbox: const <double>[37, 600, 466, 620],
          ),
        ];
        final plan = planBlocks(pageIndex: 3, blocks: blocks);
        expect(plan.items.map((e) => e.block.id).toList(), <String>[
          't',
          'c',
          'ti',
        ]);
        expect(plan.kept.map((e) => e.id).toList(), <String>[
          'h',
          'f',
          'tb',
          'o',
        ]);
        expect(plan.pageIndex, 3);
        expect(plan.skipped, isNull);
      },
    );

    test('numbersOf / checkTranslation：千分位 400,000 不丢数字；40 万中文单位合法', () {
      expect(numbersOf('400,000 and 1,200,000,000'), <String>[
        '400000',
        '1200000000',
      ]);
      expect(
        checkTranslation(
          'The total is 400,000.',
          0,
          '合计为400000。',
          targetLang: 'zh',
        ).ok,
        isTrue,
      );
      expect(
        checkTranslation(
          'The total is 400,000.',
          0,
          '合计为40万。',
          targetLang: 'zh',
        ).ok,
        isTrue,
      );
      expect(
        checkTranslation(
          'The total is 400,000.',
          0,
          '合计为 40 万。',
          targetLang: 'zh',
        ).ok,
        isTrue,
      );
      expect(
        checkTranslation(
          'The total is 400,000.',
          0,
          '合计为若干。',
          targetLang: 'zh',
        ).status,
        'numbers',
      );
    });

    test('checkItem：合并条目切回两半，任一半为空或占位符越界 → placeholder', () {
      final a = _blk('a', BlockKind.text, 'Short part one Britain');
      final b = _blk('b', BlockKind.text, 'and part two continues here');
      final jobA = TranslateJob(
        source: a.sourceText,
        formulas: const <String>[],
        size: 10,
      );
      final jobB = TranslateJob(
        source: b.sourceText,
        formulas: const <String>[],
        size: 10,
      );
      final joined = TranslateItem(
        block: a,
        job: jobA,
        text: 'Short part one Britain {v0} and part two continues here',
        cont: Continuation(block: b, job: jobB, offset: 1),
      );
      expect(checkItem(joined, '前半句 {v0} 后半句', targetLang: 'zh').ok, isTrue);
      final emptyA = checkItem(joined, '{v0} 完整的后半句', targetLang: 'zh');
      expect(emptyA.ok, isFalse);
      expect(emptyA.status, 'placeholder');
      final emptyB = checkItem(joined, '只有前半句 {v0}', targetLang: 'zh');
      expect(emptyB.ok, isFalse);
      expect(emptyB.status, 'placeholder');
      // 占位符越界：offset=2（断栏标记 {v1}），A 半里出现 {v2}
      final jobA2 = TranslateJob(
        source: a.sourceText,
        formulas: const <String>['x'],
        size: 10,
      );
      final jobB2 = TranslateJob(
        source: b.sourceText,
        formulas: const <String>['y'],
        size: 10,
      );
      final joined2 = TranslateItem(
        block: a,
        job: jobA2,
        text: joinedText(
          TranslateItem(block: a, job: jobA2, text: a.sourceText),
          TranslateItem(block: b, job: jobB2, text: b.sourceText),
          2,
        ),
        cont: Continuation(block: b, job: jobB2, offset: 2),
      );
      final moved = checkItem(
        joined2,
        '甲 {v0} 乙 {v2} 丙 {v1} 丁',
        targetLang: 'zh',
      );
      // 标记位置不可信时 splitJoined 选安全切点：占位符不越界（PB 同款行为）
      expect(moved.ok, isTrue);
      final mp = splitJoined(joined2, moved.text);
      expect(mp.$1.contains('{v2}'), isFalse);
      expect(mp.$2.contains('{v2}'), isTrue);
      expect(mp.$1.contains('{v0}'), isTrue);
      expect(mp.$2.contains('{v0}'), isFalse);
    });

    test('planBlocks：footnote 送译；纯数字文本 no words 保留；reference 标签归 other', () {
      expect(blockKindOfLabel('reference'), BlockKind.other);
      final blocks = <TranslateBlock>[
        _blk(
          'fn',
          BlockKind.footnote,
          '1 See the appendix for details.',
          bbox: const <double>[37, 40, 466, 55],
        ),
        _blk(
          'num',
          BlockKind.text,
          '123',
          bbox: const <double>[37, 100, 466, 120],
        ),
        _blk(
          't',
          BlockKind.text,
          'Normal body text.',
          bbox: const <double>[37, 200, 466, 220],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      expect(plan.items.map((e) => e.block.id).toList(), <String>['fn', 't']);
      expect(plan.kept.map((e) => e.id).toList(), <String>['num']);
    });

    test('linkPages：A 与 B 之间紧邻公式 → 拒绝跨页合并（eqBetween 屏障）', () {
      final prevBlocks = <TranslateBlock>[
        _blk(
          'a',
          BlockKind.text,
          'The sentence runs to the bottom of the page and continues',
          bbox: const <double>[37, 600, 466, 640],
          lines: const <List<double>>[
            <double>[37, 600, 466, 612],
            <double>[37, 615, 466, 627],
          ],
        ),
        _blk(
          'eq',
          BlockKind.formula,
          'E = mc^2',
          bbox: const <double>[100, 660, 300, 700],
        ),
      ];
      final nextBlock = _blk(
        'b',
        BlockKind.text,
        'on the next page with more words here',
        bbox: const <double>[37, 80, 466, 100],
        lines: const <List<double>>[
          <double>[37, 80, 466, 90],
          <double>[37, 92, 466, 102],
        ],
      );
      final prev = planBlocks(pageIndex: 0, blocks: prevBlocks);
      final next = planBlocks(
        pageIndex: 1,
        blocks: <TranslateBlock>[nextBlock],
      );
      linkPages(prev, next);
      expect(prev.items.single.cont, isNull, reason: 'A 后紧邻公式，不能并句');
      expect(next.incoming, isNull);
      expect(next.items, hasLength(1));
    });

    test('buildJob no-words：符号/全宽数字不算字母；阿拉伯/希伯来字母正常送译', () {
      final sym = _blk('sym', BlockKind.text, '★★★ ●●●');
      final fw = _blk('fw', BlockKind.text, '１２３');
      expect(buildJob(sym), 'no words');
      expect(buildJob(fw), 'no words');
      final he = _blk('he', BlockKind.text, 'שלום עולם');
      final ar = _blk('ar', BlockKind.text, 'مرحبا بالعالم');
      expect(buildJob(he), isA<TranslateJob>());
      expect(buildJob(ar), isA<TranslateJob>());
      final plan = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[
          sym,
          fw,
          _blk(
            'he2',
            BlockKind.text,
            'שלום עולם',
            bbox: const <double>[37, 200, 466, 220],
          ),
        ],
      );
      expect(plan.items.map((e) => e.block.id).toList(), <String>['he2']);
      expect(plan.kept.map((e) => e.id).toList(), <String>['sym', 'fw']);
    });

    test('linkAroundPage：从中间页（focus>0）开始也能建 prev→page 的 incoming/cont', () {
      final p0 = _blk(
        'a0',
        BlockKind.text,
        'The chapter ends in the middle of a sentence that continues',
        bbox: const <double>[37, 600, 466, 640],
        lines: const <List<double>>[
          <double>[37, 600, 466, 612],
          <double>[37, 615, 466, 627],
        ],
      );
      final p1 = _blk(
        'a1',
        BlockKind.text,
        'on the next page with more words here',
        bbox: const <double>[37, 80, 466, 100],
        lines: const <List<double>>[
          <double>[37, 80, 466, 90],
          <double>[37, 92, 466, 102],
        ],
      );
      final plans = <int, PagePlan>{
        0: planBlocks(pageIndex: 0, blocks: <TranslateBlock>[p0]),
        1: planBlocks(pageIndex: 1, blocks: <TranslateBlock>[p1]),
      };
      final raw = <int, List<String>>{};
      // 从 page 1 开始（focus>0）：补 prev(0) → page(1) 的链接
      linkAroundPage(plans, raw, 1);
      expect(plans[0]!.items.single.cont, isNotNull);
      expect(plans[0]!.items.single.cont!.crossPage, isTrue);
      expect(plans[1]!.items, isEmpty);
      expect(plans[1]!.incoming, isNotNull);
      expect(incomingOwner(plans[0]!, plans[1]!), 0);
      // 绕回 page 0 时（page1 已有 raw）：不再重复链接，但已有 incoming 保持
      raw[1] = <String>['下一页的译文 {v0} 继续'];
      linkAroundPage(plans, raw, 0);
      expect(plans[0]!.items.single.cont!.crossPage, isTrue);
      expect(plans[1]!.incoming, isNotNull);
    });
  });

  test('joinContinuations（zmt samePageAllowed）：同栏紧邻、中间无浮块 → 不并', () {
    final a = _blk(
      'A',
      BlockKind.text,
      'This paragraph runs to the bottom of the column and continues with the',
      bbox: const <double>[37, 100, 466, 160],
      lines: const <List<double>>[
        <double>[37, 100, 466, 112],
        <double>[37, 115, 466, 127],
        <double>[37, 130, 466, 142],
        <double>[37, 145, 466, 157],
      ],
    );
    final b = _blk(
      'B',
      BlockKind.text,
      'next sentence on the following line of the same column.',
      bbox: const <double>[37, 200, 466, 240],
      lines: const <List<double>>[
        <double>[37, 200, 466, 212],
        <double>[37, 215, 466, 227],
      ],
    );
    final plan = planBlocks(pageIndex: 0, blocks: <TranslateBlock>[a, b]);
    expect(plan.items, hasLength(2));
    expect(plan.items.every((it) => it.cont == null), isTrue);
  });

  test('joinContinuations（zmt 信号 + skipped floats）：同栏中间隔图注浮块 → 续段合并', () {
    final a = _blk(
      'A',
      BlockKind.text,
      'This paragraph runs to the bottom of the column and continues with the',
      bbox: const <double>[37, 100, 466, 160],
      lines: const <List<double>>[
        <double>[37, 100, 466, 112],
        <double>[37, 115, 466, 127],
        <double>[37, 130, 466, 142],
        <double>[37, 145, 466, 157],
      ],
    );
    final cap = _blk(
      'CAP',
      BlockKind.caption,
      'Figure 1. A floating caption between the two halves of the paragraph',
      bbox: const <double>[37, 165, 466, 190],
    );
    final b = _blk(
      'B',
      BlockKind.text,
      'next sentence on the following line of the same column.',
      bbox: const <double>[37, 200, 466, 240],
      lines: const <List<double>>[
        <double>[37, 200, 466, 212],
        <double>[37, 215, 466, 227],
      ],
    );
    final plan = planBlocks(pageIndex: 0, blocks: <TranslateBlock>[a, cap, b]);
    final joined = plan.items.where((it) => it.cont != null).toList();
    expect(joined, hasLength(1));
    expect(joined.single.cont!.block.id, 'B');
  });

  test('内容筛选：References 标题 / 封面页识别（zmt C）', () {
    TranslateBlock mk(String id, BlockKind k, String s) =>
        _blk(id, k, s, bbox: const <double>[58, 100, 400, 120]);
    expect(
      looksLikeReferenceHeading(mk('r', BlockKind.title, 'References')),
      isTrue,
    );
    expect(
      looksLikeReferenceHeading(mk('r2', BlockKind.title, '参考文献')),
      isTrue,
    );
    expect(
      looksLikeReferenceHeading(
        mk('n', BlockKind.title, 'References to the literature on democracy'),
      ),
      isFalse,
    );
    expect(
      looksLikeCoverPage(<TranslateBlock>[
        mk('c1', BlockKind.text, 'IOPscience'),
        mk('c2', BlockKind.text, 'This content downloaded from 130.241.16.16'),
        mk('c3', BlockKind.text, 'Terms and Conditions of use'),
      ]),
      isTrue,
    );
    expect(
      looksLikeCoverPage(<TranslateBlock>[
        mk(
          'b1',
          BlockKind.text,
          'Democracy is a system of government in which the people rule.',
        ),
        mk(
          'b2',
          BlockKind.text,
          'The main institutions are legislatures and courts.',
        ),
      ]),
      isFalse,
    );
  });
}
