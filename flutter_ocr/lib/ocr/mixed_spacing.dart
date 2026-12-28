// Original-page raster evidence for upright CJK/ASCII lines. CTC supplies
// ordering and width candidates, never the final character coordinates.
import 'dart:math' as math;

import '../pdf/latin_font_profiles.dart';
import 'rgb_image.dart';

bool _han(int cp) => cp >= 0x3400 && cp <= 0x9fff;
bool _ascii(int cp) => cp >= 32 && cp <= 126;
bool _spacingPunctuation(int cp) {
  final asciiAlnum =
      cp >= 48 && cp <= 57 || cp >= 65 && cp <= 90 || cp >= 97 && cp <= 122;
  final fullAlnum =
      cp >= 0xff10 && cp <= 0xff19 ||
      cp >= 0xff21 && cp <= 0xff3a ||
      cp >= 0xff41 && cp <= 0xff5a;
  return _ascii(cp) && cp != 32 && !asciiAlnum ||
      _full(cp) && !_han(cp) && !fullAlnum;
}

bool _full(int cp) =>
    _han(cp) || cp >= 0x3001 && cp <= 0x303f || cp >= 0xff01 && cp <= 0xff60;

class _Band {
  _Band(this.left, this.ink, this.gaps);
  final int left;
  final List<bool> ink;
  final List<({int start, int end})> gaps;
}

_Band? _band(RgbImage image, List<double> box) {
  if (box.length != 4 || !box.every((v) => v.isFinite)) return null;
  final height = box[3] - box[1];
  if (height < 12 || box[2] <= box[0]) return null;
  final left = math.max(0, (box[0] - height).floor());
  final right = math.min(image.width, (box[2] + height).ceil());
  final top = math.max(0, box[1].floor()),
      bottom = math.min(image.height, box[3].ceil());
  if (right <= left || bottom <= top) return null;
  final ink = List<bool>.filled(right - left, false);
  for (var x = left; x < right; x++) {
    for (var y = top; y < bottom; y++) {
      final at = (y * image.width + x) * 3;
      if (image.rgb[at] * 299 +
              image.rgb[at + 1] * 587 +
              image.rgb[at + 2] * 114 <
          150000) {
        ink[x - left] = true;
        break;
      }
    }
  }
  if (!ink.contains(true)) return null;
  final gaps = <({int start, int end})>[];
  int? start;
  for (var x = 0; x <= ink.length; x++) {
    if (x < ink.length && !ink[x]) {
      start ??= x;
    } else if (start != null) {
      if (start > 0 && x < ink.length)
        gaps.add((start: left + start, end: left + x));
      start = null;
    }
  }
  return _Band(left, ink, gaps);
}

int _nearest(List<double> values, double x) {
  var lo = 0, hi = values.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (values[mid] < x) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final at = math.min(lo, values.length - 1);
  return at > 0 && (values[at - 1] - x).abs() < (values[at] - x).abs()
      ? at - 1
      : at;
}

List<double>? _solve(List<List<double>> rows, List<double> ys) {
  final n = rows.first.length;
  final a = List.generate(n, (_) => List<double>.filled(n + 1, 0));
  for (var k = 0; k < rows.length; k++) {
    for (var i = 0; i < n; i++) {
      a[i][n] += rows[k][i] * ys[k];
      for (var j = 0; j < n; j++) {
        a[i][j] += rows[k][i] * rows[k][j];
      }
    }
  }
  for (var i = 0; i < n; i++) {
    var pivot = i;
    for (var j = i + 1; j < n; j++) {
      if (a[j][i].abs() > a[pivot][i].abs()) pivot = j;
    }
    if (a[pivot][i].abs() < 1e-7) return null;
    final tmp = a[i];
    a[i] = a[pivot];
    a[pivot] = tmp;
    final factor = a[i][i];
    for (var j = i; j <= n; j++) {
      a[i][j] /= factor;
    }
    for (var k = 0; k < n; k++) {
      if (k == i) continue;
      final f = a[k][i];
      for (var j = i; j <= n; j++) {
        a[k][j] -= f * a[i][j];
      }
    }
  }
  return [for (var i = 0; i < n; i++) a[i][n]];
}

