// ReaderViewMode / 拼页规则的回归测试。
//
// 这个文件盯两件事：
//   1. 六种视图的派生 getter 是否自洽（isSplit / isScroll / columns / flow / paneCount
//      任意组合都不能出现「不可能状态」）；
//   2. 「封面单独占一屏」的配对规则——它是叠在任意视图上的开关，不是第七种视图，
//      所以用纯函数 pagesInSpread / pagesInSlot / slotOfPage / slotCount 钉住。
//
// 用户原话是「故意偏移一页」：打开开关后 page 1 单独成屏，2-3 / 4-5 依次配对。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';

/// 把某本书在某种拼法下的全部槽位摊平，用来验证「不重不漏」。
List<List<int>> _allSlots(int pageCount, bool coverAlone) => <List<int>>[
      for (int s = 0; s < slotCount(pageCount, coverAlone); s++)
        pagesInSlot(s, coverAlone, pageCount),
    ];

void main() {
  group('ReaderViewMode 枚举自洽', () {
    test('七个视图齐全', () {
      // 第七个是 2026-11-15 新增的「横向连续」（用户要求）：
      // 与 singleScroll 只差主轴，PDF 侧由 pdfrx layoutPages 实现。
      expect(ReaderViewMode.values.length, 7);
      expect(
        ReaderViewMode.values.map((ReaderViewMode m) => m.name),
        <String>[
          'single',
          'singleScroll',
          'spread',
          'spreadScroll',
          'singleScrollHorizontal',
          'split',
          'splitHorizontal',
        ],
      );
    });

    test('每个视图的 label / hint 都非空', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(m.label.isNotEmpty, isTrue, reason: m.name);
        expect(m.hint.isNotEmpty, isTrue, reason: m.name);
      }
      expect(ReaderViewMode.splitHorizontal.label, '水平拆分视图');
    });

    test('isSplit 对左右拆分和上下拆分都为真，其余为假', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        final bool expected =
            m == ReaderViewMode.split || m == ReaderViewMode.splitHorizontal;
        expect(m.isSplit, expected, reason: m.name);
      }
    });

    test('isHorizontalSplit 只对 splitHorizontal 为真', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(m.isHorizontalSplit, m == ReaderViewMode.splitHorizontal,
            reason: m.name);
      }
      // 上下拆分同样是拆分视图：两个窗格各有自己的滚动条。
      expect(ReaderViewMode.splitHorizontal.isSplit, isTrue);
      expect(ReaderViewMode.splitHorizontal.paneCount, 2);
      expect(ReaderViewMode.splitHorizontal.isHorizontalSplit, isTrue);
      expect(ReaderViewMode.split.isHorizontalSplit, isFalse);
    });

    test('paneCount 与 isSplit 一致', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(m.paneCount, m.isSplit ? 2 : 1, reason: m.name);
      }
    });

    test('isScroll / flow 一致', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(m.flow, m.isScroll ? 'scrolled' : 'paginated', reason: m.name);
        // 只有「连续」三种是滚动（含横向）。
        expect(
            m.isScroll,
            m == ReaderViewMode.singleScroll ||
                m == ReaderViewMode.spreadScroll ||
                m == ReaderViewMode.singleScrollHorizontal,
            reason: m.name);
      }
    });

    test('columns：只有 spread / spreadScroll 是 2', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(m.columns,
            (m == ReaderViewMode.spread || m == ReaderViewMode.spreadScroll)
                ? 2
                : 1,
            reason: m.name);
      }
    });

    test('拆分的两个窗格自己是单页非拆分形态（不会嵌套拆分）', () {
      // hybrid_main 里窗格的模式取自非拆分值；这里只保证非拆分值 columns 仍是 1，
      // 免得拆开后窗格里又冒出两栏。
      for (final ReaderViewMode m in ReaderViewMode.values) {
        if (m.isSplit) continue;
        expect(m.paneCount, 1, reason: m.name);
      }
    });

    test('byName 认名字，认不出退单页', () {
      for (final ReaderViewMode m in ReaderViewMode.values) {
        expect(ReaderViewMode.byName(m.name), m);
      }
      expect(ReaderViewMode.byName('splitHorizontal'),
          ReaderViewMode.splitHorizontal);
      expect(ReaderViewMode.byName(null), ReaderViewMode.single);
      expect(ReaderViewMode.byName('monkey'), ReaderViewMode.single);
    });
  });

  group('pagesInSpread 容量', () {
    test('coverAlone 关：每槽两页', () {
      for (int s = 0; s < 5; s++) {
        expect(pagesInSpread(s, false), 2, reason: 'slot $s');
      }
    });

    test('coverAlone 开：第 0 槽一页，其余两页', () {
      expect(pagesInSpread(0, true), 1);
      for (int s = 1; s < 5; s++) {
        expect(pagesInSpread(s, true), 2, reason: 'slot $s');
      }
    });

    test('负槽位是 0 页', () {
      expect(pagesInSpread(-1, false), 0);
      expect(pagesInSpread(-1, true), 0);
    });
  });

  group('配对规则：540 页', () {
    test('coverAlone 关：0-1 / 2-3 / 4-5', () {
      expect(pagesInSlot(0, false, 540), <int>[0, 1]);
      expect(pagesInSlot(1, false, 540), <int>[2, 3]);
      expect(pagesInSlot(2, false, 540), <int>[4, 5]);
      expect(slotCount(540, false), 270);
      expect(pagesInSlot(269, false, 540), <int>[538, 539]);
      expect(pagesInSlot(270, false, 540), isEmpty);
    });

    test('coverAlone 开：0 / 1-2 / 3-4 / 5-6（整体偏移一页）', () {
      expect(pagesInSlot(0, true, 540), <int>[0]);
      expect(pagesInSlot(1, true, 540), <int>[1, 2]);
      expect(pagesInSlot(2, true, 540), <int>[3, 4]);
      expect(pagesInSlot(3, true, 540), <int>[5, 6]);
      expect(slotCount(540, true), 271);
      // 最后一槽只剩一页：271 槽装 540 页，必然有一槽是单页。
      expect(pagesInSlot(270, true, 540), <int>[539]);
      expect(pagesInSlot(271, true, 540), isEmpty);
    });

    test('两种拼法都不重不漏', () {
      for (final bool coverAlone in <bool>[false, true]) {
        final List<int> flat =
            _allSlots(540, coverAlone).expand((List<int> p) => p).toList();
        expect(flat.length, 540, reason: 'coverAlone=$coverAlone');
        expect(flat, List<int>.generate(540, (int i) => i),
            reason: 'coverAlone=$coverAlone');
      }
    });
  });

  group('配对规则：页数边界 0/1/2/3/540', () {
    test('0 页：没有槽，任何槽都空', () {
      for (final bool coverAlone in <bool>[false, true]) {
        expect(slotCount(0, coverAlone), 0);
        expect(pagesInSlot(0, coverAlone, 0), isEmpty);
        expect(pagesInSlot(1, coverAlone, 0), isEmpty);
        expect(_allSlots(0, coverAlone).expand((List<int> p) => p), isEmpty);
      }
    });

    test('1 页：coverAlone 关是 [0]，开也是 [0]', () {
      expect(slotCount(1, false), 1);
      expect(pagesInSlot(0, false, 1), <int>[0]);
      expect(slotCount(1, true), 1);
      expect(pagesInSlot(0, true, 1), <int>[0]);
      expect(pagesInSlot(1, true, 1), isEmpty);
    });

    test('2 页：关是 [0,1]，开拆成 [0] / [1]', () {
      expect(slotCount(2, false), 1);
      expect(pagesInSlot(0, false, 2), <int>[0, 1]);
      expect(pagesInSlot(1, false, 2), isEmpty);

      expect(slotCount(2, true), 2);
      expect(pagesInSlot(0, true, 2), <int>[0]);
      expect(pagesInSlot(1, true, 2), <int>[1]);
      expect(pagesInSlot(2, true, 2), isEmpty);
    });

    test('3 页：关是 [0,1] / [2]，开是 [0] / [1,2]', () {
      expect(slotCount(3, false), 2);
      expect(pagesInSlot(0, false, 3), <int>[0, 1]);
      expect(pagesInSlot(1, false, 3), <int>[2]);
      expect(pagesInSlot(2, false, 3), isEmpty);

      expect(slotCount(3, true), 2);
      expect(pagesInSlot(0, true, 3), <int>[0]);
      expect(pagesInSlot(1, true, 3), <int>[1, 2]);
      expect(pagesInSlot(2, true, 3), isEmpty);
    });

    test('0..540 全部页数都不重不漏，且槽数对得上', () {
      for (int pageCount = 0; pageCount <= 540; pageCount++) {
        for (final bool coverAlone in <bool>[false, true]) {
          final List<List<int>> slots = _allSlots(pageCount, coverAlone);
          expect(slots.length, slotCount(pageCount, coverAlone),
              reason: 'pageCount=$pageCount coverAlone=$coverAlone');
          final List<int> flat =
              slots.expand((List<int> p) => p).toList();
          expect(flat, List<int>.generate(pageCount, (int i) => i),
              reason: 'pageCount=$pageCount coverAlone=$coverAlone');
          // 只有「封面单独成屏的第 0 槽」和「最后一槽」可能不满。
          for (int s = 0; s < slots.length; s++) {
            expect(slots[s].length,
                lessThanOrEqualTo(pagesInSpread(s, coverAlone)),
                reason: 'overflow: pageCount=$pageCount slot=$s');
            expect(slots[s].isNotEmpty, isTrue,
                reason: 'empty interior slot: pageCount=$pageCount slot=$s');
            expect(slots[s], orderedEquals(
                <int>[...slots[s]]..sort()),
                reason: 'not ascending: pageCount=$pageCount slot=$s');
          }
        }
      }
    });
  });

  group('slotOfPage 与 pagesInSlot 互逆', () {
    test('540 页两种拼法逐页互逆', () {
      for (final bool coverAlone in <bool>[false, true]) {
        for (int page = 0; page < 540; page++) {
          final int slot = slotOfPage(page, coverAlone);
          expect(slot, greaterThanOrEqualTo(0),
              reason: 'page=$page coverAlone=$coverAlone');
          expect(pagesInSlot(slot, coverAlone, 540), contains(page),
              reason: 'page=$page coverAlone=$coverAlone');
        }
      }
    });

    test('关键几页落在哪一槽', () {
      expect(slotOfPage(0, false), 0);
      expect(slotOfPage(1, false), 0);
      expect(slotOfPage(2, false), 1);

      expect(slotOfPage(0, true), 0);
      expect(slotOfPage(1, true), 1);
      expect(slotOfPage(2, true), 1);
      expect(slotOfPage(3, true), 2);
      expect(slotOfPage(4, true), 2);
      expect(slotOfPage(539, true), 270);
    });

    test('负下标是 -1', () {
      expect(slotOfPage(-1, false), -1);
      expect(slotOfPage(-1, true), -1);
    });

    test('槽号跨页单调不减', () {
      for (final bool coverAlone in <bool>[false, true]) {
        int prev = -1;
        for (int page = 0; page < 540; page++) {
          final int slot = slotOfPage(page, coverAlone);
          expect(slot, greaterThanOrEqualTo(prev),
              reason: 'page=$page coverAlone=$coverAlone');
          prev = slot;
        }
      }
    });
  });

  group('负槽位', () {
    test('pagesInSlot 负槽位为空', () {
      expect(pagesInSlot(-1, false, 540), isEmpty);
      expect(pagesInSlot(-1, true, 540), isEmpty);
      expect(pagesInSlot(-100, true, 540), isEmpty);
    });
  });
}
