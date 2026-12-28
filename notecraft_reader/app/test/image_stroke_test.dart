// ImageElement（插入图片的落盘单元）单测：编解码 round-trip、坏数据、
// fromFile 的 1/4 面积规则、构造校验。
//
// 全部是纯数据断言 —— 不建控件、不跑渲染、不碰磁盘。
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';

const Size _a4 = Size(595, 842);

/// 测试用的相对路径，只写一次：字面量抄两遍会各自漂（这次就漂了 / vs -）。
const String _rel = 'images/note-01.png';

ImageElement element({
  int pane = 1,
  int page = 3,
  String bookKey = 'book-a',
  Rect rect = const Rect.fromLTWH(10, 20, 100, 50),
  String relPath = _rel,
  Size px = const Size(300, 200),
}) =>
    ImageElement(
      pane: pane,
      page: page,
      bookKey: bookKey,
      rect: rect,
      relPath: relPath,
      px: px,
    );

void main() {
  group('round-trip', () {
    test('逐字段相等（rect 走 0.01pt 量化，值本身是刻度整数 ⟹ 精确）', () {
      final ImageElement e = element(
        pane: 2,
        page: 7,
        bookKey: 'bk',
        rect: const Rect.fromLTWH(12.34, 56.78, 90.12, 34.56),
        relPath: _rel,
        px: const Size(1024, 768),
      );
      final ImageElement? back = decodeImageElement(
        encodeImageElement(e),
        page: 7,
        bookKey: 'bk',
        pane: 2,
      );
      expect(back, isNotNull);
      expect(back, equals(e));
      expect(back!.pane, e.pane);
      expect(back.page, e.page);
      expect(back.bookKey, e.bookKey);
      expect(back.relPath, e.relPath);
      expect(back.rect, e.rect);
      expect(back.px, e.px);
    });

    test('编码格式：短键 map + 顶层版本号（照 InkCodec 的风格）', () {
      final Map<String, Object?> json = encodeImageElement(element());
      expect(json['v'], kImageElementFormatVersion);
      expect(json['pn'], 1);
      expect(json['pg'], 3);
      expect(json['bk'], 'book-a');
      expect(json['rp'], _rel);
      // rect 是 ×100 的整数四元组；px 是原始整数像素、不乘刻度。
      expect(json['r'], <int>[1000, 2000, 10000, 5000]);
      expect(json['px'], <int>[300, 200]);
    });

    test('量化截断：亚 0.01pt 的部分被抹平，不是保真往返', () {
      // 1/3 pt = 0.3333… ⟹ ×100 = 33.33 ⟹ round 33 ⟹ 读回来 0.33。
      final ImageElement e =
          element(rect: const Rect.fromLTWH(1 / 3, 0, 2 / 3, 1));
      final ImageElement? back = decodeImageElement(
        encodeImageElement(e),
        page: 3,
        bookKey: 'book-a',
        pane: 1,
      );
      expect(back, isNotNull);
      expect(back!.rect.left, closeTo(0.33, 1e-12));
      expect(back.rect.width, closeTo(0.67, 1e-12));
      expect(back.rect, isNot(e.rect));
    });

    test('经 jsonEncode/jsonDecode 也能往返（存档真实载体是 JSON 字符串）', () {
      final ImageElement e = element();
      final Object? raw = jsonRoundTrip(encodeImageElement(e));
      final ImageElement? back = decodeImageElement(
        raw,
        page: 3,
        bookKey: 'book-a',
        pane: 1,
      );
      expect(back, e);
    });
  });

  group('坏数据一律 null，不抛', () {
    final Map<String, Object?> good = encodeImageElement(element());

    Map<String, Object?> mutated(void Function(Map<String, Object?> m) edit) {
      final Map<String, Object?> copy = <String, Object?>{...good};
      edit(copy);
      return copy;
    }

    test('版本号不对 / 缺失', () {
      expect(
          decodeImageElement(mutated((m) => m['v'] = 99),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m.remove('v')),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('截断：rect 元组只剩 3 项 / px 只剩 1 项', () {
      expect(
          decodeImageElement(mutated((m) => m['r'] = <int>[1, 2, 3]),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['px'] = <int>[10]),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('类型错：pn 是字符串 / rp 是数字 / r 是 map', () {
      expect(
          decodeImageElement(mutated((m) => m['pn'] = '1'),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['rp'] = 123),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['r'] = <String, Object?>{}),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('空路径 / 含控制字符的路径', () {
      expect(
          decodeImageElement(mutated((m) => m['rp'] = ''),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['rp'] = 'a\nb.png'),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('零宽 rect / 负宽高 / NaN 坐标', () {
      expect(
          decodeImageElement(mutated((m) => m['r'] = <int>[0, 0, 0, 100]),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['r'] = <int>[0, 0, -100, 100]),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(
              mutated((m) => m['r'] = <Object>[double.nan, 0, 100, 100]),
              page: 3,
              bookKey: 'b',
              pane: 1),
          isNull);
    });

    test('pane=0 / page=-1 这类越界身份', () {
      expect(
          decodeImageElement(mutated((m) => m['pn'] = 0),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
      expect(
          decodeImageElement(mutated((m) => m['pg'] = -1),
              page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('根本不是 map', () {
      expect(decodeImageElement(null, page: 3, bookKey: 'b', pane: 1), isNull);
      expect(decodeImageElement(<int>[1, 2], page: 3, bookKey: 'b', pane: 1),
          isNull);
    });

    test('身份以参数为权威：map 里的 pg/pn 与参数不同也不影响构造', () {
      final Map<String, Object?> m = mutated((c) {
        c['pg'] = 99;
        c['pn'] = 5;
      });
      final ImageElement? back =
          decodeImageElement(m, page: 3, bookKey: 'real', pane: 1);
      expect(back, isNotNull);
      expect(back!.page, 3);
      expect(back.pane, 1);
      expect(back.bookKey, 'real');
    });
  });

  group('fromFile 把 1/4 规则钉在类型层', () {
    test('3000x2000 落 A4 ⟹ 面积恰为页面面积的 1/4', () {
      final ImageElement e = ImageElement.fromFile(
        pane: 1,
        page: 0,
        bookKey: 'b',
        imgPx: const Size(3000, 2000),
        pagePt: _a4,
        offset: const Offset(20, 40),
        relPath: _rel,
      );
      const double maxArea = 595 * 842 * 0.25;
      expect(e.rect.width * e.rect.height, closeTo(maxArea, 1e-6));
      // 左上角就是落点。
      expect(e.rect.left, 20);
      expect(e.rect.top, 40);
      // 宽高比保持（3000:2000 = 3:2）。
      expect(e.rect.width / e.rect.height, closeTo(1.5, 1e-9));
      // px 保留原像素，不是缩放后的 pt。
      expect(e.px, const Size(3000, 2000));
    });

    test('100x80 ⟹ 75x60 原尺寸（96dpi px→pt，绝不放大）', () {
      final ImageElement e = ImageElement.fromFile(
        pane: 1,
        page: 0,
        bookKey: 'b',
        imgPx: const Size(100, 80),
        pagePt: _a4,
        offset: Offset.zero,
        relPath: _rel,
      );
      expect(e.rect.width, 75);
      expect(e.rect.height, 60);
      expect(e.rect, const Rect.fromLTWH(0, 0, 75, 60));
    });

    test('非法输入（0 宽像素）抛，而不是悄悄造个空元素', () {
      expect(
          () => ImageElement.fromFile(
                pane: 1,
                page: 0,
                bookKey: 'b',
                imgPx: const Size(0, 100),
                pagePt: _a4,
                offset: Offset.zero,
                relPath: _rel,
              ),
          throwsA(isA<ArgumentError>()));
    });
  });

  group('构造校验', () {
    test('pane=0 抛 ArgumentError', () {
      expect(() => element(pane: 0), throwsA(isA<ArgumentError>()));
    });

    test('空 relPath 抛', () {
      expect(() => element(relPath: ''), throwsA(isA<ArgumentError>()));
    });

    test('负页号 / 零宽 rect / 零像素 抛', () {
      expect(() => element(page: -1), throwsA(isA<ArgumentError>()));
      expect(
          () => element(rect: const Rect.fromLTWH(0, 0, 0, 10)),
          throwsA(isA<ArgumentError>()));
      expect(() => element(px: const Size(0, 10)),
          throwsA(isA<ArgumentError>()));
    });

    test('非有限 rect 抛', () {
      expect(
          () => element(
              rect: const Rect.fromLTWH(double.infinity, 0, 10, 10)),
          throwsA(isA<ArgumentError>()));
    });
  });
}

/// 真存档载体那一圈：map → JSON 字符串 → map。
Object? jsonRoundTrip(Map<String, Object?> m) => jsonDecode(jsonEncode(m));
