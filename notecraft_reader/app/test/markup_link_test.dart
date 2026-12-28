// 富文本第二档「切片 B1 段内链接」的验收测试。
//
// 钉住的口径：
//   · 链接是 InlineRun.href（**不是** InlineStyle），判据统一为 href != null；
//   · 选区设地址 / 改地址 / 移除链接都只在窗内改，点「保存」才写库；
//   · href 只影响呈现与可点区域，block.text 一个字都不动，也不进 searchableTexts；
//   · 点正文的命中判据是左闭右开 [start, end)：光标停在链接末尾之后不算点了链接；
//   · 打开外链只放行 http/https，别的协议一律拒绝（不许真的起进程）。
//
// 平台相关的东西一律不进真实实现：剪贴板用 mock 平台通道收调用，
// 「打开链接」只走被拒绝的那条路（走不通就是走不通）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/data/library_file.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/markup_editor.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/platform/open_url.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(body: Stack(children: <Widget>[child])),
);

Finder textPart(String part) => find.byWidgetPredicate((Widget w) {
  if (w is Text) return (w.data ?? '').contains(part);
  if (w is SelectableText) return (w.data ?? '').contains(part);
  return false;
});

List<String> fieldTexts(WidgetTester tester) => tester
    .widgetList<TextField>(find.byType(TextField))
    .map((TextField f) => f.controller?.text ?? '')
    .toList();

/// 一条 run 的紧凑签名：`0+4:bold|https://a`（样式按名字排序，- = 没有链接）。
String runSig(InlineRun r) {
  final List<String> s = r.styles.map((InlineStyle x) => x.name).toList()..sort();
  return '${r.start}+${r.length}:${s.join(",")}|${r.href ?? "-"}';
}

/// 第 [row] 行输入框画出来的 spans：每个码元是 'B'（粗体）/'-'，每格一个字符。
/// 取的就是 TextField 画字用的那份 buildTextSpan，不是照着 runs 另算一遍。
String spanMask(WidgetTester tester, int row, bool Function(TextStyle? s) hit) {
  final Finder fs = find.byType(TextField);
  final TextField f = tester.widget<TextField>(fs.at(row));
  final TextSpan root = f.controller!.buildTextSpan(
    context: tester.element(fs.at(row)),
    style: const TextStyle(),
    withComposing: false,
  );
  final StringBuffer out = StringBuffer();
  root.visitChildren((InlineSpan s) {
    if (s is TextSpan && s.text != null) {
      final bool on = hit(s.style);
      for (var i = 0; i < s.text!.length; i++) {
        out.write(on ? 'X' : '-');
      }
    }
    return true;
  });
  return out.toString();
}

String boldMask(WidgetTester tester, int row) =>
    spanMask(tester, row, (TextStyle? s) => s?.fontWeight == FontWeight.w700);

/// 链接在界面上长什么样：下划线 + accent 色（_linkStyle）。
String linkMask(WidgetTester tester, int row) => spanMask(
  tester,
  row,
  (TextStyle? s) => s?.decoration == TextDecoration.underline,
);

/// 在第 [row] 行造一个选区 [start, end)（B / I / 链接按钮读的就是它）。
void selectIn(WidgetTester tester, int row, int start, int end) {
  final TextField f = tester.widget<TextField>(find.byType(TextField).at(row));
  f.controller!.selection = TextSelection(baseOffset: start, extentOffset: end);
}

/// 选中 [start, end)，走「链接」按钮把地址设成 [url]（url 为空串 = 移除链接）。
Future<void> setLink(
  WidgetTester tester,
  int row,
  int start,
  int end,
  String url,
) async {
  selectIn(tester, row, start, end);
  await tester.pump();
  await tester.tap(find.byTooltip('给选中的文字加链接 / 改链接 / 移除链接').at(row));
  await tester.pumpAndSettle();
  if (url.isEmpty) {
    await tester.tap(find.text('移除链接'));
  } else {
    await tester.enterText(find.byType(TextField).last, url);
    await tester.tap(find.text('确定'));
  }
  await tester.pumpAndSettle();
}

