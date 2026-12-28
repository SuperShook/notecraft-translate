// 翻译任务层：把 translatePdf 的进度回调翻成界面上的五步状态，
// 照 retain-pdf 的五步：文档准备 -> OCR 识别 -> 文本翻译 -> 版面重建 -> 完成。
//
// 界面（translate_page.dart）只认这里的类型；测试注入假的 TranslateJobFn。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_pipeline.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/text_spans.dart' show pdfPageCount;

import 'output_path.dart';

/// retain-pdf 的五步（顺序即展示顺序）。
enum TranslateStep { prepare, ocr, translate, rebuild, done }

extension TranslateStepLabel on TranslateStep {
  String get label {
    switch (this) {
      case TranslateStep.prepare:
        return '文档准备';
      case TranslateStep.ocr:
        return 'OCR 识别';
      case TranslateStep.translate:
        return '文本翻译';
      case TranslateStep.rebuild:
        return '版面重建';
      case TranslateStep.done:
        return '完成';
    }
  }
}

/// 一步的状态。
enum StepStatus { idle, running, done, failed, skipped }

/// 一次翻译任务的输入。
class TranslateJobRequest {
  const TranslateJobRequest({
    required this.pdfPath,
    required this.outPath,
    required this.endpoint,
    required this.apiKey,
    required this.model,
    required this.fontBytes,
    this.sourceLang = 'en',
    this.targetLang = 'zh',
    this.pageSpec = '',
    this.modelsDir,
    this.dpi = 200.0,
  });

  final String pdfPath;
  final String outPath;
  final String endpoint;
  final String apiKey;
  final String model;
  final Uint8List fontBytes;
  final String sourceLang;
  final String targetLang;

  /// 页码范围：空 = 全部；例 '1-5,8'（1 起）。
  final String pageSpec;

  /// OCR 模型目录（桌面必填；只遇到无文字层的页才用）。
  final String? modelsDir;
  final double dpi;
}

/// 一次翻译任务的结果。
class TranslateJobOutcome {
  const TranslateJobOutcome({
    required this.outPath,
    this.ok = false,
    this.cancelled = false,
    this.error,
    this.pages = 0,
    this.blocks = 0,
    this.translated = 0,
    this.failed = 0,
    this.qaNote,
    this.doneBlocks,
    this.dpi = 200.0,
  });

  final String outPath;
  final bool ok;
  final bool cancelled;
  final String? error;
  final int pages;
  final int blocks;
  final int translated;
  final int failed;

  /// QA 摘要（编排跑出来的才有）：'QA 通过' / 'QA N 条'。
  final String? qaNote;

  /// 译好的块（预览/阅读视图用）；失败或取消时为 null。
  final List<TranslateBlock>? doneBlocks;
  final double dpi;
}

typedef TranslateStepCallback = void Function(
    TranslateStep step, StepStatus status, [String? note]);

/// 每完成一块调用一次；item.block 是可变对象（item.block.translatedText 已写回）。
typedef TranslateProgressCallback = void Function(
    QueueItem item, int done, int total);

typedef TranslateJobFn = Future<TranslateJobOutcome> Function(
  TranslateJobRequest req, {
  TranslateStepCallback? onStep,
  TranslateProgressCallback? onProgress,
  void Function(List<TranslateBlock> blocks, Set<int> scanPages)? onCollected,
  bool Function()? shouldCancel,
});

/// 页码范围解析：'' -> null（全部）；'1-5,8' -> {0,1,2,3,4,7}。
/// 空页号/反序/非数字抛 [FormatException]。
Set<int>? parsePageSpec(String spec) {
  final s = spec.trim();
  if (s.isEmpty) return null;
  final out = <int>{};
  for (final part in s.split(RegExp(r'[,，\s]+'))) {
    if (part.isEmpty) continue;
    final dash = part.indexOf('-');
    if (dash < 0) {
      final n = int.tryParse(part);
      if (n == null || n < 1) throw FormatException('页码不对：' + part);
      out.add(n - 1);
    } else {
      final a = int.tryParse(part.substring(0, dash).trim());
      final b = int.tryParse(part.substring(dash + 1).trim());
      if (a == null || b == null || a < 1 || b < a) {
        throw FormatException('页码范围不对：' + part);
      }
      for (var p = a; p <= b; p++) {
        out.add(p - 1);
      }
    }
  }
  return out.isEmpty ? null : out;
}

/// 默认译文输出路径：同目录 <原名>.<目标语言>.pdf；已存在就加 -2、-3。
String defaultTranslateOutputPath(String pdfPath, String targetLang) {
  final dir = parentDirectory(pdfPath.trim());
  final stem = pdfStem(baseName(pdfPath.trim()));
  final suffix = targetLang.trim().isEmpty ? 'translated' : targetLang.trim();
  var candidate = joinPath(dir, stem + '.' + suffix + '.pdf');
  var n = 2;
  while (File(candidate).existsSync()) {
    candidate = joinPath(dir, stem + '.' + suffix + '-' + n.toString() + '.pdf');
    n += 1;
  }
  return candidate;
}

