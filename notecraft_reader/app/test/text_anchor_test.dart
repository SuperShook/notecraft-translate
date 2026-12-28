import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/text_anchor.dart';

/// 造一页的行表：每行是 itemIndex 的一个字符区间。
List<PagedLineBox> _page({
  required int itemIndex,
  required int start,
  required int end,
  required double top,
}) =>
    <PagedLineBox>[
      PagedLineBox(
        itemIndex: itemIndex,
        start: start,
        end: end,
        box: Rect.fromLTWH(0, top, 300, 20),
      ),
    ];

void main() {
  group('文字锚点 → 当前排版的 (页, 纸内 Y)', () {
    test('同一页里直接命中', () {
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 0, itemIndex: 1, charOffset: 5),
        pageCount: 10,
        linesAt: (int p) => p == 3
            ? _page(itemIndex: 1, start: 0, end: 20, top: 40)
            : <PagedLineBox>[],
        hintPage: 3,
      );
      expect(h, isNotNull);
      expect(h!.page, 3);
      expect(h.paperY, 40);
    });

    test('**重排后位置变了也能找回**：旧页 3 → 新页 7', () {
      // 模拟换字号：同一段文字从第 3 页跑到第 7 页
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 3, itemIndex: 1, charOffset: 5),
        pageCount: 20,
        linesAt: (int p) => p == 7
            ? _page(itemIndex: 1, start: 0, end: 20, top: 55)
            : <PagedLineBox>[],
        hintPage: 3, // 从旧页号起找
        maxScan: 20,
      );
      expect(h!.page, 7, reason: '必须按文字重新定位，不是按页号比例');
      expect(h.paperY, 55);
    });

    test('从 hint 向两边扩：目标在 hint 前面也能找到', () {
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 10, itemIndex: 2, charOffset: 0),
        pageCount: 30,
        linesAt: (int p) => p == 6
            ? _page(itemIndex: 2, start: 0, end: 9, top: 12)
            : <PagedLineBox>[],
        hintPage: 10,
        maxScan: 30,
      );
      expect(h!.page, 6);
    });

    test('字符落在行尾（== end）仍算这一行', () {
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 0, itemIndex: 0, charOffset: 20),
        pageCount: 1,
        linesAt: (int p) => _page(itemIndex: 0, start: 0, end: 20, top: 8),
      );
      expect(h, isNotNull);
      expect(h!.paperY, 8);
    });

    test('itemIndex 不匹配就不认（同一字符下标、不同块）', () {
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 0, itemIndex: 9, charOffset: 5),
        pageCount: 5,
        linesAt: (int p) => _page(itemIndex: 1, start: 0, end: 20, top: 8),
        maxScan: 5,
      );
      expect(h, isNull);
    });

    test('扫满 maxScan 还没找到 → null（调用方退回按页号落位）', () {
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 0, itemIndex: 1, charOffset: 5),
        pageCount: 500,
        linesAt: (int p) => <PagedLineBox>[],
        maxScan: 10,
      );
      expect(h, isNull);
    });

    test('空书 / 非法 hint 不崩', () {
      expect(
          resolveTextAnchor(
            anchor: const PagedTextHit(page: 0, itemIndex: 0, charOffset: 0),
            pageCount: 0,
            linesAt: (int p) => null,
          ),
          isNull);
      final TextAnchorHit? h = resolveTextAnchor(
        anchor: const PagedTextHit(page: 0, itemIndex: 0, charOffset: 0),
        pageCount: 3,
        linesAt: (int p) => _page(itemIndex: 0, start: 0, end: 5, top: 3),
        hintPage: 999, // 越界 hint 应被夹回
      );
      expect(h, isNotNull);
    });
  });
}
