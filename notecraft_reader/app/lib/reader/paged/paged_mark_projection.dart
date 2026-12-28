// 笔记在**当前排版**下的投影 —— 重排后自愈的唯一入口。
//
// ## 为什么需要它
//
// 笔记存的是「第几页 + 纸上的矩形」，两者都是**某一次排版的产物**。
// 换纸（420×630 → A4）、换字号、换页边距之后页码全变，存的矩形也全错。
//
// ## 照谁做的
//
// foliate 的 `Overlayer`（`web/vendor/foliate/overlayer.js`）：
//
// ```javascript
// add(key, range, draw, options) {
//   const rects = range.getClientRects()   // 矩形是现算的
// }
// redraw() {
//   for (const obj of this.#map.values()) {
//     const rects = range.getClientRects()   // 重排后重算
//   }
// }
// ```
//
// 它存 DOM Range（重排不变），矩形每次现算。我们的等价物是
// `(章, 块, 字)`（重排不变），矩形用 `pagedSelect` 现算。
//
// ## 唯一入口
//
// 画标记 / 命中判定 / 拖蓝点 / 气球锚点 **四处都走这里**。
// 早先它们各自读 `segment.page` / `segment.rects`，于是重排后
// 「看得见但点不中」—— 画的地方改了、命中的地方没改。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../app/log.dart';
import '../../legacy/epub_engine/epub_layout.dart'
    show ChapterLayout, LaidOutPage, PageItem, TextItem;
import '../../legacy/epub_engine/epub_source.dart';
import 'paged_selection.dart';
import 'paged_text_selection.dart';

