// 文字层 span 的流式入口回归：forEachPageSpansFromTextLayer 与整本 List 版本
// 必须逐页逐字节一致，且 shouldStop / dpi 校验按契约行为。
//
// 夹具：.tmp/fixtures/scan_dart_layer_latest.pdf（本仓库自己注入过文字层的扫描页）。
// 需要 pdfium（PDFIUM_DLL）；读不到或夹具缺失时整组跳过。
import 'dart:convert';

import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_io.dart';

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

void main() {
  final unavailable = _pdfiumUnavailable();
  final pdfPath = _fixtureOrNull('scan_dart_layer_latest.pdf');
  final skipReason = unavailable ??
      (pdfPath == null ? '缺少夹具 .tmp/fixtures/scan_dart_layer_latest.pdf' : null);
  final path = pdfPath ?? '';

  group('forEachPageSpansFromTextLayer', () {
    test('逐页回放 == 整本 List（同 dpi，逐字节）', () {
      final listed = pagesSpansFromTextLayer(path, dpi: 200);
      final streamed = <String>[];
      final indices = <int>[];
      forEachPageSpansFromTextLayer(
        path,
        dpi: 200,
        onPage: (pageIndex, page) {
          indices.add(pageIndex);
          expect(page['page_index'], pageIndex);
          streamed.add(jsonEncode(page));
        },
      );
      expect(indices, List<int>.generate(listed.length, (i) => i));
      expect(streamed, listed.map(jsonEncode).toList());
      expect(listed.length, greaterThanOrEqualTo(1));
      expect(
        (listed.first['spans'] as List).isNotEmpty,
        isTrue,
        reason: '夹具页应带文字层',
      );
    }, skip: skipReason);

    test('shouldStop 在看到该页之前就停，回调不再触发', () {
      final seen = <int>[];
      forEachPageSpansFromTextLayer(
        path,
        dpi: 200,
        shouldStop: (pageIndex) => pageIndex >= 1,
        onPage: (pageIndex, page) => seen.add(pageIndex),
      );
      expect(seen, <int>[0]);
    }, skip: skipReason);

    test('dpi <= 0 抛 ArgumentError（流式与整本同口径）', () {
      expect(
        () => forEachPageSpansFromTextLayer(
          path,
          dpi: 0,
          onPage: (pageIndex, page) {},
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => pagesSpansFromTextLayer(path, dpi: -1),
        throwsA(isA<ArgumentError>()),
      );
    }, skip: skipReason);
  });
}
