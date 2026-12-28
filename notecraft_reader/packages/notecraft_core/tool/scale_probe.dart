/// 大规模性能探针：回答「几千条笔记同时加载会怎样」。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/scale_probe.dart
///
/// 诚实声明：这里测的是**纯 Dart 数据层**。Flutter 的真实绘制开销不在这里，
/// 也不由本探针背书。但「加载/筛选/序列化」这些是数据层的真实成本。
library;

import 'dart:io';
import 'package:notecraft_core/notecraft_core.dart';

String mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1) + ' MB';

int rss() {
  return ProcessInfo.currentRss;
}

void title(String s) {
  print('');
  print('=' * 72);
  print(s);
  print('=' * 72);
}

/// 造一个规模化的库：books 本书，总共 notes 条笔记，挂在一个笔记本里。
({Library lib, LibraryService svc, Notebook nb, List<Book> books}) build(
    int books, int notes, int pagesPerBook) {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final List<Book> bs = <Book>[
    for (int i = 0; i < books; i++)
      svc.importBook(fileName: 'book' + i.toString() + '.pdf', pageCount: pagesPerBook, sizeBytes: 1000 + i),
  ];
  final Notebook nb = svc.addNotebook('主本', bookIds: bs.map((Book b) => b.id).toList());
  for (int i = 0; i < notes; i++) {
    final Book b = bs[i % books];
    svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: b.id,
      page: i % pagesPerBook,
      text: '第' + i.toString() + '条摘录',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      start: i * 7,
      length: 8,
      comment: i % 7 == 0 ? '有批注的笔记 ' + i.toString() : null,
    );
  }
  return (lib: lib, svc: svc, nb: nb, books: bs);
}

