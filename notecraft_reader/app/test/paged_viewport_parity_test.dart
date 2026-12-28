// 视图看齐（2026-12-22 重新逐项对比后锁住的差异）：
//   · Ctrl+滚轮缩放步长与 pdfrx 同一公式（1.2^(-(dx+dy)/120)，不是固定 1.1）
//   · 连续档 InteractiveViewer 走 ClampingScrollPhysics（与 PDF 同一惯性通道）
//   · 滚轮 Shift 换轴复刻 pdfrx `_onWheelDelta`
//   · 边缘自动滚与 PDF 同样：边带 min(48, viewport/2)、dt 夹 0.05s
//   · 捏合/触控板捏合按焦点预览并提交焦点锚点（各格独立）
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:notecraft/reader/paged/view_constants.dart';

void main() {
  test('Ctrl+滚轮缩放因子与 pdfrx _onWheelDelta 同一条公式', () {
    expect(viewWheelZoomFactor(0, -120), closeTo(1.2, 1e-9));
    expect(viewWheelZoomFactor(-120, 0), closeTo(1.2, 1e-9));
    expect(viewWheelZoomFactor(0, 120), closeTo(1 / 1.2, 1e-9));
    expect(viewWheelZoomFactor(60, 60), closeTo(1 / 1.2, 1e-9));
    expect(viewWheelZoomFactor(0, 0), 1.0);
  });

  test('边缘自动滚：dt 夹 0.05s、小视口边带不超过一半（对齐 pdfrx）', () {
    // 视口高 60 → 边带 = min(48, 30) = 30；y=10 → 比例 (30-10)/30。
    final Offset d = pagedEdgeScrollDelta(
      position: const Offset(0, 10),
      viewport: const Size(100, 60),
      horizontal: false,
      elapsed: const Duration(seconds: 1),
    );
    expect(d.dy, closeTo(-600 * ((30 - 10) / 30) * 0.05, 1e-6));
    expect(d.dx, 0);
    // 普通大视口、满边带、同 dt 上限。
    final Offset d2 = pagedEdgeScrollDelta(
      position: const Offset(50, 600),
      viewport: const Size(800, 600),
      horizontal: false,
      elapsed: const Duration(seconds: 1),
    );
    expect(d2.dy, closeTo(600 * 0.05, 1e-6));
  });

  test('源码守卫：惯性/Shift/焦点锚点/触控板捏合已接线', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String stage = File('lib/reader/paged/paged_stage.dart').readAsStringSync();
    expect(stage, contains('scrollPhysics: const ClampingScrollPhysics(),'));
    // 一屏档也迁到同一只 fork IV：不再有 SingleChildScrollView/Scrollable。
    expect(stage.contains('SingleChildScrollView('), isFalse);
    expect(RegExp(r'scrollPhysics: const ClampingScrollPhysics\(\),').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(stage, contains('class PagedPageStageState extends State<PagedPageStage>'));
    expect(stage, contains('final TransformationController _tx'));
    expect(stage, contains('panEnabled:'));
    expect(RegExp(r'widget\.scrollEnabled && !frozenSel && _panAllowed').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(stage, contains('void _scheduleReportAnchor()'));
    expect(stage, contains('if (!mounted || !_anchorPending) return;'));
    expect(stage, contains('HardwareKeyboard.instance.isShiftPressed'));
    expect(stage, contains('rawDx = rawDy;'));
    expect(stage, contains('final double band = math.min(edge, extent / 2);'));
    expect(stage, contains('clamp(0.0, 0.05)'));
    expect(stage, contains('void setZoomAnchorGlobal(Offset global)'));
    expect(stage, contains('_restoreZoomFocus'));
    expect(stage, contains('if (!_zoomFocusPending)'));
    expect(host, contains('Widget _pagedZoomLayer({'));
    // 自绘捏合预览层已删除：捏合由两档舞台自己的 fork IV 原生 scale 处理。
    expect(host, isNot(contains('_PagedZoomFrame')));
    expect(host, isNot(contains('onPointerPanZoomStart')));
    expect(host, contains('onNativeZoom:'));
    expect(host, contains('viewWheelZoomFactor(e.scrollDelta.dx, e.scrollDelta.dy)'));
    expect(host, contains('setZoomAnchorGlobal(focalGlobal)'));
    expect(host, isNot(contains('final ValueNotifier<double> _pagedPreview')));
    expect(host, isNot(contains('final Map<int, Offset> _pagedPointers')));
    // 两档原生 IV：scaleEnabled/min/max/约束/交互回调与提交。
    expect(RegExp(r'scaleEnabled: true,').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'minScale: kViewMinScale /').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'maxScale: math.max\(').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'scaleGestureSensitivity: 1.0,').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'constrainPinch: _isDesktopPlatform,').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'onInteractionEnd: _onNativeInteractionEnd,').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(RegExp(r'void _onNativeInteractionEnd\(ScaleEndDetails d\)').allMatches(stage).length, greaterThanOrEqualTo(2));
    expect(stage, contains("'NATIVE-SCALE s="));
    expect(stage, isNot(contains('class _PagedZoomFrame')));
  });
}
