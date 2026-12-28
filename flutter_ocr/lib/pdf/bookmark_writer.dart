// 把目录树写进 PDF：层级书签 + 目录页内链跳转。
//
// 分工：
//   * 读（目录识别 spans / 文字层复核 / 像素比对）走 pdfium；
//   * 写走 pdf_document 的一次增量追加（pdf_outline_writer.dart）。
// 本文件负责"读到的目录 → 写什么"这一层：把 TocNode 树摊成书签计划、把目录页
// 条目摊成内链计划（含点击矩形），然后交给 writeTocSync。
//
// 坐标系：点击区一律在"像素口径（左上原点、y 向下）"里算完，换成 pt 之后仍是
// y 向下，由计划矩形直接带走；真正翻成 PDF 原生坐标（左下原点、y 向上）只在
// 写入层的 planRectToPdfRect 一处发生（pdf_outline_writer.dart，单测钉住）。
// 全程不出现 pageHeight——翻 y 用的是该页的 /MediaBox，非零左下角也吃得下。
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Rect;

import '../toc/toc.dart';
import 'pdf_outline_writer.dart';

/// 一条目录页内链的完整计划（写盘前就定下来，也可用于验收复核）。
class TocLinkPlan {
  const TocLinkPlan({
    required this.fromPageIndex,
    required this.rect,
    required this.targetPageIndex,
    required this.title,
    required this.lineBboxPx,
  });

  /// 内链所在的目录页，0-based。
  final int fromPageIndex;

  /// 点击区，**左上原点、y 向下、单位 pt**。
  ///
  /// 落到 PDF 里会被 planRectToPdfRect 翻成
  /// [left, mediaBox.top-bottom, right, mediaBox.top-top]。
  final Rect rect;

  /// 跳转目标页，0-based。
  final int targetPageIndex;

  /// 该条目标题（诊断用）。
  final String title;

  /// 对应合并行的像素 bbox [x0, y0, x1, y1]（spans.json 口径）。
  final List<double> lineBboxPx;

  @override
  String toString() =>
      'TocLinkPlan(p' +
      fromPageIndex.toString() +
      ' -> p' +
      targetPageIndex.toString() +
      ', rect=' +
      '[' +
      rect.left.toStringAsFixed(1) +
      ', ' +
      rect.top.toStringAsFixed(1) +
      ', ' +
      rect.right.toStringAsFixed(1) +
      ', ' +
      rect.bottom.toStringAsFixed(1) +
      '], "' +
      title +
      '")';
}

/// 页码段表的来源（[planTocLinks] / [BookmarkWriteResult] 都会带出来，便于排查
/// 「内链为什么落在印刷页」这类问题）。
enum PageMapSource {
  /// 调用方显式传入的段表（以传入的为准）。
  external,

  /// 调用方没传，由本函数用 buildPageMapFromSpans(spansByPage) 自建。
  selfBuilt,

  /// 既没传、也建不出来 -> 内链目标页退回 printPage + 校准偏移。
  none,
}

/// planTocLinks 的结果。
class TocLinkPlanSet {
  const TocLinkPlanSet({
    required this.tocPageIndices,
    required this.links,
    required this.warnings,
    this.pageMapSource = PageMapSource.none,
    this.pageSegments = const <PageSegment>[],
  });

  /// 识别出的目录页（0-based）。
  final List<int> tocPageIndices;

  /// 可写的内链（printPage 缺失/越界的已剔除）。
  final List<TocLinkPlan> links;

  /// 被跳过的条目及原因。
  final List<String> warnings;

  /// 本次算目标页用的段表是**外部传入**还是**自建**（见 [PageMapSource]）。
  final PageMapSource pageMapSource;

  /// 本次实际用到的段表（自建时也回填在这里，验收可直接复核）。
  final List<PageSegment> pageSegments;

  /// 段表来源/规模的单行描述（日志用）。
  String get pageMapSummary =>
      '段表=' +
      (pageMapSource == PageMapSource.external
          ? '外部传入'
          : pageMapSource == PageMapSource.selfBuilt
              ? '自建(buildPageMapFromSpans)'
              : '无(退回校准偏移)') +
      ' ' +
      pageSegments.length.toString() +
      ' 段';
}

