/// 验证「树形快照」是否可行：一棵树的形状存成不可变快照后有多大、能不能跨本共享。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/tree_snapshot_probe.dart
///
/// 背景：用户问「一本书在多个笔记本里，笔记树信息怎么保持不变」。
/// 这条探针回答两个具体问题：
///   1. 把树形抽成一份独立快照，体积多大（决定它能不能被多个笔记本共享）？
///   2. 同一份快照被两个笔记本引用时，改其中一个会不会影响另一个？
library;

import 'dart:convert';
import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 68);
  print(s);
  print('=' * 68);
}

void main() {
  // ── 造一棵现实的树：A 书的两章，各带摘录 ──
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book a = svc.importBook(fileName: 'A.pdf', pageCount: 300, sizeBytes: 1);
  final Notebook w1 = svc.addNotebook('主题阅读', bookIds: <String>[a.id]);

  for (int ch = 1; ch <= 2; ch++) {
    final OutlineNode root = svc.addOutlineNode(w1.id, title: '第' + ch.toString() + '章');
    for (int i = 1; i <= 5; i++) {
      svc.addTextExcerpt(
        notebookId: w1.id, bookId: a.id, page: ch * 10 + i,
        text: '第' + ch.toString() + '章第' + i.toString() + '条',
        rects: <Rect4>[Rect4(10, 20, 80, 12)], parentId: root.id,
      );
    }
  }

  title('① 现有形状：树形挂在笔记本里');
  print('  W1 的节点数：' + w1.outline.length.toString());
  print('  这些节点属于 W1 —— 换个笔记本打开同一本书，就没有它们了。');
  print('  这正是用户说的「一本书在多个笔记本里，树信息保不住」。');

  // ── 把 W1 的树形抽成一份「纯结构快照」 ──
  title('② 抽成纯结构快照（只留形状，不留 id 与归属）');
  final List<Map<String, dynamic>> snapshot = <Map<String, dynamic>>[];
  String? walk(String? parentId, int depth, int order) {
    for (final OutlineNode n in w1.childrenOf(parentId)) {
      snapshot.add(<String, dynamic>{
        'title': n.title,
        'depth': depth,
        'order': order,
        'markupId': n.markupId,   // 指向笔记；笔记是书级的，跨本共享
      });
      walk(n.id, depth + 1, 0);
    }
    return null;
  }

  walk(null, 0, 0);
  final String snapJson = jsonEncode(snapshot);
  print('  快照条目数：' + snapshot.length.toString());
  print('  快照 JSON：' + snapJson.length.toString() + ' 字符（' + (snapJson.length / 1024).toStringAsFixed(2) + ' KB）');
  print('  平均每条：' + (snapJson.length ~/ snapshot.length).toString() + ' 字符');
  print('');
  print('  → 这份快照**不含任何 id、不含笔记本**，只描述形状。');
  print('    因为 markups 本身是书级的（全库一份），快照只需要记住「谁挂在谁下面」。');

  // ── 两个笔记本共享同一份快照 ──
  title('③ 两个笔记本引用同一份快照：改一个会不会串到另一个？');
  final Notebook w2 = svc.addNotebook('第二个本子', bookIds: <String>[a.id]);
  // 用快照重建 W2 的树（模拟「两个本子用同一份树形定义」）
  final Map<int, String> depthToId = <int, String>{};
  for (final Map<String, dynamic> e in snapshot) {
    final int depth = e['depth'] as int;
    final OutlineNode n = svc.addOutlineNode(
      w2.id,
      title: e['title'] as String,
      parentId: depth == 0 ? null : depthToId[depth - 1],
    );
    depthToId[depth] = n.id;
  }
  print('  W2 按同一份快照重建后节点数：' + w2.outline.length.toString());
  print('  W1 节点数仍是：' + w1.outline.length.toString());

  // 改 W2 一个标题，看 W1 会不会变
  final OutlineNode w2First = w2.childrenOf(null).first;
  final String w1FirstTitle = w1.childrenOf(null).first.title;
  w2First.title = w2First.title + '（改过）';
  print('');
  print('  把 W2 第一个节点改名后：');
  print('    W2 第一个节点：' + w2.childrenOf(null).first.title);
  print('    W1 第一个节点：' + w1.childrenOf(null).first.title);
  print('    W1 受影响了吗？' + (w1.childrenOf(null).first.title == w1FirstTitle ? '没有 ✔（各自独立）' : '变了 ✘'));

  title('④ 关键结论：快照是「形状」，不是「对象」');
  print('  · 快照能被多个笔记本共享（它是纯数据，几百字节到几 KB）');
  print('  · 但重建出来的节点是两个独立对象 —— 改一个不会串另一个');
  print('  · 所以「保持树形一致」不是靠共享对象，而是靠：');
  print('      (a) 共享同一份快照定义 → 初始形状一致');
  print('      (b) 编辑时各自改自己的 → 之后可以分叉（这可能是想要的，也可能不是）');
  print('');
  print('  → 若要「永远一致」，就得让节点活在快照里（单一真相），');
  print('    笔记本只「引用」快照上的节点 —— 这是另一种模型，代价见设计文档。');
  print('');
  print('  实测体积参考：' + snapshot.length.toString() + ' 个节点的快照约 ' + (snapJson.length / 1024).toStringAsFixed(1) + ' KB');
  print('  一本 300 页的书若有 200 个节点，快照约 ' + (200 * (snapJson.length ~/ snapshot.length) / 1024).toStringAsFixed(1) + ' KB（估算，线性外推）');
  print('');
}