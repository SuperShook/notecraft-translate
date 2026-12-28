// pageAnchor：纸张坐标锚点（用户 2026-11-17 裁定「都变成纸」）。
//
// 这是 PDF 与 EPUB 统一页内位置的关键字段。横向连续滚动时 x 决定读到哪一列，
// 所以它是 Offset 而不是 double。

import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

void main() {
  test('visual zoom fit multiplier becomes continuous absolute zoom', () {
    const state = ReadingState(zoom: 1.3, followsFit: true);
    final next = state.withVisualZoom(2.0 * 1.3 * 1.1);
    expect(state.visualZoom(2), closeTo(2.6, 1e-9));
    expect(next.visualZoom(9), closeTo(2.86, 1e-9));
    expect(next.followsFit, false);
    expect(next.withVisualZoom(2.86).zoom, 2.86);
    expect(next.observedVisualZoom(3.0, 2).zoom, 3.0,
        reason: 'absolute PDF observations never divide fit twice');
    expect(state.observedVisualZoom(3.0, 2).zoom, 1.5);
  });

  test('pageAnchor 往返一致（x 与 y 都保住）', () {
    const ReadingState a = ReadingState(
      page: 7,
      pageAnchor: Offset(12.5, 340.25),
      zoom: 1.5,
      followsFit: false,
    );
    final ReadingState b = ReadingState.fromJson(a.toJson());
    expect(b.page, 7);
    expect(b.pageAnchor, const Offset(12.5, 340.25));
    expect(b.zoom, 1.5);
    expect(b.followsFit, isFalse);
  });

  test('PDF screen rect 与实际zoom往返到纸左上坐标', () {
    const Rect page = Rect.fromLTWH(100, 200, 400, 600);
    const Offset viewportTopLeft = Offset(130, 320);
    final Offset? anchor = pdfPaperAnchorFromViewport(
      pageRectOnScreen: page,
      viewportTopLeft: viewportTopLeft,
      zoom: 2,
      pageSize: const Size(200, 300),
    );
    expect(anchor, const Offset(15, 60));
    expect(
      pdfPaperAnchorToScreen(
        pageRectOnScreen: page,
        pageAnchor: anchor!,
        zoom: 2,
      ),
      viewportTopLeft,
    );
  });

  test('横向连续：只有 x 非 0 也能往返（纵向连续只有 y 非 0）', () {
    const ReadingState h = ReadingState(page: 3, pageAnchor: Offset(880, 0));
    expect(ReadingState.fromJson(h.toJson()).pageAnchor, const Offset(880, 0));
    const ReadingState v = ReadingState(page: 3, pageAnchor: Offset(0, 420));
    expect(ReadingState.fromJson(v.toJson()).pageAnchor, const Offset(0, 420));
  });

  test('旧存档只有 anchorY（EPUB）→ migrated 折成 Offset(0, y)', () {
    const ReadingState old = ReadingState(page: 2, anchorY: 123.5);
    final ReadingState m = old.migrated();
    expect(m.pageAnchor, const Offset(0, 123.5));
    expect(
      old.migrated(contentOriginY: 40).pageAnchor,
      const Offset(0, 163.5),
    );
  });

  test('旧存档只有 docAnchor（PDF）→ 调用方给换算值，migrated 用它', () {
    const ReadingState old =
        ReadingState(page: 2, docAnchor: Offset(100, 200));
    final ReadingState m =
        old.migrated(paperAnchorFromDoc: const Offset(5, 55));
    expect(m.pageAnchor, const Offset(5, 55));
  });

  test('已有 pageAnchor 时 migrated 原样返回（新存档优先）', () {
    const ReadingState s =
        ReadingState(page: 1, pageAnchor: Offset(1, 2), anchorY: 999);
    expect(s.migrated().pageAnchor, const Offset(1, 2));
  });

  test('坏值（NaN / Infinity）被 sanitized 清成 null', () {
    final ReadingState s = ReadingState(
      page: 1,
      pageAnchor: Offset(double.nan, 5),
    ).sanitized();
    expect(s.pageAnchor, isNull);
  });

  test('负页号被夹回 0', () {
    expect(const ReadingState(page: -5).sanitized().page, 0);
  });

  test('copyWith 能清掉 pageAnchor', () {
    const ReadingState s = ReadingState(page: 1, pageAnchor: Offset(1, 2));
    expect(s.copyWith(clearPageAnchor: true).pageAnchor, isNull);
  });

  test('相等性把 pageAnchor 算进去（否则防抖会漏存）', () {
    const ReadingState a = ReadingState(page: 1, pageAnchor: Offset(1, 2));
    const ReadingState b = ReadingState(page: 1, pageAnchor: Offset(1, 3));
    expect(a == b, isFalse);
    expect(a == a.copyWith(), isTrue);
  });
}