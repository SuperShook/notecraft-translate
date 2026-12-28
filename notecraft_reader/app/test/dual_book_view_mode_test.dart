// 「退出双书后应恢复进入前的视图档与显示比例」的机器可查断言。
//
// 为什么不 pumpWidget(HybridScreen)：这个宿主一进 initState 就开 WebView2 / pdfrx，
// 测试环境里没有那套原生件（见 shell_wiring_test.dart 的说明）。所以把「进双书
// 记档、退出还原」这条判据提成纯逻辑 DualBookModeMemo，在这里直接钉住。
//
// 比例的判据只有**一个数**（用户原话：「记住一个窗口的显示比例有多难」）：
// 进双书时记下屏幕上那个百分比，退出时把它写回去；不记适配方式、不 refit。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/state/dual_book_memo.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';

void main() {
  group('双书进出：视图档的记与还原', () {
    test('单页 → 进双书 → 退出 ⟹ 回到进入前那一档（不是 split）', () {
      final DualBookModeMemo memo = DualBookModeMemo();
      const ReaderViewMode before = ReaderViewMode.single;

      final ReaderViewMode entered = memo.enter(before);
      expect(entered, ReaderViewMode.split, reason: '双书恒左右拆分');

      final DualBookExit back = memo.exit();
      expect(back.mode, before);
      expect(back.mode, isNot(ReaderViewMode.split),
          reason: '退出双书不许留在左右拆分档（用户报的 bug 就是这一条）');
    });

    test('双页 / 连续 / 上下拆分都原样还原，不写在退出里硬编码', () {
      for (final ReaderViewMode before in <ReaderViewMode>[
        ReaderViewMode.spread,
        ReaderViewMode.singleScroll,
        ReaderViewMode.spreadScroll,
        ReaderViewMode.splitHorizontal,
      ]) {
        final DualBookModeMemo memo = DualBookModeMemo();
        memo.enter(before);
        expect(memo.exit().mode, before, reason: '进来之前是 ' + before.name);
      }
    });

    test('进双书前本来就是左右拆分 ⟹ 退出仍是左右拆分（用户自己的选择不丢）', () {
      final DualBookModeMemo memo = DualBookModeMemo();
      memo.enter(ReaderViewMode.split);
      expect(memo.exit().mode, ReaderViewMode.split);
    });

    test('启动即双书（没人记过档）⟹ 退出回单页', () {
      // _dualBook 已经是 true，但没经过 enter ⟹ 没有可还原的档。
      expect(DualBookModeMemo().exit().mode, ReaderViewMode.single);
    });

    test('记档只消费一次，不跨轮次漏出', () {
      final DualBookModeMemo memo = DualBookModeMemo();
      memo.enter(ReaderViewMode.spread);
      expect(memo.exit().mode, ReaderViewMode.spread);
      expect(memo.exit().mode, ReaderViewMode.single, reason: '上一轮的档不许留给下一轮');
    });
  });

  group('双书进出：显示比例只记一个数', () {
    test('150% → 进双书 → 退出 ⟹ 还原的就是 150% 这一个数', () {
      final DualBookModeMemo memo = DualBookModeMemo();
      memo.enter(ReaderViewMode.single, scale: 1.5);
      final DualBookExit back = memo.exit();
      expect(back.mode, ReaderViewMode.single);
      expect(back.scale, isNotNull);
      expect(back.scale!, closeTo(1.5, 1e-9),
          reason: '比例没跟着记 ⟹ 退出就被重新铺满（用户报的第一版 bug）');
    });

    test('记的是**值**：调用方之后改自己的数，不许把记录改掉', () {
      final DualBookModeMemo memo = DualBookModeMemo();
      double live = 1.5;
      memo.enter(ReaderViewMode.single, scale: live);
      live = 3.0;
      expect(memo.exit().scale!, closeTo(1.5, 1e-9));
    });

    test('启动即双书（没人记过比例）⟹ null：不动它，不凭猜', () {
      expect(DualBookModeMemo().exit().scale, isNull);
    });

    test('换算只有一步：乘数 = 比例 ÷ 适配倍率，写回去还是原来那个数', () {
      for (final double scale in <double>[1.5, 0.8, 2.4]) {
        for (final double fit in <double>[0.4, 0.63, 0.9]) {
          final double mul = pagedZoomMulForScale(scale, fit);
          expect(fit * mul, closeTo(scale, 1e-9),
              reason: 'scale=' + scale.toString() + ' fit=' + fit.toString());
        }
      }
      expect(pagedZoomMulForScale(1.5, 0), 1.0, reason: '没有可用宽时不换算，别除零');
      expect(pagedZoomMulForScale(0, 0.5), 1.0, reason: '没记到比例就按默认');
    });

    test('静态守卫：退出只写回这一个数 —— 不再 refit、不再还原适配方式、不再写四槽乘数表',
        () {
      final File f = File('lib/hybrid_main.dart');
      expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
      final String body = f.readAsStringSync();
      expect(body.contains('scale: _displayScale'), isTrue,
          reason: '进双书没把「屏幕上那个百分比」记进去 ⟹ 退出必然重新铺满');
      expect(RegExp(r'_fit = back\.').hasMatch(body), isFalse,
          reason: '还在还原适配方式：一个数变成两张表，就是「记得更差劲」');
      expect(body.contains('_applyZoomRecord'), isFalse,
          reason: '还在写回共享乘数表');
      expect(body.contains('_visualZoomForSlot(pane, 0)'), isTrue,
          reason: '入口必须从各自的实际槽倍率采样');
      expect(body.contains('_slots[inner] = _slots[right]'), isTrue,
          reason: '单书拆分右槽必须迁入左格内拆分');
      expect(body.contains('_slots[dst] = _slots[src]'), isTrue,
          reason: '保留右格时必须整体搬运 ReadingState');
      final int at = body.indexOf('final DualBookExit back = _dualModeMemo.exit();');
      expect(at, greaterThan(0), reason: '退出没走同一份记录');
      final String tail = body.substring(at, at + 2000);
      expect(tail.contains('_restoreScale(back.scale)'), isFalse,
          reason: '退出必须保留各槽 ReadingState，不能用共享比例覆盖');
      expect(tail.contains('_restoreScale(back.scale)'), isFalse,
          reason: '不能用单一显示比例覆盖保留槽的独立倍率');
      expect(tail.contains('refit: true'), isFalse,
          reason: '退出后不能再以共享比例重新适配');
    });
  });

  test('旧标记的笔记行选中始终按实际拥有书同步', () {
    final String body = File('lib/hybrid_main.dart').readAsStringSync();
    expect(body.contains('targetBookKey ?? _paneBookKey(_activePane)'), isTrue);
    expect(body.contains('_pagedSelectedBook = bookKey'), isTrue);
    expect('_slots[rootRight] = _slots[inner]'.allMatches(body).length, 2,
        reason: '内拆提升为根拆分后，保留主书和另一书两条出口都要迁移右栏');
    expect(body.contains('_selectPagedMark(original, page, null, true, projected, bk)'),
        isTrue);
    expect(body.contains('_paneBookKey(pane)'), isTrue);
  });
}