/// 把一条标记投影到当前排版：每段给出 `(页号, 矩形)`。
///
/// 旧存档（没有 `chapterIndex` / `blockIndex`）原样返回存的 `page` / `rects` ——
/// 不自愈，但也不会画到别处去。
List<ProjectedSegment> projectMark(PagedMark mark, EpubBookSource book) {
  final List<ProjectedSegment> out = <ProjectedSegment>[];
  for (int si = 0; si < mark.segments.length; si++) {
    final PagedMarkSegment sg = mark.segments[si];
    final PagedTextHit? from = sg.from;
    final PagedTextHit? to = sg.to;
    // 没有端点（旧存档 / 表格派生）⟹ 只能按存的页号画。
    if (from == null || to == null) {
      out.add(
        ProjectedSegment(
          page: sg.page,
          rects: sg.rects,
          segment: sg,
          sourceIndex: si,
        ),
      );
      continue;
    }
    // **同段两端必然同章**：任一端有 `chapterIndex` 就把它当另一端的提示。
    //
    // 用户 2026-11-20：「看我最新记的这条笔记，它抽风了。跨了好多页」。
    // 日志实证：`from` 有 `c=2`，`to` 没有 `c` ⟹ `to` 按当前排版的页号查章，
    // 查到 `ch=1` ⟹ 两端解析到不同的章 ⟹ 整段抽风。
    final int? hint = from.chapterIndex ?? to.chapterIndex;
    // **块内偏移：一端有、另一端没有时，用同 item 内的字符差推出来。**
    //
    // 旧存档里 `to` 常常缺 `bo`（创建时那条路没补）。同段两端在同一 item 时
    // `to.bo - from.bo == to.o - from.o` 是恒等式，推出来是精确值。
    int? fromBo = from.blockCharOffset;
    int? toBo = to.blockCharOffset;
    // **必须同页**：`itemIndex` 只是「本页 items 数组的下标」，两页的第 0 个
    // item 是两个不同的 item。只比 `itemIndex` 会把跨页的两端当成同一个 item。
    if (from.page == to.page && from.itemIndex == to.itemIndex) {
      final int delta = to.charOffset - from.charOffset;
      if (fromBo != null && toBo == null) {
        final int v = fromBo + delta;
        if (v >= 0) toBo = v;
      } else if (toBo != null && fromBo == null) {
        final int v = toBo - delta;
        if (v >= 0) fromBo = v;
      }
    }
    ({int page, int itemIndex, int charOffset})? rf = resolveHit(
      from,
      book,
      hintChapter: hint,
      hintBlockOffset: fromBo,
    );
    ({int page, int itemIndex, int charOffset})? rt = resolveHit(
      to,
      book,
      hintChapter: hint,
      hintBlockOffset: toBo,
    );
    // **bo 解 与 charOffset 解 不一致时，拿存档 rects 当裁判。**
    // 背景（real-fogg p8 实证）：同一存档里 o 与 bo 可能一个是当前排版、
    // 一个是上一轮的 ——
    //   · 旧存档：bo 有效、o 过期（照 bo 解才对）；
    //   · 被拖过又写回坏 bo 的：o 是对的、bo 过期（照 o 解才对）。
    // 两种都存在，不能一概信 bo。当前排版里 rects 是写回时留下的、和正确
    // 解一致：哪个候选解出的矩形和它吻合就选哪个；都不吻合（真重排过）
    // 保持原样信 bo。
    if (rf != null &&
        rt != null &&
        from.blockCharOffset != null &&
        from.page == to.page &&
        from.itemIndex == to.itemIndex &&
        rf.page == rt.page) {
      final ({int page, int itemIndex, int charOffset})? rfO = resolveHit(
        from,
        book,
        hintChapter: hint,
        ignoreBlockOffset: true,
      );
      final ({int page, int itemIndex, int charOffset})? rtO = resolveHit(
        to,
        book,
        hintChapter: hint,
        ignoreBlockOffset: true,
      );
      if (rfO != null &&
          rtO != null &&
          rfO.page == rtO.page &&
          (rfO != rf || rtO != rt)) {
        final LaidOutPage? laidBo = book.laidOutAt(rf.page);
        final LaidOutPage? laidO = book.laidOutAt(rfO.page);
        if (laidBo != null && laidO != null) {
          final PagedSelection? selBo = pagedSelect(
            laidBo,
            rf.page,
            _withResolved(from, rf),
            _withResolved(to, rt),
          );
          final PagedSelection? selO = pagedSelect(
            laidO,
            rfO.page,
            _withResolved(from, rfO),
            _withResolved(to, rtO),
          );
          final double sBo = _rectMatchScore(selBo?.rects, sg.rects);
          final double sO = _rectMatchScore(selO?.rects, sg.rects);
          if (sO > sBo + 0.01) {
            rf = rfO;
            rt = rtO;
          }
        }
      }
    }
    if (rf == null || rt == null) {
      Log.instance.info(
        'proj',
        'PROJ-MISS uid=' +
            mark.uid +
            ' ch=' +
            (from.chapterIndex?.toString() ?? 'null') +
            ' blk=' +
            (from.blockIndex?.toString() ?? 'null') +
            ' off=' +
            from.charOffset.toString() +
            ' rf=' +
            (rf == null ? 'null' : rf.page.toString()) +
            ' rt=' +
            (rt == null ? 'null' : rt.page.toString()),
      );
      out.add(
        ProjectedSegment(
          page: sg.page,
          rects: sg.rects,
          segment: sg,
          sourceIndex: si,
        ),
      );
      continue;
    }
    // **跨页**：一段被拆到两页（或更多）。交给已有的跨页切分。
    if (rf.page != rt.page) {
      final List<PagedFragment> frags = pagedCrossPageFragments(
        book,
        _withResolved(from, rf),
        _withResolved(to, rt),
      );
      if (frags.isEmpty) {
        out.add(
          ProjectedSegment(
            page: sg.page,
            rects: sg.rects,
            segment: sg,
            sourceIndex: si,
          ),
        );
        continue;
      }
      for (final PagedFragment f in frags) {
        out.add(
          ProjectedSegment(
            page: f.page,
            rects: f.rects,
            segment: sg,
            sourceIndex: si,
          ),
        );
      }
      continue;
    }
    // 同页：直接重算矩形。
    final LaidOutPage? laid = book.laidOutAt(rf.page);
    if (laid == null) {
      out.add(
        ProjectedSegment(
          page: sg.page,
          rects: sg.rects,
          segment: sg,
          sourceIndex: si,
        ),
      );
      continue;
    }
    final PagedSelection? sel = pagedSelect(
      laid,
      rf.page,
      _withResolved(from, rf),
      _withResolved(to, rt),
    );
    if (sel == null || sel.rects.isEmpty) {
      out.add(
        ProjectedSegment(
          page: sg.page,
          rects: sg.rects,
          segment: sg,
          sourceIndex: si,
        ),
      );
      continue;
    }
    Log.instance.info(
      'proj',
      'PROJ-OK uid=' +
          mark.uid +
          ' si=' +
          si.toString() +
          ' page=' +
          rf.page.toString() +
          ' fromItem=' +
          rf.itemIndex.toString() +
          ' toItem=' +
          rt.itemIndex.toString() +
          ' fromOff=' +
          from.charOffset.toString() +
          ' toOff=' +
          to.charOffset.toString() +
          ' rects=' +
          sel.rects.length.toString() +
          ' textLen=' +
          sel.text.length.toString(),
    );
    // **把解析后的两端（当前排版的 item 内偏移）一起带出去。**
    // 拖手柄的固定端必须用这个：segment 里存的 from/to 是旧排版的偏移，
    // 拿它当固定端 ⟹ 蓝框从错字开始（用户：蓝框歪、不随手柄）。
    // blockCharOffset 只在当前排版有块内偏移时才写，否则置 null —— 不能把
    // 旧 bo 原样带回去（写回存档后再投影又会错，高亮歪）。
    PagedTextHit resolved(PagedTextHit raw, ({int page, int itemIndex, int charOffset}) r) {
      // **bo 必须按当前排版重算，不能把 raw 的旧 bo 原样带回。**
      // 当前排版记块内偏移的口径：块内偏移 = 这一页那一片的片段起点 + item 内偏移
      //（与 resolveHit 的 line 回算同一套，往返恒等）。写回存档后下次投影照着它
      // 就能回到同一个字；没有片段可对（孤块）才退回 item.blockCharOffset。
      int? bo;
      final int? blk = raw.blockIndex;
      final int? ch = raw.chapterIndex ?? hint;
      if (blk != null && ch != null) {
        final ({int firstPage, ChapterLayout layout})? slot = book.chapterSlotOf(ch);
        final List<({int page, int start, int itemIndex})>? frags =
            slot?.layout.blockFragments[blk];
        if (slot != null && frags != null) {
          final int rel = r.page - slot.firstPage;
          for (final ({int page, int start, int itemIndex}) f in frags) {
            if (f.page == rel && f.itemIndex == r.itemIndex) {
              bo = f.start + r.charOffset;
              break;
            }
          }
        }
      }
      if (bo == null && r.itemIndex >= 0 && r.itemIndex < laid.items.length) {
        final PageItem it = laid.items[r.itemIndex];
        if (it is TextItem && it.blockCharOffset != null) {
          bo = it.blockCharOffset! + r.charOffset;
        }
      }
      return PagedTextHit(
        page: r.page,
        itemIndex: r.itemIndex,
        charOffset: r.charOffset,
        blockIndex: raw.blockIndex,
        chapterIndex: ch,
        blockCharOffset: bo,
      );
    }
    out.add(
      ProjectedSegment(
        page: rf.page,
        rects: sel.rects,
        segment: sg,
        sourceIndex: si,
        from: resolved(from, rf),
        to: resolved(to, rt),
      ),
    );
  }
  return out;
}

