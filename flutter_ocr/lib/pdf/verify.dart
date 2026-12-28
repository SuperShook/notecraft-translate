
// ocr/pdf 的出厂自检：写完把产物重新打开，自己验一遍。
//
// 抄自知序 PDF app/ocr/service.py:159-189 的四项校验，去掉 PDFium 做不到的部分：
//   1) 每行"能搜到且位置对"：用 pdfium 自己的行矩形（FPDFText_CountRects/GetRect）
//      与写入框比，重叠 >= overlapRatio 才算过（知序用 0.40）；
//   2) 字符数：FPDFText_CountChars 与写入字符数一致；
//   3) 像素：源页与产物页同 dpi 渲染逐字节相等（隐形层不该动外观）；
//   4) 页数不变。
library;

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import 'pdfium_ffi.dart';
import 'render.dart';

/// 一条校验问题。code 机器可读，message 给人看。
class VerifyIssue {
  VerifyIssue(this.code, this.message, {this.page});
  final String code;
  final String message;
  final int? page;
  @override
  String toString() => (page == null ? '' : 'p' + page.toString() + ': ') + '[' + code + '] ' + message;
}

/// 一次自检的结果。
class VerifyResult {
  VerifyResult({
    required this.issues,
    required this.pagesChecked,
    required this.pagesStamped,
    required this.linesExpected,
    required this.linesCovered,
    required this.charsExpected,
    required this.charsFound,
    this.pixelSkipped = 0,
  });

  final List<VerifyIssue> issues;
  final int pagesChecked;
  final int pagesStamped;
  final int linesExpected;
  final int linesCovered;
  final int charsExpected;
  final int charsFound;

  /// 源页本来就有文字层、因此跳过像素比对（我们是先删后写）的页数。
  final int pixelSkipped;

  bool get ok => issues.isEmpty;

  @override
  String toString() =>
      (ok ? '通过' : '失败 ' + issues.length.toString() + ' 条') +
      '：页 ' + pagesChecked.toString() + '（盖章 ' + pagesStamped.toString() + '）' +
      '，行 ' + linesCovered.toString() + '/' + linesExpected.toString() +
      '，字符 ' + charsFound.toString() + '/' + charsExpected.toString();
}

