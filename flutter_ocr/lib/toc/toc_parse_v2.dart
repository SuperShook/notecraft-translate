// 目录页解析 V2：几何驱动，照搬 toc_forge 的目录页解析算法。
//
// 与源码（.tmp/tocref/toc_forge_parsing.py，只读参考，未改动）的对应关系：
//   _parse_toc_lines                 -> _parseTocLinesV2 / _parseLines（Step 2-4；
//                                       Step 1 的跨页 y 偏移在逐页口径下不需要）
//   _build_tree                      -> _buildTree
//   reconstruct_toc1._assign_levels  -> _assignLevels
//   reconstruct_toc1（跨页合并）      -> parseTocPagesV2 + _mergePageTrees
//   _merge_content_box_trees         -> 不需要（整页只有一个 content box）
//   repair_toc_tree                  -> repairTocTree
//   inherit_page_numbers             -> inheritPageNumbers
//   restore_toc_order                -> restoreTocOrder
//   _page_num_sort_key/family        -> _pageNumSortKey / _pageNumSortFamily
//
// 唯一的适配点：源码每个片段带版面模型的 cb_right（内容区右边界）/ cb_label。
// 我们没有版面模型，按「整页 = 一个 content box」替换：
//   cb_right  = 该页所有片段 max(xmax)
//   cb_label  = 'content'
// 影响：_assign_levels 里 paragraph_title 深度那一段恒为 0（代码保留以对齐
// 源码结构）；cb_right 只在 is_dot_leader 的 touches_cb_right 判定里起作用，
// 源码另有一条不依赖 cb_right 的「标题尾部点号+数字」兜底，已一并移植。
import 'dart:math' as math;

import 'toc_parser.dart'
    show detectTocColumnGutter, groupTocSpanRows, normNum;
import 'toc_sequence.dart';
import 'toc_types.dart';

/// 最近一次 [_parseLines] 的粘连行切分统计（只读观测用，不给调用方加参数）。
TocParseStats? lastTocParseStats;

// ---------------------------------------------------------------- 正则常量

/// 源码 _DOT_CHARS：ASCII 点 / 全角点 / 省略号 / 间隔号。

final RegExp _onlyDotsOrSpace = RegExp(r'^[.·…\s]*$');
final RegExp _parenDigitPat = RegExp(r'^[\(（]\p{Nd}+[\)）]$', unicode: true);
final RegExp _trailingDigits13 = RegExp(r'\p{Nd}{1,3}$', unicode: true);
final RegExp _romanPat = RegExp(r'^[IVXLCDMivxlcdm]+$');
final RegExp _digitPat = RegExp(r'^\p{Nd}+$', unicode: true);
final RegExp _romanArabicLinePat = RegExp(
  r'^[IVXLCDMivxlcdm]+-\p{Nd}+$',
  unicode: true,
);
final RegExp _trailedPat = RegExp(r'^[.．…·]{1,3}\s*\p{Nd}+$', unicode: true);
final RegExp _dotLeaderNumPat = RegExp(
  r'[.．…·]{2,}\s*(\p{Nd}+)$',
  unicode: true,
);
final RegExp _tailDigits = RegExp(r'\p{Nd}+$', unicode: true);
final RegExp _anyDigits = RegExp(r'\p{Nd}+', unicode: true);
// 空格分隔的尾随页码："Preface 1" / "1.1 Review of Functions 8"
final RegExp _trailingSpacedNum = RegExp(
  r'^(.*[^\p{Nd}\s])\s+(\p{Nd}{1,3})$',
  unicode: true,
);
// 粘连的尾随页码："The Limit Laws140"（标题部分须以字母/汉字收尾）
final RegExp _trailingGluedNum = RegExp(
  r'^(.+?[A-Za-z\u4e00-\u9fff])(\p{Nd}{1,3})$',
  unicode: true,
);
final RegExp _tailDots = RegExp(r'[．….]+$');
final RegExp _headBullet = RegExp(r'^[\*•·]\s*');
final RegExp _tailParenNum = RegExp(
  r'[\(（]\s*(\p{Nd}+)\s*[\)）]\s*$',
  unicode: true,
);
final RegExp _tailParenNumFull = RegExp(
  r'\s*[\(（]\s*\p{Nd}+\s*[\)）]\s*$',
  unicode: true,
);
final RegExp _tailDotLeaderNum = RegExp(
  r'[.．…·]{1,}\s*(\p{Nd}+)\s*$',
  unicode: true,
);
final RegExp _tailDotLeaderNumFull = RegExp(
  r'[.．…·]{1,}\s*\p{Nd}+\s*$',
  unicode: true,
);
// 斜线分隔的页码（源码没有这两条）："341／第二十章 …" / "定状的汉化/30"
final RegExp _headSepPageNum = RegExp(
  r'^(\p{Nd}{1,4})\s*[/／]\s*(\S.*)$',
  unicode: true,
);
final RegExp _tailSepPageNum = RegExp(
  r'\s*[/／]\s*(\p{Nd}{1,4})\s*$',
  unicode: true,
);
final RegExp _tailDotsSpace = RegExp(r'[．….·\s]+$');
final RegExp _tailColonSemicolon = RegExp(r'\s*[:：;；]\s*$');
// 页眉残留："xviii目录" / "xviii|目录"
final RegExp _pageHeaderArtifact = RegExp(
  r'[IVXLCDMivxlcdm]+\s*[|｜]?\s*(?:目录|目次)',
);
final RegExp _titleNoiseChars = RegExp(r'[\s.．…·\-]');
final RegExp _multiSpace = RegExp(r'\s+');

/// 源码 ignore_titles：目录页自身的标题。
const Set<String> _ignoreTitles = <String>{'目录', '目次'};

// ------------------------------------------------- _assign_levels 的语义模式

final RegExp _chapterPat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+(?:章(?!习题)|篇)',
  unicode: true,
);
final RegExp _backPat = RegExp(r'^附录|^参考书目|^参考文献|^名词索引|^索引|^学时分配');
final RegExp _enChapterPat = RegExp(
  r'^\p{Nd}+\.\s+[A-Z]'
  r'|^\p{Nd}+\s+[A-Z]'
  r'|^Chapter\s+\p{Nd}+'
  r'|^Part\s+[IVX\p{Nd}]+'
  r'|^(Preface|Introduction|Appendix|Index|Bibliography|References|Answer Key|Errata)(\s|$)'
  r'|^[A-Z]\s',
  unicode: true,
);
final RegExp _enChapterFloor = RegExp(
  r'^\p{Nd}+\.\s+[A-Z]'
  r'|^\p{Nd}+\s+[A-Z]'
  r'|^Chapter\s+\p{Nd}+'
  r'|^Part\s+[IVX\p{Nd}]+'
  r'|^[A-Z]\s',
  unicode: true,
);
final RegExp _secFloorPat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+节'
  r'|^\*?\p{Nd}+\.(?!\p{Nd})'
  r'|^\p{Nd}+\s*\S'
  r'|^习题\s*\p{Nd}+'
  r'|^本章小结|^练习|^总习题|^思考题'
  r'|^小结$|^习题$'
  r'|^第[一二三四五六七八九十\p{Nd}]+章习题',
  unicode: true,
);
final RegExp _subFloorPat = RegExp(
  r'^[一二三四五六七八九十]、|^\p{Nd}+\.\p{Nd}+',
  unicode: true,
);
final RegExp _alphaSecPat = RegExp(r'^[A-Z]\.\p{Nd}', unicode: true);

/// 整块**就是一个章号**（'7' / '11'）或卷/篇/部级标题号（'第1卷' / '第十二篇'）。
///
/// 与 [_barePartNumberPat] 的区别：这里认阿拉伯数字章号与「第N卷」，用来识别
/// 「章号 | 章名」这种两块一行、页码排在更右侧独立列上的目录排版。判据只认
/// **整块**（不含点号、不含其它文字），"1.1 + 小节标题" 这类编号前缀不受影响。
final RegExp _bareChapterNumberPat = RegExp(r'^\p{Nd}{1,2}$', unicode: true);
final RegExp _volumeHeadingPat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]{1,3}[篇部卷册]$',
  unicode: true,
);