/// Returns independently measured horizontal geometry; null preserves layout.
/// Full-width evidence changes occurrence advances, not recognized Unicode.
Map<String, dynamic>? inferMixedSpacing({
  required RgbImage image,
  required List<double> bboxPx,
  required String text,
  Map<String, dynamic>? recognition,
  List<List<double>> neighborBboxes = const [],
  bool allowFullwidth = true,
  bool allowMicroSpacing = true,
}) {
  final cps = text.runes.toList(), n = text.runes.length;
  if (n < 12 ||
      !cps.any(_han) ||
      !cps.any(_ascii) ||
      cps.any((cp) => !_ascii(cp) && !_full(cp)) ||
      text.contains('  '))
    return null;
  final band = _band(image, bboxPx);
  if (band == null) return null;
  final height = bboxPx[3] - bboxPx[1];
  // Joined columns/inline labels cannot supply an uncontaminated line band.
  for (final box in neighborBboxes) {
    if (box.length != 4 || box == bboxPx) continue;
    if (box[0] >= bboxPx[2] &&
        box[0] - bboxPx[2] < height &&
        box[1] < bboxPx[3] &&
        box[3] > bboxPx[1])
      return null;
  }
  final gapBounds = [
    for (final g in band.gaps)
      if (g.end - g.start < height * .4) g,
  ];
  final gaps = [for (final g in gapBounds) (g.start + g.end) / 2];
  final allGapCenters = [for (final g in band.gaps) (g.start + g.end) / 2];
  final anchors = [
    for (var i = 1; i < n; i++)
      if (_han(cps[i - 1]) &&
              (_han(cps[i]) || _ascii(cps[i]) && cps[i] != 32) ||
          _han(cps[i]) && _ascii(cps[i - 1]) && cps[i - 1] != 32)
        i,
  ];
  if (anchors.length < 6 || gaps.length < 6) return null;
  final blocks = <({int start, int end})>[];
  for (var i = 0; i < n;) {
    if (!_ascii(cps[i])) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < n && _ascii(cps[j])) {
      j++;
    }
    blocks.add((start: i, end: j));
    i = j;
  }
  final wide = <int>[];
  final insertedSpaces = recognition?['text'] == text && recognition?['inserted_space_indices'] is List
      ? (recognition!['inserted_space_indices'] as List).whereType<int>().toSet()
      : <int>{};
  // The recognizer can itself emit spaces between normalized full-width
  // letters. Treat their width as a hypothesis only when the CTC letter
  // spacing and original raster both support full-width cells.
  bool letter(int cp) => cp >= 65 && cp <= 90 || cp >= 97 && cp <= 122;
  for (var i = 1; i + 1 < n; i++) {
    if (cps[i] == 32 && letter(cps[i - 1]) && letter(cps[i + 1])) insertedSpaces.add(i);
  }
  final rawFrames = recognition?['frames'];
  if (allowFullwidth && recognition?['text'] == text &&
      rawFrames is List &&
      rawFrames.length == n) {
    final frames = rawFrames.map((v) => (v as num).toDouble()).toList();
    final steps = [
      for (var i = 1; i < n; i++)
        if (_han(cps[i - 1]) && _han(cps[i]) && frames[i] > frames[i - 1])
          frames[i] - frames[i - 1],
    ]..sort();
    final candidates = recognition?['fullwidth_candidates'];
    if (steps.isNotEmpty && candidates is List && candidates.length == n) {
      final step = steps[steps.length ~/ 2];
      for (var k = 0; k < blocks.length; k++) {
        final block = blocks[k];
        final indices = [for (var i = block.start; i < block.end; i++) if (!insertedSpaces.contains(i)) i];
        final length = indices.length;
        if (length < 1 || length > 12 || indices.any((i) => cps[i] == 32) ||
            length == 1 && (candidates[indices.single] is! num || candidates[indices.single] < .001))
          continue;
        final lo = math.max(0, block.start - 1),
            hi = math.min(n - 1, block.end);
        final ratio = (frames[hi] - frames[lo]) / (length + 1) / step;
        final nominal =
            indices.fold<int>(
                  0,
                  (sum, i) => sum + latinNominalWidth1000('sans', cps[i]),
                ) /
            length /
            1000;
        if (ratio > .82 && ratio < 1.22 &&
            nominal < .82 &&
            indices.every((i) => candidates[i] is num && candidates[i] >= 0))
          wide.add(k);
      }
    }
  }
  // CTC candidates bound the search; a full-width hypothesis still must pass
  // the original-raster grid fit. Many ambiguous blocks retain their layout.
  if (wide.length > 3) return null;
  final lastInk = band.left + band.ink.lastIndexOf(true);
  Map<String, dynamic>? best, previous;
  var bestScore = -double.infinity;
  var previousScore = -double.infinity;
  for (final family in ['mono', 'sans', 'serif']) {
    for (var pattern = 0; pattern < 1 << wide.length; pattern++) {
      final c = List<double>.filled(n + 1, 0),
          a = List<double>.filled(n + 1, 0);
      final fullIndices = <int>{};
      for (var k = 0; k < wide.length; k++) {
        if (pattern & (1 << k) == 0) continue;
        final block = blocks[wide[k]];
        fullIndices.addAll([for (var i = block.start; i < block.end; i++) if (cps[i] != 32) i]);
      }
      for (var i = 0; i < n; i++) {
        // An OCR-inserted inter-letter space in a verified full-width block
        // retains its Unicode but contributes only a negligible advance.
        if (insertedSpaces.contains(i) && i > 0 && i + 1 < n &&
            fullIndices.contains(i - 1) && fullIndices.contains(i + 1)) {
          c[i + 1] = c[i];
          a[i + 1] = a[i] + .001;
          continue;
        }
        final full = !_ascii(cps[i]) || fullIndices.contains(i);
        c[i + 1] = c[i] + (full ? 1 : 0);
        a[i + 1] =
            a[i] + (full ? 0 : latinNominalWidth1000(family, cps[i]) / 1000);
      }
      for (var r = 65; r <= 130; r += 5) {
        final ratio = r / 100,
            p0 = (bboxPx[2] - bboxPx[0]) / (c[n] + ratio * a[n]);
        for (final delta in [-.06, -.03, 0.0, .03, .06]) {
          var p = p0 * (1 + delta),
              q = p0 * (1 + delta) * ratio,
              origin = bboxPx[0];
          var ids = <int>[], positions = <double>[];
          for (var iteration = 0; iteration < 4; iteration++) {
            ids = [];
            positions = [];
            var previous = -1;
            for (final i in anchors) {
              final predicted = origin + c[i] * p + a[i] * q;
              final at = _nearest(gaps, predicted);
              if (at > previous && (gaps[at] - predicted).abs() < p * .15) {
                ids.add(i);
                positions.add(gaps[at]);
                previous = at;
              }
            }
            if (ids.length < 6) break;
            final solution = _solve([
              for (final i in ids) [1, c[i], a[i]],
            ], positions);
            if (solution != null) {
              origin = solution[0];
              p = solution[1];
              q = solution[2];
            } else {
              final fixed = _solve([
                for (final i in ids) [1, c[i] + ratio * a[i]],
              ], positions);
              if (fixed == null) break;
              origin = fixed[0];
              p = fixed[1];
              q = p * ratio;
            }
            if (p <= 0) break;
          }
          if (ids.length < 6 || p <= 0 || q / p < .6 || q / p > 1.3) continue;
          final coverage = ids.length / anchors.length;
          var squared = 0.0, worst = 0.0;
          for (var k = 0; k < ids.length; k++) {
            final error =
                (positions[k] - origin - c[ids[k]] * p - a[ids[k]] * q).abs() /
                p;
            squared += error * error;
            worst = math.max(worst, error);
          }
          final rms = math.sqrt(squared / ids.length),
              end = origin + c[n] * p + a[n] * q;
          if (coverage < .7 ||
              rms > .05 ||
              worst > .10 ||
              (origin - bboxPx[0]).abs() > p * .45 ||
              p < .6 * height ||
              p > 1.5 * height ||
              (end - bboxPx[2]).abs() > p * .95 ||
              lastInk > end + p * .12)
            continue;
          final score =
              coverage -
              2 * rms -
              .03 * (origin - bboxPx[0]).abs() / p +
              .003 * fullIndices.length;
          if (score <= bestScore && score <= previousScore) continue;
          // Half-width letters with printed inter-letter spaces can have a
          // full-width origin grid. Verify their ink width as well, otherwise
          // a real "D N A" would be mistaken for normalized full-width DNA.
          var wideInkSupported = true;
          for (final i in fullIndices) {
            final start = origin + c[i] * p + a[i] * q;
            final lo = math.max(band.left, start.ceil());
            final hi = math.min(band.left + band.ink.length, (start + p).floor());
            int? first, last;
            for (var x = lo; x < hi; x++) {
              if (band.ink[x - band.left]) { first ??= x; last = x; }
            }
            final centered = first != null && last != null &&
                (first - start) / p > .12 && (last + 1 - start) / p < .90;
            if (first == null || last == null || (last - first + 1) / p < .68 && !centered) {
              wideInkSupported = false;
              break;
            }
          }
          if (!wideInkSupported) continue;
          final scale = a[n] == 0 ? 1.0 : ((q / p) * 100).round() / 100;
          final candidate = <String, dynamic>{
            'schema': 'ocrpdf.horizontal/1', 'text': text,
            'origin_px': origin, 'pitch_px': p, 'profile': family,
            'latin_scale': scale,
            'advances1000': [for (var i = 0; i < n; i++)
              math.max(1, ((c[i + 1] - c[i] + scale * (a[i + 1] - a[i])) * 1000).round())],
            'fullwidth_indices': fullIndices.toList()..sort(),
            'coverage': coverage, 'rms_pitch': rms,
          };
          if (score > previousScore) { previous = candidate; previousScore = score; }
          // Do not extrapolate a moved line origin past an observed CJK edge.
          if (anchors.first == 1 && !ids.contains(1) ||
              anchors.last == n - 1 && !ids.contains(n - 1)) continue;
          // Full-width is an occurrence claim, so each interior boundary
          // needs original-raster support too. CJK anchors alone can align
          // the following text while the wider Latin block skips a gap.
          for (final k in wide) {
            final block = blocks[k];
            final indices = [for (var i = block.start; i < block.end; i++)
              if (fullIndices.contains(i)) i];
            var previousGap = -1;
            for (final i in indices.skip(1)) {
              final boundary = origin + c[i] * p + a[i] * q;
              final gap = _nearest(allGapCenters, boundary);
              final empty = band.gaps[gap];
              final distance = math.max(0.0, math.max(empty.start - boundary, boundary - empty.end));
              if (gap <= previousGap || distance >= p * .15) {
                wideInkSupported = false;
                break;
              }
              previousGap = gap;
            }
            if (!wideInkSupported) break;
          }
          if (!wideInkSupported) continue;
          if (score <= bestScore) continue;
          bestScore = score;
          best = candidate;
        }
      }
    }
  }
  if (previous != null && (best == null ||
      (best['fullwidth_indices'] as List).isEmpty && !_runCoverage(best, cps, anchors, gaps))) {
    best = _recoverLocalIntervals(previous, cps, bboxPx, band, anchors, gaps, recognition);
    // Keep existing geometry when the scan cannot support a local recovery.
    // Reverting to uniform ASCII cells can damage already aligned CJK runs.
    best ??= Map<String, dynamic>.from(previous)..['validation'] = 'previous-retained';
  }
  if (best != null) {
    if (allowMicroSpacing) {
      final refined = _refineMicroSpacing(
        band, cps, (best['origin_px'] as num).toDouble(),
        (best['pitch_px'] as num).toDouble(),
        List<int>.from(best['advances1000']),
        Set<int>.from(best['fullwidth_indices']),
      );
      if (refined != null) {
        best['advances1000'] = refined.widths;
        best['micro_offsets1000'] = refined.offsets;
        best['micro_tj_equivalent1000'] = [
          for (var i = 0; i < n; i++)
            refined.offsets[i] - refined.offsets[i + 1],
        ];
      }
    }
    best['ink_bounds1000'] = measureAlignedContours(
      image: image,
      bboxPx: bboxPx,
      text: text,
      originPx: best['origin_px'],
      pitchPx: best['pitch_px'],
      advances1000: List<int>.from(best['advances1000']),
    );
  }
  return best;
}

