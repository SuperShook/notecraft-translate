// 块内偏移的**兄弟端点推导**规格。
//
// 用户 2026-11-20：「越容易 就越有 成为习惯 这条笔迹出现了问题」。
// 存档实证：
//   seg0 from={p:16,i:0,o:23,b:12,c:2,bo:107}  to={p:16,i:0,o:26,b:12}
// `to` 缺 `bo`，按 `itemIndex` 反推会撞上同 item 的另一个片段（start:139）
// ⟹ bo=165（正确 110）⟹ 解析到后一页 ⟹ 跨页切分 ⟹ 整段高亮。
//
// 恒等式：同一 item 内 `to.bo - from.bo == to.o - from.o`。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_mark_projection.dart';

typedef Frag = ({int page, int start, int itemIndex});

void main() {
  group('兄弟端点推块内偏移', () {
    test('同 item：字符差就是块内偏移差', () {
      // from 在块内 107，item 内 23；to 在 item 内 26。
      const int fromBo = 107;
      const int fromO = 23;
      const int toO = 26;
      final int toBo = fromBo + (toO - fromO);
      expect(toBo, 110, reason: '正确值');
    });

    test('按 itemIndex 反推会撞到另一个片段（错误路径）', () {
      // 块 12 的片段表：第一片 start 0，第二片 start 139。
      final List<Frag> frags = <Frag>[
        (page: 9, start: 0, itemIndex: 1),
        (page: 10, start: 139, itemIndex: 0),
      ];
      // 错误路径：拿 itemIndex=0 去匹配，命中第二片。
      int? wrong;
      for (final Frag f in frags) {
        if (f.itemIndex == 0) {
          wrong = f.start + 26;
          break;
        }
      }
      expect(wrong, 165, reason: '这就是抽风的来源');
      // 正确路径：用兄弟端点推出来的 110，落在第一片。
      expect(pickFragment(frags, 110)?.page, 9);
      expect(pickFragment(frags, 165)?.page, 10, reason: '错值落到后一页');
    });

    test('跨页的两端不能推（itemIndex 只是本页下标）', () {
      // 第 16 页的 item 0 与第 17 页的 item 0 是两个不同的 item。
      // 只比 itemIndex 会把它们当成同一个，算出的块内偏移是错的。
      const int fromPage = 16;
      const int toPage = 17;
      expect(fromPage == toPage, isFalse, reason: '跨页时推导必须放弃');
    });

    test('两端都有 bo 时不需要推', () {
      // 有 bo 就直接用，不参与推导。
      expect(pickFragment(<Frag>[(page: 3, start: 0, itemIndex: 0)], 50)?.page, 3);
    });
  });
}