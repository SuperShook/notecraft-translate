/// 引用图：**反查**（这条摘录被哪些地方引用过）、**删除前的影响预览**与**防环**。
///
/// 守的是四件事：
///
///   1) 反查是**跨笔记本**的，而且每条引用都带得出「笔记本 → 书 → 树路径」。
///      [LibraryService.nodesOfMarkup] 只在一个笔记本里找，答不了用户的原问题
///      「我翻阅书籍时疑惑于我把这个笔记加到哪里了」—— 同一条摘录在含这本书的
///      每个笔记本里都看得见、都可能各挂各的节点。
///   2) 预览是**纯查询**：调用它们不改库、不刷时间戳、不造对象。
///      「先动了再问用户要不要动」的预览比没有预览更坏 —— 它连可撤销性都赔进去了。
///      这里用整库 JSON 快照逐字比对钉住这一点。
///   3) 预览的分类计数与「原生 vs 引用」二分正确 —— 界面靠它决定弹窗分几栏、
///      以及要不要拦人。
///   4) 老文件里的坏数据（父子成环）不能让遍历挂死，也不能被静默抹平成一条
///      看起来正常的路径。这是本文件里唯一一处「造坏数据」的地方，理由见各条
///      reason。
///
/// 关于「笔记引用笔记」：**本仓没有这种关系，所以没有为它建模型。** 现有的引用只有
/// 一种 —— 「大纲节点 → 摘录」（[OutlineNode.markupId]）；[BookLink] 是书内页与页
/// 之间的超链接（见 link.dart），`LinkTargetKind.notebookElement` 只是留给将来
/// 「链接指向笔记本元素」的口子，当前没有任何写入点（addLink 只被用来建页链接）。
/// 按 YAGNI 不凭空造引用模型，改为把防环保证做进上面两条遍历里，并用成环测试证明。
///
/// 反查与预览一律**现算**，不落索引表：索引表要跟 [LibraryCodec.encode] 一起存、
/// 要在五处增删路径上同步，还会在老文件里留下「表里说挂了两处、树上只剩一处」
/// 这种两份真相 —— 与 [Library.noteCountOf] 现算的理由同源。
library;

import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 整库快照：预览「无副作用」这条承诺靠它逐字比对。
String snapshotOf(Library lib) => jsonEncode(LibraryCodec.encode(lib));

/// 基础场景：A、B 两本书；「主题阅读」只含 A，「别处」含 A 与 B。
({LibraryService svc, Book a, Book b, Notebook home, Notebook away}) scene() {
  final LibraryService svc = LibraryService(Library());
  final Book a = svc.importBook(fileName: 'A 的书.pdf', pageCount: 100);
  final Book b = svc.importBook(fileName: 'B 的书.pdf', pageCount: 80);
  final Notebook home = svc.addNotebook('主题阅读', bookIds: <String>[a.id]);
  final Notebook away = svc.addNotebook('别处', bookIds: <String>[a.id, b.id]);
  return (svc: svc, a: a, b: b, home: home, away: away);
}

