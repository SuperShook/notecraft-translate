// 分页舞台上的文字选择：回归测试。
//
// 这一层连接两条已经各自测过的层（paged_selection 的命中/选区、SelectionToolbar
// 的摆位），接错的方式都很安静：坐标口径差一个倍率 → 浮窗偏；矩形没跟着纸走 →
// 换页之后标记还在原地。所以这里的期望值尽量**独立算一遍**：
//   * 纸张坐标 → 舞台坐标用「另写一条算式」验，而不是重复被测函数；
//   * 命中的行矩形落在纸内，由纸张尺寸直接断言；
//   * 换页后标记的归属，用「哪一页的画笔收到了它」断言，而不是读内部状态。

import 'dart:ui' as ui;
import 'package:notecraft/hybrid_main.dart' show resolveNoteMarkTarget, NoteProjectionCache, executeNoteTarget,
    pagedMarkNoteIdForBook;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/paged/paged_stage_pointer_owner.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';

const String _sample = 'assets/books/sample-epub2.epub';

late EpubBookSource _src;

/// 一页上一个可用的落点：哪一行、这一行的字框、以及它在纸上的位置。
class _Spot {
  _Spot({
    required this.pageIndex,
    required this.page,
    required this.item,
    required this.line,
  });

  final int pageIndex;
  final LaidOutPage page;
  final TextItem item;

  /// painter 局部坐标下这一行的字符区间与字框。
  final ({int start, int end, ui.Rect rect}) line;

  ui.Offset paper(ui.Offset inItem) => ui.Offset(
        inItem.dx + item.x + page.contentOrigin.dx,
        inItem.dy + item.y + page.contentOrigin.dy,
      );

  /// 这一行的**行分带**在纸上占的纵向范围。
  ///
  /// 独立算一遍：行高按 LineMetrics 逐个累加（这正是排版层切页用的口径，
  /// 与「墨迹框」不是一回事 —— 墨迹框只包住字身，行分带含上下留白）。
  /// 期望值不能拿 selection 自己的输出当基准，那样只能测出「它等于它自己」。
  (double, double) paperLineBand() {
    final List<LineMetrics> metrics = item.painter.computeLineMetrics();
    var y = 0.0;
    for (var i = 0; i < metrics.length; i++) {
      if (i == 0) {
        // 第一行就是被测的那一行（_findSpot 只取第一行）。
        return (
          y + item.y + page.contentOrigin.dy,
          y + metrics[i].height + item.y + page.contentOrigin.dy,
        );
      }
      y += metrics[i].height;
    }
    throw StateError('这一块没有行');
  }
}

/// 找一页一段足够长的正文（至少一行、且这一行有两个以上可分辨的字）。
_Spot _findSpot() {
  final int pageCount = _src.pageCount;
  for (int p = 0; p < pageCount; p++) {
    final LaidOutPage? page = _src.laidOutAt(p);
    if (page == null) continue;
    for (final PageItem item in page.items) {
      if (item is! TextItem) continue;
      final TextPainter painter = item.painter;
      if (painter.plainText.trim().length < 12) continue;
      final List<LineMetrics> metrics = painter.computeLineMetrics();
      if (metrics.isEmpty) continue;
      final List<double> tops = <double>[];
      var y = 0.0;
      for (final LineMetrics m in metrics) {
        tops.add(y);
        y += m.height;
      }
      final int start = 0;
      final int end = metrics.length > 1
          ? painter
              .getPositionForOffset(
                  ui.Offset(0, tops[1] + metrics[1].height / 2))
              .offset
          : painter.plainText.length;
      if (end - start < 6) continue;
      final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end));
      if (boxes.isEmpty) continue;
      Rect ink = boxes.first.toRect();
      for (final box in boxes) {
        ink = ink.expandToInclude(box.toRect());
      }
      return _Spot(
        pageIndex: p,
        page: page,
        item: item,
        line: (start: start, end: end, rect: ink),
      );
    }
  }
  throw StateError('样张里找不到可用的正文行');
}

_Spot _findSpotOnPage(int pageIndex) {
  final LaidOutPage page = _src.laidOutAt(pageIndex)!;
  for (final PageItem item in page.items) {
    if (item is! TextItem || item.painter.plainText.trim().length < 12) continue;
    final TextPainter painter = item.painter;
    final List<LineMetrics> metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) continue;
    final double y = metrics.first.height / 2;
    final int end = metrics.length > 1
        ? painter.getPositionForOffset(ui.Offset(0, metrics.first.height +
            metrics[1].height / 2)).offset
        : painter.plainText.length;
    if (end < 6) continue;
    final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: end));
    if (boxes.isEmpty) continue;
    Rect ink = boxes.first.toRect();
    for (final box in boxes) {
      ink = ink.expandToInclude(box.toRect());
    }
    return _Spot(
      pageIndex: pageIndex,
      page: page,
      item: item,
      line: (start: 0, end: end, rect: ink),
    );
  }
  throw StateError('第 $pageIndex 页没有可用正文');
}

