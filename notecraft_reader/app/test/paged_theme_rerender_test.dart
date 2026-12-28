import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';

/// 用户反复报的两条：
///  A. 翻页一瞬间闪过「一行行圆角矩形」（= 占位骨架条）
///  B. 切明暗时「字体不会自动反色 / 颜色错误」
///
/// 两条的根因都在「缓存/状态没跟主题走」：
///  · B：渲染缓存键必须含纸色，否则复用上一主题录好的 Picture（旧字色）。
///  A：翻页换了 GlobalKey ⟹ State 重建 ⟹ 上一帧内容丢失 ⟹ 必然先画骨架。
///    这一半修在 hybrid_main 的 key 上，这里用「同页同纸命中、换纸不命中」
///    来钉住缓存那一半。
void main() {
  test('缓存键含纸色：同页同纸命中，换纸必须不命中', () {
    final ui.Picture picture = _blankPicture();
    final _FakeBook book = _FakeBook();
    final CachedVectorPage a = PagedVectorCache.of(
      book: book,
      page: 0,
      paper: const Color(0xFFFFFFFF),
      content: _vector(picture),
    );
    // 同页同纸：应当命中同一份（不重录）。
    final CachedVectorPage again = PagedVectorCache.of(
      book: book,
      page: 0,
      paper: const Color(0xFFFFFFFF),
      content: _vector(picture),
    );
    expect(identical(a, again), isTrue, reason: '同页同纸应命中缓存');

    // 换纸色：必须当成另一份 —— 否则会画出上一主题的字色。
    final CachedVectorPage dark = PagedVectorCache.of(
      book: book,
      page: 0,
      paper: const Color(0xFF241F17),
      content: _vector(picture),
    );
    expect(identical(a, dark), isFalse,
        reason: '换纸色必须另建一份，否则复用旧主题的 Picture（用户报的颜色错误）');
  });
}

ui.Picture _blankPicture() {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint());
  return rec.endRecording();
}

VectorPage _vector(ui.Picture p) => VectorPage(
      size: PageSize.ebook,
      draw: (Canvas c) => c.drawPicture(p),
    );

class _FakeBook implements BookSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}