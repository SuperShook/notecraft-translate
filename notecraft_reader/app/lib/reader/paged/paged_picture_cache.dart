// Notecraft · 分页舞台的矢量页缓存：把一页的绘制指令录成 ui.Picture
//
// 为什么要有它（照抄 proto/ink/ink_painter.dart 的范式）：
//   * 已提交笔迹每帧重算轮廓 9.60ms，缓存成 Picture 之后只重画草稿 0.26ms
//     —— 差 37 倍（ink_painter.dart:14-15）。分页 EPUB 是同一类问题：一页的
//     [VectorPage.draw] 会重放整页的 TextPainter.paint 与插图，而它每帧都会被
//     调一次（_VectorPainter.paint → draw(canvas)）。
//   * 录成 Picture 之后，重画一页就是 drawPicture —— 一帧一次调用，与页面里
//     有多少字、多少图无关。
//
// 三条硬约定：
//
//   1. **缓存键里不含 zoom。** [VectorPage] 的绘制指令是 point 坐标（见
//      engines/book_model.dart:113-123），缩放只是把画布 scale 一下再
//      drawPicture —— 所以同一页在任何倍率下都是同一张 Picture，文字永远清晰。
//      把 zoom 写进键里会变成「每拧一格倍率就重录整页」，正是用户报的卡。
//      **图片是唯一的例外，而且例外得很窄**：EPUB 的 [EpubVectorPage] 自带
//      「这一页每张图的解码宽度桶」组成的 tag，桶变了（跨过 256 的整数倍）
//      key 才变，那一页才重录一次 —— 同一档内拧多少格都不重录。
//   2. **排版身份 = 书对象 identity。** EPUB 重新排版会换掉 EpubBookSource 实例
//      （hybrid_main 的 _openEpubPaged 每次新建一个）。所以 book 的 identity +
//      页号 + 纸色就唯一确定一份排版结果。
//   3. **淘汰只丢引用，不 dispose。** 淘汰时若 dispose 掉 Picture，屏幕上正引用
//      它的那张纸（还挂在树上、下一帧还要 drawPicture）会画一个已释放的对象。
//      丢引用让 GC 回收是安全的：内存上限由这里的两条闸门兜住，不靠 dispose。

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../engines/book_model.dart';
import '../../legacy/epub_engine/epub_source.dart';

/// 一张录好的矢量页。
@immutable
class CachedVectorPage {
  const CachedVectorPage({required this.picture, required this.page});

  /// 录好的绘制指令（point 坐标系，原点 = 纸左上角）。
  final ui.Picture picture;

  /// 把这张 Picture 包回 [VectorPage] 的那一份。同一页反复取到的是**同一个**
  /// 对象 —— 调用方可以拿 identical 判断命中，测试也这么验。
  final VectorPage page;

  /// 这张 Picture 的近似字节数。预算按它累计，不按条数拍脑袋。
  int get bytes => picture.approximateBytesUsed;
}

/// 按「书 + 页 + 纸色」缓存矢量页的 Picture。
///
/// 全局静态表：分页舞台每次 rebuild 都会新建 widget，缓存必须活在 widget 之外
/// 才能跨帧、跨页、跨视图档复用（ink_painter.dart:43-44 同一个理由）。
class PagedVectorCache {
  PagedVectorCache._();

  /// 上限一：条数。一屏最多几页，96 条足够盖住「翻过去又翻回来」。
  static const int maxEntries = 96;

  /// 上限二：字节。Picture 是绘制指令不是像素，一页文本通常只有几十 KB，
  /// 32MB 相当于上千页 —— 真正的闸门是条数，这条兜住插图特别大的书。
  static const int maxBytes = 32 * 1024 * 1024;

  /// 插入序即 LRU 序（Dart 的 LinkedHashMap 保序）。命中时挪到末尾。
  static final Map<String, CachedVectorPage> _entries =
      <String, CachedVectorPage>{};

  static int _bytes = 0;

  /// 当前条目数 / 字节数。测试与排查用。
  static int get entryCount => _entries.length;
  static int get byteCount => _bytes;

  /// 这一页的键。**不含 zoom**，只含内容的解码桶 tag（见文件头第 1 条）。
  ///
  /// [contentTag] 只有 [EpubVectorPage] 会传（= 那页每张图的宽度桶序列）；
  /// 纯文字页 / PDF 页是空串，键与以前逐字一致 —— 老缓存的命中行为不变。
  ///
  /// 书的身份**不再用 identityHashCode**：旧实例 dispose 后，新实例完全可能
  /// 分配到同一地址（哈希碰撞），于是一次换主题会命中**上一个主题**录好的
  /// Picture —— 屏幕上是「纸变了、字没变」，而所有日志颜色都是对的（数据对，
  /// 错的是缓存里那张图）。[bookKey] 是单调递增的排版序号，物理上不会重复。
  static String keyFor({
    required BookSource book,
    required int page,
    required ui.Color paper,
    String contentTag = '',
  }) =>
      '${bookKey(book)}:$page:${paper.toARGB32()}'
      '${contentTag.isEmpty ? '' : ':#$contentTag'}';

