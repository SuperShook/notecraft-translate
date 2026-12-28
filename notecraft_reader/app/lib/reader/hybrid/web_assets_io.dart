// 桌面（Windows）的资源准备：解盘 + 虚拟域名。
//
// 为什么非要落一次盘：WebView2 的虚拟域名映射
// （`addVirtualHostNameMapping(host, folderPath, access)`）要的是一个**真实
// 文件夹**，而 asset 是编译进包里的字节。
//
// 目录按「内容指纹」缓存：同一份资源只解一次；改完 `app/web/` 跑
// `tools/sync_web_assets.ps1` 同步到 `assets/web/` 后，指纹变了会自动重解。

import 'dart:io';

import 'package:flutter/services.dart';

/// WebView 里用的虚拟域名。用 https 前缀是为了拿到一个「安全上下文」
/// （ES module、fetch、CFI 的 Range API 都不受 `file://` 的限制）。
const String kReaderHost = 'notecraft.assets';
const String kReaderOrigin = 'https://$kReaderHost';

Uri readerEntryUri() => Uri.parse('$kReaderOrigin/reader.html');

/// 桌面要把它映射成 https 虚拟域名。
String? readerHostName() => kReaderHost;

/// 资源目录的前缀（pubspec 里登记的那几条）。
const String _assetPrefix = 'assets/web/';

/// 解出 `assets/web/` 下的全部文件，返回可交给
/// `addVirtualHostNameMapping` 的文件夹绝对路径。
///
/// [onProgress] 只在第一次（真的解盘）时被调用，用来把「正在准备…」说出来。
Future<String> unpackReaderAssets({
  void Function(int done, int total)? onProgress,
}) async {
  final Map<String, List<int>> files = await _readAssets();
  final String stamp = _fingerprint(files);
  final Directory dir = Directory(
    '${_writableBaseDir()}${Platform.pathSeparator}notecraft-web-$stamp',
  );

  final File marker = File('${dir.path}${Platform.pathSeparator}.complete');
  if (marker.existsSync()) return dir.path;

  // 先解到 .tmp 再改名 —— 中途被杀掉不会留下一个「看起来完整」的目录。
  final Directory tmp = Directory('${dir.path}.tmp');
  if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  tmp.createSync(recursive: true);

  int done = 0;
  for (final MapEntry<String, List<int>> e in files.entries) {
    final File f = File('${tmp.path}${Platform.pathSeparator}${e.key}');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(e.value);
    onProgress?.call(++done, files.length);
  }
  File('${tmp.path}${Platform.pathSeparator}.complete').writeAsStringSync(stamp);

  if (dir.existsSync()) dir.deleteSync(recursive: true);
  tmp.renameSync(dir.path);
  _pruneOldUnpacks(dir);
  return dir.path;
}

/// 删掉同级里属于旧版本的解盘目录。
///
/// 目录名带内容指纹，所以每次改完 `app/web/` 再构建就多一个目录 —— 每个约
/// 600 KB，几十次迭代后会在用户的安装目录里堆成一片。只留当前这一份。
/// 失败不管：删不掉旧的就是多占几百 KB，不该影响开书。
void _pruneOldUnpacks(Directory keep) {
  try {
    for (final FileSystemEntity e in keep.parent.listSync()) {
      if (e is! Directory) continue;
      final String name = e.path.split(Platform.pathSeparator).last;
      if (!name.startsWith('notecraft-web-')) continue;
      if (e.path == keep.path) continue;
      try {
        e.deleteSync(recursive: true);
      } catch (_) {
        // Windows 上正被 WebView2 占着就删不动，下次再说。
      }
    }
  } catch (_) {
    // 见上。
  }
}


