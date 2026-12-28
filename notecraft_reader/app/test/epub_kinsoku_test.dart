// 中文行首 / 行末禁则的回归测试。
//
// 钉的是「断点会不会把标点丢到行首、把前引号留在行末」这一条：屏幕上看起来
// 只是标点位置不对，但它是整段重排的输入，所以这里只比字符下标，不看观感。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_kinsoku.dart';

void main() {
  group('字符表', () {
    test('① 两张禁则表的内容与规格逐字一致', () {
      const start = '、。，．：；！？）」』】》〉…‥ー々ゝゞ・';
      const end = '（「『【《〈';
      expect(kNoLineStart.length, start.length);
      for (final c in start.split('')) {
        expect(kNoLineStart.contains(c), isTrue, reason: '行首禁则漏了 $c');
      }
      expect(kNoLineEnd.length, end.length);
      for (final c in end.split('')) {
        expect(kNoLineEnd.contains(c), isTrue, reason: '行末禁则漏了 $c');
      }
      // 两张表不许相交：相交的话挪一格会立刻触发另一条规则，来回打转。
      for (final c in kNoLineEnd) {
        expect(kNoLineStart.contains(c), isFalse, reason: '$c 同时在两张表里');
      }
    });
  });

  group('canBreakBefore', () {
    test('② 正常汉字 / ASCII 之间可以断', () {
      expect(canBreakBefore('你', '好'), isTrue);
      expect(canBreakBefore('a', 'b'), isTrue);
      expect(canBreakBefore('', '你'), isTrue);
      expect(canBreakBefore('你', ''), isTrue);
    });

    test('③ 行首禁则：下一个字是禁则字符就不能断', () {
      expect(canBreakBefore('好', '。'), isFalse);
      expect(canBreakBefore('话', '」'), isFalse);
      expect(canBreakBefore('x', '、'), isFalse);
      expect(canBreakBefore('走', '…'), isFalse);
    });

    test('④ 行末禁则：上一个字是禁则字符就不能断', () {
      expect(canBreakBefore('「', '你'), isFalse);
      expect(canBreakBefore('（', '他'), isFalse);
      expect(canBreakBefore('《', '书'), isFalse);
    });
  });

  group('adjustBreakIndex', () {
    test('⑤ 行首禁则：句号留在上一行', () {
      // 「你好。」断在句号前 = 句号落到行首，往后挪一格，句号留在上一行。
      expect(adjustBreakIndex('你好。', 2), 3);
      expect(adjustBreakIndex('你好。世界', 2), 3);
    });

    test('⑥ 行末禁则：前引号带到下一行', () {
      // 「他说：「」断在前引号后 = 前引号留在行末，往前挪一格，带到下一行。
      expect(adjustBreakIndex('他说：「你好」', 4), 3);
      // 「你好「『世界」断在开引号后：两个行末禁则要挪两格。
      expect(adjustBreakIndex('你好「『世界', 4), 2);
    });

    test('⑦ 连续禁则：挪到上限就停，剩下的不追', () {
      // 两个连续行首禁则：挪两格就干净了。
      expect(adjustBreakIndex('你好。，世界', 2), 4);
      // 三个连续行首禁则：上限 2 个字，第三格留在原地（剩余由排版器兜底）。
      expect(adjustBreakIndex('你好。，、世界', 2), 4);
      // 行首 + 行末混在断点两侧：挪一格就满足，不会来回打转。
      expect(adjustBreakIndex('好。「世界', 1), 2);
    });

    test('⑧ 断点在 0 与末尾：夹紧后原样返回', () {
      expect(adjustBreakIndex('你好世界', 0), 0);
      expect(adjustBreakIndex('你好世界', 4), 4);
      expect(adjustBreakIndex('。你好', 0), 0);
      expect(adjustBreakIndex('你好「', 3), 3);
      // 越界夹紧。
      expect(adjustBreakIndex('你好世界', -5), 0);
      expect(adjustBreakIndex('你好世界', 99), 4);
      expect(adjustBreakIndex('你好。', 99), 3);
    });

    test('⑨ 纯 ASCII 原样返回', () {
      const text = 'Hello, world. Good luck!';
      for (var i = 0; i <= text.length; i++) {
        expect(adjustBreakIndex(text, i), i, reason: 'ASCII 断点 $i 被挪了');
      }
    });

    test('⑩ 空串：恒返回 0', () {
      expect(adjustBreakIndex('', 0), 0);
      expect(adjustBreakIndex('', 5), 0);
      expect(adjustBreakIndex('', -3), 0);
    });
  });
}
