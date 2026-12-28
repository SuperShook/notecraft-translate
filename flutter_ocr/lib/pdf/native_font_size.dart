// pdf/native_font_size.dart
// 原生 PDF 字号：用已有的纯 Dart 依赖 pdf_document（PdfPageElements）读内容流，
// 拿到每个文字元素的 Tf 字号与页空间框，再把字号贴到 pdfium 的 span 上。
//
// 为什么不走 pdfium 的 FFI：
//   - 这个 pdfium.dll 的 FPDFText_GetFontSize 恒返回 0（实测 8769 字全 0）；
//   - FPDFText_GetTextObject + FPDFTextObj_GetFontSize 能拿到真值（实测 22.0），
//     但在本机 Dart 3.13.5 的 flutter test 里会触发 VM 优化 JIT 崩（0xC0000005，
//     「compiling dart:ffi_Pointer_==」）——不稳，就不碰了。
//   - pdf_document 16.3.0 本来就在依赖里，纯 Dart，没有 FFI。
//
// 注意：字号只对「有正常文字层的原生 PDF」有意义。扫描件没有文字对象，字号只能
// 用行框高估（blocksFromSpans 的既有逻辑），不会走到这里。
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:pdf_document/pdf_document.dart';

/// 一个原生文字元素（内容流里一次 Tj/TJ 画的文字）。
class NativeFontRun {
  const NativeFontRun({
    required this.text,
    required this.fontSizePt,
    required this.left,
    required this.bottom,
    required this.right,
    required this.top,
  });

  final String text;

  /// 有效字号（pt）= Tf 字号 × 文本矩阵×CTM 的缩放因子。
  final double fontSizePt;

  /// 页用户空间框（pt，y 向上，未旋转）。
  final double left;
  final double bottom;
  final double right;
  final double top;
}

/// 读一页的原生文字元素（无路径/已打开文档版本）。
List<NativeFontRun> nativeFontRunsOfDoc(PdfDocument doc, int pageIndex) {
  if (pageIndex < 0 || pageIndex >= doc.pageCount)
    return const <NativeFontRun>[];
  final out = <NativeFontRun>[];
  final pageElements = PdfPageElements.of(doc, pageIndex);
  for (final e in pageElements.elements) {
    if (e.kind != PdfElementKind.text) continue;
    final tp = e.textPlacement;
    final b = e.bounds;
    if (tp == null || b == null) continue;
    final m = tp.matrix.concat(e.ctm);
    final det = (m.a * m.d - m.b * m.c).abs();
    final scale = det > 0 ? math.sqrt(det) : 1.0;
    final size = tp.fontSize * scale;
    if (!size.isFinite || size <= 0) continue;
    out.add(
      NativeFontRun(
        text: e.text ?? '',
        fontSizePt: size,
        left: b.left,
        bottom: b.bottom,
        right: b.right,
        top: b.top,
      ),
    );
  }
  return out;
}

PdfDocument? _cachedDoc;
String? _cachedPath;
int? _cachedMtimeMs;
int? _cachedSize;

PdfDocument? _openCached(String pdfPath) {
  final f = File(pdfPath);
  final st = f.statSync();
  final mtime = st.modified.millisecondsSinceEpoch;
  final cached = _cachedDoc;
  if (cached != null &&
      _cachedPath == pdfPath &&
      _cachedMtimeMs == mtime &&
      _cachedSize == st.size) {
    return cached;
  }
  final doc = PdfDocument.open(f.readAsBytesSync());
  _cachedDoc = doc;
  _cachedPath = pdfPath;
  _cachedMtimeMs = mtime;
  _cachedSize = st.size;
  return doc;
}

