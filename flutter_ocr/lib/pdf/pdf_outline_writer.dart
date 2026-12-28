// 把层级书签 + 目录页内链写进 PDF：纯增量追加。
//
// 迁移来源：本文件取代了原先基于商业许可 PDF 写入库的实现（那个依赖因发布
// 阻断已整体移除，历史见 docs/目录书签与内链-交付说明.md）。写入层现在用
// pdf_document 12.0.0（Apache-2.0，纯 Dart COS 编辑器），两本真书的等价性
// 验证见 ocr_test/bin/pd_doc_probe.dart 与报告 .tmp/pd_doc/REPORT.md
// （书签读回 0 差异 / 内链逐条对 / 文字层相同 / 像素 maxDiff 0；xref 流、
// 对象流、线性化、加密、以及「/Outlines 是直接字典」的输入也都吃得下）。
//
// 为什么不是 pdfium：FPDFBookmark_* 全是只读，pdfium 写不出 /Outlines。
// 读写分工不变——读（目录识别、文字层校验、像素比对）留在 pdfium，判据一个
// 字节都不变；写只发生在 PdfEditor 的一次 saveTail() 里。
//
// 输出 = 输入字节 + 追加段，out[0 .. len(in)] 与输入逐字节相同。页面内容流、
// 字体、已有隐形文字层根本没有进写路径，所以"写书签不动正文"不是测出来的，
// 是结构上不可能动。
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:pdf_cos/pdf_cos.dart' as cos;
import 'package:pdf_document/pdf_document.dart' as pd;

/// 一个待写入的书签节点。
///
/// [level] 从 1 开始：比当前栈顶 level 大就挂成它的子节点，否则回溯到第一个
/// level 更小的祖先。与 toc 侧 TocNode.level 语义一致。
class TocBookmarkSpec {
  const TocBookmarkSpec({
    required this.title,
    required this.level,
    required this.pageIndex,
  });

  final String title;
  final int level;

  /// 0-based PDF 物理页，写成 /Dest [pageRef /Fit]。
  final int pageIndex;

  @override
  String toString() => 'TocBookmarkSpec(level=' + level.toString() +
      ', page=' + pageIndex.toString() + ', "' + title + '")';
}

/// 一条目录页内链：点 [pageIndex] 上 [rect] 这块区域，跳到 [targetPageIndex]。
///
/// [rect] 用**左上原点、y 向下**的页面坐标（与 Flutter 绘制 API 同一套口径，
/// 也是 planTocLinks 产出的那一份）。写进 PDF 前由 [planRectToPdfRect] 翻成
/// PDF 原生的**左下原点、y 向上**，所以调用方全程不出现页高。
class InternalLinkSpec {
  const InternalLinkSpec({
    required this.pageIndex,
    required this.rect,
    required this.targetPageIndex,
  });

  final int pageIndex;
  final Rect rect;
  final int targetPageIndex;
}

/// 写回结果。
class PdfOutlineWriteResult {
  const PdfOutlineWriteResult({
    required this.bytes,
    required this.bytesIn,
    required this.tailBytes,
    required this.bookmarksAdded,
    required this.linksAdded,
    required this.removedExisting,
    required this.timings,
    this.linksSkippedAsDuplicate = 0,
  });

  /// 完整的输出 PDF 字节（输入 + 追加段）。
  final Uint8List bytes;

  /// 输入 PDF 字节数。
  final int bytesIn;

  /// 追加段（saveTail）字节数；文件体积增量就是它。
  final int tailBytes;

  /// 本次新增的书签节点数（不含文档原有的）。
  final int bookmarksAdded;

  /// 本次新增的内链注释数（去重后真正写进 PDF 的条数）。
  final int linksAdded;

