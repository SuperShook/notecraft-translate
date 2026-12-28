// 输出路径的硬保护。
//
// 用户的顾虑是"会不会写到原文件上"，所以这条链必须能单独测试、且不经过界面：
// 输入/输出都先规范化成绝对路径（存在的走 resolveSymbolicLinksSync，
// 不存在的走 absolute + 折叠 . 与 ..），完全相同就拒绝写入。
// 界面（toc_page.dart）在调用写盘前必须先过 [assertOutputWritable]，
// 不许把校验结果吞掉。
//
// 只用 dart:io，不依赖 Flutter：单测与工具脚本都能直接调用。
import 'dart:io';

/// 反斜杠的码点。Dart 里写 \\ 会被当转义，这里用码点判断 Windows 分隔符，
/// 让本文件的路径处理不依赖字面量。
const int _kBackslash = 92;

/// 输出路径不可写时抛出的异常。写盘代码不得捕获后继续写。
class OutputPathException implements Exception {
  const OutputPathException(this.message);

  /// 给用户看的中文原因（界面直接显示这句）。
  final String message;

  @override
  String toString() => message;
}

bool _isSeparator(String ch) =>
    ch == Platform.pathSeparator || ch == '/' || ch.codeUnitAt(0) == _kBackslash;

/// 路径最后一段（同时认 Windows 与 POSIX 分隔符，用户可能粘贴任一种）。
String baseName(String path) {
  final String p = path.trim();
  int cut = -1;
  for (int i = p.length - 1; i >= 0; i--) {
    if (_isSeparator(p[i])) {
      cut = i;
      break;
    }
  }
  return cut >= 0 ? p.substring(cut + 1) : p;
}

/// 父目录；没有分隔符时返回空串（表示"当前目录"）。
String parentDirectory(String path) {
  final String p = path.trim();
  int cut = -1;
  for (int i = p.length - 1; i >= 0; i--) {
    if (_isSeparator(p[i])) {
      cut = i;
      break;
    }
  }
  if (cut < 0) {
    return '';
  }
  // 盘符根（C: + 分隔符）要保留分隔符，否则父目录会退化成裸盘符。
  if (cut == 0 || (cut == 2 && p[1] == ':')) {
    return p.substring(0, cut + 1);
  }
  return p.substring(0, cut);
}

/// 拼接目录与文件名，处理好"目录以分隔符结尾"的情况。
String joinPath(String dir, String name) {
  if (dir.isEmpty) {
    return name;
  }
  final String tail = dir[dir.length - 1];
  return _isSeparator(tail) ? dir + name : dir + Platform.pathSeparator + name;
}

/// 去掉 .pdf 后缀（大小写不敏感）。
String pdfStem(String name) {
  final String n = name.trim();
  return n.toLowerCase().endsWith('.pdf') ? n.substring(0, n.length - 4) : n;
}

/// 没有扩展名就补 .pdf（另存为框里用户可能只敲了名字）。
String ensurePdfExtension(String path) {
  final String p = path.trim();
  if (p.isEmpty) {
    return p;
  }
  final String name = baseName(p);
  return name.contains('.') ? p : '$p.pdf';
}

/// 默认输出名：与源文件同目录的 <原名>_bookmarked.pdf。
String defaultOutputPath(String pdfPath) {
  final String path = pdfPath.trim();
  if (path.isEmpty) {
    return '';
  }
  final String name = baseName(path);
  return joinPath(parentDirectory(path), '${pdfStem(name)}_bookmarked.pdf');
}

/// 把绝对路径里的 . 、.. 、重复分隔符折叠掉（不访问文件系统）。
String tidyAbsolute(String absolutePath) {
  final String sep = Platform.pathSeparator;
  final String unified = absolutePath.replaceAll('/', sep);
  final bool rooted = unified.startsWith(sep);
  final List<String> parts = <String>[];
  for (final String piece in unified.split(sep)) {
    if (piece.isEmpty || piece == '.') {
      continue;
    }
    if (piece == '..') {
      if (parts.isNotEmpty && parts.last != '..') {
        parts.removeLast();
      }
      continue;
    }
    parts.add(piece);
  }
  final String joined = parts.join(sep);
  return rooted ? sep + joined : joined;
}

/// 规范化成"可用于比较"的绝对路径。
///
/// [File.resolveSymbolicLinksSync] 能把符号链接与 .. 都解掉，但它要求路径
/// 存在；不存在时退回 absolute + 手工折叠。Windows 上再统一小写，
/// 否则大小写不同的两个写法会被当成两个文件，防覆盖就漏了。
String normalizeForCompare(String path) {
  final String raw = path.trim();
  if (raw.isEmpty) {
    return '';
  }
  String resolved;
  try {
    resolved = File(raw).resolveSymbolicLinksSync();
  } on FileSystemException {
    resolved = tidyAbsolute(File(raw).absolute.path);
  }
  return Platform.isWindows ? resolved.toLowerCase() : resolved;
}

/// 输入与输出是否指向同一个文件。
bool isSameFile(String a, String b) {
  final String na = normalizeForCompare(a);
  final String nb = normalizeForCompare(b);
  return na.isNotEmpty && na == nb;
}

/// 写入前的校验：允许写入返回 null，否则返回给用户看的原因。
String? validateOutputPath({
  required String input,
  required String output,
}) {
  final String source = input.trim();
  final String target = output.trim();
  if (source.isEmpty) {
    return '先选一份 PDF。';
  }
  if (!File(source).existsSync()) {
    return '源文件不存在：$source';
  }
  if (target.isEmpty) {
    return '输出路径为空：请点「更改…」选择保存位置。';
  }
  if (isSameFile(source, target)) {
    return '输出不能与源文件相同：这会覆盖原书，已拒绝写入。请点「更改…」换一个位置。';
  }
  if (FileSystemEntity.isDirectorySync(target)) {
    return '输出路径是一个目录，不能写入：$target';
  }
  final String dir = parentDirectory(target);
  if (dir.isNotEmpty && !Directory(dir).existsSync()) {
    return '输出目录不存在：$dir';
  }
  return null;
}

/// 硬闸：不通过就抛 [OutputPathException]。写盘前必须调用。
void assertOutputWritable({
  required String input,
  required String output,
}) {
  final String? bad = validateOutputPath(input: input, output: output);
  if (bad != null) {
    throw OutputPathException(bad);
  }
}
