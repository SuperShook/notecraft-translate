// Notecraft · 库持久化（条件导入的入口）
//
// 库要落到磁盘上，但桌面版用的 dart:io 在网页上不存在。所以按平台分开选实现：
//
//   dart.library.io   → library_file_io.dart   （真的读写 library.json）
//   其它（网页）      → library_file_stub.dart （全是空操作）
//
// 为什么不把实现塞进 core 包：core 的 barrel 会被 app 的 web 构建整包拉进来，
// 里面只要 export 一个 import 'dart:io' 的文件，`flutter build web` 就当场
// 编译失败。dart:io 只能留在 app 侧，再用条件导入把网页挡在编译期之外 ——
// 和 win/window_shell.dart 是同一套办法。
//
// 调用方只 import 这一个文件，不必自己判断平台。

export 'library_file_stub.dart' if (dart.library.io) 'library_file_io.dart';