/// 第 [end] 块之前的内容是不是「只有一个章号 / 卷标题号」（见 [_bareChapterNumberPat]）。
bool _isBareHeadingNumber(List<_Item> line, int end) {
  final left = pyStrip(line.sublist(0, end).map((b) => b.text).join(' '));
  if (left.isEmpty) {
    return false;
  }
  return _bareChapterNumberPat.hasMatch(left) ||
      _volumeHeadingPat.hasMatch(left);
}

/// 整块**就是**一个罗马数字部号（`I` / `Ⅳ` / `XII`）：部级标题的编号那一块。
///
/// 要求整块匹配（不是前缀匹配），否则 `Xvii·痛` 这种目录页页眉也会被当成部号。
final RegExp _barePartNumberPat = RegExp(
  r'^[IVXLCDMivxlcdmⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫ]+$',
);

/// 部级标题：罗马部号开头，或「第N篇 / 第N部」。
final RegExp _partHeadingPat = RegExp(
  r'^(?:[IVXLCDMivxlcdmⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫ]+(?![A-Za-z])'
  r'|第[一二三四五六七八九十\p{Nd}]+[篇部])',
  unicode: true,
);

/// 第 [end] 块之前的内容是不是「只有一个部号」（见 [_barePartNumberPat]）。
bool _isBarePartNumber(List<_Item> line, int end) {
  final left = pyStrip(line.sublist(0, end).map((b) => b.text).join(' '));
  if (left.isEmpty) {
    return false;
  }
  final compact = left.replaceAll(RegExp(r'[.．·…\s]'), '');
  return compact.isNotEmpty && _barePartNumberPat.hasMatch(compact);
}

// --------------------------------------------- _merge_page_trees 等用的模式

final RegExp _secLikePat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+节',
  unicode: true,
);
final RegExp _numDotDotPat = RegExp(r'^\p{Nd}+\.\p{Nd}+', unicode: true);
final RegExp _enSecLikePat = RegExp(
  r'^本章小结|^练习|^总习题|^思考题'
  r'|^第[一二三四五六七八九十\p{Nd}]+章习题'
  r'|^[一二三四五六七八九十]、|^习题\s*\p{Nd}+'
  r'|^\p{Nd}+\s*\S'
  r'|^小结$|^习题$'
  r'|^[A-Z]\.\p{Nd}'
  r'|^Chapter Review|^Key Terms|^Key Equations|^Review Exercises|^Chapter Exercises',
  unicode: true,
);
final RegExp _summaryPat = RegExp(r'^本章小结|^练习|^总习题|^思考题');
final RegExp _exNumPat = RegExp(
  r'^习题\s*(\p{Nd}+)[-−](\p{Nd}+)',
  unicode: true,
);
final RegExp _secNumPat = RegExp(
  r'^第([一二三四五六七八九十\p{Nd}]+)节',
  unicode: true,
);
final RegExp _pianLikePat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+篇',
  unicode: true,
);
final RegExp _zhangLikePat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+章(?!习题)',
  unicode: true,
);
final RegExp _chLikePat = RegExp(
  r'^第[一二三四五六七八九十\p{Nd}]+[章篇]',
  unicode: true,
);
final RegExp _zhangNumPat = RegExp(
  r'^第([一二三四五六七八九十\p{Nd}]+)章',
  unicode: true,
);
final RegExp _secPrefixPat = RegExp(r'^(\p{Nd}+)\.', unicode: true);
final RegExp _starSecLikePat = RegExp(r'^\*?\p{Nd}+\.\p{Nd}+', unicode: true);

const Map<String, int> _cnNum = <String, int>{
  '一': 1,
  '二': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
  '十': 10,
};

// ------------------------------------------------------------------ 内部类型

/// 行内片段。源码是 dict；text 可变（点号线剥页码后会改写）。
class _Item {
  _Item({
    required this.text,
    required this.xmin,
    required this.ymin,
    required this.xmax,
    required this.ymax,
    required this.cbRight,
    required this.cbLabel,
    required this.pageIdx,
    required this.cbIdx,
    required this.seq,
  });

  String text;
  final double xmin;
  final double ymin;
  final double xmax;
  final double ymax;
  final double cbRight;
  final String cbLabel;
  final int pageIdx;
  final int cbIdx;
  final int seq;

  double get height => ymax - ymin;
}

/// 一行的解析结果。源码是 dict：title / page_num / min_xmin / avg_ymin /
/// cb_label（+ level）。
class _Parsed {
  _Parsed({
    required this.title,
    required this.pageNum,
    required this.minXmin,
    required this.avgYmin,
    required this.cbLabel,
    required this.seq,
    required this.bboxPx,
    required this.pageIndex,
  });

  final String title;
  Object? pageNum; // int 或 String（"VII" / "I-1"）

  /// 该条目所在**整行**的像素 bbox [x0, y0, x1, y1]（spans.json 口径）。
  ///
  /// 源码的条目 dict 里没有这个键（源码不写内链），这里补上是为了带到
  /// [TocEntry.bboxPx]：pdf/bookmark_writer.dart 的 planTocLinks 要靠它算
  /// 目录页点击区（行宽 + 上下各扩 3pt），没有它内链一条都算不出来。
  final List<double> bboxPx;

  /// 该条目来自第几页目录（parseTocPagesV2 入参 pages 的下标，0-based）。
  /// 内链要知道「从哪一页点」，同样源码没有。
  final int pageIndex;
  final double minXmin;
  final double avgYmin;
  final String cbLabel;
  final int seq;
  int level = 0;
}

/// 树节点。源码是 dict：title / page_num / children。
///
/// 比源码多带三件东西（源码不写内链，所以不需要）：该条目所在行的 bbox、
/// 它来自哪一页目录、标题部分的左边界（判定续行缩进用）。title 不是 final：
/// 续行合并会把下一行的碎片拼回标题（见 [mergeContinuationLines]）。
class _Node {
  _Node(
    this.title,
    this.pageNum, {
    this.bboxPx,
    this.pageIndex,
    this.minXmin = 0,
  });

  String title;
  Object? pageNum;
  List<double>? bboxPx;
  final int? pageIndex;
  final double minXmin;
  final List<_Node> children = <_Node>[];
}

// --------------------------------------------------------------- 公共入口

/// 解析一页目录（V2 算法），返回带 level 的扁平条目列表。
///
/// [spans] 每个元素形如 {'text': ..., 'bbox_px': [x0, y0, x1, y1]}。
/// [pageWidth] 目前不参与计算：源码里页面宽度没有进入 _parse_toc_lines，
/// 内容区右边界由片段自身的 max(xmax) 推出；参数保留给调用方，不改变结果。
List<TocEntry> parseTocPageV2(
  List<Map<String, dynamic>> spans, {
  double? pageWidth,
  bool sepPageNum = true,
  bool stickySplit = true,
}) {
  final parsed = _parseTocLinesV2(
    spans,
    sepPageNum: sepPageNum,
    stickySplit: stickySplit,
  );
  if (parsed.isEmpty) return const <TocEntry>[];
  _assignLevels(parsed);
  return _entriesFromFlat(parsed);
}

/// 多页目录（reconstruct_toc1 等价流程）：
/// 逐页解析 + 定级 → 每页建树 → 跨页合并 → 语义修补 → 缺页码继承 → 兄弟重排。
///
/// [mergeContinuation] 默认开：每页建完树先把「被 OCR 折行的标题」拼回去，
/// 详见 [mergeContinuationLines]（源码没有这一步）。
///
/// [pageIndices] 把「本函数第 k 个页」映射回它在整本书里的物理下标：目录页
/// 常常不连续（p11 + p12），条目上的 [TocEntry.pageIndex] 必须是**绝对**下标，
/// 否则内链会写到别人页上。不给就按 0..n-1 处理（单页/连续用例）。
List<TocEntry> parseTocPagesV2(
  List<Map<String, dynamic>> pages, {
  double? pageWidth,
  bool sepPageNum = true,
  bool mergeContinuation = true,
  List<int>? pageIndices,
  bool stickySplit = true,
}) {
  final perPage = <List<_Node>>[];
  for (var i = 0; i < pages.length; i++) {
    final parsed = _parseTocLinesV2(
      _spansOf(pages[i]),
      pageIndex: pageIndices != null && i < pageIndices.length
          ? pageIndices[i]
          : i,
      sepPageNum: sepPageNum,
      stickySplit: stickySplit,
    );
    if (parsed.isEmpty) continue;
    _assignLevels(parsed);
    var tree = _buildTree(parsed);
    if (mergeContinuation) tree = mergeContinuationLines(tree);
    perPage.add(tree);
  }
  if (perPage.isEmpty) return const <TocEntry>[];
  var merged = _mergePageTrees(perPage);
  merged = repairTocTree(merged);
  merged = inheritPageNumbers(merged);
  merged = restoreTocOrder(merged);
  return merged.map((n) => _entryFromNode(n, 1)).toList();
}