/// 一个待写书签（扁平，带层级）。
class TocBookmarkPlan {
  const TocBookmarkPlan({
    required this.title,
    required this.level,
    required this.pageIndex,
  });

  final String title;
  final int level;

  /// 0-based PDF 物理页。
  final int pageIndex;

  @override
  String toString() =>
      'TocBookmarkPlan(L' +
      level.toString() +
      ' p' +
      pageIndex.toString() +
      ' "' +
      title +
      '")';
}

/// flattenToc 的结果。
class TocBookmarkPlanSet {
  const TocBookmarkPlanSet({required this.bookmarks, required this.warnings});

  final List<TocBookmarkPlan> bookmarks;
  final List<String> warnings;
}

/// 把 pdfium 读到的扁平 outline 换成书签计划（工具函数）。
///
/// 与 [flattenTocNodes] 用同一套"写入栈"规则，因此读回来的层级与实际写进去的
/// 层级一致；page 为 null 的原有节点会被跳过并记 warning（写不出目标页）。
///
/// 写路径**不再用它**：重建模式只写我们自己的树，不回写原有书签。留着是因为它
/// 是"读回来的 outline 能不能原样再写出去"的唯一实现，排障时还要用。
TocBookmarkPlanSet plansFromFlatOutline(
  List<TocNode> flat, {
  int? pageCount,
  int maxDepth = 6,
}) {
  final bookmarks = <TocBookmarkPlan>[];
  final warnings = <String>[];
  final stack = <int>[];
  for (final n in flat) {
    final treeLevel = math.min(math.max(n.level, 1), maxDepth);
    while (stack.isNotEmpty && stack.last >= treeLevel) {
      stack.removeLast();
    }
    final effective = stack.length + 1;
    final page = n.page;
    if (page == null || page < 1) {
      warnings.add('原有书签无法重建（无目标页）: "' + n.title + '"');
      continue;
    }
    if (pageCount != null && page > pageCount) {
      warnings.add(
        '原有书签无法重建（page=' +
            page.toString() +
            ' > 页数 ' +
            pageCount.toString() +
            '）: "' +
            n.title +
            '"',
      );
      continue;
    }
    bookmarks.add(
      TocBookmarkPlan(title: n.title, level: effective, pageIndex: page - 1),
    );
    stack.add(treeLevel);
  }
  return TocBookmarkPlanSet(bookmarks: bookmarks, warnings: warnings);
}

/// 写回结果。
class BookmarkWriteResult {
  const BookmarkWriteResult({
    required this.bookmarksWritten,
    required this.linksWritten,
    required this.pagesTouched,
    required this.bytesIn,
    required this.bytesOut,
    required this.warnings,
    required this.links,
    required this.bookmarks,
    required this.timings,
    this.rebuiltExisting = 0,
    this.pageMapSource = PageMapSource.none,
    this.pageMapSegments = 0,
    this.linksSkippedAsDuplicate = 0,
  });

  /// 本次新增（来自目录树）的书签节点数，**不含**重建的原有书签。
  final int bookmarksWritten;

  /// 本次新增的内链注释数。
  final int linksWritten;

  /// 被加上内链的目录页数。
  final int pagesTouched;

  /// 输入 PDF 字节数。
  final int bytesIn;

  /// 输出 PDF 字节数。
  final int bytesOut;

  /// 跳过的节点/条目及原因（page 为 null、页码越界等）。
  final List<String> warnings;

  /// 写进去的内链计划（验收时按它复核矩形）。
  final List<TocLinkPlan> links;

  /// 写进去的书签计划。
  final List<TocBookmarkPlan> bookmarks;

  /// 各阶段耗时（毫秒）：read / plan / write / saveFile / total。
  final Map<String, int> timings;

