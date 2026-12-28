// 右键菜单：条目顺序、勾选态、可用态。
//
// 这些以前只能靠实机右键看 —— 宿主泵不起来。现在菜单项构造是纯函数，
// 可以直接断言「勾没勾」「能不能点」「顺序对不对」。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/menu/reader_menu.dart';
import 'package:notecraft/reader/theme/reader_chrome.dart';

const Chrome _c = Chrome(false);

ReaderMenuState _state({
  bool tocOpen = false,
  bool dark = false,
  bool noteJumpOpensBook = false,
  bool crossPageHandles = false,
  bool shotInk = false,
  bool shotHighlighter = false,
  bool shotUnderline = false,
  bool shotWavy = false,
  bool canUndo = false,
  bool canRedo = false,
}) =>
    ReaderMenuState(
      tocOpen: tocOpen,
      dark: dark,
      noteJumpOpensBook: noteJumpOpensBook,
      crossPageHandles: crossPageHandles,
      shotInk: shotInk,
      shotHighlighter: shotHighlighter,
      shotUnderline: shotUnderline,
      shotWavy: shotWavy,
      canUndo: canUndo,
      canRedo: canRedo,
    );

void main() {
  test('顶级条目顺序与 kReaderMenuLabels 一致', () {
    final List<PopupMenuEntry<String>> items =
        buildReaderMenuItems(_state(), _c);
    final List<String> labels = <String>[
      for (final PopupMenuEntry<String> e in items)
        if (e is PopupMenuItem<String> && e.value != null) e.value!,
    ];
    expect(labels.take(9).toList(), <String>[
      'bookmark',
      'toc',
      'view',
      'zoom',
      'font',
      'margin',
      'dark',
      'note-jump-opens-book',
      'cross-handles',
    ]);
  });

  test('勾选态跟着状态走：目录 / 深色', () {
    final List<PopupMenuEntry<String>> off =
        buildReaderMenuItems(_state(), _c);
    final List<PopupMenuEntry<String>> on = buildReaderMenuItems(
        _state(tocOpen: true, dark: true), _c);
    CheckedPopupMenuItem<String> pick(
            List<PopupMenuEntry<String>> items, String v) =>
        items.whereType<CheckedPopupMenuItem<String>>().firstWhere(
            (CheckedPopupMenuItem<String> e) => e.value == v);
    expect(pick(off, 'toc').checked, isFalse);
    expect(pick(on, 'toc').checked, isTrue);
    expect(pick(off, 'dark').checked, isFalse);
    expect(pick(on, 'dark').checked, isTrue);
  });

  test('撤销/重做的可用态跟着栈走', () {
    final List<PopupMenuEntry<String>> none =
        buildReaderMenuItems(_state(), _c);
    final List<PopupMenuEntry<String>> both = buildReaderMenuItems(
        _state(canUndo: true, canRedo: true), _c);
    PopupMenuItem<String> pick(
            List<PopupMenuEntry<String>> items, String v) =>
        items.whereType<PopupMenuItem<String>>().firstWhere(
            (PopupMenuItem<String> e) => e.value == v);
    expect(pick(none, 'undo').enabled, isFalse);
    expect(pick(none, 'redo').enabled, isFalse);
    expect(pick(both, 'undo').enabled, isTrue);
    expect(pick(both, 'redo').enabled, isTrue);
  });

  test('四个截图开关各自独立，互不影响', () {
    final List<PopupMenuEntry<String>> items = buildReaderMenuItems(
        _state(shotInk: true, shotWavy: true), _c);
    CheckedPopupMenuItem<String> pick(String v) =>
        items.whereType<CheckedPopupMenuItem<String>>().firstWhere(
            (CheckedPopupMenuItem<String> e) => e.value == v);
    expect(pick('shot-ink').checked, isTrue);
    expect(pick('shot-highlighter').checked, isFalse);
    expect(pick('shot-underline').checked, isFalse);
    expect(pick('shot-wavy').checked, isTrue);
  });

  test('菜单项高度统一 34（否则切换时菜单会跳）', () {
    final List<PopupMenuEntry<String>> items =
        buildReaderMenuItems(_state(), _c);
    for (final PopupMenuEntry<String> e in items) {
      if (e is PopupMenuItem<String>) expect(e.height, kMenuItemHeight);
      if (e is CheckedPopupMenuItem<String>) expect(e.height, kMenuItemHeight);
    }
  });
}