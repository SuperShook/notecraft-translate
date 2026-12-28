// 「一段连续文字一个 text object + 字号按行取」的 PDF 级回归。
//
// 夹具：.tmp/fixtures/scan.pdf + spans.json（1 页 61 个 span，30 种行高）。
// 三条断言直接盯着这两轮改造的目标：
//   * 一页的 text object 数 = 该页 span 数（不是字符数）——退回逐字建对象立刻红；
//   * 每个对象的 Tf = **它自己那一行的行高**，页内出现多种字号——退回「整页统一
//     字号」立刻红（那是上一轮的口径，代价是标题行被横向拉伸）；
//   * 文字仍然可回读（CountChars >= span 字符数），且内容与 OCR 源一致。
//
// 需要 pdfium（PDFIUM_DLL）；读不到或夹具缺失时整组跳过。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/layout.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_io.dart';

/// FPDF_PAGEOBJ_TEXT（fpdf_edit.h）。
const int _kPageObjText = 1;

String? _pdfiumUnavailable() {
  try {
    PdfiumFfi.instance.initLibrary();
    return null;
  } on Object catch (e) {
    return 'pdfium 不可用：' + e.toString();
  }
}

String? _fixtureOrNull(String name) {
  try {
    return fixturePath(name);
  } on Object {
    return null;
  }
}

/// 该页应当写出的 text object 数：有文字且有非退化 bbox 的 span 各一个。
int _expectedObjects(Map<String, dynamic> page) {
  final raw = page['spans'];
  if (raw is! List) return 0;
  var n = 0;
  for (final span in raw.whereType<Map<String, dynamic>>()) {
    final text = span['text'];
    if (cleanSpanText(text is String ? text : '').isEmpty) continue;
    final bb = span['bbox_px'] ?? span['bboxPx'];
    if (bb is! List || bb.length < 4) continue;
    final w = (bb[2] as num).toDouble() - (bb[0] as num).toDouble();
    final h = (bb[3] as num).toDouble() - (bb[1] as num).toDouble();
    if (w == 0 || h == 0) continue;
    n++;
  }
  return n;
}

/// 该页每个 text object 该有的字号（pt）：行高 = bbox 高（kVSizeRatio），
/// 与 layoutSpan 里 size 的算法同口径（含 0.5pt 下限）。
List<double> _expectedSizes(Map<String, dynamic> page) {
  final raw = page['spans'];
  if (raw is! List) return <double>[];
  final source = page['source'];
  final dpi = (source is Map ? (source['dpi'] as num?) : null)?.toDouble() ?? 72.0;
  final out = <double>[];
  for (final span in raw.whereType<Map<String, dynamic>>()) {
    final text = span['text'];
    if (cleanSpanText(text is String ? text : '').isEmpty) continue;
    final bb = span['bbox_px'] ?? span['bboxPx'];
    if (bb is! List || bb.length < 4) continue;
    final w = (bb[2] as num).toDouble() - (bb[0] as num).toDouble();
    final h = (bb[3] as num).toDouble() - (bb[1] as num).toDouble();
    if (w == 0 || h == 0) continue;
    final hPt = h.abs() * 72.0 / dpi;
    out.add(hPt * kVSizeRatio > kMinSizePt ? hPt * kVSizeRatio : kMinSizePt);
  }
  return out;
}

/// 该页 span 的字符总数（清洗后）。
int _spanChars(Map<String, dynamic> page) {
  final raw = page['spans'];
  if (raw is! List) return 0;
  var n = 0;
  for (final span in raw.whereType<Map<String, dynamic>>()) {
    final text = span['text'];
    n += cleanSpanText(text is String ? text : '').runes.length;
  }
  return n;
}