  /// **已废弃：恒为 0。**
  ///
  /// 它曾经表示"以 rebuildOutline 模式回写的原有书签数"（那时写进 PDF 的总数
  /// = [bookmarksWritten] + [rebuiltExisting]）。重建模式现在只清空原有顶层
  /// 书签、只写我们自己的树，原书签既不读回也不回写，所以写进 PDF 的总数就是
  /// [bookmarksWritten]，这个计数再没有第二个来源。字段保留只为不打断已有调用
  /// 方的编译（ocr_test 的 e2e 脚本还在打印它）。
  final int rebuiltExisting;

  /// 内链目标页用的段表是外部传入还是 [writeBookmarksAndLinks] 自建
  /// （排查「内链落在印刷页」时先看这一项）。
  final PageMapSource pageMapSource;

  /// 该段表的段数（0 表示没有段表，内链目标页只能是近似值）。
  final int pageMapSegments;

  /// 计划里命中「目标页相同 + 矩形 IoU >= 阈值」的已有内链、于是没写的条数。
  ///
  /// 这是内链写入幂等的证据：同一输入第 2 次运行时，[linksWritten] = 0、
  /// 本项 = 计划条数，PDF 里的 /Link 总数不再增长（关闭 dedupeExistingLinks 时
  /// 恒为 0，表现为纯追加的旧行为）。
  final int linksSkippedAsDuplicate;

  @override
  String toString() =>
      'BookmarkWriteResult(bookmarks=' +
      bookmarksWritten.toString() +
      ', links=' +
      linksWritten.toString() +
      (linksSkippedAsDuplicate > 0
          ? '(跳过重复 ' + linksSkippedAsDuplicate.toString() + ')'
          : '') +
      ', pagesTouched=' +
      pagesTouched.toString() +
      ', in=' +
      bytesIn.toString() +
      ' B, out=' +
      bytesOut.toString() +
      ' B, warnings=' +
      warnings.length.toString() +
      ', timings=' +
      timings.toString() +
      ', pageMap=' +
      (pageMapSource == PageMapSource.external
          ? '外部传入'
          : pageMapSource == PageMapSource.selfBuilt
          ? '自建'
          : '无') +
      '(' +
      pageMapSegments.toString() +
      '段)' +
      ')';
}

/// 把嵌套目录树摊成扁平书签计划（先序、带 level）。
///
/// [page] 为 null 或 <1 的节点**不写书签**并记 warning——绝不把 null 当 0 跳到
/// 第一页；它的子节点仍会尝试写入（挂到最近一个存活祖先下）。
///
/// 层级不是照抄 node.level：跳过的节点在图里不存在，它下面那一层的节点会被
/// 提上去（想直接挂在第一页上就是错的），所以这里用"写入栈"复算真实层级——
/// 与 [writeTocSync] 里建树用的规则完全相同，于是计划里的 level 就是 PDF 里
/// 实际读回来的 level。举本书的真实例子：第1章的 L1/L2/L3 前 8 条因为没有
/// 印刷页码被跳过，剩下的第一条 1.1.5 只能落在顶层（L1）；后面同级的 1.2 也
/// 是 L1，而 1.2.2 仍然正确地嵌在 1.2 之下。
TocBookmarkPlanSet flattenTocNodes(
  List<TocNode> roots, {
  int? pageCount,
  int maxDepth = 6,
}) {
  final bookmarks = <TocBookmarkPlan>[];
  final warnings = <String>[];
  // 已写入路径上各节点的"树 level"（不是复算出来的 level）。
  final stack = <int>[];

  void walk(List<TocNode> nodes, int depth) {
    for (final n in nodes) {
      final treeLevel = math.min(math.max(n.level, 1), maxDepth);
      while (stack.isNotEmpty && stack.last >= treeLevel) {
        stack.removeLast();
      }
      final effective = stack.length + 1;
      final page = n.page;
      if (page == null) {
        warnings.add('书签跳过（page=null）: "' + n.title + '"');
      } else if (page < 1) {
        warnings.add(
          '书签跳过（page=' + page.toString() + ' < 1）: "' + n.title + '"',
        );
      } else if (pageCount != null && page > pageCount) {
        warnings.add(
          '书签跳过（page=' +
              page.toString() +
              ' > 页数 ' +
              pageCount.toString() +
              '）: "' + n.title +
              '"',
        );
      } else {
        bookmarks.add(
          TocBookmarkPlan(
            title: n.title,
            level: effective,
            pageIndex: page - 1,
          ),
        );
        stack.add(treeLevel);
      }
      if (depth + 1 <= maxDepth) walk(n.children, depth + 1);
    }
  }

  walk(roots, 0);
  return TocBookmarkPlanSet(bookmarks: bookmarks, warnings: warnings);
}

