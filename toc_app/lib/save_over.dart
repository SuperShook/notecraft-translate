// 「保存到原文件」：把书签写回原 PDF，原文件**只在全部校验通过后**才被替换。
//
// 顺序不可简化（少一步就可能把用户的孤本写成半截文件）：
//   ① 先在原文件同目录生成 <原名>.bak（已存在则不覆盖，改用 .bak2/.bak3…）；
//   ② 产物写到**同目录**临时文件（同卷 rename 才有意义，跨卷 rename 不是原子操作）；
//   ③ 校验临时文件：页数与源文件相同、pdfium 能打开（页数读得出来）、书签数 > 0；
//   ④ 同卷原子 rename 覆盖原文件（Dart 的 File.rename 在 Windows 上走
//      MoveFileEx(MOVEFILE_REPLACE_EXISTING)，同卷是原子的）；
//   ⑤ 任一步失败：删临时文件、原文件一动不动，把 translateIoError 的中文错误抛出去。
//
// 为什么校验放在 rename 之前：一旦原文件被换成坏文件，再说什么都晚了。用户按下
// 「保存到原文件」时，唯一的救生索就是那个 .bak。
import 'dart:io';

import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_ocr/toc/outline_reader.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';

import 'output_path.dart';

/// 页数来源（产品路径 = pdfium；单测注入假实现）。
typedef SaveOverPageCounter = Future<int> Function(String path);

/// 书签数来源（产品路径 = pdfium /Outlines；单测注入假实现）。
typedef SaveOverBookmarkCounter = Future<int> Function(String path);

Future<int> _pageCountFromPdfium(String path) async =>
    scanTextLayer(path).pageCount;

Future<int> _bookmarkCountFromPdfium(String path) async =>
    readOutline(path).length;

/// 保存到原文件成功后的证据：改了什么、备份在哪、校验读数是多少。
class SaveOverResult {
  const SaveOverResult({
    required this.originalPath,
    required this.backupPath,
    required this.tempPath,
    required this.pageCount,
    required this.bookmarkCount,
    required this.bytes,
    required this.elapsedMs,
  });

  final String originalPath;

  /// 本次真正写下的备份文件名（可能是 .bak、.bak2 …）。
  final String backupPath;
  final String tempPath;
  final int pageCount;
  final int bookmarkCount;
  final int bytes;
  final int elapsedMs;

  /// 给用户看的一句话（含备份文件名——用户要靠它找回原样）。
  String get summary =>
      '已保存到原文件：书签 $bookmarkCount 条、页数 $pageCount 页不变，'
      '备份：${baseName(backupPath)}';
}

/// 保存到原文件失败。
///
/// [friendlyMessage] 一定是可以照做的中文（源自 [translateIoError] 或本文件的
/// 校验结论），原始异常留在 [cause] 里给日志。
class SaveOverException implements Exception {
  const SaveOverException(
    this.stage,
    this.friendlyMessage, {
    this.cause,
    this.backupPath,
  });

  final String stage;
  final String friendlyMessage;
  final Object? cause;

  /// 失败前已经写下的备份文件名（没有则为空）。
  final String? backupPath;

  @override
  String toString() => '保存到原文件失败（$stage）：$friendlyMessage';
}

/// <原名>.bak，已存在就 .bak2、.bak3 ……**绝不覆盖**任何已有备份。
///
/// 为什么不覆盖：旧 .bak 里可能是用户唯一的一次「上一次成功」的副本；用新的一次
/// 失败覆盖掉它，等于把两条退路都烧了。
String nextBackupPath(String originalPath, {bool Function(String path)? exists}) {
  final bool Function(String) taken =
      exists ?? (String candidate) => File(candidate).existsSync();
  if (!taken('$originalPath.bak')) {
    return '$originalPath.bak';
  }
  var n = 2;
  while (taken('$originalPath.bak$n')) {
    n++;
  }
  return '$originalPath.bak$n';
}

void _deleteQuietly(String path) {
  if (path.isEmpty) {
    return;
  }
  try {
    final File file = File(path);
    if (file.existsSync()) {
      file.deleteSync();
    }
  } on FileSystemException {
    // 清理失败不该盖住真正的错因：原文件还没动，临时文件留着也无害。
  }
}

/// 同目录、不与任何已有文件撞名的临时文件：`<stem>.saveover-<token>[-n].pdf`。
///
/// 后缀仍是 .pdf：pdfium 只看内容不看扩展名，但 debug 时一眼能看出这是谁的产物。
String saveOverTempPath(
  String originalPath, {
  String? token,
  bool Function(String path)? exists,
}) {
  final bool Function(String) taken =
      exists ?? (String candidate) => File(candidate).existsSync();
  final String dir = parentDirectory(originalPath);
  final String stem = pdfStem(baseName(originalPath));
  final String tag = (token ?? '').trim().isEmpty ? '$pid' : token!.trim();
  var candidate = joinPath(dir, '$stem.saveover-$tag.pdf');
  var n = 2;
  while (taken(candidate)) {
    candidate = joinPath(dir, '$stem.saveover-$tag-$n.pdf');
    n++;
  }
  return candidate;
}

