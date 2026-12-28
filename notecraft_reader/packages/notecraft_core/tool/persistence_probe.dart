/// 探针：JSON 全量读写的实际成本（回答「数据库难不难、性能如何」）
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/persistence_probe.dart
library;

import 'dart:io';
import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void say(String s) => print('  ' + s);

String mb(int b) => (b / 1024 / 1024).toStringAsFixed(2) + ' MB';

void main() {
  title('① 造真实规模的库：20000 条笔记 / 2000 个节点');
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book b = svc.importBook(fileName: 'big.pdf', pageCount: 800, sizeBytes: 120000);
  final Notebook nb = svc.addNotebook('大库', bookIds: <String>[b.id]);
  for (int i = 0; i < 20000; i++) {
    lib.markups.add(Markup(
      id: 'mk_' + i.toString(),
      bookId: b.id,
      page: i % 800,
      kind: MarkupKind.highlight,
      text: '第' + i.toString() + '条摘录的原文内容，稍微长一点更真实一些',
      rects: <Rect4>[Rect4(10, 20 + (i % 600).toDouble(), 80, 14)],
      start: i * 20,
      length: 12,
      comment: i % 7 == 0 ? '有批注' : null,
    ));
  }
  for (int i = 0; i < 2000; i++) {
    nb.outline.add(OutlineNode(id: 'nd_' + i.toString(), title: '节 ' + i.toString(), order: i + 1.0));
  }
  say('笔记 ' + lib.markups.length.toString() + ' 条，树节点 ' + nb.outline.length.toString() + ' 个');

  title('② 序列化（内存 → 字符串）');
  final Stopwatch s1 = Stopwatch()..start();
  final String json = exportToJson(lib);
  s1.stop();
  say('耗时：' + s1.elapsedMilliseconds.toString() + ' ms');
  say('体积：' + mb(json.length));

  title('③ 写盘：普通写 vs 原子写');
  final Directory dir = Directory.systemTemp.createTempSync('nc_probe_');
  final File f = File(dir.path + '/library.json');
  final Stopwatch s2 = Stopwatch()..start();
  f.writeAsStringSync(json);
  s2.stop();
  say('普通写盘：' + s2.elapsedMilliseconds.toString() + ' ms');

  final File tmp = File(dir.path + '/library.json.tmp');
  final Stopwatch s3 = Stopwatch()..start();
  tmp.writeAsStringSync(json, flush: true);
  tmp.renameSync(f.path);
  s3.stop();
  say('原子写（临时文件 + flush + rename）：' + s3.elapsedMilliseconds.toString() + ' ms');

  title('④ 读回（相当于打开软件）');
  final Stopwatch s4 = Stopwatch()..start();
  final String back = f.readAsStringSync();
  s4.stop();
  say('读文件：' + s4.elapsedMilliseconds.toString() + ' ms，' + mb(back.length));
  final Stopwatch s5 = Stopwatch()..start();
  final Library loaded = importFromJson(back);
  s5.stop();
  say('解析 + 建模：' + s5.elapsedMilliseconds.toString() + ' ms');
  say('读回后笔记数：' + loaded.markups.length.toString());

  title('⑤ 最频繁的场景：改一条笔记就要保存一次');
  final Stopwatch s6 = Stopwatch()..start();
  loaded.markups.first.text = '改过的内容';
  final String json2 = exportToJson(loaded);
  final File f2 = File(dir.path + '/library2.json');
  f2.writeAsStringSync(json2);
  s6.stop();
  say('改 1 条 → 重新序列化 + 全量写盘：' + s6.elapsedMilliseconds.toString() + ' ms');
  say('  → 改 1000 次累计磁盘写入：约 ' + ((s6.elapsedMilliseconds * 1000) / 1000).toStringAsFixed(1) + ' 秒');

  title('⑥ 结论');
  say('打开软件（读 + 解析）：约 ' + (s4.elapsedMilliseconds + s5.elapsedMilliseconds).toString() + ' ms');
  say('保存一次：约 ' + s2.elapsedMilliseconds.toString() + ' ms');
  say('');
  say('→ 2 万条这个量级：够用，不需要数据库。');
  say('→ 但三件事必须做对（见设计文档 §20），否则会丢数据。');

  dir.deleteSync(recursive: true);
  print('');
}