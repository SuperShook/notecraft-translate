import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/native_font_size.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

void main() {
  group('原生字号：pdf_document 读 Tf 字号（纯 Dart，无 FFI）', () {
    final mixed = File('../.tmp/abtest/mixed_page.pdf');

    test('mixed_page 第 0 页：有文字元素、字号 15/10.5/9，文本含 Kinase', () {
      if (!mixed.existsSync()) {
        markTestSkipped('缺样本 ' + mixed.path);
        return;
      }
      final runs = nativeFontRunsOfPage(mixed.path, 0);
      expect(runs, isNotEmpty);
      final sizes = <String>{
        for (final r in runs) r.fontSizePt.toStringAsFixed(1),
      };
      expect(sizes, containsAll(<String>['15.0', '10.5', '9.0']));
      expect(runs.any((r) => r.text.contains('Kinase')), isTrue);
      // 框在页用户空间（y 向上）：bottom < top
      expect(runs.first.bottom, lessThan(runs.first.top));
    });

    test('越界页号返回空表', () {
      if (!mixed.existsSync()) {
        markTestSkipped('缺样本 ' + mixed.path);
        return;
      }
      expect(nativeFontRunsOfPage(mixed.path, 99), isEmpty);
    });
  });

  group('attachNativeFontSizes：框重叠选字号', () {
    test('未旋转：重叠的 span 拿到字号，不重叠的不贴键', () {
      final spans = <Map<String, dynamic>>[
        <String, dynamic>{
          'text': 'a',
          'bbox_px': <double>[10, 20, 120, 35],
        },
        <String, dynamic>{
          'text': 'b',
          'bbox_px': <double>[400, 400, 500, 420],
        },
      ];
      const runs = <NativeFontRun>[
        NativeFontRun(
          text: 'a',
          fontSizePt: 12,
          left: 10,
          bottom: 165,
          right: 120,
          top: 180,
        ),
      ];
      final n = attachNativeFontSizes(
        spans,
        runs,
        pageWidthPt: 200,
        pageHeightPt: 200,
        quarters: 0,
        dpi: 72,
      );
      expect(n, 1);
      expect(spans[0]['size_pt'], 12.0);
      expect(spans[1].containsKey('size_pt'), isFalse);
    });

    test('非零 CropBox 原点：反解到 PDF 内容流时补回 left/bottom 偏移', () {
      final rect = pageUserSpaceRectOfDisplayBox(
        displayBoxPt: const <double>[37.35, 92.48, 79.26, 101.35],
        pageWidthPt: 503.28,
        pageHeightPt: 684.36,
        quarters: 0,
        cropLeftPt: 49.98,
        cropBottomPt: 25.50,
      );
      expect(rect[0], closeTo(87.33, 0.02));
      expect(rect[1], closeTo(608.51, 0.02));
      expect(rect[2], closeTo(129.24, 0.02));
      expect(rect[3], closeTo(617.38, 0.02));
    });

    test('非零 CropBox 原点：span 尺寸命中内容流字号', () {
      final spans = <Map<String, dynamic>>[
        <String, dynamic>{
          'text': 'Publisher:',
          'bbox_px': <double>[37.35, 92.48, 79.26, 101.35],
        },
      ];
      const runs = <NativeFontRun>[
        NativeFontRun(
          text: 'Publisher:',
          fontSizePt: 12,
          left: 87.33,
          bottom: 608.51,
          right: 129.24,
          top: 617.38,
        ),
      ];
      expect(
        attachNativeFontSizes(
          spans,
          runs,
          pageWidthPt: 503.28,
          pageHeightPt: 684.36,
          quarters: 0,
          dpi: 72,
          cropLeftPt: 49.98,
          cropBottomPt: 25.50,
        ),
        1,
      );
      expect(spans.single['size_pt'], 12.0);
    });

    test('旋转 90°（q=1）：显示方向 bbox 反解回页用户空间后仍能对上', () {
      // 原页 W=200,H=100；未旋转字形框 dx=[10,20], dy(top-down)=[30,40]
      // 旋转后显示 bbox = [H-dy1, dx0, H-dy0, dx1] = [60,10,70,20]
      final spans = <Map<String, dynamic>>[
        <String, dynamic>{
          'text': 'a',
          'bbox_px': <double>[60, 10, 70, 20],
        },
      ];
      const runs = <NativeFontRun>[
        NativeFontRun(
          text: 'a',
          fontSizePt: 7,
          left: 10,
          bottom: 60,
          right: 20,
          top: 70,
        ),
      ];
      attachNativeFontSizes(
        spans,
        runs,
        pageWidthPt: 200,
        pageHeightPt: 100,
        quarters: 1,
        dpi: 72,
      );
      expect(spans[0]['size_pt'], 7.0);
    });

    test('dpi=200 的像素框换算成 pt 后对得上', () {
      final spans = <Map<String, dynamic>>[
        <String, dynamic>{
          'text': 'a',
          'bbox_px': <double>[0, 0, 200, 40],
        },
      ];
      // 200px @200dpi = 72pt 宽 → [0, W-...]: 用户空间 [0, H-14.4, 72, H]
      const runs = <NativeFontRun>[
        NativeFontRun(
          text: 'a',
          fontSizePt: 10.5,
          left: 0,
          bottom: 185.6,
          right: 72,
          top: 200,
        ),
      ];
      attachNativeFontSizes(
        spans,
        runs,
        pageWidthPt: 200,
        pageHeightPt: 200,
        quarters: 0,
        dpi: 200,
      );
      expect(spans[0]['size_pt'], 10.5);
    });
  });

  group('接进 spansFromTextLayer（需 pdfium）', () {
    final mixed = File('../.tmp/abtest/mixed_page.pdf');
    final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;

    test('span 带 size_pt：标题 15.0、正文 10.5、图注 9.0', () {
      if (!hasPdfium || !mixed.existsSync()) {
        markTestSkipped('缺 pdfium 或样本');
        return;
      }
      final spans = spansFromTextLayer(mixed.path, 0, dpi: 200);
      expect(spans, isNotEmpty);
      // 按「包含这段文字」找 span：同行的相邻片段会并成一个 span（行内切段阈值
      // 现在取本行字高，标题/正文大字的词被并进整行），不再保证逐词独立。
      double? sizeOf(String needle) {
        for (final s in spans) {
          final t = (s['text'] as String).replaceAll(RegExp(r'\s'), '');
          if (t.contains(needle) && s['size_pt'] is num) {
            return (s['size_pt'] as num).toDouble();
          }
        }
        return null;
      }

      expect(sizeOf('3.2'), 15.0);
      expect(sizeOf('DNAdamagecheckpoint'), 15.0);
      expect(sizeOf('它监测'), 10.5);
      // 图注（9pt）
      expect(
        spans.any((s) => s['size_pt'] == 9.0),
        isTrue,
        reason: '图注 span 应带 size_pt 9.0',
      );
    });
  });
}