/// 把条目树按深度优先扁平化（level = 树深度 + 1）。
List<TocEntry> flattenTocEntries(List<TocEntry> roots) {
  final out = <TocEntry>[];
  void walk(List<TocEntry> nodes, int level) {
    for (final n in nodes) {
      out.add(
        TocEntry(
          title: n.title,
          num: n.num,
          levelHint: level,
          printPage: n.printPage,
          bboxPx: n.bboxPx,
          rawPageNum: n.rawPageNum,
          minXmin: n.minXmin,
          avgYmin: n.avgYmin,
          pageIndex: n.pageIndex,
        ),
      );
      walk(n.children, level + 1);
    }
  }

  walk(roots, 1);
  return out;
}

/// 单页解析的 Step 1-4（源码 _parse_toc_lines），返回未定级的条目。
List<_Parsed> _parseTocLinesV2(
  List<Map<String, dynamic>> spans, {
  int pageIndex = 0,
  bool sepPageNum = true,
  bool stickySplit = true,
}) {
  final items = <_Item>[];
  final boxes = <List<double>>[];
  final texts = <String>[];
  // 没版面模型：整页一个 content box，右边界取该页 max(xmax)。
  var cbRight = 0.0;
  for (final s in spans) {
    final bx = s['bbox_px'];
    if (bx is! List || bx.length < 4) continue;
    final box = <double>[
      _asDouble(bx[0]),
      _asDouble(bx[1]),
      _asDouble(bx[2]),
      _asDouble(bx[3]),
    ];
    final text = s['text'];
    boxes.add(box);
    texts.add(text is String ? text : '');
    if (box[2] > cbRight) cbRight = box[2];
  }
  for (var i = 0; i < boxes.length; i++) {
    final t = pyStrip(texts[i]);
    if (t.isEmpty) continue;
    if (_onlyDotsOrSpace.hasMatch(t)) continue;
    final b = boxes[i];
    items.add(
      _Item(
        text: t,
        xmin: b[0],
        ymin: b[1],
        xmax: b[2],
        ymax: b[3],
        cbRight: cbRight,
        cbLabel: 'content',
        pageIdx: pageIndex,
        cbIdx: 0,
        seq: items.length,
      ),
    );
  }
  if (items.isEmpty) return const <_Parsed>[];
  return _parseLines(
    _groupLines(items),
    sepPageNum: sepPageNum,
    stickySplit: stickySplit,
  );
}

/// 把「一条目粘成一行」的行拆成两行（切分判据全在 [splitStickyLine] 里）。
///
/// [prevMax] 取**上一条**已见页码，来自上一行最右片段末尾的数字：目录行是按
/// 阅读顺序来的，所以这个估计够用，且不需要任何版面几何。
List<List<_Item>> _splitStickyLines(
  List<List<_Item>> lines,
  TocParseStats stats,
) {
  final out = <List<_Item>>[];
  int? prevMax;
  // 切成功一次之后，下一页的「上一条」要用**左边那条**的页码：双栏目录里同一行
  // 左右两栏各自成序列，用右栏的页码当基准会把后面所有左栏都判成回退（实测
  // big_03 p14：22 个候选切出 6 条、15 条被无谓否决）。这只是数字的先后关系，
  // 仍然没看任何坐标。
  int? prevLeftMax;
  for (final line in lines) {
    final sorted = line.toList()..sort(_byX);
    if (sorted.length < 2) {
      out.add(sorted);
      prevMax = _trailingPageOf(sorted) ?? prevMax;
      continue;
    }
    final split = splitStickyLine(
      <String>[for (final it in sorted) it.text],
      prevMax: prevLeftMax ?? prevMax,
      stats: stats,
    );
    if (split == null) {
      out.add(sorted);
      prevMax = _trailingPageOf(sorted) ?? prevMax;
      continue;
    }
    stats.stickySplits++;
    out
      ..add(sorted.sublist(0, split.splitAt))
      ..add(sorted.sublist(split.splitAt));
    prevLeftMax = split.leftPage;
  }
  return out;
}

int _byX(_Item a, _Item b) {
  final byX = a.xmin.compareTo(b.xmin);
  if (byX != 0) return byX;
  return a.seq.compareTo(b.seq);
}

/// 行里最靠右那块文本末尾的数字（页码估计），没有则 null。
int? _trailingPageOf(List<_Item> line) {
  for (var i = line.length - 1; i >= 0; i--) {
    final m = RegExp(r'\p{Nd}{1,4}$', unicode: true).firstMatch(line[i].text);
    if (m != null) return int.tryParse(m.group(0)!);
  }
  return null;
}

// --------------------------------------------------- Step 3：按 y 重叠聚行

List<List<_Item>> _groupLines(List<_Item> items) {
  // 源码按 (page_idx, cb_idx) 分桶，避免跨栏/跨页污染
  final bucketKeys = <String>[];
  final buckets = <String, List<_Item>>{};
  for (final it in items) {
    final key = it.pageIdx.toString() + '|' + it.cbIdx.toString();
    final bucket = buckets.putIfAbsent(key, () {
      bucketKeys.add(key);
      return <_Item>[];
    });
    bucket.add(it);
  }

  final lines = <List<_Item>>[];
  for (final key in bucketKeys) {
    final bucket = buckets[key]!;
    // 双栏目录：栏优先成行（左栏全部行再右栏），跨栏块（居中章标题）
    // 作为 y 分隔带单独成行。单栏页走下面的原逻辑，行为不变。
    final boxes = bucket
        .map((it) => <double>[it.xmin, it.ymin, it.xmax, it.ymax])
        .toList();
    if (detectTocColumnGutter(boxes, bucket.map((it) => it.text).toList()) !=
        null) {
      final rows = groupTocSpanRows(
        boxes,
        texts: bucket.map((it) => it.text).toList(),
      );
      for (final row in rows) {
        lines.add(<_Item>[for (final i in row) bucket[i]]);
      }
      continue;
    }
    bucket.sort((a, b) {
      final byY = a.ymin.compareTo(b.ymin);
      if (byY != 0) return byY;
      return a.seq.compareTo(b.seq);
    });
    for (final item in bucket) {
      var placed = false;
      for (final line in lines) {
        if (line[0].pageIdx != item.pageIdx || line[0].cbIdx != item.cbIdx) {
          continue;
        }
        var sumMin = 0.0;
        var sumMax = 0.0;
        for (final b in line) {
          sumMin += b.ymin;
          sumMax += b.ymax;
        }
        final lineYmin = sumMin / line.length;
        final lineYmax = sumMax / line.length;
        final lineH = lineYmax - lineYmin;
        final overlapMin = math.max(item.ymin, lineYmin);
        final overlapMax = math.min(item.ymax, lineYmax);
        if (overlapMax > overlapMin) {
          final overlapH = overlapMax - overlapMin;
          if (overlapH / math.max(item.height, 1) > 0.3 ||
              (lineH > 0 && overlapH / lineH > 0.3)) {
            line.add(item);
            placed = true;
            break;
          }
        }
      }
      if (!placed) lines.add(<_Item>[item]);
    }
  }
  return lines;
}

// -------------------------------------------- Step 4：每行从右往左找页码

