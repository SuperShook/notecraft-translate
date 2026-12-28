// 导出 / 导入用的「选文件 + 读写文本」门面。
//
// 设置窗只跟这个文件打交道；dart:io 与 file_selector 只在 library_export_io.dart
// 里出现，网页版落到 library_export_stub.dart（一律把原因写在返回值里，不抛异常）。
// 条件导入的写法照 app/lib/data/library_file.dart。
//
// 约定（四个函数一致）：
//   * error != null —— 这件事没做成（平台不支持、没权限、文件坏了）；
//   * path / text 为 null 且 error 为 null —— 用户自己取消了；
//   * 成功 —— 拿到 path / text，error 为 null。
export 'library_export_stub.dart' if (dart.library.io) 'library_export_io.dart';
