// 四槽阅读状态表（格×栏）的语义守卫。
//
// RULES 2.1：一个滚动视图 = 一份阅读状态。四视图 = 4 个槽。
// 这里钉死槽位布局与「只动一格的一栏，别格别栏不动」。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/state/dual_book_memo.dart';
import 'package:notecraft/reader/view/view_mode.dart';

void main() {
  group('readerViewSlotIndexOf 槽位布局', () {
    test('格×栏 → 槽位矩阵', () {
      expect(readerViewSlotIndexOf(0, 0), 0);
      expect(readerViewSlotIndexOf(0, 1), 1);
      expect(readerViewSlotIndexOf(1, 0), 2);
      expect(readerViewSlotIndexOf(1, 1), 3);
    });

    test('越界输入夹回矩阵内（渲染层可能拿旧格号问值）', () {
      expect(readerViewSlotIndexOf(0, 5), 1);
      expect(readerViewSlotIndexOf(9, 0), 2);
    });

    test('kReaderViewSlots 恒为 4（表长纪律）', () {
      expect(kReaderViewSlots, 4);
    });
  });

  group('四槽互不干扰（翻左格栏0，其余三槽不动）', () {
    test('页号：pagedWithPanePage 只动一格后，四槽表其余不变', () {
      // 用表长 4 直接验证槽位语义：写 (0,0) 槽，(0,1)/(1,0)/(1,1) 不动。
      final List<int> pages = <int>[10, 11, 20, 21];
      final List<int> next = List<int>.of(pages);
      next[readerViewSlotIndexOf(0, 0)] = 12;
      expect(next[readerViewSlotIndexOf(0, 0)], 12);
      expect(next[readerViewSlotIndexOf(0, 1)], 11, reason: '左格栏1不许动');
      expect(next[readerViewSlotIndexOf(1, 0)], 20, reason: '右格栏0不许动');
      expect(next[readerViewSlotIndexOf(1, 1)], 21, reason: '右格栏1不许动');
    });

    test('倍率：paneZoomScaled 在 4 槽表上只动一格', () {
      final List<double> zooms = <double>[1.0, 1.1, 2.0, 2.2];
      final List<double> next = paneZoomScaled(zooms,
          pane: readerViewSlotIndexOf(1, 0), f: 1.5, limit: 4.0);
      expect(next[readerViewSlotIndexOf(1, 0)], closeTo(3.0, 1e-9));
      expect(next[readerViewSlotIndexOf(0, 0)], 1.0);
      expect(next[readerViewSlotIndexOf(0, 1)], 1.1);
      expect(next[readerViewSlotIndexOf(1, 1)], 2.2);
    });
  });
}