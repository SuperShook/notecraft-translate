// Recover the horizontal character grid of an upright, full-width CJK line.
// This only supplies geometry to the invisible text layer. Detection boxes,
// recognition, reading order and the one-object-per-line writer stay intact.
import 'dart:math' as math;

import 'rgb_image.dart';

class _Grid {
  _Grid(this.origin, this.pitch, this.indices, this.positions, this.score);
  final double origin;
  final double pitch;
  final List<int> indices;
  final List<double> positions;
  final double score;
}

/// Returns a separately measured text-layer box, or null when the raster does
/// not support a stable character grid. [bboxPx] and [image] must both be in
/// original page pixels, before any OCR max-side resize.
///
/// Only long, entirely full-width CJK lines qualify. Proportional Latin text,
/// spaces, short labels, skewed/connected glyphs and ambiguous grids keep their
/// existing layout. No universal width correction is applied.

/// 用每字 CTC 帧号推该字的真实宽度（照抄 rapidocr cal_rec_boxes 的逻辑）。
List<List<int>?>? contoursFromFrames({
  required List<int> frames,
  required List<int> advances1000,
  required double lineWidthPx,
  int totalFrames = 0,
}) {
  final n = frames.length;
  if (n < 2 || advances1000.length != n || lineWidthPx <= 0) return null;
  final span = frames[n - 1] - frames[0];
  if (span <= 0) return null;
  final diffs = <int>[];
  for (var i = 0; i + 1 < n; i++) {
    diffs.add(frames[i + 1] - frames[i]);
  }
  const int kWordGapFrames = 5;
  var inGroupSum = 0;
  var inGroupCnt = 0;
  for (final d in diffs) {
    if (d > 0 && d <= kWordGapFrames) {
      inGroupSum += d;
      inGroupCnt++;
    }
  }
  final double gapFrames =
      inGroupCnt > 0 ? inGroupSum / inGroupCnt : span / (n - 1);
  // 官方 line_txt_len = T × 该行宽高比 / 批次最大宽高比；
  // 我们逐行推理（batch=1）时两者相等，所以分母就是总帧数 T。
  final double denom = totalFrames > 0 ? totalFrames.toDouble() : span * 1.04;
  final charWidthPx = gapFrames / denom * lineWidthPx;
  var sumAdv = 0;
  for (final a in advances1000) {
    sumAdv += a;
  }
  if (sumAdv <= 0) return null;
  // 位置保持「居中于格子」：我们的 advance 是均匀的，轮廓若按帧号偏移，
  // 会和格子错位、跑到邻居位置上（实测 p90 从 0.746 退到 0.861）。
  // 参考库能按帧号定位，是因为它不写 PDF、整行排版本来就按帧号来。
  final out = <List<int>?>[];
  for (var i = 0; i < n; i++) {
    final adv = advances1000[i];
    if (adv <= 0) {
      out.add(null);
      continue;
    }
    final cellPx = lineWidthPx * adv / sumAdv;
    if (cellPx <= 0.5) {
      out.add(null);
      continue;
    }
    final ratio = (charWidthPx / cellPx).clamp(0.3, 1.0);
    final left = (adv * (1 - ratio) / 2).round().clamp(0, adv - 1);
    final right = (adv * (1 + ratio) / 2).round().clamp(left + 1, adv);
    out.add(<int>[left, right]);
  }
  return out;
}

