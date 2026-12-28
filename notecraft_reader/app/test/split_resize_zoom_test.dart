import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

void main() {
  test('分隔比例变化前固化各槽实际倍率，不改页和纸锚点', () {
    const state = ReadingState(
      page: 17,
      pageAnchor: Offset(35, 140),
      zoom: 1.3,
    );
    final fixed = state.withVisualZoom(state.visualZoom(0.8));
    expect(fixed.visualZoom(0.4), closeTo(1.04, 1e-9));
    expect(fixed.page, state.page);
    expect(fixed.pageAnchor, state.pageAnchor);
    final host = File('lib/hybrid_main.dart').readAsStringSync();
    final root = host.substring(
      host.indexOf('  void _setSplitRatio(double v) {'),
    );
    final inner = host.substring(
      host.indexOf('  void _setInnerSplitRatio(int pane, double v) {'),
    );
    expect(
      root.substring(0, root.indexOf('  Timer? _splitRatioSaveTimer;')),
      contains('_freezeSplitViewZoom();'),
    );
    expect(
      inner.substring(0, inner.indexOf('  /// 格内拆分的调节钮')),
      contains('_freezeSplitViewZoom(pane: p);'),
    );
  });
}
