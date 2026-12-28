// 真实 PDF 探针：用 pdfium 打开 assets/books 里的样书，枚举前 3 页的图片对象。
//
// 这条测试的价值在于「真的过了一遍 FPDF_PAGE」：rect 必须落在页面尺寸内、
// 像素尺寸必须为正、字节要么拿到要么明确为 null —— 纯函数层（pdf_image_objects）
// 的测试只能证明几何对，证明不了取数对。

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/pdf_image_objects.dart';
import 'package:notecraft/reader/pdf_image_probe.dart';
import 'package:pdfrx/pdfrx.dart';

const List<String> _books = <String>[
  'assets/books/real-countries.pdf',
  'assets/books/sample-long.pdf',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pdfium probe: 前 3 页的图片对象', () async {
    var totalObjects = 0;
    var bytesObjects = 0;
    final report = StringBuffer();
    for (final path in _books) {
      if (!File(path).existsSync()) {
        print('SKIP  $path (not found)');
        continue;
      }
      final document = await PdfDocument.openFile(path);
      try {
        print('OPEN  $path pages=${document.pages.length}');
        final last = document.pages.length < 3 ? document.pages.length : 3;
        for (var i = 0; i < last; i++) {
          final page = document.pages[i];
          final pageWidth = page.width;
          final pageHeight = page.height;
          final List<PdfImageObject> objects = await pdfPageImageObjectsOf(page);
          final rawCount = (await _safeRaw(page));
          print(
            'PAGE  ${page.pageNumber} size=${pageWidth.toStringAsFixed(2)}x'
            '${pageHeight.toStringAsFixed(2)} objects=${objects.length} '
            '(raw=$rawCount)',
          );
          for (final object in objects) {
            totalObjects++;
            if (object.hasSourceBytes) bytesObjects++;
            print(
              '  OBJ #${object.index} rect=(${object.left.toStringAsFixed(2)}, '
              '${object.top.toStringAsFixed(2)}, ${object.right.toStringAsFixed(2)}, '
              '${object.bottom.toStringAsFixed(2)}) '
              'px=${object.pixelWidth}x${object.pixelHeight} '
              'bytes=${object.sourceBytes?.length ?? 0}',
            );
            // 坐标必须落在页内（0.5pt 容差吸收浮点尾数）。
            expect(object.left, greaterThanOrEqualTo(0));
            expect(object.left, lessThan(object.right));
            expect(object.right, lessThanOrEqualTo(pageWidth + 0.5));
            expect(object.top, greaterThanOrEqualTo(0));
            expect(object.top, lessThan(object.bottom));
            expect(object.bottom, lessThanOrEqualTo(pageHeight + 0.5));
            expect(object.pixelWidth >= 0, isTrue);
            expect(object.pixelHeight >= 0, isTrue);
            if (object.hasSourceBytes) {
              // pdfrx 3.7 起用 loadImage() 解码后的位图转 PNG；魔数必须是 PNG。
              final bytes = object.sourceBytes!;
              expect(bytes.length, greaterThan(8));
              expect(bytes.sublist(0, 4), <int>[0x89, 0x50, 0x4E, 0x47]);
            }
          }
          report.writeln('p${page.pageNumber}: ${objects.length}/$rawCount');
        }
      } finally {
        await document.dispose();
      }
    }
    print('SUMMARY pages-report=${report.toString().trim().replaceAll('\n', ' | ')}');
    print('SUMMARY objects=$totalObjects withBytes=$bytesObjects');
  });

  // 看图窗最终走的是 MemoryImage(bytes) → instantiateImageCodec，所以引擎交出来的
  // 字节必须能被 Flutter 自己解开 —— 这条用例就是那条链路的最小复现，不证明它，
  // 「双击看图」就只是纸面上的能力。
  test('源字节（PNG）可被 Flutter 直接解码', () async {
    final path = _books.firstWhere((p) => File(p).existsSync(), orElse: () => '');
    if (path.isEmpty) return;
    final document = await PdfDocument.openFile(path);
    try {
      PdfImageObject? target;
      for (final page in document.pages.take(3)) {
        for (final object in await pdfPageImageObjectsOf(page)) {
          if (object.hasSourceBytes) {
            target = object;
            break;
          }
        }
        if (target != null) break;
      }
      expect(target, isNotNull, reason: 'expected at least one image object with source bytes');
      final object = target!;
      final bytes = object.sourceBytes!;
      print('PNG   source=${bytes.length} bytes '
          'object=${object.pixelWidth}x${object.pixelHeight}');
      expect(bytes.sublist(0, 4), <int>[0x89, 0x50, 0x4E, 0x47]);

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      print('BMP   decoded=${frame.image.width}x${frame.image.height}');
      expect(frame.image.width, object.pixelWidth);
      expect(frame.image.height, object.pixelHeight);
      frame.image.dispose();
      codec.dispose();
    } finally {
      await document.dispose();
    }
  });

  test('pdfImageAtPointOf: 命中与空点', () async {
    final path = _books.firstWhere((p) => File(p).existsSync(), orElse: () => '');
    if (path.isEmpty) return;
    final document = await PdfDocument.openFile(path);
    try {
      final page = document.pages.first;
      final objects = await pdfPageImageObjectsOf(page);
      if (objects.isEmpty) {
        print('HIT   page1 has no image objects; skipping');
        return;
      }
      final probe = objects.first;
      final center = Offset((probe.left + probe.right) / 2, (probe.top + probe.bottom) / 2);
      final hit = await pdfImageAtPointOf(page, center);
      print('HIT   point=(${center.dx.toStringAsFixed(2)}, ${center.dy.toStringAsFixed(2)}) '
          '-> ${hit?.index}');
      expect(hit, isNotNull);
      // 页面右上角外一点：外部坐标不可能命中任何对象。
      final miss = await pdfImageAtPointOf(page, Offset(page.width + 50, page.height + 50));
      expect(miss, isNull);
    } finally {
      await document.dispose();
    }
  });
}

/// 引擎原始条目数（去重前），只用于打印对比。
Future<int> _safeRaw(PdfPage page) async {
  try {
    return (await page.loadImages()).length;
  } catch (_) {
    return -1;
  }
}
