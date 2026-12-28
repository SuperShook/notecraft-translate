// 两套口径，都来自 408-guided-reader 的 rapidocr_adapter.py：
//
// A. 主路径 _translate_cells(403)：直接用 provider 给的单元框，不细分。
//    rapidocr 的 word_results 单元 99.95% 是单字，所以这就是**字级框**。
//
// B. 重认路径 _translate_retry_cells(343)：用 CTC 帧号算「中心」，
//    再取**相邻中心的中点**当字边界：
//      centers[i] = x0 + (x1-x0) * frames[i] / line_txt_len
//      boundaries[0] = x0;  boundaries[i] = (centers[i-1]+centers[i])/2;  boundaries[n] = x1
//    中点法保证每个字占据自己帧中心周围的空间，不需要归一化到总帧数。

/// 是不是 CJK / 全角标点（与 product 的 cleanSpanText 口径一致）。
bool isCjkRune(int cp) =>
    (cp >= 0x3400 && cp <= 0x9FFF) || (cp >= 0x3000 && cp <= 0x303F);

/// 中点法（408 的 _translate_retry_cells 口径）。
///
/// 返回每字 [left, right]，行宽千分比 0..1000。首字左边界固定 0、末字右边界固定 1000。
List<List<int>> midpointCellsFromFrames({
  required List<int> frames,
  required int lineTxtLen,
}) {
  final n = frames.length;
  if (n == 0) return const <List<int>>[];
  final denom = lineTxtLen > 0 ? lineTxtLen : frames[n - 1];
  if (denom <= 0) return const <List<int>>[];
  final centers = <int>[
    for (final f in frames) (f / denom * 1000).round(),
  ];
  final bounds = List<int>.filled(n + 1, 0);
  bounds[0] = 0;
  for (var i = 1; i < n; i++) {
    bounds[i] = ((centers[i - 1] + centers[i]) / 2).round();
  }
  bounds[n] = 1000;
  return <List<int>>[
    for (var i = 0; i < n; i++) <int>[bounds[i], bounds[i + 1]],
  ];
}

/// 官方 get_word_info 的切词规则（PaddleOCR rec_postprocess.py:165）：
///   if state != c_state or col_width[i] > 5:  新词
/// state = CN / EN_NUM；col_width[i] = frames[i]-frames[i-1]；空格一律断词。
///
/// 返回每个词的 [起始字索引, 结束字索引) 列表。
List<List<int>> wordRunsFromFrames({
  required List<int> frames,
  required List<int> cps,
}) {
  final n = frames.length;
  if (n == 0 || n != cps.length) return const <List<int>>[];
  final colWidth = List<int>.filled(n, 0);
  for (var i = 1; i < n; i++) {
    colWidth[i] = frames[i] - frames[i - 1];
  }
  colWidth[0] = (isCjkRune(cps[0]) ? 3 : 2).clamp(0, frames[0]);
  final runs = <List<int>>[];
  var start = 0;
  int? state;
  for (var i = 0; i < n; i++) {
    final cState = isCjkRune(cps[i]) ? 1 : 0;
    if (i > 0) {
      final switched = state != null && state != cState;
      if (switched || colWidth[i] > 5) {
        runs.add(<int>[start, i]);
        start = i;
      }
    }
    state = cState;
  }
  runs.add(<int>[start, n]);
  return runs;
}

/// 帧中心法（照抄 rapidocr 的 `calc_box` + `adjust_box_overlap`）。
///
/// 这是 408「不抽风」的真正原因：
///
/// ```
/// avg_col_width = 行宽 / line_txt_len
/// center_i      = (frames[i] + 0.5) * avg_col_width    ← 中心由自己的帧号独立决定
/// left_i        = center_i - avg_char_width / 2
/// right_i       = center_i + avg_char_width / 2
/// 相邻框重叠时各退一半
/// ```
///
/// 我们原来的做法是「整行宽度按字体比例均分」，中心也由累加得出。
/// 一旦真值字距不均匀（同一行实测 35.59pt vs 11.84pt），误差从头累积到尾
/// （实测累积到 12.63pt），到下一个词边界才归零。帧中心法每个字锚在自己的
/// 帧位置上，不会累积。
///
/// [lineTxtLen] 是 `T * wh_ratio / max_wh_ratio`（官方 rec_postprocess.py:122 口径），不是 T。
/// 返回每字 [left, right]，相对行左缘的千分比 0..1000。
List<List<int>> frameCenterCells({
  required List<int> frames,
  required List<int> cps,
  required int lineTxtLen,
}) {
  final n = frames.length;
  if (n == 0 || n != cps.length || lineTxtLen <= 0) return const <List<int>>[];
  final avgColWidth = 1000.0 / lineTxtLen;

  // avg_char_width：多字词的「首尾帧距 / (字数-1)」的平均；没有多字词时退回 avg_col_width。
  final runs = wordRunsFromFrames(frames: frames, cps: cps);
  var sum = 0.0;
  var cnt = 0;
  for (final r in runs) {
    final len = r[1] - r[0];
    if (len < 2) continue;
    final total = (frames[r[1] - 1] - frames[r[0]]) * avgColWidth;
    sum += total / (len - 1);
    cnt += 1;
  }
  final avgCharWidth = cnt > 0 ? sum / cnt : avgColWidth;

  final lefts = List<int>.filled(n, 0);
  final rights = List<int>.filled(n, 1000);
  for (var i = 0; i < n; i++) {
    final center = (frames[i] + 0.5) * avgColWidth;
    var l = (center - avgCharWidth / 2).round();
    var r = (center + avgCharWidth / 2).round();
    if (l < 0) l = 0;
    if (r > 1000) r = 1000;
    if (r <= l) {
      final c = center.round().clamp(0, 1000);
      l = (c - 1).clamp(0, 999);
      r = (c + 1).clamp(l + 1, 1000);
    }
    lefts[i] = l;
    rights[i] = r;
  }
  for (var i = 0; i + 1 < n; i++) {
    if (rights[i] > lefts[i + 1]) {
      final d = rights[i] - lefts[i + 1];
      final half = d ~/ 2;
      rights[i] -= half;
      lefts[i + 1] += d - half;
    }
  }
  return <List<int>>[
    for (var i = 0; i < n; i++) <int>[lefts[i], rights[i]],
  ];
}
