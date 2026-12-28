import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

/// P0 端到端：真实 PDF（原生文字层）-> spans -> TranslateBlock。
///
/// 只用原生路径，所以不需要模型，也不需要 OCR。
/// 样本不存在时整组跳过（不污染 CI）。
void main() {
  final sample =
      <String>[
            '../.tmp/abtest/mixed_page.pdf',
            '../.tmp/abtest/mixed_page.pdf',
            '.tmp/abtest/mixed_page.pdf',
          ]
          .map((p) => File(p))
          .firstWhere((f) => f.existsSync(), orElse: () => File('__missing__'));

  group('P0 端到端（原生文字层）', () {
    test('真实 PDF 能产出 block，且 span 不丢不重', () {
      if (!sample.existsSync()) {
        markTestSkipped('样本不存在：' + sample.path);
        return;
      }
      final spans = spansFromTextLayer(sample.path, 0);
      expect(spans, isNotEmpty);

      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks, isNotEmpty);

      final used = blocks.fold<int>(0, (a, b) => a + b.spanIds.length);
      final valid = spans.where((s) {
        final bb = s['bbox_px'];
        final tx = s['text'];
        if (bb is! List || bb.length != 4 || tx is! String) return false;
        if (tx.trim().isEmpty) return false;
        return (bb[2] as num) > (bb[0] as num) &&
            (bb[3] as num) > (bb[1] as num);
      }).length;
      expect(used, valid, reason: 'span 必须恰好被块引用一次');

      // block 的文本拼接必须覆盖所有 span 文本（顺序与 span 顺序一致）
      final joined = blocks.map((b) => b.sourceText).join(' ');
      for (final s in spans) {
        final tx = (s['text'] as String).trim();
        if (tx.isEmpty) continue;
        expect(joined.contains(tx), isTrue, reason: '丢了 span 文本：' + tx);
      }

      // 坐标口径：bboxPt = bboxPx * 72 / dpi
      for (final b in blocks) {
        final pt = b.bboxPt!;
        for (var i = 0; i < 4; i++) {
          expect(pt[i], closeTo(b.bboxPx[i] * 72.0 / 200.0, 1e-6));
        }
      }
    });

    test('真实 PDF：p12 目录家具不可译；p27 正文不混边注、题号 2..6 归右栏并与题干同块', () {
      final pdf = File(
        '../notecraft_reader/app/build/windows/x64/runner/Release/pdfcache/real-countries.pdf',
      );
      if (!pdf.existsSync()) {
        markTestSkipped('真源 PDF 不存在：' + pdf.path);
        return;
      }
      // p12：xii Detailed Contents 与 Review Questions 行 → kind=other（不可译）
      final s12 = spansFromTextLayer(pdf.path, 12, dpi: 200);
      final b12 = blocksFromSpans(page: 12, spans: s12, dpi: 200);
      final header = b12.firstWhere(
        (b) => b.sourceText.contains('Detailed Contents'),
      );
      expect(header.kind, BlockKind.other);
      final review = b12.firstWhere(
        (b) => b.sourceText.contains('Review Questions'),
      );
      expect(review.kind, BlockKind.other);
      final used12 = b12.fold<int>(0, (a, b) => a + b.spanIds.length);
      expect(used12, s12.length);
      expect(b12.expand((b) => b.spanIds).toSet().length, s12.length);

      // p27：正文/边注/问答
      final s27 = spansFromTextLayer(pdf.path, 27, dpi: 200);
      final b27 = blocksFromSpans(page: 27, spans: s27, dpi: 200);
      final t27 = b27.where((b) => b.kind == BlockKind.text).toList();
      // 1) 正文首行块不得含边注词 power（用词边界，避免 'power ' 尾随空格假阳性）
      final bodyFirst = t27
          .where((b) => b.sourceText.contains('Comparativists'))
          .toList();
      expect(bodyFirst, isNotEmpty);
      for (final b in bodyFirst) {
        expect(
          RegExp(r'\bpower\b').hasMatch(b.sourceText),
          isFalse,
          reason: '正文块混入边注 power：' + b.sourceText,
        );
        expect(
          b.sourceText.contains('Ability'),
          isFalse,
          reason: '正文块混入边注 Ability',
        );
      }
      // 2) 边注词独立成块（不在正文块里）
      expect(
        t27.any((b) => b.sourceText.contains('Ability ofA')),
        isTrue,
        reason: '边注应作为独立块存在',
      );
      // 3) 问答左块（含 The long-term trend）不得含题号 2..6
      final leftQ = t27
          .where((b) => b.sourceText.contains('The long-term trend'))
          .toList();
      expect(leftQ, isNotEmpty);
      for (final b in leftQ) {
        expect(
          RegExp(r'(^|\s)[2-6]\.\s').hasMatch(b.sourceText),
          isFalse,
          reason: '左栏正文混入题号：' + b.sourceText,
        );
      }
      // 4) 题号 2..6 不得单独成块；含题号的块必须在右栏（x0>250pt）且含题干文字
      for (final n in <int>[2, 3, 4, 5, 6]) {
        final tag = n.toString() + '.';
        expect(
          t27.any((b) => b.sourceText.trim() == tag),
          isFalse,
          reason: '题号 ' + tag + ' 不得单独成块',
        );
        final withMarker = t27
            .where(
              (b) => RegExp(
                '(^|\\s)' + n.toString() + r'\.\s',
              ).hasMatch(b.sourceText),
            )
            .toList();
        expect(withMarker, isNotEmpty, reason: '找不到题号 ' + tag);
        for (final b in withMarker) {
          expect(
            b.bboxPt![0],
            greaterThan(250.0),
            reason: '题号 ' + tag + ' 必须在右栏',
          );
          expect(
            b.sourceText.length,
            greaterThan(8),
            reason: '题号 ' + tag + ' 应与题干同块',
          );
        }
      }
      // 5) 题号 2. 与题干 Does democracy require 同块
      expect(
        t27.any(
          (b) =>
              RegExp(r'(^|\s)2\.\s').hasMatch(b.sourceText) &&
              b.sourceText.contains('Does democracy require'),
        ),
        isTrue,
        reason: '2. 应与 Does democracy require 同块',
      );
      final used27 = b27.fold<int>(0, (a, b) => a + b.spanIds.length);
      expect(used27, s27.length);
      expect(b27.expand((b) => b.spanIds).toSet().length, s27.length);
    });
  });
}
