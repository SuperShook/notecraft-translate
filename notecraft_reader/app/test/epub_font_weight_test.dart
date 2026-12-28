// CSS 数值字重：100..1000 按真实 FontWeight / wght 轴绘制，不再只分“普通/加粗”。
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
  basePath: 'OEBPS/weight.xhtml',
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

TextSpan _spanFor(TextItem it, String needle) {
  TextSpan? found;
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
  return found!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('font-weight 数值原样记入 CssDecl，bold 阈值兼容，非法值忽略', () {
    expect(CssSheet.parseInline('font-weight:300').fontWeight, 300);
    expect(CssSheet.parseInline('font-weight:300').bold, isFalse);
    expect(CssSheet.parseInline('font-weight:600').fontWeight, 600);
    expect(CssSheet.parseInline('font-weight:600').bold, isTrue);
    expect(CssSheet.parseInline('font-weight:900').fontWeight, 900);
    expect(CssSheet.parseInline('font-weight:0').fontWeight, 1);
    expect(CssSheet.parseInline('font-weight:1200').fontWeight, 1000);
    expect(CssSheet.parseInline('font-weight:bold').fontWeight, 700);
    expect(CssSheet.parseInline('font-weight:normal').fontWeight, 400);
    expect(CssSheet.parseInline('font-weight:bolder').fontWeight, isNull);
    expect(CssSheet.parseInline('font-weight:heavy').fontWeight, isNull);
  });

  test('层叠：子级数值覆盖父级；font-weight:normal 把父级900清成400', () {
    const CssDecl heavy = CssDecl(fontWeight: 900, bold: true);
    expect(
      heavy
          .overriddenBy(const CssDecl(fontWeight: 300, bold: false))
          .fontWeight,
      300,
    );
    expect(heavy.overriddenBy(const CssDecl()).fontWeight, 900);
    final c = _parse(
      '<div class="heavy"><p>外<span class="light">内</span></p></div>',
      css: '.heavy{font-weight:900}.light{font-weight:300}',
    );
    final runs = c.blocks.single.runs
        .where((TextRun r) => r.text.trim().isNotEmpty)
        .toList();
    final outer = runs.firstWhere((TextRun r) => r.text.contains('外'));
    final inner = runs.firstWhere((TextRun r) => r.text.contains('内'));
    expect(outer.fontWeight, 900);
    expect(inner.fontWeight, 300);
  });

  test('绘制层：300/500/600/900 映射到真实 FontWeight 与可变字体 wght 轴', () async {
    final TextItem it = await _only(
      _parse(
        '<p><span style="font-weight:300">细体</span>'
        '<span style="font-weight:500">中等</span>'
        '<span style="font-weight:600">半粗</span>'
        '<span style="font-weight:900">黑体</span></p>',
      ),
    );
    final expected = <String, FontWeight>{
      '细体': FontWeight.w300,
      '中等': FontWeight.w500,
      '半粗': FontWeight.w600,
      '黑体': FontWeight.w900,
    };
    for (final MapEntry<String, FontWeight> e in expected.entries) {
      final TextSpan span = _spanFor(it, e.key);
      expect(span.style!.fontWeight, e.value, reason: e.key);
      expect(
        span.style!.fontVariations!.single.value,
        e.value.value.toDouble(),
      );
    }
    expect(it.text, '细体中等半粗黑体', reason: '字重不改变原文与码元数');
  });

  test('650 等中间值按最近百位取 FontWeight；粗体标签默认700，但作者显式300可覆盖', () async {
    final TextItem it = await _only(
      _parse(
        '<p><span style="font-weight:650">六五零</span>'
        '<b>粗体</b><strong style="font-weight:300">细强</strong></p>',
      ),
    );
    expect(_spanFor(it, '六五零').style!.fontWeight, FontWeight.w700);
    expect(_spanFor(it, '粗体').style!.fontWeight, FontWeight.w700);
    expect(_spanFor(it, '细强').style!.fontWeight, FontWeight.w300);
  });

  test('bolder/lighter 按继承字重相对计算：300→400、400→700、700→900/400', () async {
    expect(CssSheet.parseInline('font-weight:bolder').fontWeightStep, 1);
    expect(CssSheet.parseInline('font-weight:lighter').fontWeightStep, -1);
    expect(CssSheet.parseInline('font-weight:500').fontWeightStep, isNull);
    final TextItem it = await _only(
      _parse(
        '<p>'
        '<span style="font-weight:300">甲<span style="font-weight:bolder">乙</span></span>'
        '<span style="font-weight:700">丙<span style="font-weight:lighter">丁</span>'
        '<strong style="font-weight:bolder">戊</strong><b>己</b></span>'
        '</p>',
      ),
    );
    final Map<String, FontWeight> expected = <String, FontWeight>{
      '甲': FontWeight.w300,
      '乙': FontWeight.w400,
      '丙': FontWeight.w700,
      '丁': FontWeight.w400,
      '戊': FontWeight.w900,
      '己': FontWeight.w700,
    };
    for (final MapEntry<String, FontWeight> e in expected.entries) {
      expect(_spanFor(it, e.key).style!.fontWeight, e.value, reason: e.key);
    }
  });

  test('相邻不同数值字重不被合并吞掉；相同字重仍合并', () async {
    final diff =
        _parse(
              '<p><span style="font-weight:300">甲</span><span style="font-weight:500">乙</span></p>',
            ).blocks.single.runs
            .where((TextRun r) => r.text.trim().isNotEmpty)
            .toList();
    expect(diff.length, 2);
    expect(diff.map((TextRun r) => r.fontWeight).toList(), <int>[300, 500]);
    final same =
        _parse(
              '<p><span style="font-weight:700">丙</span><span style="font-weight:700">丁</span></p>',
            ).blocks.single.runs
            .where((TextRun r) => r.text.trim().isNotEmpty)
            .toList();
    expect(same.length, 1);
    expect(same.single.text, '丙丁');
    expect(same.single.fontWeight, 700);
    expect(same.single.copyWith(text: '新').fontWeight, 700);
  });
}
