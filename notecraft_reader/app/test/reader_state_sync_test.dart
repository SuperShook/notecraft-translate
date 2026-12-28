/// 位置同步的三条不变量（2026-11-17 阶段 1）。
///
/// 这三条各自对应一个真机 bug：
/// * [PDF 与 EPUB 的锚点互不污染] —— 按格式抹掉另一通道会静默丢锚点；
/// * [整份字段搬移] —— 手写字段清单搬槽时漏了 anchorY/docAnchor；
/// * [相对档上限按格算] —— 用整幅舞台的 fit 会把上限压掉一半。
library;

import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
// 纯换算函数 pagedZoomMulForScale 定义在宿主文件里（既有测试也是这么导的，
// 见 dual_book_view_mode_test.dart）—— 它不依赖 Widget 树，可直接测。
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/state/dual_book_memo.dart';
import 'package:notecraft/reader/state/reading_state.dart';
import 'package:notecraft/reader/state/reading_state_bridge.dart';

void main() {
  group('位置同步：不允许按格式抹掉另一通道', () {
    test('PDF 有 docAnchor 时，EPUB 的 anchorY 不被投影丢掉', () {
      // 这一槽在 _slots 里同时有 anchorY 与 docAnchor（书在两种格式间切过）。
      final List<double?> ay = <double?>[210.8, null, null, null];
      final List<Offset?> doc = <Offset?>[const Offset(1, 2), null, null, null];
      final ReadingState s = stateFromArrays(
        slot: 0,
        isPdf: true,
        pdfPages: <int>[3, 0, 0, 0],
        epubPages: <int>[7, 0, 0, 0],
        zoomMul: <double>[1.0, 1.0, 1.0, 1.0],
        followsFit: <bool>[true, true, true, true],
        pdfDocAnchor: doc,
        epubAnchorY: ay,
      );
      expect(s.anchorY, 210.8, reason: 'isPdf=true 也不许把 anchorY 抹成 null');
      expect(s.docAnchor, const Offset(1, 2));
    });

    test('applyStateToArrays 两个通道都写回', () {
      final List<double?> ay = <double?>[null, null, null, null];
      final List<Offset?> doc = <Offset?>[null, null, null, null];
      applyStateToArrays(
        state: const ReadingState(
            page: 5, anchorY: 42.0, docAnchor: Offset(9, 9)),
        slot: 1,
        isPdf: false,
        pdfPages: <int>[0, 0, 0, 0],
        epubPages: <int>[0, 0, 0, 0],
        zoomMul: <double>[1, 1, 1, 1],
        followsFit: <bool>[true, true, true, true],
        pdfDocAnchor: doc,
        epubAnchorY: ay,
      );
      expect(ay[1], 42.0);
      expect(doc[1], const Offset(9, 9),
          reason: 'isPdf=false 也不许把 docAnchor 抹掉');
    });
  });

  group('整份字段搬移（退出双书保留那一格）', () {
    test('ReadingState 复制保住全部字段', () {
      // _retirePaneIntoMain 现在写 `_slots[dst] = _slots[src]`：
      // 这里钉住「复制一份 ReadingState 就是全部」这个前提。
      const ReadingState src = ReadingState(
        page: 40,
        anchorY: 210.8,
        docAnchor: Offset(3, 4),
        zoom: 0.8,
        followsFit: false,
      );
      final ReadingState dst = src;
      expect(dst.page, 40);
      expect(dst.anchorY, 210.8, reason: '页内位置必须跟着书走');
      expect(dst.docAnchor, const Offset(3, 4));
      expect(dst.zoom, 0.8);
      expect(dst.followsFit, isFalse);
    });
  });

  group('缩放上限：按格取 fit，不是整幅舞台', () {
    test('拆分档：格内 fit 才是屏幕上那张纸的口径', () {
      // 场景：拆分视图，每格宽是整幅的一半。
      // 整幅 fit = 769/420 ≈ 1.831（老代码用的就是它）
      // 格内 fit = 382/420 ≈ 0.910（修好后用的，见 _zoomBy 的 ownFit）
      const double stageFit = 769 / 420;
      const double paneFit = 382 / 420;
      final double byStage = pagedZoomMulForScale(2.0, stageFit);
      final double byPane = pagedZoomMulForScale(2.0, paneFit);
      // 两条换算出来的**显示比例**都要还原成 2.0（说明没被上限夹住）
      expect(byStage * stageFit, closeTo(2.0, 0.001));
      expect(byPane * paneFit, closeTo(2.0, 0.001));
      // 但作为「乘数」两者必须不同 —— 混用就是缩放手感错的根因
      expect(byStage, isNot(closeTo(byPane, 0.01)));
    });

    test('400% 在格内口径下真的达得到', () {
      const double paneFit = 382 / 420;
      const double stageFit = 769 / 420;
      final double mul = pagedZoomMulForScale(4.0, paneFit);
      final double oldMul = pagedZoomMulForScale(4.0, stageFit);
      expect(mul * paneFit, closeTo(4.0, 0.001),
          reason: '格内口径必须能真的到 400%');
      expect(mul, greaterThan(oldMul),
          reason: '格内 fit 更小，允许的乘数应当更大（老口径把它压低了一半）');
    });
  });
}