// 库持久化的验收测试（桌面版，走 library_file_io.dart）。
//
// 这里钉住的是「改一处 → 落盘 → 重新读回来还是那一个值」这条链路，
// 以及它周围那些会静默丢数据的地方：原子写的临时文件、上一版备份、
// 主文件坏掉之后的回退、还有「没改就不该写」。
//
// 所有用例都跑在临时目录里：LibraryFile 的默认落盘位置是用户的真实库文件，
// 测试绝不能碰到它。setUp 用 overrideDirectoryForTest 把目录钉死，
// tearDown 先复位再删目录。
//
// 每条用例的固定顺序是「先 attach，再改库」——attach 会把当前库记成
// 「已存盘」，之后再改才有得写。反过来的话，改完再 attach 等于把改过的
// 状态当成基线，flush 会正确地什么都不做，用例就白跑了。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/data/library_file.dart';
import 'package:notecraft/demo/library_data.dart';

/// 建一个 hub 并把它的当前库接到持久化层。**必须在改库之前调**。
LibraryHub attachedHub() {
  final LibraryHub h = LibraryHub();
  LibraryFile.attach(() => h.lib);
  return h;
}

/// 把库改「脏」：星级、备注、标签、一条带子块的摘录都动过。
///
/// 抽成函数是因为有几条用例都要「先存一份改过的库」再干别的事，
/// 各写一遍迟早会出现某条用例漏改了某个字段、于是它验的东西悄悄变少。
/// 返回被改的那个笔记本，调用方要拿它的 id 去回读。
Notebook dirty(LibraryHub h, {int rating = 5}) {
  final Notebook nb = h.lib.notebooks.firstWhere(
    (Notebook n) => n.bookIds.isNotEmpty,
  );
  h.svc.setRating(nb.id, rating);
  h.svc.setRemark(nb.id, '盘上见');
  h.svc.addTag(nb.id, '持久化');
  final ({Markup markup, OutlineNode node}) made = h.svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: nb.bookIds.first,
    page: 3,
    text: '原文一句话',
    rects: const <Rect4>[Rect4(1, 2, 3, 4)],
    blocks: const <String>['子块甲', '子块乙'],
  );
  h.svc.updateBlockText(
    nb.id,
    made.markup.id,
    made.markup.blocks.first.id,
    '子块甲·改过',
  );
  return nb;
}

Notebook notebookById(Library lib, String id) =>
    lib.notebooks.firstWhere((Notebook n) => n.id == id);

