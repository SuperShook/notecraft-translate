// WinRT-backed handwriting backend.
//
// probe() is REAL: it calls Windows.UI.Input.Inking.InkRecognizerContainer
// through dart:ffi and reports the recognizers actually installed.
//
// recognize() is deliberately NOT wired up, and says so through
// HandwritingUnavailable rather than returning invented text. See
// [_recognitionBlocker] for exactly what is missing and why.
library;

import 'ink_backend.dart';
import 'ink_probe.dart';
import 'ink_types.dart';

class WinrtInkBackend implements InkBackend {
  WinrtInkBackend();

  @override
  String get name => 'WinRT InkRecognizerContainer';

  @override
  Future<HandwritingCapability> probe() async {
    final r = await InkProbe.probeHandwriting();
    return HandwritingCapability(
      supported: r.supported,
      languages: r.languages,
      backendName: r.backend == 'ffi' ? name : '$name (via ${r.backend})',
      missing: r.missing,
      detail: r.detail ?? (r.rawNames.isEmpty ? null : 'raw: ${r.rawNames.join(' | ')}'),
    );
  }

  @override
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

    final capability = await probe();
    if (!capability.supported) {
      return RecognitionResult.unavailable(HandwritingUnavailable(
        reason: HandwritingUnavailableReason.recognizerMissing,
        message: 'no Windows handwriting recognizer installed',
        installGuidance:
            capability.missing.isEmpty ? kHandwritingInstallGuidance : capability.missing,
        detail: capability.detail,
      ));
    }
    if (!capability.supports(languageTag)) {
      return RecognitionResult.unavailable(HandwritingUnavailable(
        reason: HandwritingUnavailableReason.recognizerMissing,
        message: 'no recognizer for $languageTag '
            '(have ${capability.languages.join(', ')})',
        installGuidance: kHandwritingInstallGuidance,
        detail: capability.detail,
      ));
    }

    // Capability is present, but turning strokes into text needs WinRT objects
    // we cannot yet construct from Dart. Report honestly instead of guessing.
    return RecognitionResult.unavailable(HandwritingUnavailable(
      reason: HandwritingUnavailableReason.backendError,
      message: 'stroke->text conversion not implemented in the WinRT backend',
      detail: _recognitionBlocker(),
    ));
  }

  /// Documents precisely what blocks the recognition call.
  static String _recognitionBlocker() =>
      'InkRecognizerContainer.RecognizeAsync(InkStrokeContainer, target) needs an '
      'InkStrokeContainer filled with InkStrokes. Building one goes through '
      'InkStrokeBuilder.CreateStrokeFromInkPoints(IIterable<InkPoint>, Matrix3x2), '
      'which needs a COM object exposing IIterable<InkPoint> plus InkPoint '
      'instances - both require *parameterized* interface IIDs (PIIDs). Those '
      'come from RoGetParameterizedTypeInstanceIID, which takes a native '
      'metadata-locator callback. A pure-Dart MD5 reimplementation of the PIID '
      'signature was tried and did NOT reproduce the IIDs this machine reports '
      '(measured IVectorView<InkRecognizer> = '
      '{8eadfa4f-27ef-5a5d-b0b8-7fd5c0ce6b39} vs computed '
      '{6ba512bb-45b6-5c27-99f7-635542f2823c}). Capability probing does not need '
      'PIIDs and is unaffected.';
}
