// 文字层注入入口：读 PDF + spans，写隐形文字，另存。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import 'font_coverage.dart';
import 'positioned_fonts.dart';
import 'layout.dart';
import 'pdfium_ffi.dart';
import 'text_layer.dart';
import 'ttf_builder.dart' hide isCjkCodePoint;
import 'ttf_builder.dart' as ttf show isCjkCodePoint;

/// FPDF_NO_INCREMENTAL（fpdf_save.h：FPDF_INCREMENTAL=1, FPDF_NO_INCREMENTAL=2）。
///
/// 必须用整份重写：增量保存会在追加区再嵌一份 953KB 的页面图像，
/// 实测 scan.pdf 从 953966 字节涨到 1916845 字节；整份重写只涨几 KB。
const int _kSaveFlags = 2;

/// 一次注入的统计。
class InjectStats {
  const InjectStats({
    required this.pagesTotal,
    required this.pagesStamped,
    required this.pagesSkipped,
    required this.bytesIn,
    required this.bytesOut,
    required this.warnings,
    required this.fontBytes,
    required this.uniqueChars,
    this.pagesEmptyStamp = 0,
  });

  final int pagesTotal;

  /// 尝试写入的页数。注意它含「尝试了但一个字都没写进去」的页。
  final int pagesStamped;

  /// 其中真正一个字符也没落进文字层的页数（零宽 bbox、全部字符排不下）。
  /// 调用方报告成功时应当用 pagesStamped - pagesEmptyStamp。
  final int pagesEmptyStamp;

  final int pagesSkipped;
  final int bytesIn;
  final int bytesOut;
  final List<String> warnings;

  /// 合成字体（真正嵌进 PDF 的那份）的字节数。
  final int fontBytes;

  /// spans 里的唯一字符数。
  final int uniqueChars;

  @override
  String toString() =>
      'pagesTotal=' +
      pagesTotal.toString() +
      ' pagesStamped=' +
      pagesStamped.toString() +
      ' pagesSkipped=' +
      pagesSkipped.toString() +
      ' bytesIn=' +
      bytesIn.toString() +
      ' bytesOut=' +
      bytesOut.toString() +
      ' fontBytes=' +
      fontBytes.toString() +
      ' uniqueChars=' +
      uniqueChars.toString();
}