  /// 书的身份键：EPUB 用单调递增的 [EpubBookSource.layoutSeq]，
  /// 其它 BookSource（PDF 等）退回 identityHashCode —— 它们不走这条路。
  static String bookKey(BookSource book) => book is EpubBookSource
      ? 'epub#${book.layoutSeq}'
      : 'obj#${identityHashCode(book)}';

  /// 取（或录）这一页。同一页同纸色必然返回同一个 [CachedVectorPage]。
  ///
  /// [content] 是被缓存的那一页；它的 [VectorPage.draw] 只在**第一次**被调用
  /// —— 也就是录 Picture 那一次。
  static CachedVectorPage of({
    required BookSource book,
    required int page,
    required ui.Color paper,
    required VectorPage content,
  }) {
    // 桶 tag 只在 EPUB 的插图纸里非空；别的页（含 PDF）键一点没变。
    final String tag = content is EpubVectorPage ? content.tag : '';
    final String key =
        keyFor(book: book, page: page, paper: paper, contentTag: tag);
    final CachedVectorPage? hit = _entries.remove(key);
    if (hit != null) {
      // 命中：挪到末尾（LRU），原样返回 —— 不重录。
      _entries[key] = hit;
      return hit;
    }

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    // 录制时**不做任何缩放**：指令保存在 point 坐标系里，缩放由画的时候那个
    // canvas.scale 负责（page_canvas.dart 的 _VectorPainter 就是这么画的）。
    content.draw(canvas);
    final ui.Picture picture = rec.endRecording();

    final CachedVectorPage made = CachedVectorPage(
      picture: picture,
      page: VectorPage(
        size: content.size,
        // 画这一页 = 重放指令。真实绘制成本与页面复杂度脱钩。
        draw: (ui.Canvas c) => c.drawPicture(picture),
      ),
    );
    _entries[key] = made;
    _bytes += made.bytes;
    _evict();
    return made;
  }

  /// 超上限就从头（最久没用过的）丢，直到两条都在范围内。
  ///
  /// 丢的是引用，不 dispose：见文件头第 3 条。
  static void _evict() {
    while (_entries.length > maxEntries ||
        (_bytes > maxBytes && _entries.length > 1)) {
      final String oldest = _entries.keys.first;
      final CachedVectorPage? gone = _entries.remove(oldest);
      if (gone == null) break;
      _bytes -= gone.bytes;
    }
  }

  /// Pictures belonging to retired books wait here until the replacement frame
  /// has painted; only then is their native ownership disposed explicitly.
  static final List<ui.Picture> _retiredPictures = <ui.Picture>[];

  static int get retiredPictureCount => _retiredPictures.length;

  /// Retire only this source's Pictures when its layout is retired. Other books
  /// (dual pane) keep theirs. Disposal is deferred: a frame may still paint it.
  static int removeBook(BookSource book) {
    final String prefix = '${bookKey(book)}:';
    final List<String> doomed = <String>[
      for (final String k in _entries.keys)
        if (k.startsWith(prefix)) k,
    ];
    for (final String k in doomed) {
      final CachedVectorPage? gone = _entries.remove(k);
      if (gone != null) {
        _bytes -= gone.bytes;
        _retiredPictures.add(gone.picture);
      }
    }
    return doomed.length;
  }

  /// Queue remaining Pictures when closing the reader/book slot. Unlike [clear],
  /// these are owned by retiring UI and can be disposed after the next frame.
  static void retireAll() {
    for (final CachedVectorPage e in _entries.values) {
      _retiredPictures.add(e.picture);
    }
    _entries.clear();
    _bytes = 0;
  }

  /// Called after the replacement frame: release native Picture/Paragraph
  /// ownership instead of waiting for Dart GC to finalize old pages.
  static int disposeRetiredPictures() {
    if (_retiredPictures.isEmpty) return 0;
    final List<ui.Picture> doomed = List<ui.Picture>.of(_retiredPictures);
    _retiredPictures.clear();
    for (final ui.Picture p in doomed) {
      p.dispose();
    }
    return doomed.length;
  }

  /// 换书 / 退出阅读器时清空。不清的话上一个 [BookSource] 的 identity 万一被
  /// 复用（GC 之后 identityHashCode 可能撞上），就会画到另一本书的一页。
  static void clear() {
    _entries.clear();
    _bytes = 0;
  }
}
