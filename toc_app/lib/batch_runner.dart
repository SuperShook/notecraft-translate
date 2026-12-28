// 批量跑的产品执行体：真的调流水线跑一本，并把结果翻译成 [BatchItemResult]。
//
// 与 batch_queue.dart 分开的原因：队列语义要能在 flutter test 里跑（假 runner），
// 而这里必须真 OCR / 真 pdfium，只能在真进程里跑。
//
// 批量只做「仅 OCR」这一档：写目录书签需要逐本指定目录页与页码差值，
// 批量的界面问不了这个问题，所以这里绝不猜（自动找目录页 / 自动标定已经删除）。
import 'dart:io';

import 'package:flutter_ocr/toc/toc_full_pipeline.dart';

import 'batch_queue.dart';
import 'noninteractive.dart';
import 'output_path.dart';

/// 批量里唯一支持、并且界面上写着的那一句话。
const String kBatchOnlyOcrNote = '批量只做「仅 OCR」：无法逐本指定目录页，所以批量不写目录书签。';

/// 非「仅 OCR」档位在批量里被拒的理由（如实返回失败，不假装成功）。
const String kBatchBookmarksDisabledNote =
    '批量不做目录书签：无法逐本指定目录页（请用单本界面「选目录页并加书签」）';

/// 跑一本。输出路径**一定**是唯一名（批量内部绝不覆盖任何已有文件）。
///
/// 失败不抛：所有异常都在这里归成状态，坏一本不该中断整批。
Future<BatchItemResult> runOneInBatch(
  String inputPath,
  BatchMode mode, {
  String? modelsDir,
  String? fontPath,
  int? ortThreads,
}) async {
  final Stopwatch clock = Stopwatch()..start();
  final String path = inputPath.trim();
  if (path.isEmpty || !File(path).existsSync()) {
    return BatchItemResult(
      inputPath: path,
      status: BatchStatus.failed,
      note: '文件不存在',
      elapsedMs: clock.elapsedMilliseconds,
    );
  }
  if (mode != BatchMode.ocrOnly) {
    // 目录书签需要用户逐本点名目录页 + 页码差值；批量没有这个入口，
    // 也不做任何自动猜测，所以直接如实拒绝。
    return BatchItemResult(
      inputPath: path,
      status: BatchStatus.failed,
      elapsedMs: clock.elapsedMilliseconds,
      note: kBatchBookmarksDisabledNote,
    );
  }
  String output = '';
  try {
    output = uniqueOutputPath(defaultOutputPath(path));
    final FullPipelineResult full = await runFullPipeline(
      inputPath: path,
      outputPath: output,
      options: FullPipelineOptions(
        modelsDir: modelsDir,
        fontPath: fontPath,
        ortIntraThreads: ortThreads,
        skipBookmarkStage: true,
      ),
    );
    return BatchItemResult(
      inputPath: path,
      status: BatchStatus.success,
      outputPath: full.outputPath,
      bookmarkCount: 0,
      textLayer: full.pagesStamped > 0
          ? BatchTextLayer.written
          : (full.pagesWithTextLayer > 0
                ? BatchTextLayer.existing
                : BatchTextLayer.none),
      elapsedMs: clock.elapsedMilliseconds,
      note: '',
    );
  } on FullPipelineException catch (e) {
    final String note = _join(e.stage, e.friendlyMessage, e.cause);
    return BatchItemResult(
      inputPath: path,
      status: classifyBatchFailure(note),
      outputPath: output,
      elapsedMs: clock.elapsedMilliseconds,
      note: _short(note),
    );
  } on FullPipelineCancelled catch (e) {
    return BatchItemResult(
      inputPath: path,
      status: BatchStatus.cancelled,
      elapsedMs: clock.elapsedMilliseconds,
      note: '流水线内部取消（已完成 ${e.pagesDone} 页）',
    );
  } on Object catch (e) {
    final String note = e is FileSystemException
        ? translateIoError(e, path: path)
        : '$e';
    return BatchItemResult(
      inputPath: path,
      status: classifyBatchFailure(note),
      outputPath: output,
      elapsedMs: clock.elapsedMilliseconds,
      note: _short(note),
    );
  }
}

String _join(String stage, String friendly, Object? cause) {
  final String base = friendly.isEmpty ? '$cause' : friendly;
  final String extra = cause == null ? '' : '（$cause）';
  return [if (stage.isNotEmpty) '$stage：', base, extra].join();
}

String _short(String text) {
  final String oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return oneLine.length <= 160 ? oneLine : '${oneLine.substring(0, 160)}…';
}
