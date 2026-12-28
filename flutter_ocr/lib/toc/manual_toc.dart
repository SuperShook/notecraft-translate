// 手动录入目录：从出版社 / 豆瓣粘贴的目录文字生成书签。
//
// 这是与「选目录页 -> OCR」并列的独立一条路：标题、层级、印刷页码全部来自用户
// 粘贴的文字，程序只做规则式解析（编号 / 缩进判层级、行尾取印刷页、印刷页 +
// 差值 = PDF 页）。不做自动找目录页、不做页脚投票、不训练、不改目录排版解析。
//
// B 模式（ocrReinforce）额外只 OCR 用户点名的目录页拿字框，把人工条目对齐上去：
// 文字本身用人工的（修「字本身」），点击跳到人工换算的 PDF 页（修「点哪儿」）。
// 对不上的 OCR 行保留原样，不重写整页文字层。

import 'dart:math' as math;
import 'dart:ui' show Rect;

import '../pdf/bookmark_writer.dart';
import '../pdf/text_spans.dart';
import 'toc.dart';
import 'toc_add.dart';

/// A = 只写书签（不 OCR 目录页、不加页内跳转）；B = OCR 目录页补强内链。
enum ManualTocMode { bookmarksOnly, ocrReinforce }

/// 一行粘贴目录。字段可变：解析结果表里用户逐行改层级 / 印刷页 / PDF 页。
class ManualTocLine {
  String title;
  int level;
  int? printPage;
  int? pdfPage;

  ManualTocLine({
    required this.title,
    this.level = 1,
    this.printPage,
    this.pdfPage,
  });
}

class ManualTocWriteResult {
  final BookmarkWriteResult write;
  final List<String> warnings;

  const ManualTocWriteResult(this.write, this.warnings);
}

/// 导引点线（两个及以上点状字符）与它后面的空白，一律当分隔符抹掉。
final RegExp _dotLeader = RegExp(r'[.·•…‥]{2,}\s*');

/// 单个省略号也是出版社目录常见的导引符（但它可能夹在标题里）。
final RegExp _singleEllipsis = RegExp(r'[…‥]');

/// 行尾的印刷页码。前面必须还有标题内容；纯数字行（没有标题）直接丢掉。
final RegExp _tailPage = RegExp(r'^(.*\S)\s+(\d{1,4})\s*$');

final RegExp _chapter = RegExp(r'^第[一二三四五六七八九十百零〇两0-9]+[章节篇部卷]');
final RegExp _dottedNumber = RegExp(r'^(\d+(?:\s*[.．]\s*\d+)+)');
final RegExp _singleNumber = RegExp(r'^\d+\s*[.．、]\s*\S');
final RegExp _parenNumber = RegExp(r'^[（(][一二三四五六七八九十0-9]+[)）]');
final RegExp _cjkNumber = RegExp(r'^[一二三四五六七八九十]+\s*[、.．]');

/// 剥掉点线 / 去空白，判断这一行的层级。没信号就返回 1（平铺）。
int _levelOf(String raw) {
  final soft = raw.replaceAll('\t', '    ');
  final indent = soft.length - soft.trimLeft().length;
  final String t = soft.trim();
  if (_chapter.hasMatch(t)) return 1;
  final m = _dottedNumber.firstMatch(t);
  if (m != null) {
    final segments = RegExp(r'[.．]').allMatches(m.group(1)!).length + 1;
    return math.min(segments, 6);
  }
  if (_parenNumber.hasMatch(t) || _cjkNumber.hasMatch(t)) return 2;
  if (_singleNumber.hasMatch(t)) return 1;
  if (indent >= 2) return 2;
  return 1;
}

/// 逐行解析：点线 -> 行尾页码 -> 标题 -> 层级。没有页码的行照样进书签（page=null）。
List<ManualTocLine> parseManualTocText(String text) {
  final out = <ManualTocLine>[];
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final String cleaned = raw
        .replaceAll(_dotLeader, ' ')
        .replaceAll(_singleEllipsis, ' ')
        .trim();
    if (cleaned.isEmpty) continue;
    final String line = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 光秃秃一行数字多半是页码 / 页眉噪声，不是标题。
    if (RegExp(r'^\d{1,4}$').hasMatch(line)) continue;
    final int level = _levelOf(raw);
    final pm = _tailPage.firstMatch(line);
    if (pm != null) {
      final String title = pm.group(1)!.trim();
      final int? page = int.tryParse(pm.group(2)!);
      if (title.isNotEmpty) {
        out.add(ManualTocLine(title: title, level: level, printPage: page));
        continue;
      }
    }
    out.add(ManualTocLine(title: line, level: level));
  }
  return out;
}

