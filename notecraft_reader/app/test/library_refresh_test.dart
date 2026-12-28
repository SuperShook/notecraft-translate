// Notecraft · 整库被换掉之后，界面自己重画
//
// 背景：LibraryHub 刻意不是 ChangeNotifier（改完数据由调用方自己 setState）。
// 那条约定对「改一个字段」是对的，但**整库被换掉**的时候没人通知界面 ——
// 导入 / 重新载入 / 撤销删除之后，顶栏、左栏、书架、开始页全都还显示旧库的
// 内容，直到用户切一下区或重启。用户会以为导入失败。
//
// 修法：hub.generation 这条只读信号（只在 adopt / reset 里动）+ 外壳订阅它。
// 这个文件盯三件事：
//   ① 换了库，界面**不点任何东西**就变；
//   ② 普通写库**不**动这条信号（动了就退回「两个真相」）；
//   ③ reset 也算换库（它重新装一遍种子）。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/app_shell.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft_core/notecraft_core.dart';

/// 把当前库复制一份出来：encode → decode 得到的是**另一个对象**。
///
/// 这样「换库」才是真的换了一个库对象，而不是在原地改自己手里那个 ——
/// 后者就算不通知界面也可能歪打正着地显示对了。
Library copyOfHubLibrary() =>
    LibraryCodec.decode(jsonDecode(snapshotLibrary()) as Map<String, dynamic>);

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  /// 摆到书架：开始页 → 点左栏「书架」。
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const NotecraftApp());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('书架').first);
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('换库之后界面自己重画', () {
    testWidgets('导入之后书架自己变：不点任何东西，新文件夹名就在屏幕上', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);

      // 改的是一张**文件夹卡**的名字：文件夹卡永远画在书架最上面那一排，
      // 位置与渲染都是确定的（书名的显隐要看记忆位置排到哪儿，拿它做断言
      // 容易测到「没渲染」而不是「没刷新」）。为什么不挑系统文件夹：它的
      // 名字在左栏也出现一次，findsNothing 会因为它而假失败。
      final BookFolder target = hub.lib.folders.firstWhere(
        (BookFolder f) => !f.system,
      );
      final String oldName = target.name;
      expect(
        find.text(oldName),
        findsWidgets,
        reason: '改名前的文件夹名得先在屏幕上，否则下面两条断言是空的',
      );

      final Library copy = copyOfHubLibrary();
      copy.folders.firstWhere((BookFolder f) => f.id == target.id).name =
          '换库之后的新文件夹名';

      // 这就是「导入」那一步：整份换库。界面这边**没有任何人 setState**，
      // 全靠外壳订阅的那条信号。
      hub.adopt(copy);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.text(oldName),
        findsNothing,
        reason: '换库之后旧文件夹名还在屏幕上 —— 界面没跟着换库走',
      );
      expect(find.text('换库之后的新文件夹名'), findsWidgets);
    });

    testWidgets('普通写库不动换库信号：bump 只在整库被换掉时发生', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      final Notebook nb = hub.lib.notebooks.first;
      final int before = hub.generation.value;

      // 两次**真的改到了东西**的普通写库（返回 false = 没变，那这条用例就空了）。
      final int rating = nb.rating == 5 ? 4 : 5;
      expect(hub.svc.setRating(nb.id, rating), isTrue);
      expect(hub.svc.renameNotebook(nb.id, '${nb.name}·改'), isTrue);
      await tester.pump();

      expect(
        hub.generation.value,
        before,
        reason: '普通写库 bump 了换库信号 —— 那就成了两个真相（谁该 setState 说不清）',
      );

      // 整库换掉才动，而且一次就动一格。
      hub.adopt(copyOfHubLibrary());
      expect(hub.generation.value, before + 1);
    });

    test('reset 也算换库：它会重新装一遍种子', () {
      final int before = hub.generation.value;
      resetDemoState();
      expect(hub.generation.value, before + 1);
    });
  });
}
