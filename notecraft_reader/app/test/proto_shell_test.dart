import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_capture.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_input.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

Future<void> pumpShell(WidgetTester tester, ProtoStore store) async {
  // 原型外壳是「左栏 300 + 页面区」的横向布局，默认 800x600 会把页面压扁。
  // 给足窗口，页框的缩放比才稳定，按页框坐标换算屏幕坐标的断言才不会飘。
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: ProtoShell(store: store)));
  await tester.pumpAndSettle();
}

/// 页框坐标 -> 屏幕坐标。页框是常量 420x630，屏幕上按 AspectRatio 缩放。
Offset onPage(WidgetTester tester, Offset frame) {
  final Rect r = tester.getRect(find.byKey(const ValueKey<String>('proto-page')));
  return r.topLeft +
      Offset(
        frame.dx / kPageFrame.width * r.width,
        frame.dy / kPageFrame.height * r.height,
      );
}

/// 第 [block] 行第 [from]..[to] 格在页框里的水平中线。拖选只用水平移动，
/// 这样落点一定在同一行上，断言就不用跟手势的 touch slop 较劲。
Offset linePoint(WidgetTester tester, FakeBook book, int block, int col) {
  final int page = block ~/ book.linesPerPage;
  final Rect line = book.lineRects(page)[block % book.linesPerPage];
  final double charW = line.width / book.charsPerLine;
  return onPage(tester, Offset(line.left + col * charW, line.center.dy));
}

/// 一次拖选：从第 [b1] 行第 [c1] 格拖到第 [b2] 行第 [c2] 格。
Future<void> dragSelect(
  WidgetTester tester,
  FakeBook book,
  int b1,
  int c1,
  int b2,
  int c2,
) async {
  final TestGesture g = await tester.startGesture(linePoint(tester, book, b1, c1));
  await tester.pump();
  await g.moveTo(linePoint(tester, book, b2, c2));
  await tester.pump();
  await g.up();
  await tester.pumpAndSettle();
}

/// 按住 / 松开 Ctrl。外壳读的是 HardwareKeyboard 的全局状态，所以这里走真实键事件。
Future<void> pressCtrl() => KeyEventSimulator.simulateKeyDownEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'windows',
    );

Future<void> releaseCtrl() => KeyEventSimulator.simulateKeyUpEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'windows',
    );

