// Notecraft · 拆分档「两格各自页号」的验收测试
//
// 为什么不 pumpWidget(const HybridScreen())：那个宿主一进 initState 就去开
// WebView2 / pdfrx，测试环境里没有那套原生件。所以判据提成顶层纯函数
// （pagedPaneIndexOf / pagedWithPanePage / pagedCollapsingPanes，见
// lib/hybrid_main.dart 顶部），这里直接喂 —— 与 shell_wiring_test 同一个理由。
//
// 钉住四件事，每条都对应一个用户报障：
//   ① 拆分档两格页号互不影响（翻左格右格不动）；
//   ② 非拆分档只有一页（第 0 格就是当前页）；
//   ③ 换视图 / 进出拆分时两格收拢；
//   ④ 「当前页」只有一条真源 —— 由格号 + 那张表推出来，不是另存一份。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/view/view_mode.dart';

/// 页数够用的假书：786 页（与实机截图里那本书同量级）。
const int _total = 786;

void main() {
  group('① 拆分档两格互不影响', () {
    test('翻左格：右格停在原页', () {
      List<int> pages = <int>[10, 10];
      // 指针在左格（第 0 格）时按方向键：只写第 0 格。
      pages = pagedWithPanePage(pages, pane: 0, page: 11, pageCount: _total);
      expect(pages[0], 11);
      expect(pages[1], 10, reason: '右格不该跟着走');
    });

    test('翻右格：左格停在原页', () {
      List<int> pages = <int>[10, 40];
      pages = pagedWithPanePage(pages, pane: 1, page: 41, pageCount: _total);
      expect(pages[0], 10, reason: '左格不该跟着走');
      expect(pages[1], 41);
    });

    test('两格可以停在完全不同的位置（实机那两个「版权信息」的修法）', () {
      List<int> pages = <int>[0, 0];
      for (int i = 0; i < 5; i++) {
        pages = pagedWithPanePage(pages,
            pane: 0, page: pages[0] + 1, pageCount: _total);
      }
      for (int i = 0; i < 20; i++) {
        pages = pagedWithPanePage(pages,
            pane: 1, page: pages[1] + 1, pageCount: _total);
      }
      expect(pages[0], 5);
      expect(pages[1], 20);
      expect(pages[0], isNot(pages[1]));
    });

    test('不改入参：返回的是新表', () {
      final List<int> original = <int>[7, 8];
      final List<int> next =
          pagedWithPanePage(original, pane: 0, page: 99, pageCount: _total);
      expect(original, <int>[7, 8], reason: '入参不能被就地改掉');
      expect(next, <int>[99, 8]);
      expect(identical(original, next), isFalse);
    });

    test('越界页号夹进书内，不留负页号 / 超尾页号', () {
      expect(
        pagedWithPanePage(<int>[0, 0], pane: 0, page: -5, pageCount: _total)[0],
        0,
      );
      expect(
        pagedWithPanePage(<int>[0, 0], pane: 1, page: 99999, pageCount: _total)[1],
        _total - 1,
      );
      // 空书（pageCount <= 0）一律落到 0，不返回 -1。
      expect(
        pagedWithPanePage(<int>[3, 4], pane: 0, page: 9, pageCount: 0)[0],
        0,
      );
    });

    test('空表也不抛，且补齐到 kPagedPaneSlots（不是长度 1）', () {
      // 长度 1 的表正是实机灰屏的直接成因（读 [1] 就 RangeError），
      // 所以空表的默认必须是 2 格。见 paged_split_cascade_test.dart ②。
      expect(
        pagedWithPanePage(<int>[], pane: 0, page: 42, pageCount: _total),
        <int>[42, 0],
      );
      expect(
        pagedWithPanePage(<int>[], pane: 0, page: 42, pageCount: _total).length,
        kPagedPaneSlots,
      );
    });

    test('当前页跟着活动格走：活动格换人，读到的页号就换人', () {
      final List<int> pages = <int>[10, 40];
      expect(pages[pagedPaneIndexOf(split: true, activePane: 0)], 10);
      expect(pages[pagedPaneIndexOf(split: true, activePane: 1)], 40);
    });
  });

  group('② 非拆分档只有一页', () {
    test('不拆分时永远读第 0 格，不管 activePane 是哪一格', () {
      // 这条很重要：从拆分退出时 _epubActivePane 可能还是 1，若判据写成
      // 「总是 activePane」就会读到第 1 格的残留页。
      expect(pagedPaneIndexOf(split: false, activePane: 0), 0);
      expect(pagedPaneIndexOf(split: false, activePane: 1), 0);
    });

    test('拆分时跟指针走', () {
      expect(pagedPaneIndexOf(split: true, activePane: 0), 0);
      expect(pagedPaneIndexOf(split: true, activePane: 1), 1);
    });

    test('格号永远夹在 0/1，不会取到不存在的格', () {
      expect(pagedPaneIndexOf(split: true, activePane: 7), 1);
      expect(pagedPaneIndexOf(split: true, activePane: -3), 0);
    });
  });

  group('③ 换视图时页号收拢', () {
    test('进拆分：两格都从「刚才读的那一页」起步', () {
      // 非拆分时读到第 300 页，用户按下「拆分」。
      const int keep = 300;
      final List<int> pages = pagedCollapsingPanes(<int>[keep, 5],
          keep: keep, pageCount: _total);
      expect(pages, <int>[300, 300], reason: '第二格不能停在上一轮拆分的残留页 5');
    });

    test('出拆分：第 0 格接住当前页（读的是第 1 格时也不把视线拽回去）', () {
      // 两格分别是 100 / 700，指针在第 1 格（活动格 ⇒ 当前页 700）。
      final List<int> pages = pagedCollapsingPanes(<int>[100, 700],
          keep: 700, pageCount: _total);
      expect(pages, <int>[700, 700]);
      // 出拆分后非拆分档读第 0 格 ⇒ 700，也就是用户刚才在读的那一页。
      expect(pages[pagedPaneIndexOf(split: false, activePane: 1)], 700);
    });

    test('收拢后两格一致，且不改入参', () {
      final List<int> original = <int>[11, 22];
      final List<int> next =
          pagedCollapsingPanes(original, keep: 33, pageCount: _total);
      expect(next[0], next[1]);
      expect(original, <int>[11, 22]);
    });

    test('收拢的页号也夹在书内', () {
      expect(
        pagedCollapsingPanes(<int>[0, 0], keep: -9, pageCount: _total),
        <int>[0, 0],
      );
      expect(
        pagedCollapsingPanes(<int>[0, 0], keep: 99999, pageCount: _total),
        <int>[_total - 1, _total - 1],
        reason: 'keep 按**页数**夹取 —— 不是按格数（按格数会被夹成 1，'
            '一进拆分就把读者拽回开头）',
      );
      // 空页数一律落 0，不返回 -1。
      expect(
        pagedCollapsingPanes(<int>[5, 6], keep: 300, pageCount: 0),
        <int>[0, 0],
      );
    });
  });

  group('④ 只留一条真源', () {
    test('「当前页」= 表[格号]，不是另一个字段', () {
      final List<int> pages = <int>[63, 400];
      for (final bool split in <bool>[true, false]) {
        for (final int active in <int>[0, 1]) {
          final int pane = pagedPaneIndexOf(split: split, activePane: active);
          expect(pages[pane], inInclusiveRange(0, _total - 1));
        }
      }
      // 非拆分档无论活动格是哪一个，算出来的当前页都是同一条（第 0 格）。
      expect(
        pages[pagedPaneIndexOf(split: false, activePane: 0)],
        pages[pagedPaneIndexOf(split: false, activePane: 1)],
      );
    });

    test('写一格不影响另一格：一百步的不变量', () {
      List<int> pages = <int>[0, 0];
      for (int i = 0; i < 100; i++) {
        final int pane = i % 2;
        final int before = pages[1 - pane];
        final int target = (i * 37) % _total;
        pages =
            pagedWithPanePage(pages, pane: pane, page: target, pageCount: _total);
        expect(pages[1 - pane], before,
            reason: '第 1-pane 格被第 pane 格带走了');
      }
    });
  });
}
