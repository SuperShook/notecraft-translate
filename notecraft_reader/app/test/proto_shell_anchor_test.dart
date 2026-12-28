// 外壳接线检查：**在外壳里画出来的一笔，落盘时带上页锚**。
//
// 为什么单独一个文件：笔迹链条的锚有三个环节 —— 采集、存储、投影。
// `proto_ink_anchor_test.dart` 验的是契约（project / 往返），这里验的是
// 「外壳真的把它接上了」：一笔画完进库之后，anchor 不能是 null。
//
// 少了这一条，很容易出现「契约写得很好、外壳根本没调用」的假绿。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/anchor/anchor.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart' show kPageFrame;
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

Future<void> pumpShell(WidgetTester tester, ProtoStore store) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  // lineFraction 0.58：正文只占上面 58%，下面留白。
  // 这个文件验的是**留白里的笔迹**（页框坐标 + 页锚）；压在文字上的笔迹走的是
  // 另一条路（按字格记，见 proto_shell_freehand_test.dart），两者的存储位置不同。
  await tester.pumpWidget(
    MaterialApp(
      home: ProtoShell(store: store, book: FakeBook(lineFraction: 0.58)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('外壳里画一笔：进库时带上页锚，且锚点就是起笔点', (WidgetTester tester) async {
    final MemoryProtoStore store = MemoryProtoStore();
    await pumpShell(tester, store);

    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    // 在页面中间横着划一道。坐标取 widget 内的相对位置，不依赖窗口大小。
    final Offset origin = tester.getTopLeft(find.byKey(const ValueKey<String>('proto-page')));
    final Size pageSize = tester.getSize(find.byKey(const ValueKey<String>('proto-page')));
    Offset at(double fx, double fy) => origin + Offset(pageSize.width * fx, pageSize.height * fy);

    final TestGesture g = await tester.startGesture(at(0.25, 0.85));
    for (int i = 1; i <= 12; i++) {
      await g.moveTo(at(0.25 + 0.04 * i, 0.85));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await g.up();
    await tester.pumpAndSettle();

    final ProtoDoc doc = await store.load();
    final InkPage page = doc.pageFor('fake:0');
    expect(page.strokes.length, 1, reason: '应当落下一笔');

    final InkStroke s = page.strokes.single;
    expect(s.anchor, isNotNull,
        reason: '外壳画出来的笔迹必须带锚，否则换排版之后它就只能钉死在那儿');
    final Anchor a = s.anchor!;
    expect(a, isA<PageAnchor>());
    final PageAnchor pa = a as PageAnchor;
    expect(pa.docId, 'fake-book');
    expect(pa.page, 0);
    // 起笔点在页面 25% 宽、85% 高附近（正文只占上面 58%，这里是留白区）——
    // 允许手势取整带来的几个百分点误差。
    expect(pa.u, closeTo(0.25, 0.03));
    expect(pa.v, closeTo(0.85, 0.03), reason: '锚点就是留白里的起笔点');
    expect(pa.pageW, kPageFrame.width);
    expect(pa.pageH, kPageFrame.height);
  });

  testWidgets('带锚的笔迹存回去再读出来，锚还在', (WidgetTester tester) async {
    final MemoryProtoStore store = MemoryProtoStore();
    await pumpShell(tester, store);
    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    final Offset origin = tester.getTopLeft(find.byKey(const ValueKey<String>('proto-page')));
    final Size pageSize = tester.getSize(find.byKey(const ValueKey<String>('proto-page')));
    Offset at(double fx, double fy) => origin + Offset(pageSize.width * fx, pageSize.height * fy);

    final TestGesture g = await tester.startGesture(at(0.3, 0.7));
    for (int i = 1; i <= 8; i++) {
      await g.moveTo(at(0.3 + 0.05 * i, 0.7));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await g.up();
    await tester.pumpAndSettle();

    final ProtoDoc doc = await store.load();
    final InkStroke s = doc.pageFor('fake:0').strokes.single;
    expect(s.anchor, isNotNull);

    // 走一遍 JSON：这是落盘真正做的事。
    final InkPage again = InkPage.fromJson(doc.pageFor('fake:0').toJson());
    expect(again.strokes.length, 1);
    expect(again.strokes.single.anchor, isA<PageAnchor>());
    final PageAnchor a0 = s.anchor! as PageAnchor;
    final PageAnchor a1 = again.strokes.single.anchor! as PageAnchor;
    expect(a1.page, a0.page);
    expect(a1.u, closeTo(a0.u, 1e-9));
    expect(a1.v, closeTo(a0.v, 1e-9));
  });
}