// Backend abstraction for handwriting recognition.
//
// The point of this seam: the app must not care whether text came from the
// local WinRT ink recognizer, a future cloud API, or nothing at all. A backend
// that cannot run says so through [HandwritingUnavailable] instead of throwing.
library;

import 'ink_types.dart';

/// Contract every handwriting backend implements.
abstract class InkBackend {
  /// Stable, human-readable name, e.g. `WinRT InkRecognizerContainer`.
  String get name;

  /// Probes whether this backend can actually run here. Cheap enough to call
  /// on startup; must never throw.
  Future<HandwritingCapability> probe();

  /// Recognizes [strokes].
  ///
  /// Returns a result whose [RecognitionResult.unavailable] is set when the
  /// backend cannot serve the request. Implementations must not throw for
  /// expected conditions (no recognizer, empty input, missing OS feature).
  Future<RecognitionResult> recognize(
    List<InkStroke> strokes, {
    String languageTag = 'zh-Hans-CN',
  });
}

/// What a backend reported about the local machine.
class HandwritingCapability {
  const HandwritingCapability({
    required this.supported,
    required this.languages,
    required this.backendName,
    this.missing = '',
    this.detail,
  });

  /// True when at least one recognizer is actually installed.
  final bool supported;

  /// Language tags that can be recognized, e.g. `zh-Hans-CN`, `en-US`.
  final List<String> languages;

  /// Which backend produced this report.
  final String backendName;

  /// Human-readable description of what is missing (empty when [supported]).
  final String missing;

  /// Raw diagnostic detail (HRESULTs, runtime class names) for logs.
  final String? detail;

  /// True when [tag] is recognized. Matching is case-insensitive and treats
  /// `zh-CN` / `zh-Hans-CN` / `zh-Hans` as equivalent.
  bool supports(String tag) {
    final want = _normalize(tag);
    if (want.isEmpty) return false;
    for (final l in languages) {
      final got = _normalize(l);
      if (got == want) return true;
      // Prefix match on the subtag chain: zh-Hans-CN satisfies zh-Hans.
      if (got.startsWith('$want-')) return true;
      if (want.startsWith('$got-')) return true;
    }
    return false;
  }

  /// Normalizes a BCP-47 tag so Windows-style tags and common aliases compare
  /// equal: `zh-CN`, `zh-Hans` and `zh` all mean `zh-Hans-CN` here.
  static String _normalize(String tag) {
    final t = tag.trim().toLowerCase();
    const aliases = <String, String>{
      'zh-cn': 'zh-hans-cn',
      'zh-hans': 'zh-hans-cn',
      'zh': 'zh-hans-cn',
      'zh-tw': 'zh-hant-tw',
      'zh-hant': 'zh-hant-tw',
      'en': 'en-us',
    };
    return aliases[t] ?? t;
  }

  Map<String, Object?> toJson() => {
        'supported': supported,
        'languages': languages,
        'backendName': backendName,
        'missing': missing,
      };

  @override
  String toString() =>
      'HandwritingCapability($backendName: supported=$supported, languages=$languages'
      '${missing.isEmpty ? '' : ', missing="$missing"'})';
}
