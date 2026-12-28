/// 第 2 步实践：验证「一条笔记 = 多个项」的结构是否可行。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/multi_item_probe.dart
///
/// 用户的设计（原话）：
///   「一条笔记的第一项是空的，第二项是笔记内容（第一项不编辑时候就自动显示原笔记内容）、
///    第三项是批注、第四项第五项等等是可以自行添加的附加笔记……
///    导出或者分享这些笔记条目的时候也是只需要勾选到底要导出第几项就好了」
///
/// 本探针不改任何库结构：用 MarkupBlock 现有的能力模拟多项，验证三件事：
///   1. 多项目结构能不能表达（项 0 空 / 项 1 原文 / 项 2 批注 / 项 3+ 自加）
///   2. 按项勾选导出能不能做到（分享时只带指定项）
///   3. 富文本会不会被打坏（InlineRun 的粗体/斜体/链接）
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void say(String s) => print('  ' + s);

List<MarkupBlock> buildItems({required String original, required String comment}) {
  return <MarkupBlock>[
    MarkupBlock(id: 'it_0', text: '', order: 0),
    MarkupBlock(
      id: 'it_1',
      text: original,
      order: 1,
      runs: <InlineRun>[
        InlineRun(start: 0, length: 2, styles: <InlineStyle>{InlineStyle.bold}),
      ],
    ),
    MarkupBlock(id: 'it_2', text: comment, order: 2),
    MarkupBlock(id: 'it_3', text: '我自己补充的第三项', order: 3),
    MarkupBlock(
      id: 'it_4',
      kind: MarkupBlockKind.image,
      text: 'ref:images/img_0007.png',   // 只留引用，不内联
      order: 4,
    ),
  ];
}

List<MarkupBlock> pickItems(List<MarkupBlock> items, Set<int> keep) {
  return items.where((MarkupBlock b) => keep.contains(b.order.toInt())).toList();
}

String renderItemZero(List<MarkupBlock> items, String original) {
  final MarkupBlock zero = items.firstWhere((MarkupBlock b) => b.order == 0);
  return zero.text.isEmpty ? original : zero.text;
}

void main() {
  const String original = '随机变量是定义在样本空间上的实值函数';
  const String comment = '这句是整章的核心，考试必考';

  title('① 结构：一条笔记 = 多个有序项');
  final List<MarkupBlock> items = buildItems(original: original, comment: comment);
  for (final MarkupBlock b in items) {
    final String runs = b.runs.isEmpty
        ? '无样式'
        : b.runs.map((InlineRun r) => '粗体 ' + r.length.toString() + ' 字').join(',');
    final String body = b.text.isEmpty ? '（空）' : b.text;
    say('项 ' + b.order.toInt().toString() + '  [' + b.kind.name.padRight(5) + '] ' +
        body.padRight(26) + ' ' + runs);
  }
  say('');
  say('→ 5 个项并存，各有自己的类型与样式，互不干扰。');

  title('② 项 0 为空时自动显示原文（用户的设计）');
  say('项 0 现在的内容：空');
  say('渲染时显示：' + renderItemZero(items, original));
  say('→ 用户没编辑项 0 时，看到的就是原文，不用重复存一份。');

  title('③ 按项勾选导出（分享时只带指定项）');
  void showPick(String name, Set<int> keep) {
    final List<MarkupBlock> picked = pickItems(items, keep);
    final List<String> texts = picked.map((MarkupBlock b) => b.text.isEmpty ? '（空）' : b.text).toList();
    say(name.padRight(30) + '→ ' + picked.length.toString() + ' 项：' + texts.join(' | '));
  }
  showPick('只带原文（划重点场景）', <int>{1});
  showPick('原文 + 批注（送笔记场景）', <int>{1, 2});
  showPick('只带批注（只给结论）', <int>{2});
  showPick('全部 5 项（完整分享）', <int>{0, 1, 2, 3, 4});
  say('');
  say('→ 粒度到项，不需要为每个场景写一套导出代码。');

  title('④ 富文本：样式不碰文本（铁律验证）');
  final MarkupBlock item1 = items.firstWhere((MarkupBlock b) => b.order == 1);
  say('项 1 的文本：' + item1.text);
  say('项 1 的样式：' + item1.runs.map((InlineRun r) => '粗体 ' + r.length.toString() + ' 字').join(','));
  say('文本长度：' + item1.text.length.toString() + '（样式没有往文本里插标记）');
  final bool clean = item1.text == original;
  say('→ 文本与原始完全一致吗？' + (clean ? '是 ✔ 富文本不会打坏锚点' : '否 ✘'));

  title('⑤ 序列化：多项会把笔记撑多大');
  final Markup m = Markup(
    id: 'mk_demo', bookId: 'bk_1', page: 1, kind: MarkupKind.highlight,
    text: original, rects: <Rect4>[Rect4(10, 20, 80, 12)],
  );
  for (final MarkupBlock b in items) {
    m.blocks.add(b);
  }
  final Library lib = Library();
  lib.markups.add(m);
  final Stopwatch sw = Stopwatch()..start();
  final String out = exportToJson(lib);
  sw.stop();
  say('一条笔记 5 个项，导出后 ' + out.length.toString() + ' 字符（约 ' +
      (out.length / 1024).toStringAsFixed(1) + ' KB）');
  say('序列化耗时：' + sw.elapsedMicroseconds.toString() + ' us');
  say('→ 纯文本项很轻；重的是图片那种大载荷（必须只留引用，见契约 §9）。');

  title('结论');
  say('1. 多项目结构现有 MarkupBlock 就能表达（id / kind / text / order / runs 都有）。');
  say('2. 项 0 空 + 自动显示原文：可行（渲染时兜底，不用存两份）。');
  say('3. 按项勾选导出：可行，粒度到项，不需要多套导出代码。');
  say('4. 富文本安全：InlineRun 只描述样式、不改 text —— 锚点不会被打坏。');
  say('5. 体积：5 个纯文本项很轻；大载荷必须走引用。');
  print('');
}