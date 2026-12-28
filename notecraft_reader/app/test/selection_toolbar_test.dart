// SelectionToolbar 的控件测试：锁两件事 ——
// 夹边算法（placeToolbar 是纯函数，直接喂数字断言）与「点哪个交哪个值」。
// 不锁像素：配色与排版在宿主里看。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';

const ReaderPalette light = ReaderPalette(false);

/// 一块足够大的画布，默认参数下工具条 224×75 放得下。
const Size bigBounds = Size(800, 600);

Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// 把工具条放进真正的 Stack 里 —— 它返回的是 Positioned，
/// 脱离 Stack 直接 pump 会抛 ParentDataWidget 断言。
Widget stacked({
  Offset anchor = const Offset(100, 100),
  Size bounds = bigBounds,
  ValueChanged<SelectionAction>? onAction,
  ValueChanged<Color>? onColor,
  VoidCallback? onDismiss,
  Color? selectedColor,
  double scale = 1.0,
}) {
  return host(
    SizedBox(
      width: bounds.width,
      height: bounds.height,
      child: Stack(
        children: <Widget>[
          SelectionToolbar(
            anchor: anchor,
            bounds: bounds,
            palette: light,
            onAction: onAction ?? (SelectionAction _) {},
            onColor: onColor ?? (Color _) {},
            onDismiss: onDismiss ?? () {},
            selectedColor: selectedColor,
            scale: scale,
          ),
        ],
      ),
    ),
  );
}

