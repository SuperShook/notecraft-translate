// Select horizontal advance profiles from the original scan's word gaps.
// Never measure ink inside existing character boxes: those boxes are the bug.
import 'dart:math' as math;

import '../pdf/font_coverage.dart';
import '../pdf/latin_font_profiles.dart';
import '../pdf/ttf_builder.dart';
import 'rgb_image.dart';

/// Null means retain existing layout. Upright ASCII prose with at least three
/// distinct word gaps can supply evidence; mixed scripts, full-width letters,
/// labels, tables with repeated spaces and ambiguous scans are unchanged.
String? inferLatinSpacing({
  required RgbImage image,
  required List<double> bboxPx,
  required String text,
  List<List<double>> neighborBboxes = const [],
}) {
  final cps = text.runes.toList();
  if (cps.any((cp) => cp < 32 || cp > 126) ||
      text.startsWith(' ') ||
      text.endsWith(' ') ||
      text.contains('  ')) {
    return null;
  }
  final spaces = cps.where((cp) => cp == 32).length;
  if (spaces < 3 || bboxPx.length != 4 || !bboxPx.every((v) => v.isFinite))
    return null;
  final x0 = bboxPx[0], y0 = bboxPx[1], x1 = bboxPx[2], y1 = bboxPx[3];
  final height = y1 - y0;
  if (height < 12 || x1 <= x0 || (x1 - x0) / height < 5) return null;
  // A nearby inline footnote/page label can be joined by the reader using the
  // previous character's width. Preserve that run's existing extraction gap.
  for (final box in neighborBboxes) {
    if (box.length != 4 || !box.every((v) => v.isFinite)) continue;
    final otherHeight = box[3] - box[1];
    final gap = box[0] - x1;
    if (otherHeight > 0 &&
        otherHeight < height * .75 &&
        box[2] - box[0] < height * 3 &&
        gap >= 0 &&
        gap < height * .75 &&
        (box[1] + box[3]) / 2 >= y0 &&
        (box[1] + box[3]) / 2 <= y1) {
      return null;
    }
  }
  final left = math.max(0, x0.floor()),
      right = math.min(image.width, x1.ceil());
  final top = math.max(0, y0.floor()),
      bottom = math.min(image.height, y1.ceil());
  if (right <= left || bottom <= top) return null;

  final gaps = <double>[];
  int? start;
  for (var x = left; x <= right; x++) {
    var ink = x == right;
    if (!ink) {
      for (var y = top; y < bottom; y++) {
        final at = (y * image.width + x) * 3;
        if (image.rgb[at] * 299 +
                image.rgb[at + 1] * 587 +
                image.rgb[at + 2] * 114 <
            150000) {
          ink = true;
          break;
        }
      }
    }
    if (!ink) {
      start ??= x;
    } else if (start != null) {
      if (start > left && x < right && x - start > height * .13) {
        gaps.add((start + x) / 2);
      }
      start = null;
    }
  }
  if (gaps.length < spaces) return null;

  double score(FontMetrics metrics) {
    final widths = [for (final cp in cps) metrics.width1000Of(cp)];
    final total = widths.fold<int>(0, (a, b) => a + b);
    var advance = 0;
    final targets = <double>[];
    for (var i = 0; i < cps.length; i++) {
      if (cps[i] == 32) {
        targets.add(x0 + (advance + widths[i] / 2) / total * (x1 - x0));
      }
      advance += widths[i];
    }
    // Ordered one-to-one matching: an attractive gap cannot explain multiple
    // spaces, and a missing/extra OCR word cannot silently reorder anchors.
    var previous = List<double>.filled(gaps.length + 1, 0);
    for (final target in targets) {
      final current = List<double>.filled(gaps.length + 1, double.infinity);
      for (var j = 1; j <= gaps.length; j++) {
        final error = (gaps[j - 1] - target) / height;
        current[j] = math.min(current[j - 1], previous[j - 1] + error * error);
      }
      previous = current;
    }
    return math.sqrt(previous.last / targets.length);
  }

  final baseline = score(staticFontMetrics);
  String? best;
  var bestScore = baseline;
  for (final entry in latinFontProfiles.entries) {
    final candidate = score(entry.value);
    if (candidate < bestScore) {
      best = entry.key;
      bestScore = candidate;
    }
  }
  // Require both absolute fit and a material gain over equal advances.
  if (bestScore > .16 ||
      bestScore >= baseline * .75 ||
      baseline - bestScore < .045)
    return null;
  return best;
}

/// Require a consistent page-level spacing family. Minority votes remain at
/// baseline rather than alternating font resources on weak local evidence.
void retainDominantLatinSpacing(List<Map<String, dynamic>> spans) {
  final votes = <String, int>{};
  for (final span in spans) {
    final profile = span['text_layer_spacing'];
    if (profile is String && latinFontProfiles.containsKey(profile)) {
      votes[profile] = (votes[profile] ?? 0) + 1;
    }
  }
  final total = votes.values.fold<int>(0, (a, b) => a + b);
  String? dominant;
  for (final entry in votes.entries) {
    if (entry.value >= 3 && entry.value >= total * .6) dominant = entry.key;
  }
  for (final span in spans) {
    if (span['text_layer_spacing'] != dominant)
      span.remove('text_layer_spacing');
  }
}
