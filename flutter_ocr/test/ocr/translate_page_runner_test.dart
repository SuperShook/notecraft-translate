import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/translate_page_runner.dart';
import 'package:flutter_ocr/ocr/translate/translate_page_session.dart';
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
  group('P0-c 页级执行器 runPlannedPage（注入 translate/render）', () {
    test('逐 item 翻译 → 整页齐 → applyPlanTranslations → render → done', () async {
      final blocks = <TranslateBlock>[
        _blk(
          't1',
          BlockKind.text,
          'First paragraph here.',
          bbox: const <double>[37, 100, 466, 130],
        ),
        _blk(
          't2',
          BlockKind.text,
          'Second paragraph here.',
          bbox: const <double>[37, 200, 466, 230],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      final calls = <String>[];
      var renderCalls = 0;
      final progress = <String>[];
      final outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async {
          calls.add(item.block.id);
          return item.block.id == 't1' ? '第一段。' : '第二段。';
        },
        render: (p, raw) async {
          renderCalls++;
          return Uint8List.fromList(<int>[1, 2, 3]);
        },
        targetLang: 'zh',
        onItem: (i, item, done, total) => progress.add(
          item.block.id + ' ' + done.toString() + '/' + total.toString(),
        ),
      );
      expect(calls, <String>['t1', 't2']);
      expect(renderCalls, 1);
      expect(progress, <String>['t1 1/2', 't2 2/2']);
      expect(outcome.rendered, isTrue);
      expect(outcome.raw, <String>['第一段。', '第二段。']);
      expect(outcome.state.status, PageStatus.done);
      expect(outcome.state.done, 2);
      expect(outcome.state.total, 2);
      expect(outcome.state.bytes, isNotNull);
      expect(blocks[0].translatedText, '第一段。');
      expect(blocks[1].translatedText, '第二段。');
    });

    test('缓存命中不调模型；缺一项失败 → 不渲染，状态报 done/total', () async {
      final blocks = <TranslateBlock>[
        _blk(
          't1',
          BlockKind.text,
          'First paragraph here.',
          bbox: const <double>[37, 100, 466, 130],
        ),
        _blk(
          't2',
          BlockKind.text,
          'Second paragraph here.',
          bbox: const <double>[37, 200, 466, 230],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      final calls = <String>[];
      var renderCalls = 0;
      final outcome = await runPlannedPage(
        plan: plan,
        cachedRaw: <String?>['缓存译文一', null],
        translate: (item, source) async {
          calls.add(item.block.id);
          return null; // 第二段失败
        },
        render: (p, raw) async {
          renderCalls++;
          return Uint8List.fromList(<int>[9]);
        },
        targetLang: 'zh',
      );
      expect(calls, <String>['t2'], reason: 't1 走缓存，只翻 t2');
      expect(renderCalls, 0, reason: '未齐不渲染（不贴碎片）');
      expect(outcome.rendered, isFalse);
      expect(outcome.raw, <String>['缓存译文一', '']);
      expect(outcome.state.status, PageStatus.queued);
      expect(outcome.state.done, 1);
      expect(outcome.state.total, 2);
      expect(outcome.state.bytes, isNull);
    });

    test('校验失败（数字丢失）→ repairTranslations 重译一次 → 通过后渲染', () async {
      final blocks = <TranslateBlock>[
        _blk(
          't1',
          BlockKind.text,
          'There are 25 pages in this chapter.',
          bbox: const <double>[37, 100, 466, 130],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      var calls = 0;
      var renderCalls = 0;
      final outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async {
          calls++;
          return calls == 1 ? '这一章有很多页。' : '这一章有25页。';
        },
        render: (p, raw) async {
          renderCalls++;
          return Uint8List.fromList(<int>[7]);
        },
        targetLang: 'zh',
      );
      expect(calls, 2, reason: '一次初译 + 一次 repair 重译');
      expect(renderCalls, 1);
      expect(outcome.raw.single, '这一章有25页。');
      expect(outcome.state.status, PageStatus.done);
    });

    test('render 返回空 → skipped；render 抛异常 → error', () async {
      final blocks = <TranslateBlock>[
        _blk(
          't1',
          BlockKind.text,
          'Some text here.',
          bbox: const <double>[37, 100, 466, 130],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      var outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async => '这里有些文字。',
        render: (p, raw) async => null,
        targetLang: 'zh',
      );
      expect(outcome.rendered, isFalse);
      expect(outcome.state.status, PageStatus.skipped);
      expect(outcome.state.msg, contains('保留原文'));

      final plan2 = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'Some text here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
        ],
      );
      outcome = await runPlannedPage(
        plan: plan2,
        translate: (item, source) async => '这里有些文字。',
        render: (p, raw) async => throw StateError('boom'),
        targetLang: 'zh',
      );
      expect(outcome.rendered, isFalse);
      expect(outcome.state.status, PageStatus.error);
      expect(outcome.state.msg, contains('排版失败'));
    });

    test('incoming-only 页：未就绪 → queued 0/1 不渲染；就绪 → 渲染 done 1/1', () async {
      final b = _blk(
        'p1_b0',
        BlockKind.text,
        'and continues on the next page here',
      );
      final job = TranslateJob(
        source: b.sourceText,
        formulas: const <String>[],
        size: 10,
      );
      final plan = PagePlan(
        pageIndex: 1,
        items: const <TranslateItem>[],
        kept: const <TranslateBlock>[],
      )..incoming = Incoming(fromPage: 0, owner: 'p0_b4', block: b, job: job);
      var renderCalls = 0;
      var outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async => null,
        render: (p, raw) async {
          renderCalls++;
          return Uint8List.fromList(<int>[5]);
        },
        incomingReady: false,
      );
      expect(renderCalls, 0);
      expect(outcome.state.status, PageStatus.queued);
      expect(outcome.state.done, 0);
      expect(outcome.state.total, 1);

      outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async => null,
        render: (p, raw) async {
          renderCalls++;
          return Uint8List.fromList(<int>[5]);
        },
        incomingReady: true,
      );
      expect(renderCalls, 1);
      expect(outcome.rendered, isTrue);
      expect(outcome.state.status, PageStatus.done);
      expect(outcome.state.done, 1);
      expect(outcome.state.total, 1);
    });

    test('repair 后仍不合格（丢数字）→ v3 宽松接受：画译文不晾原文，其余有效段照常渲染', () async {
      final blocks = <TranslateBlock>[
        _blk(
          't1',
          BlockKind.text,
          'There are 25 pages in this chapter.',
          bbox: const <double>[37, 100, 466, 130],
        ),
        _blk(
          't2',
          BlockKind.text,
          'Some other text here.',
          bbox: const <double>[37, 200, 466, 230],
        ),
      ];
      final plan = planBlocks(pageIndex: 0, blocks: blocks);
      var badCalls = 0;
      var renderCalls = 0;
      List<String> renderedRaw = const <String>[];
      final outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async {
          if (item.block.id == 't1') {
            badCalls++;
            return '这一章有很多页。'; // 丢数字，repair 后仍不合格
          }
          return '这里有些其它文字。';
        },
        render: (p, raw) async {
          renderCalls++;
          renderedRaw = List<String>.of(raw);
          return Uint8List.fromList(<int>[4, 5]);
        },
        targetLang: 'zh',
      );
      expect(badCalls, 2, reason: '初译 + repair 重译');
      expect(renderCalls, 1);
      expect(renderedRaw, <String>['这一章有很多页。', '这里有些其它文字。']);
      expect(outcome.raw, <String>['这一章有很多页。', '这里有些其它文字。']);
      expect(outcome.state.status, PageStatus.done);
      expect(outcome.state.done, 2);
      expect(outcome.state.total, 2);
      expect(
        blocks[0].translatedText,
        '这一章有很多页。',
        reason: 'v3：仍不合格的译文宽松接受（有中文、非原文），不再空译晾英文',
      );
      expect(blocks[1].translatedText, '这里有些其它文字。');
    });

    test(
      '翻译异常：记入 outcome.errors + onItemError，状态仍是未齐；取消异常不吞（rethrow）',
      () async {
        final blocks = <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'First paragraph here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
          _blk(
            't2',
            BlockKind.text,
            'Second paragraph here.',
            bbox: const <double>[37, 200, 466, 230],
          ),
        ];
        final plan = planBlocks(pageIndex: 0, blocks: blocks);
        final errs = <String>[];
        final outcome = await runPlannedPage(
          plan: plan,
          translate: (item, source) async {
            if (item.block.id == 't2') throw StateError('network down');
            return '第一段。';
          },
          render: (p, raw) async => Uint8List.fromList(<int>[1]),
          targetLang: 'zh',
          onItemError: (i, item, e) =>
              errs.add(item.block.id + ':' + e.toString()),
        );
        expect(outcome.state.status, PageStatus.queued);
        expect(outcome.state.done, 1);
        expect(outcome.state.total, 2);
        expect(outcome.errors[0], isNull);
        expect(outcome.errors[1], isA<StateError>());
        expect(errs.single, contains('t2:'));
        expect(outcome.rendered, isFalse);

        // 取消异常不能被吞：直接 rethrow
        final plan2 = planBlocks(
          pageIndex: 0,
          blocks: <TranslateBlock>[
            _blk(
              't1',
              BlockKind.text,
              'First paragraph here.',
              bbox: const <double>[37, 100, 466, 130],
            ),
          ],
        );
        await expectLater(
          runPlannedPage(
            plan: plan2,
            translate: (item, source) async =>
                throw StateError('AbortError: cancelled'),
            render: (p, raw) async => Uint8List.fromList(<int>[1]),
            targetLang: 'zh',
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('onState 回调：先 running（排版中…）再终态 done / skipped', () async {
      final plan = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'Some text here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
        ],
      );
      final seen = <String>[];
      final outcome = await runPlannedPage(
        plan: plan,
        translate: (item, source) async => '这里有些文字。',
        render: (p, raw) async => Uint8List.fromList(<int>[8]),
        targetLang: 'zh',
        onState: (st) =>
            seen.add(st.status.name + (st.msg == null ? '' : ':' + st.msg!)),
      );
      expect(outcome.state.status, PageStatus.done);
      expect(seen, <String>['running:排版中…', 'done']);

      final plan2 = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'Some text here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
        ],
      );
      final seen2 = <String>[];
      await runPlannedPage(
        plan: plan2,
        translate: (item, source) async => '这里有些文字。',
        render: (p, raw) async => null,
        targetLang: 'zh',
        onState: (st) => seen2.add(st.status.name),
      );
      expect(seen2, <String>['running', 'skipped']);
    });

    test(
      'repair 期间网络异常 → 记入 errors + onItemError（缓存译文校验失败 + 重试失败可区分）',
      () async {
        final blocks = <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'There are 25 pages in this chapter.',
            bbox: const <double>[37, 100, 466, 130],
          ),
        ];
        final plan = planBlocks(pageIndex: 0, blocks: blocks);
        final errs = <String>[];
        var calls = 0;
        final outcome = await runPlannedPage(
          plan: plan,
          cachedRaw: <String?>['这一章有很多页。'], // 缓存命中但丢数字 → 走 repair
          translate: (item, source) async {
            calls++;
            throw StateError('repair network down');
          },
          render: (p, raw) async => Uint8List.fromList(<int>[1]),
          targetLang: 'zh',
          onItemError: (i, item, e) =>
              errs.add(item.block.id + ':' + e.toString()),
        );
        expect(calls, 1, reason: '只有 repair 重译一次');
        expect(errs.single, contains('t1:'));
        expect(outcome.errors[0], isA<StateError>());
        expect(outcome.raw, <String>['这一章有很多页。']);
        expect(blocks[0].translatedText, '这一章有很多页。');
      },
    );

    test(
      'shouldContinue 协作式取消：第一次翻译后返回 false → 后续 item 不再翻译，抛 cancelled，不渲染',
      () async {
        final blocks = <TranslateBlock>[
          _blk(
            't1',
            BlockKind.text,
            'First paragraph here.',
            bbox: const <double>[37, 100, 466, 130],
          ),
          _blk(
            't2',
            BlockKind.text,
            'Second paragraph here.',
            bbox: const <double>[37, 200, 466, 230],
          ),
        ];
        final plan = planBlocks(pageIndex: 0, blocks: blocks);
        final called = <String>[];
        var renderCalls = 0;
        await expectLater(
          runPlannedPage(
            plan: plan,
            translate: (item, source) async {
              called.add(item.block.id);
              return '第一段。';
            },
            render: (p, raw) async {
              renderCalls++;
              return Uint8List.fromList(<int>[1]);
            },
            targetLang: 'zh',
            shouldContinue: () => called.isEmpty,
          ),
          throwsA(isA<StateError>()),
        );
        expect(called, <String>['t1'], reason: '第二个 item 之前被协作式取消拦住');
        expect(renderCalls, 0);
      },
    );
  });

  test('v3 失败出口：整段丢数字 → 逐句重译通过（RETRY-SENTENCES-OK）', () async {
    final blocks = <TranslateBlock>[
      _blk(
        't1',
        BlockKind.text,
        'There are 25 pages. They are old.',
        bbox: const <double>[37, 100, 466, 130],
      ),
    ];
    final plan = planBlocks(pageIndex: 0, blocks: blocks);
    final logs = <String>[];
    final outcome = await runPlannedPage(
      plan: plan,
      targetLang: 'zh',
      onLog: logs.add,
      translate: (item, source) async {
        if (source == 'There are 25 pages.') return '这一章有25页。';
        if (source == 'They are old.') return '它们很旧。';
        return '这一章有很多页。它们很旧。'; // 整段丢 25 → 不合格
      },
      render: (p, raw) async => Uint8List.fromList(<int>[1]),
    );
    expect(outcome.raw.single, contains('25'));
    expect(outcome.raw.single, contains('它们很旧'));
    expect(logs.any((m) => m.startsWith('RETRY-SENTENCES-OK')), isTrue);
    expect(outcome.state.status, PageStatus.done);
  });

  test('v3 失败出口：句组批量回调一次拿回全部句子 → 不逐句单条（SENTENCE-BATCH）', () async {
    final blocks = <TranslateBlock>[
      _blk(
        't1',
        BlockKind.text,
        'There are 25 pages. They are old.',
        bbox: const <double>[37, 100, 466, 130],
      ),
    ];
    final plan = planBlocks(pageIndex: 0, blocks: blocks);
    final logs = <String>[];
    var singleCalls = 0;
    var batchCalls = 0;
    final outcome = await runPlannedPage(
      plan: plan,
      targetLang: 'zh',
      onLog: logs.add,
      translate: (item, source) async {
        singleCalls++;
        return '这一章有很多页。它们很旧。'; // 整段丢 25 → 不合格
      },
      sentenceBatch: (item, sents) async {
        batchCalls++;
        expect(sents, <String>['There are 25 pages.', 'They are old.']);
        return <String?>['这一章有25页。', '它们很旧。'];
      },
      render: (p, raw) async => Uint8List.fromList(<int>[1]),
    );
    expect(outcome.raw.single, contains('25'));
    expect(outcome.raw.single, contains('它们很旧'));
    expect(batchCalls, 1);
    // 无 repairBatch 时：首次整段 + repairTranslations 再整段重试 1 次；句组批量本身不调单条
    expect(singleCalls, 2, reason: '不做逐句单条（句组批量一次拿回）');
    expect(logs.any((m) => m.startsWith('SENTENCE-BATCH')), isTrue);
    expect(outcome.state.status, PageStatus.done);
  });

  test('v3 失败出口：句组批量返回 null → 回退逐句单条仍能修好', () async {
    final blocks = <TranslateBlock>[
      _blk(
        't1',
        BlockKind.text,
        'There are 25 pages. They are old.',
        bbox: const <double>[37, 100, 466, 130],
      ),
    ];
    final plan = planBlocks(pageIndex: 0, blocks: blocks);
    final logs = <String>[];
    var singleCalls = 0;
    final outcome = await runPlannedPage(
      plan: plan,
      targetLang: 'zh',
      onLog: logs.add,
      translate: (item, source) async {
        singleCalls++;
        if (source == 'There are 25 pages.') return '这一章有25页。';
        if (source == 'They are old.') return '它们很旧。';
        return '这一章有很多页。它们很旧。';
      },
      sentenceBatch: (item, sents) async => null,
      render: (p, raw) async => Uint8List.fromList(<int>[1]),
    );
    expect(outcome.raw.single, contains('25'));
    // 首次 + repairTranslations 各 1 次整段，再回退 2 次逐句 = 4
    expect(singleCalls, 4, reason: '句组批量 null → 回退 2 次逐句');
    expect(logs.any((m) => m.startsWith('RETRY-SENTENCES-OK')), isTrue);
    expect(outcome.state.status, PageStatus.done);
  });

  test('firstPassOnly：不跑网络修补/不逐条单发，有中文先宽松出页，失败块进 pendingRepair', () async {
    final blocks = <TranslateBlock>[
      _blk(
        't1',
        BlockKind.text,
        'There are 25 pages. They are old.',
        bbox: const <double>[37, 100, 466, 130],
      ),
      _blk(
        't2',
        BlockKind.text,
        'This block has no translation yet.',
        bbox: const <double>[37, 200, 466, 230],
      ),
    ];
    final plan = planBlocks(pageIndex: 0, blocks: blocks);
    final logs = <String>[];
    var repairCalls = 0;
    var sentenceCalls = 0;
    var singleCalls = 0;
    var renderCalls = 0;
    final outcome = await runPlannedPage(
      plan: plan,
      targetLang: 'zh',
      firstPassOnly: true,
      cachedRaw: const <String?>['这一章有很多页。它们很旧。', ''],
      onLog: logs.add,
      translate: (item, source) async {
        singleCalls++;
        return null;
      },
      repairBatch: (idx, items, checks) async {
        repairCalls++;
        return const <int, String>{};
      },
      sentenceBatch: (item, sents) async {
        sentenceCalls++;
        return null;
      },
      render: (p, raw) async {
        renderCalls++;
        return Uint8List.fromList(<int>[1]);
      },
    );
    expect(renderCalls, 1, reason: '首轮直接排版出页');
    expect(repairCalls, 0, reason: '首轮不跑 repairBatch');
    expect(sentenceCalls, 0, reason: '首轮不跑句组修补');
    expect(singleCalls, 0, reason: '缺译块不逐条单发');
    expect(outcome.state.status, PageStatus.done);
    expect(outcome.rendered, isTrue);
    expect(outcome.pendingRepair, <int>[0, 1]);
    expect(outcome.raw[0], isNotEmpty, reason: '有中文先宽松出页');
    expect(outcome.raw[1], isEmpty, reason: '缺译块留空，原位保留原文');
  });
}
