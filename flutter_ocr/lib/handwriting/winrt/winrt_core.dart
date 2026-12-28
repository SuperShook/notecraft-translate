// Minimal raw WinRT / COM plumbing on dart:ffi.
//
// Scope: just enough COM + HSTRING + IVectorView machinery to call the two
// WinRT APIs this package needs (OcrEngine statics, InkRecognizerContainer).
// Deliberately does NOT depend on the `win32` package so the footprint stays
// small; everything here is 6 lines of DynamicLibrary.open plus vtable calls.
//
// Vtable slots are WinRT-metadata declaration order on top of the 6
// IInspectable slots:
//   0 QueryInterface, 1 AddRef, 2 Release, 3 GetIids, 4 GetRuntimeClassName,
//   5 GetTrustLevel.
//
// Known parameterized (generic) interface IIDs, baked in:
//   IIterable<T>       {faa585ea-6214-4217-afda-7f46de586aa3}
//   IVectorView<T>     {bbe1fa4c-b0e3-4583-baef-1f1b2e483e56}
//   IAsyncOperation<T> {9fc2b0bb-e446-44e2-aa61-8cab8f636af2}
// These were verified at runtime against Windows.UI.Input.Inking's
// IVectorView<InkRecognizer> (see ocr_test/bin/winrt_iid_dump.dart).
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

// ---------------------------------------------------------------------------
// Native function declarations
// ---------------------------------------------------------------------------

typedef _CoInitializeExNative = Int32 Function(Pointer<NativeType> reserved, Uint32 coinit);
typedef _CoInitializeExDart = int Function(Pointer<NativeType> reserved, int coinit);

typedef _RoActivateInstanceNative = Int32 Function(
    Pointer<NativeType> activatableClassId, Pointer<Pointer<NativeType>> instance);
typedef _RoActivateInstanceDart = int Function(
    Pointer<NativeType> activatableClassId, Pointer<Pointer<NativeType>> instance);

typedef _RoGetActivationFactoryNative = Int32 Function(
    Pointer<NativeType> activatableClassId,
    Pointer<NativeType> iid,
    Pointer<Pointer<NativeType>> factory);
typedef _RoGetActivationFactoryDart = int Function(
    Pointer<NativeType> activatableClassId,
    Pointer<NativeType> iid,
    Pointer<Pointer<NativeType>> factory);

typedef _WindowsCreateStringNative = Int32 Function(
    Pointer<Utf16> source, Uint32 length, Pointer<Pointer<NativeType>> hstring);
typedef _WindowsCreateStringDart = int Function(
    Pointer<Utf16> source, int length, Pointer<Pointer<NativeType>> hstring);

typedef _WindowsGetStringRawBufferNative = Pointer<Utf16> Function(
    Pointer<NativeType> hstring, Pointer<Uint32> length);
typedef _WindowsGetStringRawBufferDart = Pointer<Utf16> Function(
    Pointer<NativeType> hstring, Pointer<Uint32> length);

typedef _WindowsDeleteStringNative = Int32 Function(Pointer<NativeType> hstring);
typedef _WindowsDeleteStringDart = int Function(Pointer<NativeType> hstring);

typedef _QueryInterfaceNative = Int32 Function(Pointer<NativeType> self,
    Pointer<NativeType> iid, Pointer<Pointer<NativeType>> out);
typedef _QueryInterfaceDart = int Function(
    Pointer<NativeType> self, Pointer<NativeType> iid, Pointer<Pointer<NativeType>> out);

typedef _ReleaseNative = Uint32 Function(Pointer<NativeType> self);
typedef _ReleaseDart = int Function(Pointer<NativeType> self);

typedef _GetIidsNative = Int32 Function(Pointer<NativeType> self,
    Pointer<Uint32> count, Pointer<Pointer<NativeType>> iids);
typedef _GetIidsDart = int Function(
    Pointer<NativeType> self, Pointer<Uint32> count, Pointer<Pointer<NativeType>> iids);

