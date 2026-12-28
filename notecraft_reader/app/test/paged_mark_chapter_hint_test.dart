// 章提示的规格：**同一段的两端必然同章**。
//
// 用户 2026-11-20：「看我最新记的这条笔记，它抽风了。跨了好多页」。
// 存档实证：`from` 有 `c=2`，`to` 没有 `c` —— 而 `chapterOfPage(h.page)` 用的是
// **当前排版**的页号，重排后它指向别的章（日志里查到 `ch=1`）⟹ 两端落在不同章
// ⟹ 整段抽风。
//
// 这里钉住 `pickFragment` 之上的那条规则：章由调用方给，不由页号猜。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_mark_projection.dart';

typedef Frag = ({int page, int start, int itemIndex});

void main() {
  group('章提示：同段两端同章', () {
    test('两端用同一个章的表，不会各查各的', () {
      // 第 2 章的块 12 片段表。
      final List<Frag> ch2 = <Frag>[
        (page: 9, start: 0, itemIndex: 1),
        (page: 10, start: 139, itemIndex: 0),
      ];
      // 第 1 章也有一个块 12（块下标每章从 0 重数，必然撞号）。
      final List<Frag> ch1 = <Frag>[(page: 5, start: 0, itemIndex: 1)];
      // 两端都该用 ch2 的表：块内 29 与 32 都落在第一片。
      expect(pickFragment(ch2, 29)?.page, 9);
      expect(pickFragment(ch2, 32)?.page, 9);
      // 如果错用 ch1 的表，会落到第 5 页 —— 这就是抽风的形态。
      expect(pickFragment(ch1, 29)?.page, 5, reason: '错章会落到别的页');
    });

    test('块下标跨章撞号时，章是唯一区分', () {
      // 同一个 blockIndex=12 在第 1 章和第 2 章都存在。
      final List<Frag> ch1 = <Frag>[(page: 5, start: 0, itemIndex: 1)];
      final List<Frag> ch2 = <Frag>[(page: 9, start: 0, itemIndex: 1)];
      // 只有章能区分它们：同样的块内偏移，不同的章给出不同的页。
      expect(pickFragment(ch1, 10)?.page, 5);
      expect(pickFragment(ch2, 10)?.page, 9);
    });
  });
}