/// 印刷页 + 差值 = PDF 页。单值 / 逗号多值都复用现成的 mapPrintedPagesByRuns；
/// 越界（<1 或 > pageCount）置 null，写入层会跳过该条书签的页码。
List<int?> computeManualTocPages(
  List<ManualTocLine> lines, {
  List<int> deltas = const <int>[],
  int? pageCount,
}) {
  final printed = <int?>[for (final ManualTocLine l in lines) l.printPage];
  final List<int?> mapped = mapPrintedPagesByRuns(printed, deltas);
  final out = <int?>[];
  for (var i = 0; i < mapped.length; i++) {
    final int? v = mapped[i];
    out.add(
      (v != null && pageCount != null && (v < 1 || v > pageCount)) ? null : v,
    );
  }
  return out;
}

/// 把差值换算结果写回每一行（预览表重算时用）。
void applyManualTocPages(
  List<ManualTocLine> lines, {
  List<int> deltas = const <int>[],
  int? pageCount,
}) {
  final pages = computeManualTocPages(lines, deltas: deltas, pageCount: pageCount);
  for (var i = 0; i < lines.length && i < pages.length; i++) {
    lines[i].pdfPage = pages[i];
  }
}

/// 按 level 建 TocNode 树。level 跳级时压到「上一层 + 1」，避免出现空层。
List<TocNode> buildManualTocTree(List<ManualTocLine> lines) {
  final roots = <TocNode>[];
  final stack = <TocNode>[];
  var prevLevel = 0;
  for (final ManualTocLine l in lines) {
    final String title = l.title.trim();
    if (title.isEmpty) continue;
    final int requested = math.min(math.max(l.level, 1), 6);
    final int effective =
        stack.isEmpty ? 1 : math.min(requested, prevLevel + 1);
    while (stack.length >= effective) {
      stack.removeLast();
    }
    final node = TocNode(
      title,
      effective,
      page: l.pdfPage,
      printPage: l.printPage,
      titleSource: 'manual',
    );
    if (stack.isEmpty) {
      roots.add(node);
    } else {
      stack.last.children.add(node);
    }
    stack.add(node);
    prevLevel = effective;
  }
  return roots;
}

/// 标题归一：只留 CJK / 字母 / 数字，丢掉空格和标点。
String _norm(String s) {
  final buf = StringBuffer();
  for (final int c in s.codeUnits) {
    final bool cjk = c >= 0x4E00 && c <= 0x9FFF;
    final bool digit = c >= 48 && c <= 57;
    final bool upper = c >= 65 && c <= 90;
    final bool lower = c >= 97 && c <= 122;
    if (cjk || digit || upper || lower) buf.writeCharCode(c);
  }
  return buf.toString();
}

/// 字符集合的交集 / 较短一方。固定阈值在调用处，不调参、不过拟合。
double manualTitleSimilarity(String a, String b) {
  final String x = _norm(a);
  final String y = _norm(b);
  if (x.isEmpty || y.isEmpty) return 0;
  final Set<String> sa = x.split('').toSet();
  final Set<String> sb = y.split('').toSet();
  var hit = 0;
  for (final String c in sa) {
    if (sb.contains(c)) hit++;
  }
  return hit / math.min(sa.length, sb.length);
}

int _compareEntries(TocEntry a, TocEntry b) {
  final int pa = a.pageIndex ?? -1;
  final int pb = b.pageIndex ?? -1;
  if (pa != pb) return pa.compareTo(pb);
  final double ya = (a.bboxPx!.length > 1) ? a.bboxPx![1] : 0;
  final double yb = (b.bboxPx!.length > 1) ? b.bboxPx![1] : 0;
  if (ya != yb) return ya.compareTo(yb);
  final double xa = a.bboxPx![0];
  final double xb = b.bboxPx![0];
  return xa.compareTo(xb);
}

