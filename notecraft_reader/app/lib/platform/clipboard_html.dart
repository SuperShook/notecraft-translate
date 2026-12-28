// Notecraft · 读剪贴板里的 CF_HTML（条件导入的入口）
//
// 桌面版要用 dart:ffi 调 user32/kernel32 直接读剪贴板里的 HTML Format（CF_HTML），
// 而网页版没有 dart:ffi、也没有 Windows 剪贴板。所以按平台分开选实现：
//
//   dart.library.io   → clipboard_html_io.dart   （FFI 直读 CF_HTML）
//   其它（网页）      → clipboard_html_stub.dart （恒返回 null，走纯文本兜底）
//
// 为什么把实现留在 app 侧而不是 core：core 的 barrel 会被 web 构建整包拉进来，
// 里面只要 export 一个 import 'dart:ffi' 的文件，flutter build web 就当场失败。
// 与 library_file.dart / open_url.dart 是同一套办法。
//
// 调用方只 import 这一个文件，不必自己判断平台。
export 'clipboard_html_stub.dart' if (dart.library.io) 'clipboard_html_io.dart';
