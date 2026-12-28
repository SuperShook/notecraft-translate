import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/hover_lookup.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';

/// 可控的假 provider：记录被查询的词，可延迟返回。
class _FakeProvider implements LookupProvider {
  _FakeProvider({this.delay = const Duration(milliseconds: 10)});

  final Duration delay;
  final List<String> asked = <String>[];

  @override
  String get id => 'fake';

  @override
  String get name => 'fake';

  @override
  LookupKind get kind => LookupKind.dictionary;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    asked.add(text);
    await Future<void>.delayed(delay);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'fake', word: text, definitions: <String>['释义 $text']),
    ]);
  }
}

void main() {
  group('AI 翻译（OpenAI 兼容 /chat/completions）', () {
    test('请求体与鉴权头正确，能解析出译文', () async {
      Uri? seenUri;
      Map<String, String>? seenHeaders;
      Object? seenBody;
      final AiTranslateProvider p = AiTranslateProvider(
        (Uri uri, Map<String, String> headers, Object body) async {
          seenUri = uri;
          seenHeaders = headers;
          seenBody = body;
          return <String, Object?>{
            'choices': <Object?>[
              <String, Object?>{
                'message': <String, Object?>{'content': '你好，世界'},
              },
            ],
          };
        },
        const AiTranslateConfig(
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-chat',
          apiKey: 'sk-test',
          targetLang: 'Chinese',
        ),
      );

      final LookupResult r = await p.lookup('hello world');
      expect(r.entries.first.translation, '你好，世界');
      expect(seenUri.toString(), 'https://api.deepseek.com/v1/chat/completions');
      expect(seenHeaders!['Authorization'], 'Bearer sk-test');
      final Map<Object?, Object?> body = seenBody! as Map<Object?, Object?>;
      expect(body['model'], 'deepseek-chat');
      expect((body['messages']! as List<Object?>).length, 2);
    });

    test('本地 Ollama：baseUrl 指向 localhost、无 key 时不带 Authorization', () async {
      Map<String, String>? headers;
      final AiTranslateProvider p = AiTranslateProvider(
        (Uri uri, Map<String, String> h, Object body) async {
          headers = h;
          return <String, Object?>{
            'choices': <Object?>[
              <String, Object?>{
                'message': <String, Object?>{'content': '译文'},
              },
            ],
          };
        },
        const AiTranslateConfig(
            baseUrl: 'http://127.0.0.1:11434/v1', model: 'qwen2.5'),
      );
      await p.lookup('hi');
      expect(headers!.containsKey('Authorization'), isFalse);
      expect(p.config.endpoint.toString(),
          'http://127.0.0.1:11434/v1/chat/completions');
    });

    test('清掉模型多余的引号与前缀', () {
      expect(cleanTranslation('“你好”'), '你好');
      expect(cleanTranslation('译文：你好'), '你好');
      expect(cleanTranslation('Translation: hello'), 'hello');
      expect(cleanTranslation('  原样  '), '原样');
    });

    test('空 choices 返回空结果，不抛异常', () async {
      final AiTranslateProvider p = AiTranslateProvider(
        (Uri u, Map<String, String> h, Object b) async =>
            <String, Object?>{'choices': <Object?>[]},
        const AiTranslateConfig(baseUrl: 'http://x/v1', model: 'm'),
      );
      expect((await p.lookup('x')).isEmpty, isTrue);
    });
  });

  group('MyMemory / DeepL', () {
    test('MyMemory 解析 translatedText；源语言不用 auto（该服务不支持）', () async {
      Uri? seen;
      final MyMemoryProvider p = MyMemoryProvider((Uri uri) async {
        seen = uri;
        return <String, Object?>{
          'responseData': <String, Object?>{'translatedText': '你好'},
        };
      });
      expect((await p.lookup('hello')).entries.first.translation, '你好');
      expect(seen!.queryParameters['langpair'], 'en|zh-CN');
      // 中文原文 → 翻成英文
      await p.lookup('你好');
      expect(seen!.queryParameters['langpair'], 'zh-CN|en');
    });

    test('DeepL 解析 translations[0].text', () async {
      final DeepLTranslateProvider p = DeepLTranslateProvider(
        (Uri u, Map<String, String> h, Map<String, String> form) async =>
            <String, Object?>{
          'translations': <Object?>[
            <String, Object?>{'text': '你好世界'},
          ],
        },
        apiKey: 'k',
      );
      expect((await p.lookup('hello world')).entries.first.translation, '你好世界');
    });
  });

  group('悬停取词控制器（雏形）', () {
    testWidgets('停住 320ms 才查；移动位置不重查', (WidgetTester tester) async {
      final _FakeProvider fp = _FakeProvider();
      final HoverLookupController c = HoverLookupController(
        provider: fp,
        delay: const Duration(milliseconds: 30),
      );
      addTearDown(c.dispose);

      c.hover('hello', const Offset(10, 10));
      expect(c.loading, isTrue);
      expect(fp.asked, isEmpty, reason: '防抖期内不该查');
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(fp.asked, <String>['hello']);
      expect(c.result, isNotNull);

      c.hover('hello', const Offset(40, 40));
      await tester.pump(const Duration(milliseconds: 60));
      expect(fp.asked, <String>['hello'], reason: '同一个词只查一次');
      expect(c.anchor, const Offset(40, 40));
    });

    testWidgets('离开立即取消，未查的请求不再返回', (WidgetTester tester) async {
      final _FakeProvider fp = _FakeProvider();
      final HoverLookupController c = HoverLookupController(
        provider: fp,
        delay: const Duration(milliseconds: 30),
      );
      addTearDown(c.dispose);

      c.hover('word', const Offset(0, 0));
      c.leave();
      await tester.pump(const Duration(milliseconds: 60));
      expect(fp.asked, isEmpty);
      expect(c.visible, isFalse);
    });

    testWidgets('换词会取消上一次请求（只留最新一次结果）', (WidgetTester tester) async {
      final _FakeProvider fp = _FakeProvider();
      final HoverLookupController c = HoverLookupController(
        provider: fp,
        delay: const Duration(milliseconds: 10),
      );
      addTearDown(c.dispose);

      c.hover('a', const Offset(0, 0));
      await tester.pump(const Duration(milliseconds: 20));
      c.hover('b', const Offset(0, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      expect(c.word, 'b');
      expect(c.result!.query, 'b');
    });

    testWidgets('浮窗能画出来（雏形可用）', (WidgetTester tester) async {
      final HoverLookupController c = HoverLookupController(
        provider: _FakeProvider(delay: Duration.zero),
        delay: Duration.zero,
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: HoverLookupCard(controller: c)),
      ));
      c.hover('hello', const Offset(0, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      expect(find.text('hello'), findsOneWidget);
      expect(find.text('释义 hello'), findsOneWidget);
    });
  });
}