/// B 模式：OCR 目录页字框定「点哪儿」，人工条目定「跳到哪页」。
///
/// 对齐是规则式的贪心窗口（当前行往后 5 行内取字符集合相似度最高的一条，
/// 阈值 0.5）；对不上就跳过该 OCR 行，绝不整体错位。矩形换算逐字照抄
/// planTocLinks：每页取所有条目 x 的并集，条目自己出 y。
List<TocLinkPlan> planManualTocLinks({
  required List<Object?> spansByPage,
  required List<int> tocPages,
  required List<ManualTocLine> lines,
  double dpi = 200.0,
  int? pageCount,
  double padXpt = 4.0,
  double padYpt = 3.0,
}) {
  final int total = pageCount ?? spansByPage.length;
  final List<TocEntry> ocr = <TocEntry>[];
  for (final TocEntry e in collectTocEntries(spansByPage, tocPages)) {
    final List<double>? b = e.bboxPx;
    if (b != null && b.length >= 4 && e.pageIndex != null) ocr.add(e);
  }
  ocr.sort(_compareEntries);
  final Map<int, double> minX = <int, double>{};
  final Map<int, double> maxX = <int, double>{};
  for (final TocEntry e in ocr) {
    final int pi = e.pageIndex!;
    final List<double> b = e.bboxPx!;
    final double lo = minX.containsKey(pi) ? math.min(minX[pi]!, b[0]) : b[0];
    final double hi = maxX.containsKey(pi) ? math.max(maxX[pi]!, b[2]) : b[2];
    minX[pi] = lo;
    maxX[pi] = hi;
  }
  final double scale = 72.0 / dpi;
  final plans = <TocLinkPlan>[];
  var cursor = 0;
  for (final TocEntry e in ocr) {
    var best = -1;
    var bestScore = 0.0;
    final int end = math.min(lines.length, cursor + 5);
    for (var k = cursor; k < end; k++) {
      final double s = manualTitleSimilarity(e.title, lines[k].title);
      if (s > bestScore) {
        bestScore = s;
        best = k;
      }
    }
    if (best < 0 || bestScore < 0.5) continue;
    cursor = best + 1;
    final int? target = lines[best].pdfPage;
    if (target == null || target < 1 || target > total) continue;
    final int pi = e.pageIndex!;
    final List<double> b = e.bboxPx!;
    final double left = minX[pi]! * scale - padXpt;
    final double width = (maxX[pi]! - minX[pi]!) * scale + 2 * padXpt;
    final double top = b[1] * scale - padYpt;
    final double height = (b[3] - b[1]) * scale + 2 * padYpt;
    plans.add(
      TocLinkPlan(
        fromPageIndex: pi,
        rect: Rect.fromLTWH(left, top, width, height),
        targetPageIndex: target - 1,
        title: lines[best].title,
        lineBboxPx: List<double>.of(b),
      ),
    );
  }
  return plans;
}

/// 编排：A 完全不碰 OCR；B 只 OCR 点名的目录页。两者都直接走现成写层。
Future<ManualTocWriteResult> writeManualToc({
  required String inputPath,
  required String outputPath,
  required List<ManualTocLine> lines,
  ManualTocMode mode = ManualTocMode.bookmarksOnly,
  List<int> tocPages = const <int>[],
  double dpi = 200.0,
  String? modelsDir,
  void Function(String message)? onProgress,
  bool replaceExisting = true,
  bool Function()? shouldCancel,
  int? ortIntraThreads,
}) async {
  final int total = pdfPageCount(inputPath);
  final warnings = <String>[];
  final List<TocNode> roots = buildManualTocTree(lines);
  if (roots.isEmpty) {
    throw ArgumentError('录入的目录解析不出任何标题，没写文件。');
  }
  final List<Object?> spans;
  final List<TocLinkPlan> linkOverrides;
  final List<int> indexes = <int>[for (final int p in tocPages) p - 1];
  if (mode == ManualTocMode.bookmarksOnly) {
    spans = const <Object?>[];
    linkOverrides = <TocLinkPlan>[];
  } else {
    if (tocPages.isEmpty) {
      throw ArgumentError('OCR 补强模式必须指认目录在第几页。');
    }
    onProgress?.call('只 OCR 目录页 ' + tocPages.join(',') + ' …');
    final List<Object?> scanned = await ocrSpansByPage(
      inputPath,
      pageCount: total,
      dpi: dpi,
      modelsDir: modelsDir,
      onProgress: onProgress,
      warnings: warnings,
      onlyPages: indexes.toSet(),
      shouldCancel: shouldCancel,
      ortIntraThreads: ortIntraThreads,
    );
    spans = <Object?>[
      for (var i = 0; i < total; i++)
        scanned[i] ?? emptyOcrPage(i, dpi),
    ];
    linkOverrides = planManualTocLinks(
      spansByPage: spans,
      tocPages: indexes,
      lines: lines,
      dpi: dpi,
      pageCount: total,
    );
    if (linkOverrides.isEmpty) {
      warnings.add('目录页文字没和录入条目对上：书签已写，内链 0 条。');
    }
  }
  final BookmarkWriteResult write = writeBookmarksAndLinks(
    inputPath: inputPath,
    outputPath: outputPath,
    roots: roots,
    spansByPage: spans,
    dpi: dpi,
    pageCount: total,
    rebuildOutline: replaceExisting,
    tocPages: indexes,
    linkOverrides: linkOverrides,
  );
  return ManualTocWriteResult(write, warnings);
}