List<_Parsed> _parseLines(
  List<List<_Item>> rawLines, {
  required bool sepPageNum,
  bool stickySplit = true,
}) {
  // 粘连行切分：一条目被粘成一行时（左标题|左页码|右标题|右页码），先按页码
  // 把它拆成两行再走正常解析。纯顺序判据，不做任何栏/沟槽几何 —— 见
  // toc_sequence.dart 的 splitStickyLine 文档。
  final stats = TocParseStats();
  final lines =
      stickySplit ? _splitStickyLines(rawLines, stats) : rawLines;
  lastTocParseStats = stats;
  // 每页先算两个统计量，决定是否启用括号页码 / 尾随数字模式
  final rightmostTexts = <String>[];
  for (final line in lines) {
    final sorted = line.toList()
      ..sort((a, b) {
        final byX = a.xmin.compareTo(b.xmin);
        if (byX != 0) return byX;
        return a.seq.compareTo(b.seq);
      });
    if (sorted.isNotEmpty) rightmostTexts.add(sorted.last.text);
  }
  final parenCount =
      rightmostTexts.where((t) => _parenDigitPat.hasMatch(t)).length;
  final parenRatio = parenCount / math.max(rightmostTexts.length, 1);
  final useParenMode = parenRatio > 0.5;
  final trailingCount =
      rightmostTexts.where((t) => _trailingDigits13.hasMatch(t)).length;
  final trailingRatio = trailingCount / math.max(rightmostTexts.length, 1);
  final useTrailingNum = trailingRatio > 0.5;

  final parsed = <_Parsed>[];
  for (final line in lines) {
    line.sort((a, b) {
      final byX = a.xmin.compareTo(b.xmin);
      if (byX != 0) return byX;
      return a.seq.compareTo(b.seq);
    });

    Object? pageNum;
    var titleEnd = line.length;

    for (var i = line.length - 1; i >= 0; i--) {
      final item = line[i];
      final t = item.text;
      // 页码只可能在行内最右片段：行首独立数字是章节编号，不是页码
      final isRightmost = i == line.length - 1;

      final isStandalone =
          isRightmost && (_digitPat.hasMatch(t) || _romanPat.hasMatch(t));
      final isRomanArabic = isRightmost && _romanArabicLinePat.hasMatch(t);
      final isTrailed = !isStandalone && _trailedPat.hasMatch(t);
      final isParen = useParenMode && isRightmost && !isStandalone
          ? _parenDigitPat.hasMatch(t)
          : false;
      final dotMatch = (isStandalone || isTrailed || isParen)
          ? null
          : _dotLeaderNumPat.firstMatch(t);
      // 点号线页码只在片段贴住内容区右边界时才认
      final touchesCbRight = item.xmax >= item.cbRight - 10;
      final isDotLeader = dotMatch != null && touchesCbRight;

      if (!isStandalone &&
          !isRomanArabic &&
          !isTrailed &&
          !isParen &&
          !isDotLeader &&
          !(useTrailingNum && isRightmost)) {
        continue;
      }
      // gap 检查拦「紧贴标题的数字」("Chapter 1")；trailing_num 模式下右端
      // 数字大多是页码，且 OCR 框常与标题框 x 重叠，此时不拦
      if (i > 0 && !isDotLeader && !(useTrailingNum && isRightmost)) {
        final prev = line[i - 1];
        final gap = item.xmin - prev.xmax;
        if (gap < math.max(item.height * 0.25, 5.0)) continue;
      }
      if (isTrailed) {
        final m = _tailDigits.firstMatch(t);
        pageNum = m == null ? null : _toInt(m.group(0)!);
        titleEnd = i;
      } else if (isParen) {
        final m = _anyDigits.firstMatch(t);
        pageNum = m == null ? null : _toInt(m.group(0)!);
        titleEnd = i;
      } else if (isDotLeader) {
        pageNum = _toInt(dotMatch.group(1)!);
        final trimmed = pyStrip(t.replaceFirst(_dotLeaderNumPat, ''));
        if (trimmed.isNotEmpty) {
          line[i].text = trimmed;
          titleEnd = i + 1;
        } else {
          titleEnd = i;
        }
      } else if (_digitPat.hasMatch(t)) {
        pageNum = _toInt(t);
        titleEnd = i;
      } else if (isRomanArabic) {
        pageNum = t.toUpperCase();
        titleEnd = i;
      } else if (useTrailingNum && isRightmost && _anyDigits.hasMatch(t)) {
        // 英文目录：页码与标题同一片段，空格分隔("Preface 1")或粘连
        // ("The Limit Laws140")
        final spaced = _trailingSpacedNum.firstMatch(t);
        final mm = spaced ?? _trailingGluedNum.firstMatch(t);
        if (mm == null) continue;
        line[i].text = mm.group(1)!;
        pageNum = _toInt(mm.group(2)!);
        titleEnd = i + 1;
      } else if (isRightmost && _romanPat.hasMatch(t)) {
        // 罗马数字页码（前言/目录页的 vii、xviii 那种）。
        pageNum = t.toUpperCase();
        titleEnd = i;
      } else if (i > 0 && _isBarePartNumber(line, i)) {
        // 左边只剩一个罗马数字部号、右边这块**连数字都没有**：这是部级标题行
        // （`['I'] ['癌变和癌症遗传学']`），右边那块是部名，不是页码。
        //
        // **源码 toc_forge 没有这个判断，是我们的改进**：源码在「尾随数字模式」
        // （use_trailing_num）下，最右块即使一个数字都没有也落到最后的兜底分支、
        // 被当成页码。于是《癌症的分子基础》p17 这一行的部名被吃掉、标题只剩一个
        // 'I' —— GT 里唯一的缺失条目「Ⅰ癌变和癌症遗传学」就是它。
        //
        // 判据刻意收窄成「左边只有部号」，不动「1.1.2 + 小节标题」这种把标题拆成
        // 两块的排版（那种情况两个片段都属于标题，但把右边那块当页码的旧行为已经
        // 被真书回归钉住，改它会改动《高等微积分》的条目集合）。
        continue;
      } else if (i > 0 && _isBareHeadingNumber(line, i)) {
        // 左块是「裸章号」（'7'）或「第N卷/篇/部」、右块一个数字都没有：
        // 这是章/卷级标题行，页码根本没被检出来（目录页的章级页码在更右侧的
        // 独立列上，OCR 常整块漏检）。旧行为会把右块当页码，于是标题只剩一个
        // 章号 '7'、《现代主义烹调》的「历史与基础 / 传统烹调 / 肉类与海鲜」
        // 三条书名整块丢失。整行留作标题，页码留空。
        break;
      } else {
        // 源码原样：这一块不含数字、又不满足上面的任何一条，就当它不是页码行。
        // 单块行会因此标题为空被丢掉（旧行为），多块行则把左边那截留成标题。
        pageNum = t.toUpperCase();
        titleEnd = i;
      }
      break;
    }

    final titleItems = line.sublist(0, titleEnd);
    var title = pyStrip(titleItems.map((b) => b.text).join(' '));
    title = title.replaceAll(_multiSpace, ' ');
    title = title.replaceFirst(_tailDots, '');
    title = title.replaceFirst(_headBullet, '');
    // 兜底 1：标题尾部括号数字 "概述 …( 1 )" -> 页码 1
    if (pageNum == null) {
      final m = _tailParenNum.firstMatch(title);
      if (m != null) {
        pageNum = _toInt(m.group(1)!);
        title = title.replaceFirst(_tailParenNumFull, '');
      }
    }
    // 兜底 2：标题尾部点号线+数字粘连（这条不依赖 cb_right）
    if (pageNum == null) {
      final m = _tailDotLeaderNum.firstMatch(title);
      if (m != null) {
        pageNum = _toInt(m.group(1)!);
        title = title.replaceFirst(_tailDotLeaderNumFull, '');
      }
    }
    // 兜底 3/4（源码没有，sepPageNum 关掉即回到源码行为）：页码用斜线分隔，
    // 既可能在标题左边（"341／第二十章 …"），也可能在标题右边（"定状的汉化/30"）
    if (pageNum == null && sepPageNum) {
      final m = _headSepPageNum.firstMatch(title);
      if (m != null) {
        pageNum = _toInt(m.group(1)!);
        title = m.group(2)!;
      }
    }
    if (pageNum == null && sepPageNum) {
      final m = _tailSepPageNum.firstMatch(title);
      if (m != null) {
        pageNum = _toInt(m.group(1)!);
        title = title.replaceFirst(_tailSepPageNum, '');
      }
    }
    // 括号数字剥掉后暴露出来的尾部点号线
    title = title.replaceFirst(_tailDotsSpace, '');
    // 尾部冒号/分号（OCR 残留片段）
    title = title.replaceFirst(_tailColonSemicolon, '');
    title = pyStrip(title);
    if (title.isEmpty) continue;

    // 页眉残留："xviii目录"
    if (_pageHeaderArtifact.hasMatch(title)) continue;

    if (_ignoreTitles.contains(title.replaceAll(_titleNoiseChars, ''))) {
      continue;
    }

    var minXmin = titleItems.isEmpty ? line[0].xmin : titleItems[0].xmin;
    for (final b in titleItems) {
      if (b.xmin < minXmin) minXmin = b.xmin;
    }
    var sumY = 0.0;
    for (final b in line) {
      sumY += b.ymin;
    }

    // 整行 bbox（含页码片段）：内链点击区就是它 + 上下各扩 3pt。
    var boxMinX = line.first.xmin;
    var boxMinY = line.first.ymin;
    var boxMaxX = line.first.xmax;
    var boxMaxY = line.first.ymax;
    for (final b in line) {
      if (b.xmin < boxMinX) boxMinX = b.xmin;
      if (b.ymin < boxMinY) boxMinY = b.ymin;
      if (b.xmax > boxMaxX) boxMaxX = b.xmax;
      if (b.ymax > boxMaxY) boxMaxY = b.ymax;
    }

    parsed.add(
      _Parsed(
        title: title,
        pageNum: pageNum,
        minXmin: minXmin,
        avgYmin: sumY / line.length,
        cbLabel: line[0].cbLabel,
        seq: parsed.length,
        bboxPx: <double>[boxMinX, boxMinY, boxMaxX, boxMaxY],
        pageIndex: line.first.pageIdx,
      ),
    );
  }

  if (parsed.isEmpty) return const <_Parsed>[];
  // 必须在按 y 排序之前做：parsed 此刻还是 reading order（双栏页是栏优先），
  // 排序后左右栏交错，"只增不减" 的前提就不成立了。
  _repairLossyPageNumbers(parsed);
  parsed.sort((a, b) {
    final byY = a.avgYmin.compareTo(b.avgYmin);
    if (byY != 0) return byY;
    return a.seq.compareTo(b.seq);
  });
  return parsed;
}

