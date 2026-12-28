/// 跨笔记本「带一份」与「搬书」：一个会改状态的原语 + 一个只读预演。
///
/// 守的是五件事（这次修订的核心价值）：
///
///   1) **复制有界**：源笔记本逐字不变，目标新增节点数**严格等于**源子树节点数
///      —— 数据模型里只有「树节点 → 摘录」一种引用形状，摘录之间不互相引用，
///      所以不存在递归膨胀、也不会「把自己再带上一次」。这是用数字钉住的，
///      不是声称的。
///   2) **摘录一条都不复制**：摘录是书级的、全库只有一条；复制一份就成了两条，
///      此后两边各改各的。所以全库 [Library.markups] 的数量与 id 必须逐字不变。
///   3) **复制出来的节点仍是「活的引用」**：删掉那条摘录，源与目标**两个笔记本**
///      里的对应节点都被清掉（[LibraryService._purgeMarkup] 的既有语义）。
///   4) **预览是纯查询**：整库 JSON 快照逐字不变 —— 同 referrer_index_test.dart 那两条。
///   5) **嫁接场景照样有界**：源子树里混着别的书的摘录时，节点数仍然严格相等。
///
/// 形状快照与逐字比较抄 outline_feasibility_test.dart 的 expectSameShape —— 只比长度
/// 看不出挂错了枝，而「逐字不变」这类断言只有整串深比较才算数。
library;

import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 整库快照：预览「无副作用」这条承诺靠它逐字比对。
String snapshotOf(Library lib) => jsonEncode(LibraryCodec.encode(lib));

/// 节点形状的稳定快照：id / 父子 / 顺序 / 标题 / 挂的摘录。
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

/// 逐字比较两棵树形状，不一致时把对不上的节点列出来。
void expectSameShape(List<String> got, List<String> want, String scene) {
  final List<String> missing = want.where((w) => !got.contains(w)).toList();
  final List<String> extra = got.where((g) => !want.contains(g)).toList();
  if (missing.isEmpty && extra.isEmpty && got.length == want.length) return;
  fail(scene +
      ' 树形状对不上' +
      ' 应存在却不在：' +
      missing.join(' / ') +
      ' 多出来或变了样：' +
      extra.join(' / '));
}

/// 基础场景：三本书位、三个笔记本。
///
///   * W1「主题阅读」有 A、B 两本书，一棵三层 A 树，B 的摘录**嫁接**在 A 的树下，
///     另有一条 B 的摘录只躺在全库表里、树上**一处没挂**（「可见 ≠ 被挂」的造法）；
///   * W2「新窗口」一本书都没有（搬书的目标）；
///   * W3「别处」只有 B，却从 W1 借挂了 A 与 B 的摘录各一处（纯引用）。
({
  LibraryService svc,
  Book a,
  Book b,
  Notebook w1,
  Notebook w2,
  Notebook w3,
  Markup a1,
  Markup b1,
  Markup b2,
  OutlineNode aRoot
}) scene() {
  final LibraryService svc = LibraryService(Library());
  final Book a = svc.importBook(fileName: 'A 的书.pdf', pageCount: 100);
  final Book b = svc.importBook(fileName: 'B 的书.pdf', pageCount: 80);
  final Notebook w1 =
      svc.addNotebook('主题阅读', bookIds: <String>[a.id, b.id]);
  final Notebook w2 = svc.addNotebook('新窗口');
  final Notebook w3 = svc.addNotebook('别处', bookIds: <String>[b.id]);

  // A 侧：三层树（根 → 第一章 → 摘录节点）。
  final OutlineNode aRoot = svc.addOutlineNode(w1.id, title: '《A 的书》');
  final OutlineNode aChild =
      svc.addOutlineNode(w1.id, title: '第一章', parentId: aRoot.id);
  final a1 = svc.addTextExcerpt(
      notebookId: w1.id,
      bookId: a.id,
      page: 3,
      text: 'A 的原话',
      rects: const <Rect4>[],
      parentId: aChild.id);

  // B 侧之一：addTextExcerpt 自动挂的根节点（书级，跟着书走）。
  final b1 = svc.addTextExcerpt(
      notebookId: w1.id,
      bookId: b.id,
      page: 1,
      text: 'B 的原话一',
      rects: const <Rect4>[]);
  // B 侧之二：只进全库表、树上不挂 —— 这就是「书进本子 ≠ 树上有位置」那种正常状态。
  final Markup b2 = Markup(
      id: 'mk_b2',
      bookId: b.id,
      page: 5,
      kind: MarkupKind.highlight,
      text: 'B 的原话二');
  svc.library.markups.add(b2);

  // 跨书嫁接：B 的摘录挂在 A 的树下（口径第 6 条）。
  w1.outline.add(OutlineNode(
      id: 'nd_graft_b2',
      parentId: aRoot.id,
      order: 3.0,
      title: 'B 的引文',
      markupId: b2.id));

  // W3 从别处借挂两处：它没有 A 这本书，节点仍然是「外链」态（甲案）。
  w3.outline.add(OutlineNode(
      id: 'nd_out_a1', order: 1.0, title: '从别处借来的 A 引文', markupId: a1.markup.id));
  w3.outline.add(OutlineNode(
      id: 'nd_out_b1', order: 2.0, title: '从别处借来的 B 引文', markupId: b1.markup.id));

  return (
    svc: svc,
    a: a,
    b: b,
    w1: w1,
    w2: w2,
    w3: w3,
    a1: a1.markup,
    b1: b1.markup,
    b2: b2,
    aRoot: aRoot
  );
}

