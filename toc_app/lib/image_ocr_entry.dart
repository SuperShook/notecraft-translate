// 图片 OCR 无 GUI 入口：给自动化/外部调用取证用。
//
// 环境变量：
//   TOC_APP_IMAGE_OCR=<图片路径>   必填，要识别的图片
//   TOC_APP_MODELS=<模型目录>      可选，缺省走 assets
//   TOC_APP_OUT_TEXT=<输出txt>     可选，缺省打印到 stdout
//
// 跑法：
//   TOC_APP_AUTO=imageocr TOC_APP_IMAGE_OCR=/path/a.png ./toc_app.exe
//
// 输出：纯文字（行间 \n）。失败时退出码 1 并打错误到 stderr。
import 'dart:io';

import 'package:flutter_ocr/ocr/image_ocr_hook.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart' show ocrStageMs;

/// 若设置了 TOC_APP_IMAGE_OCR，则执行图片 OCR 并退出。返回 true 表示已处理。
Future<bool> maybeRunImageOcr() async {
  final auto = (Platform.environment['TOC_APP_AUTO'] ?? '').trim();
  final imagePath = (Platform.environment['TOC_APP_IMAGE_OCR'] ?? '').trim();
  if (auto != 'imageocr' && imagePath.isEmpty) return false;
  if (imagePath.isEmpty) {
    stderr.writeln('TOC_APP_AUTO=imageocr 但没给 TOC_APP_IMAGE_OCR');
    exit(1);
  }

  final modelsDir = (Platform.environment['TOC_APP_MODELS'] ?? '').trim();
  final outPath = (Platform.environment['TOC_APP_OUT_TEXT'] ?? '').trim();
  final maxSideRaw = (Platform.environment['TOC_APP_MAX_SIDE'] ?? '').trim();
  final maxSide =
      maxSideRaw.isEmpty ? kAutoDownscaleMaxSide : (int.tryParse(maxSideRaw) ?? kAutoDownscaleMaxSide);

  try {
    final r = await recognizeImageToText(
      imagePath,
      modelsDir: modelsDir.isEmpty ? null : modelsDir,
      maxSide: maxSide,
    );
    // 分阶段耗时（det / cls / rec …）：量 GPU 到底省了哪一段时用。
    // 与 TOC 那条路径同一约定：TOC_OCR_STAGES=1 才出声。
    if (Platform.environment['TOC_OCR_STAGES'] == '1' && ocrStageMs.isNotEmpty) {
      final parts = <String>[for (final k in ocrStageMs.keys) '$k=${ocrStageMs[k]}'];
      stderr.writeln('[stages] ${parts.join(' ')}');
    }
    if (outPath.isNotEmpty) {
      File(outPath).writeAsStringSync(r.text);
    }
    // 诊断信息走 stderr，stdout 只放纯文字，方便调用方直接消费。
    stderr.writeln('[imageocr] ${r.width}x${r.height} '
        'scaled=${r.scaled} lines=${r.lines.length} elapsed=${r.elapsedMs}ms');
    stdout.writeln(r.text);
    exit(0);
  } on Object catch (e, st) {
    stderr.writeln('[imageocr] 失败: $e');
    stderr.writeln(st.toString());
    exit(1);
  }
}
