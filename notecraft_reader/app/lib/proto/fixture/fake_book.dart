import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../engines/book_locator.dart';
import '../ink/ink_cells.dart';

/// 原型用的假书：实现 [LocatableBook]，内容是可预测的字符网格。
///
/// 为什么需要它：真书的两个引擎（PDF 的 pdfrx 文本层、EPUB 的自研排版）都还在调，
/// 而摘录链条要验的是「选区 -> locator -> 存储 -> 重画」这一整条闭环，
/// 跟内容从哪来无关。用假书能把闭环先跑通，等引擎好了直接换实现。
///
/// 网格故意做成「每行字数固定、每页行数固定」，这样 locator 的算术可以
/// 在测试里手算验证 —— 用真实的断行会让断言变成「跟实现一起改」。
class FakeBook implements LocatableBook, CellBook {
  /// [lines] 给定时直接拿它当正文（每行长度必须等于 [charsPerLine]）。
  /// 自愈要验「同一句话在好几个块里同时出现」，而默认网格每行开头都带行号，
  /// 天然不可能重复 —— 那样就测不到「不止一处」这条判定。
  FakeBook({
    this.pageCount = 3,
    this.linesPerPage = 8,
    this.charsPerLine = 20,
    this.pageSize = const Size(420, 630),
    this.lineFraction = 1.0,
    BookStyle? style,
    List<String>? lines,
  })  : _style = style ?? _defaultStyle,
        _lines = lines ?? _buildLines(pageCount, linesPerPage, charsPerLine);

  final int pageCount;
  final int linesPerPage;
  final int charsPerLine;
  final Size pageSize;

  /// 正文占用页高的比例。1.0 = 排满；小于 1 会在页面下半部留白。
  ///
  /// 留白不是装饰：手写笔记天然需要空白，而笔迹链条要验的正是「文字区与书写区共存、
  /// 两边坐标都在同一个页框里」。排满的页面没法验这件事。
  final double lineFraction;

  final List<String> _lines;
  BookStyle _style;

  static const BookStyle _defaultStyle = BookStyle(
    paper: PageSize.ebook,
    bodySize: 16,
    lineHeight: 1.75,
    background: Color(0xFFF8F4ED),
    text: Color(0xFF17120C),
    muted: Color(0xFF7C6F5F),
    link: Color(0xFF9A5B33),
    codeBackground: Color(0xFFEFE7DA),
    rule: Color(0xFFDCD0BE),
    quoteBar: Color(0xFFC9B99F),
    fontFamily: null,
    fontFamilyFallback: null,
    honorPageBreak: false,
  );

  /// 内容形如 `P1-L3-…………………………`，一眼能看出是第几页第几行，
  /// 截图上能直接核对选区对应的是不是这一行。
  static List<String> _buildLines(int pages, int linesPerPage, int charsPerLine) {
    final List<String> out = <String>[];
    for (int p = 0; p < pages; p++) {
      for (int l = 0; l < linesPerPage; l++) {
        final String head = 'P${p + 1}L${l + 1}·';
        const String body = 'abcdefghijklmnopqrstuvwxyz0123456789';
        final StringBuffer sb = StringBuffer(head);
        for (int i = head.length; i < charsPerLine; i++) {
          sb.write(body[i % body.length]);
        }
        out.add(sb.toString());
      }
    }
    return out;
  }

  /// 第 [index] 行的文字。测试要用它做断言，界面要用它画正文。
  String lineAt(int index) => _lines[index];

  int get lineCount => _lines.length;

  String get text => _lines.join('\n');

  /// 当前排版下每一行的矩形（页内坐标）。绘制预览和命中测试共用这一份，
  /// 免得两处各算一次、算得不一样。
  List<Rect> lineRects(int page) {
    const double top = 40;
    final double lh = (pageSize.height * lineFraction - top * 2) / linesPerPage;
    return <Rect>[
      for (int i = 0; i < linesPerPage; i++)
        Rect.fromLTWH(28, top + i * lh, pageSize.width - 56, lh),
    ];
  }

  double get _charWidth => (pageSize.width - 56) / charsPerLine;

