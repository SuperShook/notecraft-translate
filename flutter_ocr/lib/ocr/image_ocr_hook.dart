// 图片 → 纯文字的独立钩子（无 GUI、无 PDF 依赖）。
//
// 给笔记软件等外部调用方用。最小调用：
//
//     final text = await recognizeImageToText('/path/to/shot.png');
//
// 设计约束：
//   * **只返回纯文字**（行间 \n）。坐标/置信度不对外。
//   * 不依赖 PDF、不依赖 pdfium，只用 ONNX + package:image。
//   * 支持 package:image 能解码的任意格式（png/jpg/webp/bmp/gif 首帧）。
//
// 为什么内建自适应缩放（实测 PP-OCRv6_small，笔记图片场景）：
//   - 1400px 大图：det 把一行切成两段且顺序颠倒，字符正确率掉到 56%
//   - 缩到 ~800px 及以下：同样内容 100%（489px 小图也 100%）
//   所以长边超过 kAutoDownscaleMaxSide 时先等比缩小，纯收益。
library;

import 'dart:io';

import 'package:image/image.dart' as img;

import 'onnx_ocr.dart';  // ocrStageMs 同库导出

import 'png_rgb.dart';
import 'rgb_image.dart';

/// 长边超过这个值就等比缩小（实测 1400px 会触发 det 分框错误）。
const int kAutoDownscaleMaxSide = 1000;

/// 图片 OCR 结果。
class ImageOcrResult {
  const ImageOcrResult({
    required this.text,
    required this.lines,
    required this.width,
    required this.height,
    required this.scaled,
    this.elapsedMs = 0,
  });

  /// 纯文字：按阅读顺序，行间 \n。空图返回空串。
  final String text;

  /// 逐行文本，便于调用方结构化处理。
  final List<String> lines;

  /// 原图尺寸（像素）。
  final int width;
  final int height;

  /// 是否做过缩放。
  final bool scaled;

  /// 识别耗时（毫秒），仅诊断用。
  final int elapsedMs;
}

/// 把一张图片识别成纯文字。
///
/// [imagePath] 任意 package:image 可解码的图片路径。
/// [modelsDir] 模型目录；null 时走 Flutter assets。
/// [recModel] 随包 rec 档位，默认 v6_small。
/// [textScore] 置信度门槛，默认 0.5（与产品一致）。
/// [maxSide] 长边上限，默认 [kAutoDownscaleMaxSide]；传 0 关闭缩放。
/// [ortIntraThreads] ORT 线程数；null 走 ORT 默认。
///
/// 文件不存在/解码失败/模型加载失败会抛异常，调用方自行处理。
Future<ImageOcrResult> recognizeImageToText(
  String imagePath, {
  String? modelsDir,
  RecModel recModel = RecModel.v6Small,
  double textScore = 0.5,
  int maxSide = kAutoDownscaleMaxSide,
  int? ortIntraThreads,
}) async {
  final sw = Stopwatch()..start();
  final file = File(imagePath);
  if (!file.existsSync()) {
    throw ArgumentError.value(imagePath, 'imagePath', '图片不存在');
  }
  final swDecode = Stopwatch()..start();
  final decoded = img.decodeImage(await file.readAsBytes());
  swDecode.stop();
  ocrStageMs['img-read-decode'] = (ocrStageMs['img-read-decode'] ?? 0) + swDecode.elapsedMilliseconds;
  if (decoded == null) {
    throw FormatException('无法解码图片：' + imagePath);
  }

  final originalW = decoded.width;
  final originalH = decoded.height;
  final swScale = Stopwatch()..start();
  final work = _downscale(decoded, maxSide);
  swScale.stop();
  ocrStageMs['img-downscale'] = (ocrStageMs['img-downscale'] ?? 0) + swScale.elapsedMilliseconds;

  final swRgb = Stopwatch()..start();
  final rgb = RgbImage(work.width, work.height, toRgb888(work));
  swRgb.stop();
  ocrStageMs['img-to-rgb888'] = (ocrStageMs['img-to-rgb888'] ?? 0) + swRgb.elapsedMilliseconds;
  final ocr = OnnxOcr(
    modelsDir: modelsDir,
    loadFromAsset: modelsDir == null,
    textScore: textScore,
    ortIntraThreads: ortIntraThreads,
    recModel: recModel,
  );
  try {
    final swInit = Stopwatch()..start();
    await ocr.init();
    swInit.stop();
    ocrStageMs['ocr-init'] = (ocrStageMs['ocr-init'] ?? 0) + swInit.elapsedMilliseconds;
    final swRec = Stopwatch()..start();
    final boxes = await ocr.recognize(rgb);
    swRec.stop();
    ocrStageMs['TOTAL-recognize'] = (ocrStageMs['TOTAL-recognize'] ?? 0) + swRec.elapsedMilliseconds;
    final lines = <String>[];
    for (final b in boxes) {
      final t = b.text.trim();
      if (t.isNotEmpty) lines.add(t);
    }
    return ImageOcrResult(
      text: lines.join('\n'),
      lines: lines,
      width: originalW,
      height: originalH,
      scaled: work.width != originalW || work.height != originalH,
      elapsedMs: sw.elapsedMilliseconds,
    );
  } finally {
    await ocr.dispose();
  }
}

