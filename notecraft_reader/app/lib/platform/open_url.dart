// Notecraft · 打开外部链接（条件导入的入口）
//
// 打开链接在桌面版是叫起系统默认浏览器 —— 那要用 dart:io 的 Process，
// 而网页版没有 dart:io。所以按平台分开选实现：
//
//   dart.library.io   → open_url_io.dart   （Process.run 叫系统命令）
//   其它（网页）      → open_url_stub.dart （恒返回 false）
//
// 为什么把实现留在 app 侧而不是 core：core 的 barrel 会被 web 构建整包拉进来，
// 里面只要 export 一个 import 'dart:io' 的文件，flutter build web 就当场失败。
// 与 library_file.dart / win/window_shell.dart 是同一套办法。
//
// 调用方只 import 这一个文件，不必自己判断平台。
export 'open_url_stub.dart' if (dart.library.io) 'open_url_io.dart';
