// 笔记自愈的**核心查表逻辑**单测。
//
// 为什么只测这一层：`resolveHit` 依赖 `EpubBookSource`（要真书才能构造），
// 而自愈的全部要害就是「块内偏移 → 哪一页」这一次查表。把它抽成纯函数
// `pickFragment` 之后，就能用假数据钉住行为 —— 不再靠「改完让用户试」。
//
// 用户 2026-11-20：「都按照章节来算了那你为啥不直接记下你是第几个字到第几个
// 字呢？」—— 这些用例就是那个「第几个字」的规格。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_mark_projection.dart';

typedef Frag = ({int page, int start, int itemIndex});

void main() {
  group('pickFragment：块内偏移 → 片段', () {
    test('单片段：任何偏移都落它', () {
      final List<Frag> frags = <Frag>[(page: 0, start: 0, itemIndex: 2)];
      expect(pickFragment(frags, 0)?.page, 0);
      expect(pickFragment(frags, 7)?.page, 0);
      expect(pickFragment(frags, 999)?.page, 0);
    });

    test('跨页：偏移落在第二个片段就返回第二页', () {
      final List<Frag> frags = <Frag>[
        (page: 3, start: 0, itemIndex: 1),
        (page: 4, start: 120, itemIndex: 0),
      ];
      expect(pickFragment(frags, 0)?.page, 3);
      expect(pickFragment(frags, 119)?.page, 3);
      expect(pickFragment(frags, 120)?.page, 4, reason: '边界归后一片');
      expect(pickFragment(frags, 500)?.page, 4);
    });

    test('三片段：中间那一片', () {
      final List<Frag> frags = <Frag>[
        (page: 0, start: 0, itemIndex: 0),
        (page: 1, start: 100, itemIndex: 0),
        (page: 2, start: 250, itemIndex: 0),
      ];
      expect(pickFragment(frags, 99)?.page, 0);
      expect(pickFragment(frags, 100)?.page, 1);
      expect(pickFragment(frags, 249)?.page, 1);
      expect(pickFragment(frags, 250)?.page, 2);
    });

    test('空表返回 null（不崩）', () {
      expect(pickFragment(const <Frag>[], 0), isNull);
    });

    test('偏移小于所有 start 时返回 null（数据异常，不猜）', () {
      final List<Frag> frags = <Frag>[(page: 0, start: 50, itemIndex: 0)];
      expect(pickFragment(frags, 10), isNull);
    });

    test('片段顺序打乱也能选对（按 start 比较，不按下标）', () {
      final List<Frag> frags = <Frag>[
        (page: 2, start: 250, itemIndex: 0),
        (page: 0, start: 0, itemIndex: 0),
        (page: 1, start: 100, itemIndex: 0),
      ];
      expect(pickFragment(frags, 150)?.page, 1);
    });
  });
}