/// 「页码首位数字被吃掉」的唯一解修复 —— 只认「页码只增不减」这一个信号。
///
/// 文字层抽取偶尔丢掉页码最左边那位数字（span 只剩 `50`、真值是 `150`，
/// 见 big_02 `10章胆碱能传递`；抽取层的洞在 lib/pdf/text_spans.dart，不在本层
/// 能修的范围）。解析层看到的只有残值，于是只能靠目录自身的性质：页序单调。
///
/// 判据：一条读数 `v` 只有满足下面两条之一才算可疑 ——
/// 比前一条小（`v < prev`），或者比后一条小一个数量级（`v * 10 <= next`，
/// 即后一条比它多至少一位）。对可疑读数枚举补一个前导数字 d∈1..9，
/// **有且只有一个候选能让这条同时落在 [prev, next] 区间里**才补；0 个或 2 个
/// 以上候选一律保留原值。
///
/// 只补前导数字，所以末位/中间丢字的情况（big_02 的 `26` 真值 262、
/// `19` 真值 199）在这个判据下没有候选，不会被乱改；单字符读数（1..9）
/// 也不碰 —— 部/卷重排时页码本来就会重新开始，那种「变小」不是丢字。
void _repairLossyPageNumbers(List<_Parsed> parsed) {
  final at = <int>[];
  for (var i = 0; i < parsed.length; i++) {
    if (parsed[i].pageNum is int) at.add(i);
  }
  if (at.length < 3) return;
  for (var k = 1; k < at.length; k++) {
    final cur = parsed[at[k]].pageNum! as int;
    final prev = parsed[at[k - 1]].pageNum! as int;
    if (cur < 10) continue;
    final int? next =
        k + 1 < at.length ? parsed[at[k + 1]].pageNum! as int : null;
    final suspicious = cur < prev || (next != null && cur * 10 <= next);
    if (!suspicious) continue;
    final base = math.pow(10, cur.toString().length).toInt();
    final hits = <int>[];
    for (var d = 1; d <= 9; d++) {
      final cand = d * base + cur;
      if (cand < prev) continue;
      if (next != null && cand > next) continue;
      hits.add(cand);
    }
    if (hits.length == 1) parsed[at[k]].pageNum = hits.single;
  }
}

// -------------------------------------------------------- 层级判定（gap 树）