/// **纯函数核心**：给定一个块的片段表与块内偏移，算出 `(章内页, 片段起点)`。
///
/// 抽出来是为了**可单测** —— `resolveHit` 依赖 `EpubBookSource`（重对象，
/// 要真书才能构造），而这段逻辑是自愈的全部要害：
///
///   · `blockFragments.start` 是**块内**偏移；
///   · 找「最后一个 `start <= blockOffset`」的片段；
///   · 片段里的 `page` 是**章内**页号。
///
/// 用户 2026-11-20：「都按照章节来算了那你为啥不直接记下你是第几个字到第几个
/// 字呢？」—— 这个函数就是那个「第几个字」的查表实现。
({int page, int start, int itemIndex})? pickFragment(
  List<({int page, int start, int itemIndex})> frags,
  int blockOffset,
) {
  if (frags.isEmpty) return null;
  ({int page, int start, int itemIndex})? best;
  for (final ({int page, int start, int itemIndex}) f in frags) {
    if (f.start <= blockOffset) best = f;
  }
  return best;
}

/// 把一个端点解析到当前排版：`(全书页号, 该页的 item 下标)`。
///
/// 返回 null = 这个端点救不回来（旧存档 / 章槽没了 / 块没了），调用方退回旧值。
({int page, int itemIndex, int charOffset})? resolveHit(
  PagedTextHit h,
  EpubBookSource book, {
  int? hintChapter,
  int? hintBlockOffset,
  bool ignoreBlockOffset = false,
}) {
  int? blk = h.blockIndex;
  // **块下标缺失时按「页 + itemIndex」反查**（用户 2026-11-20：「跨页分段笔记
  // 是没法记录的……有时候可以有时候不可以」）。
  //
  // 跨页切出来的端点早先没有 `blockIndex`（已修），但**旧存档里已经是 null**。
  // 那一页的 `LaidOutPage` 里，`items[itemIndex]` 就是当初那个块 —— 它的
  // `blockIndex` 是排版时写进去的，直接抄回来即可。
  if (blk == null) {
    final LaidOutPage? laid = book.laidOutAt(h.page);
    if (laid != null) {
      // **先按 `itemIndex` 精确取**（正常情况）。
      if (h.itemIndex >= 0 && h.itemIndex < laid.items.length) {
        final PageItem it = laid.items[h.itemIndex];
        if (it is TextItem) blk = it.blockIndex;
      }
      // **取不到就按行表反查**（用户 2026-11-20：「依旧改变字号会让部分笔记
      // 自愈失效」）。
      //
      // 跨页切出来的端点 `itemIndex` 可能是 0（页首），而那一页的
      // `items[0]` 常常是图片/分隔线 ⟹ 拿不到 `blockIndex`。
      // 行表里每一行都带 `blockIndex`，按 `charOffset` 找最近的那一行即可。
      if (blk == null) {
        int bestDist = 1 << 30;
        for (final PagedLineBox b in pagedLines(laid)) {
          if (b.blockIndex == null) continue;
          final int start = b.blockStart ?? b.start;
          final int end = b.blockEnd ?? b.end;
          final int d = h.blockCharOffset != null
              ? (h.blockCharOffset! < start
                    ? start - h.blockCharOffset!
                    : (h.blockCharOffset! > end ? h.blockCharOffset! - end : 0))
              : (h.charOffset < b.start
                    ? b.start - h.charOffset
                    : (h.charOffset > b.end ? h.charOffset - b.end : 0));
          if (d < bestDist) {
            bestDist = d;
            blk = b.blockIndex;
          }
        }
      }
    }
  }
  if (blk == null) return null;
  // **章下标缺失时按页号补**（用户 2026-11-20：「确实是有部分笔记自愈失败」）。
  //
  // 旧存档没有 `chapterIndex`。早先这里直接返回 null ⟹ 走兜底（画在旧位置）。
  // 但「页号 → 章」是排版时写进 `_pageIndex` 的权威表，补得出来 —— 补上之后
  // 老笔记也能自愈。
  // **章下标缺失时优先用「同段另一端」的章**（用户 2026-11-20：「看我最新记的
  // 这条笔记，它抽风了。跨了好多页」）。
  //
  // 日志实证：同一条笔记的 `from` 是 `ch=2`，而 `to` 没有 `c` 键，于是
  // `chapterOfPage(h.page)` 用**当前排版**的页号去查章 —— 重排后那个页号
  // 已经指向**别的章**（日志里查到 `ch=1`）⟹ 整段解析到错误的章 ⟹ 抽风。
  //
  // 同一段的两端必然在同一章，所以 `hintChapter` 优先于按页号猜。
  final int? ch = h.chapterIndex ?? hintChapter ?? book.chapterOfPage(h.page);
  if (ch == null) return null;

  final ({int firstPage, ChapterLayout layout})? slot = book.chapterSlotOf(ch);
  if (slot == null) return null;

  final List<({int page, int start, int itemIndex})>? frags =
      slot.layout.blockFragments[blk];
  if (frags == null || frags.isEmpty) {
    Log.instance.info(
      'proj',
      'RESOLVE-NOFRAG blk=' +
          blk.toString() +
          ' ch=' +
          ch.toString() +
          ' fragKeys=' +
          slot.layout.blockFragments.keys.take(20).toString(),
    );
    return null;
  }
  Log.instance.info(
    'proj',
    'RESOLVE-IN page=' +
        h.page.toString() +
        ' item=' +
        h.itemIndex.toString() +
        ' off=' +
        h.charOffset.toString() +
        ' blk=' +
        blk.toString() +
        ' ch=' +
        ch.toString() +
        ' frags=' +
        frags.toString(),
  );

  // 找**最后一个** `start <= charOffset` 的片段 —— 不需要片段长度：
  // 片段按排版顺序排列，起点单调递增，落在哪两个起点之间就是哪一片。
  // **用块内偏移找片段**（用户 2026-11-20：「都按照章节来算了那你为啥不直接
  // 记下你是第几个字到第几个字呢？」）。
  //
  // `blockFragments.start` 是**块内**偏移。早先拿 `charOffset`（item 内）
  // 直接比，单位不同 ⟹ 找错片段 ⟹ 高亮偏移/抽风，而且**随字号变化**
  // （字号一变 item 划分就变，误差跟着变）。
  //
  // 现在优先用 `blockCharOffset`（创建时算好的块内偏移）；旧存档没有它时
  // 才退回「用 itemIndex 反推」那条路。
  // **`hintBlockOffset` 优先于按 `itemIndex` 反推**（用户 2026-11-20：
  // 「越容易 就越有 成为习惯 这条笔迹出现了问题」）。
  //
  // 存档实证：`to={p:16,i:0,o:26,b:12}` 没有 `bo`，而 `from` 有 `bo=107`。
  // 按 `itemIndex` 反推会匹配到 `start:139` 那片 ⟹ `blockOffset=165`（正确是
  // 110）⟹ 解析到第 10 页，而 `from` 在第 9 页 ⟹ 跨页切分 ⟹ 整段高亮。
  //
  // 同段两端在同一 item 时，字符差就是块内偏移差 —— 这是精确的，不是猜。
  // `ignoreBlockOffset` = 强制走「按 charOffset（旧存档/本排版内偏移）反推」的
  // 候选解：projectMark 会把它和 bo 解各算一份、拿存档 rects 对一下再挑。
  int? blockOffset = ignoreBlockOffset ? null : (h.blockCharOffset ?? hintBlockOffset);
  if (blockOffset == null) {
    // 旧存档：没有块内偏移，只能从 `itemIndex` 反推。
    //
    // **但 `itemIndex` 是旧排版的**（用户 2026-11-20：「现在根本就不随着重排」）。
    // 重排后同一块可能落在完全不同的 item 上 ⟹ 匹配不上 ⟹ 早先直接 return null
    // ⟹ 整条笔记救不回来。
    //
    // 兜底：匹配不上时把 `charOffset` 当块内偏移用。它至少是「这一块里的第几个
    // 字」的量级（item 内偏移 <= 块内偏移），落在正确的片段区间里，
    // 比「整条不画」好得多。
    // **优先匹配「这一页的那一片」**：f.page 是章内页号，itemIndex 只在
    // 本页内有意义。只比 itemIndex 会命中别的页上同下标的片段。
    final int relPage = h.page - slot.firstPage;
    for (final ({int page, int start, int itemIndex}) f in frags) {
      if (f.page == relPage && f.itemIndex == h.itemIndex) {
        blockOffset = f.start + h.charOffset;
        break;
      }
    }
    if (blockOffset == null) {
      for (final ({int page, int start, int itemIndex}) f in frags) {
        if (f.itemIndex == h.itemIndex) {
          blockOffset = f.start + h.charOffset;
          break;
        }
      }
    }
    blockOffset ??= h.charOffset;
  }

  final ({int page, int start, int itemIndex})? best = pickFragment(
    frags,
    blockOffset,
  );
  if (best == null) return null;

  final int page = slot.firstPage + best.page;
  final int innerOff = blockOffset - best.start;
  final LaidOutPage? laid = book.laidOutAt(page);
  if (laid != null) {
    for (final PagedLineBox b in pagedLines(laid)) {
      if (b.blockIndex != blk) continue;
      final int lineStart = b.blockStart ?? best.start + b.start;
      final int lineEnd = b.blockEnd ?? best.start + b.end;
      if (blockOffset < lineStart || blockOffset > lineEnd) continue;
      // 把块内字符位置还原为当前 item 内偏移。
      //
      // 必须加 b.start：blockOffset 与 lineStart 都是块内绝对偏移，两者相减
      // 只得到「行内偏移」；item 内偏移还要加上这一行在 item 里的起点。
      return (
        page: page,
        itemIndex: b.itemIndex,
        charOffset: b.start + (blockOffset - lineStart),
      );
    }
  }
  return (page: page, itemIndex: best.itemIndex, charOffset: innerOff);
}

