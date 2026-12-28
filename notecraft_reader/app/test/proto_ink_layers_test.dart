import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_eraser.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

/// 图层。它存在的**唯一**理由：让橡皮的「裁剪」与「穿透」真的不一样。
///
/// 只有一层的时候那两档行为完全相同，用户按下去找不到差别 —— 这是加图层之前
/// 就欠着的一笔账，不是「顺手加个功能」。
InkStroke bar(String id, double y, {String layer = InkStroke.baseLayer}) => InkStroke(
      id: id,
      pageId: 'p0',
      brush: Brushes.pen,
      layerId: layer,
      points: <InkPoint>[
        for (int i = 0; i <= 40; i++)
          InkPoint(x: 40 + i * 4, y: y, pressure: 0.5, t: i),
      ],
      createdAt: 1,
    );

void main() {
  group('橡皮按层过滤', () {
    // 只扫中段（120..160，半径 6）：这样一笔会被裁成左右两段。
    // 若扫到笔尾就只剩一段，测不出「一笔变两段」。
    EraserSweep sweepAt(double y) =>
        EraserSweep(centers: <Offset>[Offset(120, y), Offset(160, y)], radius: 6);

    InkPage twoLayers() {
      final InkPage p = InkPage(pageId: 'p0');
      p.add(bar('a', 100, layer: 'l0'));
      p.add(bar('b', 100, layer: 'l1'));
      return p;
    }

    test('整笔档只擦当前层：另一层的那一笔一根汗毛都不动', () {
      final InkPage p = twoLayers();
      final EraseResult r = Eraser.erasePage(p, sweepAt(100), EraserMode.wholeStroke,
          nextId: () => 'x', activeLayer: 'l1');
      expect(r.removed.map((InkStroke s) => s.id), <String>['b']);
      expect(r.removedIndices, <int>[1]);
    });

    test('裁剪档只擦当前层，裁出来的两段留在原来那一层', () {
      final InkPage p = twoLayers();
      final EraseResult r = Eraser.erasePage(p, sweepAt(100), EraserMode.cropCurrentLayer,
          nextId: () => 'seg', activeLayer: 'l1');
      expect(r.removed.map((InkStroke s) => s.id), <String>['b']);
      expect(r.added.length, 2, reason: '擦掉中段 => 一笔变两段');
      for (final InkStroke s in r.added) {
        expect(s.layerId, 'l1', reason: '裁出来的段不该跳层');
      }
    });

    test('穿透档跨层：两层都被擦到（这才是它和裁剪的区别）', () {
      final InkPage p = twoLayers();
      final EraseResult r = Eraser.erasePage(p, sweepAt(100), EraserMode.cropAllLayers,
          nextId: () => 'seg', activeLayer: 'l1');
      expect(r.removed.map((InkStroke s) => s.id).toSet(), <String>{'a', 'b'});
      expect(r.added.length, 4, reason: '两笔各裁成两段');
    });
  });

  group('层序与落盘', () {
    test('渲染顺序：按层第一次出现的先后分组，层内保持落笔顺序', () {
      final InkPage p = InkPage(pageId: 'p0');
      p.add(bar('a1', 10, layer: 'l1'));
      p.add(bar('b1', 20, layer: 'l0'));
      p.add(bar('a2', 30, layer: 'l1'));
      expect(p.layers, <String>['l1', 'l0'], reason: '层序 = 谁先被写到');
      expect(p.orderedStrokes.map((InkStroke s) => s.id), <String>['a1', 'a2', 'b1']);
    });

    test('落盘：默认层不写 l 字段；非默认层写；缺字段读回默认层', () {
      expect(bar('a', 10).toJson().containsKey('l'), isFalse);
      expect(bar('b', 10, layer: 'l3').toJson()['l'], 'l3');

      final InkStroke back = InkStroke.fromJson(bar('c', 10, layer: 'l3').toJson());
      expect(back.layerId, 'l3');

      // 老数据（没有图层概念时写的）：读回来落在默认层，不丢。
      final Map<String, Object?> old = bar('d', 10).toJson()..remove('l');
      expect(InkStroke.fromJson(old).layerId, InkStroke.baseLayer);
    });
  });

  testWidgets('外壳：在 l0 画一笔、切到 l1 再画一笔，回 l0 用裁剪擦 -> 只动 l0 那笔',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // lineFraction 0.58：正文只占上面 58%，下面留白 —— 画在留白里才不会走
    // 「按字格分解」那条路（那条路存的是 freehands，不是 strokes）。
    final MemoryProtoStore store = MemoryProtoStore();
    await tester.pumpWidget(MaterialApp(
      home: ProtoShell(store: store, book: FakeBook(lineFraction: 0.58)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('钢笔'));
    await tester.pumpAndSettle();

    Offset onPage(double x, double y) {
      final Finder page = find.byKey(const ValueKey<String>('proto-page'));
      final Offset tl = tester.getTopLeft(page);
      final Size s = tester.getSize(page);
      return tl + Offset(x / 420 * s.width, y / 630 * s.height);
    }

    Future<void> drawAt(double y) async {
      final TestGesture g = await tester.startGesture(onPage(60, y));
      for (int i = 1; i <= 14; i++) {
        await g.moveTo(onPage(60 + i * 18, y));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await g.up();
      await tester.pumpAndSettle();
    }

    await drawAt(500);
    expect((await store.load()).pageFor('fake:0').strokes.single.layerId, 'l0');

    await tester.tap(find.text('＋'));
    await tester.pumpAndSettle();
    await drawAt(540);
    final ProtoDoc after2 = await store.load();
    expect(after2.pageFor('fake:0').strokes.length, 2);
    expect(after2.pageFor('fake:0').strokes.last.layerId, 'l1');

    // 回 l0，切橡皮、选「裁剪」（只擦当前层）。
    await tester.tap(find.text('l0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('橡皮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('裁剪'));
    await tester.pumpAndSettle();

    final TestGesture g = await tester.startGesture(onPage(70, 540));
    await g.moveTo(onPage(150, 500));
    await g.up();
    await tester.pumpAndSettle();

    final ProtoDoc after = await store.load();
    final List<InkStroke> left = after.pageFor('fake:0').strokes;
    expect(left.where((InkStroke s) => s.layerId == 'l1').length, 1,
        reason: '裁剪只擦当前层，l1 那笔必须原样在');
    expect(left.where((InkStroke s) => s.layerId == 'l0').length, 2,
        reason: 'l0 那笔被擦中段，裁成两段');
  });
}
