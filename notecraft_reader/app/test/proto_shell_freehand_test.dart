import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_freehand.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

/// 外壳把「按字格分解」接上了没有。
///
/// 算法自己有 `proto_ink_freehand_test.dart` 兜着；这里只验**外壳真的走了那条路**：
/// 压在文字上的一笔要进 `freehands`（按字格记），写在留白里的一笔要留在 `strokes`
/// （按坐标 + 页锚记）。少了这一条，很容易出现「算法写好了、外壳根本没调用」的假绿。
Future<void> pumpShell(WidgetTester tester, ProtoStore store, FakeBook book) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: ProtoShell(store: store, book: book)));
  await tester.pumpAndSettle();
}

/// 页框坐标 → 屏幕坐标（外壳把 420×630 的页框等比铺在那块 RenderBox 里）。
Offset onPage(WidgetTester tester, double x, double y) {
  final Finder page = find.byKey(const ValueKey<String>('proto-page'));
  final Offset tl = tester.getTopLeft(page);
  final Size s = tester.getSize(page);
  return tl + Offset(x / 420 * s.width, y / 630 * s.height);
}

/// 横着划一道。
Future<void> strokeAcross(WidgetTester tester, double y, double x0, double x1) async {
  final TestGesture g = await tester.startGesture(onPage(tester, x0, y));
  for (int i = 1; i <= 10; i++) {
    await g.moveTo(onPage(tester, x0 + (x1 - x0) * i / 10, y));
    await tester.pump(const Duration(milliseconds: 8));
  }
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('压在文字上画一笔 -> 按字格记（进 freehands，不进 strokes）', (WidgetTester tester) async {
    // lineFraction 0.58：正文只占上面 58%，下面留白 —— 两种情形才能各画一笔。
    final FakeBook book = FakeBook(lineFraction: 0.58);
    final MemoryProtoStore store = MemoryProtoStore();
    await pumpShell(tester, store, book);
    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    // 第 2 行的行箱中心，横穿 5 个字以上。
    final double lineY = book.lineRects(0)[2].center.dy;
    await strokeAcross(tester, lineY, 60, 200);

    final ProtoDoc doc = await store.load();
    final List<FreehandInk> free = doc.freehandsFor('fake:0');
    expect(free.length, 1, reason: '压在文字上的一笔应当按字格记');
    expect(doc.pageFor('fake:0').strokes, isEmpty, reason: '它不该同时以坐标形式再存一份');
    expect(free.first.anchor.runs.first.start.block, 2, reason: '锚住的应当是第 2 行');
    expect(free.first.lineCount, 1);
    expect(free.first.points.length, greaterThan(2));
  });

  testWidgets('写在留白里画一笔 -> 还是坐标 + 页锚（不进 freehands）', (WidgetTester tester) async {
    final FakeBook book = FakeBook(lineFraction: 0.58);
    final MemoryProtoStore store = MemoryProtoStore();
    await pumpShell(tester, store, book);
    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    // 正文到 0.58×630≈365 为止，这里画在 0.85 处 —— 彻底在留白里。
    await strokeAcross(tester, 630 * 0.85, 60, 220);

    final ProtoDoc doc = await store.load();
    expect(doc.freehandsFor('fake:0'), isEmpty, reason: '留白里的笔迹不该硬贴到某一行字上');
    expect(doc.pageFor('fake:0').strokes.length, 1);
  });

  testWidgets('按字格记的那一笔也能被橡皮擦掉（不是擦不掉的鬼影）', (WidgetTester tester) async {
    final FakeBook book = FakeBook(lineFraction: 0.58);
    final MemoryProtoStore store = MemoryProtoStore();
    await pumpShell(tester, store, book);
    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    final double lineY = book.lineRects(0)[2].center.dy;
    await strokeAcross(tester, lineY, 60, 200);
    expect((await store.load()).freehandsFor('fake:0').length, 1);

    await tester.tap(find.text('橡皮'));
    await tester.pumpAndSettle();
    await strokeAcross(tester, lineY, 70, 190);

    expect((await store.load()).freehandsFor('fake:0'), isEmpty);
  });

  // 注：这里**没有**「书不给字格时退回坐标形式」的外壳测试。
  // 原因是 [ProtoShell.book] 的类型是 FakeBook（原型只认假书），塞不进一个「只实现
  // LocatableBook、不实现 CellBook」的书。那条退化路径已经在算法层测到了：
  // proto_ink_cells_test.dart 的「书没实现 CellBook 时返回空」与
  // proto_ink_freehand_test.dart 的「书不给字格 -> 不画」。
}