bool _runCoverage(
  Map<String, dynamic> seed,
  List<int> cps,
  List<int> eligible,
  List<double> gaps,
) {
  final pitch = (seed['pitch_px'] as num).toDouble();
  final xs = <double>[(seed['origin_px'] as num).toDouble()];
  for (final width in seed['advances1000'] as List)
    xs.add(xs.last + (width as num) * pitch / 1000);
  for (var start = 0; start < cps.length;) {
    if (_ascii(cps[start])) {
      start++;
      continue;
    }
    var end = start + 1;
    while (end < cps.length && !_ascii(cps[end])) end++;
    final expected = eligible.where((i) => i >= start && i <= end).toList();
    final matched = expected
        .where((i) => (gaps[_nearest(gaps, xs[i])] - xs[i]).abs() < pitch * .15)
        .length;
    if (expected.isNotEmpty && matched < expected.length * .7) return false;
    start = end;
  }
  return true;
}

// Calibrate CTC only on already separated CJK ink, then use it to disambiguate
// which observed gap belongs to a missing boundary. Final coordinates remain
// raster gaps, not frame positions. A failed calibration supplies no anchors.
Map<int, double> _frameGapSupport(
  Map<String, dynamic>? recognition,
  List<int> cps,
  Map<int, double> support,
  _Band band,
  double pitch,
) {
  final raw = recognition?['frames'];
  if (recognition?['text'] != String.fromCharCodes(cps) ||
      raw is! List ||
      raw.length != cps.length ||
      raw.any((v) => v is! num || !v.isFinite))
    return {};
  final frames = raw.map((v) => (v as num).toDouble()).toList();
  for (var i = 1; i < frames.length; i++)
    if (frames[i] <= frames[i - 1]) return {};
  final samples = <(double, double)>[];
  for (var i = 1; i + 1 < cps.length; i++) {
    if (!_han(cps[i]) || !support.containsKey(i) || !support.containsKey(i + 1))
      continue;
    int? first, last;
    for (
      var x = math.max(band.left, support[i]!.ceil());
      x < math.min(band.left + band.ink.length, support[i + 1]!.floor());
      x++
    ) {
      if (band.ink[x - band.left]) {
        first ??= x;
        last = x;
      }
    }
    if (first != null && last != null)
      samples.add((frames[i], (first + last + 1) / 2));
  }
  if (samples.length < 6) return {};
  // Seed with a robust affine estimate. Ordinary least squares can let a few
  // wrong glyph-gap associations displace even the valid CJK samples before
  // trimming begins. Pairwise median slopes do not depend on any book/font.
  final slopes = <double>[
    for (var i = 0; i < samples.length; i++)
      for (var j = i + 1; j < samples.length; j++)
        (samples[j].$2 - samples[i].$2) / (samples[j].$1 - samples[i].$1),
  ]..sort();
  final slope = slopes[slopes.length ~/ 2];
  final intercepts = [for (final s in samples) s.$2 - slope * s.$1]..sort();
  List<double>? fit = [intercepts[intercepts.length ~/ 2], slope];
  var selected = samples
      .where((s) => (s.$2 - fit![0] - s.$1 * fit[1]).abs() < pitch * .15)
      .toList();
  if (selected.length < 6 || selected.length < samples.length * .7) return {};
  for (var iteration = 0; iteration < 4; iteration++) {
    fit = _solve(
      [
        for (final s in selected) [1, s.$1],
      ],
      [for (final s in selected) s.$2],
    );
    if (fit == null || fit[1] <= 0) return {};
    selected = samples
        .where((s) => (s.$2 - fit![0] - s.$1 * fit[1]).abs() < pitch * .15)
        .toList();
    if (selected.length < 6 || selected.length < samples.length * .7) return {};
  }
  final result = <int, double>{};
  final centers = [for (final g in band.gaps) (g.start + g.end) / 2];
  var previous = -1;
  for (var i = 1; i < cps.length; i++) {
    if (cps[i] == 32 ||
        cps[i - 1] == 32 ||
        _ascii(cps[i]) &&
            _ascii(cps[i - 1]) &&
            !_spacingPunctuation(cps[i]) &&
            !_spacingPunctuation(cps[i - 1]))
      continue;
    final target = fit![0] + (frames[i - 1] + frames[i]) / 2 * fit[1];
    final k = _nearest(centers, target), g = band.gaps[k];
    final distance = math.max(0.0, math.max(g.start - target, target - g.end));
    if (k > previous && distance < pitch * .15) {
      result[i] = centers[k];
      previous = k;
    }
  }
  return result;
}