/// 把 [spansJson] 描述的隐形文字写进 [inputPath]，另存为 [outputPath]。
///
/// [spansJson] 既可以是 spans.json 的路径，也可以是 JSON 文本本身。
///
/// [fontPath] 可选：母字体（例如 C:\Windows\Fonts\simhei.ttf）。传了就用它的度量与
/// cmap 做排版和合成，并关闭自动字距/轮廓校准；不传则用 font_coverage.dart 里由
/// simhei.ttf 一次性导出的静态表——运行时不再读任何字体文件，因此 Android / iOS /
/// macOS / Linux 上没有 simhei.ttf 也能注入。自动路径支持按出现位置的 CID
/// advance 与独立墨迹轮廓；母字体度量的等价性仍由 font_coverage_test 核对。
///
/// 无论传不传，母字体都不会被嵌进 PDF：嵌进去的是合成的占位方块字形。
InjectStats injectTextLayer({
  required String inputPath,
  required String spansJson,
  required String outputPath,
  String? fontPath,
  void Function(int done, int total)? onProgress,
  bool replaceExistingText = true,
}) {
  final warnings = <String>[];
  final input = File(inputPath);
  if (!input.existsSync()) {
    throw ArgumentError.value(inputPath, 'inputPath', '文件不存在');
  }
  final bytesIn = input.lengthSync();

  // 显式传了路径却不存在，仍然报错：那多半是调用方配置写错了。不传路径则不检查
  // 任何字体文件——静态表已经够用（这正是 Android 上跑得通的前提）。
  if (fontPath != null && !File(fontPath).existsSync()) {
    throw ArgumentError.value(fontPath, 'fontPath', '母字体不存在');
  }

  final pages = _parsePages(spansJson);

  // 1. 打开文档，先只做判定：哪些页需要盖章。
  final engine = PdfiumFfi.instance;
  engine.initLibrary();

  final pathNative = inputPath.toNativeUtf8();
  final doc = engine.api.FPDF_LoadDocument(pathNative.cast(), nullptr);
  calloc.free(pathNative);
  if (doc == nullptr) {
    throw StateError('FPDF_LoadDocument 失败: ' + engine.lastErrorMessage);
  }

  PositionedFontPool? fontPool;
  try {
    final pagesTotal = engine.api.FPDF_GetPageCount(doc);

    // 判定必须先于造字体：FPDFText_LoadFont 会把字体对象挂进文档，
    // FPDF_SaveAsCopy 随即把它落盘——哪怕一页都没写。A4 幂等失效
    // （重跑 +3267 B、输出里 2 份 FontFile2）就是这个顺序造成的。
    final toStamp = <Map<String, dynamic>>[];
    var pagesSkipped = 0;
    for (final page in pages) {
      final pageIndex = (page['page_index'] as num?)?.toInt() ?? 0;
      if (_spansOf(page).isEmpty) {
        pagesSkipped++;
        continue;
      }
      final existing = countExistingChars(engine, doc, pageIndex);
      if (existing < 0) {
        pagesSkipped++;
        warnings.add(
          'page ' + pageIndex.toString() + ': FPDF_LoadPage 返回 NULL',
        );
        continue;
      }
      // 默认重写：交给 stampPageSpans 逐页「先删这一页的旧文字、再写新的」。
      // 只有调用方明确要求保留已有文字层时才在这里按阈值跳过。
      if (!replaceExistingText && existing > kExistingTextThreshold) {
        pagesSkipped++;
        warnings.add(
          'page ' +
              pageIndex.toString() +
              ' skipped: already has ' +
              existing.toString() +
              ' chars of text (min_text_chars=' +
              kExistingTextThreshold.toString() +
              ')',
        );
        continue;
      }
      toStamp.add(page);
    }

    if (toStamp.isEmpty) {
      // Python 参考实现 "if not to_stamp" 分支的等价语义：没有一页要写就提前
      // 收工——不建字体、不加载字体、不 SaveAsCopy，输出逐字节等于输入。
      return InjectStats(
        pagesTotal: pagesTotal,
        pagesStamped: 0,
        pagesSkipped: pagesSkipped,
        bytesIn: bytesIn,
        bytesOut: _passThrough(inputPath, outputPath),
        warnings: warnings,
        fontBytes: 0,
        uniqueChars: 0,
      );
    }

    // 2. 度量 + 合成字体（只收待盖章页的字符，同 Python 的 to_stamp 集合）。
    //
    // 度量只用来回答两个问题：哪些码位要收（cmap）、排版宽度是多少（advance）。
    // 静态表就是这两个答案的静态化结果，所以不传 fontPath 时两者可互换。
    final metrics = fontPath == null
        ? staticFontMetrics
        : readMetrics(File(fontPath).readAsBytesSync());

    final codepoints = <int>[];
    final seen = <int>{};
    for (final page in toStamp) {
      for (final span in _spansOf(page)) {
        final raw = span['text'];
        final text = cleanSpanText(raw is String ? raw : '');
        for (final cp in text.runes) {
          if (seen.add(cp)) codepoints.add(cp);
        }
      }
    }
    final synthesized = codepoints
        .where((cp) => !metrics.hasCodePoint(cp))
        .toList();
    if (synthesized.isNotEmpty) {
      final widths = {
        for (final cp in synthesized)
          cp: ttf.isCjkCodePoint(cp)
              ? kSynthesizedCjkWidth1000
              : kSynthesizedOtherWidth1000,
      };
      warnings.add(
        '合成补字 ' +
            synthesized.length.toString() +
            ' 个：' +
            _charsOf(synthesized) +
            '；width1000=' +
            _synthesizedWidths(synthesized, widths),
      );
    }
    fontPool = PositionedFontPool(engine, doc);
    fontPool.prepare(
      [for (final page in toStamp) ..._spansOf(page)],
      metrics,
      automatic: fontPath == null,
      warnings: warnings,
    );
    final fontBytes = fontPool.fontBytes;

    var stamped = 0;
    var stampedEmpty = 0;
    for (final page in toStamp) {
      final result = stampPageSpans(
        pdfium: engine,
        document: doc,
        font: nullptr,
        pageSpans: page,
        metrics: metrics,
        positionedFonts: fontPool.spans,
        replaceExistingText: replaceExistingText,
      );
      warnings.addAll(result.warnings);
      // written==0 表示这一页一个字也没落进文字层（例如零宽/退化 bbox 让
      // layoutSpan 全部返回空）。这种页报「已写入」会让用户以为选中能用。
      if (result.written == 0) {
        stampedEmpty++;
        warnings.add(
          'page ' +
              result.pageIndex.toString() +
              ': 没有任何字符写入文字层（' +
              result.skippedChars.toString() +
              ' 个字符无法排版）',
        );
      }
      stamped++;
      // 页级进度：465 页的书整段注入是分钟级，调用方（流水线）必须能报进度。
      onProgress?.call(stamped, toStamp.length);
    }

    final out = _saveDocument(engine, doc);
    _writeAtomically(outputPath, out);

    return InjectStats(
      pagesTotal: pagesTotal,
      pagesStamped: toStamp.length,
      pagesEmptyStamp: stampedEmpty,
      pagesSkipped: pagesSkipped,
      bytesIn: bytesIn,
      bytesOut: out.length,
      warnings: warnings,
      fontBytes: fontBytes,
      uniqueChars: codepoints.length,
    );
  } finally {
    fontPool?.close();
    engine.api.FPDF_CloseDocument(doc);
  }
}

/// "没有一页需要盖章"时怎么落盘：不同路径原样拷字节，同一条路径不写。
///
/// 返回输出文件的实际字节数（等于 bytesIn）。不调 SaveAsCopy 是关键：
/// pdfium 重存会重排对象并重写 xref，字节数必然变，Δ=0 做不到。
int _passThrough(String inputPath, String outputPath) {
  final input = File(inputPath);
  if (_canonicalPath(inputPath) == _canonicalPath(outputPath)) {
    return input.lengthSync();
  }
  input.copySync(outputPath);
  return File(outputPath).lengthSync();
}

