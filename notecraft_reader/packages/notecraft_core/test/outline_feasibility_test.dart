/// 大纲归属修订的**端到端可行性证明**。
///
/// 这不是单元测试，是把用户的原始故事按幕重放一遍，让不写代码的人也能拿肉眼
/// 读懂「这套笔记系统到底跑得通吗」。守的是三件事：
///
///   1) 摘录的老家是书（[Markup.bookId]），大纲树上的位置只是**引用位置**；
///   2) 树必须严格是树 —— 有起点、可回溯父级，枝桠位置永不因为别的事情改变；
///   3) 书还在书库、只是不再属于这个笔记本时，节点不消失、摘录不凭空不见，
///      而是现推出「外链」这一态（甲案：灰色外链节点）。
///
/// 场景用的是真实读法：一个笔记本里两本书 A、B，各自按目录长出两棵树，并且
/// **两棵树各有枝桠互相嫁接**（A 的书里的摘录挂在 B 的树下，反之亦然）。
/// 这正是「主题阅读」的常态，也是旧口径（一切账目在笔记本）会塌的地方 ——
/// 书一旦被移出笔记本，另一棵树上的引用就会变成说不上是什么、还删不掉的幽灵。
///
/// 外链判定一律走 [Library.isExternalRef] / [Library.externalRefsOf]：测试里
/// 手写条件拼凑等于把口径复制一份，口径一改两边就分家。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 节点形状的稳定快照：id / 父子 / 顺序 / 标题 / 挂的摘录。
/// 只比长度看不出挂错了枝，所以「逐字不变」这类断言靠它整串深比较。
String shapeOfNode(OutlineNode n) =>
    n.id +
    '|parent=' +
    (n.parentId ?? '-') +
    '|order=' +
    n.order.toString() +
    '|' +
    n.title +
    '|markup=' +
    (n.markupId ?? '-');

List<String> shapeOf(Notebook nb) => nb.outline.map(shapeOfNode).toList();

/// 逐字比较两棵树形状，不一致时把**对不上的节点**列出来 ——
/// 只报 expected/actual 等于让人自己去数两串长文本，看不出是哪两个节点错了。
void expectSameShape(List<String> got, List<String> want, String scene) {
  final List<String> missing = want.where((w) => !got.contains(w)).toList();
  final List<String> extra = got.where((g) => !want.contains(g)).toList();
  if (missing.isEmpty && extra.isEmpty && got.length == want.length) return;
  final List<String> diff = <String>[];
  if (missing.isNotEmpty) diff.add('应存在却不在：' + missing.join(' / '));
  if (extra.isNotEmpty) diff.add('多出来或变了样：' + extra.join(' / '));
  fail(scene +
      ' 树形状对不上' +
      String.fromCharCode(10) +
      '  ' +
      diff.join(String.fromCharCode(10) + '  ') +
      String.fromCharCode(10) +
      '  期望(' +
      want.length.toString() +
      ' 个节点)：' +
      want.join(' / ') +
      String.fromCharCode(10) +
      '  实际(' +
      got.length.toString() +
      ' 个节点)：' +
      got.join(' / '));
}

