import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/assistant/assistant_panel.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _FakeTranslator implements LookupProvider {
  _FakeTranslator({this.failAll = false});

  final bool failAll;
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
    if (failAll) return LookupResult.empty(text);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'fake', word: text, translation: '[译]$text'),
    ]);
  }
}

void main() {
  group('助手侧栏控制器', () {
    test('翻译成功：状态 done、结果按段拼回', () async {
      final _FakeTranslator t = _FakeTranslator();
      final AssistantController c = AssistantController(provider: t);
      await c.translate('第一段\n\n第二段');
      expect(c.status, AssistantStatus.done);
      expect(c.result, '[译]第一段\n\n[译]第二段');
      expect(c.failures, 0);
      expect(c.done, 2);
      expect(c.total, 2);
    });

    test('全部失败：状态 failed，结果保留原文', () async {
      final AssistantController c =
          AssistantController(provider: _FakeTranslator(failAll: true));
      await c.translate('一段');
      expect(c.status, AssistantStatus.failed);
      expect(c.result, '一段');
    });

    test('空文本不进入 working', () async {
      final _FakeTranslator t = _FakeTranslator();
      final AssistantController c = AssistantController(provider: t);
      await c.translate('   ');
      expect(c.status, AssistantStatus.idle);
      expect(t.asked, isEmpty);
    });

    test('clear 复位', () async {
      final AssistantController c =
          AssistantController(provider: _FakeTranslator());
      await c.translate('x');
      c.clear();
      expect(c.status, AssistantStatus.idle);
      expect(c.result, isEmpty);
      expect(c.source, isEmpty);
    });
  });

  group('侧栏渲染', () {
    testWidgets('空态提示 + 有内容后显示译文', (WidgetTester tester) async {
      final AssistantController c =
          AssistantController(provider: _FakeTranslator());
      addTearDown(c.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Row(children: <Widget>[
            const Expanded(child: SizedBox()),
            AssistantPanel(
              controller: c,
              onClose: () {},
              targetLang: 'zh-CN',
              onTargetLangChanged: (String _) {},
              autoTranslate: false,
              onAutoTranslateChanged: (bool _) {},
              providerId: 'google',
              onProviderChanged: (String _) {},
              tab: 0,
              onTabChanged: (int _) {},
            ),
          ]),
        ),
      ));
      expect(find.text('选中一段文字，点「翻译」'), findsOneWidget);

      await c.translate('hello');
      await tester.pumpAndSettle();
      expect(find.text('[译]hello'), findsOneWidget);
      expect(find.text('译成'), findsOneWidget);
      expect(find.text('选中即翻译'), findsOneWidget);
    });

    testWidgets('关闭按钮回调', (WidgetTester tester) async {
      final AssistantController c =
          AssistantController(provider: _FakeTranslator());
      addTearDown(c.dispose);
      bool closed = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Row(children: <Widget>[
            const Expanded(child: SizedBox()),
            AssistantPanel(
              controller: c,
              onClose: () => closed = true,
              targetLang: 'zh-CN',
              onTargetLangChanged: (String _) {},
              autoTranslate: false,
              onAutoTranslateChanged: (bool _) {},
              providerId: 'google',
              onProviderChanged: (String _) {},
              tab: 0,
              onTabChanged: (int _) {},
            ),
          ]),
        ),
      ));
      await tester.tap(find.byIcon(Icons.close));
      expect(closed, isTrue);
    });
  });
}
