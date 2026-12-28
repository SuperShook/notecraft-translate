// 手柄圆点尺寸统一：EPUB 真手柄 / 假手柄 / PDF 原生手柄共用 [paintPagedHandleDot]。
//
// 用户 2026-12-18：截图里真假手柄一边大一边小、多段时手柄有大有小。
// 约定：静息三种手柄外观完全一致（底 r+1=6.5、环 r-1=4.5 线宽 2）；
//      **只有按住拖（active）才 ×1.2 变大 + 中心实心点，松手恢复**；hover 不变。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Canvas, Paint, PaintingStyle, Offset, Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

class _Dot {
  _Dot(this.center, this.radius, this.paint);
  final Offset center;
  final double radius;
  final Paint paint;
}

class _Probe implements Canvas {
  final List<_Dot> dots = <_Dot>[];
  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      dots.add(_Dot(c, radius, Paint()..color = paint.color..style = paint.style..strokeWidth = paint.strokeWidth));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('静息圆点：底色 6.5 + 环 4.5/线宽 2（与既有真手柄 golden 一致）', () {
    final _Probe p = _Probe();
    paintPagedHandleDot(p, const Offset(10, 20), accent: const Color(0xFF2196F3));
    expect(p.dots.length, 2);
    expect(p.dots[0].radius, closeTo(kPagedMarkHandleRadiusPx + 1.0, 1e-3));
    expect(p.dots[0].paint.style, PaintingStyle.fill);
    expect(p.dots[1].radius, closeTo(kPagedMarkHandleRadiusPx - 1.0, 1e-3));
    expect(p.dots[1].paint.style, PaintingStyle.stroke);
    expect(p.dots[1].paint.strokeWidth, closeTo(2.0, 1e-3));
  });

  test('按住（active）：整体 ×1.2 + 中心实心点', () {
    final _Probe p = _Probe();
    paintPagedHandleDot(p, const Offset(10, 20), accent: const Color(0xFF2196F3), active: true);
    expect(p.dots.length, 3);
    expect(p.dots[0].radius, closeTo((kPagedMarkHandleRadiusPx + 1.0) * 1.2, 1e-3));
    expect(p.dots[1].radius, closeTo((kPagedMarkHandleRadiusPx - 1.0) * 1.2, 1e-3));
    expect(p.dots[1].paint.strokeWidth, closeTo(2.0 * 1.2, 1e-3));
    expect(p.dots[2].radius, closeTo(kPagedMarkHandleRadiusPx * 1.2 * 0.42, 1e-3));
    expect(p.dots[2].paint.style, PaintingStyle.fill);
  });

  test('源码契约：三处手柄同尺寸；悬停或按住都变大；触屏大命中区/拖动补偿', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String sel = File('lib/reader/paged/paged_text_selection.dart').readAsStringSync();
    // EPUB 真/假手柄共用
    expect('paintPagedHandleDot('.allMatches(sel).length, greaterThanOrEqualTo(3));
    expect(sel, contains('paintPagedHandleDot(canvas, at, accent: accent, paper: paper, active: lit);'));
    expect(sel, contains('paintPagedHandleDot(canvas, c, accent: accent, paper: paper, active: active);'));
    // 真手柄：悬停（hovered）或拖动（previewHandle）都放大
    expect(sel, contains('hovered == PagedMarkHandle.start ||'));
    expect(sel, contains('previewHandle == PagedMarkHandle.start'));
    expect(sel, contains('hovered == PagedMarkHandle.end ||'));
    // 假手柄：hoveredSeg + hovered → 同一放大（EPUB 层与 PDF 层都传）
    expect(sel, contains('hoveredSeg: _hoverOnReal ? -1 : _hoverSeg,'));
    expect(host, contains('hoveredSeg:'));
    // PDF 原生：同一个笔；悬停或拖动都 active；触屏 44 命中框 + 锚角对齐
    expect(host, contains('paintPagedHandleDot('));
    expect(host, contains('state != PdfViewerTextSelectionAnchorHandleState.normal'));
    expect(host, contains('const double hit = 44.0;'));
    expect(host, contains('anchorType == PdfTextSelectionAnchorType.a'));
    // 触屏命中半径（假手柄命中 / 真手柄命中判定）
    expect(sel, contains('const double kPagedMarkHandleTouchHitPx = 22;'));
    expect(sel, contains('pagedHandleHitRadiusPx(kind)'));
    expect(sel, contains('pagedHandleHitRadiusPx(_downKind)'));
    // 假手柄光标：move（grab 在 Windows 无映射）；PDF 假手柄悬停回调 + 离开清理
    expect(host, contains('cursor: _hoveringGhost ? SystemMouseCursors.move : MouseCursor.defer'));
    expect(host, contains('onGhostHandleHoverExit'));
    expect(sel, contains('pagedGhostHandleAt('));
    // EPUB 手柄拖动起点补偿（不再一按就选中下一行）
    expect(sel, contains('_edgeAnchor = ui.Offset.zero;'));
    expect(sel, contains('final ui.Offset paperPoint = _toPaper(local) + _edgeAnchor;'));
  });
}