typedef _GetRuntimeClassNameNative = Int32 Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> className);
typedef _GetRuntimeClassNameDart = int Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> className);

typedef _GetHstringPropNative = Int32 Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> out);
typedef _GetHstringPropDart = int Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> out);

typedef _GetObjectPropNative = Int32 Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> out);
typedef _GetObjectPropDart = int Function(
    Pointer<NativeType> self, Pointer<Pointer<NativeType>> out);

typedef _VectorGetAtNative = Int32 Function(
    Pointer<NativeType> self, Uint32 index, Pointer<Pointer<NativeType>> out);
typedef _VectorGetAtDart = int Function(
    Pointer<NativeType> self, int index, Pointer<Pointer<NativeType>> out);

typedef _VectorSizeNative = Int32 Function(Pointer<NativeType> self, Pointer<Uint32> out);
typedef _VectorSizeDart = int Function(Pointer<NativeType> self, Pointer<Uint32> out);

typedef _GetIntPropNative = Int32 Function(Pointer<NativeType> self, Pointer<Uint32> out);
typedef _GetIntPropDart = int Function(Pointer<NativeType> self, Pointer<Uint32> out);

// ---------------------------------------------------------------------------
// Winrt: the callable surface
// ---------------------------------------------------------------------------

/// Raw WinRT entry points needed by the handwriting and OCR probes.
class Winrt {
  Winrt._();

  static bool _loaded = false;
  static bool _comInitialized = false;

  static late final DynamicLibrary _combase;
  static late final DynamicLibrary _winrtString;
  static late final DynamicLibrary _ole32;

  static late final _CoInitializeExDart _coInitializeEx;
  static late final _RoActivateInstanceDart _roActivateInstance;
  static late final _RoGetActivationFactoryDart _roGetActivationFactory;
  static late final _WindowsCreateStringDart _windowsCreateString;
  static late final _WindowsGetStringRawBufferDart _windowsGetStringRawBuffer;
  static late final _WindowsDeleteStringDart _windowsDeleteString;

  /// Loads the native libraries and initializes COM (MTA). Safe to call
  /// repeatedly.
  static bool init() {
    if (_loaded) return _comInitialized;
    _loaded = true;
    try {
      _ole32 = DynamicLibrary.open('ole32.dll');
      _combase = DynamicLibrary.open('combase.dll');
      _winrtString = DynamicLibrary.open('api-ms-win-core-winrt-string-l1-1-0.dll');

      _coInitializeEx = _ole32
          .lookup<NativeFunction<_CoInitializeExNative>>('CoInitializeEx')
          .asFunction<_CoInitializeExDart>();
      _roActivateInstance = _combase
          .lookup<NativeFunction<_RoActivateInstanceNative>>('RoActivateInstance')
          .asFunction<_RoActivateInstanceDart>();
      _roGetActivationFactory = _combase
          .lookup<NativeFunction<_RoGetActivationFactoryNative>>('RoGetActivationFactory')
          .asFunction<_RoGetActivationFactoryDart>();
      _windowsCreateString = _winrtString
          .lookup<NativeFunction<_WindowsCreateStringNative>>('WindowsCreateString')
          .asFunction<_WindowsCreateStringDart>();
      _windowsGetStringRawBuffer = _winrtString
          .lookup<NativeFunction<_WindowsGetStringRawBufferNative>>('WindowsGetStringRawBuffer')
          .asFunction<_WindowsGetStringRawBufferDart>();
      _windowsDeleteString = _winrtString
          .lookup<NativeFunction<_WindowsDeleteStringNative>>('WindowsDeleteString')
          .asFunction<_WindowsDeleteStringDart>();
    } on Object {
      return false;
    }
    // COINIT_MULTITHREADED = 0. RPC_E_CHANGED_MODE (0x80010106) just means
    // someone already initialized COM differently; that is not fatal.
    final hr = _coInitializeEx(nullptr, 0);
    _comInitialized = hr == 0 || hr == -2147417850 /* 0x80010106 */;
    return _comInitialized;
  }

