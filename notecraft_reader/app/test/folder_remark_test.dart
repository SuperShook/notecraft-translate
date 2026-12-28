// 文件夹备注：以前是一个空实现（界面上写什么都读回空）。这一组测试钉住
// 「真能存、真能读、真能落盘」。
//
// 载体是一条**孤儿标签**（见 library_data.dart 的 _kRemarkPrefix）：core 的
// BookFolder 没有备注字段（packages/notecraft_core 不许改），而 LibraryCodec
// 只落盘 books / notebooks / folders / tags 四张表 —— 标签表是唯一既能进
// library.json、又不会在界面上露脸的地方。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft_core/notecraft_core.dart';

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  test('写进去的备注能原样读回来，抹掉之后读回空', () {
    final NbFolder a = createFolder('备注测试 A');
    final NbFolder b = createFolder('备注测试 B');

    expect(folderRemarkOf(a), isEmpty);
    expect(folderRemarkOf(b), isEmpty);

    setFolderRemark(a.id, '这个文件夹放的是待读的旧书');
    expect(folderRemarkOf(a), '这个文件夹放的是待读的旧书');
    // 写一个文件夹不该影响另一个
    expect(folderRemarkOf(b), isEmpty);

    setFolderRemark(b.id, '另一条');
    expect(folderRemarkOf(a), '这个文件夹放的是待读的旧书');
    expect(folderRemarkOf(b), '另一条');

    // 空串 / 全是空白 = 抹掉
    setFolderRemark(a.id, '   ');
    expect(folderRemarkOf(a), isEmpty);
    expect(folderRemarkOf(b), '另一条');
  });

  test('重复写不堆载体：改备注之后只剩最新那条', () {
    final NbFolder a = createFolder('备注测试 C');
    final int tags = hub.lib.tags.length;

    setFolderRemark(a.id, '第一次');
    setFolderRemark(a.id, '第二次');

    expect(folderRemarkOf(a), '第二次');
    expect(hub.lib.tags.length, tags + 1);
  });

  test('备注不污染标签云：kTags 里看不见它', () {
    final NbFolder a = createFolder('备注测试 D');
    final int tags = kTags.length;

    setFolderRemark(a.id, '不该出现在标签窗里');

    expect(kTags.length, tags);
    expect(kTags.any((dynamic t) => t.name.contains('不该出现在标签窗里')),
        isFalse);
  });

  test('过一遍 LibraryCodec（= 能落盘）之后备注还在', () {
    final NbFolder a = createFolder('备注测试 E');
    setFolderRemark(a.id, '跨一次序列化');

    final String json = jsonEncode(LibraryCodec.encode(hub.lib));
    final Library back =
        LibraryCodec.decode(jsonDecode(json) as Map<String, dynamic>);

    hub.adopt(back);

    final NbFolder again = kFolders.firstWhere((NbFolder x) => x.id == a.id);
    expect(folderRemarkOf(again), '跨一次序列化');
  });

  test('快照 / 恢复（删除撤销走的那条路）也带着备注', () {
    final NbFolder a = createFolder('备注测试 F');
    setFolderRemark(a.id, '撤销之后还得在');

    final String snap = snapshotLibrary();
    setFolderRemark(a.id, '中间改过的');
    expect(folderRemarkOf(a), '中间改过的');

    expect(restoreLibrary(snap), isTrue);
    final NbFolder again = kFolders.firstWhere((NbFolder x) => x.id == a.id);
    expect(folderRemarkOf(again), '撤销之后还得在');
  });

  test('删掉文件夹会把它的备注载体一起清掉', () {
    final NbFolder a = createFolder('备注测试 G');
    setFolderRemark(a.id, '删了就该没了');
    final int tags = hub.lib.tags.length;

    expect(removeFolder(a), isTrue);

    expect(hub.lib.tags.length, tags - 1);
    expect(hub.lib.tags.any((Tag t) => t.name.contains('删了就该没了')), isFalse);
  });
}
