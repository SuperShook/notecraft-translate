import 'package:flutter_ocr/ocr/page_number_column.dart';
import 'package:flutter_test/flutter_test.dart';

class _B {
  _B(this.text, this.x0, this.x1, this.y0, this.y1);
  final String text;
  final double x0;
  final double x1;
  final double y0;
  final double y1;
}

List<double> _bb(_B b) => <double>[b.x0, b.y0, b.x1, b.y1];
String _tx(_B b) => b.text;

/// 左栏一行：标题从 35 起、页码右对齐到 276。
_B _left(String title, String num, double y) => _B(title, 35, 265, y, y + 12);
_B _leftNum(String num, double y) => _B(num, 266, 276, y, y + 12);
_B _right(String title, String num, double y) => _B(title, 303, 535, y, y + 12);
_B _rightNum(String num, double y) => _B(num, 545, 555, y, y + 12);

void main() {
  group('hasPageNumberColumns 闸门', () {
    test('两列页码 -> true', () {
      final items = <_B>[
        for (var i = 0; i < 4; i++) ...[
          _left('L$i', '${i + 1}', 100.0 + i * 20),
          _leftNum('${i + 1}', 100.0 + i * 20),
          _right('R$i', '${i + 10}', 100.0 + i * 20),
          _rightNum('${i + 10}', 100.0 + i * 20),
        ],
      ];
      expect(hasPageNumberColumns(items, bbox: _bb, text: _tx), isTrue);
    });

    test('正文页没有右对齐页码列 -> false', () {
      final items = <_B>[
        for (var i = 0; i < 12; i++)
          _B('正文第 $i 行的一段普通文字', 35, 265 + (i % 2) * 240, 100.0 + i * 20, 112.0 + i * 20),
      ];
      expect(hasPageNumberColumns(items, bbox: _bb, text: _tx), isFalse);
    });
  });

  group('orderTwoColumnTocPage', () {
    test('居中页眉排在最前，然后左栏、再右栏', () {
      final items = <_B>[
        // 故意按「错乱的」顺序喂进去：左栏前两行、目录标题、右栏前两行、左栏其余
        _left('第1章 甲', '1', 100),
        _leftNum('1', 100),
        _left('第2章 乙', '7', 120),
        _leftNum('7', 120),
        _B('目 录', 251, 339, 60, 84),
        _right('第9章 癸', '150', 100),
        _rightNum('150', 100),
        _right('第10章 子', '198', 120),
        _rightNum('198', 120),
        _left('第3章 丙', '23', 140),
        _leftNum('23', 140),
        _right('第11章 丑', '212', 140),
        _rightNum('212', 140),
      ];
      final out = orderTwoColumnTocPage(items,
          bbox: _bb, text: _tx);
      expect(out.length, items.length);
      expect(out.first.text, '目 录');
      final titles = <String>[
        for (final _B b in out)
          if (b.text.startsWith('第')) b.text,
      ];
      // 左栏（1,2,3）先在，然后右栏（9,10,11）
      expect(titles, <String>['第1章 甲', '第2章 乙', '第3章 丙', '第9章 癸', '第10章 子', '第11章 丑']);
    });

    test('单列页码（单栏目录）原样返回', () {
      final items = <_B>[
        for (var i = 0; i < 5; i++) ...[
          _B('第${i + 1}章', 35, 400, 100.0 + i * 20, 112.0 + i * 20),
          _B('${i + 1}', 480, 490, 100.0 + i * 20, 112.0 + i * 20),
        ],
      ];
      final out = orderTwoColumnTocPage(items, bbox: _bb, text: _tx);
      expect(out.map((e) => e.text).toList(), items.map((e) => e.text).toList());
    });

    test('两簇页码挤在同一侧（栏宽接近整页）时放弃重排', () {
      final items = <_B>[
        for (var i = 0; i < 6; i++) ...[
          _B('条目$i', 35, 500, 100.0 + i * 20, 112.0 + i * 20),
          _B('${i + 1}', 508, 518, 100.0 + i * 20, 112.0 + i * 20),
        ],
      ];
      final out = orderTwoColumnTocPage(items, bbox: _bb, text: _tx);
      expect(out.map((e) => e.text).toList(), items.map((e) => e.text).toList());
    });

    test('元素一个都不丢', () {
      final items = <_B>[
        for (var i = 0; i < 8; i++) ...[
          _left('L$i', '${i + 1}', 100.0 + i * 20),
          _leftNum('${i + 1}', 100.0 + i * 20),
          _right('R$i', '${i + 50}', 100.0 + i * 20),
          _rightNum('${i + 50}', 100.0 + i * 20),
        ],
      ];
      final out = orderTwoColumnTocPage(items, bbox: _bb, text: _tx);
      expect(out.length, items.length);
      expect(out.toSet().length, items.toSet().length);
    });
  });
}