/// 把端点换成「解析后的页号 + 解析后的 item 下标」，字符偏移不变。
PagedTextHit _withResolved(
  PagedTextHit h,
  ({int page, int itemIndex, int charOffset}) r,
) => PagedTextHit(
  page: r.page,
  itemIndex: r.itemIndex,
  charOffset: r.charOffset,
  blockIndex: h.blockIndex,
  chapterIndex: h.chapterIndex,
  blockCharOffset: h.blockCharOffset,
);
/// 两组矩形有多吻合（0..1）：A 里每条能在 B 里找到重叠 ≥ 半的，就算命中。
/// 只用于打破「bo 解 / charOffset 解」的平局，不参与任何渲染或命中。
double _rectMatchScore(List<ui.Rect>? a, List<ui.Rect> b) {
  if (a == null || a.isEmpty || b.isEmpty) return 0;
  int hit = 0;
  for (final ui.Rect r in a) {
    for (final ui.Rect q in b) {
      final ui.Rect inter = r.intersect(q);
      if (inter.width <= 0 || inter.height <= 0) continue;
      final double ia = inter.width * inter.height;
      final double minArea = math.min(r.width * r.height, q.width * q.height);
      if (minArea > 0 && ia / minArea >= 0.5) {
        hit++;
        break;
      }
    }
  }
  return hit / a.length;
}