void _assignLevels(List<_Parsed> plist) {
  final n = plist.length;
  if (n < 2) {
    for (final p in plist) {
      p.level = 0;
    }
    return;
  }

  final xmins = plist.map((p) => p.minXmin).toList();
  final sortedX = xmins.toList()..sort();
  final uniqueX = <double>[];
  for (final x in sortedX) {
    if (uniqueX.isEmpty || uniqueX.last != x) uniqueX.add(x);
  }
  final diffs = <double>[];
  for (var i = 1; i < uniqueX.length; i++) {
    diffs.add(uniqueX[i] - uniqueX[i - 1]);
  }

  if (diffs.isEmpty) {
    for (final p in plist) {
      p.level = 0;
    }
  } else {
    final p80 = _percentileLinear(diffs, 80);
    final minGap = math.max(p80, 8.0);
    final boundaries = <double>[uniqueX[0]];
    for (var i = 0; i < diffs.length; i++) {
      if (diffs[i] >= minGap) boundaries.add(uniqueX[i + 1]);
    }
    boundaries.sort();
    for (final p in plist) {
      var bestIdx = 0;
      var bestDist = double.infinity;
      for (var i = 0; i < boundaries.length; i++) {
        final d = (p.minXmin - boundaries[i]).abs();
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      p.level = bestIdx;
    }
  }

  // 源码的 paragraph_title 深度链：我们没有版面模型，cb_label 恒为
  // 'content'，因此 pt_depth 恒 0，这一步是空操作。保留结构，日后接入版面
  // 模型时只需改 cbLabel 取值。
  var ptDepth = 0;
  var prevWasPt = false;
  for (final p in plist) {
    final isPt = p.cbLabel == 'paragraph_title';
    if (isPt) {
      if (!prevWasPt) ptDepth = 0;
      p.level = ptDepth;
      ptDepth += 1;
    } else {
      p.level = ptDepth + p.level;
    }
    prevWasPt = isPt;
  }

  // 语义下限修正（非 paragraph_title 条目）
  for (final p in plist) {
    if (p.cbLabel == 'paragraph_title') continue;
    final t = p.title;
    if (_chapterPat.hasMatch(t)) {
      p.level = 0;
    } else if (_backPat.hasMatch(t)) {
      p.level = 0;
    } else if (_enChapterFloor.hasMatch(t)) {
      p.level = 0;
    } else if (_secFloorPat.hasMatch(t) && p.level < 1) {
      p.level = 1;
    } else if (_alphaSecPat.hasMatch(t) && p.level < 1) {
      p.level = 1;
    } else if (_subFloorPat.hasMatch(t) && p.level < 2) {
      p.level = 2;
    }
  }

  // 全部落在同一档但 x 标准差很大时强制二分（源码用 KMeans）
  final levels = plist.map((p) => p.level).toSet();
  if (levels.length == 1 && n >= 3) {
    final mean = xmins.reduce((a, b) => a + b) / n;
    var variance = 0.0;
    for (final x in xmins) {
      variance += (x - mean) * (x - mean);
    }
    if (math.sqrt(variance / n) > 12) {
      final km = _kmeans2(xmins);
      final rightLabel = km.centers[0] >= km.centers[1] ? 0 : 1;
      for (var i = 0; i < plist.length; i++) {
        final p = plist[i];
        final t = p.title;
        if (p.cbLabel == 'paragraph_title') continue;
        if (_chapterPat.hasMatch(t) ||
            _backPat.hasMatch(t) ||
            _enChapterFloor.hasMatch(t)) {
          continue;
        }
        var newLevel = km.labels[i] == rightLabel ? 1 : 0;
        if (_subFloorPat.hasMatch(t)) {
          newLevel = math.max(newLevel, 2);
        } else if (_secFloorPat.hasMatch(t)) {
          newLevel = math.max(newLevel, 1);
        }
        p.level = newLevel;
      }
    }
  }
}

// ---------------------------------------------------------------- 建树

List<_Node> _buildTree(List<_Parsed> parsed) {
  final root = <_Node>[];
  final stack = <_Node>[];
  final stackLevels = <int>[];
  for (final p in parsed) {
    final node = _Node(
      p.title,
      p.pageNum,
      bboxPx: p.bboxPx,
      pageIndex: p.pageIndex,
      minXmin: p.minXmin,
    );
    while (stackLevels.isNotEmpty && stackLevels.last >= p.level) {
      stackLevels.removeLast();
      stack.removeLast();
    }
    if (stack.isEmpty) {
      root.add(node);
    } else {
      stack.last.children.add(node);
    }
    stack.add(node);
    stackLevels.add(p.level);
  }
  return root;
}

// ------------------------------------------------------------- 续行合并

/// 把「只是上一行标题被 OCR 折行」的子条目并回父标题。
///
/// ⚠️ **源码（toc_forge 的 reconstruct_toc1 家族）没有这段逻辑**，是我们针对
/// 真书追加的判断，所以做成显式开关（[parseTocPagesV2] 的 mergeContinuation，
/// 默认开）。
///
/// 为什么需要：本书（465 页）p11 的第二章条目是
///   `64／第二章克里斯托弗·道森历史观念中的宗教、文化与西方`
/// 下一行又独立成 span
///   `文明`（x 从 87 缩进到 276）
/// V2 只按几何/缩进定级，于是「文明」成了第二章的**子条目**、父标题被截断，
/// 对标准答案的相似度只有 0.781（拼回去是 1.000）。第四章的「化史的时期概念」
/// 同理。
///
/// 四条同时成立才判为续行：
///   1. 它是父节点的**最后一个**子节点，且自己没有子节点；
///   2. 它自己**没有页码**（折行不会重复印一次页码）；
///   3. 它**不像独立条目**：没有编号前缀（normNum 取不出编号），也不像任何
///      章节/小节/附录/小结的标题模式；
///   4. 它比父节点**缩进更深**（minXmin 至少多 [minIndentPx] 像素）—— 折行的
///      居中/缩进是排版特征。
///
/// 合并时标题直接相接（中文没有词间空格），bbox 取两行的并集，让点击区覆盖
/// 两行。单页入口 parseTocPageV2 走的是扁平条目、不建树，所以不合并。
List<_Node> mergeContinuationLines(
  List<_Node> tree, {
  double minIndentPx = 10.0,
}) {
  bool looksLikeHeading(String title) =>
      _chapterPat.hasMatch(title) ||
      _backPat.hasMatch(title) ||
      _enChapterPat.hasMatch(title) ||
      _zhangLikePat.hasMatch(title) ||
      _pianLikePat.hasMatch(title) ||
      _secLikePat.hasMatch(title) ||
      _secNumPat.hasMatch(title) ||
      _exNumPat.hasMatch(title) ||
      _summaryPat.hasMatch(title);

  void walk(_Node node) {
    for (final child in node.children.toList()) {
      walk(child);
    }
    if (node.children.isEmpty) return;
    final last = node.children.last;
    if (last.pageNum != null) return;
    if (last.children.isNotEmpty) return;
    if (normNum(last.title) != null) return;
    if (looksLikeHeading(last.title)) return;
    if (last.minXmin <= node.minXmin + minIndentPx) return;

    node.title = node.title + last.title;
    final a = node.bboxPx;
    final b = last.bboxPx;
    if (a == null) {
      node.bboxPx = b;
    } else if (b != null) {
      node.bboxPx = <double>[
        math.min(a[0], b[0]),
        math.min(a[1], b[1]),
        math.max(a[2], b[2]),
        math.max(a[3], b[3]),
      ];
    }
    node.children.removeLast();
  }

  for (final node in tree) {
    walk(node);
  }
  return tree;
}

// -------------------------------------------------------- 跨页 mini-tree 合并

bool _isChapterLike(_Node node) {
  final t = node.title;
  return _chapterPat.hasMatch(t) ||
      _backPat.hasMatch(t) ||
      _enChapterPat.hasMatch(t);
}

_Node? _findSectionChild(List<_Node> children, int secNum) {
  for (final child in children) {
    final m = _secNumPat.firstMatch(child.title);
    if (m == null) continue;
    final cn = m.group(1)!;
    final digits = _toInt(cn);
    if (digits != null) {
      if (digits == secNum) return child;
    } else if (_cnNum.containsKey(cn) && _cnNum[cn] == secNum) {
      return child;
    }
  }
  return null;
}

_Node? _parentSectionFor(_Node node, List<_Node> chapterChildren) {
  final m = _exNumPat.firstMatch(node.title);
  if (m == null) return null;
  final secNum = _toInt(m.group(2)!);
  if (secNum == null) return null;
  return _findSectionChild(chapterChildren, secNum);
}

List<_Node> _mergePageTrees(List<List<_Node>> perPageTrees) {
  final merged = <_Node>[];
  for (final pageTree in perPageTrees) {
    for (final node in pageTree) {
      final t = node.title;
      final secPattern = _secLikePat.hasMatch(t) ||
          _numDotDotPat.hasMatch(t) ||
          _enSecLikePat.hasMatch(t);
      final isSectionLike = !_isChapterLike(node) && secPattern;

      if (isSectionLike && merged.isNotEmpty) {
        final last = merged.last;
        if (_isChapterLike(last)) {
          final children = last.children;
          var parent = _parentSectionFor(node, children);
          final isNewSection = _secLikePat.hasMatch(t);
          final isSummary = _summaryPat.hasMatch(t);
          if (parent == null &&
              children.isNotEmpty &&
              !isNewSection &&
              !isSummary) {
            final lastChild = children.last;
            if (_secLikePat.hasMatch(lastChild.title)) parent = lastChild;
          }
          final target = parent ?? last;
          target.children.add(node);
          continue;
        }
      }
      merged.add(node);
    }
  }
  return merged;
}

// -------------------------------------------------------- repair_toc_tree

/// 按语义规则修补错位的条目（源码 repair_toc_tree 的三/四个 pass）。
List<_Node> repairTocTree(List<_Node> tree) {
  List<_Node> fixPianStructure(List<_Node> nodes) {
    final result = <_Node>[];
    _Node? currentPian;
    for (final node in nodes) {
      if (_pianLikePat.hasMatch(node.title)) {
        currentPian = node;
        result.add(node);
      } else if (_zhangLikePat.hasMatch(node.title) && currentPian != null) {
        currentPian.children.add(node);
      } else {
        result.add(node);
      }
    }
    return result;
  }

  List<_Node> fixZhangSections(List<_Node> nodes) {
    final chapters = <int, _Node>{};
    for (final node in nodes) {
      final m = _zhangNumPat.firstMatch(node.title);
      if (m == null) continue;
      final cn = m.group(1)!;
      final num = _toInt(cn) ?? _cnNum[cn] ?? 0;
      if (num > 0) chapters[num] = node;
    }
    if (chapters.isEmpty) return nodes;
    final result = <_Node>[];
    for (final node in nodes) {
      if (_zhangNumPat.hasMatch(node.title)) {
        result.add(node);
        continue;
      }
      final sm = _secPrefixPat.firstMatch(node.title);
      if (sm != null) {
        final chNum = _toInt(sm.group(1)!);
        final chapter = chNum == null ? null : chapters[chNum];
        if (chapter != null) {
          chapter.children.add(node);
          continue;
        }
      }
      result.add(node);
    }
    return result;
  }

  int? secOrdinal(String title) {
    final m = _secNumPat.firstMatch(title);
    if (m == null) return null;
    final cn = m.group(1)!;
    return _toInt(cn) ?? _cnNum[cn];
  }

  List<_Node> fixChapterChildren(List<_Node> children) {
    final sections =
        children.where((c) => _secNumPat.hasMatch(c.title)).toList();
    final result = <_Node>[];
    for (final child in children) {
      final exM = _exNumPat.firstMatch(child.title);
      if (exM != null) {
        final secNum = _toInt(exM.group(2)!);
        _Node? parent;
        if (secNum != null) {
          for (final sec in sections) {
            if (secOrdinal(sec.title) == secNum) {
              parent = sec;
              break;
            }
          }
        }
        if (parent != null) {
          parent.children.add(child);
          continue;
        }
      }
      result.add(child);
    }
    return result;
  }

  var current = fixPianStructure(tree);
  current = fixZhangSections(current);

  final fixedRoot = <_Node>[];
  _Node? lastChapter;
  for (final node in current) {
    if (_starSecLikePat.hasMatch(node.title) &&
        !_chLikePat.hasMatch(node.title)) {
      if (lastChapter != null) {
        lastChapter.children.add(node);
        continue;
      }
    }
    if (_chLikePat.hasMatch(node.title)) lastChapter = node;
    fixedRoot.add(node);
  }

  for (final node in fixedRoot) {
    if (node.children.isEmpty) continue;
    if (_chLikePat.hasMatch(node.title)) {
      final kept = fixChapterChildren(node.children);
      node.children
        ..clear()
        ..addAll(kept);
    }
  }
  return fixedRoot;
}

// --------------------------------------------------- inherit_page_numbers

/// 缺失页码从子节点/后继兄弟继承（字符串页码视为有意义的页码，不覆盖）。
///
/// **部级标题（罗马部号 / 第N篇、第N部）只从子节点继承，不从后继兄弟继承 ——
/// 这一条源码 toc_forge 没有，是我们的改进。**
///
/// 为什么：部级标题在目录里是一段条目的**开头**，它后面紧跟的兄弟是这一段的第
/// 一章，两者页码本来就不该相等。把章的页码给部，书签就落到部的中间：
/// 《癌症的分子基础》（603 页）的「I 癌变和癌症遗传学」在目录页上印的页码与它
/// 第一行的数字一起被 OCR 弄丢，继承后就指向 pdf 33（真值 19，那是第1章的位置），
/// 整本跳转从 62/63 = 98.4% 掉到 62/64 = 96.9%。
/// 宁可让部这一条没有页码（书签跳过、不产生错跳），也不写一个明确的错页。
///
/// 副作用（已知）：部与它第一章同页排版的书，部本来能靠继承拿到正确页码，现在会
/// 变成「无页码、跳过」。这类书的损失是少一条书签，不是错跳。
List<_Node> inheritPageNumbers(List<_Node> tree, {int maxDepth = 3}) {
  Object? firstChildPage(_Node node, int depth) {
    if (depth <= 0) return null;
    for (final child in node.children) {
      final pn = child.pageNum;
      if (pn is int) return pn;
      final r = firstChildPage(child, depth - 1);
      if (r != null) return r;
    }
    return null;
  }

  void fixNode(_Node node, List<_Node> siblings, int idx) {
    if (node.pageNum == null) {
      var inherited = firstChildPage(node, maxDepth);
      // 部级标题不许拿后继兄弟的页码（见上面的说明）。
      if (inherited == null && !_partHeadingPat.hasMatch(node.title)) {
        for (var i = idx + 1; i < siblings.length; i++) {
          final pn = siblings[i].pageNum;
          if (pn is int) {
            inherited = pn;
            break;
          }
        }
      }
      if (inherited != null) node.pageNum = inherited;
    }
    for (var i = 0; i < node.children.length; i++) {
      fixNode(node.children[i], node.children, i);
    }
  }

  for (var i = 0; i < tree.length; i++) {
    fixNode(tree[i], tree, i);
  }
  return tree;
}

// ------------------------------------------------------- restore_toc_order

/// 兄弟顺序局部倒挂时按页码重排（只在同一套页码体系内、且每个都有页码时）。
List<_Node> restoreTocOrder(List<_Node> tree) {
  void restoreChildren(_Node node) {
    // 拷贝一份：下面会 clear 掉 node.children 再按新顺序填回（Python 是新建 list）
    final children = node.children.toList();
    for (final child in children) {
      restoreChildren(child);
    }
    if (children.length < 2) return;
    final keys = children.map((c) => _pageNumSortKey(c.pageNum)).toList();
    final families =
        children.map((c) => _pageNumSortFamily(c.pageNum)).toList();
    if (keys.any((k) => k == null) || families.any((f) => f == null)) return;
    if (families.toSet().length != 1) return;
    final order = List<int>.generate(children.length, (i) => i);
    order.sort((a, b) {
      final byKey = keys[a]!.compareTo(keys[b]!);
      if (byKey != 0) return byKey;
      return a.compareTo(b);
    });
    node.children
      ..clear()
      ..addAll(order.map((i) => children[i]));
  }

  for (final root in tree) {
    restoreChildren(root);
  }
  return tree;
}

final RegExp _romanPagePat = RegExp(r'^[IVXLCDM]+$', caseSensitive: false);
final RegExp _romanArabicPagePat = RegExp(
  r'^([IVXLCDM]+)\s*[-–−]\s*(\p{Nd}+)$',
  unicode: true,
  caseSensitive: false,
);

int? _pageNumSortKey(Object? pageNum) {
  if (pageNum is int) return pageNum;
  if (pageNum is! String) return null;
  final text = pyStrip(pageNum);
  final asInt = _toInt(text);
  if (asInt != null) return asInt;
  final chapterPage = _romanArabicPagePat.firstMatch(text);
  if (chapterPage != null) return _toInt(chapterPage.group(2)!);
  if (_romanPagePat.hasMatch(text)) return _romanToInt(text);
  return null;
}

String? _pageNumSortFamily(Object? pageNum) {
  if (pageNum is int) return 'arabic';
  if (pageNum is! String) return null;
  final text = pyStrip(pageNum);
  if (_toInt(text) != null) return 'arabic';
  final chapterPage = _romanArabicPagePat.firstMatch(text);
  if (chapterPage != null) {
    final chapter = _romanToInt(chapterPage.group(1)!);
    return chapter == null ? null : 'roman-arabic:' + chapter.toString();
  }
  if (_romanPagePat.hasMatch(text)) return 'roman';
  return null;
}

/// 罗马数字转整数（标准减法记数法）。
///
/// 源码用 toc_forge/utils.py 的 _roman_to_int，该文件未随参考源码下载，这里
/// 按标准减法记数法实现；只用于 restore_toc_order 的排序键。
int? _romanToInt(String text) {
  const values = <String, int>{
    'I': 1,
    'V': 5,
    'X': 10,
    'L': 50,
    'C': 100,
    'D': 500,
    'M': 1000,
  };
  final up = text.toUpperCase();
  var total = 0;
  var prev = 0;
  for (var i = up.length - 1; i >= 0; i--) {
    final v = values[up[i]];
    if (v == null) return null;
    if (v < prev) {
      total -= v;
    } else {
      total += v;
      prev = v;
    }
  }
  return total;
}

// ------------------------------------------------------------------ 小工具

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value);
    if (parsed != null) return parsed;
  }
  throw ArgumentError('bbox 分量不是数值: ' + value.toString());
}

