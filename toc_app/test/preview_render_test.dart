// 预览的证据测试：真书、真 pdfium、真像素。
// 我读不了图，所以这里用数字替代肉眼——非白像素比例、尺寸、耗时，
// 并把 PNG 落到 .tmp/preview_evidence/ 供人复核。
// 真书不存在时整组 skip（别的机器上跑也不会红）。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/render.dart';
import 'package:toc_app/pdf_thumb.dart';

const String _book3 = 'G:/OCRPDF/.tmp/e2e_book3/book3_no_outline.pdf';
const String _bookB2 = 'G:/OCRPDF/.tmp/e2e_b2/book_b2_no_outline.pdf';
const String _outDir = '../.tmp/preview_evidence';

final Map<String, Object?> _metrics = <String, Object?>{};

void _dump(String name, Map<String, Object?> value) {
  _metrics[name] = value;
  Directory(_outDir).createSync(recursive: true);
  File('$_outDir/metrics.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(_metrics),
  );
  stdout.writeln('METRIC $name = ${jsonEncode(value)}');
}

/// 非白像素比例：任一通道 < 245 就算"有内容"（白底页接近 0）。
double _nonWhiteRatio(Uint8List rgb) {
  int ink = 0;
  final int pixels = rgb.length ~/ 3;
  for (int i = 0; i < pixels; i++) {
    final int s = i * 3;
    if (rgb[s] < 245 || rgb[s + 1] < 245 || rgb[s + 2] < 245) {
      ink++;
    }
  }
  return pixels == 0 ? 0 : ink / pixels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final bool haveBook3 = File(_book3).existsSync();
  final bool haveB2 = File(_bookB2).existsSync();

  testWidgets('book3 目录页 p11 在 dpi 60 下渲染出真内容（像素统计 + PNG）', (
    WidgetTester tester,
  ) async {
    final Stopwatch sw = Stopwatch()..start();
    final PdfRenderResult page = renderPdfPageToRgb(
      pdfPath: _book3,
      pageIndex: 10, // p11
      dpi: 60,
    );
    sw.stop();
    final double ink = _nonWhiteRatio(page.rgb);

    final PdfRenderResult doubled = renderPdfPageToRgb(
      pdfPath: _book3,
      pageIndex: 10,
      dpi: 120,
    );

    _dump('book3_p11_dpi60', <String, Object?>{
      'width': page.width,
      'height': page.height,
      'nonWhiteRatio': double.parse(ink.toStringAsFixed(4)),
      'rgbBytes': page.rgb.length,
      'renderMs': sw.elapsedMilliseconds,
      'dpi120Width': doubled.width,
      'dpi120Height': doubled.height,
    });

    expect(page.width, greaterThan(200));
    expect(page.height, greaterThan(200));
    expect(page.rgb.length, page.width * page.height * 3);
    // 尺寸自洽：dpi 翻倍，像素约翻倍（±2 px 容差）。
    expect((doubled.width - page.width * 2).abs(), lessThanOrEqualTo(2));
    expect((doubled.height - page.height * 2).abs(), lessThanOrEqualTo(2));
    // 目录页有字：非白像素必须明显多于 5%。
    expect(
      ink,
      greaterThan(0.05),
      reason: '目录页应当有大量文字像素，实测 $ink',
    );

    await tester.runAsync(() async {
      final PdfThumbData data = PdfThumbData(
        width: page.width,
        height: page.height,
        rgb: page.rgb,
      );
      final ui.Image image = await decodeRgbToImage(data);
      final ByteData? png = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      Directory(_outDir).createSync(recursive: true);
      File(
        '$_outDir/book3_p11_dpi60.png',
      ).writeAsBytesSync(png!.buffer.asUint8List());
      image.dispose();
    });
  }, skip: !haveBook3);

  test('单张缩略图（dpi 60）渲染耗时：3 张不同页', () {
    final List<int> ms = <int>[];
    for (final int pageIndex in <int>[10, 120, 400]) {
      final Stopwatch sw = Stopwatch()..start();
      renderPdfPageToRgb(pdfPath: _book3, pageIndex: pageIndex, dpi: 60);
      sw.stop();
      ms.add(sw.elapsedMilliseconds);
    }
    _dump('single_thumb_dpi60_ms', <String, Object?>{
      'pages': <int>[11, 121, 401],
      'ms': ms,
      'firstMs': ms.first,
    });
    expect(ms.first, lessThan(3000));
  }, skip: haveBook3 ? false : '缺真书');

  test('后台 isolate 渲染与同步渲染逐像素一致（缩略图确实在后台）', () async {
    final PdfRenderResult sync = renderPdfPageToRgb(
      pdfPath: _book3,
      pageIndex: 10,
      dpi: 60,
    );
    final Stopwatch sw = Stopwatch()..start();
    final PdfThumbData viaIsolate = await renderThumbInBackground(_book3, 10, 60);
    sw.stop();
    int diff = 0;
    final int n = sync.rgb.length < viaIsolate.rgb.length
        ? sync.rgb.length
        : viaIsolate.rgb.length;
    for (int i = 0; i < n; i++) {
      if (sync.rgb[i] != viaIsolate.rgb[i]) {
        diff++;
      }
    }
    _dump('isolate_render', <String, Object?>{
      'width': viaIsolate.width,
      'height': viaIsolate.height,
      'diffBytes': diff,
      'ms_with_spawn': sw.elapsedMilliseconds,
    });
    expect(viaIsolate.width, sync.width);
    expect(viaIsolate.height, sync.height);
    expect(diff, 0);
    await PdfThumbWorker.shared().then((PdfThumbWorker w) => w.dispose());
  }, skip: haveBook3 ? false : '缺真书');

  test('写入后的输出文件同样能渲染（写入后预览走同一条渲染链）', () {
    const String out = 'G:/OCRPDF/.tmp/preview_evidence/gui_out/from_ui.pdf';
    final PdfRenderResult fromOut = renderPdfPageToRgb(
      pdfPath: out,
      pageIndex: 10,
      dpi: 60,
    );
    final PdfRenderResult fromSrc = renderPdfPageToRgb(
      pdfPath: _book3,
      pageIndex: 10,
      dpi: 60,
    );
    final double ink = _nonWhiteRatio(fromOut.rgb);
    int diff = 0;
    final int n = fromSrc.rgb.length < fromOut.rgb.length
        ? fromSrc.rgb.length
        : fromOut.rgb.length;
    for (int i = 0; i < n; i++) {
      if (fromSrc.rgb[i] != fromOut.rgb[i]) {
        diff++;
      }
    }
    _dump('output_file_preview', <String, Object?>{
      'output': out,
      'width': fromOut.width,
      'height': fromOut.height,
      'nonWhiteRatio': double.parse(ink.toStringAsFixed(4)),
      'diffBytesVsSourcePage': diff,
      'totalBytes': n,
    });
    expect(fromOut.width, fromSrc.width);
    expect(fromOut.height, fromSrc.height);
    expect(ink, greaterThan(0.05));
  }, skip: !File('G:/OCRPDF/.tmp/preview_evidence/gui_out/from_ui.pdf').existsSync());

  test('603 页书：首屏 10 张缩略图的渲染耗时（不全书渲染）', () {
    // 首屏 = 2 张目录页（dpi 70）+ 8 条条目目标页（dpi 50），与界面一致。
    final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
    final Stopwatch total = Stopwatch()..start();
    for (final int pageNo in <int>[9, 10]) {
      final Stopwatch sw = Stopwatch()..start();
      final PdfRenderResult r = renderPdfPageToRgb(
        pdfPath: _bookB2,
        pageIndex: pageNo,
        dpi: 70,
      );
      sw.stop();
      rows.add(<String, Object?>{
        'page': pageNo + 1,
        'dpi': 70,
        'ms': sw.elapsedMilliseconds,
        'size': '${r.width}x${r.height}',
      });
    }
    for (int i = 0; i < 8; i++) {
      final Stopwatch sw = Stopwatch()..start();
      final PdfRenderResult r = renderPdfPageToRgb(
        pdfPath: _bookB2,
        pageIndex: 20 + i * 40,
        dpi: 50,
      );
      sw.stop();
      rows.add(<String, Object?>{
        'page': 21 + i * 40,
        'dpi': 50,
        'ms': sw.elapsedMilliseconds,
        'size': '${r.width}x${r.height}',
      });
    }
    total.stop();
    _dump('b2_603p_first_screen', <String, Object?>{
      'book': _bookB2,
      'thumbs': rows.length,
      'totalMs': total.elapsedMilliseconds,
      'perThumb': rows,
      'note': '只渲染首屏这 10 张，不渲染 603 页',
    });
    expect(rows.length, 10);
  }, skip: haveB2 ? false : '缺真书 $_bookB2');
}