// A globally plausible CTC match can still select the preceding Latin gap at
// a run edge. Independently separated Han boundaries determine a local grid
// with the already measured pitch. Require three agreeing observations before
// reassociating any edge; the result is still an observed raster gap.
List<int> _stabilizeHanRunGaps(
  List<int> cps,
  Map<int, double> support,
  List<double> gaps,
  double pitch,
) {
  final stabilized = <int>[];
  for (var start = 0; start < cps.length;) {
    if (!_han(cps[start])) {
      start++;
      continue;
    }
    var end = start + 1;
    while (end < cps.length && _han(cps[end])) end++;
    final offsets = [
      for (var i = start + 1; i < end; i++)
        if (support.containsKey(i)) support[i]! - (i - start) * pitch,
    ]..sort();
    if (offsets.length >= 3) {
      final origin = offsets[offsets.length ~/ 2];
      final agreeing = offsets
          .where((x) => (x - origin).abs() < pitch * .15)
          .length;
      if (agreeing >= 3 && agreeing >= offsets.length * .7) {
        for (
          var i = math.max(1, start);
          i <= math.min(end, cps.length - 1);
          i++
        ) {
          final target = origin + (i - start) * pitch;
          final k = _nearest(gaps, target);
          if ((gaps[k] - target).abs() < pitch * .15) {
            support[i] = gaps[k];
            stabilized.add(i);
          }
        }
      }
    }
    start = end;
  }
  return stabilized;
}

