// 缩略图缓存与 Widget 的行为：只渲染一次、并发合并、LRU 上限、失败降级。
// 用假渲染函数（不加载 pdfium），所以这些断言在测试进程里是确定的。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/pdf_thumb.dart';

PdfThumbData _fakeData(int seed) {
  final Uint8List rgb = Uint8List(24 * 32 * 3);
  for (int i = 0; i < rgb.length; i++) {
    rgb[i] = (seed + i) % 256;
  }
  return PdfThumbData(width: 24, height: 32, rgb: rgb);
}

void main() {
  group('PdfThumbCache', () {
    test('同一 (路径,页号,dpi) 只渲染一次', () async {
      final PdfThumbCache cache = PdfThumbCache();
      int calls = 0;
      Future<PdfThumbData> render(String p, int i, double d) async {
        calls++;
        return _fakeData(i);
      }

      final PdfThumbData a = await cache.load(
        pdfPath: 'a.pdf',
        pageIndex: 3,
        dpi: 60,
        render: render,
      );
      final PdfThumbData b = await cache.load(
        pdfPath: 'a.pdf',
        pageIndex: 3,
        dpi: 60,
        render: render,
      );
      expect(calls, 1);
      expect(cache.misses, 1);
      expect(cache.hits, 1); // 第二次命中缓存
      expect(identical(a, b), isTrue);
    });

    test('dpi 不同算两页（缩略图与放大图各自缓存）', () async {
      final PdfThumbCache cache = PdfThumbCache();
      int calls = 0;
      Future<PdfThumbData> render(String p, int i, double d) async {
        calls++;
        return _fakeData(i);
      }

      await cache.load(pdfPath: 'a.pdf', pageIndex: 1, dpi: 50, render: render);
      await cache.load(pdfPath: 'a.pdf', pageIndex: 1, dpi: 110, render: render);
      expect(calls, 2);
    });

    test('同一页并发请求只发一次渲染', () async {
      final PdfThumbCache cache = PdfThumbCache();
      int calls = 0;
      Future<PdfThumbData> render(String p, int i, double d) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return _fakeData(i);
      }

      await Future.wait(<Future<PdfThumbData>>[
        cache.load(pdfPath: 'a.pdf', pageIndex: 2, dpi: 60, render: render),
        cache.load(pdfPath: 'a.pdf', pageIndex: 2, dpi: 60, render: render),
        cache.load(pdfPath: 'a.pdf', pageIndex: 2, dpi: 60, render: render),
      ]);
      expect(calls, 1);
    });

    test('超过条数上限按 LRU 淘汰', () async {
      final PdfThumbCache cache = PdfThumbCache(maxEntries: 2);
      int calls = 0;
      Future<PdfThumbData> render(String p, int i, double d) async {
        calls++;
        return _fakeData(i);
      }

      for (int i = 0; i < 3; i++) {
        await cache.load(pdfPath: 'a.pdf', pageIndex: i, dpi: 60, render: render);
      }
      expect(cache.length, 2);
      expect(cache.bytes, lessThanOrEqualTo(cache.maxBytes));
      // 第 0 页已被淘汰：再取一次必须重新渲染。
      await cache.load(pdfPath: 'a.pdf', pageIndex: 0, dpi: 60, render: render);
      expect(calls, 4);
    });

    test('evictFile 只清掉该文件', () async {
      final PdfThumbCache cache = PdfThumbCache();
      int calls = 0;
      Future<PdfThumbData> render(String p, int i, double d) async {
        calls++;
        return _fakeData(i);
      }

      await cache.load(pdfPath: 'a.pdf', pageIndex: 0, dpi: 60, render: render);
      await cache.load(pdfPath: 'b.pdf', pageIndex: 0, dpi: 60, render: render);
      cache.evictFile('a.pdf');
      expect(cache.length, 1);
      await cache.load(pdfPath: 'b.pdf', pageIndex: 0, dpi: 60, render: render);
      expect(calls, 2);
    });
  });

  group('PdfThumbnail', () {
    testWidgets('渲染成功时出现 RawImage，尺寸非零且等于渲染像素', (
      WidgetTester tester,
    ) async {
      final PdfThumbCache cache = PdfThumbCache();
      Future<PdfThumbData> render(String p, int i, double d) async =>
          _fakeData(7);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PdfThumbnail(
                pdfPath: 'x.pdf',
                pageIndex: 0,
                cache: cache,
                dpi: 60,
                width: 36,
                height: 48,
                render: render,
              ),
            ),
          ),
        ),
      );
      // 像素解码走引擎，需要真实事件循环。
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump();

      final Finder raw = find.byType(RawImage);
      expect(raw, findsOneWidget);
      final Size size = tester.getSize(raw);
      expect(size.width, greaterThan(0));
      expect(size.height, greaterThan(0));
      final RawImage image = tester.widget<RawImage>(raw);
      expect(image.image, isNotNull);
      expect(image.image!.width, 24);
      expect(image.image!.height, 32);
    });

    testWidgets('渲染失败显示占位图标，不把页面打崩', (WidgetTester tester) async {
      final PdfThumbCache cache = PdfThumbCache();
      Future<PdfThumbData> boom(String p, int i, double d) async =>
          throw StateError('FPDF_LoadPage 返回 NULL');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PdfThumbnail(
                pdfPath: 'x.pdf',
                pageIndex: 5,
                cache: cache,
                dpi: 60,
                width: 36,
                height: 48,
                render: boom,
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump();

      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('加载中显示转圈', (WidgetTester tester) async {
      final PdfThumbCache cache = PdfThumbCache();
      // 永不完成：测试进程里不留 pending timer。
      final Completer<PdfThumbData> never = Completer<PdfThumbData>();
      Future<PdfThumbData> slow(String p, int i, double d) => never.future;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PdfThumbnail(
                pdfPath: 'x.pdf',
                pageIndex: 0,
                cache: cache,
                render: slow,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}
