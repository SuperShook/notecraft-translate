import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/json_text.dart';
import 'package:notecraft/reader/reading/reading_extension.dart';
import 'package:notecraft/reader/reading/translate_extension.dart';
import 'package:notecraft/reader/reading/vocabulary_extension.dart';

class _Stub implements LookupProvider {
  _Stub(this.reply);
  final String reply;
  final List<String> asked = <String>[];

  @override
  String get id => 'stub';
  @override
  String get name => 'stub';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    asked.add(text);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'stub', word: text, translation: reply),
    ]);
  }
}

void main() {
  group('上下文窗口（照 DeepTutor 的 grounding_context）', () {
    test('取选区前后各一段，两端加省略号', () {
      final String page = '${'A' * 2000}SELECTION${'B' * 2000}';
      final String ctx =
          groundingContext(page, 'SELECTION', radius: 100, maxChars: 6000);
      expect(ctx.contains('SELECTION'), isTrue);
      expect(ctx.startsWith('…'), isTrue);
      expect(ctx.endsWith('…'), isTrue);
      expect(ctx.length, lessThan(400));
    });

    test('选区不在可见文本里 → 退回页首一段', () {
      final String ctx = groundingContext('hello world', 'not-there');
      expect(ctx, 'hello world');
    });

    test('空可见文本 → 空上下文', () {
      expect(groundingContext('', 'x'), '');
    });
  });

  group('接地提示词（selection + surrounding_context + target_language）', () {
    test('包含三个字段且是合法 JSON', () {
      const ReadingContext ctx = ReadingContext(
        selection: 'hello',
        visibleText: 'say hello world',
        locale: 'zh-CN',
      );
      final String p = groundedPrompt(ctx);
      expect(p, contains('"selection"'));
      expect(p, contains('"surrounding_context"'));
      expect(p, contains('"target_language"'));
      expect(p, contains('zh-CN'));
    });

    test('引号/换行被正确转义', () {
      const ReadingContext ctx =
          ReadingContext(selection: 'a "b"\nc', visibleText: '');
      final String p = groundedPrompt(ctx);
      expect(p, contains(r'\"b\"'));
      expect(p, contains(r'\n'));
    });
  });

  group('JSON 解析（模型常加围栏/废话）', () {
    test('纯 JSON', () {
      expect(parseJsonObject('{"a":1}')?['a'], 1);
    });
    test('带 ```json 围栏', () {
      expect(parseJsonObject('```json\n{"a":2}\n```')?['a'], 2);
    });
    test('前后有废话', () {
      expect(parseJsonObject('好的，结果如下：{"a":3} 以上。')?['a'], 3);
    });
    test('坏 JSON 返回 null', () {
      expect(parseJsonObject('not json'), isNull);
      expect(parseJsonObject(''), isNull);
    });
  });

  group('翻译扩展', () {
    test('解析出译文/备选/译注', () {
      final ReadingResult r = TranslateExtension.parseTranslation(
        '{"translation":"你好","alternatives":["您好"],"note":"正式场合用您好"}',
      );
      expect(r.message, '你好');
      expect(r.items.first.body, '您好');
      expect(r.note, '正式场合用您好');
    });

    test('模型没给 JSON → 降级成纯文本，不丢内容', () {
      final ReadingResult r =
          TranslateExtension.parseTranslation('直接给了一段译文');
      expect(r.message, '直接给了一段译文');
      expect(r.error, isEmpty);
    });

    test('空译文 → 失败', () {
      expect(TranslateExtension.parseTranslation('{"translation":""}').error,
          isNotEmpty);
    });

    test('run：把接地提示词发给 provider（含上下文）', () async {
      final _Stub stub = _Stub('{"translation":"译好了"}');
      final TranslateExtension ext = TranslateExtension(provider: stub);
      final ReadingResult r = await ext.run(
        ext.actions.first,
        const ReadingContext(
            selection: 'hello', visibleText: 'say hello world'),
      );
      expect(r.message, '译好了');
      expect(stub.asked.single, contains('surrounding_context'));
      expect(stub.asked.single, contains('hello'));
    });

    test('run：没选中文字直接失败，不发请求', () async {
      final _Stub stub = _Stub('{}');
      final TranslateExtension ext = TranslateExtension(provider: stub);
      final ReadingResult r = await ext.run(
          ext.actions.first, const ReadingContext(selection: '  '));
      expect(r.error, isNotEmpty);
      expect(stub.asked, isEmpty);
    });
  });

  group('查词 / 学习引导扩展', () {
    test('查词解析出词条', () {
      final ReadingResult r = VocabularyExtension.parseVocabulary(
        '{"terms":[{"term":"Fed","meaning":"美联储","usage":"文中指美国央行"}]}',
      );
      expect(r.items.single.title, 'Fed');
      expect(r.items.single.body, '美联储');
      expect(r.items.single.note, '文中指美国央行');
    });

    test('学习引导解析出焦点与步骤', () {
      final ReadingResult r = StudyGuidanceExtension.parseGuidance(
        '{"focus":"理解因果关系","steps":["找出证据","建立联系","用自己的话复述"]}',
      );
      expect(r.message, '理解因果关系');
      expect(r.items.length, 3);
      expect(r.items.first.title, '第 1 步');
    });

    test('坏 JSON 降级成纯文本', () {
      expect(VocabularyExtension.parseVocabulary('随便一段解释').message,
          '随便一段解释');
      expect(StudyGuidanceExtension.parseGuidance('随便一段建议').message,
          '随便一段建议');
    });
  });
}