/// 目录页 → 内链计划（纯计算，不碰文件）。
///
/// 点击区规格「B + C」：
///   * B 整行宽度：本页所有条目行的 min(x0_px) / max(x1_px)，左右各留
///     [padXpt]（默认 4 pt）；
///   * C 上下略扩：按该条目自己那一行的 y0_px / y1_px，上下各扩
///     [padYpt]（默认 3 pt）。
///
/// 像素换算：pt = px * 72 / [dpi]（spans 的 bbox_px 是按 [dpi] 渲染出来的）。
///
/// 目标页三种口径，按优先级：
///   1. [pageSegments] 显式传入（外部段表）-> mapPrintedToPdf，分段偏移也能算对；
///   2. 没传时**自己建**：buildPageMapFromSpans([spansByPage]) -> mapPrintedToPdf；
///   3. 只有段表建不出来（spans 里没有可用的页脚页码）才退回
///      [calibrationOffset] -> 印刷页码 + 偏移（单偏移近似）。
///
/// 第 2 条是必须的修复（缺口 B）：extractToc 内部一直用 buildPageMapFromSpans
/// 把「印刷页」换成「物理页」，而 planTocLinks 以前不看 spans、只认调用方传进来
/// 的段表；调用方不传（默认路径就没人传）时目标页退化成 printPage + 偏移，
/// 于是内链全部落在**印刷页**上。实测《宏观经济学二十五讲》（496 页，偏移 +21）：
/// 书签用的是物理页（正确），内链却写成了 16/16/16/16/19/19……，
/// 应为 37/37/37/37/40/40……，整整差 21 页。两条路径口径不一致，用户点目录
/// 条目会跳到正文里毫不相干的地方。现在两条路径都走同一张段表。
///
/// 用了哪张段表会记在 [TocLinkPlanSet.pageMapSource] 里（外部传入 / 自建 / 无）。
///
/// [useV2] 默认 true：条目来自 V2 解析器（toc_parse_v2.dart 的
/// parseTocPagesV2，带 bboxPx / pageIndex、跨页合并、续行合并）。
/// 这一点是必需的修复：V1 的 parseTocPage 只认「标题 + **右侧**印刷页码」，
/// 而本书（465 页）目录是 `341／第二十章 …`（页码在左、／分隔）——
/// 用 V1 解析出 0 条，`/Link` 恒为 0。传 useV2: false 可回到 V1（合成用例/回归用）。
TocLinkPlanSet planTocLinks({
  required List<Object?> spansByPage,
  double dpi = 200.0,
  int? calibrationOffset,
  List<PageSegment>? pageSegments,
  /// 多个页码差值（>= 2 时按「印刷页码回落 = 换体系」分段），与书签树共用
  /// mapPrintedPagesByRuns，保证内链与书签跳到同一页。null = 单差值老路径。
  List<int>? pageOffsetDeltas,
  double padXpt = 4.0,
  double padYpt = 3.0,
  int maxScan = 20,
  int? pageCount,
  bool useV2 = true,
  /// 目录页下标（0-based）。给了就**只解析这几页**，不再自己找目录页 ——
  /// 产品现在只走「用户指定目录页」这条路，写层不该再猜一遍（猜出来的目录页
  /// 与用户指定的不同时，/Link 矩形会落到错的页上）。null = 旧行为。
  List<int>? tocPages,
}) {
  if (dpi <= 0) {
    throw ArgumentError.value(dpi, 'dpi', '必须为正数');
  }
  final scale = 72.0 / dpi;
  final total = pageCount ?? spansByPage.length;
  final warnings = <String>[];
  final links = <TocLinkPlan>[];

  // 段表：外部传入优先，没传就自己建（与 extractToc 内部同一套口径）。
  final bool segmentsGiven = pageSegments != null && pageSegments.isNotEmpty;
  final List<PageSegment> segments = segmentsGiven
      ? pageSegments
      : buildPageMapFromSpans(spansByPage);
  final PageMapSource pageMapSource = segmentsGiven
      ? PageMapSource.external
      : segments.isNotEmpty
      ? PageMapSource.selfBuilt
      : PageMapSource.none;

  final List<int> pages =
      tocPages ?? findTocPages(spansByPage, maxScan: maxScan);

  // 条目按「来自哪一页目录」分组（B 规则是逐页算的）。
  final entriesByPage = <int, List<TocEntry>>{};
  List<TocEntry> flattened = const <TocEntry>[];
  if (useV2) {
    flattened = flattenTocEntries(tocPageRoots(spansByPage, pages));
    for (final e in flattened) {
      final pi = e.pageIndex;
      if (pi == null) continue;
      entriesByPage.putIfAbsent(pi, () => <TocEntry>[]).add(e);
    }
  } else {
    for (final pi in pages) {
      final pageSpans = spansByPage[pi];
      if (pageSpans is! Map<String, Object?>) continue;
      final parsed = parseTocPage(pageSpans);
      if (parsed.isNotEmpty) entriesByPage[pi] = parsed;
    }
  }

  // 多差值：与书签树用同一个排序函数重排同一棵树，展平后逐条记目标页。
  // 用对象身份的 Map 记住「这条展平条目 -> 目标页」，再把**同一批对象**按来源页
  // 分组；不重建第二棵树、不靠 bbox 几何键，书签与内链必然跳到同一页。
  final Map<TocEntry, int?> multiTargets = Map<TocEntry, int?>.identity();
  if (pageOffsetDeltas != null &&
      pageOffsetDeltas.length >= 2 &&
      useV2 &&
      flattened.isNotEmpty) {
    final seq = flattenTocEntries(
      orderForMultiDelta<TocEntry>(
        tocPageRoots(spansByPage, pages),
        (TocEntry e) => e.printPage,
        (TocEntry e) => e.children,
        (TocEntry e, List<TocEntry> kids) => TocEntry(
              title: e.title,
              num: e.num,
              levelHint: e.levelHint,
              printPage: e.printPage,
              bboxPx: e.bboxPx,
              rawPageNum: e.rawPageNum,
              minXmin: e.minXmin,
              avgYmin: e.avgYmin,
              pageIndex: e.pageIndex,
              children: kids,
            ),
      ),
    );
    final mapped = mapPrintedPagesByRuns(
      <int?>[for (final e in seq) e.printPage],
      pageOffsetDeltas,
    );
    for (var i = 0; i < seq.length; i++) {
      multiTargets[seq[i]] = mapped[i];
    }
    entriesByPage.clear();
    for (final e in seq) {
      final pi = e.pageIndex;
      if (pi == null) continue;
      entriesByPage.putIfAbsent(pi, () => <TocEntry>[]).add(e);
    }
  }

  final sourcePages = entriesByPage.keys.toList()..sort();
  for (final pi in sourcePages) {
    final entries = entriesByPage[pi]!;
    if (entries.isEmpty) continue;

    // B：整行宽度取本页所有条目行的并集左右界。
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    for (final e in entries) {
      final b = e.bboxPx;
      if (b == null || b.length < 4) continue;
      minX = math.min(minX, b[0]);
      maxX = math.max(maxX, b[2]);
    }
    if (!minX.isFinite || !maxX.isFinite) {
      warnings.add('目录页 p' + (pi + 1).toString() + ' 无可用 bbox，整页跳过');
      continue;
    }

    for (final e in entries) {
      final b = e.bboxPx;
      if (b == null || b.length < 4) {
        warnings.add('内链跳过（无 bbox）: "' + e.title + '"');
        continue;
      }
      final printPage = e.printPage;
      if (printPage == null) {
        warnings.add('内链跳过（条目无印刷页码）: "' + e.title + '"');
        continue;
      }
      final int target;
      if (multiTargets.containsKey(e)) {
        final int? mapped = multiTargets[e];
        if (mapped == null) {
          warnings.add('内链跳过（多页码体系无印刷页码）: "' + e.title + '"');
          continue;
        }
        target = mapped;
      } else if (segments.isNotEmpty) {
        final mapped = mapPrintedToPdf(segments, printPage);
        if (mapped == null) {
          warnings.add(
            '内链跳过（印刷页 ' +
                printPage.toString() +
                ' 映射不到物理页）: "' +
                e.title +
                '"',
          );
          continue;
        }
        target = mapped;
      } else {
        target = printPage + (calibrationOffset ?? 0);
      }
      if (target < 1 || target > total) {
        warnings.add(
          '内链跳过（目标页 ' +
              target.toString() +
              ' 越界，共 ' +
              total.toString() +
              ' 页）: "' +
              e.title +
              '"',
        );
        continue;
      }
      // 换算：px -> pt，y 仍是"向下"（翻成 PDF 坐标只发生在写入层）。
      final left = minX * scale - padXpt;
      final width = (maxX - minX) * scale + 2 * padXpt;
      final top = b[1] * scale - padYpt;
      final height = (b[3] - b[1]) * scale + 2 * padYpt;
      links.add(
        TocLinkPlan(
          fromPageIndex: pi,
          rect: Rect.fromLTWH(left, top, width, height),
          targetPageIndex: target - 1,
          title: e.title,
          lineBboxPx: List<double>.of(b),
        ),
      );
    }
  }

  return TocLinkPlanSet(
    tocPageIndices: pages,
    links: links,
    warnings: warnings,
    pageMapSource: pageMapSource,
    pageSegments: segments,
  );
}

