// 分页纸上的命中与选择：回归测试。
//
// 分页之后没有浏览器选区兜底，这一层算错了不会报错、只会悄悄错：点错一行、
// 少加一次 contentOrigin、把跨行选择合成一个外接框。所以这里有两条纪律：
//   * 用真样张、真排版 —— 字框是 TextPainter 算出来的，mock 掉等于没测。
//   * 期望值尽量由**测试自己**用另一条路算出来（行高累加定行、caret 左沿定字），
//     而不是拿被测函数的输出当期望 —— 那样只能测出「它等于它自己」。

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';

const String _sample = 'assets/books/sample-epub2.epub';

late EpubBookSource _src;

/// 测试自己拆出来的一行：item 内的字符区间 + painter 局部矩形。
class _TLine {
  _TLine({required this.index, required this.start, required this.end, required this.rect});

  final int index;
  final int start; // 含
  final int end; // 不含
  final ui.Rect rect; // painter 局部（没加 item.x/y，也没加 contentOrigin）
}

/// 一个可用的落点：第 [pageIndex] 页、第 [itemIndex] 个 item（含它拆出来的行）。
class _Spot {
  _Spot({
    required this.pageIndex,
    required this.page,
    required this.itemIndex,
    required this.item,
    required this.lines,
  });

  final int pageIndex;
  final LaidOutPage page;
  final int itemIndex;
  final TextItem item;
  final List<_TLine> lines;