/// Recover independently supported intervals when one Latin scale cannot
/// explain a line. All data comes from the scan; no text/font-specific rules.
Map<String, dynamic>? _recoverLocalIntervals(
  Map<String, dynamic> seed,
  List<int> cps,
  List<double> box,
  _Band band,
  List<int> eligible,
  List<double> gaps,
  Map<String, dynamic>? recognition,
) {
  final n = cps.length, oldPitch = (seed['pitch_px'] as num).toDouble();
  // A recovered row may need a distinct advance/contour per occurrence.
  // Respect the existing 99-style budget before changing its geometry.
  if (n > 99) return null;
  final oldWidths = List<int>.from(seed['advances1000']);
  final predicted = <double>[(seed['origin_px'] as num).toDouble()];
  for (final width in oldWidths)
    predicted.add(predicted.last + width * oldPitch / 1000);
  final support = <int, double>{};
  var previousGap = -1;
  for (final i in eligible) {
    final g = _nearest(gaps, predicted[i]);
    if (g > previousGap && (gaps[g] - predicted[i]).abs() < oldPitch * .15) {
      support[i] = gaps[g];
      previousGap = g;
    }
  }
  final indices = support.keys.toList();
  final slopes = <double>[
    for (var k = 1; k < indices.length; k++)
      if (indices[k] == indices[k - 1] + 1 &&
          _han(cps[indices[k] - 2]) &&
          _han(cps[indices[k] - 1]) &&
          _han(cps[indices[k]]))
        support[indices[k]]! - support[indices[k - 1]]!,
  ]..sort();
  if (slopes.length < 6) return null;
  final pitch = slopes[slopes.length ~/ 2];
  if ((pitch / oldPitch - 1).abs() > .05) return null;
  final acquired = _frameGapSupport(recognition, cps, support, band, pitch);
  for (final e in acquired.entries) support.putIfAbsent(e.key, () => e.value);
  final stabilized = _stabilizeHanRunGaps(cps, support, gaps, pitch);
  // Recheck a CJK prefix from the untouched detection origin. A falsely wide
  // Latin prefix must not pull these observed characters backwards.
  for (var i = 1; i < n && !_ascii(cps[i - 1]); i++) {
    if (!eligible.contains(i) || support.containsKey(i)) continue;
    final target = box[0] + i * pitch;
    final g = _nearest(gaps, target);
    if ((gaps[g] - target).abs() < pitch * .15) support[i] = gaps[g];
  }
  // Confidence must cover each CJK run, not just a long suffix of the line.
  for (var start = 0; start < n;) {
    if (_ascii(cps[start])) {
      start++;
      continue;
    }
    var end = start + 1;
    while (end < n && !_ascii(cps[end])) end++;
    final expected = eligible.where((i) => i >= start && i <= end).toList();
    final matched = expected.where(support.containsKey).toList();
    if (expected.isNotEmpty &&
        (matched.length < expected.length * .7 ||
            expected.length < 6 && matched.length != expected.length))
      return null;
    if (expected.length >= 6 &&
        (matched.first > start + (end - start) * .3 ||
            matched.last < start + (end - start) * .7))
      return null;
    start = end;
  }
  if (eligible.first == 1 && !support.containsKey(1) ||
      eligible.last == n - 1 && !support.containsKey(n - 1))
    return null;
  final knots = <int, double>{0: box[0], ...support, n: predicted[n]};
  final order = knots.keys.toList()..sort();
  final xs = List<double>.filled(n + 1, 0);
  final family = seed['profile'] as String;
  final scales = <Map<String, dynamic>>[];
  for (var k = 1; k < order.length; k++) {
    final left = order[k - 1], right = order[k];
    final extent = knots[right]! - knots[left]!;
    if (extent <= 0) return null;
    var cjk = 0, nominal = 0.0, punctuation = false;
    for (var i = left; i < right; i++) {
      if (_spacingPunctuation(cps[i])) punctuation = true;
      if (_ascii(cps[i])) {
        nominal += latinNominalWidth1000(family, cps[i]) / 1000;
      } else {
        cjk++;
      }
    }
    // Compressed Chinese punctuation needs its own observed boundaries;
    // do not force a full em or absorb its width into a Latin scale.
    if (punctuation && right - left != 1) return null;
    if (punctuation) {
      xs[left] = knots[left]!;
      xs[right] = knots[right]!;
      continue;
    }
    final cjkPitch = nominal == 0 ? extent / cjk : pitch;
    // Two observed boundaries can each differ by the existing 0.10 pitch
    // bound. Use their combined uncertainty, rather than a new fitted limit.
    final uniformNeighbors =
        left > 0 && right < n && _han(cps[left - 1]) && _han(cps[right]);
    // Latin/punctuation side bearings can place a gap midpoint far from a
    // glyph origin. Their observed interval is valid even when it is wider
    // than a Han/Han interval; do not turn that bearing into a pitch error.
    if (nominal == 0 &&
        !punctuation &&
        uniformNeighbors &&
        (cjkPitch / pitch - 1).abs() > 2 * .10)
      return null;
    final latinPitch = nominal == 0 ? 0.0 : (extent - cjk * pitch) / nominal;
    if (nominal > 0 && latinPitch <= 0) return null;
    // A wholly observed Latin interval includes its real side bearings and
    // word padding, so its effective template scale is not a font-size ratio.
    // Keep the global ratio limits only when unobserved Han cells also need
    // to be inferred inside the interval.
    if (nominal > 0 &&
        cjk > 0 &&
        (latinPitch / pitch < .6 || latinPitch / pitch > 1.3))
      return null;
    xs[left] = knots[left]!;
    for (var i = left; i < right; i++) {
      xs[i + 1] =
          xs[i] +
          (_ascii(cps[i])
              ? latinNominalWidth1000(family, cps[i]) / 1000 * latinPitch
              : cjkPitch);
    }
    if (nominal > 0)
      scales.add({'start': left, 'end': right, 'scale': latinPitch / pitch});
  }
  final widths = [
    for (var i = 0; i < n; i++) ((xs[i + 1] - xs[i]) / pitch * 1000).round(),
  ];
  if (widths.any((w) => w <= 0 || w > 4000) || widths.toSet().length > 99)
    return null;
  return {
    'schema': 'ocrpdf.horizontal/1',
    'text': seed['text'],
    'origin_px': xs[0],
    'pitch_px': pitch,
    'profile': family,
    'model': 'scan-intervals',
    'interval_latin_scales': scales,
    'frame_disambiguated_boundaries': acquired.keys.toList(),
    'local_grid_boundaries': stabilized,
    'advances1000': widths,
    'fullwidth_indices': <int>[],
    'coverage': eligible.where(support.containsKey).length / eligible.length,
    'seed_rms_pitch': seed['rms_pitch'],
  };
}