/// 把目录树写进 PDF：层级书签 + 目录页内链，产出新文件。
///
/// 内链目标页：不传 [pageSegments] 时由 [planTocLinks] 用
/// buildPageMapFromSpans(spansByPage) 自建段表（与 extractToc 同口径），
/// 结果里 [BookmarkWriteResult.pageMapSource] 标出用的是自建还是外部传入的段表。
///
/// 两种模式：
///   * 追加（默认，[rebuildOutline] = false）：输入自带的 /Outlines 一律保留，
///     新书签追加在其后（不清空）；
///   * 重建（[rebuildOutline] = true）：清空原有顶层书签，**只写** roots 这一棵
///     树——发行方的旧书签不保留，也不读回来再拼一遍（下面有说明）。
/// 两种模式写盘都是一次增量追加（原文 + 追加段）；页面内容流、字体、已有隐形
/// 文字层根本不进写路径，输出前缀与输入逐字节相同（单测 pdf_outline_writer_test.dart 钉住）。
///
/// [tocSource] 是 extractToc 的 info['source']（'outline' / 'toc_page' /
/// 'none'）。传 'outline' 表示 roots 就是从**这份输入自带**的 /Outlines 解析
/// 出来的：那本次调用本质是"把已有书签再写一遍"（重建 = 清掉原来的 N 条只写
/// 我们的，追加 = 留下 2N 条），于是会在 [BookmarkWriteResult.warnings] 里明说
/// 一句。不改行为、不抛异常，只提示；不传则不提示。
BookmarkWriteResult writeBookmarksAndLinks({
  required String inputPath,
  required String outputPath,
  required List<TocNode> roots,
  required List<Object?> spansByPage,
  double dpi = 200.0,
  int? calibrationOffset,
  List<PageSegment>? pageSegments,
  /// 多个页码差值，透传给 [planTocLinks]。null = 单差值老路径。
  List<int>? pageOffsetDeltas,
  double padXpt = 4.0,
  double padYpt = 3.0,
  int maxScan = 20,
  int? pageCount,
  bool fitPageForBookmarks = true,
  bool rebuildOutline = false,
  bool useV2 = true,
  String? tocSource,
  bool dedupeExistingLinks = true,
  double linkIouThreshold = 0.8,
  /// 目录页下标（0-based），透传给 [planTocLinks]：给了就只解析这几页。
  List<int>? tocPages,
  /// 手动录入目录专用：给了就跳过 planTocLinks，直接用这批内链计划。
  /// null（默认）= 老路径逐字不变；空表 = 只写书签、0 内链。
  List<TocLinkPlan>? linkOverrides,
}) {
  final timings = <String, int>{};
  final sw = Stopwatch()..start();
  final warnings = <String>[];

  final inputFile = File(inputPath);
  final inputBytes = inputFile.readAsBytesSync();
  final bytesIn = inputBytes.length;
  timings['read'] = sw.elapsedMilliseconds;

  sw.reset();
  final total = pageCount ?? spansByPage.length;
  // 追加（默认）还是"清空 + 换成我们的树"（rebuildOutline）。
  //
  // 这条分叉过去多绕了一圈：旧写入库（Syncfusion）向已有 /Outlines 追加书签
  // 时会把**原有最后一个同级书签**的 /Dest 写坏（封底 -> "Ł"），所以旧代码先
  // 用 pdfium 读出原有书签（标题逐字可信），再 clear 后把"读回来的一份 + 我们
  // 的一份"拼在一起全量重写。那个损坏随写入层换成 pdf_document 的增量追加而
  // 消失（原 /Outlines 的字典根本不进写路径，不可能被改坏），所以这套规避机制
  // 连同它的"读回原书签再拼进来"一起删掉了。
  //
  // 现在的语义就是产品语义：rebuildOutline=true = 换成我们自己的目录树，发行
  // 方的旧书签不保留（写入层 clearFirst 摘掉原有顶层条目，只写 newPlans）；
  // rebuildOutline=false = 纯追加，原有 /Outlines 原样保留（行为与迁移前一致）。
  final newPlans = flattenTocNodes(roots, pageCount: total);
  // 防呆：roots 若本来就来自这份输入的 /Outlines（extractToc 的 source ==
  // 'outline'），这次调用其实是"把已有书签再写一遍"——重建模式会清掉原有 N 条
  // 只写我们这 N 条，追加模式则会留下 2N 条重复。两种都可能是有意的，所以不改
  // 行为，只在 warnings 里把话说明白。
  if (tocSource == 'outline') {
    final existing = countOutlineItems(inputBytes);
    if (existing > 0) {
      final have = existing.toString();
      final ours = newPlans.bookmarks.length.toString();
      warnings.add(
        rebuildOutline
            ? '输入已含 ' +
                  have +
                  ' 条书签，且条目来自该书的 /Outlines；本次为重写而非新增'
                  '（原有书签已清空，只写我们的 ' +
                  ours +
                  ' 条）'
            : '输入已含 ' +
                  have +
                  ' 条书签，且条目来自该书的 /Outlines；本次为追加而非新增'
                  '（写出后 = 原有 ' +
                  have +
                  ' 条 + 我们的 ' +
                  ours +
                  ' 条）',
      );
    }
  }
  final TocLinkPlanSet linkPlans;
  if (linkOverrides != null) {
    linkPlans = TocLinkPlanSet(
      tocPageIndices: <int>{
        for (final TocLinkPlan l in linkOverrides) l.fromPageIndex,
      }.toList(),
      links: linkOverrides,
      warnings: <String>[],
      pageMapSource: PageMapSource.external,
    );
  } else {
    linkPlans = planTocLinks(
      spansByPage: spansByPage,
      tocPages: tocPages,
      dpi: dpi,
      calibrationOffset: calibrationOffset,
      pageSegments: pageSegments,
      pageOffsetDeltas: pageOffsetDeltas,
      padXpt: padXpt,
      padYpt: padYpt,
      maxScan: maxScan,
      pageCount: total,
      useV2: useV2,
    );
  }
  warnings
    ..addAll(newPlans.warnings)
    ..addAll(linkPlans.warnings);
  timings['plan'] = sw.elapsedMilliseconds;

  sw.reset();
  final written = writeTocSync(
    inputBytes: inputBytes,
    bookmarks: newPlans.bookmarks
        .map(
          (b) => TocBookmarkSpec(
            title: b.title,
            level: b.level,
            pageIndex: b.pageIndex,
          ),
        )
        .toList(),
    links: linkPlans.links
        .map(
          (l) => InternalLinkSpec(
            pageIndex: l.fromPageIndex,
            rect: l.rect,
            targetPageIndex: l.targetPageIndex,
          ),
        )
        .toList(),
    fitPageForBookmarks: fitPageForBookmarks,
    clearFirst: rebuildOutline,
    dedupeExistingLinks: dedupeExistingLinks,
    linkIouThreshold: linkIouThreshold,
  );
  timings['write'] = sw.elapsedMilliseconds;
  if (written.linksSkippedAsDuplicate > 0) {
    warnings.add(
      '内链去重：计划 ' +
          linkPlans.links.length.toString() +
          ' 条，其中 ' +
          written.linksSkippedAsDuplicate.toString() +
          ' 条目标页与矩形都与已有 /Link 重合（IoU >= ' +
          linkIouThreshold.toStringAsFixed(2) +
          '），已跳过不重复写（原有内链保持不变）。',
    );
  }

  sw.reset();
  final outFile = File(outputPath);
  final parentDir = outFile.parent;
  if (!parentDir.existsSync()) parentDir.createSync(recursive: true);
  outFile.writeAsBytesSync(written.bytes, flush: true);
  timings['saveFile'] = sw.elapsedMilliseconds;
  timings['total'] = timings['read']! +
      timings['plan']! +
      timings['write']! +
      timings['saveFile']!;

  final touched = <int>{};
  for (final l in linkPlans.links) {
    touched.add(l.fromPageIndex);
  }

  return BookmarkWriteResult(
    // rebuiltExisting 已废弃（恒 0）：重建模式不再回写原有书签。
    bookmarksWritten: newPlans.bookmarks.length,
    // 真正写进 PDF 的条数（去重后），不是计划条数。
    linksWritten: written.linksAdded,
    linksSkippedAsDuplicate: written.linksSkippedAsDuplicate,
    pagesTouched: touched.length,
    bytesIn: bytesIn,
    bytesOut: written.bytes.length,
    warnings: warnings,
    links: linkPlans.links,
    bookmarks: newPlans.bookmarks,
    timings: timings,
    pageMapSource: linkPlans.pageMapSource,
    pageMapSegments: linkPlans.pageSegments.length,
  );
}

