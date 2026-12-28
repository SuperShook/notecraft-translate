// 目录/书签移植的公共数据类型，以及 Python 语义的小工具。
//
// 布局与 Python 侧 src/ocrpdf/toc.py 的对应关系：
//   TocNode / TocEntry / CalibrationResult / DriftPoint / TocExtraction
//   SpanPart / MergedLine          -> Python 里 dict 形式的 span / 合并行
//   pyStrip / pyStripChars / isPySpace
//                                  -> Python str.strip()（Dart 的 trim() 少几个空白）

/// 目录树节点。children 为空表示叶子。
class TocNode {
  /// 建一个节点；[page] 是 1-based PDF 物理页，[printPage] 是书上印的页码。
  ///
  /// 后三个字段是给界面/报告用的来源信息（[titleSource] / [srcPageIndex] /
  /// [originalTitle]），全部可选、默认不填 —— 解析链（toc.dart）
  /// 产出的树不带它们，只有 toc_add 的「标题修复」阶段会填。默认不填也意味着
  /// 老调用方（含 golden 断言、Python 对账）一个字节都不用改。
  TocNode(
    this.title,
    this.level, {
    this.page,
    this.printPage,
    List<TocNode>? children,
    this.titleSource,
    this.srcPageIndex,
    this.originalTitle,
  }) : children = children ?? <TocNode>[];

  /// 书名/章节名。
  final String title;

  /// 层级，1 起。
  final int level;

  /// 1-based PDF 物理页；null 表示该书签没有可用目标页。
  final int? page;

  /// 印刷页码；只有校准出偏移（或本来就是目录页来源）才有值。
  final int? printPage;

  /// 子节点。
  final List<TocNode> children;

  /// 最终标题文字是从哪儿来的：'toc'（目录页）/ 'body'（正文页修复）/
  /// 'outline'（原书 /Outlines）/ 'unrepaired'（可疑但没修好，标题仍是目录页原件）。
  ///
  /// null = 没经过标题修复阶段（解析器直接产出的树就是这样）。界面据此显示
  /// 「这条标题是核对过的 / 没核对过」，并决定要不要给「恢复原标题」按钮。
  final String? titleSource;

  /// 最终标题文字来自**哪一页**（0-based）。目录页条目 = 目录页下标；由正文页
  /// 修复 = 该正文页下标；null = 不知道（或没修过）。
  final int? srcPageIndex;

  /// 修复前的原标题；null = 标题没被改过（或没经过修复阶段）。
  ///
  /// 界面用它实现「恢复原标题」：只在 titleSource == 'body' 时非空。
  final String? originalTitle;

  /// 对应 Python 的 TocNode.to_dict()。
  Map<String, Object?> toJson() => <String, Object?>{
    'title': title,
    'level': level,
    'page': page,
    'print_page': printPage,
    'children': children.map((c) => c.toJson()).toList(),
  };

  /// 含自身的节点总数。
  int count() {
    var total = 1;
    for (final c in children) {
      total += c.count();
    }
    return total;
  }

  @override
  String toString() {
    final head = title.length > 30 ? title.substring(0, 30) : title;
    return "TocNode('" + head + "', L" + level.toString() + ', page=' +
        page.toString() + ', ' + children.length.toString() + ' children)';
  }
}

/// 目录页解析出的单条条目（对应 Python 里的 dict）。
class TocEntry {
  /// 建一条目录条目。
  const TocEntry({
    required this.title,
    required this.num,
    required this.levelHint,
    this.printPage,
    this.bboxPx,
    this.rawPageNum,
    this.minXmin,
    this.avgYmin,
    this.pageIndex,
    this.children = const <TocEntry>[],
  });

  /// 合并后的完整标题（编号 + 标题）。
  final String title;

  /// 抠出来的编号，如 '1.1.2' / '1.2' / 'A'。
  final String? num;

  /// 由编号推出来的层级提示。
  final int levelHint;

  /// 该行右侧的印刷页码。
  final int? printPage;

  /// 该条目所在合并行的像素 bbox [x0, y0, x1, y1]（spans.json 口径）。
  ///
  /// 只在 Dart 侧存在：Python 的条目 dict 没有这个键，所以 [toJson] 也不输出
  /// 它——写目录页内链（pdf/bookmark_writer.dart）需要它来算点击区。
  final List<double>? bboxPx;

