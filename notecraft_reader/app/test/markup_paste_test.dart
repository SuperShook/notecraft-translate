// 富文本第二档「切片 B2 粘贴带格式内容」的端到端验收测试。
//
// 钉住的口径：
//   · 剪贴板读取全走 platform/paste_source.dart 的两个可替换函数变量，绝不碰真剪贴板；
//   · 新段**立刻 addBlock**（拖动排序要真 id），但文本 / 样式 / 段落类型留到「保存」才提交；
//   · 插在**被点的那一行之后**，不是追加到末尾；
//   · 剪贴板没有 HTML 或 HTML 解不出段落 → 退回纯文本按行拆段；两边都没有 → 只给回执、库不动；
//   · 取消（含标题栏 ×）把本次新加的段从库里删回去，原有段一个字不动；
//   · 粘进来的段不是只读的：改文字再保存，文本与样式都落库。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/data/library_file.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/markup_editor.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/platform/paste_source.dart';

const String kPasteTip = '把剪贴板里带格式的内容粘到这一段后面（只保留粗体 / 斜体 / 链接）';
const String kCloseTip = '关闭（没保存的编辑会丢掉）';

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

/// 一条 run 的紧凑签名：`0+2:bold|https://a`。
String runSig(InlineRun r) {
  final List<String> s = r.styles.map((InlineStyle x) => x.name).toList()..sort();
  return '${r.start}+${r.length}:${s.join(",")}|${r.href ?? "-"}';
}

/// 界面那一行画出来的粗体掩码（照着 TextField 的 buildTextSpan 取，不另算一遍）。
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
      final bool on = s.style?.fontWeight == FontWeight.w700;
      for (var i = 0; i < s.text!.length; i++) {
        out.write(on ? 'X' : '-');
      }
    }
    return true;
  });
  return out.toString();
}

