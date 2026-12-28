// PDF 页内图片「双击看原图」的整条判据（屏幕点 → 页 → 图 → 开不开窗）。
//
// 宿主 hybrid_main 的 _pdfImageTap / _pdfImageOpenAt 就是这两步：
//   globalToDocument → pdfImageTapTargetOf(pageLayouts) → pdfImageAtPointOf
//   → pdfImageTapVerdict
// 所以这里不启 pdfium、不起 widget 也能钉住四条会真出错的行为：
//   ① 第一击不开窗（第二击才开）—— 单击的选区/截图行为一个字节都不受影响。
//   ② 点在图片外不开窗，且这一击**不算被吞掉**（miss 与 open 必须分得开）。
//   ③ 嵌套图（整页底图 + 页内插图）取最内层那张。
//   ④ 扫描页（整页一张图）任意点都命中。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/pdf_image_objects.dart';
import 'package:notecraft/reader/pdf_image_probe.dart';
import 'package:pdfrx/pdfrx.dart';

/// A4 版心（pt）。
const Rect _page0 = Rect.fromLTWH(0, 0, 595, 842);
const Rect _page1 = Rect.fromLTWH(0, 900, 595, 842);

/// 宿主那两步的等价写法：文档点 → 命中页/页内点 → 命中图 → 判据。
PdfImageTapVerdict _verdictAt(
  Offset documentPoint, {
  required List<Rect> layout,
  required List<PdfImageObject> images,
  required bool secondTap,
}) {
  final PdfImageTapTarget? target = pdfImageTapTargetOf(documentPoint, layout);
  final PdfImageObject? hit =
      target == null ? null : pdfImageHitAt(images, target.paperPoint);
  return pdfImageTapVerdict(secondTap: secondTap, hit: hit);
}