/// 读一页的原生文字元素；读不了（加密/损坏/无权限）返回空表，不抛。
///
/// 文档按 (路径, mtime, size) 缓存成单条：整本逐页调用时不会每页重开一次 PDF。
List<NativeFontRun> nativeFontRunsOfPage(String pdfPath, int pageIndex) {
  try {
    final doc = _openCached(pdfPath);
    if (doc == null) return const <NativeFontRun>[];
    return nativeFontRunsOfDoc(doc, pageIndex);
  } catch (_) {
    return const <NativeFontRun>[];
  }
}

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// 把 span（显示方向、左上原点、像素）反解回未旋转的页用户空间（pt，y 向上）。
///
/// 与 text_spans.dart 的显示变换互逆：
///   q=0: ax=dx, ay=dy;  q=1: ax=H-dy, ay=dx;
///   q=2: ax=W-dx, ay=H-dy;  q=3: ax=dy, ay=W-dx
List<double> _userSpaceRect(
  double ax0,
  double ay0,
  double ax1,
  double ay1,
  double w,
  double h,
  int quarters,
) {
  double dx0, dx1, dy0, dy1;
  switch (quarters & 3) {
    case 1:
      dx0 = ay0;
      dx1 = ay1;
      dy0 = h - ax1;
      dy1 = h - ax0;
      break;
    case 2:
      dx0 = w - ax1;
      dx1 = w - ax0;
      dy0 = h - ay1;
      dy1 = h - ay0;
      break;
    case 3:
      dx0 = w - ay1;
      dx1 = w - ay0;
      dy0 = ax0;
      dy1 = ax1;
      break;
    default:
      dx0 = ax0;
      dx1 = ax1;
      dy0 = ay0;
      dy1 = ay1;
  }
  // dy 是「离页顶向下」的距离；页用户空间 y 向上。
  return <double>[dx0, h - dy1, dx1, h - dy0];
}

/// 显示方向（左上原点、y 向下、pt）的框 → 未旋转页用户空间（y 向上、pt）。
///
/// 返回 [left, bottom, right, top]。与 pdf_document 的 PdfContentElement.bounds
/// 同一坐标系（内容流坐标）：导出时「按框删原文字」要用它和元素框求交。
List<double> pageUserSpaceRectOfDisplayBox({
  required List<double> displayBoxPt,
  required double pageWidthPt,
  required double pageHeightPt,
  required int quarters,
  double cropLeftPt = 0,
  double cropBottomPt = 0,
}) {
  final ax0 = displayBoxPt[0], ay0 = displayBoxPt[1];
  final ax1 = displayBoxPt[2], ay1 = displayBoxPt[3];
  final rect = _userSpaceRect(
    ax0,
    ay0,
    ax1,
    ay1,
    pageWidthPt,
    pageHeightPt,
    quarters,
  );
  return <double>[
    rect[0] + cropLeftPt,
    rect[1] + cropBottomPt,
    rect[2] + cropLeftPt,
    rect[3] + cropBottomPt,
  ];
}

/// 给 spans（bbox_px，显示方向）贴 size_pt：按框重叠挑对应的原生文字元素。
///
/// 找不到重叠的 span 不贴键（消费方按现有方式自行估）。
int attachNativeFontSizes(
  List<Map<String, dynamic>> spans,
  List<NativeFontRun> runs, {
  required double pageWidthPt,
  required double pageHeightPt,
  required int quarters,
  required double dpi,
  double cropLeftPt = 0,
  double cropBottomPt = 0,
}) {
  if (spans.isEmpty || runs.isEmpty) return 0;
  final k = 72.0 / dpi;
  var attached = 0;
  for (final s in spans) {
    final b = s['bbox_px'];
    if (b is! List || b.length != 4) continue;
    final ax0 = (b[0] as num).toDouble() * k;
    final ay0 = (b[1] as num).toDouble() * k;
    final ax1 = (b[2] as num).toDouble() * k;
    final ay1 = (b[3] as num).toDouble() * k;
    final u0 = _userSpaceRect(
      ax0,
      ay0,
      ax1,
      ay1,
      pageWidthPt,
      pageHeightPt,
      quarters,
    );
    final u = <double>[
      u0[0] + cropLeftPt,
      u0[1] + cropBottomPt,
      u0[2] + cropLeftPt,
      u0[3] + cropBottomPt,
    ];
    final x0 = u[0], y0 = u[1], x1 = u[2], y1 = u[3];
    var bestArea = 0.0;
    double? bestSize;
    for (final r in runs) {
      final w = math.min(x1, r.right) - math.max(x0, r.left);
      if (w <= 0) continue;
      final h = math.min(y1, r.top) - math.max(y0, r.bottom);
      if (h <= 0) continue;
      final area = w * h;
      if (area > bestArea) {
        bestArea = area;
        bestSize = r.fontSizePt;
      }
    }
    if (bestSize != null) {
      s['size_pt'] = _r2(bestSize);
      attached += 1;
    }
  }
  return attached;
}
