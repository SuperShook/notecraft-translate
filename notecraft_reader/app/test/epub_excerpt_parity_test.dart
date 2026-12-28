// EPUB 摘录看齐 PDF（第一批）：落成保留编辑态、跨页来源/追加、点击选段、bookKey 保留与剪枝身份。
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();
  final String sel = File('lib/reader/paged/paged_text_selection.dart').readAsStringSync();

  String between(String s, String a, String b) {
    final int ai = s.indexOf(a);
    expect(ai, greaterThanOrEqualTo(0), reason: 'missing: $a');
    final int bi = s.indexOf(b, ai + a.length);
    expect(bi, greaterThan(ai), reason: 'missing: $b');
    return s.substring(ai, bi);
  }

  test('pagedMarkWithSegments 保留 bookKey；剪枝不跨 item 误删', () {
    const PagedMark base = PagedMark(
      uid: 'u1',
      bookKey: 'bk',
      segments: <PagedMarkSegment>[],
      text: '',
      style: PagedMarkStyle.highlighter,
      color: Color(0xFFF2C94C),
    );
    final PagedMark changed = pagedMarkWithSegments(base, <PagedMarkSegment>[
      const PagedMarkSegment(page: 1, rects: <Rect>[], text: 'ab'),
    ]);
    expect(changed.bookKey, 'bk');
    PagedTextHit hit(int item, int off) => PagedTextHit(
      page: 1, itemIndex: item, charOffset: off,
    );
    final List<PagedMarkSegment> diffItem = <PagedMarkSegment>[
      PagedMarkSegment(page: 1, rects: const <Rect>[], text: 'a', from: hit(1, 0), to: hit(1, 10)),
      PagedMarkSegment(page: 1, rects: const <Rect>[], text: 'b', from: hit(2, 0), to: hit(2, 10)),
    ];
    expect(pagedPruneContainedSegments(diffItem).length, 2);
    final List<PagedMarkSegment> sameItem = <PagedMarkSegment>[
      PagedMarkSegment(page: 1, rects: const <Rect>[], text: 'long', from: hit(1, 0), to: hit(1, 10)),
      PagedMarkSegment(page: 1, rects: const <Rect>[], text: 'sub', from: hit(1, 2), to: hit(1, 5)),
    ];
    expect(pagedPruneContainedSegments(sameItem).length, 1);
  });

  test('P1-4 pagedTrimSegmentAgainstOwn 按 item 身份相剪并重建正文/端点/几何', () {
    PagedTextHit hit(int item, int off) => PagedTextHit(
      page: 1, itemIndex: item, charOffset: off,
    );
    PagedMark own(List<PagedMarkSegment> segs) => PagedMark(
      segments: segs, text: '', style: PagedMarkStyle.highlighter,
      color: const Color(0xFFFF0000),
    );
    final PagedMarkSegment seg = PagedMarkSegment(
      page: 1,
      rects: const <Rect>[Rect.fromLTWH(0, 0, 100, 10)],
      text: 'abcdefghij',
      from: hit(1, 0),
      to: hit(1, 10),
    );
    // 不同 item 同偏移：不剪，原样保留。
    final PagedMark otherItem = own(<PagedMarkSegment>[
      PagedMarkSegment(
        page: 1, rects: const <Rect>[], text: 'abcd',
        from: hit(2, 0), to: hit(2, 4),
      ),
    ]);
    final PagedMarkSegment same = pagedTrimSegmentAgainstOwn(otherItem, seg)!;
    expect(identical(same, seg), isTrue);
    // 同 item 前缀重叠 0..4：正文变 efghij，端点 4..10，几何左边裁掉 40%。
    final PagedMark sameItem = own(<PagedMarkSegment>[
      PagedMarkSegment(
        page: 1, rects: const <Rect>[], text: 'abcd',
        from: hit(1, 0), to: hit(1, 4),
      ),
    ]);
    final PagedMarkSegment trimmed = pagedTrimSegmentAgainstOwn(sameItem, seg)!;
    expect(trimmed.text, 'efghij');
    expect(trimmed.from!.itemIndex, 1);
    expect(trimmed.from!.charOffset, 4);
    expect(trimmed.to!.charOffset, 10);
    expect(trimmed.rects.single.left, 40);
    expect(trimmed.rects.single.width, 60);
    // 同 item 中间挖空 5..8：正文两段拼回 abcdeij，端点 0..10。
    final PagedMark middle = own(<PagedMarkSegment>[
      PagedMarkSegment(
        page: 1, rects: const <Rect>[], text: 'fgh',
        from: hit(1, 5), to: hit(1, 8),
      ),
    ]);
    final PagedMarkSegment cut = pagedTrimSegmentAgainstOwn(middle, seg)!;
    expect(cut.text, 'abcdeij');
    expect(cut.from!.charOffset, 0);
    expect(cut.to!.charOffset, 10);
    expect(cut.rects.length, 2);
  });

  test('P1-3 惰性多段：选择层接收分段，宿主按段下标只替换被拖段', () {
    expect(sel, contains('final List<PagedMarkSegment> pendingSegments;'));
    expect(sel, contains('onLazySegmentEdgeChanged;'));
    expect(sel, contains('widget.pendingSegments'));
    expect(host, contains('pendingSegments: _pagedPendingSegmentsFor(pane: pane, col: col)'));
    final String lazy = between(host, 'void _onPagedLazySegmentEdgeChanged(', 'void _beginEdgeDrag() {');
    expect(lazy, contains('final List<PagedFragment> next = List<PagedFragment>.of(_pagedFragments);'));
    expect(lazy, contains('next[segmentIndex] = PagedFragment('));
    expect(lazy, contains('..addAll(next);'));
    expect(lazy, contains('pagedFragmentsText(_pagedFragments)'));
    expect(lazy, contains('_pagedFragmentsPane = _dualBook ? pane : -1;'));
    expect(host, contains('pendingSegments: _pagedPendingSegmentsFor(pane: pane, col: col)'));
  });

  test('输入设备门控照抄 pdfrx 补丁：panAllowedAt 共用、触摸/空白不归选字', () {
    final String stage = File('lib/reader/paged/paged_stage.dart').readAsStringSync();
    expect(host, contains('bool _pagedPanAllowedAt(Offset global, PointerDeviceKind? kind) =>'));
    expect(host, contains('kind == PointerDeviceKind.touch ||'));
    expect(host, contains('!PagedCaptureLayer.insideAnyPaper(global)'));
    expect(host, contains('panAllowedAt: _pagedPanAllowedAt,'));
    expect(stage, contains('final bool Function(Offset global, PointerDeviceKind? kind)? panAllowedAt;'));
    expect(stage, contains('widget.scrollEnabled && !frozenSel && _panAllowed'));
    expect(stage, contains('void _notePanDevice(PointerEvent e)'));
    expect(sel, contains('if (kind == ui.PointerDeviceKind.touch) return false;'));
    expect(sel, contains('if (!onText) return false;'));
    // 长按选词（PDF 默认 longPress）与按住门槛的让位关系。
    expect(sel, contains('final bool wordLongPress;'));
    expect(sel, contains('Timer? _wordLongPressTimer;'));
    expect(sel, contains('_armWordLongPress(e);'));
    expect(sel, contains('_cancelWordLongPress();'));
    expect(sel, contains('LONG-PRESS-WORD'));
    expect(host, contains('wordLongPress: !_captureHoldOn,'));
    expect(sel, contains('if (!_primaryButton) return;'));
    expect(File('lib/reader/table_standalone.dart').readAsStringSync(),
        contains('wordLongPress: true,'));
  });

  test('P1-B/P1-C 编辑与删除入复合撤销栈（一次动作一步，删除含标记+笔记）', () {
    final String commit = between(host, 'int _commitMarkEdit(', 'bool _pdfSameSegmentSet(');
    expect(commit, contains('bool pushUndo = true,'));
    expect(commit, contains("_pushMarkEditStep(beforeMarks, '编辑标记', label: after.text);"));
    expect(
      host,
      contains('_commitMarkEdit(target, merged, touched: extra.segments, pushUndo: false)'),
    );
    final String restyle = between(host, 'void _restylePagedMark(', '/// 分页模式下「选区 → 记一条标记」');
    expect(restyle, contains('_snapshotPagedMarks();'));
    expect(restyle, contains("_pushMarkEditStep(beforeMarks, '改样式', label: next.text);"));
    expect(
      RegExp(r"_pushMarkEditStep\(beforeMarks, '追加摘录', label: merged\.text\);").allMatches(host).length,
      greaterThanOrEqualTo(2),
      reason: 'EPUB 同页追加与跨页追加都应各入一步撤销',
    );
    final String del = between(host, 'void _deleteNoteNode(String id) {', '/// 笔记栏的所有行');
    expect(del, contains('final Map<String, List<PagedMark>> beforeMarks = _snapshotPagedMarks();'));
    expect(del, contains('undoMarksBefore: beforeMarks,'));
    final String apply = between(host, 'void _applyNotes(', '/// 点一条笔记 / 目录节点');
    expect(apply, contains('CompositeStep(what: what, children: parts)'));
    expect(apply, contains('_markTableUndoStep(marksBefore, afterMarks, what, label: label)'));
    // PDF 拖动中的增量写回不入栈；松手时把本次追加合并成一步。
    expect(host, contains('_appendUndoBefore ??= _snapshotPagedMarks();'));
    expect(host, contains("_pushMarkEditStep(before, '追加摘录');"));
    expect(host, contains('clearSelection: true,\n      pushUndo: false,'));
  });

  test('EPUB 落成后只清新建片段、保留新笔记选中态，不再调用 _abandonPagedSelection', () {
    final String tail = between(
      host, 'final bool ownedIsPdf = _dualBook ? _isPdfPane(ownerPane) : _book.isPdf;',
      '/// 把一段字符区间**灌回 pdfrx 的选区**',
    );
    expect(tail, contains('_clearPagedFragments();'));
    expect(tail, contains('_pagedSelectedSeg = owned.segments.isEmpty ? -1 : owned.segments.length - 1;'));
    expect(tail, contains('_refreshPagedMarkAnchor()'));
    expect(tail.contains('_abandonPagedSelection();'), isFalse);
  });

  test('跨页选区带上来源格/栏，Ctrl 追加到当前 EPUB 笔记并保留编辑态', () {
    final String layer = between(host, 'onCrossPreview: (List<PagedFragment> segs) =>', 'onCrossSelection:');
    expect(layer, contains('_onPagedCrossPreview(segs, pane: pane, col: col)'));
    final String cross = between(host, 'void _onPagedCrossSelection(', 'String? _pagedSlotOfPage(');
    expect(cross, contains('int pane = 0,'));
    expect(cross, contains('int col = 0,'));
    expect(cross, contains('if (additive && _pagedSelectedMark != null) {'));
    expect(cross, contains('_appendCrossFragmentsToSelectedEpub(segs, pane: pane, col: col);'));
    expect(cross, contains('_pagedFragmentsPane = _dualBook ? pane : -1;'));
    expect(cross, contains('_selPane = pane;'));
    expect(cross, contains('ReaderSelection(\n              pane: pane,'));
    final String slot = between(host, 'String? _pagedSlotOfPage(', 'String _pagedSlotKey(');
    expect(slot, contains('if (pane != null && e.value.pane != pane) continue;'));
    expect(slot, contains('if (col != null && e.value.col != col) continue;'));
  });

  test('EPUB 点击已有标记传实际落纸坐标，按点击段激活', () {
    expect(host, contains('onMarkTapAt: (PagedMark mark, int page, Offset paper) => _selectPagedMark('));
    expect(sel, contains('final void Function(PagedMark mark, int page, ui.Offset paperPoint)? onMarkTapAt;'));
    expect(sel, contains('widget.onMarkTapAt!(hit, widget.pageIndex, paperPoint);'));
  });

  test('惰性手柄更新用来源格/栏量纸并写回 _pagedFragmentsCol', () {
    final String lazy = between(host, 'void _onPagedLazyEdgeChanged(', 'void _beginEdgeDrag() {');
    expect(lazy, contains('int pane = 0,'));
    expect(lazy, contains('int col = 0,'));
    expect(lazy, contains('_paperOnStage(_pagedSlotKey(pane, page, col: col))'));
    expect(lazy, contains('_pagedPaperScale(pane, page)'));
    expect(lazy, contains('_pagedFragmentsCol = col;'));
    expect(lazy, contains('pane: pane,'));
  });
}
