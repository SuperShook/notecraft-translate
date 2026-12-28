// 投影端点解析（EPUB 拖手柄 / 高亮自愈）的源码契约。
//
// 2026-12-18 实证（real-fogg p8）：存档 from o=14/bo=107、当前排版 item 的
// blockCharOffset=null、frags=[(p1,i5,start 0),(p2,i0,start 31)]。
// · 旧 resolveHit：bo=107 当块内偏移 → 解到 76；to hint 199 → 168 截到 133
//   → PROJ rects=3 textLen=57，而存档 rects=4 textLen=92（高亮歪）。
// · 被拖过后写回的存档可能反过来：o 是当前排版、bo 是上一轮遗留。
// 修法：同一段两端同 item 且 bo 解 ≠ charOffset 解时，两解各算一份选区，
// 拿存档 rects 当裁判；写回时 bo 按当前排版重算（片段起点 + item 内偏移）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String proj = File('lib/reader/paged/paged_mark_projection.dart').readAsStringSync();
  final String sel = File('lib/reader/paged/paged_text_selection.dart').readAsStringSync();
  final String host = File('lib/hybrid_main.dart').readAsStringSync();

  test('resolveHit：支持强制 charOffset 候选；legacy 优先匹配本页那一片', () {
    expect(proj, contains('bool ignoreBlockOffset = false,'));
    expect(proj, contains('int? blockOffset = ignoreBlockOffset ? null : (h.blockCharOffset ?? hintBlockOffset);'));
    expect(proj, contains('final int relPage = h.page - slot.firstPage;'));
    expect(proj, contains('if (f.page == relPage && f.itemIndex == h.itemIndex) {'));
  });

  test('projectMark：bo 解/charOffset 解双候选 + rect 裁判；bo 解优先（平局不变）', () {
    expect(proj, contains('ignoreBlockOffset: true'));
    expect(proj, contains('_rectMatchScore(selBo?.rects, sg.rects)'));
    expect(proj, contains('_rectMatchScore(selO?.rects, sg.rects)'));
    expect(proj, contains('if (sO > sBo + 0.01) {'));
    expect(proj, contains('double _rectMatchScore(List<ui.Rect>? a, List<ui.Rect> b) {'));
  });

  test('投影带出解析后的 from/to；写回 bo 按当前排版重算（frag.start + charOffset）', () {
    expect(sel, contains('final PagedTextHit? from;'));
    expect(sel, contains('final PagedTextHit? to;'));
    expect(proj, contains('bo = f.start + r.charOffset;'));
    expect(proj, contains('from: resolved(from, rf),'));
    expect(proj, contains('to: resolved(to, rt),'));
    expect(host, contains('from: s.from ?? s.segment.from,'));
    expect(host, contains('to: s.to ?? s.segment.to,'));
  });

  test('relocate：块内偏移只和 blockStart/blockEnd 比，不再拿 item 内偏移硬减', () {
    expect(sel, contains('final int? bs = b.blockStart;'));
    expect(sel, contains('final int? be = b.blockEnd;'));
    expect(sel, contains('if (bs == null || be == null) continue;'));
    expect(sel, contains('charOffset: b.start + (bo - bs),'));
    expect(sel.contains('charOffset: bo - b.start,'), isFalse);
  });
}