  /// 一段选区每个**字符格行**占的矩形，各自带上自己那一页（页内坐标）。
  ///
  /// 为什么返回的是 (页, 矩形) 而不是光秃秃的矩形：跨页选区里每一行必须归到
  /// 它自己那一页上。以前统一贴上 start 所在的页，跨页选区会整段画在第 0 页 ——
  /// 第 2 页那一半看起来「消失」了，而第 0 页上多出一堆不属于它的色块。
  List<SelectionQuad> quadsFor(BookLocator a, BookLocator b) {
    // 书自己不做钳制的话，越界 locator 会算出页外坐标。这里先钳到真实范围内，
    // 越界与钳制到同一点时（真·空选区）自然返回空列表。
    final BookLocator start = _clamp(a);
    final BookLocator end = _clamp(b);
    final int firstPage = start.block ~/ linesPerPage;
    final int lastPage = end.block ~/ linesPerPage;
    final List<SelectionQuad> out = <SelectionQuad>[];
    for (int page = firstPage; page <= lastPage; page++) {
      final List<Rect> rects = lineRects(page);
      for (int l = 0; l < linesPerPage; l++) {
        final int block = page * linesPerPage + l;
        if (block < start.block || block > end.block) continue;
        final int from = block == start.block ? start.charOffset : 0;
        final int to = block == end.block ? end.charOffset : charsPerLine;
        if (to <= from) continue;
        final Rect line = rects[l];
        out.add(SelectionQuad(
          page: page,
          rect: Rect.fromLTWH(
            line.left + from * _charWidth,
            line.top + line.height * 0.16,
            (to - from) * _charWidth,
            line.height * 0.68,
          ),
        ));
      }
    }
    return out;
  }

  BookLocator _clamp(BookLocator l) => BookLocator(
        chapter: 0,
        block: l.block.clamp(0, _lines.length - 1),
        charOffset: l.charOffset.clamp(0, charsPerLine),
      );

  @override
  BookLocator? locatorAtPage(int page) {
    if (page < 0 || page >= pageCount) return null;
    return BookLocator(chapter: 0, block: page * linesPerPage, charOffset: 0);
  }

  @override
  Future<BookLocator?> locatorAt(int page, ui.Offset pagePoint) async {
    if (page < 0 || page >= pageCount) return null;
    final List<Rect> rects = lineRects(page);
    // 落在行间缝隙里时向下取最近的一行，而不是返回 null —— 手指/鼠标的落点
    // 本来就不会精确落在字形上，返回 null 会让「点一下就选中」变得很难用。
    int line = rects.length - 1;
    for (int i = 0; i < rects.length; i++) {
      if (pagePoint.dy < rects[i].bottom) {
        line = i;
        break;
      }
    }
    final double localX = pagePoint.dx - rects[line].left;
    final int col = (localX / _charWidth).round().clamp(0, charsPerLine);
    return BookLocator(
      chapter: 0,
      block: page * linesPerPage + line,
      charOffset: col,
    );
  }

  @override
  Future<int> pageOf(BookLocator locator) async =>
      (locator.block ~/ linesPerPage).clamp(0, pageCount - 1);

  @override
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b) async {
    final BookLocator s = _clamp(a);
    final BookLocator e = _clamp(b);
    final bool forward = s.compareTo(e) <= 0;
    final BookLocator start = forward ? s : e;
    final BookLocator end = forward ? e : s;
    if (start == end) return null;

    final StringBuffer sb = StringBuffer();
    for (int line = start.block; line <= end.block; line++) {
      final int from = line == start.block ? start.charOffset : 0;
      final int to = line == end.block ? end.charOffset : charsPerLine;
      if (to > from) sb.write(_lines[line].substring(from, to));
      if (line < end.block) sb.write('\n');
    }
    final String text = sb.toString();
    if (text.isEmpty) return null;

    return BookSelection(
      start: start,
      end: end,
      text: text,
      // 每一行自己带着页码回来，不再整段贴到 start 那一页。
      quads: quadsFor(start, end),
    );
  }

  @override
  BookStyle get style => _style;

  @override
  Future<void> applyStyle(BookStyle style) async {
    _style = style;
  }

  /// 精确字格：假书的网格是等宽的，所以「第 i 个字占哪块」可以直接算出来，
  /// 不需要近似。真书那边是网页侧按行框 + caret 位置推（见 [CellBook] 的注释）。
  @override
  Future<List<CharCell>> cellRuns(BookLocator start, BookLocator end) async {
    final BookLocator s = _clamp(start);
    final BookLocator e = _clamp(end);
    if (s.compareTo(e) >= 0) return const <CharCell>[];

    final List<CharCell> out = <CharCell>[];
    final double w = _charWidth;
    int index = 0;
    for (int block = s.block; block <= e.block; block++) {
      final int page = block ~/ linesPerPage;
      final Rect lineBox = lineRects(page)[block % linesPerPage];
      final int from = block == s.block ? s.charOffset : 0;
      final int to = block == e.block ? e.charOffset : charsPerLine;
      for (int i = from; i < to; i++) {
        out.add(CharCell(
          index: index++,
          page: page,
          rect: Rect.fromLTWH(lineBox.left + i * w, lineBox.top, w, lineBox.height),
          lineBox: lineBox,
        ));
      }
    }
    return out;
  }

  @override
  int get chapterCount => 1;

  @override
  Future<String> chapterTitle(int chapter) async => '第 ${chapter + 1} 章';
}