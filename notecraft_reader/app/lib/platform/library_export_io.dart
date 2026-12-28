import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// 见门面 [library_export.dart]。这里是桌面 / 移动端的真实现。
///
/// 失败一律用返回值说清、不抛异常：设置窗要能把原因原样写进反馈行，而不是
/// 让异常把那一格炸成红屏。
const String _kJsonLabel = 'Notecraft 库文件';
const List<XTypeGroup> _kJsonGroups = <XTypeGroup>[
  XTypeGroup(label: _kJsonLabel, extensions: <String>['json']),
];

/// 选一个导出位置。取消 → (null, null)。
Future<({String? path, String? error})> pickExportPath(String suggestedName) async {
  try {
    final FileSaveLocation? loc = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: _kJsonGroups,
    );
    return (path: loc?.path, error: null);
  } catch (e) {
    return (path: null, error: '打不开系统保存对话框：$e');
  }
}

/// 选一个要导入的文件。取消 → (null, null)。
Future<({String? path, String? error})> pickImportPath() async {
  try {
    final XFile? f = await openFile(acceptedTypeGroups: _kJsonGroups);
    return (path: f?.path, error: null);
  } catch (e) {
    return (path: null, error: '打不开系统文件对话框：$e');
  }
}

/// 写文本。成功 → null，失败 → 人话原因。
Future<String?> writeTextFile(String path, String text) async {
  try {
    // flush: true —— 写完就交给内核，别等进程退出才落盘（导出的意义就是马上有个文件）。
    await File(path).writeAsString(text, flush: true);
    return null;
  } on FileSystemException catch (e) {
    return e.osError?.message ?? e.message;
  } catch (e) {
    return '$e';
  }
}

/// 读文本。成功 → (text, null)。
Future<({String? text, String? error})> readTextFile(String path) async {
  try {
    return (text: await File(path).readAsString(), error: null);
  } on FileSystemException catch (e) {
    return (text: null, error: e.osError?.message ?? e.message);
  } catch (e) {
    return (text: null, error: '$e');
  }
}