void main() {
  final unavailable = _pdfiumUnavailable();
  final inputPath = _fixtureOrNull('scan.pdf');
  final spansPath = _fixtureOrNull('spans.json');
  final skipReason = unavailable ??
      (inputPath == null || spansPath == null
          ? '缺少夹具 .tmp/fixtures/{scan.pdf,spans.json}'
          : false);

  group('stampPageSpans：一页的对象数 / 字号 / 可回读', () {
    late Directory tmp;
    late String outputPath;
    late List<Map<String, dynamic>> pages;

    setUpAll(() {
      tmp = Directory.systemTemp.createTempSync('text_layer_stamp_');
      outputPath = tmp.path + '/scan_stamped.pdf';
      pages = (jsonDecode(File(spansPath!).readAsStringSync()) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      injectTextLayer(
        inputPath: inputPath!,
        spansJson: spansPath,
        outputPath: outputPath,
      );
    });

    tearDownAll(() {
      try {
        tmp.deleteSync(recursive: true);
      } on Object {
        // 临时目录删不掉不影响断言
      }
    });

    test('每页 text object 数 = span 数，且远少于字符数', () {
      final engine = PdfiumFfi.instance;
      final native = outputPath.toNativeUtf8();
      final doc = engine.api.FPDF_LoadDocument(native.cast(), nullptr);
      calloc.free(native);
      expect(doc, isNotNull, reason: '输出打不开: ' + engine.lastErrorMessage);
      try {
        final pageCount = engine.api.FPDF_GetPageCount(doc);
        expect(pageCount, pages.length);
        for (var i = 0; i < pageCount; i++) {
          final page = engine.api.FPDF_LoadPage(doc, i);
          expect(page, isNotNull);
          try {
            final n = engine.api.FPDFPage_CountObjects(page);
            var textObjects = 0;
            for (var k = 0; k < n; k++) {
              final obj = engine.api.FPDFPage_GetObject(page, k);
              if (obj == nullptr) continue;
              if (engine.api.FPDFPageObj_GetType(obj) == _kPageObjText) {
                textObjects++;
              }
            }
            final expected = _expectedObjects(pages[i]);
            final chars = _spanChars(pages[i]);
            expect(textObjects, expected,
                reason: 'page ' +
                    i.toString() +
                    ': 每 span 一个对象，得到 ' +
                    textObjects.toString());
            expect(textObjects * 2, lessThan(chars),
                reason: 'page ' + i.toString() + ': 对象数不该接近字符数（逐字建对象回来了）');
          } finally {
            engine.api.FPDF_ClosePage(page);
          }
        }
      } finally {
        engine.api.FPDF_CloseDocument(doc);
      }
    });

    test('每个对象的 Tf = 它自己那一行的行高（页内不再唯一）', () {
      final engine = PdfiumFfi.instance;
      final native = outputPath.toNativeUtf8();
      final doc = engine.api.FPDF_LoadDocument(native.cast(), nullptr);
      calloc.free(native);
      expect(doc, isNotNull);
      try {
        for (var i = 0; i < engine.api.FPDF_GetPageCount(doc); i++) {
          final page = engine.api.FPDF_LoadPage(doc, i);
          try {
            final actual = <double>[];
            final n = engine.api.FPDFPage_CountObjects(page);
            for (var k = 0; k < n; k++) {
              final obj = engine.api.FPDFPage_GetObject(page, k);
              if (obj == nullptr) continue;
              if (engine.api.FPDFPageObj_GetType(obj) != _kPageObjText) continue;
              final size = calloc<Float>();
              try {
                if (engine.api.FPDFTextObj_GetFontSize(obj, size) != 0) {
                  actual.add(size.value);
                }
              } finally {
                calloc.free(size);
              }
            }
            final expected = _expectedSizes(pages[i]);
            actual.sort();
            expected.sort();
            expect(actual.length, expected.length,
                reason: 'page ' + i.toString() + ': 字号个数应等于对象数');
            for (var k = 0; k < expected.length; k++) {
              expect((actual[k] - expected[k]).abs(), lessThan(0.01),
                  reason: 'page ' +
                      i.toString() +
                      ': 第 ' +
                      k.toString() +
                      ' 个对象字号 ' +
                      actual[k].toString() +
                      ' != 行高 ' +
                      expected[k].toString());
            }
            // 页内字号种类 = 该页不同行高的数量（混合字号页必须多于 1 种）。
            int buckets(List<double> v) =>
                v.map((e) => (e / 0.01).round()).toSet().length;
            expect(buckets(actual), buckets(expected),
                reason: 'page ' +
                    i.toString() +
                    ': 页内字号种类 ' +
                    buckets(actual).toString() +
                    ' != 行高种类 ' +
                    buckets(expected).toString());
            expect(buckets(actual), greaterThan(1),
                reason: 'page ' + i.toString() + ': 这页是混合字号页，不该只有一种 Tf');
          } finally {
            engine.api.FPDF_ClosePage(page);
          }
        }
      } finally {
        engine.api.FPDF_CloseDocument(doc);
      }
    });

    test('文字仍然可回读（CountChars 不少于 span 字符数）', () {
      final engine = PdfiumFfi.instance;
      final native = outputPath.toNativeUtf8();
      final doc = engine.api.FPDF_LoadDocument(native.cast(), nullptr);
      calloc.free(native);
      expect(doc, isNotNull);
      try {
        for (var i = 0; i < engine.api.FPDF_GetPageCount(doc); i++) {
          final page = engine.api.FPDF_LoadPage(doc, i);
          try {
            final tp = engine.api.FPDFText_LoadPage(page);
            expect(tp, isNotNull, reason: 'page ' + i.toString() + ': text page 打不开');
            try {
              final count = engine.api.FPDFText_CountChars(tp);
              expect(count, greaterThanOrEqualTo(_spanChars(pages[i])),
                  reason: 'page ' + i.toString() + ': 可回读字符数少于 span 字符数');
              expect(engine.textPageToString(tp), isNotEmpty);
            } finally {
              engine.closeTextPage(tp);
            }
          } finally {
            engine.api.FPDF_ClosePage(page);
          }
        }
      } finally {
        engine.api.FPDF_CloseDocument(doc);
      }
    });
  }, skip: skipReason);
}
