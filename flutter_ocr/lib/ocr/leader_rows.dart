// 目录页（点线引导符）的行，det 常把一整行切成多个碎片：
//   '第一章' / '绪论' / '15' 各自成框，点线本身不被框。
// 产品是「一个 det 框 = 一个 span」，于是同一目录行变成 3 个独立 span，
// 目录解析拿不到一整行。
//
// 408-guided-reader 用「重新按横带检测」解决；实测这里不需要重检：
// 碎片本来就在同一条基线上，按 y 中点聚类即可完整合并。
//
// 判据必须保守，普通正文页一个字都不能动：
//   1) 同一 y 至少 3 个碎片
//   2) 每个碎片文本都很短（<= 8 字）
//   3) 碎片之间至少有一处水平空隙 >= 0.8 x 行高（点线区就是这种空隙）
// 三条全过才合并。
import 'dart:math' as math;

import 'onnx_ocr.dart' show OcrBox;

/// 同一目录行的聚类结果。
class LeaderRow {
  LeaderRow(this.members);
  final List<OcrBox> members;

  double get _top => members.map((b) => b.bbox[1]).reduce(math.min);
  double get _bottom => members.map((b) => b.bbox[3]).reduce(math.max);
  double get _left => members.map((b) => b.bbox[0]).reduce(math.min);
  double get _right => members.map((b) => b.bbox[2]).reduce(math.max);
  double get centerY => (_top + _bottom) / 2;
  double get height => _bottom - _top;
}

/// 把 [boxes] 里「同一条基线上被切碎的目录行」合并回一个框。
/// 返回新列表；不满足判据的行原样保留，顺序按 y 后 x 稳定排序。
List<OcrBox> mergeLeaderFragments(List<OcrBox> boxes, {double yTolRatio = 0.6}) {
  if (boxes.length < 3) return boxes;
  final groups = <LeaderRow>[];
  for (final b in boxes) {
    final yc = (b.bbox[1] + b.bbox[3]) / 2;
    final h = b.bbox[3] - b.bbox[1];
    LeaderRow? hit;
    for (final g in groups) {
      final tol = yTolRatio * math.max(h, g.height);
      if ((g.centerY - yc).abs() <= tol) {
        hit = g;
        break;
      }
    }
    if (hit == null) {
      groups.add(LeaderRow(<OcrBox>[b]));
    } else {
      hit.members.add(b);
    }
  }

  final out = <OcrBox>[];
  for (final g in groups) {
    if (!_shouldMerge(g)) {
      out.addAll(g.members);
      continue;
    }
    final sorted = List<OcrBox>.from(g.members)
      ..sort((a, b) => a.bbox[0].compareTo(b.bbox[0]));
    final text = sorted.map((b) => b.text).join();
    final pts = <double>[
      g._left, g._top, g._right, g._top,
      g._right, g._bottom, g._left, g._bottom,
    ];
    final score = sorted
            .map((b) => b.score)
            .reduce((a, b) => math.min(a, b));
    out.add(OcrBox(pts, text, score));
  }
  return out;
}

bool _shouldMerge(LeaderRow g) {
  if (g.members.length < 3) return false;
  for (final b in g.members) {
    if (b.text.replaceAll(' ', '').length > 8) return false;
  }
  final sorted = List<OcrBox>.from(g.members)
    ..sort((a, b) => a.bbox[0].compareTo(b.bbox[0]));
  final minGap = 0.8 * g.height;
  for (var i = 0; i + 1 < sorted.length; i++) {
    if (sorted[i + 1].bbox[0] - sorted[i].bbox[2] >= minGap) return true;
  }
  return false;
}
