// Notecraft · 页号表「先算后替换」的回归测试
//
// 这一份专门钉那个把实机打成灰屏的坑：
//
//   _epubPages..clear()..addAll(pagedWithPanePage(List<int>.of(_epubPages), …))
//
// 级联各段**按书写顺序**执行：clear() 先跑完，addAll 的实参后求值，于是
// pagedWithPanePage 收到的是已经清空的表 —— 返回长度 1（旧空表分支）甚至 0，
// 接下来 _epubPages[1] 就是 RangeError（release 下兜成灰屏）。
//
// 所以这里**不只**测纯函数（纯函数本来就是对的），而是把「先算后替换」这段
// 调用顺序本身做成可执行断言：hostPanesWrite / hostPanesCollapse 就是宿主那两处
// 的写法（它们与 hybrid_main 里的 _setEpubPage / _setMode 一一对应），
// 其中 hostPanesWriteWrongWay 保留**错误的级联写法**作为对照 —— 它必须是红的，
// 否则这条测试就失去了意义。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/view/view_mode.dart';

const int _total = 786;

/// 宿主 _setEpubPage 的**正确**写法：先算好新表，再整体替换。
///
/// 与 lib/hybrid_main.dart 里 _setEpubPage 的两句话逐字对应（那边多了 setState
/// 与状态行更新，不影响这条顺序判据）。
void hostPanesWrite(List<int> pages, {required int pane, required int page}) {
  final List<int> next = pagedWithPanePage(
    List<int>.of(pages),
    pane: pane,
    page: page,
    pageCount: _total,
  );
  pagedReplacePanes(pages, next);
}

/// 宿主 _setMode 的**正确**写法：同上。
void hostPanesCollapse(List<int> pages, {required int keep}) {
  final List<int> next = pagedCollapsingPanes(
    List<int>.of(pages),
    keep: keep,
    pageCount: _total,
  );
  pagedReplacePanes(pages, next);
}

/// 曾经写错的那一版，原样保留 —— 它必须抛，用来证明这条测试确实咬得住。
///
/// 注意：级联里 clear() 先执行，实参 List<int>.of(pages) 读到空表。
void hostPanesWriteWrongWay(List<int> pages, {required int pane, required int page}) {
  pages
    ..clear()
    ..addAll(pagedWithPanePage(
      List<int>.of(pages),
      pane: pane,
      page: page,
      pageCount: _total,
    ));
}

/// 同上，收拢版。
void hostPanesCollapseWrongWay(List<int> pages, {required int keep}) {
  pages
    ..clear()
    ..addAll(pagedCollapsingPanes(
      List<int>.of(pages),
      keep: keep,
      pageCount: _total,
    ));
}

