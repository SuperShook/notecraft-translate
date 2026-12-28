// 摘录卡片编辑窗（点书页黄块打开的那扇窗）的验收测试。
//
// 钉住这七条：
//   ① 显示父级原文、页码与类型、库里既有的子块；
//   ② 加一段：库里立刻多一段，界面上也多一个可编辑的行；
//   ③ 改文本：敲字不写库，点保存才写，读回是新的；
//   ④ 删一段：保存后它从 sortedBlocks 里消失；
//   ⑤ 拖动排序：落库的是完整的新顺序，重开窗顺序保持；
//   ⑥ 取消：丢掉文本改动，并删掉这次新加的段；
//   ⑦ 非 text 子块只读 + 标注「这类还不能编辑」。
// 数据用临时造的笔记本 + 摘录，不依赖演示种子里有几条摘录；断言直接读
// hub.lib 里的真相，不看界面自己怎么说。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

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

void main() {
  setUp(() {
    markupEditor.hide();
    resetDemoState();
  });
  tearDown(() {
    markupEditor.hide();
    resetDemoState();
  });

  Markup mark(String id) => hub.lib.markupById(id)!;

  List<String> texts(String id) =>
      mark(id).sortedBlocks.map((MarkupBlock b) => b.text).toList();

  /// 造一本笔记本 + 一条带两段子块的摘录，并把这扇窗打开。
  Future<({String nbId, String mkId})> openEditor(WidgetTester tester) async {
    final Nb nb = createNotebook(
      name: '编辑窗测试',
      bookIds: <String>[kBooks.first.id],
    );
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 5,
      text: '父级原文一句话',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: const <String>['子块甲', '子块乙'],
    );
    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();
    return (nbId: nb.id, mkId: made.markup.id);
  }

  testWidgets('编辑窗显示父级原文、页码与类型，以及库里既有的子块', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);

    // 黄底只读引文块 = Markup.text
    expect(textPart('父级原文一句话'), findsOneWidget);
    // page 是 0 基，界面显示第 6 页
    expect(textPart('编辑 · 第 6 页 · 高亮摘录'), findsOneWidget);
    expect(textPart('子块 2 段'), findsOneWidget);
    // 行的顺序就是 sortedBlocks 的顺序
    expect(fieldTexts(tester), <String>['子块甲', '子块乙']);
    expect(ids.nbId, isNotEmpty);
  });

  testWidgets('加一段：库里立刻多一段，界面上也多一个可编辑的行', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);
    expect(mark(ids.mkId).blocks.length, 2);

    await tester.tap(find.text('加一段'));
    await tester.pumpAndSettle();

    expect(mark(ids.mkId).blocks.length, 3);
    expect(fieldTexts(tester).length, 3);
    expect(textPart('子块 3 段'), findsOneWidget);
  });

  testWidgets('改文本：敲字不写库，点保存才写，读回是新的', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);

    await tester.enterText(find.byType(TextField).first, '子块甲·改过');
    await tester.pump();
    // 还没点保存：库里仍是旧的
    expect(texts(ids.mkId).first, '子块甲');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(texts(ids.mkId), <String>['子块甲·改过', '子块乙']);
    expect(textPart('已保存'), findsOneWidget);
  });

  testWidgets('删一段：先只在界面上少一行，保存后从 sortedBlocks 消失', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);

    await tester.tap(find.byTooltip('删掉这一段').first);
    await tester.pumpAndSettle();
    expect(fieldTexts(tester), <String>['子块乙']);
    expect(mark(ids.mkId).sortedBlocks.length, 2);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(mark(ids.mkId).sortedBlocks.length, 1);
    expect(texts(ids.mkId), <String>['子块乙']);
  });

  testWidgets('拖动排序：落库的是完整的新顺序，重开窗顺序保持', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);
    expect(texts(ids.mkId), <String>['子块甲', '子块乙']);

    // 真拖：按住第一行的把手往下拖过第二行的中线。
    final Offset from = tester.getCenter(find.byTooltip('按住拖动排序').first);
    final TestGesture g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 120));
    // 分几步挪：拖拽排序是按每一次 pointer move 重排的，一步跳过去
    // 只会被当成「换了个位置」，列表不会重排。
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await tester.pumpAndSettle();

    expect(fieldTexts(tester), <String>['子块乙', '子块甲']);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(texts(ids.mkId), <String>['子块乙', '子块甲']);

    // 关掉再打开：顺序仍按库里的 sortedBlocks
    markupEditor.hide();
    await tester.pumpAndSettle();
    markupEditor.open(notebookId: ids.nbId, markupId: ids.mkId);
    await tester.pumpAndSettle();
    expect(fieldTexts(tester), <String>['子块乙', '子块甲']);
  });

  testWidgets('取消：丢掉没保存的文本改动，并删掉这次新加的段', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await openEditor(tester);

    await tester.tap(find.text('加一段'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '不该留下');
    await tester.pump();

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(markupEditor.isOpen, isFalse);
    expect(mark(ids.mkId).blocks.length, 2);
    expect(texts(ids.mkId), <String>['子块甲', '子块乙']);
  });

  testWidgets('非 text 的子块只读显示，并标注这类还不能编辑', (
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
      text: '带公式的摘录',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
    );
    // 直接往库里塞一条 formula 子块：本期还不支持编辑它。
    hub.svc.addBlock(
      nb.id,
      made.markup.id,
      text: 'E = mc^2',
      kind: MarkupBlockKind.formula,
    );
    hub.svc.addBlock(nb.id, made.markup.id, text: '能编辑的一段');

    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();

    expect(textPart('公式 · 这类还不能编辑'), findsOneWidget);
    // 只有 text 那一行有输入框；formula 只是只读文本
    expect(fieldTexts(tester), <String>['能编辑的一段']);
  });
  testWidgets('拖动排序落库的是 reorderBlocks 的整表重排：新顺序上的 order 恰为 1,2,3', (
    WidgetTester tester,
  ) async {
    final Nb nb = createNotebook(
      name: '排序指纹',
      bookIds: <String>[kBooks.first.id],
    );
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 2,
      text: '父级原文一段',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: const <String>['甲', '乙', '丙'],
    );
    await tester.pumpWidget(host(const MarkupEditorLayer()));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();
    expect(fieldTexts(tester), <String>['甲', '乙', '丙']);

    // 真拖：按住第一行的把手，分步挪过后面两行。
    final Offset from = tester.getCenter(find.byTooltip('按住拖动排序').first);
    final TestGesture g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 120));
    for (var i = 0; i < 16; i++) {
      await g.moveBy(const Offset(0, 14));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(fieldTexts(tester), <String>['乙', '丙', '甲']);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final List<MarkupBlock> after = mark(made.markup.id).sortedBlocks;
    expect(
      after.map((MarkupBlock b) => b.text).toList(),
      <String>['乙', '丙', '甲'],
    );
    // order 恰为连续的 1,2,3 —— 这是 reorderBlocks 的指纹：它按传入的完整
    // id 表整表重编号。逐条 moveBlock 只会改一行，留下的 order 一定有洞
    // （例如 1.0 / 2.0 / 4.0 或 1.0 / 2.0 / 3.5）。
    expect(
      after.map((MarkupBlock b) => b.order).toList(),
      <double>[1.0, 2.0, 3.0],
    );

    // 重开窗：顺序按库里的 sortedBlocks，仍然是新顺序。
    markupEditor.hide();
    await tester.pumpAndSettle();
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();
    expect(fieldTexts(tester), <String>['乙', '丙', '甲']);
  });
}