List<double>? refineCjkTextLayerBox({
  required RgbImage image,
  required List<double> bboxPx,
  required String text,
}) {
  final chars = text.runes.toList(growable: false);
  if (chars.length < 12 || !chars.every(_fullWidthCjk)) return null;
  if (bboxPx.length != 4 || !bboxPx.every((v) => v.isFinite)) return null;
  final x0 = bboxPx[0], y0 = bboxPx[1], x1 = bboxPx[2], y1 = bboxPx[3];
  final pitch0 = (x1 - x0) / chars.length;
  final height = y1 - y0;
  if (pitch0 < 8 || height < pitch0 * 0.6 || height > pitch0 * 1.6) {
    return null;
  }
  final left = math.max(0, (x0 - pitch0).floor());
  final right = math.min(image.width, (x1 + pitch0).ceil());
  final top = math.max(0, y0.floor());
  final bottom = math.min(image.height, y1.ceil());
  if (right <= left || bottom <= top) return null;

  // A gap must be empty through the whole line height; internal glyph holes
  // therefore seldom qualify. The grid fit rejects remaining false gaps.
  final ink = List<bool>.filled(right - left, false);
  int? firstInk, lastInk;
  for (var x = left; x < right; x++) {
    for (var y = top; y < bottom; y++) {
      final offset = (y * image.width + x) * 3;
      if (image.rgb[offset] * 299 + image.rgb[offset + 1] * 587 +
          image.rgb[offset + 2] * 114 < 150000) {
        ink[x - left] = true;
        firstInk ??= x;
        lastInk = x;
        break;
      }
    }
  }
  if (firstInk == null || lastInk == null) return null;

  final gaps = <double>[];
  int? start;
  for (var x = 0; x <= ink.length; x++) {
    if (x < ink.length && !ink[x]) {
      start ??= x;
    } else if (start != null) {
      final center = left + (start + x) / 2.0;
      if (x - start <= pitch0 * 0.3 &&
          center > x0 + pitch0 * 0.5 && center < x1 - pitch0 * 0.5) {
        gaps.add(center);
      }
      start = null;
    }
  }
  if (gaps.length < 6) return null;

  _Grid? best;
  for (var p = -80; p <= 80; p++) {
    final pitch = pitch0 * (1 + p * 0.001);
    for (var a = -12; a <= 12; a++) {
      final grid = _matchGrid(x0 + a * pitch0 * 0.05, pitch, chars.length, gaps);
      if (best == null || grid.score > best.score) best = grid;
    }
  }
  if (best == null || best.indices.length < 6) return null;
  var grid = best;
  for (var iteration = 0; iteration < 3; iteration++) {
    if (grid.indices.length < 6) return null;
    final n = grid.indices.length;
    final meanI = grid.indices.reduce((a, b) => a + b) / n;
    final meanX = grid.positions.reduce((a, b) => a + b) / n;
    var covariance = 0.0, variance = 0.0;
    for (var i = 0; i < n; i++) {
      final delta = grid.indices[i] - meanI;
      covariance += delta * (grid.positions[i] - meanX);
      variance += delta * delta;
    }
    if (variance <= 0) return null;
    final pitch = covariance / variance;
    grid = _matchGrid(meanX - meanI * pitch, pitch, chars.length, gaps);
  }
  if (grid.indices.length < math.max(6, ((chars.length - 1) * 0.55).ceil()) ||
      grid.indices.first > chars.length * 0.3 ||
      grid.indices.last < chars.length * 0.7 ||
      (grid.pitch / pitch0 - 1).abs() >= 0.08 ||
      (grid.origin - x0).abs() > pitch0 * 0.4) {
    return null;
  }
  final end = grid.origin + grid.pitch * chars.length;
  // Check the *image* at both ends as well as the interior fit. An OCR insertion
  // or deletion must not turn a correct pitch into an extra/missing character
  // cell, and a joined pair of columns must not consume its gutter as spacing.
  if (firstInk < grid.origin - grid.pitch * 0.5 ||
      firstInk > grid.origin + grid.pitch * 0.8 ||
      lastInk < end - grid.pitch * 0.95 ||
      lastInk > end + grid.pitch * 0.5 ||
      grid.origin < 0 || end > image.width) {
    return null;
  }
  return <double>[grid.origin, y0, end, y1];
}

bool _fullWidthCjk(int cp) =>
    (cp >= 0x3400 && cp <= 0x9FFF) ||
    (cp >= 0x3001 && cp <= 0x303F) ||
    (cp >= 0xFF01 && cp <= 0xFF60);

_Grid _matchGrid(double origin, double pitch, int count, List<double> gaps) {
  final indices = <int>[];
  final positions = <double>[];
  var score = 0.0;
  for (var i = 1; i < count; i++) {
    final target = origin + pitch * i;
    var lo = 0, hi = gaps.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (gaps[mid] < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var gap = gaps[math.min(lo, gaps.length - 1)];
    if (lo > 0 && (gaps[lo - 1] - target).abs() < (gap - target).abs()) {
      gap = gaps[lo - 1];
    }
    final error = (gap - target).abs();
    if (error <= pitch * 0.10) {
      indices.add(i);
      positions.add(gap);
      score += 1 - error / pitch;
    }
  }
  return _Grid(origin, pitch, indices, positions, score);
}
