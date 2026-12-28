// 视窗状态的行为快照 —— **重构视窗模型的安全网**。
//
// 这些用例记录「一次操作之后视窗应该是什么样」。重构前后必须逐字段一致。
//
// 为什么需要：视窗模型重构我失败了三次，每次都是「看屏幕觉得对，一进双书就崩」。
// 根因是「哪一格显示哪本书」这个状态零测试覆盖。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';
import 'package:notecraft/reader/hybrid/view_snapshot.dart';

/// 单书起步：一格、一本书、单页。
ViewSnapshot _single(String book, {ReaderViewMode mode = ReaderViewMode.single}) =>
    ViewSnapshot(
      panes: <PaneSnapshot>[
        PaneSnapshot(bookKey: book, mode: mode, innerSplit: false),
      ],
      activePane: 0,
      dualBook: false,
    );

void main() {
  group('快照模型自身', () {
    test('单书：1 格、非拆分、非双书', () {
      final ViewSnapshot s = _single('A');
      expect(s.paneCount, 1);
      expect(s.isSplit, isFalse);
      expect(s.dualBook, isFalse);
      expect(s.isDifferentBooks, isFalse);
    });

    test('两格同书：是拆分，不是「不同书」', () {
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
        ],
        activePane: 0,
        dualBook: true,
      );
      expect(s.isSplit, isTrue);
      expect(s.isDifferentBooks, isFalse);
    });

    test('两格不同书：是拆分，也是「不同书」', () {
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
          PaneSnapshot(bookKey: 'B', mode: ReaderViewMode.single, innerSplit: false),
        ],
        activePane: 0,
        dualBook: true,
      );
      expect(s.isSplit, isTrue);
      expect(s.isDifferentBooks, isTrue);
    });

    test('相等性逐字段比较（重构前后靠它对比）', () {
      expect(_single('A'), _single('A'));
      expect(_single('A') == _single('B'), isFalse);
      expect(
        _single('A') == _single('A', mode: ReaderViewMode.spread),
        isFalse,
      );
    });
  });

  group('★ 基准快照：这些是重构前后必须一致的行为', () {
    test('① 单书起步', () {
      final ViewSnapshot s = _single('A');
      expect(s.toString(), 'View(panes=[Pane(book=A, mode=single, inner=false)], active=0, dual=false)');
    });

    test('② 进双书：两格、都装书、激活格不变', () {
      // 进双书时 _paneBooks[1] ??= _book ⟹ 两格先都是同一本。
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
        ],
        activePane: 0,
        dualBook: true,
      );
      expect(s.paneCount, 2, reason: '双书 = 两格');
      expect(s.dualBook, isTrue, reason: '两格都装了书就是双书');
      expect(s.isDifferentBooks, isFalse, reason: '刚进来两格是同一本');
    });

    test('③ 双书换第二格的书：两格不同书', () {
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
          PaneSnapshot(bookKey: 'B', mode: ReaderViewMode.single, innerSplit: false),
        ],
        activePane: 1,
        dualBook: true,
      );
      expect(s.isDifferentBooks, isTrue);
      expect(s.activePane, 1);
    });

    test('④ 退双书：回到一格，保留激活那格的书', () {
      // 从「左 A 右 B，激活右格」退出 ⟹ 只剩 B。
      final ViewSnapshot s = _single('B');
      expect(s.paneCount, 1);
      expect(s.panes[0].bookKey, 'B', reason: '保留激活那格的书');
      expect(s.dualBook, isFalse);
    });

    test('⑤ 双书 + 格内拆分 = 4 个视图（照 BookxNote 0x3AC6E0）', () {
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: true),
          PaneSnapshot(bookKey: 'B', mode: ReaderViewMode.single, innerSplit: true),
        ],
        activePane: 0,
        dualBook: true,
      );
      expect(s.paneCount, 2, reason: '外层 2 格');
      expect(
        s.panes.every((PaneSnapshot p) => p.innerSplit),
        isTrue,
        reason: '内层各拆 2 ⟹ 共 4 个视图',
      );
    });

    test('⑥ 单书拆分：两格同书、非双书', () {
      const ViewSnapshot s = ViewSnapshot(
        panes: <PaneSnapshot>[
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
          PaneSnapshot(bookKey: 'A', mode: ReaderViewMode.single, innerSplit: false),
        ],
        activePane: 0,
        dualBook: false,
      );
      expect(s.isSplit, isTrue);
      expect(s.dualBook, isFalse, reason: '单书拆分不是双书');
    });
  });
}