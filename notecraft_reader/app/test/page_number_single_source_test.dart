// 页号：`_pdfPages` 与 `_epubPages` 投影到**同一个字段**（`_slots[si].page`）。
//
// 这条测试钉住「它们不可能分叉」这个事实 —— 因为旧存档里真的出现过
// `pdfPages=[17,5,5,5]` 与 `epubPages=[0,0,0,0]` 并存（读档按格式只读一个，
// 另一个键变成脏数据）。现在存档只写「这个格式那一个键」。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

void main() {
  test('ReadingState.page 是唯一页号字段（不存在 pdfPage / epubPage 两个）', () {
    const ReadingState s = ReadingState(page: 7);
    expect(s.toJson()['p'], 7);
    // 序列化只有一个页号键 'p' —— 没有按格式分家的两套页号。
    final Map<String, Object?> j = s.toJson();
    expect(j.containsKey('p'), isTrue);
    expect(j.containsKey('pdfPage'), isFalse);
    expect(j.containsKey('epubPage'), isFalse);
  });

  test('copyWith(page:) 是唯一改页号的方式', () {
    const ReadingState s = ReadingState(page: 1, zoom: 2.0);
    final ReadingState t = s.copyWith(page: 9);
    expect(t.page, 9);
    expect(t.zoom, 2.0, reason: '改页号不许影响别的字段');
  });

  test('负页号被 sanitized 夹回 0（读旧存档的防御）', () {
    expect(const ReadingState(page: -3).sanitized().page, 0);
  });
}