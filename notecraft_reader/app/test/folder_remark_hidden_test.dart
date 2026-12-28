// 文件夹备注不该以「标签」的样子露脸 —— 这条不变式的验收测试。
//
// 背景：core 的 BookFolder 没有备注字段（packages/notecraft_core 不许改），
// 而 LibraryCodec 只落盘 books / notebooks / folders / tags 四张表。所以文件夹
// 备注借一条**孤儿标签**存，名字带 \u0001/\u0002 控制字符前缀（见
// library_data.dart 的 _kRemarkPrefix）。代价是这条载体会躺在 tags 表里，
// 任何「遍历 tags」的界面都可能把它当标签显示出来。
//
// 这里钉住两件事：
//   ① 判据 isFolderRemarkTag / visibleTags 真能认出载体、也不误伤真标签；
//   ② 写了备注之后：标签云 kTags 数量不变，搜索窗里搜不出载体（也就不可能
//      把带控制字符的名字画到界面上）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/search_window.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(body: child),
);

/// 打开搜索窗并等防抖过去（与 search_window_test.dart 同一套）。
Future<void> openSearch(WidgetTester tester, String query) async {
  searchWindow.show(query: query);
  await tester.pumpWidget(host(const SearchLayer()));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    resetDemoState();
    searchWindow.hide();
  });
  tearDown(() {
    searchWindow.hide();
    resetDemoState();
  });

  /// tags 表里带控制字符的名字（= 备注载体）。
  List<String> carriers() => hub.lib.tags
      .map((Tag t) => t.name)
      .where((String n) => n.contains('\u0001'))
      .toList();

  test('判据：载体认得出，普通标签不误判，visibleTags 里没有载体', () {
    final NbFolder f = createFolder('备注判据');
    setFolderRemark(f.id, '这条只该存着');

    // 先证明载体真的在 tags 表里 —— 否则下面的断言全是空跑。
    final List<String> names = carriers();
    expect(names, isNotEmpty);
    for (final String n in names) {
      expect(isFolderRemarkTag(n), isTrue, reason: '载体没被认出来：$n');
      expect(visibleTags.any((Tag t) => t.name == n), isFalse);
    }

    // 真标签不能被误伤：种子里本来就有标签。
    final List<Tag> plain = hub.lib.tags.where((Tag t) => !isFolderRemarkTag(t.name)).toList();
    expect(plain, isNotEmpty);
    for (final Tag t in plain) {
      expect(isFolderRemarkTag(t.name), isFalse, reason: '真标签被当成载体：${t.name}');
    }
    expect(visibleTags.length, plain.length);
    expect(visibleTags.length, hub.lib.tags.length - names.length);
  });

  test('写了文件夹备注：标签云 kTags 的数量不变，也看不见它', () {
    final int before = kTags.length;
    final NbFolder f = createFolder('备注不进云');
    setFolderRemark(f.id, '私有备注不该露脸');

    expect(kTags.length, before);
    expect(
      kTags.any((dynamic t) => (t.name as String).contains('私有备注')),
      isFalse,
    );
    expect(
      kTags.any((dynamic t) => (t.name as String).contains('\u0001')),
      isFalse,
    );
  });

  testWidgets('搜备注正文：搜不到它，界面上也没有带控制字符的名字', (
    WidgetTester tester,
  ) async {
    final NbFolder f = createFolder('备注搜索');
    setFolderRemark(f.id, '私有备注不该露脸');
    expect(carriers(), isNotEmpty);

    // 查询只打「私有备注」：正文的尾巴不在查询里。搜索框自己会把查询词画出来
    // （那个 EditableText 也会被 find.text 命中），拿尾巴断言才不被它干扰。
    await openSearch(tester, '私有备注');

    // 没有任何命中：空态标题会照抄查询词，所以这里断言的是「正文尾巴没被画出来」。
    expect(find.textContaining('不该露脸'), findsNothing);
    // 载体名以 \u0001 / \u0002 开头：这种字符一个都不该出现在界面上。
    expect(find.textContaining('\u0001'), findsNothing);
    expect(find.textContaining('\u0002'), findsNothing);
  });

  testWidgets('搜 foldernote：搜不到载体', (WidgetTester tester) async {
    final NbFolder f = createFolder('备注搜索二');
    setFolderRemark(f.id, '载体里头塞了 foldernote 这个词');

    await openSearch(tester, 'foldernote');
    // 载体的名字里带控制字符：它任何一处被画出来，这里就会红。
    expect(find.textContaining('\u0001'), findsNothing);
    expect(find.textContaining('载体里头塞了'), findsNothing);
  });

  testWidgets('真标签照旧搜得到：这层守卫没有连真标签一起藏起来', (
    WidgetTester tester,
  ) async {
    // 反向护栏。搜索窗一次只跑一个查询（再 show 一次不会重跑），所以另起一条。
    final NbFolder f = createFolder('备注搜索三');
    setFolderRemark(f.id, '另一条备注');

    final String realTag = kTags.first.name;
    await openSearch(tester, realTag);

    expect(find.textContaining('没有找到'), findsNothing);
    // 输入框里的查询词 + 结果行里的标签名，至少两处。
    expect(find.textContaining(realTag), findsWidgets);
  });
}
