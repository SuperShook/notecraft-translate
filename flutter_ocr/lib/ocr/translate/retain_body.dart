// retain_body.dart —— R2b（进行中）：retain-body.js 的常量与不依赖宿主几何的纯 helper。
// 原库 retain-body.js:55-140：CAP_HEIGHT / FONT_STEP / MIN_FONT / YIELD_MIN_SCALE /
// INK_CLEARANCE / NUDGE_MAX_EM / LEADING_FILL_STEP、median、largestPassing、ratioFor、
// factsOf 里的 sourcePitch 推导。宿主相关的 prepare / scheduleNonBody / fitBody /
// safety net 需要 geometry/collision/page 宿主接口（下一块）。
library;

import 'dart:math' as math;

import 'retain_collision.dart';
import 'retain_fill_policy.dart';
import 'retain_smoothing.dart';
import 'retain_geometry.dart';
import 'retain_typography.dart';
import 'retain_widen_policy.dart';

const double kRetainCapHeight = 0.729;
const double kRetainFontStep =
    0.05; // pdftr_fit_size eps 0.08pt, on a 0.05 grid
const double kRetainMinFont = 4.8;
const double kRetainYieldMinScale = 0.85;
const double kRetainInkClearance =
    0.05; // pt kept between a first line's ink and what is above
const double kRetainNudgeMaxEm = 0.5;
const double kRetainLeadingFillStep = 0.01;
const double kRetainFollowScaleMin = 0.8;
const double kRetainFollowScaleMax = 1.4;
const double kRetainSameAsBodyPt = 0.1;

