// 段页号必须与端点页号一致。
//
// 用户 2026-11-20：「有一块是不能拖动的，它还是第二段（内容：而且）呢。
// 第三段第四段还能拖，奇怪」。
//
// 存档实证：
//   seg0 page=16 但 from.p=28   ← 不一致
//   seg1 page=16 且 from.p=16   ← 一致
//   seg2 page=17 但 from.p=29   ← 不一致
//   seg3 page=29 且 from.p=29   ← 一致
//
// 旧版写回时 `page` 用旧值、`from`/`to` 用新值。全项目有 8 处按 `seg.page`
// 比较，逐处改容易漏；在唯一的读入口对齐一次，下游全部一致。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

void main() {
  group('段页号与端点页号对齐', () {
    test('读盘时 page 以 from.page 为准', () {
      final Map<String, Object?> json = <String, Object?>{
        'bk': 'b',
        'uid': 'u1',
        'text': '而且',
        'style': 'highlighter',
        'color': 0xFFFFF000,
        'segs': <Object?>[
          <String, Object?>{
            'page': 16, // ← 旧值（错）
            'text': '而且',
            'from': <String, Object?>{'p': 28, 'i': 2, 'o': 92, 'b': 14},
            'to': <String, Object?>{'p': 28, 'i': 2, 'o': 94, 'b': 14},
            'rects': <Object?>[
              <String, Object?>{'l': 0.0, 't': 0.0, 'w': 10.0, 'h': 10.0},
            ],
          },
        ],
      };
      final PagedMark? m = pagedMarkFromJson(json);
      expect(m, isNotNull);
      expect(m!.segments.first.page, 28, reason: '以 from.page 为准');
      expect(m.segments.first.from?.page, 28);
    });

    test('没有端点时保留原 page（旧存档兜底）', () {
      final Map<String, Object?> json = <String, Object?>{
        'bk': 'b',
        'uid': 'u2',
        'text': 'x',
        'style': 'highlighter',
        'color': 0xFFFFF000,
        'segs': <Object?>[
          <String, Object?>{
            'page': 16,
            'text': 'x',
            'rects': <Object?>[
              <String, Object?>{'l': 0.0, 't': 0.0, 'w': 10.0, 'h': 10.0},
            ],
          },
        ],
      };
      final PagedMark? m = pagedMarkFromJson(json);
      expect(m!.segments.first.page, 16);
    });
  });
}