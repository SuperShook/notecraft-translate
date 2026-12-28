// pdf/pdfium_gate.dart
// 进程级 pdfium 互斥（跨 isolate）。
//
// 为什么需要：阅读器里 pdfrx 在自己 spawn 的 worker isolate 上调 pdfium
// （vendor/pdfrx_engine/.../worker.dart: Isolate.spawn；所有 FPDF_* 走 BackgroundWorker），
// 而 flutter_ocr 的 PdfiumFfi 在 UI isolate 上直接调同一个 pdfium.dll。
// pdfium 不是线程安全的：两个 isolate 同时进 FPDF_* 会把进程打崩
// （实测 2026-12-18 18:07 导出瞬间 0xC0000409 fail-fast，故障模块 flutter_windows.dll；
//  同一段导出代码单独 AOT 跑 3 页全过，只有阅读器里双 isolate 并存才崩）。
//
// pdfium_dart 自带一把跨 isolate 的原生门（PdfiumProcessGate，pdfrx_pdfium_gate.dll），
// pdfrx 在 Pdfrx.useProcessWidePdfiumGate = true 时会用它；这里让 flutter_ocr 也走同一把门。
// 阅读器启动时要设 Pdfrx.useProcessWidePdfiumGate = true（见 notecraft_reader hybrid_main main()）。
//
// 语义：native acquire 是不可重入的二值锁（g_busy），同 isolate 再 acquire 会死等；
// 所以这里用 _depth 做一层薄计数：只有最外层才真 acquire/release。
// 只包同步段（本库这几个入口全是同步的）——不要跨 await 持有。
library;

import 'package:pdfium_dart/pdfium_dart.dart' show PdfiumProcessGate;

int _depth = 0;
bool? _nativeOk;
bool _enabled = false;

/// 在进程级 pdfium 门内同步执行 [body]（可嵌套，最外层才真正加锁）。
T withPdfiumGate<T>(T Function() body) {
  var avail = _nativeOk;
  if (avail == null) {
    try {
      avail = PdfiumProcessGate.isNativeAvailable;
    } catch (_) {
      avail = false;
    }
    _nativeOk = avail;
  }
  if (!avail) return body();
  if (_depth == 0) {
    if (!_enabled) {
      PdfiumProcessGate.enable();
      _enabled = true;
    }
    PdfiumProcessGate.acquire();
  }
  _depth += 1;
  try {
    return body();
  } finally {
    _depth -= 1;
    if (_depth == 0) PdfiumProcessGate.release();
  }
}
