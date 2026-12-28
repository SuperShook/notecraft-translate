// 重叠高亮的命中优先级：**面积最小的那条赢**。
//
// 用户 2026-11-20：「选中笔记会优先选中鼠标下重叠最小的。现在那个选中是失灵的」
// 并给了截图：一条大的黄色高亮盖住一条小的绿色高亮，点小的永远选中大的。
//
// 早先的实现是「倒序遍历，第一个命中就返回」—— 谁后画谁赢，与面积无关。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

PagedMark _mark(String uid, int page, List<ui.Rect> rects) => PagedMark(
      uid: uid,
      bookKey: 'b',
      text: uid,
      style: PagedMarkStyle.highlighter,
      color: const ui.Color(0xFFFFF000),
      segments: <PagedMarkSegment>[
        PagedMarkSegment(page: page, rects: rects, text: uid),
      ],
    );

void main() {
  group('重叠命中：面积最小优先', () {
    test('大片盖小片时，点小片选中小片', () {
      final PagedMark big = _mark('big', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(0, 0, 400, 40),
      ]);
      final PagedMark small = _mark('small', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(100, 0, 40, 40),
      ]);
      final List<PagedMark> marks = <PagedMark>[small, big];
      final PagedMark? hit =
          pagedMarkAt(marks, 0, const ui.Offset(120, 20));
      expect(hit?.uid, 'small', reason: '重叠处应选面积小的');
    });

    test('只命中大片时选大片', () {
      final PagedMark big = _mark('big', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(0, 0, 400, 40),
      ]);
      final PagedMark small = _mark('small', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(100, 0, 40, 40),
      ]);
      final List<PagedMark> marks = <PagedMark>[small, big];
      expect(pagedMarkAt(marks, 0, const ui.Offset(300, 20))?.uid, 'big');
    });

    test('都没命中返回 null', () {
      final PagedMark big = _mark('big', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(0, 0, 100, 40),
      ]);
      expect(pagedMarkAt(<PagedMark>[big], 0, const ui.Offset(500, 500)),
          isNull);
    });

    test('面积相同时后画的赢（保持层序语义）', () {
      final PagedMark a = _mark('a', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(0, 0, 40, 40),
      ]);
      final PagedMark b = _mark('b', 0, <ui.Rect>[
        const ui.Rect.fromLTWH(0, 0, 40, 40),
      ]);
      expect(pagedMarkAt(<PagedMark>[a, b], 0, const ui.Offset(20, 20))?.uid,
          'b');
    });
  });
}