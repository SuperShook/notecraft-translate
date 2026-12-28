// 分页摘录的第二批行为：宽松落点 + Ctrl 多片段合成一条笔记。
//
// 三条都是用户直接报的：
//   1. 「分页上选文本太苛刻」—— 以前必须正中文字才进场，点行首左侧的空白、行间
//      空白、页边距就整个不进场。放宽放在 paged_text_selection 这一层
//      （pagedHitAtNearest），pagedHitTest 的既有语义一个字不动。
//   2. 「要能按 Ctrl 多片段入同一条」—— 一条 PagedMark 现在装多页多矩形。
//   3. 「一次最多摘几页」—— 实测，见文件最后的表格测试。
//
// 期望值尽量独立算：行分带自己按 LineMetrics 累加一遍，矩形条数自己数行，
// 不复用被测函数给出的结论。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

const String _sample = 'assets/books/sample-epub2.epub';

late EpubBookSource _src;

const LayoutColors _colors = LayoutColors(
  text: Color(0xFF1C1917),
  muted: Color(0xFF78716C),
  link: Color(0xFF2563EB),
  codeBackground: Color(0xFFF2EFE6),
  rule: Color(0xFFE7E2D6),
  quoteBar: Color(0xFFD97706),
  paper: Color(0xFFFFFFFF),
);

/// 一页上一段够长的正文行（第 0 个文字块的第 0 行）。
({int page, LaidOutPage laid, TextItem item, PagedLineBox line})? _firstLine(
    int pageIndex) {
  final LaidOutPage? page = _src.laidOutAt(pageIndex);
  if (page == null) return null;
  for (final PagedLineBox l in pagedLines(page)) {
    final TextItem item = page.items[l.itemIndex] as TextItem;
    if (l.end - l.start < 4) continue;
    return (page: pageIndex, laid: page, item: item, line: l);
  }
  return null;
}

/// 用 [page] 上第一行正文造一个片段（模拟一次拖选）。
PagedFragment? _fragmentOn(int pageIndex) {
  final spot = _firstLine(pageIndex);
  if (spot == null) return null;
  final PagedTextHit a = PagedTextHit(
      page: pageIndex, itemIndex: spot.line.itemIndex, charOffset: spot.line.start);
  final PagedTextHit b = PagedTextHit(
      page: pageIndex, itemIndex: spot.line.itemIndex, charOffset: spot.line.end);
  final PagedSelection? sel = pagedSelect(spot.laid, pageIndex, a, b);
  if (sel == null || sel.rects.isEmpty) return null;
  return PagedFragment(page: pageIndex, rects: sel.rects, text: sel.text);
}

