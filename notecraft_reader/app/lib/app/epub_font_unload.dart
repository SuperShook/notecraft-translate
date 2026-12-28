import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../legacy/epub_engine/epub_fonts.dart';

typedef _UnloadNative = Int32 Function(Pointer<Utf8> family);
typedef _UnloadDart = int Function(Pointer<Utf8> family);
typedef _CounterNative = Int64 Function();
typedef _CounterDart = int Function();

/// Optional symbols exported only by the customized Flutter Windows engine.
/// Stock Flutter has none of them; lookup fails and the reader keeps the old
/// load-only font cache.
class NativeFontUnloadProbe {
  NativeFontUnloadProbe._(
    this._unload,
    this._retainedBytes,
    this._retainedBuffers,
    this._typefaces,
    this._gpuCachePurge,
  );

  final _UnloadDart _unload;
  final _CounterDart _retainedBytes;
  final _CounterDart _retainedBuffers;
  final _CounterDart _typefaces;
  final _CounterDart? _gpuCachePurge;

  int get retainedBytes => _retainedBytes();
  int get retainedBuffers => _retainedBuffers();
  int get dynamicTypefaces => _typefaces();

  /// Drop GPU text strikes/glyph atlases holding retired fonts. Runs on the
  /// raster thread through Flutter's low-memory notification.
  void requestGpuCachePurge() {
    _gpuCachePurge?.call();
  }

  static _CounterDart? _optionalCounter(
    DynamicLibrary lib,
    String name,
  ) {
    try {
      return lib.lookupFunction<_CounterNative, _CounterDart>(name);
    } on ArgumentError {
      return null;
    }
  }

  bool unload(String family) {
    final Pointer<Utf8> ptr = family.toNativeUtf8();
    try {
      return _unload(ptr) != 0;
    } finally {
      malloc.free(ptr);
    }
  }

  /// [libraryPath] defaults to the packaged engine DLL; tests of the same
  /// exported symbols may name the custom `flutter_tester.exe` instead.
  static NativeFontUnloadProbe? open({String? libraryPath}) {
    if (!Platform.isWindows && !Platform.isAndroid && libraryPath == null) {
      return null;
    }
    try {
      final DynamicLibrary lib = DynamicLibrary.open(
        libraryPath ??
            (Platform.isAndroid ? 'libflutter.so' : 'flutter_windows.dll'),
      );
      return NativeFontUnloadProbe._(
        lib.lookupFunction<_UnloadNative, _UnloadDart>(
          'FlutterDesktopUnloadDynamicFontFamily',
        ),
        lib.lookupFunction<_CounterNative, _CounterDart>(
          'FlutterDesktopRetainedDynamicFontBytes',
        ),
        lib.lookupFunction<_CounterNative, _CounterDart>(
          'FlutterDesktopRetainedDynamicFontBuffers',
        ),
        lib.lookupFunction<_CounterNative, _CounterDart>(
          'FlutterDesktopDynamicTypefaceCount',
        ),
        _optionalCounter(
          lib,
          'FlutterDesktopNotifyLowMemoryCachePurge',
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Installs the custom-engine unload bridge when present. Safe on stock Flutter.
NativeFontUnloadProbe? installNativeEpubFontUnload() {
  final NativeFontUnloadProbe? probe = NativeFontUnloadProbe.open();
  if (probe == null) return null;
  EpubProcessFontCache.shared.unloader = probe.unload;
  EpubProcessFontCache.shared.nativeRetainedFontBytes = () => probe.retainedBytes;
  EpubProcessFontCache.shared.nativeRetainedFontBuffers =
      () => probe.retainedBuffers;
  EpubProcessFontCache.shared.nativeDynamicTypefaces =
      () => probe.dynamicTypefaces;
  EpubProcessFontCache.shared.nativeGpuCachePurge = probe.requestGpuCachePurge;
  return probe;
}