/// 批量版本：一次初始化，多张图复用同一会话（省掉重复加载模型）。
///
/// 返回顺序与 [imagePaths] 一致；单张失败该位置为 null，不中断其余。
Future<List<ImageOcrResult?>> recognizeImagesToText(
  List<String> imagePaths, {
  String? modelsDir,
  RecModel recModel = RecModel.v6Small,
  double textScore = 0.5,
  int maxSide = kAutoDownscaleMaxSide,
  int? ortIntraThreads,
}) async {
  if (imagePaths.isEmpty) return const <ImageOcrResult?>[];

  final ocr = OnnxOcr(
    modelsDir: modelsDir,
    loadFromAsset: modelsDir == null,
    textScore: textScore,
    ortIntraThreads: ortIntraThreads,
    recModel: recModel,
  );
  final out = List<ImageOcrResult?>.filled(imagePaths.length, null);
  try {
    await ocr.init();
    for (var i = 0; i < imagePaths.length; i++) {
      final sw = Stopwatch()..start();
      try {
        final f = File(imagePaths[i]);
        if (!f.existsSync()) continue;
        final decoded = img.decodeImage(await f.readAsBytes());
        if (decoded == null) continue;
        final ow = decoded.width, oh = decoded.height;
        final work = _downscale(decoded, maxSide);
        final rgb = RgbImage(work.width, work.height, toRgb888(work));
        final boxes = await ocr.recognize(rgb);
        final lines = <String>[];
        for (final b in boxes) {
          final t = b.text.trim();
          if (t.isNotEmpty) lines.add(t);
        }
        out[i] = ImageOcrResult(
          text: lines.join('\n'),
          lines: lines,
          width: ow,
          height: oh,
          scaled: work.width != ow || work.height != oh,
          elapsedMs: sw.elapsedMilliseconds,
        );
      } on Object {
        continue;
      }
    }
  } finally {
    await ocr.dispose();
  }
  return out;
}

/// 长边超过 [maxSide] 时等比缩小（maxSide<=0 表示不缩）。
img.Image _downscale(img.Image src, int maxSide) {
  if (maxSide <= 0) return src;
  final longSide = src.width > src.height ? src.width : src.height;
  if (longSide <= maxSide) return src;
  final r = maxSide / longSide;
  return img.copyResize(
    src,
    width: (src.width * r).round().clamp(1, 1 << 20),
    height: (src.height * r).round().clamp(1, 1 << 20),
    interpolation: img.Interpolation.average,
  );
}