/// 解盘根目录：**不能**直接用 [Directory.systemTemp]。
///
/// 本工作区整棵树（含编译产物、以及桌面快捷方式指向的目录）带 Windows
/// 「低完整性」标签，进程因此是 Low 进程；而 `%LOCALAPPDATA%\Temp` 在 Medium
/// 区间，Low 写不进去。表现不是「慢」而是当场抛
/// `PathAccessException: Creation failed ... errno = 5`，页面一个资源都拿不到，
/// 阅读器整块报「打不开这本书」—— 看着像书坏了，其实是临时目录建不出来。
///
/// 顺序：环境变量覆盖（留个后门）→ exe 同级（与 exe 同标签，永远可写）
/// → 系统临时目录（正常安装到 Program Files 的情况）。
String _writableBaseDir() {
  final String? override = Platform.environment['NOTECRAFT_WEB_DATA'];
  final List<String> candidates = <String>[
    if (override != null && override.isNotEmpty) override,
    '${Directory(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}web_cache',
    Directory.systemTemp.path,
  ];
  for (final String path in candidates) {
    try {
      final Directory probe = Directory(path)..createSync(recursive: true);
      // 只建出来还不够：低完整性目录能列不一定能写，必须真写一个字节再删。
      final File f = File('${probe.path}${Platform.pathSeparator}.probe');
      f.writeAsStringSync('ok');
      f.deleteSync();
      return probe.path;
    } catch (_) {
      // 换下一个候选。全部失败就退回系统临时目录，让真正写盘的那一步抛异常 ——
      // 那个异常带着真实原因，比在这里吞掉好排查。
    }
  }
  return Directory.systemTemp.path;
}

Future<String?> readerAssetFolder() => unpackReaderAssets();

/// 把一本 asset 书也落到同一个目录，好让页面用 fetch 拿它。
///
/// 为什么不走 postMessage 传字节：一本中文书 8.8 MB，base64 之后 11.7 MB 的
/// 字符串，而 WebView2 的消息通道对单条消息有大小限制。走虚拟域名 + fetch
/// 既能流式读，也顺带验证了「src 模式」这条比 bytes 更常用的路。
Future<String> stageBookAsset(String assetPath, String fileName) async {
  final String dir = await unpackReaderAssets();
  final File f = File(
    '$dir${Platform.pathSeparator}books${Platform.pathSeparator}$fileName',
  );
  if (!f.existsSync()) {
    final ByteData data = await rootBundle.load(assetPath);
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }
  return '$kReaderOrigin/books/${Uri.encodeComponent(fileName)}';
}

/// 本地挑的那本书：直接写进资源目录，走和 asset 完全一样的 fetch 路径。
Future<String?> stageBookBytes(Uint8List bytes, String fileName) async {
  final String dir = await unpackReaderAssets();
  final File f = File(
    '$dir${Platform.pathSeparator}books${Platform.pathSeparator}$fileName',
  );
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes);
  return '$kReaderOrigin/books/${Uri.encodeComponent(fileName)}';
}

/// 读出 `assets/web/` 下的每个文件（键是相对该目录的 POSIX 路径）。
Future<Map<String, List<int>>> _readAssets() async {
  final AssetManifest manifest = await AssetManifest.loadFromAssetBundle(
    rootBundle,
  );
  final List<String> keys = manifest
      .listAssets()
      .where((String k) => k.startsWith(_assetPrefix))
      .toList()
    ..sort();

  final Map<String, List<int>> out = <String, List<int>>{};
  for (final String k in keys) {
    final ByteData data = await rootBundle.load(k);
    out[k.substring(_assetPrefix.length)] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  return out;
}

/// 内容指纹：文件数与字节数都进去，改一个字节就会变。
String _fingerprint(Map<String, List<int>> files) {
  int h = 0x811c9dc5;
  int bytes = 0;
  for (final MapEntry<String, List<int>> e in files.entries) {
    for (final int c in e.key.codeUnits) {
      h = (h ^ c) * 0x01000193 & 0x7fffffff;
    }
    bytes += e.value.length;
    h = (h ^ e.value.length) * 0x01000193 & 0x7fffffff;
  }
  return '${files.length}-${bytes.toRadixString(16)}-${h.toRadixString(16)}';
}
