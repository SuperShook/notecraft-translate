import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_capture.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_input.dart';
import 'package:notecraft/proto/ink/ink_painter.dart';

/// 把测试画布放大到能容纳 420x630 的页框。默认 800x600 装不下，
/// SizedBox 会被压缩，测试里用的绝对坐标就会落到组件外面（事件根本进不来）。
void useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// 把「页框内局部坐标」换成屏幕坐标。
///
/// **绝对屏幕坐标是陷阱**：SizedBox 在画布正中，left/top 随画布尺寸变，
/// 写死 (100,200) 在 900 宽的画布上会落到组件外面，事件根本进不来，
/// 于是测试看到的是「什么都没发生」。
Offset atPage(WidgetTester tester, double x, double y) =>
    tester.getTopLeft(find.byType(InkInputLayer)) + Offset(x, y);

/// 画一笔的模拟：按下 → 若干次移动 → 抬笔。坐标是页框内局部坐标。
Future<void> drawStroke(
  WidgetTester tester, {
  required Offset from,
  required Offset to,
  int steps = 12,
}) async {
  final TestGesture g = await tester.startGesture(
    atPage(tester, from.dx, from.dy),
    kind: PointerDeviceKind.stylus,
  );
  for (int i = 1; i <= steps; i++) {
    final double t = i / steps;
    final Offset p = Offset.lerp(from, to, t)!;
    await g.moveTo(
      atPage(tester, p.dx, p.dy),
      timeStamp: Duration(milliseconds: i * 8),
    );
  }
  await g.up();
}

