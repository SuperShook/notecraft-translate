import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart' show kPageFrame;
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_eraser_layer.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

InkStroke line(String id, double y, {double x0 = 60, double x1 = 360}) => InkStroke(
      id: id,
      pageId: 'fake:0',
      brush: Brushes.pen,
      points: <InkPoint>[
        for (int i = 0; i <= 60; i++)
          InkPoint(
            x: x0 + (x1 - x0) * i / 60,
            y: y,
            pressure: 0.5,
            t: i,
          ),
      ],
      createdAt: 1000,
    );

Future<void> pumpShell(WidgetTester tester, ProtoStore store) async {
  // 橡皮模式比默认多出 6 个按钮，窗口不够宽时工具条会横向滚动、把「撤销」挤出可视区，
  // tap 就落空（不报错但什么都没点中）。所以测试窗口给足宽度。
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: ProtoShell(store: store)));
  await tester.pumpAndSettle();
}

MemoryProtoStore seeded(List<InkStroke> strokes) {
  final ProtoDoc doc = ProtoDoc();
  final InkPage page = doc.pageFor('fake:0');
  for (final InkStroke s in strokes) {
    page.add(s);
  }
  return MemoryProtoStore(doc);
}

Offset atPage(WidgetTester tester, Offset frame) {
  final Offset tl = tester.getTopLeft(find.byType(InkEraserLayer));
  final Size sz = tester.getSize(find.byType(InkEraserLayer));
  return tl +
      Offset(
        frame.dx / kPageFrame.width * sz.width,
        frame.dy / kPageFrame.height * sz.height,
      );
}

/// 把橡皮层单独放进一个刚好装得下页框的窗口，坐标才与页框 1:1。
/// 不设窗口尺寸时默认 800x600 会把 420x630 压成 600 高，注入的坐标会被缩放。
Future<void> pumpLayer(WidgetTester tester, void Function(List<Offset>) onErase,
    {double minStep = 2.0}) async {
  tester.view.physicalSize = const Size(900, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Center(
      child: SizedBox(
        width: 420,
        height: 630,
        child: InkEraserLayer(
          frame: kPageFrame,
          diameter: 12,
          minStep: minStep,
          onErase: onErase,
        ),
      ),
    ),
  ));
}

