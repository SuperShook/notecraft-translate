// 手动目录页选择器：解析规则（用户真正会打的东西）+ 对话框行为。
//
// 两件事分得很清：
// 1. parsePageSpec 是纯函数，30 条用例把"用户可能打出来的写法"钉死；
// 2. 对话框的 widget test 一律注入假渲染函数 —— 测试进程里不加载 pdfium，
//    所以这些断言是确定的，不需要真的 PDF 文件。
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/pdf_thumb.dart';
import 'package:toc_app/toc_page_picker.dart';

// ---------------------------------------------------------------- 假渲染

PdfThumbData _fakeData(int pageIndex) {
  final Uint8List rgb = Uint8List(8 * 12 * 3);
  for (int i = 0; i < rgb.length; i++) {
    rgb[i] = (pageIndex * 7 + i) % 256;
  }
  return PdfThumbData(width: 8, height: 12, rgb: rgb);
}

Future<PdfThumbData> _fakeRender(String pdfPath, int pageIndex, double dpi) async =>
    _fakeData(pageIndex);

// ---------------------------------------------------------------- 帮助

void _check(String input, int pageCount, List<int> expected) {
  expect(
    parsePageSpec(input, pageCount: pageCount),
    expected,
    reason: '输入「$input」，共 $pageCount 页',
  );
}

const ValueKey<String> _fieldKey = ValueKey<String>('toc-pick-field');
const ValueKey<String> _okKey = ValueKey<String>('toc-pick-ok');
const ValueKey<String> _cancelKey = ValueKey<String>('toc-pick-cancel');
const ValueKey<String> _noTocKey = ValueKey<String>('toc-pick-no-toc');
const ValueKey<String> _noTocHintKey = ValueKey<String>('toc-pick-no-toc-hint');
const ValueKey<String> _hintKey = ValueKey<String>('toc-pick-hint');
const ValueKey<String> _gridKey = ValueKey<String>('toc-pick-grid');
const ValueKey<String> _previewKey = ValueKey<String>('toc-pick-preview');

String _fieldText(WidgetTester tester) {
  final TextField field = tester.widget<TextField>(find.byKey(_fieldKey));
  return field.controller!.text;
}

/// 对话框里有转圈动画，pumpAndSettle 会一直转；这里按时长硬推。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 80)),
  );
  await tester.pump();
}

class _PickerResult {
  /// 三种结局都在这里：null = 取消 / 点遮罩。
  TocPagePickerResult? value;
  bool returned = false;
}

