// 富文本第二档「切片 A」的验收测试：段内样式（B / I）与段落类型（正文/小标题/引用/列表项）。
//
// 这里钉住的口径（写在 design/DECISIONS-blocks-v1.md 的 T1+T3 落地一节）：
//   · 敲字不落盘、点「保存」才写库；点 B / I 只改界面态；
//   · 同一区间再点同一个按钮 = 取消；
//   · 空选区不写库，只在底部提示一句；
//   · 样式**只影响呈现**：runs 任何时候都不改 block.text 一个字，
//     搜索索引（markup.searchableTexts）拿到的必须还是纯文本。
// 断言直接读 hub.lib 里的真相（runs / kind / text），不看界面自己怎么画；
// 界面上那一半靠 TextField 用来画字的那份 spans（buildTextSpan）来验。
//
// 库持久化那几个钩子进 setUp / tearDown：测试绝不能碰到用户真实的 library.json，
// 且 attach 起来的定时器必须在 tearDown 里停掉，否则 flutter test 报 Timer still pending。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/data/library_file.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/markup_editor.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(body: Stack(children: <Widget>[child])),
);

/// 窗里的值有 Text 也有 SelectableText，按内容找。
Finder textPart(String part) => find.byWidgetPredicate((Widget w) {
  if (w is Text) return (w.data ?? '').contains(part);
  if (w is SelectableText) return (w.data ?? '').contains(part);
  return false;
});

/// 各行输入框里的文本，按界面顺序。
List<String> fieldTexts(WidgetTester tester) => tester
    .widgetList<TextField>(find.byType(TextField))
    .map((TextField f) => f.controller?.text ?? '')
    .toList();

/// 一个样式区间的紧凑签名，例如 `0+3:bold` —— 比整个 InlineRun 好读、好比。
String runSig(InlineRun r) {
  final List<String> s = r.styles.map((InlineStyle x) => x.name).toList()..sort();
  return '${r.start}+${r.length}:${s.join(",")}';
}

/// 第 [row] 行输入框里每个码元是不是粗体，例如 `BBB---`。
///
/// 取的就是 TextField 画字用的那份 spans（controller.buildTextSpan），
/// 不是照着 runs 另算一遍 —— 否则验的是我的算法，不是界面的呈现。
String boldMask(WidgetTester tester, int row) {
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
      final bool bold = s.style?.fontWeight == FontWeight.w700;
      for (var i = 0; i < s.text!.length; i++) {
        out.write(bold ? 'B' : '-');
      }
    }
    return true;
  });
  return out.toString();
}

/// 在第 [row] 行的输入框里造一个选区 [start, end)。
///
/// TextField 的选区就是控制器上那个值，B / I 读的也正是它；直接写它比模拟
/// 鼠标拖选稳定得多（拖选落点取决于字体度量，换个测试字体就漂）。
void selectIn(WidgetTester tester, int row, int start, int end) {
  final TextField f = tester.widget<TextField>(find.byType(TextField).at(row));
  f.controller!.selection = TextSelection(baseOffset: start, extentOffset: end);
}

/// 点第 [row] 行的 B / I 按钮。
Future<void> tapStyle(WidgetTester tester, int row, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip).at(row));
  await tester.pumpAndSettle();
}

