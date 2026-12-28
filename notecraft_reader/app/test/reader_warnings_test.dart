// 阅读器「这本书有几处读不出来」角标的回归测试。
//
// 这一格的全部信息就是「几条、分别是什么」—— 去重和计数写错了不会崩，
// 只会让读者看不懂（比如把 300 张挂掉的图逐条列出来），所以它值得一个测试。
//
// 要防的三件事：
//   1. 顺序：解析器是按书的顺序报的，那个顺序就是「哪一章出的问题」。
//      用 Map 去重时很容易顺手按 key 排序，那样就从「第一章的图挂了」变成
//      「名字字典序第一的图挂了」，诊断价值直接归零。
//   2. 计数：重的要合并成一条 ×N，不能各占一行。
//   3. 只出现一次的不带 ×1（多余的噪音）。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/reader_chrome.dart';

void main() {
  group('warnings 去重与计数', () {
    test('重的合并成一条，第一次出现的位置不变', () {
      final g = groupWarnings(<String>[
        '图片未能显示：a.png',
        '跳过无法光栅化的内联 SVG（里面没有位图）',
        '图片未能显示：a.png',
        '图片未能显示：a.png',
      ]);

      expect(g.length, 2);
      expect(g[0].message, '图片未能显示：a.png');
      expect(g[0].count, 3);
      expect(g[1].message, '跳过无法光栅化的内联 SVG（里面没有位图）');
      expect(g[1].count, 1);
    });

    test('顺序按第一次出现，不按字典序', () {
      final g = groupWarnings(<String>['z 章的问题', 'a 章的问题', 'z 章的问题']);
      expect(g.map((e) => e.message).toList(), <String>['z 章的问题', 'a 章的问题']);
      expect(g.map((e) => e.count).toList(), <int>[2, 1]);
    });

    test('空输入给空列表，不给一个「0 处」的假条目', () {
      expect(groupWarnings(const <String>[]), isEmpty);
    });

    test('完全相同的一串会被合到一条上', () {
      final many = List<String>.filled(200, '图片未能显示：x.png');
      final g = groupWarnings(many);
      expect(g.length, 1);
      expect(g.single.count, 200);
    });
  });
}
