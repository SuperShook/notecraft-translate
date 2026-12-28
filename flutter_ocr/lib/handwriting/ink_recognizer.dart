// Public facade: turn app-collected vector ink into text.
//
// Holds an ordered list of backends; the first backend that reports capability
// for the requested language wins. When no backend can serve the request the
// result carries a HandwritingUnavailable with user-visible Chinese install
// guidance, so the UI can show instructions instead of failing silently.
library;

import 'ink_backend.dart';
import 'ink_probe.dart';
import 'ink_types.dart';
import 'winrt_ink_backend.dart';

class InkRecognizer {
  InkRecognizer({List<InkBackend>? backends})
      : _backends = backends ?? <InkBackend>[WinrtInkBackend()];

  final List<InkBackend> _backends;

  List<InkBackend> get backends => List.unmodifiable(_backends);

  /// Probes each backend in order; returns the first usable one.
  Future<HandwritingCapability> probe({String languageTag = 'zh-Hans-CN'}) async {
    HandwritingCapability? first;
    for (final b in _backends) {
      final c = await b.probe();
      first ??= c;
      if (c.supported && c.supports(languageTag)) return c;
    }
    return first ??
        HandwritingCapability(
          supported: false,
          languages: const <String>[],
          backendName: 'none',
          missing: kHandwritingInstallGuidance,
          detail: 'no backends registered',
        );
  }

  /// Recognizes [strokes], trying each backend in order.
  ///
  /// Never throws for expected conditions; returns the last
  /// HandwritingUnavailable when every backend declines.
  Future<RecognitionResult> recognize(
    List<InkStroke> strokes, {
    String languageTag = 'zh-Hans-CN',
  }) async {
    if (strokes.isEmpty || strokes.every((s) => s.isEmpty)) {
      return RecognitionResult.unavailable(HandwritingUnavailable(
        reason: HandwritingUnavailableReason.emptyInput,
        message: 'no ink strokes supplied',
      ));
    }
    RecognitionResult? last;
    for (final b in _backends) {
      final r = await b.recognize(strokes, languageTag: languageTag);
      if (r.isAvailable) return r;
      last = r;
    }
    return last ??
        RecognitionResult.unavailable(HandwritingUnavailable(
          reason: HandwritingUnavailableReason.platformUnsupported,
          message: 'no handwriting backend registered',
          installGuidance: kHandwritingInstallGuidance,
        ));
  }
}