  /// True when the WinRT plumbing is usable on this machine.
  static bool get available => _loaded && _comInitialized;

  static int roActivateInstance(
      Pointer<NativeType> clsid, Pointer<Pointer<NativeType>> out) =>
      _roActivateInstance(clsid, out);

  static int roGetActivationFactory(
          Pointer<NativeType> clsid, Pointer<NativeType> iid, Pointer<Pointer<NativeType>> out) =>
      _roGetActivationFactory(clsid, iid, out);

  static int createString(Pointer<Utf16> src, int length, Pointer<Pointer<NativeType>> out) =>
      _windowsCreateString(src, length, out);

  static Pointer<Utf16> getStringRawBuffer(Pointer<NativeType> hstring, Pointer<Uint32> len) =>
      _windowsGetStringRawBuffer(hstring, len);

  static int deleteString(Pointer<NativeType> hstring) => _windowsDeleteString(hstring);

  /// Reads vtable slot [index] of COM object [obj].
  static Pointer<NativeType> vtableSlot(Pointer<NativeType> obj, int index) =>
      (obj.cast<Pointer<Pointer<NativeType>>>().value + index).value;

  static int queryInterface(
          Pointer<NativeType> obj, Pointer<NativeType> iid, Pointer<Pointer<NativeType>> out) =>
      vtableSlot(obj, 0)
          .cast<NativeFunction<_QueryInterfaceNative>>()
          .asFunction<_QueryInterfaceDart>()(obj, iid, out);

  /// IUnknown::Release.
  static int release(Pointer<NativeType> obj) => vtableSlot(obj, 2)
      .cast<NativeFunction<_ReleaseNative>>()
      .asFunction<_ReleaseDart>()(obj);

  static int getIids(
          Pointer<NativeType> obj, Pointer<Uint32> count, Pointer<Pointer<NativeType>> iids) =>
      vtableSlot(obj, 3)
          .cast<NativeFunction<_GetIidsNative>>()
          .asFunction<_GetIidsDart>()(obj, count, iids);

  /// IInspectable::GetRuntimeClassName. Returns null on failure.
  static String? runtimeClassName(Pointer<NativeType> obj) {
    final out = calloc<Pointer<NativeType>>();
    final hr = vtableSlot(obj, 4)
        .cast<NativeFunction<_GetRuntimeClassNameNative>>()
        .asFunction<_GetRuntimeClassNameDart>()(obj, out);
    if (hr != 0 || out.value == nullptr) {
      calloc.free(out);
      return null;
    }
    final s = hstringToString(out.value);
    deleteString(out.value);
    calloc.free(out);
    return s;
  }

  /// Calls `get_<prop>` at [slot] returning an HSTRING. Returns null on
  /// failure; the caller must not free anything.
  static String? callGetHstringProperty(Pointer<NativeType> obj, int slot) {
    final out = calloc<Pointer<NativeType>>();
    final hr = vtableSlot(obj, slot)
        .cast<NativeFunction<_GetHstringPropNative>>()
        .asFunction<_GetHstringPropDart>()(obj, out);
    if (hr != 0 || out.value == nullptr) {
      calloc.free(out);
      return null;
    }
    final s = hstringToString(out.value);
    deleteString(out.value);
    calloc.free(out);
    return s;
  }

  /// Calls a `get_<prop>` at [slot] returning a WinRT object. The caller owns
  /// the returned pointer and must [release] it.
  static int callGetObjectProperty(
      Pointer<NativeType> obj, int slot, Pointer<Pointer<NativeType>> out) =>
      vtableSlot(obj, slot)
          .cast<NativeFunction<_GetObjectPropNative>>()
          .asFunction<_GetObjectPropDart>()(obj, out);

