// 首行缩进回归：只有第一行缩进，后续行顶格；原文、逻辑偏移与选区保持一套。
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show TextAlign, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

const String _long = '这一段足够长用来折行第一行缩进两个字符其余行应当顶格对齐这是验证文本。';

Future<({ChapterLayout layout, TextItem item, EbookTypo typo})> _run(
  String css, {
  String body = '',
  String text = _long,
  EbookTypo? typoOverride,
  PageSize paper = const PageSize(420, 630),
}) async {
  final String html =
      '<html><head><style>$css</style></head><body>$body<p>$text</p></body></html>';
  final ChapterContent content = parseChapterHtml(
    html,
    basePath: 'OEBPS/c.xhtml',
    resolveHref: resolveHref,
  );
  final EbookTypo typo = typoOverride ?? EbookTypo.forLanguage('zh');
  final ChapterLayout layout = await layoutChapter(
    content: content,
    paper: paper,
    typo: typo,
    colors: _colors,
    imageLoader: (String p) async => null,
  );
  TextItem? item;
  for (final LaidOutPage p in layout.pages) {
    for (final PageItem it in p.items) {
      if (it is TextItem && it.text.contains(text.substring(0, 6))) {
        item ??= it;
      }
    }
  }
  return (layout: layout, item: item!, typo: typo);
}

double _glyphLeft(TextPaintFragment piece, int localOffset) {
  final boxes = piece.painter.getBoxesForSelection(
    TextSelection(baseOffset: localOffset, extentOffset: localOffset + 1),
    boxHeightStyle: ui.BoxHeightStyle.tight,
  );
  return boxes.first.left;
}