void main() {
  late Directory tmp;

  setUp(() {
    markupEditor.hide();
    resetDemoState();
    tmp = Directory.systemTemp.createTempSync('notecraft-runs-');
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
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Markup mark(String id) => hub.lib.markupById(id)!;
  MarkupBlock block(String mkId, int i) => mark(mkId).sortedBlocks[i];
  List<String> runsSig(String mkId, int i) =>
      block(mkId, i).runs.map(runSig).toList();

  /// 造一本笔记本 + 一条带子块的摘录，并把编辑窗打开。
  Future<({String nbId, String mkId})> open(
    WidgetTester tester, {
    List<String> blocks = const <String>['量子力学导论', '第二段'],
  }) async {
    final Nb nb = createNotebook(
      name: '富文本测试',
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

  testWidgets('点 B 只改界面态：库里 runs 仍为空，界面上的选区确实变粗', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    expect(runsSig(ids.mkId, 0), isEmpty, reason: '开局库里没有样式');

    selectIn(tester, 0, 0, 3);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');

    // 库里一动不动 —— B 只是界面态，等「保存」。
    expect(runsSig(ids.mkId, 0), isEmpty, reason: '没点保存，样式不该进库');
    expect(block(ids.mkId, 0).text, '量子力学导论');
    // 界面上前三字变粗、后三字没变。
    expect(boldMask(tester, 0), 'BBB---');
    // 另一行没被牵连。
    expect(boldMask(tester, 1), '---');
  });

  testWidgets('点保存才落库：runs 进库，而 text 一个字都没改、搜索索引仍是纯文本', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    selectIn(tester, 0, 0, 3);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(runsSig(ids.mkId, 0), <String>['0+3:bold']);
    expect(textPart('已保存'), findsOneWidget);

    final Markup m = mark(ids.mkId);
    expect(block(ids.mkId, 0).text, '量子力学导论', reason: '样式绝不改文本');
    // 搜索索引：父级原文 + 每个子块的纯文本，样式不能借标记符号混进来。
    expect(m.searchableTexts, contains('量子力学导论'));
    expect(
      m.searchableTexts.where((String s) => s.contains('*') || s.contains('_') || s.contains('/')),
      isEmpty,
      reason: '有人往 text 里插了标记符号，搜索索引会跟着变脏',
    );
    // 落库之后界面按库里的规范区间重画，还是那三个字粗体。
    expect(boldMask(tester, 0), 'BBB---');
  });

  testWidgets('同一区间再点一次 B = 取消：保存后 runs 为空，提示没有改动', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    selectIn(tester, 0, 0, 3);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    expect(boldMask(tester, 0), 'BBB---');
    // 第一次点完也不许落库（这一步是「点头一下写一次盘」的探针点位）。
    expect(runsSig(ids.mkId, 0), isEmpty, reason: '点一下 B 就写库，等于每次操作一次磁盘写');
    await tapStyle(tester, 0, '把选中的文字加粗');
    expect(boldMask(tester, 0), '------', reason: '同区间再点一次该把样式摘掉');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(runsSig(ids.mkId, 0), isEmpty);
    // 一进一出等于没改：setBlockRuns 返回 false，窗里就该说「没有改动」。
    expect(textPart('没有改动'), findsOneWidget);
  });

  testWidgets('文本改短：既有样式跟着缩，落库的 runs 不越界', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    selectIn(tester, 0, 0, 6);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    expect(boldMask(tester, 0), 'BBBBBB');

    // 删掉尾部四个字：6 字的样式区间必须缩到 2 字，不能留一段指向不存在的文本。
    await tester.enterText(find.byType(TextField).first, '量子');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final MarkupBlock b = block(ids.mkId, 0);
    expect(b.text, '量子');
    expect(runsSig(ids.mkId, 0), <String>['0+2:bold']);
    for (final InlineRun r in b.runs) {
      expect(r.end, lessThanOrEqualTo(b.text.length), reason: 'runs 越界了');
    }
    expect(boldMask(tester, 0), 'BB');
  });

  testWidgets('没有选区时点 B：底部给一句提示，库里不变', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);

    await tapStyle(tester, 0, '把选中的文字加粗');

    expect(textPart('先选中要加粗的文字'), findsOneWidget);
    expect(runsSig(ids.mkId, 0), isEmpty, reason: '空选区不该写库');
    expect(boldMask(tester, 0), '------', reason: '一个字都不该变粗');
  });

  testWidgets('段落类型下拉选小标题：保存后 kind 是 heading，text 不变，重开窗那行写着小标题', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    expect(block(ids.mkId, 0).kind, MarkupBlockKind.text);

    await tester.tap(find.byTooltip('这一段是什么类型').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('小标题').last);
    await tester.pumpAndSettle();

    // 与 B / I 同一条口径：下拉只改界面态，点保存才写库。
    expect(block(ids.mkId, 0).kind, MarkupBlockKind.text, reason: '还没保存就不该改库');
    expect(textPart('小标题'), findsOneWidget, reason: '按钮上该显示新类型');
    expect(fieldTexts(tester).first, '量子力学导论', reason: '改类型不该动文本');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(block(ids.mkId, 0).kind, MarkupBlockKind.heading);
    expect(block(ids.mkId, 0).text, '量子力学导论');

    // 重开窗：类型从库里读回来，那一行还写着「小标题」。
    markupEditor.hide();
    await tester.pumpAndSettle();
    markupEditor.open(notebookId: ids.nbId, markupId: ids.mkId);
    await tester.pumpAndSettle();
    expect(textPart('小标题'), findsOneWidget);
    expect(fieldTexts(tester).first, '量子力学导论');
  });

  testWidgets('旧库兼容：version=3、子块没有 runs 的文件读进来，heading 那一行照样能编辑', (
    WidgetTester tester,
  ) async {
    final Nb nb = createNotebook(
      name: '旧库测试',
      bookIds: <String>[kBooks.first.id],
    );
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 2,
      text: '旧版的父级原文',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: const <String>['老版子块'],
    );
    // 让小标题这一行走一遍完整链路 —— 旧库那条路上它也必须可编辑。
    hub.svc.setBlockKind(
      nb.id,
      made.markup.id,
      made.markup.blocks.first.id,
      MarkupBlockKind.heading,
    );

    // 造一个真 v3 文件：拿当前库编码成 v6，再把 version 降回去、把每个子块的
    // runs 字段整个删掉（v3 没有这个字段；读的时候缺字段 = 空列表）。
    //
    // 摘录的家从 v6 起是**库上的顶层 `markups`**，不在 `notebooks[i].markups`
    // 里 —— 对着笔记本找子块会拿到 null。迁移链 v3→v6 对已经躺在顶层的摘录是
    // 幂等的（_v5ToV6 只搬运、不重建），所以这份夹具走的还是同一条老路。
    final Map<String, dynamic> v3 = LibraryCodec.encode(hub.lib);
    v3['version'] = 3;
    for (final dynamic m in v3['markups'] as List<dynamic>) {
      final List<dynamic> bs = (m as Map<String, dynamic>)['blocks'] as List<dynamic>;
      for (final dynamic b in bs) {
        (b as Map<String, dynamic>).remove('runs');
      }
    }
    final String blob = jsonEncode(v3);
    expect(
      blob.contains('"runs"'),
      isFalse,
      reason: '夹具必须真的没有 runs 字段，否则这条用例验的是别的东西',
    );
    File('${tmp.path}${Platform.pathSeparator}library.json').writeAsStringSync(blob);

    final Library? back = await LibraryFile.load();
    expect(back, isNotNull, reason: 'v3 文件必须读得进来');
    expect(back!.notebooks.map((Notebook x) => x.id), contains(nb.id));
    hub.adopt(back);
    expect(block(made.markup.id, 0).runs, isEmpty, reason: '缺 runs 一律当空列表');
    expect(block(made.markup.id, 0).kind, MarkupBlockKind.heading);

    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();

    expect(markupEditor.isOpen, isTrue, reason: '打开这扇窗不该崩');
    expect(
      fieldTexts(tester),
      <String>['老版子块'],
      reason: 'heading 行也得有输入框：不能因为「不是 text」就锁死',
    );
    expect(textPart('这类还不能编辑'), findsNothing);

    // 真的还能改：改文本 + 加粗，保存后两条都进库。
    await tester.enterText(find.byType(TextField).first, '老版子块·改过');
    await tester.pump();
    selectIn(tester, 0, 0, 2);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final MarkupBlock b = block(made.markup.id, 0);
    expect(b.text, '老版子块·改过');
    expect(b.kind, MarkupBlockKind.heading, reason: '改文本不该把段落类型丢掉');
    expect(b.runs.map(runSig).toList(), <String>['0+2:bold']);
  });

  testWidgets('图片与公式的块仍然只读：标注「这类还不能编辑」，只有别的行能编辑', (
    WidgetTester tester,
  ) async {
    final Nb nb = createNotebook(
      name: '只读块测试',
      bookIds: <String>[kBooks.first.id],
    );
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 1,
      text: '带图与公式的摘录',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: const <String>['能编辑的一段'],
    );
    hub.svc.addBlock(
      nb.id,
      made.markup.id,
      text: '图 1',
      kind: MarkupBlockKind.image,
    );
    hub.svc.addBlock(
      nb.id,
      made.markup.id,
      text: 'E = mc^2',
      kind: MarkupBlockKind.formula,
    );

    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();

    expect(textPart('图片 · 这类还不能编辑'), findsOneWidget);
    expect(textPart('公式 · 这类还不能编辑'), findsOneWidget);
    expect(fieldTexts(tester), <String>['能编辑的一段']);
  });

  testWidgets('落盘往返：改样式 → 保存 → flush → 重新 load 回来，样式还在、文本没动', (
    WidgetTester tester,
  ) async {
    // attach 必须在改库之前：它把当前快照记成「已保存」，之后改的才有得写。
    LibraryFile.attach(() => hub.lib);
    final ({String nbId, String mkId}) ids = await open(tester);

    selectIn(tester, 0, 0, 3);
    await tester.pump();
    await tapStyle(tester, 0, '把选中的文字加粗');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    await LibraryFile.flush();
    expect(LibraryFile.writeCountForTest, 1, reason: '改过之后必须真的写了一次盘');

    final Library? back = await LibraryFile.load();
    expect(back, isNotNull);
    final Markup m = back!.markupById(ids.mkId)!;
    expect(m.sortedBlocks.first.runs.map(runSig).toList(), <String>['0+3:bold']);
    expect(m.sortedBlocks.first.text, '量子力学导论', reason: '样式落盘不该动文本');

    // 收尾：脏检测那个 1.2 秒周期定时器必须在**测试体里**停掉 ——
    // flutter_test 是在测试体跑完时就检查「还有没有 pending timer」的，比 tearDown 早；
    // tearDown 里那句 detachForTest 只是兜底。
    LibraryFile.detachForTest();
  });
}