int? _toInt(String text) {
  if (text.isEmpty) return null;
  var value = 0;
  for (final unit in text.codeUnits) {
    int digit;
    if (unit >= 0x30 && unit <= 0x39) {
      digit = unit - 0x30;
    } else if (unit >= 0xff10 && unit <= 0xff19) {
      digit = unit - 0xff10;
    } else {
      return null;
    }
    value = value * 10 + digit;
  }
  return value;
}

List<Map<String, dynamic>> _spansOf(Map<String, dynamic> page) {
  final spans = page['spans'];
  if (spans is! List) return const <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final s in spans) {
    if (s is Map) out.add(Map<String, dynamic>.from(s));
  }
  return out;
}

/// numpy.percentile 默认（linear）插值。
double _percentileLinear(List<double> sorted, double pct) {
  if (sorted.isEmpty) return 0;
  if (sorted.length == 1) return sorted.first;
  final pos = (sorted.length - 1) * pct / 100.0;
  final lo = pos.floor();
  final hi = pos.ceil();
  if (lo == hi) return sorted[lo];
  final frac = pos - lo;
  return sorted[lo] * (1 - frac) + sorted[hi] * frac;
}

class _K2 {
  _K2(this.labels, this.centers);

  final List<int> labels;
  final List<double> centers;
}