Future<void> tapStyle(WidgetTester tester, int row, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip).at(row));
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester) async {
  await tester.tap(find.text('保存'));
  await tester.pumpAndSettle();
}

/// 对话框里的文字按钮。必须框住 AlertDialog —— 编辑窗底部也有一个「取消」。
Finder inDialog(String label) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(label));

void main() {
  late Directory tmp;

  setUp(() {
    markupEditor.hide();
    resetDemoState();
    tmp = Directory.systemTemp.createTempSync('notecraft-link-');
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(tmp.path);
    LibraryFile.resetWriteCountForTest();
  });

  tearDown(() {
    markupEditor.hide();
    resetDemoState();
    LibraryFile.failWritesForTest(false);
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Markup mark(String id) => hub.lib.markupById(id)!;
  MarkupBlock block(String mkId, int i) => mark(mkId).sortedBlocks[i];
  List<String> runsSig(String mkId, int i) =>
      block(mkId, i).runs.map(runSig).toList();

  /// 区间表必须互不重叠、按 start 排好（重叠会切出负数长度的 span）。
  void expectNoOverlap(String mkId, int i) {
    final List<InlineRun> rs = block(mkId, i).runs;
    for (var k = 1; k < rs.length; k++) {
      expect(
        rs[k].start,
        greaterThanOrEqualTo(rs[k - 1].end),
        reason: '第 $k 条与上一条重叠了：${rs.map(runSig).toList()}',
      );
    }
  }

  Future<({String nbId, String mkId})> open(
    WidgetTester tester, {
    List<String> blocks = const <String>['链接的文字在这里'],
  }) async {
    final Nb nb = createNotebook(
      name: '链接测试',
      bookIds: <String>[kBooks.first.id],
    );
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 5,
      text: '父级原文一句话',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: blocks,
    );
    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();
    return (nbId: nb.id, mkId: made.markup.id);
  }

  testWidgets('选中一段设链接：保存前库不动，保存后 href 正确、text 未改、地址不进搜索文本', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    await setLink(tester, 0, 0, 4, 'https://a.example/1');

    // 还没点保存：库里一动不动。
    expect(runsSig(ids.mkId, 0), isEmpty, reason: '没点保存就不该落库');
    expect(textPart('加链接'), findsNothing, reason: '对话框该关掉了');
    // 界面上那四个字已经带上了链接的观感（下划线）。
    expect(linkMask(tester, 0), 'XXXX----');

    await save(tester);

    expect(runsSig(ids.mkId, 0), <String>['0+4:|https://a.example/1']);
    expect(block(ids.mkId, 0).text, '链接的文字在这里', reason: '链接绝不改文本');
    final Markup m = mark(ids.mkId);
    expect(m.searchableTexts, <String>['父级原文一句话', '链接的文字在这里'], reason: '地址不该进搜索文本');
    expect(m.searchableTexts.any((String s) => s.contains('http')), isFalse);
    expectNoOverlap(ids.mkId, 0);
  });

  testWidgets('没有选区时点「链接」：底部给提示，库不变', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    await tester.tap(find.byTooltip('给选中的文字加链接 / 改链接 / 移除链接').first);
    await tester.pumpAndSettle();

    expect(textPart('先选中要加链接的文字'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing, reason: '没选区就不该弹对话框');
    expect(runsSig(ids.mkId, 0), isEmpty);
  });

  testWidgets('选区落在已链接文字上：弹「改链接」并预填当前地址；移除后 href 没了、粗体还在', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester, blocks: <String>['加粗又带链接']);
    selectIn(tester, 0, 0, 4);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    await setLink(tester, 0, 0, 4, 'https://a');
    await save(tester);
    expect(runsSig(ids.mkId, 0), <String>['0+4:bold|https://a']);

    // 再选中同一段：这次是「改链接」，且预填当前地址。
    selectIn(tester, 0, 0, 4);
    await tester.pump();
    await tester.tap(find.byTooltip('给选中的文字加链接 / 改链接 / 移除链接').first);
    await tester.pumpAndSettle();
    expect(find.text('改链接'), findsOneWidget);
    expect(find.text('移除链接'), findsOneWidget);
    expect(fieldTexts(tester).last, 'https://a', reason: '地址该预填成当前值');

    await tester.tap(find.text('移除链接'));
    await tester.pumpAndSettle();
    // 保存前库里仍是老样子。
    expect(runsSig(ids.mkId, 0), <String>['0+4:bold|https://a']);
    await save(tester);
    expect(runsSig(ids.mkId, 0), <String>['0+4:bold|-'], reason: '链接没了，粗体必须留住');
    expect(boldMask(tester, 0), 'XXXX--');
    expect(linkMask(tester, 0), '------');
  });

  testWidgets('部分移除：链接 [0,4) 只选中间 [1,3) 移除 → 两头仍是链接、中间没有、不重叠不留空 run', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester, blocks: <String>['一二三四五六']);
    await setLink(tester, 0, 0, 4, 'https://a');
    await save(tester);
    expect(runsSig(ids.mkId, 0), <String>['0+4:|https://a']);

    await setLink(tester, 0, 1, 3, '');
    await save(tester);

    // 中间两格什么都没有 → 根本不输出（不是输出一条空 run）。
    expect(runsSig(ids.mkId, 0), <String>['0+1:|https://a', '3+1:|https://a']);
    expectNoOverlap(ids.mkId, 0);
    expect(linkMask(tester, 0), 'X--X--');
  });

  testWidgets('整段统一设地址：区内两段不同地址，一起设新地址后只剩一条 run', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester, blocks: <String>['一二三四五六']);
    await setLink(tester, 0, 0, 2, 'https://a');
    await save(tester);
    await setLink(tester, 0, 2, 4, 'https://b');
    await save(tester);
    // 相邻两段地址不同 ⇒ 必须是两条 run（链接不能当样式塞进集合里）。
    expect(runsSig(ids.mkId, 0), <String>['0+2:|https://a', '2+2:|https://b']);
    expectNoOverlap(ids.mkId, 0);

    await setLink(tester, 0, 0, 4, 'https://c');
    await save(tester);
    expect(runsSig(ids.mkId, 0), <String>['0+4:|https://c'], reason: '整段刷成同一个地址，不许留重叠区间');
  });

  testWidgets('点已链接的文字：弹出只有三件事的面板，点「复制地址」把地址写进剪贴板', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    await setLink(tester, 0, 0, 4, 'https://a.example/x');
    await save(tester);

    final List<MethodCall> calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (MethodCall c) async {
      calls.add(c);
      return null;
    });

    // 真的用鼠标点在链接里：光标落在第 0/1 个字上。
    final Rect box = tester.getRect(find.byType(TextField).first);
    await tester.tapAt(Offset(box.left + 14, box.top + 17));
    await tester.pumpAndSettle();
    final TextSelection sel =
        tester.widget<TextField>(find.byType(TextField).first).controller!.selection;
    expect(sel.isCollapsed, isTrue);
    expect(sel.baseOffset, lessThan(4), reason: '点在那儿却不在链接里，后面的断言就没意义了');
    expect(find.text('这条链接要做什么？'), findsOneWidget);
    expect(find.text('https://a.example/x'), findsOneWidget);
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('复制地址'), findsOneWidget);
    expect(inDialog('取消'), findsOneWidget);

    await tester.tap(find.text('复制地址'));
    await tester.pumpAndSettle();

    final List<MethodCall> clip = calls
        .where((MethodCall c) => c.method == 'Clipboard.setData')
        .toList();
    expect(clip, hasLength(1), reason: '该往剪贴板写一次，实际：$calls');
    expect((clip.single.arguments as Map<Object?, Object?>)['text'], 'https://a.example/x');
    expect(textPart('地址已复制到剪贴板'), findsOneWidget);
    expect(runsSig(ids.mkId, 0), <String>['0+4:|https://a.example/x'], reason: '看一眼链接不该改库');
  });

  testWidgets('file:// 之类走「打开」：给一句打不开的回执，不起进程', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    await setLink(tester, 0, 0, 4, 'file:///C:/x');
    await save(tester);
    expect(runsSig(ids.mkId, 0), <String>['0+4:|file:///C:/x']);

    final Rect box = tester.getRect(find.byType(TextField).first);
    await tester.tapAt(Offset(box.left + 14, box.top + 17));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(textPart('打不开这个链接'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('openUrl 只放行 http/https：别的协议一律拒绝（不起进程）', () async {
    // 这几种若漏过守卫，这条用例会真的去叫系统程序 —— 所以它同时是「别乱开」的探针。
    expect(await openUrl('file:///C:/x'), isFalse);
    expect(await openUrl('notascheme://x'), isFalse);
    expect(await openUrl('javascript:alert(1)'), isFalse);
    expect(await openUrl(''), isFalse);
  });

  testWidgets('点链接末尾之后不弹面板：判据是左闭右开', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    await setLink(tester, 0, 0, 4, 'https://a');
    await save(tester);

    // ① 真点：点在正文右端的空白里（光标落到正文末尾 = 8，链接是 [0,4)）。
    final Rect box = tester.getRect(find.byType(TextField).first);
    await tester.tapAt(Offset(box.right - 12, box.top + 17));
    await tester.pumpAndSettle();
    final TextSelection sel =
        tester.widget<TextField>(find.byType(TextField).first).controller!.selection;
    expect(sel.baseOffset, 8, reason: '点在正文末尾之后，光标该落在末尾');
    expect(find.byType(AlertDialog), findsNothing, reason: '末尾之后不算点了链接');

    // ② 边界：光标正好停在链接末尾（offset == end）。像素级点不出「正好 4」,
    //    所以这里直接摆好光标再触发 TextField 自己的 onTap（真点走的也是它）。
    final TextField f = tester.widget<TextField>(find.byType(TextField).first);
    f.controller!.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    f.onTap!();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: 'offset == end 属于闭区间外');

    // ③ 反向对照：光标挪到链接里（offset 3）再触发同一条路，面板必须出现 ——
    //    否则上面那条「不弹」可能是别的原因（回调没接上）。
    f.controller!.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    f.onTap!();
    await tester.pumpAndSettle();
    expect(find.text('这条链接要做什么？'), findsOneWidget);
    await tester.tap(inDialog('取消'));
    await tester.pumpAndSettle();
    expect(runsSig(ids.mkId, 0), <String>['0+4:|https://a']);
  });

  testWidgets('回归：先加粗再加链接，保存后只有一条 run 且同时带 bold 与 href', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester, blocks: <String>['量子力学导论']);

    selectIn(tester, 0, 0, 3);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    await setLink(tester, 0, 0, 3, 'https://a');
    await save(tester);

    // 一条 run：粗体与链接落在同一格上，合并逻辑必须按「值」比而不是按实例比。
    expect(runsSig(ids.mkId, 0), <String>['0+3:bold|https://a']);
    expect(boldMask(tester, 0), 'XXX---');
    expect(linkMask(tester, 0), 'XXX---');
    expectNoOverlap(ids.mkId, 0);
  });

  testWidgets('落盘往返：设链接 → 保存 → flush → 重新 load 回来，href 还在', (
    WidgetTester tester,
  ) async {
    LibraryFile.attach(() => hub.lib);
    final ({String nbId, String mkId}) ids = await open(tester);

    await setLink(tester, 0, 0, 4, 'https://a.example/round');
    await save(tester);

    await LibraryFile.flush();
    expect(LibraryFile.writeCountForTest, 1, reason: '改过之后必须真的写了一次盘');

    final Library? back = await LibraryFile.load();
    expect(back, isNotNull);
    final Markup m = back!.markupById(ids.mkId)!;
    expect(m.sortedBlocks.first.runs.map(runSig).toList(), <String>['0+4:|https://a.example/round']);
    expect(m.sortedBlocks.first.text, '链接的文字在这里', reason: '链接落盘不该动文本');

    // 收尾：脏检测那个 1.2 秒周期定时器必须在**测试体里**停掉 ——
    // flutter_test 是在测试体跑完时就查 pending timer 的，比 tearDown 早。
    LibraryFile.detachForTest();
  });
}