  /// painter 局部坐标 → 纸张坐标。（被测代码内部也要做这一步，这里独立做一遍。）
  ui.Offset paper(ui.Offset inItem) => ui.Offset(
        inItem.dx + item.x + page.contentOrigin.dx,
        inItem.dy + item.y + page.contentOrigin.dy,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List data = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    _src = await EpubBookSource.openData(
      data,
      colors: const LayoutColors(
        text: ui.Color(0xFF1C1917),
        muted: ui.Color(0xFF78716C),
        link: ui.Color(0xFF2563EB),
        codeBackground: ui.Color(0xFFF2EFE6),
        rule: ui.Color(0xFFE7E2D6),
        quoteBar: ui.Color(0xFFD97706),
        paper: ui.Color(0xFFFFFFFF),
      ),
      typo: EbookTypo.forLanguage(null),
      fontFamily: 'NotoSansSC',
    );
    await _src.layoutAll();
  });

  tearDownAll(() => _src.dispose());

  test('1. 行矩形中心命中，itemIndex 正确', () {
    final _Spot s = _findSpot();
    final _TLine line = s.lines.first;
    final ui.Offset point = s.paper(line.rect.center);
    final PagedTextHit? hit = pagedHitTest(s.page, point, s.pageIndex);
    debugPrint('[1] 页=${s.pageIndex} item=${s.itemIndex} 命中=$hit 行中心=$point');
    expect(hit, isNotNull, reason: '行矩形中心没命中：$point');
    expect(hit!.page, s.pageIndex);
    expect(hit.itemIndex, s.itemIndex);
    expect(hit.charOffset, greaterThanOrEqualTo(0));
    expect(hit.charOffset, lessThanOrEqualTo(s.item.painter.plainText.length));
  });

  test('2. 往右挪半个字宽，charOffset 单调变大', () {
    final _Spot s = _findSpot();
    final TextPainter painter = s.item.painter;
    final _TLine line = s.lines.first;
    final PagedTextHit base = pagedHitTest(s.page, s.paper(line.rect.center), s.pageIndex)!;
    final ui.Offset c0 =
        painter.getOffsetForCaret(TextPosition(offset: base.charOffset), ui.Rect.zero);
    final ui.Offset c1 =
        painter.getOffsetForCaret(TextPosition(offset: base.charOffset + 1), ui.Rect.zero);
    expect(c0.dy, closeTo(c1.dy, 0.5), reason: '基准字的下一个字应当还在同一行');
    final double adv = c1.dx - c0.dx;
    expect(adv, greaterThan(0), reason: '一个字的宽度应当为正');

    // 从基准字的四分之一处起步（TextPainter 把「离哪个字更近」的分界放在半个
    // 字宽处），再往右挪半个字宽 —— 必然跨过那条分界，落点进到下一个字。
    final ui.Offset at = ui.Offset(c0.dx + adv * 0.25, line.rect.center.dy);
    final PagedTextHit first = pagedHitTest(s.page, s.paper(at), s.pageIndex)!;
    final PagedTextHit second =
        pagedHitTest(s.page, s.paper(at + ui.Offset(adv * 0.5, 0)), s.pageIndex)!;
    debugPrint('[2] 基准字=${base.charOffset} 1/4字宽处=${first.charOffset} '
        '+半字宽处=${second.charOffset} 字宽=$adv');
    expect(first.charOffset, base.charOffset);
    expect(second.charOffset, greaterThan(first.charOffset));
  });

  test('3. 点在页面空白处返回 null', () {
    final _Spot s = _findSpot();
    final PageSize size = s.page.size;
    final double y = s.paper(s.lines.first.rect.center).dy;
    // 下边距：纵向在所有 item 之外。左边距：与正文同高，但在行左沿之外。
    final PagedTextHit? below =
        pagedHitTest(s.page, ui.Offset(size.width / 2, size.height - 1), s.pageIndex);
    final PagedTextHit? left = pagedHitTest(s.page, ui.Offset(4, y), s.pageIndex);
    debugPrint('[3] 下边距=$below 左边距=$left 纸=${size.width}x${size.height} '
        '正文原点=${s.page.contentOrigin}');
    expect(below, isNull);
    expect(left, isNull);
  });

  test('4. 整行选择：text 是该行原文、rects 都在纸张内', () {
    final _Spot s = _findSpot();
    final _TLine line = s.lines.first;
    final String itemText = s.item.painter.plainText;
    final String expected = itemText.substring(line.start, line.end);
    final double y = line.rect.center.dy;
    // 行首：左沿往里一点；行尾：越过最后一个字（行尾空白算该行末尾）。
    final PagedTextHit a =
        pagedHitTest(s.page, s.paper(ui.Offset(line.rect.left + 0.2, y)), s.pageIndex)!;
    final PagedTextHit b =
        pagedHitTest(s.page, s.paper(ui.Offset(line.rect.right + 6, y)), s.pageIndex)!;
    final PagedSelection sel = pagedSelect(s.page, s.pageIndex, a, b)!;
    final ui.Rect paper = ui.Rect.fromLTWH(0, 0, s.page.size.width, s.page.size.height);
    debugPrint('[4] a=${a.charOffset} b=${b.charOffset} 期望行="${_snip(expected)}" '
        '选中="${_snip(sel.text)}" rects=${sel.rects.length} ${_bounds(sel.rects)}');
    expect(a.charOffset, line.start);
    expect(b.charOffset, line.end);
    expect(sel.text.trim(), expected.trim());
    expect(sel.text.trim(), isNotEmpty);
    expect(sel.hits, <PagedTextHit>[a, b]);
    // 一行就是一条：整行选择不该碎成好几条，也不该被合成外接框。
    expect(sel.rects, hasLength(1));
    for (final ui.Rect r in sel.rects) {
      expect(paper.contains(r.topLeft), isTrue, reason: '矩形越出纸张：$r');
      expect(r.right, lessThanOrEqualTo(paper.right + 0.001));
      expect(r.bottom, lessThanOrEqualTo(paper.bottom + 0.001));
      expect(r.height, greaterThan(0));
    }
  });

  test('5. 跨行选择：text 是两行拼接、rects 至少 2 条', () {
    final _Spot s = _findSpot();
    final TextPainter painter = s.item.painter;
    final String itemText = painter.plainText;
    final _TLine l1 = s.lines[0];
    final _TLine l2 = s.lines[1];
    final int mid = l2.start + ((l2.end - l2.start) ~/ 2);
    // b 落在第二行中间那个字上：点位由那个字的 caret 左沿给，不经过被测代码。
    final ui.Offset caret = painter.getOffsetForCaret(TextPosition(offset: mid), ui.Rect.zero);
    final PagedTextHit a =
        pagedHitTest(s.page, s.paper(ui.Offset(l1.rect.left + 0.2, l1.rect.center.dy)), s.pageIndex)!;
    final PagedTextHit b =
        pagedHitTest(s.page, s.paper(ui.Offset(caret.dx + 0.5, l2.rect.center.dy)), s.pageIndex)!;
    final PagedSelection sel = pagedSelect(s.page, s.pageIndex, a, b)!;
    debugPrint('[5] 第一行=[${l1.start},${l1.end}) 第二行=[${l2.start},${l2.end}) '
        'mid=$mid a=${a.charOffset} b=${b.charOffset} 选中="${_snip(sel.text)}" '
        'rects=${sel.rects.length} ${_bounds(sel.rects)}');
    expect(a.charOffset, l1.start);
    expect(b.charOffset, mid);
    // 逐字相等：软换行不占字符，所以这里不该有「清洗之后才对得上」的余地。
    expect(sel.text, itemText.substring(l1.start, mid));
    expect(sel.text, startsWith(itemText.substring(l1.start, l1.end)));
    expect(sel.text, endsWith(itemText.substring(l2.start, mid)));
    expect(sel.rects.length, greaterThanOrEqualTo(2));
    expect(sel.rects, hasLength(2));
  });

  test('6. 顺序颠倒与正序结果相同', () {
    final _Spot s = _findSpot();
    final TextPainter painter = s.item.painter;
    final _TLine l1 = s.lines[0];
    final _TLine l2 = s.lines[1];
    final int mid = l2.start + ((l2.end - l2.start) ~/ 2);
    final ui.Offset caret = painter.getOffsetForCaret(TextPosition(offset: mid), ui.Rect.zero);
    final PagedTextHit a =
        pagedHitTest(s.page, s.paper(ui.Offset(l1.rect.left + 0.2, l1.rect.center.dy)), s.pageIndex)!;
    final PagedTextHit b =
        pagedHitTest(s.page, s.paper(ui.Offset(caret.dx + 0.5, l2.rect.center.dy)), s.pageIndex)!;
    final PagedSelection forward = pagedSelect(s.page, s.pageIndex, a, b)!;
    final PagedSelection reverse = pagedSelect(s.page, s.pageIndex, b, a)!;
    debugPrint('[6] 正序 hits=${forward.hits} 倒序 hits=${reverse.hits} '
        'text相等=${forward.text == reverse.text} rects=${reverse.rects.length}');
    expect(reverse.text, forward.text);
    expect(reverse.hits, forward.hits);
    expect(reverse.rects, forward.rects);
  });

  test('7. rects 加过 contentOrigin（纸张坐标，不是正文区坐标）', () {
    final _Spot s = _findSpot();
    final ui.Offset origin = s.page.contentOrigin;
    expect(origin.dx, greaterThan(0), reason: '页边距为 0 的话这条就白测了');
    expect(origin.dy, greaterThan(0));

    final TextPainter painter = s.item.painter;
    final _TLine l1 = s.lines[0];
    final _TLine l2 = s.lines[1];
    final int mid = l2.start + ((l2.end - l2.start) ~/ 2);
    final ui.Offset caret = painter.getOffsetForCaret(TextPosition(offset: mid), ui.Rect.zero);
    final PagedTextHit a =
        pagedHitTest(s.page, s.paper(ui.Offset(l1.rect.left + 0.2, l1.rect.center.dy)), s.pageIndex)!;
    final PagedTextHit b =
        pagedHitTest(s.page, s.paper(ui.Offset(caret.dx + 0.5, l2.rect.center.dy)), s.pageIndex)!;
    final PagedSelection sel = pagedSelect(s.page, s.pageIndex, a, b)!;
    debugPrint('[7] origin=$origin item左上=[${s.item.x},${s.item.y}] '
        'rects=${sel.rects.length} ${_bounds(sel.rects)}');
    expect(sel.rects.length, greaterThanOrEqualTo(2));
    for (final ui.Rect r in sel.rects) {
      expect(r.left, greaterThanOrEqualTo(origin.dx));
      expect(r.top, greaterThanOrEqualTo(origin.dy));
    }
    // 不只是「比 0 大」：第一条的左沿至少到 item.x + origin.dx，证明偏移加过。
    expect(sel.rects.first.left, greaterThanOrEqualTo(s.item.x + origin.dx));
  });

  test('8. 两个落点不同页返回 null', () {
    final _Spot s = _findSpot();
    final PagedTextHit a = pagedHitTest(s.page, s.paper(s.lines.first.rect.center), s.pageIndex)!;
    final PagedTextHit onOtherPage = PagedTextHit(
      page: s.pageIndex + 1,
      itemIndex: a.itemIndex,
      charOffset: a.charOffset,
    );
    expect(pagedSelect(s.page, s.pageIndex, a, onOtherPage), isNull);
    expect(pagedSelect(s.page, s.pageIndex, onOtherPage, a), isNull);
  });
}