void main() {
  group('placeToolbar 夹边', () {
    const Size size = kSelectionToolbarSize;

    test('默认尺寸 = 224×75', () {
      expect(size, const Size(224, 75));
    });

    test('1 · 空间足够时落在 anchor 右下 +8', () {
      final Offset at = placeToolbar(
        anchor: const Offset(100, 200),
        bounds: bigBounds,
        size: size,
      );
      expect(at, const Offset(108, 208));
    });

    test('2 · 右边装不下 → 翻到 anchor 左侧', () {
      // 600 + 8 + 224 = 832 > 800，右侧装不下；左侧 600 - 224 - 8 装得下。
      final Offset at = placeToolbar(
        anchor: const Offset(600, 200),
        bounds: bigBounds,
        size: size,
      );
      expect(at.dx, 600 - size.width - 8);
      expect(at.dy, 208);
    });

    test('3 · 下边装不下 → 翻到 anchor 上方', () {
      // 550 + 8 + 75 = 633 > 600，下方装不下；上方 550 - 75 - 8 装得下。
      final Offset at = placeToolbar(
        anchor: const Offset(100, 550),
        bounds: bigBounds,
        size: size,
      );
      expect(at.dx, 108);
      expect(at.dy, 550 - size.height - 8);
    });

    test('4 · 右边装不下且左侧也越界 → 贴右缘内缩 4', () {
      // 700 + 8 + 224 = 932 > 800，翻左侧：700 - 224 - 8 = 468，装得下。
      final Offset tucked = placeToolbar(
        anchor: const Offset(700, 200),
        bounds: bigBounds,
        size: size,
      );
      expect(tucked, const Offset(468, 208));

      // anchor 直接落在画布外（选区末尾在右缘之外）：翻左侧也越界，只能贴边内缩。
      final Offset pinned = placeToolbar(
        anchor: const Offset(900, 200),
        bounds: bigBounds,
        size: size,
      );
      expect(pinned.dx, bigBounds.width - size.width - 4);
    });

    test('5 · 四角都越界 → 落位仍在 bounds 内且不小于 4', () {
      final Offset at = placeToolbar(
        anchor: const Offset(900, 700),
        bounds: bigBounds,
        size: size,
      );
      expect(at.dx, bigBounds.width - size.width - 4);
      expect(at.dy, bigBounds.height - size.height - 4);
      expect(at.dx, greaterThanOrEqualTo(4));
      expect(at.dy, greaterThanOrEqualTo(4));
      expect(at.dx + size.width, lessThanOrEqualTo(bigBounds.width));
      expect(at.dy + size.height, lessThanOrEqualTo(bigBounds.height));
    });

    test('6 · bounds 比工具条还小 → clamp 到 4，不出负数', () {
      final Offset at = placeToolbar(
        anchor: const Offset(90, 40),
        bounds: const Size(100, 50),
        size: size,
      );
      expect(at, const Offset(4, 4));
    });

    test('7 · anchor 贴左上角 → 仍是右下 8，不压出外边距', () {
      final Offset at = placeToolbar(
        anchor: Offset.zero,
        bounds: bigBounds,
        size: size,
      );
      expect(at, const Offset(8, 8));
    });
  });

  group('SelectionToolbar 渲染', () {
    testWidgets('8 · 7 个工具按钮 + 8 个色块', (WidgetTester tester) async {
      await tester.pumpWidget(stacked());
      expect(find.byType(IconButton), findsNWidgets(7));
      // 色块带 Key，逐个点得到 —— MaterialApp 自己也会造 GestureDetector，
      // 全量数 byType 会把这层壳一起算进来。
      final Finder swatches = find.byWidgetPredicate(
        (Widget w) =>
            w is GestureDetector &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('selection-swatch-'),
      );
      expect(swatches, findsNWidgets(8));
      for (int i = 0; i < selectionColorPresets.length; i++) {
        expect(
          find.byKey(ValueKey<String>('selection-swatch-$i')),
          findsOneWidget,
        );
      }
      expect(selectionColorPresets.length, 8);
      expect(SelectionAction.values.length, 7);
    });

    testWidgets('9 · 颜色预设 = 既有四色 + 四个柔和色，且彼此不重复',
        (WidgetTester tester) async {
      expect(selectionColorPresets.take(4).toList(), highlightColorPresets);
      expect(selectionColorPresets.toSet().length, 8);
    });

    testWidgets('10 · 点第 3 个工具回调波浪线', (WidgetTester tester) async {
      final List<SelectionAction> got = <SelectionAction>[];
      await tester.pumpWidget(stacked(onAction: got.add));
      await tester.tap(find.byType(IconButton).at(2));
      await tester.pump();
      expect(got.length, 1);
      expect(SelectionAction.values[2], SelectionAction.wavy);
      expect(got.single, SelectionAction.wavy);
    });

    testWidgets('11 · 7 个按钮按序交出全部动作', (WidgetTester tester) async {
      final List<SelectionAction> got = <SelectionAction>[];
      await tester.pumpWidget(stacked(onAction: got.add));
      for (int i = 0; i < SelectionAction.values.length; i++) {
        await tester.tap(find.byType(IconButton).at(i));
      }
      await tester.pump();
      expect(got, SelectionAction.values);
    });

    testWidgets('12 · 点第 5 个色块回调那个预设色', (WidgetTester tester) async {
      final List<Color> got = <Color>[];
      await tester.pumpWidget(stacked(onColor: got.add));
      await tester.tap(find.byKey(const ValueKey<String>('selection-swatch-4')));
      await tester.pump();
      expect(got.length, 1);
      expect(got.single, selectionColorPresets[4]);
    });

    testWidgets('13 · 每次点色块都只回调一次，且颜色对得上',
        (WidgetTester tester) async {
      final List<Color> got = <Color>[];
      await tester.pumpWidget(stacked(onColor: got.add));
      for (int i = 0; i < selectionColorPresets.length; i++) {
        await tester.tap(find.byKey(ValueKey<String>('selection-swatch-$i')));
      }
      await tester.pump();
      expect(got, selectionColorPresets);
    });

    testWidgets('14 · 选中色块时落位与纯函数一致（scale 参与夹边）',
        (WidgetTester tester) async {
      await tester.pumpWidget(stacked(
        anchor: const Offset(780, 580),
        scale: 1.5,
      ));
      final Offset expected = placeToolbar(
        anchor: const Offset(780, 580),
        bounds: bigBounds,
        size: Size(kSelectionToolbarSize.width * 1.5,
            kSelectionToolbarSize.height * 1.5),
      );
      final Rect rect = tester.getRect(
        find
            .ancestor(
              of: find.byType(IconButton).first,
              matching: find.byType(Container),
            )
            .first,
      );
      expect(rect.left, expected.dx);
      expect(rect.top, expected.dy);
      expect(rect.width, kSelectionToolbarSize.width * 1.5);
      expect(rect.height, kSelectionToolbarSize.height * 1.5);
    });

    testWidgets('15 · 工具条外面按一下 → onDismiss 被叫到，里面点不叫',
        (WidgetTester tester) async {
      int dismissed = 0;
      await tester.pumpWidget(stacked(
        anchor: const Offset(100, 100),
        onDismiss: () => dismissed++,
      ));
      await tester.tap(find.byType(IconButton).first);
      await tester.pump();
      expect(dismissed, 0);
      await tester.tapAt(const Offset(700, 500));
      await tester.pump();
      expect(dismissed, 1);
    });
  });

  group('源码约束', () {
    test('16 · SelectionToolbar 类里没有 Color(0x…) 字面量', () {
      final String src =
          File('lib/reader/shell/shell_chrome.dart').readAsStringSync();
      final int start = src.indexOf('class SelectionToolbar');
      expect(start, greaterThanOrEqualTo(0));
      // 从类声明点到文件末尾：本任务只许在文件末尾追加分节，
      // 所以「类之后的部分」正好覆盖这个控件自己的全部实现。
      final String body = src.substring(start);
      final Iterable<RegExpMatch> hits = RegExp(r'Color\(0x').allMatches(body);
      expect(hits, isEmpty);
    });
  });
}
