// CSS text-transform：显示-case 变换不改字符数、不增占位符，块内偏移仍一一对应。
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
  typo: EbookTypo.forLanguage('en'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _items(ChapterLayout l) => <TextItem>[
  for (final page in l.pages)
    for (final item in page.items)
      if (item is TextItem) item,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与继承', () {
    test('五个关键字直接认，未支持的值忽略', () {
      for (final String v in <String>[
        'uppercase',
        'lowercase',
        'capitalize',
        'full-width',
        'none',
      ]) {
        expect(CssSheet.parseInline('text-transform: $v').textTransform, v);
      }
      for (final String v in <String>['full-size-kana', 'auto', 'upper']) {
        expect(
          CssSheet.parseInline('text-transform: $v').textTransform,
          isNull,
        );
      }
    });

    test('text-transform 穿过 isEmpty / affectsBlock / overriddenBy', () {
      const CssDecl d = CssDecl(textTransform: 'none');
      expect(d.isEmpty, isFalse);
      expect(d.affectsBlock, isTrue);
      expect(
        const CssDecl(textTransform: 'uppercase').overriddenBy(d).textTransform,
        'none',
      );
      expect(d.overriddenBy(CssDecl.empty).textTransform, 'none');
    });

    test('继承给子块；子元素显式 none 能压掉父的 uppercase', () {
      final c = _parse(
        '<div class="up"><p>外层</p><p class="none">内层</p></div>',
        style: '.up{text-transform:uppercase}.none{text-transform:none}',
      );
      expect(c.blocks.map((b) => b.textTransform).toList(), <String>[
        'uppercase',
        'none',
      ]);
    });
  });

  group('显示变换与偏移不变量', () {
    test('uppercase / lowercase 改显示文本，长度与原文完全相同', () async {
      final upC = _parse(
        '<p>Hello, mixed Case 123!</p>',
        style: 'p{text-transform:uppercase}',
      );
      final up = _items(await _layout(upC)).single;
      expect(up.text, 'HELLO, MIXED CASE 123!');
      expect(up.text.length, 'Hello, mixed Case 123!'.length);
      expect(
        upC.blocks.single.plainText,
        'Hello, mixed Case 123!',
        reason: '解析出的原文 run 不改写',
      );

      final low = _items(
        await _layout(
          _parse('<p>MiXeD 42</p>', style: 'p{text-transform:lowercase}'),
        ),
      ).single;
      expect(low.text, 'mixed 42');
      expect(low.text.length, 'MiXeD 42'.length);
    });

    test('full-width 将可打印 ASCII 与空格一对一换成全角；长度、原文、锚点不变', () async {
      const String original = 'Abc xyz 09!?~ 中文ＡＢ';
      final ChapterContent c = _parse(
        '<p>$original</p>',
        style: 'p{text-transform:full-width}',
      );
      final TextItem it = _items(await _layout(c)).single;
      expect(it.text, 'Ａｂｃ　ｘｙｚ　０９！？～　中文ＡＢ');
      expect(it.text.length, original.length);
      expect(it.text.codeUnits.length, original.codeUnits.length);
      expect(c.blocks.single.plainText, original);
      // 已全角字符与代理对不重复映射、不拆码元。
      final TextItem emoji = _items(
        await _layout(
          _parse('<p>😀a</p>', style: 'p{text-transform:full-width}'),
        ),
      ).single;
      expect(emoji.text, '😀ａ');
      expect(emoji.text.length, '😀a'.length);
    });

    test('同一段内 span 各自应用五种 text-transform；none 压掉父级继承', () async {
      final ChapterContent c = _parse(
        '<p>a<span class="up">b c</span>|<span class="low">D E</span>|'
        '<span class="cap">hello world</span>|<span class="fw">x 1!</span>|'
        '<span class="plain">Yz</span></p>'
        '<p class="up">a<span class="plain">b</span>c</p>',
        style:
            '.up{text-transform:uppercase}.low{text-transform:lowercase}'
            '.cap{text-transform:capitalize}.fw{text-transform:full-width}'
            '.plain{text-transform:none}',
      );
      final List<TextItem> its = _items(await _layout(c));
      expect(its[0].text, 'aB C|d e|Hello World|ｘ　１！|Yz');
      expect(its[1].text, 'AbC');
      expect(its[0].runs.map((TextRun r) => r.textTransform).toSet(), <String?>{
        null,
        'uppercase',
        'lowercase',
        'capitalize',
        'full-width',
        'none',
      });
      expect(its[0].text.length, 'ab c|D E|hello world|x 1!|Yz'.length);
      expect(c.blocks[0].plainText, 'ab c|D E|hello world|x 1!|Yz');
      expect(c.blocks[1].plainText, 'abc');
    });

    test('full-width 可被后代 none 覆盖，且仅作用于拥有该样式的 span', () async {
      final ChapterContent c = _parse(
        '<div class="fw"><p>ab <span class="plain">cd</span></p>'
        '<p>ef</p></div>',
        style: '.fw{text-transform:full-width}.plain{text-transform:none}',
      );
      final List<TextItem> its = _items(await _layout(c));
      expect(its.map((TextItem i) => i.text).toList(), <String>[
        'ａｂ　cd',
        'ｅｆ',
      ], reason: '父级规则内的空格归父级 run，应成全角；span 内的 cd 由 none 保持 ASCII');
      expect(c.blocks[0].plainText, 'ab cd');
      expect(c.blocks[1].plainText, 'ef');
    });

    test('capitalize 按单词首字处理连字符/撇号，保留其余原大小写', () async {
      final it = _items(
        await _layout(
          _parse(
            "<p>don't stop-believing 2nd chance; hELLO</p>",
            style: 'p{text-transform:capitalize}',
          ),
        ),
      ).single;
      expect(it.text, "Don't Stop-Believing 2nd Chance; HELLO");
      expect(it.text.length, "don't stop-believing 2nd chance; hELLO".length);
    });

    test('capitalize 的单词状态跨相邻 run，不因粗体/颜色断开', () async {
      final it = _items(
        await _layout(
          _parse(
            '<p style="text-transform:capitalize">hello <b>world</b> '
            '<span style="color:#cc0000">again</span></p>',
          ),
        ),
      ).single;
      expect(it.text, 'Hello World Again');
    });

    test('显式 none 不改变显示；混合大小写原样', () async {
      final c = _parse(
        '<div style="text-transform:uppercase"><p>outer</p>'
        '<p style="text-transform:none">Keep MiXeD</p></div>',
      );
      final its = _items(await _layout(c));
      expect(its.map((t) => t.text).toList(), <String>['OUTER', 'Keep MiXeD']);
    });

    test('一对多 Unicode 大小写展开回退原字，绝不增字符挪锚点', () async {
      // ß 的 uppercase 是 SS；不能把 1 个 UTF-16 码位变成 2 个。
      final it = _items(
        await _layout(
          _parse('<p>Straße</p>', style: 'p{text-transform:uppercase}'),
        ),
      ).single;
      expect(it.text, 'STRAßE');
      expect(it.text.length, 'Straße'.length);
      expect(it.text.runes.length, 'Straße'.runes.length);
    });

    test('重排跨页后各片仍按同一规则显示，逻辑长度守恒', () async {
      final String original = List<String>.generate(
        180,
        (int i) => 'word$i',
      ).join(' ');
      final c = _parse(
        '<p>$original</p>',
        style: 'p{text-transform:uppercase}',
      );
      final l = await _layout(c);
      final parts = _items(l);
      expect(parts.length, greaterThan(1), reason: '夹具必须跨页才验证得到切片');
      for (final TextItem p in parts) {
        expect(p.text, p.text.toUpperCase());
      }
      // 切片保留字符总长度；逐片拼接后应与整段 uppercase 完全一致。
      expect(parts.map((p) => p.text).join(), original.toUpperCase());
      expect(c.blocks.single.plainText, original);
    });
  });
}
