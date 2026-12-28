// Data types for the handwriting recognition layer.
//
// Deliberately has no dependency on `dart:ui` / Flutter so the pure Dart parts
// (tests, tooling) can use these types without a Flutter binding.
library;

import 'dart:math' as math;

/// A single sampled point of a pen stroke.
class InkPoint {
  const InkPoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.tiltX = 0.0,
    this.tiltY = 0.0,
    this.timestampMs = 0,
  });

  /// X coordinate. Units are whatever the capture surface uses (logical px).
  final double x;

  /// Y coordinate, same unit as [x].
  final double y;

  /// Pen pressure, normalized 0.0 .. 1.0.
  final double pressure;

  /// Tilt along X in radians.
  final double tiltX;

  /// Tilt along Y in radians.
  final double tiltY;

  /// Milliseconds since the start of the stroke.
  final int timestampMs;

  Map<String, Object?> toJson() => {
        'x': x,
        'y': y,
        'pressure': pressure,
        'tiltX': tiltX,
        'tiltY': tiltY,
        'timestampMs': timestampMs,
      };

  @override
  String toString() => 'InkPoint($x, $y, p=$pressure)';
}

/// One pen stroke: an ordered list of sampled [InkPoint]s.
class InkStroke {
  const InkStroke(this.points);

  /// Ordered sample points; may be empty.
  final List<InkPoint> points;

  int get length => points.length;

  bool get isEmpty => points.isEmpty;

  /// Bounding box of the stroke, or null when empty.
  ({double left, double top, double right, double bottom})? get bounds {
    if (points.isEmpty) return null;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final p in points) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    return (left: minX, top: minY, right: maxX, bottom: maxY);
  }

  /// Total pen-down length of the stroke.
  double get pathLength {
    if (points.length < 2) return 0.0;
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      total += math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
    }
    return total;
  }

  @override
  String toString() => 'InkStroke(${points.length} points)';
}

/// Why a handwriting backend refused to run.
enum HandwritingUnavailableReason {
  /// This build cannot host the backend at all (wrong OS, or the WinRT
  /// plumbing failed to load).
  platformUnsupported,

  /// The OS exposes the API but no recognizer is installed for the requested
  /// language.
  recognizerMissing,

  /// The backend exists but this call failed; see [detail].
  backendError,

  /// No strokes were supplied.
  emptyInput,
}

/// Returned instead of text when the backend cannot run.
///
/// Carries a user-visible [installGuidance] string (Chinese) explaining how to
/// enable the missing capability, so callers must surface it rather than
/// silently dropping the request.
class HandwritingUnavailable {
  const HandwritingUnavailable({
    required this.reason,
    required this.message,
    this.installGuidance,
    this.detail,
  });

  final HandwritingUnavailableReason reason;

  /// Short developer-facing message (English, for logs).
  final String message;

  /// User-visible Chinese instructions, or null when there is nothing the user
  /// can install.
  final String? installGuidance;

  /// Underlying error text (HRESULT, exception), for diagnostics.
  final String? detail;

  @override
  String toString() =>
      'HandwritingUnavailable(${reason.name}): $message${detail == null ? '' : ' [$detail]'}';
}

/// One recognition candidate.
class RecognitionAlternative {
  const RecognitionAlternative(this.text, {this.confidence});

  final String text;

  /// 0.0 .. 1.0, or null when the backend does not report confidence.
  final double? confidence;

  @override
  String toString() => 'RecognitionAlternative("$text", conf=$confidence)';
}

/// The outcome of one recognition request.
///
/// Exactly one of [result] / [unavailable] is non-null.
class RecognitionResult {
  const RecognitionResult.success({
    required this.text,
    this.alternatives = const [],
    this.confidence,
    this.backendName,
  })  : unavailable = null;

  const RecognitionResult.unavailable(HandwritingUnavailable u)
      : text = '',
        alternatives = const [],
        confidence = null,
        backendName = null,
        unavailable = u;

  /// Best guess text. Empty when unavailable.
  final String text;

  /// Other candidates, best first, excluding [text] when it repeats.
  final List<RecognitionAlternative> alternatives;

  /// 0.0 .. 1.0 for the top candidate, or null when unreported.
  final double? confidence;

  /// Which backend produced this (e.g. `WinRT InkRecognizerContainer`).
  final String? backendName;

  /// Non-null when the backend could not run.
  final HandwritingUnavailable? unavailable;

  bool get isAvailable => unavailable == null;

  @override
  String toString() => isAvailable
      ? 'RecognitionResult("$text", ${alternatives.length} alts, conf=$confidence)'
      : 'RecognitionResult(unavailable: ${unavailable!.reason.name})';
}