/// 临时目录里的文件名（只取末段，断言里好读）。
List<String> namesIn(Directory dir) =>
    dir.listSync().map((FileSystemEntity e) => e.uri.pathSegments.last).toList();

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('notecraft-lib-');
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(tmp.path);
    LibraryFile.resetWriteCountForTest();
  });

  tearDown(() {
    LibraryFile.failWritesForTest(false);
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('往返：星级/备注/标签/子块文本都能存下去再读回来', () async {
    final LibraryHub h = attachedHub();
    final Notebook src = dirty(h);
    await LibraryFile.flush();

    expect(File(LibraryFile.path!).existsSync(), isTrue, reason: '应当落了一个主文件');

    final Library? back = await LibraryFile.load();
    expect(back, isNotNull);
    final Notebook nb = notebookById(back!, src.id);
    expect(nb.rating, 5);
    expect(nb.remark, '盘上见');
    expect(nb.tags, contains('持久化'));

    // 摘录的家是全库表：从书库级入口读，不再是 nb.markups（那里永远是空的）。
    final Markup card =
        back.markupsOf(nb).firstWhere((Markup m) => m.text == '原文一句话');
    expect(card.blocks.map((MarkupBlock b) => b.text), <String>[
      '子块甲·改过',
      '子块乙',
    ]);
  });

  test('原子写：存完之后目录里没有残留的 .tmp', () async {
    final LibraryHub h = attachedHub();
    dirty(h);
    await LibraryFile.flush();

    final List<String> names = namesIn(tmp);
    expect(
      names.where((String n) => n.endsWith('.tmp')),
      isEmpty,
      reason: '临时文件必须已经 rename 成主文件，实际目录：$names',
    );
    expect(names, contains('library.json'));
  });

  test('备份：连存两次之后 .bak 里是上一版', () async {
    final LibraryHub h = attachedHub();
    final Notebook nb = dirty(h);

    await LibraryFile.flush();
    // 再改一次，制造「第二版」。
    h.svc.setRating(nb.id, 2);
    await LibraryFile.flush();

    final File bak = File('${LibraryFile.path!}.bak');
    expect(bak.existsSync(), isTrue, reason: '第二次写应当把上一版降级成 .bak');

    final Map<String, dynamic> bakJson =
        jsonDecode(bak.readAsStringSync()) as Map<String, dynamic>;
    final Library bakLib = LibraryCodec.decode(bakJson);
    expect(
      notebookById(bakLib, nb.id).rating,
      5,
      reason: '.bak 里应当是第一版的星级，不是刚写进去的 2',
    );

    final Library cur = (await LibraryFile.load())!;
    expect(notebookById(cur, nb.id).rating, 2);
  });

  test('主文件损坏：回退到 .bak，并把坏文件改名留证', () async {
    final LibraryHub h = attachedHub();
    final Notebook nb = dirty(h);
    await LibraryFile.flush();
    h.svc.setRating(nb.id, 2);
    await LibraryFile.flush();

    // 模拟「写到一半断电」：主文件变成半截 JSON。
    File(LibraryFile.path!).writeAsStringSync('{ 这不是 json');

    final Library? back = await LibraryFile.load();
    expect(back, isNotNull, reason: '主文件坏了必须能从 .bak 起来');
    expect(notebookById(back!, nb.id).rating, 5);

    final List<String> corrupt =
        namesIn(tmp).where((String n) => n.contains('.corrupt-')).toList();
    expect(corrupt, hasLength(1), reason: '坏文件应当被改名留证，而不是删掉');
  });

  test('没有文件：load 返回 null 且不抛', () async {
    final Library? back = await LibraryFile.load();
    expect(back, isNull);
  });

  test('脏检测：改了才写，没改不写', () async {
    final LibraryHub h = attachedHub();
    final Notebook nb = h.lib.notebooks.firstWhere(
      (Notebook n) => n.bookIds.isNotEmpty,
    );

    // attach 只记快照，不该立刻落盘 —— 否则每开一次软件就白写一次。
    expect(LibraryFile.writeCountForTest, 0);
    expect(File(LibraryFile.path!).existsSync(), isFalse);

    // 没改就 flush：一次写都不该发生。
    await LibraryFile.flush();
    expect(LibraryFile.writeCountForTest, 0);
    expect(File(LibraryFile.path!).existsSync(), isFalse);

    // 改一处 → flush → 重新 load 拿得回来。
    h.svc.setRemark(nb.id, '改过的备注');
    await LibraryFile.flush();
    expect(LibraryFile.writeCountForTest, 1);

    final Library back = (await LibraryFile.load())!;
    expect(notebookById(back, nb.id).remark, '改过的备注');

    // 再 flush 一次，内容没变，不该再写。
    await LibraryFile.flush();
    expect(LibraryFile.writeCountForTest, 1);
  });

  test('写盘失败不丢改动：失败那次不推进基线，下次成功就补上', () async {
    final LibraryHub h = attachedHub();
    final Notebook nb = h.lib.notebooks.firstWhere(
      (Notebook n) => n.bookIds.isNotEmpty,
    );

    // 先让写盘失败一次。这正是「文件被杀软/同步盘独占、磁盘满」的模拟：
    // 一次性故障，下一次就可能成功 —— 所以必须能重试，而不是当作已保存。
    h.svc.setRemark(nb.id, '故障期间的改动');
    LibraryFile.failWritesForTest(true);
    await LibraryFile.flush();

    expect(LibraryFile.writeCountForTest, 0, reason: '失败那次不该记成写成功');
    expect(File(LibraryFile.path!).existsSync(), isFalse);
    expect(LibraryFile.lastError, isNotNull, reason: '失败要留下人话，不能静默');

    // 故障解除。若基线被错误推进过，这里会认为「没变」而什么都不写，
    // 改动就永久丢了 —— 这条断言就是那个缺陷的探针。
    LibraryFile.failWritesForTest(false);
    await LibraryFile.flush();

    expect(LibraryFile.writeCountForTest, 1, reason: '故障解除后必须重试并成功');
    expect(File(LibraryFile.path!).existsSync(), isTrue);

    final Library back = (await LibraryFile.load())!;
    expect(notebookById(back, nb.id).remark, '故障期间的改动');
  });
}
