// 解码宽度选择 + 解码池 LRU 的回归测试。
//
// 两条不能松的口子：
//   1. 桶永远不超原图 —— 桶比原图宽就按原图宽解（放大解码只会更糊更占内存）。
//   2. 池的上限是**张数与字节双上限**，淘汰只按 LRU —— 没有第二条判据。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_image_provider.dart';

Future<ui.Image> _solid(int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  return rec.endRecording().toImage(w, h);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decodeWidthFor 桶', () {
    test('按 256 取整并留 extra 余量', () {
      // 500 * 1.25 = 625 -> 768
      expect(
        decodeWidthFor(displayWidthPx: 500, dpr: 1.0, nativeWidth: 4000),
        768,
      );
      // 正好 256 的整数倍不再多要一档
      expect(
        decodeWidthFor(displayWidthPx: 204.8, dpr: 1.0, nativeWidth: 4000),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 1.0, nativeWidth: 4000),
        256,
      );
    });

    test('dpr 参与计算', () {
      expect(
        decodeWidthFor(displayWidthPx: 500, dpr: 1.0, nativeWidth: 8000),
        768,
      );
      expect(
        decodeWidthFor(displayWidthPx: 500, dpr: 2.0, nativeWidth: 8000),
        1280,
      );
    });

    test('extra 可变', () {
      expect(
        decodeWidthFor(
          displayWidthPx: 500,
          dpr: 1.0,
          nativeWidth: 8000,
          extra: 1.0,
        ),
        512,
      );
      expect(
        decodeWidthFor(
          displayWidthPx: 500,
          dpr: 1.0,
          nativeWidth: 8000,
          extra: 1.25,
        ),
        768,
      );
    });

    test('不超原图：桶比原图宽就按原图宽', () {
      // 桶 256 比原图 300 窄：按桶解（不放大到原图，262 与 300 的差别肉眼不可见）
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 1.0, nativeWidth: 300),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 1.0, nativeWidth: 200),
        200,
      );
      expect(
        decodeWidthFor(displayWidthPx: 400, dpr: 2.0, nativeWidth: 200),
        200,
      );
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 1.0, nativeWidth: 100),
        100,
      );
    });

    test('上限 4096', () {
      expect(
        decodeWidthFor(displayWidthPx: 5000, dpr: 2.0, nativeWidth: 8000),
        4096,
      );
      expect(
        decodeWidthFor(
          displayWidthPx: 4096,
          dpr: 1.0,
          nativeWidth: 8000,
          extra: 1.0,
        ),
        4096,
      );
      expect(
        decodeWidthFor(displayWidthPx: 3000, dpr: 1.0, nativeWidth: 8000),
        3840,
      );
    });

    test('退化输入落到 256 档', () {
      expect(
        decodeWidthFor(displayWidthPx: 0, dpr: 1.0, nativeWidth: 4000),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: -10, dpr: 1.0, nativeWidth: 4000),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 0, nativeWidth: 4000),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: double.nan, dpr: 1.0, nativeWidth: 4000),
        256,
      );
      expect(
        decodeWidthFor(displayWidthPx: 100, dpr: 1.0, nativeWidth: 0),
        256,
      );
    });
  });

  group('EpubDecodePool LRU', () {
    test('张数上限：最久未用先出', () async {
      final EpubDecodePool pool = EpubDecodePool(maxEntries: 2);
      final ui.Image a = await _solid(4, 4);
      final ui.Image b = await _solid(4, 4);
      final ui.Image c = await _solid(4, 4);
      expect(
        pool.adopt(epoch: 1, bucket: 256, path: 'a.png', image: a),
        same(a),
      );
      expect(
        pool.adopt(epoch: 1, bucket: 256, path: 'b.png', image: b),
        same(b),
      );
      // 触达 a → b 变成最久未用
      expect(pool.peek(epoch: 1, bucket: 256, path: 'a.png'), same(a));
      pool.adopt(epoch: 1, bucket: 256, path: 'c.png', image: c);
      expect(pool.entryCount, 2);
      expect(pool.peek(epoch: 1, bucket: 256, path: 'b.png'), isNull);
      expect(pool.peek(epoch: 1, bucket: 256, path: 'a.png'), same(a));
      expect(pool.peek(epoch: 1, bucket: 256, path: 'c.png'), same(c));
      expect(pool.evictions, 1);
      expect(pool.lastEvicted, contains('b.png'));
      pool.clear();
      expect(pool.entryCount, 0);
      expect(pool.byteCount, 0);
    });

    test('字节上限：超了就淘汰，但至少留一张', () async {
      // 4x4x4 = 64 字节/张
      final EpubDecodePool pool = EpubDecodePool(maxEntries: 99, maxBytes: 100);
      final ui.Image a = await _solid(4, 4);
      final ui.Image b = await _solid(4, 4);
      pool.adopt(epoch: 1, bucket: 256, path: 'a.png', image: a);
      expect(pool.entryCount, 1);
      expect(pool.byteCount, 64);
      pool.adopt(epoch: 1, bucket: 256, path: 'b.png', image: b);
      // 128 > 100 → 淘汰 a，只留 b
      expect(pool.entryCount, 1);
      expect(pool.peek(epoch: 1, bucket: 256, path: 'a.png'), isNull);
      expect(pool.peek(epoch: 1, bucket: 256, path: 'b.png'), same(b));
      pool.clear();
    });

    test('默认预算保持48张/64MiB；显式字节预算下真位图按LRU淘汰，16MiB单图正常保留', () async {
      final EpubDecodePool defaults = EpubDecodePool();
      expect(defaults.maxEntries, 48);
      expect(defaults.maxBytes, 64 * 1024 * 1024);
      final EpubDecodePool pool = EpubDecodePool(
        maxEntries: 24,
        maxBytes: 32 * 1024 * 1024,
      );
      // 8张1024×1024真位图各4MiB=32MiB；第9张超预算只淘汰最旧的。
      final List<ui.Image> images = <ui.Image>[
        for (int i = 0; i < 9; i++) await _solid(1024, 1024),
      ];
      for (int i = 0; i < images.length; i++) {
        pool.adopt(epoch: 7, bucket: 1024, path: 'p$i.jpg', image: images[i]);
      }
      expect(pool.entryCount, 8);
      expect(pool.byteCount, 32 * 1024 * 1024);
      expect(pool.peek(epoch: 7, bucket: 1024, path: 'p0.jpg'), isNull);
      expect(
        pool.peek(epoch: 7, bucket: 1024, path: 'p8.jpg'),
        same(images[8]),
      );
      expect(pool.evictions, 1);
      pool.clear();

      // 一张16MiB真位图正常收下（单张超过小预算仍至少留一张已由上一用例覆盖）。
      final ui.Image huge = await _solid(2048, 2048); // 16MiB
      pool.adopt(epoch: 8, bucket: 2048, path: 'huge.jpg', image: huge);
      expect(pool.entryCount, 1);
      expect(pool.peek(epoch: 8, bucket: 2048, path: 'huge.jpg'), same(huge));
      pool.clear();
    });

    test('同一张图不同桶各一份，peekLargest 取最宽', () async {
      final EpubDecodePool pool = EpubDecodePool();
      final ui.Image small = await _solid(256, 128);
      final ui.Image big = await _solid(1024, 512);
      pool.adopt(epoch: 2, bucket: 256, path: 'p.jpg', image: small);
      pool.adopt(epoch: 2, bucket: 1024, path: 'p.jpg', image: big);
      expect(pool.entryCount, 2);
      expect(pool.peek(epoch: 2, bucket: 256, path: 'p.jpg'), same(small));
      expect(pool.peekLargest('p.jpg'), same(big));
      // 键里带 epoch：换实例就换 key
      expect(pool.peek(epoch: 3, bucket: 1024, path: 'p.jpg'), isNull);
      pool.clear();
    });
  });
}
