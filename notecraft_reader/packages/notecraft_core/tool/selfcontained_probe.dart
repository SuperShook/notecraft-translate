/// 实践验证 1：隐藏信息分类 + 分享时剥离（零改动，只调用现有 API）。
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/selfcontained_probe.dart
///
/// 目的：验证用户提出的「新加一类隐藏系统信息，分享时不带上」是否可行。
/// 本文件**不改任何库结构**：类别表与剥离函数都写在 demo 里，
/// 证明「只要给字段分好类，剥离就是机械动作」。
library;

import 'dart:convert';
import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 68);
  print(s);
  print('=' * 68);
}

/// 字段 → 类别。这是整个方案的核心：**一张声明式表**。
const Map<String, String> kFieldCategory = <String, String>{
  // content：用户的东西，分享必带
  'text': 'content', 'comment': 'content', 'blocks': 'content', 'kind': 'content',
  // appearance：没它画不出来，分享必带
  'color': 'appearance',
  // locator：位置引用，没它收件人画不出位置，分享必带
  'page': 'locator', 'start': 'locator', 'length': 'locator',
  // system：只对「我的库」有意义，分享剥掉
  'notebookId': 'system', 'bookId': 'system', 'created': 'system', 'updatedAt': 'system',
  'bookIds': 'system', 'primaryBookId': 'system', 'outline': 'system',
  // derived：现算的，永不落盘
  'rects': 'derived',
};

/// 按类别剥掉一个 JSON 对象里的字段。
///
/// 注意它只认类别表，不认具体字段名 —— 以后加新字段只需补一行类别，
/// 导出/分享代码一个字都不用改。这正是「简化系统逻辑」的落点。
Map<String, dynamic> stripForShare(Map<String, dynamic> src) {
  final Map<String, dynamic> out = <String, dynamic>{};
  src.forEach((String k, dynamic v) {
    final String cat = kFieldCategory[k] ?? 'system'; // 没分类的按 system 处理：默认不带，最安全
    if (cat == 'system' || cat == 'derived') return;
    out[k] = v;
  });
  return out;
}

void main() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: '统计学.pdf', pageCount: 300, sizeBytes: 900);
  final Notebook nb = svc.addNotebook('我的笔记本', bookIds: <String>[book.id]);
  final r = svc.addTextExcerpt(
    notebookId: nb.id, bookId: book.id, page: 12,
    text: '随机变量', rects: <Rect4>[Rect4(10, 100, 60, 12)],
    start: 100, length: 5, comment: '这里要重点看',
    blocks: <String>['我自己的批注内容'],
  );

  title('原始笔记（内部完整状态）');
  final Map<String, dynamic> full = r.markup.toJson();
  for (final MapEntry<String, dynamic> e in full.entries) {
    final String cat = kFieldCategory[e.key] ?? 'system(默认)';
    print('  ' + e.key.padRight(12) + ' [' + cat.padRight(11) + '] ' + e.value.toString());
  }

  title('分享出去的那一份（剥掉 system + derived）');
  final Map<String, dynamic> shared = stripForShare(full);
  for (final MapEntry<String, dynamic> e in shared.entries) {
    print('  ' + e.key.padRight(12) + ' = ' + e.value.toString());
  }

  title('检查：收件人拿这份，够不够画出位置？');
  final bool hasPage = shared.containsKey('page');
  final bool hasStart = shared.containsKey('start');
  final bool hasLength = shared.containsKey('length');
  final bool hasText = shared.containsKey('text');
  final bool hasColor = shared.containsKey('color');
  final bool hasKind = shared.containsKey('kind');
  print('  有页号(locator)?    ' + (hasPage ? '有 ✔' : '没有 ✘'));
  print('  有字符区间(locator)? ' + (hasStart && hasLength ? '有 ✔' : '没有 ✘'));
  print('  有原文(content)?     ' + (hasText ? '有 ✔' : '没有 ✘'));
  print('  有颜色(appearance)?  ' + (hasColor ? '有 ✔' : '没有 ✘'));
  print('  有类目(appearance)?  ' + (hasKind ? '有 ✔' : '没有 ✘'));
  print('');
  final bool enough = hasPage && hasStart && hasLength && hasText && hasColor && hasKind;
  print('  → 收件人能自己算出位置并画出来吗？' + (enough ? '能 ✔（locator 齐全）' : '不能 ✘'));

  title('检查：私密的东西有没有漏出去？');
  final String sharedJson = jsonEncode(shared);
  final List<String> leaks = <String>[
    if (sharedJson.contains('这里要重点看')) '批注 comment 漏了',
    if (sharedJson.contains('我自己的批注内容')) '子块 blocks 漏了',
    if (shared.containsKey('notebookId')) '笔记本归属漏了',
    if (shared.containsKey('bookId')) '书的归属漏了',
  ];
  if (leaks.isEmpty) {
    print('  没有泄漏 ✔');
  } else {
    for (final String s in leaks) print('  ✘ ' + s);
  }
  print('');
  print('  注意：这里把 comment/blocks 标成了 content（用户的东西），所以它们在 shared 里。');
  print('  如果你希望「分享时不带批注」，把它们的类别从 content 改成 system 即可 ——');
  print('  只改这一张表，不用改任何导出代码。这就是「声明式分类」的好处。');

  title('对比：现在的阅读副本导出剥了什么');
  final String reading = exportReadingCopy(lib, book.id, now: DateTime.utc(2026, 1, 1));
  print('  exportReadingCopy 产出 ' + reading.length.toString() + ' 字符');
  print('  含批注？' + (reading.contains('这里要重点看') ? '是（现在的实现不带 comment，应不含）' : '否 ✔'));
  print('  含子块？' + (reading.contains('我自己的批注内容') ? '是' : '否 ✔'));
  print('  含笔记本名？' + (reading.contains('我的笔记本') ? '是 ✘' : '否 ✔'));
  print('');
  print('  → 现有实现是「一段段手写剥离逻辑」；本 demo 证明可以改成「一张类别表」。');
  print('    表驱动 = 以后加字段不用改导出代码。');

  title('结论');
  print('  1. 「隐藏系统信息 + 分享时剥掉」可行 —— 用一张类别表 + 一个剥离函数即可。');
  print('  2. 剥完之后 locator 仍在，收件人能自己算出位置（这是关键：几何不落盘但画得出）。');
  print('  3. 加新字段只需在表里补一行，导出代码不动 —— 这就是「简化系统逻辑」。');
  print('  4. 本 demo 没有修改任何库结构。');
  print('');
}