List<double> _starts(double origin, double pitch, List<int> widths) {
  final result = <double>[origin];
  for (final width in widths) result.add(result.last + pitch * width / 1000);
  return result;
}

double _cutTolerance(List<int> cps, List<int> widths, double pitch, int i) {
  var left = i - 1, right = i;
  while (left > 0 && cps[left] == 32 && widths[left] <= 4) left--;
  while (right + 1 < cps.length && cps[right] == 32 && widths[right] <= 4) right++;
  return pitch * math.min(widths[left], widths[right]) / 1000 * .24;
}

List<int?> _inkCuts(
  _Band band, List<int> cps, List<int> widths, double pitch, List<double> starts,
) {
  final n = cps.length, cuts = List<int?>.filled(cps.length + 1, null);
  cuts[0] = band.left + band.ink.indexOf(true);
  cuts[n] = band.left + band.ink.lastIndexOf(true) + 1;
  for (var i = 1; i < n; i++) {
    final tolerance = _cutTolerance(cps, widths, pitch, i);
    double distance = double.infinity;
    for (final gap in band.gaps) {
      // Asymmetric side bearings put origins near either edge of an empty
      // interval. Its midpoint is not an observed character origin.
      final d = math.max(0.0, math.max(gap.start - starts[i], starts[i] - gap.end));
      if (d < tolerance && d < distance) {
        distance = d;
        cuts[i] = starts[i].round().clamp(gap.start, gap.end);
      }
    }
  }
  return cuts;
}

