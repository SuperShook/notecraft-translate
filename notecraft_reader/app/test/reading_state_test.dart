import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

void main() {
  group('ReadingState：一本书一条位置（PDF/EPUB 共用）', () {
    test('默认值 = 整页起步', () {
      const ReadingState s = ReadingState();
      expect(s.page, 0);
      expect(s.anchorY, isNull);
      expect(s.docAnchor, isNull);
      expect(s.zoom, 1.0);
      expect(s.followsFit, isTrue);
    });

    test('EPUB 用 anchorY，PDF 用 docAnchor，互不干扰', () {
      const ReadingState epub = ReadingState(page: 12, anchorY: 345.5);
      const ReadingState pdf =
          ReadingState(page: 7, docAnchor: Offset(10, 20));
      expect(epub.anchorY, 345.5);
      expect(epub.docAnchor, isNull);
      expect(pdf.docAnchor, const Offset(10, 20));
      expect(pdf.anchorY, isNull);
    });

    test('JSON 往返：EPUB 位置', () {
      const ReadingState s =
          ReadingState(page: 12, anchorY: 345.5, zoom: 1.25, followsFit: false);
      final ReadingState back = ReadingState.fromJson(s.toJson());
      expect(back, s);
    });

    test('JSON 往返：PDF 位置', () {
      const ReadingState s = ReadingState(
          page: 7, docAnchor: Offset(10.5, 20.25), zoom: 2.0, followsFit: false);
      final ReadingState back = ReadingState.fromJson(s.toJson());
      expect(back, s);
    });

    test('坏存档不抛：缺字段/类型错/负数一律退回默认', () {
      expect(ReadingState.fromJson(null).page, 0);
      expect(ReadingState.fromJson(<String, Object?>{'p': 'x'}).page, 0);
      expect(ReadingState.fromJson(<String, Object?>{'p': -5}).page, 0);
      expect(ReadingState.fromJson(<String, Object?>{'z': 0}).zoom, 1.0);
      expect(
          ReadingState.fromJson(<String, Object?>{'da': <Object?>[1]}).docAnchor,
          isNull);
    });

    test('sanitized：越界值被夹回', () {
      const ReadingState s = ReadingState(page: -3, zoom: 999, anchorY: -1);
      final ReadingState c = s.sanitized();
      expect(c.page, 0);
      expect(c.zoom, 8.0);
      expect(c.anchorY, isNull);
    });

    test('copyWith 能清空锚点（换书/回页顶）', () {
      const ReadingState s = ReadingState(page: 3, anchorY: 100);
      expect(s.copyWith(clearAnchorY: true).anchorY, isNull);
      expect(s.copyWith(page: 4).anchorY, 100);
    });

    test('相等性：同值相等，不同值不等', () {
      const ReadingState a = ReadingState(page: 1, anchorY: 2);
      const ReadingState b = ReadingState(page: 1, anchorY: 2);
      const ReadingState c = ReadingState(page: 1, anchorY: 3);
      expect(a, b);
      expect(a, isNot(c));
    });
  });

  group('BookReadingState：一本书最多 4 个槽（双书/拆分）', () {
    test('缺省槽 = 整页起步', () {
      expect(BookReadingState.empty.slot(0).page, 0);
      expect(BookReadingState.empty.slot(3).page, 0);
    });

    test('同一本书两格各持自己的位置（左第 2 页、右第 40 页）', () {
      final BookReadingState s = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 1))
          .withSlot(2, const ReadingState(page: 39));
      expect(s.slot(0).page, 1);
      expect(s.slot(2).page, 39);
      expect(s.slot(1).page, 0);
    });

    test('JSON 往返', () {
      final BookReadingState s = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 5, anchorY: 10))
          .withSlot(3, const ReadingState(page: 9, zoom: 1.5));
      final BookReadingState back = BookReadingState.fromJson(s.toJson());
      expect(back.slot(0).page, 5);
      expect(back.slot(0).anchorY, 10);
      expect(back.slot(3).page, 9);
      expect(back.slot(3).zoom, 1.5);
    });

    test('越界槽号被丢弃（不崩）', () {
      final BookReadingState s = BookReadingState.fromJson(<String, Object?>{
        '0': <String, Object?>{'p': 1},
        '9': <String, Object?>{'p': 2},
        'x': <String, Object?>{'p': 3},
      });
      expect(s.slot(0).page, 1);
      expect(s.slots.containsKey(9), isFalse);
    });
  });
}