/// A 树那一杈：根 → 第一章 → A 的引用，另外还嫁接着 B 的引用 —— 共 4 个节点。
/// 顺序就是 [_subtreeOf] 的遍历顺序（自己 → 每个孩子的整棵子树）。
const List<String> kASubtreeTitles = <String>['《A 的书》', '第一章', 'A 的原话', 'B 的引文'];

void main() {
  group('跨笔记本搬书：预览只读、复制有界', () {
    test('预览：两个原语各自计数正确，目标落位恒为 0（书进本子≠树上有位置）', () {
      final t = scene();
      // 目标 W2 一本书都没有 → 它在自己树上是空的，一点落位都没有。
      final BookMovePreview p = t.svc.previewMoveBookToNotebook(t.b.id, t.w1.id, t.w2.id);

      expect(p.exists, isTrue);
      expect(p.bookTitle, t.b.title);
      // 原语一「带一份」：只把书加进目标书单。
      expect(p.carry.countOf('newlyVisibleNotes'), 2, reason: 'W1 里 B 的摘录一共两条，目标一条都还没看见');
      expect(p.carry.countOf('alreadyVisibleNotes'), 0);
      expect(p.carry.countOf('notesInBook'), 2, reason: '这本书的全库摘录数');
      expect(p.carry.countOf('nodesMountedInTarget'), 0, reason: '书进本子≠树上有节点：目标树上没有它们的位置');
      expect(p.carry.total, 2);
      // 原语二「搬走」：只把书从源书单里拿掉。
      expect(p.detach.countOf('nodesBecomeExternalRef'), 2, reason: 'B 的自动挂节点 + 嫁接在 A 树下的那个');
      expect(p.detach.countOf('notesNoLongerVisible'), 2, reason: '搬走后 W1 一条 B 的摘录都看不见了');
      expect(p.detach.countOf('treeNodesUnchanged'), t.w1.outline.length, reason: '树形逐字不变，节点数当然也不变');
      expect(p.detach.countOf('notesReferencedElsewhere'), 1, reason: 'W3 还借挂着 B 的一条引用');
      expect(p.detach.countOf('referringNotebooksElsewhere'), 1);
      // 两种原语都不删书、不删笔记 —— 与 previewRemoveBook 那条软删除区分开。
      expect(p.carry.countOf('booksDeleted'), 0);
      expect(p.detach.countOf('booksDeleted'), 0);
      expect(p.detach.countOf('notesDeleted'), 0);
      expect(p.summary, contains('带一份'));
      expect(p.summary, contains('搬走'));
      expect(p.summary, contains('树形逐字不变'));
      expect(p.summary, contains('书还在书库'));
      expect(p.summary, contains('书单里'), reason: '目标缺书必须点名，不许沉默');
    });

    test('预览：源、目标、其它笔记本都不动，整库快照逐字不变（纯查询）', () {
      final t = scene();
      final List<String> w1Before = shapeOf(t.w1);
      final List<String> w2Before = shapeOf(t.w2);
      final List<String> w3Before = shapeOf(t.w3);
      final int n1Before = t.svc.library.noteCountOf(t.w1);
      final int n2Before = t.svc.library.noteCountOf(t.w2);
      final int n3Before = t.svc.library.noteCountOf(t.w3);
      final String before = snapshotOf(t.svc.library);

      t.svc.previewMoveBookToNotebook(t.b.id, t.w1.id, t.w2.id);
      t.svc.previewMoveBookToNotebook(t.a.id, t.w1.id, t.w2.id);
      // 不存在的目标 / 不存在的书也一样：预览不该为了「看起来完整」而补点什么。
      t.svc.previewMoveBookToNotebook(t.b.id, t.w1.id, 'nb_不存在');
      t.svc.previewMoveBookToNotebook('bk_不存在', t.w1.id, t.w2.id);
      t.svc.previewMoveBookToNotebook(t.b.id, 'nb_不存在', t.w2.id);

      expect(snapshotOf(t.svc.library), before,
          reason: '预览只读：连时间戳、顺序、id 都不许动');
      expect(t.svc.ids.next('zz'), 'zz_1', reason: '没有凭空造过对象（造对象就会消耗一个 id）');
      expectSameShape(shapeOf(t.w1), w1Before, '预览 · 源');
      expectSameShape(shapeOf(t.w2), w2Before, '预览 · 目标');
      expectSameShape(shapeOf(t.w3), w3Before, '预览 · 其它笔记本');
      expect(t.svc.library.noteCountOf(t.w1), n1Before);
      expect(t.svc.library.noteCountOf(t.w2), n2Before);
      expect(t.svc.library.noteCountOf(t.w3), n3Before);
    });

    test('带一份：源笔记本逐字不变，目标新增节点数严格等于源子树节点数', () {
      final t = scene();
      final OutlineNode src = t.aRoot;
      final int srcNodes = 1 + t.w1.outline.where((OutlineNode n) => n.parentId != null).length;
      // 源子树 = 根 + 第一章 + A 的引用 + 嫁接到这里的 B 的引用 = 4。
      expect(srcNodes, 4);
      final List<String> w1Before = shapeOf(t.w1);
      final int w2Before = t.w2.outline.length;

      final SubtreeCarry c = t.svc.carrySubtreeToNotebook(t.w1.id, src.id, t.w2.id);

      expectSameShape(shapeOf(t.w1), w1Before, '带一份 · 源笔记本');
      expect(t.w2.outline.length - w2Before, srcNodes, reason: '严格相等：没有递归膨胀，也没有把自己再带上一次');
      expect(c.copiedNodes, srcNodes);
      expect(c.nodeIdMap, hasLength(srcNodes));
      expect(srcNodes, kASubtreeTitles.length);
      expect(c.copiedNodes, kASubtreeTitles.length);
      // 新根：新 id、落在目标根层、标题照抄。
      expect(c.root.parentId, isNull);
      expect(c.root.id, isNot(src.id), reason: '节点用新 id，与源节点没有指针关系');
      expect(c.root.title, src.title);
      expect(c.nodeIdMap.containsKey(src.id), isTrue);
      expect(t.w2.nodeById(c.root.id), isNotNull, reason: '返回的新根真的在目标树上，界面能拿它定位');
      // 结构字段照抄：标题链与父子关系一对一。
      final List<String> titles = c.nodeIdMap.keys
          .map((String id) => t.w1.nodeById(id)!.title)
          .toList();
      expect(titles.toSet(), kASubtreeTitles.toSet());
      // 目标缺书必须报出来（这次只加书单是用户的另一件事，不由复制代劳）。
      expect(c.booksNotInTarget, contains(t.a.id), reason: 'A 还不在目标书单里，那些摘录在目标里看不见');
      expect(c.booksNotInTarget, contains(t.b.id));
      expect(c.complete, isFalse);
    });

    test('带一份：摘录一条都没被复制（全库 markups 的数量与 id 都不变）', () {
      final t = scene();
      final List<Markup> before = List<Markup>.of(t.svc.library.markups);
      final String beforeIds = before.map((Markup m) => m.id).join('|');

      t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, t.w2.id);

      expect(t.svc.library.markups, hasLength(before.length), reason: '摘录全库只有一条条，复制节点≠复制摘录');
      expect(t.svc.library.markups.map((Markup m) => m.id).join('|'), beforeIds,
          reason: '连 id 都不许多一个、少一个');
      // 复制出来的节点指向的还是那几条原摘录（markupId 原样照抄）。
      final List<String> copiedMarkupIds = t.w2.outline
          .map((OutlineNode n) => n.markupId)
          .whereType<String>()
          .toList();
      expect(copiedMarkupIds.toSet(), <String>{t.a1.id, t.b2.id});
    });

    test('带一份：再删掉那条摘录，两个笔记本里的对应节点都被清掉', () {
      final t = scene();
      t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, t.w2.id);
      // 复制过来的节点本身**就在目标树上** —— 所以即便 A 还不在目标书单里（内容看不见），
      // 这条摘录在目标里也不是「无从下手」的：既有守卫是「视野里看得见它，或者本笔记本树上
      // 挂着它」，任一成立即可删（removeMarkup 的两条路，缺一不可）。这正是「复制出来的
      // 节点是活的引用」的第一层证据 —— 先钉住这个守卫，再钉删除的连带效果。
      expect(t.svc.library.markupsOf(t.w2).any((Markup m) => m.id == t.a1.id), isFalse,
          reason: 'A 还不在目标书单里：目标在视野上确实看不见这条摘录');
      expect(t.svc.nodeOfMarkup(t.w2.id, t.a1.id), isNotNull,
          reason: '但它确实挂在目标树上 —— 可见 ≠ 被挂，反过来说也一样');
      expect(t.svc.removeMarkup(t.w2.id, t.a1.id), isTrue,
          reason: '树上挂着就算数，不必先等用户把书加进来');

      expect(t.svc.library.markupById(t.a1.id), isNull);
      expect(t.w1.outline.any((OutlineNode n) => n.markupId == t.a1.id), isFalse,
          reason: '源笔记本里的节点跟着清掉');
      expect(t.w2.outline.any((OutlineNode n) => n.markupId == t.a1.id), isFalse,
          reason: '复制过去的那一份照样跟着清掉 —— 两处都是活的引用，不是死副本');
      // 别的摘录不受影响（B 的两条，一处挂在 W1、一处复制到了 W2）。
      expect(t.svc.library.markupById(t.b2.id), isNotNull);
      expect(t.w1.outline.any((OutlineNode n) => n.markupId == t.b2.id), isTrue);
      expect(t.w2.outline.any((OutlineNode n) => n.markupId == t.b2.id), isTrue);
    });

    test('带一份：子树里混着别的书的摘录，复制照样有界、节点数严格相等', () {
      final t = scene();
      // W3 只有 B：把「A 的树 + 嫁接到它下面的 B 的摘录」整杈搬过去。
      final int w3Before = t.w3.outline.length;
      final List<String> w1Before = shapeOf(t.w1);

      final SubtreeCarry c = t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, t.w3.id);

      expect(t.w3.outline.length - w3Before, kASubtreeTitles.length, reason: '嫁接不改变有界性');
      expect(c.copiedNodes, kASubtreeTitles.length);
      expectSameShape(shapeOf(t.w1), w1Before, '嫁接 · 源笔记本');
      // 嫁接来的那条摘录在目标里指向的老家仍是 B（原样照抄，没被改写）。
      final OutlineNode graft = c.nodeIdMap.entries
          .map((e) => t.w3.nodeById(e.value)!)
          .firstWhere((n) => n.title == 'B 的引文');
      expect(graft.markupId, t.b2.id);
      expect(t.svc.library.markupById(graft.markupId!), same(t.b2));
      // 目标缺 A：那些节点在目标里看得见形状、看不见内容，必须报出来。
      expect(c.booksNotInTarget, <String>[t.a.id]);
      expect(c.complete, isFalse);
      // 补齐书单之后它才真的"活"过来（可见性仍然只看书单，不看树）。
      t.svc.addBookToNotebook(t.w3.id, t.a.id);
      final SubtreeCarry c2 = t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, t.w3.id);
      expect(c2.booksNotInTarget, isEmpty);
      expect(c2.complete, isTrue);
    });

    test('带一份：守卫（目标不存在 / 源节点不存在 / 不能复制进自己 / 坏数据成环收敛）', () {
      final t = scene();
      expect(() => t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, 'nb_不存在'),
          throwsA(isA<StateError>()));
      expect(() => t.svc.carrySubtreeToNotebook('nb_不存在', t.aRoot.id, t.w2.id),
          throwsA(isA<StateError>()));
      expect(() => t.svc.carrySubtreeToNotebook(t.w1.id, 'nd_不存在', t.w2.id),
          throwsA(isA<StateError>()));
      expect(() => t.svc.carrySubtreeToNotebook(t.w1.id, t.aRoot.id, t.w1.id),
          throwsA(isA<StateError>()),
          reason: '把一棵树复制进它自己=白复制一份，直接拦下');

      // 坏数据（手改过的老文件）：自环与互环都不许让遍历挂死、不许重复计数。
      final Notebook bad = t.svc.addNotebook('坏数据', bookIds: <String>[t.b.id]);
      bad.outline.add(OutlineNode(
          id: 'nd_self', order: 1.0, title: '自环', parentId: 'nd_self', markupId: t.b1.id));
      bad.outline.add(OutlineNode(
          id: 'nd_p', order: 2.0, title: '甲', parentId: 'nd_q', markupId: t.b1.id));
      bad.outline.add(OutlineNode(id: 'nd_q', order: 3.0, title: '乙', parentId: 'nd_p'));

      final SubtreeCarry selfLoop =
          t.svc.carrySubtreeToNotebook(bad.id, 'nd_self', t.w2.id);
      expect(selfLoop.copiedNodes, 1, reason: '自己当自己的爹：visited 挡住第二次入栈');
      expect(selfLoop.root.parentId, isNull, reason: '新树的根落在目标根层');

      final SubtreeCarry ring = t.svc.carrySubtreeToNotebook(bad.id, 'nd_p', t.w2.id);
      expect(ring.copiedNodes, 2, reason: '甲→乙→甲：收敛，且不多不少');
      // 新树里没有指向源树 id 的父指针：坏数据不许漏进目标树。
      final Set<String> srcIds = bad.outline.map((OutlineNode n) => n.id).toSet();
      expect(ring.nodeIdMap.keys.any((String id) => ring.nodeIdMap.values.contains(id)), isFalse,
          reason: '新旧 id 不许撞在同一个 id 空间里');
      for (final OutlineNode n in t.w2.outline) {
        expect(srcIds.contains(n.parentId), isFalse,
          reason: '目标树上的父指针必须指着目标树里的新 id，不许指向源树');
      }
    });
  });
}