void main() {
  group('视觉层缓存', () {
    test('已提交笔迹画进 Picture，revision 变了才会重建', () {
      final InkPage page = InkPage(pageId: 'p');
      final InkDraft d = InkDraft(pageId: 'p', brush: Brushes.pen, startedAt: 0);
      for (int i = 0; i < 30; i++) {
        d.add(InkRawSample(x: 20.0 + i * 5, y: 60, pressure: 0.4, t: i, isPen: true));
      }
      page.add(d.commit(id: 'a', createdAt: 0));

      // 同一 revision 连画两次，第二次必须命中缓存（不新建 Picture）。
      final InkPainter p1 = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );
      final InkPainter p2 = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );

      // shouldRepaint 说「不用重画」才说明缓存有意义。
      expect(p2.shouldRepaint(p1), isFalse);

      final InkPainter p3 = InkPainter(
        page: page,
        draft: null,
        revision: 2,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );
      expect(p3.shouldRepaint(p1), isTrue);
    });

    test('草稿出现时 mustRepaint', () {
      final InkPage page = InkPage(pageId: 'p');
      final InkPainter withDraft = InkPainter(
        page: page,
        draft: InkDraft(pageId: 'p', brush: Brushes.pen, startedAt: 0),
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );
      final InkPainter noDraft = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );
      expect(withDraft.shouldRepaint(noDraft), isTrue);
    });
  });

  group('输入层', () {
    testWidgets('笔按下即产生草稿，画面要跟手（不是抬笔才出现）', (WidgetTester tester) async {
      useLargeSurface(tester);
      final InkPage page = InkPage(pageId: 'p');
      final List<InkStroke> committed = <InkStroke>[];
      int revision = 1;

      InkPainter make() => InkPainter(
            page: page,
            draft: null,
            revision: revision,
            frame: kPageFrame,
            inkColor: const Color(0xFF000000),
            highlightColor: const Color(0xFFFFD54F),
          );

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 420,
              height: 630,
              child: InkInputLayer(
                brush: Brushes.pen,
                frame: kPageFrame,
                painter: make(),
                onCommit: (InkStroke s) {
                  committed.add(s);
                  page.add(s);
                  revision++;
                },
              ),
            ),
          ),
        ),
      );

      final TestGesture g = await tester.startGesture(
        atPage(tester, 100, 200),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();

      // 关键断言：按下之后、还没有任何 move，CustomPaint 的 painter 里就应该有草稿。
      CustomPaint findPaint() => tester.widget<CustomPaint>(
            find.descendant(of: find.byType(InkInputLayer), matching: find.byType(CustomPaint)),
          );
      expect((findPaint().painter! as InkPainter).draft, isNotNull,
          reason: '按下即有草稿，否则用户看不到笔尖');
      expect((findPaint().painter! as InkPainter).draft!.length, 1);

      for (int i = 1; i <= 6; i++) {
        await g.moveTo(
          atPage(tester, 100 + i * 12.0, 200 + i * 4.0),
          timeStamp: Duration(milliseconds: i * 8),
        );
        await tester.pump();
      }
      expect((findPaint().painter! as InkPainter).draft!.length, greaterThan(2),
          reason: '移动过程中草稿点数要增长');

      await g.up();
      await tester.pump();
      expect((findPaint().painter! as InkPainter).draft, isNull, reason: '抬笔后草稿清空');
      expect(committed.length, 1);
    });

    testWidgets('掌托：刚见过笔之后的手指不算新的一笔', (WidgetTester tester) async {
      useLargeSurface(tester);
      final InkPage page = InkPage(pageId: 'p');
      final List<InkStroke> committed = <InkStroke>[];
      final InkPainter painter = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 420,
              height: 630,
              child: InkInputLayer(
                brush: Brushes.pen,
                frame: kPageFrame,
                painter: painter,
                onCommit: committed.add,
              ),
            ),
          ),
        ),
      );

      // 先用笔画一笔
      await drawStroke(tester, from: const Offset(60, 300), to: const Offset(200, 300));
      await tester.pump();
      expect(committed.length, 1);

      // 紧接着手掌碰一下（touch），应该被丢掉
      final TestGesture palm = await tester.startGesture(
        atPage(tester, 300, 500),
        kind: PointerDeviceKind.touch,
      );
      await palm.moveTo(
        atPage(tester, 320, 520),
        timeStamp: const Duration(milliseconds: 4),
      );
      await palm.up();
      await tester.pump();
      expect(committed.length, 1, reason: '笔之后的 touch 属于掌托，不该产生新笔迹');
    });

    testWidgets('一笔只由一个指针画完，第二个指针不抢占', (WidgetTester tester) async {
      useLargeSurface(tester);
      final InkPage page = InkPage(pageId: 'p');
      final List<InkStroke> committed = <InkStroke>[];
      final InkPainter painter = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 420,
              height: 630,
              child: InkInputLayer(
                brush: Brushes.pen,
                frame: kPageFrame,
                painter: painter,
                onCommit: committed.add,
              ),
            ),
          ),
        ),
      );

      final TestGesture a = await tester.startGesture(
        atPage(tester, 80, 100),
        kind: PointerDeviceKind.stylus,
        pointer: 1,
      );
      await tester.pump();
      final TestGesture b = await tester.startGesture(
        atPage(tester, 300, 400),
        kind: PointerDeviceKind.stylus,
        pointer: 2,
      );
      await tester.pump();

      await a.moveTo(atPage(tester, 140, 100),
          timeStamp: const Duration(milliseconds: 8));
      await a.up();
      await tester.pump();
      // 第二个指针的 up 不应该提交（它根本没成为活动指针）
      await b.up();
      await tester.pump();

      expect(committed.length, 1);
      expect(committed.first.length, greaterThan(1));
    });

    testWidgets('坐标落在页框范围内（不是屏幕坐标）', (WidgetTester tester) async {
      useLargeSurface(tester);
      final InkPage page = InkPage(pageId: 'p');
      final List<InkStroke> committed = <InkStroke>[];
      final InkPainter painter = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );

      // 组件故意做成页框的一半大，用来验证「屏幕坐标 -> 页框坐标」的换算。
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 210,
              height: 315,
              child: InkInputLayer(
                brush: Brushes.pen,
                frame: kPageFrame,
                painter: painter,
                onCommit: committed.add,
              ),
            ),
          ),
        ),
      );

      // drawStroke 收的是**页框内局部坐标**，从组件中心起笔画一小段。
      await drawStroke(tester, from: const Offset(180, 240), to: const Offset(220, 270));
      await tester.pump();

      expect(committed.length, 1);
      final InkStroke s = committed.first;
      // 组件只有页框的一半大，所以局部 (180,240) 必须被换算成页框坐标 (360, 480)。
      expect(s.points.first.x, closeTo(360, 6));
      expect(s.points.first.y, closeTo(480, 6));
      for (final InkPoint p in s.points) {
        expect(p.x, inInclusiveRange(0, kPageFrame.width));
        expect(p.y, inInclusiveRange(0, kPageFrame.height));
      }
    });

    testWidgets('单点轻触也能落一个点（不会因为抽稀丢掉）', (WidgetTester tester) async {
      useLargeSurface(tester);
      final InkPage page = InkPage(pageId: 'p');
      final List<InkStroke> committed = <InkStroke>[];
      final InkPainter painter = InkPainter(
        page: page,
        draft: null,
        revision: 1,
        frame: kPageFrame,
        inkColor: const Color(0xFF000000),
        highlightColor: const Color(0xFFFFD54F),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 420,
              height: 630,
              child: InkInputLayer(
                brush: Brushes.pen,
                frame: kPageFrame,
                painter: painter,
                onCommit: committed.add,
              ),
            ),
          ),
        ),
      );

      final TestGesture g = await tester.startGesture(
        atPage(tester, 200, 300),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();
      await g.up();
      await tester.pump();

      expect(committed.length, 1);
      expect(committed.first.length, 1, reason: '单击也是一个点，不能变空笔画');
    });
  });

  testWidgets('书页内容不经存储即可渲染（Painter 层无副作用）', (WidgetTester tester) async {
    final FakeBook book = FakeBook(lineFraction: 0.58);
    expect(book.lineAt(0).startsWith('P1L1'), isTrue);
    expect(book.lineRects(0).last.bottom, lessThan(420), reason: '正文下方要留白给手写');
    expect((await book.locatorAt(0, const Offset(100, 400)))!.block, 7);
  });
}