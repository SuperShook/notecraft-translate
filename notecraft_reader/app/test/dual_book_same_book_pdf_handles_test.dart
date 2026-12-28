// 同一本书开在两格（双书同书 / 单书拆分 PDF）：手柄契约（方案 A）。
//
// 机制：pdfrx 原生手柄每格一套，宿主只维护**一份原生选区**（单所有者）。
// 所有者格显示原生手柄；另一格由 PagedMarkGhostHandlesPainter 补画全部段
//（activeSeg=-1），点/拖它的假手柄把所有者切到这一格。禁止同时喂两格。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();
  String slice(String from, String to) {
    final int a = host.indexOf(from);
    final int b = host.indexOf(to, a + from.length);
    expect(a, greaterThanOrEqualTo(0), reason: 'missing start: $from');
    expect(b, greaterThan(a), reason: 'missing end: $to');
    return host.substring(a, b);
  }

  test('单一原生所有者：_pdfFeedRetry 不扇出喂同书另一格', () {
    final String feed = slice('void _pdfFeedRetry(', 'void _pdfApplyRange(');
    expect(feed.contains('sibCol'), isFalse);
    expect(feed.contains('_pdfApplyRange(sib'), isFalse);
    expect(feed, contains('_pdfApplyRange(ctrl, pt, from, toInclusive);'));
  });

  test('同书时 _markPaneOf 取活动格（所有者）；不同书按 bookKey', () {
    final String m = slice('int _markPaneOf(PagedMark mark) {', '\n  }');
    expect(m, contains('_paneBookKey(0) == _paneBookKey(1)'));
    expect(m, contains('return _activePane;'));
    expect(m, contains('_paneIndexOfBookKey(mark.bookKey)'));
  });

  test('来源格显式传入：_selectPagedMark / _activatePagedSegment 切活动格并喂该格', () {
    final String sel = slice('void _selectPagedMark(', 'void _clearPagedMarkSelection(');
    expect(sel, contains('int? pane,'));
    expect(sel, contains('if (pane != null) _pdfActivatePane(pane, null);'));
    expect(sel, contains('int markPaneIdx = pane != null'));
    final String act = slice('void _activatePagedSegment(', 'void _selectPagedMark(');
    expect(act, contains('int? pane,'));
    expect(act, contains('int? col,'));
    expect(act, contains('if (pane != null) _pdfActivatePane(pane, col);'));
    expect(act, contains('final int pdfPane = pane != null ? pane.clamp(0, 1) : _markPaneOf(mark);'));
    final String overlay = slice('onGhostHandleHover:', 'class _PdfMarkLayer extends StatefulWidget');
    expect(overlay, contains('pane: _slotOf(slot).\$1,'));
    expect(overlay, contains('col: _slotOf(slot).\$2,'));
  });

  test('非所有者格用假手柄画激活段（activeSeg = -1），所有者格才跳过', () {
    final String p = slice('PagedMarkGhostHandlesPainter(', 'class _PdfMarkLayerState');
    expect(p, contains('gp == _markPaneOf(pm)'));
    expect(p, contains('? _pagedSelectedSeg'));
    expect(p, contains(': -1;'));
  });

  test('换所有者时先清另一格同书的原生选区；清退也清所有者格', () {
    final String set = slice('void _pdfSetNativeRange(', 'void _pdfFeedRetry(');
    expect(set, contains('_pdfFeedPane == atPane'));
    expect(set, contains('_pdfFeedCol == atCol'));
    expect(set, contains('final int atCol = (col ?? _activeColOf(atPane)).clamp(0, 1);'));
    expect(set, contains('if (_dualBook && _paneBookKey(p) != targetKey) continue;'));
    expect(set, contains('other.textSelectionDelegate.hasSelectedText'));
    expect(set, contains('other.textSelectionDelegate.clearTextSelection()'));
    final String clr = slice('void _pdfClearNativeOwnerSelection(', '/// 这条标记属于哪一格');
    expect(clr, contains('for (int p = 0; p < 2; p++)'));
    expect(clr, contains('for (int c = 0; c < 2; c++)'));
    expect(clr, contains('final PdfViewerController? ctrl = _pdfCtrls[_slotKey(p, c)];'));
    expect(clr, contains('unawaited(ctrl.textSelectionDelegate.clearTextSelection());'));
    final String dis = slice('void _dismissSelection() {', '/// 「这一档有没有我们自己的笔记标记层」');
    expect(dis, contains('_pdfClearNativeOwnerSelection();'));
    expect(dis, contains('final bool selIsPdf = _dualBook ? _isPdfPane(selPaneIdx) : _book.isPdf;'));
  });

  test('非所有者格不拿别格的选区挡住点空白退出（hasSelection）', () {
    final int hsi = host.indexOf('hasSelection: () {');
    expect(hsi, greaterThanOrEqualTo(0));
    final String overlay = host.substring(hsi, hsi + 900);
    expect(overlay, contains('gp != owner && sameBook'));
    expect(overlay, contains('_sel != null && _selPane == gp'));
  });
}