  /// 因为「目标页相同 + 矩形 IoU >= 阈值」而已有同名链接、于是没写的条数。
  ///
  /// 这一项让 linksOnly 变成幂等操作：同一输入反复跑，第 2 次起
  /// [linksAdded] = 0、本项 = 计划条数，PDF 里的 /Link 总数不再增长。
  final int linksSkippedAsDuplicate;

  /// clearFirst 时被清掉的原有顶层书签数（含其子树）。
  final int removedExisting;

  /// 各阶段耗时（毫秒）：open / clear / outline / links / save / concat。
  final Map<String, int> timings;

  int get byteLength => bytes.length;

  @override
  String toString() => 'PdfOutlineWriteResult(outline=' +
      bookmarksAdded.toString() +
      ', links=' +
      linksAdded.toString() +
      (linksSkippedAsDuplicate > 0
          ? '(跳过重复 ' + linksSkippedAsDuplicate.toString() + ')'
          : '') +
      ', removed=' +
      removedExisting.toString() +
      ', in=' +
      bytesIn.toString() +
      ' B, tail=' +
      tailBytes.toString() +
      ' B, out=' +
      bytes.length.toString() +
      ' B, timings=' +
      timings.toString() +
      ')';
}

/// 计划矩形（左上原点、y 向下、pt）→ PDF 原生矩形（左下原点、y 向上）。
///
/// 这是整条迁移链里唯一会静默错位的地方：翻错一行，所有内链整体上下颠倒，
/// 而书签和文字层全都正常，肉眼只能发现"点了跳不到"。用 [mediaBox] 而不是
/// 裸页高，既吃掉非零左下角，也不吃 float32 页高的漂移。
pd.PdfRect planRectToPdfRect(Rect rect, pd.PdfRect mediaBox) => pd.PdfRect(
      mediaBox.left + rect.left,
      mediaBox.top - rect.bottom,
      mediaBox.left + rect.right,
      mediaBox.top - rect.top,
    );

/// 两个 PDF 原生矩形（左下原点、y 向上）的交集/并集面积比（IoU，0..1）。
///
/// 去重判据只比 /Rect：内部 /QuadPoints 是同一块区域的细分，/Rect 是它们的
/// 外接框，同一条链接两次写出来的 /Rect 是可比的；不值得为此把四边形的
/// 顶点序列也拉进来比（两种顺序都合法，比了反而更多假阴性）。
double linkRectIou(pd.PdfRect a, pd.PdfRect b) {
  final w = (a.right < b.right ? a.right : b.right) -
      (a.left > b.left ? a.left : b.left);
  final h = (a.top < b.top ? a.top : b.top) -
      (a.bottom > b.bottom ? a.bottom : b.bottom);
  if (w <= 0 || h <= 0) return 0;
  final inter = w * h;
  final union = a.width * a.height + b.width * b.height - inter;
  return union <= 0 ? 0 : inter / union;
}

/// 一条已有内链的落点指纹：目标页（0-based）+ /Rect（PDF 原生坐标）。
typedef ExistingLink = ({int targetPageIndex, pd.PdfRect rect});

/// 读出 [pageIndex] 页**已有**的站内内链（/Link + /GoTo，或裸 /Dest）。
///
/// 只认「跳本文件某页」的链接：URI / Launch / JavaScript 之类没有目标页，
/// 与目录内链不可能是重复项，直接不进来。读的是打开时的 COS，所以必须在任何
/// 写入动作之前调用，才代表"输入自带的注解"。
List<ExistingLink> readExistingLinkAnnots(pd.PdfDocument doc, int pageIndex) {
  final out = <ExistingLink>[];
  for (final a in doc.page(pageIndex).annotations) {
    if (a is! pd.PdfLinkAnnotation) continue;
    final action = a.action;
    if (action is! pd.PdfGoToAction) continue;
    out.add((targetPageIndex: action.destination.pageIndex, rect: a.rect));
  }
  return out;
}

