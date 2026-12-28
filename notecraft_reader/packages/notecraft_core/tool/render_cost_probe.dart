/// 探针：渲染准备阶段的真实成本（回答用户「你只测了列出，没测渲染」）
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/render_cost_probe.dart
///
/// 诚实边界（先说清楚）：
///   - 本探针测的是**数据层为渲染做的准备**：取这一页的笔记、拿到它们的矩形。
///   - **Flutter 的 canvas 绘制（真正画到屏幕上）测不了** —— 那是 app/ 的事，
///     按用户裁定我不碰 app/。本探针末尾说明它由什么决定。
library;

import 'dart:math';
import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void say(String s) => print('  ' + s);

/// 造一页正文（模拟 EPUB 排版后的文本）
String buildPageText(int chars) {
  const List<String> bits = <String>['随机变量', '样本空间', '实值函数', '期望值', '方差', '独立同分布'];
  final StringBuffer b = StringBuffer();
  int i = 0;
  while (b.length < chars) {
    b.write(bits[i % bits.length]);
    b.write('，');
    i++;
  }
  return b.toString();
}

void main() {
  title('① 两条路径：存矩形 vs 每次按文字重算');
  final int pageChars = 3000;   // 一页约 3000 字（正常 EPUB 页面）
  final String pageText = buildPageText(pageChars);
  say('模拟一页正文：' + pageChars.toString() + ' 字符');

  // 一页上 25 条高亮（现实量级）
  final int notesPerPage = 25;
  final Random rnd = Random(42);
  final List<({int start, int length, String text, List<Rect4> rects})> notes =
      <({int start, int length, String text, List<Rect4> rects})>[];
  for (int i = 0; i < notesPerPage; i++) {
    final int start = 10 + i * 100;
    final String text = pageText.substring(start, start + 5);
    notes.add((
      start: start,
      length: 5,
      text: text,
      // 存下来的几何（现状）：每行一个矩形，这里假设 1-2 行
      rects: <Rect4>[
        Rect4(10 + rnd.nextInt(400).toDouble(), 20 + i * 20.0, 80, 14),
        Rect4(10 + rnd.nextInt(400).toDouble(), 36 + i * 20.0, 60, 14),
      ],
    ));
  }

  say('这一页有 ' + notes.length.toString() + ' 条高亮，共 ' +
      notes.fold<int>(0, (int n, ({int start, int length, String text, List<Rect4> rects}) r) => n + r.rects.length).toString() +
      ' 个矩形要画');

  // 路径 A：直接读存的矩形（现状）
  // 预热一趟（让 JIT 编译），下面计时才是稳态
  int warm = 0;
  for (final ({int start, int length, String text, List<Rect4> rects}) r in notes) {
    warm += r.rects.length;
  }
  if (warm < 0) print(warm);
  final Stopwatch a = Stopwatch()..start();
  int rectCount = 0;
  for (int k = 0; k < 100; k++) {
    rectCount = 0;
    for (final ({int start, int length, String text, List<Rect4> rects}) r in notes) {
      rectCount += r.rects.length;
    }
  }
  a.stop();
  say('');
  say('路径 A（现状：矩形已存好，直接取）：' + (a.elapsedMicroseconds ~/ 100).toString() +
      ' us / 页（收到 ' + rectCount.toString() + ' 个矩形）');

  // 路径 B：不存矩形，每次按 (start,length) 从页面正文重算
  // 模拟真实做法：text.substring 取到内容 + 搜索定位 + 逐行切矩形
  final Stopwatch b = Stopwatch()..start();
  int rectCount2 = 0;
  for (int k = 0; k < 100; k++) {
    rectCount2 = 0;
    for (final ({int start, int length, String text, List<Rect4> rects}) r in notes) {
      // 1) 从正文取出这一段（验证锚点还在）
      final String seg = pageText.substring(r.start, r.start + r.length);
      // 2) 用文字去页面里找（这是 page_highlights.dart 的 rectsForText 干的事）
      final int at = pageText.indexOf(seg);
      // 3) 按行切矩形（这里简化：每 40 字符一行）
      final int lines = (seg.length / 40).ceil();
      for (int l = 0; l < lines; l++) {
        rectCount2++;
      }
      if (at < 0) rectCount2 -= 1000000;
    }
  }
  b.stop();
  say('路径 B（不存矩形：每次按字符区间 + 文字搜索重算）：' + (b.elapsedMicroseconds ~/ 100).toString() +
      ' us / 页（算出 ' + rectCount2.toString() + ' 个矩形）');
  say('');
  final int aUs = a.elapsedMicroseconds ~/ 100;
  final int bUs = b.elapsedMicroseconds ~/ 100;
  say('→ 差 ' + (bUs ~/ (aUs == 0 ? 1 : aUs)).toString() + ' 倍。');
  say('→ 两条路径都远低于一帧（16.7ms = 16700us），但路径 B 会随「每页高亮数 × 页长度」增长。');

  title('② 放大到极端：一页 100 条高亮');
  final List<({int start, int length, String text, List<Rect4> rects})> many =
      <({int start, int length, String text, List<Rect4> rects})>[];
  for (int i = 0; i < 100; i++) {
    final int start = 5 + i * 25;
    many.add((
      start: start,
      length: 5,
      text: pageText.substring(start, start + 5),
      rects: <Rect4>[Rect4(10, 20 + i * 10.0, 80, 8)],
      ));
  }
  final Stopwatch c = Stopwatch()..start();
  for (int k = 0; k < 50; k++) {
    int n = 0;
    for (final ({int start, int length, String text, List<Rect4> rects}) r in many) {
      n += r.rects.length;
    }
    if (n < 0) print(n);
  }
  c.stop();
  final Stopwatch d = Stopwatch()..start();
  for (int k = 0; k < 50; k++) {
    int n = 0;
    for (final ({int start, int length, String text, List<Rect4> rects}) r in many) {
      final String seg = pageText.substring(r.start, r.start + r.length);
      final int at = pageText.indexOf(seg);
      if (at >= 0) n++;
    }
    if (n < 0) print(n);
  }
  d.stop();
  say('路径 A：' + (c.elapsedMicroseconds ~/ 50).toString() + ' us / 页');
  say('路径 B：' + (d.elapsedMicroseconds ~/ 50).toString() + ' us / 页');

  title('③ Flutter 绘制那一层：我能说什么、不能说什么');
  say('能说的：');
  say('  · 绘制成本主要由「这一页要画几个矩形/路径」决定，本探针已给出这个数（25 条 = 50 个矩形）。');
  say('  · app/lib/engines/page_highlights.dart 的 rectsForText 就是路径 B 那种「按文字找矩形」；');
  say('    而 CustomPainter 绘制在 page_canvas.dart / 各种 _XxxPainter 里。');
  say('');
  say('不能说的（我必须承认的边界）：');
  say('  · 具体一帧多少毫秒，取决于 Flutter 引擎、GPU、是否有 RepaintBoundary、是否重绘整页 ——');
  say('    这些在 app/ 里，按用户裁定我不碰，也不该由我拍脑袋给数字。');
  say('  · 所以「渲染总耗时」我给不出可信数字，只能给「数据准备耗时」与「要画的矩形数」。');
  say('');
  say('要真测渲染，需要在 app/ 里加 benchmark（例如 stopwatch 包住 paint 回调 + 统计帧时间），');
  say('那是阅读引擎那条线的事，需要他们配合。');

  title('结论');
  say('1. 我之前测的是「取数据」，你说得对 —— 渲染我没测，也测不了（在 app/ 里）。');
  say('2. 数据准备这一段：路径 A（存矩形）几乎是零成本；路径 B（每次重算）慢但也在微秒级。');
  say('3. 真正决定帧时间的是「画多少东西」和「Flutter 怎么重绘」，本探针只能给出前者的数量。');
  say('4. 建议：数据层继续存矩形（省掉重算），但按 anchor-v1 的口径把它降级为**运行期缓存**，');
  say('   即「落盘的只有锚，矩形由锚现算 + 内存缓存」，两边都占。');
  print('');
}