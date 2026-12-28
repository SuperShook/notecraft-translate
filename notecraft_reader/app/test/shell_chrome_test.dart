// 外壳四部件的控件测试：只验证「长得对 / 点的东西把对的值交出去」，
// 不验证像素 —— 视觉在宿主里看，这里锁的是接口契约。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

const ReaderPalette light = ReaderPalette(false);

Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// 工具列的一整套回调，默认全是空实现；测试按需替换其中一两个。
ToolStrip strip({
  InkTool tool = InkTool.select,
  EraserMode eraserMode = EraserMode.stroke,
  ValueChanged<InkTool>? onTool,
  ValueChanged<EraserMode>? onEraserMode,
}) {
  return ToolStrip(
    palette: light,
    tool: tool,
    onTool: onTool ?? (InkTool _) {},
    eraserMode: eraserMode,
    onEraserMode: onEraserMode ?? (EraserMode _) {},
    onUndo: () {},
    onRedo: () {},
    canUndo: false,
    canRedo: false,
    inkColor: inkColorPresets.first,
    onInkColor: (Color _) {},
    highlightColor: highlightColorPresets.first,
    onHighlightColor: (Color _) {},
    fitModeLabel: '适合宽度',
    onDockNotes: () {},
    notesDocked: false,
    onSettings: () {},
    onOpenFile: () {},
    onToggleDualBook: () {},
    dualBookOn: false,
  );
}