void main() {
  group('pdfImageTapVerdict', () {
    test('① 第一击一律放行，命中也不开窗', () {
      const PdfImageObject pic =
          PdfImageObject(left: 0, top: 0, right: 10, bottom: 10, index: 0);
      expect(pdfImageTapVerdict(secondTap: false, hit: null),
          PdfImageTapVerdict.firstTap);
      expect(pdfImageTapVerdict(secondTap: false, hit: pic),
          PdfImageTapVerdict.firstTap);
    });

    test('① 第二击命中才 open', () {
      const PdfImageObject pic =
          PdfImageObject(left: 0, top: 0, right: 10, bottom: 10, index: 0);
      expect(pdfImageTapVerdict(secondTap: true, hit: pic),
          PdfImageTapVerdict.open);
    });

    test('② 第二击落空是 miss（不是 open，也不并成 firstTap）', () {
      expect(pdfImageTapVerdict(secondTap: true, hit: null),
          PdfImageTapVerdict.miss);
    });
  });

  group('pdfImageTapTargetOf', () {
    test('落在页内：页号 + 页内点（只平移，不缩放）', () {
      final PdfImageTapTarget? t =
          pdfImageTapTargetOf(const Offset(100, 950), const [_page0, _page1]);
      expect(t, isNotNull);
      expect(t!.pageIndex, 1);
      expect(t.paperPoint, const Offset(100, 50)); // 950 - 900
      expect(t.pageRect, _page1);
    });

    test('落在页间距/页外：null（说明这一下没点到任何一页）', () {
      // y 在 842..900 之间是页间距。
      expect(pdfImageTapTargetOf(const Offset(100, 870), const [_page0, _page1]),
          isNull);
      expect(pdfImageTapTargetOf(const Offset(-5, 10), const [_page0]), isNull);
      expect(pdfImageTapTargetOf(const Offset(100, 10), const []), isNull);
    });

    test('离屏哨兵（1×1）不参与命中', () {
      // 一屏/跨页档把它们摆到屏幕外并给 1×1 的哨兵矩形，若参与命中会抢走整屏。
      const Rect off = Rect.fromLTWH(-1000000, -1000000, 1, 1);
      final PdfImageTapTarget? t =
          pdfImageTapTargetOf(const Offset(10, 10), const [off, _page0]);
      expect(t, isNotNull);
      expect(t!.pageIndex, 1);
    });
  });

  group('双击链路', () {
    const PdfImageObject pic =
        PdfImageObject(left: 100, top: 100, right: 300, bottom: 400, index: 0);

    test('① 同一点：第一击不开窗、第二击才开', () {
      const Offset doc = Offset(200, 250);
      expect(_verdictAt(doc, layout: const [_page0], images: const [pic], secondTap: false),
          PdfImageTapVerdict.firstTap);
      expect(_verdictAt(doc, layout: const [_page0], images: const [pic], secondTap: true),
          PdfImageTapVerdict.open);
    });

    test('② 点在图片外：miss（宿主据此把这一击补派发回截图层）', () {
      // 页内但在图外。
      expect(
          _verdictAt(const Offset(500, 700),
              layout: const [_page0], images: const [pic], secondTap: true),
          PdfImageTapVerdict.miss);
      // 页外（页间距）。
      expect(
          _verdictAt(const Offset(100, 870),
              layout: const [_page0, _page1], images: const [pic], secondTap: true),
          PdfImageTapVerdict.miss);
    });

    test('③ 嵌套图取最内层，且 SMask 重复条目不抢命中', () {
      const PdfImageObject base =
          PdfImageObject(left: 0, top: 0, right: 595, bottom: 842, index: 0);
      final Uint8List innerBytes = Uint8List.fromList(const [66, 77, 0, 0]);
      final PdfImageObject inner = PdfImageObject(
        left: 10, top: 20, right: 60, bottom: 80, index: 1,
        pixelWidth: 400, pixelHeight: 600, sourceBytes: innerBytes,
      );
      // image + SMask：rect 与真图完全相同，但没有字节（像素也为 0）。
      const PdfImageObject smask =
          PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 2);
      final List<PdfImageObject> images =
          pdfImageObjectsDedup(<PdfImageObject>[base, inner, smask]);
      expect(images.length, 2); // 两条同 rect 的合并成一条
      final PdfImageObject? hit = pdfImageHitAt(images, const Offset(30, 40));
      expect(hit, isNotNull);
      expect(hit!.index, 1);
      expect(hit.sourceBytes, isNotNull);
      expect(hit.pixelWidth, 400);
      expect(_verdictAt(const Offset(30, 40),
              layout: const [_page0], images: images, secondTap: true),
          PdfImageTapVerdict.open);
      // 图外的整页底图仍然命中（扫描页那种情形，只是更外层）。
      expect(pdfImageHitAt(images, const Offset(400, 700))?.index, 0);
    });

    test('④ 扫描页：整页一张图，任意点都命中', () {
      const PdfImageObject scan =
          PdfImageObject(left: 0, top: 0, right: 595, bottom: 842, index: 0);
      for (final Offset doc in const [
        Offset(0, 0),
        Offset(595, 842),
        Offset(297.5, 421), // 中心
        Offset(0.5, 0.5),
        Offset(594, 1),
        Offset(1, 841),
      ]) {
        expect(
            _verdictAt(doc,
                layout: const [_page0], images: const [scan], secondTap: true),
            PdfImageTapVerdict.open,
            reason: 'doc=$doc');
      }
    });
  });

  // 真书闭环：pdfium 报的 rect 与宿主那两步换算是否咬合。纯函数测试只能证明
  // 「给定 rect 时判据对」，这条证明「rect 与页坐标是同一把尺」—— 差一点（比如
  // 忘了翻 y 轴）这里就命中不到。
  test('真书：页内图片中心点 → 命中 → open（pdfium 实测）', () async {
    const List<String> books = <String>[
      'assets/books/real-countries.pdf',
      'assets/books/sample-long.pdf',
    ];
    final String path = books.firstWhere(
      (String p) => File(p).existsSync(),
      orElse: () => '',
    );
    if (path.isEmpty) return; // 样书不在就不算失败
    final PdfDocument document = await PdfDocument.openFile(path);
    try {
      final PdfPage page = document.pages.first;
      final List<PdfImageObject> images = await pdfPageImageObjectsOf(page);
      if (images.isEmpty) return; // 这一页没有图：不是本次要证明的事
      // 单页铺满页面时，文档点 = 页内点（左侧/上侧都从 0 起）。
      final Rect layoutRect = Rect.fromLTWH(0, 0, page.width, page.height);
      var checked = 0;
      for (final PdfImageObject pic in images) {
        final Offset paper = pic.rect.center;
        final PdfImageTapTarget? target =
            pdfImageTapTargetOf(layoutRect.topLeft + paper, <Rect>[layoutRect]);
        expect(target, isNotNull);
        expect(target!.pageIndex, 0);
        expect(target.paperPoint, paper);
        final PdfImageObject? hit = pdfImageHitAt(images, target.paperPoint);
        expect(hit, isNotNull, reason: 'pic=$pic');
        expect(pdfImageTapVerdict(secondTap: true, hit: hit),
            PdfImageTapVerdict.open);
        checked++;
        if (checked >= 3) break;
      }
      expect(checked, greaterThan(0));
    } finally {
      await document.dispose();
    }
  });
}