/// 默认中文字体：Windows 常见路径，按顺序找第一个存在的。
Uint8List? loadDefaultFontBytes() {
  const candidates = <String>[
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\msyh.ttc',
    r'C:\Windows\Fonts\simsun.ttc',
  ];
  for (final p in candidates) {
    final f = File(p);
    if (f.existsSync()) return f.readAsBytesSync();
  }
  return null;
}

/// 真实任务：跑 translatePdf，并把它的阶段回调翻成五步状态。
Future<TranslateJobOutcome> runTranslateJob(
  TranslateJobRequest req, {
  TranslateStepCallback? onStep,
  TranslateProgressCallback? onProgress,
  void Function(List<TranslateBlock> blocks, Set<int> scanPages)? onCollected,
  bool Function()? shouldCancel,
}) async {
  final cancelled = shouldCancel ?? () => false;
  var current = TranslateStep.prepare;
  void step(TranslateStep s, StepStatus st, [String? note]) {
    if (st == StepStatus.running) current = s;
    onStep?.call(s, st, note);
  }

  try {
    step(TranslateStep.prepare, StepStatus.running);
    if (!File(req.pdfPath).existsSync()) {
      throw StateError('文件不存在: ' + req.pdfPath);
    }
    final onlyPages = parsePageSpec(req.pageSpec);
    final total = pdfPageCount(req.pdfPath);
    step(
      TranslateStep.prepare,
      StepStatus.done,
      '共 ' + total.toString() + ' 页' +
          (onlyPages == null ? '' : '，选中 ' + onlyPages.length.toString() + ' 页'),
    );

    if (cancelled()) {
      return _cancelled(req);
    }

    step(TranslateStep.ocr, StepStatus.running);
    var ocrPages = 0;
    var textPages = 0;
    final provider = OpenAiCompatProvider(
      endpoint: req.endpoint,
      apiKey: req.apiKey,
      model: req.model,
    );

    var sawExport = false;
    final res = await translatePdf(
      srcPath: req.pdfPath,
      outPath: req.outPath,
      provider: provider,
      fontBytes: req.fontBytes,
      sourceLang: req.sourceLang,
      targetLang: req.targetLang,
      dpi: req.dpi,
      onlyPages: onlyPages,
      modelsDir: req.modelsDir,
      shouldCancel: cancelled,
      onCollected: onCollected,
      // 编排层（术语/领域/风格/审校）用同一份接口配置。
      chat: provider.complete,
      onPage: (page, limit, usedOcr) {
        if (usedOcr) {
          ocrPages += 1;
        } else {
          textPages += 1;
        }
        step(
          TranslateStep.ocr,
          StepStatus.running,
          '第 ' + (page + 1).toString() + ' 页' + (usedOcr ? '（OCR）' : '（文字层）'),
        );
      },
      onStage: (stage) {
        if (stage == 'translate') {
          step(
            TranslateStep.ocr,
            StepStatus.done,
            'OCR ' + ocrPages.toString() + ' 页 / 文字层 ' + textPages.toString() + ' 页',
          );
          step(TranslateStep.translate, StepStatus.running);
        } else if (stage == 'review') {
          step(TranslateStep.translate, StepStatus.running, '审校 / 定点修订');
        } else if (stage == 'qa') {
          step(TranslateStep.translate, StepStatus.running, 'QA 检查');
        } else if (stage == 'export') {
          sawExport = true;
          step(TranslateStep.translate, StepStatus.done);
          step(TranslateStep.rebuild, StepStatus.running);
        } else if (stage == 'done' && sawExport) {
          // 编排层也会喊一次 done（在 export 之前）：只在导出之后当真。
          step(TranslateStep.rebuild, StepStatus.done);
          step(TranslateStep.done, StepStatus.done);
        }
      },
      onProgress: onProgress,
    );

    if (cancelled() || res.export == null) {
      return _cancelled(req);
    }
    return TranslateJobOutcome(
      outPath: req.outPath,
      ok: true,
      pages: res.pages,
      blocks: res.blocks.length,
      translated: res.translated,
      failed: res.failed,
      qaNote: res.qa == null
          ? null
          : (res.qa!.ok
              ? 'QA 通过'
              : 'QA ' +
                  res.qa!.findings.length.toString() +
                  ' 条' +
                  (res.qa!.checkCounts.isEmpty
                      ? ''
                      : '（' +
                          res.qa!.checkCounts.entries
                              .map((e) => e.key + ' ' + e.value.toString())
                              .join(' / ') +
                          '）')),
      doneBlocks: res.blocks,
      dpi: req.dpi,
    );
  } catch (e) {
    onStep?.call(current, StepStatus.failed, e.toString());
    return TranslateJobOutcome(outPath: req.outPath, error: e.toString());
  }
}

TranslateJobOutcome _cancelled(TranslateJobRequest req) {
  return TranslateJobOutcome(outPath: req.outPath, cancelled: true);
}