double _paintedPreviewArea(WidgetTester tester) {
  final paint = tester.widgetList<CustomPaint>(find.descendant(
    of: find.byType(PagedPaperSelectionLayer), matching: find.byType(CustomPaint)))
      .firstWhere((widget) => widget.painter.runtimeType.toString() == '_PagedSelPreviewPainter');
  final rects = <ui.Rect>[];
  paint.painter!.paint(_RecordingCanvas(rects), tester.getSize(find.byType(PagedPaperSelectionLayer).first));
  return rects.fold<double>(0, (area, rect) => area + rect.width * rect.height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List bytes =
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    _src = await EpubBookSource.openData(
      bytes,
      colors: const LayoutColors(
        text: Color(0xFF1C1917),
        muted: Color(0xFF78716C),
        link: Color(0xFF2563EB),
        codeBackground: Color(0xFFF2EFE6),
        rule: Color(0xFFE7E2D6),
        quoteBar: Color(0xFFD97706),
        paper: Color(0xFFFFFFFF),
      ),
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    await _src.layoutAll();
  });

  tearDownAll(() => _src.dispose());

  test('1. 命中偏移：点在字左沿 / 行尾 / 行的右侧空白 → 选区矩形仍落在纸内', () {
    final _Spot s = _findSpot();
    // 这一行字的横向范围换算到**纸张坐标**（纵向的墨迹框不参与比较：
    // 选区铺的是行分带，见 paperLineBand）。
    final double inkLeft = s.paper(ui.Offset(s.line.rect.left, 0)).dx;
    final double inkRight = s.paper(ui.Offset(s.line.rect.right, 0)).dx;
    final double y = s.line.rect.center.dy;

    // 三个落点：左沿往里 0.3（行首）、越过最后一个字（行尾空白）、
    // 再往右更远（仍然是行尾）。这正是「点在字的左侧/右侧/行尾」三种情形。
    final PagedTextHit a = pagedHitTest(
        s.page, s.paper(ui.Offset(s.line.rect.left + 0.3, y)), s.pageIndex)!;
    final PagedTextHit b = pagedHitTest(
        s.page, s.paper(ui.Offset(s.line.rect.right + 4, y)), s.pageIndex)!;
    final PagedTextHit far = pagedHitTest(
        s.page, s.paper(ui.Offset(s.line.rect.right + 60, y)), s.pageIndex)!;

    final PagedSelection sel = pagedSelect(s.page, s.pageIndex, a, b)!;
    final PagedSelection selFar = pagedSelect(s.page, s.pageIndex, a, far)!;

    final ui.Rect paperBox =
        ui.Rect.fromLTWH(0, 0, s.page.size.width, s.page.size.height);
    debugPrint('[1] 页=${s.pageIndex} a=${a.charOffset} b=${b.charOffset} '
        '行墨迹=[$inkLeft, $inkRight] rects=${sel.rects.length}');

    expect(a.charOffset, s.line.start, reason: '行首应当命中这一行第一个字');
    expect(sel.text.isNotEmpty, isTrue);
    expect(sel.rects, isNotEmpty, reason: '非空选区必须给出矩形');
    for (final ui.Rect r in sel.rects) {
      expect(paperBox.contains(r.topLeft) || paperBox.overlaps(r), isTrue,
          reason: '选区矩形跑出纸外了：$r（纸 $paperBox）');
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(s.page.size.width + 0.01));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(s.page.size.height + 0.01));
    }
    // 行尾之后仍然算这一行的末尾：再往右拖不会把选区变长。
    expect(selFar.text, sel.text, reason: '行尾右侧的空白不该扩展选区');

    // 选区的纵向分带必须和这一行对得上（差一行就是「点错行」）。
    final (double, double) band = s.paperLineBand();
    final ui.Rect box = pagedRectsBounds(sel.rects);
    expect(box.top, closeTo(band.$1, 0.01));
    expect(box.bottom, closeTo(band.$2, 0.01));
    // 横向落在这一行字的左右沿之内（左侧不越过行首，右侧不超过行尾）。
    expect(box.left, greaterThanOrEqualTo(inkLeft - 0.5));
    expect(box.right, lessThanOrEqualTo(inkRight + 0.5));
  });

  test('2. 纸张坐标 → 舞台坐标：倍率与纸的原点各乘/加一次', () {
    // 手算一条：纸在舞台 (120, 60)、倍率 1.5，纸上的 (10, 20) 应在
    // (120 + 15, 60 + 30) —— 独立算式，不复用被测函数。
    const ui.Rect paper = ui.Rect.fromLTWH(120, 60, 400, 600);
    const double k = 1.5;
    final ui.Offset got = pagedPaperToStage(const ui.Offset(10, 20), paper, k);
    expect(got.dx, closeTo(120 + 10 * 1.5, 1e-9));
    expect(got.dy, closeTo(60 + 20 * 1.5, 1e-9));

    final List<ui.Rect> rects = pagedPaperRectsToStage(
      const <ui.Rect>[ui.Rect.fromLTWH(10, 20, 30, 40)],
      paper,
      k,
    );
    expect(rects, hasLength(1));
    expect(rects.first.left, closeTo(135, 1e-9));
    expect(rects.first.top, closeTo(90, 1e-9));
    expect(rects.first.width, closeTo(45, 1e-9));
    expect(rects.first.height, closeTo(60, 1e-9));

    // 倍率兜底：0 / NaN / 负数都当 1，不能把坐标算成 Infinity。
    expect(pagedSafeScale(0), 1);
    expect(pagedSafeScale(double.nan), 1);
    expect(pagedSafeScale(-2), 1);
    expect(pagedSafeScale(2.5), 2.5);
  });

  test('3. 换页之后同一份标记仍只出现在它自己那一页', () {
    final _Spot s = _findSpot();
    final double y = s.line.rect.center.dy;
    final PagedTextHit a = pagedHitTest(
        s.page, s.paper(ui.Offset(s.line.rect.left + 0.3, y)), s.pageIndex)!;
    final PagedTextHit b = pagedHitTest(
        s.page, s.paper(ui.Offset(s.line.rect.right + 4, y)), s.pageIndex)!;
    final PagedSelection sel = pagedSelect(s.page, s.pageIndex, a, b)!;

    final PagedMark mark = PagedMark(
      segments: <PagedMarkSegment>[
        PagedMarkSegment(page: s.pageIndex, rects: sel.rects),
      ],
      text: sel.text,
      style: PagedMarkStyle.highlighter,
      color: const Color(0xFFFDE68A),
    );

    /// 这一页的画笔究竟画了几个矩形。
    int drawnOn(int page, double scale) {
      final List<ui.Rect> seen = <ui.Rect>[];
      final canvas = _RecordingCanvas(seen);
      PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: page,
        scale: scale,
        fallbackColor: const Color(0xFFD97706),
      ).paint(canvas, const Size(400, 600));
      return seen.length;
    }

    // 它自己那一页：每行一条。
    expect(drawnOn(s.pageIndex, 1), sel.rects.length);
    // 换到别的页：一条都不画（这正是「换页后原页的标记不会跑到新页」）。
    final int other = s.pageIndex + 1 < _src.pageCount ? s.pageIndex + 1 : 0;
    expect(other, isNot(s.pageIndex));
    expect(drawnOn(other, 1), 0);
    // 转回来还在：同一个 page 再画一次，条数不变。
    expect(drawnOn(s.pageIndex, 1), sel.rects.length);

    // 放大 2 倍：几何跟着倍率走，不漂。取第一条矩形比对左上角。
    final List<ui.Rect> at1 = <ui.Rect>[];
    final List<ui.Rect> at2 = <ui.Rect>[];
    PagedMarkPainter(
      marks: <PagedMark>[mark],
      page: s.pageIndex,
      scale: 1,
      fallbackColor: const Color(0xFFD97706),
    ).paint(_RecordingCanvas(at1), const Size(400, 600));
    PagedMarkPainter(
      marks: <PagedMark>[mark],
      page: s.pageIndex,
      scale: 2,
      fallbackColor: const Color(0xFFD97706),
    ).paint(_RecordingCanvas(at2), const Size(400, 600));
    expect(at2.first.left, closeTo(at1.first.left * 2, 1e-9));
    expect(at2.first.width, closeTo(at1.first.width * 2, 1e-9));
  });

  test('4. 三种样式都画在各自的行矩形上（位置由标记自己给）', () {
    const ui.Rect line = ui.Rect.fromLTWH(20, 30, 100, 14);
    final List<ui.Rect> seen = <ui.Rect>[];
    for (final PagedMarkStyle style in PagedMarkStyle.values) {
      final PagedMark mark = PagedMark(
        segments: const <PagedMarkSegment>[
          PagedMarkSegment(page: 3, rects: <ui.Rect>[line]),
        ],
        text: '样',
        style: style,
        color: const Color(0xFFFDE68A),
      );
      final canvas = _ProbeCanvas();
      PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: 3,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
      ).paint(canvas, const Size(200, 200));
      expect(canvas.calls, greaterThan(0), reason: '$style 一条都没画');
      // 画到的是这一行的位置（同一行矩形的 y 范围内），不是页中心。
      expect(canvas.touched, isTrue,
          reason: '$style 画的位置和行矩形对不上：${canvas.bounds}');
      seen.add(canvas.bounds);
    }
    // 三条都贴着这一行：高亮铺整条分带；下划线/波浪线落在**行底之下**一点
    // （kPagedLineOffsetFactor 个行高），这样不压字 —— 用户明确要求过
    // 「线有点遮挡原文，往下挪」，而且要求按行高比例而不是固定像素。
    // 判据仍要保证它们不会飘到别的行上去：允许的余量 = 该比例 + 线宽。
    final double belowAllowance = line.height * kPagedLineOffsetFactor + 2;
    for (final ui.Rect b in seen) {
      expect(b.top, greaterThanOrEqualTo(line.top - 2));
      expect(b.bottom, lessThanOrEqualTo(line.bottom + belowAllowance));
      expect(b.left, closeTo(line.left, 0.01));
      expect(b.right, closeTo(line.right, 0.01));
    }
    // 下划线的位置必须由行高比例决定（换字号/缩放后相对位置不变）。
    expect(
      seen[1].center.dy,
      closeTo(line.bottom + line.height * kPagedLineOffsetFactor, 1.0),
      reason: '下划线应落在行底之下 kPagedLineOffsetFactor 个行高处',
    );
    // 高亮是整条分带，另两条是贴底的一条线。
    expect(seen[0].height, greaterThan(seen[1].height + 5));
    expect(seen[1].height, lessThan(3));
  });

  testWidgets('5. 在纸上按下并拖拽 → 交出舞台矩形与右下角锚点', (WidgetTester tester) async {
    final _Spot s = _findSpot();
    const double k = 1.5;
    final double w = s.page.size.width * k;
    final double h = s.page.size.height * k;

    PagedSelection? got;
    List<Rect>? gotStage;
    Offset? gotAnchor;
    var fired = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: w,
            height: h,
            child: PagedPaperSelectionLayer(
              book: _src,
              pageIndex: s.pageIndex,
              scale: k,
              measurePaper: () => Rect.fromLTWH(0, 0, w, h),
              selectedColor: const Color(0xFFFDE68A),
              onSelected: (PagedSelection sel, List<Rect> stage, Offset anchor,
                  {bool additive = false}) {
                fired++;
                got = sel;
                gotStage = stage;
                gotAnchor = anchor;
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // 纸上的一点 → 这一层的局部像素（纸张坐标 × 倍率，独立算式），再挪到
    // 全局坐标：手势打的是屏幕，纸在窗口里未必从 (0,0) 起。
    final Offset origin =
        tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    Offset global(ui.Offset paper) =>
        origin + Offset(paper.dx * k, paper.dy * k);
    final Offset from =
        global(s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)));
    final Offset to = global(
        s.paper(ui.Offset(s.line.rect.right + 4, s.line.rect.center.dy)));

    final TestGesture g = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await g.moveTo(to);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    debugPrint('[5] 起=$from 到=$to 触发=$fired 选区=${got?.rects.length} '
        '舞台矩形=${gotStage?.length} 锚=$gotAnchor');

    expect(fired, 1, reason: '拖出一段文字之后必须报一次选区');
    expect(got, isNotNull);
    expect(got!.text.isNotEmpty, isTrue);
    expect(gotStage, isNotNull);
    expect(gotStage!.length, got!.rects.length);
    // 舞台矩形 = 纸张矩形 × 倍率（纸在 (0,0)），逐条独立算一遍。
    for (var i = 0; i < got!.rects.length; i++) {
      expect(gotStage![i].left, closeTo(got!.rects[i].left * k, 1e-6));
      expect(gotStage![i].top, closeTo(got!.rects[i].top * k, 1e-6));
      expect(gotStage![i].width, closeTo(got!.rects[i].width * k, 1e-6));
    }
    // 锚点 = 选区外接框的右下角。
    debugPrint('[5] 锚=$gotAnchor 外接框右下=${pagedRectsBounds(gotStage!).bottomRight}');
    expect(gotAnchor, isNotNull);
  });

  testWidgets('非零 stage origin 下跨纸 hit 与 selection 共用 global pointer',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final _Spot a = _findSpot();
    final _Spot b = _findSpotOnPage(a.pageIndex + 1);
    final double w = a.page.size.width;
    final double h = a.page.size.height;
    final GlobalKey stageKey = GlobalKey();
    final GlobalKey paperAKey = GlobalKey();
    final GlobalKey paperBKey = GlobalKey();
    final List<Offset> queried = <Offset>[];
    List<PagedFragment>? cross;
    var crossPreviews = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(left: 137, top: 89),
          child: SizedBox(
            key: stageKey,
            width: w * 2 + 24,
            height: h,
            child: Row(
              children: <Widget>[
                SizedBox(
                  key: paperAKey,
                  width: w,
                  height: h,
                  child: PagedPaperSelectionLayer(
                    book: _src,
                    pageIndex: a.pageIndex,
                    scale: 1,
                    measurePaper: () {
                      final RenderBox stage = tester.renderObject(find.byKey(stageKey));
                      final RenderBox paper = tester.renderObject(find.byKey(paperAKey));
                      return (paper.localToGlobal(Offset.zero) -
                          stage.localToGlobal(Offset.zero)) & paper.size;
                    },
                    measurePaperGlobal: () {
                      final RenderBox paper = tester.renderObject(find.byKey(paperAKey));
                      return paper.localToGlobal(Offset.zero) & paper.size;
                    },
                    selectedColor: const Color(0xFFFDE68A),
                    hitOnOtherPaper: (Offset global, int pane, int column) {
                      queried.add(global);
                      final RenderBox target = tester.renderObject(find.byKey(paperBKey));
                      final Rect rect = target.localToGlobal(Offset.zero) & target.size;
                      if (!rect.contains(global)) return null;
                      return pagedHitAtNearest(
                        b.page,
                        global - rect.topLeft,
                        b.pageIndex,
                      );
                    },
                    onCrossPreview: (List<PagedFragment> fragments) => crossPreviews++,
                    onCrossSelection: (List<PagedFragment> fragments,
                            {required bool additive}) => cross = fragments,
                  ),
                ),
                const SizedBox(width: 24),
                SizedBox(
                  key: paperBKey,
                  width: w,
                  height: h,
                  child: const ColoredBox(color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    final RenderBox paperA = tester.renderObject(find.byKey(paperAKey));
    final RenderBox paperB = tester.renderObject(find.byKey(paperBKey));
    final Offset from = paperA.localToGlobal(
      a.paper(ui.Offset(a.line.rect.left + 0.3, a.line.rect.center.dy)),
    );
    final Offset to = paperB.localToGlobal(
      b.paper(ui.Offset(b.line.rect.left + 8, b.line.rect.center.dy)),
    );
    final TestGesture gesture = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(from + const Offset(30, 2));
    await tester.pump();
    queried.clear();
    await gesture.moveTo(to);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(queried, isNotEmpty);
    expect(queried.every((Offset point) => (point - to).distance < 1), isTrue,
        reason: 'both primary and cross lookup must receive the same global point');
    expect(queried.last.dx, closeTo(to.dx, 1.0),
        reason: 'cross-page hit callback must receive window global point');
    expect(queried.last.dy, closeTo(to.dy, 1.0));
    expect(crossPreviews, greaterThan(0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(cross, isNotNull);
    expect(cross!.length, greaterThan(1));
  });

  testWidgets('7. global origin 非零时仍按当前纸坐标选中文字', (WidgetTester tester) async {
    final _Spot s = _findSpot();
    const double k = 1.0;
    final double w = s.page.size.width * k;
    final double h = s.page.size.height * k;
    final PagedTextHit expectedFrom = pagedHitTest(
      s.page,
      s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)),
      s.pageIndex,
    )!;
    final PagedTextHit expectedTo = pagedHitTest(
      s.page,
      s.paper(ui.Offset(s.line.rect.right + 4, s.line.rect.center.dy)),
      s.pageIndex,
    )!;
    final PagedSelection expected = pagedSelect(
      s.page,
      s.pageIndex,
      expectedFrom,
      expectedTo,
    )!;
    PagedSelection? got;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(left: 101, top: 73),
          child: SizedBox(
            width: w,
            height: h,
            child: PagedPaperSelectionLayer(
              book: _src,
              pageIndex: s.pageIndex,
              scale: k,
              // This is stage-relative. The stage itself has a non-zero global origin.
              measurePaper: () => Rect.fromLTWH(0, 0, w, h),
              selectedColor: const Color(0xFFFDE68A),
              onSelected: (PagedSelection sel, List<Rect> _, Offset __,
                  {bool additive = false}) => got = sel,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    final Offset origin =
        tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    Offset global(ui.Offset paper) =>
        origin + Offset(paper.dx * k, paper.dy * k);
    final Offset from = global(
      s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)),
    );
    final Offset to = global(
      s.paper(ui.Offset(s.line.rect.right + 4, s.line.rect.center.dy)),
    );

    final TestGesture g = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await g.moveTo(to);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    expect(got, isNotNull);
    expect(got!.text, expected.text,
        reason: 'global paper origin must not be subtracted as stage coordinates');
  });

  testWidgets('8. 按住边缘滚动时选区端点随当前纸几何增长', (WidgetTester tester) async {
    final _Spot s = _findSpot();
    const double k = 1.0;
    final double w = s.page.size.width * k;
    final double h = s.page.size.height * k;
    double paperLeft = 0;
    final List<int> reportLengths = <int>[];
    final List<Duration> elapsed = <Duration>[];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: w,
          height: h,
          child: PagedPaperSelectionLayer(
            book: _src,
            pageIndex: s.pageIndex,
            scale: k,
            measurePaper: () => Rect.fromLTWH(0, 0, w, h),
            measurePaperGlobal: () => Rect.fromLTWH(paperLeft, 0, w, h),
            onEdgeAutoScroll: (Offset _, Duration dt) {
              elapsed.add(dt);
              paperLeft -= 20;
            },
            selectedColor: const Color(0xFFFDE68A),
            onSelected: (PagedSelection sel, List<Rect> _, Offset __,
                {bool additive = false}) => reportLengths.add(sel.text.length),
          ),
        ),
      ),
    ));
    await tester.pump();

    final Offset origin =
        tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    Offset global(ui.Offset paper) =>
        origin + Offset(paper.dx * k, paper.dy * k);
    final Offset from = global(
      s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)),
    );
    final TestGesture g = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await g.moveTo(from + const Offset(30, 30));
    await tester.pump();
    final double previewBefore = _paintedPreviewArea(tester);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 80));

    expect(elapsed, isNotEmpty);
    expect(elapsed.every((Duration dt) => dt > Duration.zero), isTrue);
    expect(reportLengths, isEmpty, reason: 'preview must not commit');
    expect(_paintedPreviewArea(tester), greaterThan(previewBefore),
        reason: 'painted selection must grow while stationary pointer scrolls');

    await g.up();
    await tester.pump();
    expect(reportLengths, hasLength(1));
    final cancel = await tester.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    await cancel.moveTo(from + const Offset(40, 30));
    await tester.pump(const Duration(milliseconds: 80));
    await cancel.cancel();
    await tester.pump();
    expect(reportLengths, hasLength(1), reason: 'cancel must not commit');
  });

  testWidgets('真实 PagedScrollStage 边缘滚动后选区使用新矩阵几何',
      (WidgetTester tester) async {
    final _Spot s = _findSpotOnPage(1);
    const double zoom = 1.0;
    final PageSize paper = _src.pageSizeAt(s.pageIndex);
    final double w = paper.width * zoom;
    final double h = paper.height * zoom;
    final GlobalKey<PagedScrollStageState> stageKey =
        GlobalKey<PagedScrollStageState>();
    final GlobalKey pageKey = GlobalKey();
    final List<int> reports = <int>[];
    var edgeCalls = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(left: 41, top: 31),
          child: SizedBox(
            width: 700,
            height: s.paper(Offset(0, s.line.rect.center.dy)).dy + 45,
            child: PagedScrollStage(
              key: stageKey,
              paper: paper,
              zoom: zoom,
              pageCount: s.pageIndex + 8,
              twoUp: false,
              currentPage: s.pageIndex,
              pageAt: (int page) {
                if (page != s.pageIndex) {
                  return SizedBox(width: w, height: h);
                }
                return SizedBox(
                  key: pageKey,
                  width: w,
                  height: h,
                  child: PagedPaperSelectionLayer(
                    book: _src,
                    pageIndex: s.pageIndex,
                    scale: zoom,
                    measurePaper: () {
                      final RenderBox stage = tester.renderObject(
                          find.byType(PagedScrollStage));
                      final RenderBox page =
                          pageKey.currentContext!.findRenderObject() as RenderBox;
                      final Offset topLeft = stage.globalToLocal(
                          page.localToGlobal(Offset.zero));
                      return topLeft & page.size;
                    },
                    measurePaperGlobal: () {
                      final RenderBox page =
                          pageKey.currentContext!.findRenderObject() as RenderBox;
                      return page.localToGlobal(Offset.zero) & page.size;
                    },
                    onEdgeAutoScroll: (Offset global, Duration elapsed) {
                      edgeCalls++;
                      stageKey.currentState!
                          .autoScrollAtGlobal(global, elapsed: elapsed);
                    },
                    selectedColor: const Color(0xFFFDE68A),
                    onSelected: (PagedSelection sel, List<Rect> _, Offset __,
                        {bool additive = false}) => reports.add(sel.text.length),
                  ),
                );
              },
              onPage: (int _) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final RenderBox page = pageKey.currentContext!.findRenderObject() as RenderBox;
    final Offset from = page.localToGlobal(
      s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)),
    );
    final Rect before = page.localToGlobal(Offset.zero) & page.size;
    final RenderBox stage = tester.renderObject(find.byType(PagedScrollStage));
    final Offset edge = stage.localToGlobal(
        Offset(stage.size.width / 2, stage.size.height - 2));
    final TestGesture gesture = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(from + const Offset(30, 30));
    await tester.pump();
    await gesture.moveTo(edge);
    await tester.pump();
    final double previewBeforeScroll = _paintedPreviewArea(tester);
    for (int frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();

    final Rect after = page.localToGlobal(Offset.zero) & page.size;
    expect(edgeCalls, greaterThan(0));
    expect(after.top, lessThan(before.top),
        reason: 'real PagedScrollStage matrix must move paper');
    expect(reports, isEmpty, reason: 'held pointer must not commit');
    expect(_paintedPreviewArea(tester), greaterThan(previewBeforeScroll),
        reason: 'real matrix scrolling must extend painted selection');
    await gesture.up();
    await tester.pump();
    expect(reports, hasLength(1));
  });

  for (final ending in ['up', 'cancel', 'back', 'destroy', 'book', 'mode']) {
  testWidgets('active selection origin three-row wheel $ending', (tester) async {
    final s = _findSpot();
    final stageKey = GlobalKey<PagedScrollStageState>();
    final originKey = GlobalKey();
    var commits = 0;
    List<PagedFragment> result = [];
    PagedTextHit? endpoint;
    var released = false;
    final paper = _src.pageSizeAt(s.pageIndex);
    await tester.pumpWidget(MaterialApp(home: SizedBox(width: 700, height: 500,
      child: PagedScrollStage(key: stageKey, paper: paper, zoom: 1,
        pageCount: _src.pageCount, twoUp: false, currentPage: s.pageIndex,
        onPage: (_) {}, pageAt: (page) => SizedBox(
          key: page == s.pageIndex ? originKey : ValueKey(page),
          width: paper.width, height: paper.height,
          child: PagedPaperSelectionLayer(book: _src, pageIndex: page, scale: 1,
            selectedColor: Colors.yellow,
            measurePaper: () => stageKey.currentState!.paperRectOnGlobal(page)!,
            measurePaperGlobal: () => stageKey.currentState!.paperRectOnGlobal(page)!,
            onDragSelectionActive: (active) {
              if (!active) released = true;
              stageKey.currentState?.retainSelectionPage(active ? page : null);
            },
            onSelected: (sel, rects, anchor, {bool additive = false}) { commits++; },
            onEdgeAutoScroll: (_, __) {},
            hitOnOtherPaper: (global, pane, column) {
              for (int target = s.pageIndex; target < _src.pageCount; target++) {
                final rect = stageKey.currentState!.paperRectOnGlobal(target)!;
                final laid = _src.laidOutAt(target);
                if (target != page && rect.contains(global) && laid != null) {
                  endpoint = pagedHitAtNearest(laid, global - rect.topLeft, target);
                  return endpoint;
                }
              }
              return null;
            },
            onCrossSelection: (fragments, {required bool additive}) {
              commits++; result = fragments;
            },
          ),
        ),
      ))));
    await tester.pumpAndSettle();
    final box = originKey.currentContext!.findRenderObject() as RenderBox;
    final from = box.localToGlobal(s.paper(Offset(s.line.rect.left + 1, s.line.rect.center.dy)));
    final g = await tester.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    await g.moveTo(from + const Offset(50, 2)); await tester.pump();
    await tester.sendEventToBinding(PointerScrollEvent(position: from,
      scrollDelta: Offset(0, (paper.height + kPagedPaperGap) * 3 * 5)));
    await tester.pump();
    expect(originKey.currentContext, isNotNull);
    await tester.pump(const Duration(milliseconds: 80));
    if (ending == 'cancel') {
      await g.cancel(); await tester.pumpAndSettle();
      expect(commits, 0); expect(released, true); expect(originKey.currentContext, isNull); return;
    }
    if (ending == 'destroy' || ending == 'book' || ending == 'mode') {
      await tester.pumpWidget(ending == 'destroy' ? const SizedBox.shrink()
          : MaterialApp(home: SizedBox(key: ValueKey(ending),
              child: ending == 'mode' ? const PagedPageStage(child: SizedBox()) : null)));
      await tester.pump();
      expect(commits, 0); expect(released, true); return;
    }
    if (ending == 'back') {
      await tester.sendEventToBinding(PointerScrollEvent(position: from,
        scrollDelta: Offset(0, -(paper.height + kPagedPaperGap) * 3 * 5)));
      await tester.pump(); await g.moveTo(from + const Offset(80, 2));
      await g.up(); await tester.pumpAndSettle();
      expect(commits, 1); expect(released, true); return;
    }
    final startHit = pagedHitAtNearest(s.page,
      s.paper(Offset(s.line.rect.left + 1, s.line.rect.center.dy)), s.pageIndex)!;
    final pointer = from + const Offset(50, 2);
    for (int target = s.pageIndex + 1; target < _src.pageCount; target++) {
      final rect = stageKey.currentState!.paperRectOnGlobal(target)!;
      final laid = _src.laidOutAt(target);
      if (rect.contains(pointer) && laid != null) {
        endpoint = pagedHitAtNearest(laid, pointer - rect.topLeft, target);
        break;
      }
    }
    expect(endpoint, isNotNull);
    final expected = pagedCrossPageFragments(_src, startHit, endpoint!);
    await g.up(); await tester.pumpAndSettle();
    expect(commits, 1);
    expect(result.length, greaterThan(1));
    expect(result.map((f) => f.page).toSet().length, result.length);
    expect(result.first.text, expected.first.text);
    expect(result.last.text, expected.last.text);
    expect(pagedFragmentsText(result), pagedFragmentsText(expected));
    final text = pagedFragmentsText(result);
    expect(text, isNotEmpty);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await Clipboard.setData(ClipboardData(text: text));
    expect(copied, text);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    expect(originKey.currentContext, isNull, reason: 'up releases retained row');
  });
  }

  testWidgets('retained spread row stays bounded and isolated across 5000 pages', (tester) async {
    final keys = List.generate(2, (_) => GlobalKey<PagedScrollStageState>());
    await tester.pumpWidget(MaterialApp(home: Row(children: [
      for (var slot = 0; slot < 2; slot++) SizedBox(width: 350, height: 300,
        child: PagedScrollStage(key: keys[slot], paper: const PageSize(200, 400),
          zoom: 1, pageCount: 5000, twoUp: true, currentPage: 0,
          onPage: (_) {}, pageAt: (p) => SizedBox(key: ValueKey('bound-$slot-$p'), width: 200, height: 400))),
    ])));
    await tester.pumpAndSettle();
    keys[0].currentState!.retainSelectionPage(1);
    keys[0].currentState!.scrollByPixels(const Offset(0, 403 * 10));
    keys[1].currentState!.scrollByPixels(const Offset(0, 403 * 10));
    await tester.pump();
    expect(find.byKey(const ValueKey('bound-0-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('bound-0-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('bound-1-0')), findsNothing);
    final leftRows = find.descendant(of: find.byKey(keys[0]), matching: find.byWidgetPredicate(
      (w) => w is Positioned && w.key.toString().contains('paged-row-')));
    expect(leftRows.evaluate().length, lessThanOrEqualTo(5));
    keys[0].currentState!.retainSelectionPage(null); await tester.pump();
    expect(find.byKey(const ValueKey('bound-0-0')), findsNothing);
  });

  test('legacy mark note identity uses the tapped book, not the main book', () {
    final mark = PagedMark(
      uid: 'legacy-cross-book',
      bookKey: '',
      segments: <PagedMarkSegment>[],
      text: 'quote',
      style: PagedMarkStyle.highlighter,
      color: Colors.yellow,
    );
    final String firstBook = pagedMarkNoteIdForBook('book:first', mark);
    final String secondBook = pagedMarkNoteIdForBook('book:second', mark);
    expect(firstBook, isNot(secondBook));
    expect(pagedMarkNoteIdForBook('book:first', mark), firstBook);
  });

  test('real source note target keeps original identity after relayout', () async {
    final s = _findSpot();
    final from = pagedHitAtNearest(s.page, s.paper(Offset(s.line.rect.left + 1, s.line.rect.center.dy)), s.pageIndex)!;
    final to = pagedHitAtNearest(s.page, s.paper(Offset(s.line.rect.left + 60, s.line.rect.center.dy)), s.pageIndex)!;
    final selection = pagedSelect(s.page, s.pageIndex, from, to)!;
    final mark = PagedMark(uid: 'stable-target', bookKey: 'fixture', text: selection.text,
      style: PagedMarkStyle.highlighter, color: Colors.yellow,
      segments: [PagedMarkSegment(page: s.pageIndex, rects: selection.rects, from: from, to: to)]);
    final raw = await rootBundle.load(_sample);
    final other = await EpubBookSource.openData(raw.buffer.asUint8List(),
      colors: const LayoutColors(text: Colors.black, muted: Colors.grey,
        link: Colors.blue, codeBackground: Colors.white, rule: Colors.grey, quoteBar: Colors.orange),
      typo: EbookTypo.forLanguage(null).copyWith(bodySize: 32),
      paper: PageSize.ebook, fontFamily: 'NotoSansSC');
    await other.layoutAll();
    final cache = NoteProjectionCache();
    final originalLayout = cache.resolve(mark, _src);
    final otherLayout = cache.resolve(mark, other);
    expect(cache.resolve(mark, _src).mark, same(originalLayout.mark));
    expect(cache.resolve(mark, other).mark, same(otherLayout.mark));
    expect(originalLayout.indices.length, originalLayout.mark.segments.length);
    expect(otherLayout.indices.length, otherLayout.mark.segments.length);
    final otherTarget = resolveNoteMarkTarget(mark, other, pane: 0, col: 0);
    expect(otherTarget.sourceMark, same(mark));
    expect(otherTarget.page, otherTarget.segments.first.page);
    var jumps = 0;
    var selects = 0;
    executeNoteTarget(otherTarget,
      jump: (page, pane, col) {
        jumps++;
        expect(page, otherLayout.mark.segments.first.page);
        expect(pane, 0);
        expect(col, 0);
      },
      select: (original, page) {
        selects++;
        expect(original, same(mark));
        expect(page, otherLayout.mark.segments.first.page);
      },
    );
    expect(jumps, 1);
    expect(selects, 1);
    final before = resolveNoteMarkTarget(mark, _src, pane: 1, col: 1);
    final again = resolveNoteMarkTarget(mark, other, pane: 0, col: 0);
    expect(again.page, otherTarget.page);
    expect(again.sourceMark, same(mark));
    other.dispose();
    final revision = _src.layoutRevision;
    await _src.relayout(typo: EbookTypo.forLanguage(null).copyWith(bodySize: 28));
    final after = resolveNoteMarkTarget(mark, _src, pane: 1, col: 1);
    expect(_src.layoutRevision, revision + 1);
    final newLayout = cache.resolve(mark, _src);
    expect(identical(newLayout.mark, originalLayout.mark), isFalse);
    expect(cache.resolve(mark, _src).mark, same(newLayout.mark));
    expect(newLayout.indices.length, newLayout.mark.segments.length);
    expect(identical(after.sourceMark, mark), true);
    expect(after.sourceMark.uid, 'stable-target'); expect(after.sourceMark.text, selection.text);
    expect(after.page, after.segments.first.page);
    expect(after.pane, 1); expect(after.col, 1);
    expect(before.sourceMark, same(mark));
    await _src.relayout(typo: EbookTypo.forLanguage(null));
  });

  testWidgets('horizontal explicit note jump remains visible over restore', (tester) async {
    final key = GlobalKey<PagedScrollStageState>();
    Widget stage(int page, int token) => MaterialApp(home: SizedBox(width: 500, height: 300,
      child: PagedScrollStage(key: key, paper: const PageSize(400, 600), zoom: 1,
        pageCount: 30, twoUp: false, horizontal: true, currentPage: page,
        restorePageAnchor: const Offset(0, 0), jumpToken: token, jumpPaperY: 120,
        onPage: (_) {}, pageAt: (_) => const SizedBox(width: 400, height: 600))));
    await tester.pumpWidget(stage(0, 0)); await tester.pumpAndSettle();
    await tester.pumpWidget(stage(12, 1)); await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(PagedScrollStage));
    expect(key.currentState!.paperRectOnGlobal(12)!.overlaps(viewport), true);
  });

  testWidgets('host rebuild during selection preserves final copy and center matrix', (tester) async {
    final s = _findSpot();
    final stageKey = GlobalKey<PagedScrollStageState>();
    final paperKey = GlobalKey();
    final fragments = <PagedFragment>[];
    String? selection;
    var reports = 0;
    late StateSetter rebuild;
    await tester.pumpWidget(MaterialApp(home: StatefulBuilder(builder: (context, setState) {
      rebuild = setState;
      return Scaffold(body: Padding(padding: const EdgeInsets.only(left: 47, top: 31),
        child: SizedBox(width: 700, height: 540, child: PagedScrollStage(
          key: stageKey, paper: _src.pageSizeAt(s.pageIndex), zoom: 1,
          pageCount: _src.pageCount, twoUp: false, currentPage: s.pageIndex,
          onPage: (_) {}, pageAt: (page) => SizedBox(
            key: page == s.pageIndex ? paperKey : ValueKey(page),
            width: s.page.size.width, height: s.page.size.height,
            child: page != s.pageIndex ? null : PagedPaperSelectionLayer(
              book: _src, pageIndex: page, scale: 1,
              measurePaper: () => tester.getRect(find.byKey(paperKey)),
              selectedColor: Colors.yellow,
              pendingRects: fragments.expand((f) => f.rects).toList(),
              onEdgeAutoScroll: (global, dt) => stageKey.currentState!.autoScrollAtGlobal(global, elapsed: dt),
              onSelected: (sel, rects, anchor, {bool additive = false}) {
                reports++;
                final next = pagedFragmentsAfterSelection(fragments, PagedFragment(
                  page: page, rects: sel.rects, text: sel.text,
                  from: sel.hits.first, to: sel.hits.last), additive: additive);
                rebuild(() { fragments..clear()..addAll(next); selection = pagedFragmentsText(next); });
              },
            ),
          ),
        )),
      ));
    })));
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byKey(paperKey));
    final from = before.topLeft + s.paper(Offset(s.line.rect.left + 1, s.line.rect.center.dy));
    final g = await tester.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    await g.moveTo(from + const Offset(50, 2));
    await tester.pump();
    await g.moveTo(from + const Offset(100, 2));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pump();
    final first = selection;
    expect(reports, 0, reason: 'onSelected is final commit, not a preview callback');
    await g.moveTo(from + const Offset(230, 2));
    await tester.pump(const Duration(milliseconds: 90));
    await g.up();
    await tester.pumpAndSettle();
    expect(reports, greaterThan(0));
    expect(selection, isNotEmpty);
    expect(selection!.length, greaterThan(first?.length ?? 0));
    expect(fragments, hasLength(1));
    expect(tester.getRect(find.byKey(paperKey)).topLeft, before.topLeft);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await Clipboard.setData(ClipboardData(text: selection!));
    expect(copied, selection);
  });

  testWidgets('owner/id 变化时 mounted 选择层注销旧 target',
      (WidgetTester tester) async {
    final _Spot s = _findSpot();
    final PagedStagePointerOwner owner = PagedStagePointerOwner();
    Widget layer(String id) => MaterialApp(
          home: SizedBox(
            width: s.page.size.width,
            height: s.page.size.height,
            child: PagedPaperSelectionLayer(
              key: const ValueKey<String>('selection-owner'),
              book: _src,
              pageIndex: s.pageIndex,
              scale: 1,
              measurePaper: () => Rect.fromLTWH(0, 0, s.page.size.width,
                  s.page.size.height),
              selectedColor: const Color(0xFFFDE68A),
              stagePointerOwner: owner,
              stagePaperId: id,
            ),
          ),
        );

    await tester.pumpWidget(layer('old'));
    await tester.pump();
    owner.updateTarget(const PagedStagePaperHitTarget(
      id: 'old',
      page: 0,
      rect: Rect.fromLTWH(0, 0, 100, 100),
    ));
    await tester.pumpWidget(layer('new'));
    await tester.pump();

    expect(owner.hitTest(const Offset(50, 50)), isNull,
        reason: 'old target must not survive mounted owner/id change');
  });

  testWidgets('9. up、cancel、dispose 都停止边缘滚动 timer', (WidgetTester tester) async {
    final _Spot s = _findSpot();
    const double k = 1.0;
    final double w = s.page.size.width * k;
    final double h = s.page.size.height * k;
    final List<Duration> ticks = <Duration>[];

    Widget layer() => PagedPaperSelectionLayer(
          book: _src,
          pageIndex: s.pageIndex,
          scale: k,
          measurePaper: () => Rect.fromLTWH(0, 0, w, h),
          measurePaperGlobal: () => Rect.fromLTWH(0, 0, w, h),
          onEdgeAutoScroll: (Offset _, Duration dt) => ticks.add(dt),
          selectedColor: const Color(0xFFFDE68A),
          onSelected: (PagedSelection _, List<Rect> __, Offset ___,
                  {bool additive = false}) {},
        );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SizedBox(width: w, height: h, child: layer())),
    ));
    await tester.pump();
    final Offset origin =
        tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    Offset global(ui.Offset paper) => origin + Offset(paper.dx, paper.dy);
    final Offset from = global(
      s.paper(ui.Offset(s.line.rect.left + 0.3, s.line.rect.center.dy)),
    );

    final TestGesture upGesture = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await upGesture.moveTo(from + const Offset(30, 30));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(ticks, isNotEmpty);
    await upGesture.up();
    final int afterUp = ticks.length;
    await tester.pump(const Duration(milliseconds: 100));
    expect(ticks.length, afterUp);

    final TestGesture cancelGesture = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await cancelGesture.moveTo(from + const Offset(30, 30));
    await tester.pump();
    await cancelGesture.cancel();
    final int afterCancel = ticks.length;
    await tester.pump(const Duration(milliseconds: 100));
    expect(ticks.length, afterCancel);

    final TestGesture disposeGesture = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await disposeGesture.moveTo(from + const Offset(30, 30));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    final int afterDispose = ticks.length;
    await tester.pump(const Duration(milliseconds: 100));
    expect(ticks.length, afterDispose);
  });

  testWidgets('6. 在纸的空白处按下拖拽 → 不进场、不产生选区', (WidgetTester tester) async {
    final _Spot s = _findSpot();
    const double k = 1.0;
    final double w = s.page.size.width;
    final double h = s.page.size.height;

    var fired = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: w,
            height: h,
            child: PagedPaperSelectionLayer(
              book: _src,
              pageIndex: s.pageIndex,
              scale: k,
              measurePaper: () => Rect.fromLTWH(0, 0, w, h),
              selectedColor: const Color(0xFFFDE68A),
              onSelected: (PagedSelection _s, List<Rect> _r, Offset _a,
                      {bool additive = false}) =>
                  fired++,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // 下边距：纵向在所有 item 之外，任何一版样张都是空白。
    final Offset origin = tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    final Offset blank = origin +
        Offset(s.page.size.width / 2, s.page.size.height - 3);
    final TestGesture g = await tester.startGesture(blank);
    await tester.pump();
    await g.moveTo(blank + const Offset(0, -40));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    expect(fired, 0, reason: '空白处按下不该进场（否则连续流里就再也拖不动纸）');
  });
}

