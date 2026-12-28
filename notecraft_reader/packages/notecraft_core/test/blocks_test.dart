/// 子块重排（reorderBlocks）测试。
///
/// 这一层要守住的是「拖动松手时那一下」的实际后果：
///   1) 界面传进来的顺序，就是重排后 sortedBlocks 的顺序；
///   2) 重编后同级 order 两两不等（同一层不允许并列，否则排序不稳定）；
///   3) 界面态过期（传了已删的 id、传了重复 id）不该炸，也不该把号跳空；
///   4) 真改了才刷 updatedAt —— 「按修改时间倒序」看这个字段；
///   5) 没改就返回 false，一个字都不许动。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 造一张卡片：一个笔记本、一本书、一条摘录 + 三个子块（order 依次 1.0/2.0/3.0）。
({Library lib, LibraryService svc, Notebook nb, Book book, Markup markup, List<MarkupBlock> blocks}) makeCard() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'leak.pdf', pageCount: 300);
  final Notebook nb = svc.addNotebook('政治学导论', bookIds: <String>[book.id]);
  final r = svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 30,
    text: '权力的合法性来自同意',
    rects: const <Rect4>[],
  );
  final b1 = svc.addBlock(nb.id, r.markup.id, text: 'a');
  final b2 = svc.addBlock(nb.id, r.markup.id, text: 'b');
  final b3 = svc.addBlock(nb.id, r.markup.id, text: 'c');
  return (lib: lib, svc: svc, nb: nb, book: book, markup: r.markup, blocks: <MarkupBlock>[b1, b2, b3]);
}

/// 把子块按 id 取顺序，方便和传入的 id 列表直接比。
List<String> idsOf(Markup m) => m.sortedBlocks.map((b) => b.id).toList();

void main() {
  group('整卡重排', () {
    test('按传入顺序重排后，sortedBlocks 的顺序就是传入顺序', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b3, b1, b2]), isTrue);

      expect(idsOf(t.markup), <String>[b3, b1, b2]);
      // order 就是 1.0/2.0/3.0，不是「保留原号再插空」
      expect(t.markup.blocks.firstWhere((b) => b.id == b3).order, 1.0);
      expect(t.markup.blocks.firstWhere((b) => b.id == b1).order, 2.0);
      expect(t.markup.blocks.firstWhere((b) => b.id == b2).order, 3.0);
    });

    test('重排后所有子块的 order 两两不等（同一层不允许并列）', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;

      t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b2, b3, b1]);

      final orders = t.markup.blocks.map((b) => b.order).toList();
      expect(orders.toSet().length, orders.length, reason: '三块三个不同的 order');
      expect(orders.toSet(), <double>{1.0, 2.0, 3.0});
    });

    test('不存在的 id 被跳过、不抛异常，剩下的项仍从 1.0 起连号', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;

      expect(
        () => t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>['bl_不存在', b3, 'bl_也没了', b1, b2]),
        returnsNormally,
      );
      expect(idsOf(t.markup), <String>[b3, b1, b2], reason: '命中的三块按它们在列表里的相对顺序排');
      expect(
        t.markup.sortedBlocks.map((b) => b.order).toList(),
        <double>[1.0, 2.0, 3.0],
        reason: '跳过的 id 不占号，否则会在 order 里留洞',
      );
    });

    test('重复 id 只认第一次出现的位置', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b2, b1, b2, b2]), isTrue);

      expect(idsOf(t.markup), <String>[b2, b1, b3], reason: 'b2 落在第一次出现的位置，第二次被忽略');
      expect(t.markup.sortedBlocks.map((b) => b.order).toList(), <double>[1.0, 2.0, 3.0]);
    });

    test('真的写动了才返回 true，并且把 updatedAt 刷成新的', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;
      final before = DateTime.now().subtract(const Duration(days: 1));
      t.markup.updatedAt = before;

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b3, b2, b1]), isTrue);

      expect(t.markup.updatedAt, isNotNull);
      expect(t.markup.updatedAt!.isAfter(before), isTrue,
          reason: '索引与「按修改时间倒序」都看 updatedAt，不刷就沉底');
    });

    test('空列表返回 false，且不刷 updatedAt、不动数据', () {
      final t = makeCard();
      final before = DateTime.now().subtract(const Duration(days: 1));
      t.markup.updatedAt = before;
      final snapshot = t.markup.blocks.map((b) => b.order).toList();

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[]), isFalse);

      expect(t.markup.updatedAt, before);
      expect(t.markup.blocks.map((b) => b.order).toList(), snapshot);
    });

    test('一个 id 都没匹配上时返回 false，且不刷 updatedAt', () {
      final t = makeCard();
      final before = DateTime.now().subtract(const Duration(days: 1));
      t.markup.updatedAt = before;

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>['bl_别的卡片', 'nd_节点']), isFalse);

      expect(t.markup.updatedAt, before);
      expect(idsOf(t.markup), t.blocks.map((b) => b.id).toList());
    });

    test('传进来的顺序本来就已经到位：没有 order 被写动，返回 false', () {
      final t = makeCard();
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;
      final before = DateTime.now().subtract(const Duration(days: 1));
      t.markup.updatedAt = before;

      expect(t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b1, b2, b3]), isFalse);

      expect(t.markup.updatedAt, before, reason: '没写动任何 order 就不该刷时间');
    });

    test('未知 markupId 抛 StateError（沿用既有 _markup 的行为）', () {
      final t = makeCard();
      final b1 = t.blocks[0].id;

      expect(() => t.svc.reorderBlocks(t.nb.id, 'mk_不存在', <String>[b1]), throwsStateError);
    });

    test('未知 notebookId 抛 StateError（沿用既有 _notebook 的行为）', () {
      final t = makeCard();
      final b1 = t.blocks[0].id;

      expect(() => t.svc.reorderBlocks('nb_不存在', t.markup.id, <String>[b1]), throwsStateError);
    });

    test('只重排指定的那一次调用，不碰别的卡片', () {
      final t = makeCard();
      final r2 = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 31,
        text: '另一张卡片',
        rects: const <Rect4>[],
      );
      final other = t.svc.addBlock(t.nb.id, r2.markup.id, text: '别的卡片的子块');
      final b1 = t.blocks[0].id, b2 = t.blocks[1].id, b3 = t.blocks[2].id;

      t.svc.reorderBlocks(t.nb.id, t.markup.id, <String>[b3, b1, b2]);

      expect(idsOf(t.markup), <String>[b3, b1, b2]);
      expect(r2.markup.sortedBlocks.single.id, other.id);
      expect(other.order, 1.0);
    });
  });
}
