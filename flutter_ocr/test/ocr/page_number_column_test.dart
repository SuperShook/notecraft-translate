import 'package:flutter_ocr/ocr/page_number_column.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一条最小可用的假 span：文本 + 包围盒。
class _S {
  _S(this.text, this.box);
  final String text;
  final List<double> box;
}

_S s(String t, double x0, double y0, double x1, double y1) =>
    _S(t, <double>[x0, y0, x1, y1]);

List<_S> run(List<_S> items) => coherePageNumberColumns<_S>(
      items,
      bbox: (x) => x.box,
      text: (x) => x.text,
    );

void main() {
  group('coherePageNumberColumns', () {
    test('右对齐页码列被拉回各自那一行', () {
      // 三行标题（x 到 250）+ 一列右对齐页码（x1 都在 265）
      final items = <_S>[
        s('第一章 绪论', 40, 100, 250, 112),
        s('第二章 方法', 40, 120, 250, 132),
        s('第三章 结果', 40, 140, 250, 152),
        s('1', 255, 100, 265, 112),
        s('17', 251, 120, 265, 132),
        s('203', 247, 140, 265, 152),
      ];
      final out = run(items);
      expect(out.map((e) => e.text).toList(),
          <String>['第一章 绪论', '1', '第二章 方法', '17', '第三章 结果', '203']);
    });

    test('正文页的行首序号（左对齐）一个都不动', () {
      final items = <_S>[
        s('1.', 40, 100, 48, 112),
        s('2.', 40, 120, 48, 132),
        s('10.', 40, 140, 52, 152),
        s('正文第一行', 60, 100, 300, 112),
        s('正文第二行', 60, 120, 300, 132),
        s('正文第三行', 60, 140, 300, 152),
      ];
      final out = run(items);
      expect(out.map((e) => e.text).toList(),
          items.map((e) => e.text).toList());
    });

    test('右栏页码不会被左栏同一行的标题抢走（跨栏护栏）', () {
      // 左栏三行 + 右栏三行同高；右栏页码只该认右栏的标题。
      final items = <_S>[
        s('左一', 40, 100, 250, 112),
        s('左二', 40, 120, 250, 132),
        s('左三', 40, 140, 250, 152),
        s('右一', 320, 100, 515, 112),
        s('右二', 320, 120, 515, 132),
        s('右三', 320, 140, 515, 152),
        s('11', 525, 100, 535, 112),
        s('12', 525, 120, 535, 132),
        s('13', 525, 140, 535, 152),
      ];
      final out = run(items).map((e) => e.text).toList();
      expect(out.indexOf('11'), out.indexOf('右一') + 1);
      expect(out.indexOf('12'), out.indexOf('右二') + 1);
      expect(out.indexOf('13'), out.indexOf('右三') + 1);
      // 左栏的顺序必须原样保留（页码没有塞进来）
      expect(out.sublist(0, 3), <String>['左一', '左二', '左三']);
    });

    test('不足 3 个短数字时不动', () {
      final items = <_S>[
        s('第一章', 40, 100, 250, 112),
        s('1', 255, 100, 265, 112),
        s('2', 255, 120, 265, 132),
      ];
      expect(run(items).map((e) => e.text).toList(),
          items.map((e) => e.text).toList());
    });

    test('超过 4 位的数字不当页码', () {
      final items = <_S>[
        s('第一章', 40, 100, 250, 112),
        s('第二章', 40, 120, 250, 132),
        s('第三章', 40, 140, 250, 152),
        s('12345', 245, 100, 265, 112),
        s('54321', 245, 120, 265, 132),
        s('99999', 245, 140, 265, 152),
      ];
      expect(run(items).map((e) => e.text).toList(),
          items.map((e) => e.text).toList());
    });

    test('找不到同一行的左邻：页码原地不动，元素一个不丢', () {
      final items = <_S>[
        s('第一章', 40, 100, 250, 112),
        s('第二章', 40, 120, 250, 132),
        s('第三章', 40, 140, 250, 152),
        s('7', 255, 400, 265, 412),
        s('8', 255, 420, 265, 432),
        s('9', 255, 440, 265, 452),
      ];
      final out = run(items);
      expect(out.length, items.length);
      expect(out.toSet(), items.toSet());
      expect(out.map((e) => e.text).toList(),
          items.map((e) => e.text).toList());
    });

    test('两栏各一列页码：各自跟着自己栏的行', () {
      final items = <_S>[
        s('左一', 40, 100, 250, 112),
        s('左二', 40, 120, 250, 132),
        s('左三', 40, 140, 250, 152),
        s('右一', 320, 100, 520, 112),
        s('右二', 320, 120, 520, 132),
        s('右三', 320, 140, 520, 152),
        s('11', 255, 100, 265, 112),
        s('12', 255, 120, 265, 132),
        s('13', 255, 140, 265, 152),
        s('21', 535, 100, 545, 112),
        s('22', 535, 120, 545, 132),
        s('23', 535, 140, 545, 152),
      ];
      final out = run(items).map((e) => e.text).toList();
      expect(out.indexOf('11'), out.indexOf('左一') + 1);
      expect(out.indexOf('12'), out.indexOf('左二') + 1);
      expect(out.indexOf('13'), out.indexOf('左三') + 1);
      expect(out.indexOf('21'), out.indexOf('右一') + 1);
      expect(out.indexOf('22'), out.indexOf('右二') + 1);
      expect(out.indexOf('23'), out.indexOf('右三') + 1);
    });
  });
}