Future<void> dragErase(
  WidgetTester tester,
  Offset from,
  Offset to,
) async {
  final TestGesture g = await tester.startGesture(atPage(tester, from));
  await tester.pump();
  await g.moveTo(atPage(tester, Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2)));
  await tester.pump();
  await g.moveTo(atPage(tester, to));
  await tester.pump();
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  group('橡皮接入外壳', () {
    testWidgets('切到橡皮出现拖动层，切走消失', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore());
      expect(find.byType(InkEraserLayer), findsNothing);

      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      expect(find.byType(InkEraserLayer), findsOneWidget);

      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      expect(find.byType(InkEraserLayer), findsNothing);
    });

    testWidgets('橡皮模式下四个档位按钮都在', (WidgetTester tester) async {
      await pumpShell(tester, MemoryProtoStore());
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      expect(find.text('整笔'), findsOneWidget);
      expect(find.text('裁剪'), findsOneWidget);
      expect(find.text('穿透'), findsOneWidget);
      expect(find.text('全擦'), findsOneWidget);
    });

    testWidgets('档 1 整笔删：拖过笔迹后它整条没了', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();

      await dragErase(tester, const Offset(100, 300), const Offset(100, 500));

      final ProtoDoc d = await store.load();
      expect(d.pageFor('fake:0').strokes, isEmpty, reason: '整笔档应该把这笔删掉');
    });

    testWidgets('档 2 裁剪：拖过笔迹中段，一笔变两段', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('裁剪'));
      await tester.pumpAndSettle();

      // 竖着穿过 y=400 这条横线的中点
      await dragErase(tester, const Offset(210, 370), const Offset(210, 430));

      final ProtoDoc d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 2, reason: '裁剪档应该断成两段');
    });

    testWidgets('擦完之后撤销，笔迹回到原样（含点数）', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('裁剪'));
      await tester.pumpAndSettle();

      await dragErase(tester, const Offset(210, 370), const Offset(210, 430));
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      final ProtoDoc d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 1);
      expect(d.pageFor('fake:0').strokes.first.points.length, 61,
          reason: '撤销要放回整笔，不是把两段拼回去');
    });

    testWidgets('擦不到任何东西时不产生撤销步骤', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();

      // 从左上角的空白处拖一下，什么都不该发生
      await dragErase(tester, const Offset(40, 60), const Offset(60, 80));
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      final ProtoDoc d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 1,
          reason: '空擦不该在撤销栈里留下一步');
    });

    testWidgets('档 4 全擦：碰到摘录连摘录一起删', (WidgetTester tester) async {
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
        createdAt: 1000,
      ));
      final MemoryProtoStore store = MemoryProtoStore(doc);
      await pumpShell(tester, store);

      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全擦'));
      await tester.pumpAndSettle();

      // block 2 是第 3 行：40 + 2*68.75 = 177.5 起，字形带 188.5..224。取中线 200。
      await dragErase(tester, const Offset(60, 200), const Offset(300, 200));

      final ProtoDoc d = await store.load();
      expect(d.excerpts, isEmpty, reason: '全擦档必须把碰到的摘录也删掉');
    });

    testWidgets('档 2/3 不碰摘录', (WidgetTester tester) async {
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
        createdAt: 1000,
      ));
      final MemoryProtoStore store = MemoryProtoStore(doc);
      await pumpShell(tester, store);

      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('裁剪'));
      await tester.pumpAndSettle();
      await dragErase(tester, const Offset(60, 200), const Offset(300, 200));

      final ProtoDoc d = await store.load();
      expect(d.excerpts.length, 1, reason: '只有档 4 才碰摘录');
    });

    testWidgets('擦除之后重新加载，结果仍在（已落盘）', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await dragErase(tester, const Offset(100, 300), const Offset(100, 500));

      expect(store.saveCount, greaterThan(0));
      final ProtoDoc d = await store.load();
      expect(d.pageFor('fake:0').strokes, isEmpty);
    });
  });

  group('橡皮拖动层本身', () {
    testWidgets('轨迹按最小间距抽稀', (WidgetTester tester) async {
      List<Offset>? got;
      await pumpLayer(tester, (List<Offset> t) => got = t, minStep: 5);

      final Offset tl = tester.getTopLeft(find.byType(InkEraserLayer));
      final TestGesture g = await tester.startGesture(tl + const Offset(10, 10));
      for (int i = 1; i <= 20; i++) {
        await g.moveTo(tl + Offset(10 + i * 1.0, 10));
      }
      await g.up();
      await tester.pumpAndSettle();

      expect(got, isNotNull);
      expect(got!.length, lessThanOrEqualTo(6), reason: '20 个 1px 步长按 5px 抽稀，最多 5-6 个点');
      expect(got!.first, const Offset(10, 10));
      expect(got!.last.dx, closeTo(30, 5));
    });

    testWidgets('单点按下抬起也算一次擦除', (WidgetTester tester) async {
      List<Offset>? got;
      await pumpLayer(tester, (List<Offset> t) => got = t);

      final Offset tl = tester.getTopLeft(find.byType(InkEraserLayer));
      final TestGesture g = await tester.startGesture(tl + const Offset(50, 50));
      await g.up();
      await tester.pumpAndSettle();

      expect(got, isNotNull, reason: '点一下也要擦一次，否则用户点不中');
      expect(got!.single, const Offset(50, 50));
    });

    testWidgets('取消拖动不提交', (WidgetTester tester) async {
      List<Offset>? got;
      await pumpLayer(tester, (List<Offset> t) => got = t);

      final Offset tl = tester.getTopLeft(find.byType(InkEraserLayer));
      final TestGesture g = await tester.startGesture(tl + const Offset(50, 50));
      await g.moveTo(tl + const Offset(90, 50));
      await g.cancel();
      await tester.pumpAndSettle();

      expect(got, isNull, reason: '被取消的拖动不该擦掉任何东西');
    });
  });

  group('撤销栈的边界', () {
    Excerpt makeE(String id, int block) {
      final FakeBook b = FakeBook();
      return Excerpt.fromRuns(
        id: id,
        docId: 'fake-book',
        runs: <ExcerptRun>[
          ExcerptRun(
            start: BookLocator(chapter: 0, block: block, charOffset: 3),
            end: BookLocator(chapter: 0, block: block, charOffset: 12),
            text: b.lineAt(block).substring(3, 12),
          ),
        ],
        text: b.lineAt(block).substring(3, 12),
        kind: ExcerptKind.highlight,
        color: 0xFFFFE082,
        createdAt: 1000,
      );
    }

    testWidgets('撤销擦摘录后，摘录回到左栏（不是消失）', (WidgetTester tester) async {
      final ProtoDoc doc = ProtoDoc();
      doc.excerpts.add(makeE('e1', 2));
      final MemoryProtoStore store = MemoryProtoStore(doc);
      await pumpShell(tester, store);

      expect(find.textContaining('1 条摘录'), findsOneWidget);

      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全擦'));
      await tester.pumpAndSettle();
      await dragErase(tester, const Offset(60, 200), const Offset(300, 200));
      expect(find.textContaining('0 条摘录'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 条摘录'), findsOneWidget, reason: '撤销要把摘录加回来并重新定位');
      expect(find.textContaining('精确'), findsOneWidget);
    });

    testWidgets('多步撤销按逆序回退', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[
        line('a', 380),
        line('b', 440),
      ]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();

      await dragErase(tester, const Offset(100, 300), const Offset(100, 420));
      await dragErase(tester, const Offset(100, 430), const Offset(100, 500));

      var d = await store.load();
      expect(d.pageFor('fake:0').strokes, isEmpty);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 1, reason: '只该回退最后一步');
      expect(d.pageFor('fake:0').strokes.first.id, 'b');

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 2);
    });

    testWidgets('栈空时撤销是空操作，不崩', (WidgetTester tester) async {
      final MemoryProtoStore store = seeded(<InkStroke>[line('a', 400)]);
      await pumpShell(tester, store);
      await tester.tap(find.text('橡皮'));
      await tester.pumpAndSettle();
      await dragErase(tester, const Offset(100, 300), const Offset(100, 500));

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      var d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 1);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      d = await store.load();
      expect(d.pageFor('fake:0').strokes.length, 1, reason: '栈空时撤销是空操作');
    });
  });
}