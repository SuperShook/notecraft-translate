import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart' show ReaderPalette;
import 'package:notecraft/translate_view/translated_view_page.dart';

void main() {
  testWidgets('译文视图页：显示翻译基座的服务/模型/端点；未填 Key 点开始给出提示', (WidgetTester tester) async {
    const TranslateSettings s = TranslateSettings(
      providerId: 'ai',
      baseUrl: 'https://example.com/v1',
      model: 'm1',
      apiKey: '',
    );
    await tester.pumpWidget(MaterialApp(
      home: TranslatedViewPage(
        pdfBytes: Uint8List(0),
        title: 'demo',
        bookKey: 'demo',
        palette: const ReaderPalette(false),
        settingsOf: () => s,
        postJson: (Uri uri, Map<String, String> headers, Object body) async => null,
      ),
    ));
    expect(find.textContaining('翻译 · demo'), findsOneWidget);
    expect(find.text('AI 翻译'), findsOneWidget);
    expect(find.text('m1'), findsOneWidget);
    expect(find.text('https://example.com/v1/chat/completions'), findsOneWidget);
    expect(find.text('开始翻译'), findsOneWidget);
    await tester.ensureVisible(find.text('开始翻译'));
    await tester.tap(find.text('开始翻译'));
    await tester.pump();
    expect(find.textContaining('API Key'), findsOneWidget);
  });
}
