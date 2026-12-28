import 'dart:io';
import 'dart:typed_data';

/// **一页一个文件**的读写：提交点是 `rename`，崩在中间只会留下 `pending/` 里的那份。
///
/// 目录结构：
/// ```
/// <root>/pages/p0137.strokes     ← 唯一真相
/// <root>/pending/p0137.strokes   ← 正在提交的那一份（崩溃恢复用）
/// ```
/// **不用 manifest**：文件名就是索引，rename 就是提交。
class PageFileStore {
  PageFileStore(this.root);

  final Directory root;

  Directory get pagesDir => Directory('${root.path}/pages');
  Directory get pendingDir => Directory('${root.path}/pending');

  String _name(int page) => 'p' + page.toString().padLeft(5, '0') + '.strokes';

  File pageFile(int page) => File('${pagesDir.path}/${_name(page)}');
  File pendingFile(int page) => File('${pendingDir.path}/${_name(page)}');

  Future<void> _ensureDirs() async {
    if (!pagesDir.existsSync()) pagesDir.createSync(recursive: true);
    if (!pendingDir.existsSync()) pendingDir.createSync(recursive: true);
  }

  /// 写一页：pending → fsync → rename 成正式文件 → 删 pending。
  Future<void> writePage(int page, Uint8List bytes) async {
    await _ensureDirs();
    final File tmp = pendingFile(page);
    final RandomAccessFile raf = await tmp.open(mode: FileMode.write);
    try {
      await raf.writeFrom(bytes);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(pageFile(page).path);
  }

  Future<Uint8List?> readPage(int page) async {
    final File f = pageFile(page);
    if (!f.existsSync()) return null;
    return f.readAsBytes();
  }

  /// 启动恢复：`pending/` 里的页比正式文件新（或正式文件不存在）就接管。
  ///
  /// 只比“存在性 + 长度”：没写进 pending 的页根本不会被 rename 成正式文件，
  /// 所以 pending 里剩下的那一份只可能是“写完了但没提交”（下一次启动应当采纳）。
  Future<int> recoverPending() async {
    if (!pendingDir.existsSync()) return 0;
    int promoted = 0;
    for (final FileSystemEntity e in pendingDir.listSync()) {
      if (e is! File) continue;
      final String name = e.uri.pathSegments.last;
      if (!name.startsWith('p') || !name.endsWith('.strokes')) continue;
      final File target = File('${pagesDir.path}/$name');
      final bool take = !target.existsSync() ||
          e.lengthSync() != target.lengthSync() ||
          e.lastModifiedSync().isAfter(target.lastModifiedSync());
      if (take) {
        target.parent.createSync(recursive: true);
        e.renameSync(target.path);
        promoted++;
      } else {
        e.deleteSync();
      }
    }
    return promoted;
  }

  /// 页号列表（正式文件为准）。
  List<int> pages() {
    if (!pagesDir.existsSync()) return <int>[];
    final List<int> out = <int>[];
    for (final FileSystemEntity e in pagesDir.listSync()) {
      final String name = e.uri.pathSegments.last;
      if (!name.startsWith('p') || !name.endsWith('.strokes')) continue;
      final int? n = int.tryParse(
          name.substring(1, name.length - '.strokes'.length));
      if (n != null) out.add(n);
    }
    out.sort();
    return out;
  }
}