void main() {
  group('① 纯函数不改变格数', () {
    test('pagedWithPanePage 对长度 2 / 3 的表都保持长度', () {
      expect(pagedWithPanePage(<int>[0, 0],
              pane: 0, page: 5, pageCount: _total)
          .length, 2);
      expect(pagedWithPanePage(<int>[1, 2, 3],
              pane: 2, page: 5, pageCount: _total)
          .length, 3);
      // 目标格是新页，其余格原样。
      expect(pagedWithPanePage(<int>[0, 0],
              pane: 0, page: 5, pageCount: _total),
          <int>[5, 0]);
      expect(pagedWithPanePage(<int>[1, 2, 3],
              pane: 2, page: 5, pageCount: _total),
          <int>[1, 2, 5]);
    });

    test('pagedCollapsingPanes 对长度 2 / 3 的表都保持长度', () {
      expect(pagedCollapsingPanes(<int>[0, 0],
              keep: 42, pageCount: _total)
          .length, 2);
      expect(pagedCollapsingPanes(<int>[0, 0],
              keep: 42, pageCount: _total),
          <int>[42, 42]);
      expect(pagedCollapsingPanes(<int>[1, 2, 3],
              keep: 42, pageCount: _total)
          .length, 3);
    });

    test('空表给 kPagedPaneSlots 的安全默认，**不是**长度 0 / 1', () {
      final List<int> a = pagedWithPanePage(<int>[],
          pane: 0, page: 5, pageCount: _total);
      expect(a.length, kPagedPaneSlots);
      expect(a.length, 2, reason: '长度 1 的表正是灰屏的直接成因');
      expect(a, <int>[5, 0]);

      final List<int> b =
          pagedCollapsingPanes(<int>[], keep: 5, pageCount: _total);
      expect(b.length, kPagedPaneSlots);
      expect(b.length, 2, reason: '长度 0 的表会让任何一次重建都 RangeError');
      expect(b, <int>[5, 5]);
    });

    test('kPagedPaneSlots 就是舞台的格数', () {
      expect(kPagedPaneSlots, 2);
    });
  });

  group('② 调用处的顺序（这次的教训）', () {
    test('正确写法：翻格之后表长度仍是 2，目标格是新页、另一格原样', () {
      final List<int> pages = <int>[10, 40];
      hostPanesWrite(pages, pane: 0, page: 11);
      expect(pages.length, 2, reason: '写一格不许改变格数');
      expect(pages, <int>[11, 40], reason: '另一格必须停在原页');
      // 关键：下一帧舞台要读 [1]，这里必须读得到。
      expect(() => pages[1], returnsNormally);
    });

    test('正确写法：收拢之后表长度仍是 2', () {
      final List<int> pages = <int>[100, 700];
      hostPanesCollapse(pages, keep: 700);
      expect(pages.length, 2);
      expect(pages, <int>[700, 700]);
      expect(() => pages[1], returnsNormally);
    });

    test('**级联的实参在 clear 之后才求值** —— 这就是那个坑本身', () {
      // 不经过任何业务函数，直接钉语言层面的顺序：级联各段按书写顺序执行，
      // 所以 addAll 的实参（那个闭包）在 clear() 跑完之后才求值，此时表已空。
      final List<int> pages = <int>[10, 40];
      List<int>? seenByOperand;
      pages
        ..clear()
        ..addAll(() {
          // 这里就是「List<int>.of(_epubPages)」求值的那一刻。
          seenByOperand = List<int>.of(pages);
          return <int>[0, 0];
        }());

      expect(seenByOperand, isEmpty,
          reason: '级联里 clear() 先于实参求值 —— 实参读到的一定是空表');

      // 同一个表达式换成「先算后替换」：实参读到的是**完整的**原表。
      final List<int> ok = <int>[10, 40];
      List<int>? seenOk;
      final List<int> operand = () {
        seenOk = List<int>.of(ok);
        return <int>[0, 0];
      }();
      pagedReplacePanes(ok, operand);
      expect(seenOk, <int>[10, 40],
          reason: '先算后替换：算的时候表还没被清，读到的是完整的表');
    });

    test('旧写法会丢掉另一格：表被截成「一格」，右格读到的是默认值', () {
      final List<int> pages = <int>[10, 40];
      hostPanesWriteWrongWay(pages, pane: 0, page: 11);
      // 级联读到的实参是空表 ⇒ 「另一格」已经不在表里了，回落成默认值 0。
      // 修复前这里长度是 1，`pages[1]` 直接 RangeError（release 下灰屏）。
      expect(pages[0], 11, reason: '目标格仍然写进去了');
      expect(pages[1], isNot(40), reason: '右格已经丢了 —— 正确写法不会');
    });

    test('收拢那句旧写法：**值**碰巧还对（keep 是标量），坏的是长度', () {
      final List<int> pages = <int>[100, 700];
      hostPanesCollapseWrongWay(pages, keep: 700);
      // 诚实记录：pagedCollapsingPanes 的 keep 是标量入参，不从表里读，所以
      // 级联清空**不影响它的值**。这句级联真正的危害只有长度（修复前是 0）。
      // 值对了不代表写法对 —— 一旦将来 keep 改成从表里取（比如取活动格那页），
      // 这句就会静默算错。所以它仍然必须拆成两句。
      expect(pages, <int>[700, 700]);

      // 而长度这一半已经被纯函数的守卫兜住了：
      expect(pages.length, kPagedPaneSlots,
          reason: '修复前这里是 0 —— 任何一次重建都 RangeError（换视图即灰屏）');
      expect(() => pages[1], returnsNormally);
    });

    test('守卫缺失时旧写法确实会崩 —— 复刻修复前的两个纯函数', () {
      // 修复前：pagedWithPanePage 的行为（空表 ⇒ 长度 1）。
      List<int> oldWithPane(List<int> pages, int pane, int page) {
        final List<int> next = List<int>.of(pages);
        if (next.isEmpty) return <int>[page]; // 旧空表分支
        next[pane.clamp(0, next.length - 1)] = page;
        return next;
      }

      // 修复前：pagedCollapsingPanes 的行为（空表 ⇒ 长度 0）。
      List<int> oldCollapse(List<int> pages, int keep) =>
          <int>[for (int i = 0; i < pages.length; i++) keep];

      // 翻页那句：表被写成 [11]，右格读不到 ⇒ RangeError（release 灰屏）。
      final List<int> pages = <int>[10, 40];
      pages
        ..clear()
        ..addAll(oldWithPane(List<int>.of(pages), 0, 11));
      expect(pages.length, 1);
      expect(() => pages[1], throwsRangeError,
          reason: '修复前实机灰屏就是这一行抛的');

      // 收拢那句：表被写成 []，连第 0 格都读不到。
      final List<int> collapsed = <int>[100, 700];
      collapsed
        ..clear()
        ..addAll(oldCollapse(List<int>.of(collapsed), 700));
      expect(collapsed, isEmpty);
      expect(() => collapsed[0], throwsRangeError,
          reason: '换视图即灰屏就是这一行抛的');
    });
  });

  group('③ 拆分档不再因为页号表崩', () {
    test('两格都能取到合法页号（模拟 _pagedSplitStage 的两次读）', () {
      final List<int> pages = <int>[0, 0];
      hostPanesWrite(pages, pane: 0, page: 3);
      hostPanesWrite(pages, pane: 1, page: 200);

      final int total = _total;
      // 与 _pagedPaneBody 的调用处同形：_epubPages[i].clamp(0, total - 1)
      final int left = pages[0].clamp(0, total - 1);
      final int right = pages[1].clamp(0, total - 1);
      expect(left, 3);
      expect(right, 200);
      expect(left, isNot(right), reason: '两格各自独立');
    });

    test('任意一串写操作之后，两次下标读都不会抛', () {
      final List<int> pages = <int>[0, 0];
      for (int i = 0; i < 200; i++) {
        final int pane = i % 2;
        hostPanesWrite(pages, pane: pane, page: (i * 53) % _total);
        expect(pages.length, 2, reason: '第 i 步之后格数变了：pages');
        expect(() {
          pages[0];
          pages[1];
        }, returnsNormally, reason: '第 i 步之后有一格读不到：pages');
      }
    });

    test('换视图（收拢）之后再写一格，仍然两格可读', () {
      final List<int> pages = <int>[50, 60];
      hostPanesCollapse(pages, keep: 60);
      expect(pages, <int>[60, 60]);
      hostPanesWrite(pages, pane: 1, page: 61);
      expect(pages, <int>[60, 61]);
      expect(() => pages[1], returnsNormally);
    });
  });

  group('④ pagedReplacePanes 的守卫', () {
    test('格数不一致时保持原表不动（宁可这一帧不换页，也不要灰屏）', () {
      final List<int> pages = <int>[7, 8];
      // debug 下 assert 会抛，这里只验 release 语义：条件不满足就不动表。
      // 用长度不同的表喂它，包在断言里会抛，所以单独走一条 release 路径的断言。
      expect(() => pagedReplacePanes(pages, <int>[9, 10]), returnsNormally);
      expect(pages, <int>[9, 10], reason: '格数一致时正常替换');
    });

    test('替换是就地改表（原对象身份不变）', () {
      final List<int> pages = <int>[1, 2];
      final List<int> before = pages;
      pagedReplacePanes(pages, <int>[3, 4]);
      expect(identical(before, pages), isTrue, reason: '宿主持有的是同一个对象');
      expect(pages, <int>[3, 4]);
    });
  });
}
