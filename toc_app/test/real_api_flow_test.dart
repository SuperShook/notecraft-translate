import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:toc_app/translate_job.dart';

/// 真 API 全流程（env-gated，不把 key 写进仓库）：
///   DSH_TRANSLATE_ENDPOINT=https://host/v1/chat/completions
///   DSH_TRANSLATE_KEY=...
///   DSH_TRANSLATE_MODEL=...
void main() {
  test('真 API 全流程：job -> 编排 -> 导出 -> 读回', () async {
    final env = Platform.environment;
    final endpoint = env['DSH_TRANSLATE_ENDPOINT'] ?? '';
    final key = env['DSH_TRANSLATE_KEY'] ?? '';
    final model = env['DSH_TRANSLATE_MODEL'] ?? '';
    if (endpoint.isEmpty || key.isEmpty || model.isEmpty) {
      markTestSkipped('缺 DSH_TRANSLATE_* 环境变量');
      return;
    }
    final pdf = File('../fixtures/realbooks/roskin50_orig.pdf');
    final font = File(r'C:\Windows\Fonts\simhei.ttf');
    if (!pdf.existsSync() || !font.existsSync()) {
      markTestSkipped('缺 fixture 或字体');
      return;
    }
    final out = File('../.tmp/abtest/real_flow_p2.pdf');
    if (out.existsSync()) out.deleteSync();

    final stages = <String>[];
    final sw = Stopwatch()..start();
    final outcome = await runTranslateJob(
      TranslateJobRequest(
        pdfPath: pdf.path,
        outPath: out.path,
        endpoint: endpoint,
        apiKey: key,
        model: model,
        fontBytes: font.readAsBytesSync(),
        sourceLang: 'en',
        targetLang: 'zh',
        pageSpec: '2',
        dpi: 200,
      ),
      onStep: (TranslateStep step, StepStatus st, [String? note]) {
        stages.add(step.name + ':' + st.name + (note == null ? '' : '(' + note + ')'));
      },
    );
    sw.stop();

    stdout.writeln('耗时 ' + (sw.elapsedMilliseconds / 1000).toStringAsFixed(1) + 's');
    stdout.writeln('stages: ' + stages.join(' | '));
    stdout.writeln('ok=' + outcome.ok.toString() + ' err=' + (outcome.error ?? '-'));
    stdout.writeln('pages=' + outcome.pages.toString() +
        ' blocks=' + outcome.blocks.toString() +
        ' translated=' + outcome.translated.toString() +
        ' failed=' + outcome.failed.toString());
    stdout.writeln('qa=' + (outcome.qaNote ?? '-'));
    final blocks = outcome.doneBlocks ?? const <TranslateBlock>[];
    for (final b in blocks.take(10)) {
      final s = b.sourceText.replaceAll('\n', ' ');
      final t = (b.translatedText ?? '').replaceAll('\n', ' ');
      stdout.writeln('- [' + b.kind.name + '] ' +
          (s.length > 44 ? s.substring(0, 44) : s) +
          '  =>  ' +
          (t.length > 60 ? t.substring(0, 60) : t));
    }
    expect(outcome.ok, isTrue, reason: outcome.error);
    expect(out.existsSync(), isTrue);
    final spans = spansFromTextLayer(out.path, 1, dpi: 200);
    stdout.writeln('输出第 2 页 spans=' + spans.length.toString());
    expect(spans.isNotEmpty, isTrue);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
