// 双书进出的**状态转移**测试 —— 重构视窗模型的安全网。
//
// 为什么需要：宿主 `_HybridScreenState` 泵不起来（initState 就开 WebView2 /
// pdfrx），所以「进/退双书之后视窗应该是什么样」只能在这一层钉住。
//
// 我失败过三次，每次都是「看屏幕觉得对，一进双书就崩」。这些用例就是
// 「推演的机器版本」：改 `_splitter` 为真值之前，先让它们全绿。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';
import 'package:notecraft/reader/state/view_transition.dart';
import 'package:notecraft/reader/view/view_mode.dart';

void main() {
  group('ViewState 的格数判据（唯一一处）', () {
    test('单书：1 格', () {
      const ViewState s = ViewState.single();
      expect(s.paneCount, 1);
    });

    test('单书拆分：2 格', () {
      const ViewState s = ViewState.single(mode: ReaderViewMode.split);
      expect(s.paneCount, 2);
    });

    test('双书：2 格（即使 mode 不是拆分档）', () {
      const ViewState s = ViewState.single();
      final ViewState d = s.copyWith(dualBook: true);
      expect(d.paneCount, 2);
    });
  });

  group('进双书', () {
    test('单书 → 双书：两格、恒左右拆分、两格同书', () {
      const ViewState s = ViewState.single(
        mode: ReaderViewMode.single,
        paneBooks: <String?>['A', null],
      );
      final ViewState d = enterDualBook(s);
      expect(d.dualBook, isTrue);
      expect(d.mode, ReaderViewMode.split, reason: '双书恒左右拆分');
      expect(d.paneCount, 2);
      expect(d.paneBooks[0], 'A');
      expect(d.paneBooks[1], 'A', reason: '第二格先装同一本');
      expect(d.paneInnerModes[0], isNull, reason: '单书没拆 ⟹ 左格也不拆');
    });

    test('单书拆分 → 双书：左格保住那一层拆分', () {
      const ViewState s = ViewState.single(
        mode: ReaderViewMode.split,
        paneBooks: <String?>['A', null],
      );
      final ViewState d = enterDualBook(s);
      expect(d.paneInnerModes[0], ReaderViewMode.split,
          reason: '用户 2026-11-17：拆分视图不能被双书挤掉');
      expect(d.paneInnerModes[1], isNull, reason: '右格不拆');
    });

    test('指定第二本书', () {
      const ViewState s = ViewState.single(paneBooks: <String?>['A', null]);
      final ViewState d = enterDualBook(s, secondBook: 'B');
      expect(d.paneBooks[1], 'B');
    });
  });

  group('退双书（用户裁定：保留激活那一格的样子）', () {
    test('左 2 视图 + 右 1 视图，激活右格 ⟹ 单窗口 1 视图', () {
      final ViewState d = ViewState(
        dualBook: true,
        mode: ReaderViewMode.split,
        paneModes: const <ReaderViewMode>[
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
        ],
        paneInnerModes: const <ReaderViewMode?>[ReaderViewMode.split, null],
        paneBooks: const <String?>['A', 'B'],
        activePane: 1,
      );
      final ViewState s = exitDualBook(d, fallbackMode: ReaderViewMode.single);
      expect(s.dualBook, isFalse);
      expect(s.paneCount, 1);
      expect(s.mode, ReaderViewMode.single,
          reason: '右格没拆 ⟹ 退出后不拆（不能继承左格的拆分）');
      expect(s.paneBooks[0], 'B', reason: '保留激活那格的书');
    });

    test('左 2 视图 + 右 1 视图，激活左格 ⟹ 单窗口 2 视图', () {
      final ViewState d = ViewState(
        dualBook: true,
        mode: ReaderViewMode.split,
        paneModes: const <ReaderViewMode>[
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
        ],
        paneInnerModes: const <ReaderViewMode?>[ReaderViewMode.split, null],
        paneBooks: const <String?>['A', 'B'],
        activePane: 0,
      );
      final ViewState s = exitDualBook(d, fallbackMode: ReaderViewMode.single);
      expect(s.mode, ReaderViewMode.split,
          reason: '左格拆了 ⟹ 提升成整幅拆分');
      expect(s.paneInnerModes[0], isNull,
          reason: '提升后必须清掉，否则 2 格 × 2 栏 = 4 视图');
      expect(s.paneBooks[0], 'A');
    });

    test('两格都没拆 ⟹ 回到保留格自己的档', () {
      final ViewState d = ViewState(
        dualBook: true,
        mode: ReaderViewMode.split,
        paneModes: const <ReaderViewMode>[
          ReaderViewMode.singleScroll,
          ReaderViewMode.singleScroll,
          ReaderViewMode.spread,
          ReaderViewMode.spread,
        ],
        paneInnerModes: const <ReaderViewMode?>[null, null],
        paneBooks: const <String?>['A', 'B'],
        activePane: 1,
      );
      final ViewState s = exitDualBook(d, fallbackMode: ReaderViewMode.single);
      expect(s.mode, ReaderViewMode.spread,
          reason: '保留右格 ⟹ 用右格自己的档，不是左格的 singleScroll');
    });

    test('保留格的两栏档搬到 slot 0', () {
      final ViewState d = ViewState(
        dualBook: true,
        mode: ReaderViewMode.split,
        paneModes: const <ReaderViewMode>[
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.spread,
          ReaderViewMode.spreadScroll,
        ],
        paneInnerModes: const <ReaderViewMode?>[null, null],
        paneBooks: const <String?>['A', 'B'],
        activePane: 1,
      );
      final ViewState s = exitDualBook(d, fallbackMode: ReaderViewMode.single);
      expect(s.paneModes[readerViewSlotIndexOf(0, 0)], ReaderViewMode.spread);
      expect(s.paneModes[readerViewSlotIndexOf(0, 1)], ReaderViewMode.spreadScroll);
    });
  });

  group('往返：进 → 退', () {
    test('单书单页 → 进双书 → 退双书 ⟹ 回到单页', () {
      const ViewState s0 = ViewState.single(
        mode: ReaderViewMode.single,
        paneBooks: <String?>['A', null],
      );
      final ViewState s1 = enterDualBook(s0);
      final ViewState s2 = exitDualBook(s1, fallbackMode: ReaderViewMode.single);
      expect(s2.dualBook, isFalse);
      expect(s2.paneCount, 1);
      expect(s2.mode, ReaderViewMode.single);
    });

    test('单书拆分 → 进双书 → 退双书 ⟹ 仍是拆分', () {
      const ViewState s0 = ViewState.single(
        mode: ReaderViewMode.split,
        paneBooks: <String?>['A', null],
      );
      final ViewState s1 = enterDualBook(s0);
      final ViewState s2 = exitDualBook(s1, fallbackMode: ReaderViewMode.single);
      expect(s2.mode, ReaderViewMode.split,
          reason: '进来前拆了 ⟹ 退出后还拆（左格那一层提升回来）');
      expect(s2.paneInnerModes[0], isNull, reason: '提升后清空');
    });
  });
}