/// 文档里 /Link 注释的总条数（诊断/验收用；读失败一律当 0，绝不抛）。
int countLinkAnnotations(List<int> bytes, {String password = ''}) {
  try {
    final doc = pd.PdfDocument.open(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      password: password,
    );
    var n = 0;
    for (var i = 0; i < doc.pageCount; i++) {
      for (final a in doc.page(i).annotations) {
        if (a is pd.PdfLinkAnnotation) n++;
      }
    }
    return n;
  } on Object {
    return 0;
  }
}

/// 在 [inputBytes] 基础上追加书签与内链，返回重写后的整份 PDF 字节。
///
/// 追加语义：文档原有的 /Outlines 原样保留，新书签一律加到顶层（原有书签
/// 之后）。要"替换整棵树"就传 [clearFirst]。
///
/// [clearFirst] 对应原来的 rebuildOutline：pdf_document 没有 clearOutline()，
/// 所以从 COS 取顶层 /First .../Next 的 CosReference 逐条 removeOutlineItem。
///
/// 原子性：所有 add 都只发生在内存里的 editor 上，saveTail() 是最后一步。
/// 任何一条失败（页码越界、标题编码、结构异常）都直接抛出，绝不落半成品——
/// 本函数返回字节，没返回就没有输出。页码越界还会在动任何状态之前就校验。
///
/// [expandChildren] 对应根/子项的 /Count 符号：pdf_document 的根 /Count 恒为
/// 正数（根总是展开），单个条目可以用 open:false 写成折叠。默认 false =
/// 每条有子项的条目折叠，读者看到的就是一级条目——这是迁移前那套写入器的
/// 输出观感（根 /Count 取负 = 折叠）的等价物：pdf_document 的根 /Count 恒为
/// 正数，改用逐条 open:false 得到同一份"默认只显示一级"的可见集合。
///
/// [fitPageForBookmarks] 仅为签名兼容保留：pdf_document 的书签目标一律写
/// /Dest [pageRef /Fit]（整页适配），传 false 不会有第二种模式。
///
/// [password] 只对加密输入有意义；空密码对大多数"仅属主锁定"的文件就够。
///
/// [dedupeExistingLinks]（默认 true）让内链写入**幂等**：写之前先读目标页已有
/// 的 /Link，计划中的每条只要"目标页相同 + 矩形 IoU >= [linkIouThreshold]"
/// 就跳过不写，原有注解原封不动。没有这一步时，对一本已有 N 条内链的书再跑一次
/// linksOnly，输出就是 2N 条（实测 book3：27 -> 54，见
/// .tmp/e2e_book3/toc_add_report.txt 的 G3 段），同一份文件跑 3 次变 3N——
/// 用户侧表现是"点一次目录条目跳两次"。
/// 传 false 回到纯追加（排查用）。
///
/// 判据为什么是 IoU 而不是"同页同目标就跳过"：用户/出版社自己写的内链可能与
/// 我们的计划同页同目标，但点击区只有部分重叠（不同版式、不同条目行）。那种
/// 情况必须照常写，否则等于替用户删了一条他想要的链接。IoU 门槛 0.8 在真书上
/// 有实测余量：book3 的 27 条历史内链与本轮计划的 IoU 落在 0.891..0.978
/// （两次运行之间只有行框位置的一点漂移），而"同页同目标的另一条条目行"的 IoU
/// 恒 ~0——目录行是纵向分开的，两个条目行不可能占到 80% 的同一块面积。
PdfOutlineWriteResult writeOutline({
  required List<int> inputBytes,
  required List<TocBookmarkSpec> bookmarks,
  List<InternalLinkSpec> links = const <InternalLinkSpec>[],
  bool clearFirst = false,
  bool expandChildren = false,
  bool fitPageForBookmarks = true,
  String password = '',
  bool dedupeExistingLinks = true,
  double linkIouThreshold = 0.8,
}) {
  final timings = <String, int>{};
  final watch = Stopwatch()..start();

  final Uint8List source =
      inputBytes is Uint8List ? inputBytes : Uint8List.fromList(inputBytes);
  final doc = pd.PdfDocument.open(source, password: password);
  final editor = pd.PdfEditor(doc);
  final pageCount = doc.pageCount;
  timings['open'] = watch.elapsedMilliseconds;

  // 预校验：任何一条页码越界都在动内存状态之前抛出（原子性第一道闸，
  // 也省掉"一半条目已经 staging"这种回滚不了的中间态）。
  void requirePage(int index, String what) {
    if (index < 0 || index >= pageCount) {
      throw ArgumentError.value(
        index,
        'pageIndex',
        what + ': 页码越界（文档共 ' + pageCount.toString() + ' 页）',
      );
    }
  }

  for (final b in bookmarks) {
    requirePage(b.pageIndex, '书签 "' + b.title + '"');
  }
  for (final l in links) {
    requirePage(l.pageIndex, '内链起点');
    requirePage(l.targetPageIndex, '内链目标');
  }

  watch.reset();
  final removed = clearFirst ? _clearOutline(doc, editor) : 0;
  timings['clear'] = watch.elapsedMilliseconds;

  // 书签：addOutlineItem 返回 CosReference，直接当下一条的 parent，层级就是
  // 这么来的（任意深度）。其它参数：color: 0xRRGGBB / bold / italic /
  // open（根/子项的 /Count 符号）/ index（插入位置）。
  watch.reset();
  final stack = <({int level, cos.CosReference ref})>[];
  for (final spec in bookmarks) {
    while (stack.isNotEmpty && stack.last.level >= spec.level) {
      stack.removeLast();
    }
    final ref = editor.addOutlineItem(
      spec.title,
      parent: stack.isEmpty ? null : stack.last.ref,
      pageIndex: spec.pageIndex,
      open: expandChildren,
    );
    stack.add((level: spec.level, ref: ref));
  }
  timings['outline'] = watch.elapsedMilliseconds;

  // 内链：/Link + /A<< /S /GoTo /D [pageRef /Fit] >> + /QuadPoints + /Border。
  // PdfRect 是 PDF 原生坐标，计划是左上原点，必须翻 y（见 planRectToPdfRect）。
  //
  // 去重（dedupeExistingLinks）在这里做，理由有二：
  //   1. 只有这一层拿到了打开的 PdfDocument，能读已有 /Annots；
  //   2. 已有的 /Link 必须在**任何写入之前**读——写进去的注解会进同一个 COS，
  //      读完再写才代表"输入自带的注解"，也才谈得上幂等。
  // 同一批计划内部也去重（见下）：否则"计划里出现两条完全相同的链接"会各写一条，
  // 第二次运行时又都命中已存在而被跳过，第 1 次与第 2 次的输出就不一致了。
  watch.reset();
  var skippedAsDuplicate = 0;
  final toWrite = <InternalLinkSpec>[];
  if (dedupeExistingLinks) {
    final existingByPage = <int, List<ExistingLink>>{};
    for (final link in links) {
      final want = planRectToPdfRect(link.rect, doc.page(link.pageIndex).mediaBox);
      final seen = existingByPage.putIfAbsent(
        link.pageIndex,
        () => readExistingLinkAnnots(doc, link.pageIndex),
      );
      final duplicate = seen.any(
        (e) =>
            e.targetPageIndex == link.targetPageIndex &&
            linkRectIou(want, e.rect) >= linkIouThreshold,
      );
      if (duplicate) {
        skippedAsDuplicate++;
        continue;
      }
      seen.add((targetPageIndex: link.targetPageIndex, rect: want));
      toWrite.add(link);
    }
  } else {
    toWrite.addAll(links);
  }
  for (final link in toWrite) {
    final mediaBox = doc.page(link.pageIndex).mediaBox;
    editor.addLinkToPage(
      link.pageIndex,
      <pd.PdfRect>[planRectToPdfRect(link.rect, mediaBox)],
      targetPage: link.targetPageIndex,
    );
  }
  timings['links'] = watch.elapsedMilliseconds;

  // 增量保存：saveTail() 只拿追加段，save() 会把整份文件再拼一遍（76 MB 的
  // 输入就是白烧 76 MB 峰值内存）。到这里为止全部成功才取字节。
  watch.reset();
  final tail = editor.saveTail();
  timings['save'] = watch.elapsedMilliseconds;

  watch.reset();
  final out = (BytesBuilder(copy: false)
        ..add(source)
        ..add(tail))
      .takeBytes();
  timings['concat'] = watch.elapsedMilliseconds;

  return PdfOutlineWriteResult(
    bytes: out,
    bytesIn: source.length,
    tailBytes: tail.length,
    bookmarksAdded: bookmarks.length,
    linksAdded: toWrite.length,
    removedExisting: removed,
    timings: timings,
    linksSkippedAsDuplicate: skippedAsDuplicate,
  );
}

