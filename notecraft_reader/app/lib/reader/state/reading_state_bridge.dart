/// 五套平行数组 ↔ [ReadingState] 的**双向桥**（双写过渡期用）。
///
/// 为什么需要桥而不是直接替换（2026-11-15）：
/// 宿主里有 **205 处**直接读写那五套数组。一次性替换 = 205 处同时改，
/// 漏一处就是"某条路径还在写旧槽"，表现是**概率性串页**（最难查的那种）。
///
/// 所以分三步走：
/// 1. **双写**（本文件）：旧数组每次写 → 同时写 `ReadingState`；读仍走旧数组。
///    加 debug 断言"两者一致"，不一致就打日志 ⟹ **让错误在日志里暴露**。
/// 2. **切读**：按批把读点改成读 `ReadingState`（每批 20–30 处，每批真机验）。
/// 3. **删旧**：旧数组只作为投影存在，最后删除。
///
/// 本文件只做**纯转换**，不持有状态、不碰 UI，可单测。
library;

import 'dart:ui' show Offset;

import 'reading_state.dart';

/// 把五套数组在某个槽上的值合成一个 [ReadingState]。
///
/// [isPdf] 决定锚点取哪个字段（PDF 用 `docAnchor`，EPUB 用 `anchorY`）。
ReadingState stateFromArrays({
  required int slot,
  required bool isPdf,
  required List<int> pdfPages,
  required List<int> epubPages,
  required List<double> zoomMul,
  required List<bool> followsFit,
  required List<Offset?> pdfDocAnchor,
  required List<double?> epubAnchorY,
  List<Offset?>? pageAnchors,
}) {
  T at<T>(List<T> list, T fallback) =>
      slot >= 0 && slot < list.length ? list[slot] : fallback;
  // **纸张坐标锚点是唯一口径**（用户 2026-11-17 裁定「都变成纸」）。
  // 旧的两个通道只在它缺失时兜底 —— 那是读旧存档的路径。
  final Offset? paper = pageAnchors == null ? null : at(pageAnchors, null);
  // 两个锚点通道**都带出**，不按 isPdf 把另一个置空（2026-11-17 修）。
  //
  // 原来 `anchorY: isPdf ? null : ...` —— 于是 `isPdf=true` 时这条投影永远
  // 会丢掉 anchorY，而 `_slots` 里它是真有值的 ⟹ `_checkReadingState` 每
  // 次都报 STATE-MISMATCH（实测 46 条全是这一种），全是假告警，把真问题
  // 淹掉。判据要能反映真实差异：谁有值就带谁。
  //
  // isPdf 仍保留：调用方按格式读哪个字段由它决定，但**不在这里丢数据**。
  return ReadingState(
    page: isPdf ? at(pdfPages, 0) : at(epubPages, 0),
    pageAnchor: paper,
    anchorY: at(epubAnchorY, null),
    docAnchor: at(pdfDocAnchor, null),
    zoom: at(zoomMul, 1.0),
    followsFit: at(followsFit, true),
  ).sanitized();
}

/// 把 [ReadingState] 写回五套数组（**双写**用）。
///
/// 只写 [slot] 这一个槽，其余槽不动 —— 这正是"一本书一条"的关键：
/// 旧代码写整张表，才会让 A 的记录里混着 B 的数字。
void applyStateToArrays({
  required ReadingState state,
  required int slot,
  required bool isPdf,
  required List<int> pdfPages,
  required List<int> epubPages,
  required List<double> zoomMul,
  required List<bool> followsFit,
  required List<Offset?> pdfDocAnchor,
  required List<double?> epubAnchorY,
  List<Offset?>? pageAnchors,
}) {
  if (slot < 0) return;
  final ReadingState s = state.sanitized();
  if (slot < pdfPages.length) pdfPages[slot] = s.page;
  if (slot < epubPages.length) epubPages[slot] = s.page;
  if (slot < zoomMul.length) zoomMul[slot] = s.zoom;
  if (slot < followsFit.length) followsFit[slot] = s.followsFit;
  // 与 [stateFromArrays] 对称：**不许按 isPdf 把另一个通道抹成 null**。
  // 抹掉等于「回写一次就把另一种格式的页内锚点删了」—— 同一本书在 PDF 与
  // EPUB 之间来回打开时锚点会静默丢失（2026-11-17）。
  if (slot < pdfDocAnchor.length) {
    pdfDocAnchor[slot] = s.docAnchor;
  }
  if (slot < epubAnchorY.length) {
    epubAnchorY[slot] = s.anchorY;
  }
  // 纸张坐标锚点：**唯一口径**，两种格式都写它。
  if (pageAnchors != null && slot < pageAnchors.length) {
    pageAnchors[slot] = s.pageAnchor;
  }
}

/// 双写期的一致性检查：返回不一致的描述（空 = 一致）。
///
/// 只在 debug/日志里用；**不要**用它做业务判断（判据只一处，见台账 §A）。
String? stateMismatch({
  required ReadingState state,
  required int slot,
  required bool isPdf,
  required List<int> pdfPages,
  required List<int> epubPages,
  required List<double> zoomMul,
  required List<bool> followsFit,
  required List<Offset?> pdfDocAnchor,
  required List<double?> epubAnchorY,
  List<Offset?>? pageAnchors,
}) {
  final ReadingState fromArrays = stateFromArrays(
    slot: slot,
    isPdf: isPdf,
    pdfPages: pdfPages,
    epubPages: epubPages,
    zoomMul: zoomMul,
    followsFit: followsFit,
    pdfDocAnchor: pdfDocAnchor,
    epubAnchorY: epubAnchorY,
    pageAnchors: pageAnchors,
  );
  final ReadingState want = state.sanitized();
  if (fromArrays == want) return null;
  return 'slot=$slot pdf=$isPdf want=$want arrays=$fromArrays';
}
