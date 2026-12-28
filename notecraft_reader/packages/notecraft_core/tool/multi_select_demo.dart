/// 数据层演示（第 2 部）：为什么「多段跨页高亮」是这一代模型表达不了的
///
/// 跑法（在 packages/notecraft_core 下）：
///   dart run tool\\multi_select_demo.dart
///
/// 这不是测试，是**对照演示**：同一件事，用「正式库现有的 Markup」和
/// 「原型库里 ExcerptRun 那样的多段结构」分别表达一次，看哪边装得下。
library;

void title(String s) {
  print('');
  print('=' * 70);
  print(s);
  print('=' * 70);
}

void say(String s) => print('  ' + s);

/// 一段选区：第 page 页，字符偏移 [start, end)，内容 text。
class Segment {
  Segment(this.page, this.start, this.end, this.text);
  final int page;
  final int start;
  final int end;
  final String text;
  @override
  String toString() =>
      'p' + page.toString() + '[' + start.toString() + ',' + end.toString() + ')  ' + text;
}

void main() {
  final List<Segment> picked = <Segment>[
    Segment(12, 100, 140, '随机变量'),
    Segment(12, 320, 380, '期望值'),
    Segment(13, 20, 90, '方差的定义'),
  ];

  title('用户做了什么');
  for (final Segment s in picked) {
    say(s.toString());
  }
  say('三段，跨两页，中间隔着没选中的正文。这就是按住 Ctrl 多选的日常。');

  title('A · 用正式库现有的 Markup 表达（它只有 page + rects + start/length）');
  say('现有结构能填的字段：');
  say('  page   = 一个整数          ← 只能填一个页码');
  say('  start  = 一个整数          ← 一个起点');
  say('  length = 一个整数          ← 一个长度');
  say('  rects  = 一组矩形          ← 只能挂在这一页上');
  print('');
  say('把上面三段硬塞进去会怎样（下面是我按现有字段能填的最合理值）：');
  say('  page   = 12               ← 第 13 页那段没有归属了');
  say('  start  = 100, length = 380  ← 区间把没选中的正文也包进去了');
  print('');
  say('问题 1：三段在第 12 和 13 页，page 只能写一个数。');
  say('        写 12，第 13 页那段没归属；写 13，第 12 页那段没归属。');
  say('问题 2：start=100 到 480 这段区间，把中间没被选中的正文也包进去了');
  say('        —— 渲染时会把它们一起涂色。这就是「多选高亮最常见的 bug」。');
  say('问题 3：重排后要「三段一起移动」，一条 rects 挂一页的结构表达不了。');
  print('');
  say('→ 结论：现有 Markup 表达不了这件事。不是用法错，是结构里没有位置。');

  title('B · 如果用多段结构表达（原型库 ExcerptRun 的形状）');
  say('每条摘录带若干段，每段各自记自己的页、起止、原文指纹：');
  for (int i = 0; i < picked.length; i++) {
    final Segment s = picked[i];
    say('  run[' + i.toString() + ']  page=' + s.page.toString() +
        '  start=' + s.start.toString() + '  end=' + s.end.toString() +
        '  指纹「' + s.text + '」');
  }
  print('');
  say('这样每段都有归属、没有假区间、可以整条一起移动。');
  say('而且指纹让重排后还能认回来（正是 DECISIONS-anchor-v1 要的口径）。');

  title('这件事意味着什么');
  print('  1. 正式库今天的 Markup：page + rects + start/length，表达不了多选跨页。');
  print('  2. 原型库的 Excerpt + List<ExcerptRun>：能表达，且每段带指纹，可自愈。');
  print('  3. 「谁对听谁的」在这里的落点：多段结构是对的。将来合并时，');
  print('     是核心库要长出 runs，不是把原型改成单段。');
  print('  4. 但**现在不动**：按用户裁定，等两条战线落地后再对接。');
  print('     这个 demo 只是把账记清楚，不是开工信号。');
  print('');
  print('  （本 demo 只用现有 API 演示差距，没有修改任何库结构）');
  print('');
}