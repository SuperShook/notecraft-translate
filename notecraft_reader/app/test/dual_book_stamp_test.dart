// 双书隔离铁律的机器可查断言（RULES-reader-state.md 3.2 的「关键断言」）。
//
// 操作视图 A 之后，视图 B 的 page / zoom / jumpToken 摘要必须不变。
// 摘要函数 readerPaneStamp 是唯一的比较口径；这里同时钉住：
//   * 任一项变化 ⟹ 摘要变化（不然断言就是摆设）；
//   * 全部不变 ⟹ 摘要不变（不然断言会误报串台）。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/state/dual_book_memo.dart';
import 'package:notecraft/reader/view/view_mode.dart';

void main() {
  group('readerPaneStamp 摘要口径', () {
    test('页号变 ⟹ 摘要变', () {
      final String a = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 3);
      final String b = readerPaneStamp(page: 11, zoom: 1.0, jumpToken: 3);
      expect(a, isNot(b));
    });

    test('倍率变 ⟹ 摘要变', () {
      final String a = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 3);
      final String b = readerPaneStamp(page: 10, zoom: 1.5, jumpToken: 3);
      expect(a, isNot(b));
    });

    test('跳页令牌变 ⟹ 摘要变', () {
      final String a = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 3);
      final String b = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 4);
      expect(a, isNot(b));
    });

    test('全部不变 ⟹ 摘要不变（不误报）', () {
      final String a = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 3);
      final String b = readerPaneStamp(page: 10, zoom: 1.0, jumpToken: 3);
      expect(a, b);
    });

    test('两格同页同倍也不混淆（页号+令牌组合唯一）', () {
      // A 格停第 5 页、B 格停第 5 页，但 A 刚跳过页（令牌 7）、B 没有（3）：
      // 摘要必须能区分 —— 令牌进摘要就是为了这种「同页不同历史」的情形。
      final String a = readerPaneStamp(page: 5, zoom: 1.0, jumpToken: 7);
      final String b = readerPaneStamp(page: 5, zoom: 1.0, jumpToken: 3);
      expect(a, isNot(b));
    });
  });

  group('双书 = 拆分布局 + 每格一本书（不变量）', () {
    test('双书不改变格数：pagedWithPanePage 仍只动一格', () {
      // 双书模式下「翻左格」走的必须仍是这条只动一格的路 ——
      // 任何「顺手把另一格也写一遍」的实现都会在这里被抓住。
      List<int> pages = <int>[12, 34];
      pages = pagedWithPanePage(pages, pane: 0, page: 13, pageCount: 786);
      expect(pages[0], 13);
      expect(pages[1], 34, reason: '双书翻左格，右格不许动');
    });

    test('双书缩放同理：paneZoomScaled 只动一格', () {
      final List<double> zooms = paneZoomScaled(<double>[1.0, 1.0],
          pane: 1, f: 1.25, limit: 4.0);
      expect(zooms[0], 1.0, reason: '右格缩放，左格倍率不许动');
      expect(zooms[1], closeTo(1.25, 1e-9));
    });
  });
}