String _canonicalPath(String path) =>
    File(path).absolute.uri.normalizePath().toFilePath().toLowerCase();

/// 原子写盘：先写同目录临时文件，再改名覆盖目标。
///
/// 抄自知序 output.py:44-72 的做法（临时文件 + 排他创建 + Windows 文件锁重试）。
/// 为什么必须有：直接 writeAsBytesSync 到目标，一旦中途失败会留下半截 PDF；
/// 而"先写临时、再 rename"要么是完整的旧文件，要么是完整的新文件。
void _writeAtomically(String path, Uint8List bytes) {
  final target = File(path);
  final parent = target.parent;
  final name = target.uri.pathSegments.isEmpty ? 'out.pdf' : target.uri.pathSegments.last;
  final tmp = File(parent.path + '/' + name + '.ocrpdf-tmp-' +
      DateTime.now().microsecondsSinceEpoch.toString());
  try {
    tmp.writeAsBytesSync(bytes, flush: true);
    for (var attempt = 0; attempt < 20; attempt++) {
      try {
        tmp.renameSync(path); // 覆盖同名文件
        return;
      } on FileSystemException {
        // Windows 上目标可能被阅读器短暂占用：重试几次再放弃。
        sleep(const Duration(milliseconds: 50));
      }
    }
    throw StateError('无法替换输出文件（被占用？）: ' + path);
  } catch (_) {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
}

/// FPDF_SaveAsCopy 的写盘回调：把每块数据收进 BytesBuilder。
///
/// NativeCallable.isolateLocal 是同步回调，pdfium 在这条调用栈里直接调进来。
int _writeBlock(
  Pointer<pdfium.FPDF_FILEWRITE_> self,
  Pointer<Void> data,
  int size,
) {
  final sink = _sinks[self.address];
  if (sink == null) return 0;
  if (size > 0) sink.add(data.cast<Uint8>().asTypedList(size));
  return 1;
}

final Map<int, BytesBuilder> _sinks = <int, BytesBuilder>{};

Uint8List _saveDocument(PdfiumFfi engine, pdfium.FPDF_DOCUMENT doc) {
  final builder = BytesBuilder(copy: true);
  final holder = calloc<pdfium.FPDF_FILEWRITE_>();
  // Dart 3.13 起，非 void 返回的原生回调必须显式给 exceptionalReturn
  // （回调抛异常时返回给原生侧的值）。WriteBlock 用 0 表示写失败。
  final callable =
      NativeCallable<
        Int Function(
          Pointer<pdfium.FPDF_FILEWRITE_>,
          Pointer<Void>,
          UnsignedLong,
        )
      >.isolateLocal(_writeBlock, exceptionalReturn: 0);
  try {
    holder.ref
      ..version = 1
      ..WriteBlock = callable.nativeFunction;
    _sinks[holder.address] = builder;
    if (engine.api.FPDF_SaveAsCopy(doc, holder, _kSaveFlags) == 0) {
      throw StateError('FPDF_SaveAsCopy 失败: ' + engine.lastErrorMessage);
    }
    return builder.takeBytes();
  } finally {
    _sinks.remove(holder.address);
    callable.close();
    calloc.free(holder);
  }
}

List<Map<String, dynamic>> _parsePages(String spansJson) {
  final text = File(spansJson).existsSync()
      ? File(spansJson).readAsStringSync()
      : spansJson;
  final decoded = jsonDecode(text);
  if (decoded is List) {
    return decoded.whereType<Map<String, dynamic>>().toList();
  }
  if (decoded is Map<String, dynamic>) {
    // 也接受 {pages: [...]} 这种包一层的写法。
    final pages = decoded['pages'];
    if (pages is List) return pages.whereType<Map<String, dynamic>>().toList();
    return <Map<String, dynamic>>[decoded];
  }
  throw FormatException('spans JSON 既不是数组也不是对象');
}

Iterable<Map<String, dynamic>> _spansOf(Map<String, dynamic> page) {
  final raw = page['spans'];
  if (raw is List) return raw.whereType<Map<String, dynamic>>();
  return const <Map<String, dynamic>>[];
}

/// 码位列表 -> 用于警告的可读字符（最多 20 个，不可见控制符写成 U+XXXX）。
String _charsOf(List<int> codepoints) => codepoints
    .take(20)
    .map(
      (cp) => cp < 0x20 || cp == 0x7F
          ? 'U+' + cp.toRadixString(16).toUpperCase().padLeft(4, '0')
          : String.fromCharCode(cp),
    )
    .join();

/// 补字码位 -> 实际使用的 width1000 摘要，例如 "500" 或 "1000"（两种都用到时并列）。
String _synthesizedWidths(List<int> codepoints, Map<int, int> width1000) {
  final used = <int>{};
  for (final cp in codepoints) {
    final w = width1000[cp];
    if (w != null) used.add(w);
  }
  final sorted = used.toList()..sort();
  return sorted.isEmpty ? '(none)' : sorted.join('/');
}