/// 异步外壳，只为保留原 writeTocToPdf 的调用形状（Future + 具名参数）。
Future<PdfOutlineWriteResult> writeTocToPdf({
  required Uint8List inputBytes,
  required List<TocBookmarkSpec> bookmarks,
  List<InternalLinkSpec> links = const <InternalLinkSpec>[],
  String? password,
  bool fitPageForBookmarks = true,
  bool clearFirst = false,
  bool expandChildren = false,
  bool dedupeExistingLinks = true,
  double linkIouThreshold = 0.8,
}) async =>
    writeOutline(
      inputBytes: inputBytes,
      bookmarks: bookmarks,
      links: links,
      clearFirst: clearFirst,
      expandChildren: expandChildren,
      fitPageForBookmarks: fitPageForBookmarks,
      password: password ?? '',
      dedupeExistingLinks: dedupeExistingLinks,
      linkIouThreshold: linkIouThreshold,
    );

/// 输入自带的书签条数（/Outlines 整树，含子项；没有书签或读不出来 = 0）。
///
/// 纯 Dart（pdf_document 的 /Outlines 读器），不依赖 pdfium，所以"没装 pdfium"
/// 的环境里也拿得到这个数。只服务于诊断/提示，读失败一律当 0，绝不抛。
int countOutlineItems(List<int> inputBytes, {String password = ''}) {
  try {
    final doc = pd.PdfDocument.open(
      inputBytes is Uint8List ? inputBytes : Uint8List.fromList(inputBytes),
      password: password,
    );
    var n = 0;
    void walk(List<pd.PdfOutlineItem> items) {
      for (final it in items) {
        n++;
        walk(it.children);
      }
    }

    walk(pd.PdfOutline.of(doc).items);
    return n;
  } on Object {
    return 0;
  }
}

/// 清空文档现有的顶层书签，返回清掉的顶层条目数。
///
/// pdf_document 没有 clearOutline()：走 COS 层取 /Outlines 根的 /First 以及
/// 逐条 /Next 的**引用**，再逐条 removeOutlineItem（子树随父一起摘掉）。
/// 直接在 /First 里内联的字典（不是间接对象）摘不掉，遇到就停——这种形态
/// 本身异常，宁可少清也不错删。
int _clearOutline(pd.PdfDocument doc, pd.PdfEditor editor) {
  final cosDoc = doc.cos;
  final root = cosDoc.resolve(doc.catalog['Outlines']);
  if (root is! cos.CosDictionary) return 0;

  final topLevel = <cos.CosReference>[];
  final seen = <int>{};
  var current = root['First'];
  while (current is cos.CosReference && seen.add(current.objectNumber)) {
    topLevel.add(current);
    final dict = cosDoc.resolve(current);
    current = dict is cos.CosDictionary ? dict['Next'] : null;
  }
  for (final ref in topLevel) {
    editor.removeOutlineItem(ref);
  }
  return topLevel.length;
}
