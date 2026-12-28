// CSS 行内背景：span/mark 的 background[-color] 只铺对应文字 run，
// 不变成整段底色；相邻同样式合并不能吃掉它；深色纸沿用块底色的压暗策略。
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _light = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

const LayoutColors _dark = LayoutColors(
  text: ui.Color(0xFFEEEEEE),
  muted: ui.Color(0xFFAAAAAA),
  link: ui.Color(0xFF88AAFF),
  codeBackground: ui.Color(0xFF333333),
  rule: ui.Color(0xFF888888),
  quoteBar: ui.Color(0xFFAAAAAA),
  paper: ui.Color(0xFF151515),
);

const int _yellow = 0xFFFFFF00;
const int _green = 0xFF00FF00;

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/inline-bg.xhtml',
  resolveHref: resolveHref,
);

Future<TextItem> _only(ChapterContent c, {LayoutColors colors = _light}) async {
  final ChapterLayout l = await layoutChapter(
    content: c,
    paper: PageSize.ebook,
    typo: EbookTypo.forLanguage('zh'),
    colors: colors,
    imageLoader: (String p) async => null,
  );
  return l.pages.first.items.whereType<TextItem>().first;
}

List<TextSpan> _spans(TextItem item) {
  final InlineSpan root = item.painter.text!;
  final List<TextSpan> out = <TextSpan>[];
  void walk(InlineSpan s) {
    if (s is! TextSpan) return;
    if (s.text != null && s.text!.isNotEmpty) out.add(s);
    for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
      walk(c);
    }
  }

  walk(root);
  return out;
}

int? _spanBg(TextItem item, String text) {
  for (final TextSpan s in _spans(item)) {
    if (s.text == text) return s.style?.background?.color.toARGB32();
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与合并', () {
    test('span 的行内底色只进入对应 run；整段仍无 Block/TextItem 底色', () async {
      final c = _parse(
        '<p>前<span style="background-color:#ffff00">亮</span>后</p>',
      );
      final b = c.blocks.single;
      expect(b.bgArgb, isNull, reason: '行内高亮不是整段背景');
      final runs = b.runs.where((r) => r.text.trim().isNotEmpty).toList();
      expect(runs.map((r) => r.text).join(), '前亮后');
      final bright = runs.firstWhere((r) => r.text.contains('亮'));
      expect(bright.bgArgb, _yellow);
      for (final r in runs) {
        if (!r.text.contains('亮')) expect(r.bgArgb, isNull);
      }
      final TextItem item = await _only(c);
      expect(item.bgArgb, isNull);
      expect(item.text, '前亮后');
      expect(_spanBg(item, '亮'), _yellow);
    });

    test('background 简写、class 规则、mark 标签都生效', () async {
      final c = _parse(
        '<p>A<span class="hl">黄</span>B<mark style="background:#00ff00">绿</mark></p>',
        css: '.hl { background: #ffff00 no-repeat; }',
      );
      final runs = c.blocks.single.runs
          .where((r) => r.text.trim().isNotEmpty)
          .toList();
      expect(runs.firstWhere((r) => r.text.contains('黄')).bgArgb, _yellow);
      expect(runs.firstWhere((r) => r.text.contains('绿')).bgArgb, _green);
    });

    test('相邻同样式 run 合并保留底色；不同底色不合并', () async {
      final same = _parse(
        '<p><span style="background:#ff0">甲</span><span style="background:#ff0">乙</span></p>',
      ).blocks.single.runs.where((r) => r.text.trim().isNotEmpty).toList();
      expect(same.length, 1);
      expect(same.single.text, '甲乙');
      expect(same.single.bgArgb, _yellow);

      final diff = _parse(
        '<p><span style="background:#ff0">甲</span><span style="background:#0f0">乙</span></p>',
      ).blocks.single.runs.where((r) => r.text.trim().isNotEmpty).toList();
      expect(diff.length, 2);
      expect(diff.map((r) => r.bgArgb).toList(), <int>[_yellow, _green]);
    });

    test('外层行内底色覆盖后代文字；内层颜色覆盖；transparent 清掉外层', () async {
      final c = _parse(
        '<p><span style="background:#ff0">外<em>斜</em>'
        '<span style="background:#0f0">绿</span>'
        '<span style="background:transparent">透</span></span></p>',
      );
      final runs = c.blocks.single.runs
          .where((r) => r.text.trim().isNotEmpty)
          .toList();
      for (final (String t, int? bg) in <(String, int?)>[
        ('外', _yellow),
        ('斜', _yellow),
        ('绿', _green),
        ('透', 0),
      ]) {
        final r = runs.firstWhere((r) => r.text.contains(t));
        expect(r.bgArgb, bg, reason: t);
      }
    });

    test('slice / copyWith 保留 bg；块级 background 仍走整段而不重复进 run', () async {
      final c = _parse(
        '<p style="background-color:#ffeeaa"><span style="background:#ff0">高亮文字</span></p>',
      );
      final b = c.blocks.single;
      expect(b.bgArgb, 0xFFFFEEAA);
      final r = b.runs.firstWhere((r) => r.text.contains('高亮'));
      expect(r.bgArgb, _yellow);
      expect(r.slice(1, 3).bgArgb, _yellow);
      expect(r.copyWith(text: '新').bgArgb, _yellow);
      expect(
        b.runs.every((r) => r.bgArgb != 0xFFFFEEAA),
        isTrue,
        reason: '块底色不复制进每个 run，避免双层绘制',
      );

      final plainBlock = _parse('<p style="background:#ffeeaa">整段底色</p>');
      expect(plainBlock.blocks.single.bgArgb, 0xFFFFEEAA);
      expect(
        plainBlock.blocks.single.runs.every((r) => r.bgArgb == null),
        isTrue,
      );
    });
  });

  group('绘制属性与主题', () {
    test('TextStyle.background 用作者颜色；没有作者色的行内代码仍用主题代码底', () async {
      final c = _parse(
        '<p><span style="background:#ffff00">黄底</span>'
        '<code>代码</code><code style="background:#00ff00">绿代码</code></p>',
      );
      final item = await _only(c);
      expect(_spanBg(item, '黄底'), _yellow);
      expect(_spanBg(item, '代码'), const ui.Color(0xFFEEEEEE).toARGB32());
      expect(_spanBg(item, '绿代码'), _green);
    });

    test('深色纸：亮色行内底压成暗底保留色相，不出现刺眼亮条；透明仍透明', () async {
      final c = _parse(
        '<p><span style="background:#ffff00">亮底</span>'
        '<span style="background:#0000ff">蓝底</span>'
        '<span style="background:transparent">透明</span></p>',
      );
      final item = await _only(c, colors: _dark);
      final bright = Color(_spanBg(item, '亮底')!);
      expect(bright.a, 1.0);
      expect(
        bright.computeLuminance(),
        lessThan(0.35),
        reason: '亮黄色在深纸上必须压暗，否则形成一条发光矩形',
      );
      final blue = Color(_spanBg(item, '蓝底')!);
      expect(blue.toARGB32(), 0xFF0000FF, reason: '不亮的作者色保留');
      expect(Color(_spanBg(item, '透明')!).a, 0.0);
    });
  });
}
