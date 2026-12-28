import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translation_validator.dart';

TranslateBlock _b(String id, BlockKind kind, String text) => TranslateBlock(
      id: id,
      page: 0,
      kind: kind,
      bboxPx: const <double>[0, 0, 100, 20],
      sourceText: text,
      spanIds: <String>['s' + id],
    );

/// 假翻译器：把中文按固定表替换成英文，用于验证编排而不是模型。
class FakeProvider implements TranslationProvider {
  FakeProvider({this.available = true, this.failTimes = 0});
  final bool available;
  int failTimes;
  int calls = 0;

  @override
  String get name => 'fake';

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    calls += 1;
    if (failTimes > 0) {
      failTimes -= 1;
      throw TranslationException('模拟失败');
    }
    final t = request.sourceText
        .replaceAll('标题', 'Title')
        .replaceAll('正文', 'Body')
        .replaceAll('图注', 'Caption');
    return TranslateResult(t);
  }
}

void main() {
  group('术语表', () {
    test('put 返回「值真的变了」', () {
      final g = Glossary();
      expect(g.put('DNA', '脱氧核糖核酸'), isTrue);
      expect(g.put('DNA', '脱氧核糖核酸'), isFalse, reason: '同值不算变化');
      expect(g.put('DNA', 'DNA分子'), isTrue);
      expect(g.put('  ', 'x'), isFalse, reason: '空键拒绝');
      expect(g.put('RNA', '   '), isFalse, reason: '空值等于删除');
    });

    test('blocksUsing 找受影响的块（大小写不敏感）', () {
      final g = Glossary();
      final blocks = <TranslateBlock>[
        _b('a', BlockKind.text, 'DNA damage checkpoint'),
        _b('b', BlockKind.text, 'dna repair'),
        _b('c', BlockKind.text, '无关内容'),
      ];
      expect(g.blocksUsing('DNA', blocks).map((e) => e.id), <String>['a', 'b']);
      expect(g.blocksUsing('dna', blocks).length, 2);
      expect(g.blocksUsing('', blocks), isEmpty);
    });

    test('snapshot 是拷贝，外部改动不影响内部', () {
      final g = Glossary(<String, String>{'A': '1'});
      final s = g.snapshot();
      s['A'] = '2';
      expect(g.entries['A'], '1');
    });
  });

  group('三项校验', () {
    final v = TranslationValidator();

    test('数字缺失 -> numbers', () {
      final r = v.validate(
        source: '第 3 章讲 2.5 节',
        target: 'Chapter three talks about it',
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.ok, isFalse);
      expect(r.issues.any((e) => e.code == 'numbers'), isTrue);
    });

    test('数字保留 -> 通过', () {
      final r = v.validate(
        source: '第 3 章讲 2.5 节',
        target: 'Chapter 3 covers 2.5',
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.ok, isTrue, reason: r.toString());
    });

    test('句子数差异过大 -> sentences', () {
      final r = v.validate(
        source: '第一句。第二句。第三句。第四句。',
        target: 'Only one sentence.',
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.issues.any((e) => e.code == 'sentences'), isTrue);
    });

    test('中->英 但译文大量中文 -> source_lingering', () {
      final r = v.validate(
        source: '这是一个很长的中文段落，用来测试残留判定。',
        target: '这是一个很长的中文段落',
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.issues.any((e) => e.code == 'source_lingering'), isTrue);
    });

    test('英->中 时中文是正常输出，不判残留', () {
      final r = v.validate(
        source: 'This is English only.',
        target: '这是中文译文。',
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.issues.any((e) => e.code == 'source_lingering'), isFalse);
    });

    test('空译文 -> empty', () {
      final r = v.validate(
        source: 'abc',
        target: '   ',
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.issues.first.code, 'empty');
    });
  });

  group('队列', () {
    test('标题先译，然后正文，然后图注；table 不进队列', () {
      final q = TranslateQueue(<TranslateBlock>[
        _b('t', BlockKind.text, '正文'),
        _b('c', BlockKind.caption, '图注'),
        _b('h', BlockKind.title, '标题'),
        _b('x', BlockKind.table, '表格数据'),
      ]);
      expect(q.total, 3, reason: 'table 不可翻译，应跳过');
      expect(q.items.map((e) => e.block.id).toList(), <String>['h', 't', 'c']);
    });

    test('同优先级保持原顺序', () {
      final q = TranslateQueue(<TranslateBlock>[
        _b('a', BlockKind.text, '一'),
        _b('b', BlockKind.text, '二'),
        _b('c', BlockKind.text, '三'),
      ]);
      expect(q.items.map((e) => e.block.id).toList(), <String>['a', 'b', 'c']);
    });

    test('promote 把块提到下一个待处理位置', () {
      final q = TranslateQueue(<TranslateBlock>[
        _b('a', BlockKind.title, 'A'),
        _b('b', BlockKind.text, 'B'),
        _b('c', BlockKind.text, 'C'),
      ]);
      expect(q.promote('c'), isTrue);
      expect(q.items.first.block.id, 'c');
      expect(q.promote('c'), isFalse, reason: '已在队首，不再移动');
    });

    test('promote 已完成的块 -> false', () {
      final q = TranslateQueue(<TranslateBlock>[_b('a', BlockKind.text, 'A')]);
      final it = q.next()!;
      q.complete(it.block.id, 'done');
      expect(q.promote('a'), isFalse);
    });

    test('失败可重试则回 pending，超过次数则 failed', () {
      final q = TranslateQueue(<TranslateBlock>[_b('a', BlockKind.text, 'A')]);
      for (var i = 0; i < TranslateQueue.maxAttempts; i++) {
        final it = q.next();
        if (it == null) break;
        q.fail(it.block.id, 'err', retryable: true);
      }
      expect(q.failedCount, 1);
    });

    test('不可重试直接 failed', () {
      final q = TranslateQueue(<TranslateBlock>[_b('a', BlockKind.text, 'A')]);
      q.next();
      q.fail('a', '鉴权失败', retryable: false);
      expect(q.failedCount, 1);
      expect(q.next(), isNull);
    });
  });

  group('编排器', () {
    test('全部翻译成功', () async {
      final q = TranslateQueue(<TranslateBlock>[
        _b('h', BlockKind.title, '标题'),
        _b('t', BlockKind.text, '正文'),
      ]);
      final p = FakeProvider();
      final runner = TranslateRunner(provider: p, glossary: Glossary());
      final r = await runner.run(q);
      expect(r.ok, isTrue);
      expect(r.translated, 2);
      expect(q.items.first.block.translatedText, 'Title');
      expect(p.calls, 2);
    });

    test('翻译器不可用 -> 全部 skipped，不发请求', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', BlockKind.text, '正文')]);
      final p = FakeProvider(available: false);
      final r = await TranslateRunner(provider: p, glossary: Glossary()).run(q);
      expect(r.skipped, 1);
      expect(r.translated, 0);
      expect(p.calls, 0);
    });

    test('校验不通过会重试一次（默认）', () async {
      final q = TranslateQueue(<TranslateBlock>[
        _b('a', BlockKind.text, '第 3 章'),
      ]);
      // 假翻译器丢掉数字，校验失败，重试后仍失败 -> 记 failed
      final p = FakeProvider();
      final r = await TranslateRunner(
        provider: p,
        glossary: Glossary(),
        sourceLang: 'zh',
        targetLang: 'en',
      ).run(q);
      expect(p.calls, 2, reason: '首次 + 重试一次');
      expect(r.failed, 1);
      expect(q.items.first.error, isNotNull);
    });

    test('provider 抛可重试异常 -> 按 maxAttempts 重试', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', BlockKind.text, '正文')]);
      final p = FakeProvider(failTimes: 1);
      final r = await TranslateRunner(provider: p, glossary: Glossary()).run(q);
      expect(r.ok, isTrue, reason: '第二次成功');
      expect(p.calls, 2);
    });

    test('请求带上了术语表和前后上下文', () async {
      final q = TranslateQueue(<TranslateBlock>[
        _b('a', BlockKind.text, '正文A'),
        _b('b', BlockKind.text, '正文B'),
        _b('c', BlockKind.text, '正文C'),
      ]);
      final captured = <TranslateRequest>[];
      final p = _CapturingProvider(captured);
      await TranslateRunner(
        provider: p,
        glossary: Glossary(<String, String>{'DNA': 'DNA分子'}),
      ).run(q);
      final b = captured.firstWhere((e) => e.blockId == 'b');
      expect(b.prevContext, '正文A');
      expect(b.nextContext, '正文C');
      expect(b.glossary['DNA'], 'DNA分子');
    });
  });
}

/// 记录请求的假翻译器（原样返回，保证校验通过）。
class _CapturingProvider implements TranslationProvider {
  _CapturingProvider(this.captured);
  final List<TranslateRequest> captured;

  @override
  String get name => 'capturing';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    captured.add(request);
    return TranslateResult(request.sourceText);
  }
}
