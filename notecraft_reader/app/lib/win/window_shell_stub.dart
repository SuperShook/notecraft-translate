// Notecraft · 窗口外壳（网页/移动端的空实现）
//
// 网页上没有「应用窗口」这个东西 —— 浏览器只给一个标签页，最小化/最大化
// 是浏览器自己管的事。所以这一份全部是空操作，只保证 API 形状与桌面版一致，
// 让调用方（顶栏）不用到处写 if。
//
// 之所以要两份实现而不是一份加 if：`window_manager` 包里 `import 'dart:io'`，
// 在网页上 import 它直接编译失败。选择哪一份由 window_shell.dart 的条件
// 导入决定（`if (dart.library.io)`），编译期就分开了。

import 'package:flutter/material.dart';

/// 当前平台有没有「应用窗口」可控。
const bool windowShellAvailable = false;

/// 桌面版会在这里等窗口就绪；网页版什么都不用等。
Future<void> windowShellInit() async {}

bool get windowShellMaximized => false;

Future<void> windowShellMinimize() async {}

Future<void> windowShellToggleMaximize() async {}

Future<void> windowShellClose() async {}

/// 桌面版会在关窗之前跑这个回调（把库写盘）。
///
/// 网页版不持久化（见 data/library_file_stub.dart），所以这里连回调都不存 ——
/// 存了也没人会在关窗时调它，留着只会让人误以为网页版会存盘。
void windowShellSetBeforeClose(Future<void> Function()? fn) {}

void windowShellAddListener(VoidCallback listener) {}

void windowShellRemoveListener(VoidCallback listener) {}

/// 拖这块区域能移动窗口。网页上窗口归浏览器管，原样返回。
Widget windowDragArea({required Widget child}) => child;
