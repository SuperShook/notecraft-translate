import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/paragraph_translate.dart';

/// 假翻译器：给每段加前缀，方便断言"结构有没有保住"。
class _FakeTranslator implements LookupProvider {
  _FakeTranslator({this.failOn = const <String>{}});

  final Set<String> failOn;
  final List<String> asked = <String>[];

  @override
  String get id => 'fake';

  @override
  String get name => 'fake';

  @override
  LookupKind get kind => LookupKind.translation;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    asked.add(text);
    if (failOn.contains(text)) {
      return LookupResult.empty(text);
    }
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'fake', word: text, translation: '[译]$text'),
    ]);
  }
}

void main() {
  group('切段', () {
    test('按空行分段，丢掉空段', () {
      final List<TranslateSegment> segs =
          splitSegments('第一段\n\n第二段\n\n\n第三段\n', maxChars: 100);
      expect(segs.map((TranslateSegment s) => s.text).toList(),
          <String>['第一段', '第二段', '第三段']);
      expect(segs.map((TranslateSegment s) => s.index).toList(), <int>[0, 1, 2]);
    });

    test('单段过长按句子切，且每片不超过上限', () {
      final String long = ('这是一个句子。' * 40); // 280 字
      final List<TranslateSegment> segs = splitSegments(long, maxChars: 100);
      expect(segs.length, greaterThan(1));
      for (final TranslateSegment s in segs) {
        expect(s.text.length, lessThanOrEqualTo(100));
      }
    });

    test('没有任何句子标点也能硬切', () {
      final String noPunct = 'a' * 250;
      final List<TranslateSegment> segs = splitSegments(noPunct, maxChars: 100);
      expect(segs.length, 3);
      for (final TranslateSegment s in segs) {
        expect(s.text.length, lessThanOrEqualTo(100));
      }
    });

    test('空文本 → 空段表', () {
      expect(splitSegments('   \n\n  '), isEmpty);
    });
  });

  group('逐段翻译', () {
    test('结构保住：段数一致、段间空一行', () async {
      final _FakeTranslator t = _FakeTranslator();
      final ParagraphTranslation r =
          await translateParagraphs('第一段\n\n第二段', provider: t);
      expect(r.pieces, <String>['[译]第一段', '[译]第二段']);
      expect(r.join(), '[译]第一段\n\n[译]第二段');
      expect(r.hasFailure, isFalse);
    });

    test('某段失败：该段保留原文，其余照翻', () async {
      final _FakeTranslator t = _FakeTranslator(failOn: <String>{'第二段'});
      final ParagraphTranslation r =
          await translateParagraphs('第一段\n\n第二段\n\n第三段', provider: t);
      expect(r.pieces[1], '第二段');
      expect(r.pieces[0], '[译]第一段');
      expect(r.failures, <int>[1]);
      expect(r.hasFailure, isTrue);
    });

    test('进度回调按段触发', () async {
      final _FakeTranslator t = _FakeTranslator();
      final List<String> progress = <String>[];
      await translateParagraphs(
        'a\n\nb\n\nc',
        provider: t,
        onProgress: (int done, int total) => progress.add('$done/$total'),
      );
      expect(progress, <String>['1/3', '2/3', '3/3']);
    });

    test('provider 抛异常也不中断：该段保留原文', () async {
      final _ThrowingTranslator t = _ThrowingTranslator();
      final ParagraphTranslation r =
          await translateParagraphs('一段\n\n二段', provider: t);
      expect(r.pieces, <String>['一段', '二段']);
      expect(r.allFailed, isTrue);
    });
  });
}

class _ThrowingTranslator implements LookupProvider {
  @override
  String get id => 'boom';

  @override
  String get name => 'boom';

  @override
  LookupKind get kind => LookupKind.translation;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    throw StateError('network down');
  }
}
