import 'dart:io';
import 'dart:typed_data';

import '../../app/log.dart';
import '../tools/ink_model.dart';
import 'page_file.dart';
import 'page_store.dart';

/// 墨迹存档的**页文件后端**：一本书一个目录，一页一个文件（[PageFileStore]）。
///
/// 与旧的「整本 JSON」相比只有两点不同：
///   · 落盘只写**变过的页**（调用方按页给），不再整本重写；
///   · 崩在提交中间时，`pending/` 的那一份会在下次加载时接管。
class PageInkStore {
  PageInkStore(this.root);

  /// 所有书的根目录（每本书一个子目录）。
  final Directory root;

  String _dirOf(String bookKey) {
    final String safe = bookKey.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return '${root.path}/$safe';
  }

  PageFileStore _pages(String bookKey) =>
      PageFileStore(Directory(_dirOf(bookKey)));

  /// 读一本书的全部墨迹（按页号升序）。启动时的 pending 恢复也在这里。
  Future<List<Stroke>> load(String bookKey) async {
    final PageFileStore st = _pages(bookKey);
    final int promoted = await st.recoverPending();
    if (promoted > 0) {
      // ignore: avoid_print
      print('PAGE-RECOVER book=$bookKey promoted=$promoted');
    }
    final List<Stroke> out = <Stroke>[];
    for (final int page in st.pages()) {
      final Uint8List? raw = await st.readPage(page);
      if (raw == null) continue;
      out.addAll(decodePage(raw, page: page, bookKey: bookKey, pane: 1));
    }
    Log.instance.info('ink',
        'PAGE-READ key=' +
            bookKey +
            ' dir=' +
            _dirOf(bookKey) +
            ' pages=' +
            st.pages().length.toString() +
            ' strokes=' +
            out.length.toString());
    return out;
  }

  /// 写一本书：按页分组，只写有笔迹的页；空页的文件会被删掉。
  Future<void> save(String bookKey, Iterable<Stroke> strokes,
      {Set<int>? onlyPages}) async {
    final PageFileStore st = _pages(bookKey);
    final Map<int, List<FreehandStroke>> byPage = <int, List<FreehandStroke>>{};
    for (final Stroke s in strokes) {
      if (s is! FreehandStroke) continue;
      final int page = s.page ?? 0;
      (byPage[page] ??= <FreehandStroke>[]).add(s);
    }
    for (final MapEntry<int, List<FreehandStroke>> e in byPage.entries) {
      if (onlyPages != null && !onlyPages.contains(e.key)) continue;
      await st.writePage(e.key, encodePage(e.key, e.value));
    }
    // 这一页已经一条不剩：把文件删掉（页文件是"当前可见结果"，空就是没有）。
    for (final int page in st.pages()) {
      if (byPage.containsKey(page)) continue;
      if (onlyPages != null && !onlyPages.contains(page)) continue;
      final File f = st.pageFile(page);
      if (f.existsSync()) f.deleteSync();
    }
  }

  Future<void> clear(String bookKey) async {
    final Directory d = Directory(_dirOf(bookKey));
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}
