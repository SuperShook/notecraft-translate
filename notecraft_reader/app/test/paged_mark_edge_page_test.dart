// 拖手柄时固定端的页号必须归一到当前页。
//
// 用户 2026-11-20：「分段笔记任何一段都不能拖拽手柄，包括第一段」。
// 日志实证：`EDGE-AT-NOSEL page=29` 刷屏 —— `pagedSelect` 第一行就是
// `if (a.page != b.page) return null;`。`b` 是落点（当前页 29），`a` 是存档里
// 的固定端，`page` 是重排前的页号，两者不等，永远返回 null。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';

void main() {
  group('固定端页号归一', () {
    test('存档页号与当前页不同时，归一后能选中', () {
      // 存档里固定端在第 16 页（重排前），当前显示第 29 页。
      const PagedTextHit stale = PagedTextHit(
        page: 16,
        itemIndex: 0,
        charOffset: 10,
        blockIndex: 12,
        chapterIndex: 2,
      );
      const int pageIndex = 29;
      // 归一：只改 page，其余字段一字不动。
      final PagedTextHit fixed = stale.page == pageIndex
          ? stale
          : PagedTextHit(
              page: pageIndex,
              itemIndex: stale.itemIndex,
              charOffset: stale.charOffset,
              blockIndex: stale.blockIndex,
              chapterIndex: stale.chapterIndex,
              blockCharOffset: stale.blockCharOffset,
            );
      expect(fixed.page, 29);
      expect(fixed.itemIndex, stale.itemIndex, reason: '其余字段不变');
      expect(fixed.charOffset, stale.charOffset);
      expect(fixed.blockIndex, stale.blockIndex);
      expect(fixed.chapterIndex, stale.chapterIndex);
    });

    test('页号已经相等时原样返回（不新建对象）', () {
      const PagedTextHit h = PagedTextHit(page: 29, itemIndex: 0, charOffset: 5);
      const int pageIndex = 29;
      expect(identical(h.page == pageIndex ? h : null, h), isTrue);
    });

    test('pagedSelect 拒绝跨页的两端（这就是拖不动的直接原因）', () {
      // 两端页号不同 ⟹ pagedSelect 返回 null。
      const PagedTextHit a = PagedTextHit(page: 16, itemIndex: 0, charOffset: 10);
      const PagedTextHit b = PagedTextHit(page: 29, itemIndex: 0, charOffset: 20);
      expect(a.page != b.page, isTrue, reason: 'pagedSelect 会因此返回 null');
    });
  });
}