void main() {
  group('可行性：一个笔记本、两本书、两棵互相嫁接的树', () {
    late LibraryService svc;
    late Book bookA;
    late Book bookB;
    late Notebook nb;
    late OutlineNode rootA;
    late OutlineNode rootB;
    late OutlineNode a1;
    late OutlineNode a2;
    late OutlineNode aUnderB;
    late OutlineNode bUnderA;
    late OutlineNode b2;
    late OutlineNode b3;

    /// 第 1 幕的场景：两本书各自的目录树，中间各有枝桠互相嫁接。
    void buildScene1() {
      svc = LibraryService(Library());
      bookA = svc.importBook(fileName: 'bookA.pdf', pageCount: 120);
      bookB = svc.importBook(fileName: 'bookB.pdf', pageCount: 80);
      nb = svc.addNotebook('主题阅读', bookIds: <String>[bookA.id, bookB.id]);

      // 书 A 的树：根 + 两条自家摘录，中间嫁接一条书 B 的摘录。
      rootA = svc.addOutlineNode(nb.id, title: 'A 的目录');
      a1 = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookA.id,
              page: 1,
              text: 'A-1',
              rects: const <Rect4>[],
              parentId: rootA.id)
          .node;
      bUnderA = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookB.id,
              page: 3,
              text: 'B-嫁接在A下',
              rects: const <Rect4>[],
              parentId: rootA.id)
          .node;
      a2 = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookA.id,
              page: 2,
              text: 'A-2',
              rects: const <Rect4>[],
              parentId: rootA.id)
          .node;

      // 书 B 的树：同样的形状，嫁接一条书 A 的摘录。
      rootB = svc.addOutlineNode(nb.id, title: 'B 的目录');
      b2 = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookB.id,
              page: 1,
              text: 'B-1',
              rects: const <Rect4>[],
              parentId: rootB.id)
          .node;
      aUnderB = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookA.id,
              page: 4,
              text: 'A-嫁接在B下',
              rects: const <Rect4>[],
              parentId: rootB.id)
          .node;
      b3 = svc
          .addTextExcerpt(
              notebookId: nb.id,
              bookId: bookB.id,
              page: 2,
              text: 'B-2',
              rects: const <Rect4>[],
              parentId: rootB.id)
          .node;
    }

    setUp(buildScene1);

    test('第 1 幕 · 两棵树各有枝桠互相嫁接，两边都看得见', () {
      expect(nb.outline, hasLength(8), reason: '2 个标题节点 + 6 条摘录节点');
      expect(nb.childrenOf(rootA.id).map((n) => n.title),
          <String>['A-1', 'B-嫁接在A下', 'A-2']);
      expect(nb.childrenOf(rootB.id).map((n) => n.title),
          <String>['B-1', 'A-嫁接在B下', 'B-2']);
      // 顺带钉住「谁在谁下面」在 id 层也成立，title 撞车时这条才拦得住。
      expect(nb.childrenOf(rootA.id).map((n) => n.id), <String>[a1.id, bUnderA.id, a2.id]);
      expect(nb.childrenOf(rootB.id).map((n) => n.id), <String>[b2.id, aUnderB.id, b3.id]);
      expect(a2.parentId, rootA.id, reason: '自家摘录也长在同一棵树的不同枝上');

      // 「嫁接」= 挂在这棵树下的摘录，老家其实是另一本书。
      expect(svc.library.markupById(bUnderA.markupId!)!.bookId, bookB.id);
      expect(bUnderA.parentId, rootA.id);
      expect(svc.library.markupById(aUnderB.markupId!)!.bookId, bookA.id);
      expect(aUnderB.parentId, rootB.id);

      expect(svc.library.markupsOf(nb), hasLength(6), reason: '两本书的摘录这个笔记本都看得见');
      expect(svc.library.booksOf(nb).map((b) => b.id), <String>[bookA.id, bookB.id]);
      expect(svc.library.externalRefsOf(nb), isEmpty, reason: '书都在，没有外链');
    });

    test('第 2 幕 · 挖走书 B：两棵树形状逐字不变，B 侧枝桠仍可判为外链', () {
      final List<String> before = shapeOf(nb);

      expect(svc.removeBookFromNotebook(nb.id, bookB.id), isTrue);

      expectSameShape(shapeOf(nb), before, '第 2 幕');
      expect(nb.outline, hasLength(8), reason: '枝桠位置永不改变：不重排、不折叠、更不会消失');

      // 这三个节点挂的是书 B 的摘录 —— 现在它们就是这个笔记本里的「外链」。
      final Set<String> external =
          svc.library.externalRefsOf(nb).map((n) => n.id).toSet();
      expect(external, <String>{bUnderA.id, b2.id, b3.id},
          reason: '外链由「节点 → 摘录 → 书不在本子里」现推，不靠落字段');
      expect(svc.library.isExternalRef(nb, aUnderB), isFalse,
          reason: '挂在 B 树下的却是书 A 的摘录 —— 书 A 还在，所以它不是外链');

      // 静默断边的解药：视野空了，但节点仍问得出来。
      expect(svc.markupsOfBook(nb.id, bookB.id), isEmpty, reason: '书不在这了，视野里空');
      expect(svc.nodesOfMarkupOfBook(nb.id, bookB.id).map((n) => n.id).toSet(),
          <String>{bUnderA.id, b2.id, b3.id}, reason: '节点不看视野，所以它没有消失');

      expect(svc.library.markups, hasLength(6), reason: '摘录一条都没被删 —— 老家是书，书还在书库');
      expect(svc.library.bookById(bookB.id), isNotNull, reason: '书只是不再属于这个笔记本');
      expect(svc.library.markupsOf(nb), hasLength(3), reason: '书 A 的摘录照旧可见');
    });

    test('第 3 幕 · 把书 B 加回来：形状与第 1 幕逐字相等，摘录重新可见', () {
      final List<String> before = shapeOf(nb);

      svc.removeBookFromNotebook(nb.id, bookB.id);
      expect(svc.library.externalRefsOf(nb), hasLength(3));
      expect(svc.addBookToNotebook(nb.id, bookB.id), isTrue);

      expectSameShape(shapeOf(nb), before, '第 3 幕');
      expect(svc.library.externalRefsOf(nb), isEmpty, reason: '恢复成自家人，不再是外链');
      expect(svc.library.markupsOf(nb), hasLength(6), reason: '两本书的摘录都重新可见');
      expect(svc.nodesOfMarkupOfBook(nb.id, bookB.id).map((n) => n.id).toSet(),
          <String>{bUnderA.id, b2.id, b3.id});
    });

    test('第 4 幕 · 书不在时仍能对外链节点下手，且不动别处', () {
      svc.removeBookFromNotebook(nb.id, bookB.id);
      final List<String> before = shapeOf(nb);

      // (1) 拆掉一处引用。默认不再连带删摘录 —— 摘录的老家是书，不该被枝桠带走。
      expect(svc.removeOutlineNode(nb.id, bUnderA.id), isTrue);
      final List<String> after = shapeOf(nb);
      expect(after, hasLength(before.length - 1));
      expect(after.contains(shapeOfNode(bUnderA)), isFalse, reason: '这一处枝桠拆掉了');
      expect(after.toSet().difference(<String>{shapeOfNode(bUnderA)}),
          before.toSet().difference(<String>{shapeOfNode(bUnderA)}),
          reason: '别的节点形状一个字都没变');
      expect(svc.library.markups, hasLength(6), reason: '摘录老家是书，拆一处引用不带走全库那一条');

      // (2) 删摘录本身。这就是那条连锁缺陷：视野里看不见，但本子里挂着它 → 必须删得掉。
      expect(svc.library.markupsOf(nb), isNotEmpty, reason: '书 A 的摘录还在视野里');
      expect(svc.nodesOfMarkup(nb.id, b2.markupId!), hasLength(1), reason: '枝桠还挂在树上');
      expect(svc.removeMarkup(nb.id, b2.markupId!), isTrue,
          reason: '本笔记本的大纲里仍有节点指向它，所以删得掉（只认视野就删不掉了）');
      expect(svc.library.markups, hasLength(5), reason: '删的是全库那一条');
      expect(svc.library.markupById(b2.markupId!), isNull);
      expect(nb.outline.any((n) => n.markupId == b2.markupId), isFalse, reason: '不留悬空节点');
      expect(nb.nodeById(b3.id), isNotNull, reason: '同书别的引用不受影响');
      expect(svc.library.markupsOf(nb), hasLength(3), reason: '书 A 的摘录一条没少');
    });
  });
}
