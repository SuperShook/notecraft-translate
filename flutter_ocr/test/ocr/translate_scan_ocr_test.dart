import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_ocr/ocr/translate/scan_ocr.dart';
import 'package:flutter_ocr/ocr/translate/translate_pipeline.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';

class _EchoProvider implements TranslationProvider {
  _EchoProvider(this.to);
  final String Function(String source) to;
  int calls = 0;
  @override
  String get name => 'echo';
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    calls += 1;
    return TranslateResult(to(request.sourceText));
  }
}

void main() {
  final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;
  final scanPdf = File('../fixtures/F1_p1.pdf');
  final nativePdf = File('../.tmp/abtest/mixed_page.pdf');
  final font = File(r'C:\Windows\Fonts\simhei.ttf');

  group('DefaultScanOcr 懒建', () {
    test('构造不碰模型；调用前不初始化', () {
      final o = DefaultScanOcr();
      expect(o.isInitialized, isFalse);
      expect(o.calls, 0);
      expect(o.modelsDir, isNull);
    });
  });

  group('translatePdf 扫描件走 OCR', () {
    test('注入 ocrPage：扫页 -> OCR 框 -> 块 -> 翻译 -> 导出', () async {
      if (!hasPdfium || !scanPdf.existsSync() || !font.existsSync()) {
        markTestSkipped('缺 pdfium / F1_p1.pdf / 字体');
        return;
      }
      var ocrCalls = 0;
      final out = File('../.tmp/abtest/scan_translate_out.pdf');
      if (out.existsSync()) out.deleteSync();
      final provider = _EchoProvider((s) => 'Line one');
      final res = await translatePdf(
        srcPath: scanPdf.path,
        outPath: out.path,
        provider: provider,
        fontBytes: font.readAsBytesSync(),
        sourceLang: 'zh',
        targetLang: 'en',
        maxPages: 1,
        ocrPage: (page, image) async {
          ocrCalls += 1;
          expect(image.width, greaterThan(0));
          expect(image.height, greaterThan(0));
          return <OcrBox>[
            OcrBox(<double>[100, 100, 400, 100, 400, 120, 100, 120], '第一行', 0.95),
            OcrBox(<double>[100, 130, 400, 130, 400, 150, 100, 150], '第二行', 0.95),
          ];
        },
      );
      expect(ocrCalls, 1);
      expect(res.blocks, isNotEmpty);
      expect(res.queue.doneCount, greaterThan(0));
      expect(res.export, isNotNull);
      expect(res.export!.whiteouts, greaterThan(0));
      expect(res.export!.failed, 0);
      expect(out.existsSync(), isTrue);
    });

    test('shouldCancel=true：立刻取消，不 OCR、不导出', () async {
      if (!hasPdfium || !scanPdf.existsSync() || !font.existsSync()) {
        markTestSkipped('缺 pdfium / F1_p1.pdf / 字体');
        return;
      }
      var ocrCalls = 0;
      final out = File('../.tmp/abtest/cancel_out.pdf');
      if (out.existsSync()) out.deleteSync();
      final res = await translatePdf(
        srcPath: scanPdf.path,
        outPath: out.path,
        provider: _EchoProvider((s) => 'Line one'),
        fontBytes: font.readAsBytesSync(),
        maxPages: 1,
        ocrPage: (page, image) async {
          ocrCalls += 1;
          return const <OcrBox>[];
        },
        shouldCancel: () => true,
      );
      expect(ocrCalls, 0);
      expect(res.blocks, isEmpty);
      expect(res.export, isNull);
      expect(out.existsSync(), isFalse);
    });

    test('原生 PDF 有文字层：不调 OCR（回调一调就抛）', () async {
      if (!hasPdfium || !nativePdf.existsSync() || !font.existsSync()) {
        markTestSkipped('缺 pdfium / mixed_page.pdf / 字体');
        return;
      }
      final out = File('../.tmp/abtest/native_translate_out.pdf');
      if (out.existsSync()) out.deleteSync();
      final provider = _EchoProvider((s) => s);
      final res = await translatePdf(
        srcPath: nativePdf.path,
        outPath: out.path,
        provider: provider,
        fontBytes: font.readAsBytesSync(),
        sourceLang: 'en',
        targetLang: 'en',
        maxPages: 1,
        ocrPage: (page, image) async => throw StateError('原生 PDF 不该走 OCR'),
      );
      expect(res.blocks, isNotEmpty);
      expect(provider.calls, greaterThan(0));
      expect(res.queue.doneCount, greaterThan(0));
      expect(out.existsSync(), isTrue);
    });
  });
}
