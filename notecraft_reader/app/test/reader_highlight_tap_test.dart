// 点书页上的黄块 → 打开摘录编辑窗，这条链路的验收测试。
//
// 钉住四条：
//   ① 点黄块中心：onTapHighlight 收到正确的 markupId，且**不翻页**；
//   ② 点页面左侧空白：翻上一页 —— 既有行为不能被这层命中判断吃掉；
//   ③ 点页面右侧空白：翻下一页；
//   ④ 没挂回调的阅读器（独立入口）：黄块不参与命中，点击行为与没高亮时一致。
//
// 用真样张：黄块矩形是 TextPainter 算出来的，点击坐标也要按它算 —— mock 掉
// 矩形，这条测试就只剩「函数被调过」。
//
// ── 单击为什么要多等一拍 ──────────────────────────────────────────────
// reader_page.dart 的手势层同时挂了 onDoubleTap（双击切适配宽度）。
// TapGestureRecognizer 与 DoubleTapGestureRecognizer 在同一个手势竞技场里，
// 前者要等后者的双击窗口（kDoubleTapTimeout = 300ms）过期才被裁决。那条定时器
// **不排帧**，所以 tapAt 之后直接 pumpAndSettle() 会在它到期前就返回 —— 点击看
// 起来完全没发生。这不是产品 bug，是测试推进时机不对。
// 下面显式推进 kDoubleTapTimeout 再加一点余量。这个常量来自 framework
// （package:flutter/gestures.dart），跟着 SDK 走：换 Flutter 版本只会让它的
// 数值变，写法不会失效。
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/engines/page_canvas.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/reader_highlights.dart';
import 'package:notecraft/reader/reader_page.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String asset = 'assets/books/sample-epub2.epub';

  // 第 6 页正文里确实存在的一段（page_highlights_test.dart 已经钉过同一句）。
  const String needle = '提手采要求拇指与食指夹住芽叶';
  const String mkId = 'mk-tap-test';

  late EpubBookSource src;

  // 每个测试单独开一份书：ReaderPage 释放时 ReaderController 会连带
  // book.dispose()，共享一份就会被第一个测试拆掉。
  setUp(() async {
    final ByteData bytes = await rootBundle.load(asset);
    final Uint8List data =
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    src = await EpubBookSource.openData(
      data,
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
      fontFamily: 'NotoSansSC',
    );
    await src.layoutAll();
  });

  tearDownAll(() => src.dispose());

  /// **那句话在哪一页**（纸尺寸变了分页就变，不能硬编码）。
  int? _needlePage;
  Future<int> needlePage() async {
    final int? hit = _needlePage;
    if (hit != null) return hit;
    for (int p = 0; p < src.pageCount; p++) {
      if ((await src.textAt(p)).contains(needle)) return _needlePage = p;
    }
    return _needlePage = 0;
  }

  /// 摆好阅读页（[page] 页），这一页涂一条黄块，并接上回调。返回回调收到的 id。
  ///
  /// [page] 为 null 时自动取「那句话所在的那一页」—— 纸尺寸一变分页就变，
  /// 硬编码页码会让整组测试一起失效。
  Future<List<String>> pumpReader(
    WidgetTester tester, {
    int? page,
    ValueChanged<String>? onTapHighlight,
  }) async {
    page ??= await needlePage();
    final List<String> hits = <String>[];
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(ReaderPage(
      book: src,
      dark: false,
      title: '茶事',
      initialPage: page,
      highlights: <int, List<ReaderHighlight>>{
        page: const <ReaderHighlight>[
          ReaderHighlight(markupId: mkId, text: needle),
        ],
      },
      onTapHighlight: onTapHighlight ?? hits.add,
      onClose: () {},
      onToggleTheme: () {},
    )));
    await tester.pumpAndSettle();
    return hits;
  }

  int shownPage(WidgetTester tester) =>
      tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).pageIndex;

  /// 正文区（手势层铺满的那块）的屏幕矩形：点击分区是按它算的百分比。
  Rect stageRect(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.byType(BookPageCanvas),
          matching: find.byType(SingleChildScrollView),
        )
        .first,
  );

  /// 点一下，并等手势竞技场结算（理由见文件头「单击为什么要多等一拍」）。
  Future<void> tapPage(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 60));
    await tester.pumpAndSettle();
  }

  /// 黄块里最靠左那个矩形的中心在屏幕上的位置。
  ///
  /// 画布按 zoom 放大画页（page_canvas.dart），所以页内 point 要先乘
  /// 「画布宽 ÷ 页宽」再加画布左上角 —— 倍率不去猜，现算。
  Future<Offset> highlightCenter(WidgetTester tester) async {
    final Rect box = tester.getRect(find.byType(BookPageCanvas));
    final int at = await needlePage();
    final ps = src.pageSizeAt(at);
    final List<ui.Rect> rects = await src.rectsForTextOn(at, needle);
    expect(rects, isNotEmpty);
    final ui.Rect target = rects.reduce(
      (ui.Rect a, ui.Rect b) => a.center.dx <= b.center.dx ? a : b,
    );
    final double zoom = box.width / ps.width;
    return box.topLeft + Offset(target.center.dx * zoom, target.center.dy * zoom);
  }

  testWidgets('点黄块中心：回调拿到这条摘录的 markupId，而且不翻页', (WidgetTester tester) async {
    final List<String> hits = await pumpReader(tester);
    expect(shownPage(tester), await needlePage());
    expect(tester.widget<BookPageCanvas>(find.byType(BookPageCanvas)).highlights, isNotEmpty);

    await tapPage(tester, await highlightCenter(tester));

    expect(hits, <String>[mkId]);
    // 点了黄块就不许再翻页：翻走了用户就看不清自己点的是哪一条。
    expect(shownPage(tester), await needlePage());
  });

  testWidgets('点左侧空白：翻上一页（有黄块的那一页也照样）', (WidgetTester tester) async {
    final List<String> hits = await pumpReader(tester);
    final Rect stage = stageRect(tester);

    // 正文区左 10%：翻页分区按**正文区**宽算（reader_page.dart 把 LayoutBuilder
    // 的 cons.maxWidth 作为 viewWidth 传进手势层），所以这里直接用 stage.width。
    // 贴正文区下沿点：翻页只看 x，垂直位置避开正文里那条黄块。
    await tapPage(tester, Offset(stage.left + stage.width * 0.1, stage.bottom - 24));

    expect(hits, isEmpty);
    expect(shownPage(tester), await needlePage() - 1);
  });

  testWidgets('点右侧空白：翻下一页', (WidgetTester tester) async {
    final List<String> hits = await pumpReader(tester);
    final Rect stage = stageRect(tester);

    await tapPage(tester, Offset(stage.left + stage.width * 0.9, stage.bottom - 24));

    expect(hits, isEmpty);
    expect(shownPage(tester), await needlePage() + 1);
  });

  testWidgets('没挂回调（独立阅读器）：黄块不参与命中，点击行为与没高亮时一致', (
    WidgetTester tester,
  ) async {
    // onTapHighlight 传空：外壳没接编辑窗。
    await pumpReader(tester, onTapHighlight: (String _) {});

    // 先点黄块中心：没有回调时黄块只是画上去的颜色，这一点又落在正文中间
    // 那一条，于是点击什么都不做（页号不变）。
    await tapPage(tester, await highlightCenter(tester));
    expect(shownPage(tester), await needlePage());

    // 再点左分区：证明点击管线本身是通的 —— 上面那次「没反应」不是点击丢了。
    final Rect stage = stageRect(tester);
    await tapPage(tester, Offset(stage.left + stage.width * 0.1, stage.bottom - 24));
    expect(shownPage(tester), await needlePage() - 1);
  });

  /// 阅读器自己的宽度（含常驻目录栏）。
  ///
  /// 翻页分区**不该**按它算：手势层收到的是正文区内的 localPosition。
  double readerWidth(WidgetTester tester) =>
      tester.getSize(find.byType(ReaderPage)).width;

  testWidgets('点正文区右侧 90% 翻下一页、左侧 10% 翻上一页', (WidgetTester tester) async {
    final List<String> hits = await pumpReader(tester);
    final Rect stage = stageRect(tester);
    final double view = readerWidth(tester);

    // 「正文区 90%」与「阅读器 90%」必须是两个点 —— 这正是这条用例抓的东西：
    // 翻页门槛一度按阅读器宽度算（context.size），于是正文区右侧十分之一落在
    // x > 0.72×阅读器宽 之外，用户点右边却静默不翻页。
    expect(stage.width, lessThan(view));
    expect(
      stage.left + stage.width * 0.9 - view * 0.9,
      greaterThan(0),
      reason: '正文区 90% 与阅读器 90% 重合了，这条用例就抓不住「按错宽度算门槛」',
    );
    // 这一点必须落在旧算法的死区里：按正文区宽算该翻下一页，按阅读器宽算不该。
    expect(
      0.9 * stage.width,
      lessThan(0.72 * view),
      reason: '这一点不在旧算法的死区（0.72×正文区宽 < x < 0.72×阅读器宽），修复前不会红',
    );

    await tapPage(tester, Offset(stage.left + stage.width * 0.9, stage.bottom - 24));
    expect(shownPage(tester), await needlePage() + 1);

    await tapPage(tester, Offset(stage.left + stage.width * 0.1, stage.bottom - 24));
    expect(shownPage(tester), await needlePage());
    expect(hits, isEmpty);
  });

  testWidgets('翻页分区左右对称：x < 0.28W 上一页、x > 0.72W 下一页、中间不翻页（W = 正文区宽）', (
    WidgetTester tester,
  ) async {
    final List<String> hits = await pumpReader(tester);
    final Rect stage = stageRect(tester);
    // 三条都用同一个 W 算点位 —— 一边按正文宽、一边按窗口宽就是原来那个缺陷。
    final double w = stage.width;
    Offset at(double f) => Offset(stage.left + w * f, stage.bottom - 24);

    final int start = await needlePage();
    await tapPage(tester, at(0.20)); // < 0.28W
    expect(shownPage(tester), start - 1);
    await tapPage(tester, at(0.50)); // 0.28W…0.72W 之间
    // **「不翻页」= 与上一步相同**，不是「回到起始页」—— 早先写成
    // `needlePage()` 是错的：那时已经翻到 start-1 了。
    expect(shownPage(tester), start - 1, reason: '中间那一条不该翻页');
    await tapPage(tester, at(0.80)); // > 0.72W
    expect(shownPage(tester), start);

    expect(hits, isEmpty);
  });
}
