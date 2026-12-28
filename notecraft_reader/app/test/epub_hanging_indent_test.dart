// 负 text-indent（悬挂缩进）：首行更宽并向左出挑，续行从块左沿起排。
// 仍是一个逻辑 TextItem、物理片段，无占位字符；原文、选区与跨页偏移连续。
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

const String _long = '悬挂缩进让第一条注释从左边开始编号与正文其余行对齐方便读者扫读这是验证二行以上排版的足够长文本。';

Future<({ChapterLayout layout, TextItem item, EbookTypo typo})> _run(
  String css, {
  String text = _long,
  EbookTypo? typoOverride,
  PageSize paper = const PageSize(420, 630),
}) async {
  final ChapterContent content = parseChapterHtml(
    '<html><head><style>$css</style></head><body><p>$text</p></body></html>',
    basePath: 'OEBPS/hanging.xhtml',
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
  final TextItem item = layout.pages.first.items.whereType<TextItem>().first;
  return (layout: layout, item: item, typo: typo);
}

double _glyphLeft(TextPaintFragment piece, int localOffset) {
  final boxes = piece.painter.getBoxesForSelection(
    TextSelection(baseOffset: localOffset, extentOffset: localOffset + 1),
    boxHeightStyle: ui.BoxHeightStyle.tight,
  );
  return boxes.first.left;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('负 text-indent 悬挂：首行从原始左沿，续行对齐到 margin-left', () async {
    final r = await _run('p{margin-left:2em;text-indent:-2em}');
    final TextItem item = r.item;
    final double em = r.typo.bodySize;
    expect(item.text, _long, reason: '无占位字符、不改原文');
    expect(item.x, closeTo(2 * em, 0.01), reason: '块由 margin-left 右移 2em');
    expect(item.paintFragments.length, 2);
    final first = item.paintFragments[0];
    final rest = item.paintFragments[1];
    expect(first.dx, closeTo(-2 * em, 0.01));
    expect(rest.dx, 0);
    expect(first.start, 0);
    expect(rest.start, first.end);
    expect(first.painter.plainText + rest.painter.plainText, _long);
    expect(rest.end, _long.length);
    expect(rest.dy, closeTo(first.painter.height, 0.01));
    // 首行首字绝对 x 回到正文左沿；续行首字在 margin-left 后。
    expect(item.x + first.dx + _glyphLeft(first, 0), closeTo(0, 0.05));
    expect(item.x + rest.dx + _glyphLeft(rest, 0), closeTo(2 * em, 0.05));
    // 首行比续行宽 2em：首行独占较宽 painter，续行用 availW。
    expect(first.painter.width - rest.painter.width, closeTo(2 * em, 0.05));
    expect(r.layout.pages.first.plainText, _long);
    expect(r.layout.pages.first.plainText.contains('\uFFFC'), isFalse);
  });

  test('悬挂缩进 + justify：首行在较宽盒内两端对齐，续行较窄', () async {
    final r = await _run(
      'p{margin-left:2em;text-indent:-2em;text-align:justify}',
    );
    final item = r.item;
    expect(item.text, _long);
    expect(item.paintFragments.length, 2);
    final first = item.paintFragments[0];
    final rest = item.paintFragments[1];
    final double em = r.typo.bodySize;
    expect(first.align, TextAlign.justify);
    expect(rest.align, TextAlign.justify);
    final boxes = first.painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: first.length),
    );
    // painter 内右沿 = 实际块宽 availW - firstIndent，其中
    // 实际块宽 = item.availW - 作者 margin-left(item.x)。
    expect(boxes.last.toRect().right,
        closeTo(item.availW - item.x - first.dx, 0.35));
    expect(
      item.x + first.dx + boxes.last.toRect().right,
      closeTo(item.availW, 0.35),
    );
    expect(rest.start, first.end);
  });

  test('百分比负缩进按包含块宽度计算', () async {
    final r = await _run('p{margin-left:20%;text-indent:-10%}');
    final item = r.item;
    // item.availW 保留「扣除结构左缩进前」的正文基准宽，百分比按它计算。
    final double basis = item.availW;
    expect(item.x, closeTo(basis * 0.20, 0.05));
    expect(item.paintFragments.first.dx, closeTo(-basis * 0.10, 0.05));
  });

  test('无 margin 的负缩进会被限制在纸内，不把首行推到页面外', () async {
    final r = await _run('p{text-indent:-2em}');
    final item = r.item;
    expect(item.x, 0);
    expect(
      item.paintFragments.single.dx,
      0,
      reason: '悬挂会越过正文左边界时退回普通排版，文字不可丢到纸外',
    );
    expect(item.text, _long);
  });

  test('选区/命中按物理片段：首行矩形左沿0，续行左沿=2em，原文连续', () async {
    final r = await _run('p{margin-left:2em;text-indent:-2em}');
    final page = r.layout.pages.first;
    final item = r.item;
    final lines = pagedLines(page).where((b) => b.itemIndex == 0).toList();
    expect(lines.length, greaterThan(1));
    expect(lines.first.blockStart, 0);
    expect(lines[1].start, item.paintFragments.first.end);
    expect(lines.last.blockEnd, _long.length);
    final hits = <PagedTextHit>[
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
    expect(sel.rects.first.left - page.contentOrigin.dx, closeTo(0, 0.35));
    expect(
      sel.rects[1].left - page.contentOrigin.dx,
      closeTo(2 * r.typo.bodySize, 0.35),
    );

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

  test('跨页：仅首页首行悬挂，续页所有片段 dx=0、正文与块偏移连续', () async {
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
      'p{margin-left:2em;text-indent:-2em}',
      typoOverride: typo,
      paper: const PageSize(190, 54),
    );
    final items = <TextItem>[
      for (final p in r.layout.pages)
        for (final it in p.items)
          if (it is TextItem && it.blockIndex == 0) it,
    ];
    expect(items.length, greaterThan(1), reason: '夹具必须跨页');
    expect(
      items.first.paintFragments.first.dx,
      closeTo(-2 * typo.bodySize, 0.01),
    );
    expect(
      items.skip(1).every((t) => t.paintFragments.every((f) => f.dx == 0)),
      isTrue,
    );
    expect(
      items.first.paintFragments.skip(1).every((f) => f.dx == 0),
      isTrue,
      reason: '同一逻辑段里除首行外的续行都不悬挂',
    );
    expect(items.map((t) => t.text).join(), _long);
    int expectStart = 0;
    for (final it in items) {
      expect(it.blockCharOffset, expectStart);
      expectStart += it.text.length;
    }
    expect(expectStart, _long.length);
  });
}
