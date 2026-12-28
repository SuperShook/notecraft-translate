// 分段笔记的自愈规格：**每一段各自独立**，互不影响。
//
// 用户 2026-11-20：「分段笔记现在你确保能自愈吗？毕竟我们刚刚改成了笔记自愈
// 按照章节的字数自愈的。如果是跨段、分段在不同地方的笔记你能够确保自愈成功吗？」
//
// 答案必须由测试给出，不能靠推理。这里钉住三件事：
//   1. 每段有自己的 `blockCharOffset`，查表互不干扰；
//   2. 不同段落在不同章时，各查各的章；
//   3. 一段查不到不影响另一段（逐段独立，不是整条失败）。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_mark_projection.dart';

typedef Frag = ({int page, int start, int itemIndex});

void main() {
  group('分段笔记：每段独立自愈', () {
    test('同一块的两段：各自落到自己的片段', () {
      // 一个块跨三页：start 0 / 120 / 250。
      final List<Frag> frags = <Frag>[
        (page: 0, start: 0, itemIndex: 0),
        (page: 1, start: 120, itemIndex: 0),
        (page: 2, start: 250, itemIndex: 0),
      ];
      // 第 1 段在块内 30 字处，第 2 段在 200 字处。
      expect(pickFragment(frags, 30)?.page, 0);
      expect(pickFragment(frags, 200)?.page, 1);
      // 两段互不影响：查第 2 段不会改变第 1 段的结果。
      expect(pickFragment(frags, 30)?.page, 0);
    });

    test('不同章的两段：各查各的片段表', () {
      // 第 2 章（firstPage=100）与第 5 章（firstPage=300）各有一个块。
      final List<Frag> ch2 = <Frag>[(page: 3, start: 0, itemIndex: 1)];
      final List<Frag> ch5 = <Frag>[(page: 7, start: 0, itemIndex: 2)];
      // 章内页号 + firstPage 才是全书页号（调用方负责加）。
      expect((pickFragment(ch2, 50)?.page ?? -1) + 100, 103);
      expect((pickFragment(ch5, 50)?.page ?? -1) + 300, 307);
    });

    test('一段查不到（空表）不影响另一段', () {
      final List<Frag> good = <Frag>[(page: 1, start: 0, itemIndex: 0)];
      final List<Frag> bad = const <Frag>[];
      expect(pickFragment(bad, 10), isNull, reason: '这一段救不回来');
      expect(pickFragment(good, 10)?.page, 1, reason: '另一段照常');
    });

    test('段内偏移超出片段范围时仍归最后一片（不返回 null）', () {
      // 重排后块变短：旧偏移 500 超出新片段总长，仍应落在最后一片，
      // 而不是整段消失。
      final List<Frag> frags = <Frag>[
        (page: 0, start: 0, itemIndex: 0),
        (page: 1, start: 100, itemIndex: 0),
      ];
      expect(pickFragment(frags, 500)?.page, 1);
    });
  });
}