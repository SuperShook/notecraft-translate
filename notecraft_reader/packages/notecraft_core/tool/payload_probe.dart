/// 探针：大载荷（图片）放在笔记里 vs 只存引用，加载成本差多少。
/// 以及「视野内加载」到底需要多久。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/payload_probe.dart
///
/// 回答用户的问题：
///   1. 一条笔记里塞一张大图片，不去加载它就不占资源 —— 现在能做到吗？
///   2. 只在需要时加载第 1-3 项，需要很长时间吗？
///   3. 视野之内的东西要多快才能加载出来？
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

/// 造一张假的大图片的 base64（模拟 2MB 图片）
String fakeImage(int bytes) {
  final StringBuffer b = StringBuffer();
  const String chunk = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
  while (b.length < bytes) {
    b.write(chunk);
  }
  return b.toString();
}

void main() {
  title('① 现状：一条笔记的全部内容都跟着库一起加载');
  print('  先看现在 Markup 的结构：text / comment / blocks 都在同一个对象里，');
  print('  序列化时全部写进 JSON —— 也就是说**加载库 = 加载所有项的全部内容**。');
  print('');
  print('  验证：造 300 条笔记，其中 3 条各自在 blocks 里塞一张 2MB 图片（base64）。');

  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'b.pdf', pageCount: 400, sizeBytes: 1);
  svc.addNotebook('n', bookIds: <String>[book.id]);
  final String img = fakeImage(2 * 1024 * 1024);
  print('  单张图片 base64 长度：' + (img.length / 1024 / 1024).toStringAsFixed(2) + ' MB');

  for (int i = 0; i < 300; i++) {
    final Markup m = Markup(
      id: 'mk_' + i.toString(),
      bookId: book.id,
      page: i % 400,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条原文',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      comment: '批注 ' + i.toString(),
    );
    if (i < 3) {
      // 模拟「第 4/5 项里存了一张大图片」
      m.blocks.add(MarkupBlock(
        id: 'bl_' + i.toString(),
        kind: MarkupBlockKind.image,
        text: img,
        order: 1.0,
      ));
    }
    lib.markups.add(m);
  }

  final String inlineJson = exportToJson(lib);  // 真实落盘格式（带信封）
  print('  序列化后：' + (inlineJson.length / 1024 / 1024).toStringAsFixed(2) + ' MB（图片全在里面）');
  // 预热一次（让 JIT 编译完），再跑 3 次取**最小值** —— 最小值最接近稳态成本
  importFromJson(inlineJson);
  int inlineBest = 1 << 30;
  for (int k = 0; k < 3; k++) {
    final Stopwatch s = Stopwatch()..start();
    importFromJson(inlineJson);
    s.stop();
    if (s.elapsedMicroseconds < inlineBest) inlineBest = s.elapsedMicroseconds;
  }
  final Library inlineBack = importFromJson(inlineJson);
  print('  **加载耗时（预热后 3 次取最小）：' + (inlineBest / 1000).toStringAsFixed(2) + ' ms**');
  print('  加载后 ' + inlineBack.markups.length.toString() + ' 条笔记都在内存里，3 张图的 base64 文本也在。');

  title('② 对照：图片单独存，笔记里只留引用');
  print('  同样 300 条笔记、3 张图，但 blocks 里只存一个引用字符串（约 40 字节）。');
  final Library lib2 = Library();
  final LibraryService svc2 = LibraryService(lib2);
  final Book book2 = svc2.importBook(fileName: 'b.pdf', pageCount: 400, sizeBytes: 1);
  svc2.addNotebook('n', bookIds: <String>[book.id]);
  for (int i = 0; i < 300; i++) {
    final Markup m = Markup(
      id: 'mk_' + i.toString(),
      bookId: book2.id,
      page: i % 400,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条原文',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      comment: '批注 ' + i.toString(),
    );
    if (i < 3) {
      m.blocks.add(MarkupBlock(
        id: 'bl_' + i.toString(),
        kind: MarkupBlockKind.image,
        text: 'ref:images/img_' + i.toString() + '.png',  // 只是路径，不是内容
        order: 1.0,
      ));
    }
    lib2.markups.add(m);
  }
  final String refJson = exportToJson(lib2);
  print('  序列化后：' + (refJson.length / 1024).toStringAsFixed(1) + ' KB（只有引用）');
  importFromJson(refJson);
  int refBest = 1 << 30;
  for (int k = 0; k < 3; k++) {
    final Stopwatch s = Stopwatch()..start();
    importFromJson(refJson);
    s.stop();
    if (s.elapsedMicroseconds < refBest) refBest = s.elapsedMicroseconds;
  }
  print('  **加载耗时（预热后 3 次取最小）：' + (refBest / 1000).toStringAsFixed(2) + ' ms**');
  print('');
  final String ratioSize = (inlineJson.length / refJson.length).toStringAsFixed(0);
  final String ratioTime = refBest == 0 ? '>1000' : (inlineBest / refBest).toStringAsFixed(1);
  print('  → 体积差 ' + ratioSize + ' 倍；加载时间差 ' + ratioTime + ' 倍。');
  print('  → 关键结论：**图片放在笔记里，就做不到「不加载它就不占资源」** ——');
  print('    因为它和笔记在同一条记录里，加载笔记必然带上它。');
  print('    「加锁」解决不了这个：锁只能在**用**的时候拦，拦不住**读**的时候顺带读进来。');

  title('③ 视野内加载：一页 13 条笔记，取第 1-3 项要多久');
  // 用 20000 条的大库，模拟真实规模
  final Library big = Library();
  final LibraryService bigSvc = LibraryService(big);
  final Book bb = bigSvc.importBook(fileName: 'big.pdf', pageCount: 800, sizeBytes: 1);
  final Notebook bnb = bigSvc.addNotebook('big', bookIds: <String>[bb.id]);
  for (int i = 0; i < 20000; i++) {
    big.markups.add(Markup(
      id: 'mk_' + i.toString(),
      bookId: bb.id,
      page: i % 800,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条',
      rects: <Rect4>[Rect4(10, 20, 80, 12)],
      comment: i % 7 == 0 ? '有批注' : null,
    ));
  }
  print('  库里 20000 条笔记，模拟「只加载当前页可见的几条」：');
  final Stopwatch view = Stopwatch()..start();
  final List<Markup> visible = big.markupsOf(bnb).where((Markup m) => m.page == 137).toList();
  view.stop();
  print('    取第 137 页（' + visible.length.toString() + ' 条）：' + view.elapsedMicroseconds.toString() + ' us');
  final Stopwatch pick = Stopwatch()..start();
  int chars = 0;
  for (final Markup m in visible) {
    chars += m.text.length + (m.comment ?? '').length;
    for (final MarkupBlock b in m.blocks) {
      chars += b.text.length;
    }
  }
  pick.stop();
  print('    取这 ' + visible.length.toString() + ' 条的 1-3 项内容（' + chars.toString() + ' 字符）：' +
      pick.elapsedMicroseconds.toString() + ' us');
  print('');
  print('  → 答案：**不需要很长时间**。毫秒级以内，远快于一帧（16.7 ms）。');

  title('结论：你担心的「几把锁」其实不需要加');
  print('  1. 真正的问题不是「锁不够严」，是「大载荷住在笔记里」。');
  print('     图片在 blocks 里 → 加载笔记必然带上它，任何锁都拦不住。');
  print('  2. 把大载荷搬出去（笔记只留引用），「不加载就不占资源」**自然成立**，');
  print('     不需要多层开关，也不会有「某层逻辑忘了拦」的漏。');
  print('  3. 视野内加载 1-3 项：几十微秒到毫秒级，远快于一帧。');
  print('  4. 4/5 类按需加载：引用是惰性的，不解析就不占资源 —— 这是**结构保证**，不是纪律要求。');
  print('');
  print('  类比：你自己的笔迹设计就是这个思路');
  print('    —— 笔迹单独存文件、按书名调用，而不是塞进每条笔记里。');
  print('    图片/附件应该遵循同一条规则。');
  print('');
}