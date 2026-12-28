/// 探针：验证「不在这本书里的笔记变灰、但仍显示且可展开子项」这个规则
/// 会不会带来具体的不良后果。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/gray_children_probe.dart
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void say(String s) => print('  ' + s);

void main() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book a = svc.importBook(fileName: 'A.pdf', pageCount: 300, sizeBytes: 1);
  final Book b = svc.importBook(fileName: 'B.pdf', pageCount: 200, sizeBytes: 2);
  final Notebook w1 = svc.addNotebook('主题阅读', bookIds: <String>[a.id, b.id]);

  // 造一棵「灰节点下面挂着活节点」的树：
  //   [B 的摘录]  ← 移走 B 之后变灰
  //     └ [A 的摘录]  ← 活着
  //     └ [A 的子子摘录] ← 活着
  final OutlineNode bNode = svc.addTextExcerpt(
    notebookId: w1.id, bookId: b.id, page: 1, text: 'B 的摘录', rects: const <Rect4>[],
  ).node;
  final OutlineNode aChild = svc.addTextExcerpt(
    notebookId: w1.id, bookId: a.id, page: 2, text: 'A 的摘录（挂在 B 下面）',
    rects: const <Rect4>[], parentId: bNode.id,
  ).node;
  svc.addTextExcerpt(
    notebookId: w1.id, bookId: a.id, page: 3, text: 'A 的更深一层',
    rects: const <Rect4>[], parentId: aChild.id,
  ).node;

  title('① 初始：B 还在本子里，全部正常');
  for (final OutlineNode n in w1.outline) {
    say(n.title.padRight(28) + ' → ' + lib.noteStateOf(w1, n).name);
  }
  say('树节点数：' + w1.outline.length.toString());

  title('② 把 B 移出本子：B 的节点变灰，但它下面的 A 节点还是活的');
  svc.removeBookFromNotebook(w1.id, b.id);
  for (final OutlineNode n in w1.outline) {
    say(n.title.padRight(28) + ' → ' + lib.noteStateOf(w1, n).name);
  }
  say('');
  say('关键：树形状完全没变（' + w1.outline.length.toString() + ' 个节点），');
  say('      灰节点下面的活节点仍然在、仍然能跳转 —— 这就是你提的规则。');
  say('      A 的摘录还能打开吗？' + (lib.canOpenMarkup(lib.markupById(aChild.markupId!)!) ? '能 ✔' : '不能 ✘'));
  say('      B 的摘录还能打开吗？' + (lib.canOpenMarkup(lib.markupById(bNode.markupId!)!) ? '能 ← 注意：灰 ≠ 不可跳转' : '不能'));
  say('      （canOpenMarkup 只判「书还在库里且未失落」，不判「书在不在这本子」）');

  title('③ ★ 后果验证：删掉这个灰节点，它下面的活节点会怎样？');
  final NodeRemovalPreview pv = svc.previewRemoveOutlineNode(w1.id, bNode.id);
  say('进删除前的预览（这是现成能力）：');
  say('  只拆枝桠：会波及 ' + pv.branch.countOf('branchNodes').toString() + ' 个节点');
  say('  连笔记删：会删掉 ' + pv.purge.countOf('purgedNotes').toString() + ' 条笔记');
  say('  其它笔记本里被引用的节点：' + pv.branch.countOf('otherRefNodes').toString() + ' 个');
  print('');
  final int markupsBefore = lib.markups.length;
  svc.removeOutlineNode(w1.id, bNode.id);  // 默认只拆枝桠，不删笔记
  say('执行「只拆枝桠」删除后：');
  say('  树节点数：' + w1.outline.length.toString() + '（原来 3 个）');
  say('  全库笔记条数：' + lib.markups.length.toString() + '（原来是 ' + markupsBefore.toString() + '）');
  say('  A 的摘录还在库里吗？' + (lib.markupById(aChild.markupId!) != null ? '在 ✔' : '没了 ✘'));
  say('  A 的摘录还在树上吗？' + (w1.nodeById(aChild.id) != null ? '在' : '不在（树位置被一起带走了）'));
  say('  → 笔记本体 3 条全在库里，丢的是「挂在树上的位置」。');
  print('');
  say('→ 这就是**你那条规则的真正后果**：');
  say('  删一个灰节点，会把挂在它下面的**活节点的树位置一起带走**。');
  say('  笔记本身一条没丢（3 条全在库），丢的是那 2 条活笔记的**树位置**。');
  say('  但用户会看到「我删了一个灰色的东西，怎么这边两条笔记不见了」。');
  print('');
  say('  这不是模型缺陷，是**删除操作的作用范围**需要讲清楚。');
  say('  好消息：预览里已经有数字（branchNodes = 3），界面照做就能提前告知。');

  title('④ 结论与建议');
  say('你提的规则（灰节点仍显示、仍可展开子项）**可行**，数据层已支持：');
  say('  · 四态判定区分灰与不灰（externalRef vs live）');
  say('  · canOpenMarkup 区分能不能跳转');
  say('  · 子树遍历与预览都不受「灰」影响');
  print('');
  say('但必须配一条界面规则，否则会出「删灰的、带走活的」这种误伤：');
  say('  **删一个灰节点前，若它下面还有活节点，必须显式告知**');
  say('  （数字已经在 previewRemoveOutlineNode 里，界面直接用即可）。');
  print('');
  say('另外建议：灰节点的子项默认**折叠**，由用户主动展开。');
  say('理由：折叠是视图状态（不影响结构），而且能避免「一屏全是灰的还展开着」的视觉噪音。');
  print('');
}