/// 执行「保存到原文件」的五步。[writeTemp] 负责把带书签的 PDF 写到临时路径。
///
/// [writeTemp] 抛任何异常都算「生成失败」：临时文件删掉，原文件没动，
/// 异常被包成 [SaveOverException]（中文原因来自 [translateIoError]）。
Future<SaveOverResult> saveOverOriginal({
  required String originalPath,
  required Future<void> Function(String tempPath) writeTemp,
  SaveOverPageCounter? pageCounter,
  SaveOverBookmarkCounter? bookmarkCounter,
  bool Function(String path)? exists,
  String? token,
  void Function(String line)? onStep,
}) async {
  final String source = tidyAbsolute(originalPath.trim());
  if (source.isEmpty) {
    throw const SaveOverException('检查源文件', '没有选择源文件。');
  }
  if (!File(source).existsSync()) {
    throw SaveOverException('检查源文件', '源文件不存在：$source');
  }
  final SaveOverPageCounter countPages = pageCounter ?? _pageCountFromPdfium;
  final SaveOverBookmarkCounter countBookmarks =
      bookmarkCounter ?? _bookmarkCountFromPdfium;
  final Stopwatch clock = Stopwatch()..start();
  final void Function(String) step = onStep ?? (String _) {};

  var sourcePages = 0;
  try {
    sourcePages = await countPages(source);
  } on Object catch (e) {
    throw SaveOverException(
      '读取源文件',
      '读不出源文件的页数：${translateIoError(e, path: source)}',
      cause: e,
    );
  }
  if (sourcePages <= 0) {
    throw SaveOverException(
      '读取源文件',
      '读不出源文件的页数（pdfium 返回 0 页），这份 PDF 可能已损坏。',
    );
  }

  // ① 备份。备份失败就整体放弃：没了备份，后面任何一步都不该开始。
  final String backupPath = nextBackupPath(source, exists: exists);
  try {
    withIoRetrySync(() => File(source).copySync(backupPath));
  } on Object catch (e) {
    throw SaveOverException(
      '备份',
      '${translateIoError(e, path: backupPath)}（没有备份就不动原文件）',
      cause: e,
    );
  }
  step('backup: $backupPath');

  // ② 同目录临时文件。
  final String tempPath = saveOverTempPath(source, token: token, exists: exists);
  step('temp: $tempPath');
  try {
    await writeTemp(tempPath);
  } on Object catch (e) {
    _deleteQuietly(tempPath);
    final String reason = e is FileSystemException
        ? translateIoError(e, path: tempPath)
        : '$e';
    throw SaveOverException(
      '生成',
      '$reason（原文件未改动；备份在 ${baseName(backupPath)}）',
      cause: e,
      backupPath: backupPath,
    );
  }

  // ③ 校验。任何一条不成立就不许 rename。
  final File temp = File(tempPath);
  if (!temp.existsSync() || temp.lengthSync() == 0) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '校验',
      '临时文件没有生成内容（原文件未改动；备份在 ${baseName(backupPath)}）',
      backupPath: backupPath,
    );
  }
  var tempPages = 0;
  try {
    tempPages = await countPages(tempPath);
  } on Object catch (e) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '校验',
      '临时文件打不开（pdfium 读不出页数）：$e（原文件未改动；'
      '备份在 ${baseName(backupPath)}）',
      cause: e,
      backupPath: backupPath,
    );
  }
  if (tempPages != sourcePages) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '校验',
      '页数变了（临时文件 $tempPages 页 / 源文件 $sourcePages 页），'
      '不覆盖原文件（备份在 ${baseName(backupPath)}）',
      backupPath: backupPath,
    );
  }
  var bookmarks = 0;
  try {
    bookmarks = await countBookmarks(tempPath);
  } on Object catch (e) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '校验',
      '临时文件的书签读不出来：$e（原文件未改动；备份在 ${baseName(backupPath)}）',
      cause: e,
      backupPath: backupPath,
    );
  }
  if (bookmarks <= 0) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '校验',
      '临时文件里一条书签都没有，不覆盖原文件（备份在 ${baseName(backupPath)}）',
      backupPath: backupPath,
    );
  }
  final int bytes = temp.lengthSync();
  step('validated: pages=$tempPages bookmarks=$bookmarks bytes=$bytes');

  // ④ 同卷原子替换。被占用（errno 5/32/33）会先重试，仍失败则原文件保持不动。
  try {
    withIoRetrySync(() => temp.renameSync(source));
  } on Object catch (e) {
    _deleteQuietly(tempPath);
    throw SaveOverException(
      '替换',
      '${translateIoError(e, path: source)}（原文件未改动；'
      '备份在 ${baseName(backupPath)}）',
      cause: e,
      backupPath: backupPath,
    );
  }
  step('published: $source');
  clock.stop();
  return SaveOverResult(
    originalPath: source,
    backupPath: backupPath,
    tempPath: tempPath,
    pageCount: tempPages,
    bookmarkCount: bookmarks,
    bytes: bytes,
    elapsedMs: clock.elapsedMilliseconds,
  );
}