// Recover isolated missing cuts between two already supported neighbors.
// A bounded origin correction is encoded through adjacent CID advances, which
// is equivalent to an incremental TJ adjustment without inserting characters.
({List<int> widths, List<int> offsets})? _refineMicroSpacing(
  _Band band, List<int> cps, double origin, double pitch, List<int> widths,
  Set<int> fixedFullwidth,
) {
  final n = cps.length, starts = _starts(origin, pitch, widths);
  if (n > 99) return null;
  final cuts = _inkCuts(band, cps, widths, pitch, starts);
  final offsets = List<int>.filled(n + 1, 0);
  for (var i = 1; i < n; i++) {
    if (cuts[i] != null || cuts[i - 1] == null || cuts[i + 1] == null ||
        cps[i - 1] == 32 || cps[i] == 32 ||
        fixedFullwidth.contains(i - 1) || fixedFullwidth.contains(i)) continue;
    final left = cuts[i - 1]!, right = cuts[i + 1]!;
    final tolerance = _cutTolerance(cps, widths, pitch, i);
    final candidates = band.gaps.where((gap) {
      final d = math.max(0.0, math.max(gap.start - starts[i], starts[i] - gap.end));
      return gap.start > left && gap.end < right &&
          d < tolerance + pitch * .095;
    }).toList();
    if (candidates.length != 1) continue;
    final gap = candidates.single;
    final target = starts[i].clamp(gap.start.toDouble(), gap.end.toDouble());
    final correction = ((target - starts[i]) / pitch * 1000).round().clamp(-95, 95);
    final corrected = starts[i] + correction * pitch / 1000;
    final d = math.max(0.0, math.max(gap.start - corrected, corrected - gap.end));
    if (d >= tolerance) continue;
    // Blank cells cannot support a boundary. These checks are necessary, not
    // a proof of glyph identity; competing nearby gaps remain untouched.
    bool hasInk(int lo, int hi) {
      for (var x = math.max(band.left, lo);
          x < math.min(band.left + band.ink.length, hi); x++) {
        if (band.ink[x - band.left]) return true;
      }
      return false;
    }
    if (!hasInk(left, gap.start) || !hasInk(gap.end, right)) continue;
    offsets[i] = correction;
  }
  if (offsets.every((v) => v == 0)) return null;
  final next = [
    for (var i = 0; i < n; i++) widths[i] + offsets[i + 1] - offsets[i],
  ];
  if (next.any((v) => v <= 0 || v > 4000) ||
      [for (var i = 0; i < n; i++) (offsets[i + 1] - offsets[i]).abs()]
          .any((v) => v > 95)) return null;
  return (widths: next, offsets: offsets);
}

