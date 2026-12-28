import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

/// 「点高亮」的命中判定：**行间空行也算点中，但不能外扩**。
///
/// 这一组测试钉住的是一条容易被后人改坏的语义 —— 用整段外接框判命中时，
/// 行距很大的页面会让整片区域都变成可点（用户明确担心过这一点）。
void main() {
  PagedMark markWith(List<ui.Rect> rows) => PagedMark(
        segments: <PagedMarkSegment>[
          PagedMarkSegment(page: 0, rects: rows),
        ],
        text: 'x',
        style: PagedMarkStyle.highlighter,
        color: const ui.Color(0xFFFFF3B0),
      );

  // 两行，行距被放得很大（行高 12，缝 40）。
  final List<ui.Rect> sparse = <ui.Rect>[
    const ui.Rect.fromLTWH(20, 100, 200, 12),
    const ui.Rect.fromLTWH(20, 152, 200, 12),
  ];

  test('1. 点在某一行上 → 命中', () {
    final List<PagedMark> marks = <PagedMark>[markWith(sparse)];
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 106)), isNotNull);
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 158)), isNotNull);
  });

  test('2. 点在两行之间的内部缝隙 → 命中（用户要求）', () {
    final List<PagedMark> marks = <PagedMark>[markWith(sparse)];
    // y=130 正落在 112..152 的缝里，x 在两行交集内。
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 130)), isNotNull);
  });

  test('3. 行距再大也不外扩：首行以上 / 末行以下 → 不命中', () {
    final List<PagedMark> marks = <PagedMark>[markWith(sparse)];
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 90)), isNull,
        reason: '首行以上不是内部缝隙');
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 180)), isNull,
        reason: '末行以下不是内部缝隙');
  });

  test('4. 缝隙里但横向跑出两行交集 → 不命中', () {
    final List<PagedMark> marks = <PagedMark>[markWith(sparse)];
    expect(pagedMarkAt(marks, 0, const ui.Offset(5, 130)), isNull,
        reason: 'x 在行外，不该因为行距大就整片可点');
    expect(pagedMarkAt(marks, 0, const ui.Offset(400, 130)), isNull);
  });

  test('5. 单行标记没有缝隙：行外一律不命中', () {
    final List<PagedMark> one = <PagedMark>[
      markWith(<ui.Rect>[const ui.Rect.fromLTWH(20, 100, 200, 12)]),
    ];
    expect(pagedMarkAt(one, 0, const ui.Offset(100, 106)), isNotNull);
    expect(pagedMarkAt(one, 0, const ui.Offset(100, 130)), isNull);
  });

  test('6. 两行横向不重叠（如两端对齐的短行）→ 不连通', () {
    final List<PagedMark> marks = <PagedMark>[
      markWith(<ui.Rect>[
        const ui.Rect.fromLTWH(20, 100, 60, 12),
        const ui.Rect.fromLTWH(160, 152, 60, 12),
      ]),
    ];
    expect(pagedMarkAt(marks, 0, const ui.Offset(100, 130)), isNull,
        reason: '两行 x 无交集，中间那段不属于这条笔记');
  });
}
