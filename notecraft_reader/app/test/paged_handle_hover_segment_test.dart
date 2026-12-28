// 真手柄悬停命中必须与「画笔实际画的那一段」同一条取段判据。
// 2026-12-18 用户：手柄悬停有时不变移动光标、而是工字形。
// 根因：多段同页（real-fogg p8 三段都在 p8）且选中段 != 本页第一段时，
// PagedMarkHandlesPainter 按 activeSeg 画真手柄，而 _activeHandles() 只问
// 本页第一段 → 选中段的真手柄悬停命不中 → 落到 _overText（圆心落在相邻行
// 分带里）→ 工字形。修法：pagedActiveSegmentOnPage 统一两边取段。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

PagedMarkSegment _seg(int page, ui.Rect r) => PagedMarkSegment(
  page: page,
  rects: <ui.Rect>[r],
  text: 'x',
);

int _page(PagedMark m, int page, int activeSeg) {
  return pagedActiveSegmentOnPage(m, page, activeSeg);
}

void main() {
  test('多段同页：activeSeg 指向哪段就取哪段（不再永远本页第一段）', () {
    final PagedMark m = PagedMark(
      segments: <PagedMarkSegment>[
        _seg(8, const ui.Rect.fromLTWH(42, 343, 100, 24)),
        _seg(8, const ui.Rect.fromLTWH(42, 390, 80, 24)),
        _seg(8, const ui.Rect.fromLTWH(42, 430, 60, 24)),
      ],
      text: 'x',
      style: PagedMarkStyle.highlighter,
      color: const ui.Color(0xFFFFCC00),
    );
    expect(_page(m, 8, 0), 0);
    expect(_page(m, 8, 1), 1, reason: '选中第二段时真手柄画在第二段上，命中必须问第二段');
    expect(_page(m, 8, 2), 2);
  });

  test('activeSeg 不在本页 / 越界：退回本页第一段（与画笔的分支一致）', () {
    final PagedMark m = PagedMark(
      segments: <PagedMarkSegment>[
        _seg(3, const ui.Rect.fromLTWH(42, 100, 100, 24)),
        _seg(5, const ui.Rect.fromLTWH(42, 200, 80, 24)),
        _seg(5, const ui.Rect.fromLTWH(42, 260, 60, 24)),
      ],
      text: 'x',
      style: PagedMarkStyle.highlighter,
      color: const ui.Color(0xFFFFCC00),
    );
    expect(_page(m, 5, 0), 1, reason: 'activeSeg=0 在第 3 页，不在本页 → 本页第一段是下标 1');
    expect(_page(m, 5, -1), 1);
    expect(_page(m, 5, 99), 1);
    expect(_page(m, 9, 1), -1, reason: '本页没有段');
  });

  test('源码契约：_activeHandles / _handleAt 都走同一取段；悬停留痕日志存在', () {
    final String sel = File('lib/reader/paged/paged_text_selection.dart').readAsStringSync();
    expect(sel, contains('int pagedActiveSegmentOnPage(PagedMark mark, int page, int activeSeg) {'));
    final int a = sel.indexOf('PagedMarkEdgeHandles? _activeHandles()');
    final int b = sel.indexOf('/// 跨页拖动攒下的那几段', a);
    final String active = sel.substring(a, b);
    expect(active, contains('pagedActiveSegmentOnPage('));
    expect(active, contains('mark.segments[segIdx].rects'));
    final int ha = sel.indexOf('PagedMarkHandle _handleAt(');
    final int hb = sel.indexOf('/// 当下该用哪一对蓝点', ha);
    final String handle = sel.substring(ha, hb);
    expect(handle, contains('pagedActiveSegmentOnPage('));
    expect(handle.contains('for (int i = 0; i < m.segments.length; i++)'), isTrue);
    expect(sel, contains(r"'HOVER handle="));
    expect(sel, contains(r"overText=$overText overRect=$overRect active=${widget.active} '"));
    // onExit 清全部悬停态
    expect(sel, contains('_hoverSeg = -1;'));
    expect(sel, contains('_hoverOnReal = false;'));
  });
}
