// CSS text-decoration 补齐：overline、三条线自由组合、简写/独立装饰色。
// 纯显示属性，不改字符、宽度计算之外的几何由 TextPainter 原生处理。
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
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

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/decoration.xhtml',
  resolveHref: resolveHref,
);

Future<TextItem> _only(ChapterContent c) async {
  final ChapterLayout l = await layoutChapter(
    content: c,
    paper: PageSize.ebook,
    typo: EbookTypo.forLanguage('en'),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
  return l.pages.first.items.whereType<TextItem>().first;
}

InlineSpan? _spanFor(TextItem it, String needle) {
  InlineSpan? found;
  void walk(InlineSpan s) {
    if (found != null || s is! TextSpan) return;
    if (s.text?.contains(needle) ?? false) {
      found = s;
      return;
    }
    for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
      walk(c);
    }
  }

  walk(it.painter.text!);
  return found;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与合并', () {
    test('overline 与 underline / line-through 可单用或组合', () {
      final CssDecl a = CssSheet.parseInline('text-decoration: overline');
      expect(a.overline, isTrue);
      expect(a.underline, isNull);
      expect(a.strike, isNull);
      final CssDecl b = CssSheet.parseInline(
        'text-decoration-line: overline underline line-through',
      );
      expect(b.overline, isTrue);
      expect(b.underline, isTrue);
      expect(b.strike, isTrue);
      final CssDecl c = CssSheet.parseInline('text-decoration:none');
      expect(c.overline, isFalse);
      expect(c.underline, isFalse);
      expect(c.strike, isFalse);
    });

    test('text-decoration 简写取样式词与颜色；独立 text-decoration-color 也认', () {
      final CssDecl a = CssSheet.parseInline(
        'text-decoration: underline overline dotted #cc0000',
      );
      expect(a.underline, isTrue);
      expect(a.overline, isTrue);
      expect(a.textDecorationStyle, 'dotted');
      expect(a.decorationColorArgb, 0xFFCC0000);
      final CssDecl b = CssSheet.parseInline(
        'text-decoration:overline;text-decoration-color:rgba(0,128,255,.5)',
      );
      expect(b.overline, isTrue);
      expect(b.decorationColorArgb, 0x800080FF);
    });

    test('层叠覆盖与 none 重置；相邻不同 decoration 不被合并吃掉', () {
      const CssDecl base = CssDecl(
        overline: true,
        decorationColorArgb: 0xFFFF0000,
      );
      const CssDecl over = CssDecl(
        overline: false,
        decorationColorArgb: 0xFF0000FF,
      );
      final CssDecl merged = base.overriddenBy(over);
      expect(merged.overline, isFalse);
      expect(merged.decorationColorArgb, 0xFF0000FF);
      expect(base.overriddenBy(const CssDecl()).overline, isTrue);

      final List<TextRun> runs =
          _parse('<p>A<span style="text-decoration:overline">B</span>C</p>')
              .blocks
              .single
              .runs
              .where((TextRun r) => r.text.trim().isNotEmpty)
              .toList();
      expect(runs.map((TextRun r) => r.text).join(), 'ABC');
      expect(
        runs.firstWhere((TextRun r) => r.text.contains('B')).overline,
        isTrue,
      );
      expect(
        runs.firstWhere((TextRun r) => r.text.contains('B')).overline,
        isNot(runs.firstWhere((TextRun r) => r.text.contains('A')).overline),
      );
    });
  });

  group('绘制 span 与原文', () {
    test('TextStyle.decoration 真含 overline；简写色进入 decorationColor', () async {
      final TextItem it = await _only(
        _parse(
          '<p>前<span class="mark">标记</span>后</p>',
          css: '.mark{text-decoration:overline underline dotted #cc0000}',
        ),
      );
      expect(it.text, '前标记后');
      final TextSpan hi = _spanFor(it, '标记')! as TextSpan;
      expect(hi.style!.decoration!.contains(TextDecoration.overline), isTrue);
      expect(hi.style!.decoration!.contains(TextDecoration.underline), isTrue);
      expect(hi.style!.decorationStyle, TextDecorationStyle.dotted);
      expect(hi.style!.decorationColor!.toARGB32(), 0xFFCC0000);
      final TextSpan plain = _spanFor(it, '前')! as TextSpan;
      expect(plain.style?.decoration, isNull);
    });

    test(
      'text-decoration-line:overline 与独立 text-decoration-color 可分开写',
      () async {
        final TextItem it = await _only(
          _parse(
            '<p style="text-decoration-line:overline;text-decoration-color:#008000">上方横线</p>',
          ),
        );
        final TextSpan s = _spanFor(it, '上方横线')! as TextSpan;
        expect(s.style!.decoration, TextDecoration.overline);
        expect(s.style!.decorationColor!.toARGB32(), 0xFF008000);
        expect(it.text, '上方横线');
      },
    );

    test('同一段内每个 run 的装饰线型可不同：dashed 与 wavy 分别生效', () async {
      final TextItem it = await _only(
        _parse(
          '<p><span style="text-decoration:underline dashed">虚</span>'
          '<span style="text-decoration:overline wavy #cc0000">波</span>'
          '<span style="text-decoration:line-through dotted">点</span></p>',
        ),
      );
      final TextSpan a = _spanFor(it, '虚')! as TextSpan;
      final TextSpan b = _spanFor(it, '波')! as TextSpan;
      final TextSpan c = _spanFor(it, '点')! as TextSpan;
      expect(a.style!.decorationStyle, TextDecorationStyle.dashed);
      expect(b.style!.decorationStyle, TextDecorationStyle.wavy);
      expect(c.style!.decorationStyle, TextDecorationStyle.dotted);
      expect(b.style!.decoration!.contains(TextDecoration.overline), isTrue);
      expect(c.style!.decoration!.contains(TextDecoration.lineThrough), isTrue);
      expect(b.style!.decorationColor!.toARGB32(), 0xFFCC0000);
      expect(
        it.runs.map((TextRun r) => r.decorationStyle).toList(),
        containsAll(<String?>['dashed', 'wavy', 'dotted']),
      );
      expect(it.text, '虚波点');
    });

    test('none 压掉父级 overline；背景/文字变换与装饰线可同时存在', () async {
      final TextItem it = await _only(
        _parse(
          '<p style="text-decoration:overline;background:#ffff00;text-transform:uppercase">'
          'hello <span style="text-decoration:none">world</span></p>',
        ),
      );
      final InlineSpan a = _spanFor(it, 'HELLO ')!;
      expect(a.style!.decoration!.contains(TextDecoration.overline), isTrue);
      final InlineSpan b = _spanFor(it, 'WORLD')!;
      expect(b.style?.decoration, isNull);
      expect(it.text, 'HELLO WORLD');
    });
  });
}
