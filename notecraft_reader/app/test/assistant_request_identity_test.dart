import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/assistant/assistant_panel.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

/// 每个请求挂起，由测试决定谁先完成。
class _Gate implements LookupProvider {
  final List<Completer<String>> pending = <Completer<String>>[];

  @override
  String get id => 'gate';
  @override
  String get name => 'gate';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final Completer<String> c = Completer<String>();
    pending.add(c);
    final String v = await c.future;
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'gate', word: text, translation: v),
    ]);
  }
}

void main() {
  group('T07 Q19 · 翻译结果必须有请求归属', () {
    test('慢 A + 快 B：B 完成后 A 才回来，结果必须是 B 的', () async {
      final _Gate gate = _Gate();
      final AssistantController c =
          AssistantController(provider: gate, targetLang: 'zh-CN');

      final Future<void> a = c.translate('AAA');
      final Future<void> b = c.translate('BBB');

      // B 先回来
      gate.pending[1].complete('译:B');
      await b;
      expect(c.result, '译:B');
      expect(c.source, 'BBB');

      // A 后回来 —— 必须被丢弃
      gate.pending[0].complete('译:A');
      await a;
      expect(c.result, '译:B', reason: '过期的 A 不许覆盖 B');
      expect(c.source, 'BBB');
      expect(c.status, AssistantStatus.done);
    });

    test('clear 之后旧请求回来，不许把结果写回去', () async {
      final _Gate gate = _Gate();
      final AssistantController c =
          AssistantController(provider: gate, targetLang: 'zh-CN');

      final Future<void> a = c.translate('AAA');
      c.clear();
      gate.pending[0].complete('译:A');
      await a;

      expect(c.result, isEmpty);
      expect(c.status, AssistantStatus.idle);
    });

    test('过期请求的进度不许改 UI（进度不倒退）', () async {
      final _Gate gate = _Gate();
      final AssistantController c =
          AssistantController(provider: gate, targetLang: 'zh-CN');
      final Future<void> a = c.translate('AAA');
      final Future<void> b = c.translate('BBB');
      gate.pending[1].complete('译:B');
      await b;
      final int doneAfterB = c.done;
      gate.pending[0].complete('译:A');
      await a;
      expect(c.done, doneAfterB);
      expect(c.result, '译:B');
    });
  });
}
