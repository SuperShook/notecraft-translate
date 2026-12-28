// OCR PDF（阅读器按钮用）：扫描页 OCR → 隐形文字层另存新 PDF。
//
// 只复用 flutter_ocr 既有基础件：
//   · ocrSpansByPage         全书/指定页 OCR → spans JSON 页列表（不跑目录解析；
//                            toc_add.dart 的 preview/apply 书签目录识别不在这里用）
//   · injectTextLayer        逐页把 spans 写进隐形文字层（FPDF_NO_INCREMENTAL 另存）
//   · appendOcrpdfMarker     写 /Producer 含 "OCRPDF" + Catalog /OCRPDF 标记
//
// 硬约束：**绝不修改源书/扫描件**——输入与输出路径必须不同；输出默认落到
// exe 同级 ocr_pdf/<书名>[_pN]_ocr.pdf，已存在则自动加序号。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_ocr/pdf/inject.dart' show injectTextLayer, InjectStats;
import 'package:flutter_ocr/pdf/ocrpdf_marker.dart' show appendOcrpdfMarker;
import 'package:flutter_ocr/toc/toc_add.dart' show ocrSpansByPage, OcrCancelled;

/// 与 OnnxOcr 文件模式逐字一致（v6 small 档）。
const List<String> kOcrPdfModelFiles = <String>[
  'PP-OCRv6_det_small.onnx',
  'ppocrv6_small_rec.onnx',
  'ppocrv6_small_dict.txt',
  'ch_ppocr_mobile_v2.0_cls_infer.onnx',
];

String exeBaseDir() {
  final String exe = Platform.resolvedExecutable;
  final int sep = exe.lastIndexOf(Platform.pathSeparator);
  return sep > 0 ? exe.substring(0, sep) : Directory.current.path;
}

Directory ocrModelsDir() =>
    Directory(exeBaseDir() + Platform.pathSeparator + 'ocr_models');

/// 把随包模型（flutter_ocr/assets/models）落到 exe 同级 ocr_models/ 并返回目录。
/// 不走 createSessionFromAsset：它在固定 TEMP 路径解压，残留/被锁会拒绝访问
/// （与 _initLayoutEngine 同一教训）。
Future<String?> ensureOcrModelsDir() async {
  try {
    final Directory dir = ocrModelsDir();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    for (final String name in kOcrPdfModelFiles) {
      final File f = File(dir.path + Platform.pathSeparator + name);
      if (f.existsSync() && f.lengthSync() > 256) continue;
      Uint8List? bytes;
      for (final String key in <String>[
        'packages/flutter_ocr/assets/models/' + name,
        'assets/models/' + name,
      ]) {
        try {
          final ByteData bd = await rootBundle.load(key);
          bytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
          break;
        } catch (_) {}
      }
      if (bytes == null || bytes.isEmpty) return null;
      f.writeAsBytesSync(bytes, flush: true);
    }
    return dir.path;
  } catch (_) {
    return null;
  }
}

String sanitizeOcrStem(String displayName) {
  String stem = displayName.trim();
  final int slash = stem.lastIndexOf('/');
  final int back = stem.lastIndexOf('\\');
  final int cut = slash > back ? slash : back;
  if (cut >= 0) stem = stem.substring(cut + 1);
  if (stem.toLowerCase().endsWith('.pdf')) {
    stem = stem.substring(0, stem.length - 4);
  }
  stem = stem.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (stem.isEmpty) stem = 'book';
  if (stem.length > 48) stem = stem.substring(0, 48);
  return stem;
}

String ocrOutputBaseName(String displayName, {int? onlyPage}) =>
    sanitizeOcrStem(displayName) +
    (onlyPage != null ? '_p' + (onlyPage + 1).toString() : '') +
    '_ocr';

Directory ocrOutputDir() =>
    Directory(exeBaseDir() + Platform.pathSeparator + 'ocr_pdf');

/// 选一个不会覆盖源书、也不覆盖已有 OCR 副本的输出路径。
String pickOcrOutputPath({
  required String sourcePath,
  required String displayName,
  int? onlyPage,
}) {
  final Directory dir = ocrOutputDir();
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final String base = ocrOutputBaseName(displayName, onlyPage: onlyPage);
  final String srcLower = sourcePath.toLowerCase().replaceAll('/', '\\');
  var i = 1;
  while (true) {
    final String name = i == 1
        ? base + '.pdf'
        : base + '_' + i.toString() + '.pdf';
    final String p = dir.path + Platform.pathSeparator + name;
    if (p.toLowerCase().replaceAll('/', '\\') == srcLower) {
      i++;
      continue;
    }
    if (!File(p).existsSync()) return p;
    i++;
    if (i > 999) {
      return dir.path +
          Platform.pathSeparator +
          base +
          '_' +
          DateTime.now().millisecondsSinceEpoch.toString() +
          '.pdf';
    }
  }
}