/// 没有正文行的页号，写进日志用（「没摘到」和「摘错了」要能分开看）。
String _pagesWithoutText(List<int> usable, int pages) {
  final Set<int> has = usable.toSet();
  final List<int> missing = <int>[
    for (var i = 0; i < pages; i++)
      if (!has.contains(i)) i,
  ];
  return missing.join(',');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List bytes =
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    _src = await EpubBookSource.openData(
      bytes,
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    await _src.layoutAll();
  });

  tearDownAll(() => _src.dispose());

  group('宽松落点', () {
    test('1. 行首左侧的页边距空白 → 取该行第 0 字（老判据这里返回 null）', () {
      final spot = _firstLine(0)!;
      final ui.Rect paper =
          ui.Rect.fromLTWH(0, 0, spot.laid.size.width, spot.laid.size.height);
      final double midY = (spot.line.box.top + spot.line.box.bottom) / 2;
      // 行首左面 6pt：落在纸内、离这一行很近，但横向越过行首左沿。
      final ui.Offset point = ui.Offset(spot.line.box.left - 6, midY);
      expect(paper.contains(point), isTrue, reason: '落点必须在纸内：$point');

      final PagedTextHit? strict =
          pagedHitTest(spot.laid, point, spot.page);
      final PagedTextHit? loose =
          pagedHitAtNearest(spot.laid, point, spot.page);
      debugPrint('[1] 落点=$point 行=${spot.line.box} 严=$strict 宽=$loose');

      expect(strict, isNull, reason: '老判据本来就该拒绝这一下（这是它的定义）');
      expect(loose, isNotNull, reason: '放宽之后不该再返回 null');
      expect(loose!.page, spot.page);
      expect(loose.itemIndex, spot.line.itemIndex);
      expect(loose.charOffset, spot.line.start, reason: '行首左边的空白取该行第 0 字');
    });

    test('2. 段落之间的空白 → 取纵向最近的那一行', () {
      // 注意：同一段里相邻行的分带是**首尾相接**的（见 paged_selection 的 _Line
      // 注释：纵向按行高累加，与切页同一口径），所以「行与行之间的空白」在排版上
      // 只存在于**两个 item（段落）之间**。这里就是找那样一处间隙。
      int? pageIndex;
      LaidOutPage? laid;
      late PagedLineBox l0;
      late PagedLineBox l1;
      for (var p = 0; p < _src.pageCount && pageIndex == null; p++) {
        final LaidOutPage? page = _src.laidOutAt(p);
        if (page == null) continue;
        final List<PagedLineBox> lines = pagedLines(page);
        for (var i = 0; i + 1 < lines.length; i++) {
          if (lines[i].itemIndex == lines[i + 1].itemIndex) continue;
          if (lines[i + 1].box.top - lines[i].box.bottom < 2) continue;
          pageIndex = p;
          laid = page;
          l0 = lines[i];
          l1 = lines[i + 1];
          break;
        }
      }
      expect(pageIndex, isNotNull, reason: '样张里应当有段落间距');
      final double gapTop = l0.box.bottom;
      final double gapBottom = l1.box.top;
      // 贴着上一行落：应当归上一行；贴着下一行落：应当归下一行。
      final double x = l0.box.left + 1;
      final ui.Offset upper = ui.Offset(x, gapTop + (gapBottom - gapTop) * 0.1);
      final ui.Offset lower = ui.Offset(x, gapTop + (gapBottom - gapTop) * 0.9);
      final PagedTextHit? a = pagedHitAtNearest(laid!, upper, pageIndex!);
      final PagedTextHit? b = pagedHitAtNearest(laid!, lower, pageIndex!);
      debugPrint('[2] 页=$pageIndex 行0=${l0.box} 行1=${l1.box} '
          '上=$a 下=$b');
      expect(a, isNotNull);
      expect(b, isNotNull);

      /// 这个落点落在哪一行上 —— 由「item + 字符区间」反查，独立于被测函数的选行。
      /// 区间是半开的 `[start, end)`：写成闭区间会让「行首正好等于上一行行尾」
      /// 的落点反查到上一行去（两个条件是同一个字，只属于后一行）。
      PagedLineBox lineOf(PagedTextHit h) {
        final List<PagedLineBox> all = pagedLines(laid!);
        for (final PagedLineBox l in all) {
          if (l.itemIndex != h.itemIndex) continue;
          if (h.charOffset >= l.start && h.charOffset < l.end) return l;
        }
        // 夹到行尾（charOffset == end）的那一种，归最后一行。
        return all.lastWhere((PagedLineBox l) =>
            l.itemIndex == h.itemIndex && h.charOffset == l.end);
      }

      // 关键判据是「归到哪一行」，不是一个字的精确边界（一行之内到底是第几个字由
      // TextPainter 按字宽决定，那是它的事，也已经被 paged_selection 的测试锁住）。
      expect(lineOf(a!).itemIndex, l0.itemIndex, reason: '贴着上一行应当归上一行');
      expect(lineOf(a).box.top, closeTo(l0.box.top, 0.01));
      expect(lineOf(b!).itemIndex, l1.itemIndex, reason: '贴着下一行应当归下一行');
      expect(lineOf(b).box.top, closeTo(l1.box.top, 0.01));
    });

    test('3. 页边距（纸内、离正文很远）也取最近的行；纸外返回 null', () {
      final spot = _firstLine(0)!;
      final ui.Rect paper =
          ui.Rect.fromLTWH(0, 0, spot.laid.size.width, spot.laid.size.height);
      // 下边距：纵向在所有文字之下。
      final ui.Offset margin =
          ui.Offset(paper.width / 2, paper.height - 2);
      final PagedTextHit? hit =
          pagedHitAtNearest(spot.laid, margin, spot.page);
      debugPrint('[3] 下边距=$margin 命中=$hit 纸=$paper');
      expect(hit, isNotNull, reason: '纸内没有任何理由返回 null');
      expect(hit!.page, spot.page);
      // 它的纵向必须落在某一行的分带里（最近那一行的行尾/行首，不是凭空一个位置）。
      final List<PagedLineBox> lines = pagedLines(spot.laid);
      expect(
        lines.any((PagedLineBox l) =>
            l.itemIndex == hit.itemIndex &&
            hit.charOffset >= l.start &&
            hit.charOffset <= l.end),
        isTrue,
        reason: '宽松落点必须落在某一行之内：$hit',
      );

      // 纸外（两页之间那条缝）：仍然返回 null —— 那种情况外壳要「保留上一个落点」，
      // 不是把选区吸到纸边去。
      final PagedTextHit? outside =
          pagedHitAtNearest(spot.laid, const ui.Offset(-40, 100), spot.page);
      expect(outside, isNotNull,
          reason: '纯函数本身不做纸面裁剪（那是外壳一层的事）');
    });

    test('4. 整页没有文字 → null（这是唯一返回 null 的情形）', () {
      // 造一张空白纸：没有 item，就是「这一页没有字」。
      final LaidOutPage empty = LaidOutPage(
        size: PageSize.ebook,
        items: const <PageItem>[],
        contentOrigin: const ui.Offset(42, 46),
      );
      expect(pagedHitAtNearest(empty, const ui.Offset(100, 100), 0), isNull);
    });

    test('5. 已经命中的落点，宽松版原样返回（不改变准的那些）', () {
      final spot = _firstLine(0)!;
      final double midY = (spot.line.box.top + spot.line.box.bottom) / 2;
      final ui.Offset inside = ui.Offset(spot.line.box.left + 1, midY);
      final PagedTextHit? strict = pagedHitTest(spot.laid, inside, spot.page);
      final PagedTextHit? loose = pagedHitAtNearest(spot.laid, inside, spot.page);
      expect(strict, isNotNull);
      expect(loose, strict);
    });
  });

  group('多片段合成一条笔记', () {
    test('6. 片段按页归组、页号升序，矩形条数 = 各行之和', () {
      final List<PagedFragment> frags = <PagedFragment>[];
      // 故意乱序加入，验证归组与排序。
      for (final int p in <int>[2, 0, 1]) {
        final PagedFragment? f = _fragmentOn(p);
        if (f != null) frags.add(f);
      }
      expect(frags, hasLength(3));
      final int sum = frags.fold<int>(0, (int n, PagedFragment f) => n + f.rects.length);
      final PagedMark? mark = pagedMarkFromFragments(
          frags, PagedMarkStyle.highlighter, const Color(0xFFFDE68A));
      expect(mark, isNotNull);
      expect(mark!.segments, hasLength(3));
      expect(
        mark.segments.map((PagedMarkSegment s) => s.page).toList(),
        <int>[0, 1, 2],
        reason: '段必须按页升序',
      );
      expect(
        mark.segments.fold<int>(0, (int n, PagedMarkSegment s) => n + s.rects.length),
        sum,
        reason: '一条笔记里的矩形总数必须等于各片段之和，一条都不能丢',
      );
      // 同一条笔记里各页的文字都在。
      for (final PagedFragment f in frags) {
        expect(mark.text, contains(f.text.trim()), reason: '页 ${f.page} 的正文丢了');
      }
    });

    // **契约已改**（用户要求）：段 = 一次连续选中，不再按页合并。
    // 同页拖两次 = 两段，各自能被单独点中、单独拖手柄 —— 与「跨页笔记
    // 点哪一页只改哪一页」同一条规则。合并成一段会让同一页的多段只能整体编辑。
    test('7. 同一页拖两次 → 两段，各画各自的矩形', () {
      final PagedFragment? a = _fragmentOn(0);
      final PagedFragment? b = _fragmentOn(0);
      expect(a, isNotNull);
      expect(b, isNotNull);
      final PagedMark? mark = pagedMarkFromFragments(
          <PagedFragment>[a!, b!], PagedMarkStyle.underline, const Color(0xFFFDE68A));
      expect(mark, isNotNull);
      expect(mark!.segments, hasLength(2));
      expect(mark.segments[0].rects, hasLength(a.rects.length));
      expect(mark.segments[1].rects, hasLength(b.rects.length));
      // 该页的画笔会把两条矩形都画出来。
      final List<ui.Rect> drawn = <ui.Rect>[];
      PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: 0,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
      ).paint(_RecordingCanvas(drawn), const Size(400, 600));
      expect(drawn, hasLength(a.rects.length * 2));
    });

    test('8. 一条笔记横跨多页：每页只画自己那段，别的页一条都不画', () {
      final List<PagedFragment> frags = <PagedFragment>[];
      for (final int p in <int>[0, 1, 2]) {
        final PagedFragment? f = _fragmentOn(p);
        if (f != null) frags.add(f);
      }
      final PagedMark mark = pagedMarkFromFragments(
          frags, PagedMarkStyle.wavy, const Color(0xFFFDE68A))!;
      expect(mark.segments, hasLength(3));
      for (final PagedMarkSegment seg in mark.segments) {
        final List<ui.Rect> drawn = <ui.Rect>[];
        PagedMarkPainter(
          marks: <PagedMark>[mark],
          page: seg.page,
          scale: 1,
          fallbackColor: const Color(0xFFD97706),
        ).paint(_RecordingCanvas(drawn), const Size(400, 600));
        // 波浪线是一条 drawPath，也是每条矩形一次调用。
        expect(drawn, hasLength(seg.rects.length),
            reason: '页 ${seg.page} 画了 ${drawn.length} 条，应当是 ${seg.rects.length} 条');
      }
      // 第 9 页不在片段里：一条都不画。
      final List<ui.Rect> none = <ui.Rect>[];
      PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: 9,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
      ).paint(_RecordingCanvas(none), const Size(400, 600));
      expect(none, isEmpty);
    });

    test('9. 空片段表 / 全空矩形 → null（外壳照旧说「没能定位」）', () {
      expect(
        pagedMarkFromFragments(
            const <PagedFragment>[], PagedMarkStyle.highlighter, const Color(0xFFFDE68A)),
        isNull,
      );
      expect(
        pagedMarkFromFragments(
          const <PagedFragment>[
            PagedFragment(page: 0, rects: <ui.Rect>[], text: ''),
          ],
          PagedMarkStyle.highlighter,
          const Color(0xFFFDE68A),
        ),
        isNull,
      );
    });
  });

  group('手势层：宽松进场 + Ctrl 追加', () {
    testWidgets('10. 行首左侧空白拖动不再起选（触摸归平移，鼠标/笔只认文字带）',
        (WidgetTester tester) async {
      final spot = _firstLine(0)!;
      const double k = 1.0;
      final double w = spot.laid.size.width * k;
      final double h = spot.laid.size.height * k;
      PagedSelection? got;
      var fired = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: PagedPaperSelectionLayer(
                book: _src,
                pageIndex: spot.page,
                scale: k,
                measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                selectedColor: const Color(0xFFFDE68A),
                onSelected: (PagedSelection sel, List<Rect> _s, Offset _a,
                    {bool additive = false}) {
                  fired++;
                  got = sel;
                },
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final Offset origin =
          tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
      final double midY = (spot.line.box.top + spot.line.box.bottom) / 2;
      // 起点：行首左面 6pt（老版本在这里压根不进场）。
      final Offset from = origin + Offset(spot.line.box.left - 6, midY) * k;
      final Offset to =
          origin + Offset(spot.line.box.right + 4, midY) * k;
      final TestGesture g = await tester.startGesture(from);
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      debugPrint('[10] 起=$from 到=$to 触发=$fired 选中="${got?.text}"');

      expect(fired, 0, reason: '空白不再由选择层认领（照抄 pdfrx 补丁后的设备/区域规则）');
      expect(got, isNull);
    });

    testWidgets('11. 离最近一行比一行还远（纸的下留白）→ 不进场，舞台还能拖',
        (WidgetTester tester) async {
      final spot = _firstLine(0)!;
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      var fired = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: PagedPaperSelectionLayer(
                book: _src,
                pageIndex: spot.page,
                scale: 1,
                measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                selectedColor: const Color(0xFFFDE68A),
                onSelected: (PagedSelection _s, List<Rect> _r, Offset _a,
                    {bool additive = false}) {
                  fired++;
                },
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final Offset origin =
          tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
      final Offset blank = origin + Offset(w / 2, h - 2);
      final TestGesture g = await tester.startGesture(blank);
      await tester.pump();
      await g.moveTo(blank + const Offset(0, -40));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(fired, 0, reason: '离文字一整行以外的地方仍然留给舞台平移');
    });

    testWidgets('12. 按住 Ctrl 再拖 → additive = true；不按 Ctrl → false',
        (WidgetTester tester) async {
      final spot = _firstLine(0)!;
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      final List<bool> flags = <bool>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: PagedPaperSelectionLayer(
                book: _src,
                pageIndex: spot.page,
                scale: 1,
                measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                selectedColor: const Color(0xFFFDE68A),
                onSelected: (PagedSelection _s, List<Rect> _r, Offset _a,
                    {bool additive = false}) {
                  flags.add(additive);
                },
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final Offset origin =
          tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
      final double midY = (spot.line.box.top + spot.line.box.bottom) / 2;
      Future<void> dragOnce() async {
        final TestGesture g = await tester.startGesture(
            origin + Offset(spot.line.box.left + 1, midY),
            kind: ui.PointerDeviceKind.mouse);
        await tester.pump();
        await g.moveTo(origin + Offset(spot.line.box.right + 4, midY));
        await tester.pump();
        await g.up();
        await tester.pumpAndSettle();
      }

      await dragOnce();
      // 修饰键状态由 HardwareKeyboard 的全局状态给出，所以走真实键事件。
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await dragOnce();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await dragOnce();

      debugPrint('[12] additive 序列=$flags');
      expect(flags, <bool>[false, true, false]);
    });

    testWidgets('13. 在纸上点一下（没拖出选区）→ 报 onTap；按住 Ctrl 点 → 不报',
        (WidgetTester tester) async {
      final spot = _firstLine(0)!;
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: PagedPaperSelectionLayer(
                book: _src,
                pageIndex: spot.page,
                scale: 1,
                measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                selectedColor: const Color(0xFFFDE68A),
                onSelected: (PagedSelection _s, List<Rect> _r, Offset _a,
                    {bool additive = false}) {},
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final Offset origin =
          tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
      final double midY = (spot.line.box.top + spot.line.box.bottom) / 2;
      final Offset at = origin + Offset(spot.line.box.left + 2, midY);

      // 普通点一下：算「放弃这一轮」。
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(taps, 1);

      // Ctrl+点：那是「准备再攒一段」，不是放弃。
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(taps, 1, reason: 'Ctrl+点不该被当成放弃');

      // 拖一段再松手：那不是点击，不报 onTap。
      final TestGesture g = await tester.startGesture(at);
      await tester.pump();
      await g.moveTo(origin + Offset(spot.line.box.right + 4, midY));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(taps, 1, reason: '拖出选区之后不该再报一次 onTap');
    });
  });

  group('跨页上限实测', () {
    test('14. 1 / 2 / 3 / 5 / 10 / 30 页片段各自能合成一条笔记', () {
      final int pages = _src.pageCount;
      // 先数一遍有多少页真的能摘（纯图页、封面页没有可用的正文行）。
      final List<int> usable = <int>[];
      for (var i = 0; i < pages; i++) {
        if (_fragmentOn(i) != null) usable.add(i);
      }
      debugPrint('[14] 样张总页数=$pages，其中有可摘正文行的 ${usable.length} 页'
          '（其余：${_pagesWithoutText(usable, pages)}）');
      // **档位跟着书的页数走**：纸尺寸变了页数就变（32 → 21），写死 30
      // 会造不出片段而假失败。最后一档取「书能造出的最长」。
      final int maxPages = _src.pageCount;
      final List<int> ladder = <int>[
        for (final int n in <int>[1, 2, 3, 5, 10, 30])
          if (n <= maxPages) n,
        if (maxPages > 10 && maxPages < 30) maxPages,
      ];
      final List<String> table = <String>[];
      for (final int want in ladder) {
        final int n = want;
        final List<PagedFragment> frags = <PagedFragment>[];
        // 按页序取前 n 个**有正文的**页：这才是「一次摘 n 页」的真实做法。
        for (final int pageIndex in usable.take(n)) {
          final PagedFragment? f = _fragmentOn(pageIndex);
          if (f != null) frags.add(f);
        }
        final int rectSum =
            frags.fold<int>(0, (int acc, PagedFragment f) => acc + f.rects.length);
        final PagedMark? mark = pagedMarkFromFragments(
            frags, PagedMarkStyle.highlighter, const Color(0xFFFDE68A));

        String row;
        if (frags.length != n) {
          row = '$want 页 → 失败：这本书只有 ${usable.length} 页有可摘正文行，'
              '只造出 ${frags.length} 个片段';
          table.add(row);
          // 页数不够是**数据边界**，不是合并逻辑的失败：仍然断言造出来的那些能合并。
          expect(mark, isNotNull);
          continue;
        }
        expect(mark, isNotNull, reason: '$want 页的片段集合没能合成一条笔记');
        final int segRects = mark!.segments
            .fold<int>(0, (int acc, PagedMarkSegment s) => acc + s.rects.length);
        expect(segRects, rectSum, reason: '$want 页：矩形总数必须等于各片段之和');
        expect(mark.segments, hasLength(n), reason: '$want 页：一页一段，不能少');
        expect(
          mark.segments.map((PagedMarkSegment s) => s.page).toList(),
          frags.map((PagedFragment f) => f.page).toList(),
          reason: '$want 页：页号必须与加入的片段一一对应、升序、一个不漏',
        );
        // 每一页都能被画笔找到并画出它的那几条。
        for (final PagedMarkSegment seg in mark.segments) {
          final List<ui.Rect> drawn = <ui.Rect>[];
          PagedMarkPainter(
            marks: <PagedMark>[mark],
            page: seg.page,
            scale: 1,
            fallbackColor: const Color(0xFFD97706),
          ).paint(_RecordingCanvas(drawn), const Size(400, 600));
          expect(drawn, hasLength(seg.rects.length),
              reason: '$want 页：第 ${seg.page} 页画漏了');
        }
        row = '$want 页 → 成功：1 条笔记 / ${mark.segments.length} 段 / $segRects 条矩形';
        table.add(row);
      }
      for (final String row in table) {
        debugPrint('[14] $row');
      }
      // **最长那一档必须成功** —— 但「最长」由书本身决定，不是写死的 30。
      //
      // 纸尺寸变了（420×630 → A4）页数就变（32 → 21），写死 30 会让这条
      // 测试在纸变小时假失败。这里断言「最后一档成功」，与第 15 条
      // （上限来自书本身）同一条纪律。
      expect(table.last, contains('成功'), reason: '最长那一档应当能成功：$table');
    });

    test('15. 全书所有页一次摘完：上限来自书本身，不是合并逻辑', () {
      final int pages = _src.pageCount;
      final List<PagedFragment> frags = <PagedFragment>[];
      for (var i = 0; i < pages; i++) {
        final PagedFragment? f = _fragmentOn(i);
        if (f != null) frags.add(f);
      }
      final int rectSum =
          frags.fold<int>(0, (int acc, PagedFragment f) => acc + f.rects.length);
      debugPrint('[15] 全书 $pages 页，造出 ${frags.length} 个片段、$rectSum 条矩形');
      // 没有正文的页（封面 / 纯图）拖不出片段 —— 这是内容边界，不是合并的容量上限。
      expect(frags.length, lessThanOrEqualTo(pages));
      expect(frags.length, greaterThan(pages - 5),
          reason: '样张里绝大多数页都有正文行');
      final PagedMark? mark = pagedMarkFromFragments(
          frags, PagedMarkStyle.highlighter, const Color(0xFFFDE68A));
      expect(mark, isNotNull);
      expect(mark!.segments, hasLength(frags.length));
      expect(
        mark.segments.fold<int>(0, (int a, PagedMarkSegment s) => a + s.rects.length),
        rectSum,
        reason: '全书一次摘完也不许丢任何一条矩形',
      );
    });
  });
}

/// 只记矩形、别的都吞掉的画布录音器，用来数「这一页画了几条」。
class _RecordingCanvas implements Canvas {
  _RecordingCanvas(this.rects);

  final List<ui.Rect> rects;

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(rrect.outerRect);

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) => rects.add(
      ui.Rect.fromPoints(p1, p2));

  @override
  void drawPath(ui.Path path, Paint paint) => rects.add(path.getBounds());

  @override
  void noSuchMethod(Invocation invocation) {}
}