void main() {
  test('色板与宿主同值', () {
    const ReaderPalette dark = ReaderPalette(true);
    expect(light.canvas, const Color(0xFFF3EFE7));
    expect(light.panel, const Color(0xFFFFFDF8));
    expect(light.panel2, const Color(0xFFF6F2EA));
    expect(light.ink, const Color(0xFF1C1917));
    expect(light.muted, const Color(0xFF78716C));
    expect(light.line, const Color(0xFFE4DFD3));
    expect(light.accent, const Color(0xFFF59E0B));
    expect(dark.canvas, const Color(0xFF100E0C));
    expect(dark.panel, const Color(0xFF1E1A16));
    expect(dark.panel2, const Color(0xFF26211C));
    expect(dark.ink, const Color(0xFFF5F0E8));
    expect(dark.muted, const Color(0xFFA8A096));
    expect(dark.line, const Color(0xFF332C25));
    expect(dark.accent, const Color(0xFFF59E0B));
    expect(light.accentSoft, isNot(light.accent));
  });

  testWidgets('ToolStrip：13 个工具都在，点第 3 个交回 line', (WidgetTester tester) async {
    final List<InkTool> tapped = <InkTool>[];
    await tester.pumpWidget(host(strip(onTool: tapped.add)));

    final Finder toolButtons = find.byWidgetPredicate((Widget w) {
      final Key? k = w.key;
      return k is ValueKey<String> && k.value.startsWith('tool-');
    });
    expect(toolButtons, findsNWidgets(13));

    // 第 3 个按设计顺序是直线。
    await tester.tap(toolButtons.at(2));
    await tester.pump();
    expect(tapped, <InkTool>[InkTool.line]);
  });

  testWidgets('ToolStrip：橡皮擦二级菜单三项，选按块擦交回 block', (WidgetTester tester) async {
    final List<EraserMode> modes = <EraserMode>[];
    await tester.pumpWidget(host(strip(onEraserMode: modes.add)));

    final Finder eraser = find.byKey(const ValueKey<String>('tool-eraser'));
    expect(eraser, findsOneWidget);
    final Finder menuButton = find.descendant(
      of: eraser,
      matching: find.byType(PopupMenuButton<EraserMode>),
    );
    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    for (final EraserMode m in EraserMode.values) {
      expect(find.text(m.label), findsOneWidget);
      expect(find.text(m.description), findsOneWidget);
    }

    await tester.tap(find.text('按块擦'));
    await tester.pumpAndSettle();
    expect(modes, <EraserMode>[EraserMode.block]);
  });

  testWidgets('ToolStrip：撤销不可用时点它不回调', (WidgetTester tester) async {
    int undo = 0;
    await tester.pumpWidget(
      host(
        ToolStrip(
          palette: light,
          tool: InkTool.select,
          onTool: (InkTool _) {},
          eraserMode: EraserMode.stroke,
          onEraserMode: (EraserMode _) {},
          onUndo: () => undo++,
          onRedo: () {},
          canUndo: false,
          canRedo: false,
          inkColor: inkColorPresets.first,
          onInkColor: (Color _) {},
          highlightColor: highlightColorPresets.first,
          onHighlightColor: (Color _) {},
          fitModeLabel: '适合宽度',
          onDockNotes: () {},
          notesDocked: false,
          onSettings: () {},
          onOpenFile: () {},
          onToggleDualBook: () {},
          dualBookOn: false,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('undo')));
    await tester.pump();
    expect(undo, 0);
  });

  testWidgets('BookTabBar：只有激活 tab 有 ×，点 × 交回 id，点 + 开新标签',
      (WidgetTester tester) async {
    final List<String> closed = <String>[];
    int newTabs = 0;
    await tester.pumpWidget(
      host(
        BookTabBar(
          palette: light,
          tabs: const <BookTab>[
            BookTab(id: 'pdf-1', title: '一本书的名字', kind: 'PDF', progress: 0.42),
            BookTab(id: 'epub-2', title: '另一本书', kind: 'EPUB'),
          ],
          activeId: 'pdf-1',
          onSelect: (String _) {},
          onClose: closed.add,
          onNewTab: () => newTabs++,
          trailing: const SizedBox.shrink(),
        ),
      ),
    );

    expect(find.byKey(const ValueKey<String>('tab-close-pdf-1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('tab-close-epub-2')), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('tab-close-pdf-1')));
    await tester.pump();
    expect(closed, <String>['pdf-1']);

    await tester.tap(find.byKey(const ValueKey<String>('tab-new')));
    await tester.pump();
    expect(newTabs, 1);
  });

  testWidgets('PageRail：total=100 page=51 画得出来，点中段落在 49..52',
      (WidgetTester tester) async {
    final List<int> jumps = <int>[];
    await tester.pumpWidget(
      host(
        Center(
          child: SizedBox(
            width: 34,
            height: 400,
            child: PageRail(
              palette: light,
              page: 51,
              total: 100,
              onJump: jumps.add,
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('51'), findsOneWidget);

    final Offset middle = tester.getCenter(find.byType(PageRail));
    await tester.tapAt(middle);
    await tester.pump();
    expect(jumps, hasLength(1));
    expect(jumps.single, inInclusiveRange(49, 52));
  });

  testWidgets('PageRail：页码未知时轨道照画、点击不响应', (WidgetTester tester) async {
    final List<int> jumps = <int>[];
    await tester.pumpWidget(
      host(
        Center(
          child: SizedBox(
            width: 34,
            height: 400,
            child: PageRail(
              palette: light,
              page: null,
              total: null,
              onJump: jumps.add,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tapAt(tester.getCenter(find.byType(PageRail)));
    await tester.pump();
    expect(jumps, isEmpty);
  });

  testWidgets('NotesPanel：dock=hidden 时不占空间', (WidgetTester tester) async {
    await tester.pumpWidget(
      // Center 给的是松约束，否则 Scaffold 的紧约束会把 SizedBox.shrink 撑满。
      host(
        Center(
          child: NotesPanel(
            palette: light,
            dock: NotesDock.hidden,
            header: '笔记 · 0',
            onClose: () {},
            onDockChanged: (NotesDock _) {},
            onSearch: () {},
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(NotesPanel)), Size.zero);
  });

  testWidgets('NotesPanel：停靠上方时高 160，长内容自己滚不溢出',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      host(
        NotesPanel(
          palette: light,
          dock: NotesDock.top,
          header: '笔记 · 40',
          onClose: () {},
          onDockChanged: (NotesDock _) {},
          onSearch: () {},
          child: Column(
            children: <Widget>[
              for (int i = 0; i < 40; i++)
                SizedBox(height: 30, child: Text('第 $i 条笔记')),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(NotesPanel)).height, 160);
  });

  testWidgets('NotesPanel：靠右时宽 300 且有标题与空态', (WidgetTester tester) async {
    await tester.pumpWidget(
      host(
        Row(
          children: <Widget>[
            const Expanded(child: SizedBox.expand()),
            NotesPanel(
              palette: light,
              dock: NotesDock.right,
              header: '笔记 · 0',
              empty: true,
              onClose: () {},
              onDockChanged: (NotesDock _) {},
              onSearch: () {},
              child: const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
    expect(tester.getSize(find.byType(NotesPanel)).width, 300);
    expect(find.text('笔记 · 0'), findsOneWidget);
    expect(find.text('这一册的笔记还是空的'), findsOneWidget);
  });
}