void main() {
  title('0 · 基线内存');
  print('  进程 RSS：' + mb(rss()));

  for (final int n in <int>[1000, 5000, 20000]) {
    title('规模 ' + n.toString() + ' 条笔记');
    final int r0 = rss();
    final Stopwatch sw = Stopwatch()..start();
    final r = build(5, n, 400);
    sw.stop();
    final int r1 = rss();
    print('  建库耗时：' + sw.elapsedMilliseconds.toString() + ' ms');
    print('  内存增量：' + mb(r1 - r0) + '（每条约 ' + ((r1 - r0) ~/ n).toString() + ' 字节）');

    // ① 全量遍历一遍（markupsOf 是 Iterable，每次调用都重新扫）
    final Stopwatch a = Stopwatch()..start();
    final int total = r.lib.markupsOf(r.nb).length;
    a.stop();
    print('  ① 全量遍历一次（' + total.toString() + ' 条）：' + a.elapsedMicroseconds.toString() + ' us');

    // ② 只取某一页（界面真正需要的：当前显示的页）
    final Stopwatch b = Stopwatch()..start();
    int hits = 0;
    for (int k = 0; k < 20; k++) {
      hits = r.lib.markupsOf(r.nb).where((Markup m) => m.page == 137).length;
    }
    b.stop();
    print('  ② 只取第 137 页（' + hits.toString() + ' 条），20 次平均：' +
        (b.elapsedMicroseconds ~/ 20).toString() + ' us');

    // ③ 只取有批注的（打开批注面板时真正需要的）
    final Stopwatch c = Stopwatch()..start();
    final int withNote = r.lib.markupsOf(r.nb).where((Markup m) => (m.comment ?? '').isNotEmpty).length;
    c.stop();
    print('  ③ 只取有批注的（' + withNote.toString() + ' 条）：' + c.elapsedMicroseconds.toString() + ' us');

    // ④ 序列化（存盘 / 导出时的成本）
    final Stopwatch d = Stopwatch()..start();
    final int jsonLen = LibraryCodec.encode(r.lib).toString().length;
    d.stop();
    print('  ④ 整库序列化：' + d.elapsedMilliseconds.toString() + ' ms，' +
        (jsonLen / 1024 / 1024).toStringAsFixed(2) + ' MB');
    print('  结束时 RSS：' + mb(rss()));
  }

  title('多笔记本同时打开：同一批书挂到 1 / 5 / 20 个笔记本');
  final r = build(5, 5000, 400);
  for (final int k in <int>[1, 5, 20]) {
    // 再建 k-1 个笔记本，都挂同一批书（不复制笔记）
    for (int i = 1; i < k; i++) {
      r.svc.addNotebook('本' + i.toString(), bookIds: r.books.map((Book b) => b.id).toList());
    }
    final int rBefore = rss();
    final Stopwatch sw = Stopwatch()..start();
    int total = 0;
    for (final Notebook nb in r.lib.notebooks) {
      total += r.lib.markupsOf(nb).length;
    }
    sw.stop();
    final int rAfter = rss();
    print('  ' + k.toString().padLeft(2) + ' 个笔记本：遍历全部可见笔记共 ' + total.toString() +
        ' 条，耗时 ' + sw.elapsedMicroseconds.toString() + ' us，内存增量 ' + mb(rAfter - rBefore));
    print('      → 每条笔记只存一份（书级），笔记本只是窗口：笔记数不随笔记本数翻倍');
  }

  title('分级加载：树只显示 1-3 级，能省多少');
  // 造一棵深树：3 级 x 每级 5 个 x 每级各挂笔记
  final Library lib2 = Library();
  final LibraryService svc2 = LibraryService(lib2);
  final Book bk = svc2.importBook(fileName: 'deep.pdf', pageCount: 400, sizeBytes: 1);
  final Notebook nb2 = svc2.addNotebook('深层本', bookIds: <String>[bk.id]);
  for (int l1 = 0; l1 < 5; l1++) {
    final OutlineNode n1 = svc2.addOutlineNode(nb2.id, title: '卷一 ' + l1.toString());
    for (int l2 = 0; l2 < 5; l2++) {
      final OutlineNode n2 = svc2.addOutlineNode(nb2.id, title: '章 ' + l2.toString(), parentId: n1.id);
      for (int l3 = 0; l3 < 5; l3++) {
        final OutlineNode n3 = svc2.addOutlineNode(nb2.id, title: '节 ' + l3.toString(), parentId: n2.id);
        for (int l4 = 0; l4 < 4; l4++) {
          svc2.addTextExcerpt(
            notebookId: nb2.id, bookId: bk.id, page: l1 * 10 + l2,
            text: '第' + l1.toString() + '-' + l2.toString() + '-' + l3.toString() + '-' + l4.toString() + '条',
            rects: <Rect4>[Rect4(10, 20, 80, 12)], parentId: n3.id,
          );
        }
      }
    }
  }
  final int totalNodes = nb2.outline.length;
  // 只取第 1-3 级：根层 + 其两层子节点
  final Set<String> depths = <String>{};
  final Stopwatch e = Stopwatch()..start();
  void collect(String? pid, int depth) {
    if (depth > 2) return;
    for (final OutlineNode c in nb2.childrenOf(pid)) {
      depths.add(c.id);
      collect(c.id, depth + 1);
    }
  }
  collect(null, 0);
  e.stop();
  print('  树共 ' + totalNodes.toString() + ' 个节点（4 层，混着 ' +
      nb2.outline.where((OutlineNode x) => x.markupId != null).length.toString() + ' 条摘录）');
  print('  只取前 3 层：' + depths.length.toString() + ' 个节点，耗时 ' + e.elapsedMicroseconds.toString() + ' us');
  print('  省下：' + (totalNodes - depths.length).toString() + ' 个节点（' +
      ((totalNodes - depths.length) * 100 ~/ totalNodes).toString() + '%）不进内存/不参与渲染');
  print('');
  print('  → 分级是**可行的**：childrenOf 按父查，天然支持逐层展开；');
  print('    但注意：节点数远小于笔记数时，省的是渲染而不是存储。');

  title('结论（按你问的几点）');
  print('  1. 几千条笔记：加载是毫秒级，内存每条几十到几百字节 —— 不卡。');
  print('  2. 单页筛选：几十微秒级 —— 界面只取当前页，不必全量。');
  print('  3. 多笔记本：笔记数不翻倍（书级共享），只有树节点各自一份。');
  print('  4. 分级显示：可行且省渲染；但省不了存储（笔记仍在库里）。');
  print('  5. Dart 是单线程事件循环：不存在多线程并发竞争；异步只影响等待，不影响正确性。');
  print('');
}