// Capability probe for Windows handwriting / OCR, implemented as REAL
// dart:ffi WinRT calls.
//
// Design notes
// ------------
// * Primary path is genuine FFI (RoActivateInstance / RoGetActivationFactory +
//   vtable calls). No subprocess, no dependency on the `win32` package.
// * Every vtable slot below comes from the WinRT metadata declaration order
//   (confirmed with .NET reflection on this machine), not from guesswork:
//     IOcrEngineStatics        6 get_MaxImageDimension
//                              7 get_AvailableRecognizerLanguages
//     IInkRecognizerContainer  6 SetDefaultRecognizer 7 RecognizeAsync
//                              8 GetRecognizers
//     IInkRecognizer           6 get_Name
//     IVectorView<T>           6 GetAt  7 get_Size
//     ILanguage                6 get_LanguageTag 7 get_DisplayName
//                              8 get_NativeName
// * A PowerShell fallback exists for environments where FFI is unavailable
//   (see _probeHandwritingViaPowerShell). It is clearly NOT equivalent - see
//   the doc comment there for the cost.
//
// IMPORTANT observed fact: PowerShell 7 (pwsh) CANNOT load these WinRT types
// ("Unable to find type [Windows.Media.Ocr.OcrEngine,...ContentType=
// WindowsRuntime]"). Only Windows PowerShell 5.1 can. The fallback therefore
// explicitly invokes powershell.exe from System32.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'winrt/winrt_core.dart';

/// {5bffa85a-3384-3540-9940-699120d428a8} - Windows.Media.Ocr.IOcrEngineStatics
const iidIOcrEngineStatics = '{5bffa85a-3384-3540-9940-699120d428a8}';

/// {a74d9a31-8047-4698-a912-f82a5085012f} - IInkRecognizerContainer
const iidIInkRecognizerContainer = '{a74d9a31-8047-4698-a912-f82a5085012f}';

/// {077ccea3-904d-442a-b151-aaca3631c43b} - IInkRecognizer
const iidIInkRecognizer = '{077ccea3-904d-442a-b151-aaca3631c43b}';

/// {ea79a752-f7c2-4265-b1bd-c4dec4e4f080} - Windows.Globalization.ILanguage
const iidILanguage = '{ea79a752-f7c2-4265-b1bd-c4dec4e4f080}';

/// User-visible instructions for enabling a missing handwriting pack.
const String kHandwritingInstallGuidance = '打开 设置 → 时间和语言 → 语言和区域 → '
    '中文(简体) → 语言功能，勾选并下载「手写」功能包；安装后重启本应用即可使用手写转文字。'
    '（英文手写请对 English (United States) 执行同样操作）';

/// Result of a capability probe.
class InkProbeResult {
  const InkProbeResult({
    required this.supported,
    required this.languages,
    required this.missing,
    required this.backend,
    this.rawNames = const <String>[],
    this.detail,
  });

  /// True when at least one handwriting recognizer is installed.
  final bool supported;

  /// BCP-47 language tags that can be recognized.
  final List<String> languages;

  /// What is missing, human readable (empty when [supported]).
  final String missing;

  /// Which mechanism produced this result: 'ffi' or 'powershell-fallback'.
  final String backend;

  /// Recognizer display names as reported by Windows.
  final List<String> rawNames;

  /// Diagnostic detail (exit codes, stderr, raw HRESULTs).
  final String? detail;

  Map<String, Object?> toJson() => <String, Object?>{
        'supported': supported,
        'languages': languages,
        'missing': missing,
        'backend': backend,
        'rawNames': rawNames,
        if (detail != null) 'detail': detail,
      };

  @override
  String toString() => 'InkProbeResult(supported=$supported, languages=$languages, '
      'backend=$backend${missing.isEmpty ? '' : ', missing=$missing'})';
}

/// Probes Windows handwriting (ink) and OCR language capability.
class InkProbe {
  InkProbe._();

  /// Probes installed *handwriting* recognizers via real FFI.
  ///
  /// Never throws: any failure degrades to the PowerShell fallback or to an
  /// unsupported result carrying the error text.
  static Future<InkProbeResult> probeHandwriting() async {
    if (!Platform.isWindows) {
      return const InkProbeResult(
        supported: false,
        languages: <String>[],
        missing: '手写识别依赖 Windows 的 Windows.UI.Input.Inking WinRT API，'
            '当前系统不是 Windows。',
        backend: 'ffi',
      );
    }

    final ffiResult = _probeHandwritingViaFfi();
    if (ffiResult != null) return ffiResult;

    return _probeHandwritingViaPowerShell();
  }

  /// Probes installed OCR languages (Windows.Media.Ocr.OcrEngine).
  static Future<List<String>> probeOcrLanguages() async {
    if (!Platform.isWindows) return const <String>[];
    return _probeOcrLanguagesViaFfi() ?? const <String>[];
  }

  // -------------------------------------------------------------------------
  // FFI paths
  // -------------------------------------------------------------------------

  static InkProbeResult? _probeHandwritingViaFfi() {
    try {
      if (!Winrt.init()) return null;

      final clsid = hstringFromString('Windows.UI.Input.Inking.InkRecognizerContainer');
      final inst = calloc<Pointer<NativeType>>();
      final hrActivate = Winrt.roActivateInstance(clsid, inst);
      Winrt.deleteString(clsid);
      if (hrActivate < 0 || inst.value == nullptr) {
        calloc.free(inst);
        return null;
      }

      final iid = guidFromString(iidIInkRecognizerContainer);
      final container = calloc<Pointer<NativeType>>();
      final hrQi = Winrt.queryInterface(inst.value, iid.cast(), container);
      Winrt.release(inst.value);
      calloc.free(inst);
      calloc.free(iid);
      if (hrQi < 0 || container.value == nullptr) {
        calloc.free(container);
        return null;
      }

      // slot 8 == GetRecognizers -> IVectorView<InkRecognizer>
      final vec = calloc<Pointer<NativeType>>();
      final hrGet = Winrt.callGetObjectProperty(container.value, 8, vec);
      Winrt.release(container.value);
      calloc.free(container);
      if (hrGet < 0 || vec.value == nullptr) {
        calloc.free(vec);
        return null;
      }

      final names = _readRecognizerNames(vec.value);
      Winrt.release(vec.value);
      calloc.free(vec);

      final langs = <String>{};
      for (final n in names) {
        final tag = _tagFromName(n);
        if (tag != null) langs.add(tag);
      }
      return InkProbeResult(
        supported: names.isNotEmpty,
        languages: langs.toList()..sort(),
        missing: names.isEmpty ? kHandwritingInstallGuidance : '',
        backend: 'ffi',
        rawNames: names,
      );
    } on Object catch (e) {
      return InkProbeResult(
        supported: false,
        languages: const <String>[],
        missing: kHandwritingInstallGuidance,
        backend: 'ffi',
        detail: 'FFI probe threw: $e',
      );
    }
  }

  /// Reads IVectorView<InkRecognizer> into a list of display names.
  static List<String> _readRecognizerNames(Pointer<NativeType> vector) {
    final names = <String>[];
    final size = Winrt.callVectorSize(vector);
    if (size == null) return names;
    final iid = guidFromString(iidIInkRecognizer);
    for (var i = 0; i < size; i++) {
      final item = calloc<Pointer<NativeType>>();
      final hrAt = Winrt.callVectorGetAt(vector, i, item);
      if (hrAt >= 0 && item.value != nullptr) {
        final rec = calloc<Pointer<NativeType>>();
        final hrQi = Winrt.queryInterface(item.value, iid.cast(), rec);
        if (hrQi >= 0 && rec.value != nullptr) {
          final name = Winrt.callGetHstringProperty(rec.value, 6);
          if (name != null) names.add(name);
          Winrt.release(rec.value);
        }
        calloc.free(rec);
        Winrt.release(item.value);
      }
      calloc.free(item);
    }
    calloc.free(iid);
    return names;
  }

  static List<String>? _probeOcrLanguagesViaFfi() {
    try {
      if (!Winrt.init()) return null;
      final clsid = hstringFromString('Windows.Media.Ocr.OcrEngine');
      final iid = guidFromString(iidIOcrEngineStatics);
      final factory = calloc<Pointer<NativeType>>();
      final hr = Winrt.roGetActivationFactory(clsid, iid.cast(), factory);
      Winrt.deleteString(clsid);
      calloc.free(iid);
      if (hr < 0 || factory.value == nullptr) {
        calloc.free(factory);
        return null;
      }
      // slot 7 == get_AvailableRecognizerLanguages -> IVectorView<Language>
      final vec = calloc<Pointer<NativeType>>();
      final hrGet = Winrt.callGetObjectProperty(factory.value, 7, vec);
      Winrt.release(factory.value);
      calloc.free(factory);
      if (hrGet < 0 || vec.value == nullptr) {
        calloc.free(vec);
        return null;
      }
      final tags = <String>[];
      final size = Winrt.callVectorSize(vec.value);
      if (size != null) {
        final langIid = guidFromString(iidILanguage);
        for (var i = 0; i < size; i++) {
          final item = calloc<Pointer<NativeType>>();
          if (Winrt.callVectorGetAt(vec.value, i, item) >= 0 && item.value != nullptr) {
            final lang = calloc<Pointer<NativeType>>();
            if (Winrt.queryInterface(item.value, langIid.cast(), lang) >= 0 &&
                lang.value != nullptr) {
              final tag = Winrt.callGetHstringProperty(lang.value, 6);
              if (tag != null) tags.add(tag);
              Winrt.release(lang.value);
            }
            calloc.free(lang);
            Winrt.release(item.value);
          }
          calloc.free(item);
        }
        calloc.free(langIid);
      }
      Winrt.release(vec.value);
      calloc.free(vec);
      return tags;
    } on Object {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // PowerShell fallback
  // -------------------------------------------------------------------------

  /// FALLBACK ONLY. Shells out to Windows PowerShell 5.1 and parses stdout.
  ///
  /// Costs, stated plainly:
  ///  * ~200-400 ms process start per call; unusable for interactive probing.
  ///  * Requires powershell.exe under System32; breaks on locked-down or
  ///    trimmed images.
  ///  * Returns text, not objects - anything richer than a language list has
  ///    to be re-parsed from stdout.
  ///  * Cannot run at all from a sandboxed context that forbids subprocess
  ///    pipes (which is exactly the case in some CI/dev sandboxes).
  /// Prefer the FFI path; this exists so a broken FFI load still yields an
  /// answer instead of a crash.
  static Future<InkProbeResult> _probeHandwritingViaPowerShell() async {
    const psExe = r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe';
    const script = r'''
$null = [Windows.UI.Input.Inking.InkRecognizerContainer,Windows.UI.Input.Inking,ContentType=WindowsRuntime]
$c = New-Object Windows.UI.Input.Inking.InkRecognizerContainer
foreach ($r in @($c.GetRecognizers())) { "RECOGNIZER: " + $r.Name }
''';
    try {
      final result = await Process.run(psExe, <String>['-NoProfile', '-Command', script]);
      final stdout = (result.stdout ?? '').toString();
      final names = <String>[];
      for (final line in const LineSplitter().convert(stdout)) {
        final t = line.trim();
        if (t.startsWith('RECOGNIZER:')) {
          names.add(t.substring('RECOGNIZER:'.length).trim());
        }
      }
      final langs = <String>{};
      for (final n in names) {
        final tag = _tagFromName(n);
        if (tag != null) langs.add(tag);
      }
      return InkProbeResult(
        supported: names.isNotEmpty,
        languages: langs.toList()..sort(),
        missing: names.isEmpty ? kHandwritingInstallGuidance : '',
        backend: 'powershell-fallback',
        rawNames: names,
        detail: 'exit=${result.exitCode} stderr=${(result.stderr ?? '').toString().trim()}',
      );
    } on Object catch (e) {
      return InkProbeResult(
        supported: false,
        languages: const <String>[],
        missing: kHandwritingInstallGuidance,
        backend: 'powershell-fallback',
        detail: 'PowerShell fallback failed: $e',
      );
    }
  }

  /// Maps a Windows recognizer display name to a BCP-47 tag.
  ///
  /// Windows only exposes a localised display name here (there is no language
  /// tag property on InkRecognizer), so this is necessarily a heuristic:
  /// 'Microsoft 中文(简体)手写识别器' -> zh-Hans-CN, 'Microsoft English (US)
  /// Handwriting Recognizer' -> en-US. Returns null when unrecognised, in
  /// which case the caller still sees the recognizer in [InkProbeResult.rawNames].
  static String? _tagFromName(String name) {
    final n = name.toLowerCase();
    if (n.contains('中文') || n.contains('chinese')) {
      final traditional = n.contains('繁') || n.contains('traditional') || n.contains('hant');
      return traditional ? 'zh-Hant-TW' : 'zh-Hans-CN';
    }
    if (n.contains('canada') || n.contains('en-ca')) return 'en-CA';
    if (n.contains('english')) return 'en-US';
    return null;
  }
}