/// 校验 outputPath 是否是 sourcePath 的一份合格文字层产物。
///
/// expectedBoxesPt：每页期望的写入框，四点数组（x0, y0, x1, y1），pt，左上原点。
/// expectedChars：每页期望的字符数，可选。
VerifyResult verifyTextLayer({
  required String sourcePath,
  required String outputPath,
  required Map<int, List<List<double>>> expectedBoxesPt,
  Map<int, int>? expectedChars,
  double overlapRatio = 0.40,
  double dpi = 72,
}) {
  final issues = <VerifyIssue>[];
  final engine = PdfiumFfi.instance..initLibrary();
  final api = engine.api;

  final srcDoc = _open(engine, sourcePath);
  final outDoc = _open(engine, outputPath);
  var pagesChecked = 0, pagesStamped = 0, linesExpected = 0, linesCovered = 0;
  var charsExpected = 0, charsFound = 0, pixelSkipped = 0;
  try {
    final srcPages = api.FPDF_GetPageCount(srcDoc);
    final outPages = api.FPDF_GetPageCount(outDoc);
    if (srcPages != outPages) {
      issues.add(VerifyIssue('page-count', '源 ' + srcPages.toString() + ' 页，产物 ' + outPages.toString() + ' 页'));
    }
    final total = math.min(srcPages, outPages);
    for (var i = 0; i < total; i++) {
      pagesChecked++;
      // 源页本来有可见文字、而我们是"先删原文再写"时，像素必然变（那是设计行为），
      // 只能跳过像素比对并记账；只有源页是纯扫描（无文字层）时才要求像素一模一样。
      final srcHasText = _charCount(engine, srcDoc, i) > 0;
      if (srcHasText) {
        pixelSkipped++;
      } else {
        final a = renderPdfPageToRgb(pdfPath: sourcePath, pageIndex: i, dpi: dpi);
        final b = renderPdfPageToRgb(pdfPath: outputPath, pageIndex: i, dpi: dpi);
        if (a.width != b.width || a.height != b.height) {
          issues.add(VerifyIssue('size', '页面尺寸不同：' + a.width.toString() + 'x' + a.height.toString() +
              ' vs ' + b.width.toString() + 'x' + b.height.toString(), page: i));
        } else if (!_sameBytes(a.rgb, b.rgb)) {
          issues.add(VerifyIssue('pixels', '可见像素被改动', page: i));
        }
      }
      final want = expectedBoxesPt[i];
      if (want == null || want.isEmpty) continue;
      pagesStamped++;
      final page = api.FPDF_LoadPage(outDoc, i);
      if (page == nullptr) {
        issues.add(VerifyIssue('load-page', 'FPDF_LoadPage 返回 NULL', page: i));
        continue;
      }
      final pageH = api.FPDF_GetPageHeightF(page);
      final tp = api.FPDFText_LoadPage(page);
      final chars = api.FPDFText_CountChars(tp);
      // 只比"非空白字符"：CountChars 把每行的换行也算进去（1~2 字符/行），
      // 直接比总数会把正常换行当成丢字。我们真正要守的是"逐字不变"。
      final got = engine.textPageToString(tp).replaceAll(RegExp(r'\s+'), '');
      charsFound += got.length;
      final wantChars = expectedChars?[i];
      if (wantChars != null) {
        charsExpected += wantChars;
        if (got.length != wantChars) {
          issues.add(VerifyIssue('char-count',
              '非空白字符 ' + got.length.toString() + '，期望 ' + wantChars.toString(), page: i));
        }
      }
      final cnt = api.FPDFText_CountRects(tp, 0, chars);
      final rects = <List<double>>[];
      final r = calloc<Double>(4);
      for (var k = 0; k < cnt; k++) {
        if (api.FPDFText_GetRect(tp, k, r, r + 1, r + 2, r + 3) == 0) continue;
        rects.add(<double>[r[0], pageH - r[1], r[2], pageH - r[3]]);
      }
      calloc.free(r);
      api.FPDFText_ClosePage(tp);
      api.FPDF_ClosePage(page);

      // 一对一配对（按重叠降序贪心）。不做一对一的话，整行错位到相邻行时会
      // 被邻居的矩形"盖住"而漏报（实测上移 8pt 仍判通过）。
      linesExpected += want.length;
      final pairs = <List<double>>[]; // [overlap, boxIdx, rectIdx]
      for (var bi = 0; bi < want.length; bi++) {
        final box = want[bi];
        final area = math.max(1e-6, (box[2] - box[0]) * (box[3] - box[1]));
        for (var ri = 0; ri < rects.length; ri++) {
          final g = rects[ri];
          final w = math.min(g[2], box[2]) - math.max(g[0], box[0]);
          final h = math.min(g[3], box[3]) - math.max(g[1], box[1]);
          if (w <= 0 || h <= 0) continue;
          final ov = w * h / area;
          if (ov > 0.01) pairs.add(<double>[ov, bi.toDouble(), ri.toDouble()]);
        }
      }
      pairs.sort((a, b) => b[0].compareTo(a[0]));
      final boxUsed = <int>{};
      final rectUsed = <int>{};
      final boxOverlap = List<double>.filled(want.length, 0);
      for (final p in pairs) {
        final bi = p[1].toInt(), ri = p[2].toInt();
        if (boxUsed.contains(bi) || rectUsed.contains(ri)) continue;
        boxUsed.add(bi);
        rectUsed.add(ri);
        boxOverlap[bi] = p[0];
      }
      for (var bi = 0; bi < want.length; bi++) {
        if (boxOverlap[bi] >= overlapRatio) {
          linesCovered++;
        } else {
          issues.add(VerifyIssue('line-missing',
              '写入框只被覆盖 ' + (boxOverlap[bi] * 100).toStringAsFixed(0) + '%（要求 ' +
                  (overlapRatio * 100).toStringAsFixed(0) + '%）', page: i));
        }
      }
    }
  } finally {
    api.FPDF_CloseDocument(srcDoc);
    api.FPDF_CloseDocument(outDoc);
  }
  return VerifyResult(
    issues: issues,
    pagesChecked: pagesChecked,
    pagesStamped: pagesStamped,
    linesExpected: linesExpected,
    linesCovered: linesCovered,
    charsExpected: charsExpected,
    charsFound: charsFound,
    pixelSkipped: pixelSkipped,
  );
}

/// 一页的文字层字符数（无文字层返回 0）。
int _charCount(PdfiumFfi engine, pdfium.FPDF_DOCUMENT doc, int pageIndex) {
  final page = engine.api.FPDF_LoadPage(doc, pageIndex);
  if (page == nullptr) return 0;
  final tp = engine.api.FPDFText_LoadPage(page);
  final n = engine.api.FPDFText_CountChars(tp);
  engine.api.FPDFText_ClosePage(tp);
  engine.api.FPDF_ClosePage(page);
  return n;
}

pdfium.FPDF_DOCUMENT _open(PdfiumFfi engine, String path) {
  final p = path.toNativeUtf8();
  try {
    final doc = engine.api.FPDF_LoadDocument(p.cast(), nullptr);
    if (doc == nullptr) throw StateError('打开失败: ' + path + ' (' + engine.lastErrorMessage + ')');
    return doc;
  } finally {
    calloc.free(p);
  }
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
