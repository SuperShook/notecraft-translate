// Notecraft · 库持久化（网页版：故意什么都不做）
//
// 网页版**不持久化**，两个理由：
//   1) 静态服务器的截图对照是逐像素比种子的 —— 一旦把库存进浏览器存储，
//      上一次浏览留下的星级/标签会让下一次截图整体漂移，验收就失去基准；
//   2) 桌面才是产品形态。这个库最终要指向用户磁盘上的真实书文件，网页版
//      没有那个文件系统，存一份「指向 D:\\Notecraft\\书库」的假路径毫无意义。
//
// 所以这份实现全部是空操作，只保证 API 形状与 library_file_io.dart 完全一致，
// 让 main.dart 与测试不用到处写 if。

import 'package:flutter/foundation.dart';
import 'package:notecraft_core/notecraft_core.dart';

class LibraryFile {
  LibraryFile._();

  /// 网页版永远「读不到」—— 调用方会照旧从种子重建。
  static Future<Library?> load() async => null;

  /// 记下取库的 getter 并开始轮询。网页版不轮询。
  static void attach(Library Function() getLibrary) {}

  /// 立刻写一次并等写完。网页版无事可做。
  static Future<void> flush() async {}

  /// 库文件的落盘路径。网页版没有，恒为 null。
  static String? get path => null;

  static String? get lastError => null;

  /// 网页版从来没接过持久化（见本文件开头那两条理由）。
  static bool get attached => false;

  /// 网页版没写过盘，也就没有「上次写盘时刻」。
  static DateTime? get lastSavedAt => null;

  /// 网页版写盘次数恒为 0。
  static int get writeCount => 0;

  /// 测试钩子：桌面版用它把落盘目录指到临时目录。网页版无事可做。
  @visibleForTesting
  static void overrideDirectoryForTest(String? dir) {}

  /// 测试钩子：停掉轮询定时器。网页版没有定时器。
  @visibleForTesting
  static void detachForTest() {}

  /// 测试钩子：让写盘失败。网页版本来就不写盘，无事可做。
  @visibleForTesting
  static void failWritesForTest(bool fail) {}

  /// 测试钩子：成功写盘的次数。网页版恒为 0。
  @visibleForTesting
  static int get writeCountForTest => 0;

  /// 测试钩子：清零写盘计数。网页版无事可做。
  @visibleForTesting
  static void resetWriteCountForTest() {}
}
