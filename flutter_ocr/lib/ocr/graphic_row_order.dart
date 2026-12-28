// ocr/graphic_row_order.dart
// A2：阅读顺序的图表内行重排（2026-11-08 定案）。
//
// 背景：XY-Cut 排序器对分栏已经满分（F2 双栏真值对照=0 逆序），但**表格区域**
// 会被 det 按光栅序切成「列串」——p58 实测复制出来是「Lig4综合征… 非同源性末端
// 修复双链…」竖着读。行内按 x 重排能修它（cancer 51 页 coljump 25->8，0 页变坏）。
//
// 为什么必须限定在版面 image/chart/table 框内：几何上「表格一行多列」与「双栏
// 一行两列」不可区分——全页行聚类在 F2 上制造 2977 逆序（= 逐行左右交替）。
// 只有版面模型知道这块是 table。所以：框外一个元素都不动，框内按 y 分行、行内按 x。
//
// 硬约束与 reading_order.dart 相同：只改顺序，不动坐标、不动文本、不丢元素。
//
// **来源标注（provenance）**：除了排序结果，本文件还能如实报告「哪些元素被重排、
// 依据是什么、落在哪个版面框、源顺序与结果顺序是什么」。这不是给 OCR 用的，是给
// 人排查用的：某页复制顺序怪时，能直接看出是版面模型框错了、还是行聚类判错了，
// 而不是靠猜。默认不产出（零开销），调用方要诊断时才打开。
import 'dart:math' as math;

bool _sameOrder(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 单组重排的诊断记录（来源标注）。
///
/// [reason] 是**谁下的判断**：目前只有 `layout_model`（版面模型给的图形框）。
/// 未来若加入别的启发式（比如按墨迹密度认表格），在这里区分，便于追责到具体规则。
class GraphicReorderGroup {
  const GraphicReorderGroup({
    required this.reason,
    required this.box,
    required this.sourceIndexes,
    required this.resultIndexes,
    required this.rowCount,
    required this.changed,
  });

  /// 判断来源，固定为 `layout_model`（版面模型 image/chart/table 框）。
  final String reason;

  /// 该组对应的版面框 [x0, y0, x1, y1]（原图像素）。
  final List<double> box;

  /// 组内元素在**输入列表**里的下标（按输入顺序）。
  final List<int> sourceIndexes;

  /// 组内元素重排后的下标顺序（按输出顺序）。
  final List<int> resultIndexes;

  /// 行聚类得到的行数。
  final int rowCount;

  /// 顺序是否真的变了（false = 检查过但无需重排）。
  final bool changed;
}

/// 一页重排的完整诊断。
class GraphicReorderReport {
  const GraphicReorderReport({
    required this.groups,
    required this.totalItems,
    required this.itemsInside,
  });

  /// 每个被检查的图形框一组（含未改动的，便于回答「为什么这页没变」）。
  final List<GraphicReorderGroup> groups;

  /// 输入元素总数。
  final int totalItems;

  /// 落在任一图形框内的元素数（其余走几何规则）。
  final int itemsInside;

  /// 真的发生重排的组数。
  int get changedGroups => groups.where((g) => g.changed).length;
}

/// 把 [items] 中**中心落在任一 graphic 框内**的元素按行聚类重排，其余元素保持
/// 原位语义：每个重排组在它「组内第一个元素的原位置」处整组放回。返回新列表。
///
/// [rowTolFrac] 行判定容差（倍中位行高）：两元素垂直中心差 < 0.6 行高算同一行。
List<T> reorderInsideGraphicBoxes<T>(
  List<T> items, {
  required List<double> Function(T) bbox,
  required List<List<double>> graphicBoxes,
  double rowTolFrac = 0.6,
  /// 非空时写入诊断（来源标注）。默认 null = 不产生任何额外开销。
  void Function(GraphicReorderReport report)? onReport,
}) {
  if (items.length < 2 || graphicBoxes.isEmpty) return List<T>.of(items);
  final owner = List<int>.filled(items.length, -1);
  for (var k = 0; k < items.length; k++) {
    final b = bbox(items[k]);
    final cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2;
    for (var i = 0; i < graphicBoxes.length; i++) {
      final g = graphicBoxes[i];
      if (g[0] <= cx && cx <= g[2] && g[1] <= cy && cy <= g[3]) {
        owner[k] = i;
        break;
      }
    }
  }
  // 分组
  final groups = <int, List<int>>{};
  for (var k = 0; k < items.length; k++) {
    if (owner[k] < 0) continue;
    groups.putIfAbsent(owner[k], () => <int>[]).add(k);
  }
  if (groups.isEmpty) return List<T>.of(items);
  // 组内行聚类
  final reordered = <int, List<int>>{};
  final diag = <GraphicReorderGroup>[];
  for (final e in groups.entries) {
    final idxs = e.value;
    if (idxs.length < 2) continue;
    final hs = <double>[for (final k in idxs) (bbox(items[k])[3] - bbox(items[k])[1])]
      ..sort();
    final hh = math.max(4.0, hs[hs.length ~/ 2]);
    final byCenter = idxs.toList()
      ..sort((a, b) => ((bbox(items[a])[1] + bbox(items[a])[3]) / 2)
          .compareTo((bbox(items[b])[1] + bbox(items[b])[3]) / 2));
    final rows = <List<int>>[];
    var rowCenter = 0.0;
    for (final k in byCenter) {
      final b = bbox(items[k]);
      final cy = (b[1] + b[3]) / 2;
      if (rows.isNotEmpty && (cy - rowCenter).abs() < rowTolFrac * hh) {
        rows.last.add(k);
        rowCenter = (rowCenter * (rows.last.length - 1) + cy) / rows.last.length;
      } else {
        rows.add(<int>[k]);
        rowCenter = cy;
      }
    }
    final flat = <int>[];
    for (final r in rows) {
      r.sort((a, b) => bbox(items[a])[0].compareTo(bbox(items[b])[0]));
      flat.addAll(r);
    }
    // 诊断：如实记录这一组的来源、原始顺序、结果顺序、行数
    diag.add(GraphicReorderGroup(
      reason: 'layout_model',
      box: graphicBoxes[e.key],
      sourceIndexes: List<int>.of(idxs),
      resultIndexes: List<int>.of(flat),
      rowCount: rows.length,
      changed: !_sameOrder(flat, idxs),
    ));
    // 全组顺序已等于原顺序时不动（避免无意义重排）
    var same = true;
    for (var i = 0; i < flat.length; i++) {
      if (flat[i] != idxs[i]) { same = false; break; }
    }
    if (!same) reordered[e.key] = flat;
  }
  if (onReport != null) {
    onReport(GraphicReorderReport(
      groups: List<GraphicReorderGroup>.unmodifiable(diag),
      totalItems: items.length,
      itemsInside: owner.where((o) => o >= 0).length,
    ));
  }
  if (reordered.isEmpty) return List<T>.of(items);
  // 放回：以组内最小原位置为锚点整组插入，其余成员从原列表移除
  final emitAt = <int, List<int>>{};
  final drop = <int>{};
  for (final e in reordered.entries) {
    final anchor = e.value.reduce(math.min);
    emitAt[anchor] = e.value;
    drop.addAll(e.value);
  }
  final out = <T>[];
  for (var k = 0; k < items.length; k++) {
    final grp = emitAt[k];
    if (grp != null) {
      for (final j in grp) { out.add(items[j]); }
      continue;
    }
    if (drop.contains(k)) continue;
    out.add(items[k]);
  }
  return out;
}