  /// 页码的原始文本："12" / "VII" / "I-1"。
  ///
  /// 只在 V2 解析器（toc_parse_v2.dart）里填。原 Python 的 page_num 既可能是
  /// int 也可能是这类字符串，[printPage] 只能装 int，所以字符串页码留在这里。
  final String? rawPageNum;

  /// V2：标题部分的最左 x（层级聚类的依据）。V1 不填。
  final double? minXmin;

  /// V2：该行片段的平均 y（跨行排序依据）。V1 不填。
  final double? avgYmin;

  /// V2：来源目录页下标。V1 不填。
  final int? pageIndex;

  /// V2：子条目（树结构）。V1 解析器恒为空。
  final List<TocEntry> children;

  /// 对应 Python 条目 dict 的键名。
  Map<String, Object?> toJson() => <String, Object?>{
    'title': title,
    'num': num,
    'level_hint': levelHint,
    'print_page': printPage,
  };
}

/// calibrateOffset 的结果；对应 Python 的 (offset, confidence, matched) 三元组。
class CalibrationResult {
  /// 建一个校准结果。
  const CalibrationResult(this.offset, this.confidence, this.matched);

  /// PDF 物理页 - 印刷页码；null 表示没有采纳。
  final int? offset;

  /// 众数占比。
  final double confidence;

  /// 参与比对的条目数。
  final int matched;
}

/// 书签页码漂移点 (index, old_offset, new_offset, drift)。
class DriftPoint {
  /// 建一个漂移点。
  const DriftPoint(this.index, this.oldOffset, this.newOffset, this.drift);

  /// 节点下标。
  final int index;

  /// 漂移前的偏移。
  final int oldOffset;

  /// 漂移后的偏移。
  final int newOffset;

  /// 阶跃量。
  final int drift;
}

/// extractToc 的返回：树 + 与 Python info dict 同键名的说明。
class TocExtraction {
  /// 建一个提取结果。
  const TocExtraction(this.roots, this.info);

  /// 嵌套目录树。
  final List<TocNode> roots;

  /// {source, offset, confidence, matched, total}
  final Map<String, Object?> info;
}

/// 一个 OCR span（已解析坐标）。对应 Python 里 dict 形式的 item。
class SpanPart {
  /// 建一个 span。
  SpanPart({
    required this.text,
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    required this.order,
  });

  /// 文本。
  final String text;

  /// 左边界。
  final double x0;

  /// 上边界。
  final double y0;

  /// 右边界。
  final double x1;

  /// 下边界。
  final double y1;

  /// 稳定排序用的原始序号（Python 的 sort 是稳定的，Dart 的不是）。
  final int order;
}

/// 合并后的一行。对应 Python 里带 _parts 的 dict。
class MergedLine {
  /// 建一行。
  MergedLine(this.text, this.bboxPx, this.parts);

  /// 按 x 拼起来的行文本。
  final String text;

  /// [x0, y0, x1, y1]。
  final List<double> bboxPx;

  /// 行内 span（按 x 升序）。
  final List<SpanPart> parts;
}

/// Python str.strip() 覆盖的空白集合（比 Dart 的 trim() 多 \x1c-\x1f、\x85）。
bool isPySpace(int unit) {
  if (unit <= 0x20) {
    return (unit >= 0x09 && unit <= 0x0d) ||
        (unit >= 0x1c && unit <= 0x1f) ||
        unit == 0x20;
  }
  if (unit == 0x85 || unit == 0xa0 || unit == 0x1680) return true;
  if (unit >= 0x2000 && unit <= 0x200a) return true;
  if (unit == 0x2028 || unit == 0x2029 || unit == 0x202f) return true;
  if (unit == 0x205f) return true;
  return unit == 0x3000;
}

/// Python 的 str.strip()（无参数）。
String pyStrip(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && isPySpace(text.codeUnitAt(start))) {
    start++;
  }
  while (end > start && isPySpace(text.codeUnitAt(end - 1))) {
    end--;
  }
  return text.substring(start, end);
}

/// Python 的 str.strip(chars)：只剥两端出现的这些字符。
String pyStripChars(String text, String charSet) {
  var start = 0;
  var end = text.length;
  while (start < end && charSet.contains(text[start])) {
    start++;
  }
  while (end > start && charSet.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}
