import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:toc_app/translate_job.dart';

/// 假翻译：保留所有数字、句数不变、全中文（过校验器与 QA）。
String _mockTranslate(String source) {
  final nums = RegExp(r'[0-9]+(?:[.,][0-9]+)*')
      .allMatches(source)
      .map((m) => m.group(0)!)
      .toSet()
      .toList();
  final ends = RegExp(r'[。！？!?；;]|\.(?=\s|$)').allMatches(source).length;
  final numStr = nums.isEmpty ? '' : nums.join(' ');
  if (ends == 0) {
    return '译' + numStr;
  }
  final b = StringBuffer();
  for (var i = 0; i < ends; i++) {
    b.write('译');
    if (i == 0 && numStr.isNotEmpty) b.write(numStr);
    b.write('。');
  }
  return b.toString();
}

void main() {
  test('完整流程（mock OpenAI 兼容接口）：job -> 编排 -> 导出 -> 读回文字', () async {
    final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;
    final pdf = File('../fixtures/realbooks/roskin50_orig.pdf');
    final font = File(r'C:\Windows\Fonts\simhei.ttf');
    if (!hasPdfium || !pdf.existsSync() || !font.existsSync()) {
      markTestSkipped('缺 pdfium / roskin50_orig.pdf / 字体');
      return;
    }

    final seen = <String, int>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest req) async {
      final body = await utf8.decoder.bind(req).join();
      final j = jsonDecode(body) as Map;
      final msgs = j['messages'] as List;
      final system = (msgs[0] as Map)['content'] as String;
      final user = (msgs[1] as Map)['content'] as String;
      String content;
      if (system.contains('只抽两类')) {
        seen['terms'] = (seen['terms'] ?? 0) + 1;
        content = '{"terms":[]}';
      } else if (system.contains('学术或技术领域')) {
        seen['domain'] = (seen['domain'] ?? 0) + 1;
        content = '{"domain":"生物","summary":"s","translation_guidance":"g"}';
      } else if (system.contains('风格指南')) {
        seen['style'] = (seen['style'] ?? 0) + 1;
        content =
            '{"register":"学术书面语","audience":"研究者","rules":[],"do_not_translate":[],"notes":""}';
      } else if (system.contains('定位准确性错误')) {
        seen['review'] = (seen['review'] ?? 0) + 1;
        content = '{"findings":[]}';
      } else if (system.contains('translations') && system.contains('item_id')) {
        seen['batch'] = (seen['batch'] ?? 0) + 1;
        final items = jsonDecode(user) as List;
        final translations = <Map<String, Object?>>[];
        for (final it in items) {
          final m = it as Map;
          translations.add(<String, Object?>{
            'item_id': m['item_id'],
            'translated_text': _mockTranslate((m['text'] ?? '').toString()),
            'decision': 'translate',
          });
        }
        content = jsonEncode(<String, Object?>{'translations': translations});
      } else {
        seen['other'] = (seen['other'] ?? 0) + 1;
        content = '中文译文。';
      }
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(<String, Object?>{
        'choices': <Object?>[
          <String, Object?>{
            'message': <String, Object?>{'role': 'assistant', 'content': content},
          },
        ],
      }));
      await req.response.close();
    });

    final out = File('../.tmp/abtest/mock_flow_out.pdf');
    if (out.existsSync()) out.deleteSync();
    try {
      final outcome = await runTranslateJob(
        TranslateJobRequest(
          pdfPath: pdf.path,
          outPath: out.path,
          endpoint: 'http://127.0.0.1:' + server.port.toString() + '/v1/chat/completions',
          apiKey: 'test-key',
          model: 'mock-model',
          fontBytes: font.readAsBytesSync(),
          sourceLang: 'en',
          targetLang: 'zh',
          pageSpec: '1',
          dpi: 200,
        ),
        onStep: (TranslateStep step, StepStatus st, [String? note]) {},
      );
      expect(outcome.ok, isTrue, reason: outcome.error);
      expect(outcome.failed, 0);
      expect(outcome.translated, greaterThan(0));
      // QA 跑过且全过（极小框的微溢出噪声已经过阈值过滤）。
      expect(outcome.qaNote, 'QA 通过');
      expect(out.existsSync(), isTrue);
      expect(seen['terms'], 1);
      expect(seen['domain'], 1);
      expect(seen['style'], 1);
      expect(seen['batch'], greaterThan(0));
      expect(seen['review'], greaterThan(0));
      final spans = spansFromTextLayer(out.path, 0, dpi: 200);
      final text = spans.map((s) => (s['text'] ?? '').toString()).join();
      expect(text.contains('译'), isTrue, reason: '输出 PDF 里应读回中文译文');
    } finally {
      await server.close(force: true);
    }
  });
}