/// 同步写回：一棵书签树 + 一批内链注释，一次增量追加。
///
/// 与 writeTocToPdf（pdf_outline_writer.dart 的 async 外壳）是同一套操作，
/// 只差 event loop 往返；这里放在写目录这条链上，因为它要一次吃下 348 页 68 MB
/// 的文件，计时更贴近产品里的单次调用。
///
/// 原子性由写入层保证：所有 add 只在内存 editor 上，saveTail() 是最后一步，
/// 任何一条失败都直接抛出、不返回字节——绝不写半成品。页码越界在动任何状态
/// 之前就校验掉了。
PdfOutlineWriteResult writeTocSync({
  required List<int> inputBytes,
  required List<TocBookmarkSpec> bookmarks,
  List<InternalLinkSpec> links = const <InternalLinkSpec>[],
  bool fitPageForBookmarks = true,
  bool clearFirst = false,
  bool expandChildren = false,
  String password = '',
  bool dedupeExistingLinks = true,
  double linkIouThreshold = 0.8,
}) =>
    writeOutline(
      inputBytes: inputBytes,
      bookmarks: bookmarks,
      links: links,
      clearFirst: clearFirst,
      expandChildren: expandChildren,
      fitPageForBookmarks: fitPageForBookmarks,
      password: password,
      dedupeExistingLinks: dedupeExistingLinks,
      linkIouThreshold: linkIouThreshold,
    );
