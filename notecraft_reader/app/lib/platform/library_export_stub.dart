/// 网页 / 其它没有 dart:io 的平台：导出到任意文件做不到。
///
/// 函数名与签名必须和 [library_export_io.dart] 一模一样 —— 差一个参数
/// `flutter build web --release` 就直接失败。
const String _kNoPicker = '这个平台打不开系统文件对话框（网页版没有本地路径）';
const String _kNoFile = '这个平台不能读写本地文件';

Future<({String? path, String? error})> pickExportPath(String suggestedName) async =>
    (path: null, error: _kNoPicker);

Future<({String? path, String? error})> pickImportPath() async =>
    (path: null, error: _kNoPicker);

Future<String?> writeTextFile(String path, String text) async => _kNoFile;

Future<({String? text, String? error})> readTextFile(String path) async =>
    (text: null, error: _kNoFile);