/// 找一个「文字够多、至少两行、首行够宽」的 item。
///
/// 跳过短文本与单行块（页码、装饰字）：它们测不出「行内」与「跨行」。
/// 从第 0 页往后找第一个满足的，八条测试说的是同一份真实排版结果。
_Spot _findSpot() {
  for (var p = 0; p < _src.pageCount; p++) {
    final LaidOutPage? page = _src.laidOutAt(p);
    if (page == null) continue;
    for (var i = 0; i < page.items.length; i++) {
      final PageItem item = page.items[i];
      if (item is! TextItem) continue;
      final String text = item.painter.plainText;
      if (text.trim().length < 16) continue;
      final List<_TLine> lines = _testLines(item);
      if (lines.length < 2) continue;
      if (lines[0].end - lines[0].start < 8) continue; // 首行至少 8 个字
      final _Spot spot =
          _Spot(pageIndex: p, page: page, itemIndex: i, item: item, lines: lines);
      debugPrint('[spot] 第 $p 页 item#$i 行数=${lines.length} 原文="${_snip(text)}" '
          'contentOrigin=${page.contentOrigin}');
      return spot;
    }
  }
  fail('样张里找不到可用的分页文字页');
}

/// 测试侧独立拆行：行分带用行高累加，行区间由「下一行的起点」界定，
/// 行内矩形用 getBoxesForSelection 的并集。
List<_TLine> _testLines(TextItem item) {
  final TextPainter painter = item.painter;
  final String text = painter.plainText;
  final List<LineMetrics> metrics = painter.computeLineMetrics();
  final List<double> tops = <double>[];
  var y = 0.0;
  for (final LineMetrics m in metrics) {
    tops.add(y);
    y += m.height;
  }
  final List<int> starts = <int>[0];
  for (var i = 1; i < metrics.length; i++) {
    final double mid = tops[i] + metrics[i].height / 2;
    starts.add(
      painter.getPositionForOffset(ui.Offset(0, mid)).offset.clamp(starts[i - 1], text.length),
    );
  }
  final List<_TLine> out = <_TLine>[];
  for (var i = 0; i < metrics.length; i++) {
    final int s = starts[i];
    final int e = i + 1 < metrics.length ? starts[i + 1] : text.length;
    var rect = ui.Rect.zero;
    if (e > s) {
      final boxes = painter.getBoxesForSelection(TextSelection(baseOffset: s, extentOffset: e));
      if (boxes.isNotEmpty) {
        double l = double.infinity;
        double t = double.infinity;
        double r = double.negativeInfinity;
        double b = double.negativeInfinity;
        for (final box in boxes) {
          final ui.Rect q = box.toRect();
          if (q.left < l) l = q.left;
          if (q.top < t) t = q.top;
          if (q.right > r) r = q.right;
          if (q.bottom > b) b = q.bottom;
        }
        rect = ui.Rect.fromLTRB(l, t, r, b);
      }
    }
    out.add(_TLine(index: i, start: s, end: e, rect: rect));
  }
  return out;
}

/// 摘 20 个字，换行符显示成斜杠。
String _snip(String s) {
  final String t = s.replaceAll(String.fromCharCode(10), '/');
  return t.length <= 20 ? t : '${t.substring(0, 20)}…';
}

/// 一组矩形的合并范围，便于把实测数字写进日志。
String _bounds(List<ui.Rect> rects) {
  if (rects.isEmpty) return '(空)';
  double l = rects.first.left;
  double t = rects.first.top;
  double r = rects.first.right;
  double b = rects.first.bottom;
  for (final ui.Rect x in rects) {
    if (x.left < l) l = x.left;
    if (x.top < t) t = x.top;
    if (x.right > r) r = x.right;
    if (x.bottom > b) b = x.bottom;
  }
  return 'L=${l.toStringAsFixed(1)} T=${t.toStringAsFixed(1)} '
      'R=${r.toStringAsFixed(1)} B=${b.toStringAsFixed(1)}';
}