/// 一维二均值（Lloyd）。源码用 sklearn KMeans(random_state=42, n_init=10)，
/// 这边用确定性初始化（min/max）+ 迭代到收敛替代。
_K2 _kmeans2(List<double> xs) {
  var c0 = xs.reduce(math.min);
  var c1 = xs.reduce(math.max);
  var labels = List<int>.filled(xs.length, 0);
  for (var iter = 0; iter < 100; iter++) {
    final next = List<int>.filled(xs.length, 0);
    for (var i = 0; i < xs.length; i++) {
      next[i] = (xs[i] - c0).abs() <= (xs[i] - c1).abs() ? 0 : 1;
    }
    var s0 = 0.0, s1 = 0.0;
    var n0 = 0, n1 = 0;
    for (var i = 0; i < xs.length; i++) {
      if (next[i] == 0) {
        s0 += xs[i];
        n0++;
      } else {
        s1 += xs[i];
        n1++;
      }
    }
    final nc0 = n0 > 0 ? s0 / n0 : c0;
    final nc1 = n1 > 0 ? s1 / n1 : c1;
    var same = true;
    for (var i = 0; i < xs.length; i++) {
      if (next[i] != labels[i]) {
        same = false;
        break;
      }
    }
    labels = next;
    c0 = nc0;
    c1 = nc1;
    if (same) break;
  }
  return _K2(labels, <double>[c0, c1]);
}

// -------------------------------------------------------------- 结果转换

TocEntry _entryFromNode(_Node node, int depth) {
  final raw = node.pageNum;
  final int? printPage;
  String? rawText;
  if (raw is int) {
    printPage = raw;
    rawText = raw.toString();
  } else if (raw is String) {
    rawText = raw;
    printPage = _toInt(raw);
  } else {
    printPage = null;
  }
  return TocEntry(
    title: node.title,
    num: normNum(node.title) ?? '',
    levelHint: depth,
    printPage: printPage,
    rawPageNum: rawText,
    // 目录页内链要用：点击区（整行 bbox）与起点页（来自哪一页目录）。
    bboxPx: node.bboxPx,
    pageIndex: node.pageIndex,
    minXmin: node.minXmin,
    children: node.children.map((c) => _entryFromNode(c, depth + 1)).toList(),
  );
}

List<TocEntry> _entriesFromFlat(List<_Parsed> parsed) {
  final out = <TocEntry>[];
  for (final p in parsed) {
    final raw = p.pageNum;
    final int? printPage;
    String? rawText;
    if (raw is int) {
      printPage = raw;
      rawText = raw.toString();
    } else if (raw is String) {
      rawText = raw;
      printPage = _toInt(raw);
    } else {
      printPage = null;
    }
    out.add(
      TocEntry(
        title: p.title,
        num: normNum(p.title) ?? '',
        levelHint: p.level + 1,
        printPage: printPage,
        rawPageNum: rawText,
        minXmin: p.minXmin,
        avgYmin: p.avgYmin,
        bboxPx: p.bboxPx,
        pageIndex: p.pageIndex,
      ),
    );
  }
  return out;
}

// ------------------------------------------- 目录页自身书签（我们新增，源码没有）

/// 「目录页自己印的标题」的候选文本：整行去掉分隔符/噪声后应当整块命中。
///
/// 只认中英两种写法：中文书几乎只印「目录」「目次」，英文书印「Contents」。
/// 不做模糊匹配——把一条正文章节标题误认成目录页标题，用户看到的书签就是错的。
final RegExp _tocSelfTitlePat = RegExp(
  r'^(?:目\s*录|目\s*次|contents|content|table\s+of\s+contents)$',
  unicode: true,
  caseSensitive: false,
);

/// 页眉残留（`xviii目录`）与页码前缀，剥掉之后才做整块匹配。
final RegExp _tocSelfTitlePrefix = RegExp(
  r'^(?:[IVXLCDMivxlcdm]+|\p{Nd}{1,4})?\s*[|｜·.．、:：\-—]*\s*',
  unicode: true,
);

/// 从 spans 里读「目录页自己印的标题」（例如「目录」）。
///
/// 解析器（照搬 toc_forge 的 `ignore_titles`）在识别目录条目时**主动跳过**这一行，
/// 所以这条标题只能反过来从 spans 里找。取命中候选里字高（bbox 高）最大的那个：
/// 目录页上「目录」通常是整页最大的字，而页眉里的同样两个字会小一号。
///
/// 找不到就返回 null（调用方退回「目录」这个通用标题）。
String? tocSelfTitleFromSpans(List<Object?> spansByPage, int pageIndex) {
  if (pageIndex < 0) return null;
  // 优先按 page_index 找页（调用方可能只传了子集），找不到再退回位置下标。
  Map? page;
  for (final p in spansByPage) {
    if (p is Map && ((p['page_index'] as num?)?.toInt() ?? -1) == pageIndex) {
      page = p;
      break;
    }
  }
  if (page == null && pageIndex < spansByPage.length) {
    final byPosition = spansByPage[pageIndex];
    if (byPosition is Map) page = byPosition;
  }
  if (page is! Map) return null;
  final spans = page['spans'];
  if (spans is! List) return null;
  String? best;
  var bestHeight = -1.0;
  for (final s in spans) {
    if (s is! Map) continue;
    final raw = s['text'];
    if (raw is! String) continue;
    // 先按「整行就是标题」判（Contents / 目 录），再按「页眉+标题」判
    // （Xviii|目录）。顺序不能反：罗马数字前缀集合含 C，先剥会把 Contents
    // 剥成 ontents，英文书就永远认不出目录页标题。
    String text = _stripTocTitleNoise(raw.trim());
    if (!_tocSelfTitlePat.hasMatch(text)) {
      text = _stripTocTitleNoise(raw.trim().replaceFirst(_tocSelfTitlePrefix, ''));
    }
    if (text.isEmpty || !_tocSelfTitlePat.hasMatch(text)) continue;
    var height = 0.0;
    final box = s['bbox_px'];
    if (box is List && box.length == 4) {
      final y0 = (box[1] as num?)?.toDouble() ?? 0;
      final y1 = (box[3] as num?)?.toDouble() ?? 0;
      height = (y1 - y0).abs();
    }
    if (height > bestHeight) {
      bestHeight = height;
      // 返回剥掉页眉/噪声后的文本：书签标题要的是「目录」，不是「Xviii|目 录」。
      best = text;
    }
  }
  return best;
}

/// 去掉标题两侧的噪声字符（空白 / 点号 / 省略号 / 间隔号）与全角空格。
String _stripTocTitleNoise(String value) =>
    value.replaceAll(_titleNoiseChars, '').replaceAll('\u3000', '').trim();

/// **我们新增（toc_forge 源码没有这个行为）**：书签树里没有一条指向目录页时，
/// 自动在最前面插入一条「目录页自身」的书签。
///
/// 为什么需要：目录页是全书最早能跳的地方，但解析时会主动跳过「目录/目次」这一行
/// （见 _ignoreTitles），于是书签树直接从第一章开始，用户想回到目录只能翻页。
///
/// 语义：
///   * [tocPages] 是 1-based 物理页；空表示没识别出目录页，此时什么都不做；
///   * [roots] 里已经有任何一条指向任一目录页 -> 原样返回（不重复添加）；
///   * 插入位置是树的最前面（目录页通常在正文之前），层级 1；
///   * 这条书签不带内链：目标就是目录页本身，页面上没有可点的行。
List<TocNode> ensureTocSelfBookmark(
  List<TocNode> roots, {
  required List<int> tocPages,
  List<Object?>? spansByPage,
  bool enabled = true,
  String fallbackTitle = '目录',
  List<String>? warnings,
}) {
  if (!enabled || tocPages.isEmpty) return roots;
  final int firstTocPage = tocPages.reduce((a, b) => a < b ? a : b);
  bool pointsAtTocPage(List<TocNode> nodes) {
    for (final n in nodes) {
      if (n.page != null && tocPages.contains(n.page)) return true;
      if (pointsAtTocPage(n.children)) return true;
    }
    return false;
  }

  if (pointsAtTocPage(roots)) {
    warnings?.add(
      '书签树里已经有指向目录页（p' + firstTocPage.toString() + '）的条目：不再重复添加。',
    );
    return roots;
  }

  final fromSpans = spansByPage == null
      ? null
      : tocSelfTitleFromSpans(spansByPage, firstTocPage - 1);
  final title = (fromSpans == null || fromSpans.isEmpty) ? fallbackTitle : fromSpans;
  warnings?.add(
    '已自动给目录页（p' + firstTocPage.toString() + '）补一条书签「' + title +
        '」（toc_forge 没有这个行为，我们新增）。',
  );
  return <TocNode>[
    TocNode(title, 1, page: firstTocPage, children: const <TocNode>[]),
    ...roots,
  ];
}