  /// `uint32 get_<prop>(void)` at [slot]. Returns null on failure.
  static int? callGetUintProperty(Pointer<NativeType> obj, int slot) {
    final out = calloc<Uint32>();
    final hr = vtableSlot(obj, slot)
        .cast<NativeFunction<_GetIntPropNative>>()
        .asFunction<_GetIntPropDart>()(obj, out);
    final v = hr == 0 ? out.value : null;
    calloc.free(out);
    return v;
  }

  /// IVectorView<T>::GetAt (slot 6).
  static int callVectorGetAt(
      Pointer<NativeType> vector, int index, Pointer<Pointer<NativeType>> out) =>
      vtableSlot(vector, 6)
          .cast<NativeFunction<_VectorGetAtNative>>()
          .asFunction<_VectorGetAtDart>()(vector, index, out);

  /// IVectorView<T>::get_Size (slot 7). Returns null on failure.
  static int? callVectorSize(Pointer<NativeType> vector) {
    final out = calloc<Uint32>();
    final hr = vtableSlot(vector, 7)
        .cast<NativeFunction<_VectorSizeNative>>()
        .asFunction<_VectorSizeDart>()(vector, out);
    final v = hr == 0 ? out.value : null;
    calloc.free(out);
    return v;
  }
}

// ---------------------------------------------------------------------------
// Free functions
// ---------------------------------------------------------------------------

/// Allocates a 16 byte GUID from a "{...-...-...}" string in COM wire order.
/// The caller must `calloc.free` the result.
Pointer<Uint8> guidFromString(String guid) {
  final t = guid.replaceAll(RegExp(r'[{}]'), '').replaceAll('-', '');
  if (t.length != 32) throw ArgumentError('bad guid: $guid');
  int b(int i) => int.parse(t.substring(i, i + 2), radix: 16);
  final p = calloc<Uint8>(16);
  p[0] = b(6);
  p[1] = b(4);
  p[2] = b(2);
  p[3] = b(0);
  p[4] = b(10);
  p[5] = b(8);
  p[6] = b(14);
  p[7] = b(12);
  for (var i = 0; i < 8; i++) {
    p[8 + i] = b(16 + i * 2);
  }
  return p;
}

/// Formats a 16 byte COM GUID back to its string form.
String guidToString(Pointer<Uint8> g) {
  String h(int i) => g[i].toRadixString(16).padLeft(2, '0');
  return '{${h(3)}${h(2)}${h(1)}${h(0)}-${h(5)}${h(4)}-${h(7)}${h(6)}-'
      '${h(8)}${h(9)}-${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}}';
}

/// Creates an HSTRING from a Dart string. The caller must [Winrt.deleteString].
Pointer<NativeType> hstringFromString(String s) {
  final utf16 = s.toNativeUtf16();
  final out = calloc<Pointer<NativeType>>();
  final hr = Winrt.createString(utf16, s.length, out);
  calloc.free(utf16);
  if (hr != 0) {
    calloc.free(out);
    throw StateError('WindowsCreateString("$s") failed: ${hrString(hr)}');
  }
  final h = out.value;
  calloc.free(out);
  return h;
}

/// Reads an HSTRING into a Dart string. Does not take ownership.
String hstringToString(Pointer<NativeType> hstring) {
  if (hstring == nullptr) return '';
  final len = calloc<Uint32>();
  final buf = Winrt.getStringRawBuffer(hstring, len);
  final s = buf.toDartString(length: len.value);
  calloc.free(len);
  return s;
}

/// Formats an HRESULT; S_OK is spelled out for readability.
String hrString(int hr) =>
    hr == 0 ? 'S_OK' : '0x${(hr & 0xFFFFFFFF).toRadixString(16).toUpperCase()}';

/// True when [hr] indicates success (`HRESULT >= 0`).
bool hrSucceeded(int hr) => hr >= 0;