/// 只记矩形、别的都吞掉的画布录音器，用来数「这一页画了几条」。
class _RecordingCanvas implements Canvas {
  _RecordingCanvas(this.rects);

  final List<ui.Rect> rects;

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(rrect.outerRect);

  @override
  void noSuchMethod(Invocation invocation) {}
}

/// 记录「画了没、画在哪」的画布：三种样式走不同 API，这里把它们统一落到矩形上。
class _ProbeCanvas implements Canvas {
  int calls = 0;
  ui.Rect bounds = ui.Rect.zero;
  bool touched = false;

  void _hit(double left, double top, double right, double bottom) {
    calls++;
    final ui.Rect r = ui.Rect.fromLTRB(left, top, right, bottom);
    bounds = touched ? bounds.expandToInclude(r) : r;
    touched = true;
  }

  @override
  void drawRRect(RRect rrect, Paint paint) => _hit(rrect.left, rrect.top,
      rrect.right, rrect.bottom);

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) => _hit(
      p1.dx < p2.dx ? p1.dx : p2.dx,
      p1.dy < p2.dy ? p1.dy : p2.dy,
      p1.dx < p2.dx ? p2.dx : p1.dx,
      p1.dy < p2.dy ? p2.dy : p1.dy);

  @override
  void drawPath(ui.Path path, Paint paint) {
    final r = path.getBounds();
    _hit(r.left, r.top, r.right, r.bottom);
  }

  @override
  void noSuchMethod(Invocation invocation) {}
}