double _lineTopLocal(TextPaintFragment piece, int localOffset) {
  final boxes = piece.painter.getBoxesForSelection(
    TextSelection(baseOffset: localOffset, extentOffset: localOffset + 1),
    boxHeightStyle: ui.BoxHeightStyle.tight,
  );
  return boxes.first.top;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('中文默认：首行缩两字，第二行起顶格；整段不右移，原文不增字符', () async {
    final r = await _run('');
    final item = r.item;
    expect(item.text, _long, reason: '逻辑原文必须逐字不变，无占位符');
    expect(item.x, closeTo(0, 0.01), reason: '块本身不右移');
    expect(item.paintFragments.length, 2);
    final first = item.paintFragments[0];
    final rest = item.paintFragments[1];
    expect(first.start, 0);
    expect(rest.start, first.end);
    expect(first.painter.plainText + rest.painter.plainText, _long);
    expect(rest.end, _long.length);
    expect(first.dx, closeTo(2 * r.typo.bodySize, 0.01));
    expect(rest.dx, 0);
    expect(rest.dy, closeTo(first.painter.height, 0.01));
    // 首行首字在缩进之后；第二行首字回到块左沿。
    expect(
      item.x + first.dx + _glyphLeft(first, 0),
      closeTo(2 * r.typo.bodySize, 0.05),
    );
    expect(item.x + rest.dx + _glyphLeft(rest, 0), closeTo(0, 0.05));
    // 页内仍是一个逻辑项、一段连续原文。
    final laid = r.layout.pages.first;
    expect(laid.items.whereType<TextItem>().length, 1);
    expect(laid.plainText, _long);
    expect(laid.plainText.contains('\uFFFC'), isFalse);
  });

  test('justify 也缩进首行，其余行仍从零起排', () async {
    final r = await _run('p{text-align:justify;text-indent:2em}');
    final item = r.item;
    expect(item.text, _long);
    expect(item.paintFragments.length, 2);
    final first = item.paintFragments[0];
    final rest = item.paintFragments[1];
    expect(first.dx, closeTo(2 * r.typo.bodySize, 0.01));
    expect(
      item.x + first.dx + _glyphLeft(first, 0),
      closeTo(2 * r.typo.bodySize, 0.05),
    );
    expect(item.x + rest.dx + _glyphLeft(rest, 0), closeTo(0, 0.05));
    expect(first.align, TextAlign.justify);
    expect(rest.align, TextAlign.justify);
    // 首行确实被两端对齐拉伸到「缩窄后的首行宽度」，不是仅把文字挪右。
    final boxes = first.painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: first.length),
    );
    expect(boxes.last.toRect().right, closeTo(item.availW - first.dx, 0.35));
    // 第二行开始的逻辑归属仍是首片段之后，不把仅供拉伸的尾文算进首行。
    expect(rest.start, first.length);
    expect(first.end, lessThan(item.text.length));
  });

  test('CJK 阅读器默认缩进覆盖普通正文的作者 text-indent:0，原文与逻辑项不变', () async {
    final r = await _run('p{text-align:justify;text-indent:0em}');
    expect(r.typo.indentOverridesAuthorZero, isTrue);
    expect(r.item.text, _long);
    expect(r.item.paintFragments.length, 2);
    expect(r.item.paintFragments.first.dx, closeTo(2 * r.typo.bodySize, 0.01));
    expect(r.item.paintFragments[1].dx, 0);
    expect(_glyphLeft(r.item.paintFragments.first, 0), closeTo(0, 0.1));
    expect(
      r.item.x +
          r.item.paintFragments.first.dx +
          _glyphLeft(r.item.paintFragments.first, 0),
      closeTo(2 * r.typo.bodySize, 0.05),
    );
  });

  test('作者显式零缩进在居中/右对齐段落仍生效，阅读器只覆盖普通正文', () async {
    final centered = await _run('p{text-align:center;text-indent:0em}');
    expect(centered.item.paintFragments.single.dx, 0);
    expect(centered.item.align, TextAlign.center);
    final right = await _run('p{text-align:right;text-indent:0}');
    expect(right.item.paintFragments.single.dx, 0);
    expect(right.item.align, TextAlign.right);
  });

  test('作者 1em 按字号换算；英文默认不缩，显式 2em 只缩首行', () async {
    final zh = await _run('p{text-indent:1em}');
    expect(zh.item.paintFragments.first.dx, closeTo(zh.typo.bodySize, 0.01));

    final en = EbookTypo.forLanguage('en');
    const english =
        'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron';
    final plain = await _run('', text: english, typoOverride: en);
    expect(plain.item.paintFragments.length, 1);
    expect(plain.item.paintFragments.single.dx, 0);
    final outdented = await _run(
      'p{text-indent:2em}',
      text: english,
      typoOverride: en,
    );
    expect(outdented.item.paintFragments.length, greaterThan(1));
    expect(
      outdented.item.paintFragments.first.dx,
      closeTo(2 * en.bodySize, 0.01),
    );
    expect(outdented.item.paintFragments[1].dx, 0);
    expect(outdented.item.text.trimLeft(), english);
  });

  test('跨页时只在首片段缩进；每页原文连续且无重叠无洞', () async {
    const EbookTypo typo = EbookTypo(
      bodySize: 12,
      lineHeight: 1.3,
      paragraphGap: 0.1,
      indentFirstLine: true,
      marginTop: 5,
      marginBottom: 5,
      marginLeft: 5,
      marginRight: 5,
    );
    final r = await _run(
      '',
      typoOverride: typo,
      paper: const PageSize(190, 54),
    );
    final items = <TextItem>[];
    for (final p in r.layout.pages) {
      for (final it in p.items) {
        if (it is TextItem && it.blockIndex == 0) items.add(it);
      }
    }
    expect(items.length, greaterThan(1), reason: 'fixture must cross pages');
    expect(items.where((t) => t.paintFragments.any((f) => f.dx > 0)).length, 1);
    expect(
      items.first.paintFragments.first.dx,
      closeTo(2 * typo.bodySize, 0.01),
    );
    expect(items.skip(1).every((t) => t.paintFragments.single.dx == 0), isTrue);
    expect(items.map((t) => t.text).join(), _long);
    int expectStart = 0;
    for (final it in items) {
      expect(it.blockCharOffset, expectStart, reason: '每片起点紧接前片原文结尾');
      expectStart += it.text.length;
    }
    expect(expectStart, _long.length);
  });

  test('选区/命中用逻辑偏移：跨首行与续行选中同一段原文，矩形分别落位', () async {
    final r = await _run('p{text-align:justify;text-indent:2em}');
    final page = r.layout.pages.first;
    final item = r.item;
    final lines = pagedLines(page).where((b) => b.itemIndex == 0).toList();
    expect(lines.length, greaterThan(1));
    expect(lines.first.blockStart, 0);
    expect(lines[1].start, r.item.paintFragments.first.end);
    expect(lines.last.blockEnd, _long.length, reason: '无占位字符、无洞、覆盖整段原文');
    final hits = [
      for (final l in lines)
        PagedTextHit(
          page: 0,
          itemIndex: 0,
          charOffset: l.start,
          blockIndex: 0,
          chapterIndex: 0,
          blockCharOffset: 0,
        ),
    ];
    hits.add(
      PagedTextHit(
        page: 0,
        itemIndex: 0,
        charOffset: _long.length,
        blockIndex: 0,
        chapterIndex: 0,
        blockCharOffset: 0,
      ),
    );
    final sel = pagedSelect(page, 0, hits.first, hits.last)!;
    expect(sel.text, _long);
    expect(sel.rects.length, lines.length);
    // 第一行矩形左沿含缩进；第二行回到正文左沿。纸张含 contentOrigin。
    expect(
      sel.rects.first.left - page.contentOrigin.dx,
      closeTo(2 * r.typo.bodySize, 0.35),
    );
    expect(sel.rects[1].left - page.contentOrigin.dx, closeTo(0, 0.35));

    // 点在首行首字内 → 第 0 字；点在第二行首字内 → 首行之后的逻辑偏移。
    double midY(PagedLineBox b) => (b.box.top + b.box.bottom) / 2;
    final hit1 = pagedHitTest(
      page,
      ui.Offset(lines.first.box.left + 2, midY(lines.first)),
      0,
    )!;
    final hit2 = pagedHitTest(
      page,
      ui.Offset(lines[1].box.left + 2, midY(lines[1])),
      0,
    )!;
    expect(hit1.charOffset, 0);
    expect(hit2.charOffset, lines[1].start);
    expect(hit1.itemIndex, 0);
    expect(hit2.itemIndex, 0);
  });

  test('读者首行缩进开关对英文同样生效；关闭时只按作者CSS', () async {
    const String english =
        'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau';
    final EbookTypo en = EbookTypo.forLanguage('en');
    final EbookTypo on = en.copyWith(
      indentFirstLine: true,
      indentOverridesAuthorZero: true,
    );
    final plainOn = await _run('', text: english, typoOverride: on);
    expect(plainOn.item.paintFragments.length, greaterThan(1));
    expect(
      plainOn.item.paintFragments.first.dx,
      closeTo(2 * on.bodySize, 0.01),
    );
    expect(plainOn.item.paintFragments[1].dx, closeTo(0, 0.01));
    final zeroOn = await _run(
      'p{text-indent:0}',
      text: english,
      typoOverride: on,
    );
    expect(
      zeroOn.item.paintFragments.first.dx,
      closeTo(2 * on.bodySize, 0.01),
      reason: '开关开启时普通正文的零缩进也服从阅读器默认',
    );

    final EbookTypo off = en.copyWith(
      indentFirstLine: false,
      indentOverridesAuthorZero: false,
    );
    final plainOff = await _run('', text: english, typoOverride: off);
    expect(plainOff.item.paintFragments.first.dx, closeTo(0, 0.01));
    final zeroOff = await _run(
      'p{text-indent:0}',
      text: english,
      typoOverride: off,
    );
    expect(zeroOff.item.paintFragments.first.dx, closeTo(0, 0.01));
    final authorOff = await _run(
      'p{text-indent:2em}',
      text: english,
      typoOverride: off,
    );
    expect(
      authorOff.item.paintFragments.first.dx,
      closeTo(2 * off.bodySize, 0.01),
      reason: '关闭仅去掉阅读器默认，作者显式缩进仍保留',
    );
  });
}
