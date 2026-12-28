// Notecraft · 「这本书从哪儿来」
//
// 阅读器要能打开两种来源的书：
//   1. 打进安装包的样张资产（`assets/books/xxx.epub`）—— 开发与自动截图用；
//   2. 用户自己从本地拖进来 / 选进来的文件 —— 真实验收用。
//
// 上面那一层（载入、挑引擎、排版）不该关心这个区别，所以把「来源」收成
// 一个值对象：不管哪种来源，`read()` 都吐出同一串字节，`isPdf` 都按扩展名判。
//
// 刻意**只认 EPUB 和 PDF**：别的格式在门口就挡掉，比交给解析器再抛一堆
// 用户看不懂的异常好 —— 错要错在能被理解的地方。

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';

/// 只认这两种扩展名（大小写不敏感）。
const List<String> kBookExtensions = <String>['epub', 'pdf'];

/// 一本书的来源。
class BookInput {
  /// 打进包的资产，例如 `assets/books/sample-long.pdf`。
  const BookInput.asset(this.asset, this.title)
      : bytes = null,
        fileName = null;

  /// 用户刚从本地选/拖进来的文件。
  BookInput.file({required String name, required Uint8List data})
      : asset = null,
        bytes = data,
        fileName = name,
        title = titleOf(name);

  /// 资产路径；本地文件为 null。
  final String? asset;

  /// 本地文件的字节；资产为 null（资产的字节是异步读的）。
  final Uint8List? bytes;

  /// 本地文件名（含扩展名）；资产为 null。
  final String? fileName;

  /// 顶栏显示的书名。本地文件用去掉扩展名的文件名 —— 元数据里的书名
  /// 有时是 60 个字的营销文案（实测某本中文书就是这样），拿它当标题更糟。
  final String title;

  /// 身份。换书时用它做 `ValueKey`，让载入组件重新跑一遍。
  String get key => asset ?? fileName ?? 'book';

  /// 一律按扩展名判，不按「这本书是不是内置的 PDF 样张」——
  /// 每加一本 PDF 都要回来改一次判断的话，忘一次就是「PDF 走 EPUB 解析器」。
  bool get isPdf => key.toLowerCase().endsWith('.pdf');

  /// 是不是用户本地进来的（决定要不要在界面上提示「本地文件 · 未入库」）。
  bool get isLocal => bytes != null;

  /// 取出字节。资产走 rootBundle，本地文件直接用内存里那份。
  Future<Uint8List> read() async {
    final Uint8List? own = bytes;
    if (own != null) return own;
    final ByteData d = await rootBundle.load(asset!);
    return d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
  }

  /// 从本地文件建一个来源。扩展名不对就抛 —— 调用方负责把话说给用户听。
  static Future<BookInput> fromFile(XFile f) async {
    if (!isBookName(f.name)) {
      throw BookInputError('只认 EPUB 和 PDF —— 「${f.name}」不是这两种。');
    }
    return BookInput.file(name: f.name, data: await f.readAsBytes());
  }

  /// 这个名字是不是一本书。
  static bool isBookName(String name) {
    final String lower = name.toLowerCase();
    return kBookExtensions.any(lower.endsWith);
  }

  /// 显示用文件名 → 书名：去掉目录、去掉扩展名。
  static String titleOf(String name) {
    final String base = name.split(RegExp(r'[\\/]')).last;
    final int dot = base.lastIndexOf('.');
    return dot > 0 ? base.substring(0, dot) : base;
  }
}

/// 用户给的文件不是书。消息是**给人看的**，直接往界面上摆。
class BookInputError implements Exception {
  const BookInputError(this.message);

  final String message;

  @override
  String toString() => message;
}
