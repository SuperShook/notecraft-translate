// 偏移校准、建树、缺页漂移检测。
//
// 对应 Python 侧：
//   calibrate_offset   -> calibrateOffset
//   build_tree         -> buildTree
//   nodes_from_outline -> nodesFromOutline
//   detect_drift       -> detectDrift
//   recalibrate        -> recalibrate
//
// 两个容易写错的地方：
//   * 偏移取**众数**（Counter.most_common，并列时取最先出现的那个），不是均值；
//     matched < 5 或 confidence < 0.5 时返回 (None, conf, matched)，不采纳。
//   * buildTree 的栈里存 (level, node)，出栈条件是 stack.top.level >= 当前 level。
import 'dart:math' as math;

import 'toc_parser.dart';
import 'toc_types.dart';

/// 用目录页印刷页码 与 书签跳转页 对比，算恒定偏移。
///
/// offset = PDF 物理页 - 印刷页码
CalibrationResult calibrateOffset(
  List<TocNode> outlineNodes,
  List<TocEntry> tocEntries,
) {
  if (outlineNodes.isEmpty || tocEntries.isEmpty) {
    return const CalibrationResult(null, 0, 0);
  }

  final byNum = <String, int>{};
  for (final n in outlineNodes) {
    final num = normNum(n.title);
    final page = n.page;
    if (num != null && num.isNotEmpty && page != null && page != 0) {
      byNum.putIfAbsent(num, () => page);
    }
  }

  final offsets = <int>[];
  var matched = 0;
  for (final e in tocEntries) {
    final num = e.num;
    final pp = e.printPage;
    if (num == null || num.isEmpty || pp == null || pp == 0) continue;
    var page = byNum[num];
    if (page == null) {
      for (final entry in byNum.entries) {
        if (entry.key.startsWith(num) || num.startsWith(entry.key)) {
          page = entry.value;
          break;
        }
      }
    }
    if (page == null) continue;
    matched++;
    offsets.add(page - pp);
  }

  if (offsets.isEmpty) return const CalibrationResult(null, 0, 0);

  // Counter.most_common(1)：并列时取最先出现的那个偏移。
  final counts = <int, int>{};
  for (final off in offsets) {
    counts[off] = (counts[off] ?? 0) + 1;
  }
  var best = 0;
  var bestCount = -1;
  for (final entry in counts.entries) {
    if (entry.value > bestCount) {
      bestCount = entry.value;
      best = entry.key;
    }
  }
  final confidence = bestCount / offsets.length;
  // 保护：匹配太少或置信度太低时，不采纳（避免用错误偏移污染 print_page）
  if (matched < 5 || confidence < 0.5) {
    return CalibrationResult(null, confidence, matched);
  }
  return CalibrationResult(best, confidence, matched);
}

/// 把扁平带 level 的节点列表转成嵌套树。返回根列表。
List<TocNode> buildTree(List<TocNode> nodes) {
  final roots = <TocNode>[];
  final levels = <int>[];
  final open = <TocNode>[];
  for (final n in nodes) {
    final node = TocNode(n.title, n.level, page: n.page, printPage: n.printPage);
    while (levels.isNotEmpty && levels.last >= node.level) {
      levels.removeLast();
      open.removeLast();
    }
    if (open.isNotEmpty) {
      open.last.children.add(node);
    } else {
      roots.add(node);
    }
    levels.add(node.level);
    open.add(node);
  }
  return roots;
}

/// 把读到的 Outline 节点补上 print_page（用 offset 反推）。
List<TocNode> nodesFromOutline(List<TocNode> outlineNodes, {int? offset}) {
  final out = <TocNode>[];
  for (final n in outlineNodes) {
    int? pp;
    final page = n.page;
    if (offset != null && page != null && page != 0) {
      pp = page - offset;
    }
    out.add(TocNode(n.title, n.level, page: n.page, printPage: pp));
  }
  return out;
}

/// 检测书签页码漂移（缺页/插页导致）。
///
/// 原理：正常时 offset = page - print_page 是常数；
/// 中途缺 N 页，offset 会阶跃变化 N。逐段找阶跃点即定位缺页。
List<DriftPoint> detectDrift(List<TocNode> nodesWithPrint) {
  final points = <({int index, int printPage, int offset})>[];
  for (var i = 0; i < nodesWithPrint.length; i++) {
    final n = nodesWithPrint[i];
    final page = n.page;
    final pp = n.printPage;
    if (page == null || pp == null) continue;
    points.add((index: i, printPage: pp, offset: page - pp));
  }
  if (points.length < 3) return <DriftPoint>[];
  final head = points.sublist(0, math.max(3, points.length ~/ 3));
  final headCounts = <int, int>{};
  for (final p in head) {
    headCounts[p.offset] = (headCounts[p.offset] ?? 0) + 1;
  }
  var base = 0;
  var baseCount = -1;
  for (final entry in headCounts.entries) {
    if (entry.value > baseCount) {
      baseCount = entry.value;
      base = entry.key;
    }
  }
  final drifts = <DriftPoint>[];
  var cur = base;
  for (final p in points) {
    if (p.offset != cur) {
      drifts.add(DriftPoint(p.index, cur, p.offset, p.offset - cur));
      cur = p.offset;
    }
  }
  return drifts;
}

/// 按漂移点逐段重算 page（缺页场景）。
List<TocNode> recalibrate(List<TocNode> nodes, List<DriftPoint> drifts) {
  if (drifts.isEmpty) return nodes;
  final steps = drifts.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  final out = <TocNode>[];
  for (var i = 0; i < nodes.length; i++) {
    final n = nodes[i];
    // Python: off = steps[0][1]（第一个漂移点的旧偏移）作为初值。
    var off = steps.first.oldOffset;
    for (final st in steps) {
      if (i >= st.index) {
        off = st.newOffset;
      } else {
        break;
      }
    }
    final newPage = n.printPage != null ? n.printPage! + off : n.page;
    out.add(TocNode(n.title, n.level, page: newPage, printPage: n.printPage));
  }
  return out;
}