/// retain-body.js:70-75：median（只取有限值）。
double retainMedian(Iterable<double> values) {
  final List<double> sorted = values.where((double v) => v.isFinite).toList()
    ..sort();
  if (sorted.isEmpty) return 0;
  final int middle = sorted.length >> 1;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// retain-body.js:128-140：largestPassing(low, high, step, ok)，假设 ok(low)。
/// 先试最大的网格点；否则二分；返回 low + lo*step。
double retainLargestPassing(
  double low,
  double high,
  double step,
  bool Function(double) ok,
) {
  if (high <= low + 1e-9) return low;
  int lo = 0;
  int hi = ((high - low) / step + 1e-9).floor();
  if (ok(low + hi * step)) return low + hi * step;
  while (hi - lo > 1) {
    final int mid = (lo + hi) >> 1;
    if (ok(low + mid * step)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return low + lo * step;
}

/// retain-body.js:92-93：lineRatio = (capHeight + leadingEm).toFixed(3)。
double retainRatioFor(double leadingEm, {double capHeight = kRetainCapHeight}) {
  return double.parse((capHeight + leadingEm).toStringAsFixed(3));
}

/// retain-body.js:180-184：sourcePitch 由事实给出或由 ink-band 盒推导。
/// sourceLines>=2 时 pitch = max(0, (height - 1.15*seed) / (sourceLines - 1))。
double retainDeriveSourcePitch({
  required double height,
  required double seed,
  required double sourceLines,
  double given = 0,
}) {
  if (given > 0) return given;
  if (sourceLines >= 2) {
    return math.max(0, (height - 1.15 * seed) / (sourceLines - 1));
  }
  return 0;
}

// ── R2b：RetainBodyNode / RetainBodyHost / factsOf（retain-body.js:77-200 原文）────

class RetainTextRun {
  const RetainTextRun.text(this.text) : type = 'text', tex = '';
  const RetainTextRun.math(this.tex) : type = 'math', text = '';
  final String type; // 'text' | 'math'
  final String text;
  final String tex;
}

class RetainParagraphContent {
  const RetainParagraphContent({
    this.runs = const <RetainTextRun>[],
    this.indent = 0,
    this.indentEm = 0,
    this.prepared = false,
  });
  final List<RetainTextRun> runs;
  final double indent;
  final double indentEm;

  /// 原库 paragraph.prepared 存在与否（widenShortLines 只处理已 prepared 的 1 段）。
  final bool prepared;
}

class RetainSourceItem {
  const RetainSourceItem({
    this.id = '',
    this.originalLineCount = 0,
    this.sourceLinePitch = 0,
    this.text = '',
    this.translatedText = '',
  });
  final String id;
  final int originalLineCount;
  final double sourceLinePitch;

  /// 原库 source.items[].text / translatedText（retainScheduleFaithful 用）。
  final String text;
  final String translatedText;
}

/// retain-body 节点（宿主几何由 RetainBodyHost.geometryOf 提供；这里只放事实字段）。
class RetainBodyNode {
  RetainBodyNode({
    required this.id,
    this.page = 0,
    this.kind = 'stream', // 'stream' | 'block'
    this.styleKind = '',
    this.flowKind = '',
    this.type = '',
    this.layoutKind = '',
    this.toc = false,
    this.hasContent = false,
    this.opaque = false,
    this.paragraphs = const <RetainParagraphContent>[],
    this.sourceItems = const <RetainSourceItem>[],
    this.sourceLineCount = 0,
    this.sourceLinePitch = 0,
    this.baseFont = 0,
    this.baseLineRatio = 0,
    this.originalLinesSeedLines = 0,
    this.equationDense = false,
    this.originalLines,
    this.styleFontSize,
    this.styleLineRatio,
    this.styleWidth,
    this.styleAlign = '',
    this.retainUnsettled = false,
    this.retainInkFloor,
    this.retainLift,
    this.sourceText = '',
    this.translatedText = '',
    this.retainWidenedFrom,
    this.retainWidenedTo,
    this.retainWidenedNeed,
    this.retainRegionWidenedFrom,
    this.retainRegionWidenedTo,
    this.sourceFontSize = 0,
    this.sizeClass = '',
    this.blockKind = '',
  });
  final String id;
  final int page;
  final String kind;
  final String styleKind;
  final String flowKind;
  final String type;
  final String layoutKind;
  final bool toc;

  /// 约定（原库 content && Array.isArray(content.paragraphs)）：适配层写
  /// hasContent = (content != null && content.paragraphs is List)——空段落列表也算存在，
  /// 不能用 paragraphs.isNotEmpty。
  final bool hasContent;
  final bool opaque;
  final List<RetainParagraphContent> paragraphs;
  final List<RetainSourceItem> sourceItems;
  final int sourceLineCount;
  final double sourceLinePitch;
  double baseFont;
  double baseLineRatio;

  /// originalLinesSeed.originalLineCount
  final int originalLinesSeedLines;

  /// 公式密集 stream：effectiveLineRatio 直接 1.04（document.js:42-46）。
  final bool equationDense;

  /// 'single' | null（原库 originalLines === "single" 判定单行）。
  final String? originalLines;
  double? styleFontSize;
  double? styleLineRatio;
  double? styleWidth;
  final String styleAlign;
  bool retainUnsettled;
  double? retainInkFloor;
  double? retainLift;

  /// seedLeading 写入的 leading（em）（原库仅 body 写）。
  double? retainLeadingEm;

  /// fill 写入的 rho（原库 node.retainLengthRatio）。
  double? retainLengthRatio;

  /// 无 sourceItems 时的 [source] fallback（原库 items = items.length ? items : [source]）。
  final String sourceText;
  final String translatedText;

  /// widen 诊断（原库 retainWidened {from,to,need}）。
  double? retainWidenedFrom;
  double? retainWidenedTo;
  double? retainWidenedNeed;

  /// region-expand 诊断（原库 retainRegionWidened {from,to}）。
  double? retainRegionWidenedFrom;
  double? retainRegionWidenedTo;

  /// 原库 node.source.sourceFontSize / node.source.sizeClass（followSourceSizes 用）。
  final double sourceFontSize;
  final String sizeClass;

  /// 原库 node.blockKind（annotationRole 用 type||blockKind）。
  final String blockKind;

  /// 原库 node.fit 诊断（repairNonBody 写 pass/stopReason/limiter/blocker）。
  String fitPass = '';
  String fitStopReason = '';
  bool fitLimiter = false;
  String fitBlocker = '';
  String fitLabel = '';

  /// blockFit 写入的 node.retainDense（retain-body.js:549）。
  bool retainDenseSmall = false;
  bool retainDenseHeavy = false;

  /// unify 后置位（原库 node.retainUnified）。
  bool retainUnified = false;

  /// growUnderfilled 成功放大时记录起始字号（原库 node.retainGrewFrom ??= current）。
  double? retainGrewFrom;

  /// inheritShort 命中后置位（原库 node.retainShortInherited）。
  bool retainShortInherited = false;

  double get layoutControlFontSize =>
      (styleFontSize != null && styleFontSize! > 0)
      ? styleFontSize!
      : (baseFont > 0 ? baseFont : 8.0);

  /// document.js:42-46：equationDense → 1.04；否则 style.lineRatio ?? cssLineRatio(node)
  /// （cssLineRatio 的 ref_text 1.06 / caption 1.2 / 其他 1.12 由适配层写进 baseLineRatio）。
  double get effectiveLineRatio =>
      equationDense ? 1.04 : (styleLineRatio ?? baseLineRatio);
}

/// 原库 isBodyNode：stream && styleKind=='body_text' && flowKind=='text'。
bool retainIsBodyNode(RetainBodyNode n) =>
    n.kind == 'stream' && n.styleKind == 'body_text' && n.flowKind == 'text';

/// 原库 isNonBodyText：
/// (stream && !isBodyNode && !toc) || (block && type!='title' && layoutKind!='formula' && content && paragraphs && !opaque)
bool retainIsNonBodyText(RetainBodyNode n) {
  if (n.kind == 'stream') return !retainIsBodyNode(n) && !n.toc;
  if (n.kind == 'block') {
    return n.type != 'title' &&
        n.layoutKind != 'formula' &&
        n.hasContent &&
        !n.opaque;
  }
  return false;
}

/// 原库 factsOf 的 tokenCount 统计：math run 记 1 个 token 进 formulas；
/// text run 用 /[一-鿿]|[A-Za-z0-9]+(?:[-'][A-Za-z0-9]+)*|\s+|[^\s]/g 计数。
({int tokenCount, List<String> formulas}) retainBodyTokenCount(
  RetainBodyNode node,
) {
  final List<String> formulas = <String>[];
  var tokenCount = 0;
  final RegExp re = RegExp(
    r"[\u4e00-\u9fff]|[A-Za-z0-9]+(?:[-'][A-Za-z0-9]+)*|\s+|[^\s]",
  );
  for (final RetainParagraphContent p in node.paragraphs) {
    for (final RetainTextRun r in p.runs) {
      if (r.type == 'math') {
        formulas.add(r.tex);
        tokenCount += 1;
      } else if (r.type == 'text') {
        tokenCount += re.allMatches(r.text).length;
      }
    }
  }
  return (tokenCount: tokenCount, formulas: formulas);
}

class RetainBodyFacts {
  const RetainBodyFacts({
    required this.box,
    required this.width,
    required this.height,
    required this.sourceLines,
    required this.sourcePitch,
    required this.seed,
    required this.formulaDiscount,
  });
  final RetainRect box;
  final double width;
  final double height;
  final double sourceLines;
  final double sourcePitch;
  final double seed;
  final double formulaDiscount;
}

/// retain-body.js:158-195 factsOf（宿主提供 box）。
RetainBodyFacts retainBodyFactsOf(RetainBodyNode node, RetainRect box) {
  final ({int tokenCount, List<String> formulas}) tf = retainBodyTokenCount(
    node,
  );
  final double itemLines = node.sourceItems.length > 1
      ? node.sourceItems.fold<double>(
          0,
          (double s, RetainSourceItem e) => s + e.originalLineCount,
        )
      : (node.sourceItems.isNotEmpty
            ? node.sourceItems.first.originalLineCount.toDouble()
            : 0.0);
  final double rawLines = itemLines > 0
      ? itemLines
      : (node.sourceLineCount > 0
            ? node.sourceLineCount.toDouble()
            : node.originalLinesSeedLines.toDouble());
  final double sourceLines = rawLines > 0 ? rawLines : 0;
  final double height = box.bottom - box.top;
  final double seed = node.baseFont > 0 ? node.baseFont : 8.0;
  double givenPitch = node.sourceLinePitch;
  if (!(givenPitch > 0) && node.sourceItems.isNotEmpty) {
    givenPitch = node.sourceItems.first.sourceLinePitch;
  }
  final double sourcePitch = retainDeriveSourcePitch(
    height: height,
    seed: seed,
    sourceLines: sourceLines,
    given: givenPitch,
  );
  return RetainBodyFacts(
    box: box,
    width: box.right - box.left,
    height: height,
    sourceLines: sourceLines,
    sourcePitch: sourcePitch,
    seed: seed,
    formulaDiscount: formulaEstimateDiscount(tf.tokenCount, tf.formulas),
  );
}

/// 宿主注入接口（不依赖阅读器/真实 plan；后续由真实 plan 适配实现）。
abstract class RetainBodyHost {
  /// 当前几何（含 style.width 等改后的结果；applyStyle 后必须刷新）。
  RetainNodeGeometry geometryOf(RetainBodyNode node);

  /// 写 style + 重新 layout（geometryOf 立刻反映新值）。
  void applyStyle(RetainBodyNode node, double fontSize, double lineRatio);

  /// (!requireBand || bandFits(node)) && collision([node], COLLIDE) == null
  /// CO… = {includeGroupPeers:true, avoidPageOverflow:true, checkAllTextForCollisions:true}，
  /// barrierPool = 整页所有节点。
  bool passes(RetainBodyNode node);

  /// 临时改 style 测再还原。
  bool passesAt(RetainBodyNode node, double fontSize, double lineRatio);

  RetainTextBandMetrics measureTextBandOf(RetainBodyNode node);

  /// 原库 run.fitOptions.retainBandFit（默认 false）。
  bool get requireBand;

  /// 原库 ctx.measurer.metrics.capHeight（缺省 .729）。
  double get capHeight;

  /// run.scopedNodes 的全量节点（顺序稳定）。
  List<RetainBodyNode> allNodes();

  /// 该页全部节点（body/nonbody/title block/opaque/公式等），顺序稳定。
  List<RetainBodyNode> pageNodesOf(RetainBodyNode node);

  /// 页尺寸（pt）：widen/shortRegion 用 width；retainScheduleFaithful 用 width*height。
  ({double width, double height}) pageSizeOf(RetainBodyNode node);

  /// 原库 measurer.naturalWidth(prepared, {fontSize})：title 且有 bold measurer 时用 bold。
  /// 返回未换行的自然宽（pt）。
  double naturalWidth(RetainBodyNode node, double fontSize);

  /// style.width = round3(width) 并 relayout。
  void setStyleWidth(RetainBodyNode node, double width);

  /// 直接改 node 字段（retainInkFloor/retainLift/styleLineRatio…）后刷新几何。
  void invalidate(RetainBodyNode node);

  /// 单节点 collision（COLLIDE：整页 barrierPool、includeGroupPeers/avoidPageOverflow/checkAllTextForCollisions）。
  RetainCollisionHit? collisionOf(RetainBodyNode node);

  /// 节点的 renderedContentRects（text + visual，空才 [box]）。
  List<RetainRect> renderedRectsOf(RetainBodyNode node);

  /// 按 id 找页内节点（collision blocker 用）。
  RetainBodyNode? nodeById(String id);

  /// 任意文本在 fontSize 下的自然宽（无换行；fm.shape 求和 * fontSize）。
  double naturalWidthOf(String text, double fontSize);
}

/// followSourceSizes 返回值（retain-body.js:633）：{source, target, scale, nodes}。
class RetainAnnotationFollow {
  const RetainAnnotationFollow({
    required this.source,
    required this.target,
    required this.scale,
    required this.nodes,
  });
  final double source;
  final double target;
  final double scale;
  final int nodes;
}

/// 一个正文块的 decide（schedule 的结果）：font / leadingEm。
class RetainScheduleDecision {
  const RetainScheduleDecision(
    this.font,
    this.leadingEm, {
    this.why = '',
    this.isDenseBlock = false,
    this.layoutDensity = 0,
    this.lengthDensity = 0,
    this.demand = 0,
    this.denseSmall = false,
    this.heavyDenseSmall = false,
    this.seedAdjusted = 0,
  });
  final double font;
  final double leadingEm;
  final String why;
  final bool isDenseBlock;
  final double layoutDensity;
  final double lengthDensity;
  final double demand;
  final bool denseSmall;
  final bool heavyDenseSmall;
  final double seedAdjusted;
}

/// retain-body.js 的 pass 主体（R2b 第一批：prepare；scheduleNonBody/fitBody 后续）。
/// facts Map 是 pass 私有（原库闭包局部），在 widen/blend 后 facts.clear()。
class RetainBodyPass {
  RetainBodyPass(
    this.host, {
    this.retainWiden = true,
    this.retainRegionExpansion = true,
    Map<String, double>? retainWidenPolicy,
    this.retainFaithfulSchedule = true,
    this.bodySourceTextFont = 0,
    this.onWiden,
    this.onTrace,
  }) : widenParams = RetainWidenParams.defaults.resolve(
         retainWidenPolicy ?? const <String, double>{},
       );

  final RetainBodyHost host;
  final bool retainWiden;
  final bool retainRegionExpansion;
  final RetainWidenParams widenParams;
  final bool retainFaithfulSchedule;

  /// fitOptions.bodySourceTextFont（源 PDF 正文实测字号；0 = 未测）。
  final double bodySourceTextFont;

  /// fitOptions.retainPushLowerFirstLine !== false。
  bool pushLowerFirst = true;

  /// fitOptions.retainLeadingFirstRepair !== false。
  bool leadingFirstRepair = true;

  /// fitOptions.retainFill !== false（默认 true）。
  bool retainFill = true;

  /// fitOptions.retainFillPolicy overrides。
  Map<String, double>? retainFillPolicy;

  /// fitOptions.onFillPlan({params, baseRatio, book, pages})。
  void Function(Map<String, Object?> plan)? onFillPlan;

  late final RetainFillParams fillParams = RetainFillParams.defaults.resolve(
    retainFillPolicy ?? const <String, double>{},
  );

  /// fitOptions.onWiden(widened)：整批一次回调（原库 run.fitOptions.onWiden(widened)）。
  final void Function(List<Map<String, Object?>> widened)? onWiden;

  /// fitOptions.retainTrace(id, stage, data)。
  final void Function(String id, String stage, Map<String, Object?> data)?
  onTrace;

  final Map<String, RetainBodyFacts> _facts = <String, RetainBodyFacts>{};
  final Map<String, RetainScheduleDecision> nonBodyDecisions =
      <String, RetainScheduleDecision>{};

  /// unifyAnnotations 结果：text / caption / footnote → follow 结果。
  final Map<String, RetainAnnotationFollow> annotationFollow =
      <String, RetainAnnotationFollow>{};

  double get _capHeight => host.capHeight;

  double get effectiveCapHeight => _capHeight;

  double leadingOf(RetainBodyNode node) =>
      math.max(0.0, node.effectiveLineRatio - _capHeight);

  double ratioFor(double leadingEm) =>
      retainRatioFor(leadingEm, capHeight: _capHeight);

  /// factsOf（缓存；box 取首次 factsOf 时的 geometryOf，widen 后 _facts.clear()）。
  RetainBodyFacts factsOf(RetainBodyNode node) {
    final RetainBodyFacts? hit = _facts[node.id];
    if (hit != null) return hit;
    final RetainBodyFacts f = retainBodyFactsOf(
      node,
      host.geometryOf(node).box,
    );
    _facts[node.id] = f;
    return f;
  }

  /// 供 smoothing 使用的公开 setStyle（round2/round3 + host.applyStyle）。
  void setStyleRaw(RetainBodyNode node, double fontSize, double lineRatio) {
    _setStyle(node, fontSize, lineRatio);
  }

  void _setStyle(RetainBodyNode node, double fontSize, double lineRatio) {
    final double f = (fontSize * 100).roundToDouble() / 100;
    final double r = (lineRatio * 1000).roundToDouble() / 1000;
    node.styleFontSize = f;
    node.styleLineRatio = r;
    host.applyStyle(node, f, r);
  }

  /// trace 包装（retain-body.js:89-90）：每个事件带 font=layoutControlFontSize、ratio=effectiveLineRatio。
  void _trace(RetainBodyNode node, String stage, Map<String, Object?> data) {
    onTrace?.call(node.id, stage, <String, Object?>{
      'font': node.layoutControlFontSize,
      'ratio': node.effectiveLineRatio,
      ...data,
    });
  }

  double _firstInkTop(RetainBodyNode node) {
    final List<RetainRect> text = host.geometryOf(node).text;
    if (text.isEmpty) return 0;
    return text.map((RetainRect r) => r.top).reduce(math.min);
  }

  /// measuredNudge（:417-425，诊断）：after 值 → 临时清 floor/lift → 读 natural → 恢复 → 返回 after-natural。
  double measuredNudge(RetainBodyNode node, String field) {
    final double? before = field == 'retainInkFloor'
        ? node.retainInkFloor
        : node.retainLift;
    final double after = _firstInkTop(node);
    if (field == 'retainInkFloor') {
      node.retainInkFloor = null;
    } else {
      node.retainLift = null;
    }
    host.invalidate(node);
    final double natural = _firstInkTop(node);
    if (field == 'retainInkFloor') {
      node.retainInkFloor = before;
    } else {
      node.retainLift = before;
    }
    host.invalidate(node);
    return after - natural;
  }

  /// readingOrder：按 page → box.top → box.left 稳定排序。
  List<RetainBodyNode> readingOrder(Iterable<RetainBodyNode> nodes) {
    final List<RetainBodyNode> list = nodes.toList();
    final Map<String, int> idx = <String, int>{
      for (var i = 0; i < list.length; i++) list[i].id: i,
    };
    list.sort((RetainBodyNode a, RetainBodyNode b) {
      final int p = a.page.compareTo(b.page);
      if (p != 0) return p;
      final RetainRect ba = host.geometryOf(a).box;
      final RetainRect bb = host.geometryOf(b).box;
      final int t = ba.top.compareTo(bb.top);
      if (t != 0) return t;
      final int l = ba.left.compareTo(bb.left);
      if (l != 0) return l;
      return idx[a.id]!.compareTo(idx[b.id]!);
    });
    return list;
  }

  /// widenShortLines（retain-body.js:767-804）：单行块译文一行放不下时，按 widen-policy
  /// 在不越过同栏右缘/旁侧障碍/页右缘的前提下向右加宽，只写 style.width 并 relayout。
  List<Map<String, Object?>> widenShortLines(List<RetainBodyNode> textNodes) {
    final List<Map<String, Object?>> widened = <Map<String, Object?>>[];
    final Map<int, List<RetainBodyNode>> byPage = <int, List<RetainBodyNode>>{};
    for (final RetainBodyNode n in textNodes) {
      (byPage[n.page] ??= <RetainBodyNode>[]).add(n);
    }
    for (final MapEntry<int, List<RetainBodyNode>> e in byPage.entries) {
      final List<RetainBodyNode> nodes = e.value;
      final List<RetainRect> textBoxes = <RetainRect>[
        for (final RetainBodyNode n in nodes) host.geometryOf(n).box,
      ];
      final List<RetainBodyNode> pageNodes = host.pageNodesOf(nodes.first);
      final List<RetainRect> allBoxes = <RetainRect>[
        for (final RetainBodyNode n in pageNodes) host.geometryOf(n).box,
      ];
      for (var index = 0; index < nodes.length; index++) {
        final RetainBodyNode node = nodes[index];
        final RetainRect box0 = host.geometryOf(node).box;
        final double fs = node.layoutControlFontSize;
        final bool single =
            node.originalLines == 'single' ||
            (node.originalLines == null && box0.bottom - box0.top < 1.6 * fs);
        if (!single || node.toc || node.styleAlign == 'center') continue;
        if (node.paragraphs.length != 1 || !node.paragraphs.first.prepared)
          continue;
        final double padding = node.kind == 'stream'
            ? 2.0 + 4.0
            : 0.0; // STREAM_PADDING_LEFT/RIGHT
        final RetainParagraphContent para = node.paragraphs.first;
        final double indent = para.indentEm > 0
            ? para.indentEm * fs
            : para.indent;
        final double need = host.naturalWidth(node, fs) + indent + padding;
        final RetainRect box = textBoxes[index];
        final double? right = widenedRight(
          box: box,
          need: need,
          neighbours: <RetainRect>[
            for (var i = 0; i < textBoxes.length; i++)
              if (i != index) textBoxes[i],
          ],
          others: <RetainRect>[
            for (var i = 0; i < pageNodes.length; i++)
              if (pageNodes[i].id != node.id) allBoxes[i],
          ],
          pageWidth: host.pageSizeOf(node).width,
          params: widenParams,
        );
        if (right == null) continue;
        final double newWidth =
            ((right - box.left) * 1000).roundToDouble() / 1000;
        node.styleWidth = newWidth;
        host.setStyleWidth(node, newWidth);
        final double needRight = box.left + need;
        widened.add(<String, Object?>{
          'id': node.id,
          'page': node.page,
          'from': box.right,
          'to': right,
          'need': (needRight * 1000).roundToDouble() / 1000,
        });
        node.retainWidenedFrom = box.right;
        node.retainWidenedTo = right;
        node.retainWidenedNeed = needRight;
        onTrace?.call(node.id, 'widen', <String, Object?>{
          'from': box.right,
          'to': right,
          'need': needRight,
        });
      }
    }
    _facts.clear();
    if (widened.isNotEmpty) onWiden?.call(widened);
    return widened;
  }

  /// expandShortRegions（retain-body.js:742-764）：retainWiden:false 时的旧规则。
  void expandShortRegions(
    List<RetainBodyNode> bodyNodes,
    List<RetainBodyNode> nonBodyNodes,
  ) {
    final Set<String> bodyIds = <String>{
      for (final RetainBodyNode n in bodyNodes) n.id,
    };
    final Map<int, List<RetainBodyNode>> byPage = <int, List<RetainBodyNode>>{};
    final List<RetainBodyNode> regionText = <RetainBodyNode>[
      for (final RetainBodyNode n in nonBodyNodes)
        if (n.kind == 'stream' || n.type == 'text') n,
    ];
    for (final RetainBodyNode n in <RetainBodyNode>[
      ...bodyNodes,
      ...regionText,
    ]) {
      (byPage[n.page] ??= <RetainBodyNode>[]).add(n);
    }
    for (final MapEntry<int, List<RetainBodyNode>> e in byPage.entries) {
      final List<RetainBodyNode> ordered = readingOrder(e.value);
      final List<ShortRegionItem> items = <ShortRegionItem>[
        for (final RetainBodyNode n in ordered)
          ShortRegionItem(
            id: n.id,
            anchor: bodyIds.contains(n.id),
            box: host.geometryOf(n).box,
          ),
      ];
      final double pageW = host.pageSizeOf(ordered.first).width;
      final Map<String, double> result = shortRegionExpansion(items, pageW);
      for (final RetainBodyNode n in ordered) {
        final double? right = result[n.id];
        if (right == null) continue;
        final RetainRect box = host.geometryOf(n).box;
        final double w = ((right - box.left) * 1000).roundToDouble() / 1000;
        n.styleWidth = w;
        n.retainRegionWidenedFrom = box.right;
        n.retainRegionWidenedTo = right;
        host.setStyleWidth(n, w);
        onTrace?.call(n.id, 'region-expand', <String, Object?>{
          'from': box.right,
          'to': right,
        });
      }
    }
    _facts.clear();
  }

  /// blendBodySeeds（retain-body.js:685-701）：按页 pageFont=percentile(seeds,.42)、
  /// pagePitch=percentile(pitches,.42)，local blockScale=clamp(pitch/pagePitch,.97,1.03)，
  /// baseFont = round2(clamp(pageFont*scale*.86 + local*.14, 8.4, 14.2))。
  void blendBodySeeds(List<RetainBodyNode> bodyNodes) {
    final Map<int, List<RetainBodyNode>> byPage = <int, List<RetainBodyNode>>{};
    for (final RetainBodyNode n in bodyNodes) {
      (byPage[n.page] ??= <RetainBodyNode>[]).add(n);
    }
    for (final List<RetainBodyNode> group in byPage.values) {
      final List<double> seeds = <double>[
        for (final RetainBodyNode n in group) n.baseFont > 0 ? n.baseFont : 0,
      ];
      final List<double> pitches = <double>[
        for (final RetainBodyNode n in group) factsOf(n).sourcePitch,
      ];
      final double pageFont = percentile(seeds, RetainC.pageBaselinePercentile);
      final double pagePitch = percentile(
        pitches,
        RetainC.pageBaselinePercentile,
      );
      if (!(pageFont > 0)) continue;
      for (var i = 0; i < group.length; i++) {
        final RetainBodyNode node = group[i];
        final double local = seeds[i] > 0 ? seeds[i] : pageFont;
        final double pitch = pitches[i];
        final double blockScale = pagePitch > 0 && pitch > 0
            ? math.min(
                RetainC.localBlockScaleMax,
                math.max(RetainC.localBlockScaleMin, pitch / pagePitch),
              )
            : 1.0;
        final double blended =
            pageFont * blockScale * RetainC.bodyPageBlendBase +
            local * (1 - RetainC.bodyPageBlendBase);
        node.baseFont =
            (math.min(
                      RetainC.maxLocalFontSizePt,
                      math.max(RetainC.minFontSizePt, blended),
                    ) *
                    100)
                .roundToDouble() /
            100;
      }
    }
    _facts.clear();
  }

  /// seedLeading（retain-body.js:703-721）：body 用 bodyLeadingEm，setStyle(seed, ratio)；
  /// nonBody 用 nonBodyLeadingEm，只写 baseLineRatio/styleLineRatio（随后 scheduleNonBody 统一 setStyle）。
  void seedLeading(
    List<RetainBodyNode> bodyNodes,
    List<RetainBodyNode> nonBodyNodes,
  ) {
    for (final RetainBodyNode node in bodyNodes) {
      final RetainBodyFacts fact = factsOf(node);
      final double leadingEm = bodyLeadingEm(
        fontSize: fact.seed,
        sourcePitch: fact.sourcePitch,
      );
      node.retainLeadingEm = leadingEm;
      node.baseLineRatio = ratioFor(leadingEm);
      _setStyle(node, fact.seed, node.baseLineRatio);
    }
    for (final RetainBodyNode node in nonBodyNodes) {
      final RetainBodyFacts fact = factsOf(node);
      final double leadingEm = nonBodyLeadingEm(
        fontSize: fact.seed,
        sourcePitch: fact.sourcePitch,
      );
      node.baseLineRatio = ratioFor(leadingEm);
      node.styleLineRatio = node.baseLineRatio;
      host.invalidate(node);
    }
  }

  /// topGaps（retain-body.js:723-740）：首行上方 3pt 内最近元素 → retainInkFloor=INK_CLEARANCE-gap。
  void topGaps(List<RetainBodyNode> textNodes) {
    for (final RetainBodyNode node in textNodes) {
      final RetainRect own = host.geometryOf(node).box;
      double gap = double.infinity;
      for (final RetainBodyNode other in host.pageNodesOf(node)) {
        if (other.id == node.id) continue;
        final RetainRect box = host.geometryOf(other).box;
        final double overlapX =
            math.min(own.right, box.right) - math.max(own.left, box.left);
        if (overlapX < 1 || !(box.top < own.top)) continue;
        gap = math.min(gap, own.top - box.bottom);
      }
      if (gap < 3) {
        node.retainInkFloor = kRetainInkClearance - gap;
        host.invalidate(node);
      }
    }
  }

  /// lineCount（retain-body.js:195-198）：max(1, geometry.lines.length)。
  int lineCount(RetainBodyNode node) =>
      math.max(1, host.geometryOf(node).lines.length);

  /// density（:200-216）：当前/试探 style 下的 estimatedDensity（行数用真实 layout）。
  double density(RetainBodyNode node, double fontSize, double leadingEm) {
    final RetainBodyFacts fact = factsOf(node);
    int lines;
    if (fontSize == node.layoutControlFontSize &&
        (ratioFor(leadingEm) - node.effectiveLineRatio).abs() < 1e-6) {
      lines = lineCount(node);
    } else {
      final double savedF = node.styleFontSize ?? 0;
      final double savedR = node.styleLineRatio ?? 0;
      final bool hadF = node.styleFontSize != null;
      final bool hadR = node.styleLineRatio != null;
      _setStyle(node, fontSize, ratioFor(leadingEm));
      lines = lineCount(node);
      node.styleFontSize = hadF ? savedF : null;
      node.styleLineRatio = hadR ? savedR : null;
      host.invalidate(node);
    }
    return estimatedDensity(
      lines: lines.toDouble(),
      fontSize: fontSize,
      leadingEm: leadingEm,
      boxHeight: fact.height,
      formulaDiscount: fact.formulaDiscount,
    );
  }

  /// retainSchedule（:272-299）：非 faithful 的旧 schedule（density 0.96/0.98 门 + emergency）。
  RetainScheduleDecision retainSchedule(RetainBodyNode node, double pageBody) {
    final RetainBodyFacts fact = factsOf(node);
    double font = fact.seed;
    if (pageBody > 0) {
      font = (math.max(font, pageBody - 0.12) * 100).roundToDouble() / 100;
    }
    final double leadingEm = leadingOf(node);
    if (density(node, font, leadingEm) <= 0.96) {
      return RetainScheduleDecision(font, leadingEm);
    }
    final bool dense =
        density(node, font, leadingEm) >= RetainC.bodyFontUnifyGrowDensityLimit;
    final double minFont = math.max(
      dense ? 8.45 : 8.75,
      pageBody > 0 ? pageBody - 0.18 : 0,
    );
    double best = font;
    for (var step = 1; step <= (dense ? 2 : 1); step++) {
      final double candidate =
          (math.max(minFont, font - step * 0.12) * 100).roundToDouble() / 100;
      if (density(node, candidate, leadingEm) <= 0.98) {
        return RetainScheduleDecision(candidate, leadingEm);
      }
      best = candidate;
    }
    final double emergencyLeading =
        (math.max(dense ? 0.54 : 0.56, leadingEm - 0.01) * 100)
            .roundToDouble() /
        100;
    final double emergencyMin = math.max(
      dense ? 7.8 : 8.2,
      pageBody > 0 ? pageBody - 0.7 : 0,
    );
    final int maxStep = dense ? 7 : 4;
    for (var step = 1; step < (dense ? 8 : 5); step++) {
      final double candidate =
          (math.max(emergencyMin, best - step * 0.14) * 100).roundToDouble() /
          100;
      if (density(node, candidate, emergencyLeading) <= 0.98) {
        return RetainScheduleDecision(candidate, emergencyLeading);
      }
      if (step == maxStep)
        return RetainScheduleDecision(candidate, emergencyLeading);
    }
    return RetainScheduleDecision(best, emergencyLeading);
  }

  /// retainScheduleFaithful（:302-328）：retain-pdf 自己的 block fit
  /// （fitTranslatedBlockMetrics + body seed 调整）。isBody=false 给非正文用。
  RetainScheduleDecision retainScheduleFaithful(
    RetainBodyNode node,
    double pageBody, {
    bool isBody = true,
  }) {
    final RetainBodyFacts fact = factsOf(node);
    final List<RetainSourceItem> items = node.sourceItems.isNotEmpty
        ? node.sourceItems
        : <RetainSourceItem>[
            RetainSourceItem(
              id: node.id,
              text: node.sourceText,
              translatedText: node.translatedText,
            ),
          ];
    final String sourceText = items
        .map((RetainSourceItem it) => it.text)
        .join(' ');
    final String translatedText = items
        .map((RetainSourceItem it) => it.translatedText)
        .join('');
    final double leadingEm = leadingOf(node);
    final double seed = fact.seed;
    final ({double width, double height}) pageSize = host.pageSizeOf(node);
    final double pageArea = math.max(1, pageSize.width * pageSize.height);
    final double pageBoxAreaRatio = fact.width * fact.height / pageArea;
    final double seedStep = math.max(seed * 1.02, seed * (1 + leadingEm));
    final double layoutDensity = layoutDensityRatio(
      width: fact.width,
      height: fact.height,
      text: translatedText,
      fontSize: seed,
      lineStep: seedStep,
    );
    final double densityRatio = translationDensityRatio(
      sourceText,
      translatedText,
    );
    final bool denseSmall = denseSmallBox(
      densityRatio: densityRatio,
      layoutDensity: layoutDensity,
      pageBoxAreaRatio: pageBoxAreaRatio,
    );
    final bool heavyDenseSmall = heavyDenseSmallBox(
      densityRatio: densityRatio,
      layoutDensity: layoutDensity,
      pageBoxAreaRatio: pageBoxAreaRatio,
    );
    double font = seed;
    if (isBody && pageBody > 0) {
      final double down = heavyDenseSmall ? 0.34 : (denseSmall ? 0.2 : 0.06);
      final double up = denseSmall ? 0.18 : 0.24;
      font =
          (math.min(math.max(font, pageBody - down), pageBody + up) * 100)
              .roundToDouble() /
          100;
      if (denseSmall) font = math.min(font, heavyDenseSmall ? 10.2 : 10.35);
    }
    final RetainBlockFitMetrics decided = fitTranslatedBlockMetrics(
      isBody: isBody,
      fontSize: font,
      leadingEm: leadingEm,
      pageBodyFont: isBody ? pageBody : 0,
      width: fact.width,
      height: fact.height,
      visualLines: math.max(1, fact.sourceLines),
      sourceText: sourceText,
      translatedText: translatedText,
      denseSmall: denseSmall,
      heavyDenseSmall: heavyDenseSmall,
    );
    return RetainScheduleDecision(
      decided.font,
      decided.leadingEm,
      why: decided.why,
      isDenseBlock: decided.isDenseBlock,
      layoutDensity: decided.layoutDensity,
      lengthDensity: decided.lengthDensity,
      demand: decided.demand,
      denseSmall: denseSmall,
      heavyDenseSmall: heavyDenseSmall,
      seedAdjusted: font,
    );
  }

  /// scheduleNonBody（:568-579）：readingOrder(非正文)；faithful 用 retainScheduleFaithful(node,0,false)，
  /// 否则 {font: fact.seed, leadingEm: leadingOf(node)}；setStyle(font, ratioFor(leadingEm))；
  /// 记录 nonBodyDecisions[id]；标 retainUnsettled=true。
  void scheduleNonBody() {
    final List<RetainBodyNode> nodes = readingOrder(
      host.allNodes().where(retainIsNonBodyText),
    );
    for (final RetainBodyNode node in nodes) {
      final RetainBodyFacts fact = factsOf(node);
      final RetainScheduleDecision decided = retainFaithfulSchedule
          ? retainScheduleFaithful(node, 0, isBody: false)
          : RetainScheduleDecision(fact.seed, leadingOf(node));
      _setStyle(node, decided.font, ratioFor(decided.leadingEm));
      nonBodyDecisions[node.id] = decided;
      node.retainUnsettled = true;
    }
  }

  /// annotationRole（retain-body.js:585-590）：type||blockKind 小写，/footnote/→footnote，
  /// /caption/→caption，否则 ''。
  String annotationRole(RetainBodyNode node) {
    final String type = (node.type.isNotEmpty ? node.type : node.blockKind)
        .toLowerCase();
    if (type.contains('footnote')) return 'footnote';
    if (type.contains('caption')) return 'caption';
    return '';
  }

  /// followSourceSizes（:609-634）：按源字号比例（scale=clamp(bodyFont/bodySource,.8,1.4)）跟随
  /// body 字号；SAME_AS_BODY_PT(.1) 内视为 body 字号；captions/footnotes wholeRole 时未测到的取角色中位。
  RetainAnnotationFollow? followSourceSizes(
    List<RetainBodyNode> nodes,
    double bodyFont, {
    required bool wholeRole,
    double bodyLeadingEm = 0,
  }) {
    final double bodySource = bodySourceTextFont;
    if (!(bodySource > 0) || !(bodyFont > 0)) return null;
    final List<double> sources = <double>[
      for (final RetainBodyNode n in nodes)
        n.sourceFontSize > 0 ? n.sourceFontSize : 0,
    ];
    final List<double> measured = sources.where((double s) => s > 0).toList();
    if (measured.isEmpty) return null;
    if (wholeRole && measured.length < nodes.length / 2) return null;
    final double roleSource = retainMedian(measured);
    final double scale = math.min(
      kRetainFollowScaleMax,
      math.max(kRetainFollowScaleMin, bodyFont / bodySource),
    );
    double sized(double source) =>
        (source - bodySource).abs() <= kRetainSameAsBodyPt
        ? bodyFont
        : (source * scale * 100).roundToDouble() / 100;
    var followed = 0;
    for (var i = 0; i < nodes.length; i++) {
      final RetainBodyNode node = nodes[i];
      final double source = sources[i] > 0
          ? sources[i]
          : (wholeRole ? roleSource : 0);
      if (!(source > 0)) continue;
      final bool bodyLeading = node.sizeClass.isNotEmpty && bodyLeadingEm > 0;
      node.styleFontSize = sized(source);
      node.styleLineRatio = bodyLeading
          ? ratioFor(bodyLeadingEm)
          : node.effectiveLineRatio;
      host.applyStyle(node, node.styleFontSize!, node.styleLineRatio!);
      final RetainScheduleDecision? decided = nonBodyDecisions[node.id];
      if (decided != null) {
        final RetainScheduleDecision next = RetainScheduleDecision(
          node.layoutControlFontSize,
          bodyLeading ? bodyLeadingEm : decided.leadingEm,
          why: decided.why,
          isDenseBlock: decided.isDenseBlock,
          layoutDensity: decided.layoutDensity,
          lengthDensity: decided.lengthDensity,
          demand: decided.demand,
          denseSmall: decided.denseSmall,
          heavyDenseSmall: decided.heavyDenseSmall,
          seedAdjusted: decided.seedAdjusted,
        );
        nonBodyDecisions[node.id] = next;
      }
      followed += 1;
    }
    return RetainAnnotationFollow(
      source: roleSource,
      target: sized(roleSource),
      scale: (scale * 1000).roundToDouble() / 1000,
      nodes: followed,
    );
  }

  /// unifyAnnotations（:637-660）：先非标注文本 followSourceSizes（wholeRole:false）；
  /// caption/footnote 先 followSourceSizes（wholeRole:true），否则 annotationTarget +
  /// annotationUnifiedFont（≥2 个）再 annotationCappedFont 逐个；并回写 nonBodyDecisions.font。
  void unifyAnnotations() {
    final List<RetainBodyNode> bodyNodes = <RetainBodyNode>[
      for (final RetainBodyNode n in host.allNodes())
        if (retainIsBodyNode(n)) n,
    ];
    final List<double> bodyFonts = <double>[
      for (final RetainBodyNode n in bodyNodes) n.layoutControlFontSize,
    ]..sort();
    final double bodyFontCap = bodyFonts.isNotEmpty
        ? bodyFonts[(bodyFonts.length - 1) >> 1]
        : 0;
    final double bodyLeadingEm = retainMedian(
      bodyNodes.map((RetainBodyNode n) => leadingOf(n)),
    );
    final List<RetainBodyNode> nonBodyOrdered = <RetainBodyNode>[
      for (final String id in nonBodyDecisions.keys)
        if (host.allNodes().any((RetainBodyNode n) => n.id == id))
          host.allNodes().firstWhere((RetainBodyNode n) => n.id == id),
    ];
    final List<RetainBodyNode> text = <RetainBodyNode>[
      for (final RetainBodyNode n in nonBodyOrdered)
        if (annotationRole(n) == '') n,
    ];
    final RetainAnnotationFollow? textFollow = followSourceSizes(
      text,
      bodyFontCap,
      wholeRole: false,
      bodyLeadingEm: bodyLeadingEm,
    );
    if (textFollow != null) annotationFollow['text'] = textFollow;
    for (final String role in const <String>['caption', 'footnote']) {
      final List<RetainBodyNode> nodes = <RetainBodyNode>[
        for (final RetainBodyNode n in nonBodyOrdered)
          if (annotationRole(n) == role) n,
      ];
      final RetainAnnotationFollow? followed = followSourceSizes(
        nodes,
        bodyFontCap,
        wholeRole: true,
      );
      if (followed != null) {
        annotationFollow[role] = followed;
        continue;
      }
      if (nodes.length >= 2) {
        final double target = annotationTarget(
          <double>[
            for (final RetainBodyNode n in nodes) n.layoutControlFontSize,
          ],
          role,
          bodyFontCap,
        );
        for (final RetainBodyNode n in nodes) {
          final double unified = annotationUnifiedFont(
            n.layoutControlFontSize,
            target,
            role,
          );
          n.styleFontSize = unified;
          host.applyStyle(n, unified, n.effectiveLineRatio);
        }
      }
      for (final RetainBodyNode n in nodes) {
        final double capped = annotationCappedFont(
          n.layoutControlFontSize,
          role,
          bodyFontCap,
        );
        n.styleFontSize = capped;
        host.applyStyle(n, capped, n.effectiveLineRatio);
        final RetainScheduleDecision? decided = nonBodyDecisions[n.id];
        if (decided != null) {
          nonBodyDecisions[n.id] = RetainScheduleDecision(
            capped,
            decided.leadingEm,
            why: decided.why,
            isDenseBlock: decided.isDenseBlock,
            layoutDensity: decided.layoutDensity,
            lengthDensity: decided.lengthDensity,
            demand: decided.demand,
            denseSmall: decided.denseSmall,
            heavyDenseSmall: decided.heavyDenseSmall,
            seedAdjusted: decided.seedAdjusted,
          );
        }
      }
    }
  }

  // ── safety net（retain-body.js:349-541）：settle → pushLower → lift → leading-first → floor → yield → largestPassing ──

  /// settleFirstLine（:349-365）：首行 ink 撞上方 blocker 时把 retainInkFloor 顶到
  /// blocker ink 底 + INK_CLEARANCE（≤ ownH*0.4）。最多 3 轮。
  bool settleFirstLine(RetainBodyNode node) {
    var changed = false;
    for (var round = 0; round < 3; round++) {
      final RetainCollisionHit? hit = host.collisionOf(node);
      if (hit == null || hit.blockerId == null) break;
      final RetainBodyNode? blocker = host.nodeById(hit.blockerId!);
      if (blocker == null) break;
      final RetainRect own = host.geometryOf(node).box;
      final List<RetainRect> text = host.geometryOf(node).text;
      if (text.isEmpty) break;
      final double firstTop = text
          .map((RetainRect r) => r.top)
          .reduce(math.min);
      if (hit.rect.top > firstTop + 1e-6) break;
      if (!(host.geometryOf(blocker).box.top < own.top)) break;
      double? above;
      for (final RetainRect r in host.renderedRectsOf(blocker)) {
        final double ov =
            math.min(own.right, r.right) - math.max(own.left, r.left);
        if (ov > 0 && r.bottom > firstTop) {
          if (above == null || r.bottom > above) above = r.bottom;
        }
      }
      if (above == null) break;
      final double floor = above - own.top + kRetainInkClearance;
      final double ownH = own.bottom - own.top;
      final double prev = node.retainInkFloor ?? -1e9;
      if (floor > ownH * 0.4 || floor <= prev + 1e-6) break;
      node.retainInkFloor = floor;
      host.invalidate(node);
      changed = true;
    }
    return changed;
  }

  /// pushLowerFirstLine（:373-411）：把下方正文块的首行下推（写它的 retainInkFloor），
  /// pushBy ≤ 其字号 × NUDGE_MAX_EM(.5)、floor ≤ belowH*0.4；下推后若该块不过则回滚。最多 3 轮。
  bool pushLowerFirstLine(RetainBodyNode node) {
    var changed = false;
    for (var round = 0; round < 3; round++) {
      final RetainCollisionHit? hit = host.collisionOf(node);
      if (hit == null || hit.blockerId == null) break;
      final RetainBodyNode? lower = host.nodeById(hit.blockerId!);
      if (lower == null || lower.retainUnsettled) break;
      if (!(retainIsBodyNode(lower) || retainIsNonBodyText(lower))) break;
      final RetainRect own = host.geometryOf(node).box;
      final RetainRect below = host.geometryOf(lower).box;
      if (!(below.top > own.top)) break;
      final List<RetainRect> lowerRects = host.geometryOf(lower).text;
      if (lowerRects.isEmpty) break;
      final double lowerFirstTop = lowerRects
          .map((RetainRect r) => r.top)
          .reduce(math.min);
      if (hit.rect.bottom < lowerFirstTop - 1e-6) break;
      double? inkBottom;
      for (final RetainRect r in host.renderedRectsOf(node)) {
        final double ov =
            math.min(below.right, r.right) - math.max(below.left, r.left);
        if (ov > 0 && (inkBottom == null || r.bottom > inkBottom))
          inkBottom = r.bottom;
      }
      if (inkBottom == null) break;
      final double floor = inkBottom - below.top + kRetainInkClearance;
      final double? previous = lower.retainInkFloor;
      lower.retainInkFloor = null;
      host.invalidate(lower);
      final List<RetainRect> naturalRects = host.geometryOf(lower).text;
      if (naturalRects.isEmpty) {
        lower.retainInkFloor = previous;
        host.invalidate(lower);
        break;
      }
      final double naturalOffset =
          naturalRects.map((RetainRect r) => r.top).reduce(math.min) -
          below.top;
      final double pushBy = floor - naturalOffset;
      final double belowH = below.bottom - below.top;
      final bool ok =
          floor <= belowH * 0.4 &&
          pushBy <= lower.layoutControlFontSize * kRetainNudgeMaxEm &&
          floor > ((previous ?? -1e9) + 1e-6);
      if (!ok) {
        lower.retainInkFloor = previous;
        host.invalidate(lower);
        break;
      }
      lower.retainInkFloor = floor;
      host.invalidate(lower);
      if (!host.passes(lower)) {
        lower.retainInkFloor = previous;
        host.invalidate(lower);
        break;
      }
      _trace(node, 'push-lower', <String, Object?>{
        'lower': lower.id,
        'floor': floor,
        'pushBy': pushBy,
        'moved': measuredNudge(lower, 'retainInkFloor'),
        'cap': lower.layoutControlFontSize * kRetainNudgeMaxEm,
      });
      changed = true;
    }
    return changed;
  }

  /// liftIntoSpaceAbove（:431-466）：首行上方有空间时写 node.retainLift（≤ ownH*.4、≤字号*.5、
  /// 离上方最近 ink 留 INK_CLEARANCE）；已有 finite retainInkFloor 时不做。
  bool liftIntoSpaceAbove(RetainBodyNode node) {
    if (node.retainInkFloor != null && node.retainInkFloor!.isFinite)
      return false;
    final RetainCollisionHit? hit = host.collisionOf(node);
    if (hit == null || hit.blockerId == null) return false;
    final RetainBodyNode? blocker = host.nodeById(hit.blockerId!);
    if (blocker == null) return false;
    final RetainRect own = host.geometryOf(node).box;
    if (!(host.geometryOf(blocker).box.top > own.top)) return false;
    final List<RetainRect> text = host.geometryOf(node).text;
    if (text.isEmpty) return false;
    final double firstTop = text.map((RetainRect r) => r.top).reduce(math.min);
    // 原库 aboveBottom 初值 0（页面顶部/上方无 rect 时仍限制上抬）。
    double aboveBottom = 0.0;
    for (final RetainBodyNode other in host.pageNodesOf(node)) {
      if (other.id == node.id) continue;
      for (final RetainRect r in host.renderedRectsOf(other)) {
        final double ov =
            math.min(own.right, r.right) - math.max(own.left, r.left);
        if (ov > 0 && r.top < firstTop) {
          aboveBottom = math.max(aboveBottom, r.bottom);
        }
      }
    }
    final double ownH = own.bottom - own.top;
    final double fs = node.layoutControlFontSize;
    final double maxLift = math.min(
      math.min(ownH * 0.4, fs * kRetainNudgeMaxEm),
      firstTop - aboveBottom - kRetainInkClearance,
    );
    if (!(maxLift > 0.05)) return false;
    node.retainLift = maxLift;
    host.invalidate(node);
    if (!host.passes(node)) {
      node.retainLift = null;
      host.invalidate(node);
      return false;
    }
    // 已通过：8 次二分找最小可行 lift（round3）。
    double lo = 0, hi = maxLift;
    for (var i = 0; i < 8; i++) {
      final double mid = (lo + hi) / 2;
      node.retainLift = mid;
      host.invalidate(node);
      if (host.passes(node)) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    node.retainLift = (hi * 1000).roundToDouble() / 1000;
    host.invalidate(node);
    if (!host.passes(node)) {
      node.retainLift = maxLift;
      host.invalidate(node);
    }
    _trace(node, 'lift', <String, Object?>{
      'lift': node.retainLift,
      'maxLift': maxLift,
      'moved': -measuredNudge(node, 'retainLift'),
      'cap': node.layoutControlFontSize * kRetainNudgeMaxEm,
    });
    return true;
  }

  /// yieldFromAbove（:483-511）：让上方块先缩行距（每步 .01 到 minRatio），再缩字号
  /// （每步 .05 到 max(MIN_FONT, startFont*.85)，ratio=minRatio），直到本块在 MIN_FONT 下通过。
  bool yieldFromAbove(RetainBodyNode node, double repairRatio) {
    final double? savedF = node.styleFontSize;
    final double? savedR = node.styleLineRatio;
    _setStyle(node, kRetainMinFont, repairRatio);
    final RetainCollisionHit? hit = host.collisionOf(node);
    // 原库还原 raw saved（允许 null）后直接 relayout。
    node.styleFontSize = savedF;
    node.styleLineRatio = savedR;
    host.invalidate(node);
    if (hit == null || hit.blockerId == null) return false;
    final RetainBodyNode? above = host.nodeById(hit.blockerId!);
    if (above == null || above.retainUnsettled) return false;
    if (!(retainIsBodyNode(above) || retainIsNonBodyText(above))) return false;
    if (!(host.geometryOf(above).box.top < host.geometryOf(node).box.top))
      return false;
    final double startFont = above.layoutControlFontSize;
    final double startRatio = above.styleLineRatio ?? above.effectiveLineRatio;
    final double bodyMinLeading = retainIsBodyNode(above)
        ? RetainC.bodyLeadingMin
        : RetainC.nonBodyLeadingMin;
    final double minRatio = math.min(startRatio, ratioFor(bodyMinLeading));
    for (double r = startRatio - 0.01; r >= minRatio - 1e-9; r -= 0.01) {
      final double rr = math.max(minRatio, r);
      _setStyle(above, startFont, rr);
      if (host.passes(above) &&
          host.passesAt(node, kRetainMinFont, repairRatio)) {
        _trace(above, 'yield', <String, Object?>{
          'from': startFont,
          'fromRatio': startRatio,
          'to': startFont,
          'toRatio': rr,
          'for': node.id,
        });
        _trace(node, 'yielded', <String, Object?>{'by': above.id});
        return true;
      }
      if (rr <= minRatio + 1e-9) break;
    }
    final double lowest = math.max(
      kRetainMinFont,
      startFont * kRetainYieldMinScale,
    );
    for (
      double f = startFont - kRetainFontStep;
      f >= lowest - 1e-9;
      f -= kRetainFontStep
    ) {
      final double ff = math.max(lowest, f);
      _setStyle(above, ff, minRatio);
      if (host.passes(above) &&
          host.passesAt(node, kRetainMinFont, repairRatio)) {
        _trace(above, 'yield', <String, Object?>{
          'from': startFont,
          'fromRatio': startRatio,
          'to': ff,
          'toRatio': minRatio,
          'for': node.id,
        });
        _trace(node, 'yielded', <String, Object?>{'by': above.id});
        return true;
      }
      if (ff <= lowest + 1e-9) break;
    }
    _setStyle(above, startFont, startRatio);
    return false;
  }

  /// repairToPass（:516-541）：safety net 主入口。
  void repairToPass(
    RetainBodyNode node,
    double font,
    double ratio,
    double leadingEm,
    double minLeadingEm,
  ) {
    if (host.passes(node)) return;
    settleFirstLine(node);
    if (host.passes(node)) return;
    if (pushLowerFirst && pushLowerFirstLine(node) && host.passes(node)) return;
    if (pushLowerFirst && liftIntoSpaceAbove(node) && host.passes(node)) return;
    double repairRatio = ratio;
    if (leadingFirstRepair) {
      final double tight = ratioFor(math.min(leadingEm, minLeadingEm));
      if (tight < ratio - 1e-9 && host.passesAt(node, font, tight)) {
        final int steps = ((ratio - tight) / kRetainLeadingFillStep).round();
        int lo = 0, hi = steps;
        while (hi - lo > 1) {
          final int mid = (lo + hi) >> 1;
          if (host.passesAt(node, font, tight + mid * kRetainLeadingFillStep)) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        final double repaired = tight + lo * kRetainLeadingFillStep;
        _setStyle(node, font, repaired);
        _trace(node, 'leading-repair', <String, Object?>{
          'from': ratio,
          'to': repaired,
        });
        return;
      }
      repairRatio = math.min(ratio, tight);
    }
    bool floorOk = host.passesAt(node, kRetainMinFont, repairRatio);
    if (!floorOk && yieldFromAbove(node, repairRatio)) floorOk = true;
    final double best = floorOk
        ? retainLargestPassing(
            kRetainMinFont,
            font,
            kRetainFontStep,
            (double v) => host.passesAt(node, v, repairRatio),
          )
        : kRetainMinFont;
    _setStyle(node, font, ratio);
    final RetainCollisionHit? decidedHit = host.collisionOf(node);
    _setStyle(node, best, repairRatio);
    _trace(node, 'safety-shrink', <String, Object?>{
      'from': font,
      'to': best,
      'floorOk': floorOk,
      'inkFloor': node.retainInkFloor,
      'blockerAtDecided': decidedHit?.blockerName ?? '',
    });
    if (!floorOk) node.fitLabel = 'RETAIN block fit at floor';
  }

  /// repairNonBody（:662-670）：unifyAnnotations → 清 retainUnsettled → 按插入序 repairToPass
  /// （传 decided.font 而非当前 style）→ 写 node.fit*。返回 annotationFollow 非空 ? 它 : null。
  Map<String, RetainAnnotationFollow>? repairNonBody() {
    unifyAnnotations();
    final List<RetainBodyNode> nodes = <RetainBodyNode>[
      for (final String id in nonBodyDecisions.keys)
        if (host.nodeById(id) != null) host.nodeById(id)!,
    ];
    for (final RetainBodyNode n in nodes) {
      n.retainUnsettled = false;
    }
    for (final RetainBodyNode node in nodes) {
      final RetainScheduleDecision decided = nonBodyDecisions[node.id]!;
      repairToPass(
        node,
        decided.font,
        ratioFor(decided.leadingEm),
        decided.leadingEm,
        RetainC.nonBodyLeadingMin,
      );
      node.fitPass = 'retain-non-body';
      node.fitStopReason = decided.why;
      node.fitLimiter = false;
      node.fitBlocker = '';
    }
    return annotationFollow.isEmpty
        ? null
        : Map<String, RetainAnnotationFollow>.of(annotationFollow);
  }

  // ── 1 + 2: blockFit / fitBody（retain-body.js:255-268,333-340,543-557,1057-1083）──

  /// pages（:255-261）：按 page 分组；widthMed=pageTextWidthMedian(page)。
  List<({int page, List<RetainBodyNode> nodes, double widthMed})> pages(
    List<RetainBodyNode> bodyNodes,
  ) {
    final Map<int, List<RetainBodyNode>> byPage = <int, List<RetainBodyNode>>{};
    for (final RetainBodyNode n in bodyNodes) {
      (byPage[n.page] ??= <RetainBodyNode>[]).add(n);
    }
    return <({int page, List<RetainBodyNode> nodes, double widthMed})>[
      for (final MapEntry<int, List<RetainBodyNode>> e in byPage.entries)
        (page: e.key, nodes: e.value, widthMed: pageTextWidthMedian(e.key)),
    ];
  }

  /// pageTextWidthMedian（:218-224）：该页 stream 或有内容非 opaque block 的 box 宽度中位数。
  double pageTextWidthMedian(int page) {
    final List<double> widths = <double>[];
    for (final RetainBodyNode n in host.allNodes()) {
      if (n.page != page) continue;
      final bool textLike =
          n.kind == 'stream' || (n.kind == 'block' && n.type == 'text');
      if (!textLike) continue;
      final RetainRect b = host.geometryOf(n).box;
      widths.add(b.right - b.left);
    }
    return retainMedian(widths);
  }

  /// pageBodyFonts（:333-340）：每页 pageFont=percentile(seeds,.42)，
  /// body=max(percentile(seeds,.46), pageFont-.38)，每个节点 round2(body)。
  Map<String, double> pageBodyFonts(List<RetainBodyNode> bodyNodes) {
    final Map<String, double> result = <String, double>{};
    for (final group in pages(bodyNodes)) {
      final List<double> seeds = <double>[
        for (final RetainBodyNode n in group.nodes) factsOf(n).seed,
      ];
      final double pageFont = percentile(seeds, RetainC.pageBaselinePercentile);
      final double body = math.max(percentile(seeds, 0.46), pageFont - 0.38);
      for (final RetainBodyNode n in group.nodes) {
        result[n.id] = (body * 100).roundToDouble() / 100;
      }
    }
    return result;
  }

  /// blockFit（:543-557）：body 走 retainScheduleFaithful（或 retainSchedule），写 retainDense，
  /// setStyle(decided.font, ratioFor(leadingEm))，trace 'schedule'，再 repairToPass(..., BODY_LEADING_MIN .44)。
  void blockFit(List<RetainBodyNode> bodyNodes) {
    final Map<String, double> pageBody = pageBodyFonts(bodyNodes);
    for (final RetainBodyNode node in bodyNodes) {
      final double pb = pageBody[node.id] ?? 0;
      final RetainScheduleDecision decided = retainFaithfulSchedule
          ? retainScheduleFaithful(node, pb, isBody: true)
          : retainSchedule(node, pb);
      node.retainDenseSmall = decided.denseSmall;
      node.retainDenseHeavy = decided.heavyDenseSmall;
      final double ratio = ratioFor(decided.leadingEm);
      _setStyle(node, decided.font, ratio);
      if (onTrace != null) {
        final RetainBodyFacts f = factsOf(node);
        final RetainCollisionHit? hit = host.collisionOf(node);
        _trace(node, 'schedule', <String, Object?>{
          'seed': f.seed,
          'pageBody': pb,
          'densitySeed': density(
            node,
            math.max(f.seed, pb - 0.12),
            decided.leadingEm,
          ),
          'decided': decided.font,
          'why': decided.why,
          'denseSmall': decided.denseSmall,
          'layoutDensity': decided.layoutDensity,
          'boxH': f.height,
          'lines': lineCount(node),
          'blocker': hit?.blockerName ?? '',
        });
      }
      repairToPass(
        node,
        decided.font,
        ratio,
        decided.leadingEm,
        RetainC.bodyLeadingMin,
      );
    }
  }

  // ── R3a：anchors / bookTarget / unify / raiseFontSafely（retain-body.js:143-157,226-254,820-857）──
  List<RetainBodyNode> contextAnchors(
    List<RetainBodyNode> nodes,
    double widthMed,
  ) => <RetainBodyNode>[
    for (final RetainBodyNode n in nodes)
      if (factsOf(n).width >=
              math.max(1, widthMed * RetainC.bodyContextAnchorMinWidthRatio) &&
          factsOf(n).height >= RetainC.bodyContextAnchorMinHeightPt)
        n,
  ];

  bool isStableAnchor(RetainBodyNode node, double widthMed) {
    final RetainBodyFacts f = factsOf(node);
    return f.width >=
            math.max(1, widthMed * RetainC.bodyFontUnifyAnchorMinWidthRatio) &&
        f.height >= RetainC.bodyFontUnifyAnchorMinHeightPt &&
        density(node, node.layoutControlFontSize, leadingOf(node)) <=
            RetainC.bodyFontUnifyAnchorMaxDensity;
  }

  double anchorScore(RetainBodyNode node) {
    final RetainBodyFacts f = factsOf(node);
    final String text = node.paragraphs
        .expand((RetainParagraphContent p) => p.runs)
        .where((RetainTextRun r) => r.type == 'text')
        .map((RetainTextRun r) => r.text)
        .join()
        .trim();
    return f.height * 2.0 + f.width * 0.25 + math.min(180, text.length);
  }

  List<RetainBodyNode> stableAnchors(
    List<RetainBodyNode> nodes,
    double widthMed,
  ) {
    final List<RetainBodyNode> candidates = <RetainBodyNode>[
      for (final RetainBodyNode n in nodes)
        if (isStableAnchor(n, widthMed)) n,
    ];
    if (candidates.length >= RetainC.bodyFontUnifyAnchorCount) {
      candidates.sort(
        (RetainBodyNode a, RetainBodyNode b) =>
            anchorScore(b).compareTo(anchorScore(a)),
      );
      return candidates.take(RetainC.bodyFontUnifyAnchorCount).toList();
    }
    return contextAnchors(nodes, widthMed);
  }

  double bookTarget(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
  ) {
    final List<RetainBodyNode> eligible = <RetainBodyNode>[];
    for (final g in groups) {
      if (stableAnchors(g.nodes, g.widthMed).length <
          RetainC.bodyFontUnifyAnchorCount)
        continue;
      eligible.addAll(
        g.nodes.where((RetainBodyNode n) => isStableAnchor(n, g.widthMed)),
      );
    }
    if (eligible.length < RetainC.bodyFontUnifyAnchorCount) return 0;
    return lowQuantileFontTarget(<double>[
      for (final RetainBodyNode n in eligible) n.layoutControlFontSize,
    ]);
  }

  double raiseFontSafely(RetainBodyNode node, double target) {
    final double current = node.layoutControlFontSize;
    final double ratio = node.effectiveLineRatio;
    if (target <= current + 1e-9) {
      _setStyle(node, target, ratio);
      return target;
    }
    final double best = retainLargestPassing(
      current,
      target,
      kRetainFontStep,
      (double v) => host.passesAt(node, v, ratio),
    );
    _setStyle(node, best, ratio);
    return best;
  }

  void unify(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
    double target,
  ) {
    for (final g in groups) {
      final List<RetainBodyNode> anchors = stableAnchors(g.nodes, g.widthMed);
      if (anchors.length < RetainC.bodyFontUnifyAnchorCount) continue;
      final double pageTarget = target > 0
          ? target
          : lowQuantileFontTarget(<double>[
              for (final RetainBodyNode n in g.nodes) n.layoutControlFontSize,
            ]);
      if (!(pageTarget > 0)) continue;
      final List<RetainBodyNode> eligible = <RetainBodyNode>[
        for (final RetainBodyNode n in g.nodes)
          if (factsOf(n).width >=
                  math.max(
                    1,
                    g.widthMed * RetainC.bodyFontUnifyCandidateMinWidthRatio,
                  ) &&
              anchors.any(
                (RetainBodyNode a) => sameColumn(
                  host.geometryOf(n).box,
                  host.geometryOf(a).box,
                  g.widthMed,
                ),
              ))
            n,
      ];
      if (eligible.length < 2) continue;
      for (final RetainBodyNode node in eligible) {
        final double dAtTarget = density(node, pageTarget, leadingOf(node));
        final String decision = unifyDecision(
          currentFont: node.layoutControlFontSize,
          targetFont: pageTarget,
          densityAtTarget: dAtTarget,
        );
        _trace(node, 'unify', <String, Object?>{
          'target': pageTarget,
          'decision': decision,
          'densityAtTarget': dAtTarget,
        });
        if (decision != 'target') continue;
        raiseFontSafely(node, pageTarget);
        node.retainUnified = true;
      }
    }
  }

  // ── R3c：fill 辅助 + fill（retain-body.js:960-1043）──
  double inkBottom(RetainBodyNode node) {
    final RetainNodeGeometry g = host.geometryOf(node);
    if (g.text.isEmpty) return g.box.top;
    return g.text.map((RetainRect r) => r.bottom).reduce(math.max);
  }

  bool _bandFits(RetainBodyNode node) {
    final RetainRect box = host.geometryOf(node).box;
    final RetainTextBandMetrics band = host.measureTextBandOf(node);
    return !band.hasText || band.lastBottom <= (box.bottom - box.top) + 1e-6;
  }

  /// fitsWithRatio：临时 setStyle(font, lineRatio) 测 bandFits + freeBelow>=reserveEm*font + collision，再还原 raw style。
  bool fitsWithRatio(RetainBodyNode node, double lineRatio, double reserveEm) {
    final double? sf = node.styleFontSize;
    final double? sr = node.styleLineRatio;
    final double font = node.layoutControlFontSize;
    _setStyle(node, font, lineRatio);
    final RetainRect box = host.geometryOf(node).box;
    final double freeBelow = box.bottom - inkBottom(node);
    final bool ok =
        _bandFits(node) &&
        freeBelow >= reserveEm * font - 1e-6 &&
        host.collisionOf(node) == null;
    node.styleFontSize = sf;
    node.styleLineRatio = sr;
    host.invalidate(node);
    return ok;
  }

  /// lengthRatio（:960-998）：translated=各段 naturalWidth(fs1) 之和；source=sourceItems.map(text).join(' ').trim() 的 naturalWidth(fs1)；
  /// 都>0 → (rho=translated/source, weight=source)，否则 null（items 为空 → null，不用 sourceText fallback）。
  ({double rho, double weight})? lengthRatio(RetainBodyNode node) {
    double translated = 0;
    for (final RetainParagraphContent p in node.paragraphs) {
      // 原库：paragraph.prepared ? setWidth(paragraph.prepared) : 0（未 prepared 段贡献 0）。
      if (!p.prepared) continue;
      final String text = p.runs
          .map((RetainTextRun r) => r.type == 'text' ? r.text : r.tex)
          .join();
      translated += host.naturalWidthOf(text, 1.0);
    }
    final String sourceText = node.sourceItems
        .map((RetainSourceItem i) => i.text)
        .join(' ')
        .trim();
    final double source = host.naturalWidthOf(sourceText, 1.0);
    if (!(translated > 0) || !(source > 0)) return null;
    return (rho: translated / source, weight: source);
  }

  /// fill（:1000-1043）：plan → scale>1+1e-4 时所有 body raiseFontSafely(round2(current*scale)) →
  /// 多行且 rho<=1 的节点按页 lineRatio 做 leading fill（.01 网格，fitsWithRatio）。
  void fill(List<RetainBodyNode> bodyNodes) {
    final RetainFillParams params = fillParams;
    final List<({int page, double rho, double weight, double fill})>
    paragraphs = <({int page, double rho, double weight, double fill})>[];
    final List<double> ratios = <double>[];
    for (final RetainBodyNode node in bodyNodes) {
      if (lineCount(node) < 2) continue;
      final ({double rho, double weight})? length = lengthRatio(node);
      if (length == null) continue;
      final RetainRect box = host.geometryOf(node).box;
      final double height = box.bottom - box.top;
      if (!(height > 0)) continue;
      node.retainLengthRatio = length.rho;
      ratios.add(node.effectiveLineRatio);
      paragraphs.add((
        page: node.page,
        rho: length.rho,
        weight: length.weight,
        fill: (inkBottom(node) - box.top) / height,
      ));
    }
    final double baseRatio = ratios.isNotEmpty ? retainMedian(ratios) : 0;
    final RetainFillPlan? plan = retainFillPlan(
      paragraphs,
      baseRatio: baseRatio,
      params: params,
    );
    if (plan == null) return;
    final double scale = plan.book.fontScale;
    if (scale > 1 + 1e-4) {
      for (final RetainBodyNode node in bodyNodes) {
        final double target =
            (node.layoutControlFontSize * scale * 100).roundToDouble() / 100;
        raiseFontSafely(node, target);
      }
    }
    for (final RetainBodyNode node in bodyNodes) {
      final RetainFillPage? page = plan.pages[node.page];
      if (page == null ||
          lineCount(node) < 2 ||
          !((node.retainLengthRatio ?? 2) <= 1))
        continue;
      final double current = node.effectiveLineRatio;
      final double target = math.max(current, page.lineRatio);
      if (target <= current + 1e-6 ||
          !fitsWithRatio(node, current, params.reserveEm))
        continue;
      final double ratio = retainLargestPassing(
        current,
        target,
        kRetainLeadingFillStep,
        (double v) => fitsWithRatio(node, v, params.reserveEm),
      );
      if (ratio > current + 1e-6) {
        _setStyle(node, node.layoutControlFontSize, ratio);
        _trace(node, 'fill', <String, Object?>{
          'from': current,
          'target': target,
          'rho': node.retainLengthRatio,
        });
      }
    }
    onFillPlan?.call(<String, Object?>{
      'params': params,
      'baseRatio': baseRatio,
      'book': plan.book,
      'pages': plan.pages,
    });
  }

  // ── R3b：growUnderfilled / harmonizeUnderfilled / recoverUnderfilled（retain-body.js:855-956）──
  bool isGrowthCandidate(RetainBodyNode node) =>
      lineCount(node) <= RetainC.bodyUnderfilledFontGrowMaxLines;

  void growUnderfilled(
    ({int page, List<RetainBodyNode> nodes, double widthMed}) group,
  ) {
    final List<double> fonts = <double>[
      for (final n in group.nodes) n.layoutControlFontSize,
    ];
    final List<RetainBodyNode> anchors = contextAnchors(
      group.nodes,
      group.widthMed,
    );
    final double pageFontTarget = anchors.isNotEmpty
        ? math.max(
            retainMedian(fonts),
            retainMedian(<double>[
              for (final a in anchors) a.layoutControlFontSize,
            ]),
          )
        : retainMedian(fonts);
    final double pageUnderfillRatio = densitySlackRatio(
      retainMedian(<double>[
        for (final n in group.nodes)
          density(n, n.layoutControlFontSize, leadingOf(n)),
      ]),
    );
    for (final RetainBodyNode node in group.nodes) {
      if (!isGrowthCandidate(node)) continue;
      final RetainBodyFacts fact = factsOf(node);
      final double current = node.layoutControlFontSize;
      final double nodeDensity = density(node, current, leadingOf(node));
      if (nodeDensity >= RetainC.bodyUnderfilledDensityFloorTrigger) continue;
      if (current <
          pageFontTarget - RetainC.bodyUnderfilledFontGrowLowFontSkipDeltaPt)
        continue;
      final int lines = lineCount(node);
      final double target = underfillTargetFont(
        fontSize: current,
        density: nodeDensity,
        pageFontTarget: pageFontTarget,
        pageUnderfillRatio: pageUnderfillRatio,
        lineCount: lines.toDouble(),
        boxHeight: fact.height,
        sourceLines: fact.sourceLines,
      );
      if (target <= current + 0.03) continue;
      final double limit = underfillDensityLimit(
        lines.toDouble(),
        fact.sourceLines,
      );
      var low = current;
      var high = target;
      var best = current;
      for (var i = 0; i < 9; i++) {
        final double mid = (low + high) / 2;
        if (density(node, mid, leadingOf(node)) <= limit) {
          best = mid;
          low = mid;
        } else {
          high = mid;
        }
      }
      if (best <= current + 0.04) continue;
      final double applied = raiseFontSafely(
        node,
        (best * 100).roundToDouble() / 100,
      );
      if (applied > current + 1e-9) node.retainGrewFrom ??= current;
    }
  }

  void harmonizeUnderfilled(
    ({int page, List<RetainBodyNode> nodes, double widthMed}) group,
  ) {
    final List<RetainBodyNode> anchors = contextAnchors(
      group.nodes,
      group.widthMed,
    );
    if (anchors.length < 2) return;
    final List<RetainBodyNode> eligible = <RetainBodyNode>[
      for (final RetainBodyNode n in group.nodes)
        if (isGrowthCandidate(n) &&
            anchors
                    .where(
                      (RetainBodyNode a) => sameColumn(
                        host.geometryOf(n).box,
                        host.geometryOf(a).box,
                        group.widthMed,
                      ),
                    )
                    .length >=
                2)
          n,
    ];
    if (eligible.length < 2 ||
        !eligible.any((RetainBodyNode n) => n.retainGrewFrom != null))
      return;
    final List<double> fonts = <double>[
      for (final n in eligible) n.layoutControlFontSize,
    ];
    final double minFont = fonts.reduce(math.min);
    if (minFont <= 0 ||
        fonts.reduce(math.max) / minFont >
            RetainC.bodyUnderfilledFontHarmonizeMaxRatio)
      return;
    for (final RetainBodyNode node in eligible) {
      if (node.layoutControlFontSize > minFont + 0.04) {
        _setStyle(node, minFont, node.effectiveLineRatio);
      }
    }
  }

  void recoverUnderfilled(
    ({int page, List<RetainBodyNode> nodes, double widthMed}) group,
  ) {
    for (final RetainBodyNode node in group.nodes) {
      if (!isGrowthCandidate(node)) continue;
      if (density(node, node.layoutControlFontSize, leadingOf(node)) >=
          RetainC.bodyUnderfilledDensityFloorTrigger)
        continue;
      final RetainBodyFacts fact = factsOf(node);
      final double targetDensity = recoveryDensityTarget(
        lineCount(node).toDouble(),
        fact.sourceLines > 0,
      );
      for (var i = 0; i < RetainC.bodyUnderfilledRecoveryMaxIterations; i++) {
        if (density(node, node.layoutControlFontSize, leadingOf(node)) >=
            targetDensity)
          break;
        var changed = false;
        final double fontStep = node.retainUnified
            ? RetainC.bodyUnderfilledUnifiedFontMaxStepPt
            : RetainC.bodyUnderfilledRecoveryFontStepPt;
        final double current = node.layoutControlFontSize;
        if (fontStep > 0) {
          final double wanted = math.min(
            fontForRecoveryDensity(
              current,
              density(node, current, leadingOf(node)),
            ),
            current + fontStep,
          );
          var low = current;
          var high = wanted;
          var best = current;
          for (var k = 0; k < 9; k++) {
            final double mid = (low + high) / 2;
            if (density(node, mid, leadingOf(node)) <=
                RetainC.bodyUnderfilledDensitySafeMax) {
              best = mid;
              low = mid;
            } else {
              high = mid;
            }
          }
          if (best > current + 0.02) {
            changed =
                raiseFontSafely(node, (best * 100).roundToDouble() / 100) >
                current + 1e-9;
          }
        }
        if (density(node, node.layoutControlFontSize, leadingOf(node)) >=
            targetDensity)
          break;
        final double leading = leadingOf(node);
        final double cap = recoveryLeadingCap(
          lineCount(node).toDouble(),
          fact.sourceLines,
        );
        final double wantedLeading = math.min(
          cap,
          leading + RetainC.bodyUnderfilledRecoveryLeadingStepEm,
        );
        var lowL = leading;
        var highL = wantedLeading;
        var bestL = leading;
        for (var k = 0; k < 8; k++) {
          final double mid = (lowL + highL) / 2;
          if (density(node, node.layoutControlFontSize, mid) <=
              RetainC.bodyUnderfilledDensitySafeMax) {
            bestL = mid;
            lowL = mid;
          } else {
            highL = mid;
          }
        }
        bestL = (bestL * 100).roundToDouble() / 100;
        if (bestL > leading + 0.01) {
          final double fontSize = node.layoutControlFontSize;
          final double safe = retainLargestPassing(
            leading,
            bestL,
            0.01,
            (double v) => host.passesAt(node, fontSize, ratioFor(v)),
          );
          if (safe > leading + 0.005) {
            _setStyle(node, fontSize, ratioFor(safe));
            changed = true;
          }
        }
        if (!changed) break;
      }
    }
  }

  // ── R3d 基础 helpers（retain-body.js:1094-1105；smoothing/titles 共用）──
  /// fitOptions.retainSmoothing !== false（默认 true）。
  bool retainSmoothing = true;

  bool isNonBodyScheduled(RetainBodyNode node) =>
      nonBodyDecisions.containsKey(node.id);

  /// setNonBodyFont：非 body 不走 safety net（repairNonBody 之后处理），只改 style + 更新 decision.font。
  bool setNonBodyFont(RetainBodyNode node, double font) {
    final RetainScheduleDecision? d = nonBodyDecisions[node.id];
    if (d == null) return false;
    _setStyle(node, font, node.effectiveLineRatio);
    nonBodyDecisions[node.id] = RetainScheduleDecision(
      font,
      d.leadingEm,
      why: d.why,
      isDenseBlock: d.isDenseBlock,
      layoutDensity: d.layoutDensity,
      lengthDensity: d.lengthDensity,
      demand: d.demand,
      denseSmall: d.denseSmall,
      heavyDenseSmall: d.heavyDenseSmall,
      seedAdjusted: d.seedAdjusted,
    );
    return true;
  }

  /// applyFont(node,font,stage)：|font-current|<.005 直接返回；非 body scheduled → setNonBodyFont；
  /// 否则 raiseFontSafely；_trace(node, stage, {from, to, wanted})。
  double applyFont(RetainBodyNode node, double font, String stage) {
    final double current = node.layoutControlFontSize;
    if ((font - current).abs() < 0.005) return current;
    double applied;
    if (isNonBodyScheduled(node)) {
      setNonBodyFont(node, font);
      applied = font;
    } else {
      applied = raiseFontSafely(node, font);
    }
    _trace(node, stage, <String, Object?>{
      'from': current,
      'to': applied,
      'wanted': font,
    });
    return applied;
  }

  bool isAnnotationNode(RetainBodyNode node) {
    final String t = (node.type.isNotEmpty ? node.type : node.blockKind)
        .toLowerCase();
    return t.contains('caption') || t.contains('footnote');
  }

  /// isContextText：body 或（非标注非正文文本且 stream 或 block type=='text'）。
  bool isContextText(RetainBodyNode node) {
    if (retainIsBodyNode(node)) return true;
    if (!retainIsNonBodyText(node) || isAnnotationNode(node)) return false;
    return node.kind == 'stream' || node.type == 'text';
  }

  /// groupNodes：该页 body group + 该页所有 isContextText 的非正文文本，readingOrder。
  List<RetainBodyNode> groupNodes(
    ({int page, List<RetainBodyNode> nodes, double widthMed}) group,
  ) {
    final List<RetainBodyNode> out = <RetainBodyNode>[...group.nodes];
    final Set<String> seen = <String>{for (final n in out) n.id};
    for (final RetainBodyNode n in host.pageNodesOf(group.nodes.first)) {
      if (n.page != group.page || seen.contains(n.id)) continue;
      if (retainIsNonBodyText(n) && isContextText(n)) out.add(n);
    }
    return readingOrder(out);
  }

  /// fitBody（:1057-1083）第一版：readingOrder(body) → blockFit。
  /// R3 未做：smoothing.inheritShort、bookTarget、unify、growUnderfilled/harmonizeUnderfilled/
  /// recoverUnderfilled（!retainFill）、smoothing.pageAnchor/harmonizeLong/smoothAdjacent、unify、fill。
  void fitBody() {
    final List<RetainBodyNode> bodyNodes = readingOrder(
      host.allNodes().where(retainIsBodyNode),
    );
    if (bodyNodes.isEmpty) return;
    blockFit(bodyNodes);
    final groups = pages(bodyNodes);
    final RetainSmoothingPass? sm = retainSmoothing
        ? RetainSmoothingPass(this)
        : null;
    if (sm != null) sm.inheritShort(groups);
    final double target = bookTarget(groups);
    unify(groups, target);
    if (!retainFill) {
      for (final g in groups) {
        growUnderfilled(g);
      }
      for (final g in groups) {
        harmonizeUnderfilled(g);
      }
      for (final g in groups) {
        recoverUnderfilled(g);
      }
    }
    if (sm != null) {
      sm.pageAnchor(groups);
      sm.harmonizeLong(groups);
      sm.smoothAdjacent(groups);
    }
    unify(groups, target);
    if (retainFill) {
      fill(bodyNodes);
    } else {
      for (final g in groups) {
        recoverUnderfilled(g);
      }
    }
    for (final RetainBodyNode n in bodyNodes) {
      _trace(n, 'final', <String, Object?>{'target': target});
    }
  }

  /// prepare（retain-body.js:806-819）：widen → blend seeds → seed leading → topGaps。
  void prepare() {
    final List<RetainBodyNode> all = host.allNodes();
    final List<RetainBodyNode> bodyNodes = <RetainBodyNode>[
      for (final RetainBodyNode n in all)
        if (retainIsBodyNode(n)) n,
    ];
    final List<RetainBodyNode> nonBodyNodes = <RetainBodyNode>[
      for (final RetainBodyNode n in all)
        if (retainIsNonBodyText(n)) n,
    ];
    final List<RetainBodyNode> titleBlocks = <RetainBodyNode>[
      for (final RetainBodyNode n in all)
        if (n.kind == 'block' && n.type == 'title') n,
    ];
    final List<RetainBodyNode> textNodes = <RetainBodyNode>[
      ...bodyNodes,
      ...nonBodyNodes,
      ...titleBlocks,
    ];
    if (retainWiden) {
      widenShortLines(textNodes);
    } else if (retainRegionExpansion) {
      expandShortRegions(bodyNodes, nonBodyNodes);
    }
    blendBodySeeds(bodyNodes);
    seedLeading(bodyNodes, nonBodyNodes);
    topGaps(textNodes);
  }
}