/// 按应用真实窗口尺寸（1100×820）打开选择器。
Future<_PickerResult> _openPicker(
  WidgetTester tester, {
  int pageCount = 60,
  List<int> initialPages = const <int>[],
}) async {
  tester.view.physicalSize = const Size(1100, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final _PickerResult result = _PickerResult();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (BuildContext ctx) => ElevatedButton(
              onPressed: () async {
                result.value = await showTocPagePicker(
                  ctx,
                  pdfPath: 'book.pdf',
                  pageCount: pageCount,
                  initialPages: initialPages,
                  render: _fakeRender,
                );
                result.returned = true;
              },
              child: const Text('打开选择器'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开选择器'));
  await _settle(tester);
  return result;
}

Future<void> _tapPage(WidgetTester tester, int page) async {
  await tester.tap(find.byKey(ValueKey<String>('toc-pick-$page')));
  await tester.pump();
}

void main() {
  group('parsePageSpec · 基本形式', () {
    test('单个页码 11', () => _check('11', 60, <int>[11]));

    test('短横线区间 11-13', () => _check('11-13', 60, <int>[11, 12, 13]));

    test('逗号分隔 11,13（中间不连续的两页）', () => _check('11,13', 60, <int>[11, 13]));

    test('区间 + 单页混排 11-13,15', () => _check('11-13,15', 60, <int>[11, 12, 13, 15]));

    test('两个区间 11-13,15-16', () => _check('11-13,15-16', 60, <int>[11, 12, 13, 15, 16]));

    test('前后空白  " 11 "', () => _check('  11  ', 60, <int>[11]));

    test('逗号两侧空白  " 11 , 13 "', () => _check(' 11 , 13 ', 60, <int>[11, 13]));

    test('空格当分隔符 11 13', () => _check('11 13', 60, <int>[11, 13]));

    test('换行当分隔符', () => _check('11-13\n15', 60, <int>[11, 12, 13, 15]));
  });

  group('parsePageSpec · 全角与中文标点', () {
    test('全角数字 １１', () => _check('１１', 60, <int>[11]));

    test('全角数字与全角连字符 １１－１３', () => _check('１１－１３', 60, <int>[11, 12, 13]));

    test('全角逗号 11，13', () => _check('11，13', 60, <int>[11, 13]));

    test('顿号 11、13', () => _check('11、13', 60, <int>[11, 13]));

    test('长破折号 11—13', () => _check('11—13', 60, <int>[11, 12, 13]));

    test('en dash 11–13', () => _check('11–13', 60, <int>[11, 12, 13]));

    test('波浪号 11~13', () => _check('11~13', 60, <int>[11, 12, 13]));

    test('全角波浪号 11～13', () => _check('11～13', 60, <int>[11, 12, 13]));

    test('连写两个连字符 11--13', () => _check('11--13', 60, <int>[11, 12, 13]));

    test('尾随连字符（还没打完）11-', () => _check('11-', 60, <int>[11]));

    test('页码后带汉字 11页', () => _check('11页', 60, <int>[11]));
  });

  group('parsePageSpec · 倒序 / 重复 / 越界 / 垃圾', () {
    test('倒序区间 13-11 按 11-13 处理', () => _check('13-11', 60, <int>[11, 12, 13]));

    test('重复页 11,11,11 去重', () => _check('11,11,11', 60, <int>[11]));

    test('重叠区间 11-13,12 去重', () => _check('11-13,12', 60, <int>[11, 12, 13]));

    test('乱序输入按升序返回 15,11,13', () => _check('15,11,13', 60, <int>[11, 13, 15]));

    test('空字符串', () => _check('', 60, <int>[]));

    test('只有空白', () => _check('   ', 60, <int>[]));

    test('纯英文垃圾 abc', () => _check('abc', 60, <int>[]));

    test('中文垃圾 目录页在哪', () => _check('目录页在哪', 60, <int>[]));

    test('标点垃圾 ，、-', () => _check('，、-', 60, <int>[]));

    test('0 号页被丢弃（页码 1 起）', () => _check('0', 60, <int>[]));

    test('0-3 裁到 1-3', () => _check('0-3', 60, <int>[1, 2, 3]));

    test('超出页数的单页 61（60 页书）', () => _check('61', 60, <int>[]));

    test('部分越界区间 1-999 裁到 1..60', () {
      final List<int> pages = parsePageSpec('1-999', pageCount: 60);
      expect(pages.length, 60);
      expect(pages.first, 1);
      expect(pages.last, 60);
    });

    test('整段越界区间 999-1000', () => _check('999-1000', 60, <int>[]));

    test('pageCount 为 0 时一律返回空', () => _check('11', 0, <int>[]));

    test('超长数字不抛异常', () => _check('99999999999', 60, <int>[]));

    test('有效页与垃圾混排只取有效页 abc 11 xyz', () {
      _check('abc 11 xyz', 60, <int>[11]);
    });
  });

  group('formatPageSpec · 回写输入框的写法', () {
    test('[11,12,13,15] -> 11-13,15', () {
      expect(formatPageSpec(<int>[11, 12, 13, 15]), '11-13,15');
    });

    test('[11,12] 两页不折成区间', () {
      expect(formatPageSpec(<int>[11, 12]), '11,12');
    });

    test('空集 -> 空串', () {
      expect(formatPageSpec(<int>[]), '');
    });

    test('去重并升序后折叠', () {
      expect(formatPageSpec(<int>[15, 11, 13, 12, 12]), '11-13,15');
    });

    test('写出去再读回来是同一个集合（往返）', () {
      const List<int> pages = <int>[3, 4, 5, 9, 12, 13, 40, 41, 42];
      expect(
        parsePageSpec(formatPageSpec(pages), pageCount: 60),
        pages,
      );
    });
  });

  group('TocPagePickerResult · 结局区分', () {
    test('pages 构造带上页号，bookHasNoToc 为 false', () {
      const TocPagePickerResult r = TocPagePickerResult.pages(<int>[11, 12]);
      expect(r.pages, <int>[11, 12]);
      expect(r.bookHasNoToc, isFalse);
    });

    test('noToc 构造页为空，bookHasNoToc 为 true', () {
      const TocPagePickerResult r = TocPagePickerResult.noToc();
      expect(r.pages, isEmpty);
      expect(r.bookHasNoToc, isTrue);
    });

    test('"没有目录"不等于"选了空页"：两种结局不相等', () {
      expect(
        const TocPagePickerResult.noToc(),
        isNot(const TocPagePickerResult.pages(<int>[])),
      );
      expect(
        const TocPagePickerResult.pages(<int>[11]),
        const TocPagePickerResult.pages(<int>[11]),
      );
    });
  });

  group('TocPagePickerDialog · 交互', () {
    testWidgets('打开后：提示语、页码输入框、缩略图墙、已选计数都在', (
      WidgetTester tester,
    ) async {
      await _openPicker(tester);

      expect(find.byKey(_hintKey), findsOneWidget);
      expect(
        find.text('翻到印着「目录 / Contents」的那几页，点选（可多选），也可以直接输入页码，如 11-13。'),
        findsOneWidget,
      );
      expect(find.byKey(_fieldKey), findsOneWidget);
      expect(find.byKey(_gridKey), findsOneWidget);
      expect(find.byKey(_previewKey), findsOneWidget);
      expect(find.text('已选 0 页'), findsOneWidget);
      expect(find.text('手动选择目录页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('点缩略图加入选中，再点一次取消；输入框跟着变', (
      WidgetTester tester,
    ) async {
      await _openPicker(tester);
      expect(_fieldText(tester), '');

      await _tapPage(tester, 11);
      expect(find.text('已选 1 页'), findsOneWidget);
      expect(_fieldText(tester), '11');

      await _tapPage(tester, 11);
      expect(find.text('已选 0 页'), findsOneWidget);
      expect(_fieldText(tester), '');
      expect(tester.takeException(), isNull);
    });

    testWidgets('连点 11/12/13：输入框折成 11-13', (WidgetTester tester) async {
      await _openPicker(tester);

      await _tapPage(tester, 11);
      await _tapPage(tester, 12);
      await _tapPage(tester, 13);

      expect(find.text('已选 3 页'), findsOneWidget);
      expect(_fieldText(tester), '11-13');
    });

    testWidgets('点选后用手键输入也会反过来改选中集（双向同步）', (
      WidgetTester tester,
    ) async {
      await _openPicker(tester);

      await _tapPage(tester, 11);
      await _tapPage(tester, 12);
      await _tapPage(tester, 13);
      expect(_fieldText(tester), '11-13');

      await tester.enterText(find.byKey(_fieldKey), '12,13');
      await tester.pump();
      expect(find.text('已选 2 页'), findsOneWidget);
      expect(_fieldText(tester), '12,13');
    });

    testWidgets('输入 11-13 后点确定，返回 [11,12,13]', (WidgetTester tester) async {
      final _PickerResult result = await _openPicker(tester);

      await tester.enterText(find.byKey(_fieldKey), '11-13');
      await tester.pump();
      expect(find.text('已选 3 页'), findsOneWidget);

      await tester.tap(find.byKey(_okKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(result.returned, isTrue);
      expect(result.value?.pages, <int>[11, 12, 13]);
      expect(result.value?.bookHasNoToc, isFalse);
    });

    testWidgets('点取消返回 null', (WidgetTester tester) async {
      final _PickerResult result = await _openPicker(tester);
      await _tapPage(tester, 11);

      await tester.tap(find.byKey(_cancelKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(result.returned, isTrue);
      expect(result.value, isNull);
    });

    testWidgets('点「这本书没有目录」：bookHasNoToc 为 true、pages 为空，且不必先选页', (
      WidgetTester tester,
    ) async {
      final _PickerResult result = await _openPicker(tester);
      expect(find.text('已选 0 页'), findsOneWidget);
      expect(find.byKey(_noTocKey), findsOneWidget);
      expect(
        find.text('如果这本书真的没有目录页，点这里直接结束，不再花时间扫描找目录。'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(_noTocKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(result.returned, isTrue);
      expect(result.value, isNotNull);
      expect(result.value!.bookHasNoToc, isTrue);
      expect(result.value!.pages, isEmpty);
    });

    testWidgets('已选页后点「这本书没有目录」：仍按"没有目录"返回，选中的页不算数', (
      WidgetTester tester,
    ) async {
      final _PickerResult result = await _openPicker(tester);
      await _tapPage(tester, 11);
      await _tapPage(tester, 12);
      expect(find.text('已选 2 页'), findsOneWidget);

      await tester.tap(find.byKey(_noTocKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(result.returned, isTrue);
      expect(result.value!.bookHasNoToc, isTrue);
      expect(result.value!.pages, isEmpty);
    });

    testWidgets('initialPages 回填：输入框与计数对上，确定原样返回', (
      WidgetTester tester,
    ) async {
      final _PickerResult result = await _openPicker(
        tester,
        initialPages: <int>[15, 13, 12, 11, 11, 999],
      );

      expect(_fieldText(tester), '11-13,15');
      expect(find.text('已选 4 页'), findsOneWidget);

      await tester.tap(find.byKey(_okKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(result.value?.pages, <int>[11, 12, 13, 15]);
      expect(result.value?.bookHasNoToc, isFalse);
    });

    testWidgets('输入垃圾不清空已选的有效页，也不崩', (WidgetTester tester) async {
      await _openPicker(tester);

      await tester.enterText(find.byKey(_fieldKey), '11-13');
      await tester.pump();
      expect(find.text('已选 3 页'), findsOneWidget);

      await tester.enterText(find.byKey(_fieldKey), 'abc');
      await tester.pump();
      expect(find.text('已选 0 页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('没选任何页时"确定"不可点', (WidgetTester tester) async {
      await _openPicker(tester);
      final FilledButton ok = tester.widget<FilledButton>(find.byKey(_okKey));
      expect(ok.onPressed, isNull);

      await _tapPage(tester, 7);
      final FilledButton after = tester.widget<FilledButton>(find.byKey(_okKey));
      expect(after.onPressed, isNotNull);
    });

    testWidgets('1100×820：不溢出，关键控件都在窗口内', (WidgetTester tester) async {
      await _openPicker(tester);
      expect(tester.takeException(), isNull);

      const Size window = Size(1100, 820);
      for (final ValueKey<String> key in <ValueKey<String>>[
        _hintKey,
        _noTocKey,
        _noTocHintKey,
        _fieldKey,
        _okKey,
        _cancelKey,
      ]) {
        final Rect r = tester.getRect(find.byKey(key));
        expect(r.width, greaterThan(0), reason: key.value);
        expect(r.left, greaterThanOrEqualTo(0), reason: key.value);
        expect(r.top, greaterThanOrEqualTo(0), reason: key.value);
        expect(r.right, lessThanOrEqualTo(window.width), reason: key.value);
        expect(r.bottom, lessThanOrEqualTo(window.height), reason: key.value);
      }

      // 三个动作按钮互不重叠，且「没有目录」按钮与后果说明同一行、说明在它右边。
      final Rect noToc = tester.getRect(find.byKey(_noTocKey));
      final Rect cancel = tester.getRect(find.byKey(_cancelKey));
      final Rect ok = tester.getRect(find.byKey(_okKey));
      expect(noToc.overlaps(cancel), isFalse);
      expect(cancel.overlaps(ok), isFalse);
      expect(
        tester.getRect(find.byKey(_noTocHintKey)).left,
        greaterThanOrEqualTo(noToc.right),
      );

      final Rect grid = tester.getRect(find.byKey(_gridKey));
      final Rect preview = tester.getRect(find.byKey(_previewKey));
      expect(grid.height, greaterThan(200));
      expect(preview.height, greaterThan(200));
      expect(preview.left, greaterThan(grid.right - 2));
    });
  });
}