void main() {
  group('原型外壳', () {
    testWidgets('能构建，且标题栏显示页码', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore());
      expect(find.textContaining('第 1 / 3 页'), findsOneWidget);
      expect(find.text('选择'), findsOneWidget);
      expect(find.text('钢笔'), findsOneWidget);
    });

    testWidgets('切到钢笔后出现输入层，切回选择后消失', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore());
      expect(find.byType(InkInputLayer), findsNothing);

      await tester.tap(find.text('钢笔'));
      await tester.pumpAndSettle();
      // 输入层在钢笔模式下才挂载（选择模式下用的是 GestureDetector）
      expect(find.byType(InkInputLayer), findsOneWidget);

      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      expect(find.byType(InkInputLayer), findsNothing);
    });

    testWidgets('翻页能到第 2 页再回来', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore());
      await tester.tap(find.text('>'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 2 / 3 页'), findsOneWidget);

      await tester.tap(find.text('<'));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 1 / 3 页'), findsOneWidget);
    });

    testWidgets('撤销按钮在没笔迹时不崩', (WidgetTester tester) async {
      final MemoryProtoStore store = MemoryProtoStore();
      await pumpShell(tester, store);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('已有摘录能显示在左栏，定位成功显示「精确」', (WidgetTester tester) async {
      // 指纹必须与假书真实的第 2 行一致 —— 否则会退化成 repaired（或 unlocated），
      // 测的就不是「精确定位」这条路径了。所以从书上取，不硬编码。
      final FakeBook book = FakeBook();
      final ProtoDoc doc = ProtoDoc();
      doc.excerpts.add(Excerpt.fromRuns(
        id: 'e1',
        docId: 'fake-book',
        runs: <ExcerptRun>[
          ExcerptRun(
            start: const BookLocator(chapter: 0, block: 2, charOffset: 3),
            end: const BookLocator(chapter: 0, block: 2, charOffset: 12),
            text: book.lineAt(2).substring(3, 12),
          ),
        ],
        text: book.lineAt(2).substring(3, 12),
        kind: ExcerptKind.highlight,
        color: 0xFFFFE082,
        createdAt: 1,
      ));
      await pumpShell(tester, MemoryProtoStore(doc));
      expect(find.textContaining('1 条摘录'), findsOneWidget);
      expect(find.textContaining('精确'), findsOneWidget);
    });

    testWidgets('定位失败的摘录进未定位列表，左栏明确写出来', (WidgetTester tester) async {
      final ProtoDoc doc = ProtoDoc();
      doc.excerpts.add(Excerpt.fromRuns(
        id: 'ghost',
        docId: 'fake-book',
        runs: const <ExcerptRun>[
          ExcerptRun(
            start: BookLocator(chapter: 0, block: 4, charOffset: 0),
            end: BookLocator(chapter: 0, block: 4, charOffset: 7),
            text: 'ZZZZZZZ',
          ),
        ],
        text: 'ZZZZZZZ',
        kind: ExcerptKind.highlight,
        color: 0xFFFFE082,
        createdAt: 1,
      ));
      await pumpShell(tester, MemoryProtoStore(doc));
      expect(find.textContaining('未定位'), findsWidgets);
    });

    testWidgets('已有笔迹能画出来（Painter 不抛）', (WidgetTester tester) async {
      final ProtoDoc doc = ProtoDoc();
      final InkDraft d = InkDraft(pageId: 'fake:0', brush: Brushes.pen, startedAt: 0);
      for (int i = 0; i < 40; i++) {
        d.add(InkRawSample(
          x: 40.0 + i * 6,
          y: 100 + (i % 5) * 3.0,
          pressure: 0.2 + i / 60,
          t: i * 8,
          isPen: true,
        ));
      }
      doc.pageFor('fake:0').add(d.commit(id: 's1', createdAt: 1));
      await pumpShell(tester, MemoryProtoStore(doc));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('1 笔'), findsOneWidget);
    });

    testWidgets('存储里没有数据时不崩，显示空状态', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore(ProtoDoc()));
      expect(find.textContaining('0 条摘录'), findsOneWidget);
    });

    testWidgets('e. Ctrl 拖两段之后再普通拖一段 -> 库里 2 条摘录，第一条有 2 个 run',
        (WidgetTester tester) async {
      final FakeBook book = FakeBook();
      final MemoryProtoStore store = MemoryProtoStore(ProtoDoc());
      await pumpShell(tester, store);

      // 按住 Ctrl：两次拖选各自成一段，且**不会**各自落成一条摘录
      await pressCtrl();
      await dragSelect(tester, book, 2, 3, 2, 12);
      await dragSelect(tester, book, 5, 2, 5, 10);

      final ProtoDoc mid = await store.load();
      expect(mid.excerpts, isEmpty, reason: 'Ctrl 期间只攒段，抬笔不落摘录');

      // 松开 Ctrl，普通拖一段：先把攒的两段落成一条，再单独落一条
      await releaseCtrl();
      await dragSelect(tester, book, 7, 4, 7, 14);

      final ProtoDoc d = await store.load();
      expect(d.excerpts.length, 2, reason: 'Ctrl 那两段是一条摘录，普通那一段是另一条');
      expect(d.excerpts.first.runCount, 2, reason: '第一条必须保住 2 段，不能被揉成 1 段');
      expect(d.excerpts[1].runCount, 1);

      // 两段确实各在自己那一行上，且是升序（第 2 行在前、第 5 行在后）
      final List<ExcerptRun> runs = d.excerpts.first.runs;
      expect(runs[0].start.block, 2);
      expect(runs[1].start.block, 5);
      expect(runs[0].start.compareTo(runs[1].start), lessThan(0));
      // 中间没选中的第 3、4 行绝不能被覆盖进去：run 只有两段，且互不相接
      expect(runs[0].intersectsOrTouches(runs[1]), isFalse);

      // 落盘的确实是 runs，不是老的两点
      final Map<String, Object?> j = d.excerpts.first.toJson();
      expect(j.containsKey('runs'), isTrue);
      expect(j.containsKey('s'), isFalse);
    });

    testWidgets('左栏能显示「N 段 · 其中 M 段未定位」，partial 与 exact 可区分',
        (WidgetTester tester) async {
      final FakeBook book = FakeBook();
      final ProtoDoc doc = ProtoDoc();
      final Excerpt healthy = Excerpt.fromRuns(
        id: 'p1',
        docId: 'fake-book',
        runs: <ExcerptRun>[
          ExcerptRun(
            start: const BookLocator(chapter: 0, block: 1, charOffset: 2),
            end: const BookLocator(chapter: 0, block: 1, charOffset: 9),
            text: book.lineAt(1).substring(2, 9),
          ),
          // 这一段越界 + 指纹不存在 -> 定位不到
          const ExcerptRun(
            start: BookLocator(chapter: 0, block: 998, charOffset: 2),
            end: BookLocator(chapter: 0, block: 998, charOffset: 9),
            text: 'ZZZZZZZZZ',
          ),
          ExcerptRun(
            start: const BookLocator(chapter: 0, block: 3, charOffset: 2),
            end: const BookLocator(chapter: 0, block: 3, charOffset: 9),
            text: book.lineAt(3).substring(2, 9),
          ),
        ],
        text: 'x',
        kind: ExcerptKind.highlight,
        color: 0xFFFFE082,
        createdAt: 1,
      );
      doc.excerpts.add(healthy);
      await pumpShell(tester, MemoryProtoStore(doc));

      expect(find.textContaining('3 段 · 其中 1 段未定位'), findsOneWidget,
          reason: '丢了几段必须写出来，不能只留一个标记');
      expect(find.textContaining('1 条部分未定位'), findsOneWidget);
    });
  });

  group('页框边界', () {
    test('inkInBounds 能识别越界笔迹', () {
      InkStroke mk(double x, double y) => InkStroke(
        id: 'a',
        pageId: 'p',
        brush: Brushes.pen,
        points: <InkPoint>[
          InkPoint(x: x, y: y, pressure: 0.5, t: 0),
        ],
        createdAt: 0,
      );
      expect(inkInBounds(mk(10, 10), kPageFrame), isTrue);
      expect(inkInBounds(mk(419, 629), kPageFrame), isTrue);
      expect(inkInBounds(mk(-5, 10), kPageFrame), isFalse);
      expect(inkInBounds(mk(10, 700), kPageFrame), isFalse);
    });

    test('inkBounds 会带上笔宽与 taper 的余量', () {
      final InkStroke s = InkStroke(
        id: 'a',
        pageId: 'p',
        brush: Brushes.pen,
        points: <InkPoint>[
          const InkPoint(x: 100, y: 100, pressure: 0.5, t: 0),
          const InkPoint(x: 120, y: 100, pressure: 0.5, t: 1),
        ],
        createdAt: 0,
      );
      final Rect b = inkBounds(s);
      expect(b.left, lessThan(100), reason: '必须留出半笔宽，否则裁剪会切到边');
      expect(b.right, greaterThan(120));
      expect(b.width, greaterThan(20));
    });
  });
}