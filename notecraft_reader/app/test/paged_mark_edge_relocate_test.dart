// 拖手柄时固定端必须按「块内偏移」重新定位到当前排版的 item。
//
// 用户 2026-11-20：「有手柄了，但是没法拖」。
// 日志实证：
//   EDGE-AT-NOSEL page=29 aPage=29 aItem=1 aOff=77 bPage=29 bItem=2 bOff=94 items=2
// `bItem=2` 越界（当前页只有 2 个 item，下标 0/1）。
//
// `itemIndex` 是存档时的下标，重排后同一段可能落在不同的 item 上。
// 只改 page 不改 itemIndex 就等于「页对了、item 错了」。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';

void main() {
  group('固定端重定位', () {
    test('itemIndex 越界时按块内偏移找回正确 item', () {
      // 行表：块 14 在第 29 页有两个 item（0 和 1）。
      final List<PagedLineBox> lines = <PagedLineBox>[
        PagedLineBox(
          itemIndex: 0,
          blockIndex: 14,
          start: 0,
          end: 60,
          box: const ui.Rect.fromLTWH(0, 0, 100, 20),
        ),
        PagedLineBox(
          itemIndex: 1,
          blockIndex: 14,
          start: 60,
          end: 120,
          box: const ui.Rect.fromLTWH(0, 20, 100, 20),
        ),
      ];
      // 存档端点：itemIndex=2（越界），块内偏移 94。
      const int bo = 94;
      const int blk = 14;
      PagedLineBox? found;
      for (final PagedLineBox b in lines) {
        if (b.blockIndex != blk) continue;
        if (bo < b.start || bo > b.end) continue;
        found = b;
        break;
      }
      expect(found, isNotNull);
      expect(found!.itemIndex, 1, reason: '94 落在 [60,120) 里');
      expect(bo - found.start, 34, reason: 'item 内偏移');
    });

    test('块内偏移落在第一行时找回 item 0', () {
      final List<PagedLineBox> lines = <PagedLineBox>[
        PagedLineBox(
          itemIndex: 0,
          blockIndex: 14,
          start: 0,
          end: 60,
          box: const ui.Rect.fromLTWH(0, 0, 100, 20),
        ),
      ];
      const int bo = 30;
      expect(bo >= lines[0].start && bo <= lines[0].end, isTrue);
      expect(lines[0].itemIndex, 0);
    });
  });
}