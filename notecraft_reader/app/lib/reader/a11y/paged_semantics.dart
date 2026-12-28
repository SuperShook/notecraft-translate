/// 把分页页面（EPUB 自绘文本）暴露成**系统无障碍文本节点**。
///
/// 为什么需要（用户 2026-11-13：「鼠标悬停 / 划词取词得做啊，这是最基本的」）：
///
/// 我们的 EPUB 是**自绘文本**（TextPainter 画进 Picture），系统看不到任何文字节点，
/// 于是欧路 / 有道 / 灵格斯这类"指着字就出释义"的词典工具**读不到我们**——
/// 它们靠 UI Automation 读光标下的元素名称。剪贴板取词能用（R44 修了 Ctrl+C），
/// 但"划词取词"必须让每个行/词在系统里存在一个带文字的节点。
///
/// 做法：给每一页叠一层**不可见、不吃事件**的语义层，
/// 每个可见行一个 `CustomPainterSemantics`：
///   · `rect` = 该行在屏幕上的矩形（纸张坐标 × 显示倍率）；
///   · `properties.label` = 这一行的文字。
/// 这样 UIA 在光标处能取到一个有名字的元素，词典工具就能读到。
///
/// 三条约束（避免把它做成性能炸弹）：
/// 1. **只对文本页做**：位图页（PDF）没有 LaidOutPage，直接跳过；
/// 2. **只做当前可见的那些页**：舞台本来只建可见行，这里顺着它，不额外遍历整本；
/// 3. **行数上限**：单页超过 [kMaxSemanticsLines] 行时只取前 N 行 ——
///    极端排版（几千行小字）不应该拖慢滚动。
library;

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../../legacy/epub_engine/epub_layout.dart';
import '../paged/paged_selection.dart';

/// 单页最多暴露多少行语义（超过就截断，避免极端排版拖慢滚动）。
const int kMaxSemanticsLines = 400;

/// 给一页生成"每行一个节点"的语义。
///
/// [zoom] 是这一页当前显示倍率（纸张 pt → 屏幕逻辑像素）。
/// 返回空列表 = 这一页没有可暴露的文字（位图页 / 空页）。
List<CustomPainterSemantics> buildPagedLineSemantics({
  required LaidOutPage page,
  required double zoom,
  required TextDirection textDirection,
  int maxLines = kMaxSemanticsLines,
}) {
  if (zoom <= 0) return const <CustomPainterSemantics>[];
  final List<PagedLineBox> boxes = pagedLines(page);
  if (boxes.isEmpty) return const <CustomPainterSemantics>[];

  final List<CustomPainterSemantics> out = <CustomPainterSemantics>[];
  for (final PagedLineBox b in boxes) {
    if (out.length >= maxLines) break;
    final String text = _lineText(page, b);
    if (text.isEmpty) continue;
    final ui.Rect rect = ui.Rect.fromLTWH(
      (page.contentOrigin.dx + b.box.left) * zoom,
      (page.contentOrigin.dy + b.box.top) * zoom,
      (b.box.width <= 0 ? 1 : b.box.width) * zoom,
      (b.box.height <= 0 ? 1 : b.box.height) * zoom,
    );
    out.add(CustomPainterSemantics(
      rect: rect,
      properties: SemanticsProperties(label: text, textDirection: textDirection),
    ));
  }
  return out;
}

/// 取这一行的文字（依赖 `pagedLines` 给的字符区间）。
///
/// 与选区同一口径：区间来自同一个 `plainText`，所以"读到的那一行"
/// 和"用户选中看到的那一行"必然一致 —— 不允许另写一套切分。
String _lineText(LaidOutPage page, PagedLineBox b) {
  if (b.itemIndex < 0 || b.itemIndex >= page.items.length) return '';
  final PageItem item = page.items[b.itemIndex];
  if (item is! TextItem) return '';
  final String all = item.text;
  final int start = b.start.clamp(0, all.length);
  final int end = b.end.clamp(start, all.length);
  return all.substring(start, end).trim();
}
