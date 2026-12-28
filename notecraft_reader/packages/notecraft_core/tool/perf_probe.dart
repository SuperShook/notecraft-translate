/// 实测：把「渲染所需信息」放在笔记里 vs 从独立索引取，开销差多少。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/perf_probe.dart
///
/// 这不是优化，是回答一个具体问题：用户提的方案是
/// 「所有信息都留在笔记里，渲染时直接读笔记回到页面」——会不会带来性能开销。
library;

import 'package:notecraft_core/notecraft_core.dart';

String ms(int us) => (us / 1000).toStringAsFixed(2) + ' ms';

void main() {
  const int pages = 400;
  const int notes = 5000;
  const int books = 5;

  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final List<Book> bs = <Book>[
    for (int i = 0; i < books; i++)
      svc.importBook(fileName: 'book' + i.toString() + '.pdf', pageCount: pages, sizeBytes: 1000 + i),
  ];
  final Notebook nb = svc.addNotebook('大库', bookIds: bs.map((Book b) => b.id).toList());

  for (int i = 0; i < notes; i++) {
    final Book b = bs[i % books];
    svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: b.id,
      page: i % pages,
      text: '第' + i.toString() + '条摘录的原文内容',
      rects: <Rect4>[Rect4(10 + (i % 50).toDouble(), 20 + (i % 300).toDouble(), 80, 12)],
      start: i * 10,
      length: 12,
    );
  }

  print('');
  print('数据规模：' + books.toString() + ' 本书 x ' + pages.toString() + ' 页，' + notes.toString() + ' 条高亮');
  print('=' * 64);

  const int pageNo = 137;
  for (int k = 0; k < 50; k++) {
    if (lib.markupsOf(nb).where((Markup m) => m.page == pageNo).length < 0) print('x');
  }

  var t0 = DateTime.now();
  var hits = 0;
  for (int k = 0; k < 200; k++) {
    hits = lib.markupsOf(nb).where((Markup m) => m.page == pageNo).length;
  }
  final int perPage = DateTime.now().difference(t0).inMicroseconds ~/ 200;
  print('');
  print('[场景 1] 渲染一页：从笔记里筛出该页高亮（' + hits.toString() + ' 条）');
  print('   每次 ' + ms(perPage) + '   <- 这是「渲染直接读笔记」的代价');

  t0 = DateTime.now();
  for (int k = 0; k < 50; k++) {
    final int p = k % pages;
    if (lib.markupsOf(nb).where((Markup m) => m.page == p).length < 0) print('x');
  }
  final int scroll50 = DateTime.now().difference(t0).inMicroseconds;
  print('');
  print('[场景 2] 快速滚动过 50 页（每页都扫全库）：' + ms(scroll50));

  t0 = DateTime.now();
  final Map<int, List<Markup>> byPage = <int, List<Markup>>{};
  for (final Markup m in lib.markupsOf(nb)) {
    (byPage[m.page] ??= <Markup>[]).add(m);
  }
  final int buildIdx = DateTime.now().difference(t0).inMicroseconds;
  t0 = DateTime.now();
  for (int k = 0; k < 50; k++) {
    if ((byPage[k % pages] ?? const <Markup>[]).length < 0) print('x');
  }
  final int scrollIdx = DateTime.now().difference(t0).inMicroseconds;
  print('[场景 3] 改成「内存里按页建一次表」：建表 ' + ms(buildIdx) + '，之后 50 页查询 ' + ms(scrollIdx));
  print('   -> 索引是「一次性成本 + 查询近乎为零」，不是「每条笔记永久变重」');

  final int jsonBytes = LibraryCodec.encode(lib).toString().length;
  print('');
  print('[场景 4] 体积：整库 JSON ' + (jsonBytes / 1024).toStringAsFixed(1) + ' KB（' + notes.toString() + ' 条笔记）');
  print('   每条平均 ' + (jsonBytes ~/ notes).toString() + ' 字节');
  print('   -> 信息留笔记里，磁盘/内存只付一份；拆独立索引表要存两份，还要多处同步');

  t0 = DateTime.now();
  final List<MarkupRef> refs = lib.referrersOf(lib.markups.first.id);
  final int refUs = DateTime.now().difference(t0).inMicroseconds;
  print('');
  print('[场景 5] 反查一条笔记被谁引用（现算，扫全库）：' + ms(refUs) + '，命中 ' + refs.length.toString() + ' 处');
  print('   -> 反查是低频（点开面板才做），渲染是高频（每次翻页）');
  print('      所以：高频那条不要扫全库，低频那条可以。');
  print('');
}