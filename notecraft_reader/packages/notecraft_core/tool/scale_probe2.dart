/// 大规模性能探针 v2：修正第一版，定位真实瓶颈。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/scale_probe2.dart
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void main() {
  title('① 批量建节点的成本（这是回归守卫）');
  print('  做法：只建标题节点，不挂摘录，单独量「算 order」的代价。');
  print('  历史：修 _nextOrder 之前，4000 节点要 581 ms（145 us/个），20000 要 18 秒。');
  for (final int n in <int>[500, 1000, 2000, 4000]) {
    final Library lib = Library();
    final LibraryService svc = LibraryService(lib);
    final Notebook nb = svc.addNotebook('n');
    final Stopwatch sw = Stopwatch()..start();
    for (int i = 0; i < n; i++) {
      svc.addOutlineNode(nb.id, title: 't' + i.toString());
    }
    sw.stop();
    final double per = sw.elapsedMicroseconds / n;
    print('    ' + n.toString().padLeft(5) + ' 个节点：' +
        sw.elapsedMilliseconds.toString().padLeft(5) + ' ms  (' +
        per.toStringAsFixed(1) + ' us/个)');
  }
  print('');
  print('  -> 判据：每节点耗时若**随规模明显上升**，说明退回了 O(n^2)，要查 _nextOrder。');
  print('     修复后应稳定在个位数 us/个（实测 4000 节点约 2.7 us/个；修复前是 145 us/个）。');

  title('② 只查不建：读取成本（这才是界面真正承受的）');
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'b.pdf', pageCount: 400, sizeBytes: 1);
  final Notebook nb = svc.addNotebook('n', bookIds: <String>[book.id]);
  for (int i = 0; i < 20000; i++) {
    lib.markups.add(Markup(
      id: 'mk_' + i.toString(),
      bookId: book.id,
      page: i % 400,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      start: i * 7,
      length: 8,
      comment: i % 7 == 0 ? '有批注 ' + i.toString() : null,
    ));
  }
  print('  库里已放 ' + lib.markups.length.toString() + ' 条笔记（相当于已从磁盘加载）');

  final Stopwatch t1 = Stopwatch()..start();
  final int all = lib.markupsOf(nb).length;
  t1.stop();
  print('    全量遍历一次：' + t1.elapsedMicroseconds.toString() + ' us（' + all.toString() + ' 条）');

  final Stopwatch t2 = Stopwatch()..start();
  int hits = 0;
  for (int k = 0; k < 50; k++) {
    hits = lib.markupsOf(nb).where((Markup m) => m.page == 137).length;
  }
  t2.stop();
  print('    只取第 137 页（' + hits.toString() + ' 条），50 次平均：' +
      (t2.elapsedMicroseconds ~/ 50).toString() + ' us');

  final Stopwatch t3 = Stopwatch()..start();
  final int withNote = lib.markupsOf(nb).where((Markup m) => (m.comment ?? '').isNotEmpty).length;
  t3.stop();
  print('    只取有批注的（' + withNote.toString() + ' 条）：' + t3.elapsedMicroseconds.toString() + ' us');

  final Stopwatch t4 = Stopwatch()..start();
  final Map<int, int> byPage = <int, int>{};
  for (final Markup m in lib.markupsOf(nb)) {
    byPage[m.page] = (byPage[m.page] ?? 0) + 1;
  }
  t4.stop();
  print('    按页建一次表（可复用）：' + t4.elapsedMicroseconds.toString() + ' us');
  final Stopwatch t5 = Stopwatch()..start();
  for (int k = 0; k < 50; k++) {
    if ((byPage[k] ?? -1) < -1) print('x');
  }
  t5.stop();
  print('    建表后查 50 页：' + t5.elapsedMicroseconds.toString() + ' us  <- 近乎为零');

  title('③ 分级加载：树第 1-3 级 vs 全部');
  final Library lib2 = Library();
  final LibraryService svc2 = LibraryService(lib2);
  final Notebook nb2 = svc2.addNotebook('deep');
  for (int a = 0; a < 5; a++) {
    final String p1 = 'n1_' + a.toString();
    nb2.outline.add(OutlineNode(id: p1, title: '卷一 ' + a.toString(), order: 1.0 + a));
    for (int b = 0; b < 8; b++) {
      final String p2 = p1 + '_n2_' + b.toString();
      nb2.outline.add(OutlineNode(id: p2, parentId: p1, title: '章 ' + b.toString(), order: 1.0 + b));
      for (int c = 0; c < 8; c++) {
        final String p3 = p2 + '_n3_' + c.toString();
        nb2.outline.add(OutlineNode(id: p3, parentId: p2, title: '节 ' + c.toString(), order: 1.0 + c));
        for (int d = 0; d < 5; d++) {
          nb2.outline.add(OutlineNode(
            id: p3 + '_n4_' + d.toString(),
            parentId: p3,
            title: '条目 ' + d.toString(),
            order: 1.0 + d,
          ));
        }
      }
    }
  }
  final int totalNodes = nb2.outline.length;
  final Stopwatch g = Stopwatch()..start();
  final Set<String> shown = <String>{};
  void walk(String? pid, int depth) {
    if (depth > 2) return;
    for (final OutlineNode c in nb2.childrenOf(pid)) {
      shown.add(c.id);
      walk(c.id, depth + 1);
    }
  }
  walk(null, 0);
  g.stop();
  final int saved = totalNodes - shown.length;
  final String pct = ((saved * 100) ~/ totalNodes).toString();
  print('  树一共 ' + totalNodes.toString() + ' 个节点（4 层）');
  print('  只取前 3 层：' + shown.length.toString() + ' 个，耗时 ' + g.elapsedMicroseconds.toString() + ' us');
  print('  省下 ' + saved.toString() + ' 个节点（' + pct + '%）');
  print('  -> 分级是真的能省：省的是渲染与内存，存储仍在库里。');

  title('④ 一条笔记挂 N 处（不是 N 份笔记）：多笔记本的真实代价');
  final Library lib3 = Library();
  final LibraryService svc3 = LibraryService(lib3);
  final Book bk = svc3.importBook(fileName: 'x.pdf', pageCount: 100, sizeBytes: 1);
  final Notebook w1 = svc3.addNotebook('W1', bookIds: <String>[bk.id]);
  final Notebook w2 = svc3.addNotebook('W2', bookIds: <String>[bk.id]);
  lib3.markups.add(Markup(id: 'mk_x', bookId: bk.id, page: 1, kind: MarkupKind.highlight, text: 't'));
  w1.outline.add(OutlineNode(id: 'a1', title: 'W1 里的位置', markupId: 'mk_x'));
  w2.outline.add(OutlineNode(id: 'a2', title: 'W2 里的位置', markupId: 'mk_x'));
  print('  库里笔记条数：' + lib3.markups.length.toString() + '（只 1 条）');
  print('  W1 看得见：' + lib3.markupsOf(w1).length.toString() + ' 条');
  print('  W2 看得见：' + lib3.markupsOf(w2).length.toString() + ' 条');
  print('  两边挂的节点数：' + (w1.outline.length + w2.outline.length).toString() + ' 个');
  print('  -> 多开的笔记本只增加节点，不增加笔记本身。');

  title('⑤ 真实场景：从磁盘加载一个已有 20000 条笔记的库');
  // 先造一个库并序列化（模拟磁盘上的文件）
  final Library big = Library();
  final LibraryService bigSvc = LibraryService(big);
  final Book bigBook = bigSvc.importBook(fileName: 'big.pdf', pageCount: 800, sizeBytes: 1);
  final Notebook bigNb = bigSvc.addNotebook('大库', bookIds: <String>[bigBook.id]);
  for (int i = 0; i < 20000; i++) {
    big.markups.add(Markup(
      id: 'mk_' + i.toString(),
      bookId: bigBook.id,
      page: i % 800,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      start: i * 7,
      length: 8,
    ));
  }
  for (int i = 0; i < 2000; i++) {
    bigNb.outline.add(OutlineNode(id: 'nd_' + i.toString(), title: '节 ' + i.toString(), order: i + 1.0));
  }
  final String bigJson = LibraryCodec.encode(big).toString();
  print('  序列化后大小：' + (bigJson.length / 1024 / 1024).toStringAsFixed(2) + ' MB');
  final Stopwatch load = Stopwatch()..start();
  final Library loaded = LibraryCodec.decode(LibraryCodec.encode(big));
  load.stop();
  print('  **加载（解码）耗时：' + load.elapsedMilliseconds.toString() + ' ms**  <- 这才是「打开软件」的真实成本');
  print('  加载后：' + loaded.books.length.toString() + ' 本书、' +
      loaded.notebooks.length.toString() + ' 个本、' +
      loaded.markups.length.toString() + ' 条笔记、' +
      loaded.notebooks.first.outline.length.toString() + ' 个节点');
  print('  -> 注意：解码不走 _nextOrder（order 直接从 JSON 读），所以加载是 O(n)，不受那个问题影响。');

  title('结论');
  print('  1. 【已修】_nextOrder 原先是 O(n^2)（childrenOf 每次 where+sort）。');
  print('     改成单趟取最大 order 后：4000 节点 581ms -> 9ms（约 60 倍）。');
  print('     ① 的「每节点耗时」现在是回归守卫：明显上升就说明退回去了。');
  print('  2. 只读场景是线性的：20000 条全量遍历 2ms 上下。');
  print('  3. 界面只需取当前页 -> 内存按页建表（一次约 2ms，之后查询 2us）。');
  print('  4. 分级显示省渲染与内存，存储省不了。');
  print('  5. 多笔记本不复制笔记，只增节点。');
  print('  6. 打开软件的真实成本 = 解码：20000 条 / 4.9 MB 约 0.34 秒（O(n)，不受 _nextOrder 影响）。');
  print('  7. 注意：同机重复跑会有 1.5~2 倍波动（见 ②③ 的两次数据），看量级不看小数。');
  print('');
}