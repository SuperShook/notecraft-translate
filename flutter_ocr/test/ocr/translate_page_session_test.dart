import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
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
  group('P0-c 页级门槛与状态（照 PaperBridge maybeRenderPage/showParagraphs）', () {
    test('整页所有 item 都有译文才允许排版；未齐只报进度', () {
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
      expect(plan.items, hasLength(2));

      // 全空
      var d = maybeRenderPage(plan, <String>['', '']);
      expect(d.render, isFalse);
      expect(d.publish, isNull);
      expect(pageProgress(plan, <String>['', '']), (0, 2));

      // 只译了一段 → 还不排版（不往页面贴碎片）
      d = maybeRenderPage(plan, <String>['第一段。', '']);
      expect(d.render, isFalse);
      expect(d.publish, isNull);
      expect(pageProgress(plan, <String>['第一段。', '']), (1, 2));

      // 全部译完 → 允许排版，发布 running '排版中…'
      d = maybeRenderPage(plan, <String>['第一段。', '第二段。']);
      expect(d.render, isTrue);
      expect(d.publish, isNotNull);
      expect(d.publish!.status, PageStatus.running);
      expect(d.publish!.done, 2);
      expect(d.publish!.total, 2);
      expect(d.publish!.msg, '排版中…');

      // 已 done 且非 force → 不重复排版
      final doneState = PageState(status: PageStatus.done);
      expect(
        maybeRenderPage(plan, <String>[
          '第一段。',
          '第二段。',
        ], current: doneState).render,
        isFalse,
      );
      expect(
        maybeRenderPage(
          plan,
          <String>['第一段。', '第二段。'],
          current: doneState,
          force: true,
        ).render,
        isTrue,
      );
      // 正在排版且非 force → 不重复
      expect(
        maybeRenderPage(plan, <String>['第一段。', '第二段。'], rendering: true).render,
        isFalse,
      );
    });

    test('空页 / plan.skipped → skipped 状态', () {
      final emptyPlan = planBlocks(pageIndex: 0, blocks: <TranslateBlock>[]);
      var d = maybeRenderPage(emptyPlan, const <String>[]);
      expect(d.render, isFalse);
      expect(d.publish!.status, PageStatus.skipped);

      // plan.skipped 分支（PB 同款：items 非空但页面被标 skipped 时发布 msg）
      final skippedPlan = planBlocks(
        pageIndex: 0,
        blocks: <TranslateBlock>[_blk('t', BlockKind.text, 'Some text here.')],
      );
      skippedPlan.skipped = '这一页没有可翻译的文本';
      d = maybeRenderPage(skippedPlan, const <String>[]);
      expect(d.render, isFalse);
      expect(d.publish!.status, PageStatus.skipped);
      expect(d.publish!.msg, '这一页没有可翻译的文本');
      // 已经是 skipped → 不再重复发布
      d = maybeRenderPage(
        skippedPlan,
        const <String>[],
        current: PageState(status: PageStatus.skipped),
      );
      expect(d.publish, isNull);
      expect(d.render, isFalse);
    });

    test('showParagraphs / applyPlanTranslations：跨栏合并 item 切成两半、各归各块', () {
      final left = _blk(
        'L',
        BlockKind.text,
        'The story starts in the left column and ends with Britain',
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
        'and France, which is where it continues on the right',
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
      final raw = <String>['故事从左栏开始，到英国为止 {v0} 接着是法国，在右栏继续。'];
      final paras = showParagraphs(plan, raw, targetLang: 'zh');
      expect(paras.keys.toSet(), <String>{'L', 'R'});
      expect(paras['L']!.status, 'done');
      expect(paras['L']!.translation.contains('英国'), isTrue);
      expect(paras['L']!.translation.contains('{v0}'), isFalse);
      expect(paras['R']!.translation.contains('法国'), isTrue);

      applyPlanTranslations(plan, raw, targetLang: 'zh');
      expect(left.translatedText, contains('英国'));
      expect(right.translatedText, contains('法国'));
      expect(left.translatedText!.contains('{v0}'), isFalse);
    });

    test('incoming-only 页：incoming 未就绪 → queued{0,1} 不渲染；就绪才渲染', () {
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
      expect(plan.items, isEmpty);
      expect(plan.incoming, isNotNull);

      // 未就绪 → queued 0/1，不渲染（不能排出没有 incoming 文字的空页）
      var d = maybeRenderPage(plan, const <String>[], incomingReady: false);
      expect(d.render, isFalse);
      expect(d.publish, isNotNull);
      expect(d.publish!.status, PageStatus.queued);
      expect(d.publish!.done, 0);
      expect(d.publish!.total, 1);

      // 就绪 → 渲染，进度 1/1
      d = maybeRenderPage(plan, const <String>[], incomingReady: true);
      expect(d.render, isTrue);
      expect(d.publish!.status, PageStatus.running);
      expect(d.publish!.done, 1);
      expect(d.publish!.total, 1);

      // 已 done 且非 force → 不重复渲染；force → 可重排
      final doneState = PageState(status: PageStatus.done);
      expect(
        maybeRenderPage(
          plan,
          const <String>[],
          incomingReady: true,
          current: doneState,
        ).render,
        isFalse,
      );
      expect(
        maybeRenderPage(
          plan,
          const <String>[],
          incomingReady: true,
          current: doneState,
          force: true,
        ).render,
        isTrue,
      );
    });

    test('PageState.copyWith 可显式清空 msg/bytes；ParaState 带 error 字段', () {
      final s = PageState(
        status: PageStatus.running,
        done: 1,
        total: 2,
        msg: '排版中…',
        bytes: Uint8List.fromList(<int>[1, 2, 3]),
      );
      final keep = s.copyWith(done: 2);
      expect(keep.msg, '排版中…');
      expect(keep.bytes, isNotNull);
      expect(keep.done, 2);
      final cleared = s.copyWith(msg: null, bytes: null);
      expect(cleared.msg, isNull);
      expect(cleared.bytes, isNull);
      final p = ParaState(status: 'error', error: '校验失败');
      expect(p.error, '校验失败');
    });
  });
}