class OcrPdfRun {
  const OcrPdfRun({
    required this.outputPath,
    required this.pagesStamped,
    required this.pagesSkipped,
    required this.pagesEmptyStamp,
    required this.uniqueChars,
    required this.bytesIn,
    required this.bytesOut,
    required this.elapsedMs,
    required this.warnings,
  });

  final String outputPath;
  final int pagesStamped;
  final int pagesSkipped;
  final int pagesEmptyStamp;
  final int uniqueChars;
  final int bytesIn;
  final int bytesOut;
  final int elapsedMs;
  final List<String> warnings;

  @override
  String toString() =>
      'pagesStamped=' +
      pagesStamped.toString() +
      ' pagesSkipped=' +
      pagesSkipped.toString() +
      ' pagesEmpty=' +
      pagesEmptyStamp.toString() +
      ' uniqueChars=' +
      uniqueChars.toString() +
      ' bytes=' +
      bytesIn.toString() +
      '->' +
      bytesOut.toString() +
      ' ms=' +
      elapsedMs.toString();
}

/// 全书或指定页：OCR → 隐形文字层 → OCRPDF 标记，另存 [outPath]。
///
/// [onlyPages] null = 整本；非空 = 只 OCR 这些 0-based 页（文字层只盖这些页）。
/// 取消时在页边界抛 [OcrCancelled]；不会写半截 PDF。
Future<OcrPdfRun> runOcrPdfToTextLayer({
  required String srcPath,
  required String outPath,
  required String modelsDir,
  required int pageCount,
  Set<int>? onlyPages,
  double dpi = 200,
  bool useGpu = false,
  void Function(String message)? onProgress,
  void Function(int done, int total)? onPageDone,
  bool Function()? shouldCancel,
}) async {
  final String normSrc = File(srcPath).absolute.path.toLowerCase();
  final String normOut = File(outPath).absolute.path.toLowerCase();
  if (normSrc == normOut) {
    throw ArgumentError('OCR 输出路径不能与源文件相同（禁止覆盖源书）');
  }
  final Stopwatch sw = Stopwatch()..start();
  final Set<int>? pages = onlyPages == null
      ? null
      : <int>{
          for (final int p in onlyPages)
            if (p >= 0 && p < pageCount) p,
        };
  if (pages != null && pages.isEmpty) {
    throw ArgumentError('OCR 页集合为空');
  }
  final int total = pages?.length ?? pageCount;
  var done = 0;
  final List<String> warnings = <String>[];
  final List<Object?> rawPages = await ocrSpansByPage(
    srcPath,
    pageCount: pageCount,
    dpi: dpi,
    modelsDir: modelsDir,
    warnings: warnings,
    onlyPages: pages,
    useGpu: useGpu,
    onProgress: onProgress,
    shouldCancel: shouldCancel,
    onPageDone: (int pageIndex, Map<String, dynamic> page) {
      done++;
      onPageDone?.call(done, total);
    },
  );
  final List<Map<String, dynamic>> pagesWithSpans = <Map<String, dynamic>>[
    for (final Object? p in rawPages)
      if (p is Map) Map<String, dynamic>.from(p as Map),
  ];
  if (pagesWithSpans.isEmpty) {
    throw StateError('OCR 没有产出任何页的文字');
  }
  final InjectStats stats = injectTextLayer(
    inputPath: srcPath,
    spansJson: jsonEncode(pagesWithSpans),
    outputPath: outPath,
    replaceExistingText: true,
  );
  // 标记追加在文字层写完之后的整份字节上（incremental，仅加元数据）。
  final File outFile = File(outPath);
  if (!outFile.existsSync()) {
    throw StateError('文字层输出不存在：' + outPath);
  }
  final Uint8List marked = appendOcrpdfMarker(outFile.readAsBytesSync());
  final File tmp = File(outPath + '.marker.tmp');
  tmp.writeAsBytesSync(marked, flush: true);
  if (outFile.existsSync()) outFile.deleteSync();
  tmp.renameSync(outPath);
  sw.stop();
  return OcrPdfRun(
    outputPath: outPath,
    pagesStamped: stats.pagesStamped,
    pagesSkipped: stats.pagesSkipped,
    pagesEmptyStamp: stats.pagesEmptyStamp,
    uniqueChars: stats.uniqueChars,
    bytesIn: stats.bytesIn,
    bytesOut: marked.length,
    elapsedMs: sw.elapsedMilliseconds,
    warnings: <String>[...stats.warnings, ...warnings],
  );
}
