// HTML 列表编号属性：ol reversed/start/type、li value、ul type。
// 与 CSS list-style-type 的关系：HTML 属性只给初始记号；作者 CSS 后写者优先。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

ChapterContent _parse(String body) => parseChapterHtml(
  '<html><body>$body</body></html>',
  basePath: 'OEBPS/text/lists.xhtml',
  resolveHref: resolveHref,
);

List<Block> _lis(String body) =>
    _parse(body).blocks
        .where((Block b) => b.kind == BlockKind.listItem)
        .toList();

List<String?> _markers(String body) =>
    _lis(body).map((Block b) => b.marker).toList();

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ol reversed / start', () {
    test('reversed 从直接子项个数向下数到 1', () {
      final items = _lis('<ol reversed><li>甲</li><li>乙</li><li>丙</li></ol>');
      expect(items.map((b) => b.marker).toList(), <String>['3.', '2.', '1.']);
      expect(items.map((b) => b.listOrdinal).toList(), <int>[3, 2, 1]);
    });

    test('reversed + 显式 start 从指定数开始递减', () {
      expect(
        _markers('<ol reversed start="5"><li>甲</li><li>乙</li><li>丙</li></ol>'),
        <String>['5.', '4.', '3.'],
      );
    });

    test('普通 ol 保留起始值递增；显式负数按递减方向延续', () {
      expect(_markers('<ol start="4"><li>甲</li><li>乙</li></ol>'), <String>[
        '4.',
        '5.',
      ]);
      expect(
        _markers('<ol reversed start="-2"><li>甲</li><li>乙</li></ol>'),
        <String>['-2.', '-3.'],
      );
    });
  });

  group('li value', () {
    test('正常列表 value 改当前编号，后面从它继续递增', () {
      expect(
        _markers('<ol><li>甲</li><li value="10">乙</li><li>丙</li></ol>'),
        <String>['1.', '10.', '11.'],
      );
      expect(
        _lis('<ol><li>甲</li><li value="10">乙</li><li>丙</li></ol>')
            .map((b) => b.listOrdinal)
            .toList(),
        <int>[1, 10, 11],
      );
    });

    test('reversed 列表的 value 之后按递减方向继续', () {
      expect(
        _markers('<ol reversed><li>甲</li><li value="10">乙</li><li>丙</li></ol>'),
        <String>['3.', '10.', '9.'],
      );
    });

    test('非法/缺失 value 忽略；ul 的 value 不改变符号', () {
      expect(
        _markers('<ol><li value="x">甲</li><li value="">乙</li><li>丙</li></ol>'),
        <String>['1.', '2.', '3.'],
      );
      expect(_markers('<ul><li value="8">甲</li><li>乙</li></ul>'), <String>[
        '•',
        '•',
      ]);
    });
  });

  group('type 提示与 CSS 优先级', () {
    test('ol type=1/a/A/i/I 产生对应初始记号', () {
      expect(
        _markers('<ol type="a" start="2"><li>甲</li><li>乙</li></ol>'),
        <String>['b.', 'c.'],
      );
      expect(
        _markers('<ol type="A" start="2"><li>甲</li><li>乙</li></ol>'),
        <String>['B.', 'C.'],
      );
      expect(
        _markers('<ol type="i" start="4"><li>甲</li><li>乙</li></ol>'),
        <String>['iv.', 'v.'],
      );
      expect(
        _markers('<ol type="I" start="4"><li>甲</li><li>乙</li></ol>'),
        <String>['IV.', 'V.'],
      );
      expect(_markers('<ol type="1" start="7"><li>甲</li></ol>'), <String>[
        '7.',
      ]);
    });

    test('ul type=circle/square/disc 只影响记号，不改变正文', () {
      expect(_markers('<ul type="circle"><li>甲</li></ul>'), <String>['◦']);
      expect(_markers('<ul type="square"><li>甲</li><li>乙</li></ul>'), <String>[
        '▪',
        '▪',
      ]);
      expect(_markers('<ul type="disc"><li>甲</li></ul>'), <String>['•']);
      expect(
        _parse('<ul type="square"><li>甲</li></ul>').blocks.single.plainText,
        '甲',
      );
    });

    test('作者 CSS list-style-type 覆盖 HTML type；none 也生效', () {
      final c = _parse(
        '<ol type="a" class="roman"><li>甲</li><li>乙</li></ol>'
        '<ul type="square" style="list-style-type:none"><li>丙</li></ul>',
      );
      final items = c.blocks
          .where((b) => b.kind == BlockKind.listItem)
          .toList();
      // 该夹具没有 <style>，下面单独用 style 标签验证会覆盖。
      expect(items[0].marker, 'a.');
      final styled = parseChapterHtml(
        '<html><head><style>.roman{list-style-type:upper-roman}'
        '.hide{list-style-type:none}</style></head><body>'
        '<ol type="a" class="roman"><li>甲</li><li>乙</li></ol>'
        '<ul type="square" class="hide"><li>丙</li></ul></body></html>',
        basePath: 'OEBPS/text/lists.xhtml',
        resolveHref: resolveHref,
      );
      final its = styled.blocks
          .where((Block b) => b.kind == BlockKind.listItem)
          .toList();
      expect(its.map((b) => b.marker).toList(), <String>['I.', 'II.', '']);
      expect(its.map((b) => b.listStyleType).toList(), <String?>[
        'upper-roman',
        'upper-roman',
        'none',
      ]);
      expect(its.map((b) => b.plainText).toList(), <String>['甲', '乙', '丙']);
    });
  });

  group('嵌套与输出', () {
    test('父 reversed 计数只数父列表自己的直接 li，子列表单独计数', () {
      final items = _lis(
        '<ol reversed><li>父一<ol reversed><li>子一</li><li>子二</li></ol></li>'
        '<li>父二</li></ol>',
      );
      expect(items.map((b) => b.marker).toList(), <String>[
        '2.',
        '2.',
        '1.',
        '1.',
      ]);
      expect(items.map((b) => b.level).toList(), <int>[1, 2, 2, 1]);
    });

    test('reversed 与非十进制 type 同用；跨页正文仍不含装饰记号', () async {
      final c = _parse(
        '<ol reversed type="I"><li>甲</li><li>乙</li><li>丙</li></ol>',
      );
      expect(c.blocks.map((b) => b.marker).toList(), <String>[
        'III.',
        'II.',
        'I.',
      ]);
      final l = await _layout(c);
      final items = l.pages
          .expand((p) => p.items)
          .whereType<TextItem>()
          .toList();
      expect(items.map((t) => t.text).toList(), <String>['甲', '乙', '丙']);
      expect(items.every((t) => !t.text.contains('.')), isTrue);
    });
  });
}
