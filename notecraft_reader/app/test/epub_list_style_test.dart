// CSS list-style-type / list-style 回归：只改装饰符号，不碰正文与字符索引。
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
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

ChapterContent _parse(String body, {String style = ''}) => parseChapterHtml(
  '<html><head><style>$style</style></head><body>$body</body></html>',
  basePath: 'OEBPS/text/ch1.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(ChapterContent content) => layoutChapter(
  content: content,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<String?> _markers(String body, {String style = ''}) =>
    _parse(body, style: style).blocks
        .where((Block b) => b.kind == BlockKind.listItem)
        .map((Block b) => b.marker)
        .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与层叠', () {
    test('全部支持的 list-style-type 都认，别名归一化', () {
      for (final String v in <String>[
        'disc',
        'circle',
        'square',
        'none',
        'decimal',
        'decimal-leading-zero',
        'lower-roman',
        'upper-roman',
        'lower-alpha',
        'upper-alpha',
        'lower-greek',
      ]) {
        expect(CssSheet.parseInline('list-style-type: $v').listStyleType, v);
      }
      expect(
        CssSheet.parseInline('list-style-type: lower-latin').listStyleType,
        'lower-alpha',
      );
      expect(
        CssSheet.parseInline('list-style-type: upper-latin').listStyleType,
        'upper-alpha',
      );
      expect(
        CssSheet.parseInline('list-style-type: hebrew').listStyleType,
        isNull,
      );
    });

    test('list-style 简写取出类型，含 none / inside / url', () {
      expect(
        CssSheet.parseInline('list-style: square inside').listStyleType,
        'square',
      );
      expect(
        CssSheet.parseInline('list-style: url(a.png) lower-roman')
            .listStyleType,
        'lower-roman',
      );
      expect(CssSheet.parseInline('list-style: none').listStyleType, 'none');
      expect(CssSheet.parseInline('list-style: outside').listStyleType, isNull);
    });

    test('list-style-type 能穿过 isEmpty / affectsBlock / overriddenBy', () {
      const d = CssDecl(listStyleType: 'none');
      expect(d.isEmpty, isFalse);
      expect(d.affectsBlock, isTrue);
      expect(
        CssDecl(listStyleType: 'disc').overriddenBy(d).listStyleType,
        'none',
      );
      expect(d.overriddenBy(CssDecl.empty).listStyleType, 'none');
    });

    test('从 ul/ol 继承到 li，li 自己的声明优先', () {
      final c = _parse(
        '<ol><li>甲</li><li style="list-style-type: lower-roman">乙</li></ol>',
        style: 'ol { list-style-type: upper-alpha }',
      );
      expect(c.blocks.map((b) => b.listStyleType).toList(), <String>[
        'upper-alpha',
        'lower-roman',
      ]);
      expect(c.blocks.map((b) => b.listOrdinal).toList(), <int>[1, 2]);
      expect(c.blocks.map((b) => b.marker).toList(), <String>['A.', 'ii.']);
    });
  });

  group('符号生成', () {
    test('罗马数字、字母、前导零按 ordinal 生成', () {
      expect(
        _markers(
          '<ol start="8" style="list-style-type:upper-roman">'
          '<li>八</li><li>九</li></ol>',
        ),
        <String>['VIII.', 'IX.'],
      );
      expect(
        _markers(
          '<ol start="27" style="list-style-type:lower-alpha">'
          '<li>甲</li><li>乙</li></ol>',
        ),
        <String>['aa.', 'ab.'],
      );
      expect(
        _markers(
          '<ol start="8" style="list-style-type:decimal-leading-zero">'
          '<li>八</li><li>九</li></ol>',
        ),
        <String>['08.', '09.'],
      );
      expect(
        _markers(
          '<ol start="3" style="list-style-type:lower-greek">'
          '<li>丙</li></ol>',
        ),
        <String>['γ.'],
      );
    });

    test('无序列表可改成圆点/圆圈/方块或编号', () {
      expect(
        _markers('<ul style="list-style-type:circle"><li>一</li></ul>'),
        <String>['◦'],
      );
      expect(
        _markers('<ul style="list-style-type:square"><li>一</li></ul>'),
        <String>['▪'],
      );
      expect(
        _markers(
          '<ul style="list-style-type:decimal"><li>一</li><li>二</li></ul>',
        ),
        <String>['1.', '2.'],
      );
      expect(
        _markers(
          '<ul class="x"><li>一</li></ul>',
          style: '.x{list-style-type:disc}',
        ),
        <String>['•'],
      );
    });

    test('嵌套列表各自按所在层计数，父层计数不被子层污染', () {
      final c = _parse(
        '<ol start="3"><li>父一<ul><li>子一</li><li>子二</li></ul></li>'
        '<li>父二</li></ol>',
      );
      final items = c.blocks
          .where((b) => b.kind == BlockKind.listItem)
          .toList();
      expect(items.map((b) => b.marker).toList(), <String>[
        '3.',
        '•',
        '•',
        '4.',
      ]);
      expect(items.map((b) => b.listOrdinal).toList(), <int>[3, 1, 2, 4]);
    });

    test('list-style:none 不画符号但保留正文与缩进', () async {
      final c = _parse('<ul style="list-style:none"><li>仍然缩进的项目</li></ul>');
      expect(c.blocks.single.marker, '');
      final lay = await _layout(c);
      final TextItem item = lay.pages.first.items.whereType<TextItem>().single;
      expect(item.marker, '');
      expect(item.text, '仍然缩进的项目');
      expect(item.x, greaterThan(0), reason: 'none 只去掉记号，不移除列表项的缩进');
      expect(lay.pages.first.plainText, isNot(contains('•')));
    });

    test('改动只影响 marker，plainText 与选区正文不含装饰符号', () async {
      final c = _parse(
        '<ol start="4" style="list-style-type:lower-roman">'
        '<li>丁项</li><li>戊项</li></ol>',
      );
      final lay = await _layout(c);
      final items = lay.pages
          .expand((p) => p.items)
          .whereType<TextItem>()
          .toList();
      expect(items.map((t) => t.marker).toList(), <String>['iv.', 'v.']);
      expect(items.map((t) => t.text).toList(), <String>['丁项', '戊项']);
      expect(items.every((t) => !t.text.contains('iv.')), isTrue);
    });
  });
}
