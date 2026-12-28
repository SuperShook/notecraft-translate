import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/assistant/assistant_panel.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _JsonProvider implements LookupProvider {
  @override
  String get id => 'json';
  @override
  String get name => 'json';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async =>
      LookupResult(query: text, entries: <LookupEntry>[
        LookupEntry(
          source: 'json',
          word: text,
          translation:
              '{"translation":"你好世界","alternatives":["您好，世界"],"note":"正式场合用您好"}',
        ),
      ]);
}

Widget _host(AssistantController c) => MaterialApp(
      home: Scaffold(
        body: AssistantPanel(
          controller: c,
          onClose: () {},
          targetLang: 'zh-CN',
          onTargetLangChanged: (String _) {},
          autoTranslate: false,
          onAutoTranslateChanged: (bool _) {},
          providerId: 'ai',
          onProviderChanged: (String _) {},
          tab: 0,
          onTabChanged: (int _) {},
        ),
      ),
    );

void main() {
  testWidgets('侧栏显示备选译文与译注', (WidgetTester tester) async {
    final AssistantController c =
        AssistantController(provider: _JsonProvider(), targetLang: 'zh-CN');
    await c.translate('Hello world');
    await tester.pumpWidget(_host(c));
    await tester.pumpAndSettle();

    expect(find.text('你好世界'), findsOneWidget);
    expect(find.text('备选译文'), findsOneWidget);
    expect(find.text('1. 您好，世界'), findsOneWidget);
    expect(find.text('译注'), findsOneWidget);
    expect(find.text('正式场合用您好'), findsOneWidget);
  });

  testWidgets('纯文本引擎（无备选/译注）不显示这两块', (WidgetTester tester) async {
    final AssistantController c =
        AssistantController(provider: _PlainProvider(), targetLang: 'zh-CN');
    await c.translate('Hi');
    await tester.pumpWidget(_host(c));
    await tester.pumpAndSettle();
    expect(find.text('译文：Hi'), findsOneWidget);
    expect(find.text('备选译文'), findsNothing);
    expect(find.text('译注'), findsNothing);
  });
}


class _PlainProvider implements LookupProvider {
  @override
  String get id => 'plain';
  @override
  String get name => 'plain';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async =>
      LookupResult(query: text, entries: <LookupEntry>[
        LookupEntry(source: 'plain', word: text, translation: '译文：$text'),
      ]);
}
