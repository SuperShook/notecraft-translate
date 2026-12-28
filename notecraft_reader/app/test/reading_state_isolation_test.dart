import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

/// C 项验收（用户 2026-11-15）：4 种视图档下，"每格每栏各自一条位置、互不串"。
///
/// 这里钉的是**状态层契约**（真机点击由日志 STATE-MISMATCH 兜底）：
/// 槽 = 格×2 + 栏，四槽各自独立；换档（单页/双页/拆分/双书）只改哪几个槽
/// 在用，不改"槽与槽之间互相写"。
void main() {
  group('四槽隔离：换档不串页', () {
    test('单页档只用槽 0；双页档用 0/1；拆分用 0 与 2', () {
      // 单页：槽 0 记第 7 页
      BookReadingState s =
          BookReadingState.empty.withSlot(0, const ReadingState(page: 7));
      // 双页档：槽 1 记第 8 页（同一本书的右栏）
      s = s.withSlot(1, const ReadingState(page: 8));
      expect(s.slot(0).page, 7);
      expect(s.slot(1).page, 8);

      // 拆分档：第二格（槽 2）独立从第 40 页起 —— 不得影响槽 0/1
      s = s.withSlot(2, const ReadingState(page: 40));
      expect(s.slot(0).page, 7);
      expect(s.slot(1).page, 8);
      expect(s.slot(2).page, 40);
    });

    test('双书两格读不同的书：槽 0 与槽 2 各自成立', () {
      final BookReadingState bookA = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 3, anchorY: 100));
      final BookReadingState bookB = BookReadingState.empty
          .withSlot(2, const ReadingState(page: 90, anchorY: 700));

      // 两本书各一条记录，互不影响
      expect(bookA.slot(0).page, 3);
      expect(bookA.slot(2).page, 0, reason: 'A 的槽 2 没写过 = 整页起步');
      expect(bookB.slot(2).page, 90);
      expect(bookB.slot(0).page, 0);
    });

    test('同一本书同时出现在两格：位置各自独立（左第 2 页、右第 40 页）', () {
      final BookReadingState same = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 1))
          .withSlot(2, const ReadingState(page: 39));
      expect(same.slot(0).page, 1);
      expect(same.slot(2).page, 39);
      expect(same.slot(0), isNot(same.slot(2)));
    });

    test('缩放也按槽独立：一格放大不带动另一格', () {
      final BookReadingState s = BookReadingState.empty
          .withSlot(0, const ReadingState(zoom: 1.5, followsFit: false))
          .withSlot(2, const ReadingState(zoom: 0.8, followsFit: true));
      expect(s.slot(0).zoom, 1.5);
      expect(s.slot(2).zoom, 0.8);
      expect(s.slot(0).followsFit, isFalse);
      expect(s.slot(2).followsFit, isTrue);
    });

    test('换档往返（单页→双页→拆分→单页）后原点仍在原处', () {
      BookReadingState s =
          BookReadingState.empty.withSlot(0, const ReadingState(page: 12));
      // 双页
      s = s.withSlot(1, const ReadingState(page: 13));
      // 拆分（第二格）
      s = s.withSlot(2, const ReadingState(page: 50));
      // 回单页：只读槽 0
      expect(s.slot(0).page, 12, reason: '换档不许改动槽 0');
    });

    test('页面越界由调用方按书夹取；状态层只保证不串', () {
      // 状态层不负责夹到某本书的页数（那是 _pageAt 调用方的事），
      // 但必须保证写入的槽就是读出的槽。
      final BookReadingState s = BookReadingState.empty
          .withSlot(3, const ReadingState(page: 999));
      expect(s.slot(3).page, 999);
      expect(s.slot(0).page, 0);
    });

    test('锚点不跨槽：槽 0 的页内 Y 不会被槽 2 读到', () {
      final BookReadingState s =
          BookReadingState.empty.withSlot(0, const ReadingState(anchorY: 123));
      expect(s.slot(0).anchorY, 123);
      expect(s.slot(2).anchorY, isNull);
    });

    test('PDF 的 docAnchor 与 EPUB 的 anchorY 不互相覆盖', () {
      final BookReadingState s = BookReadingState.empty
          .withSlot(0, const ReadingState(anchorY: 50))
          .withSlot(2, const ReadingState(docAnchor: Offset(7, 9)));
      expect(s.slot(0).anchorY, 50);
      expect(s.slot(0).docAnchor, isNull);
      expect(s.slot(2).docAnchor, const Offset(7, 9));
      expect(s.slot(2).anchorY, isNull);
    });
  });
}