/// Segment the entire line at observed empty columns close to independently
/// fitted boundaries. Missing/ambiguous cuts keep full cells; no ink is clipped
/// to the old PDF character boxes. Spaces retain a selectable advance rectangle.
List<List<int>?> measureAlignedContours({
  required RgbImage image,
  required List<double> bboxPx,
  required String text,
  required double originPx,
  required double pitchPx,
  required List<int> advances1000,
}) {
  final cps = text.runes.toList(), n = cps.length;
  final band = _band(image, bboxPx);
  if (band == null || pitchPx <= 0 || advances1000.length != n)
    return List.filled(n, null);
  final starts = _starts(originPx, pitchPx, advances1000);
  final cuts = _inkCuts(band, cps, advances1000, pitchPx, starts);
  final result = <List<int>?>[];
  for (var i = 0; i < n; i++) {
    if (cps[i] == 32 || cuts[i] == null || cuts[i + 1] == null) {
      result.add(null);
      continue;
    }
    int? first, last;
    for (
      var x = math.max(band.left, cuts[i]!);
      x < math.min(band.left + band.ink.length, cuts[i + 1]!);
      x++
    ) {
      if (band.ink[x - band.left]) {
        first ??= x;
        last = x;
      }
    }
    if (first == null || last == null) {
      result.add(null);
      continue;
    }
    final left = ((first - starts[i]) / pitchPx * 1000 / 4).round() * 4;
    final right = ((last + 1 - starts[i]) / pitchPx * 1000 / 4).round() * 4;
    if (left < -250 || right > advances1000[i] + 250 || right - left < 20) {
      result.add(null);
    } else {
      result.add([left, right]);
    }
  }
  return result;
}
