// 读 PDF 内置书签（/Outlines）。
//
// Python 侧用 pikepdf 直接走 /Outlines 字典；Dart 没有 pikepdf，这里换成
// pdfium 的 bookmark API：
//   FPDFBookmark_GetFirstChild / FPDFBookmark_GetNextSibling  遍历树
//   FPDFBookmark_GetTitle                                     UTF-16LE 标题
//   FPDFBookmark_GetDest + FPDFDest_GetDestPageIndex           跳转页
// 遍历顺序、层级上限（depth 6）、同级条数上限（顶层 1000 / 子级 500）都与 Python 一致。
// 打开失败按 Python 的行为返回空列表（不抛）。
import 'dart:ffi';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import '../pdf/pdfium_ffi.dart';
import 'toc_types.dart';

/// 读 PDF 内置 Outline（书签）。返回扁平 [TocNode]，带 level。
List<TocNode> readOutline(String pdfPath) {
  final nodes = <TocNode>[];
  final PdfiumFfi engine;
  try {
    engine = PdfiumFfi.instance;
  } on Object {
    return nodes;
  }
  final api = engine.api;
  try {
    engine.initLibrary();
  } on Object {
    return nodes;
  }
  final nativePath = pdfPath.toNativeUtf8();
  final document = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  if (document == nullptr) {
    calloc.free(nativePath);
    return nodes;
  }
  try {
    void walk(List<pdfium.FPDF_BOOKMARK> items, int depth) {
      for (final item in items) {
        final title = pyStrip(_bookmarkTitle(api, item));
        if (title.isEmpty) continue;
        nodes.add(
          TocNode(
            title,
            math.min(depth, 6),
            page: _bookmarkPage(api, document, item),
          ),
        );
        // Python: 同级最多看 500 条 / 顶层最多 1000 条。
        final children = <pdfium.FPDF_BOOKMARK>[];
        var seen = 0;
        var child = api.FPDFBookmark_GetFirstChild(document, item);
        while (child != nullptr && seen < 500) {
          seen++;
          children.add(child);
          child = api.FPDFBookmark_GetNextSibling(document, child);
        }
        if (children.isNotEmpty) walk(children, depth + 1);
      }
    }

    final top = <pdfium.FPDF_BOOKMARK>[];
    var seen = 0;
    var cur = api.FPDFBookmark_GetFirstChild(document, nullptr);
    while (cur != nullptr && seen < 1000) {
      seen++;
      top.add(cur);
      cur = api.FPDFBookmark_GetNextSibling(document, cur);
    }
    if (top.isNotEmpty) walk(top, 1);
  } on Object {
    return nodes;
  } finally {
    api.FPDF_CloseDocument(document);
    calloc.free(nativePath);
  }
  return nodes;
}

String _bookmarkTitle(pdfium.PDFium api, pdfium.FPDF_BOOKMARK bookmark) {
  // 返回值是字节数（含结尾 NUL），缓冲区是 UTF-16LE。
  final byteLen = api.FPDFBookmark_GetTitle(bookmark, nullptr, 0);
  if (byteLen <= 2) return '';
  final units = byteLen ~/ 2;
  final buf = calloc<Uint16>(units);
  try {
    final written = api.FPDFBookmark_GetTitle(
      bookmark,
      buf.cast<Void>(),
      byteLen,
    );
    if (written == 0) return '';
    final codes = <int>[];
    for (var i = 0; i < units; i++) {
      final unit = buf[i];
      if (unit == 0) break;
      codes.add(unit);
    }
    return String.fromCharCodes(codes);
  } finally {
    calloc.free(buf);
  }
}

int? _bookmarkPage(
  pdfium.PDFium api,
  pdfium.FPDF_DOCUMENT document,
  pdfium.FPDF_BOOKMARK bookmark,
) {
  // Python 先看 /Dest，没有再看 /A 的 /D；pdfium 的 FPDFBookmark_GetDest 内部
  // 做同样的回退（只多要求动作是 GoTo），所以这里一次调用就够。
  //
  // 已知、且无法抹平的一处差异：书签目标若是「命名目标」（/Dest 是名字或字符串，
  // 真正的页面在 /Dests 里），pikepdf 侧 list(dest) 抛异常 -> Python 得到 page=None；
  // pdfium 会把名字解析成页面 -> 这里给出真实页码。pdfium 没有"原始 /Dest 是不是
  // 名字"的查询入口，要抹平只能再引进一个 PDF 解析器，因此保持解析结果（更准）。
  // 实测：合成边界样张 1/14 条不同，真实书 0/165 条不同。
  final dest = api.FPDFBookmark_GetDest(document, bookmark);
  if (dest == nullptr) return null;
  final index = api.FPDFDest_GetDestPageIndex(document, dest);
  // -1 表示 dest 不指向页面 / 解析失败，对应 Python 的 page=None。
  if (index < 0) return null;
  return index + 1;
}