void main() {
  late Directory tmp;
  late HtmlClipboardReader savedHtml;
  late TextClipboardReader savedText;

  setUp(() {
    markupEditor.hide();
    resetDemoState();
    tmp = Directory.systemTemp.createTempSync('notecraft-paste-');
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(tmp.path);
    LibraryFile.resetWriteCountForTest();
    // 两个全局注入点：存下原值，tearDown 必须还原（否则串到别的测试文件）。
    savedHtml = htmlClipboardReader;
    savedText = textClipboardReader;
  });

  tearDown(() {
    markupEditor.hide();
    htmlClipboardReader = savedHtml;
    textClipboardReader = savedText;
    resetDemoState();
    LibraryFile.failWritesForTest(false);
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  MarkupBlock block(String mkId, int i) => hub.lib.markupById(mkId)!.sortedBlocks[i];
  List<String> blockTexts(String mkId) =>
      hub.lib.markupById(mkId)!.sortedBlocks.map((MarkupBlock b) => b.text).toList();
  List<String> runsSig(String mkId, int i) =>
      block(mkId, i).runs.map(runSig).toList();

  Future<({String nbId, String mkId})> open(
    WidgetTester tester, {
    List<String> blocks = const <String>['原有的一段'],
    VoidCallback? onChanged,
  }) async {
    final Nb nb = createNotebook(name: '粘贴测试', bookIds: <String>[kBooks.first.id]);
    final ({Markup markup, OutlineNode node}) made = hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: kBooks.first.id,
      page: 5,
      text: '父级原文一句话',
      rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      blocks: blocks,
    );
    await tester.pumpWidget(host(MarkupEditorLayer(onChanged: onChanged)));
    markupEditor.open(notebookId: nb.id, markupId: made.markup.id);
    await tester.pumpAndSettle();
    return (nbId: nb.id, mkId: made.markup.id);
  }

  /// 点第 [row] 行的「粘贴带格式」。
  Future<void> pasteInto(WidgetTester tester, int row) async {
    await tester.tap(find.byTooltip(kPasteTip).at(row));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
  }

  testWidgets('有 HTML：界面立刻多出对应行，库里先是空段，保存后 kind 与 runs 才落库', (
    WidgetTester tester,
  ) async {
    var changed = 0;
    final ({String nbId, String mkId}) ids = await open(
      tester,
      onChanged: () => changed++,
    );
    htmlClipboardReader = () => '<h1>粘来的标题</h1><p><b>粗的</b>正文</p>';

    await pasteInto(tester, 0);

    // 界面：两行都出来了，h1 那行的段落类型显示成「小标题」。
    expect(fieldTexts(tester), <String>['原有的一段', '粘来的标题', '粗的正文']);
    expect(textPart('小标题'), findsWidgets, reason: 'h1 该显示成小标题');
    expect(textPart('已插入 2 段'), findsWidgets, reason: '底部要给回执');
    expect(changed, greaterThan(0), reason: '粘贴后要叫界面重画');

    // 库：段**已经在了**（粘贴与「加一段」一样立刻 addBlock，拖动排序要真 id），
    // 但只是一条空块 —— 文本 / 样式 / 类型都还没提交。
    expect(hub.lib.markupById(ids.mkId)!.sortedBlocks.length, 3);
    expect(block(ids.mkId, 1).text, '', reason: '没点保存就不该写文本');
    expect(block(ids.mkId, 2).text, '');
    expect(runsSig(ids.mkId, 2), isEmpty, reason: '样式也要等保存');
    expect(block(ids.mkId, 1).kind, MarkupBlockKind.text, reason: '段落类型也要等保存');

    await save(tester);

    expect(blockTexts(ids.mkId), <String>['原有的一段', '粘来的标题', '粗的正文']);
    expect(block(ids.mkId, 1).kind, MarkupBlockKind.heading);
    expect(block(ids.mkId, 2).kind, MarkupBlockKind.text);
    expect(runsSig(ids.mkId, 2), <String>['0+2:bold|-']);
    expect(runsSig(ids.mkId, 1), isEmpty, reason: '标题本身没有段内样式');
    expect(hub.lib.markupById(ids.mkId)!.searchableTexts, contains('粘来的标题'));
    expect(block(ids.mkId, 0).text, '原有的一段', reason: '原有段不许被动');
  });

  testWidgets('插在被点的那一行之后，不是追加到末尾', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(
      tester,
      blocks: <String>['甲段', '乙段', '丙段'],
    );
    htmlClipboardReader = () => '<p>新段</p>';

    await pasteInto(tester, 1);
    expect(fieldTexts(tester), <String>['甲段', '乙段', '新段', '丙段']);

    await save(tester);
    expect(
      blockTexts(ids.mkId),
      <String>['甲段', '乙段', '新段', '丙段'],
      reason: '库里的顺序要跟界面一致（保存时走 reorderBlocks）',
    );
  });

  testWidgets('没有 HTML：退回纯文本，一行一段、空行丢掉', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    htmlClipboardReader = () => null;
    textClipboardReader = () async => '第一行\n\n   \n第三行\n';

    await pasteInto(tester, 0);

    expect(fieldTexts(tester), <String>['原有的一段', '第一行', '第三行']);
    expect(textPart('按纯文本插入了 2 段'), findsWidgets);
    await save(tester);
    expect(blockTexts(ids.mkId), <String>['原有的一段', '第一行', '第三行']);
    expect(runsSig(ids.mkId, 1), isEmpty, reason: '纯文本没有段内样式');
    expect(block(ids.mkId, 2).kind, MarkupBlockKind.text);
  });

  testWidgets('两边都拿不到（或 HTML 里没有可用的段）：只给回执，库一行都不动', (
    WidgetTester tester,
  ) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    final List<String> before = blockTexts(ids.mkId);
    final List<String> idsBefore = hub.lib
        .markupById(ids.mkId)!
        .sortedBlocks
        .map((MarkupBlock b) => b.id)
        .toList();

    htmlClipboardReader = () => null;
    textClipboardReader = () async => null;
    await pasteInto(tester, 0);
    expect(textPart('剪贴板里没有可粘贴的文字'), findsWidgets);
    expect(blockTexts(ids.mkId), before);

    // HTML 有内容但一段都解不出来（整段是 script）→ 视同没有 HTML，仍落回纯文本那条，
    // 纯文本也没有 → 同一句回执，依旧一行不写。
    htmlClipboardReader = () => '<script>var x = 1;</script>';
    textClipboardReader = () async => '   ';
    await pasteInto(tester, 0);
    expect(textPart('剪贴板里没有可粘贴的文字'), findsWidgets);
    expect(blockTexts(ids.mkId), before);
    expect(fieldTexts(tester), before, reason: '界面上也不该多出空行');
    expect(
      hub.lib.markupById(ids.mkId)!.sortedBlocks.map((MarkupBlock b) => b.id).toList(),
      idsBefore,
      reason: '连块 id 都不该动',
    );
  });

  testWidgets('粘贴后点「取消」：本次新加的段删回去，原有段一个字不动', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    final String keptId = block(ids.mkId, 0).id;
    htmlClipboardReader = () => '<h1>标题</h1><p>正文</p>';

    await pasteInto(tester, 0);
    expect(hub.lib.markupById(ids.mkId)!.sortedBlocks.length, 3);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(markupEditor.isOpen, isFalse);
    expect(blockTexts(ids.mkId), <String>['原有的一段']);
    expect(block(ids.mkId, 0).id, keptId, reason: '原有段连 id 都不该换');
  });

  testWidgets('粘贴后直接关窗（标题栏 ×）：走的也是取消那条路', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    htmlClipboardReader = () => '<p>正文</p>';

    await pasteInto(tester, 0);
    expect(hub.lib.markupById(ids.mkId)!.sortedBlocks.length, 2);

    await tester.tap(find.byTooltip(kCloseTip));
    await tester.pumpAndSettle();

    expect(markupEditor.isOpen, isFalse);
    expect(blockTexts(ids.mkId), <String>['原有的一段']);
  });

  testWidgets('粘进来的段能编辑：改文字再保存，文本与样式都落库', (WidgetTester tester) async {
    final ({String nbId, String mkId}) ids = await open(tester);
    htmlClipboardReader = () => '<p><b>粗字</b></p>';

    await pasteInto(tester, 0);
    expect(fieldTexts(tester), <String>['原有的一段', '粗字']);
    expect(boldMask(tester, 1), 'XX', reason: '粘进来的粗体在界面上就该是粗的');

    await tester.enterText(find.byType(TextField).at(1), '粗字加尾');
    await tester.pumpAndSettle();
    await save(tester);

    expect(block(ids.mkId, 1).text, '粗字加尾');
    expect(runsSig(ids.mkId, 1), <String>['0+2:bold|-'], reason: '样式区间没越界、也没丢');
  });
}