void main() {
  group('引用反查：这条摘录被哪些地方引用过', () {
    test('跨笔记本收全，每条带上「笔记本 → 书 → 树路径」', () {
      final t = scene();
      final r = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.a.id, page: 3, text: '一句原话', rects: const <Rect4>[]);

      // 别处：addTextExcerpt 自动挂的那处 + 手动再挂一处（同一条摘录挂两处是常态）
      final aRoot = t.svc.addOutlineNode(t.away.id, title: '《A 的书》');
      t.away.outline.add(OutlineNode(
          id: 'nd_away_ref', parentId: aRoot.id, order: 1.0, title: '我的读法', markupId: r.markup.id));
      // 主题阅读：第一章 > 第一节 > 引文（路径要有多层才算数）
      final c1 = t.svc.addOutlineNode(t.home.id, title: '第一章');
      final s1 = t.svc.addOutlineNode(t.home.id, title: '第一节', parentId: c1.id);
      t.home.outline.add(OutlineNode(
          id: 'nd_home_ref', parentId: s1.id, order: 1.0, title: 'A 的引文', markupId: r.markup.id));
      // 局外本：一本书都没有，却也从别处借来挂了一处 —— 反查必须能找到它，
      // 因为「这本书在不在这个笔记本的书单里」跟「这条摘录被谁挂着」是两回事。
      final out = t.svc.addNotebook('局外本');
      out.outline.add(OutlineNode(
          id: 'nd_out_ref', order: 1.0, title: '从别处借来的引文', markupId: r.markup.id));

      final List<MarkupRef> refs = t.svc.library.referrersOf(r.markup.id);

      expect(refs, hasLength(4), reason: '三个笔记本里的四处引用一处都不许漏');
      expect(
        refs.map((MarkupRef x) => x.notebookName + '|' + x.path.join('>')).toSet(),
        <String>{
          '别处|一句原话', // addTextExcerpt 自动挂的根节点，标题就是摘录原文
          '别处|《A 的书》>我的读法',
          '主题阅读|第一章>第一节>A 的引文',
          '局外本|从别处借来的引文',
        },
        reason: '路径是「从根到该节点」的标题链，界面直接拿它画面包屑',
      );
      expect(refs.every((MarkupRef x) => x.bookId == t.a.id), isTrue,
          reason: '顺带报出老家是哪本书');
      expect(refs.every((MarkupRef x) => x.pathHasCycle), isFalse);
      expect(refs.every((MarkupRef x) => x.totalInNotebook > 0), isTrue);

      // 局外本里那一处是「外链」：书还活着，只是不在这个笔记本里。
      // 反查答的是「谁挂着我」，不筛状态 —— 界面上它是灰色外链，但确实是一处引用。
      final OutlineNode borrowed = out.nodeById('nd_out_ref')!;
      expect(t.svc.library.noteStateOf(out, borrowed), NoteState.externalRef);
    });

    test('同一个笔记本里挂多处时全收；上限只截清单、不截真数', () {
      final t = scene();
      final r = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: t.a.id, page: 1, text: '原话', rects: const <Rect4>[]);
      for (int i = 1; i <= 3; i++) {
        t.home.outline.add(OutlineNode(
            id: 'nd_dup_$i', order: 10.0 + i, title: '第 $i 处引用', markupId: r.markup.id));
      }

      final List<MarkupRef> all = t.svc.library.referrersOf(r.markup.id);
      final List<MarkupRef> homeAll =
          all.where((MarkupRef x) => x.notebookId == t.home.id).toList();
      expect(homeAll, hasLength(4), reason: '自动挂的那处 + 手挂的三处');
      expect(homeAll.every((MarkupRef x) => x.totalInNotebook == 4), isTrue);

      final List<MarkupRef> capped =
          t.svc.library.referrersOf(r.markup.id, maxNodesPerNotebook: 2);
      final List<MarkupRef> homeCapped =
          capped.where((MarkupRef x) => x.notebookId == t.home.id).toList();
      expect(homeCapped, hasLength(2), reason: '上限是防爆（防止清单炸成一万条），不是分页');
      expect(homeCapped.every((MarkupRef x) => x.truncated), isTrue);
      expect(homeCapped.first.totalInNotebook, 4, reason: '截的是清单，真数照样给');
    });

    test('路径成环时收敛并报环（互环与自环）', () {
      final t = scene();
      final r = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: t.a.id, page: 1, text: '原话', rects: const <Rect4>[]);

      // 坏数据：手改过的 / 半截写入的老文件都可能这样。正经代码建不出这种形状，
      // 所以这里直接往 outline 里塞 —— 读进来的文件不能信。
      final nb = t.svc.addNotebook('坏数据');
      nb.outline.add(OutlineNode(
          id: 'nd_cycle_a',
          order: 1.0,
          title: '甲',
          parentId: 'nd_cycle_b',
          markupId: r.markup.id));
      nb.outline.add(OutlineNode(id: 'nd_cycle_b', order: 2.0, title: '乙', parentId: 'nd_cycle_a'));
      nb.outline.add(OutlineNode(
          id: 'nd_self', order: 3.0, title: '自环', parentId: 'nd_self', markupId: r.markup.id));

      final List<MarkupRef> refs = t.svc.library
          .referrersOf(r.markup.id)
          .where((MarkupRef x) => x.notebookId == nb.id)
          .toList();

      expect(refs, hasLength(2), reason: '环既不能让反查挂死，也不能让它漏掉或重复');
      final MarkupRef mutual = refs.firstWhere((MarkupRef x) => x.node.id == 'nd_cycle_a');
      expect(mutual.path, <String>['乙', '甲'], reason: '宁可从根少画一节，也不能没有尽头');
      expect(mutual.pathCycleFromId, 'nd_cycle_a',
          reason: '把「绕回自己」这件事照实报出来，界面才能标一句「父链有环」');
      final MarkupRef self = refs.firstWhere((MarkupRef x) => x.node.id == 'nd_self');
      expect(self.path, <String>['自环']);
      expect(self.pathCycleFromId, 'nd_self');
    });
  });

  group('删除前的影响预览：分类计数与原生/引用二分', () {
    test('删笔记本：原生与引用分两栏，留在库里与成无主各几条', () {
      final t = scene();
      // A 的摘录：老家（书）就在本子里 —— 原生
      final rA = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.a.id, page: 1, text: 'A 的原话', rects: const <Rect4>[]);
      // B 的摘录：老家不在本子里 —— 这里只有引用
      final rB = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.b.id, page: 2, text: 'B 的原话', rects: const <Rect4>[]);
      // 笔记本级草稿：不看任何书，只属于这个笔记本 —— 原生
      t.svc.library.markups.add(Markup(
          id: 'mk_nb_level',
          notebookId: t.home.id,
          page: 0,
          kind: MarkupKind.highlight,
          text: '自己的草稿'));
      // 失落笔记：书被删了，但它的 id 特意留在 bookIds 里 —— 仍是这个笔记本的内容
      final Book c = t.svc.importBook(fileName: 'C 的书.pdf', pageCount: 10);
      t.svc.addBookToNotebook(t.home.id, c.id);
      final rC = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: c.id, page: 1, text: 'C 的原话', rects: const <Rect4>[]);
      t.svc.removeBook(c.id);

      final OutlineNode root = t.svc.addOutlineNode(t.home.id, title: '主题');
      t.home.outline.add(OutlineNode(
          id: 'nd_a', parentId: root.id, order: 1.0, title: 'A 的引文', markupId: rA.markup.id));
      t.home.outline.add(OutlineNode(
          id: 'nd_b', parentId: root.id, order: 2.0, title: 'B 的引文', markupId: rB.markup.id));
      t.home.outline.add(OutlineNode(
          id: 'nd_draft', parentId: root.id, order: 3.0, title: '草稿', markupId: 'mk_nb_level'));
      t.home.outline.add(OutlineNode(
          id: 'nd_lost', parentId: root.id, order: 4.0, title: 'C 的引文', markupId: rC.markup.id));

      final DeletionPreview p = t.svc.previewRemoveNotebook(t.home.id);

      expect(p.exists, isTrue);
      expect(p.countOf('nativeNotes'), 3, reason: 'A 的摘录 + 自己的草稿 + C 的失落笔记');
      expect(p.countOf('referenceNotes'), 1, reason: 'B 的摘录老家不在这里，只有引用');
      expect(p.countOf('orphanNotes'), 0, reason: '笔记本级那条在树上挂着，不属于「本来就不展示」那批');
      expect(p.countOf('unreachableNotes'), 1, reason: '但删掉这本之后它同样不再有窗口看得见');
      expect(p.countOf('notesKeptInLibrary'), 4, reason: '一条笔记都不删');
      expect(p.countOf('notesDeleted'), 0);
      expect(p.countOf('otherNotebookNodesPurged'), 0, reason: '这个计数只属于删节点那条路');
      expect(p.countOf('otherNotebookNodes'), 2, reason: '别处还挂着 A、B 各一处，别人的树没被动');

      expect(p.referencedItems.single.markupId, rB.markup.id);
      expect(p.referencedItems.single.reason, contains('本体在外部'));
      expect(p.homeItems, hasLength(3), reason: '原生那一栏三条：A、草稿、C');
      expect(p.homeItems.map((DeletionImpactItem i) => i.markupId).toSet(),
          <String>{rA.markup.id, 'mk_nb_level', rC.markup.id});
    });

    test('删笔记本：笔记本级笔记无节点时算「成无主」，不是原生', () {
      final t = scene();
      t.svc.library.markups.add(Markup(
          id: 'mk_orphan',
          notebookId: t.home.id,
          page: 0,
          kind: MarkupKind.highlight,
          text: '哪棵树都没挂'));

      final DeletionPreview p = t.svc.previewRemoveNotebook(t.home.id);

      expect(p.countOf('mountedNotes'), 0);
      expect(p.countOf('orphanNotes'), 1, reason: '删掉这本之后没有窗口看得见它 —— 界面必须警告');
      expect(p.sample.single.nodeId, '', reason: '无主笔记哪棵树都不在');
      expect(p.sample.single.original, isTrue, reason: '它本来就是自己的字');
    });

    test('删节点：只拆枝桠 vs 连笔记一起删，两条路各报什么', () {
      final t = scene();
      // 摘录在别处建，本子里只挂一处引用 —— 正是豆包第 228-230 行那个
      // 「删引用 vs 删本体」的场景。
      final rB = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.b.id, page: 2, text: 'B 的原话', rects: const <Rect4>[]);
      final OutlineNode branchRoot = t.svc.addOutlineNode(t.home.id, title: 'B 的引用枝');
      t.home.outline.add(OutlineNode(
          id: 'nd_b_home',
          parentId: branchRoot.id,
          order: 1.0,
          title: '引用',
          markupId: rB.markup.id));
      t.svc.addOutlineNode(t.home.id, title: '子标题', parentId: 'nd_b_home');

      final NodeRemovalPreview p = t.svc.previewRemoveOutlineNode(t.home.id, branchRoot.id);

      expect(p.exists, isTrue);
      expect(p.branch.countOf('branchNodes'), 3, reason: '自己 + 引用节点 + 它的纯标题子节点');
      expect(p.branch.countOf('branchNotes'), 1);
      expect(p.branch.countOf('notesDeleted'), 0, reason: '默认那条路一条笔记都不删');
      expect(p.branch.countOf('otherRefNodes'), 1, reason: '别处那处自动引用还在');
      expect(p.branch.countOf('referenceNotes'), 1, reason: '拆的是引用，不是本体');
      expect(p.branch.sample.single.markupId, rB.markup.id);
      expect(p.branch.sample.single.reason, contains('只拆掉这一处枝桠'));

      expect(p.purge.countOf('purgedNotes'), 1);
      expect(p.purge.countOf('purgedNodesTotal'), 2,
          reason: '全库那条摘录连同所有指向它的节点一起清（本子一处 + 别处一处）');
      expect(p.purge.countOf('otherNotebookNodesPurged'), 1,
          reason: '界面要靠这个数警告：这一下会动到别的笔记本');
      expect(p.purge.countOf('referenceNotesPurged'), 1);
      expect(p.purge.countOf('nativeNotesPurged'), 0);
      expect(p.purge.sample.single.reason, contains('全库'));
    });

    test('删书（软删除）：笔记一条不删，报出会变失落几条、几个节点', () {
      final t = scene();
      final r1 = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: t.a.id, page: 1, text: '一', rects: const <Rect4>[]);
      final r2 = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.a.id, page: 2, text: '二', rects: const <Rect4>[]);

      final DeletionPreview p = t.svc.previewRemoveBook(t.a.id);

      expect(p.exists, isTrue);
      expect(p.countOf('notesBecomeLost'), 2, reason: '这本书的摘录会全部变灰');
      expect(p.countOf('notesDeleted'), 0, reason: '软删除：行与书名留着，笔记一条不丢');
      expect(p.countOf('nodesAffected'), 2, reason: '两个笔记本里各有一处枝桠会失去可跳转');
      expect(p.countOf('notebooksAffected'), 2);
      expect(p.sample, hasLength(2), reason: '两个笔记本里各一处枝桠会变灰，清单两行');
      expect(p.sample.map((DeletionImpactItem i) => i.markupId).toSet(),
          <String>{r1.markup.id, r2.markup.id},
          reason: '清单一行讲一个**节点**（哪个笔记本的哪条枝桠会变灰），不是按笔记去重');
      expect(p.sample.first.reason, contains('失落笔记'));
      expect(p.sampleTruncated, isFalse);

      expect(t.svc.previewRemoveBook('bk_不存在').exists, isFalse,
          reason: '预览不许假装删得掉一个不存在的东西');
      expect(t.svc.previewRemoveNotebook('nb_不存在').exists, isFalse);
      expect(t.svc.previewRemoveOutlineNode(t.home.id, 'nd_不存在').exists, isFalse);
    });

    test('清单超过上限时截清单、保真数', () {
      final t = scene();
      // 造 kPreviewSampleLimit + 5 条**不同的**摘录，各挂一处：清单是按「摘录」
      // 列一行的，所以要让条数真的过上限。
      for (int i = 0; i < kPreviewSampleLimit + 5; i++) {
        final r = t.svc.addTextExcerpt(
            notebookId: t.home.id,
            bookId: t.a.id,
            page: i + 1,
            text: '第 $i 条原话',
            rects: const <Rect4>[]);
        t.home.outline.add(OutlineNode(
            id: 'nd_many_$i', order: 100.0 + i, title: '第 $i 处', markupId: r.markup.id));
      }

      final DeletionPreview p = t.svc.previewRemoveNotebook(t.home.id);

      expect(p.sample, hasLength(kPreviewSampleLimit), reason: '一万条全展开既画不动也没用');
      expect(p.sampleTruncated, isTrue);
      expect(p.countOf('mountedNotes'), kPreviewSampleLimit + 5);
      expect(p.total, kPreviewSampleLimit + 5, reason: '真数不受清单上限截断');
    });
  });

  group('删除预览是纯查询', () {
    test('三个预览入口跑完，整库 JSON 快照逐字不变', () {
      final t = scene();
      final rA = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: t.a.id, page: 1, text: 'A 的原话', rects: const <Rect4>[]);
      final rB = t.svc.addTextExcerpt(
          notebookId: t.away.id, bookId: t.b.id, page: 2, text: 'B 的原话', rects: const <Rect4>[]);
      t.svc.library.markups.add(Markup(
          id: 'mk_draft', notebookId: t.home.id, page: 0, kind: MarkupKind.highlight, text: '草稿'));
      // 坏数据也塞一份：预览碰上坏数据同样不许写库（连「顺手修一修」都不行，
      // 修了就是替用户改了老文件）。
      t.home.outline.add(OutlineNode(
          id: 'nd_dangling', order: 9.0, title: '悬空', markupId: 'mk_不存在'));
      t.home.outline.add(OutlineNode(
          id: 'nd_cycle', order: 10.0, title: '环', parentId: 'nd_cycle', markupId: rA.markup.id));
      t.away.outline.add(OutlineNode(
          id: 'nd_share', order: 9.0, title: '同一条', markupId: rB.markup.id));

      final String before = snapshotOf(t.svc.library);

      t.svc.library.referrersOf(rA.markup.id);
      t.svc.library.referrersOf('mk_不存在');
      t.svc.previewRemoveBook(t.a.id);
      t.svc.previewRemoveNotebook(t.home.id);
      t.svc.previewRemoveOutlineNode(t.home.id, 'nd_cycle');
      t.svc.previewRemoveOutlineNode(t.home.id, 'nd_dangling');
      // 不存在的目标也一样：预览不该为了「看起来完整」而补点什么进去
      t.svc.previewRemoveBook('bk_不存在');
      t.svc.previewRemoveNotebook('nb_不存在');
      t.svc.previewRemoveOutlineNode(t.home.id, 'nd_不存在');

      expect(snapshotOf(t.svc.library), before,
          reason: '预览只读：连时间戳、顺序、id 都不许动 —— 否则弹窗里看到的数字可能已经不是它算的那个');
      expect(t.svc.ids.next('zz'), 'zz_1',
          reason: '没有凭空造过对象（造对象就会消耗一个 id）');
    });

    test('删节点的子树遍历在坏数据上收敛：自环与互环都不漏不重', () {
      final t = scene();
      final r = t.svc.addTextExcerpt(
          notebookId: t.home.id, bookId: t.a.id, page: 1, text: '原话', rects: const <Rect4>[]);

      final nb = t.svc.addNotebook('坏数据');
      // 自环：自己当自己的爹 —— childrenOf 会把自己又交出来一次
      nb.outline.add(OutlineNode(
          id: 'nd_x', order: 1.0, title: 'X', parentId: 'nd_x', markupId: r.markup.id));
      // 互环：甲 → 乙 → 甲
      nb.outline.add(OutlineNode(
          id: 'nd_p', order: 2.0, title: '甲', parentId: 'nd_q', markupId: r.markup.id));
      nb.outline.add(OutlineNode(id: 'nd_q', order: 3.0, title: '乙', parentId: 'nd_p'));

      final NodeRemovalPreview self = t.svc.previewRemoveOutlineNode(nb.id, 'nd_x');
      expect(self.branch.countOf('branchNodes'), 1, reason: 'seen 集合挡住自环第二次入栈');
      expect(self.purge.countOf('purgedNodesTotal'), 3,
          reason: '全库三处指向它：主题阅读里自动挂的那处 + 自环节点 + 互环里的甲');

      final NodeRemovalPreview mutual = t.svc.previewRemoveOutlineNode(nb.id, 'nd_p');
      expect(mutual.branch.countOf('branchNodes'), 2, reason: '互环的两个节点各算一次，不重复计数');

      // 环上的节点同样能被反查收到，并且路径会报环（同一条保证，两处入口）
      final MarkupRef ref = t.svc.library
          .referrersOf(r.markup.id)
          .firstWhere((MarkupRef x) => x.node.id == 'nd_x');
      expect(ref.pathHasCycle, isTrue);
      expect(ref.path, <String>['X']);
    });
  });
}
