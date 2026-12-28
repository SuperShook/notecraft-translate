// pdf_page_render.dart 的纯逻辑测试：rect → render 参数的换算、in-flight
// 去重、渲染失败回退 sourceBytes 的分叉。全部用注入的假 renderer，不碰
// pdfium（真书出图尺寸由一次性探针验证，见 PDF-IMG RENDER 日志）。

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/pdf_image_objects.dart';
import 'package:notecraft/reader/pdf_page_render.dart';

/// 真书 real-countries.pdf 第 1 页满页扫描图的实测数（rect 503.28x684.00pt、
/// 1398x1900px）——倍率 ≈ 2.7778，出图就是原分辨率。
const Rect _scanRect = Rect.fromLTWH(0, 0, 503.28, 684.00);
const Size _scanPage = Size(503.28, 684.00);

PdfImageObject _pic({
  Rect rect = const Rect.fromLTWH(100, 100, 300, 400),
  int index = 3,
  int px = 400,
  int py = 600,
  Uint8List? bytes,
}) =>
    PdfImageObject(
      left: rect.left,
      top: rect.top,
      right: rect.right,
      bottom: rect.bottom,
      index: index,
      pixelWidth: px,
      pixelHeight: py,
      sourceBytes: bytes,
    );

void main() {
  group('pdfImageRenderPlan（rect → render 参数换算）', () {
    test('满页扫描图：出图 = 对象原分辨率（1398x1900 ±2）', () {
      final PdfRenderPlan? p = pdfImageRenderPlan(
        rect: _scanRect,
        pageSize: _scanPage,
        pixelWidth: 1398,
        pixelHeight: 1900,
      );
      expect(p, isNotNull);
      final PdfRenderPlan q = p!;
      expect(q.x, 0);
      expect(q.y, 0);
      expect(q.width, closeTo(1398, 2));
      expect(q.height, closeTo(1900, 2));
      // 整页虚拟尺寸与子区域同源（rect 就是整页）。
      expect(p.fullWidth, closeTo(1398, 2));
      expect(p.fullHeight, closeTo(1900, 2));
    });

    test('页内插图：clip = rect × 倍率（左上原点、渲染像素）', () {
      final PdfRenderPlan? p = pdfImageRenderPlan(
        rect: const Rect.fromLTWH(100, 100, 300, 400),
        pageSize: const Size(595, 842),
        pixelWidth: 400,
        pixelHeight: 600,
      );
      expect(p, isNotNull);
      expect(p!.scale, closeTo(400 / 300, 1e-9)); // sx < sy ⟹ 取 x 轴
      expect(p.x, 133); // 100 × 4/3
      expect(p.y, 133);
      expect(p.width, 400); // 300pt × 4/3 = 原像素宽
      expect(p.height, 534); // 400pt × 4/3（sy 轴被压到 sx，宁少勿多）
      expect(p.fullWidth, 793); // 595 × 4/3
      expect(p.fullHeight, 1123); // 842 × 4/3
    });

    test('宽高比不一致时取较小倍率：任何一轴都不超过原分辨率', () {
      // sx=400/200=2, sy=700/300≈2.333 ⟹ scale=2 ⟹ 高只出 600（宁少勿多）。
      final PdfRenderPlan? p = pdfImageRenderPlan(
        rect: const Rect.fromLTWH(0, 0, 200, 300),
        pageSize: const Size(200, 300),
        pixelWidth: 400,
        pixelHeight: 700,
      );
      expect(p, isNotNull);
      final PdfRenderPlan q = p!;
      expect(q.width, 400);
      expect(q.height, 600);
      expect(p.height, lessThanOrEqualTo(700));
    });

    test('面积超上限：按 sqrt 收敛倍率，不超过 maxPixels', () {
      final PdfRenderPlan? p = pdfImageRenderPlan(
        rect: const Rect.fromLTWH(0, 0, 1000, 1000),
        pageSize: const Size(1000, 1000),
        pixelWidth: 8000,
        pixelHeight: 8000,
        maxPixels: 4000 * 1000, // 4MP ⟹ scale≈2 ⟹ 出图 ≈ 2000x2000
      );
      expect(p, isNotNull);
      expect((p!.width * p.height).toDouble(), lessThanOrEqualTo(4000 * 1000 + 4000));
      expect(p.width, closeTo(2000, 4));
    });

    test('坏输入一律 null（调用方据此走 sourceBytes 回退）', () {
      const Size page = Size(595, 842);
      expect(
          pdfImageRenderPlan(rect: _scanRect, pageSize: page, pixelWidth: 0, pixelHeight: 600),
          isNull); // 像素尺寸未知
      expect(
          pdfImageRenderPlan(
              rect: Rect.fromLTWH(700, 0, 800, 100), pageSize: page, pixelWidth: 100, pixelHeight: 100),
          isNull); // rect 与页无交集
      expect(
          pdfImageRenderPlan(rect: _scanRect, pageSize: Size.zero, pixelWidth: 100, pixelHeight: 100),
          isNull); // 页尺寸退化
    });
  });

  group('resolvePdfImageSource（编排：去重 / 回退 / 日志）', () {
    final Uint8List bmp = Uint8List.fromList(const [66, 77, 1, 2, 3]);
    final Uint8List png = Uint8List.fromList(List<int>.filled(64, 7));

    Future<PdfImageSourceResult> resolve({
      required Set<String> inFlight,
      required PdfImageObject pic,
      required Future<Uint8List?> Function(String, PdfRenderPlan) renderer,
      List<String>? logs,
      String key = 'slot0#0#3',
      int pageIndex = 0,
    }) =>
        resolvePdfImageSource<String>(
          page: 'fake-page',
          pageIndex: pageIndex,
          pic: pic,
          pageSize: const Size(595, 842),
          inFlight: inFlight,
          inflightKey: key,
          renderRegion: (String p, PdfRenderPlan plan) => renderer(p, plan),
          log: logs == null ? null : (String line) => logs.add(line),
        );

    test('渲染成功：status=rendered、尺寸=plan、日志 RENDER page/rect/px/ms', () async {
      final Set<String> inflight = <String>{};
      final List<String> logs = <String>[];
      final PdfImageSourceResult r = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async {
          expect(p, 'fake-page');
          expect(plan.width, 400);
          return png;
        },
        logs: logs,
      );
      expect(r.status, PdfImageSourceStatus.rendered);
      expect(r.ok, isTrue);
      expect(r.bytes, png);
      expect(r.pixelWidth, 400);
      expect(r.pixelHeight, 534);
      expect(r.via, 'render');
      expect(logs.length, 1);
      expect(logs.single, matches(
          RegExp(r'^RENDER page=0 rect=100\.0,100\.0,400\.0,500\.0 px=400x534 ms=\d+ ')));
      expect(inflight, isEmpty); // 键已释放
    });

    test('同键二次不重跑：第二次立刻 inFlight，renderer 只跑一次', () async {
      final Set<String> inflight = <String>{};
      int calls = 0;
      final Completer<Uint8List?> gate = Completer<Uint8List?>();
      final Future<PdfImageSourceResult> first = resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async {
          calls++;
          return gate.future;
        },
      );
      // first 还没 await：此刻键必须在途（同步段已占位）。
      await Future<void>.microtask(() {});
      expect(inflight.contains('slot0#0#3'), isTrue);
      final PdfImageSourceResult second = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async {
          calls++;
          return png;
        },
      );
      expect(second.status, PdfImageSourceStatus.inFlight);
      expect(second.ok, isFalse);
      expect(calls, 1);
      gate.complete(png);
      final PdfImageSourceResult r = await first;
      expect(r.status, PdfImageSourceStatus.rendered);
      expect(inflight, isEmpty);
      // 释放后同键可以重跑。
      final PdfImageSourceResult again = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async {
          calls++;
          return png;
        },
      );
      expect(again.status, PdfImageSourceStatus.rendered);
      expect(calls, 2);
    });

    test('渲染抛异常 → 回退 sourceBytes：fallback=bytes', () async {
      final Set<String> inflight = <String>{};
      final List<String> logs = <String>[];
      final PdfImageSourceResult r = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async => throw StateError('boom'),
        logs: logs,
      );
      expect(r.status, PdfImageSourceStatus.fallbackBytes);
      expect(r.ok, isTrue);
      expect(r.bytes, bmp);
      expect(r.via, 'bytes');
      expect(r.pixelWidth, 400); // 回退路：尺寸用对象 metadata
      expect(logs.single, contains('RENDER-FAIL'));
      expect(logs.single, contains('fallback=bytes'));
      expect(logs.single, contains('throw'));
      expect(inflight, isEmpty);
    });

    test('渲染返回空 → 回退；两条都失败 → failed 且 fallback=none', () async {
      final Set<String> inflight = <String>{};
      final List<String> logs = <String>[];
      // 渲染空 + 有字节 → bytes
      final PdfImageSourceResult fb = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async => Uint8List(0),
        logs: logs,
      );
      expect(fb.status, PdfImageSourceStatus.fallbackBytes);
      expect(logs.single, contains('fallback=bytes'));
      // 渲染 null + 无字节 → failed
      final List<String> logs2 = <String>[];
      final PdfImageSourceResult bad = await resolve(
        inFlight: inflight,
        pic: _pic(bytes: null),
        renderer: (String p, PdfRenderPlan plan) async => null,
        logs: logs2,
      );
      expect(bad.status, PdfImageSourceStatus.failed);
      expect(bad.ok, isFalse);
      expect(bad.bytes, isNull);
      expect(logs2.single, contains('RENDER-FAIL'));
      expect(logs2.single, contains('fallback=none'));
      expect(inflight, isEmpty);
    });

    test('像素尺寸未知（no-plan）→ 直接走回退分叉，renderer 一次都不跑', () async {
      final Set<String> inflight = <String>{};
      final List<String> logs = <String>[];
      int calls = 0;
      final PdfImageSourceResult r = await resolve(
        inFlight: inflight,
        pic: _pic(px: 0, py: 0, bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async {
          calls++;
          return png;
        },
        logs: logs,
      );
      expect(calls, 0);
      // px=0 时字节通道也开不了窗（查看器没有尺寸就摆不了舞台 = 旧 OPEN-SKIP），
      // 所以 no-plan + 无像素 ⟹ 直接 failed；no-plan 但像素已知才回退 bytes。
      expect(r.status, PdfImageSourceStatus.failed);
      expect(logs.single, contains('no-plan'));
      expect(logs.single, contains('fallback=none'));
      // 像素尺寸已知但字节没有：failed（fallback=none）。
      final List<String> logs3 = <String>[];
      final PdfImageSourceResult r3 = await resolve(
        inFlight: <String>{},
        pic: _pic(px: 0, py: 0, bytes: null),
        renderer: (String p, PdfRenderPlan plan) async => png,
        logs: logs3,
      );
      expect(r3.status, PdfImageSourceStatus.failed);
      expect(logs3.single, contains('fallback=none'));
      // no-plan（rect 越界）但像素与字节都已知：回退 bytes。
      final List<String> logs4 = <String>[];
      final PdfImageSourceResult r4 = await resolve(
        inFlight: <String>{},
        pic: _pic(rect: const Rect.fromLTWH(700, 0, 800, 100), bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async => png,
        logs: logs4,
        key: 'slot0#9#3',
        pageIndex: 9,
      );
      expect(r4.status, PdfImageSourceStatus.fallbackBytes);
      expect(r4.bytes, bmp);
      expect(logs4.single, contains('no-plan'));
      expect(logs4.single, contains('fallback=bytes'));
    });

    test('键隔离：同页另一张插图（objIndex 不同）照常渲染', () async {
      final Set<String> inflight = <String>{};
      final Completer<Uint8List?> gate = Completer<Uint8List?>();
      final Future<PdfImageSourceResult> first = resolve(
        inFlight: inflight,
        pic: _pic(bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) => gate.future,
        key: 'slot0#0#3',
      );
      await Future<void>.microtask(() {});
      final PdfImageSourceResult other = await resolve(
        inFlight: inflight,
        pic: _pic(index: 7, bytes: bmp),
        renderer: (String p, PdfRenderPlan plan) async => png,
        key: 'slot0#0#7',
      );
      expect(other.status, PdfImageSourceStatus.rendered);
      gate.complete(png);
      expect((await first).status, PdfImageSourceStatus.rendered);
    });
  });
}
