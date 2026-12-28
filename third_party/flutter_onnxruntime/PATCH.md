# PATCH.md — local fork of `flutter_onnxruntime` 1.9.0

This directory is a **verbatim copy** of
`C:\Users\THEST\AppData\Local\Pub\Cache\hosted\pub.dev\flutter_onnxruntime-1.9.0`
with exactly **two** files patched (see below). Package name, version and every
other file are unchanged, so it is a drop-in replacement.

## Why

On Android, every OCR-recognition output tensor was crossing the method channel
as a `FloatArray`. Flutter's `StandardMessageCodec` serialises `float[]`
**element by element** (~105 ns/element measured on a OnePlus 13, independent of
the byte count), so the 7 rec batches of one A4 page (52,377,250 elements =
209,509,000 B) cost ~5.8 s of pure transport. The same bytes as `byte[]` cost
~2.8 ns/byte (~323 MiB/s), because that path is a bulk memcpy.

The plugin already shipped this shape for int8/uint8 (`getOrtValueData` →
`ByteArray` from `tensor.byteBuffer`); float32 simply did not use it.

## What changed (2 files, 2 hunks in Kotlin + 3 hunks in Dart)

### 1. `android/src/main/kotlin/com/masicai/flutteronnxruntime/FlutterOnnxruntimePlugin.kt`

* file top (after the imports): new `private const val LOG_FLOAT32_TRANSFER = true`
  — diagnostics only, logs the per-call extraction cost to logcat tag `OCRPKT`.
  Set it to `false` to silence the log; nothing else depends on it.

* `getOrtValueData`, the `"float32"` branch (was: `FloatArray` +
  `tensor.floatBuffer.get(...)`). Now:

  ```kotlin
  val byteCount = flatSize * 4
  val src = tensor.byteBuffer          // OnnxTensor.getByteBuffer(): ORT 1.28 returns a
                                       // heap copy of the native bytes (one memcpy)
  val bulkArray = src.hasArray() && src.arrayOffset() == 0 && src.capacity() == byteCount
  val bytes = if (bulkArray) src.array() else { val out = ByteArray(byteCount); src.get(out); out }
  dataEncoding = "float32_le"
  bytes
  ```

  No per-element loop is added: `src.array()` reuses the heap array that
  `getByteBuffer()` already filled, the fallback is a single `ByteBuffer.get(byte[])`
  bulk copy. Three variants were measured on device, so this is not a guess:

  * `ByteBuffer.allocate(n*4).asFloatBuffer().put(tensor.floatBuffer)` — rejected
    up front: `FloatBuffer.put(FloatBuffer)` is a per-element loop in libcore.
  * `OnnxTensor.getBufferRef()` (would avoid ORT's copy entirely) — **throws
    NullPointerException for session outputs**: it duplicates the Java-side
    `buffer` field, which is null for tensors created by the native runtime.
    Only tensors built from a Java buffer have it. Do not 
    reintroduce it for `getOrtValueData`.
  * `getByteBuffer()` + `array()` (what this fork ships) — works, one memcpy,
    `fallback=false` in every device run.

* `getOrtValueData`, the result map: it is now built as a `HashMap<String, Any>`
  and carries an extra `"encoding" to "float32_le"` entry **only** for the float32
  branch. Every other dtype produces the exact same two-key map as before, and
  **no other dtype branch was touched**.

### 2. `lib/src/ort_value.dart`

* new private helper `_decodePayload(Map)` used by both `asList()` and
  `asFlattenedList()`: if the payload is a `Uint8List` tagged
  `encoding == 'float32_le'`, it returns
  `Float32List.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes ~/ 4)`
  (O(1), no per-element decode) instead of the decoded list. Payloads without the
  marker — every other platform, and every other dtype — take the identical old
  path.
* if the payload is not 4-byte aligned, it copies once into an aligned buffer and
  prints a one-time warning (never silently wrong).
* public API signatures are unchanged: `asList()` / `asFlattenedList()` still
  return `Future<List<dynamic>>`, and a `Float32List` is a `List<dynamic>`
  subtype, so callers' `data is Float32List` fast path still hits.

Endianness: the bytes are ORT's native layout. Every platform this fork is used
on (Android arm64/x86_64, Windows, iOS) is little-endian, and `Float32List.view`
reads host order, so the view reproduces the exact original values.

## Host app wiring (REQUIRED)

The library deliberately does **not** decide this for its hosts. Any app that
wants the fast path must opt in itself (see `G:\OCRPDF\ocr_test\pubspec.yaml`):

```yaml
dependency_overrides:
  flutter_onnxruntime:
    path: ../third_party/flutter_onnxruntime
```

Without that override the app keeps using the pub.dev package and the old,
slow-but-correct path.

## When this can be deleted

Delete the fork (and the host `dependency_overrides`) as soon as the upstream
package ships a float32 output path that does not go through
`StandardMessageCodec`'s element-by-element `float[]` writer — e.g. when
upstream `getOrtValueData` returns bytes for float32 (or a `Float32List`-typed
channel payload) on its own. Check by looking for `float32_le`/byte-returning
float32 in the upstream `FlutterOnnxruntimePlugin.kt`, then drop the fork and
re-run the equivalence check before switching.

Rollback without touching code: remove the `dependency_overrides` block from the
host `pubspec.yaml` and re-run `flutter pub get` — the app instantly goes back
to the pub.dev package, because nothing outside this directory depends on it.
Rollback of the patch itself: `git diff` (or the two files above) against the
pub cache copy, which is still untouched at
`C:\Users\THEST\AppData\Local\Pub\Cache\hosted\pub.dev\flutter_onnxruntime-1